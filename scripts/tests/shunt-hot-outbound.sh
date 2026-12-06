#!/usr/bin/env bash
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
for fn in hot_list_outbounds hot_add_outbounds hot_remove_added; do
	sed -n "/^$fn() {/,/^}/p" "$repo/fancyss/scripts/ss_shunt_hot_reload.sh" >>functions.sh
done
source functions.sh
HOT_WORK=$tmp
HOT_STATE_DIR=$tmp
XRAY_BIN=xray
XRAY_API_SERVER=local
XAPI_TOOL_BIN=xapi-tool
hot_log() { :; }
hot_node_stamp() { echo "node-$1"; }
fss_shunt_xray_asset_dir() { echo "$tmp"; }
mkdir -p artifacts/meta
printf 'has_start=0\n' >artifacts/meta/2.meta; cp artifacts/meta/2.meta artifacts/meta/3.meta
printf '%s\n' 2 3 >missing
printf '%s\n' '{"outbounds":[{"tag":"proxy2"},{"tag":"proxy3"}]}' >next.json
run() {
	if [[ $1 = env ]]; then shift 2; fi
	case "$1:$2:${3:-}" in
	xray:api:lso) jq -Rn '{outbounds:[inputs|{tag:.}]}' <live ;;
	xray:api:ado)
		local tag
		tag=$(jq -er '.outbounds[0].tag' "${!#}")
		if grep -Fxq "$tag" live; then echo "existing tag found: $tag" >&2; return 1; fi
		[[ $tag != proxy3 || $fault != rejected ]] || return 1
		echo "$tag" >>live
		[[ $tag != proxy3 || $fault != lost_reply ]] ;;
	xapi-tool:handler-remove-outbound:--server)
		grep -Fxv "${!#}" live >remaining; mv remaining live ;;
	*) return 1 ;;
	esac
}
for fault in rejected lost_reply collision none; do
	printf '%s\n' direct proxy1 >before.tags
	cp before.tags live
	: >added; : >new.stamps
	if [[ $fault == collision ]]; then echo proxy3 >>live; fi
	if [[ $fault == none ]]; then
		hot_add_outbounds
		diff -u <(printf '%s\n' direct proxy1 proxy2 proxy3) live
	else
		if hot_add_outbounds; then exit 1; fi
	fi
	hot_remove_added
	if [[ $fault == collision ]]; then
		diff -u <(printf '%s\n' direct proxy1 proxy3) live
	else
		cmp before.tags live
	fi
done
echo 'Verified batch addition, rejected calls, lost replies and tag ownership'

sed -n '/^hot_warm_chinadns() {/,/^}/p' "$repo/fancyss/scripts/ss_shunt_hot_reload.sh" |
	sed "s#/koolshare/bin/dnsclient#$tmp/dnsclient#g" >warm.sh
source warm.sh
cat >dnsclient <<'DNS'
#!/bin/sh
echo query >>probes
case "$(cat response)" in
servfail) echo 'ERROR unable to process due to server error' >&2; echo ready >response; exit 1 ;;
noanswer) exit 1 ;;
*) echo 192.0.2.1 ;;
esac
DNS
chmod +x dnsclient
FSS_SHUNT_RUNTIME_PROXY_FILE=$tmp/domains
printf '%s\n' 'test.example' >domains
for kind in servfail noanswer ready; do
	: >probes; echo "$kind" >response
	hot_warm_chinadns 7913
	expected=1; [[ $kind != servfail ]] || expected=2
	[[ $(wc -l <probes) == "$expected" ]]
done
