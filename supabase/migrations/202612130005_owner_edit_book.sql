begin;

grant update (title, description) on public.books to authenticated;

create policy books_update_owner on public.books
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

commit;
