#!/bin/sh
# Opt-in local v2 trials. No admin RPC, legacy service scripts or DBus.
# Only the opt-in *-run actions attach temporary, scoped packet handling.
# FSS_SHUNT_TRIAL=1 sh ss_shunt_trial.sh check|stage|abort|recover /tmp/fss-trial.<16 hex>
# The operator supplies a private directory, node-tool (optional) and request.json.
# stage deliberately leaves an unattached set for a separate recovery process.
umask 077
export LC_ALL=C
PATH=/koolshare/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

fail() { echo "trial: $1" >&2; exit "${2:-1}"; }
private_dir() {
	# Some QCA images omit both stat and id. ls -dn never resolves owner names.
	[ -d "$1" ] && [ ! -L "$1" ] &&
		ls -dn "$1" | awk -v uid="$uid" 'NR==1 && $1=="drwx------" && $3==uid { ok=1 } END { exit !(ok && NR==1) }'
}
regular() {
	[ -f "$1" ] && [ ! -L "$1" ] &&
		ls -dn "$1" | awk -v uid="$uid" 'NR==1 && $2==1 && $3==uid { ok=1 } END { exit !(ok && NR==1) }'
}

# The private writer owns the whole call. Existing owners never delegate to
# this entry, even via FSS_CONFIG_FORM_LOCK or FSS_RULE_APPLY. No waiting,
# no lock stealing, no unlinking lock files, no long-lived children.
take_lock() {
	local fd="$1" file="$2"
	flock -n "$fd" || {
		[ "${3:-}" != try ] || return 75
		fail "busy: ${file##*/}" 75
	}
	[ ! -L "$file" ] && [ "$file" -ef "/proc/$$/fd/$fd" ] || fail "lock changed" 75
}

take_shared() {
	local form=/var/lock/fancyss.lock rules=/var/lock/fancyss-online-update.lock
	local runtime=/var/lock/koolss.lock hot=/var/lock/fss_shunt_hot_reload.lock file
	# Use only provisioned, stable inodes. Even a missing lock is not ours to
	# create and then remove while another entry may be using it.
	for file in "$form" "$rules" "$runtime" "$hot"; do
		regular "$file" || fail "missing or unsafe lock: ${file##*/}" 75
	done
	exec 6<"$form" || exit 1
	take_lock 6 "$form" "${1:-}" || return 75
	exec 7<"$rules" || exit 1
	take_lock 7 "$rules" "${1:-}" || return 75
	exec 8<"$runtime" || exit 1
	take_lock 8 "$runtime" "${1:-}" || return 75
	exec 9<"$hot" || exit 1
	take_lock 9 "$hot" "${1:-}" || return 75
}

# Check the complete save output before destroying a set. A failed list is
# not proof of absence. Only the private shape and our single marker qualify.
set_state() {
	local names
	names=$(ipset list -n) || return 2
	printf '%s\n' "$names" | grep -Fxq "$set_name" && return 0
	[ "$?" = 1 ] && return 1
	return 2
}

owned_set() {
	local data
	data=$(ipset save "$set_name") || return 1
	printf '%s\n' "$data" | awk -v name="$set_name" -v cap="$cap" -v marker="$marker" -v required="$1" '
		NR==1 && $1=="create" && $2==name && $3=="hash:ip" {
			for (i=4;i<NF;i++) {
				if ($i=="family" && $(i+1)=="inet") family=1
				if ($i=="maxelem" && $(i+1)==cap) size=1
			}
			next
		}
		NR==2 && NF==3 && $1=="add" && $2==name && $3==marker { member=1; next }
		{ bad=1 }
		END { exit !(family && size && !bad && (!required || member)) }'
}

remove_set() {
	local rc
	set_state
	rc=$?
	case "$rc" in
	1) return 0 ;;
	0) owned_set "$1" && ipset destroy "$set_name" || return 1
		set_state
		[ "$?" = 1 ] ;;
	*) return 1 ;;
	esac
}

