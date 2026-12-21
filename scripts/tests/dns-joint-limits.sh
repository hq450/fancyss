#!/bin/sh
# B20. Config-only, always in a private directory.
set -eu
src="$(CDPATH= cd -- "$(dirname "$0")/../../fancyss/scripts" && pwd)"
. "$src/ss_dns_chinadns.sh"
. "$src/ss_dns_joint.sh"
cn="$(realpath "${1:?pass the new ChinaDNS-NG executable}")"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
od="$dir/ondemand"
mkdir "$od"
: >"$dir/chn"
echo same.test >"$dir/gfw"
printf '%s\n' same.test only.test >"$od/shunt_ondemand_domains.txt"
echo full.test >"$od/shunt_ondemand_full.txt"
echo 'domain:regular.test' >"$od/regular.tokens"
echo '{"ok":true,"sets":[{"name":"shunt_od_dyn"}],"filterOnDemandAAAA":true}' >"$od/receipt.json"
cat >"$dir/base" <<EOF
proxy-group gfw
chnlist-file $dir/chn
gfwlist-file $dir/gfw
cache-db $dir/cache.db
verdict-cache-db $dir/verdict.db
EOF
n=1
while [ "$n" -le 17 ]; do
	echo "group test$n" >>"$dir/base"
	n=$((n+1))
done
conf="$dir/china"
render() { chinadns_attach_ondemand "$conf" udp://192.0.2.25 "$od" "" "$cn" 0; }
cp "$dir/base" "$conf"
render
[ "$(grep -c '^group ' "$conf")" = 20 ]
key=$(chinadns_joint_cache_suffix "$conf")
[ -n "$key" ]
grep -Fqx "cache-db $dir/cache.db$key" "$conf"
grep -Fqx "verdict-cache-db $dir/verdict.db$key" "$conf"
cp "$dir/base" "$conf"
echo 'domain:another.test' >>"$od/regular.tokens"
render
[ "$(chinadns_joint_cache_suffix "$conf")" != "$key" ]
echo 'group test18' >>"$dir/base"
cp "$dir/base" "$conf"
if render; then exit 1; fi
cmp "$dir/base" "$conf"
echo only.test >"$od/shunt_ondemand_domains.txt"
render
[ "$(grep -c '^group ' "$conf")" = 20 ]
! grep -qx 'group joint' "$conf" || exit 1
echo 'PASS 20 groups, 21 rejected without replacement, 20 after removal, cache and verdict isolation'
