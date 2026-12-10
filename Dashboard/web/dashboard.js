// CivicBuddy Dashboard. Everything goes through the "admin" Supabase Edge
// Function, which only answers listed admin emails.

const SUPABASE_URL = 'https://cloibccvjophbgybklut.supabase.co';
const SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_2MGV36gT3YY6aLlnFpBqQA_oe6ZE2fJ';
const REPO_URL = 'https://github.com/shekhargayen/civicBuddy';

const client = supabase.createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY);
const $ = (id) => document.getElementById(id);
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

let data = null;
let surveys = [];
let pollTimer = null;

// ------------------------------------------------------------ helpers

async function api(action, body = {}) {
  const { data: res, error } = await client.functions.invoke('admin', { body: { action, ...body } });
  if (error) {
    let msg = error.message;
    try { msg = (await error.context.json()).error || msg; } catch { /* keep */ }
    throw new Error(msg);
  }
  return res;
}

function toast(text, ms = 3500) {
  const t = $('toast');
  t.textContent = text;
  t.hidden = false;
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => { t.hidden = true; }, ms);
}

function ago(iso) {
  if (!iso) return '—';
  const s = (Date.now() - new Date(iso)) / 1000;
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} d ago`;
}

function when(iso) {
  if (!iso) return '—';
  return new Date(iso).toLocaleString(undefined, { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' });
}

function duration(a, b) {
  if (!a || !b) return '';
  const s = Math.max(0, (new Date(b) - new Date(a)) / 1000);
  return s < 60 ? `${Math.round(s)}s` : `${Math.floor(s / 60)}m ${Math.round(s % 60)}s`;
}

// GitHub status/conclusion -> icon class + symbol
function state(status, conclusion) {
  if (status && status !== 'completed') return ['info', '●'];
  return {
    success: ['ok', '✓'], failure: ['bad', '✕'], cancelled: ['idle', '⊘'],
    skipped: ['idle', '–'], warning: ['warn', '!'],
  }[conclusion] ?? ['idle', '–'];
}

// Supabase's storage watch (setup.sql section 6) runs at every quarter hour.
function nextStorageCheck() {
  const n = new Date();
  n.setUTCSeconds(0, 0);
  n.setUTCMinutes(Math.floor(n.getUTCMinutes() / 15) * 15 + 15);
  return n;
}

function nextCheckText() {
  const n = nextStorageCheck();
  const mins = Math.max(1, Math.ceil((n - Date.now()) / 6e4));
  const at = n.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  return `in ${mins} min (${at}) · every 15 minutes`;
}

// [dot class, text] for the storage watch.
function watchInfo(w, err) {
  if (!w) return ['bad', err ? 'Not set up: run section 6 of setup.sql' : 'Has never run'];
  if (!w.checked_at) return ['warn', 'Waiting for the first check'];
  const mins = (Date.now() - new Date(w.checked_at)) / 6e4;
  const broken = /refused|Missing|No answer/.test(w.last_result || '');
  const result = w.last_result ? ` · ${w.last_result}${w.requested_at ? ` ${ago(w.requested_at)}` : ''}` : '';
  if (mins > 40) return ['bad', `Stopped: last check ${ago(w.checked_at)}`];
  return [broken ? 'bad' : 'ok', `Checked ${ago(w.checked_at)} · ${w.storage_percent}%${result}`];
}

function nextSunday() {
  // Sunday 02:00 IST = Saturday 20:30 UTC.
  const d = new Date();
  const n = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate(), 20, 30));
  n.setUTCDate(n.getUTCDate() + ((6 - n.getUTCDay() + 7) % 7));
  if (n <= d) n.setUTCDate(n.getUTCDate() + 7);
  return n;
}

// ------------------------------------------------------------ tabs

const titles = { overview: 'Overview', releases: 'Releases', backups: 'Backup & checks', surveys: 'Surveys', map: 'Survey map', photos: 'Photos', users: 'Users', workflows: 'Workflows', admins: 'Access' };

// Tabs a viewer may open; admins and owners see all.
const VIEWER_TABS = ['map', 'photos', 'releases'];
let role = 'admin';
const canSee = (name) => role !== 'viewer' || VIEWER_TABS.includes(name);

function showTab(name) {
  if (!titles[name] || !canSee(name)) name = role === 'viewer' ? 'map' : 'overview';
  for (const t of Object.keys(titles)) $(`tab-${t}`).hidden = t !== name;
  document.querySelectorAll('.side nav a').forEach((a) => a.classList.toggle('active', a.dataset.tab === name));
  $('page-title').textContent = titles[name];
  if (name === 'surveys' && !surveys.length) loadSurveys();
  if (name === 'users') loadUsers();
  if (name === 'admins') loadAdmins();
  if (name === 'map') loadMap();
  if (name === 'photos') loadPhotos();
  if (name === 'workflows') loadWorkflows();
  if (name === 'backups') initFullExport();
  if (name === 'releases' && !changelog) loadChangelog();
}

// Each section has its own address (#map, #photos, …); the browser's Back
// and Forward buttons move between sections instead of leaving the dashboard.
function goTo(name) {
  if (location.hash.slice(1) !== name) history.pushState(null, '', `#${name}`);
  showTab(name);
  window.scrollTo({ top: 0, behavior: 'smooth' });
}

document.querySelectorAll('[data-tab]').forEach((a) => a.addEventListener('click', (e) => {
  e.preventDefault();
  goTo(a.dataset.tab);
}));

window.addEventListener('popstate', () => {
  if (!$('shell').hidden) showTab(location.hash.slice(1));
});

// ------------------------------------------------------------ egress

// Estimate of this billing cycle's downloads (Supabase egress; free plan
// 5 GB), counted by CivicBuddy itself (setup.sql section 7). At 95%
// low-data mode is on: only thumbnails and photos already downloaded.
let lowData = false;
let lowDataUntil = '';

const SOURCE_NAMES = { app: 'app', dashboard: 'dashboard', 'data-page': 'data page', backup: 'backup', export: 'full export' };
const gbText = (bytes) => (Number(bytes || 0) / 1e9).toFixed(2);
let egressStatus = null;   // from egress_status(), for viewers of an older Edge Function

// The egress gauge on the Overview, like the storage gauge.
function renderEgress() {
  const e = data?.egress;
  let pct = null;
  let detail = '';
  if (e?.checked_at) {
    pct = Number(e.egress_percent || 0);
    $('egress-gb').textContent = `${gbText(e.used_bytes)} of ${(Number(e.limit_bytes) / 1e9).toFixed(0)} GB`;
    const corrected = e.calibrated_at && e.cycle_start && e.calibrated_at.slice(0, 10) >= e.cycle_start;
    const sources = Object.entries(data.egressSources || {}).filter(([, b]) => b > 0)
      .sort((x, y) => y[1] - x[1]).map(([k, b]) => `${SOURCE_NAMES[k] || k} ${gbText(b)} GB`).join(' · ');
    detail = `This billing cycle: ${cycleRange(e.cycle_start)}. `
      + (corrected
        ? `Set to Supabase's figure ${when(e.calibrated_at)}, plus downloads since. `
        : "Estimate: photo downloads counted by CivicBuddy; Supabase's usage page has the exact figure. ")
      + (sources ? `Counted: ${sources}. ` : 'Nothing counted yet this cycle. ')
      + `Checked ${ago(e.checked_at)}.`;
  } else if (egressStatus && egressStatus.percent != null) {
    pct = Number(egressStatus.percent);
    $('egress-gb').textContent = 'of 5 GB';
    detail = 'Deploy the admin Edge Function again to see GB, sources and the correct button.';
  } else if (data?.egressError) {
    detail = 'Not set up: run section 7 of setup.sql.';
  } else {
    detail = e === null ? 'Waiting for the first check (every 15 minutes).' : 'Deploy the admin Edge Function again to see this.';
  }
  const level = pct == null ? 'idle' : (e?.low_data || egressStatus?.low_data || pct >= 95) ? 'bad' : pct >= 80 ? 'warn' : 'ok';
  const arc = $('egress-arc');
  arc.style.stroke = pct == null ? 'var(--line)' : `var(--${level})`;
  arc.style.strokeDashoffset = String(314.16 * (1 - Math.min(pct ?? 0, 100) / 100));
  $('egress-pct').textContent = pct == null ? '–' : `${pct.toFixed(1)}%`;
  if (pct == null) $('egress-gb').textContent = '';
  $('egress-pill').className = `pill ${level === 'idle' ? '' : level}`;
  $('egress-pill').textContent = { ok: 'Normal', warn: 'Warning', bad: 'Low-data mode', idle: 'Not available' }[level];
  $('egress-detail').textContent = detail;
  $('egress-fix').hidden = !e?.checked_at;
}

function cycleRange(start) {
  if (!start) return '';
  const a = new Date(`${start}T00:00:00Z`);
  const b = new Date(a);
  b.setUTCMonth(b.getUTCMonth() + 1);
  b.setUTCDate(b.getUTCDate() - 1);
  const f = (d) => d.toLocaleDateString(undefined, { day: 'numeric', month: 'short', timeZone: 'UTC' });
  return `${f(a)} – ${f(b)}`;
}

async function refreshEgressStatus() {
  try {
    const { data: st, error } = await client.rpc('egress_status');
    if (error || !st) return;
    egressStatus = st;
    lowData = !!st.low_data;
    lowDataUntil = st.resets_on ? new Date(`${st.resets_on}T00:00:00Z`).toLocaleDateString(undefined, { day: 'numeric', month: 'short', timeZone: 'UTC' }) : '';
  } catch { /* not set up yet */ }
  if (role !== 'viewer' && data) renderEgress();
}

// Photo bytes this page downloaded from Supabase, sent every 15 seconds.
let egressPending = 0;
let egressTimer = null;
function countEgress(bytes) {
  egressPending += bytes;
  if (!egressTimer) egressTimer = setTimeout(flushEgress, 15000);
}
async function flushEgress() {
  clearTimeout(egressTimer);
  egressTimer = null;
  const bytes = egressPending;
  egressPending = 0;
  if (bytes > 0) {
    try { await client.rpc('egress_add', { p_source: 'dashboard', p_bytes: bytes }); } catch { /* best effort */ }
  }
}
document.addEventListener('visibilitychange', () => { if (document.hidden) flushEgress(); });

