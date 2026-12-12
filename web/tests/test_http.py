import http.client, json, os, tempfile, threading, unittest
from http.server import ThreadingHTTPServer

import samsung_remote as sr
from tests.fake_tv import Clock, FakeTV

SPOTIFY = "3201606009684"


def setUpModule():
    sr.CONFIG_PATH = os.path.join(tempfile.mkdtemp(), "cfg.json")


class Api(unittest.TestCase):
    def setUp(self):
        if os.path.exists(sr.CONFIG_PATH):
            os.remove(sr.CONFIG_PATH)
        self.tv = FakeTV(mac="aa:bb:cc:dd:ee:ff", volume=18,
                         apps={SPOTIFY: {"name": "Spotify", "visible": False}})
        self.clock = Clock()
        self.hub = sr.Hub(self.tv, now=self.clock, spawn=lambda fn: fn())
        self.hub.touch()
        self.hub.tick()                       # connects synchronously
        self.srv = ThreadingHTTPServer(("127.0.0.1", 0), sr.make_handler(self.hub))
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def tearDown(self):
        self.srv.shutdown()
        self.srv.server_close()

    def call(self, method, path, body=None, raw=None, client=None):
        c = http.client.HTTPConnection("127.0.0.1", self.srv.server_address[1], timeout=5)
        headers = {"Content-Type": "application/json"}
        if client is not None:
            headers["X-Client"] = client
        data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
        c.request(method, path, body=data, headers=headers)
        r = c.getresponse()
        out = r.read()
        c.close()
        try:
            return r.status, json.loads(out)
        except ValueError:
            return r.status, out

    def test_status_shape(self):
        code, j = self.call("GET", "/api/status")
        self.assertEqual(code, 200)
        self.assertTrue({"ok", "state", "tv", "name", "open", "volume", "muted", "ime", "ime_for_me",
                         "pair_left", "long_press"} <= set(j))
        self.assertEqual(j["state"], "on")
        self.assertEqual(j["volume"], 18)

    def test_page_served(self):
        code, body = self.call("GET", "/")
        self.assertEqual(code, 200)
        self.assertIn(b"<!DOCTYPE html>", body)

    def test_key_click_and_press(self):
        self.assertEqual(self.call("POST", "/api/key", {"key": "KEY_HOME"})[0], 200)
        self.assertEqual(self.call("POST", "/api/key", {"key": "KEY_UP", "action": "press"})[0], 200)
        self.assertEqual(self.tv.sent, [("key", "KEY_HOME", "Click"), ("key", "KEY_UP", "Press")])

    def test_rejects_bad_inputs(self):
        bad = [("/api/key", {"key": "KEY_x"}), ("/api/key", {"key": "KEY_UP", "action": "hold"}),
               ("/api/key", {}), ("/api/text", {"text": 5}), ("/api/text", {"text": "x" * 501}),
               ("/api/app", {"appId": "../etc"}), ("/api/app", {"appId": "999"}),
               ("/api/apps/add", {"appId": "a b"}), ("/api/apps/remove", {"appId": "111299001912"}),
               ("/api/volume", {"level": 101}), ("/api/volume", {"level": True}),
               ("/api/volume", {"level": "5"}), ("/api/volume", {"level": 5.5}), ("/api/key", [1, 2])]
        for path, body in bad:
            code, j = self.call("POST", path, body)
            self.assertEqual(code, 400, (path, body, j))
            self.assertFalse(j["ok"])
            self.assertTrue(j["error"])
        self.assertEqual(self.call("POST", "/api/key", raw=b"not json")[0], 400)
        self.assertEqual(self.call("POST", "/api/text", raw=json.dumps({"text": "y" * 4990}).encode())[0], 400)
        self.assertEqual(self.tv.sent, [])
        self.assertFalse(os.path.exists(sr.CONFIG_PATH))

    def test_text_and_end(self):
        self.call("POST", "/api/text", {"text": "abc"})
        self.call("POST", "/api/text/end")
        self.assertEqual(self.tv.sent, [("text", "abc"), ("text_end",)])

    def test_key_not_connected_is_503(self):
        self.tv.close()
        code, j = self.call("POST", "/api/key", {"key": "KEY_HOME"})
        self.assertEqual(code, 503)
        self.assertEqual(j["error"], "Not connected to the TV")

    def test_power_reports_result(self):
        self.assertEqual(self.call("POST", "/api/power")[1]["result"], "off")
        self.assertEqual(self.call("POST", "/api/power")[1]["result"], "ignored")

    def test_power_without_mac_is_502_with_message(self):
        self.tv.cfg.pop("mac")
        self.tv.power = None
        self.tv.close()                       # unreachable: no answer and no socket
        code, j = self.call("POST", "/api/power")
        self.assertEqual(code, 502)
        self.assertIn("MAC", j["error"])

    def test_apps_add_list_remove(self):
        code, j = self.call("POST", "/api/apps/add", {"appId": SPOTIFY})
        self.assertEqual((code, j["app"]["name"]), (200, "Spotify"))
        apps = self.call("GET", "/api/apps")[1]["apps"]
        self.assertEqual(apps[-1], {"name": "Spotify", "appId": SPOTIFY, "added": True})
        self.assertEqual(self.call("POST", "/api/app", {"appId": SPOTIFY})[0], 200)
        self.assertEqual(self.call("POST", "/api/apps/remove", {"appId": SPOTIFY})[0], 200)
        code, j = self.call("POST", "/api/apps/add", {"appId": "424242"})
        self.assertEqual((code, j["error"]), (400, "The TV doesn't have that app"))

    def test_volume_and_connect(self):
        self.assertEqual(self.call("POST", "/api/volume", {"level": 30})[0], 200)
        self.assertEqual(self.tv.volume, 30)
        self.assertEqual(self.call("POST", "/api/connect")[0], 200)

    def test_unknown_path_404(self):
        self.assertEqual(self.call("GET", "/nope")[0], 404)
        self.assertEqual(self.call("POST", "/api/nope", {})[0], 404)

    def test_client_header_drives_ime_for_me(self):
        self.call("POST", "/api/key", {"key": "KEY_ENTER"}, client="abc")
        self.tv.emit({"event": "ms.remote.imeStart"})
        self.assertTrue(self.call("GET", "/api/status", client="abc")[1]["ime_for_me"])
        self.assertFalse(self.call("GET", "/api/status", client="zzz")[1]["ime_for_me"])
        self.call("POST", "/api/key", {"key": "KEY_ENTER"}, client="bad id!")
        self.assertFalse(self.call("GET", "/api/status", client="bad id!")[1]["ime_for_me"])
        self.assertFalse(self.call("GET", "/api/status")[1]["ime_for_me"])


if __name__ == "__main__":
    unittest.main()
