# Web remote

`samsung_remote.py` is a single-file remote for a Samsung Tizen TV (2016 and later). It runs a small web server on a laptop or PC, prints a QR code, and relays button presses from any phone on the same Wi-Fi to the TV. The phone needs nothing installed: open the page and add it to the home screen.

It has the same layout as the Remora app: the app row, touchpad or D-pad, Back/Home/Play, the volume bar, More, and the keyboard and keypad sheets.

## Run

You need [uv](https://docs.astral.sh/uv/). It installs Python and the two dependencies by itself.

```bash
cd web
uv run samsung_remote.py                      # finds the TV itself
uv run samsung_remote.py --tv 192.168.1.50    # or give its address
uv run samsung_remote.py --port 8090          # default port: 8080
```

1. Turn the TV on, on the same network as the PC.
2. Scan the QR code in the terminal with a phone on the same Wi-Fi.
3. The first time, the TV asks to **Allow** the remote. Accept it with the TV's own remote within 30 seconds. The token is saved and reused.

The TV's address is in Settings › General › Network › Network Status on the TV.

### How it finds the TV

1. The address it used last time, if the TV still answers there.
2. SSDP discovery.
3. Every address on the PC's subnet, on port 8001. Some routers block SSDP, so this is often the step that finds it.

## Turning the TV on and off

- **Off** sends the power key.
- **On** sends Wake-on-LAN to the TV's MAC address. The script learns the MAC only while the TV is on, so waking works after one run with the TV on. The TV also needs **Power On with Mobile** enabled (Settings › General › Network › Expert Settings).

## The app row

The row is the `APPS` list at the top of the script, followed by apps added with the **+** tile on the phone. The TV checks an app ID before it is added. How to find an app's ID, and the IDs already tried: [docs/tv-app-ids.md](../docs/tv-app-ids.md).

## Settings

Two constants at the top of the script:

- `LONG_PRESS` (default on): holding a button sends Press and Release, so the TV repeats it by itself. Turn it off for a TV that ignores Press; the page then repeats Clicks.
- `TYPE_MODE` (default `"replace"`): sends the whole text on each change. Use `"diff"` if the TV shows doubled text.

## The state file

`samsung_remote.json`, next to the script, holds the TV's address, the pairing token, the MAC, and the apps added from the phone. The token controls the TV, so the file is git-ignored: don't share it.

## Troubleshooting

**The phone can't open the page, but the PC's browser can.** On Windows this is the firewall. uv runs its own Python, which gets its own firewall rules, and dismissing the firewall prompt leaves Block rules that override any Allow. Remove those Block rules for uv's Python, set the home Wi-Fi to Private, and allow TCP 8080 from LocalSubnet on the Private profile (needs admin).

**"Not connected to the TV".** The TV is off or not on this network, or someone pressed Deny. Allow the remote again on the TV under Settings › General › External Device Manager › Device Connection Manager.

**Security.** The page has no sign-in: anyone on the same Wi-Fi who opens its address can use it. Only run it on networks you trust.

## Tests

No TV needed; the tests use a fake TV and never touch `samsung_remote.json`.

```bash
cd web
uv run -q --with "websocket-client>=1.6" --with "segno>=1.6" python -m unittest discover -s tests -t .
```

To try the page in a browser against a fake TV:

```bash
uv run --with "websocket-client>=1.6" --with "segno>=1.6" python tests/serve_fake.py --port 8097
```

Open `http://localhost:8097`. Change the fake TV's state with `POST /__fake`; its docstring lists the options. Set `PYTHONUNBUFFERED=1` when sending its output to a file.

To run the real script without a TV, run a copy from another folder with `--tv 127.0.0.1`: otherwise it overwrites the saved address in the real `samsung_remote.json`.
