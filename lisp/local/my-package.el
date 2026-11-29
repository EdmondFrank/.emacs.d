;;; my-package.el --- Initialize package configurations.	-*- lexical-binding: t -*-
;;; Commentary:
;;
;; Emacs Package management configurations.
;;

;;; Code:
;; The Tsinghua mirror is much faster here, but its MELPA index is refreshed
;; ahead of the tarballs it mirrors, so a fresh install can hit
;; `file-error "Not found"` on a package the index advertises.  Set
;; EMACS_OFFICIAL_ELPA=1 to bootstrap from the upstream archives instead
;; (needed for the first start of a new Emacs version, see FORK.org).
(defvar my/use-official-elpa (getenv "EMACS_OFFICIAL_ELPA"))

;; Set before the `use-package' bootstrap below, which refreshes the archives.
(setq package-archives
      (if my/use-official-elpa
          '(("gnu"    . "https://elpa.gnu.org/packages/")
            ("nongnu" . "https://elpa.nongnu.org/nongnu/")
            ("melpa"  . "https://melpa.org/packages/"))
        '(("gnu"    . "https://mirrors.tuna.tsinghua.edu.cn/elpa/gnu/")
          ("nongnu" . "https://mirrors.tuna.tsinghua.edu.cn/elpa/nongnu/")
          ("melpa"  . "https://mirrors.tuna.tsinghua.edu.cn/elpa/melpa/"))))

;; Setup `use-package'
(unless (package-installed-p 'use-package)
  (package-refresh-contents)
  (package-install 'use-package))

;; Should set before loading `use-package'
(eval-and-compile
  (setq use-package-always-ensure t)
  (setq use-package-always-defer t)
  (setq use-package-expand-minimally t)
  (setq use-package-enable-imenu-support t))

(eval-when-compile
  (require 'use-package))

;; `require-package' falls back to a full `package-refresh-contents' -- several
;; seconds of network -- when a package name is absent from the archives.  MELPA
;; has since dropped names this config still asks for (`docker-compose-mode' in
;; upstream's init-docker.el), so every start paid that price.  The archive list
;; is already populated by the time modules run, so an unknown name is simply
;; not installable: report it and skip the refresh.
(defun my/require-package-skip-unknown (orig package &optional min-version no-refresh)
  "Call ORIG unless PACKAGE is unknown to the populated archives."
  (if (and package-archive-contents
           (not (assoc package package-archive-contents)))
      (progn
        (when init-file-debug
          (message "Package `%s' is in no known archive, not installing" package))
        nil)
    (funcall orig package min-version no-refresh)))

(with-eval-after-load 'init-elpa
  (advice-add 'require-package :around #'my/require-package-skip-unknown))

(provide 'my-package)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; my-package.el ends here
