#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

SERVICE_ACTION=$1

# Preparation precedes rule recovery, loading node data and stopping live services.
. /koolshare/scripts/ss_jq.sh
case "$1" in
restart|apply|start|start_nat|failover)
	if [ "${FSS_JQ_PREPARED:-0}" != "1" ] && { [ "$SERVICE_ACTION" = restart ] || [ "$(dbus get ss_basic_enable)" = 1 ]; } && ! PATH=/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin fss_prepare_jq; then
		printf '%s\n' "$FSS_JQ_HINT" >&2
		# Boot, cron and WAN hooks can run without a web log collector.
		if [ -z "${FSS_APPLY_RESULT:-}" ]; then
			printf '%s\nXU6J03M6\n' "$FSS_JQ_HINT" >/tmp/upload/ss_log.txt
		fi
		exit 1
	fi ;;
esac

# Recover an interrupted rules-directory switch before any startup consumer.
case "$1" in
start|restart|apply|start_nat|failover)
	# Let the updater resolve rules_ng2, including symlinks with a missing target.
	if [ "${FSS_RULE_APPLY:-0}" != 1 ]; then
		sh /koolshare/scripts/ss_rule_update.sh recover || exit 1
	fi ;;
esac
unset FSS_RULE_APPLY
if [ "$1" = apply ]; then . /koolshare/scripts/base.sh; fi
. /koolshare/scripts/ss_log.sh
. /koolshare/scripts/ss_partial_apply.sh
. /koolshare/scripts/ss_cron.sh
WAN_STATE=/var/run/fancyss-wan.context
if [ "$1" = apply ]; then
	# Wait before loading DBus into the shell environment.
	exec 1000>/var/lock/koolss.lock
	flock -x 1000 || exit 1
	. /koolshare/scripts/ss_listeners.sh
	. /koolshare/scripts/ss_wan.sh
	[ "$(dbus get ss_basic_enable)" = 1 ] || { apply_progress off; echo_date "插件已停用。"; exit 0; }
	scope=full
	[ -n "$(dbus get ss_failover_pending)" ] || plan_saved_settings
	case "$scope" in *acl*)
		# Learning or cleaning an ACL changes its signature. Finish this under
		# the apply lock before taking the snapshot used to build the rules.
		( FSS_BASE_EAGER_NODE_ENV=0; FSS_BASE_SKIP_SHUNT_SOURCE=1; FSS_BASE_SKIP_ACL_INIT=1
		  . /koolshare/scripts/ss_base.sh; prepare_acl_rules ) || exit 1
		plan_saved_settings ;;
	esac
	case "$scope" in
	unchanged) apply_progress unchanged; echo_date "配置与运行状态一致。"; exit 0 ;;
	cron)
		apply_planned_scopes
		exit $? ;;
	esac
	export FSS_BASE_EAGER_NODE_ENV=1
elif [ "$1" = reload_dns ]; then
	export FSS_BASE_EAGER_NODE_ENV=1
else
	export FSS_BASE_EAGER_NODE_ENV=0
fi
export FSS_BASE_SKIP_SHUNT_SOURCE=1
export FSS_BASE_SKIP_ACL_INIT=1
source /koolshare/scripts/ss_base.sh
unset FSS_BASE_EAGER_NODE_ENV
unset FSS_BASE_SKIP_SHUNT_SOURCE
unset FSS_BASE_SKIP_ACL_INIT
unset fss_trial_node
. /koolshare/scripts/ss_failover.sh
#-----------------------------------------------
# Variable definitions
THREAD=""
LOG_FILE=/tmp/upload/ss_log.txt
CONFIG_FILE=/koolshare/ss/ssr.json
LOCK_FILE=/var/lock/koolss.lock
WS_PIDFILE=/var/run/fancyss-websocketd.pid
DNSC_PORT=53
lan_ipaddr=""
ip_prefix_hex=""
WAN_ACTION=""
NAT_ACTION=""
WEB_ACTION=""
ARG_OBFS=""
OUTBOUNDS="[]"
LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')

#-----------------------------------------------

set_lock() {
	exec 1000>"$LOCK_FILE"
	flock -x 1000
}

unset_lock() {
	flock -u 1000
	# A waiting WAN/NAT hook must retain the same lock inode.
}

refresh_runtime_context() {
	local local_ver="" ps_snap=""
	[ -n "${THREAD}" ] || THREAD=$(grep -c '^processor' /proc/cpuinfo)
	[ -r /koolshare/ss/version ] && read -r local_ver </koolshare/ss/version
	[ -n "${local_ver}" ] && fss_dbus_set_if_diff "ss_basic_version_local" "${local_ver}"
	fss_wan_refresh
	echo_date "活动 WAN${FSS_WAN_UNIT}：接口 ${FSS_WAN_IF:-未知}，运营商 DNS：$(echo $FSS_WAN_DNS)"
	lan_ipaddr=$(nvram get lan_ipaddr)
	ip_prefix_hex=$(printf '%s\n' "${lan_ipaddr}" | awk -F "." '{printf "0x%02x%02x%02x00/0xffffff00\n", $1, $2, $3}')
	ps_snap=$(ps 2>/dev/null)
	WAN_ACTION=$(printf '%s\n' "${ps_snap}" | grep -F "/jffs/scripts/wan-start" | grep -v grep)
	NAT_ACTION=$(printf '%s\n' "${ps_snap}" | grep -F "/jffs/scripts/nat-start" | grep -v grep)
	WEB_ACTION=$(printf '%s\n' "${ps_snap}" | grep -F "ss_config.sh" | grep -v grep)
}

normalize_ss2022_password() {
	[ "${ss_basic_type}" = "0" ] || return 0
	printf '%s' "${ss_basic_method}" | grep -q '^2022-' || return 0
	printf '%s' "${ss_basic_password}" | grep -q ':' && return 0

	local decoded=""
	decoded="$(printf '%s' "${ss_basic_password}" | base64_decode 2>/dev/null)"
	[ -n "${decoded}" ] || return 0
	printf '%s' "${decoded}" | grep -q ':' || return 0

	ss_basic_password="${decoded}"
}

get_model_name(){
	local ODMPID=$(nvram get odmpid)
	local PRODUCTID=$(nvram get productid)
	if [ -n "${ODMPID}" ];then
		echo "${ODMPID}"
	else
		echo "${PRODUCTID}"
	fi
}

get_time(){
	local src=$1
	local debug=$2
	# Automatically Updates System Time According to the NIST Atomic Clock in a Linux Environment
	nistTime=$(fss_wan_curl 4 -skI --connect-timeout 2 --max-time 2 "${src}" | grep "Date")
	if [ -z "${nistTime}" ]; then
		return 1
	fi
	dateString=$(echo $nistTime | cut -d' ' -f2-7)
	dayString=$(echo $nistTime | cut -d' ' -f2-2)
	dateValue=$(echo $nistTime | cut -d' ' -f3-3)
	monthValue=$(echo $nistTime | cut -d' ' -f4-4)
	yearValue=$(echo $nistTime | cut -d' ' -f5-5)
	timeValue=$(echo $nistTime | cut -d' ' -f6-6)
	timeZoneValue=$(echo $nistTime | cut -d' ' -f7-7)
	#echo $dateString
		case $monthValue in
			"Jan")
				monthValue="01"
			;;
		"Feb")
			monthValue="02"
			;;
		"Mar")
			monthValue="03"
			;;
		"Apr")
			monthValue="04"
			;;
		"May")
			monthValue="05"
			;;
		"Jun")
			monthValue="06"
			;;
		"Jul")
			monthValue="07"
			;;
		"Aug")
			monthValue="08"
			;;
		"Sep")
			monthValue="09"
			;;
		"Oct")
			monthValue="10"
			;;
		"Nov")
			monthValue="11"
			;;
			"Dec")
				monthValue="12"
				;;
			*)
				return 1
				;;
		esac
	local UTCTIME="$yearValue.$monthValue.$dateValue-$timeValue"
	local SERVER_TIMESTAMP=$(date +%s --utc ${UTCTIME})
	if [ -n "${debug}" ];then
		local ROUTER_TIME=$(date +'%Y-%m-%d %H:%M:%S' -d @${SERVER_TIMESTAMP})
		echo_date "实际时间：${ROUTER_TIME}，来源：${src}"
	else
		echo ${SERVER_TIMESTAMP}
	fi
}

compare_time(){
	local TIMESTAMP_SOURCE=$1
	local SERVER_TIMESTAMP=$2
	local ROUTER_TIMESTAMP=$(date +%s)
	if [ -z "${SERVER_TIMESTAMP}" ];then
		return 1
	fi
	local TIME_DIFF=$((${SERVER_TIMESTAMP} - ${ROUTER_TIMESTAMP}))
	local TIME_DIFF=${TIME_DIFF#-}
	echo_date "实际时间：$(date +'%Y-%m-%d %H:%M:%S' -d @${SERVER_TIMESTAMP})，来源：${TIMESTAMP_SOURCE}"
	echo_date "路由时间：$(date +'%Y-%m-%d %H:%M:%S' -d @${ROUTER_TIMESTAMP})，来源：$(get_model_name)"
	if [ "${TIME_DIFF}" -ge "60" ];then
		echo_date "*路由器时间和实际时间相差${TIME_DIFF}秒，重新设置路由器时间为：$(date +'%Y-%m-%d %H:%M:%S' -d @${SERVER_TIMESTAMP})！"
		date -s @${SERVER_TIMESTAMP} >/dev/null 2>&1
		echo_date "路由器时间更新成功！"
	elif [ "${TIME_DIFF}" -eq "0" ];then
		echo_date "路由器时间和实际时间相同，继续！"
	else
		echo_date "路由器时间和实际时间相差${TIME_DIFF}秒，在允许误差范围60秒内！"
	fi
}

log_xray_conf_test_failure(){
	local raw_ret="$1"
	local hint_node_id="${2:-}"
	local zh_reason="" tag_id="" bad_id="" bad_name="" short_raw="" xver=""
	[ -n "${raw_ret}" ] || return 0
	tag_id=$(printf '%s' "${raw_ret}" | sed -n 's/.*failed to build outbound config with tag proxy\([0-9][0-9]*\).*/\1/p' | head -n 1)
	if [ -n "${tag_id}" ]; then
		bad_id="${tag_id}"
	elif [ -n "${hint_node_id}" ]; then
		bad_id="${hint_node_id}"
	else
		bad_id="$(fss_get_current_node_id 2>/dev/null || true)"
	fi
	[ -n "${bad_id}" ] && bad_name="$(fss_get_node_field_plain "${bad_id}" name 2>/dev/null || true)"
	[ -x "/koolshare/bin/xray" ] && xver=$(/koolshare/bin/xray version 2>/dev/null | awk 'NR==1{print $2; exit}')
	zh_reason="$(fss_explain_xray_test_error "${raw_ret}" 2>/dev/null || true)"
	if [ -n "${zh_reason}" ]; then
		echo_date "================================================================="
		echo_date "⚠️ 节点配置不被新版 Xray-core${xver:+（${xver}）}支持（非 fancyss 插件故障）！"
		[ -n "${bad_name}" ] && echo_date "问题节点：【${bad_name}】（ID: ${bad_id}）"
		echo_date "${zh_reason}"
		echo_date "================================================================="
		if [ -n "${bad_id}" ]; then
			short_raw=$(printf '%s\n' "${raw_ret}" | grep -m1 "Failed to start:" | awk '{
				s=$0; sub(/^.*Failed to start:[ \t]*/,"",s); n=split(s,p," > "); m=p[n];
				sub(/^infra\/conf:[ \t]*/,"",m); sub(/^app\/proxyman\/outbound:[ \t]*/,"",m);
				gsub(/[ \t]+/," ",m); sub(/^ /,"",m); sub(/ $/,"",m); print substr(m,1,160)
			}')
			[ -n "${short_raw}" ] && fss_cfg_err_map_record_simple "${bad_id}" "${short_raw}"
		fi
	fi
}

check_time(){
	# 因为vmess代理协议要求本地时间和服务器时间一致才能工作，所以检测下路由器时间是否设置正确
	# 时间检测优先从worldtimeapi.org获取，如果获取成功，能同时得到公网出口ipv4地址
	# 如果所有检测方式用光了还无法获取时间，说明可能是DNS无法获取到解析通造成的
	echo_date "检测路由器本地时间是否正确..."

	# debug use
	# get_time "www.weibo.com" debug
	# get_time "www.baidu.com" debug
	# get_time "www.qq.com" debug
	# get_time "www.taobao.com" debug
	# get_time "www.zhihu.com" debug
	# get_time "www.jd.com" debug
	# get_time "https://nist.time.gov/" debug
	
	local RET=$(fss_wan_curl 4 -sk --connect-timeout 2 --max-time 2 "http://worldtimeapi.org/api/timezone/Asia/Shanghai")
	if [ -n "${RET}" ];then
		local _tmeta="" _client_ip=""
		_tmeta=$(printf '%s' "${RET}" | run jq -r '[(.client_ip // "" | tostring), (.unixtime // "" | tostring)] | join("|")' 2>/dev/null || true)
		IFS='|' read -r _client_ip SERVER_TIMESTAMP <<-EOF
		${_tmeta}
		EOF
		if [ "${ss_basic_nochnipcheck}" != "1" ];then
			REMOTE_IP_OUT_SRC="worldtimeapi.org"
			REMOTE_IP_OUT="${_client_ip}"
		fi
		local TIMESTAMP_SOURCE="worldtimeapi.org"
		if [ "${SERVER_TIMESTAMP}" == "null" ];then
			SERVER_TIMESTAMP=""
		fi
		compare_time "worldtimeapi.org" ${SERVER_TIMESTAMP}
	fi

	if [ -z "${SERVER_TIMESTAMP}" ];then
		local TIMESTAMP_SOURCE="www.weibo.com"
		local SERVER_TIMESTAMP=$(get_time ${TIMESTAMP_SOURCE})
		compare_time ${TIMESTAMP_SOURCE} ${SERVER_TIMESTAMP}
	fi

	if [ -z "${SERVER_TIMESTAMP}" ];then
		local TIMESTAMP_SOURCE="www.baidu.com"
		local SERVER_TIMESTAMP=$(get_time ${TIMESTAMP_SOURCE})
		compare_time ${TIMESTAMP_SOURCE} ${SERVER_TIMESTAMP}
	fi

	if [ -z "${SERVER_TIMESTAMP}" ];then
		local TIMESTAMP_SOURCE="www.qq.com"
		local SERVER_TIMESTAMP=$(get_time ${TIMESTAMP_SOURCE})
		compare_time ${TIMESTAMP_SOURCE} ${SERVER_TIMESTAMP}
	fi

	if [ -z "${SERVER_TIMESTAMP}" ];then
		local TIMESTAMP_SOURCE="www.taobao.com"
		local SERVER_TIMESTAMP=$(get_time ${TIMESTAMP_SOURCE})
		compare_time ${TIMESTAMP_SOURCE} ${SERVER_TIMESTAMP}
	fi

	if [ -z "${SERVER_TIMESTAMP}" ];then
		local TIMESTAMP_SOURCE="www.jd.com"
		local SERVER_TIMESTAMP=$(get_time ${TIMESTAMP_SOURCE})
		compare_time ${TIMESTAMP_SOURCE} ${SERVER_TIMESTAMP}
	fi

	if [ -z "${SERVER_TIMESTAMP}" ];then
		local TIMESTAMP_SOURCE="https://nist.time.gov/"
		local SERVER_TIMESTAMP=$(get_time ${TIMESTAMP_SOURCE})
		compare_time ${TIMESTAMP_SOURCE} ${SERVER_TIMESTAMP}
	fi

	if [ -z "${SERVER_TIMESTAMP}" ];then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+            经多种方法尝试，均无法从服务器获取当前实际时间!            +"
		echo_date "+                 这可能是路由器DNS不通造成的!                      +"
		echo_date "+                请尝试更正此问题后重新启动插件!                     +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		close_in_five flag
	fi
}

check_internet4(){
	local result
	if result=$(fss_wan_probe 4); then
		echo_date "✅ IPv4 连通性检测通过：$result"
		return 0
	fi
	echo_date "活动 WAN${FSS_WAN_UNIT} 的 IPv4 ICMP 和 HTTP 探测均未通过，等待网络恢复。"
	close_in_five flag 1
	return 1
}

check_internet6(){
	local result
	if result=$(fss_wan_probe 6); then
		echo_date "✅ IPv6 连通性检测通过：$result"
		INTERNET6=1
	else
		INTERNET6=0
	fi
}

check_internet6_pre(){
	INTERNET6=0
	[ "$(nvram get ipv6_service)" != disabled ] && [ -n "$FSS_WAN6_IF" ] || return 1
	ip -6 addr show dev "$FSS_WAN6_IF" scope global 2>/dev/null |
		awk '$1=="inet6" && $0 !~ /tentative|dadfailed/ {found=1} END{exit !found}' || return 1
	INTERNET6=1
}

check_internet(){
	check_internet6_pre
	[ "$ss_basic_nonetcheck" != 1 ] || return 0
	check_internet4 || return 1
	[ "$INTERNET6" != 1 ] || check_internet6
}

FSS_IPV6_DEFER_FLAG="/tmp/.fss_ipv6_proxy_deferred"
FSS_IPV6_WATCHER_PID="/var/run/fss_ipv6_wait.pid"

ipv6_proxy_enabled() {
	[ "${ss_basic_proxy_ipv6}" == "1" ] && [ ! -f "${FSS_IPV6_DEFER_FLAG}" ]
}

stop_ipv6_defer_watcher() {
	local wpid=""
	if [ -r "${FSS_IPV6_WATCHER_PID}" ]; then
		read -r wpid < "${FSS_IPV6_WATCHER_PID}" 2>/dev/null || wpid=""
		case "${wpid}" in
		''|*[!0-9]*) ;;
		*) kill "${wpid}" >/dev/null 2>&1 || true ;;
		esac
		rm -f "${FSS_IPV6_WATCHER_PID}" >/dev/null 2>&1 || true
	fi
}

defer_ipv6_proxy_runtime() {
	ss_basic_proxy_ipv6="0"
	ss_basic_chng_ipv6_drop_proxy="1"
	: > "${FSS_IPV6_DEFER_FLAG}" 2>/dev/null || true
}

start_ipv6_defer_watcher() {
	[ -f "${FSS_IPV6_DEFER_FLAG}" ] || return 0
	[ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] || return 0
	[ "$(dbus get ss_basic_proxy_ipv6 2>/dev/null)" = "1" ] || return 0
	stop_ipv6_defer_watcher
	(
		i=0
		while [ "${i}" -lt 24 ]; do
			sleep 5
			[ -f "${FSS_IPV6_DEFER_FLAG}" ] || exit 0
			[ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] || exit 0
			[ "$(dbus get ss_basic_proxy_ipv6 2>/dev/null)" = "1" ] || exit 0
			fss_wan_refresh >/dev/null 2>&1 || true
			if check_internet6_pre >/dev/null 2>&1; then
				sleep 2
				[ -f "${FSS_IPV6_DEFER_FLAG}" ] || exit 0
				/bin/sh /koolshare/ss/ssconfig.sh start_nat >/dev/null 2>&1 || true
				exit 0
			fi
			i=$((i + 1))
		done
		rm -f "${FSS_IPV6_WATCHER_PID}" >/dev/null 2>&1 || true
	) </dev/null >/dev/null 2>&1 8>&- 9>&- 1000>&- &
	printf '%s\n' "$!" > "${FSS_IPV6_WATCHER_PID}" 2>/dev/null || true
}

ipv6_proxy_supported() {
	case "${ss_basic_type}" in
	0|1|3|4|5|6|7|8|9)
		return 0
		;;
	esac

	[ "${ss_basic_v2ray_use_json}" == "1" ] && return 0
	[ "${ss_basic_xray_use_json}" == "1" ] && return 0

	return 1
}

check_ipv6_proxy_prerequisites() {
	stop_ipv6_defer_watcher
	rm -f "${FSS_IPV6_DEFER_FLAG}" >/dev/null 2>&1 || true
	ipv6_proxy_enabled || return 0
	echo_date "➡️ IPv6透明代理预检查..."
	if ! ipv6_proxy_supported; then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+ 当前节点类型暂不支持IPv6透明代理，本次将自动回退到IPv4模式！ +"
		echo_date "+ 并强制开启代理域名IPv6过滤，避免代理域名解析到IPv6后直连。 +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
		return 0
	fi

	if [ "$(nvram get ipv6_service)" == "disabled" ];then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+ 检测到路由器系统未开启IPv6，请先到【高级设置】-【IPv6】完成配置！ +"
		echo_date "+ 页面路径：/Advanced_IPv6_Content.asp                          +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
		return 0
	fi

	if [ ! -f "/usr/lib/xtables/libip6t_REDIRECT.so" ];then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+ 当前固件iptables缺少libip6t_REDIRECT扩展，无法启用ipv6代理！ +"
		echo_date "+           请尝试将固件升级到最新版本后再启用此功能！         +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
		return 0
	fi

	check_internet6_pre
	if [ "${INTERNET6}" != "1" ];then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+ 检测到路由器当前暂未获取到可用的IPv6全局地址，本次先回退到纯IPv4模式！ +"
		echo_date "+ 已保留【开启ipv6代理】开关，待路由器获取到IPv6地址后将自动启用。       +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		defer_ipv6_proxy_runtime
		echo_date "↪ 本次以纯IPv4代理模式继续运行（未修改IPv6代理开关设置）。"
		return 0
	fi

	check_internet6
	if [ "${INTERNET6}" != "1" ];then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+ 检测到路由器当前暂无法正常访问IPv6公网，本次先回退到纯IPv4模式！     +"
		echo_date "+ 已保留【开启ipv6代理】开关，待IPv6网络就绪后将自动启用。             +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		defer_ipv6_proxy_runtime
		echo_date "↪ 本次以纯IPv4代理模式继续运行（未修改IPv6代理开关设置）。"
		return 0
	fi

	if ! ip6tables -t nat -L PREROUTING >/dev/null 2>&1; then
		echo_date "错误：当前系统不支持ip6tables nat表，无法开启IPv6透明代理！"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
		return 0
	fi
	if ! ip6tables -t mangle -L PREROUTING >/dev/null 2>&1; then
		echo_date "错误：当前系统不支持ip6tables mangle表，无法开启IPv6透明代理！"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
		return 0
	fi
	if ! ip6tables -t filter -L FORWARD >/dev/null 2>&1; then
		echo_date "错误：当前系统不支持ip6tables filter表，无法开启IPv6透明代理！"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
		return 0
	fi

	echo_date "✅️ IPv6透明代理预检查通过，继续！"
}

sync_dns_ipv6_policy() {
	set_default "ss_basic_dns_plan" "1"
	set_default "ss_basic_chng_ipv6_drop_proxy" "1"
	if [ "${ss_basic_dns_plan}" == "1" ];then
		if ipv6_proxy_enabled; then
			return 0
		fi
		if [ "${ss_basic_chng_ipv6_drop_proxy}" != "1" ];then
			echo_date "⚠️检测到当前使用chinadns-ng且未开启IPv6代理，但【过滤代理】未勾选。"
			echo_date "🔁为避免代理域名解析到IPv6地址后直连访问，本次自动启用【过滤代理】。"
			ss_basic_chng_ipv6_drop_proxy="1"
			dbus set ss_basic_chng_ipv6_drop_proxy="1"
		fi
		return 0
	fi

	if [ "${ss_basic_dns_plan}" == "2" ];then
		if ipv6_proxy_enabled; then
			echo_date "ℹ️检测到当前使用smartdns且已开启IPv6代理，SmartDNS将保留代理域名的AAAA解析。"
		else
			echo_date "ℹ️检测到当前使用smartdns且未开启IPv6代理，SmartDNS将按当前代理模式动态抑制需要代理域名的AAAA解析。"
		fi
	fi
}

runtime_base_rules_stamp() {
	local geosite_dat="$1"
	local geoip_dat="$2"
	md5sum "${geosite_dat}" "${geoip_dat}" 2>/dev/null | awk '{printf "%s%s", (NR>1 ? ":" : ""), $1} END{printf "\n"}'
}

ensure_runtime_base_rules() {
	local geotool_bin="/koolshare/bin/geotool"
	local geosite_dat="/koolshare/ss/rules_ng2/dat/geosite.dat"
	local geoip_dat="/koolshare/ss/rules_ng2/dat/geoip.dat"
	local stamp_file="/tmp/.fss_base_rules.stamp"
	local cur_stamp="" saved_stamp=""
	if [ "${FSS_RUNTIME_BASE_RULES_READY:-0}" = "1" ] && \
		[ -s "/tmp/chnlist.txt" ] && [ -s "/tmp/gfwlist.txt" ] && \
		[ -s "/tmp/rotlist.txt" ] && [ -s "/tmp/block_list.txt" ] && \
		[ -s "/tmp/chnroute.txt" ] && [ -s "/tmp/chnroute6.txt" ]; then
		return 0
	fi
	if [ ! -x "${geotool_bin}" ] || [ ! -s "${geosite_dat}" ] || [ ! -s "${geoip_dat}" ]; then
		echo_date "缺少 geotool 或 rules_ng2 geodata 文件，无法导出基础规则！"
		return 1
	fi
	cur_stamp="$(runtime_base_rules_stamp "${geosite_dat}" "${geoip_dat}")"
	if [ -n "${cur_stamp}" ] && [ -s "${stamp_file}" ] && \
		[ -s "/tmp/chnlist.txt" ] && [ -s "/tmp/gfwlist.txt" ] && \
		[ -s "/tmp/rotlist.txt" ] && [ -s "/tmp/block_list.txt" ] && \
		[ -s "/tmp/chnroute.txt" ] && [ -s "/tmp/chnroute6.txt" ]; then
		IFS= read -r saved_stamp < "${stamp_file}" 2>/dev/null || saved_stamp=""
		if [ "${saved_stamp}" = "${cur_stamp}" ]; then
			FSS_RUNTIME_BASE_RULES_READY="1"
			return 0
		fi
	fi
	rm -f "${stamp_file}"
	local plan_file="/tmp/fss_base_rules.plan.$$"
	cat > "${plan_file}" <<-EOF
		site|domain|cn|/tmp/chnlist.txt
		site|domain|gfw|/tmp/gfwlist.txt
		site|domain|rotlist|/tmp/rotlist.txt
		site|domain|block-list|/tmp/block_list.txt
		ip|cidr4|cn|/tmp/chnroute.txt
		ip|cidr6|cn|/tmp/chnroute6.txt
	EOF
	"${geotool_bin}" batch-export --geosite "${geosite_dat}" --geoip "${geoip_dat}" --plan "${plan_file}" >/dev/null 2>&1
	local ret=$?
	rm -f "${plan_file}"
	if [ "${ret}" = "0" ]; then
		if [ -n "${cur_stamp}" ]; then
			printf '%s\n' "${cur_stamp}" > "${stamp_file}.tmp.$$" && mv -f "${stamp_file}.tmp.$$" "${stamp_file}"
		fi
		FSS_RUNTIME_BASE_RULES_READY="1"
		return 0
	fi
	echo_date "geotool 批量导出基础规则失败！"
	return 1
}

