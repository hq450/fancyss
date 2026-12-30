#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

source /koolshare/scripts/base.sh
NEW_PATH=$(printf '%s\n' "$PATH" | awk -F: '{out=""; for(i=1;i<=NF;i++){if($i!="" && $i !~ /opt|mmc/ && !a[$i]++){out=(out==""?$i:out":"$i)}} print out}')
export PATH=${NEW_PATH}
MODEL=
FW_TYPE_NAME=
DIR=$(cd $(dirname $0); pwd)
FSS_INSTALL_SCRIPTS="$DIR/scripts"
[ -x "$DIR/bin/proc-tool" ] && FSS_LOG_BIN="$DIR/bin/proc-tool" || FSS_LOG_BIN=""
. "$DIR/scripts/ss_common_util.sh"
. "$DIR/scripts/ss_jq.sh"
[ -f "${DIR}/scripts/ss_node_common.sh" ] && source "${DIR}/scripts/ss_node_common.sh"
[ -f "${DIR}/scripts/ss_subscribe_profile_lib.sh" ] && source "${DIR}/scripts/ss_subscribe_profile_lib.sh"
. "$DIR/scripts/ss_log.sh"
. "$DIR/scripts/ss_lifecycle.sh" || exit 1
fss_checkpoint=""
fss_stopped=0
fss_activating=0
fss_restored_install=0
unset FSS_INSTALL_SCRIPTS
module=${DIR##*/}
LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')

version_ge() {
	local current="$1"
	local required="$2"
	local current_major current_minor current_patch required_major required_minor required_patch
	current="$(printf '%s' "${current}" | sed 's/^v//' | sed 's/[^0-9.].*$//')"
	required="$(printf '%s' "${required}" | sed 's/^v//' | sed 's/[^0-9.].*$//')"
	current_major="$(printf '%s' "${current}" | awk -F. '{print $1 + 0}')"
	current_minor="$(printf '%s' "${current}" | awk -F. '{print $2 + 0}')"
	current_patch="$(printf '%s' "${current}" | awk -F. '{print $3 + 0}')"
	required_major="$(printf '%s' "${required}" | awk -F. '{print $1 + 0}')"
	required_minor="$(printf '%s' "${required}" | awk -F. '{print $2 + 0}')"
	required_patch="$(printf '%s' "${required}" | awk -F. '{print $3 + 0}')"
	[ "${current_major}" -gt "${required_major}" ] && return 0
	[ "${current_major}" -lt "${required_major}" ] && return 1
	[ "${current_minor}" -gt "${required_minor}" ] && return 0
	[ "${current_minor}" -lt "${required_minor}" ] && return 1
	[ "${current_patch}" -ge "${required_patch}" ]
}

invalidate_runtime_caches_after_install() {
	rm -f /koolshare/configs/fancyss/node_direct_domains.meta >/dev/null 2>&1
	rm -rf /koolshare/configs/fancyss/node_json_cache >/dev/null 2>&1
	rm -f /koolshare/configs/fancyss/node_json_cache.meta >/dev/null 2>&1
	fss_clear_node_env_cache_artifacts >/dev/null 2>&1 || true
	fss_clear_webtest_cache_all >/dev/null 2>&1 || true
	fss_clear_webtest_runtime_results >/dev/null 2>&1 || true
	rm -rf /tmp/fancyss_webtest >/dev/null 2>&1
	rm -rf /tmp/fancyss_cache_state >/dev/null 2>&1
}

get_proc_name(){
	local pid="$1"
	[ -n "${pid}" ] || return 1
	sed -n 's/^Name:[[:space:]]*//p' "/proc/${pid}/status" 2>/dev/null | sed -n '1p'
}

get_proc_cmdline(){
	local pid="$1"
	[ -n "${pid}" ] || return 1
	tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null
}

get_proc_ppid(){
	local pid="$1"
	[ -n "${pid}" ] || return 1
	sed -n 's/^PPid:[[:space:]]*//p' "/proc/${pid}/status" 2>/dev/null | sed -n '1p'
}

install_parent_chain_contains(){
	local pattern="$1"
	local pid="$$"
	local depth=0
	local name=""
	local cmdline=""
	while [ -n "${pid}" ] && [ "${pid}" != "0" ] && [ "${depth}" -lt 12 ]
	do
		name="$(get_proc_name "${pid}")"
		cmdline="$(get_proc_cmdline "${pid}")"
		if echo "${name} ${cmdline}" | grep -q "${pattern}"; then
			return 0
		fi
		pid="$(get_proc_ppid "${pid}")"
		depth=$((depth + 1))
	done
	return 1
}

is_softcenter_offline_install(){
	local softcenter_installer_pattern="ks_tar_""install\\.sh"
	install_parent_chain_contains "${softcenter_installer_pattern}\\|start-stop-daemon"
}

is_fancyss_self_update_install(){
	[ -f "/tmp/fancyss_self_update_installing" ] && return 0
	install_parent_chain_contains "ss_update\\.sh\\|/koolshare/ss/websocket"
}

md5_file() {
	local file="$1"
	[ -f "${file}" ] || return 1
	md5sum "${file}" 2>/dev/null | awk '{print $1}'
}

prepare_websocketd_package() {
	local current="/koolshare/bin/websocketd"
	local incoming="${DIR}/bin/websocketd"
	local current_md5=""
	local incoming_md5=""
	rm -f /tmp/fancyss_websocketd_changed /tmp/fancyss_pending_websocketd_restart >/dev/null 2>&1 || true
	rm -rf /tmp/fancyss_deferred_websocketd >/dev/null 2>&1 || true
	[ -f "${incoming}" ] || {
		echo_date "本次安装包未包含 websocketd，跳过 websocketd 替换检查。"
		return 0
	}
	if [ -f "${current}" ]; then
		current_md5="$(md5_file "${current}")"
		incoming_md5="$(md5_file "${incoming}")"
		if [ -n "${current_md5}" ] && [ "${current_md5}" = "${incoming_md5}" ]; then
			echo_date "websocketd 未变化，跳过二进制替换和进程重启。"
			return 0
		fi
		if is_fancyss_self_update_install; then
			echo_date "检测到 websocketd 二进制变化，将先原子替换文件，待更新日志结束后后台静默重启。"
		else
			echo_date "检测到 websocketd 二进制变化，将先原子替换文件，安装完成后静默重启。"
		fi
	else
		echo_date "当前未安装 websocketd，将安装并拉起 websocketd。"
	fi
	echo 1 >/tmp/fancyss_websocketd_changed
}

install_websocketd_for_legacy_copy() {
	local incoming="${DIR}/bin/websocketd"
	local ws_bytes=0 ws_kb=128
	[ -f "${incoming}" ] || return 0
	if [ -f "/tmp/fancyss_websocketd_changed" ] || [ ! -f "/koolshare/bin/websocketd" ]; then
		ws_bytes=$(wc -c < "${incoming}" 2>/dev/null | awk '{print $1 + 0}')
		ws_kb=$(((ws_bytes + 1023) / 1024))
		[ "${ws_kb}" -gt 0 ] || ws_kb=128
		atomic_install_file "${incoming}" "/koolshare/bin/websocketd" "755" "${ws_kb}" "/jffs" || return 1
	fi
	# Remove from staging dir so subsequent `cp -rf` never overwrites a running binary in place (ETXTBSY).
	rm -f "${incoming}" >/dev/null 2>&1 || true
}

restart_websocketd_async() {
	local helper="/tmp/fancyss_restart_websocketd.sh"
	cat > "${helper}" <<-'EOF'
		#!/bin/sh
		WS_PIDFILE="/var/run/fancyss-websocketd.pid"
		SSD=""
		for candidate in /sbin/start-stop-daemon /usr/sbin/start-stop-daemon /bin/start-stop-daemon /usr/bin/start-stop-daemon
		do
			[ -x "${candidate}" ] || continue
			SSD="${candidate}"
			break
		done
		sleep 2
		if [ -f "${WS_PIDFILE}" ]; then
			if [ -n "${SSD}" ]; then
				"${SSD}" -K -q -p "${WS_PIDFILE}" >/dev/null 2>&1 || true
			fi
			pid="$(cat "${WS_PIDFILE}" 2>/dev/null)"
			if [ -n "${pid}" ] && [ "${pid}" != "$$" ] && kill -0 "${pid}" >/dev/null 2>&1; then
				kill "${pid}" >/dev/null 2>&1 || true
				kill -0 "${pid}" >/dev/null 2>&1 && sleep 1
				kill -9 "${pid}" >/dev/null 2>&1 || true
			fi
		fi
		killall websocketd >/dev/null 2>&1 || true
		ps w | grep -F "/koolshare/ss/websocket" | grep -v grep | awk '{print $1}' | while read -r pid
		do
			[ -n "${pid}" ] && [ "${pid}" != "$$" ] || continue
			kill "${pid}" >/dev/null 2>&1 || true
			kill -0 "${pid}" >/dev/null 2>&1 && sleep 1
			kill -9 "${pid}" >/dev/null 2>&1 || true
		done
		rm -f "${WS_PIDFILE}" >/dev/null 2>&1 || true
		if [ -x "/koolshare/bin/websocketd" ] && [ -f "/koolshare/ss/websocket" ]; then
			if [ -n "${SSD}" ]; then
				"${SSD}" -S -q -b -m -p "${WS_PIDFILE}" -x /koolshare/bin/websocketd -- --port=803 /koolshare/ss/websocket >/dev/null 2>&1
			else
				/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket >/dev/null 2>&1 &
				echo $! > "${WS_PIDFILE}"
			fi
		fi
		rm -f /tmp/fancyss_websocketd_changed >/dev/null 2>&1 || true
		rm -f "$0" >/dev/null 2>&1
	EOF
	chmod +x "${helper}" >/dev/null 2>&1
	sh "${helper}" </dev/null >/dev/null 2>&1 5>&- &
}

schedule_websocketd_after_self_update() {
	local helper="/tmp/fancyss_self_update_websocketd_restart.sh"
	cat > "${helper}" <<-'EOF'
		#!/bin/sh
		WS_PIDFILE="/var/run/fancyss-websocketd.pid"
		SSD=""
		for candidate in /sbin/start-stop-daemon /usr/sbin/start-stop-daemon /bin/start-stop-daemon /usr/bin/start-stop-daemon
		do
			[ -x "${candidate}" ] || continue
			SSD="${candidate}"
			break
		done
		waited=0
		while [ "${waited}" -lt 120 ]
		do
			grep -q "XU6J03M6" /tmp/upload/ss_log.txt 2>/dev/null && break
			sleep 1
			waited=$((waited + 1))
		done
		sleep 3
		if [ -f "${WS_PIDFILE}" ]; then
			if [ -n "${SSD}" ]; then
				"${SSD}" -K -q -p "${WS_PIDFILE}" >/dev/null 2>&1 || true
			fi
			pid="$(cat "${WS_PIDFILE}" 2>/dev/null)"
			if [ -n "${pid}" ] && [ "${pid}" != "$$" ] && kill -0 "${pid}" >/dev/null 2>&1; then
				kill "${pid}" >/dev/null 2>&1 || true
				kill -0 "${pid}" >/dev/null 2>&1 && sleep 1
				kill -9 "${pid}" >/dev/null 2>&1 || true
			fi
		fi
		killall websocketd >/dev/null 2>&1 || true
		ps w | grep -F "/koolshare/ss/websocket" | grep -v grep | awk '{print $1}' | while read -r pid
		do
			[ -n "${pid}" ] && [ "${pid}" != "$$" ] || continue
			kill "${pid}" >/dev/null 2>&1 || true
			kill -0 "${pid}" >/dev/null 2>&1 && sleep 1
			kill -9 "${pid}" >/dev/null 2>&1 || true
		done
		rm -f "${WS_PIDFILE}" /tmp/fancyss_self_update_installing /tmp/fancyss_pending_websocketd_restart /tmp/fancyss_websocketd_changed >/dev/null 2>&1 || true
		if [ -x "/koolshare/bin/websocketd" ] && [ -f "/koolshare/ss/websocket" ]; then
			if [ -n "${SSD}" ]; then
				"${SSD}" -S -q -b -m -p "${WS_PIDFILE}" -x /koolshare/bin/websocketd -- --port=803 /koolshare/ss/websocket >/dev/null 2>&1
			else
				/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket >/dev/null 2>&1 &
				echo $! > "${WS_PIDFILE}"
			fi
		fi
		rm -f "$0" >/dev/null 2>&1
	EOF
	chmod +x "${helper}" >/dev/null 2>&1
	date +%s 2>/dev/null > /tmp/fancyss_pending_websocketd_restart
	sh "${helper}" </dev/null >/dev/null 2>&1 5>&- &
}

handle_websocketd_after_install() {
	if [ ! -f "/tmp/fancyss_websocketd_changed" ]; then
		return 0
	fi
	if is_fancyss_self_update_install; then
		if [ -x "/koolshare/bin/websocketd" ]; then
			echo_date "检测到 fancyss 自更新场景，新版 websocketd 已完成原子替换，将在更新日志结束后后台静默重启。"
			schedule_websocketd_after_self_update
		else
			echo_date "检测到 fancyss 自更新场景，未找到可执行 websocketd，跳过重启。"
		fi
		return 0
	fi
	if is_softcenter_offline_install; then
		echo_date "检测到软件中心离线安装场景，新版 websocketd 已完成原子替换，安装完成后将静默重启。"
	else
		echo_date "websocketd 已完成原子替换，安装完成后将静默重启。"
	fi
	restart_websocketd_async
}

restart_status_runtime_async() {
	local helper="/tmp/fancyss_restart_status_runtime.sh"
	cat > "${helper}" <<-'EOF'
		#!/bin/sh
		. /koolshare/scripts/ss_listeners.sh
		. /koolshare/scripts/ss_log.sh
		LOG_FILE="/tmp/upload/status-runtime-helper.log"
		mkdir -p /tmp/upload
		: > "${LOG_FILE}" 2>/dev/null
		log_status_runtime() {
			echo_date "$@" >> "${LOG_FILE}" 2>/dev/null
		}
		start_status_serve_direct() {
			[ -x "/koolshare/bin/status-tool" ] || return 1
			chn="$(dbus get ss_basic_status_curl)"
			frn="$(dbus get ss_basic_status_furl)"
			[ -n "${chn}" ] || chn="$(dbus get ss_basic_curl)"
			[ -n "${frn}" ] || frn="$(dbus get ss_basic_furl)"
			ipv6="$(dbus get ss_basic_proxy_ipv6)"
			[ -n "${chn}" ] || chn="http://connectivitycheck.platform.hicloud.com/generate_204"
			[ -n "${frn}" ] || frn="http://www.google.com/generate_204"
			ps w | grep -E '(^| )/koolshare/bin/status-tool serve( |$)' | grep -v grep | while read -r pid rest
			do
				[ -n "${pid}" ] && kill "${pid}" >/dev/null 2>&1 || true
			done
			rm -f /tmp/status-tool.sock /var/run/status-tool-serve.pid >/dev/null 2>&1
			log_status_runtime "starting status-tool serve"
			env -i PATH="/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin" /koolshare/bin/status-tool serve \
				--socket-path /tmp/status-tool.sock \
				--china-url "${chn}" \
				--foreign-url "${frn}" \
				--proxy-ipv6 "${ipv6:-0}" \
				--foreign-proxy "socks5://127.0.0.1:23456" \
				--state-file /tmp/upload/ss_status_daemon.json \
				--legacy-file /tmp/upload/ss_status_front.txt >/dev/null 2>&1 &
			echo "$!" >/var/run/status-tool-serve.pid
			sleep 1
			if [ -S /tmp/status-tool.sock ] && ps w | grep -E '(^| )/koolshare/bin/status-tool serve( |$)' | grep -v grep >/dev/null 2>&1; then
				log_status_runtime "status-tool serve started"
			else
				log_status_runtime "status-tool serve did not stay alive"
			fi
		}
		status_serve_alive() {
			[ -S /tmp/status-tool.sock ] && ps w | grep -E '(^| )/koolshare/bin/status-tool serve( |$)' | grep -v grep >/dev/null 2>&1
		}
		should_start_status_serve() {
			[ "$(dbus get ss_basic_enable)" = "1" ] || return 1
			[ "$(dbus get ss_basic_status_bg)" != "1" ]
		}
		wait_status_preready() {
			local waited=0
			while ps w | grep -F "/koolshare/ss/ssconfig.sh" | grep -v grep >/dev/null 2>&1
			do
				[ "${waited}" -ge 20 ] && break
				sleep 1
				waited=$((waited + 1))
			done
			waited=0
			while ! fss_socks_listener >/dev/null
			do
				[ "${waited}" -ge 15 ] && break
				sleep 1
				waited=$((waited + 1))
			done
		}
		sleep 2
		log_status_runtime "checking status runtime"
		should_start_status_serve && wait_status_preready && start_status_serve_direct
		sleep 3
		if should_start_status_serve && ! status_serve_alive; then
			log_status_runtime "status runtime missing, retry"
			wait_status_preready
			start_status_serve_direct
		fi
		rm -f "$0" >/dev/null 2>&1
	EOF
	chmod +x "${helper}" >/dev/null 2>&1
	sh "${helper}" </dev/null >/dev/null 2>&1 5>&- &
}

report_install_migration_progress() {
	echo_date "$1"
}

get_model(){
	local ODMPID=$(nvram get odmpid)
	local PRODUCTID=$(nvram get productid)
	if [ -n "${ODMPID}" ];then
		MODEL="${ODMPID}"
	else
		MODEL="${PRODUCTID}"
	fi
	case "${MODEL}" in
		TUF-BE6500|TUF_BE6500) MODEL="TUF_6500" ;;
	esac
}

get_fw_type() {
	local KS_TAG=$(nvram get extendno|grep -E "_kool")
	if [ -d "/koolshare" ];then
		if [ -n "${KS_TAG}" ];then
			FW_TYPE_NAME="koolcenter官改固件"
		else
			FW_TYPE_NAME="koolcenter梅林改版固件"
		fi
	else
		if [ "$(uname -o|grep Merlin)" ];then
			FW_TYPE_NAME="梅林原版固件"
		else
			FW_TYPE_NAME="华硕官方固件"
		fi
	fi
}

get_pkg_field_from_file() {
	local file_path="$1"
	local field="$2"
	[ -f "${file_path}" ] || return 1
	tr -d '\r' < "${file_path}" | grep -Eo "PKG_${field}=.+" | awk -F "=" '{print $2}' | sed 's/"//g' | sed -n '1p'
}

sync_pkg_meta_runtime() {
	local pkg_file="$1"
	local pkg_name=""
	local pkg_arch=""
	local pkg_type=""
	local pkg_exta=""

	pkg_name="$(get_pkg_field_from_file "${pkg_file}" "NAME")"
	pkg_arch="$(get_pkg_field_from_file "${pkg_file}" "ARCH")"
	pkg_type="$(get_pkg_field_from_file "${pkg_file}" "TYPE")"
	pkg_exta="$(get_pkg_field_from_file "${pkg_file}" "EXTA")"

	[ -n "${pkg_name}" ] && fss_dbus_set_if_diff "ss_basic_pkg_name" "${pkg_name}"
	[ -n "${pkg_arch}" ] && fss_dbus_set_if_diff "ss_basic_pkg_arch" "${pkg_arch}"
	[ -n "${pkg_type}" ] && fss_dbus_set_if_diff "ss_basic_pkg_type" "${pkg_type}"
	fss_dbus_set_if_diff "ss_basic_pkg_exta" "${pkg_exta}"

	if [ -n "${pkg_arch}" ];then
		echo "${pkg_arch}" > /koolshare/.valid
	fi

	if [ -f "/koolshare/webs/Module_shadowsocks.asp" ];then
		[ -n "${pkg_name}" ] && sed -i "s/^var PKG_NAME=.*/var PKG_NAME=\"${pkg_name}\"/" /koolshare/webs/Module_shadowsocks.asp
		[ -n "${pkg_arch}" ] && sed -i "s/^var PKG_ARCH=.*/var PKG_ARCH=\"${pkg_arch}\"/" /koolshare/webs/Module_shadowsocks.asp
		[ -n "${pkg_type}" ] && sed -i "s/^var PKG_TYPE=.*/var PKG_TYPE=\"${pkg_type}\"/" /koolshare/webs/Module_shadowsocks.asp
		sed -i "s/^var PKG_EXTA=.*/var PKG_EXTA=\"${pkg_exta}\"/" /koolshare/webs/Module_shadowsocks.asp
	fi
}

