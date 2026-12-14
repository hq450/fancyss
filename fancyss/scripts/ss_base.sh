#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

# 此脚本用以获取fancyss插件的所有数据 + 节点数据
# 同时可以存放一些公用的函数
# 其他脚本如果需要获取节点数据的，只需要引用本脚本即可！无需单独去拿插件数据
# 引用方法：source /koolshare/scripts/ss_base.sh

export KSROOT=/koolshare
source $KSROOT/scripts/base.sh
. "$KSROOT/scripts/ss_listeners.sh"
. "$KSROOT/scripts/ss_wan.sh"
source $KSROOT/scripts/ss_node_common.sh
FSS_SHUNT_LIB_LOADED=0
fss_require_shunt_lib() {
	[ "${FSS_SHUNT_LIB_LOADED}" = "1" ] && return 0
	[ -f "$KSROOT/scripts/ss_node_shunt.sh" ] || return 1
	. "$KSROOT/scripts/ss_node_shunt.sh"
	FSS_SHUNT_LIB_LOADED=1
}
[ "${FSS_BASE_SKIP_SHUNT_SOURCE:-0}" = "1" ] || fss_require_shunt_lib >/dev/null 2>&1 || true
NEW_PATH=$(echo $PATH|tr ':' '\n'|sed '/opt/d;/mmc/d'|awk '!a[$0]++'|tr '\n' ':'|sed '$ s/:$//')
export PATH=${NEW_PATH}
source helper.sh
eval $(dbus export ss | sed 's/export //' | sed 's/;export /\n/g;' | sed '/ssconf_.*$/d'|sed 's/^/export /' | tr '\n' ';')
export FSS_GLOBAL_BASIC_MODE="${ss_basic_mode}"
AIRPORT_DNS_ACTIVE="0"
AIRPORT_DNS_CURRENT_MATCHED="0"
AIRPORT_DNS_AIRPORT_IDENTITY=""
AIRPORT_DNS_AIRPORT_LABEL=""
AIRPORT_DNS_PREFERRED_PLAN=""
unset usb2jffs_time_hour
unset usb2jffs_week
unset usb2jffs_title
unset usb2jffs_day
unset usb2jffs_rsync
unset usb2jffs_sync
unset usb2jffs_inter_day
unset usb2jffs_inter_pre
unset usb2jffs_version
unset usb2jffs_mount_path
unset usb2jffs_inter_hour
unset usb2jffs_time_min
unset usb2jffs_inter_min
unset usb2jffs_backupfile_name
unset usb2jffs_backup_file
unset usb2jffs_mtd_jffs
unset usb2jffs_warn_2
unset DEVICENAME
unset DEVNAME
unset DEVPATH
unset DEVTYPE
unset INTERFACE
unset PRODUCT
unset USBPORT
unset SUBSYSTEM
unset SEQNUM
unset MAJOR
unset MINOR
unset SHLVL
unset TERM

. "$KSROOT/scripts/ss_log.sh"

get_runtime_proxy_mode() {
	local mode="${ss_basic_mode}"

	if [ "${ss_basic_mode}" = "7" ] && ! type fss_shunt_effective_mode >/dev/null 2>&1; then
		fss_require_shunt_lib >/dev/null 2>&1 || true
	fi
	if type fss_shunt_effective_mode >/dev/null 2>&1; then
		mode="$(fss_shunt_effective_mode 2>/dev/null)"
		[ -n "${mode}" ] || mode="${ss_basic_mode}"
	fi
	echo "${mode}"
}

get_type_name() {
	case "$1" in
	0) echo "SS" ;;
	1) echo "SSR" ;;
	3) echo "V2Ray" ;;
	4) echo "Xray" ;;
	5) echo "Trojan" ;;
	6) echo "NaïveProxy" ;;
	7) echo "TUIC" ;;
	8) echo "Hysteria2" ;;
	9) echo "AnyTLS" ;;
	10) echo "Chain" ;;
	*) echo "未知协议" ;;
	esac
}

get_fancyss_default_furl() {
	echo "http://www.google.com/generate_204"
}

get_fancyss_default_curl() {
	echo "http://connectivitycheck.platform.hicloud.com/generate_204"
}

. "$KSROOT/scripts/ss_pkg_meta.sh"

FSS_BASE_DNS_LIB_LOADED=0
fss_require_base_dns() {
	[ "${FSS_BASE_DNS_LIB_LOADED}" = "1" ] && return 0
	[ -f "$KSROOT/scripts/ss_base_dns.sh" ] || return 1
	. "$KSROOT/scripts/ss_base_dns.sh"
	FSS_BASE_DNS_LIB_LOADED=1
}

fss_base_load_current_node_env() {
	[ "${FSS_CURRENT_NODE_ENV_LOADED:-0}" = "1" ] && return 0
	local cur_node=""
	local base_1=""
	local base_2=""
	if [ "${ss_basic_mode}" = "7" ]; then
		fss_require_shunt_lib >/dev/null 2>&1 || true
	fi
	if [ "${ss_basic_mode}" = "7" ] && type fss_shunt_resolve_default_node_id >/dev/null 2>&1; then
		fss_shunt_resolve_default_node_id >/dev/null 2>&1 || true
		cur_node="${FSS_SHUNT_DEFAULT_NODE_ID_PICK}"
	elif [ "${ss_basic_mode}" = "7" ] && type fss_shunt_get_default_node_id >/dev/null 2>&1; then
		cur_node=$(fss_shunt_get_default_node_id)
	elif type fss_resolve_current_node_id >/dev/null 2>&1; then
		fss_resolve_current_node_id >/dev/null 2>&1 || true
		cur_node="${FSS_CURRENT_NODE_ID_RESULT}"
	else
		cur_node=$(fss_get_current_node_id)
	fi
	base_1="name type mode server port method password ss_obfs ss_obfs_host rss_protocol rss_protocol_param rss_obfs rss_obfs_param v2ray_uuid v2ray_alterid v2ray_security v2ray_network v2ray_headtype_tcp v2ray_headtype_kcp v2ray_headtype_quic v2ray_grpc_mode v2ray_grpc_authority v2ray_network_path v2ray_network_host v2ray_kcp_seed v2ray_network_security v2ray_network_security_ai v2ray_network_security_sni v2ray_mux_concurrency v2ray_json xray_uuid xray_encryption xray_flow xray_network xray_headtype_tcp xray_headtype_kcp xray_headtype_quic xray_grpc_mode xray_grpc_authority xray_xhttp_mode xray_xhttp_extra xray_fm xray_network_path xray_network_host xray_kcp_seed xray_network_security xray_network_security_ai xray_network_security_sni xray_pcs xray_vcn xray_svn xray_fingerprint xray_show xray_publickey xray_shortid xray_spiderx xray_prot xray_alterid xray_json tuic_json"
	base_2="v2ray_use_json v2ray_mux_enable v2ray_network_security_alpn_h3 v2ray_network_security_alpn_h2 v2ray_network_security_alpn_http xray_use_json xray_network_security_alpn_h3 xray_network_security_alpn_h2 xray_network_security_alpn_http trojan_ai trojan_alpn_h3 trojan_alpn_h2 trojan_alpn_http trojan_uuid trojan_sni trojan_pcs trojan_vcn trojan_tfo trojan_plugin trojan_obfs trojan_obfshost trojan_obfsuri naive_prot naive_server naive_port naive_user naive_pass hy2_server hy2_port hy2_hop_interval hy2_pass hy2_up hy2_dl hy2_obfs hy2_obfs_pass hy2_sni hy2_pcs hy2_vcn hy2_svn hy2_ai hy2_tfo hy2_cg hy2_fm anytls_server anytls_port anytls_pass anytls_sni anytls_ai anytls_no_reuse anytls_dial_timeout anytls_idle_check anytls_idle_timeout anytls_min_idle chain_relay_id chain_relay_identity chain_landing_id chain_landing_identity"
	fss_export_current_node_env "${cur_node}" ${base_1} ${base_2}
	ssconf_basic_node=${cur_node}
	export ss_basic_mode="${FSS_GLOBAL_BASIC_MODE}"
	if [ "$(fss_detect_storage_schema)" = "2" ];then
		ss_failover_s4_3=$(fss_get_failover_node_id)
		export ss_failover_s4_3
	fi
	FSS_CURRENT_NODE_ENV_LOADED=1
}

