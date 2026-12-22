#!/bin/sh
# Service adapter for a single explicitly approved downstream LAN bridge.
# No public RPC. The caller owns the service and firewall writer locks.
umask 077
export LC_ALL=C
PATH=/koolshare/bin:/koolshare/scripts:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
bins=/koolshare/bin
tool=$bins/node-tool
proc=$bins/proc-tool
dat=/koolshare/ss/rules_ng2/dat
root=/tmp/fancyss-host
iface=$2
source_file=$3
private_dir() {
	[ -d "$1" ] && [ ! -L "$1" ] && ls -nd "$1" | awk '$1=="drwx------" && $3==0{ok=1}END{exit !ok}'
}
regular() {
	[ -f "$1" ] && { [ ! -L "$1" ] || { [ "$1" = "$tool" ] && [ "$(readlink "$1")" = /data/node-tool ]; }; }
}
fail() { echo "shunt: $1" >&2; exit "$2"; }
eng_log() {
	[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] || return 0
	if [ -x "$proc" ]; then
		"$proc" log "$@"
	else
		printf '【%s】: %s\n' "$(TZ=UTC-8 date '+%Y%m%d %H:%M:%S')" "$*"
	fi
}
eng_mode_label() {
	case "$1" in
	1) echo "GFW列表模式" ;;
	2) echo "大陆白名单模式" ;;
	3) echo "游戏模式" ;;
	5) echo "全局模式" ;;
	6) echo "回国模式" ;;
	7) echo "Xray分流模式" ;;
	*) echo "模式 $1" ;;
	esac
}
. /koolshare/ss/ss_shunt_helpers.sh || exit 1
. /koolshare/ss/ss_shunt_dual.sh || exit 1
. /koolshare/ss/ss_shunt_ondemand.sh || exit 1
. /koolshare/scripts/ss_dns_chinadns.sh || exit 1
. /koolshare/scripts/ss_wan.sh || exit 1
. /koolshare/scripts/ss_dns_joint.sh || exit 1
if [ "$1" = reap ]; then
	exec 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock || exit 1
	flock -n 8 && flock -n 9 || exit 75
	[ -d "$root" ] && private_dir "$root" && cd "$root" || exit 0
	regular owner && read -r id <owner && printf '%s\n' "$id" | grep -Eq '^[0-9a-f]{12}$' || exit 1
	fss_shunt_helpers helpers-reap live
	exit $?
fi
printf '%s\n' "$iface" | grep -Eq '^br[0-9]{1,4}$' || exit 1
[ -d "$root" ] || mkdir "$root" || exit 1
private_dir "$root" && cd "$root" || exit 1
if [ ! -s owner ]; then
	set -C
	awk -F- '{print $1 substr($2,1,4)}' /proc/sys/kernel/random/uuid >owner || exit 1
	set +C
fi
regular owner && read -r id <owner && printf '%s\n' "$id" | grep -Eq '^[0-9a-f]{12}$' || exit 1
# A stable private asset directory lets a live Xray resolve new digest
# names without modifying the packaged DAT tree.
if [ -f /koolshare/scripts/ss_shunt_presets.sh ]; then
	. /koolshare/scripts/ss_shunt_presets.sh || exit 1
	case "$1" in
	replace|inplace)
		regular "$source_file" && extra_assets "$source_file" /koolshare/configs/fancyss/shunt-ledger/extra "$root/assets" "$dat" || exit 1 ;;
	esac
	[ ! -d "$root/assets" ] || dat="$root/assets"
fi
active=""
if [ -e active ]; then
	regular active && read -r active <active || exit 1
	case "$active" in a|b) ;; *) exit 1 ;; esac
fi

