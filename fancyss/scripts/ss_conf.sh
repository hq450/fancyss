#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

FSS_BASE_EAGER_NODE_ENV=0
FSS_BASE_SKIP_SHUNT_SOURCE=1
FSS_BASE_SKIP_ACL_INIT=1
source /koolshare/scripts/ss_base.sh
unset FSS_BASE_EAGER_NODE_ENV FSS_BASE_SKIP_SHUNT_SOURCE FSS_BASE_SKIP_ACL_INIT
source /koolshare/scripts/ss_node_common.sh
. /koolshare/scripts/ss_lifecycle.sh
[ -f /koolshare/scripts/ss_subscribe_profile_lib.sh ] && source /koolshare/scripts/ss_subscribe_profile_lib.sh
LOG_FILE=/tmp/upload/ss_log.txt

prepare_download_dir(){
	mkdir -p /tmp/files
	if [ ! -L /koolshare/webs/files ] || [ "$(readlink /koolshare/webs/files 2>/dev/null)" != "/tmp/files" ]; then
		rm -rf /koolshare/webs/files
		ln -snf /tmp/files /koolshare/webs/files
	fi
}

clean_stale_download_lock(){
	local lock_dir="/tmp/$1.lock"
	local pid_file="${lock_dir}/pid"
	local owner_pid=""
	[ -d "${lock_dir}" ] || return 0
	[ -f "${pid_file}" ] && owner_pid=$(cat "${pid_file}" 2>/dev/null)
	if [ -z "${owner_pid}" ] || ! kill -0 "${owner_pid}" 2>/dev/null; then
		rm -rf "${lock_dir}"
	fi
}

export_write_status_marker(){
	local marker_file="$1"
	local status="$2"
	local payload="$3"
	printf '%s|%s\n' "${status}" "${payload}" > "${marker_file}.tmp.$$" &&
		mv -f "${marker_file}.tmp.$$" "${marker_file}"
}

with_download_job_lock(){
	local lock_name="$1"
	shift
	local lock_dir="/tmp/${lock_name}.lock"
	local pid_file="${lock_dir}/pid"
	local owner_pid=""

	while ! mkdir "${lock_dir}" 2>/dev/null
	do
		owner_pid=""
		[ -f "${pid_file}" ] && owner_pid=$(cat "${pid_file}" 2>/dev/null)
		if [ -n "${owner_pid}" ] && ! kill -0 "${owner_pid}" 2>/dev/null; then
			rm -rf "${lock_dir}"
			continue
		fi
		echo_date "检测到相同导出任务已在进行，复用当前导出任务..." >&2
		return 2
	done

	echo "$$" > "${pid_file}"
	[ -n "${LOG_FILE}" ] && true > "${LOG_FILE}"
	"$@"
	local ret=$?
	rm -rf "${lock_dir}"
	return "${ret}"
}

report_export_progress(){
	echo_date "$1" >&2
}

generate_download_file_atomically(){
	local target_file="$1"
	local tmp_file="$2"
	shift 2

	[ -n "${target_file}" ] || return 1
	[ -n "${tmp_file}" ] || return 1

	rm -f "${target_file}" "${tmp_file}"
	if "$@" "${tmp_file}"; then
		mv -f "${tmp_file}" "${target_file}"
	else
		local ret=$?
		rm -f "${tmp_file}" "${target_file}"
		return "${ret}"
	fi
}

generate_legacy_backup_file(){
	local output_file="$1"
	echo_date "开始生成旧版兼容配置..." >&2
	if ! fss_export_legacy_backup "${output_file}" report_export_progress; then
		echo_date "旧版兼容配置生成失败，请检查配置数据后重试。" >&2
		return 1
	fi
	echo_date "旧版兼容配置生成完成，准备下载..." >&2
}

generate_native_backup_file(){
	local output_file="$1"
	echo_date "开始生成新版本JSON配置..." >&2
	echo_date "私有 JSON 含节点凭据、订阅、ACL、高级分流运行版和草稿，请勿公开分享。节点较多时可能耗时较长，请耐心等待。" >&2
	if ! fss_export_native_backup "${output_file}" report_export_progress;then
		echo_date "新版本JSON配置生成失败，请检查配置数据后重试。" >&2
		return 1
	fi
	echo_date "新版本JSON配置生成完成，准备下载..." >&2
}

backup_conf_do(){
	rm -f /tmp/files/fancyss_export_legacy.status /tmp/files/fancyss_export_legacy.status.tmp.*
	if generate_download_file_atomically \
		"/tmp/files/ssconf_backup.sh" \
		"/tmp/files/.ssconf_backup.sh.tmp.$$" \
		generate_legacy_backup_file; then
		export_write_status_marker /tmp/files/fancyss_export_legacy.status "OK" "ssconf_backup.sh"
		return 0
	else
		local ret=$?
		export_write_status_marker /tmp/files/fancyss_export_legacy.status "ERR" "legacy_export_failed"
		return "${ret}"
	fi
}

