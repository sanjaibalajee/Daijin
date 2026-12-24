# Daijin places server

Supabase in Mumbai: Postgres with row rules and PostGIS, Sign in with Apple, one private photo bucket, three
functions. No Realtime. The phone is local-first and pulls with `changes_since`.

**What never reaches this server:** an amount, an account, a card number, a bank's merchant text, an email body, a live
location. No table has a column for them, and a test fails if one appears.

Nothing here has run against a real Supabase project yet. What was proven locally, and what was not, is at the end.

## Layout

| Path | What |
| --- | --- |
| `migrations/` | Six SQL files, applied in order by `supabase db push` |
| `functions/` | `delete-account`, `apple-token`, `report-notify`; `.env.example` lists the secret names |
| `config.toml` | CLI settings: no Realtime, Apple provider, the bucket, which functions check a user's JWT |
| `seed.sql` | Four made-up people for local trials |
| `tests/rules_test.sql` | The access rules, tried as each kind of user |
| `tests/functions/` | The functions' logic with Apple and mail faked |
| `tests/local/` | Test only: a stand-in for Supabase (`shim.sql`) and the runner (`run.sh`) |

## Owner checklist

1. **Project.** Create it at supabase.com in **South Asia (Mumbai), `ap-south-1`**. The region cannot be changed later.
2. **Apple Developer.** On the App ID `com.sanjaibalajee.daijin` turn on Sign in with Apple. Under Keys, make a key
   with Sign in with Apple and download the `.p8` once. Note the Key ID and the Team ID.
3. **Apple provider.** Authentication > Sign In / Providers > Apple: enable, and put `com.sanjaibalajee.daijin` in
   *Client IDs*. Leave the secret key and the OAuth fields empty: the app sends Apple's ID token itself.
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
   cd backend
   supabase login
   supabase link --project-ref <the project's ref>
   supabase db push
   ```
   Then check Storage shows a **private** bucket `moments`, 1 MB, `image/jpeg`.
7. **Secrets.** Copy `functions/.env.example` to `functions/.env` (git-ignored), fill it in, then:
   ```sh
   supabase secrets set --env-file supabase/functions/.env
   ```
   The mail goes through [Resend](https://resend.com): an API key, and a sender on a domain verified there.
8. **Functions.**
   ```sh
   supabase functions deploy
   ```
9. **Report mail.** Database > Webhooks > create: table `reports`, event *Insert*, type *Supabase Edge Functions*,
   function `report-notify`, method POST, and under HTTP headers *Add secret key*.
10. **Data API.** Settings > Data API > exposed schemas: `public` only. Never add `private`.
11. **The app.** Copy `Daijin/Config/Supabase.local.example.xcconfig` to `Supabase.local.xcconfig` beside it
    (git-ignored by `*.local.xcconfig`) and fill it in:
    ```
    SUPABASE_HOST = <ref>.supabase.co
    SUPABASE_PUBLISHABLE_KEY = <the publishable key from Settings > API Keys>
    DAIJIN_ENTITLEMENTS = Config/Daijin.entitlements
    ```
    The host only, without `https://`: in an xcconfig `//` starts a comment. Never put a secret key in the app; a
    build that is given one treats the server as not set up. The third line signs the app with the Sign in with
    Apple entitlement. It needs a paid Apple Developer Program team and step 2; leave it out on a free team, where
    the app still installs and everything but signing in works.

Moderating: a report arrives by mail. Three different people hide a visit by themselves. To put it back, in the SQL
editor set `visits.hidden_at` to null and the reports' `status` to `dismissed`. The word list is
`private.banned_words`; it is short on purpose and yours to extend.

## The rules

`can_see(owner)`: the owner is me, or we have an accepted friendship and neither of us blocked the other.

| Table | Read | Write |
| --- | --- | --- |
| `profiles` | Any signed-in user, unless one blocked the other | The owner |
| `friendships` | The two people | Requester inserts pending; only the other accepts; either deletes |
| `places` | Seed and Apple rows: everyone signed in. Manual: the maker, and whoever can read a visit there | Only `upsert_place()` |
| `visits` | The owner always. Others when `can_see`, not hidden, not deleted, and `visible_at` has passed | The owner. Deleting sets `deleted_at` |
| `reactions` | Whoever can read the visit | Your own paw, on a visit you can read |
| `saved_places`, `push_tokens` | The owner | The owner |
| `blocks` | The blocker | The blocker. A trigger ends the friendship |
| `reports` | Nobody from the app | Only `report()` |
| `apple_tokens` | Service role | Service role |
| `moments` bucket | Your folder; a file a readable visit or profile points at | Upload and remove in your own folder; never replace |

Someone who is not signed in can read nothing and call nothing.

## For the app

- **Ids and paths are lowercase.** Swift's `UUID().uuidString` is uppercase; lowercase it. Photo
  `{user_id}/{visit_id}-{random}.jpg`, thumbnail `...-{random}-t.jpg`, profile picture `{user_id}/avatar-{random}.jpg`,
  where random is 6 to 32 letters and digits. JPEG, at most 1 MB each.
- **A profile comes first.** Insert `profiles` (handle, display name, `adult_confirmed_at`, `consent_at`) before
  anything else; visits, friends and places need it.
