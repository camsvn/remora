# Web Remote Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild the phone page served by `web/samsung_remote.py` to the approved one-screen design, and give the server a state brain (pairing, off, waking, unreachable, denied), live typing, press/release, volume level, keyboard pop-up and phone-added apps.

**Architecture:** The script stays one file. A new `Hub` class owns all state and rules and talks to the TV only through the `TV` object's public methods, so tests drive it with a `FakeTV` and a fake clock, no threads. The HTTP handler becomes a thin layer over `Hub`. The page (the `HTML` constant) is a port of the approved mockup, wired to the API and driven by `/api/status` polling.

**Tech Stack:** Python 3.9+ stdlib (`http.server`, `urllib`, `threading`, `unittest`), `websocket-client`, `segno`; vanilla JS/CSS with no build step; Playwright MCP for page checks.

**Spec:** `docs/superpowers/specs/2026-12-12-web-remote-redesign-design.md` (approved mockup: `docs/superpowers/specs/assets/2026-12-12-web-remote-mockup.html`)

## Global Constraints

- One file: page, manifest and icon stay string constants in `web/samsung_remote.py`. It runs with `uv run`. Its PEP 723 dependencies stay exactly `websocket-client>=1.6` and `segno>=1.6`.
- Vanilla JS, no build step, no framework, no CDN.
- Every endpoint validates strictly: keys `^KEY_[A-Z0-9_]+$`, actions `click|press|release`, app IDs `^[A-Za-z0-9._]{1,64}$`, volume an int 0–100, text a string capped at 500 characters, request bodies capped at 4096 bytes.
- App names from the TV or config go through `esc()` before `innerHTML`.
- Tests never touch the real `web/samsung_remote.json`: they point `samsung_remote.CONFIG_PATH` at a temp file. Nobody reads or prints that file's token.
- Settings near the top of the script: `LONG_PRESS = False`, `TYPE_MODE = "replace"` (alternative `"diff"`).
- Timings from the spec: pairing countdown 30 s; waking gives up after 20 s; power taps ignored for 4 s after power off; stuck key released 8 s after Press; status polling every 2 s while visible; server polls the TV only while a phone asked for status in the last 15 s; reconnect backoff 1, 2, 5, then every 10 s; `ime_for_me` window 30 s; touch slop 10 px, swipe 28 px, extra step every 56 px, hold 420 ms, client repeat 420 ms then every 140 ms; page edge margin 24 px.
- Colours: night `#141317`, surface `#1c1b20`, key `#27262c`, key-pressed `#323138`, line `#2e2d34`, ink `#f2efea`, dim `#9a96a0`, live `#4fd8a4`, power `#ff7a6b`.
- Copy is the spec's: "Press Allow on the TV", "Nobody pressed Allow" / "Ask again", "The TV is off", "Turning the TV on…", "Can't reach the TV" / "Try again", "The TV blocked this remote", "Laptop not responding" / "Retry", "The TV opened its keyboard, so this opened too", "Tap to type".
- Line endings in `web/samsung_remote.py` stay LF. Write files with `newline=''` from Python, or use the Edit tool.

## Review Focus

1. **The TV turned off with the physical remote while a phone holds the page open.** Expected: within a few seconds the page shows "The TV is off" and no error toasts pile up. Pinned by `test_standby_probe_reports_off` and `test_socket_drop_clears_connected` (Task 2).
2. **A finger lifts while the page is hidden or the socket has dropped mid-hold.** Expected: the TV never keeps repeating. Pinned by `test_held_key_released_after_8s` and `test_held_keys_released_after_reconnect` (Task 3).
3. **Two phones at once.** Expected: power taps from the second phone during a wake are ignored, and the keyboard pop-up goes only to the phone that was used. Pinned by `test_power_ignored_while_waking` (Task 2) and `test_ime_for_me_only_for_last_key_client` (Task 3).
4. **Hostile or junk input from any device on the Wi-Fi.** Expected: 400 with a message, no crash, and nothing written to config. Pinned by `test_rejects_bad_inputs` (Task 4).
5. **The laptop sleeps or the script stops while the page is open.** Expected: after two failed requests, "Laptop not responding" with "Retry", and recovery without reloading. Pinned by Task 6 Step 3, check (d).

---

## File structure

| File | Responsibility |
|---|---|
| `web/samsung_remote.py` | Everything that ships: discovery, `TV` transport, pure helpers, `Hub`, HTTP handler, `HTML` page, `main()` |
| `web/tests/__init__.py` | Makes `tests` a package so `python -m unittest discover -s tests -t .` works from `web/` |
| `web/tests/fake_tv.py` | `FakeTV` (same public interface as `TV`) and `Clock` (fake monotonic time) |
| `web/tests/test_helpers.py` | Pure helpers and `TV` REST/UPnP methods against local stub servers |
| `web/tests/test_hub.py` | `Hub` states, power, connection, keys, text, apps, volume |
| `web/tests/test_http.py` | Endpoints over a real `ThreadingHTTPServer` on an ephemeral port, backed by `Hub(FakeTV)` |
| `web/tests/serve_fake.py` | Dev server: the real page and handler over `Hub(FakeTV)`, plus `POST /__fake` to drive the fake TV, for Playwright checks |

**Test command** (from `web/`), referred to below as `$TEST`:

```bash
uv run -q --with "websocket-client>=1.6" --with "segno>=1.6" python -m unittest discover -s tests -t . -v
```

