#!/bin/sh

# fancyss smartdns / airport dns lazy-loaded helpers

generate_smartdns_whitelist_file() {
	local outfile="$1"
	local geoip_dat="/koolshare/ss/rules_ng2/dat/geoip.dat"
	[ -n "${outfile}" ] || return 1
	: > "${outfile}"
	if [ ! -s "/tmp/chnroute.txt" ] && [ -x "/koolshare/bin/geotool" ] && [ -s "${geoip_dat}" ]; then
		/koolshare/bin/geotool geoip-export -i "${geoip_dat}" -c cn --ipv4 -o /tmp/chnroute.txt >/dev/null 2>&1 || true
	fi
	if [ ! -s "/tmp/chnroute6.txt" ] && [ -x "/koolshare/bin/geotool" ] && [ -s "${geoip_dat}" ]; then
		/koolshare/bin/geotool geoip-export -i "${geoip_dat}" -c cn --ipv6 -o /tmp/chnroute6.txt >/dev/null 2>&1 || true
	fi
	[ -s "/tmp/chnroute.txt" ] && sed 's/^/whitelist-ip /g' /tmp/chnroute.txt >> "${outfile}"
	[ -s "/tmp/chnroute6.txt" ] && sed 's/^/whitelist-ip /g' /tmp/chnroute6.txt >> "${outfile}"
}

SMARTDNS_STORAGE_PREFIX="j1:"
# UDP DNS upstreams now traverse the proxy core's SOCKS5 UDP ASSOCIATE on 127.0.0.1:23456.

smartdns_get_wan_dns_raw() {
	[ -n "${FSS_WAN_UNIT:-}" ] || fss_wan_refresh
	if [ -n "$FSS_WAN_DNS" ]; then printf '%s\n' "$FSS_WAN_DNS"; else printf '%s\n' 223.5.5.5 223.6.6.6; fi
}

smartdns_get_isp_dns_slot() {
	case "$1" in v6_1|v6_2) fss_wan_dns_upstream "$1"; return ;; 1|2) ;; *) return 1 ;; esac
	smartdns_get_wan_dns_raw | sed -n "${1}p"
}

smartdns_json_encode_one_line() {
	printf '%s' "$1" | base64 | tr -d '\r\n'
}

smartdns_store_json_value() {
	echo "${SMARTDNS_STORAGE_PREFIX}$(smartdns_json_encode_one_line "$1")"
}

fss_airport_runtime_current_entry_json() {
	return 1
}

fss_airport_special_current_conf_path() {
	local airport_identity=""
	local conf_path=""
	airport_identity="$(fss_get_current_node_airport_identity 2>/dev/null)" || return 1
	[ -n "${airport_identity}" ] || return 1
	conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || return 1
	[ -f "${conf_path}" ] || return 1
	printf '%s\n' "${conf_path}"
}

fss_airport_special_conf_get_value() {
	local conf_path="$1"
	local key="$2"
	[ -f "${conf_path}" ] || return 1
	[ -n "${key}" ] || return 1
	sed -n "s/^${key}=//p" "${conf_path}" | sed -n '1p'
}

fss_airport_special_conf_iter_dns_urls() {
	local conf_path="$1"
	[ -f "${conf_path}" ] || return 1
	sed '/^[[:space:]]*#/d;/^[[:space:]]*$/d;/^[A-Za-z0-9_][A-Za-z0-9_]*=/d' "${conf_path}" 2>/dev/null
}

fss_airport_special_conf_iter_policy_lines() {
	local conf_path="$1"
	[ -f "${conf_path}" ] || return 1
	sed -n 's/^policy=//p' "${conf_path}" 2>/dev/null | sed '/^[[:space:]]*$/d'
}

fss_airport_special_runtime_targets_file() {
	echo "/tmp/ss_node_domains_airport_targets.tsv"
}

fss_airport_runtime_iter_targets_tsv() {
	local targets_file="$(fss_airport_special_runtime_targets_file)"
	[ -s "${targets_file}" ] || return 1
	cat "${targets_file}" 2>/dev/null
}

fss_airport_runtime_iter_dns_items_tsv_from_file() {
	local urls_file="$1"
	local raw=""
	[ -s "${urls_file}" ] || return 1
	while IFS= read -r raw
	do
		[ -n "${raw}" ] || continue
		fss_airport_dns_raw_to_tsv "${raw}" 2>/dev/null || true
	done < "${urls_file}"
}

fss_airport_special_conf_iter_identities() {
	[ -f "${FSS_AIRPORT_SPECIAL_INDEX_FILE}" ] || return 1
	sed '/^[[:space:]]*#/d;/^[[:space:]]*$/d' "${FSS_AIRPORT_SPECIAL_INDEX_FILE}" 2>/dev/null
}

fss_airport_special_runtime_domain_file() {
	local airport_identity="$1"
	[ -n "${airport_identity}" ] || return 1
	printf '/tmp/ss_node_domains_airport_%s.txt\n' "${airport_identity}"
}

fss_airport_special_runtime_dns_file() {
	local airport_identity="$1"
	[ -n "${airport_identity}" ] || return 1
	printf '/tmp/ss_node_domains_airport_dns_%s.txt\n' "${airport_identity}"
}

fss_clear_airport_special_runtime_files() {
	rm -f /tmp/ss_node_domains_airport.txt \
		/tmp/ss_node_domains_airport_dns.txt \
		/tmp/ss_node_domains_other.txt \
		/tmp/ss_node_domains_airport_targets.tsv \
		/tmp/ss_node_domains_airport_*.txt \
		/tmp/ss_node_domains_airport_urls_*.txt \
		/tmp/ss_node_domains_airport_dns_*.txt >/dev/null 2>&1
}

fss_airport_special_conf_has_active_nodes() {
	local airport_identity="$1"
	[ -n "${airport_identity}" ] || return 1
	[ -s "${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}" ] || return 1
	awk -F '\t' -v id="${airport_identity}" '$1 == id {found=1; exit} END {exit(found ? 0 : 1)}' "${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}" 2>/dev/null
}