version_to_num() {
	local version="$1"
	echo "${version}" | awk -F'[^0-9]+' '{printf("%d%03d%03d\n", $1+0, $2+0, $3+0)}'
}

version_lt() {
	local left="$1"
	local right="$2"
	[ -n "${left}" ] || return 0
	[ "$(version_to_num "${left}")" -lt "$(version_to_num "${right}")" ]
}

schema2_secret_decode_candidate() {
	local value="$1"
	local decoded=""
	local normalized=""

	[ -n "${value}" ] || return 1
	printf '%s' "${value}" | grep -Eq '^[A-Za-z0-9+/=]+$' || return 1
	[ $(( ${#value} % 4 )) -eq 0 ] || return 1

	decoded="$(printf '%s' "${value}" | base64_decode 2>/dev/null)" || return 1
	[ -n "${decoded}" ] || return 1

	normalized="$(printf '%s' "${decoded}" | base64_encode 2>/dev/null)"
	[ -n "${normalized}" ] || return 1
	[ "${normalized}" = "${value}" ] || return 1
	[ "${decoded}" != "${value}" ] || return 1

	printf '%s' "${decoded}"
}

schema2_anytls_pass_decode_candidate() {
	local value="$1"
	local decoded=""

	decoded="$(schema2_secret_decode_candidate "${value}")" || return 1
	printf '%s' "${decoded}" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' || return 1
	printf '%s' "${decoded}"
}

normalize_schema2_secret_fields_after_install() {
	local reason="$1"
	local force_scan="$2"
	local node_id=""
	local field=""
	local raw_value=""
	local plain_value=""
	local decoded=""
	local node_json=""
	local updated_json=""
	local updated_at=""
	local changed_nodes=0
	local changed_fields=0
	local scanned_nodes=0
	local total_nodes=0
	local fields="password naive_pass"

	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	if [ "${force_scan}" != "1" ] && [ "$(dbus get fss_data_secret_mode 2>/dev/null)" = "raw" ];then
		return 0
	fi
	total_nodes="$(fss_list_node_ids | awk 'NF{c++} END{print c+0}')"
	[ -n "${total_nodes}" ] || total_nodes=0
	echo_date "开始校正 schema2 密码字段（${reason}），共 ${total_nodes} 个节点..."

	for node_id in $(fss_list_node_ids)
	do
		[ -n "${node_id}" ] || continue
		scanned_nodes=$((scanned_nodes + 1))
		node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null)" || continue
		updated_json="${node_json}"
		updated_at="$(fss_now_ts_ms)"
		local node_changed=0

		for field in ${fields}
		do
			raw_value="$(printf '%s' "${updated_json}" | jq -r --arg f "${field}" '.[$f] // empty' 2>/dev/null)"
			[ -n "${raw_value}" ] || continue

			plain_value="$(fss_get_node_field_plain "${node_id}" "${field}" 2>/dev/null)"
			decoded=""

			if [ -n "${plain_value}" ] && [ "${plain_value}" != "${raw_value}" ]; then
				decoded="${plain_value}"
			else
				decoded="$(schema2_secret_decode_candidate "${raw_value}")" || decoded=""
			fi

			[ -n "${decoded}" ] || continue
			[ "${decoded}" != "${raw_value}" ] || continue

			updated_json="$(printf '%s' "${updated_json}" | jq -c \
				--arg f "${field}" \
				--arg v "${decoded}" \
				--argjson updated_at "${updated_at}" \
				'.[$f] = $v
				| ._b64_mode = "raw"
				| ._rev = (((._rev // 0) | tonumber? // 0) + 1)
				| ._updated_at = $updated_at' 2>/dev/null)" || continue
			node_changed=1
			changed_fields=$((changed_fields + 1))
			echo_date "校正 schema2 节点 ${node_id} 的 ${field} 字段：base64 -> raw（${reason}）"
		done

		if [ "${node_changed}" = "1" ]; then
			dbus set fss_node_${node_id}="$(fss_b64_encode "${updated_json}")"
			changed_nodes=$((changed_nodes + 1))
		fi
		if [ "${scanned_nodes}" = "1" ] || [ $((scanned_nodes % 20)) -eq 0 ] || [ "${scanned_nodes}" = "${total_nodes}" ]; then
			echo_date "schema2 密码字段校正进度：${scanned_nodes}/${total_nodes}"
		fi
	done

	if [ "${changed_nodes}" -gt 0 ]; then
		fss_touch_node_catalog_ts >/dev/null 2>&1 || true
		fss_touch_node_config_ts >/dev/null 2>&1 || true
		echo_date "已完成 schema2 密码字段校正：节点 ${changed_nodes} 个，字段 ${changed_fields} 项。"
	else
		echo_date "schema2 密码字段校正完成：未发现需要修正的节点。"
	fi
}

normalize_schema2_anytls_pass_after_install() {
	local reason="$1"
	local node_id=""
	local raw_value=""
	local decoded=""
	local node_json=""
	local updated_json=""
	local updated_at=""
	local changed_nodes=0
	local scanned_nodes=0
	local total_nodes=0

	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	total_nodes="$(fss_list_node_ids | awk 'NF{c++} END{print c+0}')"
	[ -n "${total_nodes}" ] || total_nodes=0

	for node_id in $(fss_list_node_ids)
	do
		[ -n "${node_id}" ] || continue
		scanned_nodes=$((scanned_nodes + 1))
		node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null)" || continue
		[ "$(printf '%s' "${node_json}" | jq -r '.type // empty' 2>/dev/null)" = "9" ] || continue
		raw_value="$(printf '%s' "${node_json}" | jq -r '.anytls_pass // empty' 2>/dev/null)"
		[ -n "${raw_value}" ] || continue
		decoded="$(schema2_anytls_pass_decode_candidate "${raw_value}")" || decoded=""
		[ -n "${decoded}" ] || continue
		[ "${decoded}" != "${raw_value}" ] || continue

		updated_at="$(fss_now_ts_ms)"
		updated_json="$(printf '%s' "${node_json}" | jq -c \
			--arg v "${decoded}" \
			--argjson updated_at "${updated_at}" \
			'.anytls_pass = $v
			| ._b64_mode = "raw"
			| ._rev = (((._rev // 0) | tonumber? // 0) + 1)
			| ._updated_at = $updated_at' 2>/dev/null)" || continue
		dbus set fss_node_${node_id}="$(fss_b64_encode "${updated_json}")"
		changed_nodes=$((changed_nodes + 1))
		echo_date "校正 AnyTLS 节点 ${node_id} 的认证密码：旧版 base64 -> raw（${reason}）"
	done

	if [ "${changed_nodes}" -gt 0 ]; then
		fss_touch_node_catalog_ts >/dev/null 2>&1 || true
		fss_touch_node_config_ts >/dev/null 2>&1 || true
		echo_date "已完成 AnyTLS 认证密码校正：节点 ${changed_nodes} 个。"
	fi
}

cleanup_legacy_smartdns_user_configs() {
	local old_ver="$1"
	[ -n "${old_ver}" ] || return 0
	if ! version_lt "${old_ver}" "3.5.6"; then
		return 0
	fi
	if [ -n "$(find /koolshare/ss/rules -maxdepth 1 -type f -name 'smartdns_smrt_*_user.conf' 2>/dev/null)" ];then
		echo_date "检测到旧版 fancyss（${old_ver}）的自定义 smartdns 配置。"
		echo_date "3.5.6 起 smartdns 改为由 fancyss 按前端设置动态生成配置。"
		echo_date "旧版 smartdns 自定义模板将被移除，升级后请在 smartdns 的 chn / gfw DNS 选择界面重新调整上游。"
		find /koolshare/ss/rules -maxdepth 1 -type f -name 'smartdns_smrt_*_user.conf' -delete 2>/dev/null
	fi
}

platform_test(){
	# 带koolshare文件夹，有httpdb和skipdb的固件位支持固件
	if [ -d "/koolshare" -a -x "/koolshare/bin/httpdb" -a -x "/usr/bin/skipd" ];then
		echo_date "机型：${MODEL} ${FW_TYPE_NAME} 符合安装要求，开始安装插件！"
	else
		exit_install 1
	fi

	# 继续判断各个固件的内核和架构
	PKG_ARCH=$(cat ${DIR}/.valid)
	ROT_ARCH=$(uname -m)
	KEL_VERS=$(uname -r)
	PKG_NAME=$(get_pkg_field_from_file /tmp/shadowsocks/webs/Module_shadowsocks.asp "NAME")
	PKG_ARCH=$(get_pkg_field_from_file /tmp/shadowsocks/webs/Module_shadowsocks.asp "ARCH")
	PKG_TYPE=$(get_pkg_field_from_file /tmp/shadowsocks/webs/Module_shadowsocks.asp "TYPE")

	# fancyss_arm
	if [ "${PKG_ARCH}" == "arm" ]; then
		case "${LINUX_VER}" in
			"26")
				if [ "${ROT_ARCH}" == "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
				else
					echo_date "架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"41"|"419")
				if [ "${ROT_ARCH}" == "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_full或者fancyss_hnd_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				elif [ "${ROT_ARCH}" == "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"44")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_qca_full或者fancyss_qca_lite！"		
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_qca"
				exit_install 1
				;;
			"54")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				case "${MODEL}" in
					"ZenWiFi_BD4")
						echo_date "建议使用fancyss_ipq32_full或者fancyss_ipq32_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq32"
						exit_install 1
						;;
					"TUF_6500")
						echo_date "建议使用fancyss_ipq64_full或者fancyss_ipq64_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq64"
						exit_install 1
						;;
					"TX-AX6000"|"TUF-AX4200Q"|"RT-AX57_Go"|"GS7"|"ZenWiFi_BT8P"|"GS7_Air"|"GS-BE7200X")
						echo_date "建议使用fancyss_mtk_full或者fancyss_mtk_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_mtk"
						exit_install 1
						;;
					*)
						echo_date "原因：暂不支持你的路由器型号：${MODEL}，请联系插件作者！"		
						exit_install 1
						;;
				esac
				;;
			"515")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				if [ "${MODEL}" = "RT-BE92U" ] && [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
				fi
				exit_install 1
				;;
			*)
				echo_date "内核：${KEL_VERS}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				exit_install 1
				;;
		esac
	fi
	
	# fancyss_hnd
	if [ "${PKG_ARCH}" = "hnd" ]; then
		case "${LINUX_VER}" in
			"41"|"419")
				if [ "${ROT_ARCH}" = "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
				elif [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
					echo_date
					echo_date "----------------------------------------------------------------------"
					echo_date "你的机型是${ROT_ARCH}架构，当前使用的是32位版本的fancyss！"
					echo_date "建议使用64位的fancyss，如fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
					echo_date "----------------------------------------------------------------------"
					echo_date
					echo_date "继续安装32位的fancyss_${PKG_ARCH}_${PKG_TYPE}！"
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"26")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_arm_full或者fancyss_arm_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_arm"
				exit_install 1
				;;
			"44")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_qca_full或者fancyss_qca_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_qca"
				exit_install 1
				;;
			"54")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				case "${MODEL}" in
					"ZenWiFi_BD4")
						echo_date "建议使用fancyss_ipq32_full或者fancyss_ipq32_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq32"
						exit_install 1
						;;
					"TUF_6500")
						echo_date "建议使用fancyss_ipq64_full或者fancyss_ipq64_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq64"
						exit_install 1
						;;
					"TX-AX6000"|"TUF-AX4200Q"|"RT-AX57_Go"|"GS7"|"ZenWiFi_BT8P"|"GS7_Air"|"GS-BE7200X")
						echo_date "建议使用fancyss_mtk_full或者fancyss_mtk_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_mtk"
						exit_install 1
						;;
					*)
						echo_date "原因：暂不支持你的路由器型号：${MODEL}，请联系插件作者！"		
						exit_install 1
						;;
				esac
				;;
			"515")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				if [ "${MODEL}" = "RT-BE92U" ] && [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
				fi
				exit_install 1
				;;
			*)
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				exit_install 1
				;;
		esac
	fi

	# fancyss_hnd_v8
	if [ "${PKG_ARCH}" = "hnd_v8" ]; then
		case "${LINUX_VER}" in
			"41"|"419")
				if [ "${ROT_ARCH}" = "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！"
					echo_date "原因：无法在32位的路由器上使用64位程序的fancyss_${PKG_ARCH}_${PKG_TYPE}！"
					echo_date "建议使用fancyss_hnd_full或者fancyss_hnd_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					echo_date "退出安装！"
					exit_install 1
				elif [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"515")
				if [ "${MODEL}" = "RT-BE92U" ] && [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，机型：${MODEL}，fancyss_${PKG_ARCH}_${PKG_TYPE}暂不支持该机型及架构组合！"
					exit_install 1
				fi
				;;
			"26")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_arm_full或者fancyss_arm_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_arm"
				exit_install 1
				;;
			"44")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_qca_full或者fancyss_qca_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_qca"
				exit_install 1
				;;
			"54")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				case "${MODEL}" in
					"ZenWiFi_BD4")
						echo_date "建议使用fancyss_ipq32_full或者fancyss_ipq32_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq32"
						exit_install 1
						;;
					"TUF_6500")
						echo_date "建议使用fancyss_ipq64_full或者fancyss_ipq64_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq64"
						exit_install 1
						;;
					"TX-AX6000"|"TUF-AX4200Q"|"RT-AX57_Go"|"GS7"|"ZenWiFi_BT8P"|"GS7_Air"|"GS-BE7200X")
						echo_date "建议使用fancyss_mtk_full或者fancyss_mtk_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_mtk"
						exit_install 1
						;;
					*)
						echo_date "原因：暂不支持你的路由器型号：${MODEL}，请联系插件作者！"		
						exit_install 1
						;;
				esac
				;;
			*)
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				exit_install 1
				;;
		esac
	fi

	# fancyss_qca
	if [ "${PKG_ARCH}" = "qca" ]; then
		case "${LINUX_VER}" in
			"44")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
				;;
			"26")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_arm_full或者fancyss_arm_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_arm"
				exit_install 1
				;;
			"41"|"419")
				if [ "${ROT_ARCH}" = "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_full或者fancyss_hnd_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				elif [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"54")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				case "${MODEL}" in
					"ZenWiFi_BD4")
						echo_date "建议使用fancyss_ipq32_full或者fancyss_ipq32_lite！"
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq32"
						exit_install 1
						;;
					"TUF_6500")
						echo_date "建议使用fancyss_ipq64_full或者fancyss_ipq64_lite！"
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq64"
						exit_install 1
						;;
					"TX-AX6000"|"TUF-AX4200Q"|"RT-AX57_Go"|"GS7"|"ZenWiFi_BT8P"|"GS7_Air"|"GS-BE7200X")
						echo_date "建议使用fancyss_mtk_full或者fancyss_mtk_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_mtk"
						exit_install 1
						;;
					*)
						echo_date "原因：暂不支持你的路由器型号：${MODEL}，请联系插件作者！"
						exit_install 1
						;;
				esac
				;;
			"515")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				if [ "${MODEL}" = "RT-BE92U" ] && [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
				fi
				exit_install 1
				;;
			*)
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				exit_install 1
				;;
		esac
	fi

	# fancyss_mtk
	if [ "${PKG_ARCH}" == "mtk" ]; then
		case "${LINUX_VER}" in
			"54")
				case "${MODEL}" in
					"ZenWiFi_BD4")
						echo_date "建议使用fancyss_ipq32_full或者fancyss_ipq32_lite！"	
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq32"
						exit_install 1
						;;
					"TUF_6500")
						echo_date "建议使用fancyss_ipq64_full或者fancyss_ipq64_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq64"
						exit_install 1
						;;
					"TX-AX6000"|"TUF-AX4200Q"|"RT-AX57_Go"|"GS7"|"ZenWiFi_BT8P"|"GS7_Air"|"GS-BE7200X")
						echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
						;;
					*)
						echo_date "原因：暂不支持你的路由器型号：${MODEL}，请联系插件作者！"		
						exit_install 1
						;;
				esac
				;;
			"26")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_arm_full或者fancyss_arm_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_arm"
				exit_install 1
				;;
			"41"|"419")
				if [ "${ROT_ARCH}" == "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_full或者fancyss_hnd_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				elif [ "${ROT_ARCH}" == "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"44")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_hnd_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_qca_full或者fancyss_qca_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_qca"
				exit_install 1
				;;
			"515")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				if [ "${MODEL}" = "RT-BE92U" ] && [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
				fi
				exit_install 1
				;;
			*)
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				exit_install 1
				;;
		esac
	fi

	# fancyss_ipq32
	if [ "${PKG_ARCH}" = "ipq32" ]; then
		case "${LINUX_VER}" in
			"54")
				case "${MODEL}" in
					"ZenWiFi_BD4")
						echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
						;;
					"TUF_6500")
						echo_date "建议使用fancyss_ipq64_full或者fancyss_ipq64_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq64"
						exit_install 1
						;;
					"TX-AX6000"|"TUF-AX4200Q"|"RT-AX57_Go"|"GS7"|"ZenWiFi_BT8P"|"GS7_Air"|"GS-BE7200X")
						echo_date "建议使用fancyss_mtk_full或者fancyss_mtk_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_mtk"
						exit_install 1
						;;
					*)
						echo_date "原因：暂不支持你的路由器型号：${MODEL}，请联系插件作者！"		
						exit_install 1
						;;
				esac
				;;
			"26")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_arm_full或者fancyss_arm_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_arm"
				exit_install 1
				;;
			"41"|"419")
				if [ "${ROT_ARCH}" = "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_full或者fancyss_hnd_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				elif [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"44")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_hnd_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_qca_full或者fancyss_qca_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_qca"
				exit_install 1
				;;
			"515")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				if [ "${MODEL}" = "RT-BE92U" ] && [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
				fi
				exit_install 1
				;;
			*)
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				exit_install 1
				;;
		esac
	fi

	# fancyss_ipq64
	if [ "${PKG_ARCH}" = "ipq64" ]; then
		case "${LINUX_VER}" in
			"54")
				case "${MODEL}" in
					"ZenWiFi_BD4")
						echo_date "建议使用fancyss_ipq32_full或者fancyss_ipq32_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_ipq32"
						exit_install 1
						;;
					"TUF_6500")
						echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，安装fancyss_${PKG_ARCH}_${PKG_TYPE}！"
						;;
					"TX-AX6000"|"TUF-AX4200Q"|"RT-AX57_Go"|"GS7"|"ZenWiFi_BT8P"|"GS7_Air"|"GS-BE7200X")
						echo_date "建议使用fancyss_mtk_full或者fancyss_mtk_lite！"		
						echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_mtk"
						exit_install 1
						;;
					*)
						echo_date "原因：暂不支持你的路由器型号：${MODEL}，请联系插件作者！"		
						exit_install 1
						;;
				esac
				;;
			"26")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_arm_full或者fancyss_arm_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_arm"
				exit_install 1
				;;
			"41"|"419")
				if [ "${ROT_ARCH}" = "armv7l" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_full或者fancyss_hnd_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				elif [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd"
					exit_install 1
				else
					echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该架构！退出！"
					exit_install 1
				fi
				;;
			"44")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_hnd_${PKG_TYPE}不适用于该内核版本！"
				echo_date "建议使用fancyss_qca_full或者fancyss_qca_lite！"
				echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_qca"
				exit_install 1
				;;
			"515")
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				if [ "${MODEL}" = "RT-BE92U" ] && [ "${ROT_ARCH}" = "aarch64" ]; then
					echo_date "建议使用fancyss_hnd_v8_full或者fancyss_hnd_v8_lite！"
					echo_date "下载地址：https://github.com/hq450/fancyss_history_package/tree/master/fancyss_hnd_v8"
				fi
				exit_install 1
				;;
			*)
				echo_date "内核：${KEL_VERS}，架构：${ROT_ARCH}，fancyss_${PKG_ARCH}_${PKG_TYPE}不适用于该内核版本！"
				exit_install 1
				;;
		esac
	fi
}