---

### Task 1: Pure helpers and TV transport

**Files:**
- Create: `web/tests/__init__.py` (empty), `web/tests/fake_tv.py`, `web/tests/test_helpers.py`
- Modify: `web/samsung_remote.py` (settings block after `APPS`; helpers after `save_config`; `TV` class)

**Interfaces:**
- Produces, in `samsung_remote`:
  - `LONG_PRESS: bool = False`, `TYPE_MODE: str = "replace"`
  - `class NotConnected(Exception)`
  - `valid_key(k: str) -> bool`, `valid_app_id(s: str) -> bool`, `valid_client(s: str) -> bool` (`^[A-Za-z0-9]{1,32}$`)
  - `text_change(prev: str, new: str) -> tuple[int, str]`: (backspaces, insert) after the common prefix
  - `parse_event(msg: dict) -> tuple[str, object] | None`: `("ime", True)` for `ms.remote.imeStart`/`imeUpdate`, `("ime", False)` for `ms.remote.imeEnd`, else `None`
  - `TV(ip, cfg, rest_port=8001, upnp_port=9197)` with:
    - `connected: bool` (property)
    - `connect(on_event, on_close, timeout=30) -> None`: blocks while the Allow prompt shows; raises `PermissionError`, `TimeoutError`, `OSError`. Starts a daemon reader thread that calls `on_event(msg_dict)` per message and `on_close()` once when the socket ends.
    - `close() -> None`
    - `key(key, cmd="Click") -> None`: raises `NotConnected` when not connected; never connects by itself
    - `text(s) -> None`: `SendInputString` only
    - `text_end() -> None`: `SendInputEnd`
    - `launch(app_id) -> None` (unchanged)
    - `app_info(app_id) -> dict | None`: GET `:rest_port/api/v2/applications/<id>`, `None` on 404, raises `OSError` otherwise
    - `get_volume() -> int`, `set_volume(level: int) -> None`, `get_mute() -> bool`: UPnP SOAP to `http://<ip>:<upnp_port>/upnp/control/RenderingControl1`, service `urn:schemas-upnp-org:service:RenderingControl:1`, `InstanceID` 0, `Channel` `Master`. They raise `OSError` or `ValueError` when the TV doesn't answer properly.
    - `fetch_info`, `wake` unchanged; `is_on` removed (Hub owns that decision)
- Produces, in `tests/fake_tv.py`:
  - `Clock` (callable, returns `t`, with `advance(s)`)
  - `FakeTV` with the same public interface as `TV`, plus knobs:
    - `power` (`"on"`, `"standby"` or `None` = no answer)
    - `mac`, `connect_result` (`None` = success, or an exception instance to raise)
    - `apps` (`{id: {"name","visible"}}`)
    - `volume` (`int`, or `None` = unsupported), `muted`
    - `sent` (list of `("key", k, cmd)` / `("text", s)` / `("text_end",)` / `("launch", id)` / `("wake",)`)
    - `drop()` (calls `on_close`), `emit(msg)` (calls `on_event`)

- [ ] **Step 1: Write the failing tests** in `web/tests/test_helpers.py`. Point `samsung_remote.CONFIG_PATH` at a temp file in `setUpModule`.

```python
def test_valid_app_id(self):
    for ok in ["3201907018807", "org.tizen.browser", "a_b.C1"]: self.assertTrue(sr.valid_app_id(ok))
    for bad in ["", "a/b", "../x", "a b", "x" * 65, None, 5]: self.assertFalse(sr.valid_app_id(bad))
def test_valid_key(self):
    self.assertTrue(sr.valid_key("KEY_VOLUP")); self.assertFalse(sr.valid_key("KEY_vol")); self.assertFalse(sr.valid_key("POWER"))
def test_text_change(self):
    self.assertEqual(sr.text_change("ab", "abc"), (0, "c"))
    self.assertEqual(sr.text_change("abc", "abd"), (1, "d"))
    self.assertEqual(sr.text_change("hello", ""), (5, ""))
    self.assertEqual(sr.text_change("", "മല"), (0, "മല"))
def test_parse_event(self):
    self.assertEqual(sr.parse_event({"event": "ms.remote.imeStart"}), ("ime", True))
    self.assertEqual(sr.parse_event({"event": "ms.remote.imeEnd"}), ("ime", False))
    self.assertIsNone(sr.parse_event({"event": "ms.channel.clientConnect"}))
def test_key_without_connection_raises(self):
    with self.assertRaises(sr.NotConnected): sr.TV("127.0.0.1", {}).key("KEY_HOME")
def test_app_info(self):        # stub server on an ephemeral port: id "111" → 200 JSON, anything else → 404
    tv = sr.TV("127.0.0.1", {}, rest_port=port)
    self.assertEqual(tv.app_info("111")["name"], "YouTube"); self.assertIsNone(tv.app_info("999"))
def test_upnp_volume(self):     # stub answers SOAP by the SOAPACTION header; records the SetVolume body
    tv = sr.TV("127.0.0.1", {}, upnp_port=port)
    self.assertEqual(tv.get_volume(), 18); self.assertFalse(tv.get_mute())
    tv.set_volume(25); self.assertIn("<DesiredVolume>25</DesiredVolume>", stub.last_body)
def test_upnp_unsupported(self):  # nothing listening on the port
    with self.assertRaises(OSError): sr.TV("127.0.0.1", {}, upnp_port=free_port).get_volume()
```

