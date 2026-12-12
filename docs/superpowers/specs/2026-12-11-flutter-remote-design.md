# Flutter TV Remote: Design

Date: 2026-12-11 · Status: draft, awaiting approval

## Intent

The current remote (`samsung_remote.py`) works, but every button press goes phone → laptop → TV, so it only works while the laptop is on and running the server. The user wants a **standalone phone app** that talks to the TV directly, installable on **family members' phones**. The laptop script stays as it is; the app lives next to it.

Success: a family member opens the app, it finds the TV, and every button responds instantly, with no laptop and no setup beyond pressing **Allow** on the TV once.

## Goals

- Android app (APK, sideloaded) that controls the household Samsung Tizen TV directly over Wi-Fi.
- Feature parity with the web remote (see *Features*), same dark look and layout.
- Finds the TV by itself on any home network, including ones where SSDP returns nothing.
- Code kept platform-neutral so an iOS build later is mostly a rebuild.

## Non-goals (this version)

- OTA updates. Updates ship as a new APK sent to family. (Shorebird can add OTA to Flutter later without a rewrite.)
- Play Store listing.
- Testing on iPhone / producing an iOS build.
- Non-Samsung TVs, voice control.

## Anti-goals (failure even if it "works")

- A press that silently does nothing. Every failure must show a plain-language reason in the status line (TV off, not paired, wrong Wi-Fi, access denied + where to fix it on the TV).
- Noticeable lag on button presses (the connection is kept open, not re-established per press).
- A new APK that won't install over the old one (see *Signing*): family members would have to uninstall, losing pairing.
- Anything that needs the laptop.

## Approaches considered