[ "${FSS_BASE_EAGER_NODE_ENV:-1}" = "1" ] && fss_base_load_current_node_env

fss_build_alpn_json_array() {
	local h3="${1:-}" h2="${2:-}" ht="${3:-}" out=""
	[ "${h3}" = "1" ] && out="\"h3\""
	[ "${h2}" = "1" ] && out="${out:+${out},}\"h2\""
	[ "${ht}" = "1" ] && out="${out:+${out},}\"http/1.1\""
	if [ -n "${out}" ]; then
		printf '[%s]' "${out}"
	else
		printf 'null'
	fi
}
# ------------------------------------------------
mangle=0

resolve_acl_udp_flag() {
	local udp_flag="$1"
	local proxy_mode="$2"
	if [ "${proxy_mode}" == "3" ];then
		echo "1"
		return
	fi
	if [ -z "${udp_flag}" ];then
		if [ "${ss_basic_udpall}" == "1" ];then
			udp_flag="1"
		else
			udp_flag="0"
		fi
	fi
	echo "${udp_flag}"
}

normalize_acl_default_mode_raw() {
	case "$1" in
	follow | "")
		echo "follow"
		;;
	0)
		echo "0"
		;;
	2)
		# default ACL rule only supports follow-current-mode or no-proxy
		echo "follow"
		;;
	1 | 3 | 5 | 6)
		# legacy default-rule proxy modes are normalized to follow-current-mode
		echo "follow"
		;;
	*)
		echo "follow"
		;;
	esac
}

resolve_acl_default_mode() {
	local has_custom_rules="$1"
	local raw_mode
	local current_mode

	current_mode="$(get_runtime_proxy_mode)"
	raw_mode=$(normalize_acl_default_mode_raw "${ss_acl_default_mode}")
	if [ "${has_custom_rules}" = "1" ];then
		if [ "${raw_mode}" = "follow" ];then
			echo "${current_mode}"
		else
			echo "${raw_mode}"
		fi
	else
		echo "${current_mode}"
	fi
}

is_legacy_acl_default_follow_profile() {
	[ "$(normalize_acl_default_mode_raw "${ss_acl_default_mode}")" = "follow" ] || return 1
	[ "${ss_acl_default_mode_format}" != "2" ]
}

resolve_acl_default_udp_raw() {
	if is_legacy_acl_default_follow_profile;then
		echo "0"
	else
		echo "${ss_acl_default_udp}"
	fi
}

resolve_acl_default_ports_raw() {
	if is_legacy_acl_default_follow_profile;then
		echo "22,80,443,8080,8443"
	else
		echo "${ss_acl_default_ports:-${ss_acl_default_port}}"
	fi
}

resolve_acl_ports() {
	local raw_ports="$1"
	local proxy_mode="$2"
	if [ -z "${raw_ports}" ];then
		case "${proxy_mode}" in
		0 | 3)
			raw_ports="all"
			;;
		1)
			raw_ports="80,443"
			;;
		*)
			raw_ports="22,80,443,8080,8443"
			;;
		esac
	fi
	if [ "${proxy_mode}" = "0" ] || [ "${proxy_mode}" = "3" ];then
		echo "all"
	else
		echo "${raw_ports}"
	fi
}

clear_acl_fields() {
	local suffix="$1" field key present
	for field in ip mac name port udp quic mode; do
		key=ss_acl_${field}${suffix}
		eval "present=\${$key+x}"
		[ "$present" = x ] || continue
		dbus remove "$key" || return 1
		unset "$key"
	done
	return 0
}

cleanup_acl_rule() {
	local acl="$1" field key value
	# A row may have been completed since the settings were loaded.
	for field in ip mode port; do
		key=ss_acl_${field}_${acl}
		eval "value=\${$key}"
		[ "$(dbus get "$key")" = "$value" ] || return 0
	done
	clear_acl_fields "_$acl"
}

get_acl_host_ip() {
	local acl_ip="$1"
	case "${acl_ip}" in
	*/*)
		echo "${acl_ip%/*}"
		;;
	*)
		echo "${acl_ip}"
		;;
	esac
}

acl_is_cidr_rule() {
	case "$1" in
	*/*)
		return 0
		;;
	*)
		return 1
		;;
	esac
}

is_valid_acl_mac() {
	[ "$1" != 00:00:00:00:00:00 ] && echo "$1" | grep -Eiq '^([0-9a-f]{2}:){5}[0-9a-f]{2}$'
}

normalize_acl_mac() {
	local acl_mac=$(echo "$1" | tr 'A-F' 'a-f')
	if is_valid_acl_mac "${acl_mac}"; then
		echo "${acl_mac}"
	fi
}

get_arp_mac_by_ip() {
	local host_ip="$(get_acl_host_ip "$1")" acl_mac
	acl_mac=$(arp -n 2>/dev/null | awk -v target="($host_ip)" '$2 == target {print $4; exit}')
	acl_mac=$(normalize_acl_mac "$acl_mac")
	if [ -z "$acl_mac" ]; then
		acl_mac=$(ip neigh show 2>/dev/null | awk -v target="$host_ip" '$1==target && $NF!="FAILED" && $NF!="INCOMPLETE" {for (i=1;i<NF;i++) if ($i=="lladdr") {print $(i+1); exit}}')
		acl_mac=$(normalize_acl_mac "$acl_mac")
	fi
	[ -n "$acl_mac" ] && printf '%s\n' "$acl_mac"
}

resolve_acl_mac() {
	local acl="$1" acl_ip acl_mac saved
	case "$acl" in ''|*[!0-9]*) return 1 ;; esac
	eval acl_ip=\$ss_acl_ip_${acl}
	[ -n "$acl_ip" ] && ! acl_is_cidr_rule "$acl_ip" || return 1
	eval acl_mac=\$ss_acl_mac_${acl}
	saved=$(normalize_acl_mac "$acl_mac")
	if [ -n "$saved" ]; then printf '%s\n' "$saved"; return 0; fi

	# Subshell callers may still hold a snapshot from before the first learn.
	[ "$(dbus get "ss_acl_ip_$acl")" = "$acl_ip" ] || return 1
	saved=$(normalize_acl_mac "$(dbus get "ss_acl_mac_$acl")")
	if [ -n "$saved" ]; then printf '%s\n' "$saved"; return 0; fi
	acl_mac=$(get_arp_mac_by_ip "$acl_ip") || return 1
	[ -n "$acl_mac" ] || return 1
	(
		umask 077
		exec 9>/var/lock/fancyss-acl-mac.lock
		flock -x 9 || exit 1
		[ "$(dbus get "ss_acl_ip_$acl")" = "$acl_ip" ] || exit 1
		saved=$(normalize_acl_mac "$(dbus get "ss_acl_mac_$acl")")
		if [ -z "$saved" ]; then
			dbus set "ss_acl_mac_$acl=$acl_mac" || exit 1
			saved=$acl_mac
		fi
		printf '%s\n' "$saved"
	)
}

