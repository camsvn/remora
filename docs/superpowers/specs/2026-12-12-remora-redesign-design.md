# Remora: the web remote's redesign in the phone app

Date: 2026-12-12. Status: the scope was approved by the user ("yes that matches, go ahead"); this document is awaiting their approval.

## Intent

The web remote (`web/samsung_remote.py`) was redesigned and tuned on the real TV over the past day. Remora (`app/`), the standalone Flutter app the family phones will use, still has the old layout: a grid of buttons, a round D-pad and fold-out sections. The user wants "the best of all the features" from the web remote in Remora, so the family gets the same remote with no laptop.

Success looks like this: Remora looks and behaves like the web remote as it stands now, and it keeps what only Remora can do. It installs over the current APK with every phone's pairing intact.

## Authorities

What the web remote does is the reference for look and behaviour. Remora matches it unless this document says otherwise:

- `docs/superpowers/specs/2026-12-12-web-remote-redesign-design.md`: layout, states, gestures, typing, apps and volume.
- `docs/superpowers/specs/2026-12-12-web-remote-liquid-glass-design.md`: liquid glass, and More keeping Back, Home and Play.
- The web page as committed on this branch (`HTML` and `Hub` in `web/samsung_remote.py`). Where the specs and the page differ, the page wins: it holds the later decisions, which are listed below.

Later decisions that are in the page but not in the redesign spec:

- **Bottom tabs:** they are named Keyboard, Keypad and More.
- **Keyboard sheet:** it has no delete or search button. The phone keyboard's backspace and Enter do both jobs.
- **Long press:** it is on (`LONG_PRESS = True`, checked on the Q60). A quick tap sends one Click and never starts the repeat. A hold sends Press, then Release.
- **Haptics:** one buzz per press, never one per repeat.
- **Volume:**
  - The number shown is the TV's own level. It is read right after every volume or mute key, never counted from taps.
  - A drag across the middle never mutes; only a tap mutes.
- **Add app panel:** a one-line hint, with the result shown in the hint's place.
- **Power:** a second tap while a power call is running is ignored.
- **Orientation:** portrait only. Remora already locks this.

## Goals

- Port the web remote's single screen to Flutter. It has:
  - a header (TV name, status line with a dot, power);
  - the app row (brand tiles, open-app ring and tint, + tile, long-press to remove);
  - the touchpad and Buttons modes with their toggle;
  - glass Back, Home and Play;
  - the volume bar with the TV's level;
  - the bottom tabs Keyboard, Keypad and More;
  - the Add app panel;
  - the frosted Keyboard and Keypad sheets;
  - the state cards;
  - liquid glass;
  - the More layout that keeps Back, Home and Play.
- Port the web `Hub`'s behaviour into the app, which has no laptop. This covers:
  - the state rules;
  - the power rules;
  - pairing results;
  - releasing held keys;
  - live typing and the TV keyboard events, which open the Keyboard sheet automatically;
  - open-app detection;
  - the volume level;
  - added apps.
- Fix app launching for the Q60. Launch with `POST http://<tv>:8001/api/v2/applications/<id>`, and check an ID with `GET` on the same URL. Stop sending `ed.apps.launch` and `ed.installedApp.get`, which the Q60 ignores. See the CLAUDE.md protocol notes.
- Keep Remora's own features:
  - the phone's volume buttons control the TV;
  - the Settings screen (TV list, Scan again, Add by IP, Pair again, version);
  - more than one TV;
  - discovery;
  - certificate pinning;
  - the pairing name "Remora (<phone model>)".

## Non-goals

- The "Laptop not responding" state. Remora has no laptop.
- Sharing added apps between phones. Each phone keeps its own list.
- iOS builds, OTA updates, and TVs other than the household Q60 (unchanged from the Remora spec).
- Changes to the web remote.

## Anti-goals (failure even if it works)

