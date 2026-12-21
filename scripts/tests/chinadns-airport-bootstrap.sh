#!/bin/sh
# Regression test for B11: ChinaDNS-NG airport DNS upstream bootstrap failure
# must return an explicit retryable error instead of silently dropping the group
# with 0 bytes, must preserve running config/buckets on hot refresh, and must
# propagate through chinadns_generate_runtime_conf (covering <=12 native and >12 sidecar).
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
	printf 'FAIL: %s\n' "$1" >&2
	exit 1
}

. "$repo/fancyss/scripts/ss_base_dns.sh"
. "$repo/fancyss/scripts/ss_dns_chinadns.sh"
. "$repo/fancyss/scripts/ss_dns_smartdns.sh"
sed -n '/^fss_sync_node_direct_runtime() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh" > "$tmp/sut.sh"
sed -n '/^fss_node_direct_cache_differs_from_runtime() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh" >> "$tmp/sut.sh"
sed -n '/^refresh_node_direct_domain_file() {/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
sed -n '/^refresh_node_direct_dns() {/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
sed -n '/^wt_ensure_node_direct_dns_ready() {/,/^}/p' "$repo/fancyss/scripts/ss_webtest.sh" \
	| sed 's|sh /koolshare/ss/ssconfig.sh refresh_node_direct_dns|refresh_node_direct_dns|g' >> "$tmp/sut.sh"
sed -n '/^parse_dns_addr_port(){/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
sed -n '/^get_dns_selected_net(){/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
sed -n '/^get_dns_effective_net(){/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
sed -n '/^get_proxy_type(){/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
. "$tmp/sut.sh"

live_dir="$tmp/live"
conf_dir="$tmp/conf"
sc_dir="$tmp/sidecars"
mkdir -p "$live_dir" "$conf_dir" "$sc_dir"

FSS_AIRPORT_SPECIAL_INDEX_FILE="$conf_dir/airport_special.list"
FSS_NODE_DIRECT_CACHE_FILE="$tmp/node_direct_domains.txt"
FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE="$tmp/node_airport_domains.txt"
FSS_NODE_DIRECT_RUNTIME_DIR="$live_dir"
FSS_NODE_DIRECT_RUNTIME_FILE="$live_dir/ss_node_domains.txt"
FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="$live_dir/ss_node_domains_other.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="$live_dir/ss_node_domains_airport.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="$live_dir/ss_node_domains_airport_dns.txt"
FSS_NODE_DIRECT_RETRY_FILE="$tmp/.pending"
FSS_CHINADNS_SIDECAR_DIR="$sc_dir"

ss_basic_enable=1
ss_basic_dns_plan=1
ss_basic_dns_serverx=0
ss_basic_chng=3
ss_basic_chng_no_ipv6=0
ss_basic_node_ipv4_only=0
ss_basic_block_resov=0
INTERNET6=0
ISP_DNS1="223.5.5.5"

DNS_BOOTSTRAP_IP=""
STOP_CALLS=0
START_CALLS=0
SIDECAR_STARTS=0
LOG_FILE="$tmp/test.log"
: > "$LOG_FILE"

set_default() {
	eval "[ -n \"\${$1:-}\" ] || $1=\"\$2\""
}
proxy_core_supports_udp() { return 0; }
ipset() { return 0; }
__valid_ip46() {
	case "$1" in
	*:*) return 1 ;;
	[0-9]*.[0-9]*.[0-9]*.[0-9]*) return 0 ;;
	*) return 2 ;;
	esac
}
echo_date() { printf '%s\n' "$*" >> "$LOG_FILE"; }
dbus() {
	case "$1:$2" in
	get:ss_basic_enable) printf '%s\n' "${ss_basic_enable}" ;;
	get:ss_basic_dns_plan) printf '%s\n' "${ss_basic_dns_plan}" ;;
	*) : ;;
	esac
}
fss_dbus_set_if_diff() { :; }
fss_require_base_dns() { return 0; }
fss_require_dns_chinadns() { return 0; }
fss_require_dns_smartdns() { return 0; }
fss_refresh_node_direct_cache() { return 0; }
fss_detect_storage_schema() { printf '1\n'; }
fss_pick_node_tool() { return 1; }
fss_get_node_catalog_ts() { printf '1\n'; }
fss_get_current_node_airport_identity() { printf 'alpha\n'; }
fss_airport_special_conf_path() { printf '%s/%s.conf\n' "$conf_dir" "$1"; }
fss_is_domain_name() {
	case "$1" in
	*.*) printf '%s\n' "$1" ;;
	*) return 1 ;;
	esac
}
run() {
	if [ "$1" = "dnsclient" ]; then
		if [ -n "${DNS_BOOTSTRAP_IP}" ]; then
			printf '%s\n' "${DNS_BOOTSTRAP_IP}"
			return 0
		fi
		return 1
	fi
	"$@"
}
run_bg() {
	SIDECAR_STARTS=$((SIDECAR_STARTS + 1))
	printf '%s\n' "$*" >> "$tmp/sidecar_runs.log"
}
stop_dns_process() { STOP_CALLS=$((STOP_CALLS + 1)); }
restart_dnsmasq() { :; }
start_dns_x() { START_CALLS=$((START_CALLS + 1)); return 0; }
generate_runtime_hosts_file() { :; }

