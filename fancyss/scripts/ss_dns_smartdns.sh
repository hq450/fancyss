#!/bin/sh
# Lazy-loaded SmartDNS runtime module for fancyss (sourced on demand by ssconfig.sh)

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
	local use_proxy="${8:-0}"
	local url="${9:-}"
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
		if [ "${ss_basic_node_ipv4_only}" = "1" ] || [ -n "${FSS_SMARTDNS_OD_DIR:-}" ];then
			while IFS="$(printf '\037')" read -r target_id _aid _albl _apln airport_domain_file _turls
			do
				[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] || continue
				airport_group="$(smartdns_airport_group_name "${target_id}" 2>/dev/null)" || continue
				echo "address /domain-set:${airport_group}/${node_v6_act}" >> "${outfile}"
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
	if [ "${ss_basic_proxy_ipv6}" = "1" ] && [ ! -f /tmp/.fss_ipv6_proxy_deferred ];then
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
		[ -z "${FSS_SMARTDNS_OD_DIR:-}" ] || echo "address /domain-set:white_list/-6" >> "${outfile}"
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

# B19: use the same B17 projection for a fresh config and a staged DNS
# refresh. Only candidate-owned files are written, never the user lists.
smartdns_attach_ondemand() (
	local conf="$1" od="$2" map="${3:-}" core="${4:-/koolshare/bin/smartdns}" allow6="${5:-0}"
	local suffix="$od/shunt_ondemand_domains.txt" full="$od/shunt_ondemand_full.txt"
	local receipt="$od/receipt.json" dest="${od%/*}" tmp="" sig="" set4="" set6="" names=""
	local hosts="" skip="" file="" cache="" chn="" tag=""
	[ -s "$conf" ] && [ -s "$receipt" ] && [ -f "$suffix" ] && [ -f "$full" ] || return 1
	jq -e '.ok and (.sets|type=="array")' "$receipt" >/dev/null || return 1
	if [ -f "$od/regular.tokens" ] && { [ -z "$map" ] || jq -e '.v4.sets.gfwlist' "$map" >/dev/null; }; then
		type fss_dns_joint >/dev/null 2>&1 || . /koolshare/scripts/ss_dns_joint.sh || return 1
		fss_dns_joint smart "$conf" "$od" "$map" "$core" "$allow6" ""
		return
	fi
	# Require a generation directory, not a global /tmp list or symlink.
	[ "$dest" != /tmp ] && [ "$dest" != "$od" ] && [ -d "$dest" ] && [ ! -L "$dest" ] || return 1
	umask 077
	tmp="$dest/.smartdns-od.$$"
	mkdir "$tmp" || return 1
	# ash clears function locals before the EXIT trap. Keep this copy in the subshell.
	od_work="$tmp"
	trap 'test -d "$od_work" && rm -f "$od_work"/base "$od_work"/allow "$od_work"/names "$od_work"/skip "$od_work"/paths "$od_work"/conf "$od_work"/key && rmdir "$od_work"' EXIT
	awk '
		/^# FSS_OD_BEGIN$/ { if(skip)exit 1; skip=1; next }
		/^# FSS_OD_END$/ { skip=0; next }
		!skip {print}
		END {if(skip)exit 1}
	' "$conf" >"$tmp/base" || return 1
	# Same-name or covered node, airport, white and ad rules keep their
	# original route. A more specific Chinese child cancels a parent ipset.
	awk '$1=="domain-set" && $2=="-name" && $4=="-file" &&
		$3~/^(white_list|node_direct|airport_.+|block_list)$/ {print $5}' "$tmp/base" >"$tmp/paths" || return 1
	: >"$tmp/allow" || return 1
	while IFS= read -r file; do
		[ -r "$file" ] || return 1
		cat "$file" >>"$tmp/allow" && echo >>"$tmp/allow" || return 1
	done <"$tmp/paths"
	chn=$(awk '$1=="domain-set"&&$3=="chnlist"{print $5;exit}' "$tmp/base")
	[ -n "$chn" ] || chn=/dev/null
	: >"$tmp/skip" || return 1
	awk -v allow="$tmp/allow" -v suffix="$suffix" -v full="$full" -v skip="$tmp/skip" '
		function covered(d,list,  i) {
			while (d!="") {
				if (d in list) return 1
				i=index(d,"."); if(!i) break
				d=substr(d,i+1)
			}
			return 0
		}
		{
			d=tolower($1); sub(/\.$/,"",d)
			if (d=="" || substr(d,1,1)=="#") next
			if (FILENAME==allow) {guard[d]=1; next}
			if (FILENAME==suffix || FILENAME==full) {
				if (d !~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)*$/ || length(d)>253) exit 1
				if (covered(d,guard) || (d in roots)) next
				if (FILENAME==suffix) {roots[d]=1; print d}
				else {exact[d]=1; print "-." d}
				next
			}
			if (!(d in exact) && !(d in roots) && covered(d,roots) && !covered(d,guard)) print d >skip
		}
	' "$tmp/allow" "$suffix" "$full" "$chn" >"$tmp/names" || return 1
	cache=$(awk '$1=="cache-file"{print $2;exit}' "$tmp/base")
	[ -n "$cache" ] || return 1
	cache=$(printf '%s\n' "$cache" | sed -E 's/(_od_[a-f0-9]{32})?\.cache$//')
	if [ -s "$tmp/names" ]; then
		"$core" -h 2>&1 | grep -q 'ipset-on-hit4' || { echo '按需回填需要支持 ipset-on-hit4 的 SmartDNS。' >&2; return 1; }
		if jq -e '.sets[]|select(.name=="shunt_od_dyn")' "$receipt" >/dev/null; then
			set4=shunt_od_dyn
			if [ -n "$map" ]; then set4=$(jq -er '.v4.sets.shunt_od_dyn' "$map") || return 1; fi
		fi
		if [ "$allow6" = 1 ] && jq -e '(.filterOnDemandAAAA|not) and any(.sets[];.name=="shunt_od_dyn6")' "$receipt" >/dev/null; then
			set6=shunt_od_dyn6
			if [ -n "$map" ]; then set6=$(jq -er '.v6.sets.shunt_od_dyn6' "$map") || return 1; fi
		fi
		case "$set4$set6" in ''|*[!a-zA-Z0-9_.-]*) return 1 ;; esac
		[ -z "$set4" ] || names="#4:$set4"
		[ -z "$set6" ] || names="${names:+$names,}#6:$set6"
	fi
	# Stable across cache-only edits, distinct for rules, family,
	# upstream selection and protected host list changes.
	{
		echo "$names"
		awk '$1~/^(server|server-tcp|server-https|server-tls|server-quic|force-AAAA-SOA|address|domain-rules)$/ {print}' "$tmp/base"
		md5sum "$tmp/names" "$tmp/skip" "$tmp/allow" "$receipt" | awk '{print $1}'
	} >"$tmp/key" || return 1
	sig=$(md5sum "$tmp/key" | awk '{print $1}')
	[ "${#sig}" = 32 ] || return 1
	cache="${cache}_od_$sig"
	if [ -s "$tmp/names" ]; then
		hosts="$dest/smartdns_od_$sig.list"
		skip="$dest/smartdns_od_$sig.skip"
		for tag in names skip; do
			file=$hosts; [ "$tag" != skip ] || file=$skip
			if [ -e "$file" ]; then
				[ ! -L "$file" ] && cmp -s "$tmp/$tag" "$file" || return 1
			else
				mv "$tmp/$tag" "$file" || return 1
			fi
		done
	fi
	awk -v cache="$cache.cache" '$1=="cache-file" {print "cache-file " cache; next} {print}' "$tmp/base" >"$tmp/conf" || return 1
	if [ -n "$hosts" ]; then
		{
			echo '# FSS_OD_BEGIN'
			[ -z "$set4" ] || echo "ipset-on-hit4 $set4"
			[ -z "$set6" ] || echo "ipset-on-hit6 $set6"
			echo "domain-set -name shunt_od -file $hosts"
			echo "domain-rules /domain-set:shunt_od/ -p $names -c none -d no -n gfw"
			[ -n "$set6" ] || echo 'address /domain-set:shunt_od/#6'
			if [ -s "$skip" ]; then
				echo "domain-set -name shunt_od_chnlist_noipset -file $skip"
				echo 'domain-rules /domain-set:shunt_od_chnlist_noipset/ -p #4:-,#6:-'
				[ -n "$set6" ] || echo 'address /domain-set:shunt_od_chnlist_noipset/-6'
			fi
			echo '# FSS_OD_END'
		} >>"$tmp/conf" || return 1
	fi
	mv -f "$tmp/conf" "$conf"
)

