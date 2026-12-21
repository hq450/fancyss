#!/bin/sh
# Shared launch entry points. Only the private B09 caller passes --cold-trial.

fss_shunt_xray_stamp() {
	if [ "${1:-}" = --cold-trial ]; then
		[ "${FSS_SHUNT_TRIAL:-0}" = 1 ] || return 64
		cold_fss_shunt_xray_stamp
		return $?
	fi
	local current_id="${1:-${ssconf_basic_node:-}}"
	local cfg_ts="" bins=""
	cfg_ts="$(fss_get_node_config_ts 2>/dev/null || echo 0)"
	[ -x /koolshare/bin/anytls-zig ] && bins="${bins}a"
	[ -x /koolshare/bin/tuic-client ] && bins="${bins}t"
	[ -x /koolshare/bin/rss-local ] && bins="${bins}r"
	{
		printf 'shunt_rev=%s\n' "${FSS_SHUNT_CACHE_GEN_REV:-}"
		printf 'id=%s\ncfg_ts=%s\nbins=%s\n' "${current_id}" "${cfg_ts}" "${bins}"
		printf 'rules=%s\ndef=%s\npresets=%s\ningress=%s\n' \
			"${ss_basic_shunt_rules:-}" \
			"${ss_basic_shunt_default_node:-}" \
			"${ss_basic_shunt_custom_presets:-}" \
			"${ss_basic_shunt_ingress_mode:-}"
		ls -l /koolshare/bin/xray /koolshare/ss/rules_ng2/dat/geosite.dat /koolshare/ss/rules_ng2/dat/geoip.dat 2>/dev/null
	} | md5sum | awk '{print $1}'
}

creat_shunt_json() {
	if [ "${1:-}" = --cold-trial ]; then
		[ "${FSS_SHUNT_TRIAL:-0}" = 1 ] || return 64
		cold_creat_shunt_json
		return $?
	fi
	local current_id=""
	local shunt_config="/koolshare/ss/xray.json"
	local stamp_file="/tmp/.fss_shunt_xray.stamp"
	local cur_stamp="" saved_stamp=""

	current_id="$(fss_shunt_get_default_node_id)"
	[ -n "${current_id}" ] || current_id="${ssconf_basic_node}"
	cur_stamp="$(fss_shunt_xray_stamp "${current_id}")"
	[ -r "${stamp_file}" ] && read -r saved_stamp < "${stamp_file}" 2>/dev/null || true

	if [ "${shunt_hot_restart:-0}" = "1" ] && [ -n "${cur_stamp}" ] && [ "${cur_stamp}" = "${saved_stamp}" ] &&
		[ -s "${shunt_config}" ] && [ -s "${FSS_SHUNT_RUNTIME_PROXY_FILE:-/tmp/ss_shunt_proxy.txt}" ] &&
		[ -s "/tmp/fancyss_shunt/runtime.meta" ] &&
		[ -n "${shunt_prev_xray_json:-}" ] && cmp -s "${shunt_prev_xray_json}" "${shunt_config}"; then
		echo_date "[hot-reload] 分流规则与节点配置未变化，复用现有${shunt_config}并跳过重复校验。"
		return 0
	fi

	echo_date "创建xray分流配置文件到${shunt_config}"
	rm -f /koolshare/ss/start-obfs.sh >/dev/null 2>&1
	rm -f "${shunt_config}"
	fss_shunt_build_xray_config "${shunt_config}" "${current_id}" || {
		rm -f "${stamp_file}" >/dev/null 2>&1
		echo_date "错误：xray分流配置生成失败，请检查兜底节点和分流规则设置。"
		close_in_five flag
	}
	[ -n "${cur_stamp}" ] && printf '%s\n' "${cur_stamp}" > "${stamp_file}"
	if [ "${shunt_hot_restart:-0}" = "1" ] && [ -n "${shunt_prev_xray_json:-}" ] &&
		shunt_configs_equivalent "${shunt_prev_xray_json}" "${shunt_config}"; then
		echo_date "[hot-reload] 新生成的xray分流配置与当前运行配置一致，跳过重复启动。"
		return 0
	fi
}

FSS_XRAY_START_LOG="/tmp/fss_xray_start.log"
FSS_XRAY_LAUNCH_PID=""
FSS_XRAY_LAUNCH_CONF="/koolshare/ss/xray.json"

