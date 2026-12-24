#!/bin/sh

PATH="/bin:/sbin:/usr/bin:/usr/sbin:/koolshare/bin:${PATH}"
export PATH
. /koolshare/scripts/ss_common_util.sh
. /koolshare/scripts/ss_listeners.sh

ss_basic_mode="$(dbus get ss_basic_mode 2>/dev/null)"

OUTPUT_FILE="/tmp/upload/ss_shunt_stats.json"
XRAY_CONFIG_FILE="/koolshare/ss/xray.json"
HOST_CORE_FILE=""
if [ -s /koolshare/configs/fancyss/shunt-ledger/ingress ] && [ -f /tmp/fancyss-host/active ]; then
	read -r host_slot </tmp/fancyss-host/active
	case "$host_slot" in a|b)
		XRAY_CONFIG_FILE="/tmp/fancyss-host/$host_slot/xray.json"
		HOST_CORE_FILE="/tmp/fancyss-host/$host_slot/core.json"
		;;
	esac
fi
XRAY_API_SERVER="127.0.0.1:10085"
OUTPUT_MODE="${1:-api}"
FOLLOW_WS_STATE_FILE="/var/run/fancyss-shunt-stats-follow.state"

follow_ws_cleanup_state() {
	local state_pid=""
	local state_token=""

	[ -f "${FOLLOW_WS_STATE_FILE}" ] || return 0
	read -r state_pid state_token < "${FOLLOW_WS_STATE_FILE}" 2>/dev/null || return 0
	[ "${state_pid}" = "$$" ] || return 0
	[ -n "${FSS_SHUNT_FOLLOW_TOKEN:-}" ] || return 0
	[ "${state_token}" = "${FSS_SHUNT_FOLLOW_TOKEN}" ] || return 0
	rm -f "${FOLLOW_WS_STATE_FILE}" >/dev/null 2>&1
}

follow_ws_is_current_owner() {
	local state_pid=""
	local state_token=""

	[ -f "${FOLLOW_WS_STATE_FILE}" ] || return 1
	read -r state_pid state_token < "${FOLLOW_WS_STATE_FILE}" 2>/dev/null || return 1
	[ "${state_pid}" = "$$" ] || return 1
	[ -n "${FSS_SHUNT_FOLLOW_TOKEN:-}" ] || return 1
	[ "${state_token}" = "${FSS_SHUNT_FOLLOW_TOKEN}" ]
}

follow_ws_sleep_guarded() {
	local remain="${1:-6}"

	while [ "${remain}" -gt 0 ]
	do
		follow_ws_is_current_owner || return 1
		[ "${PPID}" != "1" ] || return 1
		sleep 1
		remain=$((remain - 1))
	done
	return 0
}

follow_ws_prepare_owner() {
	local old_pid=""
	local old_token=""
	local stale_pid=""

	FSS_SHUNT_FOLLOW_TOKEN="$(date +%s).$$.${RANDOM:-0}"
	export FSS_SHUNT_FOLLOW_TOKEN
	mkdir -p "${FOLLOW_WS_STATE_FILE%/*}" >/dev/null 2>&1 || true
	ps w 2>/dev/null | grep -F "sh /koolshare/scripts/ss_shunt_stats.sh follow_ws" | grep -v grep | awk -v self="$$" '{if ($1 != self) print $1}' | while IFS= read -r stale_pid
	do
		[ -n "${stale_pid}" ] || continue
		kill "${stale_pid}" >/dev/null 2>&1 || true
	done
	if [ -f "${FOLLOW_WS_STATE_FILE}" ]; then
		read -r old_pid old_token < "${FOLLOW_WS_STATE_FILE}" 2>/dev/null || true
	fi
	printf '%s %s\n' "$$" "${FSS_SHUNT_FOLLOW_TOKEN}" > "${FOLLOW_WS_STATE_FILE}"
	if [ -n "${old_pid}" ] && [ "${old_pid}" != "$$" ]; then
		kill "${old_pid}" >/dev/null 2>&1 || true
	fi
}