race_detect_chn_ip(){
	local timeout="${1:-4}"
	shift
	local urls="$*"
	local _wan_dev="${FSS_WAN_IF}" _curl_bin="/koolshare/bin/curl-fancyss"
	local race_dir="/tmp/fss_chn_ip.$$"
	local pids="" idx=0 url _w=0 _f _p _cpid _max_ticks _has_usleep=0 _alive
	REMOTE_IP_OUT=""
	REMOTE_IP_OUT_SRC=""
	[ -n "${_wan_dev}" ] && [ -d "/sys/class/net/${_wan_dev}" ] || return 1
	[ -x "${_curl_bin}" ] || _curl_bin="curl"
	rm -rf "${race_dir}" >/dev/null 2>&1
	mkdir -p "${race_dir}" >/dev/null 2>&1 || return 1

	for url in ${urls}; do
		idx=$((idx + 1))
		(
			exec >/dev/null 2>&1
			_out="${race_dir}/${idx}.out"
			_pidf="${race_dir}/${idx}.pid"
			env -i PATH="${PATH}" "${_curl_bin}" -q -4 --noproxy '*' --interface "if!${_wan_dev}" -fsS --connect-timeout 2 -m "${timeout}" "${url}" >"${_out}" 2>/dev/null &
			_cpid=$!
			printf '%s\n' "${_cpid}" >"${_pidf}"
			wait "${_cpid}" 2>/dev/null || exit 1
			_ip=$(tr -d '\r\n \t' <"${_out}" 2>/dev/null)
			fss_wan_ipv4 "${_ip}" || exit 1
			_ip=$(__valid_ip "${_ip}")
			[ -n "${_ip}" ] || exit 1
			printf '%s|%s\n' "${url}" "${_ip}" >"${race_dir}/${idx}.tmp"
			mv -f "${race_dir}/${idx}.tmp" "${race_dir}/${idx}.ok"
		) 8>&- 9>&- &
		pids="${pids} $!"
	done

	usleep 1 >/dev/null 2>&1 && _has_usleep=1
	if [ "${_has_usleep}" = "1" ]; then
		_max_ticks=$((timeout * 20 + 10))
	else
		_max_ticks=$((timeout + 2))
	fi

	while [ "${_w}" -lt "${_max_ticks}" ]; do
		for _f in "${race_dir}"/*.ok; do
			if [ -s "${_f}" ]; then
				IFS='|' read -r REMOTE_IP_OUT_SRC REMOTE_IP_OUT < "${_f}"
				break 2
			fi
		done
		_alive=0
		for _p in ${pids}; do
			if kill -0 "${_p}" 2>/dev/null; then
				_alive=1
				break
			fi
		done
		if [ "${_alive}" = "0" ]; then
			for _f in "${race_dir}"/*.ok; do
				if [ -s "${_f}" ]; then
					IFS='|' read -r REMOTE_IP_OUT_SRC REMOTE_IP_OUT < "${_f}"
					break
				fi
			done
			break
		fi
		if [ "${_has_usleep}" = "1" ]; then
			usleep 50000 2>/dev/null || sleep 1
		else
			sleep 1
		fi
		_w=$((_w + 1))
	done

	for _f in "${race_dir}"/*.pid; do
		if [ -s "${_f}" ]; then
			read -r _cpid < "${_f}"
			[ -n "${_cpid}" ] && kill "${_cpid}" >/dev/null 2>&1 || true
		fi
	done
	for _p in ${pids}; do
		kill "${_p}" >/dev/null 2>&1 || true
	done
	for _p in ${pids}; do
		wait "${_p}" >/dev/null 2>&1 || true
	done
	rm -rf "${race_dir}" >/dev/null 2>&1
	[ -n "${REMOTE_IP_OUT}" ]
}

check_chn_public_ip(){
	echo_date "检测[公网出口IPV4地址]和[路由器WAN口IPV4地址]..."

	# 5.1 检测路由器公网出口IPV4地址
	if ! fss_wan_ipv4 "$REMOTE_IP_OUT"; then
		local state
		state=$(nvram get "wan${FSS_WAN_UNIT}_realip_state")
		REMOTE_IP_OUT=$(nvram get "wan${FSS_WAN_UNIT}_realip_ip")
		if { [ -n "$state" ] && [ "$state" != 2 ]; } || ! fss_wan_ipv4 "$REMOTE_IP_OUT"; then REMOTE_IP_OUT=""; fi
		REMOTE_IP_OUT_SRC="nvram: wan${FSS_WAN_UNIT}_realip_ip"
	fi

	if [ -z "${REMOTE_IP_OUT}" ];then
		echo_date "↪ 本地未获取到公网出口IPV4，并发在线检测中..."
		race_detect_chn_ip 4 \
			"https://cdid.c-ctrip.com/model-poc2/h" \
			"https://ip.3322.net" \
			"https://myip.ipip.net/s" \
			"https://ip.clang.cn" \
			"http://whatismyip.akamai.com"
	fi

	# 5.2 检测路由器WAN口IPV4地址
	local ROUTER_IP_WAN="$FSS_WAN_ADDR"
	if [ -z "${ROUTER_IP_WAN}" ];then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+             经多种方法尝试，均无法检测到本机WAN口IP!                +"
		echo_date "+                请尝试更正此问题后重新启动插件!                     +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		close_in_five flag
	fi

	if [ -z "${REMOTE_IP_OUT}" ];then
		echo_date "---------------------------------------------------------"
		echo_date "⚠️ 经多种方法尝试，暂未检测到本机国内公网出口IPV4地址！"
		echo_date "可能原因：路由器本机 DNS 暂未就绪（例如 AdGuard Home 等上游依赖插件自身 DNS），或探测接口超时。"
		echo_date "路由WAN IPV4地址：${ROUTER_IP_WAN}，该检测仅用于启动日志诊断，不影响插件正常使用，将继续启动..."
		echo_date "如需节省启动时间，可在「附加功能」中勾选「插件开启时 - 跳过国内出口ip检测」。"
		echo_date "---------------------------------------------------------"
		return 0
	fi
	
	# 5.3 判断（若 chnroute ipset 已在内核中存在，O(1) 毫秒级直测，跳过 6000 行 awk 扫描）
	local ISCHN_OUT=""
	if ipset list -t chnroute >/dev/null 2>&1; then
		ipset test chnroute "${REMOTE_IP_OUT}" >/dev/null 2>&1 && ISCHN_OUT="1"
	else
		ensure_runtime_base_rules >/dev/null 2>&1 || true
		ISCHN_OUT=$(awk -F'[./]' -v ip=${REMOTE_IP_OUT} '{for (i=1;i<=int($NF/8);i++){a=a$i"."} if (index(ip, a)==1){split( ip, A, ".");b=int($NF/8);if (A[b+1]<($(NF+b-4)+2^(8-$NF%8))&&A[b+1]>=$(NF+b-4)) {print 1; exit}} a=""}' /tmp/chnroute.txt 2>/dev/null)
	fi
	if [ -n "${ISCHN_OUT}" ];then
		# 大陆地址
		echo_date "公网出口IPV4地址：${REMOTE_IP_OUT}，属地：大陆，来源：${REMOTE_IP_OUT_SRC}"
	else
		# 海外地址
		# 为日志输出标准，此处属地海外表示的是：中国外且包含港澳台地址，后同，并没有任何分裂国家的表达意思。
		echo_date "公网出口IPV4地址：${REMOTE_IP_OUT}，属地：海外，来源：${REMOTE_IP_OUT_SRC}"
	fi

	if [ "${ROUTER_IP_WAN}" == "${REMOTE_IP_OUT}" ];then
		if [ -z "${ISCHN_OUT}" ];then
			echo_date "路由WAN IPV4地址：${ROUTER_IP_WAN}，和公网出口地址相同，为海外公网IPV4地址！"
			if [ "${ss_basic_mode}" != "6" ];then
				echo_date "检测到路由器公网出口IPV4地址为海外地址，可能是以下情况："
				echo_date "-------------------------------"
				echo_date "1. 检测到路由器使用环境在海外，如果确实是这种情况，建议使用回国代理 + 回国模式"
				echo_date "2. 可能你身在大陆，但是chnroute.txt没有收录你的公网出口IPV4地址，你可以自行将该IPV4地址加入到IP/CIDR黑名单"
				echo_date "-------------------------------"
			fi
		else
			echo_date "路由WAN IPV4地址：${ROUTER_IP_WAN}，和公网出口地址相同，为大陆公网IPV4地址！"
		fi
	else
		echo_date "路由WAN IPV4地址：${ROUTER_IP_WAN}，和公网出口地址不同，为私网（局域网）IPV4地址"
		if [ -z "${ISCHN_OUT}" ];then
			if [ "${ss_basic_mode}" != "6" ];then
				echo_date "检测到路由器公网出口IPV4地址为海外地址，可能是以下情况："
				echo_date "-------------------------------"
				echo_date "1. 可能你身在大陆，但是你的网络经过了多层代理，请检查是否有上游路由器开启了代理，特别是全局代理"
				echo_date "2. 可能你身在海外，如果是这种情况，建议使用回国代理 + 回国模式"
				echo_date "3. 可能你身在大陆，但是chnroute.txt没有收录你的公网出口IPV4地址，你可以自行将该IPV4地址加入到IP/CIDR黑名单"
				echo_date "-------------------------------"
			fi
		fi
	fi
}

prepare_system() {
	# prepare system
	echo_date "🛠️ 一些准备工作，请稍后..."
	echo_date "准备工作：加载当前节点和运行环境..."
	fss_base_load_current_node_env
	refresh_runtime_context
	normalize_ss2022_password
	# Default enabled in UI: block QUIC to avoid HTTP/3 direct-connect bypassing TCP-only proxy.
	set_default "ss_basic_block_quic" "1"
	set_default "ss_basic_proxy_ipv6" "0"
	set_default "ss_basic_node_ipv4_only" "0"
	normalize_server_resolv_mode
	
	# 0. set skin, 不管是否能启动成功，都检测下皮肤是否正确，如果不对，则设置下皮肤
	set_skin
	
	# 1. 检测是否是路由模式，科学上网插件工作方式为透明代理 + NAT（iptables），而非路由模式是没有NAT的，所以无法工作！
	local ROUTER_MODE=$(nvram get sw_mode)
	if [ "${ROUTER_MODE}" != "1" ]; then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+          无法启用插件，因为当前路由器工作在非无线路由器模式下          +"
		echo_date "+     科学上网插件工作方式为透明代理，需要在NAT下，即路由模式下才能工作    +"
		echo_date "+            请前往【系统管理】- 【系统设置】去切换路由模式！           +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		close_in_five
	fi
	
	# 2. 检测jffs2_script是否开启，如果没有开启，将会影响插件的自启和DNS部分（dnsmasq.postconf）
	# 判断为非官改固件的，即merlin固件，需要开启jffs2_scripts，官改固件不需要开启
	if [ -z "$(nvram get extendno | grep koolshare)" ]; then
		if [ "$(nvram get jffs2_scripts)" != "1" ]; then
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			echo_date "+     发现你未开启Enable JFFS custom scripts and configs选项！     +"
			echo_date "+    【软件中心】和【科学上网】插件都需要此项开启才能正常使用！！         +"
			echo_date "+     请前往【系统管理】- 【系统设置】去开启，并重启路由器后重试！！      +"
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			close_in_five
		fi
	fi

	# 3. use different xtables libdir
	if [ -d "/tmp/.xt" ];then
		export XTABLES_LIBDIR=/tmp/.xt
	fi

	# 兼容，仅chatgpt删除掉了（3.4.13），ss_basic_udpoff和ss_basic_udpall必须有一个等于1
	if [ "${ss_basic_udpoff}" != "1" -a "${ss_basic_udpall}" != "1" ];then
		ss_basic_udpoff=1
		ss_basic_udpall=0
		dbus set ss_basic_udpoff=1
		dbus set ss_basic_udpall=0
	fi
	
	# 检查端口占用情况
	# 3333 3334 23456 7913 1051 1052 2055 2056 1091 1092 1093
	echo_date "准备工作：检查冲突端口占用..."
	kill_used_port

	# 3. internet detect
	echo_date "准备工作：检测基础网络连通性..."
	check_internet
	echo_date "准备工作：同步DNS与IPv6策略..."
	check_ipv6_proxy_prerequisites
	sync_dns_ipv6_policy

	# 4. 检测路由器时间是否正确，只有vmess协议节点需要检测时间正确否
	if [ "${ss_basic_type}" == "3" ];then
		if [ "${ss_basic_v2ray_use_json}" == "0" ];then
			check_time
		elif [ "${ss_basic_v2ray_use_json}" == "1" ];then
			local _ret_vmess=$(echo "$ss_basic_v2ray_json" | base64_decode | grep protocol | grep -Eo "vmess")
			if [ -n "${_ret_vmess}" ];then
				check_time
			fi
		fi
	fi

	if [ "${ss_basic_type}" == "4" ];then
		if [ "${ss_basic_xray_use_json}" == "1" ];then
			local _ret_vmess=$(echo "$ss_basic_xray_json" | base64_decode | grep protocol | grep -Eo "vmess")
			if [ -n "${_ret_vmess}" ];then
				check_time
			fi
		fi
	fi
	
	# 检测路由器公网出口IPV4地址
	if [ "${ss_basic_nochnipcheck}" != "1" ];then
		echo_date "准备工作：检查公网出口与WAN口地址..."
		check_chn_public_ip
	fi
	
	# 6. set_ulimit
	ulimit -n 16384

	# 7. clean mem
	echo 1 >/proc/sys/vm/overcommit_memory

	# 8. more entropy
	# use command `cat /proc/sys/kernel/random/entropy_avail` to check current entropy
	# few scenario should be noticed below:
	# 1. from merlin fw 386.2, jitterentropy-rngd has been intergrated into fw, so haveged form fancyss should not be used
	# 2. from merlin fw 386.4, jitterentropy-rngd was replaced by haveged, so havege form fancyss should not be used
	# 3. newer asus fw or asus_ks_mod fw like GT-AX6000 use jitterentropy-rngd, so havege form fancyss should not be used
	# 4. older merlin or asus_ks_mod fw do not have jitterentropy-rngd or haveged, so havege form fancyss should be used
	if [ -z "$(pidof jitterentropy-rngd)" -a -z "$(pidof haveged)" -a -f "/koolshare/bin/haveged" ];then
		# run haveged form fancyss when there are not entropy software running
		echo_date "启动haveged，为系统提供更多的可用熵！"
		run /koolshare/bin/haveged -w 1024 >/dev/null 2>&1
	fi

	# 9. 用户自定义的dns不需要，新固件这里已经不管用了（合并为至多一次 nvram commit 减少闪存写入）
	local _nv_dirty=0 _nv_k=""
	if [ -n "$(nvram get dhcp_dns1_x)" ]; then
		nvram unset dhcp_dns1_x
		_nv_dirty=1
	fi
	if [ -n "$(nvram get dhcp_dns2_x)" ]; then
		nvram unset dhcp_dns2_x
		_nv_dirty=1
	fi
	# 这些值，如果等1，则重设置为0
	for _nv_k in dns_fwd_local dns_norebind dnssec_enable dnspriv_enable; do
		if [ "$(nvram get "${_nv_k}")" = "1" ]; then
			nvram set "${_nv_k}=0"
			_nv_dirty=1
		fi
	done
	[ "${_nv_dirty}" = "1" ] && nvram commit

	case "${ss_basic_type}" in
	0)
		echo_date "ℹ️使用Xray-core运行ss协议节点..."
		SS_CONFIG_TEMP="/tmp/xray_tmp.json"
		SS_CONFIG_FILE="/koolshare/ss/xray.json"
		;;
	3)
		echo_date "ℹ️使用Xray-core运行vmess协议节点..."
		VMESS_CONFIG_TEMP="/tmp/xray_tmp.json"
		VMESS_CONFIG_FILE="/koolshare/ss/xray.json"
		;;
	4)
		VLESS_CONFIG_TEMP="/tmp/xray_tmp.json"
		VLESS_CONFIG_FILE="/koolshare/ss/xray.json"
		;;
	5)
		echo_date "ℹ️使用Xray-core运行trojan协议节点..."
		TROJAN_CONFIG_TEMP="/tmp/xray_tmp.json"
		TROJAN_CONFIG_FILE="/koolshare/ss/xray.json"
		;;
	8)
		echo_date "ℹ️使用Xray-core运行hysteia2协议节点..."
		HY2_CONFIG_TEMP="/tmp/xray_tmp.json"
		HY2_CONFIG_FILE="/koolshare/ss/xray.json"
		;;
	esac

	if ! proxy_core_supports_udp && [ "${ss_basic_mode}" == "3" ];then
		echo_date "$(proxy_core_udp_unsupported_name)不支持udp代理，因此不支持游戏模式，自动切换为大陆白名单模式！"
		ss_basic_mode="2"
		fss_set_current_node_field_plain mode "2"
	fi

	# 把当前节点名写入文件，下次启动进行对比就知道是否更换了节点
	if [ -f "/tmp/upload/fancyss_node_name.txt" ];then
		last_node_name=$(cat /tmp/upload/fancyss_node_name.txt | sed -n '1p' | base64_decode | tr -d '\r')
		last_node_hash=$(cat /tmp/upload/fancyss_node_name.txt | sed -n '2p')
		last_node_indx=$(cat /tmp/upload/fancyss_node_name.txt | sed -n '3p')
		last_node_index=$(cat /tmp/upload/fancyss_node_name.txt | sed -n '4p')
	else
		last_node_name=""
		last_node_hash=""
		last_node_indx=""
		last_node_index=""
	fi
	curr_node_name=$(printf "%s" "${ss_basic_name}" | tr -d '\r')
	curr_node_hash=$(printf "%s" "${curr_node_name}" | md5sum | awk '{print $1}')
	curr_node_index="${ssconf_basic_node}"

	local _same_node="0"
	if [ -n "${last_node_index}" -a "${last_node_index}" = "${curr_node_index}" ];then
		_same_node="1"
	elif [ "${curr_node_hash}" = "${last_node_hash}" ];then
		_same_node="1"
	elif [ -n "${last_node_name}" -a "${curr_node_name}" = "${last_node_name}" ];then
		_same_node="1"
	fi

	if [ "${_same_node}" = "1" ];then
		if [ "${ss_basic_status}" == "1" ];then
			echo_date "🟠重启节点：【${ss_basic_name}】"
		else
			echo_date "🟠继续使用节点：【${ss_basic_name}】"
		fi
		_node_change_status="0"
	else
		if [ -n "${last_node_name}" ];then
			echo_date "🟠切换节点：【${last_node_name}】 ---→ 【${ss_basic_name}】"
			_node_change_status="1"
		else
			echo_date "🟠启用节点：【${ss_basic_name}】"
			_node_change_status="2"
		fi
	fi
	
	echo "${ss_basic_name}" | base64_encode | sed 's/$/\n/' >/tmp/upload/fancyss_node_name.txt
	echo "${curr_node_hash}" >>/tmp/upload/fancyss_node_name.txt
	echo "${ss_basic_smrt}" >>/tmp/upload/fancyss_node_name.txt
	echo "${curr_node_index}" >>/tmp/upload/fancyss_node_name.txt
}

__get_type_abbr_name() {
	case "${ss_basic_type}" in
	0)
		echo "SS"
		;;
	1)
		echo "SSR"
		;;
	3)
		echo "Vmess"
		;;
	4)
		echo "Vless"
		;;
	5)
		echo "Trojan"
		;;
	6)
		echo "Naïve"
		;;
	7)
		echo "Tuic"
		;;
	8)
		echo "Hysteria2"
		;;
	9)
		echo "AnyTLS"
		;;
	esac
}

get_tproxy_port6() {
	echo "3333"
}

proxy_core_supports_udp() {
	case "${ss_basic_type}" in
	0)
		[ "${ss_basic_ss_obfs}" != "tls" ]
		return $?
		;;
	6)
		return 1
		;;
	esac
	return 0
}

proxy_core_udp_unsupported_name() {
	case "${ss_basic_type}" in
	0)
		echo "Shadowsocks TLS obfs"
		;;
	6)
		echo "NaïveProxy"
		;;
	*)
		get_type_name "${ss_basic_type}"
		;;
	esac
}

normalize_server_resolv_mode() {
	fss_dbus_set_if_diff "ss_basic_server_resolv_mode" "1"
	[ -n "${ss_basic_server_resolv:-}" ] && { unset ss_basic_server_resolv; dbus remove ss_basic_server_resolv; }
	[ -n "${ss_basic_server_resolv_user:-}" ] && { unset ss_basic_server_resolv_user; dbus remove ss_basic_server_resolv_user; }
	[ -n "${ss_basic_lastru:-}" ] && { unset ss_basic_lastru; dbus remove ss_basic_lastru; }
}

clear_current_node_server_ip() {
	unset CURRENT_NODE_SERVER_RESOLVED_IP
	unset CURRENT_NODE_SERVER_RESOLVED_HOST
	[ -n "${ss_basic_server_ip:-}" ] && dbus remove ss_basic_server_ip
	[ -n "${ss_basic_server_ip_host:-}" ] && dbus remove ss_basic_server_ip_host
	unset ss_basic_server_ip
	unset ss_basic_server_ip_host
}

record_current_node_server_ip() {
	local server_ip="$1"
	[ -n "${server_ip}" ] || {
		clear_current_node_server_ip
		return 1
	}
	CURRENT_NODE_SERVER_RESOLVED_IP="${server_ip}"
	if [ -n "${ss_basic_server_orig}" ];then
		CURRENT_NODE_SERVER_RESOLVED_HOST="${ss_basic_server_orig}"
	fi
	return 0
}

extract_tuic_server_host_port() {
	local tuic_server_raw="$1"
	local tuic_server=""
	local tuic_port=""

	case "${tuic_server_raw}" in
	\[*\]:*)
		tuic_server="${tuic_server_raw#\[}"
		tuic_server="${tuic_server%\]:*}"
		tuic_port="${tuic_server_raw##*\]:}"
		;;
	\[*\])
		tuic_server="${tuic_server_raw#\[}"
		tuic_server="${tuic_server%\]}"
		;;
	*:* )
		tuic_server="${tuic_server_raw%:*}"
		tuic_port="${tuic_server_raw##*:}"
		;;
	*)
		tuic_server="${tuic_server_raw}"
		;;
	esac

	printf '%s\n%s\n' "${tuic_server}" "${tuic_port}"
}

extract_xray_like_server_field_from_json_text() {
	local json_text="$1"
	local field="$2"

	printf '%s' "${json_text}" | run jq -r --arg field "${field}" '
		def text($v):
			if $v == null then ""
			elif ($v | type) == "string" then $v
			else ($v | tostring)
			end;
		def split_host_port($raw):
			($raw // "") as $s
			| if $s == "" then ["", ""]
			  elif ($s | startswith("[")) then
				[
					(try ($s | capture("^\\[(?<host>[^\\]]+)\\](?::.*)?$").host) catch ""),
					(try ($s | capture("^\\[[^\\]]+\\]:(?<port>.*)$").port) catch "")
				]
			  elif ($s | contains(":")) then
				[
					($s | sub(":.*$"; "")),
					(try ($s | capture(":(?<port>[^:]*)$").port) catch "")
				]
			  else [$s, ""]
			  end;
		def url_host_port($raw):
			($raw // "") as $s
			| if ($s | test("^https?://"; "i")) then
				($s | sub("^https?://"; ""; "i") | sub("[/?#].*$"; "") | sub("^.*@"; "")) as $auth
				| split_host_port($auth)
			  else ["", ""]
			  end;
		def is_loopback($h):
			($h == "" or $h == "127.0.0.1" or $h == "::1" or $h == "localhost");
		def xdrive_primary_host_port($ob):
			($ob.streamSettings.xdriveSettings // {}) as $xd
			| [
				$xd.s3.endpoint,
				$xd.template.put.url,
				$xd.template.get.url,
				$xd.template.delete.url,
				$xd.template.list.url,
				$xd.template.auth.tokenUrl
			  ]
			| map(select(type == "string" and length > 0) | url_host_port(.))
			| map(select(.[0] != "" and ((.[0] | contains("{")) | not)))
			| (.[0] // ["", ""]);
		(.outbound // (.outbounds[0] // {})) as $ob
		| ($ob.protocol // "") as $protocol
		| (if ($protocol == "vmess" or $protocol == "vless") then
			[text($ob.settings.vnext[0].address), text($ob.settings.vnext[0].port)] as $hp
			| if is_loopback($hp[0]) and (($ob.streamSettings.network // "") == "xdrive" or (($ob.streamSettings.xdriveSettings | type) == "object")) then
				xdrive_primary_host_port($ob) as $xdhp
				| if $xdhp[0] != "" then [$xdhp[0], (if $xdhp[1] != "" then $xdhp[1] else $hp[1] end)] else $hp end
			  else $hp
			  end
		   elif ($protocol == "socks" or $protocol == "shadowsocks" or $protocol == "trojan") then
			[text($ob.settings.servers[0].address), text($ob.settings.servers[0].port)]
		   elif ($protocol == "hysteria") then
			[text($ob.settings.address), text($ob.settings.port)]
		   elif ($protocol == "wireguard") then
			split_host_port(text($ob.settings.peers[0].endpoint))
		   else
			["", ""]
		   end) as $res
		| if $field == "host" then $res[0] else $res[1] end
	' 2>/dev/null
}

resolve_current_node_server_meta() {
	local host="" port="" json_text="" relay_server=""

	case "${ss_basic_type}" in
	0|1|5)
		host="${ss_basic_server}"
		port="${ss_basic_port}"
		;;
	3)
		if [ "${ss_basic_v2ray_use_json}" = "1" ]; then
			json_text="$(printf '%s' "${ss_basic_v2ray_json}" | base64_decode 2>/dev/null)"
			host="$(extract_xray_like_server_field_from_json_text "${json_text}" host)"
			port="$(extract_xray_like_server_field_from_json_text "${json_text}" port)"
		else
			host="${ss_basic_server}"
			port="${ss_basic_port}"
		fi
		;;
	4)
		if [ "${ss_basic_xray_use_json}" = "1" ]; then
			json_text="$(printf '%s' "${ss_basic_xray_json}" | base64_decode 2>/dev/null)"
			host="$(extract_xray_like_server_field_from_json_text "${json_text}" host)"
			port="$(extract_xray_like_server_field_from_json_text "${json_text}" port)"
		else
			host="${ss_basic_server}"
			port="${ss_basic_port}"
		fi
		;;
	6)
		host="${ss_basic_naive_server}"
		port="${ss_basic_naive_port}"
		;;
	7)
		json_text="$(printf '%s' "${ss_basic_tuic_json}" | base64_decode 2>/dev/null)"
		local _tmeta="" pinned_ip=""
		_tmeta="$(printf '%s' "${json_text}" | run jq -r '[((.server // .relay.server) // "" | tostring), (((.ip // .relay.ip) | select(type=="string" and length>0)) // "")] | join("|")' 2>/dev/null || true)"
		IFS='|' read -r relay_server pinned_ip <<-EOF
		${_tmeta}
		EOF
		{
			read -r host
			read -r port
		} <<-EOF
		$(extract_tuic_server_host_port "${relay_server}")
		EOF
		[ -z "${pinned_ip}" ] || host="${pinned_ip}"
		;;
	8)
		host="${ss_basic_hy2_server}"
		port="${ss_basic_hy2_port}"
		;;
	9)
		host="${ss_basic_anytls_server}"
		port="${ss_basic_anytls_port}"
		;;
	10)
		if fss_chain_resolve_pair "${ssconf_basic_node}" 2>/dev/null; then
			{
				read -r host
				read -r port
			} <<-EOF
			$(fss_get_node_server_host_port "${FSS_CHAIN_RESOLVED_RELAY_ID}")
			EOF
		fi
		;;
	*)
		host="${ss_basic_server}"
		port="${ss_basic_port}"
		;;
	esac

	CURRENT_NODE_SERVER_HOST="${host}"
	CURRENT_NODE_SERVER_PORT="${port}"
	__valid_ip46 "${host}" >/dev/null 2>&1
	CURRENT_NODE_SERVER_IS_IP="$?"
}

refresh_node_direct_domain_file() {
	fss_require_base_dns >/dev/null 2>&1 || true
	fss_refresh_node_direct_cache
	fss_airport_dns_override_load >/dev/null 2>&1 || true
	if [ "${AIRPORT_DNS_ACTIVE}" = "1" ];then
		if [ -s "${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}" ];then
			cp -f "${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}" "${FSS_NODE_DIRECT_RUNTIME_FILE}"
		else
			rm -f "${FSS_NODE_DIRECT_RUNTIME_FILE}"
		fi
	else
		rm -f "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}" "${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}" "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE}" >/dev/null 2>&1
		fss_sync_node_direct_runtime
	fi
}

refresh_node_direct_dns() {
	local airport_servers=""
	local live_dir="" stage_dir="" bak_dir="" chng_resolve_cache=""
	local FSS_CHINADNS_AIRPORT_RESOLVE_CACHE="${FSS_CHINADNS_AIRPORT_RESOLVE_CACHE:-}"
	local orig_dir="${FSS_NODE_DIRECT_RUNTIME_DIR:-}"
	local orig_file="${FSS_NODE_DIRECT_RUNTIME_FILE}"
	local orig_other="${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}"
	local orig_airport="${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}"
	local orig_airport_dns="${FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE}"
	local retry_file="${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}"

	# Stage candidate domain/policy buckets in an isolated temp dir before precheck so a failed
	# upstream preflight never mutates live runtime files or masks subsequent retries.
	case "${ss_basic_enable}:${ss_basic_dns_plan}" in
	1:1|1:2)
		fss_require_base_dns || return 1
		live_dir="$(fss_airport_runtime_dir)"
		stage_dir="${live_dir}/.fss_nd_stage.$$"
		bak_dir="${live_dir}/.fss_nd_bak.$$"
		rm -rf "${stage_dir}" "${bak_dir}"
		mkdir -p "${stage_dir}" || return 1

		FSS_NODE_DIRECT_RUNTIME_DIR="${stage_dir}"
		FSS_NODE_DIRECT_RUNTIME_FILE="${stage_dir}/ss_node_domains.txt"
		FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="${stage_dir}/ss_node_domains_other.txt"
		FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="${stage_dir}/ss_node_domains_airport.txt"
		FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="${stage_dir}/ss_node_domains_airport_dns.txt"
		if ! refresh_node_direct_domain_file; then
			FSS_NODE_DIRECT_RUNTIME_DIR="${orig_dir}"
			FSS_NODE_DIRECT_RUNTIME_FILE="${orig_file}"
			FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="${orig_other}"
			FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="${orig_airport}"
			FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="${orig_airport_dns}"
			rm -rf "${stage_dir}"
			: > "${retry_file}" 2>/dev/null || true
			return 1
		fi
		if [ "${ss_basic_dns_plan}" = "2" ] && [ "${AIRPORT_DNS_ACTIVE}" = "1" ]; then
			fss_require_dns_smartdns || {
				FSS_NODE_DIRECT_RUNTIME_DIR="${orig_dir}"
				FSS_NODE_DIRECT_RUNTIME_FILE="${orig_file}"
				FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="${orig_other}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="${orig_airport}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="${orig_airport_dns}"
				rm -rf "${stage_dir}"
				: > "${retry_file}" 2>/dev/null || true
				return 1
			}
			airport_servers=$(smartdns_prepare_airport_servers) || {
				FSS_NODE_DIRECT_RUNTIME_DIR="${orig_dir}"
				FSS_NODE_DIRECT_RUNTIME_FILE="${orig_file}"
				FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="${orig_other}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="${orig_airport}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="${orig_airport_dns}"
				rm -rf "${stage_dir}"
				: > "${retry_file}" 2>/dev/null || true
				return 1
			}
		elif [ "${ss_basic_dns_plan}" = "1" ] && [ "${AIRPORT_DNS_ACTIVE}" = "1" ]; then
			fss_require_dns_chinadns || {
				FSS_NODE_DIRECT_RUNTIME_DIR="${orig_dir}"
				FSS_NODE_DIRECT_RUNTIME_FILE="${orig_file}"
				FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="${orig_other}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="${orig_airport}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="${orig_airport_dns}"
				rm -rf "${stage_dir}"
				: > "${retry_file}" 2>/dev/null || true
				return 1
			}
			chng_resolve_cache="${live_dir}/.fss_chng_ap_resolve.$$"
			: > "${chng_resolve_cache}" 2>/dev/null || chng_resolve_cache=""
			FSS_CHINADNS_AIRPORT_RESOLVE_CACHE="${chng_resolve_cache}"
			chinadns_append_airport_groups "/dev/null" "" 1 || {
				FSS_NODE_DIRECT_RUNTIME_DIR="${orig_dir}"
				FSS_NODE_DIRECT_RUNTIME_FILE="${orig_file}"
				FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="${orig_other}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="${orig_airport}"
				FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="${orig_airport_dns}"
				rm -rf "${stage_dir}"
				[ -n "${chng_resolve_cache}" ] && rm -f "${chng_resolve_cache}"
				: > "${retry_file}" 2>/dev/null || true
				return 1
			}
		fi

		FSS_NODE_DIRECT_RUNTIME_DIR="${orig_dir}"
		FSS_NODE_DIRECT_RUNTIME_FILE="${orig_file}"
		FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="${orig_other}"
		FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="${orig_airport}"
		FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="${orig_airport_dns}"

		fss_snapshot_node_direct_runtime "${bak_dir}" "${live_dir}" >/dev/null 2>&1 || true
		if ! fss_publish_node_direct_runtime "${stage_dir}" "${live_dir}" "${stage_dir}"; then
			fss_publish_node_direct_runtime "${bak_dir}" "${live_dir}" "" >/dev/null 2>&1 || true
			rm -rf "${stage_dir}" "${bak_dir}"
			[ -n "${chng_resolve_cache}" ] && rm -f "${chng_resolve_cache}"
			: > "${retry_file}" 2>/dev/null || true
			return 1
		fi
		rm -rf "${stage_dir}"
		;;
	*)
		refresh_node_direct_domain_file || return $?
		rm -f "${retry_file}" 2>/dev/null || true
		return 0
		;;
	esac
	stop_dns_process
	restart_dnsmasq
	if start_dns_x "${airport_servers}"; then
		rm -rf "${bak_dir}"
		[ -n "${chng_resolve_cache}" ] && rm -f "${chng_resolve_cache}"
		rm -f "${retry_file}" 2>/dev/null || true
		return 0
	fi
	fss_publish_node_direct_runtime "${bak_dir}" "${live_dir}" "" >/dev/null 2>&1 || true
	rm -rf "${bak_dir}"
	[ -n "${chng_resolve_cache}" ] && rm -f "${chng_resolve_cache}"
	: > "${retry_file}" 2>/dev/null || true
	return 1
}

refresh_current_node_server_ip_runtime() {
	local resolved_ip=""
	local node_dns_family="-46"
	[ "${ss_basic_node_ipv4_only}" = "1" ] && node_dns_family="-4"
	[ -n "${ss_basic_server_orig}" ] || return 1
	[ -n "$(is_domain "${ss_basic_server_orig}")" ] || return 1

	if [ "${CURRENT_NODE_SERVER_RESOLVED_HOST}" = "${ss_basic_server_orig}" ] && [ -n "${CURRENT_NODE_SERVER_RESOLVED_IP}" ];then
		__valid_ip46 "${CURRENT_NODE_SERVER_RESOLVED_IP}" >/dev/null 2>&1
		local _cached_rc=$?
		if [ "${_cached_rc}" = "0" ] || { [ "${_cached_rc}" = "1" ] && [ "${ss_basic_node_ipv4_only}" != "1" ]; }; then
			echo_date "节点服务器域名运行时解析复用缓存：${ss_basic_server_orig} -> ${CURRENT_NODE_SERVER_RESOLVED_IP}"
			return 0
		fi
	fi

	resolved_ip=$(run dnsclient ${node_dns_family} -p 53 -t 1 -i 0 @127.0.0.1 "${ss_basic_server_orig}" 2>/dev/null | head -n1)
	__valid_ip46 "${resolved_ip}" >/dev/null 2>&1
	local _rc=$?
	if [ "${_rc}" != "0" ] && ! { [ "${_rc}" = "1" ] && [ "${ss_basic_node_ipv4_only}" != "1" ]; }; then
		local direct_dns="${ISP_DNS1:-}"
		[ -n "${direct_dns}" ] || direct_dns="223.5.5.5"
		resolved_ip=$(run dnsclient ${node_dns_family} -t 1 -i 0 "@${direct_dns}" "${ss_basic_server_orig}" 2>/dev/null | head -n1)
		__valid_ip46 "${resolved_ip}" >/dev/null 2>&1
		_rc=$?
		if [ "${_rc}" != "0" ] && ! { [ "${_rc}" = "1" ] && [ "${ss_basic_node_ipv4_only}" != "1" ]; }; then
			resolved_ip=""
		fi
	fi
	[ -n "${resolved_ip}" ] || return 1
	record_current_node_server_ip "${resolved_ip}" || return 1
	echo_date "节点服务器域名运行时解析成功：${ss_basic_server_orig} -> ${resolved_ip}"
	return 0
}

should_bootstrap_dns_before_proxy() {
	if [ -n "${ss_basic_server_orig}" ] && [ -n "$(is_domain "${ss_basic_server_orig}")" ]; then
		return 0
	fi
	if [ "${ss_basic_mode}" = "7" ]; then
		if [ -s /tmp/ss_node_domains.txt ]; then
			return 0
		fi
		local _airport_dom_file=""
		for _airport_dom_file in /tmp/ss_node_domains_airport_*.txt; do
			[ -s "${_airport_dom_file}" ] && return 0
		done
	fi
	return 1
}

# ================================= ss stop ===============================

restore_conf() {
	local clean_base_rules="${1:-0}"
	local keep_dnsmasq_for_restart="${2:-0}"
	echo_date "删除fancyss相关的名单配置文件..."
	if [ "${keep_dnsmasq_for_restart}" != "1" ]; then
		rm -f /jffs/configs/dnsmasq.d/custom.conf
		rm -f /jffs/scripts/dnsmasq.postconf
		rm -f /jffs/scripts/dnsmasq-sdn.postconf
		rm -f /tmp/custom.conf
		rm -f /tmp/ss_node_domains.txt
	fi
	rm -f /jffs/configs/dnsmasq.d/ss_host.conf
	rm -f /jffs/configs/dnsmasq.d/ss_server.conf
	rm -f /jffs/configs/dnsmasq.d/ss_domain.conf
	rm -f /tmp/ss_host.conf
	rm -f /tmp/black_list.txt
	rm -f /tmp/white_list.txt
	if [ "${clean_base_rules}" = "1" ]; then
		rm -f /tmp/gfwlist.txt
		rm -f /tmp/chnlist.txt
		rm -f /tmp/block_list.txt
		rm -f /tmp/rotlist.txt
		rm -f /tmp/chnroute.txt
		rm -f /tmp/chnroute6.txt
		rm -f /tmp/.fss_base_rules.stamp
		rm -f /tmp/.fss_dnsmasq_applied.sig
		rm -f /tmp/.fss_airport_dns_runtime.stamp
		rm -f /tmp/.fss_shunt_xray.stamp
		rm -f /tmp/.fss_smartdns_noipset.stamp
	fi
	FSS_RUNTIME_BASE_RULES_READY="0"

	if [ -z "${WEB_ACTION}" ]; then
		if [ -n "${WAN_ACTION}" ]; then
			return 0
		fi
	else
		rm -f /koolshare/ss/xray.json
		rm -f /koolshare/ss/v2ray.json
		rm -f /koolshare/ss/ssr.json
		rm -f /koolshare/ss/tuic.json
		rm -f /koolshare/ss/start-obfs.sh
	fi
}

fss_proc_start_time() {
	local pid="$1" stat_line="" rest=""
	[ -r "/proc/${pid}/stat" ] || return 1
	IFS= read -r stat_line < "/proc/${pid}/stat" 2>/dev/null || return 1
	rest="${stat_line##*) }"
	[ "${rest}" != "${stat_line}" ] || return 1
	# Field 22 of /proc/<pid>/stat is starttime; after ") ", state is field 1 -> starttime is field 20.
	printf '%s\n' "${rest}" | awk '{print $20}'
}

fss_proc_comm_matches() {
	local pid="$1" expected="$2" comm="" exp="" exp15=""
	[ -r "/proc/${pid}/comm" ] || return 0
	IFS= read -r comm < "/proc/${pid}/comm" 2>/dev/null || return 0
	[ -n "${comm}" ] || return 1
	for exp in ${expected}; do
		[ "${comm}" = "${exp}" ] && return 0
		if [ "${#exp}" -gt 15 ]; then
			exp15="${exp%${exp#???????????????}}"
			[ "${comm}" = "${exp15}" ] && return 0
		fi
	done
	return 1
}

fss_stop_managed_pids() {
	local expected="$1" force9="$2"
	shift 2
	local p="" st="" pairs="" pair="" alive="" cur_st=""
	for p in "$@"; do
		[ -n "${p}" ] || continue
		fss_proc_comm_matches "${p}" "${expected}" || continue
		st="$(fss_proc_start_time "${p}" 2>/dev/null || true)"
		kill "${p}" >/dev/null 2>&1 || true
		pairs="${pairs} ${p}:${st}"
	done
	if [ "${force9}" = "1" ] && [ -n "${pairs# }" ]; then
		for pair in ${pairs}; do
			p="${pair%%:*}"
			st="${pair#*:}"
			kill -0 "${p}" 2>/dev/null || continue
			alive="${alive} ${pair}"
		done
		if [ -n "${alive# }" ]; then
			usleep 50000 2>/dev/null || true
			for pair in ${alive}; do
				p="${pair%%:*}"
				st="${pair#*:}"
				kill -0 "${p}" 2>/dev/null || continue
				fss_proc_comm_matches "${p}" "${expected}" || continue
				if [ -n "${st}" ]; then
					cur_st="$(fss_proc_start_time "${p}" 2>/dev/null || true)"
					[ "${cur_st}" = "${st}" ] || continue
				fi
				kill -9 "${p}" >/dev/null 2>&1 || true
			done
		fi
	fi
}

fss_collect_managed_pids() {
	local ps_snap="${1:-}"
	[ -n "${ps_snap}" ] || ps_snap=$(ps w 2>/dev/null)
	printf '%s\n' "${ps_snap}" | awk '
		BEGIN { cmd_col = 5 }
		NR == 1 && $1 !~ /^[0-9]+$/ {
			for (i = 1; i <= NF; i++) {
				if ($i == "COMMAND" || $i == "CMD") { cmd_col = i; break }
			}
			next
		}
		{
			pid = $1
			if (pid !~ /^[0-9]+$/ || NF < cmd_col) next
			argv0 = $(cmd_col)
			if (substr(argv0, 1, 1) == "[") next
			bin = argv0
			sub(/^.*\//, "", bin)
			args = ""
			for (i = cmd_col + 1; i <= NF; i++) {
				args = (args == "" ? $i : args " " $i)
			}
			cmdline = (args == "" ? argv0 : argv0 " " args)
		}
		bin == "v2ray" && (index(cmdline, "/koolshare/ss/") || argv0 == "/koolshare/bin/v2ray") { v2ray = v2ray " " pid; next }
		bin == "xray" && index(cmdline, "/koolshare/ss/") { xray = xray " " pid; next }
		bin == "rss-redir" && (index(cmdline, "/koolshare/ss/") || index(cmdline, "/var/run/") || argv0 == "/koolshare/bin/rss-redir") { rssredir = rssredir " " pid; next }
		bin == "rss-local" && args ~ /(^|[ \t])23456([ \t]|$)/ && (index(cmdline, "/koolshare/ss/") || index(cmdline, "/var/run/ssrlocal.pid")) { ssrlocal = ssrlocal " " pid; next }
		bin == "rss-local" && index(cmdline, "fss_shunt_sidecars") { ssrshunt = ssrshunt " " pid; next }
		bin == "ss-tunnel" && (index(cmdline, "/koolshare/ss/") || index(cmdline, "/var/run/") || argv0 == "/koolshare/bin/ss-tunnel") { sstunnel = sstunnel " " pid; next }
		bin == "chinadns-ng" && (index(cmdline, "/tmp/chinadns_ng") || index(cmdline, "/koolshare/ss/")) { chng = chng " " pid; next }
		bin == "smartdns" && (index(cmdline, "/tmp/smartdns_fancyss") || index(cmdline, "/tmp/smartdns_airport_sidecar_") || index(cmdline, "/tmp/fss_airport_bootstrap.") || index(cmdline, "/koolshare/ss/")) { sdns = sdns " " pid; next }
		bin == "haveged" && argv0 == "/koolshare/bin/haveged" { haveged = haveged " " pid; next }
		bin == "socat" && args ~ /(2055|2056)/ { socat = socat " " pid; next }
		bin == "ipt2socks" && args ~ /(^|[ \t])3333([ \t]|$)/ && args ~ /(^|[ \t])23456([ \t]|$)/ { ipt2socks = ipt2socks " " pid; next }
		bin == "naive" && (index(cmdline, "/proc/self/fd/0") || index(cmdline, "/koolshare/ss/")) { naive = naive " " pid; next }
		bin == "tuic-client" && (index(cmdline, "/koolshare/ss/") || index(cmdline, "fss_shunt_sidecars") || index(cmdline, "fancyss-shunt-hot")) { tuic = tuic " " pid; next }
		bin == "anytls-zig" && (index(cmdline, "/tmp/anytls_pass") || index(cmdline, "/tmp/anytls_shunt.json") || index(cmdline, "127.0.0.1:23456") || index(cmdline, "fss_shunt_sidecars") || index(cmdline, "fancyss-shunt-hot")) { anytls = anytls " " pid; next }
		(bin == "obfs-local" || bin == "shunt-obfs") && (index(cmdline, "/var/run/obfs_local.pid") || index(cmdline, "fss_shunt_sidecars") || index(cmdline, "fancyss-shunt-hot")) { obfs = obfs " " pid; next }
		END {
			printf "p_v2ray=\"%s\"; p_xray=\"%s\"; p_rssredir=\"%s\"; p_ssrlocal=\"%s\"; p_ssrshunt=\"%s\"; p_sstunnel=\"%s\"; p_chng=\"%s\"; p_sdns=\"%s\"; p_haveged=\"%s\"; p_socat=\"%s\"; p_ipt2socks=\"%s\"; p_naive=\"%s\"; p_tuic=\"%s\"; p_anytls=\"%s\"; p_obfs=\"%s\"\n",
				v2ray, xray, rssredir, ssrlocal, ssrshunt, sstunnel, chng, sdns, haveged, socat, ipt2socks, naive, tuic, anytls, obfs
		}
	'
}

kill_process() {
	if [ -d /var/run/fancyss-shunt-hot ]; then
		sh /koolshare/scripts/ss_shunt_hot_reload.sh clear || echo_date "清理动态出站辅助进程时遇到错误，继续关闭代理。"
	fi
	if type fss_shunt_stop_protocol_sidecars >/dev/null 2>&1; then
		fss_shunt_stop_protocol_sidecars
	fi

	# Single ps w snapshot filtered by exact executable name and fancyss-owned config/marker.
	local p_v2ray="" p_xray="" p_rssredir="" p_ssrlocal="" p_ssrshunt="" p_sstunnel=""
	local p_chng="" p_sdns="" p_haveged="" p_socat="" p_ipt2socks="" p_naive="" p_tuic="" p_anytls="" p_obfs=""
	eval "$(fss_collect_managed_pids)"

	if [ -n "${p_v2ray# }" ]; then
		echo_date "关闭V2Ray进程..."
		fss_stop_managed_pids "v2ray" 1 ${p_v2ray}
	fi
	if [ -n "${p_xray# }" ]; then
		echo_date "关闭xray进程..."
		if [ -d "/koolshare/perp/xray" ];then
			perpctl d xray >/dev/null 2>&1
			rm -rf /koolshare/perp/xray >/dev/null 2>&1
		fi
		fss_stop_managed_pids "xray" 1 ${p_xray}
	fi
	if [ -n "${p_rssredir# }" ]; then
		echo_date "关闭ssr-redir进程..."
		fss_stop_managed_pids "rss-redir" 0 ${p_rssredir}
	fi
	if [ -n "${p_ssrlocal# }" ]; then
		echo_date "关闭ssr-local进程:23456端口..."
		fss_stop_managed_pids "rss-local" 0 ${p_ssrlocal}
	fi
	if [ -n "${p_ssrshunt# }" ]; then
		echo_date "关闭rss-local分流旁路进程..."
		fss_stop_managed_pids "rss-local" 0 ${p_ssrshunt}
	fi
	if [ -n "${p_sstunnel# }" ]; then
		echo_date "关闭进程..."
		fss_stop_managed_pids "ss-tunnel" 0 ${p_sstunnel}
	fi
	if [ -n "${p_chng# }" ]; then
		echo_date "关闭chinadns-ng进程..."
		if [ -d "/koolshare/perp/chinadns-ng" ];then
			perpctl d chinadns-ng >/dev/null 2>&1
			rm -rf /koolshare/perp/chinadns-ng >/dev/null 2>&1
		fi
		fss_stop_managed_pids "chinadns-ng" 1 ${p_chng}
	fi
	if [ -n "${p_sdns# }" ]; then
		echo_date "关闭smartdns进程..."
		fss_stop_managed_pids "smartdns" 0 ${p_sdns}
	fi
	if [ -n "${p_haveged# }" ]; then
		echo_date "关闭haveged进程..."
		fss_stop_managed_pids "haveged" 1 ${p_haveged}
	fi
	if [ -n "${p_socat# }" ]; then
		echo_date "关闭socat进程..."
		fss_stop_managed_pids "socat" 1 ${p_socat}
	fi
	if [ -n "${p_ipt2socks# }" ]; then
		echo_date "关闭ipt2socks进程..."
		fss_stop_managed_pids "ipt2socks" 0 ${p_ipt2socks}
	fi
	if [ -n "${p_naive# }" ]; then
		echo_date "关闭naive进程..."
		fss_stop_managed_pids "naive" 0 ${p_naive}
	fi
	if [ -n "${p_tuic# }" ]; then
		echo_date "关闭tuic-client进程..."
		fss_stop_managed_pids "tuic-client" 0 ${p_tuic}
	fi
	if [ -n "${p_anytls# }" ]; then
		echo_date "关闭anytls-zig进程..."
		fss_stop_managed_pids "anytls-zig" 0 ${p_anytls}
	fi
	if [ -n "${p_obfs# }" ]; then
		echo_date "关闭obfs-local进程..."
		fss_stop_managed_pids "obfs-local shunt-obfs" 0 ${p_obfs}
	fi
	rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1
	
	# close tcp_fastopen
	fss_set_tfo 0
}

fss_runtime_uses_xray_client() {
	[ "${ss_basic_mode}" = "7" ] && return 0
	case "${ss_basic_type}" in
	0|3|4|5|8|10) return 0 ;;
	esac
	return 1
}

shunt_hot_restart_eligible() {
	[ "${FSS_FORCE_RESTART:-0}" != 1 ] || return 1
	[ -z "${fss_trial_node:-}" ] || return 1
	[ "${ss_basic_status}" = "1" ] || return 1
	if [ "${ss_basic_mode}" != "7" ]; then
		fss_base_load_current_node_env >/dev/null 2>&1 || true
	fi
	fss_runtime_uses_xray_client || return 1
	[ -x "/koolshare/scripts/ss_shunt_hot_reload.sh" ] || return 1
	[ -s "/koolshare/ss/xray.json" ] || return 1
	pidof xray >/dev/null 2>&1 || return 1
	return 0
}

shunt_configs_equivalent() {
	local old_file="$1"
	local new_file="$2"
	local jq_bin=""
	local old_norm=""
	local new_norm=""

	[ -s "${old_file}" ] || return 1
	[ -s "${new_file}" ] || return 1
	cmp -s "${old_file}" "${new_file}" && return 0
	if type fss_pick_jq_bin >/dev/null 2>&1; then
		jq_bin="$(fss_pick_jq_bin 2>/dev/null)"
	fi
	[ -n "${jq_bin}" ] || jq_bin="$(command -v jq 2>/dev/null)"
	if [ -n "${jq_bin}" ]; then
		"${jq_bin}" -en --slurpfile a "${old_file}" --slurpfile b "${new_file}" \
			'($a[0] | if (.outbounds | type) == "array" then .outbounds |= sort_by(.tag // "") else . end) == ($b[0] | if (.outbounds | type) == "array" then .outbounds |= sort_by(.tag // "") else . end)' >/dev/null 2>&1
		return $?
	fi
	return 1
}
# ================================= ss start ==============================

init_current_node_server_state() {
	normalize_server_resolv_mode
	clear_current_node_server_ip
	resolve_current_node_server_meta
	fss_require_base_dns >/dev/null 2>&1 || true
	fss_airport_dns_override_load

	ss_basic_server_orig="${CURRENT_NODE_SERVER_HOST}"
	ss_basic_server="${CURRENT_NODE_SERVER_HOST}"

	if [ -n "${CURRENT_NODE_SERVER_HOST}" ]; then
		case "${ss_basic_type}_${ss_basic_v2ray_use_json}_${ss_basic_xray_use_json}" in
		3_1_*|4_*_1)
			fss_set_current_node_field_plain server "${CURRENT_NODE_SERVER_HOST}"
			;;
		esac
	fi

	case "${CURRENT_NODE_SERVER_IS_IP}" in
	0|1)
		CURRENT_NODE_SERVER_RESOLVED_IP="${CURRENT_NODE_SERVER_HOST}"
		CURRENT_NODE_SERVER_RESOLVED_HOST="${CURRENT_NODE_SERVER_HOST}"
		;;
	esac

	return 0
}

resolv_server_ip() {
	init_current_node_server_state
	refresh_node_direct_domain_file

	if [ -z "${ss_basic_server_orig}" ]; then
		return 1
	fi

	case "${CURRENT_NODE_SERVER_IS_IP}" in
	0|1)
		echo_date "检测到你的$(__get_type_abbr_name)服务器已经是IP格式：${ss_basic_server_orig}，跳过解析... "
		return 0
		;;
	esac

	echo_date "检测到你的$(__get_type_abbr_name)服务器：【${ss_basic_server_orig}】不是ip格式！"
	echo_date "当前使用【动态解析】模式，保留域名写入配置，并交由DNS方案中的直连上游解析。"
	return 0
}

# create shadowsocks config file...
creat_ssr_json() {
	echo_date "创建$(__get_type_abbr_name)配置文件到${CONFIG_FILE}"

	cat >${CONFIG_FILE} <<-EOF
		{
		    "server":"${ss_basic_server}",
		    "server_port":${ss_basic_port},
		    "local_address":"127.0.0.1",
		    "local_port":23456,
		    "password":"${ss_basic_password}",
		    "timeout":600,
		    "protocol":"$ss_basic_rss_protocol",
		    "protocol_param":"$ss_basic_rss_protocol_param",
		    "obfs":"$ss_basic_rss_obfs",
		    "obfs_param":"$ss_basic_rss_obfs_param",
		    "method":"$ss_basic_method"
		}
	EOF
}

get_proxy_server_ip(){
	# 获取代理服务器ip地址
	# 在代理程序启动前获取，不一定是真实的代理服务器ip，比如中转节点
	if [ -n "${ss_real_server_ip}" ]; then
		return
	fi

	if [ -n "${CURRENT_NODE_SERVER_RESOLVED_IP}" ]; then
		local _ip_rc=2
		__valid_ip46 "${CURRENT_NODE_SERVER_RESOLVED_IP}"
		_ip_rc=$?
		if [ "${_ip_rc}" = "0" ]; then
			# ipv4
			ipset test chnroute ${CURRENT_NODE_SERVER_RESOLVED_IP} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# ss服务器是国外IP
				ss_real_server_ip="${CURRENT_NODE_SERVER_RESOLVED_IP}"
				echo_date "检测到节点服务器的ip地址为：${CURRENT_NODE_SERVER_RESOLVED_IP}，是国外IP"
			else
				# ss服务器是国内ip （可能用了国内中转）
				ss_real_server_ip=""
				echo_date "检测到代理服务器的ip地址为：${CURRENT_NODE_SERVER_RESOLVED_IP}，是国内IP，可能是国内中转节点！"
			fi
		elif [ "${_ip_rc}" = "1" ]; then
			# ipv6
			ipset test chnroute6 ${CURRENT_NODE_SERVER_RESOLVED_IP} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# ss服务器是国外IP
				ss_real_server_ip="${CURRENT_NODE_SERVER_RESOLVED_IP}"
				echo_date "检测到节点服务器的ip地址为：${CURRENT_NODE_SERVER_RESOLVED_IP}，是国外IP"
			else
				# ss服务器是国内ip （可能用了国内中转）
				ss_real_server_ip=""
				echo_date "检测到代理服务器的ip地址为：${CURRENT_NODE_SERVER_RESOLVED_IP}，是国内IP，可能是国内中转节点！"
			fi
		else
			# 不是ip
			ss_real_server_ip=""
		fi
	else
		# ss服务器可能是域名且没有正确解析
		ss_real_server_ip=""
	fi
}

start_ssr_local() {
	if [ -n "$(ps|grep rss-local|grep 23456)" ];then
		return
	fi

	echo_date "开启ssr-local，提供socks5代理端口：23456"
	run_bg rss-local -b 127.0.0.1 -l 23456 -c ${CONFIG_FILE} -u -f /var/run/ssrlocal.pid
	fss_wait_service --bin rss-local --port 23456 --proto tcp --pidfile /var/run/ssrlocal.pid --verbose
}

start_dns_x(){
	# odhcp6c can publish the lease after the IPv4 WAN startup notification.
	fss_wan_refresh
	fss_require_base_dns >/dev/null 2>&1 || true
	set_default "ss_basic_dns_plan" "1"
	set_default "ss_basic_dns_serverx" "0"
	local runtime_mode="$(get_runtime_proxy_mode)"
	local dns_plan_runtime="${ss_basic_dns_plan}"
	local special_smartdns_label=""
	local special_dns_hint=""
	if [ "${AIRPORT_DNS_CURRENT_MATCHED}" = "1" ] && [ "${AIRPORT_DNS_PREFERRED_PLAN}" = "smartdns" ];then
		if [ "${ss_basic_dns_plan}" = "2" ]; then
			special_dns_hint="ℹ️检测到机场【${AIRPORT_DNS_AIRPORT_LABEL:-${AIRPORT_DNS_AIRPORT_IDENTITY}}】需要专属节点DNS，当前使用smartdns方案。"
		fi
	else
		special_smartdns_label="$(fss_airport_special_active_labels_by_plan "smartdns" 2>/dev/null)"
		if [ -n "${special_smartdns_label}" ] && [ "${ss_basic_dns_plan}" = "2" ];then
			special_dns_hint="ℹ️检测到机场【${special_smartdns_label}】需要专属节点DNS，当前已使用smartdns方案。"
		fi
	fi
	[ -n "${special_dns_hint}" ] && echo_date "${special_dns_hint}"
	fss_report_airport_dns_domain_conflicts || true
	if ! proxy_core_supports_udp;then
		local trust_udp_fallback=""
		local n=""
		local udp_dns_skip_reason="$(proxy_core_udp_unsupported_name) 不支持 UDP 代理"
		if [ "${dns_plan_runtime}" = "1" ];then
			for n in 1 2 3
			do
				if [ "$(eval echo \$ss_basic_chng_trust_dns_${n}_chk)" = "1" ] && [ "$(get_dns_selected_net trust "${n}")" = "udp" ];then
					trust_udp_fallback="1"
				fi
			done
			if [ -n "${trust_udp_fallback}" ];then
				echo_date "⚠️检测到 ${udp_dns_skip_reason}，chinadns-ng 的可信 UDP DNS 将不会写入运行配置。"
			fi
		elif [ "${dns_plan_runtime}" = "2" ];then
			if smartdns_gfw_has_udp_based_dns 2>/dev/null;then
				echo_date "⚠️检测到 ${udp_dns_skip_reason}，smartdns gfw 组中的 UDP/H3/DoQ DNS 将不会写入运行配置。"
			fi
		fi
	fi
	if [ "${dns_plan_runtime}" == "1" ];then
		# DNS分流模式和iptables分流需要匹配，不然效果不好，这里需要检测用户当前代理模式和当前DNS模式
		if [ "${runtime_mode}" == "1" ];then
			if [ "${ss_basic_chng}" == "2" ];then
				echo_date "⚠️警告：当前代理模式GFW黑名单与当前DNS模式：[国外优先]不匹配！"
				echo_date "🔁建议使用：[国内优先/智能判断]，本次自动将当前DNS模式改为：[国内优先]！"
				ss_basic_chng="1"
				dbus set ss_basic_chng="1"
			fi
		elif [ "${runtime_mode}" == "2" -o "${runtime_mode}" == "3" ];then
			if [ "${ss_basic_chng}" == "1" ];then
				echo_date "⚠️警告：当前代理模式与当前DNS模式：[国内优先]不匹配！"
				echo_date "🔁建议使用：[国外优先/智能判断]，本次自动将当前DNS模式改为：[国外优先]！"
				ss_basic_chng="2"
				dbus set ss_basic_chng="2"
			fi
		fi
	
		fss_require_dns_chinadns || return 1
		start_chinadns_ng || return $?
		rm -f "${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}" 2>/dev/null || true
	elif [ "${dns_plan_runtime}" == "2" ];then
		# DNS分流模式和iptables分流需要匹配，不然效果不好，这里需要检测用户当前代理模式和当前DNS模式
		if [ "${runtime_mode}" == "1" ];then
			if [ "${ss_basic_smrt}" == "2" ];then
				echo_date "⚠️警告：当前代理模式GFW黑名单与当前DNS模式：[国外优先]不匹配！"
				echo_date "🔁建议使用：[国内优先/智能判断]，本次自动将当前DNS模式改为：[国内优先]！"
				ss_basic_smrt="1"
				dbus set ss_basic_smrt="1"
			fi
		elif [ "${runtime_mode}" == "2" -o "${runtime_mode}" == "3" ];then
			if [ "${ss_basic_smrt}" == "1" ];then
				echo_date "⚠️警告：当前代理模式与当前DNS模式：[国内优先]不匹配！"
				echo_date "🔁建议使用：[国外优先/智能判断]，本次自动将当前DNS模式改为：[国外优先]！"
				ss_basic_smrt="2"
				dbus set ss_basic_smrt="2"
			fi
		fi
	
		fss_require_dns_smartdns || return 1
		echo_date "start smartdns"
		start_smartdns "${ss_basic_smrt}" "$1" || return $?
		rm -f "${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}" 2>/dev/null || true
	fi
}

FSS_DNS_SMARTDNS_LOADED="0"
FSS_DNS_CHINADNS_LOADED="0"
FSS_IPTABLES_LOADED="0"

fss_require_dns_smartdns() {
	[ "${FSS_DNS_SMARTDNS_LOADED}" = "1" ] && return 0
	. /koolshare/scripts/ss_dns_smartdns.sh || return 1
	FSS_DNS_SMARTDNS_LOADED="1"
}

fss_require_dns_chinadns() {
	[ "${FSS_DNS_CHINADNS_LOADED}" = "1" ] && return 0
	. /koolshare/scripts/ss_dns_chinadns.sh || return 1
	FSS_DNS_CHINADNS_LOADED="1"
}

fss_require_iptables() {
	[ "${FSS_IPTABLES_LOADED}" = "1" ] && return 0
	. /koolshare/scripts/ss_iptables.sh || return 1
	FSS_IPTABLES_LOADED="1"
}

generate_runtime_hosts_file() {
	local outfile="${1:-/tmp/etc/fss_hosts}"
	local tmpfile="${outfile}.$$"
	local seen_files="" f="" real_f="" dnsmasq_conf="" fsize=0

	[ -r /etc/dnsmasq.conf ] && dnsmasq_conf="/etc/dnsmasq.conf"
	[ -z "${dnsmasq_conf}" ] && [ -r /tmp/etc/dnsmasq.conf ] && dnsmasq_conf="/tmp/etc/dnsmasq.conf"

	{
		# 1. Primary Asus/Merlin hosts files (/etc -> /tmp/etc on Asuswrt)
		for f in /etc/hosts /tmp/etc/hosts /etc/hosts.dnsmasq /tmp/etc/hosts.dnsmasq; do
			[ -r "${f}" ] && [ -s "${f}" ] || continue
			real_f="$(readlink -f "${f}" 2>/dev/null || echo "${f}")"
			[ -n "${real_f}" ] || real_f="${f}"
			case "${seen_files}" in
			*"|${real_f}|"*) continue ;;
			esac
			seen_files="${seen_files}|${real_f}|"
			cat "${f}" 2>/dev/null
			echo ""
		done

		# 2. Extra addn-hosts files declared in /etc/dnsmasq.conf (skip oversized adblock lists > 256KB)
		if [ -n "${dnsmasq_conf}" ]; then
			while IFS= read -r f; do
				[ -n "${f}" ] && [ -r "${f}" ] && [ -s "${f}" ] || continue
				real_f="$(readlink -f "${f}" 2>/dev/null || echo "${f}")"
				[ -n "${real_f}" ] || real_f="${f}"
				case "${seen_files}" in
				*"|${real_f}|"*) continue ;;
				esac
				fsize="$(wc -c < "${real_f}" 2>/dev/null | awk '{print $1}')"
				[ -n "${fsize}" ] && [ "${fsize}" -gt 262144 ] 2>/dev/null && continue
				seen_files="${seen_files}|${real_f}|"
				cat "${real_f}" 2>/dev/null
				echo ""
			done <<-EOF
$(tr -d '\r' < "${dnsmasq_conf}" 2>/dev/null | awk -F '=' '/^[ \t]*addn-hosts=/ { sub(/[ \t]*#.*$/, "", $2); sub(/^[ \t]+/, "", $2); sub(/[ \t]+$/, "", $2); if ($2 != "") print $2 }')
			EOF

			# 3. Single-IP address=/domain[/domain2...]/ip entries in /etc/dnsmasq.conf (e.g. findasus.local)
			tr -d '\r' < "${dnsmasq_conf}" 2>/dev/null | awk '
				/^[ \t]*address=\// {
					line = $0
					sub(/^[ \t]*address=\//, "", line)
					sub(/[ \t]*#.*$/, "", line)
					n = split(line, parts, "/")
					if (n < 2) next
					ip = parts[n]
					gsub(/^[ \t]+|[ \t]+$/, "", ip)
					if (ip == "" || ip == "#" || ip == "0.0.0.0" || ip == "::") next
					if (ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || (index(ip, ":") > 0 && ip ~ /^[0-9a-fA-F:]+$/)) {
						for (i = 1; i < n; i++) {
							dom = parts[i]
							gsub(/^[ \t]+|[ \t]+$/, "", dom)
							sub(/^\.+/, "", dom)
							sub(/\.+$/, "", dom)
							if (dom != "") print ip, dom
						}
					}
				}
			'
		fi
	} | tr -d '\r' | awk '
		{
			sub(/#.*$/, "")
			if (NF < 2) next
			ip = $1
			if (!(ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || (index(ip, ":") > 0 && ip ~ /^[0-9a-fA-F:]+$/))) next
			if (ip == "0.0.0.0" || ip == "::") next
			out = ""
			for (i = 2; i <= NF; i++) {
				h = $i
				sub(/\.+$/, "", h)
				if (h == "") continue
				key = ip " " tolower(h)
				if (!(key in seen)) {
					seen[key] = 1
					out = (out == "" ? h : out " " h)
				}
			}
			if (out != "") print ip, out
		}
	' > "${tmpfile}"
	mv -f "${tmpfile}" "${outfile}" 2>/dev/null || rm -f "${tmpfile}"
}

dns_stop_daemon_graceful() {
	local _ds_bin="$1" _ds_port="$2" _ds_i=0
	if [ "${_ds_bin}" = "chinadns-ng" ] && [ -d "/koolshare/perp/chinadns-ng" ]; then
		perpctl d chinadns-ng >/dev/null 2>&1 || true
		rm -rf /koolshare/perp/chinadns-ng >/dev/null 2>&1 || true
	fi
	fss_stop_proc_graceful "${_ds_bin}" 3500 3000
	if [ -n "${_ds_port}" ] && type fss_named_listener >/dev/null 2>&1; then
		_ds_i=0
		while fss_named_listener udp "${_ds_port}" "${_ds_bin}" >/dev/null 2>&1 && [ "${_ds_i}" -lt 20 ]; do
			usleep 50000 2>/dev/null || sleep 1
			_ds_i=$((_ds_i + 1))
		done
	fi
}

dns_launch_daemon() {
	local _dl_bin="$1" _dl_conf="$2"
	if [ "${_dl_bin}" = "smartdns" ]; then
		run_bg smartdns -c "${_dl_conf}"
		# smartdns daemonizes by default; parent exits after forking the worker.
		FSS_WAIT_PID=""
	else
		env -i PATH=${PATH} chinadns-ng -C "${_dl_conf}" </dev/null >/dev/null 2>&1 &
		FSS_WAIT_PID=$!
	fi
}

dns_wait_daemon_ready() {
	local _dw_bin="$1" _dw_port="$2" _dw_pid="${FSS_WAIT_PID:-}"
	FSS_WAIT_PID=""
	set -- wait --bin "${_dw_bin}" --port "${_dw_port}" --proto udp --timeout-ms 7500
	[ -n "${_dw_pid}" ] && set -- "$@" --pid "${_dw_pid}"
	/koolshare/bin/proc-tool "$@" >/dev/null 2>&1 || return $?
	set -- wait --bin "${_dw_bin}" --port "${_dw_port}" --proto tcp --timeout-ms 7500
	[ -n "${_dw_pid}" ] && set -- "$@" --pid "${_dw_pid}"
	/koolshare/bin/proc-tool "$@" >/dev/null 2>&1
}

# Same-plan DNS hot-reload for chinadns-ng (plan=1) or smartdns (plan=2).
# Stages and validates new configuration before stopping the live daemon;
# on startup failure, automatically restores the previous config and restarts it.
# Return codes match apply_planned_scopes: 0=ok, 1=failed+restored, 2=rollback-failed.
reload_dns_runtime() {
	set_default "ss_basic_dns_plan" "1"
	set_default "ss_basic_dns_serverx" "0"
	local _rdns_plan="${ss_basic_dns_plan}"
	local _rdns_mode="$(get_runtime_proxy_mode)"
	local _rdns_bin="chinadns-ng" _rdns_conf="/tmp/chinadns_ng.conf" _rdns_port="7913"
	local _rdns_next="" _rdns_bak="" _rdns_airport="" _rdns_dm_pids=""
	if [ "${_rdns_plan}" = "2" ]; then
		_rdns_bin="smartdns"
		_rdns_conf="/tmp/smartdns_fancyss.conf"
	fi
	[ "${ss_basic_dns_serverx}" = "1" ] && _rdns_port="53"
	_rdns_next="${_rdns_conf}.hotnext.$$"
	_rdns_bak="${_rdns_conf}.hotbak.$$"

	local _rdns_nd_bak="" _rdns_live_dir=""
	fss_wan_refresh
	fss_require_base_dns || return 1
	_rdns_live_dir="$(fss_airport_runtime_dir)"
	_rdns_nd_bak="${_rdns_live_dir}/.fss_rdns_ndbak.$$"
	fss_snapshot_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" >/dev/null 2>&1 || true
	fss_airport_dns_override_load >/dev/null 2>&1 || true
	fss_report_airport_dns_domain_conflicts || true
	ensure_runtime_base_rules || {
		fss_publish_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" "" >/dev/null 2>&1 || true
		rm -rf "${_rdns_nd_bak}"
		return 1
	}
	if [ -z "${INTERNET6:-}" ]; then
		INTERNET6="$(dbus get ss_basic_internet6_flag 2>/dev/null)"
		[ -n "${INTERNET6}" ] || check_internet6_pre >/dev/null 2>&1 || true
	fi
	sync_dns_ipv6_policy

	# Keep DNS routing mode aligned with active proxy mode (same rule as start_dns_x).
	if [ "${_rdns_plan}" = "1" ]; then
		set_default "ss_basic_chng" "3"
		if [ "${_rdns_mode}" = "1" ] && [ "${ss_basic_chng}" = "2" ]; then
			echo_date "⚠️警告：当前代理模式GFW黑名单与当前DNS模式：[国外优先]不匹配！"
			echo_date "🔁自动将当前DNS模式改为：[国内优先]！"
			ss_basic_chng="1"
			dbus set ss_basic_chng="1"
		elif [ "${_rdns_mode}" = "2" -o "${_rdns_mode}" = "3" ] && [ "${ss_basic_chng}" = "1" ]; then
			echo_date "⚠️警告：当前代理模式与当前DNS模式：[国内优先]不匹配！"
			echo_date "🔁自动将当前DNS模式改为：[国外优先]！"
			ss_basic_chng="2"
			dbus set ss_basic_chng="2"
		fi
	elif [ "${_rdns_plan}" = "2" ]; then
		set_default "ss_basic_smrt" "3"
		if [ "${_rdns_mode}" = "1" ] && [ "${ss_basic_smrt}" = "2" ]; then
			echo_date "⚠️警告：当前代理模式GFW黑名单与当前DNS模式：[国外优先]不匹配！"
			echo_date "🔁自动将当前DNS模式改为：[国内优先]！"
			ss_basic_smrt="1"
			dbus set ss_basic_smrt="1"
		elif [ "${_rdns_mode}" = "2" -o "${_rdns_mode}" = "3" ] && [ "${ss_basic_smrt}" = "1" ]; then
			echo_date "⚠️警告：当前代理模式与当前DNS模式：[国内优先]不匹配！"
			echo_date "🔁自动将当前DNS模式改为：[国外优先]！"
			ss_basic_smrt="2"
			dbus set ss_basic_smrt="2"
		fi
	else
		fss_publish_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" "" >/dev/null 2>&1 || true
		rm -rf "${_rdns_nd_bak}"
		return 1
	fi

	# Stage new configuration while the existing resolver is still serving.
	if [ -r "${_rdns_conf}" ]; then
		cp -f "${_rdns_conf}" "${_rdns_bak}" 2>/dev/null || {
			fss_publish_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" "" >/dev/null 2>&1 || true
			rm -rf "${_rdns_nd_bak}"
			return 1
		}
	fi
	if [ "${_rdns_plan}" = "2" ]; then
		fss_require_dns_smartdns || {
			fss_publish_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" "" >/dev/null 2>&1 || true
			rm -rf "${_rdns_bak}" "${_rdns_nd_bak}"
			return 1
		}
		if [ "${AIRPORT_DNS_ACTIVE}" = "1" ]; then
			_rdns_airport="$(smartdns_prepare_airport_servers)" || {
				fss_publish_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" "" >/dev/null 2>&1 || true
				rm -rf "${_rdns_next}" "${_rdns_bak}" "${_rdns_nd_bak}"
				: > "${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}" 2>/dev/null || true
				echo_date "⚠️ 专属 DNS 引导失败，已保留原 smartdns 运行。"
				return 1
			}
		fi
		smartdns_load_cache_cfg "${ss_basic_smrt}"
		if ! smartdns_generate_runtime_conf "${_rdns_next}" "${ss_basic_smrt}" "${_rdns_airport}" || [ ! -s "${_rdns_next}" ]; then
			fss_publish_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" "" >/dev/null 2>&1 || true
			rm -rf "${_rdns_next}" "${_rdns_bak}" "${_rdns_nd_bak}"
			: > "${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}" 2>/dev/null || true
			echo_date "⚠️ 生成 smartdns 配置失败，已保留原 smartdns 运行。"
			return 1
		fi
	else
		fss_require_dns_chinadns || return 1
		if ! chinadns_generate_runtime_conf "${_rdns_next}" || [ ! -s "${_rdns_next}" ]; then
			fss_publish_node_direct_runtime "${_rdns_nd_bak}" "${_rdns_live_dir}" "" >/dev/null 2>&1 || true
			rm -rf "${_rdns_next}" "${_rdns_bak}" "${_rdns_nd_bak}"
			: > "${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}" 2>/dev/null || true
			echo_date "⚠️ 生成 chinadns-ng 配置失败，已保留原 chinadns-ng 运行。"
			return 1
		fi
	fi
	rm -rf "${_rdns_nd_bak}"

	# Stop old resolver gracefully, swap config, clear stale DNS caches & dynamic gfwlist ipsets.
	dns_stop_daemon_graceful "${_rdns_bin}" "${_rdns_port}"
	if ! mv -f "${_rdns_next}" "${_rdns_conf}"; then
		rm -f "${_rdns_next}"
		if [ -s "${_rdns_bak}" ]; then
			mv -f "${_rdns_bak}" "${_rdns_conf}" 2>/dev/null || true
			dns_launch_daemon "${_rdns_bin}" "${_rdns_conf}"
			dns_wait_daemon_ready "${_rdns_bin}" "${_rdns_port}" && return 1 || return 2
		fi
		return 2
	fi

	if [ "${_rdns_plan}" = "2" ]; then
		rm -f /tmp/smartdns_[0-9]*.cache /tmp/smartdns_audit.txt /tmp/smartdns_snapshot.cache /tmp/smartdns_log.txt >/dev/null 2>&1 || true
	else
		rm -f /tmp/chinadns_cache.db /tmp/chinadns@cache.db /tmp/chinadns_verdict_cache.db /tmp/chinadns@verdict-cache.db /tmp/chinadns_log.txt >/dev/null 2>&1 || true
	fi
	ipset flush gfwlist >/dev/null 2>&1 || true
	ipset flush gfwlist6 >/dev/null 2>&1 || true

	dns_launch_daemon "${_rdns_bin}" "${_rdns_conf}"
	if dns_wait_daemon_ready "${_rdns_bin}" "${_rdns_port}"; then
		rm -f "${_rdns_bak}"
		if [ "${_rdns_port}" != "53" ]; then
			_rdns_dm_pids=$(pidof dnsmasq 2>/dev/null || true)
			[ -z "${_rdns_dm_pids}" ] || kill -HUP ${_rdns_dm_pids} >/dev/null 2>&1 || true
		fi
		echo_date "✅ 局部应用：${_rdns_bin} 热重载完成（UDP:${_rdns_port}，代理主进程未重启）。"
		return 0
	fi

	# Rollback: restore previous config and restart the original resolver.
	echo_date "⚠️ 局部应用：新 ${_rdns_bin} 配置启动失败，正在自动回滚至原运行配置..."
	dns_stop_daemon_graceful "${_rdns_bin}" "${_rdns_port}"
	if [ -s "${_rdns_bak}" ] && mv -f "${_rdns_bak}" "${_rdns_conf}"; then
		dns_launch_daemon "${_rdns_bin}" "${_rdns_conf}"
		if dns_wait_daemon_ready "${_rdns_bin}" "${_rdns_port}"; then
			echo_date "✅ 已自动回滚并恢复原 ${_rdns_bin} 运行配置。"
			return 1
		fi
	fi
	rm -f "${_rdns_bak}"
	echo_date "❌ 自动回滚恢复 ${_rdns_bin} 失败，请重启插件！"
	return 2
}

parse_dns_addr_port(){
	local dns_raw="$1"
	local default_port="${2:-53}"
	local addr=""
	local port="${default_port}"
	local explicit_port="0"

	case "${dns_raw}" in
	*#*)
		addr="${dns_raw%#*}"
		port="${dns_raw##*#}"
		explicit_port="1"
		;;
	\[*\]:*)
		addr="${dns_raw%\]:*}"
		addr="${addr#\[}"
		port="${dns_raw##*\]:}"
		explicit_port="1"
		;;
	*)
		if echo "${dns_raw}" | grep -Eq '^([0-9]{1,3}[.]){3}[0-9]{1,3}:[0-9]+$'; then
			addr="${dns_raw%:*}"
			port="${dns_raw##*:}"
			explicit_port="1"
		else
			addr="${dns_raw}"
		fi
		;;
	esac

	addr="${addr#\[}"
	addr="${addr%\]}"
	printf '%s\n%s\n%s\n' "${addr}" "${port}" "${explicit_port}"
}

format_dns_endpoint(){
	local dns_raw="$1"
	local default_port="${2:-53}"
	local addr port explicit_port

	{
		read -r addr
		read -r port
		read -r explicit_port
	} <<-EOF
	$(parse_dns_addr_port "${dns_raw}" "${default_port}")
	EOF

	__valid_ip46 "${addr}"
	case "$?" in
	0)
		[ "${explicit_port}" = "1" ] && echo "${addr}#${port}" || echo "${addr}"
		;;
	1)
		[ "${explicit_port}" = "1" ] && echo "${addr}#${port}" || echo "${addr}"
		;;
	*)
		echo "${dns_raw}"
		;;
	esac
}

is_domain(){
	[ -n "$1" ] || return 1
	__valid_ip46 "$1" >/dev/null 2>&1
	case "$?" in
	0|1)
		return 1
		;;
	esac
	echo $1 | awk 'BEGIN {regex = "^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$"} $0 ~ regex { print }'
}

get_proxy_type(){
	case "$1" in
	udp|tcp|dot)
		echo "socks5"
		;;
	esac
}

get_dns_selected_net(){
	local type="$1"
	local numb="$2"
	eval echo \$ss_basic_chng_${type}_net_${numb}_typ
}

get_dns_effective_net(){
	local type="$1"
	local numb="$2"
	local net="$(get_dns_selected_net "${type}" "${numb}")"
	echo "${net}"
}

add_white_black() {
	# 白名单： 
	# 1. ignlist	 (ipv4 + ipv6保留地址, host地址如: router.asuscomm.com)
	# 2. chnlist	 (大陆域名，由网络整理，由fancyss更新推送)
	# 3. chnlist_ext (大陆域名-扩展，由fancyss整理 + 推送)
	# 4. chnroute   （ip/cidr, ，由网络整理，由fancyss更新推送）
	# 4. white_list （doamin, user define）
	# 5. white_list （ip/cidr, user define）
	
	# 黑名单： 
	# 1. gfwlist	 (被墙域名，来自网络整理，由fancyss更新推送)
	# 2. gfwlist_ext (被墙名单-扩展：包括ip、域名，由fancyss更新推送)
	# 3. black_list （doamin, user define）
	# 4. black_list （ip/cidr, user define）
	#
	# 黑名单-机内
	# 1. router		 (在nat output中单独处理，控制机内走tcp代理的名单)
	# ----------------------------------------------------------------------
	# 1.  gfw黑名单模式 ：
	#     构想：{gfwlist}走代理，其他走直连
	#     加黑：{gfwlist,black_list}走代理，其他走直连
	#     加白：{white_list}走直连，{gfwlist,black_list}走代理，其他走直连（white black冲突的话，以white为优先）
	#           {white_list}需要在{gfwlist}之前，不然不能达到{white_list}不走代理的目的
	#	  问题：{ignlist}理论上不需要处理，但是{gfwlist,black_list}是有可能解析到127.0.0.1的，会导致出问题，所以还是需要处理下：
	#     修正：{ignlist,white_list}走直连，{gfwlist,black_list}走代理，其他走直连
	#      DNS：{white_list domain}走chinadns-ng dnl组1解析，添加解析到ipset：white_list，{white_list ip}直接加入到ipset：white_list
	#           {black_list domain}走chinadns-ng dnl组2解析，添加解析到ipset：black_list，{black_list ip}直接加入到ipset：black_list
	#
	# 2.  大陆白名单模式（白名单优先模式，fancyss一直采用的方式）：
	#     构想：{ignlist,chnlist,chnroute}走直连，其余走代理
	#           先匹配白名单不走代理，再匹配黑名单走代理，目的先保证国内访问正常，再去翻墙。
	#			但是如果某个域名的三级域名aaa.gfw.com被墙，二级域名gfw.com没有被墙
	#			此时，gfw.com和aaa.gfw.com都会被{chnlist}匹配到，如果在iptables中，使用白名单优先模式，则都会走直连。
	#     设计：{black_list}走代理，{ignlist,chnlist,chnroute,white_list}走直连，其余走代理
	#	  问题：{ignlist}理论上在{black_list}之后，但是{black_list}是有可能解析到127.0.0.1，导致出问题，所以还是需要处理下：
	#     修正：{ignlist}走直连，{black_list}走代理，{chnlist,chnroute,white_list}走直连，其余走代理
	#           1. 修正后：如果不存在black_list，则与原设计一样
	#           2. 修正后：如果不存在black_list和white_list，则与原构想一样
	#
	# 3.  大陆白名单模式（黑名单优先模式，ss-tproxy采用的方式）：
	#     构想：{gfwlist}走代理，{ignlist,chnlist,chnroute}走直连，其余走代理
	#           目的保证走代理的域名，比如aaa.gfw.com被墙，但是gfw.com没有被墙
	#           此时aaa.gfw.com被{gfwlist}匹配后顺利走代理，gfw.com被{chnlist}匹配后不走代理
	#     设计：{gfwlist,black_list}走代理，{ignlist,chnlist,chnroute,white_list}走直连，其余走代理
	#	  问题：{ignlist}理论上在{gfwlist}之后，但是{gfwlist}是有可能解析到127.0.0.1，导致出问题，所以还是需要处理下：
	#     修正：{ignlist}走直连，{gfwlist,black_list}走代理，{chnlist,chnroute,white_list}走直连，其余走代理
	#
	#     大陆白名单模式总结：
	# 2   修正：{ignlist}走直连，{black_list}走代理，{chnlist,chnroute,white_list}走直连，其余走代理
	# 3   修正：{ignlist}走直连，{gfwlist,black_list}走代理，{chnlist,chnroute,white_list}走直连，其余走代理
	# 			修正两者差别仅仅在于3.1黑名单模式优先情况下多了gfwlist的一次匹配
	# 			但是如果某个{white_list}域名存在于{gfwlist}中，则会导致用户白名单失效
	#			而2.1白名单优先情况下不存在此问题，所以2.1效果最好
	# 			
	# 2.1 最终：SHADOWSOCKS链: 访问控制 ──┬─── SHADOWSOCKS_CHN链: {ignlist}走直连，{black_list}走代理，{chnlist,chnroute,white_list}走直连，其余走代理
	# 			                          ├─── SHADOWSOCKS_GFW链: {ignlist,white_list}走直连，{gfwlist,black_list}走代理，其他走直连
	#									  └─── SHADOWSOCKS_GLO链: {ignlist}走直连，其他走代理
	#
	# 			稍作调整，可以把{ignlist}全部调到前面
	#
	# 2.1 最终：SHADOWSOCKS链: {ignlist} -访问控制 ──┬─── SHADOWSOCKS_CHN链: {black_list}走代理，{chnlist,chnroute,white_list}走直连，其余走代理
	# 			                          			 ├─── SHADOWSOCKS_GFW链: {white_list}走直连，{gfwlist,black_list}走代理，其他走直连
	#									  			 ├─── SHADOWSOCKS_GLO链: {white_list}走直连，其他走代理
	#									  			 └─── SHADOWSOCKS_HOM链: {black_list}走代理，{gfwlist,white_list}走直连，其他走代理
	# 			
	# note-1：大陆白名单模式时，{black_list domain}走chinadns-ng dnl组1解析，{black_list ip}直接加入到ipset，{white_list domain}走chinadns-ng dnl组2解析
	# 4.  全局模式：{ignlist}走直连，其他走代理
	# ----------------------------------------------------------------------
	#
	# 回国模式：
	# 在国外访问大陆网站时，可能会出现ip区域限制等问题，导致无法正常使用大陆网络服务
	# 此时可以使用"回国模式"，通过代理回到国内，摆脱ip区域限制等问题，原理与翻墙类似
	# 1. 回国模式1 ：{black_list}走代理，{gfwlist,white_list}走直连，其他走代理
	#    {gfwlist,white_list}用国外当地DNS解析，其他走可信DNS解析（为了cdn）
	#	 {black_list}  dln1  可信DNS
	#	 {white_list}  dln2  本地DNS
	#	 {gfwlist} 	   gfw   本地DNS
	#	 default tag   chn   可信DNS
	# 2. 回国模式2 ：{white_list}走直连，{chnlist,black_list}走代理，其他走直连
	#    {chnlist,black_list}可信度DNS解析（为了cdn），其余用国外当地DNS解析
	#	 {white_list}  dln1  本地DNS
	#	 {black_list}  dln2  可信DNS
	#	 {chnlist} 	   chn   可信DNS
	#	 default tag   gfw   本地DNS

	# remove 
	rm -rf /tmp/black_list.txt
	rm -rf /tmp/white_list.txt

	# export base rules from rules_ng2 geodata
	echo_date "通过geotool导出基础规则：chnlist|gfwlist|rotlist|block_list|chnroute|chnroute6"
	ensure_runtime_base_rules || { close_in_five flag; return 1; }
	
	# Batch all static router/ignlist/black_list/white_list ipset additions into a single ipset -R call.
	local ip_lan="0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 192.18.0.0/15 224.0.0.0/4 240.0.0.0/4 223.5.5.5 223.6.6.6 114.114.114.114 114.114.115.115 1.2.4.8 210.2.4.8 117.50.11.11 117.50.22.22 180.76.76.76 119.29.29.29"
	local node_white_ips="" node_white_domains=""
	if [ "$(fss_detect_storage_schema 2>/dev/null)" != "2" ]; then
		local _ssconf_servers=""
		_ssconf_servers=$(dbus list ssconf | awk -F '=' '/_server_/ && $NF != "" { if (!seen[$NF]++) print $NF }')
		node_white_ips=$(printf '%s\n' "${_ssconf_servers}" | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$')
		node_white_domains=$(printf '%s\n' "${_ssconf_servers}" | grep -Ev '^([0-9]{1,3}\.){3}[0-9]{1,3}$')
	fi
	local has_ipset6="0" restore_file="/tmp/fss_ipset_static.$$"
	if [ "${FSS_HAS_IPSET6:-}" = "1" ]; then
		has_ipset6="1"
	elif ipset list -t ignlist6 >/dev/null 2>&1; then
		has_ipset6="1"
	fi

	echo_date "应用ignlist与静态IP/CIDR黑白名单"
	{
		for ip in 8.8.8.8 8.8.4.4 1.1.1.1 9.9.9.9 9.9.9.10 9.9.9.11 149.112.112.112 149.112.112.11 149.112.112.10; do
			printf 'add router %s\n' "${ip}"
		done
		for ip in ${ip_lan}; do
			printf 'add ignlist %s\n' "${ip}"
		done
		if [ "${has_ipset6}" = "1" ]; then
			printf 'add ignlist6 ::1/128\n'
			printf 'add ignlist6 fe80::/10\n'
		fi
		if [ "${ss_basic_mode}" != "6" ]; then
			for ip in 149.154.0.0/16 91.108.4.0/22 91.108.56.0/24 109.239.140.0/24 67.198.55.0/24; do
				printf 'add black_list %s\n' "${ip}"
			done
		fi
		if [ -n "${ss_wan_black_ip}" ]; then
			printf '%s' "${ss_wan_black_ip}" | base64_decode | fss_emit_ipset_add_lines black_list black_list6 "${has_ipset6}"
		fi
		if [ -n "${ss_wan_white_ip}" ] || [ -n "${node_white_ips}" ]; then
			{
				[ -n "${ss_wan_white_ip}" ] && printf '%s\n' "${ss_wan_white_ip}" | base64_decode
				[ -n "${node_white_ips}" ] && printf '\n%s\n' "${node_white_ips}"
			} | fss_emit_ipset_add_lines white_list white_list6 "${has_ipset6}"
		fi
		printf 'COMMIT\n'
	} > "${restore_file}"
	if ! ipset -! -R < "${restore_file}" >/dev/null 2>&1; then
		# Fallback if any unexpected entry rejected batch restore
		local _cmd="" _set="" _entry="" _rest=""
		while read -r _cmd _set _entry _rest; do
			[ "${_cmd}" = "add" ] && [ -n "${_set}" ] && [ -n "${_entry}" ] && ipset -! add "${_set}" "${_entry}" >/dev/null 2>&1
		done < "${restore_file}"
	fi
	rm -f "${restore_file}" >/dev/null 2>&1

	# {black_list}, black domain
	local shunt_proxy_file=""
	echo_date "生成域名黑名单！"
	if [ "${ss_basic_mode}" = "7" ] && type fss_shunt_resolve_proxy_domain_file >/dev/null 2>&1; then
		fss_shunt_resolve_proxy_domain_file >/dev/null 2>&1 || true
		shunt_proxy_file="${FSS_SHUNT_PROXY_DOMAIN_FILE_RESULT}"
	elif [ "${ss_basic_mode}" = "7" ]; then
		shunt_proxy_file="$(fss_shunt_get_proxy_domain_file 2>/dev/null)"
	fi
	fss_write_black_domains "${shunt_proxy_file}" > /tmp/black_list.txt || return 1

	# {white_list}, white domain (single awk pass instead of per-domain is_domain fork loop)
	echo_date "生成域名白名单！"
	{
		[ -n "${ss_wan_white_domain}" ] && printf '%s' "${ss_wan_white_domain}" | base64_decode
		[ -n "${node_white_domains}" ] && printf '\n%s\n' "${node_white_domains}"
		printf '\napple.com\nmicrosoft.com\ndns.msftncsi.com\nworldtimeapi.org\n'
	} | awk '
		{
			sub(/\015$/, "")
			sub(/#.*/, "")
			for (i = 1; i <= NF; i++) {
				d = $i
				if (d ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || index(d, ":") > 0) continue
				if (d ~ /^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$/ && !seen[tolower(d)]++) {
					print d
				}
			}
		}
	' > /tmp/white_list.txt

	# {block_list} already exported by ensure_runtime_base_rules -> /tmp/block_list.txt
	[ -f /tmp/block_list.txt ] || : > /tmp/block_list.txt
}

