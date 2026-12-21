#!/bin/sh
# B19: exercise both production config builders, without starting a service.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
core=$(realpath "${1:?pass SmartDNS Release48.5-fss2}")
old=$(realpath "${2:?pass SmartDNS Release48.5-fss1}")
base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
dns="$base/dns"
od="$base/gen/ondemand"
mkdir -p "$dns" "$od"
src="$repo/fancyss/scripts"
sed "s|/tmp/|$dns/|g; s|/koolshare/bin/smartdns|$core|g" "$src/ss_dns_smartdns.sh" >"$base/build"
sed -n '/^smartdns_active_cache_file() {/,/^}/p' "$src/ss_smartdns_cache.sh" | sed "s|/tmp/|$dns/|g" >>"$base/build"
. "$base/build"
FSS_DNS_TMP_DIR="$dns"
FSS_SHUNT_RUNTIME_PROXY_FILE="$dns/shunt"
FSS_SMARTDNS_OD_DIR="$od"
ss_basic_dns_serverx=0
ss_basic_block_resov=1
ss_basic_node_ipv4_only=0
ss_basic_proxy_ipv6=0
AIRPORT_DNS_ACTIVE=0
dbus() { :; }
generate_runtime_hosts_file() { :; }
generate_smartdns_whitelist_file() { :; }
get_runtime_proxy_mode() { echo 7; }
smartdns_write_nocache_domains() { : > "$1"; }
proxy_core_supports_udp() { return 0; }
smartdns_group_items_tsv() {
	if [ "$1" = gfw ]; then
		printf 'id\037tcp\037p\037custom\037custom\0371\0372001:db8:15:2::2\037%s\n' "$custom_port"
	else
		printf 'id\037udp\037p\037custom\037custom\0371\037198.51.100.99\03739556\n'
	fi
}
fss_airport_special_iter_active_tsv() { printf 'a\037test\037group\n'; }
fss_airport_special_runtime_dns_file() { echo "$dns/bootstrap"; }
fss_airport_runtime_iter_targets_tsv() { printf '1\037a\037test\037group\037%s\037urls\n' "$dns/airport"; }

printf '%s\n' local.od.test deep.local.od.test local.gfw.test > "$dns/chnlist.txt"
echo gfw.test > "$dns/gfwlist.txt"
echo white.od.test > "$dns/white_list.txt"
echo node.od.test > "$dns/ss_node_domains.txt"
echo airport.od.test > "$dns/airport"
echo bootstrap.od.test > "$dns/bootstrap"
echo ad.od.test > "$dns/block_list.txt"
: > "$dns/black_list.txt"
: > "$dns/rotlist.txt"
echo '{"ok":true,"filterOnDemandAAAA":false,"sets":[{"name":"shunt_od_dyn"},{"name":"shunt_od_dyn6"}]}' > "$od/receipt.json"
printf '%s\n' od.test deep.local.od.test node.od.test white.od.test bootstrap.od.test airport.od.test ad.od.test > "$od/shunt_ondemand_domains.txt"
echo only.test > "$od/shunt_ondemand_full.txt"
custom_port=39555
conf="$dns/smartdns_fancyss.conf"
noipset="$dns/smartdns_chnlist_noipset.txt"
build() { smartdns_generate_runtime_conf "$conf" "$mode" ""; }
sync_conf() {
	smartdns_sync_chnlist_noipset_conf "$conf" "$noipset" "$FSS_SHUNT_RUNTIME_PROXY_FILE" "$base/hot"
	cmp "$base/hot" "$conf"
}
sig=$(smartdns_chnlist_noipset_sig "")
sed "s|/tmp/|$dns/|g" "$src/ss_common_util.sh" >"$base/util"
. "$base/util"
[ "$sig" = "$(smartdns_chnlist_noipset_sig "")" ]
for mode in 1 2 3; do
	for ss_basic_proxy_ipv6 in 0 1; do
		build
		sync_conf
		grep -q "^server-tcp \[2001:db8:15:2::2\]:$custom_port -group gfw .*fancy_proxy" "$conf"
		grep -qx 'address /domain-set:airport_1/-6' "$conf"
		grep -qx 'ipset-on-hit4 shunt_od_dyn' "$conf"
		list=$(awk '$3=="shunt_od"{print $5}' "$conf")
		printf '%s\n' od.test deep.local.od.test '-.only.test' | cmp - "$list"
		[ "$(cat "${list%.list}.skip")" = local.od.test ]
		[ "$(cat "$noipset")" = local.gfw.test ]
		if [ "$ss_basic_proxy_ipv6" = 0 ]; then
			grep -qx 'address /domain-set:shunt_od/#6' "$conf"
			grep -qx 'address /domain-set:white_list/-6' "$conf"
			! grep -q '^ipset-on-hit6' "$conf" || exit 1
		else
			grep -qx 'ipset-on-hit6 shunt_od_dyn6' "$conf"
			! grep -q 'shunt_od/#6' "$conf" || exit 1
		fi
	done
done
old_cache=$(smartdns_active_cache_file)
custom_port=39557
build
[ "$old_cache" != "$(smartdns_active_cache_file)" ]
touch "$dns/.fss_ipv6_proxy_deferred"
ss_basic_node_ipv4_only=1
build
grep -qx 'address /domain-set:shunt_od/#6' "$conf"
grep -qx 'address /domain-set:airport_1/#6' "$conf"
cp "$conf" "$base/reference"
if smartdns_attach_ondemand "$conf" "$od" "" "$old" 0; then exit 1; fi
cmp "$base/reference" "$conf"
sig=$(smartdns_chnlist_noipset_sig "")
: > "$od/shunt_ondemand_domains.txt"
: > "$od/shunt_ondemand_full.txt"
[ "$sig" != "$(smartdns_chnlist_noipset_sig "")" ]
smartdns_sync_chnlist_noipset_conf "$conf" "$noipset" "$FSS_SHUNT_RUNTIME_PROXY_FILE" "$base/removed"
build
cmp "$base/removed" "$conf"
! grep -q 'FSS_OD_BEGIN' "$conf" || exit 1
[ "$(smartdns_active_cache_file)" != "$old_cache" ]
echo "PASS modes 1/2/3 x IPv4/dual, hot/cold, custom upstream, deferred, original core, removal"

# The same generator also handles the combined B20 policy.
if "$core" -h 2>&1 | grep -q 'ipset-on-hit-extra4'; then
	. "$src/ss_dns_joint.sh"
	rm "$dns/.fss_ipv6_proxy_deferred"
	echo 'domain:regular.test' >"$od/regular.tokens"
	printf '%s\n' gfw.test od.test >"$od/shunt_ondemand_domains.txt"
	echo regular.od.test >"$od/shunt_ondemand_full.txt"
	for mode in 1 2 3; do
		for ss_basic_proxy_ipv6 in 0 1; do
			build
			sync_conf
			grep -q 'domain-set -name shunt_joint ' "$conf"
			grep -q '^ipset-on-hit-extra4 gfwlist' "$conf"
			prev=$(smartdns_active_cache_file)
			echo 'domain:od.test' >>"$od/regular.tokens"
			smartdns_sync_chnlist_noipset_conf "$conf" "$noipset" "$FSS_SHUNT_RUNTIME_PROXY_FILE" "$base/changed"
			build
			cmp "$base/changed" "$conf"
			[ "$prev" != "$(smartdns_active_cache_file)" ]
			echo 'domain:regular.test' >"$od/regular.tokens"
		done
	done
	echo "PASS B20 joint modes 1/2/3 x IPv4/dual, cold/hot, change of regular references"
fi
