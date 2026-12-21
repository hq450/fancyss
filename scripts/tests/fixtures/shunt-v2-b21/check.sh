#!/bin/sh
# B21 private gRPC endpoint and two loopback-only blackhole inbounds.
# Run only with the synthetic base.json and command list from shunt-xapi.py.
set -eu
umask 077
api=127.0.0.1:28121
x="${CORE:?missing isolated Xray}"
tool="${TOOL:?missing xapi-tool}"
pid=""
birth=""
die() { echo "FAILED $*" >&2; exit 1; }
ticks() { awk '$3!="Z"{print $22}' "/proc/$pid/stat" 2>/dev/null; }
owned() {
	[ -n "$pid" ] && [ -n "$birth" ] && [ "$(ticks)" = "$birth" ] &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$PWD/base.json"
}
stop() {
	trap - EXIT HUP TERM INT
	if owned; then
		kill -TERM "$pid"
		wait "$pid" || :
	fi
}
verify() {
	owned || die "worker changed"
	if [ -n "${PROC_TOOL:-}" ]; then
		[ "$("$PROC_TOOL" owners --ports 28121 --proto tcp4 --pids "$pid")" = "28121 $pid" ] || die "wrong API owner"
	fi
}
apply() {
	verify
	case "$1" in
	native) "$x" api adrules --server="$api" "$2.json" >native.log 2>&1 || die "native $2" ;;
	zig) "$tool" routing-replace-rules --server "$api" --config "$2.json" >zig.log || die "zig $2" ;;
	esac
	echo "APPLY $1 $2"
}
probe() {
	local id="$1" want="$2" result
	shift 2
	result=$("$tool" routing-test-route --server "$api" "$@") || die "$id TestRoute"
	[ "$result" = "{\"outbound_tag\":\"$want\"}" ] || die "$id got $result expected $want"
	echo "TEST $id $want"
}
reject() {
	local rc=0
	"$tool" routing-replace-rules --server "$api" --config "$1.json" >refused.log 2>&1 || rc=$?
	[ "$rc" = "$2" ] && [ -s refused.log ] || die "$1 code $rc"
	echo "BLOCK $1 $rc"
}
checkold() {
	probe old-443 miss --inbound-tag probe --port 443
	probe old-444 hit --inbound-tag probe --port 444
}
native_fallback() {
	apply native fallback
	probe os-hit hit --inbound-tag probe --port 443
	probe os-miss miss --inbound-tag probe --port 444
}
api_errors() {
	verify
	# The duplicate ruleTag is only rejected by the core in this case.
	if "$x" api adrules --server="$api" repeat.json >bad.log 2>&1; then die "native duplicate"; fi
	grep -q 'duplicate ruleTag' bad.log || die "missing native error"
	probe native-survives hit --inbound-tag probe --port 443
	if "$tool" routing-replace-rules --server "$api" --config repeat.json >bad.log 2>&1; then die "gRPC duplicate"; fi
	grep -q 'GrpcCallFailed' bad.log || die "missing RPC failure"
	probe rpc-survives hit --inbound-tag probe --port 443
	if "$tool" routing-test-route --server "$api" --ip 192.0.2.7 --network tcp --port 443 --unknown x >bad.log 2>&1; then die "unknown query"; fi
	if "$tool" routing-add-rule --server "$api" --target-tag hit --network tcp --source-port 1234 >bad.log 2>&1; then die "unknown append condition"; fi
	if "$tool" routing-replace-rules --server "$api" --config moved.json --unknown ignored >bad.log 2>&1; then die "unknown replace option"; fi
	probe arguments-survive hit --inbound-tag probe --port 443
	echo "FAILURES native grpc cli"
}
shell_policy() (
	verify
	. ./hot.sh
	HOT_WORK="$PWD"
	XRAY_BIN="$x"
	XRAY_API_SERVER="$api"
	XAPI_TOOL_BIN="$tool"
	hot_log() { echo "$*" >>policy.log; }
	fss_shunt_xray_asset_dir() { echo "$PWD"; }
	run() {
		if [ "$1" = env ]; then echo native >>calls; fi
		"$@"
	}
	: >calls
	hot_replace_rules moved.json
	probe shell-444 hit --inbound-tag probe --port 444
	for item in bad-protcol bad-batch empty repeat; do
		if hot_replace_rules "$item.json"; then die "$item accepted";fi
		checkold
	done
	[ ! -s calls ] || die "unapproved native retry"
	hot_replace_rules os-miss.json
	probe shell-os-miss miss --inbound-tag probe --port 443
	hot_replace_rules fallback.json
	probe shell-os-hit hit --inbound-tag probe --port 443
	if hot_replace_rules native-fail.json; then die "native error reported success";fi
	probe shell-preserved hit --inbound-tag probe --port 443
	[ "$(wc -l <calls)" -eq 3 ] || die "native call count"
	echo "SHELL validated-fallback-only"
)
wire() {
	local kind="$1" port="$2" expected="$3" label="$4" count tries=0
	verify
	count=$(wc -l <access.log)
	if [ "$kind" = tcp ]; then
		curl -s --noproxy '' --socks5-hostname 127.0.0.1:28122 --max-time 3 -o /dev/null "http://$label:$port/" || :
	elif [ -n "${PROC_TOOL:-}" ]; then
		/koolshare/bin/dnsclient -q -4 -p 28123 -t 1 -i 0 @127.0.0.1 probe.test >/dev/null 2>&1 || :
	else
		python3 -BS -c 'import socket; socket.socket(socket.AF_INET,socket.SOCK_DGRAM).sendto(b"probe",("127.0.0.1",28123))'
	fi
	while [ "$tries" -lt 30 ]; do
		if tail -n "+$((count+1))" access.log | grep -F "accepted $kind:$label:$port " | grep -Fq " -> $expected]"; then
			echo "WIRE $kind $label $port $expected"
			return
		fi
		tries=$((tries+1))
		usleep 50000 2>/dev/null || sleep 0.05
	done
	tail -3 access.log >&2
	die "traffic $kind $port"
}
wireports() {
	local n action
	for n in 442 443 444; do
		action=miss
		if [ "$n" = "$1" ]; then action=hit; fi
		wire tcp "$n" "$action" probe.test
	done
}
wirecombo() {
	apply zig packet
	wire tcp 443 hit probe.test
	wire tcp 443 miss other.test
	wire tcp 442 miss probe.test
	wire udp 443 hit 192.0.2.7
}
append() {
	verify
	# No wildcard ahead of the appended rule.
	"$tool" routing-replace-rules --server "$api" --config before-append.json >/dev/null
	"$tool" routing-add-rule --server "$api" --target-tag hit --rule-tag inserted --port 80,443-444 --network tcp --protocol tls --inbound-tag probe >/dev/null
	probe inserted hit --inbound-tag probe --port 444 --protocol tls
	if "$tool" routing-test-route --server "$api" --inbound-tag probe --port 442 --protocol tls >bad.log 2>&1; then die "false hit"; fi
	if "$tool" routing-add-rule --server "$api" --target-tag hit --rule-tag inserted --network tcp >bad.log 2>&1; then die "duplicate append"; fi
	echo "FAILURES no-route duplicate-append"
}
[ -f commands ] && [ -f base.json ] && [ -x "$x" ] && [ -x "$tool" ] || die "missing lab inputs"
if [ -n "${PROC_TOOL:-}" ]; then
	awk '$2 ~ /:(6DD9|6DDA|6DDB)$/ {busy=1} END {exit busy}' /proc/net/tcp /proc/net/tcp6 /proc/net/udp /proc/net/udp6 || die "occupied"
fi
trap stop EXIT
trap 'exit 1' INT HUP TERM
: >access.log
"$x" run -c "$PWD/base.json" </dev/null >lab.log 2>&1 &
pid=$!
birth=$(ticks)
echo "$pid $birth" >worker
n=0
while ! "$tool" routing-list-rule --server "$api" >list.json 2>/dev/null || ! grep -q '"tail"' list.json; do
	n=$((n+1))
	[ "$n" -le 60 ] && kill -0 "$pid" 2>/dev/null || die "readiness"
	usleep 50000 2>/dev/null || sleep 0.05
done
verify
. ./commands
verify
echo DONE
