#!/bin/sh
# Regression test for B1: strict RFC 4291 IPv6/CIDR validation unified across UI,
# ss_base.sh, ss_node_shunt.sh, and atomic black_list6 staging/swap in hot_sync_dns.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
BASE_SH="$REPO_ROOT/fancyss/scripts/ss_base.sh"
SHUNT_SH="$REPO_ROOT/fancyss/scripts/ss_node_shunt.sh"
HOT_SH="$REPO_ROOT/fancyss/scripts/ss_shunt_hot_reload.sh"
ASP="$REPO_ROOT/fancyss/webs/Module_shadowsocks.asp"

for f in "$BASE_SH" "$SHUNT_SH" "$HOT_SH"; do
	sh -n "$f"
	if command -v busybox >/dev/null 2>&1; then
		busybox sh -n "$f"
	fi
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Extract ss_base.sh filter + emitter
awk '
	/^fss_filter_ip_cidr_entries\(\)/ { on = 1 }
	/^fss_blacklist_ipv4_entries\(\)/ { on = 0 }
	on { print }
' "$BASE_SH" > "$TMP/base_ip.sh"

# Extract ss_node_shunt.sh IP parser
awk '
	/^fss_shunt_parse_wblist_ips\(\)/ { on = 1 }
	/^fss_shunt_emit_internal_policy_route_rules\(\)/ { on = 0 }
	on { print }
' "$SHUNT_SH" > "$TMP/shunt_ip.sh"
[ -s "$TMP/shunt_ip.sh" ] || fail "failed to extract fss_shunt_parse_wblist_ips"

# Extract hot_sync_dns from ss_shunt_hot_reload.sh
awk '
	/^hot_sync_dns\(\)/ { on = 1 }
	/^hot_proc_start_time\(\)/ { on = 0 }
	on { print }
' "$HOT_SH" > "$TMP/hot_sync.sh"

SAMPLE='2001:db8:1
12345::1
::1/0
0.0.0.0/0
1:2:3:4:5:6:7::8
2001:db8::192.0.2.1:1
2001:db8:192.0.2.1::1
01.2.3.4
example.com
2001:db8::10
[2001:db8::9]/64
::ffff:192.0.2.1
1:2:3:4:5:6:192.0.2.1
1.2.3.4/24
8.8.8.8'

# 1. Verify ss_base.sh filter & emitter
(
	# shellcheck source=/dev/null
	. "$TMP/base_ip.sh"
	got_v6="$(printf '%s\n' "$SAMPLE" | fss_filter_ip_cidr_entries 6)"
	want_v6="$(printf '%s\n' '2001:db8::10' '2001:db8::9/64' '::ffff:192.0.2.1' '1:2:3:4:5:6:192.0.2.1')"
	[ "$got_v6" = "$want_v6" ] || fail "base v6 mismatch: got=[$got_v6] want=[$want_v6]"

	got_v4="$(printf '%s\n' "$SAMPLE" | fss_filter_ip_cidr_entries 4)"
	want_v4="$(printf '%s\n' '1.2.3.4/24' '8.8.8.8')"
	[ "$got_v4" = "$want_v4" ] || fail "base v4 mismatch: got=[$got_v4] want=[$want_v4]"

	got_emit="$(printf '%s\n' "$SAMPLE" | fss_emit_ipset_add_lines black_list black_list6 1)"
	want_emit="$(printf '%s\n' \
		'add black_list6 2001:db8::10' \
		'add black_list6 2001:db8::9/64' \
		'add black_list6 ::ffff:192.0.2.1' \
		'add black_list6 1:2:3:4:5:6:192.0.2.1' \
		'add black_list 1.2.3.4/24' \
		'add black_list 8.8.8.8')"
	[ "$got_emit" = "$want_emit" ] || fail "emit mismatch: got=[$got_emit] want=[$want_emit]"
)

# 2. Verify ss_node_shunt.sh IP parser matches exact same accepted set
(
	fss_shunt_decode_b64_text() { printf '%s\n' "$SAMPLE"; }
	# shellcheck source=/dev/null
	. "$TMP/shunt_ip.sh"
	got_shunt="$(fss_shunt_parse_wblist_ips dummy)"
	want_shunt="$(printf '%s\n' '2001:db8::10' '2001:db8::9/64' '::ffff:192.0.2.1' '1:2:3:4:5:6:192.0.2.1' '1.2.3.4/24' '8.8.8.8')"
	[ "$got_shunt" = "$want_shunt" ] || fail "shunt ip mismatch: got=[$got_shunt] want=[$want_shunt]"
)

