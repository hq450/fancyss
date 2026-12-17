#!/bin/sh
# Shared by the package and Xray update actions on all seven platforms.
. /koolshare/scripts/ss_pkg_meta.sh
. /koolshare/scripts/ss_listeners.sh

update_log() {
	printf '【%s】: %s\n' "$(TZ=UTC-8 date '+%Y%m%d %T')" "$*"
}

# Compare three decimal release components; never order Git commit hashes.
update_compare() {
	case "$1$2" in *[!0-9.]*) return 1 ;; esac
	awk -v online="$1" -v installed="$2" 'BEGIN {
		if (split(online,a,".") != 3 || split(installed,b,".") != 3) exit 1
		for(i=1;i<=3;i++) {
			if(a[i] !~ /^[0-9]+$/ || b[i] !~ /^[0-9]+$/ || length(a[i])>9 || length(b[i])>9) exit 1
			if (!result && a[i]+0 != b[i]+0) result = a[i]+0 > b[i]+0 ? 1 : -1
		}
		print result+0
	}'
}

update_sha256() {
	local out
	if type sha256sum >/dev/null 2>&1; then
		out=$(sha256sum <"$1") || return 1
		printf '%s\n' "${out%% *}"
	else
		out=$(openssl dgst -sha256 <"$1") || return 1
		printf '%s\n' "${out##* }"
	fi
}

update_verify() {
	local actual
	case "$2" in ''|*[!0-9a-f]*) update_log "SHA-256 清单无效。"; return 1 ;; esac
	[ "${#2}" = 64 ] || { update_log "SHA-256 清单长度错误。"; return 1; }
	actual=$(update_sha256 "$1") || { update_log "无法计算 SHA-256。"; return 1; }
	[ "$actual" = "$2" ] || { update_log "SHA-256 不匹配，已取消更新。"; return 1; }
	update_log "SHA-256 校验通过：$actual"
}

update_fetch() {
	local url="$1" dest="$2" curl_bin=/koolshare/bin/curl-fancyss bundle
	[ -x "$curl_bin" ] || curl_bin=curl
	set -- -q -4fsSL --proto '=https' --proto-redir '=https' --connect-timeout 8 --max-time 120 --retry 1
	for bundle in /etc/ssl/certs/ca-certificates.crt /rom/etc/ssl/certs/ca-certificates.crt; do
		if [ -s "$bundle" ]; then set -- "$@" --cacert "$bundle"; break; fi
	done
	if [ "$update_proxy" = 1 ]; then
		env -i PATH="$PATH" "$curl_bin" "$@" -x socks5h://127.0.0.1:23456 -o "$dest" "$url" && return 0
		update_log "代理下载失败，改用直连。"
	fi
	env -i PATH="$PATH" "$curl_bin" "$@" -o "$dest" "$url" && return 0
	update_log "HTTPS 下载失败，请检查网络、系统时间和 CA 证书。"
	return 1
}

# BusyBox ash drops function-local variables before running an EXIT trap.
# Keep ownership information in the update worker until all callees return.
update_cleanup() {
	[ -z "$core_stage" ] || rm -rf "$core_stage" >/dev/null 2>&1 || true
	if [ -n "$package_marker" ] && [ -f "$package_marker" ]; then rm -rf /tmp/shadowsocks >/dev/null 2>&1 || true; fi
	rm -rf "$work" >/dev/null 2>&1 || true
}

# The callback acknowledges dispatch. The existing UI follows ss_log.txt to
# the completion marker. Only the lock owner may truncate that shared log.
update_rpc() {
	local request_id="$1" action="$2"
	exec 9>/var/lock/fancyss-online-update.lock || return 1
	if ! flock -n 9; then http_response busy >/dev/null; return 1; fi
	mkdir -p /tmp/upload || return 1
	: >/tmp/upload/ss_log.txt || return 1
	http_response "$request_id" >/dev/null
	(
		work=/tmp/fancyss-update.$$
		(umask 077; mkdir "$work") || exit 1
		core_stage=""
		package_marker=""
		trap update_cleanup EXIT
		trap 'exit 1' HUP INT TERM
		update_proxy=0
		if fss_socks_listener >/dev/null; then update_proxy=1; fi
		"$action"
	) >>/tmp/upload/ss_log.txt 2>&1
	local rc=$?
	[ "$rc" = 0 ] || echo "在线更新失败，请查看上面的原因。" >>/tmp/upload/ss_log.txt
	echo XU6J03M6 >>/tmp/upload/ss_log.txt
	return "$rc"
}
