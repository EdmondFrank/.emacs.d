#!/bin/sh
# Byte-compile the config's own Lisp into elc/ (see scripts/compile-config.el).
# Re-run after editing anything under lisp/, or stale code will be loaded.
# Usage: scripts/compile-config.sh
set -e
cd "$(dirname "$0")/.."
EMACS=${EMACS:-emacs}
exec "$EMACS" -Q --batch -l scripts/compile-config.el
