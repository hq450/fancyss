#!/bin/sh
# Regression test for B2: online update post-install must separately verify
# file install, DBus + software-center version registration, and service restart recovery.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
INSTALL_SH="$REPO_ROOT/fancyss/install.sh"
UPDATE_SH="$REPO_ROOT/fancyss/scripts/ss_update.sh"

for f in "$INSTALL_SH" "$UPDATE_SH"; do
	sh -n "$f"
	if command -v busybox >/dev/null 2>&1; then
		busybox sh -n "$f"
	fi
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# The firmware also checks comments in the top-level installer.
if grep -Eq 'detect_package|ks_tar_install' "$INSTALL_SH"; then
    fail "the software center would reject this installer before execution"
fi

# Extract tail of install_now() starting at "# dbus value" through end of install_now()
awk '
	/# dbus value/ { on = 1 }
	on && /^}$/ { on = 0; next }
	on { print }
' "$INSTALL_SH" > "$TMP/install_tail.sh"

# Extract install_verified_package() from ss_update.sh
sed -n '/^install_verified_package() {/,/^}/p' "$UPDATE_SH" > "$TMP/update_fn.sh"

run_tail_case() {
	local name="$1" enable="$2" sc_fail="$3" restart_rc="$4"
	local cdir="$TMP/tail_$name"
	mkdir -p "$cdir/ks/ss" "$cdir/db"
	printf 'exit %s\n' "$restart_rc" > "$cdir/ks/ss/ssconfig.sh"
	sed -e "s|/koolshare/ss|$cdir/ks/ss|g" "$TMP/install_tail.sh" > "$cdir/tail.sh"
	: > "$cdir/log"
	: > "$cdir/events"
	local _rc=0
	(
		PLVER="3.6.10"
		TITLE_NEW="科学上网"
		DESCR="test"
		module="shadowsocks"
		ENABLE="$enable"
		FSS_NODE_TOOL_CLEAN_ENV=0
		echo_date() { printf '%s\n' "$*" >> "$cdir/log"; }
		fss_retire_old_routing() { echo RETIRE >> "$cdir/events"; [ "$name" != retire_fail ]; }
		restart_status_runtime_async() { echo "STATUS_ASYNC" >> "$cdir/events"; }
		handle_websocketd_after_install() { echo "WS_HANDLED" >> "$cdir/events"; }
		exit_install() { exit "${1:-0}"; }
		dbus() {
			local cmd="$1"; shift
			case "$cmd" in
			set)
				local kv="$1" k="${1%%=*}" v="${1#*=}"
				if [ "$sc_fail" = "1" ] && [ "$k" = "softcenter_module_shadowsocks_version" ]; then
					return 1
				fi
				printf '%s' "$v" > "$cdir/db/$k"
				return 0 ;;
			get)
				cat "$cdir/db/$1" 2>/dev/null || true ;;
			esac
		}
		# shellcheck source=/dev/null
		. "$cdir/tail.sh"
	) || _rc=$?
	echo "$_rc" > "$cdir/rc"
}

# T1: Enabled device, software-center version write fails -> MUST fail (rc=1) and NOT run restart
run_tail_case sc_fail 1 1 0
[ "$(cat "$TMP/tail_sc_fail/rc")" = "1" ] || fail "T1 expected rc=1"
grep -q "版本登记校验失败" "$TMP/tail_sc_fail/log" || fail "T1 missing diagnostic"
grep -q "STATUS_ASYNC" "$TMP/tail_sc_fail/events" && fail "T1 should not restart status on DBus fail"

# T2: Enabled device, ssconfig.sh restart returns 1 -> MUST fail (rc=1), give log hint, NOT claim 更新完毕
run_tail_case restart_fail 1 0 1
[ "$(cat "$TMP/tail_restart_fail/rc")" = "1" ] || fail "T2 expected rc=1"
grep -q "服务恢复启动失败" "$TMP/tail_restart_fail/log" || fail "T2 missing restart-fail message"
grep -q "更新完毕" "$TMP/tail_restart_fail/log" && fail "T2 falsely claimed 更新完毕"
grep -q "WS_HANDLED" "$TMP/tail_restart_fail/events" || fail "T2 skipped websocketd cleanup"

# T3: Disabled device (ENABLE=0) -> stays disabled, rc=0
run_tail_case disabled_ok 0 0 1
[ "$(cat "$TMP/tail_disabled_ok/rc")" = "0" ] || fail "T3 expected rc=0"
grep -q "保持停用" "$TMP/tail_disabled_ok/log" || fail "T3 missing disabled note"
grep -qx RETIRE "$TMP/tail_disabled_ok/events" || fail "T3 missed migration check"