owned() {
	local pid ticks binary="$2" cfg="$3"
	regular "$1" && read -r pid ticks <"$1" || return 1
	case "$pid:$ticks" in *[!0-9:]*|:*|*:) return 1 ;; esac
	[ "$pid" -gt 1 ] && [ "$(h_start "$pid")" = "$ticks" ] &&
		[ "/proc/$pid/exe" -ef "$binary" ] &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$cfg"
}
stop_worker() {
	local pid ticks n=0 label="" tag="${4:-}"
	[ -e "$1" ] || return 0
	regular "$1" && read -r pid ticks <"$1" || return 1
	case "$pid:$ticks" in *[!0-9:]*|:*|*:) return 1 ;; esac
	if [ "$(h_start "$pid")" = "$ticks" ]; then
		label="${2##*/}"
		eng_log "关闭${tag}${label}进程（PID ${pid}）..."
		owned "$1" "$2" "$3" && kill -TERM "$pid" || return 1
		while [ "$(h_start "$pid")" = "$ticks" ]; do
			n=$((n+1));[ "$n" -lt 40 ] || return 1
			busybox usleep 100000 2>/dev/null || sleep 1
		done
	fi
	rm "$1"
}

select_family() {
	family="$1"
	case "$family" in 4) xt=iptables;addrtype=inet;all=0.0.0.0/0 ;; 6) xt=ip6tables;addrtype=inet6;all=::/0 ;; *) return 1 ;; esac
	prefix="FSH${family}_$key"
}
host_routes() {
	local marker="v$family" prior
	if [ "$1" = del ]; then
		if [ -f "$marker.rule" ]; then
			ip "-$family" rule del iif "$iface" fwmark 0x07 pref 10146 table 346 || return 1
			rm "$marker.rule"
		fi
		if [ -f "$marker.route" ]; then
			ip "-$family" route del local "$all" dev lo table 346 || return 1
			rm "$marker.route"
		fi
		return 0
	fi
	jq -e ".v$family.udpRoute" "${2:-dual/dual.json}" >/dev/null || return 0
	prior=$(ip "-$family" rule show) || return 1
	printf '%s\n' "$prior" | grep -Eq '^10146:|(lookup|table) 346( |$)' && return 1
	[ -z "$(ip "-$family" route show table 346 2>/dev/null)" ] || return 1
	ip "-$family" route add local "$all" dev lo table 346 && : >"$marker.route" &&
		ip "-$family" rule add iif "$iface" fwmark 0x07 pref 10146 table 346 && : >"$marker.rule"
}

# All names come from the verified dual projection. Never populate the
# legacy ipsets or flush a set for which this generation has no marker.
make_sets() {
	local logical name type f v="$1" names="" verb="创建"
	select_family "$v" || return 1
	jq -r ".v$v.sets | to_entries[] | [.key,.value]|@tsv" dual/dual.json >"v$v.sets" || return 1
	names=$(awk '{printf "%s%s", (NR>1?"|":""), $1}' "v$v.sets")
	[ -z "$active" ] || verb="预创建"
	eng_log "${verb}ipset名单：IPv${v}（${names}）"
	while read -r logical name; do
		case "$name" in "$prefix"_s[0-9]*) ;; *) return 1 ;; esac
		type=hash:net expiry=""
		case "$logical" in
		shunt_od_dyn*) type=hash:ip; expiry="timeout 600" ;;
		esac
		ipset create "$name" "$type" family "$addrtype" hashsize 128 maxelem 131072 $expiry || return 1
		: >"$name.owned" || { ipset destroy "$name"; return 1; }
		case "$logical" in
		ignlist*)
			ip "-$v" addr show | awk '$1=="inet"||$1=="inet6"{split($2,b,"/");print b[1]}' >bypass
			ip "-$v" route show dev "$iface" | awk '$1~/^[a-f0-9:.]+\/[0-9]+$/{print $1}' >>bypass
			if [ "$v" = 4 ];then printf '%s\n' 127.0.0.0/8 169.254.0.0/16 224.0.0.0/4 255.255.255.255 >>bypass
			else printf '%s\n' ::1 fe80::/10 ff00::/8 >>bypass;fi
			f=bypass ;;
		chnroute)
			"$bins/geotool" geoip-export -i "$dat/geoip.dat" -c cn --ipv"$v" -o "cn$v" >/dev/null || return 1
			f="cn$v" ;;
		shunt_od_static*) f="ondemand/$logical.txt" ;;
		white_list|black_list)
			jq -r --arg k "${logical%_list}Cidrs" --arg v "$v" '.xrayLists[$k][]|select(contains(":")==($v=="6"))' snapshot >cidrs || return 1
			f=cidrs ;;
		*) continue ;;
		esac
		awk -v s="$name" 'NF && $1 !~ /^#/ {if(NF!=1||$1!~/^[0-9a-fA-F:.\/]+$/)exit 1;print "add",s,$1}' "$f" >entries || return 1
		if [ -s entries ];then ipset -! restore <entries || return 1; fi
	done <"v$v.sets"
}

