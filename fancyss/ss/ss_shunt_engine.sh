#!/bin/sh
# Service adapter for a single explicitly approved downstream LAN bridge.
# No public RPC. The caller owns the service and firewall writer locks.
umask 077
export LC_ALL=C
PATH=/koolshare/bin:/koolshare/scripts:/bin:/sbin:/usr/bin:/usr/sbin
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
eng_sanitize_msg() {
	local s=""
	s=$(printf '%s' "${1:-}" | tr '\r\n\t' '   ' | sed 's#http://[^[:space:],'\''")][^[:space:],'\''")]*#http://<redacted>#g; s#https://[^[:space:],'\''")][^[:space:],'\''")]*#https://<redacted>#g; s/  */ /g; s/^ //; s/ $//')
	if type jq >/dev/null 2>&1; then
		printf '%s' "$s" | jq -Rr '.[0:160]' 2>/dev/null || printf '%s' "$s"
	else
		printf '%s' "$s" | cut -c1-160
	fi
}
eng_record_fail() {
	local stage="$1" reason="$2" detail="${3:-}" quiet="${4:-}" full="" wrote=0
	[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] || [ "${FSS_CAPTURE_FAIL_REASON:-0}" = 1 ] || return 0
	reason=$(eng_sanitize_msg "$reason")
	detail=$(eng_sanitize_msg "$detail")
	full="${stage:+[${stage}] }${reason}${detail:+（${detail}）}"
	if type jq >/dev/null 2>&1; then
		full=$(printf '%s' "$full" | jq -Rr '.[0:200]' 2>/dev/null || printf '%s' "$full")
	else
		full=$(printf '%s' "$full" | cut -c1-200)
	fi
	if [ -d "$root" ] && [ ! -s "$root/last_fail_reason" ]; then
		if (umask 077; printf '%s\n' "$full" >"$root/last_fail_reason.tmp.$$" && mv -f "$root/last_fail_reason.tmp.$$" "$root/last_fail_reason") 2>/dev/null; then
			wrote=1
		fi
	fi
	if [ "$quiet" != "quiet" ] && { [ "$wrote" = 1 ] || [ ! -d "$root" ]; }; then
		eng_log "❌ 启动失败：${full}"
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
. /koolshare/scripts/ss_common_util.sh || exit 1
. /koolshare/ss/ss_shunt_helpers.sh || exit 1
. /koolshare/ss/ss_shunt_dual.sh || exit 1
eng_dns_libs_loaded=0
eng_load_dns_libs() {
	[ "$eng_dns_libs_loaded" != 1 ] || return 0
	. /koolshare/scripts/ss_dns_chinadns.sh || return 1
	. /koolshare/scripts/ss_wan.sh || return 1
	. /koolshare/scripts/ss_dns_joint.sh || return 1
	eng_dns_libs_loaded=1
}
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
case "$1" in
replace|inplace)
	if [ -f /koolshare/scripts/ss_shunt_presets.sh ]; then
		. /koolshare/scripts/ss_shunt_presets.sh || exit 1
		regular "$source_file" && extra_assets "$source_file" /koolshare/configs/fancyss/shunt-ledger/extra "$root/assets" "$dat" || exit 1
	fi ;;
esac
[ ! -d "$root/assets" ] || dat="$root/assets"
active=""
if [ -e active ]; then
	regular active && read -r active <active || exit 1
	case "$active" in a|b) ;; *) exit 1 ;; esac
fi

