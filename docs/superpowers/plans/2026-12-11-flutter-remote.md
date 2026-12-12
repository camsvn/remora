# Flutter TV Remote Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A standalone Android app (Flutter) that controls the household Samsung Q60 directly over Wi-Fi, with parity to the web remote plus swipe pad, hardware volume keys, settings and multi-TV.

**Architecture:** Pure-Dart TV layer (`lib/tv/`: protocol messages, REST info, certificate policy, TLS WebSocket connection, Wake-on-LAN, discovery), a persistence store and one `ChangeNotifier` controller (`lib/state/`), and Flutter widgets (`lib/ui/`) that only call the controller. Every TV-facing piece is tested against local `dart:io` fakes; the controller is tested with injected fakes.

**Tech Stack:** Flutter stable, Dart 3, `shared_preferences`, `device_info_plus`, `package_info_plus`, `crypto`; `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-11-flutter-remote-design.md` (read it; it holds the protocol details, verified against the TV).

## Global Constraints

- Project at `TVRemote/app/`; Dart package `tv_remote`; Android `applicationId` **`com.tvremote.app`**; home-screen label **"TV Remote"**.
- Android only this version; keep `ios/` generated, Android-only code behind `Platform.isAndroid`.
- Release manifest must declare `android.permission.INTERNET` and `android.permission.ACCESS_NETWORK_STATE`.
- Control channel `wss://<tv>:8002/api/v2/channels/samsung.remote.control?name=<base64(name)>[&token=<token>]`; info `http://<tv>:8001/api/v2/`.
- Name sent to the TV: `TV Remote (<phone model>)`.
- Certificate: accept a failing certificate only for the selected TV's IP on the control port; pin its SHA-256 fingerprint at first pairing; afterwards accept only that fingerprint.
- Hold-to-repeat and swipe-and-hold: first key immediately, repeat after **420 ms**, then every **140 ms**.
- Wake-on-LAN: 6×`0xFF` + MAC×16 to `255.255.255.255:9` and `<tv>:9`, 3 times.
- Subnet scan: every host on the phone's /24 except itself, 64 in parallel, **0.8 s** timeout; a TV is a `:8001/api/v2/` body containing "samsung" (case-insensitive).
- Stored per TV: ip, name, model, mac, token, certificate fingerprint; plus selected TV and Buttons/Swipe mode. Nothing else.
- Colours (from the web remote): bg `#0d0e10`, body `#1c1e22`, key `#2a2d33`, key pressed `#33373e`, ink `#eceef2`, dim `#8b909a`, accent `#3ddc97`, warn `#ff5d5d`, power bg `#3a1d1f` / fg `#ff8080`, colour keys `#d9443f` `#3fa45a` `#d9b53f` `#3f7fd9`.
- Every failure shows a plain-language status message saying what to do; no silent no-ops.
- Release keystore and `key.properties` never committed; `samsung_remote.json` never committed.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- All commands below run from `C:\Users\you\Downloads\TVRemote\app` unless stated.

## Review Focus

1. **Phone not on Wi-Fi (mobile data only, or no private IPv4):** discovery must not scan a carrier subnet; status says "Connect to the same Wi-Fi as the TV." Test: `pickWifiIp` returns null for a cellular-only list (Task 5); controller shows that message when `localIp` is null (Task 7).
2. **TV switched off mid-session (socket half-dead):** presses must not appear to work; the status poll finding the TV unreachable closes the link and shows the TV-off message. Test in Task 7.
3. **Presses while the TV's Allow prompt is pending (first connect blocks up to 30 s):** presses are dropped, not queued to fire after Allow; status says "Press Allow on the TV". Test in Task 7.
4. **Finger held when the app is backgrounded / pointer cancelled:** repeat must stop. Test in Task 8 (pointer cancel) and Task 7 (`onPaused` stops repeats via closing link).
5. **Non-ASCII keyboard text (Malayalam, emoji):** base64 of UTF-8 bytes, not of code units. Test in Task 1.

---

### Task 0: Toolchain, scaffold, git

**Files:**
- Create: `TVRemote/.gitignore`, `TVRemote/app/` (via `flutter create`)
- Modify: `app/android/app/build.gradle.kts` (applicationId), `app/android/app/src/main/AndroidManifest.xml` (permissions, label)

- [ ] **Step 1: Install Flutter stable** (from `C:\Users\you`):
  `git clone https://github.com/flutter/flutter.git -b stable --depth 1 C:\Users\you\flutter`, then add `C:\Users\you\flutter\bin` to the **user** PATH (`[Environment]::SetEnvironmentVariable('Path', $env:Path_user + ';C:\Users\you\flutter\bin', 'User')`, reading the current user Path first) and use the full path to `flutter.bat` for the rest of this session.
