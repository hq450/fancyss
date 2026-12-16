#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

SERVICE_ACTION=$1

# Preparation precedes rule recovery, loading node data and stopping live services.
. /koolshare/scripts/ss_jq.sh
case "$1" in
restart|apply|start|start_nat|failover)
	if { [ "$SERVICE_ACTION" = restart ] || [ "$(dbus get ss_basic_enable)" = 1 ]; } && ! PATH=/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin fss_prepare_jq; then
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
		( FSS_BASE_EAGER_NODE_ENV=0; FSS_BASE_SKIP_SHUNT_SOURCE=1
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
source /koolshare/scripts/ss_base.sh
unset FSS_BASE_EAGER_NODE_ENV
unset FSS_BASE_SKIP_SHUNT_SOURCE
unset fss_trial_node
. /koolshare/scripts/ss_failover.sh
NEW_PATH=$(echo $PATH|tr ':' '\n'|sed '/opt/d;/mmc/d'|awk '!a[$0]++'|tr '\n' ':'|sed '$ s/:$//')
export PATH=${NEW_PATH}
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
	[ -n "${THREAD}" ] || THREAD=$(grep -c '^processor' /proc/cpuinfo)
	dbus set ss_basic_version_local=$(cat /koolshare/ss/version)
	fss_wan_refresh
	echo_date "活动 WAN${FSS_WAN_UNIT}：接口 ${FSS_WAN_IF:-未知}，运营商 DNS：$(echo $FSS_WAN_DNS)"
	lan_ipaddr=$(nvram get lan_ipaddr)
	ip_prefix_hex=$(nvram get lan_ipaddr | awk -F "." '{printf ("0x%02x", $1)} {printf ("%02x", $2)} {printf ("%02x", $3)} {printf ("00/0xffffff00\n")}')
	WAN_ACTION=$(ps | grep /jffs/scripts/wan-start | grep -v grep)
	NAT_ACTION=$(ps | grep /jffs/scripts/nat-start | grep -v grep)
	WEB_ACTION=$(ps | grep "ss_config.sh" | grep -v grep)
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

refresh_schema2_secret_fields() {
	local current_node_id=""
	local raw_password=""

	[ "$(fss_detect_storage_schema)" = "2" ] || return 0
	current_node_id="$(fss_get_current_node_id 2>/dev/null)"
	[ -n "${current_node_id}" ] || return 0

	case "${ss_basic_type}" in
	0|1)
		raw_password="$(fss_get_node_field_plain "${current_node_id}" password 2>/dev/null)"
		if [ -n "${raw_password}" ] && [ "${raw_password}" != "${ss_basic_password}" ]; then
			ss_basic_password="${raw_password}"
		fi
		;;
	9)
		raw_password="$(fss_get_node_field_plain "${current_node_id}" anytls_pass 2>/dev/null)"
		if [ -n "${raw_password}" ] && [ "${raw_password}" != "${ss_basic_anytls_pass}" ]; then
			ss_basic_anytls_pass="${raw_password}"
		fi
		;;
	esac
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

set_skin(){
	local UI_TYPE=ASUSWRT
	local SC_SKIN=$(nvram get sc_skin)
	local TS_FLAG=$(grep -o "2ED9C3" /www/css/difference.css 2>/dev/null|head -n1)
	local ROG_FLAG=$(cat /www/form_style.css|grep -A1 ".tab_NW:hover{"|grep "background"|sed 's/,//g'|grep -o "2071044")
	local TUF_FLAG=$(cat /www/form_style.css|grep -A1 ".tab_NW:hover{"|grep "background"|sed 's/,//g'|grep -o "D0982C")
	local WRT_FLAG=$(cat /www/form_style.css|grep -A1 ".tab_NW:hover{"|grep "background"|sed 's/,//g'|grep -o "4F5B5F")
	if [ -n "${TS_FLAG}" ];then
		UI_TYPE="TS"
	else
		if [ -n "${TUF_FLAG}" ];then
			UI_TYPE="TUF"
		fi
		if [ -n "${ROG_FLAG}" ];then
			UI_TYPE="ROG"
		fi
		if [ -n "${WRT_FLAG}" ];then
			UI_TYPE="ASUSWRT"
		fi
	fi
	if [ -z "${SC_SKIN}" -o "${SC_SKIN}" != "${UI_TYPE}" ];then
		nvram set sc_skin="${UI_TYPE}"
		nvram commit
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

test_xray_conf(){
	#uset _test_ret
	local conf=$1
	local xray_asset_dir=""
	echo_date "测试xray配置文件..."
	if [ "$(get_runtime_proxy_mode)" = "7" ] && type fss_shunt_xray_asset_dir >/dev/null 2>&1; then
		xray_asset_dir="$(fss_shunt_xray_asset_dir 2>/dev/null || true)"
	fi
	if [ -n "${xray_asset_dir}" ]; then
		local test_ret=$(run env "xray.location.asset=${xray_asset_dir}" /koolshare/bin/xray run -config="${conf}" -test 2>&1)
	else
		local test_ret=$(run /koolshare/bin/xray run -config="${conf}" -test 2>&1)
	fi
	local ret_1=$(echo "$test_ret" | grep "Configuration OK.")
	local ret_2=$(echo "$test_ret" | grep "does not support fingerprint")
	#local ret_2=$(echo $test_ret | grep "Old version of XTLS does not support fingerprint")
	if [ -n "${ret_1}" ]; then
		# test OK
		_test_ret=${ret_1}
		return 0
	elif [ -n "${ret_2}" ];then
		# fingerprint should be deleted
		_test_ret=${ret_2}
		return 2
	else
		# test faild
		_test_ret=${test_ret}
		return 1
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
		if [ "${ss_basic_nochnipcheck}" != "1" ];then
			REMOTE_IP_OUT_SRC="worldtimeapi.org"
			REMOTE_IP_OUT=$(echo ${RET}|run jq -r '.client_ip')
		fi
		local TIMESTAMP_SOURCE="worldtimeapi.org"
		local SERVER_TIMESTAMP=$(echo ${RET}|run jq -r '.unixtime')
		if [ "${SERVER_TIMESTAMP}" == "null" ];then
			local SERVER_TIMESTAMP=""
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

ipv6_proxy_enabled() {
	[ "${ss_basic_proxy_ipv6}" == "1" ]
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
		echo_date "+ 检测到路由器当前没有可用的IPv6全局地址，无法开启IPv6透明代理！ +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
		return 0
	fi

	check_internet6
	if [ "${INTERNET6}" != "1" ];then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+ 检测到路由器当前无法正常访问IPv6公网，无法开启IPv6透明代理！ +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		disable_ipv6_proxy_runtime
		echo_date "↪ 已自动关闭IPv6代理开关，回退到纯IPv4代理模式继续运行。"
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
	
	# 5.3 判断
	ensure_runtime_base_rules >/dev/null 2>&1 || true
	local ISCHN_OUT=$(awk -F'[./]' -v ip=${REMOTE_IP_OUT} '{for (i=1;i<=int($NF/8);i++){a=a$i"."} if (index(ip, a)==1){split( ip, A, ".");b=int($NF/8);if (A[b+1]<($(NF+b-4)+2^(8-$NF%8))&&A[b+1]>=$(NF+b-4)) print ip,"belongs to",$0} a=""}' /tmp/chnroute.txt 2>/dev/null)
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
	if [ "$(nvram get sw_mode)" != "1" ]; then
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

	# 9. 用户自定义的dns不需要，新固件这里已经不管用了
	if [ -n "$(nvram get dhcp_dns1_x)" ]; then
		nvram unset dhcp_dns1_x
		nvram commit
	fi
	if [ -n "$(nvram get dhcp_dns2_x)" ]; then
		nvram unset dhcp_dns2_x
		nvram commit
	fi
	# 这些值，如果等1，则重设置为0
	if [ "$(nvram get dns_fwd_local)" == "1" ]; then
		nvram set dns_fwd_local=0
		nvram commit
	fi
	if [ "$(nvram get dns_norebind)" == "1" ]; then
		nvram set dns_norebind=0
		nvram commit
	fi
	if [ "$(nvram get dnssec_enable)" == "1" ]; then
		nvram set dnssec_enable=0
		nvram commit
	fi
	if [ "$(nvram get dnspriv_enable)" == "1" ]; then
		nvram set dnspriv_enable=0
		nvram commit
	fi

	if [ "${ss_basic_type}" == "0" ];then
		echo_date "ℹ️使用Xray-core运行ss协议节点..."
		SS_CONFIG_TEMP="/tmp/xray_tmp.json"
		SS_CONFIG_FILE="/koolshare/ss/xray.json"
	fi

	
	if [ "${ss_basic_type}" == "3" ];then
		echo_date "ℹ️使用Xray-core运行vmess协议节点..."
		VCORE_NAME=Xray
		VMESS_CONFIG_TEMP="/tmp/xray_tmp.json"
		VMESS_CONFIG_FILE="/koolshare/ss/xray.json"
	fi

	if [ "${ss_basic_type}" == "4" ];then
		VLESS_CONFIG_TEMP="/tmp/xray_tmp.json"
		VLESS_CONFIG_FILE="/koolshare/ss/xray.json"
	fi

	# 11. set tcore (trojan core) name
	if [ "${ss_basic_type}" == "5" ];then
		echo_date "ℹ️使用Xray-core运行trojan协议节点..."
		TROJAN_CONFIG_TEMP="/tmp/xray_tmp.json"
		TROJAN_CONFIG_FILE="/koolshare/ss/xray.json"
	fi

	# 11. set hy2 core name
	if [ "${ss_basic_type}" == "8" ];then
		echo_date "ℹ️使用Xray-core运行hysteia2协议节点..."
		HY2_CONFIG_TEMP="/tmp/xray_tmp.json"
		HY2_CONFIG_FILE="/koolshare/ss/xray.json"
	fi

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

get_lan_cidr() {
	local netmask=$(nvram get lan_netmask)
	local x=${netmask##*255.}
	set -- 0^^^128^192^224^240^248^252^254^ $(((${#netmask} - ${#x}) * 2)) ${x%%.*}
	x=${1%%$3*}
	suffix=$(($2 + (${#x} / 4)))
	#prefix=`nvram get lan_ipaddr | cut -d "." -f1,2,3`
	echo $lan_ipaddr/$suffix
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

get_tproxy_port4() {
	echo "3333"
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
	ss_basic_server_resolv_mode="1"
	dbus set ss_basic_server_resolv_mode="1"
	dbus remove ss_basic_server_resolv
	dbus remove ss_basic_server_resolv_user
	dbus remove ss_basic_lastru
}

clear_current_node_server_ip() {
	unset CURRENT_NODE_SERVER_RESOLVED_IP
	unset CURRENT_NODE_SERVER_RESOLVED_HOST
	unset ss_basic_server_ip
	unset ss_basic_server_ip_host
	dbus remove ss_basic_server_ip
	dbus remove ss_basic_server_ip_host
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
		relay_server="$(printf '%s' "${json_text}" | run jq -r '(.server // .relay.server) // empty' 2>/dev/null)"
		{
			read -r host
			read -r port
		} <<-EOF
		$(extract_tuic_server_host_port "${relay_server}")
		EOF
		local pinned_ip="$(printf '%s' "${json_text}" | run jq -r '(.ip // .relay.ip) | select(type=="string" and length>0)' 2>/dev/null)"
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

current_node_server_is_domain_target() {
	resolve_current_node_server_meta
	[ -n "${CURRENT_NODE_SERVER_HOST}" ] || return 1
	[ -n "$(is_domain "${CURRENT_NODE_SERVER_HOST}")" ]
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
	# Refresh domain/policy targets first so smartdns_prepare_airport_servers sees the latest partition.
	case "${ss_basic_enable}:${ss_basic_dns_plan}" in
	1:1|1:2)
		fss_require_base_dns || return 1
		refresh_node_direct_domain_file || return 1
		if [ "${ss_basic_dns_plan}" = "2" ] && [ "${AIRPORT_DNS_ACTIVE}" = "1" ]; then
			airport_servers=$(smartdns_prepare_airport_servers) || return 1
		fi
		;;
	*) refresh_node_direct_domain_file; return $? ;;
	esac
	stop_dns_process
	restart_dnsmasq
	start_dns_x "${airport_servers}"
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
	echo_date "删除fancyss相关的名单配置文件..."
	rm -f /jffs/configs/dnsmasq.d/custom.conf
	rm -f /jffs/configs/dnsmasq.d/ss_host.conf
	rm -f /jffs/configs/dnsmasq.d/ss_server.conf
	rm -f /jffs/configs/dnsmasq.d/ss_domain.conf
	rm -f /jffs/scripts/dnsmasq.postconf
	rm -f /jffs/scripts/dnsmasq-sdn.postconf
	rm -f /tmp/custom.conf
	rm -f /tmp/ss_host.conf
	rm -f /tmp/ss_node_domains.txt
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

kill_process() {
	if [ -d /var/run/fancyss-shunt-hot ]; then
		sh /koolshare/scripts/ss_shunt_hot_reload.sh clear || echo_date "清理动态出站辅助进程时遇到错误，继续关闭代理。"
	fi
	local v2ray_process=$(pidof v2ray)
	if [ -n "$v2ray_process" ]; then
		echo_date "关闭V2Ray进程..."
		# 有时候killall杀不了v2ray进程，所以用不同方式杀两次
		killall v2ray >/dev/null 2>&1
		kill -9 "$v2ray_process" >/dev/null 2>&1
	fi

	local xray_process=$(pidof xray)
	if [ -n "$xray_process" ]; then
		echo_date "关闭xray进程..."
		if [ -d "/koolshare/perp/xray" ];then
			perpctl d xray >/dev/null 2>&1
			rm -rf /koolshare/perp/xray >/dev/null 2>&1
		fi
		killall xray >/dev/null 2>&1
		kill -9 "$xray_process" >/dev/null 2>&1
	fi

	local rssredir=$(pidof rss-redir)
	if [ -n "$rssredir" ]; then
		echo_date "关闭ssr-redir进程..."
		killall rss-redir >/dev/null 2>&1
	fi

	local ssrlocal=$(ps | grep -w rss-local | grep -v "grep" | grep -w "23456" | awk '{print $1}')
	if [ -n "$ssrlocal" ]; then
		echo_date "关闭ssr-local进程:23456端口..."
		kill $ssrlocal >/dev/null 2>&1
	fi
	if type fss_shunt_stop_protocol_sidecars >/dev/null 2>&1; then
		fss_shunt_stop_protocol_sidecars
	fi
	local ssr_shunt_pids=$(ps w 2>/dev/null | grep -F "fss_shunt_sidecars" | grep -w "rss-local" | grep -v "grep" | awk '{print $1}')
	if [ -n "$ssr_shunt_pids" ]; then
		echo_date "关闭rss-local分流旁路进程..."
		kill $ssr_shunt_pids >/dev/null 2>&1
	fi

	local sstunnel=$(pidof ss-tunnel)
	if [ -n "$sstunnel" ]; then
		echo_date "关闭进程..."
		killall ss-tunnel >/dev/null 2>&1
	fi

	local CHNG_PID=$(pidof chinadns-ng)
	if [ -n "${CHNG_PID}" ];then
		echo_date "关闭chinadns-ng进程..."
		if [ -d "/koolshare/perp/chinadns-ng" ];then
			perpctl d chinadns-ng >/dev/null 2>&1
			rm -rf /koolshare/perp/chinadns-ng >/dev/null 2>&1
		fi
		killall chinadns-ng >/dev/null 2>&1
		kill -9 ${CHNG_PID} >/dev/null 2>&1
	fi

	local smartdns_process=$(pidof smartdns)
	if [ -n "$smartdns_process" ]; then
		echo_date "关闭smartdns进程..."
		killall smartdns >/dev/null 2>&1
	fi

	# only close haveged form fancyss, not haveged from system
	local haveged_pid=$(ps |grep "/koolshare/bin/haveged"|grep -v grep|awk '{print $1}')
	if [ -n "${haveged_pid}" ]; then
		echo_date "关闭haveged进程..."
		killall -9 ${haveged_pid} >/dev/null 2>&1
	fi

	local SOCAT_PID=$(ps | grep -E "socat" | grep -E "2055|2056" | awk '{print $1}')
	if [ -n "${SOCAT_PID}" ];then
		echo_date "关闭socat进程..."
		kill -9 ${SOCAT_PID}
	fi

	local IPT2SOCKS_PID=$(ps | grep "ipt2socks" | grep -v grep | awk '{print $1}')
	if [ -n "${IPT2SOCKS_PID}" ];then
		echo_date "关闭ipt2socks进程..."
		killall ipt2socks
	fi	

	local NAIVE_PID=$(ps | grep "naive" | grep -v grep | awk '{print $1}')
	if [ -n "${NAIVE_PID}" ];then
		echo_date "关闭naive进程..."
		killall naive
	fi

	local TUIC_PID=$(ps | grep "tuic-client" | grep -v grep | awk '{print $1}')
	if [ -n "${TUIC_PID}" ];then
		echo_date "关闭tuic-client进程..."
		killall tuic-client
	fi

	local ANYTLS_PID=$(ps | grep "anytls-zig" | grep -v grep | awk '{print $1}')
	if [ -n "${ANYTLS_PID}" ];then
		echo_date "关闭anytls-zig进程..."
		killall anytls-zig
	fi

	local OBFSLOCAL_PID=$(ps | grep "obfs-local" | grep -v grep | awk '{print $1}')
	if [ -n "${OBFSLOCAL_PID}" ];then
		echo_date "关闭obfs-local进程..."
		killall obfs-local
	fi
	rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1
	
	# close tcp_fastopen
	if [ "${LINUX_VER}" != "26" ]; then
		echo 1 >/proc/sys/net/ipv4/tcp_fastopen
	fi
}

shunt_hot_restart_eligible() {
	[ "${FSS_FORCE_RESTART:-0}" != 1 ] || return 1
	[ -z "${fss_trial_node:-}" ] || return 1
	[ "${ss_basic_status}" = "1" ] || return 1
	[ "${ss_basic_mode}" = "7" ] || return 1
	[ "${ss_basic_shunt_hot_reload}" = "1" ] || return 1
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
	if type fss_pick_jq_bin >/dev/null 2>&1; then
		jq_bin="$(fss_pick_jq_bin 2>/dev/null)"
	fi
	[ -n "${jq_bin}" ] || jq_bin="$(command -v jq 2>/dev/null)"
	if [ -n "${jq_bin}" ]; then
		old_norm="${old_file}.norm.$$"
		new_norm="${new_file}.norm.$$"
		"${jq_bin}" -S . "${old_file}" > "${old_norm}" 2>/dev/null || {
			rm -f "${old_norm}" "${new_norm}" >/dev/null 2>&1
			return 1
		}
		"${jq_bin}" -S . "${new_file}" > "${new_norm}" 2>/dev/null || {
			rm -f "${old_norm}" "${new_norm}" >/dev/null 2>&1
			return 1
		}
		cmp -s "${old_norm}" "${new_norm}"
		local ret=$?
		rm -f "${old_norm}" "${new_norm}" >/dev/null 2>&1
		return "${ret}"
	fi
	cmp -s "${old_file}" "${new_file}"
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
		__valid_ip46 "${CURRENT_NODE_SERVER_RESOLVED_IP}"
		if [ "$?" == "0" ]; then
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
		elif [ "$?" == "1" ]; then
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
	detect_running_status rss-local "/var/run/ssrlocal.pid"
}

dbus_dset(){
	# set key when value exist, delete when empty
	if [ -n "$2" ];then
		dbus set $1=$2
	else
		dbus remove $1
	fi
}

dbus_eset(){
	# set key when value exist
	if [ -n "$2" ];then
		dbus set $1=$2
	fi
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
	
		start_chinadns_ng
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
	
		echo_date "start smartdns"
		start_smartdns "${ss_basic_smrt}" "$1"
	fi
}

smartdns_format_addr() {
	local addr="$1"
	local port="$2"
	if [ -z "${port}" ] || [ "${port}" = "${3:-53}" ];then
		echo "${addr}"
		return
	fi
	case "${addr}" in
	*:* )
		echo "[${addr}]:${port}"
		;;
	*)
		echo "${addr}:${port}"
		;;
	esac
}

smartdns_server_flags() {
	local mode="$1"
	local scope="$2"
	case "${mode}_${scope}" in
	1_chn_group)
		echo "-group chn -blacklist-ip"
		;;
	1_gfw_group)
		echo "-group gfw -exclude-default-group"
		;;
	2_chn_group)
		echo "-group chn -blacklist-ip -exclude-default-group"
		;;
	2_gfw_group)
		echo "-group gfw"
		;;
	3_chn0_group)
		echo "-group chn0 -blacklist-ip -exclude-default-group"
		;;
	3_chn_group)
		echo "-group chn -whitelist-ip -blacklist-ip -exclude-default-group"
		;;
	3_chn_fallback)
		echo "-group chn -fallback -blacklist-ip -exclude-default-group"
		;;
	3_gfw_group)
		echo "-group gfw -blacklist-ip -exclude-default-group"
		;;
	3_chn_default)
		echo "-whitelist-ip -blacklist-ip"
		;;
	3_gfw_default)
		echo "-blacklist-ip"
		;;
	esac
}

smartdns_append_server_line() {
	local outfile="$1"
	local proto="$2"
	local addr="$3"
	local port="$4"
	local host="$5"
	local host_ip="$6"
	local flags="$7"
	local use_proxy="$8"
	local url="$9"
	local line=""
	local extras="${flags}"
	if [ "${use_proxy}" = "1" ];then
		extras="${extras} -proxy fancy_proxy"
	fi
	case "${proto}" in
	udp)
		line="server $(smartdns_format_addr "${addr}" "${port}" 53)"
		;;
	tcp)
		line="server-tcp $(smartdns_format_addr "${addr}" "${port}" 53)"
		;;
	dot)
		line="server-tls $(smartdns_format_addr "${host}" "${port}" 853)"
		;;
	doh|h3)
		[ -n "${url}" ] || return 0
		line="server-https ${url}"
		;;
	doq)
		if [ -n "${url}" ];then
			line="server-quic ${url}"
		elif [ -n "${host}" ];then
			line="server-quic quic://$(smartdns_format_addr "${host}" "${port}" 853)"
		else
			return 0
		fi
		;;
	*)
		return 0
		;;
	esac
	[ -n "${extras}" ] && line="${line} ${extras}"
	case "${proto}" in
	dot|doh|h3|doq)
		[ -n "${host_ip}" ] && line="${line} -host-ip ${host_ip}"
		;;
	esac
	echo "${line}" >> "${outfile}"
}

smartdns_append_group_servers() {
	local outfile="$1"
	local mode="$2"
	local group="$3"
	local scope="$4"
	local append_count=0
	local skip_udp_count=0
	local flags="$(smartdns_server_flags "${mode}" "${scope}")"
	local use_proxy="0"
	local sep="$(printf '\037')"
	local id proto provider description kind slot addr port host host_ip isp net url
	[ "${group}" = "gfw" ] && use_proxy="1"
	while IFS="${sep}" read -r id proto provider description kind slot addr port host host_ip isp net url
	do
		if [ "${group}" = "gfw" ] && ! proxy_core_supports_udp;then
			case "${proto}" in
			udp|h3|doq)
				skip_udp_count=$((skip_udp_count + 1))
				continue
				;;
			esac
		fi
		smartdns_append_server_line "${outfile}" "${proto}" "${addr}" "${port}" "${host}" "${host_ip}" "${flags}" "${use_proxy}" "${url}"
		append_count=$((append_count + 1))
	done <<-EOF
$(smartdns_group_items_tsv "${group}")
EOF
	if [ "${group}" = "gfw" ] && ! proxy_core_supports_udp;then
		if [ "${skip_udp_count}" -gt 0 ];then
			echo_date "⚠️smartdns ${scope}：已跳过 ${skip_udp_count} 个 gfw 组 UDP/H3/DoQ DNS。"
		fi
		if [ "${append_count}" -eq 0 ];then
			smartdns_append_server_line "${outfile}" "tcp" "8.8.8.8" "53" "" "" "${flags}" "${use_proxy}" ""
			echo_date "⚠️smartdns ${scope}：gfw 组没有可用 TCP/DoT/DoH DNS，已使用 tcp://8.8.8.8 兜底。"
		fi
	fi
}

smartdns_append_node_direct_servers() {
	local outfile="$1"
	local sep="$(printf '\037')"
	local id proto provider description kind slot addr port host host_ip isp net url
	while IFS="${sep}" read -r id proto provider description kind slot addr port host host_ip isp net url
	do
		smartdns_append_server_line "${outfile}" "${proto}" "${addr}" "${port}" "${host}" "${host_ip}" "-group node_direct -exclude-default-group" "0" "${url}"
	done <<-EOF
$(smartdns_group_items_tsv chn)
EOF
}

smartdns_airport_group_name() {
	local airport_identity="$1"
	[ -n "${airport_identity}" ] || return 1
	printf 'airport_%s\n' "${airport_identity}"
}

smartdns_airport_dns_group_name() {
	local airport_identity="$1"
	[ -n "${airport_identity}" ] || return 1
	printf 'airport_dns_%s\n' "${airport_identity}"
}

# Emit the servers for one subscription only if it has a usable numeric endpoint.
# SmartDNS falls back to its default group when an explicitly selected group is empty.
smartdns_airport_servers_by_target() {
	local target_id="$1"
	local urls_file="$2"
	local map_file="$3"
	local group_name="$(smartdns_airport_group_name "${target_id}")"
	local sep="$(printf '\037')"
	local proto raw addr port host host_ip line ip ready=0
	while IFS="${sep}" read -r proto raw addr port host host_ip
	do
		case "${proto}" in
		udp|tcp)
			[ -n "${addr}" ] || continue
			if [ "${proto}" = tcp ];then line=server-tcp; else line=server; fi
			line="${line} $(smartdns_format_addr "${addr}" "${port}")"
			;;
		tls)
			line="server-tls ${raw#tls://}"
			;;
		https)
			line="server-https ${raw}"
			;;
		quic)
			line="server-quic ${raw}"
			;;
		*) continue ;;
		esac
		line="${line} -group ${group_name} -exclude-default-group"
		ip=""
		if [ -n "${host_ip}" ] && [ "${proto}" = tls ];then
			# tls://name@IP is an explicit bootstrap address.
			line="server-tls ${host}:${port} -group ${group_name} -exclude-default-group"
			ip="${host_ip}"
		elif [ -n "${host}" ];then
			ip="$(awk -v host="${host}" '$1 == host {print $2; exit}' "${map_file}")"
		fi
		if [ -n "${ip}" ];then
			printf '%s -host-ip %s\n' "${line}" "${ip}"
			ready=1
		else
			printf '%s\n' "${line}"
			# An unresolved sibling can register later, alongside a ready server.
			[ -n "${host}" ] || ready=1
		fi
	done <<-EOF
	$(fss_airport_runtime_iter_dns_items_tsv_from_file "${urls_file}" 2>/dev/null)
	EOF
	[ "${ready}" = "1" ]
}

# Resolve upstream names with the same domestic servers (including TCP/DoT)
# before publishing the main listener. Never use the router's default resolver.
smartdns_prepare_airport_servers() (
	local targets=""
	targets="$(fss_airport_runtime_iter_targets_tsv 2>/dev/null)" || return 0
	[ -n "${targets}" ] || return 0
	bootstrap_dir="/tmp/fss_airport_bootstrap.$$.${RANDOM:-0}"
	bootstrap_pid=""
	local bind_port="" name="" ip="" tries=0
	local target_id="" airport_identity="" airport_label="" airport_plan="" domain_file="" urls_file=""
	umask 077
	mkdir "${bootstrap_dir}" || return 1
	trap '[ -z "${bootstrap_pid}" ] || { kill "${bootstrap_pid}" 2>/dev/null; wait "${bootstrap_pid}" 2>/dev/null; }; rm -rf "${bootstrap_dir}"' EXIT
	trap 'exit 1' HUP INT TERM
	: > "${bootstrap_dir}/map"
	fss_airport_runtime_iter_current_dns_items_tsv | awk -F "$(printf '\037')" '$5 != "" && $6 == "" {print $5}' | sort -u > "${bootstrap_dir}/names"
	if [ -s "${bootstrap_dir}/names" ];then
		bind_port="$(get_rand_port)"
		[ -n "${bind_port}" ] || return 1
		cat > "${bootstrap_dir}/smartdns.conf" <<-EOF
			bind 127.0.0.1:${bind_port}
			speed-check-mode none
			dualstack-ip-selection no
			cache-size 0
			cache-persist no
			blacklist-ip 10.0.0.0/8
			ca-file /etc/ssl/certs/ca-certificates.crt
			log-file ${bootstrap_dir}/smartdns.log
			log-level error
		EOF
		smartdns_append_group_servers "${bootstrap_dir}/smartdns.conf" 1 chn chn_group >&2
		# A hostname-only domestic group would itself need the system resolver.
		local anchor=0 server arg
		while read -r server arg extras; do
			case "${server}" in
			server|server-tcp)
				case "${arg}" in
				\[*\]:*) arg="${arg%]:*}"; arg="${arg#\[}" ;;
				*:*:*) : ;;
				*) arg="${arg%:*}" ;;
				esac ;;
			server-tls) arg="${extras##* -host-ip }"; arg="${arg%% *}" ;;
			*) continue ;;
			esac
			if fss_dns_is_ip_literal "${arg}";then anchor=1; break; fi
		done < "${bootstrap_dir}/smartdns.conf"
		if [ "${anchor}" != "1" ];then
			echo_date "专属 DNS 引导需要国内 DNS 组至少有一个 IP 上游或指定 IP 的 DoT 上游。" >&2
			return 1
		fi
		smartdns -f -p - -c "${bootstrap_dir}/smartdns.conf" > /dev/null 2>&1 &
		bootstrap_pid=$!
		until fss_listener_owners udp4 "$bind_port" "$bootstrap_pid" local4 >/dev/null; do
			kill -0 "${bootstrap_pid}" 2>/dev/null && [ "${tries}" -lt 30 ] || return 1
			usleep 100000
			tries=$((tries + 1))
		done
		while IFS= read -r name; do
			[ -n "${name}" ] || continue
			# One configured upstream stays one SmartDNS server, including on dual stack.
			ip="$(dnsclient -46 -q -p "${bind_port}" -t 1 -i 2 @127.0.0.1 "${name}" 2>/dev/null | head -n1)"
			fss_dns_is_ip_literal "${ip}" || continue
			printf '%s %s\n' "${name}" "${ip}" >> "${bootstrap_dir}/map"
		done < "${bootstrap_dir}/names"
		kill -0 "${bootstrap_pid}" 2>/dev/null || return 1
	fi
	while IFS="$(printf '\037')" read -r target_id airport_identity airport_label airport_plan domain_file urls_file; do
		[ -n "${target_id}" ] && [ -s "${urls_file}" ] || continue
		smartdns_airport_servers_by_target "${target_id}" "${urls_file}" "${bootstrap_dir}/map" || {
			echo_date "机场【${airport_label:-${airport_identity}}】的专属 DNS（${target_id}）暂无可用引导地址。" >&2
			return 1
		}
	done <<-EOF
	${targets}
	EOF
)

smartdns_append_ipv6_policy() {
	local outfile="$1"
	local mode="$2"
	local has_node_direct="0"
	local node_v6_act="-6"
	local airport_identity=""
	local airport_dns_group=""
	local airport_dns_file=""
	local target_id="" _aid="" _albl="" _apln="" airport_domain_file="" _turls="" airport_group=""
	[ -s /tmp/ss_node_domains.txt ] && has_node_direct="1"
	[ "${ss_basic_node_ipv4_only}" = "1" ] && node_v6_act="#6"
	smartdns_append_node_and_airport_ipv6_lines() {
		if [ "${has_node_direct}" = "1" ];then
			echo "address /domain-set:node_direct/${node_v6_act}" >> "${outfile}"
		fi
		if [ "${ss_basic_node_ipv4_only}" = "1" ];then
			while IFS="$(printf '\037')" read -r target_id _aid _albl _apln airport_domain_file _turls
			do
				[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] || continue
				airport_group="$(smartdns_airport_group_name "${target_id}" 2>/dev/null)" || continue
				echo "address /domain-set:${airport_group}/#6" >> "${outfile}"
			done <<-EOF
$(fss_airport_runtime_iter_targets_tsv 2>/dev/null)
			EOF
		fi
		while IFS="$(printf '\037')" read -r airport_identity _airport_label _airport_plan
		do
			[ -n "${airport_identity}" ] || continue
			airport_dns_group="$(smartdns_airport_dns_group_name "${airport_identity}" 2>/dev/null)" || continue
			airport_dns_file="$(fss_airport_special_runtime_dns_file "${airport_identity}" 2>/dev/null)" || continue
			[ -s "${airport_dns_file}" ] && echo "address /domain-set:${airport_dns_group}/-6" >> "${outfile}"
		done <<-EOF
$(fss_airport_special_iter_active_tsv 2>/dev/null)
		EOF
	}
	if [ "${ss_basic_proxy_ipv6}" = "1" ];then
		cat >> "${outfile}" <<-'EOF'
force-AAAA-SOA no
EOF
		smartdns_append_node_and_airport_ipv6_lines
		return
	fi
	case "${mode}" in
	1)
		cat >> "${outfile}" <<-'EOF'
force-AAAA-SOA no
address /domain-set:gfwlist/#6
address /domain-set:black_list/#6
address /domain-set:rotlist/#6
EOF
		smartdns_append_node_and_airport_ipv6_lines
		;;
	2|3)
		cat >> "${outfile}" <<-'EOF'
force-AAAA-SOA yes
address /domain-set:chnlist/-6
address /domain-set:white_list/-6
EOF
		smartdns_append_node_and_airport_ipv6_lines
		;;
	5)
		cat >> "${outfile}" <<-'EOF'
force-AAAA-SOA yes
address /domain-set:white_list/-6
EOF
		smartdns_append_node_and_airport_ipv6_lines
		;;
	*)
		cat >> "${outfile}" <<-'EOF'
force-AAAA-SOA no
EOF
		smartdns_append_node_and_airport_ipv6_lines
		;;
	esac
}

