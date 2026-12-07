;;; my-terminals.el --- Ghostel as the primary terminal  -*- lexical-binding: t; -*-

;;; Commentary:

;; Upstream's init-terminals.el keeps its eat setup and binds `C-c t' to
;; `sanityinc/eat-map'.  This layer adds ghostel (libghostty-vt, a native
;; module downloaded with `M-x ghostel-download-module') in place of vterm, and
;; takes `C-c t' over with an equivalent prefix map so both backends share one
;; key.  Ghostel buffers are named by directory, which keeps several terminals
;; readable in the buffer list.  Its sibling ghostel-tmux drives tmux control
;; mode through those same buffers (C-c t T / N / s / d / c), so panes are
;; ghostel terminals rather than a second terminal stack.

;;; Code:

(defvar my/terminal-map
  (let ((map (make-sparse-keymap)))
    (when (fboundp 'eat-other-window)
      (define-key map (kbd "t") #'eat-other-window))
    map)
  "Prefix map for terminal commands, bound to `C-c t'.")

;; A keymap held in a variable is not a keymap as far as `key-binding' is
;; concerned: the symbol needs the map in its function cell too, otherwise
;; `C-c t' resolves to the symbol itself, which fails as a command with
;; "Wrong type argument: commandp".  Upstream does the same for
;; `sanityinc/eat-map'.
(fset 'my/terminal-map my/terminal-map)

(defvar-local my/ghostel--screen-title-tail ""
  "Bytes held back at the end of one `ghostel-write-output' call.
An incomplete `ESC k ... ST' screen title, or a lone ESC that may begin
one, is written with the next chunk.")

(when (maybe-require-package 'ghostel)
  (setq ghostel-buffer-name-function #'ghostel-buffer-name-by-directory)

  ;; libghostty (module 0.67.0) does not read `ESC k ... ST' -- the "screen"
  ;; window-title sequence -- as a title; it draws the title text into the
  ;; grid.  Inside tmux `$TERM' is screen-*, the branch of oh-my-zsh's
  ;; termsupport that emits that sequence, so every command titles the window
  ;; and leaves its first word on the next line (`seq 1 5' renders as "seq1",
  ;; `ls' as "lsci-...").  The xterm OSC 2 title arrives too, so dropping the
  ;; screen one loses nothing; the tail is kept per buffer because a sequence
  ;; can straddle two writes.

  (defun my/ghostel--strip-screen-titles (bytes)
    "Return BYTES without `ESC k ... ST' screen window titles.
