#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

shell_bin="sh"
if command -v busybox >/dev/null 2>&1; then
	shell_bin="busybox ash"
fi

# 1. Syntax checks on modified scripts
for f in \
	"$repo/fancyss/install.sh" \
	"$repo/fancyss/scripts/ss_shunt_backup.sh" \
	"$repo/fancyss/scripts/ss_shunt_host.sh"; do
	sh -n "$f"
	if command -v busybox >/dev/null 2>&1; then
		busybox ash -n "$f"
	fi
done

# 2. Verify shunt-live-static.py patch anchor remains intact
grep -Fq 'ip -6 rule show >/dev/null 2>&1 && policy=true' "$repo/fancyss/scripts/ss_shunt_backup.sh"

# 3. Build isolated platform_test harness from fancyss/install.sh
mkdir -p "$tmp/ks/bin" "$tmp/usr/bin" "$tmp/pkg/webs" "$tmp/dir"
printf '#!/bin/sh\nexit 0\n' >"$tmp/ks/bin/httpdb"
printf '#!/bin/sh\nexit 0\n' >"$tmp/usr/bin/skipd"
chmod +x "$tmp/ks/bin/httpdb" "$tmp/usr/bin/skipd"

{
	sed -n '/^get_pkg_field_from_file()/,/^}/p' "$repo/fancyss/install.sh"
	sed -n '/^platform_test(){/,/^}/p' "$repo/fancyss/install.sh" |
		sed \
			-e "s#\"/koolshare\"#\"$tmp/ks\"#g" \
			-e "s#\"/koolshare/bin/httpdb\"#\"$tmp/ks/bin/httpdb\"#g" \
			-e "s#\"/usr/bin/skipd\"#\"$tmp/usr/bin/skipd\"#g" \
			-e "s#/tmp/shadowsocks/webs/Module_shadowsocks.asp#$tmp/pkg/webs/Module_shadowsocks.asp#g"
} >"$tmp/platform_harness.sh"

run_platform_case() {
	local pkg_arch="$1" pkg_type="$2" model="$3" krel="$4" arch="$5" expect_rc="$6" expect_pat="${7:-}"
	printf '%s\n' "$pkg_arch" >"$tmp/dir/.valid"
	cat >"$tmp/pkg/webs/Module_shadowsocks.asp" <<EOF
var PKG_NAME="fancyss"
var PKG_ARCH="${pkg_arch}"
var PKG_TYPE="${pkg_type}"
EOF
	local out rc=0
	out=$($shell_bin -c "
		DIR='$tmp/dir'
		MODEL='$model'
		FW_TYPE_NAME='koolcenter梅林改版固件'
		echo_date() { printf '%s\n' \"\$*\"; }
		exit_install() { exit \"\${1:-0}\"; }
		uname() {
			case \"\$1\" in
				-m) printf '%s\n' '$arch' ;;
				-r) printf '%s\n' '$krel' ;;
				*) command uname \"\$@\" ;;
			esac
		}
		LINUX_VER=\$(uname -r | awk -F'.' '{print \$1\$2}')
		. '$tmp/platform_harness.sh'
		platform_test
	" 2>&1) || rc=$?
	if [ "$rc" != "$expect_rc" ]; then
		echo "FAIL platform_test($pkg_arch,$pkg_type,$model,$krel,$arch): got rc=$rc expected $expect_rc" >&2
		echo "$out" >&2
		exit 1
	fi
	if [ -n "$expect_pat" ] && ! printf '%s\n' "$out" | grep -Fq "$expect_pat"; then
		echo "FAIL platform_test($pkg_arch,$pkg_type,$model,$krel,$arch): missing pattern '$expect_pat'" >&2
		echo "$out" >&2
		exit 1
	fi
}

# RT-BE92U Linux 5.15 allow cases (hnd_v8 full & lite only)
run_platform_case hnd_v8 full RT-BE92U 5.15.167 aarch64 0 "安装fancyss_hnd_v8_full"
run_platform_case hnd_v8 lite RT-BE92U 5.15.167 aarch64 0 "安装fancyss_hnd_v8_lite"
run_platform_case hnd_v8 full RT-BE92U 5.15.167-sdk620 aarch64 0 "安装fancyss_hnd_v8_full"

