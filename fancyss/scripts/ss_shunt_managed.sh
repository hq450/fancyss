#!/bin/sh
# Library only. Managed Xray outbound/routing live switch for ss_shunt_live.sh.
# Inputs are a trusted compiled Xray candidate and host-derived TestRoute checks.

hot_check_witnesses() {
	local inbound network port domain ip protocol target result allowed got
	[ -s "$1" ] || return 1
	while IFS='|' read -r inbound network port domain ip protocol target; do
		set -- routing-test-route --server "$XRAY_API_SERVER" --inbound-tag "$inbound" --network "$network" --port "$port"
		[ -z "$domain" ] || set -- "$@" --domain "$domain"
		[ -z "$ip" ] || set -- "$@" --ip "$ip"
		[ -z "$protocol" ] || set -- "$@" --protocol "$protocol"
		result=$(run "$XAPI_TOOL_BIN" "$@") || return 1
		case "$target" in
		@*:*)
			allowed="${target#*:}"
			got=$(printf '%s' "$result" | jq -er '.outbound_tag | strings | select(length>0)' 2>/dev/null) || {
				hot_log "试路由均衡组结果异常，入口 $inbound，$network/$port。"
				return 1
			}
			case ",$allowed," in
			*",$got,"*) ;;
			*)
				hot_log "试路由均衡组出口 $got 不在预期成员集合内，入口 $inbound，$network/$port。"
				return 1 ;;
			esac ;;
		*)
			[ "$result" = "{\"outbound_tag\":\"$target\"}" ] || {
				hot_log "试路由与预期不符，入口 $inbound，$network/$port。"
				return 1
			} ;;
		esac
	done <"$1"
}

# AddRule is a complete replacement. Stage ONLY a local, source-port-limited
# SOCKS probe in front of the old rules. No user ingress changes until curl
# has completed a real request on this handler. Each probe replaces the last.
hot_probe_port() {
	# Avoid both listeners and recently closed sockets, particularly on
	# consecutive retries after a lost response. A bind race fails closed.
	awk -v pid="$$" -v n="$1" '
		FILENAME==ARGV[1] {start=int(($1*100+pid+n*521)%26000);next}
		{split($2,addr,":"); used[toupper(addr[2])]=1}
		END {for(i=0;i<256;i++){
			p=33000+((start+i)%26000)
			if (!(sprintf("%04X",p) in used)) {print p; exit}
		}exit 1}' /proc/uptime /proc/net/tcp /proc/net/tcp6
}

hot_probe_tag() {
	local tag="$1" restore_checks="${2:-}" n="${3:-1}" socks="${4:-}" port status url="${ss_basic_furl:-}" answer
	case "$tag" in proxy[0-9]*) ;; *) return 1 ;; esac
	if [ -n "$(dbus get ss_basic_cn_nodes 2>/dev/null)" ] &&
		( KSROOT=/koolshare; . /koolshare/scripts/ss_node_common.sh && fss_cn_node_is_marked "${tag#proxy}" ); then
		url=$(dbus get ss_basic_curl 2>/dev/null)
		[ -n "$url" ] || url="http://connectivitycheck.platform.hicloud.com/generate_204"
		hot_log "出站 $tag 为已标记国内节点，改用国内测速网址进行连接检查。"
	fi
	[ -n "$url" ] || url=$(get_fancyss_default_furl) || return 1
	case "$url" in http://*|https://*) ;; *) return 1 ;; esac
	if [ -z "$socks" ]; then
		socks=$(jq -er '[.inbounds[]|select(.tag=="socks-in" and .protocol=="socks")|.port] |
			select(length==1)|.[0]|numbers|select(.>0 and .<=65535)' "$HOT_WORK/old.json") || return 1
	fi
	port=$(hot_probe_port "$n") || return 1
	jq -e --arg tag "$tag" --argjson p "$port" '
		.routing.rules = ([{type:"field",ruleTag:"fss_m__stage_probe",inboundTag:["socks-in"],
		sourceIP:["127.0.0.1/32"],sourcePort:$p,network:"tcp",outboundTag:$tag}] + .routing.rules)
	' "$HOT_WORK/old.json" >"$HOT_WORK/probe.json" || return 1
	touch "$HOT_WORK/routing" && hot_replace_rules "$HOT_WORK/probe.json" "" || return 1
	answer=$(run "$XAPI_TOOL_BIN" routing-test-route --server "$XRAY_API_SERVER" \
		--inbound-tag socks-in --source-ip 127.0.0.1 --source-port "$port" --port 80 --network tcp) || return 1
	[ "$answer" = "{\"outbound_tag\":\"$tag\"}" ] || return 1
	status=$(run "${HOT_CURL_BIN:-curl}" --noproxy '' --socks5-hostname "127.0.0.1:$socks" --local-port "$port" \
		--connect-timeout 3 --max-time 5 -s -o /dev/null -w '%{http_code}:%{local_port}' "$url") || {
		hot_log "出站 $tag 连接检查失败，curl 返回 $?。"
		return 1
	}
	case "$status" in 2[0-9][0-9]:"$port"|3[0-9][0-9]:"$port") ;; *) return 1 ;; esac
	hot_log "出站 $tag 已通过连接检查。"
}

