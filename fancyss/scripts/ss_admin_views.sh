#!/bin/sh
admin_ws_snapshot() {
	local file="$1" prefix="$2"
	awk -v prefix="$prefix" 'BEGIN {print prefix "_BEGIN__"}
		{sub(/\r$/,""); chunk=chunk $0 "__FSS_NL__"}
		NR%64==0 {print prefix "_CHUNK__" chunk; chunk=""}
		END {if(chunk!="") print prefix "_CHUNK__" chunk; print prefix "_END__"}' "$file"
}

# Keep the cursor inside the socket process. Each bounded read (including the
# next update on an already-open socket) needs a new firmware HTTP authorization.
follow_updates() {
	local file="$1" stream="$2" prefix="$3" inode lines from updates
	if [ -n "$FSS_WS_CURSOR" ] && [ -x /koolshare/bin/webtestctl ]; then
		/koolshare/bin/webtestctl follow \
			--file "$file" --stream "$stream" --prefix "$prefix" \
			--view "$view" --cursor-file "$FSS_WS_CURSOR" && return 0
	fi
	inode=$(ls -i "$stream" 2>/dev/null | awk '{print $1}')
	lines=0
	[ ! -f "$stream" ] || lines=$(wc -l <"$stream")
	if [ "$view" != "$previous_view" ] || [ "$inode" != "$previous_inode" ] || [ "$lines" -lt "$previous_lines" ]; then
		if [ -f "$file" ]; then admin_ws_snapshot "$file" "$prefix"; fi
	elif [ "$lines" -gt "$previous_lines" ]; then
		from=$((previous_lines+1))
		sed -n "${from},${lines}p" "$stream" | while IFS= read -r updates; do
			if [ "$updates" = 'refresh>snapshot' ] && [ "$view" = test-live ]; then
				[ ! -f "$file" ] || admin_ws_snapshot "$file" "$prefix"
			else
				printf '%s\n' "$updates"
			fi
		done
	fi
	previous_inode=$inode; previous_lines=$lines
}

fss_plugin_uptime_seconds() {
	[ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] || { printf '%s' "-1"; return 0; }
	local now_up="" start_up="" proc="" pid="" ticks="" hz="" start_ts="" now_ts="" diff=""
	read -r now_up _ </proc/uptime 2>/dev/null || now_up=""
	now_up=${now_up%%.*}
	if [ -n "$now_up" ] && [ -s /tmp/fancyss-host/start_uptime ]; then
		read -r start_up </tmp/fancyss-host/start_uptime 2>/dev/null || start_up=""
		start_up=${start_up%%.*}
		case "$start_up" in
		''|*[!0-9]*) ;;
		*)
			if [ "$now_up" -ge "$start_up" ] 2>/dev/null; then
				printf '%s' "$((now_up - start_up))"
				return 0
			fi
			;;
		esac
	fi
	if [ -n "$now_up" ]; then
		for proc in xray v2ray ss-redir ssr-redir trojan hysteria2 tuic-client naive anytls-client; do
			pid=$(pidof "$proc" 2>/dev/null | awk '{print $1}')
			[ -n "$pid" ] && [ -r "/proc/$pid/stat" ] && break
			pid=""
		done
		if [ -n "$pid" ]; then
			ticks=$(awk -F ') ' '{split($2,a," "); print a[20]; exit}' "/proc/$pid/stat" 2>/dev/null)
			hz=$(getconf CLK_TCK 2>/dev/null | sed -n '1p')
			[ -n "$hz" ] || hz=100
			case "$ticks" in
			''|*[!0-9]*) ;;
			*)
				diff=$((now_up - ticks / hz))
				[ "$diff" -ge 0 ] 2>/dev/null || diff=0
				printf '%s' "$diff"
				return 0
				;;
			esac
		fi
	fi
	start_ts=$(dbus get ss_basic_start_ts 2>/dev/null)
	now_ts=$(date +%s 2>/dev/null)
	case "$start_ts:$now_ts" in
	:*|*:|*[!0-9:]*) ;;
	*)
		if [ "$start_ts" -ge 1577836800 ] && [ "$now_ts" -ge "$start_ts" ] 2>/dev/null; then
			printf '%s' "$((now_ts - start_ts))"
			return 0
		fi
		;;
	esac
	printf '%s' "-1"
}

