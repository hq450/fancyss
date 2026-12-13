#!/bin/sh
# SmartDNS cache viewer, flush, snapshot and hot-apply helper.
# Invoked via ss_admin.sh (read view or authenticated control RPC).

. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_jq.sh

if [ "$1" = "view" ]; then
	ACTION="view"
	RPC_ID=""
else
	if [ "${FSS_ADMIN_RPC:-0}" != "1" ]; then
		. /koolshare/scripts/ss_admin_policy.sh
		fss_admin_reject_rpc "$1"
		exit 1
	fi
	RPC_ID="$1"
	ACTION="$2"
fi

unset FSS_ADMIN_RPC

smartdns_is_running() {
	pidof smartdns >/dev/null 2>&1
}

smartdns_active_cache_file() {
	local conf="/tmp/smartdns_fancyss.conf" f=""
	if [ -r "${conf}" ]; then
		f=$(awk '$1=="cache-file"{print $2; exit}' "${conf}" 2>/dev/null)
	fi
	if [ -n "${f}" ] && [ -f "${f}" ]; then
		printf '%s\n' "${f}"
		return 0
	fi
	return 1
}

emit_view_json() {
	local running=0 audit_file="/tmp/smartdns_audit.txt" snap_file="/tmp/smartdns_snapshot.cache"
	local live_cache="" audit_json="[]" snap_json="[]" ip_geo_json="{}" snap_mtime=0 snap_source=""
	local audit_total=0 audit_hits=0 snap_total=0
	local parsed_audit="" snap_raw=""
	local jq_bin=""

	jq_bin=$(fss_pick_jq_bin 2>/dev/null) || jq_bin="jq"
	smartdns_is_running && running=1

	# 1. Live audit view (zero interruption): parse latest unique domain+qtype entries (up to 300).
	if [ -s "${audit_file}" ]; then
		# Format: [2026-12-13 07:10:53,549] 127.0.0.1 query www.baidu.com, type 1, time 0ms, speed: 40.5ms, group chn, result 183.2.172.177
		parsed_audit=$(tail -n 2000 "${audit_file}" 2>/dev/null | awk '
			function trim(s) { gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", s); return s }
			/ query / {
				line = $0
				ts = ""
				if (match(line, /^\[[^]]+\]/)) {
					ts = substr(line, 2, RLENGTH - 2)
					sub(/,[0-9]+$/, "", ts)
				}
				qpos = index(line, " query ")
				if (qpos <= 0) next
				rest = substr(line, qpos + 7)
				c1 = index(rest, ", ")
				if (c1 <= 0) next
				dom = trim(substr(rest, 1, c1 - 1))
				if (dom == "") next
				qtype = ""; qtime = ""; spd = ""; grp = ""; res = ""
				if (match(rest, /, type [0-9]+/)) {
					qtype = substr(rest, RSTART + 7, RLENGTH - 7)
				}
				if (match(rest, /, time [0-9]+ms/)) {
					qtime = substr(rest, RSTART + 7, RLENGTH - 9)
				}
				if (match(rest, /, speed: [^,]+/)) {
					spd = trim(substr(rest, RSTART + 9, RLENGTH - 9))
				}
				if (match(rest, /, group [^,]+/)) {
					grp = trim(substr(rest, RSTART + 8, RLENGTH - 8))
				}
				rpos = index(rest, ", result ")
				if (rpos > 0) {
					res = trim(substr(rest, rpos + 9))
				}
				if (qtype == "1") qtype = "A"
				else if (qtype == "28") qtype = "AAAA"
				else if (qtype == "65") qtype = "HTTPS"
				else if (qtype == "5") qtype = "CNAME"
				else if (qtype == "12") qtype = "PTR"
				else if (qtype == "16") qtype = "TXT"
				else if (qtype == "") qtype = "?"
				key = dom "\037" qtype
				if (!(key in seen)) {
					order[++n] = key
				}
				seen[key] = dom "\037" qtype "\037" res "\037" grp "\037" qtime "\037" spd "\037" ts
				# Move key to latest position
				latest[key] = ++seq
				seq_key[seq] = key
				total_queries++
				if (qtime == "0") hit_queries++
			}
			END {
				printf "STATS\037%d\037%d\n", total_queries + 0, hit_queries + 0
				emitted = 0
				for (i = seq; i >= 1 && emitted < 300; i--) {
					k = seq_key[i]
					if (k != "" && latest[k] == i && !(k in done)) {
						done[k] = 1
						printf "ROW\037%s\n", seen[k]
						emitted++
					}
				}
			}
		')
		audit_total=$(printf '%s\n' "${parsed_audit}" | awk -F "$(printf '\037')" '$1=="STATS"{print $2; exit}')
		audit_hits=$(printf '%s\n' "${parsed_audit}" | awk -F "$(printf '\037')" '$1=="STATS"{print $3; exit}')
		audit_json=$(printf '%s\n' "${parsed_audit}" | awk -F "$(printf '\037')" '$1=="ROW"{
			printf "%s\037%s\037%s\037%s\037%s\037%s\037%s\n", $2, $3, $4, $5, $6, $7, $8
		}' | "${jq_bin}" -Rsc '
			split("\n") | map(select(length>0)) | map(split("\u001f") | {
				domain: .[0],
				qtype: .[1],
				result: (.[2] // ""),
				group: (.[3] // ""),
				time_ms: (if (.[4] // "") == "" then -1 else ((.[4] | tonumber?) // -1) end),
				speed: (.[5] // ""),
				ts: (.[6] // "")
			})
		' 2>/dev/null || echo "[]")
	fi

	# 2. Snapshot view (exact remaining TTL via smartdns --cache-print)
	live_cache=$(smartdns_active_cache_file 2>/dev/null || true)
	if [ -s "${snap_file}" ]; then
		snap_source="${snap_file}"
	elif [ -n "${live_cache}" ] && [ -s "${live_cache}" ]; then
		snap_source="${live_cache}"
	fi
	if [ -n "${snap_source}" ] && [ -x /koolshare/bin/smartdns ]; then
		snap_mtime=$(date -r "${snap_source}" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "")
		snap_raw=$(/koolshare/bin/smartdns --cache-print "${snap_source}" 2>/dev/null | awk '
			function trim(s) { gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", s); return s }
			/^load cache file / {
				if (match($0, /total [0-9]+ records/)) {
					tot = substr($0, RSTART + 6, RLENGTH - 14)
					printf "TOTAL\037%s\n", tot
				}
				next
			}
			/^domain: / {
				line = $0
				dom=""; qt=""; rc=""; ttl=""; spd=""; res=""
				if (match(line, /^domain: [^,]+/)) dom = trim(substr(line, 9, RLENGTH - 8))
				if (match(line, /, qtype: [0-9]+/)) qt = substr(line, RSTART + 9, RLENGTH - 9)
				if (match(line, /, rcode: [0-9]+/)) rc = substr(line, RSTART + 9, RLENGTH - 9)
				if (match(line, /, ttl: -?[0-9]+/)) ttl = substr(line, RSTART + 7, RLENGTH - 7)
				if (match(line, /, speed: [^,]+/)) spd = trim(substr(line, RSTART + 9, RLENGTH - 9))
				rpos = index(line, ", result: ")
				if (rpos > 0) res = trim(substr(line, rpos + 10))
				if (qt == "1") qt = "A"
				else if (qt == "28") qt = "AAAA"
				else if (qt == "65") qt = "HTTPS"
				else if (qt == "5") qt = "CNAME"
				else if (qt == "16") qt = "TXT"
				if (dom != "" && count < 400) {
					count++
					printf "ROW\037%s\037%s\037%s\037%s\037%s\037%s\n", dom, qt, res, ttl, spd, rc
				}
			}
		')
		snap_total=$(printf '%s\n' "${snap_raw}" | awk -F "$(printf '\037')" '$1=="TOTAL"{print $2; exit}')
		snap_json=$(printf '%s\n' "${snap_raw}" | awk -F "$(printf '\037')" '$1=="ROW"{
			printf "%s\037%s\037%s\037%s\037%s\037%s\n", $2, $3, $4, $5, $6, $7
		}' | "${jq_bin}" -Rsc '
			split("\n") | map(select(length>0)) | map(split("\u001f") | {
				domain: .[0],
				qtype: .[1],
				result: (.[2] // ""),
				ttl: ((.[3] | tonumber?) // 0),
				speed: (.[4] // ""),
				rcode: ((.[5] | tonumber?) // 0)
			})
		' 2>/dev/null || echo "[]")
	fi

	# 3. Fast on-demand IP geo tagging (cn / overseas / lan) via kernel ipset chnroute/chnroute6
	#    with /tmp/chnroute.txt fallback when ipset is not loaded.
	local uniq_ips="" has_ipset_v4=0 has_ipset_v6=0 ipset_names=""
	uniq_ips=$(printf '%s\n%s\n' "${parsed_audit}" "${snap_raw}" | awk -F "$(printf '\037')" '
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

	"${jq_bin}" -cn \
		--argjson running "${running}" \
		--arg dns_plan "$(dbus get ss_basic_dns_plan)" \
		--arg ss_enable "$(dbus get ss_basic_enable)" \
		--argjson audit_total "${audit_total:-0}" \
		--argjson audit_hits "${audit_hits:-0}" \
		--argjson snap_total "${snap_total:-0}" \
		--arg snap_mtime "${snap_mtime}" \
		--argjson audit "${audit_json}" \
		--argjson snapshot "${snap_json}" \
		--argjson ip_geo "${ip_geo_json}" \
		'{
			running: ($running == 1),
			ss_enable: ($ss_enable == "1"),
			is_smartdns_plan: ($dns_plan == "2"),
			audit_total: $audit_total,
			audit_hits: $audit_hits,
			audit_entries: $audit,
			snapshot_total: $snap_total,
			snapshot_mtime: $snap_mtime,
			snapshot_entries: $snapshot,
			ip_geo: $ip_geo
		}'
}

case "${ACTION}" in
view)
	emit_view_json
	;;
apply|flush|snapshot)
	ID="${RPC_ID}"
	out=$(sh /koolshare/ss/ssconfig.sh reload_smartdns_cache "${ACTION}" 2>&1)
	rc=$?
	if [ "${rc}" = "0" ]; then
		case "${out}" in
		*SMARTDNS_RELOADED*) http_response "ok:reloaded" >/dev/null ;;
		*SMARTDNS_SAVED_IDLE*) http_response "ok:saved" >/dev/null ;;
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
