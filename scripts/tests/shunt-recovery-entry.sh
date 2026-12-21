#!/usr/bin/env bash
# Verify the actual early exits. Never execute the live service bodies.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
cfg="$repo/fancyss/ss/ssconfig.sh"
dir=$(mktemp -d)
trap 'rm -r "$dir"' EXIT
cd "$dir"
mkdir -p configs/fancyss/shunt-ledger
sed "s|/koolshare|$dir|g" "$repo/fancyss/scripts/ss_partial_apply.sh" >partial.sh
. ./partial.sh
# The trial controller tests the real coordinator. Here substitute the
# service adapter only, checking that the lock is already held.
LOCK_FILE="$dir/lock"
set_lock() { exec 1000>"$LOCK_FILE"; flock -x 1000; }
dbus() { echo "${enabled:-1}"; }
unset_lock() { exec 1000>&-; }
txn_dir="$dir/configs/fancyss/shunt-ledger"
txn_host_restore() { :; }
txn_recover() { :; }
hot_rollback() {
	[ "$1" = --v2 ] || exit 88
	flock -n "$LOCK_FILE" true && exit 89
	echo "$SERVICE_ACTION" >>calls
	return "$outcome"
}
for SERVICE_ACTION in start start_nat restart failover apply; do
	case "$SERVICE_ACTION" in
	apply) sed -n '/^	exec 1000>\/var\/lock\/koolss.lock/,/^	apply_pending_transaction apply /p' "$cfg" |
		sed "s|/var/lock/koolss.lock|$LOCK_FILE|g" >gate ;;
	*)
		label=$SERVICE_ACTION
		case "$label" in start|start_nat) label='start|start_nat' ;; esac
		sed -n "/^$label)\$/,/^	apply_pending_transaction /p" "$cfg" |sed '1d' >gate ;;
	esac
	[ "$(grep -c 'apply_pending_transaction ' gate)" = 1 ]
	[ "$(wc -l <gate)" -le 4 ]
	if [[ $SERVICE_ACTION == start* ]]; then
		: >calls
		: >"$txn_dir/txn.json"
		( enabled=0; . ./gate; exit 99 )
		[ ! -s calls ]
	fi
	for mode in clean recovered error unbound; do
		: >calls
		rm -f "$txn_dir/txn.json"
		want="$SERVICE_ACTION"
		outcome=0
		case "$mode" in
		clean) expected=29; want="" ;;
		recovered) touch "$txn_dir/txn.json"; expected=0 ;;
		error) touch "$txn_dir/txn.json"; outcome=1; expected=3 ;;
		unbound) ln -s missing "$txn_dir/txn.json"; want=""; expected=3 ;;
		esac
		rc=0
		(
			if [ "$mode" = unbound ]; then unset -f txn_host_restore; fi
			. ./gate
			exit 29
		) || rc=$?
		[ "$rc" = "$expected" ] && [ "$(cat calls)" = "$want" ] || {
			echo "unexpected $SERVICE_ACTION $mode $rc" >&2; exit 1
		}
		flock -n "$LOCK_FILE" true
	done
done
echo "B24 entry gates: 5 actions x 4 states passed"
