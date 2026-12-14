#!/bin/sh
# Shared by netmode-daemon and netmode-sampler.

# the l3 device of a netifd interface (empty when it is down)
dev_of() { ifstatus "$1" 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null; }

# shell-variable-safe key for a device IP
key_of() { echo "$1" | tr '.:' '__'; }

# every mwan3 interface, for when the netmode config doesn't list the WANs
mwan3_ifaces() { uci -q show mwan3 | sed -n 's/^mwan3\.\([^.=]*\)=interface$/\1/p' | tr '\n' ' '; }

# the gaming devices' ($1, space-separated IPs) game flows. The main game: internet UDP to a port in $GAME_PORTS
# ("port" or "port-port", e.g. "7777" for The Finals' match servers). More games (config game sections, e.g.
# Minecraft over TCP): $GAMES_SPEC, "id:proto:port,port-port;..." (built by game_spec). Everything else (VPN
# tunnels, voice chat, QUIC, ...) is not a game. Prints "upload_bytes dst flow_key src download_bytes game" per flow
# (conntrack's original / reply direction; game: "main" or the game's section id)
game_flows() {
	awk -v ips="$1" -v gp="$GAME_PORTS" -v gs="$GAMES_SPEC" '
		function ports(g, pr, list,   e, i, d, n) {
			n = split(list, e, /[ ,]/)
			for (i = 1; i <= n; i++) {
				if (e[i] == "") continue
				d = index(e[i], "-"); R++; RG[R] = g; RP[R] = pr
				RL[R] = (d ? substr(e[i], 1, d - 1) : e[i]) + 0; RH[R] = (d ? substr(e[i], d + 1) : e[i]) + 0
			}
		}
		BEGIN {
			n = split(ips, a, " "); for (i = 1; i <= n; i++) G[a[i]] = 1
			ports("main", "udp", gp)  # first: the main game wins a port both claim
			n = split(gs, s, ";"); for (i = 1; i <= n; i++) if (split(s[i], f, ":") == 3) ports(f[1], f[2], f[3])
		}
		$3 != "udp" && $3 != "tcp" { next }
		{
			src = ""; dst = ""; sport = ""; dport = ""; up = ""; down = 0
			for (i = 1; i <= NF; i++) {
				if (src == "" && $i ~ /^src=/) src = substr($i, 5)
				else if (dst == "" && $i ~ /^dst=/) dst = substr($i, 5)
				else if (sport == "" && $i ~ /^sport=/) sport = substr($i, 7)
				else if (dport == "" && $i ~ /^dport=/) dport = substr($i, 7)
				else if ($i ~ /^bytes=/) { if (up == "") up = substr($i, 7); else { down = substr($i, 7); break } }
			}
			if (!(src in G)) next
			g = ""; p = dport + 0
			for (i = 1; i <= R; i++) if (RP[i] == $3 && p >= RL[i] && p <= RH[i]) { g = RG[i]; break }
			if (g == "") next
			if (dst ~ /^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|22[4-9]\.|23[0-9]\.|255\.)/) next
			print up + 0, dst, $3 ":" src ">" dst ":" dport ":" sport, src, down + 0, g
		}' /proc/net/nf_conntrack 2>/dev/null
}

# bytes since the previous call that used the same snapshot file $2 (flows that ended in between are not lost),
# the busiest flow, bytes per device and per game: prints
#   "total top_bytes top_dst ip=up,... ip=down,... game=up,... game=top_dst/top_bytes,..."
# (total and top: upload, the game detection's measure). Entries with the same flow key are summed, and a flow
# missing from one read of the conntrack table stays in the snapshot for 3 more calls: otherwise its whole total
# would count again when it shows up the next time (a one-second "download" of several MB).
game_delta() {  # $1 = device IPs, $2 = snapshot file ("up dst key src down age game" per flow)
	game_flows "$1" > "$2.cur"
	awk -v pf="$2" -v ips="$1" -v nf="$2.new" '
		BEGIN {
			printf "" > nf
			while ((getline l < pf) > 0) { split(l, a, " "); p[a[3]] = a[1]; pd[a[3]] = a[5] + 0; pl[a[3]] = l; age[a[3]] = a[6] + 0 }
		}
		{ up[$3] += $1; dn[$3] += $5; dst[$3] = $2; src[$3] = $4; gm[$3] = $6 }
		END {
			for (k in up) {
				d = up[k] - ((k in p) ? p[k] : 0); if (d < 0) d = up[k]
				dd = dn[k] - ((k in pd) ? pd[k] : 0); if (dd < 0) dd = dn[k]
				t += d; dev[src[k]] += d; down[src[k]] += dd; if (d > m) { m = d; top = dst[k] }
				g = gm[k]; gb[g] += d; if (!(g in gtb) || d > gtb[g]) { gtb[g] = d; gtd[g] = dst[k] }
				print up[k], dst[k], k, src[k], dn[k], 0, g > nf
			}
			for (k in p) if (!(k in up) && age[k] < 3) {
				split(pl[k], a, " "); print a[1], a[2], k, a[4], a[5] + 0, age[k] + 1, (a[7] == "" ? "main" : a[7]) > nf
			}
			n = split(ips, a, " ")
			for (i = 1; i <= n; i++) { s = s (i > 1 ? "," : "") a[i] "=" (dev[a[i]] + 0); sd = sd (i > 1 ? "," : "") a[i] "=" (down[a[i]] + 0) }
			for (g in gb) { gs = gs (gs == "" ? "" : ",") g "=" gb[g]; gt = gt (gt == "" ? "" : ",") g "=" gtd[g] "/" gtb[g] }
			printf "%d %d %s %s %s %s %s\n", t, m, (top == "" ? "-" : top), (s == "" ? "-" : s), (sd == "" ? "-" : sd),
				(gs == "" ? "-" : gs), (gt == "" ? "-" : gt)
		}' "$2.cur"
	mv "$2.new" "$2"
	rm -f "$2.cur"
}

# $GAMES_SPEC for game_flows from the config game sections (config_load netmode first): a game needs ports and a
# proto of udp or tcp. Also sets $GAMES, the ids in config order (the n-th one owns the mwan3 rules nm_x<n>_*).
game_spec() {
	GAMES=""; GAMES_SPEC=""
	config_foreach game_spec_one game
}
game_spec_one() {
	local pr pts
	config_get pr "$1" proto udp; config_get pts "$1" port ""
	[ -n "$pts" ] || return 0
	case "$pr" in udp|tcp) ;; *) return 0 ;; esac
	GAMES="${GAMES:+$GAMES }$1"
	GAMES_SPEC="${GAMES_SPEC:+$GAMES_SPEC;}$1:$pr:$(echo $pts | tr ' ' ',')"
}
