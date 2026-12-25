import json
import tempfile
import unittest
from pathlib import Path

from frameart import catalog


def doc(version, *ids, **over):
    return {"version": version, "categories": ["A", "B"], "base": "https://example.com/o/",
            "paths": {"image": "images/{id}.jpg", "thumb": "thumbs/{id}.jpg"},
            "art": [{"id": i, "a": "x", "t": f"T{i}", "c": 1, "f": f"B/{i}.jpg"} for i in ids]} | over


class CatalogTest(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.bundled, self.saved = Path(d.name) / "bundled.json", Path(d.name) / "saved.json"
        self.bundled.write_text(json.dumps(doc(2, "0001", "0002")))

    def open(self, online=None):
        c = catalog.Catalog(self.bundled, self.saved, "test")

        def get(url, timeout=30):
            if online is None:
                raise OSError("offline")
            return online if isinstance(online, bytes) else json.dumps(online).encode()
        c.get = get
        return c

    def test_offline_keeps_bundled_list(self):
        c = self.open()
        self.assertFalse(c.refresh())
        self.assertEqual((c.version, len(c.data["art"])), (2, 2))

    def test_new_list_is_used_and_saved(self):
        c = self.open(doc(3, "0002", "2001", categories=["A", "B", "New"]))
        self.assertTrue(c.refresh())
        self.assertEqual([a["id"] for a in c.data["art"]], ["0002", "2001"])
        self.assertIn("0001", c.by_id)   # removed art still resolves for a queued upload
        again = self.open()              # next launch, offline
        self.assertEqual((again.version, again.data["categories"][-1]), (3, "New"))

    def test_older_or_broken_online_list_is_ignored(self):
        for bad in (doc(1, "0009"), b"<html>", {"version": 9}, doc(9), doc(9, "0001", base="file:///etc/")):
            c = self.open(bad)
            c.refresh()
            self.assertEqual(c.version, 2)
        self.assertFalse(self.saved.exists())

    def test_app_update_newer_than_saved_copy_wins(self):
        self.saved.write_text(json.dumps(doc(1, "0001")))
        self.assertEqual(self.open().version, 2)
        self.saved.write_text("{broken")
        self.assertEqual(self.open().version, 2)

    def test_covers_are_optional_and_checked(self):
        def covers(**over):
            return catalog.parse(json.dumps(doc(3, "0001", **over)))["covers"]
        self.assertEqual(covers(), [])
        self.assertEqual(covers(covers="0001"), [])
        self.assertEqual(covers(covers=[None, "0001", 7]), [None, "0001", None])

    def test_unsafe_entries_are_dropped(self):
        d = doc(3, "0001", "../x", "12")
        d["art"] += [dict(d["art"][0], id="0005", c=7), dict(d["art"][0], id="0006", f="B/../../x.jpg"),
                     dict(d["art"][0], id="0007", f="/etc/x.jpg"), "nonsense"]
        self.assertEqual([a["id"] for a in catalog.parse(json.dumps(d))["art"]], ["0001"])


if __name__ == "__main__":
    unittest.main()
