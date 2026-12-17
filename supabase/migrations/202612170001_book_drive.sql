begin;

create table public.book_drive_folders (
  book_id uuid primary key references public.books on delete cascade,
  owner_id uuid not null,
  account text not null,
  folder_id text not null,
  name text not null,
  foreign key (owner_id, account) references public.drive_connections(user_id, account)
);
alter table public.book_drive_folders enable row level security;
revoke all on public.book_drive_folders from public, anon, authenticated;
grant select (book_id, name) on public.book_drive_folders to authenticated;
grant select, insert, update on public.book_drive_folders to service_role;
create policy book_drive_status on public.book_drive_folders for select to authenticated
  using (public.book_role(book_id) is not null);

create table public.book_drive_uploads (
  id uuid primary key,
  book_id uuid not null references public.books on delete cascade,
  actor uuid not null,
  day date not null,
  owner_id uuid not null,
  account text not null,
  folder_id text not null,
  file_id text not null unique,
  uploaded boolean not null default false,
  photo_id uuid
);
alter table public.book_drive_uploads enable row level security;
revoke all on public.book_drive_uploads from public, anon, authenticated;
grant select, insert, update on public.book_drive_uploads to service_role;

create function public.finish_book_drive_upload(upload_id uuid, contributor uuid)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  job public.book_drive_uploads%rowtype;
  page_id uuid;
begin
  select * into strict job from public.book_drive_uploads where id = upload_id for update;
  if job.actor <> contributor or not exists (
    select 1 from public.books b where b.id = job.book_id and b.owner_id = job.owner_id
      and (b.owner_id = contributor or exists (
        select 1 from public.book_members m
        where m.book_id = b.id and m.user_id = contributor and m.role = 'editor'
      ))
  ) then raise exception 'Không có quyền góp ảnh.'; end if;
  if job.photo_id is not null then return job.photo_id; end if;
  if not job.uploaded then raise exception 'Ảnh chưa được tải lên Drive.'; end if;

  insert into public.entries (book_id, day) values (job.book_id, job.day)
    on conflict (book_id, day) do nothing;
  select id into strict page_id from public.entries
    where book_id = job.book_id and day = job.day for update;
  insert into public.entry_photos (id, entry_id, path)
    values (job.id, page_id,
      concat_ws(':', 'drive', job.account, job.file_id, job.owner_id, page_id));
  update public.book_drive_uploads set photo_id = job.id where id = job.id;
  return job.id;
end
$$;
revoke execute on function public.finish_book_drive_upload(uuid,uuid) from public, anon, authenticated;
grant execute on function public.finish_book_drive_upload(uuid,uuid) to service_role;

create function public.save_book_drive_entry(target uuid, page_day date, page_note text,
  upload_ids uuid[], removed_ids uuid[], page_theme text, page_decoration jsonb)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  upload_id uuid;
begin
  if cardinality(upload_ids) > 12 or coalesce(public.book_role(target), '') not in ('owner','editor') then
    raise exception 'Không thể lưu danh sách ảnh này.';
  end if;
  -- Lock the upload rows in a stable order before touching the page.
  perform id from public.book_drive_uploads where id = any(upload_ids) order by id for update;
  foreach upload_id in array upload_ids loop
    if not exists (
      select 1 from public.book_drive_uploads u
      where u.id = upload_id and u.actor = auth.uid() and u.book_id = target and u.day = page_day
    ) then raise exception 'Ảnh không thuộc về ngày này.'; end if;
    perform public.finish_book_drive_upload(upload_id, auth.uid());
  end loop;
  if page_decoration is null then
    perform public.save_drive_entry(target, page_day, page_note, null, '{}', removed_ids);
  else
    perform public.save_decorated_entry(target, page_day, page_note, null, '{}', removed_ids, page_theme, page_decoration);
  end if;
end
$$;
revoke execute on function public.save_book_drive_entry(uuid,date,text,uuid[],uuid[],text,jsonb) from public, anon;
grant execute on function public.save_book_drive_entry(uuid,date,text,uuid[],uuid[],text,jsonb) to authenticated;

commit;
