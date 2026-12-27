#!/bin/sh
# Shared by the package, Xray, and rule update actions on all seven platforms.
. /koolshare/scripts/ss_pkg_meta.sh
. /koolshare/scripts/ss_listeners.sh

update_log() {
	[ "${UPDATE_QUIET:-0}" = "1" ] && return 0
	printf '【%s】: %s\n' "$(TZ=UTC-8 date '+%Y%m%d %T')" "$*"
}

# Compare SemVer versions: X.Y.Z with optional -prerelease (e.g. 3.7.1-rc.1 < 3.7.1).
# Returns 1 (online > installed), 0 (equal), -1 (online < installed), or exits 1 on invalid input.
update_compare() {
	awk -v online="$1" -v installed="$2" 'BEGIN {
		if (online !~ /^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$/) exit 1
		if (installed !~ /^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$/) exit 1

		o_pre = ""; i_pre = ""
		p = index(online, "-")
		if (p > 0) { o_core = substr(online, 1, p - 1); o_pre = substr(online, p + 1) } else o_core = online
		p = index(installed, "-")
		if (p > 0) { i_core = substr(installed, 1, p - 1); i_pre = substr(installed, p + 1) } else i_core = installed

		split(o_core, a, ".")
		split(i_core, b, ".")
		for (k = 1; k <= 3; k++) {
			if (a[k] + 0 != b[k] + 0) {
				print (a[k] + 0 > b[k] + 0 ? 1 : -1)
				exit 0
			}
		}

		if (o_pre == "" && i_pre == "") { print 0; exit 0 }
		if (o_pre == "" && i_pre != "") { print 1; exit 0 }
		if (o_pre != "" && i_pre == "") { print -1; exit 0 }

		no = split(o_pre, op, ".")
		ni = split(i_pre, ip, ".")
		nmax = (no > ni ? no : ni)
		for (k = 1; k <= nmax; k++) {
			if (k > no) { print -1; exit 0 }
			if (k > ni) { print 1; exit 0 }
			if (op[k] == ip[k]) continue
			onum = (op[k] ~ /^[0-9]+$/)
			inum = (ip[k] ~ /^[0-9]+$/)
			if (onum && inum) {
				print (op[k] + 0 > ip[k] + 0 ? 1 : -1)
				exit 0
			}
			if (onum != inum) {
				print (onum ? -1 : 1)
				exit 0
			}
			print (op[k] > ip[k] ? 1 : -1)
			exit 0
		}
		print 0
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

update_mirror_label() {
	case "$1" in
	auto) echo "自动选择" ;;
	github) echo "GitHub 官方直连" ;;
	fastly) echo "jsDelivr (Fastly)" ;;
	gcore) echo "jsDelivr (Gcore)" ;;
	ghfast) echo "ghfast.top 反代" ;;
	ghproxy) echo "gh-proxy.com 反代" ;;
	custom) echo "自定义加速源" ;;
	*) echo "$1" ;;
	esac
}

update_sanitize_custom_mirror() {
	local raw="$1"
	raw=$(printf '%s' "$raw" | tr -d '\r\n\t ')
	raw=${raw%/}
	[ -n "$raw" ] || return 0
	[ "${#raw}" -le 256 ] || return 1
	case "$raw" in
	https://*) ;;
	*) return 1 ;;
	esac
	case "$raw" in
	*[\'\"\\\;\|\&\$\`\(\)\<\>]*) return 1 ;;
	esac
	printf '%s\n' "$raw"
}

# Load user-configured global GitHub download preferences (shared by plugin / Xray / rules).
update_load_download_prefs() {
	local p_proxy p_mirror p_custom p_channel
	p_proxy=$(dbus get ss_basic_update_proxy 2>/dev/null | tr -d ' \r\n\t')
	p_mirror=$(dbus get ss_basic_update_mirror 2>/dev/null | tr -d ' \r\n\t')
	p_custom=$(dbus get ss_basic_update_custom_mirror 2>/dev/null || true)
	p_channel=$(dbus get ss_basic_update_channel 2>/dev/null | tr -d ' \r\n\t')

	case "$p_proxy" in
	0|1) update_proxy_pref="$p_proxy" ;;
	*) update_proxy_pref=1 ;;
	esac

	case "$p_mirror" in
	auto|github|ghfast|ghproxy|custom) update_mirror="$p_mirror" ;;
	*) update_mirror="auto" ;;
	esac

	update_custom_mirror=$(update_sanitize_custom_mirror "$p_custom" 2>/dev/null || true)

	case "$p_channel" in
	stable|all) update_channel="$p_channel" ;;
	*) update_channel="stable" ;;
	esac

	update_socks_ready=0
	if fss_socks_listener >/dev/null 2>&1; then
		update_socks_ready=1
	fi

	update_proxy=0
	if [ "$update_proxy_pref" = "1" ] && [ "$update_socks_ready" = "1" ]; then
		update_proxy=1
	fi
}

