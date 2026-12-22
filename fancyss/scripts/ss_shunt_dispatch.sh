#!/bin/sh
# B23. Run only under the apply lock with a backend-owned snapshot pair.
# Neither HTTP parameters nor the browser select a tier or a command.
# The host supplies the concrete firewall, resolver and restart functions.

tier_clock() {
	awk '{printf "%.0f\n",$1*1000}' /proc/uptime
}

# Merge actual service deltas with the verified node-tool projection. Keep
# all work bits. A higher tier does not imply that an unrelated service changed.
tier_plan() {
	local preview="$1" old="$2" next="$3" observed="$4"
	jq -ce --slurpfile old "$old" --slurpfile new "$next" --slurpfile facts "$observed" '
		select(.ok and .confirmation!=null and (.tier|type=="number") and .tier>=0 and .tier<=4) |
		select([$old,$new,$facts]|all(.[];length==1)) |
		.actions as $a | $facts[0] as $f | $new[0] as $n | $old[0] as $o |
		select(($n.operation|IN("apply","restart","cold_restart")) and ($n.hot|type=="boolean") and
			($f.healthy|type=="boolean") and ($f.api|type=="boolean")) |
		($a.routing or $a.endpoints or $a.replaced or $a.main or $a.sidecars or $a.chains or $f.routing==true) as $routing |
		($a.firewall or $f.firewall==true) as $fw |
		($a.staticSets or $f.staticSets==true) as $static |
		($a.dns or $a.dnsPolicy or $f.dns==true or $o.dns!=$n.dns) as $dns |
		($n.operation!="apply" or .tier==4 or ($f.healthy|not) or $f.topology==true or
			($routing and (($n.hot|not) or ($f.api|not)))) as $cold |
		(if $cold then 4 elif $dns then 3 elif $fw or $static or $a.endpoints or $a.replaced or $a.main or $a.sidecars or $a.chains then 2
		 elif $routing then 1 else 0 end) as $t |
		{tier:$t,planId,confirmation,
		 policy:{cron:$n.cron,dns:$n.dns,operation:$n.operation,hot:$n.hot},
		 save:(.hasAnyDiff or $o.cron!=$n.cron or $o.dns!=$n.dns),
		 steps:([if $o.cron!=$n.cron or $f.cron==true then "cron" else empty end] +
		 (if $cold then ["restart"] else [
			if $static then "static" else empty end,
			if $fw then "firewall" else empty end,
			if $dns then "dns" else empty end,
			if $routing then "routing" else empty end] end))}
	' "$preview"
}

tier_record() {
	local end
	end=$(tier_clock) || return 1
	printf '%s %s\n' "$1" "$((end-$2))" >>"$tier_work/timing"
}

tier_recheck() {
	# Include service inputs outside the profile confirmation, notably cron,
	# DNS options and explicit restart intent. Recheck even a Tier 0 save.
	jq -e --slurpfile prior "$1" '
		$prior[0] as $p | .confirmation==$p.confirmation and .policy==$p.policy and
		.tier<=$p.tier and ((.steps-$p.steps)|length==0)' "$2" >/dev/null
}

# Only these operations are dispatchable. A cold start owns the complete
# network stack. Native routing commits last, after staged ancillary changes.
tier_run() {
	local plan="$1" steps action started rc=0 done_steps="" undo
	steps=$(jq -r '.steps | join(" ")' "$plan") || return 1
	[ -n "$steps" ] || { apply_progress unchanged; return 0; }
	for action in $steps; do
		started=$(tier_clock) || return 1
		case "$action" in
		cron) apply_progress cron "更新定时任务"; tier_cron || rc=$? ;;
		static) apply_progress acl "切换静态地址集合"; tier_static || rc=$? ;;
		firewall) apply_progress acl "更新设备入口与端口策略"; tier_firewall || rc=$? ;;
		dns) apply_progress dns "更新 DNS 和动态集合"; tier_dns || rc=$? ;;
		routing) apply_progress shunt "更新受管规则与出站"; tier_routing || rc=$? ;;
		restart) apply_progress full "重启代理与相关服务"; tier_restart || rc=$? ;;
		*) rc=1 ;;
		esac
		tier_record "$action" "$started" || :
		if [ -n "${txn_id:-}" ]; then
			[ "$rc" = 0 ] && txn_mark "$action" || return 1
		fi
		if [ "$rc" != 0 ]; then
			for undo in $done_steps; do tier_undo "$undo" || rc=3; done
			case "$rc" in
			2) apply_progress preview "重载范围发生变化，请重新预览并确认。" ;;
			3) apply_progress restore-failed "恢复未完成，保留现场。" ;;
			*) apply_progress restored "更新未完成，已恢复原运行状态。" ;;
			esac
			return "$rc"
		fi
		done_steps="$action $done_steps"
	done
}

