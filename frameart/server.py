"""Frame Art: a local app that shows the gallery in the browser and sends art to a Samsung Frame TV.

It serves the UI on 127.0.0.1 only, with a per-launch key so other web pages can't call it.
"""
import io
import json
import logging
import os
import queue
import secrets
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from . import catalog as catmod
from . import tv as tvmod

log = logging.getLogger("frameart")
VERSION = "1.4.1"
# Full-size images are fetched from here by artwork id (0001.jpg ...).
IMAGE_BASE = os.environ.get("FRAMEART_IMAGE_BASE", "https://github.com/aryaxt/frame-art/releases/download/images-v1/")


def resource_dir():
    base = getattr(sys, "_MEIPASS", None)
    return Path(base) / "frameart" if base else Path(__file__).parent


def data_dir():
    if sys.platform == "darwin":
        d = Path.home() / "Library/Application Support/Frame Art"
    elif os.name == "nt":
        d = Path(os.environ.get("APPDATA", Path.home())) / "Frame Art"
    else:
        d = Path.home() / ".frame-art"
    d.mkdir(parents=True, exist_ok=True)
    (d / "cache").mkdir(exist_ok=True)
    return d


class State:
    def __init__(self):
        self.dir = data_dir()
        self.lock = threading.Lock()
        self.file = self.dir / "state.json"
        try:
            self.data = json.loads(self.file.read_text())
        except Exception:
            self.data = {}
        self.data.setdefault("tv", None)          # {"ip","name","model"}
        self.data.setdefault("uploaded", {})      # ip -> {art_id: content_id}
        self.data.setdefault("local_dir", "")     # optional folder with <Category>/<Artist - Title>.jpg
        self.frame = None
        self.tvs = []
        self.scanning = False
        self.pairing = None                      # None | "waiting" | "ok" | error text
        self.job = {"total": 0, "done": 0, "failed": [], "current": "", "running": False, "stopped": ""}
        self.queue = queue.Queue()
        self.last_ping = time.time()
        if self.data["tv"]:
            self.frame = tvmod.Frame(self.data["tv"]["ip"], str(self.token_path(self.data["tv"]["ip"])))

    def token_path(self, ip):
        return self.dir / f"token-{ip.replace('.', '_')}.txt"

    def save(self):
        with self.lock:
            tmp = self.file.with_suffix(".tmp")
            tmp.write_text(json.dumps(self.data, indent=1))
            tmp.replace(self.file)

    def uploaded(self):
        tv = self.data["tv"]
        return self.data["uploaded"].setdefault(tv["ip"], {}) if tv else {}


S = State()
OWN = S.dir / "own"
OWN.mkdir(exist_ok=True)
MAX_UPLOAD = 80 * 1024 * 1024


def own_list():
    tv = S.data["tv"]
    return S.data.setdefault("own", {}).setdefault(tv["ip"], []) if tv else []


