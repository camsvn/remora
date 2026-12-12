import json, os, tempfile, unittest

import samsung_remote as sr
from tests.fake_tv import Clock, FakeTV

_tmp = None


def setUpModule():
    global _tmp
    _tmp = tempfile.mkdtemp()
    sr.CONFIG_PATH = os.path.join(_tmp, "cfg.json")


MAC = "aa:bb:cc:dd:ee:ff"


class HubCase(unittest.TestCase):
    def make(self, **kw):
        hub_kw = {k: kw.pop(k) for k in ("long_press", "type_mode") if k in kw}
        self.tv = FakeTV(**kw)
        self.clock = Clock()
        self.jobs = []
        self.hub = sr.Hub(self.tv, now=self.clock, spawn=self.jobs.append, **hub_kw)
        self.hub.touch()
        return self.hub

    def run_jobs(self):
        n = len(self.jobs)
        while self.jobs:
            self.jobs.pop(0)()
        return n

    def up(self, **kw):
        """A hub whose TV is on and connected."""
        hub = self.make(**kw)
        hub.tick()
        self.run_jobs()
        self.assertTrue(self.tv.connected)
        return hub


class States(HubCase):
    def test_on_and_connected_reports_on(self):
        hub = self.up()
        self.assertEqual(hub.state(), "on")
        self.assertEqual(hub.status("")["state"], "on")

    def test_standby_probe_reports_off(self):
        hub = self.make(power="standby", mac=MAC)
        hub.tick()
        self.assertEqual(hub.state(), "off")
        self.assertEqual(self.jobs, [])

    def test_silent_with_mac_reports_off(self):
        hub = self.make(power=None, mac=MAC)
        hub.tick()
        self.assertEqual(hub.state(), "off")

    def test_silent_without_mac_reports_unreachable(self):
        hub = self.make(power=None)
        hub.tick()
        self.assertEqual(hub.state(), "unreachable")

    def test_pairing_without_token(self):
        hub = self.make(token=None)
        hub.tick()
        self.assertEqual(len(self.jobs), 1)
        self.assertEqual(hub.state(), "pairing")
        self.assertEqual(hub.status("")["pair_left"], 30)
        self.clock.advance(10)
        self.assertEqual(hub.status("")["pair_left"], 20)
        self.run_jobs()
        self.assertEqual(hub.state(), "on")
        self.assertIsNone(hub.status("")["pair_left"])

    def test_connect_with_token_is_not_pairing_at_first(self):
        hub = self.make()
        hub.tick()
        self.assertEqual(hub.state(), "on")
        self.clock.advance(3)
        self.assertEqual(hub.state(), "pairing")

    def test_pair_timeout_is_sticky_until_reconnect(self):
        hub = self.make(token=None)
        self.tv.connect_result = sr.PairingTimedOut("Nobody pressed Allow")
        hub.tick()
        self.run_jobs()
        self.assertEqual(hub.state(), "pair-timeout")
        for _ in range(3):
            self.clock.advance(15)
            hub.touch()
            hub.tick()
        self.assertEqual(self.jobs, [])
        self.tv.connect_result = None
        hub.reconnect()
        hub.tick()
        self.assertEqual(self.run_jobs(), 1)
        self.assertEqual(hub.state(), "on")

    def test_denied_is_sticky_and_not_retried(self):
        hub = self.make()
        self.tv.connect_result = sr.PairingDenied("denied")
        hub.tick()
        self.run_jobs()
        self.assertEqual(hub.state(), "denied")
        for _ in range(5):
            self.clock.advance(12)
            hub.touch()
            hub.tick()
        self.assertEqual(self.jobs, [])
        self.assertEqual(self.tv.connects, 1)

    def test_socket_fails_reports_unreachable_then_backs_off(self):
        hub = self.make()
        self.tv.connect_result = OSError("refused")
        hub.tick()
        self.run_jobs()
        self.assertEqual(hub.state(), "unreachable")
        self.clock.advance(0.5)
        hub.tick()
        self.assertEqual(self.jobs, [])
        self.clock.advance(0.6)
        hub.tick()
        self.assertEqual(len(self.jobs), 1)
        self.run_jobs()
        # second failure waits 2 s
        self.clock.advance(1.5)
        hub.tick()
        self.assertEqual(self.jobs, [])
        self.clock.advance(0.6)
        hub.tick()
        self.assertEqual(len(self.jobs), 1)

    def test_socket_drop_clears_connected(self):
        hub = self.up()
        self.tv.drop()
        self.assertFalse(self.tv.connected)
        hub.tick()                       # still on: reconnect waits 1 s
        self.assertEqual(self.jobs, [])
        self.clock.advance(1.1)
        hub.tick()
        self.assertEqual(self.run_jobs(), 1)
        self.assertTrue(self.tv.connected)
        # turned off with the TV's own remote: socket drops, TV reports standby
        self.tv.drop()
        self.tv.power = "standby"
        hub.tick()
        self.assertEqual(hub.state(), "off")

    def test_idle_hub_does_not_probe(self):
        hub = self.make()
        self.clock.advance(16)
        hub.tick()
        self.assertEqual(self.tv.probes, 0)
        hub.touch()
        hub.tick()
        self.assertEqual(self.tv.probes, 1)


