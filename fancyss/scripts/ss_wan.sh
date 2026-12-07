#!/bin/sh
# Resolve one WAN snapshot per application of the configuration. The routing
# decision wins over a primary flag that wanduck has not yet updated.
fss_wan_iface() {
	local prefix="wan${1}_" phy gw ppp proto
	phy=$(nvram get "${prefix}ifname"); gw=$(nvram get "${prefix}gw_ifname")
	proto=$(nvram get "${prefix}proto")
	case "$proto" in
	pppoe|pptp|l2tp)
		ppp=$(nvram get "${prefix}pppoe_ifname")
		[ -n "$ppp" ] || { [ "$gw" = "$phy" ] || ppp=$gw; }
		printf '%s\n' "${ppp:-ppp$1}" ;;
	*) printf '%s\n' "${gw:-$phy}" ;;
	esac
}

fss_wan_ipv4() {
	printf '%s\n' "$1" | awk -F. 'NR!=1 || NF!=4 || $1+0==0 || $1==127 || $1>=224 {exit 1}
		{for(i=1;i<=4;i++) if($i!~/^[0-9]+$/ || length($i)>3 || $i+0>255) exit 1}'
}

fss_wan_dns_list() {
	# Firmware values can contain a mixture of address families and empty slots.
	awk -v family="${1:-any}" '
	function v4(s, a,i) {
		if (split(s,a,".")!=4 || a[1]+0==0 || a[1]+0==127 || a[1]+0>=224) return 0
		for(i=1;i<=4;i++) if(a[i]!~/^[0-9]+$/ || length(a[i])>3 || a[i]+0>255) return 0
		return 1
	}
	function v6(s, a,i,n,shortened,hex) {
		if(s !~ /:/ || s ~ /[^:0-9a-fA-F]/ || s ~ /:::/ || s ~ /::.*::/ || s ~ /^:[^:]/ || s ~ /[^:]:$/) return 0
		hex=s; gsub(/:/,"",hex)
		if(hex ~ /^0*$/ || (hex ~ /^0*1$/ && s ~ /:0*1$/)) return 0
		shortened=(s ~ /::/); if(!shortened && (s ~ /^:/ || s ~ /:$/)) return 0
		n=split(s,a,":"); for(i=1;i<=n;i++) if(length(a[i])>4) return 0
		gsub(/::/," ",s); gsub(/:/," ",s); n=split(s,a," ")
		return shortened ? n<8 : n==8
	}
	# Expand the groups only for comparison; preserve the spelling from the lease.
	function v6key(s, sides,left,right,n,m,i,k,group) {
		if(!v6(s)) return ""
		if(index(s,"::")) {
			split(s,sides,"::"); n=split(sides[1],left,":"); m=split(sides[2],right,":")
		} else { n=split(s,left,":"); m=0 }
		for(i=1;i<=8;i++) {
			group=(i<=n ? left[i] : (i>8-m ? right[i-8+m] : ""))
			k=k substr("0000",1,4-length(group)) group
		}
		return k
	}
	{for(i=1;i<=NF;i++) {
		if (family=="6") {
			addr=tolower($i)
			# The backends need an unambiguous unicast upstream. Link-local
			# RDNSS needs an interface scope, which these slots cannot encode.
			key=v6key(addr)
			if(key!="" && key !~ /^(ff|fe[89ab]|00000000000000000000ffff)/ && !seen[key]++) print addr
		} else if((v4($i)||v6($i)) && !seen[$i]++) print $i
	}}'
}

# ASUS odhcp6c records DHCPv6 RDNSS or RA_DNS under ipv6_get_dns
# (ipv61_get_dns on WAN1). resolv.conf can instead point back to dnsmasq.
fss_wan_learned_dns6() {
	local unit="$1" prefix=ipv6
	[ "$unit" = 0 ] || prefix="ipv6${unit}"
	case "$(nvram get "${prefix}_service")" in dhcp6|ipv6pt|flets) ;; *) return 0 ;; esac
	[ "$(nvram get "${prefix}_dnsenable")" = 1 ] || return 0
	{
		nvram get "${prefix}_get_dns"
		# Some WANs also include IPv6 in their regular automatic DNS list.
		if [ "$(nvram get "wan${unit}_dnsenable_x")" != 0 ]; then nvram get "wan${unit}_dns"; fi
	} | fss_wan_dns_list 6
}

