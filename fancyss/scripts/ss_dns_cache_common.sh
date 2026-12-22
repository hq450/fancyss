#!/bin/sh
# Shared GeoIP tagging helper for SmartDNS / ChinaDNS-NG cache views.

[ "${FSS_DNS_CACHE_COMMON_LOADED:-0}" = "1" ] && return 0
FSS_DNS_CACHE_COMMON_LOADED=1

# Input: $1 = newline-separated unique IPv4/IPv6 list, $2 = jq binary path
# Output: JSON object mapping IP -> "lan" | "cn" | "overseas"
fss_dns_cache_build_ip_geo_json() {
	local uniq_ips="$1"
	local jq_bin="${2:-jq}"
	local has_ipset_v4=0 has_ipset_v6=0 ipset_names="" set_v4="chnroute" set_v6="chnroute6" slot=""
	local lan_tsv="" ipset_cmds="" ipset_tsv="" fallback_v4_ips="" fallback_v4_tsv=""

	if [ -z "${uniq_ips}" ]; then
		echo "{}"
		return 0
	fi

	if [ -s /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		if [ -n "${slot}" ] && [ -s "/tmp/fancyss-host/${slot}/dual/dual.json" ]; then
			set_v4=$("${jq_bin}" -r '.v4.sets.chnroute // empty' "/tmp/fancyss-host/${slot}/dual/dual.json" 2>/dev/null || true)
			set_v6=$("${jq_bin}" -r '.v6.sets.chnroute // empty' "/tmp/fancyss-host/${slot}/dual/dual.json" 2>/dev/null || true)
			[ -n "${set_v4}" ] || set_v4="chnroute"
			[ -n "${set_v6}" ] || set_v6="chnroute6"
		fi
	fi

	ipset_names=$(ipset list -n 2>/dev/null || true)
	printf '%s\n' "${ipset_names}" | grep -qx "${set_v4}" && has_ipset_v4=1
	printf '%s\n' "${ipset_names}" | grep -qx "${set_v6}" && has_ipset_v6=1

	lan_tsv=$(printf '%s\n' "${uniq_ips}" | awk '
		function is_lan_v4(ip, a) {
			if (split(ip, a, ".") != 4) return 0
			if (a[1] == 10 || a[1] == 127 || a[1] == 0) return 1
			if (a[1] == 192 && a[2] == 168) return 1
			if (a[1] == 169 && a[2] == 254) return 1
			if (a[1] == 172 && a[2] >= 16 && a[2] <= 31) return 1
			if (a[1] == 100 && a[2] >= 64 && a[2] <= 127) return 1
			return 0
		}
		function is_lan_v6(ip, l) {
			l = tolower(ip)
			if (l == "::1" || l == "::") return 1
			if (l ~ /^f[cd][0-9a-f]{2}:/ || l ~ /^fe[89ab][0-9a-f]:/) return 1
			return 0
		}
		{
			if (index($0, ":") > 0) {
				if (is_lan_v6($0)) printf "%s\037lan\n", $0
				else printf "PUB6\037%s\n", $0
			} else {
				if (is_lan_v4($0)) printf "%s\037lan\n", $0
				else printf "PUB4\037%s\n", $0
			}
		}
	')

	if [ "${has_ipset_v4}" = "1" ] || [ "${has_ipset_v6}" = "1" ]; then
		ipset_cmds=$(printf '%s\n' "${lan_tsv}" | awk -F "$(printf '\037')" -v v4="${has_ipset_v4}" -v v6="${has_ipset_v6}" -v s4="${set_v4}" -v s6="${set_v6}" '
			$1 == "PUB4" && v4 == 1 { print "test " s4 " " $2 }
			$1 == "PUB6" && v6 == 1 { print "test " s6 " " $2 }
		')
		if [ -n "${ipset_cmds}" ]; then
			ipset_tsv=$(printf '%s\n' "${ipset_cmds}" | ipset - -exist 2>&1 | awk -v s4="${set_v4}" -v s6="${set_v6}" '
				{
					line = $0
					gsub(/(ipset> )+/, "", line)
					sub(/^Warning: /, "", line)
					if (index(line, " is in set " s4 ".") > 0 || index(line, " is in set " s6 ".") > 0) {
						split(line, a, " ")
						if (a[1] != "") printf "%s\037cn\n", a[1]
					} else if (index(line, " is NOT in set " s4 ".") > 0 || index(line, " is NOT in set " s6 ".") > 0) {
						split(line, a, " ")
						if (a[1] != "") printf "%s\037overseas\n", a[1]
					}
				}
			')
		fi
	fi

	if [ "${has_ipset_v4}" = "0" ] && [ -s /tmp/chnroute.txt ]; then
		fallback_v4_ips=$(printf '%s\n' "${lan_tsv}" | awk -F "$(printf '\037')" '$1 == "PUB4" { print $2 }')
		if [ -n "${fallback_v4_ips}" ]; then
			fallback_v4_tsv=$(printf '%s\n' "${fallback_v4_ips}" | awk '
				function ip2n(ip, a) {
					if (split(ip, a, ".") != 4) return -1
					return (((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4])
				}
				BEGIN {
					p = 1
					for (i = 0; i <= 32; i++) { pow2[i] = p; p *= 2 }
					while ((getline line < "/tmp/chnroute.txt") > 0) {
						if (split(line, c, "/") != 2) continue
						pl = c[2] + 0
						if (pl < 1 || pl > 32) continue
						n = ip2n(c[1])
						if (n < 0) continue
						cidr[pl ":" int(n / pow2[32 - pl])] = 1
						lens[pl] = 1
					}
					close("/tmp/chnroute.txt")
				}
				{
					n = ip2n($0)
					if (n < 0) next
					hit = 0
					for (pl in lens) {
						if ((pl ":" int(n / pow2[32 - pl])) in cidr) { hit = 1; break }
					}
					printf "%s\037%s\n", $0, (hit ? "cn" : "overseas")
				}
			')
		fi
	fi

	printf '%s\n%s\n%s\n' \
		"$(printf '%s\n' "${lan_tsv}" | awk -F "$(printf '\037')" '$1 != "PUB4" && $1 != "PUB6" && NF == 2 { print }')" \
		"${ipset_tsv}" \
		"${fallback_v4_tsv}" | "${jq_bin}" -Rsc '
		split("\n") | map(select(length > 0) | split("\u001f")) | map(select(length == 2) | {key: .[0], value: .[1]}) | from_entries
	' 2>/dev/null || echo "{}"
}