cleanup_slot() (
	local dir="$1" tag="${2:-}" key family xt prefix addrtype all item dns_bin set_cnt=0 fam_list=""
	case "$dir" in a|b) ;; *) exit 1 ;; esac
	[ -d "$dir" ] || exit 0
	private_dir "$dir" && cd "$dir" && regular owner && read -r key <owner &&
		[ "$key" = "${id%?}$dir" ] || exit 1
	for family in 6 4;do
		[ ! -f "v$family.sets" ] || fam_list="${fam_list:+${fam_list}/}IPv${family}"
	done
	eng_log "清除${tag}iptables规则（${fam_list:-IPv4} nat/mangle/filter 及策略路由，网桥 ${iface}）..."
	for family in 6 4;do
		select_family "$family" &&
		dual_table nat del && dual_table mangle del && dual_table filter del && host_routes del || exit 1
	done
	dns_bin=chinadns-ng
	[ ! -f smart ] || dns_bin=smartdns
	stop_worker dns.worker "$bins/$dns_bin" "$PWD/dns.conf" "$tag" &&
		stop_worker core.worker "$bins/xray" "$PWD/xray.json" "$tag" || exit 1
	for family in 6 4;do
		select_family "$family" && dual_table guard del || exit 1
		for item in "$prefix"_s*.owned; do
			[ -f "$item" ] || continue
			regular "$item" && ipset destroy "${item%.owned}" && rm "$item" || exit 1
			set_cnt=$((set_cnt+1))
		done
	done
	eng_log "清除${tag}ipset规则集（销毁 ${set_cnt} 个集合）..."
	cd .. && rm -rf "$dir"
)

upstreams() {
	local role="$1" i net opt entry result=""
	for i in 1 2 3; do
		[ "$(dbus get ss_basic_chng_${role}_dns_${i}_chk)" = 1 ] || continue
		net=$(dbus get ss_basic_chng_${role}_net_${i}_typ)
		case "$net" in udp|tcp|dot) ;; *) continue ;; esac
		opt=$(dbus get ss_basic_chng_${role}_${net}_${i}_opt)
		if [ "$opt" = 99 ];then opt=$(dbus get ss_basic_chng_${role}_${net}_${i}_usr);fi
		case "$opt" in isp_udp_*) opt=$(fss_wan_dns_upstream "${opt#isp_udp_}") || return 1 ;; esac
		[ "$net" != dot ] || net=tls
		printf '%s\n' "$opt" | grep -Eq '^[A-Za-z0-9.:_@#%/-]+$' || return 1
		case "$opt" in *:*) case "$opt" in *:*:*) : ;; *) opt="${opt%:*}#${opt##*:}" ;; esac ;; esac
		result="$result${result:+,}$net://$opt"
	done
	if [ -z "$result" ]; then
		if [ "$role" = china ]; then result=udp://127.0.0.1#53; else result=tcp://8.8.8.8;fi
	fi
	printf '%s\n' "$result"
}

