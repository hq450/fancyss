#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

FSS_BASE_EAGER_NODE_ENV=0
FSS_BASE_SKIP_SHUNT_SOURCE=1
FSS_BASE_SKIP_ACL_INIT=1
source /koolshare/scripts/ss_base.sh
unset FSS_BASE_EAGER_NODE_ENV FSS_BASE_SKIP_SHUNT_SOURCE FSS_BASE_SKIP_ACL_INIT
. /koolshare/scripts/ss_failover.sh

LOGFILE_F=/tmp/upload/ssf_status.txt
LOGFILE_C=/tmp/upload/ssc_status.txt
LOGSTREAM_F=/tmp/upload/ssf_status.stream
LOGSTREAM_C=/tmp/upload/ssc_status.stream
STATUS_FRONT_CACHE=/tmp/upload/ss_status_front.txt
STATUS_BACK_CACHE=/tmp/upload/ss_status.txt
STATUS_STATE_FILE=/tmp/upload/ss_status_daemon.json
#LOGTIME1=📅$(TZ=UTC-8 date -R "+%m-%d/%H:%M:%S")
LOGTIME1=⌚$(TZ=UTC-8 date -R "+%H:%M:%S")
CHK_INTER=$(dbus get ss_basic_interval)
COUNT=1
LAST_CACHE=""
rm -rf /tmp/upload/test.txt

get_node_name_by_id() {
	fss_get_node_field_plain "$1" name
}

pick_fastest_webtest_node() {
	local current_id="$1"
	local result_file="${2:-/tmp/upload/webtest_bakcup.txt}"
	local latency=""
	local node_id=""

	[ -s "${result_file}" ] || return 1
	awk -F '>' -v current="${current_id}" '
		$1 ~ /^[0-9]+$/ && $1 != current {
			if (!seen[$1]) {
				order[++count] = $1
				seen[$1] = 1
			}
			latency[$1] = $2
		}
		END {
			for (i = 1; i <= count; i++) {
				id = order[i]
				if (latency[id] ~ /^[0-9]+$/) {
					printf "%d\t%s\n", latency[id], id
				}
			}
		}
	' "${result_file}" 2>/dev/null | sort -n -k1,1 -k2,2n | while read -r latency node_id
	do
		[ -n "${node_id}" ] || continue
		if fss_node_id_exists "${node_id}" && ! fss_cn_node_is_marked "${node_id}";then
			printf '%s\n' "${node_id}"
			return 0
		fi
	done
}

append_status_log_line() {
	local logfile="$1"
	local streamfile="$2"
	local line="$3"
	printf '%s\n' "${line}" >> "${logfile}"
	printf '%s\n' "${line}" >> "${streamfile}"
}

clean_status_log() {
	local target="$1"
	[ -f "$target" ] || return 0
	[ "$(wc -l < "$target" 2>/dev/null | tr -d ' ')" -le "$LOG_MAX" ] && return 0
	if tail -n 500 "$target" > "${target}.tmp.$$" 2>/dev/null; then
		mv -f "${target}.tmp.$$" "$target" || rm -f "${target}.tmp.$$"
	else
		rm -f "${target}.tmp.$$"
	fi
}

LOGM() {
	echo $1
	logger $1
}

extract_status_ms() {
	printf '%s\n' "$1" | awk '{ v=""; while (match($0, /[0-9]+ ms/)) { v=substr($0, RSTART, RLENGTH-3); $0=substr($0, RSTART+RLENGTH) } if (v != "") print v }'
}

status_line_ok() {
	case "$1" in
	*✓*) return 0 ;;
	*) return 1 ;;
	esac
}

status_cache_foreign_line() {
	printf '%s' "${1%%@@*}"
}

status_cache_china_line() {
	printf '%s' "${1##*@@}"
}

status_probe_host() {
	local host="$1"
	host="${host#*://}"
	host="${host%%/*}"
	host="${host%%:*}"
	host="${host#www.}"
	printf '%s' "${host}"
}

