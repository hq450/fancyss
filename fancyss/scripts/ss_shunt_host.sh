#!/bin/sh
# Authenticated bridge jobs and ssconfig run this under the same writer
# locks. There is no browser-supplied script, file name, PID or RPC target.
. /koolshare/scripts/ss_shunt_transaction.sh || exit 1
. /koolshare/scripts/ss_shunt_dispatch.sh || exit 1
. /koolshare/scripts/ss_shunt_catalog.sh || exit 1
. /koolshare/scripts/ss_shunt_backup.sh || exit 1
. /koolshare/scripts/ss_pkg_meta.sh || exit 1

host_private() {
	[ ! -L "$1" ] && { [ -d "$1" ] || mkdir "$1"; } &&
		ls -nd "$1" | awk '$1=="drwx------" && $3==0{ok=1}END{exit !ok}'
}

# Resolve the firmware's LAN locally. Web requests never select interfaces.
host_lan() (
	local lan dir one=""
	lan=$(nvram get lan_ifname 2>/dev/null)
	[ -n "$lan" ] || lan=br0
	if [ ! -d "/sys/class/net/$lan/bridge" ];then
		# A stripped firmware or isolated namespace may lack nvram.
		set +f
		for dir in /sys/class/net/br*/bridge;do
			[ -d "$dir" ] || continue
			[ -z "$one" ] || exit 1
			one=${dir%/*}; one=${one##*/}
		done
		lan=$one
	fi
	printf '%s\n' "$lan" | grep -Eq '^br[0-9]{1,4}$' &&
		ip -4 addr show dev "$lan" | grep -q 'inet ' && echo "$lan"
)

host_lists() (
	local k data
	for k in white_domain white_ip black_domain black_ip; do
		data=$(dbus get "ss_wan_$k") || exit 1
		printf '%s' "$data" | base64 -d >"$k" || exit 1
	done
	jq -cn --rawfile wd white_domain --rawfile wi white_ip --rawfile bd black_domain --rawfile bi black_ip '
		def lines: split("\n")|map(sub("#.*$";"")|gsub("^\\s+|\\s+$";"")|select(length>0));
		{whiteDomains:($wd|lines),whiteCidrs:($wi|lines),blackDomains:($bd|lines),blackCidrs:($bi|lines)}'
)

