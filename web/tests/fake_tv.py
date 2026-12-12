"""A stand-in for samsung_remote.TV, plus a fake clock, for tests and serve_fake.py."""


class Clock:
    def __init__(self, t=1000.0):
        self.t = t

    def __call__(self):
        return self.t

    def advance(self, s):
        self.t += s


class FakeTV:
    """Same public interface as samsung_remote.TV. Knobs are plain attributes."""

    def __init__(self, power="on", mac=None, token="tok", apps=None, volume=None, muted=False, ip="127.0.0.1"):
        self.ip = ip
        self.cfg = {}
        if mac:
            self.cfg["mac"] = mac
        if token:
            self.cfg["token"] = token
        self.power = power              # "on", "standby" or None (no answer)
        self.connect_result = None      # None = success, or an exception instance to raise
        self.apps = apps or {}          # {appId: {"name": str, "visible": bool}}
        self.volume = volume            # int, or None = UPnP unsupported
        self.muted = muted
        self.sent = []
        self.probes = 0
        self.connects = 0
        self._conn = False
        self._on_event = self._on_close = None

    # ---- device info / power ----
    def fetch_info(self, timeout=1.5):
        self.probes += 1
        if self.power is None:
            raise OSError("no answer")
        return {"name": "Fake TV", "model": "Q60", "power": self.power}

    def wake(self):
        if not self.cfg.get("mac"):
            raise RuntimeError("TV MAC unknown - turn the TV on once while the server runs")
        self.sent.append(("wake",))

    # ---- websocket ----
    @property
    def connected(self):
        return self._conn

    def connect(self, on_event, on_close, timeout=30):
        self.connects += 1
        if self.connect_result is not None:
            raise self.connect_result
        self._on_event, self._on_close = on_event, on_close
        self._conn = True

    def close(self):
        self._conn = False

    def drop(self):
        """The TV closed the socket."""
        if self._conn:
            self._conn = False
            self._on_close()

    def emit(self, msg):
        self._on_event(msg)

    def _need(self):
        import samsung_remote
        if not self._conn:
            raise samsung_remote.NotConnected("Not connected to the TV")

    def key(self, key, cmd="Click"):
        self._need()
        self.sent.append(("key", key, cmd))

    def text(self, s):
        self._need()
        self.sent.append(("text", s))

    def text_end(self):
        self._need()
        self.sent.append(("text_end",))

    # ---- REST / UPnP ----
    def launch(self, app_id):
        if self.power is None:
            raise OSError("no answer")
        self.sent.append(("launch", app_id))

    def app_info(self, app_id):
        if self.power is None:
            raise OSError("no answer")
        a = self.apps.get(app_id)
        if a is None:
            return None
        return {"id": app_id, "name": a["name"], "running": a.get("visible", False), "visible": a.get("visible", False)}

    def get_volume(self):
        if self.volume is None:
            raise OSError("no UPnP")
        return self.volume

    def set_volume(self, level):
        if self.volume is None:
            raise OSError("no UPnP")
        self.volume = level

    def get_mute(self):
        if self.volume is None:
            raise OSError("no UPnP")
        return self.muted
