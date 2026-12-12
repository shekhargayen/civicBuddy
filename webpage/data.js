// CivicBuddy "Download data" page: sign in with Google (Supabase, same
// account as the app) and download your own surveys as a ZIP.
//
// The publishable key is public by design (it is also inside the app);
// Supabase's row-level security only returns the signed-in user's surveys
// and photos.

const SUPABASE_URL = 'https://cloibccvjophbgybklut.supabase.co';
const SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_2MGV36gT3YY6aLlnFpBqQA_oe6ZE2fJ';
const PHOTO_BUCKET = 'survey-photos';
const UNKNOWN_AREA = 'Unknown Area';

const client = supabase.createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY);

const $ = (id) => document.getElementById(id);

// ------------------------------------------------------------
// Theme toggle (same as the home page, remembered per browser)
// ------------------------------------------------------------

const root = document.documentElement;
try {
  const saved = localStorage.getItem('civicbuddy-theme');
  if (saved === 'light' || saved === 'dark') root.dataset.theme = saved;
} catch {
  // Storage unavailable; the toggle still works for this visit.
}

document.querySelector('.theme-toggle').addEventListener('click', () => {
  const isDark =
    root.dataset.theme === 'dark' ||
    (!root.dataset.theme && matchMedia('(prefers-color-scheme: dark)').matches);
  root.dataset.theme = isDark ? 'light' : 'dark';
  try {
    localStorage.setItem('civicbuddy-theme', root.dataset.theme);
  } catch {
    // Not remembered; fine.
  }
});

// ------------------------------------------------------------
// Page states
// ------------------------------------------------------------

function showState(name) {
  for (const state of ['loading', 'signed-out', 'signed-in']) {
    $(`state-${state}`).hidden = state !== name;
  }
}

function showMessage(text, isError = false) {
  const el = $('message');
  el.textContent = text;
  el.classList.toggle('error', isError);
  el.hidden = !text;
}

function setProgress(text, fraction) {
  $('progress').hidden = false;
  $('progress-text').textContent = text;
  $('progress-percent').textContent = `${Math.round(Math.min(1, fraction) * 100)}%`;
  $('progress-fill').style.width = `${Math.round(Math.min(1, fraction) * 100)}%`;
}

// ------------------------------------------------------------
// Survey data helpers (format written by the app's SurveyUploader)
// ------------------------------------------------------------

let surveys = [];

function pointsOf(survey) {
  const points = survey.survey_data?.points;
  return Array.isArray(points) ? points : [];
}

function citizensOf(survey) {
  const data = survey.survey_data || {};
  if (Array.isArray(data.citizens)) return data.citizens;
  // App versions up to 1.7.4 saved a single interview.
  return data.citizen ? [data.citizen] : [];
}

function photosOf(point) {
  return Array.isArray(point.photos)
    ? point.photos.filter((p) => p && p.storage_path)
    : [];
}

/** Landmark photos of a point (app v1.8.27+), with name and type. */
function landmarksOf(point) {
  return Array.isArray(point.landmarks)
    ? point.landmarks.filter((l) => l && l.storage_path)
    : [];
}

function landmarkCount(survey) {
  return pointsOf(survey).reduce((sum, p) => sum + landmarksOf(p).length, 0);
}

function photoCount(survey) {
  return pointsOf(survey).reduce((sum, p) => sum + photosOf(p).length, 0);
}

function safeName(text) {
  return String(text).replace(/[^A-Za-z0-9_-]/g, '_');
}

function plural(count, word) {
  return `${count} ${word}${count === 1 ? '' : 's'}`;
}

function dateText(value) {
  const date = value ? new Date(value) : null;
  if (!date || Number.isNaN(date.getTime())) return '';
  const two = (n) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${two(date.getMonth() + 1)}-${two(date.getDate())} ` +
    `${two(date.getHours())}:${two(date.getMinutes())}`;
}

function mapsLink(lat, lng) {
  return lat == null || lng == null
    ? ''
    : `https://www.google.com/maps?q=${lat},${lng}`;
}

