begin;

create table public.drive_connections (
  user_id uuid not null references auth.users on delete cascade,
  account text not null,
  credential text not null,
  primary key (user_id, account)
);
alter table public.drive_connections enable row level security;
revoke all on public.drive_connections from public, anon, authenticated;
grant select, insert, update, delete on public.drive_connections to service_role;

create function public.save_drive_entry(target uuid, page_day date, page_note text,
  drive_account text, file_ids text[], removed_ids uuid[])
returns void language plpgsql security definer set search_path = ''
as $$
declare
  page_id uuid;
begin
  if coalesce(public.book_role(target), '') not in ('owner','editor') then
    raise exception 'Bạn không có quyền chỉnh sửa.';
  end if;
  if cardinality(file_ids) > 12 or exists (
    select 1 from unnest(file_ids) f where f is null or f !~ '^[a-zA-Z0-9_-]{1,255}$'
  ) then raise exception 'Danh sách ảnh không hợp lệ.'; end if;
  if cardinality(file_ids) > 0 and not exists (
    select 1 from public.drive_connections where user_id = auth.uid() and account = drive_account
  ) then raise exception 'Hãy liên kết lại Drive.'; end if;
  perform public.save_entry(target, page_day, page_note, '{}');
  select id into strict page_id from public.entries where book_id = target and day = page_day;
  delete from public.entry_photos where entry_id = page_id and id = any(removed_ids);
  insert into public.entry_photos(entry_id, path, added_at)
    select page_id, concat_ws(':','drive', drive_account, f, auth.uid(), page_id),
      clock_timestamp() + ord * interval '1 microsecond'
    from unnest(file_ids) with ordinality as ids(f,ord)
    on conflict (path) do nothing;
  if not exists (select 1 from public.entry_photos where entry_id = page_id)
    and exists (select 1 from public.entries where id = page_id and btrim(note) = '') then
    raise exception 'Hãy giữ lại ít nhất một ảnh hoặc ghi chú cho ngày này.';
  end if;
end
$$;
revoke execute on function public.save_drive_entry(uuid,date,text,text,text[],uuid[]) from public, anon;
grant execute on function public.save_drive_entry(uuid,date,text,text,text[],uuid[]) to authenticated;
commit;
