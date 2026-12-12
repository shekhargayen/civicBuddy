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
--      above 95%    EMERGENCY: checked on every photo upload and every
--                   saved survey, not only every 15 minutes; the backup is
--                   started at once, and again every 20 minutes while
--                   still above 95%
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

-- source: 'schedule' (every 15 minutes) or 'upload' (a photo or survey was
-- just saved; acts only above 95% and never slows or blocks the upload).
create or replace function public.storage_watch_run(source text)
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
  urgent boolean;
  wait interval := interval '2 hours';
begin
  select coalesce(sum((metadata->>'size')::bigint), 0) into used from storage.objects;
  pct := round(used * 100 / limit_bytes, 1);
  if source = 'upload' and pct <= 95 then
    return;   -- the usual case: nothing to do, no lock taken
  end if;

  if source = 'upload' then
    -- Many uploads at once: one of them is enough to act.
    select * into w from public.storage_watch where id = 1 for update skip locked;
  else
    select * into w from public.storage_watch where id = 1 for update;
  end if;
  if not found then
    return;
  end if;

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
        if w.request_kind like '%backup' then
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

  -- Nothing left to free last time: do not start (and email) again soon.
  urgent := exists (select 1 from public.backup_runs
                    where run_at > now() - interval '12 hours'
                      and status = 'failed' and message like 'URGENT%');
  if pct > 95 then
    wait := case when urgent then interval '12 hours' else interval '20 minutes' end;
    if w.backup_requested_at is null or w.backup_requested_at < now() - wait then
      kind := 'emergency backup';
    end if;
  elsif pct > 90 then
    if urgent then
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
      -- backup and frees space to below 70%, 80-90% it sends the warning.
      -- (pg_net sends the request right after this transaction commits.)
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
      w.last_result := 'Asked GitHub to start the ' || kind
        || case when source = 'upload' then ' (storage passed 95% during an upload)' else '' end;
      if kind like '%backup' then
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
revoke all on function public.storage_watch_run(text) from public, anon, authenticated;
grant execute on function public.storage_watch_run(text) to service_role;

-- The 15-minute check.
create or replace function public.storage_watch_tick()
returns void
language sql
security definer
set search_path = public
as $$ select public.storage_watch_run('schedule'); $$;
revoke all on function public.storage_watch_tick() from public, anon, authenticated;
grant execute on function public.storage_watch_tick() to service_role;

-- The instant check after uploads. Any error is swallowed: a surveyor's
-- upload must never fail because of the storage watch.
create or replace function public.storage_watch_on_upload()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  begin
    perform public.storage_watch_run('upload');
  exception when others then
    raise warning 'storage watch: %', sqlerrm;
  end;
  return null;
end;
$$;
revoke all on function public.storage_watch_on_upload() from public, anon, authenticated;

-- After every saved survey (the app uploads the photos first, then saves it).
drop trigger if exists civicbuddy_storage_watch on public.surveys;
create trigger civicbuddy_storage_watch
  after insert or update on public.surveys
  for each statement execute function public.storage_watch_on_upload();

-- After every uploaded photo, if Supabase allows triggers on storage.objects
-- (if not, the surveys trigger above and the 15-minute check still work).
do $$
begin
  drop trigger if exists civicbuddy_storage_watch on storage.objects;
  create trigger civicbuddy_storage_watch
    after insert on storage.objects
    for each statement execute function public.storage_watch_on_upload();
exception when insufficient_privilege then
  raise notice 'No permission for a trigger on storage.objects: using the surveys trigger only.';
end;
$$;

-- Every 15 minutes (same name again = the job is updated, not duplicated).
select cron.schedule('civicbuddy-storage-watch', '*/15 * * * *',
                     'select public.storage_watch_tick()');

