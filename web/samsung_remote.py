#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.9"
# dependencies = [
#     "websocket-client>=1.6",
#     "segno>=1.6",
# ]
# ///
"""
Samsung Q60 virtual remote
--------------------------
Runs a tiny web server on your LAN that serves a phone-friendly remote and
relays button presses to a Samsung Tizen TV (2016+, incl. Q60R/T/A/B/C/D)
over the TV's own WebSocket API (wss://TV:8002).

Usage:
    uv run samsung_remote.py               # auto-discovers the TV
    uv run samsung_remote.py --tv 192.168.1.50 --port 8080

Scan the QR code printed in the terminal with your phone (same Wi-Fi), then
"Add to Home Screen". The first connection makes the TV show an "Allow" prompt
- accept it with the physical remote. The token is saved in samsung_remote.json
next to this file.
"""
import argparse, base64, json, os, re, socket, ssl, sys, threading, time
import urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

try:
    import websocket  # websocket-client
    import segno
except ImportError as e:
    sys.exit(f"Missing dependency ({e.name}). Run with: uv run samsung_remote.py")

CONFIG_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "samsung_remote.json")
REMOTE_NAME = "Phone Remote"
# The Apps panel shows exactly these, in this order. The Q60 never answers the
# "installed apps" request, so the list is fixed. How to find and check an
# ID: docs/tv-app-ids.md. appId None = ID not known yet (button greyed out).
APPS = [
    {"name": "Netflix", "appId": "3201907018807"},
    {"name": "Hotstar", "appId": None},
    {"name": "Prime Video", "appId": "3201910019365"},
    {"name": "Stremio", "appId": "3202306031311"},
    {"name": "YouTube", "appId": "111299001912"},
]
# Hold-to-repeat sends Press on finger down and Release on lift, so the TV does
# its own repeat. Checked on the Q60 (2026-12-12): a held Right ran along the app row.
# Off = Click plus the page's own repeat, for a TV that ignores Press.
LONG_PRESS = True
# "replace": send the whole text on each change (the TV replaces the field).
# "diff": send only the change, if the TV shows doubled text in "replace".
TYPE_MODE = "replace"


def load_config():
    try:
        with open(CONFIG_PATH) as f:
            return json.load(f)
    except Exception:
        return {}


def save_config(cfg):
    with open(CONFIG_PATH, "w") as f:
        json.dump(cfg, f, indent=2)


class NotConnected(Exception):
    """The remote has no open connection to the TV right now."""


class PairingTimedOut(Exception):
    """Nobody pressed Allow on the TV in time."""


class PairingDenied(Exception):
    """The TV refused this remote (External Device Manager)."""


def valid_key(k):
    return isinstance(k, str) and re.fullmatch(r"KEY_[A-Z0-9_]+", k) is not None


def valid_app_id(s):
    return isinstance(s, str) and re.fullmatch(r"[A-Za-z0-9._]{1,64}", s) is not None


def valid_client(s):
    return isinstance(s, str) and re.fullmatch(r"[A-Za-z0-9]{1,32}", s) is not None


def text_change(prev, new):
    """(backspaces, insert) that turn prev into new, after their common prefix."""
    i = 0
    while i < len(prev) and i < len(new) and prev[i] == new[i]:
        i += 1
    return len(prev) - i, new[i:]


def parse_event(msg):
    """Turn a TV WebSocket message into ("ime", open?) or None."""
    ev = msg.get("event") if isinstance(msg, dict) else None
    if ev in ("ms.remote.imeStart", "ms.remote.imeUpdate"):
        return ("ime", True)
    if ev == "ms.remote.imeEnd":
        return ("ime", False)
    return None


def discover_tv(timeout=2.0):
    """SSDP search for a Samsung remote-control receiver; returns IP or None."""
    msg = ("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n"
           'MAN: "ssdp:discover"\r\nMX: 2\r\n'
           "ST: urn:samsung.com:device:RemoteControlReceiver:1\r\n\r\n").encode()
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    s.settimeout(timeout)
    try:
        # send from the LAN adapter, not WSL/VPN/virtual ones
        s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(local_ip()))
    except OSError:
        pass
    try:
        s.sendto(msg, ("239.255.255.250", 1900))
        end = time.time() + timeout
        while time.time() < end:
            data, addr = s.recvfrom(4096)
            if b"samsung" in data.lower():
                return addr[0]
    except socket.timeout:
        pass
    finally:
        s.close()
    return None


def local_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    except Exception:
        return "127.0.0.1"
    finally:
        s.close()


def probe_tv(ip, timeout=0.8):
    """True if a Samsung TV answers its REST API at ip (only while the TV is on)."""
    try:
        with urllib.request.urlopen(f"http://{ip}:8001/api/v2/", timeout=timeout) as r:
            return b"samsung" in r.read().lower()
    except Exception:
        return False


def scan_subnet():
    """Probe every host on this PC's /24 for a Samsung TV; returns IP or None.
    Fallback for networks where SSDP multicast is filtered."""
    me = local_ip()
    if me.startswith("127."):
        return None
    prefix = me.rsplit(".", 1)[0]
    hosts = [f"{prefix}.{i}" for i in range(1, 255) if f"{prefix}.{i}" != me]
    with ThreadPoolExecutor(64) as ex:
        for ip, ok in zip(hosts, ex.map(probe_tv, hosts)):
            if ok:
                return ip
    return None


def find_tv(saved=None):
    """Saved IP if it still answers, else SSDP, else a subnet scan."""
    if saved and probe_tv(saved):
        return saved
    print("Searching for a Samsung TV on your network…")
    return discover_tv() or scan_subnet()


def print_qr(url):
    """Print a scannable QR for url in the terminal; never fatal."""
    try:
        segno.make(url, error="m", micro=False).terminal(compact=True, border=2)
    except Exception:
        # e.g. stdout redirected to a file/pipe with a non-UTF-8 encoding
        print("(QR code unavailable in this terminal - type the URL instead)")


class TV:
    """Talks to the TV: REST on :8001, the remote-control WebSocket on :8002,
    and UPnP RenderingControl for the volume level. Holds no remote state."""

    UPNP_SERVICE = "urn:schemas-upnp-org:service:RenderingControl:1"

    def __init__(self, ip, cfg, rest_port=8001, upnp_port=9197):
        self.ip, self.cfg = ip, cfg
        self.rest_port, self.upnp_port = rest_port, upnp_port
        self.ws = None
        self.lock = threading.Lock()
        self.info = {}

    # ---- device info / power ----
    def fetch_info(self, timeout=1.5):
        with urllib.request.urlopen(f"http://{self.ip}:{self.rest_port}/api/v2/", timeout=timeout) as r:
            data = json.load(r)
        dev = data.get("device", {})
        self.info = {"name": dev.get("name") or data.get("name", "Samsung TV"),
                     "model": dev.get("modelName", ""),
                     "power": dev.get("PowerState", "on")}
        mac = dev.get("wifiMac")
        if mac and self.cfg.get("mac") != mac:
            self.cfg["mac"] = mac
            save_config(self.cfg)
        return self.info

    def wake(self):
        mac = self.cfg.get("mac")
        if not mac:
            raise RuntimeError("TV MAC unknown - turn the TV on once while the server runs")
        raw = bytes.fromhex(re.sub(r"[^0-9a-fA-F]", "", mac))
        packet = b"\xff" * 6 + raw * 16
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for _ in range(3):
            s.sendto(packet, ("255.255.255.255", 9))
            s.sendto(packet, (self.ip, 9))
        s.close()

    # ---- websocket ----
    @property
    def connected(self):
        return self.ws is not None

    def connect(self, on_event, on_close, timeout=30):
        """Open the control channel. Blocks while the TV shows its Allow prompt.
        Raises PairingDenied, PairingTimedOut (nobody pressed Allow) or
        ConnectionError on network failure. Then a reader thread passes every
        message to on_event(dict) and calls on_close() once when the socket ends."""
        name = base64.b64encode(REMOTE_NAME.encode()).decode()
        url = f"wss://{self.ip}:8002/api/v2/channels/samsung.remote.control?name={name}"
        if self.cfg.get("token"):
            url += f"&token={self.cfg['token']}"
        try:
            ws = websocket.create_connection(
                url, timeout=5, sslopt={"cert_reqs": ssl.CERT_NONE, "check_hostname": False})
        except Exception as e:      # TCP/TLS trouble, never a pairing answer
            raise ConnectionError(f"Can't open the TV's control channel: {e}") from e
        try:
            ws.settimeout(timeout + 5)  # a little longer than the TV's own Allow timeout
            while True:  # waits here while the TV shows the Allow prompt
                try:
                    msg = json.loads(ws.recv())
                except websocket.WebSocketTimeoutException as e:
                    raise PairingTimedOut("Nobody pressed Allow on the TV") from e
                except (ValueError, OSError, websocket.WebSocketException) as e:
                    raise ConnectionError(f"The TV closed the control channel: {e}") from e
                ev = msg.get("event") if isinstance(msg, dict) else None
                if ev == "ms.channel.connect":
                    tok = (msg.get("data") or {}).get("token")
                    if tok and tok != self.cfg.get("token"):
                        self.cfg["token"] = tok
                        save_config(self.cfg)
                    break
                if ev == "ms.channel.unauthorized":
                    raise PairingDenied("TV denied access - allow it under Settings > General > External Device Manager")
                if ev == "ms.channel.timeOut":
                    raise PairingTimedOut("Nobody pressed Allow on the TV")
        except BaseException:
            ws.close()
            raise
        ws.settimeout(10)               # sends give up instead of blocking forever
        self.ws = ws
        threading.Thread(target=self._reader, args=(ws, on_event, on_close), daemon=True).start()

    def _reader(self, ws, on_event, on_close):
        try:
            while True:
                try:
                    raw = ws.recv()
                except websocket.WebSocketTimeoutException:
                    continue                # just quiet; the socket is still open
                if not raw:
                    break
                try:
                    on_event(json.loads(raw))
                except ValueError:
                    pass
        except Exception:
            pass
        finally:
            with self.lock:
                if self.ws is ws:
                    self.ws = None
            try:
                ws.close()
            except Exception:
                pass
            on_close()

    def close(self):
        with self.lock:
            ws, self.ws = self.ws, None
        if ws:
            try:
                ws.close()
            except Exception:
                pass

    def _send(self, payload):
        with self.lock:
            ws = self.ws
            if ws is None:
                raise NotConnected("Not connected to the TV")
            try:
                ws.send(json.dumps(payload))
            except Exception:
                self.ws = None
                try:
                    ws.close()
                except Exception:
                    pass
                raise NotConnected("Not connected to the TV")

    def key(self, key, cmd="Click"):
        self._send({"method": "ms.remote.control", "params": {
            "Cmd": cmd, "DataOfCmd": key, "Option": "false", "TypeOfRemote": "SendRemoteKey"}})

    def text(self, text):
        self._send({"method": "ms.remote.control", "params": {
            "Cmd": base64.b64encode(text.encode()).decode(),
            "DataOfCmd": "base64", "TypeOfRemote": "SendInputString"}})

    def text_end(self):
        self._send({"method": "ms.remote.control", "params": {"TypeOfRemote": "SendInputEnd"}})

    # ---- REST ----
    def launch(self, app_id):
        # POST to the REST API: the Q60 ignores the WebSocket "ed.apps.launch" event.
        req = urllib.request.Request(
            f"http://{self.ip}:{self.rest_port}/api/v2/applications/{app_id}", method="POST")
        urllib.request.urlopen(req, timeout=10).close()

    def app_info(self, app_id):
        """{"name", "running", "visible", ...} if installed, None if the TV says 404."""
        try:
            with urllib.request.urlopen(
                    f"http://{self.ip}:{self.rest_port}/api/v2/applications/{app_id}", timeout=4) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            raise OSError(f"TV answered {e.code}")

    # ---- UPnP volume ----
    def _upnp(self, action, args):
        inner = "".join(f"<{k}>{v}</{k}>" for k, v in args.items())
        body = ('<?xml version="1.0" encoding="utf-8"?>'
                '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
                's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
                f'<u:{action} xmlns:u="{self.UPNP_SERVICE}">{inner}</u:{action}>'
                '</s:Body></s:Envelope>').encode()
        req = urllib.request.Request(
            f"http://{self.ip}:{self.upnp_port}/upnp/control/RenderingControl1", data=body, method="POST",
            headers={"Content-Type": 'text/xml; charset="utf-8"',
                     "SOAPACTION": f'"{self.UPNP_SERVICE}#{action}"'})
        try:
            with urllib.request.urlopen(req, timeout=2) as r:
                return r.read().decode("utf-8", "replace")
        except urllib.error.HTTPError as e:
            raise OSError(f"UPnP {action} answered {e.code}")

    def _upnp_value(self, action, tag):
        m = re.search(rf"<{tag}>\s*(\d+)\s*</{tag}>", self._upnp(action, {"InstanceID": 0, "Channel": "Master"}))
        if not m:
            raise ValueError(f"UPnP {action}: no {tag}")
        return int(m.group(1))

    def get_volume(self):
        return self._upnp_value("GetVolume", "CurrentVolume")

    def get_mute(self):
        return self._upnp_value("GetMute", "CurrentMute") == 1

    def set_volume(self, level):
        self._upnp("SetVolume", {"InstanceID": 0, "Channel": "Master", "DesiredVolume": int(level)})


