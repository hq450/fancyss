#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

source /koolshare/scripts/base.sh
eval $(dbus export ss_failover)
. /koolshare/scripts/ss_log.sh

LOGFILE_F=/tmp/upload/ssf_status.txt
LOGFILE_C=/tmp/upload/ssc_status.txt
LOGSTREAM_F=/tmp/upload/ssf_status.stream
LOGSTREAM_C=/tmp/upload/ssc_status.stream
LOGFILE=/tmp/upload/ss_log.txt

stop_status(){
	kill -9 $(pidof ss_status_main.sh) >/dev/null 2>&1
	kill -9 $(pidof ss_status.sh) >/dev/null 2>&1
	ps w 2>/dev/null | awk '
		index($0, "sh /koolshare/scripts/ss_status_main.sh") ||
		index($0, "sh /koolshare/scripts/ss_status.sh") {
			if ($0 !~ /awk/) print $1
		}
	' | while read -r pid; do
		[ -n "${pid}" ] && kill -9 "${pid}" >/dev/null 2>&1
	done
	sh /koolshare/scripts/ss_status_daemon.sh stop >/dev/null 2>&1
	rm -rf /tmp/upload/ss_status.txt "${LOGSTREAM_F}" "${LOGSTREAM_C}"
}

check_status(){
	sh /koolshare/scripts/ss_status_daemon.sh start >/dev/null 2>&1
	if [ "$ss_failover_enable" = "1" ];then
		echo "=========================================== 故障检测脚本重启 ==========================================" >> $LOGFILE_F
		echo "=========================================== 故障检测脚本重启 ==========================================" >> $LOGFILE_C
		echo "=========================================== 故障检测脚本重启 ==========================================" >> "${LOGSTREAM_F}"
		echo "=========================================== 故障检测脚本重启 ==========================================" >> "${LOGSTREAM_C}"
		sh /koolshare/scripts/ss_status_main.sh >/dev/null 2>&1 &
	fi
}

true > $LOGFILE
[ -n "${REQUEST_METHOD}" ] && http_response "$1" >/dev/null 2>&1
usleep 200000
if [ "$ss_failover_enable" = "1" ];then
	echo_date "重启故障转移功能" >> $LOGFILE
	echo_date "重启故障转移功能"
	stop_status
	check_status
	echo_date "完成！" >> $LOGFILE
	echo_date "完成！"
else
	echo_date "关闭故障转移功能，切换为前台按需检测" >> $LOGFILE
	echo_date "关闭故障转移功能，切换为前台按需检测"
	stop_status
	check_status
	echo_date "完成！" >> $LOGFILE
	echo_date "完成！"
fi
echo XU6J03M6 >> $LOGFILE
echo XU6J03M6
