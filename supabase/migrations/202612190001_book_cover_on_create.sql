begin;

-- The Android create form includes the selected cover with the new book.
-- The existing insert policy still requires the signed-in user to own the book.
grant insert (cover_color) on public.books to authenticated;

commit;
