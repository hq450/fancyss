#!/bin/sh
# B18. Called only from cold-run on the isolated B15 link. Never signal
# the system resolver or edit the live conf, caches, or dnsmasq settings.
od_dns_mode() {
	od_dns_path=$(cat ./dns-mode) || return 1
	case "$od_dns_path" in
	direct) od_front=53; od_backend=53 ;;
	forward) od_front=53; od_backend=7913 ;;
	forward-local) od_front=53; od_backend=37913 ;;
	direct-map) od_front=39553; od_backend=39553 ;;
	forward-map) od_front=39553; od_backend=37913 ;;
	*) return 1 ;;
	esac
	od_dns_ports="$od_front"
	if [ "$od_front" != "$od_backend" ]; then od_dns_ports="$od_front,$od_backend"; fi
}

od_dns_free() {
	local restrict="$od_dns_ports"
	if [ "$od_front" = 53 ]; then
		# A stock dnsmasq may be bound to other LAN addresses on port 53.
		# Never share a wildcard socket or the address of the private TAP.
		awk '$2~/^(010200C0|0+):0035$/ && ($4=="0A" || $4=="07"){busy=1}
			END {exit busy}' /proc/net/tcp /proc/net/tcp6 /proc/net/udp /proc/net/udp6 || return 1
		[ "$od_backend" != 53 ] || return 0
		restrict="$od_backend"
	fi
	[ -z "$("$proc" inodes --proto any --ports "$restrict")" ]
}

od_listener() {
	local proto="$1" port="$2"
	if [ "$port" != 53 ]; then cold_listener "$proto" "$port" 4; return; fi
	"$proc" wait --pid "$pid" --proto "${proto}4" --port 53 --timeout-ms 3500 >/dev/null 2>&1 &&
		[ "$("$proc" owners --proto "${proto}4" --ports 53 --pids "$pid")" = "53 $pid" ] &&
		awk '$2=="010200C0:0035" && ($4=="0A" || $4=="07") {n++} END{exit n!=1}' "/proc/net/$proto"
}

# Synthetic lists are scoped to the test slot. Use the real white set,
# so an accidentally inherited proxy rule cannot pass unnoticed.
od_joint_fixture() {
	local white white6 pair
	jq -e '.v4.sets.gfwlist' ./dual/dual.json >/dev/null || return 0
	white=$(jq -er '.v4.sets.white_list' ./dual/dual.json) || return 1
	white6=$(jq -r '.v6.sets.white_list // empty' ./dual/dual.json) || return 1
	printf '%s\n' same.test triple.test gfw.test sub.od.test fullparent.test white.test under.white.test >gfw || return 1
	printf '%s\n' health.test direct.test local.od.test >chn || return 1
	if [ "$od_engine" = smartdns ]; then
		printf '%s\n' white.test white.od.test >white_list.list || return 1
		pair="#4:$white${white6:+,#6:$white6}"
		awk -v p="$pair" '$2=="/domain-set:white_list/" && $1=="domain-rules" {$4=p} {print}' dns.conf >joint.conf
	else
		printf '%s\n' white.test white.od.test >white.list || return 1
		pair="$white${white6:+,$white6}"
		awk -v p="$pair" '{print} $1=="group" && $2=="white" {print "group-ipset " p}' dns.conf >joint.conf
	fi && mv joint.conf dns.conf
}

od_dns_configure() (
	local path="$root/$slot" bind="192.0.2.1" cdns="udp://198.51.100.99#39556"
	local fdns="tcp://198.51.100.99#39555"
	regular ./od-dnsmasq && cp ./od-dnsmasq "$slot/front-core" && chmod 700 "$slot/front-core" || exit 1
	if [ "$od_front" != "$od_backend" ]; then
		bind="127.0.0.1"
		fdns="tcp://2001:db8:15:2::2#39555"
	fi
	if [ "${od_engine:-}" = smartdns ]; then
		cp ./od-smartdns "$slot/dns-core" && chmod 700 "$slot/dns-core" && cd "$path" || exit 1
		od_smartdns_configure "$path" "$bind" || exit 1
	else
		regular ./od-chinadns && cp ./od-chinadns "$slot/dns-core" && chmod 700 "$slot/dns-core" && cd "$path" || exit 1
		printf '%s\n' 'health.test' >chn || exit 1
		printf '%s\n' 'gfw.test' >gfw || exit 1
		printf '%s\n' 'node.test' 'bootstrap.test' >node.list || exit 1
		printf '%s\n' 'airport.test' >airport.list || exit 1
		printf '%s\n' 'white.test' >white.list || exit 1
		printf '%s\n' 'black.test' >black.list || exit 1
		printf '%s\n' 'router.test' >router.list || exit 1
		printf '%s\n' 'ads.test' >ads.list || exit 1
		{
			echo "bind-addr $bind"
			echo "bind-port $od_backend"
			echo "proxy-server socks5://127.0.0.1:39456"
			echo "proxy-group gfw,black,router"
			echo "proxy-protocol tcp,tls,udp"
			echo "china-dns $cdns"
			echo "trust-dns $fdns"
			echo "default-tag chn"
			echo "chnlist-file $path/chn"
			echo "gfwlist-file $path/gfw"
			for group in node airport_1 white black router null; do
				echo "group $group"
				case "$group" in
					node|white) echo "group-dnl $path/$group.list"; echo "group-upstream $cdns" ;;
					airport_1) echo "group-dnl $path/airport.list"; echo "group-upstream $cdns" ;;
					black|router) echo "group-dnl $path/$group.list"; echo "group-upstream $fdns" ;;
					null) echo "group-dnl $path/ads.list" ;;
				esac
			done
			if ! dual_link; then echo no-ipv6
			elif jq -e .filterAAAA ./dual/dual.json >/dev/null; then
				echo 'no-ipv6 tag:gfw,tag:black,tag:router'
			fi
			echo '# === FANCYSS_CHNG_CACHE_BEGIN ==='
			echo "cache ${tier_cache:-128}"
			echo 'cache-stale 0'
			echo 'cache-refresh 0'
			echo "cache-db $path/dns.cache"
			echo 'verdict-cache 0'
			echo '# === FANCYSS_CHNG_CACHE_END ==='
		} >dns.conf || exit 1
		od_joint_fixture || exit 1
		chinadns_attach_ondemand "$path/dns.conf" "$fdns" "$path/ondemand" "$path/dual/dual.json" "$path/dns-core" || exit 1
	fi
	{
		echo "listen-address=192.0.2.1"
		echo "port=$od_front"
		echo "bind-interfaces"
		echo "no-hosts"
		echo "no-resolv"
		echo "no-poll"
		echo "cache-size=0"
		echo "server=127.0.0.1#$od_backend"
		echo "pid-file=$path/dnsmasq.pid"
	} >front.conf || exit 1
	for file in ./joint-*; do
		[ ! -d "$file" ] || printf '%s\n' "$file" >./joint.key || exit 1
	done
	set -- ./front.conf ./front-core ./*.list
	for file in ./*.skip ./joint-*/* ./joint.key; do [ ! -f "$file" ] || set -- "$@" "$file"; done
	md5sum "$@" >./dns-assets.md5
)

