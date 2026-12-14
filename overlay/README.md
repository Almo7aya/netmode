# netmode overlay

A small Windows app that puts **netmode on top of the game**: the game WAN's ping (the same 1 s pings as the
dashboard's *Ping now*, measured on the router through the game WAN) and what netmode is doing.

```
 107 ms  ‿‿‿╱╲‿‿‿|‿‿•
 Relay · loss 1.7 % · jitter 4 ms
 game mode · match 12:34 · Belgium
 game traffic ↑ 20.9  ↓ 29.1 KB/s
 relay limit 1.8 Mbit/s · path ~2.0
 other WANs: WAN 4 127 · WAN 2 132 ms
```

- **The number**: the latest 1 s ping, in white as usual, **amber** when it is 25 ms over the last minute's median
  (or a ping was lost in the last 10 s), **red** at 50 ms over it, at 300 ms or more, and *lost* when the router got
  no reply. Netmode's 1 s ping reaches the overlay about 2 s after it was sent (each ping gets 2 s to answer).
- **The line**: the last 60 s against their median (dashed); a red bar is a lost ping.
- **Under it**, each one can be switched off (tray menu → *Show*):
  - the game WAN, loss and jitter over the last minute (before the first 1 s pings arrive: the daemon's average of
    5 pings every 10 s);
  - game mode or all WANs, how long the match has run, the game server's region, and *game WAN locked* when it was
    picked by hand;
  - the gaming devices' game traffic (UDP to the game ports), up and down, over the last 5 s;
  - the relay's limit when the game WAN is a relay with a status page (`relay_status`): the cap, *match loading*
    while it lets a match load through, what it reckons the path carries, the queue on it;
  - the two best other WANs from netmode's latest probe round (the round trip to the game region).

It sits in the tray and shows only while THE FINALS (`Discovery.exe`) runs. **Ctrl+Alt+O** turns it on and off;
double-clicking the tray icon does too. The tray menu moves it (drag it, right-click to lock), sizes it, sets the
box behind it, chooses the lines and starts it with Windows.

## Download

From the router: **Services → Netmode → Dashboard → ⬇ Overlay** (the router keeps a copy at
`http://<router>/netmode/NetmodeOverlay.exe`; `deploy.ps1` builds it and installs it with netmode). Or build it, below.

## How it works

- It asks the router once a second, on the LAN, for `GET /cgi-bin/netmode-ping?since=<ts>` (~1 KB): no login,
  read-only, it says no more than the ping, the mode, the game WAN and the WANs' round trips. The router is the
  PC's default gateway unless `router` is set in the settings.
- Asking is what keeps netmode's 1 s ping going (it stops 10 s after the last ask), so the ping costs mobile data
  only while the overlay shows: about 0.6 MB an hour, as with a dashboard open. The relay's limit comes from the
  relay at most every 10 s (~0.5–1 MB an hour through the relay); switch the line off and it isn't asked for.
- The window is a separate always-on-top window: clicks go through it, it never takes the focus, it is not in
  Alt+Tab or the taskbar, and it never touches the game's process (no injection, no reading its memory; it only
  looks for its name in the process list). It shows over games in borderless / windowed full screen and over
  DirectX 12 full screen (THE FINALS); a game in exclusive full screen (DirectX 11 and older) covers it.

## Build and run

```powershell
.\build.ps1                      # dist\NetmodeOverlay.exe (.NET Framework 4.8, part of Windows 10/11)
.\dist\NetmodeOverlay.exe
```

The C# compiler comes from the .NET SDK and compiles against the Framework's own assemblies; nothing is
downloaded. No administrator rights.

| Argument | |
|---|---|
| `--router 192.168.1.1` | the router (saved; `""` in the settings file = the default gateway) |
| `--demo` | made-up pings, to look at it without a router |
| `--snapshot file.png` | draw every state into a picture and quit (nothing shown) |
| `--snapshot-live file.png` | draw 6 s of the real router into a picture (+ a .txt with the numbers) and quit |

Settings: `%APPDATA%\NetmodeOverlay\settings.json` (`router`, `game` — the process name, `Discovery` — and what
the tray menu sets).
