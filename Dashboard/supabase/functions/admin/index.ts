// CivicBuddy Dashboard admin API (Supabase Edge Function "admin").
//
// Every request must carry the signed-in user's Supabase token; only emails
// in the ADMIN_EMAILS secret are served. GitHub and service-role keys stay
// here on the server and never reach the browser.
//
// Secrets (Supabase -> Edge Functions -> Secrets):
//   ADMIN_EMAILS   comma-separated admin emails
//   GITHUB_TOKEN   fine-grained token for shekhargayen/civicBuddy with
//                  Actions (read/write), Contents (read/write) and
//                  Variables (read/write)
// SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are provided
// by Supabase automatically.

import { createClient } from "jsr:@supabase/supabase-js@2";

const REPO = "shekhargayen/civicBuddy";
const GH = `https://api.github.com/repos/${REPO}`;
const PHOTO_BUCKET = "survey-photos";
const STORAGE_LIMIT_MB = 1000; // free plan: 1 GB (decimal)

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

const env = (name: string) => Deno.env.get(name) ?? "";

async function gh(path: string, init: RequestInit = {}) {
  const res = await fetch(path.startsWith("http") ? path : `${GH}${path}`, {
    ...init,
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${env("GITHUB_TOKEN")}`,
      "X-GitHub-Api-Version": "2022-11-28",
      "User-Agent": "civicbuddy-dashboard",
      ...(init.headers ?? {}),
    },
  });
  const text = await res.text();
  const body = text ? JSON.parse(text) : null;
  if (!res.ok) {
    throw new Error(`GitHub ${res.status}: ${body?.message ?? text}`.slice(0, 300));
  }
  return body;
}

// Compact view of a workflow run.
const runView = (r: any) => ({
  id: r.id,
  name: r.name,
  event: r.event,
  status: r.status,
  conclusion: r.conclusion,
  created_at: r.created_at,
  updated_at: r.updated_at,
  title: r.display_title,
  url: r.html_url,
});

// ---------------------------------------------------------------- actions

async function overview(admin: any) {
  const [releases, backupRuns, releaseRuns, variable, runs, usage, surveys, users, watch, egress] =
    await Promise.all([
      gh("/releases?per_page=10"),
      gh("/actions/workflows/backup.yml/runs?per_page=25"),
      gh("/actions/workflows/dart.yml/runs?per_page=10"),
      gh("/actions/variables/FREE_SPACE").catch(() => null),
      admin.from("backup_runs").select("*").order("run_at", { ascending: false }).limit(40),
      admin.rpc("storage_usage"),
      admin.from("surveys").select("id, user_id, created_at, survey_data"),
      admin.auth.admin.listUsers({ perPage: 1000 }),
      admin.from("storage_watch").select("*").eq("id", 1).maybeSingle(),
      admin.from("egress_watch").select("*").eq("id", 1).maybeSingle(),
    ]);

  // This cycle's counted downloads per source (app, dashboard, ...).
  const egressSources: Record<string, number> = {};
  if (egress.data?.cycle_start) {
    const { data: rows } = await admin.from("egress_counter").select("source, bytes")
      .gte("day", egress.data.cycle_start);
    for (const r of rows ?? []) egressSources[r.source] = (egressSources[r.source] ?? 0) + Number(r.bytes);
  }

  const buckets = usage.data ?? [];
  const usedBytes = buckets.reduce((s: number, b: any) => s + Number(b.bytes), 0);

  const rows = surveys.data ?? [];
  let points = 0, photos = 0, landmarks = 0, interviews = 0;
  const perUser: Record<string, number> = {};
  for (const s of rows) {
    const d = s.survey_data ?? {};
    for (const p of d.points ?? []) {
      points++;
      photos += (p.photos ?? []).length;
      landmarks += (p.landmarks ?? []).length;
    }
    interviews += Array.isArray(d.citizens) ? d.citizens.length : d.citizen ? 1 : 0;
    perUser[s.user_id] = (perUser[s.user_id] ?? 0) + 1;
  }

  return {
    releases: (releases ?? []).map((r: any) => ({
      tag: r.tag_name, name: r.name, published_at: r.published_at, url: r.html_url,
      body: r.body, downloads: (r.assets ?? []).reduce((s: number, a: any) => s + a.download_count, 0),
    })),
    backupWorkflow: (backupRuns?.workflow_runs ?? []).map(runView),
    releaseWorkflow: (releaseRuns?.workflow_runs ?? []).map(runView),
    freeSpace: variable?.value === "1",
    backupRuns: runs.data ?? [],
    backupRunsError: runs.error?.message ?? null,
    // Supabase's own 15-minute storage watch (setup.sql section 6).
    watch: watch.data ?? null,
    watchError: watch.error?.message ?? null,
    // Estimate of this billing cycle's downloads (setup.sql section 7).
    egress: egress.data ?? null,
    egressError: egress.error?.message ?? null,
    egressSources,
    storage: {
      usedMb: Math.round(usedBytes / 1e5) / 10,
      limitMb: STORAGE_LIMIT_MB,
      buckets,
      error: usage.error?.message ?? null,
    },
    totals: {
      surveys: rows.length, points, photos, landmarks, interviews,
      users: users.data?.users?.length ?? 0,
      surveyors: Object.keys(perUser).length,
    },
  };
}

// Full health report for the Overview's "Run health check" button. Every
// check is timed and reports ok / warn / fail; nothing here changes data.
async function healthReport(admin: any) {
  const checks: any[] = [];
  const check = async (group: string, name: string, fn: () => Promise<{ status?: string; detail: string }>) => {
    const t = Date.now();
    try {
      const r = await fn();
      checks.push({ group, name, status: r.status ?? "ok", detail: r.detail, ms: Date.now() - t });
    } catch (e) {
      checks.push({ group, name, status: "fail", detail: String((e as Error).message ?? e).slice(0, 200), ms: Date.now() - t });
    }
  };
  const site = "https://civicbuddy.onrender.com";
  const page = (url: string) => async () => {
    const res = await fetch(url, { redirect: "follow" });
    await res.body?.cancel();
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    return { detail: `HTTP ${res.status}` };
  };
  let stats: any = null;

  await Promise.all([
    // Supabase
    check("Supabase", "Database", async () => {
      const { count, error } = await admin.from("surveys").select("id", { count: "exact", head: true });
      if (error) throw error;
      return { detail: `${count} surveys readable` };
    }),
    check("Supabase", "Storage bucket", async () => {
      const { data, error } = await admin.storage.from("survey-photos").list("", { limit: 1 });
      if (error) throw error;
      return { detail: `survey-photos reachable (${data.length ? "has files" : "empty"})` };
    }),
    check("Supabase", "Storage space", async () => {
      const { data, error } = await admin.rpc("storage_usage");
      if (error) throw error;
      const mb = (data ?? []).reduce((s: number, b: any) => s + Number(b.bytes), 0) / 1e6;
      const pct = mb / STORAGE_LIMIT_MB * 100;
      return {
        status: pct > 90 ? "fail" : pct > 80 ? "warn" : "ok",
        detail: `${mb.toFixed(1)} of ${STORAGE_LIMIT_MB} MB used (${pct.toFixed(1)}%) · ${(STORAGE_LIMIT_MB - mb).toFixed(1)} MB free`,
      };
    }),
    check("Supabase", "Sign-in (Auth)", async () => {
      const { data, error } = await admin.auth.admin.listUsers({ perPage: 1 });
      if (error) throw error;
      return { detail: `Auth service answering${data?.total ? ` · ${data.total} users` : ""}` };
    }),
    // Backup
    check("Backup", "Last full backup", async () => {
      const { data, error } = await admin.from("backup_runs").select("*").eq("mode", "weekly").eq("dry_run", false)
        .order("run_at", { ascending: false }).limit(1);
      if (error) throw error;
      const r = data?.[0];
      if (!r) return { status: "warn", detail: "No full backup recorded yet" };
      const days = (Date.now() - new Date(r.run_at).getTime()) / 864e5;
      return {
        status: r.status === "failed" ? "fail" : days > 8 ? "warn" : r.status === "warning" ? "warn" : "ok",
        detail: `${r.status} · ${days < 1 ? "today" : `${Math.floor(days)} day(s) ago`} · ${r.surveys ?? "?"} surveys, ${r.photos ?? "?"} photos in Drive${r.drive_folder ? ` · ${r.drive_folder}` : ""}`,
      };
    }),
    check("Backup", "Last GitHub storage check", async () => {
      const { data, error } = await admin.from("backup_runs").select("*").eq("mode", "check")
        .order("run_at", { ascending: false }).limit(1);
      if (error) throw error;
      const r = data?.[0];
      if (!r) return { status: "warn", detail: "No storage check recorded yet" };
      const hours = (Date.now() - new Date(r.run_at).getTime()) / 36e5;
      // GitHub now runs a check only when the storage watch asks for one
      // (or as a 6-hour fallback), so an old check is normal.
      return { status: r.status === "failed" ? "fail" : "ok", detail: `${r.status} · ${Math.round(hours)} h ago${r.message ? ` · ${r.message}` : ""}`.slice(0, 200) };
    }),
    check("Backup", "Storage watch (every 15 min)", async () => {
      const { data: w, error } = await admin.from("storage_watch").select("*").eq("id", 1).maybeSingle();
      if (error) return { status: "fail", detail: "Not set up: run section 6 of setup.sql" };
      if (!w?.checked_at) return { status: "fail", detail: "Has never run: run section 6 of setup.sql" };
      const mins = (Date.now() - new Date(w.checked_at).getTime()) / 6e4;
      const broken = /refused|Missing|No answer/.test(w.last_result ?? "");
      return {
        status: mins > 40 || broken ? "fail" : "ok",
        detail: `Last check ${Math.round(mins)} min ago · ${w.storage_percent}%${w.last_result ? ` · ${w.last_result}` : ""}`.slice(0, 200),
      };
    }),
    check("Backup", "Egress watch (every 15 min)", async () => {
      const { data: w, error } = await admin.from("egress_watch").select("*").eq("id", 1).maybeSingle();
      if (error) return { status: "fail", detail: "Not set up: run section 7 of setup.sql" };
      if (!w?.checked_at) return { status: "fail", detail: "Has never run: run section 7 of setup.sql" };
      const mins = (Date.now() - new Date(w.checked_at).getTime()) / 6e4;
      const broken = /refused|Missing|No answer/.test(w.last_result ?? "");
      const pct = Number(w.egress_percent ?? 0);
      return {
        status: mins > 40 || broken || pct >= 95 ? "fail" : pct >= 80 ? "warn" : "ok",
        detail: `Downloads this cycle about ${(Number(w.used_bytes ?? 0) / 1e9).toFixed(2)} of ${(Number(w.limit_bytes) / 1e9).toFixed(0)} GB (${pct}%)${w.low_data ? " · LOW-DATA MODE" : ""} · checked ${Math.round(mins)} min ago`.slice(0, 200),
      };
    }),
    check("Backup", "Free space automatically", async () => {
      const v = await gh("/actions/variables/FREE_SPACE").catch(() => null);
      return { status: v?.value === "1" ? "ok" : "warn", detail: v?.value === "1" ? "On" : "Off: storage will not be freed" };
    }),
    // GitHub workflows
    (async () => {
      const list = await gh("/actions/workflows?per_page=100").catch(() => null);
      if (!list) { checks.push({ group: "Workflows", name: "GitHub Actions", status: "fail", detail: "GitHub not reachable", ms: 0 }); return; }
      await Promise.all(list.workflows.map((w: any) => check("Workflows", w.name, async () => {
        const runs = await gh(`/actions/workflows/${w.id}/runs?per_page=1`);
        const r = runs.workflow_runs?.[0];
        if (w.state !== "active") return { status: "warn", detail: `Workflow is ${w.state}` };
        if (!r) return { status: "warn", detail: "Never run" };
        const st = r.status !== "completed" ? "ok" : r.conclusion === "success" ? "ok" : r.conclusion === "failure" ? "fail" : "warn";
        return { status: st, detail: `Last run: ${r.status === "completed" ? r.conclusion : r.status} · ${new Date(r.created_at).toUTCString().slice(5, 22)} UTC` };
      })));
    })(),
    // App release
    check("App", "Latest release", async () => {
      const r = await gh("/releases/latest");
      const apk = (r.assets ?? []).find((a: any) => a.name.endsWith(".apk"));
      if (!apk) return { status: "fail", detail: `${r.tag_name}: no APK attached` };
      return { detail: `${r.tag_name} · APK ${(apk.size / 1e6).toFixed(1)} MB · ${apk.download_count} downloads` };
    }),
    // Website
    check("Website", "Home page", page(`${site}/`)),
    check("Website", "Dashboard page", page(`${site}/dashboard/`)),
    check("Website", "Dashboard script", page(`${site}/dashboard/dashboard.js`)),
    check("Website", "App icon", page(`${site}/app-icon.png`)),
    // Totals
    (async () => { try { stats = await overview(admin); } catch { /* shown as missing */ } })(),
  ]);

  const order = ["Supabase", "Backup", "Workflows", "App", "Website"];
  checks.sort((a, b) => order.indexOf(a.group) - order.indexOf(b.group) || a.name.localeCompare(b.name));
  return {
    at: new Date().toISOString(),
    checks,
    summary: {
      ok: checks.filter((c) => c.status === "ok").length,
      warn: checks.filter((c) => c.status === "warn").length,
      fail: checks.filter((c) => c.status === "fail").length,
    },
    stats: stats && {
      totals: stats.totals,
      storage: stats.storage,
      latestVersion: stats.releases?.[0]?.tag ?? null,
      latestReleaseAt: stats.releases?.[0]?.published_at ?? null,
      downloads: stats.releases?.[0]?.downloads ?? 0,
    },
  };
}

// Full export with original photos (admins only): one row per request in
// data_exports; GitHub (export.yml) builds the ZIP from Google Drive and
// fills in the link. A recent export is reused instead of building again.
async function requestExport(admin: any, by: string, fresh: boolean) {
  const since = new Date(Date.now() - 20 * 3600e3).toISOString();
  const { data: recent } = await admin.from("data_exports").select("*").gte("created_at", since)
    .in("status", fresh ? ["queued", "running"] : ["queued", "running", "ready"])
    .order("created_at", { ascending: false }).limit(1);
  if (recent?.[0]) return recent[0];
  const { data: row, error } = await admin.from("data_exports").insert({ requested_by: by }).select().single();
  if (error) throw new Error(error.message);
  try {
    await gh("/actions/workflows/export.yml/dispatches", {
      method: "POST", body: JSON.stringify({ ref: "main", inputs: { export_id: row.id } }),
    });
  } catch (e) {
    await admin.from("data_exports").update({ status: "failed", message: String((e as Error).message) }).eq("id", row.id);
    throw e;
  }
  return row;
}

async function exportStatus(admin: any, id?: string) {
  let q = admin.from("data_exports").select("*");
  q = id ? q.eq("id", id) : q.order("created_at", { ascending: false }).limit(1);
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data?.[0] ?? null;
}

// Runs that are queued or running right now, in any workflow (Live jobs).
async function liveRuns() {
  const [running, queued, waiting] = await Promise.all(
    ["in_progress", "queued", "waiting"].map((st) => gh(`/actions/runs?status=${st}&per_page=20`).catch(() => null)),
  );
  return [running, queued, waiting].flatMap((r) => r?.workflow_runs ?? []).map(runView);
}

// Last check of Supabase's storage watch, for the Live jobs card (small and
// fast: it is read every 2 seconds around each quarter hour).
// The dashboard's "Correct" button: the egress figure from Supabase's usage
// page replaces CivicBuddy's own estimate for the rest of this cycle.
async function setEgressUsage(admin: any, gb: number) {
  if (!Number.isFinite(gb) || gb < 0 || gb > 1000) throw new Error("Enter the egress in GB, e.g. 2.35");
  const { error } = await admin.rpc("egress_calibrate", { p_bytes: Math.round(gb * 1e9) });
  if (error) throw new Error(error.message);
  const { data } = await admin.from("egress_watch").select("*").eq("id", 1).maybeSingle();
  return data;
}

async function watchStatus(admin: any) {
  const { data, error } = await admin.from("storage_watch")
    .select("checked_at, storage_percent, used_mb, last_result, requested_at, request_kind")
    .eq("id", 1).maybeSingle();
  if (error) throw error;
  return data;
}

// How long each job and step took in the last successful run of the same
// workflow (seconds), so the Live jobs card can show a time-based progress
// bar and an estimate of the time left.
const secs = (a?: string, b?: string) =>
  a && b ? Math.max(1, (new Date(b).getTime() - new Date(a).getTime()) / 1000) : 0;
async function runEstimate(runId: number) {
  const run = await gh(`/actions/runs/${runId}`);
  const prev = await gh(`/actions/workflows/${run.workflow_id}/runs?status=success&per_page=10`);
  // Prefer a run started the same way (a scheduled check is quicker than a
  // full backup started by hand), else the latest success.
  const others = (prev?.workflow_runs ?? []).filter((r: any) => r.id !== runId);
  const last = others.find((r: any) => r.event === run.event) ?? others[0];
  if (!last) return null;
  const steps: Record<string, number> = {};
  const jobs: Record<string, number> = {};
  for (const j of await runJobs(last.id)) {
    jobs[j.name] = secs(j.started_at, j.completed_at);
    for (const st of j.steps) steps[`${j.name}/${st.name}`] = secs(st.started_at, st.completed_at);
  }
  return { steps, jobs, total: secs(last.run_started_at ?? last.created_at, last.updated_at) };
}

// Reads a workflow file: its jobs (with "needs" for the graph) and, when it
// can be started by hand, its workflow_dispatch inputs.
function parseWorkflow(text: string) {
  const lines = text.split("\n");
  const jobs: { key: string; name: string; needs: string[] }[] = [];
  let inJobs = false, job: any = null;
  let dispatch: any = null, inDispatch = false, inInputs = false, input: any = null;
  const val = (l: string) => l.slice(l.indexOf(":") + 1).trim().replace(/^["']|["']$/g, "");
  for (const l of lines) {
    if (/^\S/.test(l)) { inJobs = /^jobs:/.test(l); inDispatch = inInputs = false; }
    // on: ... workflow_dispatch:
    if (/^\s{2}workflow_dispatch:/.test(l)) { dispatch = { inputs: [] }; inDispatch = true; inInputs = false; continue; }
    if (inDispatch) {
      if (/^\s{2}\S/.test(l)) { inDispatch = false; }
      else if (/^\s{4}inputs:/.test(l)) { inInputs = true; continue; }
      else if (inInputs && /^\s{6}[\w-]+:\s*$/.test(l)) { input = { name: l.trim().slice(0, -1), type: "string" }; dispatch.inputs.push(input); continue; }
      else if (inInputs && input && /^\s{8}\w+:/.test(l)) {
        const k = l.trim().split(":")[0], v = val(l);
        if (k === "options") input.options = v.replace(/^\[|\]$/g, "").split(",").map((x) => x.trim().replace(/^["']|["']$/g, "")).filter(Boolean);
        else input[k] = v;
        continue;
      }
    }
    if (inJobs) {
      const m = l.match(/^\s{2}([\w-]+):\s*$/);
      if (m) { job = { key: m[1], name: m[1], needs: [] }; jobs.push(job); continue; }
      if (job && /^\s{4}name:/.test(l)) job.name = val(l);
      if (job && /^\s{4}needs:/.test(l)) job.needs = val(l).replace(/^\[|\]$/g, "").split(",").map((x) => x.trim()).filter(Boolean);
    }
  }
  return { jobs, dispatch };
}

// Every GitHub Actions workflow in the repository with its latest runs,
// job graph, run inputs and the progress of the newest run.
async function workflows() {
  const list = await gh("/actions/workflows?per_page=100");
  return Promise.all((list?.workflows ?? []).map(async (w: any) => {
    const [runs, file] = await Promise.all([
      gh(`/actions/workflows/${w.id}/runs?per_page=8`),
      gh(`/contents/${w.path}?ref=main`).catch(() => null),
    ]);
    let parsed = { jobs: [] as any[], dispatch: null as any };
    try { if (file?.content) parsed = parseWorkflow(atob(file.content.replace(/\n/g, ""))); } catch { /* keep empty */ }
    const runList = (runs?.workflow_runs ?? []).map(runView);
    const latestJobs = runList[0] ? await runJobs(runList[0].id).catch(() => []) : [];
    return {
      id: w.id, name: w.name, path: w.path, state: w.state, url: w.html_url,
      graph: parsed.jobs, dispatch: parsed.dispatch,
      runs: runList, latestJobs,
    };
  }));
}

// "Run workflow" from the Workflows section: only workflows that allow
// manual runs, only their declared inputs, always on main.
async function dispatchWorkflow(id: number, inputs: Record<string, unknown>) {
  const w = await gh(`/actions/workflows/${id}`);
  const file = await gh(`/contents/${w.path}?ref=main`);
  const { dispatch } = parseWorkflow(atob(file.content.replace(/\n/g, "")));
  if (!dispatch) throw new Error(`${w.name} cannot be started by hand`);
  const clean: Record<string, string> = {};
  for (const i of dispatch.inputs) {
    if (inputs?.[i.name] === undefined) continue;
    const v = String(inputs[i.name]);
    if (i.options && !i.options.includes(v)) throw new Error(`Invalid value for ${i.name}`);
    clean[i.name] = v;
  }
  await gh(`/actions/workflows/${id}/dispatches`, { method: "POST", body: JSON.stringify({ ref: "main", inputs: clean }) });
  return { started: true };
}

async function runJobs(runId: number) {
  const jobs = await gh(`/actions/runs/${runId}/jobs`);
  return (jobs?.jobs ?? []).map((j: any) => ({
    name: j.name, status: j.status, conclusion: j.conclusion,
    started_at: j.started_at, completed_at: j.completed_at, url: j.html_url,
    steps: (j.steps ?? []).map((s: any) => ({
      number: s.number, name: s.name, status: s.status, conclusion: s.conclusion,
      started_at: s.started_at, completed_at: s.completed_at,
    })),
  }));
}

async function runBackup(mode: string, dryRun: boolean) {
  if (!["weekly", "check"].includes(mode)) throw new Error("mode must be weekly or check");
  await gh("/actions/workflows/backup.yml/dispatches", {
    method: "POST",
    body: JSON.stringify({ ref: "main", inputs: { mode, dry_run: String(!!dryRun) } }),
  });
  return { started: true };
}

async function setFreeSpace(on: boolean) {
  const value = on ? "1" : "0";
  try {
    await gh("/actions/variables/FREE_SPACE", {
      method: "PATCH", body: JSON.stringify({ name: "FREE_SPACE", value }),
    });
  } catch {
    await gh("/actions/variables", {
      method: "POST", body: JSON.stringify({ name: "FREE_SPACE", value }),
    });
  }
  return { freeSpace: on };
}

const b64decode = (s: string) =>
  new TextDecoder().decode(Uint8Array.from(atob(s.replace(/\n/g, "")), (c) => c.charCodeAt(0)));
const b64encode = (s: string) => {
  const bytes = new TextEncoder().encode(s);
  let bin = "";
  bytes.forEach((b) => (bin += String.fromCharCode(b)));
  return btoa(bin);
};

// ---------------------------------------------------------------- release history

// Parts of CivicBuddy shown in the Releases tab. A commit belongs to every
// part whose paths it changed (GitHub's commit path filter). The home page
// gets every file in webpage/ that no other website part claims.
const PARTS = [
  { id: "app", label: "Android app", icon: "📱",
    about: "Each version is built by GitHub Actions and offered to users through the in-app update.",
    paths: ["lib", "android", "assets", "pubspec.yaml", "pubspec.lock", "models", "test",
      "analysis_options.yaml", "ios", "web", "macos", "windows", "linux"] },
  { id: "home", label: "Home page", icon: "🏠",
    about: "civicbuddy.onrender.com; goes live about a minute after the change is pushed.", paths: [] as string[] },
  { id: "data", label: "Data download page", icon: "⬇",
    about: "civicbuddy.onrender.com/data.html; goes live with the push.",
    paths: ["webpage/data.html", "webpage/data.js", "webpage/data.css"] },
  { id: "privacy", label: "Privacy page", icon: "🔒",
    about: "civicbuddy.onrender.com/privacy.html; goes live with the push.", paths: ["webpage/privacy.html"] },
  { id: "dashboard", label: "Dashboard", icon: "▦",
    about: "This dashboard. The page goes live with the push; the admin Edge Function is deployed in Supabase.",
    paths: ["Dashboard/web", "Dashboard/supabase/functions"] },
  { id: "database", label: "Database", icon: "🗄",
    about: "Supabase tables, rules and the storage watch; applied by running setup.sql in Supabase.",
    paths: ["Dashboard/supabase/setup.sql"] },
  { id: "backup", label: "Backup & storage", icon: "☁",
    about: "The Google Drive backup, storage limits, alert emails and the full export; used from the next run.",
    paths: ["BackUp", ".github/workflows/backup.yml", ".github/workflows/export.yml"] },
  { id: "build", label: "Build & deploy", icon: "⚙",
    about: "GitHub Actions app build and the Render website setup.",
    paths: [".github/workflows/dart.yml", ".github/workflows/render-deploy.yml", "render.yaml"] },
  { id: "docs", label: "Docs", icon: "📄", about: "README and security notes.", paths: ["README.md", "SECURITY.md"] },
];
const OTHER_WEB = new Set(PARTS.filter((p) => p.id !== "app").flatMap((p) => p.paths));

// Every page of a GitHub list (at most `max` pages of 100).
async function ghAll(path: string, max = 5) {
  const out: any[] = [];
  for (let page = 1; page <= max; page++) {
    const sep = path.includes("?") ? "&" : "?";
    const items = await gh(`${path}${sep}per_page=100&page=${page}`);
    out.push(...(items ?? []));
    if (!items || items.length < 100) break;
  }
  return out;
}

// Run async jobs a few at a time (GitHub dislikes many parallel requests).
async function pool<T, R>(items: T[], size: number, fn: (x: T) => Promise<R>) {
  const out: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(size, items.length) }, async () => {
    while (next < items.length) { const i = next++; out[i] = await fn(items[i]); }
  }));
  return out;
}

// Commit message body without sign-off lines; email addresses are hidden.
const cleanBody = (msg: string) => msg.split("\n").slice(1)
  .filter((l) => !/^(co-authored-by|signed-off-by):/i.test(l.trim()))
  .join("\n").replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/g, "…")
  .trim().slice(0, 1200);

let changelogCache: { at: number; value: any } | null = null;

async function changelog(fresh = false) {
  // Cached for 5 minutes; Refresh may rebuild it at most every 30 seconds.
  const age = changelogCache ? Date.now() - changelogCache.at : Infinity;
  if (age < (fresh ? 30_000 : 5 * 60_000)) return changelogCache!.value;

  const [commits, tags, releases, webFiles] = await Promise.all([
    ghAll("/commits?sha=main"),
    ghAll("/tags", 3),
    ghAll("/releases", 3),
    gh("/contents/webpage?ref=main").catch(() => []),
  ]);
  const parts = PARTS.map((p) => p.id === "home"
    ? { ...p, paths: (webFiles ?? []).map((f: any) => f.path).filter((f: string) => !OTHER_WEB.has(f)) }
    : p);

  // Which commits touched each path.
  const jobs = parts.flatMap((p) => p.paths.map((path) => ({ part: p.id, path })));
  const hits = await pool(jobs, 8, (j) =>
    ghAll(`/commits?sha=main&path=${encodeURIComponent(j.path).replace(/%2F/g, "/")}`).catch(() => [] as any[]));
  const partsOf: Record<string, Set<string>> = {};
  jobs.forEach((j, i) => {
    for (const c of hits[i]) (partsOf[c.sha] ??= new Set()).add(j.part);
  });

  // History is linear and each tag sits on its release commit, so walking from
  // newest to oldest, every commit belongs to the next tag at or below it.
  const tagOf: Record<string, string> = {};
  for (const t of tags) tagOf[t.commit?.sha] = t.name;
  let version: string | null = null;
  const list = commits.map((c: any) => {
    if (tagOf[c.sha]) version = tagOf[c.sha];
    const msg: string = c.commit?.message ?? "";
    const title = msg.split("\n")[0];
    return {
      sha: c.sha, title, body: cleanBody(msg),
      date: c.commit?.committer?.date ?? c.commit?.author?.date,
      url: c.html_url,
      version,
      bump: /^Release CivicBuddy v\d/.test(title),
      parts: [...(partsOf[c.sha] ?? [])],
    };
  });

  const value = {
    builtAt: new Date().toISOString(),
    parts: parts.map(({ id, label, icon, about }) => ({ id, label, icon, about })),
    releases: releases.filter((r: any) => !r.draft).map((r: any) => ({
      tag: r.tag_name, published_at: r.published_at, url: r.html_url, prerelease: r.prerelease,
      downloads: (r.assets ?? []).reduce((s: number, a: any) => s + a.download_count, 0),
    })),
    commits: list,
  };
  changelogCache = { at: Date.now(), value };
  return value;
}

// Version bump in pubspec.yaml on main = a new release (GitHub Actions builds
// and publishes it).
async function release(version: string, adminEmail: string) {
  if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error("Version must look like 1.8.28");
  const file = await gh("/contents/pubspec.yaml?ref=main");
  const text = b64decode(file.content);
  const m = text.match(/^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$/m);
  if (!m) throw new Error("Could not read the version in pubspec.yaml");
  const current = [m[1], m[2], m[3]].map(Number);
  const next = version.split(".").map(Number);
  const newer = next[0] - current[0] || next[1] - current[1] || next[2] - current[2];
  if (newer <= 0) throw new Error(`Version must be newer than ${current.join(".")}`);
  const build = Number(m[4]) + 1;
  const updated = text.replace(m[0], `version: ${version}+${build}`);
  const commit = await gh("/contents/pubspec.yaml", {
    method: "PUT",
    body: JSON.stringify({
      message: `Release CivicBuddy v${version}\n\nStarted from the CivicBuddy dashboard by ${adminEmail}.`,
      content: b64encode(updated),
      sha: file.sha,
      branch: "main",
    }),
  });
  return { version, build, commit: commit?.commit?.html_url };
}

async function listSurveys(admin: any) {
  const [{ data, error }, users] = await Promise.all([
    admin.from("surveys")
      .select("id, survey_id, user_id, status, started_at, ended_at, created_at, survey_data")
      .order("created_at", { ascending: false }),
    admin.auth.admin.listUsers({ perPage: 1000 }),
  ]);
  if (error) throw new Error(error.message);
  const emails = Object.fromEntries((users.data?.users ?? []).map((u: any) => [u.id, u.email]));
  return (data ?? []).map((s: any) => {
    const d = s.survey_data ?? {};
    const pts = d.points ?? [];
    return {
      id: s.id, survey_id: s.survey_id, user_id: s.user_id, email: emails[s.user_id] ?? "",
      status: s.status, created_at: s.created_at, ended_at: s.ended_at,
      points: pts.length,
      photos: pts.reduce((n: number, p: any) => n + (p.photos ?? []).length, 0),
      landmarks: pts.reduce((n: number, p: any) => n + (p.landmarks ?? []).length, 0),
      interviews: Array.isArray(d.citizens) ? d.citizens.length : d.citizen ? 1 : 0,
      areas: [...new Set(pts.map((p: any) => p.area).filter(Boolean))].slice(0, 4),
    };
  });
}

async function deleteSurvey(admin: any, id: number) {
  const { data: row, error } = await admin.from("surveys").select("id, survey_data").eq("id", id).single();
  if (error || !row) throw new Error(error?.message ?? "Survey not found");
  const paths: string[] = [];
  for (const p of row.survey_data?.points ?? []) {
    for (const x of [...(p.photos ?? []), ...(p.landmarks ?? [])]) {
      if (x?.storage_path) paths.push(x.storage_path);
    }
  }
  const del = await admin.from("surveys").delete().eq("id", id);
  if (del.error) throw new Error(del.error.message);
  // Each photo has a small thumbnail next to it (photo_1.thumb.jpg).
  const thumbs = paths.map((p) => p.endsWith(".jpg") ? `${p.slice(0, -4)}.thumb.jpg` : `${p}.thumb.jpg`);
  if (paths.length) await admin.storage.from(PHOTO_BUCKET).remove([...paths, ...thumbs]);
  return { deleted: id, photosRemoved: paths.length };
}

async function listUsers(admin: any) {
  const [users, surveys] = await Promise.all([
    admin.auth.admin.listUsers({ perPage: 1000 }),
    admin.from("surveys").select("user_id, created_at"),
  ]);
  const counts: Record<string, { n: number; last: string }> = {};
  for (const s of surveys.data ?? []) {
    const c = (counts[s.user_id] ??= { n: 0, last: "" });
    c.n++;
    if (s.created_at > c.last) c.last = s.created_at;
  }
  return (users.data?.users ?? []).map((u: any) => ({
    id: u.id,
    email: u.email,
    name: u.user_metadata?.full_name ?? u.user_metadata?.name ?? "",
    created_at: u.created_at,
    last_sign_in_at: u.last_sign_in_at,
    banned: !!u.banned_until && new Date(u.banned_until) > new Date(),
    surveys: counts[u.id]?.n ?? 0,
    last_survey_at: counts[u.id]?.last || null,
  }));
}

async function setBanned(admin: any, userId: string, banned: boolean, selfId: string) {
  if (userId === selfId) throw new Error("You cannot block your own account");
  const { error } = await admin.auth.admin.updateUserById(userId, {
    ban_duration: banned ? "876000h" : "none",
  });
  if (error) throw new Error(error.message);
  return { userId, banned };
}

async function listAdmins(admin: any, owners: string[]) {
  const { data, error } = await admin.from("dashboard_admins").select("*").order("added_at");
  if (error) throw new Error(error.message);
  return [
    ...owners.map((email) => ({ email, owner: true })),
    ...(data ?? []).filter((a: any) => !owners.includes(a.email))
      .map((a: any) => ({ ...a, owner: false })),
  ];
}

async function addAdmin(admin: any, email: string, by: string, role: string) {
  email = email.trim().toLowerCase();
  if (!["admin", "viewer"].includes(role)) throw new Error("Role must be admin or viewer");
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error("Enter a valid email address");
  const { error } = await admin.from("dashboard_admins").upsert({ email, added_by: by, role });
  if (error) throw new Error(error.message);
  return { added: email };
}

async function removeAdmin(admin: any, email: string, owners: string[], self: string) {
  email = email.trim().toLowerCase();
  if (owners.includes(email)) throw new Error("Owners (ADMIN_EMAILS secret) cannot be removed here");
  if (email === self) throw new Error("You cannot remove yourself");
  const { error } = await admin.from("dashboard_admins").delete().eq("email", email);
  if (error) throw new Error(error.message);
  return { removed: email };
}

// ---------------------------------------------------------------- server

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });

  try {
    const userClient = createClient(env("SUPABASE_URL"), env("SUPABASE_ANON_KEY"), {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await userClient.auth.getUser();
    // Owners come from the ADMIN_EMAILS secret; more admins can be added in
    // the dashboard (dashboard_admins table).
    const owners = env("ADMIN_EMAILS").split(",").map((e) => e.trim().toLowerCase()).filter(Boolean);
    const admin = createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"));
    const email = user?.email?.toLowerCase() ?? "";
    // Role: owner / admin (everything) or viewer (Map, Photos, Releases).
    let role: string | null = email && owners.includes(email) ? "owner" : null;
    if (email && !role) {
      const { data } = await admin.from("dashboard_admins").select("role").eq("email", email).maybeSingle();
      role = data?.role ?? null;
    }
    if (!role) return json({ error: "Not an admin" }, 403);
    const { action, ...p } = await req.json();

    // Viewers: read-only releases (+ build steps); Map and Photos read
    // survey data directly with their own sign-in.
    if (role === "viewer") {
      if (action === "overview") {
        const [releases, releaseRuns, backupRuns] = await Promise.all([
          gh("/releases?per_page=10"),
          gh("/actions/workflows/dart.yml/runs?per_page=10"),
          gh("/actions/workflows/backup.yml/runs?per_page=10"),
        ]);
        return json({
          role,
          releases: (releases ?? []).map((r: any) => ({
            tag: r.tag_name, name: r.name, published_at: r.published_at, url: r.html_url,
            body: r.body, downloads: (r.assets ?? []).reduce((s: number, a: any) => s + a.download_count, 0),
          })),
          releaseWorkflow: (releaseRuns?.workflow_runs ?? []).map(runView),
          // Read-only, for the Live jobs card.
          backupWorkflow: (backupRuns?.workflow_runs ?? []).map(runView),
        });
      }
      if (action === "live") return json(await liveRuns());
      if (action === "watch") return json(await watchStatus(admin));
      if (action === "changelog") return json(await changelog(!!p.fresh));
      if (action !== "runJobs" && action !== "runEstimate") return json({ error: "Viewers can only see Map, Photos and Releases" }, 403);
    }

    switch (action) {
      case "overview": return json({ role, ...(await overview(admin)) });
      case "runJobs": return json(await runJobs(Number(p.runId)));
      case "runEstimate": return json(await runEstimate(Number(p.runId)));
      case "workflows": return json(await workflows());
      case "live": return json(await liveRuns());
      case "watch": return json(await watchStatus(admin));
      case "changelog": return json(await changelog(!!p.fresh));
      case "requestExport": return json(await requestExport(admin, email, !!p.fresh));
      case "exportStatus": return json(await exportStatus(admin, p.id));
      case "healthReport": return json(await healthReport(admin));
      case "dispatch": return json(await dispatchWorkflow(Number(p.workflowId), p.inputs ?? {}));
      case "runBackup": return json(await runBackup(p.mode, !!p.dryRun));
      case "setFreeSpace": return json(await setFreeSpace(!!p.on));
      case "setEgressUsage": return json(await setEgressUsage(admin, Number(p.gb)));
      case "release": return json(await release(String(p.version ?? ""), user.email));
      case "listSurveys": return json(await listSurveys(admin));
      case "deleteSurvey": return json(await deleteSurvey(admin, Number(p.id)));
      case "listUsers": return json(await listUsers(admin));
      case "listAdmins": return json(await listAdmins(admin, owners));
      case "addAdmin": return json(await addAdmin(admin, String(p.email ?? ""), email, String(p.role ?? "admin")));
      case "removeAdmin": return json(await removeAdmin(admin, String(p.email ?? ""), owners, email));
      case "setBanned": return json(await setBanned(admin, String(p.userId), !!p.banned, user.id));
      default: return json({ error: `Unknown action ${action}` }, 400);
    }
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
