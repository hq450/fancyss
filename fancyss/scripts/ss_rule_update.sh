#!/bin/sh
. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_update_common.sh
URL_MAIN="https://raw.githubusercontent.com/hq450/fancyss/3.0/rules_ng"
# Some BusyBox versions require the last path component to exist for
# readlink -f. That component is absent between the two directory renames.
resolve_rules_dir() {
	local path=/koolshare/ss/rules target parent hops=0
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
manifest=rules.json.js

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

rule_keys() {
	local mode="$1" key
	for key in gfwlist chnroute chnlist; do
		if [ "$mode" != scheduled ] || [ "$(dbus get ss_basic_${key}_update)" = 1 ]; then echo "$key"; fi
	done
	# udplist is shipped with the package. adslist is always kept up to date;
	# updating the file leaves the filter configuration alone.
	printf '%s\n' chnroute6 adslist rotlist white_list black_list block_list apple_china google_china cdn_test
}

rule_md5() {
	local value
	value=$(md5sum <"$1") || return 1
	printf '%s\n' "${value%% *}"
}

check_rule_content() {
	local name="$1" file="$2" count="$3" ips="$4" got
	case "$name" in
	*.gz) gzip -dc "$file" >"$work/plain" || return 1; file="$work/plain" ;;
	esac
	got=$(awk 'END{print NR+0}' "$file") || return 1
	[ "$got" = "$count" ] || { update_log "$name 条目数不符：$got / $count"; return 1; }
	if [ "$name" = chnroute.txt ]; then
		got=$(awk -F/ '{
			if (NF>2 || split($1,octet,".")!=4) exit 1
			for (i=1;i<=4;i++) if (octet[i]!~/^[0-9]+$/ || octet[i]+0>255) exit 1
			prefix=(NF==1 ? 32 : $2)
			if (prefix!~/^[0-9]+$/ || prefix+0>32) exit 1
			size=1; for (i=prefix;i<32;i++) size*=2
			n+=size
		} END{printf "%.0f",n}' "$file") || { update_log "$name IPv4 网段格式无效。"; return 1; }
		[ "$got" = "$ips" ] || { update_log "$name IPv4 地址数不符：$got / $ips"; return 1; }
	fi
}

