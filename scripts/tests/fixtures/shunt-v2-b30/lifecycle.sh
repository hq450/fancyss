#!/bin/sh
# All paths relative to the isolated B24 owner. No call to the router DBus.
set -e
umask 077
case "$PWD" in /tmp/fss-trial.*) ;; *) exit 64 ;; esac
base=$PWD
labroot=$PWD
KSROOT=$base/ks
FSS_INSTALL_SCRIPTS=$base/testlib
mkdir -p testlib locks private files data db ks/bin ks/ss/rules_ng2/dat ks/ss/rules_ng2/meta ks/ss/postscripts
ln -s "$base/configs" ks/configs
cp node-tool ks/bin/node-tool
[ -x ks/bin/geotool ] || cp /koolshare/bin/geotool ks/bin/geotool
echo 3.6.12 >ks/ss/version
echo 3.6.12 >ks/bin/xray
echo 3.6.12 >ks/bin/tuic-client
echo 3.6.12 >ks/bin/naive
echo 3.6.12 >ks/bin/haveged
for f in copy/*.sh helper.src old-export.src; do
	sed -e "s|/koolshare|$KSROOT|g" -e "s|/var/lock|$base/locks|g" -e "s|/var/run|$base/private|g" \
		-e "s|/tmp/files|$base/files|g" -e "s|/data/|$base/data/|g" -e "s|data=/data|data=$base/data|g" \
		-e "s|/tmp/fss-rollback|$base/private/fss-rollback|g" -e "s|/tmp/fancyss_pack_stage|$base/private/fancyss_pack_stage|g" \
		-e "s|/tmp/.fss_legacy_source_meta|$base/private/.fss_legacy_source_meta|g" -e "s|/tmp/fss_export|$base/private/fss_export|g;s|/tmp/fss_backup|$base/private/fss_backup|g" "$f" >"testlib/${f##*/}"
done
. ./testlib/ss_node_common.sh
. ./testlib/ss_node_backup.sh
. ./testlib/helper.src
fss_mktemp_dir() { fss_private_dir "$labroot/private/$1"; }
dbus() {
	local k="${2%%=*}" f
	case "$k" in ''|*[!a-zA-Z0-9_]*) return 2 ;; esac
	case "$1" in
	list) for f in "$labroot"/db/"$k"*;do
		[ -f "$f" ] || continue
		printf '%s=%s\n' "${f##*/}" "$(cat "$f")"
	done; return 0 ;;
	get) if [ -f "$labroot/db/$k" ]; then cat "$labroot/db/$k"; fi ;;
	set|remove)
		if [ -s "$labroot/fail-once" ] && [ "$(cat "$labroot/fail-once")" = "$k" ]; then
			rm "$labroot/fail-once"; return 1
		fi
		if [ "$1" = set ]; then printf '%s' "${2#*=}" >"$labroot/db/$k";else rm -f "$labroot/db/$k";fi ;;
	*) return 1 ;;
	esac
}
fss_pick_node_tool() { return 1; }
get_pkg_arch() { jq -r .capabilities.arch original.json; }
get_pkg_type() { echo "${edition:-full}"; }
get_pkg_name() { echo fancyss; }
get_pkg_exta() { echo ""; }
echo_date() { :; }
mount_available_kb() { echo 90000; }
log() { echo "$1"; echo "$1" >last-step; }
trap 'rc=$?; if [ "$rc" != 0 ]; then echo "last $(cat last-step) rc $rc" >&2;fi' EXIT
echo begin >last-step
for k in ssid_keep ssserver_keep ss_otherplugin_keep fss_otherplugin_keep other_private;do dbus set "$k=FOREIGN";done
foreign() {
	for k in ssid_keep ssserver_keep ss_otherplugin_keep fss_otherplugin_keep other_private; do [ "$(dbus get "$k")" = FOREIGN ] || exit 1; done
}
for kv in ss_basic_status=0 ss_basic_enable=0 ss_basic_mode=7 ss_basic_type=0 ss_basic_version_local=3.6.12 ss_basic_pkg_type=full \
	ss_acl_default_ports=all ss_basic_shunt_custom_presets=W10= ss_online_links=PRIVATE_B30_SUBSCRIPTION fss_data_schema=2 \
	ss_subprof_ids=a001 ss_subprof_a001=UFJJVkFURV9CMzBfUFJPRklMRQ== ss_subprof_a001_state=e30= fss_node_order=1,2,3,4 fss_node_current=1 fss_node_current_identity=test-1 fss_node_failover_backup=3 fss_node_failover_identity=test-3 \
	fss_node_next_id=5 ssconf_basic_node=1 ss_failover_s4_3=3;do dbus set "$kv"; done
