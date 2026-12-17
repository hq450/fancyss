#!/usr/bin/env bash
# Compare the native and applet-free paths, and resolve real loopback sockets.
set -eu
export LC_ALL=C
repo=$(cd "$(dirname "$0")/../.." && pwd)
export KSROOT="$repo/fancyss"
tmp=$(mktemp -d)
pids=()
trap 'for p in "${pids[@]}"; do kill "$p" 2>/dev/null || :; done; rm -rf "$tmp"' EXIT
. "$KSROOT/scripts/ss_node_common.sh"
mkdir "$tmp/path"
ln -s "$(command -v awk)" "$tmp/path/awk"
for s in '' abc 123456789 '中文 @+:%' $'a\nb\n\n' "$(printf '%0255d' 1)" "$(printf '%0256d' 1)" "$(printf '%04097d' 1)"; do
	sum=$(printf %s "$s" | cksum)
	printf -v expected '%08x' "${sum%% *}"
	[[ $(fss_identity_hash_v1 "$s") == "$expected" ]]
	[[ $(PATH="$tmp/path" fss_identity_hash_v1 "$s") == "$expected" ]]
done
# The canonical input retains a literal backslash and handles real controls
# and the ignored duplicate-slot annotation the same way as node-tool.
payload=$(fss_identity_secondary_payload_json '{"name":"a","type":"5","_identity_slot":"2","server":"\b\\b\f\u001f\u007f","_b64_mode":"raw"}')
[[ $payload == $'{"server":"\\u0008\\\\b\\u000C\\u001F\x7f","type":"5"}' ]]
[[ $(fss_identity_secondary_payload_json '{"type":"4","xray_network":""}' | jq -r .xray_network) == tcp ]]
[[ $(fss_identity_secondary_payload_json '{"type":"6","_source":"subscribe","naive_pass":"YSti"}' | jq -r .naive_pass) == 'a+b' ]]

cat >"$tmp/bind.py" <<'PY'
import ctypes, os, signal, socket, sys
family = socket.AF_INET6 if sys.argv[1] == '6' else socket.AF_INET
kind = socket.SOCK_STREAM if sys.argv[2] == 'tcp' else socket.SOCK_DGRAM
ctypes.CDLL(None).prctl(15, sys.argv[3].encode(), 0, 0, 0)
s = socket.socket(family, kind)
if family == socket.AF_INET6:
    s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
s.bind(('::1' if family == socket.AF_INET6 else '127.0.0.1', int(sys.argv[4])))
if kind == socket.SOCK_STREAM:
    s.listen()
print(s.getsockname()[1], flush=True)
signal.pause()
PY
[ -x /koolshare/bin/proc-tool ] || export FSS_PROC_TOOL="$(ls "$repo"/binaries/proc-tool/proc-tool-v*-linux-x86_64 2>/dev/null | head -n1)"
. "$KSROOT/scripts/ss_listeners.sh"
start_socket() {
	local path="$tmp/$1-$2-$3"
	python3 "$tmp/bind.py" "$1" "$2" "$3" "$4" >"$path" &
	pid=$!
	pids+=("$pid")
	for ((i=0;i<100;i++)); do [[ ! -s $path ]] || break; sleep .02; done
	read -r port <"$path"
}
for proto in tcp udp; do
	start_socket 4 "$proto" fss-qa-a 0
	v4=$pid
	start_socket 6 "$proto" fss-qa-b "$port"
	v6=$pid
	[[ $(fss_listener_owners "${proto}4" "$port" "$v4 $v6") == "$port $v4" ]]
	[[ $(fss_listener_owners "${proto}6" "$port" "$v4 $v6") == "$port $v6" ]]
	[[ $(fss_listener_owners "$proto" "$port" "$v4 $v6" local4) == "$port $v4" ]]
	if fss_listener_owners "${proto}4" "$port" "$v6"; then exit 1; fi
done
echo 'POSIX identities and IPv4/IPv6 TCP/UDP ownership passed.'

# Verify fss_plugin_listener_process validates naive (/proc/self/fd/0) and wt_gen_* rejects retired tcp flow/xtls.
mkdir -p "$tmp/ks/bin" "$tmp/proc/501" "$tmp/proc/502" "$tmp/proc/503"
ln -s /bin/sh "$tmp/ks/bin/naive"
ln -s /bin/sh "$tmp/proc/501/exe"
printf 'naive\0/proc/self/fd/0\0' >"$tmp/proc/501/cmdline"
ln -s /bin/sh "$tmp/proc/502/exe"
printf 'naive\0/tmp/other.json\0' >"$tmp/proc/502/cmdline"
ln -s /bin/true "$tmp/proc/503/exe"
printf 'naive\0/proc/self/fd/0\0' >"$tmp/proc/503/cmdline"
sed -e "s#/koolshare/#$tmp/ks/#g" -e "s#/proc/\\\$pid#$tmp/proc/\\\$pid#g" "$KSROOT/scripts/ss_listeners.sh" >"$tmp/listeners_test.sh"
(
	. "$tmp/listeners_test.sh"
	fss_plugin_listener_process 501 naive
	if fss_plugin_listener_process 502 naive; then exit 1; fi
	if fss_plugin_listener_process 503 naive; then exit 1; fi
)

sed -n '/^fss_xray_form_transport_issue()/,/^}/p' "$KSROOT/scripts/ss_base.sh" >"$tmp/webtest_guard.sh"
cat >"$tmp/webtest_check.sh" <<'EOF'
set -eu
. "$1"
if ! err1=$(fss_xray_form_transport_issue tcp "" "" xtls-rprx-direct tls 4 example.com none 0); then exit 1; fi
printf '%s\n' "$err1" | grep -q "流控"
if ! err2=$(fss_xray_form_transport_issue tcp "" "" "" xtls 4 example.com none 0); then exit 1; fi
printf '%s\n' "$err2" | grep -q "XTLS"
if ! err3=$(fss_xray_form_transport_issue tcp "" "" "" xtls 3 example.com "" 0); then exit 1; fi
printf '%s\n' "$err3" | grep -q "XTLS"
EOF
if command -v busybox >/dev/null; then
	busybox ash "$tmp/webtest_check.sh" "$tmp/webtest_guard.sh" "$tmp"
else
	sh "$tmp/webtest_check.sh" "$tmp/webtest_guard.sh" "$tmp"
fi
echo 'Naive listener validation and retired-transport form guards passed.'
