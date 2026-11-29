;;; my-appine.el --- Basic support for Appine -*- lexical-binding: t -*-
;;; Commentary:
;;; Code:

(add-to-list 'load-path (expand-file-name "site-lisp/appine" user-emacs-directory))

;; `appine' costs ~0.9s to load and is only reached through the keys below (and
;; the find-file advice, which autoloads `appine-open-file' on demand).
(autoload 'appine "appine" "Browse the project/buffer tree with Appine." t)
(autoload 'appine-open-url "appine" "Open URL in Appine." t)
(autoload 'appine-open-file "appine" "Open FILE in Appine." t)

(with-eval-after-load 'appine
  (setq appine-use-for-org-links t))

(global-set-key (kbd "C-x a a") 'appine)
(global-set-key (kbd "C-x a u") 'appine-open-url)
(global-set-key (kbd "C-x a o") 'appine-open-file)

(defun appine-open-pdf-advice (orig-fn file &rest args)
  "Open PDF files with Appine instead of the default Emacs viewer."
  (if (and (stringp file)
           (string-match-p "\\.pdf\\'" file)
           (called-interactively-p 'interactive))
      (appine-open-file file)
    (apply orig-fn file args)))

;; Route PDFs opened via find-file to Appine's PDFKit viewer
(advice-add #'find-file :around #'appine-open-pdf-advice)

(provide 'my-appine)
;;; my-appine.el ends here