# Seed policy +.example.test with hostname-only DoH https://dns.example.net:8443/t/dns-query
printf 'alpha\n' > "$FSS_AIRPORT_SPECIAL_INDEX_FILE"
cat > "$conf_dir/alpha.conf" <<'EOF'
airport_label=Alpha
preferred_dns_plan=chinadns-ng
policy=+.example.test|https://dns.example.net:8443/t/dns-query
EOF
printf 'alpha\told.example.test\nlocal\tlocal.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
printf 'local.example.test\nold.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"
refresh_node_direct_domain_file

# === Case 1: Native path (<=12) bootstrap fails -> explicit non-zero error, 0 bytes written, old sidecar untouched ===
printf 'old-sidecar\n' > "$sc_dir/smartdns_airport_sidecar_1.conf"
: > "$tmp/out_fail.conf"
: > "$LOG_FILE"
DNS_BOOTSTRAP_IP=""
rc=0
chinadns_append_airport_groups "$tmp/out_fail.conf" "udp://223.5.5.5#53" || rc=$?
[ "$rc" -ne 0 ] || fail "Case 1 expected non-zero return on bootstrap failure"
[ ! -s "$tmp/out_fail.conf" ] || fail "Case 1 should not append broken group on failure"
grep -q 'Alpha' "$LOG_FILE" || fail "Case 1 missing airport label in diagnostic log"
grep -q 'alpha_p1' "$LOG_FILE" || fail "Case 1 missing target id in diagnostic log"
grep -qx 'old-sidecar' "$sc_dir/smartdns_airport_sidecar_1.conf" || fail "Case 1 deleted existing sidecar conf on failed bootstrap"

# === Case 2: Native path (<=12) bootstrap returns 192.0.2.10 -> succeeds & emits upstream ===
: > "$tmp/out_ok.conf"
DNS_BOOTSTRAP_IP="192.0.2.10"
chinadns_append_airport_groups "$tmp/out_ok.conf" "udp://223.5.5.5#53" || fail "Case 2 expected success with 192.0.2.10"
grep -Fq 'group airport_1' "$tmp/out_ok.conf" || fail "Case 2 missing group airport_1"
grep -Fq 'group-upstream https://dns.example.net@192.0.2.10#8443/t/dns-query' "$tmp/out_ok.conf" || fail "Case 2 missing bootstrapped DoH upstream"

