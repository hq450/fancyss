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

host_bridges() (
	set +f
	local dir name
	for dir in /sys/class/net/br*/bridge; do
		[ -d "$dir" ] || continue
		name=${dir%/*}; name=${name##*/}
		printf '%s\n' "$name" | grep -Eq '^br[0-9]{1,4}$' || continue
		ip -4 addr show dev "$name" | grep -q 'inet ' || continue
		printf '%s\n' "$name"
	done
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

# Only the signed-in preview can authorize a specific revision. Recompute
# all inputs under lock at confirmation, including the candidates for ingress.
host_prepare() {
	local dns page token
	bridge_live_source >source && fss_catalog_input >catalog && host_lists >lists || return 1
	if jq -e '.origin=="dbus" and .appliedRev==null' archive >/dev/null;then
		jq -ce --slurpfile x lists '{op:"archive-candidate",source:.,xrayLists:$x[0]}' source | bridge_store >adoption || return 1
		if jq -e .ok adoption >/dev/null; then
			jq -ce --slurpfile a adoption '.profiles=$a[0].profiles' archive >candidate || return 1
		else
			cp archive candidate || return 1
		fi
	else
		cp archive candidate || return 1
	fi
	# Resolve the host's effective limits and occupied sockets, not client hints.
	dns=$(dbus get ss_basic_dns_plan)
	jq -cn --arg d "$dns" '{global:{ss_basic_dns_plan:$d}}' >dns.settings &&
		fss_restore_host dns.settings >caps || return 1
	(host_bridges) | jq -Rsc 'split("\n")|map(select(length>0))|sort' >bridges || return 1
	jq -cen --slurpfile a candidate --slurpfile src source --slurpfile cat catalog --slurpfile caps caps --slurpfile lists lists '
		$a[0] as $r | $src[0] as $s |
		$cat[0].catalog + $caps[0] + {
			profiles:($r.appliedProfiles//$r.profiles),customPresets:($r.appliedCustomPresets//$r.customPresets//[]),
			mainId:($s.mainId//""),mainMode:(($s.dbus.ss_basic_mode//"0")|tonumber),
			proxyIpv6:($s.dbus.ss_basic_proxy_ipv6=="1"), xrayLists:$lists[0]}' >initial || return 1
	"$profile_tool" shunt-plan --stdin <initial >initial.plan || [ -s initial.plan ] || return 1
	jq -ce '{baseRev:.profiles.rev,running:.,candidate:.}' initial |
		"$profile_tool" shunt-preview --stdin >initial.preview || [ -s initial.preview ] || return 1
	page=$(bridge_page_signature) || return 1
	token=$({ cat initial source archive bridges; echo "$page"; } | "$profile_tool" shunt-digest --stdin) &&
		fss_profile_hash "$token" || return 1
	host_ticket="sha256:$token"
	host_reason=""
	if [ "$dns" = 2 ];then
		host_reason="当前接管入口只支持 ChinaDNS-NG，请先切换 DNS 方案。"
	elif [ "$(dbus get ss_basic_enable)" = 1 ] || [ "$(dbus get ss_basic_status)" = 1 ]; then
		host_reason="请先停用旧服务，再重新核对迁移。"
	elif ! jq -e '.mainId!="" and (.mainMode==7 or .mainMode==2)' initial >/dev/null; then
		host_reason="请先选择有效主节点，并使用 Xray 分流或大陆白名单模式。"
	elif ! jq -e 'length>0' bridges >/dev/null; then
		host_reason="尚未找到有 IPv4 地址的 LAN 网桥。"
	elif [ -f adoption ] && ! jq -e .ok adoption >/dev/null; then
		host_reason="旧配置有变化或存在无法等价迁移的项目，请重新核对后再迁移。"
	elif ! jq -e '.ok and .routingCompiled' initial.plan >/dev/null || ! jq -e .ok initial.preview >/dev/null; then
		host_reason="计划校验未通过，请核对节点、规则、端口和当前包型。"
	fi
}

host_onboard() {
	local host_reason host_ticket ingress key reply
	case "$method" in
	loadProfiles|confirmMigration) ;;
	*) bridge_error failed "请先确认首次迁移。";return ;;
	esac
	host_prepare || { bridge_error failed "无法核对主节点或运行能力，保留原配置。";return; }
	if [ "$method" = loadProfiles ]; then
		jq -cen --slurpfile a archive --slurpfile p initial --slurpfile plan initial.preview --slurpfile r body \
			--slurpfile ifs bridges --arg why "$host_reason" --arg ticket "$host_ticket" '
			$p[0] as $s | $a[0] as $ar |
			{ok:false,status:"migration_pending",requestId:$r[0].requestId,method:$r[0].method,
			 savedRev:$ar.savedRev,planId:$ticket,bridges:$ifs[0],message:$why,canActivate:($why==""),
			 devices:($s.profiles.devices|length),rules:([$s.profiles.devices[].rules[]?, $s.profiles.remaining_xray.rules[]?]|length),
			 mainName:([$s.nodes[]|select(.id==$s.mainId)][0].name//""),
			 issues:((($ar.migration.issues//[])+($plan[0].errors//[]))[:12]|map({code,message}))}'
		return
	fi
	[ -z "$host_reason" ] && jq -e --arg token "$host_ticket" --slurpfile allowed bridges \
		'.bridge as $i | .planId==$token and ($allowed[0]|index($i)!=null)' body >/dev/null ||
		{ bridge_error conflict "入口、节点、档案或运行状态已变化，请重新核对。";return; }
	ingress=$(jq -er .bridge body) || return 1
	jq -ce '{op:"seed",snapshot:.,options:{operation:"apply",hot:true,cron:0,dns:0}}' initial >seed || return 1
	key=$(bridge_store <seed | jq -er .key) || { bridge_error failed "首次候选生成失败，未接管。";return; }
	jq -ce '{snapshot:.snapshot,options:.options}' seed >first || return 1
	printf '%s\n' "$ingress" >"$ledger/ingress.next" || return 1
	host_engine replace "$ingress" "$PWD/first" && host_engine verify "$ingress" "$PWD/first" || {
		host_engine stop "$ingress" && rm -f "$ledger/ingress.next" || return 1
		bridge_error failed "首次启动或出口核验失败，已撤销本次接管。";return
	}
	if ! mv "$ledger/ingress.next" "$ledger/ingress" ||
		! jq -ce --arg key "$key" '.op="init"|.verified={key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' seed |
			bridge_store >head || ! jq -e --arg key "$key" '.applied.key==$key' head >/dev/null; then
		if [ ! -s "$ledger/state.json" ]; then
			rm -f "$ledger/ingress" "$ledger/ingress.next"
			host_engine stop "$ingress" || return 1
		fi
		bridge_error failed "未确认首次发布结果，请重新核对。";return
	fi
	dbus set ss_basic_enable=1 && dbus set ss_basic_status=1 || return 1
	jq -ce --arg i "$ingress" '{ok:true,status:"activated",bridge:$i,savedRev:.saved.rev,appliedRev:.applied.rev}' head | bridge_receipt
}

host_engine() {
	/bin/sh /koolshare/ss/ss_shunt_engine.sh "$@" 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null
}

host_attached() {
	[ -s "$ledger/state.json" ] && [ -s "$ledger/ingress" ] && [ ! -L "$ledger/ingress" ] &&
		read -r ingress <"$ledger/ingress" && printf '%s\n' "$ingress" | grep -Eq '^br[0-9]{1,4}$'
}

txn_host_verify() { host_engine verify "$ingress" "$1"; }
txn_host_restore() {
	local pending
	if [ -s "$txn_dir/txn.json" ];then
		pending=$(txn_read pending) || return 1
	else
		pending='{}'
	fi
	if printf '%s' "$pending" | jq -e '.pending!=null and .pending.tier < 4 and (.committed|not)' >/dev/null; then
		# Before the durable commit, revert in the running core. A reboot
		# loses the entire private workspace and needs a normal cold boot.
		if [ -f /tmp/fancyss-host/active ]; then
			host_engine undo "$ingress" "$txn_work/restore" "$txn_id"
			return $?
		fi
	fi
	txn_action load applied >"$txn_work/restore" || return 1
	host_engine replace "$ingress" "$txn_work/restore"
}
txn_host_finish() {
	{ [ ! -d /tmp/fancyss-host/change ] && [ ! -d /tmp/fancyss-host/finished ]; } || host_engine finish "$ingress" - "$txn_id"
}
txn_catalog_launch() { host_engine replace "$ingress" "$1"; }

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
	trap 'case "$txn_work" in /tmp/fss-owner.*) rm -rf "$txn_work" ;; esac' EXIT
	cd "$txn_work" && txn_recover || exit 1
	[ "$(dbus get ss_basic_status)" = 1 ] || dbus set ss_basic_status=1
)

# One firmware job owns the transaction until it has a verified receipt.
# A browser disconnect cannot cancel it and no long-lived job FIFO is needed.
host_apply() (
	local txn_dir="$ledger" txn_tool="$profile_tool" txn_work="$PWD" txn_id="$rid" ingress rc=0 start
	start=$(awk '{printf "%.0f",$1*1000}' /proc/uptime)
	host_attached && [ "$(dbus get ss_basic_enable)" = 1 ] || exit 1
	txn_action load applied >old && txn_action load saved >next || exit 1
	jq -cen --slurpfile a old --slurpfile b next \
		'{baseRev:$b[0].snapshot.profiles.rev,running:$a[0].snapshot,candidate:$b[0].snapshot}' |
		"$profile_tool" shunt-preview --stdin >host.plan || exit 1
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
	case "$rc" in
	0)
		if host_run_plan && txn_mark published &&
			txn_verify candidate &&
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

# Recovery is callable directly at boot, without any browser, PID file
# from the prior boot or mutable request from an editor.
host_service() (
	umask 077
	local ledger txn_dir txn_tool=/koolshare/bin/node-tool ingress txn_id="" txn_work action="$1" rc=0
	ledger=$(cd -P /koolshare/configs/fancyss/shunt-ledger && pwd -P) || exit 1
	txn_dir=$ledger
	exec 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock
	flock -x 8 && flock -x 9 || exit 1
	if [ ! -s "$ledger/state.json" ]; then
		# An interrupted first confirmation has no committed owner.
		if [ -f "$ledger/ingress" ]; then read -r ingress <"$ledger/ingress";else read -r ingress <"$ledger/ingress.next";fi
		host_engine stop "$ingress" && rm -f "$ledger/ingress" "$ledger/ingress.next" || exit 1
		echo_date "首次迁移尚未完成，已撤销未确认的入口。"
		exit 0
	fi
	host_attached || { echo_date "高级分流入口尚未确认，已保留配置。";exit 1; }
	if [ "$action" = stop ]; then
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
	case "$action" in
	failover) exit 1 ;;
	start|start_nat|apply)
		if txn_verify applied; then
			echo_date "高级分流运行核验通过，保留当前出口和未应用草稿。"
			dbus set ss_basic_status=1; exit $?
		fi ;;
	esac
	if txn_host_restore && txn_verify applied; then
		dbus set ss_basic_status=1 || exit 1
		echo_date "高级分流已恢复运行版 #$(jq -r .snapshot.profiles.rev expected)，暂存版保持不变。"
	else
		dbus set ss_basic_status=0
		echo_date "高级分流恢复失败，保留已应用版，未切换到暂存版。"
		exit 1
	fi
)
