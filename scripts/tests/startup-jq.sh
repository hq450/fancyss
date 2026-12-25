#!/usr/bin/env bash
# Run the real startup preflight before a sentinel for rule recovery/teardown.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/ks/bin" "$tmp/ks/scripts" "$tmp/ks/ss" "$tmp/fw" "$tmp/tools" "$tmp/upload"
real_jq=$(command -v jq)
ln -s "$(command -v which)" "$tmp/tools/which"
ln -s "$(command -v date)" "$tmp/tools/date"
ln -s "$(command -v sleep)" "$tmp/tools/sleep"
cat >"$tmp/tools/dbus" <<SH
#!/bin/sh
if [ "\$1" = get ]; then
	echo "\${ENABLED:-1}"
elif [ "\$1" = set ]; then
	printf '%s\n' "\$2" >>"$tmp/dbus.writes"
fi
SH
chmod +x "$tmp/tools/dbus"
cat >"$tmp/ks/ss/ssconfig.sh" <<SH
#!/bin/sh
printf '%s\n' "\$*" >>"$tmp/stop.calls"
SH
chmod +x "$tmp/ks/ss/ssconfig.sh"
sed -e "s#/koolshare/#$tmp/ks/#g" -e "s#/tmp/upload/#$tmp/upload/#g" \
	"$repo/fancyss/scripts/ss_jq.sh" >"$tmp/ks/scripts/ss_jq.sh"
{
	sed '/^# Recover an interrupted/,$d' "$repo/fancyss/ss/ssconfig.sh" |
		sed -e "s#/koolshare/#$tmp/ks/#g" -e "s#/tmp/upload/#$tmp/upload/#g" \
			-e "s@:/bin:/sbin:/usr/bin:/usr/sbin @:$tmp/fw:$tmp/tools @"
	echo 'echo prepared'
} >"$tmp/entry"
entry() { PATH="$tmp/ks/bin:$tmp/fw:$tmp/tools" /bin/sh "$tmp/entry" "$1"; }
missing() {
	: >"$tmp/dbus.writes"
	: >"$tmp/stop.calls"
	if FSS_JQ_COUNTDOWN_SEC="${2:-0}" entry "$1" >"$tmp/out" 2>&1; then exit 1; fi
	grep -q 'jq.*覆盖安装' "$tmp/out"
	! grep -q prepared "$tmp/out"
	grep -q 'jq.*覆盖安装' "$tmp/upload/ss_log.txt"
	grep -qx 'XU6J03M6' "$tmp/upload/ss_log.txt"
	grep -qx 'ss_basic_enable=0' "$tmp/dbus.writes"
	grep -qx 'ss_basic_status=0' "$tmp/dbus.writes"
	grep -qx 'stop' "$tmp/stop.calls"
}
# Verify countdown output with a real 1s countdown on restart, then fast-check all startup actions.
missing restart 1
grep -q '插件将在 1 秒后自动关闭' "$tmp/upload/ss_log.txt"
grep -q '已完全关闭' "$tmp/upload/ss_log.txt"
for action in apply start start_nat failover; do missing "$action" 0; done
[[ $(entry stop) == prepared && $(ENABLED=0 entry start_nat) == prepared ]]
ln -s "$tmp/fw/jq" "$tmp/ks/bin/jq"
missing restart 0
grep -q '符号链接失效' "$tmp/upload/ss_log.txt"
ln -s "$real_jq" "$tmp/fw/jq"
[[ $(entry restart) == prepared ]]
rm "$tmp/ks/bin/jq"
[[ $(entry restart) == prepared && ! -e "$tmp/ks/bin/jq" ]]
rm "$tmp/fw/jq"
printf '#!/bin/sh\nexit 0\n' >"$tmp/ks/bin/jq"
chmod +x "$tmp/ks/bin/jq"
missing restart 0
grep -q '无法正常运行' "$tmp/upload/ss_log.txt"
ln -sf "$real_jq" "$tmp/ks/bin/jq"
[[ $(entry restart) == prepared ]]
echo 'Startup jq preparation, 5s countdown auto-close, firmware fallback and disabled/stop paths passed'
