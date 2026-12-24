#!/bin/sh
. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_update_common.sh
. /koolshare/scripts/ss_cron.sh
URL_MAIN="https://raw.githubusercontent.com/hq450/fancyss/3.0/rules_ng2"
# Some BusyBox versions require the last path component to exist for
# readlink -f. That component is absent between the two directory renames.
resolve_rules_dir() {
	local path=/koolshare/ss/rules_ng2 target parent hops=0
	while [ -L "$path" ]; do
		hops=$((hops+1)); [ "$hops" -le 40 ] || return 1
		target=$(readlink "$path") || return 1
		case "$target" in /*) path=$target ;; *) path="${path%/*}/$target" ;; esac
		path=${path%/}
	done
	parent=$(cd -P "${path%/*}" && pwd -P) || return 1
	case "${path##*/}" in ''|.|..) return 1 ;; esac
	printf '%s/%s\n' "${parent%/}" "${path##*/}"
}
rules=$(resolve_rules_dir) || exit 1
[ -n "$rules" ] && [ "$rules" != / ] || exit 1
next=$rules.batch-next
old=$rules.batch-old
manifest=meta/rule_counts.json

# Both slots are siblings on the destination filesystem. An old slot means
# the transaction has not committed. Never delete the only intact old copy.
recover_rules() {
	if [ -d "$old" ]; then
		update_log "恢复上次更新前的整批规则。"
		rm -rf "$next" || return 1
		if [ -d "$rules" ]; then mv "$rules" "$next" || return 1; fi
		mv "$old" "$rules" || { rm -rf "$next" && mv "$old" "$rules"; } || return 1
		sync
	fi
	rm -rf "$next"
}

rule_md5() {
	local value
	value=$(md5sum <"$1") || return 1
	printf '%s\n' "${value%% *}"
}

check_dat_content() {
	local name="$1" file="$2"
	local geotool_bin="/koolshare/bin/geotool"
	[ -x "$geotool_bin" ] || { update_log "缺少 geotool，无法校验 $name。"; return 1; }
	case "$name" in
	geosite.dat)
		"$geotool_bin" stat -i "$file" -c cn,gfw,block-list,rotlist >"$work/stat.tsv" 2>/dev/null || {
			update_log "$name 格式校验失败。"
			return 1
		}
		local cn_got gfw_got blk_got rot_got cn_exp gfw_exp blk_exp rot_exp
		read -r cn_got gfw_got blk_got rot_got <<-EOF
		$(awk -F'\t' '{k=tolower($1); v[k]=$2} END {printf "%d %d %d %d\n", v["cn"]+0, v["gfw"]+0, v["block-list"]+0, v["rotlist"]+0}' "$work/stat.tsv")
		EOF
		read -r cn_exp gfw_exp blk_exp rot_exp <<-EOF
		$(jq -r '[.site.cn.total//0, .site.gfw.total//0, .site["block-list"].total//0, .site.rotlist.total//0] | @tsv' "$work/online")
		EOF
		[ "${cn_got:-0}" = "$cn_exp" ] && [ "${gfw_got:-0}" = "$gfw_exp" ] && \
			[ "${blk_got:-0}" = "$blk_exp" ] && [ "${rot_got:-0}" = "$rot_exp" ] || {
			update_log "$name 条目数校验不符。"
			return 1
		}
		;;
	geoip.dat)
		local v4_got v6_got v4_exp v6_exp
		v4_got=$("$geotool_bin" geoip-stat -i "$file" -c cn --ipv4 2>/dev/null | awk -F'\t' 'tolower($1)=="cn"{print $2}')
		v6_got=$("$geotool_bin" geoip-stat -i "$file" -c cn --ipv6 2>/dev/null | awk -F'\t' 'tolower($1)=="cn"{print $2}')
		read -r v4_exp v6_exp <<-EOF
		$(jq -r '[.ip.cn.ipv4//0, .ip.cn.ipv6//0] | @tsv' "$work/online")
		EOF
		[ "${v4_got:-0}" = "$v4_exp" ] && [ "${v6_got:-0}" = "$v6_exp" ] || {
			update_log "$name 条目数校验不符：IPv4 ${v4_got:-0}/$v4_exp IPv6 ${v6_got:-0}/$v6_exp"
			return 1
		}
		;;
	*)
		return 1
		;;
	esac
}

