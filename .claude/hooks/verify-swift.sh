#!/bin/bash
# Deterministic Stop hook for Claude Code:
# Only runs DaijinCore tests when Swift files inside Packages/DaijinCore have uncommitted changes.
set -euo pipefail

[ -f "Packages/DaijinCore/Package.swift" ] || exit 0

changed="$(git status --porcelain -- Packages/DaijinCore 2>/dev/null || true)"
[ -n "$changed" ] || exit 0

if ! swift test --package-path Packages/DaijinCore 1>&2; then
  echo "DaijinCore tests failed. Fix the failures before finishing." >&2
  exit 2
fi
