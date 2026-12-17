#!/usr/bin/env bash
# Exercise the packaged splitter (nodes2files -> node-tool export-sources), parsed cache
# isolation, and account index builder using a local mock skipd Unix socket.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
nt_ver=$(tr -d ' \r\n' < "$repo/tool/node-tool/VERSION")
real_node_tool=${NODE_TOOL:-"$repo/binaries/node-tool/node-tool-v${nt_ver}-linux-x86_64"}
[[ -x "$real_node_tool" ]] || { echo "missing host node-tool: $real_node_tool" >&2; exit 1; }

DIR=$(mktemp -d)
MOCK_PID=""
cleanup() {
    [[ -n "$MOCK_PID" ]] && kill "$MOCK_PID" 2>/dev/null || true
    rm -rf "$DIR"
}
trap cleanup EXIT

echo '{}' > "$DIR/skipd.json"
python3 "$repo/scripts/tests/lib/mock_skipd.py" "$DIR/skipd.sock" "$DIR/skipd.json" &
MOCK_PID=$!
for _ in $(seq 1 50); do
    [[ -S "$DIR/skipd.sock" ]] && break
    sleep 0.05
done
[[ -S "$DIR/skipd.sock" ]] || { echo "mock skipd failed to start" >&2; exit 1; }

# Wrap node-tool on PATH so nodes2files talks to our mock skipd socket.
mkdir -p "$DIR/bin"
cat > "$DIR/bin/node-tool" <<EOF
#!/bin/sh
if [ "\${1:-}" = "version" ]; then
    exec "$real_node_tool" version
fi
exec "$real_node_tool" "\$@" --socket "$DIR/skipd.sock"
EOF
chmod +x "$DIR/bin/node-tool"
export PATH="$DIR/bin:$PATH"

sed -n '/^pick_node_tool(){/,/^}/p; /^nodes2files(){/,/^}/p' "$repo/fancyss/scripts/ss_node_subscribe.sh" > "$DIR/helpers"
source "$DIR/helpers"
echo_date() { printf '%s\n' "$*" >&2; }
LOCAL_SPLIT_META="$DIR/meta"
LOCAL_NODES_SPL="$DIR/export"
LOCAL_NODES_BAK="$DIR/export.bak"
SCHEMA2_EXPORT_JSONL="$DIR/schema2_export"

seed_skipd() {
    python3 - "$DIR/skipd.json" "$1" "$2" <<'PY'
import base64, json, sys
db_path, profiles_json, nodes_jsonl = sys.argv[1], sys.argv[2], sys.argv[3]
db = {"fss_data_schema": "2"}
profiles = json.loads(profiles_json)
if profiles:
    db["ss_subprof_ids"] = ",".join(p["id"] for p in profiles)
    for p in profiles:
        db[f"ss_subprof_{p['id']}"] = base64.b64encode(json.dumps(p).encode("utf-8")).decode("ascii")
order = []
for idx, line in enumerate(nodes_jsonl.splitlines(), start=1):
    line = line.strip()
    if not line:
        continue
    obj = json.loads(line)
    nid = str(obj.get("_id", idx))
    order.append(nid)
    db[f"fss_node_{nid}"] = base64.b64encode(line.encode("utf-8")).decode("ascii")
db["fss_node_order"] = ",".join(order)
with open(db_path, "w", encoding="utf-8") as f:
    json.dump(db, f)
PY
}

# Compute exact hashes matching node-tool loadAccountsFromProfilesAlloc (md5 of url + "\n", domain tag = first 4 of md5(host))
url_a='https://example.cafe/sub?acct=a'
url_b='https://example.cafe/sub?acct=b'
hash_a=$(printf '%s\n' "$url_a" | md5sum | awk '{print $1}')
hash_b=$(printf '%s\n' "$url_b" | md5sum | awk '{print $1}')
short_b=${hash_b:0:4}
domain_tag=$(printf '%s' 'example.cafe' | md5sum | cut -c1-4)

seed_skipd \
    "[{\"id\":\"A\",\"url\":\"$url_a\",\"enabled\":true},{\"id\":\"B\",\"url\":\"$url_b\",\"enabled\":true}]" \
    "$(cat <<EOF
{"_id":"1","_source":"manual","group":"example_${domain_tag}","name":"manual","n":9007199254740993}
{"_id":"2","_source":"subscribe","_profile_id":"A","group":"example_${domain_tag}","name":"same"}
{"_id":"3","_source":"subscribe","_source_url_hash":"$short_b","group":"example_${domain_tag}","name":"same"}
{"_id":"4","_source":"subscribe","_source_scope":"profile_A","group":"example_${domain_tag}","name":"old"}
EOF
)"

nodes2files
jq -e '._id == "1" and .n == 9007199254740993' "$DIR/local_0_user.txt" >/dev/null
jq -es 'map(._id) == ["2","4"]' "$DIR"/local_*_acct-"$hash_a".txt >/dev/null
jq -es 'map(._id) == ["3"]' "$DIR"/local_*_acct-"$hash_b".txt >/dev/null
grep -Fxq "acct-$hash_b" "$DIR/unbound_accounts"
grep -Fxq $'acct-'"$hash_a"$'\t'"$domain_tag" "$DIR/account_tags.tsv"
grep -Fxq $'acct-'"$hash_b"$'\t'"$domain_tag" "$DIR/account_tags.tsv"

