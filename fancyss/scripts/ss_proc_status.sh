#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

. /koolshare/scripts/ss_admin_policy.sh
case "$#:$1" in 1:ws|0:) ;; *)
	fss_admin_uint "$1" && [ "$#" = 1 ] || { fss_admin_uint "$1" && fss_admin_reject_rpc "$1"; exit 1; } ;;
esac

FSS_NODE_READONLY=1
FSS_BASE_SKIP_ACL_INIT=1
FSS_BASE_SKIP_SHUNT_SOURCE=1
source /koolshare/scripts/ss_base.sh
unset FSS_BASE_SKIP_ACL_INIT FSS_BASE_SKIP_SHUNT_SOURCE

GET_MODE_NAME() {
	case "${ss_basic_mode}" in
	1)
		echo "gfwlist模式"
		;;
	2)
		echo "大陆白名单模式"
		;;
	3)
		echo "游戏模式"
		;;
	5)
		echo "全局模式"
		;;
	6)
		echo "回国模式"
		;;
	7)
		echo "xray分流模式"
		;;
	esac
}

GET_MODEL(){
	local ODMPID=$(nvram get odmpid)
	local PRODUCTID=$(nvram get productid)
	if [ -n "${ODMPID}" ];then
		echo "${ODMPID}"
	else
		echo "${PRODUCTID}"
	fi
}

GET_FW_TYPE() {
	local KS_TAG=$(nvram get extendno|grep -E "_kool")
	if [ -d "/koolshare" ];then
		if [ -n "${KS_TAG}" ];then
			echo "koolshare 官改固件"
		else
			echo "koolshare 梅林改版固件"
		fi
	else
		if [ "$(uname -o | grep Merlin)" ];then
			echo "梅林原版固件"
		else
			echo "华硕官方固件"
		fi
	fi
}

GET_FW_VER(){
	local BUILD=$(nvram get buildno)
	local FWVER=$(nvram get extendno)
	echo ${BUILD}_${FWVER}
}

GET_PROXY_TOOL(){
	case "$(GET_CURRENT_NODE_TYPE_ID)" in
	0)
		echo "xray-core"
		;;
	1)
		echo "shadowsocksR"
		;;
	3|4|5|8|10)
		echo "xray-core"
		;;
	6)
		echo "naive"
		;;
	7)
		echo "tuic"
		;;
	9)
		echo "anytls-zig"
		;;
	esac
}

GET_TYPE_NAME(){
	case "$1" in
	0)
		echo "SS"
		;;
	1)
		echo "SSR"
		;;
	3)
		echo "v2ray"
		;;
	4)
		echo "xray"
		;;
	5)
		echo "trojan"
		;;
	6)
		echo "NaïveProxy"
		;;
	7)
		echo "tuic"
		;;
	8)
		echo "hysteria2"
		;;
	9)
		echo "AnyTLS"
		;;
	10)
		echo "Chain"
		;;
	*)
		echo "未知"
		;;
	esac
}

GET_TYPE_DIST_NAME(){
	case "$1" in
	0)
		echo "ss"
		;;
	1)
		echo "ssr"
		;;
	3)
		echo "vmess"
		;;
	4)
		echo "vless"
		;;
	5)
		echo "trojan"
		;;
	6)
		echo "naive"
		;;
	7)
		echo "tuic"
		;;
	8)
		echo "hysteria2"
		;;
	9)
		echo "anytls"
		;;
	*)
		echo "未知"
		;;
	esac
}

GET_CURRENT_NODE_TYPE_ID(){
	local current_id="$(fss_get_current_node_id)"
	local current_type=""
	if [ -n "${current_id}" ];then
		current_type="$(fss_get_node_field_plain "${current_id}" "type")"
	fi
	[ -n "${current_type}" ] || current_type="${ss_basic_type}"
	echo "${current_type}"
}

