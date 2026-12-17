#!/usr/bin/env bash
# Exercise the production rule builder without installing firewall rules.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
    for fn in normalize_acl_match_mode get_acl_match_mode is_valid_acl_mac normalize_acl_mac get_acl_rule_label; do
        sed -n "/^${fn}() {/,/^}/p" "$repo/fancyss/scripts/ss_base.sh"
    done
    for fn in fss_ipt_exec dns_hijack_control; do
        sed -n "/^${fn}() {/,/^}/p" "$repo/fancyss/scripts/ss_iptables.sh"
    done
} > "$tmp/rules.sh"
source "$tmp/rules.sh"

VLAN_INDEXS="0 97 98"
ss_acl_mode_1=0
echo_date() { :; }
get_acl_rule_indexes() { echo 1; }
get_acl_source_rule4() { echo '-s 192.0.2.8'; }
get_acl_source_rule6() { echo '-m mac --mac-source 02:00:00:00:00:08'; }
ss_acl_ip_1=192.0.2.8
ifconfig() {
    case "$1" in
        br0) echo '          inet addr:192.0.2.1  Bcast:192.0.2.255';;
        br97) echo '          inet addr:198.51.100.1  Bcast:198.51.100.255';;
    esac
}
ip() {
    case "$*" in
        '-6 addr show dev br0 scope global') echo '    inet6 fd00::1/64 scope global';;
        '-6 addr show dev br98 scope global') echo '    inet6 fd98::1/64 scope global';;
    esac
}
record_rule() {
    local cmd="$1" table="$3" action="$4" chain="$5"
    shift 5
    local spec="$cmd $table $chain $*"
    case "$action" in
        -C) grep -Fqx -- "$spec" "$tmp/inserted";;
        -I) echo "$spec" >> "$tmp/inserted";;
        -A) echo "$spec" >> "$tmp/appended";;
        *) return 1;;
    esac
}
iptables() { record_rule iptables "$@"; }
ip6tables() { record_rule ip6tables "$@"; }

touch "$tmp/inserted" "$tmp/appended"
mangle=1
ss_basic_dns_hijack=0
dns_hijack_control 4
dns_hijack_control 6
[[ ! -s "$tmp/inserted" && ! -s "$tmp/appended" ]]

ss_basic_dns_hijack=1
mangle=0
dns_hijack_control 4
dns_hijack_control 6
[[ ! -s "$tmp/inserted" && -s "$tmp/appended" ]]

: > "$tmp/appended"
mangle=1
dns_hijack_control 4
dns_hijack_control 6
cat >"$tmp/expected" <<'EOF'
iptables mangle SHADOWSOCKS -i br0 -p udp --dport 53 -j RETURN
iptables mangle SHADOWSOCKS -i br97 -p udp --dport 53 -j RETURN
ip6tables mangle SHADOWSOCKS6 -i br0 -p udp --dport 53 -j RETURN
ip6tables mangle SHADOWSOCKS6 -i br98 -p udp --dport 53 -j RETURN
EOF
diff -u "$tmp/expected" "$tmp/inserted"
cat >"$tmp/expected" <<'EOF'
iptables nat SHADOWSOCKS_DNS_0 -s 192.0.2.8 -p udp -j RETURN
iptables nat SHADOWSOCKS_DNS_0 -p udp -j DNAT --to 192.0.2.1:53
iptables nat SHADOWSOCKS_DNS_97 -s 192.0.2.8 -p udp -j RETURN
iptables nat SHADOWSOCKS_DNS_97 -p udp -j DNAT --to 198.51.100.1:53
ip6tables nat SHADOWSOCKS6_DNS_0 -m mac --mac-source 02:00:00:00:00:08 -p udp -j RETURN
ip6tables nat SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to-destination [fd00::1]:53
ip6tables nat SHADOWSOCKS6_DNS_98 -m mac --mac-source 02:00:00:00:00:08 -p udp -j RETURN
ip6tables nat SHADOWSOCKS6_DNS_98 -p udp -j DNAT --to-destination [fd98::1]:53
EOF
diff -u "$tmp/expected" "$tmp/appended"
dns_hijack_control 4
dns_hijack_control 6
[[ $(wc -l < "$tmp/inserted") -eq 4 ]]
# An unsuccessful exemption must be reported to the firewall initializer.
: > "$tmp/inserted"
iptables() {
    if [[ $3 == -I ]]; then return 1; fi
    record_rule iptables "$@"
}
if dns_hijack_control 4; then exit 1; fi
echo 'LAN DNS rule generation passed'