class Hub:
    """The remote's brain: decides what state to show, owns the power rules and
    the TV connection. Talks to the TV only through TV's public methods, so tests
    drive it with a fake TV and a fake clock."""

    ACTIVE_FOR = 15        # poll the TV only while a phone asked for status this recently
    PAIR_SECONDS = 30      # the TV's own Allow-prompt timeout
    PAIRING_AFTER = 2      # a connect with a saved token counts as pairing after this
    WAKE_SECONDS = 20
    OFF_HOLD = 4           # after power off: report "off", ignore power taps
    BACKOFF = (1, 2, 5, 10)
    VOLUME_RETRY = 30      # look for the TV's volume service again this often while missing
    MISSES_FOR_SILENT = 2  # one slow answer doesn't count as "no answer"
    HOLD_LIMIT = 8         # a key still held this long after Press gets released
    IME_FOR = 30           # the TV keyboard pops up on the phone used this recently
    CMDS = {"click": "Click", "press": "Press", "release": "Release"}
    VOLUME_KEYS = ("KEY_VOLUP", "KEY_VOLDOWN", "KEY_MUTE")

    def __init__(self, tv, now=time.monotonic, spawn=None, long_press=LONG_PRESS, type_mode=TYPE_MODE):
        self.tv, self.now = tv, now
        self.spawn = spawn or (lambda fn: threading.Thread(target=fn, daemon=True).start())
        self.long_press, self.type_mode = long_press, type_mode
        self.lock = threading.RLock()
        self.last_touch = float("-inf")
        self.probe = None          # "on", "standby" or None (no answer)
        self.name = tv.info.get("name") if isinstance(getattr(tv, "info", None), dict) else None
        self.link = None           # None, "ok", "failed", "dropped", "denied", "pair-timeout"
        self.connecting = False
        self.connect_started = 0.0
        self.retry_at = float("-inf")
        self.backoff_i = 0
        self.waking = False
        self.wake_at = 0.0
        self.wake_failed = False
        self.off_until = float("-inf")
        self.held = {}             # key -> time of its Press
        self.pending_release = []  # keys held when the socket dropped
        self.last_client, self.last_client_at = None, float("-inf")
        self.ime = False
        self.sent_text = ""
        self.volume_supported = None
        self.volume, self.muted = None, None
        self.open = None
        self.misses = 0            # probes in a row the TV didn't answer
        self.powering = False
        self.vol_retry_at = float("-inf")

    # ---- activity ----
    def touch(self):
        self.last_touch = self.now()

    def _active(self):
        return self.now() - self.last_touch < self.ACTIVE_FOR

    # ---- state ----
    def state(self):
        with self.lock:
            now = self.now()
            if self.waking:
                return "waking"
            if now < self.off_until:
                return "off"
            if self.link in ("denied", "pair-timeout"):
                return self.link
            if self.connecting and (not self.tv.cfg.get("token") or now - self.connect_started > self.PAIRING_AFTER):
                return "pairing"
            if self.probe == "on":
                if self.tv.connected:
                    return "on"
                return "unreachable" if self.link == "failed" else "on"
            if self.probe == "standby":
                return "off"
            if self.wake_failed or not self.tv.cfg.get("mac"):
                return "unreachable"
            return "off"

    def status(self, client):
        with self.lock:
            st = self.state()
            pair_left = None
            if st == "pairing":
                pair_left = max(0, self.PAIR_SECONDS - int(self.now() - self.connect_started))
            return {"state": st, "tv": self.tv.ip, "name": self.name or "Samsung TV",
                    "open": self.open, "volume": self.volume if self.volume_supported else None,
                    "muted": self.muted if self.volume_supported else None, "ime": self.ime,
                    "ime_for_me": bool(self.ime and client and client == self.last_client
                                       and self.now() - self.last_client_at < self.IME_FOR),
                    "pair_left": pair_left, "long_press": self.long_press}

    # ---- background round ----
    def _probe(self):
        try:
            info = self.tv.fetch_info()
        except Exception:
            return None
        if info.get("name"):
            self.name = info["name"]
        return "on" if info.get("power", "on") == "on" else "standby"

    def tick(self):
        self._release_stuck()
        with self.lock:
            if not self._active() and not self.waking:
                return
        probe = self._probe()               # network call outside the lock
        with self.lock:
            now = self.now()
            self._take_probe(probe)
            probe = self.probe
            if self.waking:
                if probe == "on":
                    self.waking = False
                elif now - self.wake_at > self.WAKE_SECONDS:
                    self.waking = False
                    self.wake_failed = True
            if probe == "on":
                self.wake_failed = False
                if (not self.tv.connected and not self.connecting
                        and self.link not in ("denied", "pair-timeout") and now >= self.retry_at):
                    self.connecting = True
                    self.connect_started = now
                    self.spawn(self._connect_worker)
            refresh = probe == "on" and self.tv.connected and (
                self.volume_supported or now >= self.vol_retry_at)
            retry = refresh and not self.volume_supported
            if retry:
                self.vol_retry_at = now + self.VOLUME_RETRY
        if refresh:
            ok = self._read_volume()
            if retry and ok:
                with self.lock:
                    self.volume_supported = True

    def _take_probe(self, probe):
        """Record a probe. The :8001 API answers slowly while it serves app checks, so a
        miss counts only while the socket is down and only after MISSES_FOR_SILENT in a row."""
        if probe is not None:
            self.misses = 0
            self.probe = probe
        elif self.tv.connected and self.probe != "standby":
            self.probe = "on"
        else:
            self.misses += 1
            if self.misses >= self.MISSES_FOR_SILENT or self.probe is None:
                self.probe = None

    def _read_volume(self):
        try:
            vol, muted = self.tv.get_volume(), self.tv.get_mute()
        except Exception:
            return False
        with self.lock:
            self.volume, self.muted = vol, muted
        return True

    def _release_stuck(self):
        with self.lock:
            now = self.now()
            stuck = [k for k, t in self.held.items() if now - t >= self.HOLD_LIMIT]
            for k in stuck:
                del self.held[k]
        for k in stuck:
            try:
                self.tv.key(k, "Release")
            except Exception:
                pass

    def _fail_later(self):
        self.retry_at = self.now() + self.BACKOFF[min(self.backoff_i, len(self.BACKOFF) - 1)]
        self.backoff_i += 1

    def _connect_worker(self):
        try:
            self.tv.connect(self._on_event, self._on_close)
        except PairingDenied:
            with self.lock:
                self.link = "denied"
        except PairingTimedOut:
            with self.lock:
                self.link = "pair-timeout"
        except Exception:
            with self.lock:
                self.link = "failed"
                self._fail_later()
        else:
            with self.lock:
                self.link = "ok"
                self.backoff_i = 0
                self.retry_at = float("-inf")
            self._after_connect()
        finally:
            with self.lock:
                self.connecting = False

    def _after_connect(self):
        with self.lock:
            pending, self.pending_release = self.pending_release, []
        for k in pending:
            try:
                self.tv.key(k, "Release")
            except Exception:
                pass
        ok = self._read_volume()
        with self.lock:
            self.volume_supported = ok
            self.vol_retry_at = self.now() + self.VOLUME_RETRY

    def _on_event(self, msg):
        ev = parse_event(msg)
        if ev and ev[0] == "ime":
            with self.lock:
                self.ime = ev[1]

    def _on_close(self):
        with self.lock:
            self.link = "dropped"
            self.ime = False
            self.pending_release.extend(k for k in self.held if k not in self.pending_release)
            self.held.clear()
            self._fail_later()

    # ---- actions ----
    def reconnect(self):
        with self.lock:
            if self.link in ("denied", "pair-timeout", "failed"):
                self.link = None
            self.wake_failed = False
            self.retry_at = float("-inf")
            self.backoff_i = 0
            self.touch()

    def power(self):
        with self.lock:
            now = self.now()
            if self.waking or self.powering or now < self.off_until:
                return "ignored"
            self.powering = True            # a second tap during this call is ignored
        try:
            probe = self._probe()
            with self.lock:
                if probe is not None:
                    self.probe, self.misses = probe, 0
                on = probe == "on" or (probe is None and self.tv.connected)
            if on:
                self.tv.key("KEY_POWER")
                with self.lock:
                    self.off_until = self.now() + self.OFF_HOLD
                return "off"
            self.tv.wake()
            with self.lock:
                self.waking = True
                self.wake_at = self.now()
                self.wake_failed = False
            return "waking"
        finally:
            with self.lock:
                self.powering = False

    def _used_by(self, client):
        with self.lock:
            self.last_client, self.last_client_at = client, self.now()

    def key(self, key, action, client):
        self._used_by(client)
        self.tv.key(key, self.CMDS[action])
        with self.lock:
            if action == "press":
                self.held[key] = self.now()
            elif action == "release":
                self.held.pop(key, None)
            reread = key in self.VOLUME_KEYS and action != "press" and self.volume_supported
        if reread:                          # the phone shows the TV's real level, never a guess
            self.spawn(self._read_volume)

    def text(self, value, client):
        self._used_by(client)
        if self.type_mode == "diff":
            back, insert = text_change(self.sent_text, value)
            for _ in range(back):
                self.tv.key("KEY_BACKSPACE", "Click")
            if insert:
                self.tv.text(insert)
        else:
            self.tv.text(value)
        self.sent_text = value

    def text_end(self):
        self.tv.text_end()
        self.sent_text = ""

    # ---- apps ----
    def _added(self):
        return [a for a in self.tv.cfg.get("apps", []) if isinstance(a, dict) and valid_app_id(a.get("appId"))]

    def apps(self):
        return ([{"name": a["name"], "appId": a["appId"], "added": False} for a in APPS]
                + [{"name": str(a.get("name") or a["appId"]), "appId": a["appId"], "added": True} for a in self._added()])

    def add_app(self, app_id):
        if not valid_app_id(app_id):
            raise ValueError("That doesn't look like an app ID")
        for a in self.apps():
            if a["appId"] == app_id:
                return a
        info = self.tv.app_info(app_id)
        if info is None:
            raise ValueError("The TV doesn't have that app")
        entry = {"name": str(info.get("name") or app_id)[:40], "appId": app_id}
        with self.lock:
            self.tv.cfg["apps"] = self._added() + [entry]
            save_config(self.tv.cfg)
        return dict(entry, added=True)

    def remove_app(self, app_id):
        if any(a["appId"] == app_id for a in APPS):
            raise ValueError("Built-in apps can't be removed")
        with self.lock:
            kept = [a for a in self._added() if a["appId"] != app_id]
            if len(kept) == len(self._added()):
                raise ValueError("No such app")
            self.tv.cfg["apps"] = kept
            save_config(self.tv.cfg)

    def launch(self, app_id):
        if not valid_app_id(app_id) or app_id not in {a["appId"] for a in self.apps()}:
            raise ValueError("Unknown app")
        self.tv.launch(app_id)

    def scan_open_app(self):
        """One pass: which app in the row is in front on the TV."""
        with self.lock:
            if self.probe != "on":
                self.open = None
                return
            ids = [a["appId"] for a in self.apps() if a["appId"]]
            if self.open in ids:
                ids.remove(self.open)
                ids.insert(0, self.open)
        for app_id in ids:
            try:
                info = self.tv.app_info(app_id)
            except Exception:
                return                      # keep the last answer
            if info and info.get("visible"):
                with self.lock:
                    self.open = app_id
                return
        with self.lock:
            self.open = None

    # ---- volume ----
    def set_volume(self, level):
        if not self.volume_supported:
            raise ValueError("This TV doesn't report its volume")
        level = max(0, min(100, int(level)))
        self.tv.set_volume(level)
        with self.lock:
            self.volume = level

    def start(self):
        """Background loops for the real server (tests call tick() themselves)."""
        self.touch()

        def every(fn, pause, when=lambda: True):
            def loop():
                while True:
                    try:
                        if when():
                            fn()
                    except Exception:
                        pass
                    time.sleep(pause)
            threading.Thread(target=loop, daemon=True).start()
        every(self.tick, 1)
        every(self.scan_open_app, 1, self._active)


