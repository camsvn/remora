# Remora Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remora (`app/`) gets the web remote's redesigned screen and the laptop `Hub`'s behaviour, talking to the TV directly, while keeping its own Settings, discovery, multi-TV and phone volume buttons.

**Architecture:**
- **TV layer** (`lib/tv/`): it gains a REST/UPnP client (`TvRest`) and a link that connects on demand and emits keyboard and drop events.
- **Controller** (`lib/state/`): `RemoteController` becomes the Dart port of `Hub`. It produces a `RemoteView` snapshot (state, name, open app, volume, TV keyboard) that the screen renders.
- **Screen** (`lib/ui/`): a new widget tree mirroring the web page's `HTML`, with glass surfaces, a touchpad, panels and sheets.

**Tech Stack:** Flutter 3.47.3 via `fvm`, Dart, `shared_preferences`, `flutter_test`, `fake_async`. No new packages.

**Spec:** `docs/superpowers/specs/2026-12-12-remora-redesign-design.md`. For look and behaviour it defers to the web page in `web/samsung_remote.py` (`HTML` and `Hub`), so read the matching web code before each UI task.

## Global Constraints

- **Run tests and commands from `app/`:** `fvm flutter test` and `fvm flutter analyze`. Both must be clean at the end of every task.
- **Install and pairing:**
  - App ID `app.remora.remote`, Dart package `tv_remote`, the signing setup and the stored `tvs` JSON shape stay as they are.
  - New stored fields are optional, so old saves still load.
  - Never read or commit `android/key.properties`.
- **Versions:** `pubspec.yaml` goes to `1.1.0+2`.
- **Key names:** a key name must match `^KEY_[A-Z0-9_]+$`. An app ID must match `^[A-Za-z0-9._]{1,64}$`, the web's `valid_app_id`.
- **Built-in app row, in order:**
  - Netflix `3201907018807`
  - Hotstar (no ID yet, shown dimmed)
  - Prime Video `3201910019365`
  - Stremio `3202306031311`
  - YouTube `111299001912`
- **Brand colours (bg / tint), from the web `BRAND`:**
  - Netflix `#e50914`/`#e50914`
  - Prime `#0f79af`/`#1a98ff`
  - Stremio `#5b3f8f`/`#8a5cf6`
  - YouTube `#d9302b`/`#ff3b30`
  - Neutral `#77737d`
- **Button timing (web page):**
  - The press fires after 100 ms of rest, or on release.
  - A move over 10 px cancels it.
  - Repeat starts at 320 ms, then runs every 140 ms, for buttons marked repeat when long press is off.
  - A quick tap sends one Click and never repeats.
  - A hold sends Press, then Release on lift; long press is always on in Remora.
  - One haptic per press.
- **Touchpad timing:**
  - SWIPE 28 px; STEP 56 px for one more step.
  - HOLD 420 ms turns into Press/Release.
  - Tap = `KEY_ENTER`.
- **Play/pause:**
  - The first tap sends `KEY_PLAY`, and taps alternate after that.
  - A hold of 600 ms or more sends the same key as last time.
- **Hub timing:**
  - Poll every 2 s while the app is in front.
  - Two misses in a row before "no answer", counted only while the socket is down.
  - Waking lasts 20 s; the off hold is 4 s; the volume retry is every 30 s.
  - A held key is released after 8 s.
  - A saved-token connect counts as pairing after 2 s; the Allow prompt lasts 30 s.
- **Copy:** state cards and status labels are copied from the web `CARDS`, except:
  - the laptop card is dropped;
  - the denied body uses Remora's full path, "Settings › General › External Device Manager › Device Connection Manager › Device List";
  - the spec's three new cards are added:
    - Certificate changed: "This TV's identity changed" / "Pair again".
    - No TV: "No TV found" / "Open Settings".
    - No Wi-Fi: "Connect to the same Wi-Fi as the TV", no action.

## Review Focus

1. **Lifting a finger after the app goes to the background:**
   - Situation: a key is held (Press sent) and a call comes in or the app is switched.
   - Expected: Release is sent before the link closes, so the TV doesn't keep scrolling. Pinned in Task 6.
2. **Adding the same app twice:**
   - Situation: the user adds an app ID that is already in the row (built-in or added).
   - Expected: the existing app is returned, with no duplicate tile and no TV call. Pinned in Task 7.
3. **TV switched off with its own remote while Remora shows "on":**
   - Expected: within two polls the state becomes off, the ring and tint clear, and the volume shows "Volume". Pinned in Task 5 and Task 7.