smartdns_load_cache_cfg() {
	local mode="${1:-1}"
	local raw_b64="" decoded="" vals=""
	SMRT_CACHE_ENABLE=1
	SMRT_CACHE_SIZE=4096
	SMRT_CACHE_TTL_MIN=0
	SMRT_CACHE_TTL_MAX=600
	SMRT_CACHE_TTL_REPLY_MAX=60
	SMRT_CACHE_PREFETCH=1
	if [ "${mode}" = "3" ]; then
		SMRT_CACHE_SERVE_EXPIRED=0
	else
		SMRT_CACHE_SERVE_EXPIRED=1
	fi
	SMRT_CACHE_SERVE_EXPIRED_TTL=3600
	SMRT_CACHE_SERVE_EXPIRED_REPLY_TTL=3
	SMRT_CACHE_PERSIST=0
	SMRT_CACHE_CHECKPOINT=3600

	raw_b64="$(dbus get ss_basic_smrt_cache_cfg 2>/dev/null)"
	[ -n "${raw_b64}" ] || return 0
	decoded="$(printf '%s' "${raw_b64}" | base64 -d 2>/dev/null || true)"
	[ -n "${decoded}" ] || return 0
	vals="$(printf '%s' "${decoded}" | jq -r '
		def clamp($v; $lo; $hi; $def):
			if ($v | type) == "number" then
				($v | floor) | if . < $lo then $lo elif . > $hi then $hi else . end
			elif ($v | type) == "string" and ($v | test("^[0-9]+$")) then
				($v | tonumber | floor) | if . < $lo then $lo elif . > $hi then $hi else . end
			elif ($v | type) == "boolean" then
				if $v then 1 else 0 end
			else $def end;
		[
			clamp(.enable; 0; 1; 1),
			clamp(.size; 0; 65536; 4096),
			clamp(.ttl_min; 0; 86400; 0),
			clamp(.ttl_max; 0; 604800; 600),
			clamp(.ttl_reply_max; 0; 86400; 60),
			clamp(.prefetch; 0; 1; 1),
			(if has("serve_expired") then clamp(.serve_expired; 0; 1; 1) else -1 end),
			clamp(.serve_expired_ttl; 0; 604800; 3600),
			clamp(.serve_expired_reply_ttl; 0; 3600; 3),
			clamp(.persist; 0; 1; 0),
			clamp(.checkpoint; 60; 86400; 3600)
		] | map(tostring) | join(" ")
	' 2>/dev/null || true)"
	[ -n "${vals}" ] || return 0
	local _se=""
	read -r SMRT_CACHE_ENABLE SMRT_CACHE_SIZE SMRT_CACHE_TTL_MIN SMRT_CACHE_TTL_MAX \
		SMRT_CACHE_TTL_REPLY_MAX SMRT_CACHE_PREFETCH _se \
		SMRT_CACHE_SERVE_EXPIRED_TTL SMRT_CACHE_SERVE_EXPIRED_REPLY_TTL \
		SMRT_CACHE_PERSIST SMRT_CACHE_CHECKPOINT <<-EOF
		${vals}
	EOF
	if [ "${_se}" = "0" ] || [ "${_se}" = "1" ]; then
		SMRT_CACHE_SERVE_EXPIRED="${_se}"
	fi
	if [ "${SMRT_CACHE_TTL_MAX}" -gt 0 ] && [ "${SMRT_CACHE_TTL_MIN}" -gt "${SMRT_CACHE_TTL_MAX}" ]; then
		SMRT_CACHE_TTL_MIN="${SMRT_CACHE_TTL_MAX}"
	fi
}

smartdns_write_nocache_domains() {
	local outfile="${1:-/tmp/smartdns_nocache.txt}"
	local raw_b64="" cfg_b64=""
	: > "${outfile}"
	raw_b64="$(dbus get ss_basic_smrt_nocache 2>/dev/null)"
	cfg_b64="$(dbus get ss_basic_smrt_cache_cfg 2>/dev/null)"
	if [ -z "${raw_b64}" ] && [ -z "${cfg_b64}" ]; then
		echo "asuscomm.com" > "${outfile}"
		return 0
	fi
	[ -n "${raw_b64}" ] || return 0
	printf '%s' "${raw_b64}" | base64 -d 2>/dev/null | awk '
		{
			sub(/\r$/, "")
			sub(/#.*/, "")
			gsub(/^[ \t]+|[ \t]+$/, "")
			if ($0 == "") next
			gsub(/^\*\./, "")
			gsub(/^\./, "")
			gsub(/\.$/, "")
			d = tolower($0)
			if (d ~ /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/ && !(d in seen)) {
				seen[d] = 1
				print d
			}
		}
	' > "${outfile}"
}

smartdns_write_chnlist_noipset_domains() {
	local outfile="${1:-/tmp/smartdns_chnlist_noipset.txt}"
	local shunt_proxy_file="$2"
	local tmpfile="${outfile}.$$"
	local tld_regex=""
	: > "${tmpfile}"
	if [ ! -s /tmp/chnlist.txt ]; then
		mv -f "${tmpfile}" "${outfile}" 2>/dev/null || rm -f "${tmpfile}"
		return 0
	fi
	# Prevent chnlist subdomains (e.g. dl.google.com, fonts.googleapis.com, connectivitycheck.gstatic.com)
	# from inheriting parent proxy ipset rules (gfwlist/black_list/rotlist/shunt_proxy) in SmartDNS,
	# without setting DOMAIN_FLAG_IPSET_*_IGN on domains that also have explicit ipset rules.
	tld_regex=$({
		[ -s /tmp/gfwlist.txt ] && cat /tmp/gfwlist.txt
		[ -s /tmp/black_list.txt ] && cat /tmp/black_list.txt
		[ -s /tmp/rotlist.txt ] && cat /tmp/rotlist.txt
		[ -n "${shunt_proxy_file}" ] && [ -s "${shunt_proxy_file}" ] && cat "${shunt_proxy_file}"
	} | awk 'NF && index($0, ".") == 0 { d = tolower($0); if (d ~ /^[a-z0-9-]+$/ && !(d in seen)) { seen[d] = 1; printf "%s%s", (n++ ? "|" : ""), d } }')
	{
		echo "__SEC_P__"
		[ -s /tmp/gfwlist.txt ] && cat /tmp/gfwlist.txt
		[ -s /tmp/black_list.txt ] && cat /tmp/black_list.txt
		[ -s /tmp/rotlist.txt ] && cat /tmp/rotlist.txt
		[ -n "${shunt_proxy_file}" ] && [ -s "${shunt_proxy_file}" ] && cat "${shunt_proxy_file}"
		echo "__SEC_W__"
		[ -s /tmp/white_list.txt ] && cat /tmp/white_list.txt
		echo "__SEC_C__"
		grep '\..*\.' /tmp/chnlist.txt 2>/dev/null || true
		[ -n "${tld_regex}" ] && grep -E "\.(${tld_regex})$" /tmp/chnlist.txt 2>/dev/null || true
	} | awk '
		$0 == "__SEC_P__" { sec = 1; next }
		$0 == "__SEC_W__" { sec = 2; next }
		$0 == "__SEC_C__" { sec = 3; next }
		{
			d = tolower($0)
			if (d == "") next
			if (sec == 1) {
				p[d] = 1
				o[d] = 1
				pos = index(d, ".")
				while (pos > 0) {
					d = substr(d, pos + 1)
					anc_o[d] = 1
					pos = index(d, ".")
				}
				next
			}
			if (sec == 2) {
				o[d] = 1
				pos = index(d, ".")
				while (pos > 0) {
					d = substr(d, pos + 1)
					anc_o[d] = 1
					pos = index(d, ".")
				}
				next
			}
			if (sec == 3) {
				if ((d in seen) || (d in o) || (d in anc_o)) next
				orig = d
				pos = index(d, ".")
				while (pos > 0) {
					d = substr(d, pos + 1)
					if (d in p) {
						seen[orig] = 1
						print orig
						break
					}
					pos = index(d, ".")
				}
			}
		}
	' > "${tmpfile}"
	mv -f "${tmpfile}" "${outfile}" 2>/dev/null || rm -f "${tmpfile}"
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

smartdns_generate_runtime_conf() {
	local outfile="$1"
	local mode="$2"
	local listen_port="7913"
	local airport_servers="$3"
	local cache_file="/tmp/smartdns_${mode}.cache" cache_key=""
	if [ "${AIRPORT_DNS_ACTIVE}" = "1" ] && [ -z "${airport_servers}" ];then
		airport_servers="$(smartdns_prepare_airport_servers)" || return 1
	fi
	if [ -n "${airport_servers}" ];then
		# An answer cached while an old dedicated group was empty belongs to a
		# different policy. Keep these entries apart from the ordinary node cache.
		cache_key=$({
			printf '%s\n' "${curr_node_hash}" "${airport_servers}"
			md5sum /tmp/ss_node_domains_airport_*.txt 2>/dev/null
		} | md5sum | awk '{print $1}')
		cache_file="/tmp/smartdns_${mode}_airport_${cache_key}.cache"
	fi
	local airport_identity=""
	local airport_label=""
	local airport_plan=""
	local airport_group=""
	local airport_dns_group=""
	local airport_domain_file=""
	local airport_dns_file=""
	[ "${ss_basic_dns_serverx}" = "1" ] && listen_port="53"
	: > "${outfile}"
	generate_runtime_hosts_file /tmp/etc/fss_hosts
	[ "${mode}" = "3" ] && generate_smartdns_whitelist_file /tmp/whitelist_ip.txt
	cat > "${outfile}" <<-EOF
# Auto-generated by fancyss.
bind [::]:${listen_port}
EOF
	[ -s /tmp/etc/fss_hosts ] && echo "hosts-file /tmp/etc/fss_hosts" >> "${outfile}"
	cat >> "${outfile}" <<-EOF

domain-set -name chnlist -file /tmp/chnlist.txt
domain-set -name gfwlist -file /tmp/gfwlist.txt
domain-set -name rotlist -file /tmp/rotlist.txt
domain-set -name white_list -file /tmp/white_list.txt
domain-set -name black_list -file /tmp/black_list.txt
EOF
	while IFS="$(printf '\037')" read -r airport_identity airport_label airport_plan
	do
		[ -n "${airport_identity}" ] || continue
		airport_dns_group="$(smartdns_airport_dns_group_name "${airport_identity}" 2>/dev/null)" || continue
		airport_dns_file="$(fss_airport_special_runtime_dns_file "${airport_identity}" 2>/dev/null)" || continue
		[ -s "${airport_dns_file}" ] && echo "domain-set -name ${airport_dns_group} -file ${airport_dns_file}" >> "${outfile}"
	done <<-EOF
$(fss_airport_special_iter_active_tsv 2>/dev/null)
	EOF
	local target_id="" target_urls_file=""
	while IFS="$(printf '\037')" read -r target_id airport_identity airport_label airport_plan airport_domain_file target_urls_file
	do
		[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] || continue
		airport_group="$(smartdns_airport_group_name "${target_id}" 2>/dev/null)" || continue
		echo "domain-set -name ${airport_group} -file ${airport_domain_file}" >> "${outfile}"
	done <<-EOF
$(fss_airport_runtime_iter_targets_tsv 2>/dev/null)
	EOF
	[ -s /tmp/ss_node_domains.txt ] && echo "domain-set -name node_direct -file /tmp/ss_node_domains.txt" >> "${outfile}"
	[ "${ss_basic_block_resov}" = "1" ] && echo "domain-set -name block_list -file /tmp/block_list.txt" >> "${outfile}"
	smartdns_write_nocache_domains /tmp/smartdns_nocache.txt
	[ -s /tmp/smartdns_nocache.txt ] && echo "domain-set -name nocache -file /tmp/smartdns_nocache.txt" >> "${outfile}"

	local shunt_proxy_file=""
	if [ "$(get_runtime_proxy_mode)" = "7" ]; then
		shunt_proxy_file="${FSS_SHUNT_RUNTIME_PROXY_FILE:-/tmp/ss_shunt_proxy.txt}"
		[ -f "${shunt_proxy_file}" ] || : > "${shunt_proxy_file}" || return 1
		echo "domain-set -name shunt_proxy -file ${shunt_proxy_file}" >> "${outfile}"
	fi
	smartdns_write_chnlist_noipset_domains /tmp/smartdns_chnlist_noipset.txt "${shunt_proxy_file}"
	[ -s /tmp/smartdns_chnlist_noipset.txt ] && echo "domain-set -name chnlist_noipset -file /tmp/smartdns_chnlist_noipset.txt" >> "${outfile}"

	[ "${mode}" = "3" ] && echo "conf-file /tmp/whitelist_ip.txt" >> "${outfile}"
	echo "" >> "${outfile}"
	[ "${ss_basic_block_resov}" = "1" ] && echo "address /domain-set:block_list/#" >> "${outfile}"
	local direct_chn_group="chn"
	[ "${mode}" = "3" ] && direct_chn_group="chn0"
	while IFS="$(printf '\037')" read -r airport_identity airport_label airport_plan
	do
		[ -n "${airport_identity}" ] || continue
		airport_dns_group="$(smartdns_airport_dns_group_name "${airport_identity}" 2>/dev/null)" || continue
		airport_dns_file="$(fss_airport_special_runtime_dns_file "${airport_identity}" 2>/dev/null)" || continue
		[ -s "${airport_dns_file}" ] && echo "domain-rules /domain-set:${airport_dns_group}/ -p #4:ignlist,#6:ignlist6 -c ping,tcp:80,tcp:443 -r first-ping -d yes -n ${direct_chn_group}" >> "${outfile}"
	done <<-EOF
$(fss_airport_special_iter_active_tsv 2>/dev/null)
	EOF
	while IFS="$(printf '\037')" read -r target_id airport_identity airport_label airport_plan airport_domain_file target_urls_file
	do
		[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] || continue
		airport_group="$(smartdns_airport_group_name "${target_id}" 2>/dev/null)" || continue
		echo "domain-rules /domain-set:${airport_group}/ -p #4:ignlist,#6:ignlist6 -c none -n ${airport_group}" >> "${outfile}"
	done <<-EOF
$(fss_airport_runtime_iter_targets_tsv 2>/dev/null)
	EOF
	[ -s /tmp/ss_node_domains.txt ] && echo "domain-rules /domain-set:node_direct/ -p #4:ignlist,#6:ignlist6 -c ping,tcp:80,tcp:443 -r first-ping -d yes -n ${direct_chn_group}" >> "${outfile}"
	cat >> "${outfile}" <<-EOF

domain-rules /domain-set:chnlist/ -c ping,tcp:80,tcp:443 -r first-ping -d yes -n chn
domain-rules /domain-set:white_list/ -p #4:white_list,#6:white_list6 -c ping,tcp:80,tcp:443 -r first-ping -d yes -n ${direct_chn_group}
EOF
	[ -s /tmp/smartdns_chnlist_noipset.txt ] && echo "domain-rules /domain-set:chnlist_noipset/ -p #4:-,#6:-" >> "${outfile}"
	if [ -n "${shunt_proxy_file}" ]; then
		echo "domain-rules /domain-set:shunt_proxy/ -p #4:gfwlist,#6:gfwlist6 -c none -n gfw" >> "${outfile}"
	fi
	cat >> "${outfile}" <<-'EOF'
domain-rules /domain-set:gfwlist/ -p #4:gfwlist,#6:gfwlist6 -c none -n gfw
domain-rules /domain-set:black_list/ -p #4:black_list,#6:black_list6 -c none -n gfw
domain-rules /domain-set:rotlist/ -p #4:router,#6:router6 -c none -n gfw
EOF
	[ -s /tmp/smartdns_nocache.txt ] && echo "domain-rules /domain-set:nocache/ -no-cache" >> "${outfile}"
	case "${mode}" in
	1)
		cat >> "${outfile}" <<-'EOF'
speed-check-mode ping,tcp:80,tcp:443
response-mode first-ping
dualstack-ip-selection yes
dualstack-ip-selection-threshold 10
EOF
		;;
	2)
		cat >> "${outfile}" <<-'EOF'
speed-check-mode none
EOF
		;;
	3)
		cat >> "${outfile}" <<-'EOF'
speed-check-mode ping,tcp:80,tcp:443
response-mode fastest-ip
dualstack-ip-selection yes
dualstack-ip-selection-threshold 10
EOF
		;;
	esac
	smartdns_load_cache_cfg "${mode}"
	if [ "${SMRT_CACHE_ENABLE}" = "0" ] || [ "${SMRT_CACHE_SIZE}" = "0" ]; then
		cat >> "${outfile}" <<-EOF
cache-size 0
cache-persist no
cache-file ${cache_file}
prefetch-domain no
serve-expired no
EOF
	else
		local _pref="no" _exp="no" _ckpt="86400"
		[ "${SMRT_CACHE_PREFETCH}" = "1" ] && _pref="yes"
		[ "${SMRT_CACHE_SERVE_EXPIRED}" = "1" ] && _exp="yes"
		[ "${SMRT_CACHE_PERSIST}" = "1" ] && _ckpt="${SMRT_CACHE_CHECKPOINT}"
		# Always keep cache-persist yes with a fresh cache-file when cache is enabled so
		# clean SIGTERM can export an exact TTL snapshot on demand; start_smartdns clears
		# stale cache files before launch whenever SMRT_CACHE_PERSIST=0.
		cat >> "${outfile}" <<-EOF
cache-size ${SMRT_CACHE_SIZE}
cache-persist yes
cache-file ${cache_file}
prefetch-domain ${_pref}
serve-expired ${_exp}
serve-expired-ttl ${SMRT_CACHE_SERVE_EXPIRED_TTL}
serve-expired-reply-ttl ${SMRT_CACHE_SERVE_EXPIRED_REPLY_TTL}
cache-checkpoint-time ${_ckpt}
EOF
		[ "${SMRT_CACHE_TTL_MIN}" -gt 0 ] && echo "rr-ttl-min ${SMRT_CACHE_TTL_MIN}" >> "${outfile}"
		[ "${SMRT_CACHE_TTL_MAX}" -gt 0 ] && echo "rr-ttl-max ${SMRT_CACHE_TTL_MAX}" >> "${outfile}"
		[ "${SMRT_CACHE_TTL_REPLY_MAX}" -gt 0 ] && echo "rr-ttl-reply-max ${SMRT_CACHE_TTL_REPLY_MAX}" >> "${outfile}"
	fi
	smartdns_append_ipv6_policy "${outfile}" "${mode}"
	cat >> "${outfile}" <<-'EOF'
force-qtype-SOA 65
log-level info
log-file /tmp/smartdns_log.txt
log-size 2M
log-num 1
audit-enable yes
audit-file /tmp/smartdns_audit.txt
audit-size 2M
audit-num 1
ca-file /etc/ssl/certs/ca-certificates.crt
blacklist-ip 10.0.0.0/8
proxy-server socks5://127.0.0.1:23456 -name fancy_proxy
EOF
	if [ -n "${airport_servers}" ];then
		printf '\n%s\n' "${airport_servers}" >> "${outfile}"
	fi
	if [ "${mode}" = "3" ];then
		echo "" >> "${outfile}"
		echo "# chn0 group upstreams (bootstrap / node_direct / white_list, no whitelist-ip / no fallback)" >> "${outfile}"
		smartdns_append_group_servers "${outfile}" "${mode}" "chn" "chn0_group"
	fi
	echo "" >> "${outfile}"
	echo "# chn group upstreams" >> "${outfile}"
	smartdns_append_group_servers "${outfile}" "${mode}" "chn" "chn_group"
	if [ "${mode}" = "3" ];then
		smartdns_append_group_servers "${outfile}" "${mode}" "gfw" "chn_fallback"
	fi
	echo "" >> "${outfile}"
	echo "# gfw group upstreams" >> "${outfile}"
	smartdns_append_group_servers "${outfile}" "${mode}" "gfw" "gfw_group"
	if [ "${mode}" = "3" ];then
		echo "" >> "${outfile}"
		echo "# default group upstreams" >> "${outfile}"
		smartdns_append_group_servers "${outfile}" "${mode}" "chn" "chn_default"
		smartdns_append_group_servers "${outfile}" "${mode}" "gfw" "gfw_default"
	fi
}

start_smartdns(){
	local idx=$1
	local smartdns_conf=/tmp/smartdns_fancyss.conf
	local airport_servers="$2"
	local cache_file="" old_cache=""
	if [ "${AIRPORT_DNS_ACTIVE}" = "1" ] && [ -z "${airport_servers}" ];then
		airport_servers="$(smartdns_prepare_airport_servers)" || {
			echo_date "专属 DNS 引导失败，停止本次启动。"
			return 1
		}
	fi

	rm -rf /tmp/smartdns_log.txt
	rm -rf /tmp/smartdns_audit.txt
	smartdns_load_cache_cfg "${idx}"
	# When persist=0 (default) or cache disabled, clear stale cache files so rebuilt ipsets
	# (ignlist/gfwlist/white_list/black_list) stay strictly in sync with SmartDNS.
	if [ "${SMRT_CACHE_PERSIST}" != "1" ] || [ "${SMRT_CACHE_ENABLE}" = "0" ] || [ "${SMRT_CACHE_SIZE}" = "0" ]; then
		rm -f /tmp/smartdns_[0-9]*.cache
	fi

	echo_date "生成smartdns运行时配置：${smartdns_conf}"
	if ! smartdns_generate_runtime_conf "${smartdns_conf}.$$" "${idx}" "${airport_servers}" || ! mv -f "${smartdns_conf}.$$" "${smartdns_conf}";then
		rm -f "${smartdns_conf}.$$"
		return 1
	fi
	if [ "${SMRT_CACHE_PERSIST}" = "1" ]; then
		cache_file=$(awk '$1 == "cache-file" {print $2; exit}' "${smartdns_conf}")
		for old_cache in /tmp/smartdns_${idx}_airport_*.cache; do
			[ ! -f "${old_cache}" ] || [ "${old_cache}" = "${cache_file}" ] || rm -f "${old_cache}"
		done
	fi

	echo_date "启动smartdns，使用smartdns配置文件：${smartdns_conf}"
	run_bg smartdns -c ${smartdns_conf}
	detect_running_status3 "smartdns" "53|7913" "0"
	echo_date "smartdns启动成功!"
}

reload_smartdns_cache() {
	local op="${1:-apply}"
	local smartdns_conf="/tmp/smartdns_fancyss.conf"
	local pids="" cache_file="" airport_servers="" idx="${ss_basic_smrt:-1}" i=0

	if [ "$(dbus get ss_basic_enable)" != "1" ] || [ "$(dbus get ss_basic_dns_plan)" != "2" ]; then
		if [ "${op}" = "flush" ]; then
			rm -f /tmp/smartdns_[0-9]*.cache /tmp/smartdns_audit.txt /tmp/smartdns_snapshot.cache
		fi
		echo "SMARTDNS_SAVED_IDLE"
		return 0
	fi

	fss_require_base_dns || return 1
	fss_airport_dns_override_load >/dev/null 2>&1 || true
	smartdns_load_cache_cfg "${idx}"
	if [ -r "${smartdns_conf}" ]; then
		cache_file=$(awk '$1 == "cache-file" {print $2; exit}' "${smartdns_conf}" 2>/dev/null)
	fi

	if [ "${op}" = "snapshot" ]; then
		# Cleanly stop SmartDNS so it writes its live in-memory cache to cache_file,
		# copy to /tmp/smartdns_snapshot.cache, then restart SmartDNS immediately
		# (keeping cache_file intact since ipsets were NOT flushed).
		pids=$(pidof smartdns 2>/dev/null || true)
		if [ -n "${pids}" ]; then
			kill -TERM ${pids} >/dev/null 2>&1 || true
			i=0
			while pidof smartdns >/dev/null 2>&1 && [ "${i}" -lt 60 ]; do
				usleep 50000 2>/dev/null || sleep 1
				i=$((i + 1))
			done
		fi
		if [ -n "${cache_file}" ] && [ -s "${cache_file}" ]; then
			cp -f "${cache_file}" /tmp/smartdns_snapshot.cache 2>/dev/null || true
		fi
		if [ -r "${smartdns_conf}" ]; then
			run_bg smartdns -c "${smartdns_conf}"
			detect_running_status3 "smartdns" "53|7913" "0" >/dev/null 2>&1
		fi
		echo "SMARTDNS_RELOADED"
		return 0
	fi

	airport_servers="$(smartdns_prepare_airport_servers)" || return 1
	if ! smartdns_generate_runtime_conf "${smartdns_conf}.$$" "${idx}" "${airport_servers}" || ! mv -f "${smartdns_conf}.$$" "${smartdns_conf}"; then
		rm -f "${smartdns_conf}.$$"
		return 1
	fi

	pids=$(pidof smartdns 2>/dev/null || true)
	if [ -n "${pids}" ]; then
		kill -TERM ${pids} >/dev/null 2>&1 || true
		i=0
		while pidof smartdns >/dev/null 2>&1 && [ "${i}" -lt 60 ]; do
			usleep 50000 2>/dev/null || sleep 1
			i=$((i + 1))
		done
	fi

	if [ "${op}" = "flush" ] || [ "${SMRT_CACHE_ENABLE}" = "0" ] || [ "${SMRT_CACHE_SIZE}" = "0" ] || [ "${SMRT_CACHE_PERSIST}" != "1" ]; then
		rm -f /tmp/smartdns_[0-9]*.cache
		[ "${op}" = "flush" ] && rm -f /tmp/smartdns_audit.txt /tmp/smartdns_snapshot.cache
	fi

	run_bg smartdns -c "${smartdns_conf}"
	detect_running_status3 "smartdns" "53|7913" "0" >/dev/null 2>&1
	# Also clear dnsmasq cache if user ever had custom cache-size
	local dm_pids=""
	dm_pids=$(pidof dnsmasq 2>/dev/null || true)
	[ -z "${dm_pids}" ] || kill -HUP ${dm_pids} >/dev/null 2>&1 || true
	acknowledge_dns_settings >/dev/null 2>&1 || true
	echo "SMARTDNS_RELOADED"
	return 0
}

chinadns_load_cache_cfg() {
	local raw_b64="" decoded="" vals=""
	CHNG_CACHE_ENABLE=1
	CHNG_CACHE_SIZE=4096
	CHNG_CACHE_TTL_MIN=0
	CHNG_CACHE_TTL_MAX=600
	CHNG_CACHE_NODATA_TTL=60
	CHNG_CACHE_STALE=3600
	CHNG_CACHE_REFRESH=20
	CHNG_CACHE_PERSIST=0
	CHNG_VERDICT_ENABLE=1
	CHNG_VERDICT_SIZE=4096
	CHNG_VERDICT_PERSIST=0

	raw_b64="$(dbus get ss_basic_chng_cache_cfg 2>/dev/null)"
	[ -n "${raw_b64}" ] || return 0
	decoded="$(printf '%s' "${raw_b64}" | base64 -d 2>/dev/null || true)"
	[ -n "${decoded}" ] || return 0
	vals="$(printf '%s' "${decoded}" | jq -r '
		def clamp($v; $lo; $hi; $def):
			if ($v | type) == "number" then
				($v | floor) | if . < $lo then $lo elif . > $hi then $hi else . end
			elif ($v | type) == "string" and ($v | test("^[0-9]+$")) then
				($v | tonumber | floor) | if . < $lo then $lo elif . > $hi then $hi else . end
			elif ($v | type) == "boolean" then
				if $v then 1 else 0 end
			else $def end;
		[
			clamp(.enable; 0; 1; 1),
			clamp(.size; 0; 65536; 4096),
			clamp(.ttl_min; 0; 86400; 0),
			clamp(.ttl_max; 0; 604800; 600),
			clamp(.nodata_ttl; 0; 3600; 60),
			clamp(.stale; 0; 604800; 3600),
			clamp(.refresh; 0; 100; 20),
			clamp(.persist; 0; 1; 0),
			clamp(.verdict_enable; 0; 1; 1),
			clamp(.verdict_size; 0; 65536; 4096),
			clamp(.verdict_persist; 0; 1; 0)
		] | map(tostring) | join(" ")
	' 2>/dev/null || true)"
	[ -n "${vals}" ] || return 0
	read -r CHNG_CACHE_ENABLE CHNG_CACHE_SIZE CHNG_CACHE_TTL_MIN CHNG_CACHE_TTL_MAX \
		CHNG_CACHE_NODATA_TTL CHNG_CACHE_STALE CHNG_CACHE_REFRESH CHNG_CACHE_PERSIST \
		CHNG_VERDICT_ENABLE CHNG_VERDICT_SIZE CHNG_VERDICT_PERSIST <<-EOF
		${vals}
	EOF
	if [ "${CHNG_CACHE_TTL_MAX}" -gt 0 ] && [ "${CHNG_CACHE_TTL_MIN}" -gt "${CHNG_CACHE_TTL_MAX}" ]; then
		CHNG_CACHE_TTL_MIN="${CHNG_CACHE_TTL_MAX}"
	fi
}

