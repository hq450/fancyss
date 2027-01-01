#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

SH_BIN="busybox"
SH_ARGS=(sh)
if ! command -v busybox >/dev/null 2>&1; then
	SH_BIN="/bin/sh"
	SH_ARGS=()
fi

# 1. Test host_record_fail / host_read_fail / host_suspend_on_failure / host_write_numbers / wpid guard
mkdir -p "$tmp/host" "$tmp/bin" "$tmp/koolshare/ss/rules_ng2/meta" "$tmp/koolshare/scripts"
sed \
	-e "s|/tmp/fancyss-host|$tmp/host|g" \
	-e "s|/koolshare|$tmp/koolshare|g" \
	"$repo/fancyss/scripts/ss_shunt_host.sh" >"$tmp/host_mod.sh"

# Strip top-level sourcing of sibling scripts so we can unit-test helper functions in isolation.
sed -E 's|^\. .*/scripts/ss_.*|:|' "$tmp/host_mod.sh" >"$tmp/host_fns.sh"

cat >"$tmp/koolshare/ss/rules_ng2/meta/rule_counts.json" <<'EOF'
{"date":"2026-12-31","site":{"gfw":{"total":100},"cn":{"total":200}},"ip":{"cn":{"ipv4":300,"ipv4_ips":400}}}
EOF

"$SH_BIN" "${SH_ARGS[@]}" -eu <<EOF
. "$tmp/host_fns.sh"
echo_date() { printf 'LOG: %s\n' "\$*"; }
dbus() {
	if [ "\$1" = get ] && [ "\$2" = ss_basic_nonetcheck ]; then echo 1; return 0; fi
	return 0
}
nvram_calls="$tmp/nvram.calls"
nvram() {
	[ "\$1" = set ] || return 0
	[ "\$#" = 2 ] || { echo "FAIL: nvram set got \$# args: \$*" >&2; exit 1; }
	printf '%s\n' "\$2" >>"\$nvram_calls"
}
kill_calls="$tmp/kill.calls"
kill() {
	printf '%s\n' "\$*" >>"\$kill_calls"
	return 0
}
iptables() { return 0; }
host_suspend_cleanup_runtime() { :; }
host_start_resume_watcher() { :; }
host_stop_resume_watcher_real() { host_stop_resume_watcher; }

# 1a. Silent mode (neither VERBOSE nor CAPTURE) must not write or print.
FSS_HOST_VERBOSE_LOG=0
FSS_CAPTURE_FAIL_REASON=0
out=\$(host_record_fail "阶段" "静默不应记录")
[ -z "\$out" ] && [ ! -e "$tmp/host/last_fail_reason" ] || { echo "FAIL: silent mode leaked" >&2; exit 1; }

# 1b. Recovery capture mode writes silently without stdout.
FSS_HOST_VERBOSE_LOG=0
FSS_CAPTURE_FAIL_REASON=1
out=\$(host_record_fail "配置核验" "访问 https://user:pass@secret.example.com:8443/sub 失败" "连接超时")
[ -z "\$out" ] || { echo "FAIL: capture mode emitted stdout: \$out" >&2; exit 1; }
got=\$(host_read_fail)
case "\$got" in
	*"secret.example.com"*) echo "FAIL: URL not redacted: \$got" >&2; exit 1 ;;
	*"https://<redacted>"*) ;;
	*) echo "FAIL: unexpected redacted string: \$got" >&2; exit 1 ;;
esac

# 1c. First-writer-wins: second record must NOT overwrite and must NOT spam stdout.
FSS_HOST_VERBOSE_LOG=1
FSS_CAPTURE_FAIL_REASON=0
out=\$(host_record_fail "外层" "二次写入不应覆盖")
[ -z "\$out" ] || { echo "FAIL: second writer emitted stdout: \$out" >&2; exit 1; }
[ "\$(host_read_fail)" = "\$got" ] || { echo "FAIL: first-writer-wins broken" >&2; exit 1; }

