begin;

alter table public.entry_photos add column sort_order integer;

create function public.save_ordered_book_drive_entry(target uuid, page_day date, page_note text,
  upload_ids uuid[], removed_ids uuid[], page_theme text, page_decoration jsonb, ordered_ids uuid[])
returns void language plpgsql security definer set search_path = ''
as $$
declare
  page_id uuid;
begin
  perform public.save_book_drive_entry(target, page_day, page_note, upload_ids,
    removed_ids, page_theme, page_decoration);
  select id into strict page_id from public.entries where book_id = target and day = page_day;

  -- Photos added concurrently stay after the explicitly ordered photos.
  with requested as (
    select photo_id, min(ord) as position
    from unnest(ordered_ids) with ordinality as wanted(photo_id, ord)
    group by photo_id
  ), ranked as (
    select p.id, row_number() over (
      order by r.position nulls last, p.sort_order nulls last, p.added_at, p.id
    ) as position
    from public.entry_photos p
    left join requested r on r.photo_id = p.id
    where p.entry_id = page_id
  )
  update public.entry_photos p set sort_order = ranked.position::integer
    from ranked where p.id = ranked.id;
end
$$;

revoke execute on function public.save_ordered_book_drive_entry(uuid,date,text,uuid[],uuid[],text,jsonb,uuid[]) from public, anon;
grant execute on function public.save_ordered_book_drive_entry(uuid,date,text,uuid[],uuid[],text,jsonb,uuid[]) to authenticated;

commit;