chinadns_emit_nocache_domains() {
	local raw_b64="" cfg_b64=""
	raw_b64="$(dbus get ss_basic_chng_nocache 2>/dev/null)"
	cfg_b64="$(dbus get ss_basic_chng_cache_cfg 2>/dev/null)"
	if [ -z "${raw_b64}" ] && [ -z "${cfg_b64}" ]; then
		echo "asuscomm.com"
		return 0
	fi
	[ -n "${raw_b64}" ] || return 0
	printf '%s' "${raw_b64}" | base64 -d 2>/dev/null | awk '
		{
			sub(/\r$/, "")
			sub(/#.*/, "")
			gsub(/^[ \t]+|[ \t]+$/, "")
			if ($0 == "") next
			gsub(/^\*\./, "")
			gsub(/^\./, "")
			gsub(/\.$/, "")
			d = tolower($0)
			# chinadns-ng cache-ignore supports up to 8 domain labels
			if (d ~ /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/ && split(d, a, ".") <= 8 && !(d in seen)) {
				seen[d] = 1
				print d
			}
		}
	'
}

chinadns_write_cache_block() {
	local dom=""
	echo "# === FANCYSS_CHNG_CACHE_BEGIN ==="
	echo "# dns 缓存"
	if [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
		echo "cache 0"
	else
		echo "cache ${CHNG_CACHE_SIZE}"
		echo "cache-stale ${CHNG_CACHE_STALE}"
		echo "cache-refresh ${CHNG_CACHE_REFRESH}"
		[ "${CHNG_CACHE_TTL_MIN}" -gt 0 ] && echo "cache-min-ttl ${CHNG_CACHE_TTL_MIN}"
		[ "${CHNG_CACHE_TTL_MAX}" -gt 0 ] && echo "cache-max-ttl ${CHNG_CACHE_TTL_MAX}"
		echo "cache-nodata-ttl ${CHNG_CACHE_NODATA_TTL}"
		for dom in $(chinadns_emit_nocache_domains); do
			echo "cache-ignore ${dom}"
		done
		# Always bind cache-db to /tmp/chinadns_cache.db when cache is enabled so live SIGUSR1
		# inspection and single-domain removal via dns_cache_mgr work cleanly.
		# When persist=0, stale db is cleared before cold startup.
		echo "cache-db /tmp/chinadns_cache.db"
	fi
	echo ""
	echo "# verdict 缓存 (用于 tag:none 域名)"
	if [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
		echo "verdict-cache 0"
	else
		echo "verdict-cache ${CHNG_VERDICT_SIZE}"
		echo "verdict-cache-db /tmp/chinadns_verdict_cache.db"
	fi
	echo "# === FANCYSS_CHNG_CACHE_END ==="
}

chinadns_generate_runtime_conf(){
	local chng_conf="${1:-/tmp/chinadns_ng.conf}"
	# 0. set default var
	local CDNS_LINE=""
	local FDNS_LINE=""
	local CHINA_DNS_1=""
	local CHINA_DNS_2=""
	local CHINA_DNS_3=""
	local TRUST_DNS_1=""
	local TRUST_DNS_2=""
	local TRUST_DNS_3=""
	local DNS_REPEATS=""


	# 1. set default value incase of ssconfig.sh restart after upgrade form old verison below 3.3.8
	set_default "ss_basic_chng" "3"
	set_default "ss_basic_smrt" "3"
	
	set_default "ss_basic_chng_china_dns_1_chk" "1"
	set_default "ss_basic_chng_china_dns_2_chk" "1"
	set_default "ss_basic_chng_china_dns_3_chk" "1"
	set_default "ss_basic_chng_china_net_1_typ" "udp"
	set_default "ss_basic_chng_china_net_2_typ" "tcp"
	set_default "ss_basic_chng_china_net_3_typ" "dot"

	set_default "ss_basic_chng_china_udp_1_opt" "isp_udp_1"
	set_default "ss_basic_chng_china_udp_1_usr" "114.114.114.114"
	set_default "ss_basic_chng_china_udp_2_opt" "223.5.5.5"
	set_default "ss_basic_chng_china_udp_2_usr" "114.114.115.115"
	set_default "ss_basic_chng_china_udp_3_opt" "223.5.5.5"
	set_default "ss_basic_chng_china_udp_3_usr" "114.114.115.115"
	
	set_default "ss_basic_chng_china_tcp_1_opt" "119.28.28.28"
	set_default "ss_basic_chng_china_tcp_1_usr" "114.114.114.114"
	set_default "ss_basic_chng_china_tcp_2_opt" "119.28.28.28"
	set_default "ss_basic_chng_china_tcp_2_usr" "114.114.115.115"
	set_default "ss_basic_chng_china_tcp_3_opt" "119.28.28.28"
	set_default "ss_basic_chng_china_tcp_3_usr" "114.114.115.115"

	set_default "ss_basic_chng_china_dot_1_opt" "dns.alidns.com@223.5.5.5"
	set_default "ss_basic_chng_china_dot_1_usr" "114.114.114.114"
	set_default "ss_basic_chng_china_dot_2_opt" "dns.alidns.com@223.5.5.5"
	set_default "ss_basic_chng_china_dot_2_usr" "114.114.115.115"
	set_default "ss_basic_chng_china_dot_3_opt" "dns.alidns.com@223.5.5.5"
	set_default "ss_basic_chng_china_dot_3_usr" "114.114.115.115"
	
	set_default "ss_basic_chng_trust_dns_1_chk" "1"
	set_default "ss_basic_chng_trust_dns_2_chk" "1"
	set_default "ss_basic_chng_trust_dns_3_chk" "1"
	set_default "ss_basic_chng_trust_net_1_typ" "udp"
	set_default "ss_basic_chng_trust_net_2_typ" "tcp"
	set_default "ss_basic_chng_trust_net_3_typ" "dot"

	set_default "ss_basic_chng_trust_udp_1_opt" "8.8.8.8"
	set_default "ss_basic_chng_trust_udp_1_usr" "8.8.8.8:53"
	set_default "ss_basic_chng_trust_udp_2_opt" "1.1.1.1"
	set_default "ss_basic_chng_trust_udp_2_usr" "8.8.8.8:53"
	set_default "ss_basic_chng_trust_udp_3_opt" "9.9.9.9"
	set_default "ss_basic_chng_trust_udp_3_usr" "8.8.8.8:53"
	
	set_default "ss_basic_chng_trust_tcp_1_opt" "1.1.1.1"
	set_default "ss_basic_chng_trust_tcp_1_usr" "8.8.8.8:53"
	set_default "ss_basic_chng_trust_tcp_2_opt" "8.8.8.8"
	set_default "ss_basic_chng_trust_tcp_2_usr" "8.8.8.8:53"
	set_default "ss_basic_chng_trust_tcp_3_opt" "9.9.9.9"
	set_default "ss_basic_chng_trust_tcp_3_usr" "8.8.8.8:53"

	set_default "ss_basic_chng_trust_dot_1_opt" "dns.google.com@8.8.8.8"
	set_default "ss_basic_chng_trust_dot_1_usr" "dns.google.com@8.8.8.8"
	set_default "ss_basic_chng_trust_dot_2_opt" "dns.google.com@8.8.8.8"
	set_default "ss_basic_chng_trust_dot_2_usr" "dns.google.com@8.8.8.8"
	set_default "ss_basic_chng_trust_dot_3_opt" "dns.google.com@8.8.8.8"
	set_default "ss_basic_chng_trust_dot_3_usr" "dns.google.com@8.8.8.8"

	set_default "ss_basic_chng_ipv6_drop_direc" "0"
	set_default "ss_basic_chng_ipv6_drop_proxy" "1"
	set_default "ss_basic_chng_dns_query_times" "1"

	echo_date "----------------------- start chinadns-ng -----------------------"
	echo_date "💾 生成chinadns-ng配置文件，用于国内外DNS分流..."

	check_fix_isp(){
		local dns_para=$1
		local dns_seq=$2
		local dns_default=$3
		local dns_addr dns_port dns_explicit

		case "$dns_para" in 99|isp_udp_1|isp_udp_2|isp_udp_v6_1|isp_udp_v6_2) return 0 ;; esac

		{
			read -r dns_addr
			read -r dns_port
			read -r dns_explicit
		} <<-EOF
		$(parse_dns_addr_port "${dns_para}")
		EOF
		
		__valid_ip46 "${dns_addr}"
		if [ "$?" == "0" ]; then
			# ipv4
			ipset test chnroute "${dns_addr}" >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 不是国内ip
				ipset test ignlist "${dns_addr}" >/dev/null 2>&1
				if [ "$?" != "0" ]; then
					# 不是局域网地址
					echo_date "⚠️ 检测到中国DNS-${dns_seq}的udp DNS：${dns_para}不是国内ip，切换为${dns_default}！"
					eval "ss_basic_chng_china_udp_${dns_seq}_opt=\$dns_default"
					dbus set "ss_basic_chng_china_udp_${dns_seq}_opt=$dns_default"
				fi
			fi
		elif [ "$?" == "1" ]; then
			# ipv6
			ipset test chnroute6 "${dns_addr}" >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 不是国内ip
				ipset test ignlist6 "${dns_addr}" >/dev/null 2>&1
				if [ "$?" != "0" ]; then
					echo_date "⚠️ 检测到中国DNS-${dns_seq}的udp DNS：${dns_para}不是国内ip，切换为${dns_default}！"
					eval "ss_basic_chng_china_udp_${dns_seq}_opt=\$dns_default"
					dbus set "ss_basic_chng_china_udp_${dns_seq}_opt=$dns_default"
				fi
			fi
		else
			# 不是ip，帮忙纠正
			echo_date "⚠️ 检测到中国DNS-${dns_seq}的udp DNS：${dns_para}不是正确的ip，切换为${dns_default}！"
			eval "ss_basic_chng_china_udp_${dns_seq}_opt=\$dns_default"
			dbus set "ss_basic_chng_china_udp_${dns_seq}_opt=$dns_default"
		fi
	}

	# 非回国模式下，检测用户的isp dns是否为国外dns（是否在中国dns-1/-2/-3中使用了国外dns）
	if [ "${ss_basic_mode}" != "6" ]; then
		if [ "${ss_basic_chng_china_dns_1_chk}" == "1" -a "${ss_basic_chng_china_net_1_typ}" == "udp" ];then
			check_fix_isp ${ss_basic_chng_china_udp_1_opt} 1 223.5.5.5
		fi
		if [ "${ss_basic_chng_china_dns_2_chk}" == "1" -a "${ss_basic_chng_china_net_2_typ}" == "udp" ];then
			check_fix_isp ${ss_basic_chng_china_udp_2_opt} 2 223.6.6.6
		fi
		if [ "${ss_basic_chng_china_dns_3_chk}" == "1" -a "${ss_basic_chng_china_net_3_typ}" == "udp" ];then
			check_fix_isp ${ss_basic_chng_china_udp_3_opt} 3 119.29.29.29
		fi
	fi

	check_user_dns(){
		local dns_para=$1
		local dns_seq=$2
		local dns_default=$3
		local dns_type=$4
		local addr port explicit_port

		{
			read -r addr
			read -r port
			read -r explicit_port
		} <<-EOF
		$(parse_dns_addr_port "${dns_para}")
		EOF

		__valid_ip46 "${addr}"
		if [ "$?" == "0" ]; then
			# ipv4
			ipset test chnroute ${addr} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 不是国内ip
				ipset test ignlist ${addr} >/dev/null 2>&1
				if [ "$?" != "0" ]; then
					echo_date "⚠️ 检测到中国DNS-${dns_seq}的${dns_type} DNS：${dns_para}不是国内ip，切换为${dns_default}！"
					eval "ss_basic_chng_china_${dns_type}_${dns_seq}_usr=\$dns_default"
					dbus set "ss_basic_chng_china_${dns_type}_${dns_seq}_usr=$dns_default"
				fi
			fi
		elif [ "$?" == "1" ]; then
			# ipv6
			ipset test chnroute6 ${addr} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 不是国内ip
				ipset test ignlist6 ${addr} >/dev/null 2>&1
				if [ "$?" != "0" ]; then
					echo_date "⚠️ 检测到中国DNS-${dns_seq}的${dns_type} DNS：${dns_para}不是国内ip，切换为${dns_default}！"
					eval "ss_basic_chng_china_${dns_type}_${dns_seq}_usr=\$dns_default"
					dbus set "ss_basic_chng_china_${dns_type}_${dns_seq}_usr=$dns_default"
				fi
			fi
		else
			# 不是ip，帮忙纠正
			echo_date "⚠️ 检测到中国DNS-${dns_seq}的${dns_type} DNS：${dns_para}不是正确的ip，切换为${dns_default}！"
			eval "ss_basic_chng_china_${dns_type}_${dns_seq}_usr=\$dns_default"
			dbus set "ss_basic_chng_china_${dns_type}_${dns_seq}_usr=$dns_default"
		fi
	}
	
	# 检测用户设置的中国udp/tcp DNS-1/-2/-3，自定义dns是否为国外dns
	if [ "${ss_basic_mode}" != "6" ]; then
		# udp
		if [ "${ss_basic_chng_china_dns_1_chk}" == "1" -a "${ss_basic_chng_china_net_1_typ}" == "udp" -a "${ss_basic_chng_china_udp_1_opt}" == "99" ];then
			check_user_dns ${ss_basic_chng_china_udp_1_usr} 1 223.5.5.5 udp
		fi
		if [ "${ss_basic_chng_china_dns_2_chk}" == "1" -a "${ss_basic_chng_china_net_2_typ}" == "udp" -a "${ss_basic_chng_china_udp_2_opt}" == "99" ];then
			check_user_dns ${ss_basic_chng_china_udp_2_usr} 2 223.6.6.6 udp
		fi
		if [ "${ss_basic_chng_china_dns_3_chk}" == "1" -a "${ss_basic_chng_china_net_3_typ}" == "udp" -a "${ss_basic_chng_china_udp_3_opt}" == "99" ];then
			check_user_dns ${ss_basic_chng_china_udp_3_usr} 3 119.29.29.29 udp
		fi

		# tcp
		if [ "${ss_basic_chng_china_dns_1_chk}" == "1" -a "${ss_basic_chng_china_net_1_typ}" == "tcp" -a "${ss_basic_chng_china_tcp_1_opt}" == "99" ];then
			check_user_dns ${ss_basic_chng_china_tcp_1_usr} 1 223.5.5.5 tcp
		fi
		if [ "${ss_basic_chng_china_dns_2_chk}" == "1" -a "${ss_basic_chng_china_net_2_typ}" == "tcp" -a "${ss_basic_chng_china_tcp_2_opt}" == "99" ];then
			check_user_dns ${ss_basic_chng_china_tcp_2_usr} 2 223.6.6.6 tcp
		fi
		if [ "${ss_basic_chng_china_dns_3_chk}" == "1" -a "${ss_basic_chng_china_net_3_typ}" == "tcp" -a "${ss_basic_chng_china_tcp_3_opt}" == "99" ];then
			check_user_dns ${ss_basic_chng_china_tcp_3_usr} 3 119.28.28.28 tcp
		fi
		
	fi

	# 1. 避免用户乱设置给关掉，强制要求中国DNS不能三个都不选
	if [ "${ss_basic_chng_china_dns_1_chk}" != "1" -a "${ss_basic_chng_china_dns_2_chk}" != "1" -a "${ss_basic_chng_china_dns_3_chk}" != "1" ];then
		echo_date "⚠️ 检测到中国DNS-1、中国DNS-2和中国DNS-3均未开启，至少需要指定一个国内上游DNS！"
		echo_date "⤴️ 自动开启中国DNS-1和中国DNS-2！"
		ss_basic_chng_china_dns_1_chk=1
		dbus set ss_basic_chng_china_dns_1_chk=1
		ss_basic_chng_china_dns_2_chk=1
		dbus set ss_basic_chng_china_dns_2_chk=1
	fi

	# 2. 避免用户乱设置给关掉，强制要求可信DNS不能三个都不选
	if [ "${ss_basic_chng_trust_dns_1_chk}" != "1" -a "${ss_basic_chng_trust_dns_2_chk}" != "1" -a "${ss_basic_chng_trust_dns_3_chk}" != "1" ];then
		echo_date "⚠️ 检测到可信DNS-1、可信DNS-2和可信DNS-3均未开启，至少需要指定一个可信上游DNS！"
		echo_date "⤴️ 自动开启可信DNS-1和可信DNS-2！"
		ss_basic_chng_trust_dns_1_chk="1"
		dbus set ss_basic_chng_trust_dns_1_chk="1"
		ss_basic_chng_trust_dns_2_chk="1"
		dbus set ss_basic_chng_trust_dns_2_chk="1"
	fi
	
	# 3. chinadns-ng的启动参数检查
	# if [ -n "${ss_basic_chng_dns_query_times}" ];then
	# 	if [ $(number_test ${ss_basic_chng_dns_query_times}) != "0" ];then
	# 		echo_date "⚠️ chinadns-ng重复发包次数填写错误，自动更正为1！"
	# 		ss_basic_chng_dns_query_times="1"
	# 		dbus set ss_basic_chng_dns_query_times="1"
	# 	fi
	# 	if [ ${ss_basic_chng_dns_query_times} -gt "3" ];then
	# 		echo_date "⚠️ chinadns-ng重复发包次数填为${ss_basic_chng_dns_query_times}！建议此处设置不超过3！继续！"
	# 	fi
	# 	local DNS_REPEATS="repeat-times ${ss_basic_chng_dns_query_times}"
	# fi

	# 4. 生成chinadns-ng的国内DNS
	# 中国DNS-1 (直连) 🌏
	if [ "${ss_basic_chng_china_dns_1_chk}" == "1" ];then
		local CDNS_1=$(get_dns china 1)
		if [ "${ss_basic_dns_serverx}" == "1" ];then
			echo_date "🔍️ → chinadns-ng (china) → ${CDNS_1%%\?*}"
		else
			echo_date "🔍️ → dnsmasq → chinadns-ng (china) → ${CDNS_1%%\?*}"
		fi
	fi

	# 中国DNS-2 (直连) 🌏
	if [ "${ss_basic_chng_china_dns_2_chk}" == "1" ];then
		local CDNS_2=$(get_dns china 2)
		if [ "${ss_basic_dns_serverx}" == "1" ];then
			echo_date "🔍️ → chinadns-ng (china) → ${CDNS_2%%\?*}"
		else
			echo_date "🔍️ → dnsmasq → chinadns-ng (china) → ${CDNS_2%%\?*}"
		fi
	fi

	# 中国DNS-3 (直连) 🌏
	if [ "${ss_basic_chng_china_dns_3_chk}" == "1" ];then
		local CDNS_3=$(get_dns china 3)
		if [ "${ss_basic_dns_serverx}" == "1" ];then
			echo_date "🔍️ → chinadns-ng (china) → ${CDNS_3%%\?*}"
		else
			echo_date "🔍️ → dnsmasq → chinadns-ng (china) → ${CDNS_3%%\?*}"
		fi
	fi

	# Two ISP slots may coincide on this lease and diverge on the next one.
	disable_duplicate() {
		local i net option
		for i in "$1" "$2"; do
			eval "net=\$ss_basic_chng_china_net_${i}_typ"
			eval "option=\$ss_basic_chng_china_udp_${i}_opt"
			case "$net:$option" in udp:isp_udp_1|udp:isp_udp_2|udp:isp_udp_v6_1|udp:isp_udp_v6_2) return 0 ;; esac
		done
		dbus set "ss_basic_chng_china_dns_${2}_chk=0"
	}
	if [ "$CDNS_1" == "$CDNS_2" ] && [ "$CDNS_2" == "$CDNS_3" ]; then
		# 三个变量都相同
		if [ -n "$CDNS_1" ]; then
			#三个变量都相同，且都是非空
			echo_date "⚠️检测到三个中国DNS设置相同！请更改设置，本次仅使用第一个，关闭其余两个！"
			disable_duplicate 1 2
			disable_duplicate 1 3
			unset CDNS_2
			unset CDNS_3
		fi
	elif [ "$CDNS_1" == "$CDNS_2" ]; then
		# 第1和第2变量相同，但与第3不同
		if [ -n "$CDNS_1" ]; then
			echo_date "⚠️ 检测到中国DNS-1和中国DNS-2设置相同，自动关闭中国DNS-2！"
			disable_duplicate 1 2
			unset CDNS_2
		fi
	elif [ "$CDNS_1" == "$CDNS_3" ]; then
		# 第1和第3变量相同，但与第2不同
		if [ -n "$CDNS_1" ]; then
			echo_date "⚠️ 检测到中国DNS-1和中国DNS-3设置相同，自动关闭中国DNS-3！"
			disable_duplicate 1 3
			unset CDNS_3
		fi
	elif [ "$CDNS_2" == "$CDNS_3" ]; then
		# 第2和第3变量相同，但与第1不同
		if [ -n "$CDNS_2" ]; then
			echo_date "⚠️ 检测到中国DNS-2和中国DNS-3设置相同，自动关闭中国DNS-3！"
			disable_duplicate 2 3
			unset CDNS_3
		fi
	fi

	# 5. 生成chinadns-ng的可信DNS
	local FDNS_SKIPPED_UDP_COUNT=0
	# 可信DNS-1 (代理) 🚀
	if [ "${ss_basic_chng_trust_dns_1_chk}" == "1" ];then
		local FDNS_1=$(get_dns trust 1)
		if [ -n "${FDNS_1}" ];then
			if [ "${ss_basic_dns_serverx}" == "1" ];then
				echo_date "🔍️ → chinadns-ng (trust) → $(get_proxy_type "$(get_dns_effective_net trust 1)") → ${FDNS_1%%\?*}"
			else
				echo_date "🔍️ → dnsmasq → chinadns-ng (trust) → $(get_proxy_type "$(get_dns_effective_net trust 1)") → ${FDNS_1%%\?*}"
			fi
		else
			FDNS_SKIPPED_UDP_COUNT=$((FDNS_SKIPPED_UDP_COUNT + 1))
		fi
	fi

	# 可信DNS-2 (代理) 🚀
	if [ "${ss_basic_chng_trust_dns_2_chk}" == "1" ];then
		local FDNS_2=$(get_dns trust 2)
		if [ -n "${FDNS_2}" ];then
			if [ "${ss_basic_dns_serverx}" == "1" ];then
				echo_date "🔍️ → chinadns-ng (trust) → $(get_proxy_type "$(get_dns_effective_net trust 2)") → ${FDNS_2%%\?*}"
			else
				echo_date "🔍️ → dnsmasq → chinadns-ng (trust) → $(get_proxy_type "$(get_dns_effective_net trust 2)") → ${FDNS_2%%\?*}"
			fi
		else
			FDNS_SKIPPED_UDP_COUNT=$((FDNS_SKIPPED_UDP_COUNT + 1))
		fi
	fi

	# 可信DNS-3 (代理) 🚀
	if [ "${ss_basic_chng_trust_dns_3_chk}" == "1" ];then
		local FDNS_3=$(get_dns trust 3)
		if [ -n "${FDNS_3}" ];then
			if [ "${ss_basic_dns_serverx}" == "1" ];then
				echo_date "🔍️ → chinadns-ng (trust) → $(get_proxy_type "$(get_dns_effective_net trust 3)") → ${FDNS_3%%\?*}"
			else
				echo_date "🔍️ → dnsmasq → chinadns-ng (trust) → $(get_proxy_type "$(get_dns_effective_net trust 3)") → ${FDNS_3%%\?*}"
			fi
		else
			FDNS_SKIPPED_UDP_COUNT=$((FDNS_SKIPPED_UDP_COUNT + 1))
		fi
	fi

	if ! proxy_core_supports_udp && [ "${FDNS_SKIPPED_UDP_COUNT}" -gt 0 ];then
		echo_date "⚠️chinadns-ng：已跳过 ${FDNS_SKIPPED_UDP_COUNT} 个可信 UDP DNS。"
	fi
	if ! proxy_core_supports_udp && [ -z "${FDNS_1}${FDNS_2}${FDNS_3}" ];then
		FDNS_1="tcp://8.8.8.8"
		echo_date "⚠️chinadns-ng：可信组没有可用 TCP/DoT DNS，已使用 tcp://8.8.8.8 兜底。"
	fi

	if [ "$FDNS_1" == "$FDNS_2" ] && [ "$FDNS_2" == "$FDNS_3" ]; then
		# 三个变量都相同
		if [ -n "$FDNS_1" ]; then
			#三个变量都相同，且都是非空
			echo_date "⚠️ 检测到三个可信DNS设置相同！请更改设置，本次仅使用第一个，关闭其余两个！"
			dbus set ss_basic_chng_trust_dns_2_chk=0
			dbus set ss_basic_chng_trust_dns_3_chk=0
			unset FDNS_2
			unset FDNS_3
		fi
	elif [ "$FDNS_1" == "$FDNS_2" ]; then
		# 第1和第2变量相同，但与第3不同
		if [ -n "$FDNS_1" ]; then
			echo_date "⚠️ 检测到可信DNS-1和可信DNS-2设置相同，自动关闭可信DNS-2！"
			dbus set ss_basic_chng_trust_dns_2_chk=0
			unset FDNS_2
		fi
	elif [ "$FDNS_1" == "$FDNS_3" ]; then
		# 第1和第3变量相同，但与第2不同
		if [ -n "$FDNS_1" ]; then
			echo_date "⚠️ 检测到可信DNS-1和可信DNS-3设置相同，自动关闭可信DNS-3！"
			dbus set ss_basic_chng_trust_dns_3_chk=0
			unset FDNS_3
		fi
	elif [ "$FDNS_2" == "$FDNS_3" ]; then
		# 第2和第3变量相同，但与第1不同
		if [ -n "$FDNS_2" ]; then
			echo_date "⚠️ 检测到可信DNS-2和可信DNS-3设置相同，自动关闭可信DNS-3！"
			dbus set ss_basic_chng_trust_dns_3_chk=0
			unset FDNS_3
		fi
	fi

	# [ -n "$CDNS_1" ] && echo_date "CDNS_1: $CDNS_1"
	# [ -n "$CDNS_2" ] && echo_date "CDNS_2: $CDNS_2"
	# [ -n "$CDNS_3" ] && echo_date "CDNS_3: $CDNS_3"
	# [ -n "$FDNS_1" ] && echo_date "FDNS_1: $FDNS_1"
	# [ -n "$FDNS_2" ] && echo_date "FDNS_2: $FDNS_2"
	# [ -n "$FDNS_3" ] && echo_date "FDNS_3: $FDNS_3"


	if [ -n "${CDNS_1}" -a -n "${CDNS_2}" -a -n "${CDNS_3}" ]; then
		local CDNS_LINE=${CDNS_1},${CDNS_2},${CDNS_3}
	elif [ -n "${CDNS_1}" -a -n "${CDNS_2}" -a -z "${CDNS_3}" ]; then
		local CDNS_LINE=${CDNS_1},${CDNS_2}
	elif [ -n "${CDNS_1}" -a -z "${CDNS_2}" -a -n "${CDNS_3}" ]; then
		local CDNS_LINE=${CDNS_1},${CDNS_3}
	elif [ -z "${CDNS_1}" -a -n "${CDNS_2}" -a -n "${CDNS_3}" ]; then
		local CDNS_LINE=${CDNS_2},${CDNS_3}
	elif [ -n "${CDNS_1}" -a -z "${CDNS_2}" -a -z "${CDNS_3}" ]; then
		local CDNS_LINE=${CDNS_1}
	elif [ -z "${CDNS_1}" -a -n "${CDNS_2}" -a -z "${CDNS_3}" ]; then
		local CDNS_LINE=${CDNS_2}
	elif [ -z "${CDNS_1}" -a -z "${CDNS_2}" -a -n "$CDN{}S_3" ]; then
		local CDNS_LINE=${CDNS_3}
	fi
	
	if [ -n "${FDNS_1}" -a -n "${FDNS_2}" -a -n "${FDNS_3}" ]; then
		local FDNS_LINE=${FDNS_1},${FDNS_2},${FDNS_3}
	elif [ -n "${FDNS_1}" -a -n "${FDNS_2}" -a -z "${FDNS_3}" ]; then
		local FDNS_LINE=${FDNS_1},${FDNS_2}
	elif [ -n "${FDNS_1}" -a -z "${FDNS_2}" -a -n "${FDNS_3}" ]; then
		local FDNS_LINE=${FDNS_1},${FDNS_3}
	elif [ -z "${FDNS_1}" -a -n "${FDNS_2}" -a -n "${FDNS_3}" ]; then
		local FDNS_LINE=${FDNS_2},${FDNS_3}
	elif [ -n "${FDNS_1}" -a -z "${FDNS_2}" -a -z "${FDNS_3}" ]; then
		local FDNS_LINE=${FDNS_1}
	elif [ -z "${FDNS_1}" -a -n "${FDNS_2}" -a -z "${FDNS_3}" ]; then
		local FDNS_LINE=${FDNS_2}
	elif [ -z "${FDNS_1}" -a -z "${FDNS_2}" -a -n "${FDNS_3}" ]; then
		local FDNS_LINE=${FDNS_3}
	fi

	# 3. 给出警告，可信DNS里至少需要一个tcp/dot服务器（避免因全部使用udp服务器，而服务器不支持udp导致问题）
	local F_RET=$(echo ${FDNS_LINE} | grep -E "tcp|tls")
	if [ -z "${F_RET}" ];then
		echo_date "⚠️ 警告：建议可信DNS里至少启用一个tcp/dot服务器，以避免代理节点不支持udp"
	fi

	if [ "${ss_basic_dns_serverx}" == "1" ];then
		local chng_bind_port=53
	else
		local chng_bind_port=7913
	fi

	# gen chinadns-ng conf
	rm -rf "${chng_conf}"
	cat >>"${chng_conf}" <<-EOF
		# 监听地址和端口
		bind-addr ::
		bind-port ${chng_bind_port}@udp

		proxy-server socks5://127.0.0.1:23456
		proxy-group gfw,black,router
		proxy-protocol tcp,tls,udp
		
	EOF

	echo "# 国内上游" >>"${chng_conf}"
	[ -n "$CDNS_1" ] && echo "china-dns $CDNS_1" >>"${chng_conf}"
	[ -n "$CDNS_2" ] && echo "china-dns $CDNS_2" >>"${chng_conf}"
	[ -n "$CDNS_3" ] && echo "china-dns $CDNS_3" >>"${chng_conf}"
	echo "" >>"${chng_conf}"
	echo "# 可信上游" >>"${chng_conf}"
	[ -n "$FDNS_1" ] && echo "trust-dns $FDNS_1" >>"${chng_conf}"
	[ -n "$FDNS_2" ] && echo "trust-dns $FDNS_2" >>"${chng_conf}"
	[ -n "$FDNS_3" ] && echo "trust-dns $FDNS_3" >>"${chng_conf}"
		
	if [ "${ss_basic_chng}" == "1" ];then
		cat >>"${chng_conf}" <<-EOF
			
			# 国内优先：gfwlist黑名单模式（chnlist仅用于国内DNS选路）
			chnlist-file /tmp/chnlist.txt
			gfwlist-file /tmp/gfwlist.txt
			default-tag chn
						
			# 收集 tag:gfw 域名的 IP，用于走代理
			add-taggfw-ip gfwlist,gfwlist6
			
		EOF
	elif [ "${ss_basic_chng}" == "2" ];then
		cat >>"${chng_conf}" <<-EOF
			
			# 国外优先：chnlist白名单模式（chnlist仅用于国内DNS选路，直连由chnroute与white_list决定）
			chnlist-file /tmp/chnlist.txt
			gfwlist-file /tmp/gfwlist.txt
			default-tag gfw
						
			# 收集 tag:gfw 域名的 IP
			add-taggfw-ip gfwlist,gfwlist6
			
		EOF
	elif [ "${ss_basic_chng}" == "3" ];then
		# 智能判断：chnroute模式
		# 1. 先匹配chnlist.txt内域名，用国内上游解析（仅用于DNS选路，不写入直连ipset；是否直连由chnroute与white_list决定）
		# 2. 再匹配gfwlist.txt内域名，用可信上游解析，并将解析ip结果存于ipset:gfwlist,gfwlist6中
		# 3. 其余域名请求，即chnlist和gfwlist均未匹配上的，同时用国内和可信上游解析，解析结果如果是大陆ip，则走直连，如果是海外ip则走代理
		cat >>"${chng_conf}" <<-EOF
			
			# 智能判断：chnroute模式
			chnlist-file /tmp/chnlist.txt
			gfwlist-file /tmp/gfwlist.txt
			chnlist-first
			
			# 收集 tag:gfw 域名的 IP
			add-taggfw-ip gfwlist,gfwlist6
			
		EOF
	fi
	
	# defalut
	cat >>"${chng_conf}" <<-EOF
		# 当前节点服务器域名直连解析
	EOF
chinadns_resolve_airport_host_ip() {
	local host="$1"
	local dns_srv=""
	local resolved=""
	[ -n "${host}" ] || return 1
	for dns_srv in "${ISP_DNS1:-}" "223.5.5.5" "119.29.29.29"; do
		[ -n "${dns_srv}" ] || continue
		resolved="$(run dnsclient -4 -t 2 -i 0 "@${dns_srv}" "${host}" 2>/dev/null | head -n1)"
		if fss_dns_is_ip_literal "${resolved}" 2>/dev/null; then
			printf '%s\n' "${resolved}"
			return 0
		fi
	done
	return 1
}

chinadns_append_airport_groups() {
	local outfile="$1"
	local cdns_line="$2"
	local targets=""
	local sep="$(printf '\037')"
	local idx=0
	local target_count=0
	local sidecar_port=7914
	local target_id="" airport_identity="" airport_label="" airport_plan=""
	local airport_domain_file="" urls_file=""

	[ "${AIRPORT_DNS_ACTIVE}" = "1" ] || return 0
	targets="$(fss_airport_runtime_iter_targets_tsv 2>/dev/null)" || return 0
	[ -n "${targets}" ] || return 0
	rm -f /tmp/smartdns_airport_sidecar_*.conf >/dev/null 2>&1
	local _stale_sc_pids=""
	_stale_sc_pids="$(ps w 2>/dev/null | awk '/[s]martdns.*smartdns_airport_sidecar_/{print $1}')"
	[ -n "${_stale_sc_pids}" ] && kill ${_stale_sc_pids} >/dev/null 2>&1 || true

	target_count="$(printf '%s\n' "${targets}" | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"

	# ChinaDNS-NG supports up to 20 custom groups (node/white/black/router/null use up to 5).
	# Up to 12 airport/policy strategy groups run natively in ChinaDNS-NG; above 12, consolidate into one lightweight smartdns sidecar.
	if [ "${target_count}" -gt 12 ]; then
		local sidecar_file="/tmp/smartdns_airport_sidecar_all.conf"
		cat > "${sidecar_file}" <<-EOF
			bind 127.0.0.1:${sidecar_port}
			cache-size 256
			prefetch-domain no
			speed-check-mode none
			ca-file /etc/ssl/certs/ca-certificates.crt
		EOF
		[ "${ss_basic_node_ipv4_only}" = "1" ] && echo "force-AAAA-SOA yes" >> "${sidecar_file}"
		local proto="" raw="" addr="" port="" host="" host_ip="" target_ip="" grp=""
		while IFS="${sep}" read -r target_id airport_identity airport_label airport_plan airport_domain_file urls_file
		do
			[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] && [ -s "${urls_file}" ] || continue
			grp="$(smartdns_airport_group_name "${target_id}" 2>/dev/null)" || continue
			printf 'domain-set -name %s -file %s\n' "${grp}" "${airport_domain_file}" >> "${sidecar_file}"
			printf 'domain-rules /domain-set:%s/ -c none -n %s\n' "${grp}" "${grp}" >> "${sidecar_file}"
			while IFS="${sep}" read -r proto raw addr port host host_ip
			do
				[ -n "${proto}" ] || continue
				target_ip=""
				if [ -n "${host_ip}" ]; then
					target_ip="${host_ip}"
				elif [ -n "${host}" ]; then
					target_ip="$(chinadns_resolve_airport_host_ip "${host}" 2>/dev/null || true)"
				fi
				case "${proto}" in
				https)
					if [ -n "${target_ip}" ]; then
						printf 'server-https %s -group %s -exclude-default-group -host-ip %s\n' "${raw}" "${grp}" "${target_ip}" >> "${sidecar_file}"
					else
						printf 'server-https %s -group %s -exclude-default-group\n' "${raw}" "${grp}" >> "${sidecar_file}"
					fi
					;;
				tls)
					if [ -n "${target_ip}" ] && [ -n "${host}" ]; then
						printf 'server-tls %s:%s -group %s -exclude-default-group -host-ip %s\n' "${host}" "${port}" "${grp}" "${target_ip}" >> "${sidecar_file}"
					else
						printf 'server-tls %s -group %s -exclude-default-group\n' "${raw#tls://}" "${grp}" >> "${sidecar_file}"
					fi
					;;
				quic)
					if [ -n "${target_ip}" ]; then
						printf 'server-quic %s -group %s -exclude-default-group -host-ip %s\n' "${raw}" "${grp}" "${target_ip}" >> "${sidecar_file}"
					else
						printf 'server-quic %s -group %s -exclude-default-group\n' "${raw}" "${grp}" >> "${sidecar_file}"
					fi
					;;
				tcp)
					[ -n "${addr}" ] && printf 'server-tcp %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "${addr}" "${port}")" "${grp}" >> "${sidecar_file}"
					;;
				udp)
					[ -n "${addr}" ] && printf 'server %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "${addr}" "${port}")" "${grp}" >> "${sidecar_file}"
					;;
				esac
			done <<-EOF
			$(fss_airport_runtime_iter_dns_items_tsv_from_file "${urls_file}" 2>/dev/null)
			EOF
		done <<-EOF
		${targets}
		EOF
		if [ -s "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}" ]; then
			echo_date "ℹ️检测到 ${target_count} 组机场/域名专属 DNS 策略，启动统一旁路 smartdns（127.0.0.1:${sidecar_port}）以避免超过 chinadns-ng 自定义组上限。"
			run_bg smartdns -f -p - -c "${sidecar_file}"
			cat >> "${outfile}" <<-EOF
				# 机场及域名策略专属节点域名（统一旁路 smartdns）
				group airport_1
				group-dnl ${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}
				group-upstream udp://127.0.0.1#${sidecar_port}
				group-ipset ignlist,ignlist6

			EOF
		fi
		return 0
	fi

	while IFS="${sep}" read -r target_id airport_identity airport_label airport_plan airport_domain_file urls_file
	do
		[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] && [ -s "${urls_file}" ] || continue
		idx=$((idx + 1))

		local native_list=""
		local sidecar_file="/tmp/smartdns_airport_sidecar_${idx}.conf"
		local sidecar_has=0
		local proto="" raw="" addr="" port="" host="" host_ip=""
		local target_ip="" entry="" req_path="" no_scheme=""

		while IFS="${sep}" read -r proto raw addr port host host_ip
		do
			[ -n "${proto}" ] || continue
			entry=""
			case "${proto}" in
			https)
				no_scheme="${raw#*://}"
				case "${no_scheme}" in
				*/*) req_path="/${no_scheme#*/}" ;;
				*) req_path="/dns-query" ;;
				esac
				if [ -n "${host}" ]; then
					target_ip="$(chinadns_resolve_airport_host_ip "${host}" 2>/dev/null || true)"
					[ -n "${target_ip}" ] && entry="https://${host}@${target_ip}#${port}${req_path}"
				elif [ -n "${addr}" ]; then
					entry="https://${addr}#${port}${req_path}"
				fi
				;;
			tls)
				if [ -n "${host_ip}" ] && [ -n "${host}" ]; then
					entry="tls://${host}@${host_ip}#${port}"
				elif [ -n "${host}" ]; then
					target_ip="$(chinadns_resolve_airport_host_ip "${host}" 2>/dev/null || true)"
					[ -n "${target_ip}" ] && entry="tls://${host}@${target_ip}#${port}"
				elif [ -n "${addr}" ]; then
					entry="tls://${addr}#${port}"
				fi
				;;
			tcp|udp)
				if [ -n "${addr}" ]; then
					entry="${proto}://${addr}#${port}"
				fi
				;;
			quic)
				if [ "${sidecar_has}" = "0" ]; then
					cat > "${sidecar_file}" <<-EOF
						bind 127.0.0.1:${sidecar_port}
						cache-size 256
						prefetch-domain no
						speed-check-mode none
					EOF
					[ "${ss_basic_node_ipv4_only}" = "1" ] && echo "force-AAAA-SOA yes" >> "${sidecar_file}"
					sidecar_has=1
				fi
				target_ip=""
				[ -n "${host}" ] && target_ip="$(chinadns_resolve_airport_host_ip "${host}" 2>/dev/null || true)"
				if [ -n "${target_ip}" ]; then
					printf 'server-quic %s -host-ip %s\n' "${raw}" "${target_ip}" >> "${sidecar_file}"
				else
					printf 'server-quic %s\n' "${raw}" >> "${sidecar_file}"
				fi
				;;
			esac
			if [ -n "${entry}" ]; then
				if [ -n "${native_list}" ]; then
					native_list="${native_list},${entry}"
				else
					native_list="${entry}"
				fi
			fi
		done <<-EOF
		$(fss_airport_runtime_iter_dns_items_tsv_from_file "${urls_file}" 2>/dev/null)
		EOF

		if [ -n "${native_list}" ]; then
			rm -f "${sidecar_file}" >/dev/null 2>&1
			echo_date "ℹ️机场【${airport_label:-${airport_identity}}】（${target_id}）专属 DNS 由 chinadns-ng 原生接管，无需启动 smartdns。"
			cat >> "${outfile}" <<-EOF
				# 机场【${airport_label:-${airport_identity}}】（${target_id}）专属节点域名（chinadns-ng 原生）
				group airport_${idx}
				group-dnl ${airport_domain_file}
				group-upstream ${native_list}
				group-ipset ignlist,ignlist6

			EOF
		elif [ "${sidecar_has}" = "1" ] && [ -s "${sidecar_file}" ]; then
			echo_date "ℹ️机场【${airport_label:-${airport_identity}}】（${target_id}）专属 DNS 暂无法由 chinadns-ng 原生覆盖，启动极简旁路 smartdns（127.0.0.1:${sidecar_port}）。"
			run_bg smartdns -f -p - -c "${sidecar_file}"
			cat >> "${outfile}" <<-EOF
				# 机场【${airport_label:-${airport_identity}}】（${target_id}）专属节点域名（极简旁路 smartdns）
				group airport_${idx}
				group-dnl ${airport_domain_file}
				group-upstream udp://127.0.0.1#${sidecar_port}
				group-ipset ignlist,ignlist6

			EOF
			sidecar_port=$((sidecar_port + 1))
		fi
	done <<-EOF
	${targets}
	EOF
}

	# 机场专属 DNS 域名引导文件并入 group node（均走国内直连上游，节省 chinadns-ng 自定义组配额）
	local node_dnl_list=""
	[ -s /tmp/ss_node_domains.txt ] && node_dnl_list="/tmp/ss_node_domains.txt"
	if [ "${AIRPORT_DNS_ACTIVE}" = "1" ]; then
		local _aid="" _albl="" _apln="" _adnsf="" _sep="$(printf '\037')"
		while IFS="${_sep}" read -r _aid _albl _apln
		do
			[ -n "${_aid}" ] || continue
			_adnsf="$(fss_airport_special_runtime_dns_file "${_aid}" 2>/dev/null || true)"
			if [ -n "${_adnsf}" ] && [ -s "${_adnsf}" ]; then
				if [ -n "${node_dnl_list}" ]; then
					node_dnl_list="${node_dnl_list},${_adnsf}"
				else
					node_dnl_list="${_adnsf}"
				fi
			fi
		done <<-EOF
		$(fss_airport_special_iter_active_tsv 2>/dev/null)
		EOF
	fi
	if [ -n "${node_dnl_list}" ]; then
		cat >>"${chng_conf}" <<-EOF
			group node
			group-dnl ${node_dnl_list}
			group-upstream ${CDNS_LINE}
			group-ipset ignlist,ignlist6

		EOF
	fi
	chinadns_append_airport_groups "${chng_conf}" "${CDNS_LINE}"

	cat >>"${chng_conf}" <<-EOF
		# 域名白名单
		group white
		group-dnl /tmp/white_list.txt
		group-upstream ${CDNS_LINE}
		group-ipset white_list,white_list6

		# 域名黑名单
		group black
		group-dnl /tmp/black_list.txt
		group-upstream ${FDNS_LINE}
		group-ipset black_list,black_list6

		# 控制路由器内部哪些域名需要走代理
		group router
		group-dnl /tmp/rotlist.txt
		group-upstream ${FDNS_LINE}
		group-ipset router,router6
		
	EOF

	if [ "${ss_basic_block_resov}" == "1" ]; then
		cat >>"${chng_conf}" <<-EOF
			group null
			group-dnl /tmp/block_list.txt
			
		EOF
	fi

	# 未匹配域名判决
	cat >>"${chng_conf}" <<-EOF
		# 测试 tag:none 域名的 IP (针对国内上游)
		ipset-name4 chnroute
		ipset-name6 chnroute6
		
	EOF
	
	if [ "${INTERNET6}" == "0" ];then
		# 检测到系统未开启ipv6功能，默认关闭所有ipv6解析
		dbus set ss_basic_internet6_flag=0
		cat >>"${chng_conf}" <<-EOF
			# ipv6请求行为：全部过滤
			no-ipv6
		EOF
	else
		dbus set ss_basic_internet6_flag=1
		local chng_drop_direc="${ss_basic_chng_ipv6_drop_direc}"
		local chng_drop_proxy="${ss_basic_chng_ipv6_drop_proxy}"
		local chng_no_ipv6_rules=""
		local chng_no_ipv6_desc=""
		if ipv6_proxy_enabled; then
			chng_drop_proxy="0"
			echo_date "检测到IPv6透明代理已开启，代理域名的AAAA过滤将自动关闭。"
		fi
		if [ "${chng_drop_direc}" == "0" -a "${chng_drop_proxy}" == "1" ];then
			chng_no_ipv6_desc="过滤代理域名"
			chng_no_ipv6_rules="tag:gfw,tag:router,tag:black,tag:none@ip:non_china"
		elif [ "${chng_drop_direc}" == "1" -a "${chng_drop_proxy}" == "1" ];then
			chng_no_ipv6_desc="过滤全部业务域名，保留节点服务器域名直连解析"
			chng_no_ipv6_rules="tag:chn,tag:white,tag:gfw,tag:router,tag:black,tag:none@ip:china,tag:none@ip:non_china"
		elif [ "${chng_drop_direc}" == "1" -a "${chng_drop_proxy}" == "0" ];then
			chng_no_ipv6_desc="全部直连域名"
			chng_no_ipv6_rules="tag:chn,tag:white,tag:none@ip:china"
		fi
		if [ "${ss_basic_node_ipv4_only}" = "1" ];then
			local node_v6_tags=""
			node_v6_tags="$(awk '$1 == "group" && ($2 == "node" || $2 ~ /^airport_[0-9]+$/) {printf "%stag:%s", (n++ ? "," : ""), $2}' "${chng_conf}" 2>/dev/null)"
			if [ -n "${node_v6_tags}" ];then
				if [ -n "${chng_no_ipv6_rules}" ];then
					chng_no_ipv6_rules="${chng_no_ipv6_rules},${node_v6_tags}"
					chng_no_ipv6_desc="${chng_no_ipv6_desc} + 节点域名仅解析IPv4"
				else
					chng_no_ipv6_rules="${node_v6_tags}"
					chng_no_ipv6_desc="节点域名仅解析IPv4"
				fi
				echo_date "检测到已开启【节点域名仅解析 IPv4】，已对节点域名组（${node_v6_tags}）过滤 AAAA 解析。"
			fi
		fi
		if [ -n "${chng_no_ipv6_rules}" ];then
			cat >>"${chng_conf}" <<-EOF
				# ipv6请求行为：${chng_no_ipv6_desc}
				no-ipv6 ${chng_no_ipv6_rules}
			EOF
		fi
	fi

	# for hosts file
	generate_runtime_hosts_file /tmp/etc/fss_hosts
	
	chinadns_load_cache_cfg
	cat >>"${chng_conf}" <<-EOF
	
		# 过滤dns
		filter-qtype 64,65
	EOF
	if [ -s /tmp/etc/fss_hosts ];then
		cat >>"${chng_conf}" <<-EOF

		# hosts
		hosts /tmp/etc/fss_hosts
		EOF
	fi
	echo "" >>"${chng_conf}"
	chinadns_write_cache_block >> "${chng_conf}"
	cat >>"${chng_conf}" <<-EOF
		
		# dns重复发包
		${DNS_REPEATS}
		
		# 详细日志
		#verbose
	EOF
	[ -s "${chng_conf}" ]
}

