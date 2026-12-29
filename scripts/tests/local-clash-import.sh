#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tool=${SUB_TOOL:-"$repo/binaries/sub-tool/sub-tool-v$(cat "$repo/tool/sub-tool/VERSION")-linux-x86_64"}
node_tool=${NODE_TOOL:-"$repo/binaries/node-tool/node-tool-v$(cat "$repo/tool/node-tool/VERSION")-linux-x86_64"}
DIR=$(mktemp -d)
MOCK_PID=""
cleanup() {
    [[ -n "$MOCK_PID" ]] && kill "$MOCK_PID" 2>/dev/null || true
    rm -rf "$DIR"
}
trap cleanup EXIT
printf '{"fss_data_schema":"2","fss_node_order":""}\n' > "$DIR/skipd.json"
python3 "$repo/scripts/tests/lib/mock_skipd.py" "$DIR/skipd.sock" "$DIR/skipd.json" &
MOCK_PID=$!
for _ in $(seq 1 50); do
    [[ -S "$DIR/skipd.sock" ]] && break
    sleep 0.05
done
[[ -S "$DIR/skipd.sock" ]] || { echo "mock skipd failed to start" >&2; exit 1; }
mkdir -p "$DIR/bin"
cat > "$DIR/bin/node-tool" <<EOF
#!/bin/sh
if [ "\${1:-}" = "version" ]; then
    exec "$node_tool" version
fi
exec "$node_tool" "\$@" --socket "$DIR/skipd.sock"
EOF
chmod +x "$DIR/bin/node-tool"
export PATH="$DIR/bin:$PATH"
source "$repo/fancyss/scripts/ss_local_import.sh"
source <(sed -n '/^pick_node_tool(){/,/^}/p; /^sub_validate_jsonl_file(){/,/^}/p' "$repo/fancyss/scripts/ss_node_subscribe.sh")
LOCAL_SPLIT_META_VALID=0
LOCAL_SPLIT_META=""
LOGS="$DIR/logs.txt"
echo_date() { printf '%s\n' "$*" >> "$LOGS"; }
cat > "$DIR/upload" <<'EOF'
proxies:
  - {name: Base, type: ss, server: one.invalid, port: 443, cipher: aes-128-gcm, password: "abc +@"}
  - {name: AnyTLS, type: anytls, server: two.invalid, port: 443, password: extra}
  - {name: FullOnly, type: tuic, server: three.invalid, port: 443, uuid: 11111111-1111-1111-1111-111111111111, password: secret}
EOF
sub_import_prepare_nodes "$tool" "$DIR/upload" full
jq -es 'length == 3 and all(.[]; has("group")==false and has("_source")==false and has("_profile_id")==false and has("_id")==false)' "$DIR/input" >/dev/null
sub_import_prepare_nodes "$tool" "$DIR/upload" lite
jq -es 'length == 2 and .[0].name=="Base" and (.[0].password|@base64d)=="abc +@" and .[1].name=="AnyTLS"' "$DIR/input" >/dev/null

# Partial-invalid Clash YAML (e.g. 1 broken/info entry alongside valid nodes): skip broken entry & import valid ones.
: > "$LOGS"
echo '  - {type: trojan, name: incomplete}' >> "$DIR/upload"
sub_import_prepare_nodes "$tool" "$DIR/upload" full
jq -es 'length == 3' "$DIR/input" >/dev/null
jq -e '.invalid_lines == 1 and .kept_nodes == 3' "$DIR/summary.json" >/dev/null
grep -q "已跳过并继续导入其余 3 个有效节点" "$LOGS"

# All-invalid Clash YAML (0 valid nodes) must still fail with clear diagnostic.
: > "$LOGS"
printf 'proxies:\n  - {type: trojan, name: incomplete}\n' > "$DIR/upload"
if sub_import_prepare_nodes "$tool" "$DIR/upload" full; then exit 1; fi
grep -q "字段缺失或格式无效" "$LOGS"

# Lite-only filtered YAML (0 kept nodes on lite) must fail with package filter diagnostic.
: > "$LOGS"
printf 'proxies:\n  - {name: FullOnly, type: tuic, server: three.invalid, port: 443, uuid: 11111111-1111-1111-1111-111111111111, password: secret}\n' > "$DIR/upload"
if sub_import_prepare_nodes "$tool" "$DIR/upload" lite; then exit 1; fi
grep -q "被当前 lite 包型过滤" "$LOGS"

# proxy-providers only / payload only / proxy-groups only must fail with specific diagnostic.
: > "$LOGS"
printf 'proxy-providers:\n  sub:\n    type: http\n    url: https://example.invalid\n' > "$DIR/upload"
if sub_import_prepare_nodes "$tool" "$DIR/upload" full; then exit 1; fi
grep -q "proxy-providers" "$LOGS"

: > "$LOGS"
printf 'payload:\n  - DOMAIN,example.invalid\n' > "$DIR/upload"
if sub_import_prepare_nodes "$tool" "$DIR/upload" full; then exit 1; fi
grep -q "规则列表" "$LOGS"

: > "$LOGS"
printf 'proxy-groups:\n  - {name: Direct, type: select, proxies: [DIRECT]}\n' > "$DIR/upload"
if sub_import_prepare_nodes "$tool" "$DIR/upload" full; then exit 1; fi
grep -q "未检测到顶层 proxies:" "$LOGS"

# Recorded shape of a node-tool dry-run: existing rows precede appended rows.
preview() {
    cat > "$DIR/preview" <<'EOF'
{"_id":"1","_source":"subscribe","name":"same","_identity_secondary":"11"}
{"_id":"2","_source":"user","name":"same","_identity_secondary":"11"}
{"_id":"3","_source":"user","name":"same","_identity_secondary":"22","_identity":"local_22"}
EOF
    echo '{"added":[{"id":"2"},{"id":"3"}]}' > "$DIR/plan"
}
SUB_STORAGE_SCHEMA=2
sub_import_stage_append preview
jq -es 'map(._id)==["3"]' "$DIR/pending.txt" >/dev/null
grep -Fxq $'fss_node_3\tlocal_22' "$DIR/new.keys"
