#!/usr/bin/env bash
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
# Exercise the packaged functions with a private runtime directory and DBus fixture.
sed "s#/var/run/fancyss-#$tmp/fancyss-#g" "$repo/fancyss/scripts/ss_partial_apply.sh" >apply.sh
. ./apply.sh
(
	export FSS_APPLY_RESULT="$tmp/progress" FSS_APPLY_OLD_PID=123 FSS_APPLY_OLD_TAG=proxy1
	apply_progress shunt '向 Xray 载入分流规则'
	[[ $(cat "$FSS_APPLY_RESULT") == 'running shunt 123 - proxy1 - 向 Xray 载入分流规则' ]]
	apply_progress restored
	[[ $(cat "$FSS_APPLY_RESULT") == 'running restored 123 - proxy1 -' ]]
)
dbus() { if [[ $1 = list ]]; then cat "$2.db"; else sed -n "s/^$2=//p" ss.db; fi; }
cat >ss.db <<'EOF'
ss_basic_enable=1
ss_basic_status=1
ss_basic_mode=2
ss_basic_rule_update=0
ss_acl_default_mode=follow
EOF
echo 'fss_node_current=22' >fss_.db
scope_now() { saved_apply_scope "$(apply_settings_signature)"; }
[[ $(scope_now) = full ]]
save_apply_signature "$(apply_settings_signature)"
cp ss.db initial
[[ $(scope_now) = unchanged ]]
tac initial >ss.db
[[ $(scope_now) = unchanged ]]
echo 'ss_heart_beat=1' >>ss.db
[[ $(scope_now) = unchanged ]]
echo 'ss_basic_rule_update_time=4' >>ss.db
[[ $(scope_now) = cron ]]
echo 'ss_acl_mode_3=0' >>ss.db
[[ $(scope_now) = acl-cron ]]
echo 'ss_basic_unknown=0' >>ss.db
[[ $(scope_now) = full ]]
cp initial ss.db
echo 'ss_acl_ip_2=192.0.2.1' >>ss.db
[[ $(scope_now) = acl ]]
echo 'ss_basic_shunt_rule_ts=22' >>ss.db
[[ $(scope_now) = full ]]
acknowledge_shunt_settings "$(apply_settings_signature)"
[[ $(scope_now) = acl ]]
echo 'fss_node_22=changed' >>fss_.db
[[ $(scope_now) = full ]]
if compgen -G 'fancyss-inputs.*' >/dev/null; then exit 1; fi

# Only shunt mode may acknowledge the current-node reference with the fallback.
sed 's/ss_basic_mode=2/ss_basic_mode=7/' initial >ss.db
echo 'fss_node_current=22' >fss_.db
save_apply_signature "$(apply_settings_signature)"
echo 'fss_node_current=23' >fss_.db
echo 'ss_basic_shunt_default_node=23' >>ss.db
[[ $(scope_now) = full ]]
acknowledge_shunt_settings "$(apply_settings_signature)"
[[ $(scope_now) = unchanged ]]
cp initial ss.db
save_apply_signature "$(apply_settings_signature)"
echo 'fss_node_current=24' >fss_.db
acknowledge_shunt_settings "$(apply_settings_signature)"
[[ $(scope_now) = full ]]

# Identical saved settings restart the service while hot reload is off (also on older installs).
(
	WAN_STATE=$tmp/wan-state
	echo fixture >"$WAN_STATE"
	fss_wan_refresh() { :; }
	fss_wan_signature() { echo fixture; }
	wan_services_ready() { return 0; }
	for hot in missing 0 1; do
		cp initial ss.db
		[[ $hot == missing ]] || echo "ss_basic_shunt_hot_reload=$hot" >>ss.db
		save_apply_signature "$(apply_settings_signature)"
		plan_saved_settings
		if [[ $hot == 1 ]]; then [[ $scope == unchanged ]]; else [[ $scope == full ]]; fi
		echo 'ss_acl_mode_3=0' >>ss.db
		plan_saved_settings
		if [[ $hot == 1 ]]; then [[ $scope == acl ]]; else [[ $scope == full ]]; fi
	done
)