start_chinadns_ng(){
	chinadns_generate_runtime_conf "/tmp/chinadns_ng.conf" || return 1
	echo_date "🆗 chinadns-ng配置文件生成完毕，位于/tmp/chinadns_ng.conf"
	echo_date "⚡️ 开启chinadns-ng，用于所有域名的DNS解析..."
	rm -rf /tmp/chinadns@cache.db >/dev/null 2>&1
	rm -rf /tmp/chinadns@verdict-cache.db >/dev/null 2>&1
	if [ "${CHNG_CACHE_PERSIST}" != "1" ] || [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
		rm -f /tmp/chinadns_cache.db >/dev/null 2>&1
	fi
	if [ "${CHNG_VERDICT_PERSIST}" != "1" ] || [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
		rm -f /tmp/chinadns_verdict_cache.db >/dev/null 2>&1
	fi
	rm -rf /tmp/chinadns_log.txt >/dev/null 2>&1

	local pkg_arch=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_ARCH=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
	local pkg_type=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_TYPE=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
	local pkg_exta=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_EXTA=.+"|awk -F "=" '{print $2}'|sed 's/"//g')

	if [ "${pkg_arch}" == "hnd_v8" -o "${pkg_arch}" == "mtk" -o "${pkg_arch}" == "ipq64" ];then
		if [ "${pkg_type}" == "full" -a "${pkg_exta}" == "_debug" ];then
			echo_date "⚡️ 开启chinadns-ng debug模式..."
			local _debug_mode=1
			#sed -i 's/#verbose/verbose/g' /tmp/chinadns_ng.conf
			#sed -i 's/#cache-db \/tmp\/chinadns_cache.db/cache-db \/tmp\/chinadns_cache.db/g' /tmp/chinadns_ng.conf
		fi
	fi
	
	if [ "${_debug_mode}" == "1" ];then
		ulimit -c unlimited
		cd /tmp
		env -i PATH=${PATH} chinadns-ng -C /tmp/chinadns_ng.conf >/tmp/chinadns_log.txt 2>&1 &
	else
		env -i PATH=${PATH} chinadns-ng -C /tmp/chinadns_ng.conf >/dev/null 2>&1 &
	fi
	
	detect_running_status chinadns-ng
	echo_date "---------------------------------------------------------"
}

reload_chinadns_cache() {
	local op="${1:-apply}"
	local target_domain="${2:-}"
	local conf="/tmp/chinadns_ng.conf"
	local pids="" i=0 dm_pids="" dns_plan=""

	dns_plan="$(dbus get ss_basic_dns_plan 2>/dev/null)"
	[ -n "${dns_plan}" ] || dns_plan="1"
	if [ "$(dbus get ss_basic_enable 2>/dev/null)" != "1" ] || [ "${dns_plan}" = "2" ] || ! pidof chinadns-ng >/dev/null 2>&1 || [ ! -r "${conf}" ]; then
		if [ "${op}" = "flush" ]; then
			rm -f /tmp/chinadns_cache.db /tmp/chinadns@cache.db /tmp/chinadns_verdict_cache.db /tmp/chinadns@verdict-cache.db
		fi
		echo "CHINADNS_SAVED_IDLE"
		return 0
	fi

	chinadns_load_cache_cfg

	if [ "${op}" = "apply" ]; then
		local block_file="/tmp/chinadns_cache_block.$$"
		local new_conf="${conf}.$$"
		chinadns_write_cache_block > "${block_file}"
		if grep -q '^# === FANCYSS_CHNG_CACHE_BEGIN ===' "${conf}" 2>/dev/null; then
			awk -v bf="${block_file}" '
				/^# === FANCYSS_CHNG_CACHE_BEGIN ===/ {
					while ((getline line < bf) > 0) print line
					close(bf)
					skip = 1
					next
				}
				/^# === FANCYSS_CHNG_CACHE_END ===/ { skip = 0; next }
				!skip { print }
			' "${conf}" > "${new_conf}"
		else
			awk -v bf="${block_file}" '
				/^[ \t]*(# dns 缓存|# verdict 缓存|cache[ \t]|cache-stale[ \t]|cache-refresh[ \t]|cache-min-ttl[ \t]|cache-max-ttl[ \t]|cache-nodata-ttl[ \t]|cache-ignore[ \t]|#?cache-db[ \t]|verdict-cache[ \t]|verdict-cache-db[ \t])/ { next }
				{ print }
				END {
					print ""
					while ((getline line < bf) > 0) print line
					close(bf)
				}
			' "${conf}" > "${new_conf}"
		fi
		rm -f "${block_file}"
		if [ -s "${new_conf}" ]; then
			mv -f "${new_conf}" "${conf}"
		else
			rm -f "${new_conf}"
			return 1
		fi
	fi

	if [ "${op}" = "remove" ]; then
		if [ -z "${target_domain}" ]; then
			echo "missing domain" >&2
			return 1
		fi
		# Ensure cache-db is present so SIGTERM dumps and restart reloads remaining entries.
		if ! grep -q '^cache-db ' "${conf}" 2>/dev/null; then
			pids=$(pidof chinadns-ng 2>/dev/null || true)
			[ -n "${pids}" ] && kill -USR1 ${pids} >/dev/null 2>&1 || true
			usleep 120000 2>/dev/null || sleep 1
			[ -s /tmp/chinadns@cache.db ] && mv -f /tmp/chinadns@cache.db /tmp/chinadns_cache.db 2>/dev/null || true
			sed -i 's/^[ \t]*#cache-db /cache-db /' "${conf}" 2>/dev/null || true
			grep -q '^cache-db ' "${conf}" 2>/dev/null || echo "cache-db /tmp/chinadns_cache.db" >> "${conf}"
		fi
	fi

	pids=$(pidof chinadns-ng 2>/dev/null || true)
	if [ -n "${pids}" ]; then
		kill -TERM ${pids} >/dev/null 2>&1 || true
		i=0
		while pidof chinadns-ng >/dev/null 2>&1 && [ "${i}" -lt 60 ]; do
			usleep 50000 2>/dev/null || sleep 1
			i=$((i + 1))
		done
		if pidof chinadns-ng >/dev/null 2>&1; then
			kill -KILL ${pids} >/dev/null 2>&1 || true
			usleep 50000 2>/dev/null || sleep 1
		fi
	fi

	if [ "${op}" = "flush" ]; then
		rm -f /tmp/chinadns_cache.db /tmp/chinadns@cache.db /tmp/chinadns_verdict_cache.db /tmp/chinadns@verdict-cache.db
	elif [ "${op}" = "remove" ]; then
		if [ -s /tmp/chinadns_cache.db ] && [ -x /koolshare/bin/dns_cache_mgr ]; then
			/koolshare/bin/dns_cache_mgr -f /tmp/chinadns_cache.db -r "${target_domain}" >/dev/null 2>&1 || true
		fi
		if [ -s /tmp/chinadns_verdict_cache.db ]; then
			awk -v tgt="$(printf '%s' "${target_domain}" | tr 'A-Z' 'a-z')" '
				{
					d = tolower($2)
					n = length(d); m = length(tgt)
					if (d == tgt || (n > m && substr(d, n - m) == "." tgt)) next
					print
				}
			' /tmp/chinadns_verdict_cache.db > /tmp/chinadns_verdict_cache.db.$$ && mv -f /tmp/chinadns_verdict_cache.db.$$ /tmp/chinadns_verdict_cache.db
		fi
	else
		# apply: clear db unless persist=1; if persist=1, purge any newly ignored domains from existing db
		if [ "${CHNG_CACHE_PERSIST}" != "1" ] || [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
			rm -f /tmp/chinadns_cache.db /tmp/chinadns@cache.db
		elif [ -s /tmp/chinadns_cache.db ] && [ -x /koolshare/bin/dns_cache_mgr ]; then
			local _ig=""
			for _ig in $(chinadns_emit_nocache_domains); do
				/koolshare/bin/dns_cache_mgr -f /tmp/chinadns_cache.db -r "${_ig}" >/dev/null 2>&1 || true
			done
		fi
		if [ "${CHNG_VERDICT_PERSIST}" != "1" ] || [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
			rm -f /tmp/chinadns_verdict_cache.db /tmp/chinadns@verdict-cache.db
		fi
	fi

	env -i PATH=${PATH} chinadns-ng -C "${conf}" </dev/null >/dev/null 2>&1 &
	detect_running_status3 "chinadns-ng" "53|7913" "0" >/dev/null 2>&1
	usleep 120000 2>/dev/null || sleep 1
	dm_pids=$(pidof dnsmasq 2>/dev/null || true)
	[ -z "${dm_pids}" ] || kill -HUP ${dm_pids} >/dev/null 2>&1 || true
	if [ "${op}" = "remove" ]; then
		echo "CHINADNS_REMOVED"
	else
		acknowledge_dns_settings >/dev/null 2>&1 || true
		echo "CHINADNS_RELOADED"
	fi
	return 0
}

dns_stop_daemon_graceful() {
	local _ds_bin="$1" _ds_port="$2" _ds_pids="" _ds_i=0
	if [ "${_ds_bin}" = "chinadns-ng" ] && [ -d "/koolshare/perp/chinadns-ng" ]; then
		perpctl d chinadns-ng >/dev/null 2>&1 || true
		rm -rf /koolshare/perp/chinadns-ng >/dev/null 2>&1 || true
	fi
	_ds_pids=$(pidof "${_ds_bin}" 2>/dev/null || true)
	if [ -n "${_ds_pids}" ]; then
		kill -TERM ${_ds_pids} >/dev/null 2>&1 || true
		_ds_i=0
		while pidof "${_ds_bin}" >/dev/null 2>&1 && [ "${_ds_i}" -lt 60 ]; do
			usleep 50000 2>/dev/null || sleep 1
			_ds_i=$((_ds_i + 1))
		done
		_ds_pids=$(pidof "${_ds_bin}" 2>/dev/null || true)
		if [ -n "${_ds_pids}" ]; then
			kill -KILL ${_ds_pids} >/dev/null 2>&1 || true
			_ds_i=0
			while pidof "${_ds_bin}" >/dev/null 2>&1 && [ "${_ds_i}" -lt 20 ]; do
				usleep 50000 2>/dev/null || sleep 1
				_ds_i=$((_ds_i + 1))
			done
		fi
	fi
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
	else
		env -i PATH=${PATH} chinadns-ng -C "${_dl_conf}" </dev/null >/dev/null 2>&1 &
	fi
}

dns_wait_daemon_ready() {
	local _dw_bin="$1" _dw_port="$2" _dw_i=0 _dw_seen=0 _dw_pids=""
	while [ "${_dw_i}" -lt 150 ]; do
		_dw_pids=$(pidof "${_dw_bin}" 2>/dev/null || true)
		if [ -n "${_dw_pids}" ]; then
			_dw_seen=1
			if type fss_named_listener >/dev/null 2>&1; then
				if fss_named_listener udp "${_dw_port}" "${_dw_bin}" >/dev/null 2>&1; then
					return 0
				fi
			elif [ "${_dw_i}" -ge 4 ]; then
				return 0
			fi
		elif [ "${_dw_seen}" = "1" ] && [ "${_dw_i}" -ge 6 ]; then
			# Process started and exited immediately (e.g. bad config)
			return 1
		fi
		usleep 50000 2>/dev/null || sleep 1
		_dw_i=$((_dw_i + 1))
	done
	return 1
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

	fss_wan_refresh
	fss_require_base_dns || return 1
	fss_airport_dns_override_load >/dev/null 2>&1 || true
	ensure_runtime_base_rules || return 1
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
		return 1
	fi

	# Stage new configuration while the existing resolver is still serving.
	if [ -r "${_rdns_conf}" ]; then
		cp -f "${_rdns_conf}" "${_rdns_bak}" 2>/dev/null || return 1
	fi
	if [ "${_rdns_plan}" = "2" ]; then
		if [ "${AIRPORT_DNS_ACTIVE}" = "1" ]; then
			_rdns_airport="$(smartdns_prepare_airport_servers)" || {
				rm -f "${_rdns_next}" "${_rdns_bak}"
				echo_date "⚠️ 专属 DNS 引导失败，已保留原 smartdns 运行。"
				return 1
			}
		fi
		smartdns_load_cache_cfg "${ss_basic_smrt}"
		if ! smartdns_generate_runtime_conf "${_rdns_next}" "${ss_basic_smrt}" "${_rdns_airport}" || [ ! -s "${_rdns_next}" ]; then
			rm -f "${_rdns_next}" "${_rdns_bak}"
			echo_date "⚠️ 生成 smartdns 配置失败，已保留原 smartdns 运行。"
			return 1
		fi
	else
		if ! chinadns_generate_runtime_conf "${_rdns_next}" || [ ! -s "${_rdns_next}" ]; then
			rm -f "${_rdns_next}" "${_rdns_bak}"
			echo_date "⚠️ 生成 chinadns-ng 配置失败，已保留原 chinadns-ng 运行。"
			return 1
		fi
	fi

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

detect_domain() {
	domain1=$(echo $1 | grep -E "^https://|^http://|/")
	domain2=$(echo $1 | grep -E "\.")
	if [ -n "${domain1}" -o -z "${domain2}" ]; then
		# url
		return 1
	else
		# domain
		return 0
	fi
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

get_dns_para(){
	local type=$1
	local numb=$2
	local para=$3
	local addr="8.8.8.8"
	local port="53"
	local explicit_port=""

	# udp, tcp, dot
	local net="$(get_dns_selected_net "${type}" "${numb}")"
	
	local dns_opt=$(eval echo \$ss_basic_chng_${type}_${net}_${numb}_opt)
	local dns_usr=$(eval echo \$ss_basic_chng_${type}_${net}_${numb}_usr)
	
	if [ "${dns_opt}" == "99" ];then
		{
			read -r addr
			read -r port
			read -r explicit_port
		} <<-EOF
		$(parse_dns_addr_port "${dns_usr}")
		EOF
		[ -n "${addr}" ] || addr="8.8.8.8"
	else
		local addr="${dns_opt}"
	fi

	if [ "${para}" == "addr" ];then
		echo ${addr}
	elif [ "${para}" == "port" ];then
		echo ${port}
	fi
	
}

append_xray_ipv6_tproxy_inbound() {
	local config_file="$1"
	local tmp_file="${config_file}.ipv6"
	ipv6_proxy_enabled || return 0
	[ -f "${config_file}" ] || return 1
	# Reuse the existing 3333 transparent proxy inbound for both IPv4 and IPv6.
	if cat "${config_file}" | run jq -e '.inbounds[]? | select(.protocol == "dokodemo-door" and .port == 3333)' >/dev/null 2>&1; then
		return 0
	fi
	if ! cat "${config_file}" | run jq '.inbounds += [{"listen":"0.0.0.0","port":3333,"protocol":"dokodemo-door","settings":{"network":"tcp,udp","followRedirect":true}}]' >"${tmp_file}"; then
		rm -rf "${tmp_file}" >/dev/null 2>&1
		return 1
	fi
	mv "${tmp_file}" "${config_file}"
}

get_dns(){
	local type=$1
	local numb=$2

	# udp, tcp, dot
	local net="$(get_dns_selected_net "${type}" "${numb}")"
	local eff_net="$(get_dns_effective_net "${type}" "${numb}")"
	
	local dns_opt=$(eval echo \$ss_basic_chng_${type}_${net}_${numb}_opt)
	local dns_usr=$(eval echo \$ss_basic_chng_${type}_${net}_${numb}_usr)
	if [ "$type:$net" = china:udp ]; then
		case "$dns_opt" in
		isp_udp_1|isp_udp_2|isp_udp_v6_1|isp_udp_v6_2) dns_opt=$(fss_wan_dns_upstream "${dns_opt#isp_udp_}") ;;
		esac
	fi


	if [ "${type}" = "trust" ] && ! proxy_core_supports_udp && [ "${net}" = "udp" ];then
		return 0
	fi

	if [ "${eff_net}" == "dot" ];then
		eff_net=tls
	fi

	if [ "${dns_opt}" == "99" ];then
		dns_usr=$(format_dns_endpoint "${dns_usr}")

		if [ "${eff_net}" == "udp" ];then
			echo "udp://${dns_usr}?count=0?life=0"
		else
			echo "${eff_net}://${dns_usr}"
		fi
	else
		if [ "${eff_net}" == "udp" ];then
			echo "udp://${dns_opt}?count=0?life=0"
		else
			echo "${eff_net}://${dns_opt}"
		fi
	fi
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
	echo_date "通过geotool批量导出基础规则：chnlist / gfwlist / rotlist / block_list / chnroute / chnroute6。"
	ensure_runtime_base_rules || { close_in_five flag; return 1; }
	
	# {router} foreign dns ip go proxy inside router
	ipset -! add router 8.8.8.8 >/dev/null 2>&1
	ipset -! add router 8.8.4.4 >/dev/null 2>&1
	ipset -! add router 1.1.1.1 >/dev/null 2>&1
	ipset -! add router 9.9.9.9 >/dev/null 2>&1
	ipset -! add router 9.9.9.10 >/dev/null 2>&1
	ipset -! add router 9.9.9.11 >/dev/null 2>&1
	ipset -! add router 149.112.112.112 >/dev/null 2>&1
	ipset -! add router 149.112.112.11 >/dev/null 2>&1
	ipset -! add router 149.112.112.10 >/dev/null 2>&1

	# {ignlist},ip: reserve ip
	local ip_lan="0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 192.18.0.0/15 224.0.0.0/4 240.0.0.0/4 223.5.5.5 223.6.6.6 114.114.114.114 114.114.115.115 1.2.4.8 210.2.4.8 117.50.11.11 117.50.22.22 180.76.76.76 119.29.29.29"
	echo_date "应用ignlist"
	for ip in ${ip_lan}
	do
		ipset -! add ignlist $ip >/dev/null 2>&1
	done

	ipset -! add ignlist6 ::1/128 >/dev/null 2>&1
	ipset -! add ignlist6 fe80::/10 >/dev/null 2>&1
	
	# Static blacklist IPs and resolver domain policy.
	local ip
	for ip in $(fss_blacklist_ipv4_entries); do
		ipset -! add black_list "$ip" >/dev/null 2>&1
	done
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

	# {white_list}, white ip
	local ALL_NODE_DOMAINS=$(dbus list ssconf|grep _server_|awk -F"=" '{print $NF}'|sort -u|grep -E "([0-9]{1,3}[\.]){3}[0-9]{1,3}")
	ss_wan_white_ip=$(echo ${ss_wan_white_ip} | base64_decode | sed '/\#/d')
	echo_date "应用IP/CIDR白名单"
	for ip in ${ss_wan_white_ip} ${ALL_NODE_DOMAINS}
	do
		ipset -! add white_list $ip >/dev/null 2>&1
	done

	# {white_list}, white domain
	true >/tmp/white_list.txt
	echo_date "生成域名白名单！"
	local ALL_NODE_DOMAINS=$(dbus list ssconf|grep _server_|awk -F"=" '{print $NF}'|sort -u|grep -Ev "([0-9]{1,3}[\.]){3}[0-9]{1,3}")
	local wanwhitedomains=$(echo ${ss_wan_white_domain} | base64_decode | sed '/^#/d' | grep "." | sort -u)
	local ALL_WHITE_DOMAINS=$(echo ${wanwhitedomains} ${ALL_NODE_DOMAINS})
	if [ -n "${ALL_WHITE_DOMAINS} " ]; then
		for wan_white_domain in ${ALL_WHITE_DOMAINS}; do
			if [ -n "$(is_domain ${wan_white_domain})" ]; then
				echo ${wan_white_domain} >>/tmp/white_list.txt
			fi
		done
	fi	

	for wan_white_domain2 in "apple.com" "microsoft.com" "dns.msftncsi.com" "worldtimeapi.org"; do
		echo "${wan_white_domain2}" >>/tmp/white_list.txt
	done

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

start_ssr_redir() {
	echo_date "开启ipt2socks进程..."
	run_bg ipt2socks -p 23456 -l 3333 -b 0.0.0.0 -B :: -n 10000 -R
	detect_running_status2 ipt2socks 23456

	# rss-local 提供 127.0.0.1:23456 的 TCP + UDP socks5，同时承接 ipt2socks 透明代理与本机探测
	start_ssr_local
}

get_path_empty() {
	if [ -n "$1" ]; then
		echo [\"$1\"]
	else
		echo [\"/\"]
	fi
}


get_host_empty() {
	if [ -n "$1" ]; then
		echo [\"$1\"]
	else
		echo [\"\"]
	fi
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

get_reverse_switch() {
	case "$1" in
	1)
		echo "false"
		;;
	0|*)
		echo "true"
		;;
	esac
}

get_grpc_multimode(){
	case "$1" in
	multi)
		echo true
		;;
	gun|*)
		echo false
		;;
	esac
}

get_ws_header() {
	if [ -n "$1" ]; then
		echo {\"Host\": \"$1\"}
	else
		echo null
	fi
}

get_xray_ws_settings() {
	local _path="$1"
	local _host="$2"
	if [ -z "${_path}" -a -z "${_host}" ]; then
		echo "{}"
	else
		cat <<-EOF
			{
				"path": $(get_value_null "${_path}"),
				"host": $(get_value_null "${_host}")
			}
		EOF
	fi
}

get_host() {
	if [ -n "$1" ]; then
		echo [\"$1\"]
	else
		echo null
	fi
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
		if fss_named_listener tcp "\${_local_port}" obfs-local >/dev/null && ps w | grep "obfs-local" | grep -w "\${_server}" | grep -w "\${_port}" | grep -w "\${_local_port}" | grep -v grep >/dev/null 2>&1; then
			exit 0
		fi
		if [ -n "\${_host}" ]; then
			obfs-local -s "\${_server}" -p "\${_port}" -l "\${_local_port}" --obfs "\${_obfs}" --obfs-host "\${_host}" \${_obfs_arg} -f /var/run/obfs_local.pid >/dev/null 2>&1 &
		else
			obfs-local -s "\${_server}" -p "\${_port}" -l "\${_local_port}" --obfs "\${_obfs}" \${_obfs_arg} -f /var/run/obfs_local.pid >/dev/null 2>&1 &
		fi
		_i=20
		while [ \${_i} -gt 0 ]; do
			fss_named_listener tcp "\${_local_port}" obfs-local >/dev/null && exit 0
			usleep 100000
			_i=\$((\${_i} - 1))
		done
		exit 1
	EOF
	chmod 755 "${_script}"
}

start_ss_obfs_helper() {
	local _script="/koolshare/ss/start-obfs.sh"

	[ -x "${_script}" ] || return 0
	echo_date "开启simple-obfs混淆辅助进程..."
	sh "${_script}"
	detect_running_status obfs-local /var/run/obfs_local.pid
}

get_value_null(){
	if [ -n "$1" ]; then
		echo \"$1\"
	else
		echo null
	fi
}

get_value_speed(){
	if [ -n "$1" ]; then
		echo \"${1}mbps\"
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

get_value_congestion(){
	if [ -n "${ss_basic_hy2_up}" -a -n "${ss_basic_hy2_dl}" ]; then
		if [ -z "${ss_basic_hy2_cg}" ];then
			# 之前的版本没有开放此选项，帮用户设置为brutal
			echo \"brutal\"
		else
			# 上下行都设置了且正确，此时可以使用用户选择的congestion
			echo \"$1\"
		fi
	elif [ -z "${ss_basic_hy2_up}" -a -z "${ss_basic_hy2_dl}" ]; then
		if [ "${ss_basic_hy2_cg}" = "reno" ]; then
			echo \"reno\"
		else
			echo \"bbr\"
		fi
	fi
}

normalize_hy2_port_spec(){
	printf '%s' "$1" | tr -d ' \t\r\n' | tr '/:' ',-'
}

get_hy2_port(){
	fss_hy2_first_port "$1"
}

get_hy2_udphop_port(){
	local _spec="$(normalize_hy2_port_spec "$1")"
	case "${_spec}" in
	*,*|*-*)
		# multi port or port range
		echo "\"${_spec}\""
		;;
	*)
		# single port
		echo \"\"
		;;
	esac
}

get_hy2_quic_params(){
	local _congestion="$(get_value_congestion ${ss_basic_hy2_cg})"
	local _brutal_up="$(get_value_speed ${ss_basic_hy2_up})"
	local _brutal_down="$(get_value_speed ${ss_basic_hy2_dl})"
	local _need_comma=""

	if [ "${_congestion}" = "null" -a "${_brutal_up}" = "null" -a "${_brutal_down}" = "null" ]; then
		echo "null"
		return 0
	fi

	echo "{"
	if [ "${_congestion}" != "null" ]; then
		echo "						\"congestion\": ${_congestion}"
		_need_comma=","
	fi
	if [ "${_brutal_up}" != "null" ]; then
		echo "						${_need_comma}\"brutalUp\": ${_brutal_up}"
		_need_comma=","
	fi
	if [ "${_brutal_down}" != "null" ]; then
		echo "						${_need_comma}\"brutalDown\": ${_brutal_down}"
	fi
	echo "					}"
}

append_hy2_finalmask(){
	local _target_file="$1"
	local _quic_params _hop_ports _has_hop=0 _has_obfs=0 _need_comma="" _interval=""
	_quic_params=$(get_hy2_quic_params) || return 1
	_hop_ports=$(get_hy2_udphop_port "${ss_basic_hy2_port}")
	if [ "${_hop_ports}" != "\"\"" ]; then
		_interval=$(fss_hy2_hop_seconds "${ss_basic_hy2_hop_interval:-30}") || return 1
		_has_hop=1
	fi
	if [ "${ss_basic_hy2_obfs}" = "1" -a -n "${ss_basic_hy2_obfs_pass}" ]; then
		_has_obfs=1
	fi

	if [ "${_quic_params}" = "null" -a "${_has_hop}" = "0" -a "${_has_obfs}" = "0" ]; then
		return 0
	fi

	cat >>"${_target_file}" <<-EOF
					,"finalmask": {
	EOF
	if [ "${_has_hop}" = "1" -o "${_has_obfs}" = "1" ]; then
		cat >>"${_target_file}" <<-EOF
						"udp": [
		EOF
		if [ "${_has_obfs}" = "1" ]; then
			cat >>"${_target_file}" <<-EOF
						{
							"type": "salamander",
							"settings": {
								"password": "${ss_basic_hy2_obfs_pass}"
							}
						}
			EOF
			_need_comma=","
		fi
		if [ "${_has_hop}" = "1" ]; then
			cat >>"${_target_file}" <<-EOF
						${_need_comma}{
							"type": "udphop",
							"settings": {
								"mode": "intervalLocal,intervalRemote",
								"remotePorts": ${_hop_ports},
								"interval": ${_interval}
							}
						}
			EOF
		fi
		cat >>"${_target_file}" <<-EOF
						]
		EOF
		if [ "${_quic_params}" != "null" ]; then
			cat >>"${_target_file}" <<-EOF
						,
			EOF
		fi
	fi
	if [ "${_quic_params}" != "null" ]; then
		cat >>"${_target_file}" <<-EOF
						"quicParams": ${_quic_params}
		EOF
	fi
	cat >>"${_target_file}" <<-EOF
					}
	EOF
}

creat_vmess_json() {
	local migration cur_id="" cur_name=""
	if [ "${ss_basic_v2ray_use_json}" != "1" ] && migration=$(fss_xray_form_transport_issue "${ss_basic_v2ray_network}" "${ss_basic_v2ray_headtype_kcp}" "${ss_basic_v2ray_kcp_seed}" "" "${ss_basic_v2ray_network_security}" "3" "${ss_basic_server}" "" "${ss_basic_v2ray_network_security_ai}"); then
		cur_id="$(fss_get_current_node_id 2>/dev/null || true)"
		[ -n "${cur_id}" ] && cur_name="$(fss_get_node_field_plain "${cur_id}" name 2>/dev/null || true)"
		echo_date "================================================================="
		echo_date "⚠️ 当前节点配置不被新版 Xray-core 支持（非 fancyss 插件故障）！"
		[ -n "${cur_name}" ] && echo_date "问题节点：【${cur_name}】（ID: ${cur_id}）"
		echo_date "${migration}"
		echo_date "================================================================="
		[ -n "${cur_id}" ] && fss_cfg_err_map_record_simple "${cur_id}" "${migration}"
		close_in_five flag
		return 1
	fi
	echo_date "创建vmess配置文件到${VMESS_CONFIG_FILE}"
	
	rm -rf "${VMESS_CONFIG_TEMP}"
	rm -rf "${VMESS_CONFIG_FILE}"
	if [ "${ss_basic_v2ray_use_json}" != "1" ]; then
		echo_date 生成vmess协议配置文件...
		local tcp="null"
		local kcp="null"
		local ws="null"
		local h2="null"
		local qc="null"
		local gr="null"
		local tls="null"

		if [ "$ss_basic_v2ray_mux_enable" == "1" -a -z "$ss_basic_v2ray_mux_concurrency" ];then
			local ss_basic_v2ray_mux_concurrency=8
		fi

		if [ "$ss_basic_v2ray_mux_enable" != "1" ];then
			local ss_basic_v2ray_mux_concurrency="-1"
		fi
		
		if [ -z "$ss_basic_v2ray_network_security" ];then
			local ss_basic_v2ray_network_security="none"
		fi

		if [ "$ss_basic_v2ray_network_security" == "none" ];then
			ss_basic_v2ray_network_security_ai=""
			ss_basic_v2ray_network_security_alpn_h3=""
			ss_basic_v2ray_network_security_alpn_h2=""
			ss_basic_v2ray_network_security_alpn_http=""
			ss_basic_v2ray_network_security_sni=""
		fi

		local apln
		apln=$(fss_build_alpn_json_array "${ss_basic_v2ray_network_security_alpn_h3}" "${ss_basic_v2ray_network_security_alpn_h2}" "${ss_basic_v2ray_network_security_alpn_http}")

		# 如果sni空，host不空，用host代替
		if [ -z "${ss_basic_v2ray_network_security_sni}" ];then
			if [ -n "${ss_basic_v2ray_network_host}" ];then
				local ss_basic_v2ray_network_security_sni="${ss_basic_v2ray_network_host}"
			else
				local ss_basic_v2ray_network_security_sni=""
			fi
		fi

		# 如果sni空，host空，用server domain代替
		if [ -z "${ss_basic_v2ray_network_security_sni}" -a -z "${ss_basic_v2ray_network_host}" ];then
			# 判断是否域名，是就填入
			tmp=$(__valid_ip "${ss_basic_server_orig}")
			if [ $? == 0 ]; then
				# server is ip address format
				local ss_basic_v2ray_network_security_sni=""
			else
				# likely to be domain
				local ss_basic_v2ray_network_security_sni="${ss_basic_server_orig}"
			fi
		fi

		if [ "${ss_basic_v2ray_network_security}" == "tls" ];then
			local tls="{
					\"alpn\": ${apln}
					,\"serverName\": $(get_value_null $ss_basic_v2ray_network_security_sni)
					}"
		else
			local tls="null"
		fi

		local ss_basic_v2ray_network_host_raw="${ss_basic_v2ray_network_host}"
		local ss_basic_v2ray_network_host_list="${ss_basic_v2ray_network_host_raw}"
		# incase multi-domain input
		if [ "$(echo $ss_basic_v2ray_network_host_list | grep ",")" ]; then
			ss_basic_v2ray_network_host_list=$(echo $ss_basic_v2ray_network_host_list | sed 's/,/", "/g')
		fi

		local _v2ray_out_network="$ss_basic_v2ray_network"
		case "$ss_basic_v2ray_network" in
		tcp|raw)
			_v2ray_out_network="raw"
			if [ "$ss_basic_v2ray_headtype_tcp" == "http" ]; then
				local tcp="{
					\"header\": {
					\"type\": \"http\"
					,\"request\": {
					\"version\": \"1.1\"
					,\"method\": \"GET\"
					,\"path\": $(get_path_empty $ss_basic_v2ray_network_path)
					,\"headers\": {
					\"Host\": $(get_host_empty $ss_basic_v2ray_network_host_list),
					\"User-Agent\": [
					\"Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/55.0.2883.75 Safari/537.36\"
					,\"Mozilla/5.0 (iPhone; CPU iPhone OS 10_0_2 like Mac OS X) AppleWebKit/601.1 (KHTML, like Gecko) CriOS/53.0.2785.109 Mobile/14A456 Safari/601.1.46\"
					]
					,\"Accept-Encoding\": [\"gzip, deflate\"]
					,\"Connection\": [\"keep-alive\"]
					,\"Pragma\": \"no-cache\"
					}
					}
					}
					}"
			else
				local tcp="null"
			fi
			;;
		kcp)
			local kcp="{
				\"mtu\": 1350
				,\"tti\": 50
				,\"uplinkCapacity\": 12
				,\"downlinkCapacity\": 100
				}"
			;;
		ws)
			local ws="$(get_xray_ws_settings "${ss_basic_v2ray_network_path}" "${ss_basic_v2ray_network_host_raw}")"
			;;
		h2)

			local h2="{
				\"path\": $(get_value_empty $ss_basic_v2ray_network_path)
				,\"host\": $(get_host $ss_basic_v2ray_network_host_list)
				}"
			;;
		quic)
			local qc="{
				\"security\": $(get_value_empty $ss_basic_v2ray_network_host_raw),
				\"key\": $(get_value_empty $ss_basic_v2ray_network_path),
				\"header\": {
				\"type\": \"${ss_basic_v2ray_headtype_quic}\"
				}
				}"
			;;
		grpc)
			local gr="{
				\"serviceName\": $(get_value_empty $ss_basic_v2ray_network_path),
				\"authority\": $(get_value_empty $ss_basic_v2ray_grpc_authority),
				\"multiMode\": $(get_grpc_multimode ${ss_basic_v2ray_grpc_mode})
				}"
			;;
		esac
		# log area
		cat >"${VMESS_CONFIG_TEMP}" <<-EOF
			{
			"log": {
				"access": "none",
				"error": "none",
				"loglevel": "none"
			},
		EOF
		
		# inbounds area (23456 for socks5)
		cat >>"$VMESS_CONFIG_TEMP" <<-EOF
			"inbounds": [
				{
					"port": 23456,
					"listen": "127.0.0.1",
					"protocol": "socks",
					"settings": {
						"auth": "noauth",
						"udp": true,
						"ip": "127.0.0.1"
					}
				},
				{
					"listen": "0.0.0.0",
					"port": 3333,
					"protocol": "dokodemo-door",
					"settings": {
						"network": "tcp,udp",
						"followRedirect": true
					}
				}
			],
		EOF
		# outbounds area
		cat >>"$VMESS_CONFIG_TEMP" <<-EOF
			"outbounds": [
				{
					"tag": "proxy",
					"protocol": "vmess",
					"settings": {
						"vnext": [
							{
								"address": "${ss_basic_server}",
								"port": $ss_basic_port,
								"users": [
									{
										"id": "$ss_basic_v2ray_uuid"
										,"alterId": $ss_basic_v2ray_alterid
										,"security": "$ss_basic_v2ray_security"
									}
								]
							}
						]
					},
					"streamSettings": {
						"network": "${_v2ray_out_network}"
						,"security": "$ss_basic_v2ray_network_security"
						,"tlsSettings": $tls
						,"rawSettings": $tcp
						,"kcpSettings": $kcp
						,"wsSettings": $ws
						,"httpSettings": $h2
						,"quicSettings": $qc
						,"grpcSettings": $gr
					},
					"mux": {
						"enabled": $(get_function_switch $ss_basic_v2ray_mux_enable),
						"concurrency": $ss_basic_v2ray_mux_concurrency
					}
				}
			]
			}
		EOF
		echo_date "解析vmess协议配置文件..."
		run jq 'del(.. | nulls)' ${VMESS_CONFIG_TEMP} > /tmp/jq_strip_tmp.txt 2>/dev/null && mv /tmp/jq_strip_tmp.txt ${VMESS_CONFIG_TEMP}
		run jq --tab . ${VMESS_CONFIG_TEMP} >/tmp/jq_para_tmp.txt 2>&1
		if [ "$?" != "0" ];then
			echo_date "json配置解析错误，错误信息如下："
			echo_date $(cat /tmp/jq_para_tmp.txt) 
			echo_date "请更正你的错误然后重试！！"
			rm -rf /tmp/jq_para_tmp.txt
			close_in_five flag
		fi
		run jq --tab . $VMESS_CONFIG_TEMP >"${VMESS_CONFIG_FILE}"
		echo_date "$vmess协议配置文件写入成功到${VMESS_CONFIG_FILE}"
		if ! append_xray_ipv6_tproxy_inbound "${VMESS_CONFIG_FILE}"; then
			echo_date "错误：追加IPv6透明代理入口到${VCORE_NAME}配置文件失败！"
			close_in_five flag
		fi
	else
		echo_date "使用自定义的${VCORE_NAME} json配置文件..."
		echo "$ss_basic_v2ray_json" | base64_decode >"$VMESS_CONFIG_TEMP"
		local OB=$(cat "$VMESS_CONFIG_TEMP" | run jq .outbound)
		local OBS=$(cat "$VMESS_CONFIG_TEMP" | run jq .outbounds)

		# 兼容旧格式：outbound
		if [ "$OB" != "null" ]; then
			OUTBOUNDS=$(cat "$VMESS_CONFIG_TEMP" | run jq .outbound)
		fi
		
		# 新格式：outbound[]
		if [ "$OBS" != "null" ]; then
			OUTBOUNDS=$(cat "$VMESS_CONFIG_TEMP" | run jq .outbounds[0])
		fi
		local TEMPLATE="{
							\"log\": {
								\"access\": \"none\",
								\"error\": \"none\",
								\"loglevel\": \"none\"
							},
							\"inbounds\": [
								{
									\"port\": 23456,
									\"listen\": \"127.0.0.1\",
									\"protocol\": \"socks\",
									\"settings\": {
										\"auth\": \"noauth\",
										\"udp\": true,
										\"ip\": \"127.0.0.1\",
										\"clients\": null
									},
									\"streamSettings\": null
								},
								{
									\"listen\": \"0.0.0.0\",
									\"port\": 3333,
									\"protocol\": \"dokodemo-door\",
									\"settings\": {
										\"network\": \"tcp,udp\",
										\"followRedirect\": true
									}
								}
							]
						}"
		echo_date "解析${VCORE_NAME}配置文件..."
		echo ${TEMPLATE} | run jq --argjson args "$OUTBOUNDS" '. + {outbounds: [$args]}' >"$VMESS_CONFIG_FILE"
		echo_date "${VCORE_NAME}配置文件写入成功到$VMESS_CONFIG_FILE"
		if ! append_xray_ipv6_tproxy_inbound "${VMESS_CONFIG_FILE}"; then
			echo_date "错误：追加IPv6透明代理入口到${VCORE_NAME}配置文件失败！"
			close_in_five flag
		fi

		if [ -n "${ss_basic_server_orig}" ]; then
			fss_set_current_node_field_plain server "${ss_basic_server_orig}"
		else
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			echo_date "+       没有检测到你的${VCORE_NAME}服务器地址，如果你确定你的配置是正确的        +"
			echo_date "+   请自行将${VCORE_NAME}服务器的ip地址填入【IP/CIDR】黑名单中，以确保正常使用   +"
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		fi
	fi

	# test v2ray Configuration generated from user json then run by xray
	echo_date "测试${VCORE_NAME}配置文件...."
	test_xray_conf $VMESS_CONFIG_FILE
	case $? in
	0)
		echo_date "测试结果：${_test_ret}"
		echo_date "${VCORE_NAME}配置文件通过测试!!!"
		;;
	2)
		echo_date "测试结果：${_test_ret}"
		echo_date "${VCORE_NAME}配置文件没有通过测试，尝试删除fingerprint配置后重试！"
		run jq 'del(.. | .fingerprint?)' $VMESS_CONFIG_FILE | run sponge $VMESS_CONFIG_FILE
		test_xray_conf $VMESS_CONFIG_FILE
		case $? in
		0)
			echo_date "测试结果：${_test_ret}"
			echo_date "${VCORE_NAME}配置文件通过测试!!!"
			;;
		*)
			echo_date "测试结果：${_test_ret}"
			log_xray_conf_test_failure "${_test_ret}"
			echo_date "${VCORE_NAME}配置文件没有通过测试，请检查设置!!!"
			rm -rf "$VMESS_CONFIG_TEMP"
			rm -rf "$VMESS_CONFIG_FILE"
			close_in_five flag
			;;
		esac
		;;
	*)
		echo_date "测试结果：${_test_ret}"
		log_xray_conf_test_failure "${_test_ret}"
		echo_date "${VCORE_NAME}配置文件没有通过测试，请检查设置!!!"
		rm -rf "$VMESS_CONFIG_TEMP"
		rm -rf "$VMESS_CONFIG_FILE"
		close_in_five flag
		;;
	esac
}

