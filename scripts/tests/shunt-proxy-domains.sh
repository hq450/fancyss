#!/usr/bin/env bash
# Exercise the runtime builder and the files consumed by DNS, without firmware DBus.
set -eo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
shunt="$repo/fancyss/scripts/ss_node_shunt.sh"
for fn in fss_shunt_prepare_runtime fss_shunt_materialize_rule_domains fss_shunt_rebuild_proxy_domains \
    fss_shunt_prune_runtime_targets_by_cache fss_shunt_custom_domain_to_tokens fss_shunt_target_is_direct fss_shunt_target_is_reject fss_shunt_target_is_special; do
    sed -n "/^${fn}() {/,/^}/p" "$shunt" >> functions.sh
done
source ./functions.sh
KSROOT=$repo/fancyss
FSS_SHUNT_RUNTIME_DIR=$tmp/runtime
FSS_SHUNT_RUNTIME_RULE_DIR=$FSS_SHUNT_RUNTIME_DIR/rules
FSS_SHUNT_RUNTIME_PROXY_FILE=$tmp/proxy
FSS_SHUNT_RUNTIME_ACTIVE_FILE=$tmp/active
FSS_SHUNT_RUNTIME_TARGET_FILE=$tmp/targets
FSS_SHUNT_DIRECT_TARGET=DIRECT
FSS_SHUNT_REJECT_TARGET=REJECT
fss_shunt_mode_selected() { return 0; }
fss_shunt_rules_enabled() { return 0; }
fss_shunt_runtime_key() { echo fixture; }
fss_shunt_runtime_is_fresh() { return 1; }
fss_shunt_cleanup_runtime() { rm -rf "$FSS_SHUNT_RUNTIME_DIR" "$FSS_SHUNT_RUNTIME_PROXY_FILE"; }
fss_shunt_rules_json() { cat rules.json; }
fss_shunt_write_rules_mirror() { :; }
fss_shunt_write_runtime_meta() { :; }
fss_pick_jq_bin() { command -v jq; }
fss_mktemp_dir() { mktemp -d "$tmp/build.XXXXXX"; }
fss_shunt_target_is_proxy_node() { [[ $1 == 24 || $1 == 34 ]]; }
fss_b64_decode() { printf '%s' "$1" | base64 -d; }
jq -n '[
    ["a","24","full:a.example\ndomain:shared.example\nkeyword:word"],
    ["direct","direct","domain:local.example"],
    ["b","34","domain:b.example\nfull:shared.example"],
    ["reject","ReJeCt","full:deny.example"]
] | map({id:.[0],target_node_id:.[1],custom_b64:(.[2]|@base64),source:"custom",enabled:1})' >rules.json
check() {
    local label=$1 FSS_SHUNT_MAX_RULES=$2 FSS_SHUNT_MAX_TARGETS=$3 FSS_SHUNT_RUNTIME_READY=""
    local active=$4 targets=$5
    shift 5
    fss_shunt_prepare_runtime || return 1
    printf '%s\n' "$@" | diff -u - "$FSS_SHUNT_RUNTIME_PROXY_FILE" || { echo "$label: proxy domains differ" >&2; return 1; }
    [[ $(cut -d'|' -f1 "$FSS_SHUNT_RUNTIME_ACTIVE_FILE" | paste -sd, -) == "$active" ]] || { echo "$label: active rules differ" >&2; return 1; }
    [[ $(paste -sd, "$FSS_SHUNT_RUNTIME_TARGET_FILE") == "$targets" ]]
}
# Run every case even when the old implementation fails the first assertion.
failed=0
check normal 16 8 a,direct,b,reject 24,34 a.example b.example shared.example || failed=1
check rule-cap 2 8 a,direct 24 a.example shared.example || failed=1
check target-cap 16 1 a,direct,reject 24 a.example shared.example || failed=1
[[ $failed == 0 ]] || exit 1

# Cold start filters unavailable node artifacts after rule generation. Built-in
# targets have no artifact and must still participate in routing.
check cache-input 16 8 a,direct,b,reject 24,34 a.example b.example shared.example
FSS_SHUNT_RUNTIME_OUTBOUND_DIR="$tmp/outbounds"
mkdir "$FSS_SHUNT_RUNTIME_OUTBOUND_DIR"
printf '[]\n' >"$FSS_SHUNT_RUNTIME_OUTBOUND_DIR/34_outbounds.json"
fss_shunt_prune_runtime_targets_by_cache
diff -u <(printf '%s\n' direct b reject) <(cut -d'|' -f1 "$FSS_SHUNT_RUNTIME_ACTIVE_FILE")
diff -u <(printf '%s\n' b.example shared.example) "$FSS_SHUNT_RUNTIME_PROXY_FILE"
rm "$FSS_SHUNT_RUNTIME_OUTBOUND_DIR/34_outbounds.json"
fss_shunt_prune_runtime_targets_by_cache
diff -u <(printf '%s\n' direct reject) <(cut -d'|' -f1 "$FSS_SHUNT_RUNTIME_ACTIVE_FILE")
[[ ! -s "$FSS_SHUNT_RUNTIME_PROXY_FILE" ]]