# A failed cross-family commit restores previously committed tables in reverse order.
sed -n '/^reload_client_firewall() (/,/^)/p' ./apply.sh >firewall.sh
. ./firewall.sh
ifconfig() { echo 'br0       Link encap:Ethernet'; }
ipv6_proxy_enabled() { return 0; }
acl_stage_family() {
	local table kind
	for table in nat mangle filter; do
		for kind in old new; do echo "$1.$table.$kind" >"$dir/$1.$table.$kind"; done
	done
}
iptables-restore() { cat >>writes; }
ip6tables-restore() { local line; read -r line; echo "$line" >>writes; [[ $line != 6.mangle.new ]]; }
if reload_client_firewall; then exit 1; fi
diff -u <(printf '%s\n' 4.nat.new 4.mangle.new 4.filter.new 6.nat.new 6.mangle.new 6.nat.old 4.filter.old 4.mangle.old 4.nat.old) writes
echo 'Saved configuration classification and firewall rollback passed'

# A firmware library sourced inside a function can assign ACTION from empty $1.
# Exercise the actual top-level dispatch with the original invocation preserved.
service="$repo/fancyss/ss/ssconfig.sh"
{
	sed -n '1,/^SERVICE_ACTION=/p' "$service"
	cat <<'SH'
ACTION=$1
load_firmware_library() { ACTION=$1; }
load_firmware_library
failover_commit_pending() { return 0; }
apply_saved_settings() { echo applied; }
unset_lock() { :; }
SH
	sed -n '/^case [^ ]*ACTION[^ ]* in$/,$p' "$service"
} >dispatch.sh
[[ $(/bin/sh dispatch.sh apply) == applied ]]

# A successful child exit without a reported scope must not acknowledge an apply.
mkdir -p ks/{ss,scripts,bin} lock run upload
cp "$repo/fancyss/scripts/"{ss_admin_policy,ss_log}.sh ks/scripts/
sed "s#/koolshare/#$tmp/ks/#g" "$repo/fancyss/scripts/ss_jq.sh" >ks/scripts/ss_jq.sh
sed "s#/koolshare/#$tmp/ks/#g" "$repo/fancyss/scripts/ss_partial_apply.sh" >ks/scripts/ss_partial_apply.sh
cat >ks/scripts/base.sh <<'SH'
dbus() { :; }
http_response() { :; }
alias echo_date='echo 【$(date "+%Y年%m月%d日 %T")】:'
SH
sed -e "s#/koolshare/#$tmp/ks/#g" -e "s#/var/lock/#$tmp/lock/#g" \
    -e "s#/var/run/#$tmp/run/#g" -e "s#/tmp/upload/#$tmp/upload/#g" \
    "$repo/fancyss/scripts/ss_config.sh" >worker.sh
echo 'exit 0' >ks/ss/ssconfig.sh
if bash -O expand_aliases worker.sh 37 start; then exit 1; fi
grep -q '^error checking ' run/fancyss-apply-results/37
grep -Eq '^【[0-9]{8} [0-9]{2}:[0-9]{2}:[0-9]{2}】: 配置操作未执行' upload/ss_log.txt
printf '. "%s/ks/scripts/ss_partial_apply.sh"\napply_progress unchanged\n' "$tmp" >ks/ss/ssconfig.sh
bash worker.sh 38 start
grep -q '^ok unchanged ' run/fancyss-apply-results/38
# A forced restart retains private PID evidence, while the operator log contains service output.
cat >>ks/scripts/base.sh <<'SH'
dbus() { case "$1:$2" in get:ss_basic_enable|get:ss_basic_status) echo 1 ;; esac; }
SH
printf 'apply_xray_pid() { cat "%s/pid"; }\n' "$tmp" >>ks/scripts/ss_partial_apply.sh
printf '123\n' >pid
printf '. "%s/ks/scripts/ss_partial_apply.sh"\napply_progress full\necho service-started\necho 456 >"%s/pid"\n' "$tmp" "$tmp" >ks/ss/ssconfig.sh
bash worker.sh 39 restart
grep -q '^ok full 123 456 ' run/fancyss-apply-results/39
grep -q '^service-started$' upload/ss_log.txt
if grep -Eq '配置请求 #|Xray PID' upload/ss_log.txt; then exit 1; fi
cmp upload/ss_log.txt run/fancyss-apply-results/logs/39
# Reading one request must keep working after a different operation replaces the public log.
sed -e "s#/tmp/upload#$tmp/upload#g" -e "s#/var/run/#$tmp/run/#g" "$repo/fancyss/scripts/ss_admin_views.sh" >views.sh
. ./views.sh
echo 'later operation' >upload/ss_log.txt
[[ $(fss_admin_show_view log-plugin) == 'later operation' ]]
[[ $(fss_admin_show_view apply-log 39) == $'service-started\nXU6J03M6' ]]
[[ $(fss_admin_show_view apply-log 37) != *'service-started'* ]]
[[ -z $(fss_admin_show_view apply-log 40) ]]
# A background postscript retaining stdout must not delay the result or the next save.
cat >>ks/ss/ssconfig.sh <<SH
( while [ ! -e "$tmp/release-hook" ]; do sleep 1; done ) &
SH
timeout 5 bash worker.sh 40 restart || { touch release-hook; exit 1; }
touch release-hook
grep -q '^ok full ' run/fancyss-apply-results/40
cmp run/fancyss-apply-results/logs/40 upload/ss_log.txt

