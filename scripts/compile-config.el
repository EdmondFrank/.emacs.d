;;; compile-config.el --- Byte-compile the config into elc/  -*- lexical-binding: t; -*-
;;; Commentary:
;; Run by scripts/compile-config.sh.  Compiles every file under lisp/ and
;; lisp/local/ into elc/ (mirroring the tree) instead of writing .elc files
;; beside the sources: lisp/ belongs to upstream, whose lisp/.dir-locals.el
;; sets `no-byte-compile' precisely to keep that tree clean.
;;; Code:

(setq package-user-dir
      (expand-file-name (format "elpa-%s.%s" emacs-major-version emacs-minor-version)
                        default-directory))
(package-initialize)

;; Upstream's lisp/.dir-locals.el is not ours to change; point the lookup at a
;; name that never exists so `no-byte-compile' does not suppress this build.
(setq dir-locals-file ".no-dir-locals-for-build")

;; Per-version, like `package-user-dir' (elpa-29.4 / elpa-30.2): .elc
;; byte-code is not portable across Emacs versions, so 29.4 and 30.2 can be used
;; side by side without either one loading the other's build.
(defvar my/compile-output
  (expand-file-name (format "elc-%s.%s/" emacs-major-version emacs-minor-version)
                    default-directory))

(setq byte-compile-dest-file-function
      (lambda (src)
        (let* ((root (expand-file-name "lisp/" default-directory))
               (abs (expand-file-name src)))
          (if (string-prefix-p root abs)
              (let ((dest (concat (file-name-sans-extension
                                   (expand-file-name (string-remove-prefix root abs)
                                                     my/compile-output))
                                  ".elc")))
                (make-directory (file-name-directory dest) t)
                dest)
            ;; Anything outside lisp/ -- a package being installed mid-build,
            ;; say -- keeps its own destination, or its .elc lands flat in the
            ;; build tree where it has no source beside it and is then reported
            ;; by the native compiler on every start.
            (if (fboundp 'byte-compile--default-dest-file)
                (byte-compile--default-dest-file src)
              (concat (file-name-sans-extension abs) ".elc"))))))

;; Helpers/macros the config's own files use at top level.  my-utils defines
;; the `after-load' alias to `with-eval-after-load' that third-party snippets
;; still call, and use-package's macros must exist before `use-package' forms
;; are compiled or they are emitted as plain function calls.
(dolist (f '("lisp/init-site-lisp.el" "lisp/init-utils.el" "lisp/init-elpa.el"
             "lisp/local/my-package.el" "lisp/local/my-utils.el"))
  (load (expand-file-name f default-directory) nil t))
(require 'use-package)
(defvar sanityinc/fullframe-mode)     ; defined by init-utils, used at top level

;; The config's own directories, so compile-time `(require 'init-…)' and
;; `(require 'my-…)' resolve exactly as they do at startup.
(dolist (d '("lisp/" "lisp/local/" "site-lisp/agent-shell/fork/" "site-lisp/exhub/vendor/acm/"))
  (add-to-list 'load-path (expand-file-name d default-directory) t))
(defvar *is-a-mac*)                  ; init.el's const, referenced at top level
(setq *is-a-mac* (eq system-type 'darwin))
(defvar org-capture-templates nil)   ; my-noter pushes onto it at load time

(let ((files (append (directory-files (expand-file-name "lisp" default-directory)
                                      t "\\.el\\'")
                     (directory-files (expand-file-name "lisp/local" default-directory)
                                      t "\\.el\\'"))))
  (dolist (f files)
    (byte-compile-file f)))

;; No sources are mirrored into the build tree, though that is what Emacs 30's
;; native compiler wants: it maps each loaded .elc back to its .el to find or
;; build the .eln, and warns "Cannot look up .eln file for X" when the source is
;; not beside the .elc.  Symlinking lisp/*.el into elc-<v>/ was tried and breaks
;; startup: the links are created after compilation, so `load-prefer-newer'
;; (set in init-preload-local.el) sees a "newer" source next to every .elc and
;; loads the .el instead, mixing interpreted and byte-compiled files until
;; `sanityinc/fullframe-mode' -- a macro defined in init-utils -- is applied as a
;; function from init-ibuffer.  The config therefore stays byte-code only, and
;; init-preload-local.el turns the compiler's report off.

(princ (format "\ncompiled %d files into %s\n"
               (length (directory-files-recursively my/compile-output "\\.elc\\'"))
               my/compile-output))
