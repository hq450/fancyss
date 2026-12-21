#!/bin/sh
# B30. Snapshot only namespaces owned by fancyss. DBus lists use the first
# '=' separator, including in base64. Never source the resulting file.
# Some ASUS BusyBox builds omit mktemp. mkdir without -p reserves a
# fresh directory atomically even if the same PID was used previously.
fss_private_dir() (
	umask 077
	local i=0 dir
	while [ "$i" -lt 16 ]; do
		dir="$1.$$.${RANDOM:-0}.$i"
		if mkdir "$dir" 2>/dev/null; then printf '%s\n' "$dir"; exit 0; fi
		i=$((i+1))
	done
	exit 1
)

fss_owned_settings() {
	awk -F= '
		$1 ~ /^(ss_(basic|acl|online|failover|wan|subscribe|subprof|sub|close|reboot|wts|webtest|dns|adv|node|nodes|shunt|rule|list|heart|state|state4|base64|import|smartdns|chinadns|version|switch)_|ssconf_basic_|ssr_subscribe_|fss_(node|data|current|failover|reference)_|softcenter_module_shadowsocks_)[a-zA-Z0-9_]+$/ {print}'
}

fss_settings_snapshot() (
	local dir="$1" ns
	: >"$dir.raw" || exit 1
	for ns in ss_ ssconf_basic_ ssr_subscribe_ fss_ softcenter_module_shadowsocks_; do
		dbus list "$ns" >>"$dir.raw" || exit 1
	done
	fss_owned_settings <"$dir.raw" >"$dir.own" &&
		awk -F= 'NF<2 || seen[$1]++ {exit 1}' "$dir.own" &&
		LC_ALL=C sort "$dir.own" >"$dir"
)

# Only write changed keys. Verify the complete affected namespace again,
# including absent keys. Never use an imported key as a shell command.
fss_settings_replace() (
	local dest="$1" dir="$2" pair key
	fss_settings_snapshot "$dir/current" || exit 1
	fss_owned_settings <"$dest" >"$dir/checked" && cmp -s "$dest" "$dir/checked" || exit 1
	awk -F= 'NF<2 || seen[$1]++ {exit 1}' "$dest" || exit 1
	awk -F= 'FILENAME==ARGV[1]{old[$1]=$0;next} !($1 in old)||old[$1]!=$0' "$dir/current" "$dest" >"$dir/sets" &&
		awk -F= 'FILENAME==ARGV[1]{keep[$1]=1;next} !($1 in keep){print $1}' "$dest" "$dir/current" >"$dir/drops" || exit 1
	while IFS= read -r pair; do dbus set "$pair" >/dev/null 2>&1 || exit 1; done <"$dir/sets"
	while IFS= read -r key; do dbus remove "$key" >/dev/null 2>&1 || exit 1; done <"$dir/drops"
	fss_settings_snapshot "$dir/readback" && LC_ALL=C sort "$dest" >"$dir/expected" && cmp -s "$dir/expected" "$dir/readback"
)

fss_profile_files() {
	printf '%s\n' shunt_profiles.json shunt_applied.json port_slots.json shunt-ledger
}

fss_profile_idle() {
	local dir="$1/shunt-ledger" f
	[ ! -L "$1" ] && [ ! -L "$dir" ] || return 1
	for f in txn.json catalog.pending archive.next; do
		[ ! -e "$dir/$f" ] && [ ! -L "$dir/$f" ] || return 1
	done
}

fss_reset_profiles() (
	local base="${KSROOT:-/koolshare}/configs/fancyss" item
	fss_profile_idle "$base" || exit 1
	for item in $(fss_profile_files); do rm -rf "$base/$item" || exit 1; done
	rm -f "${KSROOT:-/koolshare}/configs/fanyss/fancyss_kv.json" /var/run/fancyss-profile/catalog.event /var/run/fancyss-profile/catalog.processing
)

fss_free_kb() {
	df -Pk "$1" 2>/dev/null | awk 'NR==2 && $(NF-2)~/^[0-9]+$/ {print $(NF-2);ok=1}END{exit !ok}'
}