create_dnsmasq_conf() {
	# 0. delete pre settings
	rm -rf /tmp/custom.conf
	rm -rf /jffs/configs/dnsmasq.d/custom.conf
	rm -rf /jffs/scripts/dnsmasq.postconf
	rm -rf /jffs/scripts/dnsmasq-sdn.postconf

	# 2. custom dnsmasq settings by user
	if [ -n "${ss_dnsmasq}" ]; then
		echo_date "添加自定义dnsmasq设置到/tmp/custom.conf"
		echo "${ss_dnsmasq}" | base64_decode | sort -u >>/tmp/custom.conf
	fi

	#ln_conf
	if [ -f /tmp/custom.conf ]; then
		#echo_date 创建域自定义dnsmasq配置文件软链接到/jffs/configs/dnsmasq.d/custom.conf
		ln -sf /tmp/custom.conf /jffs/configs/dnsmasq.d/custom.conf
	fi

	# echo_date 创建dnsmasq.postconf软连接到/jffs/scripts/文件夹.
	[ ! -L "/jffs/scripts/dnsmasq.postconf" ] && ln -sf /koolshare/ss/rules/dnsmasq.postconf /jffs/scripts/dnsmasq.postconf

	VLAN_NU=$(ifconfig | grep -E "^br"|grep -v "br0"|wc -l)
	if [ "${VLAN_NU}" -ge "1" ]; then
		ln -sf /koolshare/ss/rules/dnsmasq.postconf /jffs/scripts/dnsmasq-sdn.postconf
	fi
}

