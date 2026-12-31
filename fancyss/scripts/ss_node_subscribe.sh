#!/bin/sh

# fancyss subscribe script for asuswrt/merlin based router with software center
. /koolshare/scripts/ss_admin_policy.sh
case "$1" in
fancyss) [ "$#" = 2 ] && [ "$2" = 3 ] || exit 1 ;;
0|1|2|3|4|5)
	if [ "${FSS_ADMIN_RPC:-0}" = 1 ]; then
		(shift; fss_admin_control_allowed subscribe "$@") || { fss_admin_reject_rpc "$1"; exit 1; }
	else
		fss_admin_control_allowed subscribe "$@" || exit 1
	fi ;;
*)
	fss_admin_uint "$1" || exit 1
	(shift; fss_admin_control_allowed subscribe "$@") || { fss_admin_reject_rpc "$1"; exit 1; } ;;
esac

source /koolshare/scripts/base.sh
. /koolshare/scripts/ss_common_util.sh
. /koolshare/scripts/ss_listeners.sh
source /koolshare/scripts/ss_node_common.sh
[ -f /koolshare/scripts/ss_subscribe_profile_lib.sh ] && source /koolshare/scripts/ss_subscribe_profile_lib.sh
NEW_PATH=$(printf '%s\n' "$PATH" | awk -F: '{out=""; for(i=1;i<=NF;i++){if($i!="" && $i !~ /opt|mmc/ && !a[$i]++){out=(out==""?$i:out":"$i)}} print out}')
export PATH=${NEW_PATH}
LC_ALL=C
LANG=C
LOCK_FILE=/var/lock/node_subscribe.lock
LOG_FILE=/tmp/upload/ss_subscribe_log.txt
mkdir -p /tmp/upload >/dev/null 2>&1
DIR="/tmp/fancyss_subs"
LOCAL_NODES_SPL="$DIR/ss_nodes_spl.txt"
LOCAL_NODES_BAK="$DIR/ss_nodes_bak.txt"
LOCAL_SPLIT_META="$DIR/local_split_meta.tsv"
ACTIVE_SOURCE_TAGS="$DIR/active_source_tags.txt"
SUB_CHANGED_SOURCE_TAGS_FILE="$DIR/changed_source_tags.txt"
SUB_REMOVED_SOURCE_TAGS_FILE="$DIR/removed_source_tags.txt"
SCHEMA2_EXPORT_JSONL="$DIR/schema2_nodes_export.txt"
SCHEMA2_BEFORE_EXPORT_JSONL="$DIR/schema2_nodes_before_rewrite.txt"
SUB_RAW_CACHE_DIR="/koolshare/configs/fancyss/subscribe_cache/raw"
SUB_PARSED_CACHE_DIR="/koolshare/configs/fancyss/subscribe_cache/parsed"
# 订阅缓存的 raw / parsed / meta 都放在持久化目录。
# 每次调整 meta 结构或订阅解析语义（如 #33980 XHTTP 独立下行继承、安全选项优先级）时，递增 schema 即可触发重建。
SUB_PARSED_CACHE_META_SCHEMA="11"
SUB_STORAGE_SCHEMA=""
SUB_SCHEMA2_NATIVE_INITIALIZED=0
NODES_SEQ=""
NODE_INDEX=""
SEQ_NU="0"
SUB_MODE=$(dbus get ssr_subscribe_mode)
[ -z "${SUB_MODE}" ] && SUB_MODE=7
HY2_UP_SPEED=$(dbus get ss_basic_hy2_up_speed)
HY2_DL_SPEED=$(dbus get ss_basic_hy2_dl_speed)
HY2_TFO_SWITCH=$(dbus get ss_basic_hy2_tfo_switch)
HY2_CG_OPT=$(dbus get ss_basic_hy2_cg_opt)
CURR_NODE=""
FAILOVER_NODE=""
CURR_NODE_NAME=""
CURR_NODE_TYPE=""
CURR_NODE_SERVER=""
CURR_NODE_PORT=""
CURR_NODE_IDENTITY=""
FAILOVER_NODE_NAME=""
FAILOVER_NODE_TYPE=""
FAILOVER_NODE_SERVER=""
FAILOVER_NODE_PORT=""
FAILOVER_NODE_IDENTITY=""
SUB_REWRITE_ALL=0
SUB_FAST_APPEND=0
SUB_FAST_APPEND_USED=0
SUB_FAST_APPEND_REUSE=1
SUB_LOCAL_CHANGED=0
SUB_HAS_FAILURE=0
SUB_BY_PROXY=$(dbus get ss_basic_online_links_proxy)
SUB_AI=$(dbus get ss_basic_sub_ai)
SUB_FORCE_SECURE=0
SUB_TOOL_NODE_LOG=$(dbus get ss_basic_sub_node_log)
SUB_KEEP_INFO_NODE=$(dbus get ss_basic_sub_keep_info_node)
[ -z "${SUB_BY_PROXY}" ] && SUB_BY_PROXY=0
[ -n "${SUB_TOOL_NODE_LOG}" ] || SUB_TOOL_NODE_LOG=0
[ -n "${SUB_KEEP_INFO_NODE}" ] || SUB_KEEP_INFO_NODE=0
KEY_WORDS_1_RAW=$(dbus get ss_basic_exclude | sed 's/,$//g')
KEY_WORDS_2_RAW=$(dbus get ss_basic_include | sed 's/,$//g')
SUB_ONLINE_URLS=""
SUB_ONLINE_URLS_READY=0
SUB_VERBOSE_NODE_LOG=1
LOCAL_SPLIT_META_VALID=0
alias urldecode='sed "s@+@ @g;s@%@\\\\x@g" | xargs -0 printf "%b"'
SUB_WEBTEST_WARM_LOG="/tmp/upload/ss_webtest_cache.log"
SUB_SOURCE_URL_HASH=""
SUB_AIRPORT_IDENTITY=""
SUB_SOURCE_SCOPE=""
SUB_PAYLOAD_KIND=""
SUB_DOWNLOAD_FILENAME=""
NODE_TOOL_CONF_FILE="/koolshare/ss/rules/node-tool.conf"
SUB_TOOL_DIFF_FILE_CURRENT=""
SUB_TOOL_PARSE_SUMMARY_FILE_CURRENT=""
SUB_TOOL_NODE_LOG_FILE_CURRENT=""
SUB_NODE_TOOL_REFS_FILE_CURRENT=""
SUB_VALIDATE_FAST_APPEND="0"
SUB_NODE_TOOL_PLAN_FILE_CURRENT=""
SUB_REFERENCE_RESOLVED_IDENTITY=""
SUB_AIRPORT_SPECIAL_CHANGED=0
SUB_ACTIVE_PROFILE_ID=""
SUB_ACTIVE_PROFILE_NAME=""
SUB_ACTIVE_UA_MODE=""
SUB_ACTIVE_UA_PRESET=""
SUB_ACTIVE_UA_CUSTOM=""
SUB_LAST_ONLINE_GROUP=""
SUB_LAST_URL_HASH=""
SUB_LAST_DOWNLOAD_TOOL=""
SUB_LAST_DOWNLOAD_PATH=""
SUB_LAST_DOWNLOAD_MODE=""
SUB_LAST_DOWNLOAD_UA=""
SUB_LAST_DOWNLOAD_ERROR=""
SUB_SINGLE_PROFILE_SYNC=0

sub_init_storage_schema(){
	local schema=""
	local legacy_count="0"

	schema=$(dbus get fss_data_schema)
	if [ "${schema}" = "2" ];then
		fss_clear_legacy_nodes >/dev/null 2>&1 || true
		SUB_STORAGE_SCHEMA="2"
		return 0
	fi

	legacy_count=$(fss_legacy_node_count 2>/dev/null | sed -n '1p')
	[ -n "${legacy_count}" ] || legacy_count=0
	if [ "${legacy_count}" = "0" ];then
		fss_mark_native_schema2_storage >/dev/null 2>&1 || {
			dbus set fss_data_schema=2
			fss_set_storage_schema_cache 2 >/dev/null 2>&1 || true
			[ -n "$(dbus get fss_node_next_id)" ] || dbus set fss_node_next_id=1
			dbus remove fss_data_migration_notice
			dbus remove fss_data_migration_time
			dbus remove fss_data_legacy_snapshot
			dbus remove fss_data_migrating
		}
		SUB_STORAGE_SCHEMA="2"
		SUB_SCHEMA2_NATIVE_INITIALIZED=1
		return 0
	fi

	if type fss_auto_migrate_if_needed >/dev/null 2>&1;then
		fss_auto_migrate_if_needed 1 echo_date || true
		schema=$(dbus get fss_data_schema)
		if [ "${schema}" = "2" ];then
			SUB_STORAGE_SCHEMA="2"
			return 0
		fi
	fi
	echo_date "⚠️检测到旧版 Schema 1 节点数据且未能自动迁移至 Schema 2，请先重新安装 fancyss 插件完成迁移后再执行订阅或导入！"
	return 1
}

sub_require_storage_schema(){
	local _rc=0
	sub_init_storage_schema >> "$LOG_FILE" 2>&1 || _rc=$?
	if [ "${_rc}" != "0" ];then
		if [ "${WEB_ACTION}" != "1" ];then
			cat "$LOG_FILE"
		fi
		echo XU6J03M6 | tee -a "$LOG_FILE"
		unset_lock
		exit 1
	fi
}

sub_now_epoch(){
	date +%s 2>/dev/null || echo 0
}

sub_elapsed_text(){
	local start="$1"
	local end=""
	end=$(sub_now_epoch)
	if [ -n "${start}" ] && [ -n "${end}" ] && [ "${start}" -gt "0" ] 2>/dev/null && [ "${end}" -ge "${start}" ] 2>/dev/null;then
		echo "$((end - start))s"
	else
		echo "未知"
	fi
}

sub_schedule_background_sync(){
	echo_date "💾节点数据已提交，后台同步磁盘缓存，不阻塞订阅窗口..."
	( sync >/dev/null 2>&1 ) &
}

sub_refresh_runtime_caches_async(){
	echo_date "⚙️节点运行缓存已失效，后台刷新直连域名/测速缓存；慢速设备可能需要几十秒，但不影响本次订阅完成。"
	(
		fss_refresh_node_direct_cache >/dev/null 2>&1
		fss_schedule_webtest_cache_warm "" "${SUB_WEBTEST_WARM_LOG}" >/dev/null 2>&1
	) &
}


# 20230701: unset inherited hotplug/environment variables that may interfere with execution.
unset usb2jffs_time_hour
unset usb2jffs_week
unset usb2jffs_title
unset usb2jffs_day
unset usb2jffs_rsync
unset usb2jffs_sync
unset usb2jffs_inter_day
unset usb2jffs_inter_pre
unset usb2jffs_version
unset usb2jffs_mount_path
unset usb2jffs_inter_hour
unset usb2jffs_time_min
unset usb2jffs_inter_min
unset usb2jffs_backupfile_name
unset usb2jffs_backup_file
unset usb2jffs_mtd_jffs
unset usb2jffs_warn_2
unset ACTION
unset DEVICENAME
unset DEVNAME
unset DEVPATH
unset DEVTYPE
unset INTERFACE
unset PRODUCT
unset USBPORT
unset SUBSYSTEM
unset SEQNUM
unset MAJOR
unset MINOR
unset PERP_SVPID
unset SHLVL
unset TERM
unset PERP_BASE
unset HOME
unset PWD

sub_list_node_ids(){
	printf '%s\n' "$(dbus get fss_node_order)" | tr ',' '\n' | sed '/^$/d'
}

sub_get_online_urls(){
	if [ "${SUB_ONLINE_URLS_READY}" = "1" ];then
		printf '%s\n' "${SUB_ONLINE_URLS}" | sed '/^$/d'
		return 0
	fi
	SUB_ONLINE_URLS=$(
		fss_b64_decode "$(dbus get ss_online_links 2>/dev/null)" 2>/dev/null \
			| sed '/^$/d' \
			| sed '/^#/d' \
			| sed 's/^[[:space:]]//g' \
			| sed 's/[[:space:]]$//g' \
			| grep -E "^http" \
			| sed 's/[[:space:]]/%20/g'
	)
	SUB_ONLINE_URLS_READY=1
	printf '%s\n' "${SUB_ONLINE_URLS}" | sed '/^$/d'
}

sub_reset_active_profile_context() {
	SUB_ACTIVE_PROFILE_ID=""
	SUB_ACTIVE_PROFILE_NAME=""
	SUB_ACTIVE_UA_MODE=""
	SUB_ACTIVE_UA_PRESET=""
	SUB_ACTIVE_UA_CUSTOM=""
	SUB_BY_PROXY=$(dbus get ss_basic_online_links_proxy)
	SUB_AI=$(dbus get ss_basic_sub_ai)
	SUB_FORCE_SECURE=0
	SUB_TOOL_NODE_LOG=$(dbus get ss_basic_sub_node_log)
	SUB_KEEP_INFO_NODE=$(dbus get ss_basic_sub_keep_info_node)
	[ -z "${SUB_BY_PROXY}" ] && SUB_BY_PROXY=0
	[ -n "${SUB_TOOL_NODE_LOG}" ] || SUB_TOOL_NODE_LOG=0
	[ -n "${SUB_KEEP_INFO_NODE}" ] || SUB_KEEP_INFO_NODE=0
	SUB_MODE=$(dbus get ssr_subscribe_mode)
	[ -z "${SUB_MODE}" ] && SUB_MODE=7
	HY2_UP_SPEED=$(dbus get ss_basic_hy2_up_speed)
	HY2_DL_SPEED=$(dbus get ss_basic_hy2_dl_speed)
	HY2_TFO_SWITCH=$(dbus get ss_basic_hy2_tfo_switch)
	HY2_CG_OPT=$(dbus get ss_basic_hy2_cg_opt)
	KEY_WORDS_1_RAW=$(dbus get ss_basic_exclude | sed 's/,$//g')
	KEY_WORDS_2_RAW=$(dbus get ss_basic_include | sed 's/,$//g')
}

sub_apply_active_profile_context() {
	local profile_id="$1"
	local profile_name="$2"
	local subscribe_mode="$3"
	local download_policy="$4"
	local ua_mode="$5"
	local ua_preset="$6"
	local ua_custom="$7"
	local exclude_raw="$8"
	local include_raw="$9"
	shift 9
	local allow_insecure="$1"
	local node_log="$2"
	local keep_info_node="$3"
	local hy2_up="$4"
	local hy2_dl="$5"
	local hy2_tfo_switch="$6"
	local hy2_cg_opt="$7"
	local force_secure="$8"

	SUB_ACTIVE_PROFILE_ID="${profile_id}"
	SUB_ACTIVE_PROFILE_NAME="${profile_name}"
	SUB_MODE="${subscribe_mode}"
	[ -n "${SUB_MODE}" ] || SUB_MODE=7
	case "${download_policy}" in
	proxy)
		SUB_BY_PROXY=1
		;;
	direct)
		SUB_BY_PROXY=2
		;;
	*)
		SUB_BY_PROXY=0
		;;
	esac
	SUB_ACTIVE_UA_MODE="${ua_mode}"
	SUB_ACTIVE_UA_PRESET="${ua_preset}"
	SUB_ACTIVE_UA_CUSTOM="${ua_custom}"
	[ "${force_secure}" = "true" ] && SUB_FORCE_SECURE=1 || SUB_FORCE_SECURE=0
	if [ "${SUB_FORCE_SECURE}" = "1" ]; then
		SUB_AI=0
	else
		[ "${allow_insecure}" = "true" ] && SUB_AI=1 || SUB_AI=0
	fi
	[ "${node_log}" = "true" ] && SUB_TOOL_NODE_LOG=1 || SUB_TOOL_NODE_LOG=0
	[ "${keep_info_node}" = "true" ] && SUB_KEEP_INFO_NODE=1 || SUB_KEEP_INFO_NODE=0
	KEY_WORDS_1_RAW="$(printf '%s' "${exclude_raw}" | sed 's/,$//g')"
	KEY_WORDS_2_RAW="$(printf '%s' "${include_raw}" | sed 's/,$//g')"
	HY2_UP_SPEED="${hy2_up}"
	HY2_DL_SPEED="${hy2_dl}"
	HY2_TFO_SWITCH="${hy2_tfo_switch}"
	[ -n "${HY2_TFO_SWITCH}" ] || HY2_TFO_SWITCH=2
	HY2_CG_OPT="${hy2_cg_opt}"
	[ -n "${HY2_CG_OPT}" ] || HY2_CG_OPT="bbr"
}

# Keep the historical on-disk filename and source suffix, including the trailing LF.
sub_url_cache_hash(){
	printf '%s\n' "$1" | md5sum | awk '{print $1}'
}

sub_collect_active_link_hashes_from_profiles_file() {
	local output_file="$1"
	local profiles_file="$2"
	local profile_url=""

	[ -n "${output_file}" ] || return 1
	[ -f "${profiles_file}" ] || return 1
	: > "${output_file}"
	while IFS='	' read -r _profile_id _profile_name profile_url _
	do
		[ -n "${profile_url}" ] || continue
		sub_url_cache_hash "${profile_url}" >> "${output_file}"
	done < "${profiles_file}"
}

sub_requested_profile() {
	if [ "${SUB_RPC_PROFILE_EXPLICIT:-0}" = 1 ] || [ -n "${SUB_SELECTED_PROFILE_ID:-}" ]; then
		printf '%s' "${SUB_SELECTED_PROFILE_ID:-}"
	else
		dbus get "${SUB_PROFILE_TMP_SYNC_ID_KEY}"
	fi
}

sub_prepare_enabled_profiles_file() {
	local output_file="$1"
	local selected_id="$(sub_requested_profile)"
	local tmp_file=""

	[ -n "${output_file}" ] || return 1
	if type subprof_collect_enabled_profiles_exec_tsv >/dev/null 2>&1; then
		subprof_collect_enabled_profiles_exec_tsv "${output_file}" >/dev/null 2>&1 || return 1
	else
		subprof_collect_enabled_profiles_tsv "${output_file}" >/dev/null 2>&1 || return 1
	fi
	if [ -n "${selected_id}" ]; then
		tmp_file="${output_file}.tmp.$$"
		awk -F '\t' -v selected_id="${selected_id}" '$1 == selected_id {print}' "${output_file}" > "${tmp_file}" 2>/dev/null || true
		mv -f "${tmp_file}" "${output_file}"
	fi
	[ -s "${output_file}" ]
}

sub_reset_download_trace() {
	SUB_LAST_DOWNLOAD_TOOL=""
	SUB_LAST_DOWNLOAD_PATH=""
	SUB_LAST_DOWNLOAD_MODE=""
	SUB_LAST_DOWNLOAD_UA=""
	SUB_LAST_DOWNLOAD_ERROR=""
}

sub_get_source_domain_from_url(){
	local sub_url="$1"
	[ -n "${sub_url}" ] || return 1
	sub_url=$(echo "${sub_url}" | sed 's/%20/ /g')
	get_domain_name "${sub_url}"
}

sub_get_source_tag_from_domain(){
	local domain_name="$1"
	[ -n "${domain_name}" ] || return 1
	printf '%s' "${domain_name}" | md5sum | awk '{print substr($1, 1, 4)}'
}

sub_get_source_alias_tag(){
	local source_tag="$1"
	local alias_tag=""
	[ -n "${source_tag}" ] || return 1
	alias_tag=$(dbus get ss_online_hash_${source_tag})
	if [ -n "${alias_tag}" ];then
		echo "${alias_tag}"
	else
		echo "${source_tag}"
	fi
}

sub_get_source_tag_from_url(){
	local domain_name
	domain_name=$(sub_get_source_domain_from_url "$1")
	[ -n "${domain_name}" ] || return 1
	sub_get_source_alias_tag "$(sub_get_source_tag_from_domain "${domain_name}")"
}

sub_build_airport_identity(){
	local label="$1"
	local fallback="$2"
	fss_identity_slugify "${label}" "${fallback}"
}

sub_build_source_scope(){
	local airport_identity="$1"
	local short_url_hash="$2"
	local profile_id="${3:-${SUB_ACTIVE_PROFILE_ID}}"
	local scope=""
	if [ -n "${profile_id}" ];then
		scope="profile_${profile_id}"
	else
		scope="${airport_identity}"
		[ -n "${short_url_hash}" ] && scope="${scope}_${short_url_hash}"
	fi
	printf '%s' "${scope}"
}

sub_rewrite_identity_fields_for_file(){
	local file_path="$1"
	local airport_label="$2"
	local source_tag="$3"
	local short_url_hash="$4"
	local source_type="$5"
	local airport_identity=""
	local source_scope=""
	local tmp_file=""

	[ -f "${file_path}" ] || return 1
	[ -n "${source_type}" ] || source_type="subscribe"
	if [ "${source_type}" = "subscribe" ];then
		airport_identity=$(sub_build_airport_identity "${airport_label}" "${source_tag}")
		source_scope=$(sub_build_source_scope "${airport_identity}" "${short_url_hash}" "${SUB_ACTIVE_PROFILE_ID}")
	else
		airport_identity="local"
		source_scope="local"
		short_url_hash=""
	fi
	if sub_file_has_identity_fields "${file_path}" && sub_file_identity_scope_matches "${file_path}" "${airport_identity}" "${source_scope}" "${short_url_hash}";then
		return 0
	fi
	tmp_file="${file_path}.identity.$$"
	fss_enrich_node_identity_file "${file_path}" "${tmp_file}" "${airport_identity}" "${source_scope}" "${short_url_hash}" "${source_type}" "${SUB_ACTIVE_PROFILE_ID}" || {
		rm -f "${tmp_file}"
		return 1
	}
	mv -f "${tmp_file}" "${file_path}"
	return 0
}

sub_get_legacy_tag_from_url(){
	local sub_url="$1"
	[ -n "${sub_url}" ] || return 1
	sub_url=$(echo "${sub_url}" | sed 's/%20/ /g')
	printf '%s' "${sub_url}" | md5sum | awk '{print substr($1, 1, 4)}'
}

sub_reset_schema2_cache(){
	rm -f "${SCHEMA2_EXPORT_JSONL}" "${SCHEMA2_BEFORE_EXPORT_JSONL}"
}

sub_mark_active_source_tag(){
	local source_tag="$1"
	[ -n "${source_tag}" ] || return 1
	mkdir -p "${DIR}" >/dev/null 2>&1
	touch "${ACTIVE_SOURCE_TAGS}"
	grep -Fxq "${source_tag}" "${ACTIVE_SOURCE_TAGS}" 2>/dev/null || echo "${source_tag}" >> "${ACTIVE_SOURCE_TAGS}"
}

sub_mark_changed_source_tag(){
	local source_tag="$1"
	[ -n "${source_tag}" ] || return 1
	[ "${source_tag}" = "user" ] && return 0
	mkdir -p "${DIR}" >/dev/null 2>&1
	touch "${SUB_CHANGED_SOURCE_TAGS_FILE}"
	grep -Fxq "${source_tag}" "${SUB_CHANGED_SOURCE_TAGS_FILE}" 2>/dev/null || echo "${source_tag}" >> "${SUB_CHANGED_SOURCE_TAGS_FILE}"
}

sub_mark_removed_source_tag(){
	local source_tag="$1"
	[ -n "${source_tag}" ] || return 1
	[ "${source_tag}" = "user" ] && return 0
	mkdir -p "${DIR}" >/dev/null 2>&1
	touch "${SUB_REMOVED_SOURCE_TAGS_FILE}"
	grep -Fxq "${source_tag}" "${SUB_REMOVED_SOURCE_TAGS_FILE}" 2>/dev/null || echo "${source_tag}" >> "${SUB_REMOVED_SOURCE_TAGS_FILE}"
}

sub_get_single_changed_source_tag(){
	local uniq_file="${SUB_CHANGED_SOURCE_TAGS_FILE}.uniq.$$"
	[ -s "${SUB_CHANGED_SOURCE_TAGS_FILE}" ] || return 1
	sort -u "${SUB_CHANGED_SOURCE_TAGS_FILE}" > "${uniq_file}" 2>/dev/null || {
		rm -f "${uniq_file}"
		return 1
	}
	[ "$(wc -l < "${uniq_file}" | tr -d ' ')" = "1" ] || {
		rm -f "${uniq_file}"
		return 1
	}
	sed -n '1p' "${uniq_file}"
	rm -f "${uniq_file}"
}

sub_register_source_identity(){
	local raw_tag="$1"
	local canonical_tag="$2"
	local group_label="$3"
	[ -n "${raw_tag}" ] || return 1
	[ -n "${canonical_tag}" ] || return 1
	dbus set ss_online_hash_${raw_tag}="${canonical_tag}"
	[ -n "${group_label}" ] && dbus set ss_online_group_${canonical_tag}="${group_label}"
}

sub_prune_source_identity(){
	local active_file="$1"
	local line key value canonical_tag
	[ -s "${active_file}" ] || return 0
	while IFS= read -r line
	do
		key="${line%%=*}"
		[ -n "${key}" ] || continue
		canonical_tag="${key#ss_online_group_}"
		grep -Fxq "${canonical_tag}" "${active_file}" || dbus remove "${key}"
	done <<-EOF
$(dbus list ss_online_group_ 2>/dev/null)
EOF
	while IFS= read -r line
	do
		key="${line%%=*}"
		value="${line#*=}"
		[ -n "${key}" ] || continue
		[ -n "${value}" ] || {
			dbus remove "${key}"
			continue
		}
		grep -Fxq "${value}" "${active_file}" || dbus remove "${key}"
	done <<-EOF
$(dbus list ss_online_hash_ 2>/dev/null)
	EOF
}

sub_collect_active_link_hashes(){
	local output_file="$1"
	local online_urls="$2"
	local url

	[ -n "${output_file}" ] || return 1
	: > "${output_file}"
	printf '%s\n' "${online_urls}" | sed '/^$/d' | while IFS= read -r url
	do
		[ -n "${url}" ] || continue
		sub_url_cache_hash "${url}"
	done | sort -u > "${output_file}"
}

sub_prune_subscribe_cache(){
	local keep_hash_file="$1"
	local raw_removed=0 parsed_removed=0 cache_path cache_name cache_hash

	[ -s "${keep_hash_file}" ] || return 0
	mkdir -p "${SUB_RAW_CACHE_DIR}" "${SUB_PARSED_CACHE_DIR}" >/dev/null 2>&1

	for cache_path in "${SUB_RAW_CACHE_DIR}"/sub_*.txt
	do
		[ -e "${cache_path}" ] || continue
		cache_name=$(basename "${cache_path}")
		cache_hash="${cache_name#sub_}"
		cache_hash="${cache_hash%.txt}"
		if ! grep -Fxq "${cache_hash}" "${keep_hash_file}";then
			rm -f "${cache_path}"
			raw_removed=$((raw_removed + 1))
		fi
	done

	for cache_path in "${SUB_PARSED_CACHE_DIR}"/sub_*
	do
		[ -e "${cache_path}" ] || continue
		cache_name=$(basename "${cache_path}")
		cache_hash="${cache_name#sub_}"
		cache_hash="${cache_hash%.txt}"
		cache_hash="${cache_hash%.meta}"
		if ! grep -Fxq "${cache_hash}" "${keep_hash_file}";then
			rm -f "${SUB_PARSED_CACHE_DIR}/sub_${cache_hash}.txt" "${SUB_PARSED_CACHE_DIR}/sub_${cache_hash}.meta"
			parsed_removed=$((parsed_removed + 1))
		fi
	done

	if [ "${raw_removed}" -gt "0" ] || [ "${parsed_removed}" -gt "0" ];then
		echo_date "🧹清理过期订阅缓存：raw ${raw_removed} 份，parsed ${parsed_removed} 份。"
	fi
}