fss_airport_special_active_identities() {
	local airport_identity=""
	local conf_path=""

	fss_refresh_node_direct_cache >/dev/null 2>&1 || true
	while IFS= read -r airport_identity
	do
		[ -n "${airport_identity}" ] || continue
		conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || continue
		[ -f "${conf_path}" ] || continue
		fss_airport_special_conf_has_active_nodes "${airport_identity}" || continue
		printf '%s\n' "${airport_identity}"
	done <<-EOF
$(fss_airport_special_conf_iter_identities 2>/dev/null)
	EOF
}

fss_airport_special_active_label_by_plan() {
	local preferred_plan="${1:-smartdns}"
	local airport_identity=""
	local conf_path=""
	local conf_plan=""
	local conf_label=""

	while IFS= read -r airport_identity
	do
		[ -n "${airport_identity}" ] || continue
		conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || continue
		[ -f "${conf_path}" ] || continue
		conf_plan="$(fss_airport_special_conf_get_value "${conf_path}" "preferred_dns_plan" 2>/dev/null)"
		[ -n "${conf_plan}" ] || conf_plan="smartdns"
		[ "${conf_plan}" = "${preferred_plan}" ] || continue
		fss_airport_special_conf_has_active_nodes "${airport_identity}" || continue
		conf_label="$(fss_airport_special_conf_get_value "${conf_path}" "airport_label" 2>/dev/null)"
		[ -n "${conf_label}" ] || conf_label="${airport_identity}"
		printf '%s\n' "${conf_label}"
		return 0
	done <<-EOF
$(fss_airport_special_active_identities 2>/dev/null)
	EOF
	return 1
}

fss_airport_special_active_labels_by_plan() {
	local preferred_plan="${1:-smartdns}"
	local airport_identity=""
	local conf_path=""
	local conf_plan=""
	local conf_label=""
	local labels=""

	while IFS= read -r airport_identity
	do
		[ -n "${airport_identity}" ] || continue
		conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || continue
		[ -f "${conf_path}" ] || continue
		conf_plan="$(fss_airport_special_conf_get_value "${conf_path}" "preferred_dns_plan" 2>/dev/null)"
		[ -n "${conf_plan}" ] || conf_plan="smartdns"
		[ "${conf_plan}" = "${preferred_plan}" ] || continue
		fss_airport_special_conf_has_active_nodes "${airport_identity}" || continue
		conf_label="$(fss_airport_special_conf_get_value "${conf_path}" "airport_label" 2>/dev/null)"
		[ -n "${conf_label}" ] || conf_label="${airport_identity}"
		if [ -n "${labels}" ]; then
			labels="${labels}、${conf_label}"
		else
			labels="${conf_label}"
		fi
	done <<-EOF
$(fss_airport_special_active_identities 2>/dev/null)
	EOF

	[ -n "${labels}" ] || return 1
	printf '%s\n' "${labels}"
}

fss_airport_special_iter_active_tsv() {
	local airport_identity=""
	local conf_path=""
	local conf_label=""
	local conf_plan=""
	local sep="$(printf '\037')"

	while IFS= read -r airport_identity
	do
		[ -n "${airport_identity}" ] || continue
		conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || continue
		[ -f "${conf_path}" ] || continue
		conf_label="$(fss_airport_special_conf_get_value "${conf_path}" "airport_label" 2>/dev/null)"
		[ -n "${conf_label}" ] || conf_label="${airport_identity}"
		conf_plan="$(fss_airport_special_conf_get_value "${conf_path}" "preferred_dns_plan" 2>/dev/null)"
		[ -n "${conf_plan}" ] || conf_plan="smartdns"
		printf '%s%s%s%s%s\n' "${airport_identity}" "${sep}" "${conf_label}" "${sep}" "${conf_plan}"
	done <<-EOF
$(fss_airport_special_active_identities 2>/dev/null)
	EOF
}

fss_dns_is_ip_literal() {
	case "$1" in
	*:*) __valid_ip46 "$1" >/dev/null 2>&1 || [ "$?" = "1" ] ;;
	*) printf '%s\n' "$1" | awk -F '.' 'NF != 4 {exit 1} {for (i=1; i<=4; i++) if ($i !~ /^[0-9]+$/ || $i > 255) exit 1}' ;;
	esac
}

fss_airport_dns_raw_to_tsv() {
	local raw="$1" proto="" port="" host="" host_ip="" authority="" addr=""
	local sep="$(printf '\037')"
	raw=$(printf '%s' "${raw}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed 's/^"//;s/"$//;s/^'\''//;s/'\''$//')
	case "${raw}" in
	*[[:space:]]*) return 1 ;;
	https://*) proto=https; port=443 ;;
	quic://*)  proto=quic;  port=853 ;;
	tls://*)   proto=tls;   port=853 ;;
	tcp://*)   proto=tcp;   port=53 ;;
	udp://*)   proto=udp;   port=53 ;;
	*)
		printf '%s' "${raw}" | grep -Eq '^([0-9]{1,3}[.]){3}[0-9]{1,3}(:[0-9]+)?$' || return 1
		proto=udp; port=53 ;;
	esac
	authority="${raw#*://}"
	authority="${authority%%/*}"
	if [ "${proto}" = tls ] && [ "${authority#*@}" != "${authority}" ];then
		host="${authority%%@*}"
		authority="${authority#*@}"
	elif [ "${proto}" = https ] || [ "${proto}" = quic ];then
		authority="${authority##*@}"
	fi
	case "${authority}" in
	\[*\]:*) addr="${authority%]:*}"; addr="${addr#\[}"; port="${authority##*:}" ;;
	\[*\]) addr="${authority#\[}"; addr="${addr%\]}" ;;
	*:*:*) addr="${authority}" ;;
	*:*) addr="${authority%:*}"; port="${authority##*:}" ;;
	*) addr="${authority}" ;;
	esac
	[ -n "${addr}" ] || return 1
	case "${port}" in ''|*[!0-9]*) return 1;; esac
	[ "${port}" -ge 1 ] && [ "${port}" -le 65535 ] || return 1
	if [ -n "${host}" ];then
		host="$(fss_is_domain_name "${host%.}" 2>/dev/null)"
		[ -n "${host}" ] || return 1
		host_ip="${addr}"
	else
		host="$(fss_is_domain_name "${addr%.}" 2>/dev/null)"
	fi
	if [ -z "${host}" ] || [ -n "${host_ip}" ];then
		fss_dns_is_ip_literal "${addr}" || return 1
	fi
	printf '%s%s%s%s%s%s%s%s%s%s%s\n' "${proto}" "${sep}" "${raw}" "${sep}" "${addr}" "${sep}" "${port}" "${sep}" "${host}" "${sep}" "${host_ip}"
}