od_front_owned() {
	[ "$(dual_ticks "$pid")" = "$ticks" ] && [ "/proc/$pid/exe" -ef ./front-core ] &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$root/front.conf"
}

od_front_start() {
	local pid ticks
	[ "$od_front" != "$od_backend" ] || return 0
	./front-core -d -C "$root/front.conf" </dev/null >./front.log 2>&1 5<&- 6<&- 7<&- 8<&- 9<&- &
	pid=$!
	ticks=$(dual_ticks "$pid")
	[ -n "$ticks" ] && echo "$pid $ticks" >./front.worker
}

od_front_stop() {
	local pid ticks n
	[ -f ./front.worker ] || return 0
	regular ./front.worker && read -r pid ticks <./front.worker || return 1
	case "$pid:$ticks" in :*|*:|*[!0-9:]*) return 1 ;; esac
	[ "$pid" -gt 1 ] && [ "$ticks" -gt 0 ] || return 1
	if [ -n "$(dual_ticks "$pid")" ]; then
		od_front_owned && kill -TERM "$pid" || return 1
		for n in 1 2 3 4 5; do
			[ -n "$(dual_ticks "$pid")" ] || break
			sleep 1
		done
		[ -z "$(dual_ticks "$pid")" ] || return 1
	fi
	rm ./front.worker
}

od_dns_ready() {
	local pid ticks
	regular ./dns.worker && read -r pid ticks <./dns.worker &&
		cold_dns_owned && od_listener tcp "$od_backend" && od_listener udp "$od_backend" || return 1
	if [ "$od_front" != "$od_backend" ]; then
		regular ./front.worker && read -r pid ticks <./front.worker &&
			od_front_owned && od_listener tcp "$od_front" && od_listener udp "$od_front" || return 1
	fi
	[ "$("$bins/dnsclient" -q -4 -p "$od_front" -t 2 -i 0 @192.0.2.1 health.test 2>/dev/null | head -n1)" = 198.51.100.88 ]
}

od_dns_reload() (
	local active
	regular ./cold.active && read -r active <./cold.active && cold_context "$active" && cold_files || exit 1
	# Keep the same policy generation, but update the real cache block.
	# The DNS process dumps to its own slot when sent TERM.
	if [ "${od_engine:-}" = smartdns ]; then
		od_smartdns_refresh || exit 1
	else
		sed -n '/^# === FANCYSS_CHNG_CACHE_BEGIN ===/,/^# === FANCYSS_CHNG_CACHE_END ===/p' dns.conf |
			sed 's/^cache 128$/cache 256/' >cache.block || exit 1
		[ -s cache.block ] && chinadns_replace_cache_block dns.conf cache.block dns.next && [ -s dns.next ] || exit 1
	fi
	cp dns.conf dns.prev && cp files.md5 files.prev && cold_dns_stop || exit 1
	if mv dns.next dns.conf && cold_dns_start && od_dns_ready &&
		md5sum ./dual.md5 ./listeners.json ./ports ./runtime.json ./dns.conf ./chn ./gfw ./dual-core ./dns-core >files.next &&
		mv files.next files.md5; then
		rm dns.prev files.prev
		printf '{"status":"dns-reloaded"}\n'
	else
		cold_dns_stop && mv dns.prev dns.conf && mv files.prev files.md5 &&
			cold_dns_start && od_dns_ready || exit 1
		printf '{"status":"dns-rolled-back"}\n'
	fi
)