def prepare_photo(data, fit):
    """Your own photo -> a 3840x2160 JPEG for the Frame. fill: crop to fill the screen; fit: whole photo on a soft blurred backdrop."""
    from PIL import Image, ImageFilter, ImageOps
    try:
        import pillow_heif  # iPhone HEIC photos
        pillow_heif.register_heif_opener()
    except Exception:
        pass
    Image.MAX_IMAGE_PIXELS = 300_000_000
    im = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
    W, H = 3840, 2160
    if fit == "fit":
        bg = ImageOps.fit(im, (W // 16, H // 16), Image.BILINEAR).filter(ImageFilter.GaussianBlur(3))
        bg = bg.resize((W, H), Image.BICUBIC).point(lambda v: int(v * 0.7))
        fg = ImageOps.contain(im, (W, H), Image.LANCZOS)
        bg.paste(fg, ((W - fg.width) // 2, (H - fg.height) // 2))
        im = bg
    else:
        im = ImageOps.fit(im, (W, H), Image.LANCZOS)
    out = io.BytesIO(); im.save(out, "JPEG", quality=92, optimize=True)
    th = io.BytesIO(); im.resize((560, 315), Image.LANCZOS).save(th, "JPEG", quality=82)
    return out.getvalue(), th.getvalue()


def add_own(data, name, fit, matte, show):
    full, thumb = prepare_photo(data, fit)
    cid = S.frame.upload(full, matte)
    (OWN / f"{cid}.jpg").write_bytes(thumb)
    own_list().insert(0, {"cid": cid, "name": name[:120], "fit": fit, "added": int(time.time())})
    S.save()
    if show:
        S.frame.show(cid)
    return {"cid": cid}


CAT = catmod.Catalog(resource_dir() / "ui" / "catalog.json", S.dir / "catalog.json", f"FrameArt/{VERSION}")
THUMBS = S.dir / "cache" / "t"
THUMBS.mkdir(exist_ok=True)


def save_jpeg(path, data):
    if not data.startswith(b"\xff\xd8"):
        raise RuntimeError("download was not a JPEG")
    tmp = path.with_name(f"{path.name}.{threading.get_ident()}.part")
    tmp.write_bytes(data)
    tmp.replace(path)
    return data


def thumb_bytes(art_id):
    """A preview: the one inside the app, else the saved one, else downloaded. None if there isn't one."""
    if art_id not in CAT.by_id:
        return None
    for p in (resource_dir() / "ui" / "t" / f"{art_id}.jpg", THUMBS / f"{art_id}.jpg"):
        if p.is_file():
            return p.read_bytes()
    try:
        return save_jpeg(THUMBS / f"{art_id}.jpg", CAT.get(CAT.url("thumb", art_id)))
    except Exception as e:
        log.warning("no preview for %s: %s", art_id, e)
        return None


def image_bytes(art_id):
    a = CAT.by_id[art_id]
    local = S.data.get("local_dir")
    if local:
        p = Path(local) / a["f"]
        if p.exists():
            return p.read_bytes()
    cached = S.dir / "cache" / f"{art_id}.jpg"
    if cached.exists():
        return cached.read_bytes()
    try:
        data = CAT.get(IMAGE_BASE + f"{art_id}.jpg", timeout=120)
    except urllib.error.HTTPError as e:
        if e.code != 404:
            raise
        data = CAT.get(CAT.url("image", art_id), timeout=120)   # not on GitHub: the catalog's own copy
    return save_jpeg(cached, data)


def worker():
    fails_in_row = 0
    while True:
        art_id, matte, show = S.queue.get()
        job = S.job
        if job.get("cancel"):
            job["done"] += 1
            if S.queue.empty():
                job.update(running=False, current="", cancel=False)
            continue
        job["current"] = CAT.by_id[art_id]["t"]
        try:
            if art_id in S.uploaded():
                if matte:
                    S.frame.matte(S.uploaded()[art_id], matte)
            else:
                cid = S.frame.upload(image_bytes(art_id), matte or "none")
                S.uploaded()[art_id] = cid
                S.save()
            if show:
                S.frame.show(S.uploaded()[art_id])
                job["shown"] = art_id
            fails_in_row = 0
        except Exception as e:
            log.exception("upload failed: %s", art_id)
            job["failed"].append({"id": art_id, "error": str(e)[:200]})
            fails_in_row += 1
            if fails_in_row >= 5:
                job["stopped"] = "Five uploads in a row failed. The TV may be full or switched off."
                job["cancel"] = True
        job["done"] += 1
        if S.queue.empty():
            job.update(running=False, current="", cancel=False)


def scan():
    S.scanning = True
    try:
        known = S.data.setdefault("known", {})
        found = tvmod.discover(list(known))
        for t in found:
            known[t["ip"]] = t
        S.save()
        seen = {t["ip"] for t in found}
        # TVs found before but not answering now are still listed, marked asleep, so they don't just vanish.
        S.tvs = found + [dict(t, asleep=True) for ip, t in known.items() if ip not in seen]
    finally:
        S.scanning = False


def pair(ip):
    S.pairing = "waiting"
    try:
        f = tvmod.Frame(ip, str(S.token_path(ip)))
        f.pair()
        info = next((t for t in S.tvs if t["ip"] == ip), None) or tvmod._device_info(ip) or {"ip": ip, "name": "Frame TV", "model": ""}
        S.frame = f
        S.data["tv"] = info
        S.data.setdefault("known", {})[ip] = info
        S.save()
        S.pairing = "ok"
    except Exception as e:
        S.pairing = f"Couldn't connect: {e}"[:200]


def public_state():
    up = S.uploaded()
    return {
        "version": VERSION, "catalog": CAT.version, "tv": S.data["tv"], "tvs": S.tvs, "scanning": S.scanning, "pairing": S.pairing,
        "uploaded": sorted(up.keys()), "job": {k: v for k, v in S.job.items() if k != "cancel"},
        "local_dir": S.data.get("local_dir", ""),
    }


KEY = secrets.token_urlsafe(24)
TYPES = {".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css",
         ".json": "application/json", ".jpg": "image/jpeg", ".png": "image/png", ".svg": "image/svg+xml"}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="application/json", extra=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        # Previews never change, so cache them; always revalidate the page, code and data.
        self.send_header("Cache-Control", "max-age=604800" if ctype == "image/jpeg" else "no-cache")
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _host_ok(self):
        return self.headers.get("Host", "").split(":")[0] in ("127.0.0.1", "localhost")

    def do_GET(self):
        if not self._host_ok():
            return self._send(403, {"error": "forbidden"})
        path = self.path.split("?")[0]
        if path.startswith("/api/"):
            if self.headers.get("X-Key") != KEY:
                return self._send(403, {"error": "forbidden"})
            S.last_ping = time.time()
            if path == "/api/state":
                return self._send(200, public_state())
            if path == "/api/own":
                return self._send(200, own_list())
            return self._send(404, {"error": "not found"})
        if path.startswith("/own/"):
            # Previews of your own photos; the key comes in the query string since <img> can't send headers.
            q = urllib.parse.parse_qs(self.path.partition("?")[2])
            cid = path[5:].removesuffix(".jpg")
            f = OWN / f"{cid}.jpg"
            if q.get("k", [""])[0] != KEY or not cid.replace("_", "").isalnum() or not f.is_file():
                return self._send(404, b"not found", "text/plain")
            return self._send(200, f.read_bytes(), "image/jpeg")
        if path == "/catalog.json":
            return self._send(200, {k: CAT.data[k] for k in ("version", "categories", "covers", "art")})
        if path.startswith("/t/"):
            body = thumb_bytes(path[3:].removesuffix(".jpg"))
            return self._send(200, body, "image/jpeg") if body else self._send(404, b"not found", "text/plain")
        if path == "/":
            path = "/index.html"
        f = (resource_dir() / "ui" / path.lstrip("/")).resolve()
        root = (resource_dir() / "ui").resolve()
        if root not in f.parents or not f.is_file():
            return self._send(404, b"not found", "text/plain")
        body = f.read_bytes()
        self._send(200, body, TYPES.get(f.suffix, "application/octet-stream"),
                   {"Content-Security-Policy": "default-src 'self' data:; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; font-src https://fonts.gstatic.com; script-src 'self' 'unsafe-inline'; img-src 'self' data:"})

    def do_POST(self):
        if not self._host_ok() or self.headers.get("X-Key") != KEY:
            return self._send(403, {"error": "forbidden"})
        S.last_ping = time.time()
        if self.path.split("?")[0] == "/api/own/upload":
            return self._own_upload()
        try:
            n = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(n) or b"{}")
        except Exception:
            return self._send(400, {"error": "bad json"})
        path = self.path.split("?")[0]
        try:
            return self._send(200, self.route(path, body) or {"ok": True})
        except KeyError as e:
            return self._send(400, {"error": f"unknown {e}"})
        except Exception as e:
            log.exception("api error")
            return self._send(500, {"error": str(e)[:300]})

    def _own_upload(self):
        try:
            n = int(self.headers.get("Content-Length") or 0)
            if not 0 < n <= MAX_UPLOAD:
                return self._send(413, {"error": "Photos must be under 80 MB"})
            data = self.rfile.read(n)
            if not S.frame:
                return self._send(400, {"error": "No TV connected yet"})
            q = urllib.parse.parse_qs(self.path.partition("?")[2])
            fit = "fit" if q.get("fit", ["fill"])[0] == "fit" else "fill"
            matte = q.get("matte", ["none"])[0]; tvmod.valid_matte(matte)
            name = q.get("name", ["Photo"])[0]
            return self._send(200, add_own(data, name, fit, matte, q.get("show", ["0"])[0] == "1"))
        except Exception as e:
            log.exception("own upload failed")
            msg = str(e)
            if "cannot identify image" in msg:
                msg = "That file isn't a photo this app can read (JPEG, PNG, HEIC, WebP, TIFF)."
            return self._send(500, {"error": msg[:300]})

    def route(self, path, b):
        if path == "/api/scan":
            if not S.scanning:
                threading.Thread(target=scan, daemon=True).start()
                S.scanning = True
            return
        if path == "/api/pair":
            ip = str(b["ip"])
            tvmod.ipaddress.ip_address(ip)  # validates
            threading.Thread(target=pair, args=(ip,), daemon=True).start()
            S.pairing = "waiting"
            return
        if path == "/api/forget":
            S.frame = None; S.data["tv"] = None; S.pairing = None; S.save(); return
        if not S.frame:
            raise RuntimeError("No TV connected yet")
        if path == "/api/add":
            items = [(str(i["id"]), i.get("matte") or "none", bool(i.get("show"))) for i in b["items"]]
            for art_id, m, _ in items:
                CAT.by_id[art_id]; tvmod.valid_matte(m)
            if not S.job["running"]:
                S.job = {"total": 0, "done": 0, "failed": [], "current": "", "running": True, "stopped": "", "shown": ""}
            S.job["total"] += len(items)
            for it in items:
                S.queue.put(it)
            return
        if path == "/api/cancel":
            S.job["cancel"] = True; return
        up = S.uploaded()
        if path == "/api/show":
            S.frame.show(up[str(b["id"])]); return
        if path == "/api/matte":
            return {"result": S.frame.matte(up[str(b["id"])], b.get("matte") or "none")}
        if path == "/api/slideshow":
            S.frame.slideshow(int(b.get("minutes", 0)), bool(b.get("shuffle", True))); return
        if path == "/api/remove":
            ids = [str(i) for i in b["ids"] if str(i) in up]
            if ids:
                S.frame.delete([up[i] for i in ids])
                for i in ids:
                    up.pop(i, None)
                S.save()
            return {"removed": len(ids)}
        own = {o["cid"]: o for o in own_list()}
        if path == "/api/own/show":
            S.frame.show(own[str(b["cid"])]["cid"]); return
        if path == "/api/own/matte":
            return {"result": S.frame.matte(own[str(b["cid"])]["cid"], b.get("matte") or "none")}
        if path == "/api/own/remove":
            cid = own[str(b["cid"])]["cid"]
            S.frame.delete([cid])
            S.data["own"][S.data["tv"]["ip"]] = [o for o in own_list() if o["cid"] != cid]
            (OWN / f"{cid}.jpg").unlink(missing_ok=True)
            S.save(); return
        if path == "/api/sync":
            on_tv = set(S.frame.my_photos())
            for k in [k for k, v in up.items() if v not in on_tv]:
                up.pop(k)
            S.save(); return
        raise KeyError(path)


def open_window(url):
    """A native window (WebKit on macOS, Edge WebView2 on Windows); the browser if that's unavailable."""
    if os.environ.get("FRAMEART_NO_BROWSER") == "1":
        print(url, flush=True)
        threading.Event().wait()
        return
    try:
        import webview
        webview.create_window("Frame Art", url, width=1320, height=900, min_size=(820, 600), background_color="#141210")
        webview.start(private_mode=False, storage_path=str(data_dir() / "webview"))
    except Exception:
        log.exception("native window unavailable; using the browser")
        webbrowser.open(url)
        threading.Event().wait()


def main():
    logging.basicConfig(level=logging.INFO, filename=str(data_dir() / "frameart.log"),
                        format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    port_file = data_dir() / "port.json"
    # Already running (e.g. a second launch on Windows): open a window onto it.
    try:
        info = json.loads(port_file.read_text())
        with urllib.request.urlopen(f"http://127.0.0.1:{info['port']}/index.html", timeout=1):
            return open_window(f"http://127.0.0.1:{info['port']}/#k={info['key']}")
    except Exception:
        pass
    # A fixed port keeps the page's saved picks and settings (browser storage is per origin).
    server = None
    for port in list(range(47810, 47820)) + [0]:
        try:
            server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
            break
        except OSError:
            continue
    port = server.server_address[1]
    port_file.write_text(json.dumps({"port": port, "key": KEY}))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    threading.Thread(target=worker, daemon=True).start()
    threading.Thread(target=scan, daemon=True).start()
    threading.Thread(target=CAT.keep_fresh, daemon=True).start()
    log.info("serving on port %s", port)
    try:
        open_window(f"http://127.0.0.1:{port}/#k={KEY}")
    finally:
        try:
            port_file.unlink()
        except OSError:
            pass
    # Window closed: finish an upload in progress before quitting.
    while S.job["running"]:
        time.sleep(1)


if __name__ == "__main__":
    main()
