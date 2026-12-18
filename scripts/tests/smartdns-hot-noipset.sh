#!/bin/sh
# Regression test for B10: SmartDNS shunt hot-reload (hot_sync_dns) must update
# derived smartdns_chnlist_noipset.txt, its stamp, and the conditional lines in
# smartdns_fancyss.conf identically to full smartdns_generate_runtime_conf rebuild
# (covering non-empty -> empty, empty -> non-empty, stale repair, and staging failure).
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
	printf 'FAIL: %s\n' "$1" >&2
	exit 1
}

dns_dir="$tmp/dns"
state_dir="$tmp/state"
bin_dir="$tmp/bin"
mkdir -p "$dns_dir" "$state_dir" "$bin_dir"

# Fake smartdns binary: records launches and stays alive until killed
cat > "$bin_dir/smartdns" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$tmp/smartdns_launches.log"
sleep 30 &
wait
EOF
chmod +x "$bin_dir/smartdns"

# Extract real production functions we need (no weakened mocks of the SUT)
sed -n '/^fss_write_black_domains() {/,/^}/p' "$repo/fancyss/scripts/ss_base.sh" > "$tmp/sut.sh"
. "$repo/fancyss/scripts/ss_dns_smartdns.sh"
sed -n '/^hot_resolver_pids() {/,/^}/p' "$repo/fancyss/scripts/ss_shunt_hot_reload.sh" >> "$tmp/sut.sh"
sed -n '/^hot_sync_dns() (/,/^)/p' "$repo/fancyss/scripts/ss_shunt_hot_reload.sh" >> "$tmp/sut.sh"
. "$tmp/sut.sh"

# Build a cold-config reference generator directly from real smartdns_generate_runtime_conf
# pointing /tmp -> $dns_dir so we can diff hot vs cold byte-for-byte in isolation.
sed -n '/^smartdns_generate_runtime_conf() {/,/^}/p' "$repo/fancyss/scripts/ss_dns_smartdns.sh" \
	| sed "s|/tmp/|${dns_dir}/|g" > "$tmp/cold_gen.sh"
. "$tmp/cold_gen.sh"

# Runtime environment & stubs for non-SUT dependencies
FSS_DNS_TMP_DIR="$dns_dir"
FSS_HOT_BIN_DIR="$bin_dir"
FSS_SHUNT_RUNTIME_PROXY_FILE="$dns_dir/ss_shunt_proxy.txt"
HOT_STATE_DIR="$state_dir"
ss_basic_dns_plan=2
ss_basic_dns_serverx=0
ss_basic_proxy_newb=0
ss_wan_black_domain=""
ss_basic_block_resov=0
AIRPORT_DNS_ACTIVE=0
SMRT_CACHE_ENABLE=1
SMRT_CACHE_SIZE=4096
SMRT_CACHE_PERSIST=1
SMRT_SERVE_EXPIRED=1
SMRT_PREFETCH=1

dbus() { :; }
apply_progress() { :; }
hot_log() { printf '%s\n' "$*" >> "$tmp/hot.log"; }
get_runtime_proxy_mode() { printf '7\n'; }
generate_runtime_hosts_file() { :; }
fss_airport_special_iter_active_tsv() { :; }
fss_airport_runtime_iter_targets_tsv() { :; }
smartdns_write_nocache_domains() { : > "$1"; }
smartdns_append_ipv6_policy() { echo "force-AAAA-SOA yes" >> "$1"; }
smartdns_append_cache_options() { echo "cache-file $3" >> "$1"; }
smartdns_append_group_servers() { echo "server 223.5.5.5 -group $3" >> "$1"; }
fss_blacklist_ipv4_entries() { printf '198.51.100.1\n'; }
fss_blacklist_ipv6_entries() { printf '2001:db8::1\n'; }
ipset() {
	printf '%s\n' "$*" >> "$tmp/ipset.log"
	return 0
}
run_bg() {
	"$@" >/dev/null 2>&1 &
}
pidof() {
	case "$1" in
	smartdns)
		[ -r "$tmp/live_smartdns.pid" ] && cat "$tmp/live_smartdns.pid" || true
		;;
	*) true ;;
	esac
}
hot_resolver_pids() {
	if [ "$1" = "smartdns" ] && [ -r "$tmp/live_smartdns.pid" ]; then
		p=$(cat "$tmp/live_smartdns.pid")
		if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
			printf '%s\n' "$p"
		fi
	fi
}
fss_listener_owners() {
	# Record new fake smartdns pid when started via run_bg
	printf '12345\n'
	return 0
}