prepare_rules() {
	local mode="$1" name md5 size file local_md5
	if [ "$mode" = scheduled ]; then
		case "$(dbus get ss_basic_rule_update)" in
		1|2|3|4|5) ;;
		*)
			update_log "规则定时更新未开启，跳过本次定时更新。"
			changed=0
			return 0
			;;
		esac
	fi
	update_fetch "$URL_MAIN/$manifest" "$work/online" || return 1
	jq -ers '
		def uint: (type=="number" or type=="string") and (tostring|test("^(0|[1-9][0-9]*)\\z"));
		if length!=1 or (.[0]|type)!="object" then error("规则清单格式有误") else .[0] end
		| if (.date|type)!="string" or (.date|length)==0 then error("规则清单缺少日期") else . end
		| if (.dat|type)!="object" then error("规则清单缺少 dat 元数据") else . end
		| ("geosite.dat","geoip.dat") as $name
		| .dat[$name] as $v
		| if ($v|type)=="object" and ($v.md5|type)=="string" and ($v.md5|test("^[0-9a-f]{32}\\z")) and ($v.size|uint)
		  then [$name,$v.md5,$v.size] | @tsv
		  else error("规则元数据有误: "+$name) end
	' "$work/online" >"$work/plan" || return 1
	changed=0
	while read -r name md5 size; do
		file="$rules/dat/$name"; local_md5=""
		if [ -f "$file" ]; then local_md5=$(rule_md5 "$file") || return 1; fi
		if [ "$local_md5" != "$md5" ] || [ "$mode" = force ]; then
			file="$work/$name"
			update_log "下载并校验 dat/$name"
			update_fetch "$URL_MAIN/dat/$name" "$file" || return 1
			[ "$(rule_md5 "$file")" = "$md5" ] || { update_log "$name MD5 不匹配。"; return 1; }
		fi
		check_dat_content "$name" "$file" || return 1
		if [ "$local_md5" != "$md5" ]; then
			changed=1
		elif [ "$file" = "$work/$name" ]; then
			rm -f "$file" || return 1
		fi
	done <"$work/plan"
}

stage_rules() {
	local name md5 size
	mkdir "$next" || return 1
	if ! cp -al "$rules/." "$next/" 2>/dev/null; then
		rm -rf "$next" && mkdir "$next" && cp -a "$rules/." "$next/" || return 1
	fi
	mkdir -p "$next/dat" "$next/meta" || return 1
	while read -r name md5 size; do
		if [ -f "$work/$name" ]; then
			rm -f "$next/dat/$name" && cp "$work/$name" "$next/dat/$name" && chmod 644 "$next/dat/$name" || return 1
		fi
		[ "$(rule_md5 "$next/dat/$name")" = "$md5" ] || return 1
	done <"$work/plan"
	rm -f "$next/$manifest" && cp "$work/online" "$next/$manifest" &&
		chmod 644 "$next/$manifest" && cmp -s "$work/online" "$next/$manifest"
}

apply_rules() {
	if type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound; then
		# Never bootstrap legacy settings over a managed snapshot.
		if [ -n "${txn_work:-}" ] && type fss_catalog_drain >/dev/null 2>&1; then
			fss_catalog_notify rules && fss_catalog_drain
			return $?
		fi
		fss_catalog_notify rules || return 1
		env -i PATH="$PATH" FSS_RULE_APPLY=1 FSS_FORCE_RESTART=1 sh /koolshare/ss/ssconfig.sh catalog_sync 9>&- &&
			[ "$(dbus get ss_basic_status)" = 1 ]
		return $?
	fi
	env -i PATH="$PATH" FSS_RULE_APPLY=1 sh /koolshare/ss/ssconfig.sh restart 9>&- &&
		[ "$(dbus get ss_basic_status)" = 1 ]
}