sub_clear_subscribe_cache(){
	local raw_removed parsed_removed
	mkdir -p "${SUB_RAW_CACHE_DIR}" "${SUB_PARSED_CACHE_DIR}" >/dev/null 2>&1
	raw_removed=$(find "${SUB_RAW_CACHE_DIR}" -type f -name 'sub_*.txt' | wc -l)
	parsed_removed=$(find "${SUB_PARSED_CACHE_DIR}" -type f \( -name 'sub_*.txt' -o -name 'sub_*.meta' \) | wc -l)
	rm -f "${SUB_RAW_CACHE_DIR}"/sub_*.txt "${SUB_PARSED_CACHE_DIR}"/sub_*.txt "${SUB_PARSED_CACHE_DIR}"/sub_*.meta 2>/dev/null
	if [ "${raw_removed}" -gt "0" ] || [ "${parsed_removed}" -gt "0" ];then
		echo_date "🧹已清空订阅缓存：raw ${raw_removed} 份，parsed ${parsed_removed} 个文件。"
	fi
}

sub_get_raw_cache_file(){
	local sub_hash="$1"
	[ -n "${sub_hash}" ] || return 1
	mkdir -p "${SUB_RAW_CACHE_DIR}" >/dev/null 2>&1
	echo "${SUB_RAW_CACHE_DIR}/sub_${sub_hash}.txt"
}

sub_get_parsed_cache_file(){
	local sub_hash="$1"
	[ -n "${sub_hash}" ] || return 1
	mkdir -p "${SUB_PARSED_CACHE_DIR}" >/dev/null 2>&1
	echo "${SUB_PARSED_CACHE_DIR}/sub_${sub_hash}.txt"
}

sub_get_parsed_cache_meta_file(){
	local sub_hash="$1"
	[ -n "${sub_hash}" ] || return 1
	mkdir -p "${SUB_PARSED_CACHE_DIR}" >/dev/null 2>&1
	echo "${SUB_PARSED_CACHE_DIR}/sub_${sub_hash}.meta"
}

sub_get_effective_sub_ai(){
	local raw_sub_ai="$1"
	[ -n "${raw_sub_ai}" ] || raw_sub_ai="0"
	[ "${SUB_FORCE_SECURE}" = "1" ] && raw_sub_ai="0"
	echo "${raw_sub_ai}"
}

sub_get_effective_force_secure(){
	local raw_force_secure="$1"
	[ "${raw_force_secure}" = "1" ] && echo "1" || echo "0"
}

sub_get_effective_hy2_context(){
	local raw_hy2_up="$1"
	local raw_hy2_dl="$2"
	local raw_hy2_tfo="$3"
	local raw_hy2_cg="$4"
	local eff_hy2_up eff_hy2_dl eff_hy2_tfo eff_hy2_cg

	eff_hy2_up="${raw_hy2_up}"
	eff_hy2_dl="${raw_hy2_dl}"
	eff_hy2_tfo="${raw_hy2_tfo}"
	[ -n "${eff_hy2_tfo}" ] || eff_hy2_tfo="2"

	# hy2 只有同时配置上下行带宽时，这两个值和 congestion 才真正影响最终节点内容。
	if [ -z "${eff_hy2_up}" ] && [ -n "${eff_hy2_dl}" ];then
		eff_hy2_dl=""
	elif [ -n "${eff_hy2_up}" ] && [ -z "${eff_hy2_dl}" ];then
		eff_hy2_up=""
	fi

	if [ -z "${eff_hy2_up}" ] && [ -z "${eff_hy2_dl}" ];then
		eff_hy2_cg="bbr"
	else
		eff_hy2_cg="${raw_hy2_cg}"
	fi

	printf '%s\n%s\n%s\n%s\n' "${eff_hy2_up}" "${eff_hy2_dl}" "${eff_hy2_tfo}" "${eff_hy2_cg}"
}

sub_get_filter_signature(){
	# 这里虽然函数名还叫 filter_signature，但实际表示的是“影响订阅解析结果的上下文签名”。
	# 这里记录的是“最终会影响订阅节点内容”的有效上下文，而不是原始 dbus 输入值。
	# 这样可以避免某些等价配置（例如 hy2 只填了单边带宽）导致的误判重解析。
	local effective_sub_ai effective_force_secure effective_hy2_up effective_hy2_dl effective_hy2_tfo effective_hy2_cg
	effective_sub_ai=$(sub_get_effective_sub_ai "${SUB_AI}")
	effective_force_secure=$(sub_get_effective_force_secure "${SUB_FORCE_SECURE}")
	{
		read -r effective_hy2_up
		read -r effective_hy2_dl
		read -r effective_hy2_tfo
		read -r effective_hy2_cg
	} <<-EOF
	$(sub_get_effective_hy2_context "${HY2_UP_SPEED}" "${HY2_DL_SPEED}" "${HY2_TFO_SWITCH}" "${HY2_CG_OPT}")
	EOF
	printf '%s\n' \
		"exclude=${KEY_WORDS_1_RAW}" \
		"include=${KEY_WORDS_2_RAW}" \
		"sub_mode=${SUB_MODE}" \
		"sub_ai=${effective_sub_ai}" \
		"force_secure=${effective_force_secure}" \
		"keep_info_node=${SUB_KEEP_INFO_NODE}" \
		"hy2_up=${effective_hy2_up}" \
		"hy2_dl=${effective_hy2_dl}" \
		"hy2_tfo_switch=${effective_hy2_tfo}" \
		"hy2_cg_opt=${effective_hy2_cg}" \
		| md5sum | awk '{print $1}'
}

pick_sub_tool(){
	if command -v sub-tool >/dev/null 2>&1; then
		if "$(command -v sub-tool)" version >/dev/null 2>&1; then
			command -v sub-tool
			return 0
		fi
	fi
	if [ -x "/koolshare/bin/sub-tool" ];then
		if /koolshare/bin/sub-tool version >/dev/null 2>&1; then
			echo "/koolshare/bin/sub-tool"
			return 0
		fi
	fi
	return 1
}

pick_node_tool(){
	if command -v node-tool >/dev/null 2>&1; then
		if "$(command -v node-tool)" version >/dev/null 2>&1; then
			command -v node-tool
			return 0
		fi
	fi
	if [ -x "/koolshare/bin/node-tool" ];then
		if /koolshare/bin/node-tool version >/dev/null 2>&1; then
			echo "/koolshare/bin/node-tool"
			return 0
		fi
	fi
	return 1
}

node_tool_supports_command(){
	local node_tool="$1"
	local command_name="$2"
	[ -n "${node_tool}" ] || return 1
	[ -n "${command_name}" ] || return 1
	"${node_tool}" --help 2>&1 | grep -Eq "^[[:space:]]*node-tool[[:space:]]+${command_name}([[:space:]]|$)"
}

pick_node_tool_command(){
	local command_name="$1"
	local node_tool=""
	[ -n "${command_name}" ] || return 1
	node_tool="$(pick_node_tool 2>/dev/null)" || return 1
	node_tool_supports_command "${node_tool}" "${command_name}" || return 1
	printf '%s\n' "${node_tool}"
}

sub_tool_inspect_file(){
	local file_path="$1"
	local output_file="$2"
	local sub_tool=""
	[ -f "${file_path}" ] || return 1
	[ -n "${output_file}" ] || return 1
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 1
	"${sub_tool}" inspect --input "${file_path}" > "${output_file}" 2>/dev/null
}

sub_inspect_json_field(){
	local field_name="$1"
	local json_file="$2"
	[ -n "${field_name}" ] || return 1
	[ -f "${json_file}" ] || return 1
	sed -n "s/.*\"${field_name}\":\"\\([^\"]*\\)\".*/\\1/p" "${json_file}" | sed -n '1p'
}

sub_payload_preview(){
	local file_path="$1"
	[ -f "${file_path}" ] || return 0
	head -c 180 "${file_path}" 2>/dev/null | tr '\r\n' ' ' | sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//'
}

sub_url_scheme(){
	local url="$1"
	printf '%s' "${url}" | sed -n 's#^\([A-Za-z][A-Za-z0-9+.-]*\)://.*#\1#p' | sed -n '1p'
}

sub_url_origin(){
	local url="$1"
	printf '%s' "${url}" | sed -n 's#^\([A-Za-z][A-Za-z0-9+.-]*://[^/]*\).*#\1#p' | sed -n '1p'
}

sub_header_file_path(){
	local short_hash="$1"
	[ -n "${short_hash}" ] || return 1
	printf '%s\n' "${DIR}/sub_file_header_${short_hash}.txt"
}

sub_conf_file_exists(){
	[ -s "${NODE_TOOL_CONF_FILE}" ]
}

sub_conf_lookup_domain_airport_label(){
	local domain_name="$1"
	[ -n "${domain_name}" ] || return 1
	sub_conf_file_exists || return 1
	awk -v domain_name="${domain_name}" '
		BEGIN {
			target = tolower(domain_name)
		}
		/^[[:space:]]*#/ || NF < 3 { next }
		tolower($1) == "domain" && tolower($2) == target {
			$1 = ""
			$2 = ""
			sub(/^[[:space:]]+/, "")
			print
			exit
		}
	' "${NODE_TOOL_CONF_FILE}" 2>/dev/null | sed -n '1p'
}

sub_conf_lookup_clash_prefix_airport_label(){
	local filename="$1"
	local basename=""
	[ -n "${filename}" ] || return 1
	sub_conf_file_exists || return 1
	basename=$(printf '%s' "${filename}" | sed 's#^.*/##' | sed 's/\.[^.]\+$//')
	[ -n "${basename}" ] || return 1
	awk -v filename="${basename}" '
		BEGIN {
			target = tolower(filename)
			best_len = -1
			best = ""
		}
		/^[[:space:]]*#/ || NF < 3 { next }
		tolower($1) == "clash_file_prefix" || tolower($1) == "clash_file_perfix" {
			prefix = $2
			lower_prefix = tolower(prefix)
			if (index(target, lower_prefix) == 1 && length(prefix) > best_len) {
				$1 = ""
				$2 = ""
				sub(/^[[:space:]]+/, "")
				best = $0
				best_len = length(prefix)
			}
		}
		END {
			if (best != "") print best
		}
	' "${NODE_TOOL_CONF_FILE}" 2>/dev/null | sed -n '1p'
}

sub_extract_filename_from_header_file(){
	local short_hash="$1"
	local header_file=""
	local header_line=""
	local file_name=""
	[ -n "${short_hash}" ] || return 1
	header_file="$(sub_header_file_path "${short_hash}")" || return 1
	[ -f "${header_file}" ] || return 1
	header_line=$(tr -d '\r' < "${header_file}" | grep -i '^content-disposition:' | tail -n1)
	[ -n "${header_line}" ] || return 1
	file_name=$(printf '%s\n' "${header_line}" | sed -n "s/.*[Ff][Ii][Ll][Ee][Nn][Aa][Mm][Ee]\*=[Uu][Tt][Ff]-8''\\([^;]*\\).*/\\1/p" | sed -n '1p')
	if [ -n "${file_name}" ];then
		printf '%s' "${file_name}" | urldecode
		return 0
	fi
	file_name=$(printf '%s\n' "${header_line}" | sed -n 's/.*[Ff][Ii][Ll][Ee][Nn][Aa][Mm][Ee]="\([^"]*\)".*/\1/p' | sed -n '1p')
	[ -n "${file_name}" ] || file_name=$(printf '%s\n' "${header_line}" | sed -n 's/.*[Ff][Ii][Ll][Ee][Nn][Aa][Mm][Ee]=\([^;[:space:]]*\).*/\1/p' | sed -n '1p')
	[ -n "${file_name}" ] || return 1
	printf '%s\n' "${file_name}"
}

sub_airport_profile_match_node_domain_dns(){
	local airport_identity="$1"
	local payload_kind="$2"
	[ -n "${airport_identity}" ] || return 1
	[ -n "${payload_kind}" ] || return 1
	[ -f "${FSS_AIRPORT_PROFILE_FILE}" ] || return 1
	jq -e --arg airport_identity "${airport_identity}" --arg payload_kind "${payload_kind}" '
		(.profiles // [])[]
		| select((.airport_identity // "") == $airport_identity)
		| select(((.match.payload_kinds // []) | length) == 0 or ((.match.payload_kinds // []) | index($payload_kind)))
		| select((.specials.node_domain_dns.extractor // "") != "")
	' "${FSS_AIRPORT_PROFILE_FILE}" >/dev/null 2>&1
}

sub_airport_profile_get_node_domain_dns_value(){
	local airport_identity="$1"
	local payload_kind="$2"
	local field="$3"
	[ -n "${airport_identity}" ] || return 1
	[ -n "${payload_kind}" ] || return 1
	[ -n "${field}" ] || return 1
	[ -f "${FSS_AIRPORT_PROFILE_FILE}" ] || return 1
	jq -r --arg airport_identity "${airport_identity}" --arg payload_kind "${payload_kind}" --arg field "${field}" '
		(.profiles // [])[]
		| select((.airport_identity // "") == $airport_identity)
		| select(((.match.payload_kinds // []) | length) == 0 or ((.match.payload_kinds // []) | index($payload_kind)))
		| .specials.node_domain_dns[$field] // empty
	' "${FSS_AIRPORT_PROFILE_FILE}" 2>/dev/null | sed -n '1p'
}

sub_extract_airport_dns_urls_to_file(){
	local payload_file="$1"
	local extractor="$2"
	local output_file="$3"
	local sub_tool=""
	[ -f "${payload_file}" ] || return 1
	[ -n "${output_file}" ] || return 1
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 1
	case "${extractor}" in
	clash.nameserver)
		"${sub_tool}" extract-dns --input "${payload_file}" --key nameserver --private-only 0 --output "${output_file}" >/dev/null 2>&1 || return 1
		;;
	clash.proxy-server-nameserver)
		"${sub_tool}" extract-dns --input "${payload_file}" --key proxy-server-nameserver --private-only 1 --output "${output_file}" >/dev/null 2>&1 || return 1
		;;
	*)
		rm -f "${output_file}"
		return 1
		;;
	esac
	[ -s "${output_file}" ]
}

sub_write_airport_special_conf(){
	local airport_identity="$1"
	local airport_label="$2"
	local payload_kind="$3"
	local preferred_dns_plan="$4"
	local urls_file="$5"
	local extractor="${6:-}"
	local profile_id="${7:-}"
	local conf_path=""
	local tmp_file=""
	[ -n "${airport_identity}" ] || return 1
	[ -f "${urls_file}" ] || return 1
	conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || return 1
	tmp_file="${conf_path}.tmp.$$"
	cat > "${tmp_file}" <<-EOF
		# fancyss airport dns special config
		airport_identity=${airport_identity}
		airport_label=${airport_label}
		payload_kind=${payload_kind}
		preferred_dns_plan=${preferred_dns_plan}
	EOF
	[ -n "${extractor}" ] && printf 'extractor=%s\n' "${extractor}" >> "${tmp_file}"
	[ -n "${profile_id}" ] && printf 'profile_id=%s\n' "${profile_id}" >> "${tmp_file}"
	cat "${urls_file}" >> "${tmp_file}" || {
		rm -f "${tmp_file}"
		return 1
	}
	mv -f "${tmp_file}" "${conf_path}"
	fss_airport_special_conf_register "${airport_identity}" >/dev/null 2>&1 || true
}

sub_log_airport_special_dns(){
	local airport_label="$1"
	local extractor="$2"
	local urls_file="$3"
	local change_tag="$4"
	local src_label="" url_cnt=0 pol_cnt=0 shown=0 line="" pat="" upstream=""
	[ -s "${urls_file}" ] || return 0
	type echo_date >/dev/null 2>&1 || return 0
	case "${extractor}" in
	clash.nameserver) src_label="机场配置 nameserver" ;;
	clash.proxy-server-nameserver) src_label="Clash proxy-server-nameserver" ;;
	*) src_label="${extractor:-自动识别}" ;;
	esac
	url_cnt="$(awk '!/^[[:space:]]*(#|$)/ && !/^policy=/ {c++} END{print c+0}' "${urls_file}" 2>/dev/null)"
	pol_cnt="$(awk '/^policy=/ {c++} END{print c+0}' "${urls_file}" 2>/dev/null)"
	if [ "${pol_cnt:-0}" -gt 0 ] 2>/dev/null;then
		echo_date "🧭检测到机场【${airport_label}】节点专属 DNS（${url_cnt} 个上游、${pol_cnt} 条策略，来源：${src_label}${change_tag}），插件运行后将自动用于解析该机场节点域名："
	else
		echo_date "🧭检测到机场【${airport_label}】节点专属 DNS（${url_cnt} 个上游，来源：${src_label}${change_tag}），插件运行后将自动用于解析该机场节点域名："
	fi
	while IFS= read -r line; do
		[ -n "${line}" ] || continue
		case "${line}" in \#*|policy=*) continue ;; esac
		shown=$((shown + 1))
		if [ "${shown}" -le 6 ];then
			echo_date "   · ${line}"
		fi
	done < "${urls_file}"
	if [ "${shown}" -gt 6 ];then
		echo_date "   · ... 等共 ${shown} 个专属上游 DNS"
	fi
	if [ "${pol_cnt:-0}" -gt 0 ] 2>/dev/null;then
		shown=0
		while IFS= read -r line; do
			case "${line}" in policy=*) ;; *) continue ;; esac
			shown=$((shown + 1))
			if [ "${shown}" -le 4 ];then
				pat="${line#policy=}"
				upstream="${pat#*|}"
				pat="${pat%%|*}"
				echo_date "   · [策略] ${pat} → ${upstream}"
			fi
		done < "${urls_file}"
		if [ "${shown}" -gt 4 ];then
			echo_date "   · ... 等共 ${shown} 条按域名策略"
		fi
	fi
}

sub_refresh_airport_special_conf(){
	local airport_identity="$1"
	local airport_label="$2"
	local payload_kind="$3"
	local payload_file="$4"
	local extractor=""
	local preferred_dns_plan=""
	local urls_file="${payload_file}.airport_dns_urls.$$"
	local before_sig=""
	local after_sig=""
	local change_tag=""
	[ -n "${airport_identity}" ] || return 0
	before_sig="$(fss_airport_special_conf_signature "${airport_identity}" 2>/dev/null)"
	if sub_airport_profile_match_node_domain_dns "${airport_identity}" "${payload_kind}";then
		extractor="$(sub_airport_profile_get_node_domain_dns_value "${airport_identity}" "${payload_kind}" "extractor" 2>/dev/null)"
		preferred_dns_plan="$(sub_airport_profile_get_node_domain_dns_value "${airport_identity}" "${payload_kind}" "preferred_dns_plan" 2>/dev/null)"
	elif [ "${payload_kind}" = "clash-yaml" ];then
		# Generic auto-detection: extract private/custom dns.proxy-server-nameserver from any Clash YAML
		extractor="clash.proxy-server-nameserver"
		preferred_dns_plan="smartdns"
	fi
	[ -n "${extractor}" ] || {
		fss_remove_airport_special_conf "${airport_identity}" >/dev/null 2>&1 || true
		after_sig="$(fss_airport_special_conf_signature "${airport_identity}" 2>/dev/null)"
		if [ "${before_sig}" != "${after_sig}" ];then
			SUB_AIRPORT_SPECIAL_CHANGED=1
			[ "${after_sig}" = "missing" ] && echo_date "ℹ️机场【${airport_label}】本次订阅不再包含专属节点 DNS，已自动清除旧配置。"
		fi
		return 0
	}
	[ -n "${preferred_dns_plan}" ] || preferred_dns_plan="smartdns"
	if ! sub_extract_airport_dns_urls_to_file "${payload_file}" "${extractor}" "${urls_file}" >/dev/null 2>&1;then
		rm -f "${urls_file}"
		fss_remove_airport_special_conf "${airport_identity}" >/dev/null 2>&1 || true
		after_sig="$(fss_airport_special_conf_signature "${airport_identity}" 2>/dev/null)"
		if [ "${before_sig}" != "${after_sig}" ];then
			SUB_AIRPORT_SPECIAL_CHANGED=1
			[ "${after_sig}" = "missing" ] && echo_date "ℹ️机场【${airport_label}】本次订阅不再包含专属节点 DNS，已自动清除旧配置。"
		fi
		return 0
	fi
	sub_write_airport_special_conf "${airport_identity}" "${airport_label}" "${payload_kind}" "${preferred_dns_plan}" "${urls_file}" "${extractor}" "${SUB_ACTIVE_PROFILE_ID:-}" >/dev/null 2>&1 || true
	after_sig="$(fss_airport_special_conf_signature "${airport_identity}" 2>/dev/null)"
	if [ "${before_sig}" != "${after_sig}" ];then
		SUB_AIRPORT_SPECIAL_CHANGED=1
		if [ "${before_sig}" = "missing" ];then
			change_tag="，首次识别"
		else
			change_tag="，配置已更新"
		fi
	fi
	sub_log_airport_special_dns "${airport_label}" "${extractor}" "${urls_file}" "${change_tag}"
	rm -f "${urls_file}"
}

sub_refresh_airport_special_conf_from_cached_source(){
	local sub_hash="$1"
	local parsed_file="$2"
	local payload_kind="$3"
	local payload_file="$4"
	local sep="$(printf '\037')"
	local first_meta=""
	local airport_identity=""
	local _source_scope=""
	local _source_hash=""
	local group_label=""
	local airport_label=""
	[ -n "${sub_hash}" ] || return 0
	[ -f "${parsed_file}" ] || return 0
	[ -f "${payload_file}" ] || return 0
	first_meta="$(sub_first_line_meta_tsv "${parsed_file}" 2>/dev/null)" || first_meta=""
	IFS="${sep}" read -r airport_identity _source_scope _source_hash group_label <<-EOF
	${first_meta}
	EOF
	[ -n "${airport_identity}" ] || return 0
	[ "${airport_identity}" = "local" ] && return 0
	airport_label="${SUB_ACTIVE_PROFILE_NAME:-}"
	[ -n "${airport_label}" ] || airport_label="$(normalize_group_name "${group_label}" 2>/dev/null)"
	[ -n "${airport_label}" ] || airport_label="$(get_sub_group_fallback_by_hash "${sub_hash}" 2>/dev/null)"
	[ -n "${airport_label}" ] || airport_label="${airport_identity}"
	sub_refresh_airport_special_conf "${airport_identity}" "${airport_label}" "${payload_kind}" "${payload_file}"
}

sub_resolve_redirect_url(){
	local base_url="$1"
	local redirect_target="$2"
	local scheme origin base_no_frag base_no_query base_dir

	[ -n "${base_url}" ] || return 1
	[ -n "${redirect_target}" ] || return 1

	case "${redirect_target}" in
	http://*|https://*)
		echo "${redirect_target}"
		return 0
		;;
	//*)
		scheme=$(sub_url_scheme "${base_url}")
		[ -n "${scheme}" ] || return 1
		echo "${scheme}:${redirect_target}"
		return 0
		;;
	/*)
		origin=$(sub_url_origin "${base_url}")
		[ -n "${origin}" ] || return 1
		echo "${origin}${redirect_target}"
		return 0
		;;
	\?*)
		base_no_frag="${base_url%%#*}"
		base_no_query="${base_no_frag%%\?*}"
		echo "${base_no_query}${redirect_target}"
		return 0
		;;
	*)
		base_no_frag="${base_url%%#*}"
		base_no_query="${base_no_frag%%\?*}"
		base_dir="${base_no_query%/*}"
		if [ -z "${base_dir}" ] || [ "${base_dir}" = "${base_no_query}" ];then
			base_dir=$(sub_url_origin "${base_url}")
		fi
		[ -n "${base_dir}" ] || return 1
		echo "${base_dir%/}/${redirect_target}"
		return 0
		;;
	esac
}

sub_follow_html_redirect_chain_with_tool(){
	local base_url="$1"
	local short_hash="$2"
	local payload_file="${DIR}/sub_file_encode_${short_hash}.txt"
	local inspect_file="${DIR}/sub_file_inspect_${short_hash}.json"
	local backup_file="${DIR}/sub_file_encode_${short_hash}.bak"
	local current_url="${base_url}"
	local visited_urls=""
	local inspect_kind=""
	local redirect_target=""
	local resolved_url=""
	local hop=0
	local max_hops=3

	[ -f "${payload_file}" ] || return 1
	while [ "${hop}" -lt "${max_hops}" ]; do
		sub_tool_inspect_file "${payload_file}" "${inspect_file}" || return 2
		inspect_kind=$(sub_inspect_json_field "kind" "${inspect_file}")
		[ "${inspect_kind}" = "html-redirect" ] || return 0
		redirect_target=$(sub_inspect_json_field "redirect_url" "${inspect_file}")
		if [ -z "${redirect_target}" ];then
			echo_date "⚠️检测到HTML跳转页，但未能提取到跳转目标。"
			return 1
		fi
		resolved_url=$(sub_resolve_redirect_url "${current_url}" "${redirect_target}") || {
			echo_date "⚠️检测到HTML跳转页，但跳转链接解析失败：${redirect_target}"
			return 1
		}
		if printf '%s\n' "${visited_urls}" | grep -Fxq "${resolved_url}";then
			echo_date "⚠️检测到HTML跳转循环，终止继续跟随：${resolved_url}"
			return 1
		fi
		hop=$((hop + 1))
		echo_date "⤴️检测到HTML跳转页，第${hop}次跟随跳转：${resolved_url}"
		visited_urls=$(printf '%s\n%s\n' "${visited_urls}" "${resolved_url}")
		cp -f "${payload_file}" "${backup_file}" >/dev/null 2>&1
		rm -f "${payload_file}" "${inspect_file}" >/dev/null 2>&1
		download_by_curl "${resolved_url}" || {
			[ -f "${backup_file}" ] && mv -f "${backup_file}" "${payload_file}"
			echo_date "⚠️跟随HTML跳转后的订阅链接下载失败：${resolved_url}"
			return 1
		}
		rm -f "${backup_file}" >/dev/null 2>&1
		current_url="${resolved_url}"
	done

	rm -f "${backup_file}" >/dev/null 2>&1
	echo_date "⚠️HTML跳转次数超过${max_hops}次，终止继续跟随。"
	return 1
}

sub_has_json_prefix(){
	LC_ALL=C awk 'NR==1 {sub(/^\357\273\277/, "")} NF {sub(/^[[:space:]]*/, ""); found=(substr($0,1,1)=="{" || substr($0,1,1)=="["); exit} END {exit !found}' "$1"
}

sub_validate_downloaded_payload_with_tool(){
	local short_hash="$1"
	local payload_file="${DIR}/sub_file_encode_${short_hash}.txt"
	local inspect_file="${DIR}/sub_file_inspect_${short_hash}.json"
	local inspect_kind=""
	local preview=""

	[ -f "${payload_file}" ] || return 1
	if ! sub_tool_inspect_file "${payload_file}" "${inspect_file}"; then
		SUB_LAST_DOWNLOAD_ERROR="sub-tool inspect failed"
		echo_date "⚠️解析错误！原因：sub-tool 检测订阅内容失败！"
		return 1
	fi
	inspect_kind=$(sub_inspect_json_field "kind" "${inspect_file}")
	SUB_PAYLOAD_KIND="${inspect_kind}"
	case "${inspect_kind}" in
	uri-lines|base64-uri-lines)
		return 0
		;;
	clash-yaml)
		return 0
		;;
	empty)
		SUB_LAST_DOWNLOAD_ERROR="empty payload"
		echo_date "⚠️下载内容为空！该订阅链接不包含任何节点信息"
		echo_date "⚠️请检查你的服务商是否更换了订阅链接！"
		return 1
		;;
	html-login)
		SUB_LAST_DOWNLOAD_ERROR="html login page"
		echo_date "⚠️解析错误！原因：该订阅链接返回了登录/验证页面，当前无法直接获取订阅内容！"
		preview=$(sub_payload_preview "${payload_file}")
		[ -n "${preview}" ] && echo_date "⚠️返回内容摘要：${preview}"
		return 1
		;;
	html-redirect)
		SUB_LAST_DOWNLOAD_ERROR="html redirect unresolved"
		echo_date "⚠️解析错误！原因：该订阅链接返回了HTML跳转页，但自动跟随未成功完成！"
		preview=$(sub_payload_preview "${payload_file}")
		[ -n "${preview}" ] && echo_date "⚠️返回内容摘要：${preview}"
		return 1
		;;
	html-page)
		SUB_LAST_DOWNLOAD_ERROR="html page"
		echo_date "⚠️解析错误！原因：该订阅链接返回了HTML页面，而不是订阅内容！"
		preview=$(sub_payload_preview "${payload_file}")
		[ -n "${preview}" ] && echo_date "⚠️返回内容摘要：${preview}"
		return 1
		;;
	json|json-error)
		# The generic inspector also marks documents with a top-level
		# "status" or "message" extension as errors. Check has_outbound from inspect.
		if [ "${inspect_kind}" = "json-error" ]; then
			if ! grep -q '"has_outbound":true' "${inspect_file}" 2>/dev/null; then
				SUB_LAST_DOWNLOAD_ERROR="json error payload"
				echo_date "⚠️解析错误！原因：该订阅链接返回了JSON错误响应！"
				return 1
			fi
		fi
		SUB_PAYLOAD_KIND="xdrive-json"
		return 0
		;;
	text-error)
		SUB_LAST_DOWNLOAD_ERROR="text error payload"
		echo_date "⚠️解析错误！原因：该订阅链接返回了文本错误响应！"
		preview=$(sub_payload_preview "${payload_file}")
		[ -n "${preview}" ] && echo_date "⚠️返回内容摘要：${preview}"
		return 1
		;;
	ssep-envelope)
		SUB_LAST_DOWNLOAD_ERROR="ssep envelope unsupported"
		echo_date "⚠️解析错误！原因：检测到SSEP加密订阅Envelope，当前版本暂未解密此订阅格式！"
		return 1
		;;
	gzip)
		SUB_LAST_DOWNLOAD_ERROR="gzip payload unsupported"
		echo_date "⚠️解析错误！原因：检测到gzip压缩响应，当前订阅链路暂未处理此类返回内容！"
		return 1
		;;
	*)
		SUB_LAST_DOWNLOAD_ERROR="unsupported payload"
		echo_date "⚠️解析错误！原因：未识别的订阅内容格式（非有效的节点链接、Base64订阅、Clash配置或XDRIVE JSON）！"
		preview=$(sub_payload_preview "${payload_file}")
		[ -n "${preview}" ] && echo_date "⚠️返回内容摘要：${preview}"
		echo_date "⚠️请尝试用浏览器打开订阅链接，确认内容是否正常！"
		return 1
		;;
	esac
}

