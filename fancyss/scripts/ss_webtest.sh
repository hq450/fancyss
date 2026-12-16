#!/bin/sh

# fancyss script for asuswrt/merlin based router with software center

. /koolshare/scripts/ss_admin_policy.sh
if fss_admin_uint "$1"; then
	case "$#:$2" in
	1:) case "${FSS_ADMIN_RPC:-0}:$1" in 0:0|0:1|0:2|0:3) ;; *) fss_admin_reject_rpc "$1"; exit 1 ;; esac ;;
	2:0|2:1|2:2|2:3|2:web_webtest|2:manual_webtest|2:close_latency_test|2:stop_webtest|2:clear_webtest|2:schedule_warm|2:schedule_node_direct_refresh) ;;
	3:single_test) fss_admin_known_node "$3" || { fss_admin_reject_rpc "$1"; exit 1; } ;;
	3:group_webtest) fss_admin_node_spec "$3" || { fss_admin_reject_rpc "$1"; exit 1; } ;;
	*) fss_admin_reject_rpc "$1"; exit 1 ;;
	esac
fi
unset FSS_ADMIN_RPC

FSS_BASE_SKIP_SHUNT_SOURCE=1
FSS_BASE_EAGER_NODE_ENV=0
FSS_BASE_SKIP_ACL_INIT=1
source /koolshare/scripts/ss_base.sh
unset FSS_BASE_SKIP_SHUNT_SOURCE FSS_BASE_EAGER_NODE_ENV FSS_BASE_SKIP_ACL_INIT
source /koolshare/scripts/ss_webtest_gen.sh
LOGTIME1=⌚$(TZ=UTC-8 date -R "+%H:%M:%S")
TMP2=/tmp/fancyss_webtest
WT_WEBTEST_FILE=/tmp/upload/webtest.txt
WT_WEBTEST_STREAM=/tmp/upload/webtest.stream
WT_WEBTEST_BACKUP=/tmp/upload/webtest_bakcup.txt
WT_WEBTEST_HISTORY=/tmp/upload/webtest_history.txt
WT_WEBTEST_STOP_FLAG=/tmp/webtest.stop
WT_WEBTEST_PID_FILE=/tmp/webtest.pid
WT_WEBTEST_STATE_LOCK=/tmp/webtest.state.lock
WT_SINGLE_LOCK=/tmp/webtest.single.lock
WT_SINGLE_MUTEX=/tmp/webtest.single.mutex
WT_FILE_LOCK=/tmp/webtest.file.lock
WT_SINGLE_FINALIZED=0
WT_SINGLE_TARGET_NODE=""
WT_SERVER_RESOLV_MODE="1"
WT_NODE_CACHE_DIR=""
WT_NODE_ACTIVE_ID=""
WT_NODE_ACTIVE_JSON=""
WT_PREVIEW_READY=0
WT_GROUP_ORDER_PREPARED=0
WT_GROUP_CURRENT_TAG=""
WT_GROUP_CURRENT_FILE=""
WT_GROUP_PREVIEW_FILE=""
WT_WEBTEST_STATE_FILE=""
WT_BATCH_ACTIVE=0
WT_BATCH_FINALIZED=0
WT_BATCH_ABORT_REASON=""
WT_PARTIAL_BATCH="${WT_PARTIAL_BATCH:-0}"
WT_GROUP_TARGET_SPEC="${WT_GROUP_TARGET_SPEC:-}"
WT_WEBTEST_CACHE_REV="1"
WT_WEBTEST_CACHE_GEN_REV="$FSS_WEBTEST_CACHE_GEN_REV"
WT_WEBTEST_CACHE_LOCK="/tmp/fss_webtest_cache.lock"
WT_WEBTEST_CACHE_STATE_DIR="/tmp/fancyss_cache_state"
WT_WEBTEST_CACHE_STATE_FILE="${WT_WEBTEST_CACHE_STATE_DIR}/webtest.state"
WT_MEM_TIER_MID_MB="768"
WT_MEM_TIER_HIGH_MB="1536"
WT_PERF_READY="0"
LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')
WT_CAN_HTTP_RESPONSE=0

wt_http_response() {
	[ "${WT_CAN_HTTP_RESPONSE}" = "1" ] || return 0
	http_response "$@" >/dev/null 2>&1
}

wt_cache_log() {
	[ "${WT_CACHE_LOGGING}" = "1" ] || return 0
	echo_date "$@"
}

wt_cache_state_count_ids() {
	local ids_file="$1"
	local count="0"

	[ -f "${ids_file}" ] || {
		printf '%s' "0"
		return 0
	}
	count=$(wc -l < "${ids_file}" | tr -d ' ')
	[ -n "${count}" ] || count="0"
	printf '%s' "${count}"
}

wt_cache_state_write() {
	local status="$1"
	local phase="$2"
	local reason="$3"
	local ids_file="$4"
	local message="$5"
	local target_count=""

	mkdir -p "${WT_WEBTEST_CACHE_STATE_DIR}" >/dev/null 2>&1 || return 1
	target_count="$(wt_cache_state_count_ids "${ids_file}")"
	cat > "${WT_WEBTEST_CACHE_STATE_FILE}.tmp.$$" <<-EOF
		status=${status}
		phase=${phase}
		reason=${reason}
		pid=$$
		target_count=${target_count}
		message=${message}
		updated_at=$(date +%s)
	EOF
	mv -f "${WT_WEBTEST_CACHE_STATE_FILE}.tmp.$$" "${WT_WEBTEST_CACHE_STATE_FILE}"
}

wt_cache_state_get() {
	local key="$1"

	[ -n "${key}" ] || return 1
	[ -f "${WT_WEBTEST_CACHE_STATE_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${WT_WEBTEST_CACHE_STATE_FILE}" | sed -n '1p'
}

wt_cache_state_begin() {
	local reason="$1"
	local ids_file="$2"
	local message="$3"
	wt_cache_state_write "building" "init" "${reason}" "${ids_file}" "${message}"
}

wt_cache_state_phase() {
	local phase="$1"
	local reason="$2"
	local ids_file="$3"
	local message="$4"
	wt_cache_state_write "building" "${phase}" "${reason}" "${ids_file}" "${message}"
}

wt_cache_state_ready() {
	local reason="$1"
	local ids_file="$2"
	local message="$3"
	wt_cache_state_write "ready" "done" "${reason}" "${ids_file}" "${message}"
}

wt_cache_state_failed() {
	local reason="$1"
	local ids_file="$2"
	local message="$3"
	wt_cache_state_write "failed" "failed" "${reason}" "${ids_file}" "${message}"
}

wt_cache_state_is_building() {
	[ "$(wt_cache_state_get "status")" = "building" ]
}

wt_pick_node_tool() {
	if command -v node-tool >/dev/null 2>&1; then
		if "$(command -v node-tool)" version >/dev/null 2>&1; then
			command -v node-tool
			return 0
		fi
	fi
	if [ -x "/koolshare/bin/node-tool" ];then
		if /koolshare/bin/node-tool version >/dev/null 2>&1; then
			echo "/koolshare/bin/node-tool"
			return 0
		fi
	fi
	return 1
}

wt_try_node_tool_webtest_cache() {
	local ids_file="$1"
	local node_tool=""

	[ -f "${ids_file}" ] || return 1
	node_tool="$(wt_pick_node_tool 2>/dev/null)" || return 1
	"${node_tool}" warm-cache --webtest --effective --ids-file "${ids_file}" >/dev/null 2>&1 || return 1
	wt_cache_log "ℹ️通过node-tool构建/复用webtest节点配置缓存。"
	wt_log_node_tool_webtest_summary
	return 0
}

wt_try_node_tool_webtest_cache_all() {
	local node_tool=""

	node_tool="$(wt_pick_node_tool 2>/dev/null)" || return 1
	"${node_tool}" warm-cache --webtest --effective >/dev/null 2>&1 || return 1
	wt_cache_log "ℹ️通过node-tool构建/复用webtest节点配置缓存。"
	wt_log_node_tool_webtest_summary
	return 0
}

wt_try_node_tool_webtest_groups() {
	local node_tool=""

	node_tool="$(wt_pick_node_tool 2>/dev/null)" || return 1
	"${node_tool}" webtest-groups --effective --output-dir "${TMP2}" >/dev/null 2>&1 || return 1
	wt_cache_log "ℹ️通过node-tool生成webtest分组清单。"
	return 0
}

wt_is_pure_socks_node() {
	local node_id="$1"
	local ntype="" use_json="" xprot="" xjson="" proto=""

	[ -n "${node_id}" ] || return 1
	ntype="$(wt_node_get type "${node_id}")"
	[ "${ntype}" = "4" ] || [ "${ntype}" = "3" ] || return 1
	if [ "${ntype}" = "4" ]; then
		use_json="$(wt_node_get_plain xray_use_json "${node_id}")"
		[ "${use_json}" = "1" ] || return 1
		xprot="$(wt_node_get_plain xray_prot "${node_id}")"
		if [ "${xprot}" = "socks" ] || [ "${xprot}" = "socks5" ]; then
			return 0
		fi
		xjson="$(wt_node_get_plain xray_json "${node_id}")"
	else
		use_json="$(wt_node_get_plain v2ray_use_json "${node_id}")"
		[ "${use_json}" = "1" ] || return 1
		xjson="$(wt_node_get_plain v2ray_json "${node_id}")"
	fi
	[ -n "${xjson}" ] || return 1
	case "${xjson}" in
	'{'*) ;;
	*) xjson="$(printf '%s' "${xjson}" | base64_decode 2>/dev/null)" ;;
	esac
	[ -n "${xjson}" ] || return 1
	proto="$(printf '%s' "${xjson}" | jq -r '(.outbound // (.outbounds[0] // {})) | (.protocol // "") | ascii_downcase' 2>/dev/null)"
	[ "${proto}" = "socks" ] || [ "${proto}" = "socks5" ]
}