fss_tailscale_peers_view() {
	local force="${1:-0}" dir="/var/run/fancyss-profile" cache="/var/run/fancyss-profile/tailscale_peers.cache"
	local ttl=3600 now="" cache_ok=0 peers="[]"
	if [ ! -x /koolshare/bin/tailscale ] || ! pidof tailscaled >/dev/null 2>&1; then
		printf '{"ok":true,"running":false,"cached":false,"peers":[]}\n'
		return 0
	fi
	if [ -d "$dir" ] && [ ! -L "$dir" ] &&
		ls -nd "$dir" 2>/dev/null | awk '$1=="drwx------" && $3==0{ok=1}END{exit !ok}'; then
		cache_ok=1
	fi
	read -r now _ </proc/uptime 2>/dev/null || now=""
	now=${now%%.*}
	if [ "$force" != "1" ] && [ "$cache_ok" = "1" ] && [ -s "$cache" ] && [ ! -L "$cache" ]; then
		case "$now" in
		''|*[!0-9]*) ;;
		*)
			if jq -ce --argjson now "$now" --argjson ttl "$ttl" \
				'select(.v==2 and (.at|type)=="number" and $now >= .at and ($now - .at) < $ttl and (.peers|type)=="array") | {ok:true,running:true,cached:true,peers:.peers}' \
				"$cache" 2>/dev/null; then
				return 0
			fi
			;;
		esac
	fi
	peers=$(/koolshare/bin/tailscale status --json 2>/dev/null |
		jq -ce '[.Peer // {} | to_entries[].value |
			((.DNSName // "") | split(".")[0]) as $dns |
			(.HostName // "") as $hn |
			{name:(if ($dns|length)>0 then $dns else $hn end),
			 hostName:$hn,
			 ip:((.TailscaleIPs // []) | map(select(contains(":") | not)) | .[0] // ""),
			 online:(.Online == true), os:(.OS // ""), source:"tailscale"} |
			select(.ip != "")] | sort_by((if .online then 0 else 1 end), (.name | ascii_downcase))' 2>/dev/null) || peers="[]"
	[ -n "$peers" ] || peers="[]"
	if [ "$cache_ok" = "1" ]; then
		case "$now" in
		''|*[!0-9]*) ;;
		*)
			(umask 077; jq -cn --argjson at "$now" --argjson p "$peers" '{v:2,at:$at,peers:$p}' >"$cache.tmp.$$" 2>/dev/null &&
				mv -f "$cache.tmp.$$" "$cache" 2>/dev/null || rm -f "$cache.tmp.$$" 2>/dev/null) ;;
		esac
	fi
	jq -cn --argjson p "$peers" '{ok:true,running:true,cached:false,peers:$p}'
}

fss_ws_json() {
	if [ "${FSS_WS_MODE:-0}" != 1 ]; then
		"$@"
		return $?
	fi
	"$@" | base64 | awk '{
		gsub(/[ \t\r\n]/, "")
		s = s $0
		while (length(s) >= 768) {
			print "__FSS_B64__ " substr(s, 1, 768)
			fflush()
			s = substr(s, 769)
			n++
		}
	} END {
		if (length(s)) {
			print "__FSS_B64__ " s
			fflush()
			n++
		}
		if (!n) exit 1
	}'
}

fss_ws_json_gz() {
	if [ "${FSS_WS_MODE:-0}" != 1 ] || ! type gzip >/dev/null 2>&1; then
		fss_ws_json "$@"
		return $?
	fi
	"$@" | gzip -c 2>/dev/null | base64 | awk '{
		gsub(/[ \t\r\n]/, "")
		s = s $0
		while (length(s) >= 768) {
			print "__FSS_B64GZ__ " substr(s, 1, 768)
			fflush()
			s = substr(s, 769)
			n++
		}
	} END {
		if (length(s)) {
			print "__FSS_B64GZ__ " s
			fflush()
			n++
		}
		if (!n) exit 1
	}'
}

fss_dbus_http_get_file() {
	local prefix="$1" out="$2"
	curl -fsS --noproxy '*' --max-time 15 "http://127.0.0.1:3030/_api/${prefix}" >"$out" 2>/dev/null || return 1
	[ -s "$out" ] || { printf '{"result":[{}]}' >"$out"; return 0; }
	case "$(head -c 1 "$out" 2>/dev/null)" in
	'{'|'[') return 0 ;;
	*) return 1 ;;
	esac
}