status_daemon_state_snapshot() {
	[ -s "${STATUS_STATE_FILE}" ] || return 1
	awk '
		/"name"[[:space:]]*:[[:space:]]*"/ {
			s = $0
			sub(/.*"name"[[:space:]]*:[[:space:]]*"/, "", s)
			sub(/".*/, "", s)
			cur = s
			next
		}
		cur == "foreign4" || cur == "china" {
			if ($0 ~ /"ok"[[:space:]]*:/) {
				v = $0; sub(/.*"ok"[[:space:]]*:[[:space:]]*/, "", v); sub(/[^a-z].*/, "", v)
				ok[cur] = v
			} else if ($0 ~ /"status_code"[[:space:]]*:/) {
				v = $0; sub(/.*"status_code"[[:space:]]*:[[:space:]]*/, "", v); sub(/[^0-9].*/, "", v)
				code[cur] = v
			} else if ($0 ~ /"elapsed_ms"[[:space:]]*:/) {
				v = $0; sub(/.*"elapsed_ms"[[:space:]]*:[[:space:]]*/, "", v); sub(/[^0-9].*/, "", v)
				ms[cur] = v
			}
		}
		END {
			printf "%s\t%s\t%s\t%s\t%s\t%s\n", \
				(ok["foreign4"] != "" ? ok["foreign4"] : "false"), \
				(code["foreign4"] != "" ? code["foreign4"] : "0"), \
				(ms["foreign4"] != "" ? ms["foreign4"] : "0"), \
				(ok["china"] != "" ? ok["china"] : "false"), \
				(code["china"] != "" ? code["china"] : "0"), \
				(ms["china"] != "" ? ms["china"] : "0")
		}
	' "${STATUS_STATE_FILE}" 2>/dev/null
}

write_status_logs_from_cache() {
	local FSS_NODE_READONLY=1
	local cache_payload="$1"
	local current_name="$(get_node_name_by_id "$(fss_get_current_node_id)")"
	local foreign_line="$(status_cache_foreign_line "${cache_payload}")"
	local china_line="$(status_cache_china_line "${cache_payload}")"
	local foreign_ms="$(extract_status_ms "${foreign_line}")"
	local china_ms="$(extract_status_ms "${china_line}")"
	local foreign_url="${ss_basic_furl}"
	local china_url="${ss_basic_curl}"
	local foreign_host=""
	local china_host=""
	local foreign_ok=""
	local foreign_code=""
	local china_ok=""
	local china_code=""
	local snapshot=""
	local loop_count="${COUNT}"

	[ -n "${foreign_url}" ] || foreign_url="http://www.google.com/generate_204"
	[ -n "${china_url}" ] || china_url="http://connectivitycheck.platform.hicloud.com/generate_204"
	foreign_host="$(status_probe_host "${foreign_url}")"
	china_host="$(status_probe_host "${china_url}")"
	[ -n "${foreign_host}" ] || foreign_host="foreign"
	[ -n "${china_host}" ] || china_host="china"

	snapshot="$(status_daemon_state_snapshot)" || snapshot=""
	if [ -n "${snapshot}" ]; then
		IFS='	' read -r foreign_ok foreign_code foreign_ms china_ok china_code china_ms <<-EOF
		${snapshot}
		EOF
	fi

	[ -n "${foreign_ok}" ] || foreign_ok="$(status_line_ok "${foreign_line}" && echo true || echo false)"
	[ -n "${china_ok}" ] || china_ok="$(status_line_ok "${china_line}" && echo true || echo false)"
	[ -n "${foreign_code}" ] || foreign_code="$([ "${foreign_ok}" = "true" ] && echo 200 || echo 000)"
	[ -n "${china_code}" ] || china_code="$([ "${china_ok}" = "true" ] && echo 200 || echo 000)"

	LOGTIME1=⌚$(TZ=UTC-8 date -R "+%H:%M:%S")
	FOREIGN_SAMPLE_OK=0
	case "$foreign_ok:$foreign_code" in true:200|true:204) FOREIGN_SAMPLE_OK=1 ;; esac
	if [ "${foreign_ok}" = "true" ]; then
		append_status_log_line "${LOGFILE_F}" "${LOGSTREAM_F}" "${LOGTIME1} ➡️ ${foreign_host} ⏱ ${foreign_ms} ms 🌎 ${foreign_code} OK ✈️ ${current_name} 🧮${loop_count}"
	else
		append_status_log_line "${LOGFILE_F}" "${LOGSTREAM_F}" "${LOGTIME1} ➡️ ${foreign_host} ⏱ --- ms 🌎 ${foreign_code} failed ✈️ ${current_name} 🧮${loop_count}"
	fi
	if [ "${china_ok}" = "true" ]; then
		append_status_log_line "${LOGFILE_C}" "${LOGSTREAM_C}" "${LOGTIME1} ➡️ ${china_host} ⏱ ${china_ms} ms 🌎 ${china_code} OK 🧮${loop_count}"
	else
		append_status_log_line "${LOGFILE_C}" "${LOGSTREAM_C}" "${LOGTIME1} ➡️ ${china_host} ⏱ --- ms 🌎 ${china_code} failed 🧮${loop_count}"
	fi
}