# Rewrite a canonical GitHub Raw or GitHub Releases URL for a given mirror key.
update_rewrite_url() {
	local mirror="$1" raw_url="$2" custom="$3"
	local rest owner repo branch path out
	case "$mirror" in
	github)
		printf '%s\n' "$raw_url"
		return 0
		;;
	fastly|gcore)
		case "$raw_url" in
		https://raw.githubusercontent.com/*/*/*/*)
			rest=${raw_url#https://raw.githubusercontent.com/}
			owner=${rest%%/*}; rest=${rest#*/}
			repo=${rest%%/*}; rest=${rest#*/}
			branch=${rest%%/*}; path=${rest#*/}
			[ -n "$owner" ] && [ -n "$repo" ] && [ -n "$branch" ] && [ -n "$path" ] || return 1
			if [ "$mirror" = fastly ]; then
				printf 'https://fastly.jsdelivr.net/gh/%s/%s@%s/%s\n' "$owner" "$repo" "$branch" "$path"
			else
				printf 'https://gcore.jsdelivr.net/gh/%s/%s@%s/%s\n' "$owner" "$repo" "$branch" "$path"
			fi
			return 0
			;;
		*)
			return 1
			;;
		esac
		;;
	ghfast)
		printf 'https://ghfast.top/%s\n' "$raw_url"
		return 0
		;;
	ghproxy)
		printf 'https://gh-proxy.com/%s\n' "$raw_url"
		return 0
		;;
	custom)
		[ -n "$custom" ] || return 1
		case "$custom" in
		*"{url}"*)
			out=$(awk -v tpl="$custom" -v u="$raw_url" 'BEGIN {
				idx = index(tpl, "{url}")
				if (idx > 0) print substr(tpl, 1, idx - 1) u substr(tpl, idx + 5)
			}')
			;;
		*)
			out="${custom%/}/${raw_url}"
			;;
		esac
		case "$out" in
		https://*) printf '%s\n' "$out"; return 0 ;;
		*) return 1 ;;
		esac
		;;
	*)
		return 1
		;;
	esac
}