fss_dbus_bundle_raw() (
	local kind="$1" d="/tmp/.fss_dbus_$$" rc=0
	umask 077
	rm -rf "$d" 2>/dev/null || :
	mkdir -p "$d" || exit 1
	trap 'rm -rf "$d" 2>/dev/null || :' INT TERM HUP
	if [ "$kind" = "dbus-bundle" ]; then
		if fss_dbus_http_get_file ss "$d/ss"; then
			fss_dbus_http_get_file fss_data "$d/fd" || printf '{"result":[{}]}' >"$d/fd"
			fss_dbus_http_get_file fss_node "$d/fn" || printf '{"result":[{}]}' >"$d/fn"
			fss_dbus_http_get_file ss_subprof_ "$d/sp" || printf '{"result":[{}]}' >"$d/sp"
			printf '{"ss":'
			cat "$d/ss"
			printf ',"fss_data":'
			cat "$d/fd"
			printf ',"fss_node":'
			cat "$d/fn"
			printf ',"ss_subprof":'
			cat "$d/sp"
			printf '}\n'
		else
			rc=1
		fi
	else
		if fss_dbus_http_get_file fss_data "$d/fd" && fss_dbus_http_get_file fss_node "$d/fn"; then
			fss_dbus_http_get_file ss_subprof_ "$d/sp" || printf '{"result":[{}]}' >"$d/sp"
			printf '{"fss_data":'
			cat "$d/fd"
			printf ',"fss_node":'
			cat "$d/fn"
			printf ',"ss_subprof":'
			cat "$d/sp"
			printf '}\n'
		else
			rc=1
		fi
	fi
	rm -rf "$d" 2>/dev/null || :
	exit "$rc"
)

fss_dbus_get_raw() {
	local prefix="$1"
	curl -fsS --noproxy '*' --max-time 15 "http://127.0.0.1:3030/_api/${prefix}" 2>/dev/null
}

