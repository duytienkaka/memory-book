begin;

alter table public.entries add column theme text
  check (theme in ('birthday', 'travel', 'movie', 'cafe', 'outdoors', 'milestone'));

create function public.save_themed_entry(target uuid, page_day date, page_note text,
  drive_account text, file_ids text[], removed_ids uuid[], page_theme text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if cardinality(file_ids) > 0 then
    perform public.save_drive_entry(target, page_day, page_note, drive_account, file_ids, removed_ids);
  elsif cardinality(removed_ids) > 0 then
    perform public.edit_entry(target, page_day, page_note, '{}', removed_ids);
  else
    perform public.save_entry(target, page_day, page_note, '{}');
  end if;

  update public.entries set theme = page_theme where book_id = target and day = page_day;
end
$$;

revoke execute on function public.save_themed_entry(uuid,date,text,text,text[],uuid[],text)
  from public, anon, authenticated;
grant execute on function public.save_themed_entry(uuid,date,text,text,text[],uuid[],text)
  to authenticated;

commit;
