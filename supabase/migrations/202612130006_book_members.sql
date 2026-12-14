begin;

alter table public.book_invites add column issued_at timestamptz;
update public.book_invites set issued_at = expires_at - interval '7 days' where issued_at is null;
alter table public.book_invites alter column issued_at set not null, alter column issued_at set default clock_timestamp();

create table public.book_member_removals (
  book_id uuid not null references public.books on delete cascade,
  user_id uuid not null references auth.users on delete cascade,
  removed_at timestamptz not null,
  primary key (book_id, user_id)
);
alter table public.book_member_removals enable row level security;
revoke all on public.book_member_removals from public, anon, authenticated;

create function public.list_book_members(target uuid)
returns table (member_id uuid, display_name text, role text)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if public.book_role(target) is distinct from 'owner' then
    raise exception 'Chỉ chủ sổ mới có thể xem danh sách thành viên.';
  end if;
  return query
    select m.user_id, coalesce(
      nullif(left(btrim(u.raw_user_meta_data->>'full_name'), 120), ''),
      nullif(left(btrim(u.raw_user_meta_data->>'name'), 120), ''),
      nullif(split_part(u.email, '@', 1), ''),
      'Thành viên ' || left(m.user_id::text, 6)
    ), m.role
    from public.book_members m join auth.users u on u.id = m.user_id
    where m.book_id = target
    order by 2, m.user_id;
end
$$;

create function public.manage_book_member(target uuid, member uuid, access_role text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  perform 1 from public.books b where b.id = target and b.owner_id = auth.uid() for update;
  if not found then raise exception 'Chỉ chủ sổ mới có thể quản lý thành viên.'; end if;

  if access_role is null then
    delete from public.book_members where book_id = target and user_id = member;
    if not found then raise exception 'Người này không còn trong sổ.'; end if;
    insert into public.book_member_removals(book_id, user_id, removed_at)
      values (target, member, clock_timestamp())
      on conflict (book_id, user_id) do update set removed_at = excluded.removed_at
      where book_member_removals.removed_at < excluded.removed_at;
  elsif access_role in ('viewer', 'editor') then
    update public.book_members set role = access_role where book_id = target and user_id = member;
    if not found then raise exception 'Người này không còn trong sổ.'; end if;
  else
    raise exception 'Quyền truy cập không hợp lệ.';
  end if;
end
$$;

create or replace function public.preview_invite(invite_code text)
returns table (book_id uuid, title text, owner_name text, role text)
language sql stable security definer set search_path = ''
as $$
  select b.id, b.title, b.owner_name, i.role
  from public.book_invites i join public.books b on b.id = i.book_id
  where auth.uid() is not null and i.code = invite_code and i.expires_at > now()
  and b.owner_id <> auth.uid()
  and not exists (select 1 from public.invite_responses r where r.code = i.code and r.user_id = auth.uid())
  and not exists (select 1 from public.book_members m where m.book_id = b.id and m.user_id = auth.uid())
  and not exists (
    select 1 from public.book_member_removals r
    where r.book_id = b.id and r.user_id = auth.uid() and r.removed_at >= i.issued_at
  )
$$;

create or replace function public.respond_to_invite(invite_code text, accept_invite boolean) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare invitation record;
begin
  -- Serialize acceptance with membership changes for this book.
  perform 1 from public.books b join public.book_invites i on i.book_id = b.id
    where i.code = invite_code for update of b;
  select * into invitation from public.preview_invite(invite_code);
  if not found then raise exception 'Mã mời không còn hiệu lực hoặc đã được xử lý.'; end if;
  insert into public.invite_responses(code, user_id, accepted) values (invite_code, auth.uid(), accept_invite);
  if accept_invite then
    insert into public.book_members(book_id, user_id, role)
      values (invitation.book_id, auth.uid(), invitation.role)
      on conflict (book_id, user_id) do nothing;
  end if;
  return invitation.book_id;
end
$$;

revoke execute on function public.list_book_members(uuid), public.manage_book_member(uuid,uuid,text)
  from public, anon, authenticated;
grant execute on function public.list_book_members(uuid), public.manage_book_member(uuid,uuid,text)
  to authenticated;

commit;