fss_airport_dns_view() {
	local idx="/koolshare/configs/fancyss/airport_special.list"
	local en="" dns_plan="" active_slot="" rdir="/tmp" aid="" conf="" dfile="" dom_cnt=0 en_bool=false
	en=$(dbus get ss_basic_enable 2>/dev/null || echo 0)
	[ "$en" = "1" ] && en_bool=true
	dns_plan=$(dbus get ss_basic_dns_plan 2>/dev/null || echo 1)
	[ "$dns_plan" = "2" ] && dns_plan="smartdns" || dns_plan="chinadns-ng"
	if [ -s /tmp/fancyss-host/active ]; then
		read -r active_slot </tmp/fancyss-host/active 2>/dev/null || active_slot=""
		case "$active_slot" in
		a|b) [ -d "/tmp/fancyss-host/$active_slot/airport" ] && rdir="/tmp/fancyss-host/$active_slot/airport" ;;
		esac
	fi
	{
		if [ -s "$idx" ]; then
			while IFS= read -r aid; do
				aid=$(printf '%s' "$aid" | tr -d '\r\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
				[ -n "$aid" ] || continue
				case "$aid" in \#*|*/*|*..*) continue ;; esac
				conf="/koolshare/configs/fancyss/${aid}.conf"
				[ -f "$conf" ] && [ ! -L "$conf" ] || continue
				dom_cnt=0
				dfile="$rdir/ss_node_domains_airport_${aid}.txt"
				if [ ! -s "$dfile" ] && [ "$rdir" != "/tmp" ] && [ -s "/tmp/ss_node_domains_airport_${aid}.txt" ]; then
					dfile="/tmp/ss_node_domains_airport_${aid}.txt"
				fi
				if [ -s "$dfile" ]; then
					dom_cnt=$(wc -l <"$dfile" 2>/dev/null | tr -d ' ')
					case "$dom_cnt" in ''|*[!0-9]*) dom_cnt=0 ;; esac
				fi
				jq -Rsc --arg aid "$aid" --argjson doms "${dom_cnt:-0}" --argjson enabled "$en_bool" '
					def parse_proto:
						if startswith("https://") then "DoH"
						elif startswith("quic://") then "DoQ"
						elif startswith("tls://") then "DoT"
						elif startswith("tcp://") then "TCP"
						elif startswith("udp://") then "UDP"
						else "UDP" end;
					split("\n")
					| map(gsub("\r"; "") | gsub("^\\s+|\\s+$"; ""))
					| map(select(length > 0 and (startswith("#") | not)))
					| reduce .[] as $line ({
						airportIdentity: $aid,
						airportLabel: $aid,
						profileId: "",
						payloadKind: "",
						extractor: "",
						preferredDnsPlan: "smartdns",
						upstreams: [],
						policies: [],
						activeNodeDomains: $doms,
						active: ($enabled and ($doms > 0))
					};
						if ($line | startswith("airport_identity=")) then
							($line | sub("^airport_identity="; "")) as $v | if ($v|length) > 0 then .airportIdentity = $v else . end
						elif ($line | startswith("airport_label=")) then
							($line | sub("^airport_label="; "")) as $v | if ($v|length) > 0 then .airportLabel = $v else . end
						elif ($line | startswith("profile_id=")) then
							.profileId = ($line | sub("^profile_id="; ""))
						elif ($line | startswith("payload_kind=")) then
							.payloadKind = ($line | sub("^payload_kind="; ""))
						elif ($line | startswith("extractor=")) then
							.extractor = ($line | sub("^extractor="; ""))
						elif ($line | startswith("preferred_dns_plan=")) then
							($line | sub("^preferred_dns_plan="; "")) as $v | if ($v|length) > 0 then .preferredDnsPlan = $v else . end
						elif ($line | startswith("policy=")) then
							($line | sub("^policy="; "") | split("|")) as $p |
							if ($p | length) >= 2 and ($p[0] | length) > 0 and ($p[1] | length) > 0 then
								($p[1:] | join("|")) as $u |
								.policies += [{pattern: $p[0], upstream: $u, proto: ($u | parse_proto)}]
							else . end
						elif ($line | test("^[A-Za-z0-9_]+=")) then .
						else
							.upstreams += [{raw: $line, proto: ($line | parse_proto)}]
						end
					)
				' "$conf" 2>/dev/null
			done < "$idx"
		fi
	} | jq -cs --arg dnsPlan "$dns_plan" --argjson enabled "$en_bool" '
		{ok: true, pluginEnabled: $enabled, dnsPlan: $dnsPlan, items: .}
	'
}

