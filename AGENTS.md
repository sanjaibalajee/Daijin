# Daijin (`expense27`)

Daijin is a privacy-first iPhone map journal and spending tracker for India (INR). You pay somewhere, take one real photo, and the visit lands on your map; the money side covers credit cards (Axis, HSBC), Apple Pay taps, UPI, debit cards, Gmail alerts, and bank statements. The git repository slug is `expense27`; the app, Swift modules, and user-facing product name are **Daijin**.

## Verification commands

One script does the heavy jobs, one at a time on this Mac whichever checkout asks, and prints only what matters:

- `scripts/daijin core [filter]`: DaijinCore's tests, all or one suite (`scripts/daijin core MoneyTests`)
- `scripts/daijin check`: type-checks the app in half a minute, once it was built
- `scripts/daijin app`: compiles the app
- `scripts/daijin ui MapFlowTests[/testName] ...`: screen tests in the simulator
- `scripts/daijin shot name -startTab money`: a picture of the sample at a screen (launch arguments: `Daijin/README.md`)
- `scripts/daijin sql`: the server's rules and functions
- `scripts/daijin space`: what can be deleted when the disk is full
- Check installed Apple SDKs: `xcodebuild -showsdks`
- Re-verify research probes (only when changing `research/`): `bash research/mail/run.sh`

## Non-negotiable invariants

- **Money precision**: Store all monetary amounts as signed integer minor units (`Int64`, paise for INR). Avoid `Double`/`Float` for ledger totals, splits, or reconciliation.
- **Single spending total**: Today, Activity, budgets, and insights must compute spending from one shared ledger query. Card repayments and own-account transfers are movements, not spending; failed and future/scheduled payments add zero.
- **Privacy & logs**: Discard raw SMS/email bodies by default after parsing. Never log raw financial text, card numbers, account numbers, OAuth tokens, or personal statement rows.
- **Demo isolation**: Sample/demo data must stay strictly separated from real entries; clearing demo data must never delete real records.
- **Amounts stay on the iPhone**: Nothing sent to a server carries an amount, an account, a card number, a bank's merchant text or an email. Types that are uploaded have no field for them, and a test checks the encoded keys. The journal store never holds an amount; totals for a place come from the ledger's spending query. The widget, Spotlight and Siri never get an amount either, and who the user was with is never uploaded.
- **Real photos, never auto-sent**: Photos are taken in the app. A photo is kept and shared only after the user has looked at it.
- **Past visits only**: Never share or upload live location.
- **Minimum OS**: Target **iOS 18.0+** (Swift 6 strict concurrency). Gate iOS 26+ Liquid Glass and newer APIs behind `#available(iOS 26, *)` with clean native iOS 18 fallbacks.

## Commits and pull requests

- No co-author line, for people or for tools.

- Every PR must use [`.github/pull_request_template.md`](.github/pull_request_template.md) with every section filled in: What, Issue or feature, Tested, Harness and model. Keep it short. The `PR structure` check enforces it.

## Clean-room & licensing boundary

- `.research-repos/` holds pinned open-source checkouts for reference only. Do not edit files inside `.research-repos/`.
- **Behavior-only references (do not copy code, regexes, fixtures, or assets)**: PennyWise (AGPL), BankSMSParser (AGPL), Pckt (GPL), GoodToNote and MoneyTracker (no root license grant). Write independent Swift code and fresh synthetic/redacted tests.
- **Approved direct dependency from research**: `GoogleSignIn-iOS` (Apache-2.0). Preserve license notices for any MIT/Apache-2.0 dependency.

## Progressive disclosure (read only when relevant)

- Product spec, data model, build sequence, and readiness tests: [`BUILD_PLAN.md`](BUILD_PLAN.md)
- The map journal, friends, sign-in and the server, with the order of work and the to-do list: [`research/places/README.md`](research/places/README.md)
- Installed iOS / SwiftUI / HIG / App Intents / Concurrency / Testing skills: [`skills/SOURCES.md`](skills/SOURCES.md)
- Gmail & iCloud forwarding analysis: [`research/mail/README.md`](research/mail/README.md)
- What real Axis and HSBC emails contain (payments, limits, bills, money in) and their traps: [`research/mail/bank-emails.md`](research/mail/bank-emails.md)
- The plan behind Home, cards, limits, bills and budget: [`research/dashboard/README.md`](research/dashboard/README.md)
- Checking the owner's real bank mail: `CLAUDE.local.md`, git-ignored and only on the owner's Mac. Only when the owner asks. Keep anything from it out of commits.
- Apple Pay Wallet capture experiments: [`research/wallet/README.md`](research/wallet/README.md)
- Parser, dedup, and statement reconciliation deep dives: [`research/README.md`](research/README.md)