# 1d. Clear + UTF-8 safe truncation with long Chinese text.
host_clear_fail
[ ! -e "$tmp/host/last_fail_reason" ] || { echo "FAIL: host_clear_fail failed" >&2; exit 1; }
long_cn="一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十"
out=\$(host_record_fail "核心启动" "\$long_cn" "详细错误")
case "\$out" in *"❌ 启动失败：[核心启动]"*) ;; *) echo "FAIL: missing verbose fail log: \$out" >&2; exit 1 ;; esac
got=\$(host_read_fail)
printf '%s' "\$got" | jq -Rn 'input | length <= 200' | grep -qx true || { echo "FAIL: invalid UTF-8 or length > 200" >&2; exit 1; }

# 1e. host_suspend_on_failure propagates exact reason into suspended + log.
host_clear_fail
host_record_fail "端口冲突" "本地端口 tcp/23456 已被占用" "PID 9999" quiet
out=\$(host_suspend_on_failure start br0 0)
case "\$out" in
	*"❌ 确切失败原因：[端口冲突] 本地端口 tcp/23456 已被占用（PID 9999）"*) ;;
	*) echo "FAIL: suspend log missing exact reason: \$out" >&2; exit 1 ;;
esac
grep -Fq "启动失败：[端口冲突] 本地端口 tcp/23456 已被占用（PID 9999）" "$tmp/host/suspended" || {
	echo "FAIL: suspended file missing exact reason: \$(cat "$tmp/host/suspended")" >&2
	exit 1
}
host_clear_suspended
[ ! -e "$tmp/host/suspended" ] && [ ! -e "$tmp/host/last_fail_reason" ] || { echo "FAIL: host_clear_suspended left files" >&2; exit 1; }

# 1f. host_write_numbers calls nvram set one key per call.
host_write_numbers
[ "\$(wc -l <"\$nvram_calls")" -eq 7 ] || { echo "FAIL: expected 7 nvram set calls" >&2; exit 1; }

# 1g. wpid guard rejects 0 and 1.
printf '0\n' >"$tmp/host/ipv6_defer.pid"
host_stop_ipv6_defer_watcher
printf '1\n' >"$tmp/host/resume_watch.pid"
host_stop_resume_watcher
[ ! -s "\$kill_calls" ] || { echo "FAIL: kill called with unsafe PID: \$(cat "\$kill_calls")" >&2; exit 1; }
printf '42424\n' >"$tmp/host/ipv6_defer.pid"
host_stop_ipv6_defer_watcher
grep -qx '42424' "\$kill_calls" || { echo "FAIL: valid PID not killed" >&2; exit 1; }
EOF

# 2. Test ssconfig.sh boot/NAT/cron log capture modes
mkdir -p "$tmp/boot/koolshare/scripts" "$tmp/boot/koolshare/ss" "$tmp/boot/koolshare/init.d" "$tmp/boot/upload" "$tmp/boot/bin" "$tmp/boot/koolshare/ss/rules_ng2" "$tmp/boot/koolshare/configs/fancyss/shunt-ledger"
echo '{}' >"$tmp/boot/koolshare/configs/fancyss/shunt-ledger/archive.json"
for stub in ss_jq.sh ss_log.sh ss_partial_apply.sh ss_shunt_archive.sh base.sh; do
	: >"$tmp/boot/koolshare/scripts/$stub"
done
cat >"$tmp/boot/koolshare/scripts/ss_shunt_host.sh" <<'EOF'
host_service() {
	echo "HOST_SERVICE_CALLED action=$1 captured=${FSS_SSLOG_CAPTURED:-0}"
	return 0
}
EOF
cat >"$tmp/boot/bin/nvram" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$tmp/boot/bin/dbus" <<EOF
#!/bin/sh
if [ "\$1" = get ] && [ "\$2" = ss_basic_enable ]; then
	cat "$tmp/boot/enable" 2>/dev/null || echo 0
fi
EOF
chmod +x "$tmp/boot/bin/nvram" "$tmp/boot/bin/dbus"

sed \
	-e "s|/koolshare|$tmp/boot/koolshare|g" \
	-e "s|/tmp/upload|$tmp/boot/upload|g" \
	"$repo/fancyss/ss/ssconfig.sh" >"$tmp/boot/koolshare/ss/ssconfig.sh"