# The journal is data, never shell input. The resource name comes only from
# the checked session ID. An unacknowledged create after a crash is ambiguous.
rollback() {
	local proof
	private_dir "$pending" && regular "$pending/owner" || return 1
	[ "$(cat "$pending/owner")" = "v1 $id" ] || return 1
	for proof in plan created ready; do
		if [ -e "$pending/$proof" ] || [ -L "$pending/$proof" ]; then
			regular "$pending/$proof" || return 1
		fi
	done
	if [ -f "$pending/created" ]; then
		[ "$(cat "$pending/created")" = "$set_name $cap" ] || return 1
		if [ -f "$pending/ready" ]; then
			[ "$(cat "$pending/ready")" = "$marker" ] && remove_set 1 || return 1
		else
			remove_set 0 || return 1
		fi
	elif [ "$created" = 1 ]; then
		# This process saw create succeed but could not persist its receipt.
		remove_set 0 || return 1
	elif [ "$creating" = 1 ]; then
		# Out-of-band recovery with no receipt cannot prove ownership.
		set_state
		[ "$?" = 1 ] || return 1
	fi
	rm -f "$pending/ready" "$pending/created" "$pending/plan" || return 1
	[ -z "$(ls -A "$pending" | grep -vx owner)" ] || return 1
	rm -f "$pending/owner" && rmdir "$pending"
}

finish() {
	trap - EXIT
	trap '' HUP INT TERM
	if [ "$started" = 1 ]; then
		if rollback; then
			echo "trial: rolled_back"
		else
			echo "trial: recovery_required" >&2
			rc=70
		fi
	fi
	# Descriptors also close automatically on early failure or SIGKILL.
	exec 9<&- 8<&- 7<&- 6<&- 5<&-
	exit "$rc"
}

[ "${FSS_SHUNT_TRIAL:-0}" = 1 ] || { echo 'trial: disabled'; exit 0; }
[ "$#" = 2 ] || fail usage 64
action=$1
case "$action" in
check|stage|abort|recover|slots-plan|slots-commit|slots-reap|slots-status|xray-check) ;;
helpers-stage|helpers-commit|helpers-abort|helpers-reap|helpers-clear|helpers-status) ;;
tcp4-run|tcp4-recover|udp4-run|udp4-recover) ;;
dual-probe|dual-run|dual-recover) ;;
cold-run|cold-recover|cold-resume) ;;
*) fail usage 64 ;;
esac
case "${FSS_CONFIG_FORM_LOCK:-0}:${FSS_RULE_APPLY:-0}" in 0:0) ;; *) fail nested 75 ;; esac
root=$2
id=${root#/tmp/fss-trial.}
case "$id" in ''|*[!0-9a-f]*) fail directory 64 ;; esac
[ "$root" = "/tmp/fss-trial.$id" ] && [ "${#id}" = 16 ] || fail directory 64
uid=$(awk '/^Uid:/{print $3}' "/proc/$$/status") || fail uid
case "$uid" in ''|*[!0-9]*) fail uid ;; esac
private_dir "$root" || fail directory 64
pending=./pending
set_name=fsv2_$id
# Preserve the session's own shape in the set header even before marker add.
cap=$((0x$(printf '%.5s' "$id") + 2))
marker=192.0.2.9
started=0
created=0
creating=0
exec 5<"$root" || exit 1
take_lock 5 "$root"
# Pin relative I/O to the directory we locked, even on firmware with a
# non-sticky /tmp. Never follow a replacement path during recovery.
cd -P "$root" && [ . -ef "/proc/$$/fd/5" ] && private_dir . || fail directory 64
trap 'rc=$?; finish' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

if [ "$action" = recover ]; then
	[ -e "$pending" ] || [ -L "$pending" ] || { echo 'trial: clean'; exit 0; }
	take_shared
	creating=1
	rollback || fail recovery_required 70
	echo 'trial: recovered'
	exit 0
