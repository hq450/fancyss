#! /bin/sh

# fancyss script for asuswrt/merlin based router with software center

remove_dbus_prefix(){
	local prefix="$1"
	local line key
	dbus list "${prefix}" | fss_owned_settings | while IFS= read -r line
	do
		[ -n "${line}" ] || continue
		key=${line%%=*}
		[ -n "${key}" ] || continue
		case "${key}" in
			ssid_*|ssserver_*)
				continue
				;;
		esac
		dbus remove "${key}" >/dev/null 2>&1
	done
}

purge_fancyss_dbus(){
	remove_dbus_prefix ss
	remove_dbus_prefix ssconf
	remove_dbus_prefix fss
	remove_dbus_prefix softcenter_module_shadowsocks
}

remove_fancyss_cron(){
	cru d ssupdate >/dev/null 2>&1
	cru d ss_reboot >/dev/null 2>&1
	cru d ssnode >/dev/null 2>&1
	cru d sswebtest >/dev/null 2>&1
	cru d fancyss_webtest >/dev/null 2>&1
	cru d fancyss_subscribe >/dev/null 2>&1
	sed -i '/ssconfig\.sh/d;/ss_rule_update\.sh/d;/ss_node_subscribe\.sh/d;/ss_webtest\.sh/d;/fancyss/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
}

stop_fancyss_websocketd(){
	local pid=""
	local WS_PIDFILE="/var/run/fancyss-websocketd.pid"
	rm -f /tmp/fancyss_restart_websocketd.sh /tmp/fancyss_self_update_websocketd_restart.sh >/dev/null 2>&1
	rm -f /tmp/fancyss_websocketd_changed /tmp/fancyss_pending_websocketd_restart /tmp/fancyss_self_update_installing >/dev/null 2>&1
	rm -rf /tmp/fancyss_deferred_websocketd >/dev/null 2>&1
	if [ -f "${WS_PIDFILE}" ]; then
		pid="$(cat "${WS_PIDFILE}" 2>/dev/null)"
		if [ -n "${pid}" ]; then
			kill "${pid}" >/dev/null 2>&1 || true
			sleep 1
			kill -9 "${pid}" >/dev/null 2>&1 || true
		fi
	fi
	killall websocketd >/dev/null 2>&1 || true
	ps w | grep -F "/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket" | grep -v grep | awk '{print $1}' | while read -r pid
	do
		[ -n "${pid}" ] || continue
		kill "${pid}" >/dev/null 2>&1 || true
		sleep 1
		kill -9 "${pid}" >/dev/null 2>&1 || true
	done
	ps w | grep -F "/koolshare/ss/websocket" | grep -v grep | awk '{print $1}' | while read -r pid
	do
		[ -n "${pid}" ] || continue
		kill "${pid}" >/dev/null 2>&1 || true
		sleep 1
		kill -9 "${pid}" >/dev/null 2>&1 || true
	done
	rm -f "${WS_PIDFILE}" >/dev/null 2>&1 || true
}

. /koolshare/scripts/ss_lifecycle.sh || exit 1
if ! fss_profile_idle /koolshare/configs/fancyss; then
	fss_profile_recover_offline /koolshare/configs/fancyss || exit 1
fi

# stop process
sh /koolshare/ss/ssconfig.sh stop >/dev/null 2>&1

# stop websocketd
stop_fancyss_websocketd

# remove configure
sh /koolshare/scripts/ss_conf.sh koolshare 3 >/dev/null 2>&1
purge_fancyss_dbus
remove_fancyss_cron

# remove websocketd
rm -rf /koolshare/bin/websocketd >/dev/null 2>&1

# remove files
fss_remove_program_assets
rm -f /koolshare/webs/Module_shadowsocks.asp
rm -rf /koolshare/bin/rss-tunnel
rm -rf /koolshare/bin/rss-local
rm -rf /koolshare/bin/obfs-local
rm -rf /koolshare/bin/kcptun
rm -rf /koolshare/bin/chinadns-ng
rm -rf /koolshare/bin/smartdns
rm -rf /koolshare/bin/speederv1
rm -rf /koolshare/bin/speederv2
rm -rf /koolshare/bin/udp2raw
rm -rf /koolshare/bin/trojan
rm -rf /koolshare/bin/tuic-client
rm -rf /koolshare/bin/xray
rm -rf /koolshare/bin/v2ray
rm -rf /koolshare/bin/curl-fancyss
rm -rf /koolshare/bin/hysteria2
rm -rf /koolshare/bin/haveged
rm -rf /koolshare/bin/naive
rm -rf /koolshare/bin/anytls-zig
rm -rf /koolshare/bin/ipt2socks
rm -rf /koolshare/bin/dnsclient
rm -rf /koolshare/bin/sslocal
rm -rf /koolshare/bin/node-tool
rm -rf /koolshare/bin/xapi-tool
rm -rf /koolshare/bin/sub-tool
rm -rf /koolshare/bin/geotool
rm -rf /koolshare/bin/webtest-tool
rm -rf /koolshare/bin/webtestctl
rm -rf /koolshare/bin/status-tool
rm -rf /koolshare/bin/statusctl
rm -rf /koolshare/bin/timeout-zig