# The caller binds the host adapters. Preview and commit read different
# live snapshots and never accept the action list returned by the client.
tier_dispatch() {
	local check="$tier_work/effective.json" started rc=0
	started=$(tier_clock) || return 1
	tier_live_facts >"$tier_work/live.json" || return 1
	tier_plan "$tier_work/confirmed.json" "$tier_work/running.options" "$tier_work/candidate.options" "$tier_work/live.json" >"$check" || return 2
	if [ -n "${apply_ceiling:-}" ]; then
		jq -e --argjson ceiling "$apply_ceiling" '.tier<=$ceiling' "$check" >/dev/null || return 2
	fi
	tier_recheck "$tier_work/preview.json" "$check" || {
		apply_progress preview "运行状态或中断等级已变化，请重新预览。"
		return 2
	}
	tier_prepare "$check" || rc=$?
	tier_record prepare "$started" || :
	[ "$rc" = 0 ] || return "$rc"
	if [ -n "${txn_id:-}" ]; then
		type txn_execute >/dev/null 2>&1 || . /koolshare/scripts/ss_shunt_transaction.sh || return 1
		hot_apply_transaction --v2 "$check"
	else
		tier_run "$check"
	fi
}

# Feed the original bytes to the strict reader. jq must not silently
# collapse duplicate keys in either profile.
tier_compare() {
	local phase="$1" tool_path="$2" previous="$3" pending="$4" rev
	case "$phase" in shunt-preview|shunt-confirm) ;; *) return 1 ;; esac
	rev=$(jq -er '.profiles.rev | numbers' "$pending") || return 1
	{
		printf '{"baseRev":%s,"running":' "$rev"
		cat "$previous" || exit 1
		printf ',"candidate":'
		cat "$pending" || exit 1
		if [ "$phase" = shunt-confirm ]; then
			printf ',"confirmation":'
			jq -ce '.confirmation' "$tier_work/preview.json" || exit 1
		fi
		printf '}\n'
	} | "$tool_path" "$phase" --stdin >"$tier_work/confirmed.json"
}

# Keep preflight and commit under the same lock. Never accept prepared
# handlers from a previous request or a different running instance.
tier_stage_routes() {
	local HOT_WORK="$tier_work/routing"
	managed_core=$(hot_core_id) && [ -n "$managed_core" ] && mkdir "$HOT_WORK" || return 2
	if [ -s "$HOT_STATE_DIR/managed.tags" ]; then cp "$HOT_STATE_DIR/managed.tags" "$HOT_WORK/old.owned" || return 1; fi
	if [ -s "$HOT_STATE_DIR/managed.ign" ]; then cp "$HOT_STATE_DIR/managed.ign" "$HOT_WORK/old.ign" || return 1; fi
	hot_managed_prepare "$1" "$tier_work/probes" || return 2
}

tier_routing() {
	local HOT_WORK="$tier_work/routing"
	hot_managed_core && cmp -s "$XRAY_CONFIG" "$HOT_WORK/old.json" || return 2
	if [ ! -s "$HOT_WORK/missing" ] && [ ! -s "$HOT_WORK/retire" ]; then
		# A routing-only operation changes no handler, lease or server set.
		if hot_replace_rules "$HOT_WORK/next.json" "$HOT_WORK/post" &&
			hot_managed_core && hot_copy "$HOT_WORK/next.json" "$XRAY_CONFIG"; then return 0; fi
		hot_managed_core && hot_replace_rules "$HOT_WORK/old.json" "$HOT_WORK/pre" &&
			hot_copy "$HOT_WORK/old.json" "$XRAY_CONFIG" || return 3
		return 1
	fi
	hot_managed_switch && return 0
	hot_managed_restore || return 3
	return 1
}
