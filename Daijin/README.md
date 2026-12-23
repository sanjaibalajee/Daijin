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

To run against a pretend mailbox, set the environment variables `DAIJIN_TEST_LEDGER=anything` and
`DAIJIN_FAKE_GMAIL=alerts` (or `empty`, `adverts`, `expiring`, `offline`, `refused`, `slow`). Every alert in it is synthetic.

## Connect a real Gmail

1. In Google Cloud, enable the Gmail API and create an OAuth client of type iOS for `dev.daijin.Daijin`.
2. Copy `Config/Google.local.example.xcconfig` to `Config/Google.local.xcconfig` and put the client ID in it. Git ignores that file.
3. While the Google project is in Testing, add your address as a test user. Google ends test access after 7 days.

## Layout

- `App/` — App entry point, 3-tab shell (`Today`, `Activity`, `Review`) + `Settings`, dependency wiring
- `DesignSystem/` — Theme tokens, the card-free `Page`, the cat, Liquid Glass controls, reusable rows
- `Features/Today/` — Weekly spending summary, flexible-spending allowance, single largest-change insight, quick cash add
- `Features/Activity/` — Unified ledger list, search/filters, transaction evidence & split controls
- `Features/Review/` — Unknown merchants, possible duplicates, transfers/refunds prioritized by rupees at stake
- `Features/Settings/` — Accounts, sources, Gmail connection and preview, remembered merchants, demo, export/erase
- `Features/GetStarted/`, `Features/Editor/` — First launch; add and edit sheet
- `Intents/` — Empty until Phase 3 (Wallet, SMS and Mail App Intents). Not in the Xcode project yet.
- `Config/` — `Info.plist` and the Google client ID build setting
- `Resources/` — Asset catalog, privacy manifest, licence text
- `Artwork/` — Full-size cat originals behind `Assets.xcassets/Cat`. Not shipped in the app

## How data flows

- `AppModel` owns the open ledger. Every change goes through `AppModel.perform`, which reloads the shared summaries.
- The personal ledger and the demo are separate SQLite files, opened by `LedgerVault`. Clearing the demo only opens the demo's file.
- `SpendingLedger.lines(matching:)` in `DaijinCore` is the only definition of spending. Views never add up amounts themselves.
- `GmailModel` runs sign-in, preview, import and disconnect. It only ever writes to the personal ledger.
- `GoogleAuthorizer` is the only file that uses GoogleSignIn. `GmailRESTClient` only sends GET requests.
- A bank email format counts by itself only once it is listed in `BankEmailReader.provenFormats`, which needs a passing
  redacted sample in `DaijinCore/Tests/DaijinCoreTests/RedactedSamples/` (ignored by git). Until then it goes to Review.
- Later adapters implement the protocols in `DaijinCore/Sources/ObservationSource.swift`.

Phases 1 and 2 of [`BUILD_PLAN.md`](../BUILD_PLAN.md) are implemented. Gmail has not been tested against a live mailbox yet.