wt_exclude_pure_socks_from_groups() {
	local skip_file="${TMP2}/wt_skip_socks.txt"
	local jq_bin="" json_files="" gf="" tmp_f=""
	local cand_id=""

	rm -f "${skip_file}" >/dev/null 2>&1
	: > "${skip_file}"
	if [ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ]; then
		jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
		json_files="$(find "${WT_NODE_CACHE_DIR}" -maxdepth 1 -type f -name '*.json' 2>/dev/null)"
		if [ -n "${json_files}" ]; then
			"${jq_bin}" -r '
				select((.type == "4" and .xray_use_json == "1") or (.type == "3" and .v2ray_use_json == "1"))
				| (if .type == "4" then (.xray_prot // "") else "" end | ascii_downcase) as $xp
				| (if .type == "4" then (.xray_json // "") else (.v2ray_json // "") end) as $raw
				| (if ($xp == "socks" or $xp == "socks5") then true
				   elif ($raw | type) == "string" and ($raw | startswith("{")) then
				     ((try ($raw | fromjson) catch {}) | (.outbound // (.outbounds[0] // {})) | (.protocol // "") | ascii_downcase | (. == "socks" or . == "socks5"))
				   else false end) as $is_socks
				| select($is_socks)
				| (._id // (input_filename | split("/")[-1] | rtrimstr(".json")))
			' ${json_files} 2>/dev/null | sort -un > "${skip_file}" || : > "${skip_file}"
		fi
	elif [ -s "${TMP2}/nodes_index.txt" ]; then
		awk -F '|' '$2 == "04" || $2 == "03" { print $1 }' "${TMP2}/nodes_index.txt" | while read -r cand_id
		do
			[ -n "${cand_id}" ] || continue
			wt_is_pure_socks_node "${cand_id}" && printf '%s\n' "${cand_id}" >> "${skip_file}"
		done
	fi
	[ -s "${skip_file}" ] || {
		rm -f "${skip_file}" >/dev/null 2>&1
		return 0
	}
	for gf in "${TMP2}/wt_xray_group.txt" "${TMP2}"/wt_*_04.txt "${TMP2}"/wt_*_03.txt
	do
		[ -f "${gf}" ] || continue
		tmp_f="${gf}.nosocks.$$"
		awk '
			NR == FNR { skip[$1] = 1; next }
			!($1 in skip) { print }
		' "${skip_file}" "${gf}" > "${tmp_f}" 2>/dev/null && mv -f "${tmp_f}" "${gf}" || rm -f "${tmp_f}" >/dev/null 2>&1
		if [ ! -s "${gf}" ]; then
			rm -f "${gf}" >/dev/null 2>&1
			if [ -f "${TMP2}/nodes_file_name.txt" ]; then
				awk -v target="${gf}" '$0 != target { print }' "${TMP2}/nodes_file_name.txt" > "${TMP2}/nodes_file_name.txt.tmp.$$" 2>/dev/null && mv -f "${TMP2}/nodes_file_name.txt.tmp.$$" "${TMP2}/nodes_file_name.txt" || rm -f "${TMP2}/nodes_file_name.txt.tmp.$$" >/dev/null 2>&1
			fi
		fi
	done
}

wt_chain_resolve_target_exists() {
	local tid="$1" tident="$2"
	local found_id="" cur_ident="" cur_type=""

	if [ -n "${tid}" ]; then
		cur_type="$(wt_node_get type "${tid}")"
		if [ -n "${cur_type}" ]; then
			if [ -z "${tident}" ]; then
				printf '%s' "${tid}"
				return 0
			fi
			cur_ident="$(wt_node_get_plain _identity "${tid}")"
			[ -n "${cur_ident}" ] || cur_ident="$(wt_node_get_plain identity "${tid}")"
			if [ -z "${cur_ident}" ] || [ "${cur_ident}" = "${tident}" ]; then
				printf '%s' "${tid}"
				return 0
			fi
		fi
	fi
	if [ -n "${tident}" ] && type fss_find_node_id_by_identity >/dev/null 2>&1; then
		found_id="$(fss_find_node_id_by_identity "${tident}" 2>/dev/null)"
		if [ -n "${found_id}" ]; then
			printf '%s' "${found_id}"
			return 0
		fi
	fi
	return 1
}

wt_chain_broken_state() {
	local node_id="$1"
	local ntype="" jq_bin="" json_files="" state=""
	local r_id="" r_ident="" l_id="" l_ident="" r_res="" l_res=""

	[ -n "${node_id}" ] || return 1
	ntype="$(wt_node_get type "${node_id}")"
	[ "${ntype}" = "10" ] || return 1

	if [ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ] && [ -f "${WT_NODE_CACHE_DIR}/${node_id}.json" ]; then
		jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
		json_files="$(find "${WT_NODE_CACHE_DIR}" -maxdepth 1 -type f -name '*.json' 2>/dev/null)"
		if [ -n "${json_files}" ]; then
			state="$("${jq_bin}" -rs --arg nid "${node_id}" '
				(reduce .[] as $n ({}; .[(($n._id // "") | tostring)] = $n)) as $by_id
				| (reduce .[] as $n ({}; (($n._identity // $n.identity // "") | tostring) as $idn | if $idn != "" then .[$idn] = (($n._id // "") | tostring) else . end)) as $by_ident
				| def resolve($tid; $tident):
				    ($tid // "" | tostring) as $id
				    | ($tident // "" | tostring) as $idn
				    | if ($id != "" and ($by_id[$id] != null) and ($idn == "" or (($by_id[$id]._identity // $by_id[$id].identity // "") | tostring) == "" or (($by_id[$id]._identity // $by_id[$id].identity // "") | tostring) == $idn)) then $id
				      elif ($idn != "" and ($by_ident[$idn] != null)) then $by_ident[$idn]
				      else "" end;
				($by_id[$nid] // null) as $c
				| if ($c == null or (($c.type // "") | tostring) != "10") then ""
				  else
				    resolve($c.chain_relay_id; $c.chain_relay_identity) as $r
				    | resolve($c.chain_landing_id; $c.chain_landing_identity) as $l
				    | if ($r == "" and $l == "") then "broken_both"
				      elif ($r == "") then "broken_relay"
				      elif ($l == "") then "broken_landing"
				      elif ($r == $l) then "broken_chain"
				      else "" end
				  end
			' ${json_files} 2>/dev/null)"
			if [ -n "${state}" ]; then
				printf '%s' "${state}"
				return 0
			fi
			return 1
		fi
	fi

	r_id="$(wt_node_get_plain chain_relay_id "${node_id}")"
	r_ident="$(wt_node_get_plain chain_relay_identity "${node_id}")"
	l_id="$(wt_node_get_plain chain_landing_id "${node_id}")"
	l_ident="$(wt_node_get_plain chain_landing_identity "${node_id}")"
	r_res="$(wt_chain_resolve_target_exists "${r_id}" "${r_ident}" 2>/dev/null || true)"
	l_res="$(wt_chain_resolve_target_exists "${l_id}" "${l_ident}" 2>/dev/null || true)"
	if [ -z "${r_res}" ] && [ -z "${l_res}" ]; then
		printf 'broken_both'
		return 0
	elif [ -z "${r_res}" ]; then
		printf 'broken_relay'
		return 0
	elif [ -z "${l_res}" ]; then
		printf 'broken_landing'
		return 0
	elif [ "${r_res}" = "${l_res}" ]; then
		printf 'broken_chain'
		return 0
	fi
	return 1
}

wt_exclude_broken_chains_from_groups() {
	local skip_file="${TMP2}/wt_skip_chains.txt"
	local skip_ids="${TMP2}/wt_skip_chains_ids.txt"
	local jq_bin="" json_files="" gf="" tmp_f=""
	local cand_id="" cstate=""

	rm -f "${skip_file}" "${skip_ids}" >/dev/null 2>&1
	: > "${skip_file}"
	if [ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ]; then
		jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
		json_files="$(find "${WT_NODE_CACHE_DIR}" -maxdepth 1 -type f -name '*.json' 2>/dev/null)"
		if [ -n "${json_files}" ]; then
			"${jq_bin}" -rs '
				(reduce .[] as $n ({}; .[(($n._id // "") | tostring)] = $n)) as $by_id
				| (reduce .[] as $n ({}; (($n._identity // $n.identity // "") | tostring) as $idn | if $idn != "" then .[$idn] = (($n._id // "") | tostring) else . end)) as $by_ident
				| def resolve($tid; $tident):
				    ($tid // "" | tostring) as $id
				    | ($tident // "" | tostring) as $idn
				    | if ($id != "" and ($by_id[$id] != null) and ($idn == "" or (($by_id[$id]._identity // $by_id[$id].identity // "") | tostring) == "" or (($by_id[$id]._identity // $by_id[$id].identity // "") | tostring) == $idn)) then $id
				      elif ($idn != "" and ($by_ident[$idn] != null)) then $by_ident[$idn]
				      else "" end;
				.[]
				| select(((.type // "") | tostring) == "10")
				| resolve(.chain_relay_id; .chain_relay_identity) as $r
				| resolve(.chain_landing_id; .chain_landing_identity) as $l
				| (if ($r == "" and $l == "") then "broken_both"
				   elif ($r == "") then "broken_relay"
				   elif ($l == "") then "broken_landing"
				   elif ($r == $l) then "broken_chain"
				   else "" end) as $st
				| select($st != "")
				| "\((._id // "") | tostring)\t\($st)"
			' ${json_files} 2>/dev/null | sort -u > "${skip_file}" || : > "${skip_file}"
		fi
	elif [ -s "${TMP2}/nodes_index.txt" ]; then
		awk -F '|' '$2 == "10" { print $1 }' "${TMP2}/nodes_index.txt" | while read -r cand_id
		do
			[ -n "${cand_id}" ] || continue
			cstate="$(wt_chain_broken_state "${cand_id}" 2>/dev/null || true)"
			[ -n "${cstate}" ] && printf '%s\t%s\n' "${cand_id}" "${cstate}" >> "${skip_file}"
		done
	fi
	[ -s "${skip_file}" ] || {
		rm -f "${skip_file}" "${skip_ids}" >/dev/null 2>&1
		return 0
	}
	cut -f1 "${skip_file}" > "${skip_ids}" 2>/dev/null
	for gf in "${TMP2}/wt_xray_group.txt" "${TMP2}"/wt_*_10.txt
	do
		[ -f "${gf}" ] || continue
		tmp_f="${gf}.nochain.$$"
		awk '
			NR == FNR { skip[$1] = 1; next }
			!($1 in skip) { print }
		' "${skip_ids}" "${gf}" > "${tmp_f}" 2>/dev/null && mv -f "${tmp_f}" "${gf}" || rm -f "${tmp_f}" >/dev/null 2>&1
		if [ ! -s "${gf}" ]; then
			rm -f "${gf}" >/dev/null 2>&1
			if [ -f "${TMP2}/nodes_file_name.txt" ]; then
				awk -v target="${gf}" '$0 != target { print }' "${TMP2}/nodes_file_name.txt" > "${TMP2}/nodes_file_name.txt.tmp.$$" 2>/dev/null && mv -f "${TMP2}/nodes_file_name.txt.tmp.$$" "${TMP2}/nodes_file_name.txt" || rm -f "${TMP2}/nodes_file_name.txt.tmp.$$" >/dev/null 2>&1
			fi
		fi
	done
	rm -f "${skip_ids}" >/dev/null 2>&1
}

wt_get_xray_version() {
	if [ -z "${WT_XRAY_VERSION:-}" ] && [ -x "/koolshare/bin/xray" ]; then
		WT_XRAY_VERSION=$(/koolshare/bin/xray version 2>/dev/null | awk 'NR==1{print $2; exit}')
	fi
	printf '%s' "${WT_XRAY_VERSION:-}"
}

wt_get_node_rev() {
	local node_id="$1"
	local jq_bin="" rev=""
	[ -n "${node_id}" ] || { printf '0'; return 0; }
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	if [ -n "${WT_NODE_CACHE_DIR}" ] && [ -f "${WT_NODE_CACHE_DIR}/${node_id}.json" ]; then
		rev=$("${jq_bin}" -r '._rev // 0' "${WT_NODE_CACHE_DIR}/${node_id}.json" 2>/dev/null)
	elif [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ]; then
		rev=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null | "${jq_bin}" -r '._rev // 0' 2>/dev/null)
	fi
	case "${rev}" in
		''|*[!0-9]*) rev="0" ;;
	esac
	printf '%s' "${rev}"
}

wt_cfg_err_map_read_json() {
	local raw_b64="" decoded="" jq_bin=""
	raw_b64="$(dbus get fss_data_cfg_err_map 2>/dev/null)"
	[ -n "${raw_b64}" ] || { printf '{}'; return 0; }
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	decoded="$(fss_b64_decode "${raw_b64}" 2>/dev/null | "${jq_bin}" -c 'if type=="object" then . else {} end' 2>/dev/null)" || decoded=""
	[ -n "${decoded}" ] && printf '%s' "${decoded}" || printf '{}'
}

wt_cfg_err_map_write_json() {
	local map_json="$1"
	local xver="${2:-}"
	local jq_bin="" compact="" count="0"
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	compact="$(printf '%s' "${map_json}" | "${jq_bin}" -c 'if type=="object" then . else {} end' 2>/dev/null)" || compact="{}"
	count="$(printf '%s' "${compact}" | "${jq_bin}" -r 'keys | length' 2>/dev/null)" || count="0"
	if [ "${count}" = "0" ] || [ "${compact}" = "{}" ]; then
		dbus remove fss_data_cfg_err_map >/dev/null 2>&1 || true
	else
		dbus set fss_data_cfg_err_map="$(fss_b64_encode "${compact}")" >/dev/null 2>&1 || true
	fi
	[ -n "${xver}" ] && dbus set fss_data_xray_ver="${xver}" >/dev/null 2>&1 || true
}

wt_cfg_err_map_record() {
	local node_id="$1"
	local raw_err="$2"
	local jq_bin="" xver="" rev="" cur_map="" new_map="" clean_err=""
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	[ -n "${node_id}" ] || return 0
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	xver="$(wt_get_xray_version)"
	rev="$(wt_get_node_rev "${node_id}")"
	clean_err="$(printf '%s' "${raw_err}" | tr '\r\n\t' '   ' | sed 's/  */ /g; s/^ //; s/ $//' | cut -c1-160)"
	[ -n "${clean_err}" ] || clean_err="xray rejected node config"
	cur_map="$(wt_cfg_err_map_read_json)"
	new_map="$(printf '%s' "${cur_map}" | "${jq_bin}" -c \
		--arg id "${node_id}" \
		--arg err "${clean_err}" \
		--arg xver "${xver}" \
		--argjson rev "${rev}" \
		'.[$id] = {"err": $err, "xver": $xver, "rev": $rev}' 2>/dev/null)" || return 1
	wt_cfg_err_map_write_json "${new_map}" "${xver}"
}

wt_cfg_err_map_clear_node() {
	local node_id="$1"
	local raw_b64="" jq_bin="" cur_map="" new_map=""
	[ -n "${node_id}" ] || return 0
	raw_b64="$(dbus get fss_data_cfg_err_map 2>/dev/null)"
	[ -n "${raw_b64}" ] || return 0
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	cur_map="$(wt_cfg_err_map_read_json)"
	printf '%s' "${cur_map}" | "${jq_bin}" -e --arg id "${node_id}" 'has($id)' >/dev/null 2>&1 || return 0
	new_map="$(printf '%s' "${cur_map}" | "${jq_bin}" -c --arg id "${node_id}" 'del(.[$id])' 2>/dev/null)" || return 0
	wt_cfg_err_map_write_json "${new_map}"
}

wt_exclude_cfg_err_nodes_from_groups() {
	local raw_b64="" skip_file="${TMP2}/wt_skip_cfg_err.txt" skip_ids="${TMP2}/wt_skip_cfg_err_ids.txt"
	local jq_bin="" xver="" cur_map="" pruned_map="" json_files="" gf="" tmp_f=""
	rm -f "${skip_file}" "${skip_ids}" >/dev/null 2>&1
	raw_b64="$(dbus get fss_data_cfg_err_map 2>/dev/null)"
	[ -n "${raw_b64}" ] || return 0
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	xver="$(wt_get_xray_version)"
	cur_map="$(wt_cfg_err_map_read_json)"
	[ "${cur_map}" != "{}" ] || return 0
	[ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ] || wt_prepare_node_cache >/dev/null 2>&1 || true
	[ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ] || return 0
	json_files="$(find "${WT_NODE_CACHE_DIR}" -maxdepth 1 -type f -name '*.json' 2>/dev/null)"
	[ -n "${json_files}" ] || return 0

	# Single jq pass: validate active entries (same xray ver + same node _rev), prune stale entries, and cascade to dependent chains.
	"${jq_bin}" -rsc --arg xver "${xver}" --argjson err_map "${cur_map}" '
		(reduce .[] as $n ({}; .[(($n._id // "") | tostring)] = $n)) as $by_id
		| (reduce .[] as $n ({}; (($n._identity // $n.identity // "") | tostring) as $idn | if $idn != "" then .[$idn] = (($n._id // "") | tostring) else . end)) as $by_ident
		| def resolve($tid; $tident):
		    ($tid // "" | tostring) as $id
		    | ($tident // "" | tostring) as $idn
		    | if ($id != "" and ($by_id[$id] != null) and ($idn == "" or (($by_id[$id]._identity // $by_id[$id].identity // "") | tostring) == "" or (($by_id[$id]._identity // $by_id[$id].identity // "") | tostring) == $idn)) then $id
		      elif ($idn != "" and ($by_ident[$idn] != null)) then $by_ident[$idn]
		      else "" end;
		(reduce ($err_map | to_entries[]) as $e ({};
			($by_id[$e.key]) as $n
			| if ($n != null and (($e.value.xver // "") == $xver) and ((($e.value.rev // -1) | tonumber? // -1) == ((($n._rev // 0) | tonumber? // 0)))) then
				.[$e.key] = $e.value
			  else . end
		)) as $valid_map
		| (
			($valid_map | keys[]) ,
			(
				.[]
				| select(((.type // "") | tostring) == "10")
				| resolve(.chain_relay_id; .chain_relay_identity) as $r
				| resolve(.chain_landing_id; .chain_landing_identity) as $l
				| select(($r != "" and ($valid_map[$r] != null)) or ($l != "" and ($valid_map[$l] != null)))
				| (._id // "" | tostring)
			)
		) as $skip_id
		| {
			"pruned": $valid_map,
			"skip_id": $skip_id
		}
	' ${json_files} 2>/dev/null > "${TMP2}/wt_cfg_err_eval.$$.jsonl" || {
		rm -f "${TMP2}/wt_cfg_err_eval.$$.jsonl"
		return 0
	}

	if [ -s "${TMP2}/wt_cfg_err_eval.$$.jsonl" ]; then
		pruned_map="$(head -n 1 "${TMP2}/wt_cfg_err_eval.$$.jsonl" | "${jq_bin}" -c '.pruned // {}' 2>/dev/null)" || pruned_map="{}"
		"${jq_bin}" -r '.skip_id // empty' "${TMP2}/wt_cfg_err_eval.$$.jsonl" 2>/dev/null | awk 'NF && !seen[$0]++ { print $0 "\tconfig_err" }' > "${skip_file}"
	else
		# All entries in cur_map are stale (e.g., xray upgraded or all poison nodes edited/deleted) -> prune map cleanly!
		pruned_map="{}"
		: > "${skip_file}"
	fi
	rm -f "${TMP2}/wt_cfg_err_eval.$$.jsonl"
	if [ "${pruned_map}" != "${cur_map}" ]; then
		wt_cfg_err_map_write_json "${pruned_map}" "${xver}"
	fi
	[ -s "${skip_file}" ] || {
		rm -f "${skip_file}" "${skip_ids}" >/dev/null 2>&1
		return 0
	}
	cut -f1 "${skip_file}" > "${skip_ids}" 2>/dev/null
	for gf in "${TMP2}/wt_xray_group.txt" "${TMP2}"/wt_*.txt
	do
		[ -f "${gf}" ] || continue
		case "${gf}" in
			"${TMP2}/wt_display_order.txt"|"${TMP2}/wt_skip_"*) continue ;;
		esac
		tmp_f="${gf}.nocfgerr.$$"
		awk '
			NR == FNR { skip[$1] = 1; next }
			!($1 in skip) { print }
		' "${skip_ids}" "${gf}" > "${tmp_f}" 2>/dev/null && mv -f "${tmp_f}" "${gf}" || rm -f "${tmp_f}" >/dev/null 2>&1
		if [ ! -s "${gf}" ]; then
			rm -f "${gf}" >/dev/null 2>&1
			if [ -f "${TMP2}/nodes_file_name.txt" ]; then
				awk -v target="${gf}" '$0 != target { print }' "${TMP2}/nodes_file_name.txt" > "${TMP2}/nodes_file_name.txt.tmp.$$" 2>/dev/null && mv -f "${TMP2}/nodes_file_name.txt.tmp.$$" "${TMP2}/nodes_file_name.txt" || rm -f "${TMP2}/nodes_file_name.txt.tmp.$$" >/dev/null 2>&1
			fi
		fi
	done
	rm -f "${skip_ids}" >/dev/null 2>&1
}

wt_exclude_static_retired_from_groups() {
	local skip_file="${TMP2}/wt_skip_cfg_err.txt"
	local skip_ids="${TMP2}/wt_skip_static_retired_ids.txt"
	local jq_bin="" cand_files="" gf="" tmp_f=""
	[ -n "${FSS_XRAY_RETIRED_JQ:-}" ] || return 0
	[ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ] || wt_prepare_node_cache >/dev/null 2>&1 || true
	[ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ] || return 0
	[ -s "${TMP2}/nodes_index.txt" ] || return 0
	# Scan type 03 / 04 / 05 / 08 JSON files (VMess / VLESS / Trojan / Hysteria2)
	cand_files=$(awk -F '|' -v nd="${WT_NODE_CACHE_DIR}" '($2 == "03" || $2 == "04" || $2 == "05" || $2 == "08") && $1 != "" { print nd "/" $1 ".json" }' "${TMP2}/nodes_index.txt" 2>/dev/null)
	[ -n "${cand_files}" ] || return 0
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	rm -f "${skip_ids}" >/dev/null 2>&1
	printf '%s\n' "${cand_files}" | xargs "${jq_bin}" -r "${FSS_XRAY_RETIRED_JQ}"'
		select(retired_transport)
		| ((._id // "") | tostring)
	' 2>/dev/null | awk 'NF && !seen[$0]++ { print }' > "${skip_ids}" || : > "${skip_ids}"
	[ -s "${skip_ids}" ] || {
		rm -f "${skip_ids}" >/dev/null 2>&1
		return 0
	}
	# Cascade to chain nodes referencing any static-retired node
	if [ -d "${WT_NODE_CACHE_DIR}" ]; then
		local chain_files=""
		chain_files=$(awk -F '|' -v nd="${WT_NODE_CACHE_DIR}" '$2 == "10" && $1 != "" { print nd "/" $1 ".json" }' "${TMP2}/nodes_index.txt" 2>/dev/null)
		if [ -n "${chain_files}" ]; then
			local bad_json=""
			bad_json=$("${jq_bin}" -Rsc 'split("\n") | map(select(length>0)) | reduce .[] as $id ({}; .[$id]=true)' "${skip_ids}" 2>/dev/null) || bad_json="{}"
			"${jq_bin}" -r --argjson bad "${bad_json}" '
				select((($bad[(.chain_relay_id // "" | tostring)] // false) == true) or (($bad[(.chain_landing_id // "" | tostring)] // false) == true))
				| ((._id // "") | tostring)
			' ${chain_files} 2>/dev/null >> "${skip_ids}" || true
			sort -u "${skip_ids}" -o "${skip_ids}" 2>/dev/null || true
		fi
	fi
	awk '{ print $1 "\tconfig_err" }' "${skip_ids}" >> "${skip_file}"
	sort -u "${skip_file}" -o "${skip_file}" 2>/dev/null || true
	for gf in "${TMP2}/wt_xray_group.txt" "${TMP2}"/wt_*.txt
	do
		[ -f "${gf}" ] || continue
		case "${gf}" in
			"${TMP2}/wt_display_order.txt"|"${TMP2}/wt_skip_"*) continue ;;
		esac
		tmp_f="${gf}.noret.$$"
		awk 'NR == FNR { skip[$1] = 1; next } !($1 in skip) { print }' "${skip_ids}" "${gf}" > "${tmp_f}" 2>/dev/null && mv -f "${tmp_f}" "${gf}" || rm -f "${tmp_f}" >/dev/null 2>&1
		if [ ! -s "${gf}" ]; then
			rm -f "${gf}" >/dev/null 2>&1
			if [ -f "${TMP2}/nodes_file_name.txt" ]; then
				awk -v target="${gf}" '$0 != target { print }' "${TMP2}/nodes_file_name.txt" > "${TMP2}/nodes_file_name.txt.tmp.$$" 2>/dev/null && mv -f "${TMP2}/nodes_file_name.txt.tmp.$$" "${TMP2}/nodes_file_name.txt" || rm -f "${TMP2}/nodes_file_name.txt.tmp.$$" >/dev/null 2>&1
			fi
		fi
	done
	rm -f "${skip_ids}" >/dev/null 2>&1
}

wt_prune_xray_group_non_xray_like() {
	local src_file="${TMP2}/wt_xray_group.txt"
	local tmp_file="${src_file}.tmp.$$"

	[ -f "${src_file}" ] || return 0
	[ -f "${TMP2}/nodes_index.txt" ] || return 0
	awk -F '|' '
		NR == FNR {
			if ($5 != "retired" && ($2 == "00" || $2 == "03" || $2 == "04" || $2 == "05" || $2 == "08" || $2 == "10")) {
				keep[$1] = 1
			}
			next
		}
		keep[$1] {
			print $1
		}
	' "${TMP2}/nodes_index.txt" "${src_file}" > "${tmp_file}" 2>/dev/null || {
		rm -f "${tmp_file}" >/dev/null 2>&1
		return 0
	}
	if [ -s "${tmp_file}" ]; then
		mv -f "${tmp_file}" "${src_file}"
	else
		rm -f "${tmp_file}" "${src_file}" >/dev/null 2>&1
	fi
}

wt_get_webtest_cache_xray_count() {
	[ -f "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" ] || return 1
	sed -n 's/^xray_count=//p' "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" | sed -n '1p'
}

wt_log_node_tool_webtest_summary() {
	local native=""
	local shell=""
	local missing=""
	local other=""
	local reasons=""

	[ -f "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" ] || return 0
	native="$(wt_webtest_cache_global_meta_get "builder_native")"
	shell="$(wt_webtest_cache_global_meta_get "builder_shell")"
	missing="$(wt_webtest_cache_global_meta_get "builder_missing")"
	other="$(wt_webtest_cache_global_meta_get "builder_other")"
	reasons="$(wt_webtest_cache_global_meta_get "builder_shell_reasons")"
	[ -n "${native}${shell}${missing}${other}${reasons}" ] || return 0
	[ -n "${native}" ] || native="0"
	[ -n "${shell}" ] || shell="0"
	[ -n "${missing}" ] || missing="0"
	[ -n "${other}" ] || other="0"
	wt_cache_log "ℹ️node-tool构建摘要：native ${native}，shell ${shell}，missing ${missing}，other ${other}。"
	[ "${shell}" = "0" ] || [ -z "${reasons}" ] || wt_cache_log "ℹ️shell回退原因：${reasons}"
}

wt_try_node_tool_json_cache() {
	local node_tool=""

	node_tool="$(wt_pick_node_tool 2>/dev/null)" || return 1
	"${node_tool}" warm-cache --json >/dev/null 2>&1 || return 1
	wt_cache_log "ℹ️通过node-tool构建/复用节点JSON缓存。"
	return 0
}

wt_try_node_tool_env_cache() {
	return 1
}

wt_pick_webtest_tool() {
	if command -v webtest-tool >/dev/null 2>&1; then
		command -v webtest-tool
		return 0
	fi
	if [ -x "/koolshare/bin/webtest-tool" ]; then
		echo "/koolshare/bin/webtest-tool"
		return 0
	fi
	return 1
}

wt_pick_webtestctl() {
	if command -v webtestctl >/dev/null 2>&1; then
		command -v webtestctl
		return 0
	fi
	if [ -x "/koolshare/bin/webtestctl" ]; then
		echo "/koolshare/bin/webtestctl"
		return 0
	fi
	return 1
}

wt_pick_statusctl() {
	if command -v statusctl >/dev/null 2>&1; then
		command -v statusctl
		return 0
	fi
	if [ -x "/koolshare/bin/statusctl" ]; then
		echo "/koolshare/bin/statusctl"
		return 0
	fi
	return 1
}

wt_pick_jq() {
	if command -v jq >/dev/null 2>&1; then
		command -v jq
		return 0
	fi
	if [ -x "/koolshare/bin/jq" ]; then
		echo "/koolshare/bin/jq"
		return 0
	fi
	return 1
}

wt_get_previous_webtest_latency() {
	local node_id="$1"
	local file_path=""
	local value=""

	[ -n "${node_id}" ] || return 1
	for file_path in "${WT_WEBTEST_BACKUP}" "${WT_WEBTEST_FILE}" "${WT_WEBTEST_HISTORY}"
	do
		[ -f "${file_path}" ] || continue
		value=$(awk -F '>' -v id="${node_id}" '
			$1 == id && $2 ~ /^[0-9]+$/ {
				v = $2
			}
			END {
				if (v != "") print v
			}
		' "${file_path}" 2>/dev/null)
		if [ -n "${value}" ]; then
			echo "${value}"
			return 0
		fi
	done
	return 1
}

wt_save_webtest_history() {
	local file_path=""

	mkdir -p /tmp/upload >/dev/null 2>&1 || return 0
	for file_path in "${WT_WEBTEST_BACKUP}" "${WT_WEBTEST_FILE}"
	do
		[ -f "${file_path}" ] || continue
		if [ "$(get_webtest_usable_count "${file_path}")" -gt "0" ]; then
			cp -f "${file_path}" "${WT_WEBTEST_HISTORY}" >/dev/null 2>&1
			return 0
		fi
	done
	return 0
}

wt_wait_tcp_port_listen() {
	local port="$1"
	local retries="${2:-30}"
	local interval="${3:-50000}"
	local pid_file="${4:-}"
	local port_hex=""
	local helper_pid=""

	case "${port}" in
	''|*[!0-9]*) return 1 ;;
	*) port_hex="$(printf '%04X' "${port}" 2>/dev/null)" ;;
	esac
	[ -n "${port_hex}" ] || return 1
	while [ "${retries}" -gt 0 ]; do
		if [ -n "${pid_file}" ] && [ -s "${pid_file}" ]; then
			helper_pid="$(cat "${pid_file}" 2>/dev/null)"
			if [ -n "${helper_pid}" ] && ! kill -0 "${helper_pid}" 2>/dev/null; then
				return 1
			fi
		fi
		if awk -v p=":${port_hex}" '$2 ~ p"$" && $4 == "0A" {f=1; exit} END{exit !f}' /proc/net/tcp 2>/dev/null; then
			return 0
		fi
		retries=$((retries - 1))
		usleep "${interval}" 2>/dev/null || sleep 1
	done
	return 1
}

wt_webtest_tool_build_job() {
	local pairs_file="$1"
	local job_file="$2"
	local output_json="$3"
	local output_stream="$4"
	local concurrency="$5"
	local batch_tag="$6"
	local live_result_file="$7"
	local live_stream_file="$8"
	local jq_bin=""
	local effective_concurrency="1"
	local group_label=""
	local wait_timeout_ms="5000"
	local probe_attempts="${WT_PROBE_ATTEMPTS:-3}"
	local probe_timeout_ms="2500"
	local probe_retry_timeout_ms="3500"
	local meta_dump="${job_file}.meta.tmp.$$"

	if [ "${WT_SINGLE}" = "1" ]; then
		probe_timeout_ms="3000"
		probe_retry_timeout_ms="6000"
	fi

	jq_bin="$(wt_pick_jq 2>/dev/null)" || return 1
	[ -f "${pairs_file}" ] || return 1
	[ -n "${concurrency}" ] || concurrency="1"
	effective_concurrency="${concurrency}"
	group_label="$(wt_webtest_group_label "${batch_tag}")"

	local helper_map="${TMP2}/chain_helpers/map.txt"
	: > "${meta_dump}"
	if [ -d "${FSS_WEBTEST_CACHE_META_DIR}" ]; then
		awk -F '=' '
			/^(has_start|start_port|node_type)=/ {
				fn = FILENAME
				sub(/^.*\//, "", fn)
				sub(/\.meta$/, "", fn)
				printf "%s|%s|%s\n", fn, $1, $2
			}
		' "${FSS_WEBTEST_CACHE_META_DIR}"/*.meta > "${meta_dump}" 2>/dev/null || true
	fi
	if [ -s "${helper_map}" ]; then
		awk -F '|' '$1 != "" { printf "%s|rt_start|%s\n%s|rt_stop|%s\n%s|rt_port|%s\n", $1, $4, $1, $5, $1, $6 }' "${helper_map}" >> "${meta_dump}" 2>/dev/null || true
	fi

	awk -F '|' \
		-v node_dir="${FSS_WEBTEST_CACHE_NODE_DIR}" \
		-v wait_ms="${wait_timeout_ms}" '
		BEGIN {
			first = 1
			printf "[\n"
		}
		NR == FNR {
			if ($2 == "has_start") hs[$1] = $3
			else if ($2 == "start_port") sp[$1] = $3
			else if ($2 == "node_type") nt[$1] = $3
			else if ($2 == "rt_start") rts[$1] = $3
			else if ($2 == "rt_stop") rtsp[$1] = $3
			else if ($2 == "rt_port") rtp[$1] = $3
			next
		}
		{
			node_id = $1
			test_port = $2
			pair_flag = (NF >= 3 ? $3 : "")
			if (node_id == "" || test_port == "") next
			start_script = ""
			stop_script = ""
			wait_port = ""
			if (pair_flag != "direct" && nt[node_id] != "10" && hs[node_id] == "1") {
				if (node_id in rts && rts[node_id] != "") {
					start_script = rts[node_id]
					stop_script = rtsp[node_id]
					wait_port = rtp[node_id]
				} else {
					cand_start = node_dir "/" node_id "_start.sh"
					if ((getline _l < cand_start) >= 0) {
						close(cand_start)
						start_script = cand_start
						wait_port = sp[node_id]
						cand_stop = node_dir "/" node_id "_stop.sh"
						if ((getline _l2 < cand_stop) >= 0) {
							close(cand_stop)
							stop_script = cand_stop
						}
					}
				}
			}
			if (first == 0) printf ",\n"
			first = 0
			printf "{\"id\":\"%s\",\"identity\":\"%s\",\"test_port\":%s", node_id, node_id, test_port
			if (start_script != "") printf ",\"start_script\":\"%s\"", start_script
			if (stop_script != "") printf ",\"stop_script\":\"%s\"", stop_script
			if (wait_port != "") printf ",\"wait_port\":%s,\"wait_timeout_ms\":%s", wait_port, wait_ms
			printf "}"
		}
		END {
			printf "\n]\n"
		}
	' "${meta_dump}" "${pairs_file}" > "${job_file}.targets.tmp.$$" || {
		rm -f "${meta_dump}" "${job_file}.targets.tmp.$$"
		return 1
	}
	rm -f "${meta_dump}"

	cat > "${job_file}.tmp.$$" <<-EOF
		{
		  "batch_id": "${batch_tag}_$(date +%s)",
		  "url": "${ss_basic_furl}",
		  "timeout_ms": ${probe_timeout_ms},
		  "retry_timeout_ms": ${probe_retry_timeout_ms},
		  "warmup": 1,
		  "attempts": ${probe_attempts},
		  "concurrency": ${effective_concurrency},
		  "output_json": "${output_json}",
		  "output_stream": "${output_stream}",
		  "legacy_result_file": "${live_result_file}",
		  "legacy_stream_file": "${live_stream_file}",
		  "legacy_emit_stop": false,
		  "runtime_root": "${TMP2}",
		  "groups": [
		    {
		      "name": "${group_label}",
		      "concurrency": ${effective_concurrency},
		      "targets": $(cat "${job_file}.targets.tmp.$$")
		    }
		  ]
		}
	EOF
	rm -f "${job_file}.targets.tmp.$$"
	mv -f "${job_file}.tmp.$$" "${job_file}"
	"${jq_bin}" . "${job_file}" >/dev/null 2>&1 || return 1
	return 0
}

wt_webtest_tool_import_results() {
	local output_json="$1"
	local skip_emit="${2:-0}"
	local jq_bin=""
	local parsed_file="${TMP2}/webtest_tool_import.$$.txt"
	local line=""
	local nu=""

	jq_bin="$(wt_pick_jq 2>/dev/null)" || return 1
	[ -f "${output_json}" ] || return 1
	"${jq_bin}" -r '
		(.results // [])[] |
		if .state == "ok" and (.latency_ms != null) then
			"\(.id)>\(.latency_ms)"
		elif .state == "timeout" then
			"\(.id)>timeout"
		elif .state == "stopped" then
			"\(.id)>stopped"
		else
			"\(.id)>failed"
		end
	' "${output_json}" 2>/dev/null > "${parsed_file}" || {
		rm -f "${parsed_file}"
		return 1
	}
	if [ "${WT_SINGLE}" != "1" ] && [ -n "${WT_WEBTEST_STATE_FILE}" ] && [ -f "${WT_WEBTEST_STATE_FILE}" ]; then
		wt_record_batch_result_file "${parsed_file}" "${skip_emit}"
		rm -f "${parsed_file}"
		return 0
	fi
	while IFS= read -r line
	do
		nu="${line%%>*}"
		[ -n "${nu}" ] || continue
		printf '%s\n' "${line}" > "${TMP2}/results/${nu}.txt"
		if [ "${skip_emit}" != "1" ]; then
			wt_append_webtest_file "${TMP2}/results/${nu}.txt"
		fi
	done < "${parsed_file}"
	rm -f "${parsed_file}"
	return 0
}

wt_wait_pid_with_timeout() {
	local pid="$1"
	local timeout_secs="$2"
	local elapsed_ticks=0
	local max_ticks=0

	[ -n "${pid}" ] || return 1
	[ -n "${timeout_secs}" ] || timeout_secs=30
	max_ticks=$((timeout_secs * 5))
	while kill -0 "${pid}" >/dev/null 2>&1
	do
		[ "${elapsed_ticks}" -ge "${max_ticks}" ] && return 1
		if usleep 200000 >/dev/null 2>&1; then
			elapsed_ticks=$((elapsed_ticks + 1))
		else
			sleep 1
			elapsed_ticks=$((elapsed_ticks + 5))
		fi
	done
	return 0
}

wt_calc_batch_timeout_secs() {
	local target_count="$1"
	local concurrency="$2"
	local wait_timeout_ms="$3"
	local probe_timeout_ms="$4"
	local warmup="$5"
	local attempts="$6"
	local wave_count=1
	local per_target_secs=0
	local total_secs=0

	printf '%s' "${target_count}" | grep -Eq '^[0-9]+$' || target_count=1
	printf '%s' "${concurrency}" | grep -Eq '^[0-9]+$' || concurrency=1
	printf '%s' "${wait_timeout_ms}" | grep -Eq '^[0-9]+$' || wait_timeout_ms=0
	printf '%s' "${probe_timeout_ms}" | grep -Eq '^[0-9]+$' || probe_timeout_ms=3000
	printf '%s' "${warmup}" | grep -Eq '^[0-9]+$' || warmup=1
	printf '%s' "${attempts}" | grep -Eq '^[0-9]+$' || attempts=3
	[ "${target_count}" -gt 0 ] || target_count=1
	[ "${concurrency}" -gt 0 ] || concurrency=1

	wave_count=$(((target_count + concurrency - 1) / concurrency))
	per_target_secs=$(((wait_timeout_ms + 999) / 1000))
	# Account for warmup + extended retry (2x probe_timeout_ms) + measured attempts.
	per_target_secs=$((per_target_secs + (((warmup + attempts + 2) * probe_timeout_ms + 999) / 1000) + 2))
	total_secs=$((wave_count * per_target_secs + 15))
	[ "${total_secs}" -lt 20 ] && total_secs=20
	printf '%s\n' "${total_secs}"
}

wt_stop_chain_relay_helpers() {
	local stops_file="${TMP2}/chain_relay_stops.list"
	local stop_script=""

	[ -f "${stops_file}" ] || return 0
	while IFS= read -r stop_script
	do
		[ -n "${stop_script}" ] && [ -x "${stop_script}" ] && "${stop_script}" >/dev/null 2>&1 || true
	done < "${stops_file}"
	rm -f "${stops_file}" >/dev/null 2>&1
}

wt_prepare_runtime_helpers() {
	local valid_nodes_file="$1"
	local hdir="${TMP2}/chain_helpers"
	local map_file="${hdir}/map.txt"
	local meta_dump="${hdir}/meta.tmp.$$"
	local todo_file="${hdir}/todo.tmp.$$"
	local hid="" role="" htype="" old_port="" new_port=""
	local src_out="" src_start="" src_stop="" src_conf=""
	local rt_out="" rt_start="" rt_stop="" rt_conf="" rt_pid="" ca_file=""

	rm -rf "${hdir}" >/dev/null 2>&1
	[ -s "${valid_nodes_file}" ] && [ -d "${FSS_WEBTEST_CACHE_META_DIR}" ] || return 0
	mkdir -p "${hdir}" || return 0
	: > "${map_file}"

	awk -F '=' '
		/^(node_type|chain_relay_id|has_start|start_port)=/ {
			fn = FILENAME
			sub(/^.*\//, "", fn)
			sub(/\.meta$/, "", fn)
			printf "%s|%s|%s\n", fn, $1, $2
		}
	' "${FSS_WEBTEST_CACHE_META_DIR}"/*.meta > "${meta_dump}" 2>/dev/null || true

	awk -F '|' '
		NR == FNR {
			if ($2 == "node_type") nt[$1] = $3
			else if ($2 == "chain_relay_id") cr[$1] = $3
			else if ($2 == "has_start") hs[$1] = $3
			else if ($2 == "start_port") sp[$1] = $3
			next
		}
		$1 != "" {
			id = $1
			if (nt[id] == "10") {
				rid = cr[id]
				if (rid != "" && hs[rid] == "1" && sp[rid] != "") {
					roles[rid] = (roles[rid] == "direct" || roles[rid] == "both") ? "both" : "relay"
					if (!seen[rid]++) order[++n] = rid
				}
			} else if (hs[id] == "1" && sp[id] != "") {
				roles[id] = (roles[id] == "relay" || roles[id] == "both") ? "both" : "direct"
				if (!seen[id]++) order[++n] = id
			}
		}
		END {
			for (i = 1; i <= n; i++) {
				id = order[i]
				printf "%s|%s|%s|%s\n", id, roles[id], nt[id], sp[id]
			}
		}
	' "${meta_dump}" "${valid_nodes_file}" > "${todo_file}" 2>/dev/null
	rm -f "${meta_dump}"
	[ -s "${todo_file}" ] || {
		rm -f "${todo_file}"
		return 0
	}

	while IFS='|' read -r hid role htype old_port
	do
		[ -n "${hid}" ] && [ -n "${old_port}" ] || continue
		src_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${hid}_outbounds.json"
		src_start="${FSS_WEBTEST_CACHE_NODE_DIR}/${hid}_start.sh"
		src_stop="${FSS_WEBTEST_CACHE_NODE_DIR}/${hid}_stop.sh"
		[ -s "${src_out}" ] && [ -f "${src_start}" ] || continue

		new_port=$(wt_get_reserved_port) || continue
		rt_out="${hdir}/${hid}_outbounds.json"
		rt_start="${hdir}/${hid}_start.sh"
		rt_stop="${hdir}/${hid}_stop.sh"
		rt_pid="${hdir}/${hid}.pid"

		sed -e "s/\(\"port\"[[:space:]]*:[[:space:]]*\)${old_port}\([^0-9]\)/\1${new_port}\2/g" \
			-e "s/\(\"port\"[[:space:]]*:[[:space:]]*\)${old_port}$/\1${new_port}/g" \
			"${src_out}" > "${rt_out}" 2>/dev/null || continue

		case "${htype}" in
		7)
			src_conf="${FSS_WEBTEST_CACHE_NODE_DIR}/${hid}_tuic.json"
			rt_conf="${hdir}/${hid}_tuic.json"
			[ -s "${src_conf}" ] || continue
			(umask 077; sed "s/127\.0\.0\.1:${old_port}/127.0.0.1:${new_port}/g" "${src_conf}" > "${rt_conf}") || continue
			ca_file="$(fss_tuic_quiche_ca_file "${rt_conf}" 2>/dev/null || true)"
			cat > "${rt_start}" <<-EOF
				#!/bin/sh
				pid_file='${rt_pid}'
				if [ -s "\$pid_file" ]; then kill "\$(cat "\$pid_file")" >/dev/null 2>&1 || true; rm -f "\$pid_file"; fi
				${ca_file:+env SSL_CERT_FILE='${ca_file}' }"/koolshare/bin/tuic-client" -c '${rt_conf}' >/dev/null 2>&1 &
				echo \$! > "\$pid_file"
			EOF
			cat > "${rt_stop}" <<-EOF
				#!/bin/sh
				pid_file='${rt_pid}'
				if [ -s "\$pid_file" ]; then kill "\$(cat "\$pid_file")" >/dev/null 2>&1 || true; rm -f "\$pid_file"; fi
			EOF
			;;
		1)
			src_conf="${FSS_WEBTEST_CACHE_NODE_DIR}/${hid}_ssr.json"
			rt_conf="${hdir}/${hid}_ssr.json"
			[ -s "${src_conf}" ] || continue
			(umask 077; sed -e "s/\(\"local_port\"[[:space:]]*:[[:space:]]*\)${old_port}\([^0-9]\)/\1${new_port}\2/g" \
				-e "s/\(\"local_port\"[[:space:]]*:[[:space:]]*\)${old_port}$/\1${new_port}/g" \
				"${src_conf}" > "${rt_conf}") || continue
			cat > "${rt_start}" <<-EOF
				#!/bin/sh
				pid_file='${rt_pid}'
				if [ -s "\$pid_file" ]; then kill "\$(cat "\$pid_file")" >/dev/null 2>&1 || true; rm -f "\$pid_file"; fi
				"/koolshare/bin/rss-local" -c '${rt_conf}' >/dev/null 2>&1 &
				echo \$! > "\$pid_file"
			EOF
			cat > "${rt_stop}" <<-EOF
				#!/bin/sh
				pid_file='${rt_pid}'
				if [ -s "\$pid_file" ]; then kill "\$(cat "\$pid_file")" >/dev/null 2>&1 || true; rm -f "\$pid_file"; fi
			EOF
			;;
		9)
			sed -e "s|^pid_file=.*$|pid_file='${rt_pid}'|" \
				-e "s|127\.0\.0\.1:${old_port}|127.0.0.1:${new_port}|g" \
				"${src_start}" > "${rt_start}" 2>/dev/null || continue
			cat > "${rt_stop}" <<-EOF
				#!/bin/sh
				pid_file='${rt_pid}'
				if [ -s "\$pid_file" ]; then kill "\$(cat "\$pid_file")" >/dev/null 2>&1 || true; rm -f "\$pid_file"; fi
			EOF
			;;
		0)
			sed -e "s|-l ${old_port}|-l ${new_port}|g" \
				-e "s|${old_port}\\$|${new_port}\$|g" \
				"${src_start}" > "${rt_start}" 2>/dev/null || continue
			if [ -f "${src_stop}" ]; then
				sed -e "s|-w ${old_port}|-w ${new_port}|g" \
					"${src_stop}" > "${rt_stop}" 2>/dev/null || continue
			else
				: > "${rt_stop}"
			fi
			rt_pid=""
			;;
		*)
			continue
			;;
		esac
		chmod +x "${rt_start}" "${rt_stop}" >/dev/null 2>&1 || true
		printf '%s|%s|%s|%s|%s|%s|%s\n' "${hid}" "${role}" "${rt_out}" "${rt_start}" "${rt_stop}" "${new_port}" "${rt_pid}" >> "${map_file}"
	done < "${todo_file}"
	rm -f "${todo_file}"
}

wt_start_chain_relay_helpers() {
	local pairs_file="$1"
	local stops_file="${TMP2}/chain_relay_stops.list"
	local map_file="${TMP2}/chain_helpers/map.txt"
	local helpers_file="${TMP2}/chain_relay_helpers.list"
	local meta_dump="${TMP2}/chain_relay_meta.tmp.$$"
	local hid="" role="" rt_out="" rt_start="" rt_stop="" wait_port="" rt_pid=""
	local relay_id=""

	wt_stop_chain_relay_helpers
	if [ -s "${map_file}" ]; then
		: > "${stops_file}"
		while IFS='|' read -r hid role rt_out rt_start rt_stop wait_port rt_pid
		do
			[ -n "${hid}" ] || continue
			case "${role}" in
			relay|both) ;;
			*) continue ;;
			esac
			if [ -x "${rt_start}" ]; then
				"${rt_start}" >/dev/null 2>&1 || continue
				[ -x "${rt_stop}" ] && printf '%s\n' "${rt_stop}" >> "${stops_file}"
				if [ -n "${wait_port}" ]; then
					wt_wait_tcp_port_listen "${wait_port}" 40 50000 "${rt_pid}" >/dev/null 2>&1 || true
				fi
			fi
		done < "${map_file}"
		return 0
	fi
	[ -f "${pairs_file}" ] && [ -d "${FSS_WEBTEST_CACHE_META_DIR}" ] || return 0
	awk -F '=' '
		/^(node_type|chain_relay_id|has_start|start_port)=/ {
			fn = FILENAME
			sub(/^.*\//, "", fn)
			sub(/\.meta$/, "", fn)
			printf "%s|%s|%s\n", fn, $1, $2
		}
	' "${FSS_WEBTEST_CACHE_META_DIR}"/*.meta > "${meta_dump}" 2>/dev/null || true

	awk -F '|' '
		NR == FNR {
			if ($2 == "node_type") nt[$1] = $3
			else if ($2 == "chain_relay_id") cr[$1] = $3
			else if ($2 == "has_start") hs[$1] = $3
			else if ($2 == "start_port") sp[$1] = $3
			next
		}
		$1 != "" && $3 != "direct" {
			id = $1
			if (nt[id] == "10") {
				rid = cr[id]
				if (rid != "" && hs[rid] == "1" && !seen[rid]++) {
					printf "%s|%s\n", rid, sp[rid]
				}
			}
		}
	' "${meta_dump}" "${pairs_file}" > "${helpers_file}" 2>/dev/null
	rm -f "${meta_dump}"
	[ -s "${helpers_file}" ] || {
		rm -f "${helpers_file}"
		return 0
	}
	: > "${stops_file}"
	while IFS='|' read -r relay_id wait_port
	do
		[ -n "${relay_id}" ] || continue
		if [ -x "${FSS_WEBTEST_CACHE_NODE_DIR}/${relay_id}_start.sh" ]; then
			"${FSS_WEBTEST_CACHE_NODE_DIR}/${relay_id}_start.sh" >/dev/null 2>&1 || continue
			[ -x "${FSS_WEBTEST_CACHE_NODE_DIR}/${relay_id}_stop.sh" ] && printf '%s\n' "${FSS_WEBTEST_CACHE_NODE_DIR}/${relay_id}_stop.sh" >> "${stops_file}"
			if [ -n "${wait_port}" ]; then
				wt_wait_tcp_port_listen "${wait_port}" 40 50000 >/dev/null 2>&1 || true
			fi
		fi
	done < "${helpers_file}"
	rm -f "${helpers_file}" >/dev/null 2>&1
}

wt_try_webtest_tool_batch() {
	local pairs_file="$1"
	local batch_tag="$2"
	local output_json="${TMP2}/webtest_tool_${batch_tag}.json"
	local job_file="${TMP2}/webtest_tool_${batch_tag}.job.json"
	local webtest_tool=""
	local daemon_pid=""
	local target_count=0
	local timeout_secs=0
	local probe_attempts="${WT_PROBE_ATTEMPTS:-3}"
	local probe_timeout_ms="2500"

	[ "${WT_SINGLE}" = "1" ] && probe_timeout_ms="3000"
	webtest_tool="$(wt_pick_webtest_tool 2>/dev/null)" || return 1
	[ -f "${pairs_file}" ] || return 1
	target_count=$(wc -l < "${pairs_file}" | tr -d ' ')
	[ -n "${target_count}" ] || target_count=0
	rm -f "${output_json}" "${job_file}"
	wt_ensure_webtest_dir
	# Direct streaming: webtest-tool appends live events directly to webtest.txt & webtest.stream
	# (eliminates intermediate follower shell process and per-line awk/mv forks).
	wt_webtest_tool_build_job "${pairs_file}" "${job_file}" "${output_json}" "" "${WT_XRAY_THREADS}" "${batch_tag}" "${WT_WEBTEST_FILE}" "${WT_WEBTEST_STREAM}" || return 1
	wt_start_chain_relay_helpers "${pairs_file}"
	timeout_secs=$(wt_calc_batch_timeout_secs "${target_count}" "${WT_XRAY_THREADS}" 0 "${probe_timeout_ms}" 1 "${probe_attempts}")
	"${webtest_tool}" run --config "${job_file}" >/dev/null 2>"${TMP2}/webtest_tool_${batch_tag}.err" &
	daemon_pid="$!"
	if ! wt_wait_pid_with_timeout "${daemon_pid}" "${timeout_secs}"; then
		kill -9 "${daemon_pid}" >/dev/null 2>&1 || true
		wt_stop_chain_relay_helpers
		return 1
	fi
	wait "${daemon_pid}" >/dev/null 2>&1 || true
	wt_stop_chain_relay_helpers
	[ -f "${output_json}" ] || return 1
	wt_webtest_tool_import_results "${output_json}" "1" || return 1
	return 0
}

wt_webtest_group_label() {
	case "$1" in
	xg*) printf '%s\n' "xray-like" ;;
	nv) printf '%s\n' "naive" ;;
	tc) printf '%s\n' "tuic" ;;
	09) printf '%s\n' "anytls" ;;
	01|single) printf '%s\n' "ssr" ;;
	*) printf '%s\n' "$1" ;;
	esac
}

wt_webtest_tool_build_targets_job() {
	local targets_file="$1"
	local job_file="$2"
	local output_json="$3"
	local output_stream="$4"
	local concurrency="$5"
	local batch_tag="$6"
	local live_result_file="$7"
	local live_stream_file="$8"
	local jq_bin=""
	local effective_concurrency="1"
	local group_label=""
	local probe_attempts="${WT_PROBE_ATTEMPTS:-3}"
	local probe_timeout_ms="2500"
	local probe_retry_timeout_ms="3500"

	if [ "${WT_SINGLE}" = "1" ]; then
		probe_timeout_ms="3000"
		probe_retry_timeout_ms="6000"
	fi

	jq_bin="$(wt_pick_jq 2>/dev/null)" || return 1
	[ -f "${targets_file}" ] || return 1
	[ -n "${concurrency}" ] || concurrency="1"
	effective_concurrency="${concurrency}"
	group_label="$(wt_webtest_group_label "${batch_tag}")"

	awk '
		BEGIN {
			first = 1
		}
		{
			n = split($0, f, "|")
			node_id = f[1]
			test_port = f[2]
			if (node_id == "" || test_port == "") next
			start_script = (n >= 3) ? f[3] : ""
			stop_script = (n >= 4) ? f[4] : ""
			wait_port = (n >= 5) ? f[5] : ""
			wait_timeout_ms = (n >= 6) ? f[6] : ""
			if (first == 1) {
				printf "[\n"
				first = 0
			} else {
				printf ",\n"
			}
			printf "{\"id\":\"%s\",\"identity\":\"%s\",\"test_port\":%s", node_id, node_id, test_port
			if (start_script != "") printf ",\"start_script\":\"%s\"", start_script
			if (stop_script != "") printf ",\"stop_script\":\"%s\"", stop_script
			if (wait_port != "") {
				if (wait_timeout_ms == "") wait_timeout_ms = "5000"
				printf ",\"wait_port\":%s,\"wait_timeout_ms\":%s", wait_port, wait_timeout_ms
			}
			printf "}"
		}
		END {
			if (first == 1) {
				printf "[]\n"
			} else {
				printf "\n]\n"
			}
		}
	' "${targets_file}" > "${job_file}.targets.tmp.$$" || return 1

	cat > "${job_file}.tmp.$$" <<-EOF
		{
		  "batch_id": "${batch_tag}_$(date +%s)",
		  "url": "${ss_basic_furl}",
		  "timeout_ms": ${probe_timeout_ms},
		  "retry_timeout_ms": ${probe_retry_timeout_ms},
		  "warmup": 1,
		  "attempts": ${probe_attempts},
		  "concurrency": ${effective_concurrency},
		  "output_json": "${output_json}",
		  "output_stream": "${output_stream}",
		  "legacy_result_file": "${live_result_file}",
		  "legacy_stream_file": "${live_stream_file}",
		  "legacy_emit_stop": false,
		  "runtime_root": "${TMP2}",
		  "groups": [
		    {
		      "name": "${group_label}",
		      "concurrency": ${effective_concurrency},
		      "targets": $(cat "${job_file}.targets.tmp.$$")
		    }
		  ]
		}
	EOF
	rm -f "${job_file}.targets.tmp.$$"
	mv -f "${job_file}.tmp.$$" "${job_file}"
	"${jq_bin}" . "${job_file}" >/dev/null 2>&1 || return 1
	return 0
}

wt_try_webtest_tool_targets_batch() {
	local targets_file="$1"
	local batch_tag="$2"
	local concurrency="$3"
	local output_json="${TMP2}/webtest_tool_${batch_tag}.json"
	local job_file="${TMP2}/webtest_tool_${batch_tag}.job.json"
	local webtest_tool=""
	local daemon_pid=""
	local nodes_file="${TMP2}/webtest_tool_${batch_tag}.nodes"
	local target_count=0
	local timeout_secs=0
	local probe_attempts="${WT_PROBE_ATTEMPTS:-3}"
	local probe_timeout_ms="2500"

	[ "${WT_SINGLE}" = "1" ] && probe_timeout_ms="3000"
	webtest_tool="$(wt_pick_webtest_tool 2>/dev/null)" || return 1
	[ -f "${targets_file}" ] || return 1
	target_count=$(wc -l < "${targets_file}" | tr -d ' ')
	[ -n "${target_count}" ] || target_count=0
	rm -f "${output_json}" "${job_file}" "${nodes_file}"
	wt_ensure_webtest_dir
	wt_webtest_tool_build_targets_job "${targets_file}" "${job_file}" "${output_json}" "" "${concurrency}" "${batch_tag}" "${WT_WEBTEST_FILE}" "${WT_WEBTEST_STREAM}" || return 1
	timeout_secs=$(wt_calc_batch_timeout_secs "${target_count}" "${concurrency}" 5000 "${probe_timeout_ms}" 1 "${probe_attempts}")
	awk -F '|' '{print $1}' "${targets_file}" > "${nodes_file}"
	wt_set_batch_state_from_file "${nodes_file}" "queued..." ""
	"${webtest_tool}" run --config "${job_file}" >/dev/null 2>"${TMP2}/webtest_tool_${batch_tag}.err" &
	daemon_pid="$!"
	if ! wt_wait_pid_with_timeout "${daemon_pid}" "${timeout_secs}"; then
		kill -9 "${daemon_pid}" >/dev/null 2>&1 || true
		rm -f "${nodes_file}"
		return 1
	fi
	wait "${daemon_pid}" >/dev/null 2>&1 || true
	[ -f "${output_json}" ] || {
		rm -f "${nodes_file}"
		return 1
	}
	wt_webtest_tool_import_results "${output_json}" "1" || {
		rm -f "${nodes_file}"
		return 1
	}
	rm -f "${nodes_file}"
	return 0
}

wt_prepare_protocol_targets_workspace() {
	local targets_file="$1"
	local valid_nodes_file="$2"
	local hooks_dir="$3"

	[ -n "${targets_file}" ] || return 1
	[ -n "${valid_nodes_file}" ] || return 1
	[ -n "${hooks_dir}" ] || return 1
	mkdir -p "${hooks_dir}" || return 1
	: > "${targets_file}"
	: > "${valid_nodes_file}"
}

wt_write_pid_hook_scripts() {
	local start_script="$1"
	local stop_script="$2"
	local pid_file="$3"
	local launch_cmd="$4"

	[ -n "${start_script}" ] || return 1
	[ -n "${stop_script}" ] || return 1
	[ -n "${pid_file}" ] || return 1
	[ -n "${launch_cmd}" ] || return 1
	cat > "${start_script}" <<-EOF
		#!/bin/sh
		${launch_cmd} >/dev/null 2>&1 &
		echo \$! > "${pid_file}"
	EOF
	cat > "${stop_script}" <<-EOF
		#!/bin/sh
		if [ -f "${pid_file}" ]; then
			_pid=\$(cat "${pid_file}" 2>/dev/null)
			[ -n "\${_pid}" ] && kill -9 "\${_pid}" >/dev/null 2>&1
			rm -f "${pid_file}"
		fi
	EOF
	chmod +x "${start_script}" "${stop_script}"
}

wt_append_protocol_target_row() {
	local targets_file="$1"
	local valid_nodes_file="$2"
	local node_id="$3"
	local test_port="$4"
	local start_script="$5"
	local stop_script="$6"
	local wait_port="$7"
	local wait_timeout_ms="${8:-5000}"

	[ -n "${targets_file}" ] || return 1
	[ -n "${valid_nodes_file}" ] || return 1
	[ -n "${node_id}" ] || return 1
	[ -n "${test_port}" ] || return 1
	printf '%s|%s|%s|%s|%s|%s\n' "${node_id}" "${test_port}" "${start_script}" "${stop_script}" "${wait_port}" "${wait_timeout_ms}" >> "${targets_file}"
	printf '%s\n' "${node_id}" >> "${valid_nodes_file}"
}

wt_has_active_test_runner() {
	local self_pid="${1:-$$}"

	[ -f "/tmp/webtest.lock" ] && return 0
	ps w 2>/dev/null | awk -v self="${self_pid}" '
		/ss_webtest\.sh/ && !/grep/ {
			pid = $1
			if (pid == self) {
				next
			}
			if ($0 ~ /schedule_warm/ || $0 ~ /schedule_node_direct_refresh/ || $0 ~ /warm_cache/ || $0 ~ /node_direct_refresh/) {
				next
			}
			found = 1
			exit
		}
		END {
			exit(found ? 0 : 1)
		}
	'
}

wt_ensure_webtest_dir() {
	mkdir -p /tmp/upload
}

wt_reset_webtest_output() {
	wt_ensure_webtest_dir
	: >"${WT_WEBTEST_FILE}"
	: >"${WT_WEBTEST_STREAM}"
}

wt_init_reserved_ports() {
	WT_RESERVED_PORTS_FILE="${TMP2}/reserved_ports.txt"
	: > "${WT_RESERVED_PORTS_FILE}"
}

wt_get_reserved_port() {
	local port=""

	[ -n "${WT_RESERVED_PORTS_FILE}" ] || WT_RESERVED_PORTS_FILE="${TMP2}/reserved_ports.txt"
	[ -f "${WT_RESERVED_PORTS_FILE}" ] || : > "${WT_RESERVED_PORTS_FILE}"
	port=$(get_rand_port "${WT_RESERVED_PORTS_FILE}")
	[ -n "${port}" ] || return 1
	printf '%s\n' "${port}" >> "${WT_RESERVED_PORTS_FILE}"
	sort -un "${WT_RESERVED_PORTS_FILE}" -o "${WT_RESERVED_PORTS_FILE}" 2>/dev/null
	printf '%s\n' "${port}"
}

wt_get_reserved_ports() {
	local need="$1"
	local out_file="$2"

	[ -n "${need}" ] && [ "${need}" -gt 0 ] 2>/dev/null || return 1
	[ -n "${WT_RESERVED_PORTS_FILE}" ] || WT_RESERVED_PORTS_FILE="${TMP2}/reserved_ports.txt"
	[ -f "${WT_RESERVED_PORTS_FILE}" ] || : > "${WT_RESERVED_PORTS_FILE}"
	if [ -n "${out_file}" ]; then
		get_avail_ports "${need}" "${WT_RESERVED_PORTS_FILE}" > "${out_file}" || return 1
		[ -s "${out_file}" ] || return 1
		cat "${out_file}" >> "${WT_RESERVED_PORTS_FILE}"
		sort -un "${WT_RESERVED_PORTS_FILE}" -o "${WT_RESERVED_PORTS_FILE}" 2>/dev/null
		return 0
	fi
	local tmp_ports="${TMP2}/reserved_batch.$$.txt"
	get_avail_ports "${need}" "${WT_RESERVED_PORTS_FILE}" > "${tmp_ports}" || {
		rm -f "${tmp_ports}"
		return 1
	}
	[ -s "${tmp_ports}" ] || {
		rm -f "${tmp_ports}"
		return 1
	}
	cat "${tmp_ports}" >> "${WT_RESERVED_PORTS_FILE}"
	sort -un "${WT_RESERVED_PORTS_FILE}" -o "${WT_RESERVED_PORTS_FILE}" 2>/dev/null
	cat "${tmp_ports}"
	rm -f "${tmp_ports}"
}

wt_append_webtest_line() {
	local line="$1"

	[ -n "${line}" ] || return 0
	wt_ensure_webtest_dir
	printf '%s\n' "${line}" >>"${WT_WEBTEST_FILE}"
	printf '%s\n' "${line}" >>"${WT_WEBTEST_STREAM}"
}

wt_emit_webtest_refresh_marker() {
	wt_ensure_webtest_dir
	printf '%s\n' "refresh>snapshot" >>"${WT_WEBTEST_STREAM}"
}

wt_append_webtest_file() {
	local src="$1"

	[ -f "${src}" ] || return 0
	if [ "${WT_SINGLE}" != "1" ] && [ -n "${WT_WEBTEST_STATE_FILE}" ] && [ -f "${WT_WEBTEST_STATE_FILE}" ]; then
		wt_record_batch_result_file "${src}"
		return 0
	fi
	wt_ensure_webtest_dir
	cat "${src}" >>"${WT_WEBTEST_FILE}"
	cat "${src}" >>"${WT_WEBTEST_STREAM}"
}

wt_write_webtest_snapshot() {
	local src="$1"

	wt_ensure_webtest_dir
	if [ -f "${src}" ]; then
		cp -f "${src}" "${WT_WEBTEST_FILE}"
	else
		: >"${WT_WEBTEST_FILE}"
	fi
}

wt_extract_single_outbound_object() {
	local src="$1"
	local out_file="$2"

	[ -f "${src}" ] || return 1
	[ -n "${out_file}" ] || return 1
	awk '
		BEGIN {
			seen_outbounds = 0
			capture = 0
			depth = 0
		}
		{
			if (capture == 0) {
				if (seen_outbounds == 0) {
					if ($0 ~ /"outbounds"[[:space:]]*:/) {
						seen_outbounds = 1
					}
					next
				}
			if ($0 ~ /[{]/) {
				capture = 1
			} else {
				next
			}
		}
			print $0
			line = $0
			opens = gsub(/[{]/, "{", line)
			closes = gsub(/[}]/, "}", line)
			depth += opens - closes
			if (capture == 1 && depth <= 0) {
				exit
			}
		}
	' "${src}" > "${out_file}" || return 1
	[ -s "${out_file}" ]
}

wt_build_group_outbounds_json() {
	local list_file="$1"
	local out_file="$2"
	local expanded_list="${out_file}.list.$$"
	local meta_dump="${out_file}.meta.$$"
	local helper_map="${TMP2}/chain_helpers/map.txt"

	[ -s "${list_file}" ] || return 1
	: > "${meta_dump}"
	if [ -d "${FSS_WEBTEST_CACHE_META_DIR}" ]; then
		awk -F '=' '
			/^(node_type|chain_relay_id)=/ {
				fn = FILENAME
				sub(/^.*\//, "", fn)
				sub(/\.meta$/, "", fn)
				printf "%s|%s|%s\n", fn, $1, $2
			}
		' "${FSS_WEBTEST_CACHE_META_DIR}"/*.meta > "${meta_dump}" 2>/dev/null || true
	fi
	if [ -s "${helper_map}" ]; then
		awk -F '|' '$1 != "" && $3 != "" { printf "%s|rt_out|%s\n", $1, $3 }' "${helper_map}" >> "${meta_dump}" 2>/dev/null || true
	fi
	awk -F '|' -v node_dir="${FSS_WEBTEST_CACHE_NODE_DIR}" '
		NR == FNR {
			if ($2 == "node_type") nt[$1] = $3
			else if ($2 == "chain_relay_id") cr[$1] = $3
			else if ($2 == "rt_out") rto[$1] = $3
			next
		}
		$0 != "" {
			path = $0
			base = path
			sub(/^.*\//, "", base)
			sub(/_outbounds\.json$/, "", base)
			if (base in rto && rto[base] != "") {
				path = rto[base]
			}
			if (!seen[path]++) print path
			if (nt[base] == "10" && cr[base] != "") {
				rid = cr[base]
				rpath = (rid in rto && rto[rid] != "") ? rto[rid] : (node_dir "/" rid "_outbounds.json")
				if (!seen[rpath]++) print rpath
			}
		}
	' "${meta_dump}" "${list_file}" > "${expanded_list}" 2>/dev/null
	rm -f "${meta_dump}"
	[ -s "${expanded_list}" ] || {
		rm -f "${expanded_list}"
		return 1
	}
	{
		echo '{'
		echo '  "outbounds": ['
		awk '
			NR == FNR {
				if ($0 != "") files[++nf] = $0
				next
			}
			END {
				first = 1
				for (i = 1; i <= nf; i++) {
					f = files[i]
					buf = ""
					has = 0
					while ((getline line < f) > 0) {
						buf = (has ? buf "\n" line : line)
						has = 1
					}
					close(f)
					if (has) {
						if (!first) print ","
						first = 0
						print buf
					}
				}
			}
		' "${expanded_list}"
		echo '  ]'
		echo '}'
	} > "${out_file}"
	rm -f "${expanded_list}"
	[ -s "${out_file}" ]
}

wt_webtest_cache_write_all_outbounds() {
	local ids_file="$1"
	local tmp_file="${FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE}.tmp.$$"
	local node_id=""
	local cache_out=""
	local first="1"

	[ -f "${ids_file}" ] || return 1
	wt_webtest_cache_prepare_dirs || return 1
	{
		echo '{'
		echo '  "outbounds": ['
		while IFS= read -r node_id
		do
			[ -n "${node_id}" ] || continue
			cache_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
			[ -s "${cache_out}" ] || continue
			if [ "${first}" = "1" ]; then
				first="0"
			else
				echo ','
			fi
			cat "${cache_out}"
		done < "${ids_file}"
		echo '  ]'
		echo '}'
	} > "${tmp_file}"
	if [ "${first}" = "1" ]; then
		rm -f "${tmp_file}" "${FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE}"
		return 1
	fi
	mv -f "${tmp_file}" "${FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE}"
}

wt_materialize_cached_nodes() {
	local ids_file="$1"
	local out_file="$2"
	local node_id=""
	local cache_out=""
	local meta_file=""
	local start_port=""
	local key=""
	local value=""

	[ -f "${ids_file}" ] || return 1
	[ -n "${out_file}" ] || return 1
	[ -n "${WT_RESERVED_PORTS_FILE}" ] || WT_RESERVED_PORTS_FILE="${TMP2}/reserved_ports.txt"
	[ -f "${WT_RESERVED_PORTS_FILE}" ] || : > "${WT_RESERVED_PORTS_FILE}"
	: > "${out_file}"
	if [ -s "${FSS_WEBTEST_CACHE_INDEX_FILE}" ]; then
		awk -F '|' \
			-v cache_index="${FSS_WEBTEST_CACHE_INDEX_FILE}" \
			-v cache_dir="${FSS_WEBTEST_CACHE_NODE_DIR}" \
			-v reserved_file="${WT_RESERVED_PORTS_FILE}" '
			FILENAME == cache_index {
				cache_ok[$1] = 1
				cache_port[$1] = $2
				if ($2 != "") {
					print $2 >> reserved_file
				}
				next
			}
			$1 != "" {
				node_id = $1
				if (!(node_id in cache_ok)) {
					next
				}
				start_port = (node_id in cache_port ? cache_port[node_id] : "")
				printf "%s|%s/%s_outbounds.json|%s\n", node_id, cache_dir, node_id, start_port
				count++
			}
			END {
				exit(count > 0 ? 0 : 1)
			}
		' "${FSS_WEBTEST_CACHE_INDEX_FILE}" "${ids_file}" > "${out_file}" || true
		if [ -s "${out_file}" ]; then
			sort -un "${WT_RESERVED_PORTS_FILE}" -o "${WT_RESERVED_PORTS_FILE}" 2>/dev/null
			return 0
		fi
		: > "${out_file}"
		: > "${WT_RESERVED_PORTS_FILE}"
	fi
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		cache_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
		if [ ! -s "${cache_out}" ]; then
			echo -en "${node_id}>failed\n" >>${TMP2}/results/${node_id}.txt
			wt_append_webtest_file "${TMP2}/results/${node_id}.txt"
			continue
		fi
		start_port=""
		meta_file="${FSS_WEBTEST_CACHE_META_DIR}/${node_id}.meta"
		if [ -f "${meta_file}" ]; then
			while IFS='=' read -r key value
			do
				[ "${key}" = "start_port" ] || continue
				start_port="${value}"
				break
			done < "${meta_file}"
		fi
		[ -n "${start_port}" ] && printf '%s\n' "${start_port}" >> "${WT_RESERVED_PORTS_FILE}"
		printf '%s|%s|%s\n' "${node_id}" "${cache_out}" "${start_port}" >> "${out_file}"
	done < "${ids_file}"
	sort -un "${WT_RESERVED_PORTS_FILE}" -o "${WT_RESERVED_PORTS_FILE}" 2>/dev/null
	[ -s "${out_file}" ]
}

wt_allocate_ports_and_lists() {
	local materialized_file="$1"
	local json_dir="$2"
	local count=0
	local port_count=0
	local ports_file="${json_dir}/ports.txt"
	local pairs_file="${json_dir}/pairs.txt"
	local inbound_items="${json_dir}/00_inbounds.items"
	local routing_items="${json_dir}/02_routing.items"
	local outbound_list="${json_dir}/01_outbounds.list"
	local valid_nodes_file="${json_dir}/valid_nodes.txt"
	local valid_pairs_file="${json_dir}/valid_pairs.txt"

	[ -s "${materialized_file}" ] || return 1
	[ -n "${json_dir}" ] || return 1
	count=$(wc -l < "${materialized_file}" | tr -d ' ')
	[ -n "${count}" ] || count=0
	[ "${count}" -gt 0 ] || return 1
	: > "${ports_file}"
	: > "${pairs_file}"
	: > "${inbound_items}"
	: > "${routing_items}"
	: > "${outbound_list}"
	: > "${valid_nodes_file}"
	: > "${valid_pairs_file}"

	get_avail_ports "${count}" "${WT_RESERVED_PORTS_FILE}" > "${ports_file}" 2>/dev/null
	port_count=$(wc -l < "${ports_file}" | tr -d ' ')
	[ -n "${port_count}" ] || port_count=0
	[ "${port_count}" = "${count}" ] || return 1
	cat "${ports_file}" >> "${WT_RESERVED_PORTS_FILE}"
	sort -un "${WT_RESERVED_PORTS_FILE}" -o "${WT_RESERVED_PORTS_FILE}" 2>/dev/null

	awk '
		NR == FNR {
			ports[NR] = $0
			next
		}
		{
			print $0 "|" ports[FNR]
		}
	' "${ports_file}" "${materialized_file}" > "${pairs_file}" || return 1
	awk -F '|' \
		-v inbound_items="${inbound_items}" \
		-v routing_items="${routing_items}" \
		-v outbound_list="${outbound_list}" \
		-v valid_nodes_file="${valid_nodes_file}" \
		-v valid_pairs_file="${valid_pairs_file}" '
		NF >= 4 && $1 != "" && $2 != "" && $4 != "" {
			id = $1
			cache_out = $2
			socks5_port = $4
			printf "\t\t{\"listen\": \"127.0.0.1\", \"port\": %s, \"protocol\": \"socks\", \"settings\": {\"auth\": \"noauth\", \"udp\": true}, \"tag\": \"socks%s\"}\n", socks5_port, id >> inbound_items
			printf "\t\t{\"type\": \"field\", \"inboundTag\": [\"socks%s\"], \"outboundTag\": \"proxy%s\"}\n", id, id >> routing_items
			print cache_out >> outbound_list
			print id >> valid_nodes_file
			printf "%s|%s\n", id, socks5_port >> valid_pairs_file
			count++
		}
		END {
			exit(count > 0 ? 0 : 1)
		}
	' "${pairs_file}" || return 1
}

wt_file_lock_acquire() {
	exec 236>"${WT_FILE_LOCK}"
	flock -x 236
}

wt_file_lock_release() {
	flock -u 236
}

wt_single_mutex_acquire() {
	exec 237>"${WT_SINGLE_MUTEX}"
	flock -x 237
}

wt_single_mutex_release() {
	flock -u 237
}

wt_batch_test_is_running() {
	local bpid=""

	[ -f "/tmp/webtest.lock" ] || return 1
	if [ -s "${WT_WEBTEST_PID_FILE}" ]; then
		bpid=$(sed -n '1p' "${WT_WEBTEST_PID_FILE}" 2>/dev/null | tr -dc '0-9')
		if [ -n "${bpid}" ] && kill -0 "${bpid}" 2>/dev/null; then
			return 0
		fi
		rm -f /tmp/webtest.lock "${WT_WEBTEST_PID_FILE}" "${WT_WEBTEST_STATE_LOCK}" >/dev/null 2>&1
		return 1
	fi
	return 0
}

# All launchers publish their PID before releasing this short-lived mutex.
# Never clear results or stop helpers while another test owns either slot.
wt_lock_idle_test() {
	wt_single_mutex_acquire || return 1
	if wt_batch_test_is_running || wt_single_test_is_running; then
		wt_single_mutex_release
		return 1
	fi
	return 0
}

wt_expand_node_spec_to_file() {
	[ -n "$2" ] && fss_admin_node_spec "$1" expand >"$2" && [ -s "$2" ]
}

wt_build_partial_preserve_file() {
	local target_ids_file="$1"
	local out_file="$2"
	local src_file=""
	local file_usable=0
	local backup_usable=0

	: > "${out_file}"
	[ -s "${target_ids_file}" ] || return 0
	[ -s "${WT_WEBTEST_BACKUP}" ] && backup_usable=$(get_webtest_usable_count "${WT_WEBTEST_BACKUP}")
	[ -s "${WT_WEBTEST_FILE}" ] && file_usable=$(get_webtest_usable_count "${WT_WEBTEST_FILE}")
	if [ "${backup_usable}" -gt "${file_usable}" ] 2>/dev/null; then
		src_file="${WT_WEBTEST_BACKUP}"
	elif [ -s "${WT_WEBTEST_FILE}" ]; then
		src_file="${WT_WEBTEST_FILE}"
	elif [ -s "${WT_WEBTEST_BACKUP}" ]; then
		src_file="${WT_WEBTEST_BACKUP}"
	fi
	[ -n "${src_file}" ] && [ -s "${src_file}" ] || return 0
	awk -F '>' '
		NR == FNR {
			gsub(/[ \t\r]+/, "", $1)
			if ($1 != "") skip[$1] = 1
			next
		}
		$1 != "" && $1 != "stop" && NF >= 2 {
			id = $1
			if (id in skip) next
			if (!(id in seen)) {
				order[++n] = id
				seen[id] = 1
			}
			latest[id] = $0
		}
		END {
			for (i = 1; i <= n; i++) {
				print latest[order[i]]
			}
		}
	' "${target_ids_file}" "${src_file}" > "${out_file}" 2>/dev/null || : > "${out_file}"
}

wt_prepare_partial_output_before_launch() {
	local target_ids_file="$1"
	local preserve_tmp="/tmp/webtest.partial.pre.$$"
	local wait_tmp="/tmp/webtest.partial.wait.$$"

	[ -s "${target_ids_file}" ] || return 1
	wt_ensure_webtest_dir
	wt_file_lock_acquire
	wt_build_partial_preserve_file "${target_ids_file}" "${preserve_tmp}"
	awk '$1 != "" { print $1 ">waiting..." }' "${target_ids_file}" > "${wait_tmp}" 2>/dev/null
	cat "${preserve_tmp}" "${wait_tmp}" > "${WT_WEBTEST_FILE}"
	cp -f "${wait_tmp}" "${WT_WEBTEST_STREAM}"
	wt_file_lock_release
	rm -f "${preserve_tmp}" "${wait_tmp}" >/dev/null 2>&1
	return 0
}

wt_filter_file_by_target_ids() {
	local target_ids_file="$1"
	local file_path="$2"
	local sep="${3:-|}"
	local tmp_file=""

	[ -s "${target_ids_file}" ] && [ -f "${file_path}" ] || return 0
	tmp_file="${file_path}.flt.$$"
	if awk -F "${sep}" '
		NR == FNR {
			gsub(/[ \t\r]+/, "", $1)
			if ($1 != "") keep[$1] = 1
			next
		}
		{
			id = $1
			gsub(/[ \t\r]+/, "", id)
			if (id in keep) print $0
		}
	' "${target_ids_file}" "${file_path}" > "${tmp_file}" 2>/dev/null; then
		mv -f "${tmp_file}" "${file_path}"
	else
		rm -f "${tmp_file}" >/dev/null 2>&1
	fi
}

wt_filter_groups_by_target_ids() {
	local target_ids_file="$1"
	local manifest_tmp="${TMP2}/nodes_file_name.flt.$$"
	local group_file=""

	[ -s "${target_ids_file}" ] || return 1
	wt_filter_file_by_target_ids "${target_ids_file}" "${TMP2}/nodes_index.txt" "|"
	wt_filter_file_by_target_ids "${target_ids_file}" "${TMP2}/wt_display_order.txt" "|"
	wt_filter_file_by_target_ids "${target_ids_file}" "${TMP2}/wt_xray_group.txt" "|"
	wt_filter_file_by_target_ids "${target_ids_file}" "${TMP2}/wt_skip_socks.txt" "|"
	wt_filter_file_by_target_ids "${target_ids_file}" "${TMP2}/wt_skip_chains.txt" "$(printf '\t')"
	wt_filter_file_by_target_ids "${target_ids_file}" "${TMP2}/wt_skip_cfg_err.txt" "$(printf '\t')"
	if [ -f "${TMP2}/nodes_file_name.txt" ]; then
		: > "${manifest_tmp}"
		while IFS= read -r group_file
		do
			[ -n "${group_file}" ] && [ -f "${group_file}" ] || continue
			wt_filter_file_by_target_ids "${target_ids_file}" "${group_file}" "|"
			if [ -s "${group_file}" ]; then
				printf '%s\n' "${group_file}" >> "${manifest_tmp}"
			else
				rm -f "${group_file}" >/dev/null 2>&1
			fi
		done < "${TMP2}/nodes_file_name.txt"
		mv -f "${manifest_tmp}" "${TMP2}/nodes_file_name.txt"
	fi
	return 0
}

wt_prune_webtest_entries() {
	local node_id="$1"
	local file_path=""
	local tmp_file=""
	local file_usable=0
	local backup_usable=0

	[ -n "${node_id}" ] || return 0
	wt_file_lock_acquire
	if [ -s "${WT_WEBTEST_BACKUP}" ]; then
		backup_usable=$(get_webtest_usable_count "${WT_WEBTEST_BACKUP}")
		file_usable=$(get_webtest_usable_count "${WT_WEBTEST_FILE}")
		if [ "${backup_usable}" -gt "${file_usable}" ] 2>/dev/null; then
			cp -f "${WT_WEBTEST_BACKUP}" "${WT_WEBTEST_FILE}" >/dev/null 2>&1 || true
		fi
	fi
	for file_path in "${WT_WEBTEST_FILE}" "${WT_WEBTEST_STREAM}"
	do
		[ -f "${file_path}" ] || continue
		tmp_file="${file_path}.tmp.$$"
		if awk -F '>' -v id="${node_id}" '
			$1 == id || $1 == "stop" { next }
			{ print }
		' "${file_path}" > "${tmp_file}" 2>/dev/null; then
			mv -f "${tmp_file}" "${file_path}"
		else
			rm -f "${tmp_file}" >/dev/null 2>&1
		fi
	done
	wt_file_lock_release
}

wt_latency_state_is_transient() {
	case "$1" in
	waiting...|loading...|booting...|queued...|warming...|testing...)
		return 0
		;;
	esac
	return 1
}

wt_latency_state_is_terminal() {
	case "$1" in
	failed|timeout|ns|skip|config_err|broken_relay|broken_landing|broken_both|broken_chain|stopped|canceled)
		return 0
		;;
	esac
	echo "$1" | grep -Eq '^[0-9]+$'
}

wt_init_batch_state_file() {
	WT_WEBTEST_STATE_FILE="${TMP2}/webtest.state"
	rm -f "${WT_WEBTEST_STATE_LOCK}"
	[ -s "${TMP2}/nodes_index.txt" ] || wt_build_nodes_index >/dev/null 2>&1 || return 1
	awk -F '|' '
		NF > 0 && $1 != "" {
			print $1 ">waiting..."
		}
	' ${TMP2}/nodes_index.txt > "${WT_WEBTEST_STATE_FILE}"
	if [ -s "${TMP2}/wt_display_order.txt" ]; then
		awk -F '>' '
			NR == FNR {
				gsub(/[ \t\r]+/, "", $0)
				if ($0 != "" && !($0 in pos)) {
					pos[$0] = ++n
					ord[n] = $0
				}
				next
			}
			$1 != "" {
				if ($1 in pos) {
					line_by_pos[pos[$1]] = $0
				} else {
					extra[++en] = $0
				}
			}
			END {
				for (i = 1; i <= n; i++) {
					if (i in line_by_pos) print line_by_pos[i]
				}
				for (j = 1; j <= en; j++) {
					print extra[j]
				}
			}
		' "${TMP2}/wt_display_order.txt" "${WT_WEBTEST_STATE_FILE}" > "${WT_WEBTEST_STATE_FILE}.ord.$$" 2>/dev/null && mv -f "${WT_WEBTEST_STATE_FILE}.ord.$$" "${WT_WEBTEST_STATE_FILE}" || rm -f "${WT_WEBTEST_STATE_FILE}.ord.$$" >/dev/null 2>&1
	fi
	if [ -f "${TMP2}/webtest.partial.preserve" ]; then
		wt_file_lock_acquire
		cat "${TMP2}/webtest.partial.preserve" "${WT_WEBTEST_STATE_FILE}" > "${WT_WEBTEST_FILE}"
		cp -f "${WT_WEBTEST_STATE_FILE}" "${WT_WEBTEST_STREAM}"
		wt_file_lock_release
	else
		cp -f "${WT_WEBTEST_STATE_FILE}" "${WT_WEBTEST_FILE}"
		cp -f "${WT_WEBTEST_STATE_FILE}" "${WT_WEBTEST_STREAM}"
	fi
}

wt_batch_state_lock_acquire() {
	exec 235>"${WT_WEBTEST_STATE_LOCK}"
	flock -x 235
}

wt_batch_state_lock_release() {
	flock -u 235
}

wt_get_batch_state() {
	local node_id="$1"
	[ -n "${WT_WEBTEST_STATE_FILE}" ] || return 1
	[ -f "${WT_WEBTEST_STATE_FILE}" ] || return 1
	awk -F '>' -v node="${node_id}" '
		$1 == node {
			print $2
			exit
		}
	' "${WT_WEBTEST_STATE_FILE}" 2>/dev/null
}

wt_set_batch_state() {
	local node_id="$1"
	local state="$2"
	local current=""

	[ -n "${node_id}" ] || return 0
	[ -n "${state}" ] || return 0
	[ -n "${WT_WEBTEST_STATE_FILE}" ] || return 0
	[ -f "${WT_WEBTEST_STATE_FILE}" ] || return 0
	wt_batch_state_lock_acquire
	current=$(awk -F '>' -v node="${node_id}" '
		$1 == node {
			print $2
			exit
		}
	' "${WT_WEBTEST_STATE_FILE}" 2>/dev/null)
	if [ "${current}" != "${state}" ]; then
		if grep -q "^${node_id}>" "${WT_WEBTEST_STATE_FILE}" 2>/dev/null; then
			sed -i "/^${node_id}>/c\\${node_id}>${state}" "${WT_WEBTEST_STATE_FILE}"
		else
			echo "${node_id}>${state}" >> "${WT_WEBTEST_STATE_FILE}"
		fi
	fi
	wt_batch_state_lock_release
	[ "${current}" = "${state}" ] && return 0
	wt_append_webtest_line "${node_id}>${state}"
}

wt_set_batch_state_from_file() {
	local file_path="$1"
	local state="$2"
	local limit="$3"
	local count=0
	local node_id=""
	local tmp_state_file=""
	local changed_flag="${WT_WEBTEST_STATE_FILE}.chg.$$"

	[ -f "${file_path}" ] || return 0
	if [ "${WT_SINGLE}" = "1" ]; then
		while read node_id
		do
			[ -n "${node_id}" ] || continue
			wt_set_batch_state "${node_id}" "${state}"
		done < "${file_path}"
		return 0
	fi
	if [ -z "${limit}" ] && [ -n "${WT_WEBTEST_STATE_FILE}" ] && [ -f "${WT_WEBTEST_STATE_FILE}" ]; then
		tmp_state_file="${WT_WEBTEST_STATE_FILE}.bulk.$$"
		rm -f "${changed_flag}"
		wt_batch_state_lock_acquire
		awk -F '>' -v state="${state}" -v chg_out="${changed_flag}" '
			NR == FNR {
				gsub(/[ \t\r]+/, "", $0)
				if ($0 != "" && !($0 in targets)) {
					targets[$0] = 1
					order[++n_t] = $0
				}
				next
			}
			{
				id = $1
				if (id in targets) {
					old = substr($0, length(id) + 2)
					if (old != state) changed = 1
					print id ">" state
					seen[id] = 1
				} else {
					print $0
				}
			}
			END {
				for (i = 1; i <= n_t; i++) {
					id = order[i]
					if (!(id in seen)) {
						print id ">" state
						changed = 1
					}
				}
				if (changed) print "1" > chg_out
			}
		' "${file_path}" "${WT_WEBTEST_STATE_FILE}" > "${tmp_state_file}" 2>/dev/null && mv -f "${tmp_state_file}" "${WT_WEBTEST_STATE_FILE}"
		wt_batch_state_lock_release
		if [ -s "${changed_flag}" ]; then
			wt_write_webtest_snapshot "${WT_WEBTEST_STATE_FILE}"
			wt_emit_webtest_refresh_marker
		fi
		rm -f "${tmp_state_file}" "${changed_flag}"
		return 0
	fi
	while read node_id
	do
		[ -n "${node_id}" ] || continue
		wt_set_batch_state "${node_id}" "${state}"
		count=$((count + 1))
		if [ -n "${limit}" ] && [ "${count}" -ge "${limit}" ]; then
			break
		fi
	done < "${file_path}"
}

wt_emit_batch_state_diff() {
	local old_file="$1"
	local new_file="$2"
	local line=""

	[ -f "${old_file}" ] || return 0
	[ -f "${new_file}" ] || return 0
	awk -F '>' '
		NR == FNR {
			old[$1] = $2
			next
		}
		{
			if (old[$1] != $2) {
				print $0
			}
		}
	' "${old_file}" "${new_file}" | while IFS= read -r line
	do
		[ -n "${line}" ] || continue
		wt_append_webtest_line "${line}"
	done
}

wt_record_batch_result_file() {
	local src="$1"
	local skip_emit="${2:-0}"
	local line=""
	local node_id=""
	local state=""
	local tmp_state_file=""
	local diff_file=""

	[ -f "${src}" ] || return 0
	if [ "${WT_SINGLE}" != "1" ] && [ -n "${WT_WEBTEST_STATE_FILE}" ] && [ -f "${WT_WEBTEST_STATE_FILE}" ]; then
		tmp_state_file="${WT_WEBTEST_STATE_FILE}.rec.$$"
		diff_file="${WT_WEBTEST_STATE_FILE}.diff.$$"
		: > "${diff_file}"
		wt_batch_state_lock_acquire
		awk -F '>' -v diff_out="${diff_file}" '
			NR == FNR {
				if ($1 != "" && NF >= 2) {
					val = substr($0, length($1) + 2)
					if (!($1 in upd)) {
						order[++n_upd] = $1
					}
					upd[$1] = val
				}
				next
			}
			{
				id = $1
				if (id in upd) {
					old = substr($0, length(id) + 2)
					if (old != upd[id]) {
						print id ">" upd[id] >> diff_out
					}
					print id ">" upd[id]
					seen[id] = 1
				} else {
					print $0
				}
			}
			END {
				for (i = 1; i <= n_upd; i++) {
					id = order[i]
					if (!(id in seen)) {
						print id ">" upd[id]
						print id ">" upd[id] >> diff_out
					}
				}
			}
		' "${src}" "${WT_WEBTEST_STATE_FILE}" > "${tmp_state_file}" 2>/dev/null && mv -f "${tmp_state_file}" "${WT_WEBTEST_STATE_FILE}"
		wt_batch_state_lock_release
		if [ "${skip_emit}" != "1" ] && [ -s "${diff_file}" ]; then
			wt_ensure_webtest_dir
			cat "${diff_file}" >> "${WT_WEBTEST_FILE}"
			cat "${diff_file}" >> "${WT_WEBTEST_STREAM}"
		fi
		rm -f "${tmp_state_file}" "${diff_file}"
		return 0
	fi
	while IFS= read -r line
	do
		[ -n "${line}" ] || continue
		node_id="${line%%>*}"
		state="${line#*>}"
		[ -n "${node_id}" ] || continue
		wt_set_batch_state "${node_id}" "${state}"
	done < "${src}"
}

wt_runtime_cleanup() {
	find "${FSS_WEBTEST_CACHE_NODE_DIR}" "${TMP2}" \( -name '*_anytls.pid' -o -name '*_tuic.pid' -o -name '*_ssr.pid' -o -path "${TMP2}/chain_helpers/*.pid" \) -type f 2>/dev/null | while read -r pid_file
	do
		[ -s "${pid_file}" ] || {
			rm -f "${pid_file}" >/dev/null 2>&1
			continue
		}
		_pid="$(cat "${pid_file}" 2>/dev/null)"
		[ -n "${_pid}" ] && kill "${_pid}" >/dev/null 2>&1 || true
		rm -f "${pid_file}" >/dev/null 2>&1
	done
	wt_stop_chain_relay_helpers
	rm -rf "${TMP2}/chain_helpers" >/dev/null 2>&1
	killall wt-ss >/dev/null 2>&1
	killall wt-ss-local >/dev/null 2>&1
	killall wt-obfs >/dev/null 2>&1
	killall wt-rss-local >/dev/null 2>&1
	killall wt-v2ray >/dev/null 2>&1
	killall wt-xray >/dev/null 2>&1
	killall wt-trojan >/dev/null 2>&1
	killall wt-naive >/dev/null 2>&1
	rm -f "${TMP2}/hooks_nv/"*.json
	killall wt-tuic >/dev/null 2>&1
	killall wt-hy2 >/dev/null 2>&1
	killall wt-anytls-zig >/dev/null 2>&1
	killall webtest-tool >/dev/null 2>&1
	killall curl-fancyss >/dev/null 2>&1
	ps w 2>/dev/null | grep -F '/tmp/fancyss_webtest/webtest_tool_' | grep -E 'follow\.sh|tail -n \+1 -f' | grep -v grep | awk '{print $1}' | while read -r pid
	do
		[ -n "${pid}" ] || continue
		kill -9 "${pid}" >/dev/null 2>&1
	done
}

wt_single_test_is_running() {
	local spid=""

	[ -f "${WT_SINGLE_LOCK}" ] || return 1
	spid="$(cat "${WT_SINGLE_LOCK}" 2>/dev/null)"
	if [ -n "${spid}" ] && kill -0 "${spid}" 2>/dev/null; then
		return 0
	fi
	rm -f "${WT_SINGLE_LOCK}" >/dev/null 2>&1
	return 1
}

wt_finalize_batch_output() {
	[ -f "${WT_WEBTEST_STATE_FILE}" ] || return 0
	if [ -f "${TMP2}/webtest.partial.preserve" ]; then
		cat "${TMP2}/webtest.partial.preserve" "${WT_WEBTEST_STATE_FILE}" > "${WT_WEBTEST_FILE}"
	else
		cp -f "${WT_WEBTEST_STATE_FILE}" "${WT_WEBTEST_FILE}"
	fi
	echo "stop>stop" >> "${WT_WEBTEST_FILE}"
	echo "stop>stop" >> "${WT_WEBTEST_STREAM}"
	local TS_LOG=$(date -r "${WT_WEBTEST_FILE}" "+%Y/%m/%d %X")
	local TS_EPOCH=$(/bin/date -r "${WT_WEBTEST_FILE}" "+%s" 2>/dev/null)
	[ -n "${TS_EPOCH}" ] || TS_EPOCH=$(/bin/date +%s)
	dbus set ss_basic_webtest_ts="${TS_LOG}"
	dbus set ss_basic_webtest_ts_epoch="${TS_EPOCH}"
	cp -f "${WT_WEBTEST_FILE}" "${WT_WEBTEST_BACKUP}"
}

wt_sync_state_from_webtest_file() {
	local state_file="$1"
	local tmp_sync=""

	[ -f "${state_file}" ] && [ -s "${WT_WEBTEST_FILE}" ] || return 0
	tmp_sync="${state_file}.sync.$$"
	awk -F '>' '
		function terminal(v) {
			return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
		}
		NR == FNR {
			if ($1 != "" && $1 != "stop" && NF >= 2) {
				v = substr($0, length($1) + 2)
				if (terminal(v)) term[$1] = v
			}
			next
		}
		{
			id = $1
			if (id in term) {
				print id ">" term[id]
			} else {
				print $0
			}
		}
	' "${WT_WEBTEST_FILE}" "${state_file}" > "${tmp_sync}" 2>/dev/null && mv -f "${tmp_sync}" "${state_file}" || rm -f "${tmp_sync}" >/dev/null 2>&1
}

wt_abort_batch_run() {
	local reason="$1"
	local old_state=""
	local new_state=""

	[ "${WT_BATCH_FINALIZED}" = "1" ] && return 0
	[ -n "${reason}" ] || reason="canceled"
	WT_BATCH_FINALIZED=1
	WT_BATCH_ABORT_REASON="${reason}"
	wt_runtime_cleanup
	if [ -f "${WT_WEBTEST_STATE_FILE}" ]; then
		wt_sync_state_from_webtest_file "${WT_WEBTEST_STATE_FILE}"
		old_state="${WT_WEBTEST_STATE_FILE}.old.$$"
		new_state="${WT_WEBTEST_STATE_FILE}.new.$$"
		cp -f "${WT_WEBTEST_STATE_FILE}" "${old_state}"
		awk -F '>' -v reason="${reason}" '
			function terminal(v) {
				return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
			}
			{
				val = $2
				if (!terminal(val)) {
					val = reason
				}
				print $1 ">" val
			}
		' "${WT_WEBTEST_STATE_FILE}" > "${new_state}"
		wt_emit_batch_state_diff "${old_state}" "${new_state}"
		mv -f "${new_state}" "${WT_WEBTEST_STATE_FILE}"
		rm -f "${old_state}"
	fi
	wt_finalize_batch_output
	rm -f "${TMP2}/webtest.partial.preserve" "${TMP2}/partial_target_ids.txt" "${WT_WEBTEST_PID_FILE}" "${WT_WEBTEST_STOP_FLAG}" /tmp/webtest.lock "${WT_WEBTEST_STATE_LOCK}"
}

wt_finish_batch_run() {
	[ "${WT_BATCH_FINALIZED}" = "1" ] && return 0
	WT_BATCH_FINALIZED=1
	wt_finalize_batch_output
	rm -f "${TMP2}/webtest.partial.preserve" "${TMP2}/partial_target_ids.txt" "${WT_WEBTEST_PID_FILE}" "${WT_WEBTEST_STOP_FLAG}" /tmp/webtest.lock "${WT_WEBTEST_STATE_LOCK}"
}

wt_batch_exit_guard() {
	local reason=""

	[ "${WT_BATCH_ACTIVE}" = "1" ] || return 0
	[ "${WT_BATCH_FINALIZED}" = "1" ] && return 0
	[ -f "${WT_WEBTEST_STOP_FLAG}" ] && reason="$(cat "${WT_WEBTEST_STOP_FLAG}" 2>/dev/null)"
	[ -n "${reason}" ] || reason="${WT_BATCH_ABORT_REASON}"
	[ -n "${reason}" ] || reason="canceled"
	wt_abort_batch_run "${reason}"
}

wt_batch_signal_handler() {
	local reason=""

	[ -f "${WT_WEBTEST_STOP_FLAG}" ] && reason="$(cat "${WT_WEBTEST_STOP_FLAG}" 2>/dev/null)"
	[ -n "${reason}" ] || reason="canceled"
	WT_BATCH_ABORT_REASON="${reason}"
	exit 0
}

wt_request_stop_batch() {
	local current_pid="$$"
	local old_state=""
	local new_state=""
	local ss_webtest_pids=""

	echo "stopped" > "${WT_WEBTEST_STOP_FLAG}"
	if [ -f "${TMP2}/webtest.state" ]; then
		WT_WEBTEST_STATE_FILE="${TMP2}/webtest.state"
		wt_sync_state_from_webtest_file "${WT_WEBTEST_STATE_FILE}"
		old_state="${WT_WEBTEST_STATE_FILE}.old.$$"
		new_state="${WT_WEBTEST_STATE_FILE}.new.$$"
		cp -f "${WT_WEBTEST_STATE_FILE}" "${old_state}"
		awk -F '>' '
			function terminal(v) {
				return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
			}
			{
				val = $2
				if (!terminal(val)) {
					val = "stopped"
				}
				print $1 ">" val
			}
		' "${WT_WEBTEST_STATE_FILE}" > "${new_state}"
	fi
	ss_webtest_pids=$(ps w 2>/dev/null | awk -v cur="${current_pid}" '
		/ss_webtest\.sh/ && !/grep/ && !/stop_webtest/ && !/ws_stop_batch/ && !/ssh/ {
			if ($1 != cur) print $1
		}
	')
	if [ -s "${WT_WEBTEST_PID_FILE}" ]; then
		_wpid="$(cat "${WT_WEBTEST_PID_FILE}" 2>/dev/null)"
		[ -n "${_wpid}" ] && [ "${_wpid}" != "${current_pid}" ] && ss_webtest_pids="${_wpid} ${ss_webtest_pids}"
	fi
	if [ -n "${ss_webtest_pids}" ];then
		for ss_webtest_pid in ${ss_webtest_pids}
		do
			kill -9 ${ss_webtest_pid} >/dev/null 2>&1
		done
	fi
	wt_runtime_cleanup
	if [ -f "${new_state}" ]; then
		wt_emit_batch_state_diff "${old_state}" "${new_state}"
		mv -f "${new_state}" "${WT_WEBTEST_STATE_FILE}"
		rm -f "${old_state}"
		wt_finalize_batch_output
	fi
	rm -f "${TMP2}/webtest.partial.preserve" "${TMP2}/partial_target_ids.txt" "${WT_WEBTEST_PID_FILE}" "${WT_WEBTEST_STOP_FLAG}" /tmp/webtest.lock "${WT_WEBTEST_STATE_LOCK}"
}

wt_reset_active_node_env() {
	WT_NODE_ACTIVE_ID=""
	WT_NODE_ACTIVE_JSON=""
}

wt_build_node_env_file() {
	return 0
}

wt_build_node_env_files_bulk() {
	return 0
}

wt_get_router_model() {
	local odmpid=""
	local productid=""

	odmpid=$(nvram get odmpid 2>/dev/null)
	productid=$(nvram get productid 2>/dev/null)
	if [ -n "${odmpid}" ]; then
		printf '%s' "${odmpid}"
	else
		printf '%s' "${productid}"
	fi
}

wt_collect_perf_facts() {
	WT_ARCH=$(uname -m)
	WT_CPU_CORES=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)
	printf '%s' "${WT_CPU_CORES}" | grep -Eq '^[0-9]+$' || WT_CPU_CORES="1"
	WT_MEM_MB=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)
	printf '%s' "${WT_MEM_MB}" | grep -Eq '^[0-9]+$' || WT_MEM_MB="0"
	WT_MODEL=$(wt_get_router_model)
}

wt_select_perf_profile() {
	case "${WT_ARCH}" in
	aarch64)
		if [ "${WT_CPU_CORES}" -lt 3 ]; then
			printf '%s\n' "aarch64_dual_core"
		elif [ "${WT_MEM_MB}" -ge "${WT_MEM_TIER_HIGH_MB}" ]; then
			printf '%s\n' "aarch64_3plus_2g"
		elif [ "${WT_MEM_MB}" -ge "${WT_MEM_TIER_MID_MB}" ]; then
			printf '%s\n' "aarch64_3plus_1g"
		else
			printf '%s\n' "aarch64_3plus_512m"
		fi
		;;
	armv7l)
		if [ "${WT_MODEL}" = "RT-AX89X" ]; then
			printf '%s\n' "armv7l_rt_ax89x"
		elif [ "${WT_CPU_CORES}" -ge 4 ]; then
			if [ "${WT_MEM_MB}" -ge "${WT_MEM_TIER_MID_MB}" ]; then
				printf '%s\n' "armv7l_quad_core_1g"
			else
				printf '%s\n' "armv7l_quad_core_512m"
			fi
		elif [ "${WT_CPU_CORES}" -ge 3 ]; then
			printf '%s\n' "armv7l_tri_core"
		else
			printf '%s\n' "armv7l_low_end"
		fi
		;;
	*)
		printf '%s\n' "generic_low_end"
		;;
	esac
}

wt_apply_perf_profile() {
	local profile="$1"

	WT_LOW_END=1
	WT_XRAY_THREADS=8
	WT_SSR_THREADS=1
	WT_TUIC_THREADS=1
	WT_NAIVE_THREADS=1
	WT_ANYTLS_THREADS=10
	WT_CACHE_BUILD_THREADS=1
	WT_PROBE_ATTEMPTS=2
	WT_XRAY_GOMEMLIMIT="48MiB"

	case "${profile}" in
	aarch64_3plus_2g)
		WT_LOW_END=0
		WT_XRAY_THREADS=16
		WT_SSR_THREADS=4
		WT_TUIC_THREADS=3
		WT_NAIVE_THREADS=3
		WT_ANYTLS_THREADS=16
		WT_CACHE_BUILD_THREADS=4
		WT_PROBE_ATTEMPTS=3
		WT_XRAY_GOMEMLIMIT=""
		;;
	aarch64_3plus_1g)
		WT_LOW_END=0
		WT_XRAY_THREADS=12
		WT_SSR_THREADS=4
		WT_TUIC_THREADS=2
		WT_NAIVE_THREADS=2
		WT_ANYTLS_THREADS=14
		WT_CACHE_BUILD_THREADS=4
		WT_PROBE_ATTEMPTS=3
		WT_XRAY_GOMEMLIMIT=""
		;;
	aarch64_3plus_512m)
		WT_LOW_END=1
		WT_XRAY_THREADS=8
		WT_SSR_THREADS=2
		WT_TUIC_THREADS=1
		WT_NAIVE_THREADS=1
		WT_ANYTLS_THREADS=10
		WT_CACHE_BUILD_THREADS=2
		WT_PROBE_ATTEMPTS=2
		WT_XRAY_GOMEMLIMIT="64MiB"
		;;
	aarch64_dual_core)
		WT_LOW_END=1
		WT_XRAY_THREADS=8
		WT_SSR_THREADS=2
		WT_TUIC_THREADS=1
		WT_NAIVE_THREADS=1
		WT_ANYTLS_THREADS=10
		WT_CACHE_BUILD_THREADS=2
		WT_PROBE_ATTEMPTS=2
		WT_XRAY_GOMEMLIMIT="48MiB"
		;;
	armv7l_rt_ax89x)
		WT_LOW_END=0
		WT_XRAY_THREADS=10
		WT_SSR_THREADS=2
		WT_TUIC_THREADS=2
		WT_NAIVE_THREADS=2
		WT_ANYTLS_THREADS=12
		WT_CACHE_BUILD_THREADS=3
		WT_PROBE_ATTEMPTS=3
		WT_XRAY_GOMEMLIMIT=""
		;;
	armv7l_quad_core_1g)
		WT_LOW_END=1
		WT_XRAY_THREADS=10
		WT_SSR_THREADS=2
		WT_TUIC_THREADS=2
		WT_NAIVE_THREADS=2
		WT_ANYTLS_THREADS=12
		WT_CACHE_BUILD_THREADS=3
		WT_PROBE_ATTEMPTS=3
		WT_XRAY_GOMEMLIMIT=""
		;;
	armv7l_quad_core_512m)
		WT_LOW_END=1
		WT_XRAY_THREADS=8
		WT_SSR_THREADS=1
		WT_TUIC_THREADS=1
		WT_NAIVE_THREADS=1
		WT_ANYTLS_THREADS=10
		WT_CACHE_BUILD_THREADS=2
		WT_PROBE_ATTEMPTS=2
		WT_XRAY_GOMEMLIMIT="64MiB"
		;;
	armv7l_tri_core)
		WT_LOW_END=1
		WT_XRAY_THREADS=8
		WT_SSR_THREADS=1
		WT_TUIC_THREADS=1
		WT_NAIVE_THREADS=1
		WT_ANYTLS_THREADS=10
		WT_CACHE_BUILD_THREADS=2
		WT_PROBE_ATTEMPTS=2
		WT_XRAY_GOMEMLIMIT="48MiB"
		;;
	armv7l_low_end|generic_low_end|*)
		WT_LOW_END=1
		WT_XRAY_THREADS=8
		WT_SSR_THREADS=1
		WT_TUIC_THREADS=1
		WT_NAIVE_THREADS=1
		WT_ANYTLS_THREADS=10
		WT_CACHE_BUILD_THREADS=1
		WT_PROBE_ATTEMPTS=2
		WT_XRAY_GOMEMLIMIT="48MiB"
		;;
	esac
}

wt_get_cache_build_threads() {
	detect_perf
	printf '%s' "${WT_CACHE_BUILD_THREADS:-1}"
}

wt_cache_start_port_get() {
	local node_id="$1"

	[ -n "${WT_CACHE_START_PORT_MAP_FILE}" ] || return 1
	[ -f "${WT_CACHE_START_PORT_MAP_FILE}" ] || return 1
	awk -F '|' -v node_id="${node_id}" '$1 == node_id {print $2; exit}' "${WT_CACHE_START_PORT_MAP_FILE}" 2>/dev/null
}

wt_assign_webtest_cache_start_ports() {
	local ids_file="$1"
	local node_id=""
	local node_type=""
	local ss_obfs=""
	local count=0
	local port_count=0
	local ids_tmp="${TMP2}/cache_start_port_ids.txt"
	local ports_tmp="${TMP2}/cache_start_ports.alloc"

	[ -f "${ids_file}" ] || return 1
	[ -n "${WT_CACHE_START_PORT_MAP_FILE}" ] || return 1
	: > "${WT_CACHE_START_PORT_MAP_FILE}"
	: > "${ids_tmp}"
	if [ -s "${FSS_NODE_JSON_INDEX_FILE}" ]; then
		awk -F '|' 'NR == FNR {want[$1]=1; next} ($1 in want) && $2 == "00" && $3 == "tls" {print $1}' "${ids_file}" "${FSS_NODE_JSON_INDEX_FILE}" > "${ids_tmp}" 2>/dev/null || true
	else
		while IFS= read -r node_id
		do
			[ -n "${node_id}" ] || continue
			node_type=$(wt_node_get_plain type "${node_id}")
			[ "${node_type}" = "0" ] || continue
			ss_obfs=$(wt_node_get_plain ss_obfs "${node_id}")
			case "${ss_obfs}" in
			tls)
				printf '%s\n' "${node_id}" >> "${ids_tmp}"
				;;
			esac
		done < "${ids_file}"
	fi
	count=$(wc -l < "${ids_tmp}" | tr -d ' ')
	[ -n "${count}" ] || count=0
	[ "${count}" -gt 0 ] || return 0
	get_avail_ports "${count}" "${WT_RESERVED_PORTS_FILE}" > "${ports_tmp}" 2>/dev/null || return 1
	port_count=$(wc -l < "${ports_tmp}" | tr -d ' ')
	[ -n "${port_count}" ] || port_count=0
	[ "${port_count}" = "${count}" ] || return 1
	awk '
		NR == FNR {
			ports[NR] = $0
			next
		}
		{
			print $0 "|" ports[FNR]
		}
	' "${ports_tmp}" "${ids_tmp}" >> "${WT_CACHE_START_PORT_MAP_FILE}" || return 1
	cat "${ports_tmp}" >> "${WT_RESERVED_PORTS_FILE}"
	sort -un "${WT_RESERVED_PORTS_FILE}" -o "${WT_RESERVED_PORTS_FILE}" 2>/dev/null
}

wt_load_node_env() {
	local node_id="$1"
	local json_file=""

	[ -n "${WT_NODE_CACHE_DIR}" ] || return 1
	[ -n "${node_id}" ] || return 1
	[ "${WT_NODE_ACTIVE_ID}" = "${node_id}" ] && return 0
	json_file="${WT_NODE_CACHE_DIR}/${node_id}.json"
	[ -f "${json_file}" ] || return 1
	wt_reset_active_node_env
	WT_NODE_ACTIVE_JSON="$(cat "${json_file}" 2>/dev/null)" || return 1
	[ -n "${WT_NODE_ACTIVE_JSON}" ] || return 1
	WT_NODE_ACTIVE_ID="${node_id}"
}

wt_node_get_plain_from_cache() {
	local node_id="$1"
	local field="$2"
	local store_field=""
	local value=""
	local jq_bin=""

	[ -n "${WT_NODE_CACHE_DIR}" ] || return 1
	[ -n "${node_id}" ] || return 1
	[ -n "${field}" ] || return 1
	store_field=$(fss_resolve_node_field_name "${field}")
	wt_load_node_env "${node_id}" || return 1
	jq_bin=$(fss_pick_jq_bin)
	[ -n "${jq_bin}" ] || return 1
	value=$(printf '%s' "${WT_NODE_ACTIVE_JSON}" | "${jq_bin}" -r --arg field "${store_field}" '
		def is_b64_field($key):
			$key == "password"
			or $key == "naive_pass"
			or $key == "v2ray_json"
			or $key == "xray_json"
			or $key == "tuic_json";
		. as $root
		| ($root[$field] // empty) as $v
		| if ($v | type) == "null" then
			""
		elif ($v | type) == "string" then
			if is_b64_field($field) and (($root._b64_mode // "") != "raw") and (($root._source // "") == "subscribe") then
				(try ($v | @base64d) catch $v)
			else
				$v
			end
		else
			($v | tostring)
		end
	' 2>/dev/null) || return 1
	printf '%s' "${value}"
}

wt_node_get() {
	local field="$1"
	local node_id="$2"
	local store_field=""
	local value=""

	if value=$(wt_node_get_plain_from_cache "${node_id}" "${field}" 2>/dev/null); then
		store_field=$(fss_resolve_node_field_name "${field}")
		[ -n "${value}" ] || return 0
		if fss_is_bool_field "${store_field}"; then
			[ "${value}" = "1" ] || return 0
		fi
		if fss_is_b64_field "${store_field}"; then
			case "${store_field}" in
			v2ray_json|xray_json|tuic_json)
				value=$(fss_compact_json_value "${value}")
				;;
			esac
			value=$(fss_b64_encode "${value}")
		fi
		printf '%s' "${value}"
		return 0
	fi
	fss_get_node_field_legacy "${node_id}" "${field}"
}

wt_node_get_plain() {
	local field="$1"
	local node_id="$2"
	local value=""

	if value=$(wt_node_get_plain_from_cache "${node_id}" "${field}" 2>/dev/null); then
		printf '%s' "${value}"
		return 0
	fi
	fss_get_node_field_plain "${node_id}" "${field}"
}

wt_node_count() {
	fss_get_node_count
}

run(){
	env -i PATH=${PATH} "$@"
}

wt_run_xray(){
	if [ -n "${WT_XRAY_GOMEMLIMIT}" ]; then
		env -i PATH="${PATH}" GOMEMLIMIT="${WT_XRAY_GOMEMLIMIT}" "$@"
	else
		env -i PATH="${PATH}" "$@"
	fi
}

wt_prepare_node_cache() {
	local node_id=""
	local blob=""
	local node_cache_dir=""

	wt_reset_active_node_env
	WT_NODE_CACHE_DIR=""
	[ "$(fss_detect_storage_schema)" = "2" ] || return 0
	WT_NODE_CACHE_DIR="${FSS_NODE_JSON_CACHE_DIR}"
	if [ -n "${WT_NODE_CACHE_DIR}" ];then
		if type fss_node_json_cache_is_fresh >/dev/null 2>&1 && fss_node_json_cache_is_fresh >/dev/null 2>&1; then
			:
		elif wt_try_node_tool_json_cache; then
			:
		elif type fss_refresh_node_json_cache >/dev/null 2>&1; then
			fss_refresh_node_json_cache >/dev/null 2>&1 || {
				WT_NODE_CACHE_DIR=""
			}
		else
			WT_NODE_CACHE_DIR=""
		fi
	fi
	if [ -n "${WT_NODE_CACHE_DIR}" ] && ls "${WT_NODE_CACHE_DIR}"/*.json >/dev/null 2>&1; then
		return 0
	fi

	node_cache_dir="${TMP2}/node_cache"
	WT_NODE_CACHE_DIR="${node_cache_dir}"
	mkdir -p "${WT_NODE_CACHE_DIR}" || {
		WT_NODE_CACHE_DIR=""
		return 1
	}
	rm -f ${WT_NODE_CACHE_DIR}/*.json >/dev/null 2>&1
	if type fss_dump_v2_node_json_dir >/dev/null 2>&1; then
		fss_dump_v2_node_json_dir "${WT_NODE_CACHE_DIR}" >/dev/null 2>&1 && {
			ls ${WT_NODE_CACHE_DIR}/*.json >/dev/null 2>&1 || {
				WT_NODE_CACHE_DIR=""
				return 1
			}
			return 0
		}
	fi
	fss_list_node_ids | while read node_id
	do
		[ -n "${node_id}" ] || continue
		blob=$(dbus get fss_node_${node_id})
		[ -n "${blob}" ] || continue
		fss_b64_decode "${blob}" > "${WT_NODE_CACHE_DIR}/${node_id}.json" 2>/dev/null || {
			rm -f "${WT_NODE_CACHE_DIR}/${node_id}.json"
		}
	done
	ls ${WT_NODE_CACHE_DIR}/*.json >/dev/null 2>&1 || {
		WT_NODE_CACHE_DIR=""
		return 1
	}
}

wt_prepare_node_env_cache() {
	[ -n "${WT_NODE_CACHE_DIR}" ] || wt_prepare_node_cache || return 1
	fss_clear_node_env_cache_artifacts >/dev/null 2>&1 || true
	return 0
}

wt_list_group_files() {
	if [ -f "${TMP2}/nodes_file_name.txt" ]; then
		sed 's#^.*/##' "${TMP2}/nodes_file_name.txt" 2>/dev/null
		return 0
	fi
	find ${TMP2} -name "wt_*.txt" 2>/dev/null | sed 's#^.*/##' | grep -v '^wt_xray_group\.txt$' | sort -t '_' -k2,2n -k3,3n
}

wt_retired_form(){
	local n="$1" t="$2" p=xray ai=""
	case "${t}" in
	5)
		fss_xray_form_transport_issue "" "" "" "" "" "5" "$(wt_node_get_plain server "$n")" "" "$(wt_node_get_plain trojan_ai "$n")" >/dev/null
		return $?
		;;
	8)
		fss_xray_form_transport_issue "" "" "" "" "" "8" "$(wt_node_get_plain hy2_server "$n")" "" "$(wt_node_get_plain hy2_ai "$n")" >/dev/null
		return $?
		;;
	3)
		p=v2ray
		;;
	4)
		p=xray
		;;
	*)
		return 1
		;;
	esac
	if [ "$(wt_node_get_plain "${p}_use_json" "$n")" = "1" ]; then
		local jb64="$(wt_node_get_plain "${p}_json" "$n")"
		[ -n "${jb64}" ] && fss_b64_decode "${jb64}" 2>/dev/null | grep -Eq '"allowInsecure"[[:space:]]*:[[:space:]]*true' && return 0
		return 1
	fi
	ai="$(wt_node_get_plain "${p}_network_security_ai" "$n")"
	fss_xray_form_transport_issue \
		"$(wt_node_get_plain "${p}_network" "$n")" \
		"$(wt_node_get_plain "${p}_headtype_kcp" "$n")" \
		"$(wt_node_get_plain "${p}_kcp_seed" "$n")" \
		"$(wt_node_get_plain "${p}_flow" "$n")" \
		"$(wt_node_get_plain "${p}_network_security" "$n")" \
		"${t}" \
		"$(wt_node_get_plain server "$n")" \
		"$(wt_node_get_plain xray_encryption "$n")" \
		"${ai}" >/dev/null
}

wt_build_nodes_index() {
	local jq_bin=""
	local json_files=""

	if [ "$(fss_detect_storage_schema)" = "2" ]; then
		if [ ! -s "${FSS_NODE_JSON_INDEX_FILE}" ]; then
			wt_try_node_tool_json_cache >/dev/null 2>&1 || true
		fi
		if [ -s "${FSS_NODE_JSON_INDEX_FILE}" ]; then
			cp -f "${FSS_NODE_JSON_INDEX_FILE}" ${TMP2}/nodes_index.txt 2>/dev/null || true
			[ -f "${TMP2}/nodes_index.txt" ] && sort -t "|" -nk1 ${TMP2}/nodes_index.txt -o ${TMP2}/nodes_index.txt 2>/dev/null
			[ -s "${TMP2}/nodes_index.txt" ] && return 0
		fi
	fi
	if [ -n "${WT_NODE_CACHE_DIR}" ];then
		jq_bin=$(fss_pick_jq_bin)
		if [ -n "${jq_bin}" ];then
			json_files=$(find "${WT_NODE_CACHE_DIR}" -name "*.json" | sort -t "/" -nk5)
			[ -n "${json_files}" ] && "${jq_bin}" -r "${FSS_XRAY_RETIRED_JQ}"'
				[
					(input_filename | split("/")[-1] | rtrimstr(".json")),
					(
						((.type // "") | tostring) as $type
						| if ($type | length) == 1 then "0" + $type else $type end
					),
					((.ss_obfs // "") | tostring),
					((.method // "") | tostring)
				] + (if retired_transport then ["retired"] else [] end) | join("|")
			' ${json_files} 2>/dev/null > ${TMP2}/nodes_index.txt && {
				sort -t "|" -nk1 ${TMP2}/nodes_index.txt -o ${TMP2}/nodes_index.txt
				return 0
			}
		fi
	fi

	: >${TMP2}/nodes_index.txt
	fss_list_node_ids | while read node_id
	do
		[ -z "${node_id}" ] && continue
		local type="$(wt_node_get type "${node_id}")" retired=""
		case "$type" in 3|4|5|8) wt_retired_form "$node_id" "$type" && retired="|retired" ;; esac
		printf "%s|%02d|%s|%s%s\n" \
			"${node_id}" \
			"$type" \
			"$(wt_node_get ss_obfs ${node_id})" \
			"$(wt_node_get method ${node_id})" "$retired" \
			>>${TMP2}/nodes_index.txt
	done
	sort -t "|" -nk1 ${TMP2}/nodes_index.txt -o ${TMP2}/nodes_index.txt
}

wt_get_node_group_tag() {
	local node_id="$1"

	[ -n "${node_id}" ] || return 1
	[ -f "${TMP2}/nodes_index.txt" ] || return 1
	awk -F '|' -v node_id="${node_id}" '
		function ss_tag(obfs, method,    obfs_enable, is_2022) {
			obfs_enable = (obfs != "" && obfs != "0") ? 1 : 0
			is_2022 = (method ~ /2022-blake/) ? 1 : 0
			if (is_2022 == 1) {
				return obfs_enable ? "00_05" : "00_04"
			}
			return obfs_enable ? "00_02" : "00_01"
		}
		$1 == node_id {
			if ($5 == "retired") { print "retired"; exit }
			if ($2 == "00") {
				print ss_tag($3, $4)
			} else {
				print $2
			}
			exit
		}
	' "${TMP2}/nodes_index.txt"
}

wt_get_group_file_by_tag() {
	local group_tag="$1"

	[ -n "${group_tag}" ] || return 1
	[ -f "${TMP2}/nodes_file_name.txt" ] || return 1
	awk -v group_tag="${group_tag}" '
		$0 ~ ("_" group_tag "\\.txt$") {
			print
			exit
		}
	' "${TMP2}/nodes_file_name.txt"
}

wt_rotate_display_order_for_current_node() {
	local curr_node="$1"
	local display_file="${TMP2}/wt_display_order.txt"
	local max_show=""
	local back=10
	local curr_pos=""
	local start_pos=1
	local tmp_file=""

	[ -s "${display_file}" ] || return 1
	[ -n "${curr_node}" ] || return 0
	curr_pos=$(awk -v target="${curr_node}" '{ gsub(/[ \t\r]+/, "", $0); if ($0 == target) { print NR; exit } }' "${display_file}" 2>/dev/null)
	[ -n "${curr_pos}" ] || return 0

	max_show=$(dbus get ss_basic_row 2>/dev/null)
	case "${max_show}" in
	''|*[!0-9]*) max_show=0 ;;
	esac
	if [ "${max_show}" -gt "1" ] 2>/dev/null; then
		back=$((max_show / 2))
	else
		back=10
	fi
	start_pos=$((curr_pos - back))
	[ "${start_pos}" -lt 1 ] && start_pos=1
	[ "${start_pos}" -le 1 ] && return 0

	tmp_file="${display_file}.rot.$$"
	awk -v start="${start_pos}" '
		NR >= start { tail[++nt] = $0; next }
		{ head[++nh] = $0 }
		END {
			for (i = 1; i <= nt; i++) print tail[i]
			for (j = 1; j <= nh; j++) print head[j]
		}
	' "${display_file}" > "${tmp_file}" 2>/dev/null && mv -f "${tmp_file}" "${display_file}" || {
		rm -f "${tmp_file}" >/dev/null 2>&1
		return 1
	}
	return 0
}

wt_rotate_nodes_manifest_by_file() {
	local curr_file="$1"
	local curr_line=""

	[ -f "${TMP2}/nodes_file_name.txt" ] || return 1
	[ -n "${curr_file}" ] || return 1
	curr_line=$(awk -v target="${curr_file}" '$0 == target {print NR; exit}' "${TMP2}/nodes_file_name.txt")
	[ -n "${curr_line}" ] || curr_line=1
	if [ "${curr_line}" -gt "1" ] 2>/dev/null; then
		sed -n "${curr_line},\$p" "${TMP2}/nodes_file_name.txt" > "${TMP2}/nodes_file_name-1.txt"
		sed -n "1,${curr_line}p" "${TMP2}/nodes_file_name.txt" | sed '$d' > "${TMP2}/nodes_file_name-2.txt"
		cat "${TMP2}/nodes_file_name-1.txt" "${TMP2}/nodes_file_name-2.txt" > "${TMP2}/nodes_file_name.txt"
		rm -f "${TMP2}/nodes_file_name-1.txt" "${TMP2}/nodes_file_name-2.txt"
	fi
}

wt_order_lines_by_display_order() {
	local src_file="$1"
	local dst_file="$2"
	local display_file="${TMP2}/wt_display_order.txt"
	local hist_file=""
	local tmp_file=""

	[ -f "${src_file}" ] || return 1
	[ -n "${dst_file}" ] || return 1
	if [ ! -s "${display_file}" ]; then
		if [ "${src_file}" != "${dst_file}" ]; then
			cp -f "${src_file}" "${dst_file}"
		fi
		return 0
	fi
	if [ "${WT_SINGLE}" != "1" ]; then
		if [ -s "${WT_WEBTEST_HISTORY}" ]; then
			hist_file="${WT_WEBTEST_HISTORY}"
		elif [ -s "${WT_WEBTEST_BACKUP}" ]; then
			hist_file="${WT_WEBTEST_BACKUP}"
		fi
	fi
	tmp_file="${dst_file}.ord.$$"
	awk -F '|' -v hist_file="${hist_file}" -v curr_node="${WT_CURRENT_DISPLAY_NODE}" '
		BEGIN {
			if (hist_file != "") {
				while ((getline hline < hist_file) > 0) {
					gsub(/\r$/, "", hline)
					hn = split(hline, hf, ">")
					if (hn >= 2) {
						hid = hf[1]
						hval = hf[2]
						gsub(/[ \t]+/, "", hid)
						gsub(/[ \t]+/, "", hval)
						if (hid != "" && hid != "stop" && hid != "ts") {
							last_val[hid] = hval
						}
					}
				}
				close(hist_file)
				for (hid in last_val) {
					if ((last_val[hid] == "timeout" || last_val[hid] == "failed") && hid != curr_node) {
						demote[hid] = 1
					}
				}
			}
		}
		NR == FNR {
			gsub(/[ \t\r]+/, "", $1)
			if ($1 != "" && !($1 in order_pos)) {
				order_pos[$1] = ++order_n
				order_id[order_n] = $1
			}
			next
		}
		{
			id = $1
			gsub(/[ \t\r]+/, "", id)
			if (id == "") next
			if (id in order_pos) {
				idx = order_pos[id]
				if (idx in bucket) {
					bucket[idx] = bucket[idx] "\n" $0
				} else {
					bucket[idx] = $0
				}
			} else {
				extra[++extra_n] = $0
				extra_id[extra_n] = id
			}
		}
		END {
			for (i = 1; i <= order_n; i++) {
				if ((i in bucket) && !(order_id[i] in demote)) {
					print bucket[i]
				}
			}
			for (j = 1; j <= extra_n; j++) {
				if (!(extra_id[j] in demote)) {
					print extra[j]
				}
			}
			for (i = 1; i <= order_n; i++) {
				if ((i in bucket) && (order_id[i] in demote)) {
					print bucket[i]
				}
			}
			for (j = 1; j <= extra_n; j++) {
				if (extra_id[j] in demote) {
					print extra[j]
				}
			}
		}
	' "${display_file}" "${src_file}" > "${tmp_file}" 2>/dev/null && mv -f "${tmp_file}" "${dst_file}" || {
		rm -f "${tmp_file}" >/dev/null 2>&1
		if [ "${src_file}" != "${dst_file}" ]; then
			cp -f "${src_file}" "${dst_file}"
		fi
	}
}

wt_prepare_group_order() {
	local curr_node=""
	local curr_tag=""
	local curr_file=""
	local first_file=""
	local first_name=""
	local first_tag=""
	local group_file=""
	local anytls_file=""

	[ "${WT_GROUP_ORDER_PREPARED}" = "1" ] && return 0
	[ -s "${TMP2}/nodes_file_name.txt" ] || return 1

	curr_node=$(fss_get_current_node_id)
	[ -z "${curr_node}" ] && curr_node=$(fss_get_first_node_id)
	WT_CURRENT_DISPLAY_NODE="${curr_node}"
	if [ -n "${curr_node}" ] && [ -s "${TMP2}/wt_display_order.txt" ]; then
		wt_rotate_display_order_for_current_node "${curr_node}"
		[ -s "${TMP2}/wt_xray_group.txt" ] && wt_order_lines_by_display_order "${TMP2}/wt_xray_group.txt" "${TMP2}/wt_xray_group.txt"
		while IFS= read -r group_file
		do
			[ -n "${group_file}" ] && [ -s "${group_file}" ] && wt_order_lines_by_display_order "${group_file}" "${group_file}"
		done < "${TMP2}/nodes_file_name.txt"
		curr_tag=$(wt_get_node_group_tag "${curr_node}")
		if [ -n "${curr_tag}" ]; then
			curr_file=$(wt_get_group_file_by_tag "${curr_tag}")
			if [ -n "${curr_file}" ] && [ -f "${curr_file}" ]; then
				wt_rotate_nodes_manifest_by_file "${curr_file}"
			fi
		fi
	fi

	first_file=$(sed -n '1p' "${TMP2}/nodes_file_name.txt")
	[ -f "${first_file}" ] || return 1
	first_name=${first_file##*/}
	first_tag=${first_name#wt_*_}
	first_tag=${first_tag%%.*}
	[ -n "${first_tag}" ] || return 1

	WT_GROUP_CURRENT_TAG="${first_tag}"
	WT_GROUP_CURRENT_FILE="${first_file}"
	WT_GROUP_PREVIEW_FILE="${first_file}"
	anytls_file=$(grep -E '_09\.txt$' ${TMP2}/nodes_file_name.txt 2>/dev/null | head -n 1)
	if { wt_group_type_is_xray_like "${first_tag}" || [ "${first_tag}" = "09" ]; } && [ -s "${TMP2}/wt_xray_group.txt" ] && [ -n "${anytls_file}" ] && [ -s "${anytls_file}" ]; then
		cat "${TMP2}/wt_xray_group.txt" "${anytls_file}" > "${TMP2}/wt_unified_preview.txt" 2>/dev/null
		wt_order_lines_by_display_order "${TMP2}/wt_unified_preview.txt" "${TMP2}/wt_unified_preview.txt"
		WT_GROUP_PREVIEW_FILE="${TMP2}/wt_unified_preview.txt"
	elif wt_group_type_is_xray_like "${first_tag}" && [ -s "${TMP2}/wt_xray_group.txt" ]; then
		WT_GROUP_PREVIEW_FILE="${TMP2}/wt_xray_group.txt"
	fi
	WT_GROUP_ORDER_PREPARED=1
}

wt_webtest_cache_write_materialize_index() {
	local tmp_file="${FSS_WEBTEST_CACHE_INDEX_FILE}.tmp.$$"
	local meta_file=""
	local node_id=""
	local start_port=""
	local count=0

	wt_webtest_cache_prepare_dirs || return 1
	: > "${tmp_file}"
	for meta_file in "${FSS_WEBTEST_CACHE_META_DIR}"/*.meta
	do
		[ -f "${meta_file}" ] || continue
		node_id=$(basename "${meta_file}" .meta)
		[ -s "${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json" ] || continue
		start_port=$(sed -n 's/^start_port=//p' "${meta_file}" | sed -n '1p')
		printf '%s|%s\n' "${node_id}" "${start_port}" >> "${tmp_file}"
		count=$((count + 1))
	done
	if [ "${count}" -gt 0 ]; then
		sort -t "|" -nk1 "${tmp_file}" -o "${tmp_file}" 2>/dev/null
		mv -f "${tmp_file}" "${FSS_WEBTEST_CACHE_INDEX_FILE}"
	else
		rm -f "${tmp_file}" "${FSS_WEBTEST_CACHE_INDEX_FILE}"
	fi
}

wt_group_type_is_xray_like() {
	case "$1" in
	00_01|00_02|00_04|00_05|03|04|05|08|10)
		return 0
		;;
	esac
	return 1
}

wt_group_preview_count() {
	case "$1" in
	00_01|00_02|00_04|00_05|03|04|05|08|10)
		if wt_pick_webtest_tool >/dev/null 2>&1; then
			printf '%s\n' 9999
		else
			printf '%s\n' "${WT_XRAY_THREADS:-1}"
		fi
		;;
	01)
		printf '%s\n' "${WT_SSR_THREADS:-1}"
		;;
	06|07|09)
		printf '%s\n' 9999
		;;
	*)
		printf '%s\n' 4
		;;
	esac
}

wt_show_current_group_preview() {
	local preview_file="$1"
	local node_type="$2"
	local preview_lines=""
	local nu=""

	[ -f "${preview_file}" ] || return 0
	if wt_group_type_is_xray_like "${node_type}" && wt_pick_webtest_tool >/dev/null 2>&1; then
		wt_set_batch_state_from_file "${preview_file}" "loading..." ""
		return 0
	fi
	preview_lines=$(wt_group_preview_count "${node_type}")
	[ -n "${preview_lines}" ] || preview_lines=1
	if [ "${preview_lines}" -ge 9999 ] 2>/dev/null; then
		wt_set_batch_state_from_file "${preview_file}" "loading..." ""
		return 0
	fi
	sed -n "1,${preview_lines}p" ${preview_file} | while read nu
	do
		[ -n "${nu}" ] || continue
		wt_set_batch_state "${nu}" "loading..."
	done
}

wt_ensure_node_direct_dns_ready() {
	local dns_plan=""

	fss_refresh_node_direct_cache >/dev/null 2>&1 || return 1
	if ! fss_node_direct_cache_differs_from_runtime; then
		return 0
	fi
	[ "$(dbus get ss_basic_enable)" = "1" ] || {
		fss_sync_node_direct_runtime >/dev/null 2>&1
		return 0
	}
	dns_plan=$(dbus get ss_basic_dns_plan)
	case "${dns_plan}" in
	1|2)
		sh /koolshare/ss/ssconfig.sh refresh_node_direct_dns >/dev/null 2>&1
		;;
	*)
		fss_sync_node_direct_runtime >/dev/null 2>&1
		;;
	esac
}

refresh_node_direct_after_schema2_change() {
	local dns_plan=""

	fss_refresh_node_direct_cache >/dev/null 2>&1 || return 1
	if ! fss_node_direct_cache_differs_from_runtime; then
		return 0
	fi
	[ "$(dbus get ss_basic_enable)" = "1" ] || {
		fss_sync_node_direct_runtime >/dev/null 2>&1
		return 0
	}
	dns_plan=$(dbus get ss_basic_dns_plan)
	case "${dns_plan}" in
	1|2)
		sh /koolshare/ss/ssconfig.sh refresh_node_direct_dns >/dev/null 2>&1
		;;
	*)
		fss_sync_node_direct_runtime >/dev/null 2>&1
		;;
	esac
	return 0
}

wt_webtest_cache_prepare_dirs() {
	mkdir -p "${FSS_WEBTEST_CACHE_DIR}" \
		"${FSS_WEBTEST_CACHE_NODE_DIR}" \
		"${FSS_WEBTEST_CACHE_META_DIR}" || return 1
}

wt_webtest_cache_global_meta_get() {
	local key="$1"

	[ -f "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" | sed -n '1p'
}

wt_collect_xray_like_ids_file() {
	local out_file="$1"

	[ -n "${out_file}" ] || return 1
	awk -F '|' '
		$1 != "" && $5 != "retired" && ($2 == "00" || $2 == "03" || $2 == "04" || $2 == "05" || $2 == "08" || $2 == "10") {
			print $1
		}
	' "${TMP2}/nodes_index.txt" > "${out_file}"
}

wt_filter_supported_ids_file() {
	local src_file="$1"
	local out_file="$2"

	[ -f "${src_file}" ] || return 1
	[ -n "${out_file}" ] || return 1
	[ -f "${TMP2}/nodes_index.txt" ] || return 1
	awk -F '|' '
		NR == FNR {
			if ($1 != "") {
				want[$1] = 1
			}
			next
		}
		want[$1] && $5 != "retired" && ($2 == "00" || $2 == "03" || $2 == "04" || $2 == "05" || $2 == "08" || $2 == "10") {
			print $1
		}
	' "${src_file}" "${TMP2}/nodes_index.txt" | sort -u > "${out_file}"
}

wt_md5_of_file() {
	local file_path="$1"

	[ -f "${file_path}" ] || {
		printf '%s' "none"
		return 0
	}
	md5sum "${file_path}" 2>/dev/null | awk '{print $1}'
}

wt_webtest_cache_write_global_meta() {
	local ids_file="$1"
	local tmp_file="${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}.tmp.$$"
	local node_config_ts=""
	local xray_count=""
	local xray_ids_md5=""

	[ -f "${ids_file}" ] || return 1
	wt_webtest_cache_prepare_dirs || return 1
	node_config_ts=$(fss_get_node_config_ts)
	[ "${node_config_ts}" != "0" ] || node_config_ts=$(fss_touch_node_config_ts)
	xray_count=$(wc -l < "${ids_file}" | tr -d ' ')
	[ -n "${xray_count}" ] || xray_count=0
	xray_ids_md5=$(wt_md5_of_file "${ids_file}")
	cat > "${tmp_file}" <<-EOF
		cache_rev=${WT_WEBTEST_CACHE_REV}
		gen_rev=${WT_WEBTEST_CACHE_GEN_REV}
		linux_ver=${LINUX_VER}
		ss_basic_tfo=${ss_basic_tfo}
		node_config_ts=${node_config_ts}
		xray_count=${xray_count}
		xray_ids_md5=${xray_ids_md5}
		built_at=$(date +%s)
	EOF
	mv -f "${tmp_file}" "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}"
}

wt_webtest_cache_is_globally_fresh() {
	local ids_file="$1"
	local node_config_ts=""
	local current_count=""
	local current_ids_md5=""
	local cache_rev=""
	local gen_rev=""
	local linux_ver=""
	local cache_tfo=""
	local cache_node_config_ts=""
	local cache_xray_count=""
	local cache_xray_ids_md5=""

	[ -f "${ids_file}" ] || return 1
	current_count=$(wc -l < "${ids_file}" | tr -d ' ')
	[ -n "${current_count}" ] || current_count=0
	[ "${current_count}" -gt 0 ] || return 0
	[ -f "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" ] || return 1
	current_ids_md5=$(wt_md5_of_file "${ids_file}")
	cache_rev=$(wt_webtest_cache_global_meta_get "cache_rev")
	gen_rev=$(wt_webtest_cache_global_meta_get "gen_rev")
	linux_ver=$(wt_webtest_cache_global_meta_get "linux_ver")
	cache_tfo=$(wt_webtest_cache_global_meta_get "ss_basic_tfo")
	cache_node_config_ts=$(wt_webtest_cache_global_meta_get "node_config_ts")
	cache_xray_count=$(wt_webtest_cache_global_meta_get "xray_count")
	cache_xray_ids_md5=$(wt_webtest_cache_global_meta_get "xray_ids_md5")
	node_config_ts=$(fss_get_node_config_ts)
	[ "${cache_rev}" = "${WT_WEBTEST_CACHE_REV}" ] || return 1
	[ "${gen_rev}" = "${WT_WEBTEST_CACHE_GEN_REV}" ] || return 1
	[ "${linux_ver}" = "${LINUX_VER}" ] || return 1
	[ "${cache_tfo}" = "${ss_basic_tfo}" ] || return 1
	[ "${cache_node_config_ts}" = "${node_config_ts}" ] || return 1
	[ "${cache_xray_count}" = "${current_count}" ] || return 1
	[ "${cache_xray_ids_md5}" = "${current_ids_md5}" ] || return 1
	[ -s "${FSS_WEBTEST_CACHE_INDEX_FILE}" ] || return 1
	awk -F '|' '{print $1}' "${FSS_WEBTEST_CACHE_INDEX_FILE}" 2>/dev/null | cmp -s - "${ids_file}" || return 1
	[ -s "${FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE}" ] || return 1
}

wt_webtest_cache_lock_acquire() {
	local waited=0
	local owner_pid=""
	local owner_phase=""
	local owner_count=""

	while ! mkdir "${WT_WEBTEST_CACHE_LOCK}" 2>/dev/null
	do
		owner_pid=$(sed -n '1p' "${WT_WEBTEST_CACHE_LOCK}/pid" 2>/dev/null)
		if [ -n "${owner_pid}" ] && kill -0 "${owner_pid}" 2>/dev/null; then
			if [ "${WT_CACHE_LOGGING}" = "1" ]; then
				owner_phase="$(wt_cache_state_get "phase")"
				owner_count="$(wt_cache_state_get "target_count")"
				[ $((waited % 3)) -eq 0 ] && wt_cache_log "ℹ️节点配置缓存正在由其它任务重建，当前阶段：${owner_phase:-unknown}，目标节点：${owner_count:-0}，已等待 ${waited}s。"
			fi
			[ "${waited}" -lt 120 ] || return 1
			sleep 1
			waited=$((waited + 1))
			continue
		fi
		rm -rf "${WT_WEBTEST_CACHE_LOCK}" >/dev/null 2>&1
	done
	echo "$$" > "${WT_WEBTEST_CACHE_LOCK}/pid"
}

wt_webtest_cache_lock_release() {
	rm -rf "${WT_WEBTEST_CACHE_LOCK}" >/dev/null 2>&1
}

wt_webtest_cache_prune_stale() {
	local source_ids_file="$1"
	local active_ids_file="${TMP2}/webtest_cache_active_ids.txt"
	local node_id=""

	wt_webtest_cache_prepare_dirs >/dev/null 2>&1 || return 0
	if [ -n "${source_ids_file}" ] && [ -f "${source_ids_file}" ]; then
		sort -u "${source_ids_file}" > "${active_ids_file}" 2>/dev/null || cp -f "${source_ids_file}" "${active_ids_file}"
	elif [ -s "${TMP2}/nodes_index.txt" ]; then
		: > "${active_ids_file}"
		wt_collect_xray_like_ids_file "${active_ids_file}"
	else
		: > "${active_ids_file}"
	fi
	{
		find "${FSS_WEBTEST_CACHE_META_DIR}" -name "*.meta" 2>/dev/null | while read -r meta_file
		do
			[ -n "${meta_file}" ] || continue
			basename "${meta_file}" .meta
		done
		find "${FSS_WEBTEST_CACHE_NODE_DIR}" -name '*_outbounds.json' 2>/dev/null | sed -n 's#^.*/\([0-9][0-9]*\)_outbounds\.json$#\1#p'
	} | sort -u | while read -r node_id
	do
		[ -n "${node_id}" ] || continue
		grep -Fxq "${node_id}" "${active_ids_file}" 2>/dev/null && continue
		rm -f "${FSS_WEBTEST_CACHE_META_DIR}/${node_id}.meta" \
			"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json" \
			"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_start.sh" \
			"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_stop.sh" \
			"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_anytls.pass" \
			"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_anytls.pid"
	done
	rm -f "${active_ids_file}"
}

wt_webtest_cache_settings_match() {
	local cache_rev=""
	local gen_rev=""
	local linux_ver=""
	local cache_tfo=""

	[ -f "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" ] || return 1
	cache_rev=$(wt_webtest_cache_global_meta_get "cache_rev")
	gen_rev=$(wt_webtest_cache_global_meta_get "gen_rev")
	linux_ver=$(wt_webtest_cache_global_meta_get "linux_ver")
	cache_tfo=$(wt_webtest_cache_global_meta_get "ss_basic_tfo")
	[ "${cache_rev}" = "${WT_WEBTEST_CACHE_REV}" ] || return 1
	[ "${gen_rev}" = "${WT_WEBTEST_CACHE_GEN_REV}" ] || return 1
	[ "${linux_ver}" = "${LINUX_VER}" ] || return 1
	[ "${cache_tfo}" = "${ss_basic_tfo}" ] || return 1
}

wt_node_json_meta_get() {
	local node_id="$1"
	local key="$2"
	local json_file=""

	[ -n "${WT_NODE_CACHE_DIR}" ] || return 1
	[ -n "${node_id}" ] || return 1
	[ -n "${key}" ] || return 1
	json_file="${WT_NODE_CACHE_DIR}/${node_id}.json"
	[ -f "${json_file}" ] || return 1
	sed -n 's/.*"'"${key}"'":[[:space:]]*"\{0,1\}\([^",}]*\)"\{0,1\}.*/\1/p' "${json_file}" | sed -n '1p'
}

wt_node_current_rev_get() {
	local node_id="$1"
	local current_rev=""

	[ -n "${node_id}" ] || return 1
	current_rev=$(fss_get_node_field_plain "${node_id}" "_rev" 2>/dev/null)
	[ -n "${current_rev}" ] || current_rev=$(wt_node_json_meta_get "${node_id}" "_rev")
	[ -n "${current_rev}" ] || current_rev="0"
	printf '%s\n' "${current_rev}"
}

wt_collect_missing_webtest_cache_ids() {
	local ids_file="$1"
	local out_file="$2"
	local node_id=""
	local cache_out=""
	local meta_file=""
	local current_rev=""
	local cached_rev=""

	[ -f "${ids_file}" ] || return 1
	[ -n "${out_file}" ] || return 1
	: > "${out_file}"
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		cache_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
		meta_file="${FSS_WEBTEST_CACHE_META_DIR}/${node_id}.meta"
		if [ -s "${cache_out}" ] && [ -f "${meta_file}" ]; then
			current_rev=$(wt_node_current_rev_get "${node_id}")
			cached_rev=$(sed -n 's/^node_rev=//p' "${meta_file}" | sed -n '1p')
			[ -n "${cached_rev}" ] || cached_rev="0"
			[ "${cached_rev}" = "${current_rev}" ] && continue
		fi
		printf '%s\n' "${node_id}" >> "${out_file}"
	done < "${ids_file}"
}

wt_rebuild_webtest_cache_from_ids() {
	local ids_file="$1"
	local build_ids_file="${TMP2}/cache_build_ids.txt"
	local node_id=""
	local xray_count=0
	local worker_pids=""
	local worker_fifo="${TMP2}/cache_build_fifo"
	local worker_threads="1"
	local fail_file="${TMP2}/cache_build.fail"
	local allow_incremental="0"

	[ -f "${ids_file}" ] || return 1
	wt_cache_state_begin "webtest_rebuild" "${ids_file}" "检测到节点配置缓存缺失或已过期，开始重建。"
	wt_cache_log "ℹ️检测到节点配置缓存缺失或已过期，开始重建。"
	if wt_try_node_tool_webtest_cache "${ids_file}"; then
		wt_cache_state_ready "webtest_rebuild" "${ids_file}" "node-tool 已完成节点配置缓存重建。"
		return 0
	fi
	wt_cache_log "ℹ️node-tool 未完成缓存构建，回退 shell 生成器继续重建。"
	wt_webtest_cache_prepare_dirs || return 1
	wt_webtest_cache_prune_stale "${ids_file}" >/dev/null 2>&1
	xray_count=$(wc -l < "${ids_file}" | tr -d ' ')
	[ -n "${xray_count}" ] || xray_count=0
	if wt_webtest_cache_settings_match; then
		allow_incremental="1"
	fi
	if [ "${allow_incremental}" = "1" ]; then
		wt_cache_state_phase "scan" "webtest_rebuild" "${ids_file}" "正在检查缺失或过期的节点配置缓存。"
		wt_cache_log "ℹ️正在检查缺失或过期的节点配置缓存。"
		wt_collect_missing_webtest_cache_ids "${ids_file}" "${build_ids_file}" || return 1
	else
		wt_cache_state_phase "full_rebuild" "webtest_rebuild" "${ids_file}" "当前缓存不可增量复用，准备全量重建。"
		wt_cache_log "ℹ️当前缓存不可增量复用，准备全量重建。"
		cp -f "${ids_file}" "${build_ids_file}" || return 1
	fi
	[ -s "${build_ids_file}" ] || {
		wt_cache_state_phase "finalize" "webtest_rebuild" "${ids_file}" "缓存已是最新，正在整理索引。"
		wt_cache_log "ℹ️缓存已是最新，正在整理索引。"
		wt_webtest_cache_prune_stale "${ids_file}" >/dev/null 2>&1
		wt_webtest_cache_write_materialize_index || return 1
		wt_webtest_cache_write_all_outbounds "${ids_file}" >/dev/null 2>&1 || true
		wt_webtest_cache_write_global_meta "${ids_file}" || return 1
		wt_cache_state_ready "webtest_rebuild" "${ids_file}" "节点配置缓存已就绪。"
		return 0
	}
	wt_cache_state_phase "prepare" "webtest_rebuild" "${ids_file}" "正在准备测速运行产物。"
	wt_cache_log "ℹ️正在准备测速运行产物。"
	wt_init_reserved_ports
	wt_reset_active_node_env
	WT_CACHE_START_PORT_MAP_FILE="${TMP2}/cache_start_ports.txt"
	wt_assign_webtest_cache_start_ports "${build_ids_file}" || return 1
	worker_threads=$(wt_get_cache_build_threads)
	printf '%s' "${worker_threads}" | grep -Eq '^[0-9]+$' || worker_threads="1"
	[ "${worker_threads}" -gt 0 ] || worker_threads="1"
	rm -f "${fail_file}"
	wt_open_fifo_pool "${worker_threads}" "${worker_fifo}"
	wt_cache_state_phase "build" "webtest_rebuild" "${ids_file}" "正在生成节点测速配置缓存。"
	wt_cache_log "ℹ️正在生成节点测速配置缓存。"
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		read -r _ <&3
		{
			trap 'echo >&3' EXIT
			wt_webtest_cache_build_node "${node_id}" >/dev/null 2>&1 || {
				echo "${node_id}" >> "${fail_file}"
				fss_clear_webtest_cache_node "${node_id}" >/dev/null 2>&1
			}
		} &
		worker_pids="${worker_pids} $!"
	done < "${build_ids_file}"
	[ -n "${worker_pids}" ] && wait ${worker_pids}
	wt_close_fifo_pool
	rm -f "${WT_CACHE_START_PORT_MAP_FILE}"
	WT_CACHE_START_PORT_MAP_FILE=""
	[ ! -s "${fail_file}" ] || return 1

	wt_cache_state_phase "finalize" "webtest_rebuild" "${ids_file}" "正在整理测速缓存索引。"
	wt_cache_log "ℹ️正在整理测速缓存索引。"
	wt_webtest_cache_prune_stale "${ids_file}" >/dev/null 2>&1
	wt_webtest_cache_write_materialize_index || return 1
	wt_webtest_cache_write_all_outbounds "${ids_file}" >/dev/null 2>&1 || true
	wt_webtest_cache_write_global_meta "${ids_file}" || return 1
	wt_cache_state_ready "webtest_rebuild" "${ids_file}" "节点配置缓存重建完成。"
	wt_cache_log "ℹ️节点配置缓存重建完成。"
}

wt_webtest_cache_build_node() {
	local node_id="$1"
	local node_type=""
	local cache_mark=""
	local meta_file=""
	local cache_out=""
	local cache_start=""
	local cache_stop=""
	local tmp_meta=""
	local tmp_out=""
	local tmp_start=""
	local tmp_stop=""
	local current_rev="0"

	[ -n "${node_id}" ] || return 1
	[ -n "${WT_NODE_CACHE_DIR}" ] || return 1
	[ -n "${LINUX_VER}" ] || LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')
	[ -n "${ss_basic_tfo}" ] || ss_basic_tfo="$(dbus get ss_basic_tfo)"
	[ -n "${ss_basic_tfo}" ] || ss_basic_tfo="0"
	wt_webtest_cache_prepare_dirs || return 1
	node_type=$(wt_node_get type "${node_id}")
	cache_mark="cache_${node_id}"
	meta_file="${FSS_WEBTEST_CACHE_META_DIR}/${node_id}.meta"
	cache_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
	cache_start="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_start.sh"
	cache_stop="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_stop.sh"
	tmp_meta="${meta_file}.tmp.$$"
	tmp_out="${cache_out}.tmp.$$"
	tmp_start="${cache_start}.tmp.$$"
	tmp_stop="${cache_stop}.tmp.$$"

	rm -f "${tmp_meta}" "${tmp_out}" "${tmp_start}" "${tmp_stop}"
	WT_LAST_START_PORT=""
	WT_PRESET_START_PORT=""
	[ -n "${WT_CACHE_START_PORT_MAP_FILE}" ] && WT_PRESET_START_PORT=$(wt_cache_start_port_get "${node_id}")
	WT_GEN_OUT_FILE="${tmp_out}"
	WT_GEN_START_FILE="${tmp_start}"
	WT_GEN_STOP_FILE="${tmp_stop}"
	WT_OUTBOUND_OBJECT_ONLY="1"

	case "${node_type}" in
	0)
		wt_gen_ss_outbound "${node_id}" "${cache_mark}"
		;;
	3)
		wt_gen_vmess_outbound "${node_id}" "${cache_mark}"
		;;
	4)
		wt_gen_vless_outbound "${node_id}" "${cache_mark}"
		;;
	5)
		wt_gen_trojan_outbound "${node_id}" "${cache_mark}"
		;;
	8)
		wt_gen_hy2_outbound "${node_id}" "${cache_mark}"
		;;
	9)
		wt_gen_anytls_outbound "${node_id}" "${cache_mark}"
		;;
	*)
		WT_OUTBOUND_OBJECT_ONLY=""
		WT_GEN_OUT_FILE=""
		WT_GEN_START_FILE=""
		WT_GEN_STOP_FILE=""
		return 1
		;;
	esac
	WT_OUTBOUND_OBJECT_ONLY=""
	WT_GEN_OUT_FILE=""
	WT_GEN_START_FILE=""
	WT_GEN_STOP_FILE=""

	[ -s "${tmp_out}" ] || {
		rm -f "${tmp_meta}" "${tmp_out}" "${tmp_start}" "${tmp_stop}"
		return 1
	}

	current_rev=$(wt_node_current_rev_get "${node_id}")
	cat > "${tmp_meta}" <<-EOF
		node_type=${node_type}
		node_rev=${current_rev}
		linux_ver=${LINUX_VER}
		ss_basic_tfo=${ss_basic_tfo}
		builder=shell
		has_start=0
		has_stop=0
		start_port=${WT_LAST_START_PORT}
		built_at=$(date +%s)
	EOF

	if [ -f "${tmp_start}" ]; then
		sed -i '/^has_start=/c\has_start=1' "${tmp_meta}" 2>/dev/null
	fi
	if [ -f "${tmp_stop}" ]; then
		sed -i '/^has_stop=/c\has_stop=1' "${tmp_meta}" 2>/dev/null
	fi

	mv -f "${tmp_out}" "${cache_out}" || {
		rm -f "${tmp_out}" "${tmp_meta}" "${tmp_start}" "${tmp_stop}"
		return 1
	}
	if [ -f "${tmp_start}" ]; then
		mv -f "${tmp_start}" "${cache_start}"
		chmod +x "${cache_start}"
	else
		rm -f "${cache_start}"
	fi
	if [ -f "${tmp_stop}" ]; then
		mv -f "${tmp_stop}" "${cache_stop}"
		chmod +x "${cache_stop}"
	else
		rm -f "${cache_stop}"
	fi
	mv -f "${tmp_meta}" "${meta_file}" || {
		rm -f "${tmp_meta}"
		return 1
	}
	return 0
}

wt_ensure_webtest_cache_nodes_file() {
	local src_ids_file="$1"
	local ids_file="${TMP2}/xray_like_nodes.ensure"
	local build_ids_file="${TMP2}/cache_build.ensure"
	local node_id=""
	local ret=0

	[ -f "${src_ids_file}" ] || return 1
	if [ "$(fss_detect_storage_schema)" = "2" ]; then
	if wt_try_node_tool_webtest_cache "${src_ids_file}"; then
			return 0
		fi
	fi
	wt_prepare_node_cache >/dev/null 2>&1 || return 1
	wt_ensure_node_direct_dns_ready >/dev/null 2>&1 || true
	wt_build_nodes_index || return 1
	wt_filter_supported_ids_file "${src_ids_file}" "${ids_file}" || return 1
	[ -s "${ids_file}" ] || return 0
	if wt_webtest_cache_is_globally_fresh "${ids_file}"; then
		rm -f "${ids_file}" >/dev/null 2>&1
		return 0
	fi
	if wt_try_node_tool_webtest_cache "${ids_file}"; then
		rm -f "${ids_file}" >/dev/null 2>&1
		return 0
	fi
	wt_webtest_cache_prepare_dirs || return 1
	wt_webtest_cache_lock_acquire || return 1
	if wt_webtest_cache_settings_match; then
		wt_collect_missing_webtest_cache_ids "${ids_file}" "${build_ids_file}" || ret=1
	else
		cp -f "${ids_file}" "${build_ids_file}" || ret=1
	fi
	if [ "${ret}" = "0" ] && [ -s "${build_ids_file}" ]; then
		wt_init_reserved_ports
		wt_reset_active_node_env
		if [ "${ret}" = "0" ]; then
			while IFS= read -r node_id
			do
				[ -n "${node_id}" ] || continue
				wt_webtest_cache_build_node "${node_id}" >/dev/null 2>&1 || {
					fss_clear_webtest_cache_node "${node_id}" >/dev/null 2>&1
					ret=1
					break
				}
			done < "${build_ids_file}"
		fi
	fi
	rm -f "${WT_CACHE_START_PORT_MAP_FILE}" "${build_ids_file}" "${ids_file}" >/dev/null 2>&1
	WT_CACHE_START_PORT_MAP_FILE=""
	wt_webtest_cache_lock_release
	[ "${ret}" = "0" ] || wt_cache_state_failed "webtest_rebuild" "${src_ids_file}" "节点配置缓存重建失败。"
	return "${ret}"
}

wt_ensure_webtest_cache_ready() {
	local ids_file="${TMP2}/xray_like_nodes.all"
	local ret=0

	if [ "$(fss_detect_storage_schema)" = "2" ]; then
		if wt_try_node_tool_webtest_cache_all; then
			return 0
		fi
	fi
	wt_build_nodes_index || return 1
	wt_collect_xray_like_ids_file "${ids_file}" || return 1
	if wt_webtest_cache_is_globally_fresh "${ids_file}"; then
		return 0
	fi
	if wt_try_node_tool_webtest_cache "${ids_file}"; then
		return 0
	fi
	wt_webtest_cache_lock_acquire || return 1
	if wt_webtest_cache_is_globally_fresh "${ids_file}"; then
		wt_webtest_cache_lock_release
		return 0
	fi
	wt_rebuild_webtest_cache_from_ids "${ids_file}"
	ret=$?
	wt_webtest_cache_lock_release
	[ "${ret}" = "0" ] || wt_cache_state_failed "webtest_rebuild" "${ids_file}" "节点配置缓存重建失败。"
	return "${ret}"
}

wt_build_group_inbounds_json() {
	local items_file="$1"
	local out_file="$2"

	[ -s "${items_file}" ] || return 1
	{
		echo '{'
		echo '  "log": {"access": "none", "loglevel": "error"},'
		echo '  "inbounds": ['
		sed '$!s/$/,/' "${items_file}"
		echo '  ]'
		echo '}'
	} > "${out_file}"
}

wt_build_group_routing_json() {
	local items_file="$1"
	local out_file="$2"

	[ -s "${items_file}" ] || return 1
	{
		echo '{'
		echo '  "routing": {'
		echo '    "rules": ['
		sed '$!s/$/,/' "${items_file}"
		echo '    ]'
		echo '  }'
		echo '}'
	} > "${out_file}"
}

wt_mark_failed_result() {
	local node_id="$1"

	[ -n "${node_id}" ] || return 0
	echo -en "${node_id}>failed\n" >>${TMP2}/results/${node_id}.txt
	wt_append_webtest_file "${TMP2}/results/${node_id}.txt"
}

wt_mark_failed_from_nodes_file() {
	local file_path="$1"
	local node_id=""

	[ -f "${file_path}" ] || return 0
	while read -r node_id
	do
		[ -n "${node_id}" ] || continue
		wt_mark_failed_result "${node_id}"
	done < "${file_path}"
}

wt_cleanup_xray_group_runtime() {
	local xray_pid="$1"

	[ -n "${xray_pid}" ] && kill "${xray_pid}" >/dev/null 2>&1
	killall wt-xray >/dev/null 2>&1
	killall wt-obfs >/dev/null 2>&1
	rm -rf ${TMP2}/wt-xray
	rm -rf ${TMP2}/wt-obfs
}

wt_single_node_cache_is_fresh() {
	local node_id="$1"
	local cache_out=""
	local meta_file=""
	local meta_type=""
	local meta_rev=""
	local meta_linux_ver=""
	local meta_tfo=""
	local meta_has_start=""
	local relay_id=""
	local relay_rev=""
	local landing_id=""
	local landing_rev=""
	local cur_type=""
	local cur_rev=""
	local k=""
	local v=""

	[ -n "${node_id}" ] || return 1
	wt_webtest_cache_settings_match || return 1
	cache_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
	meta_file="${FSS_WEBTEST_CACHE_META_DIR}/${node_id}.meta"
	[ -s "${cache_out}" ] && [ -f "${meta_file}" ] || return 1

	while IFS='=' read -r k v; do
		case "${k}" in
		node_type) meta_type="${v}" ;;
		node_rev) meta_rev="${v}" ;;
		linux_ver) meta_linux_ver="${v}" ;;
		ss_basic_tfo) meta_tfo="${v}" ;;
		has_start) meta_has_start="${v}" ;;
		chain_relay_id) relay_id="${v}" ;;
		chain_relay_rev) relay_rev="${v}" ;;
		chain_landing_id) landing_id="${v}" ;;
		chain_landing_rev) landing_rev="${v}" ;;
		esac
	done < "${meta_file}"

	[ -n "${meta_type}" ] || return 1
	[ "${meta_linux_ver}" = "${LINUX_VER}" ] || return 1
	[ "${meta_tfo}" = "${ss_basic_tfo}" ] || return 1
	[ -n "${meta_rev}" ] || meta_rev="0"

	cur_type="$(fss_get_node_field_plain "${node_id}" "type" 2>/dev/null)"
	[ -n "${cur_type}" ] && [ "${cur_type}" = "${meta_type}" ] || return 1
	cur_rev="$(wt_node_current_rev_get "${node_id}")"
	[ "${cur_rev}" = "${meta_rev}" ] || return 1

	if [ "${meta_has_start}" = "1" ]; then
		[ -s "${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_start.sh" ] || return 1
	fi

	if [ "${meta_type}" = "10" ]; then
		[ -n "${relay_id}" ] && [ -n "${landing_id}" ] || return 1
		[ -s "${FSS_WEBTEST_CACHE_NODE_DIR}/${relay_id}_outbounds.json" ] || return 1
		[ -f "${FSS_WEBTEST_CACHE_META_DIR}/${relay_id}.meta" ] || return 1
		if grep -qx 'has_start=1' "${FSS_WEBTEST_CACHE_META_DIR}/${relay_id}.meta" 2>/dev/null; then
			[ -s "${FSS_WEBTEST_CACHE_NODE_DIR}/${relay_id}_start.sh" ] || return 1
		fi
		[ -n "$(fss_get_node_field_plain "${relay_id}" "type" 2>/dev/null)" ] || return 1
		[ -n "$(fss_get_node_field_plain "${landing_id}" "type" 2>/dev/null)" ] || return 1
		[ -n "${relay_rev}" ] || relay_rev="0"
		[ -n "${landing_rev}" ] || landing_rev="0"
		[ "$(wt_node_current_rev_get "${relay_id}")" = "${relay_rev}" ] || return 1
		[ "$(wt_node_current_rev_get "${landing_id}")" = "${landing_rev}" ] || return 1
	fi
	return 0
}

wt_prepare_xray_group_runtime() {
	local file_path="$1"
	local mark="$2"
	local json_dir="${TMP2}/json_${mark}"
	local logs_dir="${TMP2}/logs_${mark}"
	local materialized_file="${json_dir}/materialized.txt"
	local outbound_list="${json_dir}/01_outbounds.list"
	local valid_nodes_file="${json_dir}/valid_nodes.txt"
	local valid_pairs_file="${json_dir}/valid_pairs.txt"
	local valid_count=0
	local cache_xray_count=""
	local single_fast_hit=0
	local single_lines=""
	local single_id=""

	mkdir -p "${json_dir}" "${logs_dir}"
	rm -rf "${json_dir}"/* "${logs_dir}"/*
	rm -f "${materialized_file}" "${outbound_list}" "${valid_nodes_file}" "${valid_pairs_file}"

	if [ "${WT_SINGLE}" = "1" ] && [ -f "${file_path}" ]; then
		single_lines="$(wc -l < "${file_path}" | tr -d ' ')"
		if [ "${single_lines}" = "1" ]; then
			single_id="$(sed -n '1p' "${file_path}" | awk -F '|' '{print $1}' | tr -d ' \t\r')"
			if [ -n "${single_id}" ] && wt_single_node_cache_is_fresh "${single_id}"; then
				single_fast_hit=1
			fi
		fi
	fi
	if [ "${single_fast_hit}" != "1" ] && ! wt_ensure_webtest_cache_ready; then
		wt_mark_failed_from_nodes_file "${file_path}"
		return 1
	fi
	if ! wt_materialize_cached_nodes "${file_path}" "${materialized_file}"; then
		return 1
	fi
	[ -f "${materialized_file}" ] && valid_count=$(wc -l < "${materialized_file}" | tr -d ' ')
	[ -n "${valid_count}" ] || valid_count=0
	[ "${valid_count}" -gt 0 ] || return 1

	if ! wt_allocate_ports_and_lists "${materialized_file}" "${json_dir}"; then
		cat "${materialized_file}" | awk -F '|' '{print $1}' | while read -r node_id
		do
			[ -n "${node_id}" ] || continue
			wt_mark_failed_result "${node_id}"
		done
		return 1
	fi

	[ -f "${valid_nodes_file}" ] && valid_count=$(wc -l < "${valid_nodes_file}" | tr -d ' ')
	[ -n "${valid_count}" ] || valid_count=0
	[ "${valid_count}" -gt 0 ] || return 1

	wt_prepare_runtime_helpers "${valid_nodes_file}"
	wt_build_group_inbounds_json "${json_dir}/00_inbounds.items" "${json_dir}/00_inbounds.json"
	cache_xray_count=$(wt_webtest_cache_global_meta_get "xray_count")
	if [ ! -s "${TMP2}/chain_helpers/map.txt" ] && [ -s "${FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE}" ] && [ -n "${cache_xray_count}" ] && [ "${valid_count}" = "${cache_xray_count}" ]; then
		cp -f "${FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE}" "${json_dir}/01_outbounds.json"
	else
		wt_build_group_outbounds_json "${outbound_list}" "${json_dir}/01_outbounds.json"
	fi
	wt_build_group_routing_json "${json_dir}/02_routing.items" "${json_dir}/02_routing.json"
	if [ ! -s "${json_dir}/00_inbounds.json" -o ! -s "${json_dir}/01_outbounds.json" -o ! -s "${json_dir}/02_routing.json" ];then
		wt_mark_failed_from_nodes_file "${valid_nodes_file}"
		return 1
	fi
	if grep -Eq '"uot"|"uotVersion"|"udpHop"|"udphop"' "${json_dir}/01_outbounds.json" 2>/dev/null; then
		if ! fss_xray_update_runtime_config "${json_dir}/01_outbounds.json"; then
			wt_mark_failed_from_nodes_file "${valid_nodes_file}"
			return 1
		fi
	fi

	printf '%s|%s|%s|%s\n' "${json_dir}" "${logs_dir}" "${valid_nodes_file}" "${valid_pairs_file}"
	return 0
}

wt_open_fifo_pool() {
	local slots="$1"
	local fifo_path="$2"
	local i=0

	[ -n "${slots}" ] || slots=1
	[ "${slots}" -gt 0 ] 2>/dev/null || slots=1
	[ -e "${fifo_path}" ] || mknod "${fifo_path}" p
	exec 3<>"${fifo_path}"
	rm -f "${fifo_path}"
	while [ ${i} -lt "${slots}" ]; do
		echo >&3
		i=$((i + 1))
	done
}

wt_close_fifo_pool() {
	exec 3<&-
	exec 3>&-
}

wt_prepare_webtest_preview() {
	local preview_ids_file="${TMP2}/xray_like_nodes.preview"

	WT_PREVIEW_READY=0
	detect_perf
	wt_prepare_group_order || return 1
	if [ -f "${TMP2}/nodes_index.txt" ]; then
		wt_collect_xray_like_ids_file "${preview_ids_file}" >/dev/null 2>&1 || true
	fi
	if [ -s "${preview_ids_file}" ] && ! wt_webtest_cache_is_globally_fresh "${preview_ids_file}"; then
		wt_http_response "ok5, webtest cache rebuilding..."
	else
		wt_http_response "ok4, webtest.txt generating..."
	fi
	rm -f "${preview_ids_file}" >/dev/null 2>&1
	wt_show_current_group_preview "${WT_GROUP_PREVIEW_FILE}" "${WT_GROUP_CURRENT_TAG}"
	WT_PREVIEW_READY=1
}

detect_perf(){
	[ "${WT_PERF_READY}" = "1" ] && return 0
	wt_collect_perf_facts
	WT_PERF_PROFILE=$(wt_select_perf_profile)
	wt_apply_perf_profile "${WT_PERF_PROFILE}"
	WT_PERF_READY="1"
}

ensure_latency_batch(){
	if [ "${ss_basic_latency_batch}" != "1" ]; then
		dbus set ss_basic_latency_batch="1"
		ss_basic_latency_batch="1"
	fi
}

update_webtest_file(){
	local snapshot_file="${TMP2}/webtest.snapshot"

	rm -f "${snapshot_file}"
	if [ "${WT_SINGLE}" != "1" ];then
		return 0
	fi
	if [ "${WT_SINGLE}" == "1" ];then
		find ${TMP2}/results/ -name "*.txt" | sort -t "/" -nk5 | xargs cat > "${snapshot_file}"
		cat "${snapshot_file}" >> "${WT_WEBTEST_FILE}"
	else
		find ${TMP2}/results/ -name "*.txt" | sort -t "/" -nk5 | xargs cat > "${snapshot_file}"
		wt_write_webtest_snapshot "${snapshot_file}"
	fi
	rm -f "${snapshot_file}"
}

get_webtest_usable_count(){
	local webtest_file="$1"
	[ -f "${webtest_file}" ] || {
		echo 0
		return 0
	}
	awk -F '>' '
		$1 != "stop" && ($2 == "failed" || $2 == "timeout" || $2 == "ns" || $2 == "skip" || $2 == "config_err" || $2 == "broken_relay" || $2 == "broken_landing" || $2 == "broken_both" || $2 == "broken_chain" || $2 == "stopped" || $2 == "canceled" || $2 ~ /^[0-9]+$/) {count++}
		END {print count + 0}
	' "${webtest_file}" 2>/dev/null
}

# ----------------------------------------------------------------------
# webtest
# 0: ss: ss, ss + simpple obfs, ss + v2ray plugin
# 1: ssr
# 3: v2ray
# 4: xray
# 5: trojan
# 6: naive

# 1. 先分类，ss分4类（ss, ss+simple, ss+v2ray, ss2022），ssr一类，v2ray + xray + trojan一类，naive一类，总共7类
# 2. 按照类别分别进行测试，而不是按照节点顺序测试，这样可以避免v2ray，xray等线程过多导致路由器资源耗尽，每个类的线程数不一样
# 3. 每个类别的测试，不同机型给到不同的线程数量，比如RT-AX56U_V2这种小内存机器，给一个线程即可
# 4. ss测试需要判断加密方式是否为2022AEAD，如果是，则需要判断是否存在sslocal，（不存在则返回不支持）
# 4. ss测试需要判断是否启用了插件，如果是v2ray-plugin插件，则测试线程应该降低，fancyss_lite不测试（返回不支持）
# 5. v2ray的配置文件（一般为vmess）由xray进行测试，因为fancyss_lite不带v2ray二进制
# 6. 二进制启动目标为开socks5端口，然后用curl通过该端口进行落地延迟测试
# 7. ss ssr这类以开多个二进制来增加线程，xray测试则使用一个线程 + 开多个socks5端口的配置文件来进行测试
# 8. 运行测试的时候，需要将各个二进制改名后运行，以免ssconfig.sh的启停将某个测试进程杀掉

webtest_web(){
	ensure_latency_batch
	if ! latency_feature_enabled; then
		wt_http_response "ok0, webtest disabled!"
		return 0
	fi
	set_default "ss_basic_lt_web_time" "30"
	# 1. 如果批量测速正在运行，告诉 web 直接挂载实时结果
	if [ -f "/tmp/webtest.lock" ];then
		if wt_cache_state_is_building; then
			wt_http_response "ok5, webtest cache rebuilding..."
		else
			wt_http_response "ok1, lock exist, webtest is running..."
		fi
		return 0
	fi
	# 1b. 如果单节点测速正在运行，不并发启动全量批量测速
	if wt_single_test_is_running; then
		wt_http_response "ok2, single webtest is running!"
		return 0
	fi

	# 2. 如果自动刷新关闭或已使用定时测速，绝不在页面刷新时主动发起批量测速
	if [ "${ss_basic_lt_cru_opts}" = "1" ] || [ "${ss_basic_lt_web_time}" = "0" ];then
		if [ ! -s "${WT_WEBTEST_FILE}" ]; then
			local disabled_backup_usable=$(get_webtest_usable_count "${WT_WEBTEST_BACKUP}")
			if [ "${disabled_backup_usable}" -gt "0" ];then
				cp -f "${WT_WEBTEST_BACKUP}" "${WT_WEBTEST_FILE}" >/dev/null 2>&1
			fi
		fi
		wt_http_response "ok2, webtest auto refresh disabled!"
		return 0
	fi

	# 3. 如果结果文件为空但备份可用，先从备份恢复
	if [ ! -s "${WT_WEBTEST_FILE}" ];then
		local backup_usable=$(get_webtest_usable_count "${WT_WEBTEST_BACKUP}")
		if [ "${backup_usable}" -gt "0" ];then
			cp -f "${WT_WEBTEST_BACKUP}" "${WT_WEBTEST_FILE}" >/dev/null 2>&1
		fi
	fi

	# 4. 优先按持久化批量测速完成时间戳（兜底结果文件 mtime）判断是否超过自动刷新间隔
	local TS_NOW=$(/bin/date +%s)
	local TS_LST="$(dbus get ss_basic_webtest_ts_epoch 2>/dev/null)"
	case "${TS_LST}" in
	''|*[!0-9]*) TS_LST="" ;;
	esac
	if [ -z "${TS_LST}" ] && [ -s "${WT_WEBTEST_FILE}" ]; then
		TS_LST=$(/bin/date -r "${WT_WEBTEST_FILE}" "+%s" 2>/dev/null)
	fi
	if [ -s "${WT_WEBTEST_FILE}" ] && [ -n "${TS_LST}" ]; then
		local TS_DUR=$((TS_NOW - TS_LST))
		local web_refresh_secs=$((ss_basic_lt_web_time * 60))
		if [ "${TS_DUR}" -lt "${web_refresh_secs}" ];then
			wt_http_response "ok2, webtest result in ${ss_basic_lt_web_time}min, do not refresh!"
			return 0
		fi
	fi

	# 5. 结果缺失或已过期，在锁内重新检查并发请求。
	wt_start_foreground_batch
}

wt_start_foreground_batch() {
	if ! wt_lock_idle_test; then
		if [ -f /tmp/webtest.lock ]; then
			wt_http_response "ok1, lock exist, webtest is running..."
		else
			wt_http_response "ok2, single webtest is running!"
		fi
		return 0
	fi
	if ! echo "$$" > "${WT_WEBTEST_PID_FILE}" || ! touch /tmp/webtest.lock; then
		rm -f "${WT_WEBTEST_PID_FILE}"
		wt_single_mutex_release
		return 1
	fi
	wt_single_mutex_release
	wt_runtime_cleanup
	start_webtest
}

start_webtest(){
	if ! latency_feature_enabled; then
		rm -f /tmp/webtest.lock "${WT_WEBTEST_PID_FILE}" >/dev/null 2>&1
		return 0
	fi
	rm -f "${WT_WEBTEST_STOP_FLAG}"
	WT_BATCH_ACTIVE=1
	WT_BATCH_FINALIZED=0
	WT_BATCH_ABORT_REASON=""
	trap 'wt_batch_signal_handler' HUP INT TERM
	trap 'wt_batch_exit_guard' EXIT
	WT_SINGLE=0
	WT_PREVIEW_READY=0
	WT_GROUP_ORDER_PREPARED=0
	WT_GROUP_CURRENT_TAG=""
	WT_GROUP_CURRENT_FILE=""
	WT_GROUP_PREVIEW_FILE=""
	if [ "${WT_PARTIAL_BATCH}" != "1" ]; then
		wt_reset_webtest_output
	fi
	
	# 1. prepare
	mkdir -p ${TMP2}
	rm -rf ${TMP2}/*
	mkdir -p ${TMP2}/conf
	mkdir -p ${TMP2}/pids
	mkdir -p ${TMP2}/results
	if [ "${WT_PARTIAL_BATCH}" = "1" ]; then
		if ! wt_expand_node_spec_to_file "${WT_GROUP_TARGET_SPEC}" "${TMP2}/partial_target_ids.txt"; then
			wt_finish_batch_run
			trap - HUP INT TERM EXIT
			return 0
		fi
		wt_build_partial_preserve_file "${TMP2}/partial_target_ids.txt" "${TMP2}/webtest.partial.preserve"
	fi
	wt_init_reserved_ports
	wt_prepare_node_cache >/dev/null 2>&1
	wt_ensure_node_direct_dns_ready >/dev/null 2>&1

	# 2. 分类
	sort_nodes
	if [ "${WT_PARTIAL_BATCH}" = "1" ]; then
		wt_filter_groups_by_target_ids "${TMP2}/partial_target_ids.txt"
	fi
	wt_init_batch_state_file
	wt_prepare_webtest_preview

	# 3. 批量测速前，确保批量测速策略参数已经就绪
	ensure_latency_batch

	# 4. 测试
	test_nodes

	# 5. remove lock
	wt_finish_batch_run
	trap - HUP INT TERM EXIT
}

sort_nodes(){
	if [ "$(fss_detect_storage_schema)" = "2" ]; then
		rm -f "${TMP2}"/wt_*.txt "${TMP2}/nodes_file_name.txt" >/dev/null 2>&1
		if wt_try_node_tool_webtest_groups; then
			wt_build_nodes_index || return 1
			wt_prune_xray_group_non_xray_like
			wt_exclude_pure_socks_from_groups
			wt_exclude_broken_chains_from_groups
			wt_exclude_cfg_err_nodes_from_groups
			wt_exclude_static_retired_from_groups
			return 0
		fi
	fi
	wt_build_nodes_index || return 1
	rm -f "${TMP2}"/wt_*.txt "${TMP2}/nodes_file_name.txt" >/dev/null 2>&1
	awk -F '|' -v tmp2="${TMP2}" '
		function resolve_tag(node_type, ss_obfs, ss_method,    obfs_enable, is_2022) {
			if (node_type != "00") {
				return node_type
			}
			obfs_enable = (ss_obfs != "" && ss_obfs != "0") ? 1 : 0
			is_2022 = (ss_method ~ /2022-blake/) ? 1 : 0
			if (is_2022 == 1) {
				return obfs_enable ? "00_05" : "00_04"
			}
			return obfs_enable ? "00_02" : "00_01"
		}
		function is_xray_like(tag) {
			return (tag == "00_01" || tag == "00_02" || tag == "00_04" || tag == "00_05" || tag == "03" || tag == "04" || tag == "05" || tag == "08" || tag == "10")
		}
		$1 != "" && $2 != "" {
			tag = ($5 == "retired" ? "retired" : resolve_tag($2, $3, $4))
			if (!(tag in group_path)) {
				group_path[tag] = sprintf("%s/wt_%d_%s.txt", tmp2, ++group_count, tag)
				group_order[group_count] = tag
			}
			print $1 >> (tmp2 "/wt_display_order.txt")
			print $1 >> group_path[tag]
			if (is_xray_like(tag)) {
				print $1 >> (tmp2 "/wt_xray_group.txt")
			}
		}
		END {
			for (i = 1; i <= group_count; i++) {
				print group_path[group_order[i]] >> (tmp2 "/nodes_file_name.txt")
			}
		}
	' "${TMP2}/nodes_index.txt"
	wt_exclude_pure_socks_from_groups
	wt_exclude_broken_chains_from_groups
	wt_exclude_cfg_err_nodes_from_groups
	wt_exclude_static_retired_from_groups
}

test_nodes(){
	# define
	LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')
	detect_perf

	local XRAY_GROUP_FILE="${TMP2}/wt_xray_group.txt"
	local XRAY_GROUP_NAME="wt_xray_group.txt"
	local ANYTLS_GROUP_FILE=""
	local FIRST_EFFECTIVE_FILE=""
	local FIRST_EFFECTIVE_NAME=""
	local FIRST_EFFECTIVE_TYPE=""
	local PREVIEW_FILE=""
	local PREVIEW_TYPE=""

	if [ ! -s "${TMP2}/nodes_file_name.txt" ]; then
		if [ -s "${TMP2}/wt_skip_socks.txt" ]; then
			wt_set_batch_state_from_file "${TMP2}/wt_skip_socks.txt" "skip" ""
		fi
		if [ -s "${TMP2}/wt_skip_chains.txt" ]; then
			local _cid="" _cst=""
			while IFS="$(printf '\t')" read -r _cid _cst
			do
				[ -n "${_cid}" ] && [ -n "${_cst}" ] && wt_set_batch_state "${_cid}" "${_cst}"
			done < "${TMP2}/wt_skip_chains.txt"
		fi
		if [ -s "${TMP2}/wt_skip_cfg_err.txt" ]; then
			local _eid="" _est=""
			while IFS="$(printf '\t')" read -r _eid _est
			do
				[ -n "${_eid}" ] && [ -n "${_est}" ] && wt_set_batch_state "${_eid}" "${_est}"
			done < "${TMP2}/wt_skip_cfg_err.txt"
		fi
		return 0
	fi
	if [ "${WT_GROUP_ORDER_PREPARED}" != "1" ]; then
		wt_prepare_group_order || return 1
	fi

	ANYTLS_GROUP_FILE=$(grep -E '_09\.txt$' ${TMP2}/nodes_file_name.txt 2>/dev/null | head -n 1)

	if [ "${WT_PREVIEW_READY}" != "1" ];then
		if [ ! -f "${TMP2}/webtest.partial.preserve" ]; then
			wt_reset_webtest_output
		fi
		wt_http_response "ok4, webtest.txt generating..."
		FIRST_EFFECTIVE_FILE=$(sed -n '1p' ${TMP2}/nodes_file_name.txt)
		FIRST_EFFECTIVE_NAME=${FIRST_EFFECTIVE_FILE##*/}
		FIRST_EFFECTIVE_TYPE=${FIRST_EFFECTIVE_NAME#wt_*_}
		FIRST_EFFECTIVE_TYPE=${FIRST_EFFECTIVE_TYPE%%.*}
		if { wt_group_type_is_xray_like "${FIRST_EFFECTIVE_TYPE}" || [ "${FIRST_EFFECTIVE_TYPE}" = "09" ]; } && [ -s "${XRAY_GROUP_FILE}" ] && [ -n "${ANYTLS_GROUP_FILE}" ] && [ -s "${ANYTLS_GROUP_FILE}" ]; then
			PREVIEW_FILE="${TMP2}/wt_unified_preview.txt"
			cat "${XRAY_GROUP_FILE}" "${ANYTLS_GROUP_FILE}" > "${PREVIEW_FILE}" 2>/dev/null
			wt_order_lines_by_display_order "${PREVIEW_FILE}" "${PREVIEW_FILE}"
			PREVIEW_TYPE="${FIRST_EFFECTIVE_TYPE}"
		elif wt_group_type_is_xray_like "${FIRST_EFFECTIVE_TYPE}" && [ -s "${XRAY_GROUP_FILE}" ];then
			PREVIEW_FILE="${XRAY_GROUP_FILE}"
			PREVIEW_TYPE="${FIRST_EFFECTIVE_TYPE}"
		else
			PREVIEW_FILE="${FIRST_EFFECTIVE_FILE}"
			PREVIEW_TYPE="${FIRST_EFFECTIVE_TYPE}"
		fi
		wt_show_current_group_preview "${PREVIEW_FILE}" "${PREVIEW_TYPE}"
	fi
	
	if [ -s "${TMP2}/wt_skip_socks.txt" ]; then
		wt_set_batch_state_from_file "${TMP2}/wt_skip_socks.txt" "skip" ""
	fi
	if [ -s "${TMP2}/wt_skip_chains.txt" ]; then
		local _cid="" _cst=""
		while IFS="$(printf '\t')" read -r _cid _cst
		do
			[ -n "${_cid}" ] && [ -n "${_cst}" ] && wt_set_batch_state "${_cid}" "${_cst}"
		done < "${TMP2}/wt_skip_chains.txt"
	fi
	if [ -s "${TMP2}/wt_skip_cfg_err.txt" ]; then
		local _eid="" _est=""
		while IFS="$(printf '\t')" read -r _eid _est
		do
			[ -n "${_eid}" ] && [ -n "${_est}" ] && wt_set_batch_state "${_eid}" "${_est}"
		done < "${TMP2}/wt_skip_cfg_err.txt"
	fi

	local unified_xg_at_done=0
	cat ${TMP2}/nodes_file_name.txt | while read test_file
	do
		local file_name=${test_file##*/}
		local node_type=${file_name#wt_*_}
		local node_type=${node_type%%.*}

		case $node_type in
		retired) wt_set_batch_state_from_file "$test_file" "config_err" "" ;;
		00_01|00_02|00_04|00_05|03|04|05|08|09|10)
			if [ "${unified_xg_at_done}" != "1" ]; then
				test_unified_xray_anytls_group "${XRAY_GROUP_FILE}" "${ANYTLS_GROUP_FILE}" "${node_type}"
				unified_xg_at_done=1
			fi
			;;
		01)
			test_07_sr $file_name $node_type
			;;
		06)
			test_11_nv $file_name $node_type
			;;
		07)
			test_12_tc $file_name $node_type
			;;
		esac
	done
	
	# we shold remove test tmp file
}

wt_mark_cfg_err_result() {
	local node_id="$1"
	[ -n "${node_id}" ] || return 0
	if [ "${WT_SINGLE}" = "1" ]; then
		printf '%s>config_err\n' "${node_id}" > "${TMP2}/results/${node_id}.txt"
		wt_append_webtest_line "${node_id}>config_err"
	else
		wt_set_batch_state "${node_id}" "config_err"
	fi
}

wt_extract_xray_cfg_err_reason() {
	local log_file="$1"
	local raw=""
	[ -f "${log_file}" ] || return 1
	raw=$(grep -m1 "Failed to start:" "${log_file}" 2>/dev/null || true)
	[ -n "${raw}" ] || return 1
	# Extract the innermost cause after the last " > " separator (most specific Xray message).
	printf '%s\n' "${raw}" | awk '{
		s = $0
		sub(/^.*Failed to start:[ \t]*/, "", s)
		n = split(s, parts, " > ")
		msg = parts[n]
		sub(/^infra\/conf:[ \t]*/, "", msg)
		sub(/^app\/proxyman\/outbound:[ \t]*/, "", msg)
		gsub(/\[\/tmp\/[^]]*\]/, "", msg)
		gsub(/[ \t]+/, " ", msg)
		sub(/^ /, "", msg); sub(/ $/, "", msg)
		if (msg == "") msg = s
		print substr(msg, 1, 160)
	}'
}

wt_verify_single_node_xray_config() {
	local node_id="$1"
	local out_reason_file="$2"
	local list_f="${TMP2}/wt_verify_${node_id}_$$.list"
	local test_json="${TMP2}/wt_verify_${node_id}_$$.json"
	local test_log="${TMP2}/wt_verify_${node_id}_$$.log"
	local src_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
	local rc=0 reason=""

	[ -n "${node_id}" ] && [ -s "${src_out}" ] || return 1
	printf '%s\n' "${src_out}" > "${list_f}"
	if ! wt_build_group_outbounds_json "${list_f}" "${test_json}"; then
		rm -f "${list_f}" "${test_json}" "${test_log}"
		return 1
	fi
	if grep -Eq '"uot"|"uotVersion"|"udpHop"|"udphop"' "${test_json}" 2>/dev/null; then
		fss_xray_update_runtime_config "${test_json}" >/dev/null 2>&1 || true
	fi
	wt_run_xray /koolshare/bin/xray run -test -c "${test_json}" >"${test_log}" 2>&1
	rc=$?
	if [ "${rc}" = "23" ] && grep -q "Failed to start:" "${test_log}" 2>/dev/null; then
		reason="$(wt_extract_xray_cfg_err_reason "${test_log}" 2>/dev/null || true)"
		[ -n "${reason}" ] || reason="xray config rejected (rc=23)"
		[ -n "${out_reason_file}" ] && printf '%s\n' "${reason}" > "${out_reason_file}"
		rm -f "${list_f}" "${test_json}" "${test_log}"
		return 0
	fi
	rm -f "${list_f}" "${test_json}" "${test_log}"
	return 1
}

wt_test_subset_xray_config() {
	local sub_nodes_file="$1"
	local list_f="${TMP2}/wt_bisect_$$.list"
	local test_json="${TMP2}/wt_bisect_$$.json"
	local test_log="${TMP2}/wt_bisect_$$.log"
	local rc=0

	awk -v nd="${FSS_WEBTEST_CACHE_NODE_DIR}" '$1 != "" { print nd "/" $1 "_outbounds.json" }' "${sub_nodes_file}" > "${list_f}"
	[ -s "${list_f}" ] || { rm -f "${list_f}"; return 0; }
	if ! wt_build_group_outbounds_json "${list_f}" "${test_json}"; then
		rm -f "${list_f}" "${test_json}"
		return 23
	fi
	if grep -Eq '"uot"|"uotVersion"|"udpHop"|"udphop"' "${test_json}" 2>/dev/null; then
		fss_xray_update_runtime_config "${test_json}" >/dev/null 2>&1 || true
	fi
	wt_run_xray /koolshare/bin/xray run -test -c "${test_json}" >"${test_log}" 2>&1
	rc=$?
	rm -f "${list_f}" "${test_json}" "${test_log}"
	return "${rc}"
}

wt_isolate_xray_poison_nodes() {
	local nodes_file="$1"
	local logs_dir="$2"
	local bad_tsv="$3"
	local log_file="${logs_dir}/log.txt"
	local tag_id="" reason_f="${TMP2}/wt_reason.$$.txt" reason=""
	local bisect_dir="${TMP2}/wt_bisect.$$"
	local sp=0 cur_f="" cnt=0 mid=0 rc=0 probes=0 found=0 nid=""

	: > "${bad_tsv}"
	[ -s "${nodes_file}" ] && [ -f "${log_file}" ] || return 1
	grep -q "Failed to start:" "${log_file}" 2>/dev/null || return 1

	# Fast path O(1): Xray 26+ directly names "failed to build outbound config with tag proxy<ID>".
	tag_id=$(sed -n 's/.*failed to build outbound config with tag proxy\([0-9][0-9]*\).*/\1/p' "${log_file}" 2>/dev/null | head -n 1)
	if [ -n "${tag_id}" ] && grep -qxF "${tag_id}" "${nodes_file}" 2>/dev/null; then
		if wt_verify_single_node_xray_config "${tag_id}" "${reason_f}"; then
			reason="$(cat "${reason_f}" 2>/dev/null)"
			printf '%s\t%s\n' "${tag_id}" "${reason}" >> "${bad_tsv}"
			rm -f "${reason_f}"
			return 0
		fi
		rm -f "${reason_f}"
	fi

	# Fallback: iterative binary-search via `xray run -test` (capped to avoid pathological slowdown).
	rm -rf "${bisect_dir}" && mkdir -p "${bisect_dir}"
	cp -f "${nodes_file}" "${bisect_dir}/s_1"
	sp=1
	while [ "${sp}" -gt 0 ] && [ "${probes}" -lt 24 ] && [ "${found}" -lt 12 ]; do
		cur_f="${bisect_dir}/s_${sp}"
		sp=$((sp - 1))
		cnt=$(wc -l < "${cur_f}" | tr -d ' ')
		[ "${cnt}" -gt 0 ] 2>/dev/null || { rm -f "${cur_f}"; continue; }
		if [ "${cnt}" -eq 1 ]; then
			nid=$(head -n 1 "${cur_f}" | tr -d ' \t\r')
			probes=$((probes + 1))
			if wt_verify_single_node_xray_config "${nid}" "${reason_f}"; then
				reason="$(cat "${reason_f}" 2>/dev/null)"
				printf '%s\t%s\n' "${nid}" "${reason}" >> "${bad_tsv}"
				found=$((found + 1))
			fi
			rm -f "${cur_f}" "${reason_f}"
			continue
		fi
		probes=$((probes + 1))
		wt_test_subset_xray_config "${cur_f}"
		rc=$?
		if [ "${rc}" = "0" ]; then
			rm -f "${cur_f}"
			continue
		elif [ "${rc}" != "23" ]; then
			# Non-config failure (e.g. OOM rc=137): abort isolation without false positives.
			rm -rf "${bisect_dir}" "${reason_f}"
			return 1
		fi
		mid=$((cnt / 2))
		[ "${mid}" -lt 1 ] && mid=1
		sp=$((sp + 1))
		sed -n "$((mid + 1)),\$p" "${cur_f}" > "${bisect_dir}/s_${sp}"
		sp=$((sp + 1))
		sed -n "1,${mid}p" "${cur_f}" > "${bisect_dir}/s_${sp}"
		rm -f "${cur_f}"
	done
	rm -rf "${bisect_dir}" "${reason_f}"
	[ -s "${bad_tsv}" ]
}

wt_apply_isolated_poison_nodes() {
	local work_nodes_file="$1"
	local bad_tsv="$2"
	local bad_ids="${TMP2}/wt_bad_ids.$$"
	local dep_chains="${TMP2}/wt_bad_dep_chains.$$"
	local all_drop="${TMP2}/wt_all_drop.$$"
	local next_work="${work_nodes_file}.next.$$"
	local bid="" breason="" cid=""

	[ -s "${bad_tsv}" ] || return 1
	: > "${bad_ids}"
	while IFS="$(printf '\t')" read -r bid breason
	do
		[ -n "${bid}" ] || continue
		wt_cfg_err_map_record "${bid}" "${breason}"
		wt_mark_cfg_err_result "${bid}"
		printf '%s\n' "${bid}" >> "${bad_ids}"
	done < "${bad_tsv}"
	[ -s "${bad_ids}" ] || { rm -f "${bad_ids}"; return 1; }

	# Also drop & mark any chain nodes in the current batch whose relay/landing was just isolated.
	: > "${dep_chains}"
	if [ -d "${FSS_WEBTEST_CACHE_META_DIR}" ]; then
		awk -F '=' '
			NR == FNR { bad[$1] = 1; next }
			/^chain_relay_id=/ {
				fn = FILENAME; sub(/^.*\//, "", fn); sub(/\.meta$/, "", fn)
				if ($2 in bad) print fn
			}
			/^chain_landing_id=/ {
				fn = FILENAME; sub(/^.*\//, "", fn); sub(/\.meta$/, "", fn)
				if ($2 in bad) print fn
			}
		' "${bad_ids}" "${FSS_WEBTEST_CACHE_META_DIR}"/*.meta 2>/dev/null | sort -u > "${dep_chains}" || true
	fi
	if [ -s "${dep_chains}" ]; then
		while IFS= read -r cid
		do
			[ -n "${cid}" ] || continue
			if grep -qxF "${cid}" "${work_nodes_file}" 2>/dev/null; then
				wt_mark_cfg_err_result "${cid}"
			fi
		done < "${dep_chains}"
	fi
	cat "${bad_ids}" "${dep_chains}" 2>/dev/null | sort -u > "${all_drop}"
	awk 'NR == FNR { drop[$1] = 1; next } !($1 in drop) { print }' "${all_drop}" "${work_nodes_file}" > "${next_work}" 2>/dev/null
	mv -f "${next_work}" "${work_nodes_file}"
	rm -f "${bad_ids}" "${dep_chains}" "${all_drop}"
	return 0
}

test_xray_group(){
	# test nodes by single xray instance
	local file=$1
	local mark=$2
	local file_path=""
	local webtest_tool_ready="0"
	local runtime_info=""
	local json_dir=""
	local logs_dir=""
	local valid_nodes_file=""
	local valid_pairs_file=""
	local first_port=""
	local xray_pid=""
	local work_file="${TMP2}/wt_xg_work_${mark}.$$"
	local bad_tsv="${TMP2}/wt_xg_bad_${mark}.$$"
	local attempt=0 wait_rc=0 single_ok_id=""
	[ -z "${WT_XRAY_THREADS}" ] && WT_XRAY_THREADS=1
	if wt_pick_webtest_tool >/dev/null 2>&1; then
		webtest_tool_ready="1"
	fi
	case "${file}" in
	/*)
		file_path="${file}"
		;;
	*)
		file_path="${TMP2}/${file}"
		;;
	esac
	[ ! -f "${file_path}" ] && return 0
	local count=$(cat ${file_path} | wc -l)
	[ "${count}" -lt 1 ] && return 0
	cp -f "${file_path}" "${work_file}"
	# show the first batch state to web as soon as possible
	wt_set_batch_state_from_file "${work_file}" "loading..." ""

	# prepare
	killall wt-xray >/dev/null 2>&1
	killall wt-obfs >/dev/null 2>&1
	ln -sf /koolshare/bin/xray ${TMP2}/wt-xray
	ln -sf /koolshare/bin/obfs-local ${TMP2}/wt-obfs

	while [ "${attempt}" -lt 8 ]; do
		attempt=$((attempt + 1))
		runtime_info="$(wt_prepare_xray_group_runtime "${work_file}" "${mark}")" || {
			wt_cleanup_xray_group_runtime ""
			rm -f "${work_file}" "${bad_tsv}"
			return 0
		}
		json_dir="${runtime_info%%|*}"
		runtime_info="${runtime_info#*|}"
		logs_dir="${runtime_info%%|*}"
		runtime_info="${runtime_info#*|}"
		valid_nodes_file="${runtime_info%%|*}"
		valid_pairs_file="${runtime_info##*|}"

		# now we can start xray to host multiple outbounds
		first_port=$(awk -F '|' 'NR == 1 {print $2; exit}' "${valid_pairs_file}" 2>/dev/null)
		wt_set_batch_state_from_file "${valid_nodes_file}" "booting..." ""
		wt_run_xray ${TMP2}/wt-xray run -confdir "${json_dir}/" >"${logs_dir}/log.txt" 2>&1 &
		xray_pid=$!

		# make sure xray is runing, otherwise isolate config-error nodes or output error
		# Preserve the startup budget for a large group; detect early crash immediately via watch_pid.
		wait_local_port "${first_port}" 70 100000 "${xray_pid}"
		wait_rc=$?
		if [ "${wait_rc}" = "0" ]; then
			break
		fi
		wt_cleanup_xray_group_runtime "${xray_pid}"
		xray_pid=""
		if [ "${wait_rc}" = "2" ] && wt_isolate_xray_poison_nodes "${valid_nodes_file}" "${logs_dir}" "${bad_tsv}"; then
			cp -f "${valid_nodes_file}" "${work_file}"
			wt_apply_isolated_poison_nodes "${work_file}" "${bad_tsv}"
			rm -f "${bad_tsv}"
			if [ ! -s "${work_file}" ]; then
				rm -f "${work_file}"
				return 0
			fi
			ln -sf /koolshare/bin/xray ${TMP2}/wt-xray
			ln -sf /koolshare/bin/obfs-local ${TMP2}/wt-obfs
			continue
		fi
		rm -f "${bad_tsv}" "${work_file}"
		wt_mark_failed_from_nodes_file "${valid_nodes_file}"
		return 0
	done
	rm -f "${bad_tsv}" "${work_file}"

	if [ -z "${xray_pid}" ]; then
		wt_mark_failed_from_nodes_file "${valid_nodes_file}"
		return 0
	fi
	if [ "${WT_SINGLE}" = "1" ]; then
		single_ok_id=$(head -n 1 "${valid_nodes_file}" 2>/dev/null | tr -d ' \t\r')
		[ -n "${single_ok_id}" ] && wt_cfg_err_map_clear_node "${single_ok_id}"
	fi

	if [ "${webtest_tool_ready}" = "1" ]; then
		wt_set_batch_state_from_file "${valid_nodes_file}" "queued..." ""
	fi

	if wt_try_webtest_tool_batch "${valid_pairs_file}" "${mark}"; then
		wt_cleanup_xray_group_runtime "${xray_pid}"
		return 0
	fi

	wt_mark_failed_from_nodes_file "${valid_nodes_file}"
	wt_cleanup_xray_group_runtime "${xray_pid}"
	return 0
}

test_07_sr(){
	local file=$1
	local mark=$2
	local file_path=""
	local max_threads=""
	local targets_file="${TMP2}/targets_${mark}.table"
	local hooks_dir="${TMP2}/hooks_${mark}"
	local pid_file=""
	local start_script=""
	local stop_script=""
	local socks5_port=""
	local json_file=""
	local valid_nodes_file="${TMP2}/targets_${mark}.nodes"
	local _server_ip=""

	case "${file}" in
	/*)
		file_path="${file}"
		;;
	*)
		file_path="${TMP2}/${file}"
		;;
	esac
	[ -f "${file_path}" ] || return 0
	wt_prepare_node_env_cache >/dev/null 2>&1 || true
	max_threads="${WT_SSR_THREADS}"
	[ -n "${max_threads}" ] || max_threads=1
	wt_set_batch_state_from_file "${file_path}" "loading..." ""
	
	# alisa binary
	killall wt-rss-local >/dev/null 2>&1
	ln -sf /koolshare/bin/rss-local ${TMP2}/wt-rss-local
	mkdir -p ${TMP2}/conf_${mark}
	rm -rf ${TMP2}/conf_${mark}/*
	wt_prepare_protocol_targets_workspace "${targets_file}" "${valid_nodes_file}" "${hooks_dir}" || return 1
	while read -r nu
	do
		[ -n "${nu}" ] || continue
		_server_ip=$(wt_node_get server ${nu})
		socks5_port=$(wt_get_reserved_port)
		[ -n "${socks5_port}" ] || {
			echo -en "${nu}>failed\n" >>${TMP2}/results/${nu}.txt
			wt_append_webtest_file "${TMP2}/results/${nu}.txt"
			continue
		}
		json_file="${TMP2}/conf_${mark}/${nu}.json"
		cat >"${json_file}" <<-EOF
			{
			    "server":"${_server_ip}",
			    "server_port":$(wt_node_get port ${nu}),
			    "local_address":"0.0.0.0",
			    "local_port":${socks5_port},
			    "password":"$(wt_node_get password ${nu} | base64_decode)",
			    "timeout":600,
			    "protocol":"$(wt_node_get rss_protocol ${nu})",
			    "protocol_param":"$(wt_node_get rss_protocol_param ${nu})",
			    "obfs":"$(wt_node_get rss_obfs ${nu})",
			    "obfs_param":"$(wt_node_get rss_obfs_param ${nu})",
			    "method":"$(wt_node_get method ${nu})"
			}
		EOF
		pid_file="${TMP2}/pids/rss_${nu}.pid"
		start_script="${hooks_dir}/${nu}.start.sh"
		stop_script="${hooks_dir}/${nu}.stop.sh"
		wt_write_pid_hook_scripts "${start_script}" "${stop_script}" "${pid_file}" "\"${TMP2}/wt-rss-local\" -c \"${json_file}\"" || continue
		wt_append_protocol_target_row "${targets_file}" "${valid_nodes_file}" "${nu}" "${socks5_port}" "${start_script}" "${stop_script}" "${socks5_port}" "5000" || continue
	done < "${file_path}"
	[ -s "${targets_file}" ] || return 0
	wt_set_batch_state_from_file "${valid_nodes_file}" "booting..." ""
	if wt_try_webtest_tool_targets_batch "${targets_file}" "${mark}" "${max_threads}"; then
		killall wt-rss-local >/dev/null 2>&1
		rm -rf "${hooks_dir}" ${TMP2}/wt-rss-local
		return 0
	fi

	wt_mark_failed_from_nodes_file "${valid_nodes_file}"
	killall wt-rss-local >/dev/null 2>&1
	rm -rf "${hooks_dir}" ${TMP2}/wt-rss-local
}

test_11_nv(){
	local file=$1
	local file_path=""
	local max_threads=""
	local targets_file="${TMP2}/targets_nv.table"
	local hooks_dir="${TMP2}/hooks_nv"
	local pid_file=""
	local start_script=""
	local stop_script=""
	local socks5_port=""
	local config_file=""
	local valid_nodes_file="${TMP2}/targets_nv.nodes"

	case "${file}" in
	/*)
		file_path="${file}"
		;;
	*)
		file_path="${TMP2}/${file}"
		;;
	esac
	[ -f "${file_path}" ] || return 0
	wt_prepare_node_env_cache >/dev/null 2>&1 || true
	max_threads="${WT_NAIVE_THREADS}"
	[ -n "${max_threads}" ] || max_threads=1
	wt_set_batch_state_from_file "${file_path}" "loading..." ""

	# alisa binary
	ln -sf /koolshare/bin/naive ${TMP2}/wt-naive
	killall wt-naive >/dev/null 2>&1
	(umask 077; wt_prepare_protocol_targets_workspace "${targets_file}" "${valid_nodes_file}" "${hooks_dir}") || return 1

	while read -r nu
	do
		[ -n "${nu}" ] || continue
		socks5_port=$(wt_get_reserved_port)
		[ -n "${socks5_port}" ] || {
			echo -en "${nu}>failed\n" >>${TMP2}/results/${nu}.txt
			wt_append_webtest_file "${TMP2}/results/${nu}.txt"
			continue
		}
		pid_file="${TMP2}/pids/naive_${nu}.pid"
		start_script="${hooks_dir}/${nu}.start.sh"
		stop_script="${hooks_dir}/${nu}.stop.sh"
		config_file="${hooks_dir}/${nu}.json"
		if ! (umask 077; fss_naive_client_config "$(wt_node_get_plain naive_prot "$nu")" "$(wt_node_get_plain naive_server "$nu")" \
			"$(wt_node_get_plain naive_port "$nu")" "$(wt_node_get_plain naive_user "$nu")" "$(wt_node_get_plain naive_pass "$nu")" \
			"socks://127.0.0.1:${socks5_port}" > "$config_file"); then
			rm -f "$config_file"
			echo "Naïve 节点 ${nu} 配置无效，请检查服务器、端口及凭据；HTTP Basic 用户名不能含冒号。" >> "${TMP2}/webtest_log.txt"
			wt_mark_failed_result "$nu"
			continue
		fi
		wt_write_pid_hook_scripts "${start_script}" "${stop_script}" "${pid_file}" "\"${TMP2}/wt-naive\" \"${config_file}\"" || continue
		wt_append_protocol_target_row "${targets_file}" "${valid_nodes_file}" "${nu}" "${socks5_port}" "${start_script}" "${stop_script}" "${socks5_port}" "8000" || continue
	done < "${file_path}"
	[ -s "${targets_file}" ] || return 0
	wt_set_batch_state_from_file "${valid_nodes_file}" "booting..." ""
	if wt_try_webtest_tool_targets_batch "${targets_file}" "nv" "${max_threads}"; then
		killall wt-naive >/dev/null 2>&1
		rm -rf ${TMP2}/wt-naive "${hooks_dir}"
		return 0
	fi
	
	wt_mark_failed_from_nodes_file "${valid_nodes_file}"
	killall wt-naive >/dev/null 2>&1
	rm -rf ${TMP2}/wt-naive "${hooks_dir}"
}

test_12_tc(){
	local file=$1
	local file_path=""
	local max_threads=""
	local targets_file="${TMP2}/targets_tc.table"
	local hooks_dir="${TMP2}/hooks_tc"
	local pid_file=""
	local start_script=""
	local stop_script=""
	local socks5_port=""
	local new_addr=""
	local tuic_json_file=""
	local config_mode="modern"
	local valid_nodes_file="${TMP2}/targets_tc.nodes"
	local launch_cmd ca_file

	case "${file}" in
	/*)
		file_path="${file}"
		;;
	*)
		file_path="${TMP2}/${file}"
		;;
	esac
	[ -f "${file_path}" ] || return 0
	wt_prepare_node_env_cache >/dev/null 2>&1 || true
	max_threads="${WT_TUIC_THREADS}"
	[ -n "${max_threads}" ] || max_threads=1
	wt_set_batch_state_from_file "${file_path}" "loading..." ""

	# alisa binary
	ln -sf /koolshare/bin/tuic-client ${TMP2}/wt-tuic
	fss_tuic_client_uses_legacy_config && config_mode="legacy"
	killall wt-tuic >/dev/null 2>&1
	wt_prepare_protocol_targets_workspace "${targets_file}" "${valid_nodes_file}" "${hooks_dir}" || return 1

	while read -r nu
	do
		[ -n "${nu}" ] || continue
		socks5_port=$(wt_get_reserved_port)
		[ -n "${socks5_port}" ] || {
			echo -en "${nu}>failed\n" >>${TMP2}/results/${nu}.txt
			wt_append_webtest_file "${TMP2}/results/${nu}.txt"
			continue
		}
		new_addr="127.0.0.1:${socks5_port}"
		tuic_json_file="${TMP2}/conf/tuic-${socks5_port}.json"
		wt_build_tuic_runtime_json "${nu}" "${new_addr}" "${tuic_json_file}" "${config_mode}" || {
			echo -en "${nu}>failed\n" >>${TMP2}/results/${nu}.txt
			wt_append_webtest_file "${TMP2}/results/${nu}.txt"
			continue
		}
		pid_file="${TMP2}/pids/tuic_${nu}.pid"
		start_script="${hooks_dir}/${nu}.start.sh"
		stop_script="${hooks_dir}/${nu}.stop.sh"
		launch_cmd="\"${TMP2}/wt-tuic\" -c \"${tuic_json_file}\""
		if ca_file=$(fss_tuic_quiche_ca_file "${tuic_json_file}"); then
			launch_cmd="env SSL_CERT_FILE=\"${ca_file}\" ${launch_cmd}"
		fi
		wt_write_pid_hook_scripts "${start_script}" "${stop_script}" "${pid_file}" "${launch_cmd}" || continue
		wt_append_protocol_target_row "${targets_file}" "${valid_nodes_file}" "${nu}" "${socks5_port}" "${start_script}" "${stop_script}" "${socks5_port}" "10000" || continue
	done < "${file_path}"
	[ -s "${targets_file}" ] || return 0
	wt_set_batch_state_from_file "${valid_nodes_file}" "booting..." ""
	if wt_try_webtest_tool_targets_batch "${targets_file}" "tc" "${max_threads}"; then
		killall wt-tuic >/dev/null 2>&1
		rm -rf ${TMP2}/wt-tuic "${hooks_dir}"
		return 0
	fi
	
	wt_mark_failed_from_nodes_file "${valid_nodes_file}"
	killall wt-tuic >/dev/null 2>&1
	rm -rf ${TMP2}/wt-tuic "${hooks_dir}"
}

wt_record_anytls_start_error() {
	local err_file="$1"
	local batch_pid="${2:-}"
	local out_log="/tmp/upload/webtest_anytls_err.log"
	local ts="" summary=""

	ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo 'unknown')"
	if [ -f "${err_file}" ] && [ -s "${err_file}" ]; then
		summary="$(head -n 20 "${err_file}" 2>/dev/null | sed -E \
			-e 's/=> [^ ]+/=> [REDACTED]/g' \
			-e 's/sni=[^ ]+/sni=[REDACTED]/g' \
			-e 's/password=[^ ]+/password=[REDACTED]/g' \
			-e 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+/[REDACTED]/g' \
			| grep -E 'error:|panic:|Segmentation|Killed|Illegal|not found' | head -n 5)"
		[ -n "${summary}" ] || summary="$(head -n 3 "${err_file}" 2>/dev/null | sed -E \
			-e 's/=> [^ ]+/=> [REDACTED]/g' \
			-e 's/sni=[^ ]+/sni=[REDACTED]/g' \
			-e 's/password=[^ ]+/password=[REDACTED]/g')"
	fi
	[ -n "${summary}" ] || summary="wt-anytls-zig exited before listener became ready (no stderr output)"
	{
		printf '[%s] wt-anytls-zig startup failed (pid=%s)\n' "${ts}" "${batch_pid:-unknown}"
		printf '%s\n' "${summary}"
	} >> "${out_log}" 2>/dev/null || true
	if [ -f "${out_log}" ]; then
		tail -n 60 "${out_log}" > "${out_log}.tmp.$$" 2>/dev/null && mv -f "${out_log}.tmp.$$" "${out_log}" 2>/dev/null || rm -f "${out_log}.tmp.$$" 2>/dev/null
	fi
}

wt_cleanup_anytls_batch_runtime() {
	local batch_pid="$1"
	local mark="${2:-09}"
	local hooks_dir="${TMP2}/hooks_${mark}"
	local batch_tsv="${TMP2}/conf/anytls_batch_${mark}.tsv"
	local batch_json="${TMP2}/conf/anytls_batch_${mark}.json"
	local batch_err="${TMP2}/conf/anytls_batch_${mark}.err"
	local batch_pid_file="${TMP2}/pids/anytls_batch_${mark}_anytls.pid"

	if [ -n "${batch_pid}" ]; then
		kill "${batch_pid}" >/dev/null 2>&1 || true
		wait "${batch_pid}" >/dev/null 2>&1 || true
	fi
	killall wt-anytls-zig >/dev/null 2>&1 || true
	rm -rf "${hooks_dir}" "${batch_tsv}" "${batch_json}" "${batch_err}" "${batch_pid_file}" "${TMP2}/wt-anytls-zig" >/dev/null 2>&1
}

wt_prepare_anytls_batch_runtime() {
	local file_path="$1"
	local mark="${2:-09}"
	local targets_file="${TMP2}/targets_${mark}.table"
	local hooks_dir="${TMP2}/hooks_${mark}"
	local valid_nodes_file="${TMP2}/targets_${mark}.nodes"
	local invalid_nodes_file="${TMP2}/targets_${mark}.invalid"
	local ports_file="${TMP2}/conf/anytls_ports_${mark}.txt"
	local pairs_file="${TMP2}/conf/anytls_pairs_${mark}.txt"
	local jq_out_file="${TMP2}/conf/anytls_jq_${mark}.out"
	local batch_tsv="${TMP2}/conf/anytls_batch_${mark}.tsv"
	local batch_json="${TMP2}/conf/anytls_batch_${mark}.json"
	local batch_pid_file="${TMP2}/pids/anytls_batch_${mark}_anytls.pid"
	local last_port=""
	local jq_bin=""
	local sep="$(printf '\037')"
	local socks5_port="" server_addr="" anytls_server="" anytls_port="" anytls_pass="" anytls_sni=""
	local anytls_ai="" extra_args="" insecure_flag="0"
	local node_count=0 fast_ok=0 nu=""

	[ -s "${file_path}" ] || return 1
	jq_bin="$(wt_pick_jq 2>/dev/null)" || jq_bin="jq"
	wt_prepare_protocol_targets_workspace "${targets_file}" "${valid_nodes_file}" "${hooks_dir}" || return 1
	rm -f "${batch_tsv}" "${batch_json}" "${batch_pid_file}" "${ports_file}" "${pairs_file}" "${jq_out_file}" "${invalid_nodes_file}" >/dev/null 2>&1

	node_count=$(awk 'NF > 0 { c++ } END { print c + 0 }' "${file_path}" 2>/dev/null)
	[ "${node_count}" -gt 0 ] || return 1

	# Fast path: batch-allocate ports + build anytls-zig config from cached node JSONs in one jq pass
	if [ -n "${WT_NODE_CACHE_DIR}" ] && [ -d "${WT_NODE_CACHE_DIR}" ] && wt_get_reserved_ports "${node_count}" "${ports_file}"; then
		awk -v dir="${WT_NODE_CACHE_DIR}" '
			NR == FNR {
				gsub(/[ \t\r]+/, "", $0)
				if ($0 != "") ports[++np] = $0
				next
			}
			{
				gsub(/[ \t\r]+/, "", $0)
				if ($0 == "") next
				idx++
				if (idx <= np) {
					print $0 "|" ports[idx]
				}
			}
		' "${ports_file}" "${file_path}" > "${pairs_file}"
		if [ -s "${pairs_file}" ] && awk -F '|' -v dir="${WT_NODE_CACHE_DIR}" '
			{
				f = dir "/" $1 ".json"
				if ((getline line < f) < 0) exit 1
				close(f)
			}
		' "${pairs_file}"; then
			{
				awk -F '|' '
					BEGIN { printf "{\"_ports\":{" }
					NR > 1 { printf "," }
					{ printf "\"%s\":\"%s\"", $1, $2; ord[NR] = $1; n = NR }
					END {
						printf "},\"_order\":["
						for (i = 1; i <= n; i++) {
							if (i > 1) printf ","
							printf "\"%s\"", ord[i]
						}
						printf "]}\n"
					}
				' "${pairs_file}"
				awk -F '|' -v dir="${WT_NODE_CACHE_DIR}" '{ print dir "/" $1 ".json" }' "${pairs_file}" | xargs cat 2>/dev/null
			} | "${jq_bin}" -rs '
				def valid_uint($v; $min; $max):
					($v // "" | tostring) as $s |
					if $s == "" then true
					elif ($s | test("^[0-9]+$")) then
						(($s | tonumber) >= $min and ($s | tonumber) <= $max)
					else false end;
				def hostport($h; $p):
					if ($h | contains(":")) and (($h | startswith("[")) | not) then
						"[\($h)]:\($p)"
					else
						"\($h):\($p)"
					end;
				.[0] as $meta |
				(.[1:] | map(select(type == "object" and ._id != null) | {key: (._id | tostring), value: .}) | from_entries) as $nodes |
				reduce ($meta._order[]) as $id (
					{endpoints: [], lines: []};
					($nodes[$id] // null) as $n |
					($meta._ports[$id] // "") as $port |
					if $n == null or $port == "" then
						.lines += ["I|\($id)"]
					else
						(($n.anytls_server // "") | tostring) as $srv |
						(($n.anytls_port // "") | tostring | if . == "" then "443" else . end) as $sport |
						(($n.anytls_pass // "") | tostring) as $pass |
						(($n.anytls_sni // "") | tostring) as $sni |
						(($n.anytls_ai // "") | tostring) as $ai |
						(($n.anytls_no_reuse // "") | tostring) as $nr |
						if ($srv == "" or $pass == "")
							or (($nr == "" or $nr == "0" or $nr == "1") | not)
							or (valid_uint($n.anytls_dial_timeout; 1; 3600) | not)
							or (valid_uint($n.anytls_idle_check; 6; 86400) | not)
							or (valid_uint($n.anytls_idle_timeout; 6; 86400) | not)
							or (valid_uint($n.anytls_min_idle; 0; 32) | not)
						then
							.lines += ["I|\($id)"]
						else
							.endpoints += [{
								listen: "127.0.0.1:\($port)",
								server: hostport($srv; $sport),
								password: $pass,
								sni: $sni,
								insecure: ($ai == "1"),
								reuse: ($nr != "1"),
								dial_timeout: 3
							}]
							| .lines += ["V|\($id)|\($port)"]
						end
					end
				)
				| ({endpoints: .endpoints} | tojson), (.lines[])
			' > "${jq_out_file}" 2>/dev/null && [ -s "${jq_out_file}" ] && {
				sed -n '1p' "${jq_out_file}" > "${batch_json}"
				awk -F '|' -v tf="${targets_file}" -v vf="${valid_nodes_file}" -v inf="${invalid_nodes_file}" '
					NR == 1 { next }
					$1 == "V" && $2 != "" && $3 != "" {
						print $2 "|" $3 "||||" >> tf
						print $2 >> vf
						last_p = $3
					}
					$1 == "I" && $2 != "" {
						print $2 >> inf
					}
					END {
						if (last_p != "") print last_p
					}
				' "${jq_out_file}" > "${jq_out_file}.lastport"
				last_port=$(cat "${jq_out_file}.lastport" 2>/dev/null)
				rm -f "${jq_out_file}.lastport"
				if [ -s "${invalid_nodes_file}" ]; then
					if [ "${WT_SINGLE}" = "1" ]; then
						while read -r nu; do
							[ -n "${nu}" ] && wt_mark_failed_result "${nu}"
						done < "${invalid_nodes_file}"
					else
						wt_mark_failed_from_nodes_file "${invalid_nodes_file}"
					fi
				fi
				fast_ok=1
			}
		fi
		rm -f "${ports_file}" "${pairs_file}" "${jq_out_file}" "${invalid_nodes_file}" >/dev/null 2>&1
	fi

	if [ "${fast_ok}" != "1" ]; then
		: > "${batch_tsv}"
		while read -r nu
		do
			[ -n "${nu}" ] || continue
			anytls_server=$(wt_node_get_plain anytls_server "${nu}")
			anytls_port=$(wt_node_get_plain anytls_port "${nu}")
			anytls_pass=$(wt_node_get_plain anytls_pass "${nu}")
			anytls_sni=$(wt_node_get_plain anytls_sni "${nu}")
			extra_args=$(wt_anytls_extra_args "${nu}") || { wt_mark_failed_result "${nu}"; continue; }
			anytls_ai=$(wt_node_get_plain anytls_ai "${nu}")
			[ -n "${anytls_server}" -a -n "${anytls_pass}" ] || {
				wt_mark_failed_result "${nu}"
				continue
			}
			[ -n "${anytls_port}" ] || anytls_port="443"
			socks5_port=$(wt_get_reserved_port)
			[ -n "${socks5_port}" ] || {
				wt_mark_failed_result "${nu}"
				continue
			}
			server_addr="$(wt_anytls_hostport "${anytls_server}" "${anytls_port}")"
			if [ "${anytls_ai}" = "1" ]; then
				insecure_flag="1"
			else
				insecure_flag="0"
			fi
			printf '127.0.0.1:%s%s%s%s%s%s%s%s%s\n' \
				"${socks5_port}" "${sep}" \
				"${server_addr}" "${sep}" \
				"${anytls_pass}" "${sep}" \
				"${anytls_sni}" "${sep}" \
				"${insecure_flag}" >> "${batch_tsv}"
			last_port="${socks5_port}"
			wt_append_protocol_target_row "${targets_file}" "${valid_nodes_file}" "${nu}" "${socks5_port}" "" "" "" "" || continue
		done < "${file_path}"
		[ -s "${targets_file}" ] && [ -s "${batch_tsv}" ] || return 1

		"${jq_bin}" -Rs '
			split("\n")
			| map(select(length > 0) | split("\u001f"))
			| map({
				listen: .[0],
				server: .[1],
				password: .[2],
				sni: .[3],
				insecure: (.[4] == "1"),
				reuse: true,
				dial_timeout: 3
			})
			| {endpoints: .}
		' "${batch_tsv}" > "${batch_json}" 2>/dev/null || {
			wt_mark_failed_from_nodes_file "${valid_nodes_file}"
			rm -rf "${hooks_dir}" "${batch_tsv}" "${batch_json}"
			return 1
		}
	fi
	[ -s "${targets_file}" ] && [ -s "${batch_json}" ] || return 1
	printf '%s|%s|%s|%s\n' "${targets_file}" "${valid_nodes_file}" "${batch_json}" "${last_port}"
	return 0
}

wt_wait_anytls_batch_ready() {
	local batch_pid="$1"
	local last_port="$2"
	local last_port_hex="" _w=0

	[ -n "${batch_pid}" ] || return 1
	case "${last_port}" in
	''|*[!0-9]*) last_port_hex="" ;;
	*) last_port_hex="$(printf '%04X' "${last_port}" 2>/dev/null)" ;;
	esac
	while [ "${_w}" -lt 60 ]; do
		kill -0 "${batch_pid}" 2>/dev/null || return 1
		if [ -z "${last_port_hex}" ] || awk -v p=":${last_port_hex}" '$2 ~ p"$" && $4 == "0A" {f=1; exit} END{exit !f}' /proc/net/tcp 2>/dev/null; then
			return 0
		fi
		usleep 50000 2>/dev/null || sleep 1
		_w=$((_w + 1))
	done
	kill -0 "${batch_pid}" 2>/dev/null
}

test_unified_xray_anytls_group() {
	local xray_file="$1"
	local anytls_file="$2"
	local first_type="$3"
	local has_xray=0 has_anytls=0
	local xg_info="" json_dir="" logs_dir="" xg_nodes="" xg_pairs="" xg_first_port="" xray_pid="" xg_ready=0
	local at_info="" at_targets="" at_nodes="" at_json="" at_last_port="" at_pid="" at_ready=0
	local at_pid_file="${TMP2}/pids/anytls_batch_09_anytls.pid"
	local unified_loading="${TMP2}/wt_unified_loading.txt"
	local unified_booting="${TMP2}/wt_unified_booting.txt"
	local unified_nodes="${TMP2}/wt_unified_nodes.txt"
	local unified_pairs="${TMP2}/wt_unified_pairs.txt"

	[ -n "${xray_file}" ] && [ -s "${xray_file}" ] && has_xray=1
	[ -n "${anytls_file}" ] && [ -s "${anytls_file}" ] && has_anytls=1

	if [ "${has_xray}" = "1" ] && [ "${has_anytls}" != "1" ]; then
		test_xray_group "${xray_file}" xg
		return $?
	fi
	if [ "${has_anytls}" = "1" ] && [ "${has_xray}" != "1" ]; then
		test_13_at "${anytls_file}" 09
		return $?
	fi
	[ "${has_xray}" = "1" ] && [ "${has_anytls}" = "1" ] || return 0

	# If webtest-tool is unavailable, fall back to separate runners.
	if ! wt_pick_webtest_tool >/dev/null 2>&1; then
		if [ "${first_type}" = "09" ]; then
			test_13_at "${anytls_file}" 09
			test_xray_group "${xray_file}" xg
		else
			test_xray_group "${xray_file}" xg
			test_13_at "${anytls_file}" 09
		fi
		return 0
	fi

	[ -z "${WT_XRAY_THREADS}" ] && WT_XRAY_THREADS=4
	cat "${xray_file}" "${anytls_file}" > "${unified_loading}" 2>/dev/null
	wt_order_lines_by_display_order "${unified_loading}" "${unified_loading}"
	wt_set_batch_state_from_file "${unified_loading}" "loading..." ""

	# Prepare both runtimes (sequential port reservation avoids any port collision)
	killall wt-xray >/dev/null 2>&1 || true
	killall wt-obfs >/dev/null 2>&1 || true
	killall wt-anytls-zig >/dev/null 2>&1 || true
	ln -sf /koolshare/bin/xray "${TMP2}/wt-xray"
	ln -sf /koolshare/bin/obfs-local "${TMP2}/wt-obfs"
	ln -sf /koolshare/bin/anytls-zig "${TMP2}/wt-anytls-zig"

	if xg_info="$(wt_prepare_xray_group_runtime "${xray_file}" "xg")"; then
		json_dir="${xg_info%%|*}"; xg_info="${xg_info#*|}"
		logs_dir="${xg_info%%|*}"; xg_info="${xg_info#*|}"
		xg_nodes="${xg_info%%|*}"
		xg_pairs="${xg_info##*|}"
		xg_first_port=$(awk -F '|' 'NR == 1 {print $2; exit}' "${xg_pairs}" 2>/dev/null)
	fi

	if at_info="$(wt_prepare_anytls_batch_runtime "${anytls_file}" "09")"; then
		at_targets="${at_info%%|*}"; at_info="${at_info#*|}"
		at_nodes="${at_info%%|*}"; at_info="${at_info#*|}"
		at_json="${at_info%%|*}"
		at_last_port="${at_info##*|}"
	fi

	: > "${unified_booting}"
	[ -n "${xg_nodes}" ] && [ -s "${xg_nodes}" ] && cat "${xg_nodes}" >> "${unified_booting}"
	[ -n "${at_nodes}" ] && [ -s "${at_nodes}" ] && cat "${at_nodes}" >> "${unified_booting}"
	wt_order_lines_by_display_order "${unified_booting}" "${unified_booting}"
	if [ ! -s "${unified_booting}" ]; then
		wt_cleanup_xray_group_runtime ""
		wt_cleanup_anytls_batch_runtime "" "09"
		rm -f "${unified_loading}" "${unified_booting}" "${unified_nodes}" "${unified_pairs}"
		return 0
	fi
	wt_set_batch_state_from_file "${unified_booting}" "booting..." ""

	# Launch wt-xray and wt-anytls-zig in parallel so startup latency overlaps
	if [ -n "${xg_first_port}" ] && [ -d "${json_dir}" ]; then
		wt_run_xray "${TMP2}/wt-xray" run -confdir "${json_dir}/" >"${logs_dir}/log.txt" 2>&1 &
		xray_pid=$!
	fi
	local at_err_file="${TMP2}/conf/anytls_batch_09.err"
	if [ -n "${at_json}" ] && [ -s "${at_json}" ]; then
		rm -f "${at_err_file}" >/dev/null 2>&1
		"${TMP2}/wt-anytls-zig" -c "${at_json}" >"${at_err_file}" 2>&1 &
		at_pid=$!
		printf '%s\n' "${at_pid}" > "${at_pid_file}"
	fi

	# Wait for both listeners with independent fault isolation
	if [ -n "${at_pid}" ]; then
		if wt_wait_anytls_batch_ready "${at_pid}" "${at_last_port}"; then
			at_ready=1
		else
			wt_record_anytls_start_error "${at_err_file}" "${at_pid}"
			[ -s "${at_nodes}" ] && wt_mark_failed_from_nodes_file "${at_nodes}"
			wt_cleanup_anytls_batch_runtime "${at_pid}" "09"
			at_pid=""
		fi
	fi
	if [ -n "${xray_pid}" ]; then
		local _u_wrc=0 _u_attempt=0 _u_work="${TMP2}/wt_uxg_work.$$" _u_bad="${TMP2}/wt_uxg_bad.$$"
		wait_local_port "${xg_first_port}" 70 100000 "${xray_pid}"
		_u_wrc=$?
		if [ "${_u_wrc}" = "0" ]; then
			xg_ready=1
		else
			wt_cleanup_xray_group_runtime "${xray_pid}"
			xray_pid=""
			if [ "${_u_wrc}" = "2" ] && [ -s "${xg_nodes}" ] && wt_isolate_xray_poison_nodes "${xg_nodes}" "${logs_dir}" "${_u_bad}"; then
				cp -f "${xg_nodes}" "${_u_work}"
				wt_apply_isolated_poison_nodes "${_u_work}" "${_u_bad}"
				rm -f "${_u_bad}"
				while [ -s "${_u_work}" ] && [ "${_u_attempt}" -lt 7 ]; do
					_u_attempt=$((_u_attempt + 1))
					ln -sf /koolshare/bin/xray "${TMP2}/wt-xray"
					ln -sf /koolshare/bin/obfs-local "${TMP2}/wt-obfs"
					if ! xg_info="$(wt_prepare_xray_group_runtime "${_u_work}" "xg")"; then
						xg_nodes=""; xg_pairs=""
						break
					fi
					json_dir="${xg_info%%|*}"; xg_info="${xg_info#*|}"
					logs_dir="${xg_info%%|*}"; xg_info="${xg_info#*|}"
					xg_nodes="${xg_info%%|*}"
					xg_pairs="${xg_info##*|}"
					xg_first_port=$(awk -F '|' 'NR == 1 {print $2; exit}' "${xg_pairs}" 2>/dev/null)
					wt_run_xray "${TMP2}/wt-xray" run -confdir "${json_dir}/" >"${logs_dir}/log.txt" 2>&1 &
					xray_pid=$!
					wait_local_port "${xg_first_port}" 70 100000 "${xray_pid}"
					_u_wrc=$?
					if [ "${_u_wrc}" = "0" ]; then
						xg_ready=1
						break
					fi
					wt_cleanup_xray_group_runtime "${xray_pid}"
					xray_pid=""
					if [ "${_u_wrc}" = "2" ] && wt_isolate_xray_poison_nodes "${xg_nodes}" "${logs_dir}" "${_u_bad}"; then
						cp -f "${xg_nodes}" "${_u_work}"
						wt_apply_isolated_poison_nodes "${_u_work}" "${_u_bad}"
						rm -f "${_u_bad}"
						continue
					fi
					[ -s "${xg_nodes}" ] && wt_mark_failed_from_nodes_file "${xg_nodes}"
					break
				done
				rm -f "${_u_work}" "${_u_bad}"
			else
				rm -f "${_u_bad}"
				[ -s "${xg_nodes}" ] && wt_mark_failed_from_nodes_file "${xg_nodes}"
			fi
		fi
	fi

	# Merge ready pairs strictly following the frontend display order
	: > "${unified_pairs}"
	: > "${unified_nodes}"
	if [ "${xg_ready}" = "1" ] && [ -s "${xg_pairs}" ]; then
		cat "${xg_pairs}" >> "${unified_pairs}"
		cat "${xg_nodes}" >> "${unified_nodes}"
	fi
	if [ "${at_ready}" = "1" ] && [ -s "${at_targets}" ]; then
		awk -F '|' '$1 != "" && $2 != "" { print $1 "|" $2 "|direct" }' "${at_targets}" >> "${unified_pairs}"
		cat "${at_nodes}" >> "${unified_nodes}"
	fi
	wt_order_lines_by_display_order "${unified_pairs}" "${unified_pairs}"
	wt_order_lines_by_display_order "${unified_nodes}" "${unified_nodes}"

	if [ -s "${unified_pairs}" ]; then
		wt_set_batch_state_from_file "${unified_nodes}" "queued..." ""
		if ! wt_try_webtest_tool_batch "${unified_pairs}" "xg"; then
			wt_mark_failed_from_nodes_file "${unified_nodes}"
		fi
	fi

	wt_cleanup_xray_group_runtime "${xray_pid}"
	wt_cleanup_anytls_batch_runtime "${at_pid}" "09"
	rm -f "${unified_loading}" "${unified_booting}" "${unified_nodes}" "${unified_pairs}"
	return 0
}

test_13_at(){
	local file=$1
	local mark=$2
	local file_path=""
	local max_threads=""
	local at_info="" targets_file="" valid_nodes_file="" batch_json="" last_port=""
	local batch_pid_file="${TMP2}/pids/anytls_batch_${mark}_anytls.pid"
	local batch_pid=""

	case "${file}" in
	/*)
		file_path="${file}"
		;;
	*)
		file_path="${TMP2}/${file}"
		;;
	esac
	[ -f "${file_path}" ] || return 0
	max_threads="${WT_ANYTLS_THREADS:-${WT_XRAY_THREADS:-8}}"
	[ -n "${max_threads}" ] || max_threads=8
	wt_set_batch_state_from_file "${file_path}" "loading..." ""

	at_info="$(wt_prepare_anytls_batch_runtime "${file_path}" "${mark}")" || return 0
	targets_file="${at_info%%|*}"; at_info="${at_info#*|}"
	valid_nodes_file="${at_info%%|*}"; at_info="${at_info#*|}"
	batch_json="${at_info%%|*}"
	last_port="${at_info##*|}"

	wt_set_batch_state_from_file "${valid_nodes_file}" "booting..." ""
	local batch_err="${TMP2}/conf/anytls_batch_${mark}.err"
	rm -f "${batch_err}" >/dev/null 2>&1
	ln -sf /koolshare/bin/anytls-zig "${TMP2}/wt-anytls-zig"
	"${TMP2}/wt-anytls-zig" -c "${batch_json}" >"${batch_err}" 2>&1 &
	batch_pid=$!
	printf '%s\n' "${batch_pid}" > "${batch_pid_file}"

	if wt_wait_anytls_batch_ready "${batch_pid}" "${last_port}"; then
		if wt_try_webtest_tool_targets_batch "${targets_file}" "${mark}" "${max_threads}"; then
			wt_cleanup_anytls_batch_runtime "${batch_pid}" "${mark}"
			return 0
		fi
	else
		wt_record_anytls_start_error "${batch_err}" "${batch_pid}"
	fi

	wt_mark_failed_from_nodes_file "${valid_nodes_file}"
	wt_cleanup_anytls_batch_runtime "${batch_pid}" "${mark}"
}

creat_trojan_json(){
	local nu=$1
	local trojan_server=$(wt_node_get server ${nu})
	local trojan_port=$(wt_node_get port ${nu})
	local trojan_uuid=$(wt_node_get trojan_uuid ${nu})
	local trojan_sni=$(wt_node_get trojan_sni ${nu})
	local trojan_ai=$(wt_node_get trojan_ai ${nu})
	local trojan_pcs=$(wt_node_get_plain trojan_pcs ${nu})
	local trojan_vcn=$(wt_node_get_plain trojan_vcn ${nu})
	local trojan_ai_global=$(dbus get ss_basic_tjai${nu})
	if [ "${trojan_ai_global}" == "1" ];then
		local trojan_ai="1"
	fi
	local trojan_tfo=$(wt_node_get trojan_tfo ${nu})
	local _server_ip="${trojan_server}"

	
	# outbounds area
	cat >>${TMP2}/conf/${nu}_outbounds.json <<-EOF
		{
		"outbounds": [
			{
				"tag": "proxy${nu}",
				"protocol": "trojan",
				"settings": {
					"servers": [{
					"address": "${_server_ip}",
					"port": ${trojan_port},
					"password": "${trojan_uuid}"
					}]
				},
				"streamSettings": {
					"network": "raw",
					"security": "tls",
					"tlsSettings": {
						"serverName": $(get_value_null ${trojan_sni}),
						"pinnedPeerCertSha256": $(get_value_empty ${trojan_pcs}),
						"verifyPeerCertByName": $(get_value_empty ${trojan_vcn})
    				}
    				,"sockopt": {"tcpFastOpen": $(get_function_switch ${trojan_tfo})}
    			}
  			}
  		]
  		}
	EOF
	if [ "${LINUX_VER}" == "26" ]; then
		sed -i '/tcpFastOpen/d' ${TMP2}/conf/${nu}_outbounds.json
	fi
	# inbounds
	local socks5_port=$(wt_get_reserved_port)
	echo "export socks5_port_${nu}=${socks5_port}" >> ${TMP2}/socsk5_ports.txt
	cat >>${TMP2}/conf/${nu}_inbounds.json <<-EOF
		{
		  "inbounds": [
		    {
		      "port": ${socks5_port},
		      "protocol": "socks",
		      "settings": {
		        "auth": "noauth",
		        "udp": true
		      },
		      "tag": "socks${nu}"
		    }
		  ]
		}
	EOF
	# routing
	cat >>${TMP2}/conf/${nu}_routing.json <<-EOF
		{
		  "routing": {
		    "rules": [
		      {
		        "type": "field",
		        "inboundTag": ["socks${nu}"],
		        "outboundTag": "proxy${nu}"
		      }
		    ]
		  }
		}
	EOF
}

creat_hy2_yaml(){
	local nu=$1
	local mark=$2
	if [ -z "$(wt_node_get hy2_sni ${nu})" ];then
		__valid_ip_silent "$(wt_node_get hy2_server ${nu})"
		if [ "$?" != "0" ];then
			# not ip, should be a domain
			local hy2_sni=$(wt_node_get hy2_server ${nu})
		else
			local hy2_sni=""
		fi
	else
		local hy2_sni="$(wt_node_get hy2_sni ${nu})"
	fi

	local _server_ip=$(wt_node_get hy2_server ${nu})

	cat >> ${TMP2}/conf_${mark}/${nu}.yaml <<-EOF
		server: ${_server_ip}:$(wt_node_get hy2_port ${nu})
		
		auth: $(wt_node_get hy2_pass ${nu})

		tls:
		  sni: ${hy2_sni}
		  insecure: $(get_function_switch $(wt_node_get hy2_ai ${nu}))
		
		fastOpen: $(get_function_switch $(wt_node_get hy2_tfo ${nu}))
		
	EOF
	
	if [ -n "$(wt_node_get hy2_up ${nu})" -o -n "$(wt_node_get hy2_dl ${nu})" ];then
		cat >> ${TMP2}/conf_${mark}/${nu}.yaml <<-EOF
			bandwidth: 
			  up: $(wt_node_get hy2_up ${nu}) mbps
			  down: $(wt_node_get hy2_dl ${nu}) mbps
			
		EOF
	fi

	if [ "$(wt_node_get hy2_obfs ${nu})" == "1" -a -n "$(wt_node_get hy2_obfs_pass ${nu})" ];then
		cat >> ${TMP2}/conf_${mark}/${nu}.yaml <<-EOF
			obfs:
			  type: salamander
			  salamander:
			    password: "$(wt_node_get hy2_obfs_pass ${nu})"
			
		EOF
	fi

	local interval
	interval=$(wt_node_get hy2_hop_interval "${nu}")
	interval=$(fss_hy2_hop_seconds "${interval:-30}") || return 1
	local socks5_port=$(wt_get_reserved_port)
	echo "export socks5_port_${nu}=${socks5_port}" >> ${TMP2}/socsk5_ports.txt
	cat >> ${TMP2}/conf_${mark}/${nu}.yaml <<-EOF
		transport:
		  udp:
		    hopInterval: ${interval}s
		
		socks5:
		  listen: 127.0.0.1:${socks5_port}
	EOF
}

wt_single_lock_clear() {
	wt_single_mutex_acquire
	rm -f "${WT_SINGLE_LOCK}" >/dev/null 2>&1
	wt_single_mutex_release
}

wt_single_exit_guard() {
	if [ "${WT_SINGLE_FINALIZED}" != "1" ] && [ -n "${WT_SINGLE_TARGET_NODE}" ]; then
		WT_SINGLE_FINALIZED=1
		wt_runtime_cleanup >/dev/null 2>&1 || true
		wt_finalize_single_result "${WT_SINGLE_TARGET_NODE}" "failed" >/dev/null 2>&1 || true
	fi
	wt_single_lock_clear
}

single_test_node(){
	local test_node="$1"
	local prepared="${2:-0}"
	if [ -z "${test_node}" ];then
		return 1
	fi

	WT_SINGLE=1
	WT_SINGLE_FINALIZED=0
	WT_SINGLE_TARGET_NODE="${test_node}"
	if [ "${prepared}" != "1" ]; then
		echo "$$" > "${WT_SINGLE_LOCK}"
	fi
	trap '' HUP
	trap 'wt_single_exit_guard' INT TERM EXIT
	WT_WEBTEST_STATE_FILE="${TMP2}/webtest.single.state"
	detect_perf
	WT_XRAY_THREADS=1
	WT_SSR_THREADS=1
	WT_TUIC_THREADS=1
	WT_NAIVE_THREADS=1
	WT_ANYTLS_THREADS=1

	mkdir -p ${TMP2}
	mkdir -p ${TMP2}/conf
	mkdir -p ${TMP2}/pids
	mkdir -p ${TMP2}/results
	rm -f "${TMP2}/nodes_index.txt" "${TMP2}/nodes_file_name.txt" "${TMP2}"/wt_*.txt >/dev/null 2>&1
	rm -rf ${TMP2}/conf/*
	rm -rf ${TMP2}/pids/*
	rm -rf ${TMP2}/results/*
	[ -f "${WT_WEBTEST_STATE_FILE}" ] || : > "${WT_WEBTEST_STATE_FILE}"
	wt_init_reserved_ports
	if [ "${prepared}" != "1" ]; then
		: > "${WT_WEBTEST_STATE_FILE}"
		wt_prune_webtest_entries "${test_node}"
		wt_set_batch_state "${test_node}" "waiting..."
	fi
	wt_prepare_node_cache >/dev/null 2>&1
	wt_ensure_node_direct_dns_ready >/dev/null 2>&1

	local single_file="wt_single_${test_node}.txt"
	echo "${test_node}" > ${TMP2}/${single_file}
	local node_type=$(wt_node_get type ${test_node})
	if wt_is_pure_socks_node "${test_node}"; then
		wt_append_webtest_line "${test_node}>skip"
		WT_SINGLE_FINALIZED=1
		wt_finalize_single_result "${test_node}" "skip"
		wt_single_lock_clear
		trap - INT TERM EXIT
		return 0
	fi
	local broken_chain_state=""
	broken_chain_state="$(wt_chain_broken_state "${test_node}" 2>/dev/null || true)"
	if [ -n "${broken_chain_state}" ]; then
		wt_append_webtest_line "${test_node}>${broken_chain_state}"
		WT_SINGLE_FINALIZED=1
		wt_finalize_single_result "${test_node}" "${broken_chain_state}"
		wt_single_lock_clear
		trap - INT TERM EXIT
		return 0
	fi
	case "$node_type" in 3|4|5|8) wt_retired_form "$test_node" "$node_type" && node_type=retired ;; esac
	if [ "${node_type}" != "retired" ]; then
		local _ce_b64="" _ce_xver="" _ce_rev="" _ce_jq=""
		_ce_b64="$(dbus get fss_data_cfg_err_map 2>/dev/null)"
		if [ -n "${_ce_b64}" ]; then
			_ce_jq="$(wt_pick_jq 2>/dev/null)" || _ce_jq=""
			_ce_xver="$(wt_get_xray_version 2>/dev/null)" || _ce_xver=""
			_ce_rev="$(wt_node_get_plain _rev "${test_node}" 2>/dev/null)"
			[ -n "${_ce_rev}" ] || _ce_rev="0"
			if [ -n "${_ce_jq}" ] && fss_b64_decode "${_ce_b64}" 2>/dev/null | "${_ce_jq}" -e --arg id "${test_node}" --arg xv "${_ce_xver}" --arg rev "${_ce_rev}" '
				(.[$id] // null) as $e
				| $e != null
				and (($e.xver // "") == "" or $xv == "" or ($e.xver | tostring) == $xv)
				and (($e.rev // "0" | tostring) == $rev)
			' >/dev/null 2>&1; then
				node_type="retired"
			fi
		fi
	fi
	case ${node_type} in
	retired)
		wt_mark_cfg_err_result "${test_node}"
		;;
	0|3|4|5|8|10)
		test_xray_group ${single_file} xg
		;;
	1)
		test_07_sr ${single_file} single
		;;
	6)
		test_11_nv ${single_file}
		;;
	7)
		test_12_tc ${single_file}
		;;
	9)
		test_13_at ${single_file} 09
		;;
	*)
		wt_append_webtest_line "${test_node}>failed"
		;;
	esac

	# 避免内部测速函数复用局部变量名后把原节点序号冲掉。
	WT_SINGLE_FINALIZED=1
	wt_finalize_single_result "${test_node}" "failed"
	wt_single_lock_clear
	trap - INT TERM EXIT
}

wt_launch_single_test() {
	local test_node="$1"
	local worker_pid=""

	[ -n "${test_node}" ] || return 1
	wt_lock_idle_test || return 1
	if ! wt_prepare_single_test_state "${test_node}" >/dev/null 2>&1; then
		wt_single_mutex_release
		return 1
	fi
	(
		WT_CAN_HTTP_RESPONSE=0
		single_test_node "${test_node}" "1"
	) </dev/null >/dev/null 2>&1 237>&- &
	worker_pid="$!"
	echo "${worker_pid}" > "${WT_SINGLE_LOCK}"
	wt_single_mutex_release
	return 0
}

wt_prepare_single_test_state() {
	local test_node="$1"

	[ -n "${test_node}" ] || return 1
	WT_SINGLE=1
	WT_WEBTEST_STATE_FILE="${TMP2}/webtest.single.state"
	mkdir -p "${TMP2}" >/dev/null 2>&1 || return 1
	: > "${WT_WEBTEST_STATE_FILE}"
	wt_save_webtest_history
	wt_prune_webtest_entries "${test_node}"
	wt_set_batch_state "${test_node}" "waiting..."
	return 0
}

warm_webtest_cache() {
	local ids_file=""
	local scanned=0
	local start_ts=""
	local end_ts=""
	local duration=0
	local ret=0
	local cache_tmp2="/tmp/fancyss_webtest_cachework"

	WT_CACHE_LOGGING=1
	LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')
	TMP2="${cache_tmp2}"
	mkdir -p "${TMP2}"
	rm -rf "${TMP2}/node_cache" "${TMP2}/node_env" "${TMP2}/nodes_index.txt"
	start_ts=$(date +%s)
	if [ "$(fss_detect_storage_schema)" = "2" ]; then
		if wt_try_node_tool_webtest_cache_all; then
			end_ts=$(date +%s)
			duration=$((end_ts - start_ts))
			scanned=$(wt_get_webtest_cache_xray_count 2>/dev/null)
			[ -n "${scanned}" ] || scanned=0
			wt_cache_log "ℹ️测速配置缓存预热：${scanned} 个 xray 类节点缓存已就绪，耗时 ${duration}s。"
			rm -rf "${TMP2}" >/dev/null 2>&1
			return 0
		fi
	fi
	wt_prepare_node_cache >/dev/null 2>&1 || return 1
	wt_ensure_node_direct_dns_ready >/dev/null 2>&1 || true
	wt_build_nodes_index || return 1
	wt_webtest_cache_prepare_dirs || return 1
	ids_file="${TMP2}/xray_like_nodes.all"
	wt_collect_xray_like_ids_file "${ids_file}" || return 1
	scanned=$(wc -l < "${ids_file}" | tr -d ' ')
	[ -n "${scanned}" ] || scanned=0
	start_ts=$(date +%s)

	if [ "${scanned}" -gt 0 ]; then
		if ! wt_webtest_cache_is_globally_fresh "${ids_file}"; then
			if ! wt_try_node_tool_webtest_cache "${ids_file}"; then
				wt_webtest_cache_lock_acquire || ret=1
				if [ "${ret}" = "0" ]; then
					if ! wt_webtest_cache_is_globally_fresh "${ids_file}"; then
						wt_rebuild_webtest_cache_from_ids "${ids_file}" >/dev/null 2>&1 || ret=1
					fi
					wt_webtest_cache_lock_release
				fi
			fi
		fi
	fi

	end_ts=$(date +%s)
	duration=$((end_ts - start_ts))
	if [ "${scanned}" = "0" ]; then
		wt_cache_log "ℹ️测速配置缓存预热：未发现可由 xray 批量测速的节点，跳过。"
	elif [ "${ret}" != "0" ]; then
		wt_cache_log "⚠️测速配置缓存预热失败：目标 ${scanned} 个 xray 类节点，耗时 ${duration}s。"
	elif wt_webtest_cache_is_globally_fresh "${ids_file}"; then
		wt_cache_log "ℹ️测速配置缓存预热：${scanned} 个 xray 类节点缓存已就绪，耗时 ${duration}s。"
	else
		wt_cache_log "⚠️测速配置缓存预热未完成：目标 ${scanned} 个 xray 类节点，耗时 ${duration}s。"
	fi
	rm -rf "${TMP2}" >/dev/null 2>&1
	return "${ret}"
}

wt_finalize_single_result(){
	local nu="$1"
	local fallback_val="${2:-failed}"
	local final_val=""
	local tmp_backup=""
	local tmp_file=""
	local src_list=""

	[ -z "${nu}" ] && return 0
	wt_ensure_webtest_dir
	wt_file_lock_acquire
	if [ -f "${WT_WEBTEST_FILE}" ]; then
		final_val=$(awk -F '>' -v id="${nu}" '
			function is_term(v) {
				return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
			}
			$1 == id && NF >= 2 {
				v = substr($0, length($1) + 2)
				if (is_term(v)) last_term = v
			}
			END {
				if (last_term != "") print last_term
			}
		' "${WT_WEBTEST_FILE}" 2>/dev/null)
	fi
	if [ -z "${final_val}" ] && [ -n "${WT_WEBTEST_STATE_FILE}" ] && [ -f "${WT_WEBTEST_STATE_FILE}" ]; then
		final_val=$(awk -F '>' -v id="${nu}" '
			function is_term(v) {
				return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
			}
			$1 == id && NF >= 2 {
				v = substr($0, length($1) + 2)
				if (is_term(v)) last_term = v
			}
			END {
				if (last_term != "") print last_term
			}
		' "${WT_WEBTEST_STATE_FILE}" 2>/dev/null)
	fi
	[ -n "${final_val}" ] || final_val="${fallback_val}"

	tmp_backup="${WT_WEBTEST_BACKUP}.tmp.$$"
	tmp_file="${WT_WEBTEST_FILE}.tmp.$$"
	if [ -s "${WT_WEBTEST_BACKUP}" ] && [ -s "${WT_WEBTEST_FILE}" ]; then
		awk -F '>' -v id="${nu}" -v fval="${final_val}" '
			function is_term(v) {
				return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
			}
			NF >= 2 {
				k = $1
				if (k == "" || k == "stop" || k == "refresh" || k == id) next
				v = substr($0, length(k) + 2)
				if (!(k in seen)) {
					seen[k] = 1
					order[++n] = k
					val[k] = v
				} else if (is_term(v) || !is_term(val[k])) {
					val[k] = v
				}
			}
			END {
				for (i = 1; i <= n; i++) {
					k = order[i]
					print k ">" val[k]
				}
				print id ">" fval
				print "stop>stop"
			}
		' "${WT_WEBTEST_BACKUP}" "${WT_WEBTEST_FILE}" > "${tmp_backup}" 2>/dev/null
	elif [ -s "${WT_WEBTEST_BACKUP}" ]; then
		awk -F '>' -v id="${nu}" -v fval="${final_val}" '
			function is_term(v) {
				return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
			}
			NF >= 2 {
				k = $1
				if (k == "" || k == "stop" || k == "refresh" || k == id) next
				v = substr($0, length(k) + 2)
				if (!(k in seen)) {
					seen[k] = 1
					order[++n] = k
					val[k] = v
				} else if (is_term(v) || !is_term(val[k])) {
					val[k] = v
				}
			}
			END {
				for (i = 1; i <= n; i++) {
					k = order[i]
					print k ">" val[k]
				}
				print id ">" fval
				print "stop>stop"
			}
		' "${WT_WEBTEST_BACKUP}" > "${tmp_backup}" 2>/dev/null
	elif [ -s "${WT_WEBTEST_FILE}" ]; then
		awk -F '>' -v id="${nu}" -v fval="${final_val}" '
			function is_term(v) {
				return (v ~ /^[0-9]+$/ || v == "failed" || v == "timeout" || v == "ns" || v == "skip" || v == "config_err" || v == "broken_relay" || v == "broken_landing" || v == "broken_both" || v == "broken_chain" || v == "stopped" || v == "canceled")
			}
			NF >= 2 {
				k = $1
				if (k == "" || k == "stop" || k == "refresh" || k == id) next
				v = substr($0, length(k) + 2)
				if (!(k in seen)) {
					seen[k] = 1
					order[++n] = k
					val[k] = v
				} else if (is_term(v) || !is_term(val[k])) {
					val[k] = v
				}
			}
			END {
				for (i = 1; i <= n; i++) {
					k = order[i]
					print k ">" val[k]
				}
				print id ">" fval
				print "stop>stop"
			}
		' "${WT_WEBTEST_FILE}" > "${tmp_backup}" 2>/dev/null
	else
		printf '%s>%s\nstop>stop\n' "${nu}" "${final_val}" > "${tmp_backup}" 2>/dev/null
	fi

	if [ -s "${tmp_backup}" ]; then
		cp -f "${tmp_backup}" "${tmp_file}" 2>/dev/null && mv -f "${tmp_file}" "${WT_WEBTEST_FILE}"
		mv -f "${tmp_backup}" "${WT_WEBTEST_BACKUP}"
	else
		rm -f "${tmp_backup}" "${tmp_file}" >/dev/null 2>&1
	fi
	printf '%s>%s\nstop>stop\n' "${nu}" "${final_val}" >> "${WT_WEBTEST_STREAM}"
	wt_file_lock_release
}

update_single_backup(){
	wt_finalize_single_result "$1" "failed"
}

wt_build_tuic_runtime_json() {
	local node_id="$1"
	local local_addr="$2"
	local out_file="$3"
	local config_mode="$4"
	local raw_json=""

	[ -n "${node_id}" ] || return 1
	[ -n "${local_addr}" ] || return 1
	[ -n "${out_file}" ] || return 1

	raw_json=$(wt_node_get tuic_json "${node_id}" | base64_decode 2>/dev/null)
	[ -n "${raw_json}" ] || return 1

	(umask 077; printf '%s' "${raw_json}" | fss_build_tuic_runtime_json "${local_addr}" "" "${config_mode}" "" >"${out_file}")
}

wait_program(){
	local BINNAME=$1
	local PID1
	local i=40
	until [ -n "${PID1}" ]; do
		usleep 250000
		i=$(($i - 1))
		PID1=$(pidof ${BINNAME})
		if [ "$i" -lt 1 ]; then
			return 1
		fi
	done
	usleep 500000
}

wait_local_port(){
	local port="$1" retries="${2:-20}" interval="${3:-100000}" watch_pid="${4:-}"
	[ -n "$port" ] || return 1
	while [ "$retries" -gt 0 ]; do
		if [ -n "${watch_pid}" ] && ! kill -0 "${watch_pid}" 2>/dev/null; then
			return 2
		fi
		fss_named_listener tcp "$port" wt-xray >/dev/null && return 0
		retries=$((retries-1))
		usleep "$interval"
	done
	return 1
}

get_path_empty() {
	if [ -n "$1" ]; then
		echo [\"$1\"]
	else
		echo [\"/\"]
	fi
}


get_host_empty() {
	if [ -n "$1" ]; then
		echo [\"$1\"]
	else
		echo [\"\"]
	fi
}

get_function_switch() {
	case "$1" in
	1)
		echo "true"
		;;
	0 | *)
		echo "false"
		;;
	esac
}

get_grpc_multimode(){
	case "$1" in
	multi)
		echo true
		;;
	gun|*)
		echo false
		;;
	esac
}

get_ws_header() {
	if [ -n "$1" ]; then
		echo {\"Host\": \"$1\"}
	else
		echo null
	fi
}

get_host() {
	if [ -n "$1" ]; then
		echo [\"$1\"]
	else
		echo null
	fi
}


get_value_null(){
	if [ -n "$1" ]; then
		echo \"$1\"
	else
		echo null
	fi
}

get_value_empty(){
	if [ -n "$1" ]; then
		echo \"$1\"
	else
		echo \"\"
	fi
}

clean_webtest(){
	# Destructive cleanup is reserved for explicitly clearing or disabling tests.
	# 1. killall program
	wt_runtime_cleanup

	# 2. kill all other ss_webtest.sh
	local current_pid=$$
	local ss_webtest_pids=$(ps|grep -E "ss_webtest\.sh"|awk '{print $1}'|grep -v ${current_pid})
	if [ -n "${ss_webtest_pids}" ];then
		for ss_webtest_pid in ${ss_webtest_pids}
		do
			kill -9 ${ss_webtest_pid} >/dev/null 2>&1
		done
	fi

	# 3. remove lock file if exist
	rm -rf /tmp/webtest.lock >/dev/null 2>&1
	rm -f "${WT_WEBTEST_STOP_FLAG}" "${WT_WEBTEST_PID_FILE}" "${WT_SINGLE_LOCK}" >/dev/null 2>&1

	# 4. remove webtest result file
	rm -rf "${WT_WEBTEST_FILE}"
	rm -rf "${WT_WEBTEST_STREAM}"
	rm -rf ${TMP2}/*
}

latency_feature_enabled(){
	local latency_val
	latency_val="$(dbus get ss_basic_latency_val 2>/dev/null)"
	[ -n "${latency_val}" ] || latency_val="2"
	[ "${latency_val}" != "0" ]
}

clear_webtest_results(){
	clean_webtest
	dbus remove ss_basic_webtest_ts
	dbus remove ss_basic_webtest_ts_epoch
	rm -f "${WT_WEBTEST_BACKUP}" "${WT_WEBTEST_HISTORY}" >/dev/null 2>&1
}

clear_webtest_all(){
	clear_webtest_results
	rm -rf "${TMP2}" >/dev/null 2>&1
	rm -rf "${FSS_WEBTEST_CACHE_DIR}" "${WT_WEBTEST_CACHE_LOCK}" "${WT_WEBTEST_CACHE_STATE_DIR}" >/dev/null 2>&1
}

disable_latency_feature(){
	dbus set ss_basic_latency_val=0 >/dev/null 2>&1
	sed -i '/sslatencyjob/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
	clear_webtest_all
}

wt_follow_webtest_ws() {
	local stream_inode=""
	local last_stream_inode=""
	local stream_lines=0
	local last_stream_lines=0
	local idle_loops=0

	[ -f "${WT_WEBTEST_FILE}" ] || : > "${WT_WEBTEST_FILE}"
	[ -f "${WT_WEBTEST_STREAM}" ] || : > "${WT_WEBTEST_STREAM}"
	if [ -f "${WT_WEBTEST_FILE}" ]; then
		cat "${WT_WEBTEST_FILE}" || exit 0
	fi
	if grep -q '^stop>stop$' "${WT_WEBTEST_FILE}" 2>/dev/null; then
		exit 0
	fi
	while true
	do
		[ -f "${WT_WEBTEST_FILE}" ] || : > "${WT_WEBTEST_FILE}"
		[ -f "${WT_WEBTEST_STREAM}" ] || : > "${WT_WEBTEST_STREAM}"
		stream_inode="$(ls -i "${WT_WEBTEST_STREAM}" 2>/dev/null | awk '{print $1}')"
		if [ -z "${stream_inode}" ]; then
			sleep 1
			continue
		fi
		if [ "${stream_inode}" != "${last_stream_inode}" ]; then
			last_stream_inode="${stream_inode}"
			last_stream_lines=0
		fi
		stream_lines="$(wc -l < "${WT_WEBTEST_STREAM}" 2>/dev/null)"
		[ -n "${stream_lines}" ] || stream_lines=0
		if [ "${stream_lines}" -gt "${last_stream_lines}" ]; then
			sed -n "$((last_stream_lines + 1)),${stream_lines}p" "${WT_WEBTEST_STREAM}" 2>/dev/null | while IFS= read -r line
			do
				[ -n "${line}" ] || continue
				if [ "${line}" = "refresh>snapshot" ]; then
					awk '
						BEGIN {
							print "__FSS_WEBTEST_SNAPSHOT_BEGIN__"
							chunk = ""
							count = 0
						}
						{
							gsub(/\r/, "")
							chunk = chunk $0 "__FSS_NL__"
							count++
							if (count >= 64) {
								print "__FSS_WEBTEST_SNAPSHOT_CHUNK__" chunk
								chunk = ""
								count = 0
							}
						}
						END {
							if (count > 0) {
								print "__FSS_WEBTEST_SNAPSHOT_CHUNK__" chunk
							}
							print "__FSS_WEBTEST_SNAPSHOT_END__"
						}
					' "${WT_WEBTEST_FILE}" 2>/dev/null
					continue
				fi
				echo "${line}" || exit 0
				[ "${line}" = "stop>stop" ] && exit 0
			done
			last_stream_lines="${stream_lines}"
			idle_loops=0
		elif [ -f "/tmp/webtest.lock" ]; then
			idle_loops=0
		else
			idle_loops=$((idle_loops + 1))
		fi
		if grep -q '^stop>stop$' "${WT_WEBTEST_FILE}" 2>/dev/null; then
			exit 0
		fi
		if [ "${idle_loops}" -ge 8 ]; then
			exit 0
		fi
		sleep 1
	done
}

wt_follow_webtest_single_ws() {
	local node_id="$1"
	local current_line=""
	local stream_lines=0
	local last_stream_lines=0
	local idle_loops=0

	[ -n "${node_id}" ] || exit 0
	[ -f "${WT_WEBTEST_FILE}" ] || : > "${WT_WEBTEST_FILE}"
	[ -f "${WT_WEBTEST_STREAM}" ] || : > "${WT_WEBTEST_STREAM}"
	current_line="$(awk -F '>' -v node="${node_id}" '$1 == node {last=$0} END {if (last != "") print last}' "${WT_WEBTEST_FILE}" 2>/dev/null)"
	[ -n "${current_line}" ] && echo "${current_line}"
	last_stream_lines="$(wc -l < "${WT_WEBTEST_STREAM}" 2>/dev/null)"
	[ -n "${last_stream_lines}" ] || last_stream_lines=0
	while true
	do
		[ -f "${WT_WEBTEST_STREAM}" ] || : > "${WT_WEBTEST_STREAM}"
		stream_lines="$(wc -l < "${WT_WEBTEST_STREAM}" 2>/dev/null)"
		[ -n "${stream_lines}" ] || stream_lines=0
		if [ "${stream_lines}" -gt "${last_stream_lines}" ]; then
			sed -n "$((last_stream_lines + 1)),${stream_lines}p" "${WT_WEBTEST_STREAM}" 2>/dev/null | while IFS= read -r line
			do
				[ -n "${line}" ] || continue
				case "${line}" in
					"${node_id}>"*)
						echo "${line}" || exit 0
						state="${line#*>}"
						case "${state}" in
							waiting...|loading...|booting...|queued...|warming...|testing...)
								;;
							*)
								exit 0
								;;
						esac
						;;
					"stop>stop")
						echo "${line}" || exit 0
						exit 0
						;;
				esac
			done
			last_stream_lines="${stream_lines}"
			idle_loops=0
		elif [ -f "/tmp/webtest.lock" ]; then
			idle_loops=0
		else
			idle_loops=$((idle_loops + 1))
		fi
		if [ "${idle_loops}" -ge 8 ]; then
			exit 0
		fi
		sleep 1
	done
}

set_latency_job() {
	ensure_latency_batch
	if ! latency_feature_enabled; then
		sed -i '/sslatencyjob/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
		return 0
	fi
	if [ "${ss_basic_lt_cru_opts}" == "0" ]; then
		echo_date "定时测试节点延迟未开启!"
		sed -i '/sslatencyjob/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
	elif [ "${ss_basic_lt_cru_opts}" == "1" ]; then
		echo_date "设置每隔${ss_basic_lt_cru_time}分钟对所有节点进行web延迟检测..."
		sed -i '/sslatencyjob/d' /var/spool/cron/crontabs/* >/dev/null 2>&1
		cru a sslatencyjob "*/${ss_basic_lt_cru_time} * * * * /koolshare/scripts/ss_webtest.sh 2"
	fi
}

wt_is_named_action() {
	case "$1" in
	schedule_warm|schedule_node_direct_refresh|warm_cache|ensure_cache_ids_file|node_direct_refresh|web_webtest|run_manual_batch|run_single_test|clear_webtest|cleanup_helpers|single_test|manual_webtest|group_webtest|close_latency_test|stop_webtest|ws_start_batch|ws_stop_batch|ws_clear_cache|ws_close_latency|ws_single_test|follow_webtest_ws|follow_webtest_single_ws)
		return 0
		;;
	esac
	return 1
}

WEBTEST_ACTION=""
WEBTEST_ACTION_ARG=""
if wt_is_named_action "$1"; then
	WEBTEST_ACTION="$1"
	WEBTEST_ACTION_ARG="$2"
elif [ -n "$2" ]; then
	WT_CAN_HTTP_RESPONSE=1
	WEBTEST_ACTION="$2"
	WEBTEST_ACTION_ARG="$3"
else
	WEBTEST_ACTION="$1"
	WEBTEST_ACTION_ARG="$2"
fi

case "$#:$1" in
1:2)
	# The scheduled run yields to any interactive or scheduled test.
	latency_feature_enabled || exit 0
	wt_start_foreground_batch
	exit $? ;;
1:3)
	set_latency_job
	;;
1:schedule_warm)
	mkdir -p /tmp/upload >/dev/null 2>&1
	if wt_has_active_test_runner "$$"; then
		wt_http_response "ok"
		exit 0
	fi
	if ! ps | grep -E "ss_webtest\\.sh warm_cache" | grep -v grep >/dev/null 2>&1; then
		sh "${KSROOT}/scripts/ss_webtest.sh" warm_cache >> /tmp/upload/ss_log.txt 2>&1 &
	fi
	wt_http_response "ok"
	exit 0
	;;
1:schedule_node_direct_refresh)
	mkdir -p /tmp/upload >/dev/null 2>&1
	if wt_has_active_test_runner "$$"; then
		wt_http_response "ok"
		exit 0
	fi
	if ! ps | grep -E "ss_webtest\\.sh node_direct_refresh" | grep -v grep >/dev/null 2>&1; then
		sh "${KSROOT}/scripts/ss_webtest.sh" node_direct_refresh >> /tmp/upload/ss_log.txt 2>&1 &
	fi
	wt_http_response "ok"
	exit 0
	;;
esac

case $WEBTEST_ACTION in
schedule_warm)
	mkdir -p /tmp/upload >/dev/null 2>&1
	if wt_has_active_test_runner "$$"; then
		wt_http_response "ok"
		exit 0
	fi
	if ! ps | grep -E "ss_webtest\\.sh warm_cache" | grep -v grep >/dev/null 2>&1; then
		sh "${KSROOT}/scripts/ss_webtest.sh" warm_cache >> /tmp/upload/ss_log.txt 2>&1 &
	fi
	wt_http_response "ok"
	exit 0
	;;
schedule_node_direct_refresh)
	mkdir -p /tmp/upload >/dev/null 2>&1
	if wt_has_active_test_runner "$$"; then
		wt_http_response "ok"
		exit 0
	fi
	if ! ps | grep -E "ss_webtest\\.sh node_direct_refresh" | grep -v grep >/dev/null 2>&1; then
		sh "${KSROOT}/scripts/ss_webtest.sh" node_direct_refresh >> /tmp/upload/ss_log.txt 2>&1 &
	fi
	wt_http_response "ok"
	exit 0
	;;
warm_cache)
	warm_webtest_cache
	;;
ensure_cache_ids_file)
	ensure_webtest_cache_nodes_file="${WEBTEST_ACTION_ARG}"
	[ -n "${ensure_webtest_cache_nodes_file}" ] || exit 1
	WT_CACHE_LOGGING=0
	LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')
	TMP2=/tmp/fancyss_webtest_cachework
	mkdir -p "${TMP2}"
	rm -rf "${TMP2}/node_cache" "${TMP2}/node_env" "${TMP2}/nodes_index.txt"
	wt_ensure_webtest_cache_nodes_file "${ensure_webtest_cache_nodes_file}"
	;;
node_direct_refresh)
	refresh_node_direct_after_schema2_change
	;;
web_webtest)
	# 当用户进入插件，插件列表渲染好后开始调用本脚本进行webtest
	webtest_web
	;;
run_manual_batch)
	wt_start_foreground_batch
	;;
clear_webtest)
	if [ -f "/tmp/webtest.lock" ] || wt_single_test_is_running; then
		wt_http_response "busy"
		exit 0
	fi
	wt_http_response $1
	clear_webtest_results
	;;
cleanup_helpers)
	wt_runtime_cleanup
	rm -rf "${TMP2}" >/dev/null 2>&1
	;;
run_single_test)
	single_test_node "${WEBTEST_ACTION_ARG}" "1"
	;;
single_test)
	if ! wt_launch_single_test "${WEBTEST_ACTION_ARG}"; then
		wt_http_response "busy"
		exit 0
	fi
	wt_http_response $1
	;;
manual_webtest|ws_start_batch|group_webtest)
	if ! wt_lock_idle_test; then
		wt_http_response "busy"
		[ "$WEBTEST_ACTION" != ws_start_batch ] || echo XU6J03M6
		exit 0
	fi
	if [ "$WEBTEST_ACTION" = group_webtest ]; then
		_grp_ids_tmp="/tmp/webtest.group.ids.$$"
		if ! wt_expand_node_spec_to_file "${WEBTEST_ACTION_ARG}" "${_grp_ids_tmp}"; then
			rm -f "${_grp_ids_tmp}"
			wt_single_mutex_release
			wt_http_response "busy"
			exit 0
		fi
		WT_PARTIAL_BATCH=1
		WT_GROUP_TARGET_SPEC="${WEBTEST_ACTION_ARG}"
	fi
	ensure_latency_batch
	[ "$WEBTEST_ACTION" != ws_start_batch ] || dbus set ss_basic_latency_val=2 >/dev/null 2>&1
	wt_save_webtest_history
	if [ "$WEBTEST_ACTION" = group_webtest ]; then
		wt_prepare_partial_output_before_launch "${_grp_ids_tmp}"
		rm -f "${_grp_ids_tmp}"
	else
		wt_runtime_cleanup
		wt_reset_webtest_output
		rm -f "${WT_WEBTEST_BACKUP}"
	fi
	touch /tmp/webtest.lock || { wt_single_mutex_release; wt_http_response "busy"; exit 1; }
	(
		WT_CAN_HTTP_RESPONSE=0
		start_webtest
	) </dev/null >/dev/null 2>&1 237>&- &
	echo "$!" > "${WT_WEBTEST_PID_FILE}"
	wt_single_mutex_release
	wt_http_response "$1"
	[ "$WEBTEST_ACTION" != ws_start_batch ] || echo XU6J03M6
	;;
close_latency_test)
	wt_http_response $1
	disable_latency_feature
	;;
stop_webtest)
	wt_http_response $1
	wt_request_stop_batch
	;;
ws_stop_batch)
	wt_request_stop_batch
	echo XU6J03M6
	;;
ws_clear_cache)
	if [ -f "/tmp/webtest.lock" ] || wt_single_test_is_running; then
		echo busy
	else
		clear_webtest_results
		echo XU6J03M6
	fi
	;;
ws_close_latency)
	disable_latency_feature
	echo XU6J03M6
	;;
ws_single_test)
	if [ -z "${WEBTEST_ACTION_ARG}" ];then
		echo busy
		exit 0
	fi
	if wt_launch_single_test "${WEBTEST_ACTION_ARG}"; then
		echo XU6J03M6
	else
		echo busy
	fi
	;;
follow_webtest_ws)
	wt_follow_webtest_ws
	;;
follow_webtest_single_ws)
	wt_follow_webtest_single_ws "${WEBTEST_ACTION_ARG}"
	;;
0)
	wt_http_response $1
	set_latency_job
	;;
1)
	# webtest foreign url changed
	wt_http_response $1
	if [ "${ss_failover_enable}" == "1" ];then
		echo "${LOGTIME1} fancyss：切换国外web延迟检测地址为：${ss_basic_furl}" >>/tmp/upload/ssf_status.txt
	fi
	set_latency_job
	;;
2)
	# webtest china url changed
	wt_http_response $1
	if [ "${ss_failover_enable}" == "1" ];then
		echo "${LOGTIME1} fancyss：切换国内web延迟检测地址为：${ss_basic_curl}" >>/tmp/upload/ssc_status.txt
	fi
	set_latency_job
	;;
3)
	# webtest foreign + china url changed
	wt_http_response $1
	if [ "${ss_failover_enable}" == "1" ];then
		echo "${LOGTIME1} fancyss：切换国外web延迟检测地址为：${ss_basic_furl}" >>/tmp/upload/ssf_status.txt
		echo "${LOGTIME1} fancyss：切换国内web延迟检测地址为：${ss_basic_curl}" >>/tmp/upload/ssc_status.txt
	fi
	set_latency_job
	;;
esac
