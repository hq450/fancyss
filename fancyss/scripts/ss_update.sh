#!/bin/sh
. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_update_common.sh

INDEX_RAW_URL="https://raw.githubusercontent.com/hq450/fancyss/3.0/packages/release-index.json"
LEGACY_VERSION_RAW_URL="https://raw.githubusercontent.com/hq450/fancyss/3.0/packages/version.json.js"
RELEASE_BASE_URL="https://github.com/hq450/fancyss/releases/download"
UPDATE_INDEX_CACHE="/tmp/fancyss_update_index.cache"
UPDATE_INDEX_META="/tmp/fancyss_update_index.meta"
UPDATE_CACHE_TTL=600

update_valid_ver() {
	printf '%s\n' "$1" | grep -Eq '^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
}

update_valid_tag() {
	case "$1" in ''|*[!0-9A-Za-z._-]*) return 1 ;; esac
	[ "${#1}" -le 64 ]
}

update_jffs_avail_kb() {
	df -Pk /jffs 2>/dev/null | awk 'NR==2 && $(NF-2) ~ /^[0-9]+$/ {print $(NF-2); exit}'
}

# Read a release channel entry ("stable" or "prerelease") from index JSON for <arch>_<edition>.
# Outputs compact JSON object for the channel or "null".
update_extract_channel_json() {
	local index_file="$1" ch="$2" pkg_key="$3" installed="$4"
	local raw ver tag pre pub file size sha has_pkg cmp is_newer
	raw=$(jq -ce --arg ch "$ch" --arg key "$pkg_key" '
		select(type=="object") | .[$ch] | select(type=="object")
		| (.version | strings) as $v
		| (.tag // $v | strings) as $t
		| ((.packages // {})[$key] // null) as $p
		| {
			version: $v,
			tag: $t,
			prerelease: (if .prerelease == true then true else false end),
			published_at: (.published_at // "" | tostring),
			notes: ((.notes // []) | if type=="array" then map(tostring) else [] end),
			file: (if ($p|type)=="object" then ($p.file // "" | tostring) else "" end),
			sha256: (if ($p|type)=="object" then ($p.sha256 // "" | tostring) else "" end),
			size: (if ($p|type)=="object" then ($p.size // 0 | tonumber? // 0) else 0 end)
		}
	' "$index_file" 2>/dev/null) || { printf 'null\n'; return 0; }

	ver=$(printf '%s\n' "$raw" | jq -r '.version // ""')
	tag=$(printf '%s\n' "$raw" | jq -r '.tag // ""')
	update_valid_ver "$ver" && update_valid_tag "$tag" || { printf 'null\n'; return 0; }

	cmp=$(update_compare "$ver" "$installed" 2>/dev/null || echo 0)
	is_newer=false
	[ "$cmp" = "1" ] && is_newer=true
	sha=$(printf '%s\n' "$raw" | jq -r '.sha256 // ""')
	file=$(printf '%s\n' "$raw" | jq -r '.file // ""')
	has_pkg=false
	if [ -n "$file" ] && [ "${#sha}" = "64" ]; then
		case "$sha" in *[!0-9a-f]*) ;; *) has_pkg=true ;; esac
	fi

	printf '%s\n' "$raw" | jq -c \
		--argjson cmp "${cmp:-0}" \
		--argjson is_newer "$is_newer" \
		--argjson has_pkg "$has_pkg" \
		'. + { cmp: $cmp, is_newer: $is_newer, has_pkg: $has_pkg }'
}

# Compatibility adapter when remote release-index.json is not yet published:
# synthesize a release-index object from packages/version.json.js.
update_convert_legacy_version_index() {
	local src="$1" dst="$2"
	jq -ce '
		select(type=="object" and .name=="fancyss" and (.version|type)=="string" and (.version|length)>0)
		| . as $root
		| {
			schema: 1,
			name: "fancyss",
			repo: "hq450/fancyss",
			legacy_fallback: true,
			stable: {
				version: $root.version,
				tag: $root.version,
				prerelease: false,
				published_at: "",
				notes: [],
				packages: (
					$root | to_entries
					| map(select(.key | startswith("sha256_")))
					| map({
						key: (.key | sub("^sha256_"; "")),
						value: {
							file: ("fancyss_" + (.key | sub("^sha256_"; "")) + ".tar.gz"),
							sha256: (.value | tostring),
							size: 0
						}
					})
					| from_entries
				)
			},
			prerelease: null
		}
	' "$src" >"$dst" 2>/dev/null
}

# Quiet check used by admin views (`update-check` and `update-check-refresh`).
# Always outputs a single JSON object so UI can render version/settings/errors cleanly.
check_update_json() {
	local force="${1:-0}"
	local arch edition pkg_key installed jffs_kb
	local now="" cached=false cache_hit=0 meta_at="" meta_src="" meta_via="" meta_key="" cur_key=""
	local tmp_idx="" fetch_ok=0 err_msg=""
	local stable_json="null" pre_json="null" pre_gt_stable=false
	local s_ver="" p_ver="" s_newer=false p_newer=false has_update=false rec_json="null"

	UPDATE_QUIET=1
	update_load_download_prefs

	arch=$(get_pkg_arch 2>/dev/null || echo unknown)
	edition=$(get_pkg_type 2>/dev/null || echo full)
	pkg_key="${arch}_${edition}"
	installed=$(cat /koolshare/ss/version 2>/dev/null | tr -d ' \r\n\t')
	[ -n "$installed" ] || installed="0.0.0"
	jffs_kb=$(update_jffs_avail_kb)
	case "$jffs_kb" in ''|*[!0-9]*) jffs_kb=0 ;; esac

	read -r now _ </proc/uptime 2>/dev/null || now=""
	now=${now%%.*}
	cur_key="${update_proxy_pref},${update_proxy},${update_mirror},${update_custom_mirror}"

	if [ "$force" != "1" ] && [ -s "$UPDATE_INDEX_CACHE" ] && [ ! -L "$UPDATE_INDEX_CACHE" ] && [ -s "$UPDATE_INDEX_META" ]; then
		IFS='|' read -r meta_at meta_src meta_via meta_key <"$UPDATE_INDEX_META" 2>/dev/null || true
		case "$now:$meta_at" in
		:*|*:|*[!0-9:]*) ;;
		*)
			if [ "$meta_key" = "$cur_key" ] && [ "$now" -ge "$meta_at" ] && [ "$((now - meta_at))" -lt "$UPDATE_CACHE_TTL" ]; then
				cache_hit=1
				cached=true
				UPDATE_LAST_SOURCE="$meta_src"
				UPDATE_LAST_VIA="$meta_via"
			fi
			;;
		esac
	fi

	if [ "$cache_hit" = "1" ]; then
		tmp_idx="$UPDATE_INDEX_CACHE"
		fetch_ok=1
	else
		tmp_idx="/tmp/fancyss_update_idx.$$.json"
		if update_fetch "$INDEX_RAW_URL" "$tmp_idx" fast &&
			jq -e 'type=="object" and .name=="fancyss" and ((.stable|type)=="object" or (.prerelease|type)=="object")' "$tmp_idx" >/dev/null 2>&1; then
			fetch_ok=1
		elif update_fetch "$LEGACY_VERSION_RAW_URL" "$tmp_idx.legacy" fast &&
			update_convert_legacy_version_index "$tmp_idx.legacy" "$tmp_idx"; then
			fetch_ok=1
		else
			err_msg="无法连接版本更新源，请检查网络或在「GitHub 下载与加速」中切换加速源/代理。"
		fi
		rm -f "$tmp_idx.legacy" 2>/dev/null || true
		if [ "$fetch_ok" = "1" ] && [ -n "$now" ]; then
			cp -f "$tmp_idx" "$UPDATE_INDEX_CACHE.tmp.$$" 2>/dev/null &&
				mv -f "$UPDATE_INDEX_CACHE.tmp.$$" "$UPDATE_INDEX_CACHE" 2>/dev/null || rm -f "$UPDATE_INDEX_CACHE.tmp.$$" 2>/dev/null
			printf '%s|%s|%s|%s\n' "$now" "${UPDATE_LAST_SOURCE:-}" "${UPDATE_LAST_VIA:-}" "$cur_key" >"$UPDATE_INDEX_META.tmp.$$" 2>/dev/null &&
				mv -f "$UPDATE_INDEX_META.tmp.$$" "$UPDATE_INDEX_META" 2>/dev/null || rm -f "$UPDATE_INDEX_META.tmp.$$" 2>/dev/null
		fi
	fi

	if [ "$fetch_ok" = "1" ]; then
		stable_json=$(update_extract_channel_json "$tmp_idx" "stable" "$pkg_key" "$installed")
		pre_json=$(update_extract_channel_json "$tmp_idx" "prerelease" "$pkg_key" "$installed")
		[ "$cache_hit" = "1" ] || rm -f "$tmp_idx" 2>/dev/null || true

		s_ver=$(printf '%s\n' "$stable_json" | jq -r 'if type=="object" then .version // "" else "" end')
		p_ver=$(printf '%s\n' "$pre_json" | jq -r 'if type=="object" then .version // "" else "" end')
		s_newer=$(printf '%s\n' "$stable_json" | jq -r 'if type=="object" and .is_newer == true then "true" else "false" end')
		p_newer=$(printf '%s\n' "$pre_json" | jq -r 'if type=="object" and .is_newer == true then "true" else "false" end')

		if [ -n "$p_ver" ]; then
			if [ -z "$s_ver" ] || [ "$(update_compare "$p_ver" "$s_ver" 2>/dev/null || echo 0)" = "1" ]; then
				pre_gt_stable=true
			fi
		fi
		if [ "$pre_json" != "null" ]; then
			pre_json=$(printf '%s\n' "$pre_json" | jq -c --argjson gt "$pre_gt_stable" '. + { newer_than_stable: $gt }')
		fi

		if [ "$update_channel" = "all" ]; then
			if [ "$p_newer" = "true" ] && [ "$pre_gt_stable" = "true" ]; then
				has_update=true
				rec_json=$(printf '%s\n' "$pre_json" | jq -c '{version,tag,prerelease:true,channel:"prerelease"}')
			elif [ "$s_newer" = "true" ]; then
				has_update=true
				rec_json=$(printf '%s\n' "$stable_json" | jq -c '{version,tag,prerelease:false,channel:"stable"}')
			fi
		else
			if [ "$s_newer" = "true" ]; then
				has_update=true
				rec_json=$(printf '%s\n' "$stable_json" | jq -c '{version,tag,prerelease:false,channel:"stable"}')
			fi
		fi
	else
		[ "$cache_hit" = "1" ] || rm -f "$tmp_idx" 2>/dev/null || true
	fi

	local ok_flag=false socks_flag=false proxy_flag=false
	[ "$fetch_ok" = "1" ] && ok_flag=true
	[ "$update_socks_ready" = "1" ] && socks_flag=true
	[ "$update_proxy_pref" = "1" ] && proxy_flag=true

	jq -cn \
		--argjson ok "$ok_flag" \
		--arg error "$err_msg" \
		--arg installed "$installed" \
		--arg arch "$arch" \
		--arg edition "$edition" \
		--argjson jffs_avail_kb "$jffs_kb" \
		--argjson socks_ready "$socks_flag" \
		--arg channel "$update_channel" \
		--argjson proxy "$proxy_flag" \
		--arg mirror "$update_mirror" \
		--arg custom_mirror "$update_custom_mirror" \
		--arg src "${UPDATE_LAST_SOURCE:-}" \
		--arg via "${UPDATE_LAST_VIA:-}" \
		--argjson cached "$cached" \
		--argjson has_update "$has_update" \
		--argjson recommended "$rec_json" \
		--argjson stable "$stable_json" \
		--argjson prerelease "$pre_json" \
		'{
			ok: $ok,
			error: $error,
			local: { version: $installed, arch: $arch, edition: $edition, jffs_avail_kb: $jffs_avail_kb, socks_ready: $socks_ready },
			settings: { channel: $channel, proxy: $proxy, mirror: $mirror, custom_mirror: $custom_mirror },
			source: { mirror: $src, via: $via, cached: $cached },
			has_update: $has_update,
			recommended: $recommended,
			stable: $stable,
			prerelease: $prerelease
		}'
}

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
	local was_enabled=""
	was_enabled=$(dbus get ss_basic_enable 2>/dev/null || true)
	echo "$$" >/tmp/fancyss_self_update_installing || return 1
	local rc=0
	if [ ! -f "$dir/scripts/ss_lifecycle.sh" ] && [ -f /koolshare/scripts/ss_lifecycle.sh ]; then
		# Older installers cannot checkpoint themselves. The new host
		# retains the restore functions even when the old files replace it.
		(
			DIR="$dir"
			fss_checkpoint=""
			fss_stopped="$was_enabled"
			unalias echo_date 2>/dev/null || true
			eval 'echo_date() { update_log "$@"; }'
			. /koolshare/scripts/ss_lifecycle.sh || exit 1
			exec 5>/var/lock/fss-lifecycle.lock
			flock -n 5 || exit 1
			if ! fss_profile_idle /koolshare/configs/fancyss; then
				fss_profile_recover_offline /koolshare/configs/fancyss || exit 1
			fi
			fss_checkpoint_begin || exit 1
			trap 'fss_checkpoint_end 1' EXIT
			sh "$dir/install.sh" 5>&- 9>&- && [ "$(cat /koolshare/ss/version)" = "$online" ] &&
				[ "$(dbus get ss_basic_version_local)" = "$online" ] &&
				[ "$(dbus get softcenter_module_shadowsocks_version)" = "$online" ] &&
				[ "$was_enabled" = "$(dbus get ss_basic_enable)" ] &&
				{ [ "$was_enabled" != 1 ] || [ "$(dbus get ss_basic_status)" = 1 ]; } || exit 1
			fss_checkpoint_end 0
		) || rc=1
	else
		sh "$dir/install.sh" 9>&- || rc=$?
	fi
	local installed_ver="" dbus_ver="" sc_ver="" now_enabled="" post_status=""
	local clean_path="/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin"
	if [ ! -f /tmp/fancyss_pending_websocketd_restart ]; then rm -f /tmp/fancyss_self_update_installing; fi
	installed_ver=$(cat /koolshare/ss/version 2>/dev/null || true)
	if [ "$rc" != 0 ]; then
		if [ "$installed_ver" = "$online" ]; then
			update_log "插件文件已更新至 $online，但安装收尾（版本登记或服务重启）失败（rc=$rc），请查看 /tmp/upload/ss_log.txt 并手动重启插件。"
		else
			update_log "安装脚本退出异常（rc=$rc），文件未完成更新（当前版本：${installed_ver:-空}）。"
		fi
		return 1
	fi
	if [ "$installed_ver" != "$online" ]; then
		update_log "安装后版本文件未更新（当前：${installed_ver:-空}，期望：$online）。"
		return 1
	fi
	dbus_ver=$(dbus get ss_basic_version_local 2>/dev/null || true)
	if [ "$dbus_ver" != "$online" ]; then
		dbus set ss_basic_version_local="$online" >/dev/null 2>&1 || env -i PATH="$clean_path" dbus set ss_basic_version_local="$online" >/dev/null 2>&1 || true
		dbus_ver=$(dbus get ss_basic_version_local 2>/dev/null || true)
		if [ "$dbus_ver" != "$online" ]; then
			update_log "安装后 DBus 本地版本号未同步（当前：${dbus_ver:-空}，期望：$online）。"
			return 1
		fi
	fi
	sc_ver=$(dbus get softcenter_module_shadowsocks_version 2>/dev/null || true)
	if [ "$sc_ver" != "$online" ]; then
		dbus set softcenter_module_shadowsocks_version="$online" >/dev/null 2>&1 || env -i PATH="$clean_path" dbus set softcenter_module_shadowsocks_version="$online" >/dev/null 2>&1 || true
		sc_ver=$(dbus get softcenter_module_shadowsocks_version 2>/dev/null || true)
		if [ "$sc_ver" != "$online" ]; then
			update_log "安装后软件中心版本号登记失败（当前：${sc_ver:-空}，期望：$online）。"
			return 1
		fi
	fi
	if [ "$was_enabled" = "1" ]; then
		now_enabled=$(dbus get ss_basic_enable 2>/dev/null || true)
		if [ "$now_enabled" = "1" ]; then
			post_status=$(dbus get ss_basic_status 2>/dev/null || true)
			if [ "$post_status" != "1" ]; then
				update_log "插件文件与版本已更新至 $online，但服务未恢复运行（ss_basic_status=${post_status:-0}），请查看 /tmp/upload/ss_log.txt 并手动重启插件。"
				return 1
			fi
		fi
	fi
	return 0
}

update_ss() {
	local want_channel="${1:-auto}"
	local arch edition pkg_key installed chosen_ch entry_json
	local online tag is_pre cmp digest expected_size actual_size filename pkg_url
	local proxy_desc mirror_desc s_ver p_ver

	arch=$(get_pkg_arch); edition=$(get_pkg_type)
	case "$arch" in arm|hnd|hnd_v8|qca|mtk|ipq32|ipq64) ;; *) update_log "未知插件平台。"; return 1 ;; esac
	case "$edition" in full|lite) ;; *) update_log "未知插件包型。"; return 1 ;; esac
	pkg_key="${arch}_${edition}"
	installed=$(cat /koolshare/ss/version | tr -d ' \r\n\t') || return 1

	mirror_desc=$(update_mirror_label "${update_mirror:-auto}")
	if [ "${update_proxy_pref:-1}" = "1" ]; then
		if [ "${update_proxy:-0}" = "1" ]; then
			proxy_desc="开启（SOCKS5 127.0.0.1:23456）"
		else
			proxy_desc="开启（插件代理未就绪，自动回退直连）"
		fi
	else
		proxy_desc="关闭（仅直连）"
	fi
	update_log "下载通道：代理=${proxy_desc}，加速源=${mirror_desc}"
	update_log "正在拉取 GitHub Releases 版本索引..."
	if update_fetch "$INDEX_RAW_URL" "$work/index.json" &&
		jq -e 'type=="object" and .name=="fancyss" and ((.stable|type)=="object" or (.prerelease|type)=="object")' "$work/index.json" >/dev/null 2>&1; then
		:
	elif update_fetch "$LEGACY_VERSION_RAW_URL" "$work/legacy.json" &&
		update_convert_legacy_version_index "$work/legacy.json" "$work/index.json"; then
		update_log "未检测到新版 release-index.json，已回退读取 version.json.js 清单。"
	else
		update_log "版本索引拉取或解析失败，已取消更新。"
		return 1
	fi

	case "$want_channel" in
	stable) chosen_ch="stable" ;;
	prerelease) chosen_ch="prerelease" ;;
	*)
		chosen_ch="stable"
		if [ "${update_channel:-stable}" = "all" ]; then
			s_ver=$(jq -r '.stable.version // ""' "$work/index.json" 2>/dev/null)
			p_ver=$(jq -r '.prerelease.version // ""' "$work/index.json" 2>/dev/null)
			if [ -n "$p_ver" ]; then
				if [ -z "$s_ver" ] || [ "$(update_compare "$p_ver" "$s_ver" 2>/dev/null || echo 0)" = "1" ]; then
					chosen_ch="prerelease"
				fi
			fi
		fi
		;;
	esac

	entry_json=$(update_extract_channel_json "$work/index.json" "$chosen_ch" "$pkg_key" "$installed")
	if [ "$entry_json" = "null" ]; then
		update_log "版本索引中未找到目标通道（${chosen_ch}）的可用发布信息。"
		return 1
	fi

	online=$(printf '%s\n' "$entry_json" | jq -r '.version // ""')
	tag=$(printf '%s\n' "$entry_json" | jq -r '.tag // ""')
	is_pre=$(printf '%s\n' "$entry_json" | jq -r 'if .prerelease == true then "1" else "0" end')
	filename=$(printf '%s\n' "$entry_json" | jq -r '.file // ""')
	digest=$(printf '%s\n' "$entry_json" | jq -r '.sha256 // ""')
	expected_size=$(printf '%s\n' "$entry_json" | jq -r '.size // 0')

	update_valid_ver "$online" && update_valid_tag "$tag" || { update_log "版本或 Release 标签格式无效。"; return 1; }
	cmp=$(update_compare "$online" "$installed") || { update_log "版本信息比较失败。"; return 1; }
	local ver_kind="（正式版）"
	[ "$is_pre" = "1" ] && ver_kind="（Pre-release 预发布版）"
	update_log "fancyss 本地版本 ${installed}，目标版本 ${online}${ver_kind}。"

	case "$cmp" in
	0) update_log "版本相同，保留当前安装。"; return 0 ;;
	-1) update_log "目标版本低于当前版本，在线更新不支持降级，已取消。"; return 0 ;;
	esac

	[ "$filename" = "fancyss_${arch}_${edition}.tar.gz" ] || filename="fancyss_${arch}_${edition}.tar.gz"
	case "$digest" in ''|*[!0-9a-f]*) update_log "索引缺少当前包型（${pkg_key}）的有效 SHA-256。"; return 1 ;; esac
	[ "${#digest}" = "64" ] || { update_log "索引 SHA-256 长度错误。"; return 1; }

	pkg_url="${RELEASE_BASE_URL}/${tag}/${filename}"
	update_log "从 GitHub Releases 下载 ${filename}（tag: ${tag}）..."
	update_fetch "$pkg_url" "$work/package.tar.gz" || return 1

	case "$expected_size" in
	''|0|*[!0-9]*) ;;
	*)
		actual_size=$(wc -c <"$work/package.tar.gz" 2>/dev/null | tr -d ' ')
		if [ "$actual_size" != "$expected_size" ]; then
			update_log "下载文件大小不匹配（实际 ${actual_size:-0} 字节，期望 ${expected_size} 字节），已取消更新。"
			return 1
		fi
		;;
	esac

	update_verify "$work/package.tar.gz" "$digest" || return 1
	install_verified_package "$work/package.tar.gz" "$online" "$arch" "$edition" || return 1
	rm -f "$UPDATE_INDEX_CACHE" "$UPDATE_INDEX_META" >/dev/null 2>&1 || true
	dbus set ss_basic_version_web="$online" >/dev/null 2>&1 || true
}

case "$1:$2" in
check:*)
	check_update_json "${2:-0}"
	;;
*:update)
	update_rpc "$1" update_ss auto
	;;
*:update-stable)
	update_rpc "$1" update_ss stable
	;;
*:update-prerelease)
	update_rpc "$1" update_ss prerelease
	;;
esac