sub_payload_is_base64_candidate(){
	local payload_file="$1"
	local encoded_len="0"
	local mod_len="0"
	[ -f "${payload_file}" ] || return 1
	if tr -d ' \t\r\n' < "${payload_file}" | grep -q '[^A-Za-z0-9+/=_-]' 2>/dev/null;then
		return 1
	fi
	encoded_len=$(tr -d ' \t\r\n' < "${payload_file}" | wc -c | awk '{print $1}')
	[ -n "${encoded_len}" ] || encoded_len=0
	[ "${encoded_len}" -gt "0" ] || return 1
	mod_len=$((encoded_len % 4))
	[ "${mod_len}" -ne "1" ] || return 1
	return 0
}

sub_decode_base64_payload_file(){
	local payload_file="$1"
	local decoded_file="$2"
	[ -f "${payload_file}" ] || return 1
	[ -n "${decoded_file}" ] || return 1
	sub_payload_is_base64_candidate "${payload_file}" || return 1
	{
		tr -d ' \t\r\n' < "${payload_file}" | sed 's/-/+/g;s/_/\//g;s/$/===/'
		printf '\n'
	} | base64 -d > "${decoded_file}" 2>/dev/null
}

sub_process_downloaded_payload_with_tool(){
	local sub_link="$1"
	local short_hash="$2"
	local follow_rc=0

	sub_follow_html_redirect_chain_with_tool "${sub_link}" "${short_hash}"
	follow_rc="$?"
	case "${follow_rc}" in
	0)
		;;
	2)
		return 2
		;;
	*)
		return 1
		;;
	esac

	sub_validate_downloaded_payload_with_tool "${short_hash}"
	return $?
}

sub_validate_downloaded_payload(){
	local sub_link="$1"
	local short_hash="$2"

	if ! pick_sub_tool >/dev/null 2>&1;then
		SUB_LAST_DOWNLOAD_ERROR="sub-tool missing"
		echo_date "⚠️错误：未找到 sub-tool 二进制文件，无法解析订阅内容！请重新安装 fancyss 插件。"
		return 1
	fi
	sub_process_downloaded_payload_with_tool "${sub_link}" "${short_hash}"
	return $?
}

sub_filter_xray_retired_nodes(){
	local src_file="$1"
	local mode="${2:-subscribe}"
	local keep_file="${src_file}.xray_ok.$$"
	local skip_file="${src_file}.xray_skip.$$"
	local warn_file="${src_file}.xray_warn.$$"
	local skip_cnt=0 warn_cnt=0 shown=0 xver="" nname="" nreason="" sub_tool=""

	[ -f "${src_file}" ] && [ -s "${src_file}" ] || return 0
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 0
	if ! "${sub_tool}" filter-xray-retired --input "${src_file}" --output "${keep_file}" --skip-output "${skip_file}" --warn-output "${warn_file}" >/dev/null 2>&1; then
		rm -f "${keep_file}" "${skip_file}" "${warn_file}"
		return 0
	fi
	[ -s "${skip_file}" ] || [ -s "${warn_file}" ] || {
		rm -f "${keep_file}" "${skip_file}" "${warn_file}"
		return 0
	}
	[ -x "/koolshare/bin/xray" ] && xver=$(/koolshare/bin/xray version 2>/dev/null | awk 'NR==1{print $2; exit}')
	if [ -s "${warn_file}" ]; then
		warn_cnt=$(wc -l < "${warn_file}" | tr -d ' ')
		shown=0
		echo_date "⚠️检测到 ${warn_cnt} 个节点默认开启了允许不安全 (allowInsecure)，已写入节点并直接标记为【配置异常】："
		while IFS="$(printf '\t')" read -r nname nreason
		do
			[ -n "${nname}" ] || continue
			shown=$((shown + 1))
			if [ "${shown}" -le 5 ]; then
				local short_reason="${nreason%%。*}"
				short_reason="${short_reason%%（*}"
				[ -n "${short_reason}" ] || short_reason="${nreason}"
				echo_date "⚠️标记异常【${nname}】，异常原因：${short_reason}。"
			fi
		done < "${warn_file}"
		if [ "${warn_cnt}" -gt 5 ]; then
			echo_date "…其余 $((warn_cnt - 5)) 个 allowInsecure 异常节点已折叠显示（共标记 ${warn_cnt} 个）。"
		fi
		echo_date "💡说明：Xray-core${xver:+（${xver}）}已于 2026-06-01 上游移除不安全的 allowInsecure 参数，并非 fancyss 插件故障；此类节点已自动禁止启用、分流、兜底与测速。若服务端实际使用正规证书，请编辑节点取消勾选“允许不安全”即可恢复使用，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。"
	fi
	if [ -s "${skip_file}" ]; then
		skip_cnt=$(wc -l < "${skip_file}" | tr -d ' ')
		shown=0
		echo_date "⚠️检测到 ${skip_cnt} 个节点使用了当前 Xray-core${xver:+（${xver}）}不再支持的配置，将自动忽略不写入："
		while IFS="$(printf '\t')" read -r nname nreason
		do
			[ -n "${nname}" ] || continue
			shown=$((shown + 1))
			if [ "${shown}" -le 5 ]; then
				local short_reason="${nreason%%。*}"
				short_reason="${short_reason%%（*}"
				[ -n "${short_reason}" ] || short_reason="${nreason}"
				echo_date "⛔跳过节点【${nname}】，跳过原因：${short_reason}。"
			fi
		done < "${skip_file}"
		if [ "${skip_cnt}" -gt 5 ]; then
			echo_date "…其余 $((skip_cnt - 5)) 个不兼容节点已折叠显示（共跳过 ${skip_cnt} 个）。"
		fi
		echo_date "💡说明：以上跳过系 Xray-core 新版上游移除不安全或已淘汰的协议/参数所致，并非 fancyss 插件故障；请联系机场或升级服务器端配置（避免使用公网明文 VLESS、旧版 h2/quic/xtls 或自定义 JSON 中含 allowInsecure 等不安全配置）。"
	fi
	rm -f "${skip_file}" "${warn_file}"
	if [ -s "${keep_file}" ]; then
		mv -f "${keep_file}" "${src_file}"
		return 0
	fi
	rm -f "${keep_file}" "${src_file}"
	if [ "${mode}" = "offline" ]; then
		echo_date "⚠️本次导入的所有节点均不被当前 Xray-core 支持，未写入任何节点。"
	else
		echo_date "⚠️本次订阅中没有当前 Xray-core 支持的可用节点，已放弃写入以保留现有配置。"
	fi
	return 2
}

sub_try_parse_uri_lines_with_tool(){
	local input_file="$1"
	local output_file="$2"
	local default_group="$3"
	local source_tag="$4"
	local pkg_type="$5"
	local sub_tool=""
	local tmp_output="${output_file}.subtool.$$"
	local subtool_log_file="${output_file}.log.$$"
	local effective_sub_ai=""
	local effective_force_secure=""
	local effective_hy2_up=""
	local effective_hy2_dl=""
	local effective_hy2_tfo=""
	local effective_hy2_cg=""
	local subtool_log_level="summary"
	local reuse_ids_from=""
	local diff_output_file=""
	local summary_output_file=""
	local node_log_output_file=""

	[ -f "${input_file}" ] || return 1
	[ -n "${output_file}" ] || return 1
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 1
	reuse_ids_from="$(sub_find_local_source_file "${6:-${source_tag}}" 2>/dev/null)" || reuse_ids_from=""
	SUB_TOOL_DIFF_FILE_CURRENT=""
	SUB_TOOL_PARSE_SUMMARY_FILE_CURRENT=""
	SUB_TOOL_NODE_LOG_FILE_CURRENT=""
	effective_sub_ai=$(sub_get_effective_sub_ai "${SUB_AI}")
	effective_force_secure=$(sub_get_effective_force_secure "${SUB_FORCE_SECURE}")
	{
		read -r effective_hy2_up
		read -r effective_hy2_dl
		read -r effective_hy2_tfo
		read -r effective_hy2_cg
	} <<-EOF
	$(sub_get_effective_hy2_context "${HY2_UP_SPEED}" "${HY2_DL_SPEED}" "${HY2_TFO_SWITCH}" "${HY2_CG_OPT}")
	EOF

	[ "${SUB_TOOL_NODE_LOG}" = "1" ] && subtool_log_level="verbose"
	rm -f "${tmp_output}" "${subtool_log_file}" >/dev/null 2>&1
	set -- parse-uri-lines \
		--input "${input_file}" \
		--output "${tmp_output}" \
		--format fancyss \
		--mode "${SUB_MODE}" \
		--pkg-type "${pkg_type}" \
		--sub-ai "${effective_sub_ai}" \
		--force-secure "${effective_force_secure}" \
		--hy2-tfo-switch "${effective_hy2_tfo}" \
		--hy2-cg-opt "${effective_hy2_cg}" \
		--log-level "${subtool_log_level}" \
		--log-output "${subtool_log_file}" \
		--include-raw
	[ -n "${default_group}" ] && set -- "$@" --group "${default_group}"
	[ -n "${source_tag}" ] && set -- "$@" --source-tag "${source_tag}"
	[ -n "${SUB_SOURCE_URL_HASH}" ] && set -- "$@" --source-url-hash "${SUB_SOURCE_URL_HASH}"
	[ -n "${SUB_AIRPORT_IDENTITY}" ] && set -- "$@" --airport-identity "${SUB_AIRPORT_IDENTITY}"
	[ -n "${SUB_SOURCE_SCOPE}" ] && set -- "$@" --source-scope "${SUB_SOURCE_SCOPE}"
	[ -n "${SUB_ACTIVE_PROFILE_ID}" ] && set -- "$@" --profile-id "${SUB_ACTIVE_PROFILE_ID}"
	[ -n "${reuse_ids_from}" ] && set -- "$@" --reuse-ids-from "${reuse_ids_from}"
	[ -n "${KEY_WORDS_1_RAW}" ] && set -- "$@" --exclude-pattern "${KEY_WORDS_1_RAW}"
	[ -n "${KEY_WORDS_2_RAW}" ] && set -- "$@" --include-pattern "${KEY_WORDS_2_RAW}"
	set -- "$@" --keep-info-node "${SUB_KEEP_INFO_NODE}"
	if [ -n "${reuse_ids_from}" ];then
		diff_output_file="${output_file}.diff.$$"
		set -- "$@" --compare-with "${reuse_ids_from}" --diff-output "${diff_output_file}" --diff-format log
	fi
	summary_output_file="${output_file}.summary.shell.$$"
	set -- "$@" --shell-summary-output "${summary_output_file}"
	if [ "${SUB_TOOL_NODE_LOG}" = "1" ];then
		node_log_output_file="${output_file}.nodelog.$$"
		set -- "$@" --node-log-output "${node_log_output_file}"
	fi
	[ -n "${effective_hy2_up}" ] && set -- "$@" --hy2-up "${effective_hy2_up}"
	[ -n "${effective_hy2_dl}" ] && set -- "$@" --hy2-dl "${effective_hy2_dl}"
	"${sub_tool}" "$@" >/dev/null 2>&1 || {
		rm -f "${tmp_output}" "${subtool_log_file}" "${diff_output_file}" "${summary_output_file}" "${node_log_output_file}" >/dev/null 2>&1
		return 1
	}

	mv -f "${tmp_output}" "${output_file}"
	rm -f "${subtool_log_file}" >/dev/null 2>&1
	if [ -s "${output_file}" ];then
		local kept_total=0
		kept_total=$(wc -l < "${output_file}" 2>/dev/null | tr -d ' ')
		[ -n "${kept_total}" ] || kept_total=0
		if [ -n "${NODE_NU_TT}" ] && [ "${NODE_NU_TT}" -ge "${kept_total}" ] 2>/dev/null;then
			exclude=$((NODE_NU_TT - kept_total))
		fi
		if [ -n "${diff_output_file}" ] && [ -f "${diff_output_file}" ];then
			SUB_TOOL_DIFF_FILE_CURRENT="${diff_output_file}"
		fi
		if [ -n "${summary_output_file}" ] && [ -f "${summary_output_file}" ];then
			SUB_TOOL_PARSE_SUMMARY_FILE_CURRENT="${summary_output_file}"
		fi
		if [ -n "${node_log_output_file}" ] && [ -f "${node_log_output_file}" ];then
			SUB_TOOL_NODE_LOG_FILE_CURRENT="${node_log_output_file}"
		fi
	else
		rm -f "${diff_output_file}" "${summary_output_file}" "${node_log_output_file}" "${output_file}" >/dev/null 2>&1
	fi
	return 0
}

sub_update_parsed_cache_meta(){
	local sub_hash="$1"
	local parsed_file="$2"
	local meta_file filter_sig effective_sub_ai effective_force_secure effective_hy2_up effective_hy2_dl effective_hy2_tfo effective_hy2_cg
	local has_ai_sensitive has_hy2_sensitive mapping_sig
	[ -n "${sub_hash}" ] || return 1
	meta_file=$(sub_get_parsed_cache_meta_file "${sub_hash}") || return 1
	filter_sig=$(sub_get_filter_signature)
	effective_sub_ai=$(sub_get_effective_sub_ai "${SUB_AI}")
	effective_force_secure=$(sub_get_effective_force_secure "${SUB_FORCE_SECURE}")
	{
		read -r effective_hy2_up
		read -r effective_hy2_dl
		read -r effective_hy2_tfo
		read -r effective_hy2_cg
	} <<-EOF
	$(sub_get_effective_hy2_context "${HY2_UP_SPEED}" "${HY2_DL_SPEED}" "${HY2_TFO_SWITCH}" "${HY2_CG_OPT}")
	EOF
	mapping_sig=$(sub_get_airport_mapping_signature)
	has_ai_sensitive="0"
	has_hy2_sensitive="0"
	if [ -f "${parsed_file}" ];then
		if grep -q '"type":"8"' "${parsed_file}" 2>/dev/null;then
			has_hy2_sensitive="1"
		fi
		if grep -Eq '"type":"(3|4|5|7|8|9)"' "${parsed_file}" 2>/dev/null;then
			has_ai_sensitive="1"
		fi
	fi
	cat > "${meta_file}" <<-EOF
	schema_version=${SUB_PARSED_CACHE_META_SCHEMA}
	profile_id=${SUB_ACTIVE_PROFILE_ID}
	source_url_hash=${SUB_SOURCE_URL_HASH}
	filter_signature=${filter_sig}
	exclude_keywords=${KEY_WORDS_1_RAW}
	include_keywords=${KEY_WORDS_2_RAW}
	sub_mode=${SUB_MODE}
	sub_ai=${effective_sub_ai}
	force_secure=${effective_force_secure}
	keep_info_node=${SUB_KEEP_INFO_NODE}
	hy2_up=${effective_hy2_up}
	hy2_dl=${effective_hy2_dl}
	hy2_tfo_switch=${effective_hy2_tfo}
	hy2_cg_opt=${effective_hy2_cg}
	airport_map_sig=${mapping_sig}
	has_ai_sensitive=${has_ai_sensitive}
	has_hy2_sensitive=${has_hy2_sensitive}
	EOF
}

sub_parsed_cache_meta_matches(){
	local sub_hash="$1"
	local meta_file cached_schema cached_exclude cached_include cached_sub_mode cached_sub_ai cached_force_secure cached_keep_info_node
	local cached_hy2_up cached_hy2_dl cached_hy2_tfo cached_hy2_cg cached_mapping_sig has_ai_sensitive has_hy2_sensitive
	local current_sub_ai current_force_secure current_hy2_up current_hy2_dl current_hy2_tfo current_hy2_cg current_mapping_sig
	[ -n "${sub_hash}" ] || return 1
	meta_file=$(sub_get_parsed_cache_meta_file "${sub_hash}") || return 1
	[ -f "${meta_file}" ] || return 1
	cached_schema=$(sed -n 's/^schema_version=//p' "${meta_file}" | sed -n '1p')
	cached_exclude=$(sed -n 's/^exclude_keywords=//p' "${meta_file}" | sed -n '1p')
	cached_include=$(sed -n 's/^include_keywords=//p' "${meta_file}" | sed -n '1p')
	cached_sub_mode=$(sed -n 's/^sub_mode=//p' "${meta_file}" | sed -n '1p')
	cached_sub_ai=$(sed -n 's/^sub_ai=//p' "${meta_file}" | sed -n '1p')
	cached_force_secure=$(sed -n 's/^force_secure=//p' "${meta_file}" | sed -n '1p')
	[ -n "${cached_force_secure}" ] || cached_force_secure="0"
	cached_keep_info_node=$(sed -n 's/^keep_info_node=//p' "${meta_file}" | sed -n '1p')
	cached_hy2_up=$(sed -n 's/^hy2_up=//p' "${meta_file}" | sed -n '1p')
	cached_hy2_dl=$(sed -n 's/^hy2_dl=//p' "${meta_file}" | sed -n '1p')
	cached_hy2_tfo=$(sed -n 's/^hy2_tfo_switch=//p' "${meta_file}" | sed -n '1p')
	cached_hy2_cg=$(sed -n 's/^hy2_cg_opt=//p' "${meta_file}" | sed -n '1p')
	cached_mapping_sig=$(sed -n 's/^airport_map_sig=//p' "${meta_file}" | sed -n '1p')
	has_ai_sensitive=$(sed -n 's/^has_ai_sensitive=//p' "${meta_file}" | sed -n '1p')
	has_hy2_sensitive=$(sed -n 's/^has_hy2_sensitive=//p' "${meta_file}" | sed -n '1p')
	current_sub_ai=$(sub_get_effective_sub_ai "${SUB_AI}")
	current_force_secure=$(sub_get_effective_force_secure "${SUB_FORCE_SECURE}")
	{
		read -r current_hy2_up
		read -r current_hy2_dl
		read -r current_hy2_tfo
		read -r current_hy2_cg
	} <<-EOF
	$(sub_get_effective_hy2_context "${HY2_UP_SPEED}" "${HY2_DL_SPEED}" "${HY2_TFO_SWITCH}" "${HY2_CG_OPT}")
	EOF
	current_mapping_sig=$(sub_get_airport_mapping_signature)
	[ "${cached_schema}" = "${SUB_PARSED_CACHE_META_SCHEMA}" ] || return 1
	[ "$(sed -n 's/^profile_id=//p' "${meta_file}")" = "${SUB_ACTIVE_PROFILE_ID}" ] || return 1
	[ -n "${cached_sub_mode}" ] || return 1
	[ "$(sed -n 's/^source_url_hash=//p' "${meta_file}")" = "${SUB_SOURCE_URL_HASH}" ] || return 1
	[ "${cached_exclude}" = "${KEY_WORDS_1_RAW}" ] || return 1
	[ "${cached_include}" = "${KEY_WORDS_2_RAW}" ] || return 1
	[ "${cached_sub_mode}" = "${SUB_MODE}" ] || return 1
	[ "${cached_force_secure}" = "${current_force_secure}" ] || return 1
	[ "${cached_keep_info_node}" = "${SUB_KEEP_INFO_NODE}" ] || return 1
	[ "${cached_mapping_sig}" = "${current_mapping_sig}" ] || return 1
	if [ "${has_ai_sensitive}" = "1" ];then
		[ "${cached_sub_ai}" = "${current_sub_ai}" ] || return 1
	fi
	if [ "${has_hy2_sensitive}" = "1" ];then
		[ "${cached_hy2_up}" = "${current_hy2_up}" ] || return 1
		[ "${cached_hy2_dl}" = "${current_hy2_dl}" ] || return 1
		[ "${cached_hy2_tfo}" = "${current_hy2_tfo}" ] || return 1
		[ "${cached_hy2_cg}" = "${current_hy2_cg}" ] || return 1
	fi
	return 0
}

sub_file_md5(){
	local file_path="$1"
	[ -f "${file_path}" ] || return 1
	md5sum "${file_path}" | awk '{print $1}'
}

sub_get_airport_mapping_signature(){
	if [ -f "${NODE_TOOL_CONF_FILE}" ];then
		sub_file_md5 "${NODE_TOOL_CONF_FILE}" 2>/dev/null || echo "none"
	else
		echo "none"
	fi
}

sub_describe_filter_rules(){
	if [ -n "${KEY_WORDS_1_RAW}" ] && [ -n "${KEY_WORDS_2_RAW}" ];then
		printf '排除【%s】；保留【%s】' "${KEY_WORDS_1_RAW}" "${KEY_WORDS_2_RAW}"
	elif [ -n "${KEY_WORDS_1_RAW}" ];then
		printf '排除【%s】' "${KEY_WORDS_1_RAW}"
	elif [ -n "${KEY_WORDS_2_RAW}" ];then
		printf '保留【%s】' "${KEY_WORDS_2_RAW}"
	else
		printf '未设置额外过滤规则'
	fi
}

sub_log_fancyss_parse_summary_json(){
	local file="$1"
	local total=0 kept=0 filtered=0 supported=0
	local ss=0 ssr=0 vmess=0 vless=0 trojan=0 naive=0 tuic=0 hy2=0 anytls=0 socks5=0 mieru=0 wireguard=0
	local filter_desc=""
	[ -s "${file}" ] || return 1
	{
		read -r _
		read -r total kept filtered supported ss ssr vmess vless trojan naive tuic hy2 anytls socks5 mieru wireguard
	} < "${file}"
	[ -n "${total}" ] || total=0
	[ -n "${kept}" ] || kept=0
	[ -n "${filtered}" ] || filtered=0
	[ -n "${supported}" ] || supported=0
	filter_desc="$(sub_describe_filter_rules)"
	echo_date "😀解析完成！共获得${total}个节点！"
	if [ -n "${KEY_WORDS_1_RAW}${KEY_WORDS_2_RAW}" ];then
		if [ "${filtered}" -gt "0" ];then
			echo_date "ℹ️根据用户定义的订阅过滤规则【${filter_desc}】，并结合当前插件支持情况，最终保留${kept}个节点，过滤掉${filtered}个，具体情况如下："
		else
			echo_date "ℹ️根据用户定义的订阅过滤规则【${filter_desc}】，并结合当前插件支持情况，最终保留${kept}个节点，具体情况如下："
		fi
	else
		echo_date "ℹ️当前未设置额外订阅过滤规则，结合当前插件支持情况，最终保留${kept}个节点，具体情况如下："
	fi
	[ "${ss:-0}" -gt "0" ] && echo_date "🟢SS节点：${ss}个"
	[ "${ssr:-0}" -gt "0" ] && echo_date "🔵SSR节点：${ssr}个"
	[ "${vmess:-0}" -gt "0" ] && echo_date "🟠vmess节点：${vmess}个"
	[ "${vless:-0}" -gt "0" ] && echo_date "🟣vless节点：${vless}个"
	[ "${trojan:-0}" -gt "0" ] && echo_date "🟡trojan节点：${trojan}个"
	[ "${naive:-0}" -gt "0" ] && echo_date "🟧Naïve节点：${naive}个"
	[ "${tuic:-0}" -gt "0" ] && echo_date "🟫tuic节点：${tuic}个"
	[ "${hy2:-0}" -gt "0" ] && echo_date "🟤hysteria2节点：${hy2}个"
	[ "${anytls:-0}" -gt "0" ] && echo_date "🟨AnyTLS节点：${anytls}个"
	[ "${socks5:-0}" -gt "0" ] && echo_date "🔹SOCKS5节点：${socks5}个"
	[ "${mieru:-0}" -gt "0" ] && echo_date "🔷Mieru节点：${mieru}个"
	[ "${wireguard:-0}" -gt "0" ] && echo_date "🔸WireGuard节点：${wireguard}个"
	return 0
}

