#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

# 此脚本用以获取fancyss插件的所有数据 + 节点数据
# 同时可以存放一些公用的函数
# 其他脚本如果需要获取节点数据的，只需要引用本脚本即可！无需单独去拿插件数据
# 引用方法：source /koolshare/scripts/ss_base.sh

export KSROOT=/koolshare
source $KSROOT/scripts/base.sh
. "$KSROOT/scripts/ss_common_util.sh"
. "$KSROOT/scripts/ss_listeners.sh"
. "$KSROOT/scripts/ss_wan.sh"
source $KSROOT/scripts/ss_node_common.sh
NEW_PATH=$(printf '%s\n' "$PATH" | awk -F: '{out=""; for(i=1;i<=NF;i++){if($i!="" && $i !~ /opt|mmc/ && !a[$i]++){out=(out==""?$i:out":"$i)}} print out}')
export PATH=${NEW_PATH}
source helper.sh
eval "$(dbus export ss | awk '
	{
		if (NR == 1) sub(/^export /, "")
		n = split($0, parts, ";export ")
		for (i = 1; i <= n; i++) {
			sub(/;+$/, "", parts[i])
			if (parts[i] != "" && parts[i] !~ /^ssconf_/) printf "export %s\n", parts[i]
		}
	}
')"
export FSS_GLOBAL_BASIC_MODE="${ss_basic_mode}"
AIRPORT_DNS_ACTIVE="0"
AIRPORT_DNS_CURRENT_MATCHED="0"
AIRPORT_DNS_AIRPORT_IDENTITY=""
AIRPORT_DNS_AIRPORT_LABEL=""
AIRPORT_DNS_PREFERRED_PLAN=""
unset usb2jffs_time_hour usb2jffs_week usb2jffs_title usb2jffs_day usb2jffs_rsync usb2jffs_sync \
	usb2jffs_inter_day usb2jffs_inter_pre usb2jffs_version usb2jffs_mount_path usb2jffs_inter_hour \
	usb2jffs_time_min usb2jffs_inter_min usb2jffs_backupfile_name usb2jffs_backup_file usb2jffs_mtd_jffs \
	usb2jffs_warn_2 DEVICENAME DEVNAME DEVPATH DEVTYPE INTERFACE PRODUCT USBPORT SUBSYSTEM SEQNUM MAJOR MINOR SHLVL TERM

. "$KSROOT/scripts/ss_log.sh"

get_runtime_proxy_mode() {
	echo "${ss_basic_mode}"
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
	if type fss_resolve_current_node_id >/dev/null 2>&1; then
		fss_resolve_current_node_id >/dev/null 2>&1 || true
		cur_node="${FSS_CURRENT_NODE_ID_RESULT}"
	else
		cur_node=$(fss_get_current_node_id)
	fi
	base_1="name type mode server port method password ss_obfs ss_obfs_host rss_protocol rss_protocol_param rss_obfs rss_obfs_param v2ray_uuid v2ray_alterid v2ray_security v2ray_network v2ray_headtype_tcp v2ray_headtype_kcp v2ray_headtype_quic v2ray_grpc_mode v2ray_grpc_authority v2ray_network_path v2ray_network_host v2ray_kcp_seed v2ray_network_security v2ray_network_security_ai v2ray_network_security_sni v2ray_mux_concurrency v2ray_json xray_uuid xray_encryption xray_flow xray_network xray_headtype_tcp xray_headtype_kcp xray_headtype_quic xray_grpc_mode xray_grpc_authority xray_xhttp_mode xray_xhttp_extra xray_fm xray_network_path xray_network_host xray_kcp_seed xray_network_security xray_network_security_ai xray_network_security_sni xray_pcs xray_vcn xray_svn xray_fingerprint xray_show xray_publickey xray_shortid xray_spiderx xray_prot xray_alterid xray_json tuic_json"
	base_2="v2ray_use_json v2ray_mux_enable v2ray_network_security_alpn_h3 v2ray_network_security_alpn_h2 v2ray_network_security_alpn_http xray_use_json xray_network_security_alpn_h3 xray_network_security_alpn_h2 xray_network_security_alpn_http trojan_ai trojan_alpn_h3 trojan_alpn_h2 trojan_alpn_http trojan_uuid trojan_sni trojan_pcs trojan_vcn trojan_tfo trojan_plugin trojan_obfs trojan_obfshost trojan_obfsuri naive_prot naive_server naive_port naive_user naive_pass hy2_server hy2_port hy2_hop_interval hy2_pass hy2_up hy2_dl hy2_obfs hy2_obfs_pass hy2_sni hy2_pcs hy2_vcn hy2_svn hy2_ai hy2_tfo hy2_cg hy2_fm anytls_server anytls_port anytls_pass anytls_sni anytls_pcs anytls_ai anytls_no_reuse anytls_dial_timeout anytls_idle_check anytls_idle_timeout anytls_min_idle chain_relay_id chain_relay_identity chain_landing_id chain_landing_identity mieru_server mieru_port mieru_transport mieru_user mieru_pass mieru_mux mieru_handshake mieru_mtu mieru_tp"
	fss_export_current_node_env "${cur_node}" ${base_1} ${base_2}
	ssconf_basic_node=${cur_node}
	export ss_basic_mode="${FSS_GLOBAL_BASIC_MODE}"
	if [ "$(fss_detect_storage_schema)" = "2" ];then
		ss_failover_s4_3=$(fss_get_failover_node_id)
		export ss_failover_s4_3
	fi
	FSS_CURRENT_NODE_ENV_LOADED=1
	FSS_BASE_NODE_VARS_NORMALIZED=0
	type fss_normalize_base_node_vars >/dev/null 2>&1 && fss_normalize_base_node_vars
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
	for field in ip mac match name port udp quic mode; do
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
	for field in ip mac match mode port; do
		key=ss_acl_${field}_${acl}
		eval "value=\${$key}"
		[ "$(dbus get "$key")" = "$value" ] || return 0
	done
	clear_acl_fields "_$acl"
}

