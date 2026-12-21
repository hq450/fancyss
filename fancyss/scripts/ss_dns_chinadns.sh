#!/bin/sh
# Lazy-loaded ChinaDNS-NG runtime module for fancyss (sourced on demand by ssconfig.sh)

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

# Only accept our own fixed-format generation token. Never use a path
# parsed from a resolver config as the target of a flush or rollback.
chinadns_joint_cache_suffix() {
	[ -r "$1" ] || return 0
	awk '$1=="#" && $2=="FSS_JOINT" && length($3)==32 && $3~/^[0-9a-f]+$/ {print ".joint-" $3; exit}' "$1"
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
		echo "cache-db /tmp/chinadns_cache.db${chng_cache_suffix:-}"
	fi
	echo ""
	echo "# verdict 缓存 (用于 tag:none 域名)"
	if [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
		echo "verdict-cache 0"
	else
		echo "verdict-cache ${CHNG_VERDICT_SIZE}"
		echo "verdict-cache-db /tmp/chinadns_verdict_cache.db${chng_cache_suffix:-}"
	fi
	echo "# === FANCYSS_CHNG_CACHE_END ==="
}

chinadns_resolve_airport_host_ip() {
	local host="${1:-}"
	local dns_srv=""
	local resolved=""
	local cache_file="${FSS_CHINADNS_AIRPORT_RESOLVE_CACHE:-}"
	local _ch="" _cip=""
	[ -n "${host}" ] || return 1
	if [ -n "${cache_file}" ] && [ -r "${cache_file}" ]; then
		while IFS=' ' read -r _ch _cip; do
			if [ "${_ch}" = "${host}" ]; then
				[ "${_cip}" = "-" ] && return 1
				if fss_dns_is_ip_literal "${_cip}" 2>/dev/null; then
					printf '%s\n' "${_cip}"
					return 0
				fi
			fi
		done < "${cache_file}"
	fi
	for dns_srv in "${ISP_DNS1:-}" "223.5.5.5" "119.29.29.29"; do
		[ -n "${dns_srv}" ] || continue
		resolved="$(run dnsclient -4 -t 2 -i 0 "@${dns_srv}" "${host}" 2>/dev/null | head -n1)"
		if fss_dns_is_ip_literal "${resolved}" 2>/dev/null; then
			[ -n "${cache_file}" ] && printf '%s %s\n' "${host}" "${resolved}" >> "${cache_file}" 2>/dev/null || true
			printf '%s\n' "${resolved}"
			return 0
		fi
	done
	[ -n "${cache_file}" ] && printf '%s -\n' "${host}" >> "${cache_file}" 2>/dev/null || true
	return 1
}

chinadns_append_airport_groups() {
	local outfile="$1"
	local cdns_line="$2"
	local dry_run="${3:-0}"
	local sc_dir="${FSS_CHINADNS_SIDECAR_DIR:-/tmp}"
	local stage_dir="${sc_dir}/.fss_chng_ap_stage.$$"
	local tmp_blocks="${stage_dir}/blocks.conf"
	local sidecar_list="${stage_dir}/sidecars.list"
	local log_list="${stage_dir}/logs.txt"
	local targets=""
	local sep="$(printf '\037')"
	local idx=0
	local target_count=0
	local sidecar_port=7914
	local target_id="" airport_identity="" airport_label="" airport_plan=""
	local airport_domain_file="" urls_file=""
	local sc_name="" msg=""

	[ "${AIRPORT_DNS_ACTIVE}" = "1" ] || return 0
	targets="$(fss_airport_runtime_iter_targets_tsv 2>/dev/null)" || return 0
	[ -n "${targets}" ] || return 0

	rm -rf "${stage_dir}"
	mkdir -p "${stage_dir}" || return 1
	# Reuse caller-scoped cache across precheck->start_dns_x, or fall back to a per-call cache
	# inside stage_dir so repeated hostnames across policies/protocols only query dnsclient once.
	local FSS_CHINADNS_AIRPORT_RESOLVE_CACHE="${FSS_CHINADNS_AIRPORT_RESOLVE_CACHE:-${stage_dir}/resolve_cache.txt}"
	: > "${tmp_blocks}"
	: > "${sidecar_list}"
	: > "${log_list}"

	target_count="$(printf '%s\n' "${targets}" | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"

	# ChinaDNS-NG supports up to 20 custom groups (node/white/black/router/null use up to 5).
	# Up to 12 airport/policy strategy groups run natively in ChinaDNS-NG; above 12, consolidate into one lightweight smartdns sidecar.
	if [ "${target_count}" -gt 12 ]; then
		fss_require_dns_smartdns || { rm -rf "${stage_dir}"; return 1; }
		local sc_stage_file="${stage_dir}/smartdns_airport_sidecar_all.conf"
		cat > "${sc_stage_file}" <<-EOF
			bind 127.0.0.1:${sidecar_port}
			cache-size 256
			prefetch-domain no
			speed-check-mode none
			ca-file /etc/ssl/certs/ca-certificates.crt
		EOF
		[ "${ss_basic_node_ipv4_only}" = "1" ] && echo "force-AAAA-SOA yes" >> "${sc_stage_file}"
		local proto="" raw="" addr="" port="" host="" host_ip="" target_ip="" grp="" grp_srv=0
		while IFS="${sep}" read -r target_id airport_identity airport_label airport_plan airport_domain_file urls_file
		do
			[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] || continue
			if [ ! -s "${urls_file}" ]; then
				echo_date "⚠️ 机场【${airport_label:-${airport_identity}}】（${target_id}）专属 DNS 缺少上游配置，拒绝静默丢弃该专属组，请检查配置后重试。"
				rm -rf "${stage_dir}"
				return 1
			fi
			grp="$(smartdns_airport_group_name "${target_id}" 2>/dev/null)" || { rm -rf "${stage_dir}"; return 1; }
			printf 'domain-set -name %s -file %s\n' "${grp}" "${airport_domain_file}" >> "${sc_stage_file}"
			printf 'domain-rules /domain-set:%s/ -c none -n %s\n' "${grp}" "${grp}" >> "${sc_stage_file}"
			grp_srv=0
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
						printf 'server-https %s -group %s -exclude-default-group -host-ip %s\n' "${raw}" "${grp}" "${target_ip}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					elif [ -z "${host}" ]; then
						printf 'server-https %s -group %s -exclude-default-group\n' "${raw}" "${grp}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					fi
					;;
				tls)
					if [ -n "${target_ip}" ] && [ -n "${host}" ]; then
						printf 'server-tls %s:%s -group %s -exclude-default-group -host-ip %s\n' "${host}" "${port}" "${grp}" "${target_ip}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					elif [ -z "${host}" ] && [ -n "${addr}" ]; then
						printf 'server-tls %s -group %s -exclude-default-group\n' "${raw#tls://}" "${grp}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					fi
					;;
				quic)
					if [ -n "${target_ip}" ]; then
						printf 'server-quic %s -group %s -exclude-default-group -host-ip %s\n' "${raw}" "${grp}" "${target_ip}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					elif [ -z "${host}" ]; then
						printf 'server-quic %s -group %s -exclude-default-group\n' "${raw}" "${grp}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					fi
					;;
				tcp)
					if [ -n "${host}" ]; then
						if [ -n "${target_ip}" ]; then
							printf 'server-tcp %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "${target_ip}" "${port}")" "${grp}" >> "${sc_stage_file}"
							grp_srv=$((grp_srv + 1))
						fi
					elif [ -n "${addr}" ]; then
						printf 'server-tcp %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "${addr}" "${port}")" "${grp}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					fi
					;;
				udp)
					if [ -n "${host}" ]; then
						if [ -n "${target_ip}" ]; then
							printf 'server %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "${target_ip}" "${port}")" "${grp}" >> "${sc_stage_file}"
							grp_srv=$((grp_srv + 1))
						fi
					elif [ -n "${addr}" ]; then
						printf 'server %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "${addr}" "${port}")" "${grp}" >> "${sc_stage_file}"
						grp_srv=$((grp_srv + 1))
					fi
					;;
				esac
			done <<-EOF
			$(fss_airport_runtime_iter_dns_items_tsv_from_file "${urls_file}" 2>/dev/null)
			EOF
			if [ "${grp_srv}" -eq 0 ]; then
				echo_date "⚠️ 机场【${airport_label:-${airport_identity}}】（${target_id}）专属 DNS 上游引导失败（无可用 IPv4 上游地址），拒绝静默丢弃该专属组，请检查网络或专属 DNS 上游配置后重试。"
				rm -rf "${stage_dir}"
				return 1
			fi
		done <<-EOF
		${targets}
		EOF
		if [ -s "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}" ]; then
			printf 'ℹ️检测到 %s 组机场/域名专属 DNS 策略，启动统一旁路 smartdns（127.0.0.1:%s）以避免超过 chinadns-ng 自定义组上限。\n' "${target_count}" "${sidecar_port}" >> "${log_list}"
			printf 'smartdns_airport_sidecar_all.conf\n' >> "${sidecar_list}"
			cat >> "${tmp_blocks}" <<-EOF
				# 机场及域名策略专属节点域名（统一旁路 smartdns）
				group airport_1
				group-dnl ${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}
				group-upstream udp://127.0.0.1#${sidecar_port}
				group-ipset ignlist,ignlist6

			EOF
		fi
	else
		while IFS="${sep}" read -r target_id airport_identity airport_label airport_plan airport_domain_file urls_file
		do
			[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] || continue
			if [ ! -s "${urls_file}" ]; then
				echo_date "⚠️ 机场【${airport_label:-${airport_identity}}】（${target_id}）专属 DNS 缺少上游配置，拒绝静默丢弃该专属组，请检查配置后重试。"
				rm -rf "${stage_dir}"
				return 1
			fi
			idx=$((idx + 1))

			local native_list=""
			local sc_name_i="smartdns_airport_sidecar_${idx}.conf"
			local sc_stage_i="${stage_dir}/${sc_name_i}"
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
					if [ -n "${host}" ]; then
						target_ip="$(chinadns_resolve_airport_host_ip "${host}" 2>/dev/null || true)"
						[ -n "${target_ip}" ] && entry="${proto}://${target_ip}#${port}"
					elif [ -n "${addr}" ]; then
						entry="${proto}://${addr}#${port}"
					fi
					;;
				quic)
					target_ip=""
					[ -n "${host}" ] && target_ip="$(chinadns_resolve_airport_host_ip "${host}" 2>/dev/null || true)"
					if [ -z "${host}" ] || [ -n "${target_ip}" ]; then
						if [ "${sidecar_has}" = "0" ]; then
							cat > "${sc_stage_i}" <<-EOF
								bind 127.0.0.1:${sidecar_port}
								cache-size 256
								prefetch-domain no
								speed-check-mode none
							EOF
							[ "${ss_basic_node_ipv4_only}" = "1" ] && echo "force-AAAA-SOA yes" >> "${sc_stage_i}"
							sidecar_has=1
						fi
						if [ -n "${target_ip}" ]; then
							printf 'server-quic %s -host-ip %s\n' "${raw}" "${target_ip}" >> "${sc_stage_i}"
						else
							printf 'server-quic %s\n' "${raw}" >> "${sc_stage_i}"
						fi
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
				rm -f "${sc_stage_i}" >/dev/null 2>&1
				printf 'ℹ️机场【%s】（%s）专属 DNS 由 chinadns-ng 原生接管，无需启动 smartdns。\n' "${airport_label:-${airport_identity}}" "${target_id}" >> "${log_list}"
				cat >> "${tmp_blocks}" <<-EOF
					# 机场【${airport_label:-${airport_identity}}】（${target_id}）专属节点域名（chinadns-ng 原生）
					group airport_${idx}
					group-dnl ${airport_domain_file}
					group-upstream ${native_list}
					group-ipset ignlist,ignlist6

				EOF
			elif [ "${sidecar_has}" = "1" ] && [ -s "${sc_stage_i}" ]; then
				printf 'ℹ️机场【%s】（%s）专属 DNS 暂无法由 chinadns-ng 原生覆盖，启动极简旁路 smartdns（127.0.0.1:%s）。\n' "${airport_label:-${airport_identity}}" "${target_id}" "${sidecar_port}" >> "${log_list}"
				printf '%s\n' "${sc_name_i}" >> "${sidecar_list}"
				cat >> "${tmp_blocks}" <<-EOF
					# 机场【${airport_label:-${airport_identity}}】（${target_id}）专属节点域名（极简旁路 smartdns）
					group airport_${idx}
					group-dnl ${airport_domain_file}
					group-upstream udp://127.0.0.1#${sidecar_port}
					group-ipset ignlist,ignlist6

				EOF
				sidecar_port=$((sidecar_port + 1))
			else
				echo_date "⚠️ 机场【${airport_label:-${airport_identity}}】（${target_id}）专属 DNS 上游引导失败（无可用 IPv4 上游地址），拒绝静默丢弃该专属组，请检查网络或专属 DNS 上游配置后重试。"
				rm -rf "${stage_dir}"
				return 1
			fi
		done <<-EOF
		${targets}
		EOF
	fi

	if [ "${dry_run}" = "1" ]; then
		rm -rf "${stage_dir}"
		return 0
	fi

	# Preflight before touching the current airport sidecars. Reserve the
	# groups emitted later by chinadns_generate_runtime_conf as well.
	if [ -n "${od_dir:-}" ]; then
		if [ -f "$od_dir/regular.tokens" ]; then
			# Count the actual nonempty projections before touching the
			# airport sidecars. Reserving all three can reject a valid 20.
			{
				cat "$outfile" "$tmp_blocks" || return 1
				echo 'group white'
				echo 'group-dnl /tmp/white_list.txt'
				if [ "${ss_basic_block_resov:-0}" = 1 ]; then
					echo 'group null'
					echo 'group-dnl /tmp/block_list.txt'
				fi
			} >"$stage_dir/remaining" || return 1
			chinadns_attach_ondemand "$stage_dir/remaining" "$FDNS_LINE" "$od_dir" "" /koolshare/bin/chinadns-ng 0 ||
				{ rm -rf "$stage_dir"; return 1; }
		else
			{
				echo 'group white'
				[ "${ss_basic_block_resov:-0}" != 1 ] || echo 'group null'
				if [ -s "$od_dir/shunt_ondemand_domains.txt" ] || [ -s "$od_dir/shunt_ondemand_full.txt" ]; then echo 'group ondemand'; fi
			} >"$stage_dir/remaining" || return 1
			chinadns_group_budget "$outfile" "$tmp_blocks" "$stage_dir/remaining" || { rm -rf "$stage_dir"; return 1; }
		fi
	fi
	# Commit staged sidecars and append validated group blocks only after all groups succeed.
	local _stale_sc_pids=""
	_stale_sc_pids="$(ps w 2>/dev/null | awk '/[s]martdns.*smartdns_airport_sidecar_/{print $1}')"
	[ -n "${_stale_sc_pids}" ] && kill ${_stale_sc_pids} >/dev/null 2>&1 || true
	rm -f "${sc_dir}"/smartdns_airport_sidecar_*.conf >/dev/null 2>&1

	while IFS= read -r msg; do
		[ -n "${msg}" ] && echo_date "${msg}"
	done < "${log_list}"

	while IFS= read -r sc_name; do
		[ -n "${sc_name}" ] && [ -s "${stage_dir}/${sc_name}" ] || continue
		mv -f "${stage_dir}/${sc_name}" "${sc_dir}/${sc_name}" || { rm -rf "${stage_dir}"; return 1; }
		run_bg smartdns -f -p - -c "${sc_dir}/${sc_name}"
	done < "${sidecar_list}"

	if [ -s "${tmp_blocks}" ]; then
		cat "${tmp_blocks}" >> "${outfile}" || { rm -rf "${stage_dir}"; return 1; }
	fi
	rm -rf "${stage_dir}"
	return 0
}

