#!/bin/sh
# Regression test for B3: incremental atomic_install_file and verify_manifest_candidates
# must never lose old files on tight-space copy/rename failure or accept missing/corrupt sources.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
INSTALL_SH="$REPO_ROOT/fancyss/install.sh"

sh -n "$INSTALL_SH"
if command -v busybox >/dev/null 2>&1; then
	busybox sh -n "$INSTALL_SH"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

awk '
	/^md5_file\(\)/ { on = 1 }
	/^prepare_websocketd_package\(\)/ { on = 0 }
	/^verify_manifest_candidates\(\)/ { on = 1 }
	/^measure_paths_kb\(\)/ { on = 0 }
	on { print }
' "$INSTALL_SH" > "$TMP/b3_funcs.sh"

# Case 1 (exact B3 repro): tight flash (2048 KiB <= 6144+1024), cp of new src fails -> rc=1 AND old file restored!
(
	cdir="$TMP/c1"
	mkdir -p "$cdir/dst" "$cdir/ram"
	printf 'OLD_XRAY_CONTENT\n' > "$cdir/dst/xray"
	printf 'NEW_XRAY_CONTENT\n' > "$cdir/src_xray"
	mount_available_kb() {
		case "$1" in
		/jffs) echo 2048 ;;
		*) echo 65536 ;;
		esac
	}
	cp() {
		# Fail ONLY when copying the new src_xray into .fssnew
		case "$*" in
		*"$cdir/src_xray"*) return 1 ;;
		esac
		command cp "$@"
	}
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	rc=0
	atomic_install_file "$cdir/src_xray" "$cdir/dst/xray" 755 6144 /jffs "$cdir/ram" || rc=$?
	[ "$rc" = "1" ] || fail "C1 expected rc=1, got $rc"
	[ "$(cat "$cdir/dst/xray" 2>/dev/null || true)" = "OLD_XRAY_CONTENT" ] || fail "C1 lost old file on tight-space copy failure"
)

# Case 2: tight flash AND insufficient RAM backup space -> refuses delete, rc=1, old file untouched
(
	cdir="$TMP/c2"
	mkdir -p "$cdir/dst" "$cdir/ram"
	printf 'OLD_KEEP\n' > "$cdir/dst/xray"
	printf 'NEW_DATA\n' > "$cdir/src_xray"
	mount_available_kb() {
		case "$1" in
		/jffs) echo 2048 ;;
		*) echo 100 ;;
		esac
	}
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	rc=0
	atomic_install_file "$cdir/src_xray" "$cdir/dst/xray" 755 6144 /jffs "$cdir/ram" || rc=$?
	[ "$rc" = "1" ] || fail "C2 expected rc=1, got $rc"
	[ "$(cat "$cdir/dst/xray")" = "OLD_KEEP" ] || fail "C2 damaged old file when RAM backup impossible"
)

# Case 3: tight flash, cp succeeds, mv fails -> rc=1 AND old file restored!
(
	cdir="$TMP/c3"
	mkdir -p "$cdir/dst" "$cdir/ram"
	printf 'OLD_BEFORE_MV\n' > "$cdir/dst/xray"
	printf 'NEW_MV_DATA\n' > "$cdir/src_xray"
	mount_available_kb() {
		case "$1" in
		/jffs) echo 2048 ;;
		*) echo 65536 ;;
		esac
	}
	mv() { return 1; }
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	rc=0
	atomic_install_file "$cdir/src_xray" "$cdir/dst/xray" 755 6144 /jffs "$cdir/ram" || rc=$?
	[ "$rc" = "1" ] || fail "C3 expected rc=1, got $rc"
	[ "$(cat "$cdir/dst/xray" 2>/dev/null || true)" = "OLD_BEFORE_MV" ] || fail "C3 lost old file on mv failure"
)

# Case 4: symlink dst pointing to /data, copy fails -> symlink MUST stay intact!
(
	cdir="$TMP/c4"
	mkdir -p "$cdir/dst" "$cdir/data" "$cdir/ram"
	printf 'DATA_XRAY\n' > "$cdir/data/xray"
	ln -s "$cdir/data/xray" "$cdir/dst/xray"
	printf 'NEW_DATA\n' > "$cdir/src_xray"
	mount_available_kb() { echo 99999; }
	cp() { return 1; }
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	rc=0
	atomic_install_file "$cdir/src_xray" "$cdir/dst/xray" 755 6144 /jffs "$cdir/ram" || rc=$?
	[ "$rc" = "1" ] || fail "C4 expected rc=1, got $rc"
	[ -L "$cdir/dst/xray" ] || fail "C4 deleted symlink on copy failure"
	[ "$(readlink "$cdir/dst/xray")" = "$cdir/data/xray" ] || fail "C4 corrupted symlink target"
)

