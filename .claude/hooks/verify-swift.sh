#!/bin/bash
# Stop hook for Claude Code: DaijinCore's tests, when its files changed since they
# last passed. Goes through scripts/daijin, so it waits its turn on this Mac.
set -uo pipefail

cd "$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -x scripts/daijin ] || exit 0

# Asked once already in this turn: say no more, or the turn never ends.
grep -q '"stop_hook_active": *true' && exit 0

[ -n "$(git status --porcelain -- Packages/DaijinCore)" ] || exit 0
scripts/daijin core --if-changed 1>&2 && exit 0
echo "DaijinCore tests failed. Fix the failures before finishing." >&2
exit 2
