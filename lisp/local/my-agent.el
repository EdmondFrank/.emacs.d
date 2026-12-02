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
   ["Send Content"
    ("f" "Send File (C-u: choose)" agent-shell-send-file)
    ("r" "Send Region" agent-shell-send-region)]
   ["History"
    ("h" "Input History (M-<up>/<down> cycles)" agent-shell-aiderdesk-input-history)]
   ["Exhub"
    ("i" "Fix Grammar" agent-shell-fix-grammar)
    ("p" "Translate Region to Chinese (Posframe)" agent-shell-posframe-translate-region-zh)]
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