4. **Opening the Keyboard sheet when the phone keyboard pops up:**
   - Expected: the remote behind it keeps its size; only the sheet moves. Pinned in Task 11.
5. **Typing faster than the TV answers:**
   - Expected: only the latest text is sent after the in-flight one, never a queue of stale strings. Pinned in Task 6.

---

### Task 1: Protocol: Press/Release, typing, keyboard events, app IDs

**Files:**
- Modify: `app/lib/tv/protocol.dart`
- Test: `app/test/tv/protocol_test.dart`

**Interfaces:**
- Produces:
  - `enum KeyCmd { click, press, release }`, with wire values `Click`/`Press`/`Release`.
  - `Map<String, dynamic> keyCommand(String key, {KeyCmd cmd = KeyCmd.click})`.
  - `Map<String, dynamic> textCommand(String text)`: SendInputString, base64.
  - `Map<String, dynamic> textEndCommand()`.
  - `bool? parseImeEvent(Map<String, dynamic> msg)`: true for `ms.remote.imeStart`/`imeUpdate`, false for `imeEnd`, null otherwise.
  - `bool isValidAppId(String id)`.
  - `class RowApp { const RowApp(this.name, this.appId, {this.added = false}); final String name; final String? appId; final bool added; }`.
  - `const List<RowApp> builtInApps`, in the order from Global Constraints.
- Removes:
  - `textCommands`, `AppLaunchType`, `TvApp`, `defaultApps`;
  - `launchCommand`, `installedAppsRequest`, `parseInstalledApps`.
  - Their uses in `tv_connection.dart`, `remote_controller.dart`, `remote_actions.dart`, `sections.dart` and the tests get stubbed or deleted in this task, so the build stays green. Tasks 3 and 5 replace them properly.

- [ ] **Step 1: Write the failing tests.**
  - `keyCommand('KEY_RIGHT', cmd: KeyCmd.press)` has `params.Cmd == 'Press'`, and the default is `'Click'`.
  - `textCommand('മ')` has `params.Cmd == base64(utf8('മ'))` and `TypeOfRemote == 'SendInputString'`.
  - `textEndCommand()` has `TypeOfRemote == 'SendInputEnd'`.
  - `parseImeEvent`: the three events, plus `{'event':'ms.channel.connect'}` → null.
  - `isValidAppId`: `'3201907018807'` and `'org.tizen.browser'` are accepted; `''`, `'a/b'` and a 65-character ID are rejected.
  - `builtInApps.map((a) => a.appId)` equals `['3201907018807', null, '3201910019365', '3202306031311', '111299001912']`.
- [ ] **Step 2:** Run `fvm flutter test test/tv/protocol_test.dart`. Expected: FAIL (undefined names).
- [ ] **Step 3:** Implement the code, and remove the old app and installed-list code and its callers. Minimal stubs are fine where later tasks rewrite the code.
- [ ] **Step 4:** Run `fvm flutter test` and `fvm flutter analyze`. Expected: all pass, and analyze reports no issues.
- [ ] **Step 5:** Commit: `feat(app): protocol for press/release, typing, keyboard events and app IDs`.

### Task 2: TvRest: launch, app info and UPnP volume

**Files:**
- Create: `app/lib/tv/tv_rest.dart`
- Test: `app/test/tv/tv_rest_test.dart`, using a local `HttpServer` that records requests.

**Interfaces:**
- Produces:
  - `class AppState { const AppState({required this.name, required this.running, required this.visible}); final String name; final bool running, visible; }`.
  - `abstract class TvRestApi`, with:
    - `Future<void> launch(String appId)`: POST, throws on failure.
    - `Future<AppState?> appInfo(String appId)`: null on 404, throws on another error or a timeout.
    - `Future<int> getVolume()`, `Future<bool> getMute()`, `Future<void> setVolume(int level)`.
  - `class TvRest implements TvRestApi { TvRest(this.ip, {this.restPort = 8001, this.upnpPort = 9197}); }`.
- Values:
  - Launch timeout 10 s; app info 4 s; UPnP 2 s.
  - The UPnP body, the `SOAPACTION` header and the regex are exactly as in the web `TV._upnp` and `_upnp_value`, with service `urn:schemas-upnp-org:service:RenderingControl:1`.