# Trim old private transcripts with their matching results.
for id in {101..164}; do
	: >"run/fancyss-apply-results/$id"; : >"run/fancyss-apply-results/logs/$id"
done
bash worker.sh 42 restart
[[ $(find run/fancyss-apply-results -maxdepth 1 -type f | wc -l) -eq 64 ]]
diff -u <(cd run/fancyss-apply-results && ls | grep '^[0-9]' | sort) <(ls run/fancyss-apply-results/logs | sort)
[[ $(stat -c %a run/fancyss-apply-results/logs/42) == 600 ]]

# Rejected submissions report only the dependency error, even before a worker starts.
sed -e "s#/koolshare/#$tmp/ks/#g" -e "s#/var/lock/#$tmp/lock/#g" \
    -e "s#/tmp/upload/#$tmp/upload/#g" "$repo/fancyss/scripts/ss_admin.sh" >admin.sh
cp "$repo/fancyss/scripts/ss_admin_fields.sh" ks/scripts/
printf '%s\n' 'FSS_JQ_HINT="jq unavailable"' 'fss_prepare_jq() { return 1; }' >ks/scripts/ss_jq.sh
if bash admin.sh 41 run,restart; then exit 1; fi
[[ $(cat upload/ss_log.txt) == $'jq unavailable\nXU6J03M6' ]]
echo 'HND action dispatch and per-request completion checks passed'

# An unchanged empty identity is common on older nodes. Only changed fields
# should reach the browser's hot-vs-full classifier. Clearing a value is an edit.
sed -n '/^function compfilter(/,/^}/p' "$repo/fancyss/res/ss-menu.js" >compare.js
cat >>compare.js <<'JS'
const assert = require('assert');
const result = compfilter({fss_node_current_identity:"", clear:"old", zero:"0"}, {
	fss_node_current_identity:"", clear:"", zero:"0", missing:"", ss_basic_shunt_rules:"new"
});
assert.deepStrictEqual(result, {clear:"", ss_basic_shunt_rules:"new"});
JS
node compare.js

# The obfs dependency only exists for single-node Shadowsocks TLS obfs.
mkdir -p obfstest/{ss,bin,run,proc/48}
part=$PWD/obfstest
sed -n '/^wan_ss_obfs_ready() {/,/^}/p' "$repo/fancyss/scripts/ss_partial_apply.sh" |
	sed -e "s#/koolshare/#$part/#g" -e "s#/var/run/#$part/run/#g" -e "s#/proc/#$part/proc/#g" >obfs-check.sh
. ./obfs-check.sh
fss_named_listener() {
	[[ "$*" == 'tcp 16442 obfs-local local4' && -n $owner_pid ]] || return 1
	echo "$owner_pid"
}
ss_basic_type=0; ss_basic_mode=2; ss_basic_ss_obfs=0
wan_ss_obfs_ready
ss_basic_ss_obfs=http; wan_ss_obfs_ready
ss_basic_ss_obfs=tls
if wan_ss_obfs_ready; then exit 1; fi
touch "$part/ss/start-obfs.sh" "$part/bin/obfs-local"; chmod +x "$part/ss/start-obfs.sh"
echo '{"outbounds":[{"tag":"proxy","protocol":"shadowsocks","settings":{"servers":[{"address":"127.0.0.1","port":16442}]}}]}' >"$part/ss/xray.json"
ln -s "$part/bin/obfs-local" "$part/proc/48/exe"
echo 48 >"$part/run/obfs_local.pid"; owner_pid=48; wan_ss_obfs_ready
owner_pid=49; if wan_ss_obfs_ready; then exit 1; fi
owner_pid=''; if wan_ss_obfs_ready; then exit 1; fi
ss_basic_mode=7; wan_ss_obfs_ready
echo 'SS TLS helper PID, executable and configured listener checks passed'

