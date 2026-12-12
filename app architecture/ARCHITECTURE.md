# CivicBuddy architecture

CivicBuddy is a garbage-survey system. Surveyors walk an area with the Android
app, photograph garbage at each location point, tag the photos, interview
citizens, and upload everything to Supabase. Admins look at the results on a
web dashboard, the public can download the data, and a scheduled job backs
everything up to Google Drive and keeps Supabase inside its free plan.

This document describes how those pieces fit together, as of app version
**1.8.31** (December 2026).

Contents

1. [The system at a glance](#1-the-system-at-a-glance)
2. [The Android app](#2-the-android-app)
3. [Recording and uploading a survey](#3-recording-and-uploading-a-survey)
4. [Showing photos: thumbnails and the photo cache](#4-showing-photos-thumbnails-and-the-photo-cache)
5. [Supabase backend](#5-supabase-backend)
6. [Website, data page and dashboard](#6-website-data-page-and-dashboard)
7. [Backup, storage watch and egress watch](#7-backup-storage-watch-and-egress-watch)
8. [Releases and app updates](#8-releases-and-app-updates)
9. [Security and privacy](#9-security-and-privacy)
10. [Repository map](#10-repository-map)

The diagrams are written in Mermaid. GitHub shows them as pictures; in VS Code
use the Markdown preview with a Mermaid extension.

---

## 1. The system at a glance

```mermaid
flowchart LR
    subgraph Phone["Android phone"]
        App["CivicBuddy app<br/>(Flutter)"]
    end

    subgraph Supabase["Supabase (free plan)"]
        Auth["Auth<br/>email + Google"]
        DB[("Postgres<br/>surveys + watch tables")]
        Store[("Storage<br/>bucket survey-photos")]
        Fn["Edge Function<br/>admin"]
        Cron["pg_cron<br/>storage + egress watch"]
    end

    subgraph Render["Render (static site)"]
        Home["Home page"]
        Data["Data download page"]
        Privacy["Privacy page"]
        Dash["Admin dashboard"]
    end

    subgraph GitHub["GitHub"]
        CI["Actions: build, sign,<br/>release APK"]
        Backup["Actions: backup,<br/>storage check, export"]
        Rel["Releases<br/>(APK + notes)"]
    end

    Drive[("Google Drive<br/>backup")]
    FCM["Firebase Cloud<br/>Messaging"]

    App -- sign in --> Auth
    App -- survey rows --> DB
    App -- photos --> Store
    App -- check for update --> Rel
    FCM -- "new version" push --> App

    Data --> Auth
    Data --> DB
    Data --> Store
    Dash --> Fn
    Fn --> DB
    Fn --> Store
    Fn -- start workflows --> Backup

    Cron -- "pg_net: start backup / email" --> Backup
    Backup -- copy photos + CSV --> Drive
    Backup -- previews, thumbnails --> Store
    CI --> Rel
    CI --> FCM
```

| Part | Technology | Where it runs | Code |
|---|---|---|---|
| Survey app | Flutter (Dart), Android | Surveyors' phones | `lib/` |
| Database, sign-in, photo storage | Supabase: Postgres, Auth, Storage | Supabase cloud | `Dashboard/supabase/setup.sql` |
| Admin API | Supabase Edge Function `admin` (Deno, TypeScript) | Supabase cloud | `Dashboard/supabase/functions/admin/index.ts` |
| Home, data and privacy pages | Plain HTML, CSS, JavaScript | Render static site | `webpage/` |
| Admin dashboard | Plain HTML, CSS, JavaScript | Render, at `/dashboard` | `Dashboard/web/` |
| Backup and storage management | Python + rclone | GitHub Actions | `BackUp/`, `.github/workflows/backup.yml` |
| Full export with original photos | Python + rclone | GitHub Actions | `BackUp/export.py`, `.github/workflows/export.yml` |
| App build and release | GitHub Actions | GitHub | `.github/workflows/dart.yml` |
| Update notifications | Firebase Cloud Messaging | Google | `lib/services/update_notifier.dart` |

There is no server of our own. Everything runs on managed services, and the
only always-on logic is inside Supabase (database functions and cron jobs).

---

## 2. The Android app

### 2.1 Layers

The app has two layers and no state-management framework:

- **`lib/presentation/`**: screens, sheets and dialogs (Flutter widgets).
- **`lib/services/`**: everything that talks to the phone or the network.
  Services are mostly classes with static methods. Screens call them
  directly, and listen to a few `ValueNotifier`s / `ChangeNotifier`s for
  live state, such as the upload queue and upload progress.

```mermaid
flowchart TB
    subgraph Presentation["lib/presentation"]
        Login[LoginScreen]
        HomeS[HomeScreen]
        Start[StartSurveyScreen]
        Camera[CameraScreen]
        Tag[PhotoTagSheet / LandmarkSheet]
        Drafts[DraftsScreen]
        Queue[UploadQueueScreen]
        Prev[PreviousSurveysScreen]
        Map[SurveyMapScreen]
        About[AboutScreen]
        Upd[UpdateDialog]
    end

    subgraph Services["lib/services"]
        AuthS[AuthService]
        Loc[LocationService]
        Draft[DraftService]
        UQ[UploadQueue]
        Up[SurveyUploader]
        SS[SurveyService]
        PC[PhotoCache]
        US[UpdateService]
        UN[UpdateNotifier]
        Theme[ThemeService]
        Tags[PhotoTags / LandmarkTags]
    end

    Login --> AuthS
    Start --> Loc
    Start --> Camera
    Start --> Tag
    Start --> Draft
    Start --> UQ
    Start --> Up
    Drafts --> Draft
    Queue --> UQ
    UQ --> Up
    Up --> SS
    Prev --> SS
    Prev --> PC
    Map --> SS
    Map --> PC
    Upd --> US
    SS --> PC
    Tag --> Tags
```

### 2.2 Start-up

`lib/main.dart`:

1. Loads `.env` (Supabase URL and publishable key; written by CI from secrets).
2. `Supabase.initialize(...)`, which restores the saved session if there is one.
3. `ThemeService.init()`: light, dark or system theme, from shared preferences.
4. `UpdateNotifier.start()`: Firebase messaging, subscription to the
   `app_updates` topic. It has a 10-second limit and never blocks start-up.
5. `AuthGate` listens to `onAuthStateChange`: a session shows `HomeScreen`,
   no session shows `LoginScreen`.
6. After the first frame: ask for notification permission (Android 13+),
   then check GitHub for a newer release (section 8), signed in or not.

### 2.3 Screens

| Screen | What it does |
|---|---|
| `LoginScreen` | Email + password sign-up/sign-in, or Google sign-in (`AuthService`). |
| `HomeScreen` | Workspace cards: Start survey, Drafts, Upload from queue, Survey map, Previous surveys; profile menu (theme, about, sign out). |
| `StartSurveyScreen` | The survey itself: location points, garbage photos, landmark photos, tags, citizen interviews, submit. Saves a draft after every change. |
| `CameraScreen` | In-app camera (`camera` package). |
| `PhotoTagSheet` / `LandmarkSheet` | Garbage type and cleanliness of each photo; name and type of each landmark. |
| `LocationPrompt` | Asks the user to turn on location or give permission. |
| `DraftsScreen` | Unfinished surveys stored on the phone; resume or delete. |
| `UploadQueueScreen` | Finished surveys waiting for internet; upload now, pause, progress (`UploadProgressView`). |
| `PreviousSurveysScreen` | The user's uploaded surveys with photo thumbnails; full-screen zoomable viewer; delete. |
| `SurveyMapScreen` | Every surveyed point on OpenStreetMap (`flutter_map`, marker clustering), coloured by cleanliness, with a photo carousel. |
| `AboutScreen` | Version, links, privacy. |
| `UpdateDialog` | "Update available" popup: what's new in every skipped version, download and install. |

### 2.4 Services

| Service | Responsibility | Stores data in |
|---|---|---|
| `AuthService` | Sign up, sign in (email, Google native), sign out. Sign-out also empties the photo cache. | Supabase Auth session |
| `LocationService` | Accurate GPS fix (waits for a good accuracy), area name from the phone's geocoder or, failing that, OpenStreetMap Nominatim. | none |
| `DraftService` | Saves each unfinished survey as JSON plus its photos in its own folder; one write at a time. | App documents folder |
| `UploadQueue` | Finished surveys waiting for upload; network check (Wi-Fi, mobile, offline, with a real DNS lookup); uploads one survey at a time; auto-upload when Wi-Fi appears. | Next to the drafts |
| `SurveyUploader` | Uploads one survey: resize all photos, upload them one by one (pausable, resumable), fill in area names recorded offline, then save the survey row, then delete the local copy. | Temp folder while running |
| `SurveyService` | Supabase calls: compress and upload a photo plus its thumbnail, save/list/delete surveys. | Supabase |
| `PhotoCache` | Downloads each photo once and keeps it on the phone; thumbnails first; low-data mode; counts downloaded bytes (section 4). | `cache/civicbuddyThumbs`, `cache/civicbuddyPhotos` |
| `UpdateService` | Reads GitHub releases, finds the newest APK, lists the changes of every skipped version, downloads the APK. | Temp folder |
| `UpdateNotifier` | Firebase push for new versions; shows one notification at a time. | none |
| `ThemeService` | Light/dark/system theme. | Shared preferences |
| `PhotoTags` / `LandmarkTags` | Fixed lists of garbage types, cleanliness levels and landmark types, so the app, map colours, exports and the ML model use the same labels. | none |

---

## 3. Recording and uploading a survey

### 3.1 Data model

A survey is one row in `public.surveys`. The details live in one JSON column,
`survey_data`, so the form can change without database migrations.

| Column | Meaning |
|---|---|
| `id` | Row id |
| `user_id` | The surveyor (Supabase Auth user) |
| `survey_id` | `SUR-<timestamp>`, made on the phone; unique per user (`user_id, survey_id`) |
| `status` | `completed` |
| `started_at`, `ended_at` | When the surveyor started and submitted, UTC |
| `created_at` | When the row reached Supabase |
| `survey_data` | JSON, below |

```text
survey_data
├── points[]                       one per location point
│   ├── point_number, latitude, longitude, accuracy_m, area, captured_at
│   ├── answers{}                  surveyor's questions about the spot
│   ├── photos[]
│   │   └── storage_path, photo_number, garbage_types, cleanliness
│   └── landmarks[]                optional
│       └── storage_path, landmark_number, name, type
├── citizens[]                     citizen interviews (details + answers, location)
└── citizen                        first interview, for app versions up to 1.7.4
```

Photos are stored in the Supabase Storage bucket **`survey-photos`**:

```text
{user_id}/{survey_id}/point_{n}/photo_{k}.jpg        garbage photo (~2048 px, quality 85)
{user_id}/{survey_id}/point_{n}/photo_{k}.thumb.jpg  its thumbnail (360 px short side, quality 70)
{user_id}/{survey_id}/point_{n}/landmark_{k}.jpg     landmark photo
```

### 3.2 From the field to Supabase

The app is built for poor connectivity. Nothing is lost if the phone goes
offline, the app is closed or the upload stops half-way.

```mermaid
stateDiagram-v2
    [*] --> Draft: Start survey
    Draft --> Draft: add point / photo / tag / interview<br/>(saved to phone after every change)
    Draft --> Submit: Submit
    Submit --> Uploading: "Submit now" and online
    Submit --> Queued: "Save to queue" or offline
    Queued --> Uploading: Wi-Fi appears (auto)<br/>or "Upload" in the queue
    Uploading --> Queued: failure / app closed<br/>(already uploaded photos are kept)
    Uploading --> Done: all photos + survey row saved
    Done --> [*]: local copy deleted
```

```mermaid
sequenceDiagram
    participant S as StartSurveyScreen
    participant D as DraftService (phone)
    participant U as SurveyUploader
    participant SS as SurveyService
    participant ST as Supabase Storage
    participant DB as Supabase Postgres

    S->>D: save draft (JSON + photos) after each change
    S->>U: submit
    U->>U: 1. resize every photo (2048 px, q85) so the total size is known
    loop each photo (pause/resume between photos)
        U->>SS: uploadPhoto
        SS->>ST: upload photo_k.jpg
        SS->>ST: upload photo_k.thumb.jpg (360 px)
        SS->>SS: keep the thumbnail in PhotoCache
    end
    U->>U: 2. look up area names recorded offline
    U->>DB: 3. upsert surveys row (user_id, survey_id)
    DB-->>DB: trigger: storage watch (acts only above 95%)
    U->>D: 4. delete the local draft / queue copy
```

Design choices:

- **Photos first, row last.** A survey row never points at a photo that isn't
  there. If the upload stops, the next attempt skips photos already uploaded.
- **Upsert on `(user_id, survey_id)`.** Submitting the same survey twice
  updates it instead of duplicating it.
- **A thumbnail failure never fails the upload.** The weekly backup makes
  any thumbnails that are missing.

---

## 4. Showing photos: thumbnails and the photo cache

Supabase's free plan allows **5 GB of downloads (egress) per billing cycle**.
Before v1.8.28 every screen downloaded every full photo every time, and egress
reached 139% of the limit. Now:

| | Thumbnail | Full photo |
|---|---|---|
| Size | about 25–40 KB | about 1–1.3 MB |
| Shown in | survey lists, map carousel | the full-screen viewer only |
| Kept on the phone | up to 3000, for 90 days | up to 250, for 30 days |

`PhotoCache` (`lib/services/photo_cache.dart`) and its widget
`SurveyPhotoImage`:

```mermaid
flowchart TD
    A["SurveyPhotoImage(path)"] --> B{"Thumbnail or full photo<br/>already on the phone?"}
    B -- yes --> Show["Show from file<br/>(no download)"]
    B -- no --> C["Ask Supabase: low-data mode?<br/>(egress_status, at most every 10 min)"]
    C --> D["Signed link → download thumbnail<br/>→ save in civicbuddyThumbs"]
    D -- ok --> Show
    D -- "no thumbnail yet" --> E{"Low-data mode?"}
    E -- no --> F["Download full photo<br/>→ save in civicbuddyPhotos"] --> Show
    E -- yes --> P["'Paused' message,<br/>until the cycle resets"]
    D -. "cache itself fails" .-> N["Fallback: show straight<br/>from a signed link"]
    F -. "bytes" .-> K["egress_add('app', bytes)<br/>every 30 s"]
    D -. "bytes" .-> K
```

Details:

- Photos never change after upload, so they are cached by **storage path**,
  not by signed link (a new signed link is made every time).
- If the same photo is on screen twice, it is downloaded only once
  (`_once`).
- A surveyor's own new photos are put in the cache at upload time, so they are
  never downloaded.
- Thumbnails are decoded at about the size they're shown, which keeps memory
  low on long lists.
- Sign-out empties both caches.
- The dashboard does the same in the browser (Cache Storage
  `civicbuddy-photos-v1`, at most 200 full photos).

---

## 5. Supabase backend

### 5.1 What lives in Supabase

| Object | Kind | Purpose |
|---|---|---|
| `surveys` | table | Survey rows (section 3.1). Surveyors read and write their own rows. |
| `survey-photos` | storage bucket | Photos, thumbnails, previews. Private: read through signed links. |
| `backup_runs` | table | One row per backup or storage-check run, shown on the dashboard. Service role only. |
| `dashboard_admins` | table | Admins and viewers added from the dashboard. Owners come from the `ADMIN_EMAILS` secret. |
| `data_exports` | table | Requests and results of full exports with original photos. |
| `storage_watch` | table (1 row) | State of the storage watch. |
| `egress_counter` | table | Bytes downloaded per day per source (app, dashboard, data page, backup, export). |
| `egress_watch` | table (1 row) | State of the egress watch: cycle start (day 11), estimate, low-data flag, calibration. |
| `storage_usage()` | function | Bytes per bucket, for the storage gauge. |
| `storage_watch_run()`, `_tick()`, `_on_upload()` | functions + triggers | Storage watch (section 7.2). |
| `egress_add()`, `egress_status()`, `egress_watch_run()`, `egress_calibrate()` | functions | Egress watch (section 7.3). |
| `civicbuddy-storage-watch` | pg_cron job | Every 15 minutes. |
| `civicbuddy-egress-watch` | pg_cron job | At minutes 7, 22, 37 and 52 of every hour. |
| Vault secret `github_token` | secret | Lets the database start GitHub workflows (through pg_net). |

Everything except the `surveys` table and the bucket is created by
`Dashboard/supabase/setup.sql`, which can safely be run again.

### 5.2 The `admin` Edge Function

The dashboard never uses the service key. It sends the signed-in user's token
to the `admin` Edge Function, which checks the role and then works with the
service key on the server.

| Role | Who | Can use |
|---|---|---|
| owner | emails in the `ADMIN_EMAILS` secret | everything; cannot be removed from the dashboard |
| admin | added in the dashboard | everything (but cannot remove owners) |
| viewer | added in the dashboard | Map, Photos, Releases (read-only) |

Actions:

| Group | Actions |
|---|---|
| Overview | `overview` (counts, storage, egress per source, last backups), `healthReport`, `live`, `watch` |
| Surveys | `listSurveys`, `deleteSurvey` (also deletes photos and thumbnails) |
| Users and admins | `listUsers`, `setBanned`, `listAdmins`, `addAdmin`, `removeAdmin` |
| Backup and storage | `runBackup`, `runJobs`, `runEstimate`, `workflows`, `dispatch`, `setFreeSpace` |
| Egress | `setEgressUsage` (the "Correct with Supabase's figure" button) |
| Exports | `requestExport`, `exportStatus` |
| Releases | `release`, `changelog` (release history by category, cached 5 minutes) |

---

## 6. Website, data page and dashboard

All three are plain static files on one Render site
(`https://civicbuddy.onrender.com`). `render.yaml` copies `Dashboard/web` into
`webpage/dashboard` at build time. The `render-deploy.yml` workflow redeploys
when `webpage/`, `Dashboard/web/` or `render.yaml` change.

| Page | Path | Who | What |
|---|---|---|---|
| Home | `/` | anyone | What CivicBuddy is, APK download, install guide with screenshots |
| Data download | `/data.html` | signed-in users | Survey list, CSV/JSON download, optional photo ZIP. Photos are off by default; the page shows how much they would add and asks before more than 50 MB; disabled in low-data mode. |
| Privacy | `/privacy.html` | anyone | Privacy policy |
| Dashboard | `/dashboard` | owners, admins, viewers | Overview (storage gauge, egress gauge, health, latest release, last backups), Map, Photos, Surveys, Users, Admins, Backups, Exports, Release history |

The data page talks to Supabase directly with the publishable key and the
user's session, so Supabase's row rules decide what it can read. The dashboard
goes through the `admin` Edge Function.

---

## 7. Backup, storage watch and egress watch

The free plan has two hard limits that matter: **1 GB storage** and **5 GB
egress per billing cycle**. Three mechanisms keep CivicBuddy inside them.

### 7.1 Weekly backup (`BackUp/backup.py`, `backup.yml`)

Runs every Sunday 02:00 IST on GitHub Actions, and whenever the storage watch
starts it.

```mermaid
flowchart TD
    S[Start] --> A["Read all surveys<br/>and list the bucket"]
    A --> B["Export database → CSV + JSON<br/>→ Google Drive"]
    B --> C["Copy new photos → Google Drive<br/>(originals kept forever)"]
    C --> D["Verify: every photo<br/>in Drive with the same size"]
    D --> E{"Storage above limit<br/>and FREE_SPACE on?"}
    E -- yes --> F["Oldest surveys first (older than 7 days):<br/>replace full photo in Supabase<br/>with a 480 px preview<br/>(original is safe in Drive)"]
    E -- no --> G
    F --> G["Make missing thumbnails<br/>(from the Drive originals)"]
    G --> H["Record run in backup_runs,<br/>count egress, email on problems"]
```

Other modes of the same workflow: `check` (storage check), `thumbnails`,
`egress` (sends egress emails), `test-email`.

The **full export** (`export.yml`, started from the dashboard) builds a ZIP
with the **original** photos from Google Drive, so it costs no Supabase egress.
It stays private: no public link.

### 7.2 Storage watch (inside Supabase)

GitHub's schedules are best-effort, so the clock lives in Postgres (pg_cron),
which starts GitHub workflows only when needed.

| Storage used | Action |
|---|---|
| below 80% | nothing |
| 80–90% | storage check once a day, which emails a warning |
| above 90% | start the backup now (frees space down to 70%); again every 2 hours while above 90% |
| above 95% | emergency: also checked after every photo upload and saved survey; backup again every 20 minutes |

### 7.3 Egress watch (inside Supabase)

Supabase has no API for egress, so CivicBuddy counts its own photo downloads:
every client calls `egress_add(source, bytes)`. An admin can correct the
estimate with the figure from Supabase's usage page.

| Downloads this cycle | Action |
|---|---|
| below 80% | nothing |
| 80–95% | warning email (once per cycle) |
| 95% or more | **low-data mode**: app, dashboard and data page show only thumbnails and photos already downloaded; full photos and photo ZIPs pause until the cycle resets (the 11th); email |

```mermaid
sequenceDiagram
    participant C as App / dashboard / data page / backup
    participant DB as Supabase (egress_counter, egress_watch)
    participant Cron as pg_cron (4 times an hour)
    participant GH as GitHub Actions (backup.yml, mode egress)

    C->>DB: egress_add(source, bytes)
    Cron->>DB: egress_watch_run()
    DB->>DB: sum this cycle → percent
    alt 80% or more, first time this cycle
        DB->>GH: start workflow (pg_net + Vault token)
        GH-->>GH: send warning / low-data email
    end
    C->>DB: egress_status() → low_data, resets_on
```

---

## 8. Releases and app updates

```mermaid
flowchart LR
    Dev["Bump version: in pubspec.yaml<br/>push to main"] --> T["dart.yml: analyze + tests"]
    T --> B["Build APK, sign with<br/>the release key (secrets)"]
    B --> V["Verify signing key<br/>(same key = updates install)"]
    V --> R["GitHub release vX.Y.Z<br/>APK + notes from app commits"]
    R --> P["FCM push to topic app_updates<br/>(tag civicbuddy_update)"]
    P --> Phone["Phones: notification"]
    Phone --> Chk["App start: UpdateService<br/>reads /releases (30 newest)"]
    Chk --> Dlg["UpdateDialog: changes of every<br/>skipped version, one install"]
    Dlg --> Inst["Download APK → Android installer"]
```

- A release happens only when `version:` in `pubspec.yaml` changes; other
  pushes only run analysis and tests.
- Release notes list only commits that touched the app
  (`lib android assets pubspec.yaml pubspec.lock`).
- The application ID and signing key never change; otherwise Android refuses
  the update.
- A phone several versions behind is offered the **newest** version directly,
  with the changes of every version it skipped. If the API fails, the app
  falls back to reading the release page.
- Push notifications reuse one tag and one id, so a phone shows at most one
  "update available" notification.

---

## 9. Security and privacy

| Concern | How it is handled |
|---|---|
| Keys | The app and web pages only hold the Supabase **publishable** key. The service key exists only in the Edge Function, GitHub secrets and the local `BackUp/.env` (git-ignored). |
| Who sees which survey | Supabase row rules on `surveys`; the dashboard checks the role in the Edge Function. |
| Photos | Private bucket; every view uses a short-lived signed link. |
| Shared phones | Sign-out deletes cached photos. |
| Public repository and logs | Workflows never print secrets or email addresses (shown as `ab…(n)@domain`). |
| Full export | Original photos are never given a public link. |
| Free-plan limits | Storage watch and egress watch (section 7) prevent Supabase from blocking the project. |

---

## 10. Repository map

```text
my_app/
├── lib/                         Android app (Flutter)
│   ├── main.dart                start-up, themes, AuthGate
│   ├── presentation/            screens, sheets, dialogs
│   └── services/                Supabase, phone storage, location, cache, updates
├── test/                        unit and widget tests (tags, survey service, updates)
├── android/                     Android project (app id, signing, manifest)
├── assets/                      icons and images
├── webpage/                     home page, data download page, privacy page
├── Dashboard/
│   ├── web/                     admin dashboard (served at /dashboard)
│   └── supabase/
│       ├── setup.sql            tables, functions, cron jobs (sections 1–7)
│       └── functions/admin/     Edge Function for the dashboard
├── BackUp/
│   ├── backup.py                backup, storage check, thumbnails, egress emails
│   ├── export.py                full export with original photos
│   └── README.md                backup and storage plan in detail
├── models/                      research: garbage classification models (not in the app)
├── .github/workflows/
│   ├── dart.yml                 test, build, sign, release, push notification
│   ├── backup.yml               weekly backup and its other modes
│   ├── export.yml               full export
│   └── render-deploy.yml        redeploy the website
└── render.yaml                  Render static site
```
