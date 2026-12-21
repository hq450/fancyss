#!/usr/bin/env bash
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
for fn in hot_list_outbounds hot_add_outbounds hot_remove_added hot_replace_rules; do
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

# Verify xapi-tool fast paths and fallback behavior for list-outbound & replace-rules.
hot_check_live_rules() { echo check >>calls.log; return 0; }
xapi_list_ok=yes; xapi_replace_rc=0; : >calls.log
run() {
	if [[ $1 = env ]]; then shift 2; fi
	case "$1:$2:${3:-}" in
	xapi-tool:handler-list-outbound:--server)
		[[ $xapi_list_ok == yes ]] || return 1
		printf '%s\n' direct proxy1 ;;
	xray:api:lso)
		echo lso >>calls.log
		printf '{"outbounds":[{"tag":"direct"},{"tag":"proxy1"}]}\n' ;;
	xapi-tool:routing-replace-rules:--server)
		return "$xapi_replace_rc" ;;
	xray:api:adrules)
		echo adrules >>calls.log
		return 0 ;;
	*) return 1 ;;
	esac
}
hot_list_outbounds fast.tags
diff -u <(printf '%s\n' direct proxy1) fast.tags
[[ $(grep -c '^lso$' calls.log || true) -eq 0 ]]
xapi_list_ok=no
hot_list_outbounds fallback.tags
[[ $(grep -c '^lso$' calls.log || true) -eq 1 ]]

xapi_replace_rc=0
hot_replace_rules next.json
[[ $(grep -c '^adrules$' calls.log || true) -eq 0 && $(grep -c '^check$' calls.log || true) -eq 1 ]]
xapi_replace_rc=3
hot_replace_rules next.json
[[ $(grep -c '^adrules$' calls.log || true) -eq 1 && $(grep -c '^check$' calls.log || true) -eq 2 ]]
xapi_replace_rc=4
if hot_replace_rules next.json; then exit 1; fi
[[ $(grep -c '^adrules$' calls.log || true) -eq 1 && $(grep -c '^check$' calls.log || true) -eq 2 ]]
xapi_replace_rc=1
if hot_replace_rules next.json; then exit 1; fi
[[ $(grep -c '^adrules$' calls.log || true) -eq 1 && $(grep -c '^check$' calls.log || true) -eq 2 ]]
echo 'Verified batch addition, rejected calls, lost replies, tag ownership, and xapi-tool fast paths'
