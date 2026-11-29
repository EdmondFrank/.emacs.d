;;; my-envless.el --- Import selected secrets from the envless vault -*- lexical-binding: t -*-
;;; Commentary:

;; envless (https://biliboss.github.io/envless) keeps secrets in a
;; sops/age-encrypted vault at `my/envless-root' - here the shared ~/GTD
;; vault.  GUI Emacs.app does not inherit a login shell's environment, so
;; pull a small, explicit allow-list of secrets into `process-environment'
;; at startup.
;;
;; `envless exec' injects secrets into a child process's environment; they
;; are never passed via argv, disk or stdout.  We keep that contract: values
;; travel only from a child's stdout into a temporary buffer here, then into
;; `process-environment', from where child processes inherit them normally.
;;
;; The read costs ~150 ms (process spawn plus age decryption), so it starts in
;; the background at load time and anything that needs the values first calls
;; `my/envless-wait'; by the time the ExHub backend is spawned the read has
;; long finished, and startup overlaps the two instead of adding them.
;;
;; Refresh manually with M-x my/envless-import.

;;; Code:

(require 'exec-path-from-shell nil t)

(defgroup my/envless nil
  "Import secrets from the shared envless vault."
  :group 'environment)

(defcustom my/envless-root (expand-file-name "~/GTD")
  "Directory holding the envless vault (`.envless/' plus `secrets/')."
  :type 'directory
  :group 'my/envless)

