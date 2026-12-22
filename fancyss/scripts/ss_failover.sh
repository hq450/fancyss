#!/bin/sh

# Only the ssconfig worker writes state, under the same lock as WAN and Web restarts.
FSS_FAILOVER_RETRY=/var/run/fancyss-failover.retry

failover_uptime() {
	local seconds rest
	read -r seconds rest </proc/uptime
	echo "${seconds%%.*}"
}

failover_retry_due() {
	local key delay until
	[ -r "$FSS_FAILOVER_RETRY" ] || return 0
	read -r key delay until <"$FSS_FAILOVER_RETRY" || return 0
	[ "$key" = "$1" ] || return 0
	[ "$(failover_uptime)" -ge "$until" ]
}

# The health monitor can outlive a WAN event. Clear only the failure it observed.
failover_clear_recovered() (
	local observed
	observed=$(cat "$FSS_FAILOVER_RETRY") || return 0
	exec 9>/var/lock/koolss.lock
	flock -n 9 || return 0
	[ "$(cat "$FSS_FAILOVER_RETRY" 2>/dev/null)" != "$observed" ] || rm -f "$FSS_FAILOVER_RETRY"
)

failover_record_failure() {
	local key="" delay=0 until
	[ ! -r "$FSS_FAILOVER_RETRY" ] || read -r key delay until <"$FSS_FAILOVER_RETRY"
	[ "$key" = "$1" ] || delay=0
	case "$delay" in 0) delay=60 ;; 60) delay=180 ;; *) delay=300 ;; esac
	until=$(($(failover_uptime) + delay))
	(umask 077; printf '%s %s %s\n' "$1" "$delay" "$until" >"$FSS_FAILOVER_RETRY.$$" &&
		mv -f "$FSS_FAILOVER_RETRY.$$" "$FSS_FAILOVER_RETRY") || return 1
	echo_date "故障转移：候选节点验证失败，${delay} 秒后可重试。"
}

failover_selection_matches() {
	if [ -f /tmp/fancyss-host/active ]; then
		local _slot=""
		read -r _slot </tmp/fancyss-host/active 2>/dev/null || _slot=""
		case "$_slot" in
		a|b)
			if [ -s "/tmp/fancyss-host/$_slot/xray.json" ] &&
				grep -q '"ruleTag":"fss_socks_in","inboundTag":\["socks-in"\],"balancerTag":' "/tmp/fancyss-host/$_slot/xray.json" 2>/dev/null; then
				return 1
			fi ;;
		esac
	fi
	[ "$(dbus get ss_basic_enable)" = 1 ] && [ "$(dbus get ss_basic_status)" = 1 ] &&
		[ "$(dbus get ss_failover_enable)" = 1 ] &&
		[ "$(dbus get ss_failover_s4_1)" = 2 ] && [ "$(dbus get ss_failover_s4_2)" = "$strategy" ] &&
		[ "$(dbus get ss_basic_mode)" = "$ss_basic_mode" ] &&
		[ "$(fss_get_current_node_id)" = "$previous" ] &&
		{ [ "$strategy" != 1 ] || [ "$(fss_get_failover_node_id)" = "$target" ]; } &&
		fss_node_id_exists "$target"
}

failover_probe() {
	local url="${ss_basic_furl:-$(get_fancyss_default_furl)}" code attempt listener
	for attempt in 1 2; do
		listener=$(fss_socks_listener)
		if [ -n "$listener" ] && [ "$listener" != "${previous_listener:-}" ] && code=$(curl-fancyss -q -sI --noproxy '' \
			--proxy socks5h://127.0.0.1:23456 --proto '=http,https' --connect-timeout 3 --max-time 6 \
			-o /dev/null -w '%{http_code}' -- "$url"); then
			case "$code" in 200|204) echo_date "故障转移：候选节点 $target 代理探测 HTTP $code。"; return 0 ;; esac
		fi
		[ "$attempt" = 2 ] || sleep 1
	done
	return 1
}

failover_shunt_default_is_direct() {
	case "$1" in
		[Dd][Ii][Rr][Ee][Cc][Tt]) return 0 ;;
		*) return 1 ;;
	esac
}

# A blank fallback follows the primary without a write. Numeric targets
# (even one equal to the previous primary), DIRECT and REJECT are fixed.
failover_sync_shunt_default() {
	return 0
}

failover_refs_match() {
	local primary="$1" backup="$2" identity="" primary_identity="" shunt_default=""
	[ "$(dbus get ssconf_basic_node)" = "$primary" ] || return 1
	[ -z "$backup" ] || [ "$(dbus get ss_failover_s4_3)" = "$backup" ] || return 1
	if [ "$(fss_detect_storage_schema)" = 2 ]; then
		primary_identity=$(fss_get_node_identity_by_id "$primary") || return 1
		[ -n "$primary_identity" ] && [ "$(dbus get fss_node_current)" = "$primary" ] &&
			[ "$(dbus get "$FSS_CURRENT_NODE_IDENTITY_DBUS_KEY")" = "$primary_identity" ] || return 1
	fi
	[ "$(fss_detect_storage_schema)" = 2 ] || return 0
	[ -n "$backup" ] || return 0
	identity=$(fss_get_node_identity_by_id "$backup") || return 1
	[ -n "$identity" ] && [ "$(dbus get fss_node_failover_backup)" = "$backup" ] &&
		[ "$(dbus get "$FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY")" = "$identity" ]
}