# BusyBox ash regression for IPv6 DNS hijack + partial ACL/cron apply, rollback and retry.
mkdir -p "$tmp/ipv6acl/bin"
cat >"$tmp/ipv6acl/check.sh" <<'OUTER'
#!/bin/sh
set -eu
repo=$1
work=$2
cd "$work"

sed "s#/var/run/fancyss-#$work/fancyss-#g" "$repo/fancyss/scripts/ss_partial_apply.sh" >"$work/apply.sh"
. "$work/apply.sh"
. "$repo/fancyss/scripts/ss_cron.sh"
{
	for fn in get_acl_rule_label get_acl_match_mode; do
		sed -n "/^${fn}() {/,/^}/p" "$repo/fancyss/scripts/ss_base.sh"
	done
	for fn in fss_ipt_exec dns_hijack_control; do
		sed -n "/^${fn}() {/,/^}/p" "$repo/fancyss/scripts/ss_iptables.sh"
	done
} >"$work/dns.sh"
. "$work/dns.sh"

cat >"$work/bin/restore-common.sh" <<'RESTORE'
#!/bin/sh
set -eu
family=$1
work=$2
shift 2
input=$(cat)
table=$(printf '%s\n' "$input" | sed -n '1s/^\*//p')
kind=old
case "$input" in
*SHADOWSOCKS_NEW*|*SHADOWSOCKS6_NEW*) kind=new ;;
esac
if [ "$kind" = new ] && [ -f "$work/fail_commit" ] && grep -Fxq "$family.$table" "$work/fail_commit"; then
	printf '%s.%s.%s:fail\n' "$family" "$table" "$kind" >>"$work/restore.order"
	exit 1
fi
if [ "$kind" = old ] && [ -f "$work/fail_rollback" ] && grep -Fxq "$family.$table" "$work/fail_rollback"; then
	printf '%s.%s.%s:fail\n' "$family" "$table" "$kind" >>"$work/restore.order"
	exit 1
fi
printf '%s.%s.%s\n' "$family" "$table" "$kind" >>"$work/restore.order"
printf '%s\n' "$input" >>"$work/v$family.$kind.applied"
RESTORE
cat >"$work/bin/iptables-restore" <<WR4
#!/bin/sh
exec sh "$work/bin/restore-common.sh" 4 "$work" "\$@"
WR4
cat >"$work/bin/ip6tables-restore" <<WR6
#!/bin/sh
exec sh "$work/bin/restore-common.sh" 6 "$work" "\$@"
WR6
chmod +x "$work/bin/iptables-restore" "$work/bin/ip6tables-restore"
PATH="$work/bin:$PATH"
export PATH

dbus() {
	if [ "$1" = list ]; then
		cat "$work/$2.db"
	else
		sed -n "s/^$2=//p" "$work/ss.db" | tail -n 1
	fi
}
set_db() {
	local key=$1 val=$2
	grep -v "^$key=" "$work/ss.db" >"$work/ss.db.tmp" || true
	printf '%s=%s\n' "$key" "$val" >>"$work/ss.db.tmp"
	mv "$work/ss.db.tmp" "$work/ss.db"
}
sync_env() {
	local line
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		export "$line"
	done <"$work/ss.db"
}

cru() {
	local op=$1 tag line
	case "$op" in
	l) [ -f "$work/cru.db" ] && cat "$work/cru.db" ;;
	a)
		tag=$2
		shift 2
		[ -f "$work/cru.db" ] || : >"$work/cru.db"
		grep -v " #$tag#\$" "$work/cru.db" >"$work/cru.tmp" || true
		printf '%s #%s#\n' "$*" "$tag" >>"$work/cru.tmp"
		mv "$work/cru.tmp" "$work/cru.db"
		;;
	d)
		tag=$2
		[ -f "$work/cru.db" ] || return 0
		grep -v " #$tag#\$" "$work/cru.db" >"$work/cru.tmp" || true
		mv "$work/cru.tmp" "$work/cru.db"
		;;
	*) return 1 ;;
	esac
}

