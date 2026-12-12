#!/bin/sh

# Read only schedule inputs when applying a form without loading node or ACL state.
read_cron_settings() {
	local key value
	for key in ss_basic_rule_update ss_basic_rule_update_time ss_basic_rule_update_min \
		ss_basic_rule_update_week ss_basic_rule_update_day ss_basic_rule_update_inter_pre \
		ss_basic_rule_update_inter_hour ss_basic_rule_update_inter_day ss_basic_rule_update_custom \
		ss_basic_node_update ss_basic_node_update_day ss_basic_node_update_hr \
		ss_basic_latency_val ss_basic_lt_cru_opts ss_basic_lt_cru_time ss_reboot_check ss_basic_time_hour ss_basic_time_min ss_basic_week ss_basic_day \
		ss_basic_custom ss_basic_inter_pre ss_basic_inter_min ss_basic_inter_hour ss_basic_inter_day; do
		value=$(dbus get "$key") || return 1
		export "$key=$value"
	done
}

rule_update_strip_zeros() {
	local v="$1"
	while [ "${#v}" -gt 1 ]; do
		case "$v" in 0*) v="${v#0}" ;; *) break ;; esac
	done
	printf '%s\n' "$v"
}

rule_update_uint_in_range() {
	local val="$1" min="$2" max="$3"
	case "$val" in ''|*[!0-9]*) return 1 ;; esac
	val=$(rule_update_strip_zeros "$val")
	[ "$val" -ge "$min" ] && [ "$val" -le "$max" ]
}

rule_update_normalize_custom_hours() {
	local raw="$1" item="" out="" seen=","
	raw=$(printf '%s' "$raw" | sed 's/，/,/g' | tr -d ' \t\r\n')
	[ -n "$raw" ] || return 1
	local old_ifs="$IFS"
	IFS=','
	for item in $raw; do
		[ -n "$item" ] || { IFS="$old_ifs"; return 1; }
		rule_update_uint_in_range "$item" 0 23 || { IFS="$old_ifs"; return 1; }
		item=$(rule_update_strip_zeros "$item")
		case "$seen" in
		*",$item,"*) ;;
		*)
			seen="${seen}${item},"
			out="${out:+${out},}${item}"
			;;
		esac
	done
	IFS="$old_ifs"
	[ -n "$out" ] || return 1
	printf '%s\n' "$out"
}

rule_update_cron_expr() {
	local mode="${ss_basic_rule_update:-0}"
	local hour="${ss_basic_rule_update_time:-4}"
	local min="${ss_basic_rule_update_min:-0}"
	local week="${ss_basic_rule_update_week:-1}"
	local day="${ss_basic_rule_update_day:-1}"
	local inter_pre="${ss_basic_rule_update_inter_pre:-3}"
	local inter_hour="${ss_basic_rule_update_inter_hour:-12}"
	local inter_day="${ss_basic_rule_update_inter_day:-3}"
	local custom="${ss_basic_rule_update_custom:-}"
	local hours="" cron_week=""

	[ -n "$min" ] || min=0
	[ -n "$hour" ] || hour=4
	[ -n "$week" ] || week=1
	[ -n "$day" ] || day=1
	[ -n "$inter_pre" ] || inter_pre=3
	[ -n "$inter_hour" ] || inter_hour=12
	[ -n "$inter_day" ] || inter_day=3

	rule_update_uint_in_range "$min" 0 59 || return 1
	min=$(rule_update_strip_zeros "$min")

	case "$mode" in
	1)
		rule_update_uint_in_range "$hour" 0 23 || return 1
		hour=$(rule_update_strip_zeros "$hour")
		printf '%s %s * * *\n' "$min" "$hour"
		;;
	2)
		rule_update_uint_in_range "$hour" 0 23 || return 1
		rule_update_uint_in_range "$week" 0 7 || return 1
		hour=$(rule_update_strip_zeros "$hour")
		cron_week=$(rule_update_strip_zeros "$week")
		[ "$cron_week" -eq 7 ] && cron_week=0
		printf '%s %s * * %s\n' "$min" "$hour" "$cron_week"
		;;
	3)
		rule_update_uint_in_range "$hour" 0 23 || return 1
		rule_update_uint_in_range "$day" 1 31 || return 1
		hour=$(rule_update_strip_zeros "$hour")
		day=$(rule_update_strip_zeros "$day")
		printf '%s %s %s * *\n' "$min" "$hour" "$day"
		;;
	4)
		case "$inter_pre" in
		2)
			rule_update_uint_in_range "$inter_hour" 1 23 || return 1
			inter_hour=$(rule_update_strip_zeros "$inter_hour")
			printf '%s */%s * * *\n' "$min" "$inter_hour"
			;;
		3)
			rule_update_uint_in_range "$hour" 0 23 || return 1
			rule_update_uint_in_range "$inter_day" 1 30 || return 1
			hour=$(rule_update_strip_zeros "$hour")
			inter_day=$(rule_update_strip_zeros "$inter_day")
			printf '%s %s */%s * *\n' "$min" "$hour" "$inter_day"
			;;
		*)
			return 1
			;;
		esac
		;;
	5)
		hours=$(rule_update_normalize_custom_hours "$custom") || return 1
		printf '%s %s * * *\n' "$min" "$hours"
		;;
	*)
		return 1
		;;
	esac
}

