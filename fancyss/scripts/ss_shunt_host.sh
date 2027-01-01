#!/bin/sh
# Authenticated bridge jobs and ssconfig run this under the same writer
# locks. There is no browser-supplied script, file name, PID or RPC target.
. /koolshare/scripts/ss_shunt_transaction.sh || exit 1
. /koolshare/scripts/ss_shunt_dispatch.sh || exit 1
. /koolshare/scripts/ss_shunt_catalog.sh || exit 1
. /koolshare/scripts/ss_shunt_backup.sh || exit 1
. /koolshare/scripts/ss_pkg_meta.sh || exit 1

host_private() {
	[ ! -L "$1" ] && { [ -d "$1" ] || mkdir "$1"; } &&
		ls -nd "$1" | awk '$1=="drwx------" && $3==0{ok=1}END{exit !ok}'
}

host_sanitize_fail_msg() {
	local s=""
	s=$(printf '%s' "${1:-}" | tr '\r\n\t' '   ' | sed 's#http://[^[:space:],'\''")][^[:space:],'\''")]*#http://<redacted>#g; s#https://[^[:space:],'\''")][^[:space:],'\''")]*#https://<redacted>#g; s/  */ /g; s/^ //; s/ $//')
	if type jq >/dev/null 2>&1; then
		printf '%s' "$s" | jq -Rr '.[0:160]' 2>/dev/null || printf '%s' "$s"
	else
		printf '%s' "$s" | cut -c1-160
	fi
}

host_clear_fail() {
	rm -f /tmp/fancyss-host/last_fail_reason /tmp/fancyss-host/last_fail_reason.tmp.* 2>/dev/null || :
}

host_record_fail() {
	local stage="$1" reason="$2" detail="${3:-}" quiet="${4:-}" full="" wrote=0
	[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] || [ "${FSS_CAPTURE_FAIL_REASON:-0}" = 1 ] || return 0
	reason=$(host_sanitize_fail_msg "$reason")
	detail=$(host_sanitize_fail_msg "$detail")
	full="${stage:+[${stage}] }${reason}${detail:+（${detail}）}"
	if type jq >/dev/null 2>&1; then
		full=$(printf '%s' "$full" | jq -Rr '.[0:200]' 2>/dev/null || printf '%s' "$full")
	else
		full=$(printf '%s' "$full" | cut -c1-200)
	fi
	if [ ! -s /tmp/fancyss-host/last_fail_reason ]; then
		if (umask 077; [ ! -L /tmp/fancyss-host ] && { [ -d /tmp/fancyss-host ] || mkdir -p /tmp/fancyss-host; } &&
			chmod 700 /tmp/fancyss-host &&
			printf '%s\n' "$full" >/tmp/fancyss-host/last_fail_reason.tmp.$$ &&
			mv -f /tmp/fancyss-host/last_fail_reason.tmp.$$ /tmp/fancyss-host/last_fail_reason) 2>/dev/null; then
			wrote=1
		fi
	fi
	if [ "$quiet" != "quiet" ] && [ "$wrote" = 1 ] && [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] && type echo_date >/dev/null 2>&1; then
		echo_date "❌ 启动失败：${full}"
	fi
}

host_read_fail() {
	local line=""
	[ -s /tmp/fancyss-host/last_fail_reason ] || return 1
	line=$(head -n 1 /tmp/fancyss-host/last_fail_reason 2>/dev/null | tr '\r\n\t' '   ' | sed 's/  */ /g; s/^ //; s/ $//')
	[ -n "$line" ] || return 1
	if type jq >/dev/null 2>&1; then
		printf '%s' "$line" | jq -Rr '.[0:200]' 2>/dev/null || printf '%s' "$line"
	else
		printf '%s' "$line" | cut -c1-200
	fi
}

# Resolve the firmware's LAN locally. Web requests never select interfaces.
host_lan() (
	local lan dir one=""
	lan=$(nvram get lan_ifname 2>/dev/null)
	[ -n "$lan" ] || lan=br0
	if [ ! -d "/sys/class/net/$lan/bridge" ];then
		# A stripped firmware or isolated namespace may lack nvram.
		set +f
		for dir in /sys/class/net/br*/bridge;do
			[ -d "$dir" ] || continue
			[ -z "$one" ] || exit 1
			one=${dir%/*}; one=${one##*/}
		done
		lan=$one
	fi
	printf '%s\n' "$lan" | grep -Eq '^br[0-9]{1,4}$' &&
		ip -4 addr show dev "$lan" | grep -q 'inet ' && echo "$lan"
)

host_lists() (
	local k data newb=""
	rm -f lists.raw lists.warn
	for k in white_domain white_ip black_domain black_ip; do
		data=$(dbus get "ss_wan_$k") || exit 1
		printf '%s' "$data" | base64 -d >"$k" || exit 1
	done
	newb=$(dbus get ss_basic_proxy_newb 2>/dev/null)
	[ "$newb" != 1 ] || printf '\nbing.com\n' >>black_domain
	jq -cn --rawfile wd white_domain --rawfile wi white_ip --rawfile bd black_domain --rawfile bi black_ip '
		def trim:
			gsub("\r"; "")
			| sub("#.*$"; "")
			| gsub("^[\\s\u00a0\u3000\ufeff]+|[\\s\u00a0\u3000\ufeff]+$"; "");
		def valid_host:
			(. | length) > 0 and (. | length) <= 253 and contains(".") and (contains("..") | not) and
			(split(".") | all(test("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$")));
		def norm_domain:
			ascii_downcase
			| if startswith("full:") then
				"full:" + (.[5:] | sub("^(\\*\\.|\\.)+"; "") | sub("\\.+$"; ""))
			  elif startswith("domain:") then
				.[7:] | sub("^(\\*\\.|\\.)+"; "") | sub("\\.+$"; "")
			  else
				(if test("^https?://") then sub("^https?://"; "") | sub("/.*$"; "") | sub(":[0-9]+$"; "")
				 elif test("^[^/]+/$") then sub("/$"; "")
				 else . end)
				| sub("^(\\*\\.|\\.)+"; "")
				| sub("\\.+$"; "")
			  end;
		def valid_domain_item:
			(if startswith("full:") then .[5:] else . end) | valid_host;
		def valid_ipv4_host:
			test("^(0|[1-9][0-9]{0,2})(\\.(0|[1-9][0-9]{0,2})){3}$")
			and (split(".") | all(tonumber <= 255));
		def valid_ipv6_host:
			test("^[0-9a-fA-F:]+$")
			and (contains(":::") | not)
			and (test("^:[^:]") | not)
			and (test("[^:]:$") | not)
			and ((split("::") | length) <= 2)
			and (
				(split("::") | length) as $parts |
				([split(":")[] | select(length > 0)]) as $grps |
				($grps | all(test("^[0-9a-fA-F]{1,4}$")))
				and (if $parts == 1 then ($grps | length) == 8 else ($grps | length) <= 7 end)
			);
		def norm_ip:
			if test("^\\[[^\\]]+\\](/[0-9]+)?$") then sub("^\\["; "") | sub("\\]"; "") else . end;
		def valid_ip_item:
			if (test("\\s") or startswith("geoip:")) then false
			else
				split("/") as $p |
				if ($p | length) > 2 then false
				elif ($p | length) == 2 and (($p[1] | test("^[1-9][0-9]*$")) | not) then false
				else
					$p[0] as $h |
					(if ($p | length) == 2 then ($p[1] | tonumber) else null end) as $bits |
					if ($h | contains(":")) then
						($h | valid_ipv6_host) and ($bits == null or ($bits >= 1 and $bits <= 128))
					else
						($h | valid_ipv4_host) and ($bits == null or ($bits >= 1 and $bits <= 32))
					end
				end
			end;
		def proc($list_name; $is_domain):
			split("\n") | to_entries | reduce .[] as $e ({items:[], seen:{}, skipped:[], normalized:[]};
				($e.value | trim) as $orig |
				if ($orig | length) == 0 then .
				else
					($orig | if $is_domain then norm_domain else norm_ip end) as $val |
					if ($val | if $is_domain then valid_domain_item else valid_ip_item end) then
						(if ($val != ($orig | ascii_downcase)) then .normalized += [{list:$list_name, line:($e.key + 1), raw:($orig[0:64]), to:$val}] else . end)
						| if .seen[$val] then . else .seen[$val] = true | .items += [$val] end
					else
						.skipped += [{list:$list_name, line:($e.key + 1), raw:($orig[0:64])}]
					end
				end
			);
		($wd | proc("域名白名单"; true)) as $rwd |
		($wi | proc("IP/CIDR 白名单"; false)) as $rwi |
		($bd | proc("域名黑名单"; true)) as $rbd |
		($bi | proc("IP/CIDR 黑名单"; false)) as $rbi |
		{
			lists: {
				whiteDomains: $rwd.items,
				whiteCidrs: $rwi.items,
				blackDomains: $rbd.items,
				blackCidrs: $rbi.items
			},
			skipped: ($rwd.skipped + $rwi.skipped + $rbd.skipped + $rbi.skipped),
			normalized: ($rwd.normalized + $rwi.normalized + $rbd.normalized + $rbi.normalized)
		}
	' >lists.raw || exit 1
	jq -c 'select((.skipped | length) > 0 or (.normalized | length) > 0) | {skipped, normalized}' lists.raw >lists.warn 2>/dev/null || :
	[ -s lists.warn ] || rm -f lists.warn
	jq -c '.lists' lists.raw
)

host_emit_lists_notice() {
	local sig="" skipped_cnt=0 norm_cnt=0 norm_sample="" skip_sample=""
	[ -s lists.warn ] || return 0
	type echo_date >/dev/null 2>&1 || return 0
	sig=$(md5sum lists.warn 2>/dev/null | awk '{print $1}')
	[ -n "$sig" ] && [ "${FSS_LISTS_WARN_SIG:-}" = "$sig" ] && return 0
	FSS_LISTS_WARN_SIG="$sig"
	norm_cnt=$(jq -r '.normalized | length' lists.warn 2>/dev/null || echo 0)
	skipped_cnt=$(jq -r '.skipped | length' lists.warn 2>/dev/null || echo 0)
	if [ "${norm_cnt:-0}" -gt 0 ] 2>/dev/null; then
		norm_sample=$(jq -r '.normalized[0:3] | map("\(.list)第\(.line)行「\(.raw)」→「\(.to)」") | join("、")' lists.warn 2>/dev/null)
		if [ "$norm_cnt" -gt 3 ]; then
			echo_date "ℹ️ 【黑白名单】已自动兼容规范化 ${norm_cnt} 条旧格式条目（如 ${norm_sample} 等），建议稍后前往【黑白名单】保存清理。"
		else
			echo_date "ℹ️ 【黑白名单】已自动兼容规范化 ${norm_cnt} 条旧格式条目（${norm_sample}），建议稍后前往【黑白名单】保存清理。"
		fi
	fi
	if [ "${skipped_cnt:-0}" -gt 0 ] 2>/dev/null; then
		skip_sample=$(jq -r '.skipped[0:5] | map("\(.list)第\(.line)行「\(.raw)」") | join("、")' lists.warn 2>/dev/null)
		if [ "$skipped_cnt" -gt 5 ]; then
			echo_date "⚠️ 【黑白名单】发现 ${skipped_cnt} 条无效条目（${skip_sample} 等），本次启动已自动忽略；请前往【黑白名单】修正并保存。"
		else
			echo_date "⚠️ 【黑白名单】发现 ${skipped_cnt} 条无效条目（${skip_sample}），本次启动已自动忽略；请前往【黑白名单】修正并保存。"
		fi
	fi
}

host_settings_sig() (
	local dir="${txn_work:-/tmp/fancyss-host}/sig.$$" group digest
	mkdir -p "$dir" || exit 1
	trap 'rm -rf "$dir"' EXIT
	export LC_ALL=C
	for group in main catalog runtime dns; do : >"$dir/$group" || exit 1; done
	dbus list ss >"$dir/settings" && dbus list fss_ >>"$dir/settings" || exit 1
	awk -F= -v d="$dir" '
		$1 == "ss_basic_enable" {has_enable=1}
		$0 !~ /^[a-zA-Z0-9_]+=/ {exit 1}
		$1 ~ /^(ss_heart_beat|fss_node_postsave_ids|ss_subprof_[a-zA-Z0-9_]+_state|ss_subscribe_profile_[a-zA-Z0-9_]+_result|sslinks_login_result|ss_basic_(status|wait|start_ts|webtest_ts|webtest_ts_epoch|webtest_all|score|latency_val|latency_batch|action|tablet|dig_opt|dig_opt_usr|logname|node_cards|node_card_order|cn_nodes|lsocks_active_port|noserver|row|hero_theme|version_web|internet6_flag))$/ {next}
		$1 ~ /^(fss_node_current(_identity)?|ssconf_basic_node)$/ {print > (d "/main"); next}
		$1 ~ /^(fss_node_[0-9]+|ss_basic_mode|ss_basic_proxy_ipv6|ss_basic_router_proxy|ss_basic_dns_hijack|ss_basic_sniff_override|ss_basic_sniff_exclude|ss_basic_lsocks_(enable|port|scope|mode|user|pass)|ss_basic_dns_plan|ss_basic_proxy_newb|ss_wan_(white|black)_(domain|ip))$/ {print > (d "/catalog"); next}
		$1 ~ /^(ss_basic_chng($|_)|ss_basic_smrt($|_)|ss_basic_block_resov$|ss_basic_add_ispdns$|ss_basic_router_domains$)/ {print > (d "/dns"); next}
		{print > (d "/runtime")}
		END {if (!has_enable) exit 1}' "$dir/settings" || exit 1
	for group in main catalog runtime dns; do
		sort "$dir/$group" -o "$dir/$group" || exit 1
	done
	md5sum "$dir/main" "$dir/catalog" "$dir/runtime" "$dir/dns" | awk '{print $1}'
)

host_save_sig() {
	local sig="${1:-}"
	[ -d /tmp/fancyss-host ] || return 0
	[ -n "$sig" ] || sig=$(host_settings_sig 2>/dev/null) || return 0
	printf '%s\n' "$sig" >/tmp/fancyss-host/apply.state.tmp && mv -f /tmp/fancyss-host/apply.state.tmp /tmp/fancyss-host/apply.state || :
}

host_save_catalog_sig() {
	local sig main_hash="" cat_hash="" old_run="" old_dns="" _ign=""
	[ -d /tmp/fancyss-host ] || return 0
	sig=$(host_settings_sig 2>/dev/null) || return 0
	if [ -s /tmp/fancyss-host/apply.state ]; then
		{
			read -r main_hash
			read -r _ign
			read -r old_run
			read -r old_dns
		} </tmp/fancyss-host/apply.state 2>/dev/null || :
		{
			read -r _ign
			read -r cat_hash
		} <<-EOF
		$sig
		EOF
		if [ -n "$main_hash" ] && [ -n "$cat_hash" ] && [ -n "$old_run" ] && [ -n "$old_dns" ]; then
			printf '%s\n%s\n%s\n%s\n' "$main_hash" "$cat_hash" "$old_run" "$old_dns" >/tmp/fancyss-host/apply.state.tmp && mv -f /tmp/fancyss-host/apply.state.tmp /tmp/fancyss-host/apply.state || :
			return 0
		fi
	fi
	host_save_sig "$sig"
}

host_save_dns_sig() {
	local sig old_main="" old_cat="" old_run="" dns_hash="" _ign=""
	[ -d /tmp/fancyss-host ] || return 0
	sig=$(host_settings_sig 2>/dev/null) || return 0
	if [ -s /tmp/fancyss-host/apply.state ]; then
		{
			read -r old_main
			read -r old_cat
			read -r old_run
		} </tmp/fancyss-host/apply.state 2>/dev/null || :
		{
			read -r _ign
			read -r _ign
			read -r _ign
			read -r dns_hash
		} <<-EOF
		$sig
		EOF
		if [ -n "$old_main" ] && [ -n "$old_cat" ] && [ -n "$old_run" ] && [ -n "$dns_hash" ]; then
			printf '%s\n%s\n%s\n%s\n' "$old_main" "$old_cat" "$old_run" "$dns_hash" >/tmp/fancyss-host/apply.state.tmp && mv -f /tmp/fancyss-host/apply.state.tmp /tmp/fancyss-host/apply.state || :
			return 0
		fi
	fi
	host_save_sig "$sig"
}

# Collect current DBus/catalog/capabilities environment without reading the archive.
host_sniff_exclude_json() {
	local data=""
	data=$(dbus get ss_basic_sniff_exclude 2>/dev/null)
	if [ -z "$data" ]; then
		printf '[]\n'
		return 0
	fi
	printf '%s' "$data" | base64 -d 2>/dev/null | jq -Rsc '
		split("\n") | map(
			if test("^\\s*#") then ""
			elif test("^\\s*regexp:"; "i") then gsub("^\\s+|\\s+$";"")
			else sub("#.*$";"") | gsub("^\\s+|\\s+$";"") end
		) | map(select(length>0))
		| reduce .[] as $x ([]; if index($x) then . else . + [$x] end)
	' 2>/dev/null || printf '[]\n'
}

host_local_socks_json() {
	local en="" req_port="" res_port="" scope="" mode="" user="" pass_b64="" pass=""
	local own_port="" active_slot="" files="" f=""
	en=$(dbus get ss_basic_lsocks_enable 2>/dev/null)
	req_port=$(dbus get ss_basic_lsocks_port 2>/dev/null)
	case "$req_port" in
	''|*[!0-9]*) req_port=10808 ;;
	*)
		if [ "$req_port" -lt 1024 ] || [ "$req_port" -gt 65535 ]; then
			req_port=10808
		fi ;;
	esac
	scope=$(dbus get ss_basic_lsocks_scope 2>/dev/null)
	case "$scope" in lan|wan) ;; *) scope="lan" ;; esac
	mode=$(dbus get ss_basic_lsocks_mode 2>/dev/null)
	case "$mode" in proxy|direct) ;; *) mode="proxy" ;; esac
	user=$(dbus get ss_basic_lsocks_user 2>/dev/null | tr -d '\r\n')
	pass_b64=$(dbus get ss_basic_lsocks_pass 2>/dev/null | tr -d '\r\n')
	if [ -n "$pass_b64" ]; then
		pass=$(printf '%s' "$pass_b64" | base64 -d 2>/dev/null | tr -d '\r\n' || true)
	fi
	res_port="$req_port"
	if [ "$en" = "1" ]; then
		if [ -s /tmp/fancyss-host/active ]; then
			read -r active_slot </tmp/fancyss-host/active 2>/dev/null || active_slot=""
			case "$active_slot" in
			a|b)
				if [ -r "/tmp/fancyss-host/$active_slot/xray.json" ]; then
					local own_pid="" other_owner=""
					[ ! -s "/tmp/fancyss-host/$active_slot/core.worker" ] || read -r own_pid _ <"/tmp/fancyss-host/$active_slot/core.worker" 2>/dev/null || own_pid=""
					own_port=$(jq -r 'first(.inbounds[]? | select(.tag=="local-socks-in") | .port) // empty' "/tmp/fancyss-host/$active_slot/xray.json" 2>/dev/null || true)
					if [ -n "$own_port" ] && [ -n "$own_pid" ] && [ -x /koolshare/bin/proc-tool ]; then
						other_owner=$(/koolshare/bin/proc-tool owners --proto any --ports "$own_port" --pids all 2>/dev/null | awk -v p="$own_pid" '$2 != "" && $2 != p {print $2; exit}')
						[ -z "$other_owner" ] || own_port=""
					fi
				fi ;;
			esac
		fi
		for f in /proc/net/tcp /proc/net/tcp6 /proc/net/udp /proc/net/udp6; do
			[ ! -r "$f" ] || files="$files $f"
		done
		if [ -n "$files" ]; then
			res_port=$(awk -v req="$req_port" -v own="$own_port" '
				function hex4(s,   i,v,c) {
					v = 0
					for (i = 1; i <= 4; i++) {
						c = index("0123456789ABCDEF", substr(s, i, 1)) - 1
						if (c < 0) return -1
						v = v * 16 + c
					}
					return v
				}
				($4 == "0A" || $4 == "07") && $2 ~ /:[0-9A-Fa-f]{4}$/ {
					p = hex4(toupper(substr($2, length($2) - 3)))
					if (p >= 1024 && p <= 65535 && (own == "" || p != own + 0)) busy[p] = 1
				}
				END {
					busy[803] = 1; busy[1053] = 1; busy[3333] = 1; busy[3334] = 1; busy[3335] = 1; busy[10085] = 1; busy[23456] = 1
					for (p = 3341; p <= 3399; p++) busy[p] = 1
					cand = req + 0
					if (cand < 1024 || cand > 65535) cand = 10808
					for (i = 0; i < 64512; i++) {
						if (!(cand in busy)) { print cand; exit 0 }
						cand = (cand >= 65535) ? 1024 : cand + 1
					}
					print req
				}
			' $files 2>/dev/null || printf '%s\n' "$req_port")
		fi
		case "$res_port" in
		''|*[!0-9]*) res_port="$req_port" ;;
		esac
	fi
	jq -cn \
		--argjson en "$(if [ "$en" = "1" ]; then echo true; else echo false; fi)" \
		--argjson req "$req_port" \
		--argjson port "$res_port" \
		--arg scope "$scope" \
		--arg mode "$mode" \
		--arg user "$user" \
		--arg pass "$pass" '
		{enabled:$en,requestedPort:$req,port:$port,scope:$scope,mode:$mode,user:$user,pass:$pass}'
}

host_prepare_env() {
	local dns main mode ipv6 rproxy dhijack sover
	host_load_modules
	fss_catalog_input >catalog 2>catalog.err || {
		host_record_fail "节点与规则采集" "读取节点列表或规则预设元数据（presets.json）失败" "$(head -n 1 catalog.err 2>/dev/null)"
		return 1
	}
	host_lists >lists 2>lists.err || {
		host_record_fail "黑白名单解析" "解析黑白名单配置（Base64/JSON）失败，请检查黑白名单内容" "$(head -n 1 lists.err 2>/dev/null)"
		return 1
	}
	host_sniff_exclude_json >sniff_exclude || {
		host_record_fail "运行环境采集" "解析域名覆写排除列表失败"
		return 1
	}
	host_local_socks_json >local_socks || {
		host_record_fail "运行环境采集" "解析本机 SOCKS5 配置失败"
		return 1
	}
	dns=$(dbus get ss_basic_dns_plan)
	main=$(dbus get fss_node_current)
	[ -n "$main" ] || main=$(dbus get ssconf_basic_node)
	mode=$(dbus get ss_basic_mode)
	case "$mode" in 1|2|3|5|6|7) ;; *) mode="7" ;; esac
	ipv6=$(dbus get ss_basic_proxy_ipv6)
	rproxy=$(dbus get ss_basic_router_proxy 2>/dev/null)
	dhijack=$(dbus get ss_basic_dns_hijack 2>/dev/null)
	case "$dhijack" in 0|1|2) ;; *) dhijack="1" ;; esac
	sover=$(dbus get ss_basic_sniff_override 2>/dev/null)
	if ! { jq -cn --arg d "$dns" '{global:{ss_basic_dns_plan:$d}}' >dns.settings &&
		fss_restore_host dns.settings >caps 2>caps.err; }; then
		host_record_fail "运行环境采集" "探测路由器能力与 DNS/内核支持失败" "$(head -n 1 caps.err 2>/dev/null)"
		return 1
	fi
	jq -cen --slurpfile cat catalog --slurpfile caps caps --slurpfile lists lists --slurpfile sexcl sniff_exclude --slurpfile lsocks local_socks \
		--arg main "$main" --arg mode "$mode" --arg ipv6 "$ipv6" --arg rproxy "$rproxy" --arg dhijack "$dhijack" --arg sover "$sover" '
		$cat[0].catalog + ($caps[0] | .capabilities.routerProxy = ($rproxy != "0") | .capabilities.dnsHijack = ($dhijack|tonumber) | .capabilities.sniffOverride = ($sover != "0") | .capabilities.sniffExclude = ($sexcl[0] // []) | .capabilities.localSocks = ($lsocks[0] // {})) + {
			mainId:$main,mainMode:($mode|tonumber),proxyIpv6:($ipv6=="1"),xrayLists:$lists[0]}' >env.current 2>env.err || {
		host_record_fail "运行环境采集" "汇总当前运行环境配置（env.current）失败" "$(head -n 1 env.err 2>/dev/null)"
		return 1
	}
}