exit_install(){
	local state="${1:-0}"
	if [ -n "${fss_checkpoint:-}" ]; then
		fss_checkpoint_end "$state" || state=1
	elif [ "$state" = 1 ]; then
		fss_recover_center
	fi
	local PKG_ARCH=$(cat ${DIR}/.valid)
	case $state in
		1)
			if [ -d /tmp/ss_backup ] && [ -n "$(ls /tmp/ss_backup/P*.sh 2>/dev/null)" ];then
				mkdir -p /koolshare/ss/postscripts >/dev/null 2>&1 || true
				find /tmp/ss_backup -name "P*.sh" | xargs -i mv {} -f /koolshare/ss/postscripts/ >/dev/null 2>&1 || true
				rmdir /tmp/ss_backup >/dev/null 2>&1 || true
			fi
			if is_fancyss_self_update_install; then
				rm -f /tmp/fancyss_self_update_installing /tmp/fancyss_pending_websocketd_restart >/dev/null 2>&1 || true
			fi
			rm -f /tmp/fancyss_websocketd_changed >/dev/null 2>&1 || true
			rm -rf "/tmp/fss_install_plan.$$" >/dev/null 2>&1 || true
			echo_date "fancyss项目地址：https://github.com/hq450/fancyss"
			echo_date "退出安装！"
			cleanup_install_tmp
			# The software center clears the install flag on exit 1.
			# A verified rollback is still an installation error.
			[ "$fss_restored_install" != 1 ] || exit 2
			exit 1
			;;
		0|*)
			rm -f /tmp/fancyss_websocketd_changed >/dev/null 2>&1 || true
			rm -rf "/tmp/fss_install_plan.$$" >/dev/null 2>&1 || true
			cleanup_install_tmp
			exit 0
			;;
	esac
}

cleanup_install_tmp(){
	# 仅清理当前安装脚本所在的 /tmp 解压目录，避免误删 /tmp 下其它文件。
	case "${DIR}" in
		/tmp/*)
			if [ "${DIR}" != "/tmp" -a "${DIR}" != "/tmp/" ];then
				rm -rf "${DIR}" >/dev/null 2>&1
			fi
			;;
	esac
}

__get_name_by_type() {
	case "$1" in
	6)
		echo "Naïve"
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
	esac
}

append_backup_nodes_schema2(){
	local backup_file="$1"
	local order_csv next_id max_id reserved_max imported_order="" node_json node_id stored_json node_ts
	local first_imported=""

	[ -f "${backup_file}" ] || return 1
	order_csv=$(dbus get fss_node_order)
	next_id=$(dbus get fss_node_next_id)
	[ -n "${next_id}" ] || next_id=1
	max_id=$(printf '%s' "${order_csv}" | tr ',' '\n' | sed '/^$/d' | sort -n | tail -n1)
	[ -n "${max_id}" ] || max_id=0
	reserved_max=$(jq -r '._id // empty' "${backup_file}" 2>/dev/null | sed '/^$/d' | sort -n | tail -n1)
	if [ -n "${reserved_max}" ] && [ "${reserved_max}" -gt "${max_id}" ] 2>/dev/null;then
		max_id="${reserved_max}"
	fi
	if [ "${next_id}" -le "${max_id}" ] 2>/dev/null;then
		next_id=$((max_id + 1))
	fi

	while IFS= read -r node_json
	do
		[ -z "${node_json}" ] && continue
		node_json=$(printf '%s' "${node_json}" | jq -c . 2>/dev/null)
		[ -z "${node_json}" ] && continue
		node_id=$(printf '%s' "${node_json}" | jq -r '._id // empty')
		if [ -z "${node_id}" ];then
			node_id="${next_id}"
			next_id=$((next_id + 1))
		fi
		node_ts=$(fss_now_ts_ms)
		stored_json=$(printf '%s' "${node_json}" | jq -c --arg id "${node_id}" --argjson ts "${node_ts}" '
			with_entries(select(.value != "" and .value != null))
			| del(._schema, ._rev, ._source, ._updated_at, ._migrated_from, .server_ip, .latency, .ping)
			| if ((.type // "") == "4" and ((.xray_prot // "") == "")) then .xray_prot = "vless" else . end
			| . + {
				"_schema": 2,
				"_id": $id,
				"_rev": 1,
				"_source": "lite-restore",
				"_updated_at": $ts
			}
			| ._created_at = (((._created_at // $ts) | tonumber? // $ts) | if . < 1000000000000 then (. * 1000) else . end)
		')
		fss_clear_webtest_cache_node "${node_id}"
		dbus set fss_node_${node_id}="$(fss_b64_encode "${stored_json}")"
		imported_order="${imported_order}${imported_order:+,}${node_id}"
		[ -n "${first_imported}" ] || first_imported="${node_id}"
		if [ "${node_id}" -gt "${max_id}" ] 2>/dev/null;then
			max_id="${node_id}"
		fi
	done < "${backup_file}"

	[ -z "${imported_order}" ] && return 1
	if [ -n "${order_csv}" ];then
		dbus set fss_node_order="${order_csv},${imported_order}"
	else
		dbus set fss_node_order="${imported_order}"
	fi
	dbus set fss_data_schema=2
	dbus set fss_node_next_id="$((max_id + 1))"
	if [ -z "$(fss_get_current_node_id 2>/dev/null)" ] && [ -n "${first_imported}" ];then
		fss_set_current_node_id "${first_imported}"
	fi
	fss_touch_node_catalog_ts >/dev/null 2>&1
	fss_touch_node_config_ts >/dev/null 2>&1
	return 0
}

full2lite(){
	# 当从full版本切换到lite版本的时候，需要将full-only节点进行备份后，从节点列表里删除相应节点
	# 1. 将所有不支持的节点数据储存到备份文件
	local tmp_kv="/tmp/fancyss_kv.txt"
	local backup_dir="/koolshare/configs/fanyss"
	local backup_file="${backup_dir}/fancyss_kv.json"
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ];then
		local remove_flag=0
		local keep_order=""
		local max_keep=0
		local old_current="$(fss_get_current_node_id 2>/dev/null)"
		local old_failover="$(fss_get_failover_node_id 2>/dev/null)"
		local new_current=""
		local new_failover=""
		local tmp_dir=""
		local nodes_dir=""
		local meta_file=""
		local removed_ids=""
		local json_file=""
		local node_meta=""
		local TY=""
		local NAME=""
		mkdir -p "${backup_dir}"
		: > "${backup_file}"
		tmp_dir="$(fss_mktemp_dir full2lite 2>/dev/null)"
		nodes_dir="${tmp_dir}/nodes"
		meta_file="${tmp_dir}/nodes.meta.tsv"
		if [ -n "${tmp_dir}" ] && fss_dump_v2_node_json_dir "${nodes_dir}" >/dev/null 2>&1; then
			find "${nodes_dir}" -maxdepth 1 -type f -name '*.json' | sort | xargs -r jq -r '[._id, (.type // ""), (.name // "")] | @tsv' > "${meta_file}" 2>/dev/null || true
		fi
		while IFS= read -r NU
		do
			[ -n "${NU}" ] || continue
			TY=""
			NAME=""
			json_file="${nodes_dir}/${NU}.json"
			if [ -s "${meta_file}" ] && [ -f "${json_file}" ]; then
				node_meta="$(grep -m1 "^${NU}	" "${meta_file}" 2>/dev/null)"
				if [ -n "${node_meta}" ]; then
					TY="$(printf '%s' "${node_meta}" | awk -F '\t' '{print $2}')"
					NAME="$(printf '%s' "${node_meta}" | cut -f3-)"
				fi
			fi
			if [ -z "${TY}" ]; then
				TY="$(fss_get_node_field_plain "${NU}" type)"
				NAME="$(fss_get_node_field_plain "${NU}" name)"
			fi
			case "${TY}" in
			6|7)
				echo_date "备份并从节点列表里移除第$NU个$(__get_name_by_type ${TY})节点：【${NAME}】"
				if [ -f "${json_file}" ]; then
					jq -c '
						with_entries(select(.value != "" and .value != null))
						| del(._schema, ._rev, ._source, ._updated_at, ._migrated_from, .server_ip, .latency, .ping)
					' "${json_file}" >> "${backup_file}"
				else
					fss_v2_get_node_json_by_id "${NU}" | jq -c '
						with_entries(select(.value != "" and .value != null))
						| del(._schema, ._rev, ._source, ._updated_at, ._migrated_from, .server_ip, .latency, .ping)
					' >> "${backup_file}"
				fi
				removed_ids="${removed_ids} ${NU}"
				dbus remove fss_node_${NU}
				remove_flag=1
				;;
			*)
				keep_order="${keep_order}${keep_order:+,}${NU}"
				if [ "${NU}" -gt "${max_keep}" ] 2>/dev/null;then
					max_keep="${NU}"
				fi
				;;
			esac
		done <<-EOF
		$(fss_list_node_ids)
		EOF
		if [ "${remove_flag}" != "1" ];then
			rm -rf "${tmp_dir}"
			rm -rf "${backup_file}"
			return
		fi
		for NU in ${removed_ids}
		do
			[ -n "${NU}" ] || continue
			fss_clear_webtest_cache_node "${NU}"
		done
		[ -n "${keep_order}" ] && dbus set fss_node_order="${keep_order}" || dbus remove fss_node_order
		if [ -n "${keep_order}" ];then
			if printf '%s' "${keep_order}" | tr ',' '\n' | grep -Fxq "${old_current}" 2>/dev/null;then
				new_current="${old_current}"
			else
				new_current="$(printf '%s' "${keep_order}" | cut -d ',' -f 1)"
			fi
			if [ -n "${old_failover}" ] && printf '%s' "${keep_order}" | tr ',' '\n' | grep -Fxq "${old_failover}" 2>/dev/null;then
				new_failover="${old_failover}"
			fi
		fi
		fss_set_current_node_id "${new_current}"
		fss_set_failover_node_id "${new_failover}"
		dbus set fss_data_schema=2
		dbus set fss_node_next_id="$((max_keep + 1))"
		fss_touch_node_catalog_ts >/dev/null 2>&1
		fss_touch_node_config_ts >/dev/null 2>&1
		if [ -s "${backup_file}" ];then
			echo_date "📁lite版本不支持的节点成功备份到${backup_file}"
		else
			rm -rf "${backup_file}"
		fi
		rm -rf "${tmp_dir}"
		return
	fi
	dbus list ssconf_basic_ | grep -E "_[0-9]+=" | sed '/^ssconf_basic_.\+_[0-9]\+=$/d' | sed 's/^ssconf_basic_//' >"${tmp_kv}"
	NODES_INFO=$(sed -n 's/type_\([0-9]\+=[67]\)/\1/p' "${tmp_kv}" | sort -n)
	if [ -z "${NODES_INFO}" ];then
		rm -rf "${tmp_kv}" "${backup_file}"
		return
	fi
	if [ -n "${NODES_INFO}" ];then
		mkdir -p "${backup_dir}"
		: > "${backup_file}"
		for NODE_INFO in ${NODES_INFO}
		do
			local NU=$(echo "${NODE_INFO}" | awk -F"=" '{print $1}')
			local TY=$(echo "${NODE_INFO}" | awk -F"=" '{print $2}')
			echo_date "备份并从节点列表里移除第$NU个$(__get_name_by_type ${TY})节点：【$(dbus get ssconf_basic_name_${NU})】"
			# 备份
			grep "_${NU}=" "${tmp_kv}" | sed "s/_${NU}=/\":\"/" | sed 's/^/"/;s/$/\"/;s/$/,/g;1 s/^/{/;$ s/,$/}/' | tr -d '\n' | sed 's/$/\n/' >>"${backup_file}"
			# 删除
			dbus list ssconf_basic_|grep "_${NU}="|sed -n 's/\(ssconf_basic_\w\+\)=.*/\1/p' |  while read key
			do
				dbus remove $key
			done
		done
		
		if [ -s "${backup_file}" ];then
			echo_date "📁lite版本不支持的节点成功备份到${backup_file}"
			rm -rf "${tmp_kv}"
		else
			rm -rf "${tmp_kv}" "${backup_file}"
		fi
	fi
}

lite2full(){
	if [ ! -f "/koolshare/configs/fanyss/fancyss_kv.json" ];then
		return
	fi
	
	echo_date "检测到上次安装fancyss lite备份的不支持节点，准备恢复！"
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ];then
		append_backup_nodes_schema2 "/koolshare/configs/fanyss/fancyss_kv.json"
		echo_date "节点恢复成功！"
		sync
		rm -rf /koolshare/configs/fanyss/fancyss_kv.json
		return
	fi
	local file_name=fancyss_nodes_restore
	cat > /tmp/${file_name}.sh <<-EOF
		#!/bin/sh
		source /koolshare/scripts/base.sh
		#------------------------
	EOF
	NODE_INDEX=$(dbus list ssconf_basic_name_ | sed -n 's/^.*_\([0-9]\+\)=.*/\1/p' | sort -rn | sed -n '1p')
	[ -z "${NODE_INDEX}" ] && NODE_INDEX="0"
	local count=$(($NODE_INDEX + 1))
	while read nodes; do
		echo ${nodes} | sed 's/\",\"/\"\n\"/g;s/^{//;s/}$//' | sed 's/^\"/dbus set ssconf_basic_/g' | sed "s/\":/_${count}=/g" >>/tmp/${file_name}.sh
		let count+=1
	done < /koolshare/configs/fanyss/fancyss_kv.json
	chmod +x /tmp/${file_name}.sh
	sh /tmp/${file_name}.sh
	echo_date "节点恢复成功！"
	sync
	rm -rf /tmp/${file_name}.sh
	rm -rf /tmp/${file_name}.txt
	rm -rf /koolshare/configs/fanyss/fancyss_kv.json
}

restore_anytls_backup_for_lite(){
	local backup_file="/koolshare/configs/fanyss/fancyss_kv.json"
	local restore_tmp="/tmp/fancyss_anytls_restore.$$.json"
	local remain_tmp="/tmp/fancyss_kv_remain.$$.json"
	[ -s "${backup_file}" ] || return 0
	jq -c 'select((.type // "" | tostring) == "9")' "${backup_file}" > "${restore_tmp}" 2>/dev/null || {
		rm -f "${restore_tmp}"
		return 0
	}
	if [ ! -s "${restore_tmp}" ]; then
		rm -f "${restore_tmp}"
		return 0
	fi
	jq -c 'select((.type // "" | tostring) != "9")' "${backup_file}" > "${remain_tmp}" 2>/dev/null || : > "${remain_tmp}"
	echo_date "检测到历史 lite 备份中存在 AnyTLS 节点，当前 lite 版本已支持 AnyTLS，正在自动恢复..."
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ]; then
		append_backup_nodes_schema2 "${restore_tmp}"
	else
		local file_name=fancyss_anytls_nodes_restore
		cat > /tmp/${file_name}.sh <<-EOF
			#!/bin/sh
			source /koolshare/scripts/base.sh
			#------------------------
		EOF
		local node_index=$(dbus list ssconf_basic_name_ | sed -n 's/^.*_\([0-9]\+\)=.*/\1/p' | sort -rn | sed -n '1p')
		[ -z "${node_index}" ] && node_index="0"
		local count=$((node_index + 1))
		while IFS= read -r nodes; do
			[ -n "${nodes}" ] || continue
			echo "${nodes}" | sed 's/\",\"/\"\n\"/g;s/^{//;s/}$//' | sed 's/^\"/dbus set ssconf_basic_/g' | sed "s/\":/_${count}=/g" >> /tmp/${file_name}.sh
			count=$((count + 1))
		done < "${restore_tmp}"
		chmod +x /tmp/${file_name}.sh
		sh /tmp/${file_name}.sh
		rm -f /tmp/${file_name}.sh
	fi
	if [ -s "${remain_tmp}" ]; then
		mv -f "${remain_tmp}" "${backup_file}"
	else
		rm -f "${remain_tmp}" "${backup_file}"
	fi
	rm -f "${restore_tmp}"
	echo_date "历史备份的 AnyTLS 节点恢复成功！"
	sync
}

check_empty_node(){
	# 从full版本切换为lite版本后，full-only节点将会被删除，比如naive、tuic节点
	# 如果安装lite版本的时候，full版本使用的是以上节点，则这些节点可能是空的，此时应该切换为下一个不为空的节点，或者关闭插件（没有可用节点的情况）
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ];then
		local NODES_SEQ=$(fss_list_node_ids)
		if [ -z "${NODES_SEQ}" ];then
			dbus set ss_basic_enable="0"
			ss_basic_enable="0"
			return 0
		fi

		local CURR_NODE=$(fss_get_current_node_id)
		if [ -z "${CURR_NODE}" ];then
			dbus set ss_basic_enable="0"
			ss_basic_enable="0"
			return 0
		fi

		local NODE_FIRST=$(printf '%s\n' "${NODES_SEQ}" | sed -n '1p')
		local CURR_TYPE=$(fss_get_node_field_plain "${CURR_NODE}" type)
		if [ -z "${CURR_TYPE}" ];then
			echo_date "检测到当前节点为空，调整默认节点为节点列表内的第一个节点!"
			fss_set_current_node_id "${NODE_FIRST}"
			return 0
		fi
		return 0
	fi
	local NODES_SEQ=$(dbus list ssconf_basic_name_ | sed -n 's/^.*_\([0-9]\+\)=.*/\1/p' | sort -n)
	if [ -z "${NODES_SEQ}" ];then
		# 没有任何节点，可能是新安装插件，可能是full安装lite被删光了
		dbus set ss_basic_enable="0"
		ss_basic_enable="0"
		return 0
	fi
	
	local CURR_NODE=$(dbus get ssconf_basic_node)
	if [ -z "${CURR_NODE}" ];then
		# 有节点，但是没有没有选择节点
		dbus set ss_basic_enable="0"
		ss_basic_enable="0"
		return 0
	fi
	
	local NODE_INDEX=$(echo ${NODES_SEQ} | sed 's/.*[[:space:]]//')
	local NODE_FIRST=$(echo ${NODES_SEQ} | awk '{print $1}')
	local CURR_TYPE=$(dbus get ssconf_basic_type_${CURR_NODE})
	if [ -z "${CURR_TYPE}" ];then
		# 有节点，选择了节点，但是节点是空的，此时选择最后一个节点作为默认节点
		echo_date "检测到当前节点为空，调整默认节点为节点列表内的第一个节点!"
		dbus set ssconf_basic_node=${NODE_FIRST}
		ssconf_basic_node=${NODE_FIRST}
		sync
	fi
}

check_device(){
	if [ ! -d "/data" ];then
		return "1"
	fi
	
	mkdir -p $1/rw_test 2>/dev/null
	sync
	if [ -d "$1/rw_test" ]; then
		echo "rwTest=OK" >"$1/rw_test/rw_test.txt"
		sync
		if [ -f "$1/rw_test/rw_test.txt" ]; then
			. "$1/rw_test/rw_test.txt"
			if [ "$rwTest" = "OK" ]; then
				rm -rf "$1/rw_test"
				return "0"
			else
				#echo_date "发生错误！你选择的磁盘目录：${1}没有通过文件读取测试！"
				return "1"
			fi
		else
			#echo_date "发生错误！你选择的磁盘目录：${1}没有通过文件写入测试！"
			return "1"
		fi
	else
		#echo_date "发生错误！你选择的磁盘目录：${1}没有通过文件夹写入测试！"
		return "1"
	fi
}