# RT-BE92U Linux 5.15 reject wrong arch / wrong model / future kernel
run_platform_case hnd_v8 full RT-BE92U 5.15.167 armv7l 1 "暂不支持该机型及架构组合"
run_platform_case hnd_v8 full RT-BE88U 5.15.167 aarch64 1 "暂不支持该机型及架构组合"
run_platform_case hnd_v8 full OtherModel 5.15.167 aarch64 1 "暂不支持该机型及架构组合"
run_platform_case hnd_v8 full RT-BE92U 6.1.0 aarch64 1 "不适用于该内核版本"

# Other 6 packages reject RT-BE92U 5.15 and recommend fancyss_hnd_v8
for wrong_arch in arm hnd qca mtk ipq32 ipq64; do
	run_platform_case "$wrong_arch" full RT-BE92U 5.15.167 aarch64 1 "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite"
	run_platform_case "$wrong_arch" lite RT-BE92U 5.15.167 aarch64 1 "https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
done

# Non-RT-BE92U 5.15 on hnd still rejected cleanly
run_platform_case hnd full OtherModel 5.15.167 aarch64 1 "不适用于该内核版本"

# Legacy 4.19 & 4.1 regression checks
run_platform_case hnd_v8 full RT-BE92U 4.19.294 aarch64 0 "安装fancyss_hnd_v8_full"
run_platform_case hnd_v8 full RT-BE88U 4.19.294 aarch64 0 "安装fancyss_hnd_v8_full"
run_platform_case hnd_v8 full RT-AX88U 4.1.52 aarch64 0 "安装fancyss_hnd_v8_full"
run_platform_case hnd full RT-BE92U 4.19.294 aarch64 0 "继续安装32位的fancyss_hnd_full"

# 4. Test fss_restore_host() IPv6 REDIRECT & modular xt_TPROXY detection
run_restore_host_case() {
	local name="$1" mode="$2" expect_redir="$3" expect_tproxy="$4" expect_modprobe="$5"
	local cdir="$tmp/rh_$name"
	mkdir -p "$cdir/proc/net" "$cdir/xtables" "$cdir/modules/5.15.167/kernel/net/netfilter" "$cdir/bin"
	printf '  sl  local_address rem_address st\n' >"$cdir/proc/net/tcp"
	printf '  sl  local_address rem_address st\n' >"$cdir/proc/net/udp"
	printf 'mac\n' >"$cdir/proc/net/ip_tables_matches"
	printf 'set\n' >"$cdir/proc/net/ip6_tables_matches"
	printf '{"global":{"ss_basic_dns_plan":"1"}}\n' >"$cdir/in.json"
	: >"$cdir/modprobe.log"

	case "$mode" in
	sdk620_unloaded)
		printf 'REDIRECT\n' >"$cdir/proc/net/ip6_tables_targets"
		: >"$cdir/xtables/libxt_REDIRECT.so"
		: >"$cdir/modules/5.15.167/kernel/net/netfilter/xt_TPROXY.ko"
		;;
	legacy_loaded)
		printf 'REDIRECT\nTPROXY\n' >"$cdir/proc/net/ip6_tables_targets"
		: >"$cdir/xtables/libip6t_REDIRECT.so"
		: >"$cdir/modules/5.15.167/kernel/net/netfilter/xt_TPROXY.ko"
		;;
	missing_userspace_so)
		printf 'REDIRECT\nTPROXY\n' >"$cdir/proc/net/ip6_tables_targets"
		;;
	missing_kernel_redir)
		printf 'TPROXY\n' >"$cdir/proc/net/ip6_tables_targets"
		: >"$cdir/xtables/libxt_REDIRECT.so"
		;;
	fallback_restore_ok)
		printf 'TPROXY\n' >"$cdir/proc/net/ip6_tables_targets"
		: >"$cdir/xtables/libxt_REDIRECT.so"
		;;
	tproxy_modprobe_fail)
		printf 'REDIRECT\n' >"$cdir/proc/net/ip6_tables_targets"
		: >"$cdir/xtables/libxt_REDIRECT.so"
		: >"$cdir/modules/5.15.167/kernel/net/netfilter/xt_TPROXY.ko"
		;;
	esac

	sed -n '/^fss_restore_host() (/,/^)/p' "$repo/fancyss/scripts/ss_shunt_backup.sh" |
		sed \
			-e "s#/proc/net/#$cdir/proc/net/#g" \
			-e "s#/usr/lib/xtables/#$cdir/xtables/#g" \
			-e "s#/lib/modules/#$cdir/modules/#g" >"$cdir/fn.sh"

	cat >"$cdir/bin/ip6tables-restore" <<EOF
