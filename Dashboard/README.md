# CivicBuddy Dashboard

Admin dashboard at **https://civicbuddy.onrender.com/dashboard/** (admins only).

| Section | Shows | Controls |
|---|---|---|
| Overview | latest version, survey/point/photo/user totals, Supabase storage gauge, health, last backups | Refresh |
| Releases | all releases with notes and downloads, build pipeline step by step (like GitHub) | **Release a new version** |
| Backup & checks | every backup / storage-check run with its steps, Google Drive backup history (when, what, storage %) | **Full backup / Storage check / Dry run**, **Free-space switch** |
| Surveys | all surveys with surveyor, areas, points, photos, landmarks, interviews | **Delete survey** (+ photos) |
| Users | accounts, last sign-in, surveys | **Block / unblock** |

## Files

- `web/` – the page (index.html, dashboard.css, dashboard.js). Render copies it to `/dashboard` (see `render.yaml`).
- `supabase/functions/admin/index.ts` – secure server function; checks the admin email, holds the GitHub token.
- `supabase/setup.sql` – `backup_runs` table + `storage_usage()` function. `BackUp/backup.py` writes one row per run.

## One-time setup

1. **SQL:** Supabase → SQL Editor → run `supabase/setup.sql`.
2. **GitHub token:** GitHub → Settings → Developer settings → Fine-grained tokens → *Generate*:
   repository `shekhargayen/civicBuddy`, permissions **Actions: Read and write**, **Contents: Read and write**,
   **Variables: Read and write** (Metadata read is automatic). Copy it.
3. **Edge Function:** Supabase → Edge Functions → *Deploy a new function* → *Via Editor* → name **`admin`** →
   paste `supabase/functions/admin/index.ts` → Deploy.
4. **Secrets:** Supabase → Edge Functions → Secrets → add
   `ADMIN_EMAILS` = `you@gmail.com,shekharg.cse.pg@jadavpuruniversity.in` and `GITHUB_TOKEN` = the token.
5. **Sign-in redirect:** Supabase → Authentication → URL Configuration → Redirect URLs → add
   `https://civicbuddy.onrender.com/dashboard/`.
6. **Render:** if the site is not managed by `render.yaml`, set Settings → Build Command to
   `mkdir -p webpage/dashboard && cp -R Dashboard/web/. webpage/dashboard/`.

Never put the GitHub token or service-role key in `web/`; they live only in Supabase secrets.
