#!/bin/sh
# Resolve jq in the same order as the software centre PATH. Some BusyBox
# shells lack command -v and print "not found" on stdout for type.
fss_pick_jq_bin() {
	local bin=/koolshare/bin/jq
	if [ ! -f "$bin" ] || [ ! -x "$bin" ]; then
		bin=$(command -v jq 2>/dev/null || which jq 2>/dev/null) || return 1
	fi
	[ -f "$bin" ] && [ -x "$bin" ] && printf '%s\n' "$bin"
}

fss_jq_usable() {
	local parsed
	[ -f "$1" ] && [ -x "$1" ] && parsed=$("$1" -nr '1 + 1' 2>/dev/null) && [ "$parsed" = 2 ]
}

fss_prepare_jq() {
	local bin
	bin=$(fss_pick_jq_bin) && fss_jq_usable "$bin"
}

FSS_JQ_HINT='准备工作：缺少可运行的 jq，请在软件中心覆盖安装当前平台的 fancyss 后重试。'

fss_jq_diag_reason() {
	local bin=""
	if [ -L /koolshare/bin/jq ] && [ ! -e /koolshare/bin/jq ]; then
		printf '%s\n' '/koolshare/bin/jq 符号链接失效（目标文件不存在，可能因固件升级后系统内置 jq 缺失）'
		return 0
	fi
	bin=$(fss_pick_jq_bin 2>/dev/null || true)
	if [ -n "$bin" ]; then
		printf '%s\n' "检测到 ${bin} 但无法正常运行（可能文件损坏、权限异常或与当前固件架构/动态库不兼容）"
	else
		printf '%s\n' '系统与 /koolshare/bin 均未找到可执行的 jq（可能被其他插件误删，或升级固件后固件未内置 jq）'
	fi
}

# Backend failsafe when jq is missing or broken on plugin start/restart:
# emit a clear warning, run a 5-second countdown, disable and cleanly stop the plugin without calling jq.
fss_jq_missing_close_in_five() {
	local reason="" sec="${FSS_JQ_COUNTDOWN_SEC:-5}" standalone=0 log_file="/tmp/upload/ss_log.txt"
	case "$sec" in ''|*[!0-9]*) sec=5 ;; esac
	if [ -z "${FSS_APPLY_RESULT:-}" ]; then
		standalone=1
		[ -d "${log_file%/*}" ] && : >"$log_file" 2>/dev/null || log_file=""
	fi
	_jq_log() {
		local line=""
		if type echo_date >/dev/null 2>&1; then
			line=$(echo_date "$1")
		else
			line="【$(TZ=UTC-8 date '+%Y%m%d %H:%M:%S' 2>/dev/null || date '+%Y%m%d %H:%M:%S')】: $1"
		fi
		if [ "$standalone" = 1 ]; then
			printf '%s\n' "$line" >&2
			[ -n "$log_file" ] && printf '%s\n' "$line" >>"$log_file" 2>/dev/null || :
		else
			printf '%s\n' "$line"
		fi
	}

	reason=$(fss_jq_diag_reason)
	_jq_log "======================= 梅林固件 - 【科学上网】 ========================"
	_jq_log ""
	_jq_log "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
	_jq_log "+ 检测到系统缺少或无法正常运行 jq！                             +"
	_jq_log "+ jq 为【科学上网】插件核心依赖，缺失或损坏将导致插件无法工作。  +"
	_jq_log "+ 原因：${reason}"
	_jq_log "+ 请前往软件中心覆盖安装当前平台的 fancyss 离线包以补回 jq！     +"
	_jq_log "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
	_jq_log "$FSS_JQ_HINT"
	if [ "$sec" -gt 0 ]; then
		_jq_log "插件将在 ${sec} 秒后自动关闭！！"
		while [ "$sec" -gt 0 ]; do
			_jq_log "${sec}"
			sleep 1
			sec=$((sec - 1))
		done
	fi
	_jq_log "正在自动关闭【科学上网】插件..."
	dbus set ss_basic_enable=0 >/dev/null 2>&1 || :
	dbus set ss_basic_status=0 >/dev/null 2>&1 || :
	if [ -f /koolshare/ss/ssconfig.sh ]; then
		/bin/sh /koolshare/ss/ssconfig.sh stop >/dev/null 2>&1 || :
	fi
	_jq_log "【科学上网】插件已完全关闭！！请覆盖安装 fancyss 补回 jq 后再重新启用。"
	_jq_log ""
	_jq_log "======================= 梅林固件 - 【科学上网】 ========================"
	if [ "$standalone" = 1 ] && [ -n "$log_file" ]; then
		printf 'XU6J03M6\n' >>"$log_file" 2>/dev/null || :
	fi
}
