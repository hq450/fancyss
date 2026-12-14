#!/bin/sh
# ChinaDNS-NG cache viewer (live SIGUSR1 dump + dns_cache_mgr), flush, single-domain remove, and hot-apply helper.
# Invoked via ss_admin.sh (read view or authenticated control RPC).

. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_jq.sh

if [ "$1" = "view" ]; then
	ACTION="view"
	RPC_ID=""
	TARGET_DOMAIN=""
else
	if [ "${FSS_ADMIN_RPC:-0}" != "1" ]; then
		. /koolshare/scripts/ss_admin_policy.sh
		fss_admin_reject_rpc "$1"
		exit 1
	fi
	RPC_ID="$1"
	ACTION="$2"
	TARGET_DOMAIN="$3"
fi

unset FSS_ADMIN_RPC

chinadns_is_running() {
	pidof chinadns-ng >/dev/null 2>&1
}

chinadns_find_cache_db() {
	local conf="/tmp/chinadns_ng.conf" f=""
	if [ -r "${conf}" ]; then
		f=$(awk '$1=="cache-db"{print $2; exit}' "${conf}" 2>/dev/null)
	fi
	if [ -n "${f}" ] && [ -s "${f}" ]; then
		printf '%s\n' "${f}"
		return 0
	fi
	if [ -s /tmp/chinadns_cache.db ]; then
		printf '%s\n' "/tmp/chinadns_cache.db"
		return 0
	fi
	if [ -s /tmp/chinadns@cache.db ]; then
		printf '%s\n' "/tmp/chinadns@cache.db"
		return 0
	fi
	return 1
}

chinadns_find_verdict_db() {
	local conf="/tmp/chinadns_ng.conf" f=""
	if [ -r "${conf}" ]; then
		f=$(awk '$1=="verdict-cache-db"{print $2; exit}' "${conf}" 2>/dev/null)
	fi
	if [ -n "${f}" ] && [ -s "${f}" ]; then
		printf '%s\n' "${f}"
		return 0
	fi
	if [ -s /tmp/chinadns_verdict_cache.db ]; then
		printf '%s\n' "/tmp/chinadns_verdict_cache.db"
		return 0
	fi
	if [ -s /tmp/chinadns@verdict-cache.db ]; then
		printf '%s\n' "/tmp/chinadns@verdict-cache.db"
		return 0
	fi
	return 1
}

