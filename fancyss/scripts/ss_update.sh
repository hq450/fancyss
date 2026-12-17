#!/bin/sh
. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_update_common.sh
main_url="https://raw.githubusercontent.com/hq450/fancyss/3.0/packages"

install_verified_package() {
	local archive="$1" online="$2" arch="$3" edition="$4" dir=/tmp/shadowsocks
	mkdir "$dir" || { update_log "安装目录正在使用，请稍后重试。"; return 1; }
	touch "$dir/.fancyss-online.$$" || { rmdir "$dir"; return 1; }
	package_marker="$dir/.fancyss-online.$$"
	tar -xzf "$archive" -C /tmp shadowsocks || { update_log "解压安装包失败。"; return 1; }
	[ -f "$dir/install.sh" ] && [ "$(cat "$dir/ss/version")" = "$online" ] &&
		[ "$(cat "$dir/.valid")" = "$arch" ] &&
		[ "$(get_pkg_meta_from_file "$dir/webs/Module_shadowsocks.asp" TYPE)" = "$edition" ] ||
		{ update_log "包内版本或包型与清单不一致。"; return 1; }
	echo "$$" >/tmp/fancyss_self_update_installing || return 1
	sh "$dir/install.sh" 9>&-
	local rc=$? installed_ver="" dbus_ver=""
	if [ ! -f /tmp/fancyss_pending_websocketd_restart ]; then rm -f /tmp/fancyss_self_update_installing; fi
	if [ "$rc" != 0 ]; then
		update_log "安装脚本退出异常（rc=$rc）。"
		return 1
	fi
	installed_ver=$(cat /koolshare/ss/version 2>/dev/null)
	if [ "$installed_ver" != "$online" ]; then
		update_log "安装后版本文件未更新（当前：${installed_ver:-空}，期望：$online）。"
		return 1
	fi
	dbus_ver=$(dbus get ss_basic_version_local 2>/dev/null)
	if [ "$dbus_ver" != "$online" ]; then
		dbus set ss_basic_version_local="$online" >/dev/null 2>&1 || true
		dbus_ver=$(dbus get ss_basic_version_local 2>/dev/null)
		if [ "$dbus_ver" != "$online" ]; then
			update_log "安装后 DBus 本地版本号未同步（当前：${dbus_ver:-空}，期望：$online）。"
			return 1
		fi
	fi
	return 0
}

update_ss() {
	local arch edition installed online cmp digest filename
	arch=$(get_pkg_arch); edition=$(get_pkg_type)
	case "$arch" in arm|hnd|hnd_v8|qca|mtk|ipq32|ipq64) ;; *) update_log "未知插件平台。"; return 1 ;; esac
	case "$edition" in full|lite) ;; *) update_log "未知插件包型。"; return 1 ;; esac
	installed=$(cat /koolshare/ss/version) || return 1
	update_fetch "$main_url/version.json.js" "$work/manifest" || return 1
	online=$(jq -ers 'select(length==1) | .[0] | select(.name=="fancyss") | .version | strings | select(test("^[0-9]{1,9}([.][0-9]{1,9}){2}\\z"))' "$work/manifest") &&
		cmp=$(update_compare "$online" "$installed") || { update_log "版本信息无效。"; return 1; }
	update_log "fancyss 本地版本 $installed，在线版本 $online。"
	case "$cmp" in 0) update_log "版本相同，保留当前安装。"; return 0 ;; -1) update_log "在线版本较旧，保留当前安装。"; return 0 ;; esac
	digest=$(jq -er --arg key "sha256_${arch}_${edition}" '.[$key] | strings | select(test("^[0-9a-f]{64}\\z"))' "$work/manifest") ||
		{ update_log "清单缺少有效的包型 SHA-256。"; return 1; }
	filename="fancyss_${arch}_${edition}.tar.gz"
	update_log "下载 $filename"
	update_fetch "$main_url/$filename" "$work/package.tar.gz" &&
		update_verify "$work/package.tar.gz" "$digest" &&
		install_verified_package "$work/package.tar.gz" "$online" "$arch" "$edition" || return 1
	dbus set ss_basic_version_web="$online" >/dev/null 2>&1 || true
}

[ "$2" = update ] && update_rpc "$1" update_ss
