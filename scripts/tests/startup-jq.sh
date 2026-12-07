#!/usr/bin/env bash
# Run the real startup preflight before a sentinel for rule recovery/teardown.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/ks/bin" "$tmp/ks/scripts" "$tmp/fw" "$tmp/tools" "$tmp/upload"
real_jq=$(command -v jq)
ln -s "$(command -v which)" "$tmp/tools/which"
printf '#!/bin/sh\necho "${ENABLED:-1}"\n' >"$tmp/tools/dbus"
chmod +x "$tmp/tools/dbus"
sed "s#/koolshare/#$tmp/ks/#g" "$repo/fancyss/scripts/ss_jq.sh" >"$tmp/ks/scripts/ss_jq.sh"
{
	sed '/^# Recover an interrupted/,$d' "$repo/fancyss/ss/ssconfig.sh" |
		sed -e "s#/koolshare/#$tmp/ks/#g" -e "s#/tmp/upload/#$tmp/upload/#g" \
			-e "s@:/bin:/sbin:/usr/bin:/usr/sbin @:$tmp/fw:$tmp/tools @"
	echo 'echo prepared'
} >"$tmp/entry"
entry() { PATH="$tmp/ks/bin:$tmp/fw:$tmp/tools" /bin/sh "$tmp/entry" "$1"; }
missing() {
	if entry "$1" >"$tmp/out" 2>&1; then exit 1; fi
	grep -q 'jq.*覆盖安装' "$tmp/out"
	! grep -q prepared "$tmp/out"
	grep -q 'jq.*覆盖安装' "$tmp/upload/ss_log.txt"
}
for action in apply restart start start_nat failover; do missing "$action"; done
[[ $(entry stop) == prepared && $(ENABLED=0 entry start_nat) == prepared ]]
ln -s "$tmp/fw/jq" "$tmp/ks/bin/jq"
missing restart
ln -s "$real_jq" "$tmp/fw/jq"
[[ $(entry restart) == prepared ]]
rm "$tmp/ks/bin/jq"
[[ $(entry restart) == prepared && ! -e "$tmp/ks/bin/jq" ]]
rm "$tmp/fw/jq"
printf '#!/bin/sh\nexit 0\n' >"$tmp/ks/bin/jq"
chmod +x "$tmp/ks/bin/jq"
missing restart
ln -sf "$real_jq" "$tmp/ks/bin/jq"
[[ $(entry restart) == prepared ]]
echo 'Startup jq preparation, firmware fallback and disabled/stop paths passed'
