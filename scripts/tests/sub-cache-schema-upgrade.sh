#!/bin/sh
# Regression test for B6: bumping SUB_PARSED_CACHE_META_SCHEMA forces a one-time re-parse
# of legacy schema_version=10 caches (fixing #33980 XHTTP downloadSettings) and restores
# cache-hit zero-write behavior on the second refresh.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
SUB_SH="$REPO_ROOT/fancyss/scripts/ss_node_subscribe.sh"
ST_VER="$(tr -d '\r\n' < "$REPO_ROOT/tool/sub-tool/VERSION")"
SUB_TOOL="$REPO_ROOT/binaries/sub-tool/sub-tool-v${ST_VER}-linux-x86_64"

sh -n "$SUB_SH"
if command -v busybox >/dev/null 2>&1; then
	busybox sh -n "$SUB_SH"
fi
[ -x "$SUB_TOOL" ] || { echo "Missing $SUB_TOOL" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

sed -n \
	-e '/^SUB_PARSED_CACHE_META_SCHEMA=/p' \
	-e '/^sub_get_parsed_cache_meta_file(){/,/^}/p' \
	-e '/^sub_get_parsed_cache_file(){/,/^}/p' \
	-e '/^sub_get_effective_sub_ai(){/,/^}/p' \
	-e '/^sub_get_effective_force_secure(){/,/^}/p' \
	-e '/^sub_get_effective_hy2_context(){/,/^}/p' \
	-e '/^sub_get_filter_signature(){/,/^}/p' \
	-e '/^sub_get_airport_mapping_signature(){/,/^}/p' \
	-e '/^sub_file_md5(){/,/^}/p' \
	-e '/^sub_update_parsed_cache_meta(){/,/^}/p' \
	-e '/^sub_parsed_cache_meta_matches(){/,/^}/p' \
	"$SUB_SH" > "$TMP/sub_cache_funcs.sh"

# Clash VLESS XHTTP split-download sample (same as #33980 Sample A)
cat > "$TMP/sub.yaml" <<'YAML'
proxies:
  - name: xhttp-split-a
    type: vless
    server: up.example.com
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    tls: true
    servername: up.example.com
    client-fingerprint: chrome
    reality-opts:
      public-key: UP_PBK_VALUE
      short-id: aabb
    network: xhttp
    xhttp-opts:
      path: /xhttp
      download-settings:
        server: dl.example.com
        port: 8443
        tls: true
        servername: dl.example.com
YAML

(
	SUB_PARSED_CACHE_DIR="$TMP/parsed"
	mkdir -p "$SUB_PARSED_CACHE_DIR"
	SUB_ACTIVE_PROFILE_ID="p1"
	SUB_SOURCE_URL_HASH="deadbeef"
	KEY_WORDS_1_RAW=""
	KEY_WORDS_2_RAW=""
	SUB_MODE="7"
	SUB_AI="0"
	SUB_FORCE_SECURE="0"
	SUB_KEEP_INFO_NODE="0"
	HY2_UP_SPEED=""
	HY2_DL_SPEED=""
	HY2_TFO_SWITCH=""
	HY2_CG_OPT=""
	NODE_TOOL_CONF_FILE="$TMP/nonexistent.conf"

	# shellcheck source=/dev/null
	. "$TMP/sub_cache_funcs.sh"

	[ "${SUB_PARSED_CACHE_META_SCHEMA}" -ge 11 ] || fail "Expected schema >= 11, got ${SUB_PARSED_CACHE_META_SCHEMA}"

	HASH="abc123"
	PARSED_FILE="$(sub_get_parsed_cache_file "$HASH")"
	META_FILE="$(sub_get_parsed_cache_meta_file "$HASH")"

	# Seed legacy schema_version=10 cache containing stale TLS downloadSettings
	printf '{"name":"xhttp-split-a","type":"4","xray_xhttp_extra":"{\\"downloadSettings\\":{\\"security\\":\\"tls\\"}}"}\n' > "$PARSED_FILE"
	sub_update_parsed_cache_meta "$HASH" "$PARSED_FILE"
	sed -i 's/^schema_version=.*/schema_version=10/' "$META_FILE"

	# Refresh #1: old schema_version=10 MUST miss cache -> triggers re-parse with new sub-tool
	! sub_parsed_cache_meta_matches "$HASH" || fail "Refresh 1 erroneously hit legacy schema_version=10 cache"

	"$SUB_TOOL" parse-uri-lines --input "$TMP/sub.yaml" --output "$PARSED_FILE" --format fancyss --mode 7
	grep -Fq 'reality' "$PARSED_FILE" || fail "Re-parsed output missing REALITY downloadSettings"
	sub_update_parsed_cache_meta "$HASH" "$PARSED_FILE"

	# Refresh #2: same inputs & upgraded schema MUST hit cache (zero re-parse / zero writes)
	sub_parsed_cache_meta_matches "$HASH" || fail "Refresh 2 missed upgraded cache"
)

echo "sub-cache-schema-upgrade.sh passed: schema 10 invalidated once, schema 11 hits on 2nd refresh."
