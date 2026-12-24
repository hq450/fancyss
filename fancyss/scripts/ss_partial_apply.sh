#!/bin/sh
# The browser may already have saved ACL rows. Compare against the last live
# configuration, not just the fields in the final HTTP request.
FSS_APPLY_STATE=/var/run/fancyss-apply.state

apply_progress() {
	[ -n "${FSS_APPLY_RESULT:-}" ] || return 0
	# An optional trailing message describes the current step in this request only.
	printf 'running %s %s - %s -%s\n' "$1" "${FSS_APPLY_OLD_PID:--}" "${FSS_APPLY_OLD_TAG:--}" "${2:+ $2}" >"$FSS_APPLY_RESULT.tmp" && mv -f "$FSS_APPLY_RESULT.tmp" "$FSS_APPLY_RESULT"
}

apply_xray_pid() {
	local slot pid ticks
	if [ -s /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		case "$slot" in
		a|b)
			if [ -s "/tmp/fancyss-host/$slot/core.worker" ]; then
				read -r pid ticks <"/tmp/fancyss-host/$slot/core.worker" 2>/dev/null || pid=""
				if [ -n "$pid" ] && [ -r "/proc/$pid/cmdline" ] &&
					tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | grep -Fxq "/tmp/fancyss-host/$slot/xray.json"; then
					echo "$pid"
					return 0
				fi
			fi ;;
		esac
	fi
	if [ -x /koolshare/bin/proc-tool ]; then
		/koolshare/bin/proc-tool wait --bin xray --match /koolshare/ss/xray.json --timeout-ms 0 2>/dev/null
		return $?
	fi
	for pid in $(pidof xray); do
		[ -r "/proc/$pid/cmdline" ] || continue
		if tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq /koolshare/ss/xray.json; then
			echo "$pid"
			return 0
		fi
	done
}

apply_default_tag() {
	local slot cfg=""
	if [ -s /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		case "$slot" in
		a|b) [ -s "/tmp/fancyss-host/$slot/xray.json" ] && cfg="/tmp/fancyss-host/$slot/xray.json" ;;
		esac
	fi
	if [ -n "$cfg" ]; then
		jq -r 'first(.routing.rules[]? | select(.ruleTag=="fss_socks_in" or .ruleTag=="fss_current_main") | .outboundTag) // empty' "$cfg" 2>/dev/null
		return 0
	fi
	[ -s /koolshare/ss/xray.json ] || return 0
	jq -r 'first(.routing.rules[]? | select(.ruleTag=="fss_default") | .outboundTag) // empty' /koolshare/ss/xray.json 2>/dev/null
}

# Only single-node SS with TLS obfs launches start-obfs.sh. The Xray SOCKS
# listener can stay up after this separate local relay has exited.
wan_ss_obfs_ready() {
	local port pid owner
	[ "${ss_basic_mode:-}" != 7 ] || return 0
	if [ ! -x /koolshare/ss/start-obfs.sh ] && [ "${ss_basic_type:-}:${ss_basic_ss_obfs:-}" != "0:tls" ]; then
		return 0
	fi
	[ -s /koolshare/ss/xray.json ] || return 1
	port=$(jq -er 'first(.outbounds[] | select((.tag=="proxy" or (.tag | test("^proxy[0-9]+$"))) and .protocol=="shadowsocks") |
		.settings.servers[0] | select(.address=="127.0.0.1") | .port) | numbers' /koolshare/ss/xray.json) || return 1
	if [ -x /koolshare/ss/start-obfs.sh ]; then
		pid=$(cat /var/run/obfs_local.pid 2>/dev/null) || return 1
		case "$pid" in ''|*[!0-9]*) return 1 ;; esac
		[ "/proc/$pid/exe" -ef /koolshare/bin/obfs-local ] || return 1
		owner=$(fss_named_listener tcp "$port" obfs-local local4) && [ "$owner" = "$pid" ]
		return $?
	fi
	fss_named_listener tcp "$port" shunt-obfs local4 >/dev/null 2>&1 ||
		fss_named_listener tcp "$port" obfs-local local4 >/dev/null 2>&1
}

wan_services_ready() {
	local dns=chinadns-ng port=7913
	[ "$ss_basic_dns_plan" != 2 ] || dns=smartdns
	[ "$ss_basic_dns_serverx" != 1 ] || port=53
	[ "$ss_basic_status" = 1 ] && [ "$(dbus get ss_basic_wait)" != 1 ] && fss_socks_listener >/dev/null &&
		fss_named_listener udp "$port" "$dns" >/dev/null && pidof dnsmasq >/dev/null || return 1
	wan_ss_obfs_ready || {
		echo "SS TLS 混淆辅助进程未就绪，重新应用配置以恢复 Xray 的本地转发端口。" >&2
		return 1
	}
}