# skipd writes one key at a time. Replay only a verified transaction whose
# references still belong to the original pair. Respect subsequent manual edits.
failover_commit_pending() {
	local pending old new policy old_identity new_identity cur backup expected_backup=""
	pending=$(dbus get ss_failover_pending)
	[ -n "$pending" ] || return 0
	# A previous process may have stopped after changing the live core.
	[ "${1:-}" != recovery ] || rm -f "$WAN_STATE"
	IFS=' ' read -r old new policy old_identity new_identity <<-EOF
	$pending
	EOF
	case "$old" in ''|*[!0-9]*) dbus remove ss_failover_pending; return 0 ;; esac
	case "$new" in ''|*[!0-9]*) dbus remove ss_failover_pending; return 0 ;; esac
	case "$policy" in 1|2|3) ;; *) dbus remove ss_failover_pending; return 0 ;; esac
	if [ "$(fss_detect_storage_schema)" = 2 ] && {
		[ -z "$old_identity" ] || [ -z "$new_identity" ] ||
		[ "$old_identity" != "$(fss_get_node_identity_by_id "$old")" ] ||
		[ "$new_identity" != "$(fss_get_node_identity_by_id "$new")" ]
	}; then
		dbus remove ss_failover_pending
		return 1
	fi
	cur=$(fss_get_current_node_id)
	backup=$(fss_get_failover_node_id)
	if { [ "$cur" != "$old" ] && [ "$cur" != "$new" ]; } ||
		{ [ "$policy" = 1 ] && [ "$backup" != "$old" ] && [ "$backup" != "$new" ]; } ||
		! fss_node_id_exists "$new" || ! fss_node_id_exists "$old"; then
		dbus remove ss_failover_pending
		return 0
	fi
	if [ "$policy" = 1 ]; then
		expected_backup=$old
		fss_set_failover_node_id "$old" || return 1
	fi
	fss_set_current_node_id "$new" && failover_sync_shunt_default "$new" &&
		failover_refs_match "$new" "$expected_backup" || return 1
	dbus remove ss_failover_pending
}

failover_accept() {
	# Read the saved selection again, outside the candidate's runtime override.
	local fss_trial_node="" expected_backup=""
	failover_probe && failover_selection_matches || return 1
	if [ -n "${fss_trial_identity:-}" ]; then
		[ "$(fss_get_node_identity_by_id "$target")" = "$fss_trial_identity" ] &&
			[ "$(fss_get_node_identity_by_id "$previous")" = "$fss_previous_identity" ] || return 1
	fi
	failover_save_verified
}

failover_save_verified() {
	local expected_backup="" pair=""
	if [ "$(fss_detect_storage_schema)" = 2 ]; then
		local a b
		a=$(fss_get_node_identity_by_id "$previous") && b=$(fss_get_node_identity_by_id "$target") || return 1
		[ -n "$a" ] && [ -n "$b" ] && [ "$a" = "${fss_previous_identity:-$a}" ] && [ "$b" = "${fss_trial_identity:-$b}" ] || return 1
		pair=" $a $b"
	fi
	dbus set "ss_failover_pending=$previous $target $strategy$pair" && failover_commit_pending || return 1
	[ "$strategy" != 1 ] || expected_backup=$previous
	failover_refs_match "$target" "$expected_backup" || return 1
	dbus set ss_heart_beat=1
	rm -f "$FSS_FAILOVER_RETRY"
	echo_date "故障转移：已确认节点 $target 可用，已保存切换。"
}

failover_switch() {
	local previous="$1" target="$2" strategy="$3" key="$1:$2:$3"
	case "$previous" in ''|*[!0-9]*) return 1 ;; esac
	case "$target" in ''|*[!0-9]*) return 1 ;; esac
	case "$strategy" in 1|2|3) ;; *) return 1 ;; esac
	[ "$previous" != "$target" ] && failover_selection_matches && failover_retry_due "$key" || return 0
	if [ "$ss_basic_mode" = 7 ]; then
		fss_require_shunt_lib && fss_shunt_target_is_proxy_node "$target" || { failover_record_failure "$key"; return 1; }
	fi
	local previous_listener fss_trial_identity="" fss_previous_identity=""
	if [ "$(fss_detect_storage_schema)" = 2 ]; then
		fss_trial_identity=$(fss_get_node_identity_by_id "$target") || return 1
		fss_previous_identity=$(fss_get_node_identity_by_id "$previous") || return 1
		[ -n "$fss_trial_identity" ] && [ -n "$fss_previous_identity" ] || return 1
	fi
	if type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound; then
		if fss_catalog_switch "$previous" "$fss_previous_identity" "$target" "$fss_trial_identity"; then
			failover_save_verified
			return $?
		fi
		failover_record_failure "$key"
		return 1
	fi
	previous_listener=$(fss_socks_listener)
	rm -f "$WAN_STATE"
	echo_date "故障转移：开始验证节点 $target，当前节点 $previous。"
	if (
		fss_trial_node=$target
		# A bad candidate must never turn off the user's enable switch or unlock the parent.
		close_in_five() { exit 1; }
		apply_ss
	); then
		return 0
	fi
	echo_date "故障转移：试运行结束，按已保存的选择恢复服务。"
	failover_record_failure "$key"
	if [ "$(dbus get ss_basic_enable)" = 1 ]; then
		# Also clean up a candidate that failed halfway through startup.
		( unset_lock() { :; }; ss_basic_status=1; apply_ss )
	else
		disable_ss
	fi
	return 1
}