sub_collect_protocol_counts_from_summary(){
	local file="$1"
	local line1=""
	[ -s "${file}" ] || {
		echo "0 0 0 0 0 0 0 0 0 0 0 0 0 0"
		return 1
	}
	IFS= read -r line1 < "${file}"
	[ -n "${line1}" ] && echo "${line1}" || echo "0 0 0 0 0 0 0 0 0 0 0 0 0 0"
}
sub_log_protocol_counts(){
	local raw="$1"
	local ss="$2"
	local ssr="$3"
	local vmess="$4"
	local vless="$5"
	local trojan="$6"
	local hy2="$7"
	local tuic="$8"
	local naive="$9"
	local anytls="${10}"
	local socks5="${11}"
	local mieru="${12}"
	local wireguard="${13}"
	local total="${14}"
	local pkg_type="${15}"
	[ -n "${raw}" ] || raw=0
	[ -n "${socks5}" ] || socks5=0
	[ -n "${mieru}" ] || mieru=0
	[ -n "${wireguard}" ] || wireguard=0
	[ -n "${total}" ] || total=0
	echo_date "😀初步解析成功！共获得${raw}个节点！"
	if [ "${total}" -eq "0" ] && [ "${pkg_type}" != "full" ] && [ $((tuic + naive)) -gt "0" ];then
		echo_date "⚠️当前插件为lite版本，订阅中的TUIC/NaïveProxy节点均为full版专属，无法导入！"
		return 1
	fi
	if [ "${total}" -lt "${raw}" ];then
		echo_date "ℹ️${raw}个节点中，一共检测到${total}个支持节点！"
	fi
	echo_date "ℹ️具体情况如下："
	[ "${ss}" -gt "0" ] && echo_date "🟢ss节点：${ss}个"
	[ "${ssr}" -gt "0" ] && echo_date "🔵ssr节点：${ssr}个"
	[ "${vmess}" -gt "0" ] && echo_date "🟠vmess节点：${vmess}个"
	[ "${vless}" -gt "0" ] && echo_date "🟣vless节点：${vless}个"
	[ "${trojan}" -gt "0" ] && echo_date "🟡trojan节点：${trojan}个"
	[ "${hy2}" -gt "0" ] && echo_date "🟤hysteria2节点：${hy2}个"
	[ "${tuic}" -gt "0" ] && echo_date "🟫tuic节点：${tuic}个"
	[ "${naive}" -gt "0" ] && echo_date "🟧Naïve节点：${naive}个"
	[ "${anytls}" -gt "0" ] && echo_date "🟨AnyTLS节点：${anytls}个"
	[ "${socks5}" -gt "0" ] && echo_date "🔹SOCKS5节点：${socks5}个"
	[ "${mieru}" -gt "0" ] && echo_date "🔷Mieru节点：${mieru}个"
	[ "${wireguard}" -gt "0" ] && echo_date "🔸WireGuard节点：${wireguard}个"
	if [ "${pkg_type}" != "full" ] && [ $((tuic + naive)) -gt "0" ];then
		echo_date "⚠️当前插件为lite版本，TUIC/NaïveProxy节点会被跳过。"
	fi
	return 0
}

sub_log_fancyss_parse_nodes(){
	local log_file="${1:-${SUB_TOOL_NODE_LOG_FILE_CURRENT}}"
	local line=""
	[ "${SUB_TOOL_NODE_LOG}" = "1" ] || return 0
	[ -s "${log_file}" ] || return 0
	while IFS= read -r line || [ -n "${line}" ]
	do
		[ -n "${line}" ] && echo_date "${line}"
	done < "${log_file}"
}

sub_parse_xdrive_json() (
	umask 077
	local input="$1" output="$2" group="$3"
	local use_filter="${4:-0}"
	local stat_file="${5:-}"
	local sub_tool="" err_file="${2}.xdrive.err.$$" out_stat=""
	trap 'rm -f "$err_file"' EXIT
	sub_tool="$(pick_sub_tool 2>/dev/null)" || {
		echo_date "⚠️错误：未找到 sub-tool 二进制文件，无法解析 XDRIVE JSON！"
		return 1
	}
	set -- parse-xdrive --input "${input}" --output "${output}" --mode "${SUB_MODE:-7}"
	[ -n "${group}" ] && set -- "$@" --group "${group}"
	if [ "${use_filter}" = "1" ]; then
		set -- "$@" --keep-info-node "${SUB_KEEP_INFO_NODE}"
		[ -n "${KEY_WORDS_1_RAW}" ] && set -- "$@" --exclude-pattern "${KEY_WORDS_1_RAW}"
		[ -n "${KEY_WORDS_2_RAW}" ] && set -- "$@" --include-pattern "${KEY_WORDS_2_RAW}"
	else
		set -- "$@" --keep-info-node 1
	fi
	if ! out_stat="$("${sub_tool}" "$@" 2>"${err_file}")"; then
		local err_msg=""
		err_msg="$(sed -n '1p' "${err_file}" 2>/dev/null)"
		echo_date "⚠️${err_msg:-XDRIVE JSON 配置无效，本次导入已取消。}"
		return 1
	fi
	[ -n "${stat_file}" ] && printf '%s\n' "${out_stat}" > "${stat_file}"
	return 0
)

# A transport name alone cannot reconstruct a storage outbound. Filter before
# both parsers (and the parsed cache), keeping URI contents out of diagnostics.
sub_filter_xdrive_links()(
	umask 077
	local input="$1" output="$2" notices="$3" notice
	: > "${notices}" || return 1
	awk -v notices="${notices}" '
		function decode(s,    i,h,n,result) {
			for (i=1;i<=length(s);i++) {
				h=tolower(substr(s,i+1,2))
				if (substr(s,i,1)=="%" && length(h)==2 && h ~ /^[0-9a-f]+$/) {
					n=(index("0123456789abcdef",substr(h,1,1))-1)*16+index("0123456789abcdef",substr(h,2,1))-1
					result=result sprintf("%c",n); i+=2
				} else result=result substr(s,i,1)
			}
			return result
		}
		{
			uri=$0; sub(/^[[:space:]]*/, "", uri); sub(/^\357\273\277/, "", uri); sub(/[[:space:]]+$/, "", uri); sub(/#.*/, "", uri)
			if (tolower(uri) !~ /^[[:space:]]*vless:\/\// || !index(uri,"?")) { print; next }
			query=substr(uri,index(uri,"?")+1)
			drive=enc=storage=mux=0
			n=split(query,args,"&")
			for (i=1;i<=n;i++) {
				e=index(args[i],"="); if (!e) continue
				k=tolower(decode(substr(args[i],1,e-1))); v=substr(args[i],e+1)
				if (k=="type" && tolower(decode(v))=="xdrive") drive=1
				if (k=="encryption" && v!="" && tolower(decode(v))!="none") enc=1
				if (k=="xdrivesettings" && v!="") storage=1
				if (k=="mux" && v!="") mux=1
			}
			if (!drive) { print; next }
			authority=uri; sub(/^[^:]*:\/\//,"",authority); sub(/\?.*/,"",authority)
			at=index(authority,"@"); hp=substr(authority,at+1)
			host=hp; sub(/:[0-9]+$/,"",host); port=substr(hp,length(host)+2)
			endpoint=(host!=hp && host!="" && (host ~ /^\[[^][@]+\]$/ || host !~ /[][@:]/) && port+0>=1 && port+0<=65535)
			missing=(at<=1 ? " UUID" : "") (!endpoint ? " 地址/端口" : "")
			missing=missing (!enc ? " encryption" : "") (!storage ? " xdriveSettings" : "") (!mux ? " mux" : "")
			print "XDRIVE 第 " NR " 行已跳过。" (missing!="" ? "链接缺少" missing "。" : "当前无法无损导入此 URI 扩展。") "请使用完整客户端出站 JSON 或 XDRIVE 表单。" > notices
		}
	' "${input}" > "${output}" || return 1
	while IFS= read -r notice; do echo_date "${notice}"; done < "${notices}"
)

sub_prepare_decoded_file(){
	local short_hash="$1"
	local encoded_file="${DIR}/sub_file_encode_${short_hash}.txt"
	local decoded_file="${DIR}/sub_file_decode_${short_hash}.txt"
	local head_count="0"

	[ -f "${encoded_file}" ] || return 1
	if [ "${SUB_PAYLOAD_KIND}" = "xdrive-json" ];then
		if sub_has_json_prefix "${encoded_file}"; then
			cp -f "${encoded_file}" "${decoded_file}"
		else
			sub_decode_base64_payload_file "${encoded_file}" "${decoded_file}"
		fi
		return $?
	fi
	if [ "${SUB_PAYLOAD_KIND}" = "clash-yaml" ];then
		cp -f "${encoded_file}" "${decoded_file}"
		return 0
	fi
	head_count=$(grep -Eic "^ss://|^ssr://|^vmess://|^vless://|^trojan://|^hysteria2://|^hy2://|^tuic://|^naive\\+https://|^naive\\+quic://|^anytls://|^socks5?://|^mierus?://|^wireguard://|^wg://|^\\[Interface\\]" "${encoded_file}")
	if [ "${head_count}" -gt "0" ];then
		echo_date "📄检测到明文的订阅格式，无需解码，继续！"
		cp -f "${encoded_file}" "${decoded_file}"
	else
		sub_decode_base64_payload_file "${encoded_file}" "${decoded_file}"
		if [ "$?" != "0" ];then
			echo_date "⚠️解析错误！原因：解析后检测到乱码！请检查你的订阅地址！"
			return 1
		fi
	fi

	if [ -n "$(which dos2unix)" ];then
		dos2unix -u "${decoded_file}"
	else
		tr -d '\r' < "${decoded_file}" | sponge "${decoded_file}"
	fi

	return 0
}

sub_update_raw_cache(){
	local sub_hash="$1"
	local decoded_file="$2"
	local cache_file
	[ -n "${sub_hash}" ] || return 1
	[ -f "${decoded_file}" ] || return 1
	cache_file=$(sub_get_raw_cache_file "${sub_hash}") || return 1
	cp -f "${decoded_file}" "${cache_file}"
}

sub_update_parsed_cache(){
	local sub_hash="$1"
	local parsed_file="$2"
	local cache_file
	[ -n "${sub_hash}" ] || return 1
	[ -f "${parsed_file}" ] || return 1
	cache_file=$(sub_get_parsed_cache_file "${sub_hash}") || return 1
	cp -f "${parsed_file}" "${cache_file}"
	sub_update_parsed_cache_meta "${sub_hash}" "${parsed_file}"
}

sub_raw_cache_same_as_current(){
	local sub_hash="$1"
	local short_hash="$2"
	local decoded_file="$3"
	local cache_file local_file

	[ -n "${sub_hash}" ] || return 1
	[ -n "${short_hash}" ] || return 1
	[ -f "${decoded_file}" ] || return 1
	cache_file=$(sub_get_raw_cache_file "${sub_hash}") || return 1
	[ -f "${cache_file}" ] || return 1
	local_file=$(find "${DIR}" -name "local_*_${short_hash}.txt" | head -n1)
	[ -n "${local_file}" ] || return 1
	[ "$(sub_file_md5 "${decoded_file}")" = "$(sub_file_md5 "${cache_file}")" ]
}

sub_restore_from_parsed_cache(){
	local sub_hash="$1"
	local short_hash="$2"
	local sub_count="$3"
	local payload_kind="$4"
	local payload_file="$5"
	local parsed_cache local_file parsed_md5 local_md5 sub_tool compare_file compare_summary_file

	[ -n "${sub_hash}" ] || return 1
	[ -n "${short_hash}" ] || return 1
	[ -n "${sub_count}" ] || return 1
	parsed_cache=$(sub_get_parsed_cache_file "${sub_hash}") || return 1
	[ -f "${parsed_cache}" ] || return 1
	if ! sub_parsed_cache_meta_matches "${sub_hash}";then
		echo_date "♻️检测到订阅筛选条件或默认参数发生变化，需要重新解析并重写节点。"
		return 1
	fi
	if [ -n "${payload_kind}" ] && [ -n "${payload_file}" ];then
		sub_refresh_airport_special_conf_from_cached_source "${SUB_SOURCE_TAG:-$short_hash}" "${parsed_cache}" "${payload_kind}" "${payload_file}" || true
	fi
	local_file=$(find "${DIR}" -name "local_*_${short_hash}.txt" | head -n1)
	parsed_md5=$(sub_nodes_file_md5 "${parsed_cache}")
	[ -n "${local_file}" ] && local_md5=$(sub_nodes_file_md5 "${local_file}")
	if [ -n "${local_md5}" ] && [ "${local_md5}" = "${parsed_md5}" ];then
		echo_date "♻️原始订阅内容和上次成功订阅一致，跳过解析和写入。"
		sub_mark_active_source_tag "${short_hash}"
		return 0
	fi
	echo_date "♻️原始订阅内容未变化，但当前订阅来源的本地节点被修改/删除，正在用上次成功解析结果恢复。"
	if [ "${SUB_TOOL_NODE_LOG}" = "1" ] && [ -n "${local_file}" ];then
		sub_tool="$(pick_sub_tool 2>/dev/null)" || sub_tool=""
		if [ -n "${sub_tool}" ];then
			compare_file="${parsed_cache}.restore.diff.$$"
			if "${sub_tool}" compare-fancyss --old "${local_file}" --new "${parsed_cache}" --output "${compare_file}" --diff-format log >/dev/null 2>&1;then
				sub_log_nodes_diff_tsv_file "${compare_file}"
			fi
			rm -f "${compare_file}" >/dev/null 2>&1
		fi
	fi
	[ -n "${local_file}" ] || local_file="${DIR}/local_${sub_count}_${short_hash}.txt"
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 1
	"${sub_tool}" jsonl-meta --input "${parsed_cache}" --action strip-cache --output "${local_file}.cache" >/dev/null 2>&1 &&
		mv -f "${local_file}.cache" "${local_file}" || return 1
	sub_mark_active_source_tag "${short_hash}"
	sub_mark_changed_source_tag "${short_hash}"
	SUB_LOCAL_CHANGED=1
	return 0
}

sub_prepare_schema2_export_jsonl(){
	local node_tool=""
	[ -f "${SCHEMA2_EXPORT_JSONL}" ] && return 0
	node_tool="$(pick_node_tool 2>/dev/null)" || {
		echo_date "⚠️错误：未找到 node-tool 二进制文件，无法导出节点库！请重新安装 fancyss 插件。"
		return 1
	}
	if ! "${node_tool}" node2json --format jsonl > "${SCHEMA2_EXPORT_JSONL}.tmp.$$" 2>/dev/null;then
		rm -f "${SCHEMA2_EXPORT_JSONL}.tmp.$$" >/dev/null 2>&1
		echo_date "⚠️错误：node-tool 导出节点库失败！"
		return 1
	fi
	if [ ! -s "${SCHEMA2_EXPORT_JSONL}.tmp.$$" ];then
		: > "${SCHEMA2_EXPORT_JSONL}"
		rm -f "${SCHEMA2_EXPORT_JSONL}.tmp.$$"
		return 0
	fi
	if sub_file_has_identity_fields "${SCHEMA2_EXPORT_JSONL}.tmp.$$";then
		mv -f "${SCHEMA2_EXPORT_JSONL}.tmp.$$" "${SCHEMA2_EXPORT_JSONL}"
	else
		sub_prepare_identity_view_file "${SCHEMA2_EXPORT_JSONL}.tmp.$$" "${SCHEMA2_EXPORT_JSONL}" "" "" "" "" || {
			rm -f "${SCHEMA2_EXPORT_JSONL}.tmp.$$" "${SCHEMA2_EXPORT_JSONL}"
			return 1
		}
		rm -f "${SCHEMA2_EXPORT_JSONL}.tmp.$$"
	fi
	return 0
}

sub_extract_groups_from_file(){
	local file_path="$1"
	local sub_tool=""
	[ -f "${file_path}" ] || return 0
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 0
	"${sub_tool}" jsonl-meta --input "${file_path}" --action groups 2>/dev/null
}

sub_first_line_meta_tsv(){
	local file_path="$1"
	local sub_tool=""
	[ -s "${file_path}" ] || return 0
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 0
	"${sub_tool}" jsonl-meta --input "${file_path}" --action first-meta 2>/dev/null
}

sub_refresh_node_state(){
	local node_ids=""
	node_ids="$(sub_list_node_ids | sed '/^$/d')"
	NODES_SEQ=$(printf '%s\n' "${node_ids}" | tr '\n' ' ' | sed 's/[[:space:]]$//')
	NODE_INDEX=$(printf '%s\n' "${node_ids}" | sed -n '$p')
	SEQ_NU=$(printf '%s\n' "${node_ids}" | wc -l)
	CURR_NODE=$(fss_get_current_node_id)
	FAILOVER_NODE=$(fss_get_failover_node_id)
	[ -z "${CURR_NODE}" ] && CURR_NODE=$(printf '%s\n' "${node_ids}" | sed -n '1p')
	if [ -n "${CURR_NODE}" ] && ! printf '%s\n' "${node_ids}" | grep -Fxq "${CURR_NODE}";then
		CURR_NODE=$(printf '%s\n' "${node_ids}" | sed -n '1p')
	fi
}

sub_get_node_field_plain(){
	local node_id="$1"
	local field="$2"

	[ -z "${node_id}" ] && return 1
	[ -z "${field}" ] && return 1
	fss_get_node_field_plain "${node_id}" "${field}"
}

sub_get_node_identity_plain(){
	local node_id="$1"
	local value=""
	local node_json=""
	[ -z "${node_id}" ] && return 1
	value=$(fss_get_node_identity_by_id "${node_id}" 2>/dev/null)
	[ -n "${value}" ] && {
		printf '%s' "${value}"
		return 0
	}
	node_json=$(sub_export_local_node_json "${node_id}" 2>/dev/null) || return 1
	node_json=$(fss_enrich_node_identity_json "${node_json}" "" "" "" "" 2>/dev/null) || return 1
	fss_unpack_node_meta "${node_json}" || return 1
	value="${FSS_NODE_META_IDENTITY}"
	printf '%s' "${value}"
}

sub_get_node_snapshot_plain(){
	local node_id="$1"
	local node_json=""
	[ -z "${node_id}" ] && return 1
	node_json=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null) || return 1
	[ -n "${node_json}" ] || return 1
	fss_node_json_snapshot_tsv "${node_json}"
}

sub_capture_active_nodes(){
	local current_snapshot=""
	local failover_snapshot=""
	local sep="$(printf '\037')"
	sub_refresh_node_state
	current_snapshot=$(sub_get_node_snapshot_plain "${CURR_NODE}" 2>/dev/null)
	IFS="${sep}" read -r CURR_NODE_NAME CURR_NODE_TYPE CURR_NODE_SERVER CURR_NODE_PORT CURR_NODE_IDENTITY <<-EOF
	${current_snapshot}
	EOF
	[ -n "${CURR_NODE_IDENTITY}" ] || CURR_NODE_IDENTITY=$(sub_get_node_identity_plain "${CURR_NODE}")
	failover_snapshot=$(sub_get_node_snapshot_plain "${FAILOVER_NODE}" 2>/dev/null)
	IFS="${sep}" read -r FAILOVER_NODE_NAME FAILOVER_NODE_TYPE FAILOVER_NODE_SERVER FAILOVER_NODE_PORT FAILOVER_NODE_IDENTITY <<-EOF
	${failover_snapshot}
	EOF
	[ -n "${FAILOVER_NODE_IDENTITY}" ] || FAILOVER_NODE_IDENTITY=$(sub_get_node_identity_plain "${FAILOVER_NODE}")
}

sub_export_local_node_json(){
	local node_id="$1"
	local node_tool=""
	[ -z "${node_id}" ] && return 1
	node_tool="$(pick_node_tool 2>/dev/null)" || return 1
	"${node_tool}" node2json --ids "${node_id}" --format jsonl 2>/dev/null | sed -n '1p'
}

sub_nodes_file_md5(){
	local file="$1"
	local sub_tool=""
	[ -f "${file}" ] || return 1
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 1
	"${sub_tool}" hash-nodes --input "${file}" --mode canonical 2>/dev/null
}

sub_file_has_identity_fields(){
	local file="$1"
	local total=0
	local identity_hits=0
	local primary_hits=0
	local secondary_hits=0

	[ -s "${file}" ] || return 1
	total=$(wc -l < "${file}" 2>/dev/null | tr -d ' ')
	[ -n "${total}" ] || total=0
	[ "${total}" -gt 0 ] || return 1
	identity_hits=$(grep -c '"_identity":"[^"]\+"' "${file}" 2>/dev/null || true)
	primary_hits=$(grep -c '"_identity_primary":"[^"]\+"' "${file}" 2>/dev/null || true)
	secondary_hits=$(grep -c '"_identity_secondary":"[^"]\+"' "${file}" 2>/dev/null || true)
	[ "${identity_hits}" = "${total}" ] || return 1
	[ "${primary_hits}" = "${total}" ] || return 1
	[ "${secondary_hits}" = "${total}" ]
}

sub_prepare_identity_view_file(){
	local input_file="$1"
	local output_file="$2"
	local explicit_airport="$3"
	local explicit_scope="$4"
	local explicit_url_hash="$5"
	local explicit_source="$6"

	[ -f "${input_file}" ] || return 1
	[ -n "${output_file}" ] || return 1
	if sub_file_has_identity_fields "${input_file}";then
		cp -f "${input_file}" "${output_file}"
		return 0
	fi
	fss_enrich_node_identity_file "${input_file}" "${output_file}" "${explicit_airport}" "${explicit_scope}" "${explicit_url_hash}" "${explicit_source}"
}

sub_filter_offline_duplicate_nodes(){
	local input_file="$1"
	local node_tool="" out_file="${input_file}.dedup.$$" ren_file="${input_file}.renamed.$$"
	local new_name=""
	[ -s "${input_file}" ] || return 0
	node_tool="$(pick_node_tool 2>/dev/null)" || return 0
	if "${node_tool}" dedup-offline --input "${input_file}" --output "${out_file}" --renamed-output "${ren_file}" >/dev/null 2>&1; then
		if [ -s "${ren_file}" ]; then
			while IFS= read -r new_name || [ -n "${new_name}" ]; do
				[ -n "${new_name}" ] && echo_date "ℹ️离线节点解析完毕，检测到名字和参数相同节点，已将节点名改为${new_name}"
			done < "${ren_file}"
			mv -f "${out_file}" "${input_file}"
		else
			rm -f "${out_file}"
		fi
	else
		rm -f "${out_file}"
	fi
	rm -f "${ren_file}"
	return 0
}

sub_file_identity_scope_matches(){
	local file="$1"
	local airport_identity="$2"
	local source_scope="$3"
	local source_url_hash="$4"
	local first_airport=""
	local first_scope=""
	local first_hash=""
	local first_group=""
	local first_meta=""
	local sep="$(printf '\037')"

	[ -s "${file}" ] || return 1
	first_meta="$(sub_first_line_meta_tsv "${file}")" || first_meta=""
	IFS="${sep}" read -r first_airport first_scope first_hash first_group <<-EOF
	${first_meta}
	EOF
	[ "${first_airport}" = "${airport_identity}" ] || return 1
	[ "${first_scope}" = "${source_scope}" ] || return 1
	[ "${first_hash}" = "${source_url_hash}" ]
}

sub_log_nodes_file_change_detail(){
	local local_file="$1"
	local online_file="$2"
	local sub_tool="" compare_file=""

	[ "${SUB_TOOL_NODE_LOG}" = "1" ] || return 0
	[ -f "${local_file}" ] || return 0
	[ -f "${online_file}" ] || return 0

	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 0
	compare_file="${online_file}.compare.$$"
	if "${sub_tool}" compare-fancyss --old "${local_file}" --new "${online_file}" --output "${compare_file}" --diff-format log >/dev/null 2>&1;then
		sub_log_nodes_diff_tsv_file "${compare_file}"
	fi
	rm -f "${compare_file}"
	return 0
}

sub_log_nodes_diff_tsv_file(){
	local diff_file="$1"
	local line=""
	[ -s "${diff_file}" ] || return 0
	while IFS= read -r line || [ -n "${line}" ]
	do
		[ -n "${line}" ] && echo_date "${line}"
	done < "${diff_file}"
}

sub_log_nodes_file_change_reason(){
	local local_file="$1"
	local online_file="$2"
	local sub_tool="" old_md5="" new_md5="" eq="" reason="" local_count=0 online_count=0

	[ -f "${local_file}" ] || return 0
	[ -f "${online_file}" ] || return 0
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 0
	read -r old_md5 new_md5 eq reason local_count online_count <<-EOF
	$("${sub_tool}" compare-files --old "${local_file}" --new "${online_file}" 2>/dev/null)
	EOF
	case "${reason}" in
	order_only)
		echo_date "ℹ️本地与在线节点内容集合一致，仅节点顺序发生变化，本次仍会判定为更新。"
		;;
	params_only)
		echo_date "ℹ️本地与在线节点名称集合一致，但连接参数发生变化（如 server/port/relay），本次会正常判定为更新。"
		;;
	same_count_identity)
		echo_date "ℹ️本地与在线节点数量一致，但节点身份集合发生变化，可能存在重命名、协议切换或节点替换。"
		;;
	count_changed)
		echo_date "ℹ️本地与在线节点数量从${local_count}变为${online_count}，说明存在新增或删除节点。"
		;;
	esac
}

