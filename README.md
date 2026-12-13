# Remora

Phone remotes for Samsung Tizen smart TVs (2016 and later), controlled over
the home Wi-Fi. Tested on a Samsung Q60.

<p>
  <img src="docs/images/remote.png" width="260" alt="Remora's remote: the TV's name, an app row, the touchpad, Back, Home and Play, the volume bar, and Keyboard, Keypad and More">
  &nbsp;
  <img src="docs/images/tvs-sheet.png" width="260" alt="The TVs sheet: the connected TV with a tick, another TV with a Use button, Search again and Add by address">
</p>

There are two independent remotes:

| | What it is | Runs on |
|---|---|---|
| [**Remora**](app/) | A Flutter app that talks to the TV directly | Android phones |
| [**Web remote**](web/) | A single Python script that serves a remote page to any phone on the Wi-Fi | A laptop or PC on the same network |

Both offer the same layout and the same behaviour. Remora needs no computer; the web remote needs no install on the phone.

## Remora, the phone app

### Install

1. On an Android phone, open the [latest release](https://github.com/camsvn/remora/releases/latest) and download `remora-<version>.apk`.
2. Open the file. Android asks once to allow installs from your browser or file manager.
3. Open Remora on the same Wi-Fi as the TV, with the TV on. It finds the TV by itself; if it doesn't, add the TV by its IP address.
4. The TV asks to **Allow** "Remora (phone model)". Accept it with the TV's own remote. That pairing is remembered.

After that, Remora updates itself: when a new release is published it shows a dot on the gear, and **Settings › Updates › Update** installs it.

### What it does

- **Touchpad** (the default) or **D-pad**: swipe to move, tap for OK, swipe and hold to keep going.
- **App row**: opens Netflix, Prime Video, YouTube and others directly; the **+** tile adds any app the TV has, by its ID ([finding an ID](docs/tv-app-ids.md)).
- **Volume bar** with the TV's level and mute. While Remora is open, the phone's volume buttons control the TV.
- **Keyboard**: type into the TV's search and sign-in boxes. It opens by itself when the TV opens its keyboard.
- **Keypad** for channel numbers, and **More** for the remaining keys.
- **Power**: off over the network; on with Wake-on-LAN, once the app has seen the TV switched on.
- **Several TVs**: tap the TV's name to switch, add by address, or remove one.
- **When the TV can't be reached**: Remora looks for it again on the Wi-Fi (TVs often get a new IP address), shows what it checked, and offers the next step.

### On the TV

- To turn the TV on from the phone, enable **Power On with Mobile** on the TV (Settings › General › Network › Expert Settings).
- If someone pressed **Deny** on the Allow prompt, allow the phone again under Settings › General › External Device Manager › Device Connection Manager, then tap **Pair again** in Remora's settings.

Building, testing and releasing the app: [app/README.md](app/README.md).

## The web remote

```bash
cd web
uv run samsung_remote.py
```

It finds the TV, prints a QR code, and serves the remote at `http://<laptop-ip>:8080`. Scan the code with any phone on the same Wi-Fi and add the page to the home screen. Details, options and troubleshooting: [web/README.md](web/README.md).

## How it talks to the TV

Everything stays on the home network; nothing goes through a cloud service.

| Port | Used for |
|---|---|
| 8002 (WebSocket over TLS) | Remote keys and typing, after the TV's Allow prompt |
| 8001 (HTTP) | The TV's name, model, power state and MAC address; opening apps |
| 9197 (UPnP) | The volume level and mute |
| UDP 9 (Wake-on-LAN) | Turning the TV on |

The TV uses a self-signed certificate. Remora pins it at pairing and asks again if it changes; the web remote doesn't verify it.

## Security and privacy

- Pairing gives a phone a token that controls the TV. Remora keeps it in the app's private storage. The web remote keeps it in `web/samsung_remote.json`, which is git-ignored: don't share that file.
- The web remote has no sign-in: anyone on the same Wi-Fi who opens its address can use it. Run it only on networks you trust.
- Remora's update check reads this repository's public releases from GitHub and sends nothing else. Android installs an update only if it is signed with the same key as the installed app.

## Repository layout

```
app/    Remora, the Flutter phone app
web/    samsung_remote.py, the web remote, and its tests
docs/   App IDs, screenshots, and the design notes and plans behind each feature
```

The design notes in `docs/superpowers/specs/` explain why each feature works the way it does; `docs/superpowers/plans/` holds the step-by-step plans they were built from.

---

Samsung, Tizen and the names of TV apps are trademarks of their owners. This project is not affiliated with or endorsed by Samsung.
