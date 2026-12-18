#!/bin/sh
# Regression test: wt_start_xray_bg must launch wt-xray directly (no intermediate subshell),
# so proc-tool v0.1.4 strict --pid wait succeeds immediately on listen and fails fast (rc=2) on crash.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
WEBTEST_SH="$REPO_ROOT/fancyss/scripts/ss_webtest.sh"
PT_VER="$(tr -d '\r\n' < "$REPO_ROOT/tool/proc-tool/VERSION")"
PT="$REPO_ROOT/binaries/proc-tool/proc-tool-v${PT_VER}-linux-x86_64"

[ -f "$WEBTEST_SH" ] || { echo "Missing $WEBTEST_SH" >&2; exit 1; }
[ -x "$PT" ] || { echo "Missing $PT" >&2; exit 1; }

# Static guard: wt_run_xray must NEVER be backgrounded with `&` (that forks a subshell whose $! is sh, not wt-xray).
if grep -En 'wt_run_xray.*&[[:space:]]*$' "$WEBTEST_SH" >/dev/null 2>&1; then
	echo "FAIL: found backgrounded wt_run_xray call in $WEBTEST_SH" >&2
	grep -En 'wt_run_xray.*&[[:space:]]*$' "$WEBTEST_SH" >&2
	exit 1
fi

TMPDIR_TEST="$(mktemp -d "${TMPDIR:-/tmp}/fss_wt_xray_bg.XXXXXX")"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# Extract real wt_start_xray_bg and wait_local_port from ss_webtest.sh, pointing proc-tool to host binary.
sed -n '/^wt_start_xray_bg()/,/^}/p' "$WEBTEST_SH" > "$TMPDIR_TEST/funcs.sh"
sed -n '/^wait_local_port()/,/^}/p' "$WEBTEST_SH" | sed "s|/koolshare/bin/proc-tool|$PT|g" >> "$TMPDIR_TEST/funcs.sh"

[ -s "$TMPDIR_TEST/funcs.sh" ] || { echo "FAIL: failed to extract wt_start_xray_bg/wait_local_port" >&2; exit 1; }

ln -sf "$(command -v python3)" "$TMPDIR_TEST/wt-xray"

run_case() {
	local shell_cmd="$1"
	local gomem="$2"
	local port=""
	port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

	$shell_cmd -c '
		set -eu
		. "'"$TMPDIR_TEST"'/funcs.sh"
		WT_XRAY_GOMEMLIMIT="'"$gomem"'"
		log="'"$TMPDIR_TEST"'/ok.log"
		port="'"$port"'"
		wt_start_xray_bg "$log" "'"$TMPDIR_TEST"'/wt-xray" -c "import os, socket, time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind((\"127.0.0.1\", $port)); s.listen(1); print(\"GOMEM=\" + os.environ.get(\"GOMEMLIMIT\", \"\"), flush=True); time.sleep(15)"
		pid="$WT_XRAY_BG_PID"
		trap "kill $pid 2>/dev/null || true; wait $pid 2>/dev/null || true" EXIT
		wait_local_port "$port" 30 100000 "$pid"
		comm="$(cat "/proc/$pid/comm")"
		if [ "$comm" != "wt-xray" ]; then
			echo "FAIL: expected /proc/$pid/comm=wt-xray, got $comm" >&2
			exit 1
		fi
		# Verify GOMEMLIMIT propagation inside env -i
		if [ -n "$WT_XRAY_GOMEMLIMIT" ]; then
			grep -q "^GOMEM=$WT_XRAY_GOMEMLIMIT$" "$log" || {
				echo "FAIL: GOMEMLIMIT not passed; log=$(cat "$log")" >&2
				exit 1
			}
		fi
		kill "$pid" 2>/dev/null || true
		wait "$pid" 2>/dev/null || true
		trap - EXIT

		# Crash case: wt-xray exits immediately -> wait_local_port MUST return 2 (fast fail, not 1 timeout)
		wt_start_xray_bg "'"$TMPDIR_TEST"'/crash.log" "'"$TMPDIR_TEST"'/wt-xray" -c "import sys; sys.exit(1)"
		cpid="$WT_XRAY_BG_PID"
		set +e
		wait_local_port "$port" 30 100000 "$cpid"
		crc=$?
		set -e
		wait "$cpid" 2>/dev/null || true
		if [ "$crc" != "2" ]; then
			echo "FAIL: expected crash rc=2, got rc=$crc" >&2
			exit 1
		fi
	'
}

run_case "sh" ""
run_case "sh" "96MiB"
if command -v busybox >/dev/null 2>&1; then
	run_case "busybox sh" ""
	run_case "busybox sh" "96MiB"
fi

echo "webtest-xray-bg-pid.sh passed (sh + busybox sh, with & without GOMEMLIMIT, listen + crash fast-fail)."
