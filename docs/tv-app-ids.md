# Finding a TV app's ID

Every app on the Samsung TV has a hidden ID. The remote needs it to open the app. The TV's menus never show it, and this TV (Q60, 2019) ignores the "list installed apps" request. So an ID has to be found elsewhere and then checked against the TV.

## IDs checked on our TV

| App | ID | Checked |
|---|---|---|
| Netflix | `3201907018807` | installed, launches |
| Prime Video | `3201910019365` | installed, launches |
| Stremio | `3202306031311` | installed, launches |
| YouTube | `111299001912` | installed, launches |
| Hotstar | not found yet | |

These IDs did **not** work on our TV, so don't try them again:

| ID | What it is |
|---|---|
| `in.startv.hotstar` | Hotstar's Android app name |
| `3201901017640`, `3202009021709`, `3202204027038` | Disney+ (international), not Hotstar |
| `StrmCompat.App`, `StrmCmpNtv.App` | unofficial Stremio builds |

## 1. Check an ID (10 seconds)

With the TV on, in PowerShell:

```powershell
curl.exe http://192.168.50.36:8001/api/v2/applications/<ID>
```

- **Right ID:** the reply names the app, e.g. `{"id":"3202306031311","name":"Stremio",...}`.
- **Wrong ID, or the app isn't installed:** `{"code":404,"message":"Not found error."}`.

To open the app as a test:

```powershell
curl.exe -X POST http://192.168.50.36:8001/api/v2/applications/<ID>
```

It replies `true` and the app opens on the TV after about 3 seconds.

If the TV's IP has changed, `uv run samsung_remote.py` prints the current one when it starts.

## 2. Find candidate IDs

Search for "<app name> Samsung TV app id" or "<app name> Tizen 3201". Lists that are often right:

- https://tavicu.github.io/homebridge-samsung-tizen/extra/applications.html
- https://github.com/xchwarze/samsung-tv-ws-api/blob/master/APPLICATIONS.md

A Samsung TV ID usually looks like `3201…` or `3202…` (13 digits), or `Letters.AppName`. Android names like `com.something.app` are not TV IDs. Indian apps (Hotstar/JioHotstar) are usually missing from these lists.

## 3. Read the real list off the TV (sure, about 15 minutes)

Use this when searching finds nothing.

**Turn on Developer Mode on the TV**

1. Find the laptop's IP: run `ipconfig` and take the **IPv4 Address** under Wi-Fi (`192.168.50.x`).
2. On the TV, open **Apps**.
3. On the remote, type **1 2 3 4 5**. Without number keys, use the pad that appears on screen.
4. Switch Developer Mode **On**, enter the laptop's IP, and press **OK**.
5. Restart the TV: turn it fully off and on, or hold Power until the Samsung logo shows.

**Install Samsung's `sdb` tool**

1. Download the **Tizen Studio** "Installer for CLI" for Windows from https://developer.tizen.org/development/tizen-studio/download.
2. After installing, `sdb.exe` is in `C:\tizen-studio\tools\`.

**List the apps**

```powershell
cd C:\tizen-studio\tools
.\sdb connect 192.168.50.36
.\sdb devices          # the TV should be listed
.\sdb shell 0 applist  # every installed app with its ID
```

If `applist` fails, install the full Tizen Studio instead. Open **Device Manager**, connect to the TV, right-click it and choose **Installed Web App List**. The IDs are in the **App ID - WAS** column.

Turn Developer Mode off afterwards: Apps, **1 2 3 4 5**, Off.

## 4. Add the app to the remote

**From the phone (any app):** tap **+** at the end of the app row, paste the ID, and tap "Check and add". The remote checks the ID with the TV, adds a tile with the name the TV reports, and saves it in `web/samsung_remote.json`. To remove one, long-press its tile.

**As a built-in (fixed order, brand colour):**

1. Check the ID with step 1.
2. In `web/samsung_remote.py`, set it in the `APPS` list at the top, e.g. `{"name": "Hotstar", "appId": "3201…"}`. The list order is the button order.
3. Restart the script. The button stops being greyed out.
4. Add the ID to the table at the top of this file.
