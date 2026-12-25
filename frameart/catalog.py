"""The art list: loaded from the shared online catalog, so new art shows up without an app update.

Order of preference: the online catalog (tools/publish_catalog.py puts it on Firebase Storage), the
last good copy saved on this computer, then the copy inside the app (for a first launch offline).
"""
import json
import logging
import os
import re
import ssl
import threading
import urllib.parse
import urllib.request

import certifi

log = logging.getLogger("frameart")
URL = os.environ.get("FRAMEART_CATALOG_URL", "https://firebasestorage.googleapis.com/v0/b/frame-art-app.firebasestorage.app/o/catalog%2Fcatalog.json?alt=media")
REFRESH = 6 * 3600   # seconds between checks while the app is open
RETRY = 600          # after a failed check
# The packaged Mac app can't see the system's certificates, so every https request needs the bundled ones too.
TLS = ssl.create_default_context()
TLS.load_verify_locations(certifi.where())
ID = re.compile(r"\d{4,6}")


def parse(raw):
    """Checked catalog from JSON bytes. Bad entries are skipped; an unusable file raises ValueError."""
    d = json.loads(raw)
    if not isinstance(d, dict) or not isinstance(d.get("version"), int):
        raise ValueError("not a catalog")
    cats, base, paths = d.get("categories"), d.get("base"), d.get("paths")
    if not isinstance(cats, list) or not cats or not all(isinstance(c, str) for c in cats):
        raise ValueError("catalog has no categories")
    if not isinstance(base, str) or not base.startswith(("https://", "http://127.0.0.1:")) or not isinstance(paths, dict):
        raise ValueError("catalog has no image address")
    if not all(isinstance(paths.get(k), str) for k in ("image", "thumb")):
        raise ValueError("catalog has no image address")
    art = [e for e in d.get("art") or [] if _entry_ok(e, len(cats))]
    if not art:
        raise ValueError("catalog is empty")
    covers = d.get("covers")   # one id per category; optional
    covers = [c if isinstance(c, str) else None for c in covers] if isinstance(covers, list) else []
    return {"version": d["version"], "categories": cats, "covers": covers, "base": base, "paths": paths,
            "art": [{k: e[k] for k in ("id", "a", "t", "c", "f")} for e in art]}


def _entry_ok(e, ncats):
    return (isinstance(e, dict) and all(isinstance(e.get(k), str) for k in ("id", "a", "t", "f"))
            and ID.fullmatch(e["id"]) and type(e.get("c")) is int and 0 <= e["c"] < ncats
            and not e["f"].startswith("/") and "\\" not in e["f"] and ".." not in e["f"].split("/"))


class Catalog:
    def __init__(self, bundled, saved, agent):
        self.saved, self.agent = saved, agent
        self.data, self.by_id = None, {}
        found = []
        for p in (saved, bundled):
            try:
                found.append(parse(p.read_bytes()))
            except Exception as e:
                if p == bundled:
                    raise
                if p.exists():
                    log.warning("saved catalog ignored: %s", e)
        self._use(max(found, key=lambda c: c["version"]))   # an app update can carry a newer copy than the saved one

    def _use(self, data):
        # Entries that left the list stay in by_id, so art already queued still finds its title.
        self.by_id = {**self.by_id, **{a["id"]: a for a in data["art"]}}
        self.data = data

    @property
    def version(self):
        return self.data["version"]

    def url(self, kind, art_id):
        path = self.data["paths"][kind].replace("{id}", art_id)
        return self.data["base"] + urllib.parse.quote(path, safe="") + "?alt=media"

    def get(self, url, timeout=30):
        req = urllib.request.Request(url, headers={"User-Agent": self.agent})
        with urllib.request.urlopen(req, timeout=timeout, context=TLS) as r:
            return r.read()

    def refresh(self):
        """Fetch the online list. True if it worked (changed or not); on failure the current list stays."""
        try:
            raw = self.get(URL)
            new = parse(raw)
        except Exception as e:
            log.warning("catalog refresh failed: %s", e)
            return False
        # Published versions only go up; an older one means a stale copy, so keep what we have.
        if new["version"] >= self.version and new != self.data:
            self._use(new)
            log.info("catalog v%s: %s works", new["version"], len(new["art"]))
            try:
                tmp = self.saved.with_suffix(".tmp")
                tmp.write_bytes(raw)
                tmp.replace(self.saved)
            except OSError as e:
                log.warning("couldn't save the catalog: %s", e)
        return True

    def keep_fresh(self):
        while True:
            threading.Event().wait(REFRESH if self.refresh() else RETRY)
