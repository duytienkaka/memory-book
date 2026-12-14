begin;

create function public.edit_entry(target uuid, page_day date, page_note text, photo_paths text[], removed_ids uuid[])
returns void language plpgsql security definer set search_path = ''
as $$
declare
  page_id uuid;
begin
  if coalesce(public.book_role(target), '') not in ('owner', 'editor') then
    raise exception 'Bạn không có quyền chỉnh sửa.';
  end if;
  select id into strict page_id from public.entries
    where book_id = target and day = page_day for update;
  perform public.save_entry(target, page_day, page_note, photo_paths);
  delete from public.entry_photos where entry_id = page_id and id = any(removed_ids);
  if not exists (select 1 from public.entry_photos where entry_id = page_id)
    and exists (select 1 from public.entries where id = page_id and btrim(note) = '') then
    raise exception 'Hãy giữ lại ít nhất một ảnh hoặc ghi chú cho ngày này.';
  end if;
end
$$;

revoke execute on function public.edit_entry(uuid,date,text,text[],uuid[]) from public, anon;
grant execute on function public.edit_entry(uuid,date,text,text[],uuid[]) to authenticated;

commit;