fss_admin_show_view_json_raw() {
	case "$1" in
	shunt-node-refs|shunt-preset-refs)
		. /koolshare/scripts/ss_shunt_catalog.sh || return 1
		if [ "$1" = shunt-node-refs ]; then
			local identity
			identity=$(/koolshare/bin/node-tool node2json --ids "$2" --format json |
				jq -er 'select(length==1)|.[0]._identity|select(type=="string" and length>0)') || return 1
			fss_catalog_usage node "$2" "$identity"
		else
			fss_catalog_usage preset "$2"
		fi ;;
	shunt-host)
		local store=/koolshare/configs/fancyss/shunt-ledger mode=protected up_sec=-1
		local en="" rstate="stopped" scode="" sreason="" ssince=0 active_slot="" wf="" wpid=""
		if [ -f "$store/archive.json" ] && [ ! -L "$store" ] && [ ! -L "$store/archive.json" ];then
			mode=managed
		fi
		en=$(dbus get ss_basic_enable 2>/dev/null || echo 0)
		if [ "$en" = "1" ]; then
			if [ -s /tmp/fancyss-host/active ]; then
				read -r active_slot </tmp/fancyss-host/active 2>/dev/null || active_slot=""
				wf="/tmp/fancyss-host/$active_slot/core.worker"
				if [ -n "$active_slot" ] && [ -r "$wf" ]; then
					read -r wpid _ <"$wf" 2>/dev/null || wpid=""
					case "$wpid" in ''|*[!0-9]*) wpid="" ;; esac
					if [ -n "$wpid" ] && kill -0 "$wpid" 2>/dev/null; then
						rstate="running"
					fi
				fi
			fi
			if [ "$rstate" = "running" ]; then
				up_sec=$(fss_plugin_uptime_seconds)
			else
				rstate="suspended"
				up_sec=-1
				if [ -r /tmp/fancyss-host/suspended ]; then
					IFS="$(printf '\t')" read -r scode ssince sreason </tmp/fancyss-host/suspended 2>/dev/null || true
				fi
				case "$ssince" in ''|*[!0-9]*) ssince=0 ;; esac
				[ -n "$scode" ] || scode="service_stopped"
				[ -n "$sreason" ] || sreason="插件开关已开启，但后台代理核心未运行，等待恢复或请点击立即重试"
			fi
		fi
		jq -cn \
			--arg mode "$mode" \
			--argjson up "${up_sec:--1}" \
			--arg rstate "$rstate" \
			--arg scode "$scode" \
			--arg sreason "$sreason" \
			--argjson ssince "${ssince:-0}" \
			'{"bridgeVersion":2,"profileSchemaVersion":2,"revision":"s06.1","mode":$mode,"uptimeSeconds":$up,"runtimeState":$rstate,"suspendCode":$scode,"suspendReason":$sreason,"suspendSince":$ssince}' ;;
	shunt-monitor) /bin/sh /koolshare/scripts/ss_shunt_stats.sh monitor ;;
	lan-clients) /bin/sh /koolshare/scripts/ss_lan_clients.sh view 0 ;;
	lan-clients-refresh) /bin/sh /koolshare/scripts/ss_lan_clients.sh view 1 ;;
	tailscale-peers) fss_tailscale_peers_view 0 ;;
	tailscale-peers-refresh) fss_tailscale_peers_view 1 ;;
	wan-dns)
		. /koolshare/scripts/ss_wan.sh
		fss_wan_refresh
		printf '%s\n' "$FSS_WAN_DNS" | jq -Rsc 'split("\n") | map(select(length>0))'
		;;
	wan-dns-slots)
		. /koolshare/scripts/ss_wan.sh
		fss_wan_refresh
		jq -cn --arg wan "$FSS_WAN_DNS" --arg v6 "$FSS_WAN_DNS6" '
			($wan|split("\n")) as $w | ($v6|split("\n")) as $v |
			{"1":($w[0]//""),"2":($w[1]//""),v6_1:($v[0]//""),v6_2:($v[1]//"")}' ;;
	airport-dns) fss_airport_dns_view ;;
	rule-summary) jq -ce '(.date // "") as $d | {
		date:$d,
		generated_at:(.generated_at // 0),
		dat:(.dat // {}),
		site:(.site // {}),
		ip:(.ip // {}),
		gfwlist:{date:$d,count:(.site.gfw.total // 0)},
		chnlist:{date:$d,count:(.site.cn.total // 0)},
		chnroute:{date:$d,count:(.ip.cn.ipv4 // 0),count_ip:(.ip.cn.ipv4_ips // 0)}
	}' /koolshare/ss/rules_ng2/meta/rule_counts.json ;;
	smartdns-cache) /bin/sh /koolshare/scripts/ss_smartdns_cache.sh view ;;
	chinadns-cache) /bin/sh /koolshare/scripts/ss_chinadns_cache.sh view ;;
	log-runtime-status) /bin/sh /koolshare/scripts/ss_runtime_log.sh status ;;
	update-check) /bin/sh /koolshare/scripts/ss_update.sh check 0 ;;
	update-check-refresh) /bin/sh /koolshare/scripts/ss_update.sh check 1 ;;
	process-lite) /bin/sh /koolshare/scripts/ss_proc_status.sh json lite ;;
	process-net) /bin/sh /koolshare/scripts/ss_proc_status.sh json net ;;
	process-probe) /bin/sh /koolshare/scripts/ss_proc_status.sh json probe ;;
	esac
}

