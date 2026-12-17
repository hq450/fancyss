#!/bin/sh
# Regression test for airport-specific DNS shared-domain conflict warning (backend + UI).
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
	printf 'FAIL: %s\n' "$1" >&2
	exit 1
}

. "$repo/fancyss/scripts/ss_common_util.sh"
. "$repo/fancyss/scripts/ss_base_dns.sh"
sed -n '/^fss_sync_node_direct_runtime() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh" > "$tmp/sut.sh"
sed -n '/^refresh_node_direct_domain_file() {/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
. "$tmp/sut.sh"

live_dir="$tmp/live"
conf_dir="$tmp/conf"
db_dir="$tmp/db"
mkdir -p "$live_dir" "$conf_dir" "$db_dir"

FSS_AIRPORT_SPECIAL_INDEX_FILE="$conf_dir/airport_special.list"
FSS_NODE_DIRECT_CACHE_FILE="$tmp/all_domains.txt"
FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE="$tmp/airport_domains.txt"
FSS_NODE_DIRECT_RUNTIME_DIR="$live_dir"
FSS_NODE_DIRECT_RUNTIME_FILE="$live_dir/ss_node_domains.txt"
FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="$live_dir/ss_node_domains_other.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="$live_dir/ss_node_domains_airport.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="$live_dir/ss_node_domains_airport_dns.txt"

LOG_FILE="$tmp/warn.log"
echo_date() { printf '%s\n' "$*" >> "$LOG_FILE"; }
dbus() {
	case "$1" in
	get) [ -f "$db_dir/$2" ] && cat "$db_dir/$2" || true ;;
	set) printf '%s' "${2#*=}" > "$db_dir/${2%%=*}" ;;
	remove) rm -f "$db_dir/$2" ;;
	esac
}
fss_require_base_dns() { return 0; }
fss_refresh_node_direct_cache() { return 0; }
fss_detect_storage_schema() { printf '1\n'; }
fss_pick_node_tool() { return 1; }
fss_get_node_catalog_ts() { printf '1\n'; }
fss_get_current_node_airport_identity() { printf 'alpha\n'; }
fss_airport_special_conf_path() { printf '%s/%s.conf\n' "$conf_dir" "$1"; }
fss_is_domain_name() { case "$1" in *.*) printf '%s\n' "$1" ;; *) return 1 ;; esac; }

# === Case 1: Two airports with different upstreams + local node all referencing shared.example.test ===
printf 'alpha\nbeta\n' > "$FSS_AIRPORT_SPECIAL_INDEX_FILE"
cat > "$conf_dir/alpha.conf" <<'EOF'
airport_label=Alpha
https://dns-a.example.test/dns-query
EOF
cat > "$conf_dir/beta.conf" <<'EOF'
airport_label=Beta
https://dns-b.example.test/dns-query
EOF
printf 'alpha\tshared.example.test\nalpha\tonly-a.example.test\nbeta\tshared.example.test\nlocal\tshared.example.test\nlocal\tonly-local.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
printf 'only-a.example.test\nonly-local.example.test\nshared.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"

refresh_node_direct_domain_file
: > "$LOG_FILE"
fss_report_airport_dns_domain_conflicts

grep -q 'shared.example.test' "$LOG_FILE" || fail "Case 1 log missing shared.example.test"
grep -q 'Alpha' "$LOG_FILE" || fail "Case 1 log missing Alpha"
grep -q 'Beta' "$LOG_FILE" || fail "Case 1 log missing Beta"
grep -q '普通直连' "$LOG_FILE" || fail "Case 1 log missing 普通直连"
[ -s "$db_dir/fss_data_airport_dns_conflicts" ] || fail "Case 1 DBus conflict key not written"
payload_b64=$(cat "$db_dir/fss_data_airport_dns_conflicts")
printf '%s' "$payload_b64" | base64 -d | jq -e '
	.count == 1
	and (.items | length == 1)
	and .items[0].domain == "shared.example.test"
	and (.items[0].sources | index("Alpha") != null)
	and (.items[0].sources | index("Beta") != null)
	and (.items[0].sources | index("普通直连") != null)
' >/dev/null || fail "Case 1 invalid JSON payload in fss_data_airport_dns_conflicts"