- [ ] **Step 1: Write the failing tests.**
  - `launch` POSTs `/api/v2/applications/111299001912`.
  - `appInfo` parses `{"name":"Netflix","running":true,"visible":false}`, and returns null on 404.
  - `appInfo` throws on 500.
  - `getVolume` returns 9 from `<CurrentVolume>9</CurrentVolume>`, and sends a `SOAPACTION` header ending `#GetVolume"`.
  - `getMute` maps `1` to true.
  - `setVolume(42)` sends a body containing `<DesiredVolume>42</DesiredVolume>`.
- [ ] **Step 2:** Run `fvm flutter test test/tv/tv_rest_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement with `HttpClient`, closing the client in `finally`, as `tv_info.dart` does.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): REST launch, app info and UPnP volume`.

### Task 3: TvLink: connect on demand, keyboard and drop events

**Files:**
- Modify: `app/lib/tv/tv_connection.dart`, `app/test/support/fakes.dart`, `app/test/support/fake_tv_server.dart`
- Test: `app/test/tv/tv_connection_test.dart`

**Interfaces:**
- Produces, on `TvLink`:
  - `Future<void> connect()`: opens the socket if it isn't open. It throws the same `TvError`s as `send`. Sends made while it runs are dropped, as today.
  - `bool get isOpen`.
  - `Stream<LinkEvent> get events`.
- New types:
  - `sealed class LinkEvent`;
  - `class ImeChanged extends LinkEvent { final bool open; }`;
  - `class LinkDropped extends LinkEvent {}`, emitted when an open socket closes, not on `close()`.
- Removes `installedApps`.
- Test support:
  - `FakeLink` gains `connect()`, `isOpen`, a `StreamController<LinkEvent>` it can emit on, and `connects`.
  - `FakeTvServer` gains `void sendToClients(Map<String, dynamic> msg)`.

- [ ] **Step 1: Write the failing tests** against `FakeTvServer`:
  - `connect()` pairs without sending a key, and `isOpen` becomes true.
  - After the server sends `{'event':'ms.remote.imeStart'}`, `events` emits `ImeChanged(true)`; `imeEnd` gives `ImeChanged(false)`.
  - `dropClients()` emits `LinkDropped` and `isOpen` becomes false.
  - `close()` emits no `LinkDropped`.
- [ ] **Step 2:** Run `fvm flutter test test/tv/tv_connection_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement. The listener after the handshake maps `parseImeEvent` to `ImeChanged`, and `onDone` of an adopted socket adds `LinkDropped` unless the link is `_closed`.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): TV link connects on demand and reports keyboard and drops`.

### Task 4: Store: apps added per TV

**Files:**
- Modify: `app/lib/state/store.dart`
- Test: `app/test/state/store_test.dart`

**Interfaces:**
- Produces:
  - `SavedTv.apps`, a `List<RowApp>` (all `added: true`) that defaults to `const []`.
  - `copyWith(apps:)`.
  - JSON `"apps": [{"name":…, "appId":…}]`. Invalid IDs are dropped on load.
  - `TvStore.setApps(String tvId, List<RowApp> apps)`.
  - `upsert` keeps the existing `apps` when the incoming `SavedTv` has none.

- [ ] **Step 1: Write the failing tests.**
  - An old save without `apps` loads with `apps.isEmpty`.
  - `setApps`, then a reload, gives the same list.
  - An entry with `appId: 'a/b'` is dropped.
  - `upsert` of a new IP for the same MAC keeps `apps`.
- [ ] **Step 2:** Run `fvm flutter test test/state/store_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): remember added apps per TV`.

### Task 5: Controller core: states, polling, connection and power

**Files:**
- Modify: `app/lib/state/remote_controller.dart`, `app/lib/state/remote_actions.dart`, `app/test/support/fake_actions.dart`
- Create: `app/test/support/fake_rest.dart`, a `TvRestApi` fake with scripted answers, call log and errors.
- Test: rewrite `app/test/state/remote_controller_test.dart`. Keep the existing discovery, choose, rescan, addByIp, pairAgain and padMode cases, adapted to the new view.

**Interfaces:**
- Consumes:
  - Task 1 `keyCommand`, `KeyCmd`;
  - Task 2 `TvRestApi`;
  - Task 3 `TvLink.connect/isOpen/events`.
