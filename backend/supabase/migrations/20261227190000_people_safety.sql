-- Daijin places server, part 14: not being found, and words that hurt.
--
-- A person can say that only those who have their handle or their link find
-- them. The search then leaves them out, except for people who already know
-- them. An invitation still opens, because its owner gave it away.
--
-- And the word list gets the abuse it was missing. Those words are looked for
-- as whole words only: many of them sit inside a name, a town or a dish.

-- ===========================================================================
-- Found by search
-- ===========================================================================
alter table public.profiles add column findable boolean not null default true;

grant insert (findable), update (findable) on public.profiles to authenticated;

-- As in part 12, without people who don't want to be found.
create or replace function public.find_profiles(handle_prefix text)
returns table (id uuid, handle text, display_name text, avatar_path text, about text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  wanted text := regexp_replace(lower(coalesce(handle_prefix, '')), '[^a-z0-9_]', '', 'g');
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if char_length(wanted) < 2 then
    return;
  end if;
  perform private.spend('profile_searches');
  return query
    select p.id, p.handle::text, p.display_name, p.avatar_path, p.about
    from public.profiles p
    where p.id <> me
      and p.handle::text like replace(wanted, '_', '\_') || '%'
      and not private.blocked_between(me, p.id)
      and (p.findable or private.connected_to(p.id))
    order by (p.handle::text = wanted) desc, p.handle::text
    limit 20;
end
$$;

-- The one person a code or a link names, found by search or not. It takes the
-- whole handle and never says that somebody is not to be found by searching.
-- Each call counts as a search, so handles can't be tried one after another.
create function public.invited_profile(p_handle text)
returns table (id uuid, handle text, display_name text, avatar_path text, about text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  wanted text := lower(btrim(coalesce(p_handle, '')));
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if wanted !~ '^[a-z0-9_]{3,20}$' then
    return;
  end if;
  perform private.spend('profile_searches');
  return query
    select p.id, p.handle::text, p.display_name, p.avatar_path, p.about
    from public.profiles p
    where p.id <> me
      and p.handle::text = wanted
      and not private.blocked_between(me, p.id);
end
$$;

-- ===========================================================================
-- Words
-- ===========================================================================
-- A new kind:
--   whole   Refused in every text when it stands there as a word of its own.
alter table private.banned_words drop constraint banned_words_kind_check;
alter table private.banned_words
  add constraint banned_words_kind_check check (kind in ('reserved', 'exact', 'blocked', 'allowed', 'whole'));

-- Left out on purpose, because they are also names, towns, dishes or groups of
-- people: chutia, lund, lauda, sala, kutti, chakka, sunni, munda, mudda, gudda,
-- poori, kaffir, coon, dick, cock and others. The owner can add to the list.
insert into private.banned_words (word, kind) values
  -- English
  ('fuck', 'whole'), ('fucks', 'whole'), ('fucked', 'whole'), ('fucker', 'whole'), ('fuckers', 'whole'),
  ('fuckin', 'whole'), ('fucking', 'whole'), ('fuckoff', 'whole'), ('fuckyou', 'whole'), ('fuckface', 'whole'),
  ('motherfucker', 'whole'), ('motherfuckers', 'whole'), ('motherfucking', 'whole'), ('sisterfucker', 'whole'),
  ('cunt', 'whole'), ('cunts', 'whole'), ('whore', 'whole'), ('whores', 'whole'), ('slut', 'whole'),
  ('sluts', 'whole'), ('slutty', 'whole'), ('bitch', 'whole'), ('bitches', 'whole'), ('bastard', 'whole'),
  ('bastards', 'whole'), ('asshole', 'whole'), ('assholes', 'whole'), ('arsehole', 'whole'), ('arseholes', 'whole'),
  ('dickhead', 'whole'), ('dickheads', 'whole'), ('cocksucker', 'whole'), ('cocksuckers', 'whole'),
  ('wanker', 'whole'), ('wankers', 'whole'), ('twat', 'whole'), ('twats', 'whole'), ('faggot', 'whole'),
  ('faggots', 'whole'), ('nigger', 'whole'), ('niggers', 'whole'), ('nigga', 'whole'), ('niggas', 'whole'),
  ('chink', 'whole'), ('chinks', 'whole'), ('chinky', 'whole'), ('chinki', 'whole'), ('gook', 'whole'),
  ('gooks', 'whole'), ('tranny', 'whole'), ('trannies', 'whole'), ('retard', 'whole'), ('retards', 'whole'),
  ('retarded', 'whole'), ('wetback', 'whole'), ('wetbacks', 'whole'), ('raghead', 'whole'), ('ragheads', 'whole'),
  ('rapist', 'whole'), ('rapists', 'whole'), ('pedophile', 'whole'), ('pedophiles', 'whole'),
  ('paedophile', 'whole'), ('paedophiles', 'whole'),
  -- Hindi
  ('chutiya', 'whole'), ('chutiye', 'whole'), ('chutiyo', 'whole'), ('chutiyapa', 'whole'), ('chootiya', 'whole'),
  ('chootiye', 'whole'), ('bhenchod', 'whole'), ('behenchod', 'whole'), ('bahenchod', 'whole'), ('banchod', 'whole'),
  ('benchod', 'whole'), ('madarchod', 'whole'), ('maderchod', 'whole'), ('madharchod', 'whole'),
  ('bhosdike', 'whole'), ('bhosadike', 'whole'), ('bhosdiwale', 'whole'), ('bhosdi', 'whole'), ('bhosda', 'whole'),
  ('bhosdika', 'whole'), ('gandu', 'whole'), ('gaandu', 'whole'), ('gaand', 'whole'), ('lavda', 'whole'),
  ('lavde', 'whole'), ('lawda', 'whole'), ('lodu', 'whole'), ('randi', 'whole'), ('randikhana', 'whole'),
  ('haramzada', 'whole'), ('haramzade', 'whole'), ('haramzaadi', 'whole'), ('haramkhor', 'whole'),
  ('harami', 'whole'), ('chodu', 'whole'), ('jhaatu', 'whole'), ('jhatu', 'whole'), ('jhaant', 'whole'),
  ('bsdk', 'whole'), ('bhadwa', 'whole'), ('bhadwe', 'whole'), ('bhadva', 'whole'), ('bhadve', 'whole'),
  -- Tamil
  ('punda', 'whole'), ('pundai', 'whole'), ('pundamavane', 'whole'), ('pundamavan', 'whole'), ('thevdiya', 'whole'),
  ('thevidiya', 'whole'), ('thevudiya', 'whole'), ('thevdiyapaiya', 'whole'), ('thevidiyapaiya', 'whole'),
  ('thevidiyapaiyan', 'whole'), ('ommala', 'whole'), ('ngommala', 'whole'), ('ngotha', 'whole'), ('koothi', 'whole'),
  ('mayiru', 'whole'), ('poolu', 'whole'),
  -- Kannada
  ('sulemaga', 'whole'), ('soolemaga', 'whole'), ('sulemagane', 'whole'), ('bolimaga', 'whole'),
  ('bolimagane', 'whole'), ('bosudi', 'whole'),
  -- Telugu
  ('lanja', 'whole'), ('lanjakodaka', 'whole'), ('lanjakoduku', 'whole'), ('lanjakodukulu', 'whole'),
  ('modda', 'whole'), ('pooku', 'whole'), ('erripuka', 'whole'), ('yerripuka', 'whole'), ('mundamopi', 'whole'),
  -- Malayalam
  ('poorimone', 'whole'), ('poorimole', 'whole'), ('thayoli', 'whole'), ('mayire', 'whole'), ('pulayadi', 'whole'),
  ('pulayadimone', 'whole'), ('koothichi', 'whole')
on conflict (word) do nothing;

-- What a person reads, in plain small letters: styled and accented letters as
-- the letter itself, marks that can't be seen dropped, and letters of other
-- alphabets that look like a Latin one as that one.
create function private.plain_text(value text)
returns text
language sql
immutable
set search_path = ''
as $$
  select lower(translate(
    regexp_replace(
      normalize(coalesce(value, ''), nfkd),
      '[\u00AD\u0300-\u036F\u061C\u180E\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFE00-\uFE0F\uFEFF]', '', 'g'
    ),
    'авекмнорстухіјѕһԁԛԝѵӏүпьАВЕКМНОРСТУХІЈЅҺԀԚԜѴӀҮαβγεηικμνορτυχωΑΒΕΖΗΙΚΜΝΟΡΤΥΧøØłŁđĐħĦıɑəɡɪʟɴʀʙʜʏꜰꜱᴀᴄᴅᴇᴊᴋᴍᴏᴘᴛᴜᴠᴡᴢß',
    'abekmhopctyxijshdqwvlynbabekmhopctyxijshdqwviyabyenikuvoptuxwabezhikmnoptyxoollddhhiaegilnrbhyfsacdejkmoptuvwzs'
  ));
$$;

-- Every letter once where it stands several times in a row.
create function private.squeeze(value text)
returns text
language sql
immutable
set search_path = ''
as $$
  select regexp_replace(value, '(.)\1+', '\1', 'g');
$$;

-- Whether one of the words of `plain` is on the list, with digits and signs
-- read as letters, and without those that only stand before or after it.
-- A letter may be there more often than the list has it, never less often:
-- a doubled letter can be all that sets a slur apart from a country.
create function private.has_whole_word(plain text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from regexp_split_to_table(plain, '[^a-z0-9@$!]+') as s (part)
    cross join (values ('i'), ('l')) o (one)
    cross join lateral (values (rtrim(s.part, '!')), (btrim(s.part, '0123456789@$!'))) v (variant)
    cross join lateral (values (translate(v.variant, '0134578@$!', 'o' || o.one || 'eastbasi'))) f (folded)
    join private.banned_words w
      on w.kind = 'whole'
      and private.squeeze(w.word) = private.squeeze(f.folded)
      and f.folded ~ ('^' || regexp_replace(w.word, '(.)', '\1+', 'g') || '$')
    where s.part ~ '[a-z]'
  );
$$;

-- As in part 7, reading the text plainly first, and with whole words.
create or replace function private.has_banned_word(value text, usage text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select value is not null and (
    private.has_whole_word(private.plain_text(value))
    or exists (
      select 1
      from private.banned_words w
      cross join (values
        (private.fold_text(private.plain_text(value), 'i')), (private.fold_text(private.plain_text(value), 'l'))
      ) f (folded)
      where case
        when w.kind = 'blocked' then position(w.word in f.folded) > 0
        when w.kind = 'reserved'
          then usage in ('handle', 'name') and position(w.word in private.without_allowed(f.folded)) > 0
        when w.kind = 'exact' then usage = 'handle' and f.folded = w.word
        else false
      end
    )
  );
$$;

-- ===========================================================================
-- Who may call what
-- ===========================================================================
revoke all on function
  private.plain_text(text), private.squeeze(text), private.has_whole_word(text),
  public.find_profiles(text), public.invited_profile(text)
from public, anon, authenticated;
grant execute on function
  public.find_profiles(text), public.invited_profile(text)
to authenticated;
