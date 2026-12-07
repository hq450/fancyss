#!/usr/bin/env bash
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
. "$repo/fancyss/scripts/ss_wan.sh"
declare -A settings=([wans_dualwan]="wan usb" [wan0_primary]=1 [wan0_proto]=pppoe [wan0_ifname]=eth3 [wan0_pppoe_ifname]=ppp0 [wan0_dns]="192.0.2.53" [wan1_ifname]=usb0 [wan1_dns]="::1 0.0.0.0 203.0.113.53 203.0.113.53 2001:db8::53" [wan1_ipaddr]=198.51.100.12)
nvram() { printf '%s\n' "${settings[$2]-}"; }
ip() {
	case "$*" in
	'-4 route get 1.1.1.1') [ -z "$route" ] || echo "1.1.1.1 via 198.51.100.1 dev $route" ;;
	'-6 route get 2400:3200::1') [ -n "${route6:-}" ] || return 1; echo "2400:3200::1 dev $route6" ;;
	'-6 route show default') echo 'default dev ppp0' ;;
	'-4 addr show dev ppp0') echo '    inet 192.0.2.5 peer 192.0.2.1/32' ;;
	esac
}
for invalid in 0.0.0.0 127.0.0.2 224.0.1.1 192.0.2.256 $'192.0.2.1\n192.0.2.2'; do
	if fss_wan_ipv4 "$invalid"; then exit 1; fi
done
route=usb0
fss_wan_refresh
[[ $FSS_WAN_UNIT == 1 && $FSS_WAN_IF == usb0 && $FSS_WAN_ADDR == 198.51.100.12 && -z $FSS_WAN6_IF ]]
[[ $(fss_wan_dns_slot 1) == 203.0.113.53 && $(fss_wan_dns_slot 2) == 2001:db8::53 && -z $(fss_wan_dns_slot 3) ]]
settings[wan1_dns]=''; settings[wan_dns]=198.51.100.53
fss_wan_refresh
[[ -z $FSS_WAN_DNS ]]
route=ppp0; settings[wan0_primary]=0; settings[wan1_primary]=1
fss_wan_refresh
[[ $FSS_WAN_UNIT == 0 && $FSS_WAN6_IF == ppp0 && $FSS_WAN_ADDR == 192.0.2.5 && $FSS_WAN_DNS == 192.0.2.53 ]]
route=''; fss_wan_refresh
[[ $FSS_WAN_UNIT == 1 ]]
settings[wans_dualwan]='wan none'; settings[wan0_dns]=''
fss_wan_refresh
[[ $FSS_WAN_UNIT == 0 && $FSS_WAN_DNS == 198.51.100.53 ]]
# DHCPv6 and RA publish per-WAN DNS independently of the IPv4 DNS slots.
settings[wans_dualwan]='wan usb'; route=ppp0
settings[ipv6_service]=dhcp6; settings[ipv6_dnsenable]=1
settings[ipv61_service]=dhcp6; settings[ipv61_dnsenable]=1
settings[ipv6_get_dns]='fe80::1 ::1 Ff02::1 ::ffff:c000:201 0:0:0:0:0:ffff:c000:201 2001:DB8::53 2001:0db8:0:0:0:0:0:0053'
settings[wan0_dns]='192.0.2.53 192.0.2.54 2001:db8::54'
settings[ipv61_get_dns]='fd00::77'
fss_wan_refresh
[[ $(fss_wan_dns_slot 1) == 192.0.2.53 && $(fss_wan_dns_slot 2) == 192.0.2.54 ]]
[[ $(fss_wan_dns_slot v6_1) == 2001:db8::53 && $(fss_wan_dns_slot v6_2) == 2001:db8::54 ]]
sig=$(fss_wan_signature)
settings[ipv6_get_dns]='2001:db8::99'; fss_wan_refresh
[[ $(fss_wan_signature) != "$sig" && $(fss_wan_dns_upstream v6_1) == 2001:db8::99 ]]
route6=usb0; fss_wan_refresh
[[ $FSS_WAN_UNIT == 0 && $(fss_wan_dns_upstream v6_2) == fd00::77 && -z $(fss_wan_dns_slot v6_2) ]]
route=usb0; route6=ppp0; fss_wan_refresh
[[ $FSS_WAN_UNIT == 1 && $(fss_wan_dns_upstream v6_1) == 2001:db8::99 ]]
route6=usb0; settings[ipv61_dnsenable]=0; settings[wan1_dns]='203.0.113.53 203.0.113.54'; fss_wan_refresh
[[ -z $FSS_WAN_DNS6 && $(fss_wan_dns_upstream v6_2) == 203.0.113.54 ]]
settings[wan1_dns]=''; settings[ipv61_service]=disabled; settings[ipv61_dnsenable]=1; fss_wan_refresh
[[ -z $FSS_WAN_DNS6 && $(fss_wan_dns_upstream v6_1) == 223.5.5.5 && $(fss_wan_dns_upstream v6_2) == 223.6.6.6 ]]
# Reuse the same persisted selection across a changed DHCPv6 lease. Its cached
# SmartDNS rows must contain the new address, including when recovering from IPv4.
(
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	source <(sed "s|/tmp/fss_smartdns_items_|$tmp/items_|g" "$repo/fancyss/scripts/ss_base_dns.sh")
	run() { "$@"; }
	base64_decode() { base64 -d; }
	ss_basic_add_ispdns=1
	ss_basic_smrt_chn_dns=$(smartdns_store_json_value '{"version":1,"items":[{"id":"isp_udp_v6_2","kind":"isp","slot":"v6_2","proto":"udp","isp":1}]}')
	smartdns_validate_group_value chn "$ss_basic_smrt_chn_dns"
	if smartdns_validate_group_value gfw "$ss_basic_smrt_chn_dns"; then exit 1; fi
	check_row() {
		local row
		row=$(smartdns_group_items_tsv chn | tr '\037' '\t' | cut -f1,7,12)
		[[ $row == $'isp_udp_v6_2\t'"$1"$'\t'"$2" ]]
	}
	check_row 223.6.6.6 ipv4
	settings[ipv61_service]=dhcp6; fss_wan_refresh
	check_row fd00::77 ipv6
	settings[ipv61_get_dns]='fd00::77 fd00::78'; fss_wan_refresh
	check_row fd00::78 ipv6
)
FSS_WAN_IF=lo; FSS_WAN6_IF=''
ping() { [[ "$1 $2" == '-I lo' && $icmp == yes ]]; }
fss_wan_curl() {
	case "${!#}" in
	http://*) printf '%s' "$http" ;;
	https://223.5.5.5/*) printf '%s' "$doh" ;;
	*) return 1 ;;
	esac
}
icmp=yes; http=200; doh='{}'
[[ $(fss_wan_probe 4) == ICMP* ]]
icmp=no; http=204
[[ $(fss_wan_probe 4) == 'HTTP 204 (lo)' ]]
for http in 200 302 000; do
	if fss_wan_probe 4; then exit 1; fi
done
doh='{"Status":0,"Answer":[{"type":1,"data":"192.0.2.1"}]}'
[[ $(fss_wan_probe 4) == 'HTTPS DNS (lo)' ]]
if fss_wan_probe 6; then exit 1; fi
echo 'Active WAN route, address, DNS slots and bound connectivity probes passed'