# === Case 2: Frontend UI renders banner from backend payload and hides when cleared ===
node - "$repo/fancyss/webs/Module_shadowsocks.asp" "$payload_b64" <<'EOF'
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");

const src = fs.readFileSync(process.argv[2], "utf8");
const b64 = process.argv[3];
function extractFn(name) {
	const start = src.indexOf(`function ${name}(`);
	assert(start !== -1, `Missing function ${name}`);
	let depth = 0, inBody = false;
	for (let i = start; i < src.length; i++) {
		if (src[i] === "{") { depth++; inBody = true; }
		else if (src[i] === "}") { depth--; if (inBody && depth === 0) return src.slice(start, i + 1); }
	}
	throw new Error(`Unterminated ${name}`);
}

let boxHtml = "", boxVisible = false;
const box = {
	length: 1,
	html(v) { boxHtml = v; return this; },
	show() { boxVisible = true; return this; },
	hide() { boxVisible = false; return this; },
	empty() { boxHtml = ""; return this; }
};
const ctx = {
	Base64: { decode: (s) => Buffer.from(s, "base64").toString("utf8") },
	htmlEscape: (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"),
	db_fss: { fss_data_airport_dns_conflicts: b64 },
	$: (sel) => (sel === "#airport_dns_conflict_notice" ? box : { length: 0 }),
};
vm.createContext(ctx);
for (const fn of ["get_airport_dns_conflicts_payload", "build_airport_dns_conflict_notice_html", "render_airport_dns_conflict_notice"]) {
	vm.runInContext(extractFn(fn), ctx);
}
assert(src.includes('id="airport_dns_conflict_notice"'), "Missing #airport_dns_conflict_notice DOM container");

ctx.render_airport_dns_conflict_notice();
assert.strictEqual(boxVisible, true, "Conflict banner should be visible");
assert(boxHtml.includes("shared.example.test"), "Banner missing domain");
assert(boxHtml.includes("Alpha") && boxHtml.includes("Beta") && boxHtml.includes("普通直连"), "Banner missing sources");

delete ctx.db_fss.fss_data_airport_dns_conflicts;
ctx.render_airport_dns_conflict_notice();
assert.strictEqual(boxVisible, false, "Banner should hide when conflict cleared");
assert.strictEqual(boxHtml, "", "Banner HTML should empty when cleared");
EOF

# === Case 3: Two airports with IDENTICAL upstreams and no local overlap -> NO conflict, DBus key cleared ===
cat > "$conf_dir/beta.conf" <<'EOF'
airport_label=Beta
https://dns-a.example.test/dns-query
EOF
printf 'alpha\tshared.example.test\nbeta\tshared.example.test\nlocal\tonly-local.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
printf 'only-local.example.test\nshared.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"
refresh_node_direct_domain_file
: > "$LOG_FILE"
fss_report_airport_dns_domain_conflicts
[ ! -s "$LOG_FILE" ] || fail "Case 3 false positive warning for identical upstreams: $(cat "$LOG_FILE")"
[ ! -e "$db_dir/fss_data_airport_dns_conflicts" ] || fail "Case 3 stale DBus conflict key not removed"

# === Case 4: One airport + local node sharing same domain -> conflict detected; clearing airport removes key ===
printf 'alpha\tshared.example.test\nlocal\tshared.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
printf 'shared.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"
refresh_node_direct_domain_file
: > "$LOG_FILE"
fss_report_airport_dns_domain_conflicts
grep -q 'shared.example.test' "$LOG_FILE" || fail "Case 4 missing airport+local conflict warning"
[ -s "$db_dir/fss_data_airport_dns_conflicts" ] || fail "Case 4 missing DBus conflict key"

: > "$FSS_AIRPORT_SPECIAL_INDEX_FILE"
refresh_node_direct_domain_file
fss_report_airport_dns_domain_conflicts
[ ! -e "$db_dir/fss_data_airport_dns_conflicts" ] || fail "Case 4 DBus conflict key not cleared when AIRPORT_DNS_ACTIVE=0"

echo "PASS: airport-dns-conflict-notice (backend + UI, 4/4 cases)"