fss_wan_refresh() {
	local if0 if1="" dual primary dev routes prefix field values
	if0=$(fss_wan_iface 0)
	dual=$(nvram get wans_dualwan)
	case "$dual" in *" none") ;; *) if1=$(fss_wan_iface 1) ;; esac
	primary=$(nvram get wan_primary)
	if [ "$(nvram get wan1_primary)" = 1 ]; then primary=1
	elif [ "$(nvram get wan0_primary)" = 1 ]; then primary=0; fi
	[ "$primary" = 1 ] && [ -n "$if1" ] || primary=0
	FSS_WAN_UNIT=$primary
	# Route-get also handles policy routing and the kernel-selected ECMP hop.
	routes=$(ip -4 route get 1.1.1.1 2>/dev/null; ip -4 route show default 2>/dev/null)
	for dev in $(printf '%s\n' "$routes" | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}'); do
		if [ "$dev" = "$if0" ] && [ "$dev" = "$if1" ]; then break; fi
		if [ "$dev" = "$if0" ]; then FSS_WAN_UNIT=0; break; fi
		if [ "$dev" = "$if1" ]; then FSS_WAN_UNIT=1; break; fi
	done
	FSS_WAN_IF=$if0; [ "$FSS_WAN_UNIT" != 1 ] || FSS_WAN_IF=$if1
	prefix="wan${FSS_WAN_UNIT}_"
	FSS_WAN_ADDR=$(ip -4 addr show dev "$FSS_WAN_IF" 2>/dev/null | awk '$1=="inet"{split($2,a,"/"); print a[1];exit}')
	if ! fss_wan_ipv4 "$FSS_WAN_ADDR"; then
		FSS_WAN_ADDR=$(nvram get "${prefix}ipaddr")
		fss_wan_ipv4 "$FSS_WAN_ADDR" || FSS_WAN_ADDR=""
	fi
	FSS_WAN_DNS=""
	for field in "${prefix}dns" "${prefix}dns_r" "${prefix}xdns"; do
		values=$(nvram get "$field" | fss_wan_dns_list)
		[ -z "$values" ] || { FSS_WAN_DNS=$values; break; }
	done
	# Some single-WAN firmware only populates the unnumbered DNS field.
	if [ -z "$FSS_WAN_DNS" ] && [ "$FSS_WAN_UNIT" = 0 ] && [ -z "$if1" ]; then
		FSS_WAN_DNS=$(nvram get wan_dns | fss_wan_dns_list)
	fi
	routes=$(ip -6 route get 2400:3200::1 2>/dev/null || ip -6 route show default 2>/dev/null)
	FSS_WAN6_IF=$(printf '%s\n' "$routes" | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1);exit}}')
	local unit6=$FSS_WAN_UNIT
	if [ -n "$FSS_WAN6_IF" ] && [ -n "$if1" ]; then
		case "$FSS_WAN6_IF" in
		"$FSS_WAN_IF"|"$(nvram get "${prefix}ifname")") ;;
		"$if0"|"$(nvram get wan0_ifname)"|v6tun0) unit6=0 ;;
		"$if1"|"$(nvram get wan1_ifname)"|v6tun1) unit6=1 ;;
		esac
	fi
	FSS_WAN_DNS6=$(fss_wan_learned_dns6 "$unit6")
	case "$FSS_WAN6_IF" in
	"$FSS_WAN_IF"|"$(nvram get "${prefix}ifname")"|v6tun"$FSS_WAN_UNIT") ;;
	*) FSS_WAN6_IF="" ;;
	esac
}

