#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center
# Provides structured JSON diagnostics (json lite | json net | json probe)
# for the Web UI dashboard and clean human-readable output for SSH/CLI.

PATH="/koolshare/bin:/koolshare/scripts:/bin:/sbin:/usr/bin:/usr/sbin:${PATH}"
export PATH

. /koolshare/scripts/ss_admin_policy.sh
case "$#:$1:${2:-}" in
0::|1:ws:) ;;
2:json:lite|2:json:net|2:json:probe) ;;
*)
	fss_admin_uint "$1" && [ "$#" = 1 ] || { fss_admin_uint "$1" && fss_admin_reject_rpc "$1"; exit 1; }
	;;
esac

_now_uptime() {
	local u=""
	read -r u _ </proc/uptime 2>/dev/null || u="0"
	printf '%s' "${u:-0}"
}

_elapsed_ms() {
	awk -v s="${1:-0}" -v e="${2:-0}" 'BEGIN{d=int((e-s)*1000+0.5); if(d<0)d=0; print d}'
}

_safe_uint() {
	case "${1:-}" in
	''|*[!0-9]*) echo "${2:-0}" ;;
	*) echo "$1" ;;
	esac
}

_chain_exists() {
	"$1" -t "$2" -S "$3" >/dev/null 2>&1
}

_list_shadow_chains() {
	"$1" -t "$2" -S 2>/dev/null | awk -v p="$3" '$1 == "-N" && $2 ~ ("^" p "($|_)") {print $2}'
}

_collect_xtables_json() {
	local tool="$1" prefix="$2"
	local tables="nat mangle filter"
	local t="" chain="" builtins="" chains="" dump=""
	type "$tool" >/dev/null 2>&1 || { printf '[]'; return 0; }

	{
		for t in $tables; do
			case "$t" in
			nat) builtins="PREROUTING OUTPUT" ;;
			mangle) builtins="PREROUTING OUTPUT POSTROUTING" ;;
			filter) builtins="FORWARD" ;;
			esac
			if [ "$t" = "filter" ] && ! _chain_exists "$tool" filter "$prefix"; then
				continue
			fi
			if [ "$t" = "mangle" ] && ! _chain_exists "$tool" mangle "$prefix"; then
				continue
			fi
			chains=""
			for chain in $builtins; do
				_chain_exists "$tool" "$t" "$chain" && chains="${chains} ${chain}"
			done
			for chain in $(_list_shadow_chains "$tool" "$t" "$prefix"); do
				case " ${chains} " in
				*" ${chain} "*) continue ;;
				esac
				chains="${chains} ${chain}"
			done
			for chain in $chains; do
				dump="$("$tool" -nvL "$chain" -t "$t" 2>/dev/null || true)"
				[ -n "$dump" ] || continue
				printf '__CHAIN__\t%s\t%s\n' "$t" "$chain"
				printf '%s\n' "$dump"
			done
		done
	} | jq -Rsc '
		split("__CHAIN__\t") | .[1:] | map(
			split("\n") as $rows |
			(($rows[0] // "") | split("\t")) as $tc |
			($rows[1] // "") as $hdr |
			($rows[2:] | map(select(length > 0 and (test("^\\s*pkts\\s+bytes") | not)))) as $rules |
			([$hdr | capture("policy (?<p>[A-Z]+)").p][0] // "") as $pol |
			([$hdr | capture("(?<n>[0-9]+[KMG]?) packets").n][0] // "0") as $pkts |
			([$rules[] | select(test("^\\s*[1-9][0-9]*(\\.[0-9]+)?[KMG]?\\s"))] | length) as $act |
			{
				table: ($tc[0] // ""),
				chain: ($tc[1] // ""),
				policy: $pol,
				packets: $pkts,
				activeRules: $act,
				totalRules: ($rules | length),
				lines: $rules
			}
		)
	' 2>/dev/null || printf '[]'
}

_collect_ipsets_json() {
	type ipset >/dev/null 2>&1 || { printf '[]'; return 0; }
	ipset list -t 2>/dev/null | awk '
		/^Name:/ {
			if (name != "") {
				printf "%s\t%s\t%s\t%d\t%d\t%d\n", name, type, fam, entries+0, mem+0, refs+0
			}
			name = $2; type = ""; fam = "inet"; entries = 0; mem = 0; refs = 0
			next
		}
		/^Type:/ { type = $2; next }
		/^Header:/ {
			if (index($0, "family inet6") > 0) fam = "inet6"
			else fam = "inet"
			next
		}
		/^Size in memory:/ { mem = $4 + 0; next }
		/^References:/ { refs = $2 + 0; next }
		/^Number of entries:/ { entries = $4 + 0; next }
		END {
			if (name != "") {
				printf "%s\t%s\t%s\t%d\t%d\t%d\n", name, type, fam, entries+0, mem+0, refs+0
			}
		}
	' | jq -Rsc '
		split("\n") | map(select(length > 0) | split("\t") | {
			name: .[0],
			type: (.[1] // ""),
			family: (.[2] // "inet"),
			entries: ((.[3] // "0") | tonumber? // 0),
			memBytes: ((.[4] // "0") | tonumber? // 0),
			references: ((.[5] // "0") | tonumber? // 0)
		})
	' 2>/dev/null || printf '[]'
}

_check_tproxy_policy_route() {
	local fam="$1" rules="" tbl="" t=""
	rules="$(ip "-$fam" rule show 2>/dev/null || true)"
	tbl="$(printf '%s\n' "$rules" | awk '
		/from all fwmark 0x0*7([[:space:]]|\/)/ {
			for (i=1; i<=NF; i++) {
				if (($i == "lookup" || $i == "table") && (i+1) <= NF && $(i+1) ~ /^[0-9]+$/) {
					print $(i+1)
				}
			}
		}
	')"
	for t in $tbl; do
		if ip "-$fam" route show table "$t" 2>/dev/null | grep -q 'local .*dev lo'; then
			return 0
		fi
	done
	return 1
}

_collect_policy_routes_json() {
	local v4_rules="" v6_rules=""
	local t="" rt="" tables_seen="" tables_json="[]"

	v4_rules="$(ip -4 rule show 2>/dev/null || true)"
	v6_rules="$(ip -6 rule show 2>/dev/null || true)"

	tables_seen="$(printf '%s\n%s\n' "$v4_rules" "$v6_rules" | awk '
		/fwmark/ {
			for (i=1; i<=NF; i++) {
				if (($i == "lookup" || $i == "table") && (i+1) <= NF && $(i+1) ~ /^[0-9]+$/) {
					t = $(i+1) + 0
					if (t >= 100 && t <= 999) print t
				}
			}
		}
	' | sort -nu)"
	case " $(echo "$tables_seen" | tr '\n' ' ') " in
	*" 346 "*) ;;
	*) tables_seen="$(printf '346\n%s\n' "$tables_seen" | awk 'NF' | sort -nu)" ;;
	esac

	tables_json="$({
		for t in $tables_seen; do
			rt="$(ip -4 route show table "$t" 2>/dev/null | sed '/^[[:space:]]*$/d' || true)"
			if [ -n "$rt" ]; then
				printf '__TBL__\tipv4\t%s\n%s\n' "$t" "$rt"
			fi
			rt="$(ip -6 route show table "$t" 2>/dev/null | sed '/^[[:space:]]*$/d' || true)"
			if [ -n "$rt" ]; then
				printf '__TBL__\tipv6\t%s\n%s\n' "$t" "$rt"
			fi
		done
	} | jq -Rsc '
		split("__TBL__\t") | .[1:] | map(
			split("\n") as $r |
			(($r[0] // "") | split("\t")) as $ft |
			{
				family: ($ft[0] // "ipv4"),
				table: ($ft[1] // ""),
				lines: ($r[1:] | map(select(length > 0)))
			}
		)
	' 2>/dev/null || printf '[]')"
	[ -n "$tables_json" ] || tables_json='[]'

	jq -cn \
		--arg v4 "$v4_rules" \
		--arg v6 "$v6_rules" \
		--argjson tables "$tables_json" '
		{
			ipv4Rules: ($v4 | split("\n") | map(select(length>0))),
			ipv6Rules: ($v6 | split("\n") | map(select(length>0))),
			tables: $tables
		}'
}

cmd_json_net() {
	local t0="" t1="" elapsed=0
	local ipsets_json="[]" routes_json='{}' ipt4_json="[]" ipt6_json="[]"
	local v6_en="" v6_def=0
	t0="$(_now_uptime)"
	v6_en="$(dbus get ss_basic_proxy_ipv6 2>/dev/null || true)"
	[ -f /tmp/.fss_ipv6_proxy_deferred ] && v6_def=1

	ipsets_json="$(_collect_ipsets_json)"
	[ -n "$ipsets_json" ] || ipsets_json='[]'
	routes_json="$(_collect_policy_routes_json)"
	[ -n "$routes_json" ] || routes_json='{}'
	ipt4_json="$(_collect_xtables_json iptables SHADOWSOCKS)"
	[ -n "$ipt4_json" ] || ipt4_json='[]'
	if { [ "$v6_en" = "1" ] && [ "$v6_def" != "1" ]; } || _chain_exists ip6tables nat SHADOWSOCKS6 || _chain_exists ip6tables mangle SHADOWSOCKS6; then
		ipt6_json="$(_collect_xtables_json ip6tables SHADOWSOCKS6)"
		[ -n "$ipt6_json" ] || ipt6_json='[]'
	fi

	t1="$(_now_uptime)"
	elapsed="$(_elapsed_ms "$t0" "$t1")"
	jq -cn \
		--argjson gen "$(date +%s 2>/dev/null || echo 0)" \
		--argjson ms "$(_safe_uint "$elapsed" 0)" \
		--argjson ipsets "$ipsets_json" \
		--argjson routes "$routes_json" \
		--argjson ipt4 "$ipt4_json" \
		--argjson ipt6 "$ipt6_json" '
		{
			ok: true,
			schemaVersion: 2,
			generatedAt: $gen,
			elapsedMs: $ms,
			ipsets: $ipsets,
			policyRoutes: $routes,
			iptablesV4: $ipt4,
			iptablesV6: $ipt6
		}'
}

cmd_json_probe() {
	local t0="" t1="" elapsed=0 p0="" p1="" pms=0
	local enabled="" dns_plan="" pid="" rc=0 ans="" rows=""
	t0="$(_now_uptime)"

	enabled="$(dbus get ss_basic_enable 2>/dev/null || echo 0)"
	dns_plan="$(dbus get ss_basic_dns_plan 2>/dev/null || echo 1)"

	_add_p() {
		rows="${rows}${1}	${2}	${3}	${4}	${5}	${6}
"
	}

	# 1. Local SOCKS5 listener (127.0.0.1:23456)
	p0="$(_now_uptime)"
	if [ "$enabled" != "1" ]; then
		_add_p "socks" "本地 SOCKS5 入口" "127.0.0.1:23456" "skip" 0 "插件未启用"
	else
		pid="$(/koolshare/bin/proc-tool named-listener --proto tcp --ports 23456 --bins 'xray,v2ray,naive,tuic-client,anytls-zig,rss-local' --bind local4 2>/dev/null || true)"
		p1="$(_now_uptime)"; pms="$(_elapsed_ms "$p0" "$p1")"
		if [ -n "$pid" ]; then
			_add_p "socks" "本地 SOCKS5 入口" "127.0.0.1:23456" "ok" "$pms" "监听正常 (PID ${pid})"
		else
			_add_p "socks" "本地 SOCKS5 入口" "127.0.0.1:23456" "err" "$pms" "未检测到 23456 TCP 监听"
		fi
	fi

	# 2. Xray gRPC API (127.0.0.1:10085)
	p0="$(_now_uptime)"
	if [ "$enabled" != "1" ]; then
		_add_p "xray_api" "Xray gRPC API" "127.0.0.1:10085" "skip" 0 "插件未启用"
	elif ! pidof xray >/dev/null 2>&1; then
		_add_p "xray_api" "Xray gRPC API" "127.0.0.1:10085" "skip" 0 "当前未使用 Xray 核心"
	elif [ -x /koolshare/bin/xapi-tool ]; then
		if [ -x /koolshare/bin/timeout-zig ]; then
			/koolshare/bin/timeout-zig 3 /koolshare/bin/xapi-tool routing-list-rule --server 127.0.0.1:10085 >/dev/null 2>&1
			rc=$?
		else
			/koolshare/bin/xapi-tool routing-list-rule --server 127.0.0.1:10085 >/dev/null 2>&1
			rc=$?
		fi
		p1="$(_now_uptime)"; pms="$(_elapsed_ms "$p0" "$p1")"
		if [ "$rc" = "0" ]; then
			_add_p "xray_api" "Xray gRPC API" "127.0.0.1:10085" "ok" "$pms" "gRPC 路由查询响应正常"
		else
			_add_p "xray_api" "Xray gRPC API" "127.0.0.1:10085" "err" "$pms" "无法连接或调用超时 (rc=${rc})"
		fi
	else
		_add_p "xray_api" "Xray gRPC API" "127.0.0.1:10085" "warn" 0 "缺少 xapi-tool"
	fi

	# 3. Local DNS Engine (127.0.0.1:1053)
	p0="$(_now_uptime)"
	local dns_name="ChinaDNS-NG"
	[ "$dns_plan" = "2" ] && dns_name="SmartDNS"
	if [ "$enabled" != "1" ]; then
		_add_p "dns" "本地 DNS 引擎 (${dns_name})" "127.0.0.1:1053" "skip" 0 "插件未启用"
	elif [ -x /koolshare/bin/dnsclient ]; then
		ans="$(/koolshare/bin/dnsclient -q -4 -p 1053 -t 2 -i 1 @127.0.0.1 www.baidu.com 2>/dev/null | head -n 1 || true)"
		p1="$(_now_uptime)"; pms="$(_elapsed_ms "$p0" "$p1")"
		if [ -n "$ans" ]; then
			_add_p "dns" "本地 DNS 引擎 (${dns_name})" "127.0.0.1:1053" "ok" "$pms" "实测解析 www.baidu.com 成功"
		else
			_add_p "dns" "本地 DNS 引擎 (${dns_name})" "127.0.0.1:1053" "err" "$pms" "1053 端口解析超时或无应答"
		fi
	else
		pid="$(/koolshare/bin/proc-tool named-listener --proto udp --ports 1053 --bins 'chinadns-ng,smartdns' --bind any 2>/dev/null || true)"
		p1="$(_now_uptime)"; pms="$(_elapsed_ms "$p0" "$p1")"
		if [ -n "$pid" ]; then
			_add_p "dns" "本地 DNS 引擎 (${dns_name})" "127.0.0.1:1053" "ok" "$pms" "端口监听正常 (PID ${pid})"
		else
			_add_p "dns" "本地 DNS 引擎 (${dns_name})" "127.0.0.1:1053" "err" "$pms" "未检测到 1053 UDP 监听"
		fi
	fi

	# 4. WebSocket channel (:803)
	p0="$(_now_uptime)"
	pid="$(/koolshare/bin/proc-tool named-listener --proto tcp --ports 803 --bins 'websocketd' --bind any 2>/dev/null || true)"
	p1="$(_now_uptime)"; pms="$(_elapsed_ms "$p0" "$p1")"
	if [ -n "$pid" ]; then
		_add_p "ws" "WebSocket 实时通道" ":803" "ok" "$pms" "websocketd 监听正常 (PID ${pid})"
	else
		_add_p "ws" "WebSocket 实时通道" ":803" "warn" "$pms" "未监听，前端将自动回退 HTTP /_api/"
	fi

	# 5. status-tool Unix socket
	p0="$(_now_uptime)"
	if [ "$enabled" != "1" ]; then
		_add_p "status_tool" "状态探测守护 (status-tool)" "/tmp/status-tool.sock" "skip" 0 "插件未启用"
	elif [ -S /tmp/status-tool.sock ]; then
		p1="$(_now_uptime)"; pms="$(_elapsed_ms "$p0" "$p1")"
		_add_p "status_tool" "状态探测守护 (status-tool)" "/tmp/status-tool.sock" "ok" "$pms" "控制套接字就绪"
	else
		p1="$(_now_uptime)"; pms="$(_elapsed_ms "$p0" "$p1")"
		_add_p "status_tool" "状态探测守护 (status-tool)" "/tmp/status-tool.sock" "warn" "$pms" "未检测到控制套接字（按需前台模式或未启动）"
	fi

	# Recent bounded error/warning excerpts for Issue reporting
	local plugin_errs="" xray_errs="" vnode_ev=""
	if [ -r /tmp/upload/ss_log.txt ]; then
		plugin_errs="$(grep -E '错误|失败|异常|警告|🛑|⚠️|❌|ERROR|WARN|refused|timeout|incompatible' /tmp/upload/ss_log.txt 2>/dev/null | tail -n 15 || true)"
		if [ -z "$plugin_errs" ]; then
			plugin_errs="$(tail -n 10 /tmp/upload/ss_log.txt 2>/dev/null | grep -v 'XU6J03M6' || true)"
		fi
	fi
	if [ -r /tmp/fancyss-debug/xray.log ]; then
		xray_errs="$(grep -iE 'error|warn|failed|reject|timeout|panic' /tmp/fancyss-debug/xray.log 2>/dev/null | tail -n 12 || true)"
	fi
	if [ -r /tmp/fancyss-vnode/events.log ]; then
		vnode_ev="$(tail -n 10 /tmp/fancyss-vnode/events.log 2>/dev/null || true)"
	fi

	t1="$(_now_uptime)"
	elapsed="$(_elapsed_ms "$t0" "$t1")"
	jq -cn \
		--argjson gen "$(date +%s 2>/dev/null || echo 0)" \
		--argjson ms "$(_safe_uint "$elapsed" 0)" \
		--arg rows "$rows" \
		--arg perr "$plugin_errs" \
		--arg xerr "$xray_errs" \
		--arg vev "$vnode_ev" '
		{
			ok: true,
			schemaVersion: 2,
			generatedAt: $gen,
			elapsedMs: $ms,
			probes: ($rows | split("\n") | map(select(length>0) | split("\t") | {
				id: .[0], name: .[1], endpoint: .[2], status: .[3],
				latencyMs: ((.[4] // "0") | tonumber? // 0), detail: (.[5] // "")
			})),
			recentLogs: {
				pluginErrors: ($perr | split("\n") | map(select(length>0))),
				xrayErrors: ($xerr | split("\n") | map(select(length>0))),
				vnodeEvents: ($vev | split("\n") | map(select(length>0)))
			}
		}'
}

# Fast paths for stage-2 views avoid sourcing ss_base.sh
if [ "$1" = "json" ] && [ "$2" = "net" ]; then
	cmd_json_net
	exit 0
fi
if [ "$1" = "json" ] && [ "$2" = "probe" ]; then
	cmd_json_probe
	exit 0
fi

# Stage-1 (json lite) and legacy/CLI text paths source ss_base.sh read-only
FSS_NODE_READONLY=1
FSS_BASE_SKIP_ACL_INIT=1
FSS_BASE_SKIP_SHUNT_SOURCE=1
. /koolshare/scripts/ss_base.sh
unset FSS_BASE_SKIP_ACL_INIT FSS_BASE_SKIP_SHUNT_SOURCE
[ -r /koolshare/scripts/ss_common_util.sh ] && . /koolshare/scripts/ss_common_util.sh

GET_MODE_NAME() {
	local m="${1:-${ss_basic_mode}}"
	case "${m}" in
	1) echo "GFWList 模式" ;;
	2) echo "大陆白名单模式" ;;
	3) echo "游戏模式" ;;
	5) echo "全局模式" ;;
	6) echo "回国模式" ;;
	7) echo "Xray 分流模式" ;;
	*) echo "模式 ${m:-未知}" ;;
	esac
}

GET_MODEL() {
	local ODMPID="$(nvram get odmpid 2>/dev/null)"
	local PRODUCTID="$(nvram get productid 2>/dev/null)"
	[ -n "${ODMPID}" ] && echo "${ODMPID}" || echo "${PRODUCTID:-Unknown}"
}

GET_FW_TYPE() {
	local KS_TAG="$(nvram get extendno 2>/dev/null | grep -E '_kool' || true)"
	if [ -d "/koolshare" ]; then
		if [ -n "${KS_TAG}" ]; then
			echo "koolshare 官改固件"
		else
			echo "koolshare 梅林改版固件"
		fi
	else
		if uname -o 2>/dev/null | grep -q Merlin; then
			echo "梅林原版固件"
		else
			echo "华硕官方固件"
		fi
	fi
}

GET_FW_VER() {
	local FIRMVER="$(nvram get firmver 2>/dev/null)"
	local BUILD="$(nvram get buildno 2>/dev/null)"
	local FWVER="$(nvram get extendno 2>/dev/null)"
	echo "${FIRMVER:+${FIRMVER}_}${BUILD}${FWVER:+_${FWVER}}"
}

GET_CURRENT_NODE_TYPE_ID() {
	local current_id="$(fss_get_current_node_id)"
	local current_type=""
	if [ -n "${current_id}" ]; then
		current_type="$(fss_get_node_field_plain "${current_id}" "type")"
	fi
	[ -n "${current_type}" ] || current_type="${ss_basic_type}"
	echo "${current_type}"
}

GET_PROXY_TOOL() {
	local m="${1:-${ss_basic_mode}}"
	if [ "${m}" = "7" ]; then
		echo "xray-core"
		return 0
	fi
	case "$(GET_CURRENT_NODE_TYPE_ID)" in
	0|3|4|5|8|10|11) echo "xray-core" ;;
	1) echo "shadowsocksR" ;;
	6) echo "naive" ;;
	7) echo "tuic" ;;
	9) echo "anytls-zig" ;;
	*) echo "xray-core" ;;
	esac
}

GET_TYPE_NAME() {
	case "$1" in
	0) echo "SS" ;;
	1) echo "SSR" ;;
	3) echo "VMess" ;;
	4) echo "Xray" ;;
	5) echo "Trojan" ;;
	6) echo "NaïveProxy" ;;
	7) echo "TUIC" ;;
	8) echo "Hysteria2" ;;
	9) echo "AnyTLS" ;;
	10) echo "Chain" ;;
	11) echo "Mieru" ;;
	*) echo "未知" ;;
	esac
}