ifconfig() {
	if [ "$#" = 0 ]; then
		printf 'br0       Link encap:Ethernet\nbr97      Link encap:Ethernet\n'
	elif [ "$1" = br0 ]; then
		printf '          inet addr:192.0.2.1  Bcast:192.0.2.255\n'
	elif [ "$1" = br97 ]; then
		printf '          inet addr:198.51.100.1  Bcast:198.51.100.255\n'
	fi
}
ip() {
	local mode
	mode=$(cat "$work/ipv6.mode")
	if [ "$mode" = mixed ]; then
		case "$*" in
		'-6 addr show dev br0 scope global') printf '    inet6 2001:db8::1/64 scope global\n' ;;
		'-6 addr show dev br97 scope global') ;;
		esac
	fi
}

echo_date() { printf '%s\n' "$*" >>"$work/apply.log"; }
ipv6_proxy_enabled() { [ "${ss_basic_proxy_ipv6:-0}" = 1 ]; }
WAN_STATE="$work/wan-state"
printf 'fixture\n' >"$WAN_STATE"
fss_wan_refresh() { :; }
fss_wan_signature() { printf 'fixture\n'; }
wan_services_ready() { return 0; }

# Test quoting of [ipv6]:53 in Case H below; keep $work clean of 2:53 during Cases A-G so Case A hits acl_collect_rule directly.

iptables() {
	local table="" chain=""
	if [ "$1" = -t ] && [ "$3" = -S ]; then
		table=$2; chain=$4
		printf '%s\n' "-N $chain"
		case "$table:$chain" in
		nat:SHADOWSOCKS_DNS_0) printf '%s\n' "-A $chain -p udp -j DNAT --to 192.0.2.99:53" ;;
		nat:SHADOWSOCKS*) printf '%s\n' "-A $chain -j SHADOWSOCKS_OLD" ;;
		mangle:PREROUTING) printf '%s\n' "-A PREROUTING -p udp -j SHADOWSOCKS" ;;
		mangle:SHADOWSOCKS|filter:SHADOWSOCKS) printf '%s\n' "-A $chain -j SHADOWSOCKS_OLD" ;;
		esac
		return 0
	fi
	return 1
}
ip6tables() {
	local table="" chain=""
	if [ "$1" = -t ] && [ "$3" = -S ]; then
		table=$2; chain=$4
		printf '%s\n' "-N $chain"
		case "$table:$chain" in
		nat:SHADOWSOCKS6_DNS_0) printf '%s\n' "-A $chain -p udp -j DNAT --to-destination [2001:db8::99]:53" ;;
		nat:SHADOWSOCKS6*) printf '%s\n' "-A $chain -j SHADOWSOCKS6_OLD" ;;
		mangle:PREROUTING) printf '%s\n' "-A PREROUTING -p udp -j SHADOWSOCKS6" ;;
		mangle:SHADOWSOCKS6|filter:SHADOWSOCKS6) printf '%s\n' "-A $chain -j SHADOWSOCKS6_OLD" ;;
		esac
		return 0
	fi
	return 1
}

get_acl_rule_indexes() { printf '1 2\n'; }
acl_is_cidr_rule() { return 1; }
get_acl_source_rule4() {
	case "$1" in
	1) printf '%s\n' '-s 192.0.2.8' ;;
	2) printf '%s\n' '-s 192.0.2.9' ;;
	esac
}
get_acl_source_rule6() {
	case "$1" in
	1) printf '%s\n' '-m mac --mac-source 02:00:00:00:00:08' ;;
	2) printf '%s\n' '-m mac --mac-source 02:00:00:00:00:09' ;;
	esac
}
lan_access_control() {
	iptables -t nat -A SHADOWSOCKS -j SHADOWSOCKS_NEW || return 1
	iptables -t mangle -A SHADOWSOCKS -s "$ss_acl_ip_2" -j SHADOWSOCKS_NEW || return 1
}
apply_quic_block() {
	iptables -t filter -A SHADOWSOCKS -s "$ss_acl_ip_2" -j SHADOWSOCKS_NEW || return 1
}
append_default_acl4() {
	iptables -t nat -A SHADOWSOCKS -p tcp -j RETURN || return 1
}
resolve_ipv6_default_acl() { IPV6_ACL_DEFAULT_PORTS=all; }
append_client_acl6() {
	ip6tables -t nat -A SHADOWSOCKS6 -j SHADOWSOCKS6_NEW || return 1
	ip6tables -t mangle -A SHADOWSOCKS6 -m mac --mac-source 02:00:00:00:00:09 -j SHADOWSOCKS6_NEW || return 1
	ip6tables -t filter -A SHADOWSOCKS6 -m mac --mac-source 02:00:00:00:00:09 -j SHADOWSOCKS6_NEW || return 1
}

