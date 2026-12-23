#!/bin/sh
# Regression test for C1: Runtime cfg_err ("点击单测可复验") must allow single-test
# re-verification in both frontend (test_latency_single) and backend (single_test_node),
# while static retired errors remain blocked in both places and batch test still skips runtime cfg_err.
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
	printf 'FAIL: %s\n' "$1" >&2
	exit 1
}

# 1. Frontend JS check via Node VM on real webs/src/runtime/{nodes,host}.js functions
node - "$repo/webs/src/runtime/nodes.js" "$repo/webs/src/runtime/host.js" <<'EOF'
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");

const nodesSrc = fs.readFileSync(process.argv[2], "utf8");
const hostSrc = fs.readFileSync(process.argv[3], "utf8");
function extractFn(src, name) {
	const m = new RegExp(`(?:export\\s+)?function ${name}\\(`).exec(src);
	assert(m, `Missing function ${name}`);
	let depth = 0, inBody = false, i = m.index;
	for (; i < src.length; i++) {
		const ch = src[i];
		if (ch === "{") { depth++; inBody = true; }
		else if (ch === "}") { depth--; if (inBody && depth === 0) return src.slice(m.index, i + 1).replace(/^export\s+/, ""); }
	}
	throw new Error(`Unterminated function ${name}`);
}

const mapObj = {
	"2": { err: "failed to load outbound", xver: "26.6.1", rev: 5 }
};
const calls = [];
const msgs = [];
const ctx = {
	Base64: {
		decode: (s) => Buffer.from(s, "base64").toString("utf8"),
		encode: (s) => Buffer.from(s, "utf8").toString("base64")
	},
	ALLOW_INSECURE_NOTICE: "allowInsecure removed",
	db_fss: {
		fss_data_xray_ver: "26.6.1",
		fss_data_cfg_err_map: Buffer.from(JSON.stringify(mapObj)).toString("base64")
	},
	confs: {
		"1": { node: "1", type: "4", name: "StaticBad" },
		"2": { node: "2", type: "4", name: "RuntimeErr" }
	},
	_cfgErrCacheRaw: null,
	_cfgErrCacheObj: {},
	get_node_storage_schema: () => 2,
	get_fss_raw_node: (id) => (id === "2" ? { _rev: 5 } : { _rev: 1 }),
	savedXrayMigration: (c) => (c.node === "1" ? "已移除 allowInsecure" : ""),
	is_latency_feature_enabled: () => true,
	is_pure_socks_node_conf: () => false,
	get_chain_broken_badge_info: () => null,
	cancel_schema2_postchange_jobs: () => {},
	batch_test_running: false,
	batch_stop_pending: false,
	schema2NodeDeleteInFlight: false,
	schema2NodeDeleteQueue: [],
	single_test_running: false,
	single_test_node: null,
	singleLatencyPollingNode: null,
	single_test_wait: {},
	write_webtest: () => {},
	notify_vue_nodes_sync: () => {},
	start_single_latency_ws: () => false,
	poll_single_latency_result: () => {},
	trimStr: (s) => String(s == null ? "" : s).trim(),
	fssUi: { msg: (m) => msgs.push(m) },
	w: { fssAdminControl: (id, params) => calls.push({ id, params }) },
	console
};
vm.createContext(ctx);
for (const [src, fn] of [
	[nodesSrc, "parse_cfg_err_map"],
	[nodesSrc, "translate_xray_cfg_err"],
	[nodesSrc, "get_static_node_cfg_err"],
	[hostSrc, "get_cfg_err_map"],
	[hostSrc, "get_node_cfg_err_info"],
	[hostSrc, "test_latency_single"]
]) {
	vm.runInContext(extractFn(src, fn), ctx);
}

const staticInfo = ctx.get_node_cfg_err_info("1", ctx.confs["1"]);
assert.strictEqual(staticInfo.isStatic, true);
assert(!staticInfo.tip.includes("点击单测可复验"), "Static tip should not promise single-test re-verify");

