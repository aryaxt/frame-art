"""Download candidate paintings from Wikimedia Commons and turn the ones that fit into 3840x2160 Frame JPEGs.

Usage: python3 -I tools/fetch_paintings.py candidates.json out_dir [Category]
candidates.json: [{"file": "<Commons file name>", "a": "<artist>", "t": "<title>", "links": <sitelinks>}, ...]

Only images that suit the TV are kept (the fit rule, also in CLAUDE.md):
  - source width >= 3000 px
  - source aspect ratio between 1.45 and 2.2 (16:9 is 1.78), so the centre crop loses little
Kept images are centre-cropped to 16:9 and resized to exactly 3840x2160, JPEG quality 92.
Commons rate-limits hard (HTTP 429): this runs slowly on purpose. Run one copy at a time.
"""
import io
import json
import os
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request

from PIL import Image

Image.MAX_IMAGE_PIXELS = None
UA = {"User-Agent": "FrameArtCollector/1.0 (personal, non-commercial)"}
TW, TH = 3840, 2160
MIN_W, MIN_AR, MAX_AR = 3000, 1.45, 2.2


def safe(s, n=80):
    s = unicodedata.normalize("NFC", s)
    s = re.sub(r'[\\/:*?"<>|\n\r\t]+', " ", s).strip()
    s = re.sub(r"\s+", " ", s)
    return s[:n].rstrip(" .,")


def get(url, tries=6):
    for k in range(tries):
        try:
            return urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=180).read()
        except Exception as e:
            code = getattr(e, "code", 0)
            if code == 404:
                return None
            print("retry", code or e, flush=True)
            time.sleep(min(120, 10 * (k + 1) * (3 if code == 429 else 1)))
    return None


def main():
    src, out = sys.argv[1], sys.argv[2]
    default_cat = sys.argv[3] if len(sys.argv) > 3 else None
    rows = json.load(open(src))
    # 1. Ask Commons for size and a 3840-wide download URL, 50 files per request.
    for i in range(0, len(rows), 50):
        chunk = rows[i:i + 50]
        q = urllib.parse.urlencode({"action": "query", "titles": "|".join("File:" + r["file"] for r in chunk),
                                    "prop": "imageinfo", "iiprop": "url|size", "iiurlwidth": TW,
                                    "format": "json", "formatversion": 2})
        data = get("https://commons.wikimedia.org/w/api.php?" + q, tries=8)
        if not data:
            continue
        j = json.loads(data)
        norm = {n["to"]: n["from"] for n in j["query"].get("normalized", [])}
        info = {norm.get(p["title"], p["title"])[5:]: (p.get("imageinfo") or [{}])[0] for p in j["query"]["pages"]}
        for r in chunk:
            ii = info.get(r["file"], {})
            r.update(thumb=ii.get("thumburl") or ii.get("url"), w=ii.get("width", 0), h=ii.get("height", 0))
        time.sleep(3)
    res = []
    for n, r in enumerate(rows):
        cat = default_cat or ("Famous Masterpieces" if r.get("links", 0) >= 20 else "Oil Paintings")
        name = safe(f'{r["a"]} - {r["t"]}') + ".jpg"
        path = os.path.join(out, cat, name)
        r.update(cat=cat, name=name)
        # 2. The fit rule, checked before downloading anything.
        w, h = r.get("w") or 0, r.get("h") or 1
        if w < MIN_W or not MIN_AR <= w / h <= MAX_AR:
            r["status"] = f"skipped: {w}x{h} doesn't fit the TV"
            res.append(r)
            continue
        if os.path.exists(path):
            r["status"] = "ok"; res.append(r); continue
        data = get(r["thumb"]) if r.get("thumb") else None
        if not data:
            r["status"] = "download failed"; res.append(r); print(n, "FAIL", name, flush=True); continue
        try:
            im = Image.open(io.BytesIO(data)).convert("RGB")
        except Exception as e:
            r["status"] = f"bad image: {e}"; res.append(r); continue
        # 3. Centre crop to 16:9, then exactly 3840x2160.
        w, h = im.size
        if w / h > TW / TH:
            nw = round(h * TW / TH); x = (w - nw) // 2; im = im.crop((x, 0, x + nw, h))
        else:
            nh = round(w * TH / TW); y = (h - nh) // 2; im = im.crop((0, y, w, y + nh))
        r["kept"] = round(min((w / h) / (TW / TH), (TW / TH) / (w / h)), 3)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        im.resize((TW, TH), Image.LANCZOS).save(path, "JPEG", quality=92, optimize=True, progressive=True)
        r["status"] = "ok"; res.append(r)
        print(n, "ok", w, h, name, flush=True)
        time.sleep(1.5)
    json.dump(res, open(os.path.join(out, "fetched.json"), "w"), ensure_ascii=False, indent=0)
    print("DONE", sum(1 for r in res if r["status"] == "ok"), "of", len(res))


if __name__ == "__main__":
    main()