# Count actual registered names, including proxy-group references. Repeated
# declarations and the two built-in upstreams do not consume extra slots.
chinadns_group_budget() {
	awk '
		function group(g) {
			if (g!="" && g!="chn" && g!="gfw" && g!="none" && !seen[g]++) n++
		}
		$1=="group" { group($2) }
		$1=="proxy-group" { count=split($2,a,","); for(i=1;i<=count;i++) group(a[i]) }
		END { if (n>20) { print "ChinaDNS-NG 自定义组 " n " 个，超过上限 20。" >"/dev/stderr"; exit 1 } }
	' "$@"
}

# The caller passes a verified B17 directory, the actual FDNS_LINE, and
# optionally the private B15 physical set map. Never import ordinary.tokens.
chinadns_attach_ondemand() {
	local conf="$1" fdns="$2" od="$3" map="$4" core="${5:-/koolshare/bin/chinadns-ng}"
	local next="$conf.od.$$" suffix="$od/shunt_ondemand_domains.txt" exact="$od/shunt_ondemand_full.txt"
	local v4="" v6="" names="" filter=0 feature=""
	[ -s "$conf" ] && [ -r "$od/receipt.json" ] && [ -f "$suffix" ] && [ -f "$exact" ] || return 1
	jq -e '.ok and (.sets|type=="array")' "$od/receipt.json" >/dev/null || return 1
	if [ -f "$od/regular.tokens" ] && { [ -z "$map" ] || jq -e '.v4.sets.gfwlist' "$map" >/dev/null; }; then
		type fss_dns_joint >/dev/null 2>&1 || . /koolshare/scripts/ss_dns_joint.sh || return 1
		fss_dns_joint china "$conf" "$od" "$map" "$core" "${6:-1}" "$fdns"
		return
	fi
	if [ ! -s "$suffix" ] && [ ! -s "$exact" ]; then
		chinadns_group_budget "$conf"
		return
	fi
	[ -n "$fdns" ] && [ -x "$core" ] || return 1
	feature=$("$core" -h 2>&1) || return 1
	case "$feature" in *--group-ipset-on-hit*) ;; *) return 1 ;; esac
	if [ -s "$exact" ]; then case "$feature" in *--group-dnl-exact*) ;; *) return 1 ;; esac; fi
	# The suffix index can hold eight labels; never silently truncate.
	awk -F. 'NF>8 || NF==0 {exit 1}' "$suffix" || return 1
	if jq -e '.sets[]|select(.name=="shunt_od_dyn")' "$od/receipt.json" >/dev/null; then
		v4=shunt_od_dyn
		if [ -n "$map" ]; then v4=$(jq -er '.v4.sets.shunt_od_dyn' "$map") || return 1; fi
	fi
	if [ "${6:-1}" = 1 ] && jq -e '.sets[]|select(.name=="shunt_od_dyn6")' "$od/receipt.json" >/dev/null; then
		v6=shunt_od_dyn6
		if [ -n "$map" ]; then v6=$(jq -er '.v6.sets.shunt_od_dyn6' "$map") || return 1; fi
	fi
	[ -n "$v4$v6" ] || return 1
	case "$v4$v6" in *[!a-zA-Z0-9_.-]*) return 1 ;; esac
	names=$v4
	[ -z "$v6" ] || names="${v4:-null},$v6"
	if [ -z "$v6" ] || jq -e '.filterOnDemandAAAA' "$od/receipt.json" >/dev/null; then filter=1; fi
	# Register before node, airport, white and null, retaining their priority.
	awk '
		$1=="group" && $2=="ondemand" {exit 1}
		$1=="proxy-group" {print "proxy-group ondemand," $2; found=1; next}
		{print}
		END {if(!found)exit 1}
	' "$conf" >"$next" || { rm -f "$next"; return 1; }
	{
		echo "group ondemand"
		if [ -s "$suffix" ]; then echo "group-dnl $suffix"; fi
		if [ -s "$exact" ]; then echo "group-dnl-exact $exact"; fi
		printf 'group-upstream %s\n' "$fdns"
		echo "group-ipset $names"
		echo "group-ipset-on-hit"
		if [ "$filter" = 1 ]; then echo "no-ipv6 tag:ondemand"; fi
	} >>"$next" && chinadns_group_budget "$next" && mv -f "$next" "$conf" || {
		rm -f "$next"
		return 1
	}
}

