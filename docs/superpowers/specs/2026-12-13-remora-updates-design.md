# Remora updates from GitHub Releases

Decided 2026-12-13: option 1 of the OTA discussion (an in-app updater, one tap per update), hosted as GitHub Releases on the public repo `camsvn/remora`.

## Why

Remora goes to family phones as an APK. Today each new version has to be sent and installed by hand. The app should notice a new release and install it with one tap.

## How it works

- **Where releases live.** Each release is a GitHub Release tagged `v<version>` (e.g. `v1.2.0`) with one asset `remora-<version>.apk`. Its SHA-256 comes from the asset's `digest` field, or else from a `remora-<version>.apk.sha256` asset, which the release script always uploads.
- **Checking.** `GET https://api.github.com/repos/camsvn/remora/releases/latest` (no sign-in; a `User-Agent` header). Automatically at launch and on return to the app, at most once every 12 h, and on demand from Settings › Updates. A release found is remembered, so the dot survives a restart until the app is that version. No release published yet (404) reads as no update. A release is newer when its version (from the tag, `v` dropped) is greater than the app's version name, compared number by number.
- **Telling the user.** A dot on the Settings gear while an update is ready, a snackbar once per new version ("Remora 1.2.0 is ready", action Update, which opens Settings), and the Updates panel in Settings with the release notes and Update.
- **Updating.** Download the APK into the app's cache (`updates/`), with progress; check its SHA-256; hand it to Android's installer through a `FileProvider` URI. If Android doesn't yet let Remora install apps, open that setting for Remora and say to come back and tap Update again.
- **Safety.** Android only installs an update signed with the same key as the installed app, so a tampered APK is refused even if it passed the checksum; the checksum catches broken downloads.
- **Publishing.** `app/tool/release.sh "notes"` builds the release APK (arm64), names it, writes its `.sha256`, and runs `gh release create v<version>` on `camsvn/remora`. It refuses to run with uncommitted changes or a tag that already exists.

## Not doing

- No background checks or notifications while the app is closed.
- No silent installs: Android always shows its own install screen.
- Phones on 1.1.1 or older have no updater; they install the first version with it by hand.

## Calls made while building

- The Android side is a small method channel in `MainActivity.kt` (`cacheDir`, `canInstall`, `openInstallSettings`, `install`), not a plugin.
- 12 h rather than 24 h: phones often keep Remora in the background for days, so the return-to-app check matters more than launches; GitHub allows 60 unsigned checks an hour per home connection.
- Failures (no network, rate limit, bad checksum) show as one line in the Updates panel with Try again; the automatic check fails silently.