- [ ] **Step 2: Point Flutter at JDK 17:** `flutter config --jdk-dir "C:\Program Files\Android\Android Studio\jbr"`; `flutter config --no-analytics`.
- [ ] **Step 3: Verify:** `flutter doctor -v` → `[✓] Flutter` and `[✓] Android toolchain` (accept licenses with `flutter doctor --android-licenses` if flagged). Visual Studio / Chrome warnings are fine.
- [ ] **Step 4: Git:** in `TVRemote/`, `git init -b main`; `.gitignore` containing `samsung_remote.json`, `__pycache__/`, `*.jks`, `*.keystore`, `key.properties`. Commit the existing `samsung_remote.py`, `CLAUDE.md`, `docs/`.
- [ ] **Step 5: Scaffold:** in `TVRemote/`, `flutter create --project-name tv_remote --org com.tvremote --platforms android,ios app`. Set `applicationId = "com.tvremote.app"` (and `namespace`) in `android/app/build.gradle.kts`; move `MainActivity.kt` to the matching package. Manifest: add the two permissions, `android:label="TV Remote"`.
- [ ] **Step 6: Dependencies:** `flutter pub add shared_preferences device_info_plus package_info_plus crypto`.
- [ ] **Step 7: Verify:** `flutter test` → default counter test passes; `flutter build apk --debug` → `Built build\app\outputs\flutter-apk\app-debug.apk`.
- [ ] **Step 8: Commit** `chore: scaffold Flutter app`.

---

### Task 1: Protocol messages (pure)

**Files:**
- Create: `lib/tv/protocol.dart`
- Test: `test/tv/protocol_test.dart`

**Interfaces — Produces:**
- `String remoteName(String phoneModel)` → `'TV Remote ($phoneModel)'`
- `Uri controlUri(String ip, {required String name, String? token, int port = 8002})`
- `bool isValidKey(String key)` — `^KEY_[A-Z0-9_]+$`
- `Map<String, dynamic> keyCommand(String key)`
- `List<Map<String, dynamic>> textCommands(String text)`
- `enum AppLaunchType { deepLink, nativeLaunch }` with `String get wire` (`'DEEP_LINK'`/`'NATIVE_LAUNCH'`)
- `class TvApp { final String name; final String appId; final AppLaunchType type; }`
- `const List<TvApp> defaultApps` — Netflix `3201907018807`, YouTube `111299001912`, Prime Video `3201910019365`, Spotify `3201606009684`, all deepLink
- `Map<String, dynamic> launchCommand(TvApp app)`
- `Map<String, dynamic> installedAppsRequest()`
- `List<TvApp>? parseInstalledApps(Map<String, dynamic> msg)` — null when `msg['event'] != 'ed.installedApp.get'`
- `sealed class ChannelEvent` with `ChannelConnected(String? token)`, `ChannelUnauthorized()`, `ChannelTimedOut()`, `ChannelOther()`; `ChannelEvent parseChannelEvent(Map<String, dynamic> msg)`

- [ ] **Step 1: Write failing tests**

```dart
test('controlUri encodes name and adds token only when present', () {
  final u = controlUri('192.168.1.5', name: 'TV Remote (Pixel 7)');
  expect(u.toString(), startsWith('wss://192.168.1.5:8002/api/v2/channels/samsung.remote.control?name='));
  expect(utf8.decode(base64.decode(u.queryParameters['name']!)), 'TV Remote (Pixel 7)');
  expect(u.queryParameters.containsKey('token'), isFalse);
  expect(controlUri('h', name: 'n', token: 'abc').queryParameters['token'], 'abc');
});
test('keyCommand matches the TV wire format', () {
  expect(keyCommand('KEY_UP'), {'method': 'ms.remote.control', 'params': {
    'Cmd': 'Click', 'DataOfCmd': 'KEY_UP', 'Option': 'false', 'TypeOfRemote': 'SendRemoteKey'}});
});
test('isValidKey', () {
  expect(isValidKey('KEY_VOLUP'), isTrue);
  expect(isValidKey('KEY_up'), isFalse);
  expect(isValidKey('POWER'), isFalse);
});
test('textCommands base64-encodes UTF-8 (Review Focus 5)', () {
  final cmds = textCommands('മലയാളം 👍');
  expect(cmds, hasLength(2));
  expect(utf8.decode(base64.decode(cmds[0]['params']['Cmd'])), 'മലയാളം 👍');
  expect(cmds[0]['params']['DataOfCmd'], 'base64');
  expect(cmds[0]['params']['TypeOfRemote'], 'SendInputString');
  expect(cmds[1], {'method': 'ms.remote.control', 'params': {'TypeOfRemote': 'SendInputEnd'}});
});
test('launchCommand', () {
  expect(launchCommand(const TvApp('YouTube', '111299001912', AppLaunchType.deepLink)), {
    'method': 'ms.channel.emit', 'params': {'event': 'ed.apps.launch', 'to': 'host',
      'data': {'appId': '111299001912', 'action_type': 'DEEP_LINK'}}});
});
test('parseInstalledApps maps app_type 2 to deepLink, others to nativeLaunch, skips missing appId', () {
  final apps = parseInstalledApps({'event': 'ed.installedApp.get', 'data': {'data': [
    {'name': 'Netflix', 'appId': '3201907018807', 'app_type': 2},
    {'name': 'Browser', 'appId': 'org.tizen.browser', 'app_type': 4},
    {'name': 'Broken'},
  ]}})!;
  expect(apps.map((a) => a.type), [AppLaunchType.deepLink, AppLaunchType.nativeLaunch]);
  expect(parseInstalledApps({'event': 'other'}), isNull);
});
test('parseChannelEvent', () {
  expect((parseChannelEvent({'event': 'ms.channel.connect', 'data': {'token': '123'}}) as ChannelConnected).token, '123');
  expect((parseChannelEvent({'event': 'ms.channel.connect'}) as ChannelConnected).token, isNull);
  expect(parseChannelEvent({'event': 'ms.channel.unauthorized'}), isA<ChannelUnauthorized>());
  expect(parseChannelEvent({'event': 'ms.channel.timeOut'}), isA<ChannelTimedOut>());
  expect(parseChannelEvent({'event': 'ms.channel.clientConnect'}), isA<ChannelOther>());
});
```

