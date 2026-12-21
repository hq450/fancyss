#!/usr/bin/env bash
# Both Shell generators use the same header and reject pre-upgrade artifacts.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
source <(sed -n '/^fss_ss_http_obfs_tcp_settings() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh")
for host in '' 'edge.example' 'quoted"host'; do
	fss_ss_http_obfs_tcp_settings "$host" | jq -e --arg host "$host" '
		.header.type=="http" and .header.request.method=="GET" and
		(.header.request.headers | .Connection==["Upgrade"] and .Upgrade==["websocket"] and .Host==[$host|select(length>0)])' >/dev/null
done
source <(sed -n '/^FSS_WEBTEST_CACHE_GEN_REV=/p;/^FSS_SHUNT_CACHE_GEN_REV=/p' "$repo/fancyss/scripts/ss_node_common.sh")
for fn in fss_shunt_runtime_artifacts_ready_for_ids fss_shunt_get_webtest_cache_meta fss_shunt_need_webtest_cache_rebuild; do
	sed -n "/^$fn() {/,/^}/p" "$repo/fancyss/scripts/ss_node_shunt.sh"
done >read-cache.sh
. ./read-cache.sh
FSS_SHUNT_RUNTIME_ARTIFACT_DIR=$tmp
FSS_WEBTEST_CACHE_GLOBAL_META_FILE=$tmp/cache.meta
fss_shunt_webtest_cache_node_is_fresh() { return 0; }
mkdir nodes
echo 12 >ids
echo '{}' >nodes/12_outbounds.json
echo gen_rev=20261205_anytls >cache.meta
if fss_shunt_runtime_artifacts_ready_for_ids ids; then exit 1; fi
fss_shunt_need_webtest_cache_rebuild ids
echo "gen_rev=$FSS_WEBTEST_CACHE_GEN_REV" >cache.meta
if fss_shunt_runtime_artifacts_ready_for_ids ids; then exit 1; fi
if fss_shunt_need_webtest_cache_rebuild ids; then exit 1; fi
echo "gen_rev=$FSS_SHUNT_CACHE_GEN_REV" >cache.meta
fss_shunt_runtime_artifacts_ready_for_ids ids
fss_shunt_need_webtest_cache_rebuild ids
echo 'SS HTTP headers and generation checks on both shunt cache paths passed'
