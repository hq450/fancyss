#!/bin/sh
# Lazy-loaded iptables/ip6tables/ipset/ACL runtime module for fancyss (sourced on demand by ssconfig.sh)

load_tproxy() {
	local loaded="" mod="" rest="" MODULE=""
	if [ -r /proc/modules ]; then
		while read -r mod rest; do
			loaded="${loaded} ${mod}"
		done < /proc/modules
	else
		loaded=" $(lsmod 2>/dev/null | awk 'NR>1{print $1}')"
	fi
	for MODULE in xt_TPROXY xt_socket xt_comment
	do
		case " ${loaded} " in
		*" ${MODULE} "*)
			echo_date "${MODULE}模块已加载..."
			;;
		*)
			echo_date "加载${MODULE}模块..."
			modprobe "${MODULE}.ko"
			;;
		esac
	done
}

flush_ipset() {
	# flush ipset (pass --keep-chnroute during restart to avoid reloading 10,000+ static CIDRs)
	local keep_chnroute="0"
	[ "$1" = "--keep-chnroute" ] && keep_chnroute="1"
	local restore_file="/tmp/fss_ipset_flush.$$"
	local restore_ok="0" set_name="" ip_args="" ip_arg=""

	ipset list -name 2>/dev/null | awk -v keep="${keep_chnroute}" '
		$0 ~ /^(ignlist|ignlist6|white_list|white_list6|black_list|black_list6|chnlist|chnlist6|gfwlist|gfwlist6|router|router6)$/ {
			printf "flush %s\ndestroy %s\n", $0, $0
			next
		}
		keep != "1" && ($0 == "chnroute" || $0 == "chnroute6") {
			printf "flush %s\ndestroy %s\n", $0, $0
		}
	' > "${restore_file}" 2>/dev/null
	if [ -s "${restore_file}" ]; then
		echo_date "清除ipset规则集..."
		if ipset -R < "${restore_file}" >/dev/null 2>&1; then
			restore_ok="1"
		fi
	elif [ "${keep_chnroute}" = "1" ]; then
		restore_ok="1"
	fi
	rm -f "${restore_file}" >/dev/null 2>&1

	if [ "${restore_ok}" != "1" ]; then
		echo_date "清除ipset规则集..."
		for set_name in ignlist ignlist6 white_list white_list6 black_list black_list6 chnlist chnlist6 gfwlist gfwlist6 router router6; do
			ipset -F "${set_name}" >/dev/null 2>&1 && ipset -X "${set_name}" >/dev/null 2>&1
		done
		if [ "${keep_chnroute}" != "1" ]; then
			ipset -F chnroute >/dev/null 2>&1 && ipset -X chnroute >/dev/null 2>&1
			ipset -F chnroute6 >/dev/null 2>&1 && ipset -X chnroute6 >/dev/null 2>&1
		fi
	fi
	[ "${keep_chnroute}" != "1" ] && rm -f /tmp/.fss_chnroute_ipset.stamp >/dev/null 2>&1
	#remove_redundant_rule
	ip_args=$(ip rule show 2>/dev/null | awk '/lookup 310/{print $3, $4, $5, $6}')
	if [ -n "${ip_args}" ]; then
		while IFS= read -r ip_arg; do
			[ -n "${ip_arg}" ] && ip rule del ${ip_arg} >/dev/null 2>&1
		done <<EOF
${ip_args}
EOF
	fi
	#remove_route_table
	ip route del local 0.0.0.0/0 dev lo table 310 >/dev/null 2>&1
}

flush_iptables_restore_append() {
	local ipt="$1"
	local table="$2"
	local match="$3"
	local label="$4"
	local restore_file="$5"

	case "${ipt}" in "") return 1 ;; esac
	case "${restore_file}" in "") return 1 ;; esac
	"${ipt}" -t "${table}" -S 2>/dev/null | awk -v tbl="${table}" -v pat="${match}" '
		$0 ~ pat {
			if (substr($0, 1, 3) == "-A ") {
				del[++nd] = "-D " substr($0, 4)
			} else if (substr($0, 1, 3) == "-N ") {
				ch[++nc] = substr($0, 4)
			}
		}
		END {
			if (nd == 0 && nc == 0) exit 1
			printf "*%s\n", tbl
			for (i = 1; i <= nd; i++) print del[i]
			for (i = 1; i <= nc; i++) printf "-F %s\n-X %s\n", ch[i], ch[i]
			print "COMMIT"
		}
	' >> "${restore_file}" || return 1
	echo_date "${label}"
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
	local base_stamp="" loaded_stamp="" reuse_chnroute="0"

	[ -r /tmp/.fss_base_rules.stamp ] && read -r base_stamp </tmp/.fss_base_rules.stamp
	[ -r /tmp/.fss_chnroute_ipset.stamp ] && read -r loaded_stamp </tmp/.fss_chnroute_ipset.stamp
	if [ -n "${base_stamp}" ] && [ "${base_stamp}" = "${loaded_stamp}" ] &&
	   ipset list -t chnroute >/dev/null 2>&1 && ipset list -t chnroute6 >/dev/null 2>&1; then
		reuse_chnroute="1"
	fi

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

		if [ "${reuse_chnroute}" != "1" ]; then
			echo "create chnroute nethash -exist"
			echo "flush chnroute"
			sed -e "s/^/add chnroute &/g" "${chnroute4_file}"

			echo "create chnroute6 nethash family inet6 -exist"
			echo "flush chnroute6"
			sed -e "s/^/add chnroute6 &/g" "${chnroute6_file}"
		fi

		echo "COMMIT"
	} | ipset -R && {
		FSS_HAS_IPSET6="1"
		[ -n "${base_stamp}" ] && printf '%s\n' "${base_stamp}" >/tmp/.fss_chnroute_ipset.stamp
	}
}

