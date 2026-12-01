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
;;   * the release boots with `-sname exhub', so the node name admits one VM per
;;     host and outlives the listener during shutdown: restart waits for it to
;;     clear before launching, instead of firing a daemon that cannot register;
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

(defcustom my/exhub-node-name "exhub"
  "Erlang node name the release registers with epmd.
`bin/exhub daemon' boots the VM with `-sname exhub', so the name belongs to one
VM per host: a second one started while the old VM still holds it dies with
\"the name ... seems to be in use by another Erlang node\"."
  :type 'string
  :group 'my/exhub-process)

(defcustom my/exhub-stop-timeout 60
  "Seconds to wait for a stopped VM to release its node name and port.
A graceful stop tears down every Exile-managed MCP subprocess first, so the OS
process -- not the listener -- outlives `bin/exhub stop' by tens of seconds."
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

(defun my/exhub-epmd-binaries ()
  "Candidate `epmd' binaries, the one on `exec-path' first.
GUI Emacs inherits launchd's PATH, which need not carry Erlang at all, so the
copies shipped inside the release's erts directories are fallbacks."
  (delete-dups
   (delq nil
         (cons (executable-find "epmd")
               (cl-remove-if-not #'file-executable-p
                                 (file-expand-wildcards
                                  (expand-file-name "erts-*/bin/epmd" my/exhub-rel-root)))))))

(defun my/exhub--epmd-names ()
  "Output of `epmd -names', or nil when no candidate binary can be run."
  (catch 'done
    (dolist (epmd (my/exhub-epmd-binaries))
      (with-temp-buffer
        (when (ignore-errors (zerop (call-process epmd nil t nil "-names")))
          (throw 'done (buffer-string)))))
    nil))

(defun my/exhub-node-registered-p ()
  "Return non-nil when a node named `my/exhub-node-name' is registered with epmd.
The name is taken from early in the VM's boot until its OS process exits, so it
stays held through the whole shutdown -- after the listener has closed already.
Yields nil when epmd cannot be run, leaving the caller the port probe alone."
  (when-let* ((names (my/exhub--epmd-names)))
    (string-match-p (format "^name %s at port " (regexp-quote my/exhub-node-name))
                    names)))

(defun my/exhub-running-p ()
  "Return non-nil while a backend VM is alive: registered with epmd or listening."
  (or (my/exhub-node-registered-p)
      (my/exhub-port-open-p)))

(defun my/exhub--wait-until (pred &optional timeout)
  "Poll PRED every `my/exhub-poll-interval' for TIMEOUT seconds.
Return PRED's last value.  `accept-process-output' keeps timers and process
filters running while waiting, so the WebSocket does not stall meanwhile."
  (let ((deadline (+ (float-time) (or timeout my/exhub-stop-timeout))))
    (while (and (not (funcall pred)) (< (float-time) deadline))
      (accept-process-output nil my/exhub-poll-interval))
    (funcall pred)))

(defun my/exhub-wait-for-shutdown (&optional timeout)
  "Wait until no backend VM is left; non-nil when it is gone.
Both the epmd registration and the listener must be clear: the port closes
seconds before the node name is released, and launching into that window is
exactly what breaks a restart."
  (my/exhub--wait-until (lambda () (not (my/exhub-running-p))) timeout))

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
it leaves behind belongs to launchd, not to this Emacs.

Refuses to launch while a VM of the same node name is alive: the release boots
with `-sname', so the newcomer would die without ever binding the port."
  (if (my/exhub-node-registered-p)
      (progn
        (message "[ExHub] Not launching: node `%s' is still registered with epmd"
                 my/exhub-node-name)
        nil)
    (let ((default-directory my/exhub-rel-root)
          (process-environment (my/exhub-process-environment)))
      (make-process :name "exhub-daemon"
                    :buffer (get-buffer-create " *exhub-daemon*")
                    :command (list (my/exhub-binary) "daemon")
                    :connection-type 'pipe
                    :noquery t
                    :sentinel #'my/exhub--launcher-sentinel))))

(defun my/exhub-ensure-running ()
  "Start the ExHub backend unless one is already running.

Returns `:reused' when a backend answers on the port, `:started' after
launching one, and `:busy' when a VM is alive but not answering as ExHub (still
booting, still shutting down, or a foreign process on the port) -- no second
backend is started then, since it could not bind the port or the node name."
  (cond
   ((my/exhub-healthy-p)
    (message "[ExHub] Reusing the backend already running on %s:%d"
             my/exhub-host my/exhub-port)
    :reused)
   ((my/exhub-node-registered-p)
    (message "[ExHub] Node `%s' is registered but not answering yet; not starting a second VM"
             my/exhub-node-name)
    :busy)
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
  "Stop the running ExHub backend and wait until it has really exited.

All local LLM traffic is proxied through ExHub, so stopping it drops in-flight
requests and asks for confirmation unless NO-CONFIRM is non-nil.  The VM is
stopped through its own release script and nothing is killed behind its back.

Returns non-nil once no VM is left.  Nil means it is still alive: `System.stop/0'
is asynchronous, the listener closes early and the node name is held until the
OS process exits, so the caller must not start a new backend yet."
  (interactive)
  (cond
   ((not (my/exhub-running-p))
    (message "[ExHub] No backend is running on %s:%d" my/exhub-host my/exhub-port)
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
    ;; `System.stop/0' only schedules the shutdown; the listener closes long before
    ;; the OS process gives up the node name.
    (message "[ExHub] Waiting up to %ss for node `%s' to exit ..."
             my/exhub-stop-timeout my/exhub-node-name)
    (if (my/exhub-wait-for-shutdown)
        (progn
          (message "[ExHub] Backend stopped")
          t)
      (message "[ExHub] Backend still running (pid %s, node `%s' registered); not killing it"
               (or (my/exhub-pid) "?") my/exhub-node-name)
      nil))))