apply_settings_signature() (
	umask 077
	local dir=/var/run/fancyss-inputs.$$ group digest
	mkdir "$dir" || return 1
	trap "rm -rf '$dir'" EXIT
	trap 'exit 1' HUP INT TERM
	export TMPDIR="$dir" LC_ALL=C
	for group in core cron acl shunt dns; do : >"$dir/$group" || return 1; done
	dbus list ss >"$dir/settings" && dbus list fss_ >>"$dir/settings" || return 1
	awk -F= -v d="$dir" '
		$1 == "ss_basic_enable" {has_enable=1}
		$1 ~ /^(fss_node_current(_identity)?|ssconf_basic_node)$/ {print > (d "/shunt"); next}
		$0 !~ /^[a-zA-Z0-9_]+=/ {exit 1}
		$1 ~ /^(ss_reboot_check|ss_basic_(rule_update(_(time|min|week|day|inter_(pre|hour|day)|custom))?|node_update(_day|_hr)?|lt_cru_(opts|time)|week|day|time_(hour|min)|inter_(pre|min|hour|day)|custom))$/ {print > (d "/cron"); next}
		$1 ~ /^ss_basic_shunt_(rules|default_node|default_node_identity|ingress_mode|custom_presets|rule_ts)$/ {print > (d "/shunt"); next}
		$1 ~ /^ss_acl_((ip|mac|match|name|mode|port|udp|quic)_[0-9]+|default_(mode|mode_format|ports|udp|quic))$/ {print > (d "/acl"); next}
		$1 ~ /^(ss_basic_chng($|_)|ss_basic_smrt($|_)|ss_basic_block_resov$)/ {print > (d "/dns"); next}
		$1 ~ /^(ss_heart_beat|fss_node_postsave_ids|ss_subprof_[a-zA-Z0-9_]+_state|ss_subscribe_profile_[a-zA-Z0-9_]+_result|sslinks_login_result|ss_basic_(status|wait|start_ts|webtest_ts|webtest_ts_epoch|webtest_all|score|latency_val|latency_batch|action|tablet|dig_opt|dig_opt_usr|logname|node_cards|node_card_order|noserver|row|hero_theme|version_web|internet6_flag))$/ {next}
		{print > (d "/core")}
		END {if (!has_enable) exit 1}' "$dir/settings" || return 1
	for group in core cron acl shunt dns; do
		sort "$dir/$group" -o "$dir/$group" || return 1
		digest=$(md5sum "$dir/$group") || return 1
		printf '%s\n' "${digest%% *}"
	done
)

save_apply_signature() {
	[ -n "$1" ] || { rm -f "$FSS_APPLY_STATE"; return 1; }
	(umask 077; printf '%s\n' "$1" >"$FSS_APPLY_STATE.$$" && mv -f "$FSS_APPLY_STATE.$$" "$FSS_APPLY_STATE")
}

# Both the old form and the v2 host enter here. Match a real rule tag,
# never a node name, a log string, or an untrusted form flag.
apply_v2_active() {
	local config="${1:-/koolshare/ss/xray.json}"
	# B11 can legitimately have only its two service rules while all
	# device trees sleep. The legacy API rule does not carry fss_api_in.
	[ -s "$config" ] && grep -Eq 'fss_m_|fss_api_in' "$config" &&
		jq -e '.routing.rules | arrays |
			any(.[]; (.ruleTag//"") | startswith("fss_m_")) or
			(any(.[];.ruleTag=="fss_api_in" and .inboundTag==["api-in"] and .outboundTag=="api") and
			 any(.[];.ruleTag=="fss_socks_in" and .inboundTag==["socks-in"]))' "$config" >/dev/null 2>&1
}

apply_has_pending_transaction() {
	local path=/koolshare/configs/fancyss/shunt-ledger/txn.json
	if type txn_host_restore >/dev/null 2>&1 && [ -n "${txn_dir:-}" ]; then path="$txn_dir/txn.json"; fi
	[ -e "$path" ] || [ -L "$path" ] || [ -e "${path%/*}/catalog.pending" ] || [ -L "${path%/*}/catalog.pending" ]
}

# Under the runtime lock, before any legacy fallback or new save.
# A host with no bound service adapter cannot safely consume a v2 journal.
apply_pending_transaction() {
	case "$1" in start|start_nat|restart|apply|failover) ;; *) return 1 ;; esac
	apply_has_pending_transaction || return 0
	if type txn_host_restore >/dev/null 2>&1 && [ -n "${txn_dir:-}" ]; then
		if [ -e "$txn_dir/catalog.pending" ]; then
			type fss_catalog_recover >/dev/null 2>&1 && fss_catalog_recover || return 3
			return 10
		fi
		type txn_recover >/dev/null 2>&1 || . /koolshare/scripts/ss_shunt_transaction.sh || return 3
		hot_rollback --v2 || return 3
		return 10
	fi
	apply_progress restore-failed "存在待恢复的高级分流事务，已阻止旧版覆盖。"
	return 3
}

