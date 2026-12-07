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