slot_is_standalone() {
	[ -f "${1:-.}/core.json" ] && grep -Eq '"mode"[[:space:]]*:[[:space:]]*"standalone"' "${1:-.}/core.json" 2>/dev/null
}
slot_core_bin() {
	local dir="${1:-.}" b=""
	if slot_is_standalone "$dir"; then
		b=$(sed -n 's/.*"binary"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$dir/core.json" 2>/dev/null | head -n 1)
		case "$b" in rss-local|tuic-client|anytls-zig|naive) echo "$bins/$b" ;; *) return 1 ;; esac
	else
		echo "$bins/xray"
	fi
}
slot_core_cfg() {
	local dir="${1:-.}"
	if slot_is_standalone "$dir"; then echo "$dir/standalone.json"; else echo "$dir/xray.json"; fi
}
slot_core_label() {
	local dir="${1:-.}" p=""
	if slot_is_standalone "$dir"; then
		p=$(jq -r '.protocol // .binary // "standalone"' "$dir/core.json" 2>/dev/null)
		case "$p" in
		ssr) echo "SSR(rss-local)" ;;
		tuic) echo "TUIC(tuic-client)" ;;
		anytls) echo "AnyTLS(anytls-zig)" ;;
		naive) echo "NaïveProxy(naive)" ;;
		*) echo "$p" ;;
		esac
	else
		echo "Xray"
	fi
}
slot_md5_manifest() {
	local extra=""
	[ ! -f snapshot.key ] || extra="snapshot.key"
	if slot_is_standalone .; then
		md5sum snapshot ingress core.json standalone.json dns.conf ports dual/* ondemand/* $extra
	elif [ -f core.json ]; then
		md5sum snapshot ingress core.json xray.json dns.conf ports dual/* ondemand/* $extra
	else
		md5sum snapshot ingress xray.json dns.conf ports dual/* ondemand/* $extra
	fi
}

sync_rev_from() (
	local src="$1" slot_dir="${2:-$active}" key="${id%?}${2:-$active}"
	[ -n "$slot_dir" ] && private_dir "$root/$slot_dir" && cd "$root/$slot_dir" || exit 1
	[ "$(cat owner)" = "$key" ] && [ "$(cat ingress)" = "$iface $addr" ] &&
		md5sum -c files.md5 >/dev/null || exit 1
	if jq -e --slurpfile current snapshot '.snapshot==$current[0]' "$src" >/dev/null; then
		exit 0
	fi
	jq -e --slurpfile current snapshot '
		(.snapshot.profiles.rev | type == "number") and
		($current[0].profiles.rev | type == "number") and
		(.snapshot.profiles.rev > $current[0].profiles.rev) and
		((.snapshot | .profiles.rev = $current[0].profiles.rev) == $current[0])
	' "$src" >/dev/null || exit 1
	if jq -ce .snapshot "$src" >snapshot.next &&
		mv snapshot.next snapshot &&
		rm -f snapshot.key &&
		slot_md5_manifest >files.next &&
		mv files.next files.md5 &&
		cp snapshot "$root/request.json.next" &&
		mv "$root/request.json.next" "$root/request.json"; then
		exit 0
	fi
	rm -f snapshot.next files.next "$root/request.json.next"
	exit 1
)

apply_manual_overrides() {
	local core_file="${1:-core.json}" bal="" tgt="" rows=""
	[ -s "$core_file" ] || return 0
	rows=$(jq -r '(.manualOverrides // [])[] | select((.balancerTag // "") != "" and (.targetTag // "") != "") | [.balancerTag, .targetTag] | @tsv' "$core_file" 2>/dev/null) || return 1
	[ -n "$rows" ] || return 0
	[ -x "$bins/xapi-tool" ] || return 1
	while IFS=$(printf '\t') read -r bal tgt; do
		[ -n "$bal" ] && [ -n "$tgt" ] || continue
		"$bins/xapi-tool" routing-override-balancer-target --balancer-tag "$bal" --target "$tgt" --server 127.0.0.1:10085 >/dev/null || return 1
	done <<-EOF
	$rows
	EOF
}

sync_manual_from() (
	local src="$1" gid="$2" tgt="$3" slot_dir="${4:-$active}" key="${id%?}${4:-$active}"
	[ -n "$slot_dir" ] && [ -n "$gid" ] && [ -n "$tgt" ] &&
		private_dir "$root/$slot_dir" && cd "$root/$slot_dir" || exit 1
	[ "$(cat owner)" = "$key" ] && [ "$(cat ingress)" = "$iface $addr" ] &&
		md5sum -c files.md5 >/dev/null || exit 1
	[ -s core.json ] && [ -s xray.json ] || exit 1
	jq -e --arg gid "$gid" '
		.mode == "xray" and
		any((.manualOverrides // [])[]; .groupId == $gid and .balancerTag == ("bal_" + $gid))
	' core.json >/dev/null &&
	jq -e --arg btag "bal_$gid" --arg sel "=$tgt" '
		any((.routing.balancers // [])[]; .tag == $btag and ((.selector // []) | index($sel) != null))
	' xray.json >/dev/null || exit 1
	jq -e --slurpfile current snapshot --arg gid "$gid" '
		def strip_sel($g): .profiles.node_groups |= ((. // []) | map(if .id == $g then del(.selected_member) else . end));
		(.snapshot | strip_sel($gid)) == ($current[0] | strip_sel($gid))
	' "$src" >/dev/null || exit 1
	if jq -ce .snapshot "$src" >snapshot.next &&
		jq -ce --arg gid "$gid" --arg tgt "$tgt" '
			.manualOverrides |= ((. // []) | map(if .groupId == $gid then .targetTag = $tgt else . end))
		' core.json >core.json.next &&
		mv snapshot.next snapshot &&
		rm -f snapshot.key &&
		mv core.json.next core.json &&
		slot_md5_manifest >files.next &&
		mv files.next files.md5 &&
		cp snapshot "$root/request.json.next" &&
		mv "$root/request.json.next" "$root/request.json"; then
		exit 0
	fi
	rm -f snapshot.next core.json.next files.next "$root/request.json.next"
	exit 1
)

owned() {
	local pid ticks binary="$2" cfg="$3"
	regular "$1" && read -r pid ticks <"$1" || return 1
	case "$pid:$ticks" in *[!0-9:]*|:*|*:) return 1 ;; esac
	[ "$pid" -gt 1 ] && [ "$(h_start "$pid")" = "$ticks" ] &&
		h_exe_match "$pid" "$binary" &&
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
	case "$family" in 4) xt=iptables;addrtype=inet;all=0.0.0.0/0;prefix=SHADOWSOCKS ;; 6) xt=ip6tables;addrtype=inet6;all=::/0;prefix=SHADOWSOCKS6 ;; *) return 1 ;; esac
}
host_routes() {
	local marker="v$family" prior _rerr=""
	if [ "$1" = del ]; then
		if [ -f "$marker.rule" ]; then
			if ip "-$family" rule show 2>/dev/null | grep -Eq '^10146:'; then
				if ! _rerr=$(ip "-$family" rule del fwmark 0x07 pref 10146 table 346 2>&1); then
					eng_record_fail "清理策略路由" "删除 IPv${family} 策略规则 pref 10146 失败" "$(printf '%s\n' "$_rerr" | head -n 1)"
					return 1
				fi
			fi
			rm "$marker.rule"
		fi
		if [ -f "$marker.route" ]; then
			if [ -n "$(ip "-$family" route show table 346 2>/dev/null)" ]; then
				if ! _rerr=$(ip "-$family" route del local "$all" dev lo table 346 2>&1); then
					eng_record_fail "清理策略路由" "删除 IPv${family} 路由表 346 失败" "$(printf '%s\n' "$_rerr" | head -n 1)"
					return 1
				fi
			fi
			rm "$marker.route"
		fi
		return 0
	fi
	jq -e ".v$family.udpRoute" "${2:-dual/dual.json}" >/dev/null || return 0
	if ! prior=$(ip "-$family" rule show 2>&1); then
		eng_record_fail "策略路由" "当前内核不支持 IPv${family} 策略路由（ip -${family} rule）" "$(printf '%s\n' "$prior" | head -n 1)"
		return 1
	fi
	if printf '%s\n' "$prior" | grep -Eq '^10146:|(lookup|table) 346( |$)'; then
		eng_record_fail "策略路由" "IPv${family} 策略规则 pref 10146 或路由表 346 已被占用（请检查残留规则或第三方插件冲突）"
		return 1
	fi
	if [ -n "$(ip "-$family" route show table 346 2>/dev/null)" ]; then
		eng_record_fail "策略路由" "IPv${family} 路由表 346 非空（存在残留路由）"
		return 1
	fi
	if ! _rerr=$(ip "-$family" route add local "$all" dev lo table 346 2>&1); then
		eng_record_fail "策略路由" "写入 IPv${family} TPROXY 本地路由（table 346）失败" "$(printf '%s\n' "$_rerr" | head -n 1)"
		return 1
	fi
	: >"$marker.route" || return 1
	if ! _rerr=$(ip "-$family" rule add fwmark 0x07 pref 10146 table 346 2>&1); then
		eng_record_fail "策略路由" "写入 IPv${family} TPROXY 策略规则（pref 10146）失败" "$(printf '%s\n' "$_rerr" | head -n 1)"
		return 1
	fi
	: >"$marker.rule"
}

# Built-in static CIDRs for gfwlist ipset (Mode 1 proxy / Mode 6 overseas direct):
# 1) Telegram DC IPv4/IPv6 ranges from geoip.dat (MTProto connects via raw IPs without DNS);
# 2) Common overseas public DNS IPs (Google/Cloudflare/Quad9/OpenDNS).
host_write_gfwlist_static_ips() {
	local v="$1" out="$2"
	: >"$out" || return 1
	if [ -x "$bins/geotool" ] && [ -s "$dat/geoip.dat" ]; then
		"$bins/geotool" geoip-export -i "$dat/geoip.dat" -c telegram --ipv"$v" -o "$out" >/dev/null 2>&1 || : >"$out"
	fi
	if [ ! -s "$out" ]; then
		if [ "$v" = 4 ]; then
			printf '%s\n' 91.105.192.0/23 91.108.4.0/22 91.108.8.0/21 91.108.16.0/21 91.108.56.0/22 95.161.64.0/20 149.154.160.0/20 185.76.151.0/24 >>"$out"
		else
			printf '%s\n' 2001:67c:4e8::/48 2001:b28:f23c::/47 2001:b28:f23f::/48 2a0a:f280::/32 >>"$out"
		fi
	fi
	if [ "$v" = 4 ]; then
		printf '%s\n' 8.8.8.8 8.8.4.4 1.1.1.1 1.0.0.1 9.9.9.9 149.112.112.112 208.67.222.222 208.67.220.220 >>"$out"
	else
		printf '%s\n' 2001:4860:4860::8888 2001:4860:4860::8844 2606:4700:4700::1111 2606:4700:4700::1001 2620:fe::fe 2620:fe::9 2620:119:35::35 2620:119:53::53 >>"$out"
	fi
}

# All names come from the verified dual projection. Never populate the
# legacy ipsets or flush a set for which this generation has no marker.
make_sets() {
	local logical name type f v="$1" names="" verb="创建" slot_tag="${key#"${key%?}"}" _serr=""
	select_family "$v" || return 1
	jq -r ".v$v.sets | to_entries[] | [.key,.value]|@tsv" dual/dual.json >"v$v.sets" || {
		eng_record_fail "创建 ipset 名单" "解析 IPv${v} 集合清单（dual.json）失败"
		return 1
	}
	names=$(awk '{printf "%s%s", (NR>1?"|":""), $1}' "v$v.sets")
	[ -z "$active" ] || verb="预创建"
	eng_log "${verb}ipset名单：IPv${v}（${names}）"
	while read -r logical name; do
		if [ "$v" = 4 ]; then
			case "$name" in fss_[a-z_]*_"$slot_tag") ;; *) eng_record_fail "创建 ipset 名单" "集合命名校验失败：${name}"; return 1 ;; esac
		else
			case "$name" in fss_[a-z_]*6_"$slot_tag") ;; *) eng_record_fail "创建 ipset 名单" "IPv6 集合命名校验失败：${name}"; return 1 ;; esac
		fi
		type=hash:net expiry=""
		case "$logical" in
		shunt_od_dyn*) type=hash:ip; expiry="timeout 600" ;;
		esac
		if ! _serr=$(ipset create "$name" "$type" family "$addrtype" hashsize 128 maxelem 131072 $expiry 2>&1); then
			eng_record_fail "创建 ipset 名单" "创建 IPv${v} 集合 ${name}（${type}）失败，请检查内核 ipset 模块或残留集合" "$(printf '%s\n' "$_serr" | head -n 1)"
			return 1
		fi
		: >"$name.owned" || { ipset destroy "$name"; eng_record_fail "创建 ipset 名单" "写入集合所有权标记失败（请检查 /tmp 剩余空间）"; return 1; }
		case "$logical" in
		ignlist*)
			ip "-$v" addr show | awk '$1=="inet"||$1=="inet6"{split($2,b,"/");print b[1]}' >bypass
			ip "-$v" route show dev "$iface" | awk '$1~/^[a-f0-9:.]+\/[0-9]+$/{print $1}' >>bypass
			if [ "$v" = 4 ];then printf '%s\n' 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 192.18.0.0/15 224.0.0.0/4 240.0.0.0/4 255.255.255.255 >>bypass
			else printf '%s\n' ::1 fc00::/7 fe80::/10 ff00::/8 >>bypass;fi
			# Also exempt active literal proxy server IPs so standalone cores and
			# Xray nodes never recapture their own upstream sockets in OUTPUT.
			host_append_active_node_ips "$v" bypass
			f=bypass ;;
		chnroute)
			if ! _serr=$("$bins/geotool" geoip-export -i "$dat/geoip.dat" -c cn --ipv"$v" -o "cn$v" 2>&1); then
				eng_record_fail "导出地理规则" "geotool 导出 IPv${v} 大陆网段失败（请检查 geoip.dat 是否完整）" "$(printf '%s\n' "$_serr" | head -n 1)"
				return 1
			fi
			f="cn$v" ;;
		gfwlist)
			host_write_gfwlist_static_ips "$v" "gfw_static$v" || { eng_record_fail "加载 ipset 名单" "生成 IPv${v} gfwlist 预置网段失败"; return 1; }
			f="gfw_static$v" ;;
		shunt_od_static*) f="ondemand/$logical.txt" ;;
		white_list|black_list)
			jq -r --arg k "${logical%_list}Cidrs" --arg v "$v" '.xrayLists[$k][]|select(contains(":")==($v=="6"))' snapshot >cidrs || {
				eng_record_fail "加载 ipset 名单" "提取黑白名单 IP/CIDR（${logical}）失败"
				return 1
			}
			f=cidrs ;;
		*) continue ;;
		esac
		if ! awk -v s="$name" 'NF && $1 !~ /^#/ {if(NF!=1||$1!~/^[0-9a-fA-F:.\/]+$/)exit 1;print "add",s,$1}' "$f" >entries; then
			eng_record_fail "加载 ipset 名单" "集合 ${name} 包含非法 IP/CIDR 条目"
			return 1
		fi
		if [ -s entries ]; then
			if ! _serr=$(ipset -! restore <entries 2>&1); then
				eng_record_fail "加载 ipset 名单" "导入 IPv${v} 集合 ${name} 条目失败" "$(printf '%s\n' "$_serr" | head -n 1)"
				return 1
			fi
		fi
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
		select_family "$family" || exit 1
		dual_table nat del || { eng_record_fail "清理旧防火墙" "清理 IPv${family} nat 表旧规则失败" "${DUAL_LAST_ERR:-}"; exit 1; }
		dual_table mangle del || { eng_record_fail "清理旧防火墙" "清理 IPv${family} mangle 表旧规则失败" "${DUAL_LAST_ERR:-}"; exit 1; }
		dual_table filter del || { eng_record_fail "清理旧防火墙" "清理 IPv${family} filter 表旧规则失败" "${DUAL_LAST_ERR:-}"; exit 1; }
		host_routes del || exit 1
	done
	dns_bin=chinadns-ng
	[ ! -f smart ] || dns_bin=smartdns
	stop_worker dns.worker "$bins/$dns_bin" "$PWD/dns.conf" "$tag" || exit 1
	if [ -f ipt2socks.worker ]; then
		local redir_port=""
		redir_port=$(sed -n 's/.*"redirPort"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' core.json 2>/dev/null | head -n 1)
		[ -n "$redir_port" ] || redir_port=3333
		stop_worker ipt2socks.worker "$bins/ipt2socks" "$redir_port" "$tag" || exit 1
	fi
	local core_bin="" core_cfg=""
	core_bin=$(slot_core_bin "$PWD") || core_bin="$bins/xray"
	core_cfg=$(slot_core_cfg "$PWD")
	stop_worker core.worker "$core_bin" "$core_cfg" "$tag" || exit 1
	host_stop_airport_sidecars "$PWD" "$tag"
	local slot_tag="${key#"${key%?}"}"
	for family in 6 4;do
		select_family "$family" && dual_table guard del || exit 1
	done
	for item in "fss_"*"_${slot_tag}.owned"; do
		[ -f "$item" ] || continue
		regular "$item" && ipset destroy "${item%.owned}" && rm "$item" || exit 1
		set_cnt=$((set_cnt+1))
	done
	eng_log "清除${tag}ipset规则集（销毁 ${set_cnt} 个集合）..."
	cd .. && rm -rf "$dir"
)

upstreams() {
	local role="$1" i net opt entry result="" wan_refreshed=0
	for i in 1 2 3; do
		[ "$(dbus get ss_basic_chng_${role}_dns_${i}_chk)" = 1 ] || continue
		net=$(dbus get ss_basic_chng_${role}_net_${i}_typ)
		case "$net" in udp|tcp|dot) ;; *) continue ;; esac
		opt=$(dbus get ss_basic_chng_${role}_${net}_${i}_opt)
		if [ "$opt" = 99 ];then opt=$(dbus get ss_basic_chng_${role}_${net}_${i}_usr);fi
		case "$opt" in
		isp_udp_*)
			if [ "$wan_refreshed" = 0 ]; then
				fss_wan_refresh >/dev/null 2>&1 || :
				wan_refreshed=1
			fi
			opt=$(fss_wan_dns_upstream "${opt#isp_udp_}" 2>/dev/null) || opt=""
			[ -n "$opt" ] || continue ;;
		esac
		[ "$net" != dot ] || net=tls
		printf '%s\n' "$opt" | grep -Eq '^[A-Za-z0-9.:_@#%/-]+$' || return 1
		case "$opt" in *:*) case "$opt" in *:*:*) : ;; *) opt="${opt%:*}#${opt##*:}" ;; esac ;; esac
		entry="$net://$opt"
		case ",$result," in *",$entry,"*) continue ;; esac
		result="$result${result:+,}$entry"
	done
	if [ -z "$result" ]; then
		if [ "$role" = china ]; then
			fss_wan_refresh >/dev/null 2>&1 || :
			opt=$(fss_wan_dns_upstream 1 2>/dev/null) || opt=""
			case "$opt" in ""|127.*|::1) opt=223.5.5.5 ;; esac
			case "$opt" in *:*) case "$opt" in *:*:*) : ;; *) opt="${opt%:*}#${opt##*:}" ;; esac ;; esac
			result="udp://$opt"
			[ "$opt" = "223.5.5.5" ] || result="$result,udp://223.5.5.5"
		else
			result="tcp://8.8.8.8,tcp://1.1.1.1"
		fi
	fi
	printf '%s\n' "$result"
}

host_stop_airport_sidecars() {
	local dir="${1:-$PWD}" tag="${2:-}" wf sc_cfg
	[ -d "$dir/airport" ] || return 0
	for wf in "$dir"/airport/sidecar_*.worker; do
		[ -f "$wf" ] || continue
		sc_cfg="${wf%.worker}.conf"
		stop_worker "$wf" "$bins/smartdns" "$sc_cfg" "$tag" || :
	done
}

host_start_airport_sidecars() {
	local sc_cfg wf sc_port pid ticks
	[ -d "$PWD/airport" ] || return 0
	for sc_cfg in "$PWD"/airport/sidecar_*.conf; do
		[ -s "$sc_cfg" ] || continue
		wf="${sc_cfg%.conf}.worker"
		sc_port=$(awk '$1=="bind"{split($2,a,":");print a[2];exit}' "$sc_cfg" 2>/dev/null)
		if ! owned "$wf" "$bins/smartdns" "$sc_cfg" 2>/dev/null; then
			worker "$wf" "$bins/smartdns" -f -p - -c "$sc_cfg" || return 1
		fi
		if [ -n "$sc_port" ] && [ -s "$wf" ]; then
			read -r pid ticks <"$wf"
			"$proc" wait --pid "$pid" --proto udp4 --port "$sc_port" --timeout-ms 4000 >/dev/null || return 1
		fi
	done
}

host_generate_hosts() {
	local outfile="$PWD/fss_hosts" tmpfile="$PWD/fss_hosts.tmp"
	local seen_files="" f="" real_f="" dnsmasq_conf="" fsize=0 custom_dm="/jffs/configs/dnsmasq.d/custom.conf"
	rm -f "$outfile" "$tmpfile"
	type nvram >/dev/null 2>&1 || return 0
	[ -r /etc/dnsmasq.conf ] && dnsmasq_conf="/etc/dnsmasq.conf"
	[ -z "$dnsmasq_conf" ] && [ -r /tmp/etc/dnsmasq.conf ] && dnsmasq_conf="/tmp/etc/dnsmasq.conf"
	{
		for f in /etc/hosts /tmp/etc/hosts /etc/hosts.dnsmasq /tmp/etc/hosts.dnsmasq; do
			[ -r "$f" ] && [ -s "$f" ] || continue
			real_f=$(readlink -f "$f" 2>/dev/null || echo "$f")
			[ -n "$real_f" ] || real_f="$f"
			case "$seen_files" in *"|$real_f|"*) continue ;; esac
			seen_files="${seen_files}|${real_f}|"
			cat "$f" 2>/dev/null; echo ""
		done
		for f in "$dnsmasq_conf" "$custom_dm"; do
			[ -n "$f" ] && [ -r "$f" ] && [ -s "$f" ] || continue
			while IFS= read -r hf; do
				[ -n "$hf" ] && [ -r "$hf" ] && [ -s "$hf" ] || continue
				real_f=$(readlink -f "$hf" 2>/dev/null || echo "$hf")
				[ -n "$real_f" ] || real_f="$hf"
				case "$seen_files" in *"|$real_f|"*) continue ;; esac
				fsize=$(wc -c <"$real_f" 2>/dev/null | awk '{print $1}')
				[ -n "$fsize" ] && [ "$fsize" -gt 262144 ] 2>/dev/null && continue
				seen_files="${seen_files}|${real_f}|"
				cat "$real_f" 2>/dev/null; echo ""
			done <<-EOF_ADDN
			$(tr -d '\r' <"$f" 2>/dev/null | awk -F '=' '/^[ \t]*addn-hosts=/ { sub(/[ \t]*#.*$/, "", $2); sub(/^[ \t]+/, "", $2); sub(/[ \t]+$/, "", $2); if ($2 != "") print $2 }')
			EOF_ADDN
			tr -d '\r' <"$f" 2>/dev/null | awk '
				/^[ \t]*address=\// {
					line = $0; sub(/^[ \t]*address=\//, "", line); sub(/[ \t]*#.*$/, "", line)
					n = split(line, parts, "/")
					if (n < 2) next
					ip = parts[n]; gsub(/^[ \t]+|[ \t]+$/, "", ip)
					if (ip == "" || ip == "#" || ip == "0.0.0.0" || ip == "::") next
					if (ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || (index(ip, ":") > 0 && ip ~ /^[0-9a-fA-F:]+$/)) {
						for (i = 1; i < n; i++) {
							dom = parts[i]; gsub(/^[ \t]+|[ \t]+$/, "", dom)
							sub(/^\.+/, "", dom); sub(/\.+$/, "", dom)
							if (dom != "") print ip, dom
						}
					}
				}
			'
		done
	} | tr -d '\r' | awk '
		{
			sub(/#.*$/, "")
			if (NF < 2) next
			ip = $1
			if (!(ip ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || (index(ip, ":") > 0 && ip ~ /^[0-9a-fA-F:]+$/))) next
			if (ip == "0.0.0.0" || ip == "::") next
			out = ""
			for (i = 2; i <= NF; i++) {
				h = $i; sub(/\.+$/, "", h)
				if (h == "") continue
				key = ip " " tolower(h)
				if (!(key in seen)) { seen[key] = 1; out = (out == "" ? h : out " " h) }
			}
			if (out != "") print ip, out
		}
	' >"$tmpfile" 2>/dev/null || :
	if [ -s "$tmpfile" ]; then
		mv -f "$tmpfile" "$outfile"
	else
		rm -f "$tmpfile"
	fi
}

fss_valid_ip46() {
	case "$1" in
	*.*) printf '%s\n' "$1" | awk -F. 'NR!=1||NF!=4{exit 1}{for(i=1;i<=4;i++)if($i!~/^[0-9]+$/||length($i)>3||$i+0>255)exit 1}' && return 0 ;;
	*:*) printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F:]+$' && return 1 ;;
	esac
	return 2
}
fss_is_domain_name() {
	[ -n "$1" ] || return 1
	printf '%s' "$1" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$|:' && return 1
	printf '%s\n' "$1" | awk 'BEGIN {regex = "^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$"} $0 ~ regex { print }'
}

host_airport_resolve_ip() {
	local host="$1" cache_file="$PWD/airport/resolve.cache" dns_srv="" resolved="" _ch="" _cip="" isp1=""
	[ -n "$host" ] || return 1
	if [ -r "$cache_file" ]; then
		while IFS=' ' read -r _ch _cip; do
			if [ "$_ch" = "$host" ]; then
				[ "$_cip" != "-" ] || return 1
				printf '%s\n' "$_cip"
				return 0
			fi
		done <"$cache_file"
	fi
	if [ -z "${FSS_WAN_UNIT:-}" ]; then
		fss_wan_refresh >/dev/null 2>&1 || :
	fi
	isp1=$(printf '%s\n' "${FSS_WAN_DNS:-}" | awk 'NF && $1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $1; exit}')
	for dns_srv in "$isp1" 223.5.5.5 119.29.29.29; do
		[ -n "$dns_srv" ] || continue
		resolved=$("$bins/dnsclient" -4 -t 2 -i 0 "@$dns_srv" "$host" 2>/dev/null | head -n1)
		if printf '%s\n' "$resolved" | awk -F. 'NF!=4{exit 1}{for(i=1;i<=4;i++)if($i!~/^[0-9]+$/||$i+0>255)exit 1}'; then
			printf '%s %s\n' "$host" "$resolved" >>"$cache_file" 2>/dev/null || :
			printf '%s\n' "$resolved"
			return 0
		fi
	done
	printf '%s -\n' "$host" >>"$cache_file" 2>/dev/null || :
	return 1
}

host_append_active_node_ips() {
	local v="$1" out="$2" raw_tmp="$PWD/.active_node_ips.$$"
	: >"$raw_tmp"
	if [ -s "$PWD/standalone.json" ]; then
		jq -r '[
			(.server // empty),
			(.server_addr // empty),
			(.relay.server // empty),
			(.endpoints[]? | (.server // empty), (.server_addr // empty)),
			((.proxy // empty) | sub("^[a-zA-Z0-9+.-]+://";"") | sub("^[^@]*@";"") | sub("/.*$";"") |
				if startswith("[") then sub("\\]:[0-9]+$";"") | ltrimstr("[") else sub(":[0-9]+$";"") end)
		][] | select(type=="string" and length>0)' "$PWD/standalone.json" 2>/dev/null >>"$raw_tmp" || :
	fi
	if [ -s "$PWD/xray.json" ]; then
		jq -r '[(.outbounds[]? | select((.tag // "") | startswith("proxy")) | (.settings.vnext[]?.address // empty), (.settings.servers[]?.address // empty), (.settings.address // empty), (.settings.server // empty), ((.settings.peers[]?.endpoint // empty) | if startswith("[") then sub("\\]:[0-9]+$";"") | ltrimstr("[") else sub(":[0-9]+$";"") end), ((.streamSettings.xdriveSettings.endpoint // .streamSettings.xdriveSettings.s3.endpoint // empty) | select(test("^[a-zA-Z][a-zA-Z0-9+.-]*://")) | sub("^[a-zA-Z][a-zA-Z0-9+.-]*://";"") | sub("^[^@]*@";"") | sub("/.*$";"") | if startswith("[") then sub("\\]:[0-9]+$";"") | ltrimstr("[") else sub(":[0-9]+$";"") end))][] | select(type=="string" and length>0)' "$PWD/xray.json" 2>/dev/null >>"$raw_tmp" || :
	fi
	if [ -s "$raw_tmp" ]; then
		awk -v fam="$v" '
			{
				s = $0
				gsub(/^[ \t\r]+|[ \t\r]+$/, "", s)
				gsub(/^\[|\].*$/, "", s)
				if (fam == 4) {
					if (s ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && s !~ /^127\./) {
						n = split(s, o, ".")
						ok = (n == 4)
						for (i = 1; i <= 4; i++) if (o[i]+0 > 255) ok = 0
						if (ok && !seen[s]++) print s
					}
				} else {
					if (index(s, ":") > 0 && s ~ /^[0-9a-fA-F:]+$/ && s != "::1" && !seen[tolower(s)]++) print tolower(s)
				}
			}
		' "$raw_tmp" >>"$out" 2>/dev/null || :
	fi
	rm -f "$raw_tmp"
}

host_build_router_list() {
	local out="$PWD/router.list" raw_b64="" tmp_u="$PWD/.router_user.$$"
	rm -f "$out" "$tmp_u"
	[ -s "$PWD/rotlist" ] || [ -n "$(dbus get ss_basic_router_domains 2>/dev/null)" ] || return 0
	raw_b64=$(dbus get ss_basic_router_domains 2>/dev/null || true)
	if [ -n "$raw_b64" ]; then
		printf '%s' "$raw_b64" | base64 -d 2>/dev/null >"$tmp_u" || : >"$tmp_u"
	else
		: >"$tmp_u"
	fi
	{
		[ -s "$PWD/rotlist" ] && cat "$PWD/rotlist"
		echo ""
		[ -s "$tmp_u" ] && cat "$tmp_u"
	} | awk '
		{
			sub(/\r$/, "")
			sub(/#.*/, "")
			gsub(/^[ \t]+|[ \t]+$/, "")
			if ($0 == "") next
			s = tolower($0)
			sub(/^[a-z0-9+.-]+:\/\//, "", s)
			sub(/[\/?#].*$/, "", s)
			sub(/:[0-9]+$/, "", s)
			sub(/^(domain|full):/, "", s)
			sub(/^\*\./, "", s)
			sub(/^\.+/, "", s)
			sub(/\.+$/, "", s)
			if (s ~ /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/ && split(s, a, ".") <= 8 && !(s in seen)) {
				seen[s] = 1
				print s
			}
		}
	' >"$out.tmp.$$" 2>/dev/null && mv -f "$out.tmp.$$" "$out" || rm -f "$out.tmp.$$"
	rm -f "$tmp_u"
	[ -s "$out" ] || rm -f "$out"
}

host_append_active_node_domains() {
	local out="$1" raw_tmp="$PWD/airport/.active_nodes.raw" ap_tmp="$PWD/airport/.airport_claimed.txt" dom=""
	: >"$raw_tmp"
	if [ -s "$PWD/standalone.json" ]; then
		jq -r '
			[
				(.server // empty),
				(.server_addr // empty),
				(.relay.server // empty),
				(.endpoints[]? | (.server // empty), (.server_addr // empty)),
				(.proxy // empty)
			][] | select(type=="string" and length>0)
		' "$PWD/standalone.json" 2>/dev/null >>"$raw_tmp" || :
	fi
	if [ -s "$PWD/xray.json" ]; then
		jq -r '
			[
				(.outbounds[]? | select((.tag // "") | startswith("proxy")) |
					(.settings.vnext[]?.address // empty),
					(.settings.servers[]?.address // empty),
					(.settings.address // empty))
			][] | select(type=="string" and length>0)
		' "$PWD/xray.json" 2>/dev/null >>"$raw_tmp" || :
	fi
	if [ -s "$PWD/snapshot" ]; then
		jq -r '
			(.mainId // "") as $m |
			[ (.nodes // [])[] | select(.id == $m) |
				(.server // empty), (.anytls_server // empty), (.hy2_server // empty),
				(.mieru_server // empty), (.naive_server // empty),
				((.tuic_json // "") | if type=="string" and length>0 then (fromjson? | (.relay.server // .server // empty)) else empty end)
			][] | select(type=="string" and length>0)
		' "$PWD/snapshot" 2>/dev/null >>"$raw_tmp" || :
	fi
	[ -s "$raw_tmp" ] || { rm -f "$raw_tmp"; return 0; }
	: >"$ap_tmp"
	if [ -s "$PWD/airport/ss_node_domains_airport_targets.tsv" ]; then
		local sep="" _tid="" _aid="" _albl="" _aplan="" _adom="" _aurls=""
		sep=$(printf '\037')
		while IFS="$sep" read -r _tid _aid _albl _aplan _adom _aurls; do
			[ -s "$_adom" ] && cat "$_adom"
		done <"$PWD/airport/ss_node_domains_airport_targets.tsv" | tr 'A-Z' 'a-z' >"$ap_tmp" 2>/dev/null || :
	fi
	awk -v apf="$ap_tmp" '
		BEGIN {
			while ((getline line < apf) > 0) {
				gsub(/^[ \t\r]+|[ \t\r]+$/, "", line)
				if (line != "") ap[tolower(line)] = 1
			}
			close(apf)
		}
		{
			s = tolower($0)
			gsub(/^[ \t\r]+|[ \t\r]+$/, "", s)
			sub(/^[a-z0-9+.-]+:\/\//, "", s)
			sub(/^.*@/, "", s)
			sub(/[\/?#].*$/, "", s)
			if (s ~ /^\[/) next
			sub(/:[0-9]+$/, "", s)
			sub(/\.+$/, "", s)
			if (s == "" || s == "localhost" || index(s, ".") == 0) next
			if (s ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) next
			if (s ~ /:/) next
			if (s !~ /^[a-z0-9.-]+$/) next
			if (s in ap) next
			if (!seen[s]++) print s
		}
	' "$raw_tmp" >"$raw_tmp.norm" 2>/dev/null || :
	if [ -s "$raw_tmp.norm" ]; then
		if [ -s "$out" ]; then
			awk '
				NR==FNR { gsub(/\r/,""); if ($0!="") have[tolower($0)]=1; next }
				{ if (!have[$0]) print $0 }
			' "$out" "$raw_tmp.norm" >>"$out" 2>/dev/null || :
		else
			mv -f "$raw_tmp.norm" "$out" 2>/dev/null || :
		fi
	fi
	rm -f "$raw_tmp" "$raw_tmp.norm" "$ap_tmp"
}

host_prepare_airport_dns() {
	local conf_dir="/koolshare/configs/fancyss" nt_out="" prev_cache=""
	if [ -n "${fss_joint_previous:-}" ] && [ -s "${fss_joint_previous}/airport/resolve.cache" ]; then
		prev_cache="${fss_joint_previous}/airport/resolve.cache"
	fi
	rm -rf "$PWD/airport"
	type nvram >/dev/null 2>&1 && [ -d "$conf_dir" ] || return 0
	mkdir -p "$PWD/airport" || return 1
	[ -z "$prev_cache" ] || cp -f "$prev_cache" "$PWD/airport/resolve.cache" 2>/dev/null || :
	if [ -s "$conf_dir/airport_special.list" ] && [ -s "$conf_dir/node_airport_domains.txt" ]; then
		nt_out=$("$tool" airport-dns-runtime \
			--conf-dir "$conf_dir" \
			--airport-domains "$conf_dir/node_airport_domains.txt" \
			--output-dir "$PWD/airport" 2>/dev/null) || nt_out=""
	fi
	if [ -s "$PWD/airport/ss_node_domains_other.txt" ]; then
		cp -f "$PWD/airport/ss_node_domains_other.txt" "$PWD/airport/node_direct.txt"
	elif [ ! -s "$PWD/airport/ss_node_domains_airport_targets.tsv" ] && [ -s "$conf_dir/node_direct_domains.txt" ]; then
		cp -f "$conf_dir/node_direct_domains.txt" "$PWD/airport/node_direct.txt"
	fi
	host_append_active_node_domains "$PWD/airport/node_direct.txt"
	if [ -f "$PWD/airport/resolve.cache" ] && [ "$(ls -A "$PWD/airport" 2>/dev/null | wc -l)" = 1 ]; then
		rm -f "$PWD/airport/resolve.cache"
	fi
	[ -n "$(ls -A "$PWD/airport" 2>/dev/null)" ] || rmdir "$PWD/airport" 2>/dev/null || :
	return 0
}

host_emit_chng_cache_block() {
	local dom=""
	chinadns_load_cache_cfg
	echo "# === FANCYSS_CHNG_CACHE_BEGIN ==="
	echo "# dns 缓存"
	if [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
		echo "cache 0"
	else
		echo "cache ${CHNG_CACHE_SIZE}"
		echo "cache-stale ${CHNG_CACHE_STALE}"
		echo "cache-refresh ${CHNG_CACHE_REFRESH}"
		[ "${CHNG_CACHE_TTL_MIN}" -gt 0 ] && echo "cache-min-ttl ${CHNG_CACHE_TTL_MIN}"
		[ "${CHNG_CACHE_TTL_MAX}" -gt 0 ] && echo "cache-max-ttl ${CHNG_CACHE_TTL_MAX}"
		echo "cache-nodata-ttl ${CHNG_CACHE_NODATA_TTL}"
		for dom in $(chinadns_emit_nocache_domains); do
			echo "cache-ignore ${dom}"
		done
		echo "cache-db ${root}/chinadns_cache.db${chng_cache_suffix:-}"
	fi
	echo ""
	echo "# verdict 缓存 (用于 tag:none 域名)"
	if [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
		echo "verdict-cache 0"
	else
		echo "verdict-cache ${CHNG_VERDICT_SIZE}"
		echo "verdict-cache-db ${root}/chinadns_verdict_cache.db${chng_cache_suffix:-}"
	fi
	echo "# === FANCYSS_CHNG_CACHE_END ==="
}

host_emit_smrt_cache_block() {
	local cache_file="$1" _pref="no" _exp="no" _ckpt="86400"
	echo "# === FANCYSS_SMRT_CACHE_BEGIN ==="
	if [ "${SMRT_CACHE_ENABLE}" = "0" ] || [ "${SMRT_CACHE_SIZE}" = "0" ]; then
		echo 'cache-size 0'
		echo 'cache-persist no'
		echo "cache-file ${cache_file}"
		echo 'prefetch-domain no'
		echo 'serve-expired no'
	else
		[ "${SMRT_CACHE_PREFETCH}" = "1" ] && _pref="yes"
		[ "${SMRT_CACHE_SERVE_EXPIRED}" = "1" ] && _exp="yes"
		[ "${SMRT_CACHE_PERSIST}" = "1" ] && _ckpt="${SMRT_CACHE_CHECKPOINT}"
		echo "cache-size ${SMRT_CACHE_SIZE}"
		echo "cache-persist yes"
		echo "cache-file ${cache_file}"
		echo "prefetch-domain ${_pref}"
		echo "serve-expired ${_exp}"
		echo "serve-expired-ttl ${SMRT_CACHE_SERVE_EXPIRED_TTL}"
		echo "serve-expired-reply-ttl ${SMRT_CACHE_SERVE_EXPIRED_REPLY_TTL}"
		echo "cache-checkpoint-time ${_ckpt}"
		[ "${SMRT_CACHE_TTL_MIN}" -gt 0 ] && echo "rr-ttl-min ${SMRT_CACHE_TTL_MIN}"
		[ "${SMRT_CACHE_TTL_MAX}" -gt 0 ] && echo "rr-ttl-max ${SMRT_CACHE_TTL_MAX}"
		[ "${SMRT_CACHE_TTL_REPLY_MAX}" -gt 0 ] && echo "rr-ttl-reply-max ${SMRT_CACHE_TTL_REPLY_MAX}"
	fi
	echo "# === FANCYSS_SMRT_CACHE_END ==="
}

host_emit_smrt_nocache_block() {
	local nc_file="$1"
	echo "# === FANCYSS_SMRT_NOCACHE_BEGIN ==="
	if [ -s "$nc_file" ]; then
		echo "domain-set -name nocache -file $nc_file"
		echo 'domain-rules /domain-set:nocache/ -no-cache'
	fi
	echo "# === FANCYSS_SMRT_NOCACHE_END ==="
}

host_replace_marked_block() {
	local src="$1" begin_m="$2" end_m="$3" repl="$4" dst="$5"
	awk -v bm="$begin_m" -v em="$end_m" -v rf="$repl" '
		$0 == bm {
			if (!done) {
				while ((getline line < rf) > 0) print line
				close(rf)
				done = 1
			}
			in_blk = 1
			next
		}
		in_blk {
			if ($0 == em) in_blk = 0
			next
		}
		{ print }
		END { if (!done || in_blk) exit 1 }
	' "$src" >"$dst"
}

host_smartdns() (
	local v6="$1" k group sets smrt_mode="" direct_chn="chn" is_router=0 block_resov="" node_v4_only="" _udp_ok=0
	local ign4="" ign6="" ign_flags="" _pref="no" _exp="no" _ckpt="86400" cache_base=""
	local sep target_id aid albl aplan adom aurls proto raw saddr sport shost shost_ip tip grp grp_srv
	local ap_server_file="$PWD/airport/smart_servers.conf" ap_rules_file="$PWD/airport/smart_rules.conf"
	local ap_v6_file="$PWD/airport/smart_v6.conf" ap_dns_f="" node_v6_act="-6"
	type nvram >/dev/null 2>&1 && is_router=1
	. /koolshare/scripts/ss_base_dns.sh || exit 1
	. /koolshare/scripts/ss_dns_smartdns.sh || exit 1
	base64_decode() { base64 -d; }
	run() { "$@"; }
	echo_date() { eng_log "$*"; }
	fss_wan_refresh >/dev/null 2>&1 || :
	jq -e '.capabilities.tproxyV4!=false' snapshot >/dev/null && _udp_ok=1
	proxy_core_supports_udp() { [ "$_udp_ok" = 1 ]; }
	ss_basic_smrt_chn_dns=$(dbus get ss_basic_smrt_chn_dns)
	ss_basic_smrt_gfw_dns=$(dbus get ss_basic_smrt_gfw_dns)
	ss_basic_add_ispdns=$(dbus get ss_basic_add_ispdns)
	smrt_mode=$(dbus get ss_basic_smrt 2>/dev/null)
	case "$smrt_mode" in 1|2|3) ;; *) smrt_mode=1 ;; esac
	block_resov=$(dbus get ss_basic_block_resov 2>/dev/null)
	node_v4_only=$(dbus get ss_basic_node_ipv4_only 2>/dev/null)
	[ "$node_v4_only" = 1 ] && node_v6_act="#6"
	[ "$smrt_mode" = 3 ] && direct_chn="chn0"
	smartdns_group_items_tsv chn >.smrt_items_chn.tsv || :
	smartdns_group_items_tsv gfw >.smrt_items_gfw.tsv || :
	smartdns_group_items_tsv() {
		case "$1" in
		chn) cat .smrt_items_chn.tsv ;;
		gfw) cat .smrt_items_gfw.tsv ;;
		esac
	}
	: >smart && : >upstreams || exit 1
	if [ "$smrt_mode" = 3 ]; then
		smartdns_append_group_servers ./upstreams 3 chn chn0_group &&
			smartdns_append_group_servers ./upstreams 3 chn chn_group &&
			smartdns_append_group_servers ./upstreams 3 gfw chn_fallback &&
			smartdns_append_group_servers ./upstreams 3 gfw gfw_group &&
			smartdns_append_group_servers ./upstreams 3 chn chn_default &&
			smartdns_append_group_servers ./upstreams 3 gfw gfw_default || exit 1
		if [ ! -s whitelist_ip.txt ]; then
			: >whitelist_ip.txt
			if [ -s cn4 ]; then
				sed 's/^/whitelist-ip /' cn4 >>whitelist_ip.txt
			elif "$bins/geotool" geoip-export -i "$dat/geoip.dat" -c cn --ipv4 -o cn4.smrt >/dev/null 2>&1; then
				sed 's/^/whitelist-ip /' cn4.smrt >>whitelist_ip.txt
				rm -f cn4.smrt
			fi
			if [ -s cn6 ]; then
				sed 's/^/whitelist-ip /' cn6 >>whitelist_ip.txt
			elif [ "$v6" = 1 ] && "$bins/geotool" geoip-export -i "$dat/geoip.dat" -c cn --ipv6 -o cn6.smrt >/dev/null 2>&1; then
				sed 's/^/whitelist-ip /' cn6.smrt >>whitelist_ip.txt
				rm -f cn6.smrt
			fi
		fi
	else
		smartdns_append_group_servers ./upstreams "$smrt_mode" chn chn_group &&
			smartdns_append_group_servers ./upstreams "$smrt_mode" gfw gfw_group || exit 1
	fi
	rm -f .smrt_items_chn.tsv .smrt_items_gfw.tsv
	grep -q -- '-group chn' upstreams && grep -q -- '-group gfw' upstreams || exit 1
	ign4=$(jq -er '.v4.sets.ignlist' dual/dual.json) || exit 1
	ign6=$(jq -r '.v6.sets.ignlist6 // empty' dual/dual.json)
	ign_flags="#4:$ign4${ign6:+,#6:$ign6}"
	if [ -d "$PWD/airport" ]; then
		: >"$ap_server_file"; : >"$ap_rules_file"; : >"$ap_v6_file"
		for ap_dns_f in "$PWD"/airport/ss_node_domains_airport_dns_*.txt; do
			[ -s "$ap_dns_f" ] || continue
			grp="airport_dns_$(basename "$ap_dns_f" .txt | sed 's/^ss_node_domains_airport_dns_//')"
			{
				echo "domain-set -name $grp -file $ap_dns_f"
				echo "domain-rules /domain-set:$grp/ -p $ign_flags -c none -n $direct_chn"
			} >>"$ap_rules_file"
			echo "address /domain-set:$grp/-6" >>"$ap_v6_file"
		done
		if [ -s "$PWD/airport/ss_node_domains_airport_targets.tsv" ]; then
			sep=$(printf '\037')
			while IFS="$sep" read -r target_id aid albl aplan adom aurls; do
				[ -n "$target_id" ] && [ -s "$adom" ] && [ -s "$aurls" ] || continue
				grp="airport_${target_id}"
				grp_srv=0
				: >"$PWD/airport/srv_${target_id}.tmp"
				while IFS="$sep" read -r proto raw saddr sport shost shost_ip; do
					[ -n "$proto" ] || continue
					tip=""
					if [ -n "$shost_ip" ]; then
						tip="$shost_ip"
					elif [ -n "$shost" ]; then
						tip=$(host_airport_resolve_ip "$shost" 2>/dev/null || true)
					fi
					case "$proto" in
					https)
						if [ -n "$tip" ]; then
							printf 'server-https %s -group %s -exclude-default-group -host-ip %s\n' "$raw" "$grp" "$tip" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						elif [ -z "$shost" ]; then
							printf 'server-https %s -group %s -exclude-default-group\n' "$raw" "$grp" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						fi ;;
					tls)
						if [ -n "$tip" ] && [ -n "$shost" ]; then
							printf 'server-tls %s:%s -group %s -exclude-default-group -host-ip %s\n' "$shost" "$sport" "$grp" "$tip" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						elif [ -z "$shost" ] && [ -n "$saddr" ]; then
							printf 'server-tls %s -group %s -exclude-default-group\n' "${raw#tls://}" "$grp" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						fi ;;
					quic)
						if [ -n "$tip" ]; then
							printf 'server-quic %s -group %s -exclude-default-group -host-ip %s\n' "$raw" "$grp" "$tip" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						elif [ -z "$shost" ]; then
							printf 'server-quic %s -group %s -exclude-default-group\n' "$raw" "$grp" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						fi ;;
					tcp)
						if [ -n "$shost" ] && [ -n "$tip" ]; then
							printf 'server-tcp %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "$tip" "$sport")" "$grp" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						elif [ -z "$shost" ] && [ -n "$saddr" ]; then
							printf 'server-tcp %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "$saddr" "$sport")" "$grp" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						fi ;;
					udp)
						if [ -n "$shost" ] && [ -n "$tip" ]; then
							printf 'server %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "$tip" "$sport")" "$grp" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						elif [ -z "$shost" ] && [ -n "$saddr" ]; then
							printf 'server %s -group %s -exclude-default-group\n' "$(smartdns_format_addr "$saddr" "$sport")" "$grp" >>"$PWD/airport/srv_${target_id}.tmp"
							grp_srv=$((grp_srv + 1))
						fi ;;
					esac
				done <<-EOF_U
				$(fss_airport_runtime_iter_dns_items_tsv_from_file "$aurls" 2>/dev/null)
				EOF_U
				if [ "$grp_srv" -gt 0 ]; then
					cat "$PWD/airport/srv_${target_id}.tmp" >>"$ap_server_file"
					{
						echo "domain-set -name $grp -file $adom"
						echo "domain-rules /domain-set:$grp/ -p $ign_flags -c none -n $grp"
					} >>"$ap_rules_file"
					echo "address /domain-set:$grp/$node_v6_act" >>"$ap_v6_file"
					eng_log "ℹ️检测到机场【${albl:-$aid}】专属节点 DNS，已加载 smartdns 专属组（${grp}）。"
				else
					eng_log "⚠️ 机场【${albl:-$aid}】专属 DNS 引导未获得可用上游，回退到直连解析。"
					cat "$adom" >>"$PWD/airport/node_direct.txt"
				fi
				rm -f "$PWD/airport/srv_${target_id}.tmp"
			done <"$PWD/airport/ss_node_domains_airport_targets.tsv"
		fi
	fi
	smartdns_load_cache_cfg "$smrt_mode"
	smartdns_write_nocache_domains "$PWD/nocache.txt"
	cache_base="${root}/smartdns_${smrt_mode}.cache"
	{
		if [ "$v6" = 1 ]; then
			echo "bind [::]:1053"
			echo "bind-tcp [::]:1053"
		else
			echo "bind 0.0.0.0:1053"
			echo "bind-tcp 0.0.0.0:1053"
		fi
		echo "log-file $PWD/smart.log"
		echo 'log-size 64k'
		echo 'log-num 1'
		echo 'log-level error'
		[ -s "$PWD/fss_hosts" ] && echo "hosts-file $PWD/fss_hosts"
		[ "$smrt_mode" = 3 ] && [ -s "$PWD/whitelist_ip.txt" ] && echo "conf-file $PWD/whitelist_ip.txt"
		if [ "$is_router" = 1 ]; then
			case "$smrt_mode" in
			1)
				echo 'speed-check-mode ping,tcp:80,tcp:443'
				echo 'response-mode first-ping'
				echo 'dualstack-ip-selection yes'
				echo 'dualstack-ip-selection-threshold 10' ;;
			3)
				echo 'speed-check-mode ping,tcp:80,tcp:443'
				echo 'response-mode fastest-ip'
				echo 'dualstack-ip-selection yes'
				echo 'dualstack-ip-selection-threshold 10' ;;
			*)
				echo 'speed-check-mode none'
				echo 'dualstack-ip-selection no' ;;
			esac
		else
			echo 'speed-check-mode none'
			echo 'dualstack-ip-selection no'
		fi
		host_emit_smrt_cache_block "$cache_base"
		echo 'force-qtype-SOA 65'
		[ -r /etc/ssl/certs/ca-certificates.crt ] && echo 'ca-file /etc/ssl/certs/ca-certificates.crt'
		if [ "$is_router" = 1 ]; then
			echo 'blacklist-ip 10.0.0.0/8'
			echo 'audit-enable yes'
			echo 'audit-file /tmp/smartdns_audit.txt'
			echo 'audit-size 256k'
			echo 'audit-num 1'
		fi
		echo 'proxy-server socks5://127.0.0.1:23456 -name fancy_proxy'
		[ -s "$ap_server_file" ] && cat "$ap_server_file"
		cat upstreams
		echo "domain-set -name chnlist -file $PWD/chn"
		echo "domain-set -name gfwlist -file $PWD/gfw"
		if [ "$is_router" = 1 ] && [ "$smrt_mode" != 2 ]; then
			echo 'domain-rules /domain-set:chnlist/ -c ping,tcp:80,tcp:443 -r first-ping -d yes -n chn'
		else
			echo 'domain-rules /domain-set:chnlist/ -c none -n chn'
		fi
		if [ "$block_resov" = 1 ] && [ -s "$PWD/block_list" ]; then
			echo "domain-set -name block_list -file $PWD/block_list"
			echo 'address /domain-set:block_list/#'
		fi
		if [ -s "$PWD/airport/node_direct.txt" ]; then
			echo "domain-set -name node_direct -file $PWD/airport/node_direct.txt"
			echo "domain-rules /domain-set:node_direct/ -p $ign_flags -c none -n $direct_chn"
		fi
		[ -s "$ap_rules_file" ] && cat "$ap_rules_file"
		for k in white black;do
			jq -r --arg k "${k}Domains" '.xrayLists[$k][]' snapshot >"$k.list" || exit 1
			[ -s "$k.list" ] || continue
			group="$direct_chn";[ "$k" = white ] || group=gfw
			sets=$(jq -er --arg k "${k}_list" '["#4:"+.v4.sets[$k],(if .v6 then "#6:"+.v6.sets[$k] else empty end)]|join(",")' dual/dual.json) || exit 1
			echo "domain-set -name ${k}_list -file $PWD/$k.list"
			echo "domain-rules /domain-set:${k}_list/ -c none -n $group -p $sets"
			if [ "$v6" != 1 ] && [ "$group" = gfw ];then echo 'address /domain-set:black_list/#6';fi
		done
		host_emit_smrt_nocache_block "$PWD/nocache.txt"
		if [ "$v6" = 1 ]; then
			echo 'force-AAAA-SOA no'
		else
			case "$smrt_mode" in
			2|3)
				echo 'force-AAAA-SOA yes'
				echo 'address /domain-set:chnlist/-6'
				[ -s "$PWD/white.list" ] && echo 'address /domain-set:white_list/-6' ;;
			*)
				echo 'force-AAAA-SOA no'
				echo 'address /domain-set:gfwlist/#6' ;;
			esac
		fi
		if [ -s "$PWD/airport/node_direct.txt" ]; then
			echo "address /domain-set:node_direct/$node_v6_act"
		fi
		if [ -s "$ap_v6_file" ]; then
			cat "$ap_v6_file"
		fi
	} >dns.conf || exit 1
	if ! smartdns_attach_ondemand "$PWD/dns.conf" "$PWD/ondemand" "$PWD/dual/dual.json" "$bins/smartdns" "$v6" >/dev/null; then
		eng_log "⚠️ smartdns 分流规则配置装配失败！"
		exit 1
	fi
)

host_dns_bin() {
	if [ -f "$1/smart" ];then echo "$bins/smartdns";else echo "$bins/chinadns-ng";fi
}
host_prune_stale_dns_caches() {
	local dir="${1:-$PWD}" active_cache="" f=""
	[ -s "$dir/dns.conf" ] || return 0
	active_cache=$(awk '$1=="cache-file"{print $2;exit}' "$dir/dns.conf" 2>/dev/null)
	for f in "$root"/smartdns_*_od_*.cache; do
		[ -f "$f" ] || continue
		[ "$f" = "$active_cache" ] || rm -f "$f" 2>/dev/null || :
	done
}
host_dns_start() {
	local keep_cache="${1:-0}" cdb="" vdb=""
	if [ -f smart ];then
		if [ "$keep_cache" != 1 ]; then
			(
				. /koolshare/scripts/ss_dns_smartdns.sh >/dev/null 2>&1 || exit 0
				smrt_mode=$(dbus get ss_basic_smrt 2>/dev/null)
				case "$smrt_mode" in 1|2|3) ;; *) smrt_mode=1 ;; esac
				smartdns_load_cache_cfg "$smrt_mode"
				if [ "${SMRT_CACHE_PERSIST}" != "1" ] || [ "${SMRT_CACHE_ENABLE}" = "0" ] || [ "${SMRT_CACHE_SIZE}" = "0" ]; then
					cdb=$(awk '$1=="cache-file"{print $2;exit}' "$PWD/dns.conf" 2>/dev/null)
					[ -n "$cdb" ] && rm -f "$cdb" >/dev/null 2>&1 || :
				fi
			) || :
		fi
		worker dns.worker "$bins/smartdns" -f -p - -c "$PWD/dns.conf"
	else
		host_start_airport_sidecars || return 1
		if [ "$keep_cache" != 1 ]; then
			type chinadns_load_cache_cfg >/dev/null 2>&1 || . /koolshare/scripts/ss_dns_chinadns.sh >/dev/null 2>&1 || :
			type chinadns_load_cache_cfg >/dev/null 2>&1 && chinadns_load_cache_cfg
			cdb=$(awk '$1=="cache-db"{print $2;exit}' "$PWD/dns.conf" 2>/dev/null)
			vdb=$(awk '$1=="verdict-cache-db"{print $2;exit}' "$PWD/dns.conf" 2>/dev/null)
			if [ "${CHNG_CACHE_PERSIST}" != "1" ] || [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
				[ -n "$cdb" ] && rm -f "$cdb" >/dev/null 2>&1 || :
			fi
			if [ "${CHNG_VERDICT_PERSIST}" != "1" ] || [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
				[ -n "$vdb" ] && rm -f "$vdb" >/dev/null 2>&1 || :
			fi
		fi
		worker dns.worker "$bins/chinadns-ng" -C "$PWD/dns.conf"
	fi
}

# Render chinadns-ng runtime config in $PWD (shared by cold render_dns and hot dns-reload).
host_chinadns() {
	local v6="$1" china trust k sets black="" block_resov="" chng_mode="" cn4_set="" cn6_set=""
	local ign_sets="" node_dnl="" has_node=0 qtimes="" node_v4_only="" no_v6_rules=""
	local use_verdict=0 ap_idx=0 sc_port=7914 ap_blocks="" ap_tags="" sep="" target_id aid albl aplan adom aurls
	local proto raw saddr sport shost shost_ip tip entry req_path no_scheme native_list sc_cfg sc_has
	block_resov=$(dbus get ss_basic_block_resov 2>/dev/null)
	china=$(upstreams china) && trust=$(upstreams trust) || return 1
	jq -e '.xrayLists.blackDomains|length>0' snapshot >/dev/null && black=",black"
	chng_mode=$(dbus get ss_basic_chng 2>/dev/null)
	case "$chng_mode" in 1|2|3) ;; *) chng_mode=3 ;; esac
	cn4_set=$(jq -r '.v4.sets.chnroute // empty' dual/dual.json 2>/dev/null)
	cn6_set=$(jq -r '.v6.sets.chnroute // empty' dual/dual.json 2>/dev/null)
	ign_sets=$(jq -er '[.v4.sets.ignlist,.v6.sets.ignlist6]|map(select(.!=null))|join(",")' dual/dual.json) || return 1
	if [ -d "$PWD/airport" ]; then
		if [ -s "$PWD/airport/ss_node_domains_airport_targets.tsv" ]; then
			. /koolshare/scripts/ss_base_dns.sh || return 1
			sep=$(printf '\037')
			ap_blocks="$PWD/airport/chng_ap_blocks.conf"
			: >"$ap_blocks"
			while IFS="$sep" read -r target_id aid albl aplan adom aurls; do
				[ -n "$target_id" ] && [ -s "$adom" ] && [ -s "$aurls" ] || continue
				ap_idx=$((ap_idx + 1))
				native_list=""; sc_has=0; sc_cfg="$PWD/airport/sidecar_${ap_idx}.conf"
				while IFS="$sep" read -r proto raw saddr sport shost shost_ip; do
					[ -n "$proto" ] || continue
					entry=""; tip=""
					case "$proto" in
					https)
						no_scheme="${raw#*://}"
						case "$no_scheme" in */*) req_path="/${no_scheme#*/}" ;; *) req_path="/dns-query" ;; esac
						if [ -n "$shost" ]; then
							tip=$(host_airport_resolve_ip "$shost" 2>/dev/null || true)
							[ -n "$tip" ] && entry="https://${shost}@${tip}#${sport}${req_path}"
						elif [ -n "$saddr" ]; then
							entry="https://${saddr}#${sport}${req_path}"
						fi ;;
					tls)
						if [ -n "$shost_ip" ] && [ -n "$shost" ]; then
							entry="tls://${shost}@${shost_ip}#${sport}"
						elif [ -n "$shost" ]; then
							tip=$(host_airport_resolve_ip "$shost" 2>/dev/null || true)
							[ -n "$tip" ] && entry="tls://${shost}@${tip}#${sport}"
						elif [ -n "$saddr" ]; then
							entry="tls://${saddr}#${sport}"
						fi ;;
					tcp|udp)
						if [ -n "$shost" ]; then
							tip=$(host_airport_resolve_ip "$shost" 2>/dev/null || true)
							[ -n "$tip" ] && entry="${proto}://${tip}#${sport}"
						elif [ -n "$saddr" ]; then
							entry="${proto}://${saddr}#${sport}"
						fi ;;
					quic)
						[ -n "$shost" ] && tip=$(host_airport_resolve_ip "$shost" 2>/dev/null || true)
						if [ -z "$shost" ] || [ -n "$tip" ]; then
							if [ "$sc_has" = 0 ]; then
								{
									echo "bind 127.0.0.1:${sc_port}"
									echo "log-file /dev/null"
									echo "log-level error"
									echo "cache-size 256"
									echo "prefetch-domain no"
									echo "speed-check-mode none"
									[ -r /etc/ssl/certs/ca-certificates.crt ] && echo "ca-file /etc/ssl/certs/ca-certificates.crt"
									[ "$(dbus get ss_basic_node_ipv4_only 2>/dev/null)" = 1 ] && echo "force-AAAA-SOA yes"
								} >"$sc_cfg"
								sc_has=1
							fi
							if [ -n "$tip" ]; then
								printf 'server-quic %s -host-ip %s\n' "$raw" "$tip" >>"$sc_cfg"
							else
								printf 'server-quic %s\n' "$raw" >>"$sc_cfg"
							fi
						fi ;;
					esac
					[ -z "$entry" ] || native_list="${native_list:+${native_list},}${entry}"
				done <<-EOF_AU
				$(fss_airport_runtime_iter_dns_items_tsv_from_file "$aurls" 2>/dev/null)
				EOF_AU
				if [ -n "$native_list" ] && [ "$sc_has" = 1 ] && [ -s "$sc_cfg" ]; then
					{
						echo "group airport_${ap_idx}"
						echo "group-dnl $adom"
						echo "group-upstream ${native_list},udp://127.0.0.1#${sc_port}"
						echo "group-ipset $ign_sets"
					} >>"$ap_blocks"
					ap_tags="${ap_tags:+${ap_tags},}tag:airport_${ap_idx}"
					sc_port=$((sc_port + 1))
					eng_log "ℹ️检测到机场【${albl:-$aid}】专属节点 DNS，已由 chinadns-ng 原生接管并启用 DoQ 旁路 smartdns。"
				elif [ -n "$native_list" ]; then
					rm -f "$sc_cfg"
					{
						echo "group airport_${ap_idx}"
						echo "group-dnl $adom"
						echo "group-upstream $native_list"
						echo "group-ipset $ign_sets"
					} >>"$ap_blocks"
					ap_tags="${ap_tags:+${ap_tags},}tag:airport_${ap_idx}"
					eng_log "ℹ️检测到机场【${albl:-$aid}】专属节点 DNS，已由 chinadns-ng 原生接管。"
				elif [ "$sc_has" = 1 ] && [ -s "$sc_cfg" ]; then
					{
						echo "group airport_${ap_idx}"
						echo "group-dnl $adom"
						echo "group-upstream udp://127.0.0.1#${sc_port}"
						echo "group-ipset $ign_sets"
					} >>"$ap_blocks"
					ap_tags="${ap_tags:+${ap_tags},}tag:airport_${ap_idx}"
					sc_port=$((sc_port + 1))
					eng_log "ℹ️检测到机场【${albl:-$aid}】专属节点 DNS（DoQ），已启用旁路 smartdns。"
				else
					eng_log "⚠️ 机场【${albl:-$aid}】专属 DNS 引导失败，回退到节点直连组。"
					cat "$adom" >>"$PWD/airport/node_direct.txt"
				fi
			done <"$PWD/airport/ss_node_domains_airport_targets.tsv"
		fi
		[ -s "$PWD/airport/node_direct.txt" ] && node_dnl="$PWD/airport/node_direct.txt"
		if [ -s "$PWD/airport/ss_node_domains_airport_dns.txt" ]; then
			node_dnl="${node_dnl:+${node_dnl},}$PWD/airport/ss_node_domains_airport_dns.txt"
		fi
		[ -n "$node_dnl" ] && has_node=1
	fi
	{
		if [ "$v6" = 1 ]; then
			echo "bind-addr ::"
		else
			echo "bind-addr 0.0.0.0"
		fi
		echo "bind-port 1053"
		echo "proxy-server socks5://127.0.0.1:23456"
		echo "proxy-group gfw$black"
		echo "proxy-protocol tcp,tls,udp"
		echo "china-dns $china"
		echo "trust-dns $trust"
		echo "chnlist-file $PWD/chn"
		echo "gfwlist-file $PWD/gfw"
		if [ "$chng_mode" = 3 ] && [ -n "$cn4_set" ]; then
			echo "chnlist-first"
			echo "ipset-name4 $cn4_set"
			[ "$v6" = 1 ] && [ -n "$cn6_set" ] && echo "ipset-name6 $cn6_set"
			use_verdict=1
		elif [ "$chng_mode" = 2 ]; then
			echo "default-tag gfw"
		else
			echo "default-tag chn"
		fi
		if [ "$has_node" = 1 ]; then
			echo "group node"
			echo "group-dnl $node_dnl"
			echo "group-upstream $china"
			echo "group-ipset $ign_sets"
		fi
		[ -n "$ap_blocks" ] && [ -s "$ap_blocks" ] && cat "$ap_blocks"
		for k in white black;do
			jq -r --arg k "${k}Domains" '.xrayLists[$k][]' snapshot >"$k.list" || return 1
			[ -s "$k.list" ] || continue
			sets=$(jq -er --arg k "${k}_list" '[.v4.sets[$k],.v6.sets[$k]]|map(select(.!=null))|join(",")' dual/dual.json) || return 1
			echo "group $k"
			echo "group-dnl $PWD/$k.list"
			echo "group-ipset $sets"
			if [ "$k" = white ];then echo "group-upstream $china";else echo "group-upstream $trust";fi
		done
		if [ "$block_resov" = 1 ] && [ -s "$PWD/block_list" ]; then
			echo "group null"
			echo "group-dnl $PWD/block_list"
		fi
		# Proxy AAAA filtering is fully managed by actual runtime IPv6 proxy readiness ($v6):
		# drop proxy AAAA whenever v6=0 (disabled, boot-deferred, or kernel fallback), and allow when v6=1.
		node_v4_only=$(dbus get ss_basic_node_ipv4_only 2>/dev/null)
		if [ "$v6" != 1 ]; then
			no_v6_rules="tag:gfw"
			[ -n "$black" ] && no_v6_rules="${no_v6_rules},tag:black"
			[ "$use_verdict" = 1 ] && no_v6_rules="${no_v6_rules},tag:none@ip:non_china"
		fi
		if [ "$node_v4_only" = 1 ]; then
			[ "$has_node" = 1 ] && no_v6_rules="${no_v6_rules:+${no_v6_rules},}tag:node"
			[ -n "$ap_tags" ] && no_v6_rules="${no_v6_rules:+${no_v6_rules},}${ap_tags}"
		fi
		[ -n "$no_v6_rules" ] && echo "no-ipv6 $no_v6_rules"
		echo "filter-qtype 64,65"
		[ -s "$PWD/fss_hosts" ] && echo "hosts $PWD/fss_hosts"
		qtimes=$(dbus get ss_basic_chng_dns_query_times 2>/dev/null)
		case "$qtimes" in 2|3) echo "repeat-times $qtimes" ;; esac
		host_emit_chng_cache_block
	} >dns.conf || return 1
	if ! chinadns_attach_ondemand "$PWD/dns.conf" "$trust" "$PWD/ondemand" "$PWD/dual/dual.json" "$bins/chinadns-ng" "$v6" >/dev/null; then
		eng_log "⚠️ chinadns-ng 分流规则配置装配失败！"
		return 1
	fi
}

# Use the installed resolver and the same private set map as the firewall.
render_dns() {
	eng_load_dns_libs || return 1
	local v6=0 block_resov="" router_has=0
	local fss_joint_owner=1 fss_joint_previous=""
	if [ -n "$active" ] && private_dir "$root/$active" && regular "$root/$active/owner" &&
		[ "$(cat "$root/$active/owner")" = "${id%?}$active" ]; then
		fss_joint_previous="$root/$active"
	fi
	[ ! -e v6.sets ] || v6=1
	block_resov=$(dbus get ss_basic_block_resov 2>/dev/null)
	jq -e '.v4.sets.router != null' dual/dual.json >/dev/null 2>&1 && router_has=1
	local _gerr=""
	if [ -n "$fss_joint_previous" ] && [ -s "$fss_joint_previous/chn" ] && [ -s "$fss_joint_previous/gfw" ] &&
		[ -s "$fss_joint_previous/snapshot" ] &&
		jq -e --slurpfile prev "$fss_joint_previous/snapshot" '.rulesetRev!=null and .rulesetRev==$prev[0].rulesetRev' snapshot >/dev/null 2>&1; then
		cp "$fss_joint_previous/chn" "$PWD/chn" && cp "$fss_joint_previous/gfw" "$PWD/gfw" || {
			eng_record_fail "复用域名规则" "复制基础域名缓存（chn/gfw）失败，请检查 /tmp 空间"
			return 1
		}
		: >geo.plan
		local reused_lbl="chnlist|gfwlist" extra_lbl=""
		if [ "$block_resov" = 1 ]; then
			if [ -s "$fss_joint_previous/block_list" ]; then
				cp "$fss_joint_previous/block_list" "$PWD/block_list" || return 1
				reused_lbl="${reused_lbl}|block_list"
			else
				printf 'site|domain|block-list|%s/block_list\n' "$PWD" >>geo.plan
				extra_lbl="${extra_lbl:+${extra_lbl}|}block_list"
			fi
		fi
		if [ "$router_has" = 1 ]; then
			if [ -s "$fss_joint_previous/rotlist" ]; then
				cp "$fss_joint_previous/rotlist" "$PWD/rotlist" || return 1
				reused_lbl="${reused_lbl}|rotlist"
			else
				printf 'site|domain|rotlist|%s/rotlist\n' "$PWD" >>geo.plan
				extra_lbl="${extra_lbl:+${extra_lbl}|}rotlist"
			fi
		fi
		if [ -s geo.plan ]; then
			if ! _gerr=$("$bins/geotool" batch-export --geosite "$dat/geosite.dat" --geoip "$dat/geoip.dat" --plan geo.plan 2>&1); then
				eng_record_fail "导出域名规则" "geotool 导出 ${extra_lbl} 失败（请检查 geosite.dat 是否完整）" "$(printf '%s\n' "$_gerr" | head -n 1)"
				return 1
			fi
			eng_log "复用基础域名规则缓存：${reused_lbl}（已导出 ${extra_lbl}）"
		else
			eng_log "复用基础域名规则缓存：${reused_lbl}"
		fi
	else
		local exp_lbl="chnlist|gfwlist"
		printf 'site|domain|cn|%s/chn\nsite|domain|gfw|%s/gfw\n' "$PWD" "$PWD" >geo.plan
		if [ "$block_resov" = 1 ]; then
			printf 'site|domain|block-list|%s/block_list\n' "$PWD" >>geo.plan
			exp_lbl="${exp_lbl}|block_list"
		fi
		if [ "$router_has" = 1 ]; then
			printf 'site|domain|rotlist|%s/rotlist\n' "$PWD" >>geo.plan
			exp_lbl="${exp_lbl}|rotlist"
		fi
		eng_log "通过geotool批量导出基础规则：${exp_lbl}"
		if ! _gerr=$("$bins/geotool" batch-export --geosite "$dat/geosite.dat" --geoip "$dat/geoip.dat" --plan geo.plan 2>&1); then
			eng_record_fail "导出域名规则" "geotool 批量导出基础规则（${exp_lbl}）失败，请检查 geosite.dat 或 /tmp 剩余空间" "$(printf '%s\n' "$_gerr" | head -n 1)"
			return 1
		fi
	fi
	if [ "$router_has" = 1 ]; then
		host_build_router_list
	else
		rm -f "$PWD/rotlist" "$PWD/router.list"
	fi
	host_generate_hosts
	host_prepare_airport_dns || {
		eng_record_fail "机场专属 DNS" "准备机场专属 DNS 配置失败"
		return 1
	}
	local dns_listen="0.0.0.0:1053"
	[ "$v6" != 1 ] || dns_listen="[::]:1053"
	if [ "$(jq -r .capabilities.dnsPlan snapshot)" = smartdns ];then
		eng_log "生成smartdns运行时配置（监听 ${dns_listen}）..."
		host_smartdns "$v6" || {
			eng_record_fail "生成 DNS 配置" "生成 SmartDNS 运行时配置失败，请检查「DNS 设定」上游参数"
			return 1
		}
		return 0
	fi
	eng_log "生成chinadns-ng运行时配置（监听 ${dns_listen}）..."
	host_chinadns "$v6" || {
		eng_record_fail "生成 DNS 配置" "生成 ChinaDNS-NG 运行时配置失败，请检查「DNS 设定」上游参数或分流集合"
		return 1
	}
}

# Cold and hot candidates use the same projection and receipt checks.
project_material() (
	local material="$1" key="$2" next="$3"
	cp "$next" snapshot || exit 1
	if [ -f "$material/core.json" ]; then
		cp "$material/core.json" core.json || exit 1
	else
		printf '{"mode":"xray"}\n' >core.json || exit 1
	fi
	if slot_is_standalone .; then
		cp "$material/standalone.json" standalone.json || exit 1
	else
		cp "$material/xray.json" xray.json || exit 1
	fi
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
	if slot_is_standalone .; then
		jq -er '
			[(.socksPort // 23456), "tcp", "4"],
			(if (.redirPort // 0) > 0 then
				(if .ipv6 then
					[.redirPort, "tcp", "4"],
					[.redirPort, "tcp", "6"],
					(if .udp then [.redirPort, "udp", "4"], [.redirPort, "udp", "6"] else empty end)
				else
					[.redirPort, "tcp", "4"],
					(if .udp then [.redirPort, "udp", "4"] else empty end)
				end)
			else empty end) | @tsv
		' core.json >ports || exit 1
	else
		jq -er '.inbounds[]|. as $i|
			(if .tag=="socks-in" or .tag=="api-in" or .tag=="local-socks-in" then ["tcp"]
			else (.settings.network|split(",")) end)[] as $proto |
			[$i.port,$proto,(if $i.listen=="::" then "6" elif $i.listen=="0.0.0.0" then "" else "4" end)]|@tsv' xray.json >ports || exit 1
	fi
)

prepare_slot() (
	local key="${id%?}$slot" material="$root/$gen/material" family xt prefix addrtype all t v4_ok v6_ok v6_req v6_reason v6_udp v6_reason_msg f_ok
	mkdir "$slot" && cd "$slot" && echo "$key" >owner && echo "$iface $addr" >ingress || exit 1
	project_material "$material" "$key" "$root/request.json" || {
		eng_record_fail "配置装配" "运行配置材料投影或回执核对失败（请检查 /tmp 剩余空间或节点配置）"
		exit 1
	}
	read -r v4_ok v6_ok v6_req v6_reason v6_udp <<-EOF
	$(jq -r '[(.v4!=null),(.v6!=null),(.requested==true),(.reason // "-"),(.v6.udpRoute==true)]|@tsv' dual/dual.json)
	EOF
	[ "$v6_reason" != "-" ] || v6_reason=""
	if [ "$v6_req" = true ] && [ "$v6_ok" != true ]; then
		case "$v6_reason" in
		wan_not_ready|deferred) v6_reason_msg="WAN IPv6 尚未就绪" ;;
		ip6tables_unavailable) v6_reason_msg="固件缺少 ip6tables 支持" ;;
		ipset6_unavailable) v6_reason_msg="固件缺少 IPv6 ipset 支持" ;;
		redirect6_unavailable) v6_reason_msg="固件缺少 ip6tables NAT REDIRECT 支持" ;;
		*) v6_reason_msg="${v6_reason:-运行条件不足}" ;;
		esac
		eng_log "⚠️ 已勾选 IPv6 代理，但${v6_reason_msg}，本次已自动回退至纯 IPv4 代理并过滤代理域名 AAAA！"
	elif [ "$v6_ok" = true ] && [ "$v6_udp" != true ] &&
		jq -e '((.capabilities.tproxyV6 == false) or (.capabilities.policyRoutingV6 == false)) and ((.profiles.default_gate.udp == true) or ([.profiles.devices[]? | select(.enabled != false and .gate.udp == true)] | length > 0))' snapshot >/dev/null 2>&1; then
		eng_log "ℹ️ 当前固件缺少 IPv6 TPROXY 或策略路由，IPv6 已启用 TCP 透明代理（已自动跳过 IPv6 UDP）。"
	fi
	for family in 4 6;do
		if [ "$family" = 4 ]; then f_ok=$v4_ok; else f_ok=$v6_ok; fi
		if [ "$f_ok" = true ]; then
			make_sets "$family" || exit 1
			for t in guard filter mangle nat;do
				if [ -n "$active" ] && [ -f "../$active/v$family.$t.intent" ] && [ -f "../$active/dual/v$family.$t.del" ]; then
					dual_table "$t" check "../$active/dual/v$family.$t.del" || {
						eng_record_fail "防火墙预检" "IPv${family} ${t} 表规则预检（${xt}-restore -t）未通过" "${DUAL_LAST_ERR:-}"
						exit 1
					}
				else
					dual_table "$t" check || {
						eng_record_fail "防火墙预检" "IPv${family} ${t} 表规则预检（${xt}-restore -t）未通过" "${DUAL_LAST_ERR:-}"
						exit 1
					}
				fi
			done
		elif [ -f "dual/v$family.guard.add" ]; then
			select_family "$family" || exit 1
			if [ -n "$active" ] && [ -f "../$active/v$family.guard.intent" ] && [ -f "../$active/dual/v$family.guard.del" ]; then
				dual_table guard check "../$active/dual/v$family.guard.del" || {
					eng_record_fail "防火墙预检" "IPv${family} guard 保护链预检未通过" "${DUAL_LAST_ERR:-}"
					exit 1
				}
			else
				dual_table guard check || {
					eng_record_fail "防火墙预检" "IPv${family} guard 保护链预检未通过" "${DUAL_LAST_ERR:-}"
					exit 1
				}
			fi
		fi
	done
	render_dns || exit 1
	if [ -n "${FSS_CANDIDATE_KEY:-}" ]; then
		printf '%s\n' "$FSS_CANDIDATE_KEY" >snapshot.key
	else
		rm -f snapshot.key
	fi
	slot_md5_manifest >files.md5
)

worker() {
	local out="$1" pid ticks
	shift
	(trap '' HUP; exec "$@") </dev/null >/dev/null 2>&1 &
	pid=$!
	ticks=$(h_start "$pid")
	[ -n "$ticks" ] && echo "$pid $ticks" >"$out"
}
worker_log() {
	local out="$1" logf="$2" pid ticks
	shift 2
	(umask 077; trap '' HUP; exec "$@" >>"$logf" 2>&1) </dev/null &
	pid=$!
	ticks=$(h_start "$pid")
	[ -n "$ticks" ] && echo "$pid $ticks" >"$out"
}
listeners() {
	local pid ticks dns_wait=5000 core_bin="" core_proto="" socks_port=23456 redir_port=0 core_wait=6000 dns_specs="--spec tcp4:1053 --spec udp4:1053" dns_lbl="chinadns-ng"
	LISTENER_FAIL_DETAIL=""
	if slot_is_standalone .; then
		core_bin=$(slot_core_bin .) || { LISTENER_FAIL_DETAIL="无法识别独立代理核心二进制"; return 1; }
		read -r core_proto socks_port redir_port <<-EOF
		$(jq -r '[(.protocol // "-"), (.socksPort // 23456), (.redirPort // 0)] | @tsv' core.json 2>/dev/null)
		EOF
		[ "$core_proto" != "-" ] || core_proto=""
		[ "$core_proto" != tuic ] || core_wait=10000
		owned core.worker "$core_bin" "$PWD/standalone.json" && read -r pid ticks <core.worker || {
			LISTENER_FAIL_DETAIL="独立核心进程（${core_bin##*/}）未存活或已异常退出"
			return 1
		}
		"$proc" wait-all --pid "$pid" --start-time "$ticks" --spec "tcp4:$socks_port" --timeout-ms "$core_wait" >/dev/null || {
			LISTENER_FAIL_DETAIL="独立核心（${core_bin##*/}，PID ${pid}）未监听 SOCKS5 端口 tcp/${socks_port}"
			return 1
		}
		if [ "${redir_port:-0}" -gt 0 ]; then
			owned ipt2socks.worker "$bins/ipt2socks" "$redir_port" && read -r pid ticks <ipt2socks.worker || {
				LISTENER_FAIL_DETAIL="ipt2socks 转发进程未存活或已异常退出"
				return 1
			}
			"$proc" wait-all --pid "$pid" --start-time "$ticks" --ports-file ports --exclude-port "$socks_port" --timeout-ms 6000 >/dev/null || {
				LISTENER_FAIL_DETAIL="ipt2socks（PID ${pid}）未在预期透明代理端口（${redir_port}）建立监听"
				return 1
			}
		fi
	else
		owned core.worker "$bins/xray" "$PWD/xray.json" && read -r pid ticks <core.worker || {
			LISTENER_FAIL_DETAIL="Xray 核心进程未存活或已异常退出"
			return 1
		}
		"$proc" wait-all --pid "$pid" --start-time "$ticks" --ports-file ports --timeout-ms 10000 >/dev/null || {
			LISTENER_FAIL_DETAIL="Xray 核心（PID ${pid}）未完成全部预期入站端口监听（请检查端口占用或配置）"
			return 1
		}
	fi
	[ ! -f smart ] || dns_lbl="smartdns"
	owned dns.worker "$(host_dns_bin "$PWD")" "$PWD/dns.conf" && read -r pid ticks <dns.worker || {
		LISTENER_FAIL_DETAIL="分流 DNS 进程（${dns_lbl}）未存活或已异常退出"
		return 1
	}
	[ ! -f smart ] || dns_wait=8000
	[ ! -f v6.sets ] || dns_specs="--spec tcp6:1053 --spec udp6:1053"
	"$proc" wait-all --pid "$pid" --start-time "$ticks" $dns_specs --timeout-ms "$dns_wait" >/dev/null || {
		LISTENER_FAIL_DETAIL="分流 DNS（${dns_lbl}，PID ${pid}）未监听 1053 端口"
		return 1
	}
}

host_xray_gomemlimit() {
	local mem_kb=""
	if [ -n "${FSS_XRAY_GOMEMLIMIT+x}" ]; then
		printf '%s' "${FSS_XRAY_GOMEMLIMIT}"
		return 0
	fi
	mem_kb=$(awk '/^MemTotal:/{print $2; exit}' /proc/meminfo 2>/dev/null)
	case "$mem_kb" in
	''|*[!0-9]*) return 0 ;;
	esac
	if [ "$mem_kb" -le 300000 ]; then
		printf '%s' "48MiB"
	elif [ "$mem_kb" -le 600000 ]; then
		printf '%s' "64MiB"
	elif [ "$mem_kb" -le 1150000 ]; then
		printf '%s' "128MiB"
	fi
}