reset_logs() {
	rm -f "$work/restore.order" "$work/v4.new.applied" "$work/v6.new.applied" \
		"$work/v4.old.applied" "$work/v6.old.applied" "$work/apply.log" \
		"$work/fail_commit" "$work/fail_rollback"
}
init_baseline() {
	local hijack=$1 ipv6mode=$2
	printf '%s\n' "$ipv6mode" >"$work/ipv6.mode"
	: >"$work/cru.db"
	printf 'fss_node_current=22\n' >"$work/fss_.db"
	cat >"$work/ss.db" <<SSDB
ss_basic_enable=1
ss_basic_status=1
ss_basic_mode=2
ss_basic_shunt_hot_reload=1
ss_basic_proxy_ipv6=1
ss_basic_dns_hijack=$hijack
ss_basic_dns_plan=1
ss_basic_dns_serverx=0
ss_basic_rule_update=1
ss_basic_rule_update_time=3
ss_basic_node_update=0
ss_basic_lt_cru_opts=0
ss_reboot_check=0
ss_acl_default_mode=follow
ss_acl_ip_1=192.0.2.8
ss_acl_mode_1=0
ss_acl_ip_2=192.0.2.9
ss_acl_mode_2=2
SSDB
	mangle=1
	sync_env
	cru a ssupdate "0 3 * * * /bin/sh /koolshare/scripts/ss_rule_update.sh"
	signature=$(apply_settings_signature)
	save_apply_signature "$signature"
	reset_logs
}

# Case A: acl-only save with IPv6 proxy + IPv6 DNS hijack on mixed bridges (br0 has global IPv6, br97 does not).
init_baseline 1 mixed
set_db ss_acl_mode_2 1
sync_env
plan_saved_settings
[ "$scope" = acl ] || { echo "Case A expected scope=acl, got $scope" >&2; exit 1; }
apply_planned_scopes || { echo "Case A apply_planned_scopes failed (rc=$?)" >&2; exit 1; }
grep -Fqx -- "-A SHADOWSOCKS_DNS_0 -s 192.0.2.8 -p udp -j RETURN" "$work/v4.new.applied"
grep -Fqx -- "-A SHADOWSOCKS_DNS_0 -p udp -j DNAT --to 192.0.2.1:53" "$work/v4.new.applied"
grep -Fqx -- "-A SHADOWSOCKS_DNS_97 -p udp -j DNAT --to 198.51.100.1:53" "$work/v4.new.applied"
grep -Fqx -- "-A SHADOWSOCKS6_DNS_0 -m mac --mac-source 02:00:00:00:00:08 -p udp -j RETURN" "$work/v6.new.applied"
grep -Fqx -- "-A SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to-destination [2001:db8::1]:53" "$work/v6.new.applied"
grep -Fqx -- "-F SHADOWSOCKS6_DNS_97" "$work/v6.new.applied"
if grep -Fq -- "-A SHADOWSOCKS6_DNS_97" "$work/v6.new.applied"; then echo "unexpected DNS rule for br97 without IPv6" >&2; exit 1; fi
grep -Fqx -- "-I SHADOWSOCKS6 -i br0 -p udp --dport 53 -j RETURN" "$work/v6.new.applied"
if grep -Fq -- "-i br97 -p udp --dport 53" "$work/v6.new.applied"; then echo "unexpected mangle bypass for br97" >&2; exit 1; fi
[ "$(cat "$FSS_APPLY_STATE")" = "$signature" ]
plan_saved_settings
[ "$scope" = unchanged ]