creat_xray_ss_json() {
	echo_date "创建$(__get_type_abbr_name)节点配置文件到${VLESS_CONFIG_FILE}"
	rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1

	# log area
	cat >"${SS_CONFIG_TEMP}" <<-EOF
		{
		"log": {
			"access": "none",
			"error": "none",
			"loglevel": "none"
		},
	EOF
	
	# inbounds area (23456 for socks5)
	cat >>"${SS_CONFIG_TEMP}" <<-EOF
		"inbounds": [
			{
				"port": 23456,
				"listen": "127.0.0.1",
				"protocol": "socks",
				"settings": {
					"auth": "noauth",
					"udp": true,
					"ip": "127.0.0.1"
				}
			},
			{
				"listen": "0.0.0.0",
				"port": 3333,
				"protocol": "dokodemo-door",
				"settings": {
					"network": "tcp,udp",
					"followRedirect": true
				}
			}
		],
	EOF
	# outbounds area
	local _xray_ss_server="${ss_basic_server}"
	local _xray_ss_port="${ss_basic_port}"
	local _xray_ss_uot="false"
	local _xray_ss_network="raw"
	local _xray_ss_tcp_settings=""
	local _xray_ss_tcp_settings_line=""

	if [ "${ss_basic_ss_obfs}" = "http" ]; then
		echo_date "检测到SS http obfs，使用Xray原生HTTP伪装运行。"
		_xray_ss_network="raw"
		_xray_ss_uot="true"
		_xray_ss_tcp_settings="$(fss_ss_http_obfs_tcp_settings "${ss_basic_ss_obfs_host}")"
		_xray_ss_tcp_settings_line=',"rawSettings": '"${_xray_ss_tcp_settings}"
	elif [ "${ss_basic_ss_obfs}" = "tls" ]; then
		echo_date "检测到SS tls obfs，生成/koolshare/ss/start-obfs.sh辅助启动脚本。"
		if [ "${ss_basic_tfo}" == "1" -a "${LINUX_VER}" != "26" ]; then
			local OBFS_ARG="--fast-open"
			echo 3 >/proc/sys/net/ipv4/tcp_fastopen
		else
			local OBFS_ARG=""
		fi
		local obfs_port=$(get_rand_port)
		write_ss_obfs_start_script "/koolshare/ss/start-obfs.sh" "${ss_basic_server}" "${ss_basic_port}" "${obfs_port}" "${ss_basic_ss_obfs}" "${ss_basic_ss_obfs_host}" "${OBFS_ARG}"
		start_ss_obfs_helper
		_xray_ss_server="127.0.0.1"
		_xray_ss_port="${obfs_port}"
		_xray_ss_uot="true"
	fi

	if [ "${ss_basic_ss_obfs}" = "http" -o "${ss_basic_ss_obfs}" = "tls" ]; then
		# gen xray outbound
		cat >>"${SS_CONFIG_TEMP}" <<-EOF
			"outbounds": [
				{
					"tag": "proxy",
					"protocol": "shadowsocks",
					"settings": {
						"servers": [
							{
								"address": "${_xray_ss_server}"
								,"port": ${_xray_ss_port}
								,"password": "${ss_basic_password}"
								,"method": "${ss_basic_method}"
								,"uot": ${_xray_ss_uot}
							}
						]
					},
					"streamSettings": {
						"network": "${_xray_ss_network}"
						${_xray_ss_tcp_settings_line}
					},
					"sockopt": {
						"tcpFastOpen": $(get_function_switch ${ss_basic_tfo}),
						"tcpMptcp": false,
						"tcpcongestion": "bbr"
					}
				}
			]
			}
		EOF
	else
		# gen xray outbound
		cat >>"${SS_CONFIG_TEMP}" <<-EOF
			"outbounds": [
				{
					"tag": "proxy",
					"protocol": "shadowsocks",
					"settings": {
						"servers": [
							{
								"address": "${ss_basic_server}"
								,"port": ${ss_basic_port}
								,"password": "${ss_basic_password}"
								,"method": "${ss_basic_method}"
								,"uot": false
							}
						]
					},
					"streamSettings": {
						"network": "raw"
					},
					"sockopt": {
						"tcpFastOpen": $(get_function_switch ${ss_basic_tfo}),
						"tcpMptcp": false,
						"tcpcongestion": "bbr"
					}			
				}
			]
			}
		EOF
	fi
	
	echo_date "解析Xray配置文件..."
	run jq 'del(.. | nulls)' ${SS_CONFIG_TEMP} > /tmp/jq_strip_tmp.txt 2>/dev/null && mv /tmp/jq_strip_tmp.txt ${SS_CONFIG_TEMP}
	if [ "${LINUX_VER}" == "26" ]; then
		sed -i '/tcpFastOpen/d' ${SS_CONFIG_TEMP} 2>/dev/null
	fi
	run jq --tab . $SS_CONFIG_TEMP >/tmp/jq_para_tmp.txt 2>&1
	if [ "$?" != "0" ];then
		echo_date "json配置解析错误，错误信息如下："
		echo_date $(cat /tmp/jq_para_tmp.txt) 
		echo_date "请更正你的错误然后重试！！"
		rm -rf /tmp/jq_para_tmp.txt
		close_in_five flag
	fi
	run jq --tab . ${SS_CONFIG_TEMP} >${SS_CONFIG_FILE}
	if ! fss_xray_update_runtime_config "${SS_CONFIG_FILE}"; then
		echo_date "错误：无法生成新版Xray的Shadowsocks运行配置。"
		close_in_five flag
	fi
	echo_date "Xray配置文件写入成功到${SS_CONFIG_FILE}"
	if ! append_xray_ipv6_tproxy_inbound "${SS_CONFIG_FILE}"; then
		echo_date "错误：追加IPv6透明代理入口到Xray配置文件失败！"
		close_in_five flag
	fi
}

creat_vless_json() {
	local migration cur_id="" cur_name=""
	if [ "${ss_basic_xray_use_json}" != "1" ] && migration=$(fss_xray_form_transport_issue "${ss_basic_xray_network}" "${ss_basic_xray_headtype_kcp}" "${ss_basic_xray_kcp_seed}" "${ss_basic_xray_flow}" "${ss_basic_xray_network_security}" "4" "${ss_basic_server}" "${ss_basic_xray_encryption}" "${ss_basic_xray_network_security_ai}"); then
		cur_id="$(fss_get_current_node_id 2>/dev/null || true)"
		[ -n "${cur_id}" ] && cur_name="$(fss_get_node_field_plain "${cur_id}" name 2>/dev/null || true)"
		echo_date "================================================================="
		echo_date "⚠️ 当前节点配置不被新版 Xray-core 支持（非 fancyss 插件故障）！"
		[ -n "${cur_name}" ] && echo_date "问题节点：【${cur_name}】（ID: ${cur_id}）"
		echo_date "${migration}"
		echo_date "================================================================="
		[ -n "${cur_id}" ] && fss_cfg_err_map_record_simple "${cur_id}" "${migration}"
		close_in_five flag
		return 1
	fi
	echo_date "创建$(__get_type_abbr_name)节点配置文件到${VLESS_CONFIG_FILE}"

	local tmp xray_server_ip
	rm -rf "${VLESS_CONFIG_TEMP}"
	rm -rf "${VLESS_CONFIG_FILE}"
	if [ "${ss_basic_xray_use_json}" != "1" ]; then
		echo_date "生成Xray配置文件..."
		local tcp="null"
		local kcp="null"
		local ws="null"
		local h2="null"
		local qc="null"
		local gr="null"
		local tls="null"
		local reali="null"
		local xht="null"
		local htup="null"

		if [ -z "$ss_basic_xray_network_security" ];then
			local ss_basic_xray_network_security="none"
		fi
		[ -z "${ss_basic_xray_prot}" ] && ss_basic_xray_prot="vless"
		[ -z "${ss_basic_xray_encryption}" ] && ss_basic_xray_encryption="none"

		if [ "${ss_basic_xray_network_security}" == "none" ];then
			if [ "${ss_basic_xray_prot}" != "vless" ] || [ "${ss_basic_xray_encryption}" = "none" ];then
				ss_basic_xray_flow=""
			fi
			ss_basic_xray_network_security_ai=""
			ss_basic_xray_network_security_alpn_h3=""
			ss_basic_xray_network_security_alpn_h2=""
			ss_basic_xray_network_security_alpn_http=""
			ss_basic_xray_network_security_sni=""
		fi

		#if [ "${ss_basic_xray_network_security}" == "tls" ];then
		#	ss_basic_xray_flow=""
		#fi

		local apln
		apln=$(fss_build_alpn_json_array "${ss_basic_xray_network_security_alpn_h3}" "${ss_basic_xray_network_security_alpn_h2}" "${ss_basic_xray_network_security_alpn_http}")

		# 如果sni空，host不空，用host代替
		if [ -z "${ss_basic_xray_network_security_sni}" ];then
			if [ -n "${ss_basic_xray_network_host}" ];then
				local ss_basic_xray_network_security_sni="${ss_basic_xray_network_host}"
			else
				local ss_basic_xray_network_security_sni=""
			fi
		fi

		# 如果sni空，host空，用server domain代替
		if [ -z "${ss_basic_xray_network_security_sni}" -a -z "${ss_basic_xray_network_host}" ];then
			# 判断是否域名，是就填入
			tmp=$(__valid_ip "${ss_basic_server_orig}")
			if [ $? == 0 ]; then
				# server is ip address format
				local ss_basic_xray_network_security_sni=""
			else
				# likely to be domain
				local ss_basic_xray_network_security_sni="${ss_basic_server_orig}"
			fi
		fi

		if [ "${ss_basic_xray_network_security}" == "tls" ];then
			if [ -z "${ss_basic_xray_fingerprint}" ];then
				echo_date "fingerprint为空，默认使用chrome作为指纹"
				ss_basic_xray_fingerprint="chrome"
				fss_set_current_node_field_plain xray_fingerprint "chrome"
			fi
			local tls="{
					\"alpn\": ${apln}
					,\"serverName\": $(get_value_null ${ss_basic_xray_network_security_sni})
					,\"fingerprint\": $(get_value_empty ${ss_basic_xray_fingerprint})
					,\"pinnedPeerCertSha256\": $(get_value_empty ${ss_basic_xray_pcs})
					,\"verifyPeerCertByName\": $(get_value_empty ${ss_basic_xray_vcn})
					}"
		else
			local tls="null"
		fi

		if [ "${ss_basic_xray_network_security}" == "reality" ];then
			local reali="{
					\"show\": $(get_function_switch $ss_basic_xray_show)
					,\"fingerprint\": $(get_value_empty $ss_basic_xray_fingerprint)
					,\"serverName\": $(get_value_null $ss_basic_xray_network_security_sni)
					,\"publicKey\": $(get_value_null $ss_basic_xray_publickey)
					,\"shortId\": $(get_value_empty $ss_basic_xray_shortid)
					,\"spiderX\": $(get_value_empty $ss_basic_xray_spiderx)
					}"
		else
			local reali="null"		
		fi
		local ss_basic_xray_network_host_raw="${ss_basic_xray_network_host}"
		local ss_basic_xray_network_host_list="${ss_basic_xray_network_host_raw}"
		# incase multi-domain input
		if [ "$(echo $ss_basic_xray_network_host_list | grep ",")" ]; then
			ss_basic_xray_network_host_list=$(echo ${ss_basic_xray_network_host_list} | sed 's/,/", "/g')
		fi

		local _xray_out_network="${ss_basic_xray_network}"
		case "${ss_basic_xray_network}" in
		tcp|raw)
			_xray_out_network="raw"
			if [ "${ss_basic_xray_headtype_tcp}" == "http" ]; then
				local tcp="{
					\"header\": {
					\"type\": \"http\"
					,\"request\": {
					\"version\": \"1.1\"
					,\"method\": \"GET\"
					,\"path\": $(get_path_empty $ss_basic_xray_network_path)
					,\"headers\": {
					\"Host\": $(get_host_empty $ss_basic_xray_network_host_list),
					\"User-Agent\": [
					\"Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/55.0.2883.75 Safari/537.36\"
					,\"Mozilla/5.0 (iPhone; CPU iPhone OS 10_0_2 like Mac OS X) AppleWebKit/601.1 (KHTML, like Gecko) CriOS/53.0.2785.109 Mobile/14A456 Safari/601.1.46\"
					]
					,\"Accept-Encoding\": [\"gzip, deflate\"]
					,\"Connection\": [\"keep-alive\"]
					,\"Pragma\": \"no-cache\"
					}
					}
					}
					}"
			else
				local tcp="null"
			fi
			;;
		kcp)
			local kcp="{
				\"mtu\": 1350
				,\"tti\": 50
				,\"uplinkCapacity\": 12
				,\"downlinkCapacity\": 100
				}"
			;;
		ws)
			local ws="$(get_xray_ws_settings "${ss_basic_xray_network_path}" "${ss_basic_xray_network_host_raw}")"
			;;
		h2)
			local h2="{
				\"path\": $(get_value_empty $ss_basic_xray_network_path)
				,\"host\": $(get_host $ss_basic_xray_network_host_list)
				}"
			;;
		quic)
			local qc="{
				\"security\": $(get_value_empty $ss_basic_xray_network_host_raw),
				\"key\": $(get_value_empty $ss_basic_xray_network_path),
				\"header\": {
				\"type\": \"${ss_basic_xray_headtype_quic}\"
				}
				}"
			;;
		grpc)
			local gr="{
				\"serviceName\": $(get_value_empty $ss_basic_xray_network_path),
				\"authority\": $(get_value_empty $ss_basic_xray_grpc_authority),
				\"multiMode\": $(get_grpc_multimode ${ss_basic_xray_grpc_mode})
				}"
			;;
		xhttp)
			local xht="{
				\"path\": $(get_value_empty $ss_basic_xray_network_path)
				,\"host\": $(get_value_empty $ss_basic_xray_network_host_raw)
				,\"mode\": \"${ss_basic_xray_xhttp_mode}\"
				}"
			;;
		httpupgrade)
			local htup="{
				\"path\": $(get_value_empty $ss_basic_xray_network_path)
				,\"host\": $(get_value_empty $ss_basic_xray_network_host_raw)
				}"
			;;
		esac
		# log area
		cat >"${VLESS_CONFIG_TEMP}" <<-EOF
			{
			"log": {
				"access": "none",
				"error": "none",
				"loglevel": "none"
			},
		EOF
		
		# inbounds area (23456 for socks5)
		cat >>"${VLESS_CONFIG_TEMP}" <<-EOF
			"inbounds": [
				{
					"port": 23456,
					"listen": "127.0.0.1",
					"protocol": "socks",
					"settings": {
						"auth": "noauth",
						"udp": true,
						"ip": "127.0.0.1"
					}
				},
				{
					"listen": "0.0.0.0",
					"port": 3333,
					"protocol": "dokodemo-door",
					"settings": {
						"network": "tcp,udp",
						"followRedirect": true
					}
				}
			],
		EOF
		
		# outbounds area
		local xray_user_json
		if [ "${ss_basic_xray_prot}" = "vless" ];then
			xray_user_json=$(cat <<-EOF
									"id": "$ss_basic_xray_uuid"
									,"encryption": "$ss_basic_xray_encryption"
									,"flow": $(get_value_null $ss_basic_xray_flow)
			EOF
			)
		else
			[ -z "${ss_basic_xray_encryption}" -o "${ss_basic_xray_encryption}" = "none" ] && ss_basic_xray_encryption="auto"
			xray_user_json=$(cat <<-EOF
									"id": "$ss_basic_xray_uuid"
									,"security": "$ss_basic_xray_encryption"
			EOF
			)
		fi
		cat >>"${VLESS_CONFIG_TEMP}" <<-EOF
			"outbounds": [
				{
					"tag": "proxy",
					"protocol": "${ss_basic_xray_prot}",
					"settings": {
						"vnext": [
							{
								"address": "${ss_basic_server}",
								"port": ${ss_basic_port},
								"users": [
									{
${xray_user_json}
									}
								]
							}
						]
					},
					"streamSettings": {
						"network": "${_xray_out_network}"
						,"security": "$ss_basic_xray_network_security"
						,"tlsSettings": $tls
						,"realitySettings": $reali
						,"rawSettings": $tcp
						,"kcpSettings": $kcp
						,"wsSettings": $ws
						,"httpSettings": $h2
						,"quicSettings": $qc
						,"grpcSettings": $gr
						,"httpupgradeSettings": $htup
						,"xhttpSettings": $xht
						,"sockopt": {"tcpFastOpen": $(get_function_switch ${ss_basic_tfo})}
					},
					"mux": {
						"enabled": false,
						"concurrency": -1
					}
				}
			]
			}
		EOF
		echo_date "解析Xray配置文件..."
		run jq 'del(.. | nulls)' ${VLESS_CONFIG_TEMP} > /tmp/jq_strip_tmp.txt 2>/dev/null && mv /tmp/jq_strip_tmp.txt ${VLESS_CONFIG_TEMP}
		if [ "${LINUX_VER}" == "26" ]; then
			sed -i '/tcpFastOpen/d' ${VLESS_CONFIG_TEMP} 2>/dev/null
		fi
		if ! fss_xray_apply_form_objects "${VLESS_CONFIG_TEMP}" "${ss_basic_xray_xhttp_extra}" "${ss_basic_xray_fm}"; then
			echo_date "Xray 节点的 extra 或 fm 不是有效的 JSON 对象。"
			close_in_five flag
			return 1
		fi
		run jq --tab . $VLESS_CONFIG_TEMP >/tmp/jq_para_tmp.txt 2>&1
		if [ "$?" != "0" ];then
			echo_date "json配置解析错误，错误信息如下："
			echo_date $(cat /tmp/jq_para_tmp.txt) 
			echo_date "请更正你的错误然后重试！！"
			rm -rf /tmp/jq_para_tmp.txt
			close_in_five flag
		fi
		run jq --tab . ${VLESS_CONFIG_TEMP} >${VLESS_CONFIG_FILE}
		echo_date "Xray配置文件写入成功到${VLESS_CONFIG_FILE}"
		if ! append_xray_ipv6_tproxy_inbound "${VLESS_CONFIG_FILE}"; then
			echo_date "错误：追加IPv6透明代理入口到Xray配置文件失败！"
			close_in_five flag
		fi
	else
		echo_date "使用自定义的Xray json配置文件..."
		echo "$ss_basic_xray_json" | base64_decode >"$VLESS_CONFIG_TEMP"
		local OB=$(cat "$VLESS_CONFIG_TEMP" | run jq .outbound)
		local OBS=$(cat "$VLESS_CONFIG_TEMP" | run jq .outbounds)

		# 兼容旧格式：outbound
		if [ "$OB" != "null" ]; then
			OUTBOUNDS=$(cat "$VLESS_CONFIG_TEMP" | run jq .outbound)
		fi
		
		# 新格式：outbound[]
		if [ "$OBS" != "null" ]; then
			OUTBOUNDS=$(cat "$VLESS_CONFIG_TEMP" | run jq .outbounds[0])
		fi
		local TEMPLATE="{
							\"log\": {
								\"access\": \"none\",
								\"error\": \"none\",
								\"loglevel\": \"none\"
							},
							\"inbounds\": [
								{
									\"port\": 23456,
									\"listen\": \"127.0.0.1\",
									\"protocol\": \"socks\",
									\"settings\": {
										\"auth\": \"noauth\",
										\"udp\": true,
										\"ip\": \"127.0.0.1\",
										\"clients\": null
									},
									\"streamSettings\": null
								},
								{
									\"listen\": \"0.0.0.0\",
									\"port\": 3333,
									\"protocol\": \"dokodemo-door\",
									\"settings\": {
										\"network\": \"tcp,udp\",
										\"followRedirect\": true
									}
								}
							]
						}"
		
		echo_date "解析Xray配置文件..."
		echo ${TEMPLATE} | run jq --argjson args "$OUTBOUNDS" '. + {outbounds: [$args]}' >"${VLESS_CONFIG_FILE}"
		echo_date "Xray配置文件写入成功到${VLESS_CONFIG_FILE}"
		if ! append_xray_ipv6_tproxy_inbound "${VLESS_CONFIG_FILE}"; then
			echo_date "错误：追加IPv6透明代理入口到Xray配置文件失败！"
			close_in_five flag
		fi

		if [ -n "${ss_basic_server_orig}" ]; then
			fss_set_current_node_field_plain server "${ss_basic_server_orig}"
		else
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			echo_date "+       没有检测到你的Xray服务器地址，如果你确定你的配置是正确的        +"
			echo_date "+   请自行将Xray服务器的ip地址填入【IP/CIDR】黑名单中，以确保正常使用   +"
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		fi
	fi
	
	if ! fss_xray_update_runtime_config "${VLESS_CONFIG_FILE}"; then
		echo_date "错误：无法转换Xray节点配置。"
		close_in_five flag
	fi
	# test xray Configuration run by xray
	test_xray_conf $VLESS_CONFIG_FILE
	case $? in
	0)
		echo_date "测试结果：${_test_ret}"
		echo_date "Xray配置文件通过测试!!!"
		;;
	2)
		#echo_date "测试结果：${_test_ret}"
		echo_date "Xray配置文件没有通过测试，尝试删除fingerprint配置后重试！"
		run jq 'del(.. | .fingerprint?)' $VLESS_CONFIG_FILE | run sponge $VLESS_CONFIG_FILE
		test_xray_conf $VLESS_CONFIG_FILE
		case $? in
		0)
			echo_date "测试结果：${_test_ret}"
			echo_date "Xray配置文件通过测试!!!"
			;;
		*)
			echo_date "测试结果：${_test_ret}"
			log_xray_conf_test_failure "${_test_ret}"
			echo_date "Xray配置文件没有通过测试，请检查设置!!!"
			rm -rf "$VLESS_CONFIG_TEMP"
			rm -rf "$VLESS_CONFIG_FILE"
			close_in_five flag
			;;
		esac
		;;
	*)
		echo_date "测试结果：${_test_ret}"
		log_xray_conf_test_failure "${_test_ret}"
		echo_date "Xray配置文件没有通过测试，请检查设置!!!"
		rm -rf "$VLESS_CONFIG_TEMP"
		rm -rf "$VLESS_CONFIG_FILE"
		close_in_five flag
		;;
	esac
}

FSS_ASYNC_XRAY_TEST_PID=""
FSS_ASYNC_XRAY_TEST_CONF=""
FSS_ASYNC_XRAY_TEST_OUT=""

start_async_xray_test() {
	local conf="$1"
	FSS_ASYNC_XRAY_TEST_CONF="${conf}"
	FSS_ASYNC_XRAY_TEST_OUT="/tmp/fss_xray_test.$$"
	rm -f "${FSS_ASYNC_XRAY_TEST_OUT}.rc" "${FSS_ASYNC_XRAY_TEST_OUT}.out" >/dev/null 2>&1
	(
		test_xray_conf "${conf}" >/dev/null 2>&1
		rc=$?
		printf '%s\n' "${rc}" > "${FSS_ASYNC_XRAY_TEST_OUT}.rc"
		printf '%s\n' "${_test_ret}" > "${FSS_ASYNC_XRAY_TEST_OUT}.out"
	) 8>&- 9>&- &
	FSS_ASYNC_XRAY_TEST_PID=$!
}

wait_async_xray_test() {
	[ -n "${FSS_ASYNC_XRAY_TEST_PID}" ] || return 0
	local conf="${FSS_ASYNC_XRAY_TEST_CONF}"
	local out_base="${FSS_ASYNC_XRAY_TEST_OUT}"
	local rc=1
	wait "${FSS_ASYNC_XRAY_TEST_PID}" >/dev/null 2>&1 || true
	FSS_ASYNC_XRAY_TEST_PID=""
	FSS_ASYNC_XRAY_TEST_CONF=""
	FSS_ASYNC_XRAY_TEST_OUT=""
	[ -f "${out_base}.rc" ] && read -r rc < "${out_base}.rc"
	_test_ret="$(cat "${out_base}.out" 2>/dev/null || true)"
	rm -f "${out_base}.rc" "${out_base}.out" >/dev/null 2>&1
	case "${rc}" in
	0)
		echo_date "测试结果：${_test_ret}"
		echo_date "xray分流配置文件通过测试。"
		;;
	2)
		echo_date "测试结果：${_test_ret}"
		echo_date "检测到当前Xray-core版本不支持fingerprint，自动移除后重试。"
		run jq 'del(.. | .fingerprint?)' "${conf}" | run sponge "${conf}"
		test_xray_conf "${conf}"
		case "$?" in
		0)
			echo_date "测试结果：${_test_ret}"
			echo_date "xray分流配置文件通过测试。"
			;;
		*)
			echo_date "测试结果：${_test_ret}"
			log_xray_conf_test_failure "${_test_ret}"
			echo_date "xray分流配置文件没有通过测试，请检查当前节点和分流规则。"
			rm -f "${conf}"
			close_in_five flag
			;;
		esac
		;;
	*)
		echo_date "测试结果：${_test_ret}"
		log_xray_conf_test_failure "${_test_ret}"
		echo_date "xray分流配置文件没有通过测试，请检查当前节点和分流规则。"
		rm -f "${conf}"
		close_in_five flag
		;;
	esac
}

creat_shunt_json() {
	local current_id=""
	local shunt_config="/koolshare/ss/xray.json"

	current_id="$(fss_shunt_get_default_node_id)"
	[ -n "${current_id}" ] || current_id="${ssconf_basic_node}"
	echo_date "创建xray分流配置文件到${shunt_config}"
	rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1
	rm -f "${shunt_config}"
	fss_shunt_build_xray_config "${shunt_config}" "${current_id}" || {
		echo_date "错误：xray分流配置生成失败，请检查兜底节点和分流规则设置。"
		close_in_five flag
	}
	if [ "${FSS_ASYNC_XRAY_TEST:-0}" = "1" ]; then
		echo_date "测试xray配置文件..."
		start_async_xray_test "${shunt_config}"
		return 0
	fi
	test_xray_conf "${shunt_config}"
	case "$?" in
	0)
		echo_date "测试结果：${_test_ret}"
		echo_date "xray分流配置文件通过测试。"
		;;
	2)
		echo_date "测试结果：${_test_ret}"
		echo_date "检测到当前Xray-core版本不支持fingerprint，自动移除后重试。"
		run jq 'del(.. | .fingerprint?)' "${shunt_config}" | run sponge "${shunt_config}"
		test_xray_conf "${shunt_config}"
		case "$?" in
		0)
			echo_date "测试结果：${_test_ret}"
			echo_date "xray分流配置文件通过测试。"
			;;
		*)
			echo_date "测试结果：${_test_ret}"
			log_xray_conf_test_failure "${_test_ret}"
			echo_date "xray分流配置文件没有通过测试，请检查当前节点和分流规则。"
			rm -f "${shunt_config}"
			close_in_five flag
			;;
		esac
		;;
	*)
		echo_date "测试结果：${_test_ret}"
		log_xray_conf_test_failure "${_test_ret}"
		echo_date "xray分流配置文件没有通过测试，请检查当前节点和分流规则。"
		rm -f "${shunt_config}"
		close_in_five flag
		;;
	esac
}