auto_start() {
	[ ! -L "/koolshare/init.d/S99shadowsocks.sh" ] && ln -sf /koolshare/ss/ssconfig.sh /koolshare/init.d/S99shadowsocks.sh
	[ ! -L "/koolshare/init.d/N99shadowsocks.sh" ] && ln -sf /koolshare/ss/ssconfig.sh /koolshare/init.d/N99shadowsocks.sh
}

start_ipt2socks() {
	echo_date "开启ipt2socks进程..."
	run_bg ipt2socks -p 23456 -l 3333 -b 0.0.0.0 -B :: -n 10000 -R
	fss_wait_service --bin ipt2socks --port 3333 --proto tcp --pid "$!" --verbose
}

start_ssr_redir() {
	start_ipt2socks

	# rss-local 提供 127.0.0.1:23456 的 TCP + UDP socks5，同时承接 ipt2socks 透明代理与本机探测
	start_ssr_local
}

get_function_switch() {
	case "$1" in
	1)
		echo "true"
		;;
	0 | *)
		echo "false"
		;;
	esac
}

write_ss_obfs_start_script() {
	local _script="$1"
	local _server="$2"
	local _port="$3"
	local _local_port="$4"
	local _obfs="$5"
	local _host="$6"
	local _obfs_arg="$7"

	[ -n "${_script}" ] || return 1
	[ -n "${_server}" ] || return 1
	[ -n "${_port}" ] || return 1
	[ -n "${_local_port}" ] || return 1
	[ -n "${_obfs}" ] || return 1
	cat > "${_script}" <<-EOF
		#!/bin/sh
		. /koolshare/scripts/ss_listeners.sh
		_server='${_server}'
		_port='${_port}'
		_local_port='${_local_port}'
		_obfs='${_obfs}'
		_host='${_host}'
		_obfs_arg='${_obfs_arg}'
		_match_running() {
			local _line=""
			_line="\$(ps w 2>/dev/null | awk -v s="\${_server}" -v p="\${_port}" -v lp="\${_local_port}" -v ob="\${_obfs}" -v h="\${_host}" '
				{
					if (\$5 != "obfs-local" && \$5 !~ /\/obfs-local\$/) next
					cmd = ""
					for (i = 5; i <= NF; i++) cmd = (cmd == "" ? \$i : cmd " " \$i)
					pad = " " cmd " "
					if (!index(pad, " -s " s " ")) next
					if (!index(pad, " -p " p " ")) next
					if (!index(pad, " -l " lp " ")) next
					if (!index(pad, " --obfs " ob " ")) next
					if (h != "") {
						if (!index(pad, " --obfs-host " h " ")) next
					} else {
						if (index(pad, " --obfs-host ")) next
					}
					print \$1; exit
				}
			')"
			[ -n "\${_line}" ]
		}
		if fss_named_listener tcp "\${_local_port}" obfs-local >/dev/null && _match_running; then
			exit 0
		fi
		command -v obfs-local >/dev/null 2>&1 || exit 1
		rm -f /var/run/obfs_local.pid >/dev/null 2>&1
		if [ -n "\${_host}" ]; then
			obfs-local -s "\${_server}" -p "\${_port}" -l "\${_local_port}" --obfs "\${_obfs}" --obfs-host "\${_host}" \${_obfs_arg} -f /var/run/obfs_local.pid >/dev/null 2>&1 &
		else
			obfs-local -s "\${_server}" -p "\${_port}" -l "\${_local_port}" --obfs "\${_obfs}" \${_obfs_arg} -f /var/run/obfs_local.pid >/dev/null 2>&1 &
		fi
		_i=20
		while [ \${_i} -gt 0 ]; do
			fss_named_listener tcp "\${_local_port}" obfs-local >/dev/null && exit 0
			usleep 100000 2>/dev/null || sleep 0.1 2>/dev/null || sleep 1
			_i=\$((\${_i} - 1))
		done
		exit 1
	EOF
	chmod 755 "${_script}"
}