class Power(HubCase):
    def test_power_off_then_ignored_for_4s(self):
        hub = self.up(mac=MAC)
        self.assertEqual(hub.power(), "off")
        self.assertIn(("key", "KEY_POWER", "Click"), self.tv.sent)
        self.assertEqual(hub.state(), "off")
        self.clock.advance(3)
        self.assertEqual(hub.power(), "ignored")
        self.assertEqual(self.tv.sent.count(("key", "KEY_POWER", "Click")), 1)
        self.assertEqual(hub.state(), "off")

    def test_power_wakes_when_off(self):
        hub = self.make(power="standby", mac=MAC)
        hub.tick()
        self.assertEqual(hub.power(), "waking")
        self.assertIn(("wake",), self.tv.sent)
        self.assertEqual(hub.state(), "waking")

    def test_power_ignored_while_waking(self):
        hub = self.make(power=None, mac=MAC)
        hub.tick()
        hub.power()
        self.clock.advance(5)
        self.assertEqual(hub.power(), "ignored")
        self.assertEqual(self.tv.sent.count(("wake",)), 1)

    def test_wake_success_returns_to_on(self):
        hub = self.make(power=None, mac=MAC)
        hub.tick()
        hub.power()
        self.tv.power = "on"
        self.clock.advance(4)
        hub.tick()
        self.run_jobs()
        self.assertEqual(hub.state(), "on")

    def test_wake_failure_after_20s_reports_unreachable(self):
        hub = self.make(power=None, mac=MAC)
        hub.tick()
        hub.power()
        self.clock.advance(21)
        hub.tick()
        self.assertEqual(hub.state(), "unreachable")
        hub.reconnect()
        self.assertEqual(hub.state(), "off")

    def test_power_without_mac_raises(self):
        hub = self.make(power=None)
        hub.tick()
        with self.assertRaises(RuntimeError):
            hub.power()
        self.assertEqual(hub.state(), "unreachable")


YT, NF = "111299001912", "3201907018807"
SPOTIFY = "3201606009684"
TV_APPS = {NF: {"name": "Netflix", "visible": False}, YT: {"name": "YouTube", "visible": False},
           SPOTIFY: {"name": "Spotify - Music and Podcasts with a very long name", "visible": False}}


