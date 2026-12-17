#!/bin/sh
# Regression test for A2: DNS cache operations must propagate startup/delete failures,
# verify both UDP & TCP readiness, preserve DNS fingerprint on failure, and roll back to previous config.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
SMRT_SH="$REPO_ROOT/fancyss/scripts/ss_dns_smartdns.sh"
CHNG_SH="$REPO_ROOT/fancyss/scripts/ss_dns_chinadns.sh"
SMRT_CGI="$REPO_ROOT/fancyss/scripts/ss_smartdns_cache.sh"
CHNG_CGI="$REPO_ROOT/fancyss/scripts/ss_chinadns_cache.sh"
SSCONFIG="$REPO_ROOT/fancyss/ss/ssconfig.sh"

for f in "$SMRT_SH" "$CHNG_SH" "$SMRT_CGI" "$CHNG_CGI" "$SSCONFIG"; do
	sh -n "$f"
	if command -v busybox >/dev/null 2>&1; then
		busybox sh -n "$f"
	fi
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# Extract real reload functions
awk '/^smartdns_wait_tcp_udp_ready\(\)/ { on = 1 } on { print }' "$SMRT_SH" > "$TMP/smrt_funcs.sh"
awk '/^chinadns_wait_tcp_udp_ready\(\)/ { on = 1 } on { print }' "$CHNG_SH" > "$TMP/chng_funcs.sh"

# ---- SmartDNS test suite ----
run_smrt_case() {
	local case_name="$1"
	local op="$2"
	local mode="$3" # fail_new_udp | fail_new_tcp | fail_snap | ok
	local cdir="$TMP/smrt_$case_name"
	mkdir -p "$cdir"
	printf 'OLD_SMARTDNS_CONF\n' > "$cdir/smartdns_fancyss.conf"
	: > "$cdir/ack"
	: > "$cdir/launches"

	local _rc=0
	(
		export FSS_SMARTDNS_CONF="$cdir/smartdns_fancyss.conf"
		ss_basic_smrt=1
		ss_basic_dns_serverx=0
		SMRT_CACHE_ENABLE=1
		SMRT_CACHE_SIZE=4096
		SMRT_CACHE_PERSIST=1
		dbus() {
			case "$2" in
			ss_basic_enable) echo 1 ;;
			ss_basic_dns_plan) echo 2 ;;
			esac
		}
		fss_require_base_dns() { return 0; }
		fss_airport_dns_override_load() { return 0; }
		smartdns_load_cache_cfg() { return 0; }
		smartdns_prepare_airport_servers() { echo ""; return 0; }
		smartdns_generate_runtime_conf() { printf 'NEW_SMARTDNS_CONF\n' > "$1"; }
		fss_stop_proc_graceful() { return 0; }
		pidof() { return 1; }
		acknowledge_dns_settings() { echo "ACKED" >> "$cdir/ack"; }
		run_bg() {
			# Record current conf contents at launch
			printf 'LAUNCH:%s\n' "$(cat "$FSS_SMARTDNS_CONF" 2>/dev/null || echo MISSING)" >> "$cdir/launches"
		}
		fss_wait_service() {
			local proto=""
			while [ "$#" -gt 0 ]; do
				[ "$1" = "--proto" ] && proto="$2"
				shift
			done
			local cur
			cur="$(cat "$FSS_SMARTDNS_CONF" 2>/dev/null || true)"
			case "$mode" in
			fail_new_udp)
				[ "$cur" = "NEW_SMARTDNS_CONF" ] && return 2
				return 0 ;;
			fail_new_tcp)
				[ "$cur" = "NEW_SMARTDNS_CONF" ] && [ "$proto" = "tcp" ] && return 1
				return 0 ;;
			fail_snap)
				return 2 ;;
			ok)
				echo "WAIT:$proto" >> "$cdir/waits"
				return 0 ;;
			esac
		}
		# shellcheck source=/dev/null
		. "$TMP/smrt_funcs.sh"
		reload_smartdns_cache "$op"
	) > "$cdir/out" 2> "$cdir/err" || _rc=$?
	echo "$_rc" > "$cdir/rc"
}

# S1: SmartDNS apply fails on new config -> rc=1, NO SMARTDNS_RELOADED, NO ack, old config restored & relaunched
run_smrt_case s1_fail_udp apply fail_new_udp
[ "$(cat "$TMP/smrt_s1_fail_udp/rc")" = "1" ] || fail "S1 rc=$(cat "$TMP/smrt_s1_fail_udp/rc")"
grep -q "SMARTDNS_RELOADED" "$TMP/smrt_s1_fail_udp/out" && fail "S1 emitted SMARTDNS_RELOADED"
[ ! -s "$TMP/smrt_s1_fail_udp/ack" ] || fail "S1 should not acknowledge DNS settings"
[ "$(cat "$TMP/smrt_s1_fail_udp/smartdns_fancyss.conf")" = "OLD_SMARTDNS_CONF" ] || fail "S1 did not restore old conf"
grep -q "LAUNCH:OLD_SMARTDNS_CONF" "$TMP/smrt_s1_fail_udp/launches" || fail "S1 did not restart old smartdns"

