#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

. /koolshare/scripts/ss_admin_policy.sh
if fss_admin_uint "$1"; then
	case "$#:$2" in 2:start|2:restart|2:start_by_ws|2:stop) ;; *) fss_admin_reject_rpc "$1"; exit 1 ;; esac
else
	case "$#:$1" in 1:start|1:start_by_ws|1:stop|1:test) ;; *) exit 1 ;; esac
fi

source /koolshare/scripts/base.sh
. /koolshare/scripts/ss_log.sh
action=${2:-$1}
if [ "$action" = test ]; then sleep 100; exit; fi
# Preserve the explicit stop path for an unresponsive startup. Normal saves
# wait for one another; only an explicit stop cancels a running worker.
interrupt_config_workers() {
	local pid arg1 arg2 arg3 arg4 script act victims=""
	for pid in $(ps w 2>/dev/null | awk '/[s]s_config[.]sh|[s]sconfig[.]sh|[NS]99shadowsocks[.]sh|[s]s_shunt_engine[.]sh/{print $1}'); do
		[ "$pid" != "$$" ] && [ "$pid" != "$PPID" ] && [ -r "/proc/$pid/cmdline" ] || continue
		arg1=""; arg2=""; arg3=""; arg4=""
		{ read -r arg1; read -r arg2; read -r arg3; read -r arg4; } <<-EOF
		$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | head -n 4)
		EOF
		case "$arg1" in
		sh|*/sh)
			script="$arg2"; act="$arg3"
			if [ "$script" = "/koolshare/scripts/ss_config.sh" ]; then
				case "$act" in ''|*[!0-9]*) ;; *) act="$arg4" ;; esac
			fi ;;
		*)
			script="$arg1"; act="$arg2"
			if [ "$script" = "/koolshare/scripts/ss_config.sh" ]; then
				case "$act" in ''|*[!0-9]*) ;; *) act="$arg3" ;; esac
			fi ;;
		esac
		[ "$act" != stop ] || continue
		case "$script" in
		/koolshare/scripts/ss_config.sh|/koolshare/ss/ssconfig.sh|/koolshare/init.d/[NS]99shadowsocks.sh|/koolshare/ss/ss_shunt_engine.sh)
			victims="$victims $pid"
			kill -TERM "$pid" 2>/dev/null || : ;;
		esac
	done
	if [ -n "$victims" ]; then
		usleep 500000 2>/dev/null || sleep 1
		for pid in $victims; do
			kill -9 "$pid" 2>/dev/null || :
		done
	fi
}
if [ "$action" = stop ]; then
	if ! (exec 9>/var/lock/fancyss.lock; flock -n 9) || ! (exec 9>/var/lock/koolss.lock; flock -n 9); then
		_can_interrupt=0
		if [ ! -s /koolshare/configs/fancyss/shunt-ledger/ingress ]; then
			_can_interrupt=1
		elif [ ! -s /koolshare/configs/fancyss/shunt-ledger/txn.json ] && [ ! -d /tmp/fancyss-host/change ]; then
			# Give a normal in-flight start/apply up to 3s to settle cleanly; if still stuck
			# (and not inside an active hot-reload transaction), break the lock so stop cannot deadlock.
			_wait_i=0
			while [ "$_wait_i" -lt 6 ]; do
				if (exec 9>/var/lock/fancyss.lock; flock -n 9) && (exec 9>/var/lock/koolss.lock; flock -n 9); then
					break
				fi
				usleep 500000 2>/dev/null || sleep 1
				_wait_i=$((_wait_i + 1))
			done
			if ! (exec 9>/var/lock/fancyss.lock; flock -n 9) || ! (exec 9>/var/lock/koolss.lock; flock -n 9); then
				[ ! -s /koolshare/configs/fancyss/shunt-ledger/txn.json ] && [ ! -d /tmp/fancyss-host/change ] && _can_interrupt=1
			fi
		fi
		if [ "$_can_interrupt" = 1 ]; then
			interrupt_config_workers
			# A killed worker may have left its lock FD in a detached daemon.
			for file in /var/lock/koolss.lock /var/lock/fancyss.lock; do
				(exec 9>"$file"; flock -n 9) || rm -f "$file"
			done
		fi
	fi
