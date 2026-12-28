# Places: a map journal with the money on the side

Brief written 2026-12-25 from seven research and design reviews (similar apps, map design and MapKit, motion, visual
system, capture and location, backend and sign-in, place data). It is the contract for the `places` branch. The app as
a spending tracker only is kept at the tag `expense-tracker-v1` (branch `phase-5-6`).

## The idea

The payment is the check-in. You pay at a café, Daijin asks for one real photo, and the visit lands on your map with the
photo, what you had and the amount. Each place builds a history. Friends see each other's visits, never amounts.
Launch cities: Chennai and Bengaluru.

## Decisions (change them if the owner says so)

| Topic | Decision |
| --- | --- |
| Tabs | `Map`, `Journal`, `Money`. `Friends` is the fourth, in the sample and in a build that has a server; without one it isn't there. Capture is a button and a timed strip, never a tab. |
| Money | Today's Home, unchanged in content. Review is its first row with the count, and the tab carries the badge. Activity opens from "Latest". |
| Visit | One place, one time, at most one photo, one line of what you had. A visit can exist without a photo and without a payment. |
| Two ways in | Pay then shoot (café): the payment opens a 30-minute window. Shoot then pay (restaurant): a photo taken first is joined by the payment that follows within 3 hours. |
| Paid | A visit with a payment behind it shows a small check. Nothing is taken away from one without. |
| Real photos | Camera only, one shot, with a look and a retake before it is kept. Never sent anywhere without that look. No import from the gallery in the first version. |
| What counts | Payments in "Cafés & eating out" become visits by themselves when the place is known. Food delivery, payments to people and everything else never do. The user can add any place by taking a photo there. |
| Place | Found from the location at the shutter (or at the tap when Shortcuts hands it over) plus the shop's name, scored. A clear winner is taken; otherwise the top three are offered once and the answer is remembered for that shop. A place in no list is added by hand: its name, its kind, and its spot under a pin on a small map. |
| What Apple is asked | Places to eat near the photo, at the shutter, which sends Apple that position; and suggestions for what the user types in search. Never a shop's name from a bank: that is only compared with names on the iPhone. |
| Starter places | About 150 to 300 well-known cafés, restaurants, bakeries, dessert places, bars and breweries per city, built from Overture Maps and OpenStreetMap by `tools/places/`, then edited by hand. Never from Apple, Google, Zomato or Swiggy. |
| Empty map | Day one shows the starter places as quiet dots and every past eating-out payment whose place is known. |
| Amounts | Stay on this iPhone. What is sent to the server has no amount field at all, and a test proves it. Beside a photo an amount is small, gray, whole rupees and last. |
| Totals | "Spent here" and every recap figure come from `SpendingLedger`, the same query as Money. |
| Sharing | Past visits only, never live location. A visit goes to the server soon after Keep, and the server holds it back from friends for two hours after it first had it and its photo. Only one that was more than a day old when it was first sent is there at once: it says nothing of where anybody is now. At an Apple place it carries where the photo was taken; the agreement at sign-in says so. Only cafés, restaurants, bakeries and dessert places share by default; bars, breweries and any place of no known kind are "Only me" unless changed. Each visit has an "Only me" switch. A deleted visit leaves friends once its Undo is gone. Taken back on one phone, it stays taken back on the others until the user shares it again, also on a phone that was signed out then or has a backup in it. The server counts how often it was decided who sees a visit (`revision`), and takes "more people" only from a phone that knows the last count or whose user just chose it (`visit_changed` otherwise). Another line or photo never widens anything. |
| Friends | Mutual, by handle. By code: `daijin://add/<handle>` as a QR code, which opens a page that adds that person in one tap and asks nobody by itself. A link people can tap in a chat needs the public page first (below). No contacts upload, and nobody is suggested. No comments, no public feed. A reply is private to the two people. Muting stays on the phone and they aren't told. A bell on one friend says their new visits by name, also with other notices off; it is kept on the phone, and muting wins. The friends list searches what friends shared, on the phone. |
| Reactions | Two on a friend's visit. A paw says "nice". "Want to go" puts the place on the user's own list and tells the friend. |
| Together | Plans, notes left at a place, replies, favourites, same table, the year, the widget: `together.md`. |
| Every day | **Today's round**, a strip above the week: friends' new visits, a photo from this day a month or a year ago, then the cat's pick, one place the user hasn't been to. The map flies from stop to stop. Over in half a minute, then gone until tomorrow. It works with no friends at all. The pick is worked out on the iPhone a week ahead (`PickPlan`), from friends' places, "Want to go" and starter places. |
| Reminders about it | Off until turned on: the daily pick at a time the user sets, and what friends did, which the app looks for in the background when iOS lets it. Real push needs the Apple membership. |
| First launch | Three taps: a city, a few places to tick, the map. A ticked place is "Want to go", never a made-up visit. |
| Handles | One change is free, then one in 30 days. A handle given up is held for 90 days for the one who had it. |
| Sign-in | Sign in with Apple, asked for when the user opens Friends, never at first launch. The map, journal and money work signed out. 18+ and a plain list of what is uploaded. |
| Backend | Supabase in Mumbai: Postgres with row rules, Auth, Storage, a few functions. No Realtime. The phone stays local-first. |
| Rewards | A stamp for a first visit and one for the fifth. No streaks, no daily alarm, no "you missed it". |
| Cat | Sits on the place visited last. It sinks there and rises at the new one; it never slides across the map. |