fss_admin_show_view() {
	local data=/tmp/upload
	case "$1" in
	ping) echo ws_ok ;;
	dbus-bundle|dbus-fss)
		if [ "${2:-}" = gz ]; then
			fss_ws_json_gz fss_dbus_bundle_raw "$1"
		else
			fss_ws_json fss_dbus_bundle_raw "$1"
		fi ;;
	dbus-get)
		if [ "${3:-}" = gz ]; then
			fss_ws_json_gz fss_dbus_get_raw "$2"
		else
			fss_ws_json fss_dbus_get_raw "$2"
		fi ;;
	shunt-node-refs|shunt-preset-refs|shunt-host|shunt-monitor|lan-clients|lan-clients-refresh|tailscale-peers|tailscale-peers-refresh|wan-dns|wan-dns-slots|airport-dns|rule-summary|update-check|update-check-refresh|smartdns-cache|chinadns-cache|log-runtime-status|process-lite|process-net|process-probe)
		fss_ws_json fss_admin_show_view_json_raw "$@" ;;
	status) /bin/sh /koolshare/scripts/ss_status.sh ws 2>/dev/null ;;
	status-native)
		if [ -S /tmp/status-tool.sock ] && [ -x /koolshare/bin/statusctl ]; then
			/koolshare/bin/statusctl --socket-path /tmp/status-tool.sock probe-once 2>/dev/null && return 0
		fi
		/bin/sh /koolshare/scripts/ss_status.sh ws 2>/dev/null ;;
	status-cache)
		local payload
		[ -s "$data/ss_status_front.txt" ] || return 0
		IFS= read -r payload <"$data/ss_status_front.txt" || [ -n "$payload" ] || return 0
		printf '%s\n' "$payload" ;;
	process) /bin/sh /koolshare/scripts/ss_proc_status.sh ws ;;
	shunt) /bin/sh /koolshare/scripts/ss_shunt_stats.sh ws ;;
	apply-result)
		[ ! -f "/var/run/fancyss-apply-results/$2" ] || cat "/var/run/fancyss-apply-results/$2" ;;
	apply-log)
		[ ! -f "/var/run/fancyss-apply-results/logs/$2" ] || cat "/var/run/fancyss-apply-results/logs/$2" ;;
	apply-stream)
		local res_file="/var/run/fancyss-apply-results/$2"
		local log_file="/var/run/fancyss-apply-results/logs/$2"
		local last_state="" state="" sent=0 lines=0 from=0 tick=0
		_flush_apply_logs() {
			[ -f "$log_file" ] || return 0
			lines=$(wc -l <"$log_file" 2>/dev/null || echo 0)
			lines=${lines##* }
			if [ "${lines:-0}" -gt "$sent" ]; then
				from=$((sent+1))
				sed -n "${from},${lines}p" "$log_file" 2>/dev/null | while IFS= read -r line; do
					printf '__FSS_APPLY_LOG__ %s\n' "$line"
				done
				sent=$lines
			fi
		}
		while [ "$tick" -lt 2400 ]; do
			_flush_apply_logs
			if [ -f "$res_file" ]; then
				IFS= read -r state <"$res_file" 2>/dev/null || state=""
				case "$state" in
				ok\ *|error\ *)
					_flush_apply_logs
					if [ -n "$state" ] && [ "$state" != "$last_state" ]; then
						printf '__FSS_APPLY_STATE__ %s\n' "$state"
					fi
					break
					;;
				esac
				if [ -n "$state" ] && [ "$state" != "$last_state" ]; then
					printf '__FSS_APPLY_STATE__ %s\n' "$state"
					last_state=$state
				fi
			fi
			tick=$((tick+1))
			usleep 100000 2>/dev/null || sleep 1
		done ;;
	log-plugin) [ ! -f "$data/ss_log.txt" ] || awk '{print}' "$data/ss_log.txt" ;;
	log-subscribe) [ ! -f "$data/ss_subscribe_log.txt" ] || awk '{print}' "$data/ss_subscribe_log.txt" ;;
	log-xray) /bin/sh /koolshare/scripts/ss_runtime_log.sh read xray ;;
	log-chinadns) /bin/sh /koolshare/scripts/ss_runtime_log.sh read chinadns ;;
	log-smartdns-audit) /bin/sh /koolshare/scripts/ss_runtime_log.sh read smartdns-audit ;;
	log-smartdns-error) /bin/sh /koolshare/scripts/ss_runtime_log.sh read smartdns-error ;;
	log-vnode) /bin/sh /koolshare/scripts/ss_runtime_log.sh read vnode ;;
	test-cache) [ ! -f "$data/webtest.txt" ] || cat "$data/webtest.txt" ;;
	test-backup) [ ! -f "$data/webtest_bakcup.txt" ] || cat "$data/webtest_bakcup.txt" ;;
	test-live) follow_updates "$data/webtest.txt" "$data/webtest.stream" __FSS_WEBTEST_SNAPSHOT ;;
	log-import) [ ! -f "$data/ss_import_$2.log" ] || awk '{print}' "$data/ss_import_$2.log" ;;
	log-dns)
		local df=""
		case "$2" in
		1) df="$data/dns_cdn.txt" ;;
		2) df="$data/dns_cdn_apple.txt" ;;
		3) df="$data/dns_cdn_google.txt" ;;
		4) df="$data/dns_gfwlist.txt" ;;
		5) df="$data/dns_cdn_china.txt" ;;
		6) df="$data/dns_dig_result.txt" ;;
		*) return 1 ;;
		esac
		[ ! -f "$df" ] || awk '{print}' "$df" ;;
	test-node)
		if [ -f "$data/webtest.txt" ]; then
			_lock_alive=0
			if [ -f /tmp/webtest.single.lock ]; then
				IFS= read -r _lpid </tmp/webtest.single.lock 2>/dev/null || _lpid=""
				case "$_lpid" in ''|*[!0-9]*) _lpid="" ;; esac
				[ -n "$_lpid" ] && kill -0 "$_lpid" 2>/dev/null && _lock_alive=1
			fi
			awk -F '>' -v n="$2" -v alive="$_lock_alive" '
				$1 == n { v = $0; stopped = 0; next }
				$1 == "stop" { if (v != "") stopped = 1 }
				END {
					if (v != "") print v
					if (stopped == 1 && alive == 0) print "stop>stop"
				}
			' "$data/webtest.txt"
		fi
		;;
	esac
}