# jq can be shared by other plugins.
rm -rf /koolshare/res/icon-shadowsocks.png
rm -rf /koolshare/res/arrow-down.gif
rm -rf /koolshare/res/arrow-up.gif
rm -rf /koolshare/res/arrow-top.gif
rm -rf /koolshare/res/accountadd.png /koolshare/res/accountdelete.png /koolshare/res/accountedit.png
rm -rf /koolshare/res/edit.png /koolshare/res/qrcode.png /koolshare/res/speed.png /koolshare/res/speed_blue.png
rm -rf /koolshare/res/ss-menu.js
rm -f /koolshare/res/ss-admin.js /koolshare/res/ss-shunt-page.js /koolshare/res/ss-xdrive.js /koolshare/res/layer.js
rm -rf /koolshare/res/app
rm -f /koolshare/res/dns_servers.json.js /koolshare/res/shunt_manifest.json.js
rm -rf /var/run/fancyss-admin /var/run/fancyss-ws
rm -rf /koolshare/res/qrcode.js
rm -rf /koolshare/res/tablednd.js

# some file may exist in /data
for _data_bin in xray naive smartdns tuic-client curl-fancyss chinadns-ng \
	rss-local rss-redir anytls-zig node-tool \
	v2ray hysteria2 sslocal rss-tunnel ss-local ss-redir ss-tunnel
do
	rm -rf "/data/${_data_bin}" >/dev/null 2>&1
done

# folder renmove
rm -rf /koolshare/ss
rm -rf /koolshare/configs/fancyss /var/run/fancyss-profile
rm -f /koolshare/configs/fanyss/fancyss_kv.json /tmp/files/ssconf_backup_v2.json /tmp/files/ssconf_backup.sh


rm -rf /koolshare/res/shadowsocks.css
rm -rf /koolshare/res/fancyss.css
rm -rf /koolshare/res/flag-emoji.css
find /koolshare/init.d/ -name "*shadowsocks.sh" | xargs rm -rf
find /koolshare/init.d/ -name "*socks5.sh" | xargs rm -rf

# optional file maybe exist should be removed
rm -rf /koolshare/bin/sslocal

# legacy file should be removed for sure
rm -rf /koolshare/bin/v2ray-plugin
rm -rf /koolshare/bin/haproxy
rm -rf /koolshare/bin/dohclient
rm -rf /koolshare/bin/dohclient-cache
rm -rf /koolshare/bin/dns2socks
rm -rf /koolshare/bin/dns2tcp
rm -rf /koolshare/bin/dns-ecs-forcer
rm -rf /koolshare/bin/uredir
rm -rf /koolshare/bin/v2ctl
rm -rf /koolshare/bin/Pcap_DNSProxy
rm -rf /koolshare/bin/client_linux_arm*
rm -rf /koolshare/bin/cdns
rm -rf /koolshare/bin/chinadns
rm -rf /koolshare/bin/chinadns1
rm -rf /koolshare/bin/https_dns_proxy
rm -rf /koolshare/bin/pdu
rm -rf /koolshare/bin/koolgame
rm -rf /koolshare/bin/dnscrypt-proxy
rm -rf /koolshare/bin/resolveip
rm -rf /koolshare/bin/httping
rm -rf /koolshare/bin/ss-redir
rm -rf /koolshare/bin/ss-tunnel
rm -rf /koolshare/bin/ss-local
rm -rf /koolshare/bin/rss-redir
rm -rf /koolshare/res/all.png
rm -rf /koolshare/res/gfw.png
rm -rf /koolshare/res/chn.png
rm -rf /koolshare/res/game.png

# maybe used by other plugin, do not remove
# rm -rf /koolshare/bin/sponge >/dev/null 2>&1
# rm -rf /koolshare/bin/isutf8 >/dev/null 2>&1
purge_fancyss_dbus

rm -rf /var/run/fancyss-apply-results
rm -rf /tmp/fancyss_* >/dev/null 2>&1
rm -rf /tmp/ss_conf_* >/dev/null 2>&1
rm -rf /tmp/ss_backup >/dev/null 2>&1
rm -f /tmp/upload/ss_log.txt \
	/tmp/upload/ss_status.txt \
	/tmp/upload/ssc_status.txt \
	/tmp/upload/ssf_status.txt \
	/tmp/upload/webtest.txt \
	/tmp/upload/webtest_bakcup.txt \
	/tmp/upload/webtest_backup.txt \
	/tmp/upload/websocketd.log >/dev/null 2>&1