- **Visit columns the phone sends:** `id, user_id, place_id, visited_at, note, photo_path, thumb_path, deleted_at`.
  Upserts work. There is no row delete: set `deleted_at`, then remove the two files. The server sets `visible_at` (two hours after `visited_at`), `updated_at` and `hidden_at`.
- **Functions** (POST `/rest/v1/rpc/<name>`): `upsert_place(p_provider, p_provider_place_id, p_name, p_lat, p_lng,
  p_city, p_category)` returns the place id; `find_profiles(handle_prefix)`; `request_friend(target)` returns
  `pending` or `accepted`; `accept_friend(other)`; `remove_friend(other)`; `block_user(target)`;
  `unblock_user(target)`; `blocked_profiles()`; `report(target_type, target_id, reason)`;
  `changes_since(p_cursor, p_limit)`.
- **`changes_since`** answers `{visits, tombstones, places, profiles, friendships, next_cursor, has_more,
  server_time}`. Pass null first, then each answer's `next_cursor`, until `has_more` is false. `friendships` and
  `profiles` are whole lists each time: when a friend is no longer in the list, drop what the phone holds of theirs.
  Changes from the last two seconds arrive on the next call.
- **Errors** carry a fixed word as the message: `not_signed_in`, `profile_required`, `profile_not_found`,
  `request_not_found`, `target_not_found`, `handle_not_allowed`, `display_name_not_allowed`, `note_not_allowed`,
  `name_not_allowed`, `visited_at_in_future`, `reason_required`, `cannot_report_self`, `cannot_friend_self`.
- **For Apple places** send the place identifier, the user's own name for the place and the photo's coordinate. Never
  Apple's name, address or category.
- **Edge Functions:** `apple-token` with `{"authorization_code": "..."}` once after sign-in; `delete-account` with
  `{"confirm": "delete"}`. Both need the user's session.
- **How the phone does it** (`Daijin/App/Social/SupabaseSocial.swift`; every key it sends and reads is in
  `DaijinCore/Social/SupabaseRows.swift`, and a test holds them against these migrations). Sign-in is
  `POST /auth/v1/token?grant_type=id_token` with Apple's token and the unhashed nonce. The publishable key goes in
  the `apikey` header only; the user's token is the bearer. A visit is `upsert_place` and then an upsert of `visits`
  on `id` with `deleted_at: null`. A tombstone is a `PATCH` of `deleted_at` filtered by `id` and `user_id`, so one
  for a visit the server never had changes no row. A paw is an insert into `reactions` with
  `Prefer: resolution=ignore-duplicates` on `visit_id,user_id`; the rule's `42501` is read as "that visit is not
  there". Taking it back is a `DELETE` by the same two ids. Photos go up with `x-upsert: false` and
  `image/jpeg`, and come down through a signed link that lasts a minute. Nothing is retried by the client library
  and it never refreshes on a timer; the app's outbox decides when to try again.

Known limits: a visit whose time is moved to less than two hours ago stops being readable by friends until the two
hours pass again, and their phones keep the old copy until then. Deleted visits stay as tombstones; nothing purges
them yet. Account deletion removes rows at once, so friends learn of it from the friend list, not from tombstones.

## Tests

```sh
bash backend/supabase/tests/local/run.sh
node --experimental-strip-types --test backend/supabase/tests/functions/handlers.test.mjs
```

The first needs only a local Postgres 15 or newer (no Docker, no Supabase). It starts a throwaway server on
`127.0.0.1:54329`, applies `tests/local/shim.sql` and every migration, applies `seed.sql` to a second database, runs
`tests/rules_test.sql` and removes the server. `tests/rules_test.sql` prints TAP by itself and rolls back, so it is
also meant to run under `supabase test db`; that has not been tried.

**Proven locally** (Postgres 17, 260 checks): every migration applies to an empty database; the seed applies; every
rule in the table above, in both directions for blocks; a pending request gives nothing; only the person asked can
accept; the two-hour wait, for rows, places and files; three distinct reporters hide a visit; `changes_since` never
returns another person's hidden, deleted or not-yet-visible visit, and does not miss a visit that turns visible, or a
friendship accepted, after the cursor; no column or function argument is named after an amount, paise, rupees, a card
or an account. Each of fifteen deliberately broken rules made the suite fail. The phone's own statements are in
there as written above: the same paw twice is one paw and no error, a stranger's is `42501`, and a tombstone for a
missing or somebody else's visit changes nothing.

**Not proven without a real project:**

- PostGIS itself. It is not installed on the build Mac, so the shim stands in with the built-in `point` type. The
  `geography` column, its GiST index and `st_dwithin` have not run on the real extension.
- Supabase's own `auth` and `storage` schemas, the Storage API (the 1 MB and JPEG limits are the bucket's, enforced
  there), signed-in requests through the Data API, and `supabase db push`, `config.toml` and `supabase test db`.
- The three `index.ts` files (Deno, `npm:@supabase/server@1`), Apple's token and revoke endpoints, Resend, and the
  Database Webhook. Their logic is tested with fakes; the wiring is not.
- Sign in with Apple end to end, including that a token without an email is taken once *Allow users without an
  email* is on.
- The phone's adapter. `SupabaseSocial` compiles against supabase-swift 2.56.0 and its requests were read against
  the SQL, but it has never talked to a server: the status and error words it maps (Storage's `Duplicate` and
  `not_found`, the auth server's codes) are from the libraries' sources and documentation.
