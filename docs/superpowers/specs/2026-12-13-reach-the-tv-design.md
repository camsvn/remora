# When the TV can't be reached (Remora)

Approved 2026-12-13 from the clickable mock (canvas "Remora: when the TV can't be reached").

## Why

On "Can't reach the TV" the only button was **Try again**, which re-asks the saved address and shows nothing. While the app is open (or back from the background) it never searches the Wi-Fi again, so a TV that the router gave a new address stays "not found" until the app is restarted or the TV is re-added in Settings. There was no way to switch TVs from the remote.

## What changes

1. **The TV is found at a new address without a tap.** When the saved address has gone silent (two missed polls with the link down), the controller searches the Wi-Fi (the same subnet scan as at start), at most every 30 s, and not while waking or while a check runs. The same TV (matched by MAC, or by name when no MAC was learned, as at start) found at another address is adopted, its new IP saved, and a notice says so.
2. **Check again shows what it checks.** On "Can't reach the TV" the card's primary button runs a check of up to three steps, each shown with its result:
   - this phone's Wi-Fi (no Wi-Fi ends the check; the no-Wi-Fi card takes over);
   - the TV at its saved address;
   - if it answered: the remote connection (connect now, skipping the backoff); if not: a search of the rest of the Wi-Fi.
3. **Each result names the next step.**
   - Connected: card goes away.
   - Answers in standby: the off card takes over.
   - New address: adopted, notice, card goes away.
   - Answers but the connection fails: "The TV answers but won't connect" with Check again and Switch TV.
   - Another TV answers: "This TV isn't answering", primary "Use <name>", with Check again and Wake TV.
   - Nothing: "Still can't find the TV", primary Wake TV (Check again when no MAC), with Check again and Switch TV.
4. **The "Can't reach the TV" card** says where it looked ("It didn't answer at <ip>." or "The TV answers at <ip>, but the remote connection keeps failing.") plus "Last connected N min ago" when known this session. Buttons: Check again; Wake TV (only with a MAC) and Switch TV.
5. **TVs sheet.** Tapping the TV name in the header (now with a chevron) or Switch TV opens a sheet listing known TVs and newly found ones with their status, the current one ticked; it scans when it opens, and offers "Search this Wi-Fi again" and "Add a TV by its address". Choosing a known TV that isn't answering selects it anyway, so its own state and check apply.

## Not changing

- Other state cards (pairing, denied, off, noWifi, noTv, certChanged) keep their copy and buttons.
- The web remote: same gap (it finds the TV only at start); to be ported after the app.

## Calls made while building

- Check results show only over the unreachable and off states; any other state's card wins.
- Notices are one-off strings on `RemoteActions.notices`, shown as a snackbar by the remote screen.