GET_NODES_TYPE(){
	if [ -x "/koolshare/bin/node-tool" ];then
		local node_tool_dist=""
		node_tool_dist="$(/koolshare/bin/node-tool stat --format summary 2>/dev/null | sed -n '1p')"
		if [ -n "${node_tool_dist}" ];then
			echo "${node_tool_dist}"
			return 0
		fi
	fi

	local status=""
	local line=""
	local type=""
	local nums=""
	local result=""
	local node_id=""

	status=$(
		while IFS= read -r node_id
		do
			[ -n "${node_id}" ] || continue
			type="$(fss_get_node_field_plain "${node_id}" "type")"
			[ -n "${type}" ] && echo "${type}"
		done <<EOF
$(fss_list_node_ids)
EOF
	)
	status=$(printf '%s\n' "${status}" \
		| sed '/^$/d' \
		| sort -n \
		| uniq -c \
		| sed 's/^[[:space:]]\+//g' \
		| sed 's/[[:space:]]\+/|/g')

	for line in ${status}
	do
		type="$(echo "${line}" | awk -F"|" '{print $2}')"
		nums="$(echo "${line}" | awk -F"|" '{print $1}')"
		result="${result}$(GET_TYPE_DIST_NAME "${type}")：${nums}个；"
	done

	result="${result%；}"
	[ -n "${result}" ] && echo "${result}" || echo "无"
}

GET_INTERVAL() {
	case "$1" in
	1)
		echo "2s -3s"
		;;
	2)
		echo "4s -7s"
		;;
	3)
		echo "8s -15s"
		;;
	4)
		echo "16s - 31s"
		;;
	5)
		echo "32s - 63s"
		;;
	esac
}

GET_STATUS_MONITOR(){
	if [ "${ss_basic_status_bg}" = "1" ]; then
		echo "后台持续检测，检测间隔: $(GET_INTERVAL ${ss_basic_interval})"
	else
		echo "前台按需检测，检测间隔: $(GET_INTERVAL ${ss_basic_interval})"
	fi
}

GET_RULE_UPDATE(){
	case "${ss_basic_rule_update}" in
	1|2|3|4|5)
		local desc=""
		if [ -r /koolshare/scripts/ss_cron.sh ]; then
			. /koolshare/scripts/ss_cron.sh
			desc=$(rule_update_schedule_desc 2>/dev/null)
		fi
		[ -n "$desc" ] || desc="每天 ${ss_basic_rule_update_time:-4}:00"
		echo "规则定时更新开启，${desc} 更新规则"
		;;
	*)
		echo "规则定时更新关闭"
		;;
	esac
}

GET_SUBS_UPDATE(){
	if [ "${ss_basic_node_update}" = "1" ]; then
		if [ "${ss_basic_node_update_day}" = "7" ]; then
			echo "订阅定时更新开启，每天${ss_basic_node_update_hr}:00自动更新订阅。" 
		else
			echo "订阅定时更新开启，星期${ss_basic_node_update_day}的${ss_basic_node_update_hr}点自动更新订阅。"
		fi
	else
		echo "订阅定时更新关闭！"
	fi
}

GET_SUBS_COUNT(){
	local profile_id="" raw_val="" profile_json=""
	local total=0 enabled_count=0 disabled_count=0 legacy_count=0
	local ids="${ss_subprof_ids}"
	local old_ifs="${IFS}"

	if [ -n "${ids}" ]; then
		IFS=','
		for profile_id in ${ids}; do
			IFS="${old_ifs}"
			[ -n "${profile_id}" ] || continue
			case "${profile_id}" in *[!A-Za-z0-9_]*) continue ;; esac
			eval "raw_val=\${ss_subprof_${profile_id}:-}"
			[ -n "${raw_val}" ] || raw_val="$(dbus get "ss_subprof_${profile_id}" 2>/dev/null)"
			[ -n "${raw_val}" ] || continue
			case "${raw_val}" in
			\{*) profile_json="${raw_val}" ;;
			*) profile_json="$(printf '%s' "${raw_val}" | base64 -d 2>/dev/null)" ;;
			esac
			[ -n "${profile_json}" ] || continue
			total=$((total + 1))
			case "${profile_json}" in
			*'"enabled":false'*|*'"enabled": false'*|*'"enabled":"false"'*|*'"enabled": "false"'*)
				disabled_count=$((disabled_count + 1))
				;;
			*)
				enabled_count=$((enabled_count + 1))
				;;
			esac
		done
		IFS="${old_ifs}"
	fi

	if [ "${total}" -gt 0 ]; then
		printf '%s个（启用%s个，关闭%s个）\n' "${total}" "${enabled_count}" "${disabled_count}"
		return 0
	fi

	legacy_count="$(echo "${ss_online_links}" | base64_decode | sed 's/^[[:space:]]//g' | grep -Ec "^http")"
	printf '%s个\n' "${legacy_count}"
}