mount_available_kb() {
	# BusyBox df can wrap a long device name. Available is three fields from the end.
	df -k | awk -v target="$1" '$NF == target {print $(NF - 2); exit}'
}

get_ubi_leb_size() {
	local target="$1"
	local dev="" ubi_name="" vol_name="" d="" leb=""
	dev=$(mount 2>/dev/null | awk -v t="${target}" '$3 == t {print $1; exit}')
	case "${dev}" in
		/dev/ubi[0-9]*_[0-9]*)
			ubi_name="${dev#/dev/}"
			leb=$(cat "/sys/class/ubi/${ubi_name}/usable_eb_size" 2>/dev/null)
			;;
		ubi[0-9]*:*)
			ubi_name="${dev%%:*}"
			vol_name="${dev#*:}"
			for d in "/sys/class/ubi/${ubi_name}/${ubi_name}_"*; do
				[ -d "${d}" ] || continue
				if [ "$(cat "${d}/name" 2>/dev/null)" = "${vol_name}" ]; then
					leb=$(cat "${d}/usable_eb_size" 2>/dev/null)
					break
				fi
			done
			;;
		ubi:*)
			vol_name="${dev#ubi:}"
			for d in /sys/class/ubi/ubi[0-9]*_*; do
				[ -d "${d}" ] || continue
				if [ "$(cat "${d}/name" 2>/dev/null)" = "${vol_name}" ]; then
					leb=$(cat "${d}/usable_eb_size" 2>/dev/null)
					break
				fi
			done
			;;
	esac
	case "${leb}" in
		''|*[!0-9]*) leb=126976 ;;
	esac
	[ "${leb}" -le 4144 ] && leb=126976
	printf '%s\n' "${leb}"
}

fs_bytes_to_kb() {
	local fs_type="$1"
	local bytes="${2:-0}"
	local leb="${3:-126976}"
	awk -v fs="${fs_type}" -v b="${bytes}" -v leb="${leb}" 'BEGIN {
		if (b <= 0) { print 0; exit }
		if (fs == "ubifs" && leb > 4144) {
			nodes = int(leb / 4144)
			b = b * (nodes * 4096.0 / leb)
		}
		printf "%d\n", int((b + 1023.999) / 1024)
	}'
}

file_size_bytes() {
	local f="$1"
	[ -f "${f}" ] && [ ! -L "${f}" ] || { printf '0\n'; return 1; }
	ls -ln "${f}" 2>/dev/null | awk '{print $5 + 0; exit}'
}

measure_single_file_fs_bytes() {
	local fs_type="$1"
	local f="$2"
	local raw_b=0 gz_b=0
	[ -f "${f}" ] && [ ! -L "${f}" ] || { printf '0\n'; return 0; }
	raw_b=$(file_size_bytes "${f}")
	[ "${raw_b}" -gt 0 ] || { printf '0\n'; return 0; }
	case "${fs_type}" in
		ext2|ext3|ext4)
			awk -v r="${raw_b}" 'BEGIN { printf "%d\n", int((r + 4095) / 4096) * 4096 }'
			;;
		jffs2)
			gz_b=$(gzip -c "${f}" 2>/dev/null | wc -c | awk '{print $1 + 0}')
			[ "${gz_b}" -gt 0 ] || gz_b="${raw_b}"
			awk -v r="${raw_b}" -v g="${gz_b}" 'BEGIN {
				pages = int((r + 4095) / 4096)
				cap = r + pages * 68 + 128
				est = int(g * 1.06) + pages * 40 + 128
				printf "%d\n", (est < cap ? est : cap)
			}'
			;;
		ubifs)
			gz_b=$(gzip -c "${f}" 2>/dev/null | wc -c | awk '{print $1 + 0}')
			[ "${gz_b}" -gt 0 ] || gz_b="${raw_b}"
			awk -v r="${raw_b}" -v g="${gz_b}" 'BEGIN {
				pages = int((r + 4095) / 4096)
				cap = r + pages * 48 + 240
				est = int(g * 1.16) + pages * 32 + 240
				printf "%d\n", (est < cap ? est : cap)
			}'
			;;
		*)
			awk -v r="${raw_b}" 'BEGIN { printf "%d\n", int((r + 4095) / 4096) * 4096 }'
			;;
	esac
}

manifest_fs_col() {
	case "$1" in
		ext2|ext3|ext4) printf '5\n' ;;
		jffs2) printf '6\n' ;;
		ubifs) printf '7\n' ;;
		*) printf '5\n' ;;
	esac
}

lookup_receipt_entry() {
	# Prints "raw_bytes fs_b" if receipt matches mount + full_path and fs_type
	local receipt="$1"
	local mnt="$2"
	local fpath="$3"
	local cur_fs="$4"
	[ -f "${receipt}" ] || return 1
	awk -F '\t' -v m="${mnt}" -v p="${fpath}" -v cfs="${cur_fs}" '
		/^# fs:/ {
			if (index($0, m "=" cfs) > 0) fs_ok = 1
			next
		}
		/^#/ || NF < 4 { next }
		$1 == m && $2 == p {
			if (fs_ok) { print $3, $4; found = 1; exit }
		}
		END { exit(found ? 0 : 1) }
	' "${receipt}" 2>/dev/null
}

lookup_old_file_fs_bytes() {
	local receipt="$1"
	local mnt="$2"
	local fpath="$3"
	local fs_type="$4"
	local cur_b=0 rec_line="" rec_raw="" rec_fsb=""
	[ -f "${fpath}" ] && [ ! -L "${fpath}" ] || { printf '0\n'; return 0; }
	cur_b=$(file_size_bytes "${fpath}")
	if [ -f "${receipt}" ]; then
		rec_line=$(lookup_receipt_entry "${receipt}" "${mnt}" "${fpath}" "${fs_type}" 2>/dev/null) || rec_line=""
		if [ -n "${rec_line}" ]; then
			rec_raw=${rec_line%% *}
			rec_fsb=${rec_line#* }
			if [ "${cur_b}" = "${rec_raw}" ] && [ -n "${rec_fsb}" ]; then
				printf '%s\n' "${rec_fsb}"
				return 0
			fi
		fi
	fi
	# File replaced/modified by user (e.g., custom upstream xray) or no receipt yet: measure this single file.
	measure_single_file_fs_bytes "${fs_type}" "${fpath}"
}

manifest_file_mode() {
	local dst_rel="$1"
	case "${dst_rel}" in
		bin/*|scripts/*|ss/ssconfig.sh|ss/websocket|ss/rules/dnsmasq.postconf|ss/postscripts/*|ss/*.sh|ss/*/*.sh)
			printf '755\n'
			;;
		*)
			printf '644\n'
			;;
	esac
}

plan_manifest_install() {
	local pkg_dir="$1"
	local jq_source="$2"
	local has_curl_proxy="$3"
	local has_sys_entropy="$4"
	local has_socat="$5"
	local jffs_fs="$6"
	local jffs_leb="$7"
	local data_fs="$8"
	local data_leb="$9"
	shift 9
	local data_avail_kb="$1"
	local data_writable="$2"
	local plan_dir="$3"

	local manifest="${pkg_dir}/.size_manifest"
	local receipt="/koolshare/ss/.installed_sizes"
	local jcol="" dcol=""
	local rel dst raw_b md5 ext4_b jffs2_b ubifs_b j_b d_b
	local bin_name fpath target_mnt target_path cur_b cur_target
	local kept_data_bins=" " planned_data_bins=" "
	local data_free_b=0 data_write_b=0 sim_data_kb=0
	local jffs_free_b=0 jffs_write_b=0 max_jffs_single_b=0
	local total_cnt=0 keep_cnt=0 write_cnt=0 obs_cnt=0
	local line="" cur_md5="" ob="" action="" d_kb=0

	[ -f "${manifest}" ] || return 1
	rm -rf "${plan_dir}" && mkdir -p "${plan_dir}" || return 1
	: > "${plan_dir}/candidates.tsv"
	: > "${plan_dir}/md5_targets.list"
	: > "${plan_dir}/md5_actual.tsv"
	: > "${plan_dir}/plan_actions.tsv"
	: > "${plan_dir}/obsolete_jffs.list"
	: > "${plan_dir}/obsolete_data.list"
	: > "${plan_dir}/planned_jffs_paths.set"
	: > "${plan_dir}/planned_data_paths.set"

	jcol=$(manifest_fs_col "${jffs_fs}")
	dcol=$(manifest_fs_col "${data_fs}")

	# 1. Filter manifest entries by hardware/system skip rules and pick fs byte columns.
	awk -F '\t' -v jc="${jcol}" -v dc="${dcol}" \
		-v skip_jq="$( [ "${jq_source}" = "/usr/bin/jq" ] && echo 1 || echo 0 )" \
		-v skip_curl="${has_curl_proxy}" \
		-v skip_haveged="${has_sys_entropy}" \
		-v skip_uredir="${has_socat}" '
		/^#/ || NF < 7 { next }
		{
			rel = $1; dst = $2
			if (skip_jq == 1 && rel == "bin/jq") next
			if (skip_curl == 1 && rel == "bin/curl-fancyss") next
			if (skip_haveged == 1 && rel == "bin/haveged") next
			if (skip_uredir == 1 && rel == "bin/uredir") next
			print rel "\t" dst "\t" $3 "\t" $4 "\t" $(jc) "\t" $(dc)
		}
	' "${manifest}" > "${plan_dir}/candidates.tsv"

	# 2. Batch-stat all candidate paths in ONE ls -ln + awk pass, then ONE batched md5sum!
	awk -F '\t' '{
		print "/koolshare/" $2
		if (substr($1, 1, 4) == "bin/") print "/data/" substr($1, 5)
	}' "${plan_dir}/candidates.tsv" > "${plan_dir}/stat_paths.list"
	if [ -s "${plan_dir}/stat_paths.list" ]; then
		xargs ls -ln < "${plan_dir}/stat_paths.list" 2>/dev/null \
			| awk '/^-/ { sz=$5+0; p=$9; for(i=10;i<=NF;i++) p=p" "$i; print p "\t" sz }' \
			> "${plan_dir}/actual_sizes.tsv"
	else
		: > "${plan_dir}/actual_sizes.tsv"
	fi
	awk -F '\t' '
		NR==FNR { sz[$1] = $2; next }
		{
			p = "/koolshare/" $2
			if ((p in sz) && sz[p] == $3) print p
			if (substr($1, 1, 4) == "bin/") {
				dp = "/data/" substr($1, 5)
				if ((dp in sz) && sz[dp] == $3) print dp
			}
		}
	' "${plan_dir}/actual_sizes.tsv" "${plan_dir}/candidates.tsv" > "${plan_dir}/md5_targets.list"

	if [ -s "${plan_dir}/md5_targets.list" ]; then
		xargs md5sum < "${plan_dir}/md5_targets.list" 2>/dev/null | awk '{m=$1; $1=""; sub(/^[ \t]+/, ""); print $0 "\t" m}' > "${plan_dir}/md5_actual.tsv"
	fi

	# 3. Decide /data offload plan (keeping unchanged /data binaries in place!).
	if [ "${data_writable}" = "1" ] && [ -n "${data_avail_kb}" ] && [ -d /data ]; then
		# First mark already-offloaded binaries that are UNCHANGED (0 delta!).
		for bin_name in ${FSS_DATA_OFFLOAD_BINS}; do
			line=$(awk -F '\t' -v r="bin/${bin_name}" '$1 == r {print; exit}' "${plan_dir}/candidates.tsv")
			[ -n "${line}" ] || continue
			md5=$(printf '%s' "${line}" | awk -F '\t' '{print $4}')
			if [ -f "/data/${bin_name}" ] && [ ! -L "/data/${bin_name}" ]; then
				cur_md5=$(awk -F '\t' -v p="/data/${bin_name}" '$1 == p {print $2; exit}' "${plan_dir}/md5_actual.tsv")
				if [ -n "${cur_md5}" ] && [ "${cur_md5}" = "${md5}" ]; then
					kept_data_bins="${kept_data_bins}${bin_name} "
					planned_data_bins="${planned_data_bins}${bin_name} "
				fi
			fi
		done

		# Calculate reclaimable space on /data from old binaries that are NOT kept unchanged.
		for bin_name in ${FSS_DATA_CLEANUP_BINS}; do
			case "${kept_data_bins}" in
				*" ${bin_name} "*) continue ;;
			esac
			if [ -f "/data/${bin_name}" ] && [ ! -L "/data/${bin_name}" ]; then
				ob=$(lookup_old_file_fs_bytes "${receipt}" "data" "/data/${bin_name}" "${data_fs}")
				data_free_b=$(awk -v a="${data_free_b}" -v b="${ob}" 'BEGIN { printf "%.0f\n", a + b }')
			fi
		done
		sim_data_kb=$((data_avail_kb + $(fs_bytes_to_kb "${data_fs}" "${data_free_b}" "${data_leb}")))

		# Now greedily place changed/new offload candidates onto /data using /data's real FS bytes!
		for bin_name in ${FSS_DATA_OFFLOAD_BINS}; do
			case "${kept_data_bins}" in
				*" ${bin_name} "*) continue ;;
			esac
			line=$(awk -F '\t' -v r="bin/${bin_name}" '$1 == r {print; exit}' "${plan_dir}/candidates.tsv")
			[ -n "${line}" ] || continue
			d_b=$(printf '%s' "${line}" | awk -F '\t' '{print $6}')
			d_kb=$(fs_bytes_to_kb "${data_fs}" "${d_b}" "${data_leb}")
			if [ "${d_kb}" -gt 0 ] && [ "${d_kb}" -lt "$((sim_data_kb - 256))" ]; then
				planned_data_bins="${planned_data_bins}${bin_name} "
				sim_data_kb=$((sim_data_kb - d_kb))
				data_write_b=$(awk -v a="${data_write_b}" -v b="${d_b}" 'BEGIN { printf "%.0f\n", a + b }')
			fi
		done
	fi

	# 4. Classify EVERY candidate entry in ONE single awk pass (0 per-file forks!).
	: > "${plan_dir}/replaced_jffs.list"
	awk -F '\t' \
		-v kept_d="${kept_data_bins}" \
		-v plan_d="${planned_data_bins}" \
		-v out_act="${plan_dir}/plan_actions.tsv" \
		-v out_pj="${plan_dir}/planned_jffs_paths.set" \
		-v out_pd="${plan_dir}/planned_data_paths.set" \
		-v out_oj="${plan_dir}/obsolete_jffs.list" \
		-v out_rj="${plan_dir}/replaced_jffs.list" '
		FILENAME == ARGV[1] { sz[$1] = $2; next }
		FILENAME == ARGV[2] { md[$1] = $2; next }
		{
			rel = $1; dst = $2; raw_b = $3; want_md5 = $4; j_b = $5 + 0; d_b = $6 + 0
			total_cnt++
			target_mnt = "jffs"; target_path = "/koolshare/" dst; target_fs_b = j_b
			if (substr(rel, 1, 4) == "bin/") {
				bn = substr(rel, 5)
				if (index(plan_d, " " bn " ") > 0) {
					target_mnt = "data"; target_path = "/data/" bn; target_fs_b = d_b
				}
			}
			if (target_mnt == "data") {
				print target_path >> out_pd
				if (index(kept_d, " " bn " ") > 0) {
					action = "KEEP"; keep_cnt++
				} else {
					action = "WRITE"; write_cnt++
				}
				if (("/koolshare/" dst) in sz) {
					print "/koolshare/" dst >> out_oj
				}
			} else {
				print target_path >> out_pj
				if ((target_path in sz) && (target_path in md) && md[target_path] == want_md5) {
					action = "KEEP"; keep_cnt++
				} else {
					action = "WRITE"; write_cnt++
					jffs_write_b += j_b
					if (j_b > max_jffs_single_b) max_jffs_single_b = j_b
					if (target_path in sz) {
						print target_path >> out_rj
					}
				}
			}
			printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.0f\n", target_mnt, action, rel, dst, target_path, raw_b, want_md5, target_fs_b >> out_act
		}
		END {
			printf "total_cnt=%d\nkeep_cnt=%d\nwrite_cnt=%d\njffs_write_b=%.0f\nmax_jffs_single_b=%.0f\n", total_cnt+0, keep_cnt+0, write_cnt+0, jffs_write_b+0, max_jffs_single_b+0
		}
	' "${plan_dir}/actual_sizes.tsv" "${plan_dir}/md5_actual.tsv" "${plan_dir}/candidates.tsv" > "${plan_dir}/step4.env"
	. "${plan_dir}/step4.env"

	# Measure reclaimable bytes ONLY for the small subset of replaced files on /jffs
	if [ -s "${plan_dir}/replaced_jffs.list" ]; then
		while IFS= read -r fpath; do
			[ -n "${fpath}" ] || continue
			ob=$(lookup_old_file_fs_bytes "${receipt}" "jffs" "${fpath}" "${jffs_fs}")
			jffs_free_b=$(awk -v a="${jffs_free_b}" -v b="${ob}" 'BEGIN { printf "%.0f\n", a + b }')
		done < "${plan_dir}/replaced_jffs.list"
	fi

	# 5. Collect obsolete files on /jffs and /data (dropped from previous install or legacy versions).
	if [ -f "${receipt}" ]; then
		awk -F '\t' '
			NR==FNR { keep[$0]=1; next }
			/^#/ || NF < 4 { next }
			$1 == "jffs" && !($2 in keep) {
				if ($2 == "/koolshare/bin/sponge" || $2 == "/koolshare/bin/isutf8") next
				print $2
			}
		' "${plan_dir}/planned_jffs_paths.set" "${receipt}" >> "${plan_dir}/obsolete_jffs.list"
		awk -F '\t' '
			NR==FNR { keep[$0]=1; next }
			/^#/ || NF < 4 { next }
			$1 == "data" && !($2 in keep) { print $2 }
		' "${plan_dir}/planned_data_paths.set" "${receipt}" >> "${plan_dir}/obsolete_data.list"
	fi

	# Also catch legacy/dropped binaries & scripts when upgrading from <= 3.6.5 (without .installed_sizes) or full->lite.
	for fpath in \
		/koolshare/webs/Module_shadowsocks.asp \
		/koolshare/ss/rules/shunt /koolshare/ss/rules/gfwlist.gz /koolshare/ss/rules/chnlist.gz \
		/koolshare/ss/rules/adslist.gz /koolshare/ss/rules/chnroute.txt /koolshare/ss/rules/chnroute6.txt \
		/koolshare/ss/rules/apple_china.txt /koolshare/ss/rules/google_china.txt \
		/koolshare/ss/rules/cdn_test.txt /koolshare/ss/rules/udplist.txt \
		/koolshare/ss/rules/rotlist.txt /koolshare/ss/rules/white_list.txt \
		/koolshare/ss/rules/black_list.txt /koolshare/ss/rules/block_list.txt \
		/koolshare/ss/rules/rules.json.js \
		/koolshare/ss/rules_ng2/site /koolshare/ss/rules_ng2/ip /koolshare/ss/rules_ng2/README.md \
		/koolshare/ss/rules_ng2/dat/README.md \
		/koolshare/bin/rss-redir /koolshare/bin/rss-tunnel /koolshare/bin/rss-local \
		/koolshare/bin/obfs-local /koolshare/bin/dns2socks /koolshare/bin/kcptun \
		/koolshare/bin/chinadns-ng /koolshare/bin/xray /koolshare/bin/curl-fancyss \
		/koolshare/bin/hysteria2 /koolshare/bin/haveged /koolshare/bin/naive \
		/koolshare/bin/anytls-zig /koolshare/bin/ipt2socks /koolshare/bin/dnsclient \
		/koolshare/bin/smartdns /koolshare/bin/dig /koolshare/bin/speederv1 \
		/koolshare/bin/speederv2 /koolshare/bin/udp2raw /koolshare/bin/tuic-client \
		/koolshare/bin/v2ray /koolshare/bin/uredir /koolshare/bin/dns-ecs-forcer \
		/koolshare/bin/dns2tcp /koolshare/bin/sslocal /koolshare/bin/httping \
		/koolshare/bin/v2ray-plugin /koolshare/bin/trojan /koolshare/bin/haproxy \
		/koolshare/bin/dohclient /koolshare/bin/dohclient-cache /koolshare/bin/v2ctl \
		/koolshare/bin/dnsmasq /koolshare/bin/Pcap_DNSProxy /koolshare/bin/cdns \
		/koolshare/bin/chinadns /koolshare/bin/chinadns1 /koolshare/bin/https_dns_proxy \
		/koolshare/bin/pdu /koolshare/bin/koolgame /koolshare/bin/dnscrypt-proxy \
		/koolshare/bin/resolveip /koolshare/bin/ss-redir /koolshare/bin/ss-tunnel \
		/koolshare/bin/ss-local /koolshare/bin/client_linux_arm* \
		/koolshare/res/all.png /koolshare/res/gfw.png /koolshare/res/chn.png \
		/koolshare/res/game.png /koolshare/res/shadowsocks.css /koolshare/res/arrow-up.gif \
		/koolshare/res/arrow-down.gif /koolshare/res/arrow-top.gif \
		/koolshare/res/accountadd.png /koolshare/res/accountdelete.png /koolshare/res/accountedit.png \
		/koolshare/res/edit.png /koolshare/res/qrcode.png /koolshare/res/speed.png /koolshare/res/speed_blue.png \
		/koolshare/res/ss-menu.js /koolshare/res/ss-xdrive.js /koolshare/res/fancyss.css \
		/koolshare/res/tablednd.js /koolshare/res/qrcode.js /koolshare/res/layer.js \
		/koolshare/scripts/ss_iptables.sh /koolshare/scripts/ss_node_cache.sh \
		/koolshare/scripts/ss_node_shunt.sh /koolshare/scripts/ss_status_ws.sh \
		/koolshare/ss/ss_shunt_trial.sh /koolshare/ss/ss_shunt_cold.sh \
		/koolshare/ss/ss_shunt_launch.sh /koolshare/ss/ss_shunt_chinadns.sh \
		/koolshare/ss/ss_shunt_smartdns.sh /koolshare/ss/ss_shunt_slots.sh \
		/koolshare/ss/ss_shunt_tcp4.sh /koolshare/ss/ss_shunt_udp4.sh \
		/koolshare/ss/ss_shunt_tiers.sh /koolshare/ss/ss_shunt_txn_lab.sh \
		/koolshare/ss/ss_shunt_ondemand.sh
	do
		[ -e "${fpath}" ] || [ -L "${fpath}" ] || continue
		case "${fpath}" in
			/koolshare/bin/sponge|/koolshare/bin/isutf8|/koolshare/bin/jq|/koolshare/bin/rss-tunnel|/koolshare/ss/postscripts/P*)
				continue
				;;
			/koolshare/bin/curl-fancyss)
				[ "${has_curl_proxy}" = "1" ] && [ -L "${fpath}" ] && continue
				;;
		esac
		printf '%s\n' "${fpath}"
	done | awk -v out_oj="${plan_dir}/obsolete_jffs.list" '
		NR==FNR { keep[$0]=1; next }
		!($0 in keep) { print $0 }
	' "${plan_dir}/planned_jffs_paths.set" - | while IFS= read -r fpath; do
		if [ -L "${fpath}" ]; then
			cur_target=$(readlink "${fpath}" 2>/dev/null || true)
			if [ -n "${cur_target}" ] && grep -qxF "${cur_target}" "${plan_dir}/planned_data_paths.set" 2>/dev/null; then
				continue
			fi
		fi
		printf '%s\n' "${fpath}" >> "${plan_dir}/obsolete_jffs.list"
	done
	# If system jq or system curl is selected, any old regular file on /koolshare/bin/jq or curl-fancyss is reclaimable!
	[ "${jq_source}" = "/usr/bin/jq" ] && [ -f "/koolshare/bin/jq" ] && [ ! -L "/koolshare/bin/jq" ] && printf '/koolshare/bin/jq\n' >> "${plan_dir}/obsolete_jffs.list"
	[ "${has_curl_proxy}" = "1" ] && [ -f "/koolshare/bin/curl-fancyss" ] && [ ! -L "/koolshare/bin/curl-fancyss" ] && printf '/koolshare/bin/curl-fancyss\n' >> "${plan_dir}/obsolete_jffs.list"

	# Deduplicate obsolete_jffs.list and sum reclaimable bytes
	if [ -s "${plan_dir}/obsolete_jffs.list" ]; then
		sort -u "${plan_dir}/obsolete_jffs.list" > "${plan_dir}/obsolete_jffs.list.u"
		mv -f "${plan_dir}/obsolete_jffs.list.u" "${plan_dir}/obsolete_jffs.list"
		while IFS= read -r fpath; do
			[ -n "${fpath}" ] || continue
			obs_cnt=$((obs_cnt + 1))
			if [ -f "${fpath}" ] && [ ! -L "${fpath}" ]; then
				ob=$(lookup_old_file_fs_bytes "${receipt}" "jffs" "${fpath}" "${jffs_fs}")
				jffs_free_b=$(awk -v a="${jffs_free_b}" -v b="${ob}" 'BEGIN { printf "%.0f\n", a + b }')
			elif [ -d "${fpath}" ] && [ ! -L "${fpath}" ]; then
				ob=$(measure_paths_kb "${jffs_fs}" "${fpath}")
				jffs_free_b=$(awk -v a="${jffs_free_b}" -v b="${ob}" 'BEGIN { printf "%.0f\n", a + b * 1024 }')
			fi
		done < "${plan_dir}/obsolete_jffs.list"
	fi

	# Collect obsolete /data files (any file in FSS_DATA_CLEANUP_BINS not in planned_data_paths.set)
	if [ -d /data ]; then
		for bin_name in ${FSS_DATA_CLEANUP_BINS}; do
			fpath="/data/${bin_name}"
			[ -e "${fpath}" ] || continue
			if ! grep -qxF "${fpath}" "${plan_dir}/planned_data_paths.set" 2>/dev/null; then
				printf '%s\n' "${fpath}" >> "${plan_dir}/obsolete_data.list"
			fi
		done
	fi
	if [ -s "${plan_dir}/obsolete_data.list" ]; then
		sort -u "${plan_dir}/obsolete_data.list" > "${plan_dir}/obsolete_data.list.u"
		mv -f "${plan_dir}/obsolete_data.list.u" "${plan_dir}/obsolete_data.list"
	fi

	local jffs_write_kb jffs_free_kb jffs_net_kb jffs_max_single_kb data_write_kb data_free_kb data_net_kb
	jffs_write_kb=$(fs_bytes_to_kb "${jffs_fs}" "${jffs_write_b}" "${jffs_leb}")
	jffs_free_kb=$(fs_bytes_to_kb "${jffs_fs}" "${jffs_free_b}" "${jffs_leb}")
	jffs_net_kb=$((jffs_write_kb - jffs_free_kb))
	jffs_max_single_kb=$(fs_bytes_to_kb "${jffs_fs}" "${max_jffs_single_b}" "${jffs_leb}")
	data_write_kb=$(fs_bytes_to_kb "${data_fs}" "${data_write_b}" "${data_leb}")
	data_free_kb=$(fs_bytes_to_kb "${data_fs}" "${data_free_b}" "${data_leb}")
	data_net_kb=$((data_write_kb - data_free_kb))

	cat > "${plan_dir}/plan_summary.env" <<-EOF
		PLAN_TOTAL_COUNT=${total_cnt}
		PLAN_KEEP_COUNT=${keep_cnt}
		PLAN_WRITE_COUNT=${write_cnt}
		PLAN_OBSOLETE_COUNT=${obs_cnt}
		PLAN_JFFS_WRITE_KB=${jffs_write_kb}
		PLAN_JFFS_FREE_KB=${jffs_free_kb}
		PLAN_JFFS_NET_KB=${jffs_net_kb}
		PLAN_JFFS_MAX_SINGLE_KB=${jffs_max_single_kb}
		PLAN_DATA_WRITE_KB=${data_write_kb}
		PLAN_DATA_FREE_KB=${data_free_kb}
		PLAN_DATA_NET_KB=${data_net_kb}
	EOF
	return 0
}