# Case 5: symlink dst, copy+mv succeed -> replaced atomically with regular file
(
	cdir="$TMP/c5"
	mkdir -p "$cdir/dst" "$cdir/data" "$cdir/ram"
	printf 'DATA_XRAY\n' > "$cdir/data/xray"
	ln -s "$cdir/data/xray" "$cdir/dst/xray"
	printf 'NEW_REGULAR\n' > "$cdir/src_xray"
	mount_available_kb() { echo 99999; }
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	atomic_install_file "$cdir/src_xray" "$cdir/dst/xray" 755 10 /jffs "$cdir/ram"
	[ ! -L "$cdir/dst/xray" ] && [ -f "$cdir/dst/xray" ] || fail "C5 did not replace symlink with regular file"
	[ "$(cat "$cdir/dst/xray")" = "NEW_REGULAR" ] || fail "C5 wrong content"
	[ "$(cat "$cdir/data/xray")" = "DATA_XRAY" ] || fail "C5 unexpectedly modified /data target"
)

# Case 6: missing source file -> MUST return 1 (NOT 0!) and keep destination intact
(
	cdir="$TMP/c6"
	mkdir -p "$cdir/dst" "$cdir/ram"
	printf 'EXISTING\n' > "$cdir/dst/tool"
	mount_available_kb() { echo 99999; }
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	rc=0
	atomic_install_file "$cdir/nonexistent" "$cdir/dst/tool" 755 10 /jffs "$cdir/ram" || rc=$?
	[ "$rc" = "1" ] || fail "C6 missing src returned $rc instead of 1"
	[ "$(cat "$cdir/dst/tool")" = "EXISTING" ] || fail "C6 damaged existing file"
)

# Case 7: verify_manifest_candidates rejects missing file, wrong size, wrong md5; accepts valid
(
	cdir="$TMP/c7"
	mkdir -p "$cdir/pkg/bin"
	printf 'hello12345' > "$cdir/pkg/bin/app"
	MD5="$(md5sum "$cdir/pkg/bin/app" | awk '{print $1}')"
	echo_date() { :; }
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"

	# Valid
	printf 'jffs\tWRITE\tbin/app\tbin/app\t/koolshare/bin/app\t10\t%s\t4096\n' "$MD5" > "$cdir/act.tsv"
	verify_manifest_candidates "$cdir/pkg" "$cdir/act.tsv" || fail "C7 valid candidate rejected"

	# Missing file
	printf 'jffs\tWRITE\tbin/missing\tbin/missing\t/koolshare/bin/missing\t10\t%s\t4096\n' "$MD5" > "$cdir/act_miss.tsv"
	! verify_manifest_candidates "$cdir/pkg" "$cdir/act_miss.tsv" || fail "C7 missing candidate accepted"

	# Wrong size
	printf 'jffs\tWRITE\tbin/app\tbin/app\t/koolshare/bin/app\t99\t%s\t4096\n' "$MD5" > "$cdir/act_sz.tsv"
	! verify_manifest_candidates "$cdir/pkg" "$cdir/act_sz.tsv" || fail "C7 wrong size accepted"

	# Wrong md5
	printf 'jffs\tWRITE\tbin/app\tbin/app\t/koolshare/bin/app\t10\t00000000000000000000000000000000\t4096\n' > "$cdir/act_md5.tsv"
	! verify_manifest_candidates "$cdir/pkg" "$cdir/act_md5.tsv" || fail "C7 wrong md5 accepted"
)