stop_ss_obfs_helper() {
	local _pid="" _p_obfs="" _p_i=0
	if [ -s /var/run/obfs_local.pid ]; then
		IFS= read -r _pid </var/run/obfs_local.pid 2>/dev/null || true
		[ -n "${_pid}" ] && fss_stop_managed_pids "obfs-local shunt-obfs" 1 "${_pid}"
		rm -f /var/run/obfs_local.pid >/dev/null 2>&1
	fi
	if [ -n "${FSS_SINGLE_OBFS_PORT:-}" ] && type fss_named_listener >/dev/null 2>&1; then
		while fss_named_listener tcp "${FSS_SINGLE_OBFS_PORT}" obfs-local >/dev/null 2>&1 && [ "${_p_i}" -lt 20 ]; do
			usleep 50000 2>/dev/null || sleep 0.05 2>/dev/null || sleep 1
			_p_i=$((_p_i + 1))
		done
	fi
}

publish_ss_obfs_helper() {
	local _dst="/koolshare/ss/start-obfs.sh"
	if [ "${FSS_SINGLE_OBFS_NEED_START:-0}" != "1" ]; then
		rm -f "${_dst}" "${FSS_SINGLE_OBFS_STAGE:-}" >/dev/null 2>&1
		FSS_SINGLE_OBFS_STAGE=""
		return 0
	fi
	if [ -z "${FSS_SINGLE_OBFS_STAGE:-}" ] || [ ! -s "${FSS_SINGLE_OBFS_STAGE}" ]; then
		echo_date "❌错误：SS TLS 混淆辅助启动脚本缺失，无法启动代理！"
		close_in_five flag
		return 1
	fi
	if ! mv -f "${FSS_SINGLE_OBFS_STAGE}" "${_dst}" || ! chmod 755 "${_dst}"; then
		rm -f "${FSS_SINGLE_OBFS_STAGE}" >/dev/null 2>&1
		FSS_SINGLE_OBFS_STAGE=""
		echo_date "❌错误：发布 SS TLS 混淆辅助启动脚本失败！"
		close_in_five flag
		return 1
	fi
	FSS_SINGLE_OBFS_STAGE=""
	return 0
}

start_ss_obfs_helper() {
	local _required="${1:-1}"
	local _script="/koolshare/ss/start-obfs.sh"

	if [ ! -x "${_script}" ]; then
		if [ "${_required}" = "1" ]; then
			echo_date "❌错误：缺少必需的 simple-obfs 辅助启动脚本（${_script}）！"
			close_in_five flag
			return 1
		fi
		return 0
	fi
	echo_date "开启simple-obfs混淆辅助进程..."
	if ! sh "${_script}"; then
		echo_date "❌错误：simple-obfs 混淆辅助进程启动失败！"
		close_in_five flag
		return 1
	fi
	if [ -n "${FSS_SINGLE_OBFS_PORT:-}" ]; then
		fss_wait_service --bin obfs-local --port "${FSS_SINGLE_OBFS_PORT}" --proto tcp --pidfile /var/run/obfs_local.pid --verbose || return 1
	else
		fss_wait_service --bin obfs-local --pidfile /var/run/obfs_local.pid --verbose || return 1
	fi
}

get_value_null(){
	if [ -n "$1" ]; then
		echo \"$1\"
	else
		echo null
	fi
}

get_value_empty(){
	if [ -n "$1" ]; then
		echo \"$1\"
	else
		echo \"\"
	fi
}

fss_report_xray_migration_error() {
	local migration="$1"
	local cur_id="" cur_name=""
	cur_id="$(fss_get_current_node_id 2>/dev/null || true)"
	[ -n "${cur_id}" ] && cur_name="$(fss_get_node_field_plain "${cur_id}" name 2>/dev/null || true)"
	echo_date "================================================================="
	echo_date "⚠️ 当前节点配置不被新版 Xray-core 支持（并非 fancyss 插件故障）！"
	[ -n "${cur_name}" ] && echo_date "问题节点：【${cur_name}】（ID: ${cur_id}）"
	echo_date "${migration}"
	echo_date "================================================================="
	[ -n "${cur_id}" ] && fss_cfg_err_map_record_simple "${cur_id}" "${migration}"
	close_in_five flag
	return 1
}