- [ ] **Step 2: Run** `flutter test test/tv/protocol_test.dart` → FAIL (file missing).
- [ ] **Step 3: Implement** the Produces list in `lib/tv/protocol.dart`.
- [ ] **Step 4: Run** → all PASS.
- [ ] **Step 5: Commit** `feat(app): TV protocol messages`.

---

### Task 2: TV info over REST

**Files:**
- Create: `lib/tv/tv_info.dart`
- Test: `test/tv/tv_info_test.dart`, `test/support/fake_info_server.dart`

**Interfaces — Produces:**
- `class TvInfo { final String name; final String model; final bool powerOn; final String? mac; }`
- `Future<TvInfo?> fetchTvInfo(String ip, {int port = 8001, Duration timeout = const Duration(milliseconds: 1500)})` — GET `/api/v2/` with `dart:io` `HttpClient`; null on any error, timeout, or body not containing "samsung" (case-insensitive). `name` = `device.name` ?? top-level `name` ?? `'Samsung TV'`; `model` = `device.modelName` ?? `''`; `powerOn` = `(device.PowerState ?? 'on') == 'on'`; `mac` = `device.wifiMac`.
- Test support: `Future<HttpServer> startFakeInfoServer({String powerState = 'on', String body?})` serving the real TV's JSON shape (copy the field names from the spec's protocol section).