get_action_chain_for_family() {
	local family="$1"
	local mode="$2"
	local prefix="SHADOWSOCKS"
	[ "${family}" = "6" ] && prefix="SHADOWSOCKS6"
	case "${mode}" in
	0) echo "RETURN" ;;
	1) echo "${prefix}_GFW" ;;
	2) echo "${prefix}_CHN" ;;
	3) echo "${prefix}_GAM" ;;
	5) echo "${prefix}_GLO" ;;
	6) echo "${prefix}_HOM" ;;
	7)
		if [ "${ss_basic_mode}" = "7" ]; then
			echo "${prefix}_SHU"
		else
			get_action_chain_for_family "${family}" "$(get_runtime_proxy_mode)"
		fi
		;;
	esac
}

get_action_chain() {
	get_action_chain_for_family 4 "$1"
}

get_action_chain6() {
	get_action_chain_for_family 6 "$1"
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

apply_acl_udp_rule_family() {
	local family="$1"
	local acl_desc="$2"
	local source_rule="$3"
	local ports="$4"
	local proxy_mode="$5"
	local udp_flag="$6"
	local quic_flag="$7"
	local cmd="iptables"
	local chain="SHADOWSOCKS"
	local log_prefix=""
	if [ "${family}" = "6" ]; then
		cmd="ip6tables"
		chain="SHADOWSOCKS6"
		log_prefix="IPv6 "
	fi

	if [ "${proxy_mode}" != "0" -a "${udp_flag}" == "1" ];then
		echo_date "${log_prefix}UDP代理规则：【${acl_desc}】开启UDP代理，模式：$(get_mode_name ${proxy_mode})"
		if [ "${quic_flag}" == "1" ];then
			echo_date "${log_prefix}UDP 443处理：【${acl_desc}】屏蔽QUIC流量，先直连放行至filter表进一步处理。"
			append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" ${source_rule} -p udp --dport 443 -j RETURN || return 1
		else
			echo_date "${log_prefix}UDP 443处理：【${acl_desc}】不屏蔽QUIC流量。"
		fi
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" ${source_rule} -p udp $(factor ${ports} "-m multiport --dport") -$(get_jump_mode ${proxy_mode}) $(get_action_chain_for_family "${family}" "${proxy_mode}") || return 1
	else
		if [ "${proxy_mode}" == "0" ];then
			echo_date "${log_prefix}UDP代理规则：【${acl_desc}】不通过代理，UDP流量直连。"
		elif ! acl_proxy_supports_udp; then
			echo_date "${log_prefix}UDP代理规则：【${acl_desc}】当前节点不支持UDP代理，已忽略UDP代理设置。"
		else
			echo_date "${log_prefix}UDP代理规则：【${acl_desc}】关闭UDP代理。"
		fi
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" ${source_rule} -p udp -j RETURN || return 1
	fi
}

apply_acl_udp_rule() {
	apply_acl_udp_rule_family 4 "$@"
}

apply_acl_udp_rule6() {
	apply_acl_udp_rule_family 6 "$@"
}

apply_acl_quic_filter_rule_family() {
	local family="$1"
	local acl_desc="$2"
	local source_rule="$3"
	local proxy_mode="$4"
	local quic_flag="$5"
	local cmd="iptables"
	local chain="SHADOWSOCKS"
	local log_prefix=""
	if [ "${family}" = "6" ]; then
		cmd="ip6tables"
		chain="SHADOWSOCKS6"
		log_prefix="IPv6 "
	fi

	if [ "${proxy_mode}" == "0" ];then
		echo_date "${log_prefix}UDP 443过滤规则：【${acl_desc}】不通过代理，UDP 443直连。"
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" ${source_rule} -p udp --dport 443 -j RETURN || return 1
	elif ! acl_proxy_supports_udp; then
		echo_date "${log_prefix}UDP 443过滤规则：【${acl_desc}】因当前节点不支持UDP代理，默认屏蔽QUIC流量，按$(get_mode_name ${proxy_mode})处理海外UDP 443。"
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" ${source_rule} -p udp --dport 443 -$(get_jump_mode ${proxy_mode}) $(get_action_chain_for_family "${family}" "${proxy_mode}") || return 1
	elif [ "${quic_flag}" == "1" ];then
		echo_date "${log_prefix}UDP 443过滤规则：【${acl_desc}】屏蔽QUIC流量，按$(get_mode_name ${proxy_mode})处理海外UDP 443。"
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" ${source_rule} -p udp --dport 443 -$(get_jump_mode ${proxy_mode}) $(get_action_chain_for_family "${family}" "${proxy_mode}") || return 1
	else
		echo_date "${log_prefix}UDP 443过滤规则：【${acl_desc}】不屏蔽QUIC流量。"
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" ${source_rule} -p udp --dport 443 -j RETURN || return 1
	fi
}

apply_acl_quic_filter_rule() {
	apply_acl_quic_filter_rule_family 4 "$@"
}

apply_acl_quic_filter_rule6() {
	apply_acl_quic_filter_rule_family 6 "$@"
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
			fss_ipt_exec iptables -t nat -A SHADOWSOCKS ${source_rule} -p tcp $(factor $ports "-m multiport --dport") -$(get_jump_mode $proxy_mode) $(get_action_chain $proxy_mode)
			
			# 2 acl in OUTPUT（used by koolproxy）
			if [ -n "${ipaddr_hex}" ]; then
				fss_ipt_exec iptables -t nat -A SHADOWSOCKS_EXT -p tcp $(factor $ports "-m multiport --dport") -m mark --mark "$ipaddr_hex" -$(get_jump_mode $proxy_mode) $(get_action_chain $proxy_mode)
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
		local acl_nu=$(get_acl_rule_indexes)
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			if [ "${type}" == "4" ];then
				local dest_ipaddr=$(ifconfig br${VLAN_INDEX} | awk -F "inet addr:" 'NF > 1 {split($2, addr, " "); print addr[1]; exit}')
				[ -n "${dest_ipaddr}" ] || continue
			else
				local dest_ipaddr=$(ip -6 addr show dev br${VLAN_INDEX} scope global 2>/dev/null | awk '/inet6/{sub(/\/.*/, "", $2); print $2; exit}')
				if [ -z "${dest_ipaddr}" ];then
					echo_date "IPv6 DNS劫持：未获取到br${VLAN_INDEX}的IPv6地址，跳过该接口。"
					continue
				fi
			fi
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
								fss_ipt_exec "${iptab}" -t nat -A "${chain_prefix}_${VLAN_INDEX}" ${source_rule} -p udp -j RETURN || return 1
							else
								echo_date "IPv4 DNS劫持：ACL【${acl_label}】匹配条件不完整，跳过豁免。"
							fi
						else
							local source_rule6=$(get_acl_source_rule6 ${acl})
							if [ -n "${source_rule6}" ]; then
								fss_ipt_exec "${iptab}" -t nat -A "${chain_prefix}_${VLAN_INDEX}" ${source_rule6} -p udp -j RETURN || return 1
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
				fss_ipt_exec "${iptab}" -t nat -A "${chain_prefix}_${VLAN_INDEX}" -p udp -j DNAT --to "${dest_ipaddr}:53" || return 1
			else
				fss_ipt_exec "${iptab}" -t nat -A "${chain_prefix}_${VLAN_INDEX}" -p udp -j DNAT --to-destination "[${dest_ipaddr}]:53" || return 1
			fi
			# Leave LAN UDP DNS to the NAT chain, including its direct ACL exemptions.
			if [ "${mangle}" != "0" ]; then
				if [ -n "${FSS_IPT_BATCH_DIR:-}" ]; then
					fss_ipt_exec "${iptab}" -t mangle -I "${udp_chain}" -i "br${VLAN_INDEX}" -p udp --dport 53 -j RETURN || return 1
				elif ! ${iptab} -t mangle -C "${udp_chain}" -i "br${VLAN_INDEX}" -p udp --dport 53 -j RETURN >/dev/null 2>&1; then
					${iptab} -t mangle -I "${udp_chain}" -i "br${VLAN_INDEX}" -p udp --dport 53 -j RETURN || return 1
				fi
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

flush_ip6tables() {
	local restore_v6="/tmp/fss_ip6tables_flush.$$"
	local need_v6="0"
	local restore_v6_ok="0"
	if [ -d "/tmp/.xt" ];then
		export XTABLES_LIBDIR=/tmp/.xt
	fi

	: > "${restore_v6}" || true
	flush_iptables_restore_append ip6tables nat "SHADOWSOCKS6|3333|3334" "清除ip6tables nat规则..." "${restore_v6}" && need_v6="1"
	flush_iptables_restore_append ip6tables mangle "SHADOWSOCKS6|3333|3334|0x7" "清除ip6tables mangle规则..." "${restore_v6}" && need_v6="1"
	flush_iptables_restore_append ip6tables filter "SHADOWSOCKS6" "清除ip6tables filter规则..." "${restore_v6}" && need_v6="1"
	if [ "${need_v6}" = "1" ] && ip6tables-restore -n < "${restore_v6}" >/dev/null 2>&1; then
		restore_v6_ok="1"
	fi
	rm -f "${restore_v6}" >/dev/null 2>&1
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
	fss_init_acl_context
	if [ -d "/tmp/.xt" ]; then
		export XTABLES_LIBDIR=/tmp/.xt
	fi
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
	FSS_ACL_INDEXES_CACHE_SET=""
	FSS_ACL_INDEXES_CACHE="$(get_acl_rule_indexes)"
	FSS_ACL_INDEXES_CACHE_SET="1"
	until _start_iptables; do
		flush_iptables
		if [ "$retries" -eq 0 ]; then
			FSS_ACL_INDEXES_CACHE_SET=""
			FSS_ACL_INDEXES_CACHE=""
			echo_date "错误：写入iptables透明代理规则失败，正在回滚..."
			flush_ipset
			close_in_five flag 1
		fi
		echo_date "固件防火墙规则正在变化，稍后重试。"
		retries=$((retries-1))
		sleep 2
	done
	FSS_ACL_INDEXES_CACHE_SET=""
	FSS_ACL_INDEXES_CACHE=""
}

FSS_IPT_NL='
'

fss_ipt_batch_begin() {
	local family="$1"
	local dir="/tmp/fss_ipt_batch.${family}.$$"
	rm -rf "${dir}" >/dev/null 2>&1
	mkdir -p "${dir}" || return 1
	FSS_IPT_BATCH_DIR="${dir}"
	FSS_IPT_BATCH_CHAINS=""
	FSS_IPT_C_4_nat="" FSS_IPT_C_4_mangle="" FSS_IPT_C_4_filter=""
	FSS_IPT_R_4_nat="" FSS_IPT_R_4_mangle="" FSS_IPT_R_4_filter=""
	FSS_IPT_C_6_nat="" FSS_IPT_C_6_mangle="" FSS_IPT_C_6_filter=""
	FSS_IPT_R_6_nat="" FSS_IPT_R_6_mangle="" FSS_IPT_R_6_filter=""
}

fss_ipt_batch_end() {
	case "${FSS_IPT_BATCH_DIR:-}" in
	"") ;;
	*)
		rm -rf "${FSS_IPT_BATCH_DIR}" >/dev/null 2>&1
		FSS_IPT_BATCH_DIR=""
		FSS_IPT_BATCH_CHAINS=""
		FSS_IPT_C_4_nat="" FSS_IPT_C_4_mangle="" FSS_IPT_C_4_filter=""
		FSS_IPT_R_4_nat="" FSS_IPT_R_4_mangle="" FSS_IPT_R_4_filter=""
		FSS_IPT_C_6_nat="" FSS_IPT_C_6_mangle="" FSS_IPT_C_6_filter=""
		FSS_IPT_R_6_nat="" FSS_IPT_R_6_mangle="" FSS_IPT_R_6_filter=""
		;;
	esac
}