sub_node_tool_plan_current_changed(){
	[ -n "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] || return 1
	[ -f "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] || return 1
	awk -F '\t' '
		$1 == "current" {
			if ($2 != $4 || $3 != $5) found = 1
			seen = 1
			exit
		}
		END { exit(found ? 0 : 1) }
	' "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" 2>/dev/null
}

sub_node_tool_plan_failover_changed(){
	[ -n "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] || return 1
	[ -f "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] || return 1
	awk -F '\t' '
		$1 == "failover" {
			if ($2 != $4 || $3 != $5) found = 1
			seen = 1
			exit
		}
		END { exit(found ? 0 : 1) }
	' "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" 2>/dev/null
}

sub_node_tool_plan_needs_runtime_cache_refresh(){
	[ -n "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] || return 0
	[ -f "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] || return 0
	awk -F '\t' '
		function is_info_name(name) {
			return name ~ /^(Expire:|Expire：|Traffic:|Traffic：|Sync:|Sync：|剩余流量:|剩余流量：|套餐到期:|套餐到期：|订阅到期:|订阅到期：|到期时间:|到期时间：|流量重置:|流量重置：|更新于:|更新于：|更新时间:|更新时间：)/
		}
		$1 == "add" || $1 == "remove" || $1 == "move" {
			if (!is_info_name($5)) { found = 1; exit }
			next
		}
		$1 == "update" {
			last_update_name = $5
			# Opaque settings such as extra/fm need a cache refresh even when
			# their contents are absent from the change plan.
			if (!is_info_name(last_update_name)) { found = 1; exit }
			next
		}
		$1 == "field" {
			if (is_info_name(last_update_name) && ($3 == "name" || $3 == "group")) next
			found = 1
			exit
		}
		END { exit(found ? 0 : 1) }
	' "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" 2>/dev/null
}

sub_should_run_reference_postwrite(){
	local mode=""
	mode="$(dbus get ss_basic_mode)"
	[ "${mode}" = "7" ] && return 0
	if [ -z "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] || [ ! -f "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ];then
		return 0
	fi
	sub_node_tool_plan_current_changed && return 0
	sub_node_tool_plan_failover_changed && return 0
	return 0
}

sub_should_refresh_runtime_caches(){
	[ "${SUB_FAST_APPEND_USED}" = "1" ] && return 0
	sub_node_tool_plan_needs_runtime_cache_refresh
}

sub_run_reference_postwrite_steps(){
	local input_file="$1"
	local step_start="" node_tool="" sync_out=""
	local tag="" f1="" f2="" f3="" f4="" f5=""
	local changed_default=0 changed_rules=0 synced_identities=0 unresolved=0
	local inline_done=0

	if [ "${SUB_FAST_APPEND_USED}" = "1" ];then
		echo_date "🧭本次为快速追加写入，跳过运行节点/分流引用改写。"
		return 0
	fi
	if [ -n "${SUB_NODE_TOOL_REFS_FILE_CURRENT}" ] && [ -s "${SUB_NODE_TOOL_REFS_FILE_CURRENT}" ];then
		sync_out="${SUB_NODE_TOOL_REFS_FILE_CURRENT}"
		SUB_NODE_TOOL_REFS_FILE_CURRENT=""
		if grep -qx "skipped" "${sync_out}" 2>/dev/null; then
			rm -f "${sync_out}" >/dev/null 2>&1
			echo_date "🧭运行节点和分流引用未受影响，跳过引用改写。"
			return 0
		fi
		inline_done=1
	else
		if ! sub_should_run_reference_postwrite;then
			echo_date "🧭运行节点和分流引用未受影响，跳过引用改写。"
			return 0
		fi
		echo_date "🧭开始同步运行节点/分流引用；分流规则较多时此步骤可能需要数秒..."
		step_start=$(sub_now_epoch)
		node_tool="$(pick_node_tool 2>/dev/null)" || {
			echo_date "⚠️错误：未找到 node-tool 二进制文件，跳过引用同步。"
			return 1
		}
		sync_out="${DIR}/sync_refs.out.$$"
		set -- sync-refs --format shell
		[ -n "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] && [ -f "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] && set -- "$@" --plan "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}"
		[ -n "${CURR_NODE}" ] && set -- "$@" --old-current-id "${CURR_NODE}"
		[ -n "${CURR_NODE_NAME}" ] && set -- "$@" --old-current-name "${CURR_NODE_NAME}"
		[ -n "${FAILOVER_NODE}" ] && set -- "$@" --old-failover-id "${FAILOVER_NODE}"
		[ -n "${FAILOVER_NODE_NAME}" ] && set -- "$@" --old-failover-name "${FAILOVER_NODE_NAME}"
		if ! "${node_tool}" "$@" > "${sync_out}" 2>/dev/null; then
			rm -f "${sync_out}" >/dev/null 2>&1
			echo_date "⚠️node-tool 同步运行节点/分流引用失败。"
			return 0
		fi
	fi
	while IFS="$(printf '\t')" read -r tag f1 f2 f3 f4 f5
	do
		case "${tag}" in
		unresolved_rule)
			echo_date "🧭分流规则保持原值：【${f1}】未能解析新目标节点。"
			;;
		summary)
			changed_default="${f1:-0}"
			changed_rules="${f2:-0}"
			synced_identities="${f3:-0}"
			unresolved="${f4:-0}"
			if [ "${changed_default}" -gt 0 ] || [ "${changed_rules}" -gt 0 ] || [ "${synced_identities}" -gt 0 ] || [ "${unresolved}" -gt 0 ]; then
				echo_date "🧭分流引用已同步：兜底调整 ${changed_default} 项，规则调整 ${changed_rules} 项，补全 identity ${synced_identities} 项，未解析 ${unresolved} 项。"
			fi
			;;
		esac
	done < "${sync_out}"
	rm -f "${sync_out}" >/dev/null 2>&1
	if [ "${inline_done}" = "1" ]; then
		echo_date "🧭运行节点/分流引用同步完成（随写入原子完成，用时 0s）。"
	else
		echo_date "🧭运行节点/分流引用同步完成，用时 $(sub_elapsed_text "${step_start}")。"
	fi
}

sub_run_cache_postwrite_steps(){
	if sub_should_refresh_runtime_caches;then
		sub_refresh_runtime_caches_async
	else
		echo_date "⚙️本次变更不影响运行缓存，跳过缓存刷新。"
	fi
}

sub_sync_running_shunt_after_write(){
	local profile_dir="${profile_root:-/var/run/fancyss-profile}"
	[ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] || return 0
	type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound || return 0
	[ -f "${profile_dir}/catalog.event" ] || [ -f "${profile_dir}/catalog.processing" ] || return 0
	[ -f /koolshare/scripts/ss_shunt_host.sh ] || return 0
	echo_date "🔄检测到订阅节点变化，正在比对当前主节点与高级分流规则引用..."
	(
		exec 233<&-
		. /koolshare/scripts/ss_shunt_host.sh && host_service catalog_sync
	) || echo_date "⚠️订阅后分流联动同步未完成，已保持原运行配置。"
}

sub_ensure_default_basic_mode(){
	local cur_mode="" cur_id="" node_mode=""
	cur_mode="$(dbus get ss_basic_mode 2>/dev/null)"
	case "${cur_mode}" in
	1|2|3|5|6|7) return 0 ;;
	esac
	cur_id="$(dbus get fss_node_current 2>/dev/null)"
	[ -n "${cur_id}" ] || cur_id="$(dbus get ssconf_basic_node 2>/dev/null)"
	if [ -n "${cur_id}" ] && type fss_get_node_field_plain >/dev/null 2>&1; then
		node_mode="$(fss_get_node_field_plain "${cur_id}" "mode" 2>/dev/null)"
	fi
	case "${node_mode}" in
	1|2|3|5|6|7) ;;
	*) node_mode="7" ;;
	esac
	dbus set ss_basic_mode="${node_mode}" >/dev/null 2>&1 || true
}

sub_after_nodes_written(){
	local input_file="$1"
	sub_run_reference_postwrite_steps "${input_file}"
	sub_ensure_default_basic_mode
	sub_run_cache_postwrite_steps
	sub_sync_running_shunt_after_write
}

sub_refresh_runtime_dns_after_airport_special_change(){
	[ "${SUB_AIRPORT_SPECIAL_CHANGED}" = "1" ] || return 0
	echo_date "⚙️机场专属节点DNS配置已更新，刷新节点域名解析运行态..."
	if [ "$(dbus get ss_basic_enable)" = "1" ];then
		sh /koolshare/ss/ssconfig.sh refresh_node_direct_dns >/dev/null 2>&1 || echo_date "⚠️订阅配置已保存，但运行中的 DNS 刷新失败，请检查专属上游后重试。"
	else
		fss_refresh_node_direct_cache >/dev/null 2>&1 || true
	fi
}

sub_validate_jsonl_file(){
	local file="$1"
	local node_tool="" out=""
	[ -s "${file}" ] || return 1
	node_tool="$(pick_node_tool 2>/dev/null)" || return 1
	SUB_VALIDATE_FAST_APPEND="0"
	set -- validate-jsonl --input "${file}" --check-fast-append
	[ "${LOCAL_SPLIT_META_VALID}" = "1" ] && [ -s "${LOCAL_SPLIT_META}" ] && set -- "$@" --meta "${LOCAL_SPLIT_META}"
	out="$("${node_tool}" "$@" 2>/dev/null)" || {
		echo_date "⚠️检测到无效的节点JSON，文件整体校验失败！"
		return 1
	}
	case "${out}" in
	*fast_append=1*)
		SUB_VALIDATE_FAST_APPEND="1"
		;;
	esac
	return 0
}

sub_count_unique_groups(){
	sub_prepare_schema2_export_jsonl >/dev/null 2>&1 || true
	sub_extract_groups_from_file "${SCHEMA2_EXPORT_JSONL}" | while IFS= read -r raw_group
	do
		local group_name
		group_name=$(normalize_group_name "${raw_group}" 2>/dev/null) || true
		[ -n "${group_name}" ] && echo "${group_name}"
	done | sed '/^$/d' | sort -u | wc -l
}

sub_apply_existing_ids_by_identity(){
	local input_file="$1"
	local output_file="$2"
	local source_map_file="${3:-${SCHEMA2_BEFORE_EXPORT_JSONL}}"
	local profile_override="${4:-}"
	local node_tool=""

	[ -f "${input_file}" ] || return 1
	[ -n "${output_file}" ] || return 1
	if [ ! -s "${source_map_file}" ];then
		sub_prepare_schema2_export_jsonl >/dev/null 2>&1 || true
		source_map_file="${SCHEMA2_EXPORT_JSONL}"
	fi
	if [ ! -s "${source_map_file}" ];then
		cp -f "${input_file}" "${output_file}"
		return 0
	fi
	node_tool="$(pick_node_tool 2>/dev/null)" || {
		cp -f "${input_file}" "${output_file}"
		return 0
	}
	set -- bind-ids --input "${input_file}" --output "${output_file}" --from "${source_map_file}"
	[ -n "${profile_override}" ] && set -- "$@" --profile-id "${profile_override}"
	"${node_tool}" "$@" >/dev/null 2>&1 || cp -f "${input_file}" "${output_file}"
	return 0
}

sub_sync_chain_shadows_from_plan() {
	local plan_file="$1"
	if type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound; then
		if [ -s "$plan_file" ] && awk -F '\t' '$1=="summary" && NF==7 && !($2+$3+$4+$5+$7) {same=1} END{exit !same}' "$plan_file"; then
			return 0
		fi
		fss_catalog_notify nodes || return 1
	fi
	local updated_ids=""

	if [ -n "${plan_file}" ] && [ -f "${plan_file}" ];then
		updated_ids="$(awk -F '\t' '$1 == "update" && $2 != "" {print $2}' "${plan_file}" 2>/dev/null | tr '\n' ' ')"
	fi
	fss_chain_sync_identity_shadows "${updated_ids}" >/dev/null 2>&1 || true
}

sub_write_nodes_schema2(){
	local input_file="$1"
	local node_tool=""
	local normalized_tmp=""
	local plan_tmp=""
	local refs_tmp=""

	[ -f "${input_file}" ] || return 1
	SUB_NODE_TOOL_PLAN_FILE_CURRENT=""
	SUB_NODE_TOOL_REFS_FILE_CURRENT=""
	node_tool="$(pick_node_tool 2>/dev/null)" || {
		echo_date "⚠️错误：未找到 node-tool 二进制文件，无法写入节点库！请重新安装 fancyss 插件。"
		return 1
	}
	plan_tmp="${input_file}.plan.$$"
	normalized_tmp="${input_file}.normalized.$$"
	refs_tmp="${input_file}.refs.$$"
	set -- json2node --input "${input_file}" --mode replace --reuse-ids --normalized-output "${normalized_tmp}" --plan-output "${plan_tmp}" --plan-format shell --sync-refs --refs-output "${refs_tmp}"
	[ -n "${CURR_NODE}" ] && set -- "$@" --old-current-id "${CURR_NODE}"
	[ -n "${CURR_NODE_NAME}" ] && set -- "$@" --old-current-name "${CURR_NODE_NAME}"
	[ -n "${FAILOVER_NODE}" ] && set -- "$@" --old-failover-id "${FAILOVER_NODE}"
	[ -n "${FAILOVER_NODE_NAME}" ] && set -- "$@" --old-failover-name "${FAILOVER_NODE_NAME}"
	if ! "${node_tool}" "$@" >/dev/null 2>&1;then
		rm -f "${plan_tmp}" "${normalized_tmp}" "${refs_tmp}" >/dev/null 2>&1
		echo_date "⚠️错误：node-tool 全量写入节点库失败！"
		return 1
	fi
	if [ -f "${normalized_tmp}" ];then
		mv -f "${normalized_tmp}" "${input_file}"
	else
		rm -f "${normalized_tmp}" >/dev/null 2>&1
	fi
	[ -f "${plan_tmp}" ] && SUB_NODE_TOOL_PLAN_FILE_CURRENT="${plan_tmp}"
	[ -s "${refs_tmp}" ] && SUB_NODE_TOOL_REFS_FILE_CURRENT="${refs_tmp}"
	fss_mark_native_schema2_storage >/dev/null 2>&1 || true
	sub_sync_chain_shadows_from_plan "${plan_tmp}"
	fss_prune_webtest_runtime_stale_nodes
	return 0
}

sub_can_fast_append_schema2(){
	[ "${SUB_VALIDATE_FAST_APPEND}" = "1" ]
}

sub_append_nodes_schema2(){
	local input_file="$1"
	local reuse_ids="${2:-1}"
	local node_tool=""
	local normalized_tmp=""
	local plan_tmp=""

	[ -f "${input_file}" ] || return 1
	SUB_NODE_TOOL_PLAN_FILE_CURRENT=""
	node_tool="$(pick_node_tool 2>/dev/null)" || {
		echo_date "⚠️错误：未找到 node-tool 二进制文件，无法追加节点！请重新安装 fancyss 插件。"
		return 1
	}
	normalized_tmp="${input_file}.append_normalized.$$"
	plan_tmp="${input_file}.append.plan.$$"
	set -- json2node --input "${input_file}" --mode append
	[ "${reuse_ids}" = "1" ] && set -- "$@" --reuse-ids
	set -- "$@" --normalized-output "${normalized_tmp}" --plan-output "${plan_tmp}" --plan-format shell
	if ! "${node_tool}" "$@" >/dev/null 2>&1;then
		rm -f "${normalized_tmp}" "${plan_tmp}" >/dev/null 2>&1
		echo_date "⚠️错误：node-tool 追加写入节点库失败！"
		return 1
	fi
	if [ -f "${normalized_tmp}" ];then
		mv -f "${normalized_tmp}" "${input_file}"
	else
		rm -f "${normalized_tmp}" >/dev/null 2>&1
	fi
	[ -f "${plan_tmp}" ] && SUB_NODE_TOOL_PLAN_FILE_CURRENT="${plan_tmp}"
	fss_mark_native_schema2_storage >/dev/null 2>&1 || true
	sub_sync_chain_shadows_from_plan "${plan_tmp}"
	fss_prune_webtest_runtime_stale_nodes
	return 0
}

sub_sync_single_source_schema2(){
	local source_tag="$1"
	local input_file="$2"
	local node_tool=""
	local normalized_tmp=""
	local plan_tmp=""
	local refs_tmp=""

	[ -n "${source_tag}" ] || return 1
	[ -f "${input_file}" ] || return 1
	node_tool="$(pick_node_tool_command "sync-source" 2>/dev/null)" || return 1
	SUB_NODE_TOOL_PLAN_FILE_CURRENT=""
	SUB_NODE_TOOL_REFS_FILE_CURRENT=""
	normalized_tmp="${input_file}.sync.normalized.$$"
	plan_tmp="${input_file}.sync.plan.$$"
	refs_tmp="${input_file}.sync.refs.$$"
	set -- sync-source --source-tag "${source_tag}" --input "${input_file}" --reuse-ids --normalized-output "${normalized_tmp}" --plan-output "${plan_tmp}" --plan-format shell --sync-refs --refs-output "${refs_tmp}"
	[ -n "${CURR_NODE}" ] && set -- "$@" --old-current-id "${CURR_NODE}"
	[ -n "${CURR_NODE_NAME}" ] && set -- "$@" --old-current-name "${CURR_NODE_NAME}"
	[ -n "${FAILOVER_NODE}" ] && set -- "$@" --old-failover-id "${FAILOVER_NODE}"
	[ -n "${FAILOVER_NODE_NAME}" ] && set -- "$@" --old-failover-name "${FAILOVER_NODE_NAME}"
	if "${node_tool}" "$@" >/dev/null 2>&1;then
		if [ -f "${normalized_tmp}" ];then
			mv -f "${normalized_tmp}" "${input_file}"
		else
			rm -f "${normalized_tmp}" >/dev/null 2>&1
		fi
		[ -f "${plan_tmp}" ] && SUB_NODE_TOOL_PLAN_FILE_CURRENT="${plan_tmp}"
		[ -s "${refs_tmp}" ] && SUB_NODE_TOOL_REFS_FILE_CURRENT="${refs_tmp}"
		fss_mark_native_schema2_storage >/dev/null 2>&1 || true
		sub_sync_chain_shadows_from_plan "${plan_tmp}"
		fss_prune_webtest_runtime_stale_nodes
		sub_refresh_node_state
		return 0
	fi
	rm -f "${normalized_tmp}" "${plan_tmp}" "${refs_tmp}" >/dev/null 2>&1
	return 1
}

sub_try_sync_single_source_fast_path(){
	local account="" source_tag=""
	local input_file=""
	local source_label=""

	[ ! -s "${SUB_REMOVED_SOURCE_TAGS_FILE}" ] || return 1
	account="$(sub_get_single_changed_source_tag 2>/dev/null)" || return 1
	[ -n "${account}" ] || return 1
	[ "${account}" != "user" ] || return 1
	input_file="$(sub_find_local_source_file "${account}" 2>/dev/null)" || return 1
	[ -f "${input_file}" ] || return 1
	# sync-source replaces all records with the specified physical group suffix.
	source_tag=$(awk -F '\t' -v key="${account}" '$1 == key {print $2}' "${DIR}/account_tags.tsv")
	[ "$(printf '%s\n' "${source_tag}" | wc -l)" -eq 1 ] && [ -n "${source_tag}" ] || return 1
	awk -F '\t' -v key="${account}" -v tag="${source_tag}" '$2 == tag && $1 != key {exit 1}' "${DIR}/account_tags.tsv" || return 1
	if [ "${LOCAL_SPLIT_META_VALID}" = "1" ] && [ -s "${LOCAL_SPLIT_META}" ];then
		source_label=$(awk -F '\t' -v key="${account}" '$3 == key {print $4; exit}' "${LOCAL_SPLIT_META}" 2>/dev/null)
	fi
	[ -n "${source_label}" ] || source_label="$(get_group_label_from_file "${input_file}" "$(get_sub_group_fallback_by_hash "${source_tag}")")"

	SUB_FAST_APPEND_USED=0
	echo_date "🧭检测到仅【${source_label:-${source_tag}}】来源发生变化，尝试单来源快速同步..."
	sub_capture_active_nodes
	echo_date "⌛节点写入前准备..."
	echo_date "😀准备完成！"
	echo_date "ℹ️开始写入节点..."
	echo_date "🧭正在执行来源级同步：生成变更计划并更新该来源节点..."
	if ! sub_sync_single_source_schema2 "${source_tag}" "${input_file}";then
		echo_date "⚠️来源级快速同步失败，回退全量写入路径。"
		return 1
	fi
	echo_date "😀节点信息写入成功！"
	sub_schedule_background_sync
	sub_after_nodes_written "${input_file}"
	find $DIR -name "local_*.txt" | sort -n | xargs cat >$DIR/ss_nodes_new.txt
	cp -f "$DIR/ss_nodes_new.txt" "${LOCAL_NODES_BAK}"
	echo_date "🧹一点点清理工作..."
	echo_date "🎉所有订阅任务完成，请等待6秒，或者手动关闭本窗口！"
	echo_date "==================================================================="
	return 0
}

sub_restore_active_nodes_after_rewrite(){
	local restore_current="" restore_failover=""
	if [ -n "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ] && [ -f "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" ];then
		restore_current="$(awk -F '\t' '$1 == "current" {print $4; exit}' "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" 2>/dev/null)"
		restore_failover="$(awk -F '\t' '$1 == "failover" {print $4; exit}' "${SUB_NODE_TOOL_PLAN_FILE_CURRENT}" 2>/dev/null)"
	fi
	[ -z "${restore_current}" ] && restore_current="$(sub_list_node_ids | sed -n '1p')"
	fss_set_current_node_id "${restore_current}"
	fss_set_failover_node_id "${restore_failover}"
}

# 节点状态刷新放到具体订阅流程内执行，避免脚本加载阶段无日志阻塞。

# 订阅流程说明：
# 1. 导出本地节点并按来源拆分为文件；
# 2. 下载并解析每个订阅来源；
# 3. 对比在线节点与本地节点差异；
# 4. 生成写入文件并按需更新 dbus。

set_lock(){
	exec 233>"${LOCK_FILE}"
	if [ "${FSS_SUBSCRIBE_LOCK_WAIT}" = "1" ]; then
		if ! flock -n 233; then
			echo_date "检测到订阅脚本已经在运行，等待当前任务完成..."
			if ! __timeout_run 120 flock 233; then
				echo_date "⚠️订阅锁等待超时，可能存在上一次任务残留，请稍后重试。"
				exit 1
			fi
			echo_date "订阅锁已释放，继续执行当前订阅任务。"
		fi
		return 0
	fi
	flock -n 233 || {
		echo_date "订阅任务正在运行，请稍后再试。"
		exit 1
	}
}

unset_lock(){
	# Waiting jobs hold this inode too. Keep the lock file for the next opener.
	flock -u 233
}

json2skipd(){
	local file_name=$1
	if [ "${SUB_FAST_APPEND}" = "1" ];then
		sub_append_nodes_schema2 "${DIR}/${file_name}.txt" "${SUB_FAST_APPEND_REUSE}" || {
			SUB_FAST_APPEND=0
			SUB_FAST_APPEND_REUSE=1
			return 1
		}
		SUB_FAST_APPEND_USED=1
		SUB_FAST_APPEND=0
		SUB_FAST_APPEND_REUSE=1
		if [ -z "$(fss_get_current_node_id)" ];then
			local first_id=$(sub_list_node_ids | sed -n '1p')
			[ -n "${first_id}" ] && fss_set_current_node_id "${first_id}"
		fi
		echo_date "😀节点信息写入成功！"
		sub_schedule_background_sync
		sub_refresh_node_state
		return 0
	fi
	sub_write_nodes_schema2 "${DIR}/${file_name}.txt" || return 1
	if [ "${SUB_REWRITE_ALL}" = "1" ];then
		sub_restore_active_nodes_after_rewrite "${DIR}/${file_name}.txt"
		SUB_REWRITE_ALL=0
	elif [ -z "$(fss_get_current_node_id)" ];then
		local first_id=$(sub_list_node_ids | sed -n '1p')
		[ -n "${first_id}" ] && fss_set_current_node_id "${first_id}"
	fi
	fss_prune_webtest_runtime_stale_nodes
	echo_date "😀节点信息写入成功！"
	sub_schedule_background_sync
	sub_refresh_node_state
	return 0
}

normalize_group_name(){
	local raw_group="$1"
	[ -z "${raw_group}" ] && return 1
	[ "${raw_group}" == "null" ] && return 1
	local real_group=$(echo "${raw_group}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed 's/_[^_]\+$//')
	case "${real_group}" in
	""|"null"|"_")
		return 1
		;;
	*)
		echo -n "${real_group}"
		return 0
		;;
	esac
}

get_sub_group_fallback_by_hash(){
	local sub_hash="$1"
	[ -z "${sub_hash}" ] && return 1
	local online_sub_urls=$(sub_get_online_urls)
	local online_sub_url sublink_url source_tag legacy_tag
	for online_sub_url in ${online_sub_urls}
	do
		sublink_url=$(echo "${online_sub_url}" | sed 's/%20/ /g')
		source_tag=$(sub_get_source_tag_from_url "${sublink_url}")
		legacy_tag=$(sub_get_legacy_tag_from_url "${sublink_url}")
		if [ "${source_tag}" = "${sub_hash}" ] || [ "${legacy_tag}" = "${sub_hash}" ];then
			get_domain_name "${sublink_url}"
			return 0
		fi
	done
	return 1
}

get_file_group_fallback(){
	local file_name=$(basename "$1")
	local sub_hash=""
	case "${file_name}" in
	local_0_user.txt)
		return 1
		;;
	local_*_*.txt)
		sub_hash=$(echo "${file_name}" | sed -n 's/^local_[0-9]\+_\([^.]\+\)\.txt$/\1/p')
		;;
	online_*_*.txt)
		sub_hash=$(echo "${file_name}" | sed -n 's/^online_[0-9]\+_\([^.]\+\)\.txt$/\1/p')
		;;
	esac
	[ -n "${sub_hash}" ] && get_sub_group_fallback_by_hash "${sub_hash}"
}

get_group_label_from_file(){
	local file_path="$1"
	local fallback_name="$2"
	local first_group=""
	local real_group=""
	local first_meta=""
	local sep="$(printf '\037')"
	[ -z "${file_path}" -o ! -f "${file_path}" ] && echo -n "${fallback_name}" && return 0
	first_meta="$(sub_first_line_meta_tsv "${file_path}")" || first_meta=""
	IFS="${sep}" read -r _first_airport _first_scope _first_hash first_group <<-EOF
	${first_meta}
	EOF
	real_group=$(normalize_group_name "${first_group}")
	if [ -n "${real_group}" ];then
		echo -n "${real_group}"
		return 0
	fi
	local group_label=$(sub_extract_groups_from_file "${file_path}" | while IFS= read -r raw_group
	do
		real_group=$(normalize_group_name "${raw_group}")
		[ -n "${real_group}" ] && echo "${real_group}"
	done | sort -u | sed '/^$/d' | sed 's/$/ + /g' | sed ':a;N;$!ba;s#\n##g' | sed 's/ + $//g')
	if [ -n "${group_label}" ];then
		echo -n "${group_label}"
	else
		echo -n "${fallback_name}"
	fi
}

sub_rewrite_group_label_for_file(){
	local file_path="$1"
	local group_label="$2"
	local source_tag="$3"
	local tmp_file="${file_path}.group.$$"
	local group_hash="" sub_tool=""
	[ -f "${file_path}" ] || return 1
	[ -n "${group_label}" ] || return 1
	[ -n "${source_tag}" ] || return 1
	sub_tool="$(pick_sub_tool 2>/dev/null)" || return 1
	group_hash="${group_label}_${source_tag}"
	"${sub_tool}" jsonl-meta --input "${file_path}" --action rewrite-group --group-hash "${group_hash}" --output "${tmp_file}" >/dev/null 2>&1 || {
		rm -f "${tmp_file}"
		return 1
	}
	mv -f "${tmp_file}" "${file_path}"
}

sub_resolve_online_group_label(){
	local file_path="$1"
	local domain_name="$2"
	local payload_kind="$3"
	local download_filename="$4"
	local raw_group=""
	local domain_label=""
	local file_label=""

	[ -n "${domain_name}" ] || return 1
	raw_group="$(get_group_label_from_file "${file_path}" "" 2>/dev/null)"
	domain_label="$(sub_conf_lookup_domain_airport_label "${domain_name}" 2>/dev/null)"
	if [ -n "${domain_label}" ];then
		printf '%s\n' "${domain_label}"
		return 0
	fi
	if [ -n "${raw_group}" ] && [ "${raw_group}" != "${domain_name}" ];then
		printf '%s\n' "${raw_group}"
		return 0
	fi
	if [ "${payload_kind}" = "clash-yaml" ] && [ -n "${download_filename}" ];then
		file_label="$(sub_conf_lookup_clash_prefix_airport_label "${download_filename}" 2>/dev/null)"
		if [ -n "${file_label}" ];then
			printf '%s\n' "${file_label}"
			return 0
		fi
	fi
	if [ -n "${raw_group}" ];then
		printf '%s\n' "${raw_group}"
	else
		printf '%s\n' "${domain_name}"
	fi
}

sub_find_local_source_file(){
	local source_tag="$1"
	local matches=""
	local first_match=""
	local match_count=0

	[ -n "${source_tag}" ] || return 1
	if [ "${LOCAL_SPLIT_META_VALID}" = "1" ] && [ -s "${LOCAL_SPLIT_META}" ];then
		matches=$(awk -F '\t' -v source_tag="${source_tag}" '$3 == source_tag {print $1}' "${LOCAL_SPLIT_META}" 2>/dev/null)
	else
		matches=$(find "${DIR}" -name "local_*_${source_tag}.txt" 2>/dev/null | sort -n)
	fi
	first_match=$(printf '%s\n' "${matches}" | sed '/^$/d' | sed -n '1p')
	match_count=$(printf '%s\n' "${matches}" | sed '/^$/d' | wc -l)
	[ -n "${first_match}" ] || return 1
	if [ "${match_count}" -gt "1" ];then
		echo_date "⚠️检测到来源【${source_tag}】对应多个本地节点文件，优先使用第一份进行对比。"
	fi
	printf '%s' "${first_match}"
}

nodes2files(){
	local node_tool="" export_err="${DIR}/export_sources.err"
	rm -rf "$DIR"/local_*.txt "${LOCAL_SPLIT_META}" "${DIR}/account_tags.tsv" "${DIR}/unbound_accounts" "${DIR}/long_hash_accounts" "${export_err}"
	LOCAL_SPLIT_META_VALID=0
	node_tool="$(pick_node_tool 2>/dev/null)" || {
		echo_date "⚠️错误：未找到 node-tool 二进制文件，无法导出节点库！请重新安装 fancyss 插件。"
		exit 1
	}
	if ! "${node_tool}" export-sources \
		--from-profiles \
		--output-dir "${DIR}" \
		--meta "${LOCAL_SPLIT_META}" \
		--all-jsonl "${LOCAL_NODES_SPL}" \
		--format shell >/dev/null 2>"${export_err}"; then
		if grep -q "AmbiguousLegacyAccount" "${export_err}" 2>/dev/null; then
			echo_date "⚠️无法唯一识别旧订阅节点的归属，已保留节点和引用，请核对订阅来源。"
			rm -f "${export_err}"
			return 1
		fi
		rm -f "${export_err}"
		echo_date "⚠️节点文件处理失败！请重启路由器后重试！"
		exit 1
	fi
	rm -f "${export_err}"
	if [ -f "${LOCAL_NODES_SPL}" ];then
		echo_date "📁所有本地节点成功整理到文件：${LOCAL_NODES_SPL}"
		cp -f "${LOCAL_NODES_SPL}" "${LOCAL_NODES_BAK}"
		cp -f "${LOCAL_NODES_SPL}" "${SCHEMA2_EXPORT_JSONL}"
	else
		echo_date "⚠️节点文件处理失败！请重启路由器后重试！"
		exit 1
	fi
	LOCAL_SPLIT_META_VALID=1
}

