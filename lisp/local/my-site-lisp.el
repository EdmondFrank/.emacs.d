;;; my-site-lisp.el --- Resolve project libraries before the package dirs  -*- lexical-binding: t; -*-
;;; Commentary:

;; `init-site-lisp' runs before `init-elpa', and `package-initialize' then
;; pushes one directory per installed package (~265 here) in front of every
;; site-lisp directory.  A `require' of a project library therefore has to stat
;; the whole elpa list before it finds the file -- 4-6 ms per lookup -- and
;; startup reads 60 files from site-lisp/.
;;
;; Promoting the directories startup actually reads back to the front takes
;; ~200 ms off the ~1.9 s batch start (scripts/bench-startup.sh 5).  The other
;; site-lisp trees stay behind the package dirs, where they cost nothing until
;; first use; if one later becomes a startup dependency it still resolves, just
;; through the long path, so this list only affects speed.
;;
;; No name shadowing changes: these trees provide `exhub', `citre', `nanoui',
;; `websocket' and `yasnippet', none of which exists in elpa-<v>/ or in Emacs
;; itself.  (The site-lisp trees that *do* collide with installed packages --
;; acp, shell-maker, rime -- are deliberately not promoted.)
;;
;; `site-lisp/nanoui-emacs/lisp' and `site-lisp/exhub/vendor/acm' are not
;; listed: `my-nanoui' and `my-exhub-lsp' add those one level down, after this
;; file runs, which already puts them at the front.

;;; Code:

(dolist (rel '("site-lisp/exhub"
               "site-lisp/citre"
               "site-lisp/nanoui-emacs"
               "site-lisp/emacs-websocket"
               "site-lisp/yasnippet"))
  (let ((dir (directory-file-name (expand-file-name rel user-emacs-directory))))
    (when (member dir load-path)
      (setq load-path (cons dir (delete dir load-path))))))

(provide 'my-site-lisp)
;;; my-site-lisp.el ends here