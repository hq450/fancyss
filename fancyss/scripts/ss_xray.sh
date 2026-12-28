#!/bin/sh
. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_common_util.sh
. /koolshare/scripts/ss_update_common.sh
url_main="https://raw.githubusercontent.com/hq450/fancyss/3.0/binaries/xray"

xray_arch() {
	case "$1" in
	arm) echo armv5 ;; hnd|ipq32|qca) echo armv7 ;; hnd_v8|ipq64|mtk) echo arm64 ;; *) return 1 ;;
	esac
}

# Read the version and optional build commit from the executable, not DBus.
xray_info() {
	local banner
	banner=$("$1" version 2>/dev/null) || return 1
	printf '%s\n' "$banner" | awk 'NR==1 && $1=="Xray" {
		printf "%s",$2
		for(i=3;i<NF;i++) if($i ~ /^[0-9a-f]+$/ && $(i+1) ~ /^\(go/) {printf " %s",$i; break}
		print ""; found=1
	} END {if(!found) exit 1}'
}

# Parse latest_2.txt ref: v<ver>, v<ver>-<commit>, or v<ver>-<commit>-<variant> (lite|minimal).
xray_parse_ref() {
	local ref="$1" ver commit="" variant=""
	case "$ref" in v*) ver=${ref#v} ;; *) return 1 ;; esac
	case "$ver" in *-*)
		commit=${ver#*-}; ver=${ver%%-*}
		case "$commit" in *-*)
			variant=${commit#*-}; commit=${commit%%-*}
			case "$variant" in lite|minimal) ;; *) return 1 ;; esac ;;
		esac
		case "$commit" in ''|*[!0-9a-f]*) return 1 ;; esac
		[ "${#commit}" -ge 7 ] && [ "${#commit}" -le 40 ] || return 1 ;;
	esac
	[ -n "$ver" ] || return 1
	printf '%s%s\n' "$ver" "${commit:+ $commit}"
}

# Xray banners can abbreviate a longer commit from the release directory.
xray_same_commit() {
	local left="$1" right="$2"
	case "$left$right" in *[!0-9a-f]*) return 1 ;; esac
	[ "${#left}" -ge 7 ] && [ "${#right}" -ge 7 ] || return 1
	case "$left" in "$right"*) return 0 ;; esac
	case "$right" in "$left"*) return 0 ;; *) return 1 ;; esac
}

xray_pid_alive() {
	local p="$1" st=""
	[ -n "$p" ] && kill -0 "$p" 2>/dev/null || return 1
	if [ -r "/proc/$p/stat" ]; then
		IFS= read -r st <"/proc/$p/stat" 2>/dev/null || return 1
		st="${st##*) }"
		case "${st%% *}" in Z|X|x) return 1 ;; esac
	fi
	return 0
}

xray_main_pids() {
	local pid args
	for pid in $(pidof xray); do
		xray_pid_alive "$pid" || continue
		args=$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null) || continue
		case "$args" in "/koolshare/bin/xray run -c $config "|"xray run -c $config ") echo "$pid" ;; esac
	done
}

xray_expected_port() {
	local cfg="$1" p=""
	if command -v jq >/dev/null 2>&1 && [ -r "$cfg" ]; then
		p=$(jq -r '([.inbounds[]? | .port | select(type == "number" or (type == "string" and test("^[0-9]+$")))] | if index(23456) then 23456 else .[0] // empty end)' "$cfg" 2>/dev/null)
	fi
	case "$p" in
	''|*[!0-9]*) echo "23456" ;;
	*) echo "$p" ;;
	esac
}

xray_proc_now_ticks() {
	local stat_line="" rest=""
	[ -r /proc/self/stat ] || return 1
	IFS= read -r stat_line </proc/self/stat 2>/dev/null || return 1
	rest="${stat_line##*) }"
	[ "$rest" != "$stat_line" ] || return 1
	printf '%s\n' "$rest" | awk '{print $20}'
}

xray_stop_pid() {
	local target_pid="$1" n=0
	[ -n "$target_pid" ] || return 0
	if [ "$supervised" = 1 ]; then
		perpctl d xray >/dev/null 2>&1 || true
	else
		kill "$target_pid" >/dev/null 2>&1 || true
	fi
	while xray_pid_alive "$target_pid" && [ "$n" -lt 120 ]; do
		usleep 50000 2>/dev/null || sleep 0.05 2>/dev/null || sleep 1
		n=$((n+1))
	done
	if xray_pid_alive "$target_pid"; then
		kill -9 "$target_pid" >/dev/null 2>&1 || true
		usleep 50000 2>/dev/null || sleep 0.05 2>/dev/null || true
	fi
}