normalize_acl_match_mode() {
	case "$1" in
	ip|mac|ip_mac)
		echo "$1"
		;;
	*)
		echo ""
		;;
	esac
}

get_acl_match_mode() {
	local acl="$1" raw=""
	eval raw=\"\${ss_acl_match_${acl}:-}\"
	normalize_acl_match_mode "${raw}"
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
	local acl="$1" acl_ip acl_mac match_mode saved
	case "$acl" in ''|*[!0-9]*) return 1 ;; esac
	eval acl_ip=\$ss_acl_ip_${acl}
	eval acl_mac=\$ss_acl_mac_${acl}
	match_mode=$(get_acl_match_mode "${acl}")

	if [ -n "$acl_ip" ] && acl_is_cidr_rule "$acl_ip"; then
		return 1
	fi
	if [ "${match_mode}" = "ip" ]; then
		return 1
	fi

	saved=$(normalize_acl_mac "$acl_mac")
	if [ -n "$saved" ]; then printf '%s\n' "$saved"; return 0; fi

	# Subshell callers may still hold a snapshot from before the first learn.
	if [ -n "$acl_ip" ]; then
		[ "$(dbus get "ss_acl_ip_$acl")" = "$acl_ip" ] || return 1
	elif [ "${match_mode}" != "mac" ]; then
		return 1
	fi
	saved=$(normalize_acl_mac "$(dbus get "ss_acl_mac_$acl")")
	if [ -n "$saved" ]; then printf '%s\n' "$saved"; return 0; fi

	[ -n "$acl_ip" ] || return 1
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

	fss_valid_ip4 "${host_ip}"
}

