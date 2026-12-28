# Travel, profiles and the rest of a social app (round three)

The owner asked for a good friend's profile with a layout of its own, a journal of the cities somebody has been to (holidays and all), full
settings, and everything a social app should have.

A to D are built and joined on `places`. What follows is what was asked for; where the code differs, the code is right.

## What stands already (core)

- `Town`, `TownAtlas`: about 5,300 towns in `towns.tsv`, looked up on the phone. `app.atlas`, `app.loadAtlas()`.
- `Travels`: `homes`, `towns` (`TownPage`), `trips` (`Trip`, with days and stops), `countries`. Worked out from visits, never stored, never uploaded.
  `app.travels()` for the user, `app.travels(of: FriendPage)` for a friend, from what they shared.
- `app.homeTowns`: where the user lives: the town picked at the first launch, until they set another. Empty for those who started before that was kept.
- The sample has a trip to Goa (four days) and a weekend in Pondicherry; Asha was in Goa, Kabir in Pondicherry.

## A: Cities and trips (the user's own)

- **Cities** in Profile, beside Neighbourhoods, and from the Journal's menu. The newest first: a town's name large, its facts ("3 trips · 9 places ·
  Dec 2026"), and its photos running off the edge. Countries as headings once there is more than one. Home towns last.
- **A town's page**: a muted map of its places, photos, places by visits, trips there, "Friends who have been". Chennai and Bengaluru also lead to
  Neighbourhoods.
- **Trips**: a trip reads like a journal. Its name and dates, a map with the way from stop to stop, then day by day: "Day 1 · Goa", photos, what they had
  and with whom. What it cost, from `SpendingLedger`, only to the user. Friends who were there on the same days. The user can give it a name and choose
  its cover, kept in the journal store by `Trip.id`.
- **A trip to share**: a picture as `ShareVisit` and the guide make them. Never an amount, nobody's name but by choice.
- **The map**: the city menu lists the towns the user has been to, and flies there. In a town without starter places everything else works.
- **While away**: the Journal's month shows a trip as one line that opens it. When home again, "Goa, 4 days, 12 photos" once, as a row, never a notice.
- **Home towns** as a settings page.
- **Year recap**: a page for the year's trips and towns when there were any.

## B: The friend's profile

It should look like no other app's: not a grid under a row of numbers. It opens on **their map**.

- Top: a muted map edge to edge, a dot for each town they shared visits from, theirs filled and the ones both know ringed. It moves with the scroll and can be
  opened full screen, with their places as pins.
- Their picture stands across its lower edge, then the name large, `@handle`, their own line (`about`, from C), and one line of facts: "Friends since March · 4 towns · 23 places".
- Three things to do, as plain icons with words: Make a plan, Leave a note, Notify me. Mute, remove, block and report stay behind "…".
- Then three pages, switched by words and by swiping: **Journal** (their visits by month and trip, a trip as one spread: "Goa · 4 days"), **Cities** (as in A, theirs),
  **Together** (tables shared, places both go back to, where both want to go, plans, "New to you").
- Favourites stand above the pages. An empty page says so with the cat. Before friendship: name, picture, handle and the button, nothing else.
- **The user's own profile, as friends see it**, is the same screen, from Profile and from the account. Editing starts there.
- **Friends list**: search in what friends shared ("biryani", "Goa", "Asha"), order by newest, and who hasn't shared yet.

## C: Server and audience

- `profiles.about`: one line of the user's own, up to 80 characters, checked against the word list, sent with the card everywhere it goes.
- **Close friends**: a private list. A visit is "Only me", "Close friends" or "Friends". Nobody learns that a list exists or whether they are on it: a visit they
  can't see isn't there. The rule is the server's, in `visits_read`, storage, `changes_since`, reactions, replies and tombstones. Taking somebody off the list takes those visits back
  from their phone.
- **Push**: a function that sends through APNs from an outbox table, for requests, paws, wants, plans, notes, replies and new visits when they become visible. No words of a
  note, no place and no amount in the payload: only who and what kind. Each kind can be off, and quiet hours hold on the server.
- **Web pages** in `web/`: privacy, terms, support, community rules, and the page an invite link opens. Drafts for the owner to read, not published by anyone else.

## D: Settings, backup and help

- One place, grouped and searchable: You, Friends and sharing, Notifications, Look, Money, Journal, Your data, Help, About.
- **Notifications**: each kind by itself, and quiet hours. **Look**: system, light or dark; the icon; haptics. **Who sees what**: the default for each kind of place, muted, blocked, close friends.
- **Storage**: what photos take, friends' photos kept, clear them, full-size photos over Wi-Fi only.
- **Backup**: the whole journal with its photos as one file to keep where the user likes, and bringing it back, also on a new iPhone. Money only when asked for, and said so.
- **Help**: the questions people ask, a report that shows what it holds before it is sent and never holds an amount, a place or a name, and what went wrong lately from MetricKit.
