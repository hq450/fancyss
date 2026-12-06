#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_cron.sh

case "$2" in
	1)
		true > /tmp/upload/ss_log.txt
		http_response "$1"
		read_cron_settings && set_ss_reboot_job >> /tmp/upload/ss_log.txt
		echo XU6J03M6 >> /tmp/upload/ss_log.txt
	;;
esac