# A single finite private response, bound to this controller and nonce.
# Emit <= 768-char Base64 DATA lines with fflush() so every line stays below
# libc BUFSIZ (1024) and PIPE_BUF (4096) and lands in ws-tool with its trailing
# newline intact, preventing mid-line frame flushes on multi-chunk payloads.
fss_profile_view() {
	local file="$1" id="$2" want_gz="${3:-0}" sum bytes payload="$1" tag="PROFILE-RESULT" gzfile=""
	[ -s "$file" ] && [ ! -L "$file" ] || return 1
	bytes=$(wc -c <"$file" | tr -d ' ') || return 1
	[ "$bytes" -gt 0 ] && [ "$bytes" -le 8388608 ] || return 1
	if [ "$want_gz" = 1 ] && [ "$bytes" -gt 2048 ] && type gzip >/dev/null 2>&1; then
		gzfile="${file}.gz.$$"
		if gzip -c "$file" >"$gzfile" 2>/dev/null && [ -s "$gzfile" ]; then
			local gzbytes
			gzbytes=$(wc -c <"$gzfile" | tr -d ' ') || gzbytes=0
			if [ "$gzbytes" -gt 0 ] && [ "$gzbytes" -lt "$bytes" ]; then
				payload=$gzfile
				bytes=$gzbytes
				tag="PROFILE-RESULT-GZ"
			else
				rm -f "$gzfile" 2>/dev/null || :
				gzfile=""
			fi
		else
			rm -f "$gzfile" 2>/dev/null || :
			gzfile=""
		fi
	fi
	sum=$("$profile_tool" shunt-digest --stdin <"$payload") && fss_profile_hash "$sum" || {
		[ -z "$gzfile" ] || rm -f "$gzfile" 2>/dev/null || :
		return 1
	}
	printf '%s %s %s %s\n' "$tag" "$id" "$bytes" "$sum"
	base64 <"$payload" | awk '{s=s $0;while(length(s)>=768){print "DATA " n+0 " " substr(s,1,768);fflush();s=substr(s,769);n++}} END{if(length(s)){print "DATA " n+0 " " s;fflush()}}'
	printf 'PROFILE-END %s\n' "$id"
	[ -z "$gzfile" ] || rm -f "$gzfile" 2>/dev/null || :
}
