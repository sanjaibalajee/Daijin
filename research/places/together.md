# Together: what gets friends to the same table

Brief of 2026-12-27, from an audit of every screen, an earlier social audit, and research into the social apps of 2026.
It adds to [`README.md`](README.md), whose decisions stand unless this page changes one by name.

## Why

Until now a friend could see a visit, leave a paw or say "want to go". Then nothing happened. Friends-only photo sharing is
crowded by the end of 2026 (Frenzy, Yope, Retro, Locket, Instagram's Instants), and so is paying as the check-in (Zest).
What none of them does is turn what friends have eaten into the next meal together. That is what this adds:

> see it, want it, plan it, eat it, remember it.

No streaks, no scores, no ranking of friends, no contacts upload, no public feed. Missing a week costs nothing.

## On the server

Four things, all between friends. The phone reads them whole with one call, `together()`, after each `changes_since`.

| | Plan | Left note | Reply | Favourites |
| --- | --- | --- | --- | --- |
| What | One to three places, one time, up to eleven friends. Everyone says In or Can't and votes for a place. The maker settles it | A line left at a place for one friend. It is sealed until they have been there | A private line about one visit, between its author and one friend | Up to four places on a profile |
| Free text | Short lines to everybody on it, 1 to 200 characters | 1 to 140 characters | 1 to 200 characters | None |
| Seen by | The people in it | Writer: all of it. Reader: who and where, and the words once opened | The two of them | Friends |
| Gone | A day after its time, or when called off | Taken back by the writer, or removed by either | Deleted by whoever wrote it, or with the visit | When changed |

Rules that hold for all four:

- **No amount, no payment, no live location.** A plan says where people *mean* to go, to the people asked and nobody else.
- **Friends only.** The maker, writer or sender must be an accepted friend of the other at that moment. Blocking someone or
  ending the friendship takes away everything between the two: their notes and replies both ways, and each other's part in a
  plan the other made. In a plan made by a third person two people who blocked each other are never shown to one another.
- **People in a plan see each other's name, handle and picture**, also when they are not friends. The agreement says so.
- **Text goes through the word list** and can be reported, like a visit's note. Three different reporters can't exist for a
  private line, so one report hides it from the reporter at once and mails the moderator.
- **A plan can be moved**, settled or not: another time or another place opens it again and asks everybody again. A place taken off
  an open plan only loses its votes. Somebody who left stays away until the maker puts them back by hand, and is then asked again.
- **Daily limits:** 20 plans, 20 notes, 200 replies, 200 lines on plans. Since part 15 also 100 searches for people, 500 paws and "Want to go",
  1,000 saves, 200 blocks and 60 notices about plans. The numbers are in `private.limits`.
- **Two hours.** A note reaches its reader, and thanks reach its writer, two hours later. Sooner, either would say where
  somebody is now.
- **Somebody you blocked in a third person's plan:** `together()` lists such plans in `plans_with_blocked`, to the one who
  blocked and nobody else, so that they can decide to stay away.

**A note never says where someone is.** The phone opens it when the journal holds a visit with a photo at that place, made
after the note was left. The server hands over the words and stores that it was opened, for the reader's other phone only.
The writer is *not* told: that would say "Asha is there now", and would give away an "Only me" visit. If the reader wants to,
they send thanks, and only then does the writer see "Asha read your note".

**Taking part in a plan is not a visit.** Nothing lands in anyone's journal without a photo or a payment.

**Suspending someone.** `private.suspend(user, reason)` and `private.unsuspend(user)`, run by the owner in the SQL editor:
nobody sees a suspended person or anything of theirs, and they can't write, only read their own, sign out and delete.

## On the phone only

No server, no upload, and all of it works in the sample.

- **Friends on the map.** Places where friends have been show as a small round picture of theirs, on by default once there is a
  friend, switched in the city menu. The user's own pins win where both exist.
- **Same table.** Two or more visits (the user's own and friends') at one place, begun within three hours of each other, are one
  table: the feed and the visit's page show the photos together. Worked out from what was already shared.
- **In common.** A friend's page says which places both go back to and which are new to the user. Words, never a match score.
- **Both want to go.** When a friend said "want to go" on a visit the user can see and the user wants the same place, Friends says
  so, and one tap starts a plan.
- **Mute.** A friend stays a friend, and their visits leave the feed, the round, the map and the notices. They aren't told. Nothing
  they do is told to the user either, but for a plan the user is on: that it has another time or place, or was called off
  (`SocialActivity.isTold`).
- **When friends are quiet.** After three days without anything new, each day has one thing from earlier: a table the user shared, or
  a friend's place they haven't been to. The same all day, never the same two days running, nobody muted or hidden (`QuietDay`).
- **Neighbourhoods.** Indiranagar, 4 of 14: the areas of a city, filled by real visits.
- **The year.** The monthly recap for a whole year, with a poster.
- **A visit or place to share.** A picture for WhatsApp or a story, made on the phone after a look, without any amount.
- **Widget.** A friend's latest visit that is already two hours old, today's pick, or the cat.

## Wire

`together()` answers `{plans, notes, replies, favourites, server_time}`, whole lists each time.

- plan: `id, owner_id, starts_at, status (open|settled|cancelled), settled_option_id, updated_at, options[{id, place, place_label, lat, lng}],
  people[{profile, answer (null|in|out), votes[option_id], asked_at, answered_at}], lines[{id, author_id, text, at}]` (the newest hundred, oldest first). `place` is a `SharedPlace` as `changes_since` sends it, with `place_label`, `lat`, `lng` for an
  Apple place when the maker had them.
- note: `id, author, reader (profiles), place, place_label, lat, lng, text (null for the reader while sealed), created_at, opened_at (reader only),
  thanked_at`
- reply: `id, visit_id, guest_id (the one of the two who isn't the visit's author), sender_id, text, created_at`
- favourites: `user_id, position (0 to 3), place, place_label, lat, lng`

Up: `save_plan` (with `p_again`, those asked again), `answer_plan(plan, answer, votes)`, `settle_plan(plan, option)`, `cancel_plan`, `leave_plan`,
`say_in_plan(plan, id, text)`, `remove_plan_line`, `leave_note`, `open_note`,
`thank_note`, `remove_note`, `send_reply`, `remove_reply`, `set_favourites`. Identifiers are made on the phone, so sending twice is
sending once.

## Second round, all on the phone

From a feature-by-feature look at Locket, Retro, Beli, Letterboxd, Airbuds, Partiful and nine others, and a creative pass on what
only an app that knows real visits can do. Nothing here is uploaded. All of it is built.

| | What | Where |
| --- | --- | --- |
| With someone | "With Amma". Who was there, written by the user, for people who will never have Daijin. Each of them gets a page | Look, visit page, Profile |
| First and latest | Two photos of one place side by side, the first and the newest, with their dates | Place |
| Back again | "Back after 8 months" when returning after a long time. Never a word about being away | Look, stamp |
| Dish trail | Every filter coffee: its photos, visits and places, found by what was written | Journal search |
| Season stamps | Monsoon, Margazhi, Pongal, mango season. Given quietly, by date and city, never announced as missable | Stamps |
| Closed, remembered | A place that shut stays on the map as a hollow dot with its years | Place |
| The cat picks | One tap picks from "Want to go", and the map flies there | Map, Want to go |
| Guide | Three to six places the user has been to, in any town, as one picture for WhatsApp, and "Want to go" as plain text | Profile, Want to go |
| Sunday sheet | The week's photos on one sheet. A week without any says nothing | Journal |
| Find it | A dish or place in Spotlight, and Siri. No amounts in the index | System |
| Photos with weight | A photo swings a little when dragged, and settles | Photo viewer |
| Paws walk in | New paws cross the page under the photo once | Visit page |
| Cat icons | The app's icon as the cat awake, asleep or peeking | Settings |

A plan starts as one friend, one place and "this weekend". Votes and more people are there for whoever wants them. It opens in
Apple's calendar sheet, which needs no permission.

Refused: a pet that must be fed, posting to see friends, match scores, AI-changed photos, photos that disappear.