host_smartdns() (
	local v6="$1" k group sets
	. /koolshare/scripts/ss_base_dns.sh || exit 1
	. /koolshare/scripts/ss_dns_smartdns.sh || exit 1
	base64_decode() { base64 -d; }
	run() { "$@"; }
	echo_date() { eng_log "$*"; }
	proxy_core_supports_udp() { jq -e '.capabilities.tproxyV4!=false' snapshot >/dev/null; }
	ss_basic_smrt_chn_dns=$(dbus get ss_basic_smrt_chn_dns)
	ss_basic_smrt_gfw_dns=$(dbus get ss_basic_smrt_gfw_dns)
	ss_basic_add_ispdns=$(dbus get ss_basic_add_ispdns)
	: >smart && : >upstreams || exit 1
	smartdns_append_group_servers ./upstreams 1 chn chn_group &&
		smartdns_append_group_servers ./upstreams 1 gfw gfw_group &&
		grep -q -- '-group chn' upstreams && grep -q -- '-group gfw' upstreams || exit 1
	{
		echo "bind $addr:1053"
		echo "bind-tcp $addr:1053"
		echo "log-file $PWD/smart.log"
		echo 'log-level error'
		echo 'speed-check-mode none'
		echo 'dualstack-ip-selection no'
		echo 'cache-size 256'
		echo 'cache-persist no'
		echo "cache-file $PWD/dns.cache"
		echo 'prefetch-domain no'
		echo 'serve-expired no'
		echo 'proxy-server socks5://127.0.0.1:23456 -name fancy_proxy'
		cat upstreams
		echo "domain-set -name chnlist -file $PWD/chn"
		echo "domain-set -name gfwlist -file $PWD/gfw"
		echo 'domain-rules /domain-set:chnlist/ -c none -n chn'
		for k in white black;do
			jq -r --arg k "${k}Domains" '.xrayLists[$k][]' snapshot >"$k.list" || exit 1
			[ -s "$k.list" ] || continue
			group=chn;[ "$k" = white ] || group=gfw
			sets=$(jq -er --arg k "${k}_list" '["#4:"+.v4.sets[$k],(if .v6 then "#6:"+.v6.sets[$k] else empty end)]|join(",")' dual/dual.json) || exit 1
			echo "domain-set -name ${k}_list -file $PWD/$k.list"
			echo "domain-rules /domain-set:${k}_list/ -c none -n $group -p $sets"
			if [ "$v6" != 1 ] && [ "$group" = gfw ];then echo 'address /domain-set:black_list/#6';fi
		done
	} >dns.conf || exit 1
	smartdns_attach_ondemand "$PWD/dns.conf" "$PWD/ondemand" "$PWD/dual/dual.json" "$bins/smartdns" "$v6" >/dev/null
)

host_dns_bin() {
	if [ -f "$1/smart" ];then echo "$bins/smartdns";else echo "$bins/chinadns-ng";fi
}
host_dns_start() {
	if [ -f smart ];then
		worker dns.worker "$bins/smartdns" -f -p - -c "$PWD/dns.conf"
	else
		worker dns.worker "$bins/chinadns-ng" -C "$PWD/dns.conf"
	fi
}

# Use the installed resolver and the same private set map as the firewall.
render_dns() {
	local china trust v6=0 k sets black=""
	local fss_joint_owner=1 fss_joint_previous=""
	if [ -n "$active" ] && private_dir "$root/$active" && regular "$root/$active/owner" &&
		[ "$(cat "$root/$active/owner")" = "${id%?}$active" ]; then
		fss_joint_previous="$root/$active"
	fi
	[ ! -e v6.sets ] || v6=1
	if [ -n "$fss_joint_previous" ] && [ -s "$fss_joint_previous/chn" ] && [ -s "$fss_joint_previous/gfw" ] &&
		[ -s "$fss_joint_previous/snapshot" ] &&
		jq -e --slurpfile prev "$fss_joint_previous/snapshot" '.rulesetRev!=null and .rulesetRev==$prev[0].rulesetRev' snapshot >/dev/null 2>&1; then
		cp "$fss_joint_previous/chn" "$PWD/chn" && cp "$fss_joint_previous/gfw" "$PWD/gfw" || return 1
		eng_log "复用基础域名规则缓存：chnlist|gfwlist"
	else
		eng_log "通过geotool批量导出基础规则：chnlist|gfwlist"
		printf 'site|domain|cn|%s/chn\nsite|domain|gfw|%s/gfw\n' "$PWD" "$PWD" >geo.plan &&
			"$bins/geotool" batch-export --geosite "$dat/geosite.dat" --geoip "$dat/geoip.dat" --plan geo.plan >/dev/null || return 1
	fi
	if [ "$(jq -r .capabilities.dnsPlan snapshot)" = smartdns ];then
		eng_log "生成smartdns运行时配置（监听 ${addr}:1053）..."
		host_smartdns "$v6"
		return $?
	fi
	eng_log "生成chinadns-ng运行时配置（监听 ${addr}:1053）..."
	china=$(upstreams china) && trust=$(upstreams trust) || return 1
	jq -e '.xrayLists.blackDomains|length>0' snapshot >/dev/null && black=",black"
	{
		echo "bind-addr $addr"
		echo "bind-port 1053"
		echo "proxy-server socks5://127.0.0.1:23456"
		echo "proxy-group gfw$black"
		echo "proxy-protocol tcp,tls,udp"
		echo "china-dns $china"
		echo "trust-dns $trust"
		echo "default-tag chn"
		echo "chnlist-file $PWD/chn"
		echo "gfwlist-file $PWD/gfw"
		for k in white black;do
			jq -r --arg k "${k}Domains" '.xrayLists[$k][]' snapshot >"$k.list" || return 1
			[ -s "$k.list" ] || continue
			sets=$(jq -er --arg k "${k}_list" '[.v4.sets[$k],.v6.sets[$k]]|map(select(.!=null))|join(",")' dual/dual.json) || return 1
			echo "group $k"
			echo "group-dnl $PWD/$k.list"
			echo "group-ipset $sets"
			if [ "$k" = white ];then echo "group-upstream $china";else echo "group-upstream $trust";fi
		done
		[ "$v6" = 1 ] || echo "no-ipv6 tag:gfw${black:+,tag:black}"
		echo 'cache 256'
		echo 'verdict-cache 0'
	} >dns.conf || return 1
	chinadns_attach_ondemand "$PWD/dns.conf" "$trust" "$PWD/ondemand" "$PWD/dual/dual.json" "$bins/chinadns-ng" "$v6" >/dev/null
}