class Keys(HubCase):
    def test_press_release_sent_with_commands(self):
        hub = self.up()
        hub.key("KEY_RIGHT", "press", "a")
        hub.key("KEY_RIGHT", "release", "a")
        hub.key("KEY_HOME", "click", "a")
        self.assertEqual(self.tv.sent, [("key", "KEY_RIGHT", "Press"), ("key", "KEY_RIGHT", "Release"),
                                        ("key", "KEY_HOME", "Click")])

    def test_held_key_released_after_8s(self):
        hub = self.up()
        hub.key("KEY_RIGHT", "press", "a")
        self.clock.advance(7)
        hub.tick()
        self.assertNotIn(("key", "KEY_RIGHT", "Release"), self.tv.sent)
        self.clock.advance(1.1)
        hub.tick()
        self.assertEqual(self.tv.sent.count(("key", "KEY_RIGHT", "Release")), 1)
        self.clock.advance(5)
        hub.tick()
        self.assertEqual(self.tv.sent.count(("key", "KEY_RIGHT", "Release")), 1)

    def test_held_key_released_even_when_idle(self):
        hub = self.up()
        hub.key("KEY_RIGHT", "press", "a")
        self.clock.advance(20)               # no phone polling any more
        hub.tick()
        self.assertIn(("key", "KEY_RIGHT", "Release"), self.tv.sent)

    def test_held_keys_released_after_reconnect(self):
        hub = self.up()
        hub.key("KEY_VOLUP", "press", "a")
        self.tv.drop()
        self.clock.advance(1.1)
        hub.tick()
        self.run_jobs()
        self.assertEqual(self.tv.sent.count(("key", "KEY_VOLUP", "Release")), 1)
        self.clock.advance(9)
        hub.tick()
        self.assertEqual(self.tv.sent.count(("key", "KEY_VOLUP", "Release")), 1)

    def test_key_when_not_connected_raises(self):
        hub = self.make(power="standby", mac=MAC)
        hub.tick()
        with self.assertRaises(sr.NotConnected):
            hub.key("KEY_HOME", "click", "a")

    def test_ime_for_me_only_for_last_key_client(self):
        hub = self.up()
        hub.key("KEY_ENTER", "click", "a")
        self.tv.emit({"event": "ms.remote.imeStart"})
        self.assertTrue(hub.status("a")["ime"])
        self.assertTrue(hub.status("a")["ime_for_me"])
        self.assertFalse(hub.status("b")["ime_for_me"])
        self.assertFalse(hub.status("")["ime_for_me"])
        self.clock.advance(31)
        self.assertFalse(hub.status("a")["ime_for_me"])
        self.tv.emit({"event": "ms.remote.imeEnd"})
        self.assertFalse(hub.status("a")["ime"])

    def test_ime_cleared_on_drop(self):
        hub = self.up()
        self.tv.emit({"event": "ms.remote.imeStart"})
        self.tv.drop()
        self.assertFalse(hub.status("")["ime"])


class Typing(HubCase):
    def test_text_replace_mode_sends_whole_value(self):
        hub = self.up()
        hub.text("ab", "a")
        hub.text("abc", "a")
        self.assertEqual(self.tv.sent, [("text", "ab"), ("text", "abc")])

    def test_text_diff_mode_sends_changes(self):
        hub = self.up(type_mode="diff")
        hub.text("abc", "a")
        hub.text("abd", "a")
        self.assertEqual(self.tv.sent, [("text", "abc"), ("key", "KEY_BACKSPACE", "Click"), ("text", "d")])

    def test_text_end_resets_diff_baseline(self):
        hub = self.up(type_mode="diff")
        hub.text("abc", "a")
        hub.text_end()
        hub.text("x", "a")
        self.assertEqual(self.tv.sent, [("text", "abc"), ("text_end",), ("text", "x")])

    def test_text_counts_for_ime_for_me(self):
        hub = self.up()
        hub.text("a", "phone2")
        self.tv.emit({"event": "ms.remote.imeStart"})
        self.assertTrue(hub.status("phone2")["ime_for_me"])