# Start a dummy sleep process to stand in for running smartdns
start_dummy_smartdns() {
	sleep 60 &
	echo "$!" > "$tmp/live_smartdns.pid"
}
cleanup_dummy() {
	if [ -r "$tmp/live_smartdns.pid" ]; then
		kill "$(cat "$tmp/live_smartdns.pid")" 2>/dev/null || true
		rm -f "$tmp/live_smartdns.pid"
	fi
}
trap 'cleanup_dummy; rm -rf "$tmp"' EXIT

# Seed domain sets: example.com is proxy parent, dl.example.com is chnlist subdomain
printf 'dl.example.com\n' > "$dns_dir/chnlist.txt"
: > "$dns_dir/gfwlist.txt"
: > "$dns_dir/rotlist.txt"
: > "$dns_dir/white_list.txt"
printf 'example.com\n' > "$FSS_SHUNT_RUNTIME_PROXY_FILE"
fss_write_black_domains "$FSS_SHUNT_RUNTIME_PROXY_FILE" > "$dns_dir/black_list.txt"

# Initial cold build: chnlist_noipset MUST contain dl.example.com and conf MUST reference it
smartdns_generate_runtime_conf "$dns_dir/smartdns_fancyss.conf" 1 ""
grep -qx 'dl.example.com' "$dns_dir/smartdns_chnlist_noipset.txt" || fail "initial cold build missing dl.example.com in chnlist_noipset"
grep -Fqx "domain-set -name chnlist_noipset -file $dns_dir/smartdns_chnlist_noipset.txt" "$dns_dir/smartdns_fancyss.conf" || fail "initial cold conf missing chnlist_noipset domain-set"
grep -Fqx "domain-rules /domain-set:chnlist_noipset/ -p #4:-,#6:-" "$dns_dir/smartdns_fancyss.conf" || fail "initial cold conf missing chnlist_noipset domain-rules"
touch "$dns_dir/smartdns_1.cache"
start_dummy_smartdns

# === Case 1: Non-empty -> Empty (add dl.example.com to explicit shunt proxy) ===
printf 'example.com\ndl.example.com\n' > "$FSS_SHUNT_RUNTIME_PROXY_FILE"
hot_sync_dns || fail "Case 1 hot_sync_dns failed"

grep -qx 'dl.example.com' "$dns_dir/black_list.txt" || fail "Case 1 black_list.txt missing dl.example.com"
[ ! -s "$dns_dir/smartdns_chnlist_noipset.txt" ] || fail "Case 1 chnlist_noipset should be empty, got: $(cat "$dns_dir/smartdns_chnlist_noipset.txt")"
if grep -q 'chnlist_noipset' "$dns_dir/smartdns_fancyss.conf"; then
	fail "Case 1 smartdns_fancyss.conf still references empty chnlist_noipset"
fi
expected_sig=$(smartdns_chnlist_noipset_sig "$FSS_SHUNT_RUNTIME_PROXY_FILE")
actual_sig=$(cat "$dns_dir/.fss_smartdns_noipset.stamp")
[ "$actual_sig" = "$expected_sig" ] || fail "Case 1 stamp mismatch ($actual_sig vs $expected_sig)"

# Compare hot-updated conf against fresh cold rebuild
cp "$dns_dir/smartdns_fancyss.conf" "$tmp/hot_case1.conf"
smartdns_generate_runtime_conf "$tmp/cold_case1.conf" 1 ""
diff -u "$tmp/cold_case1.conf" "$tmp/hot_case1.conf" || fail "Case 1 hot conf differs from cold rebuild"

