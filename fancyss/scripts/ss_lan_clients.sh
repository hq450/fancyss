#!/bin/sh
# Collect complete LAN client inventory (online + offline) with ASUSWRT custom remarks,
# static DHCP bindings, DHCP leases, ARP table, Wi-Fi assoclist, NetworkMap history, and user icons.
# Mirrors Module_iconhub (IconHub-ASUSGO) discovery strategy while emitting compact JSON for fancyss.

PATH=/koolshare/bin:/usr/bin:/sbin:/bin:/usr/sbin:$PATH
export PATH

LEASES_FILE="/var/lib/misc/dnsmasq.leases"
ARP_FILE="/proc/net/arp"
USERICON_DIR="/jffs/usericon"
NMP_JSON_FILE="/jffs/nmp_cl_json.js"
LAN_CACHE_DIR="/var/run/fancyss-profile"
LAN_CACHE_FILE="/var/run/fancyss-profile/lan_clients.cache"
LAN_CACHE_TTL=60

collect_wifi_assoc() {
	local out_file="$1" wif="" if_list="" seen_ifs=""
	: > "$out_file"
	if command -v wl >/dev/null 2>&1; then
		if_list=$(nvram get wl_ifnames 2>/dev/null)
		for wif in $if_list wl0.1 wl0.2 wl1.1 wl1.2 wl2.1 wl2.2; do
			[ -n "$wif" ] || continue
			case " $seen_ifs " in
				*" $wif "*) continue ;;
			esac
			seen_ifs="$seen_ifs $wif"
			if [ -e "/sys/class/net/$wif" ]; then
				wl -i "$wif" assoclist 2>/dev/null >> "$out_file" || true
			fi
		done
	fi
	# Fallback / supplement for non-Broadcom (e.g. MTK/QCA) platforms exposing nl80211 `iw`
	if command -v iw >/dev/null 2>&1 && [ ! -s "$out_file" ]; then
		if_list=$(nvram get wl_ifnames 2>/dev/null)
		for wif in $if_list ra0 rax0 rai0 apclii0 ath0 ath1 ath2; do
			[ -n "$wif" ] || continue
			case " $seen_ifs " in
				*" $wif "*) continue ;;
			esac
			seen_ifs="$seen_ifs $wif"
			if [ -e "/sys/class/net/$wif" ]; then
				iw dev "$wif" station dump 2>/dev/null | awk '/^Station[ \t]+/ { print "assoclist " $2 }' >> "$out_file" || true
			fi
		done
	fi
}