const rtInfo = ctx.get_node_cfg_err_info("2", ctx.confs["2"]);
assert.strictEqual(rtInfo.isStatic, false);
assert(rtInfo.tip.includes("点击单测可复验"), "Runtime tip should advertise single-test re-verify");

// Static error MUST be blocked by test_latency_single
ctx.test_latency_single("1");
assert.strictEqual(calls.length, 0, "Static cfg_err must not invoke fssAdminControl");
assert.strictEqual(msgs.length, 1, "Static cfg_err should show blocking toast");

// Runtime error MUST be allowed through for single-test re-verification
ctx.test_latency_single("2");
assert.strictEqual(calls.length, 1, "Runtime cfg_err must be allowed to re-verify via test-single");
assert.deepStrictEqual(Array.from(calls[0].params), ["test-single", "2"]);
console.log("PASS [frontend]: C1 static blocked, runtime cfg_err allowed for single-test re-verify");
EOF

# 2. Backend Shell check on real single_test_node in ss_webtest.sh
sed -n '/^single_test_node(){/,/^}/p' "$repo/fancyss/scripts/ss_webtest.sh" > "$tmp/single.sh"
(
. "$tmp/single.sh"

TMP2="$tmp/wt"
mkdir -p "$TMP2"
WT_SINGLE_LOCK="$tmp/single.lock"
WT_SINGLE_FINALIZED=0
MARKED_CFG_ERR=""
XRAY_GROUP_CALLED=""

detect_perf() { :; }
wt_single_exit_guard() { :; }
wt_init_reserved_ports() { :; }
wt_prepare_node_cache() { return 0; }
wt_preload_node_fields() { return 0; }
wt_ensure_node_direct_dns_ready() { return 0; }
wt_is_pure_socks_node() { return 1; }
wt_chain_broken_state() { return 1; }
wt_finalize_single_result() { :; }
wt_single_lock_clear() { :; }
wt_append_webtest_line() { :; }
wt_mark_cfg_err_result() { MARKED_CFG_ERR="$1"; }
test_xray_group() { XRAY_GROUP_CALLED="$1"; }
wt_node_get() {
	case "$1:$2" in
	type:1|type:2) printf '4\n' ;;
	esac
}
wt_retired_form() {
	[ "$1" = "1" ] && return 0
	return 1
}
dbus() {
	case "$1:$2" in
	get:fss_data_cfg_err_map)
		printf '%s' '{"2":{"err":"failed to load outbound","xver":"26.6.1","rev":5}}' | base64 | tr -d '\r\n'
		printf '\n'
		;;
	*) : ;;
	esac
}

# Static retired node (id=1) MUST be blocked and marked config_err without calling test_xray_group
MARKED_CFG_ERR=""
XRAY_GROUP_CALLED=""
single_test_node "1" "1"
[ "$MARKED_CFG_ERR" = "1" ] || fail "Backend: static retired node 1 was not marked config_err"
[ -z "$XRAY_GROUP_CALLED" ] || fail "Backend: static retired node 1 unexpectedly ran test_xray_group"

# Runtime cfg_err_map node (id=2) MUST NOT be short-circuited; must reach test_xray_group for re-verification
MARKED_CFG_ERR=""
XRAY_GROUP_CALLED=""
single_test_node "2" "1"
[ -z "$MARKED_CFG_ERR" ] || fail "Backend: runtime cfg_err node 2 was short-circuited instead of re-tested"
[ "$XRAY_GROUP_CALLED" = "wt_single_2.txt" ] || fail "Backend: runtime cfg_err node 2 did not invoke test_xray_group (got '$XRAY_GROUP_CALLED')"
)

# Batch test path must still skip runtime fss_data_cfg_err_map entries
grep -q 'wt_cfg_err_map_clear_node' "$repo/fancyss/scripts/ss_webtest.sh" || fail "Backend missing clear-on-pass hook"
grep -q 'fss_data_cfg_err_map' "$repo/fancyss/scripts/ss_webtest.sh" || fail "Backend batch path missing runtime cfg_err_map skip"

echo "PASS [backend]: C1 static blocked, runtime cfg_err re-verified in single_test_node"
