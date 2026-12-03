-- CivicBuddy Dashboard: run once in Supabase -> SQL Editor.

-- 1. One row per backup / storage-check run (written by BackUp/backup.py
--    with the service-role key). No policies: only the service role and the
--    dashboard's admin function can read it.
create table if not exists public.backup_runs (
  id bigint generated always as identity primary key,
  run_at timestamptz not null default now(),
  mode text,              -- weekly | check
  trigger text,           -- weekly | storage-check
  dry_run boolean default false,
  status text,            -- success | warning | failed
  message text,
  surveys int,
  photos int,
  photos_copied_mb numeric,
  storage_used_mb numeric,
  storage_percent numeric,
  after_freeing_mb numeric,
  drive_folder text,
  github_run_id text
);
alter table public.backup_runs enable row level security;

-- 2. Storage used per bucket, for the storage gauge (service role only).
create or replace function public.storage_usage()
returns table (bucket text, files bigint, bytes bigint)
language sql
stable
security definer
set search_path = public, storage
as $$
  select bucket_id, count(*), coalesce(sum((metadata->>'size')::bigint), 0)
  from storage.objects
  group by bucket_id;
$$;
revoke all on function public.storage_usage() from public, anon, authenticated;
grant execute on function public.storage_usage() to service_role;

-- 3. Extra dashboard admins added from the dashboard's Admins section
--    (owners in the ADMIN_EMAILS secret are always admins). Service role only.
create table if not exists public.dashboard_admins (
  email text primary key,
  added_by text,
  added_at timestamptz not null default now()
);
alter table public.dashboard_admins enable row level security;

-- 4. Roles for added users: admin (everything) or viewer (Map, Photos,
--    Releases; read-only).
alter table public.dashboard_admins
  add column if not exists role text not null default 'admin'
  check (role in ('admin', 'viewer'));

-- 5. Full exports with ORIGINAL photos (built by .github/workflows/export.yml
--    from the Google Drive backup). Admins only, through the admin function;
--    no policies, so only the service role can read or write it.
create table if not exists public.data_exports (
  id uuid primary key default gen_random_uuid(),
  requested_by text,
  status text not null default 'queued',   -- queued | running | ready | failed
  message text,
  link text,          -- direct download
  view_link text,     -- Google Drive page
  size_mb numeric,
  surveys int,
  photos int,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.data_exports enable row level security;
