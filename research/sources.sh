#!/bin/bash
# Fetch exact revisions into stand-alone shallow clones without checking dependencies into Expense27.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .research-repos
while read -r folder repo sha; do
  dst=".research-repos/$folder"
  url="https://github.com/$repo.git"
  if [[ ! -e "$dst" ]]; then
    git init -q "$dst"
    git -C "$dst" remote add origin "$url"
    git -C "$dst" fetch -q --depth=1 origin "$sha"
    git -C "$dst" checkout --detach -q "$sha"
  fi
  if [[ ! -d "$dst/.git" || "$(git -C "$dst" remote get-url origin)" != "$url" ||
        "$(git -C "$dst" rev-parse HEAD)" != "$sha" || -n "$(git -C "$dst" status --porcelain)" ]]; then
    echo "Existing $dst differs from the reviewed checkout. Left untouched." >&2
    exit 1
  fi
  printf '%-18s %s\n' "$folder" "$sha"
done <<'REPOS'
pennywise sarim2000/pennywiseai-tracker 74750215de75dbe04692ade8b1a07a8bcc107f7f
BankSMSParser rahatsayyed/BankSMSParser 30d1597685c4bccf4f1d4e7caf7ba1da2abece46
pckt pritam-ravani/pckt 38984f77bd8a1cf58ff708e211cb250f75245511
actual actualbudget/actual 3829a8e5e95d0dd281f840a60907d1c03304d2b0
statementparser iharshlalakiya/statementparser 82858d9ceeebd9c4bcc0e0509be5113ab8e88bc9
goodToNote zhy65401/goodToNote 52286e4124f007e3902942dba65a24bc2e3c9c5d
firefly-money Muffy0906/firefly-money b4cb5c19960925fe2d01b267e2e437278ef9ee0a
GoogleSignIn-iOS google/GoogleSignIn-iOS e4e0bb27a7622c07f03da2ae714653b39246483b
MoneyTracker garrysnake47/MoneyTracker 1e0dab4c143f12aa401728fba1c1c9baaa658b20
passbook pritam-gembali/passbook 111ac2b1ba542c5c02f96ccb474080276cb798ec
REPOS
