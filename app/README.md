# Remora (phone app)

**Remora** (app ID `app.remora.remote`) is a Flutter app that controls the household Samsung TV straight from the phone:
no laptop, no server. It finds the TV on the Wi-Fi, pairs once (press
**Allow** on the TV), and talks to it over the same WebSocket API as
the laptop script `../web/samsung_remote.py`. Android only for now.

## Develop

Flutter is managed by FVM; this folder pins the version in `.fvmrc`, so
prefix every command with `fvm`.

```bash
fvm flutter test            # all tests, no TV needed
fvm flutter analyze
fvm flutter run             # phone on USB or wireless adb
```

The tests run against fake TV servers in `test/support/`. An emulator
can't reach the TV (it sits on its own virtual network), so test anything
that talks to the TV on a real phone on the home Wi-Fi.

## Release a new version

1. Bump `version` in `pubspec.yaml`. The number after `+` must go up on
   every release, or Android refuses to install over the old one:
   `1.0.0+1` → `1.0.1+2`.
2. `fvm flutter build apk --release --target-platform android-arm64`
3. Send `build/app/outputs/flutter-apk/app-release.apk` (about 8 MB) to
   the family phones and open it. They update in place and keep their
   pairing.

The APK holds only 64-bit ARM code, which every phone from the last several
years runs. A phone that refuses it with "App not installed" is a 32-bit
one: build it a separate APK with `--target-platform android-arm`. Without
`--target-platform` the build includes every platform and is about 20 MB.

## Release signing

Release APKs are signed with the family keystore, which lives **outside the
repo** at `C:\Users\you\.android-keys\tvremote.jks`. Android only installs
an update signed with the same key as the installed app.

**Back the keystore up, along with its password.** If either is lost, no
update can install over the current app: every phone has to uninstall it,
install a build signed with a new key, and press Allow on the TV again.

`android/key.properties` tells the build where the keystore is. It holds the
password, so it is git-ignored; never commit it.

```properties
storePassword=<the keystore password>
keyPassword=<the same password>
keyAlias=tvremote
storeFile=C:/Users/you/.android-keys/tvremote.jks
```

Use forward slashes in `storeFile`: a backslash is an escape character in a
`.properties` file. The keystore is PKCS12, which has one password, so
`keyPassword` is the same as `storePassword`.

Without `key.properties`, `flutter build apk --release` stops with
"Release signing is not set up". Debug builds don't need it.

To create the keystore and `key.properties` (once per family, not once
per machine), run:

```powershell
pwsh -File android/make-keystore.ps1
```

It generates a random password, never prints it, and copies it to the
clipboard so you can paste it into a password manager. It refuses to
overwrite an existing keystore. On a new PC, copy the backed-up keystore to
the same path and write `key.properties` by hand.

## On the TV

- The first time each phone connects, the TV asks to **Allow** "Remora
  (phone model)". If someone pressed Deny, re-allow it on the TV under
  Settings › General › External Device Manager › Device Connection
  Manager, then use **Pair again** in the app's settings.
- Turning the TV **on** uses Wake-on-LAN. It needs "Power On with Mobile"
  enabled on the TV, and the app must have seen the TV once while it was on
  (that's how it learns the TV's MAC address).
- Apps open over REST (`POST :8001/api/v2/applications/<id>`): the Q60
  ignores the WebSocket launch event. The app row is the built-in list in
  `lib/tv/protocol.dart` plus apps added from the **+** tile, which the TV
  checks before they're kept. Added apps are saved on each phone, not
  shared between phones. Finding an app ID: `docs/tv-app-ids.md`.
- The open app (the ring and "Netflix is open") comes from asking the TV
  about each app in the row every 2 s.
- Typing reaches only the TV's own keyboard (search and sign-in boxes).
  YouTube and Netflix draw their own keyboards, which don't accept it. When
  the TV opens its keyboard, the Keyboard sheet opens by itself.
- The volume level and mute come from UPnP on port 9197. If the TV doesn't
  answer there, the bar says "Volume" and only − and + work.

## Icon

`tool/render_icon.py` draws the launcher icon: run it to rewrite the PNGs
for old launchers, or `python tool/render_icon.py preview.png 512` for a
preview. Android 8+ uses the vector layers in
`android/app/src/main/res/drawable/ic_launcher_*.xml`, which draw the same
design. Change both together.

## Layout

- `lib/tv/`: the TV protocol, connection, discovery, Wake-on-LAN
  (no Flutter imports).
- `lib/state/`: saved TVs and the controller the screens talk to.
- `lib/ui/`: the screens. `remote_screen.dart` puts together the parts
  that mirror the web remote: `header`, `app_rail`, `control_box`
  (touchpad and D-pad), `lower` (Back/Home/Play, volume bar, More), `dock`
  and the sheets; `copy.dart` holds the state cards' wording.
- `android/app/src/main/kotlin/.../MainActivity.kt`: takes the phone's
  volume buttons while the app is open and forwards them to Dart
  (`tvremote/volume_keys` channel).