get_acl_ip_mark() {
	local acl_ip="$1"
	local host_ip="${acl_ip}"
	local prefix="32"
	local o1 o2 o3 o4
	local m1 m2 m3 m4
	local n1 n2 n3 n4
	local rem

	[ -n "${acl_ip}" ] && is_valid_acl_source "${acl_ip}" || return 1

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
	local acl_mac=""
	local acl_match=""
	local acl_mode=""
	local acl_port=""
	eval acl_ip=\$ss_acl_ip_${acl}
	eval acl_mac=\$ss_acl_mac_${acl}
	eval acl_mode=\$ss_acl_mode_${acl}
	eval acl_port=\$ss_acl_port_${acl}
	acl_match=$(get_acl_match_mode "${acl}")

	if [ -z "${acl_mode}" -o -z "${acl_port}" ];then
		return 1
	fi

	case "${acl_match}" in
	mac)
		if is_valid_acl_mac "${acl_mac}"; then
			return 0
		fi
		[ -n "${acl_ip}" ] && is_valid_acl_source "${acl_ip}" && ! acl_is_cidr_rule "${acl_ip}" || return 1
		return 0
		;;
	ip)
		[ -n "${acl_ip}" ] && is_valid_acl_source "${acl_ip}" || return 1
		return 0
		;;
	ip_mac)
		[ -n "${acl_ip}" ] && is_valid_acl_source "${acl_ip}" && ! acl_is_cidr_rule "${acl_ip}" || return 1
		return 0
		;;
	*)
		[ -n "${acl_ip}" ] && is_valid_acl_source "${acl_ip}" || return 1
		return 0
		;;
	esac
}

get_acl_rule_label() {
	local acl="$1" acl_ip="" acl_mac="" acl_match="" acl_name="" target=""
	eval acl_ip=\"\${ss_acl_ip_${acl}:-}\"
	eval acl_mac=\"\${ss_acl_mac_${acl}:-}\"
	eval acl_name=\"\${ss_acl_name_${acl}:-}\"
	acl_match=$(get_acl_match_mode "${acl}")
	acl_mac=$(normalize_acl_mac "${acl_mac}")
	case "${acl_match}" in
	mac)
		target="${acl_mac:-${acl_ip}}"
		echo "${target}[MAC]"
		;;
	ip)
		echo "${acl_ip}[IP]"
		;;
	ip_mac)
		if [ -n "${acl_mac}" ]; then
			echo "${acl_ip}+${acl_mac}[IP+MAC]"
		else
			echo "${acl_ip}[IP+MAC]"
		fi
		;;
	*)
		echo "${acl_ip:-${acl_mac}}"
		;;
	esac
}

list_acl_rule_indexes() {
	dbus list ss_acl_mode_ | awk -F= '$1 ~ /^ss_acl_mode_[0-9]+$/ {sub(/^ss_acl_mode_/,"",$1); print $1}' | sort -n
}

get_acl_rule_indexes() {
	if [ -n "${FSS_ACL_INDEXES_CACHE_SET:-}" ]; then
		echo ${FSS_ACL_INDEXES_CACHE}
		return 0
	fi
	local acl valid=""
	for acl in $(list_acl_rule_indexes); do
		is_acl_rule_complete "$acl" && valid="${valid} ${acl}"
	done
	echo ${valid}
}

# Run only when applying the rules. Loading a status or diagnostic script
# must not delete incomplete rows or migrate stored settings.
prepare_acl_rules() {
	local acl acl_ip acl_match stored
	clear_acl_fields "" || return 1
	fss_cleanup_acl_default_port_keys >/dev/null 2>&1 || :
	for acl in $(list_acl_rule_indexes); do
		if ! is_acl_rule_complete "$acl"; then
			cleanup_acl_rule "$acl" || return 1
			continue
		fi
		acl_match=$(get_acl_match_mode "$acl")
		eval acl_ip=\$ss_acl_ip_${acl}
		if [ "${acl_match}" = "ip" ]; then
			stored=$(dbus get "ss_acl_mac_$acl")
			if [ -n "$stored" ] && { acl_is_cidr_rule "$acl_ip" || ! is_valid_acl_mac "$stored"; }; then
				dbus remove "ss_acl_mac_$acl"
			fi
			continue
		fi
		resolve_acl_mac "$acl" >/dev/null && continue
		stored=$(dbus get "ss_acl_mac_$acl")
		[ -n "$stored" ] && [ "$(dbus get "ss_acl_ip_$acl")" = "$acl_ip" ] || continue
		if acl_is_cidr_rule "$acl_ip" || ! is_valid_acl_mac "$stored"; then dbus remove "ss_acl_mac_$acl"; fi
	done
	return 0
}

fss_init_acl_context() {
	mangle=0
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
}

