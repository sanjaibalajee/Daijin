# Daijin places server

Supabase in Mumbai: Postgres with row rules and PostGIS, Sign in with Apple, one private photo bucket, five
functions. No Realtime. The phone is local-first and pulls with `changes_since`.

**What never reaches this server:** an amount, an account, a card number, a bank's merchant text, an email body, a live
location. No table has a column for them, and a test fails if one appears.

Nothing here has run against a real Supabase project yet. What was proven locally, and what was not, is at the end.

## Layout

| Path | What |
| --- | --- |
| `migrations/` | Seventeen SQL files, applied in order by `supabase db push`. The seventh is the privacy review, layered on the six before it. The eighth remembers that friends could once read a visit, so taking it back a second time reaches them too. The ninth adds "want to go" beside the paw, honest answers about handles, and lets a request you cancelled be asked again. The tenth is Together: plans, notes left at a place, private replies, favourites, and suspending someone. The eleventh changes no answer: reading starts from the caller's friends, so it doesn't slow down as more people join. The twelfth is close friends and the line about oneself. The thirteenth is notifications: what each person wants to hear, and an outbox that `push` empties. The fourteenth lets people stay out of the search and has the longer word list. The fifteenth is the review of safety: two hours for notes and thanks, reports that can't be escaped, held handles of deleted accounts, and limits that were missing. The sixteenth is for the first test: a phone that is behind can't share a visit with more people, old visits don't wait, plans can be moved and talked about, reported pictures stay, the version of the agreement, and a copy of one's own data. The seventeenth keeps blocks and suspensions when an account is deleted, and can be left out |
| `setup-check.sh` | Says what of the checklist below is still missing on the server |
| `load_seed_places.sh` | Loads the starter places the app ships (`Daijin/Resources/Places/places-*.json`) as the owner |
| `functions/` | `delete-account`, `apple-token`, `report-notify`, `push`, `sweep`; `.env.example` lists the secret names |
| `config.toml` | CLI settings: no Realtime, Apple provider, the bucket, which functions check a user's JWT |
| `seed.sql` | Four made-up people for local trials |
| `tests/*_test.sql` | The access rules, close friends, notifications, the safety review, the first test and blocks that stay, tried as each kind of user |
| `tests/functions/` | The functions' logic with Apple and mail faked |
| `tests/local/` | Test only: a stand-in for Supabase (`shim.sql`) and the runner (`run.sh`) |

## First test on real iPhones

Two iPhones, each signed in to its own Apple Account, are enough for all of Friends. Needed: a paid Apple Developer Program
membership and steps 1 to 10, 13, 14 and 15 below, in this order: **1 to 10, 13, 14, `setup-check.sh`, 15**. Only
housekeeping (11) and report mail (12) are for the launch, and `setup-check.sh` may still miss those. Steps 8 and 13 can't wait: a build that can sign in with Apple also
asks for notices from the server, and without them running nobody is told of anything, and nothing says so.

**Before the new build goes on an iPhone that has Daijin with real data, make a backup there**: Settings > Backup, with payments, saved
outside the iPhone. Then look which team signed the build that is on it (`DEVELOPMENT_TEAM` when it was built). iOS only updates an app in place
from the same team. If the paid team is another one, iOS refuses the update; **don't delete the old app before the backup
file is somewhere safe and opens**, because everything goes with it. An iPhone backup is no substitute: once Gmail was read,
payments are left out of it. After a restore each source of payments is switched on again, and Gmail connected again.

Then, on the phones: sign in on both; add each other; share a visit from one; paw, reply, plan and note from the
other; turn on notices on both, and look for one between 8:00 and 22:00, as the night is quiet; block and unblock; delete one account,
and see in the dashboard that the user and the folder in `moments` are gone. After unblocking, whoever sent the first request can't
ask again for a week: let the other one ask. **A shared visit reaches a friend two hours after it was sent, and so does
a note, and thanks for it.** That is the rule, not a fault, so share one and leave one early, and test plans and
favourites while waiting. A visit from more than a day ago is there at once.

## Before anybody you don't know joins

Steps 11 and 12 are part of the launch, not something for later: without them nothing that was deleted is ever
removed and no report reaches you. The privacy page promises the first and the community rules
the second. Fill in the pages in `web/` and publish them, and read "Blocks and suspensions that stay" below. Then

```sh
SUPABASE_DB_URL='postgresql://postgres.<ref>:...' bash supabase/setup-check.sh
```

says what is still missing. It reads the database only and prints no secret. What it can't see it lists at the end.

## Owner checklist

