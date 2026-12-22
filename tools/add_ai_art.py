"""Add new AI-generated art to the collection in one step.

Usage: python3 -I tools/add_ai_art.py <folder> [--no-publish]
<folder> holds the generated images and new.json: [{"file": "x.jpg", "title": "Molten Edge", "style": "Black & Gold"}, ...]
Look at the images first (see CLAUDE.md, "Rules for AI-generated art"): this can't judge taste or repeats.

For each one it crops 3% off (generated images often have a sliver of canvas edge) and fits it to 3840x2160,
checks it, gives it the next id from 2001 up, writes both previews and adds it to gallery/art.json. Then it uploads
the full images to the GitHub release (where everyone downloads them, free) and runs publish_catalog.py, and the
apps and the website show the new art by themselves. Commit the changes afterwards.
Needs `gh` and `gcloud` signed in. New works aren't in the zips until you rebuild those (tools/build_zips.py).
"""
import json
import subprocess
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
CATEGORY = "AI Generated"
REPO, RELEASE = "aryaxt/frame-art", "images-v1"
W, H = 3840, 2160


def fit(src):
    im = Image.open(src).convert("RGB")
    w, h = im.size
    if w < 3000:
        raise ValueError(f"only {w} px wide, needs 3000 or more")
    cw, ch = w * 0.97, h * 0.97
    cw, ch = min(cw, ch * W / H), min(ch, cw * H / W)
    x, y = (w - cw) / 2, (h - ch) / 2
    return im.resize((W, H), Image.LANCZOS, box=(x, y, x + cw, y + ch))


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        sys.exit(__doc__)
    folder = Path(args[0])
    new = json.loads((folder / "new.json").read_text())
    art_file = ROOT / "gallery" / "art.json"
    art = json.loads(art_file.read_text())
    cat = json.loads((ROOT / "gallery" / "categories.json").read_text()).index(CATEGORY)
    titles = {a["t"].lower() for a in art if a["c"] == cat}
    used = json.loads((ROOT / "gallery" / "last_ai_id.json").read_text())   # ids are never reused, even after a removal

    # Check everything before writing anything.
    for n in new:
        t = n["title"]
        if t.lower() in titles:
            sys.exit(f"there is already an AI work called {t!r}")
        if any(c in t for c in '/\\:*?"<>|'):
            sys.exit(f"{t!r} can't be used as a file name")
        titles.add(t.lower())
        if not (folder / n["file"]).is_file():
            sys.exit(f"missing {n['file']}")

    out = folder / "final"
    out.mkdir(exist_ok=True)
    added = []
    for n in new:
        used += 1
        i = str(used)
        try:
            im = fit(folder / n["file"])
        except Exception as e:
            sys.exit(f"{n['file']}: {e}")
        im.save(out / f"{i}.jpg", quality=92, optimize=True)
        added.append(({"id": i, "c": cat, "a": f"AI · {n['style']}", "t": n["title"], "f": f"{CATEGORY}/{n['title']}.jpg"}, im))
    subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "validate_images.py"), str(out)], check=True)

    for a, im in added:
        im.resize((800, 450), Image.LANCZOS).save(ROOT / "gallery" / "previews" / f"{a['id']}.jpg", quality=82, optimize=True)
        im.resize((560, 315), Image.LANCZOS).save(ROOT / "frameart" / "ui" / "t" / f"{a['id']}.jpg", quality=82, optimize=True)
        art.append(a)
        print(f"{a['id']}  {a['t']}  ({a['a']})")
    art_file.write_text(json.dumps(art, ensure_ascii=False, separators=(",", ":")))
    (ROOT / "gallery" / "last_ai_id.json").write_text(f"{used}\n")
    if "--no-publish" not in sys.argv:
        # GitHub first: the website links straight to it, so the list must never name a picture that isn't there yet.
        files = [str(out / f"{a['id']}.jpg") for a, _ in added]
        subprocess.run(["gh", "release", "upload", RELEASE, *files, "--repo", REPO, "--clobber"], check=True)
        subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "publish_catalog.py"), str(out)], check=True)


if __name__ == "__main__":
    main()
