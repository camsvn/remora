"""Serve the real remote page and API over a fake TV, for checking the page in a browser.

    cd web
    uv run --with "websocket-client>=1.6" --with "segno>=1.6" python tests/serve_fake.py --port 8097

Drive the fake TV with POST /__fake, body any of:
    {"power": "on" | "standby" | null, "visible": "<appId>" | null, "ime": true | false,
     "volume": 0-100 | null, "mac": true | false,
     "connect_result": "ok" | "timeout" | "denied" | "fail", "drop": true}
GET /__fake returns what the page has sent to the TV so far.
Uses a temporary config file, never web/samsung_remote.json.
"""
import argparse, json, os, sys, tempfile
from http.server import ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import samsung_remote as sr  # noqa: E402
from tests.fake_tv import FakeTV  # noqa: E402

MAC = "aa:bb:cc:dd:ee:ff"
RESULTS = {"ok": None, "timeout": sr.PairingTimedOut("Nobody pressed Allow on the TV"),
           "denied": sr.PairingDenied("TV denied access"), "fail": ConnectionError("connection refused")}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8097)
    args = ap.parse_args()
    sr.CONFIG_PATH = os.path.join(tempfile.mkdtemp(), "samsung_remote.json")
    apps = {a["appId"]: {"name": a["name"], "visible": False} for a in sr.APPS if a["appId"]}
    apps["3201907018807"]["visible"] = True
    apps["3201606009684"] = {"name": "Spotify", "visible": False}
    tv = FakeTV(power="on", mac=MAC, volume=18, apps=apps)
    hub = sr.Hub(tv)
    hub.start()
    Base = sr.make_handler(hub)

    class H(Base):
        def do_GET(self):
            if self.path == "/__fake":
                return self._json({"sent": tv.sent, "volume": tv.volume})
            return super().do_GET()

        def do_POST(self):
            if self.path != "/__fake":
                return super().do_POST()
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
            if "power" in body:
                tv.power = body["power"]
            if "visible" in body:
                for k, a in tv.apps.items():
                    a["visible"] = k == body["visible"]
            if "volume" in body:
                tv.volume = body["volume"]
                if body["volume"] is None:
                    hub.volume_supported = False
            if "mac" in body:
                if body["mac"]:
                    tv.cfg["mac"] = MAC
                else:
                    tv.cfg.pop("mac", None)
            if "connect_result" in body:
                tv.connect_result = RESULTS[body["connect_result"]]
            if body.get("drop"):
                tv.drop()
            if "ime" in body and tv.connected:
                tv.emit({"event": "ms.remote.imeStart" if body["ime"] else "ms.remote.imeEnd"})
            if body.get("clear"):
                tv.sent.clear()
            return self._json({"ok": True})

    srv = ThreadingHTTPServer(("127.0.0.1", args.port), H)
    print(f"Fake-TV remote on http://127.0.0.1:{args.port}", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
