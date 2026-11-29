;;; my-input.el --- Use smart input method -*- lexical-binding: t -*-
;;; Commentary:

;; `rime' only guesses the directory holding `emacs-module.h' for source builds
;; and `$emacs_dir', so a Homebrew/cask build needs it spelled out -- and the
;; path differs between the cask app and a versioned keg.
(defun my/rime-module-header-root ()
  "Directory containing this Emacs's `emacs-module.h', or nil if unknown."
  (let ((header (locate-file "emacs-module.h"
                             (append (file-expand-wildcards "/opt/homebrew/opt/emacs-plus*/include/")
                                     (file-expand-wildcards "/usr/local/opt/emacs*/include/")
                                     '("/Applications/Emacs.app/Contents/Resources/include/"))
                             nil t)))
    (and header (file-name-directory header))))

(if (eq system-type 'darwin)
    ;; macOS specific settings
    (progn
      ;; Not installed by any `use-package' form below, so a fresh package
      ;; directory (new Emacs version) needs it pulled in explicitly.
      (require-package 'sis)
      (require 'sis)
      (sis-ism-lazyman-config
       "com.apple.keylayout.ABC"
       "com.apple.inputmethod.SCIM.ITABC")
      (sis-global-respect-mode)
      (sis-global-cursor-color-mode)
      ;; Set before `rime' loads: its `defcustom' keeps an existing value.
      (setq rime-emacs-module-header-root (my/rime-module-header-root))
      (use-package rime
        :custom
        (rime-librime-root "/opt/homebrew")
        (default-input-method "rime")
        (rime-show-candidate 'posframe)))
  (when (eq system-type 'gnu/linux)
    ;; Linux specific settings
    (add-to-list 'load-path (expand-file-name "site-lisp/emacs-rime" user-emacs-directory))
    (require 'rime)
    (setq rime-user-data-dir "~/.config/fcitx/rime")
    (setq rime-posframe-properties
          (list :background-color "#333333"
                :foreground-color "#dcdccc"
                :font "WenQuanYi Micro Hei Mono-14"
                :internal-border-width 10))
    (setq default-input-method "rime"
          rime-show-candidate 'posframe)))

(provide 'my-input)
;;; my-input.el ends here