fss_ipt_exec() {
	local cmd="$1"
	case "${FSS_IPT_BATCH_DIR:-}" in
	"")
		"$@"
		return $?
		;;
	esac
	case "$2" in
	-t) ;;
	*)
		"$@"
		return $?
		;;
	esac
	local family="4"
	case "${cmd}" in
	ip6tables) family="6" ;;
	esac
	local table="$3"
	shift 3
	case "$1" in
	-A|-I)
		case "${family}:${table}" in
		4:nat)    FSS_IPT_R_4_nat="${FSS_IPT_R_4_nat}$*${FSS_IPT_NL}" ;;
		4:mangle) FSS_IPT_R_4_mangle="${FSS_IPT_R_4_mangle}$*${FSS_IPT_NL}" ;;
		4:filter) FSS_IPT_R_4_filter="${FSS_IPT_R_4_filter}$*${FSS_IPT_NL}" ;;
		6:nat)    FSS_IPT_R_6_nat="${FSS_IPT_R_6_nat}$*${FSS_IPT_NL}" ;;
		6:mangle) FSS_IPT_R_6_mangle="${FSS_IPT_R_6_mangle}$*${FSS_IPT_NL}" ;;
		6:filter) FSS_IPT_R_6_filter="${FSS_IPT_R_6_filter}$*${FSS_IPT_NL}" ;;
		*)        "${cmd}" -t "${table}" "$@" ;;
		esac
		;;
	*)
		"${cmd}" -t "${table}" "$@"
		;;
	esac
}

