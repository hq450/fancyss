#!/bin/sh
# Regression test for B8: plaintext custom JSON (Schema 2) and legacy Base64 custom JSON
# must both be detected consistently by jq precheck, webtest wt_retired_form, shunt, and UI sanitizer.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
NODE_COMMON="$REPO_ROOT/fancyss/scripts/ss_node_common.sh"
WEBTEST="$REPO_ROOT/fancyss/scripts/ss_webtest.sh"
SHUNT="$REPO_ROOT/fancyss/scripts/ss_node_shunt.sh"
ASP="$REPO_ROOT/fancyss/webs/Module_shadowsocks.asp"

for f in "$NODE_COMMON" "$WEBTEST" "$SHUNT"; do
	sh -n "$f"
	if command -v busybox >/dev/null 2>&1; then
		busybox sh -n "$f"
	fi
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

awk '
	/^FSS_XRAY_RETIRED_JQ=/ { on = 1 }
	/^fss_decode_json_field_plain\(\)/ { on = 1 }
	/^fss_pick_node_tool\(\)/ { on = 0 }
	on { print }
	/def retired_transport:/ { on = 0 }
' "$NODE_COMMON" > "$TMP/b8_common.sh"

awk '
	/^wt_retired_form\(\)/ { on = 1 }
	/^wt_build_nodes_index\(\)/ { on = 0 }
	on { print }
' "$WEBTEST" > "$TMP/b8_wt.sh"

# shellcheck source=/dev/null
. "$TMP/b8_common.sh"
fss_b64_decode() { printf '%s' "$1" | base64 -d 2>/dev/null; }

RAW_BAD='{"outbounds":[{"streamSettings":{"tlsSettings":{"allowInsecure":true}}}]}'
RAW_OK='{"outbounds":[{"streamSettings":{"tlsSettings":{"serverName":"ok.example"}}}]}'
B64_BAD="$(printf '%s' "$RAW_BAD" | base64 | tr -d '\n')"
B64_OK="$(printf '%s' "$RAW_OK" | base64 | tr -d '\n')"

# 1. jq FSS_XRAY_RETIRED_JQ on types 3 & 4 for BOTH plaintext and Base64
for pair in "3:v2ray" "4:xray"; do
	t="${pair%%:*}"; p="${pair#*:}"
	for form in "plain_bad:$RAW_BAD:true" "b64_bad:$B64_BAD:true" "plain_ok:$RAW_OK:false" "b64_ok:$B64_OK:false"; do
		label="${form%%:*}"; rest="${form#*:}"
		expect="${rest##*:}"; val="${rest%:*}"
		got="$(jq -rn --arg t "$t" --arg p "$p" --arg v "$val" "${FSS_XRAY_RETIRED_JQ}"'
			{type:$t, ($p+"_use_json"):"1", ($p+"_json"):$v} | retired_transport
		')"
		[ "$got" = "$expect" ] || fail "jq type=$t $label: got=$got want=$expect"
	done
done

# 2. Helper fss_json_field_has_allow_insecure on plaintext, multiline plaintext, and Base64
fss_json_field_has_allow_insecure "$RAW_BAD" || fail "helper missed plaintext bad JSON"
fss_json_field_has_allow_insecure "
  $RAW_BAD" || fail "helper missed multiline plaintext bad JSON"
fss_json_field_has_allow_insecure "$B64_BAD" || fail "helper missed base64 bad JSON"
! fss_json_field_has_allow_insecure "$RAW_OK" || fail "helper false-positive on plaintext ok JSON"
! fss_json_field_has_allow_insecure "$B64_OK" || fail "helper false-positive on base64 ok JSON"

# 3. wt_retired_form on plaintext & base64 JSON for types 3 & 4
(
	# shellcheck source=/dev/null
	. "$TMP/b8_wt.sh"
	wt_node_get_plain() {
		case "$1:$2" in
		type:1) echo 4 ;;
		xray_use_json:1) echo 1 ;;
		xray_json:1) printf '%s' "$RAW_BAD" ;;
		type:2) echo 3 ;;
		v2ray_use_json:2) echo 1 ;;
		v2ray_json:2) printf '%s' "$B64_BAD" ;;
		type:3) echo 4 ;;
		xray_use_json:3) echo 1 ;;
		xray_json:3) printf '%s' "$RAW_OK" ;;
		esac
	}
	wt_retired_form 1 4 || fail "wt_retired_form missed plaintext xray_json"
	wt_retired_form 2 3 || fail "wt_retired_form missed base64 v2ray_json"
	! wt_retired_form 3 4 || fail "wt_retired_form false-positive on clean plaintext xray_json"
)

# 4. UI sanitize_node_payload_value preserves plaintext JSON without double-decoding
node - "$ASP" "$RAW_BAD" "$B64_BAD" <<'NODE'
const assert = require("assert");
const fs = require("fs");
const vm = require("vm");
const [aspPath, rawBad, b64Bad] = process.argv.slice(2);
const asp = fs.readFileSync(aspPath, "utf8");
const m = /^function sanitize_node_payload_value\([\s\S]*?\n\}/m.exec(asp);
if (!m) throw new Error("Missing sanitize_node_payload_value");
const ctx = {
	is_node_raw_secret_field: () => false,
	is_node_b64_field: f => ["password", "naive_pass", "v2ray_json", "xray_json", "tuic_json"].includes(f),
	is_node_bool_field: () => false,
	Base64: { decode: s => Buffer.from(s, "base64").toString("utf8") }
};
vm.runInNewContext(m[0], ctx);
assert.strictEqual(ctx.sanitize_node_payload_value("xray_json", rawBad), rawBad);
assert.strictEqual(ctx.sanitize_node_payload_value("xray_json", b64Bad), rawBad);
NODE

echo "custom-json-plaintext-precheck.sh passed all B8 plaintext & base64 precheck tests."