## How it looks

Photo-led, with the same black, white and gray around it. The map is the largest colored surface, so it is always muted
with Apple's own places hidden. Nothing is ever drawn on a photo. Rules: `.claude/rules/ios-ui.md`.

**Type** (SF Pro only; tokens in `DesignSystem/Type.swift`):

| Token | Style | Use |
| --- | --- | --- |
| `hero` | 52 semibold, scales with `.largeTitle` | The Money total only |
| `display` | `.largeTitle` bold | Place name, Journal month |
| `title` | `.title2` semibold | Sheet and capture titles |
| `body` | `.body`; semibold for names | Everything else |
| `sub` | `.subheadline`, secondary ink | Time, area, amount |
| `stamp` | `.footnote` semibold | Pin counts, labels on glass |

**Color:** the six existing tokens. Persimmon appears only on the capture button, the shutter ring, the selected pin, the
add button in Money, today in a chart and the cat. Never on or next to a photo.

**Space and corners:** `Space` as now, plus `Space.page = 20` as the one side margin. Radii: 4 bars, 12 thumbnails, 20 photos
and payment cards, capsule or circle for controls.

**Photo:** 3:4 upright. Radius 20. No border, shadow, badge or text on it. Under it, two lines: place and time; then what
you had, the area, and the amount last.

**Motion** (tokens in `DesignSystem/Motion.swift`; each falls back to `fade` under Reduce Motion):

| Token | Value | For |
| --- | --- | --- |
| `quick` | `.snappy(duration: 0.25)` | Presses, selection, digits |
| `move` | `.smooth(duration: 0.4)` | Things that travel: camera, layout, photo |
| `arrive` | `.spring(duration: 0.5, bounce: 0.25)` | Things that land: pin, stamp, cat |
| `fade` | `.easeOut(duration: 0.2)` | Opacity |

Haptics: selection for a pin, medium impact for the shutter (after the capture), rigid for a stamp, soft for the cat,
success and error for saving. Photos open with the system zoom transition, and so do
the camera, the search and the profile, out of the buttons that open them (`Origin.swift`). Leaving a photo after swiping
closes onto the photo in front, and the list behind has scrolled there. The picture taken travels from the viewfinder to the
look and on to the stamp. Never animated: totals on first load, rows
while scrolling, tab changes, the map while a finger is on it, anything looping but the cat.

## Screens

- **Map.** A full-screen muted map (`MKMapView` wrapped, because only it clusters). Top left: the city as a glass menu.
  Top right: search and the profile. Bottom right: the capture button, with locate above it. Pins by zoom: at city level a
  visited place is a solid dot, a saved one a ring, a starter place a small gray dot; closer, a visited place becomes a round
  photo (36, then 44 with its name). The selected pin grows and gets a persimmon ring. Clusters show the newest photo and a
  count. Above the tab bar: "This week · 5 places · ₹3,240", which becomes the capture strip while a window is open.
