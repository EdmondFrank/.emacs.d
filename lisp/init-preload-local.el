;;; init-preload-local.el --- Fork settings that must run before the module list -*- lexical-binding: t -*-

;;; Commentary:

;; Upstream init.el loads this file right after init-elpa/init-exec-path and
;; before any language module, so it is the place for settings that later
;; modules depend on.
;;
;; The one rule of this configuration (see FORK.org): no file owned by
;; purcell/emacs.d is edited.  Everything here and in lisp/local/ is ours.

;;; Code:

(add-to-list 'load-path
             (expand-file-name "local"
                               (file-name-directory (or load-file-name buffer-file-name))))

;; init-site-lisp added the project libraries before package.el ran, so the
;; package dirs ended up in front of them; put the ones startup reads first.
(require 'my-site-lisp)

;; Byte-compiled copies of lisp/ and lisp/local/ (scripts/compile-config.sh)
;; live in elc-<major>.<minor>/, mirroring the source tree.  Prepend them so
;; every `require' after this point picks up the .elc instead of interpreting
;; 100+ source files.  `load-prefer-newer' makes an edited-but-not-recompiled
;; source win, so a forgotten build can never run stale byte-code.
(let ((elc (expand-file-name (format "elc-%s.%s/" emacs-major-version emacs-minor-version)
                             user-emacs-directory)))
  (when (file-directory-p elc)
    (add-to-list 'load-path elc)
    (add-to-list 'load-path (expand-file-name "local/" elc))
    (setq load-prefer-newer t)))

;; The build tree holds .elc whose sources stay in lisp/, so at every start the
;; loader cannot map them to an .eln and queues one warning per file ("Cannot
;; look up .eln file for ... because no source file was found for it", see
;; `maybe_swap_for_eln' in src/lread.c).  Two traps:
;;
;;  * `native-comp-warning-on-missing-source' nil does NOT silence it: the C
;;    code then falls through to `comp-el-to-eln-rel-filename' with the missing
;;    .el.gz as its argument, so loading the .elc signals `file-missing'.  Leave
;;    that variable alone, it must stay t.
;;  * The entries are queued rather than displayed, so `warning-suppress-types'
;;    never sees them.  `delayed-warnings-hook' is the documented place to
;;    intervene (startup.el runs it right after `after-init-hook'); dropping
;;    only our entries there leaves every other delayed warning intact.
;;
;; The async job reports are a separate knob; `comp-run' declares it with a
;; delayed initializer that re-applies the default when the file loads, so a
;; bare `setq' here is not enough.
(setq native-comp-async-report-warnings-errors nil)
(with-eval-after-load 'comp-run
  (setq native-comp-async-report-warnings-errors nil))

(defun my/drop-eln-lookup-warnings ()
  "Remove the .eln look-up warnings from `delayed-warnings-list'.
The loader queues one per .elc in elc-<version>/ because its source lives in
lisp/ rather than beside it.  Only that exact message from the
`native-compiler' type is dropped."
  (let (kept)
    (dolist (warning delayed-warnings-list)
      (unless (and (eq (car-safe warning) 'native-compiler)
                   (stringp (cadr warning))
                   (string-prefix-p "Cannot look up .eln file for "
                                    (cadr warning)))
        (push warning kept)))
    (setq delayed-warnings-list (nreverse kept))))

(add-hook 'delayed-warnings-hook #'my/drop-eln-lookup-warnings)

;; `init-recentf' enables `recentf-mode' during startup, which by default also
;; runs `recentf-cleanup'.  Cleanup stats every entry, and one remote (TRAMP)
;; path in the list is enough to load all of TRAMP here -- 0.2 s of startup for
;; nothing.  A number means "clean up after that many idle seconds", so the
;; list still gets tidied, just not on the startup path.
(setq recentf-auto-cleanup 300)

;; This fork completes in the minibuffer with ivy/counsel (see my-ivy.el), not
;; with vertico/embark/consult.  Marking the feature as provided turns
;; upstream init.el's `(require 'init-minibuffer)' into a no-op without
;; touching that file.  Delete this line to get upstream's stack back.
(provide 'init-minibuffer)

;; Package archives (mirrors) and use-package must be in place before the
;; module list below starts calling `require-package'.
(require 'my-package)

;; GUI Emacs.app does not inherit a login shell's environment: pull an explicit
;; allow-list of secrets from the envless vault before anything reads a key.
(require 'my-envless)

;; A stable emacsclient socket: the default lives under the GUI session's
;; $TMPDIR, which SSH sessions cannot reach.
(setq server-auth-dir (expand-file-name "server/" user-emacs-directory)
      server-socket-dir (expand-file-name "server/" user-emacs-directory))

;; The mirrored archives ship tarballs this setup has always installed without
;; signature checks (upstream's CI sets the same value); keeping the behaviour
;; explicit rather than silently relaxing it elsewhere.
(setq package-check-signature nil)

(provide 'init-preload-local)
;;; init-preload-local.el ends here