A chunk that ends inside such a sequence is held in
`my/ghostel--screen-title-tail' until the rest arrives."
    (let* ((data (if (zerop (length my/ghostel--screen-title-tail))
                     bytes
                   (concat my/ghostel--screen-title-tail bytes)))
           (pos 0)
           (out nil))
      (setq my/ghostel--screen-title-tail "")
      (catch 'done
        (while t
          (let ((start (string-search "\033k" data pos)))
            (unless start
              (push (substring data pos) out)
              (throw 'done nil))
            (push (substring data pos start) out)
            (let ((end (or (string-search "\a" data (+ start 2))
                           (when-let* ((st (string-search "\033\\" data (+ start 2))))
                             (+ st 2)))))
              (cond
               ((null end)
                ;; Unterminated: hold the rest for the next chunk, unless it
                ;; is implausibly long for a title.
                (if (> (- (length data) start) 4096)
                    (push (substring data start) out)
                  (setq my/ghostel--screen-title-tail (substring data start)))
                (throw 'done nil))
               (t (setq pos end)))))))
      (let ((result (apply #'concat (nreverse out))))
        ;; A lone trailing ESC may be the first byte of a split `ESC k'.
        (if (and (> (length result) 0)
                 (eq (aref result (1- (length result))) ?\033))
            (progn
              (setq my/ghostel--screen-title-tail
                    (concat "\033" my/ghostel--screen-title-tail))
              (substring result 0 -1))
          result))))

  (defun my/ghostel--write-output-strip-titles (orig bytes &optional no-reply)
    "Call ORIG on BYTES with screen window titles removed."
    (funcall orig (my/ghostel--strip-screen-titles bytes) no-reply))

  (unless (advice-member-p #'my/ghostel--write-output-strip-titles
                           'ghostel-write-output)
    (advice-add 'ghostel-write-output :around
                #'my/ghostel--write-output-strip-titles))

  ;; tmux control mode on top of the same terminals (site-lisp/ghostel-tmux):
  ;; `ghostel-tmux-attach' turns a running session into pane buffers, each a
  ;; real ghostel buffer, and `ghostel-tmux-takeover-mode' makes `tmux -CC'
  ;; typed in a ghostel shell become the controller instead.  The library
  ;; loads in ~30 ms and only adds the `C-t' prefix inside pane buffers.
  (require 'ghostel-tmux)

  ;; Tabs as tmux's status line would draw them: index, name, bell (`!') or
  ;; unseen output (`#'), then the program's OSC 9;4 progress.
  (setq ghostel-tmux-tab-name-function
        (lambda (window)
          (format "%s: %s%s%s"
                  (plist-get window :index)
                  (plist-get window :name)
                  (cond ((plist-get window :bell) " !")
                        ((plist-get window :activity) " #")
                        (t ""))
                  (or (plist-get window :status) "")))
        ;; A detach keeps the panes as read-only snapshots, so scrollback
        ;; survives it and re-attaching makes them live again.
        ghostel-tmux-keep-detached-panes t)

  (ghostel-tmux-takeover-mode 1)

  ;; `ghostel-tmux--active-controller' only looks at the current buffer, so
  ;; `ghostel-tmux-switch-session', `ghostel-tmux-detach' and the `C-t' prefix
  ;; fail with "No active controller" whenever the pane buffer is not the
  ;; selected one -- after the pane failed to take the window (tmux reports it
  ;; asynchronously), or after switching to another buffer.  Fall back to a
  ;; live session: one whose pane a window shows, else the one whose pane was
  ;; used most recently, else the only one.
  (defun my/ghostel-tmux--fallback-controller ()
    "Return the live tmux controller to act on from outside a pane buffer."
    (let ((controllers (ghostel-tmux-controllers)))
      (or (cl-loop for window in (window-list nil 'nomini)
                   for controller = (ghostel-tmux-controller (window-buffer window))
                   when (memq controller controllers)
                   return controller)
          (cl-loop for buffer in (buffer-list)
                   for controller = (ghostel-tmux-controller buffer)
                   when (memq controller controllers)
                   return controller)
          (car controllers))))

  (defun my/ghostel-tmux--active-controller-anywhere (function)
    "Call FUNCTION, falling back to `my/ghostel-tmux--fallback-controller'."
    (or (funcall function) (my/ghostel-tmux--fallback-controller)))

  (unless (advice-member-p #'my/ghostel-tmux--active-controller-anywhere
                           'ghostel-tmux--active-controller)
    (advice-add 'ghostel-tmux--active-controller :around
                #'my/ghostel-tmux--active-controller-anywhere))

  (defun my/ghostel-mode-setup ()
    "Keys ghostel buffers kept from the old vterm hook."
    (local-set-key (kbd "C-\\") 'toggle-input-method)
    (local-set-key (kbd "<C-left>") 'windmove-left)
    (local-set-key (kbd "<C-right>") 'windmove-right)
    (local-set-key (kbd "<C-up>") 'windmove-up)
    (local-set-key (kbd "<C-down>") 'windmove-down))

  (add-hook 'ghostel-mode-hook #'my/ghostel-mode-setup)

  (with-eval-after-load 'project
    (define-key project-prefix-map (kbd "m") #'ghostel-project)
    (define-key project-prefix-map (kbd "M") #'ghostel-project-list-buffers)
    (add-to-list 'project-switch-commands '(ghostel-project "Ghostel") t)
    (add-to-list 'project-switch-commands '(ghostel-project-list-buffers "Ghostel buffers") t)
    ;; `project-kill-buffers' (C-x p k) stops the project's terminals too
    (add-to-list 'project-kill-buffer-conditions '(derived-mode . ghostel-mode)))

  (define-key my/terminal-map (kbd "g") #'ghostel)
  (define-key my/terminal-map (kbd "G") #'ghostel-new)
  (define-key my/terminal-map (kbd "n") #'ghostel-next)
  (define-key my/terminal-map (kbd "p") #'ghostel-previous)
  (define-key my/terminal-map (kbd "l") #'ghostel-list-buffers)
  (define-key my/terminal-map (kbd "T") #'ghostel-tmux-attach)
  (define-key my/terminal-map (kbd "N") #'ghostel-tmux-new)
  (define-key my/terminal-map (kbd "s") #'ghostel-tmux-switch-session)
  (define-key my/terminal-map (kbd "d") #'ghostel-tmux-detach)
  (define-key my/terminal-map (kbd "c") #'ghostel-tmux-capture))

(global-set-key (kbd "C-c t") 'my/terminal-map)

(provide 'my-terminals)
;;; my-terminals.el ends here