chmod +x "$tmp/boot/koolshare/ss/ssconfig.sh"
ln -sf "$tmp/boot/koolshare/ss/ssconfig.sh" "$tmp/boot/koolshare/init.d/S99shadowsocks.sh"
ln -sf "$tmp/boot/koolshare/ss/ssconfig.sh" "$tmp/boot/koolshare/init.d/N99shadowsocks.sh"

# 2a. S99 boot with enable=0 must NOT overwrite existing ss_log.txt.
echo 0 >"$tmp/boot/enable"
echo "OLD_LOG" >"$tmp/boot/upload/ss_log.txt"
PATH="$tmp/boot/bin:$PATH" FSS_JQ_PREPARED=1 FSS_RULE_APPLY=1 "$SH_BIN" "${SH_ARGS[@]}" "$tmp/boot/koolshare/init.d/S99shadowsocks.sh" start >/dev/null
grep -qx "OLD_LOG" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: disabled S99 clobbered ss_log.txt" >&2; exit 1; }

# 2b. S99 boot with enable=1 captures to ss_log.txt and appends XU6J03M6.
echo 1 >"$tmp/boot/enable"
PATH="$tmp/boot/bin:$PATH" FSS_JQ_PREPARED=1 FSS_RULE_APPLY=1 "$SH_BIN" "${SH_ARGS[@]}" "$tmp/boot/koolshare/init.d/S99shadowsocks.sh" start >/dev/null
grep -qx "HOST_SERVICE_CALLED action=start captured=1" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: S99 did not capture log" >&2; exit 1; }
grep -qx "XU6J03M6" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: S99 missing XU6J03M6" >&2; exit 1; }

# 2c. N99 start_nat APPENDS instead of truncating S99 log.
PATH="$tmp/boot/bin:$PATH" FSS_JQ_PREPARED=1 FSS_RULE_APPLY=1 "$SH_BIN" "${SH_ARGS[@]}" "$tmp/boot/koolshare/init.d/N99shadowsocks.sh" start_nat >/dev/null
grep -qx "HOST_SERVICE_CALLED action=start captured=1" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: N99 truncated S99 log" >&2; exit 1; }
grep -qx "HOST_SERVICE_CALLED action=start_nat captured=1" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: N99 did not append log" >&2; exit 1; }

# 2d. Direct pipe/SSH invocation (not S99/N99 and stdout is a pipe, not /dev/null) must NOT hijack stdout.
echo "KEEP_ME" >"$tmp/boot/upload/ss_log.txt"
cli_out=$(PATH="$tmp/boot/bin:$PATH" FSS_JQ_PREPARED=1 FSS_RULE_APPLY=1 "$SH_BIN" "${SH_ARGS[@]}" "$tmp/boot/koolshare/ss/ssconfig.sh" restart)
[ "$cli_out" = "HOST_SERVICE_CALLED action=restart captured=0" ] || { echo "FAIL: CLI stdout hijacked: $cli_out" >&2; exit 1; }
grep -qx "KEEP_ME" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: CLI invocation touched ss_log.txt" >&2; exit 1; }

# 2e. Cron /dev/null invocation captures to ss_log.txt.
PATH="$tmp/boot/bin:$PATH" FSS_JQ_PREPARED=1 FSS_RULE_APPLY=1 "$SH_BIN" "${SH_ARGS[@]}" "$tmp/boot/koolshare/ss/ssconfig.sh" restart >/dev/null 2>&1
grep -qx "HOST_SERVICE_CALLED action=restart captured=1" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: /dev/null cron restart did not capture" >&2; exit 1; }

# 2f. FSS_SSLOG_CAPTURED=1 bypasses capture even on /dev/null.
echo "KEEP_CAPTURED" >"$tmp/boot/upload/ss_log.txt"
PATH="$tmp/boot/bin:$PATH" FSS_SSLOG_CAPTURED=1 FSS_JQ_PREPARED=1 FSS_RULE_APPLY=1 "$SH_BIN" "${SH_ARGS[@]}" "$tmp/boot/koolshare/ss/ssconfig.sh" restart >/dev/null 2>&1
grep -qx "KEEP_CAPTURED" "$tmp/boot/upload/ss_log.txt" || { echo "FAIL: FSS_SSLOG_CAPTURED=1 was ignored" >&2; exit 1; }

