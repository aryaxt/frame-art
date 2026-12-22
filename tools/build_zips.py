"""Build download zips for the images-v1 release from gallery/art.json (`z`) and gallery/zips.meta.json.

Usage: python3 -I tools/build_zips.py <folder with full-size <id>.jpg files> <output folder> <name prefix>
E.g. prefix "AI-Generated" builds every AI-Generated-part-NN-of-NN.zip. Files unzip to Frame Art/<f>.
"""
import json
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    full, out, prefix = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
    art = json.loads((ROOT / "gallery" / "art.json").read_text())
    out.mkdir(parents=True, exist_ok=True)
    for n, meta in enumerate(json.loads((ROOT / "gallery" / "zips.meta.json").read_text())):
        if not meta["n"].startswith(prefix):
            continue
        works = [a for a in art if a.get("z") == n]
        with zipfile.ZipFile(out / meta["n"], "w", zipfile.ZIP_STORED) as z:   # JPEGs don't compress further
            for a in works:
                z.write(full / f"{a['id']}.jpg", f"Frame Art/{a['f']}")
        print(f"{meta['n']}: {len(works)} works, {(out / meta['n']).stat().st_size / 1e6:.0f} MB")


if __name__ == "__main__":
    main()