- Produces:
  - `enum RemoteState { start, on, pairing, pairTimeout, denied, off, waking, unreachable, noWifi, noTv, certChanged }`.
  - `class RemoteView`, with fields:
    - `final RemoteState state; final String name;`
    - `final String? open; final int? volume; final bool? muted;`
    - `final bool ime; final int? pairLeft;`
  - `RemoteActions`:
    - `RemoteView get view`;
    - `List<RowApp> get apps`;
    - `Future<void> key(String key, {KeyCmd cmd = KeyCmd.click, bool repeat = false})`;
    - `Future<String?> power()`, which returns a toast message or null;
    - `Future<void> reconnect()`;
    - `Future<void> typeText(String value)`, `Future<void> textEnd()`;
    - `Future<String?> launch(String appId)`;
    - `Future<RowApp> addApp(String id)`, which throws `AppError(message)`;
    - `Future<void> removeApp(String id)`;
    - `Future<void> setVolume(int level)`;
    - plus the existing `tv`, `knownTvs`, `choices`, `discovered`, `padMode`, `choose`, `rescan`, `addByIp`, `pairAgain`, `setPadMode`.
    - `status`, `sendText`, `loadApps` and the `RemoteStatus`/`Msg` status lines are removed.
  - `RemoteController(..., TvRestApi Function(String ip) restFactory = TvRest.new, DateTime Function() now = DateTime.now, Duration pollInterval = const Duration(seconds: 2))`.
  - `@visibleForTesting Future<void> tick()`, one poll round.
- **State rules**, a port of `Hub.state()`. The first matching rule wins:
  1. `noWifi` if `_localIp()` returned null at the last start or tick.
  2. `noTv` if no TV is selected and discovery finished.
  3. `start` before the first probe.
  4. `waking` while `_wakeAt` is set and less than 20 s ago.
  5. `off` during the 4 s off hold.
  6. `denied`, `pairTimeout`, `certChanged` from the last link error, kept until `reconnect()` or `pairAgain()`.
  7. `pairing` if `link.isPairing` and (no token, or connecting for more than 2 s); `pairLeft` = 30 − seconds since the connect started.
  8. Probe on: `on`, unless the last connect failed with `TvUnreachable` → `unreachable`.
  9. Probe standby → `off`.
  10. No answer: `unreachable` if a wake failed or the MAC is unknown, else `off`.
- **Tick:**
  - Probe with `_fetchInfo`, using the misses rule from Global Constraints.
  - Clear waking on probe on; after 20 s, set wake-failed.
  - If the probe is on, the link isn't open, nothing is connecting, there's no sticky error and the backoff is due (1, 2, 5, 10 s), call `link.connect()`. Afterwards, send any pending Releases and detect volume (Task 7).
  - If the probe isn't on, close the link and clear `open`.
- **Power**, ported from `Hub.power`:
  - Ignored (returns null) while waking, powering, in the off hold, or in `noWifi`.
  - Probe on, or no answer but the link is open → `KEY_POWER` and the 4 s off hold.
  - Otherwise, Wake-on-LAN and waking. With no MAC it returns "Open the app once while the TV is on, then the power button can turn it on." If the wake send throws, it returns "Couldn't send the wake signal. Turn the TV on with its remote."

- [ ] **Step 1: Write the failing tests**, using `fake_async`, `FakeLink`, `FakeRest`, a fixed `now` and a scripted `_fetchInfo`:
  - `start → on` after a probe on and the link connecting.
  - A standby probe → `off`.
  - Two misses with the socket down → `off` with a MAC and `unreachable` without one. One miss keeps `on`.
  - A link `TvDenied` → `denied` until `reconnect()`. The same holds for `TvAllowTimeout` → `pairTimeout`, and `TvCertChanged` → `certChanged` until `pairAgain()`.
  - `pairing` appears at once with no token, and only after 2 s with a token; `pairLeft` counts down.
  - `noWifi` when `_localIp` returns null, and power is ignored there (no wake sent).
  - Power when on → `KEY_POWER`, then `off` for 4 s, and a second tap is ignored.
  - Power when off → wake sent and `waking`; probe on → `on`; no answer for 20 s → `unreachable`.
  - Power during a slow probe (the gate open) → the second tap is ignored.
  - TV switched off externally while on → `off` within two ticks, `open == null`.
