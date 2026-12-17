#!/usr/bin/env bash
# Check ash's parse-time aliases after nested sources and on a first installation.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export KSROOT=$tmp/ks
mkdir -p "$KSROOT/scripts" "$tmp/pkg/scripts"
cat >"$KSROOT/scripts/base.sh" <<'SH'
alias echo_date='echo 【$(date "+%Y年%m月%d日 %T")】:'
dbus() { :; }
SH
for lib in ss_common_util ss_jq ss_log ss_node_common ss_subscribe_profile_lib ss_node_shunt; do
	ln -s "$repo/fancyss/scripts/$lib.sh" "$KSROOT/scripts/$lib.sh"
	ln -s "$repo/fancyss/scripts/$lib.sh" "$tmp/pkg/scripts/$lib.sh"
done
cat >"$tmp/probe.sh" <<'SH'
. "$KSROOT/scripts/ss_node_common.sh"
cold() { echo_date "$@"; }
. "$KSROOT/scripts/ss_subscribe_profile_lib.sh"
subscription() { echo_date "$@"; }
. "$KSROOT/scripts/ss_node_shunt.sh"
switch_node() { echo_date "$@"; }
cold 'first message'
subscription 'second message'
switch_node '100% literal\path'
fss_shunt_log 'fourth message'
SH
check() {
	local entry=$1 expected=$2
	shift 2
	"$@" "$entry" >"$tmp/log"
	[[ $(wc -l <"$tmp/log") -eq $expected ]]
	[[ $(grep -Ec '^【[0-9]{8} [0-9]{2}:[0-9]{2}:[0-9]{2}】: ' "$tmp/log") -eq $expected ]]
}
check "$tmp/probe.sh" 4 bash -O expand_aliases
grep -Fq '100% literal\path' "$tmp/log"
if command -v busybox >/dev/null; then check "$tmp/probe.sh" 4 busybox ash; fi

# The installer must be able to log before any fancyss helper is installed.
rm "$KSROOT"/scripts/ss_*.sh
sed '/^module=/,$d;s|source /koolshare/scripts/base.sh|source "$KSROOT/scripts/base.sh"|' \
	"$repo/fancyss/install.sh" >"$tmp/pkg/install.sh"
printf '%s\n' 'echo_date "offline install"' >>"$tmp/pkg/install.sh"
check "$tmp/pkg/install.sh" 1 bash -O expand_aliases
if command -v busybox >/dev/null; then check "$tmp/pkg/install.sh" 1 busybox ash; fi
echo 'Compact log timestamps survived nested imports and fresh installation'
