#!/bin/sh
# SmartDNS helper library for ss_shunt_engine.sh.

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