nodes_stats(){
	echo_date "-----------------------------------"
	local GROP
	local NUBS
	local TTNODE
	local NFILES=$(find $DIR -name "local_*.txt" | sort -n)
	if [ "${LOCAL_SPLIT_META_VALID}" = "1" ] && [ -s "${LOCAL_SPLIT_META}" ];then
		TTNODE=$(awk -F '\t' '{total += $2} END {print total + 0}' "${LOCAL_SPLIT_META}" 2>/dev/null)
		echo_date "📢当前节点统计信息：共有节点${TTNODE}个，其中："
		while IFS='	' read -r file count group_hash group_label
		do
			[ -n "${file}" ] || continue
			NUBS="${count}"
			if [ "$(basename "${file}")" == "local_0_user.txt" ];then
				GROP_NAME="😛【用户自添加】节点"
			else
				[ -n "${group_label}" ] || group_label=$(get_group_label_from_file "${file}" "$(get_sub_group_fallback_by_hash "${group_hash}")")
				GROP_NAME="🚀【${group_label}】机场节点"
			fi
			echo_date "${GROP_NAME}: ${NUBS}个"
		done < "${LOCAL_SPLIT_META}"
	elif [ -n "${NFILES}" ];then
		TTNODE=$(cat ${LOCAL_NODES_BAK} 2>/dev/null| wc -l)
		echo_date "📢当前节点统计信息：共有节点${TTNODE}个，其中："
		for file in ${NFILES}
		do
			local fallback_name=$(get_file_group_fallback "${file}")
			GROP=$(get_group_label_from_file "${file}" "${fallback_name}")
			NUBS=$(cat $file | wc -l)
			if [ "$(basename "${file}")" == "local_0_user.txt" ];then
				GROP_NAME="😛【用户自添加】节点"
			else
				GROP_NAME="🚀【${GROP}】机场节点"
			fi
			echo_date "${GROP_NAME}: ${NUBS}个"
		done
	else
		echo_date "📢当前尚无任何节点...继续！"
	fi
	echo_date "-----------------------------------"
}

remove_null(){
	local node_tool=""
	local prune_log=""
	local removed_any=0
	local action source_tag group_label count path

	if [ "${SEQ_NU}" == "0" ];then
		return
	fi
	[ "${LOCAL_SPLIT_META_VALID}" = "1" ] && [ -s "${LOCAL_SPLIT_META}" ] || return
	[ -s "${ACTIVE_SOURCE_TAGS}" ] || return
	node_tool="$(pick_node_tool_command "prune-export-sources" 2>/dev/null)" || {
		echo_date "⚠️错误：未找到支持 prune-export-sources 的 node-tool，跳过失效来源清理！"
		return 1
	}
	prune_log="${LOCAL_SPLIT_META}.prune.$$"
	if ! "${node_tool}" prune-export-sources --meta "${LOCAL_SPLIT_META}" --active-source-tags "${ACTIVE_SOURCE_TAGS}" --format shell > "${prune_log}" 2>/dev/null;then
		rm -f "${prune_log}" >/dev/null 2>&1
		echo_date "⚠️错误：node-tool 清理失效订阅来源失败！"
		return 1
	fi
	while IFS='	' read -r action source_tag group_label count path
	do
		[ "${action}" = "remove" ] || continue
		echo_date "⚠️检测到【${group_label:-${source_tag}}】机场已经不再订阅！尝试删除该订阅的节点！"
		sub_mark_removed_source_tag "${source_tag}"
		removed_any=1
	done < "${prune_log}"
	rm -f "${prune_log}" >/dev/null 2>&1
	if [ "${removed_any}" = "1" ];then
		SUB_LOCAL_CHANGED=1
	fi
	return 0
}

clear_nodes(){
	echo_date "⌛节点写入前准备..."
	if [ "${SUB_FAST_APPEND}" = "1" ];then
		echo_date "😀准备完成！"
		return 0
	fi
	sub_capture_active_nodes
	SUB_REWRITE_ALL=1
	echo_date "😀准备完成！"
	return 0
}

get_type_name() {
	case "$1" in
		0)
			echo "ss"
		;;
		1)
			echo "ssr"
		;;
		3)
			echo "V2ray"
		;;
		4)
			echo "xray"
		;;
		5)
			echo "trojan"
		;;
		6)
			echo "NaïveProxy"
		;;
		7)
			echo "tuic"
		;;
		8)
			echo "hysteria2"
		;;
		9)
			echo "AnyTLS"
		;;
		10)
			echo "Chain"
		;;
		11)
			echo "Mieru"
		;;
	esac
}

# 清除已有的所有旧配置的节点
remove_all_node(){
	local node_tool="" conf1 conf2
	echo_date "删除所有节点信息！"
	node_tool="$(pick_node_tool 2>/dev/null)" || {
		echo_date "⚠️错误：未找到 node-tool 二进制文件，无法删除节点！请重新安装 fancyss 插件。"
		return 1
	}
	"${node_tool}" delete-nodes --all >/dev/null 2>&1 || {
		echo_date "⚠️错误：node-tool 清空节点库失败！"
		return 1
	}
	fss_mark_native_schema2_storage >/dev/null 2>&1 || true
	# remove group name
	for conf1 in $(dbus list ss_online_group|awk -F"=" '{print $1}')
	do
		dbus remove ${conf1}
	done
	# remove group hash
	for conf2 in $(dbus list ss_online_hash|awk -F"=" '{print $1}')
	do
		dbus remove ${conf2}
	done
	fss_refresh_node_direct_cache >/dev/null 2>&1
	fss_clear_airport_special_confs >/dev/null 2>&1 || true
	echo_date "删除成功！"
}

# 删除所有订阅节点
remove_sub_node(){
	local node_tool="" subscribe_count conf1 conf2
	echo_date "删除所有订阅节点信息...自添加的节点不受影响！"
	node_tool="$(pick_node_tool 2>/dev/null)" || {
		echo_date "⚠️错误：未找到 node-tool 二进制文件，无法删除订阅节点！请重新安装 fancyss 插件。"
		return 1
	}
	subscribe_count=$("${node_tool}" stat --format json 2>/dev/null | sed -n 's/.*"subscribe":\([0-9][0-9]*\).*/\1/p' | sed -n '1p')
	[ -n "${subscribe_count}" ] || subscribe_count=0
	if [ "${subscribe_count}" = "0" ];then
		echo_date "节点列表内不存在任何订阅来源节点，退出！"
		return 1
	fi
	"${node_tool}" delete-nodes --all-subscribe >/dev/null 2>&1 || {
		echo_date "⚠️错误：node-tool 删除订阅节点失败！"
		return 1
	}
	for conf1 in $(dbus list ss_online_group|awk -F"=" '{print $1}')
	do
		dbus remove ${conf1}
	done
	for conf2 in $(dbus list ss_online_hash|awk -F"=" '{print $1}')
	do
		dbus remove ${conf2}
	done
	fss_refresh_node_direct_cache >/dev/null 2>&1
	fss_clear_airport_special_confs >/dev/null 2>&1 || true
	fss_schedule_webtest_cache_warm "" "${SUB_WEBTEST_WARM_LOG}" >/dev/null 2>&1
	echo_date "所有订阅节点信息已经成功删除！"
	sub_refresh_node_state
	return 0
}

sub_log_unsupported_scheme_summary(){
	local summary_file="$1"
	local line=""
	[ -s "${summary_file}" ] || return 0
	tail -n +3 "${summary_file}" 2>/dev/null | while IFS= read -r line || [ -n "${line}" ]
	do
		[ -n "${line}" ] && echo_date "${line}"
	done
}

# Decode URI components once. A literal plus is data in a TUIC password.
get_domain_name(){
	echo "$1" | sed -e 's|^[^/]*//||' -e 's|/.*$||' | awk -F ":" '{print $1}'
}

proxy_rule(){
	# wget don't support socks proxy, use this mothod to use current proxy
	local ACTION="$1"
	local DOMAIN="$2"
	local ROUTER_SET="router"
	local _slot=""
	if [ -s /tmp/fancyss-host/active ]; then
		read -r _slot </tmp/fancyss-host/active 2>/dev/null || _slot=""
		if [ -n "${_slot}" ] && [ -s "/tmp/fancyss-host/${_slot}/dual/dual.json" ]; then
			local _live_set=""
			_live_set=$(jq -r '.v4.sets.router // empty' "/tmp/fancyss-host/${_slot}/dual/dual.json" 2>/dev/null)
			[ -n "${_live_set}" ] && ROUTER_SET="${_live_set}"
		fi
	fi
	case "${ACTION}" in
	add)
		rm -rf /tmp/fancyss_sublink_ips.txt
		run5 dnsclient --all -4 -p 53 -t 2 -i 1 @223.5.5.5 "${DOMAIN}" 2>/dev/null | grep -Eo '^([0-9]{1,3}\.){3}[0-9]{1,3}$' >/tmp/fancyss_sublink_ips.txt
		if [ -f "/tmp/fancyss_sublink_ips.txt" ];then
			while read SUB_IP
			do
				#echo_date "add ${SUB_IP} to ipset: ${ROUTER_SET}"
				ipset -! add "${ROUTER_SET}" ${SUB_IP} >/dev/null 2>&1
			done </tmp/fancyss_sublink_ips.txt
			return 0
		else
			return 1
		fi
		;;
	del)
		if [ -f "/tmp/fancyss_sublink_ips.txt" ];then
			while read SUB_IP
			do
				#echo_date "del ${SUB_IP} to ipset: ${ROUTER_SET}"
				ipset -! del "${ROUTER_SET}" ${SUB_IP} >/dev/null 2>&1
			done </tmp/fancyss_sublink_ips.txt
			rm -f /tmp/fancyss_sublink_ips.txt >/dev/null 2>&1
			return 0
		else
			return 1
		fi
		;;
	esac
}

get_model(){
	local ODMPID=$(nvram get odmpid)
	local PRODUCTID=$(nvram get productid)
	if [ -n "${ODMPID}" ];then
		MODEL="${ODMPID}"
	else
		MODEL="${PRODUCTID}"
	fi
}

get_fw_type() {
	local KS_TAG=$(nvram get extendno|grep -Eo "kool.+")
	if [ -d "/koolshare" ];then
		if [ -n "${KS_TAG}" ];then
			# 官改固件
			FW_TYPE="AsusWRT"
			FW_MOD="${KS_TAG}"
		else
			# 梅林改版固件
			FW_TYPE="AsusWRT-Merlin"
			FW_MOD="koolcenter"
		fi
	else
		if [ "$(uname -o|grep Merlin)" ];then
			# 梅林原版
			FW_TYPE="AsusWRT-Merlin"
			FW_MOD="unknown"
		else
			FW_TYPE="AsusWRT"
			FW_MOD="unknown"
		fi
	fi
}

get_fw_ver(){
	local _buildno=$(nvram get buildno)
	local _extendno=$(nvram get extendno)
	if [ -n "${_buildno}" -a -n "${_extendno}" ];then
		fw_version="$(nvram get buildno)_$(nvram get extendno)"
	else
		fw_version="unknown"
	fi
}

get_ua(){
	# UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"
	# UA="AsusWRT-Merlin/koolcenter/RT-BE88U/102.6/fancyss/hndv8/full/3.3.9"
	# UA="AsusWRT/koolcenter/RT-BE88U/102.5/fancyss/mtk/lite/3.3.9"
	# UA="系统名/改版方/机型/固件版本/fancyss/fancyss平台类型/fancyss类型/fancyss版本"
	get_fw_type
	get_model
	get_fw_ver
	local pkg_name=$(dbus get ss_basic_pkg_name)
	local pkg_arch=$(dbus get ss_basic_pkg_arch)
	local pkg_type=$(dbus get ss_basic_pkg_type)
	[ -n "${pkg_name}" ] || pkg_name=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_NAME=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
	[ -n "${pkg_arch}" ] || pkg_arch=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_ARCH=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
	[ -n "${pkg_type}" ] || pkg_type=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_TYPE=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
	local pkg_vers=$(dbus get ss_basic_version_local)
	local ua_mode="${SUB_ACTIVE_UA_MODE}"
	local ua_preset="${SUB_ACTIVE_UA_PRESET}"
	local ua_custom="${SUB_ACTIVE_UA_CUSTOM}"

	[ -n "${ua_mode}" ] || ua_mode="fixed"
	case "${ua_mode}" in
	custom)
		printf '%s' "${ua_custom}"
		return 0
		;;
	auto)
		ua_preset="${ua_preset:-default}"
		;;
	inherit|"")
		_UA=$(dbus get ss_basic_online_ua)
		ua_preset="$(subprof_ua_preset_from_legacy_value "${_UA}")"
		;;
	fixed|*)
		ua_preset="${ua_preset:-default}"
		;;
	esac

	case "${ua_preset}" in
	default)
		echo -n "${FW_TYPE}|${FW_MOD}|${MODEL}|${fw_version}|${pkg_name}|${pkg_arch}|${pkg_type}|${pkg_vers}|curl|v2rayN"
		;;
	mihomo)
		echo -n "mihomo/1.19.10"
		;;
	clash_verge)
		echo -n "clash-verge/v2.4.0"
		;;
	singbox)
		echo -n "sing-box/1.11.0"
		;;
	curl)
		echo -n ""
		;;
	v2rayn)
		echo -n "v2rayn"
		;;
	v2rayng)
		echo -n "v2rayng"
		;;
	shadowrocket)
		echo -n "shadowrocket"
		;;
	*)
		echo -n "${FW_TYPE}|${FW_MOD}|${MODEL}|${fw_version}|${pkg_name}|${pkg_arch}|${pkg_type}|${pkg_vers}|curl|v2rayN"
		;;
	esac
	#&flag=shadowrocket
	#&flag=v2rayn
}

sub_auto_ua_cache_path(){
	local cache_dir="/koolshare/configs/fancyss/subscribe_cache"
	mkdir -p "${cache_dir}" >/dev/null 2>&1 || true
	printf '%s/ua_%s.txt' "${cache_dir}" "${SUB_LINK_HASH}"
}

sub_http_status_is_ok(){
	local header_file="$1"
	local code=""
	[ -s "${header_file}" ] || return 1
	code="$(tr -d '\r' < "${header_file}" 2>/dev/null | awk '/^HTTP\/[0-9.]*[[:space:]]+[0-9][0-9][0-9]/ {c=$2} END {print c}')"
	case "${code}" in
	2??) return 0 ;;
	*) return 1 ;;
	esac
}