# The same input is used for the stopped editor and first service start.
# The initial generation is published only after checking the actual service.
host_prepare() {
	host_prepare_env || return 1
	jq -cen --slurpfile a archive --slurpfile env env.current '
		$a[0] as $r | $env[0] + {
			profiles:($r.appliedProfiles//$r.profiles),customPresets:($r.appliedCustomPresets//$r.customPresets//[])}' >initial 2>initial.err || {
		host_record_fail "读取分流档案" "合并分流档案与运行环境配置失败" "$(head -n 1 initial.err 2>/dev/null)"
		return 1
	}
}

# Option B recovery: when the service is stopped or suspended (not actively running)
# and the old applied generation is blocked against live nodes/rules, check whether
# a newer saved draft compiles cleanly against env.current. If valid, promote it to
# applied (with the live catalog) so start/restart/enable succeeds without reinstalling.
host_try_promote_repaired_draft() {
	[ ! -s /tmp/fancyss-host/active ] || [ -f /tmp/fancyss-host/suspended ] || return 1
	[ -s env.current ] || return 1
	echo '{"op":"archive-load"}' | txn_store >draft.ar 2>/dev/null || return 1
	jq -e '.ok == true and .appliedProfiles != null and ((.savedRev // 0) > (.appliedRev // 0))' draft.ar >/dev/null 2>&1 || {
		rm -f draft.ar
		return 1
	}
	txn_action load saved >draft.saved 2>/dev/null || {
		rm -f draft.ar draft.saved
		return 1
	}
	cp env.current draft.env 2>/dev/null || {
		rm -f draft.ar draft.saved draft.env
		return 1
	}
	# If DBus mainId is missing/deleted, prefer saved draft's live mainId or anchor to
	# the draft's main_target virtual node (matching host_first_start).
	if ! jq -e '(.mainId // "") as $m | $m != "" and ([(.nodes // [])[] | select(.id == $m and ((.identity // "") | length) > 0)] | length > 0)' draft.env >/dev/null 2>&1; then
		jq -ce --slurpfile ds draft.saved --slurpfile ar draft.ar '
			(.nodes // []) as $ns |
			($ds[0].snapshot.mainId // "") as $smain |
			(if $smain != "" and ([$ns[] | select(.id == $smain and ((.identity // "") | length) > 0)] | length > 0) then $smain
			 elif ($ar[0].profiles.main_target.kind // "") == "group" then
				($ar[0].profiles.main_target.group_id // "") as $gid |
				([($ar[0].profiles.node_groups // [])[] | select(.id == $gid)][0] // null) as $grp |
				([($grp.members // [])[] | .node_id as $nid | $ns[] | select(.id == $nid and ((.identity // "") | length) > 0)][0].id
					// [$ns[] | select(((.type // 0) | tostring) != "6" and ((.identity // "") | length) > 0)][0].id
					// [$ns[] | select(((.identity // "") | length) > 0)][0].id // "")
			 else "" end) as $pick |
			if $pick != "" then .mainId = $pick else . end
		' draft.env >draft.env.next 2>/dev/null && mv draft.env.next draft.env || {
			rm -f draft.ar draft.saved draft.env draft.env.next
			return 1
		}
	fi
	if ! jq -e '(.mainId // "") as $m | $m != "" and ([(.nodes // [])[] | select(.id == $m and ((.identity // "") | length) > 0)] | length > 0)' draft.env >/dev/null 2>&1; then
		rm -f draft.ar draft.saved draft.env
		return 1
	fi
	jq -cen --slurpfile env draft.env --slurpfile ar draft.ar '
		$env[0] + {
			profiles: $ar[0].profiles,
			customPresets: ($ar[0].customPresets // [])
		}
	' >draft.check.in 2>/dev/null || {
		rm -f draft.ar draft.saved draft.env draft.check.in
		return 1
	}
	"$txn_tool" shunt-plan --stdin <draft.check.in >draft.check.out 2>/dev/null || :
	if ! [ -s draft.check.out ] || ! jq -e '.ok == true and .routingCompiled == true and ((.errors // []) | length == 0)' draft.check.out >/dev/null 2>&1; then
		rm -f draft.ar draft.saved draft.env draft.check.in draft.check.out
		return 1
	fi
	jq -ce '(.appliedProfiles.rev // .appliedRev) as $arev | .profiles | .rev = $arev' draft.ar >draft.applied 2>/dev/null || {
		rm -f draft.ar draft.saved draft.env draft.check.in draft.check.out draft.applied
		return 1
	}
	jq -ce --slurpfile ap draft.applied --slurpfile env draft.env '
		{
			op: "archive-normalize",
			baseRev: .savedRev,
			profiles: .profiles,
			appliedProfiles: $ap[0],
			customPresets: (.customPresets // []),
			appliedCustomPresets: (.customPresets // []),
			catalog: ($env[0] | {nodes, presets, rulesetRev, mainId, mainMode, proxyIpv6, capabilities, xrayLists} | with_entries(select(.value != null)))
		}
	' draft.ar >draft.norm.req 2>/dev/null || {
		rm -f draft.ar draft.saved draft.env draft.check.in draft.check.out draft.applied draft.norm.req
		return 1
	}
	txn_store <draft.norm.req >draft.norm.res 2>/dev/null || :
	if ! [ -s draft.norm.res ] || ! jq -e '.ok == true and .status == "normalized"' draft.norm.res >/dev/null 2>&1; then
		rm -f draft.ar draft.saved draft.env draft.check.in draft.check.out draft.applied draft.norm.req draft.norm.res
		return 1
	fi
	local _d_saved_rev="" _d_main_id="" _d_main_ident="" _d_main_grp="" _pdir="${profile_root:-/var/run/fancyss-profile}"
	_d_saved_rev=$(jq -r '.savedRev // ""' draft.ar 2>/dev/null || true)
	jq -ce '{op:"archive-discard", baseRev:.savedRev}' draft.ar | txn_store >/dev/null 2>&1 || :
	_d_main_id=$(jq -r '.mainId // empty' draft.env 2>/dev/null || true)
	if [ -n "$_d_main_id" ] && type dbus >/dev/null 2>&1; then
		_d_main_ident=$(jq -r --arg id "$_d_main_id" 'first(.nodes[]? | select(.id == $id) | (.identity // "")) // empty' draft.env 2>/dev/null || true)
		if [ "$_d_main_id" != "$(dbus get fss_node_current 2>/dev/null)" ]; then
			dbus set fss_node_current="$_d_main_id" >/dev/null 2>&1 || :
			dbus set ssconf_basic_node="$_d_main_id" >/dev/null 2>&1 || :
			[ -z "$_d_main_ident" ] || dbus set fss_node_current_identity="$_d_main_ident" >/dev/null 2>&1 || :
		fi
		_d_main_grp=$(jq -r 'if (.profiles.main_target | type) == "object" and .profiles.main_target.kind == "group" and ((.profiles.main_target.group_id // "") | length) > 0 then .profiles.main_target.group_id else "main" end' draft.ar 2>/dev/null || true)
		[ -z "$_d_main_grp" ] || dbus set fss_data_main_group="$_d_main_grp" >/dev/null 2>&1 || :
	fi
	rm -f "$_pdir/catalog.event" "$_pdir/catalog.processing" "$_pdir/view.cache" 2>/dev/null || :
	echo_date "🔧 检测到旧运行配置存在失效节点引用，已自动采用【高级分流】中最新且核验通过的暂存草稿（修订 #${_d_saved_rev:-?}）恢复启动！"
	rm -f draft.ar draft.saved draft.env draft.check.in draft.check.out draft.applied draft.norm.req draft.norm.res
	return 0
}

# Account, DNS and mode controls still live outside the profile editor.
# Project them onto both heads, never promote a saved draft on live restart.
host_refresh_settings() {
	local action="$1" result lan main_only="${2:-0}" host_force_restart="${3:-0}" main="" main_ident="" fast_ok=0 apply_rc=0 _reply_st=""
	lan=$(host_lan) || {
		host_record_fail "网络接口检测" "无法识别本机 LAN 网桥接口（br0 等）或接口尚未分配 IPv4 地址"
		return 1
	}
	if [ "$lan" != "$ingress" ] && [ ! -e /tmp/fancyss-host/active ];then
		printf '%s\n' "$lan" >"$ledger/ingress.next" &&
			mv "$ledger/ingress.next" "$ledger/ingress" || {
			host_record_fail "写入配置档案" "更新接口绑定文件（ingress）失败，请检查 /jffs 剩余空间或权限"
			return 1
		}
		ingress=$lan
	fi
	if [ "$main_only" = 1 ]; then
		main=$(dbus get fss_node_current)
		[ -n "$main" ] || main=$(dbus get ssconf_basic_node)
		main_ident=$(dbus get fss_node_current_identity)
		case "$main:$main_ident" in
		*[!0-9a-zA-Z_:-]*|:*) main="" ;;
		esac
		if [ -n "$main" ]; then
			printf '{"op":"catalog-prepare","switchMain":{"toId":"%s","toIdentity":"%s"}}\n' "$main" "$main_ident" >settings
			apply_rc=0
			fss_catalog_apply "$PWD/settings" "$PWD/settings.reply" || apply_rc=$?
			if [ "$apply_rc" = 0 ]; then
				fast_ok=1
			elif [ "$apply_rc" != 2 ]; then
				host_record_fail "配置应用" "主节点快速切换核验失败"
				return 1
			fi
		fi
	fi
	if [ "$fast_ok" != 1 ]; then
		if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] && { [ "${FSS_FORCE_RESTART:-0}" = 1 ] || [ "${host_force_restart:-0}" = 1 ] || [ "${FSS_BANNER_EMITTED:-0}" = 1 ]; }; then
			echo_date "📦 正在采集运行环境与最新节点配置..."
		fi
		txn_action load applied >prior 2>prior.err || {
			host_record_fail "读取分流档案" "读取已应用配置档案（applied）失败" "$(head -n 1 prior.err 2>/dev/null)"
			return 1
		}
		cp prior settings.prior || {
			host_record_fail "读取分流档案" "复制临时配置快照失败（请检查 /tmp 剩余空间）"
			return 1
		}
		host_prepare_env || { rm -f settings.prior; return 1; }
		host_emit_lists_notice
		# If DBus main node is unset/removed (e.g. deleted while stopped or dropped by subscription)
		# but a Virtual Node is bound as main_target, anchor mainId to its first valid member
		# (matching host_first_start) so startup does not fail on a dead legacy fallback mainId.
		if ! jq -e '(.mainId // "") as $m | $m != "" and ([(.nodes // [])[] | select(.id == $m and ((.identity // "") | length) > 0)] | length > 0)' env.current >/dev/null 2>&1 &&
			jq -e '(.snapshot.profiles.main_target.kind // "") == "group"' prior >/dev/null 2>&1 &&
			jq -e '((.nodes // []) | length > 0)' env.current >/dev/null 2>&1; then
			jq -ce --slurpfile p prior '
				(.nodes // []) as $ns |
				($p[0].snapshot.profiles.main_target.group_id // "") as $gid |
				([($p[0].snapshot.profiles.node_groups // [])[] | select(.id == $gid)][0] // null) as $grp |
				([($grp.members // [])[] | .node_id as $nid | $ns[] | select(.id == $nid)][0].id
					// [$ns[] | select(((.type // 0) | tostring) != "6")][0].id
					// $ns[0].id // "") as $anchor |
				if $anchor != "" then .mainId = $anchor else . end
			' env.current >env.anchor && mv env.anchor env.current || {
				host_record_fail "虚拟节点校验" "计算虚拟节点锚点主节点失败"
				rm -f settings.prior
				return 1
			}
		fi
		if ! jq -e '(.mainId // "") as $m | $m != "" and ([(.nodes // [])[] | select(.id == $m and ((.identity // "") | length) > 0)] | length > 0)' env.current >/dev/null 2>&1; then
			if host_try_promote_repaired_draft; then
				rm -f settings.prior
				return 0
			fi
			echo_date "⚠️ 当前选中的主节点已不存在或已失效，请先在【帐号设置】或【节点管理】重新选择一个可用节点后再启动。"
			host_record_fail "主节点校验" "当前选中的主节点已不存在或已失效，请先重新选择可用节点后再启动" "" quiet
			rm -f settings.prior
			return 1
		fi
		jq -cen --slurpfile from prior --slurpfile to env.current '
			$from[0].snapshot as $a | $to[0] as $b |
			([$a.nodes[]? | select(.id==$a.mainId)][0].identity // "") as $a_ident |
			([$b.nodes[]? | select(.id==$b.mainId)][0].identity // "") as $b_ident |
			{op:"catalog-prepare",catalog:($b|{mainMode,proxyIpv6,capabilities,xrayLists,presets,rulesetRev,nodes})} |
			if $a.mainId==$b.mainId and $a_ident==$b_ident then . else
				.switchMain={fromId:$a.mainId,fromIdentity:$a_ident,toId:$b.mainId,toIdentity:$b_ident}
			end' >settings || {
			host_record_fail "配置核验" "生成配置同步请求（settings）失败"
			rm -f settings.prior
			return 1
		}
		fss_catalog_apply "$PWD/settings" "$PWD/settings.reply" || {
			host_record_fail "配置应用" "应用分流与运行配置失败"
			rm -f settings.prior
			return 1
		}
	fi
	if [ -s settings.reply ] && jq -e '.status=="blocked"' settings.reply >/dev/null 2>&1; then
		if host_try_promote_repaired_draft; then
			rm -f settings.prior
			return 0
		fi
		local blocked_detail=""
		[ -s settings.prior ] && blocked_detail=$(host_report_blocked settings.reply settings.prior)
		if [ -n "$blocked_detail" ]; then
			echo_date "⚠️ 节点或规则库存在冲突（${blocked_detail}），请前往【高级分流】修复失效引用后重试。"
			host_record_fail "规则引用冲突" "节点或规则库存在冲突（${blocked_detail}），请前往高级分流修复失效引用" "" quiet
		else
			echo_date "⚠️ 节点或规则库存在冲突，请前往【高级分流】修复失效引用后重试。"
			host_record_fail "规则引用冲突" "节点或规则库存在冲突，请前往高级分流修复失效引用" "" quiet
		fi
		rm -f settings.prior
		return 1
	fi
	result=$(jq -er 'select(.ok)|.status' settings.reply 2>/dev/null) || {
		_reply_st=$(jq -r '.status // "unknown"' settings.reply 2>/dev/null || echo unknown)
		host_record_fail "配置应用" "配置核验未通过（status=${_reply_st}）"
		rm -f settings.prior
		return 1
	}
	rm -f settings.prior
	if [ "$result" = applied ];then settings_applied=1;fi
}

# Sync snapshot-owned DBus runtime controls back from the authoritative applied
# generation after a failed/rolled-back live apply, preventing DBus/slot drift.
host_restore_dbus_from_applied() {
	local snap_src="" active_slot="" mode="" main_id="" main_ident="" ipv6="" rproxy="" dhijack="" sover="" sexcl_b64="" dns_plan=""
	local ls_en="" ls_port="" ls_scope="" ls_mode="" ls_user_b64="" ls_pass_b64=""
	local cur_mode="" cur_main="" cur_ident="" cur_legacy="" cur_v6="" cur_rp="" cur_dh="" cur_so="" cur_se="" cur_dns="" reverted=""
	[ -s /tmp/fancyss-host/active ] || return 0
	if [ -n "${txn_work:-}" ] && [ -d "${txn_work}" ] && txn_action load applied >"$txn_work/.restore_applied.json" 2>/dev/null; then
		snap_src="$txn_work/.restore_applied.json"
	else
		read -r active_slot </tmp/fancyss-host/active 2>/dev/null || active_slot=""
		case "$active_slot" in
		a|b) [ -r "/tmp/fancyss-host/$active_slot/snapshot" ] && snap_src="/tmp/fancyss-host/$active_slot/snapshot" ;;
		esac
	fi
	[ -n "$snap_src" ] && [ -r "$snap_src" ] || return 0
	IFS='|' read -r mode main_id main_ident ipv6 rproxy dhijack sover sexcl_b64 dns_plan ls_en ls_port ls_scope ls_mode ls_user_b64 ls_pass_b64 <<-EOF
	$(jq -r '
		(.snapshot // .) as $s |
		(($s.mainId // "") | tostring) as $mid |
		(([$s.nodes[]? | select((.id | tostring) == $mid)][0].identity // "") | tostring) as $mident |
		(($s.capabilities.sniffExclude // []) | join("\n")) as $se_raw |
		($s.capabilities.localSocks // {}) as $ls |
		[
			(($s.mainMode // "") | tostring),
			$mid,
			$mident,
			(if $s.proxyIpv6 == true then "1" else "0" end),
			(if $s.capabilities.routerProxy == false then "0" else "1" end),
			(($s.capabilities.dnsHijack // 1) | tostring),
			(if $s.capabilities.sniffOverride == false then "0" else "1" end),
			(if ($se_raw | length) > 0 then ($se_raw | @base64) else "" end),
			(if ($s.capabilities.dnsPlan // "") == "smartdns" then "2" else "1" end),
			(if $ls.enabled == true then "1" else "0" end),
			(($ls.requestedPort // $ls.port // 10808) | tostring),
			(($ls.scope // "lan") | tostring),
			(($ls.mode // "proxy") | tostring),
			(if (($ls.user // "") | length) > 0 then ($ls.user | @base64) else "" end),
			(if (($ls.pass // "") | length) > 0 then ($ls.pass | @base64) else "" end)
		] | join("|")
	' "$snap_src" 2>/dev/null || true)
	EOF
	[ "$snap_src" = "${txn_work:-}/.restore_applied.json" ] && rm -f "$snap_src" 2>/dev/null || :
	case "$mode" in
	1|2|3|5|6|7)
		cur_mode=$(dbus get ss_basic_mode 2>/dev/null || true)
		if [ "$cur_mode" != "$mode" ]; then
			dbus set ss_basic_mode="$mode" >/dev/null 2>&1 && reverted="${reverted:+${reverted}、}代理模式" || :
		fi ;;
	esac
	case "$main_id" in
	''|*[!0-9]*) ;;
	*)
		if [ -n "$(dbus get "fss_node_${main_id}" 2>/dev/null)" ] || [ -n "$(dbus get "ssconf_basic_name_${main_id}" 2>/dev/null)" ]; then
			cur_main=$(dbus get fss_node_current 2>/dev/null || true)
			cur_ident=$(dbus get fss_node_current_identity 2>/dev/null || true)
			cur_legacy=$(dbus get ssconf_basic_node 2>/dev/null || true)
			if [ "$cur_main" != "$main_id" ] || { [ -n "$main_ident" ] && [ "$cur_ident" != "$main_ident" ]; } || { [ -n "$cur_legacy" ] && [ "$cur_legacy" != "$main_id" ]; }; then
				dbus set fss_node_current="$main_id" >/dev/null 2>&1 || :
				[ -z "$main_ident" ] || dbus set fss_node_current_identity="$main_ident" >/dev/null 2>&1 || :
				[ -z "$cur_legacy" ] || dbus set ssconf_basic_node="$main_id" >/dev/null 2>&1 || :
				reverted="${reverted:+${reverted}、}主节点"
			fi
		fi ;;
	esac
	case "$ipv6" in
	0|1)
		cur_v6=$(dbus get ss_basic_proxy_ipv6 2>/dev/null || true)
		if [ "${cur_v6:-0}" != "$ipv6" ]; then
			dbus set ss_basic_proxy_ipv6="$ipv6" >/dev/null 2>&1 && reverted="${reverted:+${reverted}、}IPv6代理" || :
		fi ;;
	esac
	case "$rproxy" in
	0|1)
		cur_rp=$(dbus get ss_basic_router_proxy 2>/dev/null || true)
		if [ "${cur_rp:-1}" != "$rproxy" ]; then
			dbus set ss_basic_router_proxy="$rproxy" >/dev/null 2>&1 && reverted="${reverted:+${reverted}、}本机代理" || :
		fi ;;
	esac
	case "$dhijack" in
	0|1|2)
		cur_dh=$(dbus get ss_basic_dns_hijack 2>/dev/null || true)
		case "$cur_dh" in 0|1|2) ;; *) cur_dh="1" ;; esac
		if [ "$cur_dh" != "$dhijack" ]; then
			dbus set ss_basic_dns_hijack="$dhijack" >/dev/null 2>&1 && reverted="${reverted:+${reverted}、}DNS重定向" || :
		fi ;;
	esac
	case "$sover" in
	0|1)
		cur_so=$(dbus get ss_basic_sniff_override 2>/dev/null || true)
		if [ "${cur_so:-1}" != "$sover" ]; then
			dbus set ss_basic_sniff_override="$sover" >/dev/null 2>&1 && reverted="${reverted:+${reverted}、}域名覆写" || :
		fi ;;
	esac
	cur_se=$(dbus get ss_basic_sniff_exclude 2>/dev/null || true)
	if [ "$cur_se" != "$sexcl_b64" ]; then
		dbus set ss_basic_sniff_exclude="$sexcl_b64" >/dev/null 2>&1 && reverted="${reverted:+${reverted}、}覆写排除域名" || :
	fi
	case "$ls_en" in
	0|1)
		local ls_user_dec="" ls_changed=0
		[ -z "$ls_user_b64" ] || ls_user_dec=$(printf '%s' "$ls_user_b64" | base64 -d 2>/dev/null || true)
		if [ "$(dbus get ss_basic_lsocks_enable 2>/dev/null || echo 0)" != "$ls_en" ]; then
			dbus set ss_basic_lsocks_enable="$ls_en" >/dev/null 2>&1 && ls_changed=1 || :
		fi
		if [ -n "$ls_port" ] && [ "$(dbus get ss_basic_lsocks_port 2>/dev/null || echo 10808)" != "$ls_port" ]; then
			dbus set ss_basic_lsocks_port="$ls_port" >/dev/null 2>&1 && ls_changed=1 || :
		fi
		if [ -n "$ls_scope" ] && [ "$(dbus get ss_basic_lsocks_scope 2>/dev/null || echo lan)" != "$ls_scope" ]; then
			dbus set ss_basic_lsocks_scope="$ls_scope" >/dev/null 2>&1 && ls_changed=1 || :
		fi
		if [ -n "$ls_mode" ] && [ "$(dbus get ss_basic_lsocks_mode 2>/dev/null || echo proxy)" != "$ls_mode" ]; then
			dbus set ss_basic_lsocks_mode="$ls_mode" >/dev/null 2>&1 && ls_changed=1 || :
		fi
		if [ "$(dbus get ss_basic_lsocks_user 2>/dev/null || true)" != "$ls_user_dec" ]; then
			dbus set ss_basic_lsocks_user="$ls_user_dec" >/dev/null 2>&1 && ls_changed=1 || :
		fi
		if [ "$(dbus get ss_basic_lsocks_pass 2>/dev/null || true)" != "$ls_pass_b64" ]; then
			dbus set ss_basic_lsocks_pass="$ls_pass_b64" >/dev/null 2>&1 && ls_changed=1 || :
		fi
		[ "$ls_changed" = 0 ] || reverted="${reverted:+${reverted}、}本机SOCKS5" ;;
	esac
	case "$dns_plan" in
	1|2)
		cur_dns=$(dbus get ss_basic_dns_plan 2>/dev/null || true)
		if [ "${cur_dns:-1}" != "$dns_plan" ]; then
			dbus set ss_basic_dns_plan="$dns_plan" >/dev/null 2>&1 && reverted="${reverted:+${reverted}、}DNS方案" || :
		fi ;;
	esac
	if [ -n "$reverted" ]; then
		echo_date "↩️ 已回滚未生效的设置（${reverted}），与当前运行配置保持一致。"
	fi
}

host_cleanup_legacy_runtime() {
	type nvram >/dev/null 2>&1 || return 0
	[ ! -s /tmp/fancyss-host/active ] || return 0
	local pids="" p="" found=0 t="" chain="" rule=""
	pids=$(ps w 2>/dev/null | awk '
		/\/tmp\/fancyss-host\// { next }
		/(\/koolshare\/bin\/xray|(^| )xray)([[:space:]]|.*[[:space:]])(-c|--config)[[:space:]]+(\/koolshare\/ss\/xray\.json|\/tmp\/xray\.json)/ { print $1; next }
		/chinadns-ng[[:space:]].*(\/tmp\/chinadns_ng\.conf|\/koolshare\/ss\/)/ { print $1; next }
		/smartdns[[:space:]].*(\/tmp\/smartdns|\/koolshare\/ss\/)/ { print $1; next }
		/ipt2socks[[:space:]].*(-p[[:space:]]*3333|-l[[:space:]]*3333)/ { print $1; next }
		/\/koolshare\/bin\/anytls-zig[[:space:]]+-server[[:space:]]+/ { print $1; next }
		/(tuic-client|anytls-zig|rss-local|naive)[[:space:]].*(\/koolshare\/ss\/|\/tmp\/(tuic|anytls|ssr|naive))/ { print $1; next }
	')
	if [ -n "$pids" ]; then
		found=1
		echo_date "清理旧版残留代理与DNS进程..."
		for p in $pids; do kill "$p" >/dev/null 2>&1 || :; done
		sleep 1
		for p in $pids; do kill -9 "$p" >/dev/null 2>&1 || :; done
	fi
	if [ "$found" = 1 ] || iptables -t nat -S SHADOWSOCKS >/dev/null 2>&1 || iptables -t mangle -S SHADOWSOCKS >/dev/null 2>&1; then
		for t in nat mangle filter; do
			for chain in PREROUTING OUTPUT FORWARD; do
				iptables -t "$t" -S "$chain" 2>/dev/null | awk '/-j SHADOWSOCKS/{sub(/^-A /,""); print}' | while read -r rule; do
					[ -n "$rule" ] || continue
					# shellcheck disable=SC2086
					iptables -t "$t" -D $rule >/dev/null 2>&1 || :
				done
			done
			for chain in $(iptables -t "$t" -S 2>/dev/null | awk '$1=="-N" && $2 ~ /^SHADOWSOCKS/ {print $2}'); do
				iptables -t "$t" -F "$chain" >/dev/null 2>&1 || :
			done
			for chain in $(iptables -t "$t" -S 2>/dev/null | awk '$1=="-N" && $2 ~ /^SHADOWSOCKS/ {print $2}'); do
				iptables -t "$t" -X "$chain" >/dev/null 2>&1 || :
			done
		done
		for chain in ignlist ignlist6 white_list white_list6 black_list black_list6 gfwlist gfwlist6 router router6 chnroute chnroute6; do
			ipset destroy "$chain" >/dev/null 2>&1 || :
		done
	fi
}

host_first_start() {
	local key FSS_OLD_KEY="" FSS_CANDIDATE_KEY="" FSS_VERIFY_KEY=""
	host_cleanup_legacy_runtime
	txn_action archive-load >archive 2>archive.err || {
		host_record_fail "读取分流档案" "读取初始分流档案（archive.json）失败" "$(head -n 1 archive.err 2>/dev/null)"
		return 1
	}
	host_prepare || return 1
	host_emit_lists_notice
	# If DBus main node is unset/removed (e.g. dropped by subscription update) but a Virtual Node
	# is bound as main_target, anchor mainId to its first valid member (or first available node)
	# so enabling the plugin works directly with the Virtual Node.
	if ! jq -e '(.mainId // "") as $m | $m != "" and ([(.nodes // [])[] | select(.id == $m)] | length > 0)' initial >/dev/null 2>&1 &&
		jq -e '(.profiles.main_target.kind // "") == "group" and ((.nodes // []) | length > 0)' initial >/dev/null 2>&1; then
		jq -ce '
			(.nodes // []) as $ns |
			(.profiles.main_target.group_id // "") as $gid |
			([(.profiles.node_groups // [])[] | select(.id == $gid)][0] // null) as $grp |
			([($grp.members // [])[] | .node_id as $nid | $ns[] | select(.id == $nid)][0].id
				// [$ns[] | select(((.type // 0) | tostring) != "6")][0].id
				// $ns[0].id // "") as $anchor |
			if $anchor != "" then .mainId = $anchor else . end
		' initial >initial.anchor && mv initial.anchor initial || {
			host_record_fail "虚拟节点校验" "计算初始虚拟节点锚点失败"
			return 1
		}
	fi
	if ! jq -e '(.mainId // "") != ""' initial >/dev/null 2>&1; then
		host_record_fail "主节点校验" "尚未选择有效的主节点，请先在【帐号设置】或【节点管理】选择一个节点后再启动"
		return 1
	fi
	jq -ce 'select(.mainId!="")|{op:"seed",snapshot:.,options:{operation:"apply",hot:true,cron:0,dns:0}}' initial >seed || {
		host_record_fail "配置校验" "构造初始分流快照（seed）失败"
		return 1
	}
	if ! txn_store <seed >seed.out 2>seed.err || ! key=$(jq -er .key seed.out 2>/dev/null); then
		if [ -n "${txn_tool:-}" ] && { "$txn_tool" shunt-plan --stdin <initial >first.plan 2>/dev/null || [ -s first.plan ]; } &&
			jq -e '.ok != true and ((.errors // []) | length > 0)' first.plan >/dev/null 2>&1; then
			local plan_detail=""
			plan_detail=$(host_report_plan_errors first.plan initial)
			if jq -e '(.errors // []) | length > 0 and all(.code == "invalid_lists")' first.plan >/dev/null 2>&1; then
				echo_date "⚠️ 检测到【黑白名单】存在格式异常：${plan_detail}"
				echo_date "💡 请前往【黑白名单】修正上述无效条目并保存后，再重新启用插件。"
				host_record_fail "黑白名单校验" "黑白名单存在格式异常（${plan_detail}）" "" quiet
			else
				echo_date "⚠️ 检测到高级分流或节点引用存在失效配置：${plan_detail}"
				echo_date "💡 请前往【高级分流】将失效出站更换为可用节点并保存后，再重新启用插件。"
				host_record_fail "高级分流校验" "高级分流或节点引用存在失效配置（${plan_detail}）" "" quiet
			fi
		elif [ -s seed.err ]; then
			echo_date "⚠️ 初始化分流配置校验失败（$(head -n 1 seed.err)），请检查当前节点与高级分流配置。"
			host_record_fail "配置校验" "初始化分流配置校验失败" "$(head -n 1 seed.err 2>/dev/null)" quiet
		else
			host_record_fail "配置校验" "初始化分流配置（seed）未通过，请检查当前节点与高级分流配置"
		fi
		return 1
	fi
	jq -ce '{snapshot:.snapshot,options:.options}' seed >first || {
		host_record_fail "配置校验" "生成初始运行请求（first）失败"
		return 1
	}
	ingress=$(host_lan) || {
		host_record_fail "网络接口检测" "无法识别本机 LAN 网桥接口（br0 等）或接口尚未分配 IPv4 地址"
		return 1
	}
	printf '%s\n' "$ingress" >"$ledger/ingress.next" || {
		host_record_fail "写入配置档案" "无法写入接口绑定文件（ingress.next），请检查 /jffs 剩余空间或权限"
		return 1
	}
	if FSS_CANDIDATE_KEY="$key" host_engine replace "$ingress" "$PWD/first" &&
		FSS_VERIFY_KEY="$key" host_engine verify "$ingress" "$PWD/first"; then
		[ "${FSS_HOST_VERBOSE_LOG:-0}" != 1 ] || echo_date "📝 正在提交初始配置档案与运行状态..."
		if mv "$ledger/ingress.next" "$ledger/ingress" &&
			jq -ce --arg key "$key" '.op="init"|.verified={key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' seed |
				txn_store >head 2>head.err && jq -e --arg key "$key" '.applied.key==$key' head >/dev/null; then
			dbus set ss_basic_status=1 || {
				host_record_fail "写入状态" "更新 DBus 运行状态（ss_basic_status=1）失败"
				return 1
			}
			return 0
		fi
		host_record_fail "提交配置档案" "写入初始分流状态档案（state.json）失败，请检查 /jffs 剩余空间或文件系统权限" "$(head -n 1 head.err 2>/dev/null)"
	fi
	if [ ! -s "$ledger/state.json" ];then
		host_engine stop "$ingress" && rm -f "$ledger/ingress" "$ledger/ingress.next"
	fi
	return 1
}

host_engine() {
	if [ "${1:-}" = dns-cache ] || [ "${1:-}" = dns-reload ]; then
		/bin/sh /koolshare/ss/ss_shunt_engine.sh "$@" 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null
		return $?
	fi
	if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ]; then
		case "${1:-}" in
		replace|stop|verify)
			FSS_OLD_KEY="${FSS_OLD_KEY:-}" FSS_CANDIDATE_KEY="${FSS_CANDIDATE_KEY:-}" FSS_VERIFY_KEY="${FSS_VERIFY_KEY:-}" \
				/bin/sh /koolshare/ss/ss_shunt_engine.sh "$@" 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null
			return $? ;;
		esac
	fi
	FSS_OLD_KEY="${FSS_OLD_KEY:-}" FSS_CANDIDATE_KEY="${FSS_CANDIDATE_KEY:-}" FSS_VERIFY_KEY="${FSS_VERIFY_KEY:-}" \
		/bin/sh /koolshare/ss/ss_shunt_engine.sh "$@" 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null
}

host_emit_env_summary() {
	[ "${FSS_ENV_SUMMARY_EMITTED:-0}" != 1 ] || return 0
	FSS_ENV_SUMMARY_EMITTED=1
	export FSS_ENV_SUMMARY_EMITTED
	local model="" fw_type="" fw_ver="" firmver="" buildno="" extendno="" kernel="" arch=""
	local pkg_arch="" pkg_type="" pkg_ver="" pkg_name="" xray_ver="" dns_plan="" dns_ver="" dns_mode="" dns_desc=""
	local mem_info="" jffs_free="" mode_id="" mode_lbl="" v6_en="" v6_lbl="" dev_cnt=0 exit_desc=""
	local grp_info="" node_id="" node_type="" ks_tag="" os_name=""

	model=$(nvram get odmpid 2>/dev/null)
	[ -n "$model" ] || model=$(nvram get productid 2>/dev/null)
	[ -n "$model" ] || model="Router"
	firmver=$(nvram get firmver 2>/dev/null)
	buildno=$(nvram get buildno 2>/dev/null)
	extendno=$(nvram get extendno 2>/dev/null)
	ks_tag=$(printf '%s' "$extendno" | grep -E '_kool' || true)
	if [ -d /koolshare ]; then
		if [ -n "$ks_tag" ]; then
			fw_type="kc官改"
		else
			fw_type="kc梅林"
		fi
	else
		os_name=$(uname -o 2>/dev/null || true)
		case "$os_name" in
		*Merlin*|*merlin*) fw_type="梅林" ;;
		*) fw_type="官固" ;;
		esac
	fi
	extendno=$(printf '%s' "$extendno" | sed 's/_koolcenter$//; s/_koolshare$//')
	fw_ver="${firmver:+${firmver}_}${buildno}${extendno:+_${extendno}}"
	kernel=$(uname -r 2>/dev/null || echo "-")
	arch=$(uname -m 2>/dev/null || echo "-")

	pkg_arch=$(dbus get ss_basic_pkg_arch 2>/dev/null)
	pkg_type=$(dbus get ss_basic_pkg_type 2>/dev/null)
	pkg_ver=$(dbus get ss_basic_version_local 2>/dev/null)
	[ -n "$pkg_ver" ] || pkg_ver=$(sed -n '1p' /koolshare/ss/version 2>/dev/null || echo "-")
	pkg_name="${pkg_arch:+${pkg_arch}_}${pkg_type:-full}"

	local xray_caps="" xray_bld="" xray_tag=""
	if [ -x /koolshare/bin/xray ]; then
		if [ -r /koolshare/scripts/ss_common_util.sh ]; then
			. /koolshare/scripts/ss_common_util.sh
		fi
		if type fss_xray_probe_caps >/dev/null 2>&1; then
			IFS='	' read -r xray_caps xray_ver xray_bld <<-EOF
			$(fss_xray_probe_caps /koolshare/bin/xray 2>/dev/null || :)
			EOF
			[ -n "$xray_caps" ] || xray_caps="missing"
			if [ "$xray_caps" = "fancyss-vnode:v2" ]; then
				xray_tag="(定制)"
			elif [ -n "$xray_ver" ]; then
				xray_tag="(非定制)"
			fi
		else
			xray_ver=$(/koolshare/bin/xray version 2>/dev/null | awk 'NR==1{print $2; exit}')
		fi
	fi
	dns_plan=$(dbus get ss_basic_dns_plan 2>/dev/null)
	if [ "$dns_plan" = "2" ]; then
		[ -x /koolshare/bin/smartdns ] && dns_ver=$(/koolshare/bin/smartdns -v 2>&1 | awk 'NR==1{print $2; exit}')
		case "$(dbus get ss_basic_smrt 2>/dev/null)" in
		2) dns_mode="国外" ;;
		3) dns_mode="智能" ;;
		*) dns_mode="国内" ;;
		esac
		dns_desc="SmartDNS${dns_ver:+ ${dns_ver}}(${dns_mode})"
	else
		[ -x /koolshare/bin/chinadns-ng ] && dns_ver=$(/koolshare/bin/chinadns-ng -V 2>&1 | awk 'NR==1{sub(/^20/, "", $2); print $2; exit}')
		case "$(dbus get ss_basic_chng 2>/dev/null)" in
		1) dns_mode="国内" ;;
		2) dns_mode="国外" ;;
		*) dns_mode="智能" ;;
		esac
		dns_desc="ChinaDNS${dns_ver:+ ${dns_ver}}(${dns_mode})"
	fi

	mem_info=$(awk '
		/^MemTotal:/ { tot = $2 }
		/^MemAvailable:/ { avail = $2 }
		/^MemFree:/ { mf = $2 }
		/^Buffers:/ { buf = $2 }
		/^Cached:/ { cac = $2 }
		END {
			if (tot > 0) {
				a = (avail > 0) ? avail : (mf + buf + cac)
				printf "%d/%dM", int(a / 1024), int(tot / 1024)
			}
		}
	' /proc/meminfo 2>/dev/null)
	jffs_free=$(df -m /jffs 2>/dev/null | awk 'END{if (NF>=4) { m=$(NF-2)+0; if (m>=1024) printf "%.1fG", m/1024; else printf "%dM", m }}')

	mode_id=$(dbus get ss_basic_mode 2>/dev/null)
	case "$mode_id" in
	1) mode_lbl="GFW列表" ;;
	2) mode_lbl="大陆白名单" ;;
	3) mode_lbl="游戏模式" ;;
	5) mode_lbl="全局模式" ;;
	6) mode_lbl="回国模式" ;;
	7) mode_lbl="Xray分流" ;;
	*) mode_lbl="模式${mode_id:-?}" ;;
	esac
	v6_en=$(dbus get ss_basic_proxy_ipv6 2>/dev/null)
	if [ "$v6_en" = "1" ] && [ -f /tmp/.fss_ipv6_proxy_deferred ]; then
		v6_lbl="v6待就绪"
	elif [ "$v6_en" = "1" ]; then
		v6_lbl="v6开"
	else
		v6_lbl="v6关"
	fi

	local ledger_dir="${ledger:-/koolshare/configs/fancyss/shunt-ledger}"
	if [ -r "$ledger_dir/archive.json" ]; then
		grp_info=$(jq -r '
			(.data.appliedProfiles // .data.profiles // .appliedProfiles // .profiles // {}) as $p |
			if ($p.main_target.kind // "") == "group" then
				($p.main_target.group_id // "") as $gid |
				(($p.node_groups // []) | map(select(.id == $gid)) | .[0]) as $g |
				if $g then
					(($g.strategy // "least_load") |
						if . == "least_load" then "综合优选"
						elif . == "failover" then "自动容灾"
						elif . == "least_ping" then "最低延迟"
						elif . == "round_robin" then "负载均衡"
						elif . == "manual" then "手动选择"
						else . end) + "," + (($g.members // []) | length | tostring)
				else "未解析" end
			else "" end
		' "$ledger_dir/archive.json" 2>/dev/null || true)
		dev_cnt=$(jq -r '((.data.appliedProfiles // .data.profiles // .appliedProfiles // .profiles // {}).devices // []) | map(select(.enabled != false)) | length' "$ledger_dir/archive.json" 2>/dev/null || echo 0)
	fi
	if [ -n "$grp_info" ]; then
		exit_desc="虚拟(${grp_info})"
	else
		node_id=$(dbus get fss_node_current 2>/dev/null)
		[ -n "$node_id" ] || node_id=$(dbus get ssconf_basic_node 2>/dev/null)
		if [ -n "$node_id" ]; then
			node_type=$(dbus get "fss_node_${node_id}" 2>/dev/null | base64 -d 2>/dev/null | jq -r '.type // empty' 2>/dev/null || true)
		fi
		case "$node_type" in
		0) exit_desc="单节点(SS)" ;;
		1) exit_desc="单节点(SSR)" ;;
		3) exit_desc="单节点(V2Ray)" ;;
		4) exit_desc="单节点(Xray)" ;;
		5) exit_desc="单节点(Trojan)" ;;
		6) exit_desc="单节点(Naïve)" ;;
		7) exit_desc="单节点(TUIC)" ;;
		8) exit_desc="单节点(Hy2)" ;;
		9) exit_desc="单节点(AnyTLS)" ;;
		10) exit_desc="链式代理" ;;
		11) exit_desc="单节点(Mieru)" ;;
		*) exit_desc="单节点" ;;
		esac
	fi

	local dev_suffix=""
	[ "${dev_cnt:-0}" -le 0 ] 2>/dev/null || dev_suffix=" | ${dev_cnt}组"

	echo_date "【环境】${model} | ${fw_type}${fw_ver:+ ${fw_ver}} | ${kernel} ${arch}"
	echo_date "【组件】${pkg_name} ${pkg_ver}${xray_ver:+ | Xray ${xray_ver}${xray_tag}}${mem_info:+ | RAM ${mem_info}}${jffs_free:+ | JFFS ${jffs_free}}"
	echo_date "【运行】${mode_lbl} | ${exit_desc} | ${dns_desc} | ${v6_lbl}${dev_suffix}"
}

host_shutdown_for_incompatible_xray() {
	local _ic_caps="" _ic_ver=""
	[ -f /tmp/fancyss-host/xray_vnode_incompatible ] || return 1
	IFS='	' read -r _ic_caps _ic_ver </tmp/fancyss-host/xray_vnode_incompatible 2>/dev/null || true
	rm -f /tmp/fancyss-host/xray_vnode_incompatible 2>/dev/null || :
	echo_date "🛑 检测到 Xray 核心（${_ic_ver:-未知版本}）不支持虚拟节点，正在自动关闭【科学上网】插件..."
	! type apply_progress >/dev/null 2>&1 || apply_progress off "Xray 内核不支持虚拟节点，插件已自动关闭" || :
	host_pre_stop_hooks >/dev/null 2>&1 || :
	host_stop_ipv6_defer_watcher >/dev/null 2>&1 || :
	host_clear_suspended >/dev/null 2>&1 || :
	host_stop_aux 1 >/dev/null 2>&1 || :
	if [ -n "${ingress:-}" ] && [ -s /tmp/fancyss-host/active ]; then
		( FSS_HOST_VERBOSE_LOG=0; host_engine stop "$ingress" ) >/dev/null 2>&1 || :
	fi
	rm -f /tmp/fancyss-host/apply.state /tmp/upload/fancyss_node_name.txt 2>/dev/null || :
	host_sync_dnsmasq stop >/dev/null 2>&1 || :
	host_sync_cron stop >/dev/null 2>&1 || :
	dbus set ss_basic_enable=0 >/dev/null 2>&1 || :
	dbus set ss_basic_status=0 >/dev/null 2>&1 || :
	echo_date "🛑 插件已自动关闭！请重新安装 fancyss 插件（或执行 /koolshare/scripts/ss_xray.sh 2）恢复定制版 Xray 核心，或切回普通节点后再重新开启。"
	host_footer stop
	return 0
}

host_banner() {
	if [ "${FSS_BANNER_EMITTED:-0}" = 1 ]; then
		FSS_BANNER_EMITTED=0
	else
		echo_date "======================= 梅林固件 - 【科学上网】 ========================"
		echo_date ""
		case "${1:-}" in
		start) echo_date "------------------------- 启动【科学上网】 -----------------------------" ;;
		restart) echo_date "------------------------- 重启【科学上网】 -----------------------------" ;;
		stop) echo_date "------------------------- 关闭【科学上网】 -----------------------------" ;;
		esac
	fi
	case "${1:-}" in
	start|restart) host_emit_env_summary ;;
	esac
}

host_mark_runtime_start() {
	local up_now="" ts_now=""
	mkdir -p /tmp/fancyss-host 2>/dev/null || :
	read -r up_now _ </proc/uptime 2>/dev/null || up_now=""
	up_now=${up_now%%.*}
	if [ -n "$up_now" ]; then
		printf '%s\n' "$up_now" >/tmp/fancyss-host/start_uptime.tmp 2>/dev/null &&
			mv -f /tmp/fancyss-host/start_uptime.tmp /tmp/fancyss-host/start_uptime 2>/dev/null || :
	fi
	ts_now=$(date +%s 2>/dev/null || echo "")
	case "$ts_now" in
	''|*[!0-9]*) ;;
	*) dbus set ss_basic_start_ts="$ts_now" >/dev/null 2>&1 || : ;;
	esac
}

host_clear_runtime_start() {
	rm -f /tmp/fancyss-host/start_uptime /tmp/fancyss-host/start_uptime.tmp 2>/dev/null || :
	dbus remove ss_basic_start_ts >/dev/null 2>&1 || :
}

host_footer() {
	case "${1:-}" in
	start)
		host_mark_runtime_start
		echo_date "------------------------ 【科学上网】 启动完毕 ------------------------"
		echo_date ""
		echo_date "Across the Great Wall we can reach every corner in the world!"
		echo_date ""
		echo_date "======================= 梅林固件 - 【科学上网】 ========================"
		;;
	stop)
		host_clear_runtime_start
		echo_date "------------------------ 【科学上网】已关闭 ----------------------------"
		echo_date ""
		echo_date "你已经成功关闭科学上网服务~"
		echo_date "See you again!"
		echo_date ""
		echo_date "======================= 梅林固件 - 【科学上网】 ========================"
		;;
	esac
}

host_pre_stop_hooks() {
	[ -d /koolshare/ss/postscripts ] || return 0
	(
		cd /koolshare/ss/postscripts || exit 0
		for i in $(find ./ -maxdepth 1 -name 'P*' 2>/dev/null | sort -r); do
			[ -r "$i" ] || continue
			echo_date "------------- 【科学上网】 关闭前触发脚本: $i ------------"
			"$i" stop
			echo_date "----------------- 触发脚本: $i 运行完毕 -----------------"
		done
	) || :
}

host_post_start_hooks() {
	[ -d /koolshare/ss/postscripts ] || return 0
	(
		cd /koolshare/ss/postscripts || exit 0
		for i in $(find ./ -maxdepth 1 -name 'P*' 2>/dev/null | sort); do
			[ -r "$i" ] || continue
			echo_date "------------- 【科学上网】 启动后触发脚本: $i -------------"
			"$i" start
			echo_date "----------------- 触发脚本: $i 运行完毕 -----------------"
		done
	) || :
}

host_sync_dnsmasq() {
	local mode="${1:-start}" lan_ip="" upstream="" custom_b64="" sig="" saved_sig="" dm_pids="" old_dm_pid="" new_dm_pid="" vlan_nu=0 w=0
	local sig_file="/tmp/.fss_dnsmasq_applied.sig" postconf="/koolshare/ss/rules/dnsmasq.postconf"
	local boot_mark="/tmp/fancyss-host/.dnsmasq_bootstrapped"
	type nvram >/dev/null 2>&1 && type service >/dev/null 2>&1 || return 0
	if [ "$mode" = stop ]; then
		local need_restart=0
		[ -e /tmp/fancyss-host/dns.upstream ] && { rm -f /tmp/fancyss-host/dns.upstream; need_restart=1; }
		[ -L /jffs/scripts/dnsmasq.postconf ] && { rm -f /jffs/scripts/dnsmasq.postconf; need_restart=1; }
		[ -L /jffs/scripts/dnsmasq-sdn.postconf ] && { rm -f /jffs/scripts/dnsmasq-sdn.postconf; need_restart=1; }
		[ -e /jffs/configs/dnsmasq.d/custom.conf ] && { rm -f /jffs/configs/dnsmasq.d/custom.conf; need_restart=1; }
		rm -f /tmp/custom.conf "$sig_file" "$boot_mark" 2>/dev/null || :
		if [ "$need_restart" = 1 ]; then
			echo_date "恢复dnsmasq配置并重启dnsmasq服务..."
			service restart_dnsmasq >/dev/null 2>&1 || :
		fi
		return 0
	fi
	[ -r "$postconf" ] && [ -s /tmp/fancyss-host/active ] || return 0
	lan_ip=$(awk '{print $2; exit}' "/tmp/fancyss-host/$(cat /tmp/fancyss-host/active)/ingress" 2>/dev/null)
	[ -n "$lan_ip" ] || return 0
	upstream="${lan_ip}#1053"
	printf '%s\n' "$upstream" >/tmp/fancyss-host/dns.upstream.tmp && mv -f /tmp/fancyss-host/dns.upstream.tmp /tmp/fancyss-host/dns.upstream || return 0
	custom_b64=$(dbus get ss_dnsmasq 2>/dev/null || true)
	vlan_nu=$(ifconfig 2>/dev/null | grep -E '^br' | grep -vc '^br0' || echo 0)
	sig=$(
		{
			printf 'upstream=%s\nvlan=%s\ncustom=%s\n' "$upstream" "$vlan_nu" "$custom_b64"
			md5sum "$postconf" 2>/dev/null
		} | md5sum | awk '{print $1}'
	)
	# Ensure router-local resolver (Xray, AnyTLS, curl, webtest) uses 127.0.0.1
	# (dnsmasq -> 1053 chinadns-ng/smartdns) instead of bypassing directly to WAN ISP DNS.
	local dlc=""
	dlc=$(nvram get dns_local_cache 2>/dev/null || true)
	if [ "$dlc" = "0" ]; then
		nvram set dns_local_cache=1
		nvram commit
	fi
	[ -r "$sig_file" ] && read -r saved_sig <"$sig_file" 2>/dev/null || saved_sig=""
	if [ -n "$sig" ] && [ "$sig" = "$saved_sig" ] &&
		pidof dnsmasq >/dev/null 2>&1 &&
		[ -L /jffs/scripts/dnsmasq.postconf ] &&
		{ [ -z "$custom_b64" ] || [ -L /jffs/configs/dnsmasq.d/custom.conf ]; } &&
		grep -Fq "server=${upstream}" /etc/dnsmasq.conf 2>/dev/null; then
		if ! grep -q "127\.0\.0\.1" /etc/resolv.conf 2>/dev/null; then
			printf 'nameserver 127.0.0.1\n' >/etc/resolv.conf 2>/dev/null || :
		fi
		if [ -f "$boot_mark" ]; then
			rm -f "$boot_mark" 2>/dev/null || :
			return 0
		fi
		dm_pids=$(pidof dnsmasq 2>/dev/null || true)
		[ -z "$dm_pids" ] || kill -HUP $dm_pids >/dev/null 2>&1 || :
		echo_date "dnsmasq配置未变化，跳过重启（已发送HUP刷新）..."
		return 0
	fi
	rm -f "$boot_mark" /tmp/custom.conf /jffs/configs/dnsmasq.d/custom.conf /jffs/scripts/dnsmasq.postconf /jffs/scripts/dnsmasq-sdn.postconf 2>/dev/null || :
	mkdir -p /jffs/configs/dnsmasq.d /jffs/scripts 2>/dev/null || :
	if [ -n "$custom_b64" ]; then
		echo_date "添加自定义dnsmasq设置到/tmp/custom.conf..."
		printf '%s' "$custom_b64" | base64 -d 2>/dev/null | sort -u >/tmp/custom.conf
		[ -s /tmp/custom.conf ] && ln -sf /tmp/custom.conf /jffs/configs/dnsmasq.d/custom.conf 2>/dev/null || :
	fi
	ln -sf "$postconf" /jffs/scripts/dnsmasq.postconf 2>/dev/null || :
	[ "${vlan_nu:-0}" -ge 1 ] 2>/dev/null && ln -sf "$postconf" /jffs/scripts/dnsmasq-sdn.postconf 2>/dev/null || :
	old_dm_pid=$(pidof dnsmasq 2>/dev/null || true)
	echo_date "重启dnsmasq服务（上游 ${upstream}）..."
	service restart_dnsmasq >/dev/null 2>&1 || :
	while [ "$w" -lt 40 ]; do
		new_dm_pid=$(pidof dnsmasq 2>/dev/null || true)
		if [ -n "$new_dm_pid" ] && grep -Fq "server=${upstream}" /etc/dnsmasq.conf 2>/dev/null; then
			if [ -z "$old_dm_pid" ] || [ "$new_dm_pid" != "$old_dm_pid" ] || [ "$w" -ge 15 ]; then
				break
			fi
		fi
		usleep 100000 2>/dev/null || sleep 1
		w=$((w + 1))
	done
	if ! grep -q "127\.0\.0\.1" /etc/resolv.conf 2>/dev/null; then
		printf 'nameserver 127.0.0.1\n' >/etc/resolv.conf 2>/dev/null || :
	fi
	printf '%s\n' "$sig" >"$sig_file" 2>/dev/null || :
}

host_stop_ipv6_defer_watcher() {
	local wf="/tmp/fancyss-host/ipv6_defer.pid" wpid=""
	[ -r "$wf" ] || return 0
	read -r wpid <"$wf" 2>/dev/null || wpid=""
	case "$wpid" in ''|*[!0-9]*) ;; *) [ "$wpid" -gt 1 ] 2>/dev/null && kill "$wpid" >/dev/null 2>&1 || : ;; esac
	rm -f "$wf" 2>/dev/null || :
}

host_check_ipv6_defer_watcher() {
	local slot="" dual_json="" wf="/tmp/fancyss-host/ipv6_defer.pid" v6_reason=""
	host_stop_ipv6_defer_watcher
	type nvram >/dev/null 2>&1 || return 0
	[ "$(dbus get ss_basic_enable 2>/dev/null)" = 1 ] || return 0
	[ "$(dbus get ss_basic_proxy_ipv6 2>/dev/null)" = 1 ] || return 0
	[ "$(nvram get ipv6_service 2>/dev/null)" != disabled ] || return 0
	[ -s /tmp/fancyss-host/active ] || return 0
	read -r slot </tmp/fancyss-host/active 2>/dev/null || return 0
	dual_json="/tmp/fancyss-host/$slot/dual/dual.json"
	[ -s "$dual_json" ] || return 0
	# Only watch if IPv6 proxy was requested, not active yet, and WAN IPv6 is transiently absent.
	jq -e '.requested == true and .v6 == null' "$dual_json" >/dev/null 2>&1 || return 0
	v6_reason=$(jq -r '.reason // ""' "$dual_json" 2>/dev/null || true)
	case "$v6_reason" in
	wan_not_ready|deferred) ;;
	*) return 0 ;;
	esac
	. /koolshare/scripts/ss_wan.sh 2>/dev/null || return 0
	echo_date "ℹ️检测到已开启IPv6代理但WAN IPv6暂未就绪，已启动后台监测（就绪后自动拉起双栈）..."
	(
		local i=0
		while [ "$i" -lt 24 ]; do
			sleep 5
			[ "$(dbus get ss_basic_enable 2>/dev/null)" = 1 ] || exit 0
			[ "$(dbus get ss_basic_proxy_ipv6 2>/dev/null)" = 1 ] || exit 0
			fss_wan_refresh >/dev/null 2>&1 || :
			if ip -6 route show default 2>/dev/null | grep -q default && fss_wan_probe 6 >/dev/null 2>&1; then
				sleep 2
				[ "$(dbus get ss_basic_enable 2>/dev/null)" = 1 ] || exit 0
				/bin/sh /koolshare/ss/ssconfig.sh restart >/dev/null 2>&1 || :
				exit 0
			fi
			i=$((i + 1))
		done
		rm -f "$wf" 2>/dev/null || :
	) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
	printf '%s\n' "$!" >"$wf" 2>/dev/null || :
}

host_stop_resume_watcher() {
	local wf="/tmp/fancyss-host/resume_watch.pid" wpid=""
	[ -r "$wf" ] || return 0
	read -r wpid <"$wf" 2>/dev/null || wpid=""
	case "$wpid" in
	''|*[!0-9]*) ;;
	*) [ "$wpid" -gt 1 ] 2>/dev/null && [ "${FSS_RESUME_WATCHER_PID:-}" != "$wpid" ] && kill "$wpid" >/dev/null 2>&1 || : ;;
	esac
	rm -f "$wf" 2>/dev/null || :
}

host_clear_suspended() {
	host_stop_resume_watcher
	rm -f /tmp/fancyss-host/suspended /tmp/fancyss-host/.prep_rc /tmp/fancyss-host/last_fail_reason /tmp/fancyss-host/last_fail_reason.tmp.* 2>/dev/null || :
}

host_start_resume_watcher() {
	local reason_code="${1:-wan_down}" wf="/tmp/fancyss-host/resume_watch.pid"
	if [ -n "${FSS_RESUME_WATCHER_PID:-}" ] && kill -0 "$FSS_RESUME_WATCHER_PID" 2>/dev/null; then
		printf '%s\n' "$FSS_RESUME_WATCHER_PID" >"$wf" 2>/dev/null || :
		return 0
	fi
	host_stop_resume_watcher
	type nvram >/dev/null 2>&1 || return 0
	[ "$(dbus get ss_basic_enable 2>/dev/null)" = 1 ] || return 0
	[ -f /tmp/fancyss-host/suspended ] || return 0
	(
		local i=0 sleep_sec=8 nonet="" my_pid=""
		my_pid=$(/bin/sh -c 'echo $PPID' 2>/dev/null || echo "")
		[ -f /koolshare/scripts/ss_wan.sh ] && . /koolshare/scripts/ss_wan.sh 2>/dev/null || :
		# Watch up to ~4 hours (first 30 ticks every 8s, then every 15s); N99 nat-start also resumes immediately.
		while [ "$i" -lt 960 ]; do
			[ "$i" -ge 30 ] && sleep_sec=15
			sleep "$sleep_sec"
			[ "$(dbus get ss_basic_enable 2>/dev/null)" = 1 ] || exit 0
			[ -f /tmp/fancyss-host/suspended ] || exit 0
			if iptables -t nat -L PREROUTING -n >/dev/null 2>&1; then
				nonet=$(dbus get ss_basic_nonetcheck 2>/dev/null)
				if [ "$reason_code" = "nat_pending" ] || [ "$nonet" = "1" ] || {
					type fss_wan_refresh >/dev/null 2>&1 && fss_wan_refresh >/dev/null 2>&1
					ip -4 route show default 2>/dev/null | grep -q default &&
						type fss_wan_probe >/dev/null 2>&1 && fss_wan_probe 4 >/dev/null 2>&1
				}; then
					sleep 2
					[ "$(dbus get ss_basic_enable 2>/dev/null)" = 1 ] || exit 0
					[ -f /tmp/fancyss-host/suspended ] || exit 0
					{
						echo_date "🔄 检测到外网与防火墙已就绪，正在自动恢复挂起中的【科学上网】服务..."
						FSS_SSLOG_CAPTURED=1 FSS_RESUME_WATCHER_PID="$my_pid" /bin/sh /koolshare/ss/ssconfig.sh start_nat || :
					} >>/tmp/upload/ss_log.txt 2>&1
					if [ -s /tmp/fancyss-host/active ] && [ ! -f /tmp/fancyss-host/suspended ]; then
						exit 0
					fi
				fi
			fi
			i=$((i + 1))
		done
		rm -f "$wf" 2>/dev/null || :
	) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
	printf '%s\n' "$!" >"$wf" 2>/dev/null || :
}

host_mark_suspended() {
	local code="${1:-start_failed}" msg="${2:-服务已挂起，等待恢复后重试}" watch="${3:-0}" now_ts=""
	( umask 077; mkdir -p /tmp/fancyss-host && chmod 700 /tmp/fancyss-host ) 2>/dev/null || :
	now_ts=$(date +%s 2>/dev/null || echo 0)
	printf '%s\t%s\t%s\n' "$code" "$now_ts" "$msg" >/tmp/fancyss-host/suspended.tmp.$$ 2>/dev/null &&
		mv -f /tmp/fancyss-host/suspended.tmp.$$ /tmp/fancyss-host/suspended 2>/dev/null || :
	dbus set ss_basic_status=0 >/dev/null 2>&1 || :
	if [ "$watch" = 1 ]; then
		host_start_resume_watcher "$code"
	else
		host_stop_resume_watcher
	fi
}

host_suspend_cleanup_runtime() {
	local ing="${1:-}"
	host_pre_stop_hooks >/dev/null 2>&1 || :
	host_stop_ipv6_defer_watcher >/dev/null 2>&1 || :
	host_stop_aux 1 >/dev/null 2>&1 || :
	rm -f /tmp/fancyss-host/apply.state /tmp/upload/fancyss_node_name.txt 2>/dev/null || :
	if [ -s /tmp/fancyss-host/active ]; then
		[ -n "$ing" ] || ing=$(host_lan 2>/dev/null || echo "")
		[ -z "$ing" ] || ( FSS_HOST_VERBOSE_LOG=0; host_engine stop "$ing" ) >/dev/null 2>&1 || :
	fi
	host_sync_dnsmasq stop >/dev/null 2>&1 || :
	host_sync_cron stop >/dev/null 2>&1 || :
}

host_suspend_on_failure() {
	local action_name="${1:-start}" ing="${2:-}" prep_rc="${3:-0}" nonet="" watch=0 fail_reason=""
	fail_reason=$(host_read_fail 2>/dev/null || true)
	if [ "$prep_rc" = 2 ]; then
		host_suspend_cleanup_runtime "$ing"
		host_clear_suspended
		dbus set ss_basic_enable=0 >/dev/null 2>&1 || :
		dbus set ss_basic_status=0 >/dev/null 2>&1 || :
		echo_date "🛑 路由器基础运行模式不满足要求${fail_reason:+（${fail_reason}）}，插件已自动关闭。"
		return 0
	fi
	host_suspend_cleanup_runtime "$ing"
	if [ "$prep_rc" = 3 ]; then
		host_mark_suspended "wan_down" "活动 WAN 断网，服务已挂起；外网恢复后将自动重新拉起" 1
		echo_date "⏸️ 外网暂不可用，插件已进入【已挂起】状态（保留开启开关）；外网恢复后将自动重新拉起。"
		return 0
	fi
	if type iptables >/dev/null 2>&1 && ! iptables -t nat -L PREROUTING -n >/dev/null 2>&1; then
		host_mark_suspended "nat_pending" "防火墙 NAT 规则暂未就绪，服务已挂起；就绪后将自动重新拉起" 1
		echo_date "⏸️ 防火墙 NAT 表暂未就绪，插件已进入【已挂起】状态（保留开启开关）；就绪后将自动重新拉起。"
		return 0
	fi
	nonet=$(dbus get ss_basic_nonetcheck 2>/dev/null)
	if [ "$nonet" != 1 ] && [ -f /koolshare/scripts/ss_wan.sh ]; then
		. /koolshare/scripts/ss_wan.sh 2>/dev/null || :
		fss_wan_refresh >/dev/null 2>&1 || :
		if ! fss_wan_probe 4 >/dev/null 2>&1; then
			host_mark_suspended "wan_down" "活动 WAN 断网，服务已挂起；外网恢复后将自动重新拉起" 1
			echo_date "⏸️ 外网暂不可用，插件已进入【已挂起】状态（保留开启开关）；外网恢复后将自动重新拉起。"
			return 0
		fi
	fi
	case "$action_name" in
	start|start_nat) watch=1 ;;
	esac
	if [ -n "$fail_reason" ]; then
		host_mark_suspended "start_failed" "启动失败：${fail_reason}" "$watch"
		echo_date "❌ 确切失败原因：${fail_reason}"
	else
		host_mark_suspended "start_failed" "启动核验未通过，服务已挂起（保留开启开关，可点击立即重试或检查日志）" "$watch"
	fi
	echo_date "⏸️ 启动未通过核验，插件已进入【已挂起】状态（保留开启开关），请检查节点配置或网络状态。"
}

host_sync_autostart() {
	[ -d /koolshare/init.d ] && [ -f /koolshare/ss/ssconfig.sh ] || return 0
	[ -L /koolshare/init.d/S99shadowsocks.sh ] || ln -sf /koolshare/ss/ssconfig.sh /koolshare/init.d/S99shadowsocks.sh 2>/dev/null || :
	[ -L /koolshare/init.d/N99shadowsocks.sh ] || ln -sf /koolshare/ss/ssconfig.sh /koolshare/init.d/N99shadowsocks.sh 2>/dev/null || :
}

host_sync_cron() {
	local mode="${1:-start}"
	type cru >/dev/null 2>&1 && [ -f /koolshare/scripts/ss_cron.sh ] || return 0
	if [ "$mode" = stop ]; then
		echo_date "清理插件定时任务..."
		(
			. /koolshare/scripts/ss_cron.sh
			kill_cron_job >/dev/null 2>&1 || :
			remove_ss_reboot_job >/dev/null 2>&1 || :
			if cru l 2>/dev/null | grep -q ss_tri_check; then
				sed -i '/ss_tri_check/d' /var/spool/cron/crontabs/* >/dev/null 2>&1 || :
			fi
		) || :
	else
		echo_date "同步开机自启、定时任务与规则计数..."
		host_sync_autostart
		host_write_numbers
		(
			. /koolshare/scripts/ss_cron.sh
			read_cron_settings >/dev/null 2>&1 || exit 0
			write_cron_job >/dev/null 2>&1 || :
			set_ss_reboot_job >/dev/null 2>&1 || :
		) || :
	fi
}

host_write_numbers() {
	local tsv d1 d2 d3 c_gfw c_cn c_cnip c_cnl
	type nvram >/dev/null 2>&1 && [ -f /koolshare/ss/rules_ng2/meta/rule_counts.json ] || return 0
	tsv=$(jq -r '
		def t($v): if $v == null then "" else ($v|tostring) end;
		t(.date) as $d | [$d,$d,$d,t(.site.gfw.total),t(.ip.cn.ipv4),t(.ip.cn.ipv4_ips),t(.site.cn.total)] | join("\u001f")
	' /koolshare/ss/rules_ng2/meta/rule_counts.json 2>/dev/null) || return 0
	IFS="$(printf '\037')" read -r d1 d2 d3 c_gfw c_cn c_cnip c_cnl <<-EOF
	$tsv
	EOF
	[ -n "$d1" ] || return 0
	nvram set update_gfwlist="$d1" >/dev/null 2>&1 || :
	nvram set update_chnlist="$d2" >/dev/null 2>&1 || :
	nvram set update_chnroute="$d3" >/dev/null 2>&1 || :
	nvram set gfwlist_numbers="$c_gfw" >/dev/null 2>&1 || :
	nvram set chnroute_numbers="$c_cn" >/dev/null 2>&1 || :
	nvram set chnroute_ips="$c_cnip" >/dev/null 2>&1 || :
	nvram set chnlist_numbers="$c_cnl" >/dev/null 2>&1 || :
}

host_valid_ip46() {
	case "$1" in
	*.*)
		printf '%s\n' "$1" | awk -F. 'NR!=1 || NF!=4 {exit 1}
			{for(i=1;i<=4;i++) if($i!~/^[0-9]+$/ || length($i)>3 || $i+0>255) exit 1}' && return 0 ;;
	*:*)
		printf '%s\n' "$1" | grep -Eq '^[0-9a-fA-F:]+$' && return 1 ;;
	esac
	return 2
}

host_ip_is_chn() {
	local ip="$1" slot="" setname="" cn_file=""
	host_valid_ip46 "$ip"
	case $? in
	0)
		if [ -s /tmp/fancyss-host/active ]; then
			read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
			if [ -n "$slot" ] && [ -s "/tmp/fancyss-host/$slot/dual/dual.json" ]; then
				setname=$(jq -r '.v4.sets.chnroute // empty' "/tmp/fancyss-host/$slot/dual/dual.json" 2>/dev/null || true)
			fi
		fi
		if [ -n "$setname" ] && ipset test "$setname" "$ip" >/dev/null 2>&1; then
			return 0
		elif [ -n "$setname" ]; then
			return 1
		fi
		if ipset list -t chnroute >/dev/null 2>&1; then
			ipset test chnroute "$ip" >/dev/null 2>&1
			return $?
		fi
		if [ -x /koolshare/bin/geotool ] && [ -f /koolshare/ss/rules_ng2/dat/geoip.dat ]; then
			cn_file="${txn_work:-/tmp}/cn4_check.$$"
			if /koolshare/bin/geotool geoip-export -i /koolshare/ss/rules_ng2/dat/geoip.dat -c cn --ipv4 -o "$cn_file" >/dev/null 2>&1; then
				awk -F'[./]' -v ip="$ip" '
					BEGIN { split(ip, A, "."); target = ((A[1]*256+A[2])*256+A[3])*256+A[4] }
					NF==5 {
						net = (($1*256+$2)*256+$3)*256+$4
						bits = 32 - $5
						span = (bits >= 32) ? 4294967296 : (2 ^ bits)
						if (target >= net && target < net + span) { found=1; exit }
					}
					END { exit !found }
				' "$cn_file"
				local rc=$?
				rm -f "$cn_file"
				return "$rc"
			fi
			rm -f "$cn_file"
		fi
		return 1 ;;
	1)
		if [ -s /tmp/fancyss-host/active ]; then
			read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
			if [ -n "$slot" ] && [ -s "/tmp/fancyss-host/$slot/dual/dual.json" ]; then
				setname=$(jq -r '.v6.sets.chnroute // empty' "/tmp/fancyss-host/$slot/dual/dual.json" 2>/dev/null || true)
			fi
		fi
		[ -n "$setname" ] && ipset test "$setname" "$ip" >/dev/null 2>&1 && return 0
		return 1 ;;
	*) return 1 ;;
	esac
}

host_race_chn_ip() {
	local family="$1" race_dir="${txn_work:-/tmp}/fss_chn_ip.$$" pids="" idx=0 url _w=0 _f _p _cpid _alive _raw _ip
	shift
	REMOTE_IP_OUT=""; REMOTE_IP_OUT_SRC=""
	rm -rf "$race_dir" >/dev/null 2>&1
	mkdir -p "$race_dir" >/dev/null 2>&1 || return 1
	for url in "$@"; do
		idx=$((idx + 1))
		(
			exec >/dev/null 2>&1
			fss_wan_curl "$family" -sk --connect-timeout 2 --max-time 3 "$url" >"$race_dir/$idx.out" 2>/dev/null &
			_cpid=$!
			printf '%s\n' "$_cpid" >"$race_dir/$idx.pid"
			wait "$_cpid" 2>/dev/null || exit 1
			_raw=$(tr -d '\r\n \t' <"$race_dir/$idx.out" 2>/dev/null)
			fss_wan_ipv4 "$_raw" || exit 1
			printf '%s|%s\n' "$url" "$_raw" >"$race_dir/$idx.tmp"
			mv -f "$race_dir/$idx.tmp" "$race_dir/$idx.ok"
		) 8>&- 9>&- &
		pids="$pids $!"
	done
	while [ "$_w" -lt 60 ]; do
		for _f in "$race_dir"/*.ok; do
			if [ -s "$_f" ]; then
				IFS='|' read -r REMOTE_IP_OUT_SRC REMOTE_IP_OUT <"$_f"
				break 2
			fi
		done
		_alive=0
		for _p in $pids; do
			kill -0 "$_p" 2>/dev/null && { _alive=1; break; }
		done
		if [ "$_alive" = 0 ]; then
			for _f in "$race_dir"/*.ok; do
				[ -s "$_f" ] && { IFS='|' read -r REMOTE_IP_OUT_SRC REMOTE_IP_OUT <"$_f"; break; }
			done
			break
		fi
		usleep 50000 2>/dev/null || sleep 1
		_w=$((_w + 1))
	done
	for _f in "$race_dir"/*.pid; do
		[ -s "$_f" ] && { read -r _cpid <"$_f"; [ -n "$_cpid" ] && kill "$_cpid" >/dev/null 2>&1 || :; }
	done
	for _p in $pids; do kill "$_p" >/dev/null 2>&1 || :; done
	for _p in $pids; do wait "$_p" >/dev/null 2>&1 || :; done
	rm -rf "$race_dir" >/dev/null 2>&1
	[ -n "$REMOTE_IP_OUT" ]
}

host_check_internet() {
	local nonet result v6_ready=0
	nonet=$(dbus get ss_basic_nonetcheck 2>/dev/null)
	[ "$nonet" != 1 ] || return 0
	echo_date "准备工作：检测基础网络连通性..."
	if result=$(fss_wan_probe 4); then
		echo_date "✅ IPv4 连通性检测通过：$result"
	else
		echo_date "⚠️ 活动 WAN${FSS_WAN_UNIT:-0} 的 IPv4 ICMP 和 HTTP 探测均未通过，请检查路由器外网连接！"
		return 1
	fi
	if [ "$(nvram get ipv6_service 2>/dev/null)" != disabled ] && [ -n "${FSS_WAN6_IF:-}" ] &&
		ip -6 addr show dev "$FSS_WAN6_IF" scope global 2>/dev/null | awk '$1=="inet6" && $0 !~ /tentative|dadfailed/ {found=1} END{exit !found}'; then
		v6_ready=1
	fi
	if [ "$v6_ready" = 1 ]; then
		if result=$(fss_wan_probe 6); then
			echo_date "✅ IPv6 连通性检测通过：$result"
		fi
	fi
	return 0
}

host_check_chn_ip() {
	local nochn state ROUTER_IP_WAN REMOTE_IP_OUT="" REMOTE_IP_OUT_SRC="" is_chn=0 mode
	nochn=$(dbus get ss_basic_nochnipcheck 2>/dev/null)
	[ "$nochn" != 1 ] || return 0
	echo_date "准备工作：检查公网出口与WAN口地址..."
	echo_date "检测[公网出口IPV4地址]和[路由器WAN口IPV4地址]..."
	state=$(nvram get "wan${FSS_WAN_UNIT:-0}_realip_state" 2>/dev/null)
	REMOTE_IP_OUT=$(nvram get "wan${FSS_WAN_UNIT:-0}_realip_ip" 2>/dev/null)
	if { [ -n "$state" ] && [ "$state" != 2 ]; } || ! fss_wan_ipv4 "$REMOTE_IP_OUT"; then
		REMOTE_IP_OUT=""
	else
		REMOTE_IP_OUT_SRC="nvram: wan${FSS_WAN_UNIT:-0}_realip_ip"
	fi
	if [ -z "$REMOTE_IP_OUT" ]; then
		echo_date "↪ 本地未获取到公网出口IPV4，并发在线检测中..."
		host_race_chn_ip 4 \
			"https://cdid.c-ctrip.com/model-poc2/h" \
			"https://ip.3322.net" \
			"https://myip.ipip.net/s" \
			"https://ip.clang.cn" \
			"http://whatismyip.akamai.com" || :
	fi
	ROUTER_IP_WAN="${FSS_WAN_ADDR:-}"
	if [ -z "$REMOTE_IP_OUT" ]; then
		echo_date "⚠️ 暂未检测到本机国内公网出口IPV4地址（WAN口地址：${ROUTER_IP_WAN:-未知}），不影响插件继续启动..."
		return 0
	fi
	if host_ip_is_chn "$REMOTE_IP_OUT"; then
		is_chn=1
		echo_date "公网出口IPV4地址：${REMOTE_IP_OUT}，属地：大陆，来源：${REMOTE_IP_OUT_SRC}"
	else
		echo_date "公网出口IPV4地址：${REMOTE_IP_OUT}，属地：海外，来源：${REMOTE_IP_OUT_SRC}"
	fi
	mode=$(dbus get ss_basic_mode 2>/dev/null)
	if [ -n "$ROUTER_IP_WAN" ] && [ "$ROUTER_IP_WAN" = "$REMOTE_IP_OUT" ]; then
		if [ "$is_chn" = 1 ]; then
			echo_date "路由WAN IPV4地址：${ROUTER_IP_WAN}，和公网出口地址相同，为大陆公网IPV4地址！"
		else
			echo_date "路由WAN IPV4地址：${ROUTER_IP_WAN}，和公网出口地址相同，为海外公网IPV4地址！"
			[ "$mode" = 6 ] || echo_date "提示：若身处海外建议使用回国模式；若在大陆可将该IP加入黑白名单。"
		fi
	elif [ -n "$ROUTER_IP_WAN" ]; then
		echo_date "路由WAN IPV4地址：${ROUTER_IP_WAN}，和公网出口地址不同，为私网（局域网）IPV4地址"
	fi
}

host_check_frn_ip() {
	local nofrn ipv6 _ip_flag="-4" _curl_bin="/koolshare/bin/curl-fancyss"
	local race_dir="${txn_work:-/tmp}/fss_frn_ip.$$" pids="" idx=0 url _w=0 _f _p _cpid _alive _raw
	local REMOTE_IP_FRN="" REMOTE_IP_FRN_SRC="" _rc=2
	[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] && type nvram >/dev/null 2>&1 || return 0
	nofrn=$(dbus get ss_basic_nofrnipcheck 2>/dev/null)
	[ "$nofrn" != 1 ] || return 0
	echo_date "---------------------------------------------------------"
	echo_date "所有服务和规则加载完毕，运行一些检测..."
	echo_date "开始代理出口ip检测..."
	echo_date "检测方式1：socks5"
	[ -x "$_curl_bin" ] || _curl_bin="curl"
	ipv6=$(dbus get ss_basic_proxy_ipv6 2>/dev/null)
	[ "$ipv6" != 1 ] || _ip_flag=""
	rm -rf "$race_dir" >/dev/null 2>&1
	mkdir -p "$race_dir" >/dev/null 2>&1 || return 0
	for url in "http://ip.sb" "https://icanhazip.com/" "https://ipecho.net/plain"; do
		idx=$((idx + 1))
		(
			exec >/dev/null 2>&1
			env -i PATH="$PATH" "$_curl_bin" $_ip_flag -s -x socks5h://127.0.0.1:23456 --noproxy '' -m 4 "$url" >"$race_dir/$idx.out" 2>/dev/null &
			_cpid=$!
			printf '%s\n' "$_cpid" >"$race_dir/$idx.pid"
			wait "$_cpid" 2>/dev/null || exit 1
			_raw=$(tr -d '\r\n \t' <"$race_dir/$idx.out" 2>/dev/null)
			host_valid_ip46 "$_raw"
			[ $? -le 1 ] || exit 1
			printf '%s|%s\n' "$url" "$_raw" >"$race_dir/$idx.tmp"
			mv -f "$race_dir/$idx.tmp" "$race_dir/$idx.ok"
		) 8>&- 9>&- &
		pids="$pids $!"
	done
	while [ "$_w" -lt 90 ]; do
		for _f in "$race_dir"/*.ok; do
			if [ -s "$_f" ]; then
				IFS='|' read -r REMOTE_IP_FRN_SRC REMOTE_IP_FRN <"$_f"
				break 2
			fi
		done
		_alive=0
		for _p in $pids; do
			kill -0 "$_p" 2>/dev/null && { _alive=1; break; }
		done
		if [ "$_alive" = 0 ]; then
			for _f in "$race_dir"/*.ok; do
				[ -s "$_f" ] && { IFS='|' read -r REMOTE_IP_FRN_SRC REMOTE_IP_FRN <"$_f"; break; }
			done
			break
		fi
		usleep 50000 2>/dev/null || sleep 1
		_w=$((_w + 1))
	done
	for _f in "$race_dir"/*.pid; do
		[ -s "$_f" ] && { read -r _cpid <"$_f"; [ -n "$_cpid" ] && kill "$_cpid" >/dev/null 2>&1 || :; }
	done
	for _p in $pids; do kill "$_p" >/dev/null 2>&1 || :; done
	for _p in $pids; do wait "$_p" >/dev/null 2>&1 || :; done
	rm -rf "$race_dir" >/dev/null 2>&1
	if [ -n "$REMOTE_IP_FRN" ]; then
		host_valid_ip46 "$REMOTE_IP_FRN"; _rc=$?
		if [ "$_rc" = 0 ]; then
			if host_ip_is_chn "$REMOTE_IP_FRN"; then
				echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，属地：大陆，来源：${REMOTE_IP_FRN_SRC}"
			else
				echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，属地：海外，来源：${REMOTE_IP_FRN_SRC}"
			fi
		else
			echo_date "代理服务器出口地址：${REMOTE_IP_FRN}，来源：${REMOTE_IP_FRN_SRC}"
		fi
	else
		echo_date "代理服务器出口地址检测失败！可能是节点延迟较高或探测接口超时，插件将继续运行。"
	fi
}

host_load_modules() {
	local os="" mod="" loaded=""
	type nvram >/dev/null 2>&1 && type lsmod >/dev/null 2>&1 || return 0
	if [ -r /proc/modules ]; then
		loaded=$(cat /proc/modules 2>/dev/null || true)
	else
		loaded=$(lsmod 2>/dev/null || true)
	fi
	os=$(uname -r 2>/dev/null || true)
	for mod in xt_set xt_TPROXY xt_socket xt_comment; do
		printf '%s\n' "$loaded" | grep -Eq "^${mod}[[:space:]]" && continue
		if [ -f "/lib/modules/${os}/kernel/net/netfilter/${mod}.ko" ]; then
			if type modprobe >/dev/null 2>&1 && { modprobe "$mod" >/dev/null 2>&1 || modprobe "${mod}.ko" >/dev/null 2>&1; }; then
				continue
			fi
			insmod "/lib/modules/${os}/kernel/net/netfilter/${mod}.ko" >/dev/null 2>&1 || :
		fi
	done
}

host_check_time() {
	local notime="" now_ts="" srv_date="" srv_ts="" diff=""
	notime=$(dbus get ss_basic_notimecheck 2>/dev/null)
	[ "$notime" != 1 ] || return 0
	now_ts=$(date +%s 2>/dev/null || echo 0)
	if [ "${now_ts:-0}" -lt 1700000000 ] 2>/dev/null; then
		echo_date "⚠️ 检测到路由器系统时间异常（尚未 NTP 同步），可能影响 TLS/VMess 握手，请检查 NTP 设置。"
		return 0
	fi
	srv_date=$(curl -skI --connect-timeout 2 --max-time 3 http://www.baidu.com 2>/dev/null | awk -F': ' 'tolower($1)=="date"{gsub(/\r/,"",$2);print $2;exit}')
	[ -n "$srv_date" ] || return 0
	srv_ts=$(date -u -D '%a, %d %b %Y %H:%M:%S' -d "$srv_date" +%s 2>/dev/null || true)
	case "$srv_ts" in ''|*[!0-9]*) return 0 ;; esac
	diff=$((srv_ts - now_ts))
	[ "$diff" -ge 0 ] || diff=$((-diff))
	if [ "$diff" -gt 60 ]; then
		echo_date "⚠️ 检测到路由器系统时间与网络时间相差 ${diff} 秒（>60s），可能影响 VMess/TLS 连接，请校准系统时间！"
	fi
}

host_prepare_system() {
	local cand_file="${1:-}" sw_mode="" _nv_dirty=0 _nv_k="" main_id="" main_name="" main_key="" main_extra="" is_vnode=0 last_name="" last_idx="" cur_hash="" is_restart=0
	local _ledger_dir="${ledger:-/koolshare/configs/fancyss/shunt-ledger}" _vnode_tsv="" _vgid="" _vidx="" _vname="" _vstrat="" _vcnt=""
	[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] && type nvram >/dev/null 2>&1 || return 0
	[ ! -s /tmp/fancyss-host/active ] || is_restart=1
	echo_date "🛠️ 一些准备工作，请稍后..."
	host_load_modules
	host_check_time
	! type set_skin >/dev/null 2>&1 || set_skin >/dev/null 2>&1 || :
	sw_mode=$(nvram get sw_mode 2>/dev/null || true)
	if [ -n "$sw_mode" ] && [ "$sw_mode" != 1 ]; then
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		echo_date "+ 无法启用插件：当前路由器工作在非无线路由器模式（sw_mode=${sw_mode}） +"
		echo_date "+ 请前往【系统管理】-【系统设置】切换为无线路由器模式后重试！ +"
		echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
		host_record_fail "系统模式检查" "当前路由器工作在非无线路由器模式（sw_mode=${sw_mode}）" "" quiet
		return 2
	fi
	if [ -n "$sw_mode" ] && [ -z "$(nvram get extendno 2>/dev/null | grep koolshare)" ]; then
		if [ "$(nvram get jffs2_scripts 2>/dev/null)" != 1 ]; then
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			echo_date "+ 发现未开启 Enable JFFS custom scripts and configs 选项！ +"
			echo_date "+ 请前往【系统管理】-【系统设置】开启并重启路由器后重试！ +"
			echo_date "+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++"
			host_record_fail "系统配置检查" "未开启 Enable JFFS custom scripts and configs 选项" "" quiet
			return 2
		fi
	fi
	ulimit -n 16384 2>/dev/null || :
	echo 1 >/proc/sys/vm/overcommit_memory 2>/dev/null || :
	if [ -z "$(pidof jitterentropy-rngd 2>/dev/null)" ] && [ -z "$(pidof haveged 2>/dev/null)" ] && [ -x /koolshare/bin/haveged ]; then
		echo_date "启动haveged，为系统提供更多的可用熵！"
		/koolshare/bin/haveged -w 1024 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 || :
	fi
	for _nv_k in dhcp_dns1_x dhcp_dns2_x; do
		if [ -n "$(nvram get "$_nv_k" 2>/dev/null)" ]; then
			nvram unset "$_nv_k" >/dev/null 2>&1 && _nv_dirty=1 || :
		fi
	done
	for _nv_k in dns_fwd_local dns_norebind dnssec_enable dnspriv_enable; do
		if [ "$(nvram get "$_nv_k" 2>/dev/null)" = 1 ]; then
			nvram set "$_nv_k=0" >/dev/null 2>&1 && _nv_dirty=1 || :
		fi
	done
	[ "$_nv_dirty" != 1 ] || nvram commit >/dev/null 2>&1 || :
	if [ -f /koolshare/scripts/ss_wan.sh ]; then
		. /koolshare/scripts/ss_wan.sh
		fss_wan_refresh
		host_check_internet || return 3
		host_check_chn_ip || :
	fi
	local _src_json=""
	if [ -n "$cand_file" ] && [ -r "$cand_file" ]; then
		_src_json="$cand_file"
	elif [ -r "$_ledger_dir/archive.json" ]; then
		_src_json="$_ledger_dir/archive.json"
	fi
	if [ -n "$_src_json" ]; then
		_vnode_tsv=$(jq -r '
			(.snapshot.profiles // .data.appliedProfiles // .data.profiles // .appliedProfiles // .profiles // {}) as $p |
			if ($p.main_target.kind // "") == "group" then
				($p.main_target.group_id // "") as $gid |
				($p.node_groups // []) as $gs |
				([range(0; ($gs | length)) | select($gs[.].id == $gid)][0]) as $pos |
				if $pos != null then
					($gs[$pos]) as $g |
					(($g.strategy // "least_load") |
						if . == "least_load" then "综合优选"
						elif . == "failover" then "自动容灾"
						elif . == "least_ping" then "最低延迟"
						elif . == "round_robin" then "负载均衡"
						elif . == "manual" then "手动选择"
						else . end) as $st |
					[$gid, (($pos + 1) | tostring), ($g.name // $gid), $st, (($g.members // []) | length | tostring)] | @tsv
				else empty end
			else empty end
		' "$_src_json" 2>/dev/null || true)
	fi
	if [ -n "$_vnode_tsv" ]; then
		IFS="$(printf '\t')" read -r _vgid _vidx _vname _vstrat _vcnt <<-EOF
		$_vnode_tsv
		EOF
		is_vnode=1
		main_key="group:${_vgid}"
		main_name="V${_vidx} · ${_vname}"
		main_extra="（${_vstrat}，${_vcnt} 节点）"
	else
		main_id=$(dbus get fss_node_current 2>/dev/null)
		[ -n "$main_id" ] || main_id=$(dbus get ssconf_basic_node 2>/dev/null)
		if [ -n "$main_id" ] && [ -x /koolshare/bin/node-tool ]; then
			main_name=$(/koolshare/bin/node-tool node2json --ids "$main_id" --format json 2>/dev/null | jq -r '.[0].name // empty' 2>/dev/null | tr -d '\r')
		fi
		[ -n "$main_name" ] || main_name="节点#${main_id:-未知}"
		main_key="$main_id"
	fi
	if [ -f /tmp/upload/fancyss_node_name.txt ]; then
		last_name=$(sed -n '1p' /tmp/upload/fancyss_node_name.txt 2>/dev/null | base64 -d 2>/dev/null | tr -d '\r')
		last_idx=$(sed -n '4p' /tmp/upload/fancyss_node_name.txt 2>/dev/null)
	fi
	local _record_name="$main_name" _kind_lbl="节点"
	if [ "$is_vnode" = 1 ]; then
		_record_name="虚拟节点 ${main_name}"
		_kind_lbl="虚拟节点"
	fi
	if [ -n "$last_idx" ] && [ "$last_idx" = "$main_key" ]; then
		if [ "$is_restart" = 1 ]; then
			echo_date "🟠重启${_kind_lbl}：【${main_name}】${main_extra}"
		else
			echo_date "🟠继续使用${_kind_lbl}：【${main_name}】${main_extra}"
		fi
	elif [ -n "$last_name" ]; then
		echo_date "🟠切换节点：【${last_name}】 ---→ 【${_record_name}】${main_extra}"
	else
		echo_date "🟠启用${_kind_lbl}：【${main_name}】${main_extra}"
	fi
	if [ -d /tmp/upload ]; then
		cur_hash=$(printf '%s' "$_record_name" | md5sum | awk '{print $1}')
		{
			printf '%s' "$_record_name" | base64 | tr -d '\n'; printf '\n'
			printf '%s\n\n%s\n' "$cur_hash" "$main_key"
		} >/tmp/upload/fancyss_node_name.txt 2>/dev/null || :
	fi
	return 0
}

host_failover_action() {
	local prev="${1:-}" target="${2:-}" strategy="${3:-}"
	[ -f /koolshare/scripts/ss_failover.sh ] || return 1
	[ -f /koolshare/scripts/ss_node_common.sh ] && . /koolshare/scripts/ss_node_common.sh || return 1
	. /koolshare/scripts/ss_failover.sh || return 1
	local ss_basic_mode
	ss_basic_mode=$(dbus get ss_basic_mode 2>/dev/null)
	if [ -n "$(dbus get ss_failover_pending 2>/dev/null)" ]; then
		failover_commit_pending recovery || return 1
		host_save_sig
		return 0
	fi
	if failover_switch "$prev" "$target" "$strategy"; then
		host_save_sig
		host_start_aux 0
		return 0
	fi
	return 1
}

host_dns_cache_reload() {
	local kind="$1" op="${2:-apply}" target="${3:-}" rc=0
	if [ "$(dbus get ss_basic_enable 2>/dev/null)" != 1 ] || [ ! -s /tmp/fancyss-host/active ]; then
		if [ "$op" = flush ]; then
			rm -f /tmp/fancyss-host/chinadns_cache.db* /tmp/fancyss-host/chinadns_verdict_cache.db* \
				/tmp/fancyss-host/smartdns_*.cache* /tmp/smartdns_audit.txt /tmp/smartdns_snapshot.cache 2>/dev/null || :
		fi
		if [ "$kind" = smartdns ]; then echo "SMARTDNS_SAVED_IDLE"; else echo "CHINADNS_SAVED_IDLE"; fi
		return 0
	fi
	( FSS_HOST_VERBOSE_LOG=0; host_engine dns-cache "$ingress" "$kind" "$op" "$target" )
	rc=$?
	if [ "$rc" = 0 ] && [ "$op" = apply ]; then
		host_save_dns_sig
	fi
	return "$rc"
}

host_router_proxy_reload() {
	local active_slot="" rc=0
	if [ "$(dbus get ss_basic_enable 2>/dev/null)" != 1 ] || [ ! -s /tmp/fancyss-host/active ]; then
		echo "ROUTER_PROXY_SAVED_IDLE"
		return 0
	fi
	read -r active_slot </tmp/fancyss-host/active 2>/dev/null || active_slot=""
	if [ -z "$active_slot" ] || [ ! -s "/tmp/fancyss-host/$active_slot/dual/dual.json" ] ||
		! jq -e '.v4.routerProxy == true' "/tmp/fancyss-host/$active_slot/dual/dual.json" >/dev/null 2>&1; then
		echo "ROUTER_PROXY_SAVED_IDLE"
		return 0
	fi
	( FSS_HOST_VERBOSE_LOG=0; host_engine dns-reload "$ingress" )
	rc=$?
	if [ "$rc" = 0 ]; then
		host_save_dns_sig
		echo "ROUTER_PROXY_RELOADED"
		return 0
	fi
	return "$rc"
}

host_attached() {
	[ -s "$ledger/state.json" ] && [ -s "$ledger/ingress" ] && [ ! -L "$ledger/ingress" ] &&
		read -r ingress <"$ledger/ingress" && printf '%s\n' "$ingress" | grep -Eq '^br[0-9]{1,4}$'
}

txn_host_dirty() {
	[ -e /tmp/fancyss-host/change ] || [ -e /tmp/fancyss-host/helpers.pending ]
}
txn_host_verify() {
	if [ "${2:-full}" = local ] && [ "${FSS_VERIFY_FULL_PROBE:-0}" != 1 ] && [ -s "$txn_work/live.verified" ]; then
		local _lv_id="" _lv_key=""
		read -r _lv_id _lv_key <"$txn_work/live.verified" 2>/dev/null || :
		rm -f "$txn_work/live.verified" 2>/dev/null || :
		if [ -n "$_lv_id" ] && [ "$_lv_id" = "${txn_id:-}" ] &&
			{ [ -z "${FSS_VERIFY_KEY:-}" ] || [ "$_lv_key" = "$FSS_VERIFY_KEY" ]; }; then
			return 0
		fi
	fi
	host_engine verify "$ingress" "$1" "${2:-full}"
}
host_sync_applied_rev() (
	local txn_dir="$ledger" txn_tool="$profile_tool" ingress="" tmp_sync=""
	host_attached && [ -s /tmp/fancyss-host/active ] && [ ! -f /tmp/fancyss-host/change/prepared ] || exit 0
	tmp_sync=$(fss_private_dir /tmp/fss-owner) || exit 1
	trap 'case "$tmp_sync" in /tmp/fss-owner.*) rm -rf "$tmp_sync" ;; esac' EXIT
	txn_action load applied >"$tmp_sync/applied" || exit 1
	host_engine sync-rev "$ingress" "$tmp_sync/applied"
)
txn_host_restore() {
	local pending rid_undo="" rc=0 FSS_OLD_KEY="" FSS_CANDIDATE_KEY="" FSS_VERIFY_KEY=""
	if [ -s "$txn_dir/txn.json" ];then
		pending=$(txn_read pending) || return 1
	else
		pending='{}'
	fi
	txn_action load applied >"$txn_work/restore" || return 1
	if [ -f /tmp/fancyss-host/active ] && [ -d /tmp/fancyss-host/change ]; then
		rid_undo="${txn_id:-}"
		[ -n "$rid_undo" ] || rid_undo=$(cat /tmp/fancyss-host/change/request.id 2>/dev/null || true)
		if [ -n "$rid_undo" ] && { [ ! -s "$txn_dir/txn.json" ] || printf '%s' "$pending" | jq -e '.pending!=null and .pending.tier < 4 and (.committed|not)' >/dev/null; }; then
			host_engine undo "$ingress" "$txn_work/restore" "$rid_undo" || rc=$?
			if [ "$rc" -ge 128 ]; then
				return "$rc"
			fi
			if [ "$rc" = 0 ]; then
				if host_engine verify "$ingress" "$txn_work/restore" local >/dev/null 2>&1; then
					return 0
				fi
				if host_engine sync-rev "$ingress" "$txn_work/restore" >/dev/null 2>&1 &&
					host_engine verify "$ingress" "$txn_work/restore" local >/dev/null 2>&1; then
					return 0
				fi
			fi
			host_engine abort "$ingress" - "$rid_undo" || return 1
		fi
	fi
	local restore_key=""
	restore_key=$(txn_read state 2>/dev/null | jq -r '.applied.key // ""' 2>/dev/null || true)
	FSS_CANDIDATE_KEY="$restore_key" host_engine replace "$ingress" "$txn_work/restore"
}
txn_host_finish() {
	local rid_fin="${txn_id:-}"
	[ -n "$rid_fin" ] || rid_fin=$(cat /tmp/fancyss-host/change/request.id 2>/dev/null || true)
	{ [ ! -d /tmp/fancyss-host/change ] && [ ! -d /tmp/fancyss-host/finished ]; } || host_engine finish "$ingress" - "$rid_fin"
}
txn_catalog_launch() {
	local candidate="$1" tool="${txn_tool:-/koolshare/bin/node-tool}" health=0 have_plan=0
	local FSS_OLD_KEY="" FSS_CANDIDATE_KEY="" FSS_VERIFY_KEY=""
	catalog_hot=0
	catalog_tier=4
	catalog_verify_mode=full
	catalog_was_stopped=0
	[ -s /tmp/fancyss-host/active ] || [ -e /tmp/fancyss-host/change ] || catalog_was_stopped=1
	if [ "${FSS_FORCE_RESTART:-0}" != 1 ] && [ "${host_force_restart:-0}" != 1 ] && [ -s /tmp/fancyss-host/active ] && [ ! -d /tmp/fancyss-host/change ]; then
		if [ "${catalog_precomputed:-0}" = 1 ] && [ -s "$txn_work/host.plan" ] && [ -s "$txn_work/old.options" ] && [ -s "$txn_work/next.options" ]; then
			host_engine check "$ingress" "$candidate" || health=$?
			[ "$health" = 0 ] && have_plan=1
		elif { { [ -s "$txn_work/settings.prior" ] && mv "$txn_work/settings.prior" "$txn_work/old"; } || txn_action load applied >"$txn_work/old"; }; then
			host_engine check "$ingress" "$txn_work/old" || health=$?
			if [ "$health" = 0 ] &&
				jq -cen --slurpfile a "$txn_work/old" --slurpfile b "$candidate" \
					'{baseRev:$b[0].snapshot.profiles.rev,running:$a[0].snapshot,candidate:$b[0].snapshot}' |
					"$tool" shunt-preview --stdin >"$txn_work/host.plan" &&
				jq -ce .options "$txn_work/old" >"$txn_work/old.options" &&
				jq -ce .options "$candidate" >"$txn_work/next.options"; then
				have_plan=1
			fi
		fi
		if [ "$have_plan" = 1 ] &&
			printf '{"healthy":true,"api":true}\n' >"$txn_work/host.facts" &&
			tier_plan "$txn_work/host.plan" "$txn_work/old.options" "$txn_work/next.options" "$txn_work/host.facts" >"$txn_work/confirmed.host"; then
			catalog_tier=$(jq -r .tier "$txn_work/confirmed.host")
			case "$catalog_tier" in
			0|1|2|3)
				local inplace_rc=0
				! type apply_progress >/dev/null 2>&1 || apply_progress shunt "正在准备 Xray 热重载" || :
				txn_id="cat-${catalog_ticket:-$(tier_clock)}"
				FSS_OLD_KEY="${catalog_old_key:-}" FSS_CANDIDATE_KEY="${catalog_candidate_key:-}" \
					host_engine inplace "$ingress" "$candidate" "$txn_id" "$txn_dir" || inplace_rc=$?
				if [ "$inplace_rc" = 0 ]; then
					catalog_hot=1
					case "$catalog_tier" in
					0|1|2) catalog_verify_mode=local ;;
					3) catalog_verify_mode=dns ;;
					esac
					! type apply_progress >/dev/null 2>&1 || apply_progress shunt "正在核验运行状态" || :
					return 0
				fi
				[ -s "$txn_work/old" ] || txn_action load applied >"$txn_work/old" || :
				host_engine undo "$ingress" "$txn_work/old" "$txn_id" || :
				host_engine finish "$ingress" - "$txn_id" || :
				if [ "$inplace_rc" = 2 ]; then
					# Preflight requested cold apply before any live mutation; fall through to Tier 4 restart.
					catalog_tier=4
					catalog_verify_mode=full
				else
					! type apply_progress >/dev/null 2>&1 || apply_progress restored "热重载未通过核验，已保留原运行配置" || :
					return 1
				fi ;;
			esac
		fi
	fi
	! type apply_progress >/dev/null 2>&1 || apply_progress full "正在重建代理与运行环境" || :
	if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ]; then
		if [ -s /tmp/fancyss-host/active ]; then
			host_banner restart
			host_pre_stop_hooks
			host_stop_aux 1
		else
			host_banner start
		fi
		host_banner_shown=1
		local _cat_prep_rc=0
		host_prepare_system "$candidate" || _cat_prep_rc=$?
		if [ "$_cat_prep_rc" != 0 ]; then
			printf '%s\n' "$_cat_prep_rc" >/tmp/fancyss-host/.prep_rc 2>/dev/null || :
			return 1
		fi
	else
		host_load_modules
	fi
	FSS_CANDIDATE_KEY="${catalog_candidate_key:-}" host_engine replace "$ingress" "$candidate"
}

host_run_plan() {
	local tier="${1:-4}" phase
	host_load_modules
	if [ "$tier" = 4 ]; then
		phase=$(tier_clock)
		if [ "${host_apply_log:-0}" = 1 ]; then
			(
				FSS_HOST_VERBOSE_LOG=1
				export FSS_HOST_VERBOSE_LOG
				if [ "${FSS_APPLY_LOG_SEEDED:-0}" = 1 ]; then
					FSS_BANNER_EMITTED=1
					export FSS_BANNER_EMITTED
					host_emit_env_summary
					echo_date "⚙️ 校验通过，正在重建代理核心、防火墙与分流规则..."
				else
					host_banner restart
				fi
				host_engine replace "$ingress" "$PWD/next"
			) >>/tmp/upload/ss_log.txt 2>&1 && txn_mark restart || return 1
		else
			host_engine replace "$ingress" "$PWD/next" && txn_mark restart || return 1
		fi
		printf 'restart %s\n' "$(( $(tier_clock)-phase ))" >execution
	else
		host_engine inplace "$ingress" "$PWD/next" "$txn_id" "$txn_dir"
	fi
}

# The authenticated editor already holds both service locks. Resolve an
# interrupted transaction before archive-load, without re-entering host_service
# or mixing the recovery receipt with the current job's result.
host_recover_locked() (
	local txn_dir="$ledger" txn_tool="$profile_tool" txn_id="" txn_work ingress
	host_attached && [ "$(dbus get ss_basic_enable)" = 1 ] || exit 1
	if [ "${FSS_APPLY_LOG_SEEDED:-0}" = 1 ] && [ -d /tmp/upload ]; then
		(
			[ -r /koolshare/scripts/ss_log.sh ] && . /koolshare/scripts/ss_log.sh || echo_date() { printf '【%s】: %s\n' "$(date '+%Y%m%d %H:%M:%S')" "$*"; }
			echo_date "🔍 正在核验当前运行状态与变更计划..."
		) >>/tmp/upload/ss_log.txt 2>/dev/null || :
	fi
	txn_work=$(fss_private_dir /tmp/fss-owner) || exit 1
	cleanup_host=$txn_work
	trap 'case "$cleanup_host" in /tmp/fss-owner.*) rm -rf "$cleanup_host" ;; esac' EXIT
	cd "$txn_work" && txn_recover || exit 1
	[ "$(dbus get ss_basic_status)" = 1 ] || dbus set ss_basic_status=1
)

# One firmware job owns the transaction until it has a verified receipt.
# A browser disconnect cannot cancel it and no long-lived job FIFO is needed.
host_apply() (
	local txn_dir="$ledger" txn_tool="$profile_tool" txn_work="$PWD" txn_id="$rid" ingress rc=0 start
	local apply_tier verify_mode old_key="" cand_key="" was_inactive=0
	local FSS_OLD_KEY="" FSS_CANDIDATE_KEY="" FSS_VERIFY_KEY=""
	start=$(awk '{printf "%.0f",$1*1000}' /proc/uptime)
	host_attached && [ "$(dbus get ss_basic_enable)" = 1 ] || exit 1
	if [ -f /tmp/fancyss-host/suspended ] || [ ! -s /tmp/fancyss-host/active ]; then
		was_inactive=1
		host_stop_resume_watcher
	fi
	IFS="$(printf '\t')" read -r old_key cand_key <<-EOF
	$(txn_read state | jq -r '[(.applied.key // ""), (.saved.key // "")] | @tsv')
	EOF
	if [ "${FSS_APPLY_LOG_SEEDED:-0}" = 1 ] && [ -d /tmp/upload ]; then
		(
			[ -r /koolshare/scripts/ss_log.sh ] && . /koolshare/scripts/ss_log.sh || echo_date() { printf '【%s】: %s\n' "$(date '+%Y%m%d %H:%M:%S')" "$*"; }
			echo_date "🔍 正在核验当前运行状态与变更计划..."
		) >>/tmp/upload/ss_log.txt 2>/dev/null || :
	fi
	if [ "${bridge_applied_loaded:-0}" = 1 ] && [ -s applied ]; then
		cp applied old || exit 1
	else
		txn_action load applied >old || exit 1
	fi
	if [ "${bridge_saved_unchanged:-0}" = 1 ] && [ -s saved ] && [ -s preview ]; then
		cp saved next && cp preview host.plan || exit 1
	else
		txn_action load saved >next || exit 1
		jq -cen --slurpfile a old --slurpfile b next \
			'{baseRev:$b[0].snapshot.profiles.rev,running:$a[0].snapshot,candidate:$b[0].snapshot}' |
			"$profile_tool" shunt-preview --stdin >host.plan || exit 1
	fi
	# A loss of readiness must never silently turn an approved live edit
	# into a restart. The engine checks the actual PIDs/API before mutation.
	jq -ce .options old >old.options && jq -ce .options next >next.options || exit 1
	local health=0
	host_engine check "$ingress" "$PWD/old" || health=$?
	jq -cn --argjson rc "$health" '{healthy:($rc==0 or $rc==2),api:($rc==0)}' >host.facts || exit 1
	tier_plan host.plan old.options next.options host.facts >confirmed.host || exit 1
	# A missing API or worker cannot raise the confirmed impact ceiling.
	# Keep the draft and require an explicit restart in that case.
	local ceiling=host.plan ceil_ok=false apply_tier=4 steps_len=0
	[ ! -f preview ] || ceiling=preview
	read -r ceil_ok apply_tier steps_len <<-EOF
	$(jq -r --slurpfile approved "$ceiling" '[(.tier <= $approved[0].tier), .tier, (.steps|length)] | @tsv' confirmed.host)
	EOF
	if [ "$ceil_ok" != true ];then
		jq -cn --arg id "$rid" '{ok:false,requestId:$id,done:true,status:"conflict",
			message:"运行环境已变化，已保留草稿。请重新预览或手动重启。"}' >runtime.result
		exit $?
	fi
	# Keep enough room for transaction metadata. Large candidates also
	# reserve rollback space in the engine before the first live mutation.
	if [ "$apply_tier" -lt 4 ] && [ "$steps_len" -gt 0 ];then
		local free
		free=$(fss_free_kb /tmp/fancyss-host) || exit 1
		if [ "$free" -lt 512 ];then
			jq -cn --arg id "$rid" --slurpfile a old --slurpfile b next --slurpfile p confirmed.host '
				{ok:false,requestId:$id,done:true,status:"failed",tier:$p[0].tier,execution:[],
				 appliedRev:$a[0].snapshot.profiles.rev,savedRev:$b[0].snapshot.profiles.rev,
				 message:"临时空间不足，未切换运行配置，已保留草稿。"}' >runtime.result
			exit $?
		fi
	fi
	: >execution
	txn_backup confirmed.host || rc=$?
	case "$apply_tier" in
	0|1|2) verify_mode=local ;;
	3) verify_mode=dns ;;
	*) verify_mode=full ;;
	esac
	local host_apply_log=0
	if [ "$apply_tier" = 4 ] && [ -d /tmp/upload ] && type nvram >/dev/null 2>&1; then
		host_apply_log=1
		if ! type echo_date >/dev/null 2>&1; then
			if [ -r /koolshare/scripts/ss_log.sh ]; then
				. /koolshare/scripts/ss_log.sh
			else
				echo_date() { printf '【%s】: %s\n' "$(date '+%Y%m%d %H:%M:%S')" "$*"; }
			fi
		fi
		if [ "${FSS_APPLY_LOG_SEEDED:-0}" != 1 ]; then
			: >/tmp/upload/ss_log.txt 2>/dev/null || host_apply_log=0
		fi
	fi
	case "$rc" in
	0)
		local verify_ok=0 _lv_id="" _lv_key="" _eng_reason=""
		[ "$apply_tier" != 4 ] || host_clear_fail
		if FSS_OLD_KEY="$old_key" FSS_CANDIDATE_KEY="$cand_key" host_run_plan "$apply_tier" && txn_mark published; then
			if [ "$host_apply_log" = 1 ]; then
				( FSS_HOST_VERBOSE_LOG=1; FSS_VERIFY_KEY="$cand_key"; export FSS_HOST_VERBOSE_LOG FSS_VERIFY_KEY; txn_verify candidate "$verify_mode" ) >>/tmp/upload/ss_log.txt 2>&1 && verify_ok=1
			elif [ "$verify_mode" = local ] && [ "${FSS_VERIFY_FULL_PROBE:-0}" != 1 ] && [ -n "$cand_key" ] && [ -s "$txn_work/live.verified" ]; then
				read -r _lv_id _lv_key <"$txn_work/live.verified" 2>/dev/null || :
				rm -f "$txn_work/live.verified" 2>/dev/null || :
				if [ "$_lv_id" = "$txn_id" ] && [ "$_lv_key" = "$cand_key" ]; then
					jq -cn --arg key "$cand_key" '{key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' >"$txn_work/proof" && verify_ok=1
				else
					FSS_VERIFY_KEY="$cand_key" txn_verify candidate "$verify_mode" && verify_ok=1
				fi
			else
				FSS_VERIFY_KEY="$cand_key" txn_verify candidate "$verify_mode" && verify_ok=1
			fi
			if [ "$verify_ok" != 1 ] && [ ! -s "$txn_work/fail.reason" ]; then
				_eng_reason=$(host_read_fail 2>/dev/null || true)
				if [ -n "$_eng_reason" ]; then
					printf '%s\n' "$_eng_reason" >"$txn_work/fail.reason" 2>/dev/null || :
				else
					case "$verify_mode" in
					dns) printf '新配置生效后分流 DNS 或地址集合核验未通过\n' >"$txn_work/fail.reason" 2>/dev/null || : ;;
					full) printf '受控重启后代理连通性或核心状态核验未通过（详见查看日志）\n' >"$txn_work/fail.reason" 2>/dev/null || : ;;
					*) printf '热切换后代理监听或规则状态核验未通过\n' >"$txn_work/fail.reason" 2>/dev/null || : ;;
					esac
				fi
			fi
		elif [ ! -s "$txn_work/fail.reason" ]; then
			_eng_reason=$(host_read_fail 2>/dev/null || true)
			if [ -n "$_eng_reason" ]; then
				printf '%s\n' "$_eng_reason" >"$txn_work/fail.reason" 2>/dev/null || :
			elif [ "$apply_tier" = 4 ]; then
				printf '受控重启配置生成或核心启动未通过（详见查看日志）\n' >"$txn_work/fail.reason" 2>/dev/null || :
			else
				printf '原地热重载执行未通过，已触发自动回滚\n' >"$txn_work/fail.reason" 2>/dev/null || :
			fi
		fi
		if [ "$verify_ok" = 1 ] &&
			txn_proven finalize >"$txn_work/result" &&
			jq -e '.ok and .done and .status=="applied"' "$txn_work/result" >/dev/null; then
			if [ "$was_inactive" = 1 ] || [ "$apply_tier" = 4 ]; then
				host_clear_suspended
				dbus set ss_basic_status=1 >/dev/null 2>&1 || :
			fi
			if [ "$was_inactive" = 1 ]; then
				if [ "$host_apply_log" = 1 ]; then
					(
						FSS_HOST_VERBOSE_LOG=1; export FSS_HOST_VERBOSE_LOG
						host_sync_dnsmasq start
						host_save_sig
						host_check_frn_ip
						host_check_ipv6_defer_watcher
						host_sync_cron start
						host_post_start_hooks
						echo_date "启动状态检测与WebSocket服务..."
						host_start_aux 1
						host_footer start
						printf 'XU6J03M6\n'
					) >>/tmp/upload/ss_log.txt 2>&1 || :
				else
					host_sync_dnsmasq start >/dev/null 2>&1 || :
					host_save_sig >/dev/null 2>&1 || :
					host_check_frn_ip >/dev/null 2>&1 || :
					host_check_ipv6_defer_watcher >/dev/null 2>&1 || :
					host_sync_cron start >/dev/null 2>&1 || :
					host_post_start_hooks >/dev/null 2>&1 || :
					host_start_aux 1 >/dev/null 2>&1 || :
				fi
			else
				if [ "$apply_tier" = 4 ]; then
					host_save_sig >/dev/null 2>&1 || :
					host_start_aux 0 >/dev/null 2>&1 || :
				fi
				if [ "$host_apply_log" = 1 ]; then
					( FSS_HOST_VERBOSE_LOG=1; export FSS_HOST_VERBOSE_LOG; host_footer start; printf 'XU6J03M6\n' ) >>/tmp/upload/ss_log.txt 2>&1 || :
				fi
			fi
			txn_host_finish || exit 1
		else
			if [ -f /tmp/fancyss-host/xray_vnode_incompatible ]; then
				local _ic_caps="" _ic_ver=""
				IFS='	' read -r _ic_caps _ic_ver </tmp/fancyss-host/xray_vnode_incompatible 2>/dev/null || true
				rm -f /tmp/fancyss-host/xray_vnode_incompatible 2>/dev/null || :
				if [ "$host_apply_log" = 1 ]; then
					( echo_date "❌ 当前 Xray 核心（${_ic_ver:-未知版本}）非 fancyss 定制内核，不支持虚拟节点，正在恢复原运行配置..." ) >>/tmp/upload/ss_log.txt 2>&1 || :
				fi
				if [ "$was_inactive" = 1 ]; then
					( FSS_HOST_VERBOSE_LOG=0; host_engine stop "$ingress" ) >/dev/null 2>&1 || :
					jq -cn --arg key "$old_key" '{key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' >"$txn_work/proof" &&
						txn_proven rollback >/dev/null && txn_finish || { dbus set ss_basic_status=0; exit 1; }
					dbus set ss_basic_status=0 >/dev/null 2>&1 || :
				else
					txn_recover || { dbus set ss_basic_status=0; exit 1; }
				fi
				jq -ce --arg ver "${_ic_ver:-未知版本}" '.status="failed_rolled_back" | .ok=false | .message=("当前 Xray 核心（" + $ver + "）非 fancyss 定制内核，不支持虚拟节点连接观测模块，已保留原运行配置。请重新安装 fancyss 插件（或执行 ss_xray.sh 2）恢复定制版后再启用虚拟节点。")' result >result.tmp && mv result.tmp result
			elif [ "$was_inactive" = 1 ]; then
				local _fail_reason=""
				[ -s "$txn_work/fail.reason" ] && _fail_reason=$(head -n 1 "$txn_work/fail.reason" 2>/dev/null | tr -d '\r' | cut -c1-180 || true)
				if [ "$host_apply_log" = 1 ]; then
					( echo_date "⚠️重新拉起服务未通过核验${_fail_reason:+（${_fail_reason}）}，正在停止未通过实例并保持挂起状态..." ) >>/tmp/upload/ss_log.txt 2>&1 || :
				fi
				( FSS_HOST_VERBOSE_LOG=0; host_engine stop "$ingress" ) >/dev/null 2>&1 || :
				jq -cn --arg key "$old_key" '{key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' >"$txn_work/proof" &&
					txn_proven rollback >/dev/null && txn_finish || {
					dbus set ss_basic_status=0 >/dev/null 2>&1 || :
					[ "$host_apply_log" != 1 ] || ( echo_date "❌清理未完成，请检查运行状态。"; printf 'XU6J03M6\n' ) >>/tmp/upload/ss_log.txt 2>&1 || :
					exit 1
				}
				dbus set ss_basic_status=0 >/dev/null 2>&1 || :
				if [ -s result ]; then
					jq -ce --arg r "${_fail_reason:-核心启动或连通性核验未通过}" 'if .status=="failed_rolled_back" then .message=("应用失败（" + $r + "）。服务保持挂起状态，未应用的草稿已保留。") else . end' result >result.tmp 2>/dev/null && mv result.tmp result || :
				fi
				[ "$host_apply_log" != 1 ] || ( echo_date "已停止未通过核验的实例并保持挂起状态，草稿已保留。"; printf 'XU6J03M6\n' ) >>/tmp/upload/ss_log.txt 2>&1 || :
			else
				local _fail_reason=""
				[ -s "$txn_work/fail.reason" ] && _fail_reason=$(head -n 1 "$txn_work/fail.reason" 2>/dev/null | tr -d '\r' | cut -c1-180 || true)
				if [ "$host_apply_log" = 1 ]; then
					( echo_date "⚠️受控重启未通过核验${_fail_reason:+（${_fail_reason}）}，正在回滚至原运行配置..." ) >>/tmp/upload/ss_log.txt 2>&1 || :
				fi
				txn_recover || { dbus set ss_basic_status=0; [ "$host_apply_log" != 1 ] || ( echo_date "❌回滚未完成，请检查运行状态。"; printf 'XU6J03M6\n' ) >>/tmp/upload/ss_log.txt 2>&1 || :; exit 1; }
				if [ -n "$_fail_reason" ] && [ -s result ]; then
					jq -ce --arg r "$_fail_reason" 'if .status=="failed_rolled_back" then .message=("应用失败（" + $r + "）。已恢复并核验上次可用配置，未应用的草稿已保留。") else . end' result >result.tmp 2>/dev/null && mv result.tmp result || :
				fi
				[ "$host_apply_log" != 1 ] || ( echo_date "已回滚并恢复原运行配置，草稿已保留。"; printf 'XU6J03M6\n' ) >>/tmp/upload/ss_log.txt 2>&1 || :
			fi
		fi ;;
	2) ;;
	*) exit 1 ;;
	esac
	jq -ce --arg id "$rid" --rawfile log execution --argjson t "$(( $(tier_clock)-start ))" '
		(if .status=="conflict" and (.done!=true) then . + {requestId:$id,done:true} else . end) |
		select(.requestId==$id and .done==true) |
		. + {elapsedMs:$t,execution:($log|split("\n")|map(select(length>0)|split(" ")|{step:.[0],ms:(.[1]|tonumber)}))}' \
		result >runtime.result
)

host_kill_status_main() {
	local pid
	ps w 2>/dev/null | awk 'index($0, "/koolshare/scripts/ss_status_main.sh") && $0 !~ /awk/ {print $1}' |
		while read -r pid; do
			[ -n "$pid" ] && kill -9 "$pid" >/dev/null 2>&1 || :
		done
}

host_pid_matches() {
	local pf="$1" needle="$2" pid=""
	[ -r "$pf" ] && read -r pid <"$pf" 2>/dev/null || return 1
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	[ "$pid" -gt 1 ] && [ -r "/proc/$pid/cmdline" ] || return 1
	tr '\000' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -Fq "$needle"
}

host_ensure_ws() {
	[ -x /koolshare/bin/websocketd ] && [ -f /koolshare/ss/websocket ] || return 0
	if host_pid_matches /var/run/fancyss-websocketd.pid "/koolshare/bin/websocketd"; then
		return 0
	fi
	if ps w 2>/dev/null | grep -F "/koolshare/bin/websocketd --port=803 /koolshare/ss/websocket" | grep -v grep >/dev/null 2>&1; then
		return 0
	fi
	if type start-stop-daemon >/dev/null 2>&1; then
		start-stop-daemon -S -q -b -m -p /var/run/fancyss-websocketd.pid \
			-x /koolshare/bin/websocketd -- --port=803 /koolshare/ss/websocket \
			3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 || :
	else
		(trap '' HUP; exec /koolshare/bin/websocketd --port=803 /koolshare/ss/websocket) \
			3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
		echo $! >/var/run/fancyss-websocketd.pid 2>/dev/null || :
	fi
}

host_start_aux() {
	local force="${1:-0}" bg="" need_restart=0
	[ "$(dbus get ss_basic_wait)" != "1" ] || dbus remove ss_basic_wait >/dev/null 2>&1 || :
	host_ensure_ws
	[ -x /koolshare/bin/status-tool ] && [ -f /koolshare/scripts/ss_status_daemon.sh ] || return 0
	bg=$(dbus get ss_basic_status_bg 2>/dev/null)
	if [ "$force" = 1 ]; then
		host_kill_status_main
		need_restart=1
	elif [ "$bg" = 1 ]; then
		if ! host_pid_matches /var/run/status-tool.pid "/koolshare/bin/status-tool daemon"; then
			host_kill_status_main
			ps w 2>/dev/null | grep -E '(^| )/koolshare/bin/status-tool daemon( |$)' | grep -v grep >/dev/null 2>&1 || need_restart=1
		fi
	else
		if [ ! -S /tmp/status-tool.sock ] || ! host_pid_matches /var/run/status-tool-serve.pid "/koolshare/bin/status-tool serve"; then
			host_kill_status_main
			if [ ! -S /tmp/status-tool.sock ] || ! ps w 2>/dev/null | grep -E '(^| )/koolshare/bin/status-tool serve( |$)' | grep -v grep >/dev/null 2>&1; then
				need_restart=1
			fi
		fi
	fi
	if [ "$need_restart" = 1 ]; then
		(
			umask 022
			trap '' HUP
			exec /bin/sh /koolshare/scripts/ss_status_daemon.sh restart
		) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
	fi
}

host_stop_aux() {
	local verbose="${1:-0}"
	[ -x /koolshare/scripts/ss_runtime_log.sh ] && /bin/sh /koolshare/scripts/ss_runtime_log.sh cleanup >/dev/null 2>&1 || :
	[ -x /koolshare/bin/status-tool ] && [ -f /koolshare/scripts/ss_status_daemon.sh ] || return 0
	[ "$verbose" != 1 ] || echo_date "关闭状态检测进程..."
	host_kill_status_main
	/bin/sh /koolshare/scripts/ss_status_daemon.sh stop 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 || :
	rm -f /tmp/upload/ss_status.txt >/dev/null 2>&1 || :
}

host_report_blocked() {
	local plan="$1" snap="$2"
	jq -r --slurpfile s "$snap" '
		($s[0].snapshot // $s[0]) as $sn |
		($sn.nodes // [] | INDEX(.id)) as $nodes |
		def card_name($cid):
			if $cid == "__main__" then "主节点"
			elif $cid == "remaining_xray" then "剩余/全部主机"
			else (($sn.profiles.devices // [] | map(select(.id==$cid)) | .[0].name) // $cid) end;
		def rule_label($cid; $rid):
			if $cid == "__main__" then "当前主节点"
			else
				(if $cid == "remaining_xray" then $sn.profiles.remaining_xray
				 else ($sn.profiles.devices // [] | map(select(.id==$cid)) | .[0]) end) as $tree |
				if $rid == "__default__" then (card_name($cid) + "·兜底出站")
				else
					(($tree.rules // [] | map(select(.id==$rid)) | .[0]) // null) as $r |
					if $r == null then (card_name($cid) + "·" + $rid)
					else
						($r.target.node_id // "") as $nid |
						(($nodes[$nid].name) // (if $nid != "" then ("节点#" + $nid) else "" end)) as $nname |
						($r.name // $r.preset_id // $rid) + (if $nname != "" then ("(原:" + $nname + ")") else "" end)
					end
				end
			end;
		((.report.hits // []) | map(select(.side=="applied" and .status!="exact" and .status!="rebound"))) as $app |
		(if ($app|length) > 0 then $app else ((.report.hits // []) | map(select(.status!="exact" and .status!="rebound"))) end) |
		map(rule_label(.cardId; .ruleId)) | unique |
		if length == 0 then "存在未解析引用"
		elif length <= 5 then join("、")
		else (.[0:5] | join("、")) + " 等 " + (length|tostring) + " 项" end
	' "$plan" 2>/dev/null || echo "存在未解析引用"
}

host_report_plan_errors() {
	local plan="$1" snap="$2"
	jq -r --slurpfile s "$snap" '
		($s[0].snapshot // $s[0]) as $sn |
		($sn.nodes // [] | INDEX(.id)) as $nodes |
		def card_name($cid):
			if $cid == "__main__" then "主节点"
			elif $cid == "remaining_xray" then "剩余/全部主机"
			else (($sn.profiles.devices // [] | map(select(.id==$cid)) | .[0].name) // $cid) end;
		def target_hint($t):
			if ($t | type) != "object" then ""
			elif ($t.kind // "") == "node" then
				(($t.label_snapshot // "") | if . != "" then . else ($nodes[$t.node_id // ""].name // (if ($t.node_id // "") != "" then ("节点#" + ($t.node_id|tostring)) else "" end)) end)
			elif ($t.kind // "") == "group" then
				(($t.label_snapshot // "") | if . != "" then . else ($t.group_id // "") end)
			else "" end;
		def err_label:
			(.deviceId // .device_id // "") as $cid |
			(.ruleId // .rule_id // "") as $rid |
			(.nodeId // .node_id // "") as $nid |
			if $cid != "" then
				(if $cid == "remaining_xray" then ($sn.profiles.remaining_xray // {})
				 else (($sn.profiles.devices // [] | map(select(.id==$cid)) | .[0]) // {}) end) as $tree |
				if $cid == "__main__" then
					"当前主节点" + (if (.message // "") != "" then ("(" + .message + ")") else "" end)
				elif $rid == "__default__" then
					(target_hint($tree.default_target)) as $th |
					card_name($cid) + "·兜底出站" + (if $th != "" then ("(原:" + $th + ")") else "" end)
				elif $rid != "" then
					(($tree.rules // [] | map(select(.id==$rid)) | .[0]) // null) as $r |
					if $r == null then (card_name($cid) + "·" + $rid)
					else
						(target_hint($r.target)) as $th |
						card_name($cid) + "·" + ($r.name // $r.preset_id // $rid) + (if $th != "" then ("(原:" + $th + ")") else "" end)
					end
				else
					card_name($cid) + (if (.message // "") != "" then ("(" + .message + ")") else "" end)
				end
			elif $nid != "" then
				(($nodes[$nid].name) // ("节点#" + $nid)) + (if (.message // "") != "" then ("(" + .message + ")") else "" end)
			else
				(.message // .code // "配置校验未通过")
			end;
		((.errors // []) | map(select((.code // "") != "routing_unresolved"))) as $specific |
		(if ($specific | length) > 0 then $specific else (.errors // []) end) |
		map(err_label) | unique |
		if length == 0 then "存在未解析引用"
		elif length <= 5 then join("、")
		else (.[0:5] | join("、")) + " 等 " + (length|tostring) + " 项" end
	' "$plan" 2>/dev/null || echo "存在未解析引用"
}

host_changed_active_nodes() {
	local snap="$1" req="$2"
	jq -r --slurpfile r "$req" '
		(.snapshot // .) as $sn |
		($sn.nodes // [] | INDEX(.id)) as $old |
		($r[0].catalog.nodes // []) as $new_list |
		($new_list | INDEX(.id)) as $new_by_id |
		def sub_key:
			if ._source == "subscribe" and ((._profile_id // ._source_scope // "") != "") and ((._identity_primary // "") != "")
			then (._profile_id // ._source_scope) + "\u001f" + ._identity_primary
			else "" end;
		($new_list | map(select(sub_key != "") | {key: sub_key, value: .}) | from_entries) as $new_by_prim |
		def strip_meta: del(._rev, ._updated_at, ._created_at, .server_ip, .latency, .ping);
		def ref_ids:
			([ $sn.mainId ] +
			 (if ($sn.mainMode == 7 and (($sn.profiles.default_acl_mode | type) == "string")) then [
			   ($sn.profiles.remaining_xray.default_target.node_id // empty),
			   ($sn.profiles.remaining_xray.rules[]? | select(.enabled != false) | .target.node_id // empty)
			 ] else [] end) +
			 [ ($sn.profiles.devices[]? | select(.enabled != false and .mode == 7) |
			     (.default_target.node_id // empty),
			     (.rules[]? | select(.enabled != false) | .target.node_id // empty)) ]) |
			map(select(type=="string" and length>0)) | unique;
		ref_ids as $direct |
		($direct + [ $direct[] | $old[.]? | select(.type == 10) | .chain_relay_id?, .chain_landing_id? ] |
			map(select(type=="string" and length>0)) | unique) as $active |
		[ $active[] | . as $id | $old[$id]? | select(. != null) | . as $o |
			($new_by_id[$id] // (if ($o|sub_key) != "" then $new_by_prim[$o|sub_key] else null end)) as $n |
			select($n == null or (($o|strip_meta) != ($n|strip_meta))) |
			($o.name // ("节点#" + $id))
		] | unique |
		if length == 0 then "0\t"
		elif length <= 5 then (length|tostring) + "\t" + join("、")
		else (length|tostring) + "\t" + (.[0:5]|join("、")) + " 等" end
	' "$snap" 2>/dev/null || printf '0\t\n'
}

host_catalog_sync() {
	local dir="${profile_root:-/var/run/fancyss-profile}" req="$txn_work/catalog.sync.req"
	local plan="$txn_work/catalog.sync.plan" reply="$txn_work/catalog.sync.reply" prior="$txn_work/catalog.sync.prior"
	local st detail active_info active_cnt active_names pid="" event_kind=""
	if [ -f "$dir/catalog.event" ]; then
		mv "$dir/catalog.event" "$dir/catalog.processing" || return 1
	fi
	[ -f "$dir/catalog.processing" ] || return 0
	read -r event_kind <"$dir/catalog.processing" 2>/dev/null || event_kind=""
	txn_action load applied >"$prior" || return 1
	fss_catalog_input >"$req" || return 1
	txn_store <"$req" >"$plan" || return 1
	st=$(jq -er .status "$plan" 2>/dev/null) || return 1
	case "$st" in
	noop)
		rm -f "$dir/catalog.processing" "$dir/view.cache" 2>/dev/null || :
		if [ "$event_kind" = rules ]; then
			host_write_numbers
			echo_date "🧭规则库联动检测：当前规则版本未变化，无需重载代理服务。"
		else
			echo_date "🧭分流联动检测：本次订阅未引起运行节点库变化，无需重载代理核心。"
		fi
		return 0 ;;
	blocked)
		detail=$(host_report_blocked "$plan" "$prior")
		if [ "$event_kind" = rules ]; then
			echo_date "⚠️规则库联动检测：新规则库与高级分流引用存在冲突（${detail}），已保持当前运行版！"
		else
			echo_date "⚠️分流联动检测：订阅更新后仍有引用节点已删除或失效（${detail}），已保持当前已核验运行版，请前往【高级分流】重新指定出站！"
		fi
		return 1 ;;
	changed)
		if [ "$event_kind" = rules ]; then
			echo_date "🔄检测到规则库更新，正在重新导出规则并重载代理核心、防火墙集合与分流 DNS..."
		else
			active_info=$(host_changed_active_nodes "$prior" "$req")
			active_cnt=$(printf '%s\n' "$active_info" | cut -f1)
			active_names=$(printf '%s\n' "$active_info" | cut -f2-)
			if [ "${active_cnt:-0}" -gt 0 ]; then
				echo_date "🔍分流联动检测：发现 ${active_cnt} 个当前主节点/分流规则引用的节点已更新（${active_names}），正在重新生成配置并触发热重载..."
			else
				echo_date "🧭分流联动检测：本次订阅变更未命中当前主节点或生效中的分流规则，正在同步节点库快照..."
			fi
		fi
		if fss_catalog_apply "$req" "$reply" && jq -e '.ok and (.status=="applied" or .status=="noop")' "$reply" >/dev/null 2>&1; then
			rm -f "$dir/catalog.processing" "$dir/view.cache" 2>/dev/null || :
			host_save_catalog_sig
			dbus set ss_basic_status=1 >/dev/null 2>&1 || :
			if [ -s /tmp/fancyss-host/active ]; then
				read -r pid _ <"/tmp/fancyss-host/$(cat /tmp/fancyss-host/active)/core.worker" 2>/dev/null || pid=""
			fi
			if [ "$event_kind" = rules ]; then
				host_write_numbers
				if [ "${catalog_hot:-0}" = "1" ]; then
					host_start_aux 0
					echo_date "✅已通过热重载应用新规则库（Tier ${catalog_tier}${pid:+，Xray PID ${pid} 未中断}）！"
				else
					host_start_aux 1
					echo_date "✅已重载 Xray、ipset 与分流 DNS，新规则库已生效！"
				fi
			elif [ "${catalog_tier:-4}" = "0" ]; then
				echo_date "✅节点库快照已同步，当前运行节点与分流规则未受影响，跳过代理核心重载。"
			elif [ "${catalog_hot:-0}" = "1" ]; then
				host_start_aux 0
				echo_date "✅已通过 Xray 热重载应用订阅更新（Tier ${catalog_tier}${pid:+，Xray PID ${pid} 未中断}），受影响的分流节点已立即生效！"
			else
				host_start_aux 1
				echo_date "✅已完成受控重载（Tier ${catalog_tier:-4}），订阅更新的节点配置已生效！"
			fi
			return 0
		fi
		if [ "$event_kind" = rules ]; then
			echo_date "⚠️规则库重载未通过核验，已安全保留原运行配置。"
		else
			echo_date "⚠️分流联动热重载未通过核验，已安全保留原运行配置，请检查节点连通性或前往【高级分流】查看。"
		fi
		return 1 ;;
	*)
		return 1 ;;
	esac
}

host_refresh_node_direct_dns() (
	local retry_file="${FSS_NODE_DIRECT_RETRY_FILE:-/tmp/.fss_node_direct_dns.pending}"
	local active_dir="" ingress=""
	type fss_refresh_node_direct_cache >/dev/null 2>&1 || { [ -r /koolshare/scripts/ss_node_common.sh ] && . /koolshare/scripts/ss_node_common.sh; } || exit 1
	type fss_sync_node_direct_runtime >/dev/null 2>&1 || { [ -r /koolshare/scripts/ss_base_dns.sh ] && . /koolshare/scripts/ss_base_dns.sh; } || :
	fss_refresh_node_direct_cache || exit 1
	type fss_sync_airport_special_dbus >/dev/null 2>&1 && fss_sync_airport_special_dbus >/dev/null 2>&1 || :
	if type fss_airport_dns_override_load >/dev/null 2>&1; then
		fss_airport_dns_override_load >/dev/null 2>&1 || :
	fi
	if [ "${AIRPORT_DNS_ACTIVE:-0}" = "1" ]; then
		if [ -s "${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}" ]; then
			cp -f "${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}" "${FSS_NODE_DIRECT_RUNTIME_FILE}"
		else
			rm -f "${FSS_NODE_DIRECT_RUNTIME_FILE}"
		fi
	else
		rm -f "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}" "${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}" "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE}" >/dev/null 2>&1
		fss_sync_node_direct_runtime
	fi
	if [ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] && [ -s /tmp/fancyss-host/active ]; then
		active_dir=$(cat /tmp/fancyss-host/active 2>/dev/null || true)
		case "$active_dir" in
		/*) ;;
		?*) active_dir="/tmp/fancyss-host/$active_dir" ;;
		esac
		[ -n "$active_dir" ] && [ -s "$active_dir/ingress" ] && ingress=$(awk 'NR==1 { print $1; exit }' "$active_dir/ingress" 2>/dev/null || true)
		if [ -n "$ingress" ]; then
			( FSS_HOST_VERBOSE_LOG=0; host_engine dns-reload "$ingress" ) >/dev/null 2>&1 || exit 1
		fi
	fi
	rm -f "$retry_file" >/dev/null 2>&1 || :
)

host_ensure_schema2() {
	[ "$(dbus get fss_data_schema 2>/dev/null)" = "2" ] && return 0
	(
		[ -r /koolshare/scripts/ss_node_common.sh ] || exit 1
		. /koolshare/scripts/ss_node_common.sh || exit 1
		fss_auto_migrate_if_needed 1 echo_date
		case "$?" in
		0) ;;
		2) fss_mark_native_schema2_storage >/dev/null 2>&1 || dbus set fss_data_schema=2 ;;
		*) exit 1 ;;
		esac
		[ "$(dbus get fss_data_schema 2>/dev/null)" = "2" ]
	) && return 0
	echo_date "❌ 节点存储尚未升级至 schema 2（fss_data_schema!=2），且自动修复失败，请覆盖安装最新 fancyss 后重试。"
	host_record_fail "节点存储校验" "节点存储尚未升级至 schema 2（fss_data_schema!=2），且自动修复失败，请覆盖安装最新 fancyss" "" quiet
	return 1
}

# Recovery is callable directly at boot, without any browser, PID file
# from the prior boot or mutable request from an editor.
host_service() (
	umask 077
	local settings_applied=0 catalog_hot=0 catalog_tier=4 catalog_verify_mode=full host_banner_shown=0 ledger txn_dir txn_tool=/koolshare/bin/node-tool ingress txn_id="" txn_work action="$1" rc=0
	local FSS_HOST_VERBOSE_LOG=1
	case "$action" in catalog_sync|reload_chinadns_cache|reload_smartdns_cache|reload_router_proxy|failover|refresh_node_direct_dns) FSS_HOST_VERBOSE_LOG=0 ;; esac
	export FSS_HOST_VERBOSE_LOG
	exec 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock
	flock -x 8 && flock -x 9 || {
		[ "$FSS_HOST_VERBOSE_LOG" != 1 ] || echo_date "❌ 获取服务运行锁失败（koolss.lock / fss_shunt_hot_reload.lock）。"
		exit 1
	}
	case "$action" in
	start|start_nat|restart|apply) host_clear_fail ;;
	esac
	if [ "$action" = refresh_node_direct_dns ]; then
		host_refresh_node_direct_dns
		exit $?
	fi
	if [ ! -d /koolshare/configs/fancyss/shunt-ledger ]; then
		if [ "$action" = reload_chinadns_cache ]; then host_dns_cache_reload chinadns "${2:-apply}" "${3:-}"; exit $?; fi
		if [ "$action" = reload_smartdns_cache ]; then host_dns_cache_reload smartdns "${2:-apply}"; exit $?; fi
		if [ "$action" = reload_router_proxy ]; then host_router_proxy_reload; exit $?; fi
		if [ "$action" = stop ]; then
			host_banner stop
			host_pre_stop_hooks
			host_stop_ipv6_defer_watcher
			host_clear_suspended
			host_stop_aux 1
			host_cleanup_legacy_runtime
			rm -f /tmp/fancyss-host/apply.state /tmp/upload/fancyss_node_name.txt 2>/dev/null || :
			host_sync_dnsmasq stop
			host_sync_cron stop
			dbus set ss_basic_status=0 >/dev/null 2>&1 || :
			host_footer stop
			exit 0
		fi
		echo_date "高级分流配置档案未初始化，请重新安装或恢复配置。"
		host_record_fail "档案检查" "高级分流配置档案目录缺失，请重新安装或恢复配置" "" quiet
		case "$action" in start|start_nat|restart|apply) host_suspend_on_failure "$action" "" 0 ;; esac
		exit 1
	fi
	ledger=$(cd -P /koolshare/configs/fancyss/shunt-ledger && pwd -P) || exit 1
	txn_dir=$ledger
	if [ ! -s "$ledger/state.json" ];then
		if [ "$action" = catalog_sync ]; then exit 0; fi
		if [ "$action" = reload_chinadns_cache ]; then host_dns_cache_reload chinadns "${2:-apply}" "${3:-}"; exit $?; fi
		if [ "$action" = reload_smartdns_cache ]; then host_dns_cache_reload smartdns "${2:-apply}"; exit $?; fi
		if [ "$action" = reload_router_proxy ]; then host_router_proxy_reload; exit $?; fi
		if [ "$action" = stop ]; then
			host_banner stop
			host_pre_stop_hooks
			host_stop_ipv6_defer_watcher
			host_clear_suspended
			host_stop_aux 1
			if [ -s "$ledger/ingress" ] || [ -s "$ledger/ingress.next" ];then
				if [ -s "$ledger/ingress" ]; then
					read -r ingress <"$ledger/ingress" || exit 1
				else
					read -r ingress <"$ledger/ingress.next" || exit 1
				fi
				host_engine stop "$ingress" && rm -f "$ledger/ingress" "$ledger/ingress.next" || exit 1
			fi
			host_cleanup_legacy_runtime
			host_sync_dnsmasq stop
			host_sync_cron stop
			dbus set ss_basic_status=0 >/dev/null 2>&1 || :
			host_footer stop
			exit 0
		fi
		if [ -s "$ledger/ingress" ] || [ -s "$ledger/ingress.next" ];then
			if [ -s "$ledger/ingress" ]; then
				read -r ingress <"$ledger/ingress" || exit 1
			else
				read -r ingress <"$ledger/ingress.next" || exit 1
			fi
			( FSS_HOST_VERBOSE_LOG=0; host_engine stop "$ingress" ) && rm -f "$ledger/ingress" "$ledger/ingress.next" || exit 1
		fi
		[ "$(dbus get ss_basic_enable)" = 1 ] || exit 0
		txn_work=$(fss_private_dir /tmp/fss-owner) || exit 1
		cd "$txn_work" || exit 1
		cleanup_host=$txn_work
		trap 'case "$cleanup_host" in /tmp/fss-owner.*) rm -rf "$cleanup_host" ;; esac' EXIT
		host_banner start
		host_ensure_schema2 || { host_sync_dnsmasq stop; dbus set ss_basic_status=0 >/dev/null 2>&1 || :; exit 1; }
		local _first_prep_rc=0
		host_prepare_system || _first_prep_rc=$?
		if [ "$_first_prep_rc" != 0 ]; then
			host_suspend_on_failure "$action" "" "$_first_prep_rc"
			exit 1
		fi
		host_first_start || {
			if host_shutdown_for_incompatible_xray; then exit 1; fi
			host_suspend_on_failure "$action" "" 0
			exit 1
		}
		host_clear_suspended
		host_sync_dnsmasq start
		host_save_sig
		host_check_frn_ip
		host_check_ipv6_defer_watcher
		host_sync_cron start
		host_post_start_hooks
		echo_date "启动状态检测与WebSocket服务..."
		host_start_aux 1
		host_footer start
		exit 0
	fi
	# A restored v3 JSON backup preserves state.json (applied & saved revisions)
	# without binding the source router's LAN bridge. When cleanly stopped with no
	# active runtime slot, attach this host's local LAN bridge before startup.
	if [ ! -e "$ledger/ingress" ] && [ ! -L "$ledger/ingress" ] && [ ! -e /tmp/fancyss-host/active ]; then
		if [ "$action" = stop ]; then
			host_banner stop
			host_pre_stop_hooks
			host_stop_ipv6_defer_watcher
			host_clear_suspended
			host_stop_aux 1
			host_cleanup_legacy_runtime
			rm -f /tmp/fancyss-host/apply.state /tmp/upload/fancyss_node_name.txt 2>/dev/null || :
			host_sync_dnsmasq stop
			host_sync_cron stop
			dbus set ss_basic_status=0 >/dev/null 2>&1 || :
			host_footer stop
			exit 0
		fi
		if [ "$action" = catalog_sync ]; then exit 0; fi
		if [ "$action" = reload_chinadns_cache ]; then host_dns_cache_reload chinadns "${2:-apply}" "${3:-}"; exit $?; fi
		if [ "$action" = reload_smartdns_cache ]; then host_dns_cache_reload smartdns "${2:-apply}"; exit $?; fi
		if [ "$action" = reload_router_proxy ]; then host_router_proxy_reload; exit $?; fi
		[ "$(dbus get ss_basic_enable)" = 1 ] || exit 0
		ingress=$(host_lan) && printf '%s\n' "$ingress" >"$ledger/ingress.next" &&
			mv "$ledger/ingress.next" "$ledger/ingress" || {
			echo_date "无法识别本机 LAN 网桥接口，无法操作插件服务。"
			host_record_fail "网络接口检测" "无法识别本机 LAN 网桥接口（br0 等）或接口尚未分配 IPv4 地址" "" quiet
			case "$action" in start|start_nat|restart|apply) host_suspend_on_failure "$action" "" 0 ;; esac
			exit 1
		}
	fi
	host_attached || {
		echo_date "运行配置记录不完整，无法操作插件服务。"
		host_record_fail "档案检查" "运行配置记录（state.json / ingress）不完整，请检查 /jffs 或重新恢复配置" "" quiet
		case "$action" in start|start_nat|restart|apply) [ -s /tmp/fancyss-host/active ] || host_suspend_on_failure "$action" "" 0 ;; esac
		exit 1
	}
	if [ "$action" = reload_chinadns_cache ]; then
		host_dns_cache_reload chinadns "${2:-apply}" "${3:-}"
		exit $?
	fi
	if [ "$action" = reload_smartdns_cache ]; then
		host_dns_cache_reload smartdns "${2:-apply}"
		exit $?
	fi
	if [ "$action" = reload_router_proxy ]; then
		host_router_proxy_reload
		exit $?
	fi
	if [ "$action" = stop ]; then
		host_banner stop
		host_pre_stop_hooks
		host_stop_ipv6_defer_watcher
		host_clear_suspended
		host_stop_aux 1
		rm -f /tmp/fancyss-host/apply.state /tmp/upload/fancyss_node_name.txt 2>/dev/null || :
		host_engine stop "$ingress" && dbus set ss_basic_status=0 || exit 1
		if [ -s "$ledger/catalog.pending" ] && [ ! -s "$ledger/txn.json" ] &&
			[ ! -s /tmp/fancyss-host/active ] && [ ! -e /tmp/fancyss-host/change ] &&
			[ -r /koolshare/scripts/ss_lifecycle.sh ]; then
			( . /koolshare/scripts/ss_lifecycle.sh && fss_profile_recover_offline /koolshare/configs/fancyss "$txn_tool" jq ) >/dev/null 2>&1 || :
		fi
		host_sync_dnsmasq stop
		host_sync_cron stop
		host_footer stop
		exit 0
	fi
	[ "$(dbus get ss_basic_enable)" = 1 ] || exit 0
	host_ensure_schema2 || {
		case "$action" in start|start_nat|restart|apply) [ -s /tmp/fancyss-host/active ] || host_suspend_on_failure "$action" "$ingress" 0 ;; esac
		exit 1
	}
	txn_work=$(fss_private_dir /tmp/fss-owner) || {
		host_record_fail "临时目录" "创建私有工作目录（/tmp/fss-owner）失败，请检查 /tmp 剩余空间或权限"
		case "$action" in start|start_nat|restart|apply) [ -s /tmp/fancyss-host/active ] || host_suspend_on_failure "$action" "$ingress" 0 ;; esac
		exit 1
	}
	cd "$txn_work" || exit 1
	cleanup_host=$txn_work
	trap 'case "$cleanup_host" in /tmp/fss-owner.*) rm -rf "$cleanup_host" ;; esac' EXIT
	if [ -s "$ledger/txn.json" ]; then
		[ "$FSS_HOST_VERBOSE_LOG" != 1 ] || echo_date "🔄 检测到未完成的分流事务记录（txn.json），正在恢复..."
		if ! ( FSS_HOST_VERBOSE_LOG=0; FSS_CAPTURE_FAIL_REASON=1; export FSS_HOST_VERBOSE_LOG FSS_CAPTURE_FAIL_REASON; txn_recover ); then
			host_record_fail "事务恢复" "恢复上次未完成的分流事务（txn.json）失败"
			case "$action" in
			start|start_nat|restart|apply)
				[ -s /tmp/fancyss-host/active ] || host_suspend_on_failure "$action" "$ingress" 0 ;;
			esac
			exit 1
		fi
	fi
	if [ -s "$ledger/catalog.pending" ]; then
		[ "$FSS_HOST_VERBOSE_LOG" != 1 ] || echo_date "🔄 检测到未完成的配置变更（catalog.pending），正在恢复..."
		if ! ( FSS_HOST_VERBOSE_LOG=0; FSS_CAPTURE_FAIL_REASON=1; export FSS_HOST_VERBOSE_LOG FSS_CAPTURE_FAIL_REASON; fss_catalog_recover ); then
			host_record_fail "配置恢复" "恢复上次未完成的配置变更（catalog.pending）失败"
			case "$action" in
			start|start_nat|restart|apply)
				[ -s /tmp/fancyss-host/active ] || host_suspend_on_failure "$action" "$ingress" 0 ;;
			esac
			exit 1
		fi
	fi
	if [ "$action" = catalog_sync ]; then
		host_catalog_sync
		exit $?
	fi
	if [ "$action" = failover ]; then
		FSS_HOST_VERBOSE_LOG=0 host_failover_action "${2:-}" "${3:-}" "${4:-}"
		exit $?
	fi
	local cur_sig="" cur_main="" cur_cat="" cur_run="" cur_dns="" old_main="" old_cat="" old_run="" old_dns="" has_sig_state=0 runtime_changed=0 main_only=0
	[ ! -s /tmp/fancyss-host/apply.state ] || has_sig_state=1
	if [ "$action" = apply ] && [ "${FSS_GLOBAL_APPLY:-0}" = 1 ] && [ "${FSS_FORCE_RESTART:-0}" != 1 ] &&
		[ -s /tmp/fancyss-host/active ] && [ ! -e /tmp/fancyss-host/change ]; then
		cur_sig=$(host_settings_sig 2>/dev/null) || cur_sig=""
		if [ "$has_sig_state" = 1 ] && [ -n "$cur_sig" ]; then
			{
				read -r cur_main
				read -r cur_cat
				read -r cur_run
				read -r cur_dns
			} <<-EOF
			$cur_sig
			EOF
			{
				read -r old_main
				read -r old_cat
				read -r old_run
				read -r old_dns
			} </tmp/fancyss-host/apply.state 2>/dev/null || :
			if [ -z "$old_dns" ] || { [ -n "$old_run" ] && [ -n "$cur_run" ] && [ "$cur_run" != "$old_run" ]; } ||
				{ [ -n "$cur_dns" ] && [ "$cur_dns" != "$old_dns" ]; }; then
				runtime_changed=1
			fi
			if [ ! -f "${profile_root:-/var/run/fancyss-profile}/catalog.event" ] &&
				[ ! -f "${profile_root:-/var/run/fancyss-profile}/catalog.processing" ]; then
				if [ -n "$old_run" ] && [ -n "$old_dns" ] && [ "$cur_main" = "$old_main" ] && [ "$cur_cat" = "$old_cat" ] && [ "$cur_run" = "$old_run" ] && [ "$cur_dns" = "$old_dns" ]; then
					if ( FSS_HOST_VERBOSE_LOG=0; txn_verify applied local ); then
						! type apply_progress >/dev/null 2>&1 || apply_progress unchanged || :
						dbus set ss_basic_status=1 || exit 1
						host_start_aux 0
						echo_date "没有检测到配置更改，已跳过插件重启。"
						exit 0
					fi
				elif [ -n "$old_run" ] && [ -n "$old_dns" ] && [ "$cur_main" = "$old_main" ] && [ "$cur_cat" = "$old_cat" ] && [ "$cur_run" = "$old_run" ] && [ "$cur_dns" != "$old_dns" ]; then
					if ( FSS_HOST_VERBOSE_LOG=0; txn_verify applied local ); then
						! type apply_progress >/dev/null 2>&1 || apply_progress dns "正在生成并热重载 DNS 服务" || :
						if ( FSS_HOST_VERBOSE_LOG=0; host_engine dns-reload "$ingress" ); then
							host_save_sig "$cur_sig"
							dbus set ss_basic_status=1 || exit 1
							host_start_aux 0
							echo_date "✅ DNS 配置已热重载（代理核心与防火墙规则未中断）。"
							exit 0
						fi
						echo_date "⚠️ DNS 热重载未通过核验，已保留原 DNS 运行状态，请检查 DNS 上游设置。"
						exit 1
					fi
				elif [ -n "$old_run" ] && [ -n "$old_dns" ] && [ "$cur_main" != "$old_main" ] && [ "$cur_cat" = "$old_cat" ] && [ "$cur_run" = "$old_run" ] && [ "$cur_dns" = "$old_dns" ]; then
					main_only=1
					! type apply_progress >/dev/null 2>&1 || apply_progress shunt "正在核对主节点配置" || :
				fi
			fi
		fi
	fi
	local will_full_refresh=0 pdir="${profile_root:-/var/run/fancyss-profile}"
	if [ "$main_only" != 1 ] && { [ "$action" = restart ] || [ "${FSS_GLOBAL_APPLY:-0}" = 1 ] || [ ! -s /tmp/fancyss-host/active ]; }; then
		will_full_refresh=1
	fi
	if [ "$will_full_refresh" = 1 ]; then
		[ ! -f "$pdir/catalog.event" ] || mv -f "$pdir/catalog.event" "$pdir/catalog.processing" 2>/dev/null || :
	elif fss_catalog_drain; then
		rm -f "$pdir/view.cache" 2>/dev/null || :
	else
		local blocked_detail=""
		if [ -s "$txn_work/catalog.reply" ] && jq -e '.status=="blocked"' "$txn_work/catalog.reply" >/dev/null 2>&1 &&
			txn_action load applied >"$txn_work/drain.prior" 2>/dev/null; then
			blocked_detail=$(host_report_blocked "$txn_work/catalog.reply" "$txn_work/drain.prior")
			echo_date "节点或规则库有冲突（${blocked_detail}），继续使用已核验的运行版，请前往【高级分流】修复失效引用。"
		else
			echo_date "节点或规则库有冲突，继续使用已核验的运行版。"
		fi
	fi
	if [ "$action" = restart ] || [ "${FSS_GLOBAL_APPLY:-0}" = 1 ] || [ ! -s /tmp/fancyss-host/active ];then
		rm -f /tmp/fancyss-host/.prep_rc 2>/dev/null || :
		if [ "$runtime_changed" = 1 ]; then
			host_refresh_settings "$action" 0 1 || {
				if host_shutdown_for_incompatible_xray; then exit 1; fi
				local _ref_rc=0
				[ -r /tmp/fancyss-host/.prep_rc ] && read -r _ref_rc </tmp/fancyss-host/.prep_rc 2>/dev/null || _ref_rc=0
				rm -f /tmp/fancyss-host/.prep_rc 2>/dev/null || :
				if [ ! -s /tmp/fancyss-host/active ] || [ "$_ref_rc" = 2 ] || [ "$_ref_rc" = 3 ]; then
					host_suspend_on_failure "$action" "$ingress" "$_ref_rc"
				else
					local _fail_reason=""
					_fail_reason=$(host_read_fail 2>/dev/null || true)
					host_restore_dbus_from_applied
					[ "$host_banner_shown" != 1 ] || host_start_aux 1
					echo_date "无法核验主节点或当前策略${_fail_reason:+（${_fail_reason}）}，未发布修改。"
				fi
				exit 1
			}
		else
			host_refresh_settings "$action" "$main_only" 0 || {
				if host_shutdown_for_incompatible_xray; then exit 1; fi
				local _ref_rc=0
				[ -r /tmp/fancyss-host/.prep_rc ] && read -r _ref_rc </tmp/fancyss-host/.prep_rc 2>/dev/null || _ref_rc=0
				rm -f /tmp/fancyss-host/.prep_rc 2>/dev/null || :
				if [ ! -s /tmp/fancyss-host/active ] || [ "$_ref_rc" = 2 ] || [ "$_ref_rc" = 3 ]; then
					host_suspend_on_failure "$action" "$ingress" "$_ref_rc"
				else
					local _fail_reason=""
					_fail_reason=$(host_read_fail 2>/dev/null || true)
					host_restore_dbus_from_applied
					[ "$host_banner_shown" != 1 ] || host_start_aux 1
					echo_date "无法核验主节点或当前策略${_fail_reason:+（${_fail_reason}）}，未发布修改。"
				fi
				exit 1
			}
		fi
		[ "$will_full_refresh" != 1 ] || rm -f "$pdir/catalog.processing" "$pdir/view.cache" 2>/dev/null || :
		if [ "$settings_applied" = 1 ];then
			host_clear_suspended
			dbus set ss_basic_status=1 || {
				host_record_fail "写入状态" "更新 DBus 运行状态（ss_basic_status=1）失败"
				host_suspend_on_failure "$action" "$ingress" 0
				exit 1
			}
			host_save_sig "$cur_sig"
			if [ "$catalog_hot" = 1 ]; then
				host_start_aux 0
				echo_date "已通过 Xray 热重载更新运行配置（Tier ${catalog_tier}，Xray 进程未中断）。"
			else
				host_sync_dnsmasq start
				host_check_frn_ip
				host_check_ipv6_defer_watcher
				host_sync_cron start
				host_post_start_hooks
				echo_date "启动状态检测与WebSocket服务..."
				host_start_aux 1
				[ "$host_banner_shown" != 1 ] || host_footer start
			fi
			exit 0
		fi
	fi
	if [ "$action" = apply ] && [ "${FSS_GLOBAL_APPLY:-0}" = 1 ] && [ "${FSS_FORCE_RESTART:-0}" != 1 ]; then
		if [ -s /tmp/fancyss-host/active ] && [ "$runtime_changed" = 0 ] && ( FSS_HOST_VERBOSE_LOG=0; txn_verify applied local ); then
			host_save_sig "$cur_sig"
			! type apply_progress >/dev/null 2>&1 || apply_progress unchanged || :
			dbus set ss_basic_status=1 || exit 1
			host_start_aux 0
			echo_date "没有检测到配置更改，已跳过插件重启。"
			exit 0
		fi
		action=restart
	fi
	case "$action" in
	start|start_nat|apply)
		if ( FSS_HOST_VERBOSE_LOG=0; txn_verify applied ); then
			host_clear_suspended
			host_save_sig
			echo_date "【科学上网】运行状态核验通过，继续保持当前服务运行。"
			dbus set ss_basic_status=1 || exit 1
			host_start_aux 0
			exit 0
		fi ;;
	esac
	! type apply_progress >/dev/null 2>&1 || apply_progress full "正在重启科学上网服务" || :
	if [ -s /tmp/fancyss-host/active ]; then
		host_banner restart
		host_pre_stop_hooks
		host_stop_aux 1
	else
		host_banner start
	fi
	local _main_prep_rc=0
	host_prepare_system || _main_prep_rc=$?
	if [ "$_main_prep_rc" != 0 ]; then
		host_suspend_on_failure "$action" "$ingress" "$_main_prep_rc"
		exit 1
	fi
	if txn_host_restore && txn_verify applied; then
		echo_date "✅ 运行核验通过，正在同步系统服务与状态..."
		host_clear_suspended
		host_sync_dnsmasq start
		host_save_sig
		dbus set ss_basic_status=1 || {
			host_record_fail "写入状态" "更新 DBus 运行状态（ss_basic_status=1）失败"
			host_suspend_on_failure "$action" "$ingress" 0
			exit 1
		}
		host_check_frn_ip
		host_check_ipv6_defer_watcher
		host_sync_cron start
		host_post_start_hooks
		echo_date "启动状态检测与WebSocket服务..."
		host_start_aux 1
		host_footer start
	else
		if host_shutdown_for_incompatible_xray; then
			exit 1
		fi
		host_suspend_on_failure "$action" "$ingress" 0
		exit 1
	fi
)
