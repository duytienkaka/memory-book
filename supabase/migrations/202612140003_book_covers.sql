begin;

alter table public.books
  add column cover_color text check (cover_color in ('fern', 'peach', 'lake', 'lilac', 'ochre', 'cocoa')),
  add column cover_path text check (
    cover_path like id::text || '/%'
    and cover_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$'
  );

grant update (cover_color, cover_path) on public.books to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('book-covers', 'book-covers', false, 262144, array['image/jpeg'])
on conflict (id) do nothing;

create policy book_cover_read on storage.objects for select to authenticated using (
  bucket_id = 'book-covers' and (
    owner_id = (select auth.uid())::text
    or exists (select 1 from public.books b where b.cover_path = name and public.book_role(b.id) is not null)
  )
);

create policy book_cover_upload on storage.objects for insert to authenticated with check (
  bucket_id = 'book-covers'
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.jpg$'
  and public.book_role(case when (storage.foldername(name))[1] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then (storage.foldername(name))[1]::uuid end) = 'owner'
);

create policy book_cover_cleanup on storage.objects for delete to authenticated using (
  bucket_id = 'book-covers'
  and owner_id = (select auth.uid())::text
  and not exists (select 1 from public.books b where b.cover_path = name)
);

commit;