smartdns_finish_ondemand() {
	local enabled=0
	if [ -z "${FSS_SMARTDNS_OD_DIR:-}" ]; then
		# An enabled generation needs an explicit empty receipt to remove
		# the last reference. Never carry a stale overlay into a new policy.
		! grep -qx '# FSS_OD_BEGIN' "$1"
		return
	fi
	if [ "${ss_basic_proxy_ipv6:-0}" = 1 ] && [ ! -f /tmp/.fss_ipv6_proxy_deferred ]; then enabled=1; fi
	smartdns_attach_ondemand "$1" "$FSS_SMARTDNS_OD_DIR" "" /koolshare/bin/smartdns "$enabled"
}

if ! type smartdns_chnlist_noipset_sig >/dev/null 2>&1; then
smartdns_chnlist_noipset_sig() {
	local shunt_proxy_file="${1:-}"
	local dns_dir="${FSS_DNS_TMP_DIR:-/tmp}"
	local base_stamp="" out="" sum="" path="" sig=""
	if [ -s "${dns_dir}/.fss_base_rules.stamp" ] && [ -s "${dns_dir}/chnlist.txt" ] && [ -s "${dns_dir}/gfwlist.txt" ] && [ -s "${dns_dir}/rotlist.txt" ]; then
		read -r base_stamp < "${dns_dir}/.fss_base_rules.stamp" 2>/dev/null || base_stamp=""
	fi
	if [ -n "${base_stamp}" ]; then
		out="$(md5sum "${dns_dir}/black_list.txt" "${dns_dir}/white_list.txt" ${shunt_proxy_file:+"${shunt_proxy_file}"} 2>/dev/null || true)"
		sig="v2:${base_stamp}"
	else
		out="$(md5sum "${dns_dir}/chnlist.txt" "${dns_dir}/gfwlist.txt" "${dns_dir}/black_list.txt" "${dns_dir}/rotlist.txt" "${dns_dir}/white_list.txt" ${shunt_proxy_file:+"${shunt_proxy_file}"} 2>/dev/null || true)"
		sig="v2:raw"
	fi
	while read -r sum path; do
		[ -n "${sum}" ] && sig="${sig}|${path##*/}=${sum}"
	done <<-EOF
	${out}
	EOF
	if [ -n "${FSS_SMARTDNS_OD_DIR:-}" ]; then
		local od="$FSS_SMARTDNS_OD_DIR" od_hash=""
		od_hash=$(md5sum "$od/receipt.json" "$od/shunt_ondemand_domains.txt" "$od/shunt_ondemand_full.txt") || return 1
		if [ -f "$od/regular.tokens" ]; then
			od_hash="$od_hash $(md5sum "$od/regular.tokens")" || return 1
		fi
		sig="$sig|od=$(printf '%s' "$od_hash" | md5sum | awk '{print $1}')|v6=${ss_basic_proxy_ipv6:-0}"
		[ ! -f /tmp/.fss_ipv6_proxy_deferred ] || sig="$sig|deferred"
	fi
	printf '%s\n' "${sig}"
}
fi

