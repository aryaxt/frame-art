"""Publish the painting catalog, previews and full images to Firebase Storage.

Usage: python3 -I tools/publish_catalog.py <folder with full-size <id>.jpg files> [--dry-run]

Every app (iOS, Android, Mac, Windows) loads the collection from here at launch, so adding a
painting is: put its JPEG and previews in place, update gallery/art.json, run this script.
No app rebuild is needed. The gallery artifact still bundles its previews (its CSP blocks other
sites), so rebuild and republish it too (see CLAUDE.md, "Every change goes to every platform").

Bucket layout (gs://frame-art-app.firebasestorage.app, public read via storage.rules):
  catalog/catalog.json   the list; `version` goes up by one whenever the list changes
  images/<id>.jpg        3840x2160 full image
  thumbs/<id>.jpg        560x315 preview (frameart/ui/t)
  previews/<NN>.zip      thumbs for ids NN*50+1 .. NN*50+50, so a phone can fetch 50 at once
Read URL for a path p: CATALOG_BASE + quote(p, safe="") + "?alt=media"
Uploads use your own gcloud login; nothing in the apps can write.
"""
import io
import json
import subprocess
import sys
import tempfile
import zipfile
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUCKET = "gs://frame-art-app.firebasestorage.app"
CATALOG_BASE = "https://firebasestorage.googleapis.com/v0/b/frame-art-app.firebasestorage.app/o/"
ZIP_BASE = "https://github.com/aryaxt/frame-art/releases/download/images-v1/"
CATEGORIES = ["Famous Masterpieces", "Oil Paintings", "Watercolors", "Abstract & Modern", "Japanese Woodblock"]
LONG = "public, max-age=31536000"   # images never change under an id (a changed image gets a new id or a re-upload)
SHORT = "public, max-age=300"


def gcloud(*args, capture=False):
    r = subprocess.run(["gcloud", "storage", *args], capture_output=True, text=True)
    if r.returncode != 0 and not capture:
        sys.exit(f"gcloud storage {' '.join(args[:2])} failed:\n{r.stderr}")
    return r


def remote_names(prefix):
    r = gcloud("ls", f"{BUCKET}/{prefix}/", capture=True)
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


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dry = "--dry-run" in sys.argv
    if len(args) != 1:
        sys.exit(__doc__)
    full = Path(args[0])
    art = json.loads((ROOT / "gallery" / "art.json").read_text())
    thumbs = ROOT / "frameart" / "ui" / "t"
    zips = json.loads((ROOT / "gallery" / "zips.meta.json").read_text())

    missing = [a["id"] for a in art if not (full / f"{a['id']}.jpg").exists() or not (thumbs / f"{a['id']}.jpg").exists()]
    if missing:
        sys.exit(f"missing full image or thumb for {len(missing)} ids, e.g. {missing[:5]}")

    # Full images and single thumbs: only what the bucket doesn't have yet.
    have_img, have_th = remote_names("images"), remote_names("thumbs")
    force = set(a for a in sys.argv if a.startswith("--force="))
    forced = {i for f in force for i in f.split("=", 1)[1].split(",")}
    upload([full / f"{a['id']}.jpg" for a in art if f"{a['id']}.jpg" not in have_img or a["id"] in forced], "images", LONG, dry)
    upload([thumbs / f"{a['id']}.jpg" for a in art if f"{a['id']}.jpg" not in have_th or a["id"] in forced], "thumbs", LONG, dry)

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

    # Catalog: bump the version only when the list itself changed.
    entries = [{k: a[k] for k in ("id", "a", "t", "c", "f", "z") if k in a} | {"p": f"{(int(a['id']) - 1) // 50:02d}"} for a in art]
    old = gcloud("cat", f"{BUCKET}/catalog/catalog.json", capture=True)
    try:
        prev = json.loads(old.stdout)
    except ValueError:
        prev = {"version": 0, "art": None}
    version = prev["version"] if prev.get("art") == entries else prev["version"] + 1
    catalog = {
        "version": version,
        "updated": date.today().isoformat() if version != prev["version"] else prev.get("updated"),
        "count": len(entries),
        "base": CATALOG_BASE,
        "paths": {"image": "images/{id}.jpg", "thumb": "thumbs/{id}.jpg", "previews": "previews/{p}.zip"},
        "categories": CATEGORIES,
        "zips": [z | {"url": ZIP_BASE + z["n"]} for z in zips],
        "art": entries,
    }
    with tempfile.TemporaryDirectory() as tmp:
        p = Path(tmp) / "catalog.json"
        p.write_text(json.dumps(catalog, ensure_ascii=False, separators=(",", ":")))
        upload([p], "catalog", SHORT, dry)
    print(f"catalog v{version}: {len(entries)} paintings" + (" (dry run, nothing uploaded)" if dry else ""))


if __name__ == "__main__":
    main()