emit_view_json() {
	local running=0 has_mgr=0 pids=""
	local cache_db="" verdict_db="" cache_mtime=""
	local cache_total=0 cache_valid=0 cache_stale=0
	local verdict_total=0 verdict_cn=0 verdict_foreign=0
	local cache_json="[]" verdict_json="[]" ip_geo_json="{}"
	local parsed_cache="" parsed_verdict=""
	local jq_bin=""

	jq_bin=$(fss_pick_jq_bin 2>/dev/null) || jq_bin="jq"
	[ -x /koolshare/bin/dns_cache_mgr ] && has_mgr=1

	if chinadns_is_running; then
		running=1
		# Live zero-downtime dump via SIGUSR1 (wait briefly if process is still finishing dnl_init before registering SIGUSR1).
		pids=$(pidof chinadns-ng 2>/dev/null || true)
		if [ -n "${pids}" ]; then
			local _p="" _wait=0 _ready=0
			for _p in ${pids}; do
				_wait=0; _ready=0
				while [ "${_wait}" -lt 30 ]; do
					if [ -r "/proc/${_p}/status" ]; then
						# Linux SIGUSR1 = signal 10 (bit 9 = 0x200)
						if awk '/^SigCgt:/ { h=tolower($2); n=length(h); c=substr(h, n-2, 1); if (c=="2"||c=="3"||c=="6"||c=="7"||c=="a"||c=="b"||c=="e"||c=="f") exit 0; exit 1 }' "/proc/${_p}/status" 2>/dev/null; then
							_ready=1
							break
						fi
					else
						break
					fi
					usleep 50000 2>/dev/null || sleep 1
					_wait=$((_wait + 1))
				done
				[ "${_ready}" = "1" ] && kill -USR1 "${_p}" >/dev/null 2>&1 || true
			done
			usleep 120000 2>/dev/null || sleep 1
		fi
	fi

	# 1. DNS response cache entries via dns_cache_mgr -i (preserves MRU order)
	cache_db=$(chinadns_find_cache_db 2>/dev/null || true)
	if [ -n "${cache_db}" ] && [ -s "${cache_db}" ] && [ "${has_mgr}" = "1" ]; then
		cache_mtime=$(date -r "${cache_db}" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "")
		parsed_cache=$(/koolshare/bin/dns_cache_mgr -f "${cache_db}" -i 2>/dev/null | awk -F '\t' '
			NF >= 5 {
				dom = $1; qt = $2; ttl = $3 + 0; sz = $4 + 0; rc = $5 + 0; ips = (NF >= 6 ? $6 : "")
				if (dom == "") next
				tot++
				if (ttl > 0) valid++
				else stale++
				if (qt == "1") qts = "A"
				else if (qt == "28") qts = "AAAA"
				else if (qt == "65") qts = "HTTPS"
				else if (qt == "5") qts = "CNAME"
				else if (qt == "12") qts = "PTR"
				else if (qt == "15") qts = "MX"
				else if (qt == "16") qts = "TXT"
				else if (qt == "33") qts = "SRV"
				else qts = qt
				if (emitted < 400) {
					emitted++
					printf "ROW\037%s\037%s\037%s\037%d\037%d\037%d\n", dom, qts, ips, ttl, sz, rc
				}
			}
			END {
				printf "STATS\037%d\037%d\037%d\n", tot + 0, valid + 0, stale + 0
			}
		')
		cache_total=$(printf '%s\n' "${parsed_cache}" | awk -F "$(printf '\037')" '$1=="STATS"{print $2; exit}')
		cache_valid=$(printf '%s\n' "${parsed_cache}" | awk -F "$(printf '\037')" '$1=="STATS"{print $3; exit}')
		cache_stale=$(printf '%s\n' "${parsed_cache}" | awk -F "$(printf '\037')" '$1=="STATS"{print $4; exit}')
		cache_json=$(printf '%s\n' "${parsed_cache}" | awk -F "$(printf '\037')" '$1=="ROW"{
			printf "%s\037%s\037%s\037%s\037%s\037%s\n", $2, $3, $4, $5, $6, $7
		}' | "${jq_bin}" -Rsc '
			split("\n") | map(select(length>0)) | map(split("\u001f") | {
				domain: .[0],
				qtype: .[1],
				result: (.[2] // ""),
				ttl: ((.[3] | tonumber?) // 0),
				size: ((.[4] | tonumber?) // 0),
				rcode: ((.[5] | tonumber?) // 0)
			})
		' 2>/dev/null || echo "[]")
	fi

	# 2. Verdict cache entries (plain text: "1/0 domain")
	verdict_db=$(chinadns_find_verdict_db 2>/dev/null || true)
	if [ -n "${verdict_db}" ] && [ -s "${verdict_db}" ]; then
		parsed_verdict=$(awk '
			NF >= 2 {
				flag = $1 + 0
				dom = $2
				if (dom == "") next
				tot++
				if (flag > 0) cn++
				else fg++
				if (emitted < 400) {
					emitted++
					printf "ROW\037%s\037%d\n", dom, (flag > 0 ? 1 : 0)
				}
			}
			END {
				printf "STATS\037%d\037%d\037%d\n", tot + 0, cn + 0, fg + 0
			}
		' "${verdict_db}" 2>/dev/null)
		verdict_total=$(printf '%s\n' "${parsed_verdict}" | awk -F "$(printf '\037')" '$1=="STATS"{print $2; exit}')
		verdict_cn=$(printf '%s\n' "${parsed_verdict}" | awk -F "$(printf '\037')" '$1=="STATS"{print $3; exit}')
		verdict_foreign=$(printf '%s\n' "${parsed_verdict}" | awk -F "$(printf '\037')" '$1=="STATS"{print $4; exit}')
		verdict_json=$(printf '%s\n' "${parsed_verdict}" | awk -F "$(printf '\037')" '$1=="ROW"{
			printf "%s\037%s\n", $2, $3
		}' | "${jq_bin}" -Rsc '
			split("\n") | map(select(length>0)) | map(split("\u001f") | {
				domain: .[0],
				is_china: (.[1] == "1")
			})
		' 2>/dev/null || echo "[]")
	fi

	# 3. Fast batch IP geo tagging (cn / overseas / lan) via kernel ipset chnroute/chnroute6
	local uniq_ips="" has_ipset_v4=0 has_ipset_v6=0 ipset_names=""
	uniq_ips=$(printf '%s\n' "${parsed_cache}" | awk -F "$(printf '\037')" '
		$1 == "ROW" && $4 != "" {
			res = $4
			sub(/,.*/, "", res)
			gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", res)
			if (res ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || (index(res, ":") > 0 && res ~ /^[0-9a-fA-F:]+$/)) {
				if (!(res in seen)) {
					seen[res] = 1
					print res
				}
			}
		}
	')
	if [ -n "${uniq_ips}" ]; then
		ipset_names=$(ipset list -n 2>/dev/null || true)
		printf '%s\n' "${ipset_names}" | grep -qx 'chnroute' && has_ipset_v4=1
		printf '%s\n' "${ipset_names}" | grep -qx 'chnroute6' && has_ipset_v6=1
		local lan_tsv="" ipset_cmds="" ipset_tsv="" fallback_v4_ips="" fallback_v4_tsv=""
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
			ipset_cmds=$(printf '%s\n' "${lan_tsv}" | awk -F "$(printf '\037')" -v v4="${has_ipset_v4}" -v v6="${has_ipset_v6}" '
				$1 == "PUB4" && v4 == 1 { print "test chnroute " $2 }
				$1 == "PUB6" && v6 == 1 { print "test chnroute6 " $2 }
			')
			if [ -n "${ipset_cmds}" ]; then
				ipset_tsv=$(printf '%s\n' "${ipset_cmds}" | ipset - -exist 2>&1 | awk '
					{
						line = $0
						gsub(/(ipset> )+/, "", line)
						sub(/^Warning: /, "", line)
						if (line ~ / is in set chnroute6?\./) {
							split(line, a, " ")
							if (a[1] != "") printf "%s\037cn\n", a[1]
						} else if (line ~ / is NOT in set chnroute6?\./) {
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
		ip_geo_json=$(printf '%s\n%s\n%s\n' \
			"$(printf '%s\n' "${lan_tsv}" | awk -F "$(printf '\037')" '$1 != "PUB4" && $1 != "PUB6" && NF == 2 { print }')" \
			"${ipset_tsv}" \
			"${fallback_v4_tsv}" | "${jq_bin}" -Rsc '
			split("\n") | map(select(length > 0) | split("\u001f")) | map(select(length == 2) | {key: .[0], value: .[1]}) | from_entries
		' 2>/dev/null || echo "{}")
	fi

	local dns_plan="$(dbus get ss_basic_dns_plan)"
	[ -n "${dns_plan}" ] || dns_plan="1"

	"${jq_bin}" -cn \
		--argjson running "${running}" \
		--argjson has_mgr "${has_mgr}" \
		--arg dns_plan "${dns_plan}" \
		--arg ss_enable "$(dbus get ss_basic_enable)" \
		--argjson cache_total "${cache_total:-0}" \
		--argjson cache_valid "${cache_valid:-0}" \
		--argjson cache_stale "${cache_stale:-0}" \
		--arg cache_mtime "${cache_mtime}" \
		--argjson cache_entries "${cache_json}" \
		--argjson verdict_total "${verdict_total:-0}" \
		--argjson verdict_cn "${verdict_cn:-0}" \
		--argjson verdict_foreign "${verdict_foreign:-0}" \
		--argjson verdict_entries "${verdict_json}" \
		--argjson ip_geo "${ip_geo_json}" \
		'{
			running: ($running == 1),
			has_mgr: ($has_mgr == 1),
			ss_enable: ($ss_enable == "1"),
			is_chinadns_plan: ($dns_plan != "2"),
			cache_total: $cache_total,
			cache_valid: $cache_valid,
			cache_stale: $cache_stale,
			cache_mtime: $cache_mtime,
			cache_entries: $cache_entries,
			verdict_total: $verdict_total,
			verdict_cn: $verdict_cn,
			verdict_foreign: $verdict_foreign,
			verdict_entries: $verdict_entries,
			ip_geo: $ip_geo
		}'
}

case "${ACTION}" in
view)
	emit_view_json
	;;
apply|flush|remove)
	ID="${RPC_ID}"
	out=$(sh /koolshare/ss/ssconfig.sh reload_chinadns_cache "${ACTION}" "${TARGET_DOMAIN}" 2>&1)
	rc=$?
	if [ "${rc}" = "0" ]; then
		case "${out}" in
		*CHINADNS_REMOVED*) http_response "ok:removed" >/dev/null ;;
		*CHINADNS_RELOADED*) http_response "ok:reloaded" >/dev/null ;;
		*CHINADNS_SAVED_IDLE*) http_response "ok:saved" >/dev/null ;;
		*) http_response "ok:reloaded" >/dev/null ;;
		esac
	else
		http_response "err:${out}" >/dev/null
		exit 1
	fi
	;;
*)
	[ -n "${RPC_ID}" ] && { ID="${RPC_ID}"; http_response "FSS_DENIED" >/dev/null; }
	exit 1
	;;
esac