fss_wan_dns_slot() {
	[ -n "${FSS_WAN_UNIT:-}" ] || fss_wan_refresh
	case "$1" in
	1|2) printf '%s\n' "$FSS_WAN_DNS" | sed -n "${1}p" ;;
	v6_1|v6_2) printf '%s\n' "$FSS_WAN_DNS6" | sed -n "${1#v6_}p" ;;
	esac
}

fss_wan_dns_upstream() {
	local addr slot="$1"
	addr=$(fss_wan_dns_slot "$slot")
	case "$slot" in
	v6_1|v6_2)
		[ -n "$addr" ] || addr=$(fss_wan_dns_slot v6_1)
		slot=${slot#v6_}
		[ -n "$addr" ] || addr=$(fss_wan_dns_slot "$slot") ;;
	esac
	case "$slot" in
	1) printf '%s\n' "${addr:-223.5.5.5}" ;;
	2) printf '%s\n' "${addr:-223.6.6.6}" ;;
	*) return 1 ;;
	esac
}

fss_wan_signature() {
	# A re-established PPP session may have the same name, address and DNS.
	local idx="" ip6=""
	[ ! -r "/sys/class/net/$FSS_WAN_IF/ifindex" ] || read -r idx <"/sys/class/net/$FSS_WAN_IF/ifindex"
	[ -z "$FSS_WAN6_IF" ] || ip6=$(ip -6 addr show dev "$FSS_WAN6_IF" scope global 2>/dev/null | awk '$1=="inet6"{print $2;exit}')
	printf '%s\n' "$FSS_WAN_UNIT" "$FSS_WAN_IF" "$idx" "$FSS_WAN_ADDR" "$(nvram get "wan${FSS_WAN_UNIT}_gateway")" "$FSS_WAN_DNS" "$FSS_WAN_DNS6" "$FSS_WAN6_IF" "$ip6" | md5sum | awk '{print $1}'
}

fss_wan_curl() {
	local family="$1" dev="$FSS_WAN_IF" bin=/koolshare/bin/curl-fancyss
	shift
	[ "$family" != 6 ] || dev="$FSS_WAN6_IF"
	[ -n "$dev" ] && [ -d "/sys/class/net/$dev" ] || return 1
	[ -x "$bin" ] || bin=curl
	env -i PATH="$PATH" "$bin" -q "-$family" --noproxy '*' --interface "if!$dev" "$@"
}

fss_wan_probe() {
	local family="$1" dev="$FSS_WAN_IF" tool=ping targets="223.5.5.5 119.29.29.29 8.8.8.8" target url code
	if [ "$family" = 6 ]; then
		dev=$FSS_WAN6_IF; tool=ping6; targets="2400:3200::1 2402:4e00:: 2001:4860:4860::8888"
	fi
	[ -n "$dev" ] && [ -d "/sys/class/net/$dev" ] || return 1
	for target in $targets; do
		if "$tool" -I "$dev" -c 1 -w 1 "$target" >/dev/null 2>&1; then
			echo "ICMP $target ($dev)"; return 0
		fi
	done
	for url in http://connectivitycheck.platform.hicloud.com/generate_204 http://connect.rom.miui.com/generate_204; do
		code=$(fss_wan_curl "$family" -fsS --connect-timeout 2 --max-time 3 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null) &&
			[ "$code" = 204 ] && { echo "HTTP 204 ($dev)"; return 0; }
	done
	# The local resolver may still be starting. Use a literal HTTPS endpoint,
	# validate the certificate and require a successful DNS response.
	target=223.5.5.5; [ "$family" != 6 ] || target='[2400:3200::1]'
	local reply
	reply=$(fss_wan_curl "$family" -fsS --connect-timeout 2 --max-time 3 "https://$target/resolve?name=example.com&type=A" 2>/dev/null) || return 1
	printf '%s' "$reply" | jq -e '.Status==0 and any(.Answer[]?; .type==1)' >/dev/null 2>&1 &&
		{ echo "HTTPS DNS ($dev)"; return 0; }
	return 1
}