# === Case 3: chinadns_generate_runtime_conf propagates failure and removes partial config ===
(
set +u
ss_basic_mode=7
ss_basic_chng_china_dns_1_chk=1
ss_basic_chng_china_net_1_typ=udp
ss_basic_chng_china_udp_1_opt=1
ss_basic_chng_trust_dns_1_chk=1
ss_basic_chng_trust_net_1_typ=tcp
ss_basic_chng_trust_tcp_1_opt=1
ss_basic_chng_repeat=0
CHNG_CACHE_ENABLE=0
CHNG_VERDICT_ENABLE=0
DNS_BOOTSTRAP_IP=""
rc=0
chinadns_generate_runtime_conf "$tmp/full_fail.conf" || rc=$?
[ "$rc" -ne 0 ] || fail "Case 3 chinadns_generate_runtime_conf did not propagate airport bootstrap failure"
[ ! -e "$tmp/full_fail.conf" ] || fail "Case 3 partial config file left behind on failure"

DNS_BOOTSTRAP_IP="192.0.2.10"
chinadns_generate_runtime_conf "$tmp/full_ok.conf" || fail "Case 3 chinadns_generate_runtime_conf failed with valid IP"
grep -Fq 'group-upstream https://dns.example.net@192.0.2.10#8443/t/dns-query' "$tmp/full_ok.conf" || fail "Case 3 generated config missing airport upstream"

# B18: exercise the full generator, including its real FDNS_LINE, with a
# separately built, opt-in resolver. Substitute only the staged binary path.
if [ -n "${CHNG_TEST_EXE:-}" ]; then
	[ -x "$CHNG_TEST_EXE" ] || fail "missing B18 core"
	sed "s|/koolshare/bin/chinadns-ng|$CHNG_TEST_EXE|g" "$repo/fancyss/scripts/ss_dns_chinadns.sh" >"$tmp/b18.sh"
	. "$tmp/b18.sh"
	od="$tmp/od"
	mkdir "$od"
	printf '%s\n' '{"ok":true,"sets":[{"name":"shunt_od_dyn"},{"name":"shunt_od_dyn6"}],"filterOnDemandAAAA":false}' >"$od/receipt.json"
	echo od.test >"$od/shunt_ondemand_domains.txt"
	echo only.test >"$od/shunt_ondemand_full.txt"
	INTERNET6=1
	ss_basic_node_ipv4_only=1
	ss_basic_chng_ipv6_drop_proxy=1
	ss_basic_chng_ipv6_drop_direc=0
	ipv6_proxy_enabled() { [ "$v6" = 1 ]; }
	for v6 in 0 1; do
		for ss_basic_dns_serverx in 0 1; do
			conf="$tmp/full-od-$v6-$ss_basic_dns_serverx.conf"
			chinadns_generate_runtime_conf "$conf" "$od" || fail "B18 config generation"
			awk '$1=="group" {tag=$2} $1=="group-upstream" {u[tag]=$2}
				END{exit !(u["black"]!="" && u["black"]==u["ondemand"] && u["black"]!="trust")}' "$conf" ||
				fail "wrong ondemand FDNS_LINE"
			grep -Fq 'group-upstream https://dns.example.net@192.0.2.10#8443/t/dns-query' "$conf" || fail "lost airport bootstrap"
			grep -q '^no-ipv6 .*tag:airport_1' "$conf" || fail "lost airport AAAA exception"
			port=7913
			[ "$ss_basic_dns_serverx" = 0 ] || port=53
			grep -qx "bind-port $port" "$conf" || fail "wrong DNS port"
			if [ "$v6" = 0 ]; then
				grep -qx 'group-ipset shunt_od_dyn' "$conf" && grep -qx 'no-ipv6 tag:ondemand' "$conf" ||
					fail "stale IPv6 capability should not override effective DNS policy"
			else
				grep -qx 'group-ipset shunt_od_dyn,shunt_od_dyn6' "$conf" || fail "missing IPv6 set"
				! grep -q '^no-ipv6 .*tag:ondemand' "$conf" || fail "unexpected AAAA filter"
			fi
		done
	done
	echo 'PASS: B18 real configuration generation (4/4)'
	if "$CHNG_TEST_EXE" -h 2>&1 | grep -q 'group-ipset-also'; then
		. "$repo/fancyss/scripts/ss_dns_joint.sh"
		sed "s|/tmp/|$tmp/|g" "$tmp/b18.sh" >"$tmp/b20.sh"
		. "$tmp/b20.sh"
		echo 'domain:reg.test' >"$od/regular.tokens"
		echo same.test >>"$od/shunt_ondemand_domains.txt"
		echo same.test >"$tmp/gfwlist.txt"
		echo home.test >"$tmp/chnlist.txt"
		echo white.test >"$tmp/white_list.txt"
		for ss_basic_chng in 1 2 3; do
			for v6 in 0 1; do
				conf="$tmp/full20-$ss_basic_chng-$v6"
				chinadns_generate_runtime_conf "$conf" "$od" || fail "B20 config generation"
				grep -qx 'group-ipset-also gfw' "$conf" || fail "missing second writer"
				grep -qx 'group joint' "$conf" || fail "joint group absent"
				[ -n "$(chinadns_joint_cache_suffix "$conf")" ] || fail "missing joint cache key"
				if [ "$v6" = 0 ]; then
					grep -qx 'no-ipv6 tag:joint' "$conf" || fail "joint IPv4 filtering"
				else
					! grep -qx 'no-ipv6 tag:joint' "$conf" || fail "joint IPv6 filtering"
				fi
			done
		done
		echo 'PASS B20 ChinaDNS-NG production config (6/6)'
	fi
fi
)