(defcustom my/envless-env "dev"
  "envless environment to read, i.e. `secrets/<env>.env.enc'."
  :type 'string
  :group 'my/envless)

(defcustom my/envless-variables '("SECRET_VAULT_PASSWORD" "COTP_PASS"
                                  "MISTRAL_API_KEY" "CODESTRAL_API_KEY"
                                  "GEMINI_API_KEY" "OPENROUTER_API_KEY")
  "Secrets to import from the envless vault into `process-environment'.

Keep this list small: every process Emacs spawns inherits these values."
  :type '(repeat string)
  :group 'my/envless)

(defconst my/envless--marker "__ENVLESS_MARKER__"
  "Sentinel bracketing the printf output, so shell chatter can be ignored.")

(defvar my/envless--process nil
  "The background `envless exec' process, while one is in flight.")

(defvar my/envless--ready nil
  "Non-nil once the background read has finished, successfully or not.")

(defun my/envless--setenv (name value)
  "Set environment variable NAME to VALUE.
Routes through `exec-path-from-shell-setenv' when available, so that
`exec-path' and `eshell-path-env' stay consistent."
  (if (fboundp 'exec-path-from-shell-setenv)
      (exec-path-from-shell-setenv name value)
    (setenv name value)))

(defun my/envless--script (names)
  "Return the shell script that prints the values of NAMES, NUL separated."
  ;; printf applies one %s per argument; NUL separators keep values
  ;; containing newlines intact.
  (let ((printf-bin (or (executable-find "printf") "printf")))
    (concat (shell-quote-argument printf-bin)
            " '"
            (concat my/envless--marker "\\0"
                    (mapconcat (lambda (_) "%s\\0") names "")
                    my/envless--marker)
            "' "
            (mapconcat (lambda (name) (format "\"$%s\"" name)) names " "))))

(defun my/envless--command (names)
  "Return the argv that prints the values of the secrets NAMES."
  (list "envless" "exec" (concat "--env=" my/envless-env)
        "--" "sh" "-c" (my/envless--script names)))

(defun my/envless--values ()
  "Return the values bracketed by markers in the current buffer."
  (goto-char (point-min))
  (unless (re-search-forward
           (concat (regexp-quote my/envless--marker)
                   "\0\\(.*\\)\0"
                   (regexp-quote my/envless--marker))
           nil t)
    (error "envless: could not parse printf output"))
  (split-string (match-string 1) "\0"))

(defun my/envless--apply (names values)
  "Set NAMES to VALUES in `process-environment', in order.
Signals an error if any value is missing or empty."
  (unless (= (length values) (length names))
    (error "envless: expected %d values, got %d" (length names) (length values)))
  (while names
    (when (string-empty-p (car values))
      (error "envless: secret %s is missing or empty" (car names)))
    (my/envless--setenv (car names) (car values))
    (setq names (cdr names)
          values (cdr values)))
  t)

(defun my/envless--read-values (names)
  "Return the values of the envless secrets NAMES, in the same order.
Spawns `envless exec' against `my/envless-root' and reads the values out
of the child's environment.  Signals an error if the vault is unreachable."
  (let ((command (my/envless--command names)))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (let ((coding-system-for-read 'binary)
            (process-environment
             (cons (concat "ENVLESS_ROOT=" my/envless-root)
                   process-environment)))
        (unless (zerop (apply #'call-process (car command) nil t nil
                              (cdr command)))
          (error "envless exec failed (env %s, root %s)"
                 my/envless-env my/envless-root)))
      (my/envless--values))))

(defun my/envless--sentinel (process _event)
  "Import the values printed by PROCESS, then mark the read as finished."
  (let ((names (process-get process 'my/envless-names))
        (buffer (process-buffer process))
        (status (process-status process)))
    (unwind-protect
        (if (and (eq status 'exit)
                 (zerop (process-exit-status process))
                 (buffer-live-p buffer))
            (condition-case err
                (with-current-buffer buffer
                  (my/envless--apply names (my/envless--values)))
              (error (warn "envless: could not import %s: %S"
                           (mapconcat #'identity names " ") err)))
          (warn "envless: read failed (%s)" status))
      (when (buffer-live-p buffer)
        (kill-buffer buffer))
      (setq my/envless--process nil
            my/envless--ready t))))

(defun my/envless-start (&optional names)
  "Read the vault for NAMES in the background, importing when it finishes.
NAMES defaults to `my/envless-variables'.  Returns the process, or nil
when a read is already running or has already finished."
  (unless (or my/envless--process my/envless--ready)
    (let* ((names (or names my/envless-variables))
           (buffer (generate-new-buffer " *envless*"))
           (process-environment
            (cons (concat "ENVLESS_ROOT=" my/envless-root)
                  process-environment))
           (process (make-process
                     :name "envless"
                     :buffer buffer
                     :command (my/envless--command names)
                     :coding 'no-conversion
                     :noquery t
                     :sentinel #'my/envless--sentinel)))
      (with-current-buffer buffer
        (set-buffer-multibyte nil))
      (process-put process 'my/envless-names names)
      (setq my/envless--process process))))

(defun my/envless-wait (&optional timeout)
  "Wait for the background read started by `my/envless-start' to finish.
Blocks at most TIMEOUT seconds (default 10).  Returns non-nil when the
values were applied to `process-environment'."
  (let ((deadline (+ (float-time) (or timeout 10))))
    (while (and my/envless--process
                (process-live-p my/envless--process)
                (< (float-time) deadline))
      (accept-process-output my/envless--process 0.05))
    my/envless--ready))

(defun my/envless-import (&optional names)
  "Import the envless secrets NAMES into `process-environment'.
NAMES defaults to `my/envless-variables'.  Returns the number of secrets
imported; signals an error if any value is missing or empty."
  (interactive)
  (let* ((names (or names my/envless-variables))
         (values (my/envless--read-values names)))
    (my/envless--apply names values)
    (setq my/envless--ready t)
    (length names)))

;; In the vault and on PATH?  Otherwise stay quiet: a broken vault must not
;; break startup (`debug-on-error' is enabled in init.el).  The read is
;; deliberately asynchronous - see the Commentary at the top of this file.
(if (and (executable-find "envless")
         (file-exists-p (expand-file-name ".envless" my/envless-root)))
    (condition-case err
        (my/envless-start)
      (error (setq my/envless--ready t)
             (warn "envless: could not start import: %S" err)))
  (setq my/envless--ready t))

(provide 'my-envless)
;;; my-envless.el ends here