start_xray_launch() {
	if [ "${1:-}" = --cold-trial ]; then
		[ "${FSS_SHUNT_TRIAL:-0}" = 1 ] || return 64
		cold_start_xray_launch
		return $?
	fi
	local conf="${1:-/koolshare/ss/xray.json}"
	local msg="${2:-开启Xray主进程...}"
	local skip_sidecars="${3:-0}"
	# xray start
	if [ "${skip_sidecars}" != "1" ] && [ "$(get_runtime_proxy_mode)" = "7" ]; then
		if type fss_shunt_start_anytls_sidecar >/dev/null 2>&1; then
			fss_shunt_start_anytls_sidecar || echo_date "⚠️anytls-zig 分流旁路启动失败，AnyTLS 分流节点可能不可用。"
		fi
		if type fss_shunt_start_protocol_sidecars >/dev/null 2>&1; then
			fss_shunt_start_protocol_sidecars || echo_date "⚠️部分 TUIC/SSR 分流旁路启动失败，对应分流节点可能不可用。"
		fi
	fi
	echo_date "${msg}"
	cd /koolshare/bin
	local xray_asset_dir=""
	if [ "$(get_runtime_proxy_mode)" = "7" ] && type fss_shunt_xray_asset_dir >/dev/null 2>&1; then
		xray_asset_dir="$(fss_shunt_xray_asset_dir 2>/dev/null || true)"
	fi
	rm -f "${FSS_XRAY_START_LOG}" >/dev/null 2>&1
	if [ -n "${xray_asset_dir}" ]; then
		env -i PATH="${PATH}" "xray.location.asset=${xray_asset_dir}" /koolshare/bin/xray run -c "${conf}" </dev/null >"${FSS_XRAY_START_LOG}" 2>&1 8>&- 9>&- &
	else
		env -i PATH="${PATH}" /koolshare/bin/xray run -c "${conf}" </dev/null >"${FSS_XRAY_START_LOG}" 2>&1 8>&- 9>&- &
	fi
	FSS_XRAY_LAUNCH_PID=$!
	FSS_XRAY_LAUNCH_CONF="${conf}"
}

wait_xray_ready() {
	if [ "${1:-}" = --cold-trial ]; then
		[ "${FSS_SHUNT_TRIAL:-0}" = 1 ] || return 64
		cold_wait_xray_ready
		return $?
	fi
	local conf="${1:-${FSS_XRAY_LAUNCH_CONF:-/koolshare/ss/xray.json}}"
	local rc=0 raw_out="" err_lines="" cpid="" cname=""
	fss_wait_service --bin xray --port 23456 --proto tcp --pid "${FSS_XRAY_LAUNCH_PID}" --soft
	rc=$?
	if [ "${rc}" = "0" ]; then
		rm -f "${FSS_XRAY_START_LOG}" >/dev/null 2>&1
		return 0
	fi
	if [ "${rc}" = "2" ]; then
		wait "${FSS_XRAY_LAUNCH_PID}" >/dev/null 2>&1 || true
	fi
	raw_out="$(cat "${FSS_XRAY_START_LOG}" 2>/dev/null || true)"
	# Auto-strip unsupported fingerprint for older Xray cores and retry once.
	if printf '%s\n' "${raw_out}" | grep -Fq "does not support fingerprint"; then
		echo_date "检测到当前Xray-core版本不支持fingerprint，自动移除后重试启动..."
		run jq 'del(.. | .fingerprint?)' "${conf}" | run sponge "${conf}"
		start_xray_launch "${conf}" "重新开启Xray主进程..." 1
		fss_wait_service --bin xray --port 23456 --proto tcp --pid "${FSS_XRAY_LAUNCH_PID}" --soft
		rc=$?
		if [ "${rc}" = "0" ]; then
			rm -f "${FSS_XRAY_START_LOG}" >/dev/null 2>&1
			return 0
		fi
		[ "${rc}" = "2" ] && wait "${FSS_XRAY_LAUNCH_PID}" >/dev/null 2>&1 || true
		raw_out="$(cat "${FSS_XRAY_START_LOG}" 2>/dev/null || true)"
	fi
	if [ "${rc}" = "2" ]; then
		echo_date "❌ Xray 进程启动失败（配置错误或异常退出）！"
	else
		echo_date "❌ Xray 未能在规定时间内监听端口 23456，请检查配置及端口占用！"
		if [ -x /koolshare/bin/proc-tool ]; then
			local _owners="" _oport="" _opid="" _ocomm="" _summary=""
			_owners="$(/koolshare/bin/proc-tool owners --proto tcp --ports 23456 2>/dev/null || true)"
			if [ -n "${_owners}" ]; then
				_summary="$(printf '%s\n' "${_owners}" | while read -r _oport _opid; do
					[ -n "${_opid}" ] || continue
					_ocomm=""
					[ -r "/proc/${_opid}/comm" ] && IFS= read -r _ocomm < "/proc/${_opid}/comm" 2>/dev/null || true
					if [ -n "${_ocomm}" ]; then
						printf '%s(pid %s) ' "${_ocomm}" "${_opid}"
					else
						printf 'pid %s ' "${_opid}"
					fi
				done)"
				[ -n "${_summary}" ] && echo_date "端口 23456 占用信息：${_summary% }"
			fi
		fi
		[ -n "${FSS_XRAY_LAUNCH_PID}" ] && kill "${FSS_XRAY_LAUNCH_PID}" >/dev/null 2>&1 || true
	fi
	err_lines="$(printf '%s\n' "${raw_out}" | grep -Ev '^(Xray [0-9]|A unified platform for anti-censorship\.|[0-9]{4}/[0-9]{2}/[0-9]{2} .* \[Info\] infra/conf/serial: Reading config:|$)' | tail -n 8)"
	if [ -n "${err_lines}" ]; then
		printf '%s\n' "${err_lines}" | while IFS= read -r _eline; do
			[ -n "${_eline}" ] && echo_date "Xray 报错：${_eline}"
		done
	fi
	log_xray_conf_test_failure "${raw_out}"
	rm -f "${FSS_XRAY_START_LOG}" "${conf}" /tmp/.fss_shunt_xray.stamp >/dev/null 2>&1
	close_in_five flag
	return 1
}