fss_airport_runtime_iter_current_dns_items_tsv() {
	local targets_file="$(fss_airport_special_runtime_targets_file)"
	local sep="$(printf '\037')"
	local target_id="" airport_identity="" airport_label="" airport_plan="" domain_file="" urls_file=""
	if [ -s "${targets_file}" ]; then
		while IFS="${sep}" read -r target_id airport_identity airport_label airport_plan domain_file urls_file
		do
			[ -n "${urls_file}" ] && [ -s "${urls_file}" ] || continue
			fss_airport_runtime_iter_dns_items_tsv_from_file "${urls_file}" 2>/dev/null || true
		done < "${targets_file}"
		return 0
	fi
	local conf_path=""
	while IFS= read -r airport_identity
	do
		[ -n "${airport_identity}" ] || continue
		conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || continue
		[ -f "${conf_path}" ] || continue
		{
			fss_airport_special_conf_iter_dns_urls "${conf_path}" 2>/dev/null
			fss_airport_special_conf_iter_policy_lines "${conf_path}" 2>/dev/null | awk -F '|' 'NF >= 2 && $2 != "" {print $2}'
		} | sort -u | while IFS= read -r raw
		do
			[ -n "${raw}" ] || continue
			fss_airport_dns_raw_to_tsv "${raw}" 2>/dev/null || true
		done
	done <<-EOF
$(fss_airport_special_active_identities 2>/dev/null)
	EOF
}

fss_airport_runtime_iter_dns_items_tsv_by_identity() {
	local airport_identity="$1"
	local conf_path=""
	[ -n "${airport_identity}" ] || return 1
	conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || return 1
	[ -f "${conf_path}" ] || return 1
	fss_airport_special_conf_iter_dns_urls "${conf_path}" 2>/dev/null | while IFS= read -r raw
	do
		[ -n "${raw}" ] || continue
		fss_airport_dns_raw_to_tsv "${raw}" 2>/dev/null || true
	done
}