host_sync_dnsmasq_bootstrap() {
	local lan_ip="$1" upstream="" custom_b64="" sig="" saved_sig="" dm_pids="" old_dm_pid="" new_dm_pid="" vlan_nu=0 w=0 dlc=""
	local sig_file="/tmp/.fss_dnsmasq_applied.sig" postconf="/koolshare/ss/rules/dnsmasq.postconf"
	local boot_mark="$root/.dnsmasq_bootstrapped"
	type nvram >/dev/null 2>&1 && type service >/dev/null 2>&1 || return 0
	[ -r "$postconf" ] && [ -n "$lan_ip" ] || return 0
	upstream="${lan_ip}#1053"
	printf '%s\n' "$upstream" >"$root/dns.upstream.tmp" && mv -f "$root/dns.upstream.tmp" "$root/dns.upstream" || return 0
	custom_b64=$(dbus get ss_dnsmasq 2>/dev/null || true)
	vlan_nu=$(ifconfig 2>/dev/null | grep -E '^br' | grep -vc '^br0' || echo 0)
	sig=$(
		{
			printf 'upstream=%s\nvlan=%s\ncustom=%s\n' "$upstream" "$vlan_nu" "$custom_b64"
			md5sum "$postconf" 2>/dev/null
		} | md5sum | awk '{print $1}'
	)
	dlc=$(nvram get dns_local_cache 2>/dev/null || true)
	if [ "$dlc" = "0" ]; then
		nvram set dns_local_cache=1
		nvram commit
	fi
	[ -r "$sig_file" ] && read -r saved_sig <"$sig_file" 2>/dev/null || saved_sig=""
	if [ -n "$sig" ] && [ "$sig" = "$saved_sig" ] &&
		pidof dnsmasq >/dev/null 2>&1 &&
		[ -L /jffs/scripts/dnsmasq.postconf ] &&
		{ [ -z "$custom_b64" ] || [ -L /jffs/configs/dnsmasq.d/custom.conf ]; } &&
		grep -Fq "server=${upstream}" /etc/dnsmasq.conf 2>/dev/null; then
		if ! grep -q "127\.0\.0\.1" /etc/resolv.conf 2>/dev/null; then
			printf 'nameserver 127.0.0.1\n' >/etc/resolv.conf 2>/dev/null || :
		fi
		dm_pids=$(pidof dnsmasq 2>/dev/null || true)
		[ -z "$dm_pids" ] || kill -HUP $dm_pids >/dev/null 2>&1 || :
		: >"$boot_mark" 2>/dev/null || :
		eng_log "dnsmasq配置未变化，跳过重启（已发送HUP刷新）..."
		return 0
	fi
	rm -f /tmp/custom.conf /jffs/configs/dnsmasq.d/custom.conf /jffs/scripts/dnsmasq.postconf /jffs/scripts/dnsmasq-sdn.postconf 2>/dev/null || :
	mkdir -p /jffs/configs/dnsmasq.d /jffs/scripts 2>/dev/null || :
	if [ -n "$custom_b64" ]; then
		eng_log "添加自定义dnsmasq设置到/tmp/custom.conf..."
		printf '%s' "$custom_b64" | base64 -d 2>/dev/null | sort -u >/tmp/custom.conf
		[ -s /tmp/custom.conf ] && ln -sf /tmp/custom.conf /jffs/configs/dnsmasq.d/custom.conf 2>/dev/null || :
	fi
	ln -sf "$postconf" /jffs/scripts/dnsmasq.postconf 2>/dev/null || :
	[ "${vlan_nu:-0}" -ge 1 ] 2>/dev/null && ln -sf "$postconf" /jffs/scripts/dnsmasq-sdn.postconf 2>/dev/null || :
	old_dm_pid=$(pidof dnsmasq 2>/dev/null || true)
	eng_log "重启dnsmasq服务（上游 ${upstream}）..."
	service restart_dnsmasq >/dev/null 2>&1 || :
	while [ "$w" -lt 40 ]; do
		new_dm_pid=$(pidof dnsmasq 2>/dev/null || true)
		if [ -n "$new_dm_pid" ] && grep -Fq "server=${upstream}" /etc/dnsmasq.conf 2>/dev/null; then
			if { [ -z "$old_dm_pid" ] || [ "$new_dm_pid" != "$old_dm_pid" ] || [ "$w" -ge 15 ]; } &&
				{ [ ! -x "$proc" ] || [ -n "$("$proc" inodes --proto udp4 --ports 53 2>/dev/null)" ]; }; then
				break
			fi
		fi
		busybox usleep 100000 2>/dev/null || usleep 100000 2>/dev/null || sleep 1
		w=$((w + 1))
	done
	if ! grep -q "127\.0\.0\.1" /etc/resolv.conf 2>/dev/null; then
		printf 'nameserver 127.0.0.1\n' >/etc/resolv.conf 2>/dev/null || :
	fi
	printf '%s\n' "$sig" >"$sig_file" 2>/dev/null || :
	: >"$boot_mark" 2>/dev/null || :
}