refresh_status_cache_files() {
	local cache_payload=""
	cache_payload="$(cat "${STATUS_FRONT_CACHE}" 2>/dev/null)"
	[ -n "${cache_payload}" ] || return 1
	printf '%s@@%s\n' "${cache_payload}" "$(dbus get ss_heart_beat)" > "${STATUS_BACK_CACHE}"
	if [ "${cache_payload}" != "${LAST_CACHE}" ];then
		LAST_CACHE="${cache_payload}"
		write_status_logs_from_cache "${cache_payload}"
		return 0
	fi
	return 2
}

_get_interval() {
	case "$CHK_INTER" in
	1)
		echo "0-1000"
		;;
	2)
		echo "2000-5000"
		;;
	3)
		echo "6000-13000"
		;;
	4)
		echo "14000-29000"
		;;
	5)
		echo "30000-61000"
		;;
	esac
}

failover_action(){
	FLAG=$1
	PING=$2
	local current_id=$(fss_get_current_node_id)
	if [ "$ss_failover_s4_1" == "0" ];then
		[ "$FLAG" == "1" ] && LOGM "$LOGTIME1 fancyss：检测到连续$ss_failover_s1个状态故障，关闭插件！"
		[ "$FLAG" == "2" ] && LOGM "$LOGTIME1 fancyss：检测到最近$ss_failover_s2_1个状态中，故障次数超过$ss_failover_s2_2个，关闭插件！"
		[ "$FLAG" == "3" ] && LOGM "$LOGTIME1 fancyss：检测到最近$ss_failover_s3_1个状态平均延迟:$PING超过$ss_failover_s3_2 ms，关闭插件！"
		dbus set ss_basic_enable="0"
		# 关闭
		dbus set ss_heart_beat="1"
		run start-stop-daemon -S -q -b -x /koolshare/ss/ssconfig.sh -- stop
	elif [ "$ss_failover_s4_1" == "1" ];then
		[ "$FLAG" == "1" ] && LOGM "$LOGTIME1 fancyss：检测到连续$ss_failover_s1个状态故障，重启插件！"
		[ "$FLAG" == "2" ] && LOGM "$LOGTIME1 fancyss：检测到最近$ss_failover_s2_1个状态中，故障次数超过$ss_failover_s2_2个，重启插件！"
		[ "$FLAG" == "3" ] && LOGM "$LOGTIME1 fancyss：检测到最近$ss_failover_s3_1个状态平均延迟:$PING超过$ss_failover_s3_2 ms，重启插件！"
		# 重启
		run start-stop-daemon -S -q -b -x /koolshare/ss/ssconfig.sh -- restart
	elif [ "$ss_failover_s4_1" == "2" ];then
		local target="" strategy="$ss_failover_s4_2"
		[ "$switch_requested" != 1 ] || return
		switch_requested=1
		case "$strategy" in
		1) target=$(fss_get_failover_node_id) ;;
		2|3)
			if [ "$strategy" = 3 ]; then
				target=$(pick_fastest_webtest_node "$current_id" /tmp/upload/webtest_bakcup.txt)
			fi
			[ -n "$target" ] || target=$(fss_get_next_node_id_in_order "$current_id")
			if [ "$(fss_get_node_count)" -le 1 ]; then
				LOGM "$LOGTIME1 fancyss：只有一个节点，无法切换到下一个节点，关闭插件。"
				dbus set ss_basic_enable=0
				run start-stop-daemon -S -q -b -x /koolshare/ss/ssconfig.sh -- stop
				return
			fi ;;
		*) return ;;
		esac
		[ -n "$target" ] && [ "$target" != "$current_id" ] || return
		failover_retry_due "$current_id:$target:$strategy" || return
		run start-stop-daemon -S -q -b -x /koolshare/ss/ssconfig.sh -- failover "$current_id" "$target" "$strategy"
	fi	
}

failover_check_1(){
	local LINES=$(($ss_failover_s1 + 3))
	local START_MARK=$(cat "$LOGFILE_F" | sed '/fancyss/d' | tail -n "$LINES" | grep "===")
	if [ -n "$START_MARK" ];then
		#echo "$LOGTIME1 fancyss：1-检测到前$LINES行刚提交，先不检测！"
		return
	fi
	
	local OK_MARK=$(cat "$LOGFILE_F" | sed '/fancyss/d' | tail -n "$ss_failover_s1" | grep -Ec "200 OK|204 OK")
	if [ "$OK_MARK" == "0" ];then
		failover_action 1
	fi
}