run_ws_once() {
	local cache_file="$OUTPUT_FILE"
	local sample_dir="/tmp/fss-shunt-stats.$$.${RANDOM:-0}"
	local orig_mode="$OUTPUT_MODE"
	local rc=0
	(umask 077; mkdir "$sample_dir") || return 1
	OUTPUT_MODE="$orig_mode"
	OUTPUT_FILE="$sample_dir/stats"
	ss_basic_mode="$(dbus get ss_basic_mode 2>/dev/null)"
	main
	rc=$?
	if [ "$rc" = "0" ] && [ -s "$OUTPUT_FILE" ]; then
		if [ "$orig_mode" = monitor ]; then
			cat "$OUTPUT_FILE"
		else
			mv -f "$OUTPUT_FILE" "$cache_file"
		fi
	fi
	rm -f "$OUTPUT_FILE" >/dev/null 2>&1
	rmdir "$sample_dir" >/dev/null 2>&1 || true
	OUTPUT_FILE="$cache_file"
	OUTPUT_MODE="$orig_mode"
	return "$rc"
}

follow_ws_stream() {
	follow_ws_prepare_owner
	trap 'follow_ws_cleanup_state' EXIT INT TERM PIPE
	while true
	do
		follow_ws_is_current_owner || break
		[ "${PPID}" != "1" ] || break
		run_ws_once || break
		follow_ws_sleep_guarded 6 || break
	done
}

write_empty_payload() {
	local enabled="$1"
	local ok="$2"
	mkdir -p /tmp/upload >/dev/null 2>&1
	cat > "${OUTPUT_FILE}" <<-EOF
	{"ok":${ok:-0},"enabled":${enabled:-0},"updated_at":$(date +%s),"summary":{"memory_rss_kb":0,"memory_text":"","uptime_seconds":-1,"uptime_text":"","total_uplink":0,"total_downlink":0,"total_traffic":0,"traffic_ready":0,"connection_count":"","connection_text":""},"stats":{}}
	EOF
}

write_process_state_payload() {
	local enabled="$1"
	local ok="$2"
	local rss_kb="$3"
	local memory_text="$4"
	local uptime_secs="$5"
	local uptime_text="$6"

	mkdir -p /tmp/upload >/dev/null 2>&1
	cat > "${OUTPUT_FILE}" <<-EOF
	{"ok":${ok:-1},"enabled":${enabled:-1},"updated_at":$(date +%s),"summary":{"memory_rss_kb":${rss_kb:-0},"memory_text":"${memory_text}","uptime_seconds":${uptime_secs:--1},"uptime_text":"${uptime_text}","total_uplink":0,"total_downlink":0,"total_traffic":0,"traffic_ready":0,"connection_count":"","connection_text":""},"stats":{}}
	EOF
}

respond_api() {
	printf '{"result":"%s"}\n' "${1:-ok}"
}

emit_response() {
	[ "$OUTPUT_MODE" != monitor ] || return 0
	if [ "${OUTPUT_MODE}" = "ws" ]; then
		[ -s "${OUTPUT_FILE}" ] && cat "${OUTPUT_FILE}"
	else
		respond_api "${1:-ok}"
	fi
}

pick_xray_bin() {
	if command -v xray >/dev/null 2>&1; then
		command -v xray
		return 0
	fi
	if [ -x "/koolshare/bin/xray" ]; then
		echo "/koolshare/bin/xray"
		return 0
	fi
	return 1
}

pick_xapi_tool() {
	if command -v xapi-tool >/dev/null 2>&1; then
		command -v xapi-tool
		return 0
	fi
	if [ -x "/koolshare/bin/xapi-tool" ]; then
		echo "/koolshare/bin/xapi-tool"
		return 0
	fi
	return 1
}

is_xray_api_ready() {
	fss_named_listener tcp 10085 xray local4 >/dev/null
}

