#!/bin/sh
# ChinaDNS-NG helper library for ss_shunt_engine.sh and ss_dns_joint.sh.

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
