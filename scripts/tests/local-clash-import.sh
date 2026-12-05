#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tool=${SUB_TOOL:-"$repo/binaries/sub-tool/sub-tool-v$(cat "$repo/tool/sub-tool/VERSION")-linux-x86_64"}
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
source "$repo/fancyss/scripts/ss_local_import.sh"
source <(sed -n '/^sub_validate_jsonl_file(){/,/^}/p' "$repo/fancyss/scripts/ss_node_subscribe.sh")
echo_date() { :; }
cat > "$DIR/upload" <<'EOF'
proxies:
  - {name: Base, type: ss, server: one.invalid, port: 443, cipher: aes-128-gcm, password: "abc +@"}
  - {name: Extra, type: anytls, server: two.invalid, port: 443, password: extra}
EOF
sub_import_prepare_nodes "$tool" "$DIR/upload" full
jq -es 'length == 2 and all(.[]; has("group")==false and has("_source")==false and has("_profile_id")==false and has("_id")==false)' "$DIR/input" >/dev/null
sub_import_prepare_nodes "$tool" "$DIR/upload" lite
jq -es 'length == 1 and .[0].name=="Base" and (.[0].password|@base64d)=="abc +@"' "$DIR/input" >/dev/null
echo '  - {type: trojan, name: incomplete}' >> "$DIR/upload"
if sub_import_prepare_nodes "$tool" "$DIR/upload" full; then exit 1; fi
printf 'proxy-groups:\n  - {name: Direct, type: select, proxies: [DIRECT]}\n' > "$DIR/upload"
if sub_import_prepare_nodes "$tool" "$DIR/upload" full; then exit 1; fi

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