Also write `tests/fake_tv.py` to the interface above. A test `test_fake_matches_tv_interface` asserts that every public callable name of `TV` (except `fetch_info`'s private helpers) exists on `FakeTV`.

- [ ] **Step 2: Run them and watch them fail**

Run: `cd web && $TEST`
Expected: FAIL/ERROR with `AttributeError: module 'samsung_remote' has no attribute 'valid_app_id'` (and similar).

- [ ] **Step 3: Implement the helpers and the `TV` changes in `web/samsung_remote.py`**

- `connect` keeps today's handshake loop (token save, `unauthorized` → `PermissionError`, `timeOut` → `TimeoutError`). After `ms.channel.connect`, it sets the socket timeout to `None` and starts the reader thread. The reader does `json.loads(ws.recv())` in a loop and calls `on_event`. On any exception it sets `self.ws = None` and calls `on_close()` once.
- Sends go through `self.lock`. A failed send closes the socket and raises `NotConnected`.
- SOAP is one helper, `_upnp(action, args: dict) -> str`, that POSTs the envelope with header `SOAPACTION: "urn:schemas-upnp-org:service:RenderingControl:1#<action>"` (timeout 2 s) and returns the body. Parse `<CurrentVolume>` and `<CurrentMute>` with `re`.

- [ ] **Step 4: Run the tests and see them pass**

Run: `cd web && $TEST`
Expected: `OK`.

- [ ] **Step 5: Commit**

```bash
git add web/samsung_remote.py web/tests/
git commit -m "web: TV transport for press/release, live text, app info and UPnP volume"
```

---

### Task 2: Hub states, power and connection lifecycle

**Files:**
- Modify: `web/samsung_remote.py` (new `class Hub` after `TV`)
- Create: `web/tests/test_hub.py`

**Interfaces:**
- Consumes: the `TV` interface and `FakeTV`/`Clock` from Task 1.
- Produces:
  - `Hub(tv, now=time.monotonic, spawn=None, long_press=LONG_PRESS, type_mode=TYPE_MODE)`. `spawn(fn)` defaults to starting a daemon thread; tests pass `spawn=lambda fn: hub_jobs.append(fn)` and run jobs by hand.
  - `touch()`: a phone asked for status
  - `tick()`: one round of the background loop
  - `state() -> str`: one of `on`, `pairing`, `pair-timeout`, `denied`, `off`, `waking`, `unreachable`
  - `power() -> str`: `"off"`, `"waking"` or `"ignored"`. Raises `RuntimeError` when no MAC is known, and `NotConnected` when the TV is on but the socket isn't up.
  - `reconnect()`: what `/api/connect` does
  - `status(client: str) -> dict`: keys `state`, `tv`, `name`, `open`, `volume`, `muted`, `ime`, `ime_for_me`, `pair_left`, `long_press`
  - `start()`: launches the background loops (production only)

**State rules** (`state()` decides from Hub fields, first match wins):

1. `waking` → `"waking"`.
2. Inside the 4 s after power off → `"off"`.
3. link `denied` → `"denied"`; link `pair-timeout` → `"pair-timeout"`.
4. Connecting, and either no token in `tv.cfg` or the attempt started more than 2 s ago → `"pairing"`.
5. Last probe said `on`: connected → `"on"`; link `failed` → `"unreachable"`; otherwise `"on"`.
6. Last probe said `standby` → `"off"`.
7. No answer: wake failed or no MAC → `"unreachable"`, else `"off"`.

**`tick()`** does these in order:

1. If no `touch()` in the last 15 s and not waking: stop.
2. Probe `tv.fetch_info()`. `OSError` means no answer.
3. While waking: an `on` answer ends waking; 20 s without one ends waking with `wake_failed = True`.
4. If `on`:
   - clear `wake_failed`;
   - if not connected, not connecting, link not sticky (`denied`, `pair-timeout`) and the backoff time has passed, `spawn(self._connect_worker)`.

**`_connect_worker`** maps `tv.connect` outcomes:

| Outcome | Link | Backoff |
|---|---|---|
| Success | `ok` | reset |
| `PermissionError` | `denied` | none |
| `TimeoutError` | `pair-timeout` | none |
| Other exception | `failed` | next step |

The socket's `on_close` sets link `dropped` and starts the backoff. Backoff steps are 1, 2, 5, then 10 s. `reconnect()` clears the sticky links, `failed` and `wake_failed`, resets the backoff and calls `touch()`.

**`power()`:**

- Returns `"ignored"` while waking or inside the 4 s window.
- Otherwise it probes. If the TV answers `on`, it sends `KEY_POWER` with `Click`, starts the 4 s window, and returns `"off"`.
- Otherwise it calls `tv.wake()`, sets waking, and returns `"waking"`.

- [ ] **Step 1: Write the failing tests** in `web/tests/test_hub.py`. Use `FakeTV(power=..., mac=...)`, `Clock()`, and a `spawn` that collects jobs.

```python
def test_on_and_connected_reports_on(self):      # power on, run tick + job → "on"
def test_standby_probe_reports_off(self):        # power "standby" → "off"
def test_silent_with_mac_reports_off(self):      # power None, mac set → "off"
def test_silent_without_mac_reports_unreachable(self):
def test_pairing_without_token(self):            # cfg has no token; tick spawns a job; before running it → "pairing", status()["pair_left"] == 30; after clock.advance(10) → 20
def test_connect_with_token_is_not_pairing_at_first(self):  # token in cfg, job not yet run → "on"; clock.advance(3) → "pairing"
def test_pair_timeout_is_sticky_until_reconnect(self):      # connect_result=TimeoutError() → "pair-timeout"; further ticks spawn nothing; reconnect() then tick → a job is spawned
def test_denied_is_sticky_and_not_retried(self):            # PermissionError → "denied"; 5 ticks across 60 s spawn nothing
def test_socket_fails_reports_unreachable_then_backs_off(self):  # OSError → "unreachable"; tick at +0.5 s spawns nothing, at +1.1 s spawns one
def test_socket_drop_clears_connected(self):     # connected, then fake.drop() → not "on" until reconnected; next ticks reconnect after 1 s
def test_power_off_then_ignored_for_4s(self):    # on → power() == "off", sent has KEY_POWER; power() again at +3 s == "ignored"; state "off" during the window
def test_power_wakes_when_off(self):             # standby + mac → power() == "waking", ("wake",) sent, state "waking"
def test_power_ignored_while_waking(self):       # second power() during waking == "ignored", only one wake sent
def test_wake_success_returns_to_on(self):       # waking; fake.power = "on"; tick → not waking
def test_wake_failure_after_20s_reports_unreachable(self):  # waking, TV silent; clock.advance(21); tick → "unreachable"
def test_power_without_mac_raises(self):         # silent, no mac → RuntimeError
def test_idle_hub_does_not_probe(self):          # no touch for 16 s → tick makes no fetch_info call (FakeTV counts probes)
```

- [ ] **Step 2: Run them and watch them fail**

Run: `cd web && $TEST`
Expected: ERROR `AttributeError: module 'samsung_remote' has no attribute 'Hub'`.

- [ ] **Step 3: Implement `Hub` (state, `touch`, `tick`, `_connect_worker`, `power`, `reconnect`, `status`) to the rules above.**

Keep one `threading.Lock` around field updates. `status()` fills `open`, `volume`, `muted` and `ime` from fields that Task 3 populates; until then they stay `None`/`False`.

- [ ] **Step 4: Run the tests and see them pass**

Run: `cd web && $TEST`
Expected: `OK`, Task 1 tests included.

- [ ] **Step 5: Commit**

```bash
git add web/samsung_remote.py web/tests/test_hub.py
git commit -m "web: Hub decides remote state, power rules and the TV connection"
```

---

### Task 3: Hub keys, text, keyboard, apps, open app, volume

**Files:**
- Modify: `web/samsung_remote.py` (`Hub`)
- Modify: `web/tests/test_hub.py`

**Interfaces:**
- Consumes: Task 2's `Hub` and `spawn` and Task 1's `parse_event` and `text_change`.
- Produces (all on `Hub`):
  - `key(key, action, client)`: `action` is `click|press|release`, mapped to `Click|Press|Release`. Raises `NotConnected`.
  - `text(value, client)` and `text_end()`
  - `apps() -> list[dict]`: each `{"name", "appId", "added": bool}`. Built-in `APPS` come first, then `tv.cfg["apps"]`.
  - `add_app(app_id) -> dict`: raises `ValueError(msg)`
  - `remove_app(app_id)`: raises `ValueError`
  - `launch(app_id)`: raises `ValueError` for unknown IDs
  - `set_volume(level)`: raises `ValueError` when unsupported
  - `scan_open_app()`: one pass
  - `status()` now fills `open`, `volume`, `muted`, `ime` and `ime_for_me`

**Rules:**

- **Held keys.** `press` records the key with its time; `release` drops it. `tick()` sends `Release` for any key held for 8 s or more. When the socket drops, held keys move to a pending list. After the next successful connect, the hub sends `Release` for each pending key, then clears the list.
- **`ime_for_me`** is true when `ime` is on, this client sent the last key or text, and that was less than 30 s ago.
- **Typing.**
  - `type_mode` `"replace"`: `text(v)` sends `tv.text(v)`.
  - `type_mode` `"diff"`: `text_change` against the last text sent decides. Send `KEY_BACKSPACE` as a `Click` that many times, then `tv.text(insert)` if `insert` is not empty.
  - `text_end()` sends `tv.text_end()` and resets the last text sent to `""`.
- **Keyboard events.** `on_event` passes each message through `parse_event`, and `("ime", x)` sets `ime`. A dropped socket sets `ime` to False.
- **Volume.**
  - After a successful connect, try `tv.get_volume()`. Success sets `volume_supported = True`; `OSError`/`ValueError` sets it to False.
  - While supported, `tick()` refreshes `volume` and `muted`, ignoring errors.
  - `set_volume` clamps to 0–100, calls the TV, and stores the level.
- **Open app.**
  - `scan_open_app()` does nothing unless the last probe said `on`.
  - It checks the currently open app first, then the rest in row order, skipping `None` IDs. It stops at the first one with `visible: true` and sets `open` to its ID.
  - If none is visible, `open` becomes `None`. On `OSError` it keeps the old value.
  - `start()` runs it in its own daemon loop, sleeping 1 s between passes, while a phone has called `touch()` in the last 15 s.
- **Adding apps.**
  - `add_app`:
    1. Reject an invalid ID with "That doesn't look like an app ID".
    2. If the ID is already listed, return the existing entry.
    3. Otherwise ask `tv.app_info(id)`. On `None`, raise "The TV doesn't have that app".
    4. Save `{"name": info["name"][:40], "appId": id}` into `tv.cfg["apps"]` via `save_config` and return it with `added: True`.
  - `remove_app` refuses built-in IDs with "Built-in apps can't be removed".
  - `launch` accepts built-in and added IDs.

- [ ] **Step 1: Write the failing tests** (append to `web/tests/test_hub.py`):

```python
def test_press_release_sent_with_commands(self):     # sent has ("key","KEY_RIGHT","Press") then ("key","KEY_RIGHT","Release")
def test_held_key_released_after_8s(self):           # press, clock.advance(8.1), tick → Release sent
def test_held_keys_released_after_reconnect(self):   # press, fake.drop(), reconnect job → Release sent once on the new socket
def test_key_when_not_connected_raises(self):        # NotConnected
def test_ime_for_me_only_for_last_key_client(self):  # client "a" sends a key; fake.emit imeStart; status("a")["ime_for_me"] True, status("b") False; at +31 s, False for "a"
def test_ime_cleared_on_drop(self):
def test_text_replace_mode_sends_whole_value(self):  # text("ab"), text("abc") → ("text","ab"), ("text","abc")
def test_text_diff_mode_sends_changes(self):         # type_mode="diff": "abc" then "abd" → one KEY_BACKSPACE Click, then ("text","d")
def test_text_end_resets_diff_baseline(self):
def test_add_app_saves_with_tv_name(self):           # config file on disk gains {"name":"Spotify","appId":"3201606009684"}; apps() lists it last with added True
def test_add_unknown_app_rejected(self):             # ValueError "The TV doesn't have that app"; config unchanged
def test_add_app_rejects_bad_id(self):
def test_remove_builtin_refused_and_added_removed(self):
def test_launch_unknown_rejected(self):
def test_scan_finds_visible_app_and_clears(self):    # apps: YouTube visible → open "111299001912"; then none visible → None
def test_scan_keeps_open_on_tv_error(self):
def test_volume_detected_and_set(self):              # fake.volume = 18 → status volume 18; set_volume(130) stores 100
def test_volume_unsupported(self):                   # fake.volume None → status volume None, muted None; set_volume raises ValueError
```

- [ ] **Step 2: Run them and watch them fail**

Run: `cd web && $TEST`
Expected: the new tests FAIL/ERROR with `AttributeError` (`key`, `add_app`, …); the older ones pass.

- [ ] **Step 3: Implement the rules above in `Hub`.**

- [ ] **Step 4: Run the tests and see them pass**

Run: `cd web && $TEST`
Expected: `OK`.

- [ ] **Step 5: Commit**

```bash
git add web/samsung_remote.py web/tests/test_hub.py
git commit -m "web: Hub keys, live typing, keyboard events, open app, volume and added apps"
```

---

### Task 4: HTTP endpoints and startup wiring

**Files:**
- Modify: `web/samsung_remote.py` (`make_handler`, `main`)
- Create: `web/tests/test_http.py`, `web/tests/serve_fake.py`

**Interfaces:**
- Consumes: the whole `Hub` API from Tasks 2 and 3.
- Produces: `make_handler(hub) -> type[BaseHTTPRequestHandler]`.
  - Client ID: header `X-Client`, validated by `valid_client`; invalid or missing becomes `""`.
  - Every JSON response has `ok`; errors also carry `error`.

| Method and path | Body | Calls | Response |
|---|---|---|---|
| GET `/api/status` | – | `hub.touch()`, `hub.status(client)` | `{"ok": true, ...status}` |
| GET `/api/apps` | – | `hub.apps()` | `{"ok": true, "apps": [...]}` |
| POST `/api/key` | `{"key", "action"?="click"}` | `hub.key` | `{"ok": true}` |
| POST `/api/text` | `{"text"}` (≤500) | `hub.text` | `{"ok": true}` |
| POST `/api/text/end` | – | `hub.text_end` | `{"ok": true}` |
| POST `/api/app` | `{"appId"}` | `hub.launch` | `{"ok": true}` |
| POST `/api/apps/add` | `{"appId"}` | `hub.add_app` | `{"ok": true, "app": {...}}` |
| POST `/api/apps/remove` | `{"appId"}` | `hub.remove_app` | `{"ok": true}` |
| POST `/api/volume` | `{"level": int 0–100}` | `hub.set_volume` | `{"ok": true}` |
| POST `/api/power` | – | `hub.power` | `{"ok": true, "result": "off"\|"waking"\|"ignored"}` |
| POST `/api/connect` | – | `hub.reconnect` | `{"ok": true}` |

- Error codes:
  - invalid input or `ValueError` → 400;
  - `NotConnected` → 503 with "Not connected to the TV";
  - a body over 4096 bytes or invalid JSON → 400;
  - unknown path → 404;
  - any other exception → 502 with its message.
- `/api/text` accepts `bool` and other non-string values only as 400.
- Volume must be a real `int` (not `bool`).
- `main()`:
  - builds `TV(ip, cfg)`, then `hub = Hub(tv)` and `hub.start()`;
  - serves `make_handler(hub)`.
  - Startup printing stays as today.
  - The first-run hint changes to "When a phone opens the remote, press Allow on the TV."
- `serve_fake.py`:
  - Usage: `uv run --with ... python tests/serve_fake.py --port 8097`.
  - Serves the real handler over `Hub(FakeTV(power="on", mac="aa:bb:cc:dd:ee:ff", volume=18, apps={...four built-ins, Netflix visible...}))` with `hub.start()`.
  - Adds `POST /__fake` taking `{"power"?, "visible"?, "ime"?, "volume"?, "connect_result"?: "ok"|"timeout"|"denied"|"fail", "drop"?: true}` to drive the fake TV.
  - Uses a temp config path and adds a stub `fetch_info`.

- [ ] **Step 1: Write the failing tests** in `web/tests/test_http.py`. Start a `ThreadingHTTPServer(("127.0.0.1", 0), make_handler(hub))` in a thread per test class. The hub uses `FakeTV` and a synchronous `spawn` (`lambda fn: fn()`).

```python
def test_status_shape(self):            # keys ⊇ {"ok","state","tv","name","open","volume","muted","ime","ime_for_me","pair_left","long_press"}
def test_key_click_and_press(self):     # 200 each; fake.sent has Click then Press
def test_rejects_bad_inputs(self):      # each → 400 and fake.sent unchanged, config file untouched:
    # /api/key {"key":"KEY_x"}, {"key":"KEY_UP","action":"hold"}; /api/text {"text":5}, {"text":"x"*501};
    # /api/app {"appId":"../etc"}; /api/apps/add {"appId":"a b"}; /api/volume {"level":101}, {"level":true}, {"level":"5"};
    # raw body "not json"; a 5000-byte body
def test_key_not_connected_is_503(self):
def test_power_reports_result(self):    # on → {"result":"off"}; again → {"result":"ignored"}
def test_apps_add_and_list(self):       # add Spotify → listed with added true
def test_unknown_path_404(self):
def test_client_header_drives_ime_for_me(self):  # key with X-Client "abc", emit imeStart → status with X-Client "abc" ime_for_me true; "zzz" false; "bad id!" treated as ""
```

- [ ] **Step 2: Run them and watch them fail**

Run: `cd web && $TEST`
Expected: FAIL. `make_handler(hub)` still has the old signature and endpoints, so we expect 404s and AttributeErrors.

- [ ] **Step 3: Rewrite `make_handler` and `main` to the table above; write `tests/serve_fake.py`.**

- [ ] **Step 4: Run the tests and see them pass**

Run: `cd web && $TEST`
Expected: `OK`.

- [ ] **Step 5: Smoke-run the real script from a scratch copy** (per `CLAUDE.md`, so the real `samsung_remote.json` is untouched).

Run: copy `web/samsung_remote.py` to the scratchpad, then `PYTHONUNBUFFERED=1 uv run samsung_remote.py --tv 127.0.0.1 --port 8099`, then `curl -s localhost:8099/api/status` and `curl -s -XPOST localhost:8099/api/key -d '{"key":"KEY_HOME"}'`.
Expected: the status `state` is `"unreachable"` (no MAC in the scratch config), and the key call returns 503 "Not connected to the TV" immediately, not after 30 s. Stop the server afterwards.

- [ ] **Step 6: Commit**

```bash
git add web/samsung_remote.py web/tests/test_http.py web/tests/serve_fake.py
git commit -m "web: new API endpoints over the Hub; fake-TV dev server for page checks"
```

---

### Task 5: The page, part 1: layout and controls

**Files:**
- Modify: `web/samsung_remote.py` (replace the `HTML` constant; `MANIFEST` `theme_color`/`background_color` → `#141317`)

**Interfaces:**
- Consumes: the endpoints from Task 4.
- Produces, in the page script (later steps and Task 6 build on these):
  - `api(path, body?) -> Promise<json>`: sends `X-Client: CLIENT` (random 16 alphanumerics per tab, kept in `sessionStorage`); rejects on HTTP error with the server's `error`
  - `sendKey(key, action='click')`
  - `toast(msg)`
  - `show(panel)`: `'std' | 'more' | 'add'`
  - `openSheet('kb' | 'nums', {auto})` and `closeSheet()`
  - `vib(pattern)`
  - `H = {tick: 6, tap: 12, big: [14, 50, 14]}`
  - `esc(s)`

**What to build.** Port the phone (`#ph` and everything inside it) from the approved mockup. The mockup's CSS, markup and JS are the source; keep its class names and ids. Leave out everything mockup-only:

- the side panel and its notes;
- the state switcher;
- the pretend TV (`#tv*`);
- `say()`;
- the demo Spotify tile;
- the fake keyboard drawing (the phone's real keyboard appears instead).

The page fills the real viewport: `100dvh`, no outer frame, safe-area insets. The 24 px edge margin holds at widths 320–430 px. Below 640 px tall, apply the mockup's `.small` rules via a media query.

**Wiring:**

- **Button keys.** Each button sends a key:

  | Button | Key |
  |---|---|
  | Back | `KEY_RETURN` |
  | Home | `KEY_HOME` |
  | Play/pause | see below |
  | − | `KEY_VOLDOWN` |
  | + | `KEY_VOLUP` |
  | Volume middle | `KEY_MUTE` (Task 6 adds dragging) |
  | Source | `KEY_SOURCE` |
  | Settings | `KEY_MENU` |
  | Info | `KEY_INFO` |
  | Guide | `KEY_GUIDE` |
  | CH up | `KEY_CHUP` |
  | CH down | `KEY_CHDOWN` |
  | Rewind | `KEY_REWIND` |
  | Fast forward | `KEY_FF` |
  | Red, green, yellow, blue | `KEY_RED`, `KEY_GREEN`, `KEY_YELLOW`, `KEY_CYAN` |
  | D-pad | `KEY_UP`, `KEY_DOWN`, `KEY_LEFT`, `KEY_RIGHT`; OK = `KEY_ENTER` |
  | Keypad digits | `KEY_0`…`KEY_9` |
  | Keypad Prev | `KEY_PRECH` |
  | Keypad List | `KEY_CH_LIST` |

- **Play/pause.** It sends `KEY_PAUSE` if this page last sent `KEY_PLAY`, else `KEY_PLAY`. A hold of 600 ms or more sends the other key instead, with no toggle.
- **Press rule** (current script and mockup):
  - a press counts after 100 ms of rest, or on release without moving;
  - more than 10 px of movement or a `pointercancel` drops it;
  - first pointer only.
- **When `status.long_press` is false (default):**
  - Arrows, volume and channel repeat with `click` at 420 ms, then every 140 ms.
  - Touchpad swipe-and-hold repeats the step every 170 ms (the mockup's rate).
- **When `status.long_press` is true:**
  - `press` goes out on commit and `release` on lift.
  - The same `release` is also sent on `pointercancel`, `visibilitychange` to hidden, `pagehide` and `blur`.
- **Touchpad gestures** (as in the mockup):
  - tap = `KEY_ENTER`;
  - swipe past 28 px = one arrow;
  - every further 56 px along that direction = one more, with dots;
  - still for 420 ms after the last step = hold.
- **Apps.**
  - The row is built from `GET /api/apps`.
  - Built-in brand colours by app ID: Netflix `#e50914`, Prime `#1399d6`, Stremio `#7b5bd6`, YouTube `#ff0033`. Added apps get a neutral key-colour tile with the first letter.
  - A tile with `appId: null` is disabled ("Not set up yet").
  - A clean tap posts `/api/app` and shows "Opening <name>…" in the status line.
  - The last tile is **+**, which opens the `add` panel.
- **Type sheet.**
  - Each `input` event posts `/api/text` with the whole field value, at most one request in flight. The latest value is sent when the previous request finishes.
  - Delete removes the last character and posts.
  - Search posts `/api/text/end`, then `KEY_ENTER`, then closes.
  - Closing the sheet any other way posts `/api/text/end` if anything was typed.
  - Hint under the field: "Typing shows up in the TV's own search and sign-in boxes. YouTube and Netflix use their own keyboards, which don't accept it."
- **Numbers sheet.** It shows the entered digits for 2.5 s after the last press, as in the mockup.
- **Sheets close** by tapping the scrim, dragging the handle down more than 30 px, ⌄, or Esc. Focus then returns to the dock button that opened them.
- **Touchpad or buttons.** The mode is remembered in `localStorage['remote.mode']`, and the default is the touchpad.
- **Errors.** A failed key or app call shows a toast with the server's `error`.

- [ ] **Step 1: Replace `HTML` and `MANIFEST` colours.**

- [ ] **Step 2: Run the suite** (the handler serves `HTML` unchanged in form).

Run: `cd web && $TEST`
Expected: `OK`.

- [ ] **Step 3: Check the page in a browser.** Start `tests/serve_fake.py --port 8097` in the background, then use Playwright at 390×844. Checks (a)–(e) use simulated pointer events, as in the scroll-fix check:

- (a) Screenshot. It matches the mockup's connected phone: header, app row, pad, Back/Home/Play, volume bar, dock.
- (b) Each gesture sends the right keys, read from the fake's `sent` list via `GET /__fake`:

  | Gesture | Keys sent |
  |---|---|
  | quick tap on Home | 1 `KEY_HOME` Click |
  | 40 px drag starting on Home | 0 |
  | tap on the pad | `KEY_ENTER` |
  | 200 px swipe right | 3 or 4 `KEY_RIGHT` |
  | hold on − for 1 s | repeated `KEY_VOLDOWN` |

- (c) Typing "abc" in the Type sheet sends texts ending in `("text","abc")`. A scrim click closes the sheet, sends `text_end`, and returns focus to "Type".
- (d) Keypad 1, 0, 4 shows "104" and sends `KEY_1`, `KEY_0`, `KEY_4`.
- (e) Switching to buttons, reloading, and finding buttons still selected. The box height is the same in both modes and in the std, More and add panels.
- (f) At 360×600, nothing scrolls (`document.scrollingElement.scrollHeight <= innerHeight`) and the app labels are hidden.
- (g) No console errors.

Expected: all of (a)–(g) hold. Delete `.playwright-mcp/` afterwards.

- [ ] **Step 4: Commit**

```bash
git add web/samsung_remote.py
git commit -m "web: one-screen remote page with touchpad, sheets and app row"
```

---

### Task 6: The page, part 2: states, volume, keyboard pop-up, adding apps

**Files:**
- Modify: `web/samsung_remote.py` (`HTML`)

**Interfaces:**
- Consumes: Task 5's page functions, plus `/api/status`, `/api/power`, `/api/connect`, `/api/volume`, `/api/apps/add` and `/api/apps/remove`.
- Produces: `applyStatus(s)` (renders one status object) and `poll()`.
- Keep from the mockup: haptics, focus outlines, `aria-*` roles (radio group switch, dialog sheets, slider volume, live-region card) and `prefers-reduced-motion`.

**What to build:**

- **Polling.**
  - `poll()` GETs `/api/status` every 2 s while `document.visibilityState === 'visible'`. It stops while hidden and polls at once on becoming visible again.
  - Two consecutive failures of any request to the laptop (poll or action) set the page state to `laptop`. The next success clears it.
- **`applyStatus(s)`:**
  - sets `#ph[data-state]`;
  - renders the state card per the spec's table, with the mockup's `.stcard` look, icons and copy;
  - sets the status line: "<App> is open" or "Home screen" when on; otherwise the card's short form, such as "Off", "Turning on…" or "Not found".
  - Card actions:

    | Card | Action | Calls |
    |---|---|---|
    | pair-timeout | Ask again | `/api/connect` |
    | unreachable | Try again | `/api/connect` |
    | denied | Try again | `/api/connect` |
    | laptop | Retry | `poll()` |

  - The pairing countdown comes from `pair_left`.
- **Open app and tint.** The ring and `--app` tint follow `s.open`, neutral when null. A tap's "Opening X…" holds until the next status names an open app, or for 8 s.
- **Power.**
  - Power posts `/api/power`; the result `ignored` does nothing visible.
  - The button looks per the mockup: green pulse when `off` or `unreachable`, spinner when `waking`, disabled when `laptop`.
  - Taps are ignored while waking, pairing or laptop.
- **Volume.**
  - When `s.volume` is a number: the middle shows the number and level line.
  - Horizontal drag past 6 px sets the level (about 40 steps across the bar's width). It sends at most one `/api/volume` every 150 ms, plus the final value.
  - − and + adjust the shown level by one at once.
  - A tap sends `KEY_MUTE`. Arrow keys on the focused slider set the level.
  - `s.muted === true` shows "Muted" in the power colour.
  - When `s.volume` is null: show "Volume" with no number; dragging does nothing.
- **Keyboard pop-up.**
  - When `s.ime_for_me` turns true, `openSheet('kb', {auto: true})`. This shows "The TV opened its keyboard, so this opened too" and "Tap to type" on the highlighted field (no `focus()` call).
  - When `s.ime` turns false and the sheet was opened automatically and nothing was typed, close it.
- **Adding apps.**
  - The `add` panel posts `/api/apps/add` and shows the server's error inline.
  - On success, it re-fetches `/api/apps` and returns to `std`.
  - A 600 ms press on an added app's tile shows a small "Remove <name>" confirm in the add panel, which posts `/api/apps/remove`.

- [ ] **Step 1: Implement the above in `HTML`.**

- [ ] **Step 2: Run the suite**

Run: `cd web && $TEST`
Expected: `OK`.

- [ ] **Step 3: Check in the browser** against `tests/serve_fake.py`, driving the fake with `POST /__fake`. Screenshot each state and compare it with the mockup.

- (a) **States.** For each fake setting below, the expected card appears within 3 s:

  | Fake setting | Expected card |
  |---|---|
  | `connect_result: timeout` + `drop` | "Nobody pressed Allow"; "Ask again" brings back "on" after `connect_result: ok` |
  | `power: standby` | "The TV is off", green power |
  | Power tap while off | "Turning the TV on…" with spinner; a second tap posts but changes nothing; `power: on` returns to "on" |
  | `connect_result: denied` + `drop` | "The TV blocked this remote" |
  | `power: null` with the MAC cleared | "Can't reach the TV" |

- (b) **Open app.** `visible: <YouTube id>` moves the ring and tint to YouTube and the status line to "YouTube is open"; `visible: null` goes neutral.
- (c) **Volume.** `volume: 18` shows 18. Dragging 100 px right posts `/api/volume` with a higher level; `volume: null` shows "Volume".
- (d) **Laptop.** Stop `serve_fake.py`: within 5 s, "Laptop not responding". Restart it and press Retry: back to on.
- (e) **Keyboard pop-up.** After a key from this page, `ime: true` opens the Type sheet with the auto note; `ime: false` closes it.
- (f) **Adding apps.** Adding an unknown ID shows "The TV doesn't have that app"; adding a known one adds a tile; a long press then Remove removes it.
- (g) **Clean.** No console errors.

Expected: all hold. Delete `.playwright-mcp/` afterwards.

- [ ] **Step 4: Commit**

```bash
git add web/samsung_remote.py
git commit -m "web: remote states, volume level, keyboard pop-up and adding apps on the page"
```

---

### Task 7: Docs

**Files:**
- Modify: `CLAUDE.md`, `docs/tv-app-ids.md`

- [ ] **Step 1: Update `CLAUDE.md`.**
  - Replace the Apps bullet's "fixed `APPS` list" sentence: built-ins live in `APPS`, phone-added apps in `samsung_remote.json` under `"apps"`, and `/api/app` launches IDs from either.
  - Add a bullet for `LONG_PRESS` and `TYPE_MODE`.
  - Add the "Hub owns state; tests use FakeTV" line and the test command under "Testing without a TV", along with `tests/serve_fake.py` for page checks.
  - Note in the state-file section that `samsung_remote.json` also holds `apps`.
- [ ] **Step 2: Update `docs/tv-app-ids.md`**: add "Add it from the phone: the + tile at the end of the app row".
- [ ] **Step 3: Run the suite** — `cd web && $TEST` → `OK`.
- [ ] **Step 4: Commit**

```bash
git add CLAUDE.md docs/tv-app-ids.md
git commit -m "docs: web remote redesign notes"
```
