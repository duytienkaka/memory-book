begin;

create table public.books (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users on delete cascade,
  owner_name text not null default split_part(coalesce(auth.jwt()->>'email','Chủ sổ'), '@', 1),
  title text not null check (length(btrim(title)) between 1 and 80),
  description text not null default '' check (length(description) <= 200),
  created_at timestamptz not null default now()
);
create table public.book_members (
  book_id uuid not null references public.books on delete cascade,
  user_id uuid not null references auth.users on delete cascade,
  role text not null check (role in ('viewer', 'editor')),
  primary key (book_id, user_id)
);
create index book_members_by_user on public.book_members(user_id);
create table public.entries (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books on delete cascade,
  day date not null,
  note text not null default '' check (length(note) <= 4000),
  unique (book_id, day)
);
create table public.entry_photos (
  id uuid primary key default gen_random_uuid(),
  entry_id uuid not null references public.entries on delete cascade,
  path text not null unique,
  added_at timestamptz not null default now()
);
create index entry_photos_by_entry on public.entry_photos(entry_id, added_at);
create table public.book_invites (
  code text primary key default upper(replace(gen_random_uuid()::text, '-', '')),
  book_id uuid not null references public.books on delete cascade,
  role text not null check (role in ('viewer', 'editor')),
  expires_at timestamptz not null default now() + interval '7 days'
);
create table public.invite_responses (
  code text not null references public.book_invites on delete cascade,
  user_id uuid not null references auth.users on delete cascade,
  accepted boolean not null,
  primary key (code, user_id)
);

alter table public.books enable row level security;
alter table public.book_members enable row level security;
alter table public.entries enable row level security;
alter table public.entry_photos enable row level security;
alter table public.book_invites enable row level security;
alter table public.invite_responses enable row level security;

create function public.book_role(target uuid) returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select 'owner' from public.books where id = target and owner_id = auth.uid()),
    (select role from public.book_members where book_id = target and user_id = auth.uid())
  )
$$;

create policy books_read on public.books for select to authenticated using (owner_id = (select auth.uid()) or public.book_role(id) is not null);
create policy books_create on public.books for insert to authenticated with check (owner_id = (select auth.uid()));
create policy members_read on public.book_members for select to authenticated using (user_id = (select auth.uid()));
create policy entries_read on public.entries for select to authenticated using (public.book_role(book_id) is not null);
create policy photos_read on public.entry_photos for select to authenticated using (
  exists (select 1 from public.entries e where e.id = entry_id and public.book_role(e.book_id) is not null)
);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('journal-photos', 'journal-photos', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;
create policy journal_photo_read on storage.objects for select to authenticated using (
  bucket_id = 'journal-photos' and (
    exists (select 1 from public.entry_photos p where p.path = name)
    or (storage.foldername(name))[2] = (select auth.uid())::text
  )
);
create policy journal_photo_upload on storage.objects for insert to authenticated with check (
  bucket_id = 'journal-photos'
  and public.book_role((storage.foldername(name))[1]::uuid) in ('owner', 'editor')
  and (storage.foldername(name))[2] = (select auth.uid())::text
  and array_length(storage.foldername(name), 1) = 2
);
create policy journal_photo_cleanup on storage.objects for delete to authenticated using (
  bucket_id = 'journal-photos' and (storage.foldername(name))[2] = (select auth.uid())::text
  and not exists (select 1 from public.entry_photos p where p.path = name)
);

create function public.issue_invite(target uuid, access_role text) returns text
language plpgsql security definer set search_path = ''
as $$
declare issued text;
begin
  if public.book_role(target) is distinct from 'owner' then raise exception 'Bạn không có quyền mời.'; end if;
  insert into public.book_invites(book_id, role) values (target, access_role) returning code into issued;
  return issued;
end
$$;

create function public.preview_invite(invite_code text)
returns table (book_id uuid, title text, owner_name text, role text)
language sql stable security definer set search_path = ''
as $$
  select b.id, b.title, b.owner_name, i.role
  from public.book_invites i join public.books b on b.id = i.book_id
  where auth.uid() is not null and i.code = invite_code and i.expires_at > now()
  and b.owner_id <> auth.uid()
  and not exists (select 1 from public.invite_responses r where r.code = i.code and r.user_id = auth.uid())
$$;

create function public.respond_to_invite(invite_code text, accept_invite boolean) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare invitation record;
begin
  select * into invitation from public.preview_invite(invite_code);
  if not found then raise exception 'Mã mời không còn hiệu lực hoặc đã được xử lý.'; end if;
  insert into public.invite_responses(code, user_id, accepted) values (invite_code, auth.uid(), accept_invite);
  if accept_invite then
    insert into public.book_members(book_id, user_id, role)
    values (invitation.book_id, auth.uid(), invitation.role)
    on conflict (book_id, user_id) do update
      set role = 'editor' where excluded.role = 'editor';
  end if;
  return invitation.book_id;
end
$$;

create function public.save_entry(target uuid, page_day date, page_note text, photo_paths text[]) returns void
language plpgsql security definer set search_path = ''
as $$
declare page_id uuid;
begin
  if coalesce(public.book_role(target), '') not in ('owner','editor') then raise exception 'Bạn không có quyền chỉnh sửa.'; end if;
  if cardinality(photo_paths) > 12 then raise exception 'Mỗi lần có thể thêm tối đa 12 ảnh.'; end if;
  if exists (
    select 1 from unnest(photo_paths) as p(path)
    where split_part(p.path, '/', 1) <> target::text
       or split_part(p.path, '/', 2) <> auth.uid()::text
       or not exists (select 1 from storage.objects o where o.bucket_id = 'journal-photos' and o.name = p.path)
  ) then raise exception 'Có ảnh chưa được tải lên.'; end if;
  insert into public.entries(book_id, day, note) values (target, page_day, coalesce(page_note, ''))
  on conflict (book_id, day) do update set note = coalesce(page_note, entries.note)
  returning id into page_id;
  insert into public.entry_photos(entry_id, path) select page_id, path from unnest(photo_paths) as p(path)
  on conflict (path) do nothing;
end
$$;

revoke all on public.books, public.book_members, public.entries, public.entry_photos, public.book_invites, public.invite_responses from public, anon, authenticated;
grant select on public.books, public.book_members, public.entries, public.entry_photos to authenticated;
grant insert (title, description) on public.books to authenticated;

revoke execute on function public.book_role(uuid), public.issue_invite(uuid,text), public.preview_invite(text),
  public.respond_to_invite(text,boolean), public.save_entry(uuid,date,text,text[]) from public, anon, authenticated;
grant execute on function public.book_role(uuid), public.issue_invite(uuid,text), public.preview_invite(text),
  public.respond_to_invite(text,boolean), public.save_entry(uuid,date,text,text[]) to authenticated;

commit;


