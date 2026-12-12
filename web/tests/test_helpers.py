import json, os, socket, tempfile, threading, unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import samsung_remote as sr
from tests.fake_tv import FakeTV

_tmp = None


def setUpModule():
    global _tmp
    _tmp = tempfile.mkdtemp()
    sr.CONFIG_PATH = os.path.join(_tmp, "cfg.json")


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Stub:
    """Tiny local HTTP server standing in for the TV's REST API or UPnP control URL."""

    def __init__(self):
        stub = self
        self.last_body = ""

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def _send(self, code, body, ctype="application/json"):
                data = body.encode()
                self.send_response(code)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_GET(self):
                if self.path == "/api/v2/applications/111":
                    return self._send(200, json.dumps({"id": "111", "name": "YouTube", "running": True, "visible": True}))
                self._send(404, json.dumps({"code": 404}))

            def do_POST(self):
                n = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(n).decode()
                stub.last_body = body
                action = (self.headers.get("SOAPACTION") or "").strip('"').split("#")[-1]
                if self.path != "/upnp/control/RenderingControl1":
                    return self._send(404, "")
                inner = {"GetVolume": "<CurrentVolume>18</CurrentVolume>",
                         "GetMute": "<CurrentMute>0</CurrentMute>",
                         "SetVolume": ""}.get(action)
                if inner is None:
                    return self._send(500, "")
                env = ('<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
                       f'<u:{action}Response xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">{inner}'
                       f'</u:{action}Response></s:Body></s:Envelope>')
                self._send(200, env, "text/xml")

        self.srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.port = self.srv.server_address[1]
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def stop(self):
        self.srv.shutdown()
        self.srv.server_close()


class Helpers(unittest.TestCase):
    def test_valid_app_id(self):
        for ok in ["3201907018807", "org.tizen.browser", "a_b.C1"]:
            self.assertTrue(sr.valid_app_id(ok), ok)
        for bad in ["", "a/b", "../x", "a b", "x" * 65, None, 5, "a\n"]:
            self.assertFalse(sr.valid_app_id(bad), bad)

    def test_valid_key(self):
        self.assertTrue(sr.valid_key("KEY_VOLUP"))
        self.assertFalse(sr.valid_key("KEY_vol"))
        self.assertFalse(sr.valid_key("POWER"))
        self.assertFalse(sr.valid_key(None))

    def test_valid_client(self):
        self.assertTrue(sr.valid_client("abc123XYZ"))
        for bad in ["", "bad id!", "x" * 33, None]:
            self.assertFalse(sr.valid_client(bad), bad)

    def test_settings_defaults(self):
        self.assertIs(sr.LONG_PRESS, True)
        self.assertEqual(sr.TYPE_MODE, "replace")

    def test_text_change(self):
        self.assertEqual(sr.text_change("ab", "abc"), (0, "c"))
        self.assertEqual(sr.text_change("abc", "abd"), (1, "d"))
        self.assertEqual(sr.text_change("hello", ""), (5, ""))
        self.assertEqual(sr.text_change("", "മല"), (0, "മല"))

    def test_parse_event(self):
        self.assertEqual(sr.parse_event({"event": "ms.remote.imeStart"}), ("ime", True))
        self.assertEqual(sr.parse_event({"event": "ms.remote.imeUpdate"}), ("ime", True))
        self.assertEqual(sr.parse_event({"event": "ms.remote.imeEnd"}), ("ime", False))
        self.assertIsNone(sr.parse_event({"event": "ms.channel.clientConnect"}))
        self.assertIsNone(sr.parse_event({}))

    def test_key_without_connection_raises(self):
        tv = sr.TV("127.0.0.1", {})
        self.assertFalse(tv.connected)
        with self.assertRaises(sr.NotConnected):
            tv.key("KEY_HOME")
        with self.assertRaises(sr.NotConnected):
            tv.text("a")

    def test_app_info(self):
        stub = Stub()
        try:
            tv = sr.TV("127.0.0.1", {}, rest_port=stub.port)
            self.assertEqual(tv.app_info("111")["name"], "YouTube")
            self.assertIsNone(tv.app_info("999"))
        finally:
            stub.stop()

    def test_upnp_volume(self):
        stub = Stub()
        try:
            tv = sr.TV("127.0.0.1", {}, upnp_port=stub.port)
            self.assertEqual(tv.get_volume(), 18)
            self.assertFalse(tv.get_mute())
            tv.set_volume(25)
            self.assertIn("<DesiredVolume>25</DesiredVolume>", stub.last_body)
        finally:
            stub.stop()

    def test_upnp_unsupported(self):
        with self.assertRaises(OSError):
            sr.TV("127.0.0.1", {}, upnp_port=free_port()).get_volume()

    def test_fake_matches_tv_interface(self):
        public = {n for n in dir(sr.TV) if not n.startswith("_") and not n.isupper()}
        missing = {n for n in public if not hasattr(FakeTV, n)}
        self.assertEqual(missing, set())