rule_update_schedule_desc() {
	local mode="${ss_basic_rule_update:-0}"
	local hour="${ss_basic_rule_update_time:-4}"
	local min="${ss_basic_rule_update_min:-0}"
	local week="${ss_basic_rule_update_week:-1}"
	local day="${ss_basic_rule_update_day:-1}"
	local inter_pre="${ss_basic_rule_update_inter_pre:-3}"
	local inter_hour="${ss_basic_rule_update_inter_hour:-12}"
	local inter_day="${ss_basic_rule_update_inter_day:-3}"
	local custom="${ss_basic_rule_update_custom:-}"
	local hh="" mm="" wname="" hours=""

	[ -n "$min" ] || min=0
	[ -n "$hour" ] || hour=4
	[ -n "$week" ] || week=1
	[ -n "$day" ] || day=1
	[ -n "$inter_pre" ] || inter_pre=3
	[ -n "$inter_hour" ] || inter_hour=12
	[ -n "$inter_day" ] || inter_day=3
	hour=$(rule_update_strip_zeros "$hour")
	min=$(rule_update_strip_zeros "$min")
	day=$(rule_update_strip_zeros "$day")
	inter_hour=$(rule_update_strip_zeros "$inter_hour")
	inter_day=$(rule_update_strip_zeros "$inter_day")
	hh=$(printf '%02d' "$hour" 2>/dev/null || printf '%s' "$hour")
	mm=$(printf '%02d' "$min" 2>/dev/null || printf '%s' "$min")

	case "$mode" in
	1)
		printf '每天 %s:%s\n' "$hh" "$mm"
		;;
	2)
		case "$week" in
		1) wname="周一" ;; 2) wname="周二" ;; 3) wname="周三" ;;
		4) wname="周四" ;; 5) wname="周五" ;; 6) wname="周六" ;;
		0|7) wname="周日" ;; *) wname="周一" ;;
		esac
		printf '每%s %s:%s\n' "$wname" "$hh" "$mm"
		;;
	3)
		printf '每月 %s 日 %s:%s\n' "$day" "$hh" "$mm"
		;;
	4)
		case "$inter_pre" in
		2) printf '每隔 %s 小时（第 %s 分）\n' "$inter_hour" "$mm" ;;
		3) printf '每隔 %s 天 %s:%s\n' "$inter_day" "$hh" "$mm" ;;
		*) printf '未配置\n' ;;
		esac
		;;
	5)
		hours=$(rule_update_normalize_custom_hours "$custom" 2>/dev/null || printf '%s' "$custom")
		printf '每天 %s 点 %s 分\n' "$hours" "$mm"
		;;
	*)
		printf '已关闭\n'
		;;
	esac
}

write_cron_job() {
	local day='*' rule_schedule=""
	case "$ss_basic_rule_update" in
	1|2|3|4|5)
		rule_schedule=$(rule_update_cron_expr) || return 1
		cru a ssupdate "$rule_schedule /bin/sh /koolshare/scripts/ss_rule_update.sh" || return 1
		;;
	*)
		cru d ssupdate || return 1
		;;
	esac
	if [ "$ss_basic_node_update" = 1 ]; then
		[ "$ss_basic_node_update_day" = 0 ] || day=$ss_basic_node_update_day
		cru a ssnodeupdate "0 $ss_basic_node_update_hr * * $day /koolshare/scripts/ss_node_subscribe.sh fancyss 3" || return 1
	else
		cru d ssnodeupdate || return 1
	fi
	if [ "$ss_basic_lt_cru_opts" = 1 ] && [ "$ss_basic_latency_val" != 0 ]; then
		cru a sslatencyjob "*/$ss_basic_lt_cru_time * * * * /koolshare/scripts/ss_webtest.sh 2"
	else
		cru d sslatencyjob
	fi
}

kill_cron_job() {
	cru d ssupdate
	cru d ssnodeupdate
	cru d sslatencyjob
}
remove_ss_reboot_job() {
	cru d ss_reboot
}

set_ss_reboot_job() {
	local schedule hours
	case "$ss_reboot_check" in
	1) schedule="$ss_basic_time_min $ss_basic_time_hour * * *" ;;
	2) schedule="$ss_basic_time_min $ss_basic_time_hour * * $ss_basic_week" ;;
	3) schedule="$ss_basic_time_min $ss_basic_time_hour $ss_basic_day * *" ;;
	4) case "$ss_basic_inter_pre" in
		1) schedule="*/$ss_basic_inter_min * * * *" ;;
		2) schedule="0 */$ss_basic_inter_hour * * *" ;;
		3) schedule="$ss_basic_time_min $ss_basic_time_hour */$ss_basic_inter_day * *" ;;
		*) return 1 ;;
		esac ;;
	5) hours=$(printf '%s' "$ss_basic_custom" | base64 -d) || return 1
		case "$hours" in ''|*[!0-9,]*) return 1 ;; esac
		schedule="$ss_basic_time_min $hours * * *" ;;
	*) remove_ss_reboot_job; return $? ;;
	esac
	cru a ss_reboot "$schedule /bin/sh /koolshare/ss/ssconfig.sh restart"
}

restore_cron_settings() {
	local line tag
	for tag in ssupdate ssnodeupdate sslatencyjob ss_reboot; do cru d "$tag" || return 1; done
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		tag=${line##* #}; tag=${tag%#}
		case "$tag" in ssupdate|ssnodeupdate|sslatencyjob|ss_reboot) ;; *) return 1 ;; esac
		cru a "$tag" "${line% #*}" || return 1
	done <<-EOF
	$1
	EOF
}
