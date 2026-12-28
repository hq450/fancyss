#!/bin/sh
# Xray gRPC hot-reload RPC library for ss_shunt_live.sh and ss_shunt_managed.sh.

hot_log() {
	echo_date "[hot-reload] $*"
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
	local cfg="$1" wit="${2:-}" chk_h="${3:-0}"
	set -- routing-verify --server "$XRAY_API_SERVER" --config "$cfg"
	[ -z "$wit" ] || set -- "$@" --witnesses "$wit"
	[ "$chk_h" != 1 ] || set -- "$@" --check-handlers
	run "$XAPI_TOOL_BIN" "$@" >/dev/null 2>&1
}

hot_add_outbounds_rpc() {
	local json_file="$1" log_file="$2" rc=0
	if [ -n "${XAPI_TOOL_BIN:-}" ]; then
		run "$XAPI_TOOL_BIN" handler-add-outbound-json --server "$XRAY_API_SERVER" --config "$json_file" >"$log_file" 2>&1 || rc=$?
		if [ "$rc" = 0 ]; then
			return 0
		fi
		if [ "$rc" != 3 ]; then
			return "$rc"
		fi
		hot_log "当前 Xray 核心不支持 JSON 出站直注，回退原生 xray api ado。"
	fi
	run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api ado \
		--server="$XRAY_API_SERVER" "$json_file" >"$log_file" 2>&1
}

hot_render_rules() (
	[ -n "${1:-}" ] || return 2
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
)

hot_write_candidate_config() {
	jq -e --slurpfile add "$HOT_WORK/additions" --slurpfile rules "$HOT_WORK/rules.json" '
		def distinct: length == (unique|length);
		def managed: ((.ruleTag // "") | startswith("fss_m_"));
		select(($rules|length)==1 and ($rules[0]|type=="array" and length>0)) |
		(.routing.rules|to_entries|map(select(.value|managed)|.key)) as $idx |
		# Never move a third-party rule across the managed block.
		select(($idx|length)==0 or ($idx[-1]-$idx[0]+1)==($idx|length)) |
		.routing.rules as $r |
		($idx[0] // ($r|length)) as $at |
		.routing.rules = ($r[:$at] + $rules[0] + $r[($at+($idx|length)):]) |
		select([.routing.rules[].ruleTag|select(.!=null and .!="")]|distinct) |
		.outbounds += $add |
		select([.outbounds[].tag]|distinct)' "$XRAY_CONFIG" >"$HOT_WORK/next.json" || return 1
}

hot_add_outbounds() {
	local id tag
	[ -s "$HOT_WORK/missing" ] || return 0
	if [ ! -s "$HOT_WORK/add.json" ] || [ ! -s "$HOT_WORK/add.batch.tags" ]; then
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
	fi
	# Record intent before RPC for every tag in the batch: a partial failure
	# may still have registered earlier outbounds in the batch.
	cat "$HOT_WORK/add.batch.tags" >>"$HOT_WORK/added" || return 1
	hot_log "动态批量添加 Xray 出站（$(wc -l <"$HOT_WORK/add.batch.tags" | tr -d ' ') 个）。"
	if ! hot_add_outbounds_rpc "$HOT_WORK/add.json" "$HOT_WORK/ado.log"; then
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
}

hot_replace_rules() {
	local cfg="$1" wit="${2:-}" rc=0
	[ -n "${XAPI_TOOL_BIN:-}" ] || return 1
	set -- routing-replace-rules --server "$XRAY_API_SERVER" --config "$cfg" --verify
	[ -z "$wit" ] || set -- "$@" --witnesses "$wit"
	run "$XAPI_TOOL_BIN" "$@" >"$HOT_WORK/adrules.log" 2>&1 || rc=$?
	if [ "$rc" = 0 ]; then
		return 0
	fi
	# Only a validated native-only condition may request a second
	# decoder. Unknown fields can silently disappear in Go JSON.
	if [ "$rc" != 3 ]; then
		[ "$rc" != 4 ] || hot_log "规则含无效或未支持的条件，已阻止下发。"
		return "$rc"
	fi
	hot_log "规则含仅原生 API 支持的条件，改用 Xray adrules。"
	run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api adrules \
		--server="$XRAY_API_SERVER" "$cfg" >/dev/null 2>&1 && hot_check_live_rules "$cfg" "$wit"
}

hot_copy() {
	local src="$1" dst="$2" tmp="${2}.tmp.$$"
	if [ ! -f "$src" ]; then rm -f "$dst"; return $?; fi
	cmp -s "$src" "$dst" && return 0
	cp "$src" "$tmp" && mv -f "$tmp" "$dst" && return 0
	rm -f "$tmp"
	return 1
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