function mb(bytes) {
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

// ------------------------------------------------------------
// Photo sizes (read from storage listings, cached per folder)
// ------------------------------------------------------------

const folderSizes = new Map(); // folder -> Promise<Map<file name, bytes>>

function folderOf(path) {
  return path.slice(0, path.lastIndexOf('/'));
}

function listFolder(folder) {
  if (!folderSizes.has(folder)) {
    folderSizes.set(
      folder,
      client.storage
        .from(PHOTO_BUCKET)
        .list(folder, { limit: 1000 })
        .then(({ data }) => new Map((data || []).map((f) => [f.name, f.metadata?.size || 0])))
        .catch(() => new Map()),
    );
  }
  return folderSizes.get(folder);
}

/** Size in bytes of each photo in [surveys]: storage path -> bytes. */
async function photoSizes(list) {
  const paths = list.flatMap((s) => pointsOf(s).flatMap((p) =>
    [...photosOf(p), ...landmarksOf(p)].map((x) => x.storage_path)));
  const sizes = new Map();
  await inParallel([...new Set(paths.map(folderOf))], 6, async (folder) => {
    const files = await listFolder(folder);
    for (const [name, bytes] of files) sizes.set(`${folder}/${name}`, bytes);
  });
  return new Map(paths.map((p) => [p, sizes.get(p) || 0]));
}

/** Rough size of the CSV/JSON files for [list]. */
function dataSize(list) {
  return JSON.stringify(list).length * 3;
}

// ------------------------------------------------------------
// CSV (UTF-8 with BOM so Excel shows Bengali correctly)
// ------------------------------------------------------------

function csvCell(value) {
  if (value == null) return '';
  const text = typeof value === 'object' ? JSON.stringify(value) : String(value);
  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

function toCsv(headers, rows) {
  const lines = [headers, ...rows].map((row) => row.map(csvCell).join(','));
  return '﻿' + lines.join('\r\n') + '\r\n';
}

/**
 * The short label a question starts with ("Visual Cleanliness",
 * "CCTV Intervention"). Older app versions worded questions slightly
 * differently (extra spaces, no Bengali text, ` instead of '), so answers
 * are matched by this label.
 */
function topicOf(question) {
  const text = String(question).replace(/[`\u2019]/g, "'").trim();
  const colon = text.indexOf(':');
  return (colon > 0 ? text.slice(0, colon) : text).replace(/\s+/g, ' ').trim();
}

/**
 * One column per question label, in first-seen order across [answerMaps]
 * (newest survey first, so headers use the current wording).
 */
function questionColumns(answerMaps) {
  const columns = new Map(); // topic -> header text
  for (const answers of answerMaps) {
    if (answers && typeof answers === 'object') {
      for (const question of Object.keys(answers)) {
        const topic = topicOf(question);
        if (!columns.has(topic)) columns.set(topic, question.trim());
      }
    }
  }
  return [...columns].map(([topic, header]) => ({ topic, header }));
}

/** The answer to the question with this label, whatever its wording. */
function answerFor(answers, topic) {
  if (!answers || typeof answers !== 'object') return '';
  for (const [question, answer] of Object.entries(answers)) {
    if (topicOf(question) === topic) return answer ?? '';
  }
  return '';
}

// ------------------------------------------------------------
// Survey list
// ------------------------------------------------------------

function renderSurveys() {
  const list = $('survey-list');
  list.replaceChildren();

  for (const survey of surveys) {
    const points = pointsOf(survey).length;
    const interviews = citizensOf(survey).length;

    const item = document.createElement('li');
    const label = document.createElement('label');
    const box = document.createElement('input');
    box.type = 'checkbox';
    box.checked = true;
    box.value = survey.id;
    box.addEventListener('change', updateSelection);

    const text = document.createElement('div');
    const title = document.createElement('b');
    title.textContent = survey.survey_id;
    if (survey.user_id === currentUserId) {
      const badge = document.createElement('span');
      badge.className = 'badge-mine';
      badge.textContent = 'Yours';
      title.append(' ', badge);
    }
    const meta = document.createElement('small');
    meta.textContent =
      `Submitted ${dateText(survey.ended_at || survey.created_at)} · ` +
      `${plural(points, 'point')} · ${plural(photoCount(survey), 'photo')} · ` +
      `${plural(interviews, 'interview')}`;
    text.append(title, meta);

    label.append(box, text);
    item.append(label);
    list.append(item);
  }

  const any = surveys.length > 0;
  $('survey-area').hidden = !any;
  $('no-surveys').hidden = any;
  const mine = surveys.filter((s) => s.user_id === currentUserId).length;
  $('survey-count').textContent = `All surveys (${surveys.length})`;
  $('survey-summary').textContent =
    `${mine} yours · ${surveys.length - mine} by other surveyors`;
  updateSelection();
}

function selectedSurveys() {
  const ids = new Set(
    [...document.querySelectorAll('#survey-list input:checked')].map((b) => b.value),
  );
  return surveys.filter((s) => ids.has(String(s.id)));
}

let sizeRequest = 0;
let photoBytes = 0; // photos of the current selection

/** Shows the estimated ZIP size for the current selection, and how much
 *  the photos add, so the size is known before photos are ticked. */
async function updateSize() {
  const request = ++sizeRequest;
  const selected = selectedSurveys();
  const sizeEl = $('zip-size');

  if (selected.length === 0) {
    sizeEl.textContent = '';
    photoBytes = 0;
    return;
  }

  const bytes = dataSize(selected);
  photoBytes = 0;
  if (selected.some((s) => photoCount(s) + landmarkCount(s) > 0)) {
    sizeEl.textContent = 'Calculating size…';
    const sizes = await photoSizes(selected);
    if (request !== sizeRequest) return; // Selection changed meanwhile.
    for (const size of sizes.values()) photoBytes += size;
  }
  sizeEl.textContent = $('include-photos').checked
    ? `Estimated ZIP size: ${mb(bytes + photoBytes)} (photos ${mb(photoBytes)})`
    : `Estimated ZIP size: ${mb(bytes)}` + (photoBytes ? ` · photos would add ${mb(photoBytes)}` : '');
}

// Large photo downloads use up the shared monthly allowance: ask first.
const PHOTO_CONFIRM_BYTES = 50 * 1024 * 1024;

$('include-photos').addEventListener('change', updateSize);

function updateSelection() {
  const selected = selectedSurveys();
  const photos = selected.reduce((sum, s) => sum + photoCount(s) + landmarkCount(s), 0);
  $('photo-count').textContent = `(${plural(photos, 'photo')})`;
  updateSize();
  $('download-label').textContent =
    selected.length === 0
      ? 'Select surveys to download'
      : `Download ZIP (${plural(selected.length, 'survey')})`;
  $('download').disabled = selected.length === 0;
  $('toggle-all').textContent =
    selected.length === surveys.length ? 'Select none' : 'Select all';
}

$('toggle-all').addEventListener('click', () => {
  const selectAll = selectedSurveys().length !== surveys.length;
  document.querySelectorAll('#survey-list input').forEach((b) => {
    b.checked = selectAll;
  });
  updateSelection();
});

let currentUserId = null;

/** Every surveyor's surveys (as Supabase's rules allow), newest first. */
async function loadSurveys(user) {
  currentUserId = user.id;
  const { data, error } = await client
    .from('surveys')
    .select('id, user_id, survey_id, status, started_at, ended_at, created_at, survey_data')
    .order('created_at', { ascending: false });

  if (error) throw error;
  surveys = data || [];
  renderSurveys();
}

// ------------------------------------------------------------
// ZIP
// ------------------------------------------------------------

/** Runs [task] over [items], a few at a time. */
async function inParallel(items, limit, task) {
  let next = 0;
  const workers = Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) {
      const index = next++;
      await task(items[index], index);
    }
  });
  await Promise.all(workers);
}

async function buildZip(selected, includePhotos, userEmail) {
  const zip = new JSZip();
  const stamp = new Date().toISOString().slice(0, 10);
  const top = zip.folder(`CivicBuddy_surveys_${stamp}`);

  // One folder per survey; IDs from different surveyors could repeat.
  const folders = new Map();
  const used = new Set();
  for (const survey of selected) {
    let name = safeName(survey.survey_id);
    if (used.has(name)) name = `${name}_${survey.id}`;
    used.add(name);
    folders.set(survey, `surveys/${name}`);
  }

  // Photos to fetch: storage path -> path inside the ZIP.
  const photoJobs = [];
  const photoFiles = new Map();
  for (const survey of selected) {
    const folder = folders.get(survey);
    for (const point of pointsOf(survey)) {
      photosOf(point).forEach((photo, i) => {
        const name = `${folder}/point_${point.point_number}/photo_${photo.photo_number ?? i + 1}.jpg`;
        photoFiles.set(photo.storage_path, name);
        photoJobs.push({ path: photo.storage_path, name });
      });
      landmarksOf(point).forEach((landmark, i) => {
        const name = `${folder}/point_${point.point_number}/landmark_${landmark.landmark_number ?? i + 1}.jpg`;
        photoFiles.set(landmark.storage_path, name);
        photoJobs.push({ path: landmark.storage_path, name });
      });
    }
  }

  // 1. Photos, with progress in MB and percent of the total size.
  const missing = [];
  let downloadedBytes = 0;
  if (includePhotos && photoJobs.length > 0) {
    setProgress('Calculating download size…', 0);
    const sizes = await photoSizes(selected);
    const totalBytes = [...sizes.values()].reduce((a, b) => a + b, 0);
    let doneBytes = 0;
    let done = 0;

    const report = () => {
      const fraction = totalBytes > 0 ? doneBytes / totalBytes : done / photoJobs.length;
      setProgress(
        `Downloading ${mb(doneBytes)} of ${mb(totalBytes)} (${Math.round(fraction * 100)}%) · ` +
          `${done} of ${plural(photoJobs.length, 'photo')}`,
        fraction * 0.9,
      );
    };
    report();

    await inParallel(photoJobs, 4, async (job) => {
      const { data, error } = await client.storage.from(PHOTO_BUCKET).download(job.path);
      if (error || !data) {
        missing.push(job.name);
        doneBytes += sizes.get(job.path) || 0;
      } else {
        top.file(job.name, data, { binary: true, compression: 'STORE' });
        doneBytes += data.size;
        downloadedBytes += data.size;
      }
      done++;
      report();
    });
    // Count toward the monthly download estimate (egress watch).
    if (downloadedBytes > 0) {
      for (let left = downloadedBytes; left > 0; left -= 400_000_000) {
        try {
          await client.rpc('egress_add', { p_source: 'data-page', p_bytes: Math.min(left, 400_000_000) });
        } catch { /* best effort */ }
      }
    }
  }

  setProgress('Writing data files…', 0.92);

  // 2. surveys.csv
  top.file(
    'surveys.csv',
    toCsv(
      ['survey_id', 'status', 'started_at', 'ended_at', 'submitted_at',
        'duration_minutes', 'points', 'photos', 'landmark_photos', 'citizen_interviews', 'surveyor_id',
        'downloaded_by_me'],
      selected.map((s) => {
        const start = new Date(s.started_at);
        const end = new Date(s.ended_at);
        const minutes = Number.isNaN(end - start) ? '' : Math.round((end - start) / 60000);
        return [s.survey_id, s.status, s.started_at, s.ended_at, s.created_at, minutes,
          pointsOf(s).length, photoCount(s), landmarkCount(s), citizensOf(s).length, s.user_id,
          s.user_id === currentUserId ? 'yes' : 'no'];
      }),
    ),
  );

  // 3. points.csv: fixed columns, then one column per surveyor question.
  const allPoints = selected.flatMap((s) => pointsOf(s).map((p) => ({ survey: s, point: p })));
  const pointQuestions = questionColumns(allPoints.map((x) => x.point.surveyor_answers));
  top.file(
    'points.csv',
    toCsv(
      ['survey_id', 'point_number', 'latitude', 'longitude', 'gps_accuracy_m', 'area',
        'captured_at', 'google_maps', 'photo_count', 'photo_files',
        ...pointQuestions.map((q, i) => `Q${i + 1}: ${q.header}`)],
      allPoints.map(({ survey, point }) => {
        const photos = photosOf(point);
        return [
          survey.survey_id, point.point_number, point.latitude, point.longitude,
          point.accuracy_m == null ? '' : Math.round(point.accuracy_m),
          point.area || UNKNOWN_AREA, point.captured_at,
          mapsLink(point.latitude, point.longitude), photos.length,
          photos.map((p) => photoFiles.get(p.storage_path)).join(' | '),
          ...pointQuestions.map((q) => answerFor(point.surveyor_answers, q.topic)),
        ];
      }),
    ),
  );

  // 3b. photos.csv: one row per photo with its tags (app v1.8.25+).
  top.file(
    'photos.csv',
    toCsv(
      ['survey_id', 'point_number', 'photo_number', 'file', 'garbage_types',
        'cleanliness', 'landmark'],
      allPoints.flatMap(({ survey, point }) =>
        photosOf(point).map((photo, i) => [
          survey.survey_id, point.point_number, photo.photo_number ?? i + 1,
          photoFiles.get(photo.storage_path) || photo.storage_path,
          Array.isArray(photo.garbage_types) ? photo.garbage_types.join(' | ') : '',
          photo.cleanliness || '', photo.landmark || '',
        ]),
      ),
    ),
  );

  // 3c. landmarks.csv: one row per landmark photo (app v1.8.27+).
  top.file(
    'landmarks.csv',
    toCsv(
      ['survey_id', 'point_number', 'landmark_number', 'file', 'name', 'type',
        'garbage_types', 'cleanliness', 'point_latitude', 'point_longitude', 'point_area'],
      allPoints.flatMap(({ survey, point }) =>
        landmarksOf(point).map((landmark, i) => [
          survey.survey_id, point.point_number, landmark.landmark_number ?? i + 1,
          photoFiles.get(landmark.storage_path) || landmark.storage_path,
          landmark.name || '', landmark.type || '',
          Array.isArray(landmark.garbage_types) ? landmark.garbage_types.join(' | ') : '',
          landmark.cleanliness || '',
          point.latitude, point.longitude, point.area || '',
        ]),
      ),
    ),
  );

  // 4. citizen_interviews.csv: fixed columns, then one per citizen question.
  const allCitizens = selected.flatMap((s) =>
    citizensOf(s).map((c, i) => ({ survey: s, citizen: c, number: c.interview_number ?? i + 1 })),
  );
  const citizenQuestions = questionColumns(allCitizens.map((x) => x.citizen.answers));
  top.file(
    'citizen_interviews.csv',
    toCsv(
      ['survey_id', 'interview_number', 'occupation', 'gender', 'age', 'latitude',
        'longitude', 'gps_accuracy_m', 'area', 'location_captured_at', 'google_maps',
        ...citizenQuestions.map((q, i) => `Q${i + 1}: ${q.header}`)],
      allCitizens.map(({ survey, citizen, number }) => [
        survey.survey_id, number, citizen.occupation, citizen.gender, citizen.age,
        citizen.latitude, citizen.longitude,
        citizen.accuracy_m == null ? '' : Math.round(citizen.accuracy_m),
        citizen.area || '', citizen.location_captured_at,
        mapsLink(citizen.latitude, citizen.longitude),
        ...citizenQuestions.map((q) => answerFor(citizen.answers, q.topic)),
      ]),
    ),
  );

  // 5. Full JSON, per survey and all together.
  for (const survey of selected) {
    top.file(
      `${folders.get(survey)}/survey.json`,
      JSON.stringify(survey, null, 2),
    );
  }
  top.file('all_surveys.json', JSON.stringify(selected, null, 2));

  // 6. README
  top.file(
    'README.txt',
    [
      'CivicBuddy survey data',
      `Downloaded ${new Date().toISOString()} by ${userEmail}`,
      `${plural(selected.length, 'survey')}, ${plural(allPoints.length, 'point')}, ` +
        `${plural(allCitizens.length, 'citizen interview')}.`,
      '',
      'surveys.csv              One row per survey.',
      'points.csv               One row per survey point, with every surveyor question as a column.',
      'photos.csv               One row per photo: file, garbage types, cleanliness (tags).',
      'landmarks.csv            One row per landmark photo: file, name, type, garbage types, cleanliness, point location.',
      'citizen_interviews.csv   One row per citizen interview, with every citizen question as a column.',
      'surveys/<survey ID>/     survey.json (full data) and photos (point_N/photo_N.jpg).',
      'all_surveys.json         All data exactly as stored in the database.',
      '',
      'Times are UTC (ISO 8601). gps_accuracy_m is the GPS accuracy in metres (blank for',
      'surveys from app versions before 1.8.15).',
      includePhotos ? '' : 'Photos were not included in this download.',
      missing.length ? `\nPhotos that could not be downloaded (${missing.length}):\n${missing.join('\n')}` : '',
    ].join('\n'),
  );

  setProgress('Creating ZIP file…', 0.95);
  const blob = await zip.generateAsync(
    { type: 'blob', compression: 'DEFLATE', compressionOptions: { level: 6 } },
    (meta) => setProgress(
      `Creating ZIP file… ${Math.round(meta.percent)}%`,
      0.95 + (meta.percent / 100) * 0.05,
    ),
  );

  return { blob, name: `CivicBuddy_surveys_${stamp}.zip`, missing };
}

function saveBlob(blob, name) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = name;
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}

$('download').addEventListener('click', async () => {
  const selected = selectedSurveys();
  if (selected.length === 0) return;
  if (
    $('include-photos').checked &&
    photoBytes > PHOTO_CONFIRM_BYTES &&
    !confirm(
      `The photos are ${mb(photoBytes)}. Every download counts toward ` +
        "CivicBuddy's monthly download allowance (5 GB for everyone). " +
        'Download them anyway?',
    )
  ) {
    return;
  }

  const button = $('download');
  button.disabled = true;
  showMessage('');

  try {
    const { data } = await client.auth.getUser();
    const email = data.user?.email || '';
    const { blob, name, missing } = await buildZip(
      selected,
      $('include-photos').checked,
      email,
    );
    saveBlob(blob, name);
    setProgress('Done', 1);
    showMessage(
      missing.length
        ? `Downloaded ${name}. ${plural(missing.length, 'photo')} could not be downloaded; see README.txt in the ZIP.`
        : `Downloaded ${name} (${(blob.size / (1024 * 1024)).toFixed(1)} MB).`,
      missing.length > 0,
    );
  } catch (e) {
    $('progress').hidden = true;
    showMessage(`Download failed: ${e.message || e}`, true);
  } finally {
    updateSelection();
  }
});

// ------------------------------------------------------------
// Sign in / out
// ------------------------------------------------------------

$('sign-in').addEventListener('click', async () => {
  const { error } = await client.auth.signInWithOAuth({
    provider: 'google',
    options: { redirectTo: `${location.origin}${location.pathname}` },
  });
  if (error) showMessage(`Sign-in failed: ${error.message}`, true);
});

$('sign-out').addEventListener('click', async () => {
  await client.auth.signOut();
  surveys = [];
  showMessage('');
  showState('signed-out');
});

/**
 * Low-data mode (CivicBuddy's monthly download estimate passed 95% of
 * Supabase's free 5 GB): photos cannot be included until the cycle resets.
 */
async function checkLowData() {
  try {
    const { data: st, error } = await client.rpc('egress_status');
    if (error || !st?.low_data) return;
    const until = st.resets_on
      ? new Date(`${st.resets_on}T00:00:00Z`).toLocaleDateString(undefined, { day: 'numeric', month: 'long', timeZone: 'UTC' })
      : 'the monthly reset';
    $('include-photos').checked = false;
    $('include-photos').disabled = true;
    document.querySelector('.photo-note').textContent =
      `Photos are paused until ${until}: CivicBuddy has nearly used its monthly download allowance. ` +
      'Survey data can still be downloaded.';
    updateSize();
  } catch {
    // Not set up yet: photos stay available.
  }
}

async function showSignedIn(user) {
  initFullExport();
  checkLowData();
  const meta = user.user_metadata || {};
  $('account-name').textContent = meta.full_name || meta.name || 'Signed in';
  $('account-email').textContent = user.email || '';
  const photo = meta.avatar_url || meta.picture;
  if (photo) {
    $('account-photo').src = photo;
    $('account-photo').hidden = false;
  }

  showState('signed-in');
  $('survey-area').hidden = true;
  $('no-surveys').hidden = true;
  showMessage('Loading your surveys…');

  try {
    await loadSurveys(user);
    showMessage('');
  } catch (e) {
    showMessage(`Could not load your surveys: ${e.message || e}`, true);
  }
}

let shownUserId = null;

async function refresh(session) {
  const user = session?.user;
  if (!user) {
    shownUserId = null;
    showState('signed-out');
    return;
  }
  if (user.id === shownUserId) return;
  shownUserId = user.id;
  await showSignedIn(user);
}

// Handles the return from Google sign-in too (tokens in the URL).
client.auth.onAuthStateChange((_event, session) => {
  // Run outside the auth callback, as Supabase recommends.
  setTimeout(() => refresh(session), 0);
});

client.auth.getSession().then(({ data }) => refresh(data.session));

// ------------------------------------------------------------
// Full export with ORIGINAL photos (admins only). GitHub builds the ZIP
// from the Google Drive backup; this shows its progress and the link.

async function adminApi(action, body = {}) {
  const { data, error } = await client.functions.invoke('admin', { body: { action, ...body } });
  if (error) {
    let msg = error.message;
    try { msg = (await error.context.json()).error || msg; } catch { /* keep */ }
    throw new Error(msg);
  }
  return data;
}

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

// Only admins see the card (the function refuses everyone else).
async function initFullExport() {
  const card = document.getElementById('full-export');
  try {
    const last = await adminApi('exportStatus');
    card.hidden = false;
    document.getElementById('fx-start').onclick = () => startExport(false);
    if (last && (last.status !== 'ready' || Date.now() - new Date(last.created_at) < 20 * 3600e3)) showExport(last);
  } catch { card.hidden = true; }
}