- **Place.** A sheet over the map with three heights. In order: name, area with its stamps, the cat's pick, what can be
  done there, what waits, photos, friends, visits. Low shows the first of these, full every visit as a row.
- **Capture.** Black. Place name and time left on top, a 3:4 viewfinder, a white shutter whose persimmon ring runs down,
  flip and flash. After the shot: the photo, "What did you have?" with chips from earlier visits, the amount if known,
  Keep and Retake. If the place is unclear, three choices before Keep.
- **Journal.** The month as a heading, visits as photos with their two lines, payments without a photo as plain rows.
  Search stands in the bar; the switch between feed and a three-column grid is in its menu. A photo opens full screen on black. The month's recap opens from the heading.
- **Cities and trips.** Under the Journal's "…" and in the profile: cities as photos, trips as one spread each, home towns to
  set. A trip has its days, a map of the way, a name and a cover, and a picture to share without a cost or a place's name. Eight cities
  have a stamp of their own; the coast, the hills, old towns and all others share four. They stand among the stamps.
- **Money.** Home as it is, with Review as a row and Activity behind "Latest".
- **Profile.** From the map: the name friends know (once signed in), city, counts, cities and trips, then one row to Settings, plus "Amounts: only you".
- **Round.** A low sheet over the map: photo, friend, place and time, the two reactions, "Next". The last stop is the pick, with
  the cat, "Want to go", directions, and the switch for its reminder.
- **Friends** (with sign-in). The bell opens what friends did, new things first. With no friends yet the page is the user's code. Friends' visits grouped by week, a photo with name above and no amount. "You've both been here"
  on a place. Requests, handle search, block and report.

## Data

Three stores, never one query across them.

- **Ledger** (`personal.sqlite`, sealed while locked, as now). Gains only `visitLink`: which entry stands behind which visit.
  It moves with the entry when two reports merge, and delete, undo, export and erase carry it.
- **Journal** (`Journal/journal.sqlite` and a separate demo file; readable after first unlock; always backed up). Places,
  visits, the photo's file names and facts, saved places and the remembered shop-to-place answers.
  Photos are files in `Journal/Moments/`: `<id>.heic` at 2048 px and `<id>.thumb.heic` at 400 px. No amount is ever
  written to this store.
- **Friends** (a file of its own beside those, one more for the demo). What friends shared, the outbox, and what the server
  is still owed after a sign-out or an erase. No amount here either.
- **Starter places** are read-only JSON in the app. A place enters the journal only when the user visits or saves it.
- From Apple Maps only the place identifier is kept for good. A place found near a photo gets the photo's own spot. One
  picked in search is looked over first: the user agrees to its name, kind and spot on the page that adds a place, which
  starts with Apple's. Apple's address, hours and category are fetched again when shown.
- Demo visits live only in the demo files, and their photos are pictures the app ships. A photo taken in the sample is a
  file beside the real ones, told apart by its row. Clearing the demo never opens the personal ones.

Core types (in `DaijinCore/Journal/`, plain Swift, no MapKit, CoreLocation or UIKit): `Coordinate`, `City`, `Place`,
`PlaceCategory`, `Visit`, `Moment`, `SeedCatalogue`, `PlaceMatcher`, `CaptureWindow`, `JournalStore`, `JournalVault`,
`PlacePage`, `Stamp`, `Recap`. The app owns MapKit, CoreLocation, the camera and notifications behind small protocols
with fakes, as Gmail does.

## Tap to pin

1. The Apple Pay automation runs `RecordWalletTapIntent` in the background. The tap is saved first, as today.
2. If Shortcuts handed over a location, it is kept with the tap and forgotten at the first launch two days later. Otherwise none; the shutter gives one later.
3. If the user turned the reminder on (Settings, off at first), the intent posts a time-sensitive notice that says only
   "Take your photo". Tapping it opens the camera, over whatever was open. The strip on the map is there either way.
4. At the shutter the app takes a location fix, saves the photo and thumbnail, then the visit.
5. The place is scored from distance and name. Clear winner: taken. Otherwise three choices. Without a location a starter place
   counts by its name only in the city the user is known to be in: by a visit in those days, or else by their home.
