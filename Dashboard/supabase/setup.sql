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

-- 6. Storage watch: Supabase checks its own storage every 15 minutes.
--    GitHub's schedule is best-effort: from 30 Nov 2026 it ran the "every
--    6 hours" storage check about once a day, hours late. So the clock now
--    lives here (pg_cron) and GitHub is only asked to start the backup
--    workflow when it is needed (pg_net; a started workflow runs at once):
--      below 80%    nothing
--      80% to 90%   start a storage check once a day; it fails on purpose,
--                   so GitHub emails the warning
--      above 90%    start the backup now (it frees space down to 70%);
--                   again every 2 hours while still above 90%
--                   (every 12 hours after an URGENT failure)
--    Needs the Vault secret "github_token" (BackUp/README.md, section 1).
--    Run this whole section again after any change; it is safe to repeat.
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

create table if not exists public.storage_watch (
  id int primary key default 1 check (id = 1),   -- always one row
  checked_at timestamptz,
  used_mb numeric,
  storage_percent numeric,
  backup_requested_at timestamptz,
  warning_requested_on date,
  request_id bigint,            -- pg_net request still waiting for GitHub
  request_kind text,            -- backup | warning
  requested_at timestamptz,
  last_result text
);
alter table public.storage_watch enable row level security;
insert into public.storage_watch (id) values (1) on conflict (id) do nothing;

create or replace function public.storage_watch_tick()
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  limit_bytes constant numeric := 1000000000;  -- 1 GB free plan, same as backup.py
  used numeric;
  pct numeric;
  w public.storage_watch%rowtype;
  resp record;
  token text;
  kind text;
  wait interval := interval '2 hours';
begin
  select coalesce(sum((metadata->>'size')::bigint), 0) into used from storage.objects;
  pct := round(used * 100 / limit_bytes, 1);
  select * into w from public.storage_watch where id = 1 for update;

  -- GitHub's answer to the last request (204 = workflow started).
  if w.request_id is not null then
    select r.status_code, r.error_msg, r.content into resp
      from net._http_response r where r.id = w.request_id;
    if found then
      if resp.status_code = 204 then
        w.last_result := 'GitHub started the ' || w.request_kind;
      else
        w.last_result := 'GitHub refused the ' || w.request_kind || ': '
          || coalesce(resp.status_code::text, 'no answer') || ' '
          || left(coalesce(resp.error_msg, resp.content, ''), 200);
        -- Not started: try again on the next check.
        if w.request_kind = 'backup' then
          w.backup_requested_at := null;
        else
          w.warning_requested_on := null;
        end if;
      end if;
      w.request_id := null;
    elsif w.requested_at < now() - interval '1 hour' then
      w.last_result := 'No answer from GitHub for the ' || w.request_kind;
      w.request_id := null;
    end if;
  end if;

  if pct > 90 then
    -- Nothing left to free last time: do not start (and email) every 2 hours.
    if exists (select 1 from public.backup_runs
               where run_at > now() - interval '12 hours'
                 and status = 'failed' and message like 'URGENT%') then
      wait := interval '12 hours';
    end if;
    if w.backup_requested_at is null or w.backup_requested_at < now() - wait then
      kind := 'backup';
    end if;
  elsif pct > 80 then
    -- backup.py also warns at most once per UTC day.
    if w.warning_requested_on is distinct from (now() at time zone 'utc')::date then
      kind := 'warning';
    end if;
  end if;

  if kind is not null and w.request_id is null then
    select s.decrypted_secret into token
      from vault.decrypted_secrets s where s.name = 'github_token' limit 1;
    if coalesce(trim(token), '') = '' then
      w.last_result := 'Missing Vault secret github_token: cannot start the ' || kind;
    else
      -- mode=check: backup.py measures again; above 90% it runs the full
      -- backup and frees space, 80-90% it sends the warning.
      w.request_id := net.http_post(
        url := 'https://api.github.com/repos/shekhargayen/civicBuddy/actions/workflows/backup.yml/dispatches',
        body := jsonb_build_object('ref', 'main',
                  'inputs', jsonb_build_object('mode', 'check', 'dry_run', 'false')),
        headers := jsonb_build_object(
          'Authorization', 'Bearer ' || trim(token),
          'Accept', 'application/vnd.github+json',
          'X-GitHub-Api-Version', '2022-11-28',
          'User-Agent', 'civicbuddy-storage-watch',
          'Content-Type', 'application/json'),
        timeout_milliseconds := 20000);
      w.request_kind := kind;
      w.requested_at := now();
      w.last_result := 'Asked GitHub to start the ' || kind;
      if kind = 'backup' then
        w.backup_requested_at := now();
      else
        w.warning_requested_on := (now() at time zone 'utc')::date;
      end if;
    end if;
  end if;

  update public.storage_watch set
    checked_at = now(),
    used_mb = round(used / 1000000, 1),
    storage_percent = pct,
    backup_requested_at = w.backup_requested_at,
    warning_requested_on = w.warning_requested_on,
    request_id = w.request_id,
    request_kind = w.request_kind,
    requested_at = w.requested_at,
    last_result = w.last_result
  where id = 1;
end;
$$;
revoke all on function public.storage_watch_tick() from public, anon, authenticated;
grant execute on function public.storage_watch_tick() to service_role;

-- Every 15 minutes (same name again = the job is updated, not duplicated).
select cron.schedule('civicbuddy-storage-watch', '*/15 * * * *',
                     'select public.storage_watch_tick()');