# Without a profile ID or a URL discriminator, both accounts fit this old group.
seed_skipd \
    "[{\"id\":\"A\",\"url\":\"$url_a\",\"enabled\":true},{\"id\":\"B\",\"url\":\"$url_b\",\"enabled\":true}]" \
    "{\"_id\":\"1\",\"_source\":\"subscribe\",\"group\":\"example_${domain_tag}\"}"
if nodes2files 2>"$DIR/notice"; then exit 1; fi
grep -q '无法唯一识别' "$DIR/notice"

# Full URL digests disambiguate a short-hash collision even at one domain (exercising --accounts).
cat > "$DIR/accounts.json" <<'EOF'
[{"id":"-","hash":"1234aaaa","domain":"cafe","legacy":"4567"},{"id":"-","hash":"1234bbbb","domain":"cafe","legacy":"5678"}]
EOF
seed_skipd "[]" "$(cat <<'EOF'
{"_id":"5","_source":"subscribe","_source_url_hash":"1234aaaa","group":"example_cafe"}
{"_id":"6","_source":"subscribe","_source_url_hash":"1234bbbb","group":"example_cafe"}
EOF
)"
"$real_node_tool" export-sources --accounts "$DIR/accounts.json" --output-dir "$DIR" \
    --meta "$LOCAL_SPLIT_META" --all-jsonl "$LOCAL_NODES_SPL" --format shell --socket "$DIR/skipd.sock" >/dev/null
jq -es 'map(._id) == ["5"]' "$DIR"/local_*_acct-1234aaaa.txt >/dev/null
jq -es 'map(._id) == ["6"]' "$DIR"/local_*_acct-1234bbbb.txt >/dev/null

seed_skipd "[]" '{"_id":"5","_source":"subscribe","_source_url_hash":"1234","group":"example_cafe"}'
if "$real_node_tool" export-sources --accounts "$DIR/accounts.json" --output-dir "$DIR" \
    --meta "$LOCAL_SPLIT_META" --all-jsonl "$LOCAL_NODES_SPL" --format shell --socket "$DIR/skipd.sock" 2>"$DIR/notice"; then
    exit 1
fi
grep -q 'AmbiguousLegacyAccount' "$DIR/notice"

# A freshly written parsed cache must be reusable only by its own profile and URL.
sed -n '/^SUB_PARSED_CACHE_META_SCHEMA=/p; /^sub_get_parsed_cache_meta_file(){/,/^}/p; /^sub_get_effective_sub_ai(){/,/^}/p; /^sub_get_effective_force_secure(){/,/^}/p; /^sub_get_effective_hy2_context(){/,/^}/p; /^sub_get_filter_signature(){/,/^}/p; /^sub_update_parsed_cache_meta(){/,/^}/p; /^sub_parsed_cache_meta_matches(){/,/^}/p' \
    "$repo/fancyss/scripts/ss_node_subscribe.sh" > "$DIR/cache-functions"
source "$DIR/cache-functions"
sub_get_airport_mapping_signature() { echo none; }
SUB_PARSED_CACHE_DIR="$DIR/parsed"
SUB_ACTIVE_PROFILE_ID=A SUB_SOURCE_URL_HASH=1234 SUB_AI=0 SUB_FORCE_SECURE=0 SUB_MODE=2 SUB_KEEP_INFO_NODE=1
KEY_WORDS_1_RAW='' KEY_WORDS_2_RAW='' HY2_UP_SPEED='' HY2_DL_SPEED='' HY2_TFO_SWITCH=2 HY2_CG_OPT=bbr
sub_update_parsed_cache_meta 1234aaaa "$LOCAL_NODES_SPL"
sub_parsed_cache_meta_matches 1234aaaa
SUB_FORCE_SECURE=1
if sub_parsed_cache_meta_matches 1234aaaa; then exit 1; fi
SUB_FORCE_SECURE=0
SUB_ACTIVE_PROFILE_ID=B
if sub_parsed_cache_meta_matches 1234aaaa; then exit 1; fi
SUB_ACTIVE_PROFILE_ID=A SUB_SOURCE_URL_HASH=2345
if sub_parsed_cache_meta_matches 1234aaaa; then exit 1; fi

# Build account split from legacy ss_online_links (no ss_subprof_ids) via real nodes2files + sub_url_cache_hash.
sed -n '/^sub_url_cache_hash(){/,/^}/p' "$repo/fancyss/scripts/ss_node_subscribe.sh" > "$DIR/index-functions"
source "$DIR/index-functions"
a='https://feed.invalid/sub?account=a'
hash_legacy_a=$(sub_url_cache_hash "$a")
domain_legacy=$(printf '%s' 'feed.invalid' | md5sum | cut -c1-4)
python3 - "$DIR/skipd.json" "$a" "$hash_legacy_a" "$domain_legacy" <<'PY'
import base64, json, sys
db_path, url_a, h_a, dom = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
node = {"_id": "9", "_source": "subscribe", "_source_url_hash": h_a, "group": f"feed_{dom}"}
db = {
    "fss_data_schema": "2",
    "ss_online_links": base64.b64encode((url_a + "\n").encode("utf-8")).decode("ascii"),
    "fss_node_9": base64.b64encode(json.dumps(node).encode("utf-8")).decode("ascii"),
    "fss_node_order": "9",
}
with open(db_path, "w", encoding="utf-8") as f:
    json.dump(db, f)
PY
nodes2files
jq -es 'map(._id) == ["9"]' "$DIR"/local_*_acct-"$hash_legacy_a".txt >/dev/null
grep -Fxq $'acct-'"$hash_legacy_a"$'\t'"$domain_legacy" "$DIR/account_tags.tsv"
echo 'Subscription account export, disambiguation, cache isolation and legacy URL index passed'