update_curl_once() {
	local target_url="$1" dest="$2" via="$3" fast_mode="$4"
	local curl_bin=/koolshare/bin/curl-fancyss bundle code=""
	UPDATE_LAST_HTTP_CODE=""
	[ -x "$curl_bin" ] || curl_bin=curl
	if [ "$fast_mode" = "fast" ]; then
		set -- -q -4sSL --proto '=https' --proto-redir '=https' --connect-timeout 5 --max-time 12 --retry 0 -w '%{http_code}'
	else
		set -- -q -4sSL --proto '=https' --proto-redir '=https' --connect-timeout 8 --speed-limit 10240 --speed-time 20 --max-time 300 --retry 1 -w '%{http_code}'
	fi
	for bundle in /etc/ssl/certs/ca-certificates.crt /rom/etc/ssl/certs/ca-certificates.crt; do
		if [ -s "$bundle" ]; then set -- "$@" --cacert "$bundle"; break; fi
	done
	rm -f "$dest" >/dev/null 2>&1 || true
	if [ "$via" = "proxy" ]; then
		code=$(env -i PATH="$PATH" "$curl_bin" "$@" -x socks5h://127.0.0.1:23456 -o "$dest" "$target_url" 2>/dev/null || true)
	else
		code=$(env -i PATH="$PATH" "$curl_bin" "$@" -o "$dest" "$target_url" 2>/dev/null || true)
	fi
	UPDATE_LAST_HTTP_CODE="$code"
	if [ "$code" = "200" ] && [ -s "$dest" ]; then
		return 0
	fi
	rm -f "$dest" >/dev/null 2>&1 || true
	return 1
}

# Fetch a GitHub Raw or GitHub Releases asset using curl-fancyss, honoring global proxy & mirror prefs.
# Usage: update_fetch <canonical_https_url> <dest_file> [fast]
update_fetch() {
	local raw_url="$1" dest="$2" fast_mode="${3:-normal}"
	local is_raw=0 mirror="${update_mirror:-auto}" custom="${update_custom_mirror:-}"
	local plan="" entry m via target_url label tried=0
	UPDATE_LAST_SOURCE=""
	UPDATE_LAST_VIA=""

	case "$raw_url" in
	https://raw.githubusercontent.com/*) is_raw=1 ;;
	esac

	# Build ordered list of "<mirror>:<via>" attempts
	case "$mirror" in
	auto)
		if [ "${update_proxy:-0}" = "1" ]; then
			if [ "$is_raw" = "1" ]; then
				plan="github:proxy ghfast:direct ghproxy:direct fastly:direct gcore:direct github:direct"
			else
				plan="github:proxy ghfast:direct ghproxy:direct github:direct"
			fi
		else
			if [ "$is_raw" = "1" ]; then
				plan="ghfast:direct ghproxy:direct fastly:direct gcore:direct github:direct"
			else
				plan="ghfast:direct ghproxy:direct github:direct"
			fi
		fi
		;;
	github)
		if [ "${update_proxy:-0}" = "1" ]; then
			plan="github:proxy github:direct"
		else
			plan="github:direct"
		fi
		;;
	ghfast)
		if [ "${update_proxy:-0}" = "1" ]; then
			plan="ghfast:proxy ghfast:direct github:proxy github:direct"
		else
			plan="ghfast:direct ghproxy:direct github:direct"
		fi
		;;
	ghproxy)
		if [ "${update_proxy:-0}" = "1" ]; then
			plan="ghproxy:proxy ghproxy:direct github:proxy github:direct"
		else
			plan="ghproxy:direct ghfast:direct github:direct"
		fi
		;;
	custom)
		if [ -z "$custom" ]; then
			update_log "已选择自定义加速源，但未配置有效的 https:// 加速前缀。"
			return 1
		fi
		if [ "${update_proxy:-0}" = "1" ]; then
			plan="custom:proxy custom:direct"
		else
			plan="custom:direct"
		fi
		;;
	*)
		plan="github:direct"
		;;
	esac

	for entry in $plan; do
		m=${entry%%:*}
		via=${entry#*:}
		target_url=$(update_rewrite_url "$m" "$raw_url" "$custom") || continue
		label=$(update_mirror_label "$m")
		if [ "$via" = "proxy" ]; then via_label="SOCKS5代理"; else via_label="直连"; fi
		if [ "$tried" -gt 0 ]; then
			update_log "切换备用源：${label}（${via_label}）..."
		elif [ "$fast_mode" != "fast" ]; then
			update_log "下载源：${label}（${via_label}）"
		fi
		tried=$((tried + 1))
		if update_curl_once "$target_url" "$dest" "$via" "$fast_mode"; then
			UPDATE_LAST_SOURCE="$m"
			UPDATE_LAST_VIA="$via"
			return 0
		fi
		# Authoritative 404 from GitHub origin means the file does not exist; no need to retry other mirrors.
		if [ "$m" = "github" ] && [ "$UPDATE_LAST_HTTP_CODE" = "404" ]; then
			update_log "远端文件不存在（HTTP 404）：${raw_url##*/}"
			return 1
		fi
	done

	update_log "HTTPS 下载失败，请检查网络、系统时间、CA 证书或更换 GitHub 加速源。"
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
	shift 2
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
		update_load_download_prefs
		"$action" "$@"
	) >>/tmp/upload/ss_log.txt 2>&1
	local rc=$?
	[ "$rc" = 0 ] || echo "在线更新失败，请查看上面的原因。" >>/tmp/upload/ss_log.txt
	echo XU6J03M6 >>/tmp/upload/ss_log.txt
	return "$rc"
}
