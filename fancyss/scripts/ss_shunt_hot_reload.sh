#!/bin/sh

# The native host supplies its own paths and holds the service locks.
# Sourcing the RPC functions must not initialize the legacy DBus context.
if [ "${FSS_HOST_RPC_LIBRARY:-0}" != 1 ]; then
	FSS_BASE_EAGER_NODE_ENV=0
	FSS_BASE_SKIP_ACL_INIT=1
	source /koolshare/scripts/ss_base.sh
	fss_require_shunt_lib >/dev/null 2>&1 || source /koolshare/scripts/ss_node_shunt.sh
	. /koolshare/scripts/ss_partial_apply.sh
	. /koolshare/scripts/ss_shunt_managed.sh || exit 1

	XRAY_API_SERVER="127.0.0.1:10085"
	XAPI_TOOL_BIN="/koolshare/bin/xapi-tool"
	HOT_STATE_DIR=/var/run/fancyss-shunt-hot
	XRAY_BIN=/koolshare/bin/xray
	XRAY_CONFIG=/koolshare/ss/xray.json
	HOT_LOCK_FILE=/var/lock/fss_shunt_hot_reload.lock
	HOT_FIELDS="ss_basic_mode fss_node_current fss_node_current_identity ssconf_basic_node ss_basic_shunt_rules ss_basic_shunt_custom_presets ss_basic_shunt_default_node ss_basic_shunt_default_node_identity ss_basic_shunt_ingress_mode ss_basic_shunt_rule_ts"
	HOT_WORK="$HOT_STATE_DIR/pending"
fi

hot_log() {
	echo_date "[hot-reload] $*"
}

hot_ensure_state_dir() {
	mkdir -p "${HOT_STATE_DIR}" >/dev/null 2>&1 || return 1
}

hot_mode_is_shunt() {
	[ "${ss_basic_mode}" = "7" ]
}

hot_resolve_single_xray_node_id() {
	local id="" ntype="" _meta="" _json=""
	if type fss_resolve_current_node_id >/dev/null 2>&1; then
		fss_resolve_current_node_id >/dev/null 2>&1 || true
		id="${FSS_CURRENT_NODE_ID_RESULT:-}"
	fi
	[ -n "$id" ] || id="${ssconf_basic_node:-}"
	case "$id" in ''|*[!0-9]*) return 1 ;; esac
	if [ "$(fss_detect_storage_schema)" = "2" ]; then
		_json="$(fss_v2_get_node_json_by_id "$id" 2>/dev/null)" || return 1
		ntype="$(printf '%s' "$_json" | sed -n 's/.*"type"[[:space:]]*:[[:space:]]*"\{0,1\}\([0-9][0-9]*\)"\{0,1\}.*/\1/p' | sed -n '1p')"
	else
		ntype="$(fss_get_node_field_plain "$id" type)"
	fi
	case "$ntype" in
	0)
		printf '%s\n' "$id"
		return 0
		;;
	3|4|5|8)
		fss_shunt_node_has_static_cfg_err "$id" "$ntype" && return 1
		printf '%s\n' "$id"
		return 0
		;;
	10)
		fss_chain_resolve_pair "$id" 2>/dev/null &&
			fss_chain_validate_pair "${FSS_CHAIN_RESOLVED_RELAY_ID}" "${FSS_CHAIN_RESOLVED_LANDING_ID}" 0 >/dev/null 2>&1 || return 1
		printf '%s\n' "$id"
		return 0
		;;
	*)
		return 1
		;;
	esac
}

hot_require_ready() {
	if ! hot_mode_is_shunt; then
		hot_resolve_single_xray_node_id >/dev/null 2>&1 || {
			hot_log "当前节点不使用 Xray 客户端或配置异常，跳过热重载。"
			return 2
		}
	fi
	[ -x "${XAPI_TOOL_BIN}" ] || {
		hot_log "缺少 xapi-tool，无法执行热重载。"
		return 2
	}
	pidof xray >/dev/null 2>&1 || {
		hot_log "Xray 未运行，无法执行热重载。"
		return 2
	}
	hot_core_id >/dev/null 2>&1 || {
		hot_log "当前 Xray 未监听本地 API 端口，无法执行热重载。"
		return 2
	}
	return 0
}

# Both backends read domain sets at startup. Reload only when DNS membership
# changes; a pure priority change is completely handled by the Xray API.
hot_resolver_pids() {
	local bin="$1" conf="$2" pid
	for pid in $(pidof "$bin"); do
		if tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | grep -Fxq "$conf"; then
			echo "$pid"
		fi
	done
}