$('egress-fix').addEventListener('click', async () => {
  const answer = prompt("Egress shown on Supabase's usage page, in GB (for example 2.35).\nIt replaces CivicBuddy's estimate for the rest of this billing cycle.");
  if (answer == null || answer.trim() === '') return;
  const gb = Number(answer.replace(',', '.'));
  if (!Number.isFinite(gb) || gb < 0) { toast('Enter a number of GB, for example 2.35.'); return; }
  try {
    data.egress = await api('setEgressUsage', { gb });
    renderOverview();
    await refreshEgressStatus();
    toast(`Downloads this month set to ${gb} GB.`);
  } catch (err) { toast(err.message); }
});

// ------------------------------------------------------------ render

function renderOverview() {
  const { totals, storage, releases, backupRuns, backupWorkflow, releaseWorkflow } = data;
  const latest = releases[0];
  const pct = storage.usedMb / storage.limitMb * 100;
  const lastBackup = backupRuns.find((r) => r.mode === 'weekly' && !r.dry_run);

  $('kpis').innerHTML = [
    ['Latest version', latest?.tag ?? '—', latest ? ago(latest.published_at) : '', 'releases'],
    ['Surveys', totals.surveys, `${totals.surveyors} surveyors`, 'surveys'],
    ['Points', totals.points, `${totals.interviews} interviews · map`, 'map'],
    ['Photos', totals.photos, `${totals.landmarks} landmark photos`, 'photos'],
    ['Users', totals.users, 'signed up', 'users'],
    ['Storage', `${Math.round(pct)}%`, `${storage.usedMb} / ${storage.limitMb} MB`, 'backups'],
  ].map(([k, v, s, to]) => `<div class="card kpi" data-goto="${to}" role="button" tabindex="0" title="Open ${esc(titles[to])}">
      <small>${esc(k)}</small><b>${esc(v)}</b><em>${esc(s)}</em></div>`).join('');
  $('kpis').querySelectorAll('[data-goto]').forEach((c) => {
    c.addEventListener('click', () => goTo(c.dataset.goto));
    c.addEventListener('keydown', (e) => { if (e.key === 'Enter') goTo(c.dataset.goto); });
  });

  // Gauge
  const arc = $('gauge-arc');
  const level = pct > 90 ? 'bad' : pct > 80 ? 'warn' : 'ok';
  arc.style.stroke = `var(--${level})`;
  arc.style.strokeDashoffset = String(314.16 * (1 - Math.min(pct, 100) / 100));
  $('gauge-pct').textContent = `${pct.toFixed(1)}%`;
  $('gauge-mb').textContent = `${storage.usedMb} of ${storage.limitMb} MB`;
  $('storage-pill').className = `pill ${level}`;
  $('storage-pill').textContent = { ok: 'Normal', warn: 'Warning', bad: 'Above 90%' }[level];
  $('buckets').textContent = storage.error
    ? `Storage details unavailable: ${storage.error}`
    : storage.buckets.map((b) => `${b.bucket}: ${b.files} files, ${(b.bytes / 1e6).toFixed(1)} MB`).join(' · ');

  // Health
  const lastJob = backupWorkflow[0];
  const [watchCls, watchText] = watchInfo(data.watch, data.watchError);
  const lastBuild = releaseWorkflow[0];
  const health = [
    lastBuild && ['Last app build', state(lastBuild.status, lastBuild.conclusion)[0], `${lastBuild.conclusion ?? lastBuild.status} · ${ago(lastBuild.created_at)}`],
    ['Storage watch', watchCls, watchText],
    ['Next storage check', 'info', nextCheckText(), 'next-check'],
    lastJob && ['Last backup job', state(lastJob.status, lastJob.conclusion)[0], `${lastJob.conclusion ?? lastJob.status} · ${ago(lastJob.created_at)}`],
    ['Next weekly backup', 'info', when(nextSunday().toISOString())],
  ].filter(Boolean);
  $('health').innerHTML = health.map(([name, cls, text, id]) =>
    `<li><i class="dot ${cls}"></i><b>${esc(name)}</b><small${id ? ` id="${id}"` : ''}>${esc(text)}</small></li>`).join('');
  renderEgress();

  $('latest-release').innerHTML = latest
    ? `<div class="rel-mini"><b style="font-size:20px">${esc(latest.tag)}</b>
       <p class="muted small">Published ${when(latest.published_at)} · ${latest.downloads} APK downloads</p>
       <a class="link" href="${esc(latest.url)}" target="_blank" rel="noopener">Open on GitHub →</a></div>`
    : '<p class="empty">No releases yet.</p>';

  const recent = backupRuns.slice(0, 5);
  $('recent-backups').innerHTML = data.backupRunsError
    ? `<p class="empty">Run the dashboard SQL setup first (${esc(data.backupRunsError)}).</p>`
    : recent.length
      ? `<div class="health">${recent.map((r) => `<li><i class="dot ${r.status === 'success' ? 'ok' : r.status === 'warning' ? 'warn' : 'bad'}"></i>
          <b>${r.mode === 'weekly' ? 'Full backup' : 'Storage check'}${r.dry_run ? ' (dry run)' : ''}</b>
          <small>${esc(r.status)} · ${ago(r.run_at)}</small></li>`).join('')}</div>`
      : '<p class="empty">No backup reports yet; they appear after the next run.</p>';
  if (lastBackup) $('updated').textContent += ` · last full backup ${ago(lastBackup.run_at)}`;
}

// Live jobs: checks GitHub every few seconds (faster while something runs),
// so a push, release or backup shows up without reloading the page.
let liveKey = null;
let liveTimer = null;
let liveCount = 0;
function renderLive(live) {
  if (!live) live = [...(data?.backupWorkflow || []), ...(data?.releaseWorkflow || [])].filter((r) => r.status !== 'completed');
  const key = live.map((r) => `${r.id}:${r.status}`).sort().join(',');
  if (key === liveKey) return;
  liveKey = key;
  liveJobs = live.length;
  updateLiveCard();
  if (!live.length) { $('live-runs').innerHTML = ''; return; }
  runList($('live-runs'), live);
  $('live-runs').querySelectorAll('.run').forEach((el) => {
    const run = live.find((r) => String(r.id) === el.dataset.run);
    el.dataset.tracked = '1';
    el.querySelector('.run-head').insertAdjacentHTML('afterend',
      `<div class="live-progress">${liveBar(run, [], null)}</div>`);
    const box = el.querySelector('.steps');
    box.hidden = false;
    box.innerHTML = '<div class="step muted">Loading steps…</div>';
    trackLive(el, run);
  });
}

// Live card visibility and count: GitHub jobs + the Supabase storage check.
let liveJobs = 0;
let watchLive = false;
function updateLiveCard() {
  const n = liveJobs + (watchLive ? 1 : 0);
  $('live-card').hidden = !n;
  $('live-count').textContent = `${n} running`;
}

// Supabase's storage check (every quarter hour) as a live job: it appears
// when the check is due, follows it until Supabase records the result, shows
// the result for 20 seconds and goes away. The check itself takes
// milliseconds; most of the bar is the wait for Supabase's scheduler.
let watchTimer = null;
function scheduleWatchLive() {
  clearTimeout(watchTimer);
  const due = nextStorageCheck();
  watchTimer = setTimeout(() => { runWatchLive(due); scheduleWatchLive(); }, due - Date.now() + 500);
}

function watchItem(icon, title, sub, pct, label, done) {
  const [cls, sym] = icon;
  $('live-watch').innerHTML = `<div class="run"><div class="run-head" style="cursor:default">
      <span class="run-icon ${cls}">${sym}</span>
      <div class="run-title"><b>${esc(title)}</b><small>${esc(sub)}</small></div></div>
    <div class="live-progress"><div class="wf-progress"><div class="wf-bar ${done ? cls : 'info live'}"><i style="width:${pct}%"></i></div><b>${pct}%</b></div>
    <div class="muted small">${esc(label)}</div></div></div>`;
}

async function runWatchLive(due) {
  if (document.hidden || $('shell').hidden || watchLive) return;
  watchLive = true;
  updateLiveCard();
  const at = due.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  const title = 'Storage check (Supabase)';
  const sub = `scheduled · ${at} · every 15 minutes`;
  const since = due.getTime() - 2000;
  let w = null;
  for (let i = 0; i < 20 && !w; i++) {         // up to about 40 seconds
    watchItem(state('in_progress'), title, sub, Math.min(85, 10 + i * 8),
      i < 2 ? 'Waiting for Supabase to start the check…' : 'Measuring storage in Supabase…', false);
    try {
      const r = await api('watch');
      if (r?.checked_at && new Date(r.checked_at).getTime() >= since) w = r;
    } catch { /* try again */ }
    if (!w) await sleep(2000);
  }
  if (w) {
    const pct = Number(w.storage_percent);
    const acted = w.requested_at && new Date(w.requested_at).getTime() >= since;
    const broken = /refused|Missing|No answer/.test(w.last_result || '');
    const what = acted ? w.last_result
      : broken ? w.last_result
      : pct <= 80 ? 'below 80%, nothing to do'
      : pct <= 90 ? 'warning already sent today'
      : 'backup already started recently';
    const icon = broken ? ['bad', '✕'] : pct > 90 ? ['warn', '!'] : ['ok', '✓'];
    watchItem(icon, title, sub, 100, `${pct}% used (${w.used_mb} MB) · ${what}`, true);
    // Health rows (Storage watch, Next storage check) show the new check.
    if (role !== 'viewer' && data) { data.watch = { ...(data.watch || {}), ...w }; renderOverview(); }
  } else {
    watchItem(['bad', '✕'], title, sub, 100, 'No result from Supabase: the storage watch may have stopped', true);
  }
  await sleep(20000);
  $('live-watch').innerHTML = '';
  watchLive = false;
  updateLiveCard();
}

// Time-based progress: each job and step weighs what it took in the last
// successful run of the same workflow; the running step creeps forward on
// its own and never reaches 100% before it really finishes.
const liveEstimates = {};   // run id -> promise of { steps, jobs, total } or null
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function liveProgress(run, jobs, est) {
  if (run.status === 'queued' || run.status === 'waiting' || !jobs.length) return { pct: 0, left: est?.total ?? null };
  const now = Date.now();
  let total = 0, done = 0;
  for (const j of jobs) {
    if (!j.steps?.length) {                       // job not started yet
      const w = est?.jobs?.[j.name] ?? 60;
      total += w;
      if (j.status === 'completed') done += w;
      continue;
    }
    for (const st of j.steps) {
      const w = Math.max(1, est?.steps?.[`${j.name}/${st.name}`] ?? 20);
      total += w;
      if (st.status === 'completed') done += w;
      else if (st.status === 'in_progress' && st.started_at) {
        const t = (now - new Date(st.started_at)) / 1000;
        // On time up to 90% of its usual length, then creeps (never past 99%).
        done += t <= 0.9 * w ? t : w * (0.9 + 0.09 * (1 - Math.exp(-(t - 0.9 * w) / w)));
      }
    }
  }
  const pct = total ? Math.min(99, Math.max(1, Math.round(done / total * 100))) : 1;
  return { pct, left: est ? Math.max(0, total - done) : null };
}

