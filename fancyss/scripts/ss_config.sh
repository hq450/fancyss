#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

. /koolshare/scripts/ss_admin_policy.sh
if fss_admin_uint "$1"; then
	case "$#:$2" in 2:start|2:start_shunt_hot|2:start_by_ws|2:stop) ;; *) fss_admin_reject_rpc "$1"; exit 1 ;; esac
else
	case "$#:$1" in 1:start|1:start_shunt_hot|1:start_by_ws|1:stop|1:test) ;; *) exit 1 ;; esac
fi

source /koolshare/scripts/base.sh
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
if [ "$action" = stop ]; then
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
	postsave_ids=$(dbus get fss_node_postsave_ids)
	if [ -n "$postsave_ids" ] && [ -x /koolshare/scripts/ss_node_postsave.sh ]; then
		sh /koolshare/scripts/ss_node_postsave.sh rebuild "$postsave_ids" || return 1
		dbus remove fss_node_postsave_ids
	fi
}

start_fancyss(){
	sh /koolshare/ss/ssconfig.sh restart
}

start_fancyss_shunt_hot(){
	if [ "$(dbus get ss_basic_shunt_hot_reload)" = "1" ]; then
		echo_date "[hot-reload] 尝试通过 Xray API 热更新节点分流规则..."
		if (
			exec 9>/var/lock/koolss.lock
			flock -x 9 || exit 1
			. /koolshare/scripts/ss_partial_apply.sh
			signature=$(apply_settings_signature)
			sh /koolshare/scripts/ss_shunt_hot_reload.sh apply 9>&- || exit 1
			acknowledge_shunt_settings "$signature" || {
				rm -f "$FSS_APPLY_STATE"
				echo_date "分流已更新，下次保存将重新核对完整配置。"
			}
		); then
			return 0
		fi
		echo_date "[hot-reload] 热更新未成功，请检查分流日志。"
		return 1
	fi
	start_fancyss
}

log=/tmp/upload/ss_log.txt
: >"$log"
if fss_admin_uint "$1"; then http_response "$1"; fi
(
	# Long-lived services must not inherit the form lock.
	exec 8>&-
	case "$action" in
	start)
		pre_start || exit 1
		if fss_admin_uint "$1"; then sh /koolshare/ss/ssconfig.sh apply; else start_fancyss; fi ;;
	start_shunt_hot) pre_start && start_fancyss_shunt_hot ;;
	start_by_ws) pre_start && start_fancyss ;;
	stop) sh /koolshare/ss/ssconfig.sh stop ;;
	esac
) >>"$log" 2>&1
rc=$?
echo XU6J03M6 >>"$log"
if ! fss_admin_uint "$1"; then cat "$log"; fi
flock -u 8
exit "$rc"