# 3. Verify frontend UI validator matches exact same accepted/rejected matrix
node - "$ASP" <<'NODE'
const assert = require("assert");
const fs = require("fs");
const vm = require("vm");
const asp = fs.readFileSync(process.argv[2], "utf8");
function extract(re) {
	const m = re.exec(asp);
	if (!m) throw new Error("Missing " + re);
	let d = 0, seen = false, s = null, esc = false;
	for (let i = m.index; i < asp.length; i++) {
		const c = asp[i];
		if (s) { if (esc) esc = false; else if (c === "\\") esc = true; else if (c === s) s = null; continue; }
		if (c === "'" || c === '"' || c === "`") { s = c; continue; }
		if (c === "{") { d++; seen = true; } else if (c === "}") { d--; if (seen && d === 0) return asp.slice(m.index, i + 1); }
	}
	throw new Error("Unterminated " + re);
}
const ctx = { $: { trim: s => String(s || "").trim() } };
vm.runInNewContext([
	extract(/function fss_is_valid_ipv4_addr\s*\(/),
	extract(/function fss_is_valid_ipv6_addr\s*\(/),
	extract(/function fss_is_valid_wblist_domain\s*\(/),
	extract(/function fss_validate_wblist_ip_line\s*\(/),
].join("\n"), ctx);

for (const bad of ["2001:db8:1", "12345::1", "::1/0", "0.0.0.0/0", "1:2:3:4:5:6:7::8", "2001:db8::192.0.2.1:1", "2001:db8:192.0.2.1::1", "01.2.3.4", "example.com"]) {
	assert.strictEqual(ctx.fss_validate_wblist_ip_line(bad).ok, false, "UI should reject " + bad);
}
for (const good of ["2001:db8::10", "[2001:db8::9]/64", "::ffff:192.0.2.1", "1:2:3:4:5:6:192.0.2.1", "1.2.3.4/24", "8.8.8.8"]) {
	assert.strictEqual(ctx.fss_validate_wblist_ip_line(good).ok, true, "UI should accept " + good);
}
NODE

# 4. Verify hot_sync_dns builds candidate black_list6 set atomically:
#    if ipset -! -R fails on black_list6, MUST return 1, keep old black_list6 untouched,
#    NOT kill DNS, and preserve dns.pending!
(
	HOT_STATE_DIR="$TMP/hstate"
	FSS_SHUNT_RUNTIME_PROXY_FILE="$TMP/proxy.dom"
	ss_basic_dns_plan=1
	mkdir -p "$HOT_STATE_DIR" "$TMP/sets"
	printf '2001:db8::old\n' > "$TMP/sets/black_list6"
	printf '1.1.1.1\n' > "$TMP/sets/black_list"
	printf 'bind-port 7913\n' > "$TMP/chinadns_ng.conf"
	printf 'old.example\n' > "$TMP/black_list.txt"
	: > "$TMP/dns.killed"
	touch "$HOT_STATE_DIR/dns.pending"

	sed \
		-e "s|/tmp/chinadns_ng.conf|$TMP/chinadns_ng.conf|g" \
		-e "s|/tmp/black_list.txt|$TMP/black_list.txt|g" \
		-e "s|/tmp/fss_hot_bl_|$TMP/fss_hot_bl_|g" \
		-e "s|/tmp/fss_hot_bl6_|$TMP/fss_hot_bl6_|g" \
		"$TMP/hot_sync.sh" > "$TMP/hot_sync_sandbox.sh"

	apply_progress() { :; }
	hot_log() { :; }
	hot_resolver_pids() { echo 99999; }
	fss_write_black_domains() { printf 'new.example\n'; }
	fss_blacklist_ipv4_entries() { printf '8.8.8.8\n'; }
	fss_blacklist_ipv6_entries() { printf 'BAD_LINE\n2001:db8::good\n'; }
	kill() { echo "KILLED:$*" >> "$TMP/dns.killed"; }
	ipset() {
		case "$1" in
		create) : > "$TMP/sets/$2"; return 0 ;;
		destroy) rm -f "$TMP/sets/$2"; return 0 ;;
		list) [ -f "$TMP/sets/$3" ] ;;
		swap)
			mv "$TMP/sets/$2" "$TMP/sets/$2.swp"
			mv "$TMP/sets/$3" "$TMP/sets/$2"
			mv "$TMP/sets/$2.swp" "$TMP/sets/$3"
			return 0 ;;
		flush) : > "$TMP/sets/$2"; return 0 ;;
		-!)
			# Simulate ipset -! -R failing on BAD_LINE
			if grep -q "BAD_LINE"; then return 1; fi
			return 0 ;;
		esac
	}

	# shellcheck source=/dev/null
	. "$TMP/hot_sync_sandbox.sh"
	rc=0
	hot_sync_dns || rc=$?
	[ "$rc" != "0" ] || fail "hot_sync_dns returned 0 despite ipset -! -R failure on black_list6"
	grep -Fxq "2001:db8::old" "$TMP/sets/black_list6" || fail "old black_list6 was clobbered on failure"
	[ ! -s "$TMP/dns.killed" ] || fail "DNS was killed before candidate black_list6 validation succeeded"
	[ -f "$HOT_STATE_DIR/dns.pending" ] || fail "dns.pending was cleared despite failure"
)

echo "wblist-ipv6-strict.sh passed all B1 unified validation & atomic black_list6 checks."
