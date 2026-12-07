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
