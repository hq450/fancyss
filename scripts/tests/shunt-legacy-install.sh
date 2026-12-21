#!/bin/sh
# Exercise the old-package branch of the verified host with an inert
# installer that changes registration, removes a node and damages the ledger.
set -eu
umask 077
repo=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
for test in files registration restart success;do
	d="$t/$test"
	KSROOT="$d/ks"
	mkdir -p "$d/tmp" "$d/db" "$d/locks" "$KSROOT/ss" "$KSROOT/scripts" "$KSROOT/configs/fancyss/shunt-ledger" \
		"$d/pkg/shadowsocks/ss" "$d/pkg/shadowsocks/webs"
	echo 3.6.12 >"$KSROOT/ss/version"
	echo saved >"$KSROOT/configs/fancyss/shunt-ledger/state.json"
	echo 3.6.11 >"$d/pkg/shadowsocks/ss/version"
	echo full >"$d/pkg/shadowsocks/webs/Module_shadowsocks.asp"
	echo mtk >"$d/pkg/shadowsocks/.valid"
	printf 3.6.12 >"$d/db/ss_basic_version_local"
	printf 3.6.12 >"$d/db/softcenter_module_shadowsocks_version"
	printf 1 >"$d/db/ss_basic_enable";printf 1 >"$d/db/ss_basic_status"
	printf node >"$d/db/fss_node_123"
	printf 'echo restart >>"%s/recovered"\n' "$d" >"$KSROOT/ss/ssconfig.sh"
	cat >"$d/pkg/shadowsocks/install.sh" <<EOF
echo 3.6.11 >"$KSROOT/ss/version"
printf 3.6.11 >"$d/db/ss_basic_version_local"
if [ "$test" != success ];then
	echo invalid >"$KSROOT/configs/fancyss/shunt-ledger/state.json"
	rm "$d/db/fss_node_123"
fi
if [ "$test" = files ];then exit 1;fi
if [ "$test" != registration ];then printf 3.6.11 >"$d/db/softcenter_module_shadowsocks_version";fi
if [ "$test" = restart ];then printf 0 >"$d/db/ss_basic_status";fi
exit 0
EOF
	tar -czf "$d/pkg.tgz" -C "$d/pkg" shadowsocks
	sed -e "s|/tmp|$d/tmp|g" -e "s|data=/data|data=$d/data|" "$repo/fancyss/scripts/ss_lifecycle.sh" >"$KSROOT/scripts/ss_lifecycle.sh"
	sed -n '/^install_verified_package() {/,/^}/p' "$repo/fancyss/scripts/ss_update.sh" |
		sed "s|/tmp|$d/tmp|g;s|/var/lock|$d/locks|g;s|/koolshare|$KSROOT|g" >"$d/run"
	. "$d/run"
	get_pkg_meta_from_file(){ cat "$1"; }
	update_log(){ echo "$*" >>"$d/log"; }
	dbus(){
		local k="${2%%=*}" f
		case "$1" in
			list) for f in "$d"/db/"$k"*; do if [ -f "$f" ];then printf '%s=%s\n' "${f##*/}" "$(cat "$f")"; fi; done ;;
			set) printf '%s' "${2#*=}" >"$d/db/$k" ;;
			remove) rm -f "$d/db/$k" ;;
			get) cat "$d/db/$k" ;;
		esac
	}
	rc=0
	install_verified_package "$d/pkg.tgz" 3.6.11 mtk full || rc=$?
	ver=3.6.12
	if [ "$test" = success ];then
		ver=3.6.11
		[ "$rc" = 0 ] && [ ! -e "$d/recovered" ] || exit 1
	else
		[ "$rc" != 0 ] && [ "$(cat "$d/recovered")" = restart ] || exit 1
	fi
	[ "$(cat "$KSROOT/ss/version")" = "$ver" ]
	[ "$(dbus get ss_basic_version_local)" = "$ver" ]
	[ "$(dbus get softcenter_module_shadowsocks_version)" = "$ver" ]
	[ "$(dbus get fss_node_123)" = node ]
	[ "$(dbus get ss_basic_status)" = 1 ]
	[ "$(cat "$KSROOT/configs/fancyss/shunt-ledger/state.json")" = saved ]
	echo "legacy package $test passed"
done
