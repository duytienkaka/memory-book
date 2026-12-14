begin;

create function public.leave_book(target uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  caller uuid := auth.uid();
begin
  -- Coordinate with invitation acceptance and the owner's membership changes.
  perform 1 from public.books b
    where b.id = target and b.owner_id <> caller
    and exists (select 1 from public.book_members m where m.book_id = b.id and m.user_id = caller)
    for update;
  if not found then return; end if;

  delete from public.book_members where book_id = target and user_id = caller;
  if not found then return; end if;

  insert into public.book_member_removals(book_id, user_id, removed_at)
    values (target, caller, clock_timestamp())
    on conflict (book_id, user_id) do update set removed_at = excluded.removed_at
    where book_member_removals.removed_at < excluded.removed_at;
end
$$;

revoke execute on function public.leave_book(uuid) from public, anon, authenticated;
grant execute on function public.leave_book(uuid) to authenticated;

commit;
