"""Find (and optionally trim) stray strips along the edges of paintings: bits of frame, canvas edge, paper or wall
that a museum photo includes and the 16:9 centre crop didn't remove.

Usage:
  python3 -I tools/trim_edges.py report <folder> [out.json]   # list images with edge strips
  python3 -I tools/trim_edges.py fix <folder> <ids-or-paths.json>   # trim those, keep 3840x2160

How it works: on a small copy, walk in from each side. A row/column belongs to a strip if it is nearly a single
colour along its length (low spread) or is a sharp straight line, and the strip ends where real painting begins.
Trimming crops the strips, then crops the other axis evenly to keep 16:9, then resizes to 3840x2160.
At most MAX_TRIM (10%) of a side is removed; anything needing more is reported as "needs review", not trimmed.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

W, H = 3840, 2160
SMALL = (960, 540)
SCAN = 0.12       # look at most 12% in from each side
MAX_TRIM = 0.10   # never trim more than 10% from one side automatically
FLAT = 14.0       # a line whose colour spread is below this is "flat"


def strip_depth(lines):
    """lines: (n, len, 3), line 0 at the edge. A frame, canvas edge or wall leaves a straight boundary: at one offset,
    nearly every pixel along the line jumps in colour. Return the offset of the deepest such boundary (0 if none)."""
    d = np.abs(np.diff(lines, axis=0)).max(axis=2)          # (n-1, len) colour jump between line i and i+1
    coherent = (d > 22).mean(axis=1)                         # share of the line that jumps at this offset
    hits = np.nonzero(coherent > 0.6)[0]
    return int(hits.max()) + 1 if len(hits) else 0


def detect(path):
    im = Image.open(path)
    im.draft("RGB", SMALL)
    a = np.asarray(im.convert("RGB").resize(SMALL), dtype=np.float32)
    h, w = a.shape[:2]
    sx, sy = int(w * SCAN), int(h * SCAN)
    sides = {
        "left": strip_depth(a[:, :sx].transpose(1, 0, 2)),
        "right": strip_depth(a[:, ::-1][:, :sx].transpose(1, 0, 2)),
        "top": strip_depth(a[:sy]),
        "bottom": strip_depth(a[::-1][:sy]),
    }
    # as fractions of the full image
    return {k: round(v / (w if k in ("left", "right") else h), 4) for k, v in sides.items()}


def fix(path):
    s = detect(path)
    if max(s.values()) == 0:
        return "clean"
    if max(s.values()) > MAX_TRIM:
        return f"needs review {s}"
    im = Image.open(path).convert("RGB")
    w, h = im.size
    pad = 0.004  # trim a hair past the strip so no sliver remains
    l = int(w * (s["left"] + pad if s["left"] else 0)); r = w - int(w * (s["right"] + pad if s["right"] else 0))
    t = int(h * (s["top"] + pad if s["top"] else 0)); b = h - int(h * (s["bottom"] + pad if s["bottom"] else 0))
    cw, ch = r - l, b - t
    # back to 16:9 by trimming the longer axis evenly
    if cw / ch > W / H:
        nw = round(ch * W / H); l += (cw - nw) // 2; r = l + nw
    else:
        nh = round(cw * H / W); t += (ch - nh) // 2; b = t + nh
    im.crop((l, t, r, b)).resize((W, H), Image.LANCZOS).save(path, "JPEG", quality=92, optimize=True, progressive=True)
    return f"trimmed {s}"


def main():
    mode, folder = sys.argv[1], Path(sys.argv[2])
    files = [p for p in sorted(folder.rglob("*.jpg")) if not any(x.startswith(".") for x in p.relative_to(folder).parts)]
    if mode == "report":
        out = {}
        for p in files:
            s = detect(p)
            if max(s.values()) > 0:
                out[str(p.relative_to(folder))] = s
        print(f"{len(out)} of {len(files)} have edge strips")
        if len(sys.argv) > 3:
            json.dump(out, open(sys.argv[3], "w"), indent=1)
    elif mode == "fix":
        wanted = set(json.load(open(sys.argv[3])))
        for p in files:
            rel = str(p.relative_to(folder))
            if rel in wanted:
                r1 = fix(p)
                r2 = fix(p) if r1.startswith("trimmed") else ""   # a second pass catches double borders
                print(rel, r1, r2)


if __name__ == "__main__":
    main()
