#!/usr/bin/env bash
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
source "$repo/fancyss/scripts/ss_failover.sh"
FSS_FAILOVER_RETRY=$tmp/retry
FSS_CURRENT_NODE_IDENTITY_DBUS_KEY=primary_identity
FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY=backup_identity
previous=11 target=12 strategy=1 ss_basic_mode=2 schema=2 ss_basic_furl=https://probe.example/test
mkdir db
dbus() {
	case "$1" in
	get) if [[ -f db/$2 ]]; then cat "db/$2"; fi ;;
	set) if [[ -f fail-write && $2 = "$(cat fail-write)" ]]; then rm fail-write; return 1; fi
		printf '%s' "${2#*=}" >"db/${2%%=*}" ;;
	remove) rm -f "db/$2" ;;
	esac
}
fss_detect_storage_schema() { echo "$schema"; }
fss_node_id_exists() { [[ $1 =~ ^(11|12|13)$ ]]; }
fss_get_node_identity_by_id() { echo "id-$1"; }
fss_set_current_node_id() {
	dbus set "ssconf_basic_node=$1"
	if [[ $schema = 2 ]]; then dbus set "fss_node_current=$1"; dbus set "primary_identity=id-$1"; fi
}
fss_set_failover_node_id() {
	dbus set "ss_failover_s4_3=$1"
	if [[ $schema = 2 ]]; then dbus set "fss_node_failover_backup=$1"; dbus set "backup_identity=id-$1"; fi
}
fss_get_current_node_id() { dbus get ssconf_basic_node; }
fss_get_failover_node_id() { dbus get ss_failover_s4_3; }
echo_date() { :; }
sleep() { :; }
fss_socks_listener() { [[ $listening = yes ]] && echo "$listener_pid"; }
previous_listener=111; listener_pid=222
curl-fancyss() {
	[[ "$*" == *'--proxy socks5h://127.0.0.1:23456'* && "${!#}" = "$ss_basic_furl" ]] || return 1
	echo "$http"
}
for kv in ss_basic_enable=1 ss_basic_status=1 ss_failover_enable=1 ss_failover_s4_1=2 ss_basic_mode=2; do dbus set "$kv"; done
for schema in 1 2; do
	for strategy in 1 2 3; do
		backup=13; [[ $strategy != 1 ]] || backup=12
		dbus set "ss_failover_s4_2=$strategy"
		fss_set_current_node_id 11; fss_set_failover_node_id "$backup"
		listening=no; http=204
		if failover_accept; then exit 1; fi
		listening=yes; listener_pid=111
		if failover_accept; then exit 1; fi
		listener_pid=222
		for http in 000 302 503; do
			if failover_accept; then exit 1; fi
			failover_refs_match 11 "$backup"
			[[ ! -e db/ss_failover_pending ]]
		done
		http=200; failover_accept
		[[ $strategy != 1 ]] || backup=11
		failover_refs_match 12 "$backup"
		[[ ! -e db/ss_failover_pending ]]
		if failover_selection_matches; then exit 1; fi
	done
done

# Replay a swap interrupted after the backup write. Also exercise a later manual selection.
strategy=1; dbus set ss_failover_s4_2=1
fss_set_current_node_id 11; fss_set_failover_node_id 11
dbus set 'ss_failover_pending=11 12 1 id-11 id-12'; failover_commit_pending
failover_refs_match 12 11
dbus set 'ss_failover_pending=11 12 1 id-11 id-12'; fss_set_current_node_id 13; failover_commit_pending
failover_refs_match 13 11; [[ ! -e db/ss_failover_pending ]]

dbus set 'ss_failover_pending=13 12 1 id-13 replaced'
if failover_commit_pending; then exit 1; fi
failover_refs_match 13 11; [[ ! -e db/ss_failover_pending ]]

