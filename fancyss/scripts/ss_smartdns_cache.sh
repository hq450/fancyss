#!/bin/sh
# SmartDNS cache viewer, flush, snapshot and hot-apply helper.
# Invoked via ss_admin.sh (read view or authenticated control RPC).

. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_jq.sh
. /koolshare/scripts/ss_dns_cache_common.sh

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
	local conf="/tmp/smartdns_fancyss.conf" slot="" f=""
	if [ -s /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		if [ -n "${slot}" ] && [ -f "/tmp/fancyss-host/${slot}/smart" ] && [ -r "/tmp/fancyss-host/${slot}/dns.conf" ]; then
			conf="/tmp/fancyss-host/${slot}/dns.conf"
		fi
	fi
	if [ -r "${conf}" ]; then
		f=$(awk '$1=="cache-file"{print $2; exit}' "${conf}" 2>/dev/null)
	fi
	if [ -n "${f}" ]; then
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
		read -r audit_total audit_hits <<-EOF
		$(printf '%s\n' "${parsed_audit}" | awk -F "$(printf '\037')" '$1=="STATS"{print $2, $3; exit}')
		EOF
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
	# Never present the previous policy's snapshot after an OD rule change.
	case "$live_cache" in *_od_*.cache) snap_file="$live_cache.snapshot" ;; esac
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
	ip_geo_json=$(fss_dns_cache_build_ip_geo_json "${uniq_ips}" "${jq_bin}")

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
		*)
			http_response "err:${out:-smartdns reload failed}" >/dev/null
			exit 1
			;;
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
