;;; my-nanoui.el --- the native views: a pane, its page, its files -*- lexical-binding: t -*-
;;; Commentary:

;; nanoui-emacs is developed in ~/Code/nanoui-emacs and linked into
;; site-lisp/nanoui-emacs. `init-site-lisp' puts each *immediate* site-lisp
;; subdirectory on `load-path', which is the project root here, while the
;; elisp lives one level down in lisp/ -- so this file adds that one directory
;; and nothing else.
;;
;; Appine is retired: its checkout is out of site-lisp, nothing requires it,
;; and no `appine-*' name and no compatibility shim is loaded. What it did this
;; file does directly -- a web page, a pdf, a document QuickLook draws, each a
;; pane in a buffer of its own:
;;
;;   C-x a u   a URL in a pane        C-x a o   a file, by what claims it
;;   C-x a a   the web home
;;
;; `C-x a' because that is where the fingers already are, now bound to
;; nanoui's own commands. `C-c n' is the toolkit's door: the page's console,
;; `nanoui-page-eval', `nanoui-debug', and the cheatsheet of the keys a page
;; takes. The RSS reader is a key away too, once there is a feed file to read:
;; `(setq nanoui-rss-path "~/GTD/elfeed.org")' and `C-x a r'.
;;
;; Only elisp loads at startup: the dynamic module is untouched until the first
;; pane is opened, so this costs no more than the files themselves.

;;; Code:

