#!/bin/sh
# Private B22 fixture; all sockets and all HTTP destinations are synthetic.
set -eu
umask 077
. ./ss_common_util.sh
. ./hot.sh
. ./ss_shunt_managed.sh
XRAY_BIN="${CORE:?}"
XAPI_TOOL_BIN="${TOOL:?}"
XRAY_CONFIG="$PWD/current.json"
XRAY_API_SERVER=127.0.0.1:28221
HOT_STATE_DIR="$PWD/state"
FSS_SHUNT_RUNTIME_ACTIVE_FILE="$PWD/legacy.active"
ss_basic_furl=http://probe.test:80/check
HOT_IGN4="B22_${SET_TOKEN:-$$}_4"
HOT_IGN6="B22_${SET_TOKEN:-$$}_6"
fault=none
die() { echo "FAILED $*" >&2; exit 1; }
hot_log() { printf '%s\n' "$*" >>messages; }
fss_shunt_xray_asset_dir() { echo "$PWD"; }
own() {
	[ "$(hot_proc_start_time "$1")" = "$2" ] &&
		tr '\000' '\n' <"/proc/$1/cmdline" | grep -Fxq "$3"
}
remember() {
	local ticks
	ticks=$(hot_proc_start_time "$1") && [ -n "$ticks" ] || die "worker exited"
	echo "$1 $ticks $2" >>workers
}
cleanup() {
	trap - EXIT INT TERM HUP
	if [ -s workers ]; then
		awk '{a[NR]=$0} END{for(i=NR;i;i--)print a[i]}' workers >to-stop
		while read -r pid ticks arg; do
			if own "$pid" "$ticks" "$arg"; then kill -TERM "$pid" || :; wait "$pid" 2>/dev/null || :; fi
		done <to-stop
	fi
	for setname in "$HOT_IGN4" "$HOT_IGN6"; do
		if [ -f "$setname.owned" ]; then ipset destroy "$setname" && rm "$setname.owned"; fi
	done
}
hot_core_id() {
	own "$core_pid" "$core_ticks" "$PWD/base.json" || return 1
	if [ -n "${PROC_TOOL:-}" ]; then
		[ "$("$PROC_TOOL" owners --ports 28221 --proto tcp4 --pids "$core_pid")" = "28221 $core_pid" ] || return 1
	fi
	echo "$core_pid:$core_ticks"
}
# Inject lost replies and one acknowledged-but-unapplied RPC in the lab
# runner only. The plugin has no special fault-handling test switches.
run() {
	local op="${2:-}" last=""
	for last in "$@"; do :; done
	if [ "$op" = handler-remove-outbound ]; then
		echo "remove $last" >>events
		if [ "$fault:$last" = refuse-remove:proxy2 ]; then return 0; fi
	elif [ "$op" = routing-replace-rules ] && [ "${3:-}" = --server ]; then
		echo "load ${last##*/}" >>events
		if [ "${last##*/}" = next.json ]; then
			if [ "$fault" = stale ]; then return 0; fi
			if [ "$fault" = lost-replace ]; then "$@" || return 1; return 1; fi
		fi
	elif [ "${5:-}" = ado ]; then
		echo "add ${last##*/}" >>events
		if [ "$fault" = lost-add ]; then "$@" || return 1; return 1; fi
	elif [ "$1" = curl ]; then
		echo probe >>events
	fi
	"$@"
}
request() {
	curl -fsS --max-time 5 --noproxy '' --socks5-hostname "127.0.0.1:$1" "http://$2:$3/read"
}
hold() {
	local label="$1"
	curl -fsSN --noproxy '' --max-time 230 --socks5-hostname 127.0.0.1:28223 \
		http://video.test:80/hold >"$label.stream" 2>"$label.err" &
	remember "$!" http://video.test:80/hold
	echo "$!" >"$label.pid"
}
check_streams() {
	local path was now label n
	for path in ./*.stream; do
		label=${path%.stream}
		label=${label#./}
		kill -0 "$(cat "$label.pid")" || die "$label disconnected"
		was=0
		if [ -f "$label.count" ]; then read -r was <"$label.count"; fi
		n=0
		while [ "$(wc -l <"$path")" -le "$was" ] && [ "$n" -lt 30 ]; do
			n=$((n+1))
			usleep 50000 2>/dev/null || sleep 1
		done
		now=$(awk -v label="$label" 'NF!=2 || $1!=label || $2!=NR {exit 1} END {print NR}' "$path") || die "stream sequence"
		[ "$now" -gt "$was" ] || die "$label stalled"
		echo "$now" >"$label.count"
	done
}
ignlists() {
	local HOT_WORK="$PWD/sets"
	mkdir "$HOT_WORK"
	for setname in "$HOT_IGN4" "$HOT_IGN6"; do
		fam=inet
		[ "$setname" = "$HOT_IGN4" ] || fam=inet6
		ipset create "$setname" hash:ip family "$fam" hashsize 64 maxelem 16 || die "set collision"
		: >"$setname.owned"
	done
	ipset add "$HOT_IGN4" 192.0.2.7
	ipset add "$HOT_IGN6" 2001:db8:22::7
	printf '%s\n' 1 2 3 4 >"$HOT_WORK/wanted.ids"
	echo '{"outbounds":[{"tag":"proxy1","settings":{"vnext":[{"address":"192.0.2.7"}]}},{"tag":"proxy2","settings":{"servers":[{"address":"192.0.2.8"}]}},{"tag":"proxy3","settings":{"address":"[2001:db8:22::7]"}},{"tag":"proxy4","settings":{"address":"2001:db8:22::8"}}]}' >"$HOT_WORK/next.json"
	hot_ensure_ignlist_ips && hot_ensure_ignlist_ips || die "server exemptions"
	[ "$(wc -l <"$HOT_WORK/added.ignlist")" -eq 2 ] || die "address ownership"
	ipset test "$HOT_IGN4" 192.0.2.8 2>/dev/null && ipset test "$HOT_IGN6" 2001:db8:22::8 2>/dev/null || die "missing"
	hot_rollback_ignlist_ips
	ipset test "$HOT_IGN4" 192.0.2.7 2>/dev/null && ipset test "$HOT_IGN6" 2001:db8:22::7 2>/dev/null || die "preexisting"
	if ipset test "$HOT_IGN4" 192.0.2.8 2>/dev/null || ipset test "$HOT_IGN6" 2001:db8:22::8 2>/dev/null;then die "address residue";fi
	echo "IPSET 4 6"
}
step() {
	local label="$1" next="$2" expected="$3" final="$5" rc=0 role=old other=pass tags list a b
	fault="$4"
	: >events
	hot_managed_apply "$next.json" "$label.checks" || rc=$?
	[ "$rc" = "$expected" ] || { tail -6 messages >&2;cat events >&2;die "$label rc=$rc"; }
	[ ! -d "$HOT_STATE_DIR/managed.pending" ] || die "pending"
	case "$final" in
	base) tags="proxy1 proxy8" ;;
	blue) role=blue; tags="proxy1 proxy2 proxy8" ;;
	moved) role=pass; other=blue; tags="proxy1 proxy2 proxy8" ;;
	green) role=green; tags="proxy1 proxy3 proxy8" ;;
	chain|full-chain) role=inner; tags="proxy1 proxy2 proxy4 proxy8" ;;
	esac
	a=$(request 28223 video.test 80) && b=$(request 28223 video.test 81) || die "$label new connection"
	[ "$a:$b" = "$role:$other" ] && [ "$(request 28224 foreign.test 80)" = pass ] || die "$label unexpected exit $a/$b"
	list=$(hot_list_outbounds current.tags && LC_ALL=C sort current.tags | awk '/^proxy/{printf "%s%s",n++?" ":"",$0}')
	[ "$list" = "$tags" ] || die "$label unexpected handlers $list"
	hot_check_live_rules "$XRAY_CONFIG" || die "$label readback"
	jq -e --slurpfile src base.json --slurpfile wanted "$final.json" '
		def others: .routing.rules|map(select(.ruleTag|startswith("fss_m_")|not));
		def ours: .routing.rules|map(select(.ruleTag|startswith("fss_m_")));
		(others==($src[0]|others)) and (ours==($wanted[0]|ours)) and
		([.routing.rules[].ruleTag]==[$src[0].routing.rules[].ruleTag]) and
		([.outbounds[].tag]|sort)==($ARGS.named.tags|split(" "))' --arg tags "$tags" "$XRAY_CONFIG" >/dev/null || die "$label ordering"
	case "$label" in
	unchanged|idempotent|relay-repeat|unverified|wrong-live|reject-*) [ ! -s events ] || die "mutated on no-op" ;;
	first) hold blue ;;
	bad-endpoint) grep -qx probe events && ! grep -qx 'load next.json' events || die "switched before probe" ;;
	lost-add) grep -qx 'remove proxy2' events || die "unconfirmed add" ;;
	lost-replace|stale-conditions) grep -qx 'load old.json' events || die "old config not replayed" ;;
	both-new) [ "$(grep -cx probe events)" -eq 2 ] && grep -qx 'relay blue inner' peer.log || die "new chain" ;;
	relay) grep -qx 'relay blue inner' peer.log || die "chain not traversed" ;;
	refuse-cleanup) grep -qx 'add restore.json' events || die "child not restored" ;;
	esac
	if grep -qx 'add add.json' events && [ "$rc" = 0 ]; then
		awk '/^probe$/{p=NR} /^load next.json$/{l=NR} END{exit !(p>0 && l>p)}' events || die "probe order"
	fi
	if [ "$label" = first ]; then sleep 1; fi
	check_streams
	printf 'STEP %s %s %s %s |%s| ' "$label" "$rc" "$a" "$b" "$tags"
	tr '\n' ',' <events
	echo
}
[ ! -e workers ] && [ -x "$PEER" ] || exit 1
trap cleanup EXIT
trap 'exit 1' INT HUP TERM
mkdir state
exec 8>state/lock
flock -n 8
: >messages
: >legacy.active
cp base.json current.json
ignlists
"$PEER" >peer.log 2>&1 8>&- &
peer_pid=$!
remember "$peer_pid" "$PEER"
"$CORE" run -c "$PWD/base.json" </dev/null >xray.log 2>&1 8>&- &
core_pid=$!
remember "$core_pid" "$PWD/base.json"
core_ticks=$(hot_proc_start_time "$core_pid")
sleep 1
grep -qx ready peer.log && hot_core_id >/dev/null && hot_check_live_rules current.json || die "startup"
hold old
sleep 1
. ./commands
hot_core_id >/dev/null
sleep 1
check_streams
[ "$(grep -c ' /hold$' peer.log)" -eq 2 ] || die "reconnect"
[ "$(wc -l <state/managed.tags)" -eq 1 ] || die "stale ownership"
[ "$(wc -l <state/managed.ign)" -eq 1 ] || die "stale server address"
echo "CONTINUOUS $(cat old.count) $(cat blue.count)"
echo DONE