hot_probe_added() {
	local tag n=0 socks=""
	[ -s "$HOT_WORK/added" ] || return 0
	if [ -s "$HOT_WORK/meta.env" ]; then
		. "$HOT_WORK/meta.env"
		socks="${hot_socks_port:-}"
	fi
	if [ -z "$socks" ] || [ "$socks" = 0 ]; then
		socks=$(jq -er '[.inbounds[]|select(.tag=="socks-in" and .protocol=="socks")|.port] |
			select(length==1)|.[0]|numbers|select(.>0 and .<=65535)' "$HOT_WORK/old.json") || return 1
	fi
	if [ -s "$HOT_WORK/skip.tags" ]; then
		while IFS= read -r tag; do
			[ -n "$tag" ] || continue
			hot_log "跳过仅作中继的出站 $tag 直连探测（将通过链式落地端到端验证）。"
		done <"$HOT_WORK/skip.tags"
	fi
	if [ -f "$HOT_WORK/probe.tags" ]; then
		while IFS= read -r tag; do
			[ -n "$tag" ] || continue
			case "$tag" in proxy[0-9]*) ;; *) return 1 ;; esac
			n=$((n+1))
			hot_probe_tag "$tag" "${1:-}" "$n" "$socks" || return 1
		done <"$HOT_WORK/probe.tags"
		return 0
	fi
	while IFS= read -r tag; do
		case "$tag" in proxy[0-9]*) ;; *) return 1 ;; esac
		n=$((n+1))
		hot_probe_tag "$tag" "${1:-}" "$n" "$socks" || return 1
	done <"$HOT_WORK/added"
}

hot_replace_outbounds() {
	local restore_checks="${1:-}" main_tag=""
	[ -s "$HOT_WORK/replace.tags" ] || return 0
	if [ -s "$HOT_WORK/meta.env" ]; then
		. "$HOT_WORK/meta.env"
		main_tag="${hot_main_tag:-}"
	fi
	[ -s "$HOT_WORK/replace.rev" ] || awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/replace.tags" >"$HOT_WORK/replace.rev" || return 1
	hot_managed_core || return 1
	cat "$HOT_WORK/replace.rev" >>"$HOT_WORK/replaced.removed" || return 1
	run "$XAPI_TOOL_BIN" handler-remove-outbound --server "$XRAY_API_SERVER" --tags-file "$HOT_WORK/replace.rev" >"$HOT_WORK/rep.rm.log" 2>&1 || return 1
	hot_managed_core || return 1
	[ -s "$HOT_WORK/rep.add.json" ] || jq -es '{outbounds:.}' "$HOT_WORK/replacements" >"$HOT_WORK/rep.add.json" || return 1
	cat "$HOT_WORK/replace.tags" >>"$HOT_WORK/replaced.added" || return 1
	hot_add_outbounds_rpc "$HOT_WORK/rep.add.json" "$HOT_WORK/rep.add.log" || return 1
	hot_log "已批量热更新出站（$(wc -l <"$HOT_WORK/replace.tags" | tr -d ' ') 个）。"
	[ -n "$main_tag" ] || main_tag=$(jq -r '[.routing.rules[] | select((.ruleTag//"") | IN("fss_socks_in","fss_current_main")) | .outboundTag][0] // empty' "$HOT_WORK/next.json" 2>/dev/null || true)
	if [ -n "$main_tag" ] && grep -Fxq "$main_tag" "$HOT_WORK/replace.tags" 2>/dev/null; then
		hot_probe_tag "$main_tag" "$restore_checks" 99 "${hot_socks_port:-}" || return 1
	fi
}

