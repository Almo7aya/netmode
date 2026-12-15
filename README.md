# netmode

**Game mode for multi-WAN OpenWrt routers.** While someone plays, their game traffic gets a WAN of its own and
everybody else moves to the other WANs — so downloads, streams and video calls can't queue in front of game
packets. When nobody plays, everyone shares every WAN again.

netmode sits on top of [mwan3](https://openwrt.org/docs/guide-user/network/wan/multiwan/mwan3): it builds its own
mwan3 policies and rules and flips them with ipsets, so switching is instant and needs no mwan3 restart. It comes
with a LuCI dashboard (live graphs, controls, a full-screen monitor), match reports, a settings page and an
optional Telegram bot.

It was built for a Raspberry Pi 4 running OpenWrt 24.10 in front of several 4G routers, where the WANs are
plentiful but each one's latency collapses as soon as somebody downloads on it.

## How it works

| | 🎮 Game mode (a gaming device is playing) | 🚀 All-WANs mode (otherwise) |
|---|---|---|
| Gaming devices' game traffic (UDP) | **the game WAN** (other WANs only as fallback) | the game WAN (ready for the next match) |
| Everyone else, plus the gaming devices' TCP / QUIC | **every WAN except the game WAN** | **every WAN** |

(With `game_all_traffic` on, *everything* the gaming devices send uses the game WAN, so a game's backend and its
match server see the same public IP. Their voice chat — `voice_port`, Discord's by default — takes the game WAN
too, without counting as a game.)

When game mode starts or the game WAN changes, the connections already running on that WAN, other than the gaming
devices' own, are moved off it too (`clear_game_wan`); mwan3 alone would leave them there until they end.

The router's own traffic that belongs to one WAN keeps that WAN: netmode's probes and live pings, its traceroute
and a relay's engarde paths (a chain `netmode_out` ahead of mwan3 gives them the mark of the WAN whose address
they carry). Otherwise game mode or the balancing could mark them for another WAN, and the kernel would send
them out on-link, to whichever modem answers ARP: a probe of one WAN would measure another. Tailscale's own
traffic, which Tailscale's routing rule otherwise keeps on the first WAN, follows mwan3 like everything else.

- **Detection** — every 10 s netmode reads the gaming devices' UDP uploads to the **game ports** (`game_port`, by
  default 7777: The Finals' match servers) from conntrack. Nothing else counts: a VPN tunnel, voice chat or a
  download is never taken for a game. From 8 KB per 10 s a device counts as playing, so game mode is on as soon as
  a match starts loading. Game mode ends 100 s after the last busy interval.
- **Choosing the game WAN** — netmode learns each match's server (the flow that moves ≥ 100 KB in 10 s) and looks
  up its cloud region in Google Cloud's and AWS's published address ranges. It then compares the WANs by the
  **round trip to that region** through each of them (HTTPS requests to Google's per-region test endpoint, or TCP
  handshakes with the AWS region) — a fair comparison for every WAN, a relay abroad included. For servers
  elsewhere it falls back to ping (the server, or the last router in front of it that answers, or
  `default_target`). Score = 20th-percentile round trip + 2 × loss %. That target is learned through the game WAN,
  and again whenever the game WAN changes: through a relay the path and its routers are different.
- **Switching** — `auto` switches only between matches, after another candidate has been ≥ 15 ms better for 3
  rounds in a row. You can **pick a WAN yourself** at any time: it applies at once and moves running matches
  there (their conntrack entries are dropped and the game reconnects through the new WAN — expect a freeze of
  about a second). During a match, when another candidate is clearly faster, netmode asks on Telegram with a
  **Switch** button (`match_switch ask`), switches by itself (`auto`), or waits for the match to end (`off`).
- **Match reports** — per device, while it uploads ≥ 50 KB per 10 s (well above lobby and loading traffic; a
  match ends after 30 s below that): length, game WAN, the game server's cloud (Google Cloud / AWS) and region,
  average / min / max ping, jitter, loss, spikes (≥ 50 ms above the match average), data up and down, the ping
  over the match, and the loading burst: the UDP download from 3 min before the match to 2 min into it, when it
  reaches 300 KB/s (a map download that can choke a mobile link). A table compares the clouds.
