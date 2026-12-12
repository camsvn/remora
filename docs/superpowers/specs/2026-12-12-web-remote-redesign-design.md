# Web remote redesign

The page that `web/samsung_remote.py` serves to phones gets a new layout and feel. This doc covers the page, the server changes it needs, and the TV behaviour it depends on. Remora (the Flutter app) gets the same design later, as a separate piece of work.

The approved mockup is `assets/2026-12-12-web-remote-mockup.html`. The phone in it is the target for layout, spacing, colours and motion. Everything on the right of it, and the TV picture, exists only in the mockup.

## Why

The remote works, but it is a long scroll of every button the TV has, and the user wants a remote that feels good to use from the couch. Three problems came up in use:

- You have to look down and hunt for buttons.
- Typing goes nowhere in apps like YouTube, and is a send-then-hope box elsewhere.
- Apps, numbers and rare keys sit in fold-outs under everything else.

Success is a remote the family reaches for instead of the TV's own: eyes stay on the TV, nothing jumps around, and it says plainly what's going on (TV off, pairing, can't connect).

## Goals

- One screen, no page scrolling, no tabs. The touchpad (or the round buttons) is always visible.
- A touchpad you can use without looking: swipe to move, tap for OK, longer swipe for more steps, swipe and hold to keep going.
- Long presses that behave like the physical remote, if the TV supports them (see "TV tests").
- Apps one tap away, and room for more apps than today, including adding one from the phone.
- Live typing into the TV's own keyboard, and the phone keyboard opening by itself when the TV's keyboard opens, if the TV supports it.
- Clear, calm handling of every state: first pairing, TV off, turning on, TV unreachable, laptop not responding.
- Smooth motion, haptics on Android, accessible to screen readers and keyboard users.

## Non-goals

- Remora (Flutter). It will follow this design later.
- Typing into YouTube's, Netflix's or Prime's own in-app keyboards. They ignore the text API; only Samsung's own keyboard (Smart Hub search, browser, sign-in boxes) accepts typed text.
- Keeping the phone screen awake. The Wake Lock API needs https, and the page is plain http on the LAN.
- Haptics on iPhone: Safari does not allow `navigator.vibrate`.
- Hotstar: its app ID is still unknown. It stays greyed out until someone finds the ID (see `docs/tv-app-ids.md`).

## Anti-goals: it has failed if

- Layout shifts under the thumb: switching touchpad/buttons, or opening numbers or more keys, moves or resizes the pad.
- A scroll or a swipe on the app row sends a key or opens an app.
- A key stays held down on the TV after the finger has lifted.
- A second tap on power while the TV is waking turns it back off.
- The page grows a build step, a framework or new Python dependencies.

## Constraints

From `CLAUDE.md`, all still binding:

- One file: the page, manifest and icon stay string constants inside `web/samsung_remote.py`. It runs with `uv run`, and its dependencies stay `websocket-client` and `segno`.
- The front end is vanilla JS with no build step.
- Any device on the Wi-Fi can call the endpoints, so each one validates its input strictly, as `/api/key` does today.
- App names from the TV are rendered through `esc()`.
- `samsung_remote.json` holds the TV token and is a credential.

From the TV (Q60, 2019), learned this week:

- It ignores every WebSocket `ms.channel.emit` event: launch, installed-apps and eden-apps all get no reply.
- Apps launch with `POST http://<tv>:8001/api/v2/applications/<id>` (about 3 s).
- `GET` on the same URL answers 200 with `{"name", "running", "visible"}` if the app is installed, 404 if not. It takes about 1.4 s, and the TV answers these requests one at a time.
- Keys and text over the WebSocket (`ms.remote.control`) work.

## Approaches considered

Shown to the user as live mockups.

| Approach | What it was | Outcome |
|---|---|---|
| A. Touchpad | Most of the screen is a swipe/tap surface; the rest is behind three chips | The pad was liked; on its own it pushed source, channels and colour keys too far away |
| B. Four tabs | Remote, Apps, Type, 123 as tabs; today's buttons without scrolling | Tidy but still look-down-and-hunt; tabs took the pad away exactly when typing or entering numbers |
| C. Follows the TV | The layout reshapes to what's playing | Rejected: the TV reports app changes 5–7 s late, and a layout that changes under the thumb feels unreliable |
| **Chosen: one screen** | A's touchpad + B's switchable round buttons; Type, Numbers and More come up over the bottom while the pad stays; apps as a top row; C survives only as "what's open" tinting | Approved after five rounds of iteration |

## The design

### Layout (top to bottom, one screen)

1. **Header.** TV name, a one-line status (e.g. "Netflix is open", "Home screen", "Turning on…") with a coloured dot, and the power button on the right.
2. **App row.** Icons with short labels; scrolls sideways with snap and a fade on the right edge. The open app gets a ring. Order: the `APPS` list, then apps added from the phone, then a **+** tile. Hotstar shows greyed out ("not set up yet").
3. **Control box.** It holds either the touchpad or the round buttons (D-pad with OK) in exactly the same box; switching crossfades. The switch is two small stacked icons in the box's top-right corner, clear of the round buttons in both modes. The choice is remembered per phone (`localStorage`).
4. **Bottom controls, fixed height.**
   - **Normal:** Back, Home, Play/pause; below them one volume bar (− on the left, + on the right, the middle shows the level and mutes on tap).
   - **More** replaces them in the same space: Source, Settings, Info, Guide; CH up, CH down, Rewind, Fast forward; the four colour keys.
   - Swapping between normal and More never changes the height.
5. **Bottom bar:** Type, Numbers, More, with a highlight that slides to the open one. Tapping the open one again returns to normal.

The page keeps 24 px between interactive areas and the screen's left and right edges, so Android's edge-swipe back gesture does not eat touchpad swipes.

### Sheets: Type and Numbers

Both slide up from the bottom over the lower part of the screen; the control box above stays where it is. Both close by tapping outside (dimmed backdrop), dragging the handle down, the ⌄ button, or Esc. On close, focus returns to the button that opened the sheet.

- **Type.** A text field, Delete and Search, with the phone's own keyboard under it.
  - Text goes to the TV as you type: on each change, send the whole current text, not single letters, so autocorrect, swipe-typing and Malayalam composition come out right.
  - Search sends Enter.
  - Without the TV's keyboard open, nothing appears on the TV. That is expected; the hint says where typing works.
- **Numbers.** A phone keypad: 1 2 3 / 4 5 6 / 7 8 9 / Prev 0 List, with large keys. The top of the sheet shows the digits entered (e.g. "104") for 2.5 s after the last press.

### Touchpad behaviour

- **Tap** (lift within the slop, about 10 px of movement) = OK, with a ripple where the finger was.
- **Swipe** past 28 px = one step in the dominant direction. A chevron flies that way and that edge glows.
- **Longer swipe:** every further 56 px along the same direction = one more step. Dots show the count.
- **Swipe and hold still** (420 ms after the last step) = the key is held on the TV until the finger lifts (see "Long presses").
- A soft light follows the finger.
- The pad's tint is the open app's brand colour; neutral grey when no listed app is open.

### Buttons and long presses

All keys keep the current scroll rule (commit bda2f70): a press counts after 100 ms of rest, or on release without moving; moving more than 10 px or a `pointercancel` drops it. Only the first finger counts.

- **If the TV supports press/release** (TV test 1): finger down = `Press`, finger up = `Release`. The TV does its own repeat and long-press actions. Buttons stay visibly pressed while held.
- **If it does not:** short presses send `Click`, and the current client-side repeat (420 ms, then every 140 ms) stays for arrows, volume and channel.

**Stuck-key guard** (only with press/release):

- The page sends Release on `pointerup`, `pointercancel`, `visibilitychange` to hidden, `pagehide` and window blur.
- The server releases any key still held 8 s after its Press, and releases everything held when its WebSocket drops or reconnects.

### Volume bar

- **If the TV reports volume** (TV test 3): the middle shows the level number and a thin level line. Dragging across it sets the level (about 40 steps across the bar's width), and − and + adjust it by one. The level refreshes when the page becomes visible and after each change.
- **If not:** the middle shows "Volume" without a number, and dragging does nothing.

Tapping the middle sends `KEY_MUTE`. If the TV reports its mute state (TV test 3), the middle reads "Muted" in the power colour while muted; otherwise it shows no mute label.

### What's open on the TV

The server finds the open app by asking the TV about each app in the row (`visible: true` = in front).

- One app at a time, in row order.
- Only while a phone has asked for status in the last 15 s, so an idle laptop doesn't poll the TV.
- A check returns as soon as it finds the visible app.

The status line and the ring come from this, not from which tile was tapped last, so two phones agree. When a phone opens an app, it shows "Opening <app>…" straight away, and the next check confirms it.

### States

The page is always in exactly one state. Everything except the header dims and ignores touches outside "on". A centred card explains the state and offers at most one action.

| State | How it's detected | Card | Power button |
|---|---|---|---|
| on | TV answers, `PowerState` on, WebSocket connected | none | red, sends power off |
| pairing | Server is waiting for the Allow prompt | "Press Allow on the TV", countdown from 30 s; then "Nobody pressed Allow", "Ask again" | ignored |
| off | TV answers with standby, or doesn't answer and a MAC is known (see below) | "The TV is off. Tap the green power button" | green, pulses, wakes |
| waking | After a wake from the page, until the TV answers as on, or 20 s | "Turning the TV on…" | green with a spinner; taps ignored |
| unreachable | No MAC known, a wake failed, or the TV is on but the socket fails | "Can't reach the TV" + "Try again" | green, tries to wake |
| pair-timeout | Nobody pressed Allow within 30 s | "Nobody pressed Allow" + "Ask again" | ignored |
| denied | TV returns `ms.channel.unauthorized` | "The TV blocked this remote": Settings → General → External Device Manager, + "Try again" | ignored |
| laptop | The page's own requests to the laptop fail twice in a row | "Laptop not responding", "Retry" | disabled |

The 30 s pairing countdown matches the TV's own timeout.

**Who owns which state.** The server decides every state except "laptop", which only the page can know (its own requests failing). The server keeps the power rules, so all phones agree:

- **Waking:** after a wake, the server reports "waking" until the TV answers as on, or for 20 s. `/api/power` is ignored while waking.
- **Power off:** sent once. `/api/power` is ignored for 4 s afterwards (the same rule as Remora).

**Off or unreachable.** A TV in standby may stop answering `:8001`, so silence alone can't tell "off" from "unplugged":

- If the TV answers with `PowerState` standby, the state is "off".
- If it doesn't answer and a MAC is known, the state is also "off". The card reads "The TV is off", and power wakes it.
- "Unreachable" is shown only when no MAC is known yet, or when a wake didn't bring the TV back within 20 s. Its card offers "Try again".
- So the family sees "The TV is off" every morning, not an error.

**The connection.** The server keeps one WebSocket to the TV and owns its lifecycle:

- **Opening:** it connects when the TV is on and a phone has asked for status in the last 15 s. So the Allow prompt appears as soon as someone opens the page on a new setup, not on their first button press.
- **Dropping:** if the socket drops while the TV is on, the server reconnects, with backoff (1, 2, 5, then every 10 s).
- **Nobody pressed Allow:** the server stops trying and reports "pair-timeout" (card: "Nobody pressed Allow", action "Ask again") until a phone posts `/api/connect`.
- **Denied:** the server stops trying and reports "denied" (no retries, so the TV isn't spammed) until a phone posts `/api/connect`.
- **TV on but the socket fails:** that is "unreachable" with "Try again", which posts `/api/connect`.
- **Keys sent while not connected** get a clear error, not a 30 s hang.

### Keyboard pops up by itself

If the TV announces its keyboard (TV test 2: the `ms.remote.imeStart` / `imeEnd` events, or similar, arriving on the WebSocket), the server passes them to the phones. The Type sheet then opens and closes with it, showing "The TV opened its keyboard, so this opened too". If the TV doesn't announce it, Type is opened by hand as above.

- Phone browsers only show their keyboard after a real tap, so the sheet opens with the text field highlighted and "Tap to type". One tap brings up the phone keyboard.
- The sheet opens only on the phone that sent the last key within the last 30 s (the one being used), not on every phone with the page open.

### Adding an app

The **+** tile opens a small panel in the bottom area (the same space as More): an ID field, then "Check and add".

- The server checks the ID with the TV (`GET .../applications/<id>`). If the TV knows it, the app is saved with the name the TV reports. If not, the panel says the TV doesn't have that app.
- Added apps live in `samsung_remote.json` under `"apps"`, after the built-in `APPS`. `/api/app` accepts IDs from both lists.
- A long press on an added app's icon offers "Remove" (built-in apps can't be removed from the phone).
- Brand colour for added apps: a neutral tile with the first letter. Only the built-in apps have brand colours.

### Look and motion

- **Colours** (warm charcoal): night `#141317`, surface `#1c1b20`, key `#27262c`, key-pressed `#323138`, line `#2e2d34`, ink `#f2efea`, dim `#9a96a0`, live `#4fd8a4`, power `#ff7a6b`.
- **Font:** system UI stack.
- **The one bold element** is the touchpad: tint, finger light, chevrons, ripples. Everything else stays quiet.
- **Motion:**
  - Buttons spring back when released.
  - Sheets slide (about 380 ms).
  - The bottom-bar highlight glides.
  - App icons pop on launch.
  - The status line crossfades.
  - All motion is off under `prefers-reduced-motion`.
- **Haptics** (Android): tick (6 ms) per arrow step, volume step and switch; tap (12 ms) for OK and buttons; double pulse (14, 50, 14) for app launch and power.

### Accessibility

- Every icon-only control has an `aria-label`.
- The touchpad/buttons switch is a radio group.
- Sheets are dialogs.
- The volume middle is a slider with `aria-valuenow`, adjustable with arrow keys.
- The state card is a live region.
- There are visible focus outlines.
- Screen-reader users get the round buttons; the touchpad is not usable without sight, which is why the switch exists.

## Server changes (`web/samsung_remote.py`)

- **`/api/status`** returns `{"state", "tv", "name", "open", "volume", "muted", "ime", "ime_for_me"}`.
  - `state` is one of the table's states.
  - `open` is the open app ID or null.
  - `volume` and `muted` are null when the TV doesn't report them.
  - `ime` is whether the TV's keyboard is open. `ime_for_me` is true for the phone that sent the last key within 30 s; each page sends a random per-tab ID with its requests so the server can tell phones apart.
- **Live updates:** the page polls `/api/status` every 2 s while visible, and stops while hidden.
- **`/api/key`** takes `{"key", "action": "click"|"press"|"release"}`. The key keeps today's `KEY_[A-Z0-9_]+` rule; the action must be one of the three.
- **`/api/text`** sends the whole current text if the TV replaces the field's content (TV test 4); otherwise it sends only the change. It stays capped at 500 characters.
- **`/api/volume`** takes `{"level": 0–100}` (only if TV test 3 passes).
- **`/api/apps`** returns built-in plus added apps.
- **`/api/apps/add`** takes `{"appId"}`. The ID must match `^[A-Za-z0-9._]{1,64}$` and must be confirmed by the TV.
- **`/api/apps/remove`** takes `{"appId"}`, for added apps only.
- **`/api/app`** accepts built-in and added IDs.
- **`/api/power`** reports what it did (`"off"`, `"waking"`, or `"ignored"` inside the waking or 4 s windows); the state comes from `/api/status`.
- **`/api/connect`** (no body) clears pair-timeout, denied or unreachable, and tries to connect again.
- **Mute state:** if TV test 3 passes, `muted` comes from UPnP `GetMute`. Otherwise it is null and the page shows no "Muted" label, since a guess would drift when someone uses the TV's own remote.
- **Pairing:** the connect that waits for Allow runs in a background thread, so `/api/status` can report "pairing" while it waits instead of a request hanging for 30 s.
- **WebSocket reader:** a background reader collects TV events (keyboard open/close) instead of reads happening only inside `installed_apps()`, which is gone.

## TV-dependent features: decisions

The user chose to build with defaults and check on the TV once the build is ready, not to test first. Each feature either detects itself at runtime or sits behind one setting near the top of the script:

| Feature | Default | How it's checked |
|---|---|---|
| Long press (press/release) | **Off**: `Click` plus the page's own repeat, as today. If the TV ignored `Press`, every button would stop working, so it is not the default. | Setting `LONG_PRESS = False`. The user turns it on and tries test 1 on the TV. |
| Keyboard pop-up | On, self-detecting: the server forwards keyboard events if the TV sends any; if none arrive, nothing changes | none needed |
| Volume level and mute | Self-detecting: at start-up, and on each reconnect, the server tries UPnP `GetVolume`. If it answers, level, slider and mute state are on; if not, the plain bar | none needed |
| Typing | Send the whole current text on each change. `SendInputEnd` is sent only on Search or when the sheet closes | Setting `TYPE_MODE = "replace"`, with `"diff"` as the alternative (send only the change), if the TV shows doubled text |
| Play/pause | One button: sends `KEY_PAUSE` if this page last sent play, else `KEY_PLAY`; a long press sends the other | The user checks it on the TV after the build |

The tests below are what to run on the TV when checking these.

| # | Test | Pass means | If it fails |
|---|---|---|---|
| 1 | `KEY_RIGHT` with `Cmd: "Press"`, wait 2 s, then `Cmd: "Release"`, on the home screen | the highlight keeps moving for the 2 s | keep `Click` and the client-side repeat |
| 2 | Listen on the WebSocket while the user opens a search box that uses Samsung's keyboard | an `ms.remote.ime*` (or similar) event arrives | the Type sheet opens by hand only |
| 3 | UPnP `RenderingControl` `GetVolume` / `SetVolume` on the TV's DMR port (9197, `/upnp/control/RenderingControl1`) | it returns the TV's level, and setting it changes the TV | volume bar without a level |
| 4 | In a Samsung keyboard field, send `SendInputString` "ab", then "abc" | the field shows "abc" (replaced) | track what was sent and send only the change: new characters, or backspaces then new characters |
| 5 | In the same field, send `SendInputString` "a" without `SendInputEnd`, then "ab" | both arrive and the keyboard stays open | live typing sends `SendInputEnd` only on Search or when the sheet closes |
| 6 | While a video plays in Netflix: `KEY_PLAY`, then `KEY_PLAY` again; then the same with `KEY_PAUSE` | one key toggles play/pause | the Play/pause button sends `KEY_PAUSE` when the page last sent play and `KEY_PLAY` otherwise, and a long press on it sends the other key |

Record the results in this doc before writing the plan. Search sends `KEY_ENTER` unless test 5 shows `SendInputEnd` submits the field.

## Left to the builder

- Exact animation curves and timings within the ranges above, icon drawings (the mockup's are fine), and CSS structure.
- How to split the page script into sections inside the single `HTML` constant.
- Polling details for "what's open" within the rules above.
- Test approach: the script has no test suite today. Pure logic (state decisions, ID validation, stuck-key timeout) can be unit tested with stdlib `unittest` against a fake TV; the page is checked in a browser with simulated touches, as was done for the scroll fix.