hot_managed_core() {
	local core
	core=$(hot_core_id) && [ -n "$core" ] && [ "$core" = "$managed_core" ]
}

hot_managed_prepare() {
	local candidate="$1" rc=0 file
	cp "$XRAY_CONFIG" "$HOT_WORK/old.json" || return 1
	hot_list_outbounds "$HOT_WORK/before.tags" || return 1
	run "${tool:-/koolshare/bin/node-tool}" shunt-hot-prepare \
		--old "$HOT_WORK/old.json" \
		--candidate "$candidate" \
		--live-tags "$HOT_WORK/before.tags" \
		--core "$managed_core" \
		--out-dir "$HOT_WORK" || rc=$?
	[ "$rc" = 0 ] || return "$rc"
	# Force validation for both forward and restore paths BEFORE any RPC
	# mutates the running instance. Unsupported typed rules require cold apply.
	for file in old next; do
		run "$XAPI_TOOL_BIN" routing-replace-rules --config "$HOT_WORK/$file.json" --dump-hex >/dev/null 2>&1 || return 2
	done
	hot_managed_core && hot_check_live_rules "$HOT_WORK/old.json" "$HOT_WORK/pre" || return 2
}

hot_managed_handlers() {
	hot_check_live_rules "$1" "" 1
}

hot_managed_restore() {
	local tag
	hot_managed_core || return 1
	# A failed replace may have removed old handlers or inserted new ones.
	if [ -s "$HOT_WORK/replaced.added" ]; then
		hot_list_outbounds "$HOT_WORK/rep.live" || return 1
		awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/replaced.added" >"$HOT_WORK/rep.undo.rm" || return 1
		while IFS= read -r tag; do
			[ -n "$tag" ] || continue
			grep -Fxq "$tag" "$HOT_WORK/rep.live" || continue
			run "$XAPI_TOOL_BIN" handler-remove-outbound --server "$XRAY_API_SERVER" --tag "$tag" >/dev/null 2>&1 || return 1
		done <"$HOT_WORK/rep.undo.rm"
	fi
	if [ -s "$HOT_WORK/replaced.removed" ]; then
		hot_list_outbounds "$HOT_WORK/remain" || return 1
		awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/replaced.removed" >"$HOT_WORK/rep.recreate" || return 1
		if jq -e --rawfile want "$HOT_WORK/rep.recreate" --rawfile have "$HOT_WORK/remain" '
			($have|split("\n")|map(select(length>0))) as $h |
			($want|split("\n")|map(select(length>0) | select(. as $t | ($h|index($t))==null))) as $need |
			(.outbounds|INDEX(.tag)) as $m |
			{outbounds: [$need[] | ($m[.] // error("missing_old_outbound"))]}
		' "$HOT_WORK/old.json" >"$HOT_WORK/restore.json"; then
			if jq -e '(.outbounds|length)>0' "$HOT_WORK/restore.json" >/dev/null; then
				hot_add_outbounds_rpc "$HOT_WORK/restore.json" "$HOT_WORK/restore.log" || return 1
			fi
		else
			return 1
		fi
	fi
	# A failed remove may have reached the API. Recreate only recorded old
	# handlers, in dependency order, before restoring any of their rules.
	if [ -s "$HOT_WORK/removing" ]; then
		hot_list_outbounds "$HOT_WORK/remain" || return 1
		awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/removing" >"$HOT_WORK/recreate" || return 1
		if jq -e --rawfile want "$HOT_WORK/recreate" --rawfile have "$HOT_WORK/remain" '
			($have|split("\n")|map(select(length>0))) as $h |
			($want|split("\n")|map(select(length>0) | select(. as $t | ($h|index($t))==null))) as $need |
			(.outbounds|INDEX(.tag)) as $m |
			{outbounds: [$need[] | ($m[.] // error("missing_old_outbound"))]}
		' "$HOT_WORK/old.json" >"$HOT_WORK/restore.json"; then
			if jq -e '(.outbounds|length)>0' "$HOT_WORK/restore.json" >/dev/null; then
				hot_add_outbounds_rpc "$HOT_WORK/restore.json" "$HOT_WORK/restore.log" || return 1
			fi
		else
			return 1
		fi
	fi
	if [ -f "$HOT_WORK/obs.updated" ]; then
		run "$XAPI_TOOL_BIN" observatory-update --server "$XRAY_API_SERVER" --config "$HOT_WORK/old.json" >/dev/null 2>&1 || return 1
	fi
	if [ -f "$HOT_WORK/routing" ]; then
		hot_replace_rules "$HOT_WORK/old.json" "$HOT_WORK/pre" || return 1
	fi
	hot_remove_added && hot_managed_handlers "$HOT_WORK/old.json" || return 1
	hot_copy "$HOT_WORK/old.json" "$XRAY_CONFIG" && hot_copy "$HOT_WORK/old.owned" "$HOT_STATE_DIR/managed.tags"
}

hot_managed_switch() {
	local hot_obs_changed=0 hot_obs_active=0
	if [ -s "$HOT_WORK/meta.env" ]; then
		. "$HOT_WORK/meta.env"
	fi
	hot_managed_core && hot_add_outbounds || return 1
	hot_probe_added "$HOT_WORK/pre" || return 1
	hot_managed_core && hot_replace_outbounds "$HOT_WORK/pre" || return 1
	if [ "${hot_obs_changed:-0}" = 1 ] && [ "${hot_obs_active:-0}" = 1 ]; then
		hot_managed_core && touch "$HOT_WORK/obs.updated" &&
			run "$XAPI_TOOL_BIN" observatory-update --server "$XRAY_API_SERVER" --config "$HOT_WORK/final.json" >/dev/null 2>&1 || return 1
	fi
	hot_managed_core && touch "$HOT_WORK/routing" &&
		hot_replace_rules "$HOT_WORK/next.json" "$HOT_WORK/post" || return 1
	if [ "${hot_obs_changed:-0}" = 1 ] && [ "${hot_obs_active:-0}" != 1 ]; then
		hot_managed_core && touch "$HOT_WORK/obs.updated" &&
			run "$XAPI_TOOL_BIN" observatory-update --server "$XRAY_API_SERVER" --config "$HOT_WORK/final.json" >/dev/null 2>&1 || return 1
	fi
	if [ -s "$HOT_WORK/retire" ]; then
		hot_managed_core && cat "$HOT_WORK/retire" >>"$HOT_WORK/removing" &&
			run "$XAPI_TOOL_BIN" handler-remove-outbound --server "$XRAY_API_SERVER" --tags-file "$HOT_WORK/retire" --verify >/dev/null 2>&1 || return 1
	fi
	hot_managed_core && hot_check_live_rules "$HOT_WORK/final.json" "" 1 &&
		hot_copy "$HOT_WORK/final.json" "$XRAY_CONFIG" &&
		hot_copy "$HOT_WORK/next.owned" "$HOT_STATE_DIR/managed.tags"
}
