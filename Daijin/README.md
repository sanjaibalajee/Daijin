# Daijin iOS App

Native SwiftUI iPhone application for **Daijin** (repository slug: `expense27`).

- **Minimum deployment target**: iOS 18.0 (progressive Liquid Glass enhancements gated behind `#available(iOS 26, *)`)
- **Domain logic**: Lives in `Packages/DaijinCore` (pure Swift 6, testable via `swift test --package-path Packages/DaijinCore` without booting a simulator)

## Run it

Open `Daijin.xcodeproj` and run the `Daijin` scheme, or:

```sh
xcodebuild -project Daijin/Daijin.xcodeproj -scheme Daijin \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

`test` instead of `build` runs `UITests/`, which drives the real app against a
throwaway ledger folder. On a small Mac, add `-jobs 2` and keep one simulator booted.
Debug builds accept the launch argument `-startTab activity` (or `review`) to open on that tab.

## Layout

- `App/` — App entry point, 3-tab shell (`Today`, `Activity`, `Review`) + `Settings`, dependency wiring
- `DesignSystem/` — Theme tokens, the card-free `Page`, the cat, Liquid Glass controls, reusable rows
- `Features/Today/` — Weekly spending summary, flexible-spending allowance, single largest-change insight, quick cash add
- `Features/Activity/` — Unified ledger list, search/filters, transaction evidence & split controls
- `Features/Review/` — Unknown merchants, possible duplicates, transfers/refunds prioritized by rupees at stake
- `Features/Settings/` — Accounts, sources overview, remembered merchants, demo, export/erase
- `Features/GetStarted/`, `Features/Editor/` — First launch; add and edit sheet
- `Intents/` — Empty until Phase 3 (Wallet, SMS and Mail App Intents). Not in the Xcode project yet.
- `Resources/` — Asset catalog, privacy manifest, licence text
- `Artwork/` — Full-size cat originals behind `Assets.xcassets/Cat`. Not shipped in the app

## How data flows

- `AppModel` owns the open ledger. Every change goes through `AppModel.perform`, which reloads the shared summaries.
- The personal ledger and the demo are separate SQLite files, opened by `LedgerVault`. Clearing the demo only opens the demo's file.
- `SpendingLedger.lines(matching:)` in `DaijinCore` is the only definition of spending. Views never add up amounts themselves.
- Phase 2–5 adapters implement the protocols in `DaijinCore/Sources/ObservationSource.swift`.

Phase 1 of [`BUILD_PLAN.md`](../BUILD_PLAN.md) is implemented.
