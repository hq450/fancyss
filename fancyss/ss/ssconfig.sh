#!/bin/sh

# fancyss service entrypoint for Asuswrt-Merlin / Software Center.
# All lifecycle actions are handled uniformly by ss_shunt_host.sh.

SERVICE_ACTION=$1

# Preparation precedes rule recovery, loading node data and stopping live services.
. /koolshare/scripts/ss_jq.sh
case "$SERVICE_ACTION" in
restart|apply|start|start_nat|failover)
	if [ "${FSS_JQ_PREPARED:-0}" != "1" ]; then
		if [ "$SERVICE_ACTION" = apply ] && [ -f /tmp/fancyss-host/active ] && [ -f /tmp/fancyss-host/jq.ok ] && [ -f /koolshare/bin/jq ] && [ -x /koolshare/bin/jq ]; then
			:
		elif [ "$SERVICE_ACTION" = restart ] || [ "$(dbus get ss_basic_enable)" = 1 ]; then
			if ! PATH=/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin fss_prepare_jq; then
				fss_jq_missing_close_in_five
				exit 1
			fi
			[ ! -d /tmp/fancyss-host ] || : >/tmp/fancyss-host/jq.ok 2>/dev/null || :
		fi
	fi ;;
esac

# Recover an interrupted rules-directory switch before any startup consumer.
case "$1" in
start|restart|apply|start_nat|failover)
	# Let the updater resolve rules_ng2, including symlinks with a missing target.
	if [ "${FSS_RULE_APPLY:-0}" != 1 ]; then
		if [ ! -L /koolshare/ss/rules_ng2 ] && [ -d /koolshare/ss/rules_ng2 ] &&
			[ ! -e /koolshare/ss/rules_ng2.batch-old ] && [ ! -e /koolshare/ss/rules_ng2.batch-next ]; then
			:
		else
			sh /koolshare/scripts/ss_rule_update.sh recover || exit 1
		fi
	fi ;;
esac
unset FSS_RULE_APPLY

if [ "$SERVICE_ACTION" = apply ]; then . /koolshare/scripts/base.sh; fi
. /koolshare/scripts/ss_log.sh
. /koolshare/scripts/ss_partial_apply.sh
. /koolshare/scripts/ss_shunt_archive.sh || exit 1
. /koolshare/scripts/ss_shunt_host.sh || exit 1

case "$SERVICE_ACTION" in
start|start_nat|restart|apply|stop|failover|reload_chinadns_cache|reload_smartdns_cache|reload_router_proxy|refresh_node_direct_dns|catalog_sync)
	if [ "$SERVICE_ACTION" = apply ]; then
		if [ "$(dbus get ss_basic_enable)" != 1 ]; then
			apply_progress off || exit 1
		elif [ "${FSS_FORCE_RESTART:-0}" = 1 ] || [ ! -s /koolshare/configs/fancyss/shunt-ledger/state.json ] || [ ! -s /tmp/fancyss-host/active ]; then
			apply_progress full || exit 1
		fi
	fi
	case "$SERVICE_ACTION" in
	start|start_nat|restart|apply)
		if [ ! -s /koolshare/configs/fancyss/shunt-ledger/archive.json ] && [ ! -s /koolshare/configs/fancyss/shunt-ledger/ingress ] && [ ! -s /koolshare/configs/fancyss/shunt-ledger/ingress.next ]; then
			fss_archive_install /koolshare/bin/node-tool jq /koolshare/ss/rules_ng2/meta/presets.json /koolshare/configs >/dev/null 2>&1 || {
				echo_date "高级分流配置档案初始化失败，请检查配置或重新安装插件。"
				exit 1
			}
		fi ;;
	esac
	host_service "$@"
	exit $? ;;
*)
	exit 1 ;;
esac