fss_refresh_airport_special_runtime_domain_files() {
	local airport_file="${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}"
	local other_file="${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}"
	local targets_file="$(fss_airport_special_runtime_targets_file)"
	local airport_tmp="${airport_file}.tmp.$$"
	local other_tmp="${other_file}.tmp.$$"
	local targets_tmp="${targets_file}.tmp.$$"
	local active_ids_file="${airport_file}.active.$$"
	local sep="$(printf '\037')"
	local airport_identity="" conf_path="" conf_label="" conf_plan=""
	local default_urls_file="" default_domain_file=""
	local policy_lines_file="" policy_meta_file="" airport_domains_all=""
	local pidx="" p_urls_file="" p_domain_file=""

	fss_clear_airport_special_runtime_files
	rm -f "${airport_tmp}" "${other_tmp}" "${targets_tmp}" "${active_ids_file}"
	fss_refresh_node_direct_cache >/dev/null 2>&1 || return 1
	fss_airport_special_active_identities 2>/dev/null | sort -u > "${active_ids_file}"
	[ -s "${active_ids_file}" ] || {
		rm -f "${airport_file}" "${other_file}" "${targets_file}" "${active_ids_file}"
		return 0
	}

	# Domains belonging to airports without a special DNS conf go directly to other_tmp
	awk -F '\t' -v active_ids="${active_ids_file}" '
		BEGIN {
			while ((getline line < active_ids) > 0) active[line] = 1
		}
		NF >= 2 && $2 != "" && !($1 in active) { print $2 }
	' "${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}" > "${other_tmp}" 2>/dev/null

	: > "${airport_tmp}"
	: > "${targets_tmp}"

	while IFS= read -r airport_identity
	do
		[ -n "${airport_identity}" ] || continue
		conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || continue
		[ -f "${conf_path}" ] || continue
		conf_label="$(fss_airport_special_conf_get_value "${conf_path}" "airport_label" 2>/dev/null)"
		[ -n "${conf_label}" ] || conf_label="${airport_identity}"
		conf_plan="$(fss_airport_special_conf_get_value "${conf_path}" "preferred_dns_plan" 2>/dev/null)"
		[ -n "${conf_plan}" ] || conf_plan="smartdns"

		default_urls_file="/tmp/ss_node_domains_airport_urls_${airport_identity}.txt"
		default_domain_file="$(fss_airport_special_runtime_domain_file "${airport_identity}")"
		policy_lines_file="/tmp/fss_ap_pol_${airport_identity}.$$"
		policy_meta_file="/tmp/fss_ap_meta_${airport_identity}.$$"
		airport_domains_all="/tmp/fss_ap_doms_${airport_identity}.$$"

		fss_airport_special_conf_iter_dns_urls "${conf_path}" 2>/dev/null | sort -u > "${default_urls_file}"
		fss_airport_special_conf_iter_policy_lines "${conf_path}" 2>/dev/null > "${policy_lines_file}"
		awk -F '\t' -v id="${airport_identity}" 'NF >= 2 && $1 == id && $2 != "" {print $2}' "${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}" 2>/dev/null | sort -u > "${airport_domains_all}"

		if [ ! -s "${policy_lines_file}" ]; then
			# Fast path: no per-domain policy lines, keep exact legacy behavior
			if [ -s "${default_urls_file}" ] && [ -s "${airport_domains_all}" ]; then
				cp -f "${airport_domains_all}" "${default_domain_file}"
				cat "${default_domain_file}" >> "${airport_tmp}"
				printf '%s%s%s%s%s%s%s%s%s%s%s\n' \
					"${airport_identity}" "${sep}" "${airport_identity}" "${sep}" "${conf_label}" "${sep}" "${conf_plan}" "${sep}" "${default_domain_file}" "${sep}" "${default_urls_file}" >> "${targets_tmp}"
			else
				rm -f "${default_urls_file}" "${default_domain_file}"
				[ -s "${airport_domains_all}" ] && cat "${airport_domains_all}" >> "${other_tmp}"
			fi
		else
			# Per-domain policy partitioning (exact > longest suffix; unmatched -> default_urls or other_tmp)
			local has_default="0"
			[ -s "${default_urls_file}" ] && has_default="1"
			rm -f "${default_domain_file}" \
				/tmp/ss_node_domains_airport_"${airport_identity}"_p*.txt \
				/tmp/ss_node_domains_airport_urls_"${airport_identity}"_p*.txt >/dev/null 2>&1
			awk -v aid="${airport_identity}" -v has_def="${has_default}" \
				-v def_dom_file="${default_domain_file}" -v other_file="${other_tmp}" \
				-v pol_file="${policy_lines_file}" -v meta_file="${policy_meta_file}" '
				function ends_with_dot(dom, suf,    dl, sl) {
					dl = length(dom); sl = length(suf)
					if (dl <= sl) return 0
					return (substr(dom, dl - sl, sl + 1) == "." suf)
				}
				BEGIN {
					pat_count = 0
					while ((getline line < pol_file) > 0) {
						bar = index(line, "|")
						if (bar <= 1) continue
						pat = tolower(substr(line, 1, bar - 1))
						url = substr(line, bar + 1)
						if (pat == "" || url == "") continue
						if (!(pat in pat_seen)) {
							pat_seen[pat] = 1
							pat_count++
							pats[pat_count] = pat
						}
						key = pat "\037" url
						if (!(key in pat_url_seen)) {
							pat_url_seen[key] = 1
							if (pat_urls[pat] == "") pat_urls[pat] = url
							else pat_urls[pat] = pat_urls[pat] "\n" url
						}
					}
					close(pol_file)

					# Deduplicate distinct resolver URL sets into group indices p1, p2, ...
					grp_count = 0
					for (i = 1; i <= pat_count; i++) {
						p = pats[i]
						sig = pat_urls[p]
						if (!(sig in sig_to_grp)) {
							grp_count++
							sig_to_grp[sig] = grp_count
							grp_urls[grp_count] = sig
						}
						pat_grp[p] = sig_to_grp[sig]
					}
				}
				{
					orig = $0
					dom = tolower(orig)
					best_score = 0
					best_grp = 0
					for (i = 1; i <= pat_count; i++) {
						p = pats[i]
						sc = 0
						if (substr(p, 1, 2) == "+.") {
							suf = substr(p, 3)
							if (dom == suf || ends_with_dot(dom, suf)) sc = 1000 + length(suf)
						} else if (substr(p, 1, 2) == "*.") {
							suf = substr(p, 3)
							if (ends_with_dot(dom, suf) && index(substr(dom, 1, length(dom) - length(suf) - 1), ".") == 0) sc = 1000 + length(suf)
						} else if (substr(p, 1, 1) == ".") {
							suf = substr(p, 2)
							if (ends_with_dot(dom, suf)) sc = 1000 + length(suf)
						} else {
							if (dom == p) sc = 2000 + length(p)
						}
						if (sc > best_score) {
							best_score = sc
							best_grp = pat_grp[p]
						}
					}
					if (best_grp > 0) {
						out_f = sprintf("/tmp/ss_node_domains_airport_%s_p%d.txt", aid, best_grp)
						print orig >> out_f
						grp_hit[best_grp] = 1
					} else if (has_def == "1") {
						print orig >> def_dom_file
						def_hit = 1
					} else {
						print orig >> other_file
					}
				}
				END {
					for (g = 1; g <= grp_count; g++) {
						if (!grp_hit[g]) continue
						u_f = sprintf("/tmp/ss_node_domains_airport_urls_%s_p%d.txt", aid, g)
						d_f = sprintf("/tmp/ss_node_domains_airport_%s_p%d.txt", aid, g)
						print grp_urls[g] > u_f
						close(u_f)
						close(d_f)
						printf "%s_p%d\t%s\t%s\n", aid, g, d_f, u_f >> meta_file
					}
					if (def_hit) close(def_dom_file)
				}
			' "${airport_domains_all}" 2>/dev/null

			if [ -s "${default_urls_file}" ] && [ -s "${default_domain_file}" ]; then
				sort -u "${default_domain_file}" -o "${default_domain_file}" 2>/dev/null
				cat "${default_domain_file}" >> "${airport_tmp}"
				printf '%s%s%s%s%s%s%s%s%s%s%s\n' \
					"${airport_identity}" "${sep}" "${airport_identity}" "${sep}" "${conf_label}" "${sep}" "${conf_plan}" "${sep}" "${default_domain_file}" "${sep}" "${default_urls_file}" >> "${targets_tmp}"
			else
				rm -f "${default_domain_file}"
				[ "${has_default}" = "1" ] || rm -f "${default_urls_file}"
			fi

			if [ -s "${policy_meta_file}" ]; then
				while IFS="$(printf '\t')" read -r pidx p_domain_file p_urls_file
				do
					[ -n "${pidx}" ] && [ -s "${p_domain_file}" ] && [ -s "${p_urls_file}" ] || continue
					sort -u "${p_domain_file}" -o "${p_domain_file}" 2>/dev/null
					cat "${p_domain_file}" >> "${airport_tmp}"
					printf '%s%s%s%s%s%s%s%s%s%s%s\n' \
						"${pidx}" "${sep}" "${airport_identity}" "${sep}" "${conf_label}" "${sep}" "${conf_plan}" "${sep}" "${p_domain_file}" "${sep}" "${p_urls_file}" >> "${targets_tmp}"
				done < "${policy_meta_file}"
			fi
		fi
		rm -f "${policy_lines_file}" "${policy_meta_file}" "${airport_domains_all}"
	done < "${active_ids_file}"
	rm -f "${active_ids_file}"

	if [ -s "${targets_tmp}" ]; then
		mv -f "${targets_tmp}" "${targets_file}"
	else
		rm -f "${targets_tmp}" "${targets_file}"
	fi
	if [ -s "${airport_tmp}" ];then
		sort -u "${airport_tmp}" -o "${airport_tmp}" 2>/dev/null
		mv -f "${airport_tmp}" "${airport_file}"
	else
		rm -f "${airport_tmp}" "${airport_file}"
	fi
	if [ -s "${other_tmp}" ];then
		sort -u "${other_tmp}" -o "${other_tmp}" 2>/dev/null
		mv -f "${other_tmp}" "${other_file}"
	else
		rm -f "${other_tmp}" "${other_file}"
	fi
}