# S2: SmartDNS apply UDP ok but TCP port occupied -> rc=1, rolls back
run_smrt_case s2_fail_tcp apply fail_new_tcp
[ "$(cat "$TMP/smrt_s2_fail_tcp/rc")" = "1" ] || fail "S2 rc=$(cat "$TMP/smrt_s2_fail_tcp/rc")"
[ ! -s "$TMP/smrt_s2_fail_tcp/ack" ] || fail "S2 acked on TCP failure"
[ "$(cat "$TMP/smrt_s2_fail_tcp/smartdns_fancyss.conf")" = "OLD_SMARTDNS_CONF" ] || fail "S2 did not restore old conf"

# S3: SmartDNS snapshot restart failure -> rc=1, NO SMARTDNS_RELOADED
run_smrt_case s3_fail_snap snapshot fail_snap
[ "$(cat "$TMP/smrt_s3_fail_snap/rc")" = "1" ] || fail "S3 rc=$(cat "$TMP/smrt_s3_fail_snap/rc")"
grep -q "SMARTDNS_RELOADED" "$TMP/smrt_s3_fail_snap/out" && fail "S3 emitted SMARTDNS_RELOADED"

# S4: SmartDNS apply happy path -> rc=0, checks both UDP & TCP, acks, emits SMARTDNS_RELOADED
run_smrt_case s4_ok apply ok
[ "$(cat "$TMP/smrt_s4_ok/rc")" = "0" ] || fail "S4 rc=$(cat "$TMP/smrt_s4_ok/rc")"
grep -q "SMARTDNS_RELOADED" "$TMP/smrt_s4_ok/out" || fail "S4 missing SMARTDNS_RELOADED"
grep -q "ACKED" "$TMP/smrt_s4_ok/ack" || fail "S4 missing ack"
grep -q "WAIT:udp" "$TMP/smrt_s4_ok/waits" && grep -q "WAIT:tcp" "$TMP/smrt_s4_ok/waits" || fail "S4 did not verify both UDP & TCP"

# ---- ChinaDNS-NG test suite ----
# Fake chinadns-ng binary in PATH that just sleeps briefly so $! is a valid PID
FAKE_BIN="$TMP/bin"
mkdir -p "$FAKE_BIN"
cat > "$FAKE_BIN/chinadns-ng" <<'EOF'
#!/bin/sh
sleep 0.4
EOF
chmod +x "$FAKE_BIN/chinadns-ng"

cat > "$FAKE_BIN/dns_cache_mgr_fail" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$FAKE_BIN/dns_cache_mgr_fail"

cat > "$FAKE_BIN/dns_cache_mgr_ok" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$FAKE_BIN/dns_cache_mgr_ok"