collect_observatory_payload() {
	local xapi_tool="$1" bal_csv=""
	[ -n "${xapi_tool}" ] || return 0
	if [ -s "${HOST_CORE_FILE}" ]; then
		grep -q '"observatory":true' "${HOST_CORE_FILE}" 2>/dev/null || return 0
		bal_csv="$(jq -r '(.balancers // []) | join(",")' "${HOST_CORE_FILE}" 2>/dev/null || true)"
	elif grep -q '"ObservatoryService"' "${XRAY_CONFIG_FILE}" 2>/dev/null; then
		bal_csv="$(jq -r '(.routing.balancers // []) | map(.tag) | join(",")' "${XRAY_CONFIG_FILE}" 2>/dev/null || true)"
	else
		return 0
	fi
	if [ -n "${bal_csv}" ]; then
		run "${xapi_tool}" observatory-status --server "${XRAY_API_SERVER}" --balancers "${bal_csv}" 2>/dev/null || true
	else
		run "${xapi_tool}" observatory-status --server "${XRAY_API_SERVER}" 2>/dev/null || true
	fi
}

collect_stats_payload() {
	local xapi_tool="" obs_json=""
	local xray_bin="$1"
	if xapi_tool="$(pick_xapi_tool 2>/dev/null)"; then
		obs_json="$(collect_observatory_payload "${xapi_tool}")"
		[ -n "${obs_json}" ] || obs_json="null"
		# xapi-tool totals include direct, block and API outbounds.
		# Count each physical proxy tag once, even if several cards share it.
		run "${xapi_tool}" stats-query --server "${XRAY_API_SERVER}" --pattern "outbound>>>" 2>/dev/null |
			jq -ces --argjson obs "${obs_json}" 'select(length==1)|.[0]|select(.summary.traffic_ready==1 and (.stats|type=="object"))|
			[.stats|to_entries[]|select(.key|test("^proxy[0-9]+$"))|.value] as $p |
			.summary.total_uplink=([$p[].uplink]|add//0) |
			.summary.total_downlink=([$p[].downlink]|add//0) |
			.summary.total_traffic=(.summary.total_uplink+.summary.total_downlink) |
			.summary.proxy_count=($p|length) | .ok=1 | .enabled=1 | .updated_at=(now|floor) |
			(if $obs != null then .observatory = $obs else . end)'
		return $?
	fi
	run "${xray_bin}" api statsquery --server="${XRAY_API_SERVER}" 2>/dev/null | awk '
	function flush_stat(tag, uplink, downlink, total, first_item) {
		if (tag == "" || (tag !~ /^proxy[0-9]+$/ && tag != "direct")) {
			return
		}
		uplink += 0
		downlink += 0
		total = uplink + downlink
		if (first_json == 0) {
			printf ","
		}
		first_json = 0
		printf "\"%s\":{\"uplink\":%.0f,\"downlink\":%.0f,\"total\":%.0f}", tag, uplink, downlink, total
	}
	BEGIN {
		first_json = 1
		stat_name = ""
	}
	{
		if ($0 ~ /"name"[[:space:]]*:/) {
			stat_name = $0
			sub(/^.*"name"[[:space:]]*:[[:space:]]*"/, "", stat_name)
			sub(/".*$/, "", stat_name)
			next
		}
		if ($0 ~ /"value"[[:space:]]*:/) {
			stat_value = $0
			sub(/^.*"value"[[:space:]]*:[[:space:]]*/, "", stat_value)
			sub(/[^0-9].*$/, "", stat_value)
			if (stat_name ~ /^outbound>>>/) {
				split(stat_name, parts, ">>>")
				tag = parts[2]
				direction = parts[4]
				if (direction == "uplink") {
					uplink[tag] += stat_value + 0
				} else if (direction == "downlink") {
					downlink[tag] += stat_value + 0
				}
			}
			stat_name = ""
		}
	}
	END {
		proxy_up = 0
		proxy_down = 0
		printf "{\"ok\":1,\"enabled\":1,\"updated_at\":%d,\"summary\":{\"total_uplink\":", systime()
		for (tag in uplink) {
			if (tag ~ /^proxy[0-9]+$/) proxy_up += uplink[tag]
		}
		for (tag in downlink) {
			if (tag ~ /^proxy[0-9]+$/) proxy_down += downlink[tag]
		}
		printf "%.0f,\"total_downlink\":%.0f,\"total_traffic\":%.0f,\"traffic_ready\":1,\"connection_count\":\"\",\"connection_text\":\"\"},\"stats\":{", proxy_up, proxy_down, proxy_up + proxy_down
		for (tag in uplink) {
			seen[tag] = 1
		}
		for (tag in downlink) {
			seen[tag] = 1
		}
		for (tag in seen) {
			flush_stat(tag, uplink[tag], downlink[tag])
		}
		printf "}}"
	}'
}

get_main_xray_pid() {
	local pid=""
	local cmdline=""

	for pid in $(pidof xray 2>/dev/null)
	do
		[ -r "/proc/${pid}/cmdline" ] || continue
		cmdline="$(tr '\000' ' ' < "/proc/${pid}/cmdline" 2>/dev/null)"
		case "${cmdline}" in
		*"/koolshare/bin/xray run -c $XRAY_CONFIG_FILE "*)
			[ "/proc/$pid/exe" -ef /koolshare/bin/xray ] || { [ -L "/proc/$pid/exe" ] && [ ! -e "/proc/$pid/exe" ] && [ "$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | sed -n '1p')" -ef /koolshare/bin/xray ]; } || continue
			printf '%s\n' "${pid}"
			return 0
			;;
		esac
	done
	[ "$XRAY_CONFIG_FILE" = /koolshare/ss/xray.json ] || return 1
	ps w 2>/dev/null | awk '
		$0 ~ /\/koolshare\/bin\/xray run -c \/koolshare\/ss\/xray\.json/ {
			print $1
			exit
		}
	'
}

get_main_xray_rss_kb() {
	local pid="$1"
	local rss_kb=""

	[ -n "${pid}" ] || return 1
	if [ -r "/proc/${pid}/status" ]; then
		rss_kb="$(awk '/VmRSS:/ {print $2; exit}' "/proc/${pid}/status" 2>/dev/null)"
	fi
	[ -n "${rss_kb}" ] || rss_kb="0"
	printf '%s\n' "${rss_kb}"
}

format_memory_text() {
	local rss_kb="$1"

	[ -n "${rss_kb}" ] || rss_kb="0"
	if [ "${rss_kb}" -ge 1024 ] 2>/dev/null; then
		awk -v kb="${rss_kb}" 'BEGIN {printf "%.1f MB", kb / 1024}'
	elif [ "${rss_kb}" -gt 0 ] 2>/dev/null; then
		printf '%s KB' "${rss_kb}"
	fi
}

get_main_xray_uptime_seconds() {
	local pid="$1"
	local start_ticks=""
	local uptime_secs=""
	local system_uptime=""
	local clock_ticks=""

	[ -n "${pid}" ] || return 1
	[ -r "/proc/${pid}/stat" ] || return 1
	start_ticks="$(awk '{print $22; exit}' "/proc/${pid}/stat" 2>/dev/null)"
	[ -n "${start_ticks}" ] || return 1
	system_uptime="$(awk -F '.' 'NR==1 {print $1; exit}' /proc/uptime 2>/dev/null)"
	[ -n "${system_uptime}" ] || return 1
	clock_ticks="$(getconf CLK_TCK 2>/dev/null | sed -n '1p')"
	[ -n "${clock_ticks}" ] || clock_ticks="100"
	uptime_secs=$((system_uptime - start_ticks / clock_ticks))
	[ "${uptime_secs}" -ge 0 ] 2>/dev/null || uptime_secs=0
	printf '%s\n' "${uptime_secs}"
}

format_uptime_text() {
	local uptime_secs="$1"
	local days=0
	local hours=0
	local mins=0
	local secs=0

	[ -n "${uptime_secs}" ] || uptime_secs="0"
	days=$((uptime_secs / 86400))
	hours=$(((uptime_secs % 86400) / 3600))
	mins=$(((uptime_secs % 3600) / 60))
	secs=$((uptime_secs % 60))

	if [ "${days}" -gt 0 ]; then
		printf '%s天%s时%s分%s秒' "${days}" "${hours}" "${mins}" "${secs}"
	elif [ "${hours}" -gt 0 ]; then
		printf '%s时%s分%s秒' "${hours}" "${mins}" "${secs}"
	elif [ "${mins}" -gt 0 ]; then
		printf '%s分%s秒' "${mins}" "${secs}"
	else
		printf '%s秒' "${secs}"
	fi
}

append_process_summary() {
	local payload="$1"
	local rss_kb="$2"
	local memory_text="$3"
	local uptime_secs="$4"
	local uptime_text="$5"

	[ -n "${payload}" ] || return 1
	printf '%s\n' "${payload}" | awk -v rss="${rss_kb}" -v text="${memory_text}" -v uptime="${uptime_secs}" -v uptime_text="${uptime_text}" '
		BEGIN {
			gsub(/\\/, "\\\\", text)
			gsub(/"/, "\\\"", text)
			gsub(/\\/, "\\\\", uptime_text)
			gsub(/"/, "\\\"", uptime_text)
		}
		{
			sub(/"summary":\{/, "\"summary\":{\"memory_rss_kb\":" rss ",\"memory_text\":\"" text "\",\"uptime_seconds\":" uptime ",\"uptime_text\":\"" uptime_text "\",")
			print
		}
	'
}

main() {
	local xray_bin=""
	local payload=""
	local pid=""
	local rss_kb="0"
	local memory_text=""
	local uptime_secs="-1"
	local uptime_text=""

	if [ "${ss_basic_mode}" != "7" ]; then
		if [ ! -s "${XRAY_CONFIG_FILE}" ] || ! grep -q '"StatsService"' "${XRAY_CONFIG_FILE}" 2>/dev/null; then
			write_empty_payload 0 1
			emit_response "ok"
			return 0
		fi
	fi
	pid="$(get_main_xray_pid)"
	if [ -z "${pid}" ]; then
		write_process_state_payload 1 1 0 "" -1 "xray not running!"
		emit_response "ok"
		return 0
	fi
	rss_kb="$(get_main_xray_rss_kb "${pid}" 2>/dev/null || echo 0)"
	memory_text="$(format_memory_text "${rss_kb}" 2>/dev/null)"
	uptime_secs="$(get_main_xray_uptime_seconds "${pid}" 2>/dev/null || echo 0)"
	uptime_text="$(format_uptime_text "${uptime_secs}" 2>/dev/null)"
	if [ "${OUTPUT_MODE}" = "ws" ]; then
		write_process_state_payload 1 1 "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}"
		emit_response "ok"
	fi
	[ -s "${XRAY_CONFIG_FILE}" ] || {
		write_process_state_payload 1 1 "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}"
		emit_response "ok"
		return 0
	}
	grep -q '"StatsService"' "${XRAY_CONFIG_FILE}" 2>/dev/null || {
		write_process_state_payload 1 1 "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}"
		emit_response "ok"
		return 0
	}
	grep -q '"port":[[:space:]]*10085' "${XRAY_CONFIG_FILE}" 2>/dev/null || {
		write_process_state_payload 1 1 "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}"
		emit_response "ok"
		return 0
	}
	is_xray_api_ready || {
		write_process_state_payload 1 1 "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}"
		emit_response "ok"
		return 0
	}
	xray_bin="$(pick_xray_bin)" || {
		write_process_state_payload 1 1 "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}"
		emit_response "ok"
		return 0
	}
	payload="$(collect_stats_payload "${xray_bin}")"
	if [ -n "${payload}" ]; then
		payload="$(append_process_summary "${payload}" "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}")"
		printf '%s\n' "${payload}" > "${OUTPUT_FILE}"
	else
		write_process_state_payload 1 1 "${rss_kb}" "${memory_text}" "${uptime_secs}" "${uptime_text}"
	fi
	emit_response "ok"
}

if [ "$1" = "follow_ws" ]; then
	follow_ws_stream
	exit 0
fi

# Concurrent browser reads must each emit the process sample and counters from
# their own request. Publish the finished snapshot for legacy file readers.
if [ "$OUTPUT_MODE" = ws ] || [ "$OUTPUT_MODE" = monitor ]; then
	run_ws_once
else
	main "$@"
fi