# 3. Test fss_catalog_apply cold-start abort & commit error capture
mkdir -p "$tmp/cat/work" "$tmp/cat/ledger" "$tmp/cat/host"
sed "s|/tmp/fancyss-host|$tmp/cat/host|g" "$repo/fancyss/scripts/ss_shunt_catalog.sh" >"$tmp/cat/catalog.sh"
"$SH_BIN" "${SH_ARGS[@]}" -eu <<EOF
. "$tmp/cat/catalog.sh"
txn_dir="$tmp/cat/ledger"
txn_work="$tmp/cat/work"
echo_date() { printf 'CATLOG: %s\n' "\$*"; }
FAIL_OUT="$tmp/cat/fail.out"
host_record_fail() { printf '%s|%s|%s\n' "\$1" "\$2" "\$3" >>"\$FAIL_OUT"; }
txn_host_dirty() { return 1; }
txn_host_finish() { return 0; }
txn_read() { echo '{"applied":{"key":"old-key"}}'; }
txn_store() {
	local input
	input=\$(cat)
	case "\$input" in
	*'"catalog-prepare"'*)
		: >"\$txn_dir/catalog.pending"
		echo '{"status":"staged","ticket":"t1","key":"new-key","oldKey":"old-key","candidate":{"x":1},"preview":{"tier":4},"oldOptions":{},"nextOptions":{},"report":{}}'
		return 0 ;;
	*'"catalog-status"'*)
		echo '{"pending":true,"ticket":"t1","committed":false}'
		return 0 ;;
	*'"catalog-abort"'*)
		rm -f "\$txn_dir/catalog.pending"
		echo '{"ok":true,"status":"aborted"}'
		return 0 ;;
	*'"catalog-commit"'*)
		echo "ENOSPC: no space left on /jffs" >&2
		return 1 ;;
	esac
}

# 3a. Cold-start launch failure must cleanly abort catalog.pending (no orphan, no restore launch).
printf '{"op":"catalog-prepare"}\n' >"\$txn_work/req.json"
txn_catalog_launch() { catalog_was_stopped=1; return 1; }
txn_host_verify() { return 0; }
txn_host_restore() { echo "FAIL: must not restore old stopped node on cold start failure" >&2; exit 1; }
if fss_catalog_apply "\$txn_work/req.json" "\$txn_work/reply.json"; then
	echo "FAIL: expected fss_catalog_apply to fail on launch error" >&2
	exit 1
fi
[ ! -e "\$txn_dir/catalog.pending" ] || { echo "FAIL: catalog.pending left orphaned after cold-start fail" >&2; exit 1; }

# 3b. Commit failure logs trace and records exact state.json/JFFS failure reason.
: >"\$FAIL_OUT"
FSS_HOST_VERBOSE_LOG=1
txn_catalog_launch() { catalog_was_stopped=1; return 0; }
out=\$(fss_catalog_apply "\$txn_work/req.json" "\$txn_work/reply.json" || true)
case "\$out" in *"📝 正在提交配置档案与运行状态..."*) ;; *) echo "FAIL: missing commit trace: \$out" >&2; exit 1 ;; esac
grep -Fq "提交配置档案|写入分流状态档案（state.json）失败，请检查 /jffs 剩余空间或文件系统权限|ENOSPC: no space left on /jffs" "\$FAIL_OUT" || {
	echo "FAIL: missing commit error record: \$(cat "\$FAIL_OUT")" >&2
	exit 1
}
EOF

# 4. Verify ss_config.sh stop unlock & ss_base.sh FSS_SSLOG_CAPTURED invariants
grep -Fq 'FSS_SSLOG_CAPTURED=1' "$repo/fancyss/scripts/ss_config.sh"
grep -Fq 'FSS_SSLOG_CAPTURED=1 sh /koolshare/ss/ssconfig.sh stop' "$repo/fancyss/scripts/ss_base.sh"
grep -Fq '[ ! -s /koolshare/configs/fancyss/shunt-ledger/txn.json ] && [ ! -d /tmp/fancyss-host/change ]' "$repo/fancyss/scripts/ss_config.sh"
grep -Fq '[ "$act" != stop ] || continue' "$repo/fancyss/scripts/ss_config.sh"

echo "PASS: startup failure diagnostics, boot log capture, catalog cold-abort, and stop unlock checks passed"
