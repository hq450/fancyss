#!/bin/sh

# Read only schedule inputs when applying a form without loading node or ACL state.
read_cron_settings() {
	local key value
	for key in ss_basic_rule_update ss_basic_rule_update_time ss_basic_node_update ss_basic_node_update_day ss_basic_node_update_hr \
		ss_basic_lt_cru_opts ss_basic_lt_cru_time ss_reboot_check ss_basic_time_hour ss_basic_time_min ss_basic_week ss_basic_day \
		ss_basic_custom ss_basic_inter_pre ss_basic_inter_min ss_basic_inter_hour ss_basic_inter_day; do
		value=$(dbus get "$key") || return 1
		export "$key=$value"
	done
}

write_cron_job() {
	local day='*'
	if [ "$ss_basic_rule_update" = 1 ]; then
		cru a ssupdate "0 $ss_basic_rule_update_time * * * /bin/sh /koolshare/scripts/ss_rule_update.sh" || return 1
	else
		cru d ssupdate || return 1
	fi
	if [ "$ss_basic_node_update" = 1 ]; then
		[ "$ss_basic_node_update_day" = 0 ] || day=$ss_basic_node_update_day
		cru a ssnodeupdate "0 $ss_basic_node_update_hr * * $day /koolshare/scripts/ss_node_subscribe.sh fancyss 3" || return 1
	else
		cru d ssnodeupdate || return 1
	fi
	if [ "$ss_basic_lt_cru_opts" = 1 ]; then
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