- [ ] **Step 2:** Run `fvm flutter test test/state/remote_controller_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement. The existing discovery code (`start`, `choose`, `rescan`, `addByIp`, `_adopt`, `_sameTv`) stays, and feeds the state rules instead of `Msg` lines. Update `FakeActions` to the new interface, so the old widget tests compile. Delete widget tests for code that Task 12 removes, if they no longer compile.
- [ ] **Step 4:** Run `fvm flutter test` and `fvm flutter analyze`. Expected: PASS, no issues.
- [ ] **Step 5:** Commit: `feat(app): controller states, polling and power rules from the web Hub`.

### Task 6: Controller: keys, held keys, typing and the TV keyboard

**Files:**
- Modify: `app/lib/state/remote_controller.dart`
- Test: `app/test/state/remote_controller_test.dart`

**Interfaces:**
- Consumes: Task 5's `key`, `typeText`, `textEnd`, `view.ime`, and Task 3's `ImeChanged`/`LinkDropped`.
- Rules:
  - **Press:** records `held[key] = now`. Release removes it.
  - **On tick:** release any held key older than 8 s.
  - **`LinkDropped`:**
    - held keys move to a pending-release list, sent after the next connect;
    - `ime` becomes false.
  - **`onPaused`:**
    - send Release for every held key first, then close the link;
    - stop polling and the scan.
  - **A `repeat: true` click:** dropped while a send is in flight, as today.
  - **`typeText`:** one send in flight. A call during it stores the latest value, which is sent when the first send finishes; intermediate values are never sent.
  - **`textEnd`:** sends `textEndCommand()`.
  - **`ImeChanged(open)`:** sets `view.ime`.

- [ ] **Step 1: Write the failing tests.**
  - `key('KEY_RIGHT', cmd: KeyCmd.press)`, then 8 s of ticks → a Release is sent.
  - Press, then `onPaused()` → the Release is sent before `link.close()`.
  - Press, then `LinkDropped`, then a reconnect → a Release is sent after the connect.
  - With the gate held, `typeText('a')`, `typeText('ab')`, `typeText('abc')`, then the gate opens → the sent texts are exactly `['a', 'abc']`.
  - `ImeChanged(true)` → `view.ime`; `LinkDropped` → false.
- [ ] **Step 2:** Run the controller tests. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): press and release, held-key safety, live typing and the TV keyboard`.

### Task 7: Controller: app row, open app and volume

**Files:**
- Modify: `app/lib/state/remote_controller.dart`
- Test: `app/test/state/remote_controller_test.dart`

**Interfaces:**
- Consumes: Task 2 `TvRestApi`, Task 4 `SavedTv.apps`/`TvStore.setApps`.
- **`apps`:** `builtInApps` followed by the selected TV's added apps.
- **`launch(id)`:**
  - The ID must be in `apps`, or it returns "Unknown app".
  - It calls `rest.launch`. A failure returns "Couldn't open <name>".
- **`addApp(id)`:**
  - An invalid ID throws `AppError("That doesn't look like an app ID")`.
  - An ID already in `apps` returns that entry, with no TV call.
  - `appInfo` null throws `AppError("The TV doesn't have that app")`.
  - The saved name is `info.name`, cut to 40 characters. The app is appended and saved.
- **`removeApp(id)`:**
  - A built-in app throws `AppError("Built-in apps can't be removed")`.
  - Otherwise the app is removed and saved.
- **Open-app scan:**
  - It runs while the app is in front and the state is `on`, one pass after another, with 1 s between passes.
  - The current open app is checked first.
  - The first `visible: true` result sets `view.open`; no visible app clears it.
  - An error ends the pass and keeps the last answer.
  - It clears when the state isn't `on`.
- **Volume:**
  - After a connect: `getVolume` + `getMute`. Success means supported.
  - While unsupported, it retries every 30 s on tick; while supported, it refreshes every tick.
  - After `key()` with `KEY_VOLUP`/`KEY_VOLDOWN`/`KEY_MUTE` and a cmd other than press, it reads again. Reads are coalesced: a key arriving during a read schedules one more read after it.
  - `setVolume(n)` clamps to 0–100, calls `rest.setVolume`, then sets `view.volume = n`.
  - `view.volume`/`muted` are null while unsupported.

- [ ] **Step 1: Write the failing tests.**
  - `apps` is the built-ins followed by the added apps.
  - `addApp` of an existing ID makes no `appInfo` call.
  - `addApp` with a 404 throws the copy above.
  - A name over 40 characters is cut.
  - `removeApp` on a built-in throws.
  - `launch` failure copy.
  - The scan sets `open` to YouTube when only YouTube is `visible`, and checks the current open app first on the next pass.
  - The scan clears `open` when the state goes `off`.
  - Volume is null when `getVolume` throws, and is read after a retry 30 s later.
  - `key('KEY_VOLUP')` triggers a read, and `view.volume` follows the fake's value.
  - Three quick volume keys during a slow read → at most two reads.
  - `setVolume(140)` sends 100.