verify_manifest_candidates() {
	local pkg_dir="$1" actions_file="$2"
	local _m_mnt="" _m_act="" _m_rel="" _m_dst="" _m_tpath="" _m_rawb="" _m_md5="" _m_fsb=""
	local _src="" _sz="" _sum=""
	[ -r "${actions_file}" ] || return 1
	while IFS="$(printf '\t')" read -r _m_mnt _m_act _m_rel _m_dst _m_tpath _m_rawb _m_md5 _m_fsb; do
		[ -n "${_m_rel}" ] || continue
		[ "${_m_act}" = "WRITE" ] || continue
		_src="${pkg_dir}/${_m_rel}"
		if [ ! -f "${_src}" ]; then
			echo_date "安装包候选文件缺失：${_m_rel}，保留现有文件并退出安装！"
			return 1
		fi
		_sz=$(wc -c < "${_src}" 2>/dev/null | awk '{print $1}')
		if [ -n "${_m_rawb}" ] && [ "${_sz}" != "${_m_rawb}" ]; then
			echo_date "安装包候选文件长度异常：${_m_rel}（实际 ${_sz:-0}，期望 ${_m_rawb}），保留现有文件并退出安装！"
			return 1
		fi
		if [ -n "${_m_md5}" ]; then
			_sum=$(md5_file "${_src}" 2>/dev/null || true)
			if [ "${_sum}" != "${_m_md5}" ]; then
				echo_date "安装包候选文件摘要不符：${_m_rel}，保留现有文件并退出安装！"
				return 1
			fi
		fi
	done < "${actions_file}"
	return 0
}

atomic_install_file() {
	local src="$1"
	local dst="$2"
	local mode="$3"
	local file_kb="$4"
	local mnt_point="$5"
	local ram_tmp="${6:-/tmp}"
	local dst_dir="${dst%/*}"
	local dst_base="${dst##*/}"
	local tmp_dst="${dst_dir}/.${dst_base}.fssnew.$$"
	local ram_bak="${ram_tmp}/.${dst_base}.fssbak.$$"
	local cur_avail="" old_bytes="" old_kb="" ram_avail="" bak_bytes="" deleted_old=0

	if [ ! -f "${src}" ] || [ ! -r "${src}" ]; then
		return 1
	fi
	mkdir -p "${dst_dir}" || return 1

	# For symlinks (e.g. pointing to /data), stage first and let rename() replace atomically
	# so a copy failure never drops the existing symlink.
	if [ ! -L "${dst}" ] && [ -f "${dst}" ]; then
		cur_avail=$(mount_available_kb "${mnt_point}")
		# Adaptive fallback for tight flash (e.g. 26MB /jffs replacing 6MB xray):
		# back up old file to RAM (/tmp) before freeing flash so copy/rename failure restores it.
		if [ -n "${cur_avail}" ] && [ "${cur_avail}" -le "$((file_kb + 1024))" ]; then
			old_bytes=$(wc -c < "${dst}" 2>/dev/null | awk '{print $1}')
			[ -n "${old_bytes}" ] || old_bytes=0
			old_kb=$(((old_bytes + 1023) / 1024))
			ram_avail=$(mount_available_kb "${ram_tmp}")
			if [ -z "${ram_avail}" ] || [ "${ram_avail}" -lt "$((old_kb + 512))" ]; then
				return 1
			fi
			if ! cp -p "${dst}" "${ram_bak}" 2>/dev/null; then
				rm -f "${ram_bak}" >/dev/null 2>&1 || true
				return 1
			fi
			bak_bytes=$(wc -c < "${ram_bak}" 2>/dev/null | awk '{print $1}')
			if [ "${bak_bytes}" != "${old_bytes}" ]; then
				rm -f "${ram_bak}" >/dev/null 2>&1 || true
				return 1
			fi
			rm -f "${dst}" >/dev/null 2>&1 || true
			sync
			deleted_old=1
		fi
	fi

	if cp -f "${src}" "${tmp_dst}" 2>/dev/null; then
		chmod "${mode}" "${tmp_dst}" >/dev/null 2>&1 || true
		if mv -f "${tmp_dst}" "${dst}" 2>/dev/null; then
			[ "${deleted_old}" = "1" ] && rm -f "${ram_bak}" >/dev/null 2>&1 || true
			return 0
		fi
	fi
	rm -f "${tmp_dst}" >/dev/null 2>&1 || true
	if [ "${deleted_old}" = "1" ] && [ -f "${ram_bak}" ]; then
		cp -p "${ram_bak}" "${dst}" >/dev/null 2>&1 && sync || true
		rm -f "${ram_bak}" >/dev/null 2>&1 || true
	fi
	return 1
}

measure_paths_kb() {
	local fs_type="$1"
	shift
	local kb="" bytes=""
	[ "$#" -gt 0 ] || { printf '0\n'; return 0; }
	case "${fs_type}" in
		ext2|ext3|ext4)
			kb=$(du -sk "$@" 2>/dev/null | awk '{sum += $1} END {print sum + 0}')
			;;
		*)
			bytes=$(tar -czf - "$@" 2>/dev/null | wc -c | awk '{print $1 + 0}')
			[ -n "${bytes}" ] || bytes=0
			kb=$(((bytes + 1023) / 1024))
			;;
	esac
	printf '%s\n' "${kb:-0}"
}

estimate_reclaimable_jffs_kb() {
	local fs_type="$1"
	local path="" name=""
	set --
	[ -d /koolshare/ss ] && [ ! -L /koolshare/ss ] && set -- "$@" /koolshare/ss
	for path in /koolshare/webs/Module_shadowsocks.asp; do
		[ -e "${path}" ] && [ ! -L "${path}" ] || continue
		set -- "$@" "${path}"
	done
	for name in \
		rss-redir rss-tunnel rss-local obfs-local dns2socks kcptun \
		chinadns-ng xray curl-fancyss hysteria2 haveged naive anytls-zig \
		ipt2socks dnsclient smartdns dig speederv1 speederv2 udp2raw \
		tuic-client v2ray uredir dns-ecs-forcer dns2tcp sslocal httping \
		v2ray-plugin trojan haproxy dohclient dohclient-cache v2ctl \
		dnsmasq Pcap_DNSProxy cdns chinadns chinadns1 https_dns_proxy \
		pdu koolgame dnscrypt-proxy resolveip ss-redir ss-tunnel ss-local \
		geotool xapi-tool sub-tool node-tool status-tool statusctl \
		webtest-tool webtestctl websocketd timeout-zig proc-tool jq
	do
		path="/koolshare/bin/${name}"
		[ -e "${path}" ] && [ ! -L "${path}" ] && set -- "$@" "${path}"
	done
	for name in \
		icon-shadowsocks.png arrow-down.gif arrow-up.gif arrow-top.gif \
		ss-menu.js ss-admin.js ss-xdrive.js qrcode.js tablednd.js \
		shadowsocks.css fancyss.css flag-emoji.css all.png gfw.png chn.png game.png \
		accountadd.png accountdelete.png accountedit.png edit.png \
		qrcode.png speed.png speed_blue.png dns_servers.json.js \
		shunt_manifest.json.js
	do
		path="/koolshare/res/${name}"
		[ -e "${path}" ] && [ ! -L "${path}" ] && set -- "$@" "${path}"
	done
	measure_paths_kb "${fs_type}" "$@"
}

FSS_DATA_OFFLOAD_BINS="xray naive smartdns tuic-client curl-fancyss chinadns-ng rss-local jq anytls-zig node-tool"
FSS_DATA_CLEANUP_BINS="${FSS_DATA_OFFLOAD_BINS} rss-redir v2ray hysteria2 sslocal rss-tunnel ss-local ss-redir ss-tunnel"

system_has_entropy_daemon() {
	[ -x /usr/sbin/haveged ] || [ -x /usr/bin/haveged ] || [ -x /sbin/haveged ] && return 0
	[ -x /usr/sbin/jitterentropy-rngd ] || [ -x /usr/bin/jitterentropy-rngd ] || [ -x /sbin/jitterentropy-rngd ] && return 0
	[ -n "$(pidof jitterentropy-rngd 2>/dev/null)" ] && return 0
	local kver="" maj=0 min=0
	kver=$(uname -r 2>/dev/null)
	maj=$(printf '%s' "${kver}" | awk -F. '{print $1 + 0}')
	min=$(printf '%s' "${kver}" | awk -F. '{print $2 + 0}')
	if [ "${maj}" -gt 4 ] || { [ "${maj}" -eq 4 ] && [ "${min}" -ge 19 ]; }; then
		return 0
	fi
	return 1
}

estimate_reclaimable_data_kb() {
	local fs_type="$1"
	local path="" name=""
	[ -d /data ] || { printf '0\n'; return 0; }
	set --
	for name in ${FSS_DATA_CLEANUP_BINS}
	do
		path="/data/${name}"
		[ -e "${path}" ] && [ ! -L "${path}" ] && set -- "$@" "${path}"
	done
	measure_paths_kb "${fs_type}" "$@"
}

estimate_candidate_jffs_need_kb() {
	local fs_type="$1"
	local pkg_dir="$2"
	local jq_source="$3"
	local has_curl_proxy="$4"
	local data_avail="$5"
	local has_sys_entropy="${6:-0}"
	local entry="" bin_name="" bin_size="" keep=1 moved_to_data=" "
	local need_kb=0 margin_kb=0
	set --
	for entry in "${pkg_dir}"/* "${pkg_dir}/.valid"; do
		[ -e "${entry}" ] || continue
		case "${entry##*/}" in
			bin) ;;
			*) set -- "$@" "${entry}" ;;
		esac
	done
	if [ -d "${pkg_dir}/bin" ]; then
		if [ -n "${data_avail}" ] && [ -d /data ]; then
			for bin_name in ${FSS_DATA_OFFLOAD_BINS}; do
				[ "${has_curl_proxy}" = 1 ] && [ "${bin_name}" = "curl-fancyss" ] && continue
				[ "${jq_source}" = "/usr/bin/jq" ] && [ "${bin_name}" = "jq" ] && continue
				[ "${has_sys_entropy}" = 1 ] && [ "${bin_name}" = "haveged" ] && continue
				entry="${pkg_dir}/bin/${bin_name}"
				[ -f "${entry}" ] || continue
				bin_size=$(du -sk "${entry}" 2>/dev/null | awk '{print $1 + 0}')
				if [ "${bin_size}" -gt 0 ] && [ "${bin_size}" -lt "$((data_avail - 256))" ]; then
					moved_to_data="${moved_to_data}${bin_name} "
					data_avail=$((data_avail - bin_size))
				fi
			done
		fi
		for entry in "${pkg_dir}"/bin/*; do
			[ -e "${entry}" ] || continue
			bin_name=${entry##*/}
			keep=1
			[ "${has_curl_proxy}" = 1 ] && [ "${bin_name}" = "curl-fancyss" ] && keep=0
			[ "${jq_source}" = "/usr/bin/jq" ] && [ "${bin_name}" = "jq" ] && keep=0
			[ "${has_sys_entropy}" = 1 ] && [ "${bin_name}" = "haveged" ] && keep=0
			case "${moved_to_data}" in
				*" ${bin_name} "*) keep=0 ;;
			esac
			[ "${keep}" = 1 ] && set -- "$@" "${entry}"
		done
	fi
	need_kb=$(measure_paths_kb "${fs_type}" "$@")
	margin_kb=$((need_kb / 10))
	[ "${margin_kb}" -lt "2048" ] && margin_kb=2048
	printf '%s\n' "$((need_kb + margin_kb))"
}

