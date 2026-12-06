#!/usr/bin/env bash
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
# Exercise the packaged functions with a private runtime directory and DBus fixture.
sed "s#/var/run/fancyss-#$tmp/fancyss-#g" "$repo/fancyss/scripts/ss_partial_apply.sh" >apply.sh
. ./apply.sh
dbus() { [[ $1 = list ]] && cat "$2.db"; }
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