fss_refresh_airport_dns_host_runtime_file() {
	local runtime_file="${FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE}"
	local targets_file="$(fss_airport_special_runtime_targets_file)"
	local tmp_file="${runtime_file}.tmp.$$"
	local sep="$(printf '\037')"
	local proto="" raw="" addr="" port="" host="" host_ip=""
	local target_id="" airport_identity="" airport_label="" airport_plan="" domain_file="" urls_file=""
	local airport_runtime_file="" airport_tmp_file=""

	rm -f "${tmp_file}"
	fss_airport_runtime_iter_current_dns_items_tsv 2>/dev/null | while IFS="${sep}" read -r proto raw addr port host host_ip
	do
		[ -n "${host}" ] && printf '%s\n' "${host}"
	done | sort -u > "${tmp_file}" 2>/dev/null

	if [ -s "${tmp_file}" ];then
		mv -f "${tmp_file}" "${runtime_file}"
	else
		rm -f "${tmp_file}" "${runtime_file}"
	fi

	while IFS= read -r airport_identity
	do
		[ -n "${airport_identity}" ] || continue
		airport_runtime_file="$(fss_airport_special_runtime_dns_file "${airport_identity}" 2>/dev/null)" || continue
		airport_tmp_file="${airport_runtime_file}.tmp.$$"
		rm -f "${airport_tmp_file}"
		if [ -s "${targets_file}" ]; then
			while IFS="${sep}" read -r target_id t_aid airport_label airport_plan domain_file urls_file
			do
				[ "${t_aid}" = "${airport_identity}" ] && [ -s "${urls_file}" ] || continue
				fss_airport_runtime_iter_dns_items_tsv_from_file "${urls_file}" 2>/dev/null | while IFS="${sep}" read -r proto raw addr port host host_ip
				do
					[ -n "${host}" ] && printf '%s\n' "${host}"
				done
			done < "${targets_file}" | sort -u > "${airport_tmp_file}" 2>/dev/null
		fi
		if [ -s "${airport_tmp_file}" ];then
			mv -f "${airport_tmp_file}" "${airport_runtime_file}"
		else
			rm -f "${airport_tmp_file}" "${airport_runtime_file}"
		fi
	done <<-EOF
$(fss_airport_special_active_identities 2>/dev/null)
	EOF
}

fss_airport_dns_override_reset() {
	AIRPORT_DNS_ACTIVE="0"
	AIRPORT_DNS_CURRENT_MATCHED="0"
	AIRPORT_DNS_AIRPORT_IDENTITY=""
	AIRPORT_DNS_AIRPORT_LABEL=""
	AIRPORT_DNS_PREFERRED_PLAN=""
	fss_clear_airport_special_runtime_files
}

fss_airport_dns_override_load() {
	local current_airport=""
	local conf_path=""
	local active_identity=""
	local active_conf_path=""
	fss_airport_dns_override_reset
	active_identity="$(fss_airport_special_active_identities 2>/dev/null | sed -n '1p')" || active_identity=""
	[ -n "${active_identity}" ] || return 0
	AIRPORT_DNS_ACTIVE="1"
	current_airport="$(fss_get_current_node_airport_identity 2>/dev/null)" || current_airport=""
	conf_path=""
	if [ -n "${current_airport}" ];then
		conf_path="$(fss_airport_special_conf_path "${current_airport}" 2>/dev/null)" || conf_path=""
	fi
	if [ -n "${conf_path}" ] && [ -f "${conf_path}" ] && fss_airport_special_conf_has_active_nodes "${current_airport}"; then
		AIRPORT_DNS_CURRENT_MATCHED="1"
		AIRPORT_DNS_AIRPORT_IDENTITY="${current_airport}"
		AIRPORT_DNS_AIRPORT_LABEL="$(fss_airport_special_conf_get_value "${conf_path}" "airport_label" 2>/dev/null)"
		AIRPORT_DNS_PREFERRED_PLAN="$(fss_airport_special_conf_get_value "${conf_path}" "preferred_dns_plan" 2>/dev/null)"
	else
		active_conf_path="$(fss_airport_special_conf_path "${active_identity}" 2>/dev/null)" || active_conf_path=""
		AIRPORT_DNS_AIRPORT_IDENTITY="${active_identity}"
		AIRPORT_DNS_AIRPORT_LABEL="$(fss_airport_special_conf_get_value "${active_conf_path}" "airport_label" 2>/dev/null)"
		AIRPORT_DNS_PREFERRED_PLAN="$(fss_airport_special_conf_get_value "${active_conf_path}" "preferred_dns_plan" 2>/dev/null)"
	fi
	[ -n "${AIRPORT_DNS_AIRPORT_LABEL}" ] || AIRPORT_DNS_AIRPORT_LABEL="${AIRPORT_DNS_AIRPORT_IDENTITY}"
	[ -n "${AIRPORT_DNS_PREFERRED_PLAN}" ] || AIRPORT_DNS_PREFERRED_PLAN="smartdns"
	fss_refresh_airport_special_runtime_domain_files >/dev/null 2>&1 || true
	if [ ! -s "$(fss_airport_special_runtime_targets_file)" ]; then
		AIRPORT_DNS_ACTIVE="0"
		AIRPORT_DNS_CURRENT_MATCHED="0"
		return 0
	fi
	fss_refresh_airport_dns_host_runtime_file >/dev/null 2>&1 || true
}

