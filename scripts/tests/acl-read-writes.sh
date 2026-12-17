#!/usr/bin/env bash
# Verify the shell's write boundary, including lookups from stale subshells.
set -eo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir db
source "$repo/fancyss/scripts/ss_common_util.sh"
for fn in normalize_acl_match_mode get_acl_match_mode normalize_acl_mac is_valid_acl_mac acl_is_cidr_rule get_acl_host_ip get_arp_mac_by_ip resolve_acl_mac \
    is_valid_acl_source is_acl_rule_complete list_acl_rule_indexes get_acl_rule_indexes clear_acl_fields cleanup_acl_rule prepare_acl_rules; do
    sed -n "/^$fn() {/,/^}/p" "$repo/fancyss/scripts/ss_base.sh"
done | sed "s#/var/lock/fancyss-acl-mac.lock#$tmp/mac.lock#g" >functions.sh
source ./functions.sh
source <(sed -n '/^fss_cleanup_acl_default_port_keys() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh")
dbus() {
    case $1 in
    get) [[ ! -f db/$2 ]] || cat "db/$2" ;;
    list) local f; for f in db/"$2"*; do [[ ! -f $f ]] || printf '%s=%s\n' "${f#db/}" "$(cat "$f")"; done ;;
    set) printf '%s' "${2#*=}" >"db/${2%%=*}"; printf 'SET %s\n' "${2%%=*}" >>writes ;;
    remove) rm -f "db/$2"; printf 'REMOVE %s\n' "$2" >>writes ;;
    esac
}
rowfield() { printf '%s' "$2" >"db/$1"; export "$1=$2"; }
mac=02:11:22:33:44:55
rowfield ss_acl_ip_1 192.0.2.1
rowfield ss_acl_mode_1 2
rowfield ss_acl_port_1 all
rowfield ss_acl_mode_2 0
rowfield ss_acl_ip_3 192.0.2.0/24
rowfield ss_acl_mode_3 0
rowfield ss_acl_port_3 all
rowfield ss_acl_mac_3 "$mac"
rowfield ss_acl_default_port 443
arp() { echo '? (192.0.2.1) at 00:00:00:00:00:00'; }
ip() { [[ ! -f neighbor ]] || echo "192.0.2.1 dev br0 lladdr $mac STALE"; }
: >writes
[[ $(get_acl_rule_indexes | xargs) = '1 3' ]]
if resolve_acl_mac 1; then exit 1; fi
if resolve_acl_mac 3; then exit 1; fi
[[ ! -s writes && -f db/ss_acl_mode_2 && -f db/ss_acl_mac_3 ]]
touch neighbor
for i in {1..8}; do (resolve_acl_mac 1 >"result.$i") & done
wait
for i in {1..8}; do [[ $(cat "result.$i") = "$mac" ]]; done
diff -u <(echo 'SET ss_acl_mac_1') writes
# The outer shell still has no ss_acl_mac_1. The learned value survives an expired neighbor.
rm neighbor
[[ $(resolve_acl_mac 1) = "$mac" ]]
[[ $(wc -l <writes) = 1 ]]
prepare_acl_rules
[[ ! -f db/ss_acl_mode_2 && ! -f db/ss_acl_mac_3 && ! -f db/ss_acl_default_port ]]
[[ $(dbus get ss_acl_default_ports) = 443 ]]
diff -u <(printf '%s\n' 'SET ss_acl_mac_1' 'SET ss_acl_default_ports' 'REMOVE ss_acl_default_port' 'REMOVE ss_acl_mode_2' 'REMOVE ss_acl_mac_3') writes
rowfield ss_acl_mac_1 '02:AB:CD:EF:11:22'
: >writes
[[ $(resolve_acl_mac 1) = '02:ab:cd:ef:11:22' && ! -s writes ]]
# An old snapshot must not save its neighbor into a row repurposed by another writer.
unset ss_acl_mac_1;rm db/ss_acl_mac_1
printf '%s' '192.0.2.99' >db/ss_acl_ip_1
touch neighbor
if resolve_acl_mac 1; then exit 1; fi
[[ ! -s writes ]]
echo 'Read-only ACL enumeration, first MAC learning, concurrency and explicit cleanup passed'
