# Daijin iOS App

Native SwiftUI iPhone application for **Daijin** (repository slug: `expense27`).

- **Minimum deployment target**: iOS 18.0 (progressive Liquid Glass enhancements gated behind `#available(iOS 26, *)`)
- **Domain logic**: Lives in `Packages/DaijinCore` (pure Swift 6, testable via `swift test --package-path Packages/DaijinCore` without booting a simulator)

## Run it

Open `Daijin.xcodeproj` and run the `Daijin` scheme, or:

```sh
scripts/daijin app                                  # compiles, prints errors and warnings
scripts/daijin ui MapFlowTests                      # screen tests, one class or Class/test
scripts/daijin shot money -startTab money           # a picture of the sample at a screen
```

It does one heavy job at a time on this Mac, whichever checkout asks. `UITests/` drive the real app against a
throwaway ledger folder.
The app skips animations then, and screenshots replace video, which makes the tests much faster.

The app opens on the map. Debug builds accept the launch argument `-startTab journal` or `-startTab money` to open on
that tab, and `-startTab activity` or `-startTab review` for those pages inside Money. The tests of the money flows
start on Money this way (`UITests/Shell.swift`).

To look at a map screen without tapping there, debug builds also take `-mapCity bengaluru`, `-mapSpan 1500` (metres
across), `-mapPlace "Kaapi Kadai"` (opens that place's sheet), `-mapDetent medium` or `large`, `-mapPhoto 1` (opens its
first photo), `-mapSheet search` or `profile`, and `-mapQuery text`. `DAIJIN_FAKE_LOCATION=12.97,77.59` pretends the iPhone
is there without asking for location, and `DAIJIN_KEEP_MOTION=1` leaves animations on under a test ledger.