fi
[ ! -e "$pending" ] && [ ! -L "$pending" ] || fail pending 75
tool=./node-tool
if [ ! -e "$tool" ] && [ ! -L "$tool" ]; then tool=/koolshare/bin/node-tool; fi
case "$action" in
cold-run|cold-recover|cold-resume)
	for name in dual helpers launch ondemand cold; do
		lib="/koolshare/ss/ss_shunt_$name.sh"
		if [ -e "./ss_shunt_$name.sh" ] || [ -L "./ss_shunt_$name.sh" ]; then lib="./ss_shunt_$name.sh"; fi
		regular "$lib" || fail cold_library 64
		. "$lib" || exit 1
	done
	if [ -e ./dns-mode ] || [ -L ./dns-mode ]; then
		regular ./dns-mode && regular ./ss_shunt_chinadns.sh || fail dns_library 64
		if [ -e ./ss_dns_joint.sh ]; then
			regular ./ss_dns_joint.sh || fail dns_library 64
			. ./ss_dns_joint.sh || exit 1
		fi
		od_engine=chinadns
		if [ -e ./od-smartdns ] || [ -L ./od-smartdns ]; then
			regular ./od-smartdns && regular ./ss_dns_smartdns.sh && regular ./ss_shunt_smartdns.sh || fail smartdns_library 64
			. ./ss_dns_smartdns.sh || exit 1
			. ./ss_shunt_smartdns.sh || exit 1
			od_engine=smartdns
		else
			regular ./ss_dns_chinadns.sh || fail dns_library 64
			. ./ss_dns_chinadns.sh || exit 1
		fi
		. ./ss_shunt_chinadns.sh || exit 1
		od_dns_mode || fail dns_path 64
	fi
	if [ -f ./ss_shunt_tiers.sh ]; then
		for lib in ss_common_util ss_partial_apply ss_cron ss_shunt_dispatch ss_shunt_managed hot tier_entry ss_shunt_tiers; do
			regular "./$lib.sh" || fail tiers_library 64
			. "./$lib.sh" || exit 1
		done
	fi
	if [ -f ./ss_shunt_txn_lab.sh ]; then
		for lib in ss_shunt_transaction ss_shunt_txn_lab; do
			regular "./$lib.sh" || fail ledger_library 64
			. "./$lib.sh" || exit 1
		done
	fi
	if [ -f ./ss_shunt_catalog.sh ]; then
		regular ./ss_shunt_catalog.sh || fail catalog_library 64
		. ./ss_shunt_catalog.sh || exit 1
	fi
	cold_ledger="$root/shunt-ledger"
	if [ -f ./ss_shunt_archive.sh ]; then
		regular ./ss_shunt_archive.sh || fail archive_library 64
		. ./ss_shunt_archive.sh || exit 1
		cold_ledger=$(fss_archive_prepare "$root/configs") || fail archive_directory 65
	fi
	if [ -f ./ss_shunt_bridge_host.sh ]; then
		regular ./ss_shunt_bridge_host.sh && regular ./ss_admin_policy.sh || fail bridge_library 64
		. ./ss_admin_policy.sh || exit 1
		. ./ss_shunt_bridge_host.sh || exit 1
		profile_root="$root/bridge-private"
	fi
	trial_cold "$action"
	exit $? ;;
dual-probe|dual-run|dual-recover)
	if [ "$action" = dual-run ]; then
		lib=/koolshare/ss/ss_shunt_ondemand.sh
		if [ -e ./ss_shunt_ondemand.sh ] || [ -L ./ss_shunt_ondemand.sh ]; then lib=./ss_shunt_ondemand.sh; fi
		regular "$lib" || fail ondemand_library 64
		. "$lib" || exit 1
	fi
	lib=/koolshare/ss/ss_shunt_dual.sh
	if [ -e ./ss_shunt_dual.sh ] || [ -L ./ss_shunt_dual.sh ]; then lib=./ss_shunt_dual.sh; fi
	regular "$lib" || fail dual_library 64
	. "$lib" || exit 1
	take_shared
	trial_dual "$action"
	exit $? ;;
