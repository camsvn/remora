# Remora (phone app)

**Remora** (app ID `app.remora.remote`) is a Flutter app that controls the household Samsung TV straight from the phone:
no laptop, no server. It finds the TV on the Wi-Fi, pairs once (press
**Allow** on the TV), and talks to it over the same WebSocket API as
the laptop script `../web/samsung_remote.py`. Android only for now.

Installing it on a phone, and what it does: the [main README](../README.md).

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

Since 1.2.0, Remora updates itself from GitHub Releases on the public repo
`camsvn/remora`: it checks when it opens (at most every 12 hours) and
under Settings › Updates, then downloads the APK, checks its SHA-256 and
opens Android's installer. Phones on 1.1.1 or older install 1.2.0 by hand
once.

1. Bump `version` in `pubspec.yaml`. Both numbers must go up: the app
   compares the first part (`1.2.0`) with the release tag, and Android
   refuses to install over the old app unless the number after `+` is
   higher: `1.2.0+4` → `1.2.1+5`.
2. Commit and push.
3. From `app/` in Git Bash: `tool/release.sh "What changed"`. It builds the
   release APK, and publishes it as release `v<version>` with
   `remora-<version>.apk` and its `.sha256`. It needs `gh` signed in as
   `camsvn` (`gh auth switch -u camsvn` if gh has several accounts) and
   `key.properties` (below).

To install by hand instead, send `build/release/remora-<version>.apk`
(about 8 MB) to the phone and open it. Either way the app updates in place
and keeps its pairing.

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
- `lib/update/`: the updater. `release.dart` reads a GitHub release,
  `updater.dart` decides when to check and runs download → SHA-256 check →
  install, and `platform.dart` holds the GitHub client and the Android side.
  Settings › Updates and the gear's dot show its state.
- `android/app/src/main/kotlin/.../MainActivity.kt`: takes the phone's
  volume buttons while the app is open and forwards them to Dart
  (`tvremote/volume_keys` channel), and hands downloaded updates to
  Android's installer (`remora/updates` channel, through the
  `FileProvider` declared in `AndroidManifest.xml`).
- `tool/release.sh`: publishes a release; `tool/render_icon.py`: the icon.