smartdns_decode_json_value() {
	local value="$1"
	case "${value}" in
	${SMARTDNS_STORAGE_PREFIX}*)
		value="${value#${SMARTDNS_STORAGE_PREFIX}}"
		;;
	esac
	[ -n "${value}" ] || return 1
	printf '%s' "${value}" | base64_decode 2>/dev/null
}

smartdns_should_seed_isp_defaults() {
	if [ "${ss_basic_add_ispdns}" = "0" ];then
		echo "0"
	else
		echo "1"
	fi
}

smartdns_default_group_json() {
	local group="$1"
	local include_isp="$2"
	local isp1="$(smartdns_get_isp_dns_slot 1)"
	local isp2="$(smartdns_get_isp_dns_slot 2)"
	case "${group}" in
	chn)
		run jq -cn \
			--arg include_isp "${include_isp}" \
			--arg isp1 "${isp1}" \
			--arg isp2 "${isp2}" \
			'
			def net(addr): if (addr | contains(":")) then "ipv6" else "ipv4" end;
			def isp_item(slot; provider; addr; desc): {
			  id: ("isp_udp_" + (slot|tostring)),
			  proto: "udp",
			  provider: provider,
			  description: desc,
			  kind: "isp",
			  slot: slot,
			  isp: 1,
			  net: net(addr)
			};
			def udp_item(provider; addr; desc): {
			  id: ("udp_" + addr + "_53"),
			  proto: "udp",
			  provider: provider,
			  description: desc,
			  kind: "preset",
			  addr: addr,
			  port: 53,
			  isp: 0,
			  net: net(addr)
			};
			{
			  version: 1,
			  items: (
			    (if $include_isp == "1" and $isp1 != "" then [isp_item(1; "ISP DNS 1"; $isp1; "主用DNS")] else [udp_item("OneDNS"; "117.50.10.10"; "纯净版")] end) +
			    (if $include_isp == "1" and $isp2 != "" then [isp_item(2; "ISP DNS 2"; $isp2; "备用DNS")] else [udp_item("OneDNS"; "117.50.60.30"; "家庭版")] end) +
			    [
			      udp_item("阿里公共DNS"; "223.5.5.5"; ""),
			      udp_item("DNSPod DNS"; "119.29.29.29"; ""),
			      udp_item("114 DNS"; "114.114.114.114"; "纯净版"),
			      udp_item("字节跳动DNS"; "180.184.1.1"; ""),
			      udp_item("CNNIC DNS"; "1.2.4.8"; ""),
			      udp_item("百度DNS"; "180.76.76.76"; "")
			    ]
			  )
			}'
		;;
	gfw)
		run jq -cn '
			def tcp_item(provider; addr; desc): {
			  id: ("tcp_" + addr + "_53"),
			  proto: "tcp",
			  provider: provider,
			  description: desc,
			  kind: "preset",
			  addr: addr,
			  port: 53,
			  isp: 0,
			  net: (if (addr | contains(":")) then "ipv6" else "ipv4" end)
			};
			{
			  version: 1,
			  items: [
			    tcp_item("Google DNS"; "8.8.8.8"; ""),
			    tcp_item("Cloudflare DNS"; "1.1.1.1"; "")
			  ]
			}'
		;;
	esac
}