# The same input is used for the stopped editor and first service start.
# The initial generation is published only after checking the actual service.
host_prepare() {
	local dns main mode ipv6
	fss_catalog_input >catalog && host_lists >lists || return 1
	dns=$(dbus get ss_basic_dns_plan)
	main=$(dbus get fss_node_current)
	[ -n "$main" ] || main=$(dbus get ssconf_basic_node)
	mode=$(dbus get ss_basic_mode)
	ipv6=$(dbus get ss_basic_proxy_ipv6)
	jq -cn --arg d "$dns" '{global:{ss_basic_dns_plan:$d}}' >dns.settings &&
		fss_restore_host dns.settings >caps || return 1
	jq -cen --slurpfile a archive --slurpfile cat catalog --slurpfile caps caps --slurpfile lists lists \
		--arg main "$main" --arg mode "${mode:-2}" --arg ipv6 "$ipv6" '
		$a[0] as $r | $cat[0].catalog + $caps[0] + {
			profiles:($r.appliedProfiles//$r.profiles),customPresets:($r.appliedCustomPresets//$r.customPresets//[]),
			mainId:$main,mainMode:($mode|tonumber),proxyIpv6:($ipv6=="1"),xrayLists:$lists[0]}' >initial
}

# Account, DNS and mode controls still live outside the profile editor.
# Project them onto both heads, never promote a saved draft on restart.
host_refresh_settings() {
	local action="$1" result lan
	lan=$(host_lan) || return 1
	if [ "$lan" != "$ingress" ] && [ ! -e /tmp/fancyss-host/active ];then
		printf '%s\n' "$lan" >"$ledger/ingress.next" &&
			mv "$ledger/ingress.next" "$ledger/ingress" || return 1
		ingress=$lan
	fi
	txn_action archive-load >archive && host_prepare && txn_action load applied >prior || return 1
	jq -cen --slurpfile from prior --slurpfile to initial '
		$from[0].snapshot as $a | $to[0] as $b |
		{op:"catalog-check",catalog:($b|{mainMode,proxyIpv6,capabilities,xrayLists,presets,rulesetRev,nodes})} |
		if $a.mainId==$b.mainId then . else
			.switchMain={fromId:$a.mainId,fromIdentity:([$a.nodes[]|select(.id==$a.mainId)][0].identity),
				toId:$b.mainId,toIdentity:([$b.nodes[]|select(.id==$b.mainId)][0].identity)}
		end' >settings || return 1
	fss_catalog_apply "$PWD/settings" "$PWD/settings.reply" &&
		result=$(jq -er 'select(.ok)|.status' settings.reply) || return 1
	if [ "$result" = applied ];then settings_applied=1;fi
}

host_first_start() {
	local key
	txn_action archive-load >archive && host_prepare || return 1
	jq -ce 'select(.mainId!="")|{op:"seed",snapshot:.,options:{operation:"apply",hot:true,cron:0,dns:0}}' initial >seed &&
		key=$(txn_store <seed|jq -er .key) &&
		jq -ce '{snapshot:.snapshot,options:.options}' seed >first || return 1
	ingress=$(host_lan) || return 1
	printf '%s\n' "$ingress" >"$ledger/ingress.next" || return 1
	if host_engine replace "$ingress" "$PWD/first" && host_engine verify "$ingress" "$PWD/first" &&
		mv "$ledger/ingress.next" "$ledger/ingress" &&
		jq -ce --arg key "$key" '.op="init"|.verified={key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' seed |
			txn_store >head && jq -e --arg key "$key" '.applied.key==$key' head >/dev/null;then
		dbus set ss_basic_status=1
		return $?
	fi
	if [ ! -s "$ledger/state.json" ];then
		host_engine stop "$ingress" && rm -f "$ledger/ingress" "$ledger/ingress.next"
	fi
	return 1
}

host_engine() {
	/bin/sh /koolshare/ss/ss_shunt_engine.sh "$@" 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null
}

host_attached() {
	[ -s "$ledger/state.json" ] && [ -s "$ledger/ingress" ] && [ ! -L "$ledger/ingress" ] &&
		read -r ingress <"$ledger/ingress" && printf '%s\n' "$ingress" | grep -Eq '^br[0-9]{1,4}$'
}

txn_host_dirty() {
	[ -e /tmp/fancyss-host/change ] || [ -e /tmp/fancyss-host/helpers.pending ]
}
txn_host_verify() { host_engine verify "$ingress" "$1" "${2:-full}"; }
txn_host_restore() {
	local pending rid_undo=""
	if [ -s "$txn_dir/txn.json" ];then
		pending=$(txn_read pending) || return 1
	else
		pending='{}'
	fi
	if [ -f /tmp/fancyss-host/active ] && [ -d /tmp/fancyss-host/change ]; then
		rid_undo="${txn_id:-}"
		[ -n "$rid_undo" ] || rid_undo=$(cat /tmp/fancyss-host/change/request.id 2>/dev/null || true)
		if [ -n "$rid_undo" ] && { [ ! -s "$txn_dir/txn.json" ] || printf '%s' "$pending" | jq -e '.pending!=null and .pending.tier < 4 and (.committed|not)' >/dev/null; }; then
			host_engine undo "$ingress" "$txn_work/restore" "$rid_undo"
			return $?
		fi
	fi
	txn_action load applied >"$txn_work/restore" || return 1
	host_engine replace "$ingress" "$txn_work/restore"
}
txn_host_finish() {
	local rid_fin="${txn_id:-}"
	[ -n "$rid_fin" ] || rid_fin=$(cat /tmp/fancyss-host/change/request.id 2>/dev/null || true)
	{ [ ! -d /tmp/fancyss-host/change ] && [ ! -d /tmp/fancyss-host/finished ]; } || host_engine finish "$ingress" - "$rid_fin"
}
txn_catalog_launch() {
	local candidate="$1" tool="${txn_tool:-/koolshare/bin/node-tool}" health=0
	catalog_hot=0
	catalog_tier=4
	catalog_verify_mode=full
	if [ "${FSS_FORCE_RESTART:-0}" != 1 ] && [ -s /tmp/fancyss-host/active ] && [ ! -d /tmp/fancyss-host/change ] &&
		txn_action load applied >"$txn_work/old"; then
		host_engine check "$ingress" "$txn_work/old" || health=$?
		if [ "$health" = 0 ] &&
			jq -cen --slurpfile a "$txn_work/old" --slurpfile b "$candidate" \
				'{baseRev:$b[0].snapshot.profiles.rev,running:$a[0].snapshot,candidate:$b[0].snapshot}' |
				"$tool" shunt-preview --stdin >"$txn_work/host.plan" &&
			jq -ce .options "$txn_work/old" >"$txn_work/old.options" &&
			jq -ce .options "$candidate" >"$txn_work/next.options" &&
			printf '{"healthy":true,"api":true}\n' >"$txn_work/host.facts" &&
			tier_plan "$txn_work/host.plan" "$txn_work/old.options" "$txn_work/next.options" "$txn_work/host.facts" >"$txn_work/confirmed.host"; then
			catalog_tier=$(jq -r .tier "$txn_work/confirmed.host")
			case "$catalog_tier" in
			0|1|2|3)
				txn_id="cat-${catalog_ticket:-$(tier_clock)}"
				if host_engine inplace "$ingress" "$candidate" "$txn_id" "$txn_dir"; then
					catalog_hot=1
					case "$catalog_tier" in
					0|1|2) catalog_verify_mode=local ;;
					3) catalog_verify_mode=dns ;;
					esac
					return 0
				fi
				host_engine undo "$ingress" "$txn_work/old" "$txn_id" || :
				host_engine finish "$ingress" - "$txn_id" || :
				return 1 ;;
			esac
		fi
	fi
	host_engine replace "$ingress" "$candidate"
}