GET_CURRENT_NODE_TYPE(){
	local current_type="$(GET_CURRENT_NODE_TYPE_ID)"
	case "${current_type}" in
	0)
		if [ "${ss_basic_ss_obfs}" = "http" -o "${ss_basic_ss_obfs}" = "tls" ];then
			echo "SS[obfs]节点"
		else
			echo "SS节点"
		fi
		;;
	3)
		echo "vmess节点"
		;;
	4)
		if [ "${ss_basic_xray_use_json}" = "1" -o -n "${ss_basic_xray_json}" ];then
			echo "xray(json)节点"
		elif [ -n "${ss_basic_xray_prot}" ];then
			echo "${ss_basic_xray_prot}节点"
		else
			echo "xray节点"
		fi
		;;
	9)
		echo "AnyTLS节点"
		;;
	10)
		echo "链式代理节点"
		;;
	*)
		echo "$(GET_TYPE_NAME "${current_type}")节点"
		;;
	esac
}

GET_CURRENT_NODE_NAME(){
	#local NAME=$(dbus get ss_node_${ssconf_basic_node} | base64_decode | run jq '.name')
	[ -n "${ss_basic_name}" ] && echo "${ss_basic_name}" || echo "-"
}

GET_DNS_PLAN_NAME(){
	if [ "${ss_basic_dns_plan}" = "2" ];then
		echo "smartdns"
	else
		echo "chinadns-ng"
	fi
}

GET_SWITCH_NAME(){
	if [ "$1" = "1" ];then
		echo "开启"
	else
		echo "关闭"
	fi
}

chain_exists() {
	local tool="$1"
	local table="$2"
	local chain="$3"
	"${tool}" -t "${table}" -S "${chain}" >/dev/null 2>&1
}

print_chain_dump() {
	local tool="$1"
	local table="$2"
	local chain="$3"

	if chain_exists "${tool}" "${table}" "${chain}";then
		echo "------------------------------------------------------ ${table}表 ${chain} 链 ------------------------------------------------------"
		"${tool}" -nvL "${chain}" -t "${table}"
		echo
	fi
}

list_shadow_chains() {
	local tool="$1"
	local table="$2"
	local prefix="$3"
	"${tool}" -t "${table}" -S 2>/dev/null | awk -v p="${prefix}" '$1 == "-N" && $2 ~ ("^" p "($|_)") {print $2}'
}

print_table_dump() {
	local tool="$1"
	local table="$2"
	local prefix="$3"
	local builtins="$4"
	local chain=""

	for chain in ${builtins}
	do
		print_chain_dump "${tool}" "${table}" "${chain}"
	done

	for chain in $(list_shadow_chains "${tool}" "${table}" "${prefix}")
	do
		case " ${builtins} " in
		*" ${chain} "*)
			continue
			;;
		esac
		print_chain_dump "${tool}" "${table}" "${chain}"
	done
}

has_filter_table4() {
	chain_exists iptables filter SHADOWSOCKS
}

has_filter_table6() {
	chain_exists ip6tables filter SHADOWSOCKS6
}

__format_kb() {
	# $1: integer KB
	# output: 123KB | 12.3MB
	awk -v val_kb="${1:-0}" 'BEGIN{
		if (val_kb < 1024) {
			printf "%.0fKB", val_kb
		} else {
			printf "%.1fMB", val_kb/1024
		}
	}'
}

__get_vm_rss_kb() {
	# $1: pid, output integer KB (0 if missing)
	[ -n "$1" ] || { echo 0; return 1; }
	[ -r "/proc/$1/status" ] || { echo 0; return 1; }
	awk '$1=="VmRSS:"{print $2; exit}' "/proc/$1/status" 2>/dev/null | awk 'NF{print;exit} END{if(NR==0)print 0}'
}

GET_VM_RSS_MULTI() {
	# Usage: GET_VM_RSS_MULTI <pid1> [pid2 ...]
	# Output:
	# - single pid: "12.3MB"
	# - multi pids : "1.0MB 0.8MB (1.8MB)"
	local rss_list=""
	local total_kb=0
	local count=0
	local pid kb

	for pid in "$@"; do
		[ -n "${pid}" ] || continue
		kb="$(__get_vm_rss_kb "${pid}")"
		[ -n "${kb}" ] || kb=0
		rss_list="${rss_list}$(__format_kb "${kb}") "
		total_kb=$((total_kb + kb))
		count=$((count + 1))
	done

	# Trim trailing space
	rss_list="${rss_list% }"

	[ "${count}" -eq 0 ] && return 0
	if [ "${count}" -eq 1 ]; then
		echo "${rss_list}"
	else
		echo "${rss_list} ($(__format_kb "${total_kb}"))"
	fi
}

