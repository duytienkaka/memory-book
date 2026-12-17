begin;

-- Keep Drive IDs reserved before making Google calls so a retry reuses the
-- original request, even if Google created the folder before a timeout.
create table public.drive_home_folders (
  owner_id uuid primary key,
  account text not null,
  folder_id text not null,
  foreign key (owner_id, account) references public.drive_connections(user_id, account) on delete cascade
);

create table public.drive_book_folder_requests (
  book_id uuid primary key references public.books on delete cascade,
  parent_id text not null,
  folder_id text not null
);

alter table public.drive_home_folders enable row level security;
alter table public.drive_book_folder_requests enable row level security;
revoke all on public.drive_home_folders, public.drive_book_folder_requests from public, anon, authenticated;
grant select, insert on public.drive_home_folders, public.drive_book_folder_requests to service_role;

commit;
