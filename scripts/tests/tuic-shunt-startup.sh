#!/usr/bin/env bash
# Loopback-only regression of the legacy sidecar launcher. Pass an x86_64
# proc-tool. The delayed test listener never forwards a connection.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
if [ "$$" != 1 ] || [ "${FSS_TUIC_NS:-}" != isolated ]; then
	export FSS_TUIC_NS=isolated
	exec unshare -Urnpf --mount-proc bash "$0" "$@"
fi
ip link set lo up
umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cp "$1" "$tmp/bin/proc-tool"
sed '/if (strstr(data, "fail-start"))/a\    if (strstr(data,"slow-start")) usleep(3250000);' \
	"$repo/scripts/tests/fixtures/shunt-v2-b12/listen.c" >"$tmp/listen.c"
cc -O2 -Wall -Werror "$tmp/listen.c" -o "$tmp/bin/tuic-client"
for f in fss_shunt_tuic_owned fss_shunt_tuic_wait fss_shunt_start_one_sidecar; do
	sed -n "/^$f() {/,/^}/p" "$repo/fancyss/scripts/ss_node_shunt.sh"
done | sed "s|/koolshare|$tmp|g" >"$tmp/functions.sh"
cd "$tmp"
busybox sh -eu <<'SH'
. ./functions.sh
FSS_SHUNT_SIDECAR_DIR="$PWD/run"
mkdir run
echo '{"local":{"server":"127.0.0.1:24780"},"lazy":false,"case":"slow-start"}' >source
start() { fss_shunt_start_one_sidecar tuic 12 24780 "$PWD/source"; }
# A stale PID cannot turn an unrelated process into an owned relay.
sleep 60 &
foreign=$!
echo "$foreign" > run/tuic_12.pid
start
kill -0 "$foreign"
pid=$(cat run/tuic_12.pid)
test "$pid" != "$foreign"
start
test "$pid" = "$(cat run/tuic_12.pid)"
test "$(bin/proc-tool owners --proto tcp4 --ports 24780 --pids all)" = "24780 $pid"
kill "$pid"
wait "$pid" 2>/dev/null || :
mv bin/proc-tool bin/proc-tool.disabled
echo '{"local":{"server":"127.0.0.1:24780"},"lazy":false}' >source
start
pid=$(cat run/tuic_12.pid)
# A different listener on the requested port must not pass the fallback.
echo '{"local":{"server":"127.0.0.1:24781"}}' >other
bin/tuic-client -c "$PWD/other" &
second=$!
bin/proc-tool.disabled wait --pid "$second" --port 24781 --proto tcp4 --timeout-ms 1500 >/dev/null
if fss_shunt_tuic_wait "$pid" 24781 "$PWD/run/tuic_12.json" 100; then exit 1; fi
kill "$pid" "$second" "$foreign"
wait "$pid" 2>/dev/null || :
mv bin/proc-tool.disabled bin/proc-tool
echo '{"case":"fail-start"}' >source
if start; then exit 1; fi
test ! -e run/tuic_12.pid
test ! -e run/tuic_12.json
echo 'TUIC delayed bind, reuse, stale PID, socket ownership and failed-start cleanup passed'
SH