fi
# HTTP form writes and their apply run in the same order. Keep lock files
# in place so concurrent waiters continue to refer to the same inode.
if [ "${FSS_CONFIG_FORM_LOCK:-0}" != 1 ]; then
	exec 8>/var/lock/fancyss.lock
	flock -x 8 || exit 1
fi

pre_start(){
	local postsave_ids
	. /koolshare/scripts/ss_jq.sh
	if ! fss_prepare_jq; then
		apply_progress full "缺少 jq，准备自动关闭插件"
		fss_jq_missing_close_in_five
		return 1
	fi
	export FSS_JQ_PREPARED=1
	postsave_ids=$(dbus get fss_node_postsave_ids)
	if [ -n "$postsave_ids" ] && [ -x /koolshare/scripts/ss_node_postsave.sh ]; then
		/bin/sh /koolshare/scripts/ss_node_postsave.sh rebuild "$postsave_ids" || {
			echo_date "❌ 启动失败：[节点预处理] 节点保存后索引重建（ss_node_postsave.sh）失败。"
			return 1
		}
		dbus remove fss_node_postsave_ids
	fi
}

start_fancyss(){
	apply_progress full
	/bin/sh /koolshare/ss/ssconfig.sh restart
}

# Keep per-request results in RAM so another tab's save cannot satisfy this one.
. /koolshare/scripts/ss_partial_apply.sh
if fss_admin_uint "$1"; then
	result_dir=/var/run/fancyss-apply-results
	(umask 077; mkdir -p "$result_dir/logs") || exit 1
	# ASUS BusyBox find may lack -mmin. Keep the latest 64 completions.
	( cd "$result_dir" || exit; ls -t | grep '^[0-9][0-9]*$' | sed -n '64,$p' | while IFS= read -r old; do
		case "$old" in ''|*[!0-9]*) continue ;; esac
		rm -f "./$old" "./$old.tmp" "logs/$old"
	done )
	request_log=$result_dir/logs/$1
	(umask 077; : >"$request_log") || exit 1
	export FSS_APPLY_RESULT="$result_dir/$1"
	FSS_APPLY_OLD_PID=$(apply_xray_pid)
	. /koolshare/scripts/ss_jq.sh
	if fss_prepare_jq 2>/dev/null; then
		FSS_APPLY_OLD_TAG=$(apply_default_tag)
	else
		FSS_APPLY_OLD_TAG=""
	fi
	export FSS_APPLY_OLD_PID FSS_APPLY_OLD_TAG
	init_log_banner=0
	if [ "$action" = restart ]; then
		apply_progress full "正在准备重启【科学上网】"
		init_log_banner=restart
	elif [ "$action" = stop ]; then
		if ! { [ "${FSS_CHECK_STOPPED:-0}" = 1 ] && [ "$(dbus get ss_basic_enable)" = 0 ] &&
			[ "$(dbus get ss_basic_status)" = 0 ] && [ "$(dbus get ss_basic_wait)" != 1 ] &&
			[ -z "$FSS_APPLY_OLD_PID" ]; }; then
			apply_progress stop "正在准备关闭【科学上网】"
			init_log_banner=stop
		else
			apply_progress checking
		fi
	elif [ "$action" = start ] && [ -z "$FSS_APPLY_OLD_PID" ] && [ ! -s /tmp/fancyss-host/active ]; then
		apply_progress full "正在准备启动【科学上网】"
		init_log_banner=start
	else
		apply_progress checking
	fi
	if [ "$init_log_banner" != 0 ]; then
		{
			echo_date "======================= 梅林固件 - 【科学上网】 ========================"
			echo_date ""
			case "$init_log_banner" in
			restart)
				echo_date "------------------------- 重启【科学上网】 -----------------------------"
				echo_date "🚀 正在准备重启【科学上网】，检查运行依赖与节点配置..." ;;
			stop)
				echo_date "------------------------- 关闭【科学上网】 -----------------------------"
				echo_date "🛑 正在准备关闭【科学上网】服务..." ;;
			start)
				echo_date "------------------------- 启动【科学上网】 -----------------------------"
				echo_date "🚀 正在准备启动【科学上网】，检查运行依赖与节点配置..." ;;
			esac
		} >>"$request_log"
		export FSS_BANNER_EMITTED=1
	fi