hot_sync_dns() (
	local dns_dir="${FSS_DNS_TMP_DIR:-/tmp}"
	local next="${HOT_STATE_DIR}/black_list.next" pending="${HOT_STATE_DIR}/dns.pending"
	local noipset_file="${dns_dir}/smartdns_chnlist_noipset.txt"
	local noipset_stamp="${dns_dir}/.fss_smartdns_noipset.stamp"
	local noipset_next="${HOT_STATE_DIR}/chnlist_noipset.next.$$"
	local conf_next="${HOT_STATE_DIR}/smartdns_fancyss.conf.next.$$"
	local bin=chinadns-ng conf="${dns_dir}/chinadns_ng.conf" flag=-C pids port cache ip set i
	local static_set="fss_hot_bl_$$" static_set6="fss_hot_bl6_$$" has_bl6=0
	local noipset_stale="0" _cur_ns_sig="" _saved_ns_sig="" _new_ns_sig="" _bl_same="0"
	fss_write_black_domains "${FSS_SHUNT_RUNTIME_PROXY_FILE}" > "$next" || return 1
	if cmp -s "$next" "${dns_dir}/black_list.txt"; then
		_bl_same="1"
	fi
	if [ ! -f "$pending" ] && [ "${_bl_same}" = "1" ]; then
		if [ "$ss_basic_dns_plan" = "2" ] && { [ -s "${dns_dir}/chnlist.txt" ] || [ -n "${FSS_SMARTDNS_OD_DIR:-}" ]; }; then
			if [ ! -r "${noipset_file}" ] || [ ! -r "${noipset_stamp}" ]; then
				noipset_stale="1"
			elif type smartdns_chnlist_noipset_sig >/dev/null 2>&1 || [ -r /koolshare/scripts/ss_dns_smartdns.sh ]; then
				type smartdns_chnlist_noipset_sig >/dev/null 2>&1 || . /koolshare/scripts/ss_dns_smartdns.sh
				_cur_ns_sig="$(smartdns_chnlist_noipset_sig "${FSS_SHUNT_RUNTIME_PROXY_FILE}" 2>/dev/null || true)"
				[ -z "${FSS_SMARTDNS_OD_DIR:-}" ] || [ -n "$_cur_ns_sig" ] || return 1
				read -r _saved_ns_sig < "${noipset_stamp}" 2>/dev/null || _saved_ns_sig=""
				[ -n "${_cur_ns_sig}" ] && [ "${_cur_ns_sig}" != "${_saved_ns_sig}" ] && noipset_stale="1"
			fi
		fi
		if [ "${noipset_stale}" = "0" ]; then
			rm -f "$next"
			return 0
		fi
	fi
	apply_progress shunt "同步 DNS 域名规则"
	pids=$(hot_resolver_pids "$bin" "$conf")
	if [ -z "$pids" ] && [ "$ss_basic_dns_plan" = 2 ]; then
		bin=smartdns; conf="${dns_dir}/smartdns_fancyss.conf"; flag=-c
		pids=$(hot_resolver_pids "$bin" "$conf")
	fi
	[ -r "$conf" ] && { [ -n "$pids" ] || [ -f "$pending" ]; } || return 1
	if [ "$bin" = smartdns ]; then
		grep -Fqx "domain-set -name shunt_proxy -file ${FSS_SHUNT_RUNTIME_PROXY_FILE}" "$conf" ||
			{ [ -n "${FSS_SMARTDNS_OD_DIR:-}" ] && grep -Fqx "# FSS_BASE domain-set -name shunt_proxy -file ${FSS_SHUNT_RUNTIME_PROXY_FILE}" "$conf"; } || return 1
		[ -f "${FSS_SHUNT_RUNTIME_PROXY_FILE}" ] || : > "${FSS_SHUNT_RUNTIME_PROXY_FILE}" || return 1
		cache=$(awk '$1=="cache-file"{print $2;exit}' "$conf")
		case "$cache" in "${dns_dir}"/smartdns_*.cache) [ "${cache%/*}" = "${dns_dir}" ] || return 1 ;; *) return 1 ;; esac
		port=$(awk '$1=="bind"{p=$2;sub(/^.*:/,"",p);print p;exit}' "$conf")
		if ! type smartdns_write_chnlist_noipset_domains >/dev/null 2>&1 || ! type smartdns_sync_chnlist_noipset_conf >/dev/null 2>&1; then
			. /koolshare/scripts/ss_dns_smartdns.sh || return 1
		fi
	else
		port=$(awk '$1=="bind-port"{p=$2;sub(/@.*/,"",p);print p;exit}' "$conf")
	fi
	case "$port" in 53|7913) ;; *) return 1 ;; esac

	# black_list and black_list6 hold user CIDRs and static service ranges. Prepare
	# both replacement sets atomically before invalidating any live DNS answers or sets.
	ipset create "$static_set" nethash || return 1
	trap "ipset destroy \"${static_set}\" >/dev/null 2>&1 || :; ipset destroy \"${static_set6}\" >/dev/null 2>&1 || :; rm -f \"${dns_dir}/fss_hot_bl_$$.ipset\" \"${dns_dir}/fss_hot_bl6_$$.ipset\" \"${noipset_next}\" \"${conf_next}\" >/dev/null 2>&1 || :" EXIT
	fss_blacklist_ipv4_entries | awk -v s="$static_set" 'NF{print "add " s " " $1}' > "${dns_dir}/fss_hot_bl_$$.ipset" || return 1
	ipset -! -R < "${dns_dir}/fss_hot_bl_$$.ipset" >/dev/null 2>&1 || return 1
	if ipset list -t black_list6 >/dev/null 2>&1; then
		has_bl6=1
		ipset create "$static_set6" hash:net family inet6 || return 1
		if type fss_blacklist_ipv6_entries >/dev/null 2>&1; then
			fss_blacklist_ipv6_entries | awk -v s="$static_set6" 'NF{print "add " s " " $1}' > "${dns_dir}/fss_hot_bl6_$$.ipset" || return 1
			if [ -s "${dns_dir}/fss_hot_bl6_$$.ipset" ]; then
				ipset -! -R < "${dns_dir}/fss_hot_bl6_$$.ipset" >/dev/null 2>&1 || return 1
			fi
		fi
	fi
	if [ "$bin" = smartdns ]; then
		# Stage derived chnlist_noipset domain list and conditional config lines before touching live files.
		smartdns_write_chnlist_noipset_domains "$noipset_next" "${FSS_SHUNT_RUNTIME_PROXY_FILE}" "$next" || return 1
		smartdns_sync_chnlist_noipset_conf "$conf" "$noipset_next" "${FSS_SHUNT_RUNTIME_PROXY_FILE}" "$conf_next" "$noipset_file" || return 1
	fi
	touch "$pending" && mv -f "$next" "${dns_dir}/black_list.txt" || return 1
	if [ "$bin" = smartdns ]; then
		mv -f "$noipset_next" "$noipset_file" || return 1
		if [ -s "${dns_dir}/chnlist.txt" ]; then
			_new_ns_sig="$(smartdns_chnlist_noipset_sig "${FSS_SHUNT_RUNTIME_PROXY_FILE}" 2>/dev/null || true)"
			[ -n "${_new_ns_sig}" ] && printf '%s\n' "${_new_ns_sig}" > "${noipset_stamp}" 2>/dev/null || true
		else
			rm -f "${noipset_stamp}" 2>/dev/null || true
		fi
		mv -f "$conf_next" "$conf" || return 1
	fi
	if [ -n "$pids" ]; then
		kill $pids || return 1
		i=0
		while [ "$i" -lt 250 ]; do
			local _alive=0 _p=""
			for _p in $pids; do
				kill -0 "$_p" 2>/dev/null && _alive=1
			done
			[ "$_alive" -eq 0 ] && break
			i=$((i+1))
			usleep 20000 2>/dev/null || sleep 1
		done
		[ -z "$(hot_resolver_pids "$bin" "$conf")" ] || return 1
	fi
	ipset swap "$static_set" black_list || return 1
	if [ "$has_bl6" = "1" ]; then
		ipset swap "$static_set6" black_list6 || return 1
	fi
	for set in gfwlist gfwlist6; do
		ipset flush "$set" || return 1
	done
	if [ "$bin" = smartdns ]; then
		rm -f "$cache" || return 1
	else
		rm -f "${dns_dir}/chinadns_cache.db" "${dns_dir}/chinadns_verdict_cache.db" || return 1
	fi
	run_bg "${FSS_HOT_BIN_DIR:-/koolshare/bin}/$bin" "$flag" "$conf" 8>&-
	if [ -x /koolshare/bin/proc-tool ]; then
		/koolshare/bin/proc-tool wait --bin "$bin" --port "$port" --proto udp --timeout-ms 5000 >/dev/null 2>&1 || return 1
	else
		i=0
		until fss_listener_owners udp "$port" "$(hot_resolver_pids "$bin" "$conf")" >/dev/null; do
			i=$((i+1)); [ "$i" -lt 100 ] || return 1
			usleep 50000
		done
	fi
	# Clients can also reach this resolver through the firmware DNS forwarder.
	if [ "$port" != 53 ]; then
		pids=$(pidof dnsmasq)
		[ -z "$pids" ] || kill -HUP $pids || return 1
	fi
	rm -f "$pending" || return 1
	hot_log "代理域名清单已由 $bin 重新加载。"
)

hot_proc_start_time() {
	local pid="$1"
	[ -r "/proc/$pid/stat" ] || return 1
	awk '{s=$0; sub(/^.*\) /, "", s); split(s, a, " "); if (a[20] ~ /^[0-9]+$/) print a[20]}' "/proc/$pid/stat" 2>/dev/null
}

hot_stop_helpers() {
	local pid started proto id
	[ -f "$1" ] || return 0
	while read -r pid started proto id; do
		case "$pid" in ''|*[!0-9]*) continue ;; esac
		[ "$(hot_proc_start_time "$pid")" != "$started" ] || kill "$pid" 2>/dev/null || :
		case "$proto:$id" in
		tuic:[0-9]*|ssr:[0-9]*)
			rm -f "${FSS_SHUNT_SIDECAR_DIR}/${proto}_${id}.pid" 2>/dev/null || : ;;
		esac
	done <"$1"
}

hot_prune_unused_helpers() {
	local helpers_file="$1" keep_ids_file="$2" want_obfs="${3:-0}"
	local pid started proto id keep_file="${helpers_file}.keep.$$" keep=0
	[ -s "$helpers_file" ] || return 0
	: >"$keep_file"
	while read -r pid started proto id; do
		case "$pid" in ''|*[!0-9]*) continue ;; esac
		keep=0
		if [ -n "$id" ]; then
			if [ -f "$keep_ids_file" ] && grep -Fxq "$id" "$keep_ids_file" 2>/dev/null; then
				keep=1
			fi
		elif [ "$want_obfs" = "1" ]; then
			# Legacy 2-column entry without proto/id belonged to obfs-local.
			keep=1
		fi
		if [ "$keep" = "1" ]; then
			printf '%s %s %s %s\n' "$pid" "$started" "$proto" "$id" >>"$keep_file"
		else
			[ "$(hot_proc_start_time "$pid")" != "$started" ] || kill "$pid" 2>/dev/null || :
			case "$proto:$id" in
			tuic:[0-9]*|ssr:[0-9]*)
				rm -f "${FSS_SHUNT_SIDECAR_DIR}/${proto}_${id}.pid" 2>/dev/null || : ;;
			esac
		fi
	done <"$helpers_file"
	if [ -s "$keep_file" ]; then
		mv -f "$keep_file" "$helpers_file"
	else
		rm -f "$keep_file" "$helpers_file"
	fi
}

hot_save_fields() (
	local key value
	for key in $HOT_FIELDS; do
		value=$(dbus get "$key") || return 1
		printf '%s ' "$key" || return 1
		printf '%s' "$value" | base64 | tr -d '\n' || return 1
		printf '\n' || return 1
	done >"$1"
)

hot_restore_fields() {
	local key encoded value
	[ -f "$1" ] || return 1
	while read -r key encoded; do
		case " $HOT_FIELDS " in *" $key "*) ;; *) return 1 ;; esac
		value=$(printf '%s' "$encoded" | base64 -d) || return 1
		if [ "$(dbus get "$key")" != "$value" ]; then
			if [ -n "$value" ]; then dbus set "$key=$value"; else dbus remove "$key"; fi || return 1
		fi
		export "$key=$value"
	done <"$1"
}