-- 7. Egress watch: an estimate of this billing cycle's downloads (egress).
--    The free plan allows 5 GB per cycle; above it Supabase can block the
--    project (402 errors). Supabase does not report egress to code (no API,
--    and its logs carry no response sizes), so CivicBuddy counts the photo
--    downloads it makes itself: the app (from v1.8.30), the dashboard, the
--    data download page, the backup and the full export add their bytes
--    with egress_add(). Not counted: survey data, sign-in, and phones on
--    older app versions. An admin can correct the estimate from the
--    dashboard with the figure on Supabase's usage page.
--      below 80%    nothing
--      80% to 95%   warning email (once per cycle)
--      95% or more  low-data mode: the app, dashboard and data page show
--                   only thumbnails and photos already downloaded; full
--                   photos and photo ZIPs pause until the cycle resets;
--                   email (once per cycle)
--    Emails are sent by the backup workflow (mode "egress"), started like
--    the storage watch's backups (Vault secret "github_token").
--    Billing cycle day: 11 (first invoice 11 Oct 2026); change with
--      update public.egress_watch set cycle_day = <day> where id = 1;
--    Run this whole section again after any change; it is safe to repeat.
create table if not exists public.egress_counter (
  day date not null,              -- UTC day
  source text not null,           -- app | dashboard | data-page | backup | export
  bytes bigint not null default 0,
  primary key (day, source)
);
alter table public.egress_counter enable row level security;

create table if not exists public.egress_watch (
  id int primary key default 1 check (id = 1),   -- always one row
  cycle_day int not null default 11 check (cycle_day between 1 and 28),
  limit_bytes bigint not null default 5000000000, -- free plan: 5 GB
  checked_at timestamptz,
  cycle_start date,
  counted_bytes bigint,           -- counted by CivicBuddy this cycle
  used_bytes bigint,              -- estimate (counted, or corrected)
  egress_percent numeric,
  low_data boolean not null default false,
  calibrated_bytes bigint,        -- figure from Supabase's usage page
  calibrated_counted bigint,      -- counted_bytes when it was entered
  calibrated_at timestamptz,
  warned_cycle date,              -- 80% email sent for this cycle
  alerted_cycle date,             -- 95% email sent for this cycle
  request_id bigint,
  request_kind text,
  requested_at timestamptz,
  last_result text
);
alter table public.egress_watch enable row level security;
insert into public.egress_watch (id) values (1) on conflict (id) do nothing;

