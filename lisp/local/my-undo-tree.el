;;; my-undo-tree.el --- undo tree mode -*- lexical-binding: t -*-
;;; Commentary:
;;; Code:
(require-package 'undo-tree)
;; Global settings (defaults)
(global-undo-tree-mode 1)
(defalias 'redo 'undo-tree-redo)

;; Prevent undo tree files from polluting your git repo
(setq undo-tree-history-directory-alist '(("." . "~/.emacs.d/undo")))

;; Serialising the history must not run away.
;;
;; `undo-tree-serialize' (save format 1) writes each node's changeset with a
;; plain `prin1'.  Undo changesets share structure (and can contain circular
;; references, e.g. strings carrying text properties), and `prin1' without
;; `print-circle' expands every shared sub-object in full: one node holding a
;; 24-level shared list printed 184 MB in 8s here, and a slightly bigger
;; history pins Emacs at 100% CPU inside print_object with no way out but C-g
;; -- hit through `undo-tree-save-history-from-hook' on `kill-buffer', which is
;; why the buffer could not be closed.  `print-circle' prints shared objects as
;; #N=/#N# labels (306 bytes instead of 184 MB) and `read' reads them back
;; because `read-circle' is t by default.
;;
;; The older v0 serializer already binds `print-circle'; only v1 forgot it.
(defun my-undo-tree--serialize-with-print-circle (orig &rest args)
  "Call ORIG with ARGS, printing shared structure as #N= references."
  (let ((print-circle t)
        ;; Keep the data complete: truncating it would corrupt the history.
        (print-length nil)
        (print-level nil))
    (apply orig args)))

(dolist (fn '(undo-tree-serialize undo-tree-serialize-old-format))
  (unless (advice-member-p #'my-undo-tree--serialize-with-print-circle fn)
    (advice-add fn :around #'my-undo-tree--serialize-with-print-circle)))

(provide 'my-undo-tree)
;;; my-undo-tree.el ends here