- [ ] **Step 1: Failing tests:** `fetchTvInfo` parses name `'[TV] Samsung Q60 Series (55)'`, model `'QA55Q60TAKXXL'`, mac `'02:AB:CD:EF:12:34'`, `powerOn` true; `PowerState: 'standby'` → `powerOn` false; a server returning `{"hello":"world"}` → null; a closed port → null within 2 s; a server that never responds → null within `timeout + 500 ms`.
- [ ] **Step 2: Run** `flutter test test/tv/tv_info_test.dart` → FAIL.
- [ ] **Step 3: Implement** `fetchTvInfo`.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(app): TV info over REST`.

---

### Task 3: Certificate policy

**Files:**
- Create: `lib/tv/cert_policy.dart`, `test/fixtures/` (generated certs), `test/fixtures/README.md` (the openssl commands used)
- Test: `test/tv/cert_policy_test.dart`

**Interfaces — Produces:**
- `String certFingerprint(X509Certificate cert)` → lowercase hex SHA-256 of `cert.der` (`crypto`).
- `class CertPolicy { CertPolicy({required String tvIp, required int port, String? pinnedFingerprint}); String? get seenFingerprint; bool accept(X509Certificate cert, String host, int port); }` — true iff `host == tvIp && port == this.port && (pinnedFingerprint == null || fp == pinnedFingerprint)`; records `seenFingerprint` when accepted.

- [ ] **Step 1: Generate fixtures with openssl** (Git Bash): a CA `C=KR, O=SmartViewSDK, CN=SmartViewSDK Root Ceritificate Authority` and a leaf `CN=SmartViewSDK` with SAN `IP:127.0.0.1` signed by it (`tv_ca.pem`, `tv_leaf.pem`, `tv_leaf.key`, `tv_chain.pem` = leaf+CA); a second, unrelated self-signed `other_leaf.pem`/`other_leaf.key` with SAN `IP:127.0.0.1`. Record the commands in the README.
- [ ] **Step 2: Failing tests** (use a real TLS handshake: `SecureServerSocket.bind('127.0.0.1', 0, ctx)` and `SecureSocket.connect(..., onBadCertificate: (c) => policy.accept(c, '127.0.0.1', port))`):
  - unpinned policy for `127.0.0.1`/server port → connects; `seenFingerprint` equals `certFingerprint` of the presented cert and is 64 hex chars.
  - policy for `10.0.0.9` → handshake fails.
  - policy for the right host but another port → fails.
  - pinned to the `tv_leaf` fingerprint, server presents `other_leaf` → fails; presents `tv_leaf` → connects.
- [ ] **Step 3: Run** `flutter test test/tv/cert_policy_test.dart` → FAIL.
- [ ] **Step 4: Implement.**
- [ ] **Step 5: Run** → PASS.
- [ ] **Step 6: Commit** `feat(app): certificate trust-on-first-use policy`.

---

### Task 4: TV connection (TLS WebSocket)

**Files:**
- Create: `lib/tv/tv_connection.dart`
- Test: `test/tv/tv_connection_test.dart`, `test/support/fake_tv_server.dart`

**Interfaces:**
- Consumes: Task 1 (`controlUri`, `parseChannelEvent`, `installedAppsRequest`, `parseInstalledApps`, `TvApp`), Task 3 (`CertPolicy`).
- Produces:
  - `sealed class TvError implements Exception`: `TvUnreachable()`, `TvDenied()`, `TvAllowTimeout()`, `TvCertChanged()`.
  - `abstract class TvLink { bool get isPairing; Future<void> send(Map<String, dynamic> command); Future<List<TvApp>?> installedApps(); Future<void> close(); }` — `installedApps` returns null if the TV doesn't answer within 5 s.
  - `class TvConnection implements TvLink { TvConnection({required String ip, required String deviceName, String? token, String? pinnedFingerprint, required void Function(String? token, String fingerprint) onPaired, int port = 8002, Duration allowTimeout = const Duration(seconds: 30), Duration appsTimeout = const Duration(seconds: 5)}); }`
  - Test support: `class FakeTvServer { static Future<FakeTvServer> start({FakeMode mode = FakeMode.accept, String issuedToken = 'tok1', String certName = 'tv_leaf'}); int get port; List<Map<String, dynamic>> received; List<Uri> connectUris; Future<void> dropClients(); Future<void> close(); }` with `enum FakeMode { accept, unauthorized, timeOut, silent }`; it answers `ed.installedApp.get` with two apps.

Behaviour: connect lazily on first `send`/`installedApps`, using `WebSocket.connect(uri.toString(), customClient: HttpClient()..badCertificateCallback = policy.accept)`; `isPairing` is true from connect start until the first `ChannelConnected`. On `ChannelConnected` call `onPaired(token, policy.seenFingerprint!)`, and use the new token on later reconnects. Sends are serialised. A handshake failure while pinned → `TvCertChanged`; socket errors → reconnect once and resend, then `TvUnreachable`. Set `pingInterval` to 5 s so a dead TV closes the socket.

- [ ] **Step 1: Failing tests:**
  - first `send(keyCommand('KEY_UP'))` against `accept` mode: server receives it; `onPaired` called with `'tok1'` and a 64-char fingerprint; `connectUris.first` has no token.
  - a second `TvConnection` built with `token: 'tok1'` → server sees `token=tok1` in the URI.
  - `unauthorized` mode → `send` throws `TvDenied`; `timeOut` mode → `TvAllowTimeout`; `silent` mode with `allowTimeout: 200ms` → `TvAllowTimeout` within 1 s.
  - `isPairing` is true while a `silent` connect is pending and false after a successful one.
  - `dropClients()` then `send` → reconnects and delivers (server receives 1 message after drop, 2 connects total).
  - `pinnedFingerprint` of `tv_leaf` while the server uses `other_leaf` → `TvCertChanged`.
  - `installedApps()` → 2 apps; against a server that ignores the request with `appsTimeout: 200ms` → null.
  - closed port → `TvUnreachable`.
- [ ] **Step 2: Run** `flutter test test/tv/tv_connection_test.dart` → FAIL.
- [ ] **Step 3: Implement** `TvConnection`.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(app): TLS WebSocket connection to the TV`.

---

### Task 5: Wake-on-LAN and discovery

**Files:**
- Create: `lib/tv/wake.dart`, `lib/tv/discovery.dart`
- Test: `test/tv/wake_test.dart`, `test/tv/discovery_test.dart`