smartdns_validate_group_value() {
	local group="$1"
	local value="$2"
	local json
	json="$(smartdns_decode_json_value "${value}")" || return 1
	printf '%s' "${json}" | run jq -e --arg group "${group}" '
		def is_ip_chars: type == "string" and test("^[0-9A-Fa-f:.]+$");
		def is_opt_ip: (. == null) or (. == "") or is_ip_chars;
		def is_host_chars: type == "string" and test("^[A-Za-z0-9._:-]+$");
		def is_port_ok: (. == null) or (. == "") or ((tostring | test("^[0-9]{1,5}$")) and ((tonumber) >= 1) and ((tonumber) <= 65535));
		def is_doh_url: type == "string" and test("^https://[A-Za-z0-9._:\\[\\]-]+(/[A-Za-z0-9._~/?=&%+:@-]*)?$");
		def is_h3_url: type == "string" and test("^h3://[A-Za-z0-9._:\\[\\]-]+(/[A-Za-z0-9._~/?=&%+:@-]*)?$");
		def is_doq_url: type == "string" and test("^quic://[A-Za-z0-9._:\\[\\]-]+(:[0-9]{1,5})?$");
		(.items | type == "array") and
		(.items | length > 0) and
		(.items | length <= 16) and
		all(.items[];
			(.proto == "udp" or .proto == "tcp" or .proto == "dot" or .proto == "doh" or .proto == "h3" or .proto == "doq") and
			(.port | is_port_ok) and
			(.host_ip | is_opt_ip) and
			(
				((.kind // "preset") == "isp" and
					((.slot | tostring) == "1" or (.slot | tostring) == "2" or
					 ($group == "chn" and .proto == "udp" and (.slot == "v6_1" or .slot == "v6_2")))) or
				(((.kind // "preset") == "preset" or (.kind // "preset") == "custom") and (
					((.proto == "udp" or .proto == "tcp") and ((.addr // "") | is_ip_chars)) or
					(.proto == "dot" and ((.host // "") | is_host_chars) and (((.kind // "preset") == "custom") or ((.host_ip // "") | is_ip_chars))) or
					(.proto == "doh" and ((.url // "") | is_doh_url)) or
					(.proto == "h3" and ((.url // "") | is_h3_url)) or
					(.proto == "doq" and (((.url // "") | is_doq_url) or ((.host // "") | is_host_chars)))
				))
			)
		)
	' >/dev/null 2>&1
}

smartdns_group_json() {
	local group="$1"
	local key="ss_basic_smrt_${group}_dns"
	local value
	eval "value=\${${key}}"
	if smartdns_validate_group_value "${group}" "${value}"; then
		smartdns_decode_json_value "${value}"
	else
		smartdns_default_group_json "${group}" "$(smartdns_should_seed_isp_defaults)"
	fi
}

smartdns_iter_group_items() {
	local group="$1"
	smartdns_group_json "${group}" | run jq -rc '.items[] | @base64'
}

smartdns_resolve_item_tsv() {
	local item_b64="$1"
	local decoded
	decoded="$(printf '%s' "${item_b64}" | base64_decode 2>/dev/null)" || return 1
	local fields
	local sep="$(printf '\037')"
	fields="$(printf '%s' "${decoded}" | run jq -r --arg sep "${sep}" '[.id, .proto, (.provider // ""), (.description // ""), (.kind // "preset"), ((.slot // "") | tostring), (.addr // ""), ((.port // "") | tostring), (.host // ""), (.host_ip // ""), ((.isp // 0) | tostring), (.net // ""), (.url // "")] | join($sep)')" || return 1
	local id proto provider description kind slot addr port host host_ip isp net url
	IFS="${sep}" read -r id proto provider description kind slot addr port host host_ip isp net url <<-EOF
${fields}
EOF
	if [ "${kind}" = "isp" ];then
		addr="$(smartdns_get_isp_dns_slot "${slot}")"
		[ -n "${addr}" ] || return 1
		port="53"
		net="$(echo "${addr}" | grep -q ':' && echo ipv6 || echo ipv4)"
	fi
	case "${proto}" in
	dot)
		[ -n "${host}" ] || return 1
		if [ "${kind}" != "custom" ];then
			[ -n "${host_ip}" ] || return 1
		fi
		[ -n "${port}" ] || port="853"
		;;
	doh|h3)
		[ -n "${url}" ] || return 1
		[ -n "${port}" ] || port="443"
		;;
	doq)
		[ -n "${url}" ] || [ -n "${host}" ] || return 1
		[ -n "${port}" ] || port="853"
		;;
	*)
		[ -n "${addr}" ] || return 1
		[ -n "${port}" ] || port="53"
		;;
	esac
	printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n' "${id}" "${proto}" "${provider}" "${description}" "${kind}" "${slot}" "${addr}" "${port}" "${host}" "${host_ip}" "${isp}" "${net}" "${url}"
}

smartdns_group_items_tsv() {
	local group="$1"
	local sep="$(printf '\037')"
	local line=""
	local id proto provider description kind slot addr port host host_ip isp net url
	local key="ss_basic_smrt_${group}_dns"
	local value=""
	local cache_key=""
	local cache_file=""
	local tmp_file=""

	eval "value=\${${key}}"
	[ -n "${FSS_WAN_UNIT:-}" ] || fss_wan_refresh
	cache_key="$(printf '%s' "v3|${group}|${value}|$(smartdns_should_seed_isp_defaults)|$(smartdns_get_isp_dns_slot 1)|$(smartdns_get_isp_dns_slot 2)|${FSS_WAN_DNS6}" | md5sum | awk '{print $1}')"
	cache_file="/tmp/fss_smartdns_items_${cache_key}.tsv"
	if [ -s "${cache_file}" ];then
		cat "${cache_file}"
		return 0
	fi
	tmp_file="${cache_file}.$$"
	rm -f "${tmp_file}"
	smartdns_group_json "${group}" | run jq -r --arg sep "${sep}" '
		def text($v):
			if $v == null then
				""
			elif ($v | type) == "string" then
				$v
			else
				($v | tostring)
			end;
		.items[]?
		| [
			text(.id),
			text(.proto),
			text(.provider),
			text(.description),
			text(.kind // "preset"),
			text(.slot),
			text(.addr),
			text(.port),
			text(.host),
			text(.host_ip),
			text(.isp // 0),
			text(.net),
			text(.url)
		] | join($sep)
	' 2>/dev/null | while IFS= read -r line || [ -n "${line}" ]
	do
		[ -n "${line}" ] || continue
		IFS="${sep}" read -r id proto provider description kind slot addr port host host_ip isp net url <<-EOF
		${line}
		EOF
		if [ "${kind}" = "isp" ];then
			addr="$(smartdns_get_isp_dns_slot "${slot}")"
			[ -n "${addr}" ] || continue
			port="53"
			net="$(echo "${addr}" | grep -q ':' && echo ipv6 || echo ipv4)"
		fi
		case "${proto}" in
		dot)
			[ -n "${host}" ] || continue
			if [ "${kind}" != "custom" ];then
				[ -n "${host_ip}" ] || continue
			fi
			[ -n "${port}" ] || port="853"
			;;
		doh|h3)
			[ -n "${url}" ] || continue
			[ -n "${port}" ] || port="443"
			;;
		doq)
			[ -n "${url}" ] || [ -n "${host}" ] || continue
			[ -n "${port}" ] || port="853"
			;;
		*)
			[ -n "${addr}" ] || continue
			[ -n "${port}" ] || port="53"
			;;
		esac
		printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n' "${id}" "${proto}" "${provider}" "${description}" "${kind}" "${slot}" "${addr}" "${port}" "${host}" "${host_ip}" "${isp}" "${net}" "${url}"
	done > "${tmp_file}"
	if [ -s "${tmp_file}" ];then
		mv -f "${tmp_file}" "${cache_file}"
		cat "${cache_file}"
	else
		rm -f "${tmp_file}"
	fi
}

smartdns_gfw_has_udp_based_dns() {
	local sep="$(printf '\037')"
	local id proto provider description kind slot addr port host host_ip isp net url
	while IFS="${sep}" read -r id proto provider description kind slot addr port host host_ip isp net url
	do
		case "${proto}" in
		udp|h3|doq)
			return 0
			;;
		esac
	done <<-EOF
$(smartdns_group_items_tsv gfw)
EOF
	return 1
}

smartdns_ensure_dns_groups() {
	case "${ss_basic_smrt}" in
	4)
		ss_basic_smrt="1"
		dbus set ss_basic_smrt="1"
		;;
	5)
		ss_basic_smrt="2"
		dbus set ss_basic_smrt="2"
		;;
	6)
		ss_basic_smrt="3"
		dbus set ss_basic_smrt="3"
		;;
	"")
		ss_basic_smrt="3"
		dbus set ss_basic_smrt="3"
		;;
	esac

	local seed_isp="$(smartdns_should_seed_isp_defaults)"
	if ! smartdns_validate_group_value "chn" "${ss_basic_smrt_chn_dns}"; then
		ss_basic_smrt_chn_dns="$(smartdns_store_json_value "$(smartdns_default_group_json chn "${seed_isp}")")"
		dbus set ss_basic_smrt_chn_dns="${ss_basic_smrt_chn_dns}"
	fi
	if ! smartdns_validate_group_value "gfw" "${ss_basic_smrt_gfw_dns}"; then
		ss_basic_smrt_gfw_dns="$(smartdns_store_json_value "$(smartdns_default_group_json gfw "${seed_isp}")")"
		dbus set ss_basic_smrt_gfw_dns="${ss_basic_smrt_gfw_dns}"
	fi
	if [ -n "${ss_basic_add_ispdns}" ];then
		dbus remove ss_basic_add_ispdns
		unset ss_basic_add_ispdns
	fi
	if [ -n "${ss_basic_smartdns_rule}" ];then
		dbus remove ss_basic_smartdns_rule
		unset ss_basic_smartdns_rule
	fi
}

generate_smartdns_runtime_policy_file() {
	local outfile="$1"
	local mode="${ss_basic_mode}"
	[ -n "${outfile}" ] || return 1
	: > "${outfile}"

	cat > "${outfile}" <<-'EOF'
# ------------------------------------------------------------------------------
# fancyss smartdns 运行时 IPv6 / AAAA 策略
# ------------------------------------------------------------------------------
# 此文件由 fancyss 在插件启动时自动生成。
# SmartDNS 关键语法：
#   force-AAAA-SOA yes      -> 全局关闭 AAAA 响应
#   address /example.com/#6 -> 对指定域名/域名集合关闭 AAAA
#   address /example.com/-6 -> 对指定域名/域名集合清除全局 AAAA 抑制
# ------------------------------------------------------------------------------
EOF

	if [ "${ss_basic_proxy_ipv6}" = "1" ];then
		cat >> "${outfile}" <<-'EOF'
# 已开启 IPv6 透明代理：
# 保留 SmartDNS 对各域名集合的 AAAA 响应能力。
EOF
		return 0
	fi

	case "${mode}" in
	1)
		cat >> "${outfile}" <<-'EOF'
# gfw 黑名单模式：
# - 代理域名：gfwlist / black_list / rotlist
# - 直连域名：chnlist / white_list / default
# 保留直连域名的双栈能力，同时抑制代理域名集合的 AAAA。
address /domain-set:gfwlist/#6
address /domain-set:black_list/#6
address /domain-set:rotlist/#6
EOF
		;;
	2|3)
		cat >> "${outfile}" <<-'EOF'
# 大陆白名单模式 / 游戏模式：
# - 明确直连域名：chnlist / white_list
# - 其余域名可能在后续路由判断中继续走代理
# 为避免代理域名解析到 IPv6 后直连，先全局抑制 AAAA，再对白名单域名集合放开。
force-AAAA-SOA yes
address /domain-set:chnlist/-6
address /domain-set:white_list/-6
EOF
		;;
	5)
		cat >> "${outfile}" <<-'EOF'
# 全局模式：
# - 直连域名：white_list
# - 其余域名全部走代理
# 先全局抑制 AAAA，再仅对白名单域名集合放开。
force-AAAA-SOA yes
address /domain-set:white_list/-6
EOF
		;;
	*)
		cat >> "${outfile}" <<-'EOF'
# 当前模式无需追加额外的 AAAA 抑制规则。
EOF
		;;
	esac
}

append_smartdns_runtime_policy_conf() {
	local smartdns_conf="$1"
	local policy_file="$2"
	[ -f "${smartdns_conf}" ] || return 1
	[ -n "${policy_file}" ] || return 1

	generate_smartdns_runtime_policy_file "${policy_file}" || return 1
	sed -i '/# BEGIN FANCYSS SMARTDNS RUNTIME POLICY/,/# END FANCYSS SMARTDNS RUNTIME POLICY/d' "${smartdns_conf}" 2>/dev/null
	cat >> "${smartdns_conf}" <<-EOF

# BEGIN FANCYSS SMARTDNS RUNTIME POLICY
# The following file is generated by fancyss on each startup.
conf-file ${policy_file}
# END FANCYSS SMARTDNS RUNTIME POLICY
EOF
}