is_valid_acl_source() {
	local acl_ip="$1"
	local host_ip="${acl_ip}"
	local prefix="32"
	local octet=""

	case "${acl_ip}" in
	*/*)
		host_ip="${acl_ip%/*}"
		prefix="${acl_ip##*/}"
		case "${prefix}" in
		''|*[!0-9]*)
			return 1
			;;
		esac
		[ "${prefix}" -ge 0 ] && [ "${prefix}" -le 32 ] || return 1
		;;
	esac

	echo "${host_ip}" | grep -Eq "^([0-9]{1,3}[.]){3}[0-9]{1,3}$" || return 1
	for octet in $(echo "${host_ip}" | tr '.' ' ')
	do
		[ "${octet}" -ge 0 ] && [ "${octet}" -le 255 ] || return 1
	done
	return 0
}

get_acl_ip_mark() {
	local acl_ip="$1"
	local host_ip="${acl_ip}"
	local prefix="32"
	local o1 o2 o3 o4
	local m1 m2 m3 m4
	local n1 n2 n3 n4
	local rem

	case "${acl_ip}" in
	*/*)
		host_ip="${acl_ip%/*}"
		prefix="${acl_ip##*/}"
		;;
	esac

	IFS='.' read -r o1 o2 o3 o4 <<EOF
${host_ip}
EOF

	rem=${prefix}
	for idx in 1 2 3 4
	do
		local mask_val=0
		if [ "${rem}" -ge 8 ];then
			mask_val=255
			rem=$((rem - 8))
		elif [ "${rem}" -gt 0 ];then
			mask_val=$((256 - (1 << (8 - rem))))
			rem=0
		fi
		eval m${idx}=${mask_val}
	done

	n1=$((o1 & m1))
	n2=$((o2 & m2))
	n3=$((o3 & m3))
	n4=$((o4 & m4))
	printf "0x%02x%02x%02x%02x/0x%02x%02x%02x%02x\n" "${n1}" "${n2}" "${n3}" "${n4}" "${m1}" "${m2}" "${m3}" "${m4}"
}

is_acl_rule_complete() {
	local acl="$1"
	local acl_ip=""
	local acl_mode=""
	local acl_port=""
	eval acl_ip=\$ss_acl_ip_${acl}
	eval acl_mode=\$ss_acl_mode_${acl}
	eval acl_port=\$ss_acl_port_${acl}

	if [ -z "${acl_ip}" -o -z "${acl_mode}" -o -z "${acl_port}" ];then
		return 1
	fi

	is_valid_acl_source "${acl_ip}" || return 1
	return 0
}

list_acl_rule_indexes() {
	dbus list ss_acl_mode_ | awk -F= '$1 ~ /^ss_acl_mode_[0-9]+$/ {sub(/^ss_acl_mode_/,"",$1); print $1}' | sort -n
}

get_acl_rule_indexes() {
	local acl valid=""
	for acl in $(list_acl_rule_indexes); do
		is_acl_rule_complete "$acl" && valid="${valid} ${acl}"
	done
	echo ${valid}
}

# Run only when applying the rules. Loading a status or diagnostic script
# must not delete incomplete rows or migrate stored settings.
prepare_acl_rules() {
	local acl acl_ip stored
	clear_acl_fields "" || return 1
	fss_cleanup_acl_default_port_keys >/dev/null 2>&1 || :
	for acl in $(list_acl_rule_indexes); do
		if ! is_acl_rule_complete "$acl"; then
			cleanup_acl_rule "$acl" || return 1
			continue
		fi
		resolve_acl_mac "$acl" >/dev/null && continue
		eval acl_ip=\$ss_acl_ip_${acl}
		stored=$(dbus get "ss_acl_mac_$acl")
		[ -n "$stored" ] && [ "$(dbus get "ss_acl_ip_$acl")" = "$acl_ip" ] || continue
		if acl_is_cidr_rule "$acl_ip" || ! is_valid_acl_mac "$stored"; then dbus remove "ss_acl_mac_$acl"; fi
	done
	return 0
}

if [ "${FSS_BASE_SKIP_ACL_INIT:-0}" != "1" ]; then
acl_nu=$(get_acl_rule_indexes)
if [ -n "${acl_nu}" ];then
	default_mode=$(resolve_acl_default_mode 1)
else
	default_mode=$(resolve_acl_default_mode 0)
fi
default_udp_flag=$(resolve_acl_udp_flag "$(resolve_acl_default_udp_raw)" "${default_mode}")
if [ "${default_mode}" != "0" -a "${default_udp_flag}" == "1" ];then
	mangle=1
fi

for acl in ${acl_nu}
do
	eval acl_mode=\$ss_acl_mode_${acl}
	eval acl_udp=\$ss_acl_udp_${acl}
	acl_udp=$(resolve_acl_udp_flag "${acl_udp}" "${acl_mode}")
	if [ "${acl_mode}" != "0" -a "${acl_udp}" == "1" ];then
		mangle=1
		break
	fi
done

# naive / ss tls obfs 节点不支持udp
if [ "${ss_basic_type}" == "6" ] || [ "${ss_basic_type}" == "0" -a "${ss_basic_ss_obfs}" == "tls" ];then
	mangle=0
fi

if [ "${ss_basic_type}" == "6" ];then
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ]; then
		ss_basic_password="${ss_basic_naive_pass}"
	else
		ss_basic_password=$(printf '%s' "${ss_basic_naive_pass}" | base64_decode)
	fi
	ss_basic_server=${ss_basic_naive_server}
elif [ "${ss_basic_type}" == "8" ];then
	ss_basic_server=${ss_basic_hy2_server}
elif [ "${ss_basic_type}" == "9" ];then
	ss_basic_password="${ss_basic_anytls_pass}"
	ss_basic_server=${ss_basic_anytls_server}
else
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ]; then
		:
	else
		ss_basic_password=$(echo ${ss_basic_password} | base64_decode)
	fi
fi

ss_basic_server_orig=${ss_basic_server}

[ -z "$(dbus get ss_basic_furl)" ] && ss_basic_furl="$(get_fancyss_default_furl)"
[ -z "$(dbus get ss_basic_curl)" ] && ss_basic_curl="$(get_fancyss_default_curl)"
fi

#----------------------------
number_test(){
	case $1 in
		''|*[!0-9]*)
			echo 1
			;;
		*) 
			echo 0
			;;
	esac
}

cmd() {
	echo_date "$@"
	env -i PATH=${PATH} "$@" >/dev/null 2>&1 &
}

run(){
	env -i PATH=${PATH} "$@"
}

fss_is_private_xray_host(){
	local h o1 o2 o3 o4
	h="$(printf '%s' "${1:-}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr 'A-Z' 'a-z' | sed 's/^\[//; s/\]$//; s/%.*$//; s/\.*$//')"
	[ -n "${h}" ] || return 1
	case "${h}" in
		::ffff:*.*)
			h="${h#::ffff:}"
			;;
	esac
	case "${h}" in
		*[!0-9.]*)
			;;
		*.*.*.*)
			IFS='.' read -r o1 o2 o3 o4 <<EOF
