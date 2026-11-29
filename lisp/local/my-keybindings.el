;;; my-keybindings.el --- Custom keybinding -*- lexical-binding: t -*-
;;; Commentary:
;;; Code:
;;custom keybinding
(global-set-key (kbd "C-\\") 'toggle-input-method)
(global-set-key (kbd "C-|") 'exhub-translate-insert)
(global-set-key (kbd "C-c j") 'avy-goto-word-or-subword-1)

(global-unset-key (kbd "S-SPC"))
(global-set-key (kbd "S-SPC") 'set-mark-command)

(global-unset-key (kbd "C-S-b"))
(global-set-key (kbd "C-S-b") 'ibuffer)

;; Try use counsel-grep to replace swiper

(global-unset-key (kbd "C-x b"))
(global-set-key (kbd "C-x b") 'blink-search-exhub)

(global-unset-key (kbd "C-s"))
(global-set-key (kbd "C-s") 'swiper-isearch)

;; `deadgrep' is bound here but declared nowhere, so a fresh package directory
;; (a new Emacs version) would leave C-f undefined.
(require-package 'deadgrep)
(global-set-key (kbd "C-f") 'deadgrep)

(global-set-key (kbd "C-`") 'projectile-find-file)

(global-set-key (kbd "C-S-f") 'xref-find-references)
(global-set-key (kbd "C-.") 'dumb-jump-go)
(global-set-key (kbd "C-,") 'dumb-jump-back)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; undo tree mode                                                         ;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; make ctrl-z undo
(global-set-key (kbd "C-z") 'undo)
;; make ctrl-Z redo
(global-set-key (kbd "C-S-z") 'redo)
(provide 'my-keybindings)
;;; my-keybindings.el ends here