GET_CURRENT_NODE_TYPE() {
	local current_type="$(GET_CURRENT_NODE_TYPE_ID)"
	case "${current_type}" in
	0)
		if [ "${ss_basic_ss_obfs}" = "http" ] || [ "${ss_basic_ss_obfs}" = "tls" ]; then
			echo "SS[obfs] 节点"
		else
			echo "SS 节点"
		fi
		;;
	3) echo "VMess 节点" ;;
	4)
		if [ "${ss_basic_xray_use_json}" = "1" ] || [ -n "${ss_basic_xray_json}" ]; then
			echo "Xray(JSON) 节点"
		elif [ -n "${ss_basic_xray_prot}" ]; then
			echo "${ss_basic_xray_prot} 节点"
		else
			echo "Xray 节点"
		fi
		;;
	9) echo "AnyTLS 节点" ;;
	10) echo "链式代理节点" ;;
	11) echo "Mieru 节点" ;;
	*) echo "$(GET_TYPE_NAME "${current_type}") 节点" ;;
	esac
}

GET_NODES_TYPE() {
	if [ -x "/koolshare/bin/node-tool" ]; then
		local node_tool_dist=""
		node_tool_dist="$(/koolshare/bin/node-tool stat --format summary 2>/dev/null | sed -n '1p')"
		if [ -n "${node_tool_dist}" ]; then
			echo "${node_tool_dist}"
			return 0
		fi
	fi
	echo "无"
}

