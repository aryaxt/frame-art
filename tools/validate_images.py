"""Check every image before it's added: run this on a folder of new JPEGs and fix or drop anything it lists.

Usage: python3 -I tools/validate_images.py <folder> [<folder> ...]
Checks each *.jpg (recursively): opens cleanly, is a JPEG, exactly 3840x2160, RGB, and not nearly blank.
Exit code 1 if anything fails, so it can gate a script.
"""
import sys
from pathlib import Path

from PIL import Image, ImageStat

W, H = 3840, 2160


def check(p):
    try:
        with Image.open(p) as im:
            if im.format != "JPEG":
                return f"not a JPEG ({im.format})"
            if im.size != (W, H):
                return f"size {im.size[0]}x{im.size[1]}, needs {W}x{H}"
            if im.mode != "RGB":
                return f"colour mode {im.mode}, needs RGB"
            im.draft("RGB", (480, 270))
            sd = ImageStat.Stat(im.convert("L")).stddev[0]
            if sd < 8:
                return f"nearly blank (contrast {sd:.1f})"
            im.load()
    except Exception as e:
        return f"can't open: {e}"
    return None


def main():
    files = [p for d in sys.argv[1:] for p in sorted(Path(d).rglob("*.jpg"))
             if not any(part.startswith(".") for part in p.relative_to(d).parts)]  # skip hidden folders like .thumbs
    bad = [(p, why) for p in files if (why := check(p))]
    for p, why in bad:
        print(f"FAIL {p}: {why}")
    print(f"{len(files) - len(bad)} of {len(files)} OK")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