(defun my/exhub-restart (&optional no-confirm)
  "Restart the backend and reconnect the WebSocket once it answers.
In-flight LLM requests drop; NO-CONFIRM skips the question.

The new daemon is launched only after the old VM has released the node name:
`-sname exhub' admits a single owner, so starting into the shutdown window leaves
\"the name ... seems to be in use by another Erlang node\" and no backend at all."
  (interactive)
  (when (or no-confirm
            (yes-or-no-p "Restart the ExHub backend? In-flight LLM requests will drop. "))
    (if (and (my/exhub-running-p)
             (not (my/exhub-stop t)))
        (progn
          (message "[ExHub] Old VM still holds node `%s'; not starting a second one. Retry once it is gone."
                   my/exhub-node-name)
          nil)
      (my/exhub-ensure-running)
      (my/exhub-after-healthy #'my/exhub--reconnect)
      t)))

(defun my/exhub-status ()
  "Report whether the backend answers, its node name and OS pid, and the WebSocket."
  (interactive)
  (message "[ExHub] listening=%s node=%s pid=%s websocket=%s log=%s"
           (if (my/exhub-healthy-p)
               (format "%s:%d" my/exhub-host my/exhub-port)
             "no")
           (if (my/exhub-node-registered-p) "registered" "free")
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
nil now that the backend is detached, so it would reconnect nothing.

`:init.stop/0' is asynchronous, so wait for the node name and port to clear
before launching -- a daemon started into that window cannot register."
  (let ((delay (+ (/ (float (or (bound-and-true-p exhub-graceful-restart-delay) 0))
                     1000.0)
                  8)))
    (run-with-timer delay nil
                    (lambda ()
                      (if (my/exhub-wait-for-shutdown)
                          (progn
                            (my/exhub-ensure-running)
                            (my/exhub-after-healthy #'my/exhub--reconnect))
                        (message "[ExHub] Old VM still holds node `%s'; not starting a second backend"
                                 my/exhub-node-name))))))

(advice-add 'exhub-start-elixir :override #'my/exhub--start-elixir)
(advice-add 'exhub-restart-elixir :override #'my/exhub--restart-elixir)
(advice-add 'exhub-restart :override #'my/exhub--restart)
(advice-add 'exhub-keys-open-log :override #'my/exhub-open-log)
(advice-add 'exhub-graceful-restart-hard :after #'my/exhub--hard-restart-revive)

(provide 'my-exhub-process)
;;; my-exhub-process.el ends here