failover_check_2(){
	local LINES=$(($ss_failover_s2_1 + 3))
	local START_MARK=$(cat "$LOGFILE_F" | sed '/fancyss/d' | tail -n "$LINES" | grep "===")
	if [ -n "$START_MARK" ];then
		#echo "$LOGTIME1 fancyss：2-检测到前$LINES行刚提交，先不检测！"
		return
	fi

	local OK_MARK=$(cat "$LOGFILE_F" | sed '/fancyss/d' | tail -n "$ss_failover_s2_1" | grep -Evc "200 OK|204 OK")
	if [ "$OK_MARK" -gt "$ss_failover_s2_2" ];then
		failover_action 2
	fi
}

failover_check_3(){
	local LINES=$(($ss_failover_s3_1 + 3))
	local START_MARK=$(cat "$LOGFILE_F" | sed '/fancyss/d' | tail -n "$LINES" | grep "===")
	if [ -n "$START_MARK" ];then
		#echo "$LOGTIME1 fancyss：3-检测到前$LINES行刚提交，先不检测！"
		return
	fi

	local OK_MARK=$(cat "$LOGFILE_F" | sed '/fancyss/d' | tail -n "$ss_failover_s3_1" | grep -E "200 OK|204 OK" | grep -oe "⏱ [0-9].* ms" | sed 's/⏱ //g'| sed 's/ ms//g' | awk '{sum+=$1} END {print sum/NR}' | awk '{printf "%.0f\n",$1}')
	#echo "$LOGTIME1 fancyss：前15次状态平均延迟：$OK_MARK ！"
	if [ "$OK_MARK" -gt "$ss_failover_s3_2" ];then
		failover_action 3 "$OK_MARK"
	fi
}

heath_check(){
	#LOGTIME1=$(TZ=UTC-8 date -R "+%m-%d %H:%M:%S")
	LOGTIME1=⌚$(TZ=UTC-8 date -R "+%H:%M:%S")
	
	[ "${ss_failover_enable}" != "1" ] && return
	[ "${COUNT}" -eq "2" ] && echo "${LOGTIME1} fancyss：跳过刚提交后的2个状态，从此处开始的状态用于故障检测"
	[ "${COUNT}" -le "2" ] && return

	[ "${ss_failover_c1}" == "1" ] && failover_check_1
	[ "${ss_failover_c2}" == "1" ] && failover_check_2
	[ "${ss_failover_c3}" == "1" ] && failover_check_3
}

main(){
	local healthy_samples=0 switch_requested=0
	while : ; do
		# sleep 2s first in case of to early detection
		usleep 2000000
	
		# refresh dbus data in every loop
		eval $(dbus export ss_failover)
		[ "${ss_failover_enable}" != "1" ] && exit
		LOG_MAX=${ss_failover_s5}
		[ -z "${LOG_MAX}" ] && LOG_MAX=2000
		
		# clean log and stream files in case they grow too big in tmpfs
		clean_status_log "$LOGFILE_F"
		clean_status_log "$LOGFILE_C"
		clean_status_log "$LOGSTREAM_F"
		clean_status_log "$LOGSTREAM_C"
		
		# exit loop when fancyss not enabled
		[ "$(dbus get ss_basic_enable)" != "1" ] && exit
		
		# A start or switch owns the runtime. Only fresh samples can trigger a new action.
		if ps | grep -E '[s]sconfig.sh|[NS]99shadowsocks.sh' | grep -v grep >/dev/null; then
			continue
		fi
		if ! ps | grep -E "/koolshare/bin/status-tool daemon" | grep -v grep >/dev/null 2>&1; then
			sh /koolshare/scripts/ss_status_daemon.sh restart >/dev/null 2>&1
		fi
		if refresh_status_cache_files >/dev/null 2>&1; then
			switch_requested=0
			heath_check >> "${LOGFILE_F}"
			if [ -s "$FSS_FAILOVER_RETRY" ] && [ "$FOREIGN_SAMPLE_OK" = 1 ] && [ "$switch_requested" = 0 ]; then
				healthy_samples=$((healthy_samples+1))
				if [ "$healthy_samples" -ge 3 ]; then
					failover_clear_recovered
				fi
			else
				healthy_samples=0
			fi
		fi

		# counter
		COUNT=$((COUNT + 1))
		
		# random sleep $(_get_interval) time
		local INTER=$(shuf -i $(_get_interval) -n 1)
		INTER=$((${INTER} * 1000))
		#echo $LOGTIME1 $INTER >> /tmp/inter.txt
		usleep ${INTER}
	done
}

main
