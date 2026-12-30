#!/bin/sh

RPC_ID="${1:-}"
source /koolshare/scripts/base.sh
. /koolshare/scripts/ss_common_util.sh
. /koolshare/scripts/ss_log.sh
rm -rf /tmp/upload/dns*.txt
LOCK_FILE=/var/lock/koolss_dns.lock

set_lock() {
	exec 1000>"$LOCK_FILE"
	flock -x 1000
}

unset_lock() {
	flock -u 1000
	rm -rf "$LOCK_FILE"
}

count=0
color_yellow() {
	if [ "${web_test}" == "0" ];then
		printf "\e[35m$*\e[0m"
	else
		printf "$*"
	fi
}

color_green() {
	if [ "${web_test}" == "0" ];then
		printf "\e[32m$*\e[0m"
	else
		printf "$*"
	fi
}

color_red() {
	if [ "${web_test}" == "0" ];then
		printf "\e[31m$*\e[0m"
	else
		printf "$*"
	fi
}

trap 'sigterm' INT # Ctrl-C
trap 'sigterm' QUIT # Ctrl-\
trap 'sigterm' TERM # kill

sigterm(){
	END=$(date +%s)
	summary
	exit 0
}

ENTRIES=$(ipset -L chnroute 2>/dev/null | awk '/Number of entries/{print $NF; exit}')

if [ -z "${ENTRIES}" ] || [ "${ENTRIES}" = "0" ];then
	echo "创建ipset chnroute"
	ipset -! create chnroute nethash && ipset flush chnroute
	if [ ! -s "/tmp/chnroute.txt" ] && [ -x "/koolshare/bin/geotool" ] && [ -s "/koolshare/ss/rules_ng2/dat/geoip.dat" ]; then
		/koolshare/bin/geotool geoip-export -i /koolshare/ss/rules_ng2/dat/geoip.dat -c cn --ipv4 -o /tmp/chnroute.txt >/dev/null 2>&1 || true
	fi
	[ -s "/tmp/chnroute.txt" ] && sed -e "s/^/add chnroute /" /tmp/chnroute.txt | ipset -! restore >/dev/null 2>&1
fi

_valid_ip() {
	if fss_valid_ip4 "$1"; then
		printf '%s\n' "$1"
	else
		printf '\n'
	fi
}

test(){
	START=$(date +%s)
	for line in ${LISTS_FILE}; do
		IP=$(dnsclient -46 -p 53 -t 3 -i 1 @127.0.0.1 "${line}" 2>/dev/null|head -n1)
		IP=$(_valid_ip "${IP}")
		
		count=$((count + 1))
		
		if [ -n "${IP}" ]; then
			ipset test chnroute "${IP}" >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 是国外IP
				printf '%s\t%s\toverseas_ip!\t%s\n' "${count}" "${IP}" "${line}"
			else
				# 是国内ip 
				printf '%s\t%s\tmainland_ip!\t%s\n' "${count}" "${IP}" "${line}"
			fi
		else
			printf '%s\t---------------\t------------\t%s\n' "${count}" "${line}"
		fi
	done
	END=$(date +%s)
	summary
}

summary(){
	echo 
	echo $(color_yellow ------------------------------------------------------------------------)
	read -r RESOLVED OVERSEAS MAINLAND <<-EOF
	$(awk '{ if ($3 ~ /ip/) r++; if ($3 ~ /overseas/) o++; if ($3 ~ /mainland/) m++ } END { printf "%d %d %d\n", r+0, o+0, m+0 }' "${RESULT_FILE}" 2>/dev/null)
	EOF
	FAILED=$((${count} - ${RESOLVED:-0}))
	RUNTIME=$((${END} - ${START}))
	printf '解析总共耗时：\t%s秒\n' "$(color_yellow ${RUNTIME})"
	printf '总共解析域名：\t%s个\n' "$(color_yellow ${count})"
	printf '解析成功个数：\t%s个\n' "$(color_green ${RESOLVED:-0})"
	printf '解析失败个数：\t%s个\n' "$(color_red ${FAILED})"
	printf '解析为大陆ip：\t%s个\n' "$(color_green ${MAINLAND:-0})"
	printf '解析为海外ip：\t%s个\n' "$(color_red ${OVERSEAS:-0})"
	echo $(color_yellow ------------------------------------------------------------------------)
}