Every command here runs from the folder `backend/`:

```sh
cd backend
```

**`config.toml` isn't the hosted project's.** `supabase db push` brings the migrations, not these settings. Of `config.toml` the
lines about functions are read when functions are deployed. The rest is set by hand in the dashboard, in the steps
named: sign-in (3) and the exposed schemas (14). The bucket comes with a migration. The project's own defaults are not what
Daijin needs: email sign-up is on.

1. **Project.** Create it at supabase.com in **South Asia (Mumbai), `ap-south-1`**. The region cannot be changed later.
2. **Apple Developer.** On the App ID `com.sanjaibalajee.daijin` turn on Sign in with Apple and Push Notifications. Under Keys, make a key
   with Sign in with Apple and one for notices (step 13), and download each `.p8` once. Note the Key IDs and the Team ID.
   Xcode adds the App Group for the widget by itself when it signs.
3. **Apple provider.** Authentication > Sign In / Providers > Apple: enable, and put `com.sanjaibalajee.daijin` in
   *Client IDs*. Leave the secret key and the OAuth fields empty: the app sends Apple's ID token itself.
   In the same list switch **Email** off, and leave phone and anonymous sign-ins off. Otherwise anybody can make accounts by
   the dozen with addresses that don't exist, and a block or suspension means nothing.
   Turn on **Allow users without an email** (`email_optional = true` in `config.toml`). Daijin asks Apple for no name
   and no email, so the token has no address in it, and without this switch every sign-in is refused with
   `provider_email_needs_verification`. Nothing in Supabase drops an address from a token that has one, so the app
   refuses such a token itself: someone who once shared their email with this App ID (an earlier build, a test) must
   first remove Daijin under Settings > Apple Account > Sign in with Apple on their iPhone.
4. **Signing keys.** Project Settings > JWT signing keys must show an asymmetric key in use. If it shows only the
   legacy JWT secret, click *Migrate JWT secret*, then *Rotate keys*. The functions refuse sessions signed with the
   old shared secret.
5. **PostGIS.** Database > Extensions > enable `postgis` **in the `extensions` schema**. (The first migration also does
   this if it is missing.)
6. **Schema.** With the [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started):
   ```sh
   supabase login
   supabase link --project-ref <the project's ref>
   supabase db push
   ```
   Then check Storage shows a **private** bucket `moments`, 1 MB, `image/jpeg`.