**Interfaces:**
- Consumes: Task 2 (`TvInfo`, `fetchTvInfo`).
- Produces:
  - `Uint8List magicPacket(String mac)` — accepts `:`/`-`/no separators; throws `FormatException` unless 12 hex digits.
  - `Future<void> sendWake(String mac, String tvIp, {int port = 9})` — broadcast + unicast, 3 times each, `RawDatagramSocket` with `broadcastEnabled`.
  - `typedef Iface = ({String name, List<String> ipv4});`
  - `String? pickWifiIp(List<Iface> ifaces)` — first private IPv4 (`10.`, `172.16–31.`, `192.168.`) on an interface named `wlan*`; else first private IPv4 on any interface not named `rmnet*`/`ccmni*`/`pdp*`/`tun*`; else null.
  - `Future<String?> localWifiIp()` — `NetworkInterface.list(type: InternetAddressType.IPv4)` → `pickWifiIp`.
  - `List<String> subnetHosts(String localIp)` — `.1`–`.254` of the /24 minus `localIp`.
  - `class DiscoveredTv { final String ip; final TvInfo info; }`
  - `Future<List<String>> ssdpSearch(String localIp, {Duration timeout = const Duration(seconds: 2)})` — M-SEARCH `ST: urn:samsung.com:device:RemoteControlReceiver:1` to `239.255.255.250:1900`, collect source IPs whose reply contains "samsung".
  - `Future<List<DiscoveredTv>> discoverTvs(String localIp, {Future<TvInfo?> Function(String ip) probe = _probe, Future<List<String>> Function(String localIp) ssdp = ssdpSearch, int parallel = 64})` — SSDP hits then subnet scan, every candidate checked with `probe` (default `fetchTvInfo` with 0.8 s timeout), deduped by IP, at most `parallel` probes in flight.

- [ ] **Step 1: Failing tests:**
  - `magicPacket('02:AB:CD:EF:12:34')` has length 102, first 6 bytes `0xFF`, bytes 6–11 `[0x02,0xAB,0xCD,0xEF,0x12,0x34]`, repeated 16 times; `'02-ab-cd-ef-12-34'` gives the same; `'xyz'` throws `FormatException`.
  - `sendWake` to a local `RawDatagramSocket` on `127.0.0.1` (pass that as `tvIp`, custom port) receives 102-byte packets.
  - `pickWifiIp([(name: 'rmnet_data0', ipv4: ['10.12.0.5'])])` is null (**Review Focus 1**); `[(name: 'rmnet0', ipv4: ['100.64.1.2']), (name: 'wlan0', ipv4: ['192.168.50.50'])]` → `'192.168.50.50'`; `[(name: 'wlan0', ipv4: ['8.8.8.8'])]` → null.
  - `subnetHosts('192.168.50.42')` has 253 entries, contains `.1` and `.254`, not `.42`.
  - `discoverTvs` with a fake probe that answers only `.36` and `.77`, and a fake ssdp returning `['192.168.50.36']` → exactly two TVs, `.36` once; never more than 64 probes concurrently (counter in the fake).
- [ ] **Step 2: Run** `flutter test test/tv/wake_test.dart test/tv/discovery_test.dart` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(app): wake-on-LAN and TV discovery`.

---

### Task 6: Persistence

**Files:**
- Create: `lib/state/store.dart`
- Test: `test/state/store_test.dart`

**Interfaces — Produces:**
- `class SavedTv { final String ip, name, model; final String? mac, token, fingerprint; String get id => mac ?? ip; SavedTv copyWith({...}); Map<String, dynamic> toJson(); factory SavedTv.fromJson(Map<String, dynamic>); }`
- `enum PadMode { buttons, swipe }`
- `class TvStore { static Future<TvStore> load(); List<SavedTv> get tvs; SavedTv? get selected; Future<void> upsert(SavedTv tv); Future<void> select(String id); Future<void> forgetPairing(String id); PadMode get padMode; Future<void> setPadMode(PadMode m); }` — keys `tvs` (JSON list), `selectedTv`, `padMode`. `upsert` replaces by `id`, and also replaces an entry with the same `mac` whose ip changed. `forgetPairing` clears token and fingerprint.

- [ ] **Step 1: Failing tests** (with `SharedPreferences.setMockInitialValues({})`): round-trip of a full `SavedTv` through a reloaded store; `upsert` with the same mac and a new ip leaves one entry with the new ip and keeps token; `select` persists across reload; `forgetPairing` keeps ip/mac and nulls token and fingerprint; `padMode` defaults to `buttons` and persists `swipe`.
- [ ] **Step 2: Run** `flutter test test/state/store_test.dart` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(app): persist TVs and settings`.

---

### Task 7: Remote controller

**Files:**
- Create: `lib/state/remote_controller.dart`
- Test: `test/state/remote_controller_test.dart`, `test/support/fakes.dart` (`FakeLink implements TvLink`)