fss_build_single_xray_config() {
	local node_id="$1"
	local out_file="$2"
	shift 2
	local node_tool="" build_out="" err_file="/tmp/fss_build_cfg.$$.err"
	FSS_BUILD_CFG_OUTBOUND_SERVER=""
	FSS_BUILD_CFG_RELAY_ID=""
	node_tool="$(fss_pick_node_tool 2>/dev/null)" || {
		echo_date "❌错误：未找到 node-tool，无法生成Xray配置文件！"
		close_in_five flag
		return 1
	}
	rm -f "${out_file}" "${err_file}" >/dev/null 2>&1
	if ! build_out=$("${node_tool}" build-config --id "${node_id}" --output "${out_file}" "$@" 2>"${err_file}"); then
		local err_msg="$(cat "${err_file}" 2>/dev/null)"
		rm -f "${err_file}" >/dev/null 2>&1
		echo_date "❌错误：node-tool 生成节点(${node_id})Xray配置失败！${err_msg}"
		close_in_five flag
		return 1
	fi
	rm -f "${err_file}" >/dev/null 2>&1
	FSS_BUILD_CFG_OUTBOUND_SERVER="$(printf '%s\n' "${build_out}" | sed -n 's/^outbound_server: //p' | sed -n '1p')"
	FSS_BUILD_CFG_RELAY_ID="$(printf '%s\n' "${build_out}" | sed -n 's/^relay_id: //p' | sed -n '1p')"
	[ -s "${out_file}" ]
}

creat_vmess_json() {
	local migration=""
	if [ "${ss_basic_v2ray_use_json}" != "1" ] && migration=$(fss_xray_form_transport_issue "${ss_basic_v2ray_network}" "${ss_basic_v2ray_headtype_kcp}" "${ss_basic_v2ray_kcp_seed}" "" "${ss_basic_v2ray_network_security}" "3" "${ss_basic_server}" "" "${ss_basic_v2ray_network_security_ai}"); then
		fss_report_xray_migration_error "${migration}"
		return 1
	fi
	echo_date "生成Xray的VMess配置文件到${VMESS_CONFIG_FILE}"
	fss_build_single_xray_config "${ssconf_basic_node}" "${VMESS_CONFIG_FILE}" || return 1
	if [ "${ss_basic_v2ray_use_json}" = "1" ]; then
		if [ -n "${FSS_BUILD_CFG_OUTBOUND_SERVER}" ]; then
			ss_basic_server_orig="${FSS_BUILD_CFG_OUTBOUND_SERVER}"
			fss_set_current_node_field_plain server "${ss_basic_server_orig}"
		elif [ -n "${ss_basic_server_orig}" ]; then
			fss_set_current_node_field_plain server "${ss_basic_server_orig}"
		else
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			echo_date "+       没有检测到你的v2ray服务器地址，如果你确定你的配置是正确的        +"
			echo_date "+   请自行将v2ray服务器的ip地址填入【IP/CIDR】黑名单中，以确保正常使用   +"
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		fi
	fi
	echo_date "Xray配置文件写入成功到${VMESS_CONFIG_FILE}"
}

creat_xray_ss_json() {
	echo_date "创建$(__get_type_abbr_name)节点配置文件到${SS_CONFIG_FILE}"
	FSS_SINGLE_OBFS_NEED_START="0"
	FSS_SINGLE_OBFS_STAGE=""
	FSS_SINGLE_OBFS_PORT=""
	if [ "${ss_basic_ss_obfs}" = "http" ]; then
		rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1
		echo_date "检测到SS http obfs，使用Xray原生HTTP伪装运行。"
		fss_build_single_xray_config "${ssconf_basic_node}" "${SS_CONFIG_FILE}" || return 1
	elif [ "${ss_basic_ss_obfs}" = "tls" ]; then
		echo_date "检测到SS tls obfs，生成辅助启动脚本候选。"
		local obfs_port=""
		if [ "${shunt_hot_restart:-0}" = "1" ] && [ -s "${shunt_prev_xray_json:-}" ] && wan_ss_obfs_ready >/dev/null 2>&1; then
			obfs_port="$(jq -r 'first(.outbounds[]? | select((.tag=="proxy" or (.tag | test("^proxy[0-9]+$"))) and .protocol=="shadowsocks") | .settings.servers[0] | select(.address=="127.0.0.1") | .port) // empty' "${shunt_prev_xray_json}" 2>/dev/null || true)"
		fi
		case "${obfs_port}" in ''|*[!0-9]*) obfs_port="$(get_rand_port)" ;; esac
		FSS_SINGLE_OBFS_STAGE="/tmp/fss_start_obfs.$$.sh"
		FSS_SINGLE_OBFS_PORT="${obfs_port}"
		write_ss_obfs_start_script "${FSS_SINGLE_OBFS_STAGE}" "${ss_basic_server}" "${ss_basic_port}" "${obfs_port}" "${ss_basic_ss_obfs}" "${ss_basic_ss_obfs_host}" "" || {
			rm -f "${FSS_SINGLE_OBFS_STAGE}" >/dev/null 2>&1
			FSS_SINGLE_OBFS_STAGE=""
			echo_date "❌错误：生成 SS TLS 混淆辅助启动脚本失败！"
			close_in_five flag
			return 1
		}
		FSS_SINGLE_OBFS_NEED_START="1"
		fss_build_single_xray_config "${ssconf_basic_node}" "${SS_CONFIG_FILE}" --obfs-port "${obfs_port}" || {
			rm -f "${FSS_SINGLE_OBFS_STAGE}" >/dev/null 2>&1
			FSS_SINGLE_OBFS_STAGE=""
			FSS_SINGLE_OBFS_NEED_START="0"
			return 1
		}
	else
		rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1
		fss_build_single_xray_config "${ssconf_basic_node}" "${SS_CONFIG_FILE}" || return 1
	fi
	echo_date "Xray配置文件写入成功到${SS_CONFIG_FILE}"
}

creat_vless_json() {
	local migration=""
	if [ "${ss_basic_xray_use_json}" != "1" ] && migration=$(fss_xray_form_transport_issue "${ss_basic_xray_network}" "${ss_basic_xray_headtype_kcp}" "${ss_basic_xray_kcp_seed}" "${ss_basic_xray_flow}" "${ss_basic_xray_network_security}" "4" "${ss_basic_server}" "${ss_basic_xray_encryption}" "${ss_basic_xray_network_security_ai}"); then
		fss_report_xray_migration_error "${migration}"
		return 1
	fi
	echo_date "生成Xray配置文件到${VLESS_CONFIG_FILE}"
	fss_build_single_xray_config "${ssconf_basic_node}" "${VLESS_CONFIG_FILE}" || return 1
	if [ "${ss_basic_xray_use_json}" = "1" ]; then
		if [ -n "${FSS_BUILD_CFG_OUTBOUND_SERVER}" ]; then
			ss_basic_server_orig="${FSS_BUILD_CFG_OUTBOUND_SERVER}"
			fss_set_current_node_field_plain server "${ss_basic_server_orig}"
		elif [ -n "${ss_basic_server_orig}" ]; then
			fss_set_current_node_field_plain server "${ss_basic_server_orig}"
		else
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			echo_date "+       没有检测到你的Xray服务器地址，如果你确定你的配置是正确的        +"
			echo_date "+   请自行将Xray服务器的ip地址填入【IP/CIDR】黑名单中，以确保正常使用   +"
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		fi
	fi
	echo_date "Xray配置文件写入成功到${VLESS_CONFIG_FILE}"
}

fss_shunt_xray_stamp() {
	local current_id="${1:-${ssconf_basic_node:-}}"
	local cfg_ts="" bins=""
	cfg_ts="$(fss_get_node_config_ts 2>/dev/null || echo 0)"
	[ -x /koolshare/bin/anytls-zig ] && bins="${bins}a"
	[ -x /koolshare/bin/tuic-client ] && bins="${bins}t"
	[ -x /koolshare/bin/rss-local ] && bins="${bins}r"
	{
		printf 'id=%s\ncfg_ts=%s\nbins=%s\n' "${current_id}" "${cfg_ts}" "${bins}"
		printf 'rules=%s\ndef=%s\npresets=%s\ningress=%s\n' \
			"${ss_basic_shunt_rules:-}" \
			"${ss_basic_shunt_default_node:-}" \
			"${ss_basic_shunt_custom_presets:-}" \
			"${ss_basic_shunt_ingress_mode:-}"
		ls -l /koolshare/bin/xray /koolshare/ss/rules_ng2/dat/geosite.dat /koolshare/ss/rules_ng2/dat/geoip.dat 2>/dev/null
	} | md5sum | awk '{print $1}'
}

creat_shunt_json() {
	local current_id=""
	local shunt_config="/koolshare/ss/xray.json"
	local stamp_file="/tmp/.fss_shunt_xray.stamp"
	local cur_stamp="" saved_stamp=""

	current_id="$(fss_shunt_get_default_node_id)"
	[ -n "${current_id}" ] || current_id="${ssconf_basic_node}"
	cur_stamp="$(fss_shunt_xray_stamp "${current_id}")"
	[ -r "${stamp_file}" ] && read -r saved_stamp < "${stamp_file}" 2>/dev/null || true

	if [ "${shunt_hot_restart:-0}" = "1" ] && [ -n "${cur_stamp}" ] && [ "${cur_stamp}" = "${saved_stamp}" ] &&
		[ -s "${shunt_config}" ] && [ -s "${FSS_SHUNT_RUNTIME_PROXY_FILE:-/tmp/ss_shunt_proxy.txt}" ] &&
		[ -s "/tmp/fancyss_shunt/runtime.meta" ] &&
		[ -n "${shunt_prev_xray_json:-}" ] && cmp -s "${shunt_prev_xray_json}" "${shunt_config}"; then
		echo_date "[hot-reload] 分流规则与节点配置未变化，复用现有${shunt_config}并跳过重复校验。"
		return 0
	fi

	echo_date "创建xray分流配置文件到${shunt_config}"
	rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1
	rm -f "${shunt_config}"
	fss_shunt_build_xray_config "${shunt_config}" "${current_id}" || {
		rm -f "${stamp_file}" >/dev/null 2>&1
		echo_date "错误：xray分流配置生成失败，请检查兜底节点和分流规则设置。"
		close_in_five flag
	}
	[ -n "${cur_stamp}" ] && printf '%s\n' "${cur_stamp}" > "${stamp_file}"
	if [ "${shunt_hot_restart:-0}" = "1" ] && [ -n "${shunt_prev_xray_json:-}" ] &&
		shunt_configs_equivalent "${shunt_prev_xray_json}" "${shunt_config}"; then
		echo_date "[hot-reload] 新生成的xray分流配置与当前运行配置一致，跳过重复启动。"
		return 0
	fi
}

FSS_XRAY_START_LOG="/tmp/fss_xray_start.log"
FSS_XRAY_LAUNCH_PID=""
FSS_XRAY_LAUNCH_CONF="/koolshare/ss/xray.json"

start_xray_launch() {
	local conf="${1:-/koolshare/ss/xray.json}"
	local msg="${2:-开启Xray主进程...}"
	local skip_sidecars="${3:-0}"
	# xray start
	if [ "${skip_sidecars}" != "1" ] && [ "$(get_runtime_proxy_mode)" = "7" ]; then
		if type fss_shunt_start_anytls_sidecar >/dev/null 2>&1; then
			fss_shunt_start_anytls_sidecar || echo_date "⚠️anytls-zig 分流旁路启动失败，AnyTLS 分流节点可能不可用。"
		fi
		if type fss_shunt_start_protocol_sidecars >/dev/null 2>&1; then
			fss_shunt_start_protocol_sidecars || echo_date "⚠️部分 TUIC/SSR 分流旁路启动失败，对应分流节点可能不可用。"
		fi
	fi
	echo_date "${msg}"
	cd /koolshare/bin
	local xray_asset_dir=""
	if [ "$(get_runtime_proxy_mode)" = "7" ] && type fss_shunt_xray_asset_dir >/dev/null 2>&1; then
		xray_asset_dir="$(fss_shunt_xray_asset_dir 2>/dev/null || true)"
	fi
	rm -f "${FSS_XRAY_START_LOG}" >/dev/null 2>&1
	if [ -n "${xray_asset_dir}" ]; then
		env -i PATH="${PATH}" "xray.location.asset=${xray_asset_dir}" /koolshare/bin/xray run -c "${conf}" </dev/null >"${FSS_XRAY_START_LOG}" 2>&1 8>&- 9>&- &
	else
		env -i PATH="${PATH}" /koolshare/bin/xray run -c "${conf}" </dev/null >"${FSS_XRAY_START_LOG}" 2>&1 8>&- 9>&- &
	fi
	FSS_XRAY_LAUNCH_PID=$!
	FSS_XRAY_LAUNCH_CONF="${conf}"
}

wait_xray_ready() {
	local conf="${1:-${FSS_XRAY_LAUNCH_CONF:-/koolshare/ss/xray.json}}"
	local rc=0 raw_out="" err_lines="" cpid="" cname=""
	fss_wait_service --bin xray --port 23456 --proto tcp --pid "${FSS_XRAY_LAUNCH_PID}" --soft
	rc=$?
	if [ "${rc}" = "0" ]; then
		rm -f "${FSS_XRAY_START_LOG}" >/dev/null 2>&1
		return 0
	fi
	if [ "${rc}" = "2" ]; then
		wait "${FSS_XRAY_LAUNCH_PID}" >/dev/null 2>&1 || true
	fi
	raw_out="$(cat "${FSS_XRAY_START_LOG}" 2>/dev/null || true)"
	# Auto-strip unsupported fingerprint for older Xray cores and retry once.
	if printf '%s\n' "${raw_out}" | grep -Fq "does not support fingerprint"; then
		echo_date "检测到当前Xray-core版本不支持fingerprint，自动移除后重试启动..."
		run jq 'del(.. | .fingerprint?)' "${conf}" | run sponge "${conf}"
		start_xray_launch "${conf}" "重新开启Xray主进程..." 1
		fss_wait_service --bin xray --port 23456 --proto tcp --pid "${FSS_XRAY_LAUNCH_PID}" --soft
		rc=$?
		if [ "${rc}" = "0" ]; then
			rm -f "${FSS_XRAY_START_LOG}" >/dev/null 2>&1
			return 0
		fi
		[ "${rc}" = "2" ] && wait "${FSS_XRAY_LAUNCH_PID}" >/dev/null 2>&1 || true
		raw_out="$(cat "${FSS_XRAY_START_LOG}" 2>/dev/null || true)"
	fi
	if [ "${rc}" = "2" ]; then
		echo_date "❌ Xray 进程启动失败（配置错误或异常退出）！"
	else
		echo_date "❌ Xray 未能在规定时间内监听端口 23456，请检查配置及端口占用！"
		if [ -x /koolshare/bin/proc-tool ]; then
			local _owners="" _oport="" _opid="" _ocomm="" _summary=""
			_owners="$(/koolshare/bin/proc-tool owners --proto tcp --ports 23456 2>/dev/null || true)"
			if [ -n "${_owners}" ]; then
				_summary="$(printf '%s\n' "${_owners}" | while read -r _oport _opid; do
					[ -n "${_opid}" ] || continue
					_ocomm=""
					[ -r "/proc/${_opid}/comm" ] && IFS= read -r _ocomm < "/proc/${_opid}/comm" 2>/dev/null || true
					if [ -n "${_ocomm}" ]; then
						printf '%s(pid %s) ' "${_ocomm}" "${_opid}"
					else
						printf 'pid %s ' "${_opid}"
					fi
				done)"
				[ -n "${_summary}" ] && echo_date "端口 23456 占用信息：${_summary% }"
			fi
		fi
		[ -n "${FSS_XRAY_LAUNCH_PID}" ] && kill "${FSS_XRAY_LAUNCH_PID}" >/dev/null 2>&1 || true
	fi
	err_lines="$(printf '%s\n' "${raw_out}" | grep -Ev '^(Xray [0-9]|A unified platform for anti-censorship\.|[0-9]{4}/[0-9]{2}/[0-9]{2} .* \[Info\] infra/conf/serial: Reading config:|$)' | tail -n 8)"
	if [ -n "${err_lines}" ]; then
		printf '%s\n' "${err_lines}" | while IFS= read -r _eline; do
			[ -n "${_eline}" ] && echo_date "Xray 报错：${_eline}"
		done
	fi
	log_xray_conf_test_failure "${raw_out}"
	rm -f "${FSS_XRAY_START_LOG}" "${conf}" /tmp/.fss_shunt_xray.stamp >/dev/null 2>&1
	close_in_five flag
	return 1
}

start_xray() {
	start_xray_launch "/koolshare/ss/xray.json" "开启Xray主进程..."
	wait_xray_ready "/koolshare/ss/xray.json"
}

FSS_SINGLE_CHAIN_RELAY_ID=""

start_single_chain_relay_sidecar() {
	local chain_dir="/tmp/fss_chain_single"
	local relay_id="${FSS_SINGLE_CHAIN_RELAY_ID:-}"
	local relay_type="" relay_port=""
	[ -n "${relay_id}" ] || return 0
	[ -f "${chain_dir}/meta/${relay_id}.meta" ] && grep -qx 'has_start=1' "${chain_dir}/meta/${relay_id}.meta" || return 0
	relay_type="$(sed -n 's/^node_type=//p' "${chain_dir}/meta/${relay_id}.meta" | sed -n '1p')"
	relay_port="$(sed -n 's/^start_port=//p' "${chain_dir}/meta/${relay_id}.meta" | sed -n '1p')"
	if [ "${relay_type}" = "9" ] && [ -s "${chain_dir}/nodes/${relay_id}_anytls_endpoint.json" ]; then
		fss_require_shunt_lib >/dev/null 2>&1 || true
		run jq -s '{endpoints: .}' "${chain_dir}/nodes/${relay_id}_anytls_endpoint.json" > /tmp/anytls_shunt.json
		fss_shunt_start_anytls_sidecar || echo_date "⚠️链式前置 anytls-zig 旁路启动失败（端口 ${relay_port}）。"
	elif [ "${relay_type}" = "7" ] && [ -s "${chain_dir}/nodes/${relay_id}_tuic.json" ]; then
		fss_require_shunt_lib >/dev/null 2>&1 || true
		echo_date "开启链式前置 tuic-client 进程（端口 ${relay_port}）..."
		fss_shunt_start_one_sidecar tuic "${relay_id}" "${relay_port}" "${chain_dir}/nodes/${relay_id}_tuic.json" || echo_date "⚠️链式前置 TUIC 旁路启动失败。"
	elif [ "${relay_type}" = "1" ] && [ -s "${chain_dir}/nodes/${relay_id}_ssr.json" ]; then
		fss_require_shunt_lib >/dev/null 2>&1 || true
		echo_date "开启链式前置 rss-local 进程（端口 ${relay_port}）..."
		fss_shunt_start_one_sidecar ssr "${relay_id}" "${relay_port}" "${chain_dir}/nodes/${relay_id}_ssr.json" || echo_date "⚠️链式前置 SSR 旁路启动失败。"
	elif [ -x "${chain_dir}/nodes/${relay_id}_start.sh" ]; then
		WT_RUNTIME_ROOT="${chain_dir}" sh "${chain_dir}/nodes/${relay_id}_start.sh" >/dev/null 2>&1 || echo_date "⚠️链式前置辅助进程启动失败。"
	fi
}

creat_chain_json() {
	local chain_id="${ssconf_basic_node}"
	local chain_dir="/tmp/fss_chain_single"
	local chain_config="/koolshare/ss/xray.json"
	local relay_id="" landing_id=""

	FSS_SINGLE_CHAIN_RELAY_ID=""
	echo_date "创建xray链式代理配置文件到${chain_config}"
	if ! fss_chain_resolve_pair "${chain_id}" 2>/dev/null; then
		echo_date "❌错误：链式节点(${chain_id})引用的前置或落地节点不存在！"
		close_in_five flag
	fi
	relay_id="${FSS_CHAIN_RESOLVED_RELAY_ID}"
	landing_id="${FSS_CHAIN_RESOLVED_LANDING_ID}"
	if ! fss_chain_validate_pair "${relay_id}" "${landing_id}" 1; then
		echo_date "❌错误：链式节点校验失败：${FSS_CHAIN_VALIDATE_ERROR}"
		close_in_five flag
	fi
	fss_build_single_xray_config "${chain_id}" "${chain_config}" --chain-dir "${chain_dir}" || return 1
	FSS_SINGLE_CHAIN_RELAY_ID="${relay_id}"
	if [ "${shunt_hot_restart:-0}" = "1" ] && [ -n "${shunt_prev_xray_json:-}" ] &&
		shunt_configs_equivalent "${shunt_prev_xray_json}" "${chain_config}"; then
		echo_date "[hot-reload] 新生成的xray链式配置与当前运行配置一致，跳过重复启动。"
		return 0
	fi
}

creat_trojan_json(){
	local migration=""
	if migration=$(fss_xray_form_transport_issue "" "" "" "" "" "5" "${ss_basic_server}" "" "${ss_basic_trojan_ai}"); then
		fss_report_xray_migration_error "${migration}"
		return 1
	fi
	echo_date "创建xray的trojan配置文件到${TROJAN_CONFIG_FILE}"
	if [ -n "${ss_basic_trojan_plugin}" -a "${ss_basic_trojan_plugin}" == "obfs-local" -a "${ss_basic_trojan_obfs}" == "websocket" ];then
		echo_date "检测到该trojan节点为obfs-local WebSocket伪装，继续！"
	fi
	fss_build_single_xray_config "${ssconf_basic_node}" "${TROJAN_CONFIG_FILE}" || return 1
	echo_date "解析成功！xray的trojan配置文件成功写入到${TROJAN_CONFIG_FILE}"
}

start_trojan(){
	fss_set_tfo "${ss_basic_trojan_tfo}" "Trojan协议开启tcp fast open支持."
	start_xray_launch "${TROJAN_CONFIG_FILE}" "开启Xray主进程，用以运行trojan协议节点..."
	wait_xray_ready "${TROJAN_CONFIG_FILE}"
}

creat_hy2_json(){
	local migration=""
	if migration=$(fss_xray_form_transport_issue "" "" "" "" "" "8" "${ss_basic_hy2_server}" "" "${ss_basic_hy2_ai}"); then
		fss_report_xray_migration_error "${migration}"
		return 1
	fi
	echo_date "创建xray的hysteria2配置文件到${HY2_CONFIG_FILE}"

	if [ -n "${ss_basic_hy2_up}" ] && [ "$(number_test "${ss_basic_hy2_up}")" != "0" ];then
		echo_date "错误！当前hysteria2节点上行速度设置不正确，请输入纯数字！"
		close_in_five
	fi
	if [ -n "${ss_basic_hy2_dl}" ] && [ "$(number_test "${ss_basic_hy2_dl}")" != "0" ];then
		echo_date "错误！当前hysteria2节点下行速度设置不正确，请输入纯数字！"
		close_in_five
	fi
	if [ -n "${ss_basic_hy2_up}" -a -z "${ss_basic_hy2_dl}" ]; then
		echo_date "错误！当前hysteria2节点设置了上行速度未设置下行！请更正！"
		close_in_five
	elif [ -z "${ss_basic_hy2_up}" -a -n "${ss_basic_hy2_dl}" ]; then
		echo_date "错误！当前hysteria2节点设置了下行速度未设置上行！请更正！"
		close_in_five
	elif [ -z "${ss_basic_hy2_up}" -a -z "${ss_basic_hy2_dl}" ]; then
		if [ -z "${ss_basic_hy2_cg}" -o "${ss_basic_hy2_cg}" = "bbr" ];then
			echo_date "提醒！hysteria2协议未设置上行和下行速度，拥塞算法将采用：bbr！"
		elif [ "${ss_basic_hy2_cg}" = "reno" ];then
			echo_date "hysteria2协议拥塞算法将采用你设置的：reno"
		else
			echo_date "提醒！hysteria2协议未设置上行和下行速度，拥塞算法将采用：bbr，而不是你设置的：${ss_basic_hy2_cg}"
		fi
	elif [ -n "${ss_basic_hy2_up}" -a -n "${ss_basic_hy2_dl}" ]; then
		if [ -z "${ss_basic_hy2_cg}" ];then
			echo_date "hysteria2协议拥塞算法将采用有上下行情况下的默认设置：brutal"
		else
			echo_date "hysteria2协议拥塞算法将采用你设置的：${ss_basic_hy2_cg}"
		fi
	fi
	fss_build_single_xray_config "${ssconf_basic_node}" "${HY2_CONFIG_FILE}" || return 1
	echo_date "解析成功！xray的hysteria2配置文件成功写入到${HY2_CONFIG_FILE}"
}

start_hy2(){
	fss_set_tfo "${ss_basic_hy2_tfo}" "hysteria2协议开启tcp fast open支持"
	start_xray_launch "${HY2_CONFIG_FILE}" "开启Xray主进程，用以运行hysteria2协议节点..."
	wait_xray_ready "${HY2_CONFIG_FILE}"
}

start_naive(){
	local naive_password="${ss_basic_naive_pass}"
	if [ "$(fss_detect_storage_schema)" != "2" ];then
		naive_password=$(printf '%s' "${naive_password}" | base64_decode)
	fi

	if [ -f "/koolshare/bin/naive" ];then
		chmod +x /koolshare/bin/naive
		local ret=$(run /koolshare/bin/naive --version 2>&1)
		if [ -z "${ret}" ];then
			echo_date "检测到/koolshare/bin/目录下存在naive文件，但是无法运行！"
			echo_date "请确保你下载了正确的二进制文件！"
			close_in_five flag
		fi
	else
		local pkg_arch="$(get_pkg_arch)"
		echo_date ""
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date ""
		echo_date "重要提醒！！"
		echo_date ""
		echo_date "检测到你需要使用naive！但是本插件默认没有提供相关的二进制文件！"
		echo_date "请前往下面的链接下载naive二进制，并将其放置在路由器的/koolshare/bin目录后重启插件！"
		echo_date "https://raw.githubusercontent.com/hq450/fancyss/3.0/fancyss/bin-${pkg_arch}/naive"
		echo_date ""
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date ""
		close_in_five flag
	fi
	
	local naive_config
	if ! naive_config=$(fss_naive_client_config "$ss_basic_naive_prot" "$ss_basic_server" "$ss_basic_naive_port" "$ss_basic_naive_user" "$naive_password" "socks://127.0.0.1:23456"); then
		echo_date "NaïveProxy 配置无效，请检查地址、端口和凭据。HTTP Basic 用户名不能包含冒号。"
		close_in_five flag
		return 1
	fi
	start_ipt2socks
	
	echo_date "开启NaïveProxy主进程..."
	printf '%s\n' "$naive_config" | env -i PATH="$PATH" naive /proc/self/fd/0 >/dev/null 2>&1 &
	fss_wait_service --bin naive --port 23456 --proto tcp --pid "$!" --verbose
}