launch() (
	local key="${id%?}$slot" family xt prefix addrtype all t port proto af dns_name pid ticks dns_pid dns_ticks dns_wait=5000 dns_specs="--spec tcp4:1053 --spec udp4:1053" dns_bind="0.0.0.0:1053" ipt_pid="" fam_list="" xmem=""
	local core_proto="" socks_port=23456 redir_port=0 core_udp=false core_v6=false core_wait=6000 core_lbl="" occ_pid="" occ_comm="" derr=""
	cd "$slot" || exit 1
	while read -r port proto af; do
		if [ -n "$("$proc" inodes --proto "$proto" --ports "$port")" ]; then
			occ_pid=$("$proc" owners --proto "$proto" --ports "$port" --pids all 2>/dev/null | awk 'NR==1{print $2}')
			occ_comm=""
			[ -n "$occ_pid" ] && [ -r "/proc/$occ_pid/comm" ] && read -r occ_comm <"/proc/$occ_pid/comm" 2>/dev/null || occ_comm=""
			eng_record_fail "端口冲突" "本地端口 ${proto}/${port} 已被占用${occ_pid:+（PID ${occ_pid}${occ_comm:+ / ${occ_comm}}）}，无法启动代理核心"
			exit 1
		fi
	done <ports
	for family in 4 6;do
		if [ -f "v$family.sets" ] || [ -f "dual/v$family.guard.add" ]; then
			if ! { select_family "$family" && dual_table guard add; }; then
				eng_record_fail "防火墙保护链" "写入 IPv${family} 防火墙保护链（guard）失败" "${DUAL_LAST_ERR:-}"
				exit 1
			fi
		fi
	done
	dns_name=chinadns-ng
	if [ -f smart ]; then dns_name=smartdns; dns_wait=8000; fi
	if [ -f v6.sets ]; then dns_specs="--spec tcp6:1053 --spec udp6:1053"; dns_bind="[::]:1053"; fi
	# Start DNS and wait for :1053 BEFORE starting the proxy core so Xray's
	# burstObservatory and domain-based nodes never race against DNS boot.
	if ! host_dns_start || [ ! -s dns.worker ] ||
		! { read -r dns_pid dns_ticks <dns.worker &&
			"$proc" wait-all --pid "$dns_pid" --start-time "$dns_ticks" $dns_specs --timeout-ms "$dns_wait" >/dev/null; }; then
		eng_log "⚠️ ${dns_name}启动或 :1053 端口就绪检测失败！"
		occ_pid=$("$proc" owners --proto any --ports 1053 --pids all 2>/dev/null | awk 'NR==1{print $2}')
		if [ -n "$occ_pid" ] && [ "$occ_pid" != "${dns_pid:-}" ]; then
			occ_comm=""
			[ -r "/proc/$occ_pid/comm" ] && read -r occ_comm <"/proc/$occ_pid/comm" 2>/dev/null || occ_comm=""
			eng_log "⚠️ 检测到端口 1053 已被其他进程占用（PID ${occ_pid}${occ_comm:+ / ${occ_comm}}）！"
		elif [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ]; then
			if [ -f smart ] && [ -s smart.log ]; then
				derr=$(tail -n 3 smart.log 2>/dev/null | grep -E 'ERROR|error|fail|Fail' | tail -n 1 || tail -n 1 smart.log 2>/dev/null || true)
			elif [ ! -f smart ] && [ -x "$bins/chinadns-ng" ] && [ -x "$bins/timeout-zig" ] &&
				{ [ -z "${dns_pid:-}" ] || ! kill -0 "$dns_pid" 2>/dev/null; }; then
				derr=$("$bins/timeout-zig" 2 "$bins/chinadns-ng" -C "$PWD/dns.conf" </dev/null 2>&1 | grep -m1 -E 'E \[|invalid|failed|unknown|missing|too many|error|Error' || true)
			fi
			if [ -n "$derr" ]; then
				derr=$(printf '%s\n' "$derr" | sed -E 's#https?://[^[:space:],'\''"]+#https://<redacted>#g')
				eng_log "⚠️ ${dns_name}启动诊断：${derr}"
			fi
		fi
		if [ -n "$occ_pid" ] && [ "$occ_pid" != "${dns_pid:-}" ]; then
			eng_record_fail "分流 DNS 启动" "端口 1053 已被其他进程占用（PID ${occ_pid}${occ_comm:+ / ${occ_comm}}），导致 ${dns_name} 无法启动" "" quiet
		else
			eng_record_fail "分流 DNS 启动" "${dns_name} 启动或 :1053 端口就绪检测失败" "${derr:-}" quiet
		fi
		exit 1
	fi
	# Point router-local dnsmasq at :1053 BEFORE starting the proxy core so cold-start
	# airport custom DNS (DoH/DoT/DoQ) resolution works from the very first connection.
	host_sync_dnsmasq_bootstrap "$addr"
	if slot_is_standalone .; then
		read -r core_proto socks_port redir_port core_udp core_v6 <<-EOF
		$(jq -er '[.protocol, (.socksPort // 23456), (.redirPort // 0), (.udp // false), (.ipv6 // false)] | @tsv' core.json)
		EOF
		[ -n "$core_proto" ] || exit 1
		core_lbl=$(slot_core_label .)
		[ "$core_proto" != tuic ] || core_wait=10000
		case "$core_proto" in
		ssr)
			worker core.worker "$bins/rss-local" -b 127.0.0.1 -l "$socks_port" -c "$PWD/standalone.json" -u || exit 1 ;;
		tuic)
			if jq -e '.backend.mode == "quiche"' "$PWD/standalone.json" >/dev/null 2>&1 && [ -r /etc/ssl/certs/ca-certificates.crt ]; then
				worker core.worker env -i "PATH=$PATH" "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt" "$bins/tuic-client" -c "$PWD/standalone.json" || exit 1
			else
				worker core.worker env -i "PATH=$PATH" "$bins/tuic-client" -c "$PWD/standalone.json" || exit 1
			fi ;;
		anytls)
			worker core.worker "$bins/anytls-zig" -c "$PWD/standalone.json" || exit 1 ;;
		naive)
			worker core.worker env -i "PATH=$PATH" "$bins/naive" "$PWD/standalone.json" || exit 1 ;;
		*) exit 1 ;;
		esac
		if [ "${redir_port:-0}" -gt 0 ]; then
			set -- -s 127.0.0.1 -p "$socks_port" -l "$redir_port" -b 0.0.0.0 -n 10000 -R
			if [ "$core_v6" = true ]; then set -- "$@" -B ::; else set -- "$@" -4; fi
			[ "$core_udp" = true ] || set -- "$@" -T
			worker ipt2socks.worker "$bins/ipt2socks" "$@" || exit 1
			read -r ipt_pid _ <ipt2socks.worker
		fi
		read -r pid ticks <core.worker
		if [ -n "$ipt_pid" ]; then
			eng_log "开启${core_lbl}主进程（PID ${pid}）、ipt2socks进程（PID ${ipt_pid}）与${dns_name}进程（PID ${dns_pid}）..."
		else
			eng_log "开启${core_lbl}主进程（PID ${pid}）与${dns_name}进程（PID ${dns_pid}）..."
		fi
		if ! {
			"$proc" wait --pid "$pid" --proto tcp4 --port "$socks_port" --timeout-ms "$core_wait" >/dev/null &&
			{ [ -z "$ipt_pid" ] || "$proc" wait --pid "$ipt_pid" --proto tcp4 --port "$redir_port" --timeout-ms 6000 >/dev/null; } &&
			listeners
		}; then
			local _serr=""
			if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] && [ -x "$bins/timeout-zig" ] && ! kill -0 "$pid" 2>/dev/null; then
				case "$core_proto" in
				anytls) _serr=$("$bins/timeout-zig" 2 "$bins/anytls-zig" -c "$PWD/standalone.json" </dev/null 2>&1 | grep -m1 -E 'error|Error|fail|Fail|invalid|bind' || true) ;;
				tuic) _serr=$("$bins/timeout-zig" 2 "$bins/tuic-client" -c "$PWD/standalone.json" </dev/null 2>&1 | grep -m1 -E 'ERROR|error|Error|fail|Fail|invalid|bind' || true) ;;
				ssr) _serr=$("$bins/timeout-zig" 2 "$bins/rss-local" -b 127.0.0.1 -l "$socks_port" -c "$PWD/standalone.json" -u </dev/null 2>&1 | grep -m1 -E 'ERROR|error|Error|fail|Fail|invalid|bind' || true) ;;
				naive) _serr=$("$bins/timeout-zig" 2 "$bins/naive" "$PWD/standalone.json" </dev/null 2>&1 | grep -m1 -E 'ERROR|error|Error|fail|Fail|invalid|bind' || true) ;;
				esac
			fi
			eng_record_fail "代理核心启动" "${core_lbl} 独立核心启动或端口就绪检测失败" "${_serr:-${LISTENER_FAIL_DETAIL:-}}"
			exit 1
		fi
	else
		[ -x /koolshare/scripts/ss_runtime_log.sh ] && /bin/sh /koolshare/scripts/ss_runtime_log.sh vnode-sync-mode >/dev/null 2>&1 || :
		xmem=$(host_xray_gomemlimit)
		if [ -n "$xmem" ]; then
			worker core.worker env -i "PATH=$PATH" "xray.location.asset=$dat" "GOMEMLIMIT=$xmem" "$bins/xray" run -c "$PWD/xray.json" || {
				eng_record_fail "代理核心启动" "拉起 Xray 主进程失败（请检查 /koolshare/bin/xray 权限与可执行性）"
				exit 1
			}
		else
			worker core.worker env -i "PATH=$PATH" "xray.location.asset=$dat" "$bins/xray" run -c "$PWD/xray.json" || {
				eng_record_fail "代理核心启动" "拉起 Xray 主进程失败（请检查 /koolshare/bin/xray 权限与可执行性）"
				exit 1
			}
		fi
		read -r pid ticks <core.worker
		eng_log "开启Xray主进程（PID ${pid}${xmem:+，GOMEMLIMIT ${xmem}}）与${dns_name}进程（PID ${dns_pid}）..."
		# Give exec a chance to replace the spawning shell before checking inode.
		if ! { "$proc" wait --pid "$pid" --proto tcp4 --port 10085 --timeout-ms 10000 >/dev/null && listeners; }; then
			local _xerr=""
			if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ]; then
				_xerr=$(env -i "PATH=$PATH" "xray.location.asset=$dat" "$bins/xray" run -test -c "$PWD/xray.json" </dev/null 2>&1 | grep -m1 -E 'Failed to|Error|error|invalid|unknown' || true)
			fi
			eng_record_fail "代理核心启动" "Xray 主进程启动或端口就绪检测失败" "${_xerr:-${LISTENER_FAIL_DETAIL:-}}"
			exit 1
		fi
		apply_manual_overrides "$PWD/core.json" || {
			eng_record_fail "虚拟节点调度" "向 Xray 控制端口(:10085) 下发虚拟节点手动出站失败"
			exit 1
		}
	fi
	for family in 4 6;do
		[ -f "v$family.sets" ] || continue
		fam_list="${fam_list:+${fam_list}/}IPv${family}"
		select_family "$family" || exit 1
		host_routes add || exit 1
		dual_table filter add || { eng_record_fail "防火墙规则写入" "写入 IPv${family} filter 表规则失败" "${DUAL_LAST_ERR:-}"; exit 1; }
		dual_table mangle add || { eng_record_fail "防火墙规则写入" "写入 IPv${family} mangle 表规则失败" "${DUAL_LAST_ERR:-}"; exit 1; }
		dual_table nat add || { eng_record_fail "防火墙规则写入" "写入 IPv${family} nat 表规则失败" "${DUAL_LAST_ERR:-}"; exit 1; }
	done
	eng_log "写入iptables规则到nat/mangle/filter表中（${fam_list:-IPv4}，网桥 ${iface}）..."
	local _dh_port=""
	_dh_port=$(jq -r '.v4.dnsHijackPort // 1053' dual/dual.json 2>/dev/null || echo 1053)
	case "$_dh_port" in
	0)
		eng_log "DNS劫持已关闭（跳过 LAN/VPN :53 劫持规则，保留 :1053 防火墙保护）..." ;;
	53)
		eng_log "开启DNS劫持功能，转发至本机53端口（LAN/VPN :53 -> 本机 :53，兼容 dnsmasq / AdGuard Home）..." ;;
	*)
		eng_log "开启DNS劫持功能，防止DNS污染（LAN/VPN :53 -> ${dns_bind}）..." ;;
	esac
	local _ls_active="" _ls_skipped="" _ls_req="" _ls_port="" _ls_scope="" _ls_mode="" _ls_v6="" _ls_auth=""
	read -r _ls_active _ls_skipped _ls_req _ls_port _ls_scope _ls_mode _ls_v6 _ls_auth <<-EOF
	$(jq -r '[(.localSocks.active==true), (.localSocks.skippedStandalone==true), (.localSocks.requestedPort // 0), (.localSocks.port // 0), (.localSocks.scope // "lan"), (.localSocks.mode // "proxy"), (.localSocks.ipv6==true), (.localSocks.auth==true)] | @tsv' dual/dual.json 2>/dev/null)
	EOF
	if [ "$_ls_active" = true ] && [ "${_ls_port:-0}" -ge 1024 ] 2>/dev/null; then
		dbus set ss_basic_lsocks_active_port="$_ls_port" >/dev/null 2>&1 || :
		if [ "${_ls_req:-0}" -ge 1024 ] 2>/dev/null && [ "$_ls_port" != "$_ls_req" ]; then
			eng_log "⚠️ 本机 SOCKS5 设定端口 ${_ls_req} 已被占用或为保留端口，已自动顺延至 ${_ls_port}！"
		fi
		local _ls_s_lbl="仅 LAN" _ls_m_lbl="转发主节点流量" _ls_a_lbl="无认证" _ls_v6_lbl=""
		[ "$_ls_scope" != "wan" ] || _ls_s_lbl="LAN & WAN（已放行防火墙）"
		[ "$_ls_mode" != "direct" ] || _ls_m_lbl="转发本地 WAN 流量"
		[ "$_ls_auth" != true ] || _ls_a_lbl="账号密码认证"
		[ "$_ls_v6" != true ] || _ls_v6_lbl="，IPv4+IPv6"
		eng_log "开启本机 SOCKS5 服务：端口 ${_ls_port}（${_ls_s_lbl}，${_ls_m_lbl}，${_ls_a_lbl}${_ls_v6_lbl}）..."
	elif [ "$_ls_skipped" = true ]; then
		dbus set ss_basic_lsocks_active_port="standalone" >/dev/null 2>&1 || :
		eng_log "ℹ️ 当前使用独立非 Xray 核心，已自动跳过本机 SOCKS5 服务（未开放端口与防火墙）。"
	else
		dbus set ss_basic_lsocks_active_port="" >/dev/null 2>&1 || :
	fi
)