__format_duration() {
	local total="${1:-0}"
	local days hours mins secs
	[ -n "${total}" ] || total=0
	days=$((total / 86400))
	hours=$(((total % 86400) / 3600))
	mins=$(((total % 3600) / 60))
	secs=$((total % 60))
	if [ "${days}" -gt 0 ]; then
		printf '%sd%02dh%02dm' "${days}" "${hours}" "${mins}"
	elif [ "${hours}" -gt 0 ]; then
		printf '%dh%02dm%02ds' "${hours}" "${mins}" "${secs}"
	elif [ "${mins}" -gt 0 ]; then
		printf '%dm%02ds' "${mins}" "${secs}"
	else
		printf '%ds' "${secs}"
	fi
}

__get_system_hz() {
	local hz=""
	hz="$(getconf CLK_TCK 2>/dev/null)"
	case "${hz}" in
	''|*[!0-9]*)
		hz=100
		;;
	esac
	echo "${hz}"
}

GET_PROC_UPTIME() {
	local pid="$1"
	local uptime start_ticks hz now_seconds start_seconds run_seconds
	[ -n "${pid}" ] || return 1
	[ -r "/proc/${pid}/stat" ] || return 1
	uptime="$(awk '{print int($1)}' /proc/uptime 2>/dev/null)"
	start_ticks="$(awk '{print $22}' "/proc/${pid}/stat" 2>/dev/null)"
	hz="$(__get_system_hz)"
	case "${uptime}:${start_ticks}:${hz}" in
	*[^0-9:]*|:*|*:)
		return 1
		;;
	esac
	now_seconds="${uptime}"
	start_seconds=$((start_ticks / hz))
	run_seconds=$((now_seconds - start_seconds))
	[ "${run_seconds}" -lt 0 ] && run_seconds=0
	__format_duration "${run_seconds}"
}

GET_PROC_UPTIME_MULTI() {
	local pid uptime first=""
	for pid in "$@"; do
		[ -n "${pid}" ] || continue
		uptime="$(GET_PROC_UPTIME "${pid}")"
		[ -n "${uptime}" ] || uptime="-"
		if [ -z "${first}" ]; then
			first="${uptime}"
		else
			first="${first} ${uptime}"
		fi
	done
	[ -n "${first}" ] && echo "${first}" || echo "-"
}

GET_STATUS_TOOL_MODE() {
	if [ "${ss_basic_status_bg}" = "1" ]; then
		echo "daemon"
	else
		echo "serve"
	fi
	return 0
}

GET_STATUS_TOOL_PID() {
	local mode="$1"
	local pidfile=""
	local pid=""
	case "${mode}" in
	daemon)
		pidfile="/var/run/status-tool.pid"
		;;
	serve)
		pidfile="/var/run/status-tool-serve.pid"
		;;
	*)
		return 1
		;;
	esac

	if [ -f "${pidfile}" ]; then
		pid="$(cat "${pidfile}" 2>/dev/null)"
		if [ -n "${pid}" ] && [ -r "/proc/${pid}/cmdline" ]; then
			tr '\0' ' ' < "/proc/${pid}/cmdline" | grep -Eq '(^| )/koolshare/bin/status-tool[[:space:]]+'"${mode}"'([[:space:]]|$)' && {
				echo "${pid}"
				return 0
			}
		fi
	fi

	ps w | grep -E '(^| )/koolshare/bin/status-tool '"${mode}"'( |$)' | grep -v grep | awk '{print $1}'
}

GET_WEBSOCKETD_PID() {
	local pidfile="/var/run/fancyss-websocketd.pid"
	local pid=""
	if [ -f "${pidfile}" ]; then
		pid="$(cat "${pidfile}" 2>/dev/null)"
		if [ -n "${pid}" ] && [ -r "/proc/${pid}/cmdline" ]; then
			tr '\0' ' ' < "/proc/${pid}/cmdline" | grep -Fq "/koolshare/ss/websocket" && {
				echo "${pid}"
				return 0
			}
		fi
	fi

	ps w | grep -F "/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket" | grep -v grep | awk '{print $1}'
}

