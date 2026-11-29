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

;; The build tree holds .elc with their sources left in lisp/, so Emacs 30's
;; native compiler cannot map them to an .eln and reports one C-level warning per
;; file at every start ("Cannot look up .eln file for ... because no source file
;; was found for it").  No Lisp variable silences that check; this only stops the
;; reports (the config stays byte-code only -- see scripts/compile-config.el for
;; why mirroring the sources in does not work).  Note that `comp-run' declares
;; the variable with a delayed initializer which re-applies its default when that
;; file loads, so a bare `setq' here is not enough.
(setq native-comp-async-report-warnings-errors nil)
(with-eval-after-load 'comp-run
  (setq native-comp-async-report-warnings-errors nil))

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