probe_dns_domain() {
	local domain
	domain=$(dbus get ss_basic_curl 2>/dev/null)
	domain=${domain#*://}; domain=${domain%%/*}; domain=${domain%%:*}
	printf '%s\n' "$domain" | grep -Eq '^[a-zA-Z0-9][a-zA-Z0-9.-]*$' || domain=www.baidu.com
	printf '%s\n' "$domain"
}

probe_dns() {
	local domain
	domain=$(probe_dns_domain)
	"$bins/dnsclient" -q -4 -p 1053 -t 2 -i 1 "@$addr" "$domain" 2>/dev/null |
		grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'
}

probe_curl_rc_desc() {
	case "$1" in
	0) printf '%s' "返回异常 HTTP 状态码" ;;
	6) printf '%s' "域名无法解析" ;;
	7) printf '%s' "无法连接本地代理或远端端口" ;;
	28) printf '%s' "连接或等待响应超时" ;;
	35) printf '%s' "SSL/TLS 握手失败" ;;
	52) printf '%s' "远端未返回数据（空响应）" ;;
	56) printf '%s' "接收数据时连接被重置" ;;
	60) printf '%s' "SSL 证书校验失败（请检查系统时间）" ;;
	97) printf '%s' "SOCKS5 代理握手失败（节点域名或端口异常）" ;;
	*) printf '%s' "网络探测异常" ;;
	esac
}

probe_fmt_sec() {
	awk -v v="${1:-0}" 'BEGIN { if (v ~ /^[0-9]+(\.[0-9]+)?$/) printf "%.2fs", v + 0; else printf "0.00s" }'
}

probe_http_once() {
	local url="$1" ct="$2" mt="$3" ca_bundle="$4" raw="" rc=0 sep=""
	local code="" t_conn="" t_tls="" t_tot="" emsg=""
	sep=$(printf '\t')
	if [ -n "$ca_bundle" ]; then
		raw=$("$bins/curl-fancyss" -qs --socks5-hostname 127.0.0.1:23456 --noproxy '' \
			--cacert "$ca_bundle" --connect-timeout "$ct" --max-time "$mt" --proto '=http,https' \
			-o /dev/null -w '%{http_code}\t%{time_connect}\t%{time_appconnect}\t%{time_total}\t%{errormsg}' -- "$url" 2>/dev/null) || rc=$?
	else
		raw=$("$bins/curl-fancyss" -qs --socks5-hostname 127.0.0.1:23456 --noproxy '' \
			--connect-timeout "$ct" --max-time "$mt" --proto '=http,https' \
			-o /dev/null -w '%{http_code}\t%{time_connect}\t%{time_appconnect}\t%{time_total}\t%{errormsg}' -- "$url" 2>/dev/null) || rc=$?
	fi
	IFS="$sep" read -r code t_conn t_tls t_tot emsg <<-EOF
	$raw
	EOF
	PROBE_ONCE_RC="$rc"
	PROBE_ONCE_CODE="${code:-000}"
	PROBE_ONCE_CONN="${t_conn:-0}"
	PROBE_ONCE_TLS="${t_tls:-0}"
	PROBE_ONCE_TOTAL="${t_tot:-0}"
	PROBE_ONCE_ERR=$(printf '%s' "${emsg:-}" | tr '\r\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//' | cut -c1-140)
	if [ "$rc" = 0 ]; then
		case "$PROBE_ONCE_CODE" in 2??|3??) return 0 ;; esac
	fi
	return 1
}