start_tuic(){
	if [ -f "/koolshare/bin/tuic-client" ];then
		chmod +x /koolshare/bin/tuic-client
		local ret=$(run /koolshare/bin/tuic-client --help 2>&1)
		if [ -z "${ret}" ];then
			echo_date "检测到/koolshare/bin/目录下存在tuic-client文件，但是无法运行！"
			echo_date "请确保你下载了正确的二进制文件！"
			close_in_five flag
		fi
	else
		local pkg_arch="$(get_pkg_arch)"
		echo_date ""
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date ""
		echo_date "重要提醒！！"
		echo_date ""
		echo_date "检测到你需要使用tuic-client！但是当前/koolshare/bin目录下缺少此二进制文件！"
		echo_date "请前往下面的链接下载对应平台的tuic-client，并将其放置在路由器的/koolshare/bin目录后重启插件！"
		echo_date "https://raw.githubusercontent.com/hq450/fancyss/3.0/fancyss/bin-${pkg_arch}/tuic-client"
		echo_date ""
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date ""
		close_in_five flag
	fi
	
	echo_date "解析tuic配置文件..."
	local config_file="/koolshare/ss/tuic.json"
	local temp_file="${config_file}.tmp.$$"
	local config_mode="modern"
	fss_tuic_client_uses_legacy_config && config_mode="legacy"
	if ! (umask 077; printf '%s' "${ss_basic_tuic_json}" | base64_decode | fss_build_tuic_runtime_json "127.0.0.1:23456" "" "${config_mode}" "warn" >"${temp_file}") || ! mv -f "${temp_file}" "${config_file}"; then
		rm -f "${temp_file}"
		echo_date "无法生成 TUIC 配置，请检查 server 或 relay.server；原生 JSON 需要 tuic-client 2.x。"
		close_in_five
	fi

	# 检测用户是否配置了ip地址
	local _tuic_meta="" tuic_server_raw="" tuic_pinned_ip=""
	_tuic_meta=$(run jq -r '[((.server // .relay.server) // "" | tostring), ((.ip // .relay.ip) // "" | tostring)] | join("|")' "${config_file}" 2>/dev/null || true)
	IFS='|' read -r tuic_server_raw tuic_pinned_ip <<-EOF
	${_tuic_meta}
	EOF
	local tuic_server=""
	case "${tuic_server_raw}" in
	\[*\]:*)
		tuic_server="${tuic_server_raw#\[}"
		tuic_server="${tuic_server%\]:*}"
		;;
	\[*\])
		tuic_server="${tuic_server_raw#\[}"
		tuic_server="${tuic_server%\]}"
		;;
	*:* )
		tuic_server="${tuic_server_raw%:*}"
		;;
	*)
		tuic_server="${tuic_server_raw}"
		;;
	esac
	if [ -z "${tuic_server}" -o "${tuic_server}" == "null" ];then
		echo_date "检测到你的tuic配置文件未配置服务器地址/域名，请修改配置，退出！"
		close_in_five
	fi

	local tuic_server_is_domain=""
	[ -n "$(is_domain "${tuic_server}")" ] && tuic_server_is_domain="1"
	if [ -n "${tuic_pinned_ip}" ]; then
		echo_date "TUIC 使用节点指定的 relay.ip 连接服务器。"
	elif [ -n "${tuic_server_is_domain}" ];then
		echo_date "TUIC 使用 relay.server 域名动态解析。"
	else
		echo_date "检测到tuic配置server已直接使用ip地址：${tuic_server}，跳过域名解析。"
	fi
	
	start_ipt2socks
	
	echo_date "开启tuic-client主进程..."
	local ca_file tuic_pid=""
	set -- tuic-client -c "${config_file}"
	if ca_file=$(fss_tuic_quiche_ca_file "${config_file}"); then
		set -- env "SSL_CERT_FILE=${ca_file}" "$@"
	fi
	run_bg "$@"
	tuic_pid=$!
	fss_wait_service --bin tuic-client --pid "${tuic_pid}" --verbose
	# tuic-client 2.x eager 模式需先完成 QUIC/TLS 初始化再绑定 23456，
	# 慢速机型上非致命等待端口就绪（最长 10s），避免紧随其后的出口 IP 自检误报。
	fss_wait_service --bin tuic-client --port 23456 --proto tcp --pid "${tuic_pid}" --timeout-ms 10000 --soft || true
}

anytls_hostport() {
	local host="$1"
	local port="$2"

	case "${host}" in
	*:* )
		case "${host}" in
		\[*\])
			printf '%s:%s' "${host}" "${port}"
			;;
		*)
			printf '[%s]:%s' "${host}" "${port}"
			;;
		esac
		;;
	*)
		printf '%s:%s' "${host}" "${port}"
		;;
	esac
}

start_anytls(){
	local ret=""
	local server_addr=""
	local pass_file="/tmp/anytls_pass"
	local verify_arg=""

	if [ -f "/koolshare/bin/anytls-zig" ];then
		chmod +x /koolshare/bin/anytls-zig
		ret=$(run /koolshare/bin/anytls-zig --version 2>&1)
		if [ -z "${ret}" ];then
			echo_date "检测到/koolshare/bin/目录下存在anytls-zig文件，但是无法运行！"
			echo_date "请确保你下载了正确的二进制文件！"
			close_in_five flag
		fi
	else
		local pkg_arch="$(get_pkg_arch)"
		echo_date ""
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date ""
		echo_date "重要提醒！！"
		echo_date ""
		echo_date "检测到你需要使用AnyTLS！但是当前/koolshare/bin目录下缺少anytls-zig二进制文件！"
		echo_date "请重新安装最新插件，或确认对应平台的anytls-zig已经正确安装。"
		echo_date "当前平台：${pkg_arch}"
		echo_date ""
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date ""
		close_in_five flag
	fi

	[ -n "${ss_basic_anytls_server}" ] || {
		echo_date "检测到AnyTLS节点未配置服务器地址/域名，请修改配置，退出！"
		close_in_five flag
	}
	[ -n "${ss_basic_anytls_port}" ] || ss_basic_anytls_port="443"
	[ -n "${ss_basic_anytls_pass}" ] || {
		echo_date "检测到AnyTLS节点未配置密码，请修改配置，退出！"
		close_in_five flag
	}

	local extra_args
	extra_args=$(fss_anytls_flags "$ss_basic_anytls_no_reuse" "$ss_basic_anytls_dial_timeout" "$ss_basic_anytls_idle_check" "$ss_basic_anytls_idle_timeout" "$ss_basic_anytls_min_idle") || {
		echo_date "AnyTLS 会话或超时参数无效，请检查节点设置。"
		close_in_five flag
		return 1
	}
	server_addr="$(anytls_hostport "${ss_basic_anytls_server}" "${ss_basic_anytls_port}")"
	printf '%s' "${ss_basic_anytls_pass}" > "${pass_file}"
	if [ "${ss_basic_anytls_ai}" = "1" ]; then
		verify_arg="--insecure"
	else
		verify_arg="--verify"
	fi

	start_ipt2socks

	echo_date "开启AnyTLS客户端进程..."
	if [ -n "${ss_basic_anytls_sni}" ]; then
		run_bg /koolshare/bin/anytls-zig -server "${server_addr}" --password-file "${pass_file}" -l 127.0.0.1:23456 -sni "${ss_basic_anytls_sni}" "${verify_arg}" ${extra_args}
	else
		run_bg /koolshare/bin/anytls-zig -server "${server_addr}" --password-file "${pass_file}" -l 127.0.0.1:23456 "${verify_arg}" ${extra_args}
	fi
	fss_wait_service --bin anytls-zig --port 23456 --proto tcp --pid "$!" --verbose
}

#--------------------------------------nat part begin------------------------------------------------
stop_dns_process() {
	local p_v2ray="" p_xray="" p_rssredir="" p_ssrlocal="" p_ssrshunt="" p_sstunnel=""
	local p_chng="" p_sdns="" p_haveged="" p_socat="" p_ipt2socks="" p_naive="" p_tuic="" p_anytls="" p_obfs=""
	eval "$(fss_collect_managed_pids)"

	if [ -n "${p_chng# }" ];then
		echo_date "关闭chinadns-ng进程..."
		if [ -d "/koolshare/perp/chinadns-ng" ];then
			perpctl d chinadns-ng >/dev/null 2>&1
			rm -rf /koolshare/perp/chinadns-ng >/dev/null 2>&1
		fi
		fss_stop_managed_pids "chinadns-ng" 1 ${p_chng}
	fi

	if [ -n "${p_sdns# }" ]; then
		echo_date "关闭smartdns进程..."
		fss_stop_managed_pids "smartdns" 0 ${p_sdns}
	fi
}

restart_dnsmasq() {
	# 如果是梅林固件，需要将 【Tool - Other Settings  - Advanced Tweaks and Hacks - Wan: Use local caching DNS server as system resolver (default: No)】此处设置为【是】
	# 这将确保固件自身的DNS解析使用127.0.0.1，而不是上游的DNS。否则插件的状态检测将无法解析谷歌，导致状态检测失败。
	local DLC=$(nvram get dns_local_cache)
	if [ "$DLC" == "0" ]; then
		nvram set dns_local_cache=1
		nvram commit
	fi
	# 从梅林刷到官改固件，如果不重置固件，则dns_local_cache将会保留，会导致误判，所以需要改写一次以确保OK
	local LOCAL_DNS=$(cat /etc/resolv.conf|grep "127.0.0.1")
	if [ -z "$LOCAL_DNS" ]; then
		cat >/etc/resolv.conf <<-EOF
			nameserver 127.0.0.1
		EOF
	fi
	# Restart dnsmasq
	echo_date "重启dnsmasq服务..."
	service restart_dnsmasq >/dev/null 2>&1 &
	fss_wait_service --bin dnsmasq --verbose
}

fss_dnsmasq_runtime_sig() {
	local vlan_sdn="0" _br=""
	for _br in /sys/class/net/br[1-9]*; do
		[ -e "${_br}" ] && { vlan_sdn="1"; break; }
	done
	{
		printf 'serverx=%s\nvlan=%s\ncustom=%s\n' "${ss_basic_dns_serverx:-0}" "${vlan_sdn}" "${ss_dnsmasq:-}"
		[ -r /koolshare/ss/rules/dnsmasq.postconf ] && md5sum /koolshare/ss/rules/dnsmasq.postconf 2>/dev/null
	} | md5sum | awk '{print $1}'
}

fss_dnsmasq_config_live() {
	pidof dnsmasq >/dev/null 2>&1 || return 1
	[ -L /jffs/scripts/dnsmasq.postconf ] || return 1
	[ -z "${ss_dnsmasq:-}" ] || [ -L /jffs/configs/dnsmasq.d/custom.conf ] || return 1
	grep -Fq "127.0.0.1" /etc/resolv.conf 2>/dev/null || return 1
	if [ "${ss_basic_dns_serverx}" = "1" ]; then
		grep -Eq '^port=0([[:space:]]|$)' /etc/dnsmasq.conf 2>/dev/null || return 1
	else
		grep -Fq "server=127.0.0.1#7913" /etc/dnsmasq.conf 2>/dev/null || return 1
	fi
	return 0
}

restart_dnsmasq_if_needed() {
	local sig_file="/tmp/.fss_dnsmasq_applied.sig"
	local cur_sig="" saved_sig="" _dpids=""
	cur_sig="$(fss_dnsmasq_runtime_sig)"
	[ -r "${sig_file}" ] && read -r saved_sig < "${sig_file}" 2>/dev/null || true
	if [ -n "${cur_sig}" ] && [ "${cur_sig}" = "${saved_sig}" ] && fss_dnsmasq_config_live; then
		_dpids="$(pidof dnsmasq 2>/dev/null || true)"
		[ -n "${_dpids}" ] && kill -HUP ${_dpids} >/dev/null 2>&1 || true
		echo_date "dnsmasq配置未变化，跳过重启（已发送HUP刷新）..."
		return 0
	fi
	create_dnsmasq_conf
	restart_dnsmasq
	[ -n "${cur_sig}" ] && printf '%s\n' "${cur_sig}" > "${sig_file}"
}

load_module() {
	local xt="" OS=""
	xt=$(lsmod 2>/dev/null | grep -E '^xt_set[[:space:]]')
	OS=$(uname -r)
	if [ -f "/lib/modules/${OS}/kernel/net/netfilter/xt_set.ko" ] && [ -z "${xt}" ]; then
		echo_date "加载xt_set.ko内核模块！"
		if which modprobe >/dev/null 2>&1 && modprobe xt_set 2>/dev/null; then
			return 0
		fi
		# Fallback to insmod if modprobe/modules.dep is unavailable: load ip_set dependency first.
		if [ -f "/lib/modules/${OS}/kernel/net/netfilter/ipset/ip_set.ko" ] && ! lsmod 2>/dev/null | grep -qE '^ip_set[[:space:]]'; then
			insmod "/lib/modules/${OS}/kernel/net/netfilter/ipset/ip_set.ko" 2>/dev/null || true
		fi
		insmod "/lib/modules/${OS}/kernel/net/netfilter/xt_set.ko"
	fi
}

# write number into nvram with no commit
read_rules_runtime_numbers_tsv() {
	[ -f "/koolshare/ss/rules_ng2/meta/rule_counts.json" ] || return 1
	run jq -r '
		def text($v):
			if $v == null then
				""
			elif ($v | type) == "string" then
				$v
			else
				($v | tostring)
			end;
		text(.date) as $d |
		[
			$d,
			$d,
			$d,
			text(.site.gfw.total),
			text(.ip.cn.ipv4),
			text(.ip.cn.ipv4_ips),
			text(.site.cn.total)
		] | join("\u001f")
	' /koolshare/ss/rules_ng2/meta/rule_counts.json 2>/dev/null
}

write_numbers() {
	IFS="$(printf '\037')" read -r rule_gfw_date rule_chnlist_date rule_chnroute_date rule_gfw_count rule_chnroute_count rule_chnroute_ip_count rule_chnlist_count <<-EOF
	$(read_rules_runtime_numbers_tsv)
	EOF
	nvram set update_gfwlist="${rule_gfw_date}"
	nvram set update_chnlist="${rule_chnlist_date}"
	nvram set update_chnroute="${rule_chnroute_date}"
	nvram set gfwlist_numbers="${rule_gfw_count}"
	nvram set chnroute_numbers="${rule_chnroute_count}"
	nvram set chnroute_ips="${rule_chnroute_ip_count}"
	nvram set chnlist_numbers="${rule_chnlist_count}"
}

remove_ss_trigger_job() {
	if [ -n "$(cru l | grep ss_tri_check)" ]; then
		sed -i '/ss_tri_check/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
	fi
}

ss_post_start() {
	# 在SS插件启动成功后触发脚本
	local i
	mkdir -p /koolshare/ss/postscripts && cd /koolshare/ss/postscripts
	for i in $(find ./ -name 'P*' | sort); do
		trap "" INT QUIT TSTP EXIT
		echo_date ------------- 【科学上网】 启动后触发脚本: $i -------------
		if [ -r "$i" ]; then
			$i start
		fi
		echo_date ----------------- 触发脚本: $i 运行完毕 -----------------
	done
}

ss_pre_stop() {
	# 在SS插件关闭前触发脚本
	local i
	mkdir -p /koolshare/ss/postscripts && cd /koolshare/ss/postscripts
	for i in $(find ./ -name 'P*' | sort -r); do
		trap "" INT QUIT TSTP EXIT
		echo_date ------------- 【科学上网】 关闭前触发脚本: $i ------------
		if [ -r "$i" ]; then
			$i stop
		fi
		echo_date ----------------- 触发脚本: $i 运行完毕 -----------------
	done
}

stop_status_kill_pid_list() {
	local label="$1"
	local pids_raw="$2"
	local signal="${3:--9}"
	local pids=""
	pids="$(printf '%s\n' "${pids_raw}" | tr ' ' '\n' | sed '/^$/d' | awk '!seen[$0]++')" || pids=""
	[ -n "${pids}" ] || return 1
	echo_date "关闭${label}..."
	printf '%s\n' "${pids}" | while IFS= read -r pid
	do
		[ -n "${pid}" ] || continue
		kill "${signal}" "${pid}" >/dev/null 2>&1
	done
	return 0
}

stop_status_kill_pidfile() {
	local label="$1"
	local pidfile="$2"
	[ -f "${pidfile}" ] || return 1
	local pid=""
	pid="$(cat "${pidfile}" 2>/dev/null)"
	[ -n "${pid}" ] || return 1
	kill -0 "${pid}" >/dev/null 2>&1 || return 1
	echo_date "关闭${label}..."
	start-stop-daemon -K -q -p "${pidfile}" >/dev/null 2>&1
	return 0
}

stop_status() {
	local status_tool_bin="/koolshare/bin/status-tool"
	local status_daemon_pidfile="/var/run/status-tool.pid"
	local status_serve_pidfile="/var/run/status-tool-serve.pid"
	local status_daemon_state="/tmp/upload/ss_status_daemon.json"
	local status_daemon_legacy="/tmp/upload/ss_status_front.txt"
	local status_serve_socket="/tmp/status-tool.sock"
	local status_serve_args_file="/tmp/status-tool-serve.args"
	local status_ws_lock_dir="/tmp/fancyss_status_ws.lock"
	local status_http_lock_dir="/tmp/fancyss_status_http.lock"
	local pids=""

	pids="$(pidof ss_status_main.sh 2>/dev/null)"
	stop_status_kill_pid_list "状态检测主脚本" "${pids}" "-9" || {
		pids="$(ps w | grep -F "sh /koolshare/scripts/ss_status_main.sh" | grep -v grep | awk '{print $1}')"
		stop_status_kill_pid_list "状态检测主脚本" "${pids}" "-9" || true
	}

	pids="$(pidof ss_status.sh 2>/dev/null)"
	stop_status_kill_pid_list "状态检测前端脚本" "${pids}" "-9" || {
		pids="$(ps w | grep -F "sh /koolshare/scripts/ss_status.sh" | grep -v grep | awk '{print $1}')"
		stop_status_kill_pid_list "状态检测前端脚本" "${pids}" "-9" || true
	}

	if pidof curl-status >/dev/null 2>&1; then
		echo_date "关闭curl-status进程..."
		killall curl-status >/dev/null 2>&1
	fi

	if pidof statusctl >/dev/null 2>&1; then
		echo_date "关闭statusctl进程..."
		killall statusctl >/dev/null 2>&1
	fi

	pids="$(ps w | grep -F "/tmp/upload/ssf_status.stream" | grep -v grep | awk '{print $1}')"
	stop_status_kill_pid_list "国外状态详情流tail进程" "${pids}" "-15" || true

	pids="$(ps w | grep -F "/tmp/upload/ssc_status.stream" | grep -v grep | awk '{print $1}')"
	stop_status_kill_pid_list "状态详情流tail进程" "${pids}" "-15" || true

	pids="$(ps w | grep -F "sh /koolshare/scripts/ss_status_ws.sh" | grep -v grep | awk '{print $1}')"
	stop_status_kill_pid_list "状态详情流脚本" "${pids}" "-15" || true

	stop_status_kill_pidfile "status-tool daemon进程" "${status_daemon_pidfile}" || true
	stop_status_kill_pidfile "status-tool serve进程" "${status_serve_pidfile}" || true

	pids="$(ps w | grep -E '(^| )(/koolshare/bin/status-tool|/tmp/status-tool-serve) (daemon|serve|fancyss)( |$)' | grep -v grep | awk '{print $1}')"
	stop_status_kill_pid_list "status-tool残留进程" "${pids}" "-15" || true

	rm -f "${status_daemon_pidfile}" "${status_serve_pidfile}" "${status_daemon_state}" "${status_daemon_legacy}" "${status_serve_socket}" "${status_serve_args_file}" >/dev/null 2>&1
	rm -rf "${status_ws_lock_dir}" >/dev/null 2>&1
	rm -rf "${status_http_lock_dir}" >/dev/null 2>&1
	rm -rf /tmp/upload/ss_status.txt
}