collect_nmp_history() {
	local out_file="$1" src=""
	: > "$out_file"
	for src in "$NMP_JSON_FILE" "/tmp/nmp_cl_json.js"; do
		[ -r "$src" ] && [ -s "$src" ] || continue
		jq -r '
			select(type == "object")
			| to_entries[]
			| select((.value | type) == "object")
			| [
				(.key // ""),
				(.value.nickName // "" | tostring | gsub("[\r\n\t|]"; " ")),
				(.value.name // "" | tostring | gsub("[\r\n\t|]"; " ")),
				(.value.vendor // "" | tostring | gsub("[\r\n\t|]"; " ")),
				(.value.ip // "" | tostring | gsub("[\r\n\t|]"; " "))
			] | join("|")
		' "$src" 2>/dev/null > "$out_file" && break
	done
}

collect_lan_clients_raw() {
	local work="" tmp_custom="" tmp_static="" tmp_icons="" tmp_wl="" tmp_nmp=""
	local lan_if="" lan_ip="" lan_mask="" lan_mac="" sw_mode="" wan_ifs="" wan_gws="" w_if="" w_gw=""
	local f="" bn=""

	work="/tmp/fss_lan_clients.$$"
	(umask 077; mkdir "$work") 2>/dev/null || { printf '[]\n'; return 0; }
	tmp_custom="$work/custom"
	tmp_static="$work/static"
	tmp_icons="$work/icons"
	tmp_wl="$work/wl"
	tmp_nmp="$work/nmp"

	lan_if=$(nvram get lan_ifname 2>/dev/null | tr -d ' \r\n\t')
	[ -n "$lan_if" ] || lan_if="br0"
	lan_ip=$(nvram get lan_ipaddr 2>/dev/null | tr -d ' \r\n\t')
	lan_mask=$(nvram get lan_netmask 2>/dev/null | tr -d ' \r\n\t')
	[ -n "$lan_mask" ] || lan_mask="255.255.255.0"
	lan_mac=$(nvram get lan_hwaddr 2>/dev/null | tr -d ': \r\n\t-' | tr 'a-f' 'A-F')
	sw_mode=$(nvram get sw_mode 2>/dev/null | tr -d ' \r\n\t')
	[ -n "$sw_mode" ] || sw_mode="1"

	for w_if in \
		"$(nvram get wan0_ifname 2>/dev/null | tr -d ' \r\n\t')" \
		"$(nvram get wan1_ifname 2>/dev/null | tr -d ' \r\n\t')" \
		"$(nvram get wan0_gw_ifname 2>/dev/null | tr -d ' \r\n\t')" \
		"$(nvram get wan1_gw_ifname 2>/dev/null | tr -d ' \r\n\t')"; do
		[ -n "$w_if" ] && wan_ifs="${wan_ifs:+$wan_ifs }$w_if"
	done

	for w_gw in \
		"$(nvram get wan0_gateway 2>/dev/null | tr -d ' \r\n\t')" \
		"$(nvram get wan1_gateway 2>/dev/null | tr -d ' \r\n\t')"; do
		[ -n "$w_gw" ] && [ "$w_gw" != "0.0.0.0" ] && wan_gws="${wan_gws:+$wan_gws }$w_gw"
	done

	nvram get custom_clientlist 2>/dev/null > "$tmp_custom" || : > "$tmp_custom"
	nvram get dhcp_staticlist 2>/dev/null > "$tmp_static" || : > "$tmp_static"
	collect_wifi_assoc "$tmp_wl"
	collect_nmp_history "$tmp_nmp"

	: > "$tmp_icons"
	if [ -d "$USERICON_DIR" ]; then
		for f in "$USERICON_DIR"/*.log; do
			[ -f "$f" ] || continue
			bn=$(basename "$f" .log | tr 'a-f' 'A-F')
			case "$bn" in
				[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F])
					printf '%s\n' "$bn" >> "$tmp_icons"
					;;
			esac
		done
	fi

	awk -v custom_path="$tmp_custom" \
		-v static_path="$tmp_static" \
		-v icons_path="$tmp_icons" \
		-v nmp_path="$tmp_nmp" \
		-v leases_path="$LEASES_FILE" \
		-v arp_path="$ARP_FILE" \
		-v wl_path="$tmp_wl" \
		-v lan_if="$lan_if" \
		-v lan_ip="$lan_ip" \
		-v lan_mask="$lan_mask" \
		-v lan_mac="$lan_mac" \
		-v sw_mode="$sw_mode" \
		-v wan_ifs="$wan_ifs" \
		-v wan_gws="$wan_gws" '
	function norm(m,    s) {
		s = toupper(m)
		gsub(/[^0-9A-F]/, "", s)
		if (length(s) != 12) return ""
		if (s == "000000000000" || s == "FFFFFFFFFFFF") return ""
		if (lan_mac != "" && s == lan_mac) return ""
		return s
	}
	function fmt_mac(m) {
		return substr(m,1,2) ":" substr(m,3,2) ":" substr(m,5,2) ":" substr(m,7,2) ":" substr(m,9,2) ":" substr(m,11,2)
	}
	function clean_str(s) {
		gsub(/[\r\n\t|]/, " ", s)
		gsub(/^ +| +$/, "", s)
		return s
	}
	function bit_and8(a, b,    res, bit, va, vb) {
		res = 0; bit = 1
		while (bit <= 128) {
			va = int(a / bit) % 2
			vb = int(b / bit) % 2
			if (va == 1 && vb == 1) res += bit
			bit *= 2
		}
		return res
	}
	function parse_ip(s, arr,    i, n) {
		if (s !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) return 0
		n = split(s, arr, ".")
		if (n != 4) return 0
		for (i = 1; i <= 4; i++) {
			arr[i] += 0
			if (arr[i] < 0 || arr[i] > 255) return 0
		}
		return 1
	}
	function in_lan_subnet(ip,    oip, i) {
		if (!has_lan_net) return 1
		if (!parse_ip(ip, oip)) return 0
		for (i = 1; i <= 4; i++) {
			if (bit_and8(oip[i], mask_oct[i]) != bit_and8(lan_oct[i], mask_oct[i])) return 0
		}
		return 1
	}
	function ip_sort_num(ip,    oip) {
		if (!parse_ip(ip, oip)) return 4294967295
		return ((oip[1] * 256 + oip[2]) * 256 + oip[3]) * 256 + oip[4]
	}
	BEGIN {
		n_wi = split(wan_ifs, wi_arr, /[ \t]+/)
		for (i = 1; i <= n_wi; i++) {
			if (wi_arr[i] != "") wan_if_set[wi_arr[i]] = 1
		}
		n_wg = split(wan_gws, wg_arr, /[ \t]+/)
		for (i = 1; i <= n_wg; i++) {
			if (wg_arr[i] != "") wan_gw_set[wg_arr[i]] = 1
		}
		has_lan_net = (lan_ip != "" && parse_ip(lan_ip, lan_oct) && parse_ip(lan_mask, mask_oct)) ? 1 : 0

		# 1. User icon registry (devices customized in NetworkMap / IconHub)
		while ((getline line < icons_path) > 0) {
			m = norm(line)
			if (m != "") macs[m] = 1
		}
		close(icons_path)

		# 2. ASUS NetworkMap persistent client history (nickName / name / vendor / ip)
		# Always enrich known MACs; only introduce offline-only entries when they carry
		# a real device name / nickname / LAN IP (skip anonymous virtual/random-MAC ghosts).
		while ((getline line < nmp_path) > 0) {
			n_p = split(line, parts, "|")
			if (n_p >= 1) {
				m = norm(parts[1])
				if (m != "") {
					nk = (n_p >= 2) ? clean_str(parts[2]) : ""
					nn = (n_p >= 3) ? clean_str(parts[3]) : ""
					nv = (n_p >= 4) ? clean_str(parts[4]) : ""
					nip = (n_p >= 5) ? clean_str(parts[5]) : ""
					valid_nip = (nip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && nip != "0.0.0.0" && !(nip in wan_gw_set) && (!has_lan_net || sw_mode != "1" || in_lan_subnet(nip)))
					if (nk != "" && nk != "*") nmp_nick[m] = nk
					if (nn != "" && nn != "*") nmp_name[m] = nn
					if (nv != "" && nv != "*") vendor_map[m] = nv
					if (valid_nip) ip_map[m] = nip
					if (nk != "" || nn != "" || valid_nip) {
						macs[m] = 1
					}
				}
			}
		}
		close(nmp_path)

		# 3. ASUSWRT custom_clientlist (user-edited client remarks — highest naming priority)
		custom_all = ""
		while ((getline line < custom_path) > 0) {
			custom_all = custom_all line
		}
		close(custom_path)
		n_cu = split(custom_all, cu_recs, "<")
		for (i = 1; i <= n_cu; i++) {
			if (cu_recs[i] == "") continue
			n_p = split(cu_recs[i], parts, ">")
			if (n_p >= 2) {
				m = norm(parts[2])
				if (m != "") {
					macs[m] = 1
					nm = clean_str(parts[1])
					if (nm != "") custom_name[m] = nm
				}
			}
		}

		# 4. Static DHCP bindings (offline fallback IP & static hostname)
		static_all = ""
		while ((getline line < static_path) > 0) {
			static_all = static_all line
		}
		close(static_path)
		n_st = split(static_all, st_recs, "<")
		for (i = 1; i <= n_st; i++) {
			if (st_recs[i] == "") continue
			n_p = split(st_recs[i], parts, ">")
			if (n_p >= 2) {
				m = norm(parts[1])
				sip = clean_str(parts[2])
				if (m != "" && sip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {
					macs[m] = 1
					ip_map[m] = sip
					is_static[m] = 1
					if (n_p >= 4) {
						st_hn = clean_str(parts[4])
						if (st_hn != "" && st_hn != "*") lease_name[m] = st_hn
					} else if (n_p == 3) {
						st_hn = clean_str(parts[3])
						if (st_hn != "" && st_hn != "*" && st_hn !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) {
							lease_name[m] = st_hn
						}
					}
				}
			}
		}

		# 5. Active & recent DHCP leases
		while ((getline line < leases_path) > 0) {
			n_l = split(line, f, /[ \t]+/)
			if (n_l >= 4) {
				m = norm(f[2])
				if (m != "") {
					macs[m] = 1
					if (f[3] != "" && f[3] != "*") ip_map[m] = f[3]
					hn = clean_str(f[4])
					if (hn != "" && hn != "*") lease_name[m] = hn
				}
			}
		}
		close(leases_path)

		# 6. Live ARP table (filter WAN interfaces, WAN gateways, and cross-subnet passthrough)
		line_no = 0
		while ((getline line < arp_path) > 0) {
			line_no++
			if (line_no == 1) continue
			sub(/^[ \t]+/, "", line)
			n_a = split(line, f, /[ \t]+/)
			if (n_a >= 6) {
				ip = f[1]
				dev = f[6]
				if (dev in wan_if_set) continue
				if (dev != lan_if && dev !~ /^br[0-9]+$/) continue
				if (ip in wan_gw_set) continue
				if (lan_ip != "" && ip == lan_ip) continue
				if (sw_mode == "1" && dev == lan_if && has_lan_net && ip != "" && ip != "0.0.0.0" && !in_lan_subnet(ip)) continue
				m = norm(f[4])
				if (m != "") {
					macs[m] = 1
					if (ip != "" && ip != "0.0.0.0") ip_map[m] = ip
					if (f[3] != "0x0") online[m] = 1
				}
			}
		}
		close(arp_path)

		# 7. Wi-Fi assoclist supplements sleeping clients whose ARP aged out (known clients only)
		while ((getline line < wl_path) > 0) {
			n_w = split(line, f, /[ \t]+/)
			if (n_w >= 2) {
				m = norm(f[2])
				if (m != "" && (m in macs)) {
					online[m] = 1
				}
			}
		}
		close(wl_path)

		for (m in macs) {
			mac_str = fmt_mac(m)
			ip = ip_map[m]
			cn = custom_name[m]
			if (cn == "" && nmp_nick[m] != "") cn = nmp_nick[m]
			hn = lease_name[m]
			if (hn == "" && nmp_name[m] != "") hn = nmp_name[m]
			vd = vendor_map[m]

			disp = cn
			if (disp == "") disp = hn
			if (disp == "") disp = vd
			if (disp == "") disp = (ip != "" ? ip : mac_str)

			on = (online[m] == 1 && ip != "") ? 1 : 0
			st = (is_static[m] == 1) ? 1 : 0
			has_ip = (ip != "") ? 1 : 0
			ip_ord = ip_sort_num(ip)

			printf "%d\t%d\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%.0f\n", on, has_ip, mac_str, ip, disp, cn, hn, vd, st, ip_ord
		}
	}' 2>/dev/null |
		jq -Rsc '
			split("\n")
			| map(select(length > 0) | split("\t") | select(length >= 10) | {
				online: (.[0] == "1"),
				hasIp: (.[1] == "1"),
				mac: .[2],
				ip: .[3],
				name: .[4],
				customName: .[5],
				hostname: .[6],
				vendor: .[7],
				isStatic: (.[8] == "1"),
				_ipOrd: (.[9] | tonumber? // 4294967295),
				source: "lan"
			})
			| sort_by(
				(if .online then 0 else 1 end),
				(if .hasIp then 0 else 1 end),
				(if (.customName | length) > 0 then 0 else 1 end),
				(if (.hostname | length) > 0 then 0 else 1 end),
				._ipOrd,
				(.name | ascii_downcase)
			)
			| .[0:256]
			| map(del(.hasIp, ._ipOrd))
		' 2>/dev/null || printf '[]\n'

	rm -rf "$work" >/dev/null 2>&1 || true
}

lan_clients_view() {
	local force="${1:-0}" now="" cache_ok=0 list="[]"
	if [ -d "$LAN_CACHE_DIR" ] && [ ! -L "$LAN_CACHE_DIR" ] &&
		ls -nd "$LAN_CACHE_DIR" 2>/dev/null | awk '$1=="drwx------" && $3==0{ok=1}END{exit !ok}'; then
		cache_ok=1
	fi
	read -r now _ </proc/uptime 2>/dev/null || now=""
	now=${now%%.*}
	if [ "$force" != "1" ] && [ "$cache_ok" = "1" ] && [ -s "$LAN_CACHE_FILE" ] && [ ! -L "$LAN_CACHE_FILE" ]; then
		case "$now" in
		''|*[!0-9]*) ;;
		*)
			if jq -ce --argjson now "$now" --argjson ttl "$LAN_CACHE_TTL" \
				'select((.at|type)=="number" and $now >= .at and ($now - .at) < $ttl and (.devices|type)=="array") | {ok:true,cached:true,devices:.devices}' \
				"$LAN_CACHE_FILE" 2>/dev/null; then
				return 0
			fi
			;;
		esac
	fi
	list=$(collect_lan_clients_raw) || list="[]"
	[ -n "$list" ] || list="[]"
	if [ "$cache_ok" = "1" ]; then
		case "$now" in
		''|*[!0-9]*) ;;
		*)
			(umask 077; jq -cn --argjson at "$now" --argjson d "$list" '{at:$at,devices:$d}' >"$LAN_CACHE_FILE.tmp.$$" 2>/dev/null &&
				mv -f "$LAN_CACHE_FILE.tmp.$$" "$LAN_CACHE_FILE" 2>/dev/null || rm -f "$LAN_CACHE_FILE.tmp.$$" 2>/dev/null) ;;
		esac
	fi
	jq -cn --argjson d "$list" '{ok:true,cached:false,devices:$d}'
}

case "${1:-list}" in
list)
	collect_lan_clients_raw
	;;
view)
	lan_clients_view "${2:-0}"
	;;
*)
	collect_lan_clients_raw
	;;
esac
