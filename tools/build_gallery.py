"""Build the public gallery (the claude.ai artifact) into dist/gallery/.

Usage: python3 -I tools/build_gallery.py
Reads:  gallery/page.html (template; __PROMPT__, __ZIPS__ and __CATS__ are filled in), gallery/categories.json, gallery/zips.meta.json, gallery/upload-prompt.md (copied by "Send to my TV" > Claude Code),
        gallery/art.json, gallery/previews/<id>.jpg (800x450)
Writes: dist/gallery/index.html, art.json, p/NN.json
  p/NN.json holds base64 previews for ids (NN*50+1)..(NN*50+50): the artifact's CSP blocks fetching
  images from other sites, so previews ship inside the artifact as JSON bundles, lazy-loaded.
Then publish dist/gallery/ to the artifact (see CLAUDE.md, "Publishing").
"""
import base64
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC, OUT = ROOT / "gallery", ROOT / "dist" / "gallery"


def main():
    if OUT.exists():
        shutil.rmtree(OUT)
    (OUT / "p").mkdir(parents=True)
    prompt = (SRC / "upload-prompt.md").read_text().strip()
    page = (SRC / "page.html").read_text()
    assert "__PROMPT__" in page
    assert "__ZIPS__" in page
    assert "__CATS__" in page
    page = page.replace("__CATS__", json.dumps(json.loads((SRC / "categories.json").read_text())))
    zips = json.loads((SRC / "zips.meta.json").read_text())
    page = page.replace("__ZIPS__", json.dumps(zips))
    (OUT / "index.html").write_text(page.replace("__PROMPT__", json.dumps(prompt).replace("</", "<\\/")))
    art = json.loads((SRC / "art.json").read_text())
    shutil.copy(SRC / "art.json", OUT / "art.json")
    bundles = {}
    missing = []
    for a in art:
        f = SRC / "previews" / f"{a['id']}.jpg"
        if not f.exists():
            missing.append(a["id"]); continue
        bundles.setdefault((int(a["id"]) - 1) // 50, {})[a["id"]] = base64.b64encode(f.read_bytes()).decode()
    for n, b in sorted(bundles.items()):
        (OUT / "p" / f"{n:02d}.json").write_text(json.dumps(b, separators=(",", ":")))
    print(f"built {OUT}: {len(art)} works, {len(bundles)} preview bundles")
    if missing:
        raise SystemExit(f"missing previews for: {', '.join(missing)}")


if __name__ == "__main__":
    main()