# === Case 2: Empty -> Non-empty (remove dl.example.com from explicit shunt proxy) ===
touch "$dns_dir/smartdns_1.cache"
start_dummy_smartdns
printf 'example.com\n' > "$FSS_SHUNT_RUNTIME_PROXY_FILE"
hot_sync_dns || fail "Case 2 hot_sync_dns failed"

if grep -qx 'dl.example.com' "$dns_dir/black_list.txt"; then
	fail "Case 2 black_list.txt still has dl.example.com"
fi
grep -qx 'dl.example.com' "$dns_dir/smartdns_chnlist_noipset.txt" || fail "Case 2 chnlist_noipset did not restore dl.example.com"
grep -Fqx "domain-set -name chnlist_noipset -file $dns_dir/smartdns_chnlist_noipset.txt" "$dns_dir/smartdns_fancyss.conf" || fail "Case 2 smartdns_fancyss.conf missing chnlist_noipset domain-set"
grep -Fqx "domain-rules /domain-set:chnlist_noipset/ -p #4:-,#6:-" "$dns_dir/smartdns_fancyss.conf" || fail "Case 2 smartdns_fancyss.conf missing chnlist_noipset domain-rules"
expected_sig=$(smartdns_chnlist_noipset_sig "$FSS_SHUNT_RUNTIME_PROXY_FILE")
actual_sig=$(cat "$dns_dir/.fss_smartdns_noipset.stamp")
[ "$actual_sig" = "$expected_sig" ] || fail "Case 2 stamp mismatch ($actual_sig vs $expected_sig)"

cp "$dns_dir/smartdns_fancyss.conf" "$tmp/hot_case2.conf"
smartdns_generate_runtime_conf "$tmp/cold_case2.conf" 1 ""
diff -u "$tmp/cold_case2.conf" "$tmp/hot_case2.conf" || fail "Case 2 hot conf differs from cold rebuild"

# === Case 3: Stale chnlist_noipset repair even when black_list.txt matches ===
touch "$dns_dir/smartdns_1.cache"
start_dummy_smartdns
: > "$dns_dir/smartdns_chnlist_noipset.txt"
printf 'stale_sig\n' > "$dns_dir/.fss_smartdns_noipset.stamp"
hot_sync_dns || fail "Case 3 stale repair hot_sync_dns failed"
grep -qx 'dl.example.com' "$dns_dir/smartdns_chnlist_noipset.txt" || fail "Case 3 stale chnlist_noipset was not repaired"
[ "$(cat "$dns_dir/.fss_smartdns_noipset.stamp")" = "$(smartdns_chnlist_noipset_sig "$FSS_SHUNT_RUNTIME_PROXY_FILE")" ] || fail "Case 3 stamp not repaired"

# === Case 4: Staging failure (missing shunt_proxy rule anchor) must NOT mutate live files or kill smartdns ===
touch "$dns_dir/smartdns_1.cache"
start_dummy_smartdns
live_pid=$(cat "$tmp/live_smartdns.pid")
grep -v '^domain-rules /domain-set:shunt_proxy/' "$dns_dir/smartdns_fancyss.conf" > "$tmp/broken.conf"
mv -f "$tmp/broken.conf" "$dns_dir/smartdns_fancyss.conf"
cp "$dns_dir/black_list.txt" "$tmp/orig_bl.txt"
cp "$dns_dir/smartdns_chnlist_noipset.txt" "$tmp/orig_noipset.txt"
printf 'example.com\nother.example.com\n' > "$FSS_SHUNT_RUNTIME_PROXY_FILE"
rc=0
hot_sync_dns || rc=$?
[ "$rc" -ne 0 ] || fail "Case 4 expected failure when conf lacks shunt_proxy rule anchor"
kill -0 "$live_pid" 2>/dev/null || fail "Case 4 staging failure killed live smartdns"
cmp -s "$tmp/orig_bl.txt" "$dns_dir/black_list.txt" || fail "Case 4 staging failure mutated black_list.txt"
cmp -s "$tmp/orig_noipset.txt" "$dns_dir/smartdns_chnlist_noipset.txt" || fail "Case 4 staging failure mutated chnlist_noipset"

