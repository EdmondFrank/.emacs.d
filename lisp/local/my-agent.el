;;; my-agent.el --- Basic support for Agent-shell -*- lexical-binding: t -*-
;;; Commentary:
;;; Code:
(require 'exhub-translate)

;; `transient-define-prefix' below expands to a call to `transient-prefix', so
;; Transient has to be loaded when this file is.  That used to happen by
;; accident because `exhub-chat' pulled in Magit during startup; Magit is now
;; loaded on demand, so ask for it here.
(require 'transient)

(use-package agent-shell
  ;; Deferred: the package costs ~1.1s to load and the checkout ships no
  ;; autoloads, so `my/agent-shell-menu' below requires it before showing the
  ;; transient menu.  Nothing else in the config loads agent-shell at startup.
  :defer t
  ;; agent-shell's own `require's reach `acp' and `shell-maker', which are
  ;; checkouts under site-lisp/ like every other third-party package here, so
  ;; they need an explicit entry for a deferred load (`init-site-lisp' adds the
  ;; directory anyway when it runs).  Installing them from ELPA would shadow
  ;; those checkouts, hence no `require-package'.
  :load-path (lambda ()
                (list (expand-file-name "site-lisp/agent-shell" user-emacs-directory)
                      (expand-file-name "site-lisp/acp" user-emacs-directory)
                      (expand-file-name "site-lisp/shell-maker" user-emacs-directory)))
  :config
  (require 'transient)
  (setq agent-shell-show-config-icons nil) ; no icons in agent/menu prompts
  (setq agent-shell-header-style 'text) ; text-only header (skip SVG icon path)
  (setq agent-shell-show-usage-at-turn-end t)
  ;; Expanded tool sections stay readable because their bodies are capped
  ;; at `agent-shell-fork-tool-max-height'; RET reveals the rest.
  (setq agent-shell-tool-use-expand-by-default t)
  (setq agent-shell-session-restore-verbosity 'full)
  (setq agent-shell-thought-process-expand-by-default t)
  (setq agent-shell-context-sources '(files region error))
  (setq agent-shell-aiderdesk-environment
        (agent-shell-make-environment-variables "AIDER_DESK_SSE_TIMEOUT_MS" "3600000"))
  ;; Fork overlay knobs (site-lisp/agent-shell/fork).  The overlay has to
  ;; load after the package it advises: body height caps, streamed
  ;; tool-output deltas, and the tool-output line width cap all hang off
  ;; its advice.  Its four knobs are spelled out here rather than left to
  ;; the defaults, because a `setq' against a renamed knob fails silently
  ;; -- the old `agent-shell-tool-use-max-height' did exactly that.
  (add-to-list 'load-path (expand-file-name "site-lisp/agent-shell/fork" user-emacs-directory))
  (require 'agent-shell-fork)
  (setq agent-shell-fork-tool-max-height 32) ; lines of an expanded tool body
  (setq agent-shell-fork-thought-max-height 15) ; lines of an expanded thought body
  (setq agent-shell-fork-tool-max-line-width 4000) ; characters in a tool-output line
  (setq agent-shell-fork-tool-line-context 200) ; characters kept at each end of a cut
  ;; `C-c C-r' restarts the ACP client with the same session id, so the
  ;; AiderDesk bridge reloads the task (`session/load') and replays its
  ;; transcript instead of starting a fresh session.
  (define-key agent-shell-mode-map (kbd "C-c C-r") #'agent-shell-reload)
  )

;;; Attention tracking (site-lisp/agent-shell-attention)
;;
;; A mode-line tally of shells that are waiting for me: `AS:n' pending, or
;; `AS:n/m' pending/active.  The package advises `agent-shell--send-command'
;; and subscribes to the public events (`permission-request',
;; `permission-response', `turn-complete'), so it must load *after*
;; agent-shell; the `with-eval-after-load' keeps both deferred.
;;
;; Written out rather than as `use-package ... :after agent-shell': with
;; `:after' use-package only registers an autoload for `:bind' and nests the
;; `:config' in another `eval-after-load', so nothing would ever require the
;; package and `agent-shell-attention-mode' would stay off until the first
;; `C-c A'.
;;
;; `C-c A' is free here: `C-c a' is `org-agenda' and `C-z' (the upstream
;; suggestion) is `undo' in this config, so it cannot be a prefix key.

(add-to-list 'load-path (expand-file-name "site-lisp/agent-shell-attention"
                                          user-emacs-directory))
(autoload 'agent-shell-attention-jump "agent-shell-attention"
  "Jump to an agent-shell buffer awaiting your response." t)
(keymap-global-set "C-c A" #'agent-shell-attention-jump)

(with-eval-after-load 'agent-shell
  (require 'agent-shell-attention)
  ;; Show busy shells too, not just pending ones.
  (setq agent-shell-attention-render-function
        #'agent-shell-attention-render-active)
  ;; Native macOS notifications through `alert' (already installed): its
  ;; `osx-notifier' style shells out to `osascript -e "display
  ;; notification ..."'.  `agent-shell-attention-notify-default' is not an
  ;; option here -- it needs `notifications-notify', whose D-Bus backend
  ;; this emacs-plus build was compiled without (`--without-dbus'), and
  ;; macOS has no org.freedesktop.Notifications daemon anyway.
  (setq agent-shell-attention-notify-function
        (lambda (_buffer title body)
          (require 'alert)
          (alert body :title title :style 'osx-notifier)))
  (agent-shell-attention-mode 1))

;;; Auto code suggestions in the agent-shell prompt (exhub-fim)
;;
;; `init-agent.el' is loaded before `init-exhub.el', which is what requires
;; `exhub-fim', so the whole block waits for that feature to be present.
;; Agent-shell buffers are comint transcripts, so suggestions are restricted
;; to the live input prompt by `agent-shell-exhub-fim-block-p'.

(with-eval-after-load 'exhub-fim
  (defun agent-shell-exhub-fim-block-p ()
    "Return non-nil when exhub-fim should not suggest anything.
Only the live prompt awaiting input is worth completing, and never while
the agent is streaming a response."
    (not (and (fboundp 'shell-maker-point-at-last-prompt-p)
              (shell-maker-point-at-last-prompt-p)
              (or (not (fboundp 'shell-maker-busy))
                  (not (shell-maker-busy))))))

  (defun agent-shell-exhub-fim-enable ()
    "Enable automatic exhub-fim suggestions in agent-shell buffers.
`exhub-fim-auto-suggestion-block-functions' is made buffer-local so the
prompt guard only applies here and keeps the global defaults."
    (setq-local exhub-fim-auto-suggestion-block-functions
                (cons #'agent-shell-exhub-fim-block-p
                      (default-value
                        'exhub-fim-auto-suggestion-block-functions)))
    (exhub-fim-auto-suggestion-mode 1))

  (add-hook 'agent-shell-mode-hook #'agent-shell-exhub-fim-enable)

  ;; In agent-shell `C-b' is `backward-char' and TAB jumps to the next item,
  ;; so the suggestion commands live under the free `C-c f' prefix.
  (with-eval-after-load 'agent-shell
    (let ((map (make-sparse-keymap)))
      (define-key map (kbd "TAB") #'exhub-fim-accept-suggestion)
      (define-key map (kbd "n") #'exhub-fim-next-suggestion)
      (define-key map (kbd "p") #'exhub-fim-previous-suggestion)
      (define-key map (kbd "m") #'exhub-fim-complete-with-minibuffer)
      (define-key map (kbd "d") #'exhub-fim-dismiss-suggestion)
      (define-key agent-shell-mode-map (kbd "C-c f") map))))

;;;###autoload
(defun agent-shell-kill ()
  "Kill the current agent shell buffer."
  (interactive)
  (unless (derived-mode-p 'agent-shell-mode)
    (user-error "Not in an agent shell buffer"))
  (agent-shell--clean-up)
  (kill-buffer (current-buffer)))

;;; Managing several shells in the same project
;;
;; `agent-shell-buffers' is ordered by recent use and
;; `agent-shell-project-buffers' keeps that order while narrowing to the
;; current project.  Cycling follows it, so `]' returns to the shell used
;; before the current one.

(defun my/agent-shell--show-shell (shell-buffer)
  "Show SHELL-BUFFER, preferring its viewport when configured."
  (switch-to-buffer
   (or (and agent-shell-prefer-viewport-interaction
            (agent-shell-viewport--buffer
             :shell-buffer shell-buffer
             :existing-only t))
       shell-buffer)))

(defun my/agent-shell--read-project-shell (prompt)
  "Read one of this project's shells with PROMPT.
Signal a `user-error' when the project has none, instead of letting the
picker fall back to shells from other projects."
  (let ((buffers (agent-shell-project-buffers)))
    (unless buffers
      (user-error "No agent shells in this project"))
    (agent-shell--read-shell-buffer :prompt prompt :buffers buffers)))

;;;###autoload
(defun my/agent-shell-switch (&optional project-only)
  "Switch to another agent shell.
With prefix argument, offer only shells from the current project."
  (interactive "P")
  (require 'agent-shell)
  (if project-only
      (my/agent-shell--show-shell
       (my/agent-shell--read-project-shell "Switch to project shell: "))
    (agent-shell-switch-buffer)))

;;;###autoload
(defun my/agent-shell-switch-project ()
  "Switch to another agent shell in the current project."
  (interactive)
  (my/agent-shell-switch t))

(defun my/agent-shell--cycle (step &optional all)
  "Show the shell STEP places away in `agent-shell-buffers' order.
STEP is 1 for the next shell and -1 for the previous.  Unless ALL is
non-nil, cycle this project's shells instead."
  (let* ((shells (or (and (not all) (agent-shell-project-buffers))
                     (agent-shell-buffers)))
         (count (length shells))
         (index (seq-position shells (agent-shell--current-shell))))
    (unless (> count 0)
      (user-error "No agent shells"))
    (my/agent-shell--show-shell
     (nth (if index
              (mod (+ index step) count)
            (if (> step 0) 0 (1- count)))
          shells))))

;;;###autoload
(defun my/agent-shell-next-shell (&optional all)
  "Switch to the next agent shell.
With prefix argument, cycle shells from every project."
  (interactive "P")
  (require 'agent-shell)
  (my/agent-shell--cycle 1 all))

;;;###autoload
(defun my/agent-shell-previous-shell (&optional all)
  "Switch to the previous agent shell.
With prefix argument, cycle shells from every project."
  (interactive "P")
  (require 'agent-shell)
  (my/agent-shell--cycle -1 all))

;; Shells die through `kill-buffer-hook' (`agent-shell--clean-up'), which
;; also kills their viewport, so plain `kill-buffer' is enough here.

;;;###autoload
(defun my/agent-shell-kill-others (&optional all)
  "Kill every agent shell except the current one.
With prefix argument, consider shells from every project.  When called
from a buffer that is not a shell, this kills all of the project's
shells."
  (interactive "P")
  (require 'agent-shell)
  (let* ((shells (or (and (not all) (agent-shell-project-buffers))
                     (agent-shell-buffers)))
         (current (agent-shell--current-shell))
         (victims (seq-remove (lambda (buffer) (eq buffer current)) shells)))
    (unless victims
      (user-error "No other agent shells"))
    (when (yes-or-no-p (format "Kill %d other agent shell%s? "
                               (length victims)
                               (if (= 1 (length victims)) "" "s")))
      (dolist (buffer victims)
        (when (buffer-live-p buffer)
          (kill-buffer buffer)))
      (message "Killed %d agent shell%s"
               (length victims)
               (if (= 1 (length victims)) "" "s")))))

;;;###autoload
(defun my/agent-shell-kill-all ()
  "Kill every agent shell.
The current shell goes last, so the others are killed from a live buffer."
  (interactive)
  (require 'agent-shell)
  (let* ((shells (agent-shell-buffers))
         (current (agent-shell--current-shell)))
    (unless shells
      (user-error "No agent shells"))
    (when (yes-or-no-p (format "Kill all %d agent shell%s? "
                               (length shells)
                               (if (= 1 (length shells)) "" "s")))
      (dolist (buffer (append (seq-remove (lambda (b) (eq b current)) shells)
                              (seq-filter (lambda (b) (eq b current)) shells)))
        (when (buffer-live-p buffer)
          (kill-buffer buffer)))
      (message "Killed %d agent shell%s"
               (length shells)
               (if (= 1 (length shells)) "" "s")))))

;;;###autoload
(defun my/agent-shell-rename ()
  "Rename the current agent shell, and its viewport when one exists.
The name is per-buffer: a shell restarted with `agent-shell-restart' gets
its generated name back."
  (interactive)
  (require 'agent-shell)
  (let* ((shell-buffer (or (agent-shell--current-shell)
                           (user-error "Not in an agent shell")))
         ;; Resolve the viewport before renaming: it is found by the shell
         ;; buffer's name, so the lookup only works while the old name is
         ;; still in place.
         (viewport-buffer (agent-shell-viewport--buffer
                           :shell-buffer shell-buffer
                           :existing-only t))
         (new-name (string-trim
                    (read-string "Rename shell to: " (buffer-name shell-buffer)))))
    (when (string-empty-p new-name)
      (user-error "Empty shell name"))
    (with-current-buffer shell-buffer
      (rename-buffer new-name t))
    (when (buffer-live-p viewport-buffer)
      (with-current-buffer viewport-buffer
        (rename-buffer (concat (buffer-name shell-buffer)
                               agent-shell-viewport--suffix)
                       t)))))

;;;###autoload
(defun projectile-insert-relative-path ()
  "Find a file using projectile and insert its relative path at point.
This function uses projectile's file finding mechanism but instead of
opening the file, it inserts the relative path from the project root at
the current cursor position. Also adds the selected file to the current
agent session."
  (interactive)
  (require 'projectile)
  (let* ((project-root (projectile-project-root))
         (files (projectile-project-files project-root))
         (selected-file (projectile-completing-read "Find file to insert path: " files)))
    (when selected-file
      (let ((relative-path (file-relative-name selected-file project-root)))
        (insert relative-path)
        (message "Inserted relative path: %s" relative-path)))))

;;;###autoload
(defun projectile-copy-relative-path ()
  "Find a file using projectile and copy its relative path to clipboard.
This function uses projectile's file finding mechanism but instead of
opening the file, it copies the relative path from the project root to
the kill ring."
  (interactive)
  (require 'projectile)
  (let* ((project-root (projectile-project-root))
         (files (projectile-project-files project-root))
         (selected-file (projectile-completing-read "Find file to copy path: " files)))
    (when selected-file
      (let ((relative-path (file-relative-name selected-file project-root)))
        (kill-new relative-path)
        (message "Copied relative path: %s" relative-path)))))



(defun agent-shell-fix-grammar ()
  "Fix grammar and spelling errors in the current agent-shell prompt input.

Replaces the unsubmitted input at the active shell prompt (or the region
in the shell buffer if one is active) with the LLM-corrected version via
the exhub-translate fix-grammar action."
  (interactive)
  (let* ((shell-buffer (or (agent-shell--current-shell)
                           (user-error "Not in an agent shell buffer")))
         (input (with-current-buffer shell-buffer (agent-shell--input))))
    (if (null input)
        (message "Nothing input, cancel grammar fix.")
      (with-current-buffer shell-buffer
        (let ((start (or (marker-position comint-accum-marker)
                         (process-mark (get-buffer-process (current-buffer)))))
              (end (point-max)))
          (kill-region start end)
          (goto-char start)
          (exhub-translate-query-translation-with-action
           input "origin" "EN" "fix-grammar"))))))


;;;###autoload
(defun agent-shell-posframe-translate-region-zh ()
  "Translate the region to Chinese and show the result in a posframe."
  (interactive)
  (exhub-translate-posframe "ZH"))


;;;###autoload
(transient-define-prefix agent-shell-transient-menu ()
  "Transient menu for Agent Shell commands."
  ["Agent Shell"
   ["Shell Control"
    ("s" "Start Agent Shell" agent-shell)
    ("k" "Kill Agent Shell" agent-shell-kill)
    ("R" "Reload Session" agent-shell-reload)
    ("m" "Switch Model" agent-shell-set-session-model)
    ("M" "Switch Mode" agent-shell-set-session-mode)
    ("c" "Cycle Mode" agent-shell-cycle-session-mode)
    ("p" "Switch Agent Profile" agent-shell-aiderdesk-set-agent-profile)
    ("a" "Autonomy Mode" agent-shell-aiderdesk-set-autonomy-mode)]
   ["Shells"
    ("n" "New Shell (this project)" agent-shell-new-shell)
    ("b" "Switch to Shell" my/agent-shell-switch)
    ("B" "Switch to Shell (project)" my/agent-shell-switch-project)
    ("]" "Next Shell (project)" my/agent-shell-next-shell)
    ("[" "Previous Shell (project)" my/agent-shell-previous-shell)
    ("x" "Kill Other Shells (project)" my/agent-shell-kill-others)
    ("X" "Kill All Shells" my/agent-shell-kill-all)
    ("N" "Rename Shell" my/agent-shell-rename)]
   ["Attention"
    ("j" "Jump to Shell Awaiting Reply" agent-shell-attention-jump)
    ("J" "Jump to Idle Shell" agent-shell-attention-jump-idle)
    ("d" "Shell Dashboard" agent-shell-attention-dashboard)]
   ["Send Content"
    ("f" "Send File (C-u: choose)" agent-shell-send-file)
    ("r" "Send Region" agent-shell-send-region)]
   ["History"
    ("h" "Input History (M-<up>/<down> cycles)" agent-shell-aiderdesk-input-history)]
   ["Exhub"
    ("i" "Fix Grammar" agent-shell-fix-grammar)
    ("z" "Translate Region to Chinese (Posframe)" agent-shell-posframe-translate-region-zh)]
   [
    "Context Manage"
    ("!" "Shell command" agent-shell-insert-shell-command-output)
    ("y" "Copy Relative Path" projectile-copy-relative-path)
    ("@" "Insert Relative Path" projectile-insert-relative-path)
    ]])

(defun my/agent-shell-menu ()
  "Load `agent-shell' and show its transient menu."
  (interactive)
  (require 'agent-shell)
  (call-interactively #'agent-shell-transient-menu))

(global-set-key (kbd "M-q") #'my/agent-shell-menu)

(provide 'my-agent)
;;; my-agent.el ends here