udp4-run|udp4-recover)
	lib=/koolshare/ss/ss_shunt_udp4.sh
	if [ -e ./ss_shunt_udp4.sh ] || [ -L ./ss_shunt_udp4.sh ]; then lib=./ss_shunt_udp4.sh; fi
	regular "$lib" || fail udp4_library 64
	. "$lib" || exit 1
	take_shared
	trial_udp4 "$action"
	exit $? ;;
tcp4-run|tcp4-recover)
	lib=/koolshare/ss/ss_shunt_tcp4.sh
	if [ -e ./ss_shunt_tcp4.sh ] || [ -L ./ss_shunt_tcp4.sh ]; then lib=./ss_shunt_tcp4.sh; fi
	regular "$lib" || fail tcp4_library 64
	. "$lib" || exit 1
	take_shared
	trial_tcp4 "$action"
	exit $? ;;
helpers-*)
	lib=/koolshare/ss/ss_shunt_helpers.sh
	if [ -e ./ss_shunt_helpers.sh ] || [ -L ./ss_shunt_helpers.sh ]; then lib=./ss_shunt_helpers.sh; fi
	regular "$lib" || fail helper_library 64
	. "$lib" || exit 1
	take_shared
	trial_helpers "$action"
	exit $? ;;
xray-check)
	# The legacy generator cannot express scoped trees. Never fall back to
	# build-shunt-config or open the active xray.json for a candidate check.
	regular "$tool" && [ -x "$tool" ] && "$tool" --help 2>&1 | grep -q 'node-tool shunt-xray ' ||
		fail unsupported_v2 65
	regular ./xray-request.json || fail request 64
	"$tool" shunt-xray --stdin --output-dir "$root/cold" <./xray-request.json || fail candidate_rejected 65
	private_dir ./cold && regular ./cold/xray.json || fail invalid_candidate 65
	env -i PATH="$PATH" "xray.location.asset=/koolshare/ss/rules_ng2/dat" \
		/koolshare/bin/xray run -test -c ./cold/xray.json </dev/null >/dev/null 2>&1 ||
		fail xray_rejected 65
	echo 'trial: xray_checked'
	exit 0 ;;
slots-*)
	lib=/koolshare/ss/ss_shunt_slots.sh
	if [ -e ./ss_shunt_slots.sh ] || [ -L ./ss_shunt_slots.sh ]; then lib=./ss_shunt_slots.sh; fi
	regular "$lib" || fail slot_library 64
	. "$lib" || exit 1
	take_shared
	trial_slots "$action"
	exit $? ;;
esac
regular "$tool" && [ -x "$tool" ] && "$tool" --help 2>&1 | grep -q 'node-tool shunt-plan ' ||
	{ echo 'trial: legacy'; exit 0; }
regular ./request.json || fail request 64
plan=$("$tool" shunt-plan --stdin <./request.json) || fail rejected
printf '%s\n' "$plan" | jq -es 'length==1 and (.[0] |
	.ok==true and .offline==true and .routingCompiled==true and .status=="planned"
	and .schemaVersion==2 and .planVersion==1 and .errors==[])' >/dev/null || fail rejected
[ "$action" != check ] || { echo 'trial: checked'; exit 0; }

take_shared
set_state
[ "$?" = 1 ] || fail "set busy or unreadable" 75
mkdir "$pending" || fail pending 75
printf 'v1 %s\n' "$id" >"$pending/owner" || fail journal 70
started=1
printf '%s\n' "$plan" >"$pending/plan" || fail plan
creating=1
ipset create "$set_name" hash:ip family inet hashsize 64 maxelem "$cap" || fail create
created=1
printf '%s %s\n' "$set_name" "$cap" >"$pending/created" || fail journal
ipset add "$set_name" "$marker" && owned_set 1 || fail marker
printf '%s\n' "$marker" >"$pending/ready" || fail journal
[ "$action" != abort ] || fail aborted
started=0
echo 'trial: staged'