backup_conf_json_do(){
	rm -f /tmp/files/fancyss_export_json.status /tmp/files/fancyss_export_json.status.tmp.*
	if generate_download_file_atomically \
		"/tmp/files/ssconf_backup_v2.json" \
		"/tmp/files/.ssconf_backup_v2.json.tmp.$$" \
		generate_native_backup_file; then
		export_write_status_marker /tmp/files/fancyss_export_json.status "OK" "ssconf_backup_v2.json"
		return 0
	else
		local ret=$?
		export_write_status_marker /tmp/files/fancyss_export_json.status "ERR" "json_export_failed"
		return "${ret}"
	fi
}

backup_conf(){
	prepare_download_dir
	with_download_job_lock "fancyss_export_legacy" backup_conf_do
}

backup_conf_json(){
	prepare_download_dir
	with_download_job_lock "fancyss_export_json" backup_conf_json_do
}

backup_tar_copy_file(){
	local src="$1"
	local dst="$2"
	[ ! -L "$src" ] || return 1
	[ -f "${src}" ] || return 0
	cp -f "${src}" "${dst}"
}

backup_tar_copy_bin(){
	local bin_name="$1"
	local dst_dir="$2"
	local src="/koolshare/bin/${bin_name}"
	local link_target=""

	if [ -L "${src}" ]; then
		link_target=$(readlink "${src}" 2>/dev/null || true)
		case "${link_target}" in
		/usr/*|/bin/*|/sbin/*)
			echo_date "ℹ️检测到 ${bin_name} 复用本机固件内置程序（${link_target}），已跳过打包以免跨固件缺动态库。"
			return 0
			;;
		/data/"$bin_name") [ ! -L "$link_target" ] || return 1 ;;
		*) return 1 ;;
		esac
	fi
	if [ ! -f "${src}" ]; then
		if [ "${bin_name}" = "haveged" ]; then
			echo_date "ℹ️本机未安装 haveged（系统已有熵源），已跳过。"
		fi
		return 0
	fi
	cp -f "${src}" "${dst_dir}/${bin_name}"
}

backup_tar_generate_manifest(){
	local pkg_dir="$1"
	local out_file="${pkg_dir}/.size_manifest"
	local tmp_list="${pkg_dir}/.manifest_files.$$"
	local tmp_sz="${pkg_dir}/.manifest_sz.$$"
	local tmp_md5="${pkg_dir}/.manifest_md5.$$"
	local rc=0

	(
		cd "${pkg_dir}" || exit 1
		find install.sh uninstall.sh bin scripts webs res ss -type f 2>/dev/null | sed 's|^\./||' | sort > "${tmp_list}"
		if [ ! -s "${tmp_list}" ]; then
			rm -f "${tmp_list}"
			exit 1
		fi
		xargs ls -ln < "${tmp_list}" 2>/dev/null \
			| awk '/^-/ { sz=$5+0; p=$9; for(i=10;i<=NF;i++) p=p" "$i; print p "\t" sz }' > "${tmp_sz}"
		xargs md5sum < "${tmp_list}" 2>/dev/null \
			| awk '{ m=$1; $1=""; sub(/^[ \t]+/, ""); print $0 "\t" m }' > "${tmp_md5}"
		{
			printf '# format=1 lzo=0\n'
			printf '# rel_path\tdst_rel\traw_bytes\tmd5\text4_b\tjffs2_b\tubifs_b\n'
			awk -F '\t' '
				NR==FNR { sz[$1] = $2 + 0; next }
				{
					rel = $1; md5 = $2
					if (rel == "install.sh") dst = "scripts/ss_install.sh"
					else if (rel == "uninstall.sh") dst = "scripts/uninstall_shadowsocks.sh"
					else dst = rel
					raw = (rel in sz) ? sz[rel] : 0
					pages = (raw > 0) ? int((raw + 4095) / 4096) : 0
					ext4_b = pages * 4096
					jffs2_b = 128 + raw + pages * 68
					ubifs_b = 240 + raw + pages * 48
					printf "%s\t%s\t%d\t%s\t%d\t%d\t%d\n", rel, dst, raw, md5, ext4_b, jffs2_b, ubifs_b
				}
			' "${tmp_sz}" "${tmp_md5}"
		} > "${out_file}"
	) || rc=$?
	rm -f "${tmp_list}" "${tmp_sz}" "${tmp_md5}"
	return "${rc}"
}

backup_tar_write_ready_marker(){
	local status="$1"
	local payload="$2"
	export_write_status_marker "/tmp/files/fancyss_pack_ready.txt" "${status}" "${payload}"
}

backup_tar_do(){
	(
	local pkg_name pkg_arch pkg_type pkg_exta pkg_vers _pkg_name pack_ts final_name
	local tmp_avail_kb min_req_kb target_dir
	local _item="" _src="" _base="" _user_post_cnt=0

	prepare_download_dir
	rm -f /tmp/files/fancyss_pack_ready.txt /tmp/files/fancyss_pack_ready.txt.tmp.* \
		/tmp/files/.fancyss_pack_ready /tmp/files/.fancyss_pack_ready.tmp.*
	rm -f /tmp/files/shadowsocks*.tar.gz /tmp/files/fancyss_*.tar.gz

	echo_date "开始打包插件（不含 DBus 节点、密码及个人配置）..."
	pkg_name=$(get_pkg_name)
	pkg_arch=$(get_pkg_arch)
	pkg_type=$(get_pkg_type)
	pkg_exta=$(get_pkg_exta)
	pkg_vers=$(dbus get ss_basic_version_local)
	[ -n "${pkg_vers}" ] || pkg_vers=$(cat /koolshare/ss/version 2>/dev/null | tr -d '\r\n')
	pack_ts=$(date '+%Y%m%d_%H%M%S')
	case "$pkg_name$pkg_arch$pkg_type$pkg_exta$pkg_vers" in *[!A-Za-z0-9_.-]*)
		echo_date "❌插件版本元数据异常，已取消打包。"
		backup_tar_write_ready_marker "ERR" "invalid_pkg_meta"
		return 1
		;;
	esac
	_pkg_name=${pkg_name}_${pkg_arch}_${pkg_type}${pkg_exta}
	if [ -n "${_pkg_name}" ] && [ -n "${pkg_vers}" ]; then
		final_name="${_pkg_name}_${pkg_vers}_${pack_ts}.tar.gz"
	else
		final_name="shadowsocks_${pack_ts}.tar.gz"
	fi

	# 1. Pre-check /tmp free space (need uncompressed stage + compressed archive)
	min_req_kb=61440
	[ "${pkg_type}" = "lite" ] && min_req_kb=46080
	tmp_avail_kb=$(df -k /tmp 2>/dev/null | awk 'NR==2{print $(NF-2)}' | grep -E '^[0-9]+$' || true)
	if [ -n "${tmp_avail_kb}" ] && [ "${tmp_avail_kb}" -lt "${min_req_kb}" ]; then
		echo_date "❌打包取消：/tmp 剩余空间不足（当前约 $((tmp_avail_kb / 1024))MB，至少需要 $((min_req_kb / 1024))MB）。"
		backup_tar_write_ready_marker "ERR" "tmp_space_low"
		return 1
	fi

	umask 077
	for _src in /koolshare/res /koolshare/res/app /koolshare/ss/rules /koolshare/ss/rules_ng2 /koolshare/ss/rules_ng2/dat /koolshare/ss/rules_ng2/meta /koolshare/ss/postscripts; do
		if [ -L "$_src" ]; then
			echo_date "❌检测到目录软链异常（${_src}），已取消打包。"
			backup_tar_write_ready_marker "ERR" "symlink_guard"
			return 1
		fi
	done
	stage_dir=$(fss_private_dir /tmp/fancyss_pack_stage) || {
		echo_date "❌创建私有打包临时目录失败！"
		backup_tar_write_ready_marker "ERR" "mkdir_failed"
		return 1
	}
	trap 'rm -rf "$stage_dir"; rm -f "$tmp_tgz"' EXIT
	target_dir="${stage_dir}/shadowsocks"
	tmp_tgz="/tmp/files/.shadowsocks.tar.gz.tmp.$$"
	if ! mkdir -p "${target_dir}/bin" "${target_dir}/scripts" "${target_dir}/webs" "${target_dir}/res" \
		"${target_dir}/ss/rules" "${target_dir}/ss/postscripts"; then
		echo_date "❌创建打包临时目录失败！"
		rm -rf "${stage_dir}"
		backup_tar_write_ready_marker "ERR" "mkdir_failed"
		return 1
	fi

	echo_date "正在收集插件文件（版本：${_pkg_name} ${pkg_vers}）..."
	# 2. Top-level install/uninstall scripts
	if [ ! -f "/koolshare/scripts/ss_install.sh" ]; then
		echo_date "❌未找到 /koolshare/scripts/ss_install.sh，无法生成有效安装包！"
		rm -rf "${stage_dir}"
		backup_tar_write_ready_marker "ERR" "missing_install_sh"
		return 1
	fi
	backup_tar_copy_file /koolshare/scripts/ss_install.sh "${target_dir}/install.sh" || return 1
	backup_tar_copy_file /koolshare/scripts/uninstall_shadowsocks.sh "${target_dir}/uninstall.sh" || return 1

	# Only package known entry points. A matching prefix proves no ownership.
	for _base in ss_admin.sh ss_admin_fields.sh ss_admin_policy.sh ss_admin_profile.sh \
		ss_admin_views.sh ss_base.sh ss_base_dns.sh ss_chinadns_cache.sh \
		ss_common_util.sh ss_conf.sh ss_config.sh ss_cron.sh \
		ss_dns_cache_common.sh ss_dns_chinadns.sh ss_dns_joint.sh ss_dns_smartdns.sh \
		ss_dns_test.sh ss_failover.sh ss_jq.sh ss_lan_clients.sh \
		ss_lifecycle.sh ss_listeners.sh ss_local_import.sh ss_log.sh \
		ss_node_backup.sh ss_node_common.sh ss_node_defaults.jq \
		ss_node_migrate.sh ss_node_postsave.sh ss_node_subscribe.sh \
		ss_parse_ip_geoip.sh ss_partial_apply.sh ss_pkg_meta.sh ss_posix_cksum.awk \
		ss_proc_status.sh ss_reboot_job.sh ss_rule_update.sh ss_runtime_log.sh ss_shunt_archive.sh \
		ss_shunt_backup.sh ss_shunt_bridge.sh ss_shunt_bridge_host.sh ss_shunt_catalog.sh \
		ss_shunt_dispatch.sh ss_shunt_host.sh ss_shunt_presets.sh ss_shunt_hot_reload.sh ss_shunt_managed.sh ss_shunt_stats.sh \
		ss_shunt_transaction.sh ss_smartdns_cache.sh ss_status.sh ss_status_daemon.sh \
		ss_status_main.sh ss_status_reset.sh ss_subscribe_profile.sh \
		ss_subscribe_profile_lib.sh ss_update.sh ss_update_common.sh ss_wan.sh \
		ss_webtest.sh ss_xray.sh
	do
		backup_tar_copy_file "/koolshare/scripts/$_base" "$target_dir/scripts/" || return 1
	done

	# 4. Binaries (exact full/lite manifest, skipping firmware-builtin symlinks)
	for _item in anytls-zig chinadns-ng curl-fancyss dns_cache_mgr dnsclient geotool \
		ipt2socks jq node-tool obfs-local proc-tool rss-local smartdns sponge status-tool \
		statusctl sub-tool timeout-zig websocketd webtest-tool webtestctl xapi-tool xray
	do
		backup_tar_copy_bin "${_item}" "${target_dir}/bin" || {
			echo_date "❌复制二进制失败：${_item}"
			rm -rf "${stage_dir}"
			backup_tar_write_ready_marker "ERR" "copy_bin_failed"
			return 1
		}
	done
	if [ "${pkg_type}" != "lite" ]; then
		for _item in haveged naive tuic-client; do
			backup_tar_copy_bin "${_item}" "${target_dir}/bin" || {
				echo_date "❌复制 Full 版二进制失败：${_item}"
				rm -rf "${stage_dir}"
				backup_tar_write_ready_marker "ERR" "copy_bin_failed"
				return 1
			}
		done
	fi

	# 5. Web UI & static resources
	backup_tar_copy_file /koolshare/webs/Module_shadowsocks.asp "${target_dir}/webs/" || {
		echo_date "❌复制 Web 页面失败！"
		rm -rf "${stage_dir}"
		backup_tar_write_ready_marker "ERR" "copy_webs_failed"
		return 1
	}
	for _item in icon-shadowsocks.png ss-admin.js ss-shunt-page.js \
		dns_servers.json.js shunt_manifest.json.js flag-emoji.css
	do
		backup_tar_copy_file "/koolshare/res/${_item}" "${target_dir}/res/" || return 1
	done

	# 6. Clean /koolshare/ss assets only (explicitly exclude runtime configs, .installed_sizes & custom postscripts)
	backup_tar_copy_file /koolshare/ss/ssconfig.sh "${target_dir}/ss/" || return 1
	backup_tar_copy_file /koolshare/ss/version "${target_dir}/ss/" || return 1
	backup_tar_copy_file /koolshare/ss/websocket "${target_dir}/ss/" || return 1
	for _item in ss_shunt_dual.sh ss_shunt_engine.sh ss_shunt_helpers.sh ss_shunt_live.sh
	do
		backup_tar_copy_file "/koolshare/ss/$_item" "$target_dir/ss/" || return 1
	done
	mkdir -p "$target_dir/res/app" "$target_dir/ss/rules_ng2/dat" "$target_dir/ss/rules_ng2/meta" || return 1
	for _item in res/app/shunt-v2.js res/app/shunt-v2.css ss/rules_ng2/dat/geosite.dat ss/rules_ng2/dat/geoip.dat \
		ss/rules_ng2/meta/assets.json ss/rules_ng2/meta/presets.json ss/rules_ng2/meta/rule_counts.json
	do
		backup_tar_copy_file "/koolshare/$_item" "$target_dir/$_item" || return 1
	done
	# Editable templates can contain a user's subscription mappings.
	# Copy only the distribution originals, never local modifications.
	for _item in 3d277f4cc1c95c2f1857f195d97e48a0:ss/postscripts/change_my_name.sh cd1c3827a1fe28a6d62d0359c6825733:ss/rules/airport-profile.json 0a3b2f52d4c2e145daf2a4dd5139a8aa:ss/rules/dnsmasq.postconf 68c692be0e78e0599783fe5355031b28:ss/rules/node-tool.conf
	do
		_src="/koolshare/${_item#*:}"
		[ -f "$_src" ] && [ ! -L "$_src" ] || continue
		[ "$(md5sum <"$_src" | cut -d' ' -f1)" = "${_item%%:*}" ] || continue
		backup_tar_copy_file "$_src" "$target_dir/${_item#*:}" || return 1
	done
	for _item in install.sh uninstall.sh webs/Module_shadowsocks.asp scripts/ss_config.sh \
		scripts/ss_shunt_backup.sh scripts/ss_lifecycle.sh scripts/ss_shunt_archive.sh \
		res/ss-shunt-page.js res/app/shunt-v2.js res/app/shunt-v2.css bin/node-tool \
		ss/ssconfig.sh ss/version ss/rules_ng2/dat/geosite.dat ss/rules_ng2/dat/geoip.dat \
		ss/rules_ng2/meta/assets.json ss/rules_ng2/meta/presets.json ss/rules_ng2/meta/rule_counts.json
	do
		[ -s "$target_dir/$_item" ] || {
			echo_date "❌程序资产不完整（缺少 ${_item}），已取消分享包。"
			backup_tar_write_ready_marker "ERR" "asset_incomplete"
			return 1
		}
	done

	# 7. Arch tag & size/md5 manifest for accurate incremental install.sh
	echo "${pkg_arch}" > "${target_dir}/.valid"
	if backup_tar_generate_manifest "${target_dir}"; then
		echo_date "ℹ️已生成安装包校验清单（.size_manifest）。"
	else
		echo_date "❌生成安装清单失败，已取消打包。"
		backup_tar_write_ready_marker "ERR" "manifest_failed"
		return 1
	fi

	# 8. Create archive atomically
	echo_date "正在压缩归档，请稍候..."
	if ! (cd "${stage_dir}" && tar -czv -f "${tmp_tgz}" shadowsocks/); then
		echo_date "❌打包归档失败！请检查 /tmp 剩余空间后重试。"
		rm -rf "${stage_dir}" "${tmp_tgz}"
		backup_tar_write_ready_marker "ERR" "tar_failed"
		return 1
	fi
	rm -rf "${stage_dir}"
	if ! mv -f "${tmp_tgz}" /tmp/files/shadowsocks.tar.gz; then
		echo_date "❌保存安装包失败！"
		rm -f "${tmp_tgz}"
		backup_tar_write_ready_marker "ERR" "mv_failed"
		return 1
	fi

	if [ "${final_name}" != "shadowsocks.tar.gz" ]; then
		ln -sf /tmp/files/shadowsocks.tar.gz "/tmp/files/${final_name}"
	fi
	local pack_token="$$.$(date +%s 2>/dev/null || echo 0)"
	printf '%s\n' "${pack_token}" > /tmp/files/.pack_token 2>/dev/null || true
	(
		trap '' HUP
		sleep 600
		if [ "$(cat /tmp/files/.pack_token 2>/dev/null)" = "${pack_token}" ]; then
			rm -f /tmp/files/shadowsocks.tar.gz /tmp/files/fancyss_*.tar.gz /tmp/files/.pack_token >/dev/null 2>&1
		fi
	) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
	local final_size=""
	final_size=$(ls -lh /tmp/files/shadowsocks.tar.gz 2>/dev/null | awk '{print $5}')
	echo_date "打包文件名：${final_name}（体积：${final_size:-未知}）"
	echo_date "🔒已确认脱敏：打包产物仅含插件程序与基础规则，不含 DBus 节点、密码、订阅链接及运行态配置。"
	echo_date "打包完毕！正在触发浏览器下载..."
	backup_tar_write_ready_marker "OK" "${final_name}"
	return 0
	)
}

backup_tar(){
	prepare_download_dir
	with_download_job_lock "fancyss_pack_plugin" backup_tar_do
	local ret=$?
	if [ "${ret}" != "0" ] && [ "${ret}" != "2" ] && [ ! -f /tmp/files/fancyss_pack_ready.txt ]; then
		backup_tar_write_ready_marker "ERR" "pack_failed"
	fi
	return "${ret}"
}

list_ss_clearable_keys(){
	dbus list ss | fss_owned_settings | cut -d "=" -f 1 | grep -v "version" | grep -v "ssserver_" | grep -v "ssid_" | grep -v "ss_basic_state_china" | grep -v "ss_basic_state_foreign"
}

clear_ss_config_storage(){
	local confs conf_count node_count
	confs=$(list_ss_clearable_keys)
	conf_count=$(printf '%s
' "${confs}" | sed '/^$/d' | awk 'END{print NR + 0}')
	node_count=$(fss_get_node_count)
	[ -z "${node_count}" ] && node_count=0

	echo_date "开始清理科学上网配置..."
	echo_date "检测到可清理配置 ${conf_count} 项，节点 ${node_count} 个。"
	for conf in ${confs}
	do
		dbus remove "${conf}"
	done
	fss_clear_v2_nodes
	fss_reset_profiles || return 1
	echo_date "旧配置清理完成：普通配置 ${conf_count} 项，节点 ${node_count} 个。"
}

remove_now(){
	if ! fss_profile_idle /koolshare/configs/fancyss; then
		fss_profile_recover_offline /koolshare/configs/fancyss || { echo_date "尚有分流事务待恢复（$(fss_profile_pending_markers /koolshare/configs/fancyss)），已取消重置。";return 1; }
	fi
	# 1. 关闭插件
	echo_date "开始清空科学上网配置..."
	echo_date "清空配置前先关闭科学上网..."
	dbus set ss_basic_enable="0"
	sh /koolshare/ss/ssconfig.sh stop 2>&1 | grep -v "Terminated"

	# 2. 清空配置
	clear_ss_config_storage || return 1

	# 清空后立即恢复原生 schema 2 标记，防止后续手工添加节点退化为 schema 1 导致 node-tool 报错
	fss_mark_native_schema2_storage >/dev/null 2>&1 || {
		dbus set fss_data_schema=2
		fss_set_storage_schema_cache 2 >/dev/null 2>&1 || true
		dbus set fss_node_next_id=1
		dbus set fss_data_migrated=1
	}
	
	# 2. 设置默认值
	echo_date "设置一些默认参数..."

	# default values
	eval $(dbus export ss)
	local PKG_TYPE=$(get_pkg_type)

	[ -z "${ss_basic_mode}" ] && dbus set ss_basic_mode=7
	[ -z "${ss_basic_proxy_newb}" ] && dbus set ss_basic_proxy_newb=1
	[ -z "${ss_basic_proxy_ipv6}" ] && dbus set ss_basic_proxy_ipv6=0
	[ -z "${ss_basic_router_proxy}" ] && dbus set ss_basic_router_proxy=1
	[ -z "${ss_basic_dns_hijack}" ] && dbus set ss_basic_dns_hijack=1
	[ -z "${ss_basic_sniff_override}" ] && dbus set ss_basic_sniff_override=1
	[ -z "${ss_basic_udpoff}" ] && dbus set ss_basic_udpoff=0
	[ -z "${ss_basic_udpall}" ] && dbus set ss_basic_udpall=0
	[ -z "${ss_basic_udpgpt}" ] && dbus set ss_basic_udpgpt=1
	[ -z "${ss_basic_nonetcheck}" ] && dbus set ss_basic_nonetcheck=1
	[ -z "${ss_basic_nochnipcheck}" ] && dbus set ss_basic_nochnipcheck=1
	[ -z "${ss_basic_notimecheck}" ] && dbus set ss_basic_notimecheck=1
	[ -z "${ss_basic_nocdnscheck}" ] && dbus set ss_basic_nocdnscheck=1
	[ -z "${ss_basic_nofdnscheck}" ] && dbus set ss_basic_nofdnscheck=1
	dbus remove ss_basic_qrcode >/dev/null 2>&1
	dbus remove ss_basic_dragable >/dev/null 2>&1
	dbus set ss_basic_node_cards=1

	# others
	[ -z "$(dbus get ss_basic_interval)" ] && dbus set ss_basic_interval=2
	dbus remove ss_basic_status_mode >/dev/null 2>&1
	dbus remove ss_basic_tfo >/dev/null 2>&1
	dbus remove ss_basic_shunt_hot_reload >/dev/null 2>&1
	dbus remove ss_basic_dns_serverx >/dev/null 2>&1
	[ -z "$(dbus get ss_basic_furl)" ] && dbus set ss_basic_furl="http://www.google.com/generate_204"
	[ -z "$(dbus get ss_basic_curl)" ] && dbus set ss_basic_curl="http://connectivitycheck.platform.hicloud.com/generate_204"

	# 延迟测试默认开启，所有平台默认显示 web 落地延迟列
	dbus set ss_basic_latency_val=2
	dbus set ss_basic_latency_batch=1
	dbus remove ss_basic_vcore >/dev/null 2>&1
	dbus remove ss_basic_tcore >/dev/null 2>&1

	# 重新初始化空白原生高级分流档案，避免清空配置后刷新页面报“分流档案或接口版本无法核实”
	if [ -f /koolshare/scripts/ss_shunt_archive.sh ]; then
		. /koolshare/scripts/ss_shunt_archive.sh
		fss_archive_init_empty /koolshare/bin/node-tool /koolshare/bin/jq /koolshare/configs || {
			echo_date "⚠️重新初始化高级分流空白档案失败。"
			return 1
		}
	fi

	echo_date "设置完毕"
}

restore_sh(){
	echo_date "检测到科学上网备份文件..."
	echo_date "开始恢复配置..."
	echo_date "兼容SH备份恢复耗时可能较长，请耐心等待..."
	if ! fss_restore_legacy_backup_sh_fast /tmp/upload/ssconf_backup.sh; then
		echo_date "兼容备份无效或无法恢复，已停止导入。"
		return 1
	fi
	dbus set ss_basic_enable="0"
	dbus set ss_basic_version_local=$(cat /koolshare/ss/version) 
	fss_refresh_node_direct_cache >/dev/null 2>&1
	fss_schedule_webtest_cache_warm >/dev/null 2>&1
	echo_date "配置恢复成功！"
}

restore_json(){
	echo_date "检测到科学上网JSON备份文件..."
	echo_date "开始恢复JSON备份..."
	echo_date "JSON备份恢复期间可能耗时较长，请耐心等待..."
	if fss_restore_native_backup_v2 /tmp/upload/ssconf_backup.json; then
		dbus set ss_basic_enable="0"
		dbus set ss_basic_version_local=$(cat /koolshare/ss/version)
		fss_refresh_node_direct_cache >/dev/null 2>&1
		fss_schedule_webtest_cache_warm >/dev/null 2>&1
		echo_date "JSON备份恢复成功！"
	else
		echo_date "JSON备份恢复失败！请检查备份文件格式是否正确。"
		return 1
	fi
}

restore_now(){
	local json_file="/tmp/upload/ssconf_backup.json"
	local sh_file="/tmp/upload/ssconf_backup.sh"
	local latest_file="" restore_rc=0

	if [ -f "${json_file}" ] && [ -f "${sh_file}" ];then
		latest_file=$(ls -1t "${json_file}" "${sh_file}" 2>/dev/null | sed -n '1p')
		if [ "${latest_file}" = "${sh_file}" ];then
			echo_date "同时检测到JSON和兼容SH备份文件，按最新上传的兼容SH备份处理..."
			restore_sh || restore_rc=$?
		else
			echo_date "同时检测到JSON和兼容SH备份文件，按最新上传的JSON备份处理..."
			restore_json || restore_rc=$?
		fi
	elif [ -f "${json_file}" ];then
		restore_json || restore_rc=$?
	elif [ -f "${sh_file}" ];then
		restore_sh || restore_rc=$?
	else
		echo_date "没有检测到可恢复的备份文件！"
		restore_rc=1
	fi
	echo_date "一点点清理工作..."
	rm -rf /tmp/ss_conf_*
	rm -f "${json_file}" "${sh_file}"
	echo_date "完成！"
	return "${restore_rc}"
}

reomve_ping(){
	# schema 1 stores runtime fields as split KVs; schema 2 stores them inside node json.
	fss_clear_all_runtime_fields
}

report_migration_progress(){
	echo_date "$1"
}

migrate_schema2_now(){
	local migrated_profiles=""
	local repaired_sub_nodes=""
	echo_date "检测到旧版节点数据，开始升级到 schema 2 存储..."
	if subprof_migrate_legacy_profiles_if_needed >/tmp/sub_profile_migrate.count 2>/dev/null; then
		migrated_profiles="$(cat /tmp/sub_profile_migrate.count 2>/dev/null)"
		rm -f /tmp/sub_profile_migrate.count >/dev/null 2>&1
	fi
	fss_auto_migrate_if_needed 1 report_migration_progress
	local rc=$?
	case "${rc}" in
	0)
		[ -n "${migrated_profiles}" ] && echo_date "旧版订阅地址已迁移为 ${migrated_profiles} 个独立订阅配置。"
		repaired_sub_nodes="$(fss_repair_legacy_subscribe_source_meta 2>/dev/null)"
		if [ "${repaired_sub_nodes:-0}" -gt 0 ] 2>/dev/null;then
			echo_date "已修复 ${repaired_sub_nodes} 个旧版订阅节点的来源归属。"
		fi
		echo_date "节点数据迁移完成！"
		return 0
		;;
	2)
		if [ "$(fss_detect_storage_schema 2>/dev/null)" != "2" ];then
			fss_mark_native_schema2_storage >/dev/null 2>&1 || dbus set fss_data_schema=2
		fi
		echo_date "当前没有可迁移的旧版节点数据，已确认使用 schema 2 存储。"
		return 0
		;;
	*)
		echo_date "节点数据迁移失败！保留旧版节点结构。"
		return 1
		;;
	esac
}

shunt_stats_now(){
	sh /koolshare/scripts/ss_shunt_stats.sh >/dev/null 2>&1
}

restart_dnsmasq(){
	echo_date "重启dnsmasq..."
	local OLD_PID=$(pidof dnsmasq)
	if [ -n "${OLD_PID}" ];then
		echo_date "当前dnsmasq正常运行中，pid: ${OLD_PID}，准备重启！"
	else
		echo_date "当前dnsmasq未运行，尝试重启！"
	fi
	
	service restart_dnsmasq >/dev/null 2>&1

	local DPID
	local i=50
	until [ -n "${DPID}" ]; do
		i=$(($i - 1))
		DPID=$(pidof dnsmasq)
		if [ "$i" -lt 1 ]; then
			echo_date "dnsmasq重启失败，请检查你的dnsmasq配置！"
		fi
		usleep 250000
	done
	echo_date "dnsmasq重启成功，pid: ${DPID}"
}

download_resv_log(){
	rm -rf /tmp/files
	rm -rf /koolshare/webs/files
	mkdir -p /tmp/files
	ln -sf /tmp/files /koolshare/webs/files
	local FILE_NAME=$(dbus get ss_basic_logname)
	local TIME_NOW=$(date -R +%Y%m%d_%H%M%S)
	cp -rf /tmp/upload/${FILE_NAME}.txt /tmp/files/${FILE_NAME}.txt
}

download_dig_log(){
	rm -rf /tmp/files
	rm -rf /koolshare/webs/files
	mkdir -p /tmp/files
	ln -sf /tmp/files /koolshare/webs/files
	cp -rf /tmp/upload/dns_dig_result.txt /tmp/files/dns_dig_result.txt
	sed -i '/XU6J03M6/d' /tmp/files/dns_dig_result.txt
}

if [ -n "$1" -a -z "$2" ];then
	# run by ws
	act=$1
	ws_flag=1
elif [ -n "$1" -a -n "$2" ];then
	# run by httpd
	act=$2
	ws_flag=0
elif [ -z "$1" -a -z "$2" ];then
	echo_date "缺少运行参数！"
	exit
fi

if [ -z "$1" -a -z "$2" ];then
	prepare
	get_china_status $1
	get_foreign_status $1
	echo "${log1}@@${log2}"
	exit
fi

case $act in
1)
	if [ "${ws_flag}" == "0" ];then
		prepare_download_dir
		clean_stale_download_lock "fancyss_export_legacy"
		if [ ! -d "/tmp/fancyss_export_legacy.lock" ]; then
			rm -f /tmp/files/fancyss_export_legacy.status /tmp/files/ssconf_backup.sh
			true > "${LOG_FILE}"
		fi
		http_response "$1"
		backup_conf >> ${LOG_FILE} 2>&1
		ret=$?
		[ "${ret}" != "2" ] && echo XU6J03M6 >> ${LOG_FILE}
	else
		backup_conf 2>&1 | tee -a ${LOG_FILE}
		ret=$?
		[ "${ret}" != "2" ] && echo XU6J03M6 | tee -a ${LOG_FILE}
	fi
	;;
12)
	if [ "${ws_flag}" == "0" ];then
		prepare_download_dir
		clean_stale_download_lock "fancyss_export_json"
		if [ ! -d "/tmp/fancyss_export_json.lock" ]; then
			rm -f /tmp/files/fancyss_export_json.status /tmp/files/ssconf_backup_v2.json
			true > "${LOG_FILE}"
		fi
		http_response "$1"
		backup_conf_json >> ${LOG_FILE} 2>&1
		ret=$?
		[ "${ret}" != "2" ] && echo XU6J03M6 >> ${LOG_FILE}
	else
		backup_conf_json 2>&1 | tee -a ${LOG_FILE}
		ret=$?
		[ "${ret}" != "2" ] && echo XU6J03M6 | tee -a ${LOG_FILE}
	fi
	;;
2)
	if [ "${ws_flag}" == "0" ];then
		prepare_download_dir
		clean_stale_download_lock "fancyss_pack_plugin"
		if [ ! -d "/tmp/fancyss_pack_plugin.lock" ]; then
			rm -f /tmp/files/fancyss_pack_ready.txt /tmp/files/.fancyss_pack_ready
			true > "${LOG_FILE}"
		fi
		http_response "$1"
		backup_tar >> ${LOG_FILE} 2>&1
		ret=$?
		[ "${ret}" != "2" ] && echo XU6J03M6 >> ${LOG_FILE}
	else
		backup_tar 2>&1 | tee -a ${LOG_FILE}
		ret=$?
		[ "${ret}" != "2" ] && echo XU6J03M6 | tee -a ${LOG_FILE}
	fi
	;;
3)
	true > ${LOG_FILE}
	if [ "${ws_flag}" == "0" ];then
		http_response "$1"
		remove_now >> ${LOG_FILE}
		echo XU6J03M6 >> ${LOG_FILE}
	else
		remove_now | tee -a ${LOG_FILE}
		echo XU6J03M6 | tee -a ${LOG_FILE}
	fi
	;;
4)
	true > ${LOG_FILE}
	if [ "${ws_flag}" == "0" ];then
		http_response "$1"
		restore_now >> ${LOG_FILE}
		echo XU6J03M6 >> ${LOG_FILE}
	else
		restore_now | tee -a ${LOG_FILE}
		echo XU6J03M6 | tee -a ${LOG_FILE}
	fi
	;;
5)
	reomve_ping
	;;
8)
	true > ${LOG_FILE}
	if [ "${ws_flag}" == "0" ];then
		http_response "$1"
		restart_dnsmasq >> ${LOG_FILE}
		echo XU6J03M6 >> ${LOG_FILE}
	else
		restart_dnsmasq | tee -a ${LOG_FILE}
		echo XU6J03M6 | tee -a ${LOG_FILE}
	fi
	;;
10)
	true > ${LOG_FILE}
	download_resv_log
	http_response "$1"
	;;
11)
	true > ${LOG_FILE}
	download_dig_log
	http_response "$1"
	;;
migrate_schema2)
	true > ${LOG_FILE}
	http_response "$1"
	migrate_schema2_now >> ${LOG_FILE} 2>&1
	echo XU6J03M6 >> ${LOG_FILE}
	;;
shunt_stats)
	shunt_stats_now
	http_response "$1"
	;;
esac
