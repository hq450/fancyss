#!/bin/sh
# Run only with the private mock and an explicitly isolated socket.
set -eu
umask 077
case "$PWD" in /tmp/fss-trial.*|/tmp/b29.*) ;; *) exit 2 ;; esac
mkdir b29.store
./private-skipd </dev/null >/dev/null 2>&1 &
server=$!
trap 'if test /proc/$server/exe -ef ./private-skipd;then kill "$server";wait "$server" || :;fi' EXIT
i=0;while [ ! -S b29.store/private.sock ];do i=$((i+1));[ "$i" -lt 5 ];sleep 1;done
nt(){ ./node-tool "$@" --socket "$PWD/b29.store/private.sock"; }
put(){ printf '%s' "$2" >"b29.store/$1"; }
node(){ base64 -d <"b29.store/fss_node_$1"; }
calls(){ awk '$1=="set" && $2~/^fss_node_[0-9]+$/{n++} END{print n+0}' b29.store/.calls; }
put fss_data_schema 2
put fss_node_next_id 1
put ss_basic_mode 7
put fss_node_order ""
# Two accounts of the same provider. The subscription layer assigns separate
# physical suffixes (also covered by subscription-accounts.sh).
for tag in a001 b002; do
	jq -cn --arg tag "$tag" '{name:"same",group:("example.test_"+$tag),type:"4",server:"example.test",port:"443",
		xray_protocol:"vless",xray_network:"tcp",xray_network_security:"tls",xray_network_security_sni:"one.test",
		_source:"subscribe",_profile_id:$tag,_source_scope:("example.test_"+$tag)}' >"$tag"
done
sync_tag(){ nt sync-source --source-tag "$1" --input "$1" --reuse-ids --sync-refs --plan-output plan --plan-format shell --refs-output refs >/dev/null; }
sync_tag a001
sync_tag b002
[ "$(cat b29.store/fss_node_order)" = 1,2 ]
id1=$(node 1 |jq -er ._identity)
id2=$(node 2 |jq -er ._identity)
[ "$id1" != "$id2" ]
put fss_node_current 1;put fss_node_current_identity "$id1"
put fss_node_failover_backup 2;put fss_node_failover_identity "$id2"
put ssconf_basic_node 1;put ss_failover_s4_3 2
put ss_basic_shunt_default_node 2;put ss_basic_shunt_default_node_identity "$id2"
b=$(md5sum <b29.store/fss_node_2)
: >b29.store/.calls
sync_tag a001
sync_tag b002
[ "$(calls)" = 0 ]
# Query the actual node2json path via a wrapper pinned to the test socket.
(
	KSROOT=$PWD
	mkdir -p bin ss/rules_ng2/meta ss/rules_ng2/dat
	printf '%s\n' '[]' >ss/rules_ng2/meta/presets.json
	printf '%s\n' '#!/bin/sh' 'exec "$PWD/node-tool" "$@" --socket "$PWD/b29.store/private.sock"' >bin/node-tool
	chmod 700 bin/node-tool
	. ./ss_shunt_archive.sh
	. ./ss_shunt_catalog.sh
	fss_catalog_input | jq -es --arg a "$id1" --arg b "$id2" '
		length==1 and .[0].op=="catalog-check" and
		(.[0].catalog.nodes | map(.identity)==[$a,$b] and map(.id)==["1","2"])' >/dev/null
)
node 1 >a.before
jq -c '.xray_network_security_sni="two.test"' a001 >temp && mv temp a001
: >b29.store/.calls
sync_tag a001
[ "$(calls)" = 1 ]
[ "$b" = "$(md5sum <b29.store/fss_node_2)" ]
[ "$(cat b29.store/fss_node_failover_identity)" = "$id2" ]
[ "$(cat b29.store/ss_basic_shunt_default_node)" = 2 ]
[ "$(cat b29.store/fss_node_current)" = 1 ]
[ "$(node 1|jq -r .xray_network_security_sni)" = two.test ]
: >b29.store/.calls
sync_tag a001
[ "$(calls)" = 0 ]
# The old number 2 is taken by 1. Endpoint and selections must follow
# identities even though the old number continues to exist.
node 1 >a.after
id1=$(node 1 |jq -er ._identity)
chain=$(jq -cn --arg r "$id1" --arg l "$id2" '{_id:"9",_identity:"chain-proof",type:"10",name:"chain",chain_relay_id:"1",chain_landing_id:"2",chain_relay_identity:$r,chain_landing_identity:$l}')
put fss_node_9 "$(echo "$chain"|base64|tr -d '\n')"
put fss_node_order 2,1,9
nt compact-ids >/dev/null
[ "$(cat b29.store/fss_node_current)" = 2 ]
[ "$(cat b29.store/fss_node_failover_backup)" = 1 ]
node 3|jq -e '.chain_relay_id=="2" and .chain_landing_id=="1"' >/dev/null
[ "$(cat b29.store/ss_basic_shunt_default_node)" = 1 ]
# Without an exact pair, neither a reused number nor the first of two
# identical candidates is a safe replacement.
put fss_node_current_identity "$id1"
put fss_node_7 "$(node 2|jq -c '._id="7"'|base64|tr -d '\n')"
put fss_node_order 1,2,3,7
put fss_node_current 1
nt reorder --ids 1,2,3,7 >/dev/null
[ ! -s b29.store/fss_node_current ]
[ "$(cat b29.store/fss_node_current_identity)" = "$id1" ]
nt delete-node --ids 7 >/dev/null
[ "$(cat b29.store/fss_node_current)" = 2 ]
echo '{"privateRead":true,"sameSets":0,"sniSets":1,"repeatSets":0,"otherAccountUnchanged":true,"compact":true,"chain":true,"ambiguous":true,"restored":true}'
