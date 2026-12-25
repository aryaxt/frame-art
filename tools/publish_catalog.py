"""Publish the painting catalog, previews and full images to Firebase Storage.

Usage: python3 -I tools/publish_catalog.py <folder with the NEW full-size <id>.jpg files> [--dry-run]
       python3 -I tools/publish_catalog.py --snapshot     (only refresh the offline copies inside the apps)

Every app (iOS, Android, Mac, Windows) loads the collection from here at launch, so adding a
picture is: put its JPEG and previews in place, update gallery/art.json, run this script.
No app rebuild is needed. New categories go at the end of gallery/categories.json. The folder only
needs full-size files the bucket doesn't have yet. The gallery website loads it too.

Bucket layout (gs://frame-art-app.firebasestorage.app, public read via storage.rules):
  catalog/catalog.json   the list; `version` goes up by one whenever the list changes
  images/<id>.jpg        3840x2160 full image
  thumbs/<id>.jpg        560x315 preview (frameart/ui/t)
  previews/<id>.jpg      800x450 preview (gallery/previews), for the website's viewer
  previews/<NN>.zip      thumbs for ids NN*50+1 .. NN*50+50, so a phone can fetch 50 at once
Read URL for a path p: CATALOG_BASE + quote(p, safe="") + "?alt=media"
Uploads use your own gcloud login; nothing in the apps can write.
"""
import io
import json
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import zipfile
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUCKET = "gs://frame-art-app.firebasestorage.app"
CATALOG_BASE = "https://firebasestorage.googleapis.com/v0/b/frame-art-app.firebasestorage.app/o/"
ZIP_BASE = "https://github.com/aryaxt/frame-art/releases/download/images-v1/"
# Offline copies shipped inside the apps, used only until the first successful load.
SNAPSHOTS = [ROOT / "frameart/ui/catalog.json", ROOT / "ios/FrameArt/Resources/catalog.json"]
LONG = "public, max-age=31536000"   # images never change under an id (a changed image gets a new id or a re-upload)
SHORT = "public, max-age=300"


def gcloud(*args, capture=False):
    r = subprocess.run(["gcloud", "storage", *args], capture_output=True, text=True)
    if r.returncode != 0 and not capture:
        sys.exit(f"gcloud storage {' '.join(args[:2])} failed:\n{r.stderr}")
    return r


def remote_names(prefix):
    r = gcloud("ls", f"{BUCKET}/{prefix}/", capture=True)
    if r.returncode != 0 and "matched no objects" not in r.stderr:
        sys.exit(f"couldn't list {prefix}/ (is gcloud signed in?):\n{r.stderr}")
    return {line.rsplit("/", 1)[-1] for line in r.stdout.split() if line.strip()}


def upload(files, prefix, cache, dry):
    if not files:
        return
    print(f"  {prefix}/: uploading {len(files)} file(s)")
    if dry:
        return
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as lst:
        lst.write("\n".join(str(f) for f in files))
    r = subprocess.run(["gcloud", "storage", "cp", "-I", f"{BUCKET}/{prefix}/", f"--cache-control={cache}"],
                       stdin=open(lst.name), capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"upload to {prefix}/ failed:\n{r.stderr[-2000:]}")


def live_catalog():
    url = f"{CATALOG_BASE}catalog%2Fcatalog.json?alt=media"
    try:
        with urllib.request.urlopen(url, timeout=30) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        if e.code != 404:
            raise
        return {"version": 0}   # first publish


def covers(art):
    """The picture on each category's tile: gallery/covers.json, or the category's first work."""
    chosen = json.loads((ROOT / "gallery" / "covers.json").read_text())
    out = []
    for i, name in enumerate(json.loads((ROOT / "gallery" / "categories.json").read_text())):
        ids = [a["id"] for a in art if a["c"] == i]
        out.append(chosen[name] if chosen.get(name) in ids else (ids[0] if ids else None))
    return out