${h}
EOF
			case "${o1}|${o2}|${o3}|${o4}" in
				*.*|*"|"*|""|*"|"|*"||"*) ;;
			esac
			if [ -n "${o1}" ] && [ -n "${o2}" ] && [ -n "${o3}" ] && [ -n "${o4}" ] && \
			   [ "${o1}.${o2}.${o3}.${o4}" = "${h}" ] && \
			   [ "${o1}" -le 255 ] 2>/dev/null && [ "${o2}" -le 255 ] 2>/dev/null && \
			   [ "${o3}" -le 255 ] 2>/dev/null && [ "${o4}" -le 255 ] 2>/dev/null; then
				if [ "${o1}" -eq 127 ] || [ "${o1}" -eq 10 ] || \
				   { [ "${o1}" -eq 192 ] && [ "${o2}" -eq 168 ]; } || \
				   { [ "${o1}" -eq 169 ] && [ "${o2}" -eq 254 ]; } || \
				   { [ "${o1}" -eq 172 ] && [ "${o2}" -ge 16 ] && [ "${o2}" -le 31 ]; }; then
					return 0
				fi
				return 1
			fi
			;;
	esac
	case "${h}" in
		*:*)
			case "${h}" in
				::1|fc[0-9a-f][0-9a-f]:*|fd[0-9a-f][0-9a-f]:*|fe[89ab][0-9a-f]:*)
					return 0 ;;
			esac
			if printf '%s\n' "${h}" | grep -Eq '^(::0*1|(0+:){7}0*1)$'; then
				return 0
			fi
			return 1
			;;
		localhost|*.local|*.lan|*.home.arpa|*.internal|*.localhost)
			return 0 ;;
		*.*)
			return 1 ;;
		*)
			return 0 ;;
	esac
}

fss_xray_form_transport_issue(){
	local net="$1" kcp_h="$2" kcp_s="$3" flow="$4" sec="$5" ntype="${6:-}" srv="${7:-}" enc="${8:-}" ai="${9:-}"
	if [ "${ntype}" = "5" ]; then
		if [ "${ai}" = "1" ]; then
			echo "开启了已移除的跳过证书验证 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“跳过证书验证 (AllowInsecure)”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。"
			return 0
		fi
		return 1
	fi
	if [ "${ntype}" = "8" ]; then
		if [ "${ai}" = "1" ]; then
			echo "开启了已移除的允许不安全 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“允许不安全”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。"
			return 0
		fi
		return 1
	fi
	if [ "${sec}" = "xtls" ]; then
		echo "Xray-core 新版已移除旧版 XTLS 安全层（并非 fancyss 插件故障），请升级服务端配置并改用 TLS/REALITY + Vision。"
		return 0
	fi
	case "${flow}" in
		""|xtls-rprx-vision|xtls-rprx-vision-udp443) ;;
		*)
			echo "Xray-core 新版已移除旧版 VLESS 流控 ${flow}（并非 fancyss 插件故障），请升级服务端配置或改用 Vision 流控。"
			return 0 ;;
	esac
	case "${net}" in
		h2|h3|http)
			echo "Xray-core 新版已移除旧版 ${net} 传输协议（并非 fancyss 插件故障），请升级服务端改用 XHTTP / WS / gRPC。"
			return 0 ;;
		quic)
			echo "Xray-core 新版已移除旧版 QUIC 传输协议（并非 fancyss 插件故障），请升级服务端改用 XHTTP stream-one + HTTP/3。"
			return 0 ;;
		kcp)
			if [ -n "${kcp_s}" ] || [ "${kcp_h:-none}" != "none" ]; then
				echo "Xray-core 新版 mKCP 已弃用旧 seed/header 伪装参数（并非 fancyss 插件故障），请与服务端对齐 FinalMask 配置。"
				return 0
			fi ;;
	esac
	if [ "${ntype}" = "4" ] && [ "${net}" != "xdrive" ]; then
		case "${sec}" in
			""|none)
				case "${enc}" in
					""|none)
						if ! fss_is_private_xray_host "${srv}"; then
							echo "Xray-core 新版仅允许内网/本地地址使用明文 VLESS，已禁止公网地址使用无加密传输（未开启 TLS/REALITY 且未配置 VLESS 加密）。此为 Xray-core 上游安全策略，并非 fancyss 插件故障；请升级服务端开启 TLS/REALITY 或更换合规节点。"
							return 0
						fi ;;
				esac ;;
		esac
	fi
	if [ "${sec}" = "tls" ] && [ "${ai}" = "1" ] && [ "${net}" != "xdrive" ]; then
		echo "开启了已移除的跳过证书验证 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“跳过证书验证 (AllowInsecure)”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。"
		return 0
	fi
	return 1
}

fss_explain_xray_test_error(){
	local raw="$1"
	local low=""
	[ -n "${raw}" ] || return 1
	low="$(printf '%s' "${raw}" | tr 'A-Z' 'a-z')"
	case "${low}" in
		*"vless without tls"*)
			echo "原因：Xray-core 新版本已禁止公网明文 VLESS 节点（未开启 TLS/REALITY 且未配置 VLESS 加密）。这是 Xray-core 上游安全策略，并非 fancyss 插件故障；请升级服务器端开启 TLS/REALITY 或加密，或切换其它节点。"
			return 0 ;;
		*"trojan without tls"*)
			echo "原因：Xray-core 新版本已禁止公网明文 Trojan 节点（未开启 TLS）。这是 Xray-core 上游安全策略，并非 fancyss 插件故障；请升级服务器端开启 TLS，或切换其它节点。"
			return 0 ;;
		*"allowinsecure"*)
			echo "原因：Xray-core 新版本已于 2026-06-01 彻底移除不安全的 allowInsecure 参数。这是 Xray-core 上游变更，并非 fancyss 插件故障；请升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。"
			return 0 ;;
		*"http transport"*|*"quic transport"*)
			echo "原因：Xray-core 新版本已移除旧版 HTTP(h2)/QUIC 传输协议。这是 Xray-core 上游变更，并非 fancyss 插件故障；请升级服务器端改用 XHTTP / WS / gRPC。"
			return 0 ;;
		*"legacy xtls"*|*"flow for trojan"*)
			echo "原因：Xray-core 新版本已移除旧版 XTLS 或 Trojan Flow 参数。这是 Xray-core 上游变更，并非 fancyss 插件故障；请升级服务器端改用 TLS/REALITY + Vision。"
			return 0 ;;
		*"unknown cipher method"*)
			echo "原因：当前节点使用了 Xray-core 不支持的 Shadowsocks 加密方式。请修改节点加密方式或升级服务器端配置。"
			return 0 ;;
		*"xdrive transport"*)
			echo "原因：Xray-core 对 XDRIVE 传输有严格要求（需开启 VLESS Encryption 与 Mux，且不能配置 flow）。请按新版 Xray-core 规范修正 XDRIVE 配置。"
			return 0 ;;
		*"proxysettings"*|*"legacy reverse"*|*"global transport"*)
			echo "原因：自定义 JSON 中使用了 Xray-core 新版本已移除的旧版配置字段。请按新版 Xray-core 语法升级该 JSON 配置。"
			return 0 ;;
	esac
	return 1
}