-- Called by the app, dashboard and data page (signed in) and by the backup
-- and export (service key) after downloading photos.
create or replace function public.egress_add(p_source text, p_bytes bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null and coalesce(auth.role(), '') <> 'service_role' then
    return;
  end if;
  if p_source not in ('app', 'dashboard', 'data-page', 'backup', 'export')
     or p_bytes is null or p_bytes <= 0 or p_bytes > 500000000 then
    return;
  end if;
  insert into public.egress_counter (day, source, bytes)
  values ((now() at time zone 'utc')::date, p_source, p_bytes)
  on conflict (day, source) do update
    set bytes = public.egress_counter.bytes + excluded.bytes;
end;
$$;
revoke all on function public.egress_add(text, bigint) from public, anon;
grant execute on function public.egress_add(text, bigint) to authenticated, service_role;

-- For the app, dashboard and data page: is low-data mode on, and until when?
create or replace function public.egress_status()
returns json
language sql
stable
security definer
set search_path = public
as $$
  select json_build_object(
    'low_data', low_data,
    'percent', egress_percent,
    'resets_on', (cycle_start + interval '1 month')::date)
  from public.egress_watch where id = 1;
$$;
revoke all on function public.egress_status() from public, anon;
grant execute on function public.egress_status() to authenticated, service_role;

create or replace function public.egress_watch_run()
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  w public.egress_watch%rowtype;
  today date := (now() at time zone 'utc')::date;
  cs date;
  counted bigint;
  used bigint;
  pct numeric;
  resp record;
  token text;
  kind text;
  answered boolean := false;   -- GitHub's answer was read in this run
begin
  select * into w from public.egress_watch where id = 1 for update;
  if not found then
    return;
  end if;

  -- Start of the current billing cycle.
  cs := make_date(extract(year from today)::int, extract(month from today)::int, w.cycle_day);
  if cs > today then
    cs := (cs - interval '1 month')::date;
  end if;

  select coalesce(sum(bytes), 0) into counted from public.egress_counter where day >= cs;
  if w.calibrated_at is not null and (w.calibrated_at at time zone 'utc')::date >= cs then
    used := w.calibrated_bytes + greatest(0, counted - coalesce(w.calibrated_counted, 0));
  else
    used := counted;
  end if;
  pct := round(used * 100.0 / w.limit_bytes, 1);

  -- GitHub's answer to the last request (204 = workflow started).
  if w.request_id is not null then
    select r.status_code, r.error_msg, r.content into resp
      from net._http_response r where r.id = w.request_id;
    if found then
      answered := true;
      if resp.status_code = 204 then
        w.last_result := 'GitHub started the ' || w.request_kind || ' email';
      else
        w.last_result := 'GitHub refused the ' || w.request_kind || ' email: '
          || coalesce(resp.status_code::text, 'no answer') || ' '
          || left(coalesce(resp.error_msg, resp.content, ''), 200);
        -- Not sent: try again on the next check.
        if w.request_kind = 'low-data' then
          w.alerted_cycle := null;
        else
          w.warned_cycle := null;
        end if;
      end if;
      w.request_id := null;
    elsif w.requested_at < now() - interval '1 hour' then
      w.last_result := 'No answer from GitHub for the ' || w.request_kind || ' email';
      w.request_id := null;
      answered := true;
    end if;
  end if;

  if pct >= 95 and w.alerted_cycle is distinct from cs then
    kind := 'low-data';
  elsif pct >= 80 and pct < 95 and w.warned_cycle is distinct from cs then
    kind := 'warning';
  end if;

  if kind is not null and w.request_id is null then
    select s.decrypted_secret into token
      from vault.decrypted_secrets s where s.name = 'github_token' limit 1;
    if coalesce(trim(token), '') = '' then
      w.last_result := 'Missing Vault secret github_token: cannot send the ' || kind || ' email';
    else
      w.request_id := net.http_post(
        url := 'https://api.github.com/repos/shekhargayen/civicBuddy/actions/workflows/backup.yml/dispatches',
        body := jsonb_build_object('ref', 'main',
                  'inputs', jsonb_build_object('mode', 'egress', 'dry_run', 'false')),
        headers := jsonb_build_object(
          'Authorization', 'Bearer ' || trim(token),
          'Accept', 'application/vnd.github+json',
          'X-GitHub-Api-Version', '2022-11-28',
          'User-Agent', 'civicbuddy-egress-watch',
          'Content-Type', 'application/json'),
        timeout_milliseconds := 20000);
      w.request_kind := kind;
      w.requested_at := now();
      w.last_result := 'Asked GitHub to send the ' || kind || ' email';
      if kind = 'low-data' then
        w.alerted_cycle := cs;
      else
        w.warned_cycle := cs;
      end if;
    end if;
  elsif kind is null and w.request_id is null and not answered then
    w.last_result := case when pct >= 95 then 'Low-data mode on'
                          when pct >= 80 then 'Above 80%, warning already sent'
                          else 'Below 80%, nothing to do' end;
  end if;

  update public.egress_watch set
    checked_at = now(),
    cycle_start = cs,
    counted_bytes = counted,
    used_bytes = used,
    egress_percent = pct,
    low_data = pct >= 95,
    warned_cycle = w.warned_cycle,
    alerted_cycle = w.alerted_cycle,
    request_id = w.request_id,
    request_kind = w.request_kind,
    requested_at = w.requested_at,
    last_result = coalesce(w.last_result, 'Below 80%, nothing to do')
  where id = 1;

  -- Keep about three cycles of daily counts.
  delete from public.egress_counter where day < cs - 100;
end;
$$;
revoke all on function public.egress_watch_run() from public, anon, authenticated;
grant execute on function public.egress_watch_run() to service_role;

-- The dashboard's "Correct" button: the figure Supabase's usage page shows
-- (in bytes) replaces the estimate for the rest of this cycle.
create or replace function public.egress_calibrate(p_bytes bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  w public.egress_watch%rowtype;
  today date := (now() at time zone 'utc')::date;
  cs date;
  counted bigint;
begin
  if p_bytes is null or p_bytes < 0 then
    raise exception 'Enter the egress shown by Supabase';
  end if;
  select * into w from public.egress_watch where id = 1;
  cs := make_date(extract(year from today)::int, extract(month from today)::int, w.cycle_day);
  if cs > today then
    cs := (cs - interval '1 month')::date;
  end if;
  select coalesce(sum(bytes), 0) into counted from public.egress_counter where day >= cs;
  update public.egress_watch
    set calibrated_bytes = p_bytes, calibrated_counted = counted, calibrated_at = now()
  where id = 1;
  perform public.egress_watch_run();
end;
$$;
revoke all on function public.egress_calibrate(bigint) from public, anon, authenticated;
grant execute on function public.egress_calibrate(bigint) to service_role;

-- Every 15 minutes, between the storage checks.
select cron.schedule('civicbuddy-egress-watch', '7,22,37,52 * * * *',
                     'select public.egress_watch_run()');