6. The tap's entry, and the bank's email that merges into it later, are linked to the visit.
7. A bank message that arrives with no tap opens the same window if it is under 30 minutes old and the shop is one the
   user has placed before. The first UPI payment at a new café therefore asks for nothing: a bank's message may be about
   anything, and the camera is one tap away.
8. A payment that arrives while the camera is open is answered by that photo.

## Order of work

Stop after each step with tests passing.

1. **Core journal:** types, stores, starter places, matching, links to the ledger, place totals, stamps, recap, demo data.
2. **Starter places:** `tools/places/`, the two JSON files, their licence and notices.
3. **Shell and tokens:** type, motion and radius tokens, the new rules, three tabs, Money with Review and Activity inside.
4. **Map and place page.**
5. **Capture:** camera, storage, the window, the notice, the location in the intent and the shortcut.
6. **Journal, photo viewer, stamps and recap.**
7. **Friends without a server:** `SocialBackend`, a scripted fake with pretend friends, the local store and outbox, sign-in
   and Friends screens.
8. **Server:** `backend/supabase/` schema and rules, the live adapter, account deletion, report and block.
9. Screenshots in light, dark and the largest text, a design review of them, then the `reviewer` agent.

## To do

- [x] 1 Core journal
- [x] 2 Starter places for Chennai and Bengaluru
- [x] 3 Shell and tokens
- [x] 4 Map and place page
- [x] 5 Capture
- [x] 6 Journal, viewer, stamps, recap
- [x] 7 Friends with a pretend server
- [x] 8 Sign-in and the real server (authentication)
- [ ] 9 Screenshots and reviews. In this order:
  - [x] Every screen test once on the combined code. Since the steps were put together only the ones that were touched ran.
        Build once with `build-for-testing`, then `-parallel-testing-enabled NO test-without-building`, a class at a time.
        The old money tests (`MessageFlow`, `ShortcutsRun`, `Statement`, `Wallet`) last ran at step 3.
  - [x] A Release build
  - [x] Pictures of the four tabs, a place with friends, a visit's page, the place search, adding a place and the camera's
        look, in light, dark and the largest text. Look at them, then polish.
  - [x] The `reviewer` agent on the whole branch, and what it found
  - [ ] A pull request into `main`, when the owner says so
- [x] Rough edges already known:
  - [x] The dark map has a navy cast, and pins can sit under the week strip
  - [x] "Sample" is a second capsule next to the city
  - [x] The photo viewer closes onto the photo it opened from, also after swiping far away, and doesn't name the friend
  - [x] The undo message may cover a caption; the camera's hint is partly hidden at the largest text
  - [x] The recap is blank for a moment on a cold start
  - [x] "Keep them to myself" takes back earlier shares when someone signs in again
  - [x] Shares still to be taken back are forgotten when everything is erased offline
  - [x] A second phone tells the server today's date for the agreement, not the day it was given
- [x] Friends, made better (December 2026):
  - [x] The daily round, its reminder, and notices of what friends did
  - [x] "Want to go" as a second reaction, the activity list, profile pictures, the invite code
  - [x] A first launch with a city and places, the rules of conduct, a page that says one was signed out
  - [x] Fixed: earlier visits taken back by the wrong date, "free" handles that were refused, a cancelled request that
        locked for a week, a reported visit that stayed on screen
  - [x] The cat across the app: scenes for the first launch and signing in, a drawing for every empty page, the invite code
        on a card it holds, and Stamps as a page of a passport
- [x] Together, both rounds (December 2026), in `together.md`: built and merged. Still to be tried on a real iPhone: the
      widget, Spotlight, Siri, changing the icon, Save to Photos
- [x] The server reads from the caller's friends and no longer from everyone's rows (migration eleven)
- [ ] `together()` still sends every reply and note each time. Give it a cursor before anyone has thousands
  - [x] The rest of its drawings: it waves, searches, eats and wakes up, and has a dosa, a cake, a map and an umbrella