# Case B: acl-only save with IPv6 proxy + ss_basic_dns_hijack=0 skips DNS hijack chains on both families.
init_baseline 0 mixed
set_db ss_acl_mode_2 5
sync_env
plan_saved_settings
[ "$scope" = acl ]
apply_planned_scopes
if grep -Eq "SHADOWSOCKS6?_DNS_|--to" "$work/v4.new.applied" "$work/v6.new.applied"; then
	echo "unexpected DNS hijack rule when ss_basic_dns_hijack=0" >&2
	exit 1
fi
[ "$(cat "$FSS_APPLY_STATE")" = "$signature" ]
plan_saved_settings
[ "$scope" = unchanged ]

# Case C: acl-only save with ss_basic_dns_hijack=1 when no bridge has a global IPv6 address.
init_baseline 1 none
set_db ss_acl_mode_2 5
sync_env
plan_saved_settings
[ "$scope" = acl ]
apply_planned_scopes
grep -Fqx -- "-A SHADOWSOCKS_DNS_0 -p udp -j DNAT --to 192.0.2.1:53" "$work/v4.new.applied"
grep -Fqx -- "-A SHADOWSOCKS_DNS_97 -p udp -j DNAT --to 198.51.100.1:53" "$work/v4.new.applied"
grep -Fqx -- "-F SHADOWSOCKS6_DNS_0" "$work/v6.new.applied"
grep -Fqx -- "-F SHADOWSOCKS6_DNS_97" "$work/v6.new.applied"
if grep -Fq -- "DNAT" "$work/v6.new.applied"; then echo "unexpected IPv6 DNAT without global address" >&2; exit 1; fi
[ "$(cat "$FSS_APPLY_STATE")" = "$signature" ]
plan_saved_settings
[ "$scope" = unchanged ]

# Case D: acl-cron mixed save with IPv6 DNS hijack updates both cron and IPv6 DNAT via partial apply.
init_baseline 1 mixed
set_db ss_acl_mode_2 1
set_db ss_basic_rule_update_time 5
sync_env
plan_saved_settings
[ "$scope" = acl-cron ]
apply_planned_scopes
grep -Fqx -- "0 5 * * * /bin/sh /koolshare/scripts/ss_rule_update.sh #ssupdate#" "$work/cru.db"
grep -Fqx -- "-A SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to-destination [2001:db8::1]:53" "$work/v6.new.applied"
[ "$(cat "$FSS_APPLY_STATE")" = "$signature" ]
plan_saved_settings
[ "$scope" = unchanged ]

# Case E: transient firewall commit failure (rc=1) rolls back tables, cron and signature; retry still uses acl-cron.
reset_logs
previous_sig=$(cat "$FSS_APPLY_STATE")
set_db ss_acl_mode_2 2
set_db ss_basic_rule_update_time 6
sync_env
printf '6.mangle\n' >"$work/fail_commit"
export FSS_APPLY_RESULT="$work/progress"
plan_saved_settings
[ "$scope" = acl-cron ]
if apply_planned_scopes; then echo "expected transient commit failure to return 1" >&2; exit 1; fi
expected_rollback=$(printf '%s\n' 4.nat.new 4.mangle.new 4.filter.new 6.nat.new 6.mangle.new:fail 6.nat.old 4.filter.old 4.mangle.old 4.nat.old)
[ "$(cat "$work/restore.order")" = "$expected_rollback" ]
grep -Fqx -- "-A SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to-destination [2001:db8::99]:53" "$work/v6.old.applied"
grep -Fqx -- "0 5 * * * /bin/sh /koolshare/scripts/ss_rule_update.sh #ssupdate#" "$work/cru.db"
[ "$(cat "$FSS_APPLY_STATE")" = "$previous_sig" ]
case "$(cat "$FSS_APPLY_RESULT")" in
"running restored "*) ;;
*) echo "unexpected apply result after rollback: $(cat "$FSS_APPLY_RESULT")" >&2; exit 1 ;;
esac
# Retry without modifying settings: must succeed via partial apply (acl-cron), not full restart.
reset_logs
plan_saved_settings
[ "$scope" = acl-cron ]
apply_planned_scopes
grep -Fqx -- "0 6 * * * /bin/sh /koolshare/scripts/ss_rule_update.sh #ssupdate#" "$work/cru.db"
grep -Fqx -- "-A SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to-destination [2001:db8::1]:53" "$work/v6.new.applied"
[ "$(cat "$FSS_APPLY_STATE")" = "$signature" ]
plan_saved_settings
[ "$scope" = unchanged ]