GET_PROG_STAT(){
	local current_type="$(GET_CURRENT_NODE_TYPE_ID)"
	local status_tool_mode=""
	local STATUS_TOOL_PID=""
	local WEBSOCKETD_PID=""
	local _PT_STATS=""
	if [ -x /koolshare/bin/proc-tool ]; then
		_PT_STATS="$(/koolshare/bin/proc-tool stats xray,anytls-zig,tuic-client,rss-local,obfs-local,ipt2socks,naive,chinadns-ng,smartdns,dnsmasq 2>/dev/null || true)"
	fi

	print_proc_row() {
		local label="$1" bin="$2" role="$3" optional="${4:-0}"
		local pids="" rss_kb="" up_sec="" rss_txt="" up_txt="" line=""
		local tab="$(printf '\t')"
		if [ -n "${_PT_STATS}" ]; then
			line="$(printf '%s\n' "${_PT_STATS}" | awk -F '\t' -v b="${bin}" '$1==b {print; exit}')"
			if [ -n "${line}" ]; then
				IFS="${tab}" read -r _ pids rss_kb up_sec <<-EOF
				${line}
				EOF
				rss_txt="$(__format_kb "${rss_kb:-0}")"
				up_txt="$(__format_duration "${up_sec:-0}")"
			fi
		else
			pids="$(pidof "${bin}" 2>/dev/null)"
			if [ -n "${pids}" ]; then
				rss_txt="$(GET_VM_RSS_MULTI ${pids})"
				up_txt="$(GET_PROC_UPTIME_MULTI ${pids})"
			fi
		fi
		if [ -n "${pids}" ]; then
			printf '%s\t运行中🟢\t\t%s\t\t%s\t\t%s\t\t%s\n' "${label}" "${role}" "${pids}" "${rss_txt}" "${up_txt}"
		elif [ "${optional}" != "1" ]; then
			printf '%s\t未运行🔴\t\t%s\n' "${label}" "${role}"
		fi
	}

	echo
	echo "1️⃣ 检测当前相关进程工作状态："
	echo "--------------------------------------------------------------------------------------------------------"
	echo "程序		状态		作用		PID		内存		运行时长"

	# proxy core program
	if [ "${ss_basic_mode}" = "7" ]; then
		print_proc_row "Xray	" "xray" "透明代理"
		print_proc_row "anytls-zig" "anytls-zig" "分流旁路" 1
		print_proc_row "tuic-client" "tuic-client" "分流旁路" 1
		print_proc_row "rss-local" "rss-local" "分流旁路" 1
		print_proc_row "obfs-local" "obfs-local" "混淆插件" 1
	elif [ "${current_type}" = "1" ]; then
		print_proc_row "rss-local" "rss-local" "socks5"
		print_proc_row "ipt2socks" "ipt2socks" "透明代理"
	elif [ "${current_type}" = "0" -o "${current_type}" = "3" -o "${current_type}" = "4" -o "${current_type}" = "5" -o "${current_type}" = "8" -o "${current_type}" = "10" ]; then
		print_proc_row "Xray	" "xray" "透明代理"
		local OBFS_SWITCH="${ss_basic_ss_obfs}"
		if [ -n "${OBFS_SWITCH}" -a "${OBFS_SWITCH}" != "0" -a "${OBFS_SWITCH}" != "http" ]; then
			print_proc_row "obfs-local" "obfs-local" "混淆插件"
		fi
	elif [ "${current_type}" = "9" ]; then
		print_proc_row "anytls-zig" "anytls-zig" "socks5"
		print_proc_row "ipt2socks" "ipt2socks" "透明代理"
	elif [ "${current_type}" = "6" ]; then
		print_proc_row "naive	" "naive" "socks5"
		print_proc_row "ipt2socks" "ipt2socks" "透明代理"
	elif [ "${current_type}" = "7" ]; then
		print_proc_row "tuic-client" "tuic-client" "socks5"
		print_proc_row "ipt2socks" "ipt2socks" "透明代理"
	fi

	# DNS program (empty/unset ss_basic_dns_plan defaults to chinadns-ng, matching ss_shunt_engine.sh)
	if [ "${ss_basic_dns_plan}" = "2" ];then
		print_proc_row "smartdns" "smartdns" "DNS分流"
	else
		print_proc_row "chinadns-ng" "chinadns-ng" "DNS分流"
	fi
	if [ "${ss_basic_dns_serverx}" != "1" ];then
		print_proc_row "dnsmasq	" "dnsmasq" "DNS解析"
	fi

	status_tool_mode="$(GET_STATUS_TOOL_MODE)"
	if [ -n "${status_tool_mode}" ]; then
		STATUS_TOOL_PID="$(GET_STATUS_TOOL_PID "${status_tool_mode}")"
		if [ -n "${STATUS_TOOL_PID}" ]; then
			echo "status-tool	运行中🟢		状态探测(${status_tool_mode})	${STATUS_TOOL_PID}		$(GET_VM_RSS_MULTI ${STATUS_TOOL_PID})		$(GET_PROC_UPTIME_MULTI ${STATUS_TOOL_PID})"
		else
			echo "status-tool	未运行🔴		状态探测(${status_tool_mode})"
		fi
	fi

	WEBSOCKETD_PID="$(GET_WEBSOCKETD_PID)"
	if [ -n "${WEBSOCKETD_PID}" ]; then
		echo "websocketd	运行中🟢		WebSocket通道	${WEBSOCKETD_PID}		$(GET_VM_RSS_MULTI ${WEBSOCKETD_PID})		$(GET_PROC_UPTIME_MULTI ${WEBSOCKETD_PID})"
	else
		echo "websocketd	未运行🔴		WebSocket通道"
	fi
	echo --------------------------------------------------------------------------------------------------------
}