host_run_plan() {
	local phase
	if jq -e '.tier==4' confirmed.host >/dev/null; then
		phase=$(tier_clock)
		host_engine replace "$ingress" "$PWD/next" && txn_mark restart || return 1
		printf 'restart %s\n' "$(( $(tier_clock)-phase ))" >execution
	else
		host_engine inplace "$ingress" "$PWD/next" "$txn_id" "$txn_dir"
	fi
}

# The authenticated editor already holds both service locks. Resolve an
# interrupted transaction before archive-load, without re-entering host_service
# or mixing the recovery receipt with the current job's result.
host_recover_locked() (
	local txn_dir="$ledger" txn_tool="$profile_tool" txn_id="" txn_work ingress
	host_attached && [ "$(dbus get ss_basic_enable)" = 1 ] || exit 1
	txn_work=$(fss_private_dir /tmp/fss-owner) || exit 1
	cleanup_host=$txn_work
	trap 'case "$cleanup_host" in /tmp/fss-owner.*) rm -rf "$cleanup_host" ;; esac' EXIT
	cd "$txn_work" && txn_recover || exit 1
	[ "$(dbus get ss_basic_status)" = 1 ] || dbus set ss_basic_status=1
)

# One firmware job owns the transaction until it has a verified receipt.
# A browser disconnect cannot cancel it and no long-lived job FIFO is needed.
host_apply() (
	local txn_dir="$ledger" txn_tool="$profile_tool" txn_work="$PWD" txn_id="$rid" ingress rc=0 start
	local apply_tier verify_mode
	start=$(awk '{printf "%.0f",$1*1000}' /proc/uptime)
	host_attached && [ "$(dbus get ss_basic_enable)" = 1 ] || exit 1
	if [ "${bridge_applied_loaded:-0}" = 1 ] && [ -s applied ]; then
		cp applied old || exit 1
	else
		txn_action load applied >old || exit 1
	fi
	if [ "${bridge_saved_unchanged:-0}" = 1 ] && [ -s saved ] && [ -s preview ]; then
		cp saved next && cp preview host.plan || exit 1
	else
		txn_action load saved >next || exit 1
		jq -cen --slurpfile a old --slurpfile b next \
			'{baseRev:$b[0].snapshot.profiles.rev,running:$a[0].snapshot,candidate:$b[0].snapshot}' |
			"$profile_tool" shunt-preview --stdin >host.plan || exit 1
	fi
	# A loss of readiness must never silently turn an approved live edit
	# into a restart. The engine checks the actual PIDs/API before mutation.
	jq -ce .options old >old.options && jq -ce .options next >next.options || exit 1
	local health=0
	host_engine check "$ingress" "$PWD/old" || health=$?
	jq -cn --argjson rc "$health" '{healthy:($rc==0 or $rc==2),api:($rc==0)}' >host.facts || exit 1
	tier_plan host.plan old.options next.options host.facts >confirmed.host || exit 1
	# A missing API or worker cannot raise the confirmed impact ceiling.
	# Keep the draft and require an explicit restart in that case.
	local ceiling=host.plan
	[ ! -f preview ] || ceiling=preview
	if ! jq -e --slurpfile approved "$ceiling" '.tier <= $approved[0].tier' confirmed.host >/dev/null;then
		jq -cn --arg id "$rid" '{ok:false,requestId:$id,done:true,status:"conflict",
			message:"运行环境已变化，已保留草稿。请重新预览或手动重启。"}' >runtime.result
		exit $?
	fi
	# Keep enough room for transaction metadata. Large candidates also
	# reserve rollback space in the engine before the first live mutation.
	if jq -e '.tier<4 and (.steps|length)>0' confirmed.host >/dev/null;then
		local free
		free=$(fss_free_kb /tmp/fancyss-host) || exit 1
		if [ "$free" -lt 512 ];then
			jq -cn --arg id "$rid" --slurpfile a old --slurpfile b next --slurpfile p confirmed.host '
				{ok:false,requestId:$id,done:true,status:"failed",tier:$p[0].tier,execution:[],
				 appliedRev:$a[0].snapshot.profiles.rev,savedRev:$b[0].snapshot.profiles.rev,
				 message:"临时空间不足，未切换运行配置，已保留草稿。"}' >runtime.result
			exit $?
		fi
	fi
	: >execution
	txn_backup confirmed.host || rc=$?
	apply_tier=$(jq -r .tier confirmed.host)
	case "$apply_tier" in
	0|1|2) verify_mode=local ;;
	3) verify_mode=dns ;;
	*) verify_mode=full ;;
	esac
	case "$rc" in
	0)
		if host_run_plan && txn_mark published &&
			txn_verify candidate "$verify_mode" &&
			jq -c --arg id "$txn_id" '{op:"mark",phase:"verified",requestId:$id,verified:.}' proof |
				txn_store | jq -e '.ok and .stage=="verified"' >/dev/null &&
			txn_proven commit >/dev/null && txn_proven ack >/dev/null; then
			txn_finish || exit 1
		else
			txn_recover || { dbus set ss_basic_status=0;exit 1; }
		fi ;;
	2) ;;
	*) exit 1 ;;
	esac
	jq -ce --arg id "$rid" --rawfile log execution --argjson t "$(( $(tier_clock)-start ))" 'select(.requestId==$id and .done==true) |
		. + {elapsedMs:$t,execution:($log|split("\n")|map(select(length>0)|split(" ")|{step:.[0],ms:(.[1]|tonumber)}))}' \
		result >runtime.result
)

