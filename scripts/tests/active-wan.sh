#!/usr/bin/env bash
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
. "$repo/fancyss/scripts/ss_wan.sh"
declare -A settings=([wans_dualwan]="wan usb" [wan0_primary]=1 [wan0_proto]=pppoe [wan0_ifname]=eth3 [wan0_pppoe_ifname]=ppp0 [wan0_dns]="192.0.2.53" [wan1_ifname]=usb0 [wan1_dns]="::1 0.0.0.0 203.0.113.53 203.0.113.53 2001:db8::53" [wan1_ipaddr]=198.51.100.12)
nvram() { printf '%s\n' "${settings[$2]-}"; }
ip() {
	case "$*" in
	'-4 route get 1.1.1.1') [ -z "$route" ] || echo "1.1.1.1 via 198.51.100.1 dev $route" ;;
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
