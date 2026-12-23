#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash research/sources.sh >&2
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
npm exec --yes --package=esbuild@0.25.12 -- esbuild .research-repos/MoneyTracker/src/lib/parsers/index.ts --bundle --platform=node --outfile="$temp/parser.cjs"
node research/mail/probe.cjs "$temp/parser.cjs" .research-repos/passbook/cards.gs