get_zig_tool_version() {
	local bin="$1"
	[ -x "${bin}" ] || return 1
	case "${bin##*/}" in
	node-tool|sub-tool|xapi-tool)
		"${bin}" version 2>&1 | sed '/^[[:space:]]*$/d; 1q' | tr -d '\r'
		;;
		anytls-zig|geotool|status-tool|statusctl|webtest-tool|webtestctl|websocketd|timeout-zig|proc-tool)
			"${bin}" --version 2>&1 | sed '/^[[:space:]]*$/d; 1q' | tr -d '\r'
			;;
	*)
		return 1
		;;
	esac
}

print_bin_version_line() {
	local name="$1"
	local version="$2"
	local note="$3"
	[ -n "${version}" ] || version="-"
	printf '%-16s %-16s %s\n' "${name}" "${version}" "${note}"
}

ECHO_VERSION(){
	echo
	echo "2️⃣插件主要二进制程序版本："
	echo "--------------------------------------------------------------------------------------------------------"
	printf '%-16s %-16s %s\n' "程序" "版本" "备注"
	if [ -x "/koolshare/bin/xray" ];then
		printf '%-16s %-16s %s\n' "xray" "$(run xray -version|head -n1|awk '{print $2}')" "https://github.com/XTLS/Xray-core"
	fi
	if [ -x "/koolshare/bin/v2ray" ];then
		local v2_info_all=$(run v2ray version|head -n1)
		printf '%-16s %-16s %s\n' "v2ray" "$(echo ${v2_info_all}|awk '{print $2}')" "https://github.com/v2fly/v2ray-core"
	fi
	if [ -x "/koolshare/bin/naive" ];then
		printf '%-16s %-16s %s\n' "naive" "$(run naive --version|awk '{print $NF}')" "https://github.com/klzgrad/naiveproxy"
	fi
		if [ -x "/koolshare/bin/tuic-client" ];then
			printf '%-16s %-16s %s\n' "tuic-client" "$(run tuic-client -V|awk '{print $NF}')" "https://github.com/Itsusinn/tuic"
		fi
		if [ -x "/koolshare/bin/anytls-zig" ];then
			print_bin_version_line "anytls-zig" "$(get_zig_tool_version /koolshare/bin/anytls-zig)" "fancyss Zig / AnyTLS 客户端"
		fi
		if [ -x "/koolshare/bin/ipt2socks" ];then
			printf '%-16s %-16s %s\n' "ipt2socks" "$(run /koolshare/bin/ipt2socks -V|awk '{print $2}')" "https://github.com/zfl9/ipt2socks"
		fi
	if [ -x "/koolshare/bin/sslocal" ];then
		local SSRUST_VER=$(run /koolshare/bin/sslocal --version|awk '{print $NF}' 2>/dev/null)
		if [ -n "${SSRUST_VER}" ];then
			printf '%-16s %-16s %s\n' "sslocal" "${SSRUST_VER}" "https://github.com/shadowsocks/shadowsocks-rust"
		fi
	fi
	printf '%-16s %-16s %s\n' "obfs-local" "$(run obfs-local -h|sed '/^$/d'|head -n1|awk '{print $NF}')" "https://github.com/shadowsocks/simple-obfs"
	printf '%-16s %-16s %s\n' "ssr-local" "$(run rss-local -h|sed '/^$/d'|head -n1|awk '{print $2}')" "https://github.com/shadowsocksrr/shadowsocksr-libev"
	if [ -x "/koolshare/bin/chinadns-ng" ];then
		printf '%-16s %-16s %s\n' "chinadns-ng" "$(run chinadns-ng -V | awk '{print $2}')" "https://github.com/zfl9/chinadns-ng"
	fi
	if [ -x "/koolshare/bin/smartdns" ];then
		printf '%-16s %-16s %s\n' "smartdns" "$(run smartdns -v|awk '{print $2}')" "https://github.com/pymumu/smartdns"
	fi
	print_bin_version_line "node-tool" "$(get_zig_tool_version /koolshare/bin/node-tool)" "fancyss Zig / 节点运行产物构建"
	print_bin_version_line "sub-tool" "$(get_zig_tool_version /koolshare/bin/sub-tool)" "fancyss Zig / 订阅解析器"
	print_bin_version_line "xapi-tool" "$(get_zig_tool_version /koolshare/bin/xapi-tool)" "fancyss Zig / Xray API 客户端"
	print_bin_version_line "status-tool" "$(get_zig_tool_version /koolshare/bin/status-tool)" "fancyss Zig / 运行状态探测"
	print_bin_version_line "statusctl" "$(get_zig_tool_version /koolshare/bin/statusctl)" "fancyss Zig / status-tool 控制端"
	print_bin_version_line "webtest-tool" "$(get_zig_tool_version /koolshare/bin/webtest-tool)" "fancyss Zig / 批量测速引擎"
	print_bin_version_line "webtestctl" "$(get_zig_tool_version /koolshare/bin/webtestctl)" "fancyss Zig / webtest-tool 控制端"
	print_bin_version_line "geotool" "$(get_zig_tool_version /koolshare/bin/geotool)" "fancyss Zig / geosite geoip 规则导出"
	print_bin_version_line "websocketd" "$(get_zig_tool_version /koolshare/bin/websocketd)" "fancyss Zig / WebSocket 命令通道"
	if [ -x "/koolshare/bin/timeout-zig" ];then
		print_bin_version_line "timeout-zig" "$(get_zig_tool_version /koolshare/bin/timeout-zig)" "fancyss Zig / 轻量级进程超时控制"
	fi
	if [ -x "/koolshare/bin/proc-tool" ];then
		print_bin_version_line "proc-tool" "$(get_zig_tool_version /koolshare/bin/proc-tool)" "fancyss Zig / 进程端口与状态检测工具"
	fi
	echo --------------------------------------------------------------------------------------------------------
}

