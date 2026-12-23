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

## Set up Apple Pay taps

1. In Daijin: Settings > Sources > Apple Pay, choose the card, turn on.
2. In Shortcuts: Automation > + > Transaction, pick only that card and Run Immediately, then add “Record Wallet tap” and fill
   in Amount, Merchant and Card from Shortcut Input.

`UITests/WalletFlowTests.swift` has the debug app run the real action. It doesn't cover how Shortcuts starts it: Apple's
`AppIntentsTesting` could, but the one in Xcode 27.3 needs the iOS 27.3 simulator.

## Import statements

Settings > Sources > Statements reads Axis card and account CSVs and HSBC India card and account PDFs. The layouts are
written from public descriptions, so every import waits for a look in Review until a real one passes:

1. Put redacted statements in `Packages/DaijinCore/Tests/DaijinCoreTests/RedactedSamples/` (ignored by git), without a password.
   Two complete card cycles in a row, and the account that pays the card.
2. Run `swift test --package-path Packages/DaijinCore --filter RedactedStatementTests`. It is skipped while the folder is empty.
3. Add the layout to `StatementLayout.proven`.

UI tests hand over made-up files with `DAIJIN_FAKE_STATEMENTS=card,bank` (or `torn`, `locked`, `other`), which skips the Files screen.
`testChoosingAFileInFiles` covers that when asked to.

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
- `Features/Settings/` — Accounts, sources, Gmail connection and preview, Apple Pay setup, statements, remembered merchants, demo, export/erase
- `Features/GetStarted/`, `Features/Editor/` — First launch; add and edit sheet
- `Intents/` — “Record Wallet tap”, which the user's Shortcuts automation runs, and a sample action that adds nothing
- `Config/` — `Info.plist` and the Google client ID build setting
- `Resources/` — Asset catalog, privacy manifest, licence text
- `Artwork/` — Full-size cat originals behind `Assets.xcassets/Cat`. Not shipped in the app

## How data flows

- `AppModel` owns the open ledger. Every change goes through `AppModel.perform`, which reloads the shared summaries.
- The personal ledger and the demo are separate SQLite files, opened by `LedgerVault`. Clearing the demo only opens the demo's file.
- `SpendingLedger.lines(matching:)` in `DaijinCore` is the only definition of spending. Views never add up amounts themselves.
- `GmailModel` runs sign-in, preview, import and disconnect. It only ever writes to the personal ledger.
- `WalletModel` turns Apple Pay on and off. A tap is first written to `WalletInbox`, one file each, and then moved into
  the personal ledger. The ledger can't be opened while the iPhone is locked, but a new inbox file can be created then.
  The tap keeps its ID on the way, so stopping between the two steps neither loses it nor adds it twice.
- `StatementModel` holds a chosen file until its sheet closes. `StatementFile` reads it in memory, and `LedgerStore` files each
  row to at most one purchase in a single transaction. The preview is that same import, rolled back.
- A statement is checked only while its own totals explain every paisa and the ledger still agrees with every row. That is
  worked out each time it is shown, so a later edit can take it away.
- `GoogleAuthorizer` is the only file that uses GoogleSignIn. `GmailRESTClient` only sends GET requests.
- A bank email format counts by itself only once it is listed in `BankEmailReader.provenFormats`, which needs a passing
  redacted sample in `DaijinCore/Tests/DaijinCoreTests/RedactedSamples/` (ignored by git). Until then it goes to Review.
- Later adapters implement the protocols in `DaijinCore/Sources/ObservationSource.swift`.

Phases 1 to 4 of [`BUILD_PLAN.md`](../BUILD_PLAN.md) are implemented. Not tested yet: Gmail with a live mailbox,
Apple Pay with a real tap on an iPhone, and statements with a real file.