run_rules() {
	local mode="$1" applied=0
	recover_rules || return 1
	[ -f "$rules/$manifest" ] || { update_log "缺少本地规则清单 ($manifest)。"; return 1; }
	prepare_rules "$mode" || { update_log "整批校验失败，保留原规则。"; return 1; }
	[ -s "$work/online" ] || return 0
	if [ "$changed" = 0 ] && jq -es '.[0]==.[1]' "$rules/$manifest" "$work/online" >/dev/null; then
		update_log "规则与清单均已是最新。"; return 0;
	fi
	if [ -f /koolshare/scripts/ss_shunt_catalog.sh ]; then . /koolshare/scripts/ss_shunt_catalog.sh || return 1; fi
	stage_rules || { update_log "提交准备失败，请检查规则盘可用空间。"; return 1; }
	if type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound; then
		fss_catalog_check_rules "$next" || { update_log "规则更新与高级分流引用冲突，保留原规则。"; return 1; }
	fi
	sync
	mv "$rules" "$old" && mv "$next" "$rules" || { update_log "规则目录切换失败。"; return 1; }
	sync
	if [ "$changed" = 1 ] && [ "$(dbus get ss_basic_enable)" = 1 ]; then
		applied=1
		if ! apply_rules; then
			update_log "重新加载失败，恢复旧规则。"
			recover_rules || return 1
			[ "$(dbus get ss_basic_enable)" != 1 ] || apply_rules
			return 1
		fi
	fi
	if ! mv "$old" "$next"; then
		recover_rules || return 1
		[ "$applied" = 0 ] || apply_rules
		return 1
	fi
	sync
	if [ "$applied" = 0 ] && type fss_catalog_notify >/dev/null 2>&1; then fss_catalog_notify rules || return 1; fi
	update_log "整批规则和清单已提交。"
}

rule_worker() (
	work=/tmp/fancyss-rules.$$
	(umask 077; mkdir "$work") || exit 1
	trap 'rc=$?; recover_rules || rc=1; rm -rf "$work"; exit "$rc"' EXIT
	trap 'exit 1' INT TERM HUP
	update_proxy=0
	if fss_socks_listener >/dev/null; then update_proxy=1; fi
	run_rules "$1"
)

change_cru() {
	local schedule="" desc=""
	read_cron_settings || return 1
	case "$ss_basic_rule_update" in
	1|2|3|4|5)
		schedule=$(rule_update_cron_expr) || {
			update_log "规则定时参数不合法，请检查小时/分钟/间隔设置。"
			return 1
		}
		;;
	esac
	sed -i '/ssupdate/d' /var/spool/cron/crontabs/* 2>/dev/null || :
	if [ -n "$schedule" ]; then
		cru a ssupdate "$schedule /bin/sh /koolshare/scripts/ss_rule_update.sh" || return 1
		desc=$(rule_update_schedule_desc)
		update_log "规则定时设置已保存：${desc}（cron: ${schedule}）。"
	else
		update_log "规则定时更新已关闭。"
	fi
}

case "$#:$1:$2" in
1:recover:)
	if [ -d "$rules" ] && [ ! -d "$old" ] && [ ! -d "$next" ]; then exit 0; fi
	exec 9>/var/lock/fancyss-online-update.lock && flock -x 9 || exit 1
	# Recheck after waiting for the publisher. A next slot alone is uncommitted.
	[ -d "$rules" ] || [ -d "$old" ] || { update_log "缺少规则目录和可恢复的备份。"; exit 1; }
	recover_rules
	exit $? ;;
0::) action=scheduled ;;
1:force:|1:update:) action=$1 ;;
2:*:1|2:*:2)
	case "$1" in ''|*[!0-9]*) exit 1 ;; esac
	action=update; [ "$2" != 1 ] || action=settings ;;
*) exit 1 ;;
esac
exec 9>/var/lock/fancyss-online-update.lock || exit 1
if ! flock -n 9; then
	[ "$#" != 2 ] || http_response busy >/dev/null
	update_log "已有更新任务正在执行。"; exit 1
fi
if [ "$#" = 2 ]; then
	mkdir -p /tmp/upload && : >/tmp/upload/ss_log.txt || exit 1
	http_response "$1" >/dev/null
	exec >>/tmp/upload/ss_log.txt 2>&1
	trap 'echo XU6J03M6' EXIT
fi
if [ "$action" = settings ]; then change_cru; else rule_worker "$action"; fi
