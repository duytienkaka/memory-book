begin;

alter table public.entries add column decoration jsonb;

create function public.save_decorated_entry(target uuid, page_day date, page_note text,
  drive_account text, file_ids text[], removed_ids uuid[], page_theme text, page_decoration jsonb)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if jsonb_typeof(page_decoration) is distinct from 'object'
    or octet_length(page_decoration::text) > 300
    or coalesce(page_decoration->>'background', '') not in ('paper', 'rose', 'mint', 'lilac', 'clouds', 'hills', 'stars')
    or jsonb_typeof(page_decoration->'stickers') is distinct from 'array'
    or (page_decoration->>'theme') is distinct from page_theme then
    raise exception 'Trang trí không hợp lệ.';
  end if;

  if jsonb_array_length(page_decoration->'stickers') > 5 or exists (
    select 1 from jsonb_array_elements_text(page_decoration->'stickers') as s(corner)
    where corner not in ('top-left', 'top-right', 'bottom-left', 'bottom-right')
  ) then
    raise exception 'Vị trí sticker không hợp lệ.';
  end if;

  perform public.save_themed_entry(target, page_day, page_note, drive_account, file_ids, removed_ids, page_theme);
  update public.entries set decoration = page_decoration where book_id = target and day = page_day;
end
$$;

revoke execute on function public.save_decorated_entry(uuid,date,text,text,text[],uuid[],text,jsonb)
  from public, anon, authenticated;
grant execute on function public.save_decorated_entry(uuid,date,text,text,text[],uuid[],text,jsonb)
  to authenticated;

commit;