class FakeWS:
    """Stands in for a websocket-client socket: recv() plays a script of messages or exceptions."""

    def __init__(self, script):
        self.script = list(script)
        self.closed = False
        self.timeouts = []

    def recv(self):
        item = self.script.pop(0) if self.script else ""
        if isinstance(item, BaseException):
            raise item
        return json.dumps(item) if isinstance(item, dict) else item

    def settimeout(self, t):
        self.timeouts.append(t)

    def send(self, data):
        pass

    def close(self):
        self.closed = True


class Connect(unittest.TestCase):
    def setUp(self):
        self.real = sr.websocket.create_connection

    def tearDown(self):
        sr.websocket.create_connection = self.real

    def connect_with(self, ws_or_exc):
        def fake_create(url, timeout=None, sslopt=None):
            if isinstance(ws_or_exc, BaseException):
                raise ws_or_exc
            return ws_or_exc
        sr.websocket.create_connection = fake_create
        tv = sr.TV("127.0.0.1", {})
        events, closes = [], []
        tv.connect(events.append, lambda: closes.append(1))
        return tv, events, closes

    def test_allow_wait_timeout_is_pairing_timeout(self):
        with self.assertRaises(sr.PairingTimedOut):
            self.connect_with(FakeWS([sr.websocket.WebSocketTimeoutException("timed out")]))

    def test_tv_timeout_message_is_pairing_timeout(self):
        with self.assertRaises(sr.PairingTimedOut):
            self.connect_with(FakeWS([{"event": "ms.channel.timeOut"}]))

    def test_unauthorized_is_pairing_denied(self):
        with self.assertRaises(sr.PairingDenied):
            self.connect_with(FakeWS([{"event": "ms.channel.unauthorized"}]))

    def test_tcp_errors_are_connection_errors(self):
        for exc in (socket.timeout("timed out"), PermissionError(13, "denied"), OSError("refused")):
            with self.assertRaises(ConnectionError) as cm:
                self.connect_with(exc)
            self.assertNotIsInstance(cm.exception, (sr.PairingTimedOut, sr.PairingDenied))

    def test_reader_treats_timeouts_as_idle(self):
        ws = FakeWS([{"event": "ms.channel.connect", "data": {}},
                     sr.websocket.WebSocketTimeoutException("idle"), {"event": "ms.remote.imeStart"},
                     sr.websocket.WebSocketTimeoutException("idle"), ConnectionResetError("gone")])
        tv, events, closes = self.connect_with(ws)
        for _ in range(50):
            if closes:
                break
            threading.Event().wait(0.02)
        self.assertEqual(events, [{"event": "ms.remote.imeStart"}])
        self.assertEqual(closes, [1])
        self.assertFalse(tv.connected)
        self.assertNotIn(None, ws.timeouts)     # sends never block forever


if __name__ == "__main__":
    unittest.main()