# Case F: rollback failure (rc=2) clears saved signature so the next save falls back to scope=full.
reset_logs
set_db ss_acl_mode_2 0
sync_env
printf '6.mangle\n' >"$work/fail_commit"
printf '6.nat\n' >"$work/fail_rollback"
plan_saved_settings
[ "$scope" = acl ]
if apply_planned_scopes; then echo "expected rollback failure to return 1" >&2; exit 1; fi
[ ! -e "$FSS_APPLY_STATE" ]
case "$(cat "$FSS_APPLY_RESULT")" in
"running restore-failed "*) ;;
*) echo "unexpected apply result after restore-failed: $(cat "$FSS_APPLY_RESULT")" >&2; exit 1 ;;
esac
reset_logs
plan_saved_settings
[ "$scope" = full ]

# Case G: strict parameter validation in acl_collect_rule.
check_collect() {
	local want_rc=$1 fam=$2 got_rc=0
	shift 2
	local d="$work/collect"
	mkdir -p "$d"
	if (
		dir=$d
		family=$fam
		: >"$dir/$family.nat.new"
		acl_collect_rule "$@"
	); then
		got_rc=0
	else
		got_rc=$?
	fi
	if [ "$got_rc" -ne "$want_rc" ]; then
		echo "acl_collect_rule ($fam) '$*' expected rc=$want_rc got $got_rc" >&2
		rm -rf "$d"
		exit 1
	fi
	if [ "$want_rc" -eq 0 ] && [ -e "$d/error" ]; then
		echo "acl_collect_rule ($fam) '$*' unexpectedly touched error" >&2
		rm -rf "$d"
		exit 1
	fi
	if [ "$want_rc" -ne 0 ] && [ ! -e "$d/error" ]; then
		echo "acl_collect_rule ($fam) '$*' failed without touching error" >&2
		rm -rf "$d"
		exit 1
	fi
	rm -rf "$d"
}
check_collect 0 6 -t nat -A SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to-destination "[2001:db8::1]:53"
check_collect 0 6 -t nat -A SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to "[::ffff:192.0.2.1]:5353"
check_collect 1 4 -t nat -A SHADOWSOCKS_DNS_0 -p udp -j DNAT --to-destination "[2001:db8::1]:53"
check_collect 1 6 -t mangle -A SHADOWSOCKS6 -p udp -j DNAT --to-destination "[2001:db8::1]:53"
check_collect 1 6 -t nat -A SHADOWSOCKS6_DNS_0 -s "[2001:db8::1]:53" -j RETURN
for bad in "[bad]:53" "[192.0.2.1]:53" "[::1]]:53" "[[::1]]:53" "[2001:db8::1]:0" "[2001:db8::1]:65536" "[2001:db8::1]:053" "[2001:db8::1]:53;id" "[2001:db8::1]:" "[]:53" ""; do
	check_collect 1 6 -t nat -A SHADOWSOCKS6_DNS_0 -p udp -j DNAT --to-destination "$bad"
done
check_collect 1 6 -x nat -A SHADOWSOCKS6 -j RETURN
check_collect 1 6 -t raw -A SHADOWSOCKS6 -j RETURN
check_collect 1 6 -t nat -D SHADOWSOCKS6 -j RETURN

# Case H: unquoted [${dest_ipaddr}]:53 in dns_hijack_control must not glob-expand if a matching file exists in cwd.
(
	mkdir -p "$work/globtrap"
	cd "$work/globtrap"
	: >"2:53"
	got=""
	ip6tables() {
		case "$*" in
		*"--to-destination"*) got=$* ;;
		esac
	}
	VLAN_INDEXS=0
	ss_basic_dns_hijack=1
	mangle=0
	get_acl_rule_indexes() { :; }
	dns_hijack_control 6
	case "$got" in
	*"--to-destination [2001:db8::1]:53"*) ;;
	*) echo "Case H glob expansion corrupted target: $got" >&2; exit 1 ;;
	esac
)

echo 'IPv6 DNS hijack partial-apply, rollback, retry and validation checks passed'
OUTER
if command -v busybox >/dev/null; then
	busybox ash "$tmp/ipv6acl/check.sh" "$repo" "$tmp/ipv6acl"
else
	sh "$tmp/ipv6acl/check.sh" "$repo" "$tmp/ipv6acl"
fi
