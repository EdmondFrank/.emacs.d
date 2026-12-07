;;; my-exhub.el --- Basic support for Exhub -*- lexical-binding: t -*-
;;; Commentary:
;;; Code:
(add-to-list 'load-path (expand-file-name "site-lisp/emacs-websocket" user-emacs-directory))
(add-to-list 'load-path (expand-file-name "site-lisp/exhub" user-emacs-directory))

(require 'exhub)
(require 'my-exhub-process)

;; `exhub-fim' requires `plz' and nothing else in the config pulls it in, so a
;; fresh package directory (a new Emacs version) would fail to load this file.
(require-package 'plz)

;; The backend inherits `process-environment', so the vault import must have
;; landed before the child is spawned.  `my/envless-wait' only blocks if the
;; background read started in init-preload-local has not finished yet, which
;; it has by now (it overlaps the rest of startup).
(when (fboundp 'my/envless-wait)
  (my/envless-wait))
;; The backend is explained in `my-exhub-process': it is detached from Emacs
;; (`bin/exhub daemon'), so `C-x C-c' leaves it running and the next Emacs
;; reuses it.  Startup only probes the port and connects the WebSocket from a
;; timer, so nothing here waits for the release to boot.
(my/exhub-ensure-running)
(my/exhub-after-healthy #'exhub-start)

;; `exhub-chat' and `exhub-vault' between them pull in Org and ~2.5s of Lisp;
;; every command they define carries an autoload cookie, so defer both.
(autoload 'exhub-chat "exhub-chat" "Chat with the ExHub backend." t)
(autoload 'exhub-chat-with-temp-buffer "exhub-chat" nil t)
(autoload 'exhub-chat-with-multiline "exhub-chat" nil t)
(autoload 'exhub-chat-with-multiline-with-temp-buffer "exhub-chat" nil t)
(require 'exhub-translate)
(require 'exhub-tool)
(require 'exhub-agent)
(require 'exhub-file)
(require 'exhub-fim)
(autoload 'exhub-vault-mode "exhub-vault" "Toggle the ExHub vault view." t)
(autoload 'exhub-vault-insert-secret "exhub-vault" nil t)
(autoload 'exhub-vault-decrypt-and-copy "exhub-vault" nil t)
(autoload 'exhub-vault-decrypt-and-show "exhub-vault" nil t)
(autoload 'exhub-vault-call "exhub-vault" nil t)
;; The gitee dashboard (and the blink-search frontend it drags in) costs ~0.9s
;; to load and is only reached from `C-x b' and the `C-c e g' / `C-c e s'
;; trees, so both are autoloaded instead of required.  `exhub-keys' itself only
;; names the commands, so the trees still work.
(autoload 'blink-search-exhub "blink-search-exhub" "Search buffers, files and symbols." t)
(autoload 'exhub-gitee-dashboard "exhub-gitee-dashboard" "Show the Gitee dashboard." t)
(autoload 'exhub-gitee-dashboard-refresh "exhub-gitee-dashboard" nil t)
(autoload 'exhub-gitee-dashboard-browse "exhub-gitee-dashboard" nil t)
(autoload 'exhub-gitee-dashboard-open-detail "exhub-gitee-dashboard" nil t)
(autoload 'exhub-gitee-dashboard-set-enterprise "exhub-gitee-dashboard" nil t)
(require 'exhub-keys)

;; `C-c e' is the single entry point to every ExHub command that has no short
;; key of its own; press `?' there to list the whole tree.
(exhub-keys-mode 1)


;; FIM defaults to MoArk's MiniCPM5-2B (`exhub-fim-moark-options' in
;; site-lisp/exhub/exhub-fim.el).  Like Codestral, it is served by the ExHub
;; Elixir backend (Exhub.Fim.Server), which runs the completion requests
;; concurrently and pushes results back over the WebSocket, so typing never
;; blocks on HTTP.
(setq exhub-fim-provider 'moark)
(add-hook 'org-mode-hook #'exhub-vault-mode)

(setopt pi-coding-agent-project-trust-policy 'default)

;;; ExHub model catalog ------------------------------------------------------
;; The authoritative list of chat models is served by the ExHub backend at
;; GET /llms (see lib/exhub/router.ex).  It is fetched asynchronously and we
;; fall back to a local snapshot while the backend is still booting.

(require 'json)
(require 'cl-lib)

(defconst exhub-llms-url "http://127.0.0.1:9069/llms"
  "ExHub endpoint serving the model catalog.")

;; gptel-specific capability metadata (not modelled by ExHub); merged onto the
;; model names returned by /llms.
(defconst exhub-model-capabilities
  '((step3
     :capabilities (tool-use json media)
     :mime-types ("image/png" "image/jpeg" "image/webp" "image/heic" "image/heif"
                  "application/pdf" "text/plain" "text/csv" "text/html")
     :context-window 32000)
    (internvl3-78b
     :capabilities (tool-use json media)
     :mime-types ("image/png" "image/jpeg" "image/webp" "image/heic" "image/heif"
                  "application/pdf" "text/plain" "text/csv" "text/html")
     :context-window 32000)
    (glm-4_5v
     :capabilities (tool-use json media)
     :mime-types ("image/png" "image/jpeg" "image/webp" "image/heic" "image/heif"
                  "application/pdf" "text/plain" "text/csv" "text/html")
     :context-window 64000)
    (kimi-k2.5
     :capabilities (tool-use json media)
     :mime-types ("image/png" "image/jpeg" "image/webp" "image/heic" "image/heif"
                  "application/pdf" "text/plain" "text/csv" "text/html")
     :context-window 200000))
  "Per-model gptel capability plists merged onto the ExHub catalog.")

;; Used only while the backend is unreachable (e.g. still starting up).
(defconst exhub-model-fallback
  '(step3 internvl3-78b glm-4_5v kimi-k2.5
    claude-opus-4-5-20251101 claude-sonnet-4-20250514 claude-sonnet-4-5-20250929
    claude-haiku-4-5-20251001 claude-opus-4-6 claude-sonnet-4-6
    tngtech/deepseek-r1t2-chimera:free
    minimax-m2 minimax-m2.1 minimax-m2.5 minimax-m2-preview
    qwen3-235b-a22b-instruct-2507 qwen3-coder-480b-a35b-instruct
    kimi-k2-instruct kimi-k2-thinking deepseek-v3_1
    glm-4_5 glm-4.6 glm-4.7 glm-5 glm-5.1 glm-5-turbo
    deepseek-v3.2 deepseek-v3.2-exp deepseek-v3_1-terminus gemini-2.5-pro
    qwen3-next-80b-a3b-instruct qwen3-next-80b-a3b-thinking qwen3-235b-a22b)
  "Model names used until the ExHub catalog can be fetched.")

(defun exhub-models--with-capabilities (names)
  "Return NAMES as gptel model entries, adding local capability plists."
  (mapcar (lambda (name)
            (let ((sym (if (stringp name) (intern name) name)))
              (if-let ((props (alist-get sym exhub-model-capabilities)))
                  (cons sym props)
                sym)))
          (delete-dups (append names nil))))

(defun exhub-models--name (entry)
  "Return the model symbol named by ENTRY, a symbol or a (SYMBOL . PLIST)."
  (if (consp entry) (car entry) entry))

(defun exhub-models--find (name models)
  "Return the entry in MODELS whose name matches NAME, a string or a symbol.
ExHub's `/llms' names its default \"openai/NAME\", so that prefix is
dropped before the comparison."
  (when name
    (let* ((str (if (symbolp name) (symbol-name name) name))
           (sym (intern (if (string-prefix-p "openai/" str)
                            (substring str (length "openai/"))
                          str))))
      (seq-find (lambda (entry) (eq (exhub-models--name entry) sym))
                models))))

(defun exhub-refresh-models (&optional callback)
  "Fetch the model catalog from ExHub and update the gptel backend.
The request is asynchronous; CALLBACK runs after a successful update."
  (interactive)
  (let ((attempt 0))
    (cl-labels
        ((fetch ()
           (setq attempt (1+ attempt))
           (url-retrieve
            exhub-llms-url
            (lambda (status)
              (let ((ok nil))
                (when (and (not (plist-get status :error))
                           (buffer-live-p (current-buffer)))
                  (goto-char (point-min))
                  (when (re-search-forward "\r?\n\r?\n" nil t)
                    (let* ((body (buffer-substring-no-properties (point) (point-max)))
                           (json (condition-case nil
                                     (let ((json-object-type 'alist)
                                           (json-key-type 'symbol))
                                       (json-read-from-string body))
                                   (error nil)))
                           (models (exhub-models--with-capabilities
                                    (alist-get 'models json))))
                      (when models
                        (setf (gptel-backend-models gptel-backend)
                              (gptel--process-models models))
                        ;; `/llms' is authoritative: if the configured model
                        ;; has dropped out of it, adopt the catalog's default,
                        ;; or its first entry when that default is a variant
                        ;; ExHub does not list, rather than leave
                        ;; `gptel-model' dangling.
                        (unless (exhub-models--find gptel-model models)
                          (setq gptel-model
                                (exhub-models--name
                                 (or (exhub-models--find (alist-get 'default json)
                                                         models)
                                     (car models)))))
                        (setq ok t)
                        (when callback (funcall callback))))))
                (when (buffer-live-p (current-buffer))
                  (kill-buffer (current-buffer)))
                ;; Retry a few times while the backend is still booting.
                (unless (or ok (>= attempt 5))
                  (run-with-timer 8 nil (lambda () (fetch))))))
            nil t)))
      (fetch))))

;; `use-package-always-defer' defers on generated autoloads, and a site-lisp
;; checkout has none: without this stub `C-c z' would call a void function.
;; `gptel-menu' lives in gptel-transient (its own autoload cookie names that
;; file), which `require's gptel, so the :config below still runs on first use.
(autoload 'gptel-menu "gptel-transient" nil t)

(maybe-require-package 'templatel)

(use-package gptel
  :load-path (lambda () (expand-file-name "site-lisp/gptel" user-emacs-directory))
  :config
  (require 'gptel-integrations)
  (setq
   gptel-model 'kimi-k2.5
   gptel-backend (gptel-make-openai "Exhub api" ;Any name you want
                   :host "127.0.0.1:9069"
                   :endpoint "/openai/v1/chat/completions"
                   :stream t            ;for streaming responses
                   :protocol "http"
                   :key "edmondfrank" ;can be a function that returns the key
                   ;; Seeded from `exhub-model-fallback'; `exhub-refresh-models'
                   ;; replaces it with the catalog served by ExHub (GET /llms).
                   :models (exhub-models--with-capabilities exhub-model-fallback)))
  ;; ExHub may still be booting when gptel loads; sync the catalog once it is up.
  (run-with-timer 5 nil #'exhub-refresh-models)
  ;; `gptel-prompts' turns `~/.emacs.d/prompts' into directives; reload on
  ;; every gptel load and watch the directory for edits.
  (require 'gptel-prompts)
  (gptel-prompts-update)
  (gptel-prompts-add-update-watchers))

(use-package mcp
  :load-path (lambda () (expand-file-name "site-lisp/mcp.el" user-emacs-directory))
  ;; ExHub's MCP Hub is one unified gateway (streamable HTTP) fronting every
  ;; upstream server (desktop, github, gitee, browser-use, brain, agent, ...).
  ;; It exposes two meta-tools rather than one endpoint per server:
  ;;   retrieve_tools : TF-IDF + Smart Decide search across all upstream tools
  ;;   call_tools     : invoke a tool as "{server}__{tool}"
  ;; Upstreams are managed via /mcp-hub/servers, so this list stays static.
  ;; Port 9069 = ExHub HTTP endpoint (same host as the gptel backend above).
  ;;
  ;; `:init' runs at startup even though mcp itself is deferred (a `:custom'
  ;; here would land inside `eval-after-load', i.e. never); mcp-hub is only
  ;; started on demand by `gptel-mcp-connect' in gptel's tools menu, which
  ;; requires it itself, so nothing needs an MCP connection at startup.
  :init (setq mcp-hub-servers
              '(("mcphub" . (:url "http://127.0.0.1:9069/mcp-hub/mcp"
                                  :timeout 120)))))

(use-package gptel-agent
  :load-path (lambda () (expand-file-name "site-lisp/gptel-agent" user-emacs-directory))
  ;; `C-c x' is `macrostep-expand' in `emacs-lisp-mode-map', so the agent takes
  ;; the shifted key.  `:bind' also publishes the autoload that makes this
  ;; deferred package reachable at all.
  :bind ("C-c Z" . gptel-agent)
  :config (gptel-agent-update))

(global-set-key (kbd "C-c g d") 'exhub-gitee-dashboard)
(global-set-key (kbd "C-c z") #'gptel-menu)

(use-package exhub-probe
  ;; Local file in site-lisp/exhub (already on `load-path' above), not an
  ;; ELPA package.  `use-package-always-ensure' is set globally, so
  ;; without `:ensure nil' this form tries to install it and fails with
  ;; "Package ‘exhub-probe’ is unavailable" -- which also skips :config,
  ;; leaving `exhub-probe-max-results' at its default.
  ;;
  ;; The commands live under the `C-c e s' tree (`exhub-keys'), so the old
  ;; `C-c s s/q/g/f' bindings are gone; load the module eagerly so those
  ;; commands exist when the tree is first used.
  :ensure nil
  :demand t
  :config
  (setq exhub-probe-include-tests nil
        exhub-probe-max-results 100))

(use-package ai-code
  :load-path (lambda () (expand-file-name "site-lisp/ai-code-interface.el" user-emacs-directory))
  :bind ("C-c C-a" . ai-code-menu)      ; Set your favorite keybinding
  :config
  (ai-code-set-backend  'opencode) ;; use open-code as backend
  ;; Optional: Set up Magit integration for AI commands in Magit popups
  (with-eval-after-load 'magit
    (ai-code-magit-setup-transients)))

;; install claude-code-ide.el
(use-package claude-code-ide
  :load-path (lambda () (expand-file-name "site-lisp/claude-code-ide.el" user-emacs-directory))
  :bind ("C-c C-'" . claude-code-ide-menu) ; Set your favorite keybinding
  :config
  (setenv "ANTHROPIC_MODEL" "openai/kimi-k2-instruct")
  (setenv "ANTHROPIC_SMALL_FAST_MODEL" "openai/kimi-k2-instruct")
  (setenv "ANTHROPIC_BASE_URL" "http://127.0.0.1:9069")
  (setenv "ANTHROPIC_AUTH_TOKEN" "edmondfrank")
  (claude-code-ide-emacs-tools-setup)) ; Optionally enable Emacs MCP tools

(provide 'my-exhub)
;;; my-exhub.el ends here