curl_pick_unused_loopback_port() {
	local p hex files="" f
	for f in /proc/net/tcp /proc/net/tcp6; do
		[ -r "$f" ] && files="${files} ${f}"
	done
	for p in 61999 62999 63999 64999 18997 9; do
		hex=$(printf ':%04X' "$p")
		if [ -z "${files}" ] || ! awk -v h="${hex}" 'FNR>1 && length($2)>=5 && substr($2, length($2)-4) == h { found=1; exit } END { exit !found }' ${files} 2>/dev/null; then
			printf '%s\n' "$p"
			return 0
		fi
	done
	printf '61999\n'
}

curl_bin_supports_socks5() {
	local bin="$1" ver="" port="" out="" rc=0
	CURL_PROBE_LAST_REASON=""
	[ -n "$bin" ] && [ -x "$bin" ] || { CURL_PROBE_LAST_REASON="not-exec"; return 1; }
	ver=$("$bin" -V 2>/dev/null) || { CURL_PROBE_LAST_REASON="version-fail"; return 1; }
	printf '%s\n' "$ver" | grep -Eq '^Protocols:.*[[:space:]]https([[:space:]]|$)' || { CURL_PROBE_LAST_REASON="no-https"; return 1; }
	port=$(curl_pick_unused_loopback_port)
	# Behavioral loopback probe (zero external traffic): confirm --socks5-hostname,
	# --noproxy '', --proto '=http,https' are accepted and curl actually targets the
	# SOCKS5 proxy (127.0.0.1:${port}) rather than bypassing directly to 127.0.0.2:2.
	out=$(http_proxy= https_proxy= all_proxy= HTTP_PROXY= HTTPS_PROXY= ALL_PROXY= no_proxy= NO_PROXY= \
		"$bin" -q -sS -v -4 --socks5-hostname "127.0.0.1:${port}" --noproxy '' \
		--proto '=http,https' --connect-timeout 1 --max-time 2 -I "https://127.0.0.2:2/" 2>&1) || rc=$?
	case "$rc" in
		7|28|52|56|97) ;;
		*) CURL_PROBE_LAST_REASON="rc=${rc},port=${port}"; return 1 ;;
	esac
	# Reject any curl that ignores --socks5-hostname and tries connecting directly to target 127.0.0.2.
	if printf '%s\n' "$out" | grep -Eq "Trying 127\.0\.0\.2([^0-9]|$)"; then
		CURL_PROBE_LAST_REASON="bypass-direct,rc=${rc},port=${port}"
		return 1
	fi
	if printf '%s\n' "$out" | grep -Eq "(Trying 127\.0\.0\.1(:${port})?([^0-9]|$)|connect to 127\.0\.0\.1 port ${port}([^0-9]|$)|Connected to 127\.0\.0\.1 .*port ${port}([^0-9]|$)|via 127\.0\.0\.1([^0-9]|$)|over proxy 127\.0\.0\.1([^0-9]|$))"; then
		return 0
	fi
	CURL_PROBE_LAST_REASON="no-proxy-trace,rc=${rc},port=${port}"
	return 1
}

cleanup_jffs_install_tmp(){
	local before=""
	local after=""
	local freed=""
	local target=""
	[ -d "/jffs" ] || return 0
	echo_date "清理JFFS根目录临时日志和旧安装包..."
	before=$(mount_available_kb /jffs)
	for target in \
		/jffs/syslog.log \
		/jffs/driver_log.log \
		/jffs/hostapd.log
	do
		[ -e "${target}" ] || continue
		[ -L "${target}" ] && {
			rm -f "${target}" >/dev/null 2>&1
			continue
		}
		[ -f "${target}" ] || continue
		: > "${target}" 2>/dev/null || rm -f "${target}" >/dev/null 2>&1
	done
	for target in \
		/jffs/uu.tar.gz \
		/jffs/uu.tar.gz.* \
		/jffs/syslog.log-[0-9]* \
		/jffs/driver_log.log-[0-9]* \
		/jffs/hostapd.log-[0-9]*
	do
		[ -e "${target}" ] || continue
		[ -f "${target}" ] || [ -L "${target}" ] || continue
		rm -f "${target}" >/dev/null 2>&1
	done
	sync
	after=$(mount_available_kb /jffs)
	if [ -n "${before}" ] && [ -n "${after}" ];then
		freed=$((after - before))
		if [ "${freed}" -gt "0" ];then
			echo_date "JFFS根目录临时文件清理完成，释放约${freed}KB空间。"
		else
			echo_date "JFFS根目录临时文件清理完成。"
		fi
	else
		echo_date "JFFS根目录临时文件清理完成。"
	fi
}

# Prefer a working firmware jq to save JFFS. The archive also carries a
# fallback in case a firmware update has removed the old symlink target.
select_install_jq() {
	local bin
	for bin in /usr/bin/jq "${DIR}/bin/jq"; do
		if fss_jq_usable "$bin"; then
			printf '%s\n' "$bin"
			return 0
		fi
	done
	return 1
}