# T4: Enabled device, restart succeeds -> rc=0, runs status async, reports 更新完毕
run_tail_case enabled_ok 1 0 0
[ "$(cat "$TMP/tail_enabled_ok/rc")" = "0" ] || fail "T4 expected rc=0"
grep -q "STATUS_ASYNC" "$TMP/tail_enabled_ok/events" || fail "T4 missed status async"
grep -q "更新完毕" "$TMP/tail_enabled_ok/log" || fail "T4 missing completion log"
grep -qx RETIRE "$TMP/tail_enabled_ok/events" || fail "T4 missed migration check"

for enabled in 0 1; do
	run_tail_case retire_fail "$enabled" 0 0
	[ "$(cat "$TMP/tail_retire_fail/rc")" = 1 ] || fail "migration failure reported as success"
	! grep -q "更新完毕" "$TMP/tail_retire_fail/log" || fail "migration failure completion log"
	! grep -q "WS_HANDLED" "$TMP/tail_retire_fail/events" || fail "migration failure should not schedule websocketd restart (enabled=$enabled)"
done

# T5: Outer install_verified_package checks softcenter version & post-install ss_basic_status!
run_outer_case() {
	local name="$1" was_en="$2" inst_rc="$3" post_sc="$4" post_status="$5"
	local cdir="$TMP/outer_$name"
	mkdir -p "$cdir/tmp" "$cdir/ks/ss" "$cdir/db" "$cdir/pkg/shadowsocks/ss" "$cdir/pkg/shadowsocks/webs"
	printf '3.6.10\n' > "$cdir/pkg/shadowsocks/ss/version"
	printf 'mtk\n' > "$cdir/pkg/shadowsocks/.valid"
	printf 'full\n' > "$cdir/pkg/shadowsocks/webs/Module_shadowsocks.asp"
	printf '%s' "$was_en" > "$cdir/db/ss_basic_enable"
	printf '0' > "$cdir/db/ss_basic_status"
	cat > "$cdir/pkg/shadowsocks/install.sh" <<-EOF
		#!/bin/sh
		printf '3.6.10\n' > "$cdir/ks/ss/version"
		printf '3.6.10' > "$cdir/db/ss_basic_version_local"
		printf '%s' "$post_sc" > "$cdir/db/softcenter_module_shadowsocks_version"
		printf '%s' "$post_status" > "$cdir/db/ss_basic_status"
		exit $inst_rc
	EOF
	tar -czf "$cdir/pkg.tar.gz" -C "$cdir/pkg" shadowsocks
	sed -e "s|/tmp|$cdir/tmp|g" -e "s|/koolshare/ss|$cdir/ks/ss|g" "$TMP/update_fn.sh" > "$cdir/fn.sh"
	: > "$cdir/log"
	local _rc=0
	(
		update_log() { printf '%s\n' "$*" >> "$cdir/log"; }
		get_pkg_meta_from_file() { cat "$1"; }
		dbus() {
			local cmd="$1"; shift
			case "$cmd" in
			get) cat "$cdir/db/$1" 2>/dev/null || true ;;
			set)
				local k="${1%%=*}" v="${1#*=}"
				[ "$post_sc" = "FAIL_SC" ] && [ "$k" = "softcenter_module_shadowsocks_version" ] && return 1
				printf '%s' "$v" > "$cdir/db/$k"
				return 0 ;;
			esac
		}
		# shellcheck source=/dev/null
		. "$cdir/fn.sh"
		install_verified_package "$cdir/pkg.tar.gz" "3.6.10" "mtk" "full"
	) || _rc=$?
	echo "$_rc" > "$cdir/rc"
}

# O1: install.sh exited 1 after updating files -> outer reports files updated + restart/tail failed, rc=1
run_outer_case inst_fail_after_files 1 1 "3.6.10" "0"
[ "$(cat "$TMP/outer_inst_fail_after_files/rc")" = "1" ] || fail "O1 expected rc=1"
grep -q "插件文件已更新至 3.6.10" "$TMP/outer_inst_fail_after_files/log" || fail "O1 missing split status"

# O2: install.sh exited 0, enabled device, but ss_basic_status=0 -> outer catches service not running!
run_outer_case status_down 1 0 "3.6.10" "0"
[ "$(cat "$TMP/outer_status_down/rc")" = "1" ] || fail "O2 expected rc=1"
grep -q "服务未恢复运行" "$TMP/outer_status_down/log" || fail "O2 missing status-down diagnostic"

# O3: software-center version cannot be written -> outer catches it!
run_outer_case sc_unwritable 0 0 "FAIL_SC" "0"
[ "$(cat "$TMP/outer_sc_unwritable/rc")" = "1" ] || fail "O3 expected rc=1"
grep -q "软件中心版本号登记失败" "$TMP/outer_sc_unwritable/log" || fail "O3 missing softcenter diagnostic"

# O4: Enabled device, everything succeeds -> rc=0
run_outer_case all_ok 1 0 "3.6.10" "1"
[ "$(cat "$TMP/outer_all_ok/rc")" = "0" ] || fail "O4 expected rc=0"

echo "online-update-postinstall.sh passed all 10 B2 install-tail & outer verification cases."
