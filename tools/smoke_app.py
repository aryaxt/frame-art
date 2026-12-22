"""Check a packaged app really loads the online catalog. Runs in the build, before the download is replaced.

Usage: python tools/smoke_app.py <path to the FrameArt executable>
Starts it with an empty data folder and an old 5-work list saved, then waits for the full list to arrive.
The offline copy inside the app would otherwise hide a broken connection. No TV is contacted by request.
"""
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main():
    home = Path(tempfile.mkdtemp())
    data = home / {"darwin": "Library/Application Support/Frame Art", "win32": "Frame Art"}.get(sys.platform, ".frame-art")
    data.mkdir(parents=True)
    old = json.loads((ROOT / "frameart/ui/catalog.json").read_text(encoding="utf-8"))
    # Same version as the bundled copy, so the app starts on these 5; only a real download brings the rest.
    old["art"] = old["art"][:5]
    (data / "catalog.json").write_text(json.dumps(old), encoding="utf-8")
    env = os.environ | {"HOME": str(home), "APPDATA": str(home), "FRAMEART_NO_BROWSER": "1",
                        "SSL_CERT_FILE": str(home / "none.pem"), "SSL_CERT_DIR": str(home / "none")}   # as on a customer's machine: no developer certificates
    app = subprocess.Popen([sys.argv[1]], env=env)
    n = None
    try:
        for _ in range(60):
            time.sleep(1)
            try:
                port = json.loads((data / "port.json").read_text())["port"]
                with urllib.request.urlopen(f"http://127.0.0.1:{port}/catalog.json", timeout=5) as r:
                    n = len(json.load(r)["art"])
            except (OSError, ValueError):
                continue
            if n > 5:
                print(f"OK: loaded {n} works from the online catalog")
                return
    finally:
        app.kill()
        log = data / "frameart.log"
        print(log.read_text(errors="replace") if log.exists() else "no log written")
    sys.exit(f"FAILED: the app never loaded the online catalog (works shown: {n})")


if __name__ == "__main__":
    main()
