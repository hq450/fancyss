#!/usr/bin/env bash
# Exercise the packaged splitter without sourcing the updater's DBus bootstrap.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
sed -n '/^nodes2files(){/,/^}/p' "$repo/fancyss/scripts/ss_node_subscribe.sh" > "$DIR/helpers"
source "$DIR/helpers"
echo_date() { printf '%s\n' "$*" >&2; }
LOCAL_SPLIT_META="$DIR/meta"
LOCAL_NODES_SPL="$DIR/export"
SEQ_NU=4
cat > "$DIR/accounts.json" <<'EOF'
[{"id":"A","hash":"1234aaaa","domain":"cafe","legacy":"4567"},{"id":"B","hash":"2345bbbb","domain":"cafe","legacy":"5678"}]
EOF
cat > "$LOCAL_NODES_SPL" <<'EOF'
{"_id":"1","_source":"manual","group":"example_cafe","name":"manual","n":9007199254740993}
{"_id":"2","_source":"subscribe","_profile_id":"A","group":"example_cafe","name":"same"}
{"_id":"3","_source":"subscribe","_source_url_hash":"2345","group":"example_cafe","name":"same"}
{"_id":"4","_source":"subscribe","_source_scope":"profile_A","group":"example_cafe","name":"old"}
EOF
nodes2files
cmp <(head -n1 "$LOCAL_NODES_SPL") "$DIR/local_0_user.txt"
cmp <(sed -n '2p;4p' "$LOCAL_NODES_SPL") "$DIR"/local_*_acct-1234aaaa.txt
cmp <(sed -n '3p' "$LOCAL_NODES_SPL") "$DIR"/local_*_acct-2345bbbb.txt
grep -Fxq 'acct-2345bbbb' "$DIR/unbound_accounts"
grep -Fxq $'acct-1234aaaa\tcafe' "$DIR/account_tags.tsv"
grep -Fxq $'acct-2345bbbb\tcafe' "$DIR/account_tags.tsv"

# Without a profile ID or a URL discriminator, both accounts fit this old group.
echo '{"_source":"subscribe","group":"example_cafe"}' > "$LOCAL_NODES_SPL"
if nodes2files 2>"$DIR/notice"; then exit 1; fi
grep -q '无法唯一识别' "$DIR/notice"

# Full URL digests disambiguate a short-hash collision even at one domain.
cat > "$DIR/accounts.json" <<'EOF'
[{"id":"-","hash":"1234aaaa","domain":"cafe","legacy":"4567"},{"id":"-","hash":"1234bbbb","domain":"cafe","legacy":"5678"}]
EOF
cat > "$LOCAL_NODES_SPL" <<'EOF'
{"_id":"5","_source":"subscribe","_source_url_hash":"1234aaaa","group":"example_cafe"}
{"_id":"6","_source":"subscribe","_source_url_hash":"1234bbbb","group":"example_cafe"}
EOF
nodes2files
cmp <(head -n1 "$LOCAL_NODES_SPL") "$DIR"/local_*_acct-1234aaaa.txt
cmp <(tail -n1 "$LOCAL_NODES_SPL") "$DIR"/local_*_acct-1234bbbb.txt
sed -i 's/1234aaaa/1234/' "$LOCAL_NODES_SPL"
if nodes2files 2>"$DIR/notice"; then exit 1; fi
grep -q '无法唯一识别' "$DIR/notice"

# A freshly written parsed cache must be reusable only by its own profile and URL.
sed -n '/^SUB_PARSED_CACHE_META_SCHEMA=/p; /^sub_get_parsed_cache_meta_file(){/,/^}/p; /^sub_get_effective_sub_ai(){/,/^}/p; /^sub_get_effective_hy2_context(){/,/^}/p; /^sub_get_filter_signature(){/,/^}/p; /^sub_update_parsed_cache_meta(){/,/^}/p; /^sub_parsed_cache_meta_matches(){/,/^}/p' \
    "$repo/fancyss/scripts/ss_node_subscribe.sh" > "$DIR/cache-functions"
source "$DIR/cache-functions"
sub_get_airport_mapping_signature() { echo none; }
SUB_PARSED_CACHE_DIR="$DIR/parsed"
SUB_ACTIVE_PROFILE_ID=A SUB_SOURCE_URL_HASH=1234 SUB_AI=0 SUB_MODE=2 SUB_KEEP_INFO_NODE=1
KEY_WORDS_1_RAW='' KEY_WORDS_2_RAW='' HY2_UP_SPEED='' HY2_DL_SPEED='' HY2_TFO_SWITCH=2 HY2_CG_OPT=bbr
sub_update_parsed_cache_meta 1234aaaa "$LOCAL_NODES_SPL"
sub_parsed_cache_meta_matches 1234aaaa
SUB_ACTIVE_PROFILE_ID=B
if sub_parsed_cache_meta_matches 1234aaaa; then exit 1; fi
SUB_ACTIVE_PROFILE_ID=A SUB_SOURCE_URL_HASH=2345
if sub_parsed_cache_meta_matches 1234aaaa; then exit 1; fi

# Build the account index from the unfiltered profile list or legacy URL stream.
sed -n '/^sub_prepare_account_index(){/,/^}/p; /^sub_url_cache_hash(){/,/^}/p' \
    "$repo/fancyss/scripts/ss_node_subscribe.sh" > "$DIR/index-functions"
source "$DIR/index-functions"
sub_get_source_tag_from_url() { echo cafe; }
sub_get_legacy_tag_from_url() { printf '%s' "$1" | md5sum | cut -c1-4; }
a='https://feed.invalid/sub?account=a'
b='https://feed.invalid/sub?account=b'
printf 'A\t%s\nB\t%s\n' "$a" "$b" | sub_prepare_account_index
jq -e --arg a "$(sub_url_cache_hash "$a")" --arg b "$(sub_url_cache_hash "$b")" \
    'map([.id,.hash]) == [["A",$a],["B",$b]]' "$DIR/accounts.json" >/dev/null
printf '%s\t%s\n' '-' "$a" | sub_prepare_account_index
jq -e 'length == 1 and .[0].id == "-"' "$DIR/accounts.json" >/dev/null