apply_tiered_scopes() {
	# A legacy save has no authority to reconstruct a v2 candidate or
	# approve a higher tier. Only a locked host may bind the adapters.
	if ! type tier_prepare >/dev/null 2>&1 || [ -z "${tier_work:-}" ] ||
		[ ! -s "$tier_work/confirmed.json" ] || [ ! -s "$tier_work/preview.json" ]; then
		apply_progress preview "高级分流需要重新预览，已保留现有运行配置。"
		return 2
	fi
	type tier_dispatch >/dev/null 2>&1 || . /koolshare/scripts/ss_shunt_dispatch.sh || return 1
	tier_dispatch
}

saved_apply_scope() {
	local old_core old_cron old_acl old_shunt old_dns core cron acl shunt dns out=""
	[ -s "$FSS_APPLY_STATE" ] || { echo full; return; }
	{ read -r old_core && read -r old_cron && read -r old_acl && read -r old_shunt && read -r old_dns; } <"$FSS_APPLY_STATE" || { echo full; return; }
	if ! { read -r core && read -r cron && read -r acl && read -r shunt && read -r dns; } <<-EOF
	$1
	EOF
	then
		echo full
		return
	fi
	if [ -z "$core" ] || [ -z "$acl" ] || [ -z "$cron" ] || [ -z "$dns" ] || [ "$core" != "$old_core" ] || { [ "${2:-}" != shunt ] && [ "$shunt" != "$old_shunt" ]; }; then
		echo full
		return
	fi
	[ "$acl" = "$old_acl" ] || out="acl"
	[ "$cron" = "$old_cron" ] || out="${out:+${out}-}cron"
	[ "$dns" = "$old_dns" ] || out="${out:+${out}-}dns"
	echo "${out:-unchanged}"
}

# An existing shunt API update acknowledges its own rules only. ACL/DNS rows may
# already be saved by another page but still be awaiting application.
acknowledge_shunt_settings() {
	local l1 l2 l3 l4 l5 s1 s2 s3 shunt
	[ -s "$FSS_APPLY_STATE" ] || return 0
	{ read -r l1 && read -r l2 && read -r l3 && read -r l4 && read -r l5; } <"$FSS_APPLY_STATE" || return 0
	{ read -r s1 && read -r s2 && read -r s3 && read -r shunt; } <<-EOF || return 0
	$1
	EOF
	[ -n "$shunt" ] && [ -n "$l1" ] && [ -n "$l5" ] || return 0
	save_apply_signature "$l1
$l2
$l3
$shunt
$l5"
}

# Standalone DNS hot-reload actions (cache manager, SmartDNS quick apply) acknowledge
# only the dns signature bucket so unrelated pending changes remain detectable.
acknowledge_dns_settings() {
	local l1 l2 l3 l4 sig s1 s2 s3 s4 dns
	[ -s "$FSS_APPLY_STATE" ] || return 0
	{ read -r l1 && read -r l2 && read -r l3 && read -r l4; } <"$FSS_APPLY_STATE" || return 0
	[ -n "$l1" ] && [ -n "$l4" ] || return 0
	sig="${1:-}"
	[ -n "$sig" ] || sig=$(apply_settings_signature) || return 0
	{ read -r s1 && read -r s2 && read -r s3 && read -r s4 && read -r dns; } <<-EOF || return 0
	$sig
	EOF
	[ -n "$dns" ] || return 0
	save_apply_signature "$l1
$l2
$l3
$l4
$dns"
}

acl_valid_ipv6_dest() {
	local rest addr port
	case "$1" in
	\[*\]:*) ;;
	*) return 1 ;;
	esac
	rest="${1#\[}"
	addr="${rest%%\]:*}"
	port="${rest##*\]:}"
	[ "[$addr]:$port" = "$1" ] || return 1
	case "$addr" in ''|*[!0-9a-fA-F:.]*) return 1 ;; esac
	case "$addr" in *:*[0-9a-fA-F]*|*[0-9a-fA-F]*:*) ;; *) return 1 ;; esac
	case "$port" in ''|0*|*[!0-9]*|??????*) return 1 ;; esac
	[ "$port" -ge 1 ] && [ "$port" -le 65535 ]
}