# DAT raw exports can carry attributes. The DNS file accepts literal domains only.
printf '%s\n' 'domain:geo.example @cn' 'full:geo.example' 'keyword:geo' 'regexp:^geo' > geo.domains
printf '%s\n' "geo|24|$tmp/geo.domains" > one.tsv
fss_shunt_rebuild_proxy_domains one.tsv scratch
diff -u <(printf '%s\n' geo.example) "$FSS_SHUNT_RUNTIME_PROXY_FILE"


# The DNS view adds built-ins and user domains; Xray hot replacement only owns
# the generated route tags, including tags from earlier generations.
sed -n '/^fss_write_black_domains() {/,/^}/p' "$repo/fancyss/scripts/ss_base.sh" > dns.sh
source dns.sh
ss_wan_black_domain=$(printf '%s\n' 'Manual.Example # comment' | base64 | tr -d '\n')
ss_basic_proxy_newb=1
fss_write_black_domains "$FSS_SHUNT_RUNTIME_PROXY_FILE" >black
for value in geo.example manual.example ip.sb bing.com; do grep -Fxq "$value" black; done
sed -n '/^hot_write_candidate_config() {/,/^}/p' "$repo/fancyss/scripts/ss_shunt_hot_reload.sh" >candidate.sh
source candidate.sh
HOT_WORK=$tmp
FSS_SHUNT_RUNTIME_ACTIVE_FILE=$tmp/legacy.active
printf 'r|24|test.domains\n' >"$FSS_SHUNT_RUNTIME_ACTIVE_FILE"
XRAY_CONFIG=$tmp/old.json
fss_xray_update_runtime_config() { jq -e '.routing.rules|length>0' "$1" >/dev/null; }
cat >"$XRAY_CONFIG" <<'JSON'
{"api":{"tag":"api"},"outbounds":[{"tag":"proxy24"},{"tag":"direct"}],"routing":{"domainStrategy":"AsIs","rules":[
{"type":"field","inboundTag":["socks-in"],"outboundTag":"proxy24"},{"ruleTag":"fss_status_probe","outboundTag":"proxy24"},
{"type":"field","inboundTag":["dns_udp_7914","dns_udp_7915"],"outboundTag":"proxy24"},
{"type":"field","ruleTag":"foreign_match","inboundTag":["socks-in"],"outboundTag":"proxy24"},
{"type":"field","inboundTag":["socks-in"],"port":"443","outboundTag":"proxy24"},
{"ruleTag":"foreign","outboundTag":"direct"},{"ruleTag":"fss_r_ip__100","outboundTag":"direct"},
{"ruleTag":"fss_default","outboundTag":"proxy24"}]}}
JSON
printf '%s\n' '{"tag":"proxy34","protocol":"vless"}' >additions
printf '%s\n' '[{"ruleTag":"fss_r_domain","outboundTag":"proxy34"},{"ruleTag":"fss_default","outboundTag":"direct"}]' >rules.json
hot_write_candidate_config proxy34
jq -e '.api.tag=="api" and .routing.domainStrategy=="AsIs" and
  ([.outbounds[].tag]==["proxy24","direct","proxy34"]) and
  ([.routing.rules[]|(.ruleTag // "")]==["","fss_status_probe","","foreign_match","","foreign","fss_r_domain","fss_default"]) and
  ([.routing.rules[].outboundTag]==["proxy34","proxy34","proxy34","proxy24","proxy24","direct","proxy34","direct"])' next.json >/dev/null
cp next.json "$XRAY_CONFIG"
: >additions
hot_write_candidate_config proxy34
cmp "$XRAY_CONFIG" next.json
# Newly generated configs name both inbound routes. The same hot switch must
# retarget them and leave unrelated or narrower rules alone.
jq '.routing.rules[0].ruleTag="fss_socks_in" | .routing.rules[2].ruleTag="fss_dns_udp_relay"' next.json >"$XRAY_CONFIG"
hot_write_candidate_config proxy24
jq -e '[.routing.rules[]|select(.ruleTag=="fss_socks_in" or .ruleTag=="fss_status_probe" or .ruleTag=="fss_dns_udp_relay")|.outboundTag] == ["proxy24","proxy24","proxy24"] and .routing.rules[-1].outboundTag=="direct"' next.json >/dev/null
echo 'Shunt domain aggregation, rule ownership and idempotent outbound configuration passed'
