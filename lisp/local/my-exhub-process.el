;;; my-exhub-process.el --- Own the ExHub backend lifecycle -*- lexical-binding: t; -*-

;;; Commentary:

;; `exhub-start-elixir' (site-lisp/exhub/exhub.el) runs the release as a child
;; of Emacs, so `C-x C-c' takes the backend -- and every LLM request flowing
;; through its proxy -- down with the editor.  This layer gives the backend a
;; life of its own:
;;
;;   * it starts with `bin/exhub daemon', which uses `--pipe-to' + run_erl: the
;;     launcher returns in ~40ms and the VM is reparented to launchd, so Emacs
;;     holds no process handle and nothing must be killed on exit;
;;   * on startup `my/exhub-ensure-running' reuses a backend that already
;;     answers on the port and starts one only when nothing does;
;;   * the WebSocket is connected from a timer (`my/exhub-after-healthy'), so
;;     startup never waits for the release to boot;
;;   * restart, stop and the log view live here and replace the release's
;;     child-process versions with advice -- site-lisp/exhub is a separate
;;     repository and stays pristine.
;;
;; The daemon's output goes to `tmp/log/erlang.log.N' inside the release
;; instead of the `*exhub*' buffer; `my/exhub-open-log' follows that file.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defgroup my/exhub-process nil
  "Lifecycle of the detached ExHub backend."
  :group 'applications)

