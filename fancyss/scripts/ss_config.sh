#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

. /koolshare/scripts/ss_admin_policy.sh
if fss_admin_uint "$1"; then
	case "$#:$2" in 2:start|2:restart|2:start_shunt_hot|2:start_by_ws|2:stop) ;; *) fss_admin_reject_rpc "$1"; exit 1 ;; esac
else
	case "$#:$1" in 1:start|1:start_shunt_hot|1:start_by_ws|1:stop|1:test) ;; *) exit 1 ;; esac
fi

source /koolshare/scripts/base.sh
. /koolshare/scripts/ss_log.sh
action=${2:-$1}
if [ "$action" = test ]; then sleep 100; exit; fi
# Preserve the explicit stop path for an unresponsive startup. Normal saves
# wait for one another; only an explicit stop cancels a running worker.
interrupt_config_workers() {
	local pid arg1 arg2
	for pid in $(ps w | awk '/[s]s_config[.]sh|[s]sconfig[.]sh|[NS]99shadowsocks[.]sh/{print $1}'); do
		[ "$pid" != "$$" ] && [ -r "/proc/$pid/cmdline" ] || continue
		{ read -r arg1; read -r arg2; } <<-EOF
		$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | head -n 2)
		EOF
		case "$arg1" in sh|*/sh) arg1=$arg2 ;; esac
		case "$arg1" in
		/koolshare/scripts/ss_config.sh|/koolshare/ss/ssconfig.sh|/koolshare/init.d/[NS]99shadowsocks.sh)
			kill -9 "$pid" 2>/dev/null ;;
		esac
	done
}
if [ "$action" = stop ] && [ ! -s /koolshare/configs/fancyss/shunt-ledger/ingress ]; then
	if ! (exec 9>/var/lock/fancyss.lock; flock -n 9) || ! (exec 9>/var/lock/koolss.lock; flock -n 9); then
		interrupt_config_workers
		# A killed worker may have left its lock FD in a detached daemon.
		for file in /var/lock/koolss.lock /var/lock/fancyss.lock; do
			(exec 9>"$file"; flock -n 9) || rm -f "$file"
		done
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
	fss_prepare_jq || { echo_date "$FSS_JQ_HINT"; return 1; }
	export FSS_JQ_PREPARED=1
	postsave_ids=$(dbus get fss_node_postsave_ids)
	if [ -n "$postsave_ids" ] && [ -x /koolshare/scripts/ss_node_postsave.sh ]; then
		/bin/sh /koolshare/scripts/ss_node_postsave.sh rebuild "$postsave_ids" || return 1
		dbus remove fss_node_postsave_ids
	fi
}

start_fancyss(){
	apply_progress full
	/bin/sh /koolshare/ss/ssconfig.sh restart
}

start_fancyss_shunt_hot(){
	local hot_rc=0
	# Mixed saves must also consume already-saved cron, ACL and DNS changes.
	if apply_has_pending_transaction || apply_v2_active; then
		/bin/sh /koolshare/ss/ssconfig.sh apply
		return $?
	fi
	apply_progress shunt "等待应用 Xray 热重载"
	echo_date "[hot-reload] 尝试通过 Xray API 热更新出站/分流配置..."
	(
		exec 9>/var/lock/koolss.lock
		flock -x 9 || exit 1
		. /koolshare/scripts/ss_partial_apply.sh
		# The owner may have crashed while this request waited on fd 9.
		if apply_has_pending_transaction || apply_v2_active; then
			exec 9>&-
			/bin/sh /koolshare/ss/ssconfig.sh apply
			exit $?
		fi
		apply_progress shunt "核对已保存的配置"
		signature=$(apply_settings_signature) || exit 2
		other=$(saved_apply_scope "$signature" shunt) || exit 2
		[ "$other" != full ] || exit 2
		/bin/sh /koolshare/scripts/ss_shunt_hot_reload.sh apply 9>&-
		rc=$?
		[ "$rc" = 0 ] || exit "$rc"
		apply_progress shunt "记录已生效的配置"
		acknowledge_shunt_settings "$signature" || {
			rm -f "$FSS_APPLY_STATE"
			echo_date "Xray 热重载已完成，下次保存将重新核对完整配置。"
			exit 1
		}
		if [ "$other" != unchanged ]; then
			# Release the runtime lock before the normal service entry retakes it.
			exec 9>&-
			/bin/sh /koolshare/ss/ssconfig.sh apply || exit 1
		fi
	) || hot_rc=$?
	if [ "$hot_rc" = 0 ]; then
		return 0
	fi
	if [ "$hot_rc" = 2 ]; then
		echo_date "[hot-reload] 当前运行状态不满足热重载条件，自动回退为完整重启..."
		start_fancyss
		return $?
	fi
	echo_date "[hot-reload] 热更新未成功，请检查运行日志。"
	return 1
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
	FSS_APPLY_OLD_TAG=$(apply_default_tag)
	export FSS_APPLY_OLD_PID FSS_APPLY_OLD_TAG
	apply_progress checking
fi
log=/tmp/upload/ss_log.txt
: >"$log" || exit 1
if fss_admin_uint "$1"; then http_response "$1"; fi

run_config_action() (
	# Long-lived services must not inherit the form lock.
	exec 8>&-
	case "$action" in
	start)
		export FSS_GLOBAL_APPLY=1
		pre_start || exit 1
		if fss_admin_uint "$1"; then /bin/sh /koolshare/ss/ssconfig.sh apply; else start_fancyss; fi ;;
	start_shunt_hot) pre_start && start_fancyss_shunt_hot ;;
	restart)
		export FSS_FORCE_RESTART=1
		[ "$(dbus get ss_basic_enable)" = 1 ] && pre_start && start_fancyss ;;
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
	tag=$(apply_default_tag)
	if [ "$scope" = shunt ] && [ "$rc" = 0 ] && [ -n "$tag" ] && [ "$tag" != "$FSS_APPLY_OLD_TAG" ]; then
		if [ "$(dbus get ss_basic_mode)" = 7 ]; then
			note="兜底出站已切换：${FSS_APPLY_OLD_TAG:-未知} → $tag。"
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