# === Case 4: Hot refresh (refresh_node_direct_dns + wt_ensure_node_direct_dns_ready) preserves old group & retries ===
rm -f "$live_dir"/ss_node_domains* "$live_dir"/.fss_airport_dns_runtime.stamp "$FSS_NODE_DIRECT_RETRY_FILE"
DNS_BOOTSTRAP_IP="192.0.2.10"
wt_ensure_node_direct_dns_ready || fail "Case 4 initial refresh failed"
[ "$START_CALLS" = "1" ] || fail "Case 4 expected initial start_dns_x"
grep -qx 'old.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "Case 4 initial live bucket missing old.example.test"

# Update domain to new.example.test and break bootstrap
printf 'alpha\tnew.example.test\nlocal\tlocal.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
printf 'local.example.test\nnew.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"
DNS_BOOTSTRAP_IP=""
rc=0
wt_ensure_node_direct_dns_ready || rc=$?
[ "$rc" -ne 0 ] || fail "Case 4 expected hot refresh to fail when ChinaDNS-NG bootstrap fails"
[ "$STOP_CALLS" = "1" ] || fail "Case 4 failed bootstrap stopped running chinadns-ng"
[ "$START_CALLS" = "1" ] || fail "Case 4 failed bootstrap called start_dns_x"
grep -qx 'old.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "Case 4 live bucket was overwritten on ChinaDNS-NG bootstrap failure"
[ -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "Case 4 retry marker missing after ChinaDNS-NG bootstrap failure"

# Recover bootstrap -> next wt_ensure_node_direct_dns_ready retries automatically without node edit
DNS_BOOTSTRAP_IP="192.0.2.10"
wt_ensure_node_direct_dns_ready || fail "Case 4 recovery refresh failed"
[ "$START_CALLS" = "2" ] || fail "Case 4 expected recovery start_dns_x"
[ ! -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "Case 4 retry marker not cleared after recovery"
grep -qx 'new.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "Case 4 live bucket not updated after recovery"

# === Case 5: >12 groups unified sidecar path rejects unbootstrapped group and succeeds when bootstrapped ===
: > "$FSS_AIRPORT_SPECIAL_INDEX_FILE"
: > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
: > "$FSS_NODE_DIRECT_CACHE_FILE"
i=1
while [ "$i" -le 13 ]; do
	printf 'ap%d\n' "$i" >> "$FSS_AIRPORT_SPECIAL_INDEX_FILE"
	cat > "$conf_dir/ap${i}.conf" <<EOF
airport_label=AP${i}
preferred_dns_plan=chinadns-ng
https://dns${i}.example.net:8443/dns-query
EOF
	printf 'ap%d\tnode%d.example.test\n' "$i" "$i" >> "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
	printf 'node%d.example.test\n' "$i" >> "$FSS_NODE_DIRECT_CACHE_FILE"
	i=$((i + 1))
done
refresh_node_direct_domain_file

: > "$tmp/out_gt12_fail.conf"
SIDECAR_STARTS=0
DNS_BOOTSTRAP_IP=""
rc=0
chinadns_append_airport_groups "$tmp/out_gt12_fail.conf" "udp://223.5.5.5#53" || rc=$?
[ "$rc" -ne 0 ] || fail "Case 5 (>12) expected failure when bootstrap fails"
[ "$SIDECAR_STARTS" = "0" ] || fail "Case 5 (>12) started sidecar despite bootstrap failure"
[ ! -s "$tmp/out_gt12_fail.conf" ] || fail "Case 5 (>12) appended output despite failure"

: > "$tmp/out_gt12_ok.conf"
DNS_BOOTSTRAP_IP="192.0.2.10"
chinadns_append_airport_groups "$tmp/out_gt12_ok.conf" "udp://223.5.5.5#53" || fail "Case 5 (>12) expected success with 192.0.2.10"
[ "$SIDECAR_STARTS" = "1" ] || fail "Case 5 (>12) expected 1 unified sidecar launch"
grep -Fq 'group airport_1' "$tmp/out_gt12_ok.conf" || fail "Case 5 (>12) missing group airport_1"
grep -Fq -- '-host-ip 192.0.2.10' "$sc_dir/smartdns_airport_sidecar_all.conf" || fail "Case 5 (>12) sidecar conf missing -host-ip"

# === Case 6: Bootstrap resolution cache deduplicates within a call AND across refresh_node_direct_dns precheck->start_dns_x ===
DNSCLIENT_LOG="$tmp/dnsclient_calls.log"
: > "$DNSCLIENT_LOG"
run() {
	if [ "$1" = "dnsclient" ]; then
		printf '%s\n' "$*" >> "$DNSCLIENT_LOG"
		if [ -n "${DNS_BOOTSTRAP_IP}" ]; then
			printf '%s\n' "${DNS_BOOTSTRAP_IP}"
			return 0
		fi
		return 1
	fi
	"$@"
}

printf 'alpha\n' > "$FSS_AIRPORT_SPECIAL_INDEX_FILE"
cat > "$conf_dir/alpha.conf" <<'EOF'
airport_label=Alpha
preferred_dns_plan=chinadns-ng
policy=+.a.example.test|https://dns.shared.example.net:8443/dns-query
policy=+.b.example.test|https://dns.shared.example.net:8443/dns-query
policy=+.c.example.test|tls://dns.shared.example.net:853
EOF
printf 'alpha\tn1.a.example.test\nalpha\tn2.b.example.test\nalpha\tn3.c.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
printf 'n1.a.example.test\nn2.b.example.test\nn3.c.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"
refresh_node_direct_domain_file

# 6a: Standalone chinadns_append_airport_groups with 3 policies sharing dns.shared.example.net -> 1 dnsclient call
: > "$DNSCLIENT_LOG"
: > "$tmp/out_dedup.conf"
DNS_BOOTSTRAP_IP="192.0.2.55"
chinadns_append_airport_groups "$tmp/out_dedup.conf" "udp://223.5.5.5#53" || fail "Case 6a expected success"
calls_6a=$(wc -l < "$DNSCLIENT_LOG" | tr -d ' ')
[ "$calls_6a" = "1" ] || fail "Case 6a expected 1 dnsclient call across 3 shared-host policies, got $calls_6a"
grep -Fq 'https://dns.shared.example.net@192.0.2.55#8443/dns-query' "$tmp/out_dedup.conf" || fail "Case 6a missing DoH upstream"
grep -Fq 'tls://dns.shared.example.net@192.0.2.55#853' "$tmp/out_dedup.conf" || fail "Case 6a missing DoT upstream"

# 6b: refresh_node_direct_dns precheck -> start_dns_x -> chinadns_append_airport_groups reuses precheck cache (1 call total)
: > "$DNSCLIENT_LOG"
OUT_REFRESH="$tmp/out_refresh.conf"
: > "$OUT_REFRESH"
start_dns_x() {
	START_CALLS=$((START_CALLS + 1))
	chinadns_append_airport_groups "$OUT_REFRESH" "udp://223.5.5.5#53"
}
DNS_BOOTSTRAP_IP="192.0.2.66"
refresh_node_direct_dns || fail "Case 6b refresh_node_direct_dns failed"
calls_6b=$(wc -l < "$DNSCLIENT_LOG" | tr -d ' ')
[ "$calls_6b" = "1" ] || fail "Case 6b expected 1 total dnsclient call across precheck+start_dns_x, got $calls_6b"
grep -Fq 'https://dns.shared.example.net@192.0.2.66#8443/dns-query' "$OUT_REFRESH" || fail "Case 6b missing cached IP in start_dns_x output"
if ls "$live_dir"/.fss_chng_ap_resolve.* >/dev/null 2>&1; then
	fail "Case 6b leaked temporary resolve cache file in $live_dir"
fi

# 6c: Next refresh_node_direct_dns does NOT reuse stale IP from previous run
: > "$DNSCLIENT_LOG"
OUT_REFRESH="$tmp/out_refresh2.conf"
: > "$OUT_REFRESH"
DNS_BOOTSTRAP_IP="192.0.2.77"
refresh_node_direct_dns || fail "Case 6c second refresh_node_direct_dns failed"
calls_6c=$(wc -l < "$DNSCLIENT_LOG" | tr -d ' ')
[ "$calls_6c" = "1" ] || fail "Case 6c expected fresh 1 dnsclient call on next refresh, got $calls_6c"
grep -Fq 'https://dns.shared.example.net@192.0.2.77#8443/dns-query' "$OUT_REFRESH" || fail "Case 6c reused stale IP instead of 192.0.2.77"

echo "PASS: B11 ChinaDNS-NG airport upstream bootstrap error handling + resolve cache (6/6 cases)"