- [x] Before the first test with real friends (28 December 2026). How sharing works between two phones is in
      `backend/supabase/README.md`:
  - [x] A photo taken again, a visit made "Only me" and one deleted win on every phone the user has, whichever was
        offline, signed out or restored. The server counts a visit's changes, and a phone that is behind must ask first
  - [x] "Friends still see this until it's sent", "Taken back on your other iPhone" and "Hidden after reports" say why
  - [x] Lines under a plan, people added to a settled plan, and word of a cancelled one also after quiet hours
  - [x] An invitation has its own page, also before signing in; the bell, muting and hiding decide what is told
  - [x] The agreement is asked again when it grows; what the server holds can be saved; Apple's answer when an account goes
  - [x] Somebody who was blocked or stopped can't come back with a new account. A migration of its own that can be left out
  - [x] A visit's city comes from where it was, not from a namesake elsewhere; guides for any town
  - [x] "Remind me" asks what should set it off; a photo closes when it is drawn down
- [ ] Known and left for later:
  - Neighbourhoods, the day's pick and ideas for a plan know Chennai and Bengaluru only
  - An event put into the calendar doesn't follow a plan that moves: that needs full access to the calendar
  - Who left a plan is remembered on this iPhone only
  - Friends and mail share the one moment iOS gives in the background
  - After a read that failed, a "share again" chosen here can still beat a narrower choice made on another phone
- [ ] Later: printed year book,
      front-and-back photo, Google sign-in, a Live Activity for the window

For the owner to decide:

- [ ] A place picked from Apple's search and put on "Want to go" from the map keeps Apple's name and spot with the
      identifier. Apple's terms allow the identifier only. Either accept that, or have the map ask for a look too.
- [ ] Whether a visit should wait on the iPhone for the two hours instead of on the server. On the server friends get it
      even when the app is closed.
- [ ] Whether Apple may be asked for places near a photo. Without it, only starter places and the user's own are found.

Only the owner can do these:

- [ ] Apple Developer Program membership, then Sign in with Apple, Push and Time Sensitive on the app ID
- [ ] A Supabase project in Mumbai, with the Apple provider, PostGIS and the photo bucket
- [ ] `Daijin/Config/Supabase.local.xcconfig` with the project host and publishable key
- [ ] Fill in the blanks in `web/` (name, address, support mail), put it online, and turn on associated domains, so that
      an invite is one tap
- [ ] On the iPhone: add the new Apple Pay shortcut again, and allow camera, notifications and location
- [ ] Check on real taps: does Shortcuts hand over a location while locked, and does the notice arrive

## Traps

- A photo must never be sent the moment it is taken. Instagram's Instants did that and people turned it off.
- A bill on the table in a photo shows the amount. Say so once, at the first capture.
- A delivery order, paying for someone else, and UPI to a person are not visits.
- An email's time may be inexact (`isEventTimeExact`). Never join it to a photo by time alone then.
- The ledger can't be opened while locked, so nothing at tap time may need an entry. Key on the tap's ID.
- `absorb` deletes the tap's entry when it merges with the bank's. The link must follow.
- Apple's terms forbid storing map data or building a place list from it. Place identifiers are the stated exception.
- Apple Maps has no Look Around in India. Search quality there needs a check on an iPhone.
- The simulator has no camera. The camera sits behind a protocol with a fake that returns a made-up picture.
- Screen tests tap tabs and rely on identifiers like `period-total`, `awaiting`, `category-*`. Keep them working inside Money.

## Sources

Reports from 2026-12-25, summarized above. Apple: [place IDs](https://developer.apple.com/documentation/mapkit/identifying-unique-locations-with-place-ids),
[zoom transition](https://developer.apple.com/documentation/swiftui/navigationtransition/zoom(sourceid:in:)),
[notification actions](https://developer.apple.com/documentation/usernotifications/unnotificationactionoptions/foreground),
[AVCam](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app),
[review guidelines](https://developer.apple.com/app-store/review/guidelines/).
Data: [Overture attribution](https://docs.overturemaps.org/attribution/), [ODbL](https://opendatacommons.org/licenses/odbl/1-0/).
Backend: [Supabase regions](https://supabase.com/docs/guides/platform/regions), [Apple sign-in](https://supabase.com/docs/guides/auth/social-login/auth-apple).
Similar apps: Zest, Instagram Instants, BeReal, Locket, Beli, Corner, Polarsteps, Retro, Bump, Swarm.
