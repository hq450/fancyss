#!/usr/bin/env bash
# B29. Run as an ordinary user in a disposable user namespace.
set -eu
if [[ $(id -u) != 0 ]]; then exec unshare -Urn bash "$0"; fi
repo=$(cd "$(dirname "$0")/../.." && pwd)
src=$repo/fancyss/scripts
umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
KSROOT=$tmp
profile_root=$tmp/events
mkdir -p bin configs/fancyss/shunt-ledger locks
touch configs/fancyss/shunt-ledger/state.json
sed "s|/var/lock/|$tmp/locks/|g" "$src/ss_shunt_catalog.sh" >catalog.sh
. ./catalog.sh
dbus() {
    case "$2" in
        fss_node_current) echo 1 ;;
        fss_node_failover_backup) echo 2 ;;
        fss_node_failover_identity) echo backup ;;
        *) return 1 ;;
    esac
}
cat >bin/node-tool <<'SH'
#!/bin/sh
case "$1" in
    shunt-journal)
        jq -ce '
            if .op == "catalog-usage" then
                {ok:true,inUse:(.query.identity=="saved" or .query.identity=="paused"),report:{hits:[],separate:false}}
            elif .op == "archive-load" then
                {ok:true,appliedRev:1,savedRev:1,
                 appliedProfiles:{devices:[{id:"d1",enabled:true,default_target:{kind:"node",node_id:"3",identity:"saved"},rules:[]}],remaining_xray:{rules:[]},node_groups:[]},
                 profiles:{devices:[{id:"d1",enabled:true,default_target:{kind:"node",node_id:"3",identity:"saved"},rules:[]}],remaining_xray:{rules:[]},node_groups:[]}}
            else error("unexpected op") end' ;;
    node2json)
        echo '[{"_id":1,"_identity":"main"},{"_id":2,"_identity":"backup"},{"_id":3,"_identity":"saved"},
        {"_id":4,"_identity":"paused"},{"_id":5,"_identity":"relay"},{"_id":6,"_identity":"free"},
        {"_id":7,"_identity":"chain","type":"10","chain_relay_id":"5","chain_relay_identity":"relay"}]' ;;
    delete-node)
        echo "$*" >>mutations
        echo 'removed: 1' ;;
    *) exit 1 ;;
esac
SH
chmod +x bin/node-tool
for pair in '1 main' '2 backup' '3 saved' '4 paused' '5 relay' '6 recycled'; do
    if fss_catalog_delete $pair; then exit 1; fi
done
test ! -e mutations
(flock -x 6; if fss_catalog_delete 6 free; then exit 1; fi) 6>locks/fancyss.lock
test ! -e mutations
fss_catalog_delete 6 free
[[ $(cat mutations) = 'delete-node --ids 6 --identity free' ]]
[[ $(cat events/catalog.event) = nodes ]]
rm events/catalog.event
# Archive-only (upgraded while disabled, no state.json yet): must still inspect archive.json refs and allow deleting unreferenced nodes.
rm -f configs/fancyss/shunt-ledger/state.json
echo '{}' >configs/fancyss/shunt-ledger/archive.json
rm -f mutations
fss_catalog_usage node 3 saved | jq -e '.ok and .inUse==true and (.report.hits|length)==1 and .report.hits[0].cardId=="d1"' >/dev/null
fss_catalog_usage node 6 free | jq -e '.ok and .inUse==false and (.report.hits|length)==0' >/dev/null
if fss_catalog_delete 3 saved; then exit 1; fi
test ! -e mutations
fss_catalog_delete 6 free
[[ $(cat mutations) = 'delete-node --ids 6 --identity free' ]]
test ! -e events/catalog.event
# Stopped state (ss_basic_enable=0): allow deleting any node (main, shunt-referenced, chain-referenced, failover)
# while still rejecting mismatched identity; deleting current node clears main slot via single-key dbus remove calls.
dbus() {
    case "$1" in
        get)
            case "$2" in
                ss_basic_enable) echo 0 ;;
                fss_node_current) echo 1 ;;
                ssconf_basic_node) echo 1 ;;
                fss_node_failover_backup) echo 2 ;;
                fss_node_failover_identity) echo backup ;;
                *) return 1 ;;
            esac ;;
        set|remove)
            [ "$#" -eq 2 ] || { echo "multi-arg dbus $*" >&2; return 1; }
            echo "$1 $2" >>dbus_ops ;;
        *) return 1 ;;
    esac
}
cat >bin/node-tool <<'SH'
#!/bin/sh
case "$1" in
    shunt-journal)
        jq -ce '
            if .op == "archive-load" then
                {ok:true,appliedRev:1,savedRev:1,
                 appliedProfiles:{devices:[{id:"d1",enabled:true,default_target:{kind:"node",node_id:"3",identity:"saved"},rules:[]}],remaining_xray:{rules:[]},node_groups:[]},
                 profiles:{devices:[{id:"d1",enabled:true,default_target:{kind:"node",node_id:"3",identity:"saved"},rules:[]}],remaining_xray:{rules:[]},node_groups:[]}}
            else error("unexpected op") end' ;;
    node2json)
        echo '[{"_id":1,"_identity":"main"},{"_id":2,"_identity":"backup"},{"_id":3,"_identity":"saved"},
        {"_id":5,"_identity":"relay"},{"_id":7,"_identity":"chain","type":"10","chain_relay_id":"5","chain_relay_identity":"relay"}]' ;;
    delete-node)
        echo "$*" >>mutations
        echo 'removed: 1' ;;
    *) exit 1 ;;
esac
SH
chmod +x bin/node-tool
rm -f mutations dbus_ops
if fss_catalog_delete 1 wrong_identity; then exit 1; fi
test ! -e mutations
fss_catalog_delete 1 main
[[ $(cat mutations) = 'delete-node --ids 1 --identity main' ]]
grep -qx 'remove fss_node_current' dbus_ops
grep -qx 'remove fss_node_current_identity' dbus_ops
grep -qx 'remove ssconf_basic_node' dbus_ops
! grep -q '^set fss_node_current=' dbus_ops
rm -f mutations dbus_ops
fss_catalog_delete 3 saved
[[ $(cat mutations) = 'delete-node --ids 3 --identity saved' ]]
rm -f mutations dbus_ops
fss_catalog_delete 5 relay
[[ $(cat mutations) = 'delete-node --ids 5 --identity relay' ]]
rm -f mutations dbus_ops
fss_catalog_delete 2 backup
grep -qx 'remove fss_node_failover_backup' dbus_ops
grep -qx 'remove fss_node_failover_identity' dbus_ops
touch configs/fancyss/shunt-ledger/state.json
source <(sed -n '/^sub_sync_chain_shadows_from_plan() {/,/^}/p' "$src/ss_node_subscribe.sh")
fss_chain_sync_identity_shadows() { :; }
printf 'summary\t0\t0\t0\t0\t310\t0\n' >plan
sub_sync_chain_shadows_from_plan plan
test ! -e events/catalog.event
for plan in '1 0 0 0 311 1' '0 1 0 0 310 0' '0 0 1 0 309 1' '0 0 0 1 310 1'; do
    printf 'summary\t%d\t%d\t%d\t%d\t%d\t%d\n' $plan >plan
    sub_sync_chain_shadows_from_plan plan
    test -f events/catalog.event
    rm events/catalog.event
done
echo 'Catalog event and locked deletion checks passed'
