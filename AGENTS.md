# Daijin (`expense27`)

Daijin is a privacy-first iPhone spending tracker for India (INR) covering credit cards (Axis, HSBC), Apple Pay taps, UPI, debit cards, Gmail alerts, and bank statements. The git repository slug is `expense27`; the app, Swift modules, and user-facing product name are **Daijin**.

## Verification commands

- Build & test core domain package: `swift test --package-path Packages/DaijinCore`
- Run one test suite or test: `swift test --package-path Packages/DaijinCore --filter MoneyTests`
- Build package only: `swift build --package-path Packages/DaijinCore`
- Check installed Apple SDKs: `xcodebuild -showsdks`
- Re-verify research probes (only when changing `research/`): `bash research/mail/run.sh`

## Non-negotiable invariants

- **Money precision**: Store all monetary amounts as signed integer minor units (`Int64`, paise for INR). Avoid `Double`/`Float` for ledger totals, splits, or reconciliation.
- **Single spending total**: Today, Activity, budgets, and insights must compute spending from one shared ledger query. Card repayments and own-account transfers are movements, not spending; failed and future/scheduled payments add zero.
- **Privacy & logs**: Discard raw SMS/email bodies by default after parsing. Never log raw financial text, card numbers, account numbers, OAuth tokens, or personal statement rows.
- **Demo isolation**: Sample/demo data must stay strictly separated from real entries; clearing demo data must never delete real records.
- **Minimum OS**: Target **iOS 18.0+** (Swift 6 strict concurrency). Gate iOS 26+ Liquid Glass and newer APIs behind `#available(iOS 26, *)` with clean native iOS 18 fallbacks.

## Pull requests

- Every PR must use [`.github/pull_request_template.md`](.github/pull_request_template.md) with every section filled in: What, Issue or feature, Tested, Harness and model. Keep it short. The `PR structure` check enforces it.

## Clean-room & licensing boundary

- `.research-repos/` holds pinned open-source checkouts for reference only. Do not edit files inside `.research-repos/`.
- **Behavior-only references (do not copy code, regexes, fixtures, or assets)**: PennyWise (AGPL), BankSMSParser (AGPL), Pckt (GPL), GoodToNote and MoneyTracker (no root license grant). Write independent Swift code and fresh synthetic/redacted tests.
- **Approved direct dependency from research**: `GoogleSignIn-iOS` (Apache-2.0). Preserve license notices for any MIT/Apache-2.0 dependency.

## Progressive disclosure (read only when relevant)

- Product spec, data model, build sequence, and readiness tests: [`BUILD_PLAN.md`](BUILD_PLAN.md)
- Installed iOS / SwiftUI / HIG / App Intents / Concurrency / Testing skills: [`skills/SOURCES.md`](skills/SOURCES.md)
- Gmail & iCloud forwarding analysis: [`research/mail/README.md`](research/mail/README.md)
- What real Axis and HSBC emails contain (payments, limits, bills, money in) and their traps: [`research/mail/bank-emails.md`](research/mail/bank-emails.md)
- The plan behind Home, cards, limits, bills and budget: [`research/dashboard/README.md`](research/dashboard/README.md)
- Checking the owner's real bank mail: `CLAUDE.local.md`, git-ignored and only on the owner's Mac. Only when the owner asks. Keep anything from it out of commits.
- Apple Pay Wallet capture experiments: [`research/wallet/README.md`](research/wallet/README.md)
- Parser, dedup, and statement reconciliation deep dives: [`research/README.md`](research/README.md)
