#!/bin/sh
# B19. Called only on the B15 test link. No production cache or daemon.
od_smartdns_configure() {
	local path="$1" bind="$2" fdns="198.51.100.99" six=0 name
	if [ "$od_front" != "$od_backend" ]; then fdns="2001:db8:15:2::2"; fi
	jq -e '.v6!=null' ./dual/dual.json >/dev/null && six=1
	printf '%s\n' health.test direct.test local.od.test only.test >chn || return 1
	printf '%s\n' gfw.test >gfw || return 1
	printf '%s\n' node.test node.od.test >node_direct.list || return 1
	printf '%s\n' bootstrap.test bootstrap.od.test >airport_dns_a.list || return 1
	printf '%s\n' airport.test airport.od.test >airport_1.list || return 1
	printf '%s\n' white.test white.od.test >white_list.list || return 1
	printf '%s\n' black.test >black_list.list || return 1
	printf '%s\n' router.test >rotlist.list || return 1
	printf '%s\n' ads.test >block_list.list || return 1
	{
		echo "bind $bind:$od_backend"
		echo "bind-tcp $bind:$od_backend"
		echo "log-file $path/smart.log"
		echo 'log-level info'
		echo 'speed-check-mode none'
		echo 'dualstack-ip-selection no'
		echo 'cache-size 128'
		echo 'cache-persist yes'
		echo "cache-file $path/dns.cache"
		echo 'prefetch-domain no'
		echo 'serve-expired no'
		echo 'proxy-server socks5://127.0.0.1:39456 -name fancy_proxy'
		smartdns_append_server_line ./upstreams udp 198.51.100.99 39556 "" "" "-group chn" 0 || return 1
		smartdns_append_server_line ./upstreams tcp "$fdns" 39555 "" "" "-group gfw -exclude-default-group" 1 || return 1
		smartdns_append_server_line ./upstreams udp 198.51.100.99 39556 "" "" "-group airport_1 -exclude-default-group" 0 || return 1
		cat ./upstreams || return 1
		echo "domain-set -name chnlist -file $path/chn"
		echo "domain-set -name gfwlist -file $path/gfw"
		for name in node_direct airport_dns_a airport_1 white_list black_list rotlist block_list; do
			echo "domain-set -name $name -file $path/$name.list"
		done
		# only.test is both a suffix in chnlist and a full: OD match.
		echo 'domain-rules /domain-set:chnlist/ -c none -n chn'
		if [ "$six" != 1 ]; then echo 'address /domain-set:chnlist/-6'; fi
		for name in node_direct airport_dns_a airport_1 white_list; do
			if [ "$name" = airport_1 ]; then
				echo "domain-rules /domain-set:$name/ -p #4:-,#6:- -c none -n airport_1"
			else
				echo "domain-rules /domain-set:$name/ -p #4:-,#6:- -c none -n chn"
			fi
			echo "address /domain-set:$name/-6"
		done
		for name in gfwlist black_list rotlist; do
			echo "domain-rules /domain-set:$name/ -c none -n gfw"
			if [ "$six" != 1 ]; then echo "address /domain-set:$name/#6"; fi
		done
		echo 'address /domain-set:block_list/#'
	} >dns.conf || return 1
	od_joint_fixture || return 1
	smartdns_attach_ondemand "$path/dns.conf" "$path/ondemand" "$path/dual/dual.json" "$path/dns-core" "$six"
}

od_smartdns_refresh() {
	local enabled=0
	[ "$six" != true ] || enabled=1
	sed 's/^cache-size 128$/cache-size 256/' dns.conf >dns.next || return 1
	smartdns_attach_ondemand "$root/dns.next" "$root/ondemand" "$root/dual/dual.json" "$root/dns-core" "$enabled"
}