fss_normalize_base_node_vars() {
	[ -z "${ss_basic_furl}" ] && ss_basic_furl="$(get_fancyss_default_furl)"
	[ -z "${ss_basic_curl}" ] && ss_basic_curl="$(get_fancyss_default_curl)"
	[ "${FSS_BASE_NODE_VARS_NORMALIZED:-0}" = "1" ] && return 0
	[ "${FSS_CURRENT_NODE_ENV_LOADED:-0}" = "1" ] || [ -n "${ss_basic_type}" ] || return 0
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
	elif [ "${ss_basic_type}" == "11" ];then
		ss_basic_password="${ss_basic_mieru_pass}"
		ss_basic_server=${ss_basic_mieru_server}
	else
		if [ "$(fss_detect_storage_schema 2>/dev/null)" != "2" ]; then
			ss_basic_password=$(echo ${ss_basic_password} | base64_decode)
		fi
	fi

	ss_basic_server_orig=${ss_basic_server}
	FSS_BASE_NODE_VARS_NORMALIZED=1
}

if [ "${FSS_BASE_SKIP_ACL_INIT:-0}" != "1" ]; then
	fss_init_acl_context
fi
fss_normalize_base_node_vars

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
		cur_map="$(fss_b64_decode "${raw_b64}" 2>/dev/null)" || cur_map="{}"
	fi
	[ -n "${cur_map}" ] || cur_map="{}"
	new_map="$(printf '%s' "${cur_map}" | "${jq_bin}" -c \
		--arg id "${node_id}" \
		--arg err "${clean_err}" \
		--arg xver "${xver}" \
		--argjson rev "${rev}" \
		'(if type=="object" then . else {} end) | .[$id] = {"err": $err, "xver": $xver, "rev": $rev}' 2>/dev/null)" || return 1
	dbus set fss_data_cfg_err_map="$(fss_b64_encode "${new_map}")" >/dev/null 2>&1 || true
	if [ -n "${xver}" ] && [ "$(dbus get fss_data_xray_ver 2>/dev/null)" != "${xver}" ]; then
		dbus set fss_data_xray_ver="${xver}" >/dev/null 2>&1 || true
	fi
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
		def migrate_legacy_mux:
			(.mux? // null) as $m
			| del(.mux)
			| if ((.protocol == "vless" or .protocol == "vmess") and (.settings | type == "object") and (.settings.multiplex == null) and ($m | type == "object") and ($m.enabled == true)) then
				.settings.multiplex = (
					(if ($m.concurrency | type == "number" and . > 0) then {maxInnerConns: $m.concurrency} else {} end)
					+ (if ($m.xudpConcurrency | type == "number" and . > 0) then {xudpMaxInnerConns: $m.xudpConcurrency} else {} end)
					+ (if ($m.xudpProxyUDP443 | type == "string" and length > 0) then {xudpProxyUDP443: $m.xudpProxyUDP443} else {} end)
					| if (.maxInnerConns == null and .xudpMaxInnerConns == null) then . + {maxInnerConns: 8} else . end
				)
			  else . end;
		def flatten_legacy_outbound:
			if ((.protocol == "vless" or .protocol == "vmess") and (.settings.vnext | type == "array") and (.settings.vnext | length > 0) and (.settings.vnext[0] | type == "object")) then
				(.settings.vnext[0]) as $v
				| (($v.users // [{}])[0] // {}) as $u
				| .settings = ((.settings | del(.vnext)) + ($v | del(.users)) + ($u | del(.alterId)))
			elif ((.protocol == "shadowsocks" or .protocol == "trojan" or .protocol == "socks" or .protocol == "http") and (.settings.servers | type == "array") and (.settings.servers | length > 0) and (.settings.servers[0] | type == "object")) then
				(.settings.servers[0]) as $s
				| (($s.users // [{}])[0] // {}) as $u
				| .settings = ((.settings | del(.servers)) + ($s | del(.users)) + $u)
			else . end
			| migrate_legacy_mux;
		.outbounds |= map(
			flatten_legacy_outbound
			| if .protocol == "shadowsocks" then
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

fss_set_tfo() {
	local enable="$1" desc="${2:-}"
	[ "${LINUX_VER}" != "26" ] || return 0
	if [ "${enable}" = "1" ]; then
		[ -n "${desc}" ] && echo_date "${desc}"
		echo 3 >/proc/sys/net/ipv4/tcp_fastopen
	else
		echo 1 >/proc/sys/net/ipv4/tcp_fastopen
	fi
}

__valid_ip() {
	fss_valid_ip46 "$1"
	local rc=$?
	if [ "${rc}" = "0" ] || [ "${rc}" = "1" ]; then
		echo "$1"
		return 0
	fi
	echo ""
	return 1
}

__valid_ip_silent() {
	fss_valid_ip46 "$1"
	local rc=$?
	[ "${rc}" = "0" ] || [ "${rc}" = "1" ]
}

__valid_ip46() {
	fss_valid_ip46 "$1"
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
		FSS_SSLOG_CAPTURED=1 sh /koolshare/ss/ssconfig.sh stop >/dev/null 2>&1 || true
		echo_date "科学上网插件已完全关闭！！"
	else
		# 关闭插件，但是开关保留开启，状态检测保持开启
		ss_basic_status=1
		FSS_SSLOG_CAPTURED=1 sh /koolshare/ss/ssconfig.sh stop >/dev/null 2>&1 || true
		# set ss_basic_wait=1，because ss_status.sh need to show something else
		dbus set ss_basic_wait=1
		# set ss_basic_status=1，because some scripts still running in background
		dbus set ss_basic_status=1
		echo_date "科学上网插件已关闭！！"
	fi
	echo_date "======================= 梅林固件 - 【科学上网】 ========================"
	unset_lock
	exit "${2:-0}"
}

fss_stop_proc_graceful() {
	local bin="$1" timeout_ms="${2:-3000}" force_after_ms="${3:-1500}"
	[ -n "${bin}" ] || return 0
	/koolshare/bin/proc-tool stop --bin "${bin}" --timeout-ms "${timeout_ms}" --force-after-ms "${force_after_ms}" >/dev/null 2>&1
}

# Unified daemon readiness check powered by /koolshare/bin/proc-tool wait.
# Usage: fss_wait_service --bin <name> [--port <p1|p2>] [--proto <any|tcp|udp>]
#                         [--pid <pid>] [--allow-fork] [--start-time <ticks>]
#                         [--min-start-time <ticks>] [--stable-ms <ms>]
#                         [--pidfile <path>] [--match <substr>]
#                         [--timeout-ms <ms>] [--verbose] [--soft]
fss_wait_service() {
	local bin="" ports="" proto="any" pid="" pidfile="" match="" timeout_ms="" verbose="0" soft="0"
	local allow_fork="0" start_time="" min_start_time="" stable_ms=""
	while [ "$#" -gt 0 ]; do
		case "$1" in
		--bin) bin="$2"; shift 2 ;;
		--port) ports="$2"; shift 2 ;;
		--proto) proto="$2"; shift 2 ;;
		--pid) pid="$2"; shift 2 ;;
		--allow-fork) allow_fork="1"; shift ;;
		--start-time) start_time="$2"; shift 2 ;;
		--min-start-time) min_start_time="$2"; shift 2 ;;
		--stable-ms) stable_ms="$2"; shift 2 ;;
		--pidfile) pidfile="$2"; shift 2 ;;
		--match) match="$2"; shift 2 ;;
		--timeout-ms) timeout_ms="$2"; shift 2 ;;
		--verbose) verbose="1"; shift ;;
		--soft) soft="1"; shift ;;
		*) shift ;;
		esac
	done
	[ -n "${bin}" ] || return 1
	if [ -z "${pid}" ] && [ -n "${FSS_WAIT_PID:-}" ]; then
		pid="${FSS_WAIT_PID}"
	fi
	FSS_WAIT_PID=""
	if [ -z "${timeout_ms}" ]; then
		[ -n "${ports}" ] && timeout_ms="5000" || timeout_ms="10000"
	fi
	local got_pid="" rc=0 err_file="/tmp/fss_wait_err.$$" tag="" cport="" cpid="" cname=""
	set -- wait --bin "${bin}" --timeout-ms "${timeout_ms}"
	[ -n "${ports}" ] && set -- "$@" --port "${ports}" --proto "${proto}" --report-conflicts
	[ -n "${pid}" ] && set -- "$@" --pid "${pid}"
	[ "${allow_fork}" = "1" ] && set -- "$@" --allow-fork
	[ -n "${start_time}" ] && set -- "$@" --start-time "${start_time}"
	[ -n "${min_start_time}" ] && set -- "$@" --min-start-time "${min_start_time}"
	[ -n "${stable_ms}" ] && set -- "$@" --stable-ms "${stable_ms}"
	[ -n "${pidfile}" ] && set -- "$@" --pidfile "${pidfile}"
	[ -n "${match}" ] && set -- "$@" --match "${match}"
	got_pid=$(/koolshare/bin/proc-tool "$@" 2>"${err_file}")
	rc=$?
	if [ "${rc}" = "0" ] && [ -n "${got_pid}" ]; then
		if [ -n "${pid}" ] && [ "${allow_fork}" != "1" ] && [ "${got_pid}" != "${pid}" ]; then
			rc=1
		else
			rm -f "${err_file}" >/dev/null 2>&1
			[ "${verbose}" = "1" ] && echo_date "${bin}启动成功，pid：${got_pid}"
			return 0
		fi
	fi
	if [ "${soft}" = "1" ]; then
		rm -f "${err_file}" >/dev/null 2>&1
		return "${rc}"
	fi
	if [ -n "${ports}" ]; then
		if [ "${rc}" = "2" ]; then
			echo_date "${bin} 进程在启动阶段异常退出（未监听端口 ${ports}），请检查配置！"
		else
			echo_date "${bin} 未监听预期端口 ${ports}，请检查配置及端口占用。"
		fi
		if [ -s "${err_file}" ]; then
			while read -r tag cport cpid cname; do
				[ "${tag}" = "CONFLICT" ] || continue
				echo_date "端口 ${cport} 的监听者：${cname}（pid ${cpid}）。"
			done < "${err_file}"
		fi
	else
		echo_date "${bin}进程启动失败！请检查你的配置！"
	fi
	rm -f "${err_file}" >/dev/null 2>&1
	close_in_five flag
	return 1
}