fss_ipt_batch_commit() {
	local family="$1"
	local restore_bin="iptables-restore"
	local restore_file="${FSS_IPT_BATCH_DIR}/${family}.restore"
	local err_file="${FSS_IPT_BATCH_DIR}/${family}.err"
	local table="" cdata="" rdata=""
	[ "${family}" = "6" ] && restore_bin="ip6tables-restore"

	{
		for table in nat mangle filter; do
			case "${family}:${table}" in
			4:nat)    cdata="${FSS_IPT_C_4_nat}";    rdata="${FSS_IPT_R_4_nat}" ;;
			4:mangle) cdata="${FSS_IPT_C_4_mangle}"; rdata="${FSS_IPT_R_4_mangle}" ;;
			4:filter) cdata="${FSS_IPT_C_4_filter}"; rdata="${FSS_IPT_R_4_filter}" ;;
			6:nat)    cdata="${FSS_IPT_C_6_nat}";    rdata="${FSS_IPT_R_6_nat}" ;;
			6:mangle) cdata="${FSS_IPT_C_6_mangle}"; rdata="${FSS_IPT_R_6_mangle}" ;;
			6:filter) cdata="${FSS_IPT_C_6_filter}"; rdata="${FSS_IPT_R_6_filter}" ;;
			esac
			case "${cdata}${rdata}" in
			"") continue ;;
			esac
			printf '__TABLE__ %s\n%s__RULES__\n%s__END__\n' "${table}" "${cdata}" "${rdata}"
		done
	} | awk '
		$1 == "__TABLE__" {
			table = $2
			printf "*%s\n", table
			nc = 0
			mode = 1
			next
		}
		$0 == "__RULES__" {
			for (i = 1; i <= nc; i++) printf "-F %s\n", chains[i]
			mode = 2
			next
		}
		$0 == "__END__" {
			print "COMMIT"
			mode = 0
			next
		}
		mode == 1 && $0 != "" && !cseen[table, $0]++ {
			chains[++nc] = $0
			printf ":%s - [0:0]\n", $0
		}
		mode == 2 && $0 != "" && !rseen[table, $0]++ { print }
	' > "${restore_file}" || return 1

	[ -s "${restore_file}" ] || return 0
	if [ -d "/tmp/.xt" ]; then
		export XTABLES_LIBDIR=/tmp/.xt
	fi
	if ! "${restore_bin}" -n < "${restore_file}" >/dev/null 2>"${err_file}"; then
		local err_msg=""
		err_msg=$(head -n 2 "${err_file}" 2>/dev/null | tr '\n' ' ')
		[ -n "${err_msg}" ] && echo_date "⚠️${restore_bin} 批量写入失败：${err_msg}"
		return 1
	fi
	return 0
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
	case "${FSS_IPT_BATCH_DIR:-}" in
	"") ;;
	*)
		local family="4"
		case "${cmd}" in
		ip6tables) family="6" ;;
		esac
		case " ${FSS_IPT_BATCH_CHAINS} " in
		*" ${family}:${table}:${chain} "*)
			return 0
			;;
		esac
		FSS_IPT_BATCH_CHAINS="${FSS_IPT_BATCH_CHAINS} ${family}:${table}:${chain}"
		case "${family}:${table}" in
		4:nat)    FSS_IPT_C_4_nat="${FSS_IPT_C_4_nat}${chain}${FSS_IPT_NL}" ;;
		4:mangle) FSS_IPT_C_4_mangle="${FSS_IPT_C_4_mangle}${chain}${FSS_IPT_NL}" ;;
		4:filter) FSS_IPT_C_4_filter="${FSS_IPT_C_4_filter}${chain}${FSS_IPT_NL}" ;;
		6:nat)    FSS_IPT_C_6_nat="${FSS_IPT_C_6_nat}${chain}${FSS_IPT_NL}" ;;
		6:mangle) FSS_IPT_C_6_mangle="${FSS_IPT_C_6_mangle}${chain}${FSS_IPT_NL}" ;;
		6:filter) FSS_IPT_C_6_filter="${FSS_IPT_C_6_filter}${chain}${FSS_IPT_NL}" ;;
		esac
		return 0
		;;
	esac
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
	case "$1" in
	-A)
		case "${FSS_IPT_BATCH_DIR:-}" in
		"")
			local chain="$2"
			shift 2
			if ! ${cmd} -t "$table" -C "$chain" "$@" >/dev/null 2>&1; then
				${cmd} -t "$table" -A "$chain" "$@" >/dev/null 2>&1 || return 1
			fi
			;;
		*)
			fss_ipt_exec "${cmd}" -t "${table}" "$@"
			return $?
			;;
		esac
		;;
	*)
		echo "append_if_not_exists 需要以 -A 开头的参数" >&2
		return 1
		;;
	esac
}