xray_gomemlimit() {
	local mem_kb=""
	if [ -n "${FSS_XRAY_GOMEMLIMIT+x}" ]; then
		printf '%s' "${FSS_XRAY_GOMEMLIMIT}"
		return 0
	fi
	mem_kb=$(awk '/^MemTotal:/{print $2; exit}' /proc/meminfo 2>/dev/null)
	case "$mem_kb" in
	''|*[!0-9]*) return 0 ;;
	esac
	if [ "$mem_kb" -le 300000 ]; then
		printf '%s' "48MiB"
	elif [ "$mem_kb" -le 600000 ]; then
		printf '%s' "64MiB"
	elif [ "$mem_kb" -le 1150000 ]; then
		printf '%s' "128MiB"
	fi
}

start_updated_xray() {
	local n=0 _pid="" listen_port="" stable_ms="${XRAY_UPGRADE_STABLE_MS:-1000}" min_st="" got_pid="" xmem=""
	listen_port=$(xray_expected_port "$config")
	if [ "$supervised" = 1 ]; then
		min_st=$(xray_proc_now_ticks 2>/dev/null || true)
		perpctl u xray || return 1
	else
		xmem=$(xray_gomemlimit)
		if [ -n "$xmem" ]; then
			env -i PATH="$PATH" "xray.location.asset=$assets" "GOMEMLIMIT=$xmem" /koolshare/bin/xray run -c "$config" </dev/null >/dev/null 2>&1 9>&- &
		else
			env -i PATH="$PATH" "xray.location.asset=$assets" /koolshare/bin/xray run -c "$config" </dev/null >/dev/null 2>&1 9>&- &
		fi
		_pid=$!
	fi
	if [ -x /koolshare/bin/proc-tool ]; then
		if [ -n "$_pid" ]; then
			got_pid=$(/koolshare/bin/proc-tool wait --bin xray --match "$config" --pid "$_pid" --port "$listen_port" --proto tcp --stable-ms "$stable_ms" --timeout-ms 6000 2>/dev/null)
			if [ "$?" = "0" ] && [ "$got_pid" = "$_pid" ]; then
				return 0
			fi
			kill "$_pid" >/dev/null 2>&1 || true
			usleep 50000 2>/dev/null || true
			kill -9 "$_pid" >/dev/null 2>&1 || true
			wait "$_pid" >/dev/null 2>&1 || true
			return 1
		else
			if [ -n "$min_st" ]; then
				got_pid=$(/koolshare/bin/proc-tool wait --bin xray --match "$config" --port "$listen_port" --proto tcp --min-start-time "$min_st" --stable-ms "$stable_ms" --timeout-ms 6000 2>/dev/null)
			else
				got_pid=$(/koolshare/bin/proc-tool wait --bin xray --match "$config" --port "$listen_port" --proto tcp --stable-ms "$stable_ms" --timeout-ms 6000 2>/dev/null)
			fi
			if [ "$?" = "0" ] && [ -n "$got_pid" ]; then
				return 0
			fi
			perpctl d xray >/dev/null 2>&1 || true
			return 1
		fi
	fi
	while [ "$n" -lt 6 ]; do
		sleep 1
		got_pid=$(xray_main_pids)
		if [ -n "$got_pid" ] && { [ -z "$_pid" ] || [ "$got_pid" = "$_pid" ]; }; then
			if ! type fss_named_listener >/dev/null 2>&1 || fss_named_listener tcp "$listen_port" xray >/dev/null 2>&1; then
				sleep 1
				if [ "$(xray_main_pids)" = "$got_pid" ]; then
					if ! type fss_named_listener >/dev/null 2>&1 || fss_named_listener tcp "$listen_port" xray >/dev/null 2>&1; then
						return 0
					fi
				fi
				break
			fi
		fi
		n=$((n+1))
	done
	if [ "$supervised" = 1 ]; then
		perpctl d xray >/dev/null 2>&1 || true
	elif [ -n "$_pid" ]; then
		kill "$_pid" >/dev/null 2>&1 || true
		wait "$_pid" >/dev/null 2>&1 || true
	fi
	return 1
}

