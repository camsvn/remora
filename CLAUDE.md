# TV Remote

Phone remotes for a Samsung Tizen TV (2016+), in two independent parts:

- `web/` holds `samsung_remote.py`, a single-file laptop script. It runs a LAN web server, prints a QR code linking to it, and relays button presses to the TV over its WebSocket API. Most of this file is about it.
- `app/` holds Remora, the phone app (below).

This project is separate from the Next.js `CLAUDE.md` in the parent `Downloads` folder; none of those rules apply here.

## Phone app

`app/` is **Remora** (`app.remora.remote`), a standalone Flutter version for family phones: it talks to the TV directly, without this script. Since 1.1.0 it mirrors this script's page (app row, touchpad, volume bar, More, keyboard and keypad sheets, state cards) and ports `Hub`'s state rules to `lib/state/remote_controller.dart`; a change to either remote's behaviour usually belongs in both. Its build, release signing and testing notes are in `app/README.md`. Since 1.2.0 it updates itself from GitHub Releases on the public repo `camsvn/remora`; publish one with `app/tool/release.sh` (how, in `app/README.md`). The repo is public, so nothing from the home network (TV MAC, IPs, tokens) may go into it. Use `fvm flutter`; the version is pinned in `app/.fvmrc`. The release keystore lives outside the repo, and `app/android/key.properties` must never be committed. This script stays as it is.

## Run

```bash
cd web
uv run samsung_remote.py                      # finds the TV itself
uv run samsung_remote.py --tv 192.168.1.50 --port 8080
```

TV lookup order (`find_tv`): saved `tv_ip` if it still answers → SSDP → probe every host on the PC's /24 at `:8001/api/v2/`. On the user's network SSDP returns nothing, so the subnet scan is what actually finds the TV; keep that fallback. The TV only answers while it is on.

**Phone can't load the page but the PC browser can** = Windows Firewall. uv runs its own managed Python (`%APPDATA%\uv\python\...`), which gets its own firewall rules, and a dismissed prompt leaves Block rules that override any Allow. The fix is to remove those Block rules, set the home Wi-Fi to Private, and allow TCP 8080 from LocalSubnet on the Private profile (needs admin).

Dependencies live in the PEP 723 `# /// script` header at the top of the file. Change them with `uv add --script samsung_remote.py <pkg>`. There is no `pyproject.toml` and no venv to manage.

## Design: one file, stdlib-first

- The page (`HTML`), PWA manifest and icon are string constants inside the script, served by stdlib `http.server`. Keep it a single file the user can copy anywhere and `uv run`; frontend is vanilla JS with no build step.
- Third-party deps are limited to `websocket-client` (TV connection) and `segno` (terminal QR). Add one only when stdlib can't do the job.
- The app row is the built-in `APPS` list at the top of the script (the Q60 never answers `ed.installedApp.get`), followed by apps added from the phone's **+** tile, which are saved in `samsung_remote.json` under `"apps"`. Finding and checking an ID (and the IDs already ruled out): `docs/tv-app-ids.md`. A check is `GET http://<tv>:8001/api/v2/applications/<id>` (200 = installed, 404 = not, about 1.4 s each). `/api/app` launches only IDs from those two lists, and the server checks an ID with the TV before adding it. Names still go through `esc()` before `innerHTML`.
- `/api/key` accepts only names matching `KEY_[A-Z0-9_]+`; keep new endpoints equally strict, since any device on the Wi-Fi can call them.
- `Hub` owns all remote state: the state shown on the page, the power rules, the TV connection, held keys, the open app and the volume level. It talks to the TV only through `TV`'s public methods, so tests drive it with `tests/fake_tv.py`. The page polls `/api/status` every 2 s.
- Two settings at the top of the script:
  - `LONG_PRESS` (on, checked on the Q60): held buttons send Press/Release, so the TV runs its own repeat; off sends repeated Clicks instead.
  - `TYPE_MODE` (`"replace"`, not yet checked on the TV): sends the whole text on each change; `"diff"` sends only the change.

## TV protocol gotchas

- Control channel is `wss://<tv>:8002/api/v2/channels/samsung.remote.control`, self-signed cert (verification is off on purpose).
- The first connection blocks (up to 30s) until someone presses **Allow** on the TV; the returned token is saved and reused.
- Power **off** = `KEY_POWER`. Power **on** = Wake-on-LAN to the MAC, which is only learned from `http://<tv>:8001/api/v2/` while the TV is on, so wake works only after one run with the TV on.
- The Q60 ignores every `ms.channel.emit` event (`ed.apps.launch`, `ed.installedApp.get`, `ed.edenApp.get`): no reply, nothing happens. Launch apps with `POST http://<tv>:8001/api/v2/applications/<id>` (takes about 3 s, returns `true`). Keys and text over the WebSocket work.
- `/api/status` and `/api/power` decide on/off from the `PowerState` field at `:8001`.

## State file

`web/samsung_remote.json` (next to the script) holds `tv_ip`, `token`, `mac`, and `apps` added from the phone. It is a credential for the TV: keep it out of git and anything you publish.

## Testing without a TV

Run a **copy** of the script from a scratch directory with `--tv 127.0.0.1`: otherwise the run overwrites `tv_ip` in the real `samsung_remote.json`. The page and `/api/status` work; the state is "unreachable" and key calls return 503 "Not connected to the TV" at once, which is the expected result.

Tests (no TV needed; they never touch the real config), from `web/`:

```bash
uv run -q --with "websocket-client>=1.6" --with "segno>=1.6" python -m unittest discover -s tests -t .
```

To check the page in a browser against a fake TV, run `tests/serve_fake.py --port 8097` the same way. Drive the fake with `POST /__fake`; the docstring lists the knobs. Set `PYTHONUNBUFFERED=1` when capturing output to a file, or nothing appears before a timeout kills it.