HTML = r"""<!DOCTYPE html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover,user-scalable=no,interactive-widget=resizes-content">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="theme-color" content="#141317">
<link rel="manifest" href="/manifest.json">
<link rel="apple-touch-icon" href="/icon.svg">
<link rel="icon" href="/icon.svg" type="image/svg+xml">
<title>TV Remote</title>
<style>
  html,body{margin:0;height:100%;background:#141317;overscroll-behavior:none;overflow:hidden;overflow:clip}  /* clip: not even the browser can scroll it */
  body{display:flex;justify-content:center}
  .ph{--night:#141317;--surface:#1c1b20;--key:#27262c;--key-hi:#323138;--line:#2e2d34;--ink:#f2efea;--dim:#9a96a0;--live:#4fd8a4;--power:#ff7a6b;
      --app:#77737d;--spring:cubic-bezier(.34,1.56,.64,1);--ease:cubic-bezier(.2,.8,.2,1);
      width:100%;max-width:480px;height:100vh;height:100dvh;background:var(--night);color:var(--ink);overflow:hidden;overflow:clip;position:relative;
      padding:env(safe-area-inset-top) 0 env(safe-area-inset-bottom);box-sizing:border-box;
      font:15px/1.3 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;user-select:none;-webkit-user-select:none;-webkit-tap-highlight-color:transparent;
      display:flex;flex-direction:column;isolation:isolate}
  .ph *{box-sizing:border-box}
  .ph button{font:inherit;color:inherit;border:0;background:var(--key);border-radius:16px;cursor:pointer;touch-action:manipulation;
      transition:transform .35s var(--spring),background .2s,opacity .3s,color .2s;-webkit-tap-highlight-color:transparent}
  .ph button.held{transform:scale(.93);background:var(--key-hi);transition:transform .08s,background .08s}
  .ph button:disabled{opacity:.35;cursor:default}
  .ph svg{width:21px;height:21px;fill:none;stroke:currentColor;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}

  .top{display:flex;align-items:center;gap:10px;padding:16px 24px 4px}
  .tvn{display:flex;flex-direction:column;gap:2px;min-width:0}
  .tvn .n{font-weight:600;font-size:15px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
  .tvn .s{font-size:12.5px;color:var(--dim);display:flex;align-items:center;gap:6px;height:16px;overflow:hidden}
  .tvn .s .dot{width:7px;height:7px;border-radius:50%;background:var(--live);box-shadow:0 0 0 0 var(--live);animation:breathe 2.4s ease-in-out infinite;flex:0 0 auto}
  @keyframes breathe{50%{box-shadow:0 0 0 4px #4fd8a400}}
  .tvn .s span{display:inline-block;white-space:nowrap;transition:opacity .25s,transform .25s var(--ease)}
  .tvn .s span.out{opacity:0;transform:translateY(-6px)}
  .pw{margin-left:auto;flex:0 0 auto;width:44px;height:44px;border-radius:50%!important;display:grid;place-items:center;background:#2c1f22!important;color:var(--power);position:relative}
  .pw svg{width:19px;height:19px;stroke-width:2}

  /* app row */
  .rail{position:relative;padding:12px 0 6px}
  .rail .track{display:flex;gap:14px;overflow-x:auto;padding:4px 24px 2px;scroll-snap-type:x mandatory;scroll-padding-inline:24px;scrollbar-width:none}
  .rail .track::-webkit-scrollbar{display:none}
  .rail::after{content:"";position:absolute;right:0;top:0;bottom:0;width:36px;background:linear-gradient(90deg,transparent,var(--night));pointer-events:none}
  .ap{flex:0 0 auto;display:flex;flex-direction:column;align-items:center;gap:6px;scroll-snap-align:start;cursor:pointer;width:54px;outline:none}
  .ap .ic{width:50px;height:50px;border-radius:15px;display:grid;place-items:center;color:#fff;position:relative;
          transition:transform .4s var(--spring),box-shadow .35s var(--ease)}
  .ap.down .ic{transform:scale(.88);transition:transform .08s}
  .ap .ic b{font-size:19px;font-weight:800;letter-spacing:-.02em}
  .ap .ic svg{width:22px;height:22px}
  .ap .lb{font-size:11px;color:var(--dim);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:62px;transition:color .3s}
  .ap.open .ic{box-shadow:0 0 0 2.5px var(--night),0 0 0 4.5px var(--ink)}
  .ap.open .lb{color:var(--ink)}
  .ap.launch .ic{animation:launch .7s var(--ease)}
  @keyframes launch{0%{transform:scale(1)}30%{transform:scale(.86)}65%{transform:scale(1.08)}100%{transform:scale(1)}}
  .ap.off{opacity:.35;cursor:default}
  .ap.add .ic{background:transparent;box-shadow:inset 0 0 0 1.5px var(--line);color:var(--dim)}
  .ap.added .ic{background:var(--key);color:var(--ink)}

  /* main */
  .rmain{flex:1;display:flex;flex-direction:column;gap:12px;padding:6px 24px 0;min-height:0}
  .box{flex:1;min-height:150px;position:relative}
  .box > .pad,.box > .dpwrap{position:absolute;inset:0;transition:opacity .3s var(--ease),transform .3s var(--ease)}
  .box.m-dpad > .pad,.box.m-pad > .dpwrap{opacity:0;transform:scale(.97);pointer-events:none;visibility:hidden}
  .box > .modesw{position:absolute;top:10px;right:10px;z-index:3}
  .pad{position:relative;border-radius:30px;overflow:hidden;touch-action:none;cursor:grab;
       background:radial-gradient(130% 100% at 50% 0%,color-mix(in srgb,var(--app) 22%,#232228),#1a191e 70%);
       box-shadow:inset 0 1px 0 #ffffff12,inset 0 0 0 1px #ffffff08;transition:background .8s}
  .pad .grain{position:absolute;inset:0;background-image:radial-gradient(#ffffff0d 1px,transparent 1.2px);background-size:14px 14px;opacity:.7;pointer-events:none}
  .pad .hint{position:absolute;inset:0;display:grid;place-items:center;text-align:center;color:var(--dim);font-size:13px;line-height:1.65;pointer-events:none;transition:opacity .5s}
  .pad.used .hint{opacity:0}
  .pad .glow{position:absolute;width:150px;height:150px;margin:-75px 0 0 -75px;border-radius:50%;pointer-events:none;opacity:0;
             background:radial-gradient(circle,color-mix(in srgb,var(--app) 55%,#fff) 0%,transparent 65%);filter:blur(6px);transition:opacity .3s}
  .pad.touch .glow{opacity:.35;transition:opacity .08s}
  .pad .ripple{position:absolute;width:90px;height:90px;margin:-45px 0 0 -45px;border-radius:50%;border:2px solid var(--ink);opacity:0;pointer-events:none}
  .pad .ripple.go{animation:ripple .5s var(--ease)}
  @keyframes ripple{from{opacity:.7;transform:scale(.3)}to{opacity:0;transform:scale(1.3)}}
  .pad .edge{position:absolute;pointer-events:none;opacity:0;transition:opacity .45s}
  .pad .edge.show{opacity:1;transition:opacity .05s}
  .pad .edge.r{right:0;top:0;bottom:0;width:60px;background:linear-gradient(270deg,color-mix(in srgb,var(--app) 45%,transparent),transparent)}
  .pad .edge.l{left:0;top:0;bottom:0;width:60px;background:linear-gradient(90deg,color-mix(in srgb,var(--app) 45%,transparent),transparent)}
  .pad .edge.u{left:0;right:0;top:0;height:60px;background:linear-gradient(180deg,color-mix(in srgb,var(--app) 45%,transparent),transparent)}
  .pad .edge.d{left:0;right:0;bottom:0;height:60px;background:linear-gradient(0deg,color-mix(in srgb,var(--app) 45%,transparent),transparent)}
  .pad .chev{position:absolute;left:50%;top:50%;width:46px;height:46px;margin:-23px 0 0 -23px;opacity:0;pointer-events:none;color:var(--ink)}
  .pad .chev svg{width:46px;height:46px;stroke-width:2.2}
  .pad .chev.go{animation:chev .45s var(--ease)}
  @keyframes chev{0%{opacity:0;transform:translate(calc(var(--dx)*-14px),calc(var(--dy)*-14px)) rotate(var(--rot))}
                  35%{opacity:.95}100%{opacity:0;transform:translate(calc(var(--dx)*34px),calc(var(--dy)*34px)) rotate(var(--rot))}}
  .steps{position:absolute;left:50%;bottom:14px;transform:translateX(-50%);display:flex;gap:5px;pointer-events:none;opacity:0;transition:opacity .3s}
  .steps.on{opacity:1;transition:none}
  .steps i{width:6px;height:6px;border-radius:50%;background:var(--ink)}
  .modesw{display:flex;flex-direction:column;background:#00000040;-webkit-backdrop-filter:blur(6px);backdrop-filter:blur(6px);border-radius:11px;padding:3px;z-index:2}
  .modesw button{background:transparent;width:34px;height:28px;padding:0;border-radius:8px;color:var(--dim);display:grid;place-items:center}
  .modesw button svg{width:17px;height:17px}
  .modesw button.on{background:#ffffff18;color:var(--ink)}

  .dpwrap{display:grid;place-items:center;border-radius:30px;container-type:size}
  /* as large as fits, 300px at most; the arrows and OK grow with it */
  .dpad{--dp:min(300px,calc(100cqh - 16px),calc(100cqw - 16px));width:var(--dp);height:var(--dp);border-radius:50%;position:relative;
        background:radial-gradient(circle at 50% 30%,#232228,#1a191e);box-shadow:inset 0 1px 0 #ffffff12,0 10px 30px #0008}
  .dpad button{position:absolute;background:transparent;border-radius:0;display:grid;place-items:center;color:var(--dim)}
  .dpad button.held{background:transparent;color:var(--ink)}
  .dpad button svg{width:max(21px,calc(var(--dp) * .105));height:max(21px,calc(var(--dp) * .105))}
  .dpad .u{top:0;left:30%;width:40%;height:30%}.dpad .d{bottom:0;left:30%;width:40%;height:30%}
  .dpad .l{left:0;top:30%;width:30%;height:40%}.dpad .r{right:0;top:30%;width:30%;height:40%}
  .dpad .k{top:30%;left:30%;width:40%;height:40%;border-radius:50%;background:var(--key);color:var(--ink);font-weight:650;font-size:max(15px,calc(var(--dp) * .075));box-shadow:0 4px 14px #0006}
  .dpad .k.held{background:var(--key-hi)}

  /* lower area: same height for every panel */
  .lower{position:relative;height:160px;flex:0 0 auto;transition:height .38s var(--ease)}
  .lp{position:absolute;left:0;right:0;top:0;display:flex;flex-direction:column;gap:10px;opacity:0;transform:translateY(14px);pointer-events:none;visibility:hidden;
      transition:opacity .25s,transform .38s var(--ease),visibility 0s .38s}
  .lp.on{opacity:1;transform:none;pointer-events:auto;visibility:visible;transition:opacity .3s .08s,transform .38s var(--ease)}
  .row3{display:grid;grid-template-columns:repeat(3,1fr);gap:10px}
  .row3 button{height:76px;display:grid;place-items:center}
  .vol{display:grid;grid-template-columns:72px 1fr 72px;align-items:center;height:68px;background:var(--key);border-radius:18px;overflow:hidden}
  .vol button{height:100%;background:transparent;border-radius:0;display:grid;place-items:center}
  .vol button.held{background:var(--key-hi);transform:none}
  .vol .mid{height:100%;display:flex;align-items:center;justify-content:center;gap:7px;color:var(--dim);font-size:13px;cursor:pointer;position:relative;overflow:hidden;touch-action:none;
            border-left:1px solid var(--night);border-right:1px solid var(--night);transition:color .2s,background .2s;outline:none}
  .vol .mid.down{background:var(--key-hi)}
  .vol .mid svg{width:18px;height:18px;position:relative}
  .vol .mid .fill{position:absolute;left:12px;bottom:9px;height:3px;border-radius:2px;width:calc((100% - 24px) * var(--v,0) / 100);background:var(--ink);opacity:.55;transition:width .15s;pointer-events:none;z-index:1}
  .vol .mid::after{content:"";position:absolute;left:12px;right:12px;bottom:9px;height:3px;border-radius:2px;background:#ffffff14;pointer-events:none}
  .vol .mid b{position:relative;font-weight:650;color:var(--ink);font-variant-numeric:tabular-nums;min-width:20px}
  .vol.nolvl .mid .fill,.vol.nolvl .mid::after{display:none}
  .vol.nolvl .mid b{font-weight:400;color:var(--dim);min-width:0}
  .vol.muted .mid,.vol.muted .mid b{color:var(--power)}

  .g4{display:grid;grid-template-columns:repeat(4,1fr);gap:8px}
  .g4 button{height:46px;font-size:12.5px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:3px;color:var(--ink)}
  .g4 button svg{width:18px;height:18px}
  .g4 .c{height:26px;border-radius:13px}

  .addp .t,.addp .res{font-size:13px;line-height:18px;height:18px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
  .addp .t{color:var(--dim)}
  .addp .t[hidden],.addp .res:empty{display:none}
  .addp input{background:#0000004d;box-shadow:inset 0 1px 2px #0007,inset 0 0 0 1px #ffffff1f;border:0;border-radius:14px;height:46px;padding:0 14px;font:16px system-ui;color:var(--ink);outline:none;width:100%;user-select:text;-webkit-user-select:text}
  .addp input:focus{box-shadow:inset 0 0 0 1.5px var(--ink)}
  .addp .res{color:var(--live)}
  .addp .res.err{color:var(--power)}
  .addp .btns{display:flex;gap:8px}
  .addp .btns button{flex:1;height:46px;font-weight:600;font-size:14px}
  .addp .ok{background:var(--ink)!important;color:var(--night)}
  .addp.rm input{display:none}

  /* dock */
  .dock{position:relative;display:grid;grid-template-columns:repeat(3,1fr);margin:12px 24px 16px;height:48px;border-radius:24px;box-shadow:inset 0 0 0 1px var(--line);flex:0 0 auto}
  .dock .ind{position:absolute;top:3px;bottom:3px;left:3px;width:calc((100% - 6px)/3);border-radius:21px;background:var(--key-hi);opacity:0;
             transition:transform .4s var(--spring),opacity .25s}
  .dock button{position:relative;z-index:1;background:transparent;color:var(--dim);display:flex;align-items:center;justify-content:center;gap:7px;font-size:13px;border-radius:24px}
  .dock button.on{color:var(--ink)}
  .dock svg{width:18px;height:18px}

  /* sheets */
  .sheet{position:absolute;left:0;right:0;bottom:0;z-index:5;background:#1a191e;border-radius:22px 22px 0 0;padding:4px 14px calc(16px + env(safe-area-inset-bottom));
         box-shadow:0 -12px 30px #000a;transform:translateY(102%);transition:transform .38s var(--ease),visibility 0s .38s;visibility:hidden}
  .ph.s-kb .kbsheet,.ph.s-nums .numsheet{transform:none;visibility:visible;transition:transform .38s var(--ease)}
  .sheet .grab{width:38px;height:4px;border-radius:2px;background:#3a3940;margin:0 auto 8px;padding:8px 0;background-clip:content-box;box-sizing:content-box;touch-action:none;cursor:grab}
  .scrim{position:absolute;inset:0;z-index:4;background:#0000;pointer-events:none;transition:background .3s}
  .ph.s-kb .scrim,.ph.s-nums .scrim{background:#00000059;pointer-events:auto}
  .numhead{display:flex;align-items:center;gap:10px;margin-bottom:10px;height:44px}
  .numhead .disp{flex:1;font-size:26px;font-weight:600;letter-spacing:.12em;font-variant-numeric:tabular-nums;color:var(--ink);padding-left:6px}
  .numhead .disp:empty::before{content:"Channel or number";font-size:13px;letter-spacing:0;font-weight:400;color:var(--dim)}
  .numhead button{width:44px;height:44px;display:grid;place-items:center}
  .keypad{display:grid;grid-template-columns:repeat(3,1fr);gap:9px}
  .keypad button{height:60px;font-size:24px;font-weight:500;font-variant-numeric:tabular-nums}
  .keypad button.sm{font-size:14px;color:var(--dim)}
  .kbrow{display:flex;gap:8px;margin-bottom:10px}
  .tin{flex:1;background:#0000004d;box-shadow:inset 0 1px 2px #0007,inset 0 0 0 1px #ffffff1f;border:0;border-radius:16px;padding:0 16px;height:52px;font:16px system-ui;color:var(--ink);outline:none;min-width:0;transition:box-shadow .2s;user-select:text;-webkit-user-select:text}
  .tin:focus,.tin.tap{box-shadow:inset 0 0 0 1.5px var(--ink)}
  .tin.tap{box-shadow:inset 0 0 0 1.5px var(--live)}
  .tin::placeholder{color:var(--dim)}
  .kbrow button{width:52px;height:52px;display:grid;place-items:center;flex:0 0 auto}
  .kbcap{font-size:12px;color:var(--dim);line-height:1.5;padding:0 4px 4px}
  .autokb{font-size:12px;color:var(--live);text-align:center;margin:-2px 0 8px;display:none}
  .ph.auto .autokb{display:block}

  /* states */
  .ph .rmain,.ph .rail,.ph .dock{transition:opacity .4s,filter .4s}
  .ph:not([data-state="on"]) .rmain,.ph:not([data-state="on"]) .rail,.ph:not([data-state="on"]) .dock{opacity:.18;filter:saturate(0);pointer-events:none}
  .ph:not([data-state="on"]) .pad .hint{opacity:0}
  .stcard{position:absolute;left:32px;right:32px;top:50%;transform:translateY(-40%);z-index:6;text-align:center;opacity:0;pointer-events:none;
        transition:opacity .35s,transform .35s var(--ease);display:flex;flex-direction:column;align-items:center;gap:8px}
  .ph:not([data-state="on"]):not([data-state="start"]) .stcard{opacity:1;transform:translateY(-50%);pointer-events:auto}
  .stcard .ci{width:54px;height:54px;border-radius:50%;display:grid;place-items:center;background:var(--key);color:var(--ink);margin-bottom:4px}
  .stcard .ci svg{width:26px;height:26px}
  .stcard h4{margin:0;font-size:17px;font-weight:650;color:var(--ink)}
  .stcard p{margin:0;font-size:13.5px;line-height:1.5;color:var(--dim)}
  .stcard .act{margin-top:8px;height:44px;padding:0 20px;background:var(--ink)!important;color:var(--night)!important;font-weight:600;font-size:14px;border-radius:22px!important}
  .stcard .act[hidden]{display:none}
  .stcard .count{font-variant-numeric:tabular-nums;color:var(--ink)}
  .spin{animation:spin 1.1s linear infinite}
  @keyframes spin{to{transform:rotate(360deg)}}
  .ph[data-state="off"] .pw,.ph[data-state="unreachable"] .pw{background:#1f3a2f!important;color:var(--live);animation:pwpulse 2s ease-in-out infinite}
  @keyframes pwpulse{0%{box-shadow:0 0 0 0 #4fd8a466}70%{box-shadow:0 0 0 9px #4fd8a400}100%{box-shadow:0 0 0 0 #4fd8a400}}
  .ph[data-state="waking"] .pw{background:#1f3a2f!important;color:var(--live)}
  .ph[data-state="waking"] .pw::after{content:"";position:absolute;inset:-4px;border-radius:50%;border:2px solid transparent;border-top-color:var(--live);animation:spin 1s linear infinite}
  .ph:not([data-state="on"]) .tvn .dot{background:#6b6870;animation:none}
  .ph[data-state="waking"] .tvn .dot,.ph[data-state="pairing"] .tvn .dot{background:#e0bd4b}
  .ph[data-state="laptop"] .tvn .dot{background:var(--power)}
  .ph[data-state="laptop"] .pw,.ph[data-state="start"] .pw{opacity:.3}

  .toast{position:absolute;left:50%;bottom:calc(84px + env(safe-area-inset-bottom));transform:translate(-50%,10px);z-index:7;max-width:calc(100% - 48px);
         background:#2a292f;color:var(--ink);font-size:13px;padding:9px 14px;border-radius:12px;box-shadow:0 8px 24px #0008;opacity:0;pointer-events:none;
         transition:opacity .25s,transform .3s var(--ease)}
  .toast.on{opacity:1;transform:translate(-50%,0)}

  /* liquid glass: the open app's colour pools behind the lower controls; the keys are glass over it */
  .amb{position:absolute;left:-40px;right:-40px;bottom:-60px;height:440px;pointer-events:none;z-index:-1;filter:blur(30px);opacity:.42;transition:opacity .4s;
       background:radial-gradient(60% 55% at 30% 55%,color-mix(in srgb,var(--app) 55%,transparent),transparent 70%),
                  radial-gradient(50% 45% at 80% 80%,color-mix(in srgb,var(--app) 35%,#6a5cff 20%),transparent 70%)}
  .ph:not([data-state="on"]) .amb{opacity:0}
  .row3 button,.vol,.g4 button:not(.c),#addCancel,.dock{background:linear-gradient(180deg,#ffffff1f,#ffffff08 55%,#ffffff10);position:relative;isolation:isolate;
       box-shadow:inset 0 1px .5px #ffffff73,inset 0 -1px 1px #ffffff14,0 10px 28px #00000073,0 1px 2px #0006}
  .row3 button::before,.vol::before,.g4 button:not(.c)::before,#addCancel::before,.dock::before{content:"";position:absolute;inset:0;border-radius:inherit;pointer-events:none;z-index:-1;
       background:radial-gradient(120% 90% at 25% -30%,#ffffff30,transparent 55%)}
  .row3 button::after,.vol::after,.g4 button:not(.c)::after,#addCancel::after,.dock::after{content:"";position:absolute;inset:0;border-radius:inherit;padding:1px;pointer-events:none;
       background:linear-gradient(155deg,#ffffff80,#ffffff10 35%,#ffffff05 60%,#ffffff40);
       -webkit-mask:linear-gradient(#000 0 0) content-box,linear-gradient(#000 0 0);-webkit-mask-composite:xor;mask-composite:exclude}
  .ph .row3 button.held,.ph .g4 button.held:not(.c),.ph #addCancel.held{background:linear-gradient(180deg,#ffffff33,#ffffff14)}
  .vol button{background:transparent}
  .ph .vol button.held,.vol .mid.down{background:#ffffff14}
  .dock{margin-left:36px;margin-right:36px}
  .dock .ind{background:linear-gradient(180deg,#ffffff38,#ffffff12);box-shadow:inset 0 1px .5px #ffffffa0,inset 0 -1px 1px #ffffff20,0 4px 12px #0005}
  .ph.s-add #addBtn .ic{box-shadow:inset 0 0 0 1.5px #ffffffb0,0 0 18px #ffffff30;color:var(--ink)}
  /* sheets float as frosted glass over the dimmed remote */
  .sheet{left:8px;right:8px;bottom:calc(8px + env(safe-area-inset-bottom));border-radius:30px;padding-bottom:16px;transform:translateY(calc(100% + 24px));
       background:linear-gradient(180deg,#2a283099,#16151acc);-webkit-backdrop-filter:blur(30px) saturate(160%);backdrop-filter:blur(30px) saturate(160%);
       box-shadow:inset 0 1px .5px #ffffff66,0 -10px 40px #0008}
  .sheet .grab{background-color:#ffffff30}
  .kbrow button,.numhead button,.keypad button{background:linear-gradient(180deg,#ffffff1a,#ffffff0a);box-shadow:inset 0 1px .5px #ffffff5c,inset 0 -1px 1px #ffffff10}
  .ph .kbrow button.held,.ph .numhead button.held,.ph .keypad button.held{background:#ffffff2e}
  /* More opens above Back, Home and Play, which stay; the pad gets shorter and volume steps aside */
  .vol{transition:opacity .2s,visibility 0s}
  .ph.s-more .lower{height:224px}
  .ph.s-more .lp.on[data-p="std"]{transform:translateY(148px)}
  .ph.s-more #vol{opacity:0;visibility:hidden;pointer-events:none;transition:opacity .15s,visibility 0s .15s}

  /* small phones: the app row shrinks before the pad does */
  /* 'compact' is set from the screen height (640 px or less) by fit(), never while the Keyboard sheet holds the layout */
  .ph.compact .ap{width:42px}.ph.compact .ap .ic{width:42px;height:42px;border-radius:13px}.ph.compact .ap .lb{display:none}
  .ph.compact .rail{padding:8px 0 2px}.ph.compact .top{padding-top:12px}
  .ph.compact .row3 button{height:60px}.ph.compact .vol{height:56px}.ph.compact .lower{height:128px}
  .ph.compact .addp input,.ph.compact .addp .btns button{height:42px}
  .ph.compact .dock{margin-top:10px;margin-bottom:12px}
  .ph.compact .keypad button{height:50px}
  .ph.compact .g4 button{height:40px}.ph.compact .g4 .c{height:22px}
  .ph.compact.s-more .lower{height:192px}
  .ph.compact.s-more .lp.on[data-p="std"]{transform:translateY(132px)}
  /* Keyboard sheet open: the remote keeps its height (the phone keyboard would shrink and reflow it), and the sheet rides on the keyboard */
  .ph.frozen .kbsheet{position:fixed;left:max(8px,calc(50% - 232px));right:max(8px,calc(50% - 232px))}
  .ph button:focus-visible,.ph .ap:focus-visible,.ph .vol .mid:focus-visible{outline:2px solid var(--ink);outline-offset:2px}
  /* phones turned sideways: a browser tab can't lock the screen, so ask for upright (installed, the manifest locks it) */
  .turn{display:none}
  @media (orientation:landscape) and (pointer:coarse) and (max-height:520px){
    .ph > :not(.turn){opacity:0!important}   /* .turn covers the page, so nothing underneath takes a tap */
    .turn{display:grid;place-items:center;align-content:center;gap:12px;position:absolute;inset:0;z-index:9;color:var(--dim);font-size:14px;text-align:center}
    .turn svg{width:40px;height:40px;color:var(--ink)}
  }
  @media (prefers-reduced-motion:reduce){.ph *,.ph *::after{animation:none!important;transition:none!important}}
</style>
</head>
<body>
<div class="ph" id="ph" data-state="start"><span class="amb"></span>
  <div class="turn" aria-live="polite"><svg viewBox="0 0 24 24"><rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/></svg>Turn your phone upright to use the remote</div>
  <div class="top">
    <div class="tvn"><span class="n" id="tvname">TV Remote</span><span class="s"><i class="dot"></i><span id="stat">Connecting…</span></span></div>
    <button class="pw" id="pw" aria-label="Power"><svg viewBox="0 0 24 24"><path d="M12 3.5v8"/><path d="M6.4 6.6a8 8 0 1 0 11.2 0"/></svg></button>
  </div>

  <div class="rail"><div class="track" id="rail" aria-label="Apps"></div></div>

  <div class="rmain">
    <div class="box m-pad" id="box">
      <div class="pad" id="pad" aria-label="Touchpad: swipe to move, tap for OK">
        <div class="grain"></div>
        <div class="hint">Swipe to move<br>Tap for OK<br>Longer swipe, more steps<br>Swipe and hold: the TV keeps going</div>
        <div class="glow" id="glow"></div><div class="ripple" id="rip"></div>
        <div class="edge r"></div><div class="edge l"></div><div class="edge u"></div><div class="edge d"></div>
        <div class="steps" id="steps"></div><div class="chev" id="chev"><svg viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></div>
      </div>
      <div class="dpwrap" id="dpw">
        <div class="dpad">
          <button class="u" data-key="KEY_UP" data-rep data-h="tick" aria-label="Up"><svg viewBox="0 0 24 24"><path d="m6 15 6-6 6 6"/></svg></button>
          <button class="l" data-key="KEY_LEFT" data-rep data-h="tick" aria-label="Left"><svg viewBox="0 0 24 24"><path d="m15 6-6 6 6 6"/></svg></button>
          <button class="k" data-key="KEY_ENTER">OK</button>
          <button class="r" data-key="KEY_RIGHT" data-rep data-h="tick" aria-label="Right"><svg viewBox="0 0 24 24"><path d="m9 6 6 6-6 6"/></svg></button>
          <button class="d" data-key="KEY_DOWN" data-rep data-h="tick" aria-label="Down"><svg viewBox="0 0 24 24"><path d="m6 9 6 6 6-6"/></svg></button>
        </div>
      </div>
      <div class="modesw" id="modesw" role="radiogroup" aria-label="Control style">
        <button class="on" data-m="pad" role="radio" aria-checked="true" aria-label="Touchpad" title="Touchpad"><svg viewBox="0 0 24 24"><rect x="4" y="4" width="16" height="16" rx="4"/><circle cx="12" cy="12" r="2.2" fill="currentColor" stroke="none"/></svg></button>
        <button data-m="dpad" role="radio" aria-checked="false" aria-label="Buttons" title="Buttons"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="8.5"/><path d="m9.5 7.5 2.5-2 2.5 2M9.5 16.5l2.5 2 2.5-2M7.5 9.5l-2 2.5 2 2.5M16.5 9.5l2 2.5-2 2.5"/></svg></button>
      </div>
    </div>

    <div class="lower" id="lower">
      <div class="lp on" data-p="std">
        <div class="row3">
          <button data-key="KEY_RETURN" aria-label="Back"><svg viewBox="0 0 24 24"><path d="M9.5 14.5 4.5 9.5l5-5"/><path d="M4.5 9.5H15a4.5 4.5 0 0 1 0 9h-3"/></svg></button>
          <button data-key="KEY_HOME" aria-label="Home"><svg viewBox="0 0 24 24"><path d="M4 10.5 12 4l8 6.5V19a1 1 0 0 1-1 1h-4.5v-5.5h-5V20H5a1 1 0 0 1-1-1z"/></svg></button>
          <button data-key="PLAYPAUSE" aria-label="Play or pause" id="pp"><svg viewBox="0 0 24 24"><path d="M5 5.5v13l8.5-6.5z"/><path d="M16.5 6v12M20 6v12"/></svg></button>
        </div>
        <div class="vol nolvl" id="vol">
          <button data-key="KEY_VOLDOWN" data-rep data-h="tick" aria-label="Volume down"><svg viewBox="0 0 24 24"><path d="M6 12h12"/></svg></button>
          <div class="mid" id="mute" role="slider" aria-label="Volume. Tap to mute" aria-valuemin="0" aria-valuemax="100" tabindex="0"><i class="fill"></i><svg viewBox="0 0 24 24"><path d="M11 5 6.5 9H3.5v6h3L11 19z"/><path d="M15.5 9.5a3.5 3.5 0 0 1 0 5M18 7a7 7 0 0 1 0 10"/></svg><b id="vnum">Volume</b></div>
          <button data-key="KEY_VOLUP" data-rep data-h="tick" aria-label="Volume up"><svg viewBox="0 0 24 24"><path d="M6 12h12M12 6v12"/></svg></button>
        </div>
      </div>

      <div class="lp" data-p="more">
        <div class="g4">
          <button data-key="KEY_SOURCE"><svg viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="12" rx="2"/><path d="M8 21h8"/></svg>Source</button>
          <button data-key="KEY_MENU"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="3"/><path d="M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3M5.3 5.3l2.1 2.1M16.6 16.6l2.1 2.1M5.3 18.7l2.1-2.1M16.6 7.4l2.1-2.1"/></svg>Settings</button>
          <button data-key="KEY_INFO"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.01"/></svg>Info</button>
          <button data-key="KEY_GUIDE"><svg viewBox="0 0 24 24"><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 9h18M9 9v11"/></svg>Guide</button>
        </div>
        <div class="g4">
          <button data-key="KEY_CHUP" data-rep aria-label="Channel up"><svg viewBox="0 0 24 24"><path d="m6 15 6-6 6 6"/></svg>CH</button>
          <button data-key="KEY_CHDOWN" data-rep aria-label="Channel down"><svg viewBox="0 0 24 24"><path d="m6 9 6 6 6-6"/></svg>CH</button>
          <button data-key="KEY_REWIND"><svg viewBox="0 0 24 24"><path d="M11 17 4 12l7-5zM20 17l-7-5 7-5z"/></svg>Rewind</button>
          <button data-key="KEY_FF" aria-label="Fast forward"><svg viewBox="0 0 24 24"><path d="m13 17 7-5-7-5zM4 17l7-5-7-5z"/></svg>Forward</button>
        </div>
        <div class="g4"><button class="c" data-key="KEY_RED" style="background:#e0524b" aria-label="Red"></button><button class="c" data-key="KEY_GREEN" style="background:#46a865" aria-label="Green"></button><button class="c" data-key="KEY_YELLOW" style="background:#e0bd4b" aria-label="Yellow"></button><button class="c" data-key="KEY_CYAN" style="background:#4b86e0" aria-label="Blue"></button></div>
      </div>

      <div class="lp addp" data-p="add" id="addp">
        <div class="t" id="addT">Paste an app ID. The TV checks it before adding.</div>
        <div class="res" id="addRes" aria-live="polite"></div>
        <input id="addId" placeholder="e.g. 3202306031311" autocomplete="off" autocapitalize="off" spellcheck="false" maxlength="64" aria-label="App ID">
        <div class="btns"><button id="addCancel">Cancel</button><button class="ok" id="addOk">Check and add</button></div>
      </div>
    </div>
  </div>

  <div class="dock" id="dock">
    <span class="ind" id="ind"></span>
    <button data-p="kb"><svg viewBox="0 0 24 24"><rect x="3" y="6" width="18" height="12" rx="2.5"/><path d="M7 10h.01M10.5 10h.01M14 10h.01M17.5 10h.01M8 14h8"/></svg>Keyboard</button>
    <button data-p="nums"><svg viewBox="0 0 24 24"><path d="M5 9h14M5 15h14M10 4 8 20M16 4l-2 16"/></svg>Keypad</button>
    <button data-p="more"><svg viewBox="0 0 24 24"><circle cx="6" cy="12" r="1.2"/><circle cx="12" cy="12" r="1.2"/><circle cx="18" cy="12" r="1.2"/></svg>More</button>
  </div>

  <div class="scrim" id="scrim"></div>
  <div class="sheet kbsheet" id="kbsheet" role="dialog" aria-label="Type on the TV"><div class="grab"></div>
    <div class="autokb">The TV opened its keyboard, so this opened too</div>
    <div class="kbrow"><button id="kbclose" aria-label="Close keyboard"><svg viewBox="0 0 24 24"><path d="m6 9 6 6 6-6"/></svg></button><input class="tin" id="tin" placeholder="Type on the TV" autocomplete="off" maxlength="500" enterkeyhint="search" aria-label="Text for the TV"></div>
    <div class="kbcap">Typing shows up in the TV's own search and sign-in boxes. YouTube and Netflix use their own keyboards, which don't accept it.</div>
  </div>

  <div class="sheet numsheet" id="numsheet" role="dialog" aria-label="Number pad"><div class="grab"></div>
    <div class="numhead"><div class="disp" id="disp" aria-live="polite"></div><button id="numclose" aria-label="Close number pad"><svg viewBox="0 0 24 24"><path d="m6 9 6 6 6-6"/></svg></button></div>
    <div class="keypad" id="keypad"></div>
  </div>

  <div class="stcard" id="card" role="status" aria-live="polite">
    <div class="ci" id="cardIcon"></div><h4 id="cardTitle"></h4><p id="cardBody"></p><button class="act" id="cardAct" hidden></button>
  </div>
  <div class="toast" id="toast" role="alert"></div>
</div>

<script>
(() => {
  const $ = id => document.getElementById(id);
  const ph = $('ph');
  const vib = p => { try { navigator.vibrate && navigator.vibrate(p); } catch (e) {} };
  const H = {tick: 6, tap: 12, big: [14, 50, 14]};
  const esc = s => String(s).replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
  const store = {
    get(k, area) { try { return (area || localStorage).getItem(k); } catch (e) { return null; } },
    set(k, v, area) { try { (area || localStorage).setItem(k, v); } catch (e) {} }
  };

  // one random id per tab, so the laptop can tell phones apart
  const CLIENT = (() => {
    let c = store.get('remote.client', sessionStorage);
    if (!c || !/^[A-Za-z0-9]{16}$/.test(c)) {
      const abc = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
      c = Array.from(crypto.getRandomValues(new Uint8Array(16)), b => abc[b % 62]).join('');
      store.set('remote.client', c, sessionStorage);
    }
    return c;
  })();

  // ---- talking to the laptop ----
  let fails = 0, laptopDown = false, last = null, pollT = null, polling = false;
  const net = async (path, opts = {}) => {
    const ctl = new AbortController(), t = setTimeout(() => ctl.abort(), opts.timeout || 8000);
    let r;
    try {
      r = await fetch(path, {method: opts.method || 'GET', body: opts.body, cache: 'no-store', signal: ctl.signal,
                             headers: {'X-Client': CLIENT, 'Content-Type': 'application/json'}});
    } catch (e) {
      clearTimeout(t);
      if (++fails >= 2 && !laptopDown) { laptopDown = true; render(); }
      throw new Error('Laptop not responding');
    }
    clearTimeout(t);
    fails = 0;
    if (laptopDown) { laptopDown = false; render(); }
    let j = {};
    try { j = await r.json(); } catch (e) {}
    if (!r.ok || j.ok === false) throw new Error(j.error || ('Error ' + r.status));
    return j;
  };
  const get = (p, timeout) => net(p, {timeout});
  const post = (p, body, timeout) => net(p, {method: 'POST', body: JSON.stringify(body || {}), timeout});

  const toastEl = $('toast'); let toastT = null;
  const toast = msg => { toastEl.textContent = msg; toastEl.classList.add('on'); clearTimeout(toastT); toastT = setTimeout(() => toastEl.classList.remove('on'), 2600); };

  const stat = $('stat'); let statText = stat.textContent;
  const setStat = t => {
    if (t === statText) return; statText = t;
    stat.classList.add('out'); setTimeout(() => { stat.textContent = statText; stat.classList.remove('out'); }, 200);
  };

  // ---- keys: sent in order, one request at a time ----
  let keyQ = Promise.resolve(), keyPending = 0;
  const sendKey = (key, action = 'click', isRepeat = false) => {
    if (isRepeat && keyPending > 2) return;          // a slow TV: drop repeats rather than pile them up
    keyPending++;
    keyQ = keyQ.then(() => post('/api/key', {key, action}, 4000)).catch(e => { if (action !== 'release') toast(e.message); })
               .finally(() => keyPending--);
  };
  const longPress = () => !!(last && last.long_press);
  const VOLKEYS = ['KEY_VOLUP', 'KEY_VOLDOWN', 'KEY_MUTE'];
  let fastUntil = 0;
  const followVolume = () => { fastUntil = Date.now() + 3000; if (!polling) { clearTimeout(pollT); pollT = setTimeout(poll, 400); } };

  // press rule: counts after 100 ms of rest, or on release without moving; >10 px or pointercancel drops it
  const SLOP = 10, REST = 100, REP_FIRST = 320, REP_EVERY = 140;
  let pp = 'KEY_PAUSE';                             // so the first tap sends KEY_PLAY
  let pr = null;
  const prStop = (send) => {
    if (!pr) return; const p = pr; pr = null;
    clearTimeout(p.wait); clearTimeout(p.repWait); clearInterval(p.rep);
    if (send && !p.fired) fire(p, true);           // a quick tap: one key, never the repeat
    if (p.key === 'PLAYPAUSE' && p.fired && send) {
      // a tap toggles; a hold of 600 ms or more sends the other key than a tap would
      const tap = pp === 'KEY_PLAY' ? 'KEY_PAUSE' : 'KEY_PLAY';
      const k = Date.now() - p.t0 < 600 ? tap : pp;
      sendKey(k); pp = k;
    }
    if (p.pressed) { sendKey(p.key, 'release'); if (VOLKEYS.includes(p.key)) followVolume(); }
    setTimeout(() => p.b.classList.remove('held'), 90);
  };
  const fire = (p, tapOnly) => {
    p.fired = true; p.b.classList.add('held'); vib(H[p.b.dataset.h || 'tap']);
    if (p.key === 'PLAYPAUSE') return;               // decided on release
    if (longPress() && !tapOnly) { p.pressed = true; sendKey(p.key, 'press'); if (VOLKEYS.includes(p.key)) followVolume(); return; }
    const one = isRep => { sendKey(p.key, 'click', isRep); if (VOLKEYS.includes(p.key)) followVolume(); };
    one(false);
    if (p.b.hasAttribute('data-rep') && !tapOnly)     // repeats buzz no more: one buzz per press
      p.repWait = setTimeout(() => { p.rep = setInterval(() => one(true), REP_EVERY); }, REP_FIRST);
  };
  ph.addEventListener('pointerdown', e => {
    const b = e.target.closest('button[data-key]'); if (!b || pr || b.disabled) return;
    pr = {b, key: b.dataset.key, id: e.pointerId, x: e.clientX, y: e.clientY, t0: Date.now(), fired: false, pressed: false};
    const p = pr; p.wait = setTimeout(() => { if (pr === p) fire(p); }, REST);
  });
  ph.addEventListener('pointermove', e => {
    if (!pr || e.pointerId !== pr.id) return;
    if (Math.hypot(e.clientX - pr.x, e.clientY - pr.y) > SLOP) prStop(false);
  });
  document.addEventListener('pointerup', e => { if (pr && e.pointerId === pr.id) prStop(true); });
  document.addEventListener('pointercancel', e => { if (pr && e.pointerId === pr.id) prStop(false); });
  const releaseAll = () => { prStop(false); padEnd(null); };
  window.addEventListener('blur', releaseAll);
  window.addEventListener('pagehide', releaseAll);
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') releaseAll(); else poll(); });
  // keyboard users: Enter/Space on a focused key
  ph.addEventListener('click', e => {
    if (e.detail !== 0) return;                      // real pointer clicks are handled above
    const b = e.target.closest('button[data-key]'); if (!b) return;
    if (b.dataset.key === 'PLAYPAUSE') { pp = pp === 'KEY_PLAY' ? 'KEY_PAUSE' : 'KEY_PLAY'; sendKey(pp); } else sendKey(b.dataset.key);
  });

  // ---- touchpad / buttons switch ----
  const pad = $('pad'), box = $('box'), msw = $('modesw');
  const setMode = m => {
    msw.querySelectorAll('button').forEach(x => { const on = x.dataset.m === m; x.classList.toggle('on', on); x.setAttribute('aria-checked', on); });
    box.classList.toggle('m-pad', m === 'pad'); box.classList.toggle('m-dpad', m === 'dpad');
  };
  setMode(store.get('remote.mode') === 'dpad' ? 'dpad' : 'pad');
  msw.addEventListener('pointerdown', e => e.stopPropagation());
  msw.addEventListener('click', e => {
    const b = e.target.closest('button[data-m]'); if (!b) return; vib(H.tick);
    setMode(b.dataset.m); store.set('remote.mode', b.dataset.m);
  });

  // ---- touchpad ----
  const glow = $('glow'), rip = $('rip'), chev = $('chev'), stepsEl = $('steps');
  const edges = {r: pad.querySelector('.edge.r'), l: pad.querySelector('.edge.l'), u: pad.querySelector('.edge.u'), d: pad.querySelector('.edge.d')};
  const DIRS = {r: ['KEY_RIGHT', 1, 0, '0deg'], l: ['KEY_LEFT', -1, 0, '180deg'], u: ['KEY_UP', 0, -1, '-90deg'], d: ['KEY_DOWN', 0, 1, '90deg']};
  const SWIPE = 28, STEP = 56, HOLD = 420, HOLD_EVERY = 170;
  let s = null, dotsT = null;
  const local = e => { const r = pad.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  const swipe = (d, isRepeat) => {
    const [key, dx, dy, rot] = DIRS[d]; sendKey(key, 'click', isRepeat); if (!isRepeat) vib(H.tick);
    chev.style.setProperty('--dx', dx); chev.style.setProperty('--dy', dy); chev.style.setProperty('--rot', rot);
    chev.classList.remove('go'); void chev.offsetWidth; chev.classList.add('go');
    const ed = edges[d]; ed.classList.add('show'); requestAnimationFrame(() => requestAnimationFrame(() => ed.classList.remove('show')));
  };
  const dots = n => { stepsEl.innerHTML = '<i></i>'.repeat(Math.min(n, 9)); stepsEl.classList.add('on'); clearTimeout(dotsT); dotsT = setTimeout(() => stepsEl.classList.remove('on'), 700); };
  const startHold = () => {
    if (!s) return; s.long = true; const d = s.dir;
    if (longPress()) { s.pressed = DIRS[d][0]; sendKey(s.pressed, 'press'); return; }
    s.rep = setInterval(() => swipe(d, true), HOLD_EVERY);
  };
  const padEnd = e => {
    pad.classList.remove('touch'); if (!s) return; const p = s; s = null;
    clearTimeout(p.holdT); clearInterval(p.rep);
    if (p.pressed) sendKey(p.pressed, 'release');
    if (e && e.type === 'pointerup' && !p.fired) {
      sendKey('KEY_ENTER'); vib(H.tap); const [x, y] = local(e);
      rip.style.left = x + 'px'; rip.style.top = y + 'px'; rip.classList.remove('go'); void rip.offsetWidth; rip.classList.add('go');
    }
  };
  pad.addEventListener('pointerdown', e => {
    if (s) return;
    const [x, y] = local(e); s = {id: e.pointerId, x: e.clientX, y: e.clientY, fired: false};
    try { pad.setPointerCapture(e.pointerId); } catch (err) {}
    pad.classList.add('touch', 'used'); glow.style.left = x + 'px'; glow.style.top = y + 'px';
  });
  pad.addEventListener('pointermove', e => {
    if (!s || e.pointerId !== s.id) return; const [x, y] = local(e); glow.style.left = x + 'px'; glow.style.top = y + 'px';
    if (s.fired) {                                   // longer swipe = more steps: one more every 56 px along the direction
      const [, ddx, ddy] = DIRS[s.dir]; const along = (e.clientX - s.lx) * ddx + (e.clientY - s.ly) * ddy;
      if (along > STEP && !s.long) { s.lx = e.clientX; s.ly = e.clientY; swipe(s.dir); s.n++; dots(s.n);
        clearTimeout(s.holdT); s.holdT = setTimeout(startHold, HOLD); }
      return;
    }
    const dx = e.clientX - s.x, dy = e.clientY - s.y;
    if (Math.hypot(dx, dy) > SWIPE) {
      s.fired = true; const d = Math.abs(dx) > Math.abs(dy) ? (dx > 0 ? 'r' : 'l') : (dy > 0 ? 'd' : 'u');
      s.dir = d; s.lx = e.clientX; s.ly = e.clientY; s.n = 1; swipe(d); dots(1);
      s.holdT = setTimeout(startHold, HOLD);
    }
  });
  pad.addEventListener('pointerup', e => { if (s && e.pointerId === s.id) padEnd(e); });
  pad.addEventListener('pointercancel', e => { if (s && e.pointerId === s.id) padEnd(e); });

  // ---- bottom area, dock and sheets ----
  const lower = $('lower'), dock = $('dock'), ind = $('ind');
  const panels = [...lower.querySelectorAll('.lp')];
  let cur = 'std';
  const tin = $('tin');
  let typed = false, autoKb = false;
  // compact layout from the screen height, but not while the Keyboard sheet holds the layout
  const fit = () => { if (!ph.classList.contains('frozen')) ph.classList.toggle('compact', innerHeight <= 640); };
  window.addEventListener('resize', fit); fit();
  let thaw = null;
  const freeze = () => {
    if (thaw) { thaw(); thaw = null; }
    ph.style.height = ph.getBoundingClientRect().height + 'px'; ph.classList.add('frozen');
  };
  const unfreeze = () => {             // wait for the phone keyboard to go away, or the remote would reflow under it
    const h = parseFloat(ph.style.height) || 0;
    let t = null;
    const done = () => { window.removeEventListener('resize', check); clearTimeout(t); thaw = null; ph.style.height = ''; ph.classList.remove('frozen'); fit(); };
    const check = () => { if (innerHeight >= h - 2) done(); };
    window.addEventListener('resize', check); t = setTimeout(done, 1500); thaw = () => { window.removeEventListener('resize', check); clearTimeout(t); };
    check();
  };
  const show = (name, opts = {}) => {
    const prev = cur; if (prev === name && !opts.force) return; cur = name;
    if (name === 'kb' && prev !== 'kb') freeze();
    if (prev === 'kb' && name !== 'kb') { kbClosed(); unfreeze(); }
    ph.classList.toggle('s-kb', name === 'kb'); ph.classList.toggle('s-nums', name === 'nums');
    if (name !== 'kb') { ph.classList.remove('auto'); tin.classList.remove('tap'); autoKb = false; }
    panels.forEach(p => p.classList.toggle('on', p.dataset.p === (['kb', 'nums'].includes(name) ? 'std' : name) || (name === 'more' && p.dataset.p === 'std')));
    ph.classList.toggle('s-more', name === 'more'); ph.classList.toggle('s-add', name === 'add');
    if (['kb', 'nums'].includes(prev) && !['kb', 'nums'].includes(name)) {
      if (document.activeElement) document.activeElement.blur();
      const db = dock.querySelector(`button[data-p="${prev}"]`); if (db && !opts.noFocus) db.focus({preventScroll: true});
    }
    const idx = ['kb', 'nums', 'more'].indexOf(name);
    dock.querySelectorAll('button').forEach((b, i) => b.classList.toggle('on', i === idx));
    if (idx >= 0) { ind.style.opacity = 1; ind.style.transform = `translateX(${idx * 100}%)`; } else ind.style.opacity = 0;
    if (name === 'kb') {
      if (opts.auto) { autoKb = true; ph.classList.add('auto'); tin.classList.add('tap'); tin.placeholder = 'Tap to type'; }
      else { tin.placeholder = 'Type on the TV'; tin.focus({preventScroll: true}); }
    }
    if (name === 'nums') setTimeout(() => { const k = document.querySelector('#keypad button'); k && k.focus({preventScroll: true}); }, 200);
  };
  $('kbclose').addEventListener('click', () => { vib(H.tick); show('std'); });
  $('numclose').addEventListener('click', () => { vib(H.tick); show('std'); });
  $('scrim').addEventListener('click', () => show('std'));
  document.addEventListener('keydown', e => { if (e.key === 'Escape' && ['kb', 'nums'].includes(cur)) show('std'); });
  document.querySelectorAll('.sheet .grab').forEach(g => {
    let y0 = null;
    g.addEventListener('pointerdown', e => { y0 = e.clientY; try { g.setPointerCapture(e.pointerId); } catch (err) {} });
    g.addEventListener('pointerup', e => { if (y0 != null && e.clientY - y0 > 30) show('std'); y0 = null; });
  });
  dock.addEventListener('click', e => { const b = e.target.closest('button[data-p]'); if (!b) return; vib(H.tick); show(cur === b.dataset.p ? 'std' : b.dataset.p); });

  // ---- typing: whole text to the TV on each change, one request at a time ----
  let tBusy = false, tNext = null;
  const sendText = v => {
    typed = true;
    if (tBusy) { tNext = v; return; }
    tBusy = true;
    post('/api/text', {text: v}, 4000).catch(e => toast(e.message)).finally(() => {
      tBusy = false; if (tNext !== null) { const n = tNext; tNext = null; sendText(n); }
    });
  };
  const kbClosed = () => {
    if (typed) { typed = false; post('/api/text/end', {}, 4000).catch(() => {}); }
  };
  tin.addEventListener('input', () => { tin.classList.remove('tap'); sendText(tin.value); vib(3); });
  tin.addEventListener('focus', () => tin.classList.remove('tap'));
  const search = () => {
    vib(H.tap);
    const go = () => { typed = false; post('/api/text/end', {}, 4000).catch(() => {}).finally(() => sendKey('KEY_ENTER')); };
    const wait = () => (tBusy || tNext !== null) ? setTimeout(wait, 50) : go();
    wait(); tin.value = ''; show('std', {noFocus: true});
  };
  tin.addEventListener('keydown', e => { if (e.key === 'Enter') { e.preventDefault(); search(); } });

  // ---- numbers ----
  const disp = $('disp'), kp = $('keypad'); let dispT = null;
  const NUMS = [['1'], ['2'], ['3'], ['4'], ['5'], ['6'], ['7'], ['8'], ['9'], ['Prev', 'KEY_PRECH', 'Previous channel'], ['0'], ['List', 'KEY_CH_LIST', 'Channel list']];
  kp.innerHTML = NUMS.map(([t, k, l]) => `<button data-key="${k || 'KEY_' + t}" class="${k ? 'sm' : ''}" aria-label="${l || t}">${t}</button>`).join('');
  kp.addEventListener('pointerup', e => {
    const b = e.target.closest('button'); if (!b) return; const n = b.textContent;
    if (/^\d$/.test(n)) { disp.textContent = (disp.textContent + n).slice(-4); clearTimeout(dispT); dispT = setTimeout(() => disp.textContent = '', 2500); }
  });

  // ---- apps ----
  const BRAND = {
    '3201907018807': {bg: '#e50914', tint: '#e50914', ic: '<b>N</b>', short: 'Netflix'},
    '3201910019365': {bg: '#0f79af', tint: '#1a98ff', ic: '<b>p</b>', short: 'Prime'},
    '3202306031311': {bg: '#5b3f8f', tint: '#8a5cf6', ic: '<svg viewBox="0 0 24 24" style="fill:#fff;stroke:none"><path d="M12 3 21 12 12 21 3 12z"/></svg>', short: 'Stremio'},
    '111299001912': {bg: '#d9302b', tint: '#ff3b30', ic: '<svg viewBox="0 0 24 24" style="fill:#fff;stroke:none"><path d="M9 7.5v9l7.5-4.5z"/></svg>', short: 'YouTube'}
  };
  const NEUTRAL = '#77737d';
  const rail = $('rail'); let apps = [], opening = null, removing = null;
  const appName = id => { const a = apps.find(x => x.appId === id); return a ? a.name : ''; };
  const renderApps = () => {
    rail.innerHTML = apps.map(a => {
      const br = BRAND[a.appId], label = br ? br.short : a.name;
      if (!a.appId) return `<div class="ap off" title="Not set up yet" aria-disabled="true"><div class="ic" style="background:#13235a"><b>${esc(a.name.charAt(0))}</b></div><span class="lb">${esc(label)}</span></div>`;
      const ic = br ? `<div class="ic" style="background:${br.bg}">${br.ic}</div>` : `<div class="ic"><b>${esc(a.name.charAt(0).toUpperCase())}</b></div>`;
      return `<div class="ap${a.added ? ' added' : ''}" role="button" tabindex="0" data-id="${esc(a.appId)}" aria-label="Open ${esc(a.name)}">${ic}<span class="lb">${esc(label)}</span></div>`;
    }).join('') + '<div class="ap add" id="addBtn" role="button" tabindex="0" aria-label="Add an app"><div class="ic"><svg viewBox="0 0 24 24"><path d="M12 6v12M6 12h12"/></svg></div><span class="lb">Add</span></div>';
    applyOpen();
  };
  const loadApps = () => get('/api/apps').then(j => { apps = j.apps; renderApps(); }).catch(() => {});
  const applyOpen = () => {
    const id = last && last.open;
    rail.querySelectorAll('.ap[data-id]').forEach(x => x.classList.toggle('open', x.dataset.id === id));
    ph.style.setProperty('--app', id && BRAND[id] ? BRAND[id].tint : NEUTRAL);
  };
  const launchApp = el => {
    const id = el.dataset.id, name = appName(id); vib(H.big);
    el.classList.remove('launch'); void el.offsetWidth; el.classList.add('launch');
    opening = {id, name, until: Date.now() + 8000}; setStat('Opening ' + name + '…');
    post('/api/app', {appId: id}, 15000).catch(e => { opening = null; toast(e.message); render(); });
  };
  let ad = null;
  rail.addEventListener('pointerdown', e => {
    const a = e.target.closest('.ap'); if (!a) return;
    ad = {a, x: e.clientX, y: e.clientY, long: false}; a.classList.add('down');
    if (a.classList.contains('added')) { const d = ad; d.t = setTimeout(() => { d.long = true; a.classList.remove('down'); vib(H.big); askRemove(a.dataset.id); }, 600); }
  });
  rail.addEventListener('pointermove', e => { if (ad && Math.hypot(e.clientX - ad.x, e.clientY - ad.y) > SLOP) { clearTimeout(ad.t); ad.a.classList.remove('down'); ad.moved = true; } });
  const adEnd = () => { if (ad) { clearTimeout(ad.t); ad.a.classList.remove('down'); } };
  rail.addEventListener('pointercancel', () => { adEnd(); ad = null; });
  rail.addEventListener('pointerup', adEnd);
  rail.addEventListener('click', e => {
    const a = e.target.closest('.ap'); const d = ad; ad = null;
    if (!a || (d && (d.moved || d.long))) return;
    if (a.id === 'addBtn') { vib(H.tick); openAdd(); return; }
    if (a.dataset.id) launchApp(a);
  });
  rail.addEventListener('keydown', e => { if ((e.key === 'Enter' || e.key === ' ') && e.target.closest('.ap')) { e.preventDefault(); e.target.click(); } });

  // add / remove panel
  const addp = $('addp'), addT = $('addT'), addId = $('addId'), addRes = $('addRes'), addOk = $('addOk');
  const res = (msg, err) => { addRes.textContent = msg; addRes.classList.toggle('err', !!err); addT.hidden = !!msg; };  // one line: hint or result
  const openAdd = () => {
    if (cur === 'add' && !removing) { show('std'); return; }
    removing = null; addp.classList.remove('rm'); addT.textContent = "Paste an app ID. The TV checks it before adding.";
    addOk.textContent = 'Check and add'; res(''); show('add', {force: true}); setTimeout(() => addId.focus({preventScroll: true}), 250);
  };
  const askRemove = id => {
    removing = id; addp.classList.add('rm'); addT.textContent = 'Remove ' + appName(id) + ' from the app row?';
    addOk.textContent = 'Remove'; res(''); show('add', {force: true});
  };
  $('addCancel').addEventListener('click', () => { removing = null; show('std'); });
  const addSubmit = () => {
    if (removing) {
      const id = removing;
      post('/api/apps/remove', {appId: id}).then(() => { removing = null; show('std'); loadApps(); }).catch(e => res(e.message, true));
      return;
    }
    const id = addId.value.trim(); if (!id) { res('Paste the app ID first', true); return; }
    res('Checking with the TV…'); addOk.disabled = true;
    post('/api/apps/add', {appId: id}, 10000)
      .then(j => { res('Added ' + j.app.name); vib(H.big); addId.value = ''; loadApps(); setTimeout(() => { if (cur === 'add') show('std'); }, 900); })
      .catch(e => res(e.message, true)).finally(() => addOk.disabled = false);
  };
  addOk.addEventListener('click', addSubmit);
  addId.addEventListener('keydown', e => { if (e.key === 'Enter') { e.preventDefault(); addSubmit(); } });

  // ---- volume: tap the middle = mute, drag across = set the level ----
  const vol = $('vol'), vmid = $('mute'), vnum = $('vnum');
  let vlev = null, vHoldUntil = 0, vSendT = null, vSentAt = 0;
  const hasLevel = () => last && typeof last.volume === 'number';
  const showVol = () => {
    const muted = !!(last && last.muted === true);
    vol.classList.toggle('nolvl', vlev === null); vol.classList.toggle('muted', muted);
    vnum.textContent = muted ? 'Muted' : (vlev === null ? 'Volume' : vlev);
    if (vlev === null) vmid.removeAttribute('aria-valuenow'); else { vol.style.setProperty('--v', vlev); vmid.setAttribute('aria-valuenow', vlev); }
  };
  const sendVol = () => {
    clearTimeout(vSendT);
    const go = () => { vSentAt = Date.now(); post('/api/volume', {level: vlev}, 4000).catch(e => toast(e.message)); };
    const wait = 150 - (Date.now() - vSentAt);
    if (wait <= 0) go(); else vSendT = setTimeout(go, wait);
  };
  const setVol = (v, send) => {
    if (!hasLevel()) return; vlev = Math.max(0, Math.min(100, Math.round(v))); vHoldUntil = Date.now() + 1500; showVol();
    if (send) sendVol();
  };
  let vd = null;
  vmid.addEventListener('pointerdown', e => { vd = {x: e.clientX, y: e.clientY, v: vlev, moved: false, drag: false, id: e.pointerId}; vmid.classList.add('down'); try { vmid.setPointerCapture(e.pointerId); } catch (err) {} });
  vmid.addEventListener('pointermove', e => {
    if (!vd || e.pointerId !== vd.id) return; const dx = e.clientX - vd.x;
    if (Math.hypot(dx, e.clientY - vd.y) > 6) { vd.moved = true; vmid.classList.remove('down'); }   // any drag: never a mute
    if (Math.abs(dx) > 6 && hasLevel() && vd.v !== null) vd.drag = true;
    if (vd.drag) { const nv = Math.round(vd.v + dx / vmid.offsetWidth * 40); if (nv !== vlev) { setVol(nv, true); vib(3); } }
  });
  const vEnd = e => {
    vmid.classList.remove('down');
    if (vd && !vd.moved && e.type === 'pointerup') { vib(H.tap); sendKey('KEY_MUTE'); followVolume(); }
    vd = null;
  };
  vmid.addEventListener('pointerup', vEnd); vmid.addEventListener('pointercancel', vEnd);
  vmid.addEventListener('keydown', e => {
    if (['ArrowRight', 'ArrowUp'].includes(e.key)) { e.preventDefault(); setVol((vlev || 0) + 1, true); }
    if (['ArrowLeft', 'ArrowDown'].includes(e.key)) { e.preventDefault(); setVol((vlev || 0) - 1, true); }
    if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); sendKey('KEY_MUTE'); }
  });

  // ---- states ----
  const ICON = {
    tv: '<svg viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="12" rx="2"/><path d="M8 21h8"/></svg>',
    off: '<svg viewBox="0 0 24 24"><path d="M12 3.5v8"/><path d="M6.4 6.6a8 8 0 1 0 11.2 0"/></svg>',
    lock: '<svg viewBox="0 0 24 24"><rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/></svg>',
    wifi: '<svg viewBox="0 0 24 24"><path d="M2 8.5a15 15 0 0 1 20 0M5 12a10.5 10.5 0 0 1 14 0M8.5 15.5a5.5 5.5 0 0 1 7 0"/><path d="M12 19h.01"/><path d="m3 3 18 18"/></svg>',
    laptop: '<svg viewBox="0 0 24 24"><rect x="4" y="5" width="16" height="10" rx="1.5"/><path d="M2 19h20"/></svg>',
    spin: '<svg viewBox="0 0 24 24" class="spin"><path d="M12 3a9 9 0 1 1-9 9"/></svg>'
  };
  const reconnect = () => post('/api/connect').then(poll).catch(e => toast(e.message));
  const CARDS = {
    pairing: () => [ICON.tv, 'Press Allow on the TV', null, null, 'Waiting for the TV'],
    'pair-timeout': () => [ICON.tv, 'Nobody pressed Allow', 'The request timed out on the TV.', ['Ask again', reconnect], 'Not paired'],
    denied: () => [ICON.lock, 'The TV blocked this remote', 'Allow it on the TV: Settings → General → External Device Manager.', ['Try again', reconnect], 'Blocked'],
    off: () => [ICON.off, 'The TV is off', 'Tap the green power button to turn it on.', null, 'Off'],
    waking: () => [ICON.spin, 'Turning the TV on…', 'This takes a few seconds. Extra taps on power are ignored until it answers.', null, 'Turning on…'],
    unreachable: () => [ICON.wifi, "Can't reach the TV", "Check it's plugged in and on the same Wi-Fi. If it's off, the power button tries to wake it.", ['Try again', reconnect], 'Not found'],
    laptop: () => [ICON.laptop, 'Laptop not responding', 'This remote runs on the laptop. Make sure it is awake and the remote script is running.', ['Retry', () => poll()], 'Laptop offline']
  };
  const card = {i: $('cardIcon'), t: $('cardTitle'), b: $('cardBody'), a: $('cardAct')};
  let shownState = null, pairEnd = 0, pairT = null, prevImeForMe = false;
  const pairText = () => { const n = Math.max(0, Math.ceil((pairEnd - Date.now()) / 1000));
    card.b.innerHTML = `Use the TV's own remote. This phone is asking to control it.<br><span class="count">${n} s</span> left`; };
  function render() {
    const st = laptopDown ? 'laptop' : (last ? last.state : 'start');
    if (st !== shownState) {
      shownState = st; ph.dataset.state = st; clearInterval(pairT);
      if (st !== 'on' && st !== 'start' && cur !== 'std') show('std', {noFocus: true});
      const c = CARDS[st];
      if (c) {
        const [icon, title, body, act] = c();
        card.i.innerHTML = icon; card.t.textContent = title;
        if (body !== null) card.b.textContent = body;
        card.a.hidden = !act; card.a.textContent = act ? act[0] : ''; card.a.onclick = act ? act[1] : null;
        if (st === 'pairing') { pairText(); pairT = setInterval(pairText, 1000); }
      }
    }
    if (!last) return;
    $('tvname').textContent = last.name || 'Samsung TV';
    if (st === 'pairing' && typeof last.pair_left === 'number') { pairEnd = Date.now() + last.pair_left * 1000; pairText(); }
    if (st === 'on') {
      if (opening && (last.open === opening.id || Date.now() > opening.until)) opening = null;
      setStat(opening ? 'Opening ' + opening.name + '…' : (last.open ? appName(last.open) + ' is open' : 'Home screen'));
    } else if (CARDS[st]) setStat(CARDS[st]()[4]);
    applyOpen();
    // volume level, unless the phone is changing it right now
    if (!hasLevel()) vlev = null;
    else if (!vd && Date.now() > vHoldUntil) vlev = last.volume;
    showVol();
    // the TV opened its keyboard: open Type on the phone that was just used
    const mine = !!last.ime_for_me;
    if (st === 'on' && mine && !prevImeForMe && cur !== 'kb') { show('kb', {auto: true}); vib(H.tap); }
    if (!last.ime && autoKb && cur === 'kb' && !typed) show('std', {noFocus: true});
    prevImeForMe = mine;
  }

  // ---- power ----
  let powerBusy = false;
  $('pw').addEventListener('click', () => {
    const st = ph.dataset.state;
    if (powerBusy || ['waking', 'pairing', 'laptop', 'start'].includes(st)) return;
    powerBusy = true; vib(H.big);
    post('/api/power', {}, 6000).then(poll).catch(e => toast(e.message)).finally(() => { powerBusy = false; });
  });

  // ---- polling ----
  async function poll() {
    clearTimeout(pollT);
    if (polling) return; polling = true;
    try { last = await get('/api/status', 4000); } catch (e) {}
    polling = false;
    render();
    if (document.visibilityState === 'visible') pollT = setTimeout(poll, Date.now() < fastUntil ? 400 : 2000);
  }
  loadApps();
  poll();
})();
</script>
</body></html>"""

