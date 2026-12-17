#!/bin/sh
# Regression test for A7: hot-switching between chained nodes reusing a dynamic TUIC/SSR
# relay must preserve the still-wanted relay PID while stopping only unreferenced helpers.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
HOT_SH="$REPO_ROOT/fancyss/scripts/ss_shunt_hot_reload.sh"

sh -n "$HOT_SH"
if command -v busybox >/dev/null 2>&1; then
	busybox sh -n "$HOT_SH"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Extract real helper + prune functions from ss_shunt_hot_reload.sh
awk '
	/^hot_proc_start_time\(\)/ { on = 1 }
	/^hot_save_fields\(\)/ { on = 0 }
	/^hot_prune_single_mode_old_outbounds\(\)/ { on = 1 }
	/^# Only generated rule files/ { on = 0 }
	on { print }
' "$HOT_SH" > "$TMP/hot_funcs.sh"

# Start 3 real sleeper stand-ins so /proc/<pid>/stat has real starttimes!
sleep 30 & PID_TUIC7=$!
sleep 30 & PID_SSR8=$!
sleep 30 & PID_OBFS9=$!
cleanup() {
	kill "$PID_TUIC7" "$PID_SSR8" "$PID_OBFS9" 2>/dev/null || true
	rm -rf "$TMP"
}
trap cleanup EXIT

(
	HOT_STATE_DIR="$TMP/state"
	HOT_WORK="$TMP/work"
	FSS_SHUNT_SIDECAR_DIR="$TMP/sidecars"
	XRAY_CONFIG="$TMP/xray.json"
	XAPI_TOOL_BIN=""
	mkdir -p "$HOT_STATE_DIR" "$HOT_WORK" "$FSS_SHUNT_SIDECAR_DIR"
	printf '{"outbounds":[{"tag":"proxy7"},{"tag":"proxy8"},{"tag":"proxy9"},{"tag":"proxy10"},{"tag":"proxy11"}]}\n' > "$XRAY_CONFIG"
	: > "$TMP/killed.log"

	# Intercept kill so we record exact PIDs requested to stop without disturbing sleepers until final check
	kill() {
		printf '%s\n' "$*" >> "$TMP/killed.log"
		return 0
	}
	dbus() { return 0; }
	fss_detect_storage_schema() { echo 1; }
	fss_get_node_field_plain() {
		case "$1:$2" in
		7:type) echo 7 ;;
		8:type) echo 1 ;;
		9:type) echo 0 ;;
		9:ss_obfs) echo tls ;;
		10:type|11:type) echo 10 ;;
		12:type) echo 4 ;;
		*) echo "" ;;
		esac
	}
	hot_copy() { cp -f "$1" "$2"; }
	hot_log() { :; }
	hot_remove_outbound_confirmed() { return 0; }

	# shellcheck source=/dev/null
	. "$TMP/hot_funcs.sh"

	ST_TUIC7="$(hot_proc_start_time "$PID_TUIC7")"
	ST_SSR8="$(hot_proc_start_time "$PID_SSR8")"
	ST_OBFS9="$(hot_proc_start_time "$PID_OBFS9")"

	# Seed helpers with TUIC 7, SSR 8, OBFS 9
	cat > "$HOT_STATE_DIR/helpers" <<-EOF
		$PID_TUIC7 $ST_TUIC7 tuic 7
		$PID_SSR8 $ST_SSR8 ssr 8
		$PID_OBFS9 $ST_OBFS9 obfs 9
	EOF
	printf 'proxy7\nproxy8\nproxy9\nproxy10\n' > "$HOT_WORK/before.tags"
	: > "$HOT_WORK/new.stamps"
	echo "$PID_TUIC7" > "$FSS_SHUNT_SIDECAR_DIR/tuic_7.pid"
	echo "$PID_SSR8" > "$FSS_SHUNT_SIDECAR_DIR/ssr_8.pid"

	# Step 1 (exact A7 repro): switch to Chain B (id=11) reusing TUIC 7 (no OBFS!) -> MUST keep PID_TUIC7, stop SSR 8 & OBFS 9!
	printf '7\n11\n' > "$HOT_WORK/wanted.ids"
	hot_prune_single_mode_old_outbounds

	grep -Fxq "$PID_TUIC7" "$TMP/killed.log" && fail "Step1 MUST NOT kill reused TUIC 7 ($PID_TUIC7)"
	grep -Fxq "$PID_SSR8" "$TMP/killed.log" || fail "Step1 should stop unreferenced SSR 8 ($PID_SSR8)"
	grep -Fxq "$PID_OBFS9" "$TMP/killed.log" || fail "Step1 should stop unreferenced OBFS 9 ($PID_OBFS9)"
	[ -f "$FSS_SHUNT_SIDECAR_DIR/tuic_7.pid" ] || fail "Step1 deleted tuic_7.pid"
	[ ! -f "$FSS_SHUNT_SIDECAR_DIR/ssr_8.pid" ] || fail "Step1 left stale ssr_8.pid"
	grep -q "tuic 7" "$HOT_STATE_DIR/helpers" || fail "Step1 dropped TUIC 7 from helpers"
	! grep -q "ssr 8" "$HOT_STATE_DIR/helpers" || fail "Step1 kept SSR 8 in helpers"

	# Step 2: switch to Chain C reusing SSR 8 only (test SSR reuse specifically)
	: > "$TMP/killed.log"
	cat > "$HOT_STATE_DIR/helpers" <<-EOF
		$PID_TUIC7 $ST_TUIC7 tuic 7
		$PID_SSR8 $ST_SSR8 ssr 8
	EOF
	echo "$PID_SSR8" > "$FSS_SHUNT_SIDECAR_DIR/ssr_8.pid"
	printf '8\n11\n' > "$HOT_WORK/wanted.ids"
	hot_prune_single_mode_old_outbounds

	grep -Fxq "$PID_SSR8" "$TMP/killed.log" && fail "Step2 MUST NOT kill reused SSR 8 ($PID_SSR8)"
	grep -Fxq "$PID_TUIC7" "$TMP/killed.log" || fail "Step2 should stop old TUIC 7 ($PID_TUIC7)"
	[ -f "$FSS_SHUNT_SIDECAR_DIR/ssr_8.pid" ] || fail "Step2 deleted ssr_8.pid"
	grep -q "ssr 8" "$HOT_STATE_DIR/helpers" || fail "Step2 dropped SSR 8 from helpers"

	# Step 3: final exit to normal VLESS node (id=12, no relays) -> MUST stop remaining SSR 8 and remove helpers file
	: > "$TMP/killed.log"
	printf '12\n' > "$HOT_WORK/wanted.ids"
	hot_prune_single_mode_old_outbounds

	grep -Fxq "$PID_SSR8" "$TMP/killed.log" || fail "Step3 should stop final SSR 8 ($PID_SSR8)"
	[ ! -f "$HOT_STATE_DIR/helpers" ] || fail "Step3 left non-empty helpers file"
	[ ! -f "$FSS_SHUNT_SIDECAR_DIR/ssr_8.pid" ] || fail "Step3 left stale ssr_8.pid"
)

echo "hot-reload-chain-helpers.sh passed all A7 TUIC/SSR reuse & final cleanup scenarios."