# Back up each installation destination once, including symlinks, the old
# ledger and registration. Keep the rollback data outside the package tree.
fss_checkpoint_paths() (
	local root="${KSROOT:-/koolshare}" data=/data f rel name
	for name in $(fss_profile_files); do echo "$root/configs/fancyss/$name"; done
	echo "$root/configs/fanyss/fancyss_kv.json"
	echo "$root/ss"
	for f in "$root"/init.d/*shadowsocks.sh "$root"/scripts/ss_install.sh "$root"/scripts/uninstall_shadowsocks.sh "$root"/webs/Module_shadowsocks.asp; do
		echo "$f"
	done
	for f in "$DIR"/scripts/ss_* "$DIR"/webs/* "$DIR"/res/* "$DIR"/res/app/* "$DIR"/bin/*; do
		[ -f "$f" ] || continue
		rel=${f#"$DIR"/}
		echo "$root/$rel"
		case "$rel" in bin/*) echo "$data/${rel#bin/}" ;; esac
	done
	for name in naive tuic-client haveged; do echo "$root/bin/$name"; echo "$data/$name"; done
)

# Manual installation drops the version before exec, even on preflight
# rejection. Recover only a verified previous installation after a failure.
fss_recover_center() {
	local version current
	case "$(dbus get softcenter_module_shadowsocks_install 2>/dev/null)" in 1|4) ;; *) return 0 ;; esac
	version=$(cat "${KSROOT:-/koolshare}/ss/version" 2>/dev/null) || return 0
	printf '%s\n' "$version" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+$' &&
		[ "$(dbus get ss_basic_version_local)" = "$version" ] || return 0
	current=$(dbus get softcenter_module_shadowsocks_version 2>/dev/null || :)
	if [ -z "$current" ]; then
		dbus set "softcenter_module_shadowsocks_version=$version" &&
			current=$(dbus get softcenter_module_shadowsocks_version)
	fi
	[ "$current" != "$version" ] || fss_restored_install=1
}

fss_checkpoint_begin() {
	local base p n=0 need free
	[ -z "${fss_checkpoint:-}" ] || return 1
	fss_profile_idle "${KSROOT:-/koolshare}/configs/fancyss" || return 1
	base=$(fss_private_dir /tmp/fss-rollback) || return 1
	(
		umask 077
		fss_settings_snapshot "$base/db" && fss_checkpoint_paths >"$base/paths" &&
			LC_ALL=C sort -u "$base/paths" >"$base/list" || exit 1
		# Check tmpfs before copying the previous package.
		free=$(fss_free_kb "$base") || exit 1
		need=$(while IFS= read -r p; do
			if [ -e "$p" ] || [ -L "$p" ]; then du -sk "$p"; fi
		done <"$base/list" | awk '{kb+=$1}END{print kb+2048}') || exit 1
		[ "$free" -gt "$need" ] || exit 1
		while IFS= read -r p; do
			n=$((n+1))
			if [ -e "$p" ] || [ -L "$p" ]; then
				cp -a "$p" "$base/$n" || exit 1
			fi
		done <"$base/list"
		[ "$(fss_free_kb "$base")" -gt 1024 ]
	) || { rm -rf "$base"; return 1; }
	fss_checkpoint="$base"
}

fss_checkpoint_end() {
	local state="$1" base="${fss_checkpoint:-}" p n=0 rc=0
	[ -n "$base" ] || return 0
	fss_checkpoint=""
	if [ "$state" != 0 ]; then
		# Only the candidate knows how to detach its own chains and workers.
		# Do this while its journal, executables and ownership proofs still exist.
		if [ "${fss_activating:-0}" = 1 ] &&
			! sh "${KSROOT:-/koolshare}/ss/ssconfig.sh" stop 5>&-; then
			echo_date "新服务未能安全停止，保留现场和本机私有恢复目录 $base，请勿分享。"
			return 1
		fi
		while IFS= read -r p; do
			n=$((n+1))
			if [ -L "$base/$n" ] || [ -e "$base/$n" ]; then
				if [ -f "$p" ] && [ ! -L "$p" ] && [ ! -L "$base/$n" ] && cmp -s "$p" "$base/$n"; then continue; fi
				mkdir -p "${p%/*}" && rm -rf "$p" && cp -a "$base/$n" "$p" || rc=1
			elif [ -e "$p" ] || [ -L "$p" ]; then
				rm -rf "$p" || rc=1
			fi
		done <"$base/list"
		fss_settings_replace "$base/db" "$base" || rc=1
		if [ "$rc" = 0 ] && [ "${fss_stopped:-0}" = 1 ] && grep -qx ss_basic_enable=1 "$base/db"; then
			sh "${KSROOT:-/koolshare}/ss/ssconfig.sh" restart 5>&- >/dev/null 2>&1 &&
				[ "$(dbus get ss_basic_status)" = 1 ] || rc=1
		fi
		if [ "$rc" != 0 ]; then
			echo_date "自动恢复不完整，已保留本机私有恢复目录 $base，请勿分享。"
			return 1
		fi
		fss_recover_center
		echo_date "安装未完成，已恢复安装前的配置和文件。"
	fi
	rm -rf "$base"
}

fss_remove_program_assets() {
	local item
	for item in ss_admin.sh ss_admin_fields.sh ss_admin_policy.sh ss_admin_profile.sh \
		ss_admin_views.sh ss_base.sh ss_base_dns.sh ss_chinadns_cache.sh \
		ss_common_util.sh ss_conf.sh ss_config.sh ss_cron.sh \
		ss_dns_cache_common.sh ss_dns_chinadns.sh ss_dns_joint.sh ss_dns_smartdns.sh \
		ss_dns_test.sh ss_failover.sh ss_iptables.sh ss_jq.sh \
		ss_lifecycle.sh ss_listeners.sh ss_local_import.sh ss_log.sh \
		ss_node_backup.sh ss_node_cache.sh ss_node_common.sh ss_node_defaults.jq \
		ss_node_migrate.sh ss_node_postsave.sh ss_node_shunt.sh ss_node_subscribe.sh \
		ss_parse_ip_geoip.sh ss_partial_apply.sh ss_pkg_meta.sh ss_posix_cksum.awk \
		ss_proc_status.sh ss_reboot_job.sh ss_rule_update.sh ss_shunt_archive.sh \
		ss_shunt_backup.sh ss_shunt_bridge.sh ss_shunt_bridge_host.sh ss_shunt_catalog.sh \
		ss_shunt_dispatch.sh ss_shunt_host.sh ss_shunt_presets.sh ss_shunt_hot_reload.sh ss_shunt_managed.sh ss_shunt_stats.sh \
		ss_shunt_transaction.sh ss_smartdns_cache.sh ss_status.sh ss_status_daemon.sh \
		ss_status_main.sh ss_status_reset.sh ss_status_ws.sh ss_subscribe_profile.sh \
		ss_subscribe_profile_lib.sh ss_update.sh ss_update_common.sh ss_wan.sh \
		ss_webtest.sh ss_xray.sh ss_install.sh uninstall_shadowsocks.sh
	do
		rm -f "/koolshare/scripts/$item" || return 1
	done
	rm -f /koolshare/res/ss-shunt-page.js /koolshare/res/app/shunt-v2.js /koolshare/res/app/shunt-v2.css
}
