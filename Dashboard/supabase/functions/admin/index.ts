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
  const [releases, backupRuns, releaseRuns, variable, runs, usage, surveys, users] =
    await Promise.all([
      gh("/releases?per_page=10"),
      gh("/actions/workflows/backup.yml/runs?per_page=25"),
      gh("/actions/workflows/dart.yml/runs?per_page=10"),
      gh("/actions/variables/FREE_SPACE").catch(() => null),
      admin.from("backup_runs").select("*").order("run_at", { ascending: false }).limit(40),
      admin.rpc("storage_usage"),
      admin.from("surveys").select("id, user_id, created_at, survey_data"),
      admin.auth.admin.listUsers({ perPage: 1000 }),
    ]);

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

// Runs that are queued or running right now, in any workflow (Live jobs).
async function liveRuns() {
  const [running, queued, waiting] = await Promise.all(
    ["in_progress", "queued", "waiting"].map((st) => gh(`/actions/runs?status=${st}&per_page=20`).catch(() => null)),
  );
  return [running, queued, waiting].flatMap((r) => r?.workflow_runs ?? []).map(runView);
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
  if (paths.length) await admin.storage.from(PHOTO_BUCKET).remove(paths);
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
      if (action !== "runJobs") return json({ error: "Viewers can only see Map, Photos and Releases" }, 403);
    }

    switch (action) {
      case "overview": return json({ role, ...(await overview(admin)) });
      case "runJobs": return json(await runJobs(Number(p.runId)));
      case "workflows": return json(await workflows());
      case "live": return json(await liveRuns());
      case "dispatch": return json(await dispatchWorkflow(Number(p.workflowId), p.inputs ?? {}));
      case "runBackup": return json(await runBackup(p.mode, !!p.dryRun));
      case "setFreeSpace": return json(await setFreeSpace(!!p.on));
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