**Interfaces:**
- Consumes: Tasks 1–6.
- Produces:
  - `enum StatusKind { connecting, ready, error }`; `class RemoteStatus { final StatusKind kind; final String message; }`
  - `class RemoteController extends ChangeNotifier { RemoteController({required TvStore store, required String deviceName, required TvLink Function(SavedTv tv, void Function(String? token, String fingerprint) onPaired) linkFactory, Future<TvInfo?> Function(String ip) fetchInfo = fetchTvInfo, Future<String?> Function() localIp = localWifiIp, Future<List<DiscoveredTv>> Function(String localIp) discover = discoverTvs, Future<void> Function(String mac, String ip) wake = sendWake, Duration pollInterval = const Duration(seconds: 5)}); }`
  - State: `RemoteStatus get status`, `SavedTv? get tv`, `List<DiscoveredTv> get choices` (non-empty ⇒ UI shows the picker), `PadMode get padMode`.
  - Methods: `Future<void> start()`, `Future<void> key(String key, {bool repeat = false})`, `Future<void> power()`, `Future<void> sendText(String text)`, `Future<({List<TvApp> apps, bool installed})> loadApps()`, `Future<void> launch(TvApp app)`, `Future<void> choose(DiscoveredTv t)`, `Future<void> rescan()`, `Future<bool> addByIp(String ip)`, `Future<void> pairAgain()`, `Future<void> setPadMode(PadMode m)`, `void onPaused()`, `void onResumed()`.

Behaviour (spec: Discovery, Connection lifecycle, Power button):
- `start`: selected TV answers `fetchInfo` → use it (update name/model/mac). Otherwise `localIp()`; null ⇒ error "Connect to the same Wi-Fi as the TV." Else `discover`: match the saved TV by mac, then name, update its ip; none saved and one found ⇒ select it; several ⇒ `choices`; none found and a saved TV exists ⇒ keep it with "TV is off or unreachable"; none at all ⇒ error that says to turn the TV on and check Wi-Fi.
- `key`: invalid key ignored. While `link.isPairing` ⇒ drop and show "Press Allow on the TV". A `repeat: true` key while a send is in flight ⇒ dropped. Errors map to messages: `TvDenied` names `deviceName` and *Settings › General › External Device Manager › Device Connection Manager › Device List*; `TvAllowTimeout` ⇒ nobody pressed Allow, press a button to retry; `TvCertChanged` ⇒ open Settings › Pair again; `TvUnreachable` ⇒ TV off or unreachable.
- `power`: TV info says on ⇒ `KEY_POWER`; else mac known ⇒ `wake`, status "Wake signal sent"; no mac ⇒ "Open the app once while the TV is on so power-on can work."
- Polling every `pollInterval` while resumed: unreachable ⇒ close link, TV-off status; reachable ⇒ ready. `onPaused` cancels the timer and closes the link; `onResumed` restarts polling immediately.
- `onPaired` persists token and fingerprint via `store.upsert`. `pairAgain` ⇒ `forgetPairing`, close link.

- [ ] **Step 1: Failing tests** (fake link/info/discover; `fakeAsync` from `package:fake_async` for timers — add it as a dev dependency):
  - saved TV answers ⇒ `status.kind == ready`, no discovery call.
  - saved TV silent, discovery finds same mac at a new ip ⇒ `tv.ip` updated and persisted.
  - no saved TV, two found ⇒ `choices.length == 2`; `choose` ⇒ selected and persisted, `choices` empty.
  - `localIp` null and no reachable TV ⇒ error message contains "same Wi-Fi" (**Review Focus 1**).
  - link `isPairing` true ⇒ `key('KEY_UP')` not forwarded, message contains "Allow" (**Review Focus 3**).
  - in-flight send + `key('KEY_UP', repeat: true)` ⇒ dropped; non-repeat key while in flight ⇒ sent after.
  - link throws `TvDenied` ⇒ message contains `deviceName` and "Device Connection Manager".
  - TV reachable then `fetchInfo` → null on next poll ⇒ link closed, error status (**Review Focus 2**).
  - `power()` with TV on ⇒ sends `KEY_POWER`; TV off + mac ⇒ `wake(mac, ip)` called; TV off + no mac ⇒ message mentions "while the TV is on".
  - `onPaired('tok9', fp)` ⇒ store has token `tok9` and fingerprint.
  - `onPaused` ⇒ link closed, no polls until `onResumed`.
  - `loadApps` with link returning null ⇒ `defaultApps`, `installed == false`.