Capture has its own: `-captureState camera` (the camera, no payment), `window` (the camera with a payment's half hour
running and the place named), `look` (the look before keeping, as at the first photo ever), `choices` (the look step with
three places to pick from), `stamp` and `regular` (a kept visit's stamp landing), `strip` (the map with the capture strip),
`hearing` (the choice of what tells Daijin of a payment) and `unheard` (the map's card while nothing does).
`-captureFirst YES` with `stamp` is the first photo ever, which offers the reminder.
`-capturePlace "Kaapi Kadai"` says which place it is about and `-capturePhoto cappuccino` which sample picture the pretend
camera starts with. `-captureCamera refused` or `unavailable` shows the camera screen without a camera. The simulator has no
camera, so it always gets the pretend one, as every test ledger does.

Friends screens open with `-startTab friends` and `-friendsScreen people` (or `search` with `-friendsQuery text`, `person`,
`stranger`, `personCities`, `personMap`, `personTrip`, `personTown`, `own`, `friendSearch`, `muted`, `account`, `edit`, `shares`, `close`, `suspended`, `hidden`, `hiddenPerson`, `signInLinks`, `scan` (with `-scanShows refused`), `blocked`, `agreement`, `photo`, `visit`, `spot`, `report`). `invitation` and `invitationAsked` are the page
behind somebody's code, `invitationElsewhere` asks them from another iPhone while a real code's page is up, `agreementAgain` asks about a longer list of what is shared, `deletedAtApple` is the last page when Apple
wasn't told, and `takenBack`, `stillSeen` and `hiddenVisit` open one of the user's own visits in that state. The sample ledger is signed in to
a pretend server. `DAIJIN_FAKE_FRIENDS=1` gives a test ledger of the user's own one too, signed out, and
`DAIJIN_FAKE_FRIENDS=visits` also puts four made-up visits in its journal (`refused`: the first with a word no server takes). There `-friendsStep agreement` (or `name`,
`earlier`) signs in and stops at that step. No Apple sheet appears and nothing leaves the Mac.

The Journal has its own: `-journalLayout grid`, `-journalBack 2` (months before now), `-journalVisit "Pasta"` (opens the page
of the first visit in that month whose place or note says so), `-journalSheet recap`, `photo`, `unplaced`, or `payment` and
`place` on a visit's page, `-journalEnd 1` (both start scrolled to their end), `-recapPage 3`, and `-profilePage stamps` or
`saved` together with `-mapSheet profile`. `-mapPlace "…" -mapWasHere 1` is "I was here", `-journalSheet removephoto` asks about a visit's
photo, `-startScreen town`, `places`, `reminder` or `hearing` (with `-startTown Pune`) is the first start,
`-startInvited asha` has it opened by her invitation (with `DAIJIN_FAKE_FRIENDS=1`), and `-widgetShows memories` or `friend` is what the widget in
Settings is about. `-quietFriends 1` is friends after days without anything new, in today's round, in the feed and in the widget.

Money: `-moneyPart on` (or `hidden`, `undecided`, which shows how it introduces itself), `-showsAmounts 1` for amounts on the map
and in the Journal, `DAIJIN_FAKE_LOCK=yes` (or `no`, `nopasscode`) for a pretend Face ID, `-startTab money -moneyPage entry` (or `card`, `categories`, `merchants`, `history`, `day`), or a sheet: `limit`, `budget`,
`add`, `edit`, `paste`, `bill`, `cardlimit`, and `decision` with `-moneyItem 0` (which question of Review).

Together and the second round: `-startTab friends -friendsScreen plan` (or `planNew`, `plans`, `note`, `noteNew`, `noteOpen`, `reply`,
`favourites`, `common`; `planToday`, `planLeft`, `planSettled`, `planMoved` and `planRefused` make a plan like that first). On the map: `-mapPairAt 0.4` (first and latest), `-mapCatPick 1`, `-photoTilt 1`; Adyar Brew Works has shut.
With `-mapSheet profile`: `-profilePage guide`, `guide-picture`, `send` or `with` (and `-profilePerson Amma`). In the Journal:
`-journalSheet search` (and `-journalSearch "filter coffee"`), `week`, `weekpicture`. With `-startTab money`: `-settingsScreen` and
the identifier of any setting (`all` for the list, `home-towns`, `quiet-hours`, `who-sees-what`, `storage`, `backup`, `help`,
`report`…; `Features/Settings/Setting.swift` has them), `-settingsQuery dark`, and `-restoreScreen contents` (or `password`,
`working`, `done`, `failed`) in the user's own ledger. Trips and cities: `-mapSheet profile -profilePage cities` (or `trips`,
`homes`, `town`, `townmap`, `trip`, `tripmap`, `tripedit`, `tripshare`) with `-travelTown Goa` or `-travelTrip Goa`, and `-mapTown Goa`. In Capture: `-captureBack "Back after 8 months"`.

To run against a pretend mailbox, set the environment variables `DAIJIN_TEST_LEDGER=anything` and
`DAIJIN_FAKE_GMAIL=alerts` (or `signed`, `cards`, `overdue`, `people`, `empty`, `adverts`, `expiring`, `offline`, `refused`, `slow`). Every
alert in it is synthetic. `DAIJIN_OPEN_SAMPLE=1` opens the sample ledger and its journal, and `DAIJIN_NUDGE_SOON=1` sends
the first reminder after 8 seconds. A test ledger named `X` keeps its journal and photos in `UITests/X-journal`.

## Install it on an iPhone

1. Copy `Config/Google.local.example.xcconfig` to `Config/Google.local.xcconfig`, which git ignores, and set `DEVELOPMENT_TEAM`.
   For Gmail, set `GOOGLE_CLIENT` too (see below).
2. Make the ready shortcuts: `python3 Daijin/Shortcuts/make-shortcuts.py`. Shortcuts only opens files that Apple has signed, so
   this sends them to Apple. They hold the names of Daijin's actions and nothing about you. Git ignores the result.
3. Over a Daijin with real data, first make a backup in it, with payments, and save it outside the iPhone. A build from another team
   can't replace the old one, and deleting that deletes everything in it.
4. Run the `Daijin` scheme on the iPhone.

## Friends and the places server

Friends need a server, and it is the builder's own: a Supabase project set up from
[`backend/supabase/README.md`](../backend/supabase/README.md). Without one the app builds and runs as before.

1. Copy `Config/Supabase.local.example.xcconfig` to `Config/Supabase.local.xcconfig`, which git ignores. Set `SUPABASE_HOST`
   (the host only, no `https://`) and `SUPABASE_PUBLISHABLE_KEY`. Never the secret key.
2. For Sign in with Apple and notices from the server, uncomment `DAIJIN_ENTITLEMENTS = Config/Daijin.entitlements` in that
   file, and `DAIJIN_WIDGET_ENTITLEMENTS = Config/DaijinWidget.entitlements` for the widget to show more than the cat. This needs a paid Apple Developer Program team with Sign in with Apple and Push Notifications switched on for the App
   ID. A free team can't sign an app that asks for them, so the line is off by default and the app still installs. A Debug
   build then uses Apple's development server for notices and a Release build the production one (`DAIJIN_APS`).
3. In the Supabase dashboard, under the Apple provider, turn on "Allow users without an email". Daijin asks Apple for neither
   name nor email.

`SupabaseSocial.isConfigured` says whether the build has a server. The app makes its backend like this:

- Sample ledger: `ScriptedSocial(now:catalogue:)`, which never touches a network, filled by `SampleFriends`.
- The user's own ledger with a server: `SupabaseSocial()`, with `SharedPhotos(journalDirectory:)` handing over the pictures
  and `AppleSignIn.credential()` for the sign-in sheet.
- The user's own ledger without one: no backend, and no Friends tab (`SocialModel.isOffered`).
- A test ledger (`DAIJIN_TEST_LEDGER`) never reaches a real server, also in a build that has one.

## Connect a source through Shortcuts

Apple Pay taps, Wallet notifications, bank app notifications, bank SMS and Mail each come in through an automation. All are
optional and stand on their own. In Daijin: Settings > Sources, pick one, turn it on, and follow the steps there.

- An app can't create an automation. On iOS 27 a shared shortcut can carry one, so Daijin offers “Add to Shortcuts” when the
  build has the signed files. Imported automations arrive switched off: tap Edit, then the arrow, and turn on Automation.
- Without the files, or before iOS 27, the steps explain how to make the automation by hand.
- A tap covers paying in a shop. Paying in an app or on the web has no tap, so that comes from Wallet's notification, the bank's
  app, SMS or email. Notification automations need iOS 27.
- Notification actions take no date. Shortcuts drops the whole action when it can't convert one.

`UITests/WalletFlowTests.swift` and `UITests/MessageFlowTests.swift` have the debug app run the real actions with made-up
messages. To see Shortcuts start one in the simulator, make a Notification automation for an app that may notify, then
`xcrun simctl push booted <bundle ID> <payload.json>`. SMS, email and Wallet can't be simulated, and Apple doesn't document
what they hand over while the iPhone is locked, so those need an iPhone.

An SMS format counts by itself only once it is listed in `BankMessageReader.provenFormats`:

1. Put the redacted message in `Packages/DaijinCore/Tests/DaijinCoreTests/RedactedSamples/<format>.txt` (ignored by git), after
   the lines `Amount: -425.00`, `Merchant: CAFE`, `Sender: VM-AXISBK-S`, `Received: 2026-12-15T13:06:00Z` and a blank line.
2. Add the format to `provenFormats` and run `swift test --package-path Packages/DaijinCore --filter BankMessageTests`.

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

1. Signed in to Google as the Gmail you want to connect, make an iOS client for `com.sanjaibalajee.daijin` in [Personal mode](https://console.cloud.google.com/auth/overview/personal), then enable the Gmail API in that project.
2. Put the client ID in `Config/Google.local.xcconfig` as `GOOGLE_CLIENT`, without `.apps.googleusercontent.com`.
3. Personal mode works only for the account that made it, and needs no verification. An External project in Testing also works, but needs test users and ends access after 7 days.

## Layout

- `App/` — App entry point, the four tabs (`Map`, `Journal`, `Money`, `Friends`), dependency wiring, `MomentFiles`, which finds a visit's
  photo and writes a new one, and `Locator`, which asks where the iPhone is, and only once the locate button is tapped or the
  camera opens. Capture lives here too: `Camera.swift` (the `CameraService` protocol, the live `CaptureService` actor around
  `AVCaptureSession`, and `ScriptedCamera`, which hands back the sample pictures), `CaptureModel` (a payment's half hour, the
  strip and the reminder), `CaptureSession` (one opening of the camera, up to the kept visit) and `PlaceFinder`.
  `JournalActions` has every change the Journal and a visit's page make, with the offer to undo a delete (`VisitOffer`)
- `App/Social/` — The places server's side of the app: `SupabaseSocial` (the server over HTTPS), `AppleSignIn`, and
  `SharedPhotos` with `PhotoShrinker`, which make the two JPEGs that go up. `SocialModel` is what the screens talk to, and
  `SampleFriends` the sample's pretend people. `App/SocialActions.swift` has what Friends asks of the rest of the app
- `DesignSystem/` — Tokens (`Type.swift`: six kinds of text; `Motion.swift`: four curves and the haptics; `Theme.swift`: space,
  corners, row sizes; `Origin.swift`: the camera, search and profile grow out of their buttons), the card-free `Page`, the cat, Liquid Glass controls, reusable rows, and what every tab shows a visit
  with: `MomentPhoto`, the black `PhotoViewer` with its zoom transition, the stamps (`StampMark`), and `visitUndoBar()`,
  "Visit deleted" with its Undo
- `Features/Map/` — The town with pins in the ink of their kind, and chips to filter them. `MapCanvas` owns the `MKMapView`, `PinArt` draws every pin
  as a plain image, `MapModel` decides what is shown, `MapChrome` is the glass on top (city, search, profile, locate, capture,
  and one card at a time, `NowItem`). `PlaceSheet` is a place at three heights
- `Features/Places/` — `PlacePicker`, the one search for places: over the map, for a photo, for a visit and for a payment without
  a place. `AddPlacePage` adds one that no list knows, and looks over one of Apple's before it is kept. `AppleSearch` asks Apple
- `Features/Capture/` — The black camera screen (`CaptureView`: viewfinder, shutter with its ring, flip, flash, and the stamp
  landing), the look before keeping (`LookView`: photo, place or choices, what you had, `Keep` and `Retake`)
  and `CaptureStrip`, which the map shows while a payment waits for its photo
- `Features/Profile/` — The sheet behind the map's profile button: the city, places and visits, "Stamps" (every place with
  its marks), "Want to go" (the saved places), "Amounts: Only you", and Settings
- `Features/Journal/` — A month of visits as a feed of photos or a grid of them (`JournalView`, `JournalMonth`, `VisitCaption`),
  with eating-out payments that have no place yet as quiet rows. A month without photos is always a feed. `VisitPage` is one
  visit: what you had, the payment behind it, the place, "Only me" and delete, and `PaymentPicker`
  the payments it may have been
- `Features/Recap/` — A month looked back on, page by page (`RecapView`, `RecapMonth`), and the picture to share (`RecapPoster`)
- `Features/Home/` — The `Money` tab. Review's row, then a week or month: total, budget, chart, categories, ways to pay, money in and out, habits, merchants, and the entries behind every figure
- `Features/Cards/` — The user's cards with limit, bill and due date, a card's own page, and the sheets that save a bill or a limit
- `Features/Friends/` — The `Friends` tab: friends' visits by week, people and requests, a person's page, the sign-in steps, the
  account with "What friends see", reporting and blocking. `BothBeenHere` stands on a place's sheet and `SharingLine` on a visit's page
- `Features/Activity/` — Unified ledger list, search/filters, transaction evidence & split controls. Opens from "Latest" on Money
- `Features/Review/` — Unknown merchants, possible duplicates, transfers/refunds, card bills and limits, and all payments to people at once. Opens from the first row of Money, and the Money tab carries its count
- `Features/Settings/` — One searchable list in few groups (`Setting.swift`): notifications and quiet hours, who sees what, look, storage,
  backup (`.daijinbackup`, made and read by `DaijinCore/Backup`), help, accounts, sources, Gmail connection and preview, the sources that use Shortcuts, statements, remembered merchants, demo, export/erase
- `Features/GetStarted/`, `Features/Editor/` — First launch; add and edit sheet
- `Intents/` — “Record Wallet tap”, “Add tap location”, “Add Wallet notification”, “Add bank app notification”, “Add bank SMS” and “Add bank email”, which the user's Shortcuts automations run, and sample actions that add nothing
- `Shortcuts/` — Makes the ready shortcuts. Not shipped in the app
- `Config/` — `Info.plist`, the Google client ID and your developer team, the places server's host and key, and the
  entitlements file that is only used when the private settings ask for it. `App.xcconfig` pulls them together
- `Resources/` — Asset catalog, privacy manifest, licence text, the starter places (`Places/`) and the sample journal's
  pictures (`SamplePhotos/`). Everything in here lands in one folder in the app, so every file name says what it belongs to
- `Artwork/` — The two first cat originals, and `import-cat.py`, which cuts new drawings for `Assets.xcassets/Cat`. Not shipped in the app

## How data flows

- `AppModel` owns the open ledger. Every change goes through `AppModel.perform`, which reloads the shared summaries.
- The personal ledger and the demo are separate SQLite files, opened by `LedgerVault`. Clearing the demo only opens the demo's file.
- The journal (places, visits, photos' names) is a second pair of files in its own folder, opened by `JournalVault`.
  `AppModel.journal` is the one that goes with the ledger on screen. No query reads both: a screen asks the journal for
  visits and the ledger what they cost (`visitPayments`). No amount is ever written to the journal.
- `JournalKeeper.run` keeps the two in step, on the user's own files only: after waiting taps and messages are taken in, and
  whenever the app comes forward. An eating-out payment at a known place becomes a visit that way. The starter places it
  knows are read once from `Resources/Places/places-*.json` (`AppModel.catalogue`). A shop's name alone says nothing about the
  town, so a starter place counts only while the user is known to be in its city (`Whereabouts`): by the nearest visit of
  that day, by visits on both sides of it within three days, or else by the home they named or picked at the first launch
  (`AppModel.namedHomes`). Otherwise the payment stays unplaced.
- The cat's pick and the ideas for a plan are for the town the user is around (`Surroundings`): where the iPhone is, else the last
  visit or their home. Outside the two launch cities they come from the user's own places and friends', and with none there is
  nothing. After three days without news from friends, today's round starts with something from before (`AppModel.lookBack`), and
  the widget has it where there would be only the cat.
- The sample journal is loaded whenever the sample ledger is. Clearing the sample empties the sample journal and removes
  only the photos it names. "Erase everything" empties both journals and removes every photo.
- `MomentFiles` turns a photo's name into a file: one that starts with `sample-` ships with the app, any other is in
  `Journal/Moments/`. It decodes pictures off the main thread at the size asked for and keeps them in memory.
- The map draws three kinds of place: the journal's own (`mapPins`), and the starter places the user has no history with.
  It reloads when `AppModel.journalRevision` or the ledger's revision changes. A pin's picture depends on how close the map
  is (`MapTier`): a dot, a round photo, a photo with its name.
- `AppModel.startCapture()` is the one way into capture from a screen: the map's button and the strip. `AppModel.showPlace(_:)`
  brings the map forward with that place's sheet open, and `AppModel.visitAdded(at:)` reloads the journal's screens and has
  that place's pin land with the cat.
- The camera is a full-screen cover on `RootView`, shown while `AppModel.capture.session` is set. A `CaptureSession` holds
  the photo, and `DraftShelf` a copy on disk from the shutter to `Keep`, so a crash or `Retake` loses nothing. A draft is no
  visit and is offered again at the camera. Only `Keep` writes to the journal: `MomentFiles.write` makes `<id>.heic` (2,048 pixels on
  the long edge) and `<id>.thumb.heic` (400) from the pixels alone, each under a temporary name and then moved into place,
  so no location or device data reaches a file. Then the visit's row is added with the file's SHA-256, and the fix in the
  row only. `JournalKeeper` runs, the cover closes and the pin lands. A first or fifth visit shows its stamp landing first.
  Between camera, look and stamp the new stage stands whole under the old one, which fades away (`uncovered(at:)`): fading
  both left a black screen for as long as the new one took to draw. The sample ledger always gets the pretend camera, also on
  an iPhone, and the user's own journal never does there.
- The place of a photo comes from `PlaceFinder`: a fix from `Locator` taken while the camera is open (failing that, where
  Shortcuts said the tap was), the journal's places, the starter places nearby and Apple's places to eat and drink, scored by
  `PlaceMatcher`. A clear winner is taken. Otherwise up to three are offered with search, and the pick is remembered for the
  payment's shop (`rememberShop`). From Apple only the identifier and the name are kept, with the user's own spot; a place the
  journal has already never moves. A test ledger never asks Apple. Location is looked for between opening and closing the
  camera and at no other time. Without a location a starter place is taken by the shop's name only in the city the user is
  known to be in, and offered as a choice where nobody knows. Without any place the visit is kept without one.
- A payment opens a `CaptureWindow` in the user's own journal, keyed by the tap's or the message's own ID
  (`CaptureModel.paymentReported`): every Apple Pay tap unless the shop is known for something else, and a bank message only
  for a shop the user has placed before, paid at within the last half hour by the bank's clock. While it is open the map shows
  `CaptureStrip`, the Lock Screen a Live Activity (`PhotoWait`, without an amount), and the shutter's ring runs down. A second report of the same payment shares the window
  and asks for nothing, and the same shop within half an hour is asked about once. A payment `JournalKeeper` has already tied
  to a photo taken before it asks for nothing either.
- Settings > Photo reminder is off until the user turns it on, which is when iOS asks about notifications. Then the first
  report of a payment posts "Take your photo" and nothing else, time-sensitive where the app has that entitlement. Tapping
  it opens the camera with animations off (`CaptureModel.openFromNotice`).
- A reminder needs a source. Whoever turns it on at the first start or on the first stamp picks one (`HearingChoice`), and its
  own page from Settings opens (`HearingSheet`, asked for with `AppModel.hearingAsk`). While none is on, the map has a card that
  says so until it is put away (`CaptureModel.saysSourceIsMissing`).
- “Record Wallet tap” takes an optional Location. The ready Apple Pay shortcut records the tap first and only then runs Get
  Current Location and “Add tap location”, because Shortcuts stops at an action that fails and a location is not always to be
  had. A tap recorded without one gets its place from the shutter.
- Photo files follow the journal's order: rows first, then files. A deleted visit is in "Recently deleted" for 30 days and
  can come back whole. After that, a little while after launch, `AppModel` sweeps what the user's own journal discarded (`filesToSweep`, remove, `didSweep`), and any photo file over an hour
  old that no visit names, such as one written just before the app ended (`removeStrays`). Clearing the sample and erasing
  remove the files the journals name as they empty.
- Apple's search is asked for what the user types and nothing else. A payment's shop name is a `hint`: compared with names on
  the iPhone, never typed for the user. A suggestion is kept only through `AddPlacePage`, with the name, kind and spot the user
  agreed to. On the map it opens as it is, and its area and kind are asked for again each time (`AppleDetails`).
- The Journal shows one month (`JournalMonth.load`): the journal's visits, the ledger's `visitPayments` for them, and the
  month's `unlinkedEatingOutPayments`. Picking a place for one of those makes a visit there, ties it with
  `JournalKeeper.link` and remembers the shop (`AppModel.place(_:at:)`).
- A visit's page opens by its identifier: pushed in the Journal (`JournalRoute.visit`), or as a sheet from anywhere with
  `.visitSheet($visit)`, as the place sheet does. Which payment stands behind a visit only ever changes through
  `JournalKeeper.link` and `unlink` (`AppModel.linkPayment`, `unlinkPayment`), the user's word, which the keeper keeps.
- `AppModel.removeVisit` leaves the row and the photo for a while and offers Undo (`VisitOffer`, shown by `visitUndoBar()`).
  Once the files were swept the offer says it is too late, and nothing else.
- A recap opens with `.recap($request)` for any month. Its counts are the journal's (`recap`, `Stamp.stamps`), its one
  amount the ledger's `visitSpending`. The picture on its last page is made from `RecapPoster.Content`, which has a title,
  counts and photos and no amount. It is handed to the share sheet as a file in the temporary folder, which is removed when
  the recap closes. The cost page counts visits only: an eating-out payment without a place is on Money and not in it.
- Money can be locked (`MoneyLock`, `.lockedByMoney()`) and put away (`Preferences.money`). Outside Money an amount shows only
  when `AppModel.showsAmountsOutsideMoney`. `SwitcherCover` hides every page from the app switcher.
- `AppModel.tab` is the tab in front and `AppModel.moneyPath` what Money has pushed. A reminder, or "Open Review" in a
  source's settings, changes those two and nothing else.
- `SpendingLedger.lines(matching:)` in `DaijinCore` is the only definition of spending. Views only add up lines and days that came from it.
- `GmailModel` runs sign-in, preview, import and disconnect. It only ever writes to the personal ledger. Connected, it also
  reads new mail in the background refresh it shares with friends' news (iOS keeps one such request for an app). While the
  iPhone is locked the ledger is sealed, so that does nothing and is asked for again. A payment just made and read there opens
  its `CaptureWindow` by the rules for a bank message. Nothing on screen promises any of it: iOS decides when, and whether.
- A card or account a bank names for the first time makes itself (`AppModel.nameNewAccounts`). Undone, its payments wait again
  and the same name is a question in Review from then on (`refusedAccount`), until the user says which account it is.
- `WalletModel` turns Apple Pay on and off. A tap is first written to `WalletInbox`, one file each, and then moved into
  the personal ledger. The ledger can't be opened while the iPhone is locked, but a new inbox file can be created then.
  The tap keeps its ID on the way, so stopping between the two steps neither loses it nor adds it twice.
- `MessageModel` does the same for bank SMS, Mail and both kinds of notification, through a `MessageInbox` each. The text is read in memory
  when it arrives, and only a payment's parsed fields are written. Codes, adverts and reminders leave nothing behind.
- The same alert through two channels (an SMS delivered and pasted, an email from Gmail and Mail) counts once. The same text
  twice through one channel is a question in Review, because two real purchases can read alike.
- A forwarded email counts from when the bank sent it, read from the `Date` line above it. Forwarded twice, it counts once if
  that line gives the seconds; otherwise Review asks.
- The ledger is the only truth. Every tap, notification, SMS, email and statement row is a witness (`PaymentObservation`), and
  matching files each witness under at most one entry. Two reports from different sources with the same amount, card and shop
  within minutes are one purchase. Two from the same source are two, or a question in Review when that isn't clear.
- A tap is filed under the card chosen in Settings, which may be wrong. A bank's report, or a Wallet notification that shows the
  card's number, moves it to the card it names (`CardWord`). Two reports that each name another card are two purchases.
- Whichever source knows more fills in the entry: a bank's card number, time and reference beat Wallet's. Taking a source away
  removes only its witness, and the entry stays while another one, or the user, still vouches for it.
- A pasted message belongs to no source that can be turned off. The user saw it and added it.
- `StatementModel` holds a chosen file until its sheet closes. `StatementFile` reads it in memory, and `LedgerStore` files each
  row to at most one purchase in a single transaction. The preview is that same import, rolled back.
- A statement is checked only while its own totals explain every paisa and the ledger still agrees with every row. That is
  worked out each time it is shown, so a later edit can take it away.
- `GoogleAuthorizer` signs in with GoogleSignIn, and `DaijinApp` hands it the link that comes back. `GmailRESTClient` only sends GET requests.
- A bank email format counts by itself only once it is listed in `BankEmailReader.provenFormats`, which needs a passing
  redacted sample in `DaijinCore/Tests/DaijinCoreTests/RedactedSamples/` (ignored by git). Until then it goes to Review.
- `spendingReport` slices the same `SpendingLedger` lines into categories and merchants, so the parts add up to the total on
  Money and Activity. A figure's list is an `Evidence`: the same `LedgerFilter` gives both the rows and their total.
- Two periods are compared only over equal stretches, with three purchases or more in each, and only while nothing known is
  missing from either. `SpendingGap` is the list of reasons, shown next to the figure.
- Averages are for reading only. The monthly budget, weekly limits and targets are the user's own numbers. Daijin never fills one in.
- `NudgeModel` hands iOS one dated reminder a week from `NudgePlan`, for twelve weeks, and adds later ones on each visit. A new
  day or time starts at least a week after the last reminder. Notifications are asked for when it is turned on.
- What a bank prints about a card (limit, available, owed) is kept as a `CardSnapshot` beside the payment it came with. The newest by the
  bank's own time wins. "Used" on Money is always that figure with its date, never a sum of purchases.
- A `CardBill` or a limit read from mail waits in Review and shows nowhere else until the user saves it. Whether a bill is paid is worked
  out from repayments each time (`BillStatus`), never stored. An overdue one leaves Money when the user says "Paid" or puts it
  away, or once the card's next statement is there (`isOnMoney`). A payment belongs to the card whose number the bank printed, and one
  that is still a question in Review counts once.
- `CashFlow` counts money in, and spending as `SpendingLedger` does. Refunds, own transfers and card repayments are not money in.
- `DueReminderModel` hands iOS two notices for each card's newest bill while it is unpaid: some days ahead, and on the day. They never say how much or which card.
- `SocialModel` holds one line at a time: a file, a server and the `SocialSync` between them. The sample's and the user's own
  are different files, servers and picture folders. It is handed the journal and never the ledger.
- When the journal changes, `SocialModel` queues what may be shared and sends it. It reads and sends again when the app comes
  forward and when the feed is pulled down. A visit goes up at once, and the server shows it to
  friends two hours after the visit or after it arrived, whichever is later; one more than a day old by then, at once. A deleted visit is taken back when its Undo is gone
  or the app leaves the screen. One taken back on another phone becomes "Only me" here before anything else is sent, and one
  made close friends only there is that here too (`SocialSync.takeWithdrawals`). Its page says it was taken back, and shares it again.
- Who sees a visit is always said by the server's last word (`SocialModel.sharing(of:)`): one just made "Only me" is still seen
  until that was sent.
- Somebody's code opens `InvitationPage`, which adds them in one tap. The invitation is kept until it is answered, also through a restart.
- Joining shares nothing from before. That is the last question of the sign-in, "No" unless changed, and until it is answered
  nothing is sent. Changing it later is in the Friends account. Signing in again takes nothing back, whatever the answer:
  only the switch in the account does. A second iPhone sends no dates for the confirmations, so the server keeps the first.
- Signing out or deleting the account empties the Friends file and its pictures, and touches neither journal nor ledger.
  "Erase everything" signs out first, then empties the journal: the other way round would take back every shared visit. The
  account stays on the server until it is deleted in Friends. Removals the server couldn't be told about stay behind as
  identifiers and go up when the same person signs in here again.
- A friend's picture is a `Moment` named by its path on the server. `MomentFiles.elsewhere` fetches it through
  `SocialSync.photo(at:)`, so `MomentPhoto` and the photo viewer show it like any other.
- A friend's place opens on the map when the map knows it, and otherwise in `SpotSheet`. Neither adds it to the journal.
- Friends talk to `SocialBackend` in `DaijinCore` and never to a network library. `SupabaseSocial` is the real one: it
  sends what `SupabaseRows` spells out (a place, a time, one line, two photo paths, a handle and a name) and reduces every
  failure to a `SocialError`. Nothing the server said is shown or logged, and nothing from the ledger is ever sent.
- A photo leaves the phone only as `PhotoShrinker` writes it: redrawn at 1600 pixels (400 for the thumbnail) and saved as a
  JPEG with every part that isn't the picture cut out, so no location, camera or date goes with it.
- Sign in with Apple asks for no name and no email. The session is kept in the Keychain by supabase-swift; deleting the
  app and installing it again starts signed out.
- Later adapters implement the protocols in `DaijinCore/Sources/ObservationSource.swift`.

Phases 1 to 6 of [`BUILD_PLAN.md`](../BUILD_PLAN.md) are implemented. Gmail sign-in and forwarded Axis alerts work on an
iPhone, and the email reader was checked against a year of real Axis and HSBC mail. Capture runs in the simulator with the
pretend camera only: the real camera, the hardware buttons, a location handed over by Shortcuts and the notification on a
locked iPhone need an iPhone. Not tested yet: Apple Pay with a real tap,
notifications, SMS and Mail automations with real messages on an iPhone (also while locked), statements with a real file, the weekly
and the bill reminder on an iPhone, and whether forwarding from iCloud keeps the bank's signature. Friends works
against its pretend server, and the real one's requests were read against the SQL. Nothing in it has run against a real
Supabase project or a real Apple sign-in.