probe_diag_domestic() {
	local wan_if="" icmp_ok=0 icmp_ip="" http_ok=0 http_code="" t="" u=""
	DIAG_DOMESTIC_OK="0"
	if [ -f /koolshare/scripts/ss_wan.sh ]; then
		(
			. /koolshare/scripts/ss_wan.sh 2>/dev/null && fss_wan_refresh 2>/dev/null && printf '%s\n' "${FSS_WAN_IF:-}"
		) >.diag_wan_if 2>/dev/null || :
		[ -s .diag_wan_if ] && read -r wan_if <.diag_wan_if 2>/dev/null || wan_if=""
		rm -f .diag_wan_if 2>/dev/null || :
	fi
	for t in 223.5.5.5 119.29.29.29; do
		if [ -n "$wan_if" ] && [ -d "/sys/class/net/$wan_if" ]; then
			if ping -I "$wan_if" -c 1 -w 2 "$t" >/dev/null 2>&1; then
				icmp_ok=1; icmp_ip="$t"; break
			fi
		else
			if ping -c 1 -w 2 "$t" >/dev/null 2>&1; then
				icmp_ok=1; icmp_ip="$t"; break
			fi
		fi
	done
	for u in http://connectivitycheck.platform.hicloud.com/generate_204 http://connect.rom.miui.com/generate_204; do
		if [ -n "$wan_if" ] && [ -d "/sys/class/net/$wan_if" ]; then
			http_code=$("$bins/curl-fancyss" -4 -qs --noproxy '*' --interface "if!$wan_if" --connect-timeout 2 --max-time 3 -o /dev/null -w '%{http_code}' "$u" 2>/dev/null) || http_code=""
		else
			http_code=$("$bins/curl-fancyss" -4 -qs --noproxy '*' --connect-timeout 2 --max-time 3 -o /dev/null -w '%{http_code}' "$u" 2>/dev/null) || http_code=""
		fi
		case "$http_code" in 204|200|301|302) http_ok=1; break ;; esac
	done
	if [ "$icmp_ok" = 0 ] && [ "$http_ok" = 0 ]; then
		local doh_code=""
		if [ -n "$wan_if" ] && [ -d "/sys/class/net/$wan_if" ]; then
			doh_code=$("$bins/curl-fancyss" -4 -qs --noproxy '*' --interface "if!$wan_if" --connect-timeout 2 --max-time 3 -o /dev/null -w '%{http_code}' "https://223.5.5.5/resolve?name=example.com&type=A" 2>/dev/null) || doh_code=""
		else
			doh_code=$("$bins/curl-fancyss" -4 -qs --noproxy '*' --connect-timeout 2 --max-time 3 -o /dev/null -w '%{http_code}' "https://223.5.5.5/resolve?name=example.com&type=A" 2>/dev/null) || doh_code=""
		fi
		[ "$doh_code" != "200" ] || { icmp_ok=1; icmp_ip="HTTPS 223.5.5.5"; }
	fi
	if [ "$icmp_ok" = 1 ] && [ "$http_ok" = 1 ]; then
		DIAG_DOMESTIC_OK="1"
		eng_log "🔎 [1/4] 国内基础网络：✅ 正常（ICMP ${icmp_ip}${wan_if:+/${wan_if}} 可达，直连国内 HTTP ${http_code} 正常）"
	elif [ "$icmp_ok" = 1 ]; then
		DIAG_DOMESTIC_OK="warn"
		eng_log "🔎 [1/4] 国内基础网络：⚠️ 部分异常（ICMP ${icmp_ip}${wan_if:+/${wan_if}} 可达，但直连国内 HTTP 失败；需排查本机 DNS / 路由 / MTU）"
	elif [ "$http_ok" = 1 ]; then
		DIAG_DOMESTIC_OK="1"
		eng_log "🔎 [1/4] 国内基础网络：✅ 正常（直连国内 HTTP ${http_code} 正常，ICMP 禁 ping）"
	else
		DIAG_DOMESTIC_OK="0"
		eng_log "🔎 [1/4] 国内基础网络：❌ 不通（ICMP 223.5.5.5/119.29.29.29 与直连国内 HTTP 均失败）"
	fi
}

probe_diag_local_dns() {
	local domain="" ok_1053=0 ok_53=0
	DIAG_DNS_OK="0"
	domain=$(probe_dns_domain)
	"$bins/dnsclient" -q -4 -p 1053 -t 2 -i 1 "@$addr" "$domain" 2>/dev/null | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' && ok_1053=1
	"$bins/dnsclient" -q -4 -p 53 -t 2 -i 1 "@127.0.0.1" "$domain" 2>/dev/null | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' && ok_53=1
	if [ "$ok_1053" = 1 ] && [ "$ok_53" = 1 ]; then
		DIAG_DNS_OK="1"
		eng_log "🔎 [2/4] 本机 DNS 链路：✅ 正常（分流 DNS :1053 与本机 dnsmasq :53 均响应正常）"
	elif [ "$ok_1053" = 1 ]; then
		DIAG_DNS_OK="dnsmasq_fail"
		eng_log "🔎 [2/4] 本机 DNS 链路：❌ 分流 DNS(:1053) 正常，但本机 dnsmasq(:53) 解析失败（请检查 jffs2_scripts 或第三方 DNS 冲突）！"
	else
		DIAG_DNS_OK="1053_fail"
		eng_log "🔎 [2/4] 本机 DNS 链路：❌ 分流 DNS(:1053) 无法解析 ${domain}（请检查「DNS 设定」中的中国 DNS 上游）！"
	fi
}