sub_probe_payload_score(){
	local body_file="$1"
	local header_file="$2"
	local size=0
	local sample=""
	local sub_tool_bin=""
	local summary=""
	local node_count=""
	[ -s "${body_file}" ] || { echo 0; return 1; }
	sub_http_status_is_ok "${header_file}" || { echo 0; return 1; }
	size="$(wc -c < "${body_file}" 2>/dev/null | tr -d '[:space:]')"
	[ -n "${size}" ] && [ "${size}" -ge 16 ] || { echo 0; return 1; }
	sample="$(head -c 4096 "${body_file}" 2>/dev/null | tr -d '\000')"
	if printf '%s' "${sample}" | grep -Eiq '<!DOCTYPE|<html|<head|<body'; then
		echo 0
		return 1
	fi
	sub_tool_bin="$(pick_sub_tool 2>/dev/null || true)"
	if [ -n "${sub_tool_bin}" ]; then
		summary="$("${sub_tool_bin}" summary --input "${body_file}" 2>/dev/null || true)"
		if [ -n "${summary}" ]; then
			local real_count="" payload_kind="" kind_bonus=0
			node_count="$(printf '%s' "${summary}" | sed -n 's/.*"node_count":\([0-9][0-9]*\).*/\1/p')"
			real_count="$(printf '%s' "${summary}" | sed -n 's/.*"real_node_count":\([0-9][0-9]*\).*/\1/p')"
			payload_kind="$(printf '%s' "${summary}" | sed -n 's/.*"kind":"\([^"]*\)".*/\1/p')"
			[ -n "${real_count}" ] || real_count="${node_count}"
			[ "${payload_kind}" = "clash-yaml" ] && kind_bonus=5
			if [ -n "${real_count}" ] && [ "${real_count}" -gt 0 ]; then
				echo $((100 + real_count * 10 + kind_bonus))
				return 0
			fi
			if [ -n "${node_count}" ] && [ "${node_count}" -gt 0 ]; then
				echo $((10 + node_count))
				return 0
			fi
			echo 0
			return 1
		fi
	fi
	# sub-tool returned UnsupportedInputKind: allow JSON outbounds (e.g. Xray/XDRIVE JSON)
	if printf '%s' "${sample}" | grep -q '"outbounds"'; then
		echo 2
		return 0
	fi
	echo 0
	return 1
}

sub_keep_last_http_header_block(){
	local src_hdr="$1"
	local dst_hdr="$2"
	[ -s "${src_hdr}" ] || { rm -f "${dst_hdr}" >/dev/null 2>&1; return 0; }
	tr -d '\r' < "${src_hdr}" 2>/dev/null | awk '
		/^[[:space:]]*HTTP\/[0-9.]*[[:space:]]+[0-9][0-9][0-9]/ {
			sub(/^[[:space:]]+/, "")
			buf = $0 "\n"
			seen = 1
			next
		}
		seen {
			sub(/^[[:space:]]+/, "")
			buf = buf $0 "\n"
		}
		END {
			if (seen) printf "%s", buf
		}
	' > "${dst_hdr}" 2>/dev/null
}

sub_curl_fetch_with_ua(){
	local url_encode="$1"
	local ua="$2"
	local net_mode="$3"
	local out_body="$4"
	local out_hdr="$5"
	local max_time="${6:-8}"
	local raw_hdr="${out_hdr}.raw"
	local rc=1
	rm -f "${out_body}" "${out_hdr}" "${raw_hdr}" >/dev/null 2>&1
	set -- -sSk -L -D "${raw_hdr}" --connect-timeout 5 -m "${max_time}"
	[ -n "${ua}" ] && set -- "$@" --user-agent "${ua}"
	[ "${net_mode}" = "proxy" ] && set -- "$@" -x socks5h://127.0.0.1:23456
	run "${SUB_CURL_BIN:-/tmp/curl-subscribe}" "$@" -o "${out_body}" "${url_encode}" 2>/dev/null
	rc=$?
	if [ -s "${raw_hdr}" ]; then
		sub_keep_last_http_header_block "${raw_hdr}" "${out_hdr}"
	fi
	rm -f "${raw_hdr}" >/dev/null 2>&1
	return "${rc}"
}

sub_auto_ua_try_pass(){
	local url_encode="$1"
	local net_mode="$2"
	local header_file="$(sub_header_file_path "${SUB_LINK_HASH:0:4}")"
	local target_body="${DIR}/sub_file_encode_${SUB_LINK_HASH:0:4}.txt"
	local cache_file="$(sub_auto_ua_cache_path)"
	local cached_ua=""
	local first_ua="v2rayN/7.12.0"
	local used_cache="0"
	local probe_dir="/tmp/fss_sub_ua_probe.$$"
	local rc=1
	local score=0

	rm -rf "${probe_dir}" >/dev/null 2>&1
	mkdir -p "${probe_dir}" >/dev/null 2>&1

	if [ -s "${cache_file}" ]; then
		cached_ua="$(head -n1 "${cache_file}" 2>/dev/null | tr -d '\r\n')"
	fi
	if [ -n "${cached_ua}" ]; then
		first_ua="${cached_ua}"
		used_cache="1"
		echo_date "🪧自动检测优先复用上次成功 UA：${first_ua}"
	else
		echo_date "🪧自动检测首选 UA：${first_ua}"
	fi

	sub_curl_fetch_with_ua "${url_encode}" "${first_ua}" "${net_mode}" "${probe_dir}/0.body" "${probe_dir}/0.hdr" 8
	rc=$?
	score="$(sub_probe_payload_score "${probe_dir}/0.body" "${probe_dir}/0.hdr")"
	if [ "${rc}" = "0" ] && [ "${score}" -gt 0 ]; then
		mv -f "${probe_dir}/0.body" "${target_body}"
		mv -f "${probe_dir}/0.hdr" "${header_file}"
		SUB_LAST_DOWNLOAD_UA="${first_ua}"
		printf '%s\n' "${first_ua}" > "${cache_file}" 2>/dev/null || true
		rm -rf "${probe_dir}" >/dev/null 2>&1
		return 0
	fi

	# If we received no HTTP header at all, the network path itself failed; don't fan out 8 probes on a dead route.
	if [ "${rc}" != "0" ] && [ ! -s "${probe_dir}/0.hdr" ]; then
		rm -rf "${probe_dir}" >/dev/null 2>&1
		return 2
	fi

	if [ "${used_cache}" = "1" ]; then
		echo_date "🔍上次缓存 UA 未获取到有效订阅，启动多 UA 并发探测..."
	else
		echo_date "🔍首选 UA 未获取到有效订阅，启动多 UA 并发探测..."
	fi

	local pids="" idx=0 cand=""
	local cand_list="mihomo/1.19.10
v2rayN/7.12.0
Shadowrocket/2400
clash-verge/v2.4.0
sing-box/1.11.0
v2rayNG/1.9.35
ClashMetaForAndroid/2.11.0
mihomo/1.19.10 clash.meta
mihomo/1.19.10 clash.meta v2rayN/7.12.0 Shadowrocket/2400"

	local old_ifs="${IFS}"
	IFS='
'
	for cand in ${cand_list}; do
		[ -n "${cand}" ] || continue
		[ "${cand}" = "${first_ua}" ] && continue
		idx=$((idx + 1))
		printf '%s\n' "${cand}" > "${probe_dir}/${idx}.ua"
		(
			exec >/dev/null 2>&1
			sub_curl_fetch_with_ua "${url_encode}" "${cand}" "${net_mode}" "${probe_dir}/${idx}.body" "${probe_dir}/${idx}.hdr" 8
			printf '%s\n' "$?" > "${probe_dir}/${idx}.rc"
		) 8>&- 9>&- &
		pids="${pids} $!"
	done
	IFS="${old_ifs}"

	local p=""
	for p in ${pids}; do
		wait "${p}" >/dev/null 2>&1 || true
	done

	local best_idx=0 best_score=0 best_size=0 i=1 c_rc=1 c_score=0 c_size=0
	while [ "${i}" -le "${idx}" ]; do
		c_rc=1
		[ -f "${probe_dir}/${i}.rc" ] && read -r c_rc < "${probe_dir}/${i}.rc"
		if [ "${c_rc}" = "0" ]; then
			c_score="$(sub_probe_payload_score "${probe_dir}/${i}.body" "${probe_dir}/${i}.hdr")"
			if [ "${c_score}" -gt 0 ]; then
				c_size="$(wc -c < "${probe_dir}/${i}.body" 2>/dev/null | tr -d '[:space:]')"
				[ -n "${c_size}" ] || c_size=0
				if [ "${c_score}" -gt "${best_score}" ] || { [ "${c_score}" -eq "${best_score}" ] && [ "${c_size}" -gt "${best_size}" ]; }; then
					best_idx="${i}"
					best_score="${c_score}"
					best_size="${c_size}"
				fi
			fi
		fi
		i=$((i + 1))
	done

	if [ "${best_idx}" -gt 0 ]; then
		local win_ua=""
		win_ua="$(head -n1 "${probe_dir}/${best_idx}.ua" 2>/dev/null | tr -d '\r\n')"
		mv -f "${probe_dir}/${best_idx}.body" "${target_body}"
		mv -f "${probe_dir}/${best_idx}.hdr" "${header_file}"
		SUB_LAST_DOWNLOAD_UA="${win_ua}"
		printf '%s\n' "${win_ua}" > "${cache_file}" 2>/dev/null || true
		echo_date "🪧自动检测并发探测命中 UA：${win_ua}"
		rm -rf "${probe_dir}" >/dev/null 2>&1
		return 0
	fi

	rm -rf "${probe_dir}" >/dev/null 2>&1
	return 1
}

SUB_CURL_BIN="/tmp/curl-subscribe"
SUB_CURL_SRC="/koolshare/bin/curl-fancyss"

sub_prepare_curl_bin(){
	local src="${SUB_CURL_SRC:-/koolshare/bin/curl-fancyss}"
	local dst="${SUB_CURL_BIN:-/tmp/curl-subscribe}"

	if [ ! -f "${src}" ] || [ ! -x "${src}" ]; then
		echo_date "⚠️本地 curl 命令不可用（缺少可执行的 ${src}），跳过 curl 订阅下载。"
		SUB_LAST_DOWNLOAD_ERROR="local curl unavailable"
		return 1
	fi
	if [ ! -L "${dst}" ] || [ ! -f "${dst}" ] || [ ! -x "${dst}" ]; then
		ln -sf "${src}" "${dst}" 2>/dev/null || {
			echo_date "⚠️本地 curl 订阅链接创建失败（${dst}），跳过 curl 订阅下载。"
			SUB_LAST_DOWNLOAD_ERROR="local curl unavailable"
			return 1
		}
	fi
	if [ ! -f "${dst}" ] || [ ! -x "${dst}" ]; then
		echo_date "⚠️本地 curl 订阅命令不可执行（${dst}），跳过 curl 订阅下载。"
		SUB_LAST_DOWNLOAD_ERROR="local curl unavailable"
		return 1
	fi
	return 0
}

download_by_curl_auto_ua(){
	local url_encode="$1"
	local pass_rc=1
	echo_date "⬇️使用curl下载订阅（UA自动检测）..."
	SUB_LAST_DOWNLOAD_TOOL="curl"
	SUB_LAST_DOWNLOAD_PATH="shell"
	sub_prepare_curl_bin || return 1
	if [ "${SUB_BY_PROXY}" == "0" ]; then
		SUB_LAST_DOWNLOAD_MODE="direct"
		echo_date "➡️通过本地网络直连探测订阅..."
		sub_auto_ua_try_pass "${url_encode}" "direct"
		pass_rc=$?
		[ "${pass_rc}" = "0" ] && return 0
		echo_date "❌️直连探测未获取到有效订阅！尝试使用当前节点代理探测..."
		if fss_socks_listener >/dev/null; then
			SUB_LAST_DOWNLOAD_MODE="proxy"
			echo_date "✈️使用当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点：[$(sub_get_node_field_plain "${CURR_NODE}" name)]提供的网络下载..."
			sub_auto_ua_try_pass "${url_encode}" "proxy"
			return $?
		else
			echo_date "⚠️当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点工作异常，结束curl订阅下载！"
			return 1
		fi
	elif [ "${SUB_BY_PROXY}" == "1" ]; then
		if fss_socks_listener >/dev/null; then
			SUB_LAST_DOWNLOAD_MODE="proxy"
			echo_date "✈️使用当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点：[$(sub_get_node_field_plain "${CURR_NODE}" name)]提供的网络下载..."
			sub_auto_ua_try_pass "${url_encode}" "proxy"
			return $?
		else
			echo_date "⚠️当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点工作异常，改用常规网络下载..."
			return 1
		fi
	elif [ "${SUB_BY_PROXY}" == "2" ]; then
		SUB_LAST_DOWNLOAD_MODE="direct"
		echo_date "⬇️使用常规网络探测订阅..."
		sub_auto_ua_try_pass "${url_encode}" "direct"
		return $?
	fi
	return 1
}

sub_curl_download_atomic(){
	local net_mode="$1"
	local url_encode="$2"
	local target_body="$3"
	local target_hdr="$4"
	shift 4
	local tmp_body="${target_body}.tmp.$$"
	local tmp_hdr="${target_hdr}.tmp.$$"
	local rc=1

	rm -f "${tmp_body}" "${tmp_hdr}" "${tmp_hdr}.last" >/dev/null 2>&1
	if [ "${net_mode}" = "proxy" ]; then
		run "${SUB_CURL_BIN:-/tmp/curl-subscribe}" -sSk -L "$@" -D "${tmp_hdr}" --connect-timeout 5 -m 5 -x socks5h://127.0.0.1:23456 --retry 3 --retry-delay 1 -o "${tmp_body}" "${url_encode}" 2>/dev/null
		rc=$?
	else
		run "${SUB_CURL_BIN:-/tmp/curl-subscribe}" -sSk -L "$@" -D "${tmp_hdr}" --connect-timeout 5 -m 5 --retry 3 --retry-delay 1 -o "${tmp_body}" "${url_encode}" 2>/dev/null
		rc=$?
	fi
	if [ "${rc}" = "0" ] && [ -f "${tmp_body}" ]; then
		if [ -s "${tmp_hdr}" ]; then
			sub_keep_last_http_header_block "${tmp_hdr}" "${tmp_hdr}.last"
			mv -f "${tmp_hdr}.last" "${target_hdr}" >/dev/null 2>&1 || rm -f "${tmp_hdr}.last" >/dev/null 2>&1
		else
			rm -f "${target_hdr}" >/dev/null 2>&1
		fi
		rm -f "${tmp_hdr}" >/dev/null 2>&1
		mv -f "${tmp_body}" "${target_body}" >/dev/null 2>&1 && return 0
	fi
	rm -f "${tmp_body}" "${tmp_hdr}" "${tmp_hdr}.last" >/dev/null 2>&1
	return 1
}

sub_wget_download_atomic(){
	local url_encode="$1"
	local target_body="$2"
	local target_hdr="$3"
	shift 3
	local tmp_body="${target_body}.tmp.$$"
	local tmp_hdr="${target_hdr}.tmp.$$"
	local rc=1

	rm -f "${tmp_body}" "${tmp_hdr}" "${tmp_hdr}.last" >/dev/null 2>&1
	run5 wget -S -t 3 "$@" -q "${url_encode}" -O "${tmp_body}" 2>"${tmp_hdr}"
	rc=$?
	if [ "${rc}" = "0" ] && [ -f "${tmp_body}" ]; then
		if [ -s "${tmp_hdr}" ]; then
			sub_keep_last_http_header_block "${tmp_hdr}" "${tmp_hdr}.last"
			mv -f "${tmp_hdr}.last" "${target_hdr}" >/dev/null 2>&1 || rm -f "${tmp_hdr}.last" >/dev/null 2>&1
		else
			rm -f "${target_hdr}" >/dev/null 2>&1
		fi
		rm -f "${tmp_hdr}" >/dev/null 2>&1
		mv -f "${tmp_body}" "${target_body}" >/dev/null 2>&1 && return 0
	fi
	rm -f "${tmp_body}" "${tmp_hdr}" "${tmp_hdr}.last" >/dev/null 2>&1
	return 1
}

download_by_curl(){
	local url_encode="$1"
	local header_file="$(sub_header_file_path "${SUB_LINK_HASH:0:4}")"
	local target_body="${DIR}/sub_file_encode_${SUB_LINK_HASH:0:4}.txt"

	if [ "${SUB_ACTIVE_UA_MODE}" = "auto" ]; then
		download_by_curl_auto_ua "${url_encode}"
		return $?
	fi
	
	echo_date "⬇️使用curl下载订阅..."
	local UA=$(get_ua)
	SUB_LAST_DOWNLOAD_TOOL="curl"
	SUB_LAST_DOWNLOAD_PATH="shell"
	SUB_LAST_DOWNLOAD_UA="${UA}"
	if [ -n "${UA}" ];then
		echo_date "🪧使用UA：$UA"
		set -- --user-agent "${UA}"
	else
		echo_date "🪧使用UA：curl"
		set --
	fi

	sub_prepare_curl_bin || return 1
	
	if [ "${SUB_BY_PROXY}" == "0" ]; then
		# 先直连下载
		SUB_LAST_DOWNLOAD_MODE="direct"
		echo_date "➡️通过本地网络直连下载订阅..."
		if sub_curl_download_atomic "direct" "${url_encode}" "${target_body}" "${header_file}" "$@"; then
			return 0
		fi

		# 下载失败，使用代理下载
		echo_date "❌️直连下载订阅失败！尝试使用当前节点代理下载订阅！"
		if fss_socks_listener >/dev/null; then
			SUB_LAST_DOWNLOAD_MODE="proxy"
			echo_date "✈️使用当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点：[$(sub_get_node_field_plain "${CURR_NODE}" name)]提供的网络下载..."
			sub_curl_download_atomic "proxy" "${url_encode}" "${target_body}" "${header_file}" "$@"
			return $?
		else
			echo_date "⚠️当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点工作异常，结束curl订阅下载！"
			return 1
		fi
	elif [ "${SUB_BY_PROXY}" == "1" ]; then
		# 代理下载
		if fss_socks_listener >/dev/null; then
			local EXT_ARG="-x socks5h://127.0.0.1:23456"
			SUB_LAST_DOWNLOAD_MODE="proxy"
			echo_date "✈️使用当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点：[$(sub_get_node_field_plain "${CURR_NODE}" name)]提供的网络下载..."
			sub_curl_download_atomic "proxy" "${url_encode}" "${target_body}" "${header_file}" "$@"
			return $?
		else
			local EXT_ARG=""
			echo_date "⚠️当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点工作异常，改用常规网络下载..."
			return 1
		fi
	elif [ "${SUB_BY_PROXY}" == "2" ]; then
		# 直连下载
		SUB_LAST_DOWNLOAD_MODE="direct"
		echo_date "⬇️使用常规网络下载..."
		sub_curl_download_atomic "direct" "${url_encode}" "${target_body}" "${header_file}" "$@"
		return $?
	fi
}

download_by_wget(){
	local url_encode="$1"
	local header_file="$(sub_header_file_path "${SUB_LINK_HASH:0:4}")"
	local target_body="${DIR}/sub_file_encode_${SUB_LINK_HASH:0:4}.txt"
	#local url_encode="${url_encode}&flag=shadowrocket"
	echo_date "⬇️使用wget下载订阅..."
	local UA=$(get_ua)
	SUB_LAST_DOWNLOAD_TOOL="wget"
	SUB_LAST_DOWNLOAD_PATH="shell"
	SUB_LAST_DOWNLOAD_UA="${UA}"
	if [ -n "${UA}" ];then
		echo_date "🪧使用UA：$UA"
		set -- --user-agent "${UA}"
	else
		echo_date "🪧使用UA：wget"
		set --
	fi

	case "${url_encode}" in https://*) set -- "$@" --no-check-certificate ;; esac
	
	if [ ! -f "/root/.wget-hsts" ]; then 
		touch /root/.wget-hsts
		chmod 644 /root/.wget-hsts
	fi
	
	if [ "${SUB_BY_PROXY}" == "0" ]; then
		# 先直连下载
		SUB_LAST_DOWNLOAD_MODE="direct"
		echo_date "➡️通过本地网络直连下载订阅..."
		if sub_wget_download_atomic "${url_encode}" "${target_body}" "${header_file}" "$@"; then
			return 0
		fi
		
		# 下载失败，使用代理下载
		echo_date "❌️直连下载订阅失败！尝试使用当前节点代理下载订阅！"
		proxy_rule add "${DOMAIN_NAME}"
		if [ "$?" == "0" ];then
			local wget_rc=1
			SUB_LAST_DOWNLOAD_MODE="proxy"
			echo_date "✈️使用当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点：[$(sub_get_node_field_plain "${CURR_NODE}" name)]提供的网络下载..."
			sub_wget_download_atomic "${url_encode}" "${target_body}" "${header_file}" "$@"
			wget_rc=$?
			proxy_rule del "${DOMAIN_NAME}"
			return "${wget_rc}"
		else
			echo_date "⚠️当前订阅链接域名：${DOMAIN_NAME}解析失败，结束wget订阅下载！"
			return 1
		fi
	elif [ "${SUB_BY_PROXY}" == "1" ]; then
		# 代理下载
		proxy_rule add "${DOMAIN_NAME}"
		if [ "$?" == "0" ];then
			local wget_rc=1
			SUB_LAST_DOWNLOAD_MODE="proxy"
			echo_date "✈️使用当前$(get_type_name "$(sub_get_node_field_plain "${CURR_NODE}" type)")节点：[$(sub_get_node_field_plain "${CURR_NODE}" name)]提供的网络下载..."
			sub_wget_download_atomic "${url_encode}" "${target_body}" "${header_file}" "$@"
			wget_rc=$?
			proxy_rule del "${DOMAIN_NAME}"
			return "${wget_rc}"
		else
			echo_date "⚠️当前订阅链接域名：${DOMAIN_NAME}解析失败，结束wget订阅下载！"
			return 1
		fi
	elif [ "${SUB_BY_PROXY}" == "2" ]; then
		# 直连下载
		SUB_LAST_DOWNLOAD_MODE="direct"
		echo_date "⬇️使用常规网络下载..."
		sub_wget_download_atomic "${url_encode}" "${target_body}" "${header_file}" "$@"
		return $?
	fi
}

download_subscription_payload(){
	local url="$1"
	sub_reset_download_trace
	download_by_curl "${url}" && return 0
	echo_date "⚠️使用curl下载订阅失败！"
	rm -f "${DIR}/sub_file_encode_${SUB_LINK_HASH:0:4}.txt" >/dev/null 2>&1
	download_by_wget "${url}" && return 0
	SUB_LAST_DOWNLOAD_ERROR="curl/wget failed"
	echo_date "⚠️wget下载订阅失败！"
	return 1
}

get_online_rule_now(){
	# 0. variable define
	local SUB_LINK="$1"
	local RAW_SOURCE_TAG=""
	local SUB_SOURCE_TAG=""
	local DOMAIN_MAPPED_GROUP=""
	local FILE_MAPPED_GROUP=""
	SUB_TOOL_DIFF_FILE_CURRENT=""
	SUB_TOOL_DIFF_SUMMARY_FILE_CURRENT=""
	SUB_PAYLOAD_KIND=""
	SUB_DOWNLOAD_FILENAME=""

	# 1. get domain name of node subscribe link
	local DOMAIN_NAME="$(get_domain_name "${SUB_LINK}")"
	if [ -z "${DOMAIN_NAME}" ];then
		echo_date "⚠️该订阅链接不包含任何节点信息！请检查你的服务商是否更换了订阅链接！"
		subscribe_failed
		return 1
	fi

	# 2. detect duplitcate sub
	local SUB_LINK_HASH=$(sub_url_cache_hash "${SUB_LINK}")
	local bucket="acct-${SUB_LINK_HASH}"
	SUB_LAST_URL_HASH="${SUB_LINK_HASH:0:4}"
	RAW_SOURCE_TAG=$(sub_get_source_tag_from_domain "${DOMAIN_NAME}")
	SUB_SOURCE_TAG=$(sub_get_source_alias_tag "${RAW_SOURCE_TAG}")
	local old_tag
	old_tag=$(awk -F '\t' -v key="${bucket}" '$1 == key {print $2;exit}' "${DIR}/account_tags.tsv" 2>/dev/null)
	[ -z "${old_tag}" ] || SUB_SOURCE_TAG="${old_tag}"
	if [ -z "${SUB_SOURCE_TAG}" ];then
		echo_date "⚠️无法识别当前订阅来源域名，跳过此订阅！"
		return 1
	fi
	SUB_SOURCE_URL_HASH="${SUB_LINK_HASH:0:4}"
	if [ -z "${SUB_ACTIVE_PROFILE_ID}" ] && { grep -Fxq "${SUB_SOURCE_URL_HASH}" "${DIR}/shared_url_prefixes" 2>/dev/null ||
		grep -Fxq "${bucket}" "${DIR}/long_hash_accounts" 2>/dev/null; }; then
		SUB_SOURCE_URL_HASH="${SUB_LINK_HASH}"
	fi
	DOMAIN_MAPPED_GROUP="$(sub_conf_lookup_domain_airport_label "${DOMAIN_NAME}" 2>/dev/null)"
	[ -n "${DOMAIN_MAPPED_GROUP}" ] || DOMAIN_MAPPED_GROUP="${DOMAIN_NAME}"
	SUB_AIRPORT_IDENTITY=$(sub_build_airport_identity "${DOMAIN_MAPPED_GROUP}" "${SUB_SOURCE_TAG}")
	SUB_SOURCE_SCOPE=$(sub_build_source_scope "${SUB_AIRPORT_IDENTITY}" "${SUB_SOURCE_URL_HASH}" "${SUB_ACTIVE_PROFILE_ID}")
	printf '%s\n' "${SUB_SOURCE_TAG}" >> "${DIR}/active_group_tags.txt"
	if grep -Fxq "${SUB_LINK_HASH}" "${DIR}/sublink_md5.txt" 2>/dev/null; then
		echo_date "⚠️检测到重复的订阅链接！不订阅该链接！请检查你的订阅地址栏填写情况！"
		return 1
	fi
	echo "${SUB_LINK_HASH}" >> "${DIR}/sublink_md5.txt"

	# 3. try to delete some file left by last sublink subscribe
	rm -rf /tmp/ssr_subscribe_file* >/dev/null 2>&1
	
	# 7. download sublink
	echo_date "📁准备下载订阅链接到本地临时文件，请稍等..."
	download_subscription_payload "${SUB_LINK}" || return 1
	echo_date "😀下载成功，继续检测下载内容..."
	sub_validate_downloaded_payload "${SUB_LINK}" "${SUB_LINK_HASH:0:4}" "${SUB_LAST_DOWNLOAD_TOOL:-curl}" || {
		[ -n "${SUB_LAST_DOWNLOAD_ERROR}" ] || SUB_LAST_DOWNLOAD_ERROR="payload validation failed"
		return 1
	}
	
	echo_date "😀下载内容检测完成！"
	SUB_DOWNLOAD_FILENAME="$(sub_extract_filename_from_header_file "${SUB_LINK_HASH:0:4}" 2>/dev/null)" || SUB_DOWNLOAD_FILENAME=""
	if [ "${SUB_PAYLOAD_KIND}" = "clash-yaml" ] && [ -n "${SUB_DOWNLOAD_FILENAME}" ];then
		FILE_MAPPED_GROUP="$(sub_conf_lookup_clash_prefix_airport_label "${SUB_DOWNLOAD_FILENAME}" 2>/dev/null)"
	fi
	local decoded_hash="${SUB_LINK_HASH:0:4}"
	local decoded_file="${DIR}/sub_file_decode_${decoded_hash}.txt"
	sub_prepare_decoded_file "${decoded_hash}" || return 1
	local parser_input="${DIR}/sub_file_encode_${decoded_hash}.txt"
	local filtered="${decoded_file}.xdrive" notices="${decoded_file}.notices"
	if [ "${SUB_PAYLOAD_KIND}" != "clash-yaml" ] && [ "${SUB_PAYLOAD_KIND}" != "xdrive-json" ]; then
		sub_filter_xdrive_links "${decoded_file}" "${filtered}" "${notices}" || return 1
		if [ -s "${notices}" ]; then
			grep -Eq '^[[:space:]]*[[:alnum:]+.-]+://' "${filtered}" || { SUB_LAST_DOWNLOAD_ERROR="没有可导入的节点，保留原来源"; return 1; }
			parser_input="${filtered}"
		fi
	fi
	local bind_legacy=0
	if [ -n "${SUB_ACTIVE_PROFILE_ID}" ] && grep -Fxq "${bucket}" "${DIR}/unbound_accounts" 2>/dev/null; then bind_legacy=1; fi
	if [ "${bind_legacy}" = "0" ] && [ "${parser_input}" != "${filtered}" ] && sub_raw_cache_same_as_current "${SUB_LINK_HASH}" "${bucket}" "${decoded_file}";then
		sub_restore_from_parsed_cache "${SUB_LINK_HASH}" "${bucket}" "${sub_count}" "${SUB_PAYLOAD_KIND}" "${decoded_file}" && return 0
	fi
	echo_date "🔍开始解析节点信息..."
	local NODE_NU_RAW="0"
	local NODE_NU_SS="0"
	local NODE_NU_SR="0"
	local NODE_NU_VM="0"
	local NODE_NU_VL="0"
	local NODE_NU_TJ="0"
	local NODE_NU_H2="0"
	local NODE_NU_TC="0"
	local NODE_NU_NV="0"
	local NODE_NU_AT="0"
	local pkg_type=$(dbus get ss_basic_pkg_type)
	[ -n "${pkg_type}" ] || pkg_type=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_TYPE=.+"|awk -F "=" '{print $2}'|sed 's/"//g')
	local NODE_NU_TT="0"

	# 12. 开始解析并写入节点
	local ONLINE_PARSED_FILE="${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt"
	if [ "${SUB_PAYLOAD_KIND}" = "xdrive-json" ]; then
		local xd_stat_file="${ONLINE_PARSED_FILE}.xdrive.stat" xd_stat="" xd_kept=0
		rm -f "${xd_stat_file}"
		sub_parse_xdrive_json "${decoded_file}" "${ONLINE_PARSED_FILE}" "${DOMAIN_MAPPED_GROUP}_${SUB_SOURCE_TAG}" 1 "${xd_stat_file}" || {
			rm -f "${xd_stat_file}"
			SUB_LAST_DOWNLOAD_ERROR="XDRIVE JSON 格式或参数有误"
			return 1
		}
		xd_stat=$(cat "${xd_stat_file}" 2>/dev/null)
		rm -f "${xd_stat_file}"
		NODE_NU_TT=$(printf '%s' "${xd_stat}" | sed -n 's/.*total=\([0-9]*\).*/\1/p')
		xd_kept=$(printf '%s' "${xd_stat}" | sed -n 's/.*kept=\([0-9]*\).*/\1/p')
		[ -n "${NODE_NU_TT}" ] || NODE_NU_TT=0
		[ -n "${xd_kept}" ] || xd_kept=0
		exclude=$((NODE_NU_TT - xd_kept))
		echo_date "已解析 ${NODE_NU_TT} 个完整 XDRIVE 配置。"
	else
		if ! pick_sub_tool >/dev/null 2>&1;then
			SUB_LAST_DOWNLOAD_ERROR="sub-tool missing"
			echo_date "⚠️错误：未找到 sub-tool 二进制文件，无法解析订阅节点！请重新安装 fancyss 插件。"
			return 1
		fi
		echo_date "🧩使用sub-tool解析订阅节点..."
		if ! sub_try_parse_uri_lines_with_tool "${parser_input}" "${ONLINE_PARSED_FILE}" "${DOMAIN_MAPPED_GROUP}" "${SUB_SOURCE_TAG}" "${pkg_type}" "${bucket}";then
			SUB_LAST_DOWNLOAD_ERROR="sub-tool parse failed"
			echo_date "⚠️sub-tool 解析订阅失败，跳过此订阅！"
			rm -f "${ONLINE_PARSED_FILE}" >/dev/null 2>&1
			return 1
		fi
		read NODE_NU_RAW NODE_NU_SS NODE_NU_SR NODE_NU_VM NODE_NU_VL NODE_NU_TJ NODE_NU_H2 NODE_NU_TC NODE_NU_NV NODE_NU_AT NODE_NU_SK NODE_NU_MR NODE_NU_WG NODE_NU_TT <<-EOF
		$(sub_collect_protocol_counts_from_summary "${SUB_TOOL_PARSE_SUMMARY_FILE_CURRENT}" "${pkg_type}")
		EOF
		if [ "${NODE_NU_TT}" = "0" ] && [ "${NODE_NU_RAW}" = "0" ];then
			SUB_LAST_DOWNLOAD_ERROR="no nodes"
			echo_date "⚠️订阅中不包含任何ss/ssr/vmess/vless/trojan/hysteria2/tuic/naive/anytls/socks5/mieru/wireguard节点，退出！"
			return 1
		fi
		if [ -f "${SUB_TOOL_PARSE_SUMMARY_FILE_CURRENT}" ];then
			sub_log_fancyss_parse_summary_json "${SUB_TOOL_PARSE_SUMMARY_FILE_CURRENT}" || sub_log_protocol_counts "${NODE_NU_RAW}" "${NODE_NU_SS}" "${NODE_NU_SR}" "${NODE_NU_VM}" "${NODE_NU_VL}" "${NODE_NU_TJ}" "${NODE_NU_H2}" "${NODE_NU_TC}" "${NODE_NU_NV}" "${NODE_NU_AT}" "${NODE_NU_SK}" "${NODE_NU_MR}" "${NODE_NU_WG}" "${NODE_NU_TT}" "${pkg_type}" || return 1
		else
			sub_log_protocol_counts "${NODE_NU_RAW}" "${NODE_NU_SS}" "${NODE_NU_SR}" "${NODE_NU_VM}" "${NODE_NU_VL}" "${NODE_NU_TJ}" "${NODE_NU_H2}" "${NODE_NU_TC}" "${NODE_NU_NV}" "${NODE_NU_AT}" "${NODE_NU_SK}" "${NODE_NU_MR}" "${NODE_NU_WG}" "${NODE_NU_TT}" "${pkg_type}" || return 1
		fi
		sub_log_unsupported_scheme_summary "${SUB_TOOL_PARSE_SUMMARY_FILE_CURRENT}"
		echo_date "-------------------------------------------------------------------"
		sub_log_fancyss_parse_nodes "${SUB_TOOL_NODE_LOG_FILE_CURRENT}"
		echo_date "🧩sub-tool解析完成。"
	fi
	echo_date "-------------------------------------------------------------------"
	sub_filter_xray_retired_nodes "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" "subscribe"
	if [ "$?" = "2" ]; then
		SUB_LAST_DOWNLOAD_ERROR="订阅节点均不被新版 Xray-core 支持"
		return 1
	fi
	local ONLINE_GROUP=$(sub_resolve_online_group_label "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" "${DOMAIN_NAME}" "${SUB_PAYLOAD_KIND}" "${SUB_DOWNLOAD_FILENAME}")
	SUB_LAST_ONLINE_GROUP="${ONLINE_GROUP}"
	local RAW_ONLINE_GROUP=$(get_group_label_from_file "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" "${DOMAIN_NAME}")
	if [ -n "${ONLINE_GROUP}" ] && [ "${ONLINE_GROUP}" != "${RAW_ONLINE_GROUP}" ];then
		sub_rewrite_group_label_for_file "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" "${ONLINE_GROUP}" "${SUB_SOURCE_TAG}" >/dev/null 2>&1 || true
	fi
	SUB_AIRPORT_IDENTITY=$(sub_build_airport_identity "${ONLINE_GROUP}" "${SUB_SOURCE_TAG}")
	SUB_SOURCE_SCOPE=$(sub_build_source_scope "${SUB_AIRPORT_IDENTITY}" "${SUB_SOURCE_URL_HASH}" "${SUB_ACTIVE_PROFILE_ID}")
	sub_rewrite_identity_fields_for_file "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" "${ONLINE_GROUP}" "${SUB_SOURCE_TAG}" "${SUB_SOURCE_URL_HASH}" "subscribe" >/dev/null 2>&1 || return 1
	if [ "${bind_legacy}" = "1" ]; then
		local previous outgoing="${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt"
		previous=$(sub_find_local_source_file "${bucket}") || return 1
		sub_apply_existing_ids_by_identity "${outgoing}" "${outgoing}.bound" "${previous}" "${SUB_ACTIVE_PROFILE_ID}" &&
			mv -f "${outgoing}.bound" "${outgoing}" || return 1
	fi
	sub_register_source_identity "${RAW_SOURCE_TAG}" "${SUB_SOURCE_TAG}" "${ONLINE_GROUP}" >/dev/null 2>&1
	sub_mark_active_source_tag "${bucket}"
	sub_refresh_airport_special_conf "${SUB_AIRPORT_IDENTITY}" "${SUB_ACTIVE_PROFILE_NAME:-${ONLINE_GROUP}}" "${SUB_PAYLOAD_KIND}" "${DIR}/sub_file_encode_${SUB_LINK_HASH:0:4}.txt"
	if [ -f "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" ];then
		echo_date "ℹ️在线节点解析完毕，开始将订阅节点和本地节点进行对比！"
	else
		SUB_LAST_DOWNLOAD_ERROR="parse failed"
		echo_date "ℹ️在线节点解析失败！跳过此订阅！"
		return 1
	fi

	# 14. print INFO
	local md5_new=$(sub_nodes_file_md5 ${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt)
	local ONLINE_DISPLAY="${SUB_ACTIVE_PROFILE_NAME:-${ONLINE_GROUP}}"
	[ -n "${ONLINE_DISPLAY}" ] || ONLINE_DISPLAY="${DOMAIN_NAME}"
	echo_date "🌎订阅节点信息："
	echo_date "🔷当前订阅来源【${ONLINE_DISPLAY}】，共有节点${NODE_NU_TT}个。"
	if [ "${exclude}" != "0" ];then
		echo_date "🔷其中：因关键词匹配排除节点${exclude}个，最终获得有效节点$((${NODE_NU_TT} - ${exclude}))个"
	fi
	echo_date "🔷订阅节点校验：${md5_new}"
	echo_date "💾本地节点信息："
	local ISLOCALFILE=$(sub_find_local_source_file "${bucket}" 2>/dev/null)
	if [ -n "${ISLOCALFILE}" ];then
		local md5_loc=$(sub_nodes_file_md5 "${ISLOCALFILE}")
		local LOCAL_GROUP=$(get_group_label_from_file "${ISLOCALFILE}" "${DOMAIN_NAME}")
		local LOCAL_DISPLAY="${SUB_ACTIVE_PROFILE_NAME:-${LOCAL_GROUP}}"
		[ -n "${LOCAL_DISPLAY}" ] || LOCAL_DISPLAY="${DOMAIN_NAME}"
		local LOCAL_NODES=$(cat "${ISLOCALFILE}" | wc -l)
		echo_date "🔶当前订阅来源【${LOCAL_DISPLAY}】，在本地已有节点${LOCAL_NODES}个。"
		echo_date "🔶本地节点校验：${md5_loc}"
		if [ "${md5_loc}" == "${md5_new}" ];then
			echo_date "🆚对比结果：本地节点已经是最新，跳过！"
			rm -rf "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt"
			sub_update_raw_cache "${SUB_LINK_HASH}" "${decoded_file}"
			sub_update_parsed_cache "${SUB_LINK_HASH}" "${ISLOCALFILE}"
		else
			sub_log_nodes_file_change_reason "${ISLOCALFILE}" "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt"
			if [ -n "${SUB_TOOL_DIFF_FILE_CURRENT}" ] && [ -f "${SUB_TOOL_DIFF_FILE_CURRENT}" ];then
				sub_log_nodes_diff_tsv_file "${SUB_TOOL_DIFF_FILE_CURRENT}"
			else
				sub_log_nodes_file_change_detail "${ISLOCALFILE}" "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt"
			fi
			echo_date "🆚对比结果：检测到节点发生变更，生成节点更新文件！"
			# 已有来源更新时，必须覆盖原本拆分出的本地来源文件。
			# 单来源快路径会复用 local_split_meta 中的文件路径；如果写入 local_${sub_count}_*
			# 这类新路径，快路径会继续读取旧文件，导致新解析节点没有写回 schema2。
			mv -f "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" "${ISLOCALFILE}" || {
				echo_date "⚠️更新本地订阅节点文件失败：${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt -> ${ISLOCALFILE}"
				return 1
			}
			sub_update_raw_cache "${SUB_LINK_HASH}" "${decoded_file}"
			sub_update_parsed_cache "${SUB_LINK_HASH}" "${ISLOCALFILE}"
			sub_mark_changed_source_tag "${bucket}"
			SUB_LOCAL_CHANGED=1
		fi
		return 0
	else
		echo_date "🔶当前订阅链来源【${ONLINE_GROUP}】在本地尚无节点！"
		echo_date "🆚对比结果：检测到新的订阅节点，生成节点添加文件！"
		# 将订阅后的文件落地为本地 source tag 文件，直接移动减少复制开销。
		mv -f "${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt" "${DIR}/local_${sub_count}_${bucket}.txt" || {
			echo_date "⚠️写入本地订阅节点文件失败：${DIR}/online_${sub_count}_${SUB_SOURCE_TAG}.txt -> ${DIR}/local_${sub_count}_${bucket}.txt"
			return 1
		}
		sub_update_raw_cache "${SUB_LINK_HASH}" "${decoded_file}"
		sub_update_parsed_cache "${SUB_LINK_HASH}" "${DIR}/local_${sub_count}_${bucket}.txt"
		sub_mark_changed_source_tag "${bucket}"
		SUB_LOCAL_CHANGED=1
		return 0
	fi
}

sub_cleanup_tmp_dir(){
	rm -rf "${DIR}" /tmp/fancyss_sublink_ips.txt >/dev/null 2>&1
}

exit_sub(){
	sub_cleanup_tmp_dir
	echo_date "==================================================================="
	exit 1
}

start_node_subscribe(){
	local online_url_nu online_urls active_hash_file profiles_file use_profiles=0 selected_profile_id="" enabled_profile_count=0
	echo_date "==================================================================="
	echo_date "                服务器订阅程序(Shell by stones & sadog)"
	echo_date "==================================================================="
	if [ "${SUB_SCHEMA2_NATIVE_INITIALIZED}" = "1" ];then
		echo_date "ℹ️未检测到旧版节点数据，已启用 schema 2 原生节点存储。"
	fi

	# run some test before anything start
	# echo_date "⚙️test: 脚本环境变量：$(env | wc -l)个"
	
	# 0. var define
	echo_date "⚙️初始化订阅环境..."
	sub_refresh_node_state
	sub_reset_active_profile_context
	selected_profile_id="$(sub_requested_profile)"
	SUB_SINGLE_PROFILE_SYNC=0
	profiles_file="${DIR}/active_profiles.tsv"
	if type subprof_enabled_profile_count_fast >/dev/null 2>&1; then
		enabled_profile_count="$(subprof_enabled_profile_count_fast 2>/dev/null)"
	else
		enabled_profile_count="$(subprof_enabled_profile_count 2>/dev/null)"
	fi
	if [ -n "${enabled_profile_count}" ] && [ "${enabled_profile_count}" -gt "0" ] 2>/dev/null; then
		use_profiles=1
		online_url_nu="${enabled_profile_count}"
		echo_date "ℹ️检测到启用中的订阅配置：${online_url_nu} 个"
	else
		online_urls=$(sub_get_online_urls)
		online_url_nu=$(printf '%s\n' "${online_urls}" | sed '/^$/d' | wc -l)
		echo_date "ℹ️检测到旧版订阅地址：${online_url_nu} 个"
	fi

	# 1. 检查订阅链接是否有效
	if [ "${use_profiles}" = "0" ] && [ -n "${selected_profile_id}" ]; then
		echo_date "⚠️未找到可同步的订阅配置：${selected_profile_id}"
		echo_date "==================================================================="
		return 1
	fi
	if [ "${use_profiles}" = "0" ] && [ -z "$(dbus get ss_online_links)" ];then
		echo_date "🈳订阅地址输入框为空，准备清理现有订阅节点..."
		remove_sub_node
		fss_refresh_node_direct_cache >/dev/null 2>&1
		sub_clear_subscribe_cache
		echo_date "🎉订阅节点清理完成！"
		echo_date "==================================================================="
		return 0
	fi
	if [ "${use_profiles}" = "0" ]; then
		online_urls=$(sub_get_online_urls)
		online_url_nu=$(printf '%s\n' "${online_urls}" | sed '/^$/d' | wc -l)
	fi
	if [ "${online_url_nu}" == "0" ];then
		if [ "${use_profiles}" = "1" ]; then
			echo_date "🈳未发现任何启用中的订阅配置，跳过本次订阅。"
		else
			echo_date "🈳未发现任何有效的订阅地址，准备清理现有订阅节点..."
			remove_sub_node
			fss_refresh_node_direct_cache >/dev/null 2>&1
			sub_clear_subscribe_cache
			echo_date "🎉订阅节点清理完成！"
		fi
		echo_date "==================================================================="
		return 0
	fi
	echo_date "✈️开始订阅！"
	SUB_LOCAL_CHANGED=0
	SUB_HAS_FAILURE=0
	SUB_AIRPORT_SPECIAL_CHANGED=0

	# 2. 创建临时文件夹，用于存放订阅过程中的临时文件
	mkdir -p $DIR
	rm -rf $DIR/*
	sub_reset_schema2_cache
	: > "${ACTIVE_SOURCE_TAGS}"
	active_hash_file="${DIR}/active_link_hashes.txt"
	if [ "${use_profiles}" = "1" ]; then
		sub_prepare_enabled_profiles_file "${profiles_file}" || {
			echo_date "⚠️生成订阅配置执行清单失败，终止本次订阅。"
			return 1
		}
		online_url_nu=$(awk 'NF{c++} END{print c+0}' "${profiles_file}")
		[ -n "${selected_profile_id}" ] && SUB_SINGLE_PROFILE_SYNC=1
		sub_collect_active_link_hashes_from_profiles_file "${active_hash_file}" "${profiles_file}"
	else
		sub_collect_active_link_hashes "${active_hash_file}" "${online_urls}"
	fi
	: > "${DIR}/active_group_tags.txt"
	: > "${DIR}/account_tags.tsv"
	if [ "${SUB_SINGLE_PROFILE_SYNC}" != "1" ]; then
		sub_prune_subscribe_cache "${active_hash_file}"
	fi

	# 3.订阅前检查节点是否储存正常，不需要了
	# 检查节点顺序与数据完整性（已迁移至 schema 2）

	# 4. 通过 node-tool 一次性导出并按订阅来源拆分本地节点
	nodes2files || return 1

	# 5. 用拆分文件统计节点
	nodes_stats
	
	local pending_ok_file="${DIR}/pending_profile_success.tsv"
	rm -f "${pending_ok_file}" >/dev/null 2>&1

	subprof_flush_pending_profile_success() {
		local _pid="" _uh="" _grp="" _tool="" _path="" _uam="" _uap=""
		[ -s "${pending_ok_file}" ] || return 0
		while IFS="$(printf '\037')" read -r _pid _uh _grp _tool _path _uam _uap; do
			[ -n "${_pid}" ] || continue
			subprof_mark_state_success "${_pid}" "${_uh}" "${_grp}" "${_tool}" "${_path}" "${_uam}" "${_uap}" >/dev/null 2>&1 || true
		done < "${pending_ok_file}"
		rm -f "${pending_ok_file}" >/dev/null 2>&1
	}

	subprof_flush_pending_profile_failure() {
		local _err="${1:-节点写入失败}"
		local _pid="" _uh="" _grp="" _tool="" _path="" _uam="" _uap=""
		[ -s "${pending_ok_file}" ] || return 0
		while IFS="$(printf '\037')" read -r _pid _uh _grp _tool _path _uam _uap; do
			[ -n "${_pid}" ] || continue
			subprof_mark_state_failure "${_pid}" "${_err}" "${_uh}" "${_grp}" "${_tool}" "${_path}" "${_uam}" "${_uap}" >/dev/null 2>&1 || true
		done < "${pending_ok_file}"
		rm -f "${pending_ok_file}" >/dev/null 2>&1
	}

	# 6. 下载/解析订阅节点
	sub_count=0
	if [ "${use_profiles}" = "1" ]; then
		local profile_line=""
		while IFS= read -r profile_line
		do
			[ -n "${profile_line}" ] || continue
			profile_id="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $1}')"
			profile_name="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $2}')"
			url="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $3}')"
			subscribe_mode="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $4}')"
			download_policy="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $5}')"
			ua_mode="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $6}')"
			ua_preset="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $7}')"
			ua_custom="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $8}')"
			exclude_raw="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $9}')"
			include_raw="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $10}')"
			allow_insecure="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $11}')"
			node_log="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $12}')"
			keep_info_node="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $13}')"
			hy2_up="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $14}')"
			hy2_dl="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $15}')"
			hy2_tfo_switch="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $16}')"
			hy2_cg_opt="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $17}')"
			force_secure="$(printf '%s\n' "${profile_line}" | awk -F '\t' '{print $18}')"
			[ -n "${url}" ] || continue
			let sub_count+=1
			sub_reset_active_profile_context
			sub_apply_active_profile_context "${profile_id}" "${profile_name}" "${subscribe_mode}" "${download_policy}" "${ua_mode}" "${ua_preset}" "${ua_custom}" "${exclude_raw}" "${include_raw}" "${allow_insecure}" "${node_log}" "${keep_info_node}" "${hy2_up}" "${hy2_dl}" "${hy2_tfo_switch}" "${hy2_cg_opt}" "${force_secure}"
			SUB_LAST_ONLINE_GROUP=""
			SUB_LAST_URL_HASH=""
			SUB_LAST_DOWNLOAD_ERROR=""
			echo_date "➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖"
			[ "${online_url_nu}" -gt "1" ] && echo_date "📢开始第【${sub_count}】个订阅配置：【${profile_name}】"
			[ "${online_url_nu}" -eq "1" ] && echo_date "📢开始同步订阅配置：【${profile_name}】"
			echo_date "🌎${url}"
			[ "${SUB_FORCE_SECURE}" = "1" ] && echo_date "🛡️已开启【强制安全】：将强制复写关闭该订阅所有节点的允许不安全选项（注意：强制安全后并不意味着节点一定可用）。"
			exclude=0
			get_online_rule_now "${url}"
			case $? in
			0)
				printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\n' \
					"${profile_id}" "${SUB_LAST_URL_HASH}" "${SUB_LAST_ONLINE_GROUP}" "${SUB_LAST_DOWNLOAD_TOOL}" "${SUB_LAST_DOWNLOAD_PATH}" "${SUB_ACTIVE_UA_MODE}" "${SUB_ACTIVE_UA_PRESET}" >> "${pending_ok_file}"
				continue
				;;
			*)
				SUB_HAS_FAILURE=1
				subprof_mark_state_failure "${profile_id}" "${SUB_LAST_DOWNLOAD_ERROR:-订阅处理失败}" "${SUB_LAST_URL_HASH}" "${SUB_LAST_ONLINE_GROUP}" "${SUB_LAST_DOWNLOAD_TOOL}" "${SUB_LAST_DOWNLOAD_PATH}" "${SUB_ACTIVE_UA_MODE}" "${SUB_ACTIVE_UA_PRESET}" >/dev/null 2>&1 || true
				subscribe_failed
				;;
			esac
		done < "${profiles_file}"
	else
		until [ "${sub_count}" == "${online_url_nu}" ]; do
			let sub_count+=1
			url=$(printf '%s\n' "${online_urls}" | sed -n "${sub_count}p")
			[ -z "${url}" ] && continue
			echo_date "➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖"
			[ "${online_url_nu}" -gt "1" ] && echo_date "📢开始第【${sub_count}】个订阅！订阅链接如下："
			[ "${online_url_nu}" -eq "1" ] && echo_date "📢开始订阅！订阅链接如下："
			echo_date "🌎${url}"
			exclude=0
			get_online_rule_now "${url}"
			case $? in
			0)
				continue
				;;
			*)
				SUB_HAS_FAILURE=1
				subscribe_failed
				;;
			esac
		done
	fi
	echo_date "➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖➖"
	if [ "${SUB_HAS_FAILURE}" = "1" ];then
		echo_date "⚠️本次订阅存在失败任务，跳过过期订阅来源清理，保留现有本地订阅节点。"
	else
		if [ "${SUB_SINGLE_PROFILE_SYNC}" = "1" ]; then
			echo_date "ℹ️当前为单订阅配置同步，跳过其它订阅来源的清理与缓存裁剪。"
		else
			echo_date "ℹ️订阅来源处理完毕，开始整理本次变更并清理失效来源..."
			remove_null
			sub_prune_source_identity "${DIR}/active_group_tags.txt"
		fi
	fi

	# 5. 写入所有节点
	if [ "${SUB_LOCAL_CHANGED}" != "1" ];then
		subprof_flush_pending_profile_success
		echo_date "ℹ️本次订阅没有任何节点发生变化，不进行写入，继续！"
		sub_refresh_runtime_dns_after_airport_special_change
		echo_date "🧹一点点清理工作..."
		echo_date "🎉所有订阅任务完成，请等待6秒，或者手动关闭本窗口！"
		echo_date "==================================================================="
		return 0
	fi
	local ISNEW=$(find $DIR -name "local_*_*.txt")
	if [ -n "${ISNEW}" ];then
		echo_date "ℹ️正在评估本次写入方式..."
		if sub_try_sync_single_source_fast_path;then
			subprof_flush_pending_profile_success
			return 0
		fi
		echo_date "🧭未命中单来源快路径，回退全量写入流程..."
		find $DIR -name "local_*.txt" | sort -n | xargs cat >$DIR/ss_nodes_new.txt
		local md5sum_old=$(sub_nodes_file_md5 ${LOCAL_NODES_BAK})
		local md5sum_new=$(sub_nodes_file_md5 $DIR/ss_nodes_new.txt)
		if [ "${md5sum_new}" != "${md5sum_old}" ];then
			if ! sub_validate_jsonl_file "$DIR/ss_nodes_new.txt"; then
				subprof_flush_pending_profile_failure "节点写入校验失败"
				echo_date "❌节点写入文件校验失败，已终止本次订阅，原有节点保持不变！"
				exit_sub
			fi
			SUB_FAST_APPEND_USED=0
			if sub_can_fast_append_schema2 "$DIR/ss_nodes_new.txt";then
				SUB_FAST_APPEND=1
			else
				SUB_FAST_APPEND=0
			fi
			clear_nodes
			echo_date "ℹ️开始写入节点..."
			if ! json2skipd "ss_nodes_new"; then
				subprof_flush_pending_profile_failure "节点信息写入失败"
				echo_date "❌节点信息写入失败！"
				exit_sub
			fi
			sub_after_nodes_written "$DIR/ss_nodes_new.txt"
		else
			echo_date "ℹ️本次订阅没有任何节点发生变化，不进行写入，继续！"
		fi
		subprof_flush_pending_profile_success
		cp -f "$DIR/ss_nodes_new.txt" "${LOCAL_NODES_BAK}"
		echo_date "🧹一点点清理工作..."
		echo_date "🎉所有订阅任务完成，请等待6秒，或者手动关闭本窗口！"
	else
		subprof_flush_pending_profile_failure "未找到节点写入文件"
		echo_date "⚠️出错！未找到节点写入文件！"
		echo_date "⚠️退出订阅！"
	fi
	echo_date "==================================================================="
}

subscribe_failed(){
	# 当订阅失败后，在这里进行一些处理...
	rm -rf ${DIR}/sub_file_encode_${SUB_LINK_HASH:0:4}.txt >/dev/null 2>&1
	#echo ""
}

# 添加ss:// ssr:// vmess:// vless:// trojan:// hysteria2:// hy2:// tuic:// naive+https:// naive+quic:// anytls:// socks5:// socks:// mieru:// mierus:// wireguard:// wg:// 或 WireGuard .conf 离线节点
start_offline_update() {
	echo_date "==================================================================="
	echo_date "ℹ️通过ss/ssr/vmess/vless/trojan/hysteria2/tuic/naive/anytls/socks5/mieru/wireguard链接或配置添加节点..."
	mkdir -p $DIR
	rm -rf $DIR/*
	local offline_input="${DIR}/offline_uris.txt"
	local offline_raw="${DIR}/offline_raw.jsonl"
	local offline_clean="${DIR}/offline_clean.jsonl"
	local offline_summary="${DIR}/offline_summary.json"
	local sub_tool=""
	local effective_sub_ai="" effective_hy2_up="" effective_hy2_dl="" effective_hy2_tfo="" effective_hy2_cg=""
	# Offline URI / XDRIVE JSON import has no mode picker in UI; always default to xray shunt mode (7),
	# never inherit a stale hidden legacy ssr_subscribe_mode value from DBus.
	SUB_MODE="7"
	local pkg_type=$(dbus get ss_basic_pkg_type)
	[ -n "${pkg_type}" ] || pkg_type=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_TYPE=.+"|awk -F "=" '{print $2}'|sed 's/"//g')

	dbus get ss_base64_links | base64 -d | urldecode > "${offline_input}"
	dbus remove ss_base64_links
	if sub_has_json_prefix "${offline_input}"; then
		sub_parse_xdrive_json "${offline_input}" "${DIR}/offline_node_new.txt" "" 0 || return 1
	else
		local offline_nodelog="${DIR}/offline_nodelog.txt"
		sub_filter_xdrive_links "${offline_input}" "${offline_input}.filtered" "${offline_input}.notices" || return 1
		sub_tool="$(pick_sub_tool 2>/dev/null)" || {
			echo_date "⚠️错误：未找到 sub-tool 二进制文件，无法解析离线节点！请重新安装 fancyss 插件。"
			return 1
		}
		effective_sub_ai=$(sub_get_effective_sub_ai "${SUB_AI}")
		{
			read -r effective_hy2_up
			read -r effective_hy2_dl
			read -r effective_hy2_tfo
			read -r effective_hy2_cg
		} <<-EOF
		$(sub_get_effective_hy2_context "${HY2_UP_SPEED}" "${HY2_DL_SPEED}" "${HY2_TFO_SWITCH}" "${HY2_CG_OPT}")
		EOF
		set -- parse-uri-lines \
			--input "${offline_input}.filtered" \
			--output "${offline_raw}" \
			--format fancyss \
			--mode "${SUB_MODE}" \
			--pkg-type "${pkg_type}" \
			--sub-ai "${effective_sub_ai}" \
			--hy2-tfo-switch "${effective_hy2_tfo}" \
			--hy2-cg-opt "${effective_hy2_cg}" \
			--keep-info-node 1 \
			--shell-summary-output "${offline_summary}"
		[ "${SUB_TOOL_NODE_LOG}" = "1" ] && set -- "$@" --node-log-output "${offline_nodelog}"
		[ -n "${effective_hy2_up}" ] && set -- "$@" --hy2-up "${effective_hy2_up}"
		[ -n "${effective_hy2_dl}" ] && set -- "$@" --hy2-dl "${effective_hy2_dl}"
		local offline_err="${DIR}/offline_subtool.err"
		if ! "${sub_tool}" "$@" >/dev/null 2>"${offline_err}"; then
			local err_detail=""
			err_detail="$(sed -n '1p' "${offline_err}" 2>/dev/null | tr -d '\r')"
			case "${err_detail}" in
			*"unsupported input kind"*)
				echo_date "⚠️未能识别输入内容为有效的节点分享链接或配置（支持 ss/ssr/vmess/vless/trojan/hy2/tuic/naive/anytls/socks5/mieru/wireguard 及 WireGuard .conf）；若为订阅网址请在「在线订阅管理」中添加。" ;;
			*)
				echo_date "⚠️sub-tool 解析离线节点失败！请检查输入的节点链接格式${err_detail:+（${err_detail}）}。" ;;
			esac
			return 1
		fi
		local off_raw=0 off_ss=0 off_sr=0 off_vm=0 off_vl=0 off_tj=0 off_h2=0 off_tc=0 off_nv=0 off_at=0 off_sk=0 off_mr=0 off_wg=0 off_tt=0
		read off_raw off_ss off_sr off_vm off_vl off_tj off_h2 off_tc off_nv off_at off_sk off_mr off_wg off_tt <<-EOF
		$(sub_collect_protocol_counts_from_summary "${offline_summary}" "${pkg_type}")
		EOF
		sub_log_unsupported_scheme_summary "${offline_summary}"
		if [ "${pkg_type}" != "full" ] && [ "$((off_tc + off_nv))" -gt "0" ]; then
			echo_date "⚠️当前插件为lite版本，已跳过TUIC/NaïveProxy离线节点。"
		fi
		if [ -s "${offline_raw}" ]; then
			echo_date "😀解析完成！共获得${off_tt}个离线节点！"
			sub_log_fancyss_parse_nodes "${offline_nodelog}"
			"${sub_tool}" normalize-manual --input "${offline_raw}" --output "${offline_clean}" >/dev/null 2>&1 || {
				echo_date "⚠️离线节点规范化失败！"
				return 1
			}
			fss_enrich_node_identity_file "${offline_clean}" "${DIR}/offline_node_new.txt" "local" "local" "" "manual" || {
				echo_date "⚠️离线节点身份标记失败！"
				return 1
			}
		fi
	fi
	echo_date "-------------------------------------------------------------------"
	if [ -s "${DIR}/offline_node_new.txt" ];then
		sub_filter_xray_retired_nodes "${DIR}/offline_node_new.txt" "offline" || true
		[ -s "${DIR}/offline_node_new.txt" ] && sub_filter_offline_duplicate_nodes "${DIR}/offline_node_new.txt"
		[ -s "${DIR}/offline_node_new.txt" ] && echo_date "ℹ️离线节点解析完毕，开始写入节点..."
		SUB_FAST_APPEND=1
		SUB_FAST_APPEND_REUSE=0
		if [ -s "${DIR}/offline_node_new.txt" ] && json2skipd "offline_node_new"; then
			sub_after_nodes_written "${DIR}/offline_node_new.txt"
		fi
	else
		echo_date "ℹ️离线节点解析失败！跳过！"
	fi
	echo_date "==================================================================="
}

SUB_SELECTED_PROFILE_ID=""
SUB_RPC_PROFILE_EXPLICIT=${FSS_ADMIN_RPC:-0}
unset FSS_ADMIN_RPC
if [ "$SUB_RPC_PROFILE_EXPLICIT" = 1 ]; then
	SH_ARG="$2"; WEB_ACTION=1
	case "$2" in 3) SUB_SELECTED_PROFILE_ID="$3" ;; 5) SUB_IMPORT_TOKEN="$3" ;; esac
elif [ "$1" = "5" ] && [ "$#" -le 2 ]; then
	SH_ARG=5
	WEB_ACTION=0
	SUB_IMPORT_TOKEN="$2"
elif [ "$1" = "3" ] && [ -n "$2" ]; then
	SUB_SELECTED_PROFILE_ID="$2"
	SH_ARG="$1"
	WEB_ACTION=0
elif [ -z "$2" -a -n "$1" ];then
	SH_ARG=$1
	WEB_ACTION=0
elif [ -n "$2" -a -n "$1" ];then
	SH_ARG=$2
	[ "$2" = "3" ] && [ -n "$3" ] && SUB_SELECTED_PROFILE_ID="$3"
	[ "$2" = "5" ] && SUB_IMPORT_TOKEN="$3"
	WEB_ACTION=1
fi

case $SH_ARG in
0)
	# 删除所有节点
	set_lock
	true > $LOG_FILE
	[ "${WEB_ACTION}" == "1" ] && http_response "$1"
	sub_require_storage_schema
	remove_all_node | tee -a $LOG_FILE
	echo XU6J03M6 | tee -a $LOG_FILE
	unset_lock
	;;
1)
	# 删除所有订阅节点
	set_lock
	true > $LOG_FILE
	[ "${WEB_ACTION}" == "1" ] && http_response "$1"
	sub_require_storage_schema
	remove_sub_node | tee -a $LOG_FILE
	echo XU6J03M6 | tee -a $LOG_FILE
	unset_lock
	;;
2)
	# 保存订阅设置但是不订阅
	set_lock
	true > $LOG_FILE
	[ "${WEB_ACTION}" == "1" ] && http_response "$1"
	sub_require_storage_schema
	local_groups=$(sub_count_unique_groups)
	online_group=$(dbus get ss_online_links | base64 -d | awk '{print $1}' | sed '/^$/d' | sed '/^#/d' | sed 's/^[[:space:]]//g' | sed 's/[[:space:]]$//g' | grep -Ec "^http")
	echo_date "保存订阅节点成功！" | tee -a $LOG_FILE
	echo_date "现共有 $online_group 组订阅来源" | tee -a $LOG_FILE
	echo_date "当前节点列表内已经订阅了 $local_groups 组..." | tee -a $LOG_FILE
	sed -i '/ssnodeupdate/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
	if [ "$(dbus get ss_basic_node_update)" = "1" ]; then
		if [ "$(dbus get ss_basic_node_update_day)" = "7" ]; then
			cru a ssnodeupdate "0 $(dbus get ss_basic_node_update_hr) * * * /koolshare/scripts/ss_node_subscribe.sh fancyss 3"
			echo_date "设置自动更新订阅服务在每天 $(dbus get ss_basic_node_update_hr) 点。" | tee -a $LOG_FILE
		else
			cru a ssnodeupdate "0 $(dbus get ss_basic_node_update_hr) * * $(dbus get ss_basic_node_update_day) /koolshare/scripts/ss_node_subscribe.sh fancyss 3"
			echo_date "设置自动更新订阅服务在星期 $(dbus get ss_basic_node_update_day) 的 $(dbus get ss_basic_node_update_hr) 点。" | tee -a $LOG_FILE
		fi
	else
		echo_date "关闭自动更新订阅服务！" | tee -a $LOG_FILE
		sed -i '/ssnodeupdate/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
	fi
	echo XU6J03M6 | tee -a $LOG_FILE
	unset_lock
	;;
3)
	# 使用订阅链接订阅ss/ssr/V2ray节点
	set_lock
	true > $LOG_FILE
	[ "${WEB_ACTION}" == "1" ] && http_response "$1"
	sub_require_storage_schema
	start_node_subscribe | tee -a $LOG_FILE
	sub_cleanup_tmp_dir
	[ -z "${SUB_SELECTED_PROFILE_ID}" ] && dbus remove ${SUB_PROFILE_TMP_SYNC_ID_KEY} >/dev/null 2>&1 || true
	echo XU6J03M6 | tee -a $LOG_FILE
	unset_lock
	;;
4)
	# 添加ss:// ssr:// vmess://离线节点
	set_lock
	true > $LOG_FILE
	[ "${WEB_ACTION}" == "1" ] && http_response "$1"
	sub_require_storage_schema
	start_offline_update | tee -a $LOG_FILE
	sub_cleanup_tmp_dir
	echo XU6J03M6 | tee -a $LOG_FILE
	unset_lock
	;;
5)
	[ "${WEB_ACTION}" = "1" ] && http_response "$1"
	case "${SUB_IMPORT_TOKEN}" in ""|*[!0-9a-f]*) exit 1 ;; esac
	[ "${#SUB_IMPORT_TOKEN}" -eq 32 ] || exit 1
	umask 077
	LOG_FILE="/tmp/upload/ss_import_${SUB_IMPORT_TOKEN}.log"
	find /tmp/upload -maxdepth 1 -type f -mtime +0 2>/dev/null |
		grep -E '^/tmp/upload/(ss_import_[0-9a-f]{32}\.log|fss_import_[0-9a-f]{32}\.yaml)$' |
		while IFS= read -r expired; do rm -f "$expired"; done
	# An HTTP retry or a WS fallback can present the same upload twice.
	if ! (set -C; : > "$LOG_FILE") 2>/dev/null; then
		[ ! -f "$LOG_FILE" ] || cat "$LOG_FILE"
		exit 1
	fi
	. /koolshare/scripts/ss_local_import.sh
	sub_import_local_file "${SUB_IMPORT_TOKEN}" > "$LOG_FILE" 2>&1
	rc=$?
	cat "$LOG_FILE"
	echo XU6J03M6 | tee -a "$LOG_FILE"
	exit "$rc"
	;;
esac