install_xray() {
	local target="$1" digest="$2" stage="${1%/*}/.fancyss-xray.$$"
	local config=/koolshare/ss/xray.json assets supervised=0 pid n leftover
	cd /koolshare/bin || return 1
	(umask 077; mkdir "$stage") || return 1
	core_stage="$stage"
	cp "$work/xray" "$stage/new" && chmod 755 "$stage/new" && update_verify "$stage/new" "$digest" || return 1
	pid=$(xray_main_pids)
	if [ -n "$pid" ]; then
		case "$pid" in *[!0-9]*) update_log "发现多个活动的主配置进程，已取消更新。"; return 1 ;; esac
		assets=$(tr '\0' '\n' <"/proc/$pid/environ" | sed -n 's/^xray\.location\.asset=//p')
		# Preserve the live core's asset lookup when checking the staged binary.
		[ -n "$assets" ] || assets=${target%/*}
		env "xray.location.asset=$assets" "$stage/new" run -test -c "$config" || { update_log "新核心未通过当前配置检查。"; return 1; }
		ln "$target" "$stage/old" || cp -p "$target" "$stage/old" || return 1
		[ ! -f /koolshare/perp/xray/rc.main ] || supervised=1
	fi
	# A rename within the destination filesystem also preserves /data symlinks.
	mv -f "$stage/new" "$target" || return 1
	if [ -n "$pid" ]; then
		xray_stop_pid "$pid"
		if [ "$(xray_main_pids)" = "$pid" ] || ! start_updated_xray; then
			update_log "新核心未通过端口监听与稳定驻留校验，正在恢复原核心。"
			if [ "$supervised" = 1 ]; then
				perpctl d xray >/dev/null 2>&1 || true
			fi
			for leftover in $(xray_main_pids); do
				[ "$leftover" = "$pid" ] && continue
				kill "$leftover" >/dev/null 2>&1 || true
				usleep 50000 2>/dev/null || true
				kill -9 "$leftover" >/dev/null 2>&1 || true
			done
			mv -f "$stage/old" "$target" || return 1
			if [ -z "$(xray_main_pids)" ]; then
				if start_updated_xray; then
					update_log "已恢复原核心运行。"
				else
					update_log "原核心恢复启动失败，请手动重启插件。"
				fi
			fi
			return 1
		fi
	fi
	rm -f /tmp/fancyss-xray-caps.cache 2>/dev/null || :
	fss_xray_probe_caps "$target" >/dev/null 2>&1 || :
	dbus set ss_basic_xray_version="$online"
	update_log "Xray $ref 更新成功。"
}

update_xray() {
	local ref online commit="" installed local_commit="" info cmp arch target digest candidate
	local url candidate_commit="" local_caps="" local_cver="" local_cbld="" need_restore=0
	arch=$(xray_arch "$(get_pkg_arch)") || { update_log "未知 Xray 平台。"; return 1; }
	target=$(readlink -f /koolshare/bin/xray) || return 1
	update_fetch "$url_main/latest_2.txt" "$work/latest" || return 1
	ref=$(cat "$work/latest")
	info=$(xray_parse_ref "$ref") || { update_log "Xray 版本或提交标识无效。"; return 1; }
	online=${info%% *}; [ "$info" = "$online" ] || commit=${info#* }
	installed=0.0.0
	if [ -e "$target" ]; then
		info=$(xray_info "$target") || { update_log "无法读取已安装 Xray 版本。"; return 1; }
		installed=${info%% *}; [ "$info" = "$installed" ] || local_commit=${info#* }
		IFS='	' read -r local_caps local_cver local_cbld <<-EOF
		$(fss_xray_probe_caps "$target" 2>/dev/null || :)
		EOF
		[ -n "$local_caps" ] || local_caps="upstream"
		[ "$local_caps" = "fancyss-vnode:v2" ] || need_restore=1
	fi
	cmp=$(update_compare "$online" "$installed") || { update_log "Xray 版本信息无效。"; return 1; }
	update_log "Xray 本地版本 $installed${local_commit:+-$local_commit}，在线版本 $ref。"
	if [ "$need_restore" = 1 ]; then
		update_log "检测到当前本机 Xray 非 fancyss 定制内核（缺少虚拟节点连接观测增强），将直接下载并恢复 fancyss 定制版 $ref。"
	else
		case "$cmp" in
		0) if [ -n "$commit" ] && ! xray_same_commit "$local_commit" "$commit"; then
				update_log "版本相同，构建不同或未知，保留当前构建。"
			else update_log "版本相同，保留当前安装。"; fi
			return 0 ;;
		-1) update_log "在线版本较旧，保留当前安装。"; return 0 ;;
		esac
	fi
	url="$url_main/$ref"
	update_fetch "$url/sha256sum.txt" "$work/sums" || return 1
	digest=$(awk -v name="xray_$arch" '$2==name {
		if(NF!=2 || length($1)!=64 || $1 !~ /^[0-9a-f]+$/) exit 1
		sum=$1; count++
	} END {if(count!=1) exit 1; print sum}' "$work/sums") || { update_log "Xray 架构 SHA-256 清单无效。"; return 1; }
	update_fetch "$url/xray_$arch" "$work/xray" && update_verify "$work/xray" "$digest" || return 1
	chmod 755 "$work/xray" && candidate=$(xray_info "$work/xray") || { update_log "新核心无法在本机运行。"; return 1; }
	case "$candidate" in *" "*) candidate_commit=${candidate#* } ;; esac
	[ "${candidate%% *}" = "$online" ] && { [ -z "$commit" ] || xray_same_commit "$candidate_commit" "$commit"; } ||
		{ update_log "二进制版本或提交与发布清单不符。"; return 1; }
	install_xray "$target" "$digest"
}

[ "$2" = 2 ] && update_rpc "$1" update_xray