# Cold and hot candidates use the same projection and receipt checks.
project_material() (
	local material="$1" key="$2" next="$3"
	cp "$next" snapshot && jq -ce --arg ip "$addr" '
		(.inbounds[]|select(.listen=="0.0.0.0")|.listen)=$ip' "$material/xray.json" >xray.json || exit 1
	mkdir dual ondemand &&
		mv "$material"/dual.json "$material"/v[46].*.add "$material"/v[46].*.del dual/ &&
		mv "$material"/regular.tokens "$material"/ordinary.tokens "$material"/shunt_od_static*.txt "$material"/shunt_ondemand_*.txt "$material"/sources.json ondemand/ &&
		mv "$material/ondemand.receipt" ondemand/receipt.json || exit 1
	jq -e --slurpfile d dual/dual.json --slurpfile od ondemand/receipt.json \
		--arg i "$iface" --arg id "$key" '
		$d[0] as $m | $od[0] as $o | .ok and $m.ok and $o.ok and
		$m.ingress=={bridge:$i,id:$id} and .planDigest==$m.planDigest and .planDigest==$o.planDigest and
		([$o.sets[].name]|sort)==([$m.v4.sets,$m.v6.sets|objects|keys[]|select(startswith("shunt_od_"))]|sort)
	' "$material/cold.receipt" >/dev/null || exit 1
	jq -er '.inbounds[]|. as $i|
		(if .tag=="socks-in" or .tag=="api-in" then ["tcp"]
		else (.settings.network|split(",")) end)[] as $proto |
		[$i.port,$proto,(if $i.listen=="::" then "6" else "4" end)]|@tsv' xray.json >ports || exit 1
)