ECHO_IPTABLES(){
	echo
	echo "3️⃣检测iptables工作状态："
	print_table_dump iptables nat SHADOWSOCKS "PREROUTING OUTPUT"
	if [ "${mangle}" = "1" ];then
		print_table_dump iptables mangle SHADOWSOCKS "PREROUTING OUTPUT"
	fi
	if has_filter_table4;then
		print_table_dump iptables filter SHADOWSOCKS "FORWARD"
	fi
	echo "---------------------------------------------------------------------------------------------------------------------------------"
	echo
}

ECHO_IP6TABLES(){
	echo
	echo "4️⃣检测ip6tables工作状态："
	print_table_dump ip6tables nat SHADOWSOCKS6 "PREROUTING OUTPUT"
	if [ "${mangle}" = "1" ];then
		print_table_dump ip6tables mangle SHADOWSOCKS6 "PREROUTING OUTPUT"
	fi
	if has_filter_table6;then
		print_table_dump ip6tables filter SHADOWSOCKS6 "FORWARD"
	fi
	echo "---------------------------------------------------------------------------------------------------------------------------------"
	echo
}

check_status() {
	local LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')
	local pkg_name=$(get_pkg_name)
	local pkg_arch=$(get_pkg_arch)
	local pkg_type=$(get_pkg_type)
	local pkg_exta=$(get_pkg_exta)
	local pkg_vers=$(dbus get ss_basic_version_local)
	local CURR_NAME=${pkg_name}_${pkg_arch}_${pkg_type}${pkg_exta}
	local CURR_VERS=$(cat /koolshare/ss/version)
	local CURR_BAKD=$(echo ${ss_wan_black_domain} | base64_decode | sed '/^#/d' | sed 's/$/\n/' | sed '/^$/d' | wc -l)
	local CURR_BAKI=$(echo ${ss_wan_black_ip} | base64_decode | sed '/^#/d' | sed 's/$/\n/' | sed '/^$/d' | wc -l)
	local CURR_WHTD=$(echo ${ss_wan_white_domain} | base64_decode |sed '/^#/d'|sed 's/$/\n/' | sed '/^$/d' | wc -l)
	local CURR_WHTI=$(echo ${ss_wan_white_ip} | base64_decode | sed '/^#/d' | sed 's/$/\n/' | sed '/^$/d' | wc -l)
	local CURR_SUBS="$(GET_SUBS_COUNT)"
	local CURR_NODE=$(fss_list_node_ids | awk 'NF{c++} END{print c+0}')
	local CURR_NODE_ID=$(fss_get_current_node_id)
	local CURR_NODE_TYPE_DIST="$(GET_NODES_TYPE)"
	local RULE_DATE=$(run jq -r '.date // ""' /koolshare/ss/rules_ng2/meta/rule_counts.json 2>/dev/null)
	local GFWVERSIN="${RULE_DATE}"
	local CHNVERSIN="${RULE_DATE}"
	local CDNVERSIN="${RULE_DATE}"

	echo "🟠 路由型号：$(GET_MODEL)"
	echo "🟠 固件类型：$(GET_FW_TYPE)"
	echo "🟠 固件版本：$(GET_FW_VER)"
	echo "🟠 路由时间：$(TZ=UTC-8 date -R "+%Y-%m-%d %H:%M:%S")"
	echo "🟠 插件版本：${CURR_NAME} ${CURR_VERS}"
	echo "🟠 代理模式：$(GET_MODE_NAME)"
	echo "🟠 当前节点ID：${CURR_NODE_ID}"
	echo "🟠 当前节点：$(GET_CURRENT_NODE_NAME)"
	echo "🟠 节点类型：$(GET_CURRENT_NODE_TYPE)"
	echo "🟠 程序核心：$(GET_PROXY_TOOL)"
	echo "🟠 DNS方案：$(GET_DNS_PLAN_NAME)"
	echo "🟠 DNS劫持：$(GET_SWITCH_NAME "${ss_basic_dns_hijack:-1}")"
	echo "🟠 UDP透明代理：$(GET_SWITCH_NAME "${mangle}")"
	if [ "${ss_basic_proxy_ipv6}" = "1" ] && [ -f /tmp/.fss_ipv6_proxy_deferred ]; then
		echo "🟠 IPv6代理：已开启（等待路由器IPv6就绪，当前以纯IPv4模式运行）"
	else
		echo "🟠 IPv6代理：$(GET_SWITCH_NAME "${ss_basic_proxy_ipv6}")"
	fi
	echo "🟠 黑名单数：域名 ${CURR_BAKD}条，IP/CIDR ${CURR_BAKI}条"
	echo "🟠 白名单数：域名 ${CURR_WHTD}条，IP/CIDR ${CURR_WHTI}条"
	echo "🟠 订阅数量：${CURR_SUBS}"
	echo "🟠 节点数量：${CURR_NODE}个"
	echo "🟠 节点分布：${CURR_NODE_TYPE_DIST}"
	echo "🟠 规则版本：gfwlist ${GFWVERSIN} | chnlist ${CDNVERSIN} | chnroute ${CHNVERSIN}"
	echo "🟠 规则更新：$(GET_RULE_UPDATE)"
	echo "🟠 订阅更新：$(GET_SUBS_UPDATE)"
	echo "🟠 状态检测：$(GET_STATUS_MONITOR)"
	
	GET_PROG_STAT

	ECHO_VERSION

	ECHO_IPTABLES

	if [ "${ss_basic_proxy_ipv6}" = "1" ] && [ ! -f /tmp/.fss_ipv6_proxy_deferred ];then
		ECHO_IP6TABLES
	fi

}

if [ "$1" = "ws" ];then
	if [ "${ss_basic_enable}" == "1" ]; then
		check_status
	else
		echo "插件尚未启用！"
	fi
	echo XU6J03M6
	exit 0
fi

if [ "$#" == "1" ];then
	http_response $1
fi

PROC_STATUS_FILE="/tmp/upload/ss_proc_status.txt"
PROC_STATUS_TMP="${PROC_STATUS_FILE}.tmp.$$"

rm -f "${PROC_STATUS_TMP}" "${PROC_STATUS_FILE}"
true > "${PROC_STATUS_TMP}"
exec >> "${PROC_STATUS_TMP}" 2>&1

if [ "${ss_basic_enable}" == "1" ]; then
	check_status
else
	echo "插件尚未启用！"
fi

mv -f "${PROC_STATUS_TMP}" "${PROC_STATUS_FILE}"