insert_if_not_exists() {
	local table="$1"
	shift
	case "$1" in
	-I)
		case "${FSS_IPT_BATCH_DIR:-}" in
		"")
			local chain="$2"
			shift 2
			if ! iptables -t "$table" -C "$chain" "$@" >/dev/null 2>&1; then
				iptables -t "$table" -I "$chain" "$@"
			fi
			;;
		*)
			fss_ipt_exec iptables -t "${table}" "$@"
			return $?
			;;
		esac
		;;
	*)
		echo "insert_if_not_exists 需要以 -I 开头的参数" >&2
		return 1
		;;
	esac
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

init_shunt_chain() {
	local family="$1"
	local port="${2:-3333}"
	local ingress_mode="$(get_shunt_ingress_mode)"
	local cmd="iptables"
	local chain="SHADOWSOCKS_SHU"
	local sfx=""
	local icmp_reject="icmp-port-unreachable"
	if [ "${family}" = "6" ]; then
		cmd="ip6tables"
		chain="SHADOWSOCKS6_SHU"
		sfx="6"
		icmp_reject="icmp6-port-unreachable"
		[ -n "${2:-}" ] || port="$(get_tproxy_port6)"
	fi

	ensure_chain_with_cmd "${cmd}" nat "${chain}" || return 1
	ensure_chain_with_cmd "${cmd}" mangle "${chain}" || return 1
	ensure_chain_with_cmd "${cmd}" filter "${chain}" || return 1
	if [ "${ingress_mode}" = "5" ]; then
		append_if_not_exists_with_cmd "${cmd}" nat -A "${chain}" -p tcp -m set --match-set white_list${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" nat -A "${chain}" -p tcp -j REDIRECT --to-ports "${port}" || return 1
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" -p udp -m set --match-set white_list${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" -p udp -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" -p udp -m set --match-set white_list${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" -p udp -j REJECT --reject-with "${icmp_reject}" || return 1
	else
		append_if_not_exists_with_cmd "${cmd}" nat -A "${chain}" -p tcp -m set --match-set black_list${sfx} dst -j REDIRECT --to-ports "${port}" || return 1
		append_if_not_exists_with_cmd "${cmd}" nat -A "${chain}" -p tcp -m set --match-set chnroute${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" nat -A "${chain}" -p tcp -m set --match-set white_list${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" nat -A "${chain}" -p tcp -j REDIRECT --to-ports "${port}" || return 1
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" -p udp -m set --match-set black_list${sfx} dst -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" -p udp -m set --match-set chnroute${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" -p udp -m set --match-set white_list${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" mangle -A "${chain}" -p udp -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" -p udp -m set --match-set black_list${sfx} dst -j REJECT --reject-with "${icmp_reject}" || return 1
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" -p udp -m set --match-set chnroute${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" -p udp -m set --match-set white_list${sfx} dst -j RETURN || return 1
		append_if_not_exists_with_cmd "${cmd}" filter -A "${chain}" -p udp -j REJECT --reject-with "${icmp_reject}" || return 1
	fi
}

init_shunt_chain_v4() {
	init_shunt_chain 4 3333
}

init_shunt_chain_v6() {
	init_shunt_chain 6 "${1:-$(get_tproxy_port6)}"
}

fss_ipt_init_mode_chains() {
	local family="$1"
	local port="$2"
	local cmd="iptables"
	local p="SHADOWSOCKS"
	local s=""
	local icmp_reject="icmp-port-unreachable"
	if [ "${family}" = "6" ]; then
		cmd="ip6tables"
		p="SHADOWSOCKS6"
		s="6"
		icmp_reject="icmp6-port-unreachable"
	fi

	# nat mode chains
	ensure_chain_with_cmd "${cmd}" nat "${p}_GLO" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GLO" -p tcp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GLO" -p tcp -j REDIRECT --to-ports "${port}" || return 1

	ensure_chain_with_cmd "${cmd}" nat "${p}_GFW" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GFW" -p tcp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GFW" -p tcp -m set --match-set black_list${s} dst -j REDIRECT --to-ports "${port}" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GFW" -p tcp -m set --match-set gfwlist${s} dst -j REDIRECT --to-ports "${port}" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GFW" -p tcp -m set --match-set router${s} dst -j REDIRECT --to-ports "${port}" || return 1

	ensure_chain_with_cmd "${cmd}" nat "${p}_CHN" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_CHN" -p tcp -m set --match-set black_list${s} dst -j REDIRECT --to-ports "${port}" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_CHN" -p tcp -m set --match-set chnroute${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_CHN" -p tcp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_CHN" -p tcp -j REDIRECT --to-ports "${port}" || return 1

	ensure_chain_with_cmd "${cmd}" nat "${p}_GAM" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GAM" -p tcp -m set --match-set black_list${s} dst -j REDIRECT --to-ports "${port}" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GAM" -p tcp -m set --match-set chnroute${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GAM" -p tcp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_GAM" -p tcp -j REDIRECT --to-ports "${port}" || return 1

	ensure_chain_with_cmd "${cmd}" nat "${p}_HOM" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_HOM" -p tcp -m set --match-set black_list${s} dst -j REDIRECT --to-ports "${port}" || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_HOM" -p tcp -m set --match-set gfwlist${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" nat -A "${p}_HOM" -p tcp -m set --match-set white_list${s} dst -j RETURN || return 1

	# mangle UDP mode chains
	ensure_chain_with_cmd "${cmd}" mangle "${p}_GFW" || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GFW" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GFW" -p udp -m set --match-set black_list${s} dst -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GFW" -p udp -m set --match-set gfwlist${s} dst -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GFW" -p udp -m set --match-set router${s} dst -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1

	ensure_chain_with_cmd "${cmd}" mangle "${p}_CHN" || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_CHN" -p udp -m set --match-set black_list${s} dst -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_CHN" -p udp -m set --match-set chnroute${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_CHN" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_CHN" -p udp -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1

	ensure_chain_with_cmd "${cmd}" mangle "${p}_GAM" || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GAM" -p udp -m set --match-set black_list${s} dst -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GAM" -p udp -m set --match-set chnroute${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GAM" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GAM" -p udp -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1

	ensure_chain_with_cmd "${cmd}" mangle "${p}_GLO" || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GLO" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_GLO" -p udp -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1

	ensure_chain_with_cmd "${cmd}" mangle "${p}_HOM" || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_HOM" -p udp -m set --match-set black_list${s} dst -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_HOM" -p udp -m set --match-set gfwlist${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_HOM" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" mangle -A "${p}_HOM" -p udp -j TPROXY --on-port "${port}" --tproxy-mark 0x07 || return 1

	# filter UDP 443 mode chains
	ensure_chain_with_cmd "${cmd}" filter "${p}_GFW" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GFW" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GFW" -p udp -m set --match-set black_list${s} dst -j REJECT --reject-with "${icmp_reject}" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GFW" -p udp -m set --match-set gfwlist${s} dst -j REJECT --reject-with "${icmp_reject}" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GFW" -p udp -m set --match-set router${s} dst -j REJECT --reject-with "${icmp_reject}" || return 1

	ensure_chain_with_cmd "${cmd}" filter "${p}_CHN" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_CHN" -p udp -m set --match-set black_list${s} dst -j REJECT --reject-with "${icmp_reject}" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_CHN" -p udp -m set --match-set chnroute${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_CHN" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_CHN" -p udp -j REJECT --reject-with "${icmp_reject}" || return 1

	ensure_chain_with_cmd "${cmd}" filter "${p}_GAM" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GAM" -p udp -m set --match-set black_list${s} dst -j REJECT --reject-with "${icmp_reject}" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GAM" -p udp -m set --match-set chnroute${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GAM" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GAM" -p udp -j REJECT --reject-with "${icmp_reject}" || return 1

	ensure_chain_with_cmd "${cmd}" filter "${p}_GLO" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GLO" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_GLO" -p udp -j REJECT --reject-with "${icmp_reject}" || return 1

	ensure_chain_with_cmd "${cmd}" filter "${p}_HOM" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_HOM" -p udp -m set --match-set black_list${s} dst -j REJECT --reject-with "${icmp_reject}" || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_HOM" -p udp -m set --match-set gfwlist${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_HOM" -p udp -m set --match-set white_list${s} dst -j RETURN || return 1
	append_if_not_exists_with_cmd "${cmd}" filter -A "${p}_HOM" -p udp -j REJECT --reject-with "${icmp_reject}" || return 1

	if [ "${family}" = "6" ]; then
		echo_date "创建IPv6 xray分流模式专用链，入口策略：$( [ "$(get_shunt_ingress_mode)" = "5" ] && echo 全量引流 || echo 大陆白名单引流 )"
	else
		echo_date "创建xray分流模式专用链，入口策略：$( [ "$(get_shunt_ingress_mode)" = "5" ] && echo 全量引流 || echo 大陆白名单引流 )"
	fi
	init_shunt_chain "${family}" "${port}" || return 1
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
	echo_date "写入iptables规则到nat/mangle/filter表中..."
	local VLAN_INDEXS=$(ifconfig | awk '/^br[0-9]+[ \t]/{print substr($1,3)}')

	#-----------------------FOR TPROXY---------------------
	load_tproxy
	if [ -z "$(ip rule show table 310 2>/dev/null)" ];then
		ip rule add fwmark 0x07 table 310
	fi
	if [ -z "$(ip route show table 310 2>/dev/null)" ];then
		ip route add local 0.0.0.0/0 dev lo table 310
	fi

	fss_ipt_batch_begin 4 || return 1

	# 创建SHADOWSOCKS主链及基础豁免规则
	ensure_chain nat SHADOWSOCKS || { fss_ipt_batch_end; return 1; }
	if [ "$ss_basic_dns_hijack" == "1" ]; then
		for VLAN_INDEX in $VLAN_INDEXS
		do
			ensure_chain nat SHADOWSOCKS_DNS_${VLAN_INDEX} || { fss_ipt_batch_end; return 1; }
		done
	fi
	ensure_chain nat SHADOWSOCKS_EXT || { fss_ipt_batch_end; return 1; }
	append_if_not_exists nat -A SHADOWSOCKS -p tcp -m set --match-set ignlist dst -j RETURN || { fss_ipt_batch_end; return 1; }
	append_if_not_exists nat -A SHADOWSOCKS_EXT -p tcp -m set --match-set ignlist dst -j RETURN || { fss_ipt_batch_end; return 1; }

	ensure_chain mangle SHADOWSOCKS || { fss_ipt_batch_end; return 1; }
	append_if_not_exists mangle -A SHADOWSOCKS -p udp -m set --match-set ignlist dst -j RETURN || { fss_ipt_batch_end; return 1; }

	ensure_chain filter SHADOWSOCKS || { fss_ipt_batch_end; return 1; }
	append_if_not_exists filter -A SHADOWSOCKS -p udp -m set --match-set ignlist dst -j RETURN || { fss_ipt_batch_end; return 1; }

	# 创建各代理模式专用链（GLO/GFW/CHN/GAM/HOM/SHU across nat/mangle/filter）
	fss_ipt_init_mode_chains 4 3333 || { fss_ipt_batch_end; return 1; }

	#-------------------------------------------------------
	# 局域网访问控制、QUIC屏蔽与DNS劫持
	lan_access_control $1 || { fss_ipt_batch_end; return 1; }
	apply_quic_block || { fss_ipt_batch_end; return 1; }
	dns_hijack_control 4 || { fss_ipt_batch_end; return 1; }

	#-----------------------FOR ROUTER---------------------
	if [ "${ss_basic_mode}" != "6" ];then
		append_if_not_exists nat -A OUTPUT -p tcp -m set --match-set router dst -j REDIRECT --to-ports 3333 || { fss_ipt_batch_end; return 1; }
		append_if_not_exists mangle -A OUTPUT -p udp -m set --match-set router dst -m udp --dport 53 -j MARK --set-mark 0x7/0xffffffff || { fss_ipt_batch_end; return 1; }
	fi
	append_if_not_exists nat -A OUTPUT -p tcp -m mark --mark "$ip_prefix_hex" -j SHADOWSOCKS_EXT || { fss_ipt_batch_end; return 1; }

	append_default_acl4 || { fss_ipt_batch_end; return 1; }

	# 重定所有流量到 SHADOWSOCKS
	KP_NU=$(iptables -nvL PREROUTING -t nat | awk 'NR>2 && /KOOLPROXY/{print NR-2; exit}')
	[ -z "${KP_NU}" ] && KP_NU=0
	INSET_NU=$((KP_NU + 1))
	fss_ipt_exec iptables -t nat -I PREROUTING "${INSET_NU}" -p tcp -j SHADOWSOCKS || { fss_ipt_batch_end; return 1; }

	if [ "${mangle}" != "0" ]; then
		append_if_not_exists mangle -A PREROUTING -p udp -j SHADOWSOCKS || { fss_ipt_batch_end; return 1; }
	fi

	# FOR FILTER
	insert_if_not_exists filter -I FORWARD 1 -p udp --dport 443 -j SHADOWSOCKS || { fss_ipt_batch_end; return 1; }

	if [ "$ss_basic_dns_hijack" == "1" ]; then
		echo_date "开启DNS劫持功能，防止DNS污染..."
		local INSET_NU_DNS=$((INSET_NU + 1))
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			fss_ipt_exec iptables -t nat -I PREROUTING "${INSET_NU_DNS}" -i br${VLAN_INDEX} -p udp -m udp --dport 53 -j SHADOWSOCKS_DNS_${VLAN_INDEX} || { fss_ipt_batch_end; return 1; }
			INSET_NU_DNS=$((INSET_NU_DNS + 1))
		done
	else
		echo_date "DNS劫持功能未开启，建议开启！"
	fi

	# QOS开启的情况下
	if iptables -t mangle -S 2>/dev/null | awk '
		{
			s = $0
			while (sub(/QOSO/, "", s)) qoso++
			if (!first_a && $0 ~ /A QOSO/) {
				first_a = 1
				if ($0 ~ /RETURN/) has_ret = 1
			}
		}
		END { exit !(qoso > 1 && !has_ret) }
	'; then
		fss_ipt_exec iptables -t mangle -I QOSO0 -m mark --mark "$ip_prefix_hex" -j RETURN || { fss_ipt_batch_end; return 1; }
	fi

	fss_ipt_batch_commit 4 || { fss_ipt_batch_end; return 1; }
	fss_ipt_batch_end

	if ipv6_proxy_enabled; then
		if ! _start_ipv6_iptables; then
			fallback_ipv6_proxy_to_ipv4 || return 1
		fi
	fi
}

_start_ipv6_iptables() {
	echo_date "写入ip6tables规则到ipv6 nat/mangle/filter表中..."

	resolve_ipv6_default_acl

	local tproxy_port6="$(get_tproxy_port6)"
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

	#-----------------------FOR TPROXY UDP---------------------
	load_tproxy
	if [ -z "$(ip -6 rule show table 310 2>/dev/null | grep "fwmark 0x7")" ];then
		ip -6 rule add fwmark 0x07 table 310 >/dev/null 2>&1 || return 1
	fi
	if [ -z "$(ip -6 route show table 310 2>/dev/null | grep "^local ::/0 dev lo")" ];then
		ip -6 route add local ::/0 dev lo table 310 >/dev/null 2>&1 || return 1
	fi

	fss_ipt_batch_begin 6 || return 1

	#-----------------------BASIC CHAINS---------------------
	ensure_chain6 nat SHADOWSOCKS6 || { fss_ipt_batch_end; return 1; }
	append_if_not_exists6 nat -A SHADOWSOCKS6 -p tcp -m set --match-set ignlist6 dst -j RETURN || { fss_ipt_batch_end; return 1; }
	if [ "$ss_basic_dns_hijack" == "1" ]; then
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			ensure_chain6 nat SHADOWSOCKS6_DNS_${VLAN_INDEX} || { fss_ipt_batch_end; return 1; }
		done
	fi

	ensure_chain6 mangle SHADOWSOCKS6 || { fss_ipt_batch_end; return 1; }
	append_if_not_exists6 mangle -A SHADOWSOCKS6 -p udp -m set --match-set ignlist6 dst -j RETURN || { fss_ipt_batch_end; return 1; }

	ensure_chain6 filter SHADOWSOCKS6 || { fss_ipt_batch_end; return 1; }
	append_if_not_exists6 filter -A SHADOWSOCKS6 -p udp -m set --match-set ignlist6 dst -j RETURN || { fss_ipt_batch_end; return 1; }

	fss_ipt_init_mode_chains 6 "${tproxy_port6}" || { fss_ipt_batch_end; return 1; }

	append_client_acl6 || { fss_ipt_batch_end; return 1; }

	fss_ipt_exec ip6tables -t nat -I PREROUTING 1 -p tcp -j SHADOWSOCKS6 || { fss_ipt_batch_end; return 1; }

	if [ "$ss_basic_dns_hijack" == "1" ]; then
		echo_date "开启IPv6 DNS劫持功能，防止IPv6 DNS污染..."
		dns_hijack_control 6 || { fss_ipt_batch_end; return 1; }
		local INSET_NU_DNS6=1
		for VLAN_INDEX in ${VLAN_INDEXS}
		do
			local br_ipv6=$(ip -6 addr show dev br${VLAN_INDEX} scope global 2>/dev/null | awk '/inet6/{print $2; exit}')
			[ -z "${br_ipv6}" ] && continue
			fss_ipt_exec ip6tables -t nat -I PREROUTING "${INSET_NU_DNS6}" -i br${VLAN_INDEX} -p udp -m udp --dport 53 -j SHADOWSOCKS6_DNS_${VLAN_INDEX} || { fss_ipt_batch_end; return 1; }
			INSET_NU_DNS6=$((INSET_NU_DNS6 + 1))
		done
	else
		echo_date "IPv6 DNS劫持功能未开启，建议开启！"
	fi

	if [ "${ss_basic_mode}" != "6" ];then
		append_if_not_exists6 nat -A OUTPUT -p tcp -m set --match-set router6 dst -j REDIRECT --to-ports "${tproxy_port6}" || { fss_ipt_batch_end; return 1; }
		append_if_not_exists6 mangle -A OUTPUT -p udp -m set --match-set router6 dst -m udp --dport 53 -j MARK --set-mark 0x7/0xffffffff || { fss_ipt_batch_end; return 1; }
	fi

	if [ "${mangle}" != "0" ];then
		append_if_not_exists6 mangle -A PREROUTING -p udp -j SHADOWSOCKS6 || { fss_ipt_batch_end; return 1; }
	fi

	fss_ipt_exec ip6tables -t filter -I FORWARD 1 -p udp --dport 443 -j SHADOWSOCKS6 || { fss_ipt_batch_end; return 1; }

	fss_ipt_batch_commit 6 || { fss_ipt_batch_end; return 1; }
	fss_ipt_batch_end
	return 0
}