# === Case 5: Fast-stamp mode (.fss_base_rules.stamp) parity, zero chnlist.txt hashing on fast path, and single-sig on change ===
printf 'example.com\n' > "$FSS_SHUNT_RUNTIME_PROXY_FILE"
printf 'gfw.example.test\n' > "$dns_dir/gfwlist.txt"
printf 'rot.example.test\n' > "$dns_dir/rotlist.txt"
printf 'aaa111:bbb222\n' > "$dns_dir/.fss_base_rules.stamp"
smartdns_generate_runtime_conf "$dns_dir/smartdns_fancyss.conf" 1 ""

# Parity between ss_common_util.sh and ss_dns_smartdns.sh definitions
sig_smartdns=$(smartdns_chnlist_noipset_sig "$FSS_SHUNT_RUNTIME_PROXY_FILE")
sig_common=$(
	FSS_DNS_TMP_DIR="$dns_dir"
	. "$repo/fancyss/scripts/ss_common_util.sh"
	smartdns_chnlist_noipset_sig "$FSS_SHUNT_RUNTIME_PROXY_FILE"
)
[ "$sig_smartdns" = "$sig_common" ] || fail "Case 5 ss_common_util.sh vs ss_dns_smartdns.sh sig mismatch ($sig_common vs $sig_smartdns)"
case "$sig_common" in
v2:aaa111:bbb222\|*) ;;
*) fail "Case 5 expected fast v2 base_rules stamp sig, got: $sig_common" ;;
esac

# Spy on md5sum invocations: no-change hot_sync_dns must NOT hash chnlist.txt or restart smartdns
touch "$dns_dir/smartdns_1.cache"
start_dummy_smartdns
live_pid=$(cat "$tmp/live_smartdns.pid")
MD5_LOG="$tmp/md5_calls.log"
: > "$MD5_LOG"
md5sum() {
	printf '%s\n' "$*" >> "$MD5_LOG"
	command md5sum "$@"
}
hot_sync_dns || fail "Case 5a no-change hot_sync_dns failed"
kill -0 "$live_pid" 2>/dev/null || fail "Case 5a no-change hot_sync_dns needlessly restarted smartdns"
if grep -q 'chnlist\.txt' "$MD5_LOG"; then
	fail "Case 5a fast-path hashed chnlist.txt despite .fss_base_rules.stamp: $(cat "$MD5_LOG")"
fi
[ "$(wc -l < "$MD5_LOG" | tr -d ' ')" = "1" ] || fail "Case 5a expected exactly 1 md5sum call on no-change fast path, got $(wc -l < "$MD5_LOG")"

# Domain change: must compute sig only ONCE (at commit), never hashing chnlist.txt
: > "$MD5_LOG"
printf 'example.com\ndl.example.com\n' > "$FSS_SHUNT_RUNTIME_PROXY_FILE"
hot_sync_dns || fail "Case 5b change hot_sync_dns failed"
if grep -q 'chnlist\.txt' "$MD5_LOG"; then
	fail "Case 5b change path hashed chnlist.txt despite .fss_base_rules.stamp"
fi
[ "$(wc -l < "$MD5_LOG" | tr -d ' ')" = "1" ] || fail "Case 5b expected exactly 1 md5sum call on change path (skip pre-check), got $(wc -l < "$MD5_LOG")"

# Base rules stamp update must invalidate stamp and trigger rebuild
touch "$dns_dir/smartdns_1.cache"
start_dummy_smartdns
printf 'ccc333:ddd444\n' > "$dns_dir/.fss_base_rules.stamp"
hot_sync_dns || fail "Case 5c base_rules stamp update hot_sync_dns failed"
case "$(cat "$dns_dir/.fss_smartdns_noipset.stamp")" in
v2:ccc333:ddd444\|*) ;;
*) fail "Case 5c stamp did not refresh after .fss_base_rules.stamp changed" ;;
esac
unset -f md5sum

echo "PASS: B10 SmartDNS hot-reload chnlist_noipset consistency + fast-stamp optimization (5/5 cases)"