def build_catalog(art):
    """The catalog for gallery/art.json; `version` goes up only when the list or categories changed."""
    zips = json.loads((ROOT / "gallery" / "zips.meta.json").read_text())
    entries = [{k: a[k] for k in ("id", "a", "t", "c", "f", "z") if k in a} | {"p": f"{(int(a['id']) - 1) // 50:02d}"} for a in art]
    new = {
        "count": len(entries),
        "base": CATALOG_BASE,
        "paths": {"image": "images/{id}.jpg", "thumb": "thumbs/{id}.jpg", "previews": "previews/{p}.zip", "view": "previews/{id}.jpg"},
        "categories": json.loads((ROOT / "gallery" / "categories.json").read_text()),
        "covers": covers(art),
        "zips": [z | {"url": ZIP_BASE + z["n"]} for z in zips],
        "art": entries,
    }
    live = live_catalog()
    if all(live.get(k) == v for k, v in new.items()):
        return {"version": live["version"], "updated": live.get("updated")} | new
    return {"version": live["version"] + 1, "updated": date.today().isoformat()} | new


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dry, snapshot = "--dry-run" in sys.argv, "--snapshot" in sys.argv
    if len(args) != (0 if snapshot else 1):
        sys.exit(__doc__)
    art = json.loads((ROOT / "gallery" / "art.json").read_text())
    thumbs = ROOT / "frameart" / "ui" / "t"
    catalog = build_catalog(art)
    text = json.dumps(catalog, ensure_ascii=False, separators=(",", ":"))
    if not dry:
        for p in SNAPSHOTS:
            p.write_text(text)
    if snapshot:
        return print(f"offline copies updated: v{catalog['version']}, {len(art)} works")
    full = Path(args[0])

    # Full images and single thumbs: only what the bucket doesn't have yet.
    have_img, have_th = remote_names("images"), remote_names("thumbs")
    forced = {i for a in sys.argv if a.startswith("--force=") for i in a.split("=", 1)[1].split(",")}
    missing = [a["id"] for a in art if not (thumbs / f"{a['id']}.jpg").exists()
               or ((f"{a['id']}.jpg" not in have_img or a["id"] in forced) and not (full / f"{a['id']}.jpg").exists())]
    if missing:
        sys.exit(f"missing full image or thumb for {len(missing)} ids, e.g. {missing[:5]}")
    upload([full / f"{a['id']}.jpg" for a in art if f"{a['id']}.jpg" not in have_img or a["id"] in forced], "images", LONG, dry)
    upload([thumbs / f"{a['id']}.jpg" for a in art if f"{a['id']}.jpg" not in have_th or a["id"] in forced], "thumbs", LONG, dry)

    views, have_view = ROOT / "gallery" / "previews", remote_names("previews")
    upload([views / f"{a['id']}.jpg" for a in art if f"{a['id']}.jpg" not in have_view or a["id"] in forced], "previews", LONG, dry)

    # Preview bundles: rebuilt every time (small), uploaded every time.
    groups = {}
    for a in art:
        groups.setdefault((int(a["id"]) - 1) // 50, []).append(a["id"])
    with tempfile.TemporaryDirectory() as tmp:
        out = []
        for n, ids in sorted(groups.items()):
            p = Path(tmp) / f"{n:02d}.zip"
            with zipfile.ZipFile(p, "w", zipfile.ZIP_STORED) as z:   # JPEGs don't compress further
                for i in ids:
                    z.write(thumbs / f"{i}.jpg", f"{i}.jpg")
            out.append(p)
        upload(out, "previews", SHORT, dry)

    # The list goes last, so no app ever sees a picture that isn't there yet.
    with tempfile.TemporaryDirectory() as tmp:
        p = Path(tmp) / "catalog.json"
        p.write_text(text)
        upload([p], "catalog", SHORT, dry)
    print(f"catalog v{catalog['version']}: {len(art)} works" + (" (dry run, nothing uploaded)" if dry else ""))


if __name__ == "__main__":
    main()