fi
log=/tmp/upload/ss_log.txt
: >"$log" || exit 1
if fss_admin_uint "$1"; then http_response "$1"; fi

run_config_action() (
	# Long-lived services must not inherit the form lock.
	exec 8>&-
	export FSS_SSLOG_CAPTURED=1
	case "$action" in
	start)
		export FSS_GLOBAL_APPLY=1
		pre_start || exit 1
		if fss_admin_uint "$1"; then /bin/sh /koolshare/ss/ssconfig.sh apply; else start_fancyss; fi ;;
	restart)
		export FSS_FORCE_RESTART=1
		pre_start || exit 1
		[ "$(dbus get ss_basic_enable)" = 1 ] && start_fancyss ;;
	start_by_ws) pre_start && start_fancyss ;;
	stop)
		if [ "${FSS_CHECK_STOPPED:-0}" = 1 ] && [ "$(dbus get ss_basic_enable)" = 0 ] &&
			[ "$(dbus get ss_basic_status)" = 0 ] && [ "$(dbus get ss_basic_wait)" != 1 ] &&
			[ -z "$FSS_APPLY_OLD_PID" ] && ! ( . /koolshare/scripts/ss_listeners.sh; fss_socks_listener >/dev/null ); then
			apply_progress off
			echo_date "配置未更改，插件已停用。"
		else
			apply_progress stop
			/bin/sh /koolshare/ss/ssconfig.sh stop
		fi ;;
	esac
)
if fss_admin_uint "$1"; then
	# Hooks can leave children running with stdout open. Write to a regular file;
	# only the worker's PID and its exit status travel over the notification pipe.
	(
		run_config_action "$@" >>"$request_log" 2>&1 &
		worker=$!
		echo "$worker"
		wait "$worker"; echo "$?"
	) | (
		# FD 3 keeps its read offset between copies. Completion wakes read immediately.
		IFS= read -r worker || exit 1
		result=""
		while kill -0 "$worker" 2>/dev/null; do
			cat <&3 || exit 1
			IFS= read -r -t 1 result && break
		done
		[ -n "$result" ] || IFS= read -r result || exit 1
		cat <&3 || exit 1
		exit "$result"
	) 3<"$request_log" >>"$log"
	rc=$?
	read -r phase scope rest <"$FSS_APPLY_RESULT" || scope=checking
	note=""
	case "$scope" in
	preview) note="应用范围需要重新确认，请重新预览高级分流配置。" ;;
	checking)
		if [ "$rc" = 0 ]; then
			note="配置操作未执行，请检查服务入口日志。"
			rc=1
		fi ;;
	full) [ "$(dbus get ss_basic_status)" = 1 ] || rc=1 ;;
	esac
	phase=ok; [ "$rc" = 0 ] || phase=error
	pid=$(apply_xray_pid)
	if [ "$rc" = 0 ] && fss_prepare_jq 2>/dev/null; then
		tag=$(apply_default_tag)
	else
		tag=""
	fi
	if [ "$scope" = shunt ] && [ "$rc" = 0 ] && [ -n "$tag" ] && [ "$tag" != "$FSS_APPLY_OLD_TAG" ]; then
		if [ "$(dbus get ss_basic_mode)" = 7 ]; then
			note="主节点已热切换：${FSS_APPLY_OLD_TAG:-未知} → $tag。"
		else
			note="Xray 节点已热切换：${FSS_APPLY_OLD_TAG:-未知} → $tag。"
		fi
	fi
	{
		[ -z "$note" ] || echo_date "$note"
		echo XU6J03M6
	} | tee -a "$request_log" >>"$log" || { phase=error; rc=1; }
	printf '%s %s %s %s %s %s\n' "$phase" "$scope" "${FSS_APPLY_OLD_PID:--}" "${pid:--}" "${FSS_APPLY_OLD_TAG:--}" "${tag:--}" >"$FSS_APPLY_RESULT.tmp" && mv -f "$FSS_APPLY_RESULT.tmp" "$FSS_APPLY_RESULT"
else
	run_config_action "$@" >>"$log" 2>&1
	rc=$?
	echo XU6J03M6 >>"$log"
	cat "$log"
fi
flock -u 8
exit "$rc"
