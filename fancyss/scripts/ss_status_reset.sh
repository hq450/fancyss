#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

source /koolshare/scripts/base.sh

RPC_ID="$1"

stop_status(){
	kill -9 $(pidof ss_status_main.sh) >/dev/null 2>&1 || true
	kill -9 $(pidof ss_status.sh) >/dev/null 2>&1 || true
	ps w 2>/dev/null | awk '
		index($0, "sh /koolshare/scripts/ss_status_main.sh") ||
		index($0, "sh /koolshare/scripts/ss_status.sh") {
			if ($0 !~ /awk/) print $1
		}
	' | while read -r pid; do
		[ -n "${pid}" ] && kill -9 "${pid}" >/dev/null 2>&1 || true
	done
	/bin/sh /koolshare/scripts/ss_status_daemon.sh stop >/dev/null 2>&1 || true
	rm -f /tmp/upload/ss_status.txt /tmp/upload/ss_status_ws.txt \
		/tmp/upload/ssf_status.txt /tmp/upload/ssc_status.txt \
		/tmp/upload/ssf_status.stream /tmp/upload/ssc_status.stream >/dev/null 2>&1 || true
}

start_status(){
	[ "$(dbus get ss_basic_enable)" = "1" ] || return 0
	/bin/sh /koolshare/scripts/ss_status_daemon.sh start >/dev/null 2>&1 || true
}

stop_status
start_status

case "${RPC_ID}" in
''|*[!0-9]*) ;;
*)
	ID="${RPC_ID}"
	http_response "${RPC_ID}" >/dev/null 2>&1
	;;
esac
