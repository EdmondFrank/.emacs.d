;;; bench-init.el --- Load this config in batch and report timings  -*- lexical-binding: t; -*-
;;; Commentary:
;; Loaded by scripts/bench-startup.sh.  Prints total init time, the slowest
;; `require's (via init-benchmarking.el) and a few relevant knobs, so a change
;; can be measured instead of guessed at.
;;; Code:

(setq url-show-status nil)

(let ((start (current-time))
      (source-p (getenv "BENCH_SOURCE")))
  (load-file (expand-file-name "init.el" user-emacs-directory))
  (run-hooks 'after-init-hook)
  (princ (format "total           %7.0f ms%s\n"
                 (* 1000 (float-time (time-since start)))
                 (if source-p "  (source)" "")))
  (princ (format "gcmh-threshold  %s\n" (or gcmh-high-cons-threshold "none")))
  (princ (format "jit-lock-defer  %s\n" jit-lock-defer-time))
  (princ (format "packages        %d\n" (length package-alist)))
  (princ (format "features        %d\n" (length features)))
  (princ "slowest requires:\n")
  (dolist (e (seq-take (sort (copy-sequence sanityinc/require-times)
                             (lambda (a b) (> (nth 2 a) (nth 2 b))))
                       15))
    (princ (format "  %7.0f ms  %s\n" (nth 2 e) (nth 0 e)))))
