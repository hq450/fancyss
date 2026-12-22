#!/bin/sh
# ChinaDNS-NG cache viewer (live SIGUSR1 dump + dns_cache_mgr), flush, single-domain remove, and hot-apply helper.
# Invoked via ss_admin.sh (read view or authenticated control RPC).

. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_jq.sh
. /koolshare/scripts/ss_dns_cache_common.sh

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

chinadns_active_conf() {
	local slot=""
	if [ -s /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		if [ -n "${slot}" ] && [ ! -f "/tmp/fancyss-host/${slot}/smart" ] && [ -r "/tmp/fancyss-host/${slot}/dns.conf" ]; then
			printf '%s\n' "/tmp/fancyss-host/${slot}/dns.conf"
			return 0
		fi
	fi
	printf '%s\n' "/tmp/chinadns_ng.conf"
}

chinadns_find_cache_db() {
	local conf="$(chinadns_active_conf)" f=""
	if [ -r "${conf}" ]; then
		f=$(awk '$1=="cache-db"{print $2; exit}' "${conf}" 2>/dev/null)
	fi
	if [ -n "${f}" ] && [ -s "${f}" ]; then
		printf '%s\n' "${f}"
		return 0
	fi
	grep -q '^# FSS_JOINT ' "$conf" 2>/dev/null && return 1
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
	local conf="$(chinadns_active_conf)" f=""
	if [ -r "${conf}" ]; then
		f=$(awk '$1=="verdict-cache-db"{print $2; exit}' "${conf}" 2>/dev/null)
	fi
	if [ -n "${f}" ] && [ -s "${f}" ]; then
		printf '%s\n' "${f}"
		return 0
	fi
	grep -q '^# FSS_JOINT ' "$conf" 2>/dev/null && return 1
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
		read -r cache_total cache_valid cache_stale <<-EOF
		$(printf '%s\n' "${parsed_cache}" | awk -F "$(printf '\037')" '$1=="STATS"{print $2, $3, $4; exit}')
		EOF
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
		read -r verdict_total verdict_cn verdict_foreign <<-EOF
		$(printf '%s\n' "${parsed_verdict}" | awk -F "$(printf '\037')" '$1=="STATS"{print $2, $3, $4; exit}')
		EOF
		verdict_json=$(printf '%s\n' "${parsed_verdict}" | awk -F "$(printf '\037')" '$1=="ROW"{
			printf "%s\037%s\n", $2, $3
		}' | "${jq_bin}" -Rsc '
			split("\n") | map(select(length>0)) | map(split("\u001f") | {
				domain: .[0],
				is_china: (.[1] == "1")
			})
		' 2>/dev/null || echo "[]")
	fi

	# 3. Fast batch IP geo tagging (cn / overseas / lan) via shared helper
	local uniq_ips=""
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
	ip_geo_json=$(fss_dns_cache_build_ip_geo_json "${uniq_ips}" "${jq_bin}")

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
		*)
			http_response "err:${out:-chinadns reload failed}" >/dev/null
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