# Thin compatibility wrappers for external/user postscripts.
detect_running_status() {
	local bin="$1" pidfile="${2:-}"
	set -- --bin "${bin}" --verbose
	[ -n "${pidfile}" ] && set -- "$@" --pidfile "${pidfile}"
	fss_wait_service "$@"
}

detect_running_status2() {
	local bin="$1" match="${2:-}" silent="${3:-}"
	set -- --bin "${bin}"
	[ -n "${match}" ] && set -- "$@" --match "${match}"
	[ -z "${silent}" ] && set -- "$@" --verbose
	fss_wait_service "$@"
}

detect_running_status3() {
	local bin="$1" ports="$2" verbose="$3" proto="${5:-any}" watch_pid="${6:-}"
	set -- --bin "${bin}" --port "${ports}" --proto "${proto}"
	[ "${verbose}" = "1" ] && set -- "$@" --verbose
	[ -n "${watch_pid}" ] && set -- "$@" --pid "${watch_pid}"
	fss_wait_service "$@"
}

get_rand_port(){
	get_avail_ports 1 "$@" | sed -n '1p'
}

get_avail_ports(){
	local need="$1" extra_file="" n=0
	case "${need}" in ''|*[!0-9]*) need=1 ;; esac
	[ "${need}" -gt 0 ] || need=1
	shift
	n=$#
	while [ "$n" -gt 0 ]; do
		extra_file="$1"
		shift
		[ -f "${extra_file}" ] && set -- "$@" --exclude-file "${extra_file}"
		n=$((n - 1))
	done
	/koolshare/bin/proc-tool avail-ports --count "${need}" --min 12000 --max 31999 "$@"
}