jq -r '.nodes[]|[.id,(._id=.id|._identity=.identity|._schema=2|._source="local"|._source_scope="local"|._airport_identity="local"|.type=(.type|tostring)|del(.id,.identity)|tojson|@base64)]|@tsv' original.json >in.nodes
while read -r i n; do dbus set "fss_node_$i=$n";done <in.nodes
jq -c '.presets' original.json >ks/ss/rules_ng2/meta/presets.json
for f in dat/geosite.dat dat/geoip.dat meta/assets.json meta/rule_counts.json;do echo public >"ks/ss/rules_ng2/$f"; done
ledger=$base/configs/fancyss/shunt-ledger
journal() { ./node-tool shunt-journal --output-dir "$ledger" --stdin; }
tree() { (cd configs/fancyss && find . -type f | sort | xargs md5sum; cd "$base";md5sum db/*) | md5sum; }
# Capture the actual adapter output first. The isolated v6 probe has
# already established the test link capabilities before its removal.
fss_restore_host original.json >probe
jq -e '.capabilities|.arch and (.isLite==false)' probe >/dev/null
fss_restore_host() {
	jq -c --arg edition "$(get_pkg_type)" --argjson ports "${busy:-[]}" '. as $root |
		{capabilities:(.capabilities|.isLite=($edition=="lite")),occupiedPorts:$ports}' original.json
}
log host
fss_export_native_backup "$base/private.json" ""
jq -e '.schema_version==3 and .shunt_profiles.profiles.rev==8 and .shunt_profiles.appliedProfiles.rev==7 and
	.shunt_profiles.saved.options.cron==17 and .shunt_profiles.running.options.cron==0 and
	.shunt_profiles.profiles.devices[1].rules[0].id=="sleeper" and
	.shunt_profiles.appliedProfiles.devices[0].rules[2].enabled==false and
	.bindings.current=="test-1" and .bindings.backup=="test-3" and (.nodes|length)==4' private.json >/dev/null
! grep -q FOREIGN private.json || exit 1
log private-pair
node=$base/node-tool
sign() {
	jq --arg h "$(fss_backup_hash bad)" '.digest=$h' bad >candidate
}
reject() {
	local old
	old=$(tree)
	if fss_restore_native_backup_v2 "$base/candidate";then echo "unexpected $1" >&2;exit 1;fi
	[ "$old" = "$(tree)" ] && foreign || exit 1
	log "$1"
}
head -c 40 private.json >candidate
reject truncated
jq '.nodes[1].name="changed"' private.json >candidate
reject digest
jq '.node_order[1]="1"' private.json >bad;sign;reject duplicate
jq '.shunt_profiles.profiles.version=9' private.json >bad;sign;reject future
jq '.shunt_profiles.profiles.devices[1].ip="bad-address"' private.json >bad;sign;reject bad-dormant
jq '.nodes[1]._identity="recycled"' private.json >bad;sign;reject recycled
jq '.nodes[1].type="7"' private.json >bad;sign;edition=lite;reject unsupported;edition=full
cp private.json candidate
busy=$(jq -cn '[range(3341;3400)]');reject exhausted;busy='[]'
( fss_free_kb() { echo 1; }; reject low-space )
dbus set ss_online_links=PRIVATE_B30_OLD
dbus set ss_subprof_a001=OTHER
dbus set fss_node_2=PRIVATE_B30_OLD
echo ss_subprof_a001 >fail-once
reject write-rollback
[ ! -e fail-once ]
busy='[3341]'
fss_restore_native_backup_v2 "$base/private.json"
echo '{"op":"archive-load"}' | journal | jq -e '.slots.slots.tv!=3341 and .slots.slots.tv>=3342' >/dev/null
log remapped-slot
busy='[]'
fss_restore_native_backup_v2 "$base/private.json"
fss_export_native_backup "$base/second.json" ""
jq -es '(.[1].shunt_profiles.extraBlobs|length)>0 and
	([.[0].shunt_profiles.profiles.devices[].rules[].id]==[.[1].shunt_profiles.profiles.devices[].rules[].id]) and
	([.[0].shunt_profiles.appliedProfiles.devices[].rules[].target]==[.[1].shunt_profiles.appliedProfiles.devices[].rules[].target]) and .[0].bindings==.[1].bindings and .[0].node_order==.[1].node_order and
	.[0].global.ss_online_links==.[1].global.ss_online_links and (.[0].nodes|map(._identity))==(.[1].nodes|map(._identity))' private.json second.json >/dev/null
foreign
cp second.json private.json
edition=lite
fss_restore_native_backup_v2 "$base/private.json"
fss_export_native_backup "$base/lite.json" ""
edition=full
jq -es '.[0].shunt_profiles==.[1].shunt_profiles' private.json lite.json >/dev/null
fss_restore_native_backup_v2 "$base/lite.json"
foreign
[ "$(dbus get ss_subprof_a001)" = UFJJVkFURV9CMzBfUFJPRklMRQ== ] && [ "$(dbus get ss_subprof_a001_state)" = e30= ] || exit 1
log subscription-record
log roundtrip
log full-lite-full

# A plain schema-2 export has no v2 routing section. Do not join it
# with the pre-existing profile on the target.
(
	. ./testlib/old-export.src
	dbus set ss_basic_mode=2
	fss_export_native_backup "$base/legacy.json" ""
)
dbus set ss_basic_mode=7
jq -e '.schema_version==2 and (has("shunt_profiles")|not)' legacy.json >/dev/null
fss_restore_native_backup_v2 "$base/legacy.json"
echo '{"op":"archive-load"}' | journal | jq -e '.origin=="native" and .appliedRev==.savedRev and (.profiles.devices|length)==0' >/dev/null
[ ! -e "$ledger/state.json" ]
log legacy-json
printf '%s\n' '#!/bin/sh' "source $KSROOT/scripts/base.sh" "dbus set ss_basic_mode='2'" "dbus set ss_basic_type='0'" \
	"dbus set ssconf_basic_name_1='old'" "dbus set ssconf_basic_type_1='0'" "dbus set ssconf_basic_server_1='test.invalid'" \
	"dbus set ssconf_basic_port_1='443'" "dbus set ssconf_basic_method_1='aes-128-gcm'" "dbus set ssconf_basic_password_1='YWJj'" \
	"dbus set ssconf_basic_node='1'" >old.sh
fss_restore_legacy_backup_sh_fast "$base/old.sh"
[ "$(dbus get fss_node_order)" = 1 ] && [ ! -e "$ledger/state.json" ]
echo "unexpected statement" >>old.sh
old=$(tree)
if fss_restore_legacy_backup_sh_fast "$base/old.sh";then exit 1;fi
[ "$old" = "$(tree)" ]
log legacy-sh
fss_restore_native_backup_v2 "$base/private.json"

# Export two packages and inspect the extracted bytes as well as paths.
for path in scripts/ss_private.sh webs/Module_shadowsocks_PRIVATE.asp res/app/PRIVATE.js ss/rules/node-tool.conf ss/postscripts/change_my_name.sh ss/rules_ng2/PRIVATE.log ss/xray.json;do
	echo PRIVATE_B30_SUBSCRIPTION >"ks/$path"
done
for edition in full lite;do
	backup_tar_do >pack.log
	mkdir "unpack-$edition"
	tar -xzf files/shadowsocks.tar.gz -C "unpack-$edition"
	p="unpack-$edition/shadowsocks"
	[ ! -e "$p/configs" ] && [ ! -e "$p/ss/rules/node-tool.conf" ] && [ ! -e "$p/ss/postscripts/change_my_name.sh" ]
	for f in res/app/shunt-v2.js res/app/shunt-v2.css res/ss-shunt-page.js scripts/ss_shunt_backup.sh scripts/ss_lifecycle.sh ss/ss_shunt_cold.sh;do
		cmp -s "$p/$f" "ks/$f" || exit 1
	done
	if [ "$edition" = lite ];then [ ! -e "$p/bin/tuic-client" ];else [ -s "$p/bin/tuic-client" ];fi
	[ -z "$(find "$p" -type l)" ]
	if find "$p" | grep -E 'PRIVATE|shunt_profiles|shunt_applied|port_slots|shunt-ledger|generation-|\.log$|\.pending$|receipt-' >/dev/null;then exit 1;fi
	# Check every member, including the catalog, templates, JS and binaries.
	find "$p" -type f >members
	{ echo PRIVATE_B30_SUBSCRIPTION;echo UFJJVkFURV9CMzBfUFJPRklMRQ==; jq -r '.nodes[]|.password//.anytls_pass//empty' private.json; } >needles
	while read -r file;do
		if LC_ALL=C grep -F -f needles "$file" >/dev/null;then exit 1;else [ "$?" = 1 ] || exit 1;fi
	done <members
	log "share-$edition"
done
edition=full
mv ks/res/app/shunt-v2.js ks/res/app/temp
if backup_tar_do >pack.log;then exit 1;fi
[ ! -e files/shadowsocks.tar.gz ]
mv ks/res/app/temp ks/res/app/shunt-v2.js
log missing-app

# The real install checkpoint, full copies and incremental atomic writer.
# Keep all targets under the throw-away package tree, including /data.
DIR=$base/pkg30
mkdir -p "$DIR/ss" "$DIR/scripts" "$DIR/bin"
echo 'candidate' >"$DIR/scripts/ss_config.sh"
echo '3.6.12' >"$DIR/ss/version"
fss_checkpoint=""
fss_stopped=0
install_fixture() {
	local mode="$1" outcome="$2" version="$3"
	fss_checkpoint_begin || return 1
	echo "$version" >"$DIR/ss/version"
	if [ "$mode" = incremental ]; then
		atomic_install_file "$DIR/ss/version" "$KSROOT/ss/version" 644 1 "$KSROOT" "$base/private" || exit 1
	else
		cp -rf "$DIR/ss" "$KSROOT/" || exit 1
	fi
	dbus set "ss_basic_version_local=$version"
	if [ "$outcome" = fail ]; then
		dbus set ss_basic_mode=3
		dbus remove fss_node_2
		echo BROKEN >"$ledger/state.json"
		echo BROKEN >ks/scripts/ss_config.sh
		fss_checkpoint_end 1
	else
		fss_checkpoint_end 0
	fi
}
for mode in incremental full; do
	for version in 3.6.11 3.6.12; do
		old=$(tree)
		script=$(md5sum ks/scripts/ss_config.sh)
		ver=$(cat ks/ss/version)
		install_fixture "$mode" fail "$version"
		[ "$old" = "$(tree)" ] && [ "$script" = "$(md5sum ks/scripts/ss_config.sh)" ] && [ "$ver" = "$(cat ks/ss/version)" ] || exit 1
		foreign
		log "$mode-failed-$version"
		install_fixture "$mode" ok "$version"
		[ "$(cat ks/ss/version)" = "$version" ] && [ "$(dbus get ss_basic_version_local)" = "$version" ] || exit 1
		echo '{"op":"archive-load"}'|journal|jq -e '.appliedRev==7 and .savedRev==8' >/dev/null
		log "$mode-ok-$version"
	done
done
# The actual archive hooks read the pre-default snapshot. Compare changes
# made while the schema-2 host is absent and retain both originals.
install_fixture full ok 3.6.11
dbus set ss_basic_mode=2
cat >"$DIR/bin/node-tool" <<'SH'
#!/bin/sh
if [ "$1" = node2json ];then jq -c '.nodes |map({id,identity,type})' original.json;exit;fi
exec "$(dirname "$0")/../../node-tool" "$@"
SH
chmod 700 "$DIR/bin/node-tool"
cp testlib/ss_shunt_archive.sh testlib/ss_shunt_presets.sh "$DIR/scripts/"
ln -s "$base/configs" "$DIR/configs"
mkdir -p "$DIR/ss/rules_ng2/meta"
cp ks/ss/rules_ng2/meta/presets.json "$DIR/ss/rules_ng2/meta/"
jq_source=jq
exit_install() { exit 91; }
install_before() { . ./before.sh; captured=$archive_status; report=$archive_init; }
install_before
[ "$captured" = existing ]
echo '{"op":"archive-load"}'|journal|jq -e '.appliedRev==7 and .savedRev==8' >/dev/null
install_fixture incremental ok 3.6.12
log independent-reinstall
fss_reset_profiles
[ ! -e "$ledger" ] && [ ! -e configs/fancyss/port_slots.json ]
foreign
log reset
fss_restore_native_backup_v2 "$base/private.json"
purge_fancyss_dbus
cp ks/bin/geotool ./keep-tool
fss_remove_program_assets
[ ! -e ks/scripts/ss_shunt_catalog.sh ] && [ ! -e ks/res/app/shunt-v2.js ] &&
	[ -s ks/res/app/PRIVATE.js ] && [ -s ks/scripts/ss_private.sh ] && [ ! -f db/fss_node_2 ] || exit 1
foreign
log uninstall-owned-only
mkdir -p ks/scripts ks/bin
cp testlib/ss_shunt_presets.sh ks/scripts/
cp keep-tool ks/bin/geotool
fss_restore_native_backup_v2 "$base/private.json"
foreign
log reconstructed

log complete
