#!/bin/sh
# Regression test for B5: failed handler-remove-outbound must NOT delete disk JSON,
# stamps, or helper processes unless live outbound list confirms the tag is gone.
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

awk '
	/^hot_proc_start_time\(\)/ { on = 1 }
	/^hot_save_fields\(\)/ { on = 0 }
	/^hot_remove_outbound_confirmed\(\)/ { on = 1 }
	/^# Only generated rule files/ { on = 0 }
	on { print }
' "$HOT_SH" > "$TMP/b5_funcs.sh"

sleep 30 & PID_H10=$!
cleanup() {
	kill "$PID_H10" 2>/dev/null || true
	rm -rf "$TMP"
}
trap cleanup EXIT

run_b5_case() {
	local name="$1"
	local rm_rc="$2"       # return code of handler-remove-outbound
	local live_after="$3"  # newline tags or "FAIL"
	local cdir="$TMP/case_$name"
	mkdir -p "$cdir/state" "$cdir/work" "$cdir/sidecars"
	: > "$cdir/killed.log"

	(
		HOT_STATE_DIR="$cdir/state"
		HOT_WORK="$cdir/work"
		FSS_SHUNT_SIDECAR_DIR="$cdir/sidecars"
		XRAY_CONFIG="$cdir/xray.json"
		XAPI_TOOL_BIN="fake-xapi"
		XRAY_API_SERVER="127.0.0.1:10085"

		cat > "$XRAY_CONFIG" <<'JSON'
{"outbounds":[{"tag":"proxy10","protocol":"socks"},{"tag":"proxy20","protocol":"vless"}]}
JSON
		printf 'proxy10\nproxy20\n' > "$HOT_WORK/before.tags"
		printf '20\n' > "$HOT_WORK/wanted.ids"
		printf 'proxy10 stamp10\nproxy20 stamp20\n' > "$HOT_WORK/new.stamps"

		kill() { printf '%s\n' "$*" >> "$cdir/killed.log"; return 0; }
		dbus() { return 0; }
		hot_log() { printf '%s\n' "$*" >> "$cdir/log"; }
		hot_copy() { cp -f "$1" "$2"; }
		fss_detect_storage_schema() { echo 1; }
		fss_get_node_field_plain() {
			case "$1:$2" in
			10:type) echo 7 ;;
			20:type) echo 4 ;;
			*) echo "" ;;
			esac
		}
		run() { return "$rm_rc"; }
		hot_list_outbounds() {
			if [ "$live_after" = "FAIL" ]; then return 1; fi
			printf '%b' "$live_after" > "$1"
			return 0
		}

		# shellcheck source=/dev/null
		. "$TMP/b5_funcs.sh"
		ST10="$(hot_proc_start_time "$PID_H10")"
		printf '%s %s tuic 10\n' "$PID_H10" "$ST10" > "$HOT_STATE_DIR/helpers"
		echo "$PID_H10" > "$FSS_SHUNT_SIDECAR_DIR/tuic_10.pid"

		hot_prune_single_mode_old_outbounds
	)
}

# Case 1: API rejects removal (rc=1) and live list STILL contains proxy10 -> MUST preserve JSON, stamps, helper!
run_b5_case api_refused 1 "proxy10\nproxy20\n"
jq -e '.outbounds[] | select(.tag=="proxy10")' "$TMP/case_api_refused/xray.json" >/dev/null || fail "Case1 deleted proxy10 from xray.json"
grep -q "^proxy10 stamp10$" "$TMP/case_api_refused/work/new.stamps" || fail "Case1 deleted proxy10 stamp"
grep -Fxq "$PID_H10" "$TMP/case_api_refused/killed.log" && fail "Case1 killed helper for still-live proxy10"
grep -q "tuic 10" "$TMP/case_api_refused/state/helpers" || fail "Case1 dropped helper entry"

# Case 2: API timed out (rc=1) BUT live list confirms proxy10 IS gone -> MUST clean JSON, stamps, helper!
run_b5_case timeout_but_removed 1 "proxy20\n"
jq -e '.outbounds[] | select(.tag=="proxy10")' "$TMP/case_timeout_but_removed/xray.json" >/dev/null && fail "Case2 failed to prune confirmed-gone proxy10"
grep -q "^proxy10 " "$TMP/case_timeout_but_removed/work/new.stamps" && fail "Case2 kept stamp for gone proxy10"
grep -Fxq "$PID_H10" "$TMP/case_timeout_but_removed/killed.log" || fail "Case2 did not stop helper for gone proxy10"
[ ! -f "$TMP/case_timeout_but_removed/state/helpers" ] || fail "Case2 left helpers file"

# Case 3: live outbound query fails -> MUST preserve JSON, stamps, helper!
run_b5_case list_failed 0 "FAIL"
jq -e '.outbounds[] | select(.tag=="proxy10")' "$TMP/case_list_failed/xray.json" >/dev/null || fail "Case3 deleted proxy10 when live list failed"
grep -q "^proxy10 stamp10$" "$TMP/case_list_failed/work/new.stamps" || fail "Case3 deleted stamp when live list failed"
grep -Fxq "$PID_H10" "$TMP/case_list_failed/killed.log" && fail "Case3 killed helper when live list failed"

echo "hot-reload-remove-outbound.sh passed all 3 B5 removal-confirmation cases."
