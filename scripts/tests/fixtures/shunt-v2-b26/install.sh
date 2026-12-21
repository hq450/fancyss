#!/bin/sh
# Called inside a disposable B16 trial only. The two excerpts below are
# extracted from the packaged installer. No service or system DBus writes.
set -eu
umask 077
case "$PWD" in /tmp/fss-trial.*) ;; *) exit 64 ;; esac
base=$PWD
DIR=$base/pkg
jq_source=jq
mkdir -p pkg/bin pkg/scripts pkg/ss/rules_ng2/meta pkg/configs
sed "s|/koolshare/ss/version|$DIR/ss/version|g" ss_shunt_archive.sh >pkg/scripts/ss_shunt_archive.sh
echo '[{"id":"ai","site":["ai"],"ip":[]}]' >pkg/ss/rules_ng2/meta/presets.json
cat >pkg/bin/node-tool <<'EOF'
#!/bin/sh
if [ "$1" = node2json ]; then
	echo '[{"id":"1","type":"4","identity":"main","name":"UNWANTED","server":"UNWANTED"}]'
	exit 0
fi
exec ./node-tool "$@"
EOF
chmod 700 pkg/bin/node-tool
dbus() {
	case "$1" in
	list) awk -v prefix="$2" 'index($0,prefix)==1' mock.db ;;
	get) awk -F= -v k="$2" '$1==k{print $2}' mock.db ;;
	*) exit 81 ;;
	esac
}
echo_date() { echo "$*" >>archive.log; }
exit_install() { exit 72; }
install_before() { . ./before.sh; echo "$archive_status"; }
install_after() { . ./after.sh; }
do_cases() {
: >mock.db
. ./pkg/scripts/ss_shunt_archive.sh
. ./before.sh
[ "$archive_status" = initialized ]
printf '%s\n' 'ss_acl_default_mode=follow' 'ss_acl_default_ports=22,80,443,8080,8443' 'ss_basic_udpall=0' >mock.db
install_after
[ "$(install_before)" = existing ]
# Independent upgrade from legacy DBus. Single-key cleanup happens only
# after capture. Unrelated metadata and credentials must never be retained.
mv pkg/configs pkg/new
mkdir pkg/configs
echo 3.6.11 >pkg/ss/version
cat >mock.db <<'EOF'
ss_basic_mode=7
ss_basic_type=4
ss_basic_shunt_ingress_mode=5
ss_basic_shunt_rules=W10=
ss_basic_shunt_rule_ts=123
ss_acl_default_mode_format=2
ss_acl_default_mode=follow
ss_acl_default_port=22,443
ss_basic_password=UNWANTED
fss_node_current=1
EOF
. ./before.sh
[ "$archive_status" = migrated ]
target=pkg/configs/fancyss/shunt-ledger
jq -e '.data.source.dbus.ss_acl_default_port=="22,443" and .data.source.dbus.ss_basic_shunt_rules=="W10="' "$target"/source-*.json >/dev/null
sed -i -e 's/ss_acl_default_port=/ss_acl_default_ports=/' -e 's/ts=123/ts=456/' mock.db
install_after
[ "$(install_before)" = existing ]
sed -i 's/22,443/8443/' mock.db
[ "$(install_before)" = legacy_changed ]
jq -e '.data.dbus.ss_acl_default_ports=="8443"' "$target"/incoming-*.json >/dev/null
if grep -q UNWANTED "$target"/*.json; then exit 82; fi
echo '{"version":3}' >pkg/configs/fancyss/shunt_profiles.json
r=0
( install_before ) || r=$?
[ "$r" = 72 ] && jq -e '.version==3' pkg/configs/fancyss/shunt_profiles.json >/dev/null || exit 1
echo "installer-ok"

}
do_cases