| | Approach | Trade-off | Outcome |
|---|---|---|---|
| A | **Flutter** | Everything (TLS with the TV's cert, UDP discovery and Wake-on-LAN) is doable in pure Dart; iOS later is a rebuild. New language for the user; ~2 GB SDK install. OTA only via Shorebird. | **Chosen** by the user |
| B | Expo / React Native + custom native module | Familiar React/TS and OTA out of the box, but the TV connection and UDP need a Kotlin module now and a Swift one for iOS; native changes still need a reinstall. | Rejected: most work, and its main advantage (OTA) is optional to the user |
| C | Expo + community libs only (`react-native-tcp-socket` + hand-written WebSocket framing, `react-native-udp`) | No own native code, but a hand-rolled protocol layer on two third-party native libs. | Dropped: fragile |

## Decided by the user

- Flutter. Android only for now; iOS later "is better if it works".
- Family phones get the app as an APK sent by the user; OTA is nice-to-have, not required.
- The web remote's look and layout are liked: keep them.
- Approved additions: phone volume buttons control TV volume, settings screen, multi-TV support, swipe pad with haptics (below).

## Features

**Remote screen** (one screen, portrait, mirrors the web remote's `HTML` in `samsung_remote.py`):

- Header: status dot (green = ready, red = error, grey = connecting), TV name, status message.
- Row: Power, Source (`KEY_SOURCE`), Settings (`KEY_MENU`).
- Circular D-pad: Up/Down/Left/Right (hold-to-repeat), OK (`KEY_ENTER`).
- Row: Back (`KEY_RETURN`), Home (`KEY_HOME`), Exit (`KEY_EXIT`).
- Volume rocker (`KEY_VOLUP`/`KEY_VOLDOWN`, hold-to-repeat), middle column Mute/Info/Guide, Channel rocker (`KEY_CHUP`/`KEY_CHDOWN`, hold-to-repeat).
- Media: `KEY_REWIND`, `KEY_PLAY`, `KEY_PAUSE`, `KEY_STOP`, `KEY_FF`.
- Colour keys: `KEY_RED`, `KEY_GREEN`, `KEY_YELLOW`, `KEY_CYAN`.
- Collapsible sections: **Apps** (installed list fetched from the TV on first open, sorted by name; fallback to the four default apps from the script with a hint), **Keyboard** (text field + Send; hint that the TV must show its on-screen keyboard), **Number pad** (1–9, 0, Prev = `KEY_PRECH`, List = `KEY_CH_LIST`).
- Hold-to-repeat: first send on press, repeat starts after 420 ms, then every 140 ms, stops on release/cancel.
- Light haptic on every press (`HapticFeedback`).
- Phone hardware volume keys send `KEY_VOLUP`/`KEY_VOLDOWN` while the app is in the foreground, and do not change the phone's own volume.

**Swipe pad** (user asked for it, with haptics): a toggle beside the D-pad switches between **Buttons** (the circular D-pad) and **Swipe** (a rounded touch area of the same size). The choice is remembered.
- Swipe in a direction → that arrow key (dominant axis decides; ignore movements under ~30 px).
- Tap → `KEY_ENTER`.
- Swipe and keep the finger down → repeats that arrow with the same 420 ms / 140 ms timing as hold-to-repeat; lifting stops it.
- A haptic tick for every key sent, so repeats are felt one by one.
- Exact thresholds and visuals are the builder's call; it should feel like a trackpad, not a button.

**Power button:** if the TV reports on → send `KEY_POWER`; if off/unreachable → Wake-on-LAN using the stored MAC. If no MAC is stored, tell the user to open the app once while the TV is on.

**Settings screen** (gear icon in the header):
- List of discovered TVs; tap to select. "Scan again" button. "Add by IP" for networks where scanning fails.
- "Pair again": forget this TV's token and reconnect (shows the Allow prompt).
- App version (`version` from `pubspec.yaml`) so the user can tell whose phone is out of date.

**Multi-TV:** discovery collects *all* TVs found. Exactly one → selected automatically, no picker shown. Several → picker on first launch; choice remembered.

## TV protocol (verified against the user's TV, QA55Q60TAKXXL at 192.168.50.36)

Port the logic in `samsung_remote.py` (class `TV`, `discover_tv`, `probe_tv`, `scan_subnet`); it works against this TV today.

- **Info / power state:** `GET http://<tv>:8001/api/v2/` → JSON; `device.name`, `device.modelName`, `device.PowerState` (`"on"` or standby value), `device.wifiMac`. Only answers while the TV is on. Store `wifiMac` whenever seen.
- **Control channel:** `wss://<tv>:8002/api/v2/channels/samsung.remote.control?name=<base64("Phone Remote")>&token=<token>` (omit `token` until there is one).
  - On connect, read messages until one of: `ms.channel.connect` (success; `data.token` if present → store it), `ms.channel.unauthorized` (denied → message pointing at *Settings › General › External Device Manager › Device Connection Manager › Device List*), `ms.channel.timeOut` (nobody pressed Allow). The first connect blocks up to ~30 s while the TV shows Allow.
  - Key: `{"method":"ms.remote.control","params":{"Cmd":"Click","DataOfCmd":"KEY_X","Option":"false","TypeOfRemote":"SendRemoteKey"}}`
  - Text: `{"method":"ms.remote.control","params":{"Cmd":<base64 utf-8 text>,"DataOfCmd":"base64","TypeOfRemote":"SendInputString"}}` then `{"method":"ms.remote.control","params":{"TypeOfRemote":"SendInputEnd"}}`
  - Launch app: `{"method":"ms.channel.emit","params":{"event":"ed.apps.launch","to":"host","data":{"appId":<id>,"action_type":"DEEP_LINK"|"NATIVE_LAUNCH"}}}`
  - Installed apps: emit `ed.installedApp.get` to `host`; reply event `ed.installedApp.get` with `data.data[]` (`name`, `appId`, `app_type`; `app_type == 2` → `DEEP_LINK`, else `NATIVE_LAUNCH`). Wait up to 5 s.
- **TLS certificate:** the TV presents `CN=SmartViewSDK`, issued by `CN=SmartViewSDK Root Ceritificate Authority` (sic), SAN `IP:127.0.0.1`. Normal validation fails (self-signed chain *and* IP mismatch). Policy (my call, so other Samsung models with a different issuer still work): accept a bad certificate **only** for the selected TV's IP on port 8002; on the first successful pairing, store the certificate's SHA-256 fingerprint with that TV and from then on accept only that fingerprint (trust on first use). A mismatch later → plain-language error offering "Pair again". (Dart: `HttpClient.badCertificateCallback` passed to `WebSocket.connect(customClient:)`.)
- **Wake-on-LAN:** UDP magic packet (6×`0xFF` + MAC×16) to `255.255.255.255:9` and `<tv>:9`, sent 3 times. Requires *Power On with Mobile* enabled on the TV. The TV reports `networkType: wireless`, so `wifiMac` is the right address. **Not yet confirmed that a wake actually turns this TV on:** test it on the real TV early (with the laptop script or the first app build); if it fails, power-on shows "Turn the TV on with its remote" instead.
- **Each phone pairs separately**, with its own token. Name sent to the TV (my call): `TV Remote (<phone model>)`, e.g. `TV Remote (Pixel 7)`, so each family phone is a separate, recognisable entry in the TV's Device Connection Manager list. The access-denied message names that exact entry.
- The TV also advertises `remote_touchPad: true` in `isSupport`, relevant only if the swipe pad is added.

## Discovery

Order (mirrors `find_tv` in the script): stored TV IP if it still answers `:8001/api/v2/` → SSDP M-SEARCH (`ST: urn:samsung.com:device:RemoteControlReceiver:1`) → probe every host on the phone's /24 at `:8001/api/v2/` (response body contains "samsung"), ~64 in parallel, 0.8 s timeout each.

On the user's network **SSDP returned nothing** from the PC and the subnet scan found the TV. Treat the scan as the path that actually works; SSDP is a bonus. Get the phone's Wi-Fi IPv4 from `dart:io` `NetworkInterface.list()`, preferring the `wlan` interface on a private range.

If the stored IP stops answering (router handed out a new address), rediscover and match by stored MAC or name, then update the stored IP. If nothing answers, keep the stored IP (TV may simply be off; power-on still works through the broadcast).

## Connection lifecycle

- Connect lazily on the first command; keep the socket open while the app is in the foreground.
- On send failure: drop the socket, reconnect once, resend; on second failure, show the error.
- Close the socket when the app goes to the background; refresh power status (`:8001`) on resume and every ~5 s while in the foreground, to drive the status dot.
- Serialise sends (one in flight at a time), as the script does with its lock; key repeats must not queue up behind a slow send. Drop a repeat if the previous one hasn't been sent.

## Persistence

`shared_preferences`, keyed per TV: IP, name, model, MAC, token, certificate fingerprint; plus the selected TV and the Buttons/Swipe choice. Nothing else is stored.

## Android specifics

- Release manifest needs `android.permission.INTERNET` (Flutter only adds it to debug) and `ACCESS_NETWORK_STATE`.
- `dart:io` sockets bypass Android's cleartext-HTTP policy, so `http://<tv>:8001` needs no network-security config.
- **Signing:** create one release keystore and sign every APK with it, so new APKs install over old ones and family keep their pairing. The keystore and its passwords stay out of version control; document where it is kept and that losing it means everyone reinstalls.
- Application ID: `com.tvremote.app` (my call; changing it later counts as a different app).
- App name on the home screen: "TV Remote"; icon reuses the web remote's `ICON` SVG design.

## iOS readiness (not built now)

Keep platform-specific code behind `Platform.isAndroid` (hardware volume keys). Note for later: iOS needs `NSLocalNetworkUsageDescription`; SSDP multicast needs Apple's multicast entitlement, but the subnet scan works without it.

## Project layout and tooling

- Flutter project at `TVRemote/app/`. The laptop script and its `CLAUDE.md` stay unchanged except for a pointer to the app.
- Toolchain: install Flutter stable; use Android Studio's bundled JDK 17 (`C:\Program Files\Android\Android Studio\jbr`, via `flutter config --jdk-dir`) because the system `JAVA_HOME` is JDK 11. Android SDK is already at `%LOCALAPPDATA%\Android\Sdk`.
- `TVRemote` is not a git repo yet: initialise one (my call), with `.gitignore` covering `samsung_remote.json`, the keystore and `key.properties`.
- Build output: `flutter build apk --release` → a single APK to send to family.

## Testing

- Unit tests against local fakes in `dart:io`: a fake `:8001` HTTP server (info, power state); a fake TLS WebSocket server with a self-signed `SmartViewSDK`-issuer cert (connect/unauthorized/timeOut flows, token capture, key/text/launch/installed-apps payloads); WoL packet bytes; subnet-scan host list from a given IP.
- Cert policy test: a cert from a different issuer or a different host is rejected.
- Widget tests: hold-to-repeat timing and stop-on-release; swipe pad (direction from a drag, tap = OK, swipe-and-hold repeats and stops on lift); status line for each error kind.
- Manual on the real TV with the user's Android phone (adb or APK install): pairing, every button, swipe pad feel, apps, keyboard, power off → power on.

## Calls made without the user (check these)

- Certificate trust-on-first-use instead of an issuer check (so other Samsung models work).
- Per-phone name shown on the TV: `TV Remote (<phone model>)`.
- Application ID `com.tvremote.app`; git initialised in `TVRemote`.

## Left to the builder

State management approach, widget structure, file layout inside `lib/`, package choices beyond `shared_preferences`, exact copy of error messages (plain language, says what to do).

## Answers from the user (after review)

- **TV scope:** only the household Q60 is a priority now; other TVs/homes later. Test against this TV only. The trust-on-first-use certificate policy keeps other models possible without a rework; no `ws://:8001` fallback for 2016–17 models in this version.
- **Phones:** all family phones run a recent Android (current or one to two generations back). Flutter's default minimum Android version is fine; no pinning needed.
- **Power-on:** not tested yet; the user will come back to it. Build it as specified and include it in manual testing.
- **Swipe pad: in this version**, with haptics (spec below).