# A failed identity write after a successful live probe leaves the verified journal for replay.
fss_set_current_node_id 11; fss_set_failover_node_id 12
echo 'primary_identity=id-12' >fail-write
if failover_accept; then exit 1; fi
[[ $(dbus get ss_failover_pending) = '11 12 1 id-11 id-12' ]]
WAN_STATE=$tmp/wan.context; touch "$WAN_STATE"
failover_commit_pending recovery
failover_refs_match 12 11
[[ ! -e db/ss_failover_pending && ! -e "$WAN_STATE" ]]

tick=124
failover_uptime() { echo "$tick"; }
for seconds in 60 180 300 300; do
	failover_record_failure '11:12:1'
	[[ $(cat "$FSS_FAILOVER_RETRY") = "11:12:1 $seconds $((tick+seconds))" ]]
	tick=$((tick+seconds-1))
	if failover_retry_due '11:12:1'; then exit 1; fi
	failover_retry_due '13:12:1'
	tick=$((tick+1)); failover_retry_due '11:12:1'
done

# Mode 7. A fixed target equal to the previous primary stays fixed.
ss_basic_mode=7; strategy=1; schema=2
dbus set ss_basic_mode=7
dbus set ss_failover_s4_2=1
fss_set_current_node_id 11; fss_set_failover_node_id 12
dbus set ss_basic_shunt_default_node=11
dbus set ss_basic_shunt_default_node_identity=id-11
listening=yes; listener_pid=222; http=204
fss_trial_identity=wrong
fss_previous_identity=id-11
if failover_accept; then exit 1; fi
failover_refs_match 11 12
unset fss_trial_identity
failover_accept
failover_refs_match 12 11
[[ $(dbus get ss_basic_shunt_default_node) = 11 ]]
[[ $(dbus get ss_basic_shunt_default_node_identity) = id-11 ]]
[[ ! -e db/ss_failover_pending ]]

# Explicit DIRECT fallback stays DIRECT across mode 7 failover.
fss_set_current_node_id 11; fss_set_failover_node_id 12
dbus set ss_basic_shunt_default_node=DIRECT
dbus set ss_basic_shunt_default_node_identity=
failover_accept
failover_refs_match 12 11
[[ $(dbus get ss_basic_shunt_default_node) = DIRECT ]]
[[ -z $(dbus get ss_basic_shunt_default_node_identity) ]]

# Only a blank (follow-main) fallback tracks the candidate during a trial.
sed -n '/^fss_shunt_get_effective_default_target()/,/^}/p' "$repo/fancyss/scripts/ss_node_shunt.sh" >"$tmp/shunt_default_fn.sh"
source "$tmp/shunt_default_fn.sh"
FSS_SHUNT_DIRECT_TARGET=DIRECT
fss_shunt_target_is_direct() { [[ ${1^^} = DIRECT ]]; }
fss_shunt_target_is_proxy_node() { [[ $1 =~ ^(11|12|13)$ ]]; }
fss_shunt_get_active_rule_count() { echo 1; }
fss_shunt_get_default_node_id() { echo 11; }
fss_shunt_get_configured_default_target() { dbus get ss_basic_shunt_default_node; }
dbus set ss_basic_shunt_default_node=11
[[ $(fss_trial_node=12 fss_shunt_get_effective_default_target) = 11 ]]
dbus set ss_basic_shunt_default_node=
[[ $(fss_trial_node=12 fss_shunt_get_effective_default_target) = 12 ]]
[[ $(fss_trial_node= fss_shunt_get_effective_default_target) = 11 ]]
dbus set ss_basic_shunt_default_node=DIRECT
[[ $(fss_trial_node=12 fss_shunt_get_effective_default_target) = DIRECT ]]

if command -v busybox >/dev/null; then
	busybox ash -n "$repo/fancyss/scripts/ss_failover.sh"
	busybox ash -n "$repo/fancyss/scripts/ss_node_shunt.sh"
fi
echo 'Failover probe, verified selection, shunt fallback sync, journal replay and cooldowns passed'
