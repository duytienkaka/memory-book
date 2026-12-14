begin;

create function public.save_entry_stickers(target uuid, page uuid, page_theme text, positions jsonb, adjustments jsonb)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  expected_count integer;
begin
  if coalesce(public.book_role(target), '') not in ('owner', 'editor') then
    raise exception 'Bạn không có quyền chỉnh sửa.';
  end if;

  expected_count := case page_theme when 'birthday' then 5 when 'movie' then 4
    when 'travel' then 3 when 'cafe' then 3 when 'outdoors' then 3 when 'milestone' then 3 else 0 end;
  if expected_count = 0 or jsonb_typeof(positions) is distinct from 'array'
    or jsonb_typeof(adjustments) is distinct from 'array' or octet_length(adjustments::text) > 100 then
    raise exception 'Trang trí không hợp lệ.';
  end if;
  if jsonb_array_length(positions) <> expected_count or jsonb_array_length(adjustments) <> expected_count or exists (
    select 1 from jsonb_array_elements_text(positions) as s(corner)
    where corner not in ('top-left', 'top-right', 'bottom-left', 'bottom-right')
  ) or exists (
    select 1 from jsonb_array_elements(adjustments) as s(pair)
    where case when jsonb_typeof(pair) = 'array' then
      jsonb_array_length(pair) <> 2 or coalesce(pair->>0, '') !~ '^[0-9]{2,3}$'
      or coalesce(pair->>1, '') !~ '^-?[0-9]{1,3}$'
      or not ((pair->>0)::integer between 65 and 135 and (pair->>1)::integer between -180 and 180)
      else true end
  ) then raise exception 'Trang trí không hợp lệ.'; end if;

  update public.entries e set decoration = jsonb_build_object(
    'background', coalesce(e.decoration->>'background', 'paper'),
    'theme', page_theme, 'stickers', positions, 'transforms', adjustments
  ) where e.id = page and e.book_id = target and e.theme = page_theme;

  if not found then raise exception 'Ngày kỷ niệm hoặc chủ đề đã thay đổi. Hãy mở lại trang sổ.'; end if;
end
$$;

revoke execute on function public.save_entry_stickers(uuid,uuid,text,jsonb,jsonb) from public, anon, authenticated;
grant execute on function public.save_entry_stickers(uuid,uuid,text,jsonb,jsonb) to authenticated;

commit;