# Case 8: atomic_install_file replaces an actively executing binary without ETXTBSY
(
	cdir="$TMP/c8"
	mkdir -p "$cdir/dst" "$cdir/ram"
	sleep_bin="$(command -v sleep)"
	cp -f "$sleep_bin" "$cdir/dst/websocketd"
	chmod 755 "$cdir/dst/websocketd"
	cat > "$cdir/src_ws" <<-'EOF'
		#!/bin/sh
		echo "NEW_WS_V2"
	EOF
	chmod 755 "$cdir/src_ws"
	mount_available_kb() { echo 99999; }
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	"$cdir/dst/websocketd" 30 &
	old_pid=$!
	trap 'kill "$old_pid" 2>/dev/null || true' EXIT
	sleep 1
	kill -0 "$old_pid" 2>/dev/null || fail "C8 running binary exited prematurely"
	atomic_install_file "$cdir/src_ws" "$cdir/dst/websocketd" 755 64 /jffs "$cdir/ram" || fail "C8 atomic replace failed on running binary"
	kill -0 "$old_pid" 2>/dev/null || fail "C8 atomic replace interrupted running process"
	[ "$("$cdir/dst/websocketd")" = "NEW_WS_V2" ] || fail "C8 replaced binary did not run new version"
	kill "$old_pid" 2>/dev/null || true
	wait "$old_pid" 2>/dev/null || true
	trap - EXIT
)

# Case 9: self-update websocketd no longer removes DIR/bin/websocketd or stages into /tmp/fancyss_deferred_websocketd
(
	cdir="$TMP/c9"
	mkdir -p "$cdir/pkg/bin" "$cdir/ks/bin"
	printf 'OLD_WS_BIN' > "$cdir/ks/bin/websocketd"
	printf 'NEW_WS_BIN' > "$cdir/pkg/bin/websocketd"
	awk '
		/^md5_file\(\)/ { on = 1 }
		/^restart_websocketd_async\(\)/ { on = 0 }
		on { print }
	' "$INSTALL_SH" | sed \
		-e "s|/koolshare/bin/websocketd|$cdir/ks/bin/websocketd|g" \
		-e "s|/tmp/fancyss_websocketd_changed|$cdir/changed|g" \
		-e "s|/tmp/fancyss_pending_websocketd_restart|$cdir/pending|g" \
		-e "s|/tmp/fancyss_deferred_websocketd|$cdir/deferred|g" > "$cdir/ws_funcs.sh"
	DIR="$cdir/pkg"
	echo_date() { printf '%s\n' "$*" >> "$cdir/log"; }
	is_fancyss_self_update_install() { return 0; }
	mount_available_kb() { echo 99999; }
	# shellcheck source=/dev/null
	. "$TMP/b3_funcs.sh"
	# shellcheck source=/dev/null
	. "$cdir/ws_funcs.sh"

	prepare_websocketd_package
	[ -f "$cdir/changed" ] || fail "C9 did not mark changed when md5 differs"
	[ -f "$cdir/pkg/bin/websocketd" ] || fail "C9 removed DIR/bin/websocketd during self-update"
	[ ! -e "$cdir/deferred" ] || fail "C9 unexpectedly created deferred staging dir"

	# Legacy copy helper atomically replaces target and removes staging source before cp -rf
	install_websocketd_for_legacy_copy || fail "C9 legacy atomic copy failed"
	[ "$(cat "$cdir/ks/bin/websocketd")" = "NEW_WS_BIN" ] || fail "C9 legacy copy did not update target"
	[ ! -e "$cdir/pkg/bin/websocketd" ] || fail "C9 legacy copy left staging binary behind for cp -rf"

	# Unchanged md5: keeps staging binary intact for manifest verification and does not mark changed
	printf 'NEW_WS_BIN' > "$cdir/pkg/bin/websocketd"
	prepare_websocketd_package
	[ ! -f "$cdir/changed" ] || fail "C9 falsely marked changed on identical md5"
	[ -f "$cdir/pkg/bin/websocketd" ] || fail "C9 deleted staging binary on identical md5"
)

# Case 10: verify_manifest_candidates has no deferred websocketd exemption
(
	! grep -q "fancyss_deferred_websocketd" "$INSTALL_SH" || {
		# Only allowed as stale-leftover cleanup in prepare_websocketd_package
		bad="$(grep -n "fancyss_deferred_websocketd" "$INSTALL_SH" | grep -v "rm -rf /tmp/fancyss_deferred_websocketd" || true)"
		[ -z "$bad" ] || fail "C10 unexpected deferred websocketd reference left in install.sh: $bad"
	}
)

echo "incremental-install-safety.sh passed all 10 B3 tight-space/symlink/manifest/websocketd checks."
