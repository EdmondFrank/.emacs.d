;;; my-terminals.el --- Ghostel as the primary terminal  -*- lexical-binding: t; -*-

;;; Commentary:

;; Upstream's init-terminals.el keeps its eat setup and binds `C-c t' to
;; `sanityinc/eat-map'.  This layer adds ghostel (libghostty-vt, a native
;; module downloaded with `M-x ghostel-download-module') in place of vterm, and
;; takes `C-c t' over with an equivalent prefix map so both backends share one
;; key.  Ghostel buffers are named by directory, which keeps several terminals
;; readable in the buffer list.

;;; Code:

(defvar my/terminal-map
  (let ((map (make-sparse-keymap)))
    (when (fboundp 'eat-other-window)
      (define-key map (kbd "t") #'eat-other-window))
    map)
  "Prefix map for terminal commands, bound to `C-c t'.")

;; A keymap held in a variable is not a keymap as far as `key-binding' is
;; concerned: the symbol needs the map in its function cell too, otherwise
;; `C-c t' resolves to the symbol itself, which fails as a command with
;; "Wrong type argument: commandp".  Upstream does the same for
;; `sanityinc/eat-map'.
(fset 'my/terminal-map my/terminal-map)

(when (maybe-require-package 'ghostel)
  (setq ghostel-buffer-name-function #'ghostel-buffer-name-by-directory)

  (defun my/ghostel-mode-setup ()
    "Keys ghostel buffers kept from the old vterm hook."
    (local-set-key (kbd "C-\\") 'toggle-input-method)
    (local-set-key (kbd "<C-left>") 'windmove-left)
    (local-set-key (kbd "<C-right>") 'windmove-right)
    (local-set-key (kbd "<C-up>") 'windmove-up)
    (local-set-key (kbd "<C-down>") 'windmove-down))

  (add-hook 'ghostel-mode-hook #'my/ghostel-mode-setup)

  (with-eval-after-load 'project
    (define-key project-prefix-map (kbd "m") #'ghostel-project)
    (define-key project-prefix-map (kbd "M") #'ghostel-project-list-buffers)
    (add-to-list 'project-switch-commands '(ghostel-project "Ghostel") t)
    (add-to-list 'project-switch-commands '(ghostel-project-list-buffers "Ghostel buffers") t)
    ;; `project-kill-buffers' (C-x p k) stops the project's terminals too
    (add-to-list 'project-kill-buffer-conditions '(derived-mode . ghostel-mode)))

  (define-key my/terminal-map (kbd "g") #'ghostel)
  (define-key my/terminal-map (kbd "G") #'ghostel-new)
  (define-key my/terminal-map (kbd "n") #'ghostel-next)
  (define-key my/terminal-map (kbd "p") #'ghostel-previous)
  (define-key my/terminal-map (kbd "l") #'ghostel-list-buffers))

(global-set-key (kbd "C-c t") 'my/terminal-map)

(provide 'my-terminals)
;;; my-terminals.el ends here