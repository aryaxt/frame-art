"""Talks to Samsung Frame TVs on the local network (discovery, pairing, Art Mode)."""
import ipaddress
import json
import logging
import socket
import threading
import urllib.request
from concurrent.futures import ThreadPoolExecutor

from samsungtvws import SamsungTVWS

log = logging.getLogger("frameart.tv")
APP_NAME = "FrameArt"
STYLES = ["modernthin", "modern", "modernwide", "flexible", "shadowbox"]
COLORS = ["black", "neutral", "antique", "warm", "polar", "sand", "seafoam", "sage", "burgandy",
          "navy", "apricot", "byzantine", "lavender", "redorange", "skyblue", "turquoise"]


def valid_matte(m):
    if m in (None, "", "none"):
        return "none"
    style, _, color = str(m).partition("_")
    if style in STYLES and color in COLORS:
        return f"{style}_{color}"
    raise ValueError(f"unknown matte {m!r}")


def _local_networks():
    """The /24 networks this computer is on (private ranges only)."""
    addrs = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))  # no packet is sent; picks the outgoing interface
        addrs.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            addrs.add(info[4][0])
    except OSError:
        pass
    nets = []
    for a in addrs:
        ip = ipaddress.ip_address(a)
        if ip.is_private and not ip.is_loopback:
            nets.append(ipaddress.ip_network(f"{a}/24", strict=False))
    return nets


def _device_info(ip, timeout=3.0, tries=2):
    d = None
    for _ in range(tries):
        try:
            with urllib.request.urlopen(f"http://{ip}:8001/api/v2/", timeout=timeout) as r:
                d = json.loads(r.read()).get("device", {})
            break
        except Exception:
            continue
    if d is None:
        return None
    if str(d.get("FrameTVSupport", "")).lower() != "true":
        return None
    return {"ip": ip, "name": d.get("name") or "Frame TV", "model": d.get("modelName") or ""}


def _ssdp(wait=4.0):
    """Ask the network who's a Samsung TV. Sent a few times with several device types, since replies get lost on busy Wi-Fi."""
    import time
    targets = [b"urn:samsung.com:device:RemoteControlReceiver:1", b"urn:schemas-upnp-org:device:MediaRenderer:1",
               b"urn:dial-multiscreen-org:service:dial:1"]
    found = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
        s.settimeout(0.3)
        end = time.time() + wait
        sent = 0
        while time.time() < end:
            if sent < 3 and time.time() > end - wait + sent * 1.0:
                for st in targets:
                    s.sendto(b'M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: ' + st + b"\r\n\r\n",
                             ("239.255.255.250", 1900))
                sent += 1
            try:
                _, addr = s.recvfrom(4096)
                found.add(addr[0])
            except socket.timeout:
                pass
        s.close()
    except OSError:
        pass
    return found


def discover(known=()):
    """Find Frame TVs three ways at once: TVs seen before, an SSDP broadcast, and a scan of this Wi-Fi's addresses."""
    candidates = set(known)
    ssdp = {}
    t = threading.Thread(target=lambda: ssdp.setdefault("ips", _ssdp()), daemon=True)
    t.start()

    def open_port(ip):
        for port in (8001, 8002):
            try:
                with socket.create_connection((ip, port), timeout=1.0):
                    return ip
            except OSError:
                continue
        return None

    hosts = [str(h) for n in _local_networks() for h in n.hosts()]
    with ThreadPoolExecutor(128) as ex:
        candidates |= {ip for ip in ex.map(open_port, hosts) if ip}
    t.join()
    candidates |= ssdp.get("ips", set())
    with ThreadPoolExecutor(16) as ex:
        tvs = [d for d in ex.map(_device_info, sorted(candidates)) if d]
    log.info("discover: %d candidates, %d Frame TVs", len(candidates), len(tvs))
    return sorted(tvs, key=lambda d: d["name"])


class Frame:
    """One paired Frame TV. Calls are serialized: the TV handles one art request at a time."""

    def __init__(self, ip, token_file):
        self.ip = ip
        self.token_file = token_file
        self.lock = threading.Lock()
        self._art = None

    def _conn(self, fresh=False):
        if fresh or self._art is None:
            tv = SamsungTVWS(host=self.ip, port=8002, token_file=self.token_file, name=APP_NAME, timeout=90)
            self._art = tv.art()
        return self._art

    def _call(self, fn):
        with self.lock:
            try:
                return fn(self._conn())
            except Exception as e:
                log.warning("TV call failed (%s); reconnecting", e)
                return fn(self._conn(fresh=True))

    def pair(self):
        """First connection shows an Allow prompt on the TV; this waits for it."""
        return self._call(lambda a: bool(a.supported()))

    def upload(self, data, matte):
        m = valid_matte(matte)
        def go(a):
            try:
                return a.upload(data, file_type="JPEG", matte=m, portrait_matte=m)
            except Exception:
                if m == "none":
                    raise
                cid = a.upload(data, file_type="JPEG", matte="none", portrait_matte="none")
                a.change_matte(cid, m)
                return cid
        return self._call(go)

    def show(self, content_id):
        def go(a):
            try:
                if a.get_artmode() != "on":
                    a.set_artmode(True)
            except Exception:
                pass
            r = a.select_image(content_id, category="MY-C0002", show=True)
            if isinstance(r, dict) and str(r.get("is_shown", "Yes")).lower() != "yes":
                raise RuntimeError("the TV didn't switch pictures")
            return r
        return self._call(go)

    def matte(self, content_id, matte):
        """Change a picture's matte. The TV saves it but doesn't redraw what's on screen,
        so if this picture is the one showing, select it again to make the change visible."""
        m = valid_matte(matte)
        def go(a):
            a.change_matte(content_id, m)
            try:
                if a.get_current().get("content_id") == content_id:
                    a.select_image(content_id, category="MY-C0002", show=True)
                    return "redrawn"
            except Exception as e:
                log.warning("matte redraw failed: %s", e)
            return "saved"
        return self._call(go)

    def slideshow(self, minutes, shuffle):
        return self._call(lambda a: a.set_slideshow_status(duration=int(minutes), type=bool(shuffle), category=2))

    def delete(self, content_ids):
        return self._call(lambda a: a.delete_list(list(content_ids)))

    def my_photos(self):
        return self._call(lambda a: [x.get("content_id") for x in a.available("MY-C0002")])
