#!/usr/bin/env bash
# Check the installer reader and the DNS diagnostic decision without mounting filesystems.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

sed -n '/^mount_available_kb() {/,/^}/p' "$repo/fancyss/install.sh" > installer-fn
sed -n '/^detect_dig(){/,/^}/p' "$repo/fancyss/scripts/ss_dns_test.sh" |
    sed 's@/koolshare/bin/dig@./jffs-dig@g; s@/tmp/dig_install/dig@./tmp-dig@g' > dns-fn
source installer-fn
source dns-fn
df() { cat mounts; }
echo_date() { :; }
install_dig_jffs() { DIG_BIN=jffs; }
install_dig_tmp() { DIG_BIN=tmp; }

# Put a nested mount on either side of a parent row. BusyBox may wrap long source names.
cat > mounts <<'ROWS'
Filesystem           1K-blocks      Used Available Use% Mounted on
bind                  24576      4096    20480  16% /jffs/.koolshare/bin/asd
source-name-too-long-for-the-first-column
                      16384      4096    12288  25% /jffs
data                  16384      8192     8192  50% /data
child                  8192      8088      104  98% /data/cache
ROWS
[[ $(mount_available_kb /jffs) == 12288 ]]
[[ $(mount_available_kb /data) == 8192 ]]
detect_dig
[[ $DIG_BIN == jffs ]]

for free in 0 6108 8152 8156 8160; do
    printf 'jffs 16384 %s %s 50%% /jffs\nchild 65536 0 65536 0%% /jffs/sub\n' "$((16384-free))" "$free" > mounts
    DIG_BIN=
    detect_dig
    if (( free >= 8156 )); then [[ $DIG_BIN == jffs ]]; else [[ $DIG_BIN == tmp ]]; fi
done

printf 'child 65536 0 65536 0%% /jffs/sub\nchild 8192 0 8192 0%% /data/cache\n' > mounts
[[ -z $(mount_available_kb /jffs) && -z $(mount_available_kb /data) ]]
DIG_BIN=
detect_dig
[[ $DIG_BIN == tmp ]]
echo 'mount space and dig selection passed'

# Exercise BusyBox ash pre-flight JFFS space checks and P*.sh rollback in install.sh.
sed -n '/^FSS_DATA_OFFLOAD_BINS=/p;/^FSS_DATA_CLEANUP_BINS=/p;/^get_ubi_leb_size()/,/^}/p;/^system_has_entropy_daemon()/,/^}/p;/^exit_install()/,/^}/p;/^cleanup_install_tmp()/,/^}/p;/^mount_available_kb()/,/^}/p;/^measure_paths_kb()/,/^}/p;/^estimate_reclaimable_jffs_kb()/,/^}/p;/^estimate_reclaimable_data_kb()/,/^}/p;/^estimate_candidate_jffs_need_kb()/,/^}/p;/^install_now()/,/^}/p' "$repo/fancyss/install.sh" |
	sed -e "s#/koolshare/#$tmp/ks/#g" \
		-e "s#/koolshare\"#$tmp/ks\"#g" \
		-e "s#/tmp/ss_backup#$tmp/ss_backup#g" \
		-e "s#/tmp/shadowsocks#$tmp/shadowsocks#g" \
		-e "s#/tmp/test_size#$tmp/test_size#g" \
		-e "s# /jffs# $tmp/jffs#g" \
		-e "s#\"/jffs\"#\"$tmp/jffs\"#g" \
		-e "s#/data/#$tmp/data/#g" \
		-e "s#\"/data\"#\"$tmp/data\"#g" \
		-e "s# /data# $tmp/data#g" \
		-e "s#/usr/bin/jq#$tmp/usr_jq#g" >"$tmp/install_fns.sh"

cat >"$tmp/precheck.sh" <<'ASH'
set -eu
repo=$1
tmp=$2
DIR="$tmp/shadowsocks"
pkg_dir="$DIR"
PKG_NAME=fancyss
PKG_ARCH=qca
PKG_TYPE=full
export DIR PKG_NAME PKG_ARCH PKG_TYPE

mkdir -p "$tmp/ks/ss/postscripts" "$tmp/ks/scripts" "$tmp/ks/webs" "$tmp/ks/bin" "$tmp/ks/res" "$tmp/shadowsocks/ss" "$tmp/shadowsocks/bin" "$tmp/shadowsocks/scripts" "$tmp/shadowsocks/webs" "$tmp/shadowsocks/res" "$tmp/jffs" "$tmp/data"
printf '3.5.31\n' >"$DIR/ss/version"
printf 'qca\n' >"$DIR/.valid"
printf '#!/bin/sh\n' >"$DIR/bin/jq"
chmod +x "$DIR/bin/jq"
printf 'new-payload\n' >"$DIR/bin/xray"
printf 'old-asp\n' >"$tmp/ks/webs/Module_shadowsocks.asp"
printf 'old-ss\n' >"$tmp/ks/ss/ssconfig.sh"
printf 'user-postscript\n' >"$tmp/ks/ss/postscripts/P99user.sh"
printf 'ss_basic_enable=1\n' >"$tmp/dbus.db"
: >"$tmp/stop.called"