start_xray_launch() {
	# tfo start
	if [ "${LINUX_VER}" != "26" ]; then
		if [ "$ss_basic_tfo" == "1" ]; then
			echo_date "开启tcp fast open支持."
			echo 3 >/proc/sys/net/ipv4/tcp_fastopen
		else
			echo 1 >/proc/sys/net/ipv4/tcp_fastopen
		fi
	fi
	# xray start
	if [ "$(get_runtime_proxy_mode)" = "7" ] && type fss_shunt_start_anytls_sidecar >/dev/null 2>&1; then
		fss_shunt_start_anytls_sidecar || echo_date "⚠️anytls-zig 分流旁路启动失败，AnyTLS 分流节点可能不可用。"
	fi
	if [ "$(get_runtime_proxy_mode)" = "7" ] && type fss_shunt_start_protocol_sidecars >/dev/null 2>&1; then
		fss_shunt_start_protocol_sidecars || echo_date "⚠️部分 TUIC/SSR 分流旁路启动失败，对应分流节点可能不可用。"
	fi
	echo_date "开启Xray主进程..."
	cd /koolshare/bin
	local xray_asset_dir=""
	if [ "$(get_runtime_proxy_mode)" = "7" ] && type fss_shunt_xray_asset_dir >/dev/null 2>&1; then
		xray_asset_dir="$(fss_shunt_xray_asset_dir 2>/dev/null || true)"
	fi
	if [ -n "${xray_asset_dir}" ]; then
		run_bg env "xray.location.asset=${xray_asset_dir}" /koolshare/bin/xray run -c /koolshare/ss/xray.json
	else
		run_bg /koolshare/bin/xray run -c /koolshare/ss/xray.json
	fi
}

start_xray() {
	start_xray_launch
	detect_running_status3 xray 23456 0 force tcp
}

creat_chain_json() {
	local chain_id="${ssconf_basic_node}"
	local chain_dir="/tmp/fss_chain_single"
	local chain_config="/koolshare/ss/xray.json"
	local chain_temp="/tmp/xray_chain.tmp.$$"
	local node_tool="" relay_id="" landing_id="" relay_type="" relay_port=""
	local chain_out="" relay_out=""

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
	node_tool="$(fss_pick_node_tool 2>/dev/null)" || {
		echo_date "❌错误：未找到 node-tool，无法生成链式代理配置！"
		close_in_five flag
	}
	rm -rf "${chain_dir}" "${chain_temp}" "${chain_config}"
	mkdir -p "${chain_dir}"
	if ! "${node_tool}" runtime-artifact --profile shunt --ids "${chain_id}" --output-dir "${chain_dir}" >/dev/null 2>&1; then
		echo_date "❌错误：node-tool 生成链式节点(${chain_id})出站失败！"
		close_in_five flag
	fi
	chain_out="${chain_dir}/nodes/${chain_id}_outbounds.json"
	relay_out="${chain_dir}/nodes/${relay_id}_outbounds.json"
	if [ ! -s "${chain_out}" ] || [ ! -s "${relay_out}" ]; then
		echo_date "❌错误：链式代理出站文件缺失！"
		close_in_five flag
	fi

	cat > "${chain_temp}" <<-EOF
	{
	  "log": {
	    "access": "none",
	    "error": "none",
	    "loglevel": "none"
	  },
	  "inbounds": [
	    {
	      "port": 23456,
	      "listen": "127.0.0.1",
	      "protocol": "socks",
	      "settings": {
	        "auth": "noauth",
	        "udp": true,
	        "ip": "127.0.0.1"
	      }
	    },
	    {
	      "listen": "0.0.0.0",
	      "port": 3333,
	      "protocol": "dokodemo-door",
	      "settings": {
	        "network": "tcp,udp",
	        "followRedirect": true
	      }
	    }
	  ],
	  "outbounds": [
EOF
	cat "${chain_out}" >> "${chain_temp}"
	printf ',\n' >> "${chain_temp}"
	cat "${relay_out}" >> "${chain_temp}"
	cat >> "${chain_temp}" <<-EOF
	  ]
	}
EOF
	run jq '.' "${chain_temp}" > "${chain_config}" || {
		rm -f "${chain_temp}" "${chain_config}"
		echo_date "❌错误：格式化链式代理配置失败！"
		close_in_five flag
	}
	rm -f "${chain_temp}"
	test_xray_conf "${chain_config}"

	# Start relay sidecar if the relay node uses AnyTLS / TUIC / SSR / SS-TLS-obfs
	if [ -f "${chain_dir}/meta/${relay_id}.meta" ] && grep -qx 'has_start=1' "${chain_dir}/meta/${relay_id}.meta"; then
		relay_type="$(sed -n 's/^node_type=//p' "${chain_dir}/meta/${relay_id}.meta" | sed -n '1p')"
		relay_port="$(sed -n 's/^start_port=//p' "${chain_dir}/meta/${relay_id}.meta" | sed -n '1p')"
		if [ "${relay_type}" = "9" ] && [ -s "${chain_dir}/nodes/${relay_id}_anytls_endpoint.json" ]; then
			run jq -s '{endpoints: .}' "${chain_dir}/nodes/${relay_id}_anytls_endpoint.json" > /tmp/anytls_shunt.json
			echo_date "开启链式前置 anytls-zig 进程（端口 ${relay_port}）..."
			start-stop-daemon -S -q -b -m -p /var/run/anytls_shunt.pid -x /koolshare/bin/anytls-zig -- --config /tmp/anytls_shunt.json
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
	fi
}

creat_trojan_json(){
	local migration cur_id="" cur_name=""
	if migration=$(fss_xray_form_transport_issue "" "" "" "" "" "5" "${ss_basic_server}" "" "${ss_basic_trojan_ai}"); then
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
	fi
	# do not create json file on start
	echo_date "创建xray的trojan配置文件到${TROJAN_CONFIG_FILE}"

	# trojan协议由xray来运行
	rm -rf "${TROJAN_CONFIG_TEMP}"
	rm -rf "${TROJAN_CONFIG_FILE}"
	# log area
	cat >"${TROJAN_CONFIG_TEMP}" <<-EOF
		{
		"log": {
			"access": "none",
			"error": "none",
			"loglevel": "none"
		},
	EOF

	# inbounds area (23456 for socks5)
	cat >>"$TROJAN_CONFIG_TEMP" <<-EOF
		"inbounds": [
			{
				"port": 23456,
				"listen": "127.0.0.1",
				"protocol": "socks",
				"settings": {
					"auth": "noauth",
					"udp": true,
					"ip": "127.0.0.1"
				}
			},
			{
				"listen": "0.0.0.0",
				"port": 3333,
				"protocol": "dokodemo-door",
				"settings": {
					"network": "tcp,udp",
					"followRedirect": true
				}
			}
		],
	EOF
	
	if [ -n "${ss_basic_trojan_plugin}" -a "${ss_basic_trojan_plugin}" == "obfs-local" -a "${ss_basic_trojan_obfs}" == "websocket" ];then
		echo_date "检测到该trojan节点为obfs-local WebSocket伪装，继续！"
		local _trojan_network="ws"
		local _trojan_ws="{
			\"path\": \"${ss_basic_trojan_obfsuri}\",
			\"host\": \"${ss_basic_trojan_obfshost}\"
		}"
	else
		local _trojan_network="raw"
		local _trojan_ws=null
	fi
	
	local _trojan_alpn
	_trojan_alpn=$(fss_build_alpn_json_array "${ss_basic_trojan_alpn_h3}" "${ss_basic_trojan_alpn_h2}" "${ss_basic_trojan_alpn_http}")

	# outbounds area
	cat >>"${TROJAN_CONFIG_TEMP}" <<-EOF
		"outbounds": [
			{
				"protocol": "trojan",
				"settings": {
					"servers": [{
					"address": "${ss_basic_server}",
					"port": ${ss_basic_port},
					"password": "${ss_basic_trojan_uuid}"
					}]
				},
				"streamSettings": {
					"network": "${_trojan_network}",
					"security": "tls",
					"tlsSettings": {
						"alpn": ${_trojan_alpn},
						"serverName": $(get_value_null ${ss_basic_trojan_sni}),
						"pinnedPeerCertSha256": $(get_value_empty ${ss_basic_trojan_pcs}),
						"verifyPeerCertByName": $(get_value_empty ${ss_basic_trojan_vcn})
					}
					,"wsSettings": ${_trojan_ws}
					,"sockopt": {"tcpFastOpen": $(get_function_switch ${ss_basic_trojan_tfo})}
				}
			}
		]
		}
	EOF
	echo_date "解析xray的trojan配置文件..."
	if [ "${LINUX_VER}" == "26" ]; then
		sed -i '/tcpFastOpen/d' ${TROJAN_CONFIG_TEMP} 2>/dev/null
	fi
	run jq --tab . ${TROJAN_CONFIG_TEMP} >/tmp/trojan_para_tmp.txt 2>&1
	if [ "$?" != "0" ];then
		echo_date "json配置解析错误，错误信息如下："
		echo_date $(cat /tmp/trojan_para_tmp.txt) 
		echo_date "请更正你的错误然后重试！！"
		rm -rf /tmp/trojan_para_tmp.txt
		close_in_five flag
	fi
	run jq --tab . ${TROJAN_CONFIG_TEMP} >${TROJAN_CONFIG_FILE}
	echo_date "解析成功！xray的trojan配置文件成功写入到${TROJAN_CONFIG_FILE}"
	if ! append_xray_ipv6_tproxy_inbound "${TROJAN_CONFIG_FILE}"; then
		echo_date "错误：追加IPv6透明代理入口到Xray配置文件失败！"
		close_in_five flag
	fi
}

start_trojan(){
	# tfo
	if [ "${LINUX_VER}" != "26" ]; then
		if [ "${ss_basic_trojan_tfo}" == "1" ]; then
			echo_date Trojan协议开启tcp fast open支持.
			echo 3 >/proc/sys/net/ipv4/tcp_fastopen
		else
			echo 1 >/proc/sys/net/ipv4/tcp_fastopen
		fi
	fi

	echo_date "开启Xray主进程，用以运行trojan协议节点..."
	cd /koolshare/bin
	run_bg /koolshare/bin/xray run -c $TROJAN_CONFIG_FILE
	detect_running_status3 xray 23456 0 force tcp
}

creat_hy2_json(){
	local migration cur_id="" cur_name=""
	if migration=$(fss_xray_form_transport_issue "" "" "" "" "" "8" "${ss_basic_hy2_server}" "" "${ss_basic_hy2_ai}"); then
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
	fi
	# do not create json file on start
	echo_date "创建xray的hysteria2配置文件到${HY2_CONFIG_FILE}"

	# hysteria2协议由xray来运行
	rm -rf "${HY2_CONFIG_TEMP}"
	rm -rf "${HY2_CONFIG_FILE}"
	
	# log area
	cat >"${HY2_CONFIG_TEMP}" <<-EOF
		{
		"log": {
			"access": "none",
			"error": "none",
			"loglevel": "none"
		},
	EOF
	
	# inbounds area (23456 for socks5)
	cat >>"$HY2_CONFIG_TEMP" <<-EOF
		"inbounds": [
			{
				"port": 23456,
				"listen": "127.0.0.1",
				"protocol": "socks",
				"settings": {
					"auth": "noauth",
					"udp": true,
					"ip": "127.0.0.1"
				}
			},
			{
				"listen": "0.0.0.0",
				"port": 3333,
				"protocol": "dokodemo-door",
				"settings": {
					"network": "tcp,udp",
					"followRedirect": true
				}
			}
		],
	EOF

	if [ -z "${ss_basic_hy2_sni}" ];then
		__valid_ip_silent "${ss_basic_hy2_server}"
		if [ "$?" != "0" ];then
			# not ip, should be a domain
			ss_basic_hy2_sni=${ss_basic_hy2_server}
		else
			ss_basic_hy2_sni=""
		fi
	else
		ss_basic_hy2_sni="${ss_basic_hy2_sni}"
	fi

	# 避免用户输入单位，检测下是否是纯数值
	if [ -n "${ss_basic_hy2_up}" ] && [ "$(number_test "${ss_basic_hy2_up}")" != "0" ];then
		echo_date "错误！当前hysteria2节点上行速度设置不正确，请输入纯数字！"
		close_in_five
	fi
	if [ -n "${ss_basic_hy2_dl}" ] && [ "$(number_test "${ss_basic_hy2_dl}")" != "0" ];then
		echo_date "错误！当前hysteria2节点下行速度设置不正确，请输入纯数字！"
		close_in_five
	fi

	# 默认情况：有 up/down 时 brutal，无 up/down 时 bbr: https://github.com/XTLS/Xray-core/issues/5546
	if [ -n "${ss_basic_hy2_up}" -a -z "${ss_basic_hy2_dl}" ]; then
		echo_date "错误！当前hysteria2节点设置了上行速度未设置下行！请更正！"
		close_in_five
	elif [ -z "${ss_basic_hy2_up}" -a -n "${ss_basic_hy2_dl}" ]; then
		echo_date "错误！当前hysteria2节点设置了下行速度未设置上行！请更正！"
		close_in_five
	elif [ -z "${ss_basic_hy2_up}" -a -z "${ss_basic_hy2_dl}" ]; then
		# 未设置上下行可以允许，reno/bbr可直接使用，brutal/force-brutal自动回退为bbr
		if [ -z "${ss_basic_hy2_cg}" -o "${ss_basic_hy2_cg}" = "bbr" ];then
			echo_date "提醒！hysteria2协议未设置上行和下行速度，拥塞算法将采用：bbr！"
		elif [ "${ss_basic_hy2_cg}" = "reno" ];then
			echo_date "hysteria2协议拥塞算法将采用你设置的：reno"
		else
			echo_date "提醒！hysteria2协议未设置上行和下行速度，拥塞算法将采用：bbr，而不是你设置的：${ss_basic_hy2_cg}"
		fi
	elif [ -n "${ss_basic_hy2_up}" -a -n "${ss_basic_hy2_dl}" ]; then
		if [ -z "${ss_basic_hy2_cg}" ];then
			# 之前的版本没有开放此选项，帮用户设置为brutal
			echo_date "hysteria2协议拥塞算法将采用有上下行情况下的默认设置：brutal"
		else
			# 上下行都设置了且正确，此时可以使用用户选择的congestion
			echo_date "hysteria2协议拥塞算法将采用你设置的：${ss_basic_hy2_cg}"
		fi
	fi
	
	# outbounds area
	cat >>"${HY2_CONFIG_TEMP}" <<-EOF
		"outbounds": [
			{
				"protocol": "hysteria",
				"settings": {
					"version": 2,
					"address": "${ss_basic_server}",
					"port": $(get_hy2_port ${ss_basic_hy2_port})
				},
				"streamSettings": {
					"network": "hysteria",
					"hysteriaSettings": {
						"version": 2
						,"auth": $(get_value_empty ${ss_basic_hy2_pass})
					}
					,"security": "tls"
					,"tlsSettings": {
						"serverName": "${ss_basic_hy2_sni}"
	EOF

	cat >>"${HY2_CONFIG_TEMP}" <<-EOF
						,"pinnedPeerCertSha256": $(get_value_empty ${ss_basic_hy2_pcs})
						,"verifyPeerCertByName": $(get_value_empty ${ss_basic_hy2_vcn})
	EOF
	
	cat >>"${HY2_CONFIG_TEMP}" <<-EOF
						,"alpn": ["h3"]
					}
					,"sockopt": {"tcpFastOpen": $(get_function_switch ${ss_basic_hy2_tfo})}
	EOF

	append_hy2_finalmask "${HY2_CONFIG_TEMP}" || {
		echo_date "Hysteria2 跳转间隔无效，请填写至少 5 秒的整数。"
		close_in_five
		return 1
	}
					
	cat >>"${HY2_CONFIG_TEMP}" <<-EOF
				}
			}
		]
		}
	EOF
	echo_date "解析xray的hysteria2配置文件..."
	if [ "${LINUX_VER}" == "26" ]; then
		sed -i '/tcpFastOpen/d' ${HY2_CONFIG_TEMP} 2>/dev/null
	fi
	run jq --tab . ${HY2_CONFIG_TEMP} >/tmp/hy2_para_tmp.txt 2>&1
	if [ "$?" != "0" ];then
		echo_date "json配置解析错误，错误信息如下："
		echo_date $(cat /tmp/hy2_para_tmp.txt) 
		echo_date "请更正你的错误然后重试！！"
		#rm -rf /tmp/hy2_para_tmp.txt
		close_in_five flag
	fi
	run jq --tab . ${HY2_CONFIG_TEMP} >${HY2_CONFIG_FILE}
	if ! fss_xray_apply_hy2_finalmask "${HY2_CONFIG_FILE}" "${ss_basic_hy2_fm}"; then
		echo_date "错误：Hysteria2 的 FinalMask JSON 配置无效，请检查后重试！"
		close_in_five flag
	fi
	if ! fss_xray_update_runtime_config "${HY2_CONFIG_FILE}"; then
		echo_date "错误：无法生成新版Xray的Hysteria2运行配置，请检查跳端口设置。"
		close_in_five flag
	fi
	echo_date "解析成功！xray的hysteria2配置文件成功写入到${HY2_CONFIG_FILE}"
	if ! append_xray_ipv6_tproxy_inbound "${HY2_CONFIG_FILE}"; then
		echo_date "错误：追加IPv6透明代理入口到Xray配置文件失败！"
		close_in_five flag
	fi
}

start_hy2(){
	# tfo
	if [ "${LINUX_VER}" != "26" ]; then
		if [ "${ss_basic_hy2_tfo}" == "1" ]; then
			echo_date "hysteria2协议开启tcp fast open支持"
			echo 3 >/proc/sys/net/ipv4/tcp_fastopen
		else
			echo 1 >/proc/sys/net/ipv4/tcp_fastopen
		fi
	fi

	echo_date "开启Xray主进程，用以运行hysteria2协议节点..."
	cd /koolshare/bin
	run_bg /koolshare/bin/xray run -c $HY2_CONFIG_FILE
	detect_running_status3 xray 23456 0 force tcp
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
		local pkg_arch=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_ARCH=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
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
	echo_date "开启ipt2socks进程..."
	run_bg ipt2socks -p 23456 -l 3333 -b 0.0.0.0 -B :: -n 10000 -R
	detect_running_status2 ipt2socks 23456
	
	echo_date "开启NaïveProxy主进程..."
	printf '%s\n' "$naive_config" | env -i PATH="$PATH" naive /proc/self/fd/0 >/dev/null 2>&1 &
	detect_running_status3 naive 23456 1 "" tcp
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
		local pkg_arch=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_ARCH=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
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
	local tuic_server_raw=$(run jq -r '(.server // .relay.server)' "${config_file}")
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
	if [ -n "$(run jq -r '(.ip // .relay.ip) // empty' "${config_file}")" ]; then
		echo_date "TUIC 使用节点指定的 relay.ip 连接服务器。"
	elif [ -n "${tuic_server_is_domain}" ];then
		echo_date "TUIC 使用 relay.server 域名动态解析。"
	else
		echo_date "检测到tuic配置server已直接使用ip地址：${tuic_server}，跳过域名解析。"
	fi
	
	echo_date "开启ipt2socks进程..."
	run_bg ipt2socks -p 23456 -l 3333 -b 0.0.0.0 -B :: -n 10000 -R
	detect_running_status2 ipt2socks 23456
	
	echo_date "开启tuic-client主进程..."
	local ca_file
	set -- tuic-client -c "${config_file}"
	if ca_file=$(fss_tuic_quiche_ca_file "${config_file}"); then
		set -- env "SSL_CERT_FILE=${ca_file}" "$@"
	fi
	run_bg "$@"
	detect_running_status tuic-client
	# tuic-client 2.x eager 模式需先完成 QUIC/TLS 初始化再绑定 23456，
	# 慢速机型上非致命等待端口就绪（最长 10s），避免紧随其后的出口 IP 自检误报。
	local tuic_wait=0
	while [ "${tuic_wait}" -lt 50 ]; do
		fss_named_listener tcp 23456 tuic-client >/dev/null 2>&1 && break
		[ -n "$(pidof tuic-client 2>/dev/null)" ] || break
		usleep 200000
		tuic_wait=$((tuic_wait + 1))
	done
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
		local pkg_arch=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_ARCH=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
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

	echo_date "开启ipt2socks进程..."
	run_bg ipt2socks -p 23456 -l 3333 -b 0.0.0.0 -B :: -n 10000 -R
	detect_running_status2 ipt2socks 23456

	echo_date "开启AnyTLS客户端进程..."
	if [ -n "${ss_basic_anytls_sni}" ]; then
		run_bg /koolshare/bin/anytls-zig -server "${server_addr}" --password-file "${pass_file}" -l 127.0.0.1:23456 -sni "${ss_basic_anytls_sni}" "${verify_arg}" ${extra_args}
	else
		run_bg /koolshare/bin/anytls-zig -server "${server_addr}" --password-file "${pass_file}" -l 127.0.0.1:23456 "${verify_arg}" ${extra_args}
	fi
	detect_running_status3 anytls-zig 23456 1 force tcp
}

#--------------------------------------nat part begin------------------------------------------------
load_tproxy() {
	MODULES="xt_TPROXY xt_socket xt_comment"
	for MODULE in ${MODULES}
	do
		lsmod | grep ${MODULE} &>/dev/null
		if [ "$?" != "0" ]; then
			echo_date "加载${MODULE}模块..."
			modprobe ${MODULE}.ko
		else
			echo_date "${MODULE}模块已加载..."
		fi
	done
}

flush_ipset() {
	# flush ipset
	local existing_sets=""
	local set_name=""
	local restore_file="/tmp/fss_ipset_flush.$$"
	local restore_ok="0"

	existing_sets="$(ipset list -name 2>/dev/null)"
	if [ -n "${existing_sets}" ]; then
		: > "${restore_file}" || true
		while IFS= read -r set_name
		do
			case "${set_name}" in
			ignlist|ignlist6|white_list|white_list6|black_list|black_list6|chnlist|chnlist6|gfwlist|gfwlist6|router|router6|chnroute|chnroute6)
				printf 'flush %s\ndestroy %s\n' "${set_name}" "${set_name}" >> "${restore_file}"
				;;
			esac
		done <<EOF
${existing_sets}
EOF
		if [ -s "${restore_file}" ]; then
			echo_date "清除ipset规则集..."
			if ipset -R < "${restore_file}" >/dev/null 2>&1; then
				restore_ok="1"
			fi
		fi
		rm -f "${restore_file}" >/dev/null 2>&1
	fi

	if [ "${restore_ok}" != "1" ]; then
		echo_date "清除ipset规则集..."
		ipset -F ignlist >/dev/null 2>&1 && ipset -X ignlist >/dev/null 2>&1
		ipset -F ignlist6 >/dev/null 2>&1 && ipset -X ignlist6 >/dev/null 2>&1

		ipset -F white_list >/dev/null 2>&1 && ipset -X white_list >/dev/null 2>&1
		ipset -F white_list6 >/dev/null 2>&1 && ipset -X white_list6 >/dev/null 2>&1

		ipset -F black_list >/dev/null 2>&1 && ipset -X black_list >/dev/null 2>&1
		ipset -F black_list6 >/dev/null 2>&1 && ipset -X black_list6 >/dev/null 2>&1

		ipset -F chnlist >/dev/null 2>&1 && ipset -X chnlist >/dev/null 2>&1
		ipset -F chnlist6 >/dev/null 2>&1 && ipset -X chnlist6 >/dev/null 2>&1

		ipset -F gfwlist >/dev/null 2>&1 && ipset -X gfwlist >/dev/null 2>&1
		ipset -F gfwlist6 >/dev/null 2>&1 && ipset -X gfwlist6 >/dev/null 2>&1

		ipset -F router >/dev/null 2>&1 && ipset -X router >/dev/null 2>&1
		ipset -F router6 >/dev/null 2>&1 && ipset -X router6 >/dev/null 2>&1

		ipset -F chnroute >/dev/null 2>&1 && ipset -X chnroute >/dev/null 2>&1
		ipset -F chnroute6 >/dev/null 2>&1 && ipset -X chnroute6 >/dev/null 2>&1
	fi
	#remove_redundant_rule
	local ip_rule_exist=$(ip rule show | grep "lookup 310" | grep -c 310)
	if [ -n "${ip_rule_exist}" ]; then
		#echo_date 清除重复的ip rule规则.
		until [ "${ip_rule_exist}" == "0" ]; do
			IP_ARG=$(ip rule show | grep "lookup 310" | head -n 1 | cut -d " " -f3,4,5,6)
			ip rule del $IP_ARG
			ip_rule_exist=$(expr $ip_rule_exist - 1)
		done
	fi
	#remove_route_table
	#echo_date 删除ip route规则.
	ip route del local 0.0.0.0/0 dev lo table 310 >/dev/null 2>&1
}

flush_iptables_restore_append() {
	local ipt="$1"
	local table="$2"
	local match="$3"
	local label="$4"
	local restore_file="$5"
	local rules=""
	local line=""
	local chain=""

	[ -n "${ipt}" ] || return 1
	[ -n "${restore_file}" ] || return 1
	rules="$("${ipt}" -t "${table}" -S 2>/dev/null | grep -E "${match}")"
	[ -n "${rules}" ] || return 1
	echo_date "${label}"
	{
		printf '*%s\n' "${table}"
		while IFS= read -r line
		do
			case "${line}" in
			-A\ *)
				printf -- '-D %s\n' "${line#-A }"
				;;
			esac
		done <<EOF
${rules}
EOF
		while IFS= read -r line
		do
			case "${line}" in
			-N\ *)
				chain="${line#-N }"
				printf -- '-F %s\n-X %s\n' "${chain}" "${chain}"
				;;
			esac
		done <<EOF
${rules}
EOF
		echo COMMIT
	} >> "${restore_file}"
	return 0
}

flush_iptables_legacy_table() {
	local ipt="$1"
	local table="$2"
	local match="$3"
	local label="$4"
	local rules=""
	local line=""
	local chain=""

	rules="$("${ipt}" -t "${table}" -S 2>/dev/null | grep -E "${match}" | sort)"
	[ -n "${rules}" ] || return 0
	echo_date "${label}"
	while IFS= read -r line
	do
		case "${line}" in
		-A\ *)
			set -- ${line}
			shift
			run_bg "${ipt}" -t "${table}" -D "$@"
			;;
		-N\ *)
			chain="${line#-N }"
			run_bg "${ipt}" -t "${table}" -F "${chain}"
			run_bg "${ipt}" -t "${table}" -X "${chain}"
			;;
		esac
	done <<EOF
${rules}
EOF
}

# creat ipset rules
creat_ipset() {
	echo_date "创建ipset名单"
	ensure_runtime_base_rules || { close_in_five flag; return 1; }
	local chnroute4_file="/tmp/chnroute.txt"
	local chnroute6_file="/tmp/chnroute6.txt"

	# 使用ipset restore批量创建/清空并导入网段，减少大量 ipset 子进程调用，加快启动速度
	{
		echo "create ignlist nethash -exist"
		echo "flush ignlist"
		echo "create ignlist6 nethash family inet6 -exist"
		echo "flush ignlist6"

		echo "create white_list nethash -exist"
		echo "flush white_list"
		echo "create white_list6 nethash family inet6 -exist"
		echo "flush white_list6"

		echo "create black_list nethash -exist"
		echo "flush black_list"
		echo "create black_list6 nethash family inet6 -exist"
		echo "flush black_list6"

		echo "create gfwlist nethash -exist"
		echo "flush gfwlist"
		echo "create gfwlist6 nethash family inet6 -exist"
		echo "flush gfwlist6"

		echo "create router nethash -exist"
		echo "flush router"
		echo "create router6 nethash family inet6 -exist"
		echo "flush router6"

		echo "create chnroute nethash -exist"
		echo "flush chnroute"
		sed -e "s/^/add chnroute &/g" "${chnroute4_file}"

		echo "create chnroute6 nethash family inet6 -exist"
		echo "flush chnroute6"
		sed -e "s/^/add chnroute6 &/g" "${chnroute6_file}"

		echo "COMMIT"
	} | ipset -R
}

get_action_chain() {
	case "$1" in
	0)
		echo "RETURN"
		;;
	1)
		echo "SHADOWSOCKS_GFW"
		;;
	2)
		echo "SHADOWSOCKS_CHN"
		;;
	3)
		echo "SHADOWSOCKS_GAM"
		;;
	5)
		echo "SHADOWSOCKS_GLO"
		;;
	6)
		echo "SHADOWSOCKS_HOM"
		;;
	7)
		if [ "${ss_basic_mode}" = "7" ]; then
			echo "SHADOWSOCKS_SHU"
		else
			get_action_chain "$(get_runtime_proxy_mode)"
		fi
		;;
	esac
}

get_action_chain6() {
	case "$1" in
	0)
		echo "RETURN"
		;;
	1)
		echo "SHADOWSOCKS6_GFW"
		;;
	2)
		echo "SHADOWSOCKS6_CHN"
		;;
	3)
		echo "SHADOWSOCKS6_GAM"
		;;
	5)
		echo "SHADOWSOCKS6_GLO"
		;;
	6)
		echo "SHADOWSOCKS6_HOM"
		;;
	7)
		if [ "${ss_basic_mode}" = "7" ]; then
			echo "SHADOWSOCKS6_SHU"
		else
			get_action_chain6 "$(get_runtime_proxy_mode)"
		fi
		;;
	esac
}

get_mode_name() {
	case "$1" in
	0)
		echo "不通过代理"
		;;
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

factor() {
	if [ -z "$1" -o -z "$2" ]; then
		echo ""
	else
		echo "$2 $1"
	fi
}

get_jump_mode() {
	case "$1" in
	0)
		echo "j"
		;;
	*)
		echo "g"
		;;
	esac
}

acl_proxy_supports_udp() {
	proxy_core_supports_udp || return 1
	return 0
}

note_acl_udp_unsupported_once() {
	if [ "${ACL_UDP_UNSUPPORTED_NOTICE}" != "1" ]; then
		echo_date "⚠️因当前节点协议不支持UDP代理，访问控制中的UDP代理开关将被忽略，并默认屏蔽对应规则的QUIC流量。"
		ACL_UDP_UNSUPPORTED_NOTICE="1"
	fi
}

note_acl_quic_forced_once() {
	if [ "${ACL_QUIC_FORCED_NOTICE}" != "1" ]; then
		echo_date "⚠️检测到访问控制存在“UDP代理关闭且未屏蔽QUIC”的组合，已自动按“屏蔽QUIC”处理。"
		ACL_QUIC_FORCED_NOTICE="1"
	fi
}

get_acl_udp_flag() {
	local acl="$1"
	local proxy_mode="$2"
	local udp_flag=""
	if ! acl_proxy_supports_udp; then
		if [ "${proxy_mode}" != "0" ]; then
			note_acl_udp_unsupported_once
		fi
		echo "0"
		return
	fi
	if [ "${proxy_mode}" == "3" ];then
		echo "1"
		return
	fi
	if [ -n "${acl}" ];then
		eval udp_flag=\$ss_acl_udp_${acl}
	else
		udp_flag="$(resolve_acl_default_udp_raw)"
	fi
	if [ -z "${udp_flag}" ];then
		if [ -n "${acl}" ];then
			if [ "${ss_basic_udpall}" == "1" ];then
				udp_flag="1"
			else
				udp_flag="0"
			fi
		else
			udp_flag="0"
		fi
	fi
	echo "${udp_flag}"
}

get_acl_quic_flag() {
	local acl="$1"
	local proxy_mode="$2"
	local udp_flag="$3"
	local quic_flag=""
	if [ -n "${acl}" ];then
		eval quic_flag=\$ss_acl_quic_${acl}
	else
		quic_flag="${ss_acl_default_quic}"
	fi
	if [ -z "${quic_flag}" ];then
		if [ -n "${acl}" ];then
			if [ -n "${ss_basic_block_quic}" ];then
				quic_flag="${ss_basic_block_quic}"
			else
				quic_flag="1"
			fi
		else
			quic_flag="1"
		fi
	fi
	if [ "${proxy_mode}" != "0" ]; then
		if ! acl_proxy_supports_udp; then
			note_acl_udp_unsupported_once
			quic_flag="1"
		elif [ "${udp_flag}" != "1" ] && [ "${quic_flag}" != "1" ]; then
			note_acl_quic_forced_once
			quic_flag="1"
		fi
	fi
	echo "${quic_flag}"
}

get_acl_source_rule4() {
	local acl="$1"
	local ipaddr=""
	local acl_mac=""
	local match_mode=""
	eval ipaddr=\$ss_acl_ip_${acl}
	match_mode=$(get_acl_match_mode "${acl}")

	case "${match_mode}" in
	ip)
		[ -n "${ipaddr}" ] && is_valid_acl_source "${ipaddr}" || return 1
		echo "$(factor "${ipaddr}" "-s")"
		return 0
		;;
	mac)
		acl_mac=$(resolve_acl_mac "${acl}" || true)
		[ -n "${acl_mac}" ] || return 1
		echo "-m mac --mac-source ${acl_mac}"
		return 0
		;;
	ip_mac)
		[ -n "${ipaddr}" ] && is_valid_acl_source "${ipaddr}" && ! acl_is_cidr_rule "${ipaddr}" || return 1
		acl_mac=$(resolve_acl_mac "${acl}" || true)
		[ -n "${acl_mac}" ] || return 1
		echo "-s ${ipaddr} -m mac --mac-source ${acl_mac}"
		return 0
		;;
	*)
		if acl_is_cidr_rule "${ipaddr}"; then
			echo "$(factor "${ipaddr}" "-s")"
			return 0
		fi
		acl_mac=$(resolve_acl_mac "${acl}" || true)
		if [ -n "${acl_mac}" ]; then
			echo "-m mac --mac-source ${acl_mac}"
		elif [ -n "${ipaddr}" ]; then
			echo "$(factor "${ipaddr}" "-s")"
		else
			return 1
		fi
		;;
	esac
}

get_acl_source_rule6() {
	local acl="$1"
	local ipaddr=""
	local acl_mac=""
	local match_mode=""
	eval ipaddr=\$ss_acl_ip_${acl}
	match_mode=$(get_acl_match_mode "${acl}")

	case "${match_mode}" in
	ip|ip_mac)
		return 1
		;;
	mac)
		acl_mac=$(resolve_acl_mac "${acl}" || true)
		[ -n "${acl_mac}" ] || return 1
		echo "-m mac --mac-source ${acl_mac}"
		return 0
		;;
	*)
		acl_is_cidr_rule "${ipaddr}" && return 1
		acl_mac=$(resolve_acl_mac "${acl}" || true)
		[ -n "${acl_mac}" ] || return 1
		echo "-m mac --mac-source ${acl_mac}"
		;;
	esac
}