kill_used_port(){
	# ports will be used in fancyss
	local ports="3333 3334 23456 7913 1051 1052 2051 2052 2055 2056 1091 1092 1093"
	fss_cleanup_listener_ports "$ports"
}

fss_cleanup_listener_ports() {
	local action="" port="" pid="" name="" out=""
	set -- cleanup-ports --ports "$1"
	[ "${FSS_SKIP_XRAY_PORT_CLEANUP}" = 1 ] && set -- "$@" --skip-xray
	out=$(/koolshare/bin/proc-tool "$@" 2>/dev/null) || return 0
	[ -n "${out}" ] || return 0
	out=$(printf '%s\n' "${out}" | awk '
		NF >= 4 {
			k = $1 SUBSEP $3 SUBSEP $4
			if (!(k in seen)) {
				order[++n] = k
				act[k] = $1; pid[k] = $3; name[k] = $4
				seen[k] = 1
			}
			if (!pseen[k, $2]++) {
				ports[k] = (ports[k] == "" ? $2 : ports[k] "、" $2)
			}
		}
		END {
			for (i = 1; i <= n; i++) {
				k = order[i]
				print act[k], ports[k], pid[k], name[k]
			}
		}
	')
	while read -r action port pid name; do
		case "${action}" in
		SKIP_XRAY)
			echo_date "[hot-reload] 端口 ${port} 由 ${name} 占用，保留进程 ${pid}。"
			;;
		KEEP_OTHER)
			echo_date "端口 ${port} 由 ${name}（pid ${pid}）占用，保留该进程。"
			;;
		KILLED)
			echo_date "关闭残留的 fancyss 进程 ${name}（pid ${pid}），释放端口 ${port}。"
			;;
		esac
	done <<-CLEANUP
	${out}
	CLEANUP
}