hot_node_stamp() {
	local id="$1" value="" tool=""
	if [ "$(fss_detect_storage_schema)" = 2 ]; then
		tool="$(fss_pick_node_tool 2>/dev/null || true)"
		if [ -n "$tool" ]; then
			value=$("$tool" node-stamp --id "$id" 2>/dev/null) && [ -n "$value" ] || return 1
			printf '%s\n' "$value"
			return 0
		fi
		return 1
	else
		value=$(dbus list ssconf_basic_ | awk -F= -v id="$id" '$1 ~ ("_"id"$")' | LC_ALL=C sort)
	fi
	[ -n "$value" ] || return 1
	printf '%s' "$value" | md5sum | cut -d' ' -f1
}

hot_core_id() {
	local pid
	pid=$(fss_named_listener tcp 10085 xray) || return 1
	awk '{print $1 ":" $22}' "/proc/$pid/stat"
}

hot_list_outbounds() {
	if [ -n "${XAPI_TOOL_BIN:-}" ] &&
		run "$XAPI_TOOL_BIN" handler-list-outbound --server "$XRAY_API_SERVER" >"$1" 2>/dev/null &&
		[ -s "$1" ]; then
		return 0
	fi
	# lso includes credentials. Only retain tags and reject empty or malformed responses.
	run "$XRAY_BIN" api lso --server="$XRAY_API_SERVER" 2>/dev/null |
		jq -ers 'select(length==1) | .[0].outbounds | arrays | select(length>0) | .[].tag' >"$1" &&
		[ -s "$1" ]
}