probe_diag_node_dns() {
	local host="" a_1053=0 aaaa_1053=0 a_53=0 v6_on=0 v4_only=0
	DIAG_NODE_DNS="skip"
	if [ -s "$PWD/xray.json" ] && jq -e '(.routing.balancers // []) | length > 0 and (.routing.rules[]? | select(.ruleTag=="fss_socks_in") | .balancerTag != null)' "$PWD/xray.json" >/dev/null 2>&1; then
		eng_log "🔎 [3/4] 节点域名解析：ℹ️ 当前主出口为虚拟节点组（多节点自动调度）"
		return 0
	fi
	if [ -s "$PWD/snapshot" ]; then
		host=$(jq -r '
			(.mainId // "") as $m |
			([(.nodes // [])[] | select((.id | tostring) == ($m | tostring))][0] // {}) |
			(.server // .hy2_server // .anytls_server // .mieru_server // .naive_server //
			 ((.tuic_json // "") | if type=="string" and length>0 then (fromjson? | (.relay.server // .server // "")) else "" end) // "")
		' "$PWD/snapshot" 2>/dev/null || true)
	fi
	if [ -z "$host" ] && [ -s "$PWD/xray.json" ]; then
		host=$(jq -r '
			first(.routing.rules[]? | select(.ruleTag=="fss_socks_in") | .outboundTag) as $tag |
			first(.outbounds[]? | select(.tag == $tag) |
				(.settings.address // .settings.vnext[0].address // .settings.servers[0].address //
				 (.settings.peers[0].endpoint // "" | sub(":[0-9]+$"; "")) // empty)) // ""
		' "$PWD/xray.json" 2>/dev/null || true)
	fi
	host=$(printf '%s' "$host" | tr -d '\r\n []' | sed 's/^[a-zA-Z0-9+.-]*:\/\///; s/^.*@//; s/[\/?#].*$//; s/:[0-9]*$//; s/\.*$//')
	if [ -z "$host" ]; then
		eng_log "🔎 [3/4] 节点域名解析：ℹ️ 未提取到单一节点域名，跳过单项解析诊断"
		return 0
	fi
	case "$host" in
	*:*)
		eng_log "🔎 [3/4] 节点域名解析：ℹ️ 当前主节点使用直连 IPv6 地址（无需域名解析）"
		return 0 ;;
	esac
	if printf '%s\n' "$host" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
		eng_log "🔎 [3/4] 节点域名解析：ℹ️ 当前主节点使用直连 IPv4 地址（无需域名解析）"
		return 0
	fi
	a_1053=$("$bins/dnsclient" -q -4 -p 1053 -t 2 -i 1 "@$addr" "$host" 2>/dev/null | grep -Ec '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || echo 0)
	aaaa_1053=$("$bins/dnsclient" -q -6 -p 1053 -t 2 -i 1 "@$addr" "$host" 2>/dev/null | grep -Ec '^[0-9a-fA-F:]+:[0-9a-fA-F:]*$' || echo 0)
	a_53=$("$bins/dnsclient" -q -4 -p 53 -t 2 -i 1 "@127.0.0.1" "$host" 2>/dev/null | grep -Ec '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || echo 0)
	[ "$(dbus get ss_basic_proxy_ipv6 2>/dev/null)" = 1 ] && v6_on=1
	[ "$(dbus get ss_basic_node_ipv4_only 2>/dev/null)" = 1 ] && v4_only=1
	if [ "${a_1053:-0}" = 0 ] && [ "${aaaa_1053:-0}" = 0 ]; then
		DIAG_NODE_DNS="fail_1053"
		eng_log "🔎 [3/4] 节点域名解析：❌ 当前主节点域名无法经分流 DNS(:1053) 解析（请检查节点域名是否过期、国内 DNS 上游或机场专属 DNS）！"
	elif [ "${a_1053:-0}" = 0 ] && [ "${aaaa_1053:-0}" -gt 0 ] && [ "$v6_on" = 0 ]; then
		DIAG_NODE_DNS="v6_only"
		eng_log "🔎 [3/4] 节点域名解析：⚠️ 当前主节点域名仅解析出 IPv6(AAAA) 记录（${aaaa_1053} 条），未返回 IPv4 地址！"
	elif [ "${a_1053:-0}" -gt 0 ] && [ "${a_53:-0}" = 0 ]; then
		DIAG_NODE_DNS="fail_53"
		eng_log "🔎 [3/4] 节点域名解析：❌ 分流 DNS(:1053) 可解析主节点域名，但本机 dnsmasq(:53) 解析失败！"
	elif [ "${aaaa_1053:-0}" -gt 0 ] && [ "$v6_on" = 0 ] && [ "$v4_only" = 0 ]; then
		DIAG_NODE_DNS="ok"
		eng_log "🔎 [3/4] 节点域名解析：✅ 正常（IPv4 ${a_1053} 条 + IPv6 ${aaaa_1053} 条；若本机 IPv6 半通，可在附加功能开启「节点域名仅解析 IPv4」）"
	else
		DIAG_NODE_DNS="ok"
		eng_log "🔎 [3/4] 节点域名解析：✅ 正常（已解析出 IPv4 ${a_1053} 条，:1053 与 :53 均响应正常）"
	fi
}

probe_http() {
	local url fb_url="" tries=2 i=0 ct=4 mt=8 has_bal=0 probed_obs=0 ca_bundle=""
	local PROBE_ONCE_RC="" PROBE_ONCE_CODE="" PROBE_ONCE_CONN="" PROBE_ONCE_TLS="" PROBE_ONCE_TOTAL="" PROBE_ONCE_ERR=""
	url=$(dbus get ss_basic_furl)
	case "$url" in http://*|https://*) ;; *) url=https://www.google.com/generate_204 ;; esac
	PROBE_HTTP_URL="$url"
	PROBE_HTTP_FALLBACK_OK="0"
	PROBE_FB_URL=""
	PROBE_FB_RC=""
	PROBE_FB_CODE=""
	PROBE_FB_TOTAL=""
	for ca_bundle in /etc/ssl/certs/ca-certificates.crt /rom/etc/ssl/certs/ca-certificates.crt; do
		if [ -s "$ca_bundle" ]; then break; else ca_bundle=""; fi
	done
	if [ -s "$PWD/xray.json" ] && jq -e '(.routing.balancers // []) | length > 0' "$PWD/xray.json" >/dev/null 2>&1; then
		has_bal=1
		tries=3
	fi
	while [ "$i" -lt "$tries" ]; do
		i=$((i + 1))
		if [ "$i" -gt 1 ]; then
			ct=3; mt=6
			if [ "$has_bal" = 1 ] && [ "$probed_obs" = 0 ] && [ -x "$bins/xapi-tool" ] &&
				jq -e '((.burstObservatory.subjectSelector // []) | length) > 0' "$PWD/xray.json" >/dev/null 2>&1; then
				probed_obs=1
				if [ -x "$bins/timeout-zig" ]; then
					"$bins/timeout-zig" 8 "$bins/xapi-tool" observatory-probe --server 127.0.0.1:10085 >/dev/null 2>&1 || :
				else
					"$bins/xapi-tool" observatory-probe --server 127.0.0.1:10085 >/dev/null 2>&1 || :
				fi
			else
				sleep 1
			fi
		fi
		if probe_http_once "$url" "$ct" "$mt" "$ca_bundle"; then
			return 0
		fi
	done
	PROBE_HTTP_LAST_RC="$PROBE_ONCE_RC"
	PROBE_HTTP_LAST_CODE="$PROBE_ONCE_CODE"
	PROBE_HTTP_LAST_CONN="$PROBE_ONCE_CONN"
	PROBE_HTTP_LAST_TLS="$PROBE_ONCE_TLS"
	PROBE_HTTP_LAST_TOTAL="$PROBE_ONCE_TOTAL"
	PROBE_HTTP_LAST_ERR="$PROBE_ONCE_ERR"
	# L4 secondary overseas fallback: distinguish single-site block/timeout from a dead tunnel
	# (use a GFW-blocked overseas 204 endpoint so domestic-only exits never false-pass).
	case "$url" in
	*youtube.com*) fb_url="https://www.google.com/generate_204" ;;
	*) fb_url="https://www.youtube.com/generate_204" ;;
	esac
	PROBE_FB_URL="$fb_url"
	if probe_http_once "$fb_url" 3 5 "$ca_bundle"; then
		PROBE_HTTP_FALLBACK_OK="1"
		PROBE_FB_RC="$PROBE_ONCE_RC"
		PROBE_FB_CODE="$PROBE_ONCE_CODE"
		PROBE_FB_TOTAL="$PROBE_ONCE_TOTAL"
		return 0
	fi
	PROBE_FB_RC="$PROBE_ONCE_RC"
	PROBE_FB_CODE="$PROBE_ONCE_CODE"
	PROBE_FB_TOTAL="$PROBE_ONCE_TOTAL"
	return 1
}

probe() {
	local PROBE_HTTP_URL="" PROBE_HTTP_LAST_RC="" PROBE_HTTP_LAST_CODE="" PROBE_HTTP_LAST_CONN="" PROBE_HTTP_LAST_TLS="" PROBE_HTTP_LAST_TOTAL="" PROBE_HTTP_LAST_ERR=""
	local PROBE_HTTP_FALLBACK_OK="0" PROBE_FB_URL="" PROBE_FB_RC="" PROBE_FB_CODE="" PROBE_FB_TOTAL=""
	local DIAG_DOMESTIC_OK="" DIAG_DNS_OK="" DIAG_NODE_DNS=""
	local pmode="" rc_desc="" t_conn="" t_tls="" t_tot="" fb_tot="" dns_dom=""
	pmode=$(dbus get ss_basic_proxy_probe_mode 2>/dev/null)
	case "$pmode" in 0|1|2) ;; *) pmode="0" ;; esac
	eng_log "检测DNS解析与代理通道连通性..."
	if ! probe_dns; then
		dns_dom=$(probe_dns_domain)
		eng_log "❌ ======================== 本地 DNS 解析检测失败 ========================"
		eng_log "🚨 检测目标：分流 DNS（${addr}:1053）解析 ${dns_dom} 无有效 IPv4 响应"
		if [ -f smart ] && [ -s smart.log ]; then
			local _serr=""
			_serr=$(tail -n 3 smart.log 2>/dev/null | grep -E 'ERROR|error|fail|Fail' | tail -n 1 || tail -n 1 smart.log 2>/dev/null || true)
			[ -z "$_serr" ] || eng_log "🚨 SmartDNS 诊断：${_serr}"
		fi
		eng_log "🔎 正在执行分层故障诊断（国内基础网络 / DNS 上游）..."
		probe_diag_domestic
		if [ "$DIAG_DOMESTIC_OK" = "0" ]; then
			eng_log "💡 诊断结论：路由器基础外网当前不通，请先检查宽带拨号、光猫或上级路由网络。"
			eng_record_fail "本地 DNS 探测" "路由器国内基础外网不通，分流 DNS(:1053) 无法解析 ${dns_dom}" "" quiet
		else
			eng_log "💡 诊断结论：国内基础网络正常，但分流 DNS(:1053) 无法返回解析结果，请检查「DNS 设定」中的中国 DNS 上游配置！"
			eng_record_fail "本地 DNS 探测" "分流 DNS(:1053) 解析 ${dns_dom} 无响应，请检查「DNS 设定」中国 DNS 上游" "" quiet
		fi
		eng_log "❌ ======================================================================"
		return 1
	fi
	if [ "$pmode" = "2" ]; then
		eng_log "✅ 本地 DNS 解析检测通过！（已按设置跳过启动时代理通道连通性检测）"
		return 0
	fi
	if probe_http; then
		if [ "$PROBE_HTTP_FALLBACK_OK" = "1" ]; then
			rc_desc=$(probe_curl_rc_desc "$PROBE_HTTP_LAST_RC")
			t_tot=$(probe_fmt_sec "$PROBE_HTTP_LAST_TOTAL")
			fb_tot=$(probe_fmt_sec "$PROBE_FB_TOTAL")
			eng_log "⚠️ ======================== 代理通道探测部分告警 ========================"
			eng_log "⚠️ 主探测地址失败：${PROBE_HTTP_URL}（curl=${PROBE_HTTP_LAST_RC:-?} ${rc_desc}，HTTP=${PROBE_HTTP_LAST_CODE:-000}，耗时 ${t_tot}）"
			eng_log "✅ 备选海外地址通过：${PROBE_FB_URL}（HTTP ${PROBE_FB_CODE:-204}，耗时 ${fb_tot}）"
			eng_log "💡 判定代理通道本身可用，仅主探测地址在当前节点下超时或受限，已自动放行启动（建议核查节点或在「测速设置」调整国外测速网址）。"
			eng_log "⚠️ ======================================================================"
		else
			eng_log "✅ DNS解析与代理通道连通性检测通过！"
		fi
		return 0
	fi
	rc_desc=$(probe_curl_rc_desc "$PROBE_HTTP_LAST_RC")
	t_conn=$(probe_fmt_sec "$PROBE_HTTP_LAST_CONN")
	t_tls=$(probe_fmt_sec "$PROBE_HTTP_LAST_TLS")
	t_tot=$(probe_fmt_sec "$PROBE_HTTP_LAST_TOTAL")
	fb_tot=$(probe_fmt_sec "$PROBE_FB_TOTAL")
	eng_log "❌ ======================== 代理通道连通性检测失败 ========================"
	eng_log "🚨 主探测地址：${PROBE_HTTP_URL}"
	eng_log "🚨 失败详情：curl=${PROBE_HTTP_LAST_RC:-?}（${rc_desc}），HTTP=${PROBE_HTTP_LAST_CODE:-000}，耗时 建连=${t_conn} / TLS=${t_tls} / 总计=${t_tot}"
	[ -z "$PROBE_HTTP_LAST_ERR" ] || eng_log "🚨 底层错误：${PROBE_HTTP_LAST_ERR}"
	eng_log "🔎 正在执行分层故障诊断（国内网络 / DNS 链路 / 节点解析 / 备选通道）..."
	probe_diag_domestic
	probe_diag_local_dns
	probe_diag_node_dns
	eng_log "🔎 [4/4] 备选海外探测（${PROBE_FB_URL}）：❌ 同样失败（curl=${PROBE_FB_RC:-?}，HTTP=${PROBE_FB_CODE:-000}，耗时 ${fb_tot}）"
	if [ "$DIAG_DOMESTIC_OK" = "0" ]; then
		eng_log "💡 诊断结论：路由器当前国内基础外网不通，请先检查宽带拨号、光猫或上级网络。"
	elif [ "$DIAG_DNS_OK" = "1053_fail" ]; then
		eng_log "💡 诊断结论：国内基础网络正常，但分流 DNS(:1053) 解析异常，请检查「DNS 设定」中国 DNS 上游。"
	elif [ "$DIAG_DNS_OK" = "dnsmasq_fail" ] || [ "$DIAG_NODE_DNS" = "fail_53" ]; then
		eng_log "💡 诊断结论：分流 DNS(:1053) 正常，但本机 dnsmasq(:53) 解析异常，请检查 jffs2_scripts 或第三方 DNS 插件冲突。"
	elif [ "$DIAG_NODE_DNS" = "fail_1053" ] || [ "$DIAG_NODE_DNS" = "v6_only" ]; then
		eng_log "💡 诊断结论：当前主节点域名解析异常，请刷新订阅核对节点域名、检查国内 DNS 上游或机场专属 DNS。"
	else
		eng_log "💡 诊断结论：路由器国内网络与 DNS 解析均正常，问题在当前节点本身（节点失效、订阅端口/密码已变更未刷新、协议参数不匹配或线路受阻）；建议刷新订阅或在节点管理单测并切换节点。"
	fi
	eng_log "❌ ======================================================================"
	if [ "$pmode" = "1" ]; then
		eng_log "⚠️ 已设置为「仅检测告警（不挂起）」，插件将继续完成启动，请结合上方诊断检查或切换节点！"
		return 0
	fi
	if [ "$DIAG_DOMESTIC_OK" = "0" ]; then
		eng_record_fail "代理通道探测" "国内基础外网不通（curl=${PROBE_HTTP_LAST_RC:-?} ${rc_desc}），请先检查宽带或上级网络" "" quiet
	elif [ "$DIAG_DNS_OK" = "1053_fail" ]; then
		eng_record_fail "代理通道探测" "分流 DNS(:1053) 解析异常，请检查「DNS 设定」中国 DNS 上游" "" quiet
	elif [ "$DIAG_DNS_OK" = "dnsmasq_fail" ] || [ "$DIAG_NODE_DNS" = "fail_53" ]; then
		eng_record_fail "代理通道探测" "本机 dnsmasq(:53) 解析异常，请检查 jffs2_scripts 或第三方 DNS 冲突" "" quiet
	elif [ "$DIAG_NODE_DNS" = "fail_1053" ] || [ "$DIAG_NODE_DNS" = "v6_only" ]; then
		eng_record_fail "代理通道探测" "当前主节点域名解析异常，请刷新订阅或检查国内/机场专属 DNS" "" quiet
	else
		eng_record_fail "代理通道探测" "当前节点不可用（curl=${PROBE_HTTP_LAST_RC:-?} ${rc_desc}，HTTP=${PROBE_HTTP_LAST_CODE:-000}），请刷新订阅或切换节点" "" quiet
	fi
	return 1
}

verify_firewall_sets() {
	local family xt prefix addrtype all n item t
	local v4_ok v6_ok has_listeners v4_udp v6_udp v4_rproxy v6_rproxy v4_dns_port v6_dns_port ls_active ls_v6 f_ok f_udp f_rproxy f_dns_port
	FW_VERIFY_FAIL_DETAIL=""
	read -r v4_ok v6_ok has_listeners v4_udp v6_udp v4_rproxy v6_rproxy v4_dns_port v6_dns_port ls_active ls_v6 <<-EOF
	$(jq -r '[(.v4!=null), (.v6!=null), (((.listeners // [])|length)>0), (.v4.udpRoute==true), (.v6.udpRoute==true), (.v4.routerProxy==true), (.v6.routerProxy==true), (.v4.dnsHijackPort // 1053), (.v6.dnsHijackPort // 1053), (.localSocks.active==true), (.localSocks.ipv6==true)] | @tsv' dual/dual.json)
	EOF
	for family in 4 6;do
		if [ "$family" = 4 ]; then f_ok=$v4_ok; f_udp=$v4_udp; f_rproxy=$v4_rproxy; f_dns_port=$v4_dns_port; else f_ok=$v6_ok; f_udp=$v6_udp; f_rproxy=$v6_rproxy; f_dns_port=$v6_dns_port; fi
		if [ "$f_ok" != true ]; then
			if [ "$family" = 6 ] && [ "$ls_v6" = true ]; then
				select_family 6 || { FW_VERIFY_FAIL_DETAIL="IPv6 防火墙初始化失败"; return 1; }
				[ "$(dual_list "$xt" filter INPUT | grep -cE "(^| )${prefix}_LSOCKS_IN( |$)")" -ge 2 ] || { FW_VERIFY_FAIL_DETAIL="IPv6 filter/INPUT 缺少 ${prefix}_LSOCKS_IN 保护链"; return 1; }
			fi
			continue
		fi
		select_family "$family" || { FW_VERIFY_FAIL_DETAIL="IPv${family} 防火墙初始化失败"; return 1; }
		dual_list "$xt" nat PREROUTING | grep -Eq "(^| )${prefix}( |$)" || { FW_VERIFY_FAIL_DETAIL="IPv${family} nat/PREROUTING 缺少 ${prefix} 链"; return 1; }
		if [ "${f_dns_port:-1053}" -gt 0 ] 2>/dev/null; then
			dual_list "$xt" nat PREROUTING | grep -Eq "(^| )${prefix}_DNS( |$)" || { FW_VERIFY_FAIL_DETAIL="IPv${family} nat/PREROUTING 缺少 ${prefix}_DNS 劫持链"; return 1; }
		else
			dual_list "$xt" nat PREROUTING | grep -Eq "(^| )${prefix}_DNS( |$)" && { FW_VERIFY_FAIL_DETAIL="IPv${family} nat/PREROUTING 存在未关闭的 ${prefix}_DNS 链"; return 1; }
		fi
		dual_list "$xt" filter INPUT | grep -Eq "(^| )${prefix}_DNS_IN( |$)" || { FW_VERIFY_FAIL_DETAIL="IPv${family} filter/INPUT 缺少 ${prefix}_DNS_IN 保护链"; return 1; }
		if [ "$family" = 4 ] && [ "$ls_active" = true ]; then
			[ "$(dual_list "$xt" filter INPUT | grep -cE "(^| )${prefix}_LSOCKS_IN( |$)")" -ge 2 ] || { FW_VERIFY_FAIL_DETAIL="IPv4 filter/INPUT 缺少 ${prefix}_LSOCKS_IN 保护链"; return 1; }
		elif [ "$family" = 6 ] && [ "$ls_v6" = true ]; then
			[ "$(dual_list "$xt" filter INPUT | grep -cE "(^| )${prefix}_LSOCKS_IN( |$)")" -ge 2 ] || { FW_VERIFY_FAIL_DETAIL="IPv6 filter/INPUT 缺少 ${prefix}_LSOCKS_IN 保护链"; return 1; }
		fi
		if [ "$f_rproxy" = true ]; then
			dual_list "$xt" nat OUTPUT | grep -Eq "(^| )${prefix}_OUT( |$)" || { FW_VERIFY_FAIL_DETAIL="IPv${family} nat/OUTPUT 缺少 ${prefix}_OUT 本机代理链"; return 1; }
			dual_list "$xt" mangle POSTROUTING | grep -Eq "(^| )${prefix}_POST( |$)" || { FW_VERIFY_FAIL_DETAIL="IPv${family} mangle/POSTROUTING 缺少 ${prefix}_POST 链"; return 1; }
		fi
		dual_list "$xt" mangle PREROUTING | grep -Eq "(^| )${prefix}( |$)" || { FW_VERIFY_FAIL_DETAIL="IPv${family} mangle/PREROUTING 缺少 ${prefix} 链"; return 1; }
		if [ "$has_listeners" = true ]; then
			dual_list "$xt" filter INPUT | grep -Eq "(^| )${prefix}_IN( |$)" || { FW_VERIFY_FAIL_DETAIL="IPv${family} filter/INPUT 缺少 ${prefix}_IN 保护链"; return 1; }
		else
			dual_list "$xt" filter "${prefix}_IN" >/dev/null || { FW_VERIFY_FAIL_DETAIL="IPv${family} filter 缺少 ${prefix}_IN 链"; return 1; }
		fi
		dual_list "$xt" filter "$prefix" >/dev/null || { FW_VERIFY_FAIL_DETAIL="IPv${family} filter 缺少 ${prefix} 链"; return 1; }
		ipset list -n >live || { FW_VERIFY_FAIL_DETAIL="读取内核 ipset 列表失败"; return 1; }
		while read -r n item; do
			regular "$item.owned" && grep -Fxq "$item" live || { FW_VERIFY_FAIL_DETAIL="IPv${family} ipset 集合 ${item}（${n}）缺失"; return 1; }
		done <"v$family.sets"
		if [ "$f_udp" = true ];then
			ip "-$family" rule show | grep '^10146:' | grep -q '346' &&
				ip "-$family" route show table 346 | grep -q 'local .*dev lo' || { FW_VERIFY_FAIL_DETAIL="IPv${family} TPROXY 策略路由（pref 10146 / table 346）缺失"; return 1; }
		fi
	done
	return 0
}

verify() (
	local probe_mode="${1:-full}" key="${id%?}$active" LISTENER_FAIL_DETAIL="" FW_VERIFY_FAIL_DETAIL=""
	if ! { private_dir "$active" && cd "$active" && [ "$(cat owner)" = "$key" ] && [ "$(cat ingress)" = "$iface $addr" ]; }; then
		eng_record_fail "运行核验" "活动运行槽位不存在或 LAN 接口状态已变化"
		exit 1
	fi
	if ! md5sum -c files.md5 >/dev/null 2>&1; then
		eng_record_fail "运行核验" "运行槽位文件完整性校验（files.md5）未通过"
		exit 1
	fi
	if [ -n "${FSS_VERIFY_KEY:-}" ] && [ -s snapshot.key ] && [ "$(cat snapshot.key)" = "$FSS_VERIFY_KEY" ]; then
		:
	else
		if ! jq -e --slurpfile current snapshot '.snapshot==$current[0]' "$source_file" >/dev/null; then
			eng_record_fail "运行核验" "运行配置快照与目标版本不一致"
			exit 1
		fi
	fi
	if ! listeners; then
		eng_record_fail "运行核验" "${LISTENER_FAIL_DETAIL:-代理核心或分流 DNS 监听端口未就绪}"
		exit 1
	fi
	if ! verify_firewall_sets; then
		eng_record_fail "运行核验" "${FW_VERIFY_FAIL_DETAIL:-防火墙链、ipset 集合或策略路由核验未通过}"
		exit 1
	fi
	[ "${FSS_VERIFY_FULL_PROBE:-0}" != 1 ] || probe_mode=full
	case "$probe_mode" in
	local) return 0 ;;
	dns) probe_dns || { eng_record_fail "本地 DNS 探测" "分流 DNS(:1053) 解析检测未通过"; return 1; } ;;
	full) probe ;;
	*) return 1 ;;
	esac
)

host_dns_cache_action() (
	eng_load_dns_libs || exit 1
	local kind="$1" op="$2" target="${3:-}" cdb="" vdb="" snap_file="" cache_mgr="$bins/dns_cache_mgr"
	local bak_conf="dns.conf.cachebak.$$" new_conf="dns.conf.cachenext.$$" bak_dir=".cachebak.$$"
	local chng_cache_suffix="" op_err="" _f="" _removed=0 _ig="" dm_pids=""
	[ -n "$active" ] && private_dir "$active" && cd "$active" || {
		if [ "$kind" = smartdns ]; then echo "SMARTDNS_SAVED_IDLE"; else echo "CHINADNS_SAVED_IDLE"; fi
		exit 0
	}
	[ -s dns.conf ] || {
		if [ "$kind" = smartdns ]; then echo "SMARTDNS_SAVED_IDLE"; else echo "CHINADNS_SAVED_IDLE"; fi
		exit 0
	}
	if [ "$kind" = chinadns ]; then
		[ ! -f smart ] || { echo "CHINADNS_SAVED_IDLE"; exit 0; }
		cdb=$(awk '$1=="cache-db"{print $2;exit}' dns.conf 2>/dev/null)
		vdb=$(awk '$1=="verdict-cache-db"{print $2;exit}' dns.conf 2>/dev/null)
		chng_cache_suffix=$(chinadns_joint_cache_suffix dns.conf)
		if [ "$op" = remove ] && [ -z "$target" ]; then
			echo "missing domain" >&2
			exit 1
		fi
		cp -f dns.conf "$bak_conf" || exit 1
		if [ "$op" = apply ]; then
			host_emit_chng_cache_block >".cacheblk.$$"
			if ! chinadns_replace_cache_block dns.conf ".cacheblk.$$" "$new_conf" || [ ! -s "$new_conf" ]; then
				rm -f ".cacheblk.$$" "$new_conf" "$bak_conf"
				echo "生成 chinadns-ng 缓存配置失败，已保留原运行状态" >&2
				exit 1
			fi
			rm -f ".cacheblk.$$"
			cdb=$(awk '$1=="cache-db"{print $2;exit}' "$new_conf" 2>/dev/null)
			vdb=$(awk '$1=="verdict-cache-db"{print $2;exit}' "$new_conf" 2>/dev/null)
		fi
		stop_worker dns.worker "$bins/chinadns-ng" "$PWD/dns.conf" || { rm -f "$new_conf" "$bak_conf"; exit 1; }
		mkdir -p "$bak_dir" 2>/dev/null || :
		for _f in "$cdb" "$vdb"; do
			[ -n "$_f" ] && [ -e "$_f" ] && cp -f "$_f" "$bak_dir/$(basename "$_f")" 2>/dev/null || :
		done
		if [ "$op" = flush ]; then
			[ -n "$cdb" ] && rm -f "$cdb"
			[ -n "$vdb" ] && rm -f "$vdb"
		elif [ "$op" = remove ]; then
			if [ -n "$cdb" ] && [ -s "$cdb" ]; then
				if [ ! -x "$cache_mgr" ]; then
					op_err="缺少 dns_cache_mgr，无法删除 DNS 缓存条目"
				elif ! "$cache_mgr" -f "$cdb" -r "$target" >/dev/null 2>&1; then
					op_err="删除 DNS 缓存条目失败：${target}"
				else
					_removed=1
				fi
			fi
			if [ -z "$op_err" ] && [ -n "$vdb" ] && [ -s "$vdb" ]; then
				if awk -v tgt="$(printf '%s' "$target" | tr 'A-Z' 'a-z')" '
					{ d = tolower($2); n = length(d); m = length(tgt); if (d == tgt || (n > m && substr(d, n - m) == "." tgt)) next; print }
				' "$vdb" >"$vdb.$$" && mv -f "$vdb.$$" "$vdb"; then
					_removed=1
				else
					rm -f "$vdb.$$"
					op_err="删除判决缓存条目失败：${target}"
				fi
			fi
			[ -n "$op_err" ] || [ "$_removed" = 1 ] || op_err="未找到可操作的 chinadns-ng 缓存文件"
		else
			chinadns_load_cache_cfg
			if [ "${CHNG_CACHE_PERSIST}" != "1" ] || [ "${CHNG_CACHE_ENABLE}" = "0" ] || [ "${CHNG_CACHE_SIZE}" = "0" ]; then
				[ -n "$cdb" ] && rm -f "$cdb"
			elif [ -n "$cdb" ] && [ -s "$cdb" ] && [ -x "$cache_mgr" ]; then
				for _ig in $(chinadns_emit_nocache_domains); do
					"$cache_mgr" -f "$cdb" -r "$_ig" >/dev/null 2>&1 || :
				done
			fi
			if [ "${CHNG_VERDICT_PERSIST}" != "1" ] || [ "${CHNG_VERDICT_ENABLE}" = "0" ] || [ "${CHNG_VERDICT_SIZE}" = "0" ]; then
				[ -n "$vdb" ] && rm -f "$vdb"
			fi
		fi
		if [ -z "$op_err" ] && [ "$op" = apply ]; then
			mv -f "$new_conf" dns.conf || op_err="替换 chinadns-ng 配置文件失败"
		fi
		if [ -z "$op_err" ] && host_dns_start 1 && listeners; then
			slot_md5_manifest >files.next && mv -f files.next files.md5
			rm -rf "$bak_conf" "$new_conf" "$bak_dir"
			dm_pids=$(pidof dnsmasq 2>/dev/null || true)
			[ -z "$dm_pids" ] || kill -HUP $dm_pids >/dev/null 2>&1 || :
			if [ "$op" = remove ]; then echo "CHINADNS_REMOVED"; else echo "CHINADNS_RELOADED"; fi
			exit 0
		fi
		[ -n "$op_err" ] || op_err="chinadns-ng 重载启动失败"
		stop_worker dns.worker "$bins/chinadns-ng" "$PWD/dns.conf" || :
		rm -f "$new_conf"
		for _f in "$cdb" "$vdb"; do
			[ -n "$_f" ] && [ -e "$bak_dir/$(basename "$_f")" ] && mv -f "$bak_dir/$(basename "$_f")" "$_f" 2>/dev/null || :
		done
		rm -rf "$bak_dir"
		if [ -s "$bak_conf" ] && mv -f "$bak_conf" dns.conf && host_dns_start 1 && listeners; then
			slot_md5_manifest >files.next && mv -f files.next files.md5
			echo "${op_err}，已自动回滚并恢复原 chinadns-ng 服务" >&2
			exit 1
		fi
		rm -f "$bak_conf"
		echo "${op_err}，且自动回滚恢复 chinadns-ng 失败，请重启插件" >&2
		exit 2
	elif [ "$kind" = smartdns ]; then
		[ -f smart ] || { echo "SMARTDNS_SAVED_IDLE"; exit 0; }
		cdb=$(awk '$1=="cache-file"{print $2;exit}' dns.conf 2>/dev/null)
		snap_file="/tmp/smartdns_snapshot.cache"
		case "$cdb" in *_od_*.cache) snap_file="${cdb}.snapshot" ;; esac
		if [ "$op" = snapshot ]; then
			stop_worker dns.worker "$bins/smartdns" "$PWD/dns.conf" || exit 1
			[ -n "$cdb" ] && [ -s "$cdb" ] && cp -f "$cdb" "$snap_file" 2>/dev/null || :
			if host_dns_start 1 && listeners; then
				echo "SMARTDNS_RELOADED"
				exit 0
			fi
			echo "smartdns 快照后重启失败" >&2
			exit 1
		fi
		local v6=0 live_dir="$PWD" stg="$PWD/.smrt_cache.$$" fast_ok=0 smrt_mode=""
		[ ! -e v6.sets ] || v6=1
		cp -f dns.conf "$bak_conf" || exit 1
		[ -f nocache.txt ] && cp -f nocache.txt "nocache.txt.bak.$$" || :
		if [ -n "$cdb" ] &&
			grep -qx '# === FANCYSS_SMRT_CACHE_BEGIN ===' dns.conf &&
			grep -qx '# === FANCYSS_SMRT_NOCACHE_BEGIN ===' dns.conf; then
			if (
				. /koolshare/scripts/ss_dns_smartdns.sh >/dev/null 2>&1 || exit 1
				base64_decode() { base64 -d; }
				smrt_mode=$(dbus get ss_basic_smrt 2>/dev/null)
				case "$smrt_mode" in 1|2|3) ;; *) smrt_mode=1 ;; esac
				smartdns_load_cache_cfg "$smrt_mode"
				smartdns_write_nocache_domains "$live_dir/nocache.txt"
				host_emit_smrt_cache_block "$cdb" >".smrt_cblk.$$" &&
					host_emit_smrt_nocache_block "$live_dir/nocache.txt" >".smrt_nblk.$$" &&
					host_replace_marked_block dns.conf '# === FANCYSS_SMRT_CACHE_BEGIN ===' '# === FANCYSS_SMRT_CACHE_END ===' ".smrt_cblk.$$" ".smrt_tmp1.$$" &&
					host_replace_marked_block ".smrt_tmp1.$$" '# === FANCYSS_SMRT_NOCACHE_BEGIN ===' '# === FANCYSS_SMRT_NOCACHE_END ===' ".smrt_nblk.$$" "$new_conf"
				rc=$?
				rm -f ".smrt_cblk.$$" ".smrt_nblk.$$" ".smrt_tmp1.$$"
				exit "$rc"
			) && [ -s "$new_conf" ]; then
				fast_ok=1
			else
				rm -f "$new_conf"
			fi
		fi
		if [ "$fast_ok" != 1 ]; then
			mkdir -p "$stg" || { rm -f "$bak_conf"; exit 1; }
			cp -f snapshot chn gfw "$stg/" || { rm -rf "$stg" "$bak_conf"; exit 1; }
			[ -f block_list ] && cp -f block_list "$stg/"
			[ -f rotlist ] && cp -f rotlist "$stg/"
			[ -f router.list ] && cp -f router.list "$stg/"
			[ -f fss_hosts ] && cp -f fss_hosts "$stg/"
			[ -f cn4 ] && cp -f cn4 "$stg/"
			[ -f cn6 ] && cp -f cn6 "$stg/"
			[ -d airport ] && cp -R airport "$stg/"
			cp -R dual ondemand "$stg/" || { rm -rf "$stg" "$bak_conf"; exit 1; }
			if ! ( cd "$stg" && fss_joint_owner=1 fss_joint_previous="$live_dir" host_smartdns "$v6" && sed "s|$stg/|$live_dir/|g" dns.conf >"$live_dir/$new_conf" ); then
				rm -rf "$stg" "$new_conf" "$bak_conf" "nocache.txt.bak.$$"
				echo "生成 smartdns 配置失败，已保留原运行状态" >&2
				exit 1
			fi
			[ -f "$stg/nocache.txt" ] && cp -f "$stg/nocache.txt" "$live_dir/nocache.txt" || rm -f "$live_dir/nocache.txt"
			[ -f "$stg/whitelist_ip.txt" ] && cp -f "$stg/whitelist_ip.txt" "$live_dir/whitelist_ip.txt" || :
			for _f in "$stg"/joint-*; do
				[ -d "$_f" ] && { rm -rf "$live_dir/$(basename "$_f")"; cp -R "$_f" "$live_dir/"; } || :
			done
			[ -f "$stg/joint.index" ] && cp -f "$stg/joint.index" "$live_dir/joint.index" || :
			[ -f "$stg/joint.status" ] && cp -f "$stg/joint.status" "$live_dir/joint.status" || :
			rm -rf "$stg"
		fi
		stop_worker dns.worker "$bins/smartdns" "$PWD/dns.conf" || { rm -f "$new_conf" "$bak_conf" "nocache.txt.bak.$$"; exit 1; }
		mkdir -p "$bak_dir" 2>/dev/null || :
		[ -n "$cdb" ] && [ -e "$cdb" ] && cp -f "$cdb" "$bak_dir/cache" 2>/dev/null || :
		if [ "$op" = flush ]; then
			[ -n "$cdb" ] && rm -f "$cdb"
			rm -f /tmp/smartdns_audit.txt "$snap_file"
		fi
		local keep_flag=0
		[ "$op" = flush ] || keep_flag=0
		if mv -f "$new_conf" dns.conf && host_dns_start "$keep_flag" && listeners; then
			slot_md5_manifest >files.next && mv -f files.next files.md5
			rm -rf "$bak_conf" "$bak_dir" "nocache.txt.bak.$$"
			for _f in "$live_dir"/joint-*; do
				[ -d "$_f" ] || continue
				grep -Fq "${_f##*/}" dns.conf || rm -rf "$_f"
			done
			dm_pids=$(pidof dnsmasq 2>/dev/null || true)
			[ -z "$dm_pids" ] || kill -HUP $dm_pids >/dev/null 2>&1 || :
			echo "SMARTDNS_RELOADED"
			exit 0
		fi
		stop_worker dns.worker "$bins/smartdns" "$PWD/dns.conf" || :
		rm -f "$new_conf"
		[ -n "$cdb" ] && [ -e "$bak_dir/cache" ] && mv -f "$bak_dir/cache" "$cdb" 2>/dev/null || :
		[ -e "nocache.txt.bak.$$" ] && mv -f "nocache.txt.bak.$$" nocache.txt 2>/dev/null || :
		rm -rf "$bak_dir"
		if [ -s "$bak_conf" ] && mv -f "$bak_conf" dns.conf && host_dns_start 1 && listeners; then
			slot_md5_manifest >files.next && mv -f files.next files.md5
			echo "smartdns 重载失败，已自动回滚并恢复原服务" >&2
			exit 1
		fi
		rm -f "$bak_conf"
		echo "smartdns 重载失败且自动回滚失败，请重启插件" >&2
		exit 2
	fi
	exit 1
)

# Hot-reload only the active DNS resolver (smartdns or chinadns-ng) in-place,
# keeping Xray/standalone core, iptables, and ipset completely untouched.
host_dns_reload() (
	eng_load_dns_libs || exit 1
	local v6=0 is_smart=0 live_dir="" stg="" bak_conf="" new_conf="" bak_nc="" bak_wl="" bak_bl="" bak_rot="" bak_rlist="" bak_ap=""
	local block_resov="" router_has=0 _f="" dm_pids="" dns_bin=""
	[ -n "$active" ] && private_dir "$active" && cd "$active" || exit 1
	[ -s dns.conf ] && [ -s snapshot ] && [ -s chn ] && [ -s gfw ] || exit 1
	[ "$(cat owner)" = "${id%?}$active" ] && [ "$(cat ingress)" = "$iface $addr" ] || exit 1
	live_dir="$PWD"
	[ ! -e v6.sets ] || v6=1
	[ ! -f smart ] || is_smart=1
	jq -e '.v4.sets.router != null' dual/dual.json >/dev/null 2>&1 && router_has=1
	dns_bin=$(host_dns_bin "$live_dir")
	stg="$live_dir/.dns_reload.$$"
	bak_conf="dns.conf.reloadbak.$$"
	new_conf="dns.conf.reloadnext.$$"
	bak_nc="nocache.txt.reloadbak.$$"
	bak_wl="whitelist_ip.txt.reloadbak.$$"
	bak_bl="block_list.reloadbak.$$"
	bak_rot="rotlist.reloadbak.$$"
	bak_rlist="router.list.reloadbak.$$"
	bak_ap="airport.reloadbak.$$"

	cp -f dns.conf "$bak_conf" || exit 1
	[ -f nocache.txt ] && cp -f nocache.txt "$bak_nc" || :
	[ -f whitelist_ip.txt ] && cp -f whitelist_ip.txt "$bak_wl" || :
	[ -f block_list ] && cp -f block_list "$bak_bl" || :
	[ -f rotlist ] && cp -f rotlist "$bak_rot" || :
	[ -f router.list ] && cp -f router.list "$bak_rlist" || :
	[ -d airport ] && cp -R airport "$bak_ap" || :
	mkdir -p "$stg" || { rm -rf "$bak_ap"; rm -f "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"; exit 1; }
	cp -f snapshot chn gfw "$stg/" || { rm -rf "$stg" "$bak_ap"; rm -f "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"; exit 1; }
	[ -f standalone.json ] && cp -f standalone.json "$stg/"
	[ -f xray.json ] && cp -f xray.json "$stg/"
	[ -f block_list ] && cp -f block_list "$stg/"
	[ -f rotlist ] && cp -f rotlist "$stg/"
	[ -f fss_hosts ] && cp -f fss_hosts "$stg/"
	[ -f cn4 ] && cp -f cn4 "$stg/"
	[ -f cn6 ] && cp -f cn6 "$stg/"
	( cd "$stg" && host_prepare_airport_dns ) || { [ -d airport ] && cp -R airport "$stg/"; } || :
	cp -R dual ondemand "$stg/" || { rm -rf "$stg" "$bak_ap"; rm -f "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"; exit 1; }

	block_resov=$(dbus get ss_basic_block_resov 2>/dev/null)
	: >"$stg/geo.plan"
	if [ "$block_resov" = 1 ] && [ ! -s "$stg/block_list" ]; then
		printf 'site|domain|block-list|%s/block_list\n' "$stg" >>"$stg/geo.plan"
	fi
	if [ "$router_has" = 1 ] && [ ! -s "$stg/rotlist" ]; then
		printf 'site|domain|rotlist|%s/rotlist\n' "$stg" >>"$stg/geo.plan"
	fi
	if [ -s "$stg/geo.plan" ]; then
		if ! "$bins/geotool" batch-export --geosite "$dat/geosite.dat" --geoip "$dat/geoip.dat" --plan "$stg/geo.plan" >/dev/null 2>&1; then
			rm -rf "$stg" "$bak_ap"
			rm -f "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"
			echo "导出基础域名规则失败，已保留原 DNS 状态" >&2
			exit 1
		fi
	fi
	if [ "$router_has" = 1 ]; then
		( cd "$stg" && host_build_router_list )
	else
		rm -f "$stg/rotlist" "$stg/router.list"
	fi

	if [ "$is_smart" = 1 ]; then
		if ! ( cd "$stg" && fss_joint_owner=1 fss_joint_previous="$live_dir" host_smartdns "$v6" && sed "s|$stg/|$live_dir/|g" dns.conf >"$live_dir/$new_conf" ); then
			rm -rf "$stg" "$bak_ap"
			rm -f "$new_conf" "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"
			echo "生成 smartdns 运行配置失败，已保留原运行状态" >&2
			exit 1
		fi
	else
		if ! ( cd "$stg" && fss_joint_owner=1 fss_joint_previous="$live_dir" host_chinadns "$v6" && sed "s|$stg/|$live_dir/|g" dns.conf >"$live_dir/$new_conf" ); then
			rm -rf "$stg" "$bak_ap"
			rm -f "$new_conf" "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"
			echo "生成 chinadns-ng 运行配置失败，已保留原运行状态" >&2
			exit 1
		fi
	fi
	[ -s "$live_dir/$new_conf" ] || { rm -rf "$stg" "$bak_ap"; rm -f "$new_conf" "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"; exit 1; }

	stop_worker dns.worker "$dns_bin" "$live_dir/dns.conf" || { rm -rf "$stg" "$bak_ap"; rm -f "$new_conf" "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"; exit 1; }
	[ "$is_smart" = 1 ] || host_stop_airport_sidecars "$live_dir"
	[ -d "$bak_ap" ] && rm -f "$bak_ap"/sidecar_*.worker || :

	if [ "$is_smart" = 1 ]; then
		[ -f "$stg/nocache.txt" ] && cp -f "$stg/nocache.txt" "$live_dir/nocache.txt" || rm -f "$live_dir/nocache.txt"
		[ -f "$stg/whitelist_ip.txt" ] && cp -f "$stg/whitelist_ip.txt" "$live_dir/whitelist_ip.txt" || :
	fi
	rm -rf "$live_dir/airport"
	if [ -d "$stg/airport" ]; then
		cp -R "$stg/airport" "$live_dir/airport"
		rm -f "$live_dir"/airport/sidecar_*.worker
		if [ -f "$live_dir/airport/ss_node_domains_airport_targets.tsv" ]; then
			sed "s|$stg/|$live_dir/|g" "$live_dir/airport/ss_node_domains_airport_targets.tsv" >"$live_dir/airport/ss_node_domains_airport_targets.tsv.tmp.$$" &&
				mv -f "$live_dir/airport/ss_node_domains_airport_targets.tsv.tmp.$$" "$live_dir/airport/ss_node_domains_airport_targets.tsv" || rm -f "$live_dir/airport/ss_node_domains_airport_targets.tsv.tmp.$$"
		fi
	fi
	[ -s "$stg/block_list" ] && cp -f "$stg/block_list" "$live_dir/block_list" || :
	[ -s "$stg/rotlist" ] && cp -f "$stg/rotlist" "$live_dir/rotlist" || rm -f "$live_dir/rotlist"
	[ -s "$stg/router.list" ] && cp -f "$stg/router.list" "$live_dir/router.list" || rm -f "$live_dir/router.list"
	for _f in "$stg"/joint-*; do
		[ -d "$_f" ] && { rm -rf "$live_dir/$(basename "$_f")"; cp -R "$_f" "$live_dir/"; } || :
	done
	[ -f "$stg/joint.index" ] && cp -f "$stg/joint.index" "$live_dir/joint.index" || :
	[ -f "$stg/joint.status" ] && cp -f "$stg/joint.status" "$live_dir/joint.status" || :
	rm -rf "$stg"

	if mv -f "$new_conf" dns.conf && host_dns_start 0 && listeners && probe_dns; then
		slot_md5_manifest >files.next && mv -f files.next files.md5
		rm -rf "$bak_ap"
		rm -f "$bak_conf" "$bak_nc" "$bak_wl" "$bak_bl" "$bak_rot" "$bak_rlist"
		for _f in "$live_dir"/joint-*; do
			[ -d "$_f" ] || continue
			grep -Fq "${_f##*/}" dns.conf || rm -rf "$_f"
		done
		dm_pids=$(pidof dnsmasq 2>/dev/null || true)
		[ -z "$dm_pids" ] || kill -HUP $dm_pids >/dev/null 2>&1 || :
		exit 0
	fi

	stop_worker dns.worker "$dns_bin" "$live_dir/dns.conf" || :
	[ "$is_smart" = 1 ] || host_stop_airport_sidecars "$live_dir"
	rm -f "$new_conf"
	[ -f "$bak_nc" ] && mv -f "$bak_nc" nocache.txt || rm -f "$bak_nc"
	[ -f "$bak_wl" ] && mv -f "$bak_wl" whitelist_ip.txt || rm -f "$bak_wl"
	[ -f "$bak_bl" ] && mv -f "$bak_bl" block_list || rm -f "$bak_bl"
	[ -f "$bak_rot" ] && mv -f "$bak_rot" rotlist || rm -f "$bak_rot"
	[ -f "$bak_rlist" ] && mv -f "$bak_rlist" router.list || rm -f "$bak_rlist"
	rm -rf "$live_dir/airport"
	[ -d "$bak_ap" ] && mv -f "$bak_ap" "$live_dir/airport" || :
	if [ -s "$bak_conf" ] && mv -f "$bak_conf" dns.conf && host_dns_start 1 && listeners; then
		slot_md5_manifest >files.next && mv -f files.next files.md5
		echo "DNS 热重载核验失败，已自动回滚并恢复原 DNS 服务" >&2
		exit 1
	fi
	rm -f "$bak_conf"
	echo "DNS 热重载失败且回滚恢复失败，请重启插件" >&2
	exit 2
)

host_debug_xray() (
	local mode="$1" logf="${2:-}" xmem="" pid="" tmp_cfg="xray.dbg.$$.json" bak_cfg="xray.dbg.bak.$$"
	[ -n "$active" ] && private_dir "$active" && cd "$active" || exit 1
	! slot_is_standalone . && [ -s xray.json ] || exit 1
	case "$mode" in
	off)
		jq '.log = {"loglevel":"warning","access":"none","error":"none"}' xray.json >"$tmp_cfg" || { rm -f "$tmp_cfg"; exit 1; }
		;;
	info|warning)
		[ -n "$logf" ] || exit 1
		jq --arg lv "$mode" '.log = {"loglevel":$lv,"access":"","error":""}' xray.json >"$tmp_cfg" || { rm -f "$tmp_cfg"; exit 1; }
		;;
	*) exit 1 ;;
	esac
	if ! env -i "PATH=$PATH" "xray.location.asset=$dat" "$bins/xray" run -test -c "$PWD/$tmp_cfg" </dev/null >/dev/null 2>&1; then
		rm -f "$tmp_cfg"
		exit 1
	fi
	cp -f xray.json "$bak_cfg" || { rm -f "$tmp_cfg"; exit 1; }
	mv -f "$tmp_cfg" xray.json || { rm -f "$tmp_cfg" "$bak_cfg"; exit 1; }
	stop_worker core.worker "$bins/xray" "$PWD/xray.json" || :
	xmem=$(host_xray_gomemlimit)
	if [ "$mode" = off ]; then
		if [ -n "$xmem" ]; then
			worker core.worker env -i "PATH=$PATH" "xray.location.asset=$dat" "GOMEMLIMIT=$xmem" "$bins/xray" run -c "$PWD/xray.json"
		else
			worker core.worker env -i "PATH=$PATH" "xray.location.asset=$dat" "$bins/xray" run -c "$PWD/xray.json"
		fi
	else
		if [ -n "$xmem" ]; then
			worker_log core.worker "$logf" env -i "PATH=$PATH" "xray.location.asset=$dat" "GOMEMLIMIT=$xmem" "$bins/xray" run -c "$PWD/xray.json"
		else
			worker_log core.worker "$logf" env -i "PATH=$PATH" "xray.location.asset=$dat" "$bins/xray" run -c "$PWD/xray.json"
		fi
	fi
	read -r pid _ <core.worker 2>/dev/null || pid=""
	if [ -n "$pid" ] && "$proc" wait --pid "$pid" --proto tcp4 --port 10085 --timeout-ms 10000 >/dev/null && listeners; then
		apply_manual_overrides "$PWD/core.json" || :
		slot_md5_manifest >files.next && mv -f files.next files.md5
		rm -f "$bak_cfg"
		exit 0
	fi
	stop_worker core.worker "$bins/xray" "$PWD/xray.json" || :
	mv -f "$bak_cfg" xray.json || :
	if [ -n "$xmem" ]; then
		worker core.worker env -i "PATH=$PATH" "xray.location.asset=$dat" "GOMEMLIMIT=$xmem" "$bins/xray" run -c "$PWD/xray.json"
	else
		worker core.worker env -i "PATH=$PATH" "xray.location.asset=$dat" "$bins/xray" run -c "$PWD/xray.json"
	fi
	read -r pid _ <core.worker 2>/dev/null || pid=""
	[ -n "$pid" ] && "$proc" wait --pid "$pid" --proto tcp4 --port 10085 --timeout-ms 10000 >/dev/null && listeners && apply_manual_overrides "$PWD/core.json" || :
	exit 1
)