host_kill_status_main() {
	local pid
	ps w 2>/dev/null | awk 'index($0, "/koolshare/scripts/ss_status_main.sh") && $0 !~ /awk/ {print $1}' |
		while read -r pid; do
			[ -n "$pid" ] && kill -9 "$pid" >/dev/null 2>&1 || :
		done
}

host_ensure_ws() {
	[ -x /koolshare/bin/websocketd ] && [ -f /koolshare/ss/websocket ] || return 0
	if ps w 2>/dev/null | grep -F "/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket" | grep -v grep >/dev/null 2>&1; then
		return 0
	fi
	if type start-stop-daemon >/dev/null 2>&1; then
		start-stop-daemon -S -q -b -m -p /var/run/fancyss-websocketd.pid \
			-x /koolshare/bin/websocketd -- --port=803 /koolshare/ss/websocket \
			3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 || :
	else
		(trap '' HUP; exec /koolshare/bin/websocketd --port=803 /koolshare/ss/websocket) \
			3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/tmp/upload/websocketd.log 2>&1 &
		echo $! >/var/run/fancyss-websocketd.pid 2>/dev/null || :
	fi
}

host_start_aux() {
	local force="${1:-0}" fo
	[ "$(dbus get ss_basic_wait)" != "1" ] || dbus remove ss_basic_wait >/dev/null 2>&1 || :
	host_ensure_ws
	[ -x /koolshare/bin/status-tool ] && [ -f /koolshare/scripts/ss_status_daemon.sh ] || return 0
	fo=$(dbus get ss_failover_enable 2>/dev/null)
	if [ "$fo" = 1 ]; then
		if [ "$force" = 1 ] ||
			! ps w 2>/dev/null | grep -E '(^| )/koolshare/bin/status-tool daemon( |$)' | grep -v grep >/dev/null 2>&1 ||
			! ps w 2>/dev/null | grep -F "/koolshare/scripts/ss_status_main.sh" | grep -v grep >/dev/null 2>&1; then
			host_kill_status_main
			(
				umask 022
				trap '' HUP
				/bin/sh /koolshare/scripts/ss_status_daemon.sh restart >/dev/null 2>&1 || :
				mkdir -p /tmp/upload >/dev/null 2>&1 || :
				echo "=========================================== start/restart ==========================================" >>/tmp/upload/ssf_status.txt
				echo "=========================================== start/restart ==========================================" >>/tmp/upload/ssc_status.txt
				exec /bin/sh /koolshare/scripts/ss_status_main.sh
			) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
		fi
	else
		host_kill_status_main
		if [ "$force" = 1 ] || [ ! -S /tmp/status-tool.sock ] ||
			! ps w 2>/dev/null | grep -E '(^| )/koolshare/bin/status-tool serve( |$)' | grep -v grep >/dev/null 2>&1; then
			(
				umask 022
				trap '' HUP
				exec /bin/sh /koolshare/scripts/ss_status_daemon.sh restart
			) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
		fi
	fi
}