hot_check_live_rules() {
	local live
	live=$(run "$XAPI_TOOL_BIN" routing-list-rule --server "$XRAY_API_SERVER") || return 1
	printf '%s' "$live" | jq -e --slurpfile config "$1" '
		.rules == ($config[0].routing.rules | map({rule_tag:(.ruleTag // ""),tag:(.outboundTag // "")}))' >/dev/null || return 1
	[ -z "${2:-}" ] || hot_check_witnesses "$2"
}

hot_prepare_request() {
	if [ -n "$ss_basic_shunt_rules" ]; then
		printf '%s' "$ss_basic_shunt_rules" | base64 -d >"$HOT_WORK/request.json" || return 1
	else
		printf '[]\n' >"$HOT_WORK/request.json"
	fi
	jq -rs '
		if (length==1 and (.[0]|type=="array") and all(.[0][];
			((.id // "")|tostring|length>0 and test("^[^/|[:cntrl:]]+$"))))
		then .[0][] | select((.enabled // 1 | tostring)!="0") | .target_node_id // empty
		else halt_error(1) end
	' "$HOT_WORK/request.json" >"$HOT_WORK/requested" || return 1
}

hot_render_rules() (
	# The v2 compiler has already expanded OR branches and scoped every
	# managed entry to an inbound. Do not reconstruct it from legacy DBus.
	if [ -n "${1:-}" ]; then
		jq -e '
			.routing.rules | arrays as $all |
			($all | map(select((.ruleTag // "")|startswith("fss_m_")))) as $m |
			select(
				(($m | length) > 0 or any($all[]; .ruleTag == "fss_current_main" and ((.outboundTag // .balancerTag)|type=="string" and length>0))) and
				all($m[];
					(.inboundTag | type=="array" and length>0 and all(.[];type=="string" and length>0)) and
					((.outboundTag // .balancerTag)|type=="string" and length>0)) and
				(($m | map(.ruleTag) | unique | length) == ($m | length))
			) | $m
		' "$1" >"$HOT_WORK/rules.json" || return 2
		return 0
	fi
	if ! hot_mode_is_shunt; then
		local single_id=""
		single_id=$(hot_resolve_single_xray_node_id) || {
			hot_log "目标节点不支持 Xray 热重载或配置异常。"; return 2; }
		printf '[{"type":"field","ruleTag":"fss_default","network":"tcp,udp","outboundTag":"proxy%s"}]' "${single_id}" >"$HOT_WORK/rules.json" || return 1
		return 0
	fi
	fss_shunt_runtime_paths "$HOT_WORK/next"
	FSS_SHUNT_RUNTIME_PROXY_FILE="$HOT_WORK/next.domains"
	FSS_SHUNT_RULES_FILE="$HOT_WORK/next.mirror"
	unset FSS_SHUNT_RUNTIME_READY FSS_SHUNT_RUNTIME_READY_KEY
	# Reading a candidate must not heal references in the saved configuration.
	fss_shunt_sync_identity_shadows() { :; }
	local target _def_tag=""
	[ -f "$HOT_WORK/requested" ] || hot_prepare_request || return 1
	while IFS= read -r target; do
		[ -n "$target" ] || continue
		fss_shunt_target_is_special "$target" || fss_shunt_target_is_proxy_node "$target" || {
			hot_log "分流目标已删除或不支持此模式。"; return 1; }
	done <"$HOT_WORK/requested"
	fss_shunt_prepare_runtime && [ -s "$FSS_SHUNT_RULES_FILE" ] && [ -s "$FSS_SHUNT_RUNTIME_META_FILE" ] || return 1
	fss_shunt_write_hot_reload_state "$HOT_WORK/hot.tsv" || return 1
	sed "s!$FSS_SHUNT_RUNTIME_RULE_DIR/!/tmp/fancyss_shunt/rules/!g" "$HOT_WORK/hot.tsv" >"$FSS_SHUNT_HOT_STATE_FILE" || return 1
	target=$(fss_shunt_get_effective_default_target) || return 1
	fss_shunt_emit_routing_rules_json >"$HOT_WORK/entries" || return 1
	_def_tag="$(fss_shunt_target_outbound_tag "$target")"
	{
		printf '['
		if [ -s "$HOT_WORK/entries" ]; then cat "$HOT_WORK/entries"; printf ','; fi
		printf '{"type":"field","ruleTag":"fss_default","network":"tcp,udp","outboundTag":"%s"}' "${_def_tag}"
		printf ']'
	} >"$HOT_WORK/rules.json" || return 1
	# Runtime consumers expect the canonical rule file paths after publication.
	if [ -f "$FSS_SHUNT_RUNTIME_ACTIVE_FILE" ]; then
		sed "s!|$FSS_SHUNT_RUNTIME_RULE_DIR/!|/tmp/fancyss_shunt/rules/!g" "$FSS_SHUNT_RUNTIME_ACTIVE_FILE" >"$HOT_WORK/active" &&
			mv "$HOT_WORK/active" "$FSS_SHUNT_RUNTIME_ACTIVE_FILE" || return 1
	fi
)

hot_outbound_unchanged() {
	local id="$1" tag="$2" artifact="$3" meta="$artifact/meta/$1.meta"
	local run_port="" run_conf="" comp_conf=""
	if [ -r "$meta" ] && grep -qx 'has_start=1' "$meta"; then
		run_port=$(jq -r --arg t "$tag" '.outbounds[] | select(.tag==$t) | .settings.servers[0].port // empty' "$XRAY_CONFIG" 2>/dev/null)
		case "$run_port" in ''|*[!0-9]*) return 1 ;; esac
		if grep -qx 'node_type=7' "$meta"; then
			run_conf="${FSS_SHUNT_SIDECAR_DIR}/tuic_${id}.json"
			comp_conf="$artifact/nodes/${id}_tuic.json"
			[ -s "$run_conf" ] && [ -s "$comp_conf" ] &&
				jq -e --slurpfile comp "$comp_conf" --arg listen "127.0.0.1:$run_port" '
					(.local.server == $listen) and (del(.local.server) == ($comp[0] | del(.local.server)))
				' "$run_conf" >/dev/null 2>&1
			return $?
		elif grep -qx 'node_type=1' "$meta"; then
			run_conf="${FSS_SHUNT_SIDECAR_DIR}/ssr_${id}.json"
			comp_conf="$artifact/nodes/${id}_ssr.json"
			[ -s "$run_conf" ] && [ -s "$comp_conf" ] &&
				[ "$(cat "${FSS_SHUNT_SIDECAR_DIR}/ssr_${id}.port" 2>/dev/null)" = "$run_port" ] &&
				jq -e --slurpfile comp "$comp_conf" '
					(del(.local_port)) == ($comp[0] | del(.local_port))
				' "$run_conf" >/dev/null 2>&1
			return $?
		elif grep -qx 'node_type=9' "$meta"; then
			run_conf="/tmp/anytls_shunt.json"
			comp_conf="$artifact/nodes/${id}_anytls_endpoint.json"
			[ -s "$run_conf" ] && [ -s "$comp_conf" ] &&
				jq -e --slurpfile comp "$comp_conf" --arg listen "127.0.0.1:$run_port" '
					([.endpoints[] | select(.listen == $listen)] | length == 1) and
					(([.endpoints[] | select(.listen == $listen)][0] | del(.listen)) == ($comp[0] | del(.listen)))
				' "$run_conf" >/dev/null 2>&1
			return $?
		elif grep -qx 'node_type=0' "$meta"; then
			run_conf="/tmp/fancyss_shunt/runtime_artifacts/nodes/${id}_start.sh"
			comp_conf="$artifact/nodes/${id}_start.sh"
			if [ -s "$run_conf" ] && [ -s "$comp_conf" ]; then
				[ "$(sed 's/ -l [0-9][0-9]*/ -l 0/g' "$run_conf")" = "$(sed 's/ -l [0-9][0-9]*/ -l 0/g' "$comp_conf")" ] || return 1
			fi
			jq -e --arg t "$tag" --argjson p "$run_port" \
				'select(.tag==$t) | {outbounds:[(.settings.servers[0].port = $p)]}' \
				"$artifact/nodes/${id}_outbounds.json" >"$HOT_WORK/compare.json" &&
				fss_xray_update_runtime_config "$HOT_WORK/compare.json" &&
				jq -e --slurpfile compiled "$HOT_WORK/compare.json" --arg t "$tag" \
					'[.outbounds[]|select(.tag==$t)]==$compiled[0].outbounds' "$XRAY_CONFIG" >/dev/null 2>&1
			return $?
		fi
	fi
	jq -e --arg t "$tag" 'select(.tag==$t) | {outbounds:[.]}' "$artifact/nodes/${id}_outbounds.json" >"$HOT_WORK/compare.json" &&
		fss_xray_update_runtime_config "$HOT_WORK/compare.json" &&
		jq -e --slurpfile compiled "$HOT_WORK/compare.json" --arg t "$tag" \
			'[.outbounds[]|select(.tag==$t)]==$compiled[0].outbounds' "$XRAY_CONFIG" >/dev/null
}

hot_prepare_outbounds() {
	local tag id tool stamp current_id current_tag artifact="$HOT_WORK/artifacts" cur_node_ts="" saved_node_ts=""
	# SOCKS, status probes and the DNS relay always use a proxy, including
	# when the general fallback is DIRECT. Match the full startup selection.
	if hot_mode_is_shunt; then
		current_id=$(fss_shunt_get_default_node_id) || return 1
	else
		current_id=$(hot_resolve_single_xray_node_id) || return 2
	fi
	case "$current_id" in ''|*[!0-9]*) return 1 ;; esac
	current_tag="proxy$current_id"
	hot_list_outbounds "$HOT_WORK/before.tags" || return 1
	jq -er --arg current "$current_tag" 'map(.outboundTag) + [$current] | unique[]' "$HOT_WORK/rules.json" >"$HOT_WORK/wanted" || return 1
	sed -n 's/^proxy\([0-9][0-9]*\)$/\1/p' "$HOT_WORK/wanted" >"$HOT_WORK/wanted.ids" || return 1
	fss_shunt_expand_chain_ids "$HOT_WORK/wanted.ids" || return 1
	# Rebuild wanted tags so expanded relay dependencies appear BEFORE chain outbounds.
	awk '{print "proxy"$0}' "$HOT_WORK/wanted.ids" >"$HOT_WORK/wanted.proxy"
	grep -Ev '^proxy[0-9]+$' "$HOT_WORK/wanted" >"$HOT_WORK/wanted.special" 2>/dev/null || true
	cat "$HOT_WORK/wanted.proxy" "$HOT_WORK/wanted.special" | awk '!seen[$0]++' >"$HOT_WORK/wanted"
	if hot_mode_is_shunt; then
		fss_shunt_validate_protocol_quotas "$HOT_WORK/wanted.ids" || return 1
	fi
	jq -r '.outbounds[].tag // empty' "$XRAY_CONFIG" >"$HOT_WORK/config.tags" || return 1
	cur_node_ts=$(fss_get_node_config_ts 2>/dev/null || echo 0)
	[ -r "$HOT_STATE_DIR/node_ts" ] && saved_node_ts=$(cat "$HOT_STATE_DIR/node_ts" 2>/dev/null || true)
	: >"$HOT_WORK/missing"
	: >"$HOT_WORK/changed"
	while IFS= read -r tag; do
		if grep -Fxq "$tag" "$HOT_WORK/before.tags"; then
			grep -Fxq "$tag" "$HOT_WORK/config.tags" || return 1
			case "$tag" in proxy*)
				if [ -n "$cur_node_ts" ] && [ "$cur_node_ts" != "0" ] && [ "$cur_node_ts" = "$saved_node_ts" ] &&
					grep -Eq "^$tag " "$HOT_STATE_DIR/stamps" 2>/dev/null; then
					continue
				fi
				stamp=$(hot_node_stamp "${tag#proxy}") || return 1
				grep -Fxq "$tag $stamp" "$HOT_STATE_DIR/stamps" || echo "${tag#proxy}" >>"$HOT_WORK/changed" ;;
			esac
			continue
		fi
		id=${tag#proxy}
		case "$id" in ''|*[!0-9]*) return 1 ;; esac
		[ "$tag" = "proxy$id" ] || return 1
		printf '%s\n' "$id" >>"$HOT_WORK/missing"
	done <"$HOT_WORK/wanted"

	: >"$HOT_WORK/additions"
	cat "$HOT_WORK/missing" "$HOT_WORK/changed" >"$HOT_WORK/build.ids" || return 1
	if [ -s "$HOT_WORK/build.ids" ]; then
		tool=$(fss_pick_node_tool) &&
			"$tool" runtime-artifact --profile shunt --effective --ids-file "$HOT_WORK/build.ids" \
				--output-dir "$artifact" >"$HOT_WORK/builder.log" 2>&1 || return 1
		# Editing another part of the form may normalize a full-JSON node.
		# Trust the compiled transport rather than replacing a working handler.
		while IFS= read -r id; do
			tag="proxy$id"
			hot_outbound_unchanged "$id" "$tag" "$artifact" || {
				hot_log "已加载的 $tag 出站配置已变化，自动回退为完整应用。"; return 2; }
			stamp=$(hot_node_stamp "$id") && sed -i "/^$tag /d" "$HOT_WORK/new.stamps" &&
				echo "$tag $stamp" >>"$HOT_WORK/new.stamps" || return 1
		done <"$HOT_WORK/changed"
		while IFS= read -r id; do
			jq -ce --arg t "proxy$id" 'select(type=="object" and .tag==$t)' \
				"$artifact/nodes/${id}_outbounds.json" >>"$HOT_WORK/additions" || return 1
		done <"$HOT_WORK/missing"
	fi
	hot_write_candidate_config "$current_tag"
}

hot_write_candidate_config() {
	local current="$1" origin="${FSS_SHUNT_RUNTIME_ACTIVE_FILE:-/dev/null}"
	[ -r "$origin" ] || origin=/dev/null
	jq -e --arg current "$current" --rawfile active "$origin" --slurpfile add "$HOT_WORK/additions" --slurpfile rules "$HOT_WORK/rules.json" '
		def legacy_proxy_inbound:
			(keys == ["inboundTag","outboundTag","type"]) and .type == "field" and
			(.outboundTag | test("^proxy[0-9]+$")) and
			(.inboundTag | type == "array" and length > 0 and
				(. == ["socks-in"] or all(.[]; test("^dns_udp_[0-9]+$"))));
		def follows_current:
			(.ruleTag | IN("fss_socks_in","fss_status_probe","fss_dns_udp_relay","fss_internal_proxy_site","fss_internal_proxy_cidr")) or legacy_proxy_inbound;
		def distinct: length == (unique|length);
		# The entire v2 prefix is reserved. Suffixes alone do not prove
		# ownership of legacy rules. Use the previous active rule IDs.
		($active|split("\n")|map(split("|")[0]|select(length>0))|
			map(. as $id|("fss_"+$id+"_domain","fss_"+$id+"_ip"))|INDEX(.)) as $old |
		def managed:
			(.ruleTag // "") as $t | ($t|startswith("fss_m_")) or
			($t|test("^fss_default(__[0-9]+)?$")) or
			($old[$t] != null) or ($old[($t|sub("__[0-9]+$";""))] != null);
		select(($rules|length)==1 and ($rules[0]|type=="array" and length>0)) |
		select(($current=="") or all(.routing.rules[]; ((.ruleTag // "")|startswith("fss_m_")|not))) |
		(.routing.rules|to_entries|map(select(.value|managed)|.key)) as $idx |
		# Never move a third-party rule across the managed block.
		select(($idx|length)==0 or ($idx[-1]-$idx[0]+1)==($idx|length)) |
		(.routing.rules|map(if $current!="" and follows_current then .outboundTag=$current else . end)) as $r |
		($idx[0] // ($r|length)) as $at |
		.routing.rules = ($r[:$at] + $rules[0] + $r[($at+($idx|length)):]) |
		select([.routing.rules[].ruleTag|select(.!=null and .!="")]|distinct) |
		.outbounds += $add |
		select([.outbounds[].tag]|distinct)' "$XRAY_CONFIG" >"$HOT_WORK/next.json" || return 1
	[ -z "$current" ] || fss_xray_update_runtime_config "$HOT_WORK/next.json"
}

hot_add_outbounds() {
	local id tag artifact="$HOT_WORK/artifacts" port pid started dependency
	if [ "${1:-}" = managed ]; then
		[ -s "$HOT_WORK/missing" ] || return 0
		jq -er --rawfile missing "$HOT_WORK/missing" --rawfile before "$HOT_WORK/before.tags" '
			($before | split("\n") | map(select(length>0))) as $base |
			($missing | split("\n") | map(select(length>0) | "proxy"+.)) as $tags |
			(.outbounds | INDEX(.tag)) as $map |
			reduce $tags[] as $t ({seen:$base, out:[]};
				.seen as $seen |
				($map[$t] // error("missing_outbound")) as $ob |
				([$ob.proxySettings.tag, $ob.streamSettings.sockopt.dialerProxy] | map(strings | select(length>0))) as $deps |
				if all($deps[]; . as $d | ($seen | index($d) != null)) then
					{seen: ($seen + [$t]), out: (.out + [$t])}
				else error("missing_dependency") end) |
			.out[]
		' "$HOT_WORK/next.json" >"$HOT_WORK/add.batch.tags" || return 1
		jq -es '{outbounds:.}' "$HOT_WORK/additions" >"$HOT_WORK/add.json" || return 1
		# Record intent before RPC for every tag in the batch: a partial failure
		# may still have registered earlier outbounds in the batch.
		cat "$HOT_WORK/add.batch.tags" >>"$HOT_WORK/added" || return 1
		hot_log "动态批量添加 Xray 出站（$(wc -l <"$HOT_WORK/add.batch.tags" | tr -d ' ') 个）。"
		if ! run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api ado --server="$XRAY_API_SERVER" "$HOT_WORK/add.json" >"$HOT_WORK/ado.log" 2>&1; then
			while IFS= read -r tag; do
				if grep -Fq "existing tag found: $tag" "$HOT_WORK/ado.log"; then
					grep -Fxv "$tag" "$HOT_WORK/added" >"$HOT_WORK/added.tmp" && mv -f "$HOT_WORK/added.tmp" "$HOT_WORK/added"
				fi
			done <"$HOT_WORK/add.batch.tags"
			hot_log "Xray 未能批量添加出站。"
			return 1
		fi
		hot_list_outbounds "$HOT_WORK/after.tags" || return 1
		while IFS= read -r id; do grep -Fxq "proxy$id" "$HOT_WORK/after.tags" || return 1; done <"$HOT_WORK/missing"
		return 0
	fi
	while IFS= read -r id; do
		tag="proxy$id"
		local stamp
		if [ "${1:-}" != managed ]; then
			stamp=$(hot_node_stamp "$id") && echo "$tag $stamp" >>"$HOT_WORK/new.stamps" || return 1
		fi
		jq -e --arg t "$tag" '{outbounds:[.outbounds[]|select(.tag==$t)]} | select(.outbounds|length==1)' \
			"$HOT_WORK/next.json" >"$HOT_WORK/add.json" || return 1
		jq -r '.outbounds[0] | (.proxySettings.tag, .streamSettings.sockopt.dialerProxy) | strings | select(length>0)' "$HOT_WORK/add.json" >"$HOT_WORK/deps" || return 1
		while IFS= read -r dependency; do
			grep -Fxq "$dependency" "$HOT_WORK/before.tags" || grep -Fxq "$dependency" "$HOT_WORK/added" || return 1
		done <"$HOT_WORK/deps"
		if [ "${1:-}" != managed ] && grep -qx 'has_start=1' "$artifact/meta/$id.meta"; then
			port=$(sed -n 's/^start_port=//p' "$artifact/meta/$id.meta")
			case "$port" in ''|*[!0-9]*) return 1 ;; esac
			if grep -qx 'node_type=9' "$artifact/meta/$id.meta"; then
				[ -x /koolshare/bin/anytls-zig ] && [ -s "$artifact/nodes/${id}_anytls_endpoint.json" ] || return 1
				fss_shunt_merge_and_reload_anytls_sidecar "$artifact/nodes/${id}_anytls_endpoint.json" || return 1
			elif grep -qx 'node_type=7' "$artifact/meta/$id.meta"; then
				[ -x /koolshare/bin/tuic-client ] && [ -s "$artifact/nodes/${id}_tuic.json" ] || return 1
				fss_shunt_start_one_sidecar tuic "$id" "$port" "$artifact/nodes/${id}_tuic.json" || return 1
				pid=$(cat "${FSS_SHUNT_SIDECAR_DIR}/tuic_${id}.pid" 2>/dev/null || true)
				[ -n "$pid" ] && started=$(hot_proc_start_time "$pid" || true) && [ -n "$started" ] &&
					printf '%s %s tuic %s\n' "$pid" "$started" "$id" >>"$HOT_WORK/helpers" || true
			elif grep -qx 'node_type=1' "$artifact/meta/$id.meta"; then
				[ -x /koolshare/bin/rss-local ] && [ -s "$artifact/nodes/${id}_ssr.json" ] || return 1
				fss_shunt_start_one_sidecar ssr "$id" "$port" "$artifact/nodes/${id}_ssr.json" || return 1
				pid=$(cat "${FSS_SHUNT_SIDECAR_DIR}/ssr_${id}.pid" 2>/dev/null || true)
				[ -n "$pid" ] && started=$(hot_proc_start_time "$pid" || true) && [ -n "$started" ] &&
					printf '%s %s ssr %s\n' "$pid" "$started" "$id" >>"$HOT_WORK/helpers" || true
			else
				[ -z "$(fss_listener_inodes tcp "$port")" ] || return 1
				# The shared builder emits a wt-obfs command. Give the live shunt
				# helper a distinct name so clearing webtest does not stop it.
				grep -qx 'node_type=0' "$artifact/meta/$id.meta" && [ -x /koolshare/bin/obfs-local ] || return 1
				ln -sf /koolshare/bin/obfs-local "$HOT_STATE_DIR/shunt-obfs" || return 1
				printf '%s\n' '#!/bin/sh' 'exec /var/run/fancyss-shunt-hot/shunt-obfs "$@"' >"$artifact/launch-obfs" &&
					chmod 700 "$artifact/launch-obfs" && mv -f "$artifact/launch-obfs" "$artifact/wt-obfs" || return 1
				WT_RUNTIME_ROOT="$artifact" sh "$artifact/nodes/${id}_start.sh" 8>&- || return 1
				pid=$(fss_listener_owners tcp "$port" all | awk 'NR==1{print $2}') || return 1
				[ -n "$pid" ] && fss_pid_exe_match "$pid" "$HOT_STATE_DIR/shunt-obfs" || return 1
				started=$(hot_proc_start_time "$pid") && [ -n "$started" ] &&
					printf '%s %s obfs %s\n' "$pid" "$started" "$id" >>"$HOT_WORK/helpers" || { kill "$pid"; return 1; }
			fi
		fi
		# Record intent before RPC: the server may accept it even if the response is lost.
		echo "$tag" >>"$HOT_WORK/added" || return 1
		hot_log "动态添加 Xray 出站 $tag。"
		if ! run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api ado --server="$XRAY_API_SERVER" "$HOT_WORK/add.json" >"$HOT_WORK/ado.log" 2>&1; then
			# A concurrent API client won this tag; its handler is not ours to remove.
			if grep -Fq "existing tag found: $tag" "$HOT_WORK/ado.log"; then sed -i '$d' "$HOT_WORK/added"; fi
			hot_log "Xray 未能添加出站 $tag。"
			return 1
		fi
	done <"$HOT_WORK/missing"
	[ -s "$HOT_WORK/missing" ] || return 0
	hot_list_outbounds "$HOT_WORK/after.tags" || return 1
	while IFS= read -r id; do grep -Fxq "proxy$id" "$HOT_WORK/after.tags" || return 1; done <"$HOT_WORK/missing"
}

hot_replace_rules() {
	local rc=0
	[ -n "${XAPI_TOOL_BIN:-}" ] || return 1
	run "$XAPI_TOOL_BIN" routing-replace-rules --server "$XRAY_API_SERVER" --config "$1" >"$HOT_WORK/adrules.log" 2>&1 || rc=$?
	if [ "$rc" = 0 ]; then
		hot_check_live_rules "$1" "${2:-}"
		return $?
	fi
	# Only a validated native-only condition may request a second
	# decoder. Unknown fields can silently disappear in Go JSON.
	if [ "$rc" != 3 ]; then
		[ "$rc" != 4 ] || hot_log "规则含无效或未支持的条件，已阻止下发。"
		return "$rc"
	fi
	hot_log "规则含仅原生 API 支持的条件，改用 Xray adrules。"
	run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api adrules \
		--server="$XRAY_API_SERVER" "$1" >/dev/null 2>&1 && hot_check_live_rules "$1" "${2:-}"
}

hot_copy() {
	local src="$1" dst="$2" dir="${2%/*}/.fss-hot-copy.$$" rc=0
	if [ ! -f "$src" ]; then rm -f "$dst"; return $?; fi
	cmp -s "$src" "$dst" && return 0
	(umask 077; mkdir "$dir") || return 1
	cp "$src" "$dir/file" && mv -f "$dir/file" "$dst" || rc=1
	rm -rf "$dir"
	return "$rc"
}

hot_ensure_ignlist_ips() {
	local addr="" fam_rc=2 setname=""
	: >"$HOT_WORK/wanted.ignlist" || return 1
	[ -s "$HOT_WORK/wanted.ids" ] || return 0
	jq -r --rawfile ids "$HOT_WORK/wanted.ids" '
		($ids|split("\n")|map("proxy"+.)|INDEX(.)) as $tags |
		[.outbounds[]|select($tags[.tag])|.settings|
			(.vnext[]?.address,.servers[]?.address,.address) | strings | select(length>0)] | unique[]
	' "$HOT_WORK/next.json" >"$HOT_WORK/servers" || return 1
	while IFS= read -r addr; do
		[ -n "$addr" ] || continue
		case "$addr" in \[*\]) addr="${addr#\[}"; addr="${addr%\]}" ;; esac
		case "$addr" in 127.*|::1|localhost) continue ;; esac
		fam_rc=0
		fss_valid_ip46 "$addr" >/dev/null 2>&1 || fam_rc=$?
		case "$fam_rc" in
		0) setname="${HOT_IGN4:-ignlist}" ;;
		1) setname="${HOT_IGN6:-ignlist6}" ;;
		*) continue ;;
		esac
		printf '%s %s\n' "$setname" "$addr" >>"$HOT_WORK/wanted.ignlist" || return 1
		if ipset test "$setname" "$addr" >/dev/null 2>&1; then
			continue
		fi
		# A racing owner can insert this address after our test. Only
		# record an exclusive add, never claim a pre-existing exemption.
		if ipset add "$setname" "$addr" >/dev/null 2>&1; then
			printf '%s %s\n' "$setname" "$addr" >>"$HOT_WORK/added.ignlist" ||
				{ ipset del "$setname" "$addr" >/dev/null 2>&1; return 1; }
		fi
		ipset test "$setname" "$addr" >/dev/null 2>&1 || return 1
	done <"$HOT_WORK/servers"
}

hot_rollback_ignlist_ips() {
	local setname="" addr=""
	[ -s "$HOT_WORK/added.ignlist" ] || return 0
	while read -r setname addr; do
		[ -n "$setname" ] && [ -n "$addr" ] || continue
		ipset -! del "$setname" "$addr" >/dev/null 2>&1 || return 1
	done <"$HOT_WORK/added.ignlist"
	rm -f "$HOT_WORK/added.ignlist" >/dev/null 2>&1 || true
}

hot_remove_outbound_confirmed() {
	local tag="$1" live_file="$HOT_WORK/prune_live.tags" config="${2:-$XRAY_CONFIG}"
	# A referenced relay may have no rule of its own. Do not remove it
	# (or release its helper) until all surviving dependants are gone.
	jq -e --arg t "$tag" '
		all(.routing.rules[]?;.outboundTag!=$t) and
		all(.routing.balancers[]?; (.fallbackTag != $t) and all(.selector[]?; . != $t and . != ("=" + $t))) and
		all(.burstObservatory.subjectSelector[]?; . != $t and . != ("=" + $t)) and
		all(.outbounds[]?;.proxySettings.tag!=$t and .streamSettings.sockopt.dialerProxy!=$t)
	' "$config" >/dev/null || return 1
	if [ -n "${XAPI_TOOL_BIN:-}" ]; then
		run "$XAPI_TOOL_BIN" handler-remove-outbound --server "$XRAY_API_SERVER" --tag "$tag" >/dev/null 2>&1 || true
	elif [ -n "${XRAY_BIN:-}" ]; then
		run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api rmo --server="$XRAY_API_SERVER" "$tag" >/dev/null 2>&1 || true
	else
		return 1
	fi
	hot_list_outbounds "$live_file" || return 1
	if grep -Fxq "$tag" "$live_file" 2>/dev/null; then
		return 1
	fi
	return 0
}

hot_prune_single_mode_old_outbounds() {
	local tag="" old_id="" want_anytls=0 want_obfs=0 ntype="" obfs_mode="" pid=""
	[ -s "$HOT_WORK/wanted.ids" ] || return 0
	cp -f "$HOT_WORK/wanted.ids" "$HOT_WORK/keep.ids" 2>/dev/null || return 0
	: >"$HOT_WORK/pruned.tags" 2>/dev/null || true
	while IFS= read -r tag; do
		case "$tag" in proxy[0-9]*) ;; *) continue ;; esac
		old_id="${tag#proxy}"
		grep -Fxq "$old_id" "$HOT_WORK/wanted.ids" 2>/dev/null && continue
		if hot_remove_outbound_confirmed "$tag"; then
			sed -i "/^${tag} /d" "$HOT_WORK/new.stamps" 2>/dev/null || true
			printf '%s\n' "$tag" >>"$HOT_WORK/pruned.tags"
		else
			hot_log "移除旧出站 $tag 未获确认，保留其磁盘记录与辅助进程待下次重试。"
			grep -Fxq "$old_id" "$HOT_WORK/keep.ids" 2>/dev/null || printf '%s\n' "$old_id" >>"$HOT_WORK/keep.ids"
		fi
	done <"$HOT_WORK/before.tags"
	if [ -s "$HOT_WORK/pruned.tags" ] && jq --rawfile rm "$HOT_WORK/pruned.tags" '
		($rm | split("\n") | map(select(length>0))) as $drop |
		.outbounds = [.outbounds[] | select((.tag as $t | $drop | index($t)) == null)]
	' "$XRAY_CONFIG" >"$HOT_WORK/pruned.json" 2>/dev/null; then
		hot_copy "$HOT_WORK/pruned.json" "$XRAY_CONFIG" || true
	fi

	# Determine if any kept outbound (wanted or failed-to-remove) still needs anytls or obfs-local.
	while IFS= read -r old_id; do
		[ -n "$old_id" ] || continue
		if [ "$(fss_detect_storage_schema)" = "2" ]; then
			local _nj=""
			_nj="$(fss_v2_get_node_json_by_id "$old_id" 2>/dev/null || true)"
			ntype="$(printf '%s' "$_nj" | sed -n 's/.*"type"[[:space:]]*:[[:space:]]*"\{0,1\}\([0-9][0-9]*\)"\{0,1\}.*/\1/p' | sed -n '1p')"
			obfs_mode="$(printf '%s' "$_nj" | sed -n 's/.*"ss_obfs"[[:space:]]*:[[:space:]]*"\{0,1\}\([^",}]*\)"\{0,1\}.*/\1/p' | sed -n '1p')"
		else
			ntype="$(fss_get_node_field_plain "$old_id" type)"
			obfs_mode="$(fss_get_node_field_plain "$old_id" ss_obfs)"
		fi
		[ "$ntype" = "9" ] && want_anytls=1
		[ "$ntype" = "0" ] && [ "$obfs_mode" = "tls" ] && want_obfs=1
	done <"$HOT_WORK/keep.ids"

	if [ "$want_anytls" = "0" ] && [ -s /var/run/anytls_shunt.pid ]; then
		read -r pid </var/run/anytls_shunt.pid 2>/dev/null || true
		[ -n "$pid" ] && kill "$pid" >/dev/null 2>&1 || true
		rm -f /var/run/anytls_shunt.pid /var/run/anytls_shunt.md5 /tmp/anytls_shunt.json >/dev/null 2>&1
	fi
	if [ "$want_obfs" = "0" ]; then
		if [ -s /var/run/obfs_local.pid ]; then
			read -r pid </var/run/obfs_local.pid 2>/dev/null || true
			[ -n "$pid" ] && kill "$pid" >/dev/null 2>&1 || true
			rm -f /var/run/obfs_local.pid /koolshare/ss/start-obfs.sh >/dev/null 2>&1
		fi
	fi
	if [ -s "$HOT_STATE_DIR/helpers" ]; then
		hot_prune_unused_helpers "$HOT_STATE_DIR/helpers" "$HOT_WORK/keep.ids" "$want_obfs"
	fi
	# Clear stale cached single-node server IP so status view stays accurate.
	dbus remove ss_basic_server_ip >/dev/null 2>&1 || true
	dbus remove ss_basic_server_ip_host >/dev/null 2>&1 || true
}

# Only generated rule files are exchanged. Running transports and their helper
# processes keep their original runtime directory and sockets.
hot_publish() {
	if ! hot_mode_is_shunt; then return 0; fi
	local from="$1" item
	for item in active_rules.tsv target_nodes.txt runtime.meta proxy.meta hot_reload_state.tsv; do
		hot_copy "$from/$item" "$FSS_SHUNT_RUNTIME_DIR/$item" || return 1
	done
	rm -rf "$FSS_SHUNT_RUNTIME_RULE_DIR" || return 1
	cp -R "$from/rules" "$FSS_SHUNT_RUNTIME_RULE_DIR" &&
		hot_copy "$from.domains" "$FSS_SHUNT_RUNTIME_PROXY_FILE" &&
		hot_copy "$from.mirror" "$FSS_SHUNT_RULES_FILE"
}

hot_backup() {
	if [ "${1:-}" = --v2 ]; then txn_backup "$2"; return $?; fi
	if ! hot_mode_is_shunt; then
		cp "$XRAY_CONFIG" "$HOT_WORK/old.json"
		return $?
	fi
	local item
	mkdir -p "$HOT_WORK/old/rules" || return 1
	for item in active_rules.tsv target_nodes.txt runtime.meta proxy.meta hot_reload_state.tsv; do
		[ ! -f "$FSS_SHUNT_RUNTIME_DIR/$item" ] || cp "$FSS_SHUNT_RUNTIME_DIR/$item" "$HOT_WORK/old/$item" || return 1
	done
	cp -R "$FSS_SHUNT_RUNTIME_RULE_DIR/." "$HOT_WORK/old/rules/" &&
		{ [ ! -f "$FSS_SHUNT_RUNTIME_PROXY_FILE" ] || cp "$FSS_SHUNT_RUNTIME_PROXY_FILE" "$HOT_WORK/old.domains"; } &&
		{ [ ! -f "$FSS_SHUNT_RULES_FILE" ] || cp "$FSS_SHUNT_RULES_FILE" "$HOT_WORK/old.mirror"; } &&
		cp "$XRAY_CONFIG" "$HOT_WORK/old.json"
}

hot_remove_added() {
	local tag
	[ -s "$HOT_WORK/added" ] || return 0
	hot_list_outbounds "$HOT_WORK/rollback.tags" || return 1
	awk '{tags[NR]=$0} END {for(i=NR;i;i--) print tags[i]}' "$HOT_WORK/added" >"$HOT_WORK/undo.tags" || return 1
	while IFS= read -r tag; do
		grep -Fxq "$tag" "$HOT_WORK/rollback.tags" || continue
		! grep -Fxq "$tag" "$HOT_WORK/before.tags" || return 1
		run "$XAPI_TOOL_BIN" handler-remove-outbound --server "$XRAY_API_SERVER" --tag "$tag" >/dev/null 2>&1 || :
	done <"$HOT_WORK/undo.tags"
	hot_list_outbounds "$HOT_WORK/rollback.tags" || return 1
	while IFS= read -r tag; do
		if grep -Fxq "$tag" "$HOT_WORK/rollback.tags"; then return 1; fi
	done <"$HOT_WORK/added"
	return 0
}

hot_rollback() {
	if [ "${1:-}" = --v2 ]; then txn_recover; return $?; fi
	local rc=0 core
	apply_progress shunt "恢复原分流配置"
	if [ -s "$HOT_WORK/added" ] || [ -f "$HOT_WORK/routing" ]; then
		core=$(hot_core_id) || core=""
		if [ -z "$core" ] || [ "$core" != "$(cat "$HOT_STATE_DIR/core")" ]; then
			# A new process may legitimately own the same tags.
			hot_restore_fields "$HOT_STATE_DIR/applied"
			return 1
		fi
	fi
	if [ -f "$HOT_WORK/routing" ]; then
		# ListRule cannot distinguish a port-only update. Always replay.
		hot_replace_rules "$HOT_WORK/old.json" || rc=1
	fi
	# Keep any handler still referenced by live rules if the API is unreachable.
	if [ "$rc" = 0 ]; then
		hot_remove_added && hot_stop_helpers "$HOT_WORK/helpers" || rc=1
	fi
	if [ "$rc" = 0 ]; then hot_rollback_ignlist_ips || rc=1; fi
	if [ -f "$HOT_WORK/publishing" ]; then
		if hot_mode_is_shunt; then
			hot_publish "$HOT_WORK/old" && hot_sync_dns || rc=1
		fi
		hot_copy "$HOT_WORK/old.json" "$XRAY_CONFIG" || rc=1
	fi
	[ ! -f "$HOT_WORK/old.stamps" ] || hot_copy "$HOT_WORK/old.stamps" "$HOT_STATE_DIR/stamps" || rc=1
	[ ! -f "$HOT_WORK/old.fields" ] || hot_copy "$HOT_WORK/old.fields" "$HOT_STATE_DIR/applied" || rc=1
	hot_restore_fields "$HOT_STATE_DIR/applied" || rc=1
	return "$rc"
}

hot_apply_transaction() {
	if [ "${1:-}" = --v2 ]; then txn_execute "$2"; return $?; fi
	local cur_hint="" preload_ids="" target="" rc=0
	if hot_mode_is_shunt; then
		apply_progress shunt "生成分流配置"
		hot_prepare_request || { hot_log "生成分流规则失败。"; return 1; }
		if type fss_resolve_current_node_id >/dev/null 2>&1; then
			fss_resolve_current_node_id >/dev/null 2>&1 || true
			cur_hint="${FSS_CURRENT_NODE_ID_RESULT:-}"
		fi
		case "$cur_hint" in ''|*[!0-9]*) ;; *) preload_ids="${cur_hint}" ;; esac
		while IFS= read -r target; do
			case "$target" in ''|*[!0-9]*) continue ;; esac
			preload_ids="${preload_ids:+${preload_ids} }${target}"
		done <"$HOT_WORK/requested"
		target="$(fss_shunt_get_configured_default_target 2>/dev/null || true)"
		case "$target" in ''|*[!0-9]*) ;; *) preload_ids="${preload_ids:+${preload_ids} }${target}" ;; esac
		[ -n "$preload_ids" ] && type fss_shunt_preload_supported_nodes >/dev/null 2>&1 && fss_shunt_preload_supported_nodes $preload_ids
	else
		apply_progress shunt "准备 Xray 节点配置"
	fi
	rc=0; hot_render_rules || rc=$?
	if [ "$rc" != 0 ]; then
		[ "$rc" = 2 ] || hot_log "生成分流/路由规则失败。"
		return "$rc"
	fi
	apply_progress shunt "校验 Xray 活动路由"
	hot_check_live_rules "$XRAY_CONFIG" || { hot_log "Xray 活动路由与已保存的规则不一致。"; return 2; }
	apply_progress shunt "准备目标出站配置"
	rc=0; hot_prepare_outbounds || rc=$?
	if [ "$rc" != 0 ]; then
		[ "$rc" = 2 ] || hot_log "准备目标出站失败。"
		return "$rc"
	fi
	if cmp -s "$HOT_WORK/fields" "$HOT_STATE_DIR/applied" &&
		{ cmp -s "$HOT_WORK/next.json" "$XRAY_CONFIG" || jq -e --slurpfile old "$XRAY_CONFIG" '. == $old[0]' "$HOT_WORK/next.json" >/dev/null; } &&
		[ ! -s "$HOT_WORK/missing" ] &&
		{ ! hot_mode_is_shunt || cmp -s "$HOT_WORK/next.domains" "$FSS_SHUNT_RUNTIME_PROXY_FILE"; }; then
		mv -f "$HOT_WORK/new.stamps" "$HOT_STATE_DIR/stamps" || return 1
		fss_get_node_config_ts 2>/dev/null >"$HOT_STATE_DIR/node_ts" || :
		hot_log "当前配置与已记录基线一致，无需重复热重载。"
		return 0
	fi
	hot_backup || return 1
	hot_ensure_ignlist_ips || return 1
	if [ -s "$HOT_WORK/missing" ]; then apply_progress shunt "向 Xray 添加出站"; fi
	hot_add_outbounds || return 1
	hot_probe_added || return 1
	if hot_mode_is_shunt; then
		apply_progress shunt "向 Xray 载入分流规则"
	else
		apply_progress shunt "切换 Xray 活动出站"
	fi
	touch "$HOT_WORK/routing" && hot_replace_rules "$HOT_WORK/next.json" || return 1
	if hot_mode_is_shunt; then
		apply_progress shunt "保存分流规则"
		touch "$HOT_WORK/publishing" && hot_publish "$HOT_WORK/next" || return 1
		if ! cmp -s "$HOT_WORK/next.domains" "$HOT_WORK/old.domains"; then touch "$HOT_STATE_DIR/dns.pending" || return 1; fi
		hot_sync_dns || return 1
	else
		apply_progress shunt "保存 Xray 配置"
		touch "$HOT_WORK/publishing"
	fi
	hot_copy "$HOT_WORK/next.json" "$XRAY_CONFIG" || return 1
	if ! hot_mode_is_shunt; then
		hot_prune_single_mode_old_outbounds
	fi
	if [ -d "${FSS_SHUNT_SIDECAR_DIR}" ] && [ -f "$HOT_WORK/wanted.ids" ]; then
		local _pf="" _base="" _proto="" _sid="" _stag="" _keep_ids="$HOT_WORK/wanted.ids"
		[ -f "$HOT_WORK/keep.ids" ] && _keep_ids="$HOT_WORK/keep.ids"
		for _pf in "${FSS_SHUNT_SIDECAR_DIR}"/*.pid; do
			[ -f "$_pf" ] || continue
			_base="${_pf##*/}"
			_base="${_base%.pid}"
			_proto="${_base%%_*}"
			_sid="${_base#*_}"
			if ! grep -Fxq "$_sid" "$_keep_ids" 2>/dev/null; then
				_stag="proxy${_sid}"
				if hot_remove_outbound_confirmed "$_stag"; then
					fss_shunt_stop_one_sidecar "$_proto" "$_sid"
					sed -i "/^${_stag} /d" "$HOT_WORK/new.stamps" 2>/dev/null || true
					if jq --arg t "$_stag" '.outbounds = [.outbounds[] | select(.tag != $t)]' "$XRAY_CONFIG" >"$HOT_WORK/pruned.json" 2>/dev/null; then
						hot_copy "$HOT_WORK/pruned.json" "$XRAY_CONFIG" || true
					fi
				else
					hot_log "移除旁路出站 $_stag 未获确认，保留其磁盘记录与旁路进程待下次重试。"
				fi
			fi
		done
	fi
	if [ -s "$HOT_WORK/helpers" ]; then cat "$HOT_WORK/helpers" >>"$HOT_STATE_DIR/helpers" || return 1; fi
	mv -f "$HOT_WORK/new.stamps" "$HOT_STATE_DIR/stamps" || return 1
	fss_get_node_config_ts 2>/dev/null >"$HOT_STATE_DIR/node_ts" || :
	return 0
}

hot_change() {
	local request="$1"
	local core="" saved_mode="" rc=0
	apply_progress shunt "检查 Xray 运行状态"
	hot_require_ready || return $?
	if [ ! -s "$HOT_STATE_DIR/applied" ] || ! core=$(hot_core_id) || [ -z "$core" ] ||
		[ "$(cat "$HOT_STATE_DIR/core" 2>/dev/null)" != "$core" ]; then
		hot_log "运行基线不可用，需要完整应用配置。"
		return 2
	fi
	saved_mode="$(awk '$1=="ss_basic_mode"{print $2; exit}' "$HOT_STATE_DIR/applied" 2>/dev/null | base64 -d 2>/dev/null || true)"
	if [ -n "$saved_mode" ] && [ "$saved_mode" != "${ss_basic_mode}" ]; then
		hot_log "代理模式已变更（${saved_mode} → ${ss_basic_mode}），需要完整应用配置。"
		return 2
	fi
	if [ -d "$HOT_WORK" ]; then
		hot_save_fields "$HOT_STATE_DIR/incoming" && hot_rollback &&
			hot_restore_fields "$HOT_STATE_DIR/incoming" || { hot_log "上次更新未完成，恢复失败。"; return 1; }
		rm -rf "$HOT_WORK"
	fi
	local prep="$HOT_STATE_DIR/prepare.$$"
	mkdir "$prep" || return 1
	cp "$HOT_STATE_DIR/applied" "$prep/old.fields" &&
		cp "$HOT_STATE_DIR/stamps" "$prep/old.stamps" && cp "$HOT_STATE_DIR/stamps" "$prep/new.stamps" &&
		mv "$prep" "$HOT_WORK" || { rm -rf "$prep"; return 1; }
	[ "$request" != revert ] || hot_restore_fields "$HOT_STATE_DIR/base" || return 1
	rc=0
	if hot_save_fields "$HOT_WORK/fields"; then
		hot_apply_transaction || rc=$?
	else
		rc=1
	fi
	if [ "$rc" = 0 ] && mv -f "$HOT_WORK/fields" "$HOT_STATE_DIR/applied"; then
		rm -rf "$HOT_WORK"
		if [ "$request" = revert ]; then hot_log "已回滚到热重载基线。"; else hot_log "热重载完成。"; fi
		return 0
	fi
	if [ "$rc" = 2 ] && [ ! -f "$HOT_WORK/routing" ] && [ ! -s "$HOT_WORK/added" ] && [ ! -f "$HOT_WORK/publishing" ]; then
		rm -rf "$HOT_WORK"
		return 2
	fi
	if hot_rollback; then
		rm -rf "$HOT_WORK"
		apply_progress restored
		hot_log "应用失败，已保留原运行配置和出口。"
	else
		apply_progress restore-failed
		hot_log "热重载回滚未完成，请检查运行状态。"
	fi
	return 1
}

hot_seed_stamps() {
	local tags_file="$1" out_file="$2" tag="" stamp="" tool="" csv="" expected=0 got=0
	# Derive seeded stamps with node-tool node-stamp (batched for Schema 2) so
	# schema-2 sub-JSON fields and chain (type=10) composites match hot_prepare_outbounds() bit-for-bit.
	if [ "$(fss_detect_storage_schema)" = 2 ]; then
		tool="$(fss_pick_node_tool 2>/dev/null || true)"
		if [ -n "$tool" ]; then
			while IFS= read -r tag; do
				[ -n "$tag" ] || continue
				expected=$((expected + 1))
				csv="${csv:+${csv},}${tag#proxy}"
			done <"$tags_file"
			if [ "$expected" -eq 0 ]; then
				: >"$out_file"
				return 0
			fi
			"$tool" node-stamp --ids "$csv" 2>/dev/null | awk -F'\t' 'NF>=2 && $1!="" && $2!="" {print "proxy"$1" "$2}' >"$out_file" || return 1
			got=$(wc -l <"$out_file" 2>/dev/null || echo 0)
			[ "$got" -eq "$expected" ] && return 0
			return 1
		fi
	fi
	while IFS= read -r tag; do
		[ -n "$tag" ] || continue
		stamp=$(hot_node_stamp "${tag#proxy}") && echo "$tag $stamp" || return 1
	done <"$tags_file" >"$out_file"
}

[ "${FSS_HOST_RPC_LIBRARY:-0}" != 1 ] || return 0
umask 077
exec 8>"$HOT_LOCK_FILE"
if [ "$1" = clear ]; then flock -x 8; else flock -n 8; fi || { hot_log "另一项热重载正在执行。"; exit 1; }
trap 'flock -u 8' EXIT
case "$1" in apply|revert|"")
	trap 'trap "" INT TERM HUP; if [ -f "$HOT_WORK/old.fields" ]; then hot_rollback && rm -rf "$HOT_WORK"; fi; exit 1' INT TERM HUP ;;
esac
case "$1" in
apply|"") hot_change apply ;;
revert) hot_change revert ;;
seed)
	hot_require_ready && hot_ensure_state_dir || exit 1
	rm -rf "$HOT_WORK" "$HOT_STATE_DIR/core" "$HOT_STATE_DIR/base" "$HOT_STATE_DIR/applied"
	hot_save_fields "$HOT_STATE_DIR/base" && cp "$HOT_STATE_DIR/base" "$HOT_STATE_DIR/applied" || exit 1
	jq -r '.outbounds[].tag|select(test("^proxy[0-9]+$"))' "$XRAY_CONFIG" >"$HOT_STATE_DIR/seed.tags" || exit 1
	hot_seed_stamps "$HOT_STATE_DIR/seed.tags" "$HOT_STATE_DIR/stamps" &&
		fss_get_node_config_ts 2>/dev/null >"$HOT_STATE_DIR/node_ts" &&
		hot_core_id >"$HOT_STATE_DIR/core" ;;
clear) hot_stop_helpers "$HOT_STATE_DIR/helpers"; hot_stop_helpers "$HOT_WORK/helpers"; rm -rf "$HOT_STATE_DIR" ;;
*) exit 1 ;;
esac