resolv_test(){
	local TEST=$1
	local GEOSITE_DAT="/koolshare/ss/rules_ng2/dat/geosite.dat"
	case $TEST in
	1|cdn)
		RESULT_FILE=/tmp/upload/dns_cdn.txt
		LISTS_FILE=$(/koolshare/bin/geotool export -i "${GEOSITE_DAT}" -c cdn-test -f domain 2>/dev/null)
		;;
	2|apple)
		RESULT_FILE=/tmp/upload/dns_cdn_apple.txt
		LISTS_FILE=$(/koolshare/bin/geotool export -i "${GEOSITE_DAT}" -c apple-cn -f domain 2>/dev/null)
		;;
	3|google)
		RESULT_FILE=/tmp/upload/dns_cdn_google.txt
		LISTS_FILE=$(/koolshare/bin/geotool export -i "${GEOSITE_DAT}" -c google-cn -f domain 2>/dev/null)
		;;
	4|gfw)
		[ ! -s "/tmp/gfwlist.txt" ] && /koolshare/bin/geotool export -i "${GEOSITE_DAT}" -c gfw -f domain -o /tmp/gfwlist.txt >/dev/null 2>&1
		RESULT_FILE=/tmp/upload/dns_gfwlist.txt
		LISTS_FILE=$(cat /tmp/gfwlist.txt | sed '/^#/d' | sed "s/server=\/\.//g" | sed "s/server=\///g" | sed -r "s/\/\S{1,30}//g" | sed -r "s/\/\S{1,30}//g" | sed '/^ipset=/d' | shuf -n 100)
		;;
	5|china)
		[ ! -s "/tmp/chnlist.txt" ] && /koolshare/bin/geotool export -i "${GEOSITE_DAT}" -c cn -f domain -o /tmp/chnlist.txt >/dev/null 2>&1
		RESULT_FILE=/tmp/upload/dns_cdn_china.txt
		LISTS_FILE=$(cat /tmp/chnlist.txt | shuf -n 500)
		;;
	esac
	true >${RESULT_FILE}
	usleep 100000
	if [ "${web_test}" = "1" ]; then
		ID="${RPC_ID}"
		http_response "${RPC_ID}" >/dev/null
	fi
	test | tee -a ${RESULT_FILE}
	echo XU6J03M6 >>${RESULT_FILE}
}

detect_dig(){
	if [ -x "/koolshare/bin/dig" ];then
		DIG_BIN=/koolshare/bin/dig
		return
	fi

	if [ -x "/tmp/dig_install/dig" ];then
		DIG_BIN=/tmp/dig_install/dig
		return
	fi
	
	local jffs_avail dig_size=6108 reserve=2048
	jffs_avail=$(df -k | awk '$NF == "/jffs" {print $(NF - 2); exit}')
	if [ -n "${jffs_avail}" ] && [ "${jffs_avail}" -ge "$((dig_size + reserve))" ];then
		echo_date "JFFS空间充足，准备安装dig到/koolshare/bin"
		install_dig_jffs
	else
		echo_date "JFFS可用空间为${jffs_avail:-未知} KB，安装dig需要${dig_size} KB并预留${reserve} KB，改用/tmp/dig_install"
		install_dig_tmp
	fi
}

download_dig(){
	rm -rf /tmp/dig_download
	mkdir -p /tmp/dig_download
	cd /tmp/dig_download

	echo_date "开始下载校验文件：md5sum.txt"
	wget -4 --no-check-certificate --timeout=20 -qO - https://fw.koolcenter.com/binary/dig/md5sum.txt > /tmp/dig_download/md5sum.txt
	if [ "$?" != "0" ];then
		echo_date "md5sum.txt下载失败！"
		md5sum_ok=0
	else
		md5sum_ok=1
		echo_date "md5sum.txt下载成功..."
	fi

	echo_date "开始下载dig程序"
	wget -4 --no-check-certificate --timeout=20 --tries=1 https://fw.koolcenter.com/binary/dig/dig
	if [ "$?" != "0" ];then
		echo_date "dig下载失败！"
		dig_ok=0
	else
		echo_date "dig程序下载成功..."
		dig_ok=1
	fi

	if [ "${md5sum_ok}" == "1" -a "${dig_ok}" == "1" ];then
		echo_date "校验下载的文件!"
		LOCAL_MD5=$(md5sum dig|awk '{print $1}')
		ONLINE_MD5=$(cat md5sum.txt)
		if [ "${LOCAL_MD5}" == "${ONLINE_MD5}" ];then
			echo_date "文件校验通过!校验值：${LOCAL_MD5}"
		else
			echo_date "校验未通过，可能是下载过程出现了什么问题，请检查你的网络！"
			echo_date "==================================================================="
			echo XU6J03M6
			exit 1
		fi
	else
		echo_date "下载失败，请检查你的网络！"
		echo_date "==================================================================="
		echo XU6J03M6
		exit 1
	fi
}