MANIFEST = json.dumps({
    "name": "TV Remote", "short_name": "Remote", "start_url": "/", "display": "standalone", "orientation": "portrait",
    "background_color": "#141317", "theme_color": "#141317",
    "icons": [{"src": "/icon.svg", "sizes": "any", "type": "image/svg+xml"}]})

ICON = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><rect width="512" height="512" rx="112" fill="#1c1e22"/><circle cx="256" cy="256" r="150" fill="#2a2d33"/><circle cx="256" cy="256" r="62" fill="#3ddc97"/></svg>"""


MAX_BODY = 4096


class BadInput(ValueError):
    pass


def make_handler(hub):
    def need(cond, msg):
        if not cond:
            raise BadInput(msg)

    def app_id(body):
        v = body.get("appId")
        need(valid_app_id(v), "That doesn't look like an app ID")
        return v

    class H(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def _out(self, code, body, ctype="application/json"):
            data = body.encode() if isinstance(body, str) else body
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def _json(self, obj, code=200):
            self._out(code, json.dumps(obj))

        def _client(self):
            c = self.headers.get("X-Client")
            return c if valid_client(c) else ""

        def do_GET(self):
            if self.path in ("/", "/index.html"):
                self._out(200, HTML, "text/html; charset=utf-8")
            elif self.path == "/manifest.json":
                self._out(200, MANIFEST, "application/manifest+json")
            elif self.path == "/icon.svg":
                self._out(200, ICON, "image/svg+xml")
            elif self.path == "/api/apps":
                self._json({"ok": True, "apps": hub.apps()})
            elif self.path == "/api/status":
                hub.touch()
                self._json(dict(hub.status(self._client()), ok=True))
            else:
                self._out(404, "not found", "text/plain")

        def _route(self, body):
            client = self._client()
            p = self.path
            if p == "/api/key":
                k, action = body.get("key"), body.get("action", "click")
                need(valid_key(k), "Bad key")
                need(action in Hub.CMDS, "Bad action")
                hub.key(k, action, client)
                return {}
            if p == "/api/text":
                t = body.get("text")
                need(isinstance(t, str) and len(t) <= 500, "Text must be at most 500 characters")
                hub.text(t, client)
                return {}
            if p == "/api/text/end":
                hub.text_end()
                return {}
            if p == "/api/app":
                hub.launch(app_id(body))
                return {}
            if p == "/api/apps/add":
                return {"app": hub.add_app(app_id(body))}
            if p == "/api/apps/remove":
                hub.remove_app(app_id(body))
                return {}
            if p == "/api/volume":
                v = body.get("level")
                need(type(v) is int and 0 <= v <= 100, "Volume must be a whole number from 0 to 100")
                hub.set_volume(v)
                return {}
            if p == "/api/power":
                return {"result": hub.power()}
            if p == "/api/connect":
                hub.reconnect()
                return {}
            return None

        def do_POST(self):
            try:
                n = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                n = -1
            if not 0 <= n <= MAX_BODY:
                return self._json({"ok": False, "error": "Bad request"}, 400)
            try:
                body = json.loads(self.rfile.read(n) or b"{}")
            except ValueError:
                return self._json({"ok": False, "error": "Bad request"}, 400)
            if not isinstance(body, dict):
                return self._json({"ok": False, "error": "Bad request"}, 400)
            try:
                out = self._route(body)
            except ValueError as e:          # BadInput and Hub's own refusals
                return self._json({"ok": False, "error": str(e)}, 400)
            except NotConnected as e:
                return self._json({"ok": False, "error": str(e)}, 503)
            except Exception as e:
                return self._json({"ok": False, "error": str(e) or e.__class__.__name__}, 502)
            if out is None:
                return self._json({"ok": False, "error": "Unknown endpoint"}, 404)
            return self._json(dict(out, ok=True))
    return H


def main():
    ap = argparse.ArgumentParser(description="Samsung TV virtual remote server")
    ap.add_argument("--tv", help="TV IP address (auto-discovered if omitted)")
    ap.add_argument("--port", type=int, default=8080)
    args = ap.parse_args()

    cfg = load_config()
    ip = args.tv or find_tv(cfg.get("tv_ip"))
    if not ip:
        ip = cfg.get("tv_ip")
        if not ip:
            sys.exit("No TV found. Turn the TV on (same Wi-Fi as this PC) and run again,\n"
                     "or pass --tv <TV IP> (TV: Settings > General > Network > Network Status).")
        print(f"No TV answered - using the last known address {ip}.")
    if cfg.get("tv_ip") != ip:
        cfg["tv_ip"] = ip
        save_config(cfg)

    tv = TV(ip, cfg)
    try:
        info = tv.fetch_info()
        print(f"Found {info['name']} {info['model']} at {ip}")
    except Exception:
        print(f"TV at {ip} isn't answering right now (off?). The remote will connect when it's on.")
    if not cfg.get("token"):
        print("First run: when a phone opens the remote, press Allow on the TV.")

    hub = Hub(tv)
    hub.start()
    srv = ThreadingHTTPServer(("0.0.0.0", args.port), make_handler(hub))
    url = f"http://{local_ip()}:{args.port}"
    print("\nScan with your phone (same Wi-Fi) to open the remote:\n")
    print_qr(url)
    print(f"\n  {url}\n\n(Ctrl+C to stop)")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