install_now(){
	# default value
	local PLVER=$(cat ${DIR}/ss/version)
	local OLD_VER="$(dbus get ss_basic_version_local)"
	local FORCE_LEGACY_CACHE_RESET=0
	local FORCE_SCHEMA2_SECRET_NORMALIZE=0
	[ -z "${OLD_VER}" -a -f "/koolshare/ss/version" ] && OLD_VER="$(cat /koolshare/ss/version 2>/dev/null)"
	[ -n "${OLD_VER}" ] && version_lt "${OLD_VER}" "3.6.0" && FORCE_LEGACY_CACHE_RESET=1
	[ -n "${OLD_VER}" ] && version_lt "${OLD_VER}" "3.5.13" && FORCE_SCHEMA2_SECRET_NORMALIZE=1

	#local PKG_ARCH_OLD=$(cat /koolshare/webs/Module_shadowsocks.asp 2>/dev/null | grep -Eo "PKG_ARCH=.+" | awk -F"=" '{print $2}' |sed 's/"//g')
	#local PKG_TYPE_OLD=$(cat /koolshare/webs/Module_shadowsocks.asp 2>/dev/null | grep -Eo "PKG_TYPE=.+" | awk -F"=" '{print $2}' |sed 's/"//g')
	local TITLE_OLD=$(dbus get softcenter_module_shadowsocks_title)
	local PKG_TYPE_OLD=""

	# print message
	local TITLE_NEW="科学上网 ${PKG_TYPE}"
	local DESCR="科学上网 ${PKG_TYPE} for AsusWRT/Merlin platform"
	echo_date "安装版本：${PKG_NAME}_${PKG_ARCH}_${PKG_TYPE}_${PLVER}"
	
	local jq_source
	jq_source=$(select_install_jq) || {
		echo_date "固件和安装包中都没有可运行的 jq，请检查安装包的平台与完整性。"
		exit_install 1
	}

	# Non-destructive pre-flight JFFS space check before stopping plugin or deleting old files.
	local PRE_SPACE_AVAL="" PRE_JFFS_FS_TYPE="" PRE_JFFS_LEB=126976 PRE_HAS_CURL_PROXY=0 PRE_HAS_SYS_ENTROPY=0 PRE_HAS_SOCAT=0
	local SYS_CURL_BIN=""
	local PRE_DATA_AVAL="" PRE_DATA_FS_TYPE="" PRE_DATA_LEB=126976 PRE_DATA_WRITABLE=0 PRE_DATA_RECLAIM=0 PRE_SPACE_RECLAIM=0 PRE_SPACE_NEED=0
	local USE_MANIFEST_INSTALL=0 PLAN_DIR="/tmp/fss_install_plan.$$" PLAN_MARGIN_KB=1024
	PRE_SPACE_AVAL=$(mount_available_kb /jffs)
	if [ -z "${PRE_SPACE_AVAL}" ];then
		echo_date "无法读取/jffs挂载点的可用空间，退出安装！"
		exit_install 1
	fi
	PRE_JFFS_FS_TYPE=$(mount | awk '$3 == "/jffs" {print $5; exit}')
	[ -n "${PRE_JFFS_FS_TYPE}" ] || PRE_JFFS_FS_TYPE="unknown"
	[ "${PRE_JFFS_FS_TYPE}" = "ubifs" ] && PRE_JFFS_LEB=$(get_ubi_leb_size /jffs)
	SYS_CURL_BIN=$(which curl 2>/dev/null || true)
	if [ -n "${SYS_CURL_BIN}" ] && curl_bin_supports_socks5 "${SYS_CURL_BIN}"; then
		PRE_HAS_CURL_PROXY=1
	else
		PRE_HAS_CURL_PROXY=0
		if [ -f "${DIR}/bin/curl-fancyss" ]; then
			# Always trust the bundled static curl-fancyss built for this platform.
			chmod +x "${DIR}/bin/curl-fancyss" >/dev/null 2>&1 || true
			echo_date "检测到固件自带 curl 未通过 SOCKS5 代理自检（${CURL_PROBE_LAST_REASON:-missing}），将使用安装包内置的 curl-fancyss。"
		elif [ -n "${SYS_CURL_BIN}" ] && "${SYS_CURL_BIN}" -V 2>/dev/null | grep -Eq '^Protocols:.*[[:space:]]https([[:space:]]|$)' && "${SYS_CURL_BIN}" -V 2>/dev/null | grep -qi 'proxy'; then
			# Packages like ipq32/ipq64 intentionally omit bundled curl-fancyss because their firmware curl supports proxy.
			PRE_HAS_CURL_PROXY=1
			echo_date "提示：固件自带 curl 回环自检未命中预期结果（${CURL_PROBE_LAST_REASON:-unknown}），当前包型未内置独立 curl-fancyss，继续沿用固件自带 curl。"
		else
			echo_date "❌ 固件自带 curl 不可用（${CURL_PROBE_LAST_REASON:-missing}），且当前安装包未内置独立 curl-fancyss，停止安装！"
			exit_install 1
		fi
	fi
	system_has_entropy_daemon && PRE_HAS_SYS_ENTROPY=1
	[ -n "$(which socat 2>/dev/null)" ] && PRE_HAS_SOCAT=1
	PRE_DATA_AVAL=$(mount_available_kb /data)
	if [ -n "${PRE_DATA_AVAL}" ];then
		PRE_DATA_FS_TYPE=$(mount | awk '$3 == "/data" {print $5; exit}')
		[ -n "${PRE_DATA_FS_TYPE}" ] || PRE_DATA_FS_TYPE="unknown"
		[ "${PRE_DATA_FS_TYPE}" = "ubifs" ] && PRE_DATA_LEB=$(get_ubi_leb_size /data)
		check_device "/data" && PRE_DATA_WRITABLE=1
	fi

	if [ -f "${DIR}/.size_manifest" ] && plan_manifest_install \
		"${DIR}" "${jq_source}" "${PRE_HAS_CURL_PROXY}" "${PRE_HAS_SYS_ENTROPY}" "${PRE_HAS_SOCAT}" \
		"${PRE_JFFS_FS_TYPE}" "${PRE_JFFS_LEB}" "${PRE_DATA_FS_TYPE:-ext4}" "${PRE_DATA_LEB}" \
		"${PRE_DATA_AVAL}" "${PRE_DATA_WRITABLE}" "${PLAN_DIR}"; then
		USE_MANIFEST_INSTALL=1
		. "${PLAN_DIR}/plan_summary.env"
		if [ "${PLAN_JFFS_WRITE_KB}" -eq 0 ];then
			PLAN_MARGIN_KB=0
		elif [ "${PLAN_JFFS_WRITE_KB}" -lt 1024 ];then
			PLAN_MARGIN_KB=512
		else
			PLAN_MARGIN_KB=1024
		fi
		# If space looks tight, clean safe temp logs (/jffs/syslog.log, uu.tar.gz) and re-read free space before aborting.
		if [ "${PRE_SPACE_AVAL}" -lt "$((PLAN_JFFS_NET_KB + PLAN_MARGIN_KB))" ];then
			cleanup_jffs_install_tmp
			PRE_SPACE_AVAL=$(mount_available_kb /jffs)
		fi
		local _net_sign=""
		[ "${PLAN_JFFS_NET_KB}" -ge 0 ] && _net_sign="+"
		echo_date "增量核验：共${PLAN_TOTAL_COUNT}个文件（跳过未变化${PLAN_KEEP_COUNT}个，需更新${PLAN_WRITE_COUNT}个，清理废弃${PLAN_OBSOLETE_COUNT}个）"
		echo_date "空间评估(${PRE_JFFS_FS_TYPE})：/jffs可用${PRE_SPACE_AVAL}KB，本次增量净需${_net_sign}${PLAN_JFFS_NET_KB}KB（写入${PLAN_JFFS_WRITE_KB}KB / 释放${PLAN_JFFS_FREE_KB}KB，余量${PLAN_MARGIN_KB}KB）"
		if [ "${PRE_SPACE_AVAL}" -lt "$((PLAN_JFFS_NET_KB + PLAN_MARGIN_KB))" ];then
			echo_date "空间不足，保留现有配置与文件并退出安装！"
			exit_install 1
		fi
		verify_manifest_candidates "${DIR}" "${PLAN_DIR}/plan_actions.tsv" || exit_install 1
		echo_date "空间满足且候选文件校验通过，继续增量原子安装！"
	else
		if [ -n "${PRE_DATA_AVAL}" ];then
			PRE_DATA_RECLAIM=$(estimate_reclaimable_data_kb "${PRE_DATA_FS_TYPE}")
			PRE_DATA_AVAL=$((PRE_DATA_AVAL + PRE_DATA_RECLAIM))
		fi
		PRE_SPACE_RECLAIM=$(estimate_reclaimable_jffs_kb "${PRE_JFFS_FS_TYPE}")
		PRE_SPACE_NEED=$(estimate_candidate_jffs_need_kb "${PRE_JFFS_FS_TYPE}" "${DIR}" "${jq_source}" "${PRE_HAS_CURL_PROXY}" "${PRE_DATA_AVAL}" "${PRE_HAS_SYS_ENTROPY}")
		if [ "$((PRE_SPACE_AVAL + PRE_SPACE_RECLAIM))" -le "${PRE_SPACE_NEED}" ];then
			echo_date "当前/jffs可用${PRE_SPACE_AVAL}KB（可释放旧插件约${PRE_SPACE_RECLAIM}KB），预计需要约${PRE_SPACE_NEED}KB，空间不足，保留现有配置与文件并退出安装！"
			exit_install 1
		fi
	fi

	# Protect both installation branches before the first migration write.
	exec 5>/var/lock/fss-lifecycle.lock || exit_install 1
	if ! flock -n 5; then
		echo_date "检测到另一个插件安装或配置任务正在进行，保持原配置并退出安装。"
		exit_install 1
	fi
	if ! fss_profile_idle /koolshare/configs/fancyss; then
		local _pending_markers _recover_ok=0
		_pending_markers=$(fss_profile_pending_markers /koolshare/configs/fancyss)
		(
			exec 6>/var/lock/fancyss.lock 7>/var/lock/fancyss-online-update.lock 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock || exit 1
			flock -n 6 && flock -n 7 && flock -n 8 && flock -n 9 || exit 1
			fss_profile_recover_offline /koolshare/configs/fancyss /koolshare/bin/node-tool "${jq_source}" ||
				fss_profile_recover_offline /koolshare/configs/fancyss "${DIR}/bin/node-tool" "${jq_source}"
		) && _recover_ok=1 || _recover_ok=0
		if [ "${_recover_ok}" = "1" ]; then
			echo_date "检测到上次中断遗留的分流事务（${_pending_markers}），已自动离线恢复。"
		else
			echo_date "检测到未完成的分流配置事务（${_pending_markers:-pending}），请先等待应用完成或重启插件恢复后再安装，保持原配置。"
			exit_install 1
		fi
	fi
	fss_checkpoint_begin || { echo_date "无法保存安装前的恢复副本（/tmp空间不足或配置读取异常），保持原配置。";exit_install 1; }
	trap 'fss_checkpoint_end 1' EXIT
	trap 'exit_install 1' HUP INT TERM

	# Capture legacy webtest latency snapshot before stop/cache cleanup if legacy failover was enabled
	local fss_failover_wt_bak="" fss_failover_mig_msg=""
	if [ "$(dbus get ss_failover_enable 2>/dev/null)" = "1" ] && [ "$(dbus get fss_failover_migrated 2>/dev/null)" != "1" ]; then
		if [ -s /tmp/upload/webtest_bakcup.txt ]; then
			fss_failover_wt_bak="/tmp/fss_upgrade_webtest.$$.txt"
			cp -f /tmp/upload/webtest_bakcup.txt "$fss_failover_wt_bak" 2>/dev/null || fss_failover_wt_bak=""
		elif [ -s /tmp/upload/webtest.txt ]; then
			fss_failover_wt_bak="/tmp/fss_upgrade_webtest.$$.txt"
			cp -f /tmp/upload/webtest.txt "$fss_failover_wt_bak" 2>/dev/null || fss_failover_wt_bak=""
		fi
	fi

	# Capture ACL and the old shared tree before stop or any defaults.
	local archive_init archive_status
	. "$DIR/scripts/ss_shunt_archive.sh" || exit_install 1
	archive_init=$(fss_archive_install "$DIR/bin/node-tool" "$jq_source" "$DIR/ss/rules_ng2/meta/presets.json" /koolshare/configs) || {
		[ -n "$fss_failover_wt_bak" ] && rm -f "$fss_failover_wt_bak" 2>/dev/null || true
		echo_date "高级分流档案转换失败，已停止安装并保留原配置。"
		exit_install 1
	}
	archive_status=$(printf '%s\n' "$archive_init" | "$jq_source" -er .status)
	case "$archive_status" in
	normalized) echo_date "已自动导入设备策略、分流规则与定制规则。" ;;
	existing) echo_date "沿用高级分流档案，保留未应用的草稿。" ;;
	*) [ -n "$fss_failover_wt_bak" ] && rm -f "$fss_failover_wt_bak" 2>/dev/null || true; echo_date "无法核实分流档案，已停止安装。"; exit_install 1 ;;
	esac

	# Migrate legacy failover to a Virtual Node only when user explicitly enabled failover before upgrade
	fss_failover_mig_msg=$(fss_archive_migrate_legacy_failover "$DIR/bin/node-tool" "$jq_source" /koolshare/configs "$fss_failover_wt_bak" 2>/dev/null || true)
	[ -n "$fss_failover_wt_bak" ] && rm -f "$fss_failover_wt_bak" 2>/dev/null || true
	[ -n "$fss_failover_mig_msg" ] && echo_date "$fss_failover_mig_msg"

	# stop first
	local ENABLE=$(dbus get ss_basic_enable)
	if [ "${ENABLE}" == "1" -a -f "/koolshare/ss/ssconfig.sh" ];then
		echo_date "安装前先关闭${TITLE_OLD}插件，保证文件更新成功！"
		fss_stopped=1
		sh /koolshare/ss/ssconfig.sh stop 5>&- >/dev/null 2>&1 || exit_install 1
	fi

	# backup some file first (only needed on legacy destructive cleanup)
	if [ "${USE_MANIFEST_INSTALL}" != "1" ] && [ -n "$(ls /koolshare/ss/postscripts/P*.sh 2>/dev/null)" ];then
		echo_date "备份触发脚本!"
		mkdir /tmp/ss_backup
		find /koolshare/ss/postscripts -name "P*.sh" | xargs -i mv {} -f /tmp/ss_backup
	fi

	# check old version type
	if [ -f "/koolshare/webs/Module_shadowsocks.asp" ];then
		PKG_TYPE_OLD="$(get_pkg_field_from_file /koolshare/webs/Module_shadowsocks.asp "TYPE")"
		[ -z "${PKG_TYPE_OLD}" ] && PKG_TYPE_OLD="$(dbus get ss_basic_pkg_type)"
		# 已经安装，此次为升级
		if [ "${PKG_TYPE_OLD}" = "lite" ];then
			OLD_TYPE="lite"
		else
			OLD_TYPE="full"
		fi
	else
		# 没有安装，此次为全新安装
		OLD_TYPE=""
	fi

	# full → lite, backup nodes
	if [ "${PKG_TYPE}" == "lite" -a "${OLD_TYPE}" == "full" ];then
		echo_date "当前版本：full，即将安装：lite"
		if [ -f /koolshare/configs/fancyss/shunt-ledger/archive.json ]; then
			"$DIR/bin/node-tool" node2json --format json | "$jq_source" -es '
				length==1 and (.[0]|type=="array" and all(.[];(.type|tostring|IN("6","7"))|not))' >/dev/null || {
				echo_date "存在 lite 不支持的 Naive 或 TUIC 节点，请先调整相关引用，已取消降级。"
				exit_install 1
			}
		else
			full2lite || exit_install 1
		fi
	fi
	
	# lite → full, restore nodes
	if [ "${PKG_TYPE}" == "full" -a "${OLD_TYPE}" == "lite" ];then
		# only restore backup node when upgrade fancyss from lite to full
		echo_date "当前版本：lite，即将安装：full"
		lite2full || exit_install 1
	fi

	# lite 升级/重装时，自动恢复旧版 full→lite 遗留备份中的 AnyTLS 节点
	if [ "${PKG_TYPE}" == "lite" ];then
		restore_anytls_backup_for_lite
	fi

	# check empty node
	check_empty_node
	ENABLE=$(dbus get ss_basic_enable)
	cleanup_legacy_smartdns_user_configs "${OLD_VER}"

	# remove old/obsolete files
	if [ "${USE_MANIFEST_INSTALL}" = "1" ];then
		# Incremental mode: remove only obsolete/deprecated files and stale temp files; keep all unchanged files intact!
		if [ -s "${PLAN_DIR}/obsolete_jffs.list" ] || [ -s "${PLAN_DIR}/obsolete_data.list" ];then
			echo_date "清理已废弃旧文件..."
			if [ -s "${PLAN_DIR}/obsolete_jffs.list" ];then
				while IFS= read -r _obs_p; do
					[ -n "${_obs_p}" ] || continue
					rm -rf "${_obs_p}" >/dev/null 2>&1 || true
				done < "${PLAN_DIR}/obsolete_jffs.list"
			fi
			if [ -s "${PLAN_DIR}/obsolete_data.list" ];then
				while IFS= read -r _obs_d; do
					[ -n "${_obs_d}" ] || continue
					rm -rf "${_obs_d}" >/dev/null 2>&1 || true
				done < "${PLAN_DIR}/obsolete_data.list"
			fi
		fi
		# Clean any leftover atomic staging temp files from an interrupted previous install
		rm -f /koolshare/bin/.*.fssnew.* /koolshare/scripts/.*.fssnew.* /koolshare/webs/.*.fssnew.* \
			/koolshare/res/.*.fssnew.* /koolshare/ss/.*.fssnew.* /koolshare/ss/rules/.*.fssnew.* \
			/koolshare/ss/rules_ng2/dat/.*.fssnew.* /koolshare/ss/rules_ng2/meta/.*.fssnew.* \
			/data/.*.fssnew.* >/dev/null 2>&1 || true
		find /koolshare/init.d/ -name "*shadowsocks.sh" -o -name "*socks5.sh" 2>/dev/null | xargs rm -rf >/dev/null 2>&1 || true
	else
		echo_date "清理旧文件"
		rm -rf /koolshare/ss/*
		rm -f /koolshare/webs/Module_shadowsocks.asp
		rm -rf /koolshare/bin/rss-redir
		rm -rf /koolshare/bin/rss-tunnel
		rm -rf /koolshare/bin/rss-local
		rm -rf /koolshare/bin/obfs-local
		rm -rf /koolshare/bin/dns2socks
		rm -rf /koolshare/bin/kcptun
		rm -rf /koolshare/bin/chinadns-ng
		rm -rf /koolshare/bin/xray
		rm -rf /koolshare/bin/curl-fancyss
		rm -rf /koolshare/bin/hysteria2
		rm -rf /koolshare/bin/haveged
		rm -rf /koolshare/bin/naive
		rm -rf /koolshare/bin/anytls-zig
		rm -rf /koolshare/bin/ipt2socks
		rm -rf /koolshare/bin/dnsclient
		rm -rf /koolshare/bin/smartdns
		rm -rf /koolshare/res/icon-shadowsocks.png
		rm -rf /koolshare/res/arrow-down.gif
		rm -rf /koolshare/res/arrow-up.gif
		rm -rf /koolshare/res/arrow-top.gif
		rm -rf /koolshare/res/accountadd.png /koolshare/res/accountdelete.png /koolshare/res/accountedit.png
		rm -rf /koolshare/res/edit.png /koolshare/res/qrcode.png /koolshare/res/speed.png /koolshare/res/speed_blue.png
		rm -rf /koolshare/res/ss-menu.js
		rm -f /koolshare/res/ss-admin.js /koolshare/res/ss-xdrive.js /koolshare/res/layer.js
		rm -rf /koolshare/res/qrcode.js
		rm -rf /koolshare/res/tablednd.js
		rm -rf /koolshare/res/shadowsocks.css
		rm -rf /koolshare/res/fancyss.css
		rm -f /koolshare/scripts/ss_iptables.sh /koolshare/scripts/ss_node_cache.sh \
			/koolshare/scripts/ss_node_shunt.sh /koolshare/scripts/ss_status_ws.sh
		find /koolshare/init.d/ -name "*shadowsocks.sh" | xargs rm -rf
		find /koolshare/init.d/ -name "*socks5.sh" | xargs rm -rf
		# optional file maybe exist should be removed, remove on install
		rm -rf /koolshare/bin/dig
		rm -rf /koolshare/bin/speederv1
		rm -rf /koolshare/bin/speederv2
		rm -rf /koolshare/bin/udp2raw
		rm -rf /koolshare/bin/tuic-client

		# some file may exist in /data
		if [ -d "/data" ];then
			local _old_data_bin=""
			for _old_data_bin in ${FSS_DATA_CLEANUP_BINS}; do
				rm -rf "/data/${_old_data_bin}" >/dev/null 2>&1
			done
		fi
		
		# legacy files should be removed
		rm -rf /koolshare/bin/v2ray
		rm -rf /koolshare/bin/uredir
		rm -rf /koolshare/bin/dns-ecs-forcer
		rm -rf /koolshare/bin/dns2tcp
		rm -rf /koolshare/bin/sslocal
		rm -rf /koolshare/bin/httping
		rm -rf /koolshare/bin/v2ray-plugin
		rm -rf /koolshare/bin/trojan
		rm -rf /koolshare/bin/haproxy
		rm -rf /koolshare/bin/dohclient
		rm -rf /koolshare/bin/dohclient-cache
		rm -rf /koolshare/bin/v2ctl
		rm -rf /koolshare/bin/dnsmasq
		rm -rf /koolshare/bin/Pcap_DNSProxy
		rm -rf /koolshare/bin/client_linux_arm*
		rm -rf /koolshare/bin/cdns
		rm -rf /koolshare/bin/chinadns
		rm -rf /koolshare/bin/chinadns1
		rm -rf /koolshare/bin/https_dns_proxy
		rm -rf /koolshare/bin/pdu
		rm -rf /koolshare/bin/koolgame
		rm -rf /koolshare/bin/dnscrypt-proxy
		rm -rf /koolshare/bin/resolveip
		rm -rf /koolshare/bin/ss-redir
		rm -rf /koolshare/bin/ss-tunnel
		rm -rf /koolshare/bin/ss-local
		rm -rf /koolshare/res/all.png
		rm -rf /koolshare/res/gfw.png
		rm -rf /koolshare/res/chn.png
		rm -rf /koolshare/res/game.png
	fi

	# these file maybe used by others plugin, do not remove
	# rm -rf /koolshare/bin/sponge >/dev/null 2>&1
	# rm -rf /koolshare/bin/jq
	# rm -rf /koolshare/bin/isutf8
	
	cleanup_jffs_install_tmp

	# small jffs router should remove more existing files
	if [ "${MODEL}" == "RT-AX56U_V2" -o "${MODEL}" == "RT-AX57" ];then
		rm -rf /jffs/wglist*
		rm -rf /jffs/.sys/diag_db/*
		# make a dummy
		rm -rf /jffs/uu.tar.gz*
		touch /jffs/uu.tar.gz
	elif [ "${MODEL}" == "ZenWiFi_BD4" ];then
		rm -rf /jffs/ahs
		rm -rf /jffs/asd
		rm -rf /jffs/curllst*
		rm -rf /jffs/wglist*
		rm -rf /jffs/asd.log
		rm -rf /jffs/webs_upgrade.log*
		rm -rf /jffs/.sys/diag_db/*
		rm -rf /jffs/uu.tar.gz*
	fi
	echo 1 > /proc/sys/vm/drop_caches
	sync

	# package modify

	# Reuse the pre-flight behavioral SOCKS5 probe result (PRE_HAS_CURL_PROXY).
	if [ "${PRE_HAS_CURL_PROXY}" = "1" ] && [ -n "${SYS_CURL_BIN}" ];then
		rm -rf /tmp/shadowsocks/bin/curl-fancyss
		ln -sf "${SYS_CURL_BIN}" /koolshare/bin/curl-fancyss
	elif [ -L /koolshare/bin/curl-fancyss ]; then
		# Do not follow a stale symlink (e.g. pointing to /usr/sbin/curl) when installing standalone curl-fancyss.
		local _cur_curl_link=""
		_cur_curl_link=$(readlink /koolshare/bin/curl-fancyss 2>/dev/null || true)
		if [ "${_cur_curl_link}" != "/data/curl-fancyss" ] || [ "${USE_MANIFEST_INSTALL}" != "1" ]; then
			rm -f /koolshare/bin/curl-fancyss || exit_install 1
		fi
	fi

	if [ "$jq_source" = /usr/bin/jq ]; then
		ln -sf /usr/bin/jq /koolshare/bin/jq || exit_install 1
		rm -f "${DIR}/bin/jq" || exit_install 1
	elif [ -L /koolshare/bin/jq ]; then
		# Copy the packaged executable to JFFS, not through an old link.
		rm -f /koolshare/bin/jq || exit_install 1
	fi

	# some file in package no need to install
	if [ -n "$(which socat)" ];then
		rm -rf /tmp/shadowsocks/bin/uredir
	fi

	# haveged is not needed when firmware already provides entropy daemon or Linux >= 4.19 ChaCha20 CRNG
	if [ "${PRE_HAS_SYS_ENTROPY}" = "1" ];then
		rm -rf /tmp/shadowsocks/bin/haveged
	fi

	prepare_websocketd_package

	if [ "${USE_MANIFEST_INSTALL}" = "1" ];then
		# Manifest-driven incremental & atomic install (zero tar -cz, skips unchanged files)
		echo_date "开始增量原子更新文件（跳过未变化${PLAN_KEEP_COUNT}个，更新${PLAN_WRITE_COUNT}个）..."
		: > "${PLAN_DIR}/installed_actual.tsv"
		local _m_mnt _m_act _m_rel _m_dst _m_tpath _m_rawb _m_md5 _m_fsb _m_fkb _m_mode _m_bin _m_written=0 _m_jfb=""
		while IFS="$(printf '\t')" read -r _m_mnt _m_act _m_rel _m_dst _m_tpath _m_rawb _m_md5 _m_fsb; do
			[ -n "${_m_rel}" ] || continue
			if [ "${_m_mnt}" = "data" ];then
				_m_bin="${_m_rel#bin/}"
				if [ "${_m_act}" = "KEEP" ];then
					[ -L "/koolshare/bin/${_m_bin}" ] || ln -sf "/data/${_m_bin}" "/koolshare/bin/${_m_bin}"
					printf 'data\t/data/%s\t%s\t%s\n' "${_m_bin}" "${_m_rawb}" "${_m_fsb}" >> "${PLAN_DIR}/installed_actual.tsv"
				else
					_m_fkb=$(fs_bytes_to_kb "${PRE_DATA_FS_TYPE:-ubifs}" "${_m_fsb}" "${PRE_DATA_LEB}")
					echo_date "将${_m_bin}原子更新到/data分区..."
					if atomic_install_file "${DIR}/${_m_rel}" "/data/${_m_bin}" "755" "${_m_fkb}" "/data"; then
						ln -sf "/data/${_m_bin}" "/koolshare/bin/${_m_bin}"
						printf 'data\t/data/%s\t%s\t%s\n' "${_m_bin}" "${_m_rawb}" "${_m_fsb}" >> "${PLAN_DIR}/installed_actual.tsv"
						_m_written=$((_m_written + 1))
					else
						# Fallback to /jffs if /data write failed unexpectedly
						echo_date "⚠️ /data分区写入${_m_bin}失败，回退安装到/jffs..."
						_m_jfb=$(awk -F '\t' -v r="${_m_rel}" '$1 == r {print $5; exit}' "${PLAN_DIR}/candidates.tsv")
						[ -n "${_m_jfb}" ] || _m_jfb="${_m_fsb}"
						_m_fkb=$(fs_bytes_to_kb "${PRE_JFFS_FS_TYPE}" "${_m_jfb}" "${PRE_JFFS_LEB}")
						atomic_install_file "${DIR}/${_m_rel}" "/koolshare/${_m_dst}" "755" "${_m_fkb}" "/jffs" || exit_install 1
						printf 'jffs\t/koolshare/%s\t%s\t%s\n' "${_m_dst}" "${_m_rawb}" "${_m_jfb}" >> "${PLAN_DIR}/installed_actual.tsv"
						_m_written=$((_m_written + 1))
					fi
				fi
			else
				if [ "${_m_act}" = "KEEP" ];then
					printf 'jffs\t%s\t%s\t%s\n' "${_m_tpath}" "${_m_rawb}" "${_m_fsb}" >> "${PLAN_DIR}/installed_actual.tsv"
					continue
				fi
				if [ ! -f "${DIR}/${_m_rel}" ];then
					echo_date "缺失必需候选文件：${_m_rel}，退出安装！"
					exit_install 1
				fi
				_m_fkb=$(fs_bytes_to_kb "${PRE_JFFS_FS_TYPE}" "${_m_fsb}" "${PRE_JFFS_LEB}")
				_m_mode=$(manifest_file_mode "${_m_dst}")
				atomic_install_file "${DIR}/${_m_rel}" "${_m_tpath}" "${_m_mode}" "${_m_fkb}" "/jffs" || {
					echo_date "写入文件失败：${_m_tpath}，退出安装！"
					exit_install 1
				}
				printf 'jffs\t%s\t%s\t%s\n' "${_m_tpath}" "${_m_rawb}" "${_m_fsb}" >> "${PLAN_DIR}/installed_actual.tsv"
				_m_written=$((_m_written + 1))
			fi
		done < "${PLAN_DIR}/plan_actions.tsv"
		echo_date "增量原子更新完成（实际写入${_m_written}个文件，保留未变化${PLAN_KEEP_COUNT}个）。"

		sync_pkg_meta_runtime /koolshare/webs/Module_shadowsocks.asp
		# Atomically write receipt from actually installed partition/path records
		local _tmp_rcp="/koolshare/ss/.installed_sizes.fssnew.$$"
		{
			printf '# format=1\n'
			printf '# fs: jffs=%s data=%s\n' "${PRE_JFFS_FS_TYPE}" "${PRE_DATA_FS_TYPE:-none}"
			cat "${PLAN_DIR}/installed_actual.tsv"
		} > "${_tmp_rcp}" && mv -f "${_tmp_rcp}" /koolshare/ss/.installed_sizes
		rm -rf "${PLAN_DIR}" >/dev/null 2>&1 || true
		sync
	else
		# Legacy fallback when .size_manifest is absent
		local SPACE_DATA_AVAL1
		SPACE_DATA_AVAL1=$(mount_available_kb /data)
		if [ -n "${SPACE_DATA_AVAL1}" ] && check_device "/data";then
			echo_date "检测/data分区剩余空间..."
			echo_date "/data分区剩余空间为：${SPACE_DATA_AVAL1}KB"
			local _BINS="${FSS_DATA_OFFLOAD_BINS}"
			for _BIN in ${_BINS}
			do
				if [ -f "/tmp/shadowsocks/bin/${_BIN}" ];then
					SPACE_DATA_AVAL1=$(mount_available_kb /data)
					[ -n "${SPACE_DATA_AVAL1}" ] || break
					local SPACE_DATA_AVAL2=$((${SPACE_DATA_AVAL1} - 256))
					local BIN_SIZE=$(du /tmp/shadowsocks/bin/${_BIN} | awk '{print $1}')
					if [ "${BIN_SIZE}" -lt "${SPACE_DATA_AVAL2}" ];then
						echo_date "将${_BIN}安装到/data分区..."
						mv /tmp/shadowsocks/bin/${_BIN} /data/
						chmod +x /data/${_BIN} 
						ln -sf /data/${_BIN} /koolshare/bin/${_BIN}
					fi
					sync
				fi
			done
		fi

		echo_date "检测jffs分区剩余空间..."
		SPACE_AVAL=$(mount_available_kb /jffs)
		if [ -z "${SPACE_AVAL}" ];then
			echo_date "无法读取/jffs挂载点的可用空间，退出安装！"
			exit_install 1
		fi
		JFFS_FS_TYPE=$(mount | awk '$3 == "/jffs" {print $5; exit}')
		SPACE_TREE_NEED=$(du -s /tmp/shadowsocks 2>/dev/null | awk '{print $1}')
		cd /tmp
		tar -cz -f /tmp/test_size.tar.gz shadowsocks/
		if [ -f "/tmp/test_size.tar.gz" ];then
			SPACE_PACK_NEED=$(du -s /tmp/test_size.tar.gz | awk '{print $1}')
			rm -rf /tmp/test_size.tar.gz
		else
			SPACE_PACK_NEED=""
		fi
		[ -n "${SPACE_TREE_NEED}" ] || SPACE_TREE_NEED=0
		[ -n "${SPACE_PACK_NEED}" ] || SPACE_PACK_NEED=${SPACE_TREE_NEED}
		case "${JFFS_FS_TYPE}" in
			ext2|ext3|ext4)
				SPACE_NEED=${SPACE_TREE_NEED}
				SPACE_BASIS="候选文件夹占用"
				;;
			*)
				SPACE_NEED=${SPACE_PACK_NEED}
				SPACE_BASIS="候选包大小"
				;;
		esac
		SPACE_MARGIN=$((SPACE_NEED / 10))
		[ "${SPACE_MARGIN}" -lt "2048" ] && SPACE_MARGIN=2048
		SPACE_NEED=$((SPACE_NEED + SPACE_MARGIN))
		[ -n "${JFFS_FS_TYPE}" ] || JFFS_FS_TYPE="unknown"
		echo_date "当前jffs分区(${JFFS_FS_TYPE})剩余${SPACE_AVAL}KB"
		echo_date "插件安装预计需要约${SPACE_NEED}KB（${SPACE_BASIS}+动态余量${SPACE_MARGIN}KB）"
		if [ "${SPACE_AVAL}" -gt "${SPACE_NEED}" ];then
			echo_date "空间满足，继续安装！"
		else
			echo_date "空间不足，退出安装！"
			exit_install 1
		fi

		echo_date "开始复制文件！"
		cd /tmp	

		rm -rf /koolshare/ss/rules/shunt \
			/koolshare/ss/rules/gfwlist.gz /koolshare/ss/rules/chnlist.gz /koolshare/ss/rules/adslist.gz \
			/koolshare/ss/rules/chnroute.txt /koolshare/ss/rules/chnroute6.txt \
			/koolshare/ss/rules/apple_china.txt /koolshare/ss/rules/google_china.txt \
			/koolshare/ss/rules/cdn_test.txt /koolshare/ss/rules/udplist.txt \
			/koolshare/ss/rules/rotlist.txt /koolshare/ss/rules/white_list.txt \
			/koolshare/ss/rules/black_list.txt /koolshare/ss/rules/block_list.txt \
			/koolshare/ss/rules/rules.json.js \
			/koolshare/ss/rules_ng2/site /koolshare/ss/rules_ng2/ip /koolshare/ss/rules_ng2/README.md \
			/koolshare/ss/rules_ng2/dat/README.md >/dev/null 2>&1

		echo_date "复制相关二进制文件！此步时间可能较长！"
		install_websocketd_for_legacy_copy || exit_install 1
		cp -rf /tmp/shadowsocks/bin/* /koolshare/bin/ || exit_install 1
		
		echo_date "复制相关的脚本文件！"
		cp -rf /tmp/shadowsocks/ss /koolshare/ || exit_install 1
		cp -rf /tmp/shadowsocks/scripts/* /koolshare/scripts/ || exit_install 1
		cp -rf /tmp/shadowsocks/install.sh /koolshare/scripts/ss_install.sh || exit_install 1
		cp -rf /tmp/shadowsocks/uninstall.sh /koolshare/scripts/uninstall_shadowsocks.sh || exit_install 1
		
		echo_date "复制相关的网页文件！"
		cp -rf /tmp/shadowsocks/webs/* /koolshare/webs/ || exit_install 1
		sync_pkg_meta_runtime /tmp/shadowsocks/webs/Module_shadowsocks.asp
		cp -rf /tmp/shadowsocks/res/* /koolshare/res/ || exit_install 1
		sync

		# Permissions
		echo_date "为新安装文件赋予执行权限..."
		chmod 755 /koolshare/ss/rules/* >/dev/null 2>&1
		chmod 755 /koolshare/ss/* >/dev/null 2>&1
		chmod 755 /koolshare/scripts/ss* >/dev/null 2>&1
		chmod 755 /koolshare/bin/* >/dev/null 2>&1
	fi
	
	# intall different UI
	set_skin

	# restore backup
	if [ -n "$(ls /tmp/ss_backup/P*.sh 2>/dev/null)" ];then
		echo_date "恢复触发脚本!"
		mkdir -p /koolshare/ss/postscripts
		find /tmp/ss_backup -name "P*.sh" | xargs -i mv {} -f /koolshare/ss/postscripts
	fi

	# soft links
	echo_date "创建一些二进制文件的软链接！"
	[ ! -L "/koolshare/bin/rss-tunnel" ] && ln -sf /koolshare/bin/rss-local /koolshare/bin/rss-tunnel
	[ ! -L "/koolshare/init.d/S99shadowsocks.sh" ] && ln -sf /koolshare/ss/ssconfig.sh /koolshare/init.d/S99shadowsocks.sh
	[ ! -L "/koolshare/init.d/N99shadowsocks.sh" ] && ln -sf /koolshare/ss/ssconfig.sh /koolshare/init.d/N99shadowsocks.sh

	# default values
	eval $(dbus export ss)
	local PKG_TYPE=$(cat /koolshare/webs/Module_shadowsocks.asp | tr -d '\r' | grep -Eo "PKG_TYPE=.+"|awk -F "=" '{print $2}'|sed 's/"//g')

	[ -z "${ss_basic_mode}" ] && dbus set ss_basic_mode=7
	[ -z "${ss_basic_proxy_newb}" ] && dbus set ss_basic_proxy_newb=1
	[ -z "${ss_basic_proxy_ipv6}" ] && dbus set ss_basic_proxy_ipv6=0
	[ -z "${ss_basic_router_proxy}" ] && dbus set ss_basic_router_proxy=1
	[ -z "${ss_basic_dns_hijack}" ] && dbus set ss_basic_dns_hijack=1
	[ -z "${ss_basic_sniff_override}" ] && dbus set ss_basic_sniff_override=1
	[ -z "${ss_basic_udpoff}" ] && dbus set ss_basic_udpoff=1
	[ -z "${ss_basic_udpall}" ] && dbus set ss_basic_udpall=0
	# 兼容，仅chatgpt删除掉了（3.4.13），ss_basic_udpoff和ss_basic_udpall必须有一个等于1
	if [ "${ss_basic_udpoff}" != "1" -a "${ss_basic_udpall}" != "1" ];then
		ss_basic_udpoff=1
		ss_basic_udpall=0
		dbus set ss_basic_udpoff=1
		dbus set ss_basic_udpall=0
	fi
	[ -z "${ss_basic_nonetcheck}" ] && dbus set ss_basic_nonetcheck=1
	[ -z "${ss_basic_nochnipcheck}" ] && dbus set ss_basic_nochnipcheck=1
	[ -z "${ss_basic_notimecheck}" ] && dbus set ss_basic_notimecheck=1
	[ -z "${ss_basic_nocdnscheck}" ] && dbus set ss_basic_nocdnscheck=1
	[ -z "${ss_basic_nofdnscheck}" ] && dbus set ss_basic_nofdnscheck=1
	[ -n "${ss_basic_noruncheck}" ] && dbus remove ss_basic_noruncheck >/dev/null 2>&1
	[ -n "${ss_basic_tfo}" ] && dbus remove ss_basic_tfo >/dev/null 2>&1
	[ -n "${ss_basic_shunt_hot_reload}" ] && dbus remove ss_basic_shunt_hot_reload >/dev/null 2>&1
	[ -n "${ss_basic_dns_serverx}" ] && dbus remove ss_basic_dns_serverx >/dev/null 2>&1
	[ -n "${ss_basic_qrcode}" ] && dbus remove ss_basic_qrcode >/dev/null 2>&1
	[ -n "${ss_basic_dragable}" ] && dbus remove ss_basic_dragable >/dev/null 2>&1
	[ -z "${ss_basic_node_cards}" ] && dbus set ss_basic_node_cards=1

	[ -z "${ss_basic_chng_xact}" ] && dbus set ss_basic_chng_xact=0
	[ -z "${ss_basic_chng_xgt}" ] && dbus set ss_basic_chng_xgt=1
	[ -z "${ss_basic_chng_xmc}" ] && dbus set ss_basic_chng_xmc=0
	
	# others
	[ -z "${ss_basic_interval}" ] && dbus set ss_basic_interval=2
	[ -z "${ss_basic_status_bg}" ] && dbus set ss_basic_status_bg=0
	[ -n "${ss_basic_status_mode}" ] && dbus remove ss_basic_status_mode >/dev/null 2>&1
	[ -z "${ss_basic_furl}" ] && dbus set ss_basic_furl="http://www.google.com/generate_204"
	[ -z "${ss_basic_curl}" ] && dbus set ss_basic_curl="http://connectivitycheck.platform.hicloud.com/generate_204"
	[ -z "${ss_basic_status_furl}" ] && dbus set ss_basic_status_furl="${ss_basic_furl:-http://www.google.com/generate_204}"
	[ -z "${ss_basic_status_curl}" ] && dbus set ss_basic_status_curl="${ss_basic_curl:-http://connectivitycheck.platform.hicloud.com/generate_204}"

	# 延迟测试默认开启，所有平台默认显示 web 落地延迟列；若用户已手动关闭（ss_basic_latency_val=0），升级时保持关闭
	if [ "${ss_basic_latency_val}" != "0" ]; then
		fss_dbus_set_if_diff "ss_basic_latency_val" "2"
	fi
	[ -z "${ss_basic_latency_batch}" ] && dbus set ss_basic_latency_batch="1"

	# 因版本变化导致一些值没有了，更改一下
	if [ "${ss_basic_chng_china_2_tcp}" == "5" ];then
		dbus set ss_basic_chng_china_2_tcp="6"
	fi

	# 某些版本不含ss-rust，默认由xray运行ss协议
	if [ ! -x "/koolshare/bin/sslocal" ];then
		fss_dbus_set_if_diff "ss_basic_score" "1"
	else
		fss_dbus_set_if_diff "ss_basic_score" "0"
	fi

	local MIGRATED_SUB_PROFILES=""
	if subprof_migrate_legacy_profiles_if_needed >/tmp/sub_profile_migrate.count 2>/dev/null; then
		MIGRATED_SUB_PROFILES="$(cat /tmp/sub_profile_migrate.count 2>/dev/null)"
		subprof_rebuild_cron_jobs >/dev/null 2>&1 || true
		rm -f /tmp/sub_profile_migrate.count >/dev/null 2>&1
	fi

	# 节点存储自动迁移：升级到支持 schema 2 的版本后，直接切换到新结构。
	export PATH=/koolshare/bin:${PATH}
	if [ -x "/koolshare/bin/node-tool" ];then
		FSS_NODE_TOOL_PICKED="/koolshare/bin/node-tool"
		FSS_NODE_TOOL_TRUST_PICKED=1
		export FSS_NODE_TOOL_PICKED FSS_NODE_TOOL_TRUST_PICKED
	elif [ -x "${DIR}/bin/node-tool" ];then
		FSS_NODE_TOOL_PICKED="${DIR}/bin/node-tool"
		FSS_NODE_TOOL_TRUST_PICKED=1
		export FSS_NODE_TOOL_PICKED FSS_NODE_TOOL_TRUST_PICKED
	else
		unset FSS_NODE_TOOL_PICKED
		unset FSS_NODE_TOOL_TRUST_PICKED
	fi
	if [ -n "${FSS_NODE_TOOL_PICKED:-}" ];then
		echo_date "节点数据升级将优先使用 node-tool：${FSS_NODE_TOOL_PICKED}"
		local NODE_TOOL_VERSION_OUTPUT=""
		local NODE_TOOL_MIN_VERSION="0.1.8"
		NODE_TOOL_VERSION_OUTPUT="$("${FSS_NODE_TOOL_PICKED}" version 2>&1)"
		local NODE_TOOL_VERSION_RC="$?"
		if [ "${NODE_TOOL_VERSION_RC}" != "0" ];then
			NODE_TOOL_VERSION_OUTPUT="$(env -i PATH="/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin" "${FSS_NODE_TOOL_PICKED}" version 2>&1)"
			NODE_TOOL_VERSION_RC="$?"
			if [ "${NODE_TOOL_VERSION_RC}" = "0" ];then
				FSS_NODE_TOOL_CLEAN_ENV=1
				export FSS_NODE_TOOL_CLEAN_ENV
				echo_date "node-tool 版本：${NODE_TOOL_VERSION_OUTPUT}（安装环境较大，迁移时使用干净环境执行）"
			else
				echo_date "node-tool 版本探测失败（退出码 ${NODE_TOOL_VERSION_RC}），后续将自动回退 shell 迁移流程。"
				if [ -n "${NODE_TOOL_VERSION_OUTPUT}" ];then
					echo_date "node-tool 版本探测输出：${NODE_TOOL_VERSION_OUTPUT}"
				fi
				unset FSS_NODE_TOOL_PICKED
				unset FSS_NODE_TOOL_TRUST_PICKED
				unset FSS_NODE_TOOL_CLEAN_ENV
			fi
		else
			echo_date "node-tool 版本：${NODE_TOOL_VERSION_OUTPUT}"
		fi
		if [ -n "${FSS_NODE_TOOL_PICKED:-}" ] && ! version_ge "${NODE_TOOL_VERSION_OUTPUT}" "${NODE_TOOL_MIN_VERSION}";then
			echo_date "node-tool 版本低于 ${NODE_TOOL_MIN_VERSION}，旧版 schema1 迁移可能丢失默认字段，回退 shell 迁移流程。"
			unset FSS_NODE_TOOL_PICKED
			unset FSS_NODE_TOOL_TRUST_PICKED
			unset FSS_NODE_TOOL_CLEAN_ENV
		fi
	fi
	local STORAGE_SCHEMA_BEFORE="$(fss_detect_storage_schema 2>/dev/null)"
	fss_auto_migrate_if_needed 1 report_install_migration_progress
	case "$?" in
	0)
		if [ "$(dbus get fss_data_schema)" = "2" ];then
			echo_date "节点数据已经升级到 schema 2 存储。"
		fi
		;;
	2)
		if [ "$(fss_detect_storage_schema 2>/dev/null)" != "2" ];then
			fss_mark_native_schema2_storage >/dev/null 2>&1 || true
		fi
		;;
	*)
		echo_date "节点数据升级到 schema 2 失败，保留旧版节点结构。"
		;;
	esac

	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ];then
		local _need_secret_full=0
		local _need_anytls_scan=0
		if [ "${STORAGE_SCHEMA_BEFORE}" != "2" ];then
			if [ "$(dbus get fss_data_secret_mode 2>/dev/null)" = "raw" ];then
				echo_date "schema1 -> schema2 升级已使用 raw 密码字段，跳过密码字段二次校正。"
			else
				_need_secret_full=1
			fi
		elif [ "${FORCE_SCHEMA2_SECRET_NORMALIZE}" = "1" ]; then
			_need_secret_full=1
		fi
		[ "$(dbus get fss_data_anytls_pass_raw 2>/dev/null)" = "1" ] || _need_anytls_scan=1

		if [ "${_need_secret_full}" = "1" ] || [ "${_need_anytls_scan}" = "1" ]; then
			local _nt_bin="$(fss_pick_node_tool 2>/dev/null)"
			if [ -n "${_nt_bin}" ] && fss_node_tool_supports_command "${_nt_bin}" "normalize-secrets"; then
				local _ns_args=""
				if [ "${_need_secret_full}" = "1" ]; then
					[ "${FORCE_SCHEMA2_SECRET_NORMALIZE}" = "1" ] && _ns_args="--force"
				else
					_ns_args="--anytls-only"
				fi
				local _ns_out=""
				_ns_out="$("${_nt_bin}" normalize-secrets ${_ns_args} 2>/dev/null)" && {
					echo_date "node-tool 密码字段校正完成：${_ns_out}"
				} || {
					[ "${_need_secret_full}" = "1" ] && normalize_schema2_secret_fields_after_install "旧版 schema2 数据纠偏" "${FORCE_SCHEMA2_SECRET_NORMALIZE}"
					[ "${_need_anytls_scan}" = "1" ] && normalize_schema2_anytls_pass_after_install "旧版 AnyTLS 数据纠偏" && dbus set fss_data_anytls_pass_raw=1
				}
			else
				if [ "${_need_secret_full}" = "1" ]; then
					normalize_schema2_secret_fields_after_install "旧版 schema2 数据纠偏" "${FORCE_SCHEMA2_SECRET_NORMALIZE}"
				fi
				if [ "${_need_anytls_scan}" = "1" ]; then
					normalize_schema2_anytls_pass_after_install "旧版 AnyTLS 数据纠偏"
					dbus set fss_data_anytls_pass_raw=1
				fi
			fi
		fi
	fi

	if [ -n "${MIGRATED_SUB_PROFILES}" ]; then
		echo_date "旧版订阅地址已迁移为 ${MIGRATED_SUB_PROFILES} 个独立订阅配置。"
	fi

	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] && [ "$(dbus get fss_data_source_meta_repaired 2>/dev/null)" != "1" ];then
		echo_date "检查旧版订阅节点来源归属..."
		local repaired_sub_nodes="$(fss_repair_legacy_subscribe_source_meta 2>/dev/null)"
		if [ "${repaired_sub_nodes:-0}" -gt 0 ] 2>/dev/null;then
			echo_date "已修复 ${repaired_sub_nodes} 个旧版订阅节点的来源归属。"
		fi
		dbus set fss_data_source_meta_repaired=1
	fi

	if [ "${FORCE_LEGACY_CACHE_RESET}" = "1" ];then
		echo_date "检测到旧版 fancyss（${OLD_VER} < 3.6.0），强制清理节点配置缓存和 webtest 缓存..."
		invalidate_runtime_caches_after_install
		echo_date "重建节点运行缓存..."
		fss_refresh_node_json_cache >/dev/null 2>&1 || true
	else
		echo_date "刷新节点运行缓存..."
		invalidate_runtime_caches_after_install
		fss_refresh_node_json_cache >/dev/null 2>&1 || true
	fi

	# dbus value
	echo_date "设置插件安装参数..."
	local _dbus_prefix="" _clean_path="/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin"
	[ "${FSS_NODE_TOOL_CLEAN_ENV:-0}" = "1" ] && _dbus_prefix="env -i PATH=${_clean_path}"
	_install_dbus_set() {
		${_dbus_prefix} dbus set "$1=$2" >/dev/null 2>&1 || env -i PATH="${_clean_path}" dbus set "$1=$2" >/dev/null 2>&1
	}
	_install_dbus_set "ss_basic_version_local" "${PLVER}" || true
	_install_dbus_set "softcenter_module_${module}_version" "${PLVER}" || true
	_install_dbus_set "softcenter_module_${module}_install" "4" || true
	_install_dbus_set "softcenter_module_${module}_name" "${module}" || true
	_install_dbus_set "softcenter_module_${module}_title" "${TITLE_NEW}" || true
	_install_dbus_set "softcenter_module_${module}_description" "${DESCR}" || true

	local _reg_local="" _reg_sc=""
	_reg_local="$(${_dbus_prefix} dbus get ss_basic_version_local 2>/dev/null || env -i PATH="${_clean_path}" dbus get ss_basic_version_local 2>/dev/null || true)"
	_reg_sc="$(${_dbus_prefix} dbus get "softcenter_module_${module}_version" 2>/dev/null || env -i PATH="${_clean_path}" dbus get "softcenter_module_${module}_version" 2>/dev/null || true)"
	if [ "${_reg_local}" != "${PLVER}" ] || [ "${_reg_sc}" != "${PLVER}" ]; then
		[ -n "${fss_checkpoint:-}" ] || handle_websocketd_after_install
		echo_date "❌ 插件文件已更新至 ${PLVER}，但 DBus/软件中心版本登记校验失败（local=${_reg_local:-空}，softcenter=${_reg_sc:-空}）！"
		echo_date "请检查 skipd/DBus 状态并查看 /tmp/upload/ss_log.txt 后重新执行安装。"
		exit_install 1
	fi

	# finish
	echo_date "${TITLE_NEW}插件文件安装与版本登记成功（${PLVER}）！"

	# restart
	if [ "${ENABLE}" = "1" ] && [ -f "/koolshare/ss/ssconfig.sh" ];then
		echo_date "重启科学上网插件..."
		fss_activating=1
		if sh /koolshare/ss/ssconfig.sh restart 5>&- &&
			{ [ -z "${fss_checkpoint:-}" ] || [ "$(dbus get ss_basic_status)" = 1 ]; }; then
			fss_retire_old_routing || { echo_date "高级分流档案核验或旧配置清理失败，正在回滚。"; exit_install 1; }
			restart_status_runtime_async
			handle_websocketd_after_install
			echo_date "更新完毕，请等待网页自动刷新！"
			exit_install
		else
			local _restart_rc=$?
			[ -n "${fss_checkpoint:-}" ] || handle_websocketd_after_install
			echo_date "⚠️ 插件文件与版本已更新至 ${PLVER}，但服务恢复启动失败（rc=${_restart_rc}）！"
			echo_date "请查看 /tmp/upload/ss_log.txt 定位原因，并在插件页面手动点击【保存&应用】恢复运行。"
			exit_install 1
		fi
	else
		fss_retire_old_routing || { echo_date "高级分流档案核验或旧配置清理失败，正在回滚。"; exit_install 1; }
		handle_websocketd_after_install
		echo_date "更新完毕（插件原为关闭状态，保持停用），请等待网页自动刷新！"
		exit_install
	fi
}

install(){
	get_model
	get_fw_type
	platform_test
	install_now
}

install
