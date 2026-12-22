"""Build the gallery website into firebase/site/.

Usage: python3 -I tools/build_gallery.py
Reads gallery/page.html (template), gallery/upload-prompt.md (copied by "Send to my TV" > Claude Code) and
gallery/site.json: the site's address and its Google Analytics id ("" turns visit counting off).
The page loads the list, categories and previews from the online catalog, so it only needs deploying when the
page itself changes: `firebase deploy --only hosting` from firebase/.
"""
import json
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC, OUT = ROOT / "gallery", ROOT / "firebase" / "site"
CATALOG = "https://firebasestorage.googleapis.com/v0/b/frame-art-app.firebasestorage.app/o/catalog%2Fcatalog.json?alt=media"
SHARE_IMAGE = "2001"   # shown when someone shares the link


def main():
    site = json.loads((SRC / "site.json").read_text())
    ga = site["analytics"]
    if ga and not re.fullmatch(r"G-[A-Z0-9]+", ga):
        raise SystemExit(f"not a Google Analytics id: {ga}")
    tag = (f'<script async src="https://www.googletagmanager.com/gtag/js?id={ga}"></script>'
           f'<script>window.dataLayer=[];function gtag(){{dataLayer.push(arguments)}}gtag("js",new Date());gtag("config","{ga}");</script>') if ga else ""
    fill = {
        "__URL__": site["url"], "__CATALOG__": CATALOG, "__ANALYTICS__": tag,
        "__NOTE__": "This site uses Google Analytics to count visits." if ga else "",
        "__PROMPT__": json.dumps((SRC / "upload-prompt.md").read_text().strip()).replace("</", "<\\/"),
    }
    page = (SRC / "page.html").read_text()
    for k, v in fill.items():
        assert k in page, k
        page = page.replace(k, v)
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "index.html").write_text(page)
    shutil.copy(SRC / "icon.png", OUT / "icon.png")
    shutil.copy(SRC / "previews" / f"{SHARE_IMAGE}.jpg", OUT / "share.jpg")
    print(f"built {OUT} for {site['url']}, visit counting {'on' if ga else 'off'}")


if __name__ == "__main__":
    main()