- [ ] **Step 2:** Run the controller tests. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): app row with add/remove, open-app detection and the TV's volume`.

### Task 8: Look and feel: palette, glass, press rules and haptics

**Files:**
- Modify: `app/lib/ui/theme.dart`; rewrite `app/lib/ui/remote_button.dart`.
- Create: `app/lib/ui/glass.dart`.
- Test: rewrite `app/test/ui/remote_button_test.dart`.

**Interfaces:**
- **`RemoteColors`:** the web CSS variables:
  - night `#141317`, surface `#1c1b20`;
  - key `#27262c`, keyHi `#323138`, line `#2e2d34`;
  - ink `#f2efea`, dim `#9a96a0`;
  - live `#4fd8a4`, power `#ff7a6b`, neutral `#77737d`.
- **`Brand`:**
  - `Brand.of(String? appId) -> ({Color bg, Color tint, String short})?`, with the values from Global Constraints.
  - Tile glyphs: the web uses N, p, a diamond and a play triangle; build them as small Flutter widgets.
- **`glass.dart`:**
  - `GlassSurface({required Widget child, double radius = 18, bool pressed = false})`: a translucent gradient with a bright top edge (sheen), a rim and a soft shadow, matching the web `.row3 button` / `.vol` / `.dock` glass. There is no backdrop blur on keys.
  - `FrostedSheet({required Widget child})`: a `BackdropFilter` blur, inset 8, radius 30.
  - `AmbientGlow({required Color color, required bool visible})`: a blurred radial glow at 42% opacity behind the lower controls.
- **`RemoteButton`:**
  - Constructor: `RemoteButton({required String keyName, required KeySender send, bool repeat = false, Haptic haptic = Haptic.tap, ...})`.
  - `typedef KeySender = void Function(String key, {KeyCmd cmd, bool repeat})`.
  - It follows the press rules in Global Constraints.
  - `keyName: 'PLAYPAUSE'` uses the Play/pause rule.
  - `enum Haptic { tick, tap, heavy }` maps to `selectionClick`/`lightImpact`/`heavyImpact`, called once per press.

- [ ] **Step 1: Write the failing widget tests**, using `tester.startGesture` and `pump`:
  - A 50 ms tap → exactly `[('KEY_VOLUP', click)]`.
  - A 1 s hold → `[press, release]`.
  - A move of 15 px before 100 ms → nothing.
  - Play/pause: tap, tap → `KEY_PLAY`, `KEY_PAUSE`; tap, then a 700 ms hold → `KEY_PLAY`, `KEY_PLAY`.
  - Haptics: one call over a 1 s hold, recorded with a `SystemChannels.platform` mock handler for `HapticFeedback.vibrate`.
- [ ] **Step 2:** Run `fvm flutter test test/ui/remote_button_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): web palette, liquid glass and the web's press rules`.

### Task 9: Header, app row and the Add/Remove sheet

**Files:**
- Create: `app/lib/ui/header.dart`, `app/lib/ui/app_rail.dart`, `app/lib/ui/add_app_sheet.dart`
- Test: `app/test/ui/app_rail_test.dart`

**Interfaces:**
- Consumes: `RemoteActions.view/apps/launch/addApp/removeApp/power`, and Task 8's `Brand` and `GlassSurface`.
- **`RemoteHeader`:**
  - It shows the TV name and the status line, with a dot coloured by state (live green when on).
  - Status line when on: "Opening X…" (8 s after a launch tap, then cleared), or "X is open", or "Home screen". Otherwise it shows the card's short label.
  - It has a gear (`onOpenSettings`) and the power button: green when `off`, disabled while `waking`. A power toast is shown with a `SnackBar`.
- **`AppRail`:**
  - A horizontal list of tiles: the brand icon, or the first letter for unbranded apps, plus a short label.
  - Hotstar has no ID, so it's dimmed and does nothing.
  - The open app's tile has a ring.
  - The last tile is **+**.
  - A tap launches. A long press (500 ms) on an added app opens the remove sheet; on a built-in it shows the "Built-in apps can't be removed" toast.
- **`AddAppSheet`:**
  - A `FrostedSheet`, positioned at `bottom: MediaQuery.viewInsetsOf(context).bottom`.
  - Hint: "Paste an app ID. The TV checks it before adding."
  - ID field (max 64), Cancel, and "Check and add".
  - While checking, the result line replaces the hint ("Checking with the TV…"), then shows the error or "Added X".
  - Remove form: "Remove X from the app row?", Cancel, Remove.

- [ ] **Step 1: Write the failing widget tests** with `FakeActions`:
  - Tapping Netflix calls `launch('3201907018807')` and the status shows "Opening Netflix…".
  - Hotstar does nothing.
  - `view.open = '111299001912'` → the YouTube tile has its ring (find by `Key('ring-111299001912')`).
  - **+** opens the sheet. Entering an ID and tapping "Check and add" calls `addApp`. An `AppError` shows its message in place of the hint.
  - A long press on an added app, then Remove, calls `removeApp`.
  - The power button is green when the state is `off`.
- [ ] **Step 2:** Run `fvm flutter test test/ui/app_rail_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement, matching the web `.top`, `.rail` and `.addp` CSS sizes.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): header, app row and add/remove sheet`.

### Task 10: Touchpad, D-pad and the mode toggle

**Files:**
- Rewrite: `app/lib/ui/swipe_pad.dart` as `Touchpad`.
- Create: `app/lib/ui/dpad.dart`
- Test: rewrite `app/test/ui/swipe_pad_test.dart` as `touchpad_test.dart`.

**Interfaces:**
- **`Touchpad({required KeySender send, Color tint})`:** the web rules (SWIPE, STEP, HOLD, tap). It shows:
  - the hint text, copied from the web;
  - the glow following the finger;
  - the chevron flash, the step dots and the tap ripple;
  - a tint from the open app's brand.
- **`DPad({required KeySender send})`:**
  - Sized `min(224, height − 16, width − 16)` from its `LayoutBuilder`.
  - Arrows are `RemoteButton` with `repeat: true` and `Haptic.tick`. OK is `KEY_ENTER`.
- **`ModeToggle`:** two icons in the box corner, bound to `padMode`.

- [ ] **Step 1: Write the failing tests.**
  - A 40 px right swipe → one `KEY_RIGHT` click.
  - A 40 + 60 px swipe → two clicks.
  - Swipe, then hold 500 ms, then lift → click, press, release (all `KEY_RIGHT`).
  - A tap → `KEY_ENTER`.
  - A second finger is ignored.
  - The D-pad fits a 300 × 200 box (pad side 184).
- [ ] **Step 2:** Run `fvm flutter test test/ui/touchpad_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): the web touchpad and a D-pad that fits its space`.

### Task 11: Lower area, More, dock, Keyboard and Keypad sheets

**Files:**
- Create: `app/lib/ui/lower.dart` (Back/Home/Play row, volume bar, More panel), `app/lib/ui/dock.dart`, `app/lib/ui/keyboard_sheet.dart`, `app/lib/ui/keypad_sheet.dart`
- Test: `app/test/ui/panels_test.dart`

**Interfaces:**
- **Volume bar:**
  - − and + are `RemoteButton`s (repeat, tick).
  - The middle shows the level fill and the number, or "Volume" when `view.volume == null`.
  - Tap → `KEY_MUTE`.
  - A horizontal drag over 10 px sets the level from its x position, throttled to 150 ms (`setVolume`), and never mutes.
  - The drag is off when the level is unknown.
- **More panel:**
  - Rows copied from the web: Source, Settings (`KEY_MENU`), Info, Guide / CH+, CH−, Rewind, Forward / the four colour keys at 26 px.
  - It opens above the Back/Home/Play row, which stays.
  - The touchpad box gets shorter, and the volume bar hides.
- **Dock:** Keyboard, Keypad, More, with a sliding indicator; tapping the active tab closes it.
- **`KeyboardSheet`:**
  - A `FrostedSheet` at the keyboard inset.
  - The field sends `typeText` on every change. Enter sends `textEnd()` then `KEY_ENTER`.
  - Closing it sends `textEnd()` and clears the field.
  - It carries the caption from the web `.kbcap`.
  - **Auto-open:** when `view.ime` turns true and no sheet is open, the sheet opens with "The TV opened its keyboard, so this opened too", without focusing the field. It closes on `ime` false if nothing was typed.
- **`KeypadSheet`:** a display line plus 1–9, Prev (`KEY_PRECH`), 0, List (`KEY_CH_LIST`), with digits sent as `KEY_0`…`KEY_9`.
- **Never resizing:** the remote behind the sheets doesn't resize. The `Scaffold` uses `resizeToAvoidBottomInset: false`, and only the sheets read `viewInsets`.

- [ ] **Step 1: Write the failing tests.**
  - A volume drag from 20% to 60% of the bar → `setVolume` is called, and no `KEY_MUTE` is sent.
  - A tap → `KEY_MUTE`.
  - `view.volume == null` → the label "Volume", and a drag sends nothing.
  - More opens and Back/Home/Play are still found; the volume bar is gone.
  - Typing "ab" → `typeText('a')`, `typeText('ab')`.
  - Closing → `textEnd`.
  - `view.ime` false→true → the sheet is open, the auto line is shown and the field isn't focused. Then `ime` false → closed.
  - Keypad 5 → `KEY_5`.
  - **Review Focus 4:** with `MediaQuery(viewInsets: bottom 300)`, the touchpad box's `tester.getRect` is unchanged, and the sheet's bottom is 300 above the screen's bottom.
- [ ] **Step 2:** Run `fvm flutter test test/ui/panels_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement, matching the web `.lower`, `.vol`, `.g4`, `.dock`, `.kbsheet` and `.numsheet` CSS.
- [ ] **Step 4:** Run `fvm flutter test`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(app): volume bar, More, dock, Keyboard and Keypad sheets`.

### Task 12: State cards and screen assembly

**Files:**
- Rewrite: `app/lib/ui/remote_screen.dart`, `app/test/ui/remote_screen_test.dart`
- Create: `app/lib/ui/state_card.dart`
- Delete: `app/lib/ui/sections.dart` and any test only it used.
- Modify: `app/lib/app.dart`, `app/lib/ui/settings_screen.dart` (the new actions API only), `app/lib/ui/tv_picker.dart` if needed.

**Interfaces:**
- **`StateCard`:** for every state except `on` and `start`, it shows:
  - an icon, title, body, optional action, and short label;
  - copy from Global Constraints;
  - actions: reconnect for pairTimeout/denied/unreachable, `pairAgain` for certChanged, `onOpenSettings` for noTv.
  - While the card shows, the controls dim and ignore touches.
- **`RemoteScreen` layout,** from the top:
  - the header;
  - the app row;
  - the touchpad box (with the toggle);
  - the lower area;
  - the dock;
  - the sheets and card as overlays;
  - and an `AmbientGlow` behind the lower area, using the open app's tint, or neutral on the home screen and hidden when not `on`.
- **Compact:** at a logical height of 640 or less, the web `.ph.compact` sizes are used.
- **Volume buttons:** `VolumeKeys` stays around the screen and calls `key(k, repeat: r)`.
- **Picker:** `TvPicker` still shows when `choices` isn't empty.

- [ ] **Step 1: Write the failing widget tests.**
  - Each state shows its card title. For example, `off` → "The TV is off", `noWifi` → "Connect to the same Wi-Fi as the TV", `certChanged` → its title, with Pair again calling `pairAgain`.
  - On the `noWifi` card, tapping power doesn't call `power`.
  - In the `on` state, no card is shown.
  - Layout at 360 × 640, 390 × 844 and 412 × 915, in Touchpad and in More: no two of header/rail/box/row3/vol/dock overlap (compare `tester.getRect`), and there's no overflow error.
- [ ] **Step 2:** Run `fvm flutter test test/ui/remote_screen_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement and delete the old sections.
- [ ] **Step 4:** Run `fvm flutter test` and `fvm flutter analyze`. Expected: PASS, no issues.
- [ ] **Step 5:** Commit: `feat(app): state cards and the redesigned remote screen`.

### Task 13: Release 1.1.0 and the phone check

**Files:**
- Modify: `app/pubspec.yaml` (version `1.1.0+2`), `app/README.md` (On the TV: launching uses REST; typing only reaches the TV's own keyboard; added apps are per phone), `CLAUDE.md` (the Phone app paragraph: Remora now mirrors the web remote).

- [ ] **Step 1:** Run `fvm flutter test` and `fvm flutter analyze`. Expected: all pass, no issues.
- [ ] **Step 2:** Run `fvm flutter build apk --release --target-platform android-arm64`. Expected: `app-release.apk` built. If `key.properties` is missing, build debug instead with `fvm flutter build apk --debug` and say so.
- [ ] **Step 3:** Commit: `chore(app): Remora 1.1.0`.
- [ ] **Step 4:** Hand the user the APK path for the on-TV check:
  - pairing is kept;
  - every state card;
  - touchpad, and holds via Press/Release;
  - app launch and the ring;
  - adding an app;
  - the volume level and drag;
  - Keyboard auto-open;
  - the phone volume buttons.
