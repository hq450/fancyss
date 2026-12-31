#!/bin/sh
# Shared progress reporting and live-state helpers for ss_config.sh and ss_shunt_host.sh.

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
}

apply_default_tag() {
	local slot cfg=""
	if [ -s /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		case "$slot" in
		a|b) [ -s "/tmp/fancyss-host/$slot/xray.json" ] && cfg="/tmp/fancyss-host/$slot/xray.json" ;;
		esac
	fi
	if [ -n "$cfg" ] && command -v jq >/dev/null 2>&1; then
		jq -r 'first(.routing.rules[]? | select(.ruleTag=="fss_socks_in" or .ruleTag=="fss_current_main") | .outboundTag) // empty' "$cfg" 2>/dev/null
		return 0
	fi
}

apply_settings_signature() (
	umask 077
	local dir=/var/run/fancyss-inputs.$$ group digest
	mkdir "$dir" || return 1
	trap "rm -rf '$dir'" EXIT
	trap 'exit 1' HUP INT TERM
	export TMPDIR="$dir" LC_ALL=C
	for group in core cron shunt dns; do : >"$dir/$group" || return 1; done
	dbus list ss >"$dir/settings" && dbus list fss_ >>"$dir/settings" || return 1
	awk -F= -v d="$dir" '
		$1 == "ss_basic_enable" {has_enable=1}
		$1 ~ /^(fss_node_current(_identity)?|ssconf_basic_node)$/ {print > (d "/shunt"); next}
		$0 !~ /^[a-zA-Z0-9_]+=/ {exit 1}
		$1 ~ /^(ss_reboot_check|ss_basic_(rule_update(_(time|min|week|day|inter_(pre|hour|day)|custom))?|node_update(_day|_hr)?|lt_cru_(opts|time)|week|day|time_(hour|min)|inter_(pre|min|hour|day)|custom))$/ {print > (d "/cron"); next}
		$1 ~ /^(ss_basic_chng($|_)|ss_basic_smrt($|_)|ss_basic_block_resov$|ss_basic_add_ispdns$)/ {print > (d "/dns"); next}
		$1 ~ /^(ss_heart_beat|fss_node_postsave_ids|fss_data_main_group|ss_subprof_[a-zA-Z0-9_]+_state|ss_subscribe_profile_[a-zA-Z0-9_]+_result|sslinks_login_result|ss_basic_(status|wait|start_ts|webtest_ts|webtest_ts_epoch|webtest_all|score|latency_val|latency_batch|action|tablet|dig_opt|dig_opt_usr|logname|node_cards|node_card_order|cn_nodes|lsocks_active_port|noserver|row|hero_theme|version_web|internet6_flag))$/ {next}
		{print > (d "/core")}
		END {if (!has_enable) exit 1}' "$dir/settings" || return 1
	for group in core cron shunt dns; do
		sort "$dir/$group" -o "$dir/$group" || return 1
		digest=$(md5sum "$dir/$group") || return 1
		printf '%s\n' "${digest%% *}"
	done
)