function liveBar(run, jobs, est) {
  const { pct, left } = liveProgress(run, jobs, est);
  const current = jobs.flatMap((j) => j.steps || []).find((x) => x.status === 'in_progress');
  const label = run.status === 'queued' || run.status === 'waiting'
    ? 'Waiting for GitHub to start it…'
    : current ? current.name : 'Starting…';
  const eta = left == null ? '' : left < 60 ? ' · less than a minute left' : ` · about ${Math.round(left / 60)} min left`;
  return `<div class="wf-progress"><div class="wf-bar info live"><i style="width:${pct}%"></i></div><b>${pct}%</b></div>
    <div class="muted small">${esc(label)}${run.status === 'in_progress' ? esc(eta) : ''}</div>`;
}

async function trackLive(el, run) {
  if (!(run.id in liveEstimates)) liveEstimates[run.id] = api('runEstimate', { runId: run.id }).catch(() => null);
  const est = await liveEstimates[run.id];
  while (el.isConnected) {
    try {
      const jobs = await api('runJobs', { runId: run.id });
      if (!el.isConnected) return;
      const started = jobs.some((j) => j.status !== 'queued');
      const status = run.status === 'in_progress' || started ? 'in_progress' : run.status;
      el.querySelector('.live-progress').innerHTML = liveBar({ ...run, status }, jobs, est);
      const box = el.querySelector('.steps');
      if (!box.hidden) box.innerHTML = stepsHtml(jobs);
      if (jobs.length && jobs.every((j) => j.status === 'completed')) {
        el.querySelector('.live-progress').innerHTML =
          `<div class="wf-progress"><div class="wf-bar ok"><i style="width:100%"></i></div><b>100%</b></div><div class="muted small">Finished</div>`;
        return;
      }
    } catch { /* try again */ }
    await sleep(4000);
  }
}

async function pollLive() {
  clearTimeout(liveTimer);
  if (!document.hidden && !$('shell').hidden) {
    try {
      const live = await api('live');
      renderLive(live);
      // A job just finished: refresh the rest of the page.
      if (live.length < liveCount) { load(); if (!$('tab-workflows').hidden) loadWorkflows(); }
      // A job just started: show it on the Workflows page too.
      if (live.length > liveCount && !$('tab-workflows').hidden) loadWorkflows();
      liveCount = live.length;
    } catch { /* try again next time */ }
  }
  liveTimer = setTimeout(pollLive, liveCount ? 5000 : 15000);
}
document.addEventListener('visibilitychange', () => { if (!document.hidden) pollLive(); });

// Keep "Next storage check" counting down without reloading.
setInterval(() => { const el = $('next-check'); if (el) el.textContent = nextCheckText(); }, 20000);

function runList(el, runs) {
  el.innerHTML = runs.length ? runs.map((r) => {
    const [cls, sym] = state(r.status, r.conclusion);
    return `<div class="run" data-run="${r.id}">
      <div class="run-head"><span class="run-icon ${cls}">${sym}</span>
        <div class="run-title"><b>${esc(r.title || r.name)}</b>
        <small>${esc(r.event === 'schedule' ? 'scheduled' : r.event)} · ${when(r.created_at)} · ${duration(r.created_at, r.updated_at)}</small></div>
        <a class="link" href="${esc(r.url)}" target="_blank" rel="noopener" onclick="event.stopPropagation()">GitHub ↗</a>
      </div><div class="steps" hidden></div></div>`;
  }).join('') : '<p class="empty">No runs yet.</p>';
  el.querySelectorAll('.run').forEach((run) => run.querySelector('.run-head')
    .addEventListener('click', () => toggleSteps(run)));
}

function stepsHtml(jobs) {
  return jobs.map((j) => j.steps.map((s) => {
    const [cls, sym] = state(s.status, s.conclusion);
    return `<div class="step"><span class="run-icon ${cls}" style="width:18px;height:18px;font-size:10px">${sym}</span>
      <span>${esc(s.name)}</span><em>${duration(s.started_at, s.completed_at)}</em></div>`;
  }).join('')).join('') || '<div class="step muted">No steps yet.</div>';
}

async function toggleSteps(run, force = false) {
  const box = run.querySelector('.steps');
  if (force && box.hidden) return;              // closed meanwhile: stay closed
  if (!box.hidden && !force) { box.hidden = true; return; }
  box.hidden = false;
  // Live jobs card: trackLive refreshes the steps.
  if (run.dataset.tracked) { box.innerHTML = '<div class="step muted">Loading steps…</div>'; return; }
  if (!force) box.innerHTML = '<div class="step muted">Loading steps…</div>';
  try {
    const jobs = await api('runJobs', { runId: run.dataset.run });
    box.innerHTML = stepsHtml(jobs);
    // Keep refreshing while it runs.
    if (jobs.some((j) => j.status !== 'completed') && run.isConnected) setTimeout(() => { if (run.isConnected) toggleSteps(run, true); }, 5000);
  } catch (e) {
    box.innerHTML = `<div class="step muted">${esc(e.message)}</div>`;
  }
}

// ---------------------------------------------------------------- release history
// Every commit on main, sorted by the part of CivicBuddy it changed (admin
// Edge Function "changelog"). App changes are grouped by the version that
// shipped them; the website and the rest by the day they went live.
let changelog = null, changelogError = '', changelogLoading = false;
let clPart = 'app', clShown = 10;
const CL_FIRST = 8; // changes shown before "Show n more"

async function loadChangelog(fresh = false) {
  if (changelogLoading) return;
  changelogLoading = true;
  $('cl-note').textContent = 'Loading…';
  try {
    changelog = await api('changelog', fresh ? { fresh: true } : {});
    changelogError = '';
  } catch (e) {
    changelogError = /Unknown action|Viewers can only/.test(e.message)
      ? 'Showing app versions only. Deploy the admin Edge Function again to see every update by part.'
      : `Could not load the full history: ${e.message}`;
  } finally {
    changelogLoading = false;
    renderReleases();
  }
}