# Render the same ACL rules as startup into an iptables-restore transaction.
# Only the plugin's client chains and the UDP ingress jump belong to this edit.
acl_collect_rule() {
	local table="$2" op="$3" prev="" arg
	[ "$1" = -t ] || { touch "$dir/error"; return 1; }
	shift 3
	case "$table" in nat|mangle|filter) ;; *) touch "$dir/error"; return 1 ;; esac
	case "$op" in -A|-I|-C) ;; *) touch "$dir/error"; return 1 ;; esac
	for arg in "$@"; do
		if [ "$family" = 6 ] && [ "$table" = nat ] && { [ "$prev" = --to-destination ] || [ "$prev" = --to ]; } && acl_valid_ipv6_dest "$arg"; then
			prev="$arg"
			continue
		fi
		case "$arg" in ''|*[!a-zA-Z0-9_./:,+!-]*) touch "$dir/error"; return 1 ;; esac
		prev="$arg"
	done
	if [ "$op" = -C ]; then
		grep -Fqx -- "-A $*" "$dir/$family.$table.new" || grep -Fqx -- "-I $*" "$dir/$family.$table.new"
	else
		printf '%s %s\n' "$op" "$*" >>"$dir/$family.$table.new" || { touch "$dir/error"; return 1; }
	fi
}

acl_stage_family() {
	local family="$1" bin prefix suffix table chain chains previous hook pos bridge version
	bin=iptables; prefix=SHADOWSOCKS; suffix=""
	if [ "$family" = 6 ]; then bin=ip6tables; prefix=SHADOWSOCKS6; suffix=6; fi
	for table in nat mangle filter; do
		chains="$prefix"
		if [ "$table" = nat ]; then
			[ "$family" != 4 ] || chains="$chains SHADOWSOCKS_EXT"
			if [ "$ss_basic_dns_hijack" = 1 ]; then
				for bridge in $VLAN_INDEXS; do chains="$chains ${prefix}_DNS_$bridge"; done
			fi
		fi
		for version in old new; do printf '*%s\n' "$table" >"$dir/$family.$table.$version" || return 1; done
		for chain in $chains; do
			previous=$("$bin" -t "$table" -S "$chain") || return 1
			printf '%s\n' "-F $chain" >>"$dir/$family.$table.old"
			printf '%s\n' "$previous" | awk -v c="$chain" '$1=="-A" && $2==c' >>"$dir/$family.$table.old"
			printf '%s\n' "-F $chain" >>"$dir/$family.$table.new"
			case "$chain" in "$prefix"|SHADOWSOCKS_EXT)
				local proto=udp; [ "$table" != nat ] || proto=tcp
				echo "-A $chain -p $proto -m set --match-set ignlist$suffix dst -j RETURN" >>"$dir/$family.$table.new" ;;
			esac
		done
	done
	hook="-p udp -j $prefix"
	previous=$("$bin" -t mangle -S PREROUTING) || return 1
	pos=$(printf '%s\n' "$previous" | awk -v line="-A PREROUTING $hook" '$1=="-A"{n++} $0==line{print n;exit}')
	if [ -z "$pos" ] && [ "$mangle" = 1 ]; then
		echo "-A PREROUTING $hook" >>"$dir/$family.mangle.new"
		echo "-D PREROUTING $hook" >>"$dir/$family.mangle.old"
	elif [ -n "$pos" ] && [ "$mangle" != 1 ]; then
		echo "-D PREROUTING $hook" >>"$dir/$family.mangle.new"
		echo "-I PREROUTING $pos $hook" >>"$dir/$family.mangle.old"
	fi
	(
		iptables() { acl_collect_rule "$@"; }
		ip6tables() { acl_collect_rule "$@"; }
		if [ "$family" = 4 ]; then
			lan_access_control
			apply_quic_block
			append_default_acl4
		else
			resolve_ipv6_default_acl
			local ipv6_ports="$IPV6_ACL_DEFAULT_PORTS"
			[ "$ipv6_ports" != all ] || ipv6_ports=""
			append_client_acl6 || exit 1
		fi
		dns_hijack_control "$family"
	) || return 1
	[ ! -e "$dir/error" ] || return 1
	for table in nat mangle filter; do
		for version in old new; do echo COMMIT >>"$dir/$family.$table.$version" || return 1; done
	done
}