smartdns_sync_chnlist_noipset_conf() {
	local src_conf="$1"
	local candidate_file="$2"
	local shunt_proxy_file="$3"
	local out_conf="$4"
	local live_noipset_path="${5:-${FSS_DNS_TMP_DIR:-/tmp}/smartdns_chnlist_noipset.txt}"
	local want_rule="0"
	[ -r "${src_conf}" ] && [ -n "${out_conf}" ] || return 1
	[ -s "${candidate_file}" ] && want_rule="1"
	awk -v want="${want_rule}" \
		-v shunt_set="domain-set -name shunt_proxy -file ${shunt_proxy_file}" \
		-v noipset_set="domain-set -name chnlist_noipset -file ${live_noipset_path}" \
		-v shunt_rule="domain-rules /domain-set:shunt_proxy/ -p #4:gfwlist,#6:gfwlist6 -c none -n gfw" \
		-v noipset_rule="domain-rules /domain-set:chnlist_noipset/ -p #4:-,#6:-" '
		BEGIN { set_emitted = 0; rule_emitted = 0 }
		{sub(/^# FSS_BASE /,"")}
		/^domain-set -name chnlist_noipset -file / { next }
		/^domain-rules \/domain-set:chnlist_noipset\// { next }
		$0 == shunt_set {
			print $0
			if (want == "1" && !set_emitted) {
				print noipset_set
				set_emitted = 1
			}
			next
		}
		$0 == shunt_rule {
			if (want == "1" && !rule_emitted) {
				print noipset_rule
				rule_emitted = 1
			}
			print $0
			next
		}
		{ print $0 }
		END {
			if (want == "1" && (!set_emitted || !rule_emitted)) exit 2
		}
	' "${src_conf}" > "${out_conf}" || return 1
	smartdns_finish_ondemand "$out_conf"
}

smartdns_write_chnlist_noipset_domains() {
	local dns_dir="${FSS_DNS_TMP_DIR:-/tmp}"
	local outfile="${1:-${dns_dir}/smartdns_chnlist_noipset.txt}"
	local shunt_proxy_file="$2"
	local black_list_override="${3:-}"
	local black_list_file="${black_list_override:-${dns_dir}/black_list.txt}"
	local tmpfile="${outfile}.$$"
	local tld_regex=""
	local stamp_file="${dns_dir}/.fss_smartdns_noipset.stamp"
	local cur_sig="" saved_sig="" use_stamp="0"
	[ "${outfile}" = "${dns_dir}/smartdns_chnlist_noipset.txt" ] && [ -z "${black_list_override}" ] && use_stamp="1"
	if [ ! -s "${dns_dir}/chnlist.txt" ]; then
		: > "${tmpfile}"
		mv -f "${tmpfile}" "${outfile}" 2>/dev/null || rm -f "${tmpfile}"
		[ "${use_stamp}" = "1" ] && rm -f "${stamp_file}" 2>/dev/null || true
		return 0
	fi
	if [ "${use_stamp}" = "1" ]; then
		cur_sig=$(smartdns_chnlist_noipset_sig "${shunt_proxy_file}") || return 1
		if [ -n "${cur_sig}" ] && [ -r "${outfile}" ] && [ -r "${stamp_file}" ]; then
			read -r saved_sig < "${stamp_file}" 2>/dev/null || saved_sig=""
			if [ "${saved_sig}" = "${cur_sig}" ]; then
				return 0
			fi
		fi
	fi
	: > "${tmpfile}"
	# Prevent chnlist subdomains (e.g. dl.google.com, fonts.googleapis.com, connectivitycheck.gstatic.com)
	# from inheriting parent proxy ipset rules (gfwlist/black_list/rotlist/shunt_proxy) in SmartDNS,
	# without setting DOMAIN_FLAG_IPSET_*_IGN on domains that also have explicit ipset rules.
	tld_regex=$({
		[ -s "${dns_dir}/gfwlist.txt" ] && cat "${dns_dir}/gfwlist.txt"
		[ -s "${black_list_file}" ] && cat "${black_list_file}"
		[ -s "${dns_dir}/rotlist.txt" ] && cat "${dns_dir}/rotlist.txt"
		[ -n "${shunt_proxy_file}" ] && [ -s "${shunt_proxy_file}" ] && cat "${shunt_proxy_file}"
	} | awk 'NF && index($0, ".") == 0 { d = tolower($0); if (d ~ /^[a-z0-9-]+$/ && !(d in seen)) { seen[d] = 1; printf "%s%s", (n++ ? "|" : ""), d } }')
	{
		echo "__SEC_P__"
		[ -s "${dns_dir}/gfwlist.txt" ] && cat "${dns_dir}/gfwlist.txt"
		[ -s "${black_list_file}" ] && cat "${black_list_file}"
		[ -s "${dns_dir}/rotlist.txt" ] && cat "${dns_dir}/rotlist.txt"
		[ -n "${shunt_proxy_file}" ] && [ -s "${shunt_proxy_file}" ] && cat "${shunt_proxy_file}"
		echo "__SEC_W__"
		if [ -n "${FSS_SMARTDNS_OD_DIR:-}" ]; then
			cat "$FSS_SMARTDNS_OD_DIR/shunt_ondemand_domains.txt" "$FSS_SMARTDNS_OD_DIR/shunt_ondemand_full.txt" || exit 1
		fi
		[ -s "${dns_dir}/white_list.txt" ] && cat "${dns_dir}/white_list.txt"
		echo "__SEC_C__"
		grep '\..*\.' "${dns_dir}/chnlist.txt" 2>/dev/null || true
		[ -n "${tld_regex}" ] && grep -E "\.(${tld_regex})$" "${dns_dir}/chnlist.txt" 2>/dev/null || true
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
	if [ "${use_stamp}" = "1" ] && [ -n "${cur_sig}" ] && [ -r "${outfile}" ]; then
		printf '%s\n' "${cur_sig}" > "${stamp_file}" 2>/dev/null || true
	fi
}

smartdns_generate_runtime_conf() {
	local FSS_SMARTDNS_OD_DIR="${4:-${FSS_SMARTDNS_OD_DIR:-}}"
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
bind-tcp [::]:${listen_port}
EOF
	[ -s /tmp/etc/fss_hosts ] && echo "hosts-file /tmp/etc/fss_hosts" >> "${outfile}"
	cat >> "${outfile}" <<-EOF

domain-set -name chnlist -file /tmp/chnlist.txt
domain-set -name gfwlist -file /tmp/gfwlist.txt
domain-set -name rotlist -file /tmp/rotlist.txt
domain-set -name white_list -file /tmp/white_list.txt
domain-set -name black_list -file /tmp/black_list.txt
EOF
	local direct_chn_group="chn"
	[ "${mode}" = "3" ] && direct_chn_group="chn0"
	local _nl='
'
	local _sep="" airport_set_lines="" airport_rule_lines=""
	local active_tsv="" targets_tsv=""
	_sep="$(printf '\037')"
	active_tsv="$(fss_airport_special_iter_active_tsv 2>/dev/null || true)"
	targets_tsv="$(fss_airport_runtime_iter_targets_tsv 2>/dev/null || true)"
	if [ -n "${active_tsv}" ]; then
		while IFS="${_sep}" read -r airport_identity airport_label airport_plan
		do
			[ -n "${airport_identity}" ] || continue
			airport_dns_group="$(smartdns_airport_dns_group_name "${airport_identity}" 2>/dev/null)" || continue
			airport_dns_file="$(fss_airport_special_runtime_dns_file "${airport_identity}" 2>/dev/null)" || continue
			if [ -s "${airport_dns_file}" ]; then
				airport_set_lines="${airport_set_lines}domain-set -name ${airport_dns_group} -file ${airport_dns_file}${_nl}"
				airport_rule_lines="${airport_rule_lines}domain-rules /domain-set:${airport_dns_group}/ -p #4:ignlist,#6:ignlist6 -c ping,tcp:80,tcp:443 -r first-ping -d yes -n ${direct_chn_group}${_nl}"
			fi
		done <<-EOF
${active_tsv}
		EOF
	fi
	local target_id="" target_urls_file=""
	if [ -n "${targets_tsv}" ]; then
		while IFS="${_sep}" read -r target_id airport_identity airport_label airport_plan airport_domain_file target_urls_file
		do
			[ -n "${target_id}" ] && [ -s "${airport_domain_file}" ] || continue
			airport_group="$(smartdns_airport_group_name "${target_id}" 2>/dev/null)" || continue
			airport_set_lines="${airport_set_lines}domain-set -name ${airport_group} -file ${airport_domain_file}${_nl}"
			airport_rule_lines="${airport_rule_lines}domain-rules /domain-set:${airport_group}/ -p #4:ignlist,#6:ignlist6 -c none -n ${airport_group}${_nl}"
		done <<-EOF
${targets_tsv}
		EOF
	fi
	[ -n "${airport_set_lines}" ] && printf '%s' "${airport_set_lines}" >> "${outfile}"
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
	local noipset_file="${FSS_DNS_TMP_DIR:-/tmp}/smartdns_chnlist_noipset.txt"
	smartdns_write_chnlist_noipset_domains "${noipset_file}" "${shunt_proxy_file}" || return 1
	[ -s "${noipset_file}" ] && echo "domain-set -name chnlist_noipset -file ${noipset_file}" >> "${outfile}"

	[ "${mode}" = "3" ] && echo "conf-file /tmp/whitelist_ip.txt" >> "${outfile}"
	echo "" >> "${outfile}"
	[ "${ss_basic_block_resov}" = "1" ] && echo "address /domain-set:block_list/#" >> "${outfile}"
	[ -n "${airport_rule_lines}" ] && printf '%s' "${airport_rule_lines}" >> "${outfile}"
	[ -s /tmp/ss_node_domains.txt ] && echo "domain-rules /domain-set:node_direct/ -p #4:ignlist,#6:ignlist6 -c ping,tcp:80,tcp:443 -r first-ping -d yes -n ${direct_chn_group}" >> "${outfile}"
	cat >> "${outfile}" <<-EOF

domain-rules /domain-set:chnlist/ -c ping,tcp:80,tcp:443 -r first-ping -d yes -n chn
domain-rules /domain-set:white_list/ -p #4:white_list,#6:white_list6 -c ping,tcp:80,tcp:443 -r first-ping -d yes -n ${direct_chn_group}
EOF
	[ -s "${noipset_file}" ] && echo "domain-rules /domain-set:chnlist_noipset/ -p #4:-,#6:-" >> "${outfile}"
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
	if [ -n "$FSS_SMARTDNS_OD_DIR" ]; then smartdns_finish_ondemand "$outfile" || return 1; fi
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
	local _smrt_wait_port="7913"
	[ "${ss_basic_dns_serverx}" = "1" ] && _smrt_wait_port="53"
	fss_wait_service --bin smartdns --port "${_smrt_wait_port}" --proto udp
	echo_date "smartdns启动成功!"
}

smartdns_wait_tcp_udp_ready() {
	local wait_port="$1"
	fss_wait_service --bin smartdns --port "${wait_port}" --proto udp --soft >/dev/null 2>&1 || return $?
	fss_wait_service --bin smartdns --port "${wait_port}" --proto tcp --soft >/dev/null 2>&1 || return $?
	return 0
}

reload_smartdns_cache() {
	local op="${1:-apply}"
	local smartdns_conf="${FSS_SMARTDNS_CONF:-/tmp/smartdns_fancyss.conf}"
	local bak_conf="${smartdns_conf}.cachebak.$$"
	local next_conf="${smartdns_conf}.cachenext.$$"
	local bak_cache_dir="${smartdns_conf%/*}/.fss_smrt_cachebak.$$"
	local snapshot_file="/tmp/smartdns_snapshot.cache"
	local cache_file="" airport_servers="" idx="${ss_basic_smrt:-1}"
	local _smrt_wait_port="7913" _f=""
	[ "${ss_basic_dns_serverx}" = "1" ] && _smrt_wait_port="53"

	if [ "$(dbus get ss_basic_enable)" != "1" ] || [ "$(dbus get ss_basic_dns_plan)" != "2" ]; then
		if [ "${op}" = "flush" ]; then
			rm -f /tmp/smartdns_[0-9]*.cache /tmp/smartdns_audit.txt /tmp/smartdns_snapshot.cache
		fi
		echo "SMARTDNS_SAVED_IDLE"
		return 0
	fi

	local nd_live_dir="" nd_bak_dir=""
	fss_require_base_dns || return 1
	nd_live_dir="$(fss_airport_runtime_dir)"
	nd_bak_dir="${nd_live_dir}/.fss_smrtcache_ndbak.$$"
	fss_snapshot_node_direct_runtime "${nd_bak_dir}" "${nd_live_dir}" >/dev/null 2>&1 || true
	fss_airport_dns_override_load >/dev/null 2>&1 || true
	smartdns_load_cache_cfg "${idx}"
	if [ -r "${smartdns_conf}" ]; then
		cache_file=$(awk '$1 == "cache-file" {print $2; exit}' "${smartdns_conf}" 2>/dev/null)
	fi

	case "$cache_file" in *_od_*.cache) snapshot_file="$cache_file.snapshot" ;; esac
	if [ "${op}" = "snapshot" ]; then
		if [ ! -r "${smartdns_conf}" ]; then
			rm -rf "${nd_bak_dir}"
			echo "smartdns 配置文件缺失，无法生成缓存快照" >&2
			return 1
		fi
		# Cleanly stop SmartDNS so it writes its live in-memory cache to cache_file,
		# copy to /tmp/smartdns_snapshot.cache, then restart SmartDNS immediately
		# (keeping cache_file intact since ipsets were NOT flushed).
		fss_stop_proc_graceful smartdns 3000 3000
		if [ -n "${cache_file}" ] && [ -s "${cache_file}" ]; then
			cp -f "${cache_file}" "$snapshot_file" 2>/dev/null || true
		fi
		run_bg smartdns -c "${smartdns_conf}"
		if ! smartdns_wait_tcp_udp_ready "${_smrt_wait_port}"; then
			fss_stop_proc_graceful smartdns 3000 3000
			rm -rf "${nd_bak_dir}"
			echo "smartdns 快照后重启失败（端口 ${_smrt_wait_port} UDP/TCP 未就绪）" >&2
			return 1
		fi
		rm -rf "${nd_bak_dir}"
		echo "SMARTDNS_RELOADED"
		return 0
	fi

	if [ -r "${smartdns_conf}" ]; then
		cp -f "${smartdns_conf}" "${bak_conf}" 2>/dev/null || {
			fss_publish_node_direct_runtime "${nd_bak_dir}" "${nd_live_dir}" "" >/dev/null 2>&1 || true
			rm -rf "${nd_bak_dir}"
			echo "备份 smartdns 原配置失败" >&2
			return 1
		}
	fi

	airport_servers="$(smartdns_prepare_airport_servers)" || {
		fss_publish_node_direct_runtime "${nd_bak_dir}" "${nd_live_dir}" "" >/dev/null 2>&1 || true
		rm -rf "${bak_conf}" "${next_conf}" "${nd_bak_dir}"
		: > "${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}" 2>/dev/null || true
		echo "专属 DNS 引导失败，已保留原 smartdns 运行" >&2
		return 1
	}
	if ! smartdns_generate_runtime_conf "${next_conf}" "${idx}" "${airport_servers}" || [ ! -s "${next_conf}" ]; then
		fss_publish_node_direct_runtime "${nd_bak_dir}" "${nd_live_dir}" "" >/dev/null 2>&1 || true
		rm -rf "${bak_conf}" "${next_conf}" "${nd_bak_dir}"
		: > "${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}" 2>/dev/null || true
		echo "生成 smartdns 配置失败，已保留原 smartdns 运行" >&2
		return 1
	fi
	rm -rf "${nd_bak_dir}"

	fss_stop_proc_graceful smartdns 3000 3000

	if [ "${op}" = "flush" ] || [ "${SMRT_CACHE_ENABLE}" = "0" ] || [ "${SMRT_CACHE_SIZE}" = "0" ] || [ "${SMRT_CACHE_PERSIST}" != "1" ]; then
		mkdir -p "${bak_cache_dir}" 2>/dev/null || true
		for _f in /tmp/smartdns_[0-9]*.cache; do
			[ -e "${_f}" ] && mv -f "${_f}" "${bak_cache_dir}/" 2>/dev/null || true
		done
		if [ "${op}" = "flush" ]; then
			[ -e /tmp/smartdns_audit.txt ] && mv -f /tmp/smartdns_audit.txt "${bak_cache_dir}/" 2>/dev/null || true
			[ -e "$snapshot_file" ] && mv -f "$snapshot_file" "${bak_cache_dir}/" 2>/dev/null || true
		fi
	fi

	if mv -f "${next_conf}" "${smartdns_conf}"; then
		run_bg smartdns -c "${smartdns_conf}"
		if smartdns_wait_tcp_udp_ready "${_smrt_wait_port}"; then
			rm -rf "${bak_conf}" "${bak_cache_dir}"
			# Also clear dnsmasq cache if user ever had custom cache-size
			local dm_pids=""
			dm_pids=$(pidof dnsmasq 2>/dev/null || true)
			[ -z "${dm_pids}" ] || kill -HUP ${dm_pids} >/dev/null 2>&1 || true
			acknowledge_dns_settings >/dev/null 2>&1 || true
			echo "SMARTDNS_RELOADED"
			return 0
		fi
	fi

	# Rollback: restore previous config & cache files and restart the original resolver.
	fss_stop_proc_graceful smartdns 3000 3000
	rm -f "${next_conf}"
	if [ -d "${bak_cache_dir}" ]; then
		for _f in "${bak_cache_dir}"/*; do
			[ -e "${_f}" ] && mv -f "${_f}" /tmp/ 2>/dev/null || true
		done
		rm -rf "${bak_cache_dir}"
	fi
	if [ -s "${bak_conf}" ] && mv -f "${bak_conf}" "${smartdns_conf}"; then
		run_bg smartdns -c "${smartdns_conf}"
		if smartdns_wait_tcp_udp_ready "${_smrt_wait_port}"; then
			echo "smartdns 重载失败，已自动回滚并恢复原服务与配置" >&2
			return 1
		fi
	fi
	rm -f "${bak_conf}"
	echo "smartdns 重载失败且自动回滚失败，请重启插件" >&2
	return 2
}