df() {
	local avail
	avail=$(cat "$tmp/jffs_avail")
	[ -n "$avail" ] && printf '/dev/ubi0_4 40960 10000 %s 25%% %s/jffs\n' "$avail" "$tmp" || printf '/dev/root 40960 10000 30000 25%% /\n'
}
mount() { printf '/dev/ubi0_4 on %s/jffs type ubifs (rw,relatime)\n' "$tmp"; }
dbus() {
	case "$1" in
	get) sed -n "s/^$2=//p" "$tmp/dbus.db" | tail -n 1 ;;
	set) ;;
	esac
}
sh() {
	case "$*" in
	*"ssconfig.sh stop"*) printf 'stopped\n' >>"$tmp/stop.called" ;;
	esac
}
select_install_jq() { printf '%s\n' "$tmp/shadowsocks/bin/jq"; }
echo_date() { printf '%s\n' "$*" >>"$tmp/install.log"; }
version_lt() { return 1; }
get_pkg_field_from_file() { printf 'full\n'; }
check_empty_node() { :; }
cleanup_legacy_smartdns_user_configs() { :; }
cleanup_jffs_install_tmp() { :; }
is_fancyss_self_update_install() { return 1; }
curl() { :; }
seed_pkg_dir() {
	mkdir -p "$DIR/ss" "$DIR/bin" "$DIR/scripts" "$DIR/webs" "$DIR/res"
	printf '3.5.31\n' >"$DIR/ss/version"
	printf 'qca\n' >"$DIR/.valid"
	printf '#!/bin/sh\n' >"$DIR/bin/jq"
	chmod +x "$DIR/bin/jq"
	printf 'new-payload\n' >"$DIR/bin/xray"
}

. "$tmp/install_fns.sh"

# Case 1: unreadable /jffs free space exits before stopping service or touching files.
seed_pkg_dir
: >"$tmp/jffs_avail"
if (install_now); then echo "expected failure when /jffs unreadable" >&2; exit 1; fi
[ ! -s "$tmp/stop.called" ]
[ "$(cat "$tmp/ks/webs/Module_shadowsocks.asp")" = "old-asp" ]
[ "$(cat "$tmp/ks/ss/postscripts/P99user.sh")" = "user-postscript" ]

# Case 2: insufficient JFFS space fails pre-flight and keeps all existing files, P*.sh, and DBus intact.
seed_pkg_dir
printf '512\n' >"$tmp/jffs_avail"
if (install_now); then echo "expected failure when /jffs insufficient" >&2; exit 1; fi
[ ! -s "$tmp/stop.called" ]
[ ! -d "$tmp/ss_backup" ]
[ "$(cat "$tmp/ks/webs/Module_shadowsocks.asp")" = "old-asp" ]
[ "$(cat "$tmp/ks/ss/ssconfig.sh")" = "old-ss" ]
[ "$(cat "$tmp/ks/ss/postscripts/P99user.sh")" = "user-postscript" ]
[ "$(dbus get ss_basic_enable)" = "1" ]

# Case 3: small free space + large reclaimable space passes pre-flight cleanly.
seed_pkg_dir
dd if=/dev/urandom of="$tmp/ks/bin/xray" bs=1024 count=2400 2>/dev/null
dd if=/dev/urandom of="$DIR/bin/xray" bs=1024 count=100 2>/dev/null
printf '1024\n' >"$tmp/jffs_avail"
reclaim=$(estimate_reclaimable_jffs_kb ubifs)
need=$(estimate_candidate_jffs_need_kb ubifs "$DIR" "$DIR/bin/jq" 0 "")
[ "$((1024 + reclaim))" -gt "$need" ]

# Case 4: exit_install 1 restores /tmp/ss_backup/P*.sh if failure happens post-backup.
mkdir -p "$tmp/ss_backup"
mv "$tmp/ks/ss/postscripts/P99user.sh" "$tmp/ss_backup/P99user.sh"
if (exit_install 1); then echo "expected exit_install 1 failure" >&2; exit 1; fi
[ "$(cat "$tmp/ks/ss/postscripts/P99user.sh")" = "user-postscript" ]
[ ! -d "$tmp/ss_backup" ]

# Case 5: pre-flight credits reclaimable old fancyss binaries on /data and allocates /data in Stage-2 priority order.
rm -rf "$DIR/bin" "$tmp/data"/*
mkdir -p "$DIR/bin"
seed_pkg_dir
dd if=/dev/urandom of="$tmp/data/naive" bs=1024 count=1200 2>/dev/null
dd if=/dev/urandom of="$DIR/bin/naive" bs=1024 count=1200 2>/dev/null
dd if=/dev/urandom of="$DIR/bin/xray" bs=1024 count=2200 2>/dev/null
dd if=/dev/urandom of="$DIR/bin/anytls-zig" bs=1024 count=300 2>/dev/null
data_reclaim=$(estimate_reclaimable_data_kb ubifs)
[ "$data_reclaim" -ge 1150 ]
need_without_reclaim=$(estimate_candidate_jffs_need_kb ubifs "$DIR" "$DIR/bin/jq" 0 464)
need_with_reclaim=$(estimate_candidate_jffs_need_kb ubifs "$DIR" "$DIR/bin/jq" 0 "$((464 + data_reclaim))")
[ "$((need_without_reclaim - need_with_reclaim))" -ge 1000 ]
# When /data fits xray (2200KB) alone (2600KB avail -> 2344KB budget), xray must be offloaded ahead of anytls-zig/naive.
need_xray_priority=$(estimate_candidate_jffs_need_kb ubifs "$DIR" "$DIR/bin/jq" 0 2600)
need_no_data=$(estimate_candidate_jffs_need_kb ubifs "$DIR" "$DIR/bin/jq" 0 "")
[ "$((need_no_data - need_xray_priority))" -ge 2000 ]
echo "install pre-flight space check and P*.sh rollback passed"
ASH

if command -v busybox >/dev/null; then
	busybox ash "$tmp/precheck.sh" "$repo" "$tmp" 2>"$tmp/precheck.err"
else
	sh "$tmp/precheck.sh" "$repo" "$tmp" 2>"$tmp/precheck.err"
fi
if [ -s "$tmp/precheck.err" ]; then
	cat "$tmp/precheck.err" >&2
	exit 1
fi
busybox ash -n "$repo/fancyss/install.sh"