reload_client_firewall() (
	umask 077
	type fss_require_iptables >/dev/null 2>&1 && { fss_require_iptables || return 1; }
	local dir=/var/run/fancyss-acl.$$ VLAN_INDEXS families=4 family table bin done_tables="" item rc
	mkdir "$dir" || return 1
	trap "rm -rf '$dir'" EXIT
	trap 'exit 1' HUP INT TERM
	VLAN_INDEXS=$(ifconfig | awk '/^br[0-9]+[[:space:]]/{print substr($1,3)}')
	ipv6_proxy_enabled && families="4 6"
	for family in $families; do acl_stage_family "$family" || return 1; done
	for family in $families; do
		bin=iptables-restore; [ "$family" != 6 ] || bin=ip6tables-restore
		for table in nat mangle filter; do
			if ! "$bin" -n <"$dir/$family.$table.new"; then
				rc=1
				for item in $done_tables; do
					bin=iptables-restore; [ "${item%%.*}" != 6 ] || bin=ip6tables-restore
					"$bin" -n <"$dir/$item.old" || { echo_date "恢复 $item 访问控制规则失败！"; rc=2; }
				done
				return "$rc"
			fi
			done_tables="$family.$table $done_tables"
		done
	done
)


plan_saved_settings() {
	if [ "${FSS_FORCE_RESTART:-0}" = 1 ]; then scope=full; return 0; fi
	signature=$(apply_settings_signature) && scope=$(saved_apply_scope "$signature") || scope=full
	if apply_v2_active; then
		case "$scope" in
		cron|unchanged) ;;
		*) scope=advanced; return 0 ;;
		esac
	fi
	[ "$scope" != full ] || return 0
	ss_basic_status=$(dbus get ss_basic_status)
	ss_basic_dns_plan=$(dbus get ss_basic_dns_plan)
	ss_basic_dns_serverx=$(dbus get ss_basic_dns_serverx)
	fss_wan_refresh
	if ! wan_services_ready || [ ! -s "$WAN_STATE" ] || [ "$(cat "$WAN_STATE")" != "$(fss_wan_signature)" ]; then
		if apply_v2_active; then scope=advanced; else scope=full; fi
	fi
}


apply_planned_scopes() {
	apply_progress "$scope" "核对已应用的配置"
	local previous jobs rc=0 did_cron=0 did_acl=0 final_sig=""
	previous=$(cat "$FSS_APPLY_STATE") || return 1
	case "$scope" in *cron*)
		jobs=$(cru l) || return 1
		jobs=$(printf '%s\n' "$jobs" | awk '$NF ~ /^#(ssupdate|ssnodeupdate|sslatencyjob|ss_reboot)#$/')
		read_cron_settings || return 1 ;;
	esac
	# An interrupted commit must never leave a cache claiming the old rules are live.
	rm -f "$FSS_APPLY_STATE" || return 1
	case "$scope" in *cron*)
		apply_progress "$scope" "更新定时任务"
		echo_date "局部应用：更新定时任务。"
		if write_cron_job && set_ss_reboot_job; then
			did_cron=1
		else
			rc=1
		fi ;;
	esac
	if [ "$rc" = 0 ]; then
		case "$scope" in *acl*)
			apply_progress "$scope" "载入访问控制规则"
			echo_date "局部应用：更新访问控制防火墙规则。"
			if reload_client_firewall; then
				did_acl=1
			else
				rc=$?
			fi ;;
		esac
	fi
	if [ "$rc" = 0 ]; then
		case "$scope" in *dns*)
			apply_progress "$scope" "热重载 DNS 服务"
			echo_date "局部应用：热重载当前 DNS 服务（不重启代理主进程）。"
			reload_dns_runtime || rc=$? ;;
		esac
	fi
	if [ "$rc" = 0 ]; then
		final_sig=$(apply_settings_signature) || final_sig="$signature"
		save_apply_signature "$final_sig"
		return $?
	fi
	if [ "$did_acl" = 1 ]; then
		# DNS failed and rolled itself back, but ACL already applied; drop baseline so next save reconciles.
		rc=2
	fi
	if [ "$did_cron" = 1 ]; then
		restore_cron_settings "$jobs" || rc=2
	fi
	if [ "$rc" = 1 ]; then
		save_apply_signature "$previous" || return 1
		apply_progress restored
		echo_date "局部应用失败，已保留原运行配置，可重新提交。"
	else
		apply_progress restore-failed
		echo_date "局部应用回滚失败，下次保存将完整应用配置。"
	fi
	return 1
}
