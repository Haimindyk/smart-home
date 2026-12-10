-- Test builds of the iPhone app, installable over the air from the site's /install page by the household admin.
--   * Each ad-hoc build made by the "Native iOS checks" workflow (a pull request into main) is uploaded by the
--     app-builds function, which accepts only a GitHub Actions identity token from this repository's workflow.
--   * The files live in a private bucket: no policy gives anon or authenticated users access. The function hands
--     the admin a short-lived signed link inside the install manifest.
--   * An ad-hoc build installs only on iPhones registered in the Apple developer account.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('app-builds', 'app-builds', false, 209715200, array['application/octet-stream'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create table if not exists public.app_test_builds (
  id uuid primary key default gen_random_uuid(),
  version text not null check (version ~ '^[0-9A-Za-z.\-]{1,20}$'),
  build text not null check (build ~ '^[0-9A-Za-z.\-]{1,20}$'),
  bundle_id text not null check (bundle_id ~ '^[A-Za-z0-9.\-]{1,200}$'),
  pr integer check (pr > 0),
  branch text check (char_length(branch) <= 200),
  sha text not null check (sha ~ '^[0-9a-f]{40}$'),
  title text check (char_length(title) <= 300),
  path text not null unique check (path ~ '^[0-9a-f-]{36}\.ipa$'),
  published boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists app_test_builds_published_idx on public.app_test_builds (published, created_at desc);
alter table public.app_test_builds enable row level security;
revoke all on public.app_test_builds from public, anon, authenticated;
grant all on public.app_test_builds to service_role;