set_default() {
	local var_name="$1"
	local default_value="$2"
	local current_value=""
	
	# 使用间接变量引用获取变量的值
	eval "current_value=\$$var_name"
	
	# 如果该变量为空，则赋值并更新 dbus（使用内置 case 避免高频外部 [ fork）
	case "${current_value}" in
	"")
		eval "$var_name=\$default_value"
		dbus set "$var_name=$default_value"
		;;
	esac
}

# Filter and normalize static IP/CIDR list entries for ipset hash:net (family 4 or 6).
# Enforces full RFC 4291 IPv6 segment count, hex group length (1..4), IPv4-mapped tail,
# and rejects /0 prefixes disallowed by ipset hash:net.
fss_filter_ip_cidr_entries() {
	local fam="${1:-4}"
	awk -v fam="${fam}" '
		function valid_v4_addr(ip,    i, o) {
			if (split(ip, o, ".") != 4) return 0
			for (i = 1; i <= 4; i++) {
				if (o[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || o[i] + 0 > 255) return 0
			}
			return 1
		}
		function valid_v4(s,    n, p) {
			n = split(s, p, "/")
			if (n > 2) return 0
			if (n == 2) {
				if (p[2] !~ /^[0-9]+$/) return 0
				if (p[2] + 0 < 1 || p[2] + 0 > 32) return 0
			}
			return valid_v4_addr(p[1])
		}
		function parse_v6_side(side, allow_v4,    n, segs, i, seg, cnt) {
			if (side == "") return 0
			n = split(side, segs, ":")
			cnt = 0
			for (i = 1; i <= n; i++) {
				seg = segs[i]
				if (seg == "") return -1
				if (index(seg, ".") > 0) {
					if (!allow_v4 || i != n || !valid_v4_addr(seg)) return -1
					cnt += 2
				} else {
					if (length(seg) > 4 || seg !~ /^[0-9A-Fa-f]+$/) return -1
					cnt += 1
				}
			}
			return cnt
		}
		function valid_v6(s,    n, p, addr, dc, lc, rc) {
			n = split(s, p, "/")
			if (n > 2) return 0
			if (n == 2) {
				if (p[2] !~ /^[0-9]+$/) return 0
				if (p[2] + 0 < 1 || p[2] + 0 > 128) return 0
			}
			addr = p[1]
			if (addr == "" || addr == ":" || index(addr, ":") == 0) return 0
			if (index(addr, ":::") > 0) return 0
			if (addr ~ /^:[^:]/ || addr ~ /[^:]:$/) return 0
			if (split(addr, dc, "::") > 2) return 0
			if (index(addr, "::") == 0) {
				return parse_v6_side(addr, 1) == 8
			}
			lc = parse_v6_side(dc[1], 0)
			rc = parse_v6_side(dc[2], 1)
			if (lc < 0 || rc < 0) return 0
			return (lc + rc) <= 7
		}
		{
			gsub(/\r/, "")
			sub(/#.*/, "")
			gsub(/[,;]/, " ")
			for (i = 1; i <= NF; i++) {
				tok = $i
				if (tok ~ /^\[.*\](|\/[0-9]+)$/) {
					sub(/^\[/, "", tok)
					sub(/\]/, "", tok)
				}
				if (fam == "4") {
					if (valid_v4(tok) && !seen[tok]++) print tok
				} else {
					if (valid_v6(tok) && !seen[tok]++) print tok
				}
			}
		}
	'
}

# Single-pass awk emitter: split raw IP/CIDR lines directly into `add <v4_set>` and `add <v6_set>` lines.
fss_emit_ipset_add_lines() {
	local v4_set="$1"
	local v6_set="$2"
	local has_v6="${3:-1}"
	awk -v s4="${v4_set}" -v s6="${v6_set}" -v h6="${has_v6}" '
		function valid_v4_addr(ip,    i, o) {
			if (split(ip, o, ".") != 4) return 0
			for (i = 1; i <= 4; i++) {
				if (o[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || o[i] + 0 > 255) return 0
			}
			return 1
		}
		function valid_v4(s,    n, p) {
			n = split(s, p, "/")
			if (n > 2) return 0
			if (n == 2) {
				if (p[2] !~ /^[0-9]+$/) return 0
				if (p[2] + 0 < 1 || p[2] + 0 > 32) return 0
			}
			return valid_v4_addr(p[1])
		}
		function parse_v6_side(side, allow_v4,    n, segs, i, seg, cnt) {
			if (side == "") return 0
			n = split(side, segs, ":")
			cnt = 0
			for (i = 1; i <= n; i++) {
				seg = segs[i]
				if (seg == "") return -1
				if (index(seg, ".") > 0) {
					if (!allow_v4 || i != n || !valid_v4_addr(seg)) return -1
					cnt += 2
				} else {
					if (length(seg) > 4 || seg !~ /^[0-9A-Fa-f]+$/) return -1
					cnt += 1
				}
			}
			return cnt
		}
		function valid_v6(s,    n, p, addr, dc, lc, rc) {
			n = split(s, p, "/")
			if (n > 2) return 0
			if (n == 2) {
				if (p[2] !~ /^[0-9]+$/) return 0
				if (p[2] + 0 < 1 || p[2] + 0 > 128) return 0
			}
			addr = p[1]
			if (addr == "" || addr == ":" || index(addr, ":") == 0) return 0
			if (index(addr, ":::") > 0) return 0
			if (addr ~ /^:[^:]/ || addr ~ /[^:]:$/) return 0
			if (split(addr, dc, "::") > 2) return 0
			if (index(addr, "::") == 0) {
				return parse_v6_side(addr, 1) == 8
			}
			lc = parse_v6_side(dc[1], 0)
			rc = parse_v6_side(dc[2], 1)
			if (lc < 0 || rc < 0) return 0
			return (lc + rc) <= 7
		}
		{
			gsub(/\r/, "")
			sub(/#.*/, "")
			gsub(/[,;]/, " ")
			for (i = 1; i <= NF; i++) {
				tok = $i
				if (tok ~ /^\[.*\](|\/[0-9]+)$/) {
					sub(/^\[/, "", tok)
					sub(/\]/, "", tok)
				}
				if (s4 != "" && valid_v4(tok)) {
					if (!seen4[tok]++) print "add " s4 " " tok
				} else if (h6 == "1" && s6 != "" && valid_v6(tok)) {
					if (!seen6[tok]++) print "add " s6 " " tok
				}
			}
		}
	'
}

# Static entries share black_list/black_list6 with the resolver's learned addresses.
fss_blacklist_ipv4_entries() {
	if [ -z "${ss_wan_black_ip}" ]; then
		if [ "${ss_basic_mode}" != "6" ]; then
			printf '%s\n' 149.154.0.0/16 91.108.4.0/22 91.108.56.0/24 109.239.140.0/24 67.198.55.0/24
		fi
		return 0
	fi
	{
		if [ "${ss_basic_mode}" != "6" ]; then
			printf '%s\n' 149.154.0.0/16 91.108.4.0/22 91.108.56.0/24 109.239.140.0/24 67.198.55.0/24
		fi
		fss_b64_decode "${ss_wan_black_ip}"
	} | fss_filter_ip_cidr_entries 4
}

fss_blacklist_ipv6_entries() {
	if [ -n "${ss_wan_black_ip}" ]; then
		fss_b64_decode "${ss_wan_black_ip}" | fss_filter_ip_cidr_entries 6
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
