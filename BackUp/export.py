"""CivicBuddy full export: all survey data + every ORIGINAL photo, as one ZIP.

Started from the website's Download data page (through the Supabase "admin"
function, which dispatches .github/workflows/export.yml with an export id).

Original photos come from the Google Drive backup (Supabase only keeps
~50 KB previews of older photos). A photo not yet in Drive (uploaded after
the last backup) is still full size in Supabase and is taken from there.

The ZIP is uploaded to Drive (CivicBuddy-Backup/exports/) and stays PRIVATE:
it is never shared. Open it with the Google account that owns the backup.
The data_exports table records where it is. Exports older than 7 days are
deleted.
"""

import json
import os
import shutil
import sys
import tempfile
import zipfile

import backup as b

EXPORT_ID = os.environ.get("EXPORT_ID", "").strip()
KEEP_DAYS = 7


def set_status(**fields) -> None:
    if not EXPORT_ID:
        return
    fields["updated_at"] = b.NOW.isoformat() if "updated_at" not in fields else fields["updated_at"]
    try:
        b.sb("PATCH", f"/rest/v1/data_exports?id=eq.{EXPORT_ID}",
             headers={"Content-Type": "application/json", "Prefer": "return=minimal"},
             data=json.dumps(fields))
    except b.BackupError as e:
        b.log(f"Could not update export status: {e}")


def safe(text: str) -> str:
    return "".join(c if c.isalnum() or c in "-_." else "_" for c in str(text or "survey"))[:80]


def main() -> int:
    work = tempfile.mkdtemp(prefix="cb-export-")
    try:
        set_status(status="running", message="Reading surveys…")
        b.health_check()

        # Old exports (and their links) expire.
        try:
            b.rclone("delete", "--min-age", f"{KEEP_DAYS}d", f"{b.DRIVE}/exports")
        except b.BackupError:
            pass

        surveys = b.fetch_surveys()
        stamp = b.NOW.strftime("%Y-%m-%d_%H%M")
        top = os.path.join(work, f"CivicBuddy_full_export_{stamp}")
        os.makedirs(top)
        b.export_database(surveys, top)
        b.log(f"Database: {len(surveys)} surveys exported")

        # Every photo: storage path -> path inside the ZIP.
        jobs = {}
        used = set()
        for s in sorted(surveys, key=lambda x: x.get("created_at") or "", reverse=True):
            name = safe(s.get("survey_id"))
            if name in used:
                name = f"{name}_{s.get('id')}"
            used.add(name)
            folder = os.path.join(top, "surveys", name)
            os.makedirs(folder, exist_ok=True)
            with open(os.path.join(folder, "survey.json"), "w", encoding="utf-8") as f:
                json.dump(s, f, ensure_ascii=False, indent=1)
            for p in (s.get("survey_data") or {}).get("points") or []:
                n = p.get("point_number")
                for i, x in enumerate(p.get("photos") or []):
                    if x and x.get("storage_path"):
                        jobs[x["storage_path"]] = os.path.join(folder, f"point_{n}", f"photo_{x.get('photo_number') or i + 1}.jpg")
                for i, x in enumerate(p.get("landmarks") or []):
                    if x and x.get("storage_path"):
                        jobs[x["storage_path"]] = os.path.join(folder, f"point_{n}", f"landmark_{x.get('landmark_number') or i + 1}.jpg")

        # Originals from Drive in one rclone call.
        set_status(message=f"Copying {len(jobs)} original photos from Google Drive…")
        in_drive = b.drive_files("photos")
        from_drive = [p for p in jobs if p in in_drive]
        originals = os.path.join(work, "originals")
        os.makedirs(originals)
        if from_drive:
            listing = os.path.join(work, "files.txt")
            with open(listing, "w", encoding="utf-8") as f:
                f.write("\n".join(from_drive))
            b.rclone("copy", f"{b.DRIVE}/photos", originals, "--files-from", listing,
                     "--transfers", "16", "--checkers", "16")

        missing = []
        from_supabase = 0
        for path, dest in jobs.items():
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            src = os.path.join(originals, path)
            if os.path.exists(src):
                shutil.move(src, dest)
                continue
            # Not in Drive yet: new photo, still full size in Supabase.
            try:
                data = b.sb("GET", b.object_url(path), timeout=120).content
                with open(dest, "wb") as f:
                    f.write(data)
                from_supabase += 1
            except b.BackupError:
                missing.append(path)
        b.log(f"Photos: {len(jobs) - from_supabase - len(missing)} originals from Drive, "
              f"{from_supabase} from Supabase, {len(missing)} missing")

        with open(os.path.join(top, "README.txt"), "w", encoding="utf-8") as f:
            f.write("\n".join([
                "CivicBuddy full export (original photos)",
                f"Created {b.NOW.isoformat()}",
                f"{len(surveys)} surveys, {len(jobs) - len(missing)} photos at original size.",
                "",
                "surveys.json / *.csv          All survey data exactly as stored.",
                "surveys/<survey ID>/          survey.json and photos: point_N/photo_N.jpg, landmark_N.jpg",
                "",
                "Photos are the full-size originals from the Google Drive backup.",
                *([f"\nPhotos that could not be found ({len(missing)}):", *missing] if missing else []),
            ]))

        set_status(message="Packing the ZIP…")
        zip_path = os.path.join(work, f"CivicBuddy_full_export_{stamp}.zip")
        with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_STORED, allowZip64=True) as z:
            for dirpath, _, files in os.walk(top):
                for name in files:
                    full = os.path.join(dirpath, name)
                    method = zipfile.ZIP_STORED if name.endswith(".jpg") else zipfile.ZIP_DEFLATED
                    z.write(full, os.path.relpath(full, work), compress_type=method)
        size_mb = round(os.path.getsize(zip_path) / 1e6, 1)

        set_status(message=f"Uploading {size_mb} MB to Google Drive…")
        remote = f"{b.DRIVE}/exports/{os.path.basename(zip_path)}"
        b.rclone("copyto", zip_path, remote)
        # Private Drive addresses (no sharing): only the backup's own account opens them.
        info = json.loads(b.rclone("lsjson", f"{b.DRIVE}/exports", "--files-only", capture=True) or "[]")
        file_id = next((f.get("ID") for f in info if f["Name"] == os.path.basename(zip_path)), "")
        folder = json.loads(b.rclone("lsjson", b.DRIVE, "--dirs-only", capture=True) or "[]")
        folder_id = next((f.get("ID") for f in folder if f["Name"] == "exports"), "")
        link = f"https://drive.google.com/file/d/{file_id}/view" if file_id else ""
        view_link = f"https://drive.google.com/drive/folders/{folder_id}" if folder_id else ""

        set_status(status="ready", link=link, view_link=view_link, size_mb=size_mb,
                   surveys=len(surveys), photos=len(jobs) - len(missing),
                   message=f"{len(surveys)} surveys · {len(jobs) - len(missing)} original photos · {size_mb} MB")
        b.log(f"Export ready: {size_mb} MB")
        return 0
    except Exception as e:  # noqa: BLE001 - report every failure to the page
        message = str(e)[:300]
        b.log(f"FAILED: {message}")
        set_status(status="failed", message=message)
        print(f"::error::{message}")
        return 1
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