GET_INTERVAL() {
	case "$1" in
	1) echo "2s-3s" ;;
	2) echo "4s-7s" ;;
	3) echo "8s-15s" ;;
	4) echo "16s-31s" ;;
	5) echo "32s-63s" ;;
	*) echo "4s-7s" ;;
	esac
}

GET_STATUS_MONITOR() {
	if [ "${ss_basic_status_bg}" = "1" ]; then
		echo "后台持续检测 ($(GET_INTERVAL "${ss_basic_interval}"))"
	else
		echo "前台按需检测 ($(GET_INTERVAL "${ss_basic_interval}"))"
	fi
}

GET_RULE_UPDATE() {
	case "${ss_basic_rule_update}" in
	1|2|3|4|5)
		local desc=""
		if [ -r /koolshare/scripts/ss_cron.sh ]; then
			. /koolshare/scripts/ss_cron.sh
			desc="$(rule_update_schedule_desc 2>/dev/null || true)"
		fi
		[ -n "$desc" ] || desc="每天 ${ss_basic_rule_update_time:-4}:00"
		echo "已开启 (${desc})"
		;;
	*) echo "关闭" ;;
	esac
}

GET_SUBS_UPDATE() {
	if [ "${ss_basic_node_update}" = "1" ]; then
		if [ "${ss_basic_node_update_day}" = "7" ]; then
			echo "已开启 (每天 ${ss_basic_node_update_hr}:00)"
		else
			echo "已开启 (周${ss_basic_node_update_day} ${ss_basic_node_update_hr}:00)"
		fi
	else
		echo "关闭"
	fi
}

GET_SUBS_COUNT() {
	local profile_id="" raw_val="" profile_json=""
	local total=0 enabled_count=0 disabled_count=0 legacy_count=0
	local ids="${ss_subprof_ids}"
	local old_ifs="${IFS}"

	if [ -n "${ids}" ]; then
		IFS=','
		for profile_id in ${ids}; do
			IFS="${old_ifs}"
			[ -n "${profile_id}" ] || continue
			case "${profile_id}" in *[!A-Za-z0-9_]*) continue ;; esac
			eval "raw_val=\${ss_subprof_${profile_id}:-}"
			[ -n "${raw_val}" ] || raw_val="$(dbus get "ss_subprof_${profile_id}" 2>/dev/null)"
			[ -n "${raw_val}" ] || continue
			case "${raw_val}" in
			\{*) profile_json="${raw_val}" ;;
			*) profile_json="$(printf '%s' "${raw_val}" | base64 -d 2>/dev/null)" ;;
			esac
			[ -n "${profile_json}" ] || continue
			total=$((total + 1))
			case "${profile_json}" in
			*'"enabled":false'*|*'"enabled": false'*|*'"enabled":"false"'*|*'"enabled": "false"'*)
				disabled_count=$((disabled_count + 1))
				;;
			*)
				enabled_count=$((enabled_count + 1))
				;;
			esac
		done
		IFS="${old_ifs}"
	fi

	if [ "${total}" -gt 0 ]; then
		printf '%s个（启用%s / 关闭%s）' "${total}" "${enabled_count}" "${disabled_count}"
		return 0
	fi
	legacy_count="$(echo "${ss_online_links}" | base64_decode | sed 's/^[[:space:]]//g' | grep -Ec '^http' || echo 0)"
	printf '%s个' "${legacy_count}"
}

_get_zig_tool_version() {
	local bin="$1"
	[ -x "${bin}" ] || return 1
	case "${bin##*/}" in
	node-tool|sub-tool|xapi-tool)
		"${bin}" version 2>&1 | awk 'NF{print; exit}' | tr -d '\r\n'
		;;
	*)
		"${bin}" --version 2>&1 | awk 'NF{print; exit}' | tr -d '\r\n'
		;;
	esac
}