- **A broken install.** A new APK that won't install over the old one, or one that loses pairing on update. The app ID, the signing key and the stored pairing format stay the same; new stored fields are additive.
- **Silent failures.** A press that silently does nothing: every failure shows a plain reason, as the web remote does.
- **Lag.** Press lag, or janky glass. Blur is used only on the two sheets, as on the web.
- **Keyboard reflow.** The remote reflowing or jumping when the phone keyboard opens or closes (the web remote's known issue).

## Approaches considered

| | Approach | Trade-off | Outcome |
|---|---|---|---|
| A | **Rebuild the design in Flutter widgets; move the Hub's logic into the app's controller** | The most work, but it is native: real haptics, the phone's volume keys, and full control of the keyboard, so no keyboard jump. It builds on Remora's tested connection, discovery and storage. | **Chosen.** The user handed over the how ("go ahead"). |
| B | Show the web page inside a WebView, with a JavaScript bridge to Dart for the TV | One UI to maintain, but it carries the browser's keyboard behaviour (the jump), bridge latency on every press, and an HTTP layer faked inside the app. | Rejected: it gives up the main reason for a native app. |
| C | Restyle Remora's current screen only | Cheap, but it misses the layout, states and behaviour the user wants. | Rejected: not what was asked. |

## Design

### TV layer (`lib/tv/`)

- **Keys:** `keyCommand(key, {cmd = 'Click'})`, with `cmd` being Click, Press or Release.
- **Typing:**
  - `textCommand(text)` sends SendInputString with the whole text (the web's `TYPE_MODE = "replace"`).
  - `textEndCommand()` sends SendInputEnd on its own, when the Keyboard sheet closes or on search, as on the web.
- **Keyboard events:** `parseImeEvent(msg)` reads `ms.remote.imeStart`, `imeUpdate` and `imeEnd`. The link exposes the TV's messages as a stream, so the controller can follow the TV's keyboard. Today they are dropped after the handshake.
- **REST on :8001:**
  - `launchApp(id)` sends POST and treats `true` or a 200 as success.
  - `appInfo(id)` sends GET and returns `{running, visible}`, or null on a 404.
  - Both go through the existing info fetcher, with timeouts.
  - The TV answers these calls one at a time, about 1.4 s each.
- **Volume:** UPnP RenderingControl on :9197, the same requests as the web `TV._upnp`: `getVolume`, `getMute` and `setVolume(n)`.
- **Removed:**
  - `launchCommand`, `installedAppsRequest`, `parseInstalledApps`;
  - `TvLink.installedApps`;
  - `defaultApps`, replaced by the web's built-in list: Netflix, Hotstar (no ID yet, shown dimmed), Prime Video, Stremio, YouTube, with the same IDs.

### Controller (`lib/state/`)

`RemoteController` takes on the web `Hub`'s rules, with injectable time so tests can drive it.

**States**, with the same names and the same cards and copy as the web:

| State | When |
|---|---|
| start | first check not done |
| on | paired and the TV reports on |
| pairing | Allow prompt up |
| pair-timeout | nobody pressed Allow |
| denied | the TV blocked this phone |
| off | the TV reports standby or doesn't answer, and the MAC is known |
| waking | Wake-on-LAN sent, up to 20 s |
| unreachable | no answer and no way to wake |

Two additions:
- **Certificate changed:** Remora's existing pinning error becomes a card, "This TV's identity changed", with **Pair again**.
- **No TV:** shown until a TV is found or chosen. It opens Settings.
- **No Wi-Fi** (the builder's call, after the builder check): the phone isn't on a local network, so Wake-on-LAN can't arrive.
  - It shows Remora's existing message, "Connect to the same Wi-Fi as the TV", with no action.
  - Power is ignored while it shows.
  - It takes priority over off and unreachable, which on a laptop-less phone would mislead: "Tap the green power button" would then spend 20 s waking for nothing.

**Polling:**
- The TV is checked every 2 s while the app is in front, and the open app is scanned while the phone is being used. These mirror the web's `/api/status` and its scan loop.
- When the app goes to the background, polling stops and any held key is released.

**Power:**
- The current Remora rules stay.
- The power button is green when the state is off.
- Taps are ignored while waking.

**Held keys:**
- Press is recorded.
- Release is sent when the finger lifts.
- Anything still held after 8 s is released.
- Held keys are released when the link drops or the app pauses.

**Typing:**
- One send is in flight at a time, and the latest text wins (as on the web).
- `text_end` is sent when the sheet closes, and before Enter on search.

**Keyboard pop-up:**
- When the TV shows its keyboard (`imeStart`), the Keyboard sheet opens by itself.
- It shows the "Tap to type" placeholder and does not grab focus.
- It closes by itself on `imeEnd` if nothing was typed.
- There is only one phone per app, so the web's "which phone" check reduces to "the app is in front".

**Open app:**
- Each built-in and added app with an ID is checked with `appInfo`.
- `visible` marks the app as open, which drives the ring, the touchpad tint and the glow.
- It is cleared when the TV is off.

**Volume:**
- Support is detected on connect and retried every 30 s while missing.
- The level is read after each volume or mute key.
- A drag on the volume bar sets the level, throttled to 150 ms.
- When the level is unknown, the bar shows "Volume" and the drag is off.

**Added apps:**
- They are stored on the `SavedTv`, in a new optional `apps` list, so they are per TV and per phone.
- An ID is checked with `appInfo` before it is added (404 gives "The TV doesn't have that app").
- Long-press removes an app.

### Screen (`lib/ui/`)

- **Layout:** the same layout, sizes and copy as the web page at a 390 × 844 phone, including the compact rules for short screens (640 px or less).
- **Header:** the TV name and status line, power, and a small gear for Settings (new: the web has no Settings).
- **Touchpad:**
  - Same thresholds: SWIPE 28, STEP 56, HOLD 420 and a 10 px slop.
  - A hold uses Press/Release.
  - Tap = OK.
  - Remora's existing swipe pad is reworked to these rules rather than kept beside them.
- **Buttons mode:**
  - The round pad sizes itself to its space, as on the web.
  - The touchpad/Buttons toggle sits in the box's corner.
  - The choice is remembered (the existing `padMode`).
- **Liquid glass:**
  - The glow is the open app's colour (neutral grey on the home screen) behind the lower controls, at about 42% strength, blurred.
  - Keys are a translucent gradient with a bright top edge and a soft shadow.
  - There is no backdrop blur on the keys.
  - The sheets use a real `BackdropFilter`.
- **More:**
  - It opens above Back, Home and Play, which stay on screen and are the same widgets.
  - The touchpad gets shorter, and the volume bar steps aside.
- **Sheets:**
  - The Keyboard sheet sits on the phone keyboard using the keyboard inset. The remote behind it never resizes.
  - **Add app** opens as a third frosted sheet with the same content as the web panel (hint or result line, ID field, Cancel, Check and add). It sits on the keyboard the same way.
    - This is the builder's call, after the builder check.
    - The web panel lives in the bottom area, where the keyboard would cover it. The web only gets away with this by compacting the whole page, which is the reflow this design rules out.
    - Long-press to remove uses the same sheet in its "Remove X from the app row?" form, without the field.
  - The Keypad sheet shows the number display and 1–9, Prev, 0 and List.
  - Tapping outside a sheet, or its down arrow, closes it.
- **Phone volume buttons:** they keep working on every screen except Settings. The shown level follows the TV.
- **Haptics:** Flutter `HapticFeedback`, with light for ticks, medium for taps and heavy for power and adding an app, matching the web's levels. One buzz per press.

### Storage and release

- `SavedTv` gains an optional `apps` field, a list of `{name, appId}`. Older saves load with an empty list.
- `pubspec` version: `1.1.0+2`.
- Same app ID and keystore, so it installs over the current APK and keeps pairing.

## Testing

- **Controller unit tests** use a fake link, fake REST/UPnP servers and a fake clock. They cover every state and card, the power rules, Press/Release, release after 8 s and on pause, typing, the keyboard pop-up, the open-app scan, volume detection and follow, add and remove, and loading an old save.
- **Widget tests:**
  - each panel and sheet;
  - tap vs. hold on − and +;
  - a volume drag that doesn't mute;
  - More keeping Back, Home and Play;
  - the Add app and Keyboard sheets with a keyboard inset, with no overlap at 360 × 640, 390 × 844 and 412 × 915, and the remote behind them unchanged in size.
  - the No Wi-Fi card ignoring power.
- **Real TV:** a manual check with the user on their phone at the end.

## Left to the builder

- Widget structure and file split inside `lib/ui/`.
- How state flows: keep `ChangeNotifier` and `RemoteActions`.
- Animation curves.
- Exact glass values within the web's look.
- The fake servers' shape.
- Whether the swipe pad and D-pad widgets are reworked or replaced.
