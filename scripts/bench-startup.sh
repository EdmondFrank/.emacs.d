#!/bin/sh
# Measure init time.  Usage: scripts/bench-startup.sh [runs]
#   EMACS=/path/to/emacs scripts/bench-startup.sh 5
set -e
cd "$(dirname "$0")/.."
EMACS=${EMACS:-emacs}
RUNS=${1:-3}
i=1
while [ "$i" -le "$RUNS" ]; do
  printf -- '--- run %s\n' "$i"
  "$EMACS" -nw --batch -l scripts/bench-init.el 2>&1 |
    grep -E '^(total|gcmh|jit-lock|packages|features|slowest|  *[0-9])' || true
  i=$((i + 1))
done