fss_cfg_err_map_record_simple(){
	local node_id="$1"
	local raw_err="$2"
	local jq_bin="" xver="" rev="0" raw_b64="" cur_map="{}" new_map="" clean_err=""
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	[ -n "${node_id}" ] || return 0
	jq_bin="$(fss_pick_jq_bin 2>/dev/null)" || jq_bin="jq"
	[ -x "/koolshare/bin/xray" ] && xver=$(/koolshare/bin/xray version 2>/dev/null | awk 'NR==1{print $2; exit}')
	rev=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null | "${jq_bin}" -r '._rev // 0' 2>/dev/null)
	case "${rev}" in ''|*[!0-9]*) rev="0" ;; esac
	clean_err="$(printf '%s' "${raw_err}" | tr '\r\n\t' '   ' | sed 's/  */ /g; s/^ //; s/ $//' | cut -c1-160)"
	[ -n "${clean_err}" ] || clean_err="xray rejected node config"
	raw_b64="$(dbus get fss_data_cfg_err_map 2>/dev/null)"
	if [ -n "${raw_b64}" ]; then
		cur_map="$(fss_b64_decode "${raw_b64}" 2>/dev/null | "${jq_bin}" -c 'if type=="object" then . else {} end' 2>/dev/null)" || cur_map="{}"
	fi
	[ -n "${cur_map}" ] || cur_map="{}"
	new_map="$(printf '%s' "${cur_map}" | "${jq_bin}" -c \
		--arg id "${node_id}" \
		--arg err "${clean_err}" \
		--arg xver "${xver}" \
		--argjson rev "${rev}" \
		'.[$id] = {"err": $err, "xver": $xver, "rev": $rev}' 2>/dev/null)" || return 1
	dbus set fss_data_cfg_err_map="$(fss_b64_encode "${new_map}")" >/dev/null 2>&1 || true
	[ -n "${xver}" ] && dbus set fss_data_xray_ver="${xver}" >/dev/null 2>&1 || true
}

# Add opaque provider objects after the generated defaults have been stripped of nulls.
fss_hy2_normalize_port_spec(){
	printf '%s' "$1" | tr -d ' \t\r\n' | tr '/:' ',-'
}

fss_hy2_first_port(){
	local spec first
	spec=$(fss_hy2_normalize_port_spec "$1")
	first=${spec%%,*}
	first=${first%%-*}
	printf '%s\n' "${first}"
}