run_chng_case() {
	local case_name="$1"
	local op="$2"
	local domain="$3"
	local mode="$4" # fail_new | remove_missing | remove_mgr_fail | ok
	local cdir="$TMP/chng_$case_name"
	mkdir -p "$cdir"
	printf 'bind-port 7913\n# === FANCYSS_CHNG_CACHE_BEGIN ===\ncache 4096\n# === FANCYSS_CHNG_CACHE_END ===\n' > "$cdir/chinadns_ng.conf"
	: > "$cdir/ack"
	if [ "$mode" = "remove_mgr_fail" ]; then
		printf 'FAKE_DB_DATA\n' > "$cdir/chinadns_cache.db"
	fi

	local _rc=0
	(
		export PATH="$FAKE_BIN:$PATH"
		export FSS_CHINADNS_CONF="$cdir/chinadns_ng.conf"
		export FSS_CHINADNS_CACHE_DB="$cdir/chinadns_cache.db"
		export FSS_CHINADNS_CACHE_DUMP="$cdir/chinadns@cache.db"
		export FSS_CHINADNS_VERDICT_DB="$cdir/chinadns_verdict_cache.db"
		export FSS_CHINADNS_VERDICT_DUMP="$cdir/chinadns@verdict-cache.db"
		if [ "$mode" = "remove_mgr_fail" ]; then
			export FSS_DNS_CACHE_MGR="$FAKE_BIN/dns_cache_mgr_fail"
		else
			export FSS_DNS_CACHE_MGR="$FAKE_BIN/dns_cache_mgr_ok"
		fi
		ss_basic_dns_serverx=0
		CHNG_CACHE_ENABLE=1
		CHNG_CACHE_SIZE=4096
		CHNG_CACHE_PERSIST=1
		CHNG_VERDICT_ENABLE=1
		CHNG_VERDICT_SIZE=4096
		CHNG_VERDICT_PERSIST=1
		dbus() {
			case "$2" in
			ss_basic_enable) echo 1 ;;
			ss_basic_dns_plan) echo 1 ;;
			esac
		}
		pidof() {
			[ "$1" = "chinadns-ng" ] && { echo 12345; return 0; }
			return 1
		}
		chinadns_load_cache_cfg() { return 0; }
		chinadns_emit_nocache_domains() { return 0; }
		chinadns_write_cache_block() {
			printf '# === FANCYSS_CHNG_CACHE_BEGIN ===\ncache 8192\n# === FANCYSS_CHNG_CACHE_END ===\n'
		}
		fss_stop_proc_graceful() { return 0; }
		acknowledge_dns_settings() { echo "ACKED" >> "$cdir/ack"; }
		fss_wait_service() {
			local proto=""
			while [ "$#" -gt 0 ]; do
				[ "$1" = "--proto" ] && proto="$2"
				shift
			done
			if [ "$mode" = "fail_new" ] && grep -q 'cache 8192' "$FSS_CHINADNS_CONF"; then
				return 2
			fi
			echo "WAIT:$proto" >> "$cdir/waits"
			return 0
		}
		# shellcheck source=/dev/null
		. "$TMP/chng_funcs.sh"
		reload_chinadns_cache "$op" "$domain"
	) > "$cdir/out" 2> "$cdir/err" || _rc=$?
	echo "$_rc" > "$cdir/rc"
}

# C1: ChinaDNS apply fails on new config -> rc=1, NO CHINADNS_RELOADED, NO ack, old config restored
run_chng_case c1_fail_new apply "" fail_new
[ "$(cat "$TMP/chng_c1_fail_new/rc")" = "1" ] || fail "C1 rc=$(cat "$TMP/chng_c1_fail_new/rc")"
grep -q "CHINADNS_RELOADED" "$TMP/chng_c1_fail_new/out" && fail "C1 emitted CHINADNS_RELOADED"
[ ! -s "$TMP/chng_c1_fail_new/ack" ] || fail "C1 acked on failure"
grep -q "cache 4096" "$TMP/chng_c1_fail_new/chinadns_ng.conf" || fail "C1 did not restore old conf"

# C2: ChinaDNS remove with NO operable cache files -> rc=1, NO CHINADNS_REMOVED, old conf restored
run_chng_case c2_rm_missing remove "example.com" remove_missing
[ "$(cat "$TMP/chng_c2_rm_missing/rc")" = "1" ] || fail "C2 rc=$(cat "$TMP/chng_c2_rm_missing/rc")"
grep -q "CHINADNS_REMOVED" "$TMP/chng_c2_rm_missing/out" && fail "C2 emitted CHINADNS_REMOVED with no cache files"
! grep -q "^cache-db " "$TMP/chng_c2_rm_missing/chinadns_ng.conf" || fail "C2 leaked cache-db edit on rollback"

# C3: ChinaDNS remove when dns_cache_mgr fails -> rc=1, NO CHINADNS_REMOVED, cache file preserved
run_chng_case c3_rm_fail remove "example.com" remove_mgr_fail
[ "$(cat "$TMP/chng_c3_rm_fail/rc")" = "1" ] || fail "C3 rc=$(cat "$TMP/chng_c3_rm_fail/rc")"
grep -q "CHINADNS_REMOVED" "$TMP/chng_c3_rm_fail/out" && fail "C3 emitted CHINADNS_REMOVED on mgr failure"
[ "$(cat "$TMP/chng_c3_rm_fail/chinadns_cache.db")" = "FAKE_DB_DATA" ] || fail "C3 lost cache db on rollback"

# C4: ChinaDNS apply happy path -> rc=0, checks both UDP & TCP, acks, emits CHINADNS_RELOADED
run_chng_case c4_ok apply "" ok
[ "$(cat "$TMP/chng_c4_ok/rc")" = "0" ] || fail "C4 rc=$(cat "$TMP/chng_c4_ok/rc")"
grep -q "CHINADNS_RELOADED" "$TMP/chng_c4_ok/out" || fail "C4 missing CHINADNS_RELOADED"
grep -q "ACKED" "$TMP/chng_c4_ok/ack" || fail "C4 missing ack"
grep -q "WAIT:udp" "$TMP/chng_c4_ok/waits" && grep -q "WAIT:tcp" "$TMP/chng_c4_ok/waits" || fail "C4 did not verify both UDP & TCP"

echo "dns-cache-reload.sh passed all 8 A2 fault-injection and rollback cases."