host_stop_aux() {
	[ -x /koolshare/bin/status-tool ] && [ -f /koolshare/scripts/ss_status_daemon.sh ] || return 0
	host_kill_status_main
	/bin/sh /koolshare/scripts/ss_status_daemon.sh stop 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 || :
	rm -f /tmp/upload/ss_status.txt >/dev/null 2>&1 || :
}

# Recovery is callable directly at boot, without any browser, PID file
# from the prior boot or mutable request from an editor.
host_service() (
	umask 077
	local settings_applied=0 catalog_hot=0 catalog_tier=4 catalog_verify_mode=full ledger txn_dir txn_tool=/koolshare/bin/node-tool ingress txn_id="" txn_work action="$1" rc=0
	ledger=$(cd -P /koolshare/configs/fancyss/shunt-ledger && pwd -P) || exit 1
	txn_dir=$ledger
	exec 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock
	flock -x 8 && flock -x 9 || exit 1
	if [ ! -s "$ledger/state.json" ];then
		if [ -s "$ledger/ingress" ] || [ -s "$ledger/ingress.next" ];then
			read -r ingress <"$ledger/ingress" 2>/dev/null || read -r ingress <"$ledger/ingress.next" || exit 1
			host_engine stop "$ingress" && rm -f "$ledger/ingress" "$ledger/ingress.next" || exit 1
		fi
		if [ "$action" = stop ]; then host_stop_aux; exit 0; fi
		[ "$(dbus get ss_basic_enable)" = 1 ] || exit 0
		txn_work=$(fss_private_dir /tmp/fss-owner) || exit 1
		cd "$txn_work" || exit 1
		cleanup_host=$txn_work
		trap 'case "$cleanup_host" in /tmp/fss-owner.*) rm -rf "$cleanup_host" ;; esac' EXIT
		host_first_start || { echo_date "高级分流启动未通过核验，原档案已保留。"; exit 1; }
		host_start_aux 1
		echo_date "已自动载入高级分流配置。"
		exit 0
	fi
	host_attached || { echo_date "高级分流运行记录不完整。";exit 1; }
	if [ "$action" = stop ]; then
		host_stop_aux
		host_engine stop "$ingress" && dbus set ss_basic_status=0 || exit 1
		echo_date "高级分流已停止，保留已应用版和草稿。"
		exit 0
	fi
	[ "$(dbus get ss_basic_enable)" = 1 ] || exit 0
	txn_work=$(fss_private_dir /tmp/fss-owner) || exit 1
	cd "$txn_work" || exit 1
	cleanup_host=$txn_work
	trap 'case "$cleanup_host" in /tmp/fss-owner.*) rm -rf "$cleanup_host" ;; esac' EXIT
	if [ -s "$ledger/txn.json" ]; then txn_recover || exit 1; fi
	if [ -s "$ledger/catalog.pending" ]; then fss_catalog_recover || exit 1; fi
	fss_catalog_drain || echo_date "节点或规则库有冲突，继续使用已核验的运行版。"
	if [ "$action" = restart ] || [ "${FSS_GLOBAL_APPLY:-0}" = 1 ] || [ ! -s /tmp/fancyss-host/active ];then
		host_refresh_settings "$action" || { echo_date "无法核验主节点或当前策略，未发布修改。";exit 1; }
		if [ "$settings_applied" = 1 ];then
			dbus set ss_basic_status=1
			if [ "$catalog_hot" = 1 ]; then
				! type apply_progress >/dev/null 2>&1 || apply_progress shunt || :
				host_start_aux 0
				echo_date "已通过 Xray 热重载更新主节点和运行环境（Tier ${catalog_tier}），保留独立草稿。"
			else
				host_start_aux 1
				echo_date "已更新高级分流的主节点和运行环境，保留独立草稿。"
			fi
			exit 0
		fi
	fi
	[ "${FSS_GLOBAL_APPLY:-0}" != 1 ] || action=restart
	case "$action" in
	failover) exit 1 ;;
	start|start_nat|apply)
		if txn_verify applied; then
			echo_date "高级分流运行核验通过，保留当前出口和未应用草稿。"
			dbus set ss_basic_status=1 || exit 1
			host_start_aux 0
			exit 0
		fi ;;
	esac
	if txn_host_restore && txn_verify applied; then
		dbus set ss_basic_status=1 || exit 1
		host_start_aux 1
		echo_date "高级分流已恢复运行版 #$(jq -r .snapshot.profiles.rev expected)，暂存版保持不变。"
	else
		host_stop_aux
		dbus set ss_basic_status=0
		echo_date "高级分流恢复失败，保留已应用版，未切换到暂存版。"
		exit 1
	fi
)