- [ ] **Step 2: Run** `flutter test test/state/remote_controller_test.dart` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(app): remote controller`.

---

### Task 8: Remote screen (buttons layout)

**Files:**
- Create: `lib/ui/theme.dart`, `lib/ui/remote_button.dart`, `lib/ui/remote_screen.dart`, `lib/ui/sections.dart` (Apps, Keyboard, Number pad); replace `lib/main.dart`
- Test: `test/ui/remote_button_test.dart`, `test/ui/remote_screen_test.dart`

**Interfaces:**
- Consumes: Task 7 (`RemoteController`).
- Produces:
  - `typedef PressCallback = void Function({bool repeat});`
  - `class RemoteButton extends StatefulWidget { const RemoteButton({required PressCallback onPress, bool repeat = false, required Widget child, String? semanticLabel, Color? color, Color? foreground}); }` — `Listener` on pointer down ⇒ `HapticFeedback.lightImpact()` + `onPress()`; if `repeat`, a timer at 420 ms then every 140 ms calling `onPress(repeat: true)`; stops on pointer up/cancel and in `dispose`.
  - `class RemoteScreen extends StatelessWidget { const RemoteScreen({required RemoteController controller}); }` — layout and keys exactly as the spec's *Features › Remote screen*; header gear icon opens settings (route added in Task 10, use a placeholder `onOpenSettings` callback now).
  - `main.dart`: builds `TvStore`, device name via `device_info_plus` (`AndroidDeviceInfo.model`), `RemoteController` with `TvConnection` factory, a `WidgetsBindingObserver` wiring `onPaused`/`onResumed`, dark `ThemeData` from `theme.dart`.

- [ ] **Step 1: Failing tests:**
  - `RemoteButton(repeat: true)` held for 1000 ms (`tester.startGesture`, `pump` in steps) ⇒ presses = 1 + 1 (at 420) + floor((1000−420)/140) = 6; after `up()`, no further presses over 1 s.
  - pointer **cancel** after 600 ms stops repeating (**Review Focus 4**).
  - `repeat: false` held 1 s ⇒ exactly 1 press.
  - `RemoteScreen` with a fake controller: tapping each labelled key (Up, Down, Left, Right, OK, Back, Home, Exit, Volume up/down, Mute, Info, Guide, Channel up/down, Play, Pause, Stop, Rewind, Fast forward, Source, Settings, Red/Green/Yellow/Blue) forwards the spec's `KEY_*`; opening *Number pad* and tapping `5` forwards `KEY_5`; status message and dot colour reflect `status`.
- [ ] **Step 2: Run** `flutter test test/ui` → FAIL.
- [ ] **Step 3: Implement** (to make `RemoteScreen` testable, depend on a narrow interface the controller implements, e.g. `abstract class RemoteActions` with the methods the screen calls, plus a `Listenable`).
- [ ] **Step 4: Run** → PASS; `flutter analyze` → no issues.
- [ ] **Step 5: Commit** `feat(app): remote screen`.

---

### Task 9: Swipe pad

**Files:**
- Create: `lib/ui/swipe_pad.dart`
- Modify: `lib/ui/remote_screen.dart` (Buttons/Swipe toggle beside the D-pad, wired to `padMode`/`setPadMode`)
- Test: `test/ui/swipe_pad_test.dart`

**Interfaces — Produces:** `class SwipePad extends StatefulWidget { const SwipePad({required void Function(String key, {bool repeat}) onKey}); }` — direction by dominant axis once movement ≥ 30 logical px; tap (< 30 px, released) ⇒ `KEY_ENTER`; after a swipe registers, keeping the finger down repeats the same key at 420/140 ms; lift or cancel stops; `HapticFeedback.selectionClick()` per key sent; one swipe = one key (re-arm only after the finger returns to rest or lifts — builder's call, documented in a comment).

- [ ] **Step 1: Failing tests:** drag (0,−80) ⇒ `KEY_UP` once; (60,10) ⇒ `KEY_RIGHT`; (−10,−5) then release ⇒ `KEY_ENTER`; drag (0,80) and hold 650 ms ⇒ `KEY_DOWN` ×3 (at 0, 420, 560 ms); release ⇒ no more; toggle on `RemoteScreen` swaps the D-pad for `SwipePad` and calls `setPadMode(PadMode.swipe)`.
- [ ] **Step 2: Run** `flutter test test/ui/swipe_pad_test.dart` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(app): swipe pad`.

---

### Task 10: Settings screen and TV picker

**Files:**
- Create: `lib/ui/settings_screen.dart`, `lib/ui/tv_picker.dart`
- Modify: `lib/ui/remote_screen.dart` (gear opens settings; show `TvPicker` when `choices` is non-empty)
- Test: `test/ui/settings_screen_test.dart`

**Interfaces — Produces:** `SettingsScreen({required RemoteController controller, required String appVersion})` — list of known/discovered TVs (tap ⇒ `choose`), "Scan again" ⇒ `rescan`, "Add by IP" dialog ⇒ `addByIp` (validate dotted IPv4; on `false` show "No Samsung TV answered at that address"), "Pair again" ⇒ `pairAgain`, version text `Version <appVersion>` from `package_info_plus` (`version+buildNumber`). `TvPicker` lists `choices` by name and IP.