prepare_rules() {
	local mode="$1" keys key name md5 count ips file local_md5
	keys=$(rule_keys "$mode") || return 1
	update_fetch "$URL_MAIN/$manifest" "$work/online" || return 1
	jq -ers --arg keys "$keys" '
		def uint: (type=="string" or type=="number") and (tostring|test("^(0|[1-9][0-9]*)\\z"));
		if length!=1 or (.[0]|type)!="object" then error("规则清单格式有误") else .[0] end
		| ($keys|split("\n"))[] as $k | .[$k] as $v
		| ($k + (if (["gfwlist","chnlist","adslist"]|index($k))!=null then ".gz" else ".txt" end)) as $name
		| if ($v|type)=="object" and $v.name==$name and ($v.md5|type)=="string" and
			($v.md5|test("^[0-9a-f]{32}\\z")) and ($v.date|type)=="string" and ($v.date|length)>0
			and ($v.count|uint) and ($k!="chnroute" or ($v.count_ip|uint))
		  then [$k,$name,$v.md5,$v.count,($v.count_ip // "-")] | @tsv
		  else error("规则元数据有误: "+$k) end
	' "$work/online" >"$work/plan" || return 1
	jq -es --slurpfile online "$work/online" --arg keys "$keys" '
		select(length==1) | .[0] | objects |
		reduce ($keys|split("\n")[]) as $k (.; .[$k]=$online[0][$k])
	' "$rules/$manifest" >"$work/merged" || return 1
	changed=0
	while read -r key name md5 count ips; do
		file="$rules/$name"; local_md5=""
		if [ -f "$file" ]; then local_md5=$(rule_md5 "$file") || return 1; fi
		if [ "$local_md5" != "$md5" ] || [ "$mode" = force ]; then
			file="$work/$name"
			update_log "下载并校验 $name"
			update_fetch "$URL_MAIN/$name" "$file" || return 1
			[ "$(rule_md5 "$file")" = "$md5" ] || { update_log "$name MD5 不匹配。"; return 1; }
		fi
		check_rule_content "$name" "$file" "$count" "$ips" || return 1
		if [ "$local_md5" != "$md5" ]; then
			changed=1
		elif [ "$file" = "$work/$name" ]; then
			rm -f "$file" || return 1
		fi
	done <"$work/plan"
}

stage_rules() {
	local key name md5 count ips
	mkdir "$next" || return 1
	# Link unchanged files on JFFS when supported. Unlink a candidate entry
	# before copying to it, so the live generation is never modified in place.
	if ! cp -al "$rules/." "$next/" 2>/dev/null; then
		rm -rf "$next" && mkdir "$next" && cp -a "$rules/." "$next/" || return 1
	fi
	while read -r key name md5 count ips; do
		if [ -f "$work/$name" ]; then
			rm -f "$next/$name" && cp "$work/$name" "$next/$name" && chmod 644 "$next/$name" || return 1
		fi
		[ "$(rule_md5 "$next/$name")" = "$md5" ] || return 1
	done <"$work/plan"
	rm -f "$next/$manifest" && cp "$work/merged" "$next/$manifest" &&
		chmod 644 "$next/$manifest" && cmp -s "$work/merged" "$next/$manifest"
}

apply_rules() {
	env -i PATH="$PATH" FSS_RULE_APPLY=1 sh /koolshare/ss/ssconfig.sh restart 9>&- &&
		[ "$(dbus get ss_basic_status)" = 1 ]
}

run_rules() {
	local mode="$1" applied=0
	recover_rules || return 1
	[ -f "$rules/$manifest" ] || { update_log "缺少本地规则清单。"; return 1; }
	prepare_rules "$mode" || { update_log "整批校验失败，保留原规则。"; return 1; }
	if [ "$changed" = 0 ] && jq -es '.[0]==.[1]' "$rules/$manifest" "$work/merged" >/dev/null; then
		update_log "规则与清单均已是最新。"; return 0
	fi
	stage_rules || { update_log "提交准备失败，请检查规则盘可用空间。"; return 1; }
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
	# Rename the backup before discarding it: interrupted cleanup can never
	# be mistaken for an intact rollback copy on the next startup.
	if ! mv "$old" "$next"; then
		recover_rules || return 1
		[ "$applied" = 0 ] || apply_rules
		return 1
	fi
	sync
	update_log "整批规则和清单已提交。"
}

rule_worker() (
	work=/tmp/fancyss-rules.$$
	(umask 077; mkdir "$work") || exit 1
	trap 'rc=$?; recover_rules || rc=1; rm -rf "$work"; exit "$rc"' EXIT
	trap 'exit 1' INT TERM HUP
	update_proxy=0
	if netstat -nlpt 2>/dev/null | grep -w 23456 | grep -Eq 'xray|v2ray|naive|tuic|anytls-zig'; then update_proxy=1; fi
	run_rules "$1"
)

change_cru() {
	local hour
	if [ "$(dbus get ss_basic_rule_update)" = 1 ]; then
		hour=$(dbus get ss_basic_rule_update_time)
		case "$hour" in ''|*[!0-9]*) return 1 ;; esac
		[ "$hour" -lt 24 ] || return 1
	fi
	sed -i '/ssupdate/d' /var/spool/cron/crontabs/* 2>/dev/null || :
	if [ -n "$hour" ]; then
		cru a ssupdate "0 $hour * * * /bin/sh /koolshare/scripts/ss_rule_update.sh" || return 1
	fi
	update_log "规则定时设置已保存。"
}

case "$#:$1:$2" in
1:recover:)
	[ -d "$old" ] || exit 0
	exec 9>/var/lock/fancyss-online-update.lock && flock -x 9 && recover_rules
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
