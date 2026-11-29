;;; my-treesitter.el --- Grammar sources for the TS modes in use -*- lexical-binding: t -*-

;;; Commentary:

;; Upstream's init-treesitter.el only *scans* ~/.emacs.d/tree-sitter/ for
;; libtree-sitter-* libraries, so a grammar that is not there yet makes Emacs
;; warn as soon as the corresponding -ts-mode is used ("Cannot activate
;; tree-sitter, because language grammar for go is unavailable").  Emacs 30 does
;; not ship the list of upstream repositories that 31 has, so name the ones this
;; config needs here and install them with
;;
;;   M-x treesit-install-language-grammar RET go RET
;;
;; (or the same in --batch).  Add an entry when another -ts-mode complains.

;;; Code:

(with-eval-after-load 'treesit
  (setq treesit-language-source-alist
        '((go    "https://github.com/tree-sitter/tree-sitter-go")
          (gomod "https://github.com/camdencheek/tree-sitter-go-mod"))))

(provide 'my-treesitter)
;;; my-treesitter.el ends here