class Apps(HubCase):
    def read_cfg(self):
        try:
            with open(sr.CONFIG_PATH) as f:
                return json.load(f)
        except FileNotFoundError:
            return {}

    def setUp(self):
        if os.path.exists(sr.CONFIG_PATH):
            os.remove(sr.CONFIG_PATH)

    def test_apps_lists_builtins_first(self):
        hub = self.make()
        apps = hub.apps()
        self.assertEqual([a["name"] for a in apps], [a["name"] for a in sr.APPS])
        self.assertFalse(any(a["added"] for a in apps))

    def test_add_app_saves_with_tv_name(self):
        hub = self.up(apps=dict(TV_APPS))
        app = hub.add_app(SPOTIFY)
        self.assertEqual(app, {"name": TV_APPS[SPOTIFY]["name"][:40], "appId": SPOTIFY, "added": True})
        self.assertEqual(hub.apps()[-1], app)
        self.assertEqual(self.read_cfg()["apps"], [{"name": TV_APPS[SPOTIFY]["name"][:40], "appId": SPOTIFY}])
        self.assertEqual(hub.add_app(SPOTIFY)["appId"], SPOTIFY)     # again: no duplicate
        self.assertEqual(len(self.read_cfg()["apps"]), 1)
        self.assertEqual(hub.add_app(YT)["added"], False)            # built-in: returned as is

    def test_add_unknown_app_rejected(self):
        hub = self.up(apps=dict(TV_APPS))
        with self.assertRaisesRegex(ValueError, "The TV doesn't have that app"):
            hub.add_app("999999")
        self.assertNotIn("apps", self.read_cfg())

    def test_add_app_rejects_bad_id(self):
        hub = self.up(apps=dict(TV_APPS))
        for bad in ["a b", "../x", "", None]:
            with self.assertRaisesRegex(ValueError, "That doesn't look like an app ID"):
                hub.add_app(bad)

    def test_remove_builtin_refused_and_added_removed(self):
        hub = self.up(apps=dict(TV_APPS))
        hub.add_app(SPOTIFY)
        with self.assertRaisesRegex(ValueError, "Built-in apps can't be removed"):
            hub.remove_app(YT)
        hub.remove_app(SPOTIFY)
        self.assertNotIn(SPOTIFY, [a["appId"] for a in hub.apps()])
        self.assertEqual(self.read_cfg()["apps"], [])

    def test_launch_known_and_unknown(self):
        hub = self.up(apps=dict(TV_APPS))
        hub.add_app(SPOTIFY)
        hub.launch(YT)
        hub.launch(SPOTIFY)
        self.assertEqual([x for x in self.tv.sent if x[0] == "launch"], [("launch", YT), ("launch", SPOTIFY)])
        for bad in ["999", None, "../x"]:
            with self.assertRaises(ValueError):
                hub.launch(bad)

    def test_scan_finds_visible_app_and_clears(self):
        hub = self.up(apps={k: dict(v) for k, v in TV_APPS.items()})
        self.tv.apps[YT]["visible"] = True
        hub.scan_open_app()
        self.assertEqual(hub.status("")["open"], YT)
        self.tv.apps[YT]["visible"] = False
        hub.scan_open_app()
        self.assertIsNone(hub.status("")["open"])

    def test_scan_skipped_when_tv_not_on(self):
        hub = self.make(power="standby", mac=MAC, apps={YT: {"name": "YouTube", "visible": True}})
        hub.tick()
        hub.scan_open_app()
        self.assertIsNone(hub.status("")["open"])

    def test_scan_keeps_open_on_tv_error(self):
        hub = self.up(apps={k: dict(v) for k, v in TV_APPS.items()})
        self.tv.apps[NF]["visible"] = True
        hub.scan_open_app()
        self.tv.power = None             # app checks now fail, last probe still "on"
        hub.scan_open_app()
        self.assertEqual(hub.status("")["open"], NF)


class Volume(HubCase):
    def test_volume_detected_and_set(self):
        hub = self.up(volume=18)
        self.assertEqual(hub.status("")["volume"], 18)
        self.assertIs(hub.status("")["muted"], False)
        hub.set_volume(130)
        self.assertEqual(self.tv.volume, 100)
        self.assertEqual(hub.status("")["volume"], 100)
        self.tv.volume, self.tv.muted = 7, True       # changed with the TV's own remote
        hub.tick()
        self.assertEqual(hub.status("")["volume"], 7)
        self.assertIs(hub.status("")["muted"], True)

    def test_volume_unsupported(self):
        hub = self.up(volume=None)
        self.assertIsNone(hub.status("")["volume"])
        self.assertIsNone(hub.status("")["muted"])
        with self.assertRaises(ValueError):
            hub.set_volume(10)


