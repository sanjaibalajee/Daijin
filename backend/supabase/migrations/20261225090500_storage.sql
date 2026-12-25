-- Daijin places server, part 6: the one private photo bucket.
--
-- Paths, lowercase ids:
--   {user_id}/{visit_id}-{random}.jpg      the photo
--   {user_id}/{visit_id}-{random}-t.jpg    its thumbnail
--   {user_id}/avatar-{random}.jpg          the profile picture
--
-- The bucket is private. There are no public URLs: the app downloads with the
-- user's session, and every download passes the rules below.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('moments', 'moments', false, 1048576, array['image/jpeg'])
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create function private.valid_moment_path(object_name text, owner uuid)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select owner is not null
    and object_name ~ (
      '^' || owner::text || '/('
      || '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-[A-Za-z0-9]{6,32}(-t)?'
      || '|avatar-[A-Za-z0-9]{6,32}'
      || ')\.jpg$'
    );
$$;

-- A file can be downloaded by someone other than its owner only while a visit
-- of the folder's owner points at it and that visit is readable by the caller,
-- or while it is the folder owner's profile picture and neither blocked the
-- other. The folder check matters: without it I could point my own visit at
-- your file and read it as "mine".
create function private.can_read_object(object_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and (
      exists (
        select 1
        from public.visits v
        where (v.photo_path = object_name or v.thumb_path = object_name)
          and v.user_id::text = split_part(object_name, '/', 1)
          and private.visit_readable(v.user_id, v.visible_at, v.hidden_at, v.deleted_at)
      )
      or exists (
        select 1
        from public.profiles p
        where p.avatar_path = object_name
          and p.id::text = split_part(object_name, '/', 1)
          and not private.blocked_between((select auth.uid()), p.id)
      )
    );
$$;

revoke all on function private.valid_moment_path(text, uuid) from public, anon, authenticated;
revoke all on function private.can_read_object(text) from public, anon, authenticated;
grant execute on function private.valid_moment_path(text, uuid) to authenticated, service_role;
grant execute on function private.can_read_object(text) to authenticated, service_role;

-- Upload: only into your own folder, only names of the three shapes.
-- Size (1 MB) and type (JPEG) are the bucket's own limits, checked by Storage.
create policy moments_upload_own on storage.objects
for insert to authenticated
with check (
  bucket_id = 'moments'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and private.valid_moment_path(name, (select auth.uid()))
);

-- Download (and signing, and listing): your own folder, or what a readable
-- visit or profile points at.
create policy moments_read on storage.objects
for select to authenticated
using (
  bucket_id = 'moments'
  and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or private.can_read_object(name)
  )
);

-- Remove: your own folder. No update policy: a file is never replaced or
-- moved, a new photo gets a new random name.
create policy moments_delete_own on storage.objects
for delete to authenticated
using (
  bucket_id = 'moments'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);
