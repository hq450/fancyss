#!/bin/sh
# Regression test for B7: XHTTP downloadSettings security options must be uniform
# across URI, Clash, --force-secure, --sub-ai, sub-tool filter-xray-retired, and Shell retired_transport.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
ST_VER="$(tr -d '\r\n' < "$REPO_ROOT/tool/sub-tool/VERSION")"
SUB_TOOL="$REPO_ROOT/binaries/sub-tool/sub-tool-v${ST_VER}-linux-x86_64"
NODE_COMMON="$REPO_ROOT/fancyss/scripts/ss_node_common.sh"
WEBTEST="$REPO_ROOT/fancyss/scripts/ss_webtest.sh"

for f in "$NODE_COMMON" "$WEBTEST"; do
	sh -n "$f"
	if command -v busybox >/dev/null 2>&1; then
		busybox sh -n "$f"
	fi
done
[ -x "$SUB_TOOL" ] || { echo "Missing $SUB_TOOL" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Extract FSS_XRAY_RETIRED_JQ from ss_node_common.sh
awk '/^FSS_XRAY_RETIRED_JQ=/{on=1} on{print} /def retired_transport:/{on=0}' "$NODE_COMMON" > "$TMP/retired_jq.sh"
# shellcheck source=/dev/null
. "$TMP/retired_jq.sh"

# 1. VLESS URI with downloadSettings.tlsSettings.allowInsecure=true
printf '%s\n' 'vless://11111111-2222-3333-4444-555555555555@up.example:443?type=xhttp&security=tls&allowInsecure=1&sni=up.example&extra=%7B%22downloadSettings%22%3A%7B%22address%22%3A%22dl.example%22%2C%22port%22%3A443%2C%22network%22%3A%22xhttp%22%2C%22security%22%3A%22tls%22%2C%22tlsSettings%22%3A%7B%22serverName%22%3A%22dl.example%22%2C%22allowInsecure%22%3Atrue%7D%7D%7D#UriXhttpAI' > "$TMP/uri.txt"

# 1a. With --force-secure 1: BOTH main & downlink allowInsecure removed, filter-xray-retired clean, Shell retired_transport=false
"$SUB_TOOL" parse-uri-lines --input "$TMP/uri.txt" --output "$TMP/uri_fs.jsonl" --format fancyss --mode 7 --force-secure 1
grep -Fq "allowInsecure" "$TMP/uri_fs.jsonl" && fail "1a: --force-secure 1 left allowInsecure in URI xhttp extra"
"$SUB_TOOL" filter-xray-retired --input "$TMP/uri_fs.jsonl" --output "$TMP/uri_fs.ok" --warn-output "$TMP/uri_fs.warn"
[ ! -s "$TMP/uri_fs.warn" ] || fail "1a: unexpected filter warning after --force-secure 1"
[ "$(jq -r "${FSS_XRAY_RETIRED_JQ}"' retired_transport' "$TMP/uri_fs.jsonl")" = "false" ] || fail "1a: Shell retired_transport should be false"

# 1b. Without --force-secure: downlink allowInsecure preserved AND BOTH filter-xray-retired & Shell retired_transport agree (warn / true)!
"$SUB_TOOL" parse-uri-lines --input "$TMP/uri.txt" --output "$TMP/uri_raw.jsonl" --format fancyss --mode 7 --force-secure 0
grep -Fq "allowInsecure" "$TMP/uri_raw.jsonl" || fail "1b: raw URI should retain downlink allowInsecure"
"$SUB_TOOL" filter-xray-retired --input "$TMP/uri_raw.jsonl" --output "$TMP/uri_raw.ok" --warn-output "$TMP/uri_raw.warn"
[ -s "$TMP/uri_raw.warn" ] || fail "1b: filter-xray-retired should warn"
[ "$(jq -r "${FSS_XRAY_RETIRED_JQ}"' retired_transport' "$TMP/uri_raw.jsonl")" = "true" ] || fail "1b: Shell retired_transport must agree (true)"

# 2. Clash VLESS XHTTP with explicit skip-cert-verify: false under --sub-ai 1 must NOT inject allowInsecure
cat > "$TMP/clash.yaml" <<'YAML'
proxies:
  - name: ClashXhttpSafe
    type: vless
    server: up.example
    port: 443
    uuid: 11111111-2222-3333-4444-555555555555
    tls: true
    servername: up.example
    skip-cert-verify: false
    network: xhttp
    xhttp-opts:
      path: /x
      download-settings:
        server: dl.example
        port: 8443
        tls: true
        servername: dl.example
        skip-cert-verify: false
YAML
"$SUB_TOOL" parse-uri-lines --input "$TMP/clash.yaml" --output "$TMP/clash_ai0.jsonl" --format fancyss --mode 7 --sub-ai 0
"$SUB_TOOL" parse-uri-lines --input "$TMP/clash.yaml" --output "$TMP/clash_ai1.jsonl" --format fancyss --mode 7 --sub-ai 1
grep -Fq "allowInsecure" "$TMP/clash_ai0.jsonl" && fail "2: --sub-ai 0 injected allowInsecure"
grep -Fq "allowInsecure" "$TMP/clash_ai1.jsonl" && fail "2: --sub-ai 1 wrongly injected allowInsecure on Clash VLESS XHTTP"
cmp -s "$TMP/clash_ai0.jsonl" "$TMP/clash_ai1.jsonl" || fail "2: --sub-ai 0 vs 1 diverged for Clash VLESS XHTTP"
[ "$(jq -r "${FSS_XRAY_RETIRED_JQ}"' retired_transport' "$TMP/clash_ai1.jsonl")" = "false" ] || fail "2: Clash safe node flagged retired"

echo "xhttp-security-options.sh passed all B7 URI/Clash/force-secure/sub-ai/precheck parity tests."