chinadns_generate_runtime_conf(){
	local od_dir="${2:-${FSS_CHINADNS_OD_DIR:-}}"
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
		# 监听地址和端口（同时监听 UDP 与 TCP，避免 dnsmasq 或客户端 TCP DNS 查询被断开）
		bind-addr ::
		bind-port ${chng_bind_port}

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
	chinadns_append_airport_groups "${chng_conf}" "${CDNS_LINE}" || {
		rm -f "${chng_conf}"
		return 1
	}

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
		fss_dbus_set_if_diff "ss_basic_internet6_flag" "0"
		cat >>"${chng_conf}" <<-EOF
			# ipv6请求行为：全部过滤
			no-ipv6
		EOF
	else
		fss_dbus_set_if_diff "ss_basic_internet6_flag" "1"
		local chng_drop_direc="${ss_basic_chng_ipv6_drop_direc}"
		local chng_drop_proxy="${ss_basic_chng_ipv6_drop_proxy}"
		local chng_no_ipv6_rules=""
		local chng_no_ipv6_desc=""
		if ipv6_proxy_enabled; then
			chng_drop_proxy="0"
			echo_date "检测到IPv6透明代理已开启，代理域名的AAAA过滤将自动关闭。"
		elif [ -f /tmp/.fss_ipv6_proxy_deferred ]; then
			chng_drop_proxy="1"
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
	if [ -n "$od_dir" ]; then
		local od_v6=0
		if [ "${INTERNET6:-0}" = 1 ] && ipv6_proxy_enabled; then od_v6=1; fi
		chinadns_attach_ondemand "$chng_conf" "$FDNS_LINE" "$od_dir" "" /koolshare/bin/chinadns-ng "$od_v6" || return 1
	fi
	[ -s "${chng_conf}" ]
}