prepare_slot() (
	local key="${id%?}$slot" material="$root/$gen/material" family xt prefix addrtype all t
	mkdir "$slot" && cd "$slot" && echo "$key" >owner && echo "$iface $addr" >ingress || exit 1
	project_material "$material" "$key" "$root/request.json" || exit 1
	for family in 4 6;do
		jq -e ".v$family!=null" dual/dual.json >/dev/null || continue
		make_sets "$family" || exit 1
		for t in guard filter mangle nat;do dual_table "$t" check || exit 1;done
	done
	render_dns && md5sum snapshot ingress xray.json dns.conf ports dual/* ondemand/* >files.md5
)

worker() {
	local out="$1" pid ticks
	shift
	(trap '' HUP; exec "$@") </dev/null >/dev/null 2>&1 &
	pid=$!
	ticks=$(h_start "$pid")
	[ -n "$ticks" ] && echo "$pid $ticks" >"$out"
}
listeners() {
	local pid ticks port proto af
	owned core.worker "$bins/xray" "$PWD/xray.json" && read -r pid ticks <core.worker || return 1
	while read -r port proto af; do
		"$proc" wait --pid "$pid" --proto "$proto$af" --port "$port" --timeout-ms 3500 >/dev/null || return 1
	done <ports
	owned dns.worker "$(host_dns_bin "$PWD")" "$PWD/dns.conf" && read -r pid ticks <dns.worker || return 1
	for proto in tcp4 udp4;do
		"$proc" wait --pid "$pid" --proto "$proto" --port 1053 --timeout-ms 3500 >/dev/null || return 1
	done
}

launch() (
	local key="${id%?}$slot" family xt prefix addrtype all t port proto af dns_name pid ticks dns_pid fam_list=""
	cd "$slot" || exit 1
	while read -r port proto af; do
		[ -z "$("$proc" inodes --proto "$proto" --ports "$port")" ] || exit 1
	done <ports
	for family in 4 6;do
		[ ! -f "v$family.sets" ] || { select_family "$family" && dual_table guard add; } || exit 1
	done
	dns_name=chinadns-ng
	[ ! -f smart ] || dns_name=smartdns
	worker core.worker env -i "PATH=$PATH" "xray.location.asset=$dat" "$bins/xray" run -c "$PWD/xray.json" &&
		host_dns_start || exit 1
	read -r pid ticks <core.worker
	read -r dns_pid _ <dns.worker
	eng_log "开启Xray主进程（PID ${pid}）与${dns_name}进程（PID ${dns_pid}）..."
	# Give exec a chance to replace the spawning shell before checking inode.
	"$proc" wait --pid "$pid" --proto tcp4 --port 10085 --timeout-ms 3500 >/dev/null &&
		listeners || exit 1
	for family in 4 6;do
		[ -f "v$family.sets" ] || continue
		fam_list="${fam_list:+${fam_list}/}IPv${family}"
		select_family "$family" && host_routes add &&
			dual_table filter add && dual_table mangle add && dual_table nat add || exit 1
	done
	eng_log "写入iptables规则到nat/mangle/filter表中（${fam_list:-IPv4}，网桥 ${iface}）..."
	eng_log "开启DNS劫持功能，防止DNS污染（${iface} -> ${addr}:1053）..."
)

probe_dns() {
	local domain
	domain=$(dbus get ss_basic_curl)
	domain=${domain#*://}; domain=${domain%%/*}; domain=${domain%%:*}
	printf '%s\n' "$domain" | grep -Eq '^[a-zA-Z0-9][a-zA-Z0-9.-]*$' || domain=www.baidu.com
	"$bins/dnsclient" -q -4 -p 1053 -t 2 -i 1 "@$addr" "$domain" 2>/dev/null |
		grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'
}

probe_http() {
	local url code
	url=$(dbus get ss_basic_furl)
	case "$url" in http://*|https://*) ;; *) url=https://www.google.com/generate_204 ;; esac
	code=$("$bins/curl-fancyss" -qs --socks5-hostname 127.0.0.1:23456 --noproxy '' \
		--connect-timeout 4 --max-time 8 --proto '=http,https' -o /dev/null -w '%{http_code}' -- "$url") || return 1
	case "$code" in 2??|3??) return 0 ;; *) return 1 ;; esac
}

probe() {
	eng_log "检测DNS解析与代理通道连通性..."
	probe_dns || { eng_log "DNS解析检测失败，请检查DNS上游设置！"; return 1; }
	probe_http || { eng_log "代理通道连通性检测失败，请检查当前节点是否可用！"; return 1; }
	eng_log "✅ DNS解析与代理通道连通性检测通过！"
}

verify() (
	local probe_mode="${1:-full}" key="${id%?}$active" family xt prefix addrtype all n item t
	private_dir "$active" && cd "$active" && [ "$(cat owner)" = "$key" ] &&
		[ "$(cat ingress)" = "$iface $addr" ] &&
		jq -e --slurpfile current snapshot '.snapshot==$current[0]' "$source_file" >/dev/null &&
		md5sum -c files.md5 >/dev/null && listeners || exit 1
	for family in 4 6;do
		jq -e ".v$family!=null" dual/dual.json >/dev/null || continue
		select_family "$family" || exit 1
		dual_list "$xt" nat PREROUTING | grep -Fq "${prefix}_N" || exit 1
		dual_list "$xt" mangle PREROUTING | grep -Fq "${prefix}_M" || exit 1
		dual_list "$xt" filter INPUT | grep -Fq "${prefix}_I" || exit 1
		dual_list "$xt" filter "${prefix}_F" >/dev/null || exit 1
		ipset list -n >live || exit 1
		while read -r n item; do
			regular "$item.owned" && grep -Fxq "$item" live || exit 1
		done <"v$family.sets"
		if jq -e ".v$family.udpRoute" dual/dual.json >/dev/null;then
			ip "-$family" rule show | grep '^10146:' | grep -F "$iface" | grep -q '346' &&
				ip "-$family" route show table 346 | grep -q 'local .*dev lo' || exit 1
		fi
	done
	[ "${FSS_VERIFY_FULL_PROBE:-0}" != 1 ] || probe_mode=full
	case "$probe_mode" in
	local) return 0 ;;
	dns) probe_dns ;;
	full) probe ;;
	*) return 1 ;;
	esac
)

case "$1" in
inplace|undo|finish)
	. /koolshare/ss/ss_shunt_live.sh || exit 1
	live_command "$@"
	exit $? ;;
stop)
	cleanup_slot a && cleanup_slot b && fss_shunt_helpers helpers-clear cold &&
		rm -f active active.next request.json && exit 0
	exit 1 ;;
check|verify|replace)
	[ -d "/sys/class/net/$iface/bridge" ] && regular "$source_file" || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] || exit 1
	if [ "$1" = check ];then
		# Read-only admission check under the writer locks. Publication
		# repeats the PID, socket, snapshot and rule checks.
		[ -n "$active" ] && private_dir "$active" && cd "$active" &&
			[ "$(cat owner)" = "${id%?}$active" ] && [ "$(cat ingress)" = "$iface $addr" ] &&
			owned core.worker "$bins/xray" "$PWD/xray.json" &&
			owned dns.worker "$(host_dns_bin "$PWD")" "$PWD/dns.conf" || exit 1
		read -r pid ticks <core.worker &&
			[ "$("$proc" owners --proto tcp4 --ports 10085 --pids all)" = "10085 $pid" ] &&
			"$bins/xapi-tool" routing-list-rule --server 127.0.0.1:10085 >/dev/null || exit 2
		exit 0
	fi
	if [ "$1" = verify ];then verify "${4:-full}";exit $?;fi
	;;
*) exit 1 ;;
esac

slot=a
[ "$active" != a ] || slot=b
cleanup_slot "$slot" && fss_shunt_helpers helpers-abort cold || exit 1
jq -ce .snapshot "$source_file" >request.json || exit 1
if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ]; then
	eng_mode=$(jq -r '.mainMode // 2' request.json 2>/dev/null || echo 2)
	eng_main=$(jq -r '.mainId as $m | (([.nodes[]? | select(.id==$m)][0].name) // ("节点#" + ($m // "")))' request.json 2>/dev/null || echo "未知")
	eng_v6=$(jq -r 'if .proxyIpv6 then "开启" else "关闭" end' request.json 2>/dev/null || echo "关闭")
	eng_devs=$(jq -r '[.profiles.devices[]? | select(.enabled != false)] | length' request.json 2>/dev/null || echo 0)
	eng_dev_note=""
	[ "${eng_devs:-0}" -le 0 ] 2>/dev/null || eng_dev_note="，专属设备分流：${eng_devs}台"
	eng_log "代理模式：$(eng_mode_label "$eng_mode")，IPv6代理：${eng_v6}${eng_dev_note}，网桥：${iface}"
	eng_log "生成并校验Xray、防火墙与分流运行配置..."
fi
fss_shunt_helpers helpers-stage cold "$iface" "${id%?}$slot" && read -r gen <helpers.pending || exit 1
if prepare_slot && { [ -z "$active" ] || cleanup_slot "$active" "旧"; } &&
	launch && echo "$slot" >active.next && mv active.next active &&
	fss_shunt_helpers helpers-commit cold;then
	exit 0
fi
cleanup_slot "$slot" && fss_shunt_helpers helpers-abort cold
exit 1