7. **Starter places.** A phone can point at a starter place by its id and can never make or rename one, so the
   catalogue has to be on the server before the first visit is shared. With the connection string of the
   **Session pooler** (Dashboard > Connect, port 5432, user `postgres.<ref>`; the direct one needs IPv6, which many networks
   don't have). It signs in as the database owner, so keep it out of the repository and out of any log:
   ```sh
   SUPABASE_DB_URL='postgresql://postgres.<ref>:...' bash supabase/load_seed_places.sh
   ```
   It prints how many rows each file added. Run it again whenever a `places-*.json` file changes; a second run
   changes nothing. Until it has run, every visit at a starter place is refused with `place_not_found`.
8. **Extensions and the key for scheduled calls.** In the SQL editor:
   ```sql
   create extension if not exists pg_cron with schema pg_catalog;
   create extension if not exists pg_net with schema extensions;
   ```
   (Or Database > Extensions.) The jobs below call functions, and prove who they are with the project's secret key. Put it
   in Vault once, from Settings > API Keys (`sb_secret_...`), under Integrations > Vault with the name `daijin_secret_key`. In SQL
   it is `select vault.create_secret('<the secret key>', 'daijin_secret_key');`; don't save that query. The key opens
   everything: it goes nowhere else, and never into the repository. When you replace it in the project, replace it here too.
9. **Secrets of the functions.** Copy `supabase/functions/.env.example` to `supabase/functions/.env` (git-ignored), fill it in, then:
   ```sh
   supabase secrets set --env-file supabase/functions/.env
   ```
   For a first test `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`, `APNS_KEY_ID` and `APNS_PRIVATE_KEY` are enough. The mail goes through [Resend](https://resend.com): an API key, and a sender
   on a domain verified there. Notifications have a key of their own (step 13).
10. **Functions.**
    ```sh
    supabase functions deploy
    ```
11. **Daily housekeeping.** Once in the SQL editor, with your project's ref for `<ref>`:
    ```sql
    select cron.schedule('daijin-purge', '15 21 * * *', $$select public.purge_expired()$$);
    select cron.schedule('daijin-sweep', '45 21 * * *', $$
      select net.http_post(
        url := 'https://<ref>.supabase.co/functions/v1/sweep',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'daijin_secret_key'))
      )
    $$);
    ```
    The first (02:45 in India) removes the blank rows of visits deleted more than 30 days ago (only their number, revision and date stay, as long as the account), plans a day after their time, closed
    reports about what is gone, notes, replies and lines on plans taken back more than 30 days ago, handles of deleted accounts after 90,
    blocks kept for a year, yesterday's counters, and places nothing points at. The privacy page promises those times. The second
    (03:15) removes files in the bucket that no visit, profile or open report has named for two days: an upload whose visit
    never came, or a reported picture once the report is closed. `select * from cron.job_run_details order by start_time desc limit 5;` shows
    whether they ran, and `select status_code, content from net._http_response order by created desc limit 5;` what a function answered.
12. **Report mail.** Database > Webhooks > create: table `reports`, event *Insert*, type *Supabase Edge Functions*,
    function `report-notify`, method POST, and under HTTP headers *Add secret key*.
    Then one mail a day about open reports that were never mailed:
    ```sql
    select cron.schedule('daijin-reports', '0 4 * * *', $$
      select net.http_post(
        url := 'https://<ref>.supabase.co/functions/v1/report-notify',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'daijin_secret_key')),
        body := '{"type": "DAILY"}'::jsonb
      )
    $$);
    ```
    Report something from a second phone and wait for the mail.
13. **Notifications.** Needs an APNs key (Apple Developer > Keys > a key with "Apple Push Notifications service"). If Apple asks
    for its environment, take *Sandbox & Production*. Where only one can be chosen: *Sandbox* for a build run from Xcode, *Production* for
    TestFlight and the App Store, and the same kind of build on every phone. With the wrong one Apple refuses each notice, and only the
    log of `push` says so. It goes in as
    `APNS_KEY_ID` and `APNS_PRIVATE_KEY` beside `APPLE_TEAM_ID` in step 9, and `pg_cron` calling `push` once a minute:
    ```sql
    select cron.schedule('daijin-push', '* * * * *', $$
      select net.http_post(
        url := 'https://<ref>.supabase.co/functions/v1/push',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'apikey', (select decrypted_secret from vault.decrypted_secrets where name = 'daijin_secret_key'))
      )
    $$);
    ```
    And a build signed with `aps-environment`. Do all of it or none: a phone whose token the server has leaves the
    telling to the server, so a token without a running `push` means that friends are never told of. A build that isn't
    signed for it gets no token, and goes on looking for itself now and then.
14. **Data API.** Settings > Data API > exposed schemas: `public` only. Never add `private`.
15. **The app.** Copy `Daijin/Config/Supabase.local.example.xcconfig` (from the repository's root) to `Supabase.local.xcconfig` beside it
    (git-ignored by `*.local.xcconfig`) and fill it in:
    ```
    SUPABASE_HOST = <ref>.supabase.co
    SUPABASE_PUBLISHABLE_KEY = <the publishable key from Settings > API Keys>
    DAIJIN_ENTITLEMENTS = Config/Daijin.entitlements
    DAIJIN_WIDGET_ENTITLEMENTS = Config/DaijinWidget.entitlements
    ```
    The host only, without `https://`: in an xcconfig `//` starts a comment. Never put a secret key in the app; a
    build that is given one treats the server as not set up. The third line signs the app for Sign in with
    Apple and notices, and the fourth lets the widget see the journal: without it the widget shows only the cat. Both need a paid
    Apple Developer Program team and step 2; leave them out on a free team, where
    the app still installs and everything but signing in and the widget works. Then run the scheme on the iPhone, after the backup above.

### Blocks and suspensions that stay

Someone suspended or blocked could delete the account, sign in with the same Apple Account a minute later, and be a new
person to the server. `20261229100000_stay_blocked.sql` stops that. It is built, and yours to leave out.

- *What is kept.* One mark: the SHA-256 of the identifier Apple gives this person for your apps
  (`auth.identities.provider_id`). For somebody suspended with the reason and the date, until you lift the suspension. For
  somebody blocked with who blocked and the date, until that person deletes their own account or a year has passed. No name, handle,
  picture or words, and nothing of anybody who was neither suspended nor blocked.
- *What happens.* When the same person makes a profile again, the suspension and the blocks are there again, and the mark
  goes. Whoever blocked them sees them among the blocked, under the new name, and can unblock them there. The day's limits
  they had used and who may not be asked again yet are still forgotten, and so are reports about them.
- *Lifting a kept suspension.* While the person is away there is no user to name:
  `select reason, kept_at, mark from private.kept_suspensions;`, then `delete from private.kept_suspensions where mark = '...';`. Once they are
  back, `private.unsuspend` works as always.
- *What to weigh.* It is personal data kept after somebody asked for deletion, because it recognises them. `web/privacy` and
  `web/delete-account` say that it is kept, why and for how long. They must be public, with that in them, before the first
  stranger joins, and it is worth asking somebody who knows the law in India. That Apple gives the same identifier again after an
  account was deleted and signed in anew has not been tried here: try it with a second iPhone.

**To leave it out**, delete that file before step 6; nothing else needs it, and its test skips itself. If it is applied already, run
this in the SQL editor and delete the file:

```sql
drop trigger keep_marks on auth.users;
drop trigger keep_marks on public.profiles;
drop trigger restore_marks on public.profiles;
create or replace function private.export_more() returns jsonb language sql stable security definer set search_path = '' as $$ select '{}'::jsonb $$;
create or replace function private.purge_more() returns void language sql security definer set search_path = '' as $$ select $$;
drop table private.kept_blocks, private.kept_suspensions;
drop function private.keep_marks(), private.restore_marks(), private.apple_mark(uuid);
```

Then `supabase migration repair --status reverted 20261229100000`, or the next `db push` stops at a migration it no longer finds.

Either way take what stands between `<!-- stay_blocked -->` and `<!-- /stay_blocked -->` out of `web/privacy/index.html` and
`web/delete-account/index.html`.

### The link in an invitation

Without a page of your own an invitation carries a code only Daijin reads (`daijin://add/<handle>`). With one it
carries `https://<host>/add/<handle>`, which opens Daijin where it is installed and says how to get it where it isn't.
What it takes, none of it needed for the rest:

1. Fill in what stands in brackets in `web/` (`grep -rn '\[[A-Z]' ../web` lists it) and put the folder on a host with
   https, as the root of that host. Every path under `/add/` must answer with `add/index.html`; `web/_redirects`
   says so to the hosts that read such a file.
2. In `web/.well-known/apple-app-site-association` write the Team ID and `com.sanjaibalajee.daijin`. It must be served
   as `application/json`, without a redirect.
3. On the App ID turn on **Associated Domains** (a paid membership), and add this to `Daijin/Config/Daijin.entitlements`.
   It is left out now because a build signed without the capability would not install:
   ```xml
   <key>com.apple.developer.associated-domains</key>
   <array>
       <string>applinks:$(DAIJIN_INVITE_HOST)</string>
   </array>
   ```
4. In `Supabase.local.xcconfig`: `DAIJIN_INVITE_HOST = <host>`, without `https://`. Without step 3 the link still works:
   the page has a button that opens Daijin.

Moderating: a report arrives by mail, at most five a day for each person who reports. The ones after that, and any whose
mail failed, are listed in one mail a day until you close them. `reports.evidence` holds what was reported as it was then,
so it can still be judged when its writer has taken it back or blocked the reporter; for a person it holds what they last
wrote to the one who reports. A picture it names stays in the bucket while the report is open, also when its owner deletes it. Close a report by setting its `status` to `reviewed` or `dismissed`: an open one is never
cleaned up. Three different people hide a visit by themselves. To put it back, in the SQL editor set `visits.hidden_at` to
null and the reports' `status` to `dismissed`.

To stop a person, in the SQL editor: `select private.suspend('<user id>', 'why');`. Nobody sees them or anything of
theirs, and they see nobody; they can still read their own and delete the account. Nothing is removed, and
`select private.unsuspend('<user id>');` undoes it.

The word list is `private.banned_words`; words inside other words, and words by themselves (`whole`); yours to extend. Text is compared after capitals
are lowered, digits and signs that stand in for letters are put back (0 o, 1 i or l, 3 e, 4 a, 5 s, 7 t, 8 b, @ a,
$ s, ! i) and everything that is not a to z is dropped, so words in the list are letters only. Four kinds:

| Kind | Refused where |
| --- | --- |
| `reserved` | Anywhere in a handle or a display name (`daijin`, `admin`, `support`, `staff`, `official` ...) |
| `exact` | A handle that is exactly this. For short words that sit inside ordinary names (`help`, `mod`, `team`) |
| `blocked` | Anywhere in a handle, a display name, a note, or a name someone typed for a place |
| `allowed` | Nowhere: an ordinary word that holds a reserved one (`padmini` holds `admin`), set aside first. Add one when someone is wrongly refused |

The limits are rows of `private.limits`, changed with an `update` and in force at once:

| Name | Value | What |
| --- | --- | --- |
| `reports_per_day` | 20 | Calls of `report()` per person per UTC day |
| `friend_requests_per_day` | 30 | New requests per person per day |
| `friend_request_wait_days` | 7 | Before the same person can be asked again after a request was declined or taken back |
| `place_upserts_per_day` | 500 | Calls of `upsert_place()` for an Apple or manual place; every visit sent makes one |
| `profile_searches_per_day` | 100 | Calls of `find_profiles()` and `invited_profile()` |
| `plans_per_day` | 20 | New plans per person per day |
| `notes_per_day` | 20 | Notes left for friends per person per day |
| `replies_per_day` | 200 | Private replies per person per day |
| `plan_notices_per_day` | 60 | What tells others of a plan once more: friends asked, also again, another time, another place, another answer |
| `plan_lines_per_day` | 200 | Lines said in plans |
| `visits_per_day` | 3000 | New visits per person per day. High, because a whole journal is sent on the first day |
| `reactions_per_day` | 500 | Paws and wants given, also again after taking one back |
| `blocks_per_day` | 200 | New blocks |
| `saves_per_day` | 1000 | Places newly saved |
| `handle_checks_per_day` | 500 | Calls of `handle_status()` |
| `handle_change_wait_days` | 30 | Before a handle can be changed again |
| `handle_hold_days` | 90 | How long nobody can take a handle that was changed or whose account was deleted |
| `removed_line_days` | 30 | How long a note, a reply or a line on a plan that was taken back can still be reported |
| `stored_objects` | 4000 | Files one person may hold in the bucket |
| `tombstone_days` | 30 | How long a deleted visit stays as a blank row, and friends' phones are told of it |

Past a daily limit the answer is `too_many_today` (`54000`), which the phone treats as a refusal and tries again later.

## The rules

`can_see(owner)`: the owner is me, or we have an accepted friendship and neither of us blocked the other.

Notes left at a place reach their reader two hours after they were left, and thanks reach the writer after two hours.
Both would otherwise say where somebody is now.

| Table | Read | Write |
| --- | --- | --- |
| `profiles` | The owner, the whole row. Nobody else reads the table: `changes_since` hands out the id, handle, display name, avatar path and line of people you are connected to (a friend, or a request either way), and `find_profiles` the first four for a handle prefix, with the line only for the whole handle | The owner |
| `friendships` | The two people | Only `request_friend()` makes one; only the other accepts; either deletes |
| `places` | Eight columns, never `created_by` or `created_at`. Seed rows: everyone signed in. Apple rows: only with a visit there you may read. Manual: the maker, and whoever can read a visit there | Only `upsert_place()`, and for seed rows only `load_seed_places()` as the owner |
| `visits` | The owner always. Others when `can_see`, not hidden, not deleted, and `visible_at` has passed | The owner, and only while their profile exists. Deleting sets `deleted_at`, and the server blanks the row |
| `reactions` | Whoever can read the visit | Your own paw, on a visit you can read |
| `saved_places`, `push_tokens` | The owner | The owner |
| `blocks` | The blocker | The blocker. A trigger ends the friendship |
| `reports` | Nobody from the app | Only `report()` |
| `apple_tokens` | Service role | Service role |
| `moments` bucket | Your folder; a profile picture, unless one of you blocked the other; a visit's file once a readable visit points at it and the file itself is two hours old, or came with a visit that didn't have to wait | Upload in your own folder while your profile exists and you hold fewer than `stored_objects` files; remove in your own folder, except what an open report about you names; never replace |

Someone who is not signed in can read nothing and call nothing.

What the privacy review changed, and why each rule is there:

- **A shared place says nothing about who has been there.** A seed row comes from the owner's load and has no maker.
  An Apple row is a provider id and, if it is a city the catalogue has, a city: no name, no coordinate, no maker, and
  not readable until a friend's visit there is. `upsert_place` counts every Apple call, found or made, so the limit
  cannot be used to ask whether somebody has been somewhere. A name, a coordinate or a kind sent with a seed or Apple
  id is refused (`provider_place_takes_only_its_id`), so nobody renames or moves a place for everyone else.
- **Two hours, by the server's clock.** `visible_at = greatest(visited_at, when the row was first inserted, when its
  photo paths last changed) + 2 hours`, set in a trigger. The two hours hide where somebody is now, so a visit that was
  already more than 24 hours old when the server first had it is there at once. Everything younger waits, and so does a new
  picture on an old visit, one that comes back after a delete, a file put back under an old name, and a visit whose date is
  only later said to be older.
- **A deleted visit is blanked at once**: place, note, both paths, coordinate, label and its paws go, and `visited_at`
  becomes the time of deletion. What is left is whose it was and that it is gone. After 30 days
  `purge_expired()` removes the row and keeps its id, owner, revision and the time in `private.gone_visits` until the account is deleted. Without
  that, a phone that was away or restored from a backup could send the visit again and friends would see it.
- **A deleted account leaves its handle, and for somebody blocked or suspended a mark** ("Blocks and suspensions that stay"). Handles go to `private.retired_handles`, with a date and
  nothing that says whose they were, so for 90 days nobody can take one and be found by an old invitation, not even the
  person who had it. `delete-account` removes the profile first (so no upload can follow), then the
  files, then the user. Rows go by cascade, reports about the person and their visits are deleted, reports they made
  stay as a count with no reporter, no reason and no evidence, and a manual place of theirs stays only while someone else's visit
  is at it, owned by no one.

## For the app

- **Ids and paths are lowercase.** Swift's `UUID().uuidString` is uppercase; lowercase it. Photo
  `{user_id}/{visit_id}-{random}.jpg`, thumbnail `...-{random}-t.jpg`, profile picture `{user_id}/avatar-{random}.jpg`,
  where random is 6 to 32 letters and digits. JPEG, at most 1 MB each.
- **A profile comes first.** Insert `profiles` (handle, display name, `adult_confirmed_at`, `consent_at`) before
  anything else; visits, friends and places need it.
- **Visit columns the phone sends:** `id, user_id, place_id, visited_at, note, photo_path, thumb_path, lat, lng,
  place_label, deleted_at`. Upserts work. There is no row delete: set `deleted_at`, then remove the two files. The
  server sets `visible_at`, `updated_at`, `hidden_at` and its own `created_at` and `photo_changed_at`.
- **Functions** (POST `/rest/v1/rpc/<name>`): `upsert_place(p_provider, p_provider_place_id, p_name, p_lat, p_lng,
  p_city, p_category)` returns the place id; `find_profiles(handle_prefix)`, which leaves out
  whoever switched `profiles.findable` off unless the two are connected, needs a profile and three letters, and says
  what somebody wrote about themselves only for their whole handle or to who knows them; `invited_profile(p_handle)`, one exact handle
  from an invitation, found either way; `request_friend(target)` returns
  `pending` or `accepted`; `accept_friend(other)`; `remove_friend(other)`; `block_user(target)`;
  `unblock_user(target)`; `blocked_profiles()`; `report(target_type, target_id, reason)`;
  `changes_since(p_cursor, p_limit)`; and for Together `save_plan`, `answer_plan`, `settle_plan`, `cancel_plan`,
  `leave_plan`, `say_in_plan`, `remove_plan_line`, `leave_note`, `open_note`, `thank_note`, `remove_note`, `send_reply`, `remove_reply`, `set_favourites`
  and `together()`. Their arguments and rules are in `research/places/together.md`.
- **`save_visit(p_visit, p_audience, p_revision, p_again)`** answers with the visit's `revision`, which goes up whenever its
  audience changes or it is deleted or comes back. `changes_since` gives it with the caller's own visits and their tombstones, never
  with a friend's. Bringing back a deleted visit, or opening one for close friends to all, takes the newest revision, or
  `p_again: true` when the user just chose that on this phone. Otherwise the answer is `visit_changed` (`P0001`) and nothing was changed: pull,
  take the newer choice over, and don't send it again by itself. It isn't `40001`, because PostgREST repeats a call that
  fails with that [without end](https://supabase.com/docs/guides/troubleshooting/high-cpu-and-infinite-transaction-retries-when-using-custom-error-codes-in-rpc-functions-77326b).
- **Plans.** `save_plan(p_plan, p_starts_at, p_options, p_people, p_again)`: another time, a place that wasn't in it, or any change to a
  settled plan opens it and asks everybody but the maker again. Leaving a place out of an open plan doesn't. Who left stays away, unless the
  maker names them in `p_again`; that works on a settled plan too, which stays settled, and so does adding a friend who was never asked, or leaving somebody out of `p_people`, who is taken off and not told. `say_in_plan(p_plan, p_id, p_text)` adds a line of up to 200
  characters until a day after the plan's time. It is told to the others until six hours after that time, and not in a plan called off.
  `together()` has the newest hundred as `lines` of each plan, oldest first. The notice is about `plan.line.<plan>`.
- **`agree(p_version)`** writes down the version of what is shared that somebody said yes to, never a lower one.
  `profiles.consent_version` is 1 for a new profile, so once the app holds a higher one it calls this right after making the profile.
- **`export_me()`** is everything the server holds about the caller, under plain names, and in `left_out` what it holds and doesn't
  give, and why. Of others only what the caller can see now.
- **`changes_since`** answers `{visits, tombstones, places, profiles, friendships, next_cursor, has_more,
  server_time}`. Pass null first, then each answer's `next_cursor`, until `has_more` is false. `friendships` and
  `profiles` are whole lists each time: when a friend is no longer in the list, drop what the phone holds of theirs.
  Changes from the last two seconds arrive on the next call.
- **`together()`** answers `{plans, plans_with_blocked, notes, replies, favourites, server_time}`, whole each time.
  `plans_with_blocked` are identifiers of plans somebody is in whom the caller blocked. The blocked person gets nothing.
  A note comes to its reader, and `thanked_at` to its writer, after two hours.
- **`report`** takes a profile also after a block, and a note, a reply or a line on a plan (`plan_line`) also after it was taken back. For a profile that
  isn't there it answers as if it were, so it can't be used to learn who blocked whom.
- **A visit from a clock that runs ahead**, by up to a day, is stored as now. `visited_at_in_future` is for more than that.
- **`upsert_place` for an own place found again** takes the kind, spot and city it is sent with, and brings the caller's
  visits there to friends again.
- **`remove_friend`** forgets that the caller had asked, so a friend removed by mistake can be asked again at once. The
  other person still waits a week.
- **Errors** carry a fixed word as the message: `not_signed_in`, `profile_required`, `profile_not_found`,
  `request_not_found`, `target_not_found`, `handle_not_allowed`, `display_name_not_allowed`, `note_not_allowed`,
  `name_not_allowed`, `visited_at_in_future`, `reason_required`, `cannot_report_self`, `cannot_friend_self`,
  `place_not_found`, `provider_place_takes_only_its_id`, `too_many_today`, `asked_recently`, `visit_changed`,
  `plan_not_found`, `plan_closed`, `text_length`, `version_not_valid`.
- **Places.** For a starter place call `upsert_place` with the provider `seed` and its id, everything else null. For
  an Apple place send the provider `apple`, Apple's place identifier and the city, everything else null: Apple's
  name, address, coordinate and category are never uploaded. With the *visit* send what is the user's own: `lat` and
  `lng` of where their photo was taken, and `place_label` if they typed a name. The server keeps those three only on
  a visit at an Apple place. A friend's phone looks the name up from the identifier. Only a place the user added
  goes with a name, a coordinate, a city and a kind.
- **Nobody's profile is read from the table.** Friends and requests come with `changes_since`; anyone else is found
  with `find_profiles`. Someone who gave a paw to a friend's visit and is not connected to you is an id in that
  visit's `reactions` and nothing more.
- **Friends are told of a deleted visit for 30 days, its owner always.** `changes_since` from null has a tombstone with its revision for
  every visit the caller ever deleted, and `save_visit` answers `visit_changed` for one as on the first day. A phone that has not read to the end for longer than that
  must call `changes_since` from null and drop whatever the answer does not hold (`SocialSync` does after 25 days).
- **Who sees a visit** is `audience` on it, `friends` or `close`, sent with `save_visit`. Someone
  taken off the list, or a visit narrowed to it, reaches the others as a tombstone. Nobody can read who is on a list
  but its owner, and nothing tells a friend that a visit was for close friends only.
- **Notifications.** The phone upserts its row of `notice_choices`: the kinds that are off, friends whose visits are
  told anyway (`bells`), muted friends (`silent`, of whom only a plan one is on that moves or is called off is told), the quiet hours and the time zone. It sends that before its first
  token. What is sent through Apple holds a name, a kind and an identifier: never what somebody wrote, and never where.
- **Edge Functions:** `apple-token` with `{"authorization_code": "..."}` once after sign-in; `delete-account` with
  `{"confirm": "delete"}`. Both need the user's session, and both ask Apple a second time after a fault on the way or on
  Apple's side. `delete-account` answers `{"deleted": true, "apple": "revoked", "files": 3}`. With any other word than `revoked`
  (`failed`, `no_token`, `not_configured`) Apple wasn't told, and the user can remove Daijin under Settings > Apple Account > Sign in with Apple.
- **How the phone does it** (`Daijin/App/Social/SupabaseSocial.swift`; every key it sends and reads is in
  `DaijinCore/Social/SupabaseRows.swift`, and a test holds them against these migrations). Sign-in is
  `POST /auth/v1/token?grant_type=id_token` with Apple's token and the unhashed nonce. The publishable key goes in
  the `apikey` header only; the user's token is the bearer. A visit is `upsert_place` and then `save_visit`. A tombstone is a `PATCH` of `deleted_at` filtered by `id` and `user_id`, so one
  for a visit the server never had changes no row. A paw is an insert into `reactions` with
  `Prefer: resolution=ignore-duplicates` on `visit_id,user_id,kind`; the rule's `42501` is read as "that visit is not
  there". Taking it back is a `DELETE` by the same three. Photos go up with `x-upsert: false` and
  `image/jpeg`, and come down through a signed link that lasts a minute. Nothing is retried by the client library
  and it never refreshes on a timer; the app's outbox decides when to try again.

Known limits: a visit given another picture, or brought back after a delete, stops being readable by friends until
two hours have passed again; their phones are told to drop the old copy, and get the visit again afterwards. A note its
reader deletes is gone for its writer at once. Account deletion removes rows at once,
so friends learn of it from the friend list, not from tombstones. The word list knows English and
romanised Hindi, Tamil, Kannada, Telugu and Malayalam, read past accents, digits, repeated letters and look-alike
letters; words that are also names, towns or dishes were left out, so reports still matter. An Apple row's city is kept only if the starter catalogue has that city. Two
report webhooks arriving in the same instant can each send a mail; the limit is five a day otherwise. The daily
limits count by UTC day.

## Tests

```sh
bash supabase/tests/local/run.sh
node --experimental-strip-types --test supabase/tests/functions/*.test.mjs
```

The first needs only a local Postgres 15 or newer (no Docker, no Supabase). It starts a throwaway server on
`127.0.0.1:54329`, applies `tests/local/shim.sql` and every migration, applies `seed.sql` to a second database, tries `setup-check.sh` on it, runs
every `tests/*_test.sql` and removes the server. `tests/rules_test.sql` prints TAP by itself and rolls back, so it is
also meant to run under `supabase test db`; that has not been tried.

**Proven locally** (Postgres 17, 969 checks): every migration applies to an empty database; the seed applies and the
loader puts in all 478 starter places, and none the second time; every rule in the table above, in both directions for
blocks; a pending request gives nothing; only the person asked can accept; the two-hour wait by the server's clock,
for rows, places and files, including a visit claimed to be hours old, and none for one more than a day old, another picture and a file put back under the
same name; `created_by` and `created_at` of a place cannot be selected and an Apple row cannot be read without a
visit there; a seed or Apple place cannot be made, renamed or moved by a user; `profiles` cannot be listed; nothing
can be uploaded or written without a profile, and nothing is left of a deleted one; a deleted visit is blank, its row is
gone after 31 days, and an old phone still can't bring it back; each daily limit, the wait before asking again and the cap on files; the word list through
digits, signs, separators and capitals; three distinct reporters hide a visit; `changes_since` never
returns another person's hidden, deleted or not-yet-visible visit, and does not miss a visit that turns visible, or a
friendship accepted, after the cursor; no column or function argument is named after an amount, paise, rupees, a card
or an account. Each of fifteen deliberately broken rules made the suite fail, and so
did fifteen more of the safety review. The phone's own statements are in
there as written above: the same paw twice is one paw and no error, a stranger's is `42501`, and a tombstone for a
missing or somebody else's visit changes nothing.

**Not proven without a real project:**

- PostGIS itself. It is not installed on the build Mac, so the shim stands in with the built-in `point` type. The
  `geography` column, its GiST index and `st_dwithin` have not run on the real extension.
- Supabase's own `auth` and `storage` schemas, the Storage API (the 1 MB and JPEG limits are the bucket's, enforced
  there), signed-in requests through the Data API, and `supabase db push`, `config.toml` and `supabase test db`.
- The five `index.ts` files (Deno, `npm:@supabase/server@1`), Apple's token and revoke endpoints, Resend, the
  Database Webhook, `pg_cron`, `pg_net` and Vault. Their logic is tested with fakes; the wiring is not.
- That Storage leaves a file alone when the rule on deleting refuses its row, and that a trigger on `auth.users` runs when the
  Auth server deletes somebody. Reported pictures and kept blocks depend on it: try both in the first test.
- Sign in with Apple end to end, including that a token without an email is taken once *Allow users without an
  email* is on.
- The phone's adapter. `SupabaseSocial` compiles against supabase-swift 2.56.0 and its requests were read against
  the SQL, but it has never talked to a server: the status and error words it maps (Storage's `Duplicate` and
  `not_found`, the auth server's codes) are from the libraries' sources and documentation.
