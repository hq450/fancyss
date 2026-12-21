#!/usr/bin/env bash
# Use the exact read-only collector. Deliberately include non-node outbounds.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
run(){ "$@"; }
pick_xapi_tool(){ echo sample; }
sample(){
  [[ "$*" == 'stats-query --server 127.0.0.1:39085 --pattern outbound>>>' ]]
  printf '%s\n' '{"summary":{"traffic_ready":1,"total_traffic":9999},"stats":{"proxy1":{"uplink":11,"downlink":21},"proxy2":{"uplink":2,"downlink":35},"direct":{"uplink":400,"downlink":300},"api":{"uplink":200,"downlink":100},"proxy23x":{"uplink":10,"downlink":25}}}'
}
XRAY_API_SERVER=127.0.0.1:39085
. <(sed -n '/^collect_stats_payload() {/,/^}/p' "$root/fancyss/scripts/ss_shunt_stats.sh")
collect_stats_payload unused | jq -e '.summary|.total_traffic==69 and .total_uplink==13 and .total_downlink==56 and .proxy_count==2' >/dev/null
cd "$root/webs"
node --input-type=module - <<'JS'
import {strict as assert} from 'node:assert';
import {normalizeTrafficStats as status} from './src/shunt/schema.js';
const example={summary:{traffic_ready:1,total_traffic:0},enabled:1};
assert.equal(status(example).ready,true);
for (const [condition,want] of [[{paused:true},'paused'],[{updated_at:1},'stale'],[{enabled:0},'disabled'],[{summary:{}},'unavailable'],[{error:true},'error']]) {
 const s=status({...example,...condition});
 assert.equal(s.status,want);
 assert.equal(s.ready,false);
}
console.log('Proxy-only totals, zero, pause, expiry, disabled, missing and error states passed');
JS