apply_acl_udp_rule() {
	local acl_desc="$1"
	local source_rule="$2"
	local ports="$3"
	local proxy_mode="$4"
	local udp_flag="$5"
	local quic_flag="$6"

	if [ "${proxy_mode}" != "0" -a "${udp_flag}" == "1" ];then
		echo_date "UDP代理规则：【${acl_desc}】开启UDP代理，模式：$(get_mode_name ${proxy_mode})"
		if [ "${quic_flag}" == "1" ];then
			echo_date "UDP 443处理：【${acl_desc}】屏蔽QUIC流量，先直连放行至filter表进一步处理。"
			iptables -t mangle -A SHADOWSOCKS ${source_rule} -p udp --dport 443 -j RETURN
		else
			echo_date "UDP 443处理：【${acl_desc}】不屏蔽QUIC流量。"
		fi
		iptables -t mangle -A SHADOWSOCKS ${source_rule} -p udp $(factor ${ports} "-m multiport --dport") -$(get_jump_mode ${proxy_mode}) $(get_action_chain ${proxy_mode})
	else
		if [ "${proxy_mode}" == "0" ];then
			echo_date "UDP代理规则：【${acl_desc}】不通过代理，UDP流量直连。"
		elif ! acl_proxy_supports_udp; then
			echo_date "UDP代理规则：【${acl_desc}】当前节点不支持UDP代理，已忽略UDP代理设置。"
		else
			echo_date "UDP代理规则：【${acl_desc}】关闭UDP代理。"
		fi
		iptables -t mangle -A SHADOWSOCKS ${source_rule} -p udp -j RETURN
	fi
}

apply_acl_quic_filter_rule() {
	local acl_desc="$1"
	local source_rule="$2"
	local proxy_mode="$3"
	local quic_flag="$4"

	if [ "${proxy_mode}" == "0" ];then
		echo_date "UDP 443过滤规则：【${acl_desc}】不通过代理，UDP 443直连。"
		append_if_not_exists filter -A SHADOWSOCKS ${source_rule} -p udp --dport 443 -j RETURN
	elif ! acl_proxy_supports_udp; then
		echo_date "UDP 443过滤规则：【${acl_desc}】因当前节点不支持UDP代理，默认屏蔽QUIC流量，按$(get_mode_name ${proxy_mode})处理海外UDP 443。"
		append_if_not_exists filter -A SHADOWSOCKS ${source_rule} -p udp --dport 443 -$(get_jump_mode ${proxy_mode}) $(get_action_chain ${proxy_mode})
	elif [ "${quic_flag}" == "1" ];then
		echo_date "UDP 443过滤规则：【${acl_desc}】屏蔽QUIC流量，按$(get_mode_name ${proxy_mode})处理海外UDP 443。"
		append_if_not_exists filter -A SHADOWSOCKS ${source_rule} -p udp --dport 443 -$(get_jump_mode ${proxy_mode}) $(get_action_chain ${proxy_mode})
	else
		echo_date "UDP 443过滤规则：【${acl_desc}】不屏蔽QUIC流量。"
		append_if_not_exists filter -A SHADOWSOCKS ${source_rule} -p udp --dport 443 -j RETURN
	fi
}

append_acl_desc_list() {
	local current="$1"
	local value="$2"
	if [ -z "${value}" ];then
		echo "${current}"
	elif [ -n "${current}" ];then
		echo "${current}、${value}"
	else
		echo "${value}"
	fi
}

resolve_ipv6_default_acl() {
	local acl_nu=$(get_acl_rule_indexes)
	local acl=""
	local ipaddr=""
	local acl_label=""
	local match_mode=""
	local source_rule6=""

	IPV6_ACL_RULES=""
	IPV6_ACL_SKIP_CIDR=""
	IPV6_ACL_SKIP_IPV4ONLY=""
	IPV6_ACL_SKIP_NOMAC=""
	IPV6_ACL_TOTAL_COUNT="0"
	IPV6_ACL_ACTIVE_COUNT="0"

	if [ -n "${acl_nu}" ]; then
		IPV6_ACL_HAS_CUSTOM="1"
		IPV6_ACL_DEFAULT_MODE="$(resolve_acl_default_mode 1)"
		for acl in ${acl_nu}
		do
			ipaddr=$(eval echo \$ss_acl_ip_${acl})
			acl_label=$(get_acl_rule_label "${acl}")
			match_mode=$(get_acl_match_mode "${acl}")
			IPV6_ACL_TOTAL_COUNT=$((${IPV6_ACL_TOTAL_COUNT} + 1))
			if [ "${match_mode}" = "ip" -o "${match_mode}" = "ip_mac" ]; then
				IPV6_ACL_SKIP_IPV4ONLY=$(append_acl_desc_list "${IPV6_ACL_SKIP_IPV4ONLY}" "${acl_label}")
				continue
			fi
			if [ -n "${ipaddr}" ] && acl_is_cidr_rule "${ipaddr}"; then
				IPV6_ACL_SKIP_CIDR=$(append_acl_desc_list "${IPV6_ACL_SKIP_CIDR}" "${acl_label}")
				continue
			fi
			source_rule6=$(get_acl_source_rule6 ${acl} || true)
			if [ -n "${source_rule6}" ];then
				IPV6_ACL_RULES="${IPV6_ACL_RULES} ${acl}"
				IPV6_ACL_ACTIVE_COUNT=$((${IPV6_ACL_ACTIVE_COUNT} + 1))
			else
				IPV6_ACL_SKIP_NOMAC=$(append_acl_desc_list "${IPV6_ACL_SKIP_NOMAC}" "${acl_label}")
			fi
		done
		if [ "${IPV6_ACL_ACTIVE_COUNT}" -gt "0" ];then
			IPV6_ACL_DEFAULT_LABEL="剩余IPv6主机"
		else
			IPV6_ACL_DEFAULT_LABEL="全部IPv6主机"
		fi
	else
		IPV6_ACL_DEFAULT_LABEL="全部IPv6主机"
		IPV6_ACL_HAS_CUSTOM="0"
		IPV6_ACL_DEFAULT_MODE="$(resolve_acl_default_mode 0)"
	fi
	IPV6_ACL_DEFAULT_PORTS="$(resolve_acl_ports "$(resolve_acl_default_ports_raw)" "${IPV6_ACL_DEFAULT_MODE}")"
}

apply_acl_udp_rule6() {
	local acl_desc="$1"
	local source_rule="$2"
	local ports="$3"
	local proxy_mode="$4"
	local udp_flag="$5"
	local quic_flag="$6"

	if [ "${proxy_mode}" != "0" -a "${udp_flag}" == "1" ];then
		echo_date "IPv6 UDP代理规则：【${acl_desc}】开启UDP代理，模式：$(get_mode_name ${proxy_mode})"
		if [ "${quic_flag}" == "1" ];then
			echo_date "IPv6 UDP 443处理：【${acl_desc}】屏蔽QUIC流量，先直连放行至filter表进一步处理。"
			append_if_not_exists6 mangle -A SHADOWSOCKS6 ${source_rule} -p udp --dport 443 -j RETURN || return 1
		else
			echo_date "IPv6 UDP 443处理：【${acl_desc}】不屏蔽QUIC流量。"
		fi
		append_if_not_exists6 mangle -A SHADOWSOCKS6 ${source_rule} -p udp $(factor ${ports} "-m multiport --dport") -$(get_jump_mode ${proxy_mode}) $(get_action_chain6 ${proxy_mode}) || return 1
	else
		if [ "${proxy_mode}" == "0" ];then
			echo_date "IPv6 UDP代理规则：【${acl_desc}】不通过代理，UDP流量直连。"
		elif ! acl_proxy_supports_udp; then
			echo_date "IPv6 UDP代理规则：【${acl_desc}】当前节点不支持UDP代理，已忽略UDP代理设置。"
		else
			echo_date "IPv6 UDP代理规则：【${acl_desc}】关闭UDP代理。"
		fi
		append_if_not_exists6 mangle -A SHADOWSOCKS6 ${source_rule} -p udp -j RETURN || return 1
	fi
}

apply_acl_quic_filter_rule6() {
	local acl_desc="$1"
	local source_rule="$2"
	local proxy_mode="$3"
	local quic_flag="$4"

	if [ "${proxy_mode}" == "0" ];then
		echo_date "IPv6 UDP 443过滤规则：【${acl_desc}】不通过代理，UDP 443直连。"
		append_if_not_exists6 filter -A SHADOWSOCKS6 ${source_rule} -p udp --dport 443 -j RETURN || return 1
	elif ! acl_proxy_supports_udp; then
		echo_date "IPv6 UDP 443过滤规则：【${acl_desc}】因当前节点不支持UDP代理，默认屏蔽QUIC流量，按$(get_mode_name ${proxy_mode})处理海外UDP 443。"
		append_if_not_exists6 filter -A SHADOWSOCKS6 ${source_rule} -p udp --dport 443 -$(get_jump_mode ${proxy_mode}) $(get_action_chain6 ${proxy_mode}) || return 1
	elif [ "${quic_flag}" == "1" ];then
		echo_date "IPv6 UDP 443过滤规则：【${acl_desc}】屏蔽QUIC流量，按$(get_mode_name ${proxy_mode})处理海外UDP 443。"
		append_if_not_exists6 filter -A SHADOWSOCKS6 ${source_rule} -p udp --dport 443 -$(get_jump_mode ${proxy_mode}) $(get_action_chain6 ${proxy_mode}) || return 1
	else
		echo_date "IPv6 UDP 443过滤规则：【${acl_desc}】不屏蔽QUIC流量。"
		append_if_not_exists6 filter -A SHADOWSOCKS6 ${source_rule} -p udp --dport 443 -j RETURN || return 1
	fi
}

apply_quic_block() {
	# lan access control
	local default_mode=""
	local acl_label=""
	local source_rule=""
	acl_nu=$(get_acl_rule_indexes)
	if [ -n "$acl_nu" ]; then
		# 先设定访问控制内的主机
		for acl in $acl_nu; do
			acl_label=$(get_acl_rule_label "${acl}")
			source_rule=$(get_acl_source_rule4 "${acl}")
			if [ -z "${source_rule}" ]; then
				echo_date "⚠️UDP 443过滤规则：ACL【${acl_label}】匹配条件不完整（未获取到有效MAC或IP），已跳过。"
				continue
			fi
			proxy_mode=$(eval echo \$ss_acl_mode_$acl)
			udp_flag=$(get_acl_udp_flag ${acl} ${proxy_mode})
			quic_flag=$(get_acl_quic_flag ${acl} ${proxy_mode} "${udp_flag}")
			apply_acl_quic_filter_rule "${acl_label}" "${source_rule}" "${proxy_mode}" "${quic_flag}"
		done
		default_mode="$(resolve_acl_default_mode 1)"
		udp_flag=$(get_acl_udp_flag "" "${default_mode}")
		quic_flag=$(get_acl_quic_flag "" "${default_mode}" "${udp_flag}")
		apply_acl_quic_filter_rule "剩余主机" "" "${default_mode}" "${quic_flag}"
	else
		default_mode="$(resolve_acl_default_mode 0)"
		udp_flag=$(get_acl_udp_flag "" "${default_mode}")
		quic_flag=$(get_acl_quic_flag "" "${default_mode}" "${udp_flag}")
		apply_acl_quic_filter_rule "全部主机" "" "${default_mode}" "${quic_flag}"
	fi
}

lan_access_control() {
	# lan access control
	local default_mode=""
	local default_ports=""
	local acl_label=""
	acl_nu=$(get_acl_rule_indexes)
	if [ -n "$acl_nu" ]; then
		acl_default_label="剩余主机"
		for acl in $acl_nu; do
			ipaddr=$(eval echo \$ss_acl_ip_$acl)
			acl_label=$(get_acl_rule_label "${acl}")
			ipaddr_hex=$(get_acl_ip_mark "${ipaddr}" 2>/dev/null || true)
			source_rule=$(get_acl_source_rule4 ${acl})
			if [ -z "${source_rule}" ]; then
				echo_date "⚠️加载ACL规则：ACL【${acl_label}】匹配条件不完整（未获取到有效MAC或IP），已跳过。"
				continue
			fi
			proxy_mode=$(eval echo \$ss_acl_mode_$acl)
			ports=$(resolve_acl_ports "$(eval echo \$ss_acl_port_$acl)" "${proxy_mode}")
			proxy_name=$(eval echo \$ss_acl_name_$acl)
			udp_flag=$(get_acl_udp_flag ${acl} ${proxy_mode})
			quic_flag=$(get_acl_quic_flag ${acl} ${proxy_mode} "${udp_flag}")
			if [ "$ports" == "all" ]; then
				ports=""
				echo_date "加载ACL规则：【${acl_label}】【全部端口】模式为：$(get_mode_name $proxy_mode)"
			else
				echo_date "加载ACL规则：【${acl_label}】【$ports】模式为：$(get_mode_name $proxy_mode)"
			fi
			# 1 acl in SHADOWSOCKS for nat
			iptables -t nat -A SHADOWSOCKS ${source_rule} -p tcp $(factor $ports "-m multiport --dport") -$(get_jump_mode $proxy_mode) $(get_action_chain $proxy_mode)
			
			# 2 acl in OUTPUT（used by koolproxy）
			if [ -n "${ipaddr_hex}" ]; then
				iptables -t nat -A SHADOWSOCKS_EXT -p tcp $(factor $ports "-m multiport --dport") -m mark --mark "$ipaddr_hex" -$(get_jump_mode $proxy_mode) $(get_action_chain $proxy_mode)
			fi
			
			# 3 acl in SHADOWSOCKS for mangle
			apply_acl_udp_rule "${acl_label}" "${source_rule}" "${ports}" "${proxy_mode}" "${udp_flag}" "${quic_flag}"
		done

		default_mode="$(resolve_acl_default_mode 1)"
		default_ports="$(resolve_acl_ports "$(resolve_acl_default_ports_raw)" "${default_mode}")"
		if [ "${default_ports}" == "all" ]; then
			default_ports=""
			echo_date "加载ACL规则：【${acl_default_label}】【全部端口】模式为：$(get_mode_name ${default_mode})"
		else
			echo_date "加载ACL规则：【${acl_default_label}】【${default_ports}】模式为：$(get_mode_name ${default_mode})"
		fi
	else
		acl_default_label="全部主机"
		default_mode="$(resolve_acl_default_mode 0)"
		default_ports="$(resolve_acl_ports "$(resolve_acl_default_ports_raw)" "${default_mode}")"
		if [ "${default_ports}" == "all" ]; then
			default_ports=""
			echo_date "加载ACL规则：【${acl_default_label}】【全部端口】模式为：$(get_mode_name ${default_mode})"
		else
			echo_date "加载ACL规则：【${acl_default_label}】【${default_ports}】模式为：$(get_mode_name ${default_mode})"
		fi
	fi
}

dns_hijack_control() {
	local type=${1:-4}
	if [ "${type}" == "4" ];then
		local iptab=iptables
		local udp_chain=SHADOWSOCKS
		local chain_prefix=SHADOWSOCKS_DNS
	elif [ "${type}" == "6" ];then
		local iptab=ip6tables
		local udp_chain=SHADOWSOCKS6
		local chain_prefix=SHADOWSOCKS6_DNS
	fi
	
	if [ "$ss_basic_dns_hijack" == "1" ]; then
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			if [ "${type}" == "4" ];then
				local dest_ipaddr=$(ifconfig br${VLAN_INDEX} | awk -F "inet addr:" 'NF > 1 {split($2, addr, " "); print addr[1]; exit}')
				[ -n "${dest_ipaddr}" ] || continue
			else
				local dest_ipaddr=$(ip -6 addr show dev br${VLAN_INDEX} scope global 2>/dev/null | awk '/inet6/ {print $2}' | head -n1 | awk -F "/" '{print $1}')
				if [ -z "${dest_ipaddr}" ];then
					echo_date "IPv6 DNS劫持：未获取到br${VLAN_INDEX}的IPv6地址，跳过该接口。"
					continue
				fi
			fi
			local acl_nu=$(get_acl_rule_indexes)
			if [ -n "$acl_nu" ]; then
				for acl in $acl_nu; do
					ipaddr=$(eval echo \$ss_acl_ip_$acl)
					proxy_mode=$(eval echo \$ss_acl_mode_$acl)
					if [ "${proxy_mode}" == "0" ]; then
						local acl_label=$(get_acl_rule_label "${acl}")
						local match_mode=$(get_acl_match_mode "${acl}")
						if [ "${type}" == "4" ];then
							local source_rule=$(get_acl_source_rule4 ${acl})
							if [ -n "${source_rule}" ]; then
								${iptab} -t nat -A ${chain_prefix}_${VLAN_INDEX} ${source_rule} -p udp -j RETURN || return 1
							else
								echo_date "IPv4 DNS劫持：ACL【${acl_label}】匹配条件不完整，跳过豁免。"
							fi
						else
							local source_rule6=$(get_acl_source_rule6 ${acl})
							if [ -n "${source_rule6}" ]; then
								${iptab} -t nat -A ${chain_prefix}_${VLAN_INDEX} ${source_rule6} -p udp -j RETURN || return 1
							elif [ "${match_mode}" = "ip" -o "${match_mode}" = "ip_mac" ]; then
								echo_date "IPv6 DNS劫持：ACL【${acl_label}】为仅IPv4匹配规则，不作用于IPv6，继续按IPv6默认DNS规则处理。"
							elif [ -n "${ipaddr}" ] && acl_is_cidr_rule "${ipaddr}"; then
								echo_date "IPv6 DNS劫持：ACL【${acl_label}】为CIDR规则，无法按设备豁免DNS劫持，继续按IPv6默认DNS规则处理。"
							else
								echo_date "IPv6 DNS劫持：ACL【${acl_label}】未获取到MAC地址，无法按设备豁免DNS劫持，继续按IPv6默认DNS规则处理。"
							fi
						fi
					fi
				done
			fi
			if [ "${type}" == "4" ];then
				${iptab} -t nat -A ${chain_prefix}_${VLAN_INDEX} -p udp -j DNAT --to "${dest_ipaddr}:53" || return 1
			else
				${iptab} -t nat -A ${chain_prefix}_${VLAN_INDEX} -p udp -j DNAT --to-destination "[${dest_ipaddr}]:53" || return 1
			fi
			# Leave LAN UDP DNS to the NAT chain, including its direct ACL exemptions.
			if [ "${mangle}" != "0" ] && ! ${iptab} -t mangle -C ${udp_chain} -i br${VLAN_INDEX} -p udp --dport 53 -j RETURN >/dev/null 2>&1; then
				${iptab} -t mangle -I ${udp_chain} -i br${VLAN_INDEX} -p udp --dport 53 -j RETURN || return 1
			fi
		done
	fi
}

flush_iptables() {
	# use different xtables libdir
	local restore_v4="/tmp/fss_iptables_flush.$$"
	local restore_v6="/tmp/fss_ip6tables_flush.$$"
	local need_v4="0"
	local need_v6="0"
	local restore_v4_ok="0"
	local restore_v6_ok="0"
	if [ -d "/tmp/.xt" ];then
		export XTABLES_LIBDIR=/tmp/.xt
	fi

	: > "${restore_v4}" || true
	: > "${restore_v6}" || true
	flush_iptables_restore_append iptables nat "SHADOWSOCKS|3333" "清除iptables nat规则..." "${restore_v4}" && need_v4="1"
	flush_iptables_restore_append iptables mangle "SHADOWSOCKS|3333|0x7" "清除iptables mangle规则..." "${restore_v4}" && need_v4="1"
	flush_iptables_restore_append iptables filter "SHADOWSOCKS" "清除iptables filter规则..." "${restore_v4}" && need_v4="1"
	flush_iptables_restore_append ip6tables nat "SHADOWSOCKS6|3333|3334" "清除ip6tables nat规则..." "${restore_v6}" && need_v6="1"
	flush_iptables_restore_append ip6tables mangle "SHADOWSOCKS6|3333|3334|0x7" "清除ip6tables mangle规则..." "${restore_v6}" && need_v6="1"
	flush_iptables_restore_append ip6tables filter "SHADOWSOCKS6" "清除ip6tables filter规则..." "${restore_v6}" && need_v6="1"
	if [ "${need_v4}" = "1" ] && iptables-restore -n < "${restore_v4}" >/dev/null 2>&1; then
		restore_v4_ok="1"
	fi
	if [ "${need_v6}" = "1" ] && ip6tables-restore -n < "${restore_v6}" >/dev/null 2>&1; then
		restore_v6_ok="1"
	fi
	rm -f "${restore_v4}" "${restore_v6}" >/dev/null 2>&1
	if [ "${need_v4}" = "1" ] && [ "${restore_v4_ok}" != "1" ]; then
		flush_iptables_legacy_table iptables nat "SHADOWSOCKS|3333" "清除iptables nat规则..."
		flush_iptables_legacy_table iptables mangle "SHADOWSOCKS|3333|0x7" "清除iptables mangle规则..."
		flush_iptables_legacy_table iptables filter "SHADOWSOCKS" "清除iptables filter规则..."
	fi
	if [ "${need_v6}" = "1" ] && [ "${restore_v6_ok}" != "1" ]; then
		flush_iptables_legacy_table ip6tables nat "SHADOWSOCKS6|3333|3334" "清除ip6tables nat规则..."
		flush_iptables_legacy_table ip6tables mangle "SHADOWSOCKS6|3333|3334|0x7" "清除ip6tables mangle规则..."
		flush_iptables_legacy_table ip6tables filter "SHADOWSOCKS6" "清除ip6tables filter规则..."
	fi

	local ip6_rule_exist=$(ip -6 rule show 2>/dev/null | grep "lookup 310" | grep -c 310)
	if [ -n "${ip6_rule_exist}" ]; then
		until [ "${ip6_rule_exist}" == "0" ]; do
			IP6_ARG=$(ip -6 rule show 2>/dev/null | grep "lookup 310" | head -n 1 | cut -d " " -f3,4,5,6)
			ip -6 rule del $IP6_ARG >/dev/null 2>&1
			ip6_rule_exist=$(expr $ip6_rule_exist - 1)
		done
	fi
	ip -6 route del local ::/0 dev lo table 310 >/dev/null 2>&1
}

stop_dns_process() {
	local CHNG_PID=$(pidof chinadns-ng)
	if [ -n "${CHNG_PID}" ];then
		echo_date "关闭chinadns-ng进程..."
		if [ -d "/koolshare/perp/chinadns-ng" ];then
			perpctl d chinadns-ng >/dev/null 2>&1
			rm -rf /koolshare/perp/chinadns-ng >/dev/null 2>&1
		fi
		killall chinadns-ng >/dev/null 2>&1
		kill -9 ${CHNG_PID} >/dev/null 2>&1
	fi

	local smartdns_process=$(pidof smartdns)
	if [ -n "$smartdns_process" ]; then
		echo_date "关闭smartdns进程..."
		killall smartdns >/dev/null 2>&1
	fi

}

flush_ip6tables() {
	if [ -d "/tmp/.xt" ];then
		export XTABLES_LIBDIR=/tmp/.xt
	fi

	local NAT6_RULES=$(ip6tables -t nat -S 2>/dev/null | grep -E "SHADOWSOCKS6|3333|3334" | sort)
	if [ -n "${NAT6_RULES}" ];then
		echo_date "清除ip6tables nat规则..."
		echo "${NAT6_RULES}" | while read line
		do
			local TYPE=$(echo "$line" | awk '{print $1}' | sed 's/^-//g')
			if [ "${TYPE}" == "A" ];then
				local CMD1=$(echo "$line" | sed 's/^-A/ip6tables -t nat -D/g')
				run_bg $CMD1
			elif [ "${TYPE}" == "N" ];then
				local CMD2=$(echo "$line" | sed 's/^-N/ip6tables -t nat -F/g')
				run_bg $CMD2
				local CMD3=$(echo "$line" | sed 's/^-N/ip6tables -t nat -X/g')
				run_bg $CMD3
			fi
		done
	fi

	local MANGLE6_RULES=$(ip6tables -t mangle -S 2>/dev/null | grep -E "SHADOWSOCKS6|3333|3334|0x7" | sort)
	if [ -n "${MANGLE6_RULES}" ];then
		echo_date "清除ip6tables mangle规则..."
		echo "${MANGLE6_RULES}" | while read line
		do
			local TYPE=$(echo "$line" | awk '{print $1}' | sed 's/^-//g')
			if [ "${TYPE}" == "A" ];then
				local CMD1=$(echo "$line" | sed 's/^-A/ip6tables -t mangle -D/g')
				run_bg $CMD1
			elif [ "${TYPE}" == "N" ];then
				local CMD2=$(echo "$line" | sed 's/^-N/ip6tables -t mangle -F/g')
				run_bg $CMD2
				local CMD3=$(echo "$line" | sed 's/^-N/ip6tables -t mangle -X/g')
				run_bg $CMD3
			fi
		done
	fi

	local FILTER6_RULES=$(ip6tables -t filter -S 2>/dev/null | grep -E "SHADOWSOCKS6" | sort)
	if [ -n "${FILTER6_RULES}" ];then
		echo_date "清除ip6tables filter规则..."
		echo "${FILTER6_RULES}" | while read line
		do
			local TYPE=$(echo "$line" | awk '{print $1}' | sed 's/^-//g')
			if [ "${TYPE}" == "A" ];then
				local CMD1=$(echo "$line" | sed 's/^-A/ip6tables -t filter -D/g')
				run_bg $CMD1
			elif [ "${TYPE}" == "N" ];then
				local CMD2=$(echo "$line" | sed 's/^-N/ip6tables -t filter -F/g')
				run_bg $CMD2
				local CMD3=$(echo "$line" | sed 's/^-N/ip6tables -t filter -X/g')
				run_bg $CMD3
			fi
		done
	fi

	local ip6_rule_exist=$(ip -6 rule show 2>/dev/null | grep "lookup 310" | grep -c 310)
	if [ -n "${ip6_rule_exist}" ]; then
		until [ "${ip6_rule_exist}" == "0" ]; do
			IP6_ARG=$(ip -6 rule show 2>/dev/null | grep "lookup 310" | head -n 1 | cut -d " " -f3,4,5,6)
			ip -6 rule del $IP6_ARG >/dev/null 2>&1
			ip6_rule_exist=$(expr $ip6_rule_exist - 1)
		done
	fi
	ip -6 route del local ::/0 dev lo table 310 >/dev/null 2>&1
}

disable_ipv6_proxy_runtime() {
	ss_basic_proxy_ipv6="0"
	ss_basic_chng_ipv6_drop_proxy="1"
	dbus set ss_basic_proxy_ipv6="0"
	dbus set ss_basic_chng_ipv6_drop_proxy="1"
}

fallback_ipv6_proxy_to_ipv4() {
	echo_date "⚠️检测到IPv6透明代理规则写入失败，开始回退到IPv4代理模式..."
	flush_ip6tables
	disable_ipv6_proxy_runtime
	echo_date "↪ 已同步关闭前端的IPv6代理开关，并强制开启代理域名IPv6过滤。"
	stop_dns_process
	start_dns_x || return 1
	echo_date "✅ 已回退为IPv4代理模式，IPv4透明代理规则继续生效。"
}

load_iptables() {
	#local nat_ready=$(ip6tables -t nat -L PREROUTING -v -n --line-numbers | grep -v PREROUTING | grep -v destination)
	local nat_ready=$(iptables -t nat -L PREROUTING -v -n --line-numbers | grep -v PREROUTING | grep -v destination)
	i=300
	until [ -n "$nat_ready" ]; do
		i=$(($i - 1))
		if [ "$i" -lt 1 ]; then
			echo_date "错误：不能正确加载nat规则!"
			close_in_five
		fi
		usleep 100000
		local nat_ready=$(iptables -t nat -L PREROUTING -v -n --line-numbers | grep -v PREROUTING | grep -v destination)
	done
	# Firmware can replace a table while a WAN/NAT hook is installing chains.
	local retries=0
	case "$SERVICE_ACTION" in start|start_nat) retries=2 ;; esac
	until _start_iptables; do
		flush_iptables
		if [ "$retries" -eq 0 ]; then
			echo_date "错误：写入iptables透明代理规则失败，正在回滚..."
			flush_ipset
			close_in_five flag 1
		fi
		echo_date "固件防火墙规则正在变化，稍后重试。"
		retries=$((retries-1))
		sleep 2
	done
}

ensure_chain() {
	ensure_chain_with_cmd iptables "$@"
}

ensure_chain6() {
	ensure_chain_with_cmd ip6tables "$@"
}

ensure_chain_with_cmd() {
	local cmd="$1"
	local table="$2"
	local chain="$3"
	if ! ${cmd} -t "$table" -L "$chain" >/dev/null 2>&1; then
		${cmd} -t "$table" -N "$chain" >/dev/null 2>&1 || return 1
	fi
}

append_if_not_exists() {
	append_if_not_exists_with_cmd iptables "$@"
}

append_if_not_exists6() {
	append_if_not_exists_with_cmd ip6tables "$@"
}

append_if_not_exists_with_cmd() {
	local cmd="$1"
	local table="$2"
	shift 2
	set -- "$@"
	if [ "$1" = "-A" ]; then
		local chain="$2"
		shift 2
		if ! ${cmd} -t "$table" -C "$chain" "$@" >/dev/null 2>&1; then
			${cmd} -t "$table" -A "$chain" "$@" >/dev/null 2>&1 || return 1
		fi
	else
		echo "append_if_not_exists 需要以 -A 开头的参数" >&2
		return 1
	fi
}

insert_if_not_exists() {
	table="$1"
	shift
	# 剩余参数为完整规则，例如：-A CHAIN ... -j ...
	# 先构造对应的 -C 检查：把 -A 改为 -C
	# 注意：iptables -C 格式为：iptables -t table -C chain rule-spec
	# 因此需要拆出链名和去掉 -A
	set -- "$@"
	if [ "$1" = "-I" ]; then
		chain="$2"
		# 去掉前两个参数 "-A chain"
		shift 2
		if ! iptables -t "$table" -C "$chain" "$@" >/dev/null 2>&1; then
		  iptables -t "$table" -I "$chain" "$@"
		fi
	else
		echo "append_if_not_exists 需要以 -I 开头的参数" >&2
		return 1
	fi
}

get_shunt_ingress_mode() {
	local mode="${ss_basic_shunt_ingress_mode:-2}"
	case "${mode}" in
	5)
		echo "5"
		;;
	*)
		echo "2"
		;;
	esac
}

init_shunt_chain_v4() {
	local ingress_mode="$(get_shunt_ingress_mode)"

	ensure_chain nat SHADOWSOCKS_SHU
	ensure_chain mangle SHADOWSOCKS_SHU
	ensure_chain filter SHADOWSOCKS_SHU
	if [ "${ingress_mode}" = "5" ]; then
		append_if_not_exists nat -A SHADOWSOCKS_SHU -p tcp -m set --match-set white_list dst -j RETURN
		append_if_not_exists nat -A SHADOWSOCKS_SHU -p tcp -j REDIRECT --to-ports 3333
		append_if_not_exists mangle -A SHADOWSOCKS_SHU -p udp -m set --match-set white_list dst -j RETURN
		append_if_not_exists mangle -A SHADOWSOCKS_SHU -p udp -j TPROXY --on-port 3333 --tproxy-mark 0x07
		append_if_not_exists filter -A SHADOWSOCKS_SHU -p udp -m set --match-set white_list dst -j RETURN
		append_if_not_exists filter -A SHADOWSOCKS_SHU -p udp -j REJECT --reject-with icmp-port-unreachable
	else
		append_if_not_exists nat -A SHADOWSOCKS_SHU -p tcp -m set --match-set black_list dst -j REDIRECT --to-ports 3333
		append_if_not_exists nat -A SHADOWSOCKS_SHU -p tcp -m set --match-set chnroute dst -j RETURN
		append_if_not_exists nat -A SHADOWSOCKS_SHU -p tcp -m set --match-set white_list dst -j RETURN
		append_if_not_exists nat -A SHADOWSOCKS_SHU -p tcp -j REDIRECT --to-ports 3333
		append_if_not_exists mangle -A SHADOWSOCKS_SHU -p udp -m set --match-set black_list dst -j TPROXY --on-port 3333 --tproxy-mark 0x07
		append_if_not_exists mangle -A SHADOWSOCKS_SHU -p udp -m set --match-set chnroute dst -j RETURN
		append_if_not_exists mangle -A SHADOWSOCKS_SHU -p udp -m set --match-set white_list dst -j RETURN
		append_if_not_exists mangle -A SHADOWSOCKS_SHU -p udp -j TPROXY --on-port 3333 --tproxy-mark 0x07
		append_if_not_exists filter -A SHADOWSOCKS_SHU -p udp -m set --match-set black_list dst -j REJECT --reject-with icmp-port-unreachable
		append_if_not_exists filter -A SHADOWSOCKS_SHU -p udp -m set --match-set chnroute dst -j RETURN
		append_if_not_exists filter -A SHADOWSOCKS_SHU -p udp -m set --match-set white_list dst -j RETURN
		append_if_not_exists filter -A SHADOWSOCKS_SHU -p udp -j REJECT --reject-with icmp-port-unreachable
	fi
}

init_shunt_chain_v6() {
	local ingress_mode="$(get_shunt_ingress_mode)"
	local tproxy_port6="$(get_tproxy_port6)"

	ensure_chain6 nat SHADOWSOCKS6_SHU || return 1
	ensure_chain6 mangle SHADOWSOCKS6_SHU || return 1
	ensure_chain6 filter SHADOWSOCKS6_SHU || return 1
	if [ "${ingress_mode}" = "5" ]; then
		append_if_not_exists6 nat -A SHADOWSOCKS6_SHU -p tcp -m set --match-set white_list6 dst -j RETURN || return 1
		append_if_not_exists6 nat -A SHADOWSOCKS6_SHU -p tcp -j REDIRECT --to-ports ${tproxy_port6} || return 1
		append_if_not_exists6 mangle -A SHADOWSOCKS6_SHU -p udp -m set --match-set white_list6 dst -j RETURN || return 1
		append_if_not_exists6 mangle -A SHADOWSOCKS6_SHU -p udp -j TPROXY --on-port ${tproxy_port6} --tproxy-mark 0x07 || return 1
		append_if_not_exists6 filter -A SHADOWSOCKS6_SHU -p udp -m set --match-set white_list6 dst -j RETURN || return 1
		append_if_not_exists6 filter -A SHADOWSOCKS6_SHU -p udp -j REJECT --reject-with icmp6-port-unreachable || return 1
	else
		append_if_not_exists6 nat -A SHADOWSOCKS6_SHU -p tcp -m set --match-set black_list6 dst -j REDIRECT --to-ports ${tproxy_port6} || return 1
		append_if_not_exists6 nat -A SHADOWSOCKS6_SHU -p tcp -m set --match-set chnroute6 dst -j RETURN || return 1
		append_if_not_exists6 nat -A SHADOWSOCKS6_SHU -p tcp -m set --match-set white_list6 dst -j RETURN || return 1
		append_if_not_exists6 nat -A SHADOWSOCKS6_SHU -p tcp -j REDIRECT --to-ports ${tproxy_port6} || return 1
		append_if_not_exists6 mangle -A SHADOWSOCKS6_SHU -p udp -m set --match-set black_list6 dst -j TPROXY --on-port ${tproxy_port6} --tproxy-mark 0x07 || return 1
		append_if_not_exists6 mangle -A SHADOWSOCKS6_SHU -p udp -m set --match-set chnroute6 dst -j RETURN || return 1
		append_if_not_exists6 mangle -A SHADOWSOCKS6_SHU -p udp -m set --match-set white_list6 dst -j RETURN || return 1
		append_if_not_exists6 mangle -A SHADOWSOCKS6_SHU -p udp -j TPROXY --on-port ${tproxy_port6} --tproxy-mark 0x07 || return 1
		append_if_not_exists6 filter -A SHADOWSOCKS6_SHU -p udp -m set --match-set black_list6 dst -j REJECT --reject-with icmp6-port-unreachable || return 1
		append_if_not_exists6 filter -A SHADOWSOCKS6_SHU -p udp -m set --match-set chnroute6 dst -j RETURN || return 1
		append_if_not_exists6 filter -A SHADOWSOCKS6_SHU -p udp -m set --match-set white_list6 dst -j RETURN || return 1
		append_if_not_exists6 filter -A SHADOWSOCKS6_SHU -p udp -j REJECT --reject-with icmp6-port-unreachable || return 1
	fi
}