const dayTitle = (iso) => new Date(iso).toLocaleDateString(undefined, { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' });
const fullWhen = (iso) => new Date(iso).toLocaleString(undefined, { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' });
const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

// Updates of one part, newest first.
function clUpdates(part) {
  const mine = changelog.commits.filter((c) => c.parts.includes(part) && !c.bump);
  if (part === 'app') {
    const byTag = {};
    for (const c of mine) (byTag[c.version || ''] ||= []).push(c);
    const out = [];
    if (byTag['']) out.push({ kind: 'next', commits: byTag[''] });
    for (const r of changelog.releases) out.push({ kind: 'release', rel: r, date: r.published_at, commits: byTag[r.tag] || [] });
    return out;
  }
  const days = new Map();
  for (const c of mine) {
    const k = new Date(c.date).toDateString();
    if (!days.has(k)) days.set(k, []);
    days.get(k).push(c);
  }
  return [...days.values()].map((commits) => ({ kind: 'day', date: commits[0].date, commits }));
}

function clCommit(c, withDay) {
  const t = withDay ? fullWhen(c.date) : new Date(c.date).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' });
  return `<li><div class="cl-line"><span>${esc(c.title)}</span>
    <span class="muted small cl-meta">${esc(t)} · <a class="link cl-sha" href="${esc(c.url)}" target="_blank" rel="noopener" title="Open this change on GitHub">${esc(c.sha.slice(0, 7))}</a></span></div>
    ${c.body ? `<details class="cl-body"><summary>Details</summary><pre>${esc(c.body)}</pre></details>` : ''}</li>`;
}

function clCommits(commits, withDay) {
  if (!commits.length) return '<p class="muted small cl-empty">No app changes in this version; only the version number went up.</p>';
  const first = commits.slice(0, CL_FIRST).map((c) => clCommit(c, withDay)).join('');
  const rest = commits.slice(CL_FIRST);
  return `<ul class="cl-commits">${first}</ul>` + (rest.length
    ? `<details class="cl-rest"><summary>Show ${plural(rest.length, 'more change')}</summary><ul class="cl-commits">${rest.map((c) => clCommit(c, withDay)).join('')}</ul></details>`
    : '');
}

function clUpdate(u, latestTag) {
  let head;
  if (u.kind === 'next') {
    head = `<b>Next app version</b> <span class="pill warn">Not released yet</span>
      <div class="muted small">${plural(u.commits.length, 'change')} waiting; users get them with the next release.</div>`;
  } else if (u.kind === 'release') {
    const r = u.rel;
    head = `<b>${esc(r.tag)}</b> ${r.tag === latestTag ? '<span class="pill ok">Latest</span>' : ''}${r.prerelease ? ' <span class="pill">Pre-release</span>' : ''}
      <div class="muted small">Released ${esc(fullWhen(r.published_at))} · ${plural(u.commits.length, 'change')} · ${plural(r.downloads, 'download')} ·
      <a class="link" href="${esc(r.url)}" target="_blank" rel="noopener">GitHub</a></div>`;
  } else {
    head = `<b>${esc(dayTitle(u.date))}</b>
      <div class="muted small">${plural(u.commits.length, 'change')}</div>`;
  }
  return `<div class="rel${u.kind === 'next' ? ' next' : ''}"><div class="rail"></div><div class="body">${head}
    ${clCommits(u.commits, u.kind !== 'day')}</div></div>`;
}

// Without the changelog (still loading or old Edge Function): app versions
// with their release notes, as before.
function releaseNotesList() {
  return data.releases.map((r) => `<div class="rel"><div class="rail"></div><div class="body">
      <b>${esc(r.tag)}</b> <span class="muted small">· ${when(r.published_at)} · ${r.downloads} downloads ·
      <a class="link" href="${esc(r.url)}" target="_blank" rel="noopener">GitHub</a></span>
      <pre>${esc((r.body || '').replace(/^## Changes\s*/, '').slice(0, 600))}</pre></div></div>`).join('')
    || '<p class="empty">No releases yet.</p>';
}

function renderReleases() {
  runList($('release-runs'), data.releaseWorkflow);
  const latest = data.releases[0]?.tag?.replace(/^v/, '');
  if (latest) {
    const p = latest.split('.').map(Number);
    $('release-version').placeholder = `${p[0]}.${p[1]}.${p[2] + 1}`;
  }

  if (!changelog) {
    $('cl-parts').innerHTML = '';
    $('cl-about').textContent = '';
    $('cl-more-wrap').hidden = true;
    $('cl-note').textContent = changelogLoading ? 'Loading…' : changelogError;
    $('release-list').innerHTML = releaseNotesList();
    return;
  }

  const parts = changelog.parts;
  if (!parts.some((p) => p.id === clPart)) clPart = parts[0]?.id;
  const counts = Object.fromEntries(parts.map((p) => [p.id, changelog.commits.filter((c) => c.parts.includes(p.id) && !c.bump).length]));
  $('cl-parts').innerHTML = parts.map((p) => `<button type="button" role="tab" class="cl-part${p.id === clPart ? ' active' : ''}"
      aria-selected="${p.id === clPart}" data-part="${esc(p.id)}"><span>${esc(p.icon)}</span>${esc(p.label)}<em>${counts[p.id]}</em></button>`).join('');
  const part = parts.find((p) => p.id === clPart);
  $('cl-about').textContent = part?.about || '';

  const updates = clUpdates(clPart);
  const latestTag = changelog.releases.find((r) => !r.prerelease)?.tag;
  $('release-list').innerHTML = updates.slice(0, clShown).map((u) => clUpdate(u, latestTag)).join('')
    || '<p class="empty">No updates yet.</p>';
  $('cl-more-wrap').hidden = updates.length <= clShown;
  $('cl-note').textContent = changelogLoading ? 'Refreshing…'
    : `${plural(updates.length, clPart === 'app' ? 'version' : 'update')} · checked ${ago(changelog.builtAt)}`;
}

$('cl-parts').addEventListener('click', (e) => {
  const b = e.target.closest('[data-part]');
  if (!b || b.dataset.part === clPart) return;
  clPart = b.dataset.part;
  clShown = 10;
  renderReleases();
});
$('cl-more').addEventListener('click', () => { clShown += 10; renderReleases(); });

function renderBackups() {
  runList($('backup-runs'), data.backupWorkflow);
  const [cls, text] = watchInfo(data.watch, data.watchError);
  $('watch-status').innerHTML = `<i class="dot ${cls}"></i> <b>Storage watch:</b> ${esc(text)}`;
  $('free-space').checked = data.freeSpace;
  const rows = data.backupRuns;
  $('drive-table').innerHTML = data.backupRunsError
    ? `<tr><td class="empty">Run Dashboard/supabase/setup.sql first (${esc(data.backupRunsError)}).</td></tr>`
    : `<thead><tr><th>When</th><th>Type</th><th>Result</th><th class="num">Surveys</th><th class="num">Photos</th>
        <th class="num">Copied</th><th>Storage</th><th>Drive folder</th></tr></thead><tbody>` +
      (rows.length ? rows.map((r) => `<tr>
        <td>${when(r.run_at)}</td>
        <td>${r.mode === 'weekly' ? 'Full backup' : 'Storage check'}${r.dry_run ? ' · dry' : ''}</td>
        <td><span class="pill ${r.status === 'success' ? 'ok' : r.status === 'warning' ? 'warn' : 'bad'}" title="${esc(r.message)}">${esc(r.status)}</span></td>
        <td class="num">${r.surveys ?? '–'}</td><td class="num">${r.photos ?? '–'}</td>
        <td class="num">${r.photos_copied_mb != null ? `${r.photos_copied_mb} MB` : '–'}</td>
        <td>${r.storage_percent != null ? `<div class="bar" title="${r.storage_used_mb} MB"><i style="width:${Math.min(100, r.storage_percent)}%"></i></div><small class="muted">${r.storage_percent}%</small>` : '–'}</td>
        <td class="small muted">${esc(r.drive_folder || '–')}</td></tr>`).join('')
      : '<tr><td colspan="8" class="empty">No reports yet; they appear after the next backup or check.</td></tr>') + '</tbody>';
}

async function loadSurveys() {
  $('survey-table').innerHTML = '<tr><td class="empty">Loading…</td></tr>';
  try {
    surveys = await api('listSurveys');
    renderSurveys();
  } catch (e) {
    $('survey-table').innerHTML = `<tr><td class="empty">${esc(e.message)}</td></tr>`;
  }
}

function renderSurveys() {
  const q = $('survey-search').value.trim().toLowerCase();
  const rows = surveys.filter((s) => !q || [s.survey_id, s.email, ...s.areas].join(' ').toLowerCase().includes(q));
  $('survey-table').innerHTML = `<thead><tr><th>Survey</th><th>Surveyor</th><th>Submitted</th><th>Areas</th>
    <th class="num">Points</th><th class="num">Photos</th><th class="num">Landmarks</th><th class="num">Interviews</th><th></th></tr></thead><tbody>` +
    (rows.map((s) => `<tr><td><b>${esc(s.survey_id)}</b></td><td>${esc(s.email || s.user_id.slice(0, 8))}</td>
      <td>${when(s.created_at)}</td><td class="small">${esc(s.areas.join(', '))}</td>
      <td class="num">${s.points}</td><td class="num">${s.photos}</td><td class="num">${s.landmarks}</td><td class="num">${s.interviews}</td>
      <td><button class="btn danger" data-del="${s.id}" data-name="${esc(s.survey_id)}">Delete</button></td></tr>`).join('')
      || '<tr><td colspan="9" class="empty">No surveys.</td></tr>') + '</tbody>';
  document.querySelectorAll('[data-del]').forEach((b) => b.addEventListener('click', async () => {
    if (!confirm(`Delete survey ${b.dataset.name} and all its photos? This cannot be undone (photos stay in the Google Drive backup).`)) return;
    b.disabled = true;
    try {
      const r = await api('deleteSurvey', { id: b.dataset.del });
      toast(`Deleted ${b.dataset.name} (${r.photosRemoved} photos).`);
      surveys = surveys.filter((s) => String(s.id) !== b.dataset.del);
      renderSurveys();
    } catch (e) { toast(e.message); b.disabled = false; }
  }));
}

async function loadUsers() {
  $('user-table').innerHTML = '<tr><td class="empty">Loading…</td></tr>';
  try {
    const users = await api('listUsers');
    $('user-table').innerHTML = `<thead><tr><th>User</th><th>Joined</th><th>Last sign-in</th><th class="num">Surveys</th>
      <th>Last survey</th><th>Status</th><th></th></tr></thead><tbody>` +
      users.sort((a, b) => b.surveys - a.surveys).map((u) => `<tr>
        <td><b>${esc(u.name || u.email)}</b><br><small class="muted">${esc(u.email)}</small></td>
        <td>${when(u.created_at)}</td><td>${ago(u.last_sign_in_at)}</td><td class="num">${u.surveys}</td>
        <td>${ago(u.last_survey_at)}</td>
        <td><span class="pill ${u.banned ? 'bad' : 'ok'}">${u.banned ? 'Blocked' : 'Active'}</span></td>
        <td><button class="btn ${u.banned ? 'ghost' : 'danger'}" data-ban="${u.id}" data-to="${u.banned ? '0' : '1'}">${u.banned ? 'Unblock' : 'Block'}</button></td>
      </tr>`).join('') + '</tbody>';
    document.querySelectorAll('[data-ban]').forEach((b) => b.addEventListener('click', async () => {
      const block = b.dataset.to === '1';
      if (block && !confirm('Block this user? They can no longer sign in to the app or website.')) return;
      b.disabled = true;
      try { await api('setBanned', { userId: b.dataset.ban, banned: block }); toast(block ? 'User blocked.' : 'User unblocked.'); loadUsers(); }
      catch (e) { toast(e.message); b.disabled = false; }
    }));
  } catch (e) {
    $('user-table').innerHTML = `<tr><td class="empty">${esc(e.message)}</td></tr>`;
  }
}

// ------------------------------------------------------------ workflows

let wfList = [];
let wfTimer = null;
const wfSelected = {};   // workflow id -> selected run id
const wfJobs = {};       // run id -> jobs (cache)

// Share of finished steps (finished jobs count fully).
function progressOf(run, jobs) {
  if (!run) return null;
  if (run.status === 'completed') return 100;
  const steps = (jobs || []).flatMap((j) => j.steps || []);
  if (!steps.length) return run.status === 'queued' ? 0 : 5;
  return Math.min(99, Math.round(steps.filter((x) => x.status === 'completed').length / steps.length * 100));
}

function progressBar(run, jobs) {
  const pct = progressOf(run, jobs);
  if (pct == null) return '';
  const [cls] = state(run.status, run.conclusion);
  const current = (jobs || []).flatMap((j) => j.steps || []).find((x) => x.status === 'in_progress');
  const label = run.status === 'completed'
    ? `${run.conclusion || 'done'} · ${ago(run.updated_at)}`
    : run.status === 'queued' ? 'Queued…' : `Running${current ? ` · ${current.name}` : ''}`;
  return `<div class="wf-progress"><div class="wf-bar ${cls}${run.status !== 'completed' ? ' live' : ''}"><i style="width:${pct}%"></i></div>
    <b>${pct}%</b></div><div class="muted small">${esc(label)}</div>`;
}

// Job graph: jobs in columns by dependency level, arrows between dependents.
function jobGraph(w, jobs) {
  const graph = w.graph.length ? w.graph : (jobs || []).map((j) => ({ key: j.name, name: j.name, needs: [] }));
  if (!graph.length) return '<p class="empty">No jobs.</p>';
  const level = {};
  const lv = (k, seen = new Set()) => {
    if (level[k] != null) return level[k];
    if (seen.has(k)) return 0; seen.add(k);
    const g = graph.find((x) => x.key === k);
    return (level[k] = g && g.needs.length ? Math.max(...g.needs.map((n) => lv(n, seen))) + 1 : 0);
  };
  graph.forEach((g) => lv(g.key));
  const cols = [];
  graph.forEach((g) => (cols[level[g.key]] ||= []).push(g));
  const find = (g) => (jobs || []).find((j) => j.name === g.name || j.name === g.key || j.name.startsWith(`${g.name} `));
  return `<div class="wf-graph">${cols.map((col, ci) => `${ci ? '<div class="wf-arrow">→</div>' : ''}<div class="wf-col">${col.map((g) => {
    const j = find(g);
    const [cls, sym] = j ? state(j.status, j.conclusion) : ['idle', '○'];
    return `<button type="button" class="wf-node ${cls}" data-job="${esc(j?.name || '')}">
      <span class="run-icon ${cls}">${sym}</span><span><b>${esc(g.name)}</b>
      <small>${j ? (duration(j.started_at, j.completed_at || (j.status !== 'completed' ? new Date().toISOString() : null)) || esc(j.status)) : 'not run'}</small>
      ${g.needs.length ? `<small>needs ${esc(g.needs.join(', '))}</small>` : ''}</span></button>`;
  }).join('')}</div>`).join('')}</div>`;
}

function jobSteps(j) {
  if (!j) return '';
  return `<div class="wf-steps"><div class="wf-steps-head"><b>${esc(j.name)}</b>
      <a class="link" href="${esc(j.url)}" target="_blank" rel="noopener">Logs on GitHub ↗</a></div>
    ${(j.steps || []).map((x) => {
      const [cls, sym] = state(x.status, x.conclusion);
      return `<div class="step"><span class="run-icon ${cls}" style="width:18px;height:18px;font-size:10px">${sym}</span>
        <span>${esc(x.name)}</span><em>${duration(x.started_at, x.completed_at)}</em></div>`;
    }).join('') || '<div class="step muted">No steps yet.</div>'}</div>`;
}

async function renderWorkflow(card, w) {
  const runId = wfSelected[w.id] ?? w.runs[0]?.id;
  const run = w.runs.find((r) => r.id === runId);
  let jobs = runId === w.runs[0]?.id ? w.latestJobs : wfJobs[runId];
  if (run && !jobs) { try { jobs = wfJobs[runId] = await api('runJobs', { runId }); } catch { jobs = []; } }
  const openJob = card.dataset.job;
  card.querySelector('.wf-body').innerHTML = run
    ? `<div class="wf-run-title"><b>${esc(run.title || run.name)}</b> <span class="muted small">· ${esc(run.event === 'schedule' ? 'scheduled' : run.event)} · ${when(run.created_at)}
        · <a class="link" href="${esc(run.url)}" target="_blank" rel="noopener">GitHub ↗</a></span></div>
       ${progressBar(run, jobs)}${jobGraph(w, jobs)}${jobSteps((jobs || []).find((j) => j.name === openJob))}`
    : '<p class="empty">No runs yet.</p>';
  card.querySelectorAll('.wf-node').forEach((n) => n.addEventListener('click', () => {
    card.dataset.job = card.dataset.job === n.dataset.job ? '' : n.dataset.job;
    renderWorkflow(card, w);
  }));
  card.querySelectorAll('.wf-runs .wf-run').forEach((r) => r.classList.toggle('active', Number(r.dataset.run) === runId));
}

async function loadWorkflows() {
  const el = $('workflow-list');
  clearTimeout(wfTimer);
  if (!el.children.length) el.innerHTML = '<p class="empty">Loading…</p>';
  try {
    wfList = await api('workflows');
    el.innerHTML = wfList.map((w) => {
      const last = w.runs[0];
      const [cls, sym] = last ? state(last.status, last.conclusion) : ['idle', '–'];
      const canRun = w.dispatch || w.path.endsWith('dart.yml');
      return `<div class="card wf-card" data-wf="${w.id}"><div class="card-head">
          <h2><span class="run-icon ${cls}" style="display:inline-grid;width:22px;height:22px;font-size:11px;vertical-align:middle">${sym}</span> ${esc(w.name)}
            <small class="muted">${esc(w.path.replace('.github/workflows/', ''))}${w.state !== 'active' ? ` · ${esc(w.state)}` : ''}</small></h2>
          ${canRun ? `<button class="btn primary wf-run-btn" type="button">▶ Run workflow</button>` : ''}</div>
        <div class="wf-body"></div>
        <details class="wf-runs"><summary>Recent runs (${w.runs.length})</summary>
          ${w.runs.map((r) => { const [c, sy] = state(r.status, r.conclusion); return `<button type="button" class="wf-run" data-run="${r.id}">
            <span class="run-icon ${c}" style="width:18px;height:18px;font-size:10px">${sy}</span>
            <span>${esc(r.title || r.name)}</span><em>${ago(r.created_at)}</em></button>`; }).join('')}
        </details></div>`;
    }).join('') || '<p class="empty">No workflows.</p>';
    wfList.forEach((w) => {
      const card = el.querySelector(`[data-wf="${w.id}"]`);
      renderWorkflow(card, w);
      card.querySelector('.wf-run-btn')?.addEventListener('click', () => openRunDialog(w));
      card.querySelectorAll('.wf-run').forEach((r) => r.addEventListener('click', () => {
        wfSelected[w.id] = Number(r.dataset.run); card.dataset.job = ''; renderWorkflow(card, w);
      }));
    });
    if (wfList.some((w) => w.runs[0] && w.runs[0].status !== 'completed') && !$('tab-workflows').hidden) {
      wfTimer = setTimeout(loadWorkflows, 8000);
    }
  } catch (e) {
    el.innerHTML = `<p class="empty">Could not load workflows: ${esc(e.message)}</p>`;
  }
}

// "Run workflow" window, like GitHub's.
function openRunDialog(w) {
  const isRelease = w.path.endsWith('dart.yml') && !w.dispatch;
  const inputs = w.dispatch?.inputs || [];
  const latest = data?.releases?.[0]?.tag?.replace(/^v/, '').split('.').map(Number);
  $('rd-title').textContent = `Run ${w.name}`;
  $('rd-fields').innerHTML = `<label>Use workflow from <span class="rd-branch">⎇ main</span></label>` + (isRelease
    ? `<label>New version <input name="version" required pattern="\\d+\\.\\d+\\.\\d+" placeholder="${latest ? `${latest[0]}.${latest[1]}.${latest[2] + 1}` : '1.0.0'}"></label>
       <p class="muted small">Bumps the version on main; GitHub then builds, signs and publishes the APK.</p>`
    : inputs.map((i) => i.type === 'boolean'
      ? `<label class="rd-check"><input type="checkbox" name="${esc(i.name)}" ${i.default === 'true' ? 'checked' : ''}> ${esc(i.description || i.name)}</label>`
      : i.options
        ? `<label>${esc(i.description || i.name)}<select name="${esc(i.name)}">${i.options.map((o) => `<option ${o === i.default ? 'selected' : ''}>${esc(o)}</option>`).join('')}</select></label>`
        : `<label>${esc(i.description || i.name)}<input name="${esc(i.name)}" value="${esc(i.default || '')}"></label>`).join('')
      || '<p class="muted small">This workflow has no options.</p>');
  const dlg = $('run-dialog');
  dlg.onsubmit = async (e) => {
    e.preventDefault();
    const btn = $('rd-run'); btn.disabled = true;
    try {
      if (isRelease) {
        const version = dlg.querySelector('[name=version]').value.trim();
        if (!confirm(`Release CivicBuddy v${version}? GitHub will build and publish it to all users.`)) return;
        await api('release', { version });
      } else {
        const values = {};
        inputs.forEach((i) => {
          const f = dlg.querySelector(`[name="${i.name}"]`);
          values[i.name] = i.type === 'boolean' ? String(f.checked) : f.value;
        });
        await api('dispatch', { workflowId: w.id, inputs: values });
      }
      dlg.close();
      toast(`${w.name} started. It appears here in a few seconds.`);
      setTimeout(() => { loadWorkflows(); load(); }, 5000);
    } catch (err) { toast(err.message, 6000); }
    finally { btn.disabled = false; }
  };
  dlg.showModal();
}
$('rd-cancel').addEventListener('click', () => $('run-dialog').close());

// ------------------------------------------------------------ health report

let report = null;
const HC_ICON = { ok: ['ok', '✓', 'Healthy'], warn: ['warn', '!', 'Warning'], fail: ['bad', '✕', 'Failed'], run: ['info', '●', 'Running'] };

function renderReport() {
  const r = report;
  const all = [...r.checks, ...r.clientChecks, r.dry].filter(Boolean);
  const n = (st) => all.filter((c) => c.status === st).length;
  const t = r.stats?.totals, st = r.stats?.storage;
  const stat = (k, v, sub = '') => `<div class="rp-stat"><small>${esc(k)}</small><b>${esc(v)}</b>${sub ? `<em>${esc(sub)}</em>` : ''}</div>`;
  const groups = [...new Set(all.map((c) => c.group))];
  const overall = n('fail') ? 'bad' : n('warn') ? 'warn' : n('run') ? 'info' : 'ok';
  $('report-body').innerHTML = `
    <div class="rp-overall ${overall}">
      <b>${overall === 'ok' ? '✓ Everything is healthy' : overall === 'bad' ? '✕ Some checks failed' : overall === 'warn' ? '! Working, with warnings' : '● Checks still running…'}</b>
      <span>${n('ok')} healthy · ${n('warn')} warnings · ${n('fail')} failed${n('run') ? ` · ${n('run')} running` : ''}</span>
      <small>${esc(new Date(r.at).toLocaleString())}</small>
    </div>
    ${r.stats ? `<h3>Your app in numbers</h3><div class="rp-stats">
      ${stat('App version', r.stats.latestVersion || '—', r.stats.latestReleaseAt ? `released ${ago(r.stats.latestReleaseAt)} · ${r.stats.downloads} downloads` : '')}
      ${stat('Users', t.users, `${t.surveyors} have surveyed`)}
      ${stat('Surveys', t.surveys)}
      ${stat('Points', t.points)}
      ${stat('Photos', t.photos, `+ ${t.landmarks} landmark photos`)}
      ${stat('Interviews', t.interviews)}
      ${stat('Storage used', `${st.usedMb} MB`, `${(st.usedMb / st.limitMb * 100).toFixed(1)}% of ${st.limitMb} MB`)}
      ${stat('Storage remaining', `${(st.limitMb - st.usedMb).toFixed(1)} MB`, `frees space above 90%`)}
    </div>` : ''}
    ${groups.map((g) => `<h3>${esc(g)}</h3><div class="rp-checks">${all.filter((c) => c.group === g).map((c) => {
      const [cls, sym, word] = HC_ICON[c.status] || HC_ICON.warn;
      return `<div class="rp-check"><span class="run-icon ${cls}">${sym}</span>
        <div><b>${esc(c.name)}</b><small>${esc(c.detail)}</small></div>
        <span class="pill ${cls}">${word}</span>${c.ms != null ? `<em>${c.ms} ms</em>` : '<em></em>'}</div>`;
    }).join('')}</div>`).join('')}
    <p class="muted small">The app build (Flutter) and website deploy are not re-run, because running them would publish a release or redeploy the site; their latest run is checked instead. The backup is tested with a dry run, which changes nothing.</p>`;
  $('rp-download').disabled = !!n('run');
}

async function clientChecks() {
  const out = [];
  const t0 = Date.now();
  try {
    const rows = await client.rpc('map_surveys');
    if (rows.error) throw rows.error;
    out.push({ group: 'Dashboard', name: 'Map & photo data', status: 'ok', detail: `${rows.data.length} surveys load with your sign-in`, ms: Date.now() - t0 });
    const path = rows.data.flatMap((x) => x.survey_data?.points || []).flatMap((p) => p.photos || [])[0]?.storage_path;
    const t1 = Date.now();
    if (path) {
      const { data: u, error } = await client.storage.from('survey-photos').createSignedUrl(path, 60);
      if (error) throw error;
      const res = await fetch(u.signedUrl, { method: 'HEAD' });
      out.push({ group: 'Dashboard', name: 'Photo download', status: res.ok ? 'ok' : 'fail', detail: res.ok ? 'A photo opened successfully' : `HTTP ${res.status}`, ms: Date.now() - t1 });
    }
  } catch (e) {
    out.push({ group: 'Dashboard', name: 'Map & photo data', status: 'fail', detail: e.message, ms: Date.now() - t0 });
  }
  return out;
}

// Follow the backup dry run until GitHub finishes it.
async function followDryRun(startedAt) {
  report.dry = { group: 'Backup', name: 'Backup dry run', status: 'run', detail: 'Starting on GitHub…' };
  renderReport();
  try { await api('runBackup', { mode: 'weekly', dryRun: true }); }
  catch (e) { report.dry = { ...report.dry, status: 'fail', detail: `Could not start: ${e.message}` }; renderReport(); return; }
  let runId = null;
  const t = Date.now();
  while (Date.now() - t < 15 * 60e3) {
    await new Promise((r) => setTimeout(r, 5000));
    try {
      if (!runId) {
        const live = await api('live');
        const run = live.find((x) => x.name === 'CivicBuddy backup' && new Date(x.created_at) >= startedAt - 60e3);
        if (run) runId = run.id;
        report.dry.detail = run ? 'Running…' : 'Waiting for GitHub to start it…';
        renderReport();
        continue;
      }
      const jobs = await api('runJobs', { runId });
      const steps = jobs.flatMap((j) => j.steps);
      const done = steps.filter((x) => x.status === 'completed').length;
      const cur = steps.find((x) => x.status === 'in_progress');
      if (jobs.length && jobs.every((j) => j.status === 'completed')) {
        const ok = jobs.every((j) => j.conclusion === 'success');
        const failed = steps.find((x) => x.conclusion === 'failure');
        report.dry = { ...report.dry, status: ok ? 'ok' : 'fail', ms: Date.now() - t,
          detail: ok ? 'Supabase → Google Drive backup works (nothing changed)' : `Failed at: ${failed?.name || 'unknown step'} (see Workflows)` };
        renderReport();
        return;
      }
      report.dry.detail = `Running · ${done}/${steps.length} steps${cur ? ` · ${cur.name}` : ''}`;
      renderReport();
    } catch { /* keep trying */ }
  }
  if (report.dry.status === 'run') { report.dry = { ...report.dry, status: 'warn', detail: 'Still running; see Workflows for the result' }; renderReport(); }
}

// The check keeps running when the window is closed; the button reopens it.
let hcRunning = false;
function hcButton() {
  $('hc-run').textContent = hcRunning ? '🩺 Health check running… · View' : '🩺 Run health check';
  $('hc-run').classList.toggle('running', hcRunning);
  $('hc-view').hidden = hcRunning || !report;
}

$('hc-run').addEventListener('click', async () => {
  if (hcRunning) { $('report-dialog').showModal(); return; }
  hcRunning = true; hcButton();
  $('report-body').innerHTML = '<p class="empty">Checking everything… this takes a few seconds. You can close this window; the check keeps running.</p>';
  $('rp-download').disabled = true;
  $('report-dialog').showModal();
  const startedAt = Date.now();
  try {
    const [server, mine] = await Promise.all([api('healthReport'), clientChecks()]);
    report = { ...server, clientChecks: mine, dry: null };
    renderReport();
    await followDryRun(startedAt);
    if (!$('report-dialog').open) toast('Health check finished. Tap "View last report" to see it.', 6000);
  } catch (e) {
    $('report-body').innerHTML = `<p class="empty">Could not run the health check: ${esc(e.message)}</p>`;
  } finally { hcRunning = false; hcButton(); }
});
$('hc-view').addEventListener('click', () => $('report-dialog').showModal());
$('rp-close').addEventListener('click', () => $('report-dialog').close());
$('rp-download').addEventListener('click', () => {
  const css = [...document.styleSheets].flatMap((sh) => { try { return [...sh.cssRules].map((r) => r.cssText); } catch { return []; } }).join('\n');
  const html = `<!doctype html><html><head><meta charset="utf-8"><title>CivicBuddy health report</title><style>${css}
    body{padding:24px;background:var(--bg)}</style></head><body><h1>CivicBuddy health report</h1>${$('report-body').innerHTML}</body></html>`;
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([html], { type: 'text/html' }));
  a.download = `civicbuddy-health-${new Date().toISOString().slice(0, 16).replace(':', '')}.html`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
});

async function load() {
  $('refresh').disabled = true;
  $('updated').textContent = 'Loading…';
  try {
    data = await api('overview');
    if (role !== 'viewer') { renderOverview(); renderBackups(); }
    renderReleases();
    $('updated').textContent = `Updated ${new Date().toLocaleTimeString()}` + $('updated').textContent.replace(/^Loading…/, '');
    // Refresh while something is running.
    clearTimeout(pollTimer);
    const running = [...(data.backupWorkflow || []), ...(data.releaseWorkflow || [])].some((r) => r.status !== 'completed');
    if (running) pollTimer = setTimeout(load, 10000);
  } catch (e) {
    $('updated').textContent = `Could not load: ${e.message}`;
  } finally {
    $('refresh').disabled = false;
  }
}

// ------------------------------------------------------------ controls

$('refresh').addEventListener('click', () => {
  load();
  if (!$('tab-releases').hidden) loadChangelog(true);
});
$('survey-search').addEventListener('input', renderSurveys);

$('backup-start').addEventListener('click', async () => {
  const pick = document.querySelector('input[name="backup-kind"]:checked');
  if (!pick) { toast('Choose what to run first.'); return; }
  const [mode, dry] = pick.value.split(':');
  const label = dry ? 'Dry run' : mode === 'weekly' ? 'Full backup' : 'Storage check';
  const b = $('backup-start');
  b.disabled = true;
  try {
    await api('runBackup', { mode, dryRun: !!dry });
    toast(`${label} started. Follow it in Live jobs.`);
    pick.checked = false;
    setTimeout(load, 6000);
  } catch (e) { toast(e.message); }
  finally { b.disabled = false; }
});

$('free-space').addEventListener('change', async (e) => {
  const on = e.target.checked;
  try { await api('setFreeSpace', { on }); toast(`Free space automatically: ${on ? 'on' : 'off'}.`); }
  catch (err) { e.target.checked = !on; toast(err.message); }
});

$('release-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const version = $('release-version').value.trim();
  if (!confirm(`Release CivicBuddy v${version}? GitHub will build and publish it to all users.`)) return;
  const btn = e.target.querySelector('button');
  btn.disabled = true;
  try {
    await api('release', { version });
    toast(`v${version} started. Follow the build below.`, 6000);
    $('release-version').value = '';
    setTimeout(load, 8000);
  } catch (err) { toast(err.message, 6000); }
  finally { btn.disabled = false; }
});

// ------------------------------------------------------------ theme + auth

const root = document.documentElement;
try { const t = localStorage.getItem('civicbuddy-theme'); if (t) root.dataset.theme = t; } catch { /* ignore */ }
$('theme').addEventListener('click', () => {
  const dark = root.dataset.theme === 'dark' || (!root.dataset.theme && matchMedia('(prefers-color-scheme: dark)').matches);
  root.dataset.theme = dark ? 'light' : 'dark';
  try { localStorage.setItem('civicbuddy-theme', root.dataset.theme); } catch { /* ignore */ }
});

$('sign-in').addEventListener('click', () => client.auth.signInWithOAuth({
  provider: 'google',
  options: { redirectTo: `${location.origin}${location.pathname}`, queryParams: { prompt: 'select_account' } },
}));
// Photos kept in this browser belong to the signed-in account.
const forgetPhotos = () => ('caches' in window ? caches.delete(PHOTO_CACHE).catch(() => {}) : Promise.resolve());
const signOut = async () => { await client.auth.signOut({ scope: 'local' }); await forgetPhotos(); location.hash = ''; location.reload(); };
$('sign-out').addEventListener('click', signOut);
// Sign out, then straight back to Google's account chooser.
$('gate-sign-out').addEventListener('click', async () => {
  try { await client.auth.signOut({ scope: 'local' }); } catch { /* ignore */ }
  await forgetPhotos();
  started = false;
  client.auth.signInWithOAuth({
    provider: 'google',
    options: { redirectTo: `${location.origin}${location.pathname}`, queryParams: { prompt: 'select_account' } },
  });
});

let started = false;
async function start(session) {
  if (!session?.user) { $('gate').hidden = false; $('shell').hidden = true; return; }
  if (started) return;
  started = true;
  const u = session.user;
  const meta = u.user_metadata || {};
  $('me-name').textContent = meta.full_name || meta.name || 'Admin';
  $('me-email').textContent = u.email || '';
  if (meta.avatar_url || meta.picture) { $('me-photo').src = meta.avatar_url || meta.picture; $('me-photo').hidden = false; }
  try {
    data = await api('overview');
  } catch (e) {
    started = false;
    $('gate').hidden = false; $('shell').hidden = true;
    $('gate-text').textContent = e.message === 'Not an admin'
      ? `${u.email} is not a dashboard admin.`
      : `Could not open the dashboard: ${e.message}`;
    $('sign-in').hidden = true; $('gate-sign-out').hidden = false;
    return;
  }
  role = data.role || 'admin';
  // Viewers: only Map, Photos and Releases, no controls.
  document.querySelectorAll('.side nav a').forEach((a) => { a.hidden = !canSee(a.dataset.tab); });
  $('release-admin-only').closest('.card').hidden = role === 'viewer';
  $('me-email').textContent = `${u.email || ''}${role === 'viewer' ? ' · viewer' : role === 'owner' ? ' · owner' : ''}`;
  $('gate').hidden = true; $('shell').hidden = false;
  if (role !== 'viewer') { renderOverview(); renderBackups(); }
  pollLive();
  scheduleWatchLive();
  refreshEgressStatus();
  setInterval(refreshEgressStatus, 10 * 60 * 1000);
  renderReleases();
  $('updated').textContent = `Updated ${new Date().toLocaleTimeString()}`;
  if ([...(data.backupWorkflow || []), ...(data.releaseWorkflow || [])].some((r) => r.status !== 'completed')) pollTimer = setTimeout(load, 10000);
  showTab(location.hash.slice(1));
}

client.auth.onAuthStateChange((_e, session) => setTimeout(() => start(session), 0));
client.auth.getSession().then(({ data: d }) => start(d.session));


// ------------------------------------------------------------ map + photos

// Survey rows for the map and gallery (same data the app's map uses).
let mapRows = null;
async function loadMapRows() {
  if (mapRows) return mapRows;
  const { data: rows, error } = await client.rpc('map_surveys');
  if (error) throw new Error(error.message);
  mapRows = rows || [];
  return mapRows;
}

const topicOf = (q) => String(q).replace(/`/g, "'").trim().split(':')[0].trim();
function cleanlinessOf(point) {
  for (const [q, a] of Object.entries(point.surveyor_answers || {})) {
    if (topicOf(q) === 'Visual Cleanliness') return a;
  }
  return null;
}
const cleanColor = (c) => ({ 'Very Clean': '#2e9e50', 'Mildly Dirty': '#d99a1b', 'Very Dirty': '#d1453b' }[c] || '#8a9a90');

// Photos are kept in this browser (Cache Storage) by their storage path, so
// each one is downloaded from Supabase once instead of on every visit (the
// free plan allows 5 GB of downloads a month). Grids and map popups use the
// small thumbnail stored next to each photo (photo_1.thumb.jpg, ~25 KB); the
// full photo is only downloaded for the enlarged view. Photos from before
// thumbnails existed show the full photo until the backup makes theirs.
const PHOTO_CACHE = 'civicbuddy-photos-v1';
const FULL_KEEP = 200;   // full photos kept in the browser; thumbnails all
const thumbPathOf = (p) => (p.endsWith('.jpg') ? `${p.slice(0, -4)}.thumb.jpg` : `${p}.thumb.jpg`);
const cacheReq = (kind, path) => new Request(`${location.origin}/photo-cache/${kind}/${encodeURIComponent(path)}`);
const photoUrls = new Map();   // "t:path" / "f:path" -> Promise<object URL>
const fullOrder = [];          // full photos in memory, oldest first
const noThumb = new Set();
let photoCacheP = null;
const openPhotoCache = () => (photoCacheP ||= ('caches' in window ? caches.open(PHOTO_CACHE).catch(() => null) : Promise.resolve(null)));

async function trimFullPhotos(cache) {
  const full = (await cache.keys()).filter((r) => r.url.includes('/photo-cache/full/'));
  for (const r of full.slice(0, Math.max(0, full.length - FULL_KEEP))) await cache.delete(r);
}

// Object URL of the thumbnail of `path` (or the full photo when full=true);
// '' if it cannot be loaded.
function photoSrc(path, full = false) {
  if (!path) return Promise.resolve('');
  const key = `${full ? 'f' : 't'}:${path}`;
  if (photoUrls.has(key)) return photoUrls.get(key);
  const loading = (async () => {
    const cache = await openPhotoCache();
    const tries = full ? [['full', path]] : [['thumb', thumbPathOf(path)], ['full', path]];
    if (cache) {
      for (const [kind, file] of tries) {
        const hit = await cache.match(cacheReq(kind, file));
        if (hit) return URL.createObjectURL(await hit.blob());
      }
    }
    for (const [kind, file] of tries) {
      if (kind === 'thumb' && noThumb.has(path)) continue;
      if (kind === 'full' && lowData) continue;   // low-data mode: no full photos
      const { data: blob } = await client.storage.from('survey-photos').download(file);
      if (!blob) { if (kind === 'thumb') noThumb.add(path); continue; }
      countEgress(blob.size);
      if (cache) {
        try {
          await cache.put(cacheReq(kind, file), new Response(blob, { headers: { 'Content-Type': blob.type || 'image/jpeg' } }));
          if (kind === 'full') trimFullPhotos(cache);
        } catch { /* browser storage full: still show it */ }
      }
      return URL.createObjectURL(blob);
    }
    return '';
  })().catch(() => '');
  photoUrls.set(key, loading);
  loading.then((url) => {
    if (!url) { photoUrls.delete(key); return; }
    if (!full) return;
    // Only the last few full photos stay in memory.
    fullOrder.push(key);
    while (fullOrder.length > 8) {
      const old = fullOrder.shift();
      photoUrls.get(old)?.then((u) => u && URL.revokeObjectURL(u));
      photoUrls.delete(old);
    }
  });
  return loading;
}

// Fills every <img data-path> inside `el` with its thumbnail.
function fillPhotos(el) {
  el.querySelectorAll('img[data-path]').forEach((img) => {
    photoSrc(img.dataset.path).then((src) => { if (src) img.src = src; else img.classList.add('broken'); });
  });
}

let map = null;
async function loadMap() {
  if (!map) {
    map = L.map('map', { zoomControl: true }).setView([22.5, 88.37], 12);
    L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
      maxZoom: 19, attribution: '&copy; OpenStreetMap contributors',
    }).addTo(map);
  }
  setTimeout(() => map.invalidateSize(), 50);
  if (map._loaded && map._cbLoaded) return;
  try {
    const rows = await loadMapRows();
    const bounds = [];
    let count = 0;
    for (const s of rows) {
      for (const p of s.survey_data?.points || []) {
        if (p.latitude == null || p.longitude == null) continue;
        const c = cleanlinessOf(p);
        const m = L.circleMarker([p.latitude, p.longitude], {
          radius: 8, color: '#fff', weight: 2, fillColor: cleanColor(c), fillOpacity: 0.95,
        }).addTo(map);
        const items = pointItems(s, p);
        m.bindPopup(`<b>${esc(s.survey_id)} · Point ${esc(p.point_number)}</b><br>${esc(p.area || 'Unknown Area')}<br>
          ${when(p.captured_at)}${p.accuracy_m != null ? ` · ±${Math.round(p.accuracy_m)} m` : ''}<br>
          Cleanliness: ${esc(c || 'not rated')} · ${(p.photos || []).length} photos${(p.landmarks || []).length ? ` · ${p.landmarks.length} landmarks` : ''}
          ${items.length ? `<div class="pop-gal"><div class="ph-slot">Loading photo…</div>
            <div class="pop-nav"><button type="button" class="pop-prev">‹</button><span class="pop-count"></span><button type="button" class="pop-next">›</button></div></div>` : ''}`);
        if (items.length) m.on('popupopen', (e) => popupGallery(e.popup.getElement(), items));
        bounds.push([p.latitude, p.longitude]);
        count++;
      }
    }
    if (bounds.length) map.fitBounds(bounds, { padding: [30, 30], maxZoom: 16 });
    $('map-title').textContent = `Survey map · ${count} points`;
    map._cbLoaded = true;
  } catch (e) {
    $('map-title').textContent = `Survey map · could not load: ${e.message}`;
  }
}

// All photos + landmark photos of one survey point, in a common shape.
function pointItems(s, p) {
  const out = [];
  const add = (x, kind, n) => x?.storage_path && out.push({
    path: x.storage_path, kind, survey: s.survey_id, point: p.point_number, n,
    area: p.area || '', date: p.captured_at,
    clean: x.cleanliness || null,
    caption: kind === 'landmark'
      ? [x.name, x.type, x.cleanliness, (x.garbage_types || []).join(', ')].filter(Boolean).join(' · ')
      : [x.cleanliness, (x.garbage_types || []).join(', ')].filter(Boolean).join(' · '),
  });
  (p.photos || []).forEach((x, i) => add(x, 'photo', x.photo_number ?? i + 1));
  (p.landmarks || []).forEach((x, i) => add(x, 'landmark', x.landmark_number ?? i + 1));
  return out;
}
const itemLabel = (x) => `${x.kind === 'landmark' ? 'Landmark' : 'Photo'} ${x.n}`;

// Map popup: step through every photo of the point; tap to enlarge.
function popupGallery(el, items) {
  if (!el) return;
  let i = 0;
  const show = async () => {
    const x = items[i];
    el.querySelector('.pop-count').textContent = `${i + 1} / ${items.length} · ${itemLabel(x)}`;
    el.querySelector('.pop-prev').disabled = i === 0;
    el.querySelector('.pop-next').disabled = i === items.length - 1;
    const shown = i;
    const url = await photoSrc(x.path);
    if (shown !== i) return; // moved on while it loaded
    const slot = el.querySelector('.ph-slot, .pop-img');
    if (slot && url) slot.outerHTML = `<img class="pop-img" src="${url}" alt="" title="Tap to enlarge">`;
    el.querySelector('.pop-img')?.addEventListener('click', () => openLightbox(i, items));
  };
  el.querySelector('.pop-prev').onclick = (e) => { e.stopPropagation(); if (i > 0) { i--; show(); } };
  el.querySelector('.pop-next').onclick = (e) => { e.stopPropagation(); if (i < items.length - 1) { i++; show(); } };
  show();
}

let photoItems = [];
let photoFiltered = [];
async function loadPhotos() {
  if (photoItems.length) return;
  $('photo-grid').innerHTML = '<p class="empty">Loading…</p>';
  try {
    const rows = await loadMapRows();
    for (const s of rows) for (const p of s.survey_data?.points || []) photoItems.push(...pointItems(s, p));
    photoItems.sort((a, b) => String(b.date || '').localeCompare(String(a.date || '')));
    $('photo-survey').innerHTML = '<option value="">All surveys</option>' +
      [...new Set(photoItems.map((x) => x.survey))].map((id) => `<option>${esc(id)}</option>`).join('');
    filterPhotos();
  } catch (e) {
    $('photo-grid').innerHTML = `<p class="empty">Could not load photos: ${esc(e.message)}</p>`;
  }
}

const dayKey = (d) => { if (!d) return 'unknown'; const t = new Date(d); return isNaN(t) ? 'unknown' : t.toLocaleDateString('en-CA'); };
function dayLabel(key) {
  if (key === 'unknown') return 'Date unknown';
  const today = new Date().toLocaleDateString('en-CA');
  const y = new Date(Date.now() - 864e5).toLocaleDateString('en-CA');
  if (key === today) return 'Today';
  if (key === y) return 'Yesterday';
  return new Date(`${key}T12:00:00`).toLocaleDateString(undefined, { weekday: 'short', day: 'numeric', month: 'long', year: 'numeric' });
}

// Photos grouped by day, newest first. Only the latest day is shown;
// "Load more" adds the next day each time.
let photoGroups = [];
let photoDaysShown = 0;
function filterPhotos() {
  const sv = $('photo-survey').value, kind = $('photo-kind').value, clean = $('photo-clean').value;
  photoFiltered = photoItems.filter((x) => (!sv || x.survey === sv) && (!kind || x.kind === kind) &&
    (!clean || (clean === 'none' ? !x.clean : x.clean === clean)));
  $('photo-title').textContent = `Photos · ${photoFiltered.length}`;
  $('photo-grid').innerHTML = '';
  photoGroups = [];
  photoDaysShown = 0;
  photoFiltered.forEach((x, i) => {
    const k = dayKey(x.date);
    if (!photoGroups.length || photoGroups[photoGroups.length - 1].key !== k) photoGroups.push({ key: k, from: i, to: i });
    photoGroups[photoGroups.length - 1].to = i;
  });
  if (!photoGroups.length) { $('photo-grid').innerHTML = '<p class="empty">No photos match.</p>'; $('photo-more').hidden = true; return; }
  showNextDay();
}

function showNextDay() {
  const g = photoGroups[photoDaysShown++];
  if (!g) return;
  $('photo-grid').insertAdjacentHTML('beforeend', `<section class="ph-day" data-from="${g.from}" data-to="${g.to}">
      <h3>${esc(dayLabel(g.key))} <small class="muted">${g.to - g.from + 1} photos</small></h3>
      <div class="photo-grid-day"><p class="empty">Loading…</p></div></section>`);
  renderDay($('photo-grid').lastElementChild);
  const next = photoGroups[photoDaysShown];
  $('photo-more').hidden = !next;
  if (next) $('photo-more').textContent = `Load more · ${dayLabel(next.key)} (${next.to - next.from + 1} photos)`;
}
$('photo-more').addEventListener('click', showNextDay);

async function renderDay(sec) {
  const from = Number(sec.dataset.from), to = Number(sec.dataset.to);
  const list = photoFiltered.slice(from, to + 1);
  const grid = sec.querySelector('.photo-grid-day');
  grid.style.minHeight = '';
  grid.innerHTML = list.map((x, i) => `
    <figure class="ph" data-i="${from + i}"><img data-path="${esc(x.path)}" alt="">
      <figcaption><b>${esc(x.survey.slice(-6))} · P${esc(x.point)} · ${itemLabel(x)}</b>
      ${esc(x.area)}${x.caption ? `<br><span class="tag" style="background:${cleanColor(x.clean)}22;color:${cleanColor(x.clean)}">${esc(x.caption)}</span>` : ''}
      </figcaption></figure>`).join('');
  fillPhotos(grid);
}

let lbIndex = 0;
let lbList = [];
async function openLightbox(i, list = lbList) {
  lbList = list;
  if (!lbList.length) return;
  lbIndex = Math.max(0, Math.min(i, lbList.length - 1));
  const x = lbList[lbIndex];
  $('lb-cap').textContent = `${lbIndex + 1} / ${lbList.length} · ${x.survey} · Point ${x.point} · ${itemLabel(x)} · ${x.area} · ${when(x.date)}${x.caption ? ` · ${x.caption}` : ''}`;
  $('lightbox').hidden = false;
  // Thumbnail straight away, then the full photo.
  const still = () => lbList[lbIndex] === x;
  const thumb = await photoSrc(x.path);
  if (!still()) return;
  $('lb-img').src = thumb || '';
  const full = await photoSrc(x.path, true);
  if (still() && full) $('lb-img').src = full;
  else if (still() && lowData) $('lb-cap').textContent += ` · Low-data mode: full photos are paused until ${lowDataUntil || 'the monthly reset'}`;
}

$('photo-grid').addEventListener('click', (e) => {
  const f = e.target.closest('.ph');
  if (f) openLightbox(Number(f.dataset.i), photoFiltered);
});
['photo-survey', 'photo-kind', 'photo-clean'].forEach((id) => $(id).addEventListener('change', filterPhotos));
$('lb-close').addEventListener('click', () => { $('lightbox').hidden = true; });
$('lb-prev').addEventListener('click', () => openLightbox(lbIndex - 1));
$('lb-next').addEventListener('click', () => openLightbox(lbIndex + 1));
document.addEventListener('keydown', (e) => {
  if ($('lightbox').hidden) return;
  if (e.key === 'Escape') $('lightbox').hidden = true;
  if (e.key === 'ArrowLeft') openLightbox(lbIndex - 1);
  if (e.key === 'ArrowRight') openLightbox(lbIndex + 1);
});


// ------------------------------------------------------------ admins

async function loadAdmins() {
  $('admin-table').innerHTML = '<tr><td class="empty">Loading…</td></tr>';
  try {
    const admins = await api('listAdmins');
    $('admin-table').innerHTML = `<thead><tr><th>Email</th><th>Role</th><th>Added</th><th>Added by</th><th></th></tr></thead><tbody>` +
      admins.map((a) => `<tr><td><b>${esc(a.email)}</b></td>
        <td><span class="pill ${a.owner ? 'info' : a.role === 'viewer' ? 'warn' : 'ok'}">${a.owner ? 'Owner' : a.role === 'viewer' ? 'Viewer' : 'Admin'}</span></td>
        <td>${a.owner ? '—' : when(a.added_at)}</td><td class="small muted">${esc(a.added_by || (a.owner ? 'ADMIN_EMAILS secret' : ''))}</td>
        <td>${a.owner ? '' : `<button class="btn danger" data-rm="${esc(a.email)}">Remove</button>`}</td></tr>`).join('') + '</tbody>';
    document.querySelectorAll('[data-rm]').forEach((b) => b.addEventListener('click', async () => {
      if (!confirm(`Remove ${b.dataset.rm} from the dashboard admins?`)) return;
      b.disabled = true;
      try { await api('removeAdmin', { email: b.dataset.rm }); toast(`Removed ${b.dataset.rm}.`); loadAdmins(); }
      catch (e) { toast(e.message); b.disabled = false; }
    }));
  } catch (e) {
    $('admin-table').innerHTML = `<tr><td class="empty">${esc(e.message)}</td></tr>`;
  }
}

$('admin-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const email = $('admin-email').value.trim();
  const btn = e.target.querySelector('button');
  btn.disabled = true;
  try {
    const r = $('admin-role').value;
    await api('addAdmin', { email, role: r });
    toast(`${email} added as ${r === 'viewer' ? 'viewer (Map, Photos, Releases)' : 'admin (everything)'}.`);
    $('admin-email').value = '';
    loadAdmins();
  } catch (err) { toast(err.message); }
  finally { btn.disabled = false; }
});

// ------------------------------------------------------------
// Full export with ORIGINAL photos (admins only). GitHub builds the ZIP
// from the Google Drive backup; this shows its progress and the link.

const adminApi = api;

let exportTimer = null;
function showExport(row) {
  const box = document.getElementById('fx-status');
  const btn = document.getElementById('fx-start');
  clearTimeout(exportTimer);
  if (!row) { box.innerHTML = ''; btn.disabled = false; return; }
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const when = new Date(row.created_at).toLocaleString();
  if (row.status === 'ready') {
    box.innerHTML = `<p class="fx-ok"><b>✓ Ready</b> · ${esc(row.message)} · made ${esc(when)}</p>
      <p><a class="btn btn-primary" href="${esc(row.link || row.view_link)}" target="_blank" rel="noopener">Open in Google Drive</a>
      <a class="fx-link" href="${esc(row.view_link)}" target="_blank" rel="noopener">exports folder</a></p>
      <p class="fx-note">Private: it opens only with the Google account that owns the CivicBuddy backup (in Drive: CivicBuddy-Backup → exports). Use ⬇ Download in Drive. Kept for 7 days.
      <button class="link-button" type="button" id="fx-again">Make a new export</button></p>`;
    btn.hidden = true;
    document.getElementById('fx-again').onclick = () => startExport(true);
  } else if (row.status === 'failed') {
    box.innerHTML = `<p class="fx-bad"><b>✕ Export failed</b> · ${esc(row.message || '')}</p>`;
    btn.hidden = false; btn.disabled = false;
  } else {
    box.innerHTML = `<div class="progress"><div class="progress-head"><p>${esc(row.message || 'Waiting for GitHub to start…')}</p><b>…</b></div>
      <div class="progress-bar"><span class="fx-indeterminate"></span></div></div>
      <p class="fx-note">This takes a few minutes. You can leave this page open or come back later.</p>`;
    btn.hidden = true;
    exportTimer = setTimeout(async () => {
      try { showExport(await adminApi('exportStatus', { id: row.id })); } catch { showExport(row); }
    }, 8000);
  }
}

async function startExport(fresh = false) {
  const btn = document.getElementById('fx-start');
  btn.disabled = true;
  try { showExport(await adminApi('requestExport', { fresh })); }
  catch (e) { document.getElementById('fx-status').innerHTML = `<p class="fx-bad">${e.message}</p>`; btn.disabled = false; btn.hidden = false; }
}

document.getElementById('fx-start').addEventListener('click', () => startExport(false));
let fxLoaded = false;
function initFullExport() {
  if (fxLoaded || role === 'viewer') return;
  fxLoaded = true;
  adminApi('exportStatus').then((last) => {
    if (last && (last.status !== 'ready' || Date.now() - new Date(last.created_at) < 20 * 3600e3)) showExport(last);
  }).catch(() => {});
}
