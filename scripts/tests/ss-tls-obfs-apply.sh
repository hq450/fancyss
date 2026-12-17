#!/bin/sh
# Regression test for A5: SS TLS obfs helper script staging, publish after kill_process,
# parameter-change detection when Xray JSON is equivalent, and hard failure on missing helper.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
SSCONFIG="$REPO_ROOT/fancyss/ss/ssconfig.sh"

sh -n "$SSCONFIG"
if command -v busybox >/dev/null 2>&1; then
	busybox sh -n "$SSCONFIG"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Extract real obfs & creat_xray_ss_json functions and sandbox /koolshare/ss + /var/run + /tmp
mkdir -p "$TMP/ks/ss" "$TMP/var/run" "$TMP/tmp"
awk '
	/^write_ss_obfs_start_script\(\)/ { on = 1 }
	/^get_value_null\(\)/ { on = 0 }
	/^creat_xray_ss_json\(\)/ { on = 1 }
	/^creat_vless_json\(\)/ { on = 0 }
	on { print }
' "$SSCONFIG" | sed \
	-e "s|/koolshare/ss|$TMP/ks/ss|g" \
	-e "s|/var/run|$TMP/var/run|g" \
	-e "s|/tmp/fss_start_obfs|$TMP/tmp/fss_start_obfs|g" > "$TMP/obfs_funcs.sh"

# Extract the real single-node apply branch from apply_ss() (case 0|3|4|5|8|10)
awk '
	/^apply_ss\(\)/ { in_apply = 1 }
	in_apply && /^[[:space:]]*0\|3\|4\|5\|8\|10\)$/ { on = 1; next }
	on && /^[[:space:]]*;;$/ { on = 0; in_apply = 0; next }
	on { print }
' "$SSCONFIG" | sed \
	-e "s|/koolshare/ss|$TMP/ks/ss|g" \
	-e "s|/var/run|$TMP/var/run|g" > "$TMP/apply_branch.sh"

# Shared stub environment
run_case() {
	local name="$1"
	local cfg_equiv="$2"
	local obfs_ready="$3"
	local hot_restart="$4"
	local obfs_host="$5"
	local pre_host="$6"
	local cdir="$TMP/case_$name"
	mkdir -p "$cdir"
	rm -f "$TMP/ks/ss/start-obfs.sh" "$TMP/ks/ss/xray.json" "$TMP/ks/ss/prev.json"
	: > "$cdir/events"

	# Optional existing start-obfs.sh + prev xray.json
	if [ -n "$pre_host" ]; then
		(
			. "$TMP/obfs_funcs.sh"
			write_ss_obfs_start_script "$TMP/ks/ss/start-obfs.sh" "1.2.3.4" "443" "21000" "tls" "$pre_host" ""
		)
		printf '{"outbounds":[{"tag":"proxy1","protocol":"shadowsocks","settings":{"servers":[{"address":"127.0.0.1","port":21000}]}}]}\n' > "$TMP/ks/ss/prev.json"
	fi

	local _rc=0
	(
		ss_basic_type="0"
		ss_basic_ss_obfs="tls"
		ss_basic_server="1.2.3.4"
		ss_basic_port="443"
		ss_basic_ss_obfs_host="$obfs_host"
		ssconf_basic_node="1"
		SS_CONFIG_FILE="$TMP/ks/ss/xray.json"
		shunt_hot_restart="$hot_restart"
		shunt_prev_xray_json="$TMP/ks/ss/prev.json"

		echo_date() { printf '%s\n' "$*" >> "$cdir/log"; }
		__get_type_abbr_name() { echo "SS"; }
		get_rand_port() { echo "22000"; }
		close_in_five() { echo "CLOSE_IN_FIVE" >> "$cdir/events"; }
		fss_stop_managed_pids() { echo "STOP_MANAGED:$*" >> "$cdir/events"; }
		wan_ss_obfs_ready() { [ "$obfs_ready" = "1" ]; }
		shunt_configs_equivalent() { [ "$cfg_equiv" = "1" ]; }
		fss_build_single_xray_config() {
			printf '{"outbounds":[{"tag":"proxy1","protocol":"shadowsocks","settings":{"servers":[{"address":"127.0.0.1","port":21000}]}}]}\n' > "$2"
			echo "BUILD_CFG:$*" >> "$cdir/events"
		}
		kill_process() {
			echo "KILL_PROCESS" >> "$cdir/events"
			rm -f "$TMP/ks/ss/start-obfs.sh"
		}
		sh() {
			if [ "$1" = "$TMP/ks/ss/start-obfs.sh" ]; then
				[ -x "$1" ] || return 127
				local _h
				_h="$(sed -n "s/^_host='\(.*\)'/\1/p" "$1")"
				echo "RUN_OBFS_SCRIPT:host=$_h" >> "$cdir/events"
				return 0
			fi
			command sh "$@"
		}
		fss_wait_service() {
			echo "WAIT_SERVICE:$*" >> "$cdir/events"
			return 0
		}
		start_xray() { echo "START_XRAY" >> "$cdir/events"; }
		start_single_chain_relay_sidecar() { :; }
		start_trojan() { :; }
		start_hy2() { :; }

		# shellcheck source=/dev/null
		. "$TMP/obfs_funcs.sh"
		creat_xray_ss_json
		# shellcheck source=/dev/null
		. "$TMP/apply_branch.sh"
	) || _rc=$?
	echo "$_rc" > "$cdir/rc"
}