fss_xray_apply_hy2_finalmask(){
	local file="$1" fm="$2" tmp="${1}.hy2fm.$$"
	[ -n "$fm" ] || return 0
	if (umask 077; run jq -e --arg fm "$fm" '
		def obj: fromjson | if type == "object" then . else error("expected JSON object") end;
		def merge_udp($base; $over):
			if ($over | type) != "array" then error("finalmask.udp must be array")
			elif ($over | length) == 0 then []
			elif ($over | length) == 1 and (($over[0].type // "") != "") and (($base | any(.type == $over[0].type))) then
				$base | map(if .type == $over[0].type then $over[0] else . end)
			else
				([$base[] | select((.type // "") as $t | ($over | any(.type == $t)) | not)] + $over)
			end;
		def merge_fm($over):
			(.streamSettings.finalmask // {}) as $base
			| ($base | with_entries(select(.key != "quicParams" and .key != "udp"))) as $base_other
			| ($over | with_entries(select(.key != "quicParams" and .key != "udp"))) as $over_other
			| (($base_other + $over_other) | with_entries(select(.value != null))) as $merged_other
			| (if ($over | has("quicParams")) then
				if $over.quicParams == null then {}
				elif ($over.quicParams | type) != "object" then error("finalmask.quicParams must be object")
				else (($base.quicParams // {}) + $over.quicParams) | with_entries(select(.value != null))
				end
			  else ($base.quicParams // {}) end) as $merged_qp
			| (if ($over | has("udp")) then
				if $over.udp == null then []
				else merge_udp($base.udp // []; $over.udp)
				end
			  else ($base.udp // []) end) as $raw_udp
			| ([$raw_udp[] | select((.type // "") != "udphop")] + [$raw_udp[] | select((.type // "") == "udphop")]) as $merged_udp
			| ($merged_other
				+ (if ($merged_udp | length) > 0 then {udp: $merged_udp} else {} end)
				+ (if ($merged_qp | length) > 0 then {quicParams: $merged_qp} else {} end)
			  ) as $final
			| if ($final | length) > 0 then .streamSettings.finalmask = $final else del(.streamSettings.finalmask) end;
		($fm | obj) as $over
		| if has("outbounds") then .outbounds[0] |= merge_fm($over) else merge_fm($over) end
	' "$file" > "$tmp") && mv -f "$tmp" "$file"; then return 0; fi
	rm -f "$tmp"; return 1
}

fss_xray_apply_form_objects(){
	local file="$1" extra="$2" fm="$3" tmp="${1}.form.$$"
	[ -n "$extra$fm" ] || return 0
	if (umask 077; run jq -e --arg extra "$extra" --arg fm "$fm" '
		def obj: fromjson | if type == "object" then . else error("expected JSON object") end;
		def apply_options:
			if .streamSettings.network == "xhttp" and $extra != "" then .streamSettings.xhttpSettings.extra = ($extra | obj) else . end
			| if $fm != "" then .streamSettings.finalmask = ($fm | obj) else . end;
		if has("outbounds") then .outbounds[0] |= apply_options else apply_options end
	' "$file" > "$tmp") && mv -f "$tmp" "$file"; then return 0; fi
	rm -f "$tmp"; return 1
}

fss_xray_update_runtime_config(){
	local config_file="$1"
	local temp_file="${config_file}.xray-compat.$$"
	if (umask 077; run jq '
		def update_hysteria:
			.streamSettings.finalmask.quicParams.udpHop? as $hop
			| if $hop == null then . else del(.streamSettings.finalmask.quicParams.udpHop) end
			| ($hop.ports // "" | tostring) as $ports
			| if $ports == "" then . else
				if (.settings.port // 0) == 0 then
					.settings.port = ($ports | split(",")[0] | split("-")[0] | tonumber)
				else . end
				| if (.streamSettings.finalmask.udp // [] | any(.type == "udphop")) then . else
					.streamSettings.finalmask.udp = ((.streamSettings.finalmask.udp // []) + [{
						type: "udphop",
						settings: {mode: "intervalLocal,intervalRemote", remotePorts: $ports, interval: ($hop.interval // 30)}
					}])
				  end
			  end
			| if ((.streamSettings.finalmask.udp // []) | type == "array" and length > 1) then
				.streamSettings.finalmask.udp |= ([.[] | select((.type // "") != "udphop")] + [.[] | select((.type // "") == "udphop")])
			  else . end;
		.outbounds |= map(
			if .protocol == "shadowsocks" then
				del(.settings.uot, .settings.uotVersion, .settings.servers[]?.uot, .settings.servers[]?.uotVersion)
			elif .protocol == "hysteria" then update_hysteria
			else . end
		)
	' "${config_file}" >"${temp_file}") && mv -f "${temp_file}" "${config_file}"; then
		return 0
	fi
	rm -f "${temp_file}"
	return 1
}

# Build Naïve's client JSON from decoded credentials. Keep secrets out of command-line arguments.
fss_naive_client_config(){
	local scheme="$1" host="$2" port="${3:-443}" user="$4" password="$5" listen="$6"
	case "$scheme" in https|quic) ;; *) return 1 ;; esac
	case "$port" in ""|*[!0-9]*) return 1 ;; esac
	[ "$port" -ge 1 ] && [ "$port" -le 65535 ] || return 1
	case "$host" in ""|*[@/?#]*|*[[:space:]]*) return 1 ;; \[*\]) ;; *:*) host="[$host]" ;; esac
	# RFC 7617 reserves the first colon for the user/password boundary.
	case "$user" in *:*|*[[:cntrl:]]*) return 1 ;; esac
	case "$password" in *[[:cntrl:]]*) return 1 ;; esac
	printf '%s\000%s' "$user" "$password" | run jq -Rsc \
		--arg scheme "$scheme" --arg server "$host:$port" --arg listen "$listen" '
		split("\u0000") as $auth
		| {listen:$listen, proxy:($scheme + "://" + ($auth[0]|@uri) + ":" + ($auth[1]|@uri) + "@" + $server)}
	'
}

fss_tuic_client_uses_legacy_config(){
	case "$(run /koolshare/bin/tuic-client --version 2>/dev/null)" in
	"tuic-client 1."*) return 0 ;;
	esac
	return 1
}

# BoringSSL on the router needs the firmware CA bundle when using Quiche.
fss_tuic_quiche_ca_file(){
	local bundle=/etc/ssl/certs/ca-certificates.crt
	[ -s "$bundle" ] && [ -r "$bundle" ] || return 1
	run jq -e '.backend.mode == "quiche"' "$1" >/dev/null 2>&1 || return 1
	printf '%s' "$bundle"
}

fss_build_tuic_runtime_json(){
	run jq -ce --arg listen "$1" --arg ip "$2" --arg config_mode "$3" --arg log_level "$4" '
		select(type == "object" and ((.server // .relay.server) | type == "string" and length > 0))
		| if $config_mode == "legacy" then
			if .relay == null or has("server") or has("backend") or has("tls") then
				error("TUIC native JSON, backend and tls sections require tuic-client 2.x")
			else {relay,log_level} | with_entries(select(.value != null)) end
		  elif has("relay") then
			# Legacy nodes may include unrelated top-level metadata. Keep the 2.x
			# connection overrides when both formats are present.
			with_entries(select(.key as $key |
				["relay","server","uuid","password","ip","ipstack_prefer","udp_relay_mode","zero_rtt_handshake",
				 "timeout","heartbeat","gc_interval","gc_lifetime","proxy","reconnect","reconnect_initial_backoff",
				 "reconnect_max_backoff","tls","backend","log_level"] | index($key) != null))
		  else . end
		| if has("relay") then
			.relay |= del(.startup_mode,.lazy)
			| if .relay.skip_cert_verify == "true" then .relay.skip_cert_verify = true
			  elif .relay.skip_cert_verify == "false" then .relay.skip_cert_verify = false else . end
		  else . end
		| if .relay.ip? == "" then del(.relay.ip) else . end
		| if .ip? == "" then del(.ip) else . end
		| if (.ip // .relay.ip // "") == "" and $ip != "" then
			if has("server") then .ip = $ip else .relay.ip = $ip end
		  else . end
		| .local = {server:$listen}
		| if $log_level != "" then .log_level = $log_level else . end
		| if $config_mode == "legacy" then .relay.startup_mode = "eager" else .lazy = false end
	'
}

run_loud(){
	echo_date "$@"
	"$@"
}

run_bg(){
	env -i PATH=${PATH} "$@" >/dev/null 2>&1 &
}

__timeout_init() {
	# Determine best available timeout implementation:
	# 1) system timeout (GNU/coreutils or BusyBox applet)
	# 2) busybox timeout applet (no symlink)
	# 3) shell fallback (sleep + kill + wait)
	__TIMEOUT_CMD=""
	__TIMEOUT_STYLE=""

	if command -v timeout >/dev/null 2>&1; then
		__TIMEOUT_CMD="timeout"
	elif command -v busybox >/dev/null 2>&1; then
		# Some firmwares ship timeout applet without /bin/timeout symlink
		if busybox timeout --help >/dev/null 2>&1; then
			__TIMEOUT_CMD="busybox timeout"
		fi
	fi

	if [ -n "${__TIMEOUT_CMD}" ]; then
		# Prefer GNU/coreutils style: timeout DURATION CMD...
		# BusyBox uses: timeout -t SECONDS [CMD...]
		if env -i PATH=${PATH} ${__TIMEOUT_CMD} --help 2>&1 | grep -q -- "-t SECS"; then
			# Some BusyBox timeout returns 0 even on timeout; avoid it to keep 124 semantics.
			env -i PATH=${PATH} ${__TIMEOUT_CMD} -t 1 sh -c "sleep 2" >/dev/null 2>&1
			if [ "$?" = "124" ]; then
				__TIMEOUT_STYLE="bb"
			else
				__TIMEOUT_CMD=""
				__TIMEOUT_STYLE=""
			fi
		elif env -i PATH=${PATH} ${__TIMEOUT_CMD} 1 sh -c ":" >/dev/null 2>&1; then
			__TIMEOUT_STYLE="gnu"
		else
			__TIMEOUT_CMD=""
			__TIMEOUT_STYLE=""
		fi
	fi
}

__timeout_run() {
	# Usage: __timeout_run <seconds> <cmd...>
	# Returns 124 on timeout (GNU timeout convention).
	local _t="$1"
	shift

	[ -z "${1}" ] && return 127

	if [ -z "${__TIMEOUT_STYLE}" -a -z "${__TIMEOUT_CMD}" ]; then
		__timeout_init
	fi

	if [ -n "${__TIMEOUT_CMD}" -a "${__TIMEOUT_STYLE}" = "gnu" ]; then
		env -i PATH=${PATH} ${__TIMEOUT_CMD} "${_t}" "$@"
		return $?
	elif [ -n "${__TIMEOUT_CMD}" -a "${__TIMEOUT_STYLE}" = "bb" ]; then
		env -i PATH=${PATH} ${__TIMEOUT_CMD} -t "${_t}" "$@"
		return $?
	fi

	# Shell fallback: run command in background, kill it if still running after _t seconds.
	# Avoid setsid on BusyBox as it can detach and make wait() return immediately.
	local _cmd_pid _timer_pid _rc _timer_rc _kill_target _flag
	env -i PATH=${PATH} "$@" &
	_cmd_pid=$!
	_kill_target="${_cmd_pid}"
	_flag="/tmp/.timeout_${$}_${_cmd_pid}"

	(
		sleep "${_t}"
		if kill -0 "${_cmd_pid}" >/dev/null 2>&1; then
			echo 1 > "${_flag}"
			kill -TERM ${_kill_target} >/dev/null 2>&1
			sleep 1
			kill -KILL ${_kill_target} >/dev/null 2>&1
			exit 124
		fi
		exit 0
	) &
	_timer_pid=$!

	wait "${_cmd_pid}"
	_rc=$?

	# If timeout fired, honor it.
	if [ -f "${_flag}" ]; then
		rm -f "${_flag}"
		wait "${_timer_pid}" >/dev/null 2>&1
		return 124
	fi

	# Stop timer early if command finished before timeout.
	if kill -0 "${_timer_pid}" >/dev/null 2>&1; then
		kill "${_timer_pid}" >/dev/null 2>&1
	fi
	wait "${_timer_pid}" >/dev/null 2>&1
	_timer_rc=$?

	[ "${_timer_rc}" = "124" ] && return 124
	return "${_rc}"
}

run5(){
	__timeout_run 5 "$@"
}

run2(){
	__timeout_run 2 "$@"
}

__valid_ip() {
	# 验证是否为ipv4或者ipv6地址，是则正确返回，不是返回空值
	local format_4=$(echo "$1" | grep -Eo "([0-9]{1,3}[\.]){3}[0-9]{1,3}$")
	local format_6=$(echo "$1" | grep -Eo '^\s*((([0-9A-Fa-f]{1,4}:){7}([0-9A-Fa-f]{1,4}|:))|(([0-9A-Fa-f]{1,4}:){6}(:[0-9A-Fa-f]{1,4}|((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3})|:))|(([0-9A-Fa-f]{1,4}:){5}(((:[0-9A-Fa-f]{1,4}){1,2})|:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3})|:))|(([0-9A-Fa-f]{1,4}:){4}(((:[0-9A-Fa-f]{1,4}){1,3})|((:[0-9A-Fa-f]{1,4})?:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){3}(((:[0-9A-Fa-f]{1,4}){1,4})|((:[0-9A-Fa-f]{1,4}){0,2}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){2}(((:[0-9A-Fa-f]{1,4}){1,5})|((:[0-9A-Fa-f]{1,4}){0,3}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){1}(((:[0-9A-Fa-f]{1,4}){1,6})|((:[0-9A-Fa-f]{1,4}){0,4}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(:(((:[0-9A-Fa-f]{1,4}){1,7})|((:[0-9A-Fa-f]{1,4}){0,5}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:)))(%.+)?\s*')
	if [ -n "${format_4}" -a -z "${format_6}" ]; then
		echo "${format_4}"
		return 0
	elif [ -z "${format_4}" -a -n "${format_6}" ]; then
		echo "$format_6"
		return 0
	else
		echo ""
		return 1
	fi
}

__valid_ip_silent() {
	# 验证是否为ipv4或者ipv6地址，是则正确返回，不是返回空值
	local format_4=$(echo "$1" | grep -Eo "([0-9]{1,3}[\.]){3}[0-9]{1,3}$")
	local format_6=$(echo "$1" | grep -Eo '^\s*((([0-9A-Fa-f]{1,4}:){7}([0-9A-Fa-f]{1,4}|:))|(([0-9A-Fa-f]{1,4}:){6}(:[0-9A-Fa-f]{1,4}|((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3})|:))|(([0-9A-Fa-f]{1,4}:){5}(((:[0-9A-Fa-f]{1,4}){1,2})|:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3})|:))|(([0-9A-Fa-f]{1,4}:){4}(((:[0-9A-Fa-f]{1,4}){1,3})|((:[0-9A-Fa-f]{1,4})?:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){3}(((:[0-9A-Fa-f]{1,4}){1,4})|((:[0-9A-Fa-f]{1,4}){0,2}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){2}(((:[0-9A-Fa-f]{1,4}){1,5})|((:[0-9A-Fa-f]{1,4}){0,3}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){1}(((:[0-9A-Fa-f]{1,4}){1,6})|((:[0-9A-Fa-f]{1,4}){0,4}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(:(((:[0-9A-Fa-f]{1,4}){1,7})|((:[0-9A-Fa-f]{1,4}){0,5}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:)))(%.+)?\s*')
	if [ -n "${format_4}" -a -z "${format_6}" ]; then
		return 0
	elif [ -z "${format_4}" -a -n "${format_6}" ]; then
		return 0
	else
		return 1
	fi
}

__valid_ip46() {
	# 验证是否为ipv4或者ipv6地址，ipv4返回0，ipv6返回1
	local format_4=$(echo "$1" | grep -Eo "([0-9]{1,3}[\.]){3}[0-9]{1,3}$")
	local format_6=$(echo "$1" | grep -Eo '^\s*((([0-9A-Fa-f]{1,4}:){7}([0-9A-Fa-f]{1,4}|:))|(([0-9A-Fa-f]{1,4}:){6}(:[0-9A-Fa-f]{1,4}|((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3})|:))|(([0-9A-Fa-f]{1,4}:){5}(((:[0-9A-Fa-f]{1,4}){1,2})|:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3})|:))|(([0-9A-Fa-f]{1,4}:){4}(((:[0-9A-Fa-f]{1,4}){1,3})|((:[0-9A-Fa-f]{1,4})?:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){3}(((:[0-9A-Fa-f]{1,4}){1,4})|((:[0-9A-Fa-f]{1,4}){0,2}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){2}(((:[0-9A-Fa-f]{1,4}){1,5})|((:[0-9A-Fa-f]{1,4}){0,3}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(([0-9A-Fa-f]{1,4}:){1}(((:[0-9A-Fa-f]{1,4}){1,6})|((:[0-9A-Fa-f]{1,4}){0,4}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:))|(:(((:[0-9A-Fa-f]{1,4}){1,7})|((:[0-9A-Fa-f]{1,4}){0,5}:((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}))|:)))(%.+)?\s*')
	if [ -n "${format_4}" -a -z "${format_6}" ]; then
		return 0
	elif [ -z "${format_4}" -a -n "${format_6}" ]; then
		return 1
	else
		return 2
	fi
}

__valid_port() {
	local port=$1
	if [ $(number_test ${port}) != "0" ];then
		echo ""
		return 1
	fi

	if [ ${port} -gt "1" -a ${port} -lt "65535" ];then
		echo "${port}"
		return 0
	else
		echo ""
		return 1
	fi
}

close_in_five() {
	# 5秒关闭功能是为了让用户注意到关闭过程，从而及时得知错误信息
	# 插件在运行过程中不能使用此功能，不然插件被关闭了，无法进行故障转移功能
	# 在某些条件无法达成时使用5s关闭功能，比如系统配置为中继模式，jffs2_scripts未开启
	# 节点挂掉等其它情况，不建议使用，不然影响故障转移功能
	local flag=$1
	[ "$ACTION" != failover ] || flag=flag
	echo_date "插件将在5秒后自动关闭！！"
	local i=5
	while [ $i -ge 0 ]; do
		sleep 1
		echo_date $i
		let i--
	done
	if [ -z "${flag}" ];then
		# 彻底关闭插件
		dbus set ss_basic_enable="0"
		ss_basic_status=1
		disable_ss >/dev/null
		echo_date "科学上网插件已完全关闭！！"
	else
		# 关闭插件，但是开关保留开启，状态检测保持开启
		ss_basic_status=1
		disable_ss ${flag} >/dev/null
		# set ss_basic_wait=1，because ss_status.sh need to show something else
		dbus set ss_basic_wait=1
		# set ss_basic_status=1，because some scripts still running in background
		dbus set ss_basic_status=1
		if [ "$ss_failover_enable" == "1" ]; then
			echo "=========================================== start/restart ==========================================" >>/tmp/upload/ssf_status.txt
			echo "=========================================== start/restart ==========================================" >>/tmp/upload/ssc_status.txt
			run start-stop-daemon -S -q -b -x /koolshare/scripts/ss_status_main.sh
		fi
		echo_date "科学上网插件已关闭！！"
	fi
	echo_date "======================= 梅林固件 - 【科学上网】 ========================"
	unset_lock
	exit "${2:-0}"
}

detect_running_status(){
	# detect process by binary name and PIDFILE content
	local BINNAME=$1
	local PIDFILE=$2
	local FORCE=$3
	[ "${ss_basic_noruncheck}" == "1" -a -z "${FORCE}" ] && return
	local PID1
	local PID2
	local i=40
	if [ -n "${PIDFILE}" ];then
		until [ -n "${PID1}" -a -n "${PID2}" -a -n $(echo ${PID1} | grep -Eow ${PID2} 2>/dev/null) ]; do
			usleep 250000
			i=$(($i - 1))
			PID1=$(pidof ${BINNAME})
			PID2=$(cat ${PIDFILE})
			if [ "$i" -lt 1 ]; then
				echo_date "$1进程启动失败！请检查你的配置！"
				#return 1
				close_in_five flag
			fi
		done
		echo_date "$1启动成功！pid：${PID2}"
	else
		until [ -n "${PID1}" ]; do
			usleep 250000
			i=$(($i - 1))
			PID1=$(pidof ${BINNAME})
			if [ "$i" -lt 1 ]; then
				echo_date "$1进程启动失败，请检查你的配置！"
				#return 1
				close_in_five flag
			fi
		done
		echo_date "$1启动成功，pid：${PID1}"
	fi
}

detect_running_status2(){
	# detect process by binary name and key word
	local BINNAME=$1
	local KEY=$2
	local SLIENT=$3
	local FORCE=$4
	[ "${ss_basic_noruncheck}" == "1" -a -z "${FORCE}" ] && return
	local i=100
	local DPID
 	until [ -n "${DPID}" ]; do
 		# wait for 0.1s
		usleep 100000
		i=$(($i - 1))
		DPID=$(ps -w | grep "${BINNAME}" | grep -v "grep" | grep "${KEY}" | awk '{print $1}')
		if [ "$i" -lt 1 ]; then
			echo_date "$1进程启动失败，请检查你的配置！"
			#return 1
			close_in_five flag
		fi
	done
	if [ -z "${SLIENT}" ];then
		echo_date "$1启动成功，pid：${DPID}"
	fi
}

detect_running_status3(){
	local bin="$1" ports="$2" verbose="$3" force="$4" protocol="${5:-any}" pid port name i=50
	[ "${ss_basic_noruncheck}" != 1 ] || [ -n "$force" ] || return 0
	while [ "$i" -gt 0 ]; do
		pid=$(fss_named_listener "$protocol" "$ports" "$bin") && {
			[ "$verbose" != 1 ] || echo_date "${bin}启动成功，pid：$pid"
			return 0
		}
		usleep 100000
		i=$((i-1))
	done
	echo_date "$bin 未监听预期端口 $ports，请检查配置及端口占用。"
	fss_listener_owners "$protocol" "$ports" all | while read -r port pid; do
		IFS= read -r name 2>/dev/null <"/proc/$pid/comm" || continue
		echo_date "端口 $port 的监听者：$name（pid $pid）。"
	done
	close_in_five flag
	return 1
}

get_rand_port(){
	get_avail_ports 1 "$@" | sed -n '1p'
}

get_avail_ports(){
	local need="$1"
	local tmp_dir=""
	local used_file="${tmp_dir}/used.txt"
	local extra_file=""
	local tmp_seed=""
	local tmp_try=0
	local ret=0

	printf '%s' "${need}" | grep -Eq '^[0-9]+$' || need=1
	[ "${need}" -gt 0 ] || need=1
	tmp_seed=$(date +%s 2>/dev/null)
	[ -n "${tmp_seed}" ] || tmp_seed="0"
	while [ "${tmp_try}" -lt 128 ]
	do
		tmp_dir="/tmp/fss_ports.${tmp_seed}.$$.$tmp_try"
		if mkdir "${tmp_dir}" 2>/dev/null; then
			break
		fi
		tmp_try=$((tmp_try + 1))
	done
	[ -n "${tmp_dir}" ] && [ -d "${tmp_dir}" ] || return 1
	used_file="${tmp_dir}/used.txt"
	: > "${used_file}"

	# `-nlp` 只能看到监听端口，测速时大量已建立/TIME_WAIT 的本地端口也会占用 bind。
	netstat -an 2>/dev/null | awk '
		/^(tcp|udp|raw)/ {
			n = split($4, parts, ":")
			port = parts[n]
			if (port ~ /^[0-9]+$/) {
				print port
			}
		}
	' > "${used_file}"
	shift
	for extra_file in "$@"
	do
		[ -f "${extra_file}" ] || continue
		cat "${extra_file}" >> "${used_file}"
	done
	awk -v need="${need}" -v seed="${tmp_seed}" '
		/^[0-9]+$/ {
			used[$1] = 1
			next
		}
		END {
			min = 12000
			max = 31999
			range = max - min + 1
			if (need < 1) {
				need = 1
			}
			srand(seed + 0)
			start = int(rand() * range)
			count = 0
			for (offset = 0; offset < range && count < need; offset++) {
				port = min + ((start + offset) % range)
				if (!(port in used)) {
					print port
					used[port] = 1
					count++
				}
			}
			if (count < need) {
				exit 1
			}
		}
	' "${used_file}"
	ret=$?
	rm -rf "${tmp_dir}"
	return "${ret}"
}

kill_used_port(){
	# ports will be used in fancyss
	local ports="3333 3334 23456 7913 1051 1052 2051 2052 2055 2056 1091 1092 1093"
	local relay_port
	local relay_port_base="${SMARTDNS_RELAY_PORT_BASE}"
	local relay_port_max="${SMARTDNS_RELAY_PORT_MAX}"
	printf '%s' "${relay_port_base}" | grep -Eq '^[0-9]+$' || relay_port_base=1055
	printf '%s' "${relay_port_max}" | grep -Eq '^[0-9]+$' || relay_port_max=1070
	relay_port=${relay_port_base}
	while [ "${relay_port}" -le "${relay_port_max}" ]
	do
		ports="${ports} ${relay_port}"
		relay_port=$((relay_port + 1))
	done
	fss_cleanup_listener_ports "$ports"
}

fss_cleanup_listener_ports() {
	local owners port pid name
	owners=$(fss_listener_owners any "$1" all) || return 0
	while read -r port pid; do
		IFS= read -r name <"/proc/$pid/comm" || continue
		if [ "${FSS_SKIP_XRAY_PORT_CLEANUP}" = 1 ] && [ "$name" = xray ]; then
			echo_date "[hot-reload] 端口 $port 由 xray 占用，保留进程 $pid。"
			continue
		fi
		# Recheck ownership immediately before acting on the saved PID.
		fss_listener_owners any "$port" "$pid" >/dev/null || continue
		if ! fss_plugin_listener_process "$pid" "$name"; then
			echo_date "端口 $port 由 $name（pid $pid）占用，保留该进程。"
			continue
		fi
		echo_date "关闭残留的 fancyss 进程 $name（pid $pid），释放端口 $port。"
		kill -9 "$pid" 2>/dev/null || :
	done <<-OWNERS
	$owners
	OWNERS
}

set_default() {
	local var_name="$1"
	local default_value="$2"
	
	# 使用间接变量引用获取变量的值
	eval "current_value=\$$var_name"
	
	# 如果该变量为空，则赋值并更新 dbus
	if [ -z "$current_value" ]; then
		eval "$var_name=\$default_value"
		dbus set "$var_name=$default_value"
	fi
}

# Static entries share black_list with the resolver's learned addresses.
fss_blacklist_ipv4_entries() {
	if [ "${ss_basic_mode}" != "6" ]; then
		printf '%s\n' 149.154.0.0/16 91.108.4.0/22 91.108.56.0/24 109.239.140.0/24 67.198.55.0/24
	fi
	if [ -n "${ss_wan_black_ip}" ]; then
		fss_b64_decode "${ss_wan_black_ip}" | sed '/#/d'
	fi
}

fss_write_black_domains() {
	local shunt_proxy_file="$1"
	printf '%s\n' ip.sb api.skk.moe ip.skk.moe ipinfo.io ip-api.com us.ip111.cn || return 1
	if [ "${ss_basic_proxy_newb}" = "1" ]; then
		printf '%s\n' bing.com || return 1
	fi
	if [ -n "${shunt_proxy_file}" ] && [ -s "${shunt_proxy_file}" ]; then
		cat "${shunt_proxy_file}" || return 1
	fi
	if [ -n "${ss_wan_black_domain}" ]; then
		fss_b64_decode "${ss_wan_black_domain}" | awk '
			{
				gsub(/\r/, "")
				sub(/#.*/, "")
				for (i = 1; i <= NF; i++) {
					domain = tolower($i)
					gsub(/^[*.]+/, "", domain)
					if (domain ~ /^[a-z0-9._-]+(\.[a-z0-9._-]+)+$/ && !seen[domain]++) {
						print domain
					}
				}
			}
		'
	fi
}