start_chinadns_ng(){
	local chng_conf="/tmp/chinadns_ng.conf"
	local chng_tmp="${chng_conf}.$$"
	chinadns_generate_runtime_conf "${chng_tmp}" || {
		rm -f "${chng_tmp}"
		return 1
	}
	mv -f "${chng_tmp}" "${chng_conf}" || {
		rm -f "${chng_tmp}"
		return 1
	}
	echo_date "🆗 chinadns-ng配置文件生成完毕，位于/tmp/chinadns_ng.conf"
	echo_date "⚡️ 开启chinadns-ng，用于所有域名的DNS解析..."
	local generation="$(chinadns_joint_cache_suffix "$chng_conf")"
	rm -rf /tmp/chinadns@cache.db >/dev/null 2>&1
	rm -rf /tmp/chinadns@verdict-cache.db >/dev/null 2>&1
	if [ "${CHNG_CACHE_PERSIST}" != "1" ] || [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
		rm -f "/tmp/chinadns_cache.db$generation" >/dev/null 2>&1
	fi
	if [ "${CHNG_VERDICT_PERSIST}" != "1" ] || [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
		rm -f "/tmp/chinadns_verdict_cache.db$generation" >/dev/null 2>&1
	fi
	rm -rf /tmp/chinadns_log.txt >/dev/null 2>&1

	local pkg_arch="$(get_pkg_arch)"
	local pkg_type="$(get_pkg_type)"
	local pkg_exta="$(get_pkg_exta)"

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
	local _chng_pid=$!

	local _chng_wait_port="7913"
	[ "${ss_basic_dns_serverx}" = "1" ] && _chng_wait_port="53"
	fss_wait_service --bin chinadns-ng --port "${_chng_wait_port}" --proto udp --pid "${_chng_pid}" --verbose
	echo_date "---------------------------------------------------------"
}

chinadns_wait_tcp_udp_ready() {
	local wait_port="$1" watch_pid="${2:-}"
	if [ -n "${watch_pid}" ]; then
		fss_wait_service --bin chinadns-ng --port "${wait_port}" --proto udp --pid "${watch_pid}" --soft >/dev/null 2>&1 || return $?
		fss_wait_service --bin chinadns-ng --port "${wait_port}" --proto tcp --pid "${watch_pid}" --soft >/dev/null 2>&1 || return $?
	else
		fss_wait_service --bin chinadns-ng --port "${wait_port}" --proto udp --soft >/dev/null 2>&1 || return $?
		fss_wait_service --bin chinadns-ng --port "${wait_port}" --proto tcp --soft >/dev/null 2>&1 || return $?
	fi
	return 0
}

chinadns_replace_cache_block() {
	local conf="$1" block_file="$2" new_conf="$3"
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
}

reload_chinadns_cache() {
	local op="${1:-apply}"
	local target_domain="${2:-}"
	local conf="${FSS_CHINADNS_CONF:-/tmp/chinadns_ng.conf}"
	local cache_db="${FSS_CHINADNS_CACHE_DB:-/tmp/chinadns_cache.db}"
	local cache_db_dump="${FSS_CHINADNS_CACHE_DUMP:-/tmp/chinadns@cache.db}"
	local verdict_db="${FSS_CHINADNS_VERDICT_DB:-/tmp/chinadns_verdict_cache.db}"
	local verdict_db_dump="${FSS_CHINADNS_VERDICT_DUMP:-/tmp/chinadns@verdict-cache.db}"
	local cache_mgr="${FSS_DNS_CACHE_MGR:-/koolshare/bin/dns_cache_mgr}"
	local chng_cache_suffix="$(chinadns_joint_cache_suffix "$conf")"
	cache_db="$cache_db$chng_cache_suffix"
	verdict_db="$verdict_db$chng_cache_suffix"
	local cache_dir="${cache_db%/*}"
	local bak_conf="${conf}.cachebak.$$"
	local new_conf="${conf}.cachenext.$$"
	local bak_cache_dir="${cache_dir}/.fss_chng_cachebak.$$"
	local pids="" dm_pids="" dns_plan="" _f="" _chng_pid="" _rb_pid=""
	local _chng_wait_port="7913"
	[ "${ss_basic_dns_serverx}" = "1" ] && _chng_wait_port="53"

	dns_plan="$(dbus get ss_basic_dns_plan 2>/dev/null)"
	[ -n "${dns_plan}" ] || dns_plan="1"
	if [ "$(dbus get ss_basic_enable 2>/dev/null)" != "1" ] || [ "${dns_plan}" = "2" ] || ! pidof chinadns-ng >/dev/null 2>&1 || [ ! -r "${conf}" ]; then
		if [ "${op}" = "flush" ]; then
			rm -f "${cache_db}" "${cache_db_dump}" "${verdict_db}" "${verdict_db_dump}"
		fi
		echo "CHINADNS_SAVED_IDLE"
		return 0
	fi

	chinadns_load_cache_cfg

	if [ "${op}" = "remove" ] && [ -z "${target_domain}" ]; then
		echo "missing domain" >&2
		return 1
	fi

	cp -f "${conf}" "${bak_conf}" 2>/dev/null || {
		echo "备份 chinadns-ng 原配置失败" >&2
		return 1
	}

	local have_staged_conf=0
	if [ "${op}" = "apply" ]; then
		local block_file="${cache_dir}/chinadns_cache_block.$$"
		chinadns_write_cache_block > "${block_file}"
		if ! chinadns_replace_cache_block "$conf" "$block_file" "$new_conf"; then
			rm -f "$block_file" "$new_conf" "$bak_conf"
			return 1
		fi
		rm -f "${block_file}"
		if [ ! -s "${new_conf}" ]; then
			rm -f "${new_conf}" "${bak_conf}"
			echo "生成 chinadns-ng 缓存配置失败，已保留原运行状态" >&2
			return 1
		fi
		have_staged_conf=1
	elif [ "${op}" = "remove" ]; then
		# Ensure cache-db is present so SIGTERM dumps and restart reloads remaining entries.
		if ! grep -q '^cache-db ' "${conf}" 2>/dev/null; then
			pids=$(pidof chinadns-ng 2>/dev/null || true)
			[ -n "${pids}" ] && kill -USR1 ${pids} >/dev/null 2>&1 || true
			usleep 120000 2>/dev/null || sleep 1
			[ -s "${cache_db_dump}" ] && mv -f "${cache_db_dump}" "${cache_db}" 2>/dev/null || true
			cp -f "${conf}" "${new_conf}" 2>/dev/null || {
				rm -f "${bak_conf}"
				return 1
			}
			sed -i 's/^[ \t]*#cache-db /cache-db /' "${new_conf}" 2>/dev/null || true
			grep -q '^cache-db ' "${new_conf}" 2>/dev/null || echo "cache-db ${cache_db}" >> "${new_conf}"
			have_staged_conf=1
		fi
	fi

	fss_stop_proc_graceful chinadns-ng 3500 3000

	# Snapshot existing cache DB files so a failed remove or startup can roll back cleanly.
	mkdir -p "${bak_cache_dir}" 2>/dev/null || true
	for _f in "${cache_db}" "${cache_db_dump}" "${verdict_db}" "${verdict_db_dump}"; do
		[ -e "${_f}" ] && cp -f "${_f}" "${bak_cache_dir}/" 2>/dev/null || true
	done

	local op_err=""
	if [ "${op}" = "flush" ]; then
		rm -f "${cache_db}" "${cache_db_dump}" "${verdict_db}" "${verdict_db_dump}"
	elif [ "${op}" = "remove" ]; then
		local _removed_any=0
		if [ -s "${cache_db}" ]; then
			if [ ! -x "${cache_mgr}" ]; then
				op_err="缺少 dns_cache_mgr，无法删除 DNS 缓存条目"
			elif ! "${cache_mgr}" -f "${cache_db}" -r "${target_domain}" >/dev/null 2>&1; then
				op_err="删除 DNS 缓存条目失败：${target_domain}"
			else
				_removed_any=1
			fi
		fi
		if [ -z "${op_err}" ] && [ -s "${verdict_db}" ]; then
			if awk -v tgt="$(printf '%s' "${target_domain}" | tr 'A-Z' 'a-z')" '
				{
					d = tolower($2)
					n = length(d); m = length(tgt)
					if (d == tgt || (n > m && substr(d, n - m) == "." tgt)) next
					print
				}
			' "${verdict_db}" > "${verdict_db}.$$" && mv -f "${verdict_db}.$$" "${verdict_db}"; then
				_removed_any=1
			else
				rm -f "${verdict_db}.$$"
				op_err="删除判决缓存条目失败：${target_domain}"
			fi
		fi
		if [ -z "${op_err}" ] && [ "${_removed_any}" != "1" ]; then
			op_err="未找到可操作的 chinadns-ng 缓存文件"
		fi
	else
		# apply: clear db unless persist=1; if persist=1, purge any newly ignored domains from existing db
		if [ "${CHNG_CACHE_PERSIST}" != "1" ] || [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
			rm -f "${cache_db}" "${cache_db_dump}"
		elif [ -s "${cache_db}" ] && [ -x "${cache_mgr}" ]; then
			local _ig=""
			for _ig in $(chinadns_emit_nocache_domains); do
				"${cache_mgr}" -f "${cache_db}" -r "${_ig}" >/dev/null 2>&1 || true
			done
		fi
		if [ "${CHNG_VERDICT_PERSIST}" != "1" ] || [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
			rm -f "${verdict_db}" "${verdict_db_dump}"
		fi
	fi

	if [ -z "${op_err}" ]; then
		if [ "${have_staged_conf}" = "1" ] && ! mv -f "${new_conf}" "${conf}"; then
			op_err="替换 chinadns-ng 配置文件失败"
		fi
	fi

	if [ -z "${op_err}" ]; then
		env -i PATH=${PATH} chinadns-ng -C "${conf}" </dev/null >/dev/null 2>&1 &
		_chng_pid=$!
		if chinadns_wait_tcp_udp_ready "${_chng_wait_port}" "${_chng_pid}"; then
			rm -rf "${bak_conf}" "${new_conf}" "${bak_cache_dir}"
			dm_pids=$(pidof dnsmasq 2>/dev/null || true)
			[ -z "${dm_pids}" ] || kill -HUP ${dm_pids} >/dev/null 2>&1 || true
			if [ "${op}" = "remove" ]; then
				echo "CHINADNS_REMOVED"
			else
				acknowledge_dns_settings >/dev/null 2>&1 || true
				echo "CHINADNS_RELOADED"
			fi
			return 0
		fi
		[ -n "${_chng_pid}" ] && kill "${_chng_pid}" >/dev/null 2>&1 || true
		fss_stop_proc_graceful chinadns-ng 3500 3000
		op_err="chinadns-ng 重载启动失败（端口 ${_chng_wait_port} UDP/TCP 未就绪）"
	fi

	# Rollback: restore previous config & cache files and restart the original resolver.
	rm -f "${new_conf}"
	if [ -d "${bak_cache_dir}" ]; then
		rm -f "${cache_db}" "${cache_db_dump}" "${verdict_db}" "${verdict_db_dump}"
		for _f in "${bak_cache_dir}"/*; do
			[ -e "${_f}" ] && mv -f "${_f}" "${cache_dir}/" 2>/dev/null || true
		done
		rm -rf "${bak_cache_dir}"
	fi
	if [ -s "${bak_conf}" ] && mv -f "${bak_conf}" "${conf}"; then
		env -i PATH=${PATH} chinadns-ng -C "${conf}" </dev/null >/dev/null 2>&1 &
		_rb_pid=$!
		if chinadns_wait_tcp_udp_ready "${_chng_wait_port}" "${_rb_pid}"; then
			echo "${op_err}，已自动回滚并恢复原 chinadns-ng 服务" >&2
			return 1
		fi
		[ -n "${_rb_pid}" ] && kill "${_rb_pid}" >/dev/null 2>&1 || true
	fi
	rm -f "${bak_conf}"
	echo "${op_err}，且自动回滚恢复 chinadns-ng 失败，请重启插件" >&2
	return 2
}