check_frn_public_ip(){
	echo_date "开始代理出口ip检测..."

	local _use_socks=0
	if fss_socks_listener >/dev/null; then
		_use_socks=1
		echo_date "检测方式1：socks5"
	else
		echo_date "检测方式2：透明代理"
	fi
	
	if [ -z "${REMOTE_IP_FRN}" ];then
		local race_dir="/tmp/fss_frn_ip.$$"
		local _curl_bin="/koolshare/bin/curl-fancyss" _ip_flag="-4"
		local pids="" idx=0 url _w=0 _f _p _cpid _max_ticks _has_usleep=0 _alive
		[ -x "${_curl_bin}" ] || _curl_bin="curl"
		ipv6_proxy_enabled && _ip_flag=""
		rm -rf "${race_dir}" >/dev/null 2>&1
		mkdir -p "${race_dir}" >/dev/null 2>&1
		for url in "http://ip.sb" "https://icanhazip.com/" "https://ipecho.net/plain"; do
			idx=$((idx + 1))
			(
				exec >/dev/null 2>&1
				_out="${race_dir}/${idx}.out"
				_pidf="${race_dir}/${idx}.pid"
				if [ "${_use_socks}" = "1" ]; then
					env -i PATH="${PATH}" "${_curl_bin}" ${_ip_flag} -s -x socks5h://127.0.0.1:23456 -m 4 "${url}" >"${_out}" 2>/dev/null &
				else
					env -i PATH="${PATH}" "${_curl_bin}" ${_ip_flag} -s -m 4 "${url}" >"${_out}" 2>/dev/null &
				fi
				_cpid=$!
				printf '%s\n' "${_cpid}" >"${_pidf}"
				wait "${_cpid}" 2>/dev/null || exit 1
				_raw=$(tr -d '\r\n \t' <"${_out}" 2>/dev/null)
				_ip=$(__valid_ip "${_raw}")
				[ -n "${_ip}" ] || exit 1
				printf '%s|%s\n' "${url}" "${_ip}" >"${race_dir}/${idx}.tmp"
				mv -f "${race_dir}/${idx}.tmp" "${race_dir}/${idx}.ok"
			) 8>&- 9>&- &
			pids="${pids} $!"
		done
		usleep 1 >/dev/null 2>&1 && _has_usleep=1
		if [ "${_has_usleep}" = "1" ]; then
			_max_ticks=90
		else
			_max_ticks=6
		fi
		while [ "${_w}" -lt "${_max_ticks}" ]; do
			for _f in "${race_dir}"/*.ok; do
				if [ -s "${_f}" ]; then
					IFS='|' read -r REMOTE_IP_FRN_SRC REMOTE_IP_FRN < "${_f}"
					break 2
				fi
			done
			_alive=0
			for _p in ${pids}; do
				if kill -0 "${_p}" 2>/dev/null; then
					_alive=1
					break
				fi
			done
			if [ "${_alive}" = "0" ]; then
				for _f in "${race_dir}"/*.ok; do
					if [ -s "${_f}" ]; then
						IFS='|' read -r REMOTE_IP_FRN_SRC REMOTE_IP_FRN < "${_f}"
						break
					fi
				done
				break
			fi
			if [ "${_has_usleep}" = "1" ]; then
				usleep 50000 2>/dev/null || sleep 1
			else
				sleep 1
			fi
			_w=$((_w + 1))
		done
		for _f in "${race_dir}"/*.pid; do
			if [ -s "${_f}" ]; then
				read -r _cpid < "${_f}"
				[ -n "${_cpid}" ] && kill "${_cpid}" >/dev/null 2>&1 || true
			fi
		done
		for _p in ${pids}; do
			kill "${_p}" >/dev/null 2>&1 || true
		done
		for _p in ${pids}; do
			wait "${_p}" >/dev/null 2>&1 || true
		done
		rm -rf "${race_dir}" >/dev/null 2>&1
	fi

	if [ -n "${REMOTE_IP_FRN}" ];then
		local _frn_rc=2
		__valid_ip46 "${REMOTE_IP_FRN}"
		_frn_rc=$?
		if [ "${_frn_rc}" = "0" ]; then
			# ipv4
			ipset test chnroute ${REMOTE_IP_FRN} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 国外ip
				echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，属地：海外，来源：${REMOTE_IP_FRN_SRC}"
			else
				# 国内ip
				echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，属地：大陆，来源：${REMOTE_IP_FRN_SRC}"
			fi
		elif [ "${_frn_rc}" = "1" ]; then
			# ipv6
			echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，来源：${REMOTE_IP_FRN_SRC}"
		fi
	else
		echo_date "代理服务器出口地址检测失败！可能是以下原因："
		echo_date "---------------------------------------------------------"
		echo_date "1. 节点失效，请尝试更新订阅、更换节点"
		echo_date "2. 节点延迟较高，请尝试更换低延迟节点"
		if [ "${FDNS_OK_FLAG}" != "1" ];then
			echo_date "3. DNS解析失效，请尝试更换DNS方案"
		fi
		echo_date "插件将会继续运行，但是不保证代理工作正常！"
		echo_date "---------------------------------------------------------"
		# close_in_five flag
	fi


	# 检测节点解析结果
	if [ -z "${CURRENT_NODE_SERVER_RESOLVED_IP}" ] && [ -n "${ss_basic_server_orig}" ] && [ -n "$(is_domain "${ss_basic_server_orig}")" ]; then
		refresh_current_node_server_ip_runtime >/dev/null 2>&1 || true
	fi
	if [ -n "${CURRENT_NODE_SERVER_RESOLVED_IP}" ]; then
		local _res_rc=2
		__valid_ip46 "${CURRENT_NODE_SERVER_RESOLVED_IP}"
		_res_rc=$?
		if [ "${_res_rc}" = "0" ]; then
			# ipv4
			ipset test chnroute ${CURRENT_NODE_SERVER_RESOLVED_IP} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 国外ip
				ss_real_server_ip="${CURRENT_NODE_SERVER_RESOLVED_IP}"
				echo_date "节点服务器解析地址：${CURRENT_NODE_SERVER_RESOLVED_IP}，属地：海外，来源：${ss_basic_server_orig}"
			else
				# 国内ip
				ss_real_server_ip=""
				echo_date "节点服务器解析地址：${CURRENT_NODE_SERVER_RESOLVED_IP}，属地：大陆，来源：${ss_basic_server_orig}"
			fi
		elif [ "${_res_rc}" = "1" ]; then
			# ipv6
			ipset test chnroute6 ${CURRENT_NODE_SERVER_RESOLVED_IP} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 国外ip
				ss_real_server_ip="${CURRENT_NODE_SERVER_RESOLVED_IP}"
				echo_date "节点服务器解析地址：${CURRENT_NODE_SERVER_RESOLVED_IP}，属地：海外，来源：${ss_basic_server_orig}"
			else
				# 国内ip
				ss_real_server_ip=""
				echo_date "节点服务器解析地址：${CURRENT_NODE_SERVER_RESOLVED_IP}，属地：大陆，来源：${ss_basic_server_orig}"
			fi
		fi
	fi
}

finish_start(){
	# get foreign ip
	if [ "${ss_basic_nofrnipcheck}" != "1" ];then
		echo_date "---------------------------------------------------------"
		echo_date "所有服务和规则加载完毕，运行一些检测..."
		if [ -n "${async_frn_pid:-}" ]; then
			wait "${async_frn_pid}" >/dev/null 2>&1 || true
			async_frn_pid=""
			if [ -s "${async_frn_log:-}" ]; then
				cat "${async_frn_log}"
				rm -f "${async_frn_log}" >/dev/null 2>&1
				return 0
			fi
			rm -f "${async_frn_log}" >/dev/null 2>&1
		fi
		check_frn_public_ip
	fi
}

check_status() {
	dbus remove ss_basic_wait
	if [ "$ss_failover_enable" == "1" ]; then
		(
			sh /koolshare/scripts/ss_status_daemon.sh restart >/dev/null 2>&1
			echo "=========================================== start/restart ==========================================" >>/tmp/upload/ssf_status.txt
			echo "=========================================== start/restart ==========================================" >>/tmp/upload/ssc_status.txt
			sh /koolshare/scripts/ss_status_main.sh >/dev/null 2>&1 &
		) 8>&- 9>&- &
	else
		sh /koolshare/scripts/ss_status_daemon.sh restart >/dev/null 2>&1 8>&- 9>&- &
	fi

	(
		# 对一些域名进行预解析，如果本地有解析缓存，解析没有走路由器，则ipset没有写入导致无法走代理，所以一些域名可以预解析一次
		run_bg dnsclient -46 -t 5 -i 2 @127.0.0.1 openai.com
		run_bg dnsclient -46 -t 5 -i 2 @127.0.0.1 chat.openai.com
		run_bg dnsclient -46 -t 5 -i 2 @127.0.0.1 stun.syncthing.net
	)&

}

disable_ss() {
	fss_require_iptables || return 1
	stop_ipv6_defer_watcher
	rm -f "$WAN_STATE" "$FSS_APPLY_STATE" "${FSS_IPV6_DEFER_FLAG}"
	echo_date ======================= 梅林固件 - 【科学上网】 ========================
	echo_date
	echo_date ------------------------- 关闭【科学上网】 -----------------------------
	ss_pre_stop
	set_skin
	dbus remove ss_basic_server_ip
	stop_status
	stop_ws
	kill_process
	remove_ss_trigger_job
	remove_ss_reboot_job
	restore_conf 1
	restart_dnsmasq
	flush_iptables
	flush_ipset
	kill_cron_job
	rm -rf /tmp/upload/fancyss_node_name.txt
	dbus remove ss_basic_tri_reboot_time
	dbus remove ss_basic_server_resolv
	dbus remove ss_basic_server_resolv_user
	dbus remove ss_basic_lastru
	dbus set ss_basic_status="0"
	echo_date ------------------------ 【科学上网】已关闭 ----------------------------
}

apply_ss() {
	echo_date ======================= 梅林固件 - 【科学上网】 ========================
	echo_date
	fss_require_iptables || return 1
	prepare_acl_rules || return 1
	fss_init_acl_context
	local startup_signature
	startup_signature=$(apply_settings_signature) || startup_signature=""
	rm -f "$FSS_APPLY_STATE"
	local shunt_hot_restart="0"
	local shunt_prev_xray_json=""

	if [ "${ss_basic_status}" == "1" ];then
		if shunt_hot_restart_eligible; then
			shunt_prev_xray_json="/tmp/fss_shunt_prev_xray.json.$$"
			cp -f /koolshare/ss/xray.json "${shunt_prev_xray_json}" >/dev/null 2>&1 || shunt_prev_xray_json=""
			if [ -s "${shunt_prev_xray_json}" ]; then
				shunt_hot_restart="1"
				echo_date "[hot-reload] 检测到当前使用 Xray 客户端，将在新配置生成后判断是否可保留当前 xray 进程。"
			fi
		fi
		echo_date ------------------------- 关闭【科学上网】 -----------------------------
		ss_pre_stop
		stop_status
		if [ "${shunt_hot_restart}" != "1" ]; then
			kill_process
		else
			stop_dns_process >/dev/null 2>&1 || true
		fi
		remove_ss_trigger_job
		remove_ss_reboot_job
		if [ "${ss_basic_notimecheck}" = "1" ] || { [ "${ss_basic_type}" != "3" ] && [ "${ss_basic_type}:${ss_basic_xray_use_json}" != "4:1" ]; }; then
			restore_conf 0 1
		else
			rm -f /tmp/.fss_dnsmasq_applied.sig
			restore_conf 0 0
			restart_dnsmasq
		fi
		flush_iptables
		flush_ipset --keep-chnroute
		kill_cron_job
	fi
	# pre-start
	echo_date ------------------------- 启动【科学上网】 -----------------------------
	# start
	FSS_SKIP_XRAY_PORT_CLEANUP=""
	[ "${shunt_hot_restart}" = "1" ] && FSS_SKIP_XRAY_PORT_CLEANUP="1"
	prepare_system
	resolv_server_ip
	local async_airport_pid=""
	local async_airport_file="/tmp/fss_airport_dns.$$"
	local async_airport_rc="/tmp/fss_airport_dns.$$.rc"
	local async_ip_pid=""
	local async_ip_file="/tmp/fss_node_ip.$$"
	rm -f "${async_airport_file}" "${async_airport_rc}" "${async_ip_file}" "${async_ip_file}.log" >/dev/null 2>&1
	if [ "${AIRPORT_DNS_ACTIVE}" = "1" ] && [ "${ss_basic_dns_plan}" = "2" ]; then
		fss_require_dns_smartdns || true
		(
			smartdns_prepare_airport_servers >"${async_airport_file}" 2>/dev/null
			printf '%s\n' "$?" >"${async_airport_rc}"
		) 8>&- 9>&- &
		async_airport_pid=$!
	fi
	if [ -n "${ss_basic_server_orig}" ] && [ -n "$(is_domain "${ss_basic_server_orig}")" ]; then
		(
			local direct_dns="${ISP_DNS1:-}"
			[ -n "${direct_dns}" ] || direct_dns="223.5.5.5"
			local node_dns_family="-46"
			[ "${ss_basic_node_ipv4_only}" = "1" ] && node_dns_family="-4"
			local resolved_ip=""
			resolved_ip=$(run dnsclient ${node_dns_family} -t 1 -i 0 "@${direct_dns}" "${ss_basic_server_orig}" 2>/dev/null | head -n1)
			__valid_ip46 "${resolved_ip}" >/dev/null 2>&1
			local _rc=$?
			if [ "${_rc}" = "0" ] || { [ "${_rc}" = "1" ] && [ "${ss_basic_node_ipv4_only}" != "1" ]; }; then
				record_current_node_server_ip "${resolved_ip}" >/dev/null 2>&1 || true
				printf '%s\n' "${resolved_ip}" >"${async_ip_file}"
				echo_date "节点服务器域名运行时解析成功：${ss_basic_server_orig} -> ${resolved_ip}" >"${async_ip_file}.log"
			fi
		) 8>&- 9>&- &
		async_ip_pid=$!
	fi
	load_module
	creat_ipset
	# 生成代理主程序配置
	if [ "${ss_basic_mode}" = "7" ]; then
		creat_shunt_json
		add_white_black
	else
		add_white_black
		[ "${ss_basic_type}" == "0" ] && creat_xray_ss_json
		[ "${ss_basic_type}" == "1" ] && creat_ssr_json
		[ "${ss_basic_type}" == "3" ] && creat_vmess_json
		[ "${ss_basic_type}" == "4" ] && creat_vless_json
		[ "${ss_basic_type}" == "5" ] && creat_trojan_json
		[ "${ss_basic_type}" == "8" ] && creat_hy2_json
		[ "${ss_basic_type}" == "10" ] && creat_chain_json
	fi

	local prepped_airport_servers=""
	if [ -n "${async_airport_pid}" ]; then
		local airport_rc=1
		wait "${async_airport_pid}" >/dev/null 2>&1 || true
		[ -f "${async_airport_rc}" ] && read -r airport_rc <"${async_airport_rc}"
		[ "${airport_rc}" = "0" ] && prepped_airport_servers="$(cat "${async_airport_file}" 2>/dev/null || true)"
		rm -f "${async_airport_file}" "${async_airport_rc}" >/dev/null 2>&1
	fi

	local bootstrap_dns_first="0"
	local xray_wait_pending="0"
	if [ "${ss_basic_mode}" = "7" ] && [ "${shunt_hot_restart}" != "1" ] && ! should_bootstrap_dns_before_proxy; then
		# Overlap Xray binary unpack/startup with dnsmasq + DNS startup when node is IP-based.
		start_xray_launch
		xray_wait_pending="1"
		restart_dnsmasq_if_needed
		start_dns_x "${prepped_airport_servers}" || { close_in_five flag; return 1; }
		bootstrap_dns_first="1"
	elif should_bootstrap_dns_before_proxy; then
		bootstrap_dns_first="1"
		restart_dnsmasq_if_needed
		start_dns_x "${prepped_airport_servers}" || { close_in_five flag; return 1; }
		if [ -n "${async_ip_pid}" ]; then
			wait "${async_ip_pid}" >/dev/null 2>&1 || true
			async_ip_pid=""
		fi
		if [ ! -s "${async_ip_file}" ] && [ -n "${ss_basic_server_orig}" ] && [ -n "$(is_domain "${ss_basic_server_orig}")" ]; then
			(
				if refresh_current_node_server_ip_runtime >"${async_ip_file}.log" 2>&1; then
					printf '%s\n' "${CURRENT_NODE_SERVER_RESOLVED_IP}" >"${async_ip_file}"
				fi
			) 8>&- 9>&- &
			async_ip_pid=$!
		fi
	fi

	# 开启代理主程序
	if [ "${ss_basic_mode}" = "7" ]; then
		if [ "${xray_wait_pending}" = "1" ]; then
			wait_xray_ready "/koolshare/ss/xray.json"
		elif [ "${shunt_hot_restart}" = "1" ] && shunt_configs_equivalent "${shunt_prev_xray_json}" "/koolshare/ss/xray.json"; then
			echo_date "[hot-reload] 检测到 xray 配置未变化，保留当前 xray 进程并复用已有运行时统计。"
			type fss_shunt_start_protocol_sidecars >/dev/null 2>&1 && fss_shunt_start_protocol_sidecars >/dev/null 2>&1 || true
		else
			if [ "${shunt_hot_restart}" = "1" ]; then
				echo_date "[hot-reload] 检测到 xray 配置已变化，回退为重启 xray 主进程。"
				FSS_SKIP_XRAY_PORT_CLEANUP=""
				kill_process
				bootstrap_dns_first="0"
			fi
			start_xray_launch
			if [ "${bootstrap_dns_first}" != "1" ]; then
				restart_dnsmasq_if_needed
				start_dns_x "${prepped_airport_servers}" || { close_in_five flag; return 1; }
				bootstrap_dns_first="1"
			fi
			wait_xray_ready "/koolshare/ss/xray.json"
		fi
	else
		case "${ss_basic_type}" in
		0|3|4|5|8|10)
			if [ "${shunt_hot_restart}" = "1" ] && shunt_configs_equivalent "${shunt_prev_xray_json}" "/koolshare/ss/xray.json"; then
				echo_date "[hot-reload] 检测到 xray 配置未变化，保留当前 xray 进程。"
				[ "${ss_basic_type}" = "10" ] && start_single_chain_relay_sidecar
				if [ "${FSS_SINGLE_OBFS_NEED_START:-0}" = "1" ]; then
					if [ -x /koolshare/ss/start-obfs.sh ] && [ -s "${FSS_SINGLE_OBFS_STAGE:-}" ] && cmp -s "${FSS_SINGLE_OBFS_STAGE}" /koolshare/ss/start-obfs.sh && wan_ss_obfs_ready >/dev/null 2>&1; then
						rm -f "${FSS_SINGLE_OBFS_STAGE}" >/dev/null 2>&1
						FSS_SINGLE_OBFS_STAGE=""
					else
						echo_date "[hot-reload] SS TLS 混淆参数已变化或辅助进程未就绪，重新启动 simple-obfs 辅助进程。"
						stop_ss_obfs_helper
						publish_ss_obfs_helper || return 1
						start_ss_obfs_helper 1 || return 1
					fi
				fi
			else
				if [ "${shunt_hot_restart}" = "1" ]; then
					echo_date "[hot-reload] 检测到 xray 配置已变化，回退为重启 xray 主进程。"
					FSS_SKIP_XRAY_PORT_CLEANUP=""
					kill_process
					bootstrap_dns_first="0"
				fi
				if [ "${FSS_SINGLE_OBFS_NEED_START:-0}" = "1" ]; then
					publish_ss_obfs_helper || return 1
					start_ss_obfs_helper 1 || return 1
				fi
				[ "${ss_basic_type}" = "10" ] && start_single_chain_relay_sidecar
				[ "${ss_basic_type}" = "5" ] && start_trojan
				[ "${ss_basic_type}" = "8" ] && start_hy2
				case "${ss_basic_type}" in 0|3|4|10) start_xray ;; esac
			fi
			;;
		1|6|7|9)
			if [ "${shunt_hot_restart}" = "1" ]; then
				FSS_SKIP_XRAY_PORT_CLEANUP=""
				kill_process
				bootstrap_dns_first="0"
			fi
			[ "${ss_basic_type}" = "1" ] && start_ssr_redir
			[ "${ss_basic_type}" = "6" ] && start_naive
			[ "${ss_basic_type}" = "7" ] && start_tuic
			[ "${ss_basic_type}" = "9" ] && start_anytls
			;;
		esac
	fi

	if [ "${bootstrap_dns_first}" != "1" ]; then
		restart_dnsmasq_if_needed
		start_dns_x "${prepped_airport_servers}" || { close_in_five flag; return 1; }
	fi

	if [ -n "${async_ip_pid}" ] || [ -f "${async_ip_file}" ] || [ -f "${async_ip_file}.log" ]; then
		[ -z "${async_ip_pid}" ] || wait "${async_ip_pid}" >/dev/null 2>&1 || true
		[ -s "${async_ip_file}.log" ] && cat "${async_ip_file}.log"
		if [ -s "${async_ip_file}" ]; then
			read -r CURRENT_NODE_SERVER_RESOLVED_IP < "${async_ip_file}"
			CURRENT_NODE_SERVER_RESOLVED_HOST="${ss_basic_server_orig}"
		elif should_bootstrap_dns_before_proxy; then
			echo_date "节点服务器域名运行时解析失败，将继续启动代理主程序，并等待客户端后续自行解析。"
		fi
		rm -f "${async_ip_file}" "${async_ip_file}.log" >/dev/null 2>&1
	fi

	get_proxy_server_ip
	local async_frn_pid=""
	local async_frn_log="/tmp/fss_frn_ip_log.$$"
	rm -f "${async_frn_log}" >/dev/null 2>&1
	if [ "${ss_basic_nofrnipcheck}" != "1" ] && fss_socks_listener >/dev/null; then
		( check_frn_public_ip ) >"${async_frn_log}" 2>&1 8>&- 9>&- &
		async_frn_pid=$!
	fi
	load_iptables
	#restart_dnsmasq
	local post_bg_pid=""
	local post_bg_log="/tmp/fss_post_bg.$$.log"
	rm -f "${post_bg_log}" >/dev/null 2>&1
	(
		auto_start
		write_cron_job
		set_ss_reboot_job
		write_numbers
		if fss_runtime_uses_xray_client && [ -x "/koolshare/scripts/ss_shunt_hot_reload.sh" ]; then
			sh /koolshare/scripts/ss_shunt_hot_reload.sh seed >/dev/null 2>&1 || true
		fi
	) >"${post_bg_log}" 2>&1 8>&- 9>&- &
	post_bg_pid=$!
	finish_start
	if [ -n "${fss_trial_node:-}" ]; then
		failover_accept || { wait "${post_bg_pid}" >/dev/null 2>&1 || true; rm -f "${post_bg_log}" >/dev/null 2>&1; return 1; }
	fi
	wait "${post_bg_pid}" >/dev/null 2>&1 || true
	[ -s "${post_bg_log}" ] && cat "${post_bg_log}"
	rm -f "${post_bg_log}" >/dev/null 2>&1
	ss_post_start
	check_status
	(umask 077; fss_wan_signature >"$WAN_STATE.$$" && mv -f "$WAN_STATE.$$" "$WAN_STATE")
	# store current status
	dbus set ss_basic_status="1"
	save_apply_signature "$startup_signature" || echo_date "配置基线保存失败，下次将完整应用。"
	start_ipv6_defer_watcher
	echo_date ------------------------ 【科学上网】 启动完毕 ------------------------
	FSS_SKIP_XRAY_PORT_CLEANUP=""
	rm -f "${shunt_prev_xray_json}" >/dev/null 2>&1
}

apply_ss_by_nat() {
	fss_require_iptables || return 1
	# 1. 开机的时候会触发，此时其它组件都没有准备，需要开启
	# 2. 防火墙重启，重新拨号等会触发，此时其它组件都是ok的，只需要重启iptables
	echo_date ======================= 梅林固件 - 【科学上网】 ========================
	echo_date
	echo_date "restart by nat!"
	prepare_acl_rules || return 1
	flush_iptables
	load_iptables
	echo_date
	echo_date ------------------------ 【科学上网】 启动完毕 ------------------------
}

pick_start_stop_daemon(){
	for candidate in /sbin/start-stop-daemon /usr/sbin/start-stop-daemon /bin/start-stop-daemon /usr/bin/start-stop-daemon
	do
		[ -x "${candidate}" ] && {
			echo "${candidate}"
			return 0
		}
	done
	return 1
}

force_kill_pid(){
	local pid="$1"
	[ -n "${pid}" ] || return 0
	kill "${pid}" >/dev/null 2>&1
	sleep 1
	kill -9 "${pid}" >/dev/null 2>&1
}

get_ws_master_pid(){
	local pid=""
	if [ -f "${WS_PIDFILE}" ];then
		pid=$(cat "${WS_PIDFILE}" 2>/dev/null)
		if [ -n "${pid}" ] && kill -0 "${pid}" >/dev/null 2>&1; then
			echo "${pid}"
			return 0
		fi
	fi
	pid=$(ps w | grep -F "/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket" | grep -v grep | awk 'NR==1{print $1}')
	[ -n "${pid}" ] && echo "${pid}"
}

cleanup_ws_shells_once(){
	local active_ws_pid="$1"
	local pid=""
	local ppid=""
	[ -n "${active_ws_pid}" ] || active_ws_pid="$(get_ws_master_pid)"
	ps w | grep -E '(/bin/sh|[[:space:]]sh)[[:space:]]+/koolshare/ss/websocket([[:space:]]|$)' | grep -v grep | awk '{print $1}' | while read -r pid
	do
		[ -n "${pid}" ] || continue
		ppid="$(sed -n 's/^PPid:[[:space:]]*//p' "/proc/${pid}/status" 2>/dev/null | sed -n '1p')"
		if [ -n "${active_ws_pid}" ] && [ "${ppid}" = "${active_ws_pid}" ]; then
			continue
		fi
		force_kill_pid "${pid}"
	done
}

sync_ws_pidfile(){
	local active_ws_pid="$1"
	[ -n "${active_ws_pid}" ] || active_ws_pid="$(get_ws_master_pid)"
	if [ -n "${active_ws_pid}" ]; then
		echo "${active_ws_pid}" > "${WS_PIDFILE}" 2>/dev/null || true
	else
		rm -f "${WS_PIDFILE}" >/dev/null 2>&1 || true
	fi
}

start_ws(){
	local ssd=""
	local active_ws_pid=""
	active_ws_pid="$(get_ws_master_pid)"
	if [ -z "${active_ws_pid}" ] && [ -x "/koolshare/bin/websocketd" -a -f "/koolshare/ss/websocket" ];then
		ssd="$(pick_start_stop_daemon 2>/dev/null)"
		rm -f "${WS_PIDFILE}" >/dev/null 2>&1 || true
		if [ -n "${ssd}" ]; then
			"${ssd}" -S -q -b -m -p "${WS_PIDFILE}" -x /koolshare/bin/websocketd -- --port=803 /koolshare/ss/websocket
		else
			/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket >/tmp/upload/websocketd.log 2>&1 &
			echo $! > "${WS_PIDFILE}"
		fi
	fi
	active_ws_pid="$(get_ws_master_pid)"
	sync_ws_pidfile "${active_ws_pid}"
	cleanup_ws_shells_once "${active_ws_pid}"
}

stop_ws(){
	local active_ws_pid=""
	active_ws_pid="$(get_ws_master_pid)"
	sync_ws_pidfile "${active_ws_pid}"
	cleanup_ws_shells_once "${active_ws_pid}"
}

# =========================================================================


handle_wan_event() {
	ss_basic_status=$(dbus get ss_basic_status)
	fss_base_load_current_node_env
	refresh_runtime_context
	check_internet6_pre
	if [ -f "${FSS_IPV6_DEFER_FLAG}" ] && [ "${INTERNET6}" = "1" ]; then
		echo_date "检测到路由器IPv6已就绪，正在自动启用IPv6透明代理..."
		apply_ss
	elif [ -n "$FSS_WAN_IF" ] && [ -d "/sys/class/net/$FSS_WAN_IF" ] && [ -s "$WAN_STATE" ] && [ "$(cat "$WAN_STATE")" = "$(fss_wan_signature)" ] && wan_services_ready; then
		check_internet || return 1
		apply_ss_by_nat
	else
		echo_date "活动 WAN 或代理/DNS 运行状态已变化，重新应用配置。"
		apply_ss
	fi
}

apply_saved_settings() {
	case "$scope" in *acl*)
		fss_init_acl_context
		case "$ss_basic_type" in
		1|7|9)
			if [ "$mangle" = 1 ] && ! fss_named_listener udp 3333 ipt2socks >/dev/null; then scope=full; fi ;;
		esac ;;
	esac
	case "$scope" in
	full)
		apply_progress full
		rm -f "$FSS_FAILOVER_RETRY"
		start_ws
		apply_ss
		return $? ;;
	esac
	lan_ipaddr=$(nvram get lan_ipaddr)
	apply_planned_scopes
}

case "$SERVICE_ACTION" in
apply)
	failover_commit_pending recovery && apply_saved_settings
	rc=$?
	unset_lock
	exit "$rc"
	;;
failover)
	exec 1000>"$LOCK_FILE"
	flock -n 1000 || exit 0
	if [ -n "$(dbus get ss_failover_pending)" ]; then
		# Finish an interrupted verified swap, then align the live core with disk.
		failover_commit_pending recovery && {
			if [ "$(dbus get ss_basic_enable)" = 1 ]; then handle_wan_event; fi
		}
	else
		failover_switch "$2" "$3" "$4"
	fi >>"$LOG_FILE" 2>&1
	rc=$?
	unset_lock
	exit "$rc"
	;;
start|start_nat)
	set_lock
	failover_commit_pending recovery || { unset_lock; exit 1; }
	rc=0
	if [ "$(dbus get ss_basic_enable)" = 1 ]; then
		[ "$SERVICE_ACTION" != start ] || start_ws
		event_log=/tmp/upload/ss_wan_log.txt
		[ "$SERVICE_ACTION" != start_nat ] || event_log=/tmp/upload/ss_nat_log.txt
		# Retain the worker status through tee. The parent owns the hook lock.
		event_rc=/var/run/fancyss-wan-event.rc
		rm -f "$event_rc"
		( (unset_lock(){ :; }; handle_wan_event); result=$?; umask 077; echo "$result" >"$event_rc" ) 2>&1 |
			tee -a "$LOG_FILE" "$event_log"
		read -r rc <"$event_rc" || rc=1
		rm -f "$event_rc"
		echo XU6J03M6 | tee -a "$LOG_FILE"
	fi
	unset_lock
	exit "$rc"
	;;
stop)
	set_lock
	rm -f "$FSS_FAILOVER_RETRY"
	disable_ss
	echo_date
	echo_date "你已经成功关闭科学上网服务~"
	echo_date "See you again!"
	echo_date
	echo_date ======================= 梅林固件 - 【科学上网】 ========================
	unset_lock
	;;
restart)
	# start/restart by web or user
	set_lock
	failover_commit_pending recovery || { unset_lock; exit 1; }
	rm -f "$FSS_FAILOVER_RETRY"
	start_ws
	apply_ss
	rc=$?
	echo_date
	echo_date "Across the Great Wall we can reach every corner in the world!"
	echo_date
	echo_date ======================= 梅林固件 - 【科学上网】 ========================
	unset_lock
	exit "$rc"
	;;
flush_nat)
		set_lock
		fss_require_iptables && flush_iptables
		unset_lock
		;;
restart_chinadns_ng)
	fss_require_dns_chinadns && start_chinadns_ng
	;;
refresh_node_direct_dns)
	set_lock
	refresh_node_direct_dns
	refresh_status=$?
	unset_lock
	exit "${refresh_status}"
	;;
reload_dns)
	set_lock
	if reload_dns_runtime; then
		acknowledge_dns_settings >/dev/null 2>&1 || true
		rc=0
	else
		rc=$?
	fi
	unset_lock
	exit "$rc"
	;;
reload_smartdns_cache)
	set_lock
	fss_require_dns_smartdns && reload_smartdns_cache "$2"
	reload_status=$?
	unset_lock
	exit "${reload_status}"
	;;
reload_chinadns_cache)
	set_lock
	fss_require_dns_chinadns && reload_chinadns_cache "$2" "$3"
	reload_status=$?
	unset_lock
	exit "${reload_status}"
	;;
esac