host_debug_chinadns() (
	local mode="$1" logf="${2:-}"
	[ -n "$active" ] && private_dir "$active" && cd "$active" || exit 1
	[ ! -f smart ] && [ -s dns.conf ] || exit 1
	case "$mode" in
	on) [ -n "$logf" ] || exit 1 ;;
	off) ;;
	*) exit 1 ;;
	esac
	stop_worker dns.worker "$bins/chinadns-ng" "$PWD/dns.conf" || :
	if [ "$mode" = on ]; then
		worker_log dns.worker "$logf" "$bins/chinadns-ng" -C "$PWD/dns.conf" -v
	else
		worker dns.worker "$bins/chinadns-ng" -C "$PWD/dns.conf"
	fi
	if listeners; then
		exit 0
	fi
	stop_worker dns.worker "$bins/chinadns-ng" "$PWD/dns.conf" || :
	worker dns.worker "$bins/chinadns-ng" -C "$PWD/dns.conf"
	listeners || :
	exit 1
)

check_xray_vnode_compat() {
	local dir="${1:-$slot}" _xcaps="" _xver="" _xbld="" _uses_vnode=0
	rm -f "$root/xray_vnode_incompatible" 2>/dev/null || :
	! slot_is_standalone "$dir" || return 0
	IFS='	' read -r _xcaps _xver _xbld <<-EOF
	$(fss_xray_probe_caps "$bins/xray" 2>/dev/null || :)
	EOF
	[ -n "$_xcaps" ] || _xcaps="missing"
	if [ -s "$dir/xray.json" ] && jq -e '(.routing.balancers // []) | length > 0' "$dir/xray.json" >/dev/null 2>&1; then
		_uses_vnode=1
	fi
	if [ "$_xcaps" != "fancyss-vnode:v2" ]; then
		if [ "$_uses_vnode" = 1 ]; then
			(umask 077; printf '%s\t%s\n' "$_xcaps" "$_xver" >"$root/xray_vnode_incompatible") 2>/dev/null || :
			eng_log "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			eng_log "❌ 检测到当前 Xray 核心（${_xver:-未知版本}）非 fancyss 定制内核，不支持虚拟节点连接观测模块！"
			eng_log "❌ 当前配置正在使用虚拟节点，已拒绝启动以防断网或分流失效。"
			eng_log "💡 请重新安装 fancyss 插件（或执行 /koolshare/scripts/ss_xray.sh 2）以恢复 fancyss 定制核心，或先将主节点/分流出口切回普通节点后再启用。"
			eng_log "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			return 1
		else
			eng_log "⚠️ 检测到当前 Xray 核心（${_xver:-未知版本}）为官方/第三方或旧版构建（非 fancyss 定制内核）；普通节点与高级分流可正常运行，但虚拟节点功能不可用。"
		fi
	fi
	return 0
}

case "$1" in
inplace|undo|finish|abort)
	. /koolshare/ss/ss_shunt_live.sh || exit 1
	live_command "$@"
	exit $? ;;
sync-rev)
	[ -d "/sys/class/net/$iface/bridge" ] && regular "$source_file" || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] && [ -n "$active" ] && [ ! -f "$root/change/prepared" ] || exit 1
	sync_rev_from "$source_file" "$active"
	exit $? ;;
sync-manual)
	[ -d "/sys/class/net/$iface/bridge" ] && regular "$source_file" || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] && [ -n "$active" ] && [ ! -f "$root/change/prepared" ] || exit 1
	sync_manual_from "$source_file" "$4" "$5" "$active"
	exit $? ;;
dns-cache)
	[ -d "/sys/class/net/$iface/bridge" ] || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] || exit 1
	host_dns_cache_action "$3" "$4" "$5"
	exit $? ;;
dns-reload)
	[ -d "/sys/class/net/$iface/bridge" ] || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] || exit 1
	host_dns_reload
	exit $? ;;
debug-xray)
	[ -d "/sys/class/net/$iface/bridge" ] || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] || exit 1
	host_debug_xray "$3" "$4"
	exit $? ;;
debug-chinadns)
	[ -d "/sys/class/net/$iface/bridge" ] || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] || exit 1
	host_debug_chinadns "$3" "$4"
	exit $? ;;
stop)
	[ -x /koolshare/scripts/ss_runtime_log.sh ] && /bin/sh /koolshare/scripts/ss_runtime_log.sh cleanup >/dev/null 2>&1 || :
	dbus set ss_basic_lsocks_active_port="" >/dev/null 2>&1 || :
	cleanup_slot a && cleanup_slot b && fss_shunt_helpers helpers-clear cold &&
		rm -f active active.next request.json .dnsmasq_bootstrapped /tmp/smartdns_audit.txt /tmp/smartdns_audit.txt.* /tmp/smartdns_audit.txt-* && exit 0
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
			owned dns.worker "$(host_dns_bin "$PWD")" "$PWD/dns.conf" || exit 1
		if slot_is_standalone "$PWD"; then
			core_bin=$(slot_core_bin "$PWD") || exit 1
			owned core.worker "$core_bin" "$PWD/standalone.json" || exit 1
			redir_port=$(jq -r '.redirPort // 0' core.json 2>/dev/null || echo 0)
			if [ "${redir_port:-0}" -gt 0 ]; then
				owned ipt2socks.worker "$bins/ipt2socks" "$redir_port" || exit 1
			fi
			exit 2
		fi
		owned core.worker "$bins/xray" "$PWD/xray.json" || exit 1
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
cleanup_slot "$slot" && fss_shunt_helpers helpers-abort cold || {
	eng_record_fail "清理临时槽位" "清理旧运行槽位或辅助核心状态失败"
	exit 1
}
jq -ce .snapshot "$source_file" >request.json || {
	eng_record_fail "配置读取" "提取启动快照（request.json）失败"
	exit 1
}
if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ]; then
	read -r eng_mode eng_v6 eng_devs <<-EOF
	$(jq -r '[(.mainMode // 2), (if .proxyIpv6 then "开启" else "关闭" end), ([.profiles.devices[]? | select(.enabled != false)] | length)] | @tsv' request.json 2>/dev/null)
	EOF
	[ -n "$eng_mode" ] || eng_mode=2
	[ -n "$eng_v6" ] || eng_v6="关闭"
	[ -n "$eng_devs" ] || eng_devs=0
	eng_dev_note=""
	[ "${eng_devs:-0}" -le 0 ] 2>/dev/null || eng_dev_note="，专属设备分流：${eng_devs}台"
	eng_log "代理模式：$(eng_mode_label "$eng_mode")，IPv6代理：${eng_v6}${eng_dev_note}，网桥：${iface}"
	eng_log "生成并校验代理核心、防火墙与分流运行配置..."
fi
_hstage_err="$root/.helpers_stage.err.$$"
if ! { fss_shunt_helpers helpers-stage cold "$iface" "${id%?}$slot" 2>"$_hstage_err" && read -r gen <helpers.pending; }; then
	_hmsg=$(head -n 1 "$_hstage_err" 2>/dev/null | sed 's/^shunt:[[:space:]]*//')
	rm -f "$_hstage_err" 2>/dev/null || :
	case "$_hmsg" in
	material_rejected:*)
		eng_record_fail "配置编译" "节点或分流配置编译被拒绝" "${_hmsg#material_rejected: }" ;;
	material_rejected)
		eng_record_fail "配置编译" "node-tool shunt-bundle 配置校验未通过，请检查节点参数与高级分流规则" ;;
	no_ports)
		eng_record_fail "端口分配" "本地可用动态端口不足（12000–31999）" ;;
	peak_quota)
		eng_record_fail "辅助核心配额" "辅助代理进程（SSR/TUIC/AnyTLS）并发数量超出上限" ;;
	start_failed|not_ready)
		eng_record_fail "辅助核心启动" "辅助代理进程（SSR/TUIC/AnyTLS）启动超时或监听端口未就绪" ;;
	missing_tool)
		eng_record_fail "组件缺失" "缺少必需组件（node-tool 或 proc-tool），请重新安装 fancyss" ;;
	*)
		eng_record_fail "配置编译与辅助核心" "编译运行配置或启动辅助代理进程失败" "$_hmsg" ;;
	esac
	exit 1
fi
rm -f "$_hstage_err" 2>/dev/null || :
if prepare_slot && check_xray_vnode_compat "$slot" && { [ -z "$active" ] || cleanup_slot "$active" "旧"; } &&
	launch && { echo "$slot" >active.next && mv active.next active || { eng_record_fail "发布运行槽位" "写入活动槽位标记失败（请检查 /tmp 剩余空间）"; false; }; } &&
	{ fss_shunt_helpers helpers-commit cold || { eng_record_fail "发布辅助核心" "提交辅助代理状态（helpers.json）失败"; false; }; }; then
	host_prune_stale_dns_caches "$root/$slot" || :
	exit 0
fi
cleanup_slot "$slot" && fss_shunt_helpers helpers-abort cold
exit 1