#!/bin/sh
[ '$mode' = fallback_restore_ok ] && exit 0 || exit 1
EOF
	chmod +x "$cdir/bin/ip6tables-restore"

	local res
	res=$(PATH="$cdir/bin:$PATH" $shell_bin -c "
		get_pkg_arch() { echo hnd_v8; }
		get_pkg_type() { echo full; }
		uname() { [ \"\$1\" = -r ] && echo 5.15.167 || command uname \"\$@\"; }
		ip() {
			case \"\$*\" in
				'-6 route show default') echo 'default via fe80::1 dev eth0' ;;
				'-6 rule show') echo '0: from all lookup local' ;;
			esac
		}
		modprobe() {
			echo \"\$*\" >>'$cdir/modprobe.log'
			if [ '$mode' = tproxy_modprobe_fail ]; then
				return 1
			fi
			echo 'TPROXY' >>'$cdir/proc/net/ip6_tables_targets'
			return 0
		}
		ip6tables() {
			case \"\$*\" in
				'-t nat -nL PREROUTING') return 0 ;;
				'-t nat -j REDIRECT -h')
					if [ '$mode' = missing_userspace_so ]; then
						return 2
					fi
					printf 'REDIRECT target options:\n --to-ports <port>[-<port>]\n'
					return 0
					;;
			esac
			return 1
		}
		. '$cdir/fn.sh'
		fss_restore_host '$cdir/in.json'
	")

	local got_redir got_tproxy mod_called
	got_redir=$(printf '%s' "$res" | jq -r '.capabilities.redirectV6')
	got_tproxy=$(printf '%s' "$res" | jq -r '.capabilities.tproxyV6')
	mod_called=$(wc -l <"$cdir/modprobe.log" | tr -d ' ')
	if [ "$got_redir" != "$expect_redir" ] || [ "$got_tproxy" != "$expect_tproxy" ]; then
		echo "FAIL fss_restore_host($name): got redir=$got_redir tproxy=$got_tproxy expected redir=$expect_redir tproxy=$expect_tproxy" >&2
		echo "$res" >&2
		exit 1
	fi
	if [ "$expect_modprobe" = "yes" ] && [ "$mod_called" -eq 0 ]; then
		echo "FAIL fss_restore_host($name): expected modprobe call, got 0" >&2
		exit 1
	fi
	if [ "$expect_modprobe" = "no" ] && [ "$mod_called" -ne 0 ]; then
		echo "FAIL fss_restore_host($name): expected 0 modprobe calls, got $mod_called" >&2
		exit 1
	fi
}

run_restore_host_case sdk620_unloaded sdk620_unloaded true true yes
run_restore_host_case legacy_loaded legacy_loaded true true no
run_restore_host_case missing_userspace_so missing_userspace_so false true no
run_restore_host_case missing_kernel_redir missing_kernel_redir false true no
run_restore_host_case fallback_restore_ok fallback_restore_ok true true no
run_restore_host_case tproxy_modprobe_fail tproxy_modprobe_fail true false yes

