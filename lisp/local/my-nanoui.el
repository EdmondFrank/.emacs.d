;;; my-nanoui.el --- Try nanoui-emacs beside Appine -*- lexical-binding: t -*-
;;; Commentary:

;; nanoui-emacs is developed in ~/Code/nanoui-emacs and linked into
;; site-lisp/nanoui-emacs. `init-site-lisp' puts each *immediate* site-lisp
;; subdirectory on `load-path', which is the project root here, while the
;; elisp lives one level down in lisp/ -- so this file adds that one directory
;; and nothing else.
;;
;; Only elisp loads: the dynamic module is untouched until the first pane is
;; opened, so this costs no more at startup than the files themselves.
;;
;; Keys sit under `C-c n' rather than Appine's `C-x a', so both can be used
;; side by side; nothing here touches Appine's names or its find-file advice.

;;; Code:

(defconst my-nanoui-directory
  (expand-file-name "site-lisp/nanoui-emacs/" user-emacs-directory)
  "Where nanoui-emacs is linked into site-lisp.")

(add-to-list 'load-path (expand-file-name "lisp/" my-nanoui-directory))

(require 'nanoui-backend-web)           ; `nanoui-open-url' and the page's keys
(require 'nanoui-file)                  ; `nanoui-open-file', via `nanoui-file-types'
(require 'nanoui-debug)                 ; the page's console, `nanoui-page-eval', the report

(global-set-key (kbd "C-c n u") 'nanoui-open-url)
(global-set-key (kbd "C-c n o") 'nanoui-open-file)
(global-set-key (kbd "C-c n c") 'nanoui-console)
(global-set-key (kbd "C-c n e") 'nanoui-page-eval)
(global-set-key (kbd "C-c n d") 'nanoui-debug)

;; Deliberately not loaded here:
;;
;;   (require 'nanoui-org)     ; `C-c C-o' on a URL opens a pane, once
;;                             ; `nanoui-use-for-org-links' is on (default: off)
;;   (require 'nanoui-compat)  ; the appine-* names, for a configuration written
;;                             ; for Appine; provides `appine' itself, so it
;;                             ; replaces site-lisp/appine's when it loads

(provide 'my-nanoui)
;;; my-nanoui.el ends here