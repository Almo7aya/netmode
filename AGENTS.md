# AGENTS.md: working on netmode

This is the handover for an agent picking up netmode. Read it before changing anything.
- **What it does:** `README.md` describes every feature, option and the ubus API, and `overlay/README.md` covers the Windows overlay. This file doesn't repeat them.
- **What's here:** the owner's rules, how changes reach the router, where the code and the router's files live, what runs now, and what's open.
- **Machine details:** the router's address, the WAN and tunnel addresses, the relay servers, the gaming PC and where each secret lives are in **`AGENTS.local.md`**. It is git-ignored and never committed. If it's missing, ask the owner.

## The project in one paragraph

netmode is game-aware multi-WAN steering for OpenWrt, built on mwan3. It is written in BusyBox shell, ucode and LuCI JavaScript, plus a small C# app for Windows. It runs on one router: a Raspberry Pi 4 on OpenWrt 24.10 in front of several 4G routers and a phone hotspot. Each WAN has plenty of bandwidth, but its latency collapses as soon as someone downloads on it.

What it does:
- **Game mode:** while a gaming device plays, its game traffic gets a WAN of its own, the *game WAN*, and everyone else moves to the other WANs. When nobody plays, everyone shares every WAN. Playing means UDP to the game ports, read from conntrack every 10 s.
- **Choosing the game WAN:** probe rounds compare the WANs by the round trip to the game server. For Google Cloud and AWS that is the server's cloud region; elsewhere it is ping. `auto` switches only between matches, and the owner can lock a WAN.
- **Relays as game WANs:** WireGuard tunnels to VPSes in Europe. engarde carries each one over two 4G WANs at once, duplicating every packet. They are *game-only*: they carry the main game and nothing else.
- **Voice chat and more games:** voice chat (Discord's ports) follows the game's WAN but never goes into a relay. **More games** (e.g. Minecraft on a Realm, over TCP) get their own game WAN.
- **The background processes:**
  - `netmode-daemon` decides and probes;
  - `netmode-sampler` takes 1 s samples for the live graphs;
  - `netmode-relaywatch` restarts an engarde client whose path went dead.
- **Front ends:**
  - LuCI pages: dashboard, full-screen monitor, match reports and settings;
  - a Telegram bot and a CLI;
  - `/cgi-bin/netmode-ping`, which feeds the Windows overlay (`overlay/`). The overlay shows the game WAN's ping on top of the game.

There is one owner, one router and one gaming PC. The repo is **public** on GitHub (`origin`, branch `main`), so everything machine-specific stays out of it.

## Hard rules (the owner's)

1. **Ask before rebooting anything or running WAN checks.**
   - Reboots: the Pi and every 4G router.
   - WAN checks:
     - `mwan3 interfaces`, `mwan3 use <wan> …`, `mwan3 ifdown` / `ifup`;
     - pings or curl bound to a WAN device or sent through a tunnel;
     - traceroute and mtr.
   - Never chain a reboot or a check into the same command as a test, even when the test leaves something that needs one. Stop, say what's needed and why, and wait.
2. **Right before every restart, check that no game or match is live.**
   - Check before each restart, not once per batch. "Nobody's playing" from the owner is only true at that moment: once, a match started ten minutes after they said it.
   - Restarts here include:
     - `deploy.ps1` and `install.sh`;
     - `/etc/init.d/netmode restart` or `reload`;
     - `mwan3-rules apply` or `check` (they restart mwan3);
     - `/etc/init.d/engarde restart`, and network, firewall or pbr reloads;
     - `netmode-relaywatch` restarts;
     - `netmode gw <wan>`, because it moves running matches;
     - limiter or dashboard restarts on a relay VPS.
   - **On the router**, in `/var/run/netmode/status.json`: `match` must be `null`, `playing` `false` and `udp` `0`.
     - `playing` stays true for `hold` seconds (150 here) after the game closes. That's only the timer; wait it out.
   - **On a relay VPS that runs the dashboard:** its live file must list no games (see `AGENTS.local.md`).
   - **If a match is live,** wait or ask. Restart engarde or switch the game WAN during a match only when the owner says so: the game freezes for a second or two.
   - **`mwan3 restart` drops running TCP game connections** (a Minecraft Realm), because it deletes and re-adds mwan3's route tables.
     - So rebuild the rules only between sessions.
     - Flipping netmode's switches (the ipsets) is harmless.
3. **Mobile data budget: about 40 MB a day** for all background measuring together. That covers probes, live pings, the bot's polling, mwan3 tracking of WANs and relays, and relay status fetches.
   - Estimate the daily cost of anything new that measures or polls over a WAN.
   - Keep netmode's gating: full rate only while someone plays or a dashboard or the overlay is open; long intervals otherwise.
   - Anything sent through a relay costs twice, because engarde sends every packet over two WANs.
4. **Ping tests run on the quietest WAN, without draining it** (the owner's rule since 2026-12-12).
   1. Check that no match is running.
   2. Measure each WAN's traffic over about 10 s.
   3. Ping with `-I <device>` on the quietest line that works.

   `quietping.sh` in the owner's notes folder does exactly this (see `AGENTS.local.md`).
   - **Relay tests:** use the two WANs that relay rides on. The other WANs take different routes.
   - **Draining a WAN** (`mwan3 ifdown`) is only for mtr, or for when every line is busy. Never drain the game WAN. When you drain:
     - Add a source rule: a table with the WAN's default route, plus `ip rule from <its address>`. Without it the trace leaves through another WAN.
     - Check that hop 1 is that WAN's own gateway.
     - Restore with `mwan3 ifup` from a trap *and* from a background failsafe, so a dropped SSH session can't leave the WAN out. `drainping.sh` has the failsafe.
   - **One test window decides nothing.** The routes from home change per WAN and per destination within minutes, so repeat at another time of day before concluding.
5. **Relays carry the main game and nothing else.**
   - They are `game_only` and never auto candidates, unless the owner says otherwise. They are never a voice or "more game" WAN. The daemon and `mwan3-rules` already enforce this; keep it so.
   - **Host-route leaks:** when netifd starts a tunnel while the normal WANs reload, it can pin that tunnel's endpoint host route to a relay.
     - It happened once: a VPN's whole traffic rode the relay's capped queue and wrecked match ping.
     - The daemon's `guard_relays` now deletes such routes every tick, and `wg_main` has `nohostroute` set.
     - Avoid full network restarts.
6. **Every engarde client must exclude every other tunnel.**
   - engarde adds any interface that has an address as a path. Without the exclusion, one relay rides inside another; it once made a relay look 40 ms slower.
   - When any tunnel is added or removed (WireGuard, Tailscale, a new relay), update `excludedInterfaces` in *every* client config.
7. **Secrets never get printed, logged, committed or copied anywhere, not even into `AGENTS.local.md`.** Only paths appear in docs. That covers:
   - the Telegram bot token, chat id and user ids in `/etc/config/netmode`;
   - WireGuard private keys: in `/etc/config/network`, in the `.key` files beside the engarde configs, and in the relay VPSes' own key files;
   - the relay dashboard's password and the SSH key;
   - copies of these inside the `/root/netmode-bak-*` backups.

   `uci show netmode` and `uci show network` print them. Always mask the output; the commands are in `AGENTS.local.md`.
8. **The repo is public. Commit and push only when the owner asks.**
   - **Before every push,** scan the diff and the new history for:
     - IP addresses: LAN, tunnel, VPS and game servers;
     - domains and hostnames;
     - the owner's WAN labels and the relays' cities or providers;
     - device names;
     - tokens and keys.

     Code and README use documentation-style placeholders only.
   - **Staging:** stage explicit paths, never `git add -A`. `AGENTS.local.md` and `overlay/dist/` are git-ignored; keep them so.
   - **Subject style,** from `git log`: what changed, in plain words, as a short list or `Area: what changed`. For example, "Telegram bot: commands, buttons and in-match WAN suggestions".
   - **README:** keep it in step with every user-visible change (options table, defaults, layout).
9. **Back up before changing the router.**
   - Copy the configs and files you'll touch into `/root/netmode-bak-<yyyymmdd>/` first. That's the existing pattern; say where in your report.
   - `install.sh` also keeps the last five copies of `/etc/config/mwan3` in `/etc/netmode/backup/`.
10. **No fake data in the stats.**
    - The match reports (`/etc/netmode/matches.jsonl`) and the relay VPS dashboard describe real play only.
    - Prefer tests that don't register as game traffic. When one does, back the file up, then remove its entries.
11. **Ask before anything destructive or outward-facing:**
    - ordering, resizing or destroying a VPS;
    - support tickets;
    - deleting match history;
    - publishing;
    - changing the other tunnels that share a relay VPS;
    - deploying the planned engarde replacement (see "Open items").
12. **The owner's working habits:**
    - Write reports and drafts as local Markdown files in the owner's notes folder, never in Claude Docs or another service.
    - Some tasks need the owner's browser (a provider console, the LuCI pages). If the browser extension isn't connected, ask the owner to reconnect it; don't build a workaround.
    - THE FINALS runs on the gaming PC, which is also the PC you work on. While it runs, build at low priority and never open windows on the owner's screen.

## Day-to-day workflow

Run these from the repo root in PowerShell, on the gaming PC:

```powershell
$env:NETMODE_ROUTER = '<user@router>'   # from AGENTS.local.md
.\deploy.ps1 -DryRun     # prints the mwan3 rules this tree would build, on a copy of the live config; changes nothing
.\deploy.ps1             # full install / upgrade: it restarts things, so check rule 2 first
```

**What `deploy.ps1` does:**
1. **Builds the overlay** with `overlay\build.ps1` when the .NET SDK is there. If the build fails, it warns and ships without the overlay; the router keeps its old copy.
2. **Copies the package:** it packs `files/`, `install.sh`, `uninstall.sh` and the exe, copies them with `scp -O`, and unpacks them into `/tmp/netmode-src-<time>` on the router.
3. **Runs `install.sh` there**, which:
   - strips CRs and checks for mwan3, ipset, conntrack, jsonfilter and ubus (curl and ucode are optional);
   - backs up `/etc/config/mwan3`;
   - keeps an existing `/etc/config/netmode`, and fills `wans` and `weight` only when they are empty;
   - copies every file, sets modes and lists the paths in `/etc/sysupgrade.conf`;
   - enables and restarts `netmode` and `netmode-relaywatch`;
   - runs `mwan3-rules check`, which rebuilds the rules and restarts mwan3 only when the devices, WANs, weights or ports changed;
   - reloads rpcd, clears LuCI's caches and touches the package database so browsers load the new JS;
   - prints `netmode status`.

`deploy.sh` does the same from Linux or macOS, without the overlay.

**Single-file updates** are how most changes have gone out, because they need fewer restarts.
- The router has no `install` command and no sftp-server. Copy with `scp -O`, then run `sed -i 's/\r$//'` on the file, and `chmod 755` on scripts.
- The CLI, the init script and the config are all named `netmode`. Copy them under distinct names, then move them into place.
- Then, depending on what changed:

| Changed | Then |
|---|---|
| LuCI JS under `www/luci-static/` | `rm -f /tmp/luci-indexcache*; rm -rf /tmp/luci-modulecache; touch /usr/lib/opkg/status`. No restart. Without the touch, browsers keep the old module |
| `usr/libexec/rpcd/netmode`, the ACL or the menu | `/etc/init.d/rpcd reload`, plus the cache clear above for the menu |
| `www/cgi-bin/netmode-ping` | nothing |
| `netmode-daemon`, `netmode-sampler`, `netmode-bot`, `common.sh`, `regions`, `notify` | `/etc/init.d/netmode restart` (rule 2). The daemon carries its state over a restart. It does *not* rebuild the mwan3 rules |
| only the sampler | kill its pid (from `ubus call service list '{"name":"netmode"}'`). procd respawns it; only the live graphs notice |
| `mwan3-rules`, or a setting in its signature (devices, WANs, weights, game-only, depends, ports, voice, more games) | `/usr/libexec/netmode/mwan3-rules check` (`apply` forces a rebuild). It restarts mwan3, so only between sessions |
| `netmode-relaywatch` or its init script | `/etc/init.d/netmode-relaywatch restart`. `netmode restart` doesn't touch it |
| other settings in `/etc/config/netmode` | nothing: the daemon re-reads them every tick, and `kill -USR1 $(cat /var/run/netmode/pid)` applies them at once. `/etc/init.d/netmode reload` (LuCI's Save & Apply) also runs `mwan3-rules check` |

**Checking, read-only:**
- **State:** `netmode status`, `netmode matches 10` and `/var/run/netmode/status.json`.
- **Log:** `logread -e netmode | tail`. The log buffer holds a few hours at most.
- **Rule signature:** `uci get mwan3.nm_gpc_default.netmode_sig` shows the settings the live rules were built from.
- **Relay health:**
  - `/var/run/netmode/relaywatch-<wan>.paths` lists, per path, the local address and the packets sent and received since the last look.
  - Run `conntrack -L -p udp --dport <engarde port>` twice, a few seconds apart. Every flow's reply counters must grow.
- **Leaks into a relay:**
  - `ip -4 route show table all dev <relay>` must show only its default routes and its own /30.
  - wanscope, the owner's bandwidth monitor, shows what each WAN carries.

**Dry runs and offline checks** (no restarts, no WAN traffic):
- `mwan3-rules dry`, or `deploy.ps1 -DryRun`, builds into `/tmp/ucitest` and prints the rules and policies in order.
- `netmode-relaywatch --dry` with `FAKE_DEAD='<local addresses>'`, `FAKE_DOWN=<local address>` and `STEP=2` plays dead or down paths. BusyBox has no `timeout`: run it in the background and kill it.
- The overlay:
  - `--demo` shows made-up pings;
  - `--snapshot file.png` draws every state into a picture;
  - `--snapshot-live file.png` draws 6 s of the real router into a picture.

  Neither snapshot option shows anything on screen.

### Adding or removing a relay

The templates are two scripts on the router:
- `/root/pi-relay4.sh` added relay4 on 2026-12-09;
- `/root/pi-rm-relay3.sh` removed relay3 on 2026-12-12.

Both abort when a match is live, back up first, and check again before restarting.

To add a relay:
1. **Engarde client:** create `/etc/engarde/client-<name>.yml` with:
   - a free `listenAddr` port on localhost and the VPS's `dstAddr`;
   - `interfaceLabels` (device → WAN name) for its two WANs;
   - `excludedInterfaces`: loopback, the LAN device, the other WAN devices, and every tunnel, itself included.

   Add the new tunnel to every other client's list too (rule 6). The engarde init script runs one procd instance per client file, named after the file.
2. **Network:** a WireGuard interface:
   - a /30, MTU 1360, and a metric after the other relays;
   - its peer at the engarde listen port on localhost, all addresses allowed with `route_allowed_ips`, and keepalive 15.

   Its private key goes in a `.key` file next to the engarde configs and into UCI. Never print it.
3. **Firewall, pbr and mwan3:**
   - add it to the firewall's wan zone;
   - add it to pbr's `ignored_interface`;
   - add an mwan3 interface that tracks the VPS's tunnel address.
4. **netmode:**
   - add `wans`, `game_only`, `depends '<relay>:<wanA>,<wanB>'`, `label`, `relay_status` and `relay_engarde`;
   - add `relay_dash` only where the VPS runs the dashboard;
   - don't add it to `cands`.

   WAN names must stay at 7 characters or fewer. netmode's mwan3 names are a prefix plus the WAN name, and mwan3 silently skips rules and policies whose names are longer than 15 characters.
5. **Apply, in this order,** right after checking that no match is live:
   1. `/etc/init.d/engarde restart` (every relay blips for 1–2 s);
   2. `ubus call network reload`;
   3. `/etc/init.d/firewall reload` and `/etc/init.d/pbr reload`;
   4. `/usr/libexec/netmode/mwan3-rules apply` (restarts mwan3);
   5. `/etc/init.d/netmode restart` and `/etc/init.d/netmode-relaywatch restart`.
6. **Checks.** Pings through the tunnel are WAN checks, so rule 1 applies.
   - engarde is listening;
   - `wg show <relay>` shows a handshake;
   - mwan3 sees the relay online;
   - no host routes go through it.
7. **Making it the game WAN** (`netmode gw <relay>`) is the owner's call, between matches.

To remove a relay, do the same in reverse:
- run `ifdown <relay>` before the engarde restart;
- afterwards, destroy the leftover `nm_*_<relay>` ipsets and delete `/var/run/netmode/relaywatch-<relay>.*`.

The VPS side isn't in this repo; it's in the owner's limiter project (see `AGENTS.local.md`). It covers:
- the WireGuard interface `wgnm` and the engarde server;
- the adaptive limiter and its status page;
- the shaper and the dashboard.

### The overlay

- **Build:** `overlay\build.ps1` makes `overlay\dist\NetmodeOverlay.exe`.
  - It's WPF on .NET Framework 4.8, compiled with the .NET SDK's `csc` against the Framework's own assemblies. Nothing is downloaded.
  - `dist/` is git-ignored.
- **The owner runs the overlay straight from `overlay\dist`.** While it runs, the exe is locked, the build fails and `deploy.ps1` ships without it. Ask the owner to quit it from the tray first.
- **While the game runs:** build at low priority (`cmd /c start /low /wait /b …`), and check the result with `--snapshot` instead of opening it.
- **The router's copy:** `/www/netmode/NetmodeOverlay.exe`, offered by the dashboard's **⬇ Overlay** button.

### Shell gotchas

- **PowerShell → ssh:**
  - Pass the remote command as one single-quoted PowerShell string. An escaped `\"` inside a double-quoted string gets mangled.
  - Piping text into `ssh` appends `\r` to every line. Strip it with `tr -d '\r'` on the far side.
- **BusyBox** has no fractional `sleep`, `usleep`, `pkill`, `timeout` or `install`.
- **`/tmp` on the router is RAM** and is wiped on reboot. Copy test scripts there again each time, and keep the durable copies in the owner's notes folder.
- **mwan3's name limit** is 15 characters (see above). `mwan3-rules` logs any name that's too long.
- **`netmode restart` is not `reload`:** restart doesn't rebuild the mwan3 rules; reload does (`mwan3-rules check`).

## Where things live

### Repo

| Path | What |
|---|---|
| `files/usr/sbin/netmode-daemon` | Runs every `interval` s and makes the decisions. It does detection from conntrack, picks the active game, and turns game mode on and off by flipping the ipset switches. It also runs the probe rounds and the auto-switch rule, learns the game server and probe target, looks up regions, and writes the match reports. It sends the Telegram events, sets the voice WAN, moves flows, runs `guard_relays`, and writes `status.json`. `SIGUSR1` makes it re-read the config at once |
| `files/usr/sbin/netmode-sampler` | 1 s samples: the gaming devices' game traffic, and a ping through the game WAN only while a dashboard or the overlay asks. Fetches the relay status page while a dashboard is open |
| `files/usr/sbin/netmode-relaywatch` | Runs one watcher per `relay_engarde` entry (`RELAY=<wan>`) and reads the engarde flows every 10 s. A path that sends but gets nothing back for 30 s gets only its own client's engarde instance restarted: between matches (during one, an alert, then the restart after it), then checked and reported on Telegram. It waits an hour after a restart that didn't help, ignores paths whose WAN mwan3 reports as down, and restarts at once when every path is dead |
| `files/usr/sbin/netmode-bot` | The Telegram bot (ucode): commands, buttons, pairing, long polling |
| `files/usr/sbin/netmode` | The CLI: `status`, `auto` / `game` / `all`, `gw auto` / `gw <wan>`, `matches [n]` |
| `files/usr/lib/netmode/common.sh` | Shared shell code: reading the game flows from conntrack (`game_flows`, `game_delta`) and the "more games" spec |
| `files/usr/libexec/netmode/mwan3-rules` | Builds netmode's mwan3 policies and rules (`apply`, `check`, `dry`, `remove`) |
| `files/usr/libexec/netmode/regions` | Google Cloud and AWS address ranges and the region lookup (ucode), refreshed weekly |
| `files/usr/libexec/netmode/notify` | The Telegram sender |
| `files/usr/libexec/rpcd/netmode` | The ubus API for LuCI: `status`, `live`, `history`, `matches`, `set`, `clear_matches`, `notify_test`, `vps` |
| `files/www/cgi-bin/netmode-ping` | The overlay's read-only JSON, LAN only and without a login. Each request keeps the 1 s ping going for 10 s |
| `files/www/luci-static/resources/netmode/ui.js` | Shared LuCI code: controls, charts, the live board |
| `files/www/luci-static/resources/view/netmode/` | The `dashboard`, `monitor` (full screen), `matches` and `settings` pages |
| `files/www/luci-static/resources/view/status/include/15_netmode.js` | The Status → Overview widget |
| `files/etc/init.d/netmode`, `netmode-relaywatch` | The procd services. `netmode` starts at 18, before mwan3, and creates the ipsets; `netmode-relaywatch` starts at 96, after engarde |
| `files/etc/config/netmode` | The default settings, with comments. The router's own config is never overwritten |
| `install.sh`, `uninstall.sh`, `deploy.ps1`, `deploy.sh` | See "Day-to-day workflow" |
| `overlay/` | The Windows overlay: `src/App.cs` (tray, watching for the game), `Feed.cs` (the router feed), `Overlay.cs` (drawing), `Settings.cs` |

**How the switching works** (`mwan3-rules` and the daemon together):
- **Ownership:** netmode owns every mwan3 section named `nm_*`, plus the rule `default_rule_v4`, which it re-creates last.
- **Policies:**
  - `nm_all`: every normal WAN;
  - `nm_game_<wan>`: that WAN first, the others as fallback;
  - `nm_oth_<wan>`: every normal WAN except that one and the WANs it depends on.
- **Rules,** first match wins:
  1. voice (`nm_v_*` or `nm_voice`);
  2. more games (`nm_x<n>_*`);
  3. QUIC (`nm_qg_*`, `nm_quic_all`);
  4. the gaming devices' game UDP (`nm_gpc_*`);
  5. everyone else in game mode (`nm_og_*`);
  6. `default_rule_v4`.
- **Switches:** each per-WAN rule matches an ipset. The daemon turns a switch on by filling it with the two halves of the IPv4 space, and off by flushing it:
  - `nm_gw_<wan>`: the main game's WAN;
  - `nm_g_<wan>`: game mode on that WAN;
  - `nm_vw_<wan>`: voice chat;
  - `nm_xw<n>_<wan>`: the n-th more game.
- **So switching never restarts mwan3;** only rebuilding the rules does. The build signature sits in `mwan3.nm_gpc_default.netmode_sig`.
- **The rules steer new connections only.** mwan3 keeps a connection on the WAN it started on.
  - So when `nm_g_<wan>` turns on (game mode starts, the game WAN changes, or the daemon restarts in game mode), `clear_wan` in the daemon deletes from conntrack every TCP/UDP flow whose reply comes back to that WAN's address. For a relay, it uses the WANs the relay rides on. The next packet is routed again, onto the other WANs.
  - It skips the gaming devices' own flows, the relays' engarde server (`relay_engarde`) and private destinations. The log line is "game mode on <wan>: moved N connections…".
  - UDP carries on from the new public IP; TCP breaks once and reconnects. `clear_game_wan 0` turns it off.
  - Added 2026-12-16 after the owner saw others on the game WAN. The router's own wg_main tunnel had sat on `wan1` at about 8 Mbit/s during a match.
- **The router's own per-WAN traffic keeps its WAN** (`guard_out` in the daemon, run at start and every tick, rebuilt every minute when addresses or marks change).
  - The problem it fixes: `ping -I`, traceroute and engarde's per-WAN sockets leave with one WAN's address. mwan3's OUTPUT hook still ran them through the balancing and game-mode rules, which marked them for another WAN. The kernel then found no route through that WAN's gateway for the bound device and sent the packet on-link, so it reached whichever modem answered ARP for the internet address. Found 2026-12-16:
    - in game mode, every `wan1` probe and live ping went through the *old* router;
    - two relay paths depended on ARP luck.
  - **What it does, part 1:** a chain `netmode_out` (mangle OUTPUT, kept ahead of `mwan3_hook`) marks the router's ICMP, traceroute UDP 33434–33534 and UDP to the `relay_engarde` servers with the mark of the WAN whose source address they carry. The marks are read from `mwan3_iface_in_<wan>`.
  - **What it does, part 2:** Tailscale's own traffic has the bypass mark `0x80000/0xff0000`, which Tailscale's rule (pref 1310) sends to the main table, where `wan1` had the lowest metric. Rules at pref `1300 + id` (`fwmark 0x80000|mark/0xff3f00 lookup <id>`) send it to the WAN mwan3 chose.
  - `uninstall.sh` removes both.
  - Probe results for plain WANs before 2026-12-16 may have measured the wrong modem. Relay probes went through the tunnel and were right.
- **The probe target belongs to the game WAN it was learned through.**
  - The target file (`target`, `target.<id>`) has a fifth field, `TGW`: that game WAN.
  - While someone plays, the daemon learns again when the server is new *or* the game WAN differs from `TGW`. `l_asked` is `server@gw`, so each pair is asked once.
  - A learn result that comes back after the game WAN changed is dropped, and learning starts again through the new one.
  - `fallback_target` skips an edge router learned through another WAN.
  - Why (2026-12-16): the edge learned on `wan1` was YemenNet's own border router. After a switch to a relay mid-match, the fallback would have pinged it from Europe, and the overlay would have shown a number unrelated to the game. An old 4-field file reads as `TGW=-`, which makes the daemon learn once more.

### Router layout (paths only)

| Path | What |
|---|---|
| `/etc/config/netmode` | The settings, including the Telegram secrets (rule 7) |
| `/etc/netmode/` | The main game's `gw`, `target` and `region`; each more game's `gw.<id>`, `target.<id>` and `region.<id>`; `active` and `last`. `matches.jsonl` holds the last 200 match reports, which are real history. `regions/` holds the cloud ranges and `backup/` the mwan3 configs |
| `/var/run/netmode/` | The status: `status.json`, `live` (1 s samples, 15 min), `hist` and `probehist` (3 h), `probe`, `state`, `game`, `labels`, `names`, `voice`. `viewer` and `viewer_ping` mean a dashboard or the overlay is watching. Also `relay_status*`, `relaywatch-<wan>.*`, `vps.<n>` (the dashboard cache), `bot.*` and `pid` |
| `/etc/engarde/client-<name>.yml`, `/etc/engarde/<relay>.key` | One engarde client per relay, and the relay's WireGuard key (secret) |
| `/etc/init.d/engarde` | Runs one procd instance per client file (start order 94) |
| `/www/netmode/NetmodeOverlay.exe` | The overlay download |
| `/root/netmode-bak-<date>/` | The backups taken before each change (they hold secrets too) |
| `/root/pi-relay4.sh`, `/root/pi-rm-relay3.sh` | The scripts that last added and removed a relay |
| `/etc/sysupgrade.conf` | Lists netmode's paths, so a sysupgrade keeps them |

### Related, outside this repo

- **The owner's limiter project** holds everything on the relay VPSes: WireGuard `wgnm`, the engarde server, the adaptive limiter `relay-autorate2` and its status page, `relay-shape`, and the `relay-dash` dashboard. netmode only reads their status pages.
- **wanscope** is the owner's bandwidth monitor on the same router (a public repo). Its view of what each WAN carries found the relay leak.
- **pbr** routes some services through the `wg_main` VPN. The relays are in its `ignored_interface`.
- **MatchPing** is a separate, unrelated overlay project. No netmode code or mentions go there.
- **The pingless fork (`openlag-fwd`)** is a router-side transport planned to replace engarde. It's built and tested off the router but not deployed, and on hold until the owner says.
- **The owner's notes folder** holds the test scripts (`quietping.sh`, `drainping.sh`, `relay-candidates.hosts`), the relay measurements and the provider ticket draft. The path is in `AGENTS.local.md`.

## Product decisions to respect

- **Game detection is an allow-list of game ports** (`game_port`), never "all UDP minus exceptions".
  - Why: a VPN once switched game mode on and was learned as the game server, and the exclusion list kept missing new apps.
  - If a game's matches stop triggering game mode, add its port.
  - THE FINALS' matches use UDP ports in 7000–7999, on the developer's own servers and on Google Cloud. 7600 stays out: it carries the game's region pings.
- **Relays are for the main game only** (rule 5), and they're picked by hand. `auto` chooses among the direct WANs in `cands`.
- **`auto` switches only between matches.** During a match, a faster WAN is offered on Telegram with a Switch button (`match_switch ask`), and the owner decides.
- **Voice chat follows the game** (`voice_wan game`): the active game's WAN, or, when that's a relay, the best of the WANs the relay rides on. Never the relay itself.
- **Each more game has its own game WAN,** and its TCP connections are never moved. Once a more game's session is over, the main game is the active one again.
- **Measure only when it's useful** (rule 3): probes every 60 s while active and every 15 min when idle; live pings only while someone watches.
- **Match reports are real play only** (rule 10).
- **The overlay never touches the game process.** It doesn't inject or read memory; it only looks for the process name. It is click-through. It reads a read-only, LAN-only endpoint without a login, which says no more than the ping, the mode, the game WAN and the round trips.
- **IPv4 only.**
- **Copy** (README, UI, Telegram): plain English, sentence case, British spelling, no marketing tone.
  - Say what happens, and name things the way the user sees them.
  - Match the README's voice, and use the WAN labels in messages.

## External services and routes, the gentle way

- **The home ISP's routes** depend on the WAN and the destination, and they change within minutes.
  - ICMP results are only a guide: a relay's UDP flow can land on a different path.
  - Some evenings a group of destinations sits behind one congested link at about 790 ms.
  - Don't conclude anything from one window.
- **The relay VPSes and provider accounts are the owner's.**
  - Orders, cancellations, IP changes and tickets happen only when they say so.
  - Payments and 3-D Secure checks are theirs to do.
- **The limiter on each relay VPS** caps the tunnel at about 1.2–3 Mbit/s, so a match join's download flood can't choke the 4G links.
  - A relay without a limiter of our own failed the join test.
  - Don't remove it.
- **Telegram:** long polling while active, one check every 5 minutes when idle.
- **Cloud ranges** (Google Cloud, AWS): downloaded on first use and refreshed weekly.

## Current state (2026-12-14)

- **Repo:** committed and pushed on 2026-12-14 in `a0d380c`, which caught the repo up with what the router had run since November:
  - `voice_port` and `voice_wan game`: Discord is routed with the game and follows it;
  - more games: `config game` sections, TCP, their own game WAN, the active game, and the return to the main game after a session; also the port-range fix;
  - `guard_relays` and the game-only rules;
  - `netmode-relaywatch`: one watcher per relay, awareness of WANs that are down, and the "every path is dead" case;
  - the overlay served by the router, and more overlay lines;
  - the CLI's per-game status;
  - the README for all of it.

  A follow-up commit replaced the router's real LAN address in the deploy scripts' example comments with a placeholder.
- **The router runs exactly what's committed.**
  - This was checked by checksum on 2026-12-14 for every file under `files/`. The two relaywatch files differ only by a trailing newline.
  - On 2026-12-16, `clear_game_wan` was deployed: `netmode-daemon` and `settings.js` were copied over, and only `/etc/init.d/netmode` was restarted. The old copies are in `/root/netmode-bak-20261216/` on the router. It was committed and pushed the same day in `0478f64`.
  - Later that day, `guard_out` was deployed the same way (the daemon only, after a match ended). The previous daemon is `/root/netmode-bak-20261216/netmode-daemon.clear_game_wan`. It touches `netmode-daemon`, `uninstall.sh`, the README and this file, and was committed and pushed the same day.
  - Then, the same night, the probe target learned again per game WAN (`TGW`). Daemon only; the previous daemon is `/root/netmode-bak-20261216/netmode-daemon.guard_out`. Deployed at 01:21 after a match ended, then committed and pushed.
  - `/etc/config/netmode` is the site's own config.
  - The router's overlay download is one build older than `overlay\dist`. It lacks the 2026-11-13 change that also matches the game's process name with a suffix.
- **WANs:**
  - `wan1`–`wan4` are 4G routers, and `wwan` is a phone hotspot.
  - Two relays: `relay2` rides `wan1` + `wan4`, and `relay4` rides `wan2` + `wan3`.
- **Settings:**
  - `game_only relay2 relay4` and `cands wan1 wan4`;
  - game ports 7000–7599 and 7601–7999;
  - `voice_wan game`, `hold 150` and `min_match 45`;
  - Telegram on, with `match_switch ask`.
- **More games:** one, Minecraft (TCP 25565 and 30000–30999), with its WAN locked to `wan1`.
- **The game WAN is locked to `wan1`.**
  - It was switched from `relay4` in the middle of a match, at about 04:00 local on 2026-12-13. Who switched it and why isn't recorded.
  - Before that, `relay4` had been the game WAN since 2026-12-09, with matches averaging about 115–122 ms and no loss.
- **Relay history:**
  - `relay2` since October 2026.
  - `relay3` was added on 2026-12-08 and removed on 2026-12-12. Its server is gone; the tunnel subnet and engarde port it freed are noted in `AGENTS.local.md`.
  - `relay4` was added on 2026-12-09, and it was the best of the three relays in the tests.
- **Latest probe round** (2026-12-14, about 19:20 local, ICMP to the game server), p20 in ms:

  | `wan1` | `wan2` | `wan3` | `wan4` | `wwan` | `relay2` | `relay4` |
  |---:|---:|---:|---:|---:|---:|---:|
  | 110 | 105 | 253 | 120 | no reply | 178 | 183 |

  In the four rounds before it, `relay4` was 108–120 ms and `wan3` 109–125 ms. Both relays' engarde paths were answering.

### Known issues

1. **`relay2`'s route.** Since 2026-12-06, the route from home to its VPS takes a detour through the provider's upstream.
   - That's about 50 ms more: about 150–180 ms since, against 95–103 ms before.
   - A ticket has been open with the provider since 2026-12-08. Details are in `AGENTS.local.md`.
2. **`wan1` is flaky.**
   - It has had spells of multi-second ping (2–3 s on 2026-11-14), and of 200–500 ms to some destinations while the other WANs were fine.
   - It takes different routes from `wan2` and `wan3`.
   - It's now both the game WAN and the voice WAN.
3. **engarde dead paths.**
   - A 4G router's stale NAT mapping can leave one path sending with nothing coming back, so the relay quietly runs on one link. After a reboot, every path can start dead.
   - `netmode-relaywatch` handles both cases. To spot it by hand: the engarde flows' reply counters stop growing.
   - A path that answers, but slowly (the congested link above), is *not* caught: relaywatch only looks for replies.
4. **`wwan`** didn't answer probes on 2026-12-14. This hasn't been looked into, because a WAN check needs the owner's OK.
5. **THE FINALS' AWS servers:** their port isn't known. The game's own UDP to an AWS region on a high port rides the normal WANs, on purpose.
6. **Embark's servers don't answer every ping.** Checked on 2026-12-16:
   - **Since about 22:00 local on 2026-12-15, they ignore pings from the internet at large.** Public probes (Globalping) in four European cities got nothing, and neither did either relay server.
   - **It isn't the route.** Google's edge answers on every path. The traces from `wan3` and `wan4` are identical up to the ISP's border.
   - At 21:48 the server then in use (`.134`) still answered `wan4` and both relays.
   - They still answer the home lines `wan1`–`wan3`, but not `wan4`, although `wan3` and `wan4` share a /21. Most likely Embark only answers source IPs it knows from players' traffic.
   - So in matches `wan4` and the relays show no reply, and comparing them needs another target. Not fixable on our side.
   - It's unknown whether `wan4` would carry the game. Two game-port flows from a LAN device left on `wan4` unanswered that night. Test before locking the game WAN to `wan4`.

### Open items

1. **The game WAN stays locked to `wan1`.** The owner decided this on 2026-12-14. Don't move it unless they ask. If the relays get faster again, mention it.
2. **Keep the repo in step with the router.** After a deploy, offer to commit and push; do it once the owner says so, after the scan in rule 8.
3. **Refresh the router's overlay download:** with the next `deploy.ps1` (the overlay closed), or by copying the exe.
4. **`relay2`:** follow the provider ticket (in the owner's browser), or ask whether to retire `relay2` now that `relay4` is faster.
   - Its VPS also runs the dashboard and other tunnels, so retiring the relay doesn't mean removing the server.
5. **Cheaper relay candidates** were found by ping only. Their own routes to the game servers and how they handle UDP are untested. Nothing to do unless the owner asks.
6. **The engarde replacement** (the pingless fork) is on hold.
7. **An idea, not started:** relaywatch could also flag a path that answers but is far slower than its twin. Ask before building it.

## When unsure

Ask the owner. They prefer a short question to a wrong guess on anything that restarts, switches, measures over the WANs, costs money or goes outside the house. For everything else, act, then say plainly what was done and what wasn't.