# Case 1 (exact A5 repro): normal node -> SS TLS obfs, hot_restart=1, configs differ -> kill_process runs, THEN start-obfs.sh is published & started before start_xray!
run_case fallback_after_kill 0 0 1 "cdn.new.com" ""
[ "$(cat "$TMP/case_fallback_after_kill/rc")" = "0" ] || fail "Case1 rc"
[ -x "$TMP/ks/ss/start-obfs.sh" ] || fail "Case1 start-obfs.sh missing after kill_process"
grep -q "KILL_PROCESS" "$TMP/case_fallback_after_kill/events" || fail "Case1 missing kill_process"
grep -q "RUN_OBFS_SCRIPT:host=cdn.new.com" "$TMP/case_fallback_after_kill/events" || fail "Case1 obfs helper did NOT run after kill_process"
grep -q "START_XRAY" "$TMP/case_fallback_after_kill/events" || fail "Case1 missing start_xray"
# Verify ordering: KILL_PROCESS < RUN_OBFS_SCRIPT < START_XRAY
L_KILL="$(grep -n "KILL_PROCESS" "$TMP/case_fallback_after_kill/events" | cut -d: -f1)"
L_OBFS="$(grep -n "RUN_OBFS_SCRIPT" "$TMP/case_fallback_after_kill/events" | cut -d: -f1)"
L_XRAY="$(grep -n "START_XRAY" "$TMP/case_fallback_after_kill/events" | cut -d: -f1)"
[ "$L_KILL" -lt "$L_OBFS" ] && [ "$L_OBFS" -lt "$L_XRAY" ] || fail "Case1 bad order: $L_KILL $L_OBFS $L_XRAY"

# Case 2 (A5 boundary): SS TLS obfs -> only obfs_host changed, local port reused so xray.json equivalent -> MUST restart obfs-local with new host while keeping Xray!
run_case host_changed_keep_xray 1 1 1 "cdn.changed.com" "cdn.old.com"
[ "$(cat "$TMP/case_host_changed_keep_xray/rc")" = "0" ] || fail "Case2 rc"
grep -q "RUN_OBFS_SCRIPT:host=cdn.changed.com" "$TMP/case_host_changed_keep_xray/events" || fail "Case2 did NOT restart obfs-local for changed host"
grep -q "START_XRAY" "$TMP/case_host_changed_keep_xray/events" && fail "Case2 unnecessarily restarted Xray"

# Case 3: SS TLS obfs unchanged and ready -> keep BOTH Xray and obfs-local
run_case unchanged_keep_both 1 1 1 "cdn.same.com" "cdn.same.com"
[ "$(cat "$TMP/case_unchanged_keep_both/rc")" = "0" ] || fail "Case3 rc"
grep -q "RUN_OBFS_SCRIPT" "$TMP/case_unchanged_keep_both/events" && fail "Case3 unnecessarily restarted obfs-local"
grep -q "START_XRAY" "$TMP/case_unchanged_keep_both/events" && fail "Case3 unnecessarily restarted Xray"

# Case 4: Missing required helper must fail with error (not return 0)
_rc4=0
(
	echo_date() { :; }
	close_in_five() { :; }
	rm -f "$TMP/ks/ss/start-obfs.sh"
	# shellcheck source=/dev/null
	. "$TMP/obfs_funcs.sh"
	start_ss_obfs_helper 1
) || _rc4=$?
[ "$_rc4" != "0" ] || fail "Case4 missing start-obfs.sh silently returned 0"

# Case 5: Forced cold restart (hot_restart=0) -> publishes and starts obfs-local before start_xray
run_case cold_restart 0 0 0 "cdn.cold.com" ""
[ "$(cat "$TMP/case_cold_restart/rc")" = "0" ] || fail "Case5 rc"
grep -q "RUN_OBFS_SCRIPT:host=cdn.cold.com" "$TMP/case_cold_restart/events" || fail "Case5 missing obfs start"
grep -q "START_XRAY" "$TMP/case_cold_restart/events" || fail "Case5 missing start_xray"

echo "ss-tls-obfs-apply.sh passed all 5 A5 staging/publish/host-change/error scenarios."