append_default_acl4() {
	# 把最后剩余流量重定向到相应模式的nat表中对应的主模式的链
	local acl_default_mode_runtime="$(resolve_acl_default_mode "$(if [ -n "${acl_nu}" ];then echo 1; else echo 0; fi)")"
	local acl_default_ports_runtime="$(resolve_acl_ports "$(resolve_acl_default_ports_raw)" "${acl_default_mode_runtime}")"
	local acl_default_ports_match="${acl_default_ports_runtime}"
	[ "${acl_default_ports_match}" = "all" ] && acl_default_ports_match=""
	append_if_not_exists nat -A SHADOWSOCKS -p tcp $(factor ${acl_default_ports_match} "-m multiport --dport") -j $(get_action_chain ${acl_default_mode_runtime})

	append_if_not_exists nat -A SHADOWSOCKS_EXT -p tcp $(factor ${acl_default_ports_match} "-m multiport --dport") -j $(get_action_chain ${acl_default_mode_runtime})

	local default_udp_flag=$(get_acl_udp_flag "" "${acl_default_mode_runtime}")
	local default_quic_flag=$(get_acl_quic_flag "" "${acl_default_mode_runtime}" "${default_udp_flag}")
	apply_acl_udp_rule "${acl_default_label}" "" "${acl_default_ports_match}" "${acl_default_mode_runtime}" "${default_udp_flag}" "${default_quic_flag}"
}

append_client_acl6() {
	local acl_nu="${IPV6_ACL_RULES}"
	if [ -n "${acl_nu}" ];then
		for acl in ${acl_nu}
		do
			acl_label=$(get_acl_rule_label "${acl}")
			source_rule6=$(get_acl_source_rule6 ${acl} || true)
			if [ -z "${source_rule6}" ];then
				continue
			fi

			proxy_mode=$(eval echo \$ss_acl_mode_${acl})
			ports=$(resolve_acl_ports "$(eval echo \$ss_acl_port_${acl})" "${proxy_mode}")
			udp_flag=$(get_acl_udp_flag ${acl} ${proxy_mode})
			quic_flag=$(get_acl_quic_flag ${acl} ${proxy_mode} "${udp_flag}")
			if [ "${ports}" == "all" ]; then
				ports=""
				echo_date "加载IPv6 ACL规则：【${acl_label}】【全部端口】模式为：$(get_mode_name ${proxy_mode})"
			else
				echo_date "加载IPv6 ACL规则：【${acl_label}】【${ports}】模式为：$(get_mode_name ${proxy_mode})"
			fi

			append_if_not_exists6 nat -A SHADOWSOCKS6 ${source_rule6} -p tcp $(factor ${ports} "-m multiport --dport") -$(get_jump_mode ${proxy_mode}) $(get_action_chain6 ${proxy_mode}) || return 1
			apply_acl_udp_rule6 "${acl_label}" "${source_rule6}" "${ports}" "${proxy_mode}" "${udp_flag}" "${quic_flag}" || return 1
			apply_acl_quic_filter_rule6 "${acl_label}" "${source_rule6}" "${proxy_mode}" "${quic_flag}" || return 1
		done
	fi

	local default_udp_flag=$(get_acl_udp_flag "" "${IPV6_ACL_DEFAULT_MODE}")
	local default_quic_flag=$(get_acl_quic_flag "" "${IPV6_ACL_DEFAULT_MODE}" "${default_udp_flag}")
	append_if_not_exists6 nat -A SHADOWSOCKS6 -p tcp $(factor ${ipv6_ports} "-m multiport --dport") -j $(get_action_chain6 ${IPV6_ACL_DEFAULT_MODE}) || return 1
	apply_acl_udp_rule6 "${IPV6_ACL_DEFAULT_LABEL}" "" "${ipv6_ports}" "${IPV6_ACL_DEFAULT_MODE}" "${default_udp_flag}" "${default_quic_flag}" || return 1
	apply_acl_quic_filter_rule6 "${IPV6_ACL_DEFAULT_LABEL}" "" "${IPV6_ACL_DEFAULT_MODE}" "${default_quic_flag}" || return 1
}

_start_iptables() {
	#----------------------BASIC RULES---------------------
	echo_date "写入iptables规则到nat表中..."
	local VLAN_INDEXS=$(ifconfig | grep -E "^br" | awk '{print $1}' | sed 's/^br//g')

	# 创建SHADOWSOCKS nat rule
	ensure_chain nat SHADOWSOCKS 

	if [ "$ss_basic_dns_hijack" == "1" ]; then
		for VLAN_INDEX in $VLAN_INDEXS
		do
			# iptables -t nat -N SHADOWSOCKS_DNS_${VLAN_INDEX}
			ensure_chain nat SHADOWSOCKS_DNS_${VLAN_INDEX} 
		done
	fi
	
	# 扩展
	ensure_chain nat SHADOWSOCKS_EXT 
	
	# IP/cidr/白域名 白名单控制（不go proxy）
	append_if_not_exists nat -A SHADOWSOCKS -p tcp -m set --match-set ignlist dst -j RETURN
	append_if_not_exists nat -A SHADOWSOCKS_EXT -p tcp -m set --match-set ignlist dst -j RETURN
	
	#-----------------------FOR GLOABLE---------------------
	# 创建全局模式 nat rule
	ensure_chain nat SHADOWSOCKS_GLO 
	# {white_list} 直连
	append_if_not_exists nat -A SHADOWSOCKS_GLO -p tcp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 代理
	append_if_not_exists nat -A SHADOWSOCKS_GLO -p tcp -j REDIRECT --to-ports 3333
	
	#-----------------------FOR GFWLIST---------------------
	# 创建gfwlist模式 nat rule
	ensure_chain nat SHADOWSOCKS_GFW 
	# {white_list} 直连
	append_if_not_exists nat -A SHADOWSOCKS_GFW -p tcp -m set --match-set white_list dst -j RETURN	
	# {black_list} 代理
	append_if_not_exists nat -A SHADOWSOCKS_GFW -p tcp -m set --match-set black_list dst -j REDIRECT --to-ports 3333
	# {gfwlist} 代理
	append_if_not_exists nat -A SHADOWSOCKS_GFW -p tcp -m set --match-set gfwlist dst -j REDIRECT --to-ports 3333
	# {rotlist} 代理
	append_if_not_exists nat -A SHADOWSOCKS_GFW -p tcp -m set --match-set router dst -j REDIRECT --to-ports 3333
	
	#-----------------------FOR CHNMODE---------------------
	# 创建大陆白名单模式nat rule
	ensure_chain nat SHADOWSOCKS_CHN 
	# {black_list} 代理
	append_if_not_exists nat -A SHADOWSOCKS_CHN -p tcp -m set --match-set black_list dst -j REDIRECT --to-ports 3333
	# {chnroute} 直连
	append_if_not_exists nat -A SHADOWSOCKS_CHN -p tcp -m set --match-set chnroute dst -j RETURN
	# {white_list} 直连
	append_if_not_exists nat -A SHADOWSOCKS_CHN -p tcp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 代理
	append_if_not_exists nat -A SHADOWSOCKS_CHN -p tcp -j REDIRECT --to-ports 3333
	
	#-----------------------FOR GAMEMODE---------------------
	# 创建游戏模式nat rule
	ensure_chain nat SHADOWSOCKS_GAM 
	# {black_list} 代理
	append_if_not_exists nat -A SHADOWSOCKS_GAM -p tcp -m set --match-set black_list dst -j REDIRECT --to-ports 3333
	# {chnroute} 直连
	append_if_not_exists nat -A SHADOWSOCKS_GAM -p tcp -m set --match-set chnroute dst -j RETURN
	# {white_list} 直连
	append_if_not_exists nat -A SHADOWSOCKS_GAM -p tcp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 代理
	append_if_not_exists nat -A SHADOWSOCKS_GAM -p tcp -j REDIRECT --to-ports 3333
	
	#-----------------------FOR HOMEMODE---------------------
	# 创建回国模式nat rule
	ensure_chain nat SHADOWSOCKS_HOM 
	# {black_list} 代理
	append_if_not_exists nat -A SHADOWSOCKS_HOM -p tcp -m set --match-set black_list dst -j REDIRECT --to-ports 3333
	# {gfwlist} 直连
	append_if_not_exists nat -A SHADOWSOCKS_HOM -p tcp -m set --match-set gfwlist dst -j RETURN
	# {white_list} 直连
	append_if_not_exists nat -A SHADOWSOCKS_HOM -p tcp -m set --match-set white_list dst -j RETURN

	#-----------------------FOR TPROXY---------------------
	load_tproxy
	if [ -z "$(ip rule show table 310 2>/dev/null)" ];then
		ip rule add fwmark 0x07 table 310
	fi
	
	if [ -z "$(ip route show table 310 2>/dev/null)" ];then
		ip route add local 0.0.0.0/0 dev lo table 310
	fi

	# 创建游戏模式udp rule
	ensure_chain mangle SHADOWSOCKS

	# IP/cidr/白域名 白名单控制（不go proxy）
	append_if_not_exists mangle -A SHADOWSOCKS -p udp -m set --match-set ignlist dst -j RETURN

	# 创建gfw模式udp rule
	ensure_chain mangle SHADOWSOCKS_GFW
	# {white_list} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_GFW -p udp -m set --match-set white_list dst -j RETURN
	# {black_list} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_GFW -p udp -m set --match-set black_list dst -j TPROXY --on-port 3333 --tproxy-mark 0x07
	# {gfwlist} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_GFW -p udp -m set --match-set gfwlist dst -j TPROXY --on-port 3333 --tproxy-mark 0x07
	# {rotlist} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_GFW -p udp -m set --match-set router dst -j TPROXY --on-port 3333 --tproxy-mark 0x07

	# 创建白名单模式udp rule
	ensure_chain mangle SHADOWSOCKS_CHN
	# {black_list} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_CHN -p udp -m set --match-set black_list dst -j TPROXY --on-port 3333 --tproxy-mark 0x07
	# {chnroute} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_CHN -p udp -m set --match-set chnroute dst -j RETURN
	# {white_list} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_CHN -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_CHN -p udp -j TPROXY --on-port 3333 --tproxy-mark 0x07

	# 创建游戏模式udp rule
	ensure_chain mangle SHADOWSOCKS_GAM
	# {black_list} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_GAM -p udp -m set --match-set black_list dst -j TPROXY --on-port 3333 --tproxy-mark 0x07
	# {chnroute} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_GAM -p udp -m set --match-set chnroute dst -j RETURN
	# {white_list} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_GAM -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_GAM -p udp -j TPROXY --on-port 3333 --tproxy-mark 0x07

	# 创建glo模式udp rule
	ensure_chain mangle SHADOWSOCKS_GLO
	# {white_list} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_GLO -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_GLO -p udp -j TPROXY --on-port 3333 --tproxy-mark 0x07

	echo_date "创建xray分流模式专用链，入口策略：$( [ "$(get_shunt_ingress_mode)" = "5" ] && echo 全量引流 || echo 大陆白名单引流 )"
	init_shunt_chain_v4

	# 创建回国模式udp rule
	ensure_chain mangle SHADOWSOCKS_HOM
	# {black_list} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_HOM -p udp -m set --match-set black_list dst -j TPROXY --on-port 3333 --tproxy-mark 0x07
	# {gfwlist} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_HOM -p udp -m set --match-set gfwlist dst -j RETURN
	# {white_list} 直连
	append_if_not_exists mangle -A SHADOWSOCKS_HOM -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 代理
	append_if_not_exists mangle -A SHADOWSOCKS_HOM -p udp -j TPROXY --on-port 3333 --tproxy-mark 0x07
	
	#-----------------------FOR FILTER UDP443---------------------
	# 创建过滤 udp rule
	ensure_chain filter SHADOWSOCKS

	# {ignlist}不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS -p udp -m set --match-set ignlist dst -j RETURN

	# 创建gfw模式udp filter rule
	ensure_chain filter SHADOWSOCKS_GFW
	# {white_list} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GFW -p udp -m set --match-set white_list dst -j RETURN
	# {black_list} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GFW -p udp -m set --match-set black_list dst -j REJECT --reject-with icmp-port-unreachable
	# {gfwlist} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GFW -p udp -m set --match-set gfwlist dst -j REJECT --reject-with icmp-port-unreachable
	# {rotlist} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GFW -p udp -m set --match-set router dst -j REJECT --reject-with icmp-port-unreachable

	# 创建白名单模式udp filter rule
	ensure_chain filter SHADOWSOCKS_CHN
	# {black_list} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_CHN -p udp -m set --match-set black_list dst -j REJECT --reject-with icmp-port-unreachable
	# {chnroute} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_CHN -p udp -m set --match-set chnroute dst -j RETURN
	# {white_list} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_CHN -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_CHN -p udp -j REJECT --reject-with icmp-port-unreachable

	# 创建游戏模式udp filter rule（仅在开启屏蔽QUIC或节点不支持UDP时由filter表跳转）
	ensure_chain filter SHADOWSOCKS_GAM
	# {black_list} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GAM -p udp -m set --match-set black_list dst -j REJECT --reject-with icmp-port-unreachable
	# {chnroute} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GAM -p udp -m set --match-set chnroute dst -j RETURN
	# {white_list} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GAM -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GAM -p udp -j REJECT --reject-with icmp-port-unreachable

	# 创建glo模式udp rule
	ensure_chain filter SHADOWSOCKS_GLO
	# {white_list} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GLO -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_GLO -p udp -j REJECT --reject-with icmp-port-unreachable

	# 创建回国模式udp filter rule
	ensure_chain filter SHADOWSOCKS_HOM
	# {black_list} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_HOM -p udp -m set --match-set black_list dst -j REJECT --reject-with icmp-port-unreachable
	# {gfwlist} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_HOM -p udp -m set --match-set gfwlist dst -j RETURN
	# {white_list} 不过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_HOM -p udp -m set --match-set white_list dst -j RETURN
	# {剩余流量} 过滤udp 443
	append_if_not_exists filter -A SHADOWSOCKS_HOM -p udp -j REJECT --reject-with icmp-port-unreachable
	
	#-------------------------------------------------------
	# 局域网黑名单（不go proxy）/局域网黑名单（go proxy）
	lan_access_control $1

	# Block QUIC(UDP/443) to non-China destinations (HTTP/3) so clients fallback to TCP.
	apply_quic_block
	
	# DNS 劫持
	dns_hijack_control 4 || return 1
	#-----------------------FOR ROUTER---------------------
	# router itself
	if [ "${ss_basic_mode}" != "6" ];then
		append_if_not_exists nat -A OUTPUT -p tcp -m set --match-set router dst -j REDIRECT --to-ports 3333

		# make sure these match go proxy inside router
		# append_if_not_exists mangle -A OUTPUT -p udp -m set --match-set router dst -j MARK --set-mark 0x07
		append_if_not_exists mangle -A OUTPUT -p udp -m set --match-set router dst -m udp --dport 53 -j MARK --set-mark 0x7/0xffffffff
	fi
	append_if_not_exists nat -A OUTPUT -p tcp -m mark --mark "$ip_prefix_hex" -j SHADOWSOCKS_EXT

	append_default_acl4

	# 重定所有流量到 SHADOWSOCKS
	KP_NU=$(iptables -nvL PREROUTING -t nat | sed 1,2d | sed -n '/KOOLPROXY/=' | head -n1)
	[ -z "${KP_NU}" ] && KP_NU=0
	INSET_NU=$(expr "${KP_NU}" + 1)
	iptables -t nat -I PREROUTING "${INSET_NU}" -p tcp -j SHADOWSOCKS
	
	[ "${mangle}" != "0" ] && append_if_not_exists mangle -A PREROUTING -p udp -j SHADOWSOCKS

	# FOR FILTER
	insert_if_not_exists filter -I FORWARD 1 -p udp --dport 443 -j SHADOWSOCKS

	if [ "$ss_basic_dns_hijack" == "1" ]; then
		echo_date "开启DNS劫持功能功能，防止DNS污染..."
		#INSET_NU_DNS=$(expr "${INSET_NU}" + 1)
		local INSET_NU_DNS=$((${INSET_NU} + 1))
		#append_if_not_exists nat -I PREROUTING "$INSET_NU_DNS" -p udp ! -s ${lan_ipaddr} --dport 53 -j SHADOWSOCKS_DNS
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			iptables -t nat -I PREROUTING "${INSET_NU_DNS}" -i br${VLAN_INDEX} -p udp -m udp --dport 53 -j SHADOWSOCKS_DNS_${VLAN_INDEX} || return 1
			let INSET_NU_DNS+=1
		done
	else
		echo_date "DNS劫持功能未开启，建议开启！"
	fi

	# QOS开启的情况下
	QOSO=$(iptables -t mangle -S | grep -o QOSO | wc -l)
	RRULE=$(iptables -t mangle -S | grep "A QOSO" | head -n1 | grep RETURN)
	if [ "$QOSO" -gt "1" -a -z "$RRULE" ]; then
		iptables -t mangle -I QOSO0 -m mark --mark "$ip_prefix_hex" -j RETURN
	fi

	if ipv6_proxy_enabled; then
		if ! _start_ipv6_iptables; then
			fallback_ipv6_proxy_to_ipv4 || return 1
		fi
	fi
}

_start_ipv6_iptables() {
	echo_date "写入ip6tables规则到ipv6 nat/mangle/filter表中..."

	resolve_ipv6_default_acl

	local ipv6_ports="${IPV6_ACL_DEFAULT_PORTS}"
	if [ "${ipv6_ports}" == "all" ];then
		ipv6_ports=""
		echo_date "加载IPv6默认ACL规则：【${IPV6_ACL_DEFAULT_LABEL}】【全部端口】模式为：$(get_mode_name ${IPV6_ACL_DEFAULT_MODE})"
	else
		echo_date "加载IPv6默认ACL规则：【${IPV6_ACL_DEFAULT_LABEL}】【${ipv6_ports}】模式为：$(get_mode_name ${IPV6_ACL_DEFAULT_MODE})"
	fi
	if [ -n "${IPV6_ACL_SKIP_IPV4ONLY}" ];then
		echo_date "IPv6 ACL提示：以下规则为仅IPv4匹配（仅IP / IP+MAC），不作用于IPv6，其IPv6流量按默认规则处理：${IPV6_ACL_SKIP_IPV4ONLY}"
	fi
	if [ -n "${IPV6_ACL_SKIP_CIDR}" ];then
		echo_date "IPv6 ACL提示：以下CIDR规则继续仅用于IPv4：${IPV6_ACL_SKIP_CIDR}"
	fi
	if [ -n "${IPV6_ACL_SKIP_NOMAC}" ];then
		echo_date "IPv6 ACL提示：以下主机未获取到MAC，继续仅用于IPv4：${IPV6_ACL_SKIP_NOMAC}"
	fi
	if [ "${IPV6_ACL_HAS_CUSTOM}" == "1" -a "${IPV6_ACL_ACTIVE_COUNT}" == "0" ];then
		echo_date "IPv6 ACL提示：当前没有可直接用于IPv6的自定义主机规则，全部IPv6流量将按默认规则处理。"
	fi

	#-----------------------FOR NAT TCP---------------------
	ensure_chain6 nat SHADOWSOCKS6 || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6 -p tcp -m set --match-set ignlist6 dst -j RETURN || return 1
	if [ "$ss_basic_dns_hijack" == "1" ]; then
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			ensure_chain6 nat SHADOWSOCKS6_DNS_${VLAN_INDEX} || return 1
		done
	fi

	ensure_chain6 nat SHADOWSOCKS6_GLO || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GLO -p tcp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GLO -p tcp -j REDIRECT --to-ports $(get_tproxy_port6) || return 1

	ensure_chain6 nat SHADOWSOCKS6_GFW || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GFW -p tcp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GFW -p tcp -m set --match-set black_list6 dst -j REDIRECT --to-ports $(get_tproxy_port6) || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GFW -p tcp -m set --match-set gfwlist6 dst -j REDIRECT --to-ports $(get_tproxy_port6) || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GFW -p tcp -m set --match-set router6 dst -j REDIRECT --to-ports $(get_tproxy_port6) || return 1

	ensure_chain6 nat SHADOWSOCKS6_CHN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_CHN -p tcp -m set --match-set black_list6 dst -j REDIRECT --to-ports $(get_tproxy_port6) || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_CHN -p tcp -m set --match-set chnroute6 dst -j RETURN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_CHN -p tcp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_CHN -p tcp -j REDIRECT --to-ports $(get_tproxy_port6) || return 1

	ensure_chain6 nat SHADOWSOCKS6_GAM || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GAM -p tcp -m set --match-set black_list6 dst -j REDIRECT --to-ports $(get_tproxy_port6) || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GAM -p tcp -m set --match-set chnroute6 dst -j RETURN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GAM -p tcp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_GAM -p tcp -j REDIRECT --to-ports $(get_tproxy_port6) || return 1

	ensure_chain6 nat SHADOWSOCKS6_HOM || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_HOM -p tcp -m set --match-set black_list6 dst -j REDIRECT --to-ports $(get_tproxy_port6) || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_HOM -p tcp -m set --match-set gfwlist6 dst -j RETURN || return 1
	append_if_not_exists6 nat -A SHADOWSOCKS6_HOM -p tcp -m set --match-set white_list6 dst -j RETURN || return 1

	#-----------------------FOR TPROXY UDP---------------------
	load_tproxy
	if [ -z "$(ip -6 rule show table 310 2>/dev/null | grep "fwmark 0x7")" ];then
		ip -6 rule add fwmark 0x07 table 310 >/dev/null 2>&1 || return 1
	fi
	if [ -z "$(ip -6 route show table 310 2>/dev/null | grep "^local ::/0 dev lo")" ];then
		ip -6 route add local ::/0 dev lo table 310 >/dev/null 2>&1 || return 1
	fi

	ensure_chain6 mangle SHADOWSOCKS6 || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6 -p udp -m set --match-set ignlist6 dst -j RETURN || return 1

	ensure_chain6 mangle SHADOWSOCKS6_GFW || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GFW -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GFW -p udp -m set --match-set black_list6 dst -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GFW -p udp -m set --match-set gfwlist6 dst -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GFW -p udp -m set --match-set router6 dst -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1

	ensure_chain6 mangle SHADOWSOCKS6_CHN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_CHN -p udp -m set --match-set black_list6 dst -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_CHN -p udp -m set --match-set chnroute6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_CHN -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_CHN -p udp -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1

	ensure_chain6 mangle SHADOWSOCKS6_GAM || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GAM -p udp -m set --match-set black_list6 dst -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GAM -p udp -m set --match-set chnroute6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GAM -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GAM -p udp -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1

	ensure_chain6 mangle SHADOWSOCKS6_GLO || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GLO -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_GLO -p udp -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1

	ensure_chain6 mangle SHADOWSOCKS6_HOM || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_HOM -p udp -m set --match-set black_list6 dst -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_HOM -p udp -m set --match-set gfwlist6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_HOM -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 mangle -A SHADOWSOCKS6_HOM -p udp -j TPROXY --on-port $(get_tproxy_port6) --tproxy-mark 0x07 || return 1

	#-----------------------FOR FILTER UDP443---------------------
	ensure_chain6 filter SHADOWSOCKS6 || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6 -p udp -m set --match-set ignlist6 dst -j RETURN || return 1

	ensure_chain6 filter SHADOWSOCKS6_GFW || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GFW -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GFW -p udp -m set --match-set black_list6 dst -j REJECT --reject-with icmp6-port-unreachable || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GFW -p udp -m set --match-set gfwlist6 dst -j REJECT --reject-with icmp6-port-unreachable || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GFW -p udp -m set --match-set router6 dst -j REJECT --reject-with icmp6-port-unreachable || return 1

	ensure_chain6 filter SHADOWSOCKS6_CHN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_CHN -p udp -m set --match-set black_list6 dst -j REJECT --reject-with icmp6-port-unreachable || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_CHN -p udp -m set --match-set chnroute6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_CHN -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_CHN -p udp -j REJECT --reject-with icmp6-port-unreachable || return 1

	ensure_chain6 filter SHADOWSOCKS6_GAM || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GAM -p udp -m set --match-set black_list6 dst -j REJECT --reject-with icmp6-port-unreachable || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GAM -p udp -m set --match-set chnroute6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GAM -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GAM -p udp -j REJECT --reject-with icmp6-port-unreachable || return 1

	ensure_chain6 filter SHADOWSOCKS6_GLO || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GLO -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_GLO -p udp -j REJECT --reject-with icmp6-port-unreachable || return 1

	echo_date "创建IPv6 xray分流模式专用链，入口策略：$( [ "$(get_shunt_ingress_mode)" = "5" ] && echo 全量引流 || echo 大陆白名单引流 )"
	init_shunt_chain_v6 || return 1

	ensure_chain6 filter SHADOWSOCKS6_HOM || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_HOM -p udp -m set --match-set black_list6 dst -j REJECT --reject-with icmp6-port-unreachable || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_HOM -p udp -m set --match-set gfwlist6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_HOM -p udp -m set --match-set white_list6 dst -j RETURN || return 1
	append_if_not_exists6 filter -A SHADOWSOCKS6_HOM -p udp -j REJECT --reject-with icmp6-port-unreachable || return 1

	append_client_acl6 || return 1

	if ! ip6tables -t nat -C PREROUTING -p tcp -j SHADOWSOCKS6 >/dev/null 2>&1; then
		ip6tables -t nat -I PREROUTING 1 -p tcp -j SHADOWSOCKS6 >/dev/null 2>&1 || return 1
	fi

	if [ "$ss_basic_dns_hijack" == "1" ]; then
		echo_date "开启IPv6 DNS劫持功能，防止IPv6 DNS污染..."
		dns_hijack_control 6 || return 1
		local INSET_NU_DNS6=1
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			local br_ipv6=$(ip -6 addr show dev br${VLAN_INDEX} scope global 2>/dev/null | awk '/inet6/ {print $2}' | head -n1)
			[ -z "${br_ipv6}" ] && continue
			ip6tables -t nat -I PREROUTING "${INSET_NU_DNS6}" -i br${VLAN_INDEX} -p udp -m udp --dport 53 -j SHADOWSOCKS6_DNS_${VLAN_INDEX} >/dev/null 2>&1 || return 1
			let INSET_NU_DNS6+=1
		done
	else
		echo_date "IPv6 DNS劫持功能未开启，建议开启！"
	fi

	if [ "${ss_basic_mode}" != "6" ];then
		append_if_not_exists6 nat -A OUTPUT -p tcp -m set --match-set router6 dst -j REDIRECT --to-ports $(get_tproxy_port6) || return 1
		append_if_not_exists6 mangle -A OUTPUT -p udp -m set --match-set router6 dst -m udp --dport 53 -j MARK --set-mark 0x7/0xffffffff || return 1
	fi

	if [ "${mangle}" != "0" ];then
		if ! ip6tables -t mangle -C PREROUTING -p udp -j SHADOWSOCKS6 >/dev/null 2>&1; then
			ip6tables -t mangle -A PREROUTING -p udp -j SHADOWSOCKS6 >/dev/null 2>&1 || return 1
		fi
	fi

	if ! ip6tables -t filter -C FORWARD -p udp --dport 443 -j SHADOWSOCKS6 >/dev/null 2>&1; then
		ip6tables -t filter -I FORWARD 1 -p udp --dport 443 -j SHADOWSOCKS6 >/dev/null 2>&1 || return 1
	fi

	return 0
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
	detect_running_status dnsmasq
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

detect_ip(){
	local SUBJECT=$1
	local TIMEOUT=$2
	local METHOD=$3
	local CURL_IP_FLAG="-4"
	[ -z "${TIMEOUT}" ] && TIMEOUT="3"

	if [ "${METHOD}" == "1" ] && ipv6_proxy_enabled; then
		CURL_IP_FLAG=""
	fi

	if [ "${METHOD}" == "0" ];then
		# 检测国内ip
		local IP
		IP=$(fss_wan_curl 4 -fsS --connect-timeout 2 -m "$TIMEOUT" "$SUBJECT" 2>/dev/null | tr -d '\r\n \t') || return 1
		fss_wan_ipv4 "$IP" || return 1
	elif [ "${METHOD}" == "1" ];then
		# 检测代理ip
		if fss_socks_listener >/dev/null; then
			local IP=$(run curl-fancyss ${CURL_IP_FLAG} -s -x socks5h://127.0.0.1:23456 -m ${TIMEOUT} ${SUBJECT} 2>&1 | grep -v "Terminated")
		else
			local IP=$(run curl-fancyss ${CURL_IP_FLAG} -s -m  ${TIMEOUT} ${SUBJECT} 2>&1 | grep -v "Terminated")
		fi
	fi

	local IP=$(__valid_ip $IP)
	echo ${IP}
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
		__valid_ip46 ${REMOTE_IP_FRN}
		if [ "$?" == "0" ]; then
			# ipv4
			ipset test chnroute ${REMOTE_IP_FRN} >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 国外ip
				echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，属地：海外，来源：${REMOTE_IP_FRN_SRC}"
			else
				# 国内ip
				echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，属地：大陆，来源：${REMOTE_IP_FRN_SRC}"
			fi
		elif [ "$?" == "1" ]; then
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
		__valid_ip46 "${CURRENT_NODE_SERVER_RESOLVED_IP}"
		if [ "$?" == "0" ]; then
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
		elif [ "$?" == "1" ]; then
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
	rm -f "$WAN_STATE" "$FSS_APPLY_STATE"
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
	prepare_acl_rules || return 1
	local startup_signature
	startup_signature=$(apply_settings_signature) || startup_signature=""
	rm -f "$FSS_APPLY_STATE"
	local shunt_hot_restart="0"
	local shunt_prev_xray_json=""

	echo_date ======================= 梅林固件 - 【科学上网】 ========================
	echo_date
	if [ "${ss_basic_status}" == "1" ];then
		if shunt_hot_restart_eligible; then
			shunt_prev_xray_json="/tmp/fss_shunt_prev_xray.json.$$"
			cp -f /koolshare/ss/xray.json "${shunt_prev_xray_json}" >/dev/null 2>&1 || shunt_prev_xray_json=""
			if [ -s "${shunt_prev_xray_json}" ]; then
				shunt_hot_restart="1"
				echo_date "[hot-reload] 检测到 xray 分流热重载已启用，将在新配置生成后判断是否可保留当前 xray 进程。"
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
		restore_conf
		restart_dnsmasq
		flush_iptables
		flush_ipset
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
	create_dnsmasq_conf
	# 生成代理主程序配置
	FSS_ASYNC_XRAY_TEST="0"
	if [ "${ss_basic_mode}" = "7" ]; then
		FSS_ASYNC_XRAY_TEST="1"
		creat_shunt_json
		FSS_ASYNC_XRAY_TEST="0"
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
		wait_async_xray_test
		start_xray_launch
		xray_wait_pending="1"
		restart_dnsmasq
		start_dns_x "${prepped_airport_servers}" || { close_in_five flag; return 1; }
		bootstrap_dns_first="1"
	elif should_bootstrap_dns_before_proxy; then
		bootstrap_dns_first="1"
		restart_dnsmasq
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

	wait_async_xray_test

	# 开启代理主程序
	if [ "${ss_basic_mode}" = "7" ]; then
		if [ "${xray_wait_pending}" = "1" ]; then
			detect_running_status3 xray 23456 0 force tcp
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
				restart_dnsmasq
				start_dns_x "${prepped_airport_servers}" || { close_in_five flag; return 1; }
				bootstrap_dns_first="1"
			fi
			detect_running_status3 xray 23456 0 force tcp
		fi
	else
		[ "${ss_basic_type}" == "0" ] && start_xray
		[ "${ss_basic_type}" == "1" ] && start_ssr_redir
		[ "${ss_basic_type}" == "3" ] && start_xray
		[ "${ss_basic_type}" == "4" ] && start_xray
		[ "${ss_basic_type}" == "5" ] && start_trojan
		[ "${ss_basic_type}" == "6" ] && start_naive
		[ "${ss_basic_type}" == "7" ] && start_tuic
		[ "${ss_basic_type}" == "8" ] && start_hy2
		[ "${ss_basic_type}" == "9" ] && start_anytls
		[ "${ss_basic_type}" == "10" ] && start_xray
	fi

	if [ "${bootstrap_dns_first}" != "1" ]; then
		restart_dnsmasq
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
		if [ "${ss_basic_mode}" = "7" ] && [ "${ss_basic_shunt_hot_reload}" = "1" ] && [ -x "/koolshare/scripts/ss_shunt_hot_reload.sh" ]; then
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
	echo_date ------------------------ 【科学上网】 启动完毕 ------------------------
	FSS_SKIP_XRAY_PORT_CLEANUP=""
	rm -f "${shunt_prev_xray_json}" >/dev/null 2>&1
}

# for debug
get_status() {
	echo_date
	echo_date =========================================================
	echo_date "PID of this script: $$"
	echo_date "PPID of this script: $PPID"
	echo_date ========== 本脚本的PID ==========
	ps | grep $$ | grep -v grep
	echo_date ========== 本脚本的PPID ==========
	ps | grep $PPID | grep -v grep
	echo_date ========== 所有运行中的shell ==========
	ps | grep "\.sh" | grep -v grep
	echo_date ------------------------------------

	WAN_ACTION=$(ps | grep /jffs/scripts/wan-start | grep -v grep)
	NAT_ACTION=$(ps | grep /jffs/scripts/nat-start | grep -v grep)
	WEB_ACTION=$(ps | grep "ss_config.sh" | grep -v grep)
	[ -n "${WAN_ACTION}" ] && echo_date "路由器开机触发fancyss重启！"
	[ -n "${NAT_ACTION}" ] && echo_date "路由器防火墙触发fancyss重启！"
	[ -n "${WEB_ACTION}" ] && echo_date "WEB提交操作触发fancyss重启！"

	iptables -nvL PREROUTING -t nat
	iptables -nvL OUTPUT -t nat
	iptables -nvL SHADOWSOCKS -t nat
	iptables -nvL SHADOWSOCKS_EXT -t nat
	iptables -nvL SHADOWSOCKS_GFW -t nat
	iptables -nvL SHADOWSOCKS_CHN -t nat
	iptables -nvL SHADOWSOCKS_GAM -t nat
	iptables -nvL SHADOWSOCKS_GLO -t nat
	iptables -nvL SHADOWSOCKS_SHU -t nat 2>/dev/null
}

apply_ss_by_nat() {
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
	if [ -n "$FSS_WAN_IF" ] && [ -d "/sys/class/net/$FSS_WAN_IF" ] && [ -s "$WAN_STATE" ] && [ "$(cat "$WAN_STATE")" = "$(fss_wan_signature)" ] && wan_services_ready; then
		check_internet || return 1
		apply_ss_by_nat
	else
		echo_date "活动 WAN 或代理/DNS 运行状态已变化，重新应用配置。"
		apply_ss
	fi
}

apply_saved_settings() {
	case "$scope" in *acl*)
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
		flush_iptables
		unset_lock
		;;
restart_chinadns_ng)
	start_chinadns_ng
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
	reload_smartdns_cache "$2"
	reload_status=$?
	unset_lock
	exit "${reload_status}"
	;;
reload_chinadns_cache)
	set_lock
	reload_chinadns_cache "$2" "$3"
	reload_status=$?
	unset_lock
	exit "${reload_status}"
	;;
esac