# Cached binary version inventory keyed by single-call /koolshare/bin listing fingerprint
_collect_binaries_json() {
	local cache="/tmp/fancyss-bin-versions-v3.cache"
	local fp="" c_fp="" bin="" ver="" caps="" bld="" note="" url="" rows=""

	fp="$(ls -l /koolshare/bin 2>/dev/null | md5sum 2>/dev/null | awk '{print $1}')"
	if [ -n "$fp" ] && [ -r "$cache" ] && [ ! -L "$cache" ]; then
		# Fast header line check without invoking jq twice
		c_fp="$(sed -n 's/.*"fingerprint":"\([^"]*\)".*/\1/p' "$cache" 2>/dev/null | head -n 1)"
		if [ "$c_fp" = "$fp" ]; then
			sed 's/"cached":false/"cached":true/' "$cache" 2>/dev/null && return 0
		fi
	fi

	_add_bin() {
		rows="${rows}${1}	${2}	${3:--}	${4}	${5:-}	${6:-}	${7:-}
"
	}

	if [ -x /koolshare/bin/xray ]; then
		if type fss_xray_probe_caps >/dev/null 2>&1; then
			IFS='	' read -r caps ver bld <<-EOF
			$(fss_xray_probe_caps /koolshare/bin/xray 2>/dev/null || :)
			EOF
		else
			ver="$(/koolshare/bin/xray version 2>/dev/null | awk 'NR==1{print $2; exit}')"
			caps="unknown"; bld=""
		fi
		if [ "$caps" = "fancyss-vnode:v2" ]; then
			_add_bin "core" "xray" "${ver:--}" "XTLS/Xray-core 代理核心（fancyss 裁剪与双轨定制版）" "${bld}" "${caps}" "https://github.com/hq450/fancyss/tree/3.0/binaries/xray"
		else
			_add_bin "core" "xray" "${ver:--}" "XTLS/Xray-core 代理核心（上游原版）" "${bld}" "${caps}" "https://github.com/XTLS/Xray-core"
		fi
	fi
	if [ -x /koolshare/bin/chinadns-ng ]; then
		ver="$(/koolshare/bin/chinadns-ng -V 2>&1 | awk 'NR==1{print $2; exit}')"
		_add_bin "core" "chinadns-ng" "${ver:--}" "DNS 分流引擎（fancyss 维护修改版）" "" "fancyss-mod" "https://github.com/hq450/chinadns-ng"
	fi
	if [ -x /koolshare/bin/smartdns ]; then
		ver="$(/koolshare/bin/smartdns -v 2>&1 | awk 'NR==1{print $2; exit}')"
		_add_bin "core" "smartdns" "${ver:--}" "DNS 优选与分流引擎（fancyss 补丁修改版）" "" "fancyss-patch" "https://github.com/hq450/fancyss/tree/3.0/binaries/smartdns/patches"
	fi
	if [ -x /koolshare/bin/anytls-zig ]; then
		ver="$(_get_zig_tool_version /koolshare/bin/anytls-zig)"
		_add_bin "core" "anytls-zig" "${ver:--}" "AnyTLS 协议客户端（fancyss Zig）" "" "" "https://github.com/hq450/anytls-zig"
	fi
	if [ -x /koolshare/bin/tuic-client ]; then
		ver="$(/koolshare/bin/tuic-client -V 2>&1 | awk 'NR==1{print $NF; exit}')"
		_add_bin "core" "tuic-client" "${ver:--}" "TUIC v5 协议客户端" "" "" "https://github.com/Itsusinn/tuic"
	fi
	if [ -x /koolshare/bin/naive ]; then
		ver="$(/koolshare/bin/naive --version 2>&1 | awk 'NR==1{print $NF; exit}')"
		_add_bin "core" "naive" "${ver:--}" "NaïveProxy 客户端" "" "" "https://github.com/klzgrad/naiveproxy"
	fi
	if [ -x /koolshare/bin/ipt2socks ]; then
		ver="$(/koolshare/bin/ipt2socks -V 2>&1 | awk 'NR==1{print $2; exit}')"
		_add_bin "core" "ipt2socks" "${ver:--}" "独立协议透明代理桥接" "" "" "https://github.com/zfl9/ipt2socks"
	fi
	if [ -x /koolshare/bin/rss-local ]; then
		ver="$(/koolshare/bin/rss-local -h 2>&1 | awk 'NF{print $2; exit}' | tr -d '\r\n')"
		_add_bin "core" "rss-local" "${ver:--}" "ShadowsocksR 客户端" "" "" "https://github.com/shadowsocksrr/shadowsocksr-libev"
	fi
	if [ -x /koolshare/bin/obfs-local ]; then
		ver="$(/koolshare/bin/obfs-local -h 2>&1 | awk 'NF{print $NF; exit}' | tr -d '\r\n')"
		_add_bin "core" "obfs-local" "${ver:--}" "Simple-Obfs 混淆插件" "" "" "https://github.com/shadowsocks/simple-obfs"
	fi
	if [ -x /koolshare/bin/shadow-tls-zig ]; then
		ver="$(_get_zig_tool_version /koolshare/bin/shadow-tls-zig)"
		_add_bin "core" "shadow-tls-zig" "${ver:--}" "ShadowTLS 传输层封装（fancyss Zig）" "" "" "https://github.com/hq450/shadow-tls-zig"
	fi
	if [ -x /koolshare/bin/dnsclient ]; then
		ver="$(_get_zig_tool_version /koolshare/bin/dnsclient)"
		_add_bin "core" "dnsclient" "${ver:--}" "轻量 DNS 探测客户端（fancyss Zig）" "" "" "https://github.com/hq450/fancyss/tree/3.0/tool/dnsclient-zig"
	fi
	if [ -x /koolshare/bin/curl-fancyss ]; then
		ver="$(/koolshare/bin/curl-fancyss --version 2>&1 | awk 'NR==1{print $2; exit}')"
		_add_bin "core" "curl-fancyss" "${ver:--}" "HTTPS/SOCKS5 专用传输客户端（fancyss 精简构建）" "" "" "https://github.com/hq450/fancyss/tree/3.0/binaries/curl"
	fi

	for pair in \
		"node-tool|节点与分流运行产物构建|https://github.com/hq450/node-tool" \
		"sub-tool|订阅拉取与节点解析引擎|https://github.com/hq450/sub-tool" \
		"xapi-tool|Xray gRPC API 客户端|https://github.com/hq450/xapi-tool" \
		"status-tool|主节点状态探测守护|https://github.com/hq450/status-tool" \
		"statusctl|status-tool 控制端|https://github.com/hq450/status-tool" \
		"webtest-tool|节点批量测速引擎|https://github.com/hq450/webtest-tool" \
		"webtestctl|webtest-tool 控制端|https://github.com/hq450/webtest-tool" \
		"geotool|GeoSite/GeoIP 规则导出工具|https://github.com/hq450/geotool" \
		"websocketd|WebSocket 实时命令通道 (:803)|https://github.com/hq450/ws-tool" \
		"timeout-zig|轻量进程超时控制|https://github.com/hq450/fancyss/tree/3.0/tool/timeout-zig" \
		"proc-tool|进程、内存与端口属主探测|https://github.com/hq450/fancyss/tree/3.0/tool/proc-tool"; do
		bin="${pair%%|*}"
		local rest="${pair#*|}"
		note="${rest%%|*}"
		url="${rest#*|}"
		[ -x "/koolshare/bin/${bin}" ] || continue
		ver="$(_get_zig_tool_version "/koolshare/bin/${bin}")"
		_add_bin "zig" "${bin}" "${ver:--}" "${note}" "" "" "${url}"
	done

	local out_json=""
	out_json="$(jq -cn --arg fp "$fp" --arg rows "$rows" '
		{
			fingerprint: $fp,
			cached: false,
			items: ($rows | split("\n") | map(select(length>0) | split("\t") | {
				group: .[0], name: .[1], version: (.[2] // "-"),
				note: (.[3] // ""), extra: (.[4] // ""), caps: (.[5] // ""), url: (.[6] // "")
			}))
		}')"
	if [ -n "$fp" ] && [ -n "$out_json" ]; then
		(umask 077; printf '%s\n' "$out_json" >"${cache}.tmp.$$" && mv -f "${cache}.tmp.$$" "$cache") 2>/dev/null || :
	fi
	printf '%s\n' "$out_json"
}

_collect_processes_rows() {
	local enabled="$1" slot_dir="$2" current_type="$3"
	local core_mode="${4:-}" core_proto="${5:-}" core_bin="${6:-}" redir_port="${7:-0}"
	local eff_mode="${8:-${ss_basic_mode}}" is_vnode="${9:-false}" xray_devs="${10:-0}" eff_dns_plan="${11:-${ss_basic_dns_plan}}"
	local pt_stats="" owners_out="" ports_csv="3333,3334,23456,10085,1053,803"
	local slot_ports="" helper_ports="" all_ports=""

	if [ -n "$slot_dir" ] && [ -r "${slot_dir}/ports" ]; then
		slot_ports="$(awk '$1 ~ /^[0-9]+$/ {print $1}' "${slot_dir}/ports" 2>/dev/null | sort -nu | tr '\n' ',' | sed 's/,$//')"
	fi
	if [ "$enabled" = "1" ] && [ -r /tmp/fancyss-host/helpers.json ]; then
		helper_ports="$(jq -r '[(.active // [])[].nodes[]?.port | select(type=="number" and . > 0) | tostring] | unique | join(",")' /tmp/fancyss-host/helpers.json 2>/dev/null || true)"
	fi
	if [ -n "$slot_ports" ] || [ -n "$helper_ports" ]; then
		all_ports="$(printf '%s,%s,1053,803' "${slot_ports:-3333,3334,23456,10085}" "$helper_ports" | tr ',' '\n' | awk '/^[0-9]+$/' | sort -nu | tr '\n' ',' | sed 's/,$//')"
		[ -n "$all_ports" ] && ports_csv="$all_ports"
	fi

	if [ -x /koolshare/bin/proc-tool ]; then
		pt_stats="$(/koolshare/bin/proc-tool stats xray,anytls-zig,tuic-client,rss-local,obfs-local,ipt2socks,naive,shadow-tls-zig,chinadns-ng,smartdns,status-tool,websocketd,webtest-tool 2>/dev/null || true)"
		owners_out="$(/koolshare/bin/proc-tool owners --proto any --ports "${ports_csv}" --pids all 2>/dev/null || true)"
	fi

	_emit_row() {
		local grp="$1" label="$2" bin="$3" role="$4" optional="${5:-0}" expected="${6:-1}"
		local line="" pids="" rss_kb=0 up_sec=0 ports_csv_p="" running=0
		local tab="$(printf '\t')"
		if [ -n "$pt_stats" ]; then
			line="$(printf '%s\n' "$pt_stats" | awk -F '\t' -v b="$bin" '$1==b {print; exit}')"
			if [ -n "$line" ]; then
				IFS="${tab}" read -r _ pids rss_kb up_sec <<-EOF
				${line}
				EOF
			fi
		else
			pids="$(pidof "$bin" 2>/dev/null || true)"
		fi

		if [ -n "$pids" ]; then
			running=1
			if [ -n "$owners_out" ]; then
				ports_csv_p="$(printf '%s\n' "$owners_out" | awk -v plist=" $pids " 'index(plist, " " $2 " ") > 0 { print $1 }' | sort -nu | tr '\n' ',' | sed 's/,$//')"
			fi
		elif [ "$optional" = "1" ]; then
			return 0
		fi
		pids="$(printf '%s' "$pids" | tr ' ' ',')"
		printf '%s\t%s\t%s\t%s\t%d\t%d\t%s\t%s\t%d\t%d\n' \
			"$grp" "$label" "$bin" "$role" "$running" "$expected" "$pids" "$ports_csv_p" "${rss_kb:-0}" "${up_sec:-0}"
	}

	if [ "$enabled" = "1" ]; then
		if [ "$core_mode" = "xray" ]; then
			local xray_role="透明代理核心"
			if [ "${eff_mode}" = "7" ] || [ "${is_vnode}" = "true" ] || [ "${xray_devs:-0}" -gt 0 ] 2>/dev/null; then
				xray_role="透明代理与分流核心"
			fi
			_emit_row "core" "Xray" "xray" "$xray_role" 0 1
			_emit_row "core" "anytls-zig" "anytls-zig" "分流旁路协议" 1 0
			_emit_row "core" "tuic-client" "tuic-client" "分流旁路协议" 1 0
			_emit_row "core" "rss-local" "rss-local" "分流旁路协议" 1 0
			_emit_row "core" "obfs-local" "obfs-local" "混淆插件" 1 0
			_emit_row "core" "shadow-tls-zig" "shadow-tls-zig" "ShadowTLS 封装" 1 0
		elif [ "$core_mode" = "standalone" ]; then
			case "${core_proto:-$core_bin}" in
			ssr|rss-local) _emit_row "core" "rss-local" "rss-local" "SSR SOCKS5 核心" 0 1 ;;
			anytls|anytls-zig) _emit_row "core" "anytls-zig" "anytls-zig" "AnyTLS SOCKS5 核心" 0 1 ;;
			naive) _emit_row "core" "naive" "naive" "Naïve SOCKS5 核心" 0 1 ;;
			tuic|tuic-client) _emit_row "core" "tuic-client" "tuic-client" "TUIC SOCKS5 核心" 0 1 ;;
			*) _emit_row "core" "${core_bin:-core}" "${core_bin:-xray}" "独立代理核心" 0 1 ;;
			esac
			if [ "${redir_port:-0}" -gt 0 ] 2>/dev/null; then
				_emit_row "core" "ipt2socks" "ipt2socks" "透明代理桥接" 0 1
			fi
		elif [ "${eff_mode}" = "7" ] || [ "${is_vnode}" = "true" ] || [ "${xray_devs:-0}" -gt 0 ] 2>/dev/null; then
			_emit_row "core" "Xray" "xray" "透明代理与分流核心" 0 1
			_emit_row "core" "anytls-zig" "anytls-zig" "分流旁路协议" 1 0
			_emit_row "core" "tuic-client" "tuic-client" "分流旁路协议" 1 0
			_emit_row "core" "rss-local" "rss-local" "分流旁路协议" 1 0
			_emit_row "core" "obfs-local" "obfs-local" "混淆插件" 1 0
			_emit_row "core" "shadow-tls-zig" "shadow-tls-zig" "ShadowTLS 封装" 1 0
		elif [ "${current_type}" = "1" ]; then
			_emit_row "core" "rss-local" "rss-local" "SSR SOCKS5 核心" 0 1
			_emit_row "core" "ipt2socks" "ipt2socks" "透明代理桥接" 0 1
		elif [ "${current_type}" = "9" ]; then
			_emit_row "core" "anytls-zig" "anytls-zig" "AnyTLS SOCKS5 核心" 0 1
			_emit_row "core" "ipt2socks" "ipt2socks" "透明代理桥接" 0 1
		elif [ "${current_type}" = "6" ]; then
			_emit_row "core" "naive" "naive" "Naïve SOCKS5 核心" 0 1
			_emit_row "core" "ipt2socks" "ipt2socks" "透明代理桥接" 0 1
		elif [ "${current_type}" = "7" ]; then
			_emit_row "core" "tuic-client" "tuic-client" "TUIC SOCKS5 核心" 0 1
			_emit_row "core" "ipt2socks" "ipt2socks" "透明代理桥接" 0 1
		else
			_emit_row "core" "Xray" "xray" "透明代理核心" 0 1
			if [ -n "${ss_basic_ss_obfs}" ] && [ "${ss_basic_ss_obfs}" != "0" ] && [ "${ss_basic_ss_obfs}" != "http" ]; then
				_emit_row "core" "obfs-local" "obfs-local" "混淆插件" 0 1
			fi
		fi

		if [ "${eff_dns_plan}" = "2" ]; then
			_emit_row "dns" "SmartDNS" "smartdns" "DNS 分流与优选" 0 1
		else
			_emit_row "dns" "ChinaDNS-NG" "chinadns-ng" "DNS 分流引擎" 0 1
		fi

		local st_role="状态探测 (前台按需)"
		[ "${ss_basic_status_bg}" = "1" ] && st_role="状态探测 (后台持续)"
		_emit_row "aux" "status-tool" "status-tool" "${st_role}" 0 1
		_emit_row "aux" "websocketd" "websocketd" "WebSocket 实时通道" 0 0
		_emit_row "aux" "webtest-tool" "webtest-tool" "节点批量测速引擎" 1 0
	else
		_emit_row "aux" "websocketd" "websocketd" "WebSocket 实时通道" 0 0
		_emit_row "core" "Xray" "xray" "残留代理进程" 1 0
		_emit_row "core" "ipt2socks" "ipt2socks" "残留透明代理进程" 1 0
		_emit_row "core" "anytls-zig" "anytls-zig" "残留协议进程" 1 0
		_emit_row "core" "tuic-client" "tuic-client" "残留协议进程" 1 0
		_emit_row "core" "rss-local" "rss-local" "残留协议进程" 1 0
		_emit_row "core" "naive" "naive" "残留协议进程" 1 0
		_emit_row "dns" "ChinaDNS-NG" "chinadns-ng" "残留 DNS 进程" 1 0
		_emit_row "dns" "SmartDNS" "smartdns" "残留 DNS 进程" 1 0
		_emit_row "aux" "status-tool" "status-tool" "残留探测进程" 1 0
	fi
}