install_dig_jffs(){
	download_dig
	echo_date "准备安装dig到/koolshare/bin!"
	mv /tmp/dig_download/dig /koolshare/bin/
	chmod +x /koolshare/bin/dig
	echo_date "dig成功安装到/koolshare/bin目录！"
	rm -rf /tmp/dig_download
	DIG_BIN=/koolshare/bin/dig
}

install_dig_tmp(){
	download_dig
	echo_date "准备安装dig到/tmp/dig_install!"
	rm -rf /tmp/dig_install
	mkdir /tmp/dig_install
	mv /tmp/dig_download/dig /tmp/dig_install
	chmod +x /tmp/dig_install/dig
	echo_date "dig临时安装成功！"
	rm -rf /tmp/dig_download
	DIG_BIN=/tmp/dig_install/dig
}

dig_test(){
	# detect dig exist
	detect_dig
	
	# before test, we need to flush dnsmasq cache
	killall -1 dnsmasq 2>/dev/null || true
	local domain="${1:-}"
	local dig_mode="${2:-}"
	if [ -z "${domain}" ];then
		domain=$(dbus get ss_basic_dig_opt 2>/dev/null)
		if [ "${domain}" = "99" ];then
			domain=$(dbus get ss_basic_dig_opt_usr 2>/dev/null | tr -d '\r' | awk '{print $1}')
		fi
	fi
	domain=$(printf '%s' "${domain}" | tr -d '\r' | awk '{print $1}')
	if [ -z "${domain}" ];then
		echo "错误：请选择要测试的域名，或填写自定义域名！"
		return 1
	fi
	if ! printf '%s\n' "${domain}" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9.]$';then
		echo "错误：自定义域名格式不正确：${domain}"
		return 1
	fi
	if [ "${dig_mode}" = "custom" ];then
		dbus set ss_basic_dig_opt=99 >/dev/null 2>&1 || true
		dbus set ss_basic_dig_opt_usr="${domain}" >/dev/null 2>&1 || true
	elif [ "${dig_mode}" = "preset" ];then
		dbus set ss_basic_dig_opt="${domain}" >/dev/null 2>&1 || true
	fi
	echo "运行命令：dig ${domain}，请稍后..."
	local ret=$("${DIG_BIN}" "${domain}" 2>&1)
	echo "--------------------------------------------------------------------------------------------------"
	echo "${ret}"
	echo "--------------------------------------------------------------------------------------------------"
	local IPS=$(printf '%s\n' "${ret}" | awk '/^;; ANSWER SECTION:/{ans=1; next} /^;;/ || /^[[:space:]]*$/{ans=0} ans && $4 == "A" && $5 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $5}')
	if [ -n "${IPS}" ];then
		local RESULT_NU=$(printf '%s\n' "${IPS}" | wc -l | awk '{print $1}')
		echo "解析小结：共获得 ${RESULT_NU} 条 IPv4 解析结果"
		echo "──────────────────────────────"
		echo "IP地址		IP属地"
		echo "──────────────────────────────"
		local IP ping_text ping_time
		for IP in ${IPS}
		do
			ping_text=""
			ping_time=""
			ipset test chnroute "${IP}" >/dev/null 2>&1
			if [ "$?" != "0" ]; then
				# 是国外IP
				printf '%s\t海外IP!\n' "${IP}"
			else
				ping_text=$(ping -4 "${IP}" -c 1 -w 1 -q 2>/dev/null)
				ping_time=$(printf '%s\n' "${ping_text}" | grep avg | awk -F '/' '{print $4}')
				if [ -z "${ping_time}" ];then
					ping_time="ping failed"
				else
					ping_time="${ping_time}ms"
				fi
				# 是国内IP
				printf '%s\t大陆IP!\t%s\n' "${IP}" "${ping_time}"
			fi
		done
		echo "──────────────────────────────"
	fi
}

if [ "$#" = "0" ];then
	# bad command
	echo "运行参数错误-1！退出！！"
	exit 1
elif [ "$#" = "1" ];then
	web_test=0
	resolv_test "$1"
else
	web_test=1
	if [ "$2" = "6" ];then
		true > /tmp/upload/dns_dig_result.txt
		ID="${RPC_ID}"
		http_response "${RPC_ID}" >/dev/null
		dig_test "${3:-}" "${4:-}" >> /tmp/upload/dns_dig_result.txt
		echo XU6J03M6 >> /tmp/upload/dns_dig_result.txt
	else
		resolv_test "$2"
	fi
fi
