#!/bin/sh
# Run only under the apply lock with a backend-owned snapshot pair.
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
		($a.routing or $a.endpoints or $a.replaced or $a.main or $a.sidecars or $a.chains or $a.observatory or $a.balancers or $f.routing==true) as $routing |
		($a.firewall or $f.firewall==true) as $fw |
		($a.staticSets or $f.staticSets==true) as $static |
		($a.dns or $a.dnsPolicy or $f.dns==true or $o.dns!=$n.dns) as $dns |
		($n.operation!="apply" or .tier==4 or ($f.healthy|not) or $f.topology==true or
			($routing and (($n.hot|not) or ($f.api|not)))) as $cold |
		(if $cold then 4 elif $dns then 3 elif $fw or $static or $a.endpoints or $a.replaced or $a.main or $a.sidecars or $a.chains or $a.observatory or $a.balancers then 2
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