# 5. Test host_load_modules() on Linux 5.15 modular xt_TPROXY/xt_socket/xt_comment
lm_dir="$tmp/lm"
mkdir -p "$lm_dir/proc" "$lm_dir/modules/5.15.167/kernel/net/netfilter"
: >"$lm_dir/modules/5.15.167/kernel/net/netfilter/xt_TPROXY.ko"
: >"$lm_dir/modules/5.15.167/kernel/net/netfilter/xt_socket.ko"
: >"$lm_dir/modules/5.15.167/kernel/net/netfilter/xt_comment.ko"
printf 'xt_set 16384 0 - Live 0x0\n' >"$lm_dir/proc/modules"
: >"$lm_dir/modprobe.log"

sed -n '/^host_load_modules() {/,/^}/p' "$repo/fancyss/scripts/ss_shunt_host.sh" |
	sed \
		-e "s#/proc/modules#$lm_dir/proc/modules#g" \
		-e "s#/lib/modules/#$lm_dir/modules/#g" >"$lm_dir/fn.sh"

$shell_bin -c "
	nvram() { return 0; }
	lsmod() { return 0; }
	uname() { echo 5.15.167; }
	modprobe() { echo \"\$*\" >>'$lm_dir/modprobe.log'; return 0; }
	. '$lm_dir/fn.sh'
	host_load_modules
"
expected_mods=$'xt_TPROXY\nxt_socket\nxt_comment'
actual_mods=$(cat "$lm_dir/modprobe.log")
if [ "$actual_mods" != "$expected_mods" ]; then
	echo "FAIL host_load_modules: expected [$expected_mods], got [$actual_mods]" >&2
	exit 1
fi

# Verify idempotent skip when already loaded
printf 'xt_set 1 0\nxt_TPROXY 1 0\nxt_socket 1 0\nxt_comment 1 0\n' >"$lm_dir/proc/modules"
: >"$lm_dir/modprobe.log"
$shell_bin -c "
	nvram() { return 0; }
	lsmod() { return 0; }
	uname() { echo 5.15.167; }
	modprobe() { echo \"\$*\" >>'$lm_dir/modprobe.log'; return 0; }
	. '$lm_dir/fn.sh'
	host_load_modules
"
if [ -s "$lm_dir/modprobe.log" ]; then
	echo "FAIL host_load_modules idempotent skip: modprobe was called unexpectedly" >&2
	exit 1
fi

# 6. Verify ss_shunt_engine.sh upstreams() never falls back to 127.0.0.1#53 (dnsmasq loop on clean install)
up_dir="$tmp/up"
mkdir -p "$up_dir"
sed -n '/^upstreams() {/,/^}/p' "$repo/fancyss/ss/ss_shunt_engine.sh" >"$up_dir/fn.sh"
up_wan=$($shell_bin -c "
	dbus() { return 0; }
	fss_wan_refresh() { return 0; }
	fss_wan_dns_upstream() { echo 192.168.3.1; }
	. '$up_dir/fn.sh'
	upstreams china
")
[ "$up_wan" = "udp://192.168.3.1,udp://223.5.5.5" ] || { echo "FAIL upstreams wan: $up_wan" >&2; exit 1; }
up_loop=$($shell_bin -c "
	dbus() { return 0; }
	fss_wan_refresh() { return 0; }
	fss_wan_dns_upstream() { echo 127.0.0.1; }
	. '$up_dir/fn.sh'
	upstreams china
")
[ "$up_loop" = "udp://223.5.5.5" ] || { echo "FAIL upstreams loopback guard: $up_loop" >&2; exit 1; }

# 7. Verify install.sh async background helpers close FD 5 (fss-lifecycle.lock)
for fn in restart_websocketd_async schedule_websocketd_after_self_update restart_status_runtime_async; do
	sed -n "/^${fn}() {/,/^}/p" "$repo/fancyss/install.sh" | grep -Fq '5>&-' || {
		echo "FAIL install.sh ${fn} missing 5>&- close" >&2
		exit 1
	}
done

echo "rt-be92u-sdk620.sh passed all 35 platform_test, fss_restore_host, host_load_modules, upstreams, and FD5 checks."
