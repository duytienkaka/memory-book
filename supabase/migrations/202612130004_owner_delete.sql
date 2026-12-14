begin;

grant delete on public.books, public.entries to authenticated;

create policy books_delete_owner on public.books
  for delete to authenticated using (owner_id = (select auth.uid()));

create policy entries_delete_owner on public.entries
  for delete to authenticated using (public.book_role(book_id) = 'owner');

commit;