cmd_json_lite() {
	local t0="" t1="" elapsed=0 tab="$(printf '\t')"
	t0="$(_now_uptime)"

	local enabled_num=0 enabled_bool="false"
	[ "${ss_basic_enable}" = "1" ] && { enabled_num=1; enabled_bool="true"; }

	local slot="" slot_dir="" xray_file="" core_file="" snap_file=""
	if [ -f /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		case "$slot" in
		a|b)
			slot_dir="/tmp/fancyss-host/$slot"
			[ -r "$slot_dir/xray.json" ] && xray_file="$slot_dir/xray.json"
			[ -r "$slot_dir/core.json" ] && core_file="$slot_dir/core.json"
			[ -r "$slot_dir/snapshot" ] && snap_file="$slot_dir/snapshot"
			;;
		esac
	fi

	# 1. System resources
	local model="" fw_type="" fw_ver="" kernel="" arch="" router_time="" load_avg=""
	local sys_uptime=0 plugin_uptime=-1
	local mem_total=0 mem_avail=0 mem_used=0 mem_pct=0
	local jffs_tot=0 jffs_avail=0 jffs_pct=0
	local tmp_tot=0 tmp_avail=0 tmp_pct=0
	local ct_cnt=0 ct_max=0 ct_pct=0

	model="$(GET_MODEL)"
	fw_type="$(GET_FW_TYPE)"
	fw_ver="$(GET_FW_VER)"
	kernel="$(uname -r 2>/dev/null || echo '-')"
	arch="$(uname -m 2>/dev/null || echo '-')"
	router_time="$(TZ=UTC-8 date "+%Y-%m-%d %H:%M:%S" 2>/dev/null || date "+%Y-%m-%d %H:%M:%S")"
	sys_uptime="$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0)"
	load_avg="$(awk '{print $1 " " $2 " " $3}' /proc/loadavg 2>/dev/null || echo '-')"

	if [ "$enabled_num" = "1" ] && [ -s /tmp/fancyss-host/start_uptime ]; then
		local su=""
		read -r su </tmp/fancyss-host/start_uptime 2>/dev/null || su=""
		su="${su%%.*}"
		case "$su" in
		''|*[!0-9]*) ;;
		*) [ "$sys_uptime" -ge "$su" ] 2>/dev/null && plugin_uptime=$((sys_uptime - su)) ;;
		esac
	fi

	read -r mem_total mem_avail mem_used mem_pct <<-EOF
	$(awk '
		/^MemTotal:/ { tot = $2 }
		/^MemAvailable:/ { avail = $2 }
		/^MemFree:/ { mf = $2 }
		/^Buffers:/ { buf = $2 }
		/^Cached:/ { cac = $2 }
		END {
			a = (avail > 0) ? avail : (mf + buf + cac)
			if (a > tot) a = tot
			u = tot - a
			p = (tot > 0) ? int(u * 100 / tot + 0.5) : 0
			printf "%d %d %d %d\n", tot+0, a+0, u+0, p+0
		}
	' /proc/meminfo 2>/dev/null || echo "0 0 0 0")
	EOF

	read -r jffs_tot jffs_avail jffs_pct tmp_tot tmp_avail tmp_pct <<-EOF
	$(df -k /jffs /tmp 2>/dev/null | awk '
		NR==2 && NF>=5 { jt=$(NF-4)+0; ja=$(NF-2)+0; jp=$(NF-1); gsub(/%/,"",jp) }
		NR==3 && NF>=5 { tt=$(NF-4)+0; ta=$(NF-2)+0; tp=$(NF-1); gsub(/%/,"",tp) }
		END { printf "%d %d %d %d %d %d\n", jt+0, ja+0, jp+0, tt+0, ta+0, tp+0 }
	')
	EOF

	# Use cat (buffered read) instead of busybox ash `read` on procfs sysctl files
	[ -r /proc/sys/net/netfilter/nf_conntrack_count ] && ct_cnt="$(_safe_uint "$(cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null)" 0)"
	[ -r /proc/sys/net/netfilter/nf_conntrack_max ] && ct_max="$(_safe_uint "$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null)" 0)"
	[ "$ct_max" -gt 0 ] 2>/dev/null && ct_pct=$((ct_cnt * 100 / ct_max))

	local pkg_name="$(get_pkg_name)_$(get_pkg_arch)_$(get_pkg_type)$(get_pkg_exta)"
	local pkg_ver="$(cat /koolshare/ss/version 2>/dev/null || dbus get ss_basic_version_local 2>/dev/null || echo '-')"

	# 2. Xray capability + binaries inventory (cached)
	local xray_caps="missing" xray_ver="" xray_bld=""
	if [ -x /koolshare/bin/xray ] && type fss_xray_probe_caps >/dev/null 2>&1; then
		IFS="${tab}" read -r xray_caps xray_ver xray_bld <<-EOF
		$(fss_xray_probe_caps /koolshare/bin/xray 2>/dev/null || :)
		EOF
	fi
	local bins_obj=""
	bins_obj="$(_collect_binaries_json)"
	[ -n "$bins_obj" ] || bins_obj='{"cached":false,"items":[]}'

	# 3. Runtime, Virtual Node, and Shunt info (single jq pass on archive.json)
	local archive="/koolshare/configs/fancyss/shunt-ledger/archive.json"
	local current_type="$(GET_CURRENT_NODE_TYPE_ID)"
	local node_id="$(fss_get_current_node_id)"
	local dbus_node_id="$node_id"
	local node_name="${ss_basic_name:--}"
	local node_type="$(GET_CURRENT_NODE_TYPE)"
	local eff_mode="${ss_basic_mode:-0}"
	local live_core_mode="" live_core_proto="" live_core_bin="" live_redir_port=0
	local live_main_mode="" live_main_id="" live_dns_plan="" live_dns_hijack="" drift_notes=""
	local is_vnode="false"
	local dev_grp_cnt=0 xray_dev_cnt=0 rule_grp_cnt=0 total_vnodes=0
	local ag_id="" ag_name="" ag_strat="" ag_mem_cnt=0 ag_mems_csv=""
	local vnode_json="null"
	local route_only_state="unknown"

	if [ "$enabled_num" = "1" ] && [ -n "$core_file" ]; then
		IFS='|' read -r live_core_mode live_core_proto live_core_bin live_redir_port <<-EOF
		$(jq -r '[(.mode // ""), (.protocol // ""), (.binary // ""), ((.redirPort // 0) | tostring)] | join("|")' "$core_file" 2>/dev/null || printf '|||0\n')
		EOF
		live_redir_port="$(_safe_uint "$live_redir_port" 0)"
	elif [ "$enabled_num" = "1" ] && [ -n "$xray_file" ]; then
		live_core_mode="xray"
	fi
	if [ "$enabled_num" = "1" ] && [ -n "$snap_file" ]; then
		IFS='|' read -r live_main_mode live_main_id live_dns_plan live_dns_hijack <<-EOF
		$(jq -r '[((.mainMode // "") | tostring), ((.mainId // "") | tostring), (.capabilities.dnsPlan // ""), ((.capabilities.dnsHijack // 1) | tostring)] | join("|")' "$snap_file" 2>/dev/null || printf '|||1\n')
		EOF
		case "$live_main_mode" in
		1|2|3|5|6|7)
			eff_mode="$live_main_mode"
			if [ -n "${ss_basic_mode}" ] && [ "${ss_basic_mode}" != "$live_main_mode" ]; then
				drift_notes="${drift_notes:+${drift_notes}；}代理模式：运行态 $(GET_MODE_NAME "$live_main_mode") ≠ DBus $(GET_MODE_NAME "${ss_basic_mode}")"
			fi
			;;
		esac
	fi

	if [ -r "$archive" ]; then
		IFS='|' read -r is_vnode total_vnodes dev_grp_cnt xray_dev_cnt rule_grp_cnt ag_id ag_name ag_strat ag_mem_cnt ag_mems_csv <<-EOF
		$(jq -r '
			(.data.appliedProfiles // .data.profiles // .appliedProfiles // .profiles // {}) as $p |
			($p.node_groups // []) as $ng |
			($p.devices // []) as $devs |
			($p.main_target // {}) as $mt |
			(($mt.kind // "") == "group") as $isv |
			(if $isv then ($ng | map(select(.id == ($mt.group_id // ""))) | .[0]) else null end) as $ag |
			[
				(if $isv then "true" else "false" end),
				($ng | length | tostring),
				($devs | map(select(.enabled != false)) | length | tostring),
				($devs | map(select(.enabled != false and .mode == 7)) | length | tostring),
				((($p.remaining_xray.rules // []) | map(select(.enabled != false)) | length) + ([$devs[] | select(.enabled != false) | (.rules // [])[] | select(.enabled != false)] | length) | tostring),
				($ag.id // ""),
				(($ag.name // "") | gsub("\\|"; "/")),
				($ag.strategy // "least_load"),
				(($ag.members // []) | length | tostring),
				(($ag.members // []) | map(if type=="object" then (.node_id // .id // "") else tostring end) | join(","))
			] | join("|")
		' "$archive" 2>/dev/null || printf 'false|0|0|0|0||||0|\n')
		EOF
	fi
	total_vnodes="$(_safe_uint "$total_vnodes" 0)"
	dev_grp_cnt="$(_safe_uint "$dev_grp_cnt" 0)"
	xray_dev_cnt="$(_safe_uint "$xray_dev_cnt" 0)"
	rule_grp_cnt="$(_safe_uint "$rule_grp_cnt" 0)"
	ag_mem_cnt="$(_safe_uint "$ag_mem_cnt" 0)"

	if [ "$enabled_num" = "1" ] && [ "$is_vnode" != "true" ] && [ -n "$live_main_id" ] && [ "$live_main_id" != "$dbus_node_id" ]; then
		local live_n_name="" live_n_type=""
		live_n_name="$(fss_get_node_field_plain "$live_main_id" "name" 2>/dev/null || true)"
		live_n_type="$(fss_get_node_field_plain "$live_main_id" "type" 2>/dev/null || true)"
		[ -n "$live_n_name" ] && node_name="$live_n_name"
		if [ -n "$live_n_type" ]; then
			current_type="$live_n_type"
			node_type="$(GET_TYPE_NAME "$live_n_type") 节点"
		fi
		node_id="$live_main_id"
		drift_notes="${drift_notes:+${drift_notes}；}主节点：运行态 #${live_main_id} ≠ DBus #${dbus_node_id:-未设}"
	fi

	local proxy_core=""
	if [ "$live_core_mode" = "xray" ]; then
		proxy_core="xray-core"
	elif [ "$live_core_mode" = "standalone" ]; then
		case "${live_core_proto:-$live_core_bin}" in
		ssr|rss-local) proxy_core="shadowsocksR" ;;
		naive) proxy_core="naive" ;;
		tuic|tuic-client) proxy_core="tuic" ;;
		anytls|anytls-zig) proxy_core="anytls-zig" ;;
		*) proxy_core="$(GET_PROXY_TOOL "$eff_mode")" ;;
		esac
	elif [ "$is_vnode" = "true" ] || [ "$xray_dev_cnt" -gt 0 ]; then
		proxy_core="xray-core"
	else
		proxy_core="$(GET_PROXY_TOOL "$eff_mode")"
	fi

	# Live Xray API + Observatory active exit & healthy count (single jq pass)
	local xray_api_ready="false"
	if [ "$enabled_num" = "1" ] && [ -x /koolshare/bin/proc-tool ]; then
		if [ -n "$(/koolshare/bin/proc-tool named-listener --proto tcp --ports 10085 --bins xray --bind local4 2>/dev/null || true)" ]; then
			xray_api_ready="true"
		fi
	fi

	local vh=0 vm=0 vl=""
	if [ "$is_vnode" = "true" ] && [ -n "$ag_id" ]; then
		local ag_strat_lbl="" ag_bal="" obs_raw=""
		local exit_tag="" exit_id="" exit_name="" exit_ms=-1 locked_tag="" locked_name="" healthy_cnt=0
		case "$ag_strat" in
		least_load) ag_strat_lbl="综合优选" ;;
		failover) ag_strat_lbl="自动容灾" ;;
		least_ping) ag_strat_lbl="最低延迟" ;;
		round_robin) ag_strat_lbl="负载均衡" ;;
		manual) ag_strat_lbl="手动选择" ;;
		*) ag_strat_lbl="$ag_strat" ;;
		esac
		node_name="${ag_name:-虚拟节点}"
		node_type="虚拟节点 (${ag_strat_lbl})"
		node_id="$ag_id"
		proxy_core="xray-core"

		if [ "$xray_api_ready" = "true" ] && [ -x /koolshare/bin/xapi-tool ]; then
			ag_bal="bal_${ag_id}"
			if [ -x /koolshare/bin/timeout-zig ]; then
				obs_raw="$(/koolshare/bin/timeout-zig 2 /koolshare/bin/xapi-tool observatory-status --server 127.0.0.1:10085 --balancers "$ag_bal" 2>/dev/null || true)"
			else
				obs_raw="$(/koolshare/bin/xapi-tool observatory-status --server 127.0.0.1:10085 --balancers "$ag_bal" 2>/dev/null || true)"
			fi
			if [ -n "$obs_raw" ]; then
				IFS='|' read -r exit_tag locked_tag exit_ms healthy_cnt <<-EOF
				$(printf '%s' "$obs_raw" | jq -r --arg b "$ag_bal" --arg csv "$ag_mems_csv" '
					(.balancers[$b].override_target // "") as $ov |
					(if ($ov|length)>0 then $ov else (.balancers[$b].principle_targets[0] // "") end) as $et |
					(($csv | split(",") | map(select(length>0) | "proxy" + .))) as $tags |
					[
						$et,
						$ov,
						(((.outbounds // []) | map(select(.tag == $et)) | .[0].delay_ms // -1) | tostring),
						(((.outbounds // []) | map(select((.tag as $t | $tags | index($t) != null) and .alive == true)) | length) | tostring)
					] | join("|")
				' 2>/dev/null || printf '||-1|0\n')
				EOF
			fi
		fi
		if [ -n "$exit_tag" ]; then
			exit_id="${exit_tag#proxy}"
			exit_name="$(fss_get_node_field_plain "$exit_id" "name" 2>/dev/null || true)"
			[ -n "$exit_name" ] || exit_name="$exit_tag"
		fi
		if [ -n "$locked_tag" ]; then
			local lid="${locked_tag#proxy}"
			locked_name="$(fss_get_node_field_plain "$lid" "name" 2>/dev/null || true)"
			[ -n "$locked_name" ] || locked_name="$locked_tag"
		fi
		vh="$(_safe_uint "$healthy_cnt" 0)"
		vm="$ag_mem_cnt"
		vl="$locked_name"
		vnode_json="$(jq -cn \
			--arg id "$ag_id" --arg name "$ag_name" --arg st "$ag_strat" --arg sl "$ag_strat_lbl" \
			--argjson mc "$ag_mem_cnt" --argjson hc "$vh" \
			--arg et "$exit_tag" --arg en "$exit_name" --argjson em "${exit_ms:--1}" \
			--arg lt "$locked_tag" --arg ln "$locked_name" --argjson tv "$total_vnodes" '
			{
				id: $id, name: $name, strategy: $st, strategyName: $sl,
				memberCount: $mc, healthyCount: $hc,
				activeExitTag: $et, activeExitName: $en, activeExitDelayMs: $em,
				lockedTarget: $lt, lockedTargetName: $ln, totalGroups: $tv
			}')"
	fi

	if [ -n "$xray_file" ] && [ -r "$xray_file" ]; then
		route_only_state="$(jq -r '
			[.inbounds[] | select(.protocol=="dokodemo-door" and .sniffing != null) | .sniffing.routeOnly] |
			if length == 0 then "none"
			elif all(. == false) then "false"
			elif all(. == true) then "true"
			else "mixed" end
		' "$xray_file" 2>/dev/null || echo 'unknown')"
	fi

	# 4. DNS & WAN DNS
	local dbus_dns_plan="${ss_basic_dns_plan:-1}"
	[ "$dbus_dns_plan" = "2" ] || dbus_dns_plan="1"
	local dns_plan_num="$dbus_dns_plan" dns_plan_name="ChinaDNS-NG" dns_mode_lbl="国内优先"
	if [ "$enabled_num" = "1" ] && [ -n "$slot_dir" ] && [ -d "$slot_dir" ]; then
		local live_dns_num="1"
		[ -f "$slot_dir/smart" ] && live_dns_num="2"
		dns_plan_num="$live_dns_num"
		if [ "$live_dns_num" != "$dbus_dns_plan" ]; then
			local live_dns_lbl="ChinaDNS-NG" dbus_dns_lbl="ChinaDNS-NG"
			[ "$live_dns_num" = "2" ] && live_dns_lbl="SmartDNS"
			[ "$dbus_dns_plan" = "2" ] && dbus_dns_lbl="SmartDNS"
			drift_notes="${drift_notes:+${drift_notes}；}DNS 引擎：运行态 ${live_dns_lbl} ≠ DBus ${dbus_dns_lbl}"
		fi
	fi
	if [ "$dns_plan_num" = "2" ]; then
		dns_plan_name="SmartDNS"
		case "${ss_basic_smrt}" in 2) dns_mode_lbl="国外优先" ;; 3) dns_mode_lbl="智能模式" ;; *) dns_mode_lbl="国内优先" ;; esac
	else
		case "${ss_basic_chng}" in 1) dns_mode_lbl="国内优先" ;; 2) dns_mode_lbl="国外优先" ;; *) dns_mode_lbl="智能模式" ;; esac
	fi
	local wan_dns_raw="" wan_dns6_raw=""
	if [ -r /koolshare/scripts/ss_wan.sh ]; then
		. /koolshare/scripts/ss_wan.sh
		fss_wan_refresh 2>/dev/null || true
		wan_dns_raw="${FSS_WAN_DNS:-}"
		wan_dns6_raw="${FSS_WAN_DNS6:-}"
	fi

	# 5. Network / rules / nodes / lists metadata
	local v6_req="false" v6_en="false" v6_def="false" v6_reason="" v6_udp_deg="false" udp_en="false"
	local dns_hijack="true" dns_hijack_mode="1" dns_hijack_port="1053" dbus_dns_hijack=""
	if [ "${ss_basic_proxy_ipv6}" = "1" ]; then
		v6_req="true"
		v6_en="true"
	fi
	[ -f /tmp/.fss_ipv6_proxy_deferred ] && v6_def="true"
	dbus_dns_hijack="${ss_basic_dns_hijack:-1}"
	case "$dbus_dns_hijack" in 0|1|2) ;; *) dbus_dns_hijack="1" ;; esac
	dns_hijack_mode="$dbus_dns_hijack"
	if [ "$enabled_num" = "1" ]; then
		case "$live_dns_hijack" in
		0|1|2)
			dns_hijack_mode="$live_dns_hijack"
			if [ "$dbus_dns_hijack" != "$live_dns_hijack" ]; then
				drift_notes="${drift_notes:+${drift_notes}；}DNS 重定向：运行态模式 ${live_dns_hijack} ≠ DBus 模式 ${dbus_dns_hijack}"
			fi ;;
		esac
	fi
	case "$dns_hijack_mode" in
	0) dns_hijack="false"; dns_hijack_port="0" ;;
	2) dns_hijack="true"; dns_hijack_port="53" ;;
	*) dns_hijack="true"; dns_hijack_port="1053" ;;
	esac
	local bridge="br0"
	[ -r /koolshare/configs/fancyss/shunt-ledger/ingress ] && read -r bridge _ </koolshare/configs/fancyss/shunt-ledger/ingress 2>/dev/null || :
	[ -n "$bridge" ] || bridge="br0"

	local blk_d=0 blk_i=0 wht_d=0 wht_i=0 node_cnt=0
	blk_d="$(_safe_uint "$(echo "${ss_wan_black_domain}" | base64_decode | sed '/^#/d;/^[[:space:]]*$/d' | wc -l | tr -d ' ')" 0)"
	blk_i="$(_safe_uint "$(echo "${ss_wan_black_ip}" | base64_decode | sed '/^#/d;/^[[:space:]]*$/d' | wc -l | tr -d ' ')" 0)"
	wht_d="$(_safe_uint "$(echo "${ss_wan_white_domain}" | base64_decode | sed '/^#/d;/^[[:space:]]*$/d' | wc -l | tr -d ' ')" 0)"
	wht_i="$(_safe_uint "$(echo "${ss_wan_white_ip}" | base64_decode | sed '/^#/d;/^[[:space:]]*$/d' | wc -l | tr -d ' ')" 0)"
	node_cnt="$(_safe_uint "$(fss_list_node_ids | awk 'NF{c++} END{print c+0}')" 0)"
	local node_dist="$(GET_NODES_TYPE)"
	local subs_sum="$(GET_SUBS_COUNT)"
	local rule_date="$(sed -n 's/.*"date"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' /koolshare/ss/rules_ng2/meta/rule_counts.json 2>/dev/null | head -n 1)"

	# 6. Lightweight firewall entry summary
	local nat_ready="false" mangle_ready="false" pol_v4="false" pol_v6="false"
	local tproxy_v4_active="false" tproxy_v6_active="false"
	local dual_udp_v4="false" dual_udp_v6="false"
	local dns_pkts="0" tcp_pkts="0" udp_pkts="0" ipset_cnt=0
	local nat_pre="" mangle_pre=""
	nat_pre="$(iptables -nvL PREROUTING -t nat 2>/dev/null || true)"
	if printf '%s\n' "$nat_pre" | grep -q 'SHADOWSOCKS'; then
		nat_ready="true"
		dns_pkts="$(printf '%s\n' "$nat_pre" | awk '$3=="SHADOWSOCKS_DNS" {print $1; exit}')"
		tcp_pkts="$(printf '%s\n' "$nat_pre" | awk '$3=="SHADOWSOCKS" {print $1; exit}')"
		[ -n "$dns_pkts" ] || dns_pkts="0"
		[ -n "$tcp_pkts" ] || tcp_pkts="0"
	fi
	mangle_pre="$(iptables -nvL PREROUTING -t mangle 2>/dev/null || true)"
	if printf '%s\n' "$mangle_pre" | grep -q 'SHADOWSOCKS'; then
		mangle_ready="true"
		udp_pkts="$(printf '%s\n' "$mangle_pre" | awk '$3=="SHADOWSOCKS" {print $1; exit}')"
		[ -n "$udp_pkts" ] || udp_pkts="0"
		if iptables -t mangle -S 2>/dev/null | grep -q ' -j TPROXY '; then
			tproxy_v4_active="true"
		fi
	fi
	if [ "$v6_en" = "true" ] || [ -r /proc/net/ip6_tables_names ]; then
		if type ip6tables >/dev/null 2>&1 && ip6tables -t mangle -S 2>/dev/null | grep -q ' -j TPROXY '; then
			tproxy_v6_active="true"
		fi
	fi
	local dual_v6_req="false" dual_v6_ok="false" dual_v6_reason=""
	if [ "$enabled_num" = "1" ] && [ -n "$slot_dir" ] && [ -r "$slot_dir/dual/dual.json" ]; then
		IFS='|' read -r dual_udp_v4 dual_udp_v6 dual_v6_req dual_v6_ok dual_v6_reason <<-EOF
		$(jq -r '[(.v4.udpRoute == true), (.v6.udpRoute == true), (.requested == true), (.v6 != null), (.reason // "")] | map(tostring) | join("|")' "$slot_dir/dual/dual.json" 2>/dev/null || echo 'false|false|false|false|')
		EOF
		[ "$dual_udp_v4" = "true" ] && tproxy_v4_active="true"
		[ "$dual_udp_v6" = "true" ] && tproxy_v6_active="true"
		if [ "$dual_v6_ok" = "true" ]; then
			v6_en="true"
			v6_def="false"
			if [ "$dual_udp_v6" != "true" ] && [ -r "$slot_dir/snapshot" ] &&
				jq -e '((.capabilities.tproxyV6 == false) or (.capabilities.policyRoutingV6 == false)) and ((.profiles.default_gate.udp == true) or ([.profiles.devices[]? | select(.enabled != false and .gate.udp == true)] | length > 0))' "$slot_dir/snapshot" >/dev/null 2>&1; then
				v6_udp_deg="true"
			fi
		elif [ "$dual_v6_req" = "true" ]; then
			v6_reason="$dual_v6_reason"
			case "$v6_reason" in
			wan_not_ready|deferred)
				v6_en="true"
				v6_def="true"
				;;
			*)
				v6_en="false"
				v6_def="false"
				;;
			esac
		else
			v6_en="false"
			v6_def="false"
		fi
	fi
	local dns6_pkts="" nat6_pre=""
	if [ "$v6_en" = "true" ] && [ "$v6_def" != "true" ] && type ip6tables >/dev/null 2>&1; then
		nat6_pre="$(ip6tables -nvL PREROUTING -t nat 2>/dev/null || true)"
		if printf '%s\n' "$nat6_pre" | grep -q 'SHADOWSOCKS6_DNS'; then
			dns6_pkts="$(printf '%s\n' "$nat6_pre" | awk '$3=="SHADOWSOCKS6_DNS" {print $1; exit}')"
			[ -n "$dns6_pkts" ] || dns6_pkts="0"
		fi
	fi
	if [ "$tproxy_v4_active" = "true" ] || [ "$tproxy_v6_active" = "true" ]; then
		udp_en="true"
	fi
	_check_tproxy_policy_route 4 && pol_v4="true"
	if [ "$tproxy_v6_active" = "true" ] || [ "$v6_en" = "true" ]; then
		_check_tproxy_policy_route 6 && pol_v6="true"
	fi
	if type ipset >/dev/null 2>&1; then
		ipset_cnt="$(_safe_uint "$(ipset list -n 2>/dev/null | grep -Ec '^fss_|^shunt_od_|^white_list|^black_list|^chnroute|^gfwlist' || echo 0)" 0)"
	fi

	# 7. Processes & ports (single awk summary + single final jq assembly)
	local proc_rows=""
	proc_rows="$(_collect_processes_rows "$enabled_num" "$slot_dir" "$current_type" "$live_core_mode" "$live_core_proto" "$live_core_bin" "$live_redir_port" "$eff_mode" "$is_vnode" "$xray_dev_cnt" "$dns_plan_num")"

	local total_rss_kb=0 expected_down=0 stale_up=0 core_ports_cnt=0 dns_up=0 dns_port_ok=0 down_names=""
	IFS='|' read -r total_rss_kb expected_down stale_up core_ports_cnt dns_up dns_port_ok down_names <<-EOF
	$(printf '%s\n' "$proc_rows" | awk -F '\t' '
		NF >= 10 {
			grp=$1; name=$2; run=$5+0; is_exp=$6+0; ports=$8; rss=$9+0
			if (run) tot_rss += rss
			if (is_exp && !run) { exp_down++; dn = dn (dn=="" ? "" : "、") name }
			if (grp != "aux" && run) stale++
			if (grp == "core" && run && ports != "") { n = split(ports, a, ","); core_p += n }
			if (grp == "dns" && run) {
				d_up++
				if (("," ports ",") ~ /,1053,/) d_p++
			}
		}
		END { printf "%d|%d|%d|%d|%d|%d|%s\n", tot_rss+0, exp_down+0, stale+0, core_p+0, d_up+0, d_p+0, dn }
	')
	EOF
	total_rss_kb="$(_safe_uint "$total_rss_kb" 0)"

	# 8. Automated health checks (accumulated as TSV, serialized in final jq)
	local chk_rows="" susp_bool="false" susp_code="" susp_reason="" susp_since=0
	_add_chk() {
		chk_rows="${chk_rows}${1}	${2}	${3}	${4}	${5}
"
	}

	if [ "$enabled_num" = "1" ]; then
		if [ -r /tmp/fancyss-host/suspended ] && [ ! -s /tmp/fancyss-host/active ]; then
			susp_bool="true"
			IFS="$(printf '\t')" read -r susp_code susp_since susp_reason </tmp/fancyss-host/suspended 2>/dev/null || true
			case "$susp_since" in ''|*[!0-9]*) susp_since=0 ;; esac
			[ -n "$susp_code" ] || susp_code="suspended"
			[ -n "$susp_reason" ] || susp_reason="服务处于挂起状态，等待外网或防火墙恢复后自动拉起"
		elif [ ! -s /tmp/fancyss-host/active ] && [ "$expected_down" -gt 0 ]; then
			susp_bool="true"
			susp_code="service_stopped"
			susp_reason="插件开关已开启，但后台代理核心未运行，等待恢复或请点击立即重试"
		fi
	fi

	if [ "$enabled_num" != "1" ]; then
		_add_chk "service" "info" "插件当前未启用" "可在关闭状态下检查系统资源、组件版本与残留清理情况" "overview"
		if [ "$stale_up" -gt 0 ] || [ "$nat_ready" = "true" ] || [ "$mangle_ready" = "true" ]; then
			_add_chk "cleanup" "warn" "检测到残留进程或防火墙规则" "残留核心/DNS进程 ${stale_up} 个，nat=${nat_ready} mangle=${mangle_ready}，建议排查或重启清理" "processes"
		else
			_add_chk "cleanup" "ok" "停用态环境干净" "无残留代理/DNS 进程及防火墙规则" "processes"
		fi
	elif [ "$susp_bool" = "true" ]; then
		_add_chk "service" "err" "插件已挂起（保留开启开关）" "${susp_reason}" "overview"
	else
		if [ "$expected_down" -gt 0 ]; then
			_add_chk "procs" "err" "核心进程异常停止" "未运行组件：${down_names}" "processes"
		elif [ "$core_ports_cnt" -eq 0 ]; then
			_add_chk "procs" "warn" "代理核心已存活但未检测到监听端口" "进程已运行，但尚未在预期端口建立监听" "processes"
		else
			_add_chk "procs" "ok" "代理与核心进程正常" "所有必选进程存活，代理核心已监听 ${core_ports_cnt} 个端口" "processes"
		fi
		if [ -n "$drift_notes" ]; then
			_add_chk "config_drift" "warn" "运行配置与保存配置不一致" "${drift_notes}（疑似上次修改应用失败已回滚，建议重新应用或重启插件）" "overview"
		fi

		if [ "$dns_up" -gt 0 ] && [ "$dns_port_ok" -gt 0 ]; then
			if [ "$dns_hijack_mode" = "0" ]; then
				_add_chk "dns" "ok" "DNS 引擎就绪 (${dns_plan_name})" "已监听 :1053，DNS 重定向已关闭（局域网/旁路 DNS 自主解析）" "network"
			elif [ "$dns_hijack_mode" = "2" ]; then
				if [ -n "$dns6_pkts" ]; then
					_add_chk "dns" "ok" "DNS 引擎就绪 (${dns_plan_name})" "已监听 :1053（IPv4/IPv6 双栈），DNS 重定向至本机 :53（兼容 dnsmasq / AGH，命中 IPv4 ${dns_pkts} 包 / IPv6 ${dns6_pkts} 包）" "network"
				else
					_add_chk "dns" "ok" "DNS 引擎就绪 (${dns_plan_name})" "已监听 :1053，DNS 重定向至本机 :53（兼容 dnsmasq / AGH，命中 ${dns_pkts} 包）" "network"
				fi
			elif [ -n "$dns6_pkts" ]; then
				_add_chk "dns" "ok" "DNS 引擎就绪 (${dns_plan_name})" "已监听 :1053（IPv4/IPv6 双栈），DNS 重定向至 :1053（命中 IPv4 ${dns_pkts} 包 / IPv6 ${dns6_pkts} 包）" "network"
			else
				_add_chk "dns" "ok" "DNS 引擎就绪 (${dns_plan_name})" "已监听 :1053，DNS 重定向至 :1053（命中 ${dns_pkts} 包）" "network"
			fi
		else
			_add_chk "dns" "err" "DNS 引擎异常 (${dns_plan_name})" "进程存活=${dns_up}，:1053 监听=${dns_port_ok}" "processes"
		fi

		if [ "$nat_ready" = "true" ] || [ "$mangle_ready" = "true" ]; then
			if [ "$tproxy_v4_active" = "true" ] && [ "$pol_v4" != "true" ]; then
				_add_chk "fw" "err" "IPv4 TPROXY 策略路由缺失" "mangle 表已启用 IPv4 TPROXY 转发，但未检测到 fwmark 0x7 → local lo 策略路由 (table 346)，UDP 透明代理会失效" "network"
			elif [ "$tproxy_v6_active" = "true" ] && [ "$pol_v6" != "true" ]; then
				_add_chk "fw" "err" "IPv6 TPROXY 策略路由缺失" "ip6tables mangle 表已启用 IPv6 TPROXY 转发，但未检测到 IPv6 fwmark 0x7 → local lo 策略路由 (table 346)，IPv6 UDP 透明代理会失效" "network"
			elif [ "$ipset_cnt" -eq 0 ]; then
				_add_chk "fw" "warn" "未检测到 fancyss ipset 集合" "防火墙链已挂入，但 ipset 集合数为 0，请核查规则加载" "network"
			elif [ "$tproxy_v4_active" = "true" ] || [ "$tproxy_v6_active" = "true" ]; then
				_add_chk "fw" "ok" "防火墙、ipset 与 TPROXY 策略路由就绪" "TCP 入口 ${tcp_pkts} 包 / UDP 入口 ${udp_pkts} 包 / ipset ${ipset_cnt} 个" "network"
			else
				_add_chk "fw" "ok" "防火墙与 ipset 规则就绪" "TCP 入口 ${tcp_pkts} 包 / ipset ${ipset_cnt} 个（UDP 透明代理未开启）" "network"
			fi
		else
			_add_chk "fw" "err" "未检测到 SHADOWSOCKS 防火墙规则" "nat/mangle PREROUTING 均未挂入代理链，透明代理未接管流量" "network"
		fi

		if [ "$v6_req" = "true" ] && [ "$v6_en" != "true" ] && [ -n "$v6_reason" ]; then
			local v6_msg=""
			case "$v6_reason" in
			ip6tables_unavailable) v6_msg="固件缺少 ip6tables 支持" ;;
			ipset6_unavailable) v6_msg="固件缺少 IPv6 ipset 支持" ;;
			redirect6_unavailable) v6_msg="固件缺少 ip6tables NAT REDIRECT 支持" ;;
			*) v6_msg="$v6_reason" ;;
			esac
			_add_chk "ipv6" "warn" "IPv6 代理已回退纯 IPv4" "已勾选 IPv6 代理，但${v6_msg}，本次仅代理 IPv4 并过滤代理域名 AAAA" "network"
		elif [ "$v6_req" = "true" ] && [ "$v6_def" = "true" ]; then
			_add_chk "ipv6" "info" "IPv6 代理等待线路就绪" "当前 WAN IPv6 尚未就绪，已先以纯 IPv4 运行并启动后台监测（就绪后自动拉起双栈）" "network"
		elif [ "$v6_udp_deg" = "true" ]; then
			_add_chk "ipv6" "info" "IPv6 仅启用 TCP 透明代理" "当前固件缺少 IPv6 TPROXY 或策略路由，IPv6 TCP 代理正常，IPv6 UDP 已自动跳过" "network"
		fi

		if [ "$is_vnode" = "true" ] || [ "$total_vnodes" -gt 0 ]; then
			if [ "$xray_caps" = "fancyss-vnode:v2" ]; then
				if [ "$is_vnode" = "true" ] && [ "$vnode_json" != "null" ]; then
					if [ "$vh" -eq 0 ] && [ "$vm" -gt 0 ] && [ "$xray_api_ready" = "true" ]; then
						_add_chk "vnode" "warn" "虚拟节点暂无健康成员" "当前活跃/健康成员 0/${vm}，请检查节点连通性或触发立即复测" "overview"
					elif [ -n "$vl" ]; then
						_add_chk "vnode" "info" "虚拟节点处于手动锁定状态" "健康成员 ${vh}/${vm}，当前手动锁定出口（可在账号/节点页恢复自动调度）" "overview"
					else
						_add_chk "vnode" "ok" "虚拟节点双轨调度正常" "Xray 支持 [fancyss-vnode:v2]，健康成员 ${vh}/${vm}" "overview"
					fi
				else
					_add_chk "vnode" "ok" "Xray 支持虚拟节点双轨调度" "内核版本 ${xray_ver} (${xray_bld}) 包含 [fancyss-vnode:v2] 标记" "binaries"
				fi
			else
				_add_chk "vnode" "err" "Xray 内核不支持虚拟节点扩展" "当前 Xray (${xray_ver:-未知}) 缺少 [fancyss-vnode:v2] 标记，疑似被替换为官方原版" "binaries"
			fi
		fi
	fi

	# System resource check
	local res_lvl="ok" res_notes=""
	if [ "$mem_total" -gt 0 ] && [ "$mem_pct" -ge 90 ]; then
		res_lvl="err"; res_notes="内存占用偏高 (${mem_pct}%)"
	elif [ "$mem_total" -gt 0 ] && [ "$mem_pct" -ge 80 ]; then
		res_lvl="warn"; res_notes="内存占用较高 (${mem_pct}%)"
	fi
	if [ "$jffs_tot" -gt 0 ] && [ "$jffs_avail" -lt 2048 ]; then
		res_lvl="err"; res_notes="${res_notes:+${res_notes}；}/jffs 剩余不足 2MB"
	elif [ "$jffs_tot" -gt 0 ] && [ "$jffs_avail" -lt 5120 ]; then
		[ "$res_lvl" = "ok" ] && res_lvl="warn"
		res_notes="${res_notes:+${res_notes}；}/jffs 剩余偏少"
	fi
	if [ "$ct_max" -gt 0 ] && [ "$ct_pct" -ge 80 ]; then
		res_lvl="warn"; res_notes="${res_notes:+${res_notes}；}conntrack 连接追踪占满风险 (${ct_cnt}/${ct_max})"
	fi
	if [ "$res_lvl" = "ok" ]; then
		_add_chk "resources" "ok" "系统资源水位健康" "内存已用 ${mem_pct}%（fancyss 占 $((total_rss_kb / 1024))MB），/jffs 剩余 $((jffs_avail / 1024))MB，conntrack ${ct_cnt}/${ct_max}" "overview"
	else
		_add_chk "resources" "$res_lvl" "系统资源水位告警" "${res_notes}" "overview"
	fi

	t1="$(_now_uptime)"
	elapsed="$(_elapsed_ms "$t0" "$t1")"

	jq -cn \
		--argjson gen "$(date +%s 2>/dev/null || echo 0)" \
		--argjson ms "$(_safe_uint "$elapsed" 0)" \
		--argjson enabled "$enabled_bool" \
		--argjson suspended "$susp_bool" \
		--arg suspCode "$susp_code" \
		--arg suspReason "$susp_reason" \
		--argjson suspSince "${susp_since:-0}" \
		--arg model "$model" --arg fwType "$fw_type" --arg fwVer "$fw_ver" \
		--arg kernel "$kernel" --arg arch "$arch" --arg rtime "$router_time" \
		--arg loadAvg "$load_avg" --argjson sysUp "$(_safe_uint "$sys_uptime" 0)" --argjson plugUp "${plugin_uptime:--1}" \
		--arg pkgName "$pkg_name" --arg pkgVer "$pkg_ver" \
		--argjson mTot "$mem_total" --argjson mAvail "$mem_avail" --argjson mUsed "$mem_used" --argjson mPct "$mem_pct" \
		--argjson jTot "$jffs_tot" --argjson jAvail "$jffs_avail" --argjson jPct "$jffs_pct" \
		--argjson tTot "$tmp_tot" --argjson tAvail "$tmp_avail" --argjson tPct "$tmp_pct" \
		--argjson ctCnt "$ct_cnt" --argjson ctMax "$ct_max" --argjson ctPct "$ct_pct" \
		--arg modeId "${eff_mode:-0}" --arg modeName "$(GET_MODE_NAME "$eff_mode")" \
		--arg proxyCore "$proxy_core" --arg nodeId "$node_id" --arg nodeName "$node_name" --arg nodeType "$node_type" \
		--argjson isVnode "$is_vnode" --argjson vnode "$vnode_json" \
		--argjson devGrp "$dev_grp_cnt" --argjson ruleGrp "$rule_grp_cnt" --argjson totVnode "$total_vnodes" \
		--argjson xapi "$xray_api_ready" --arg xcaps "$xray_caps" --arg xver "$xray_ver" --arg xbld "$xray_bld" --arg ronly "$route_only_state" \
		--arg dnsPlan "$dns_plan_num" --arg dnsName "$dns_plan_name" --arg dnsMode "$dns_mode_lbl" \
		--argjson dnsHijack "$dns_hijack" --arg dnsHijackMode "$dns_hijack_mode" --argjson dnsHijackPort "$dns_hijack_port" --arg wanDnsRaw "$wan_dns_raw" --arg wanDns6Raw "$wan_dns6_raw" \
		--argjson udpEn "$udp_en" --argjson v6En "$v6_en" --argjson v6Def "$v6_def" --arg bridge "$bridge" \
		--arg statusMon "$(GET_STATUS_MONITOR)" --arg ruleDate "$rule_date" \
		--arg ruleUpd "$(GET_RULE_UPDATE)" --arg subsUpd "$(GET_SUBS_UPDATE)" \
		--arg subsSum "$subs_sum" --argjson nodeCnt "$node_cnt" --arg nodeDist "$node_dist" \
		--argjson blkD "$blk_d" --argjson blkI "$blk_i" --argjson whtD "$wht_d" --argjson whtI "$wht_i" \
		--argjson natR "$nat_ready" --argjson manR "$mangle_ready" --argjson tp4 "$tproxy_v4_active" --argjson tp6 "$tproxy_v6_active" --argjson pol4 "$pol_v4" --argjson pol6 "$pol_v6" \
		--arg dnsP "$dns_pkts" --arg tcpP "$tcp_pkts" --arg udpP "$udp_pkts" --argjson ipsetC "$ipset_cnt" \
		--arg procRows "$proc_rows" --argjson totalRssKb "$total_rss_kb" \
		--argjson bins "$bins_obj" --arg chkRows "$chk_rows" '
		{
			ok: true,
			schemaVersion: 2,
			generatedAt: $gen,
			elapsedMs: $ms,
			enabled: $enabled,
			suspended: $suspended,
			suspendCode: $suspCode,
			suspendReason: $suspReason,
			suspendSince: $suspSince,
			system: {
				model: $model,
				fwType: $fwType,
				fwVer: $fwVer,
				kernel: $kernel,
				arch: $arch,
				routerTime: $rtime,
				uptimeSec: $sysUp,
				pluginUptimeSec: $plugUp,
				loadAvg: $loadAvg,
				pkgName: $pkgName,
				pkgVersion: $pkgVer,
				mem: { totalKb: $mTot, availKb: $mAvail, usedKb: $mUsed, usedPct: $mPct },
				jffs: { totalKb: $jTot, availKb: $jAvail, usedPct: $jPct },
				tmp: { totalKb: $tTot, availKb: $tAvail, usedPct: $tPct },
				conntrack: { count: $ctCnt, max: $ctMax, usedPct: $ctPct }
			},
			runtime: {
				mode: $modeId,
				modeName: $modeName,
				proxyCore: $proxyCore,
				nodeId: $nodeId,
				nodeName: $nodeName,
				nodeType: $nodeType,
				isVirtualNode: $isVnode,
				vnode: $vnode,
				shunt: {
					deviceGroupCount: $devGrp,
					ruleGroupCount: $ruleGrp,
					totalVNodes: $totVnode,
					xrayApiReady: $xapi,
					xrayCaps: $xcaps,
					xrayVersion: $xver,
					xrayBuild: $xbld,
					routeOnly: $ronly
				},
				dns: {
					plan: $dnsPlan,
					planName: $dnsName,
					modeName: $dnsMode,
					hijack: $dnsHijack,
					hijackMode: $dnsHijackMode,
					hijackPort: $dnsHijackPort,
					listenPort: 1053,
					wanDns: ($wanDnsRaw | split("\n") | map(select(length>0))),
					wanDns6: ($wanDns6Raw | split("\n") | map(select(length>0)))
				},
				network: {
					udpTproxy: $udpEn,
					ipv6Enabled: $v6En,
					ipv6Deferred: $v6Def,
					bridge: $bridge,
					statusMonitor: $statusMon,
					ruleDate: $ruleDate,
					ruleUpdate: $ruleUpd,
					subsUpdate: $subsUpd,
					subsSummary: $subsSum,
					nodeCount: $nodeCnt,
					nodeDist: $nodeDist,
					blackDomain: $blkD,
					blackIp: $blkI,
					whiteDomain: $whtD,
					whiteIp: $whtI
				}
			},
			firewallSummary: {
				natReady: $natR,
				mangleReady: $manR,
				tproxyV4Active: $tp4,
				tproxyV6Active: $tp6,
				dnsHijackPkts: $dnsP,
				tcpProxyPkts: $tcpP,
				udpProxyPkts: $udpP,
				policyRuleV4Ready: $pol4,
				policyRuleV6Ready: $pol6,
				ipsetCount: $ipsetC
			},
			processes: {
				totalRssKb: $totalRssKb,
				items: ($procRows | split("\n") | map(select(length>0) | split("\t") | {
					group: .[0],
					name: .[1],
					bin: .[2],
					role: .[3],
					running: (.[4] == "1"),
					expected: (.[5] == "1"),
					pids: ((.[6] // "") | split(",") | map(select(length>0) | tonumber? // .)),
					ports: ((.[7] // "") | split(",") | map(select(length>0) | tonumber? // .)),
					rssKb: ((.[8] // "0") | tonumber? // 0),
					uptimeSec: ((.[9] // "0") | tonumber? // 0)
				}))
			},
			binaries: { cached: ($bins.cached // false), items: ($bins.items // []) },
			checks: ($chkRows | split("\n") | map(select(length>0) | split("\t") | {
				id: .[0], level: .[1], title: .[2], detail: .[3], targetTab: (.[4] // "overview")
			}))
		}'
}

# Human-readable CLI / legacy fallback formatter powered by the same JSON collectors
print_plain_report() {
	local lite="" net=""
	lite="$(cmd_json_lite)"
	net="$(cmd_json_net)"
	printf '%s\n' "$lite" | jq -r '
		"==================== fancyss 运行状态诊断报告 ====================",
		"状态：" + (if .enabled then "运行中" else "已关闭" end) + " | 耗时：" + (.elapsedMs|tostring) + "ms",
		"路由型号：" + .system.model + " | 固件：" + .system.fwType + " " + .system.fwVer,
		"内核架构：" + .system.kernel + " (" + .system.arch + ") | 负载：" + .system.loadAvg,
		"插件版本：" + .system.pkgName + " " + .system.pkgVersion,
		"系统资源：内存已用 " + (.system.mem.usedPct|tostring) + "% (fancyss " + ((.processes.totalRssKb/1024)|floor|tostring) + "MB) | /jffs 剩余 " + ((.system.jffs.availKb/1024)|floor|tostring) + "MB | conntrack " + (.system.conntrack.count|tostring) + "/" + (.system.conntrack.max|tostring),
		"运行模式：" + .runtime.modeName + " | 核心：" + .runtime.proxyCore + " | 主出口：" + .runtime.nodeName + " (" + .runtime.nodeType + ")",
		"DNS 引擎：" + .runtime.dns.planName + "(" + .runtime.dns.modeName + ") | 劫持：" + (if .runtime.dns.hijack then "开" else "关" end) + " | UDP：" + (if .runtime.network.udpTproxy then "开" else "关" end) + " | IPv6：" + (if .runtime.network.ipv6Enabled then "开" else "关" end),
		"",
		"[健康自检]",
		(.checks[] | "  [" + (.level | ascii_upcase) + "] " + .title + " — " + .detail),
		"",
		"[核心进程]",
		(.processes.items[] | "  " + .name + "\t" + (if .running then "UP" else "DOWN" end) + "\tPID:" + ((.pids|map(tostring)|join(",")) | if .=="" then "-" else . end) + "\tPORT:" + ((.ports|map(tostring)|join(",")) | if .=="" then "-" else . end) + "\tRSS:" + ((.rssKb/1024*10|floor/10)|tostring) + "MB\t" + .role),
		"",
		"[组件版本]",
		(.binaries.items[] | "  " + .name + "\t" + .version + (if (.caps|length)>0 then " [" + .caps + "]" else "" end) + "\t" + .note)
	'
	printf '\n[ipset 集合]\n'
	printf '%s\n' "$net" | jq -r '.ipsets[] | "  " + .name + "\t" + .type + "\t条目:" + (.entries|tostring) + "\t内存:" + (.memBytes|tostring) + "B"'
	printf '\n[策略路由]\n'
	printf '%s\n' "$net" | jq -r '(.policyRoutes.ipv4Rules[] | "  v4: " + .), (.policyRoutes.tables[] | "  table " + .table + " (" + .family + "): " + (.lines | join("; ")))'
	printf '\n[iptables IPv4]\n'
	printf '%s\n' "$net" | jq -r '.iptablesV4[] | "--- " + .table + " " + .chain + " (active " + (.activeRules|tostring) + "/" + (.totalRules|tostring) + ") ---\n" + (.lines | join("\n")) + "\n"'
}

if [ "$1" = "json" ] && [ "$2" = "lite" ]; then
	cmd_json_lite
	exit 0
fi

if [ "$1" = "ws" ]; then
	print_plain_report
	echo XU6J03M6
	exit 0
fi

if [ "$#" = "1" ]; then
	http_response "$1"
fi

PROC_STATUS_FILE="/tmp/upload/ss_proc_status.txt"
PROC_STATUS_TMP="${PROC_STATUS_FILE}.tmp.$$"
rm -f "${PROC_STATUS_TMP}" "${PROC_STATUS_FILE}"
print_plain_report >"${PROC_STATUS_TMP}" 2>&1
mv -f "${PROC_STATUS_TMP}" "${PROC_STATUS_FILE}"