(require 'subr-x)

(defconst my-nanoui-directory
  (expand-file-name "site-lisp/nanoui-emacs/" user-emacs-directory)
  "Where nanoui-emacs is linked into site-lisp.")

(add-to-list 'load-path (expand-file-name "lisp/" my-nanoui-directory))

;; The front door: a page, the page's keyboard, files by type, the tools.
(require 'nanoui-backend-web)           ; `nanoui-open-url', and the page's keys
(require 'nanoui-surfing)               ; the page's keyboard; `C-c n k' shows it
(require 'nanoui-file)                  ; `nanoui-open-file', via `nanoui-file-types'
(require 'nanoui-backend-pdf)           ; a pdf, by its page -- and its row in the table
(require 'nanoui-backend-preview)       ; a .docx, an .epub, a video: QuickLook's, docked
(require 'nanoui-org)                   ; `C-c C-o' on a URL, once the switch below
(require 'nanoui-debug)                 ; the page's console, `nanoui-page-eval', the report

(global-set-key (kbd "C-x a u") 'nanoui-open-url)
(global-set-key (kbd "C-x a o") 'nanoui-open-file)
(global-set-key (kbd "C-x a a") 'nanoui-web-home)

(global-set-key (kbd "C-c n c") 'nanoui-console)
(global-set-key (kbd "C-c n e") 'nanoui-page-eval)
(global-set-key (kbd "C-c n d") 'nanoui-debug)
(global-set-key (kbd "C-c n k") 'nanoui-surfing-cheatsheet) ; the keys a page takes

;; An org link to the web, or to a file a backend claims, follows into a pane.
(setq nanoui-use-for-org-links t)

;; A pdf, a .docx, whatever `nanoui-file-types' claims, opens in a pane even
;; when `find-file' is what asked for it.
(defun my-nanoui-open-pdf-advice (orig-fn file &rest args)
  "Open PDF files in a pane instead of the default Emacs viewer."
  (if (and (stringp file)
           (string-match-p "\\.pdf\\'" file)
           (called-interactively-p 'interactive))
      (nanoui-open-file file)
    (apply orig-fn file args)))

(advice-add #'find-file :around #'my-nanoui-open-pdf-advice)

;; Surfingkeys on a pane's page. `nanoui-surfing-mode' comes on with every web
;; buffer, and the page takes these keys while the pointer is over it -- or
;; after a press into it. In the buffer they are behind C-c s
;; (`nanoui-surfing-prefix'), so f is still `nanoui-web-forward' there:
;;
;;   j k h l   scroll a line             f  F   label what is clickable:
;;   d u       scroll half a page                follow it, or open a buffer
;;   gg G      the top, the bottom       i  gi  type in the first field
;;   0 $       the left, the right edge  y  Y   yank the selection, the URL
;;   H L       back, forward             o  O   open a URL here, elsewhere
;;   p P       open the clipboard's URL  gu     the parent URL
;;   e         the field, in Emacs        r      reload
;;   Esc       give the keyboard back to Emacs (C-g does too)
;;
;; Two rules make it safe to leave on: a field keeps its own typing, so a form
;; is still a form; and Command, Control and Option are never taken, so C-x,
;; C-c, C-h, M-x and C-g leave the page as they always did -- those are checked
;; before WebKit sees them. With no page, or in a terminal Emacs, it is a no-op.
;;
;; It is a map, not a monolith: a key takes an action the page half knows (see
;; `C-c n k' for the list, and who does what) or one of your own --
;;
;;   (nanoui-surfing-define-key "x" "read-later")
;;   (nanoui-surfing-define-action "read-later" #'my-read-later)
;;
;; -- and your function is called with whatever detail the page sent: a URL,
;; the text it selected. That is how `F' reaches `nanoui-open-url' with the
;; link's own address. `docs/surfing.md' in the project is the reference.

;;; Fixing a field's grammar before it is sent
;;
;; The page's own checker is off -- a field the pane takes is marked
;; spellcheck="false" before the caret lands in it, because macOS's correction
;; panel holds the host's main thread while it is open -- so the correction
;; happens where the words are, in the field's buffer (`I', then `C-c C-f').
;;
;; The round trip is agent-shell's (`agent-shell-fix-grammar' in my-agent.el):
;; exhub-translate's `fix-grammar' action, asked with the text, answers with the
;; corrected text and inserts it at the point the question was asked from. So
;; the text is taken out first -- onto the kill ring, so `C-y' brings it back if
;; the answer never comes -- and the caret is left at the top for the answer to
;; land on.
;;
;; `C-c F' is the same rewrite with the send behind it: the answer is only worth
;; sending once it is in the buffer, so the insertion is the signal. Nothing in
;; exhub-translate reports that itself -- `exhub-translate-retrieve-translation'
;; is a websocket send, and the answer is a call back into Emacs -- so the
;; insertion carries the signal, through the advice below. It is an advice
;; rather than a timer watching the buffer because it says exactly what it
;; means: the answer this field was waiting for has landed.

(declare-function exhub-translate-query-translation-with-action "exhub-translate"
                  (word style lang action))

(defvar-local my-nanoui-field--fix-answer nil
  "What to do once the fix-grammar answer lands in this buffer, or nil.")

(defun my-nanoui-field-fix-grammar (&optional done)
  "Ask exhub to fix the grammar of the field's text, in place.
Runs in the field's buffer, as `nanoui-field-fix-function' expects: the
corrected text arrives asynchronously and is inserted where the question was
asked from. DONE is called then, and not at all when there is nothing to
fix -- an empty field has no sentence to correct."
  (interactive)
  (let ((text (buffer-substring-no-properties (point-min) (point-max))))
    (if (string-match-p "\\`[[:space:]]*\\'" text)
        (message "nanoui: nothing to fix yet")
      (setq-local my-nanoui-field--fix-answer done)
      (kill-region (point-min) (point-max))
      (goto-char (point-min))
      (exhub-translate-query-translation-with-action
       text "origin" "EN" "fix-grammar"))))

(defun my-nanoui-field--after-translation
    (_word _style _translation insert-buffer _placeholder)
  "Send the field, once the fix-grammar answer has landed in INSERT-BUFFER.
An advice on `exhub-translate-update-translation-in-buffer', which runs after
the answer is inserted: the insertion is what `C-c F' has been waiting for. A
field whose buffer has gone, or that asked nothing, is not touched -- exhub
translates for the whole editor, and only this answer is the field's."
  (when-let* ((buffer (get-buffer insert-buffer))
              (then (buffer-local-value 'my-nanoui-field--fix-answer buffer)))
    (with-current-buffer buffer
      (setq my-nanoui-field--fix-answer nil))
    (condition-case err
        (funcall then)
      (error (message "nanoui: the fix landed, but the field was not sent: %s"
                      (error-message-string err))))))

(with-eval-after-load 'exhub-translate
  (advice-add 'exhub-translate-update-translation-in-buffer :after
              #'my-nanoui-field--after-translation)
  (with-eval-after-load 'nanoui-field
    (setq nanoui-field-fix-function #'my-nanoui-field-fix-grammar)))

(provide 'my-nanoui)
;;; my-nanoui.el ends here