- [ ] **Step 1: Failing tests:** version text shown; "Add by IP" rejects `192.168.1` without calling `addByIp`; accepts `192.168.50.36` and calls it; "Pair again" calls `pairAgain`; with two `choices`, `RemoteScreen` shows both names and tapping one calls `choose`.
- [ ] **Step 2: Run** `flutter test test/ui/settings_screen_test.dart` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat(app): settings and TV picker`.

---

### Task 11: Hardware volume keys (Android)

**Files:**
- Create: `lib/ui/volume_keys.dart`
- Modify: `lib/ui/remote_screen.dart`; possibly `android/app/src/main/kotlin/com/tvremote/app/MainActivity.kt`
- Test: `test/ui/volume_keys_test.dart`

**Interfaces — Produces:** `class VolumeKeys extends StatelessWidget { const VolumeKeys({required void Function(String key) onKey, required Widget child}); }` — wraps the screen in a `Focus(autofocus: true, onKeyEvent: ...)`: `LogicalKeyboardKey.audioVolumeUp` key-down/repeat ⇒ `KEY_VOLUP`, `audioVolumeDown` ⇒ `KEY_VOLDOWN`, returns `KeyEventResult.handled`; only active when `Platform.isAndroid` (inject a `bool enabled` for tests).

- [ ] **Step 1: Failing test:** `tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeUp)` ⇒ `KEY_VOLUP`; key repeat event ⇒ another `KEY_VOLUP`; `enabled: false` ⇒ nothing.
- [ ] **Step 2: Run** `flutter test test/ui/volume_keys_test.dart` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Verify on a device or emulator** (`flutter run`, then `adb shell input keyevent KEYCODE_VOLUME_UP`, check `flutter logs` for the forwarded key and that the phone's volume panel does not appear). If Flutter does not receive the event or the system still changes volume, override `dispatchKeyEvent` in `MainActivity.kt` for `KEYCODE_VOLUME_UP/DOWN` while the activity is resumed, forward over `MethodChannel('tvremote/volume_keys')`, return `true`; `VolumeKeys` then listens on that channel instead.
- [ ] **Step 6: Commit** `feat(app): phone volume buttons control the TV`.

---

### Task 12: Icon, release signing, APK, docs

**Files:**
- Create: `app/android/key.properties` (untracked), keystore at `C:\Users\you\.android-keys\tvremote.jks` (outside the repo), `app/README.md`
- Modify: `app/android/app/build.gradle.kts` (release `signingConfig` from `key.properties`), launcher icons, `TVRemote/CLAUDE.md` (pointer to `app/`)

- [ ] **Step 1: Icon:** render the web remote's icon (rounded square `#1c1e22`, circle `#2a2d33` r=150/512, inner circle `#3ddc97` r=62/512) as adaptive-icon foreground/background PNGs into `android/app/src/main/res/mipmap-*` (or vector drawable); `flutter build apk --debug` succeeds.
- [ ] **Step 2: Keystore:** `"C:\Program Files\Android\Android Studio\jbr\bin\keytool" -genkeypair -v -keystore C:\Users\you\.android-keys\tvremote.jks -alias tvremote -keyalg RSA -keysize 2048 -validity 10000`; ask the user for the passwords (never invent or store them in the repo); write `android/key.properties` (`storePassword`, `keyPassword`, `keyAlias`, `storeFile`). Confirm `git status` does not list it.
- [ ] **Step 3: Release config:** `signingConfigs.release` reads `key.properties`; `buildTypes.release.signingConfig` uses it; fail the release build with a clear message if `key.properties` is missing.
- [ ] **Step 4: Build:** `flutter build apk --release` → `build\app\outputs\flutter-apk\app-release.apk`; `"%ANDROID_HOME%\build-tools\36.0.0\apksigner" verify --print-certs` shows the `tvremote` cert; `aapt2 dump badging` (or `apkanalyzer`) shows package `com.tvremote.app`, label `TV Remote`, permissions INTERNET and ACCESS_NETWORK_STATE.
- [ ] **Step 5: Docs:** `app/README.md` — build command, where the keystore lives and that losing it forces every family phone to uninstall and re-pair, how to bump `version` in `pubspec.yaml` before each release. `TVRemote/CLAUDE.md`: add a short "Phone app" section pointing at `app/` and its README.
- [ ] **Step 6: Full verification:** `flutter analyze` → no issues; `flutter test` → all pass.
- [ ] **Step 7: Commit** `build(app): release signing, icon, docs`.
- [ ] **Step 8: Manual test on the real TV with the user** (APK install or `flutter run` over USB/wireless adb on their phone): first launch finds the Q60 at `192.168.50.36`; Allow prompt shows `TV Remote (<model>)`; every button; hold repeats; swipe pad incl. swipe-and-hold; phone volume keys; Apps list and launch; Keyboard into YouTube search; Number pad; TV off via power; power-on (record whether Wake-on-LAN works on this TV; the user said this can be checked later); Settings: Pair again, version shown. Report results to the user, failures with exact symptoms.