class ReviewFixes(HubCase):
    def test_one_missed_probe_while_connected_stays_on(self):
        hub = self.up(mac=MAC)
        self.tv.power = None             # one slow answer from :8001
        hub.tick()
        self.assertEqual(hub.state(), "on")

    def test_two_missed_probes_without_socket_report_off(self):
        hub = self.up(mac=MAC)
        self.tv.drop()
        self.tv.power = None
        hub.tick()
        self.assertEqual(hub.state(), "on")      # one miss is not enough
        hub.tick()
        self.assertEqual(hub.state(), "off")

    def test_power_with_missed_probe_while_connected_turns_off(self):
        hub = self.up(mac=MAC)
        self.tv.power = None
        self.assertEqual(hub.power(), "off")
        self.assertIn(("key", "KEY_POWER", "Click"), self.tv.sent)
        self.assertNotIn(("wake",), self.tv.sent)

    def test_power_tap_during_another_power_call_is_ignored(self):
        hub = self.up(mac=MAC)
        inner = []
        real = self.tv.fetch_info

        def slow_probe(timeout=1.5):
            if not inner:
                inner.append(hub.power())   # a second tap arrives while the first is probing
            return real()
        self.tv.fetch_info = slow_probe
        self.assertEqual(hub.power(), "off")
        self.assertEqual(inner, ["ignored"])
        self.assertEqual(self.tv.sent.count(("key", "KEY_POWER", "Click")), 1)

    def test_pairing_errors_are_dedicated_types(self):
        hub = self.make(token=None)
        self.tv.connect_result = sr.PairingTimedOut("Nobody pressed Allow")
        hub.tick()
        self.run_jobs()
        self.assertEqual(hub.state(), "pair-timeout")
        hub.reconnect()
        self.tv.connect_result = sr.PairingDenied("denied")
        hub.tick()
        self.run_jobs()
        self.assertEqual(hub.state(), "denied")

    def test_network_timeout_is_not_pair_timeout(self):
        for exc in (TimeoutError("tcp connect timed out"), PermissionError("WSAEACCES")):
            hub = self.make()
            self.tv.connect_result = exc
            hub.tick()
            self.run_jobs()
            self.assertEqual(hub.state(), "unreachable", exc)
            self.clock.advance(1.1)
            hub.tick()
            self.assertEqual(len(self.jobs), 1, exc)    # retried, not sticky

    def test_volume_detection_retried_while_unsupported(self):
        hub = self.up(volume=None)
        self.assertIsNone(hub.status("")["volume"])
        self.tv.volume = 18              # the TV's volume service came up late
        self.clock.advance(31)
        hub.touch()
        hub.tick()
        self.assertEqual(hub.status("")["volume"], 18)

    def test_volume_not_read_when_tv_not_on(self):
        hub = self.up(volume=18, mac=MAC)
        self.tv.power = "standby"
        reads = []
        self.tv.get_volume = lambda: reads.append(1) or 18
        hub.tick()
        self.assertEqual(reads, [])


class VolumeFollowsTV(HubCase):
    def test_volume_key_reads_the_tv_level_right_after(self):
        hub = self.up(volume=18)
        self.tv.volume = 21              # what the TV reached after the key
        hub.key("KEY_VOLUP", "click", "a")
        self.run_jobs()
        self.assertEqual(hub.status("a")["volume"], 21)

    def test_other_keys_do_not_read_volume(self):
        hub = self.up(volume=18)
        hub.key("KEY_HOME", "click", "a")
        self.assertEqual(self.jobs, [])


if __name__ == "__main__":
    unittest.main()