- **Live data** — a sampler records each gaming device's UDP upload and download every second (last 15 min) and,
  while a dashboard is open, pings through the game WAN once per second; the daemon keeps 3 h of 10 s points and
  every probe round.
- **More games** — besides the main game (`game_port`), `config game` sections add games with their own ports,
  UDP or **TCP**, and their **own game WAN**: e.g. Minecraft on a Realm in another region than the main game's
  servers, where the main game's relay would be a detour. Each game's traffic always takes its own game WAN, from
  its first packet (a TCP connection can't move once it runs, so it is never moved). The game that plays is the
  **active** one: game mode keeps everyone else off *its* WAN, and the probes, the live ping, the overlay and the
  reports ("Minecraft session over") follow it. Once a more game's session is over (`hold` s without its traffic),
  the main game is the active one again, ready for its next match. With `gw_mode auto` a game picks the candidate with the best ping
  to its own server each time it gets a new server (a Realm moves when it restarts), later between sessions.

## Mobile data

Measurements cost data on metered WANs, so netmode measures at full rate only while it's useful — someone plays
(or a match runs, or game mode is forced on) or a Dashboard / Monitor page is open:

| | Active | Otherwise |
|---|---|---|
| WAN probe rounds (~12 KB per WAN for a Google Cloud region, ~1 KB for AWS, 10 small pings otherwise) | every 60 s | every 15 min |
| 1 ping per second for the live graph (~0.6 MB/h) | while a dashboard or the netmode overlay is open | off |
| 5 pings every 10 s for match reports and lag alerts (~0.3 MB/h) | yes | off |
| Telegram bot (~8 KB per poll) | long polling | one check every 5 min (~2 MB/day) |

On a router with five LTE WANs that is about 10 MB a day idle and 5–7 MB per hour of play.

## Telegram bot

1. Create a bot with [@BotFather](https://t.me/BotFather) and copy its token.
2. In **Services → Netmode → Settings → Notifications**, switch the bot on, enter the token, add your Telegram
   `@username` under **Allowed users**, choose the events and save.
3. Open a private chat with your bot and send `/start`. The bot pairs with you: that chat becomes the one it
   talks to, and your numeric user id is added to the allowed users (usernames can change, ids can't).

Instead of pairing you can enter a chat id yourself (a user id, a negative group id or `@channelname`).
The bot (`netmode-bot`, ucode) only answers in that chat, to the allowed users. It long-polls Telegram, so it
needs no open port; it listens continuously while someone plays or within 10 minutes of being used, and checks
every 5 minutes otherwise.

| Command | |
|---|---|
| `/status` | mode, game WAN, ping, who's playing — with buttons for the mode and the game WAN |
| `/mode auto\|game\|all` | set the mode |
| `/wan <name>\|auto` | switch the game WAN now (an auto game WAN stays auto) or let netmode pick |
| `/pings` | the latest round trip through every WAN (to the game region when known) |
| `/matches [n]` | the last match reports |
| `/mute [minutes]`, `/unmute` | pause / resume notifications |

Messages it sends:

```
🎮 Game mode on — PC playing
Game WAN: wan4 (94 ms). Everyone else is on the other WANs.

💡 wan1 is faster than the game WAN wan4 right now: wan1 (92 ms) vs wan4 (140 ms) for the last 3 probe rounds.
Switch the running match? The game freezes for about a second.
[ Switch to wan1 (92 ms) ]  [ Keep wan4 ]

⚠️ Lag on the game WAN wan4 during the match: 820 ms, 20 % loss (bad for the last 30 s).
Fastest other WAN: wan2 (85 ms). Switch the running match? The game freezes for about a second.
[ Switch to wan2 (85 ms) ]  [ Keep wan4 ]

🏁 Match over — PC: 23 min on wan4, server in Warsaw
Ping 96 ms avg (88–160), jitter 4.1 ms, loss 0.0 %, 2 spikes
Data 48.2 MB
```

Buttons expire after 10 minutes; **Keep** silences suggestions for 15 minutes. Changes made from the chat are
confirmed in place (the message is edited), changes made in LuCI or on the router are reported as such.
`netmode-bot --status` posts the status message from the router (e.g. from cron). The token is stored only in
`/etc/config/netmode` on the router.

## A relay as a game WAN

A tunnel to a server abroad (for example WireGuard through [engarde](https://github.com/porech/engarde), which
sends every packet over two WANs at once) can be offered as a game WAN without carrying anyone else's traffic:

1. Make the tunnel an mwan3 interface (e.g. `relay`, tracked through the tunnel) in a firewall zone with NAT.
2. In **Settings → General**: add it to **WANs** and to **Game-only WANs**, and under **Depends on** list the WANs it
   rides on (e.g. `relay:wan1,wan4`), so that while it is the game WAN everyone else stays off those too.

It then appears as a game-WAN button (Dashboard, Monitor, Telegram) and in the probe rounds; `auto` only picks it
when it is listed under **Auto candidates**. A relay never adds bandwidth (engarde duplicates rather than bonds)
and adds the detour to the server's latency; what it can buy is resilience against one link's spikes or loss.

## LuCI

- **Status → Overview → Network mode** — the current mode, mode buttons (Auto / Game / All WANs), game-WAN buttons
  with each WAN's latest round trip, and a one-line summary.
- **Services → Netmode → Dashboard** — state, controls, live tiles and the graphs, refreshed every second:
  game-WAN ping (1 s pings with a 10 s median), each gaming device's UDP upload and download (10 s averages, the
  upload against the game-mode and match thresholds), and every WAN's round trip to the game region; 5 min to 3 h,
  one crosshair across all of them. WANs show their display names (`label`).
- **Services → Netmode → Monitor** — the same live board in full screen for a second (wide) monitor: LuCI's menus
  are hidden and the charts are sized to the window, so everything fits without scrolling (press F11 for a full
  browser window; ✕ goes back). With `relay_dash` set, the relay's last 24 h from the VPS and its latest join sit in
  one line above the charts.
- **netmode overlay** (`overlay/`, a Windows app; **⬇ Overlay** on the dashboard downloads it from the router) —
  on top of the game while it runs: the game WAN ping with the last minute, game mode and the match's time, the
  server's region, game traffic, a relay's limit and the other WANs' round trips. It reads
  `/cgi-bin/netmode-ping` (read-only, no login, LAN only; asking keeps the 1 s ping going for 10 s, and the relay's
  status is fetched at most every 10 s). See [overlay/README.md](overlay/README.md).
- **Services → Netmode → Match reports** — median ping per game WAN, a dot per match, the full list with each
  match's server region, filter by device.
- **Services → Netmode → Settings** — everything below, including picking the gaming devices from the LAN's known hosts.

## Requirements

- OpenWrt (tested on 24.10) with `mwan3`, `ipset`, `conntrack`, `jsonfilter`, `rpcd`, `curl`, ucode and LuCI:
  `opkg install mwan3 ipset conntrack curl`
- mwan3 interfaces already set up (netmode uses them as they are).
- Static IPs (or static leases) for the gaming devices.

netmode owns the mwan3 sections named `nm_*` and **replaces the rule `default_rule_v4`** (it is re-created last, so
rules you placed before it keep priority). The mwan3 config is backed up to `/etc/netmode/backup/` on every install.

## Install

From Windows (PowerShell) or Linux/macOS, with ssh key access to the router as root:

```sh
./deploy.ps1 -Router root@192.168.1.1 -DryRun   # print the mwan3 rules it would build (on a copy of the config)
./deploy.ps1 -Router root@192.168.1.1           # install / upgrade

DRYRUN=1 ./deploy.sh root@192.168.1.1
./deploy.sh root@192.168.1.1
```

Both also read the router from `NETMODE_ROUTER`. By hand: copy `files/`, `install.sh` and `uninstall.sh` to the
router and run `sh install.sh`.

The first install lists every enabled mwan3 interface as a WAN and takes the WAN weights from the policy
`default_rule_v4` used before. Then open **Services → Netmode → Settings** and pick your gaming devices.
Upgrades keep `/etc/config/netmode` and `/etc/netmode/`. The cloud address ranges for the region lookup are
downloaded on first use and refreshed weekly (`/usr/libexec/netmode/regions update`).

**Uninstall:** `sh uninstall.sh` on the router (`default_rule_v4` then points at a plain `balanced_all` policy over
the same WANs); `PURGE=1 sh uninstall.sh` also deletes the settings and match reports.

## Command line (on the router)

```
netmode status              what is active and the latest measurements
netmode auto | game | all   mode
netmode gw auto | <wan>     game WAN: automatic, or lock one now
netmode matches [n]         the last n match reports
/usr/libexec/netmode/regions lookup <ip>   which cloud region a server is in
```

## Settings

`/etc/config/netmode`, section `main` (the daemon re-reads it every interval; LuCI and the CLI apply changes at once):

| Option | Default | Meaning |
|---|---|---|
| `mode` | `auto` | `auto` / `game` (always) / `all` (never) |
| `game_ip` (list) | — | gaming devices; changing it rebuilds the mwan3 rules |
| `game_all_traffic` | `0` | `1`: all of the gaming devices' traffic on the game WAN (one public IP; their downloads share it) |
| `gw_mode` | `auto` | `auto`, or a WAN name to lock the game WAN |
| `wans` (list) | every mwan3 interface | WANs netmode balances and can use as the game WAN |
| `game_only` (list) | — | WANs (e.g. a relay) that can be the game WAN but never carry anyone else's traffic |
| `depends` (list) | — | `relay:wan1,wan4`: while relay is the game WAN, everyone else also avoids wan1 and wan4 |
| `cands` (list) | the normal `wans` | WANs `auto` chooses from |
| `weight` (list) | 1 each | load-balancing weight, `wan:weight` (e.g. `wan1:4`) |
| `label` (list) | interface names | display names for the dashboard, match reports and Telegram, `wan:name` (e.g. `wan1:Fibre`) |
| `relay_status` (list) | — | `wan:url` of a relay's status page (JSON: `cap`, `floor`, `ceiling`, `sending` in kbit/s, `ping`, `baseline` in ms, `busy`; an adaptive limiter can add `mode`, `capacity`, `queue`), shown as a tile while that relay is the game WAN; fetched every 2 s while a dashboard is open |
| `relay_dash` (list) | — | `wan:http://host:8790/#p=<id>`: the relay's page on its VPS dashboard (relay-dash). The dashboard gets a card with the last 24 h as the VPS measured them (joins that worked, matches, ping in matches, lag spikes, data, the latest joins) and the match reports list every join of the last 30 days, failed ones too (netmode itself only records matches). Fetched through the relay at most once a minute per range (~3 KB), only while a page shows it (`ubus call netmode vps`) |
| `relay_engarde` (list) | — | `wan:/etc/engarde/client.yml`: a relay that rides [engarde](https://github.com/porech/engarde) over several WANs, and its engarde client config (`dstAddr`, `interfaceLabels`). `netmode-relaywatch` reads the engarde flows from conntrack every 10 s; when one WAN sends but gets nothing back for 30 s while another does (a stale NAT mapping in a 4G router, typically), the relay quietly rides on the others alone, so it restarts that relay's engarde client (its procd instance, named after the config file; new sockets, the relay pauses 1–2 s, the other relays keep running) and says on Telegram (`alert`) whether every WAN answers again. During a match or a join through the relay it only alerts and restarts once that is over; a restart that did not help is retried after an hour. One watcher per entry. Each client's `excludedInterfaces` must list every other tunnel (the other relays included): engarde adds any interface with an address as a path, so a relay would otherwise ride inside another |
| `move_flows` | `1` | move running matches when the game WAN changes |
| `clear_game_wan` | `1` | when game mode takes a WAN, move everyone else's running connections (and the router's own, such as a VPN tunnel) off it: mwan3 keeps a connection on the WAN it started on, so otherwise a download or stream that began there stays for the whole session. UDP carries on from another WAN; a TCP connection breaks once and reconnects. `0`: only new connections avoid the game WAN |
| `game_port` (list) | `7777` | the games' UDP ports, `port` or `port-port`: only UDP from the gaming devices to these counts for game mode and the match reports, and it goes to the game WAN (everything else, VPN tunnels included, uses every WAN) |
| `voice_port` (list) | `19294-19344` | voice chat's UDP ports (Discord's voice servers): the gaming devices' UDP to them takes the game WAN with the game (on a relay: its resilience, away from everyone else's traffic), but never counts as a game — a call alone doesn't start game mode |
| `voice_wan` | — | a WAN for voice chat instead (e.g. `wan1`: straight out, not through a relay game WAN abroad, the other WANs as fallback), or `game`: the WAN of the game being played (or played last), and when that is a relay, the best of the WANs it rides on (`depends`; average ping + loss of the latest probe round, switching after `rounds` rounds `margin` ms better), never the relay itself; the running call moves along (it reconnects in a few seconds); empty: with the main game |
| `thresh` | `8000` | bytes uploaded to the game ports per interval that start game mode |
| `match_thresh` | `50000` | UDP bytes per interval that count as a match (reports) |
| `interval` | `10` | seconds between measurements |
| `hold` | `100` | seconds game mode stays on after the last busy interval |
| `learn_min` | `100000` | bytes per interval before a flow is taken as the game server |
| `region_probe` | `1` | compare the WANs by the round trip to the game server's cloud region (Google Cloud / AWS) |
| `probe_every` / `idle_probe` | `60` / `900` | seconds between probe rounds while active / otherwise |
| `margin` / `rounds` | `15` / `3` | the auto-switch rule |
| `default_target` | `8.8.8.8` | ping target when nothing better answers |
| `live_ping` | `1` | pings through the game WAN for the graphs and match reports (while active) |
| `min_match` / `keep_matches` | `60` / `200` | match reports |
| `match_switch` | `ask` | during a match, when another candidate is clearly faster: `ask` (Telegram button), `auto` (switch; auto game WAN only), `off` |
| `telegram` | `0` | Telegram bot on / off |
| `telegram_token` / `telegram_chat` | — | bot token (from @BotFather) and chat id (set by pairing) |
| `telegram_user` (list) | — | `@usernames` / user ids allowed to use the bot and to pair a private chat (empty: anyone in the chat) |
| `notify` (list) | `mode gw match alert suggest` | events to send: `mode`, `gw`, `match`, `alert`, `suggest`, `start` |
| `alert_ping` / `alert_loss` / `alert_after` / `alert_cooldown` | `200` / `20` / `3` / `300` | lag alert: ping ms or loss % for N intervals during a match; at most one per cooldown s |
| `game_name` | — | the main game's name in the messages when there are more games |

More games, one `config game '<id>'` section each (LuCI: Settings → More games); adding, removing or changing
ports rebuilds the mwan3 rules:

| Option | Default | Meaning |
|---|---|---|
| `name` | the id | shown on the dashboard, in the overlay and in Telegram messages |
| `proto` | `udp` | `udp` or `tcp` |
| `port` (list) | — | its server ports, `port` or `port-port` (Minecraft Java servers: `25565`; Realms: `30000-30999` — a Realm moves to another server and port when it restarts or wakes up, seen 30316 and 30321; find a game's connection in `conntrack -L -p tcp` while connected) |
| `gw_mode` | `auto` | its game WAN: `auto` (best ping to its server among `cands`: TCP games by the average, UDP ones by the 20th percentile) or a WAN |
| `cands` (list) | the normal `wans` | WANs `auto` chooses from |
| `thresh` / `match_thresh` / `learn_min` | the main game's `thresh` / its `thresh` / its `thresh` | playing / session report / learning its server, bytes uploaded per interval (Minecraft: 15–35 KB per 10 s while playing) |

```
config game 'minecraft'
	option name 'Minecraft'
	option proto 'tcp'
	list port '25565'
	list port '30000-30999'
	option gw_mode 'auto'
	option thresh '4000'
	option match_thresh '8000'
```

## API

rpcd object `netmode` (`ubus call netmode <method>`), used by the LuCI pages:

| Method | Returns |
|---|---|
| `status` | mode, game WAN, devices (`ip`, `name`, `udp`, `playing`), live ping, game region and probe method, probe results, current match |
| `live {"since": ts}` | 1 s points: `[ts, ping, state, gw, {ip: bytes}]` (ping `null`: no reply, `false`: not measured; last 15 min) — also marks a dashboard as open |
| `history {"since": ts}` | 10 s points `[ts, udp, ping, loss, state, gw, {ip: bytes}]` and probe rounds `[ts, {wan: p20}]` (last 3 h) |
| `matches {"limit": n}` | match reports, newest first |
| `set {"mode": …}` / `set {"gw": …}` | change the mode / lock the game WAN (`auto` frees it); `"now": true` switches without locking |
| `clear_matches` | delete the match reports |
| `notify_test` | send a Telegram test message with the saved settings |

## Layout

```
files/                                         installed as-is on the router
├── etc/config/netmode                         default settings (kept on upgrade)
├── etc/init.d/netmode                         procd service: daemon + sampler + bot (START=18, before mwan3)
├── etc/init.d/netmode-relaywatch              procd service for netmode-relaywatch (only with relay_engarde)
├── usr/sbin/netmode-daemon                    detection, game-WAN choice, probes, match reports
├── usr/sbin/netmode-sampler                   1 s samples for the live graphs
├── usr/sbin/netmode-bot                       Telegram commands and buttons (ucode)
├── usr/sbin/netmode-relaywatch                restarts an engarde relay whose path went dead (relay_engarde)
├── usr/sbin/netmode                           command line
├── usr/lib/netmode/common.sh                  shared shell functions
├── usr/libexec/netmode/mwan3-rules            builds / removes the mwan3 policies and rules
├── usr/libexec/netmode/regions                cloud region lookup (ucode)
├── usr/libexec/netmode/notify                 Telegram sender
├── usr/libexec/rpcd/netmode                   ubus API
├── usr/share/rpcd/acl.d/luci-app-netmode.json
├── usr/share/luci/menu.d/luci-app-netmode.json
├── www/cgi-bin/netmode-ping                   the game WAN ping for the overlay (read-only, no login)
└── www/luci-static/resources/
    ├── netmode/ui.js                          shared LuCI code: controls, charts, the live board
    ├── view/netmode/                          dashboard, monitor (full screen), match reports, settings
    └── view/status/include/15_netmode.js      Overview widget
install.sh, uninstall.sh                       run on the router
deploy.ps1, deploy.sh                          copy + install from a PC
overlay/                                       the netmode overlay for Windows (build.ps1 -> dist\NetmodeOverlay.exe)
```

Runtime data lives in `/var/run/netmode/` (state, live samples, history) and `/etc/netmode/` (game WAN, probe
target, game region — `gw`, `target`, `region` for the main game, `gw.<id>`, `target.<id>`, `region.<id>` for each of
the more games, `active` for the current game, `last` for the one that played last — cloud address ranges, match reports, mwan3 backups).

## Known limits

- Connections keep the WAN they started on (mwan3 connmarks). `clear_game_wan` moves the other devices' running
  connections off the game WAN when game mode takes it (a TCP one breaks once and reconnects); the gaming
  devices' own non-game connections that started on the game WAN stay there until they end.
- A game server may not answer ping through every WAN or relay: the probes then show no reply for that WAN
  although it works, and the comparison falls back to the WANs that do answer.
- The region comparison covers servers in Google Cloud and AWS; others are compared by ping.
- More games are recognised by their ports only. Minecraft Realms doesn't document its ports and moves a Realm to
  another server and port when it restarts; `30000-30999` covers the ones seen so far.
- Changing a game's ports (or the gaming devices, WANs, weights) rebuilds the mwan3 rules; mwan3's restart
  re-creates its routing tables, which can drop running TCP game connections — change them between sessions.
- When two games play at the same time, the one that was playing first stays the active one (game mode protects
  its WAN); the other still uses its own game WAN.
- When the game server doesn't answer ping, the live ping goes to the last router in front of it that does, so it
  reads low. On a path where only the ISP's own routers answer, it only measures to the ISP's border. The WAN
  round trips to the game region are the fair comparison.
- IPv4 only.

## License

[MIT](LICENSE)
