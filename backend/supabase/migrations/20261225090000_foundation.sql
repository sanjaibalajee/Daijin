-- Daijin places server, part 1: extensions, the private schema, the word list.
--
-- Nothing in this database may ever hold an amount, an account, a card number,
-- a bank's merchant text or an email body. tests/rules_test.sql fails the build
-- when a column name suggests otherwise.

create schema if not exists extensions;
create extension if not exists citext with schema extensions;

-- PostGIS, unless something already provides extensions.geography (the hosted
-- project after "enable PostGIS", or the stand-in in tests/local/shim.sql).
do $$
begin
  if to_regtype('extensions.geography') is null then
    create extension postgis with schema extensions;
  end if;
end
$$;

-- Helpers for the row rules live here. This schema is never listed under the
-- Data API's exposed schemas, so none of it can be called over HTTP.
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Word list for handles, names and notes.
--
-- Owner: this list is short on purpose. Extend it from the SQL editor, e.g.
--   insert into private.banned_words (word, kind) values ('example', 'blocked');
-- 'reserved': a handle may not be exactly this word.
-- 'blocked' : may not appear inside a handle, nor as a whole word in a display
--             name, a place name or a note.
-- ---------------------------------------------------------------------------
create table private.banned_words (
  word text primary key check (word ~ '^[a-z0-9]{3,30}$'),
  kind text not null default 'blocked' check (kind in ('reserved', 'blocked'))
);
alter table private.banned_words enable row level security;
revoke all on private.banned_words from public, anon, authenticated;
grant select, insert, update, delete on private.banned_words to service_role;

insert into private.banned_words (word, kind) values
  ('admin', 'reserved'),
  ('administrator', 'reserved'),
  ('daijin', 'reserved'),
  ('help', 'reserved'),
  ('moderator', 'reserved'),
  ('official', 'reserved'),
  ('security', 'reserved'),
  ('staff', 'reserved'),
  ('support', 'reserved'),
  ('system', 'reserved'),
  ('idiot', 'blocked'),
  ('moron', 'blocked');

-- usage: 'handle' or 'text'.
create function private.has_banned_word(value text, usage text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select value is not null and exists (
    select 1
    from private.banned_words w
    where case
      when usage = 'handle' and w.kind = 'reserved'
        then replace(lower(value), '_', '') = w.word
      when usage = 'handle'
        then position(w.word in replace(lower(value), '_', '')) > 0
      when w.kind = 'blocked'
        then lower(value) ~ ('\m' || w.word || '\M')
      else false
    end
  );
$$;