(defcustom my/exhub-rel-root
  (expand-file-name "site-lisp/exhub/_build/prod/rel/exhub" user-emacs-directory)
  "Release root of the ExHub backend (`bin/exhub' lives in its `bin' directory)."
  :type 'directory
  :group 'my/exhub-process)

(defcustom my/exhub-host "127.0.0.1"
  "Host the ExHub backend listens on."
  :type 'string
  :group 'my/exhub-process)

(defcustom my/exhub-port 9069
  "Port the ExHub backend listens on (HTTP and the `/exhub' WebSocket)."
  :type 'integer
  :group 'my/exhub-process)

(defcustom my/exhub-start-timeout 40
  "Seconds to wait for the backend to answer before giving up on a launch."
  :type 'integer
  :group 'my/exhub-process)

(defcustom my/exhub-poll-interval 0.5
  "Seconds between health probes while waiting for the backend to come up."
  :type 'number
  :group 'my/exhub-process)

(defun my/exhub-binary ()
  "Absolute path of the backend release script."
  (expand-file-name "bin/exhub" my/exhub-rel-root))

(defun my/exhub-log-file ()
  "Newest `erlang.log.N' written by the daemon, or nil when it never ran."
  (let ((dir (expand-file-name "tmp/log" my/exhub-rel-root)))
    (when (file-directory-p dir)
      (let ((files (cl-remove-if-not
                    (lambda (file) (string-prefix-p "erlang.log." (file-name-nondirectory file)))
                    (directory-files dir t))))
        (car (sort files
                   (lambda (a b)
                     (time-less-p
                      (file-attribute-modification-time (file-attributes b))
                      (file-attribute-modification-time (file-attributes a))))))))))

(defun my/exhub-port-open-p ()
  "Return non-nil when something accepts TCP connections on `my/exhub-port'."
  (let ((proc (ignore-errors
                (open-network-stream "exhub-port" nil my/exhub-host my/exhub-port))))
    (when proc
      (delete-process proc)
      t)))

(defun my/exhub-healthy-p (&optional timeout)
  "Return non-nil when the ExHub backend answers `GET /health' within TIMEOUT.
The body check tells ExHub apart from an unrelated process on the same port;
an unresponsive or closed port simply yields nil."
  (let* ((deadline (+ (float-time) (or timeout 1.0)))
         (buffer (generate-new-buffer " *exhub-health*"))
         (proc (ignore-errors
                 (open-network-stream "exhub-health" buffer
                                      my/exhub-host my/exhub-port))))
    (unwind-protect
        (when proc
          (set-process-query-on-exit-flag proc nil)
          (process-send-string proc (format "GET /health HTTP/1.0\r\nHost: %s:%d\r\n\r\n"
                                            my/exhub-host my/exhub-port))
          (while (and (process-live-p proc) (< (float-time) deadline))
            (accept-process-output proc 0.05))
          (with-current-buffer buffer
            (and (string-match-p "WS endpoint" (buffer-string)) t)))
      (when (process-live-p proc)
        (delete-process proc))
      (kill-buffer buffer))))

(defun my/exhub-pid ()
  "Return the OS pid of the running backend, or nil.
`bin/exhub pid' reaches the node over distribution, so it also finds a backend
this Emacs did not start.  It boots a short-lived hidden node, so use it on
demand only."
  (let ((binary (my/exhub-binary)))
    (when (file-executable-p binary)
      (let ((default-directory my/exhub-rel-root))
        (with-temp-buffer
          (when (ignore-errors (zerop (call-process binary nil t nil "pid")))
            (let ((pid (string-trim (buffer-string))))
              (unless (string-empty-p pid) pid))))))))

(defun my/exhub-process-environment ()
  "`process-environment' for the release, as `exhub-start-elixir' built it.
The daemon is launched from Emacs, so this is the last chance to pass the vault
password; after that rotation goes through `exhub-reload-keys'."
  (append (list (format "MIX_ENV=%s" exhub-mix-env))
          (when (and exhub-secret-vault-password
                     (not (string-empty-p exhub-secret-vault-password)))
            (list (format "SECRET_VAULT_PASSWORD=%s" exhub-secret-vault-password)))
          process-environment))

(defun my/exhub--launcher-sentinel (proc _event)
  "Report a launcher that died instead of detaching."
  (when (and (memq (process-status proc) '(exit signal))
             (not (zerop (or (process-exit-status proc) 0))))
    (message "[ExHub] `%s daemon' exited with %s: %s"
             (my/exhub-binary) (process-exit-status proc)
             (string-trim (with-current-buffer (process-buffer proc) (buffer-string))))))

(defun my/exhub-launch ()
  "Start the backend detached from Emacs and return its launcher process.
`bin/exhub daemon' execs `elixir --pipe-to', which returns immediately; the VM
it leaves behind belongs to launchd, not to this Emacs."
  (let ((default-directory my/exhub-rel-root)
        (process-environment (my/exhub-process-environment)))
    (make-process :name "exhub-daemon"
                  :buffer (get-buffer-create " *exhub-daemon*")
                  :command (list (my/exhub-binary) "daemon")
                  :connection-type 'pipe
                  :noquery t
                  :sentinel #'my/exhub--launcher-sentinel)))

(defun my/exhub-ensure-running ()
  "Start the ExHub backend unless one is already listening.

Returns `:reused' when a backend answers on the port, `:started' after
launching one, and `:busy' when the port is held by something that is not an
answering ExHub (a release still booting, or a foreign process) -- no second
backend is started then, since it could not bind the port anyway."
  (cond
   ((my/exhub-healthy-p)
    (message "[ExHub] Reusing the backend already running on %s:%d"
             my/exhub-host my/exhub-port)
    :reused)
   ((my/exhub-port-open-p)
    (message "[ExHub] %s:%d is taken but not answering as ExHub; not starting a second backend"
             my/exhub-host my/exhub-port)
    :busy)
   ((not (file-executable-p (my/exhub-binary)))
    (message "[ExHub] No backend binary at %s -- run `exhub-build-release'"
             (my/exhub-binary))
    nil)
   (t
    (my/exhub-launch)
    (message "[ExHub] Started the backend as a daemon (log: %s)"
             (or (my/exhub-log-file) "not written yet"))
    :started)))

(defun my/exhub-after-healthy (fn &optional timeout)
  "Call FN once the backend answers, polling in the background for TIMEOUT s.
FN runs from a timer, so startup never blocks on the release booting; a backend
that never answers leaves a warning pointing at the log instead."
  (let ((deadline (+ (float-time) (or timeout my/exhub-start-timeout))))
    (cl-labels ((poll ()
                  (cond
                   ((my/exhub-healthy-p)
                    (funcall fn))
                   ((< (float-time) deadline)
                    (run-with-timer my/exhub-poll-interval nil #'poll))
                   (t
                    (message "[ExHub] Backend did not answer on %s:%d; see %s"
                             my/exhub-host my/exhub-port
                             (or (my/exhub-log-file) (my/exhub-binary)))))))
      (poll))))

(defun my/exhub--reconnect ()
  "Drop a dead WebSocket, if any, and connect a fresh one."
  (ignore-errors
    (when (and (fboundp 'exhub-open-connection) (exhub-open-connection))
      (websocket-close exhub--websocket)
      (exhub--stop-ping-timer)))
  (exhub-start))

(defun my/exhub-open-log ()
  "Show the running backend's log and follow new output."
  (interactive)
  (let ((file (my/exhub-log-file)))
    (if (not (and file (file-readable-p file)))
        (user-error "No backend log yet: is the ExHub backend running?")
      (pop-to-buffer (find-file-noselect file))
      (goto-char (point-max))
      (when (fboundp 'auto-revert-tail-mode)
        (auto-revert-tail-mode 1)))))

(defun my/exhub-stop (&optional no-confirm)
  "Stop the running ExHub backend.

All local LLM traffic is proxied through ExHub, so stopping it drops in-flight
requests and asks for confirmation unless NO-CONFIRM is non-nil.  The VM is
stopped through its own release script; the port is then polled, and nothing is
killed behind the release's back."
  (interactive)
  (cond
   ((not (my/exhub-port-open-p))
    (message "[ExHub] No backend is listening on %s:%d" my/exhub-host my/exhub-port)
    nil)
   ((and (not no-confirm)
         (not (yes-or-no-p "Stop the ExHub backend? In-flight LLM requests will drop. ")))
    nil)
   (t
    (let ((default-directory my/exhub-rel-root))
      (with-temp-buffer
        (let ((proc (make-process :name "exhub-stop"
                                  :buffer (current-buffer)
                                  :command (list (my/exhub-binary) "stop")
                                  :connection-type 'pipe
                                  :noquery t))
              (deadline (+ (float-time) 15)))
          (while (and (process-live-p proc) (< (float-time) deadline))
            (accept-process-output proc 0.2))
          (when (process-live-p proc)
            (delete-process proc)))))
    ;; `System.stop/0' returns before the listener closes; wait for the port.
    (let ((deadline (+ (float-time) 10)))
      (while (and (my/exhub-port-open-p) (< (float-time) deadline))
        (sleep-for 0.2)))
    (if (my/exhub-port-open-p)
        (progn
          (message "[ExHub] Still listening on %s:%d (pid %s); not killing it"
                   my/exhub-host my/exhub-port (or (my/exhub-pid) "?"))
          nil)
      (message "[ExHub] Backend stopped")
      t))))

(defun my/exhub-restart (&optional no-confirm)
  "Restart the backend and reconnect the WebSocket once it answers.
In-flight LLM requests drop; NO-CONFIRM skips the question."
  (interactive)
  (when (or no-confirm
            (yes-or-no-p "Restart the ExHub backend? In-flight LLM requests will drop. "))
    (my/exhub-stop t)
    (my/exhub-ensure-running)
    (my/exhub-after-healthy #'my/exhub--reconnect)
    t))

(defun my/exhub-status ()
  "Report whether the backend answers, its OS pid and the WebSocket state."
  (interactive)
  (message "[ExHub] listening=%s pid=%s websocket=%s log=%s"
           (if (my/exhub-healthy-p)
               (format "%s:%d" my/exhub-host my/exhub-port)
             "no")
           (or (my/exhub-pid) "?")
           (if (and (fboundp 'exhub-open-connection) (exhub-open-connection))
               "open"
             "closed")
           (or (my/exhub-log-file) "-")))

;;; Replacements for the release's child-process lifecycle --------------------
;; `site-lisp/exhub' is a separate repository, so the behaviour is swapped with
;; advice instead of edits; the bindings in `exhub-keys' refer to these symbols
;; and therefore pick the new behaviour up unchanged.

(defun my/exhub--start-elixir (&rest _)
  "Replace `exhub-start-elixir': reuse the daemon, then connect the WebSocket."
  (interactive)
  (my/exhub-ensure-running)
  (my/exhub-after-healthy
   (lambda ()
     (unless (and (fboundp 'exhub-open-connection) (exhub-open-connection))
       (exhub-start)))))

(defun my/exhub--restart-elixir (&rest _)
  "Replace `exhub-restart-elixir': restart the daemon, then reconnect."
  (interactive)
  (my/exhub-restart t))

(defun my/exhub--restart (&rest _)
  "Replace `exhub-restart': restart the daemon, then reconnect.
`exhub-keys-restart' has already confirmed by the time it calls this."
  (interactive)
  (my/exhub-restart t))

(defun my/exhub--hard-restart-revive (&rest _)
  "Start the daemon again after `exhub-graceful-restart-hard' stopped the VM.
The release's own revive branch waits for `exhub--elixir-process', which stays
nil now that the backend is detached, so it would reconnect nothing."
  (let ((delay (+ (/ (float (or (bound-and-true-p exhub-graceful-restart-delay) 0))
                     1000.0)
                  8)))
    (run-with-timer delay nil
                    (lambda ()
                      (my/exhub-ensure-running)
                      (my/exhub-after-healthy #'my/exhub--reconnect)))))

(advice-add 'exhub-start-elixir :override #'my/exhub--start-elixir)
(advice-add 'exhub-restart-elixir :override #'my/exhub--restart-elixir)
(advice-add 'exhub-restart :override #'my/exhub--restart)
(advice-add 'exhub-keys-open-log :override #'my/exhub-open-log)
(advice-add 'exhub-graceful-restart-hard :after #'my/exhub--hard-restart-revive)

(provide 'my-exhub-process)
;;; my-exhub-process.el ends here