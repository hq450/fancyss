#!/bin/sh

[ -z "${KSROOT}" ] && export KSROOT=/koolshare
[ -f "${KSROOT}/scripts/base.sh" ] && source ${KSROOT}/scripts/base.sh
[ -f "${KSROOT}/scripts/ss_node_common.sh" ] && source ${KSROOT}/scripts/ss_node_common.sh

eval $(dbus export ss_basic_)

FSS_SHUNT_RULES_DBUS_KEY="ss_basic_shunt_rules"
FSS_SHUNT_CUSTOM_PRESETS_DBUS_KEY="ss_basic_shunt_custom_presets"
FSS_SHUNT_DEFAULT_NODE_DBUS_KEY="ss_basic_shunt_default_node"
FSS_SHUNT_DEFAULT_NODE_IDENTITY_DBUS_KEY="ss_basic_shunt_default_node_identity"
FSS_SHUNT_RULE_TS_DBUS_KEY="ss_basic_shunt_rule_ts"
FSS_SHUNT_INGRESS_MODE_DBUS_KEY="ss_basic_shunt_ingress_mode"
FSS_SHUNT_RULE_BACKEND_DBUS_KEY="ss_basic_shunt_rule_backend"
FSS_SHUNT_MAX_RULES=16
FSS_SHUNT_MAX_TARGETS=8
FSS_SHUNT_DIRECT_TARGET="DIRECT"
FSS_SHUNT_REJECT_TARGET="REJECT"
FSS_SHUNT_RULES_FILE="${KSROOT}/configs/fancyss/node_shunt_rules.json"
fss_shunt_runtime_paths() {
	FSS_SHUNT_RUNTIME_DIR="$1"
	FSS_SHUNT_RUNTIME_RULE_DIR="${FSS_SHUNT_RUNTIME_DIR}/rules"
	FSS_SHUNT_RUNTIME_ACTIVE_FILE="${FSS_SHUNT_RUNTIME_DIR}/active_rules.tsv"
	FSS_SHUNT_RUNTIME_TARGET_FILE="${FSS_SHUNT_RUNTIME_DIR}/target_nodes.txt"
	FSS_SHUNT_RUNTIME_META_FILE="${FSS_SHUNT_RUNTIME_DIR}/runtime.meta"
	FSS_SHUNT_PROXY_META_FILE="${FSS_SHUNT_RUNTIME_DIR}/proxy.meta"
	FSS_SHUNT_RUNTIME_OUTBOUND_DIR="${FSS_SHUNT_RUNTIME_DIR}/outbounds"
	FSS_SHUNT_RUNTIME_ARTIFACT_DIR="${FSS_SHUNT_RUNTIME_DIR}/runtime_artifacts"
	FSS_SHUNT_HOT_STATE_FILE="${FSS_SHUNT_RUNTIME_DIR}/hot_reload_state.tsv"
}
fss_shunt_runtime_paths /tmp/fancyss_shunt
FSS_SHUNT_RUNTIME_ARTIFACT_LOCK="/tmp/fss_runtime_artifact_shunt.lock"
FSS_SHUNT_CACHE_STATE_DIR="/tmp/fancyss_cache_state"
FSS_SHUNT_RUNTIME_STATE_FILE="${FSS_SHUNT_CACHE_STATE_DIR}/shunt.state"
FSS_SHUNT_RUNTIME_PROXY_FILE="/tmp/ss_shunt_proxy.txt"
FSS_SHUNT_RUNTIME_CHNLIST_FILE="/tmp/chnlist.txt"
FSS_SHUNT_RUNTIME_GFWLIST_FILE="/tmp/gfwlist.txt"
FSS_SHUNT_RUNTIME_CHNROUTE4_FILE="/tmp/chnroute.txt"
FSS_SHUNT_RUNTIME_CHNROUTE6_FILE="/tmp/chnroute6.txt"
FSS_SHUNT_RULES_ROOT="${KSROOT}/ss/rules_ng2"
FSS_SHUNT_SITE_DIR="${FSS_SHUNT_RULES_ROOT}/site"
FSS_SHUNT_IP_DIR="${FSS_SHUNT_RULES_ROOT}/ip"
FSS_SHUNT_META_PRESETS_FILE="${FSS_SHUNT_RULES_ROOT}/meta/presets.json"
FSS_SHUNT_DAT_DIR="${FSS_SHUNT_RULES_ROOT}/dat"
FSS_SHUNT_GEOSITE_FILE="${FSS_SHUNT_DAT_DIR}/geosite.dat"
FSS_SHUNT_GEOIP_FILE="${FSS_SHUNT_DAT_DIR}/geoip.dat"
FSS_SHUNT_GEOTOOL_BIN="${KSROOT}/bin/geotool"
FSS_SHUNT_PRESET_CACHE_DIR="/tmp/fancyss_shunt_preset_cache"
FSS_SHUNT_WEBTEST_HELPER="${KSROOT}/scripts/ss_webtest.sh"
FSS_SCRIPT_DIR="${KSROOT}/scripts"

fss_shunt_log() {
	echo_date "$@"
}

fss_shunt_state_count_ids() {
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

fss_shunt_state_write() {
	local status="$1"
	local phase="$2"
	local reason="$3"
	local ids_file="$4"
	local message="$5"
	local target_count=""

	mkdir -p "${FSS_SHUNT_CACHE_STATE_DIR}" >/dev/null 2>&1 || return 1
	target_count="$(fss_shunt_state_count_ids "${ids_file}")"
	cat > "${FSS_SHUNT_RUNTIME_STATE_FILE}.tmp.$$" <<-EOF
		status=${status}
		phase=${phase}
		reason=${reason}
		pid=$$
		target_count=${target_count}
		message=${message}
		updated_at=$(date +%s)
	EOF
	mv -f "${FSS_SHUNT_RUNTIME_STATE_FILE}.tmp.$$" "${FSS_SHUNT_RUNTIME_STATE_FILE}"
}

fss_shunt_state_get() {
	local key="$1"

	[ -n "${key}" ] || return 1
	[ -f "${FSS_SHUNT_RUNTIME_STATE_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${FSS_SHUNT_RUNTIME_STATE_FILE}" | sed -n '1p'
}

fss_shunt_state_begin() {
	local reason="$1"
	local ids_file="$2"
	local message="$3"
	fss_shunt_state_write "building" "init" "${reason}" "${ids_file}" "${message}"
}

fss_shunt_state_phase() {
	local phase="$1"
	local reason="$2"
	local ids_file="$3"
	local message="$4"
	fss_shunt_state_write "building" "${phase}" "${reason}" "${ids_file}" "${message}"
}

fss_shunt_state_ready() {
	local reason="$1"
	local ids_file="$2"
	local message="$3"
	fss_shunt_state_write "ready" "done" "${reason}" "${ids_file}" "${message}"
}

fss_shunt_state_failed() {
	local reason="$1"
	local ids_file="$2"
	local message="$3"
	fss_shunt_state_write "failed" "failed" "${reason}" "${ids_file}" "${message}"
}

fss_shunt_runtime_artifact_lock_acquire() {
	local waited=0
	local owner_pid=""
	local owner_phase=""
	local owner_count=""

	while ! mkdir "${FSS_SHUNT_RUNTIME_ARTIFACT_LOCK}" 2>/dev/null
	do
		owner_pid="$(sed -n '1p' "${FSS_SHUNT_RUNTIME_ARTIFACT_LOCK}/pid" 2>/dev/null)"
		if [ -n "${owner_pid}" ] && kill -0 "${owner_pid}" 2>/dev/null; then
			owner_phase="$(fss_shunt_state_get "phase")"
			owner_count="$(fss_shunt_state_get "target_count")"
			[ $((waited % 2)) -eq 0 ] && fss_shunt_log "ℹ️节点运行产物正在由其它任务重建，当前阶段：${owner_phase:-unknown}，目标节点：${owner_count:-0}，已等待 ${waited}s。"
			[ "${waited}" -lt 60 ] || return 1
			sleep 1
			waited=$((waited + 1))
			continue
		fi
		rm -rf "${FSS_SHUNT_RUNTIME_ARTIFACT_LOCK}" >/dev/null 2>&1
	done
	echo "$$" > "${FSS_SHUNT_RUNTIME_ARTIFACT_LOCK}/pid"
}

fss_shunt_runtime_artifact_lock_release() {
	rm -rf "${FSS_SHUNT_RUNTIME_ARTIFACT_LOCK}" >/dev/null 2>&1
}

fss_shunt_mode_selected() {
	[ "${ss_basic_mode}" = "7" ]
}

fss_shunt_rules_enabled() {
	return 0
}

fss_shunt_cleanup_runtime() {
	fss_shunt_stop_runtime_artifact_helpers >/dev/null 2>&1 || true
	rm -rf "${FSS_SHUNT_RUNTIME_DIR}" >/dev/null 2>&1
	rm -f "${FSS_SHUNT_RUNTIME_PROXY_FILE}" >/dev/null 2>&1
	unset FSS_SHUNT_RUNTIME_READY FSS_SHUNT_RUNTIME_READY_KEY
}

fss_shunt_runtime_mode() {
	local mode="${ss_basic_shunt_ingress_mode}"

	[ -n "${mode}" ] || mode="$(dbus get ${FSS_SHUNT_INGRESS_MODE_DBUS_KEY})"
	case "${mode}" in
	5)
		echo "5"
		;;
	*)
		echo "2"
		;;
	esac
}

fss_shunt_effective_mode() {
	if fss_shunt_mode_selected; then
		echo "7"
	else
		echo "${ss_basic_mode}"
	fi
}

fss_shunt_rule_backend() {
	local backend="${ss_basic_shunt_rule_backend}"

	[ -n "${backend}" ] || backend="$(dbus get ${FSS_SHUNT_RULE_BACKEND_DBUS_KEY})"
	case "${backend}" in
	geodata|dat)
		echo "geodata"
		;;
	*)
		echo "text"
		;;
	esac
}

fss_shunt_pick_geotool() {
	if [ -x "${FSS_SHUNT_GEOTOOL_BIN}" ]; then
		echo "${FSS_SHUNT_GEOTOOL_BIN}"
		return 0
	fi
	if command -v geotool >/dev/null 2>&1; then
		command -v geotool
		return 0
	fi
	return 1
}

fss_shunt_dat_store_ready() {
	[ -s "${FSS_SHUNT_GEOSITE_FILE}" ] || return 1
	[ -s "${FSS_SHUNT_GEOIP_FILE}" ] || return 1
	fss_shunt_pick_geotool >/dev/null 2>&1
}

fss_shunt_geodata_ready() {
	[ "$(fss_shunt_rule_backend)" = "geodata" ] || return 1
	fss_shunt_dat_store_ready
}

fss_shunt_xray_asset_dir() {
	fss_shunt_geodata_ready || return 1
	printf '%s\n' "${FSS_SHUNT_DAT_DIR}"
}

fss_shunt_preset_asset_list() {
	local preset_id="$1"
	local family="$2"
	local jq_bin=""

	[ -n "${preset_id}" ] || return 1
	[ -n "${family}" ] || return 1
	[ -f "${FSS_SHUNT_META_PRESETS_FILE}" ] || return 1
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || return 1
	"${jq_bin}" -r --arg id "${preset_id}" --arg family "${family}" '
		.[]?
		| select((.id // "") == $id)
		| .[$family][]?
	' "${FSS_SHUNT_META_PRESETS_FILE}" 2>/dev/null
}

fss_shunt_join_csv() {
	local first=1
	local item=""

	while IFS= read -r item
	do
		[ -n "${item}" ] || continue
		if [ "${first}" = "1" ]; then
			first=0
			printf '%s' "${item}"
		else
			printf ',%s' "${item}"
		fi
	done
}

fss_shunt_export_site_assets() {
	local assets_csv="$1"
	local out_file="$2"
	local geotool_bin=""
	local asset_id=""

	[ -n "${out_file}" ] || return 1
	: > "${out_file}"
	[ -n "${assets_csv}" ] || return 0
	if fss_shunt_dat_store_ready; then
		geotool_bin="$(fss_shunt_pick_geotool)" || return 1
		"${geotool_bin}" export -i "${FSS_SHUNT_GEOSITE_FILE}" -c "${assets_csv}" -o "${out_file}" >/dev/null 2>&1 || return 1
		sort -u "${out_file}" -o "${out_file}" 2>/dev/null || true
		return 0
	fi
	printf '%s' "${assets_csv}" | tr ',' '\n' | while IFS= read -r asset_id
	do
		[ -n "${asset_id}" ] || continue
		[ -f "${FSS_SHUNT_SITE_DIR}/${asset_id}.txt" ] || continue
		cat "${FSS_SHUNT_SITE_DIR}/${asset_id}.txt"
	done | awk '!seen[$0]++' > "${out_file}"
}

fss_shunt_export_ip_assets() {
	local assets_csv="$1"
	local out_file="$2"
	local geotool_bin=""
	local asset_id=""

	[ -n "${out_file}" ] || return 1
	: > "${out_file}"
	[ -n "${assets_csv}" ] || return 0
	if fss_shunt_dat_store_ready; then
		geotool_bin="$(fss_shunt_pick_geotool)" || return 1
		"${geotool_bin}" geoip-export -i "${FSS_SHUNT_GEOIP_FILE}" -c "${assets_csv}" -o "${out_file}" >/dev/null 2>&1 || return 1
		sort -u "${out_file}" -o "${out_file}" 2>/dev/null || true
		return 0
	fi
	printf '%s' "${assets_csv}" | tr ',' '\n' | while IFS= read -r asset_id
	do
		[ -n "${asset_id}" ] || continue
		[ -f "${FSS_SHUNT_IP_DIR}/${asset_id}.txt" ] || continue
		cat "${FSS_SHUNT_IP_DIR}/${asset_id}.txt"
	done | awk '!seen[$0]++' > "${out_file}"
}

fss_shunt_batch_export_assets() {
	local site_assets_csv="$1"
	local domain_file="$2"
	local ip_assets_csv="$3"
	local ip_file="$4"
	local geotool_bin=""
	local plan_file="${domain_file}.plan.$$"

	[ -n "${domain_file}" ] || return 1
	[ -n "${ip_file}" ] || return 1
	fss_shunt_dat_store_ready || return 1
	geotool_bin="$(fss_shunt_pick_geotool)" || return 1

	: > "${plan_file}" || return 1
	if [ -n "${site_assets_csv}" ]; then
		printf 'site|raw|%s|%s\n' "${site_assets_csv}" "${domain_file}" >> "${plan_file}"
	fi
	if [ -n "${ip_assets_csv}" ]; then
		printf 'ip|cidr|%s|%s\n' "${ip_assets_csv}" "${ip_file}" >> "${plan_file}"
	fi

	if [ ! -s "${plan_file}" ]; then
		rm -f "${plan_file}"
		return 1
	fi

	"${geotool_bin}" batch-export \
		--geosite "${FSS_SHUNT_GEOSITE_FILE}" \
		--geoip "${FSS_SHUNT_GEOIP_FILE}" \
		--plan "${plan_file}" >/dev/null 2>&1
	local ret=$?
	rm -f "${plan_file}"
	return "${ret}"
}

fss_shunt_preset_assets_csv() {
	local preset_id="$1"
	local family="$2"

	fss_shunt_preset_asset_list "${preset_id}" "${family}" 2>/dev/null | fss_shunt_join_csv
}

fss_shunt_custom_presets_json() {
	local raw_b64="${ss_basic_shunt_custom_presets}"
	local decoded=""
	local jq_bin=""

	[ -n "${raw_b64}" ] || raw_b64="$(dbus get ${FSS_SHUNT_CUSTOM_PRESETS_DBUS_KEY})"
	[ -n "${raw_b64}" ] || {
		echo '[]'
		return 0
	}
	decoded="$(fss_b64_decode "${raw_b64}" 2>/dev/null)"
	[ -n "${decoded}" ] || {
		echo '[]'
		return 0
	}
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || {
		echo '[]'
		return 0
	}
	printf '%s' "${decoded}" | "${jq_bin}" -c '.' 2>/dev/null || echo '[]'
}

fss_shunt_custom_preset_get() {
	local preset_id="$1"
	local field="$2"
	local jq_bin=""
	local json=""

	[ -n "${preset_id}" ] || return 1
	[ -n "${field}" ] || return 1
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || return 1
	json="$(fss_shunt_custom_presets_json)"
	printf '%s' "${json}" | "${jq_bin}" -r --arg id "${preset_id}" --arg field "${field}" '
		.[]?
		| select((.id // "") == $id)
		| .[$field] // empty
	' 2>/dev/null | sed -n '1p'
}

fss_shunt_is_custom_preset() {
	local preset_id="$1"
	local raw_b64="${ss_basic_shunt_custom_presets}"
	local decoded=""
	local jq_bin=""
	local ids=""

	[ -n "${preset_id}" ] || return 1
	[ -n "${raw_b64}" ] || raw_b64="$(dbus get ${FSS_SHUNT_CUSTOM_PRESETS_DBUS_KEY})"
	case "${raw_b64}" in
	""|"W10="|"W10")
		return 1
		;;
	esac
	if [ "${FSS_SHUNT_CUSTOM_PRESET_IDS_B64:-}" != "${raw_b64}" ]; then
		FSS_SHUNT_CUSTOM_PRESET_IDS_B64="${raw_b64}"
		FSS_SHUNT_CUSTOM_PRESET_IDS_CACHE=""
		decoded="$(fss_b64_decode "${raw_b64}" 2>/dev/null)"
		jq_bin="$(fss_pick_jq_bin)"
		if [ -n "${decoded}" ] && [ -n "${jq_bin}" ]; then
			ids="$(printf '%s' "${decoded}" | "${jq_bin}" -r '.[]? | .id // empty' 2>/dev/null | tr '\n' ' ')"
			FSS_SHUNT_CUSTOM_PRESET_IDS_CACHE=" ${ids} "
		fi
	fi
	case "${FSS_SHUNT_CUSTOM_PRESET_IDS_CACHE:-}" in
	*" ${preset_id} "*)
		return 0
		;;
	*)
		return 1
		;;
	esac
}

fss_shunt_custom_domain_to_tokens() {
	awk '
		function normalize(line, lower, prefix, value, token) {
			gsub(/\r/, "", line)
			sub(/#.*/, "", line)
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
			if (line == "") return ""
			lower = tolower(line)
			prefix = "domain"
			value = lower
			if (lower ~ /^domain,/) {
				prefix = "full"
				value = substr(lower, 8)
			} else if (lower ~ /^domain-suffix,/) {
				prefix = "domain"
				value = substr(lower, 15)
			} else if (lower ~ /^domain-keyword,/) {
				prefix = "keyword"
				value = substr(lower, 16)
			} else if (lower ~ /^full:/) {
				prefix = "full"
				value = substr(lower, 6)
			} else if (lower ~ /^domain:/) {
				prefix = "domain"
				value = substr(lower, 8)
			} else if (lower ~ /^keyword:/) {
				prefix = "keyword"
				value = substr(lower, 9)
			}
			gsub(/^[*.]+/, "", value)
			gsub(/[[:space:]]+$/, "", value)
			if (value == "") return ""
			if (prefix == "keyword") {
				if (value !~ /^[a-z0-9._-]+$/) return ""
			} else {
				if (value !~ /^[a-z0-9._-]+(\.[a-z0-9._-]+)+$/) return ""
			}
			return prefix ":" value
		}
		{
			token = normalize($0)
			if (token == "" || seen[token]++) next
			print token
		}
	'
}

fss_shunt_custom_ip_to_tokens() {
	awk -v ip_file="$1" '
		function valid_cidr(value) {
			return value ~ /^[0-9]{1,3}(\.[0-9]{1,3}){3}(\/[0-9]{1,2})?$/ || value ~ /^[0-9a-f:]+\/[0-9]{1,3}$/
		}
		{
			line = $0
			gsub(/\r/, "", line)
			sub(/#.*/, "", line)
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
			line = tolower(line)
			if (line == "") next
			if (line ~ /^ip-cidr:/) line = substr(line, 9)
			if (valid_cidr(line) && !seen[line]++) print line > ip_file
		}
	'
}

fss_shunt_rules_json() {
	local rules_b64="${ss_basic_shunt_rules}"
	local decoded=""
	local jq_bin=""

	[ -n "${rules_b64}" ] || rules_b64="$(dbus get ${FSS_SHUNT_RULES_DBUS_KEY})"
	[ -n "${rules_b64}" ] || {
		echo '[]'
		return 0
	}
	decoded="$(fss_b64_decode "${rules_b64}" 2>/dev/null)"
	[ -n "${decoded}" ] || {
		echo '[]'
		return 0
	}
	jq_bin="$(fss_pick_jq_bin)"
	if [ -n "${jq_bin}" ]; then
		printf '%s' "${decoded}" | "${jq_bin}" -c '.' 2>/dev/null || echo '[]'
	else
		echo '[]'
	fi
}

# A successful save confirms the numeric target still denotes the edited node.
# Refresh its shadow even when it contains the old, truncated-MD5 identity.
fss_shunt_needs_identity_sync() {
	[ -z "$2" ] && return 0
	case " $3 " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

fss_shunt_sync_identity_shadows() {
	if type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound; then return 0; fi
	local saved_ids="${1:-}"
	local json=""
	local jq_bin=""
	local default_target=""
	local default_identity=""
	local new_default_identity=""
	local new_json=""
	local rows="" updates="" idx="" target_id="" target_identity="" resolved_identity=""

	json="$(fss_shunt_rules_json)"
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || return 0
	rows="$(printf '%s' "${json}" | "${jq_bin}" -r '
		to_entries[] | [(.key | tostring), (.value.target_node_id // "" | tostring), (.value.target_node_identity // "" | tostring)] | join("|")
	' 2>/dev/null || true)"
	if [ -n "${rows}" ]; then
		local _nl="
"
		while IFS='|' read -r idx target_id target_identity; do
			[ -n "${idx}" ] || continue
			if fss_shunt_target_is_direct "${target_id}" || fss_shunt_target_is_reject "${target_id}"; then
				if [ -n "${target_identity}" ]; then
					updates="${updates}${updates:+${_nl}}${idx}|"
				fi
				continue
			fi
			if [ -n "${target_id}" ] && fss_shunt_target_is_proxy_node "${target_id}" && fss_shunt_needs_identity_sync "$target_id" "$target_identity" "$saved_ids"; then
				resolved_identity="$(fss_get_node_identity_by_id "${target_id}" 2>/dev/null)"
				if [ -n "${resolved_identity}" ] && [ "${resolved_identity}" != "${target_identity}" ]; then
					updates="${updates}${updates:+${_nl}}${idx}|${resolved_identity}"
				fi
			fi
		done <<-EOF
		${rows}
		EOF
	fi
	if [ -n "${updates}" ]; then
		new_json="$(printf '%s' "${json}" | "${jq_bin}" -c --arg updates "${updates}" '
			($updates | split("\n") | map(select(length > 0) | split("|")) | map({key: .[0], value: (.[1:] | join("|"))}) | from_entries) as $u
			| to_entries | map(if ($u[(.key | tostring)] != null) then .value.target_node_identity = $u[(.key | tostring)] else .value end)
		' 2>/dev/null || true)"
		[ -n "${new_json}" ] || new_json="${json}"
		if [ "${new_json}" != "${json}" ]; then
			dbus set ${FSS_SHUNT_RULES_DBUS_KEY}="$(fss_b64_encode "${new_json}")"
			fss_shunt_write_rules_mirror "${new_json}" >/dev/null 2>&1 || true
		fi
	fi

	default_target="${ss_basic_shunt_default_node}"
	[ -n "${default_target}" ] || default_target="$(dbus get ${FSS_SHUNT_DEFAULT_NODE_DBUS_KEY})"
	default_identity="$(dbus get ${FSS_SHUNT_DEFAULT_NODE_IDENTITY_DBUS_KEY})"
	if fss_shunt_target_is_direct "${default_target}" || fss_shunt_target_is_reject "${default_target}"; then
		[ -n "${default_identity}" ] && dbus set ${FSS_SHUNT_DEFAULT_NODE_IDENTITY_DBUS_KEY}=""
	elif [ -n "${default_target}" ] && fss_shunt_target_is_proxy_node "${default_target}" && fss_shunt_needs_identity_sync "$default_target" "$default_identity" "$saved_ids"; then
		new_default_identity="$(fss_get_node_identity_by_id "${default_target}" 2>/dev/null)"
		[ -n "${new_default_identity}" ] && [ "$new_default_identity" != "$default_identity" ] && dbus set ${FSS_SHUNT_DEFAULT_NODE_IDENTITY_DBUS_KEY}="${new_default_identity}"
	fi
}

fss_shunt_resolve_target_id() {
	local target_id="$1"
	local target_identity="$2"
	local mapped=""

	if fss_shunt_target_is_direct "${target_id}"; then
		echo "${FSS_SHUNT_DIRECT_TARGET}"
		return 0
	fi
	if fss_shunt_target_is_reject "${target_id}"; then
		echo "${FSS_SHUNT_REJECT_TARGET}"
		return 0
	fi
	if [ -n "${target_id}" ] && fss_shunt_target_is_proxy_node "${target_id}" &&
		{ [ -z "$target_identity" ] || [ "$target_identity" = "$(fss_get_node_identity_by_id "$target_id")" ]; }; then
		echo "${target_id}"
		return 0
	fi
	if [ -n "${target_identity}" ]; then
		mapped="$(fss_find_node_id_by_identity "${target_identity}" 2>/dev/null)"
		if [ -n "${mapped}" ] && fss_shunt_target_is_proxy_node "${mapped}"; then
			echo "${mapped}"
			return 0
		fi
	fi
	return 1
}

fss_shunt_rules_json_resolved() {
	local json=""
	local jq_bin=""
	local rows="" updates="" idx="" target_id="" target_identity="" resolved=""

	[ "${FSS_NODE_READONLY:-0}" = 1 ] || fss_shunt_sync_identity_shadows >/dev/null 2>&1 || true
	json="$(fss_shunt_rules_json)"
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || {
		echo '[]'
		return 0
	}
	rows="$(printf '%s' "${json}" | "${jq_bin}" -r '
		to_entries[] | [(.key | tostring), (.value.target_node_id // "" | tostring), (.value.target_node_identity // "" | tostring)] | join("|")
	' 2>/dev/null || true)"
	if [ -n "${rows}" ]; then
		local _nl="
"
		while IFS='|' read -r idx target_id target_identity; do
			[ -n "${idx}" ] || continue
			resolved=$(fss_shunt_resolve_target_id "${target_id}" "${target_identity}" 2>/dev/null) || resolved="${target_id}"
			if [ "${resolved}" != "${target_id}" ]; then
				updates="${updates}${updates:+${_nl}}${idx}|${resolved}"
			fi
		done <<-EOF
		${rows}
		EOF
	fi
	if [ -z "${updates}" ]; then
		printf '%s\n' "${json}"
		return 0
	fi
	printf '%s' "${json}" | "${jq_bin}" -c --arg updates "${updates}" '
		($updates | split("\n") | map(select(length > 0) | split("|")) | map({key: .[0], value: (.[1:] | join("|"))}) | from_entries) as $u
		| to_entries | map(if ($u[(.key | tostring)] != null) then .value.target_node_id = $u[(.key | tostring)] else .value end)
	' 2>/dev/null || printf '%s\n' "${json}"
}

fss_shunt_write_rules_mirror() {
	local json="$1"
	local dir="${FSS_SHUNT_RULES_FILE%/*}"

	mkdir -p "${dir}" >/dev/null 2>&1 || return 1
	printf '%s\n' "${json}" > "${FSS_SHUNT_RULES_FILE}"
}

fss_shunt_get_node_index_fields() {
	local node_id="$1"
	local line=""
	local line_rest=""
	local node_type=""
	local ss_obfs=""
	local is_retired="0"

	[ -n "${node_id}" ] || return 1
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 1
	[ -s "${FSS_NODE_JSON_INDEX_FILE}" ] || return 1
	line="$(grep -m1 "^${node_id}|" "${FSS_NODE_JSON_INDEX_FILE}" 2>/dev/null)" || return 1
	[ -n "${line}" ] || return 1
	case "${line}" in
		*"|retired") is_retired="1" ;;
	esac
	line_rest="${line#*|}"
	node_type="${line_rest%%|*}"
	line_rest="${line_rest#*|}"
	ss_obfs="${line_rest%%|*}"
	node_type="${node_type#0}"
	[ -n "${node_type}" ] || node_type="0"
	printf '%s|%s|%s\n' "${node_type}" "${ss_obfs}" "${is_retired}"
}

fss_shunt_node_has_static_cfg_err() {
	local node_id="$1"
	local node_type="$2"
	local p="xray" ai="" uj="" jb64=""
	local nt_bin="" nt_out="" qfields="" line="" k="" v=""
	local f_server="" f_hy2_server="" f_net="" f_kcp="" f_seed="" f_flow="" f_sec="" f_enc=""
	case "${node_type}" in
	3) p="v2ray" ;;
	4) p="xray" ;;
	5|8) ;;
	*) return 1 ;;
	esac
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] && nt_bin="$(fss_pick_node_tool 2>/dev/null)"; then
		case "${node_type}" in
		5) qfields="server trojan_ai" ;;
		8) qfields="hy2_server hy2_ai" ;;
		3) qfields="v2ray_use_json v2ray_network v2ray_headtype_kcp v2ray_kcp_seed v2ray_flow v2ray_network_security v2ray_network_security_ai server" ;;
		4) qfields="xray_use_json xray_network xray_headtype_kcp xray_kcp_seed xray_flow xray_network_security xray_network_security_ai server xray_encryption" ;;
		esac
		nt_out="$("${nt_bin}" current-env --ids "${node_id}" --fields "${qfields}" 2>/dev/null || true)"
		if [ -n "${nt_out}" ]; then
			while IFS= read -r line; do
				case "${line}" in
				export\ ss_basic_*=*)
					k="${line#export ss_basic_}"
					v="${k#*=}"
					k="${k%%=*}"
					v="${v#\'}"
					v="${v%\'}"
					case "${k}" in
					server) f_server="${v}" ;;
					hy2_server) f_hy2_server="${v}" ;;
					trojan_ai|hy2_ai|v2ray_network_security_ai|xray_network_security_ai) ai="${v}" ;;
					v2ray_use_json|xray_use_json) uj="${v}" ;;
					v2ray_network|xray_network) f_net="${v}" ;;
					v2ray_headtype_kcp|xray_headtype_kcp) f_kcp="${v}" ;;
					v2ray_kcp_seed|xray_kcp_seed) f_seed="${v}" ;;
					v2ray_flow|xray_flow) f_flow="${v}" ;;
					v2ray_network_security|xray_network_security) f_sec="${v}" ;;
					xray_encryption) f_enc="${v}" ;;
					esac
					;;
				esac
			done <<-EOF_NT_ERR
${nt_out}
EOF_NT_ERR
			case "${node_type}" in
			5)
				fss_xray_form_transport_issue "" "" "" "" "" "5" "${f_server}" "" "${ai}" >/dev/null
				return $?
				;;
			8)
				fss_xray_form_transport_issue "" "" "" "" "" "8" "${f_hy2_server}" "" "${ai}" >/dev/null
				return $?
				;;
			esac
			if [ "${uj}" = "1" ]; then
				jb64="$(fss_get_node_field_plain "${node_id}" "${p}_json" 2>/dev/null)"
				[ -n "${jb64}" ] && fss_json_field_has_allow_insecure "${jb64}" && return 0
				return 1
			fi
			if [ "${node_type}" = "4" ] && [ "${f_net}" = "xhttp" ]; then
				local _sxextra="$(fss_get_node_field_plain "${node_id}" xray_xhttp_extra 2>/dev/null)"
				[ -n "${_sxextra}" ] && printf '%s' "${_sxextra}" | grep -Eq '"allowInsecure"[[:space:]]*:[[:space:]]*true' && return 0
			fi
			fss_xray_form_transport_issue \
				"${f_net}" "${f_kcp}" "${f_seed}" "${f_flow}" "${f_sec}" \
				"${node_type}" "${f_server}" "${f_enc}" "${ai}" >/dev/null
			return $?
		fi
	fi
	case "${node_type}" in
	5)
		fss_xray_form_transport_issue "" "" "" "" "" "5" "$(fss_get_node_field_plain "${node_id}" server 2>/dev/null)" "" "$(fss_get_node_field_plain "${node_id}" trojan_ai 2>/dev/null)" >/dev/null
		return $?
		;;
	8)
		fss_xray_form_transport_issue "" "" "" "" "" "8" "$(fss_get_node_field_plain "${node_id}" hy2_server 2>/dev/null)" "" "$(fss_get_node_field_plain "${node_id}" hy2_ai 2>/dev/null)" >/dev/null
		return $?
		;;
	esac
	uj="$(fss_get_node_field_plain "${node_id}" "${p}_use_json" 2>/dev/null)"
	if [ "${uj}" = "1" ]; then
		jb64="$(fss_get_node_field_plain "${node_id}" "${p}_json" 2>/dev/null)"
		[ -n "${jb64}" ] && fss_json_field_has_allow_insecure "${jb64}" && return 0
		return 1
	fi
	ai="$(fss_get_node_field_plain "${node_id}" "${p}_network_security_ai" 2>/dev/null)"
	if [ "${node_type}" = "4" ] && [ "$(fss_get_node_field_plain "${node_id}" xray_network 2>/dev/null)" = "xhttp" ]; then
		local _sxextra2="$(fss_get_node_field_plain "${node_id}" xray_xhttp_extra 2>/dev/null)"
		[ -n "${_sxextra2}" ] && printf '%s' "${_sxextra2}" | grep -Eq '"allowInsecure"[[:space:]]*:[[:space:]]*true' && return 0
	fi
	fss_xray_form_transport_issue \
		"$(fss_get_node_field_plain "${node_id}" "${p}_network" 2>/dev/null)" \
		"$(fss_get_node_field_plain "${node_id}" "${p}_headtype_kcp" 2>/dev/null)" \
		"$(fss_get_node_field_plain "${node_id}" "${p}_kcp_seed" 2>/dev/null)" \
		"$(fss_get_node_field_plain "${node_id}" "${p}_flow" 2>/dev/null)" \
		"$(fss_get_node_field_plain "${node_id}" "${p}_network_security" 2>/dev/null)" \
		"${node_type}" \
		"$(fss_get_node_field_plain "${node_id}" server 2>/dev/null)" \
		"$(fss_get_node_field_plain "${node_id}" xray_encryption 2>/dev/null)" \
		"${ai}" >/dev/null
}

fss_shunt_get_node_support_fields_native() {
	local node_id="$1"
	local node_tool=""
	local node_meta=""
	local line=""
	local node_type=""
	local ss_obfs=""

	[ -n "${node_id}" ] || return 1
	node_tool="$(fss_pick_node_tool 2>/dev/null)" || return 1
	node_meta="$("${node_tool}" current-env --ids "${node_id}" --fields "type ss_obfs" 2>/dev/null)" || return 1
	while IFS= read -r line
	do
		case "${line}" in
		export\ ss_basic_type=*)
			node_type="${line#export ss_basic_type=}"
			node_type="${node_type#\'}"
			node_type="${node_type%\'}"
			;;
		export\ ss_basic_ss_obfs=*)
			ss_obfs="${line#export ss_basic_ss_obfs=}"
			ss_obfs="${ss_obfs#\'}"
			ss_obfs="${ss_obfs%\'}"
			;;
		esac
	done <<EOF
${node_meta}
EOF
	[ -n "${node_type}" ] || return 1
	printf '%s|%s|0\n' "${node_type}" "${ss_obfs}"
}

fss_shunt_preload_supported_nodes() {
	local ids_csv=""
	local id=""
	local node_tool=""
	local jq_bin=""
	local ok_ids=""

	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	for id in "$@"; do
		case "${id}" in ''|*[!0-9]*) continue ;; esac
		case " ${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} " in *" ${id} "*) continue ;; esac
		case ",${ids_csv}," in *",${id},"*) continue ;; esac
		ids_csv="${ids_csv:+${ids_csv},}${id}"
	done
	[ -n "${ids_csv}" ] || return 0
	node_tool="$(fss_pick_node_tool 2>/dev/null)" || return 0
	jq_bin="$(fss_pick_jq_bin 2>/dev/null)" || return 0
	ok_ids="$("${node_tool}" node2json --ids "${ids_csv}" --format jsonl 2>/dev/null | "${jq_bin}" -r \
		--arg has_ssr "$([ -x /koolshare/bin/rss-local ] && echo 1 || echo 0)" \
		--arg has_tuic "$([ -x /koolshare/bin/tuic-client ] && echo 1 || echo 0)" \
		--arg has_anytls "$([ -x /koolshare/bin/anytls-zig ] && echo 1 || echo 0)" "${FSS_XRAY_RETIRED_JQ}"'
		(._id // .id // "" | tostring) as $id
		| (.type // "" | tostring) as $t
		| (.ss_obfs // "" | tostring) as $o
		| select($id != "")
		| select(retired_transport | not)
		| select(
			$t == "3" or $t == "4" or $t == "5" or $t == "8" or $t == "10"
			or ($t == "9" and $has_anytls == "1")
			or ($t == "1" and $has_ssr == "1")
			or ($t == "7" and $has_tuic == "1")
			or ($t == "0" and ($o == "" or $o == "0" or $o == "http"))
		)
		| $id
	' 2>/dev/null | tr '\n' ' ')"
	if [ -n "${ok_ids}" ]; then
		FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${ok_ids}"
	fi
}

fss_shunt_node_supported() {
	local node_id="$1"
	local node_type=""
	local ss_obfs=""
	local node_json=""
	local schema=""
	local cache_fields=""
	local is_retired="0"
	local used_index="0"

	[ -n "${node_id}" ] || return 1
	case " ${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} " in
	*" ${node_id} "*)
		return 0
		;;
	esac
	schema="$(fss_detect_storage_schema 2>/dev/null)"
	if [ "${schema}" = "2" ]; then
		cache_fields="$(fss_shunt_get_node_index_fields "${node_id}" 2>/dev/null)"
		if [ -n "${cache_fields}" ]; then
			used_index="1"
		else
			cache_fields="$(fss_shunt_get_node_support_fields_native "${node_id}" 2>/dev/null)"
		fi
		if [ -n "${cache_fields}" ]; then
			node_type="${cache_fields%%|*}"
			cache_fields="${cache_fields#*|}"
			ss_obfs="${cache_fields%%|*}"
			is_retired="${cache_fields#*|}"
		else
			node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null)" || return 1
			node_type="$(printf '%s' "${node_json}" | sed -n 's/.*"type"[[:space:]]*:[[:space:]]*"\{0,1\}\([0-9][0-9]*\)"\{0,1\}.*/\1/p' | sed -n '1p')"
			ss_obfs="$(printf '%s' "${node_json}" | sed -n 's/.*"ss_obfs"[[:space:]]*:[[:space:]]*"\{0,1\}\([^",}]*\)"\{0,1\}.*/\1/p' | sed -n '1p')"
		fi
	else
		node_type="$(fss_get_node_field_plain "${node_id}" type)"
	fi
	if [ "${is_retired}" = "1" ]; then
		return 1
	fi
	case "${node_type}" in
	0)
		if [ "${schema}" != "2" ]; then
			ss_obfs="$(fss_get_node_field_plain "${node_id}" ss_obfs)"
		fi
		if [ -z "${ss_obfs}" ] || [ "${ss_obfs}" = "0" ] || [ "${ss_obfs}" = "http" ]; then
			FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${node_id}"
			return 0
		fi
		return 1
		;;
	1)
		if [ -x "/koolshare/bin/rss-local" ]; then
			FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${node_id}"
			return 0
		fi
		return 1
		;;
	3|4|5|8)
		if fss_shunt_node_has_static_cfg_err "${node_id}" "${node_type}"; then
			return 1
		fi
		FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${node_id}"
		return 0
		;;
	7)
		if [ -x "/koolshare/bin/tuic-client" ]; then
			FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${node_id}"
			return 0
		fi
		return 1
		;;
	9)
		if [ -x "/koolshare/bin/anytls-zig" ]; then
			FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${node_id}"
			return 0
		fi
		return 1
		;;
	10)
		if fss_chain_resolve_pair "${node_id}" 2>/dev/null && \
			fss_chain_validate_pair "${FSS_CHAIN_RESOLVED_RELAY_ID}" "${FSS_CHAIN_RESOLVED_LANDING_ID}" 0 >/dev/null 2>&1; then
			FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${node_id}"
			return 0
		fi
		return 1
		;;
	*)
		return 1
		;;
	esac
}

fss_shunt_target_is_direct() {
	case "${1:-}" in
	[Dd][Ii][Rr][Ee][Cc][Tt])
		return 0
		;;
	*)
		return 1
		;;
	esac
}

fss_shunt_target_is_reject() {
	case "${1:-}" in
	[Rr][Ee][Jj][Ee][Cc][Tt])
		return 0
		;;
	*)
		return 1
		;;
	esac
}

fss_shunt_target_is_special() {
	local target="$1"

	fss_shunt_target_is_direct "${target}" || fss_shunt_target_is_reject "${target}"
}

fss_shunt_target_is_proxy_node() {
	local target="$1"

	[ -n "${target}" ] || return 1
	fss_shunt_target_is_special "${target}" && return 1
	fss_shunt_node_supported "${target}"
}

fss_shunt_target_outbound_tag() {
	local target="$1"

	if fss_shunt_target_is_direct "${target}"; then
		echo "direct"
	elif fss_shunt_target_is_reject "${target}"; then
		echo "reject"
	else
		echo "proxy${target}"
	fi
}

fss_shunt_get_first_rule_target_id() {
	local json=""
	local jq_bin=""

	json="$(fss_shunt_rules_json_resolved)"
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || return 1
	printf '%s' "${json}" | "${jq_bin}" -r '.[]? | select((.enabled // 1 | tostring) != "0") | (.target_node_id // "" | tostring)' 2>/dev/null | while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		fss_shunt_target_is_proxy_node "${node_id}" || continue
		echo "${node_id}"
		break
	done | sed -n '1p'
}

fss_shunt_get_active_rule_count() {
	local json=""
	local jq_bin=""
	local count=""

	json="$(fss_shunt_rules_json_resolved)"
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || {
		echo "0"
		return 0
	}
	count="$(printf '%s' "${json}" | "${jq_bin}" -r '[.[]? | select((.enabled // 1 | tostring) != "0") | select((.target_node_id // "" | tostring) != "")] | length' 2>/dev/null)"
	printf '%s\n' "${count:-0}"
}

fss_shunt_get_configured_default_target() {
	local target="${ss_basic_shunt_default_node}"
	local target_identity=""
	local mapped=""

	[ -n "${target}" ] || target="$(dbus get ${FSS_SHUNT_DEFAULT_NODE_DBUS_KEY})"
	target_identity="$(dbus get ${FSS_SHUNT_DEFAULT_NODE_IDENTITY_DBUS_KEY})"
	[ -n "${target}${target_identity}" ] || return 1
	if fss_shunt_target_is_direct "${target}"; then
		echo "${FSS_SHUNT_DIRECT_TARGET}"
		return 0
	fi
	fss_shunt_target_is_reject "${target}" && return 1
	if [ -z "$target_identity" ] && printf '%s' "$target" | grep -Eq '^[0-9]+$'; then
		echo "$target"
		return 0
	fi
	fss_shunt_resolve_target_id "$target" "$target_identity"
}

fss_shunt_get_effective_default_target() {
	local target="${1:-}"
	local rule_count=0

	[ -n "${target}" ] || target="$(fss_shunt_get_configured_default_target 2>/dev/null)"
	if fss_shunt_target_is_direct "${target}"; then
		rule_count="$(fss_shunt_get_active_rule_count)"
		[ -n "${rule_count}" ] || rule_count=0
		if [ "${rule_count}" -gt 0 ]; then
			echo "${FSS_SHUNT_DIRECT_TARGET}"
			return 0
		fi
		target=""
	fi
	if [ -z "$target" ] && [ -n "${fss_trial_node:-}" ] && fss_shunt_target_is_proxy_node "${fss_trial_node}"; then
		echo "${fss_trial_node}"
		return 0
	fi
	if [ -n "${target}" ] && fss_shunt_target_is_proxy_node "${target}"; then
		echo "${target}"
		return 0
	fi
	fss_shunt_get_default_node_id
}

fss_shunt_get_current_node_id() {
	local node_id=""

	if type fss_resolve_current_node_id >/dev/null 2>&1; then
		fss_resolve_current_node_id >/dev/null 2>&1 || true
		node_id="${FSS_CURRENT_NODE_ID_RESULT}"
	else
		node_id="$(fss_get_current_node_id)"
	fi
	if [ -n "${node_id}" ] && fss_shunt_target_is_proxy_node "${node_id}"; then
		echo "${node_id}"
		return 0
	fi
	return 1
}

fss_shunt_resolve_default_node_id() {
	local node_id="$1"
	FSS_SHUNT_DEFAULT_NODE_ID_PICK=""

	if [ -n "${node_id}" ]; then
		if fss_shunt_target_is_proxy_node "${node_id}"; then
			FSS_SHUNT_DEFAULT_NODE_ID_PICK="${node_id}"
			return 0
		fi
	else
		node_id="$(fss_shunt_get_current_node_id 2>/dev/null)"
		if [ -n "${node_id}" ]; then
			FSS_SHUNT_DEFAULT_NODE_ID_PICK="${node_id}"
			FSS_SHUNT_NODE_SUPPORTED_CACHE="${FSS_SHUNT_NODE_SUPPORTED_CACHE:-} ${node_id}"
			return 0
		fi
	fi
	node_id="$(fss_shunt_get_configured_default_target 2>/dev/null)"
	if [ -n "${node_id}" ] && fss_shunt_target_is_proxy_node "${node_id}"; then
		FSS_SHUNT_DEFAULT_NODE_ID_PICK="${node_id}"
		return 0
	fi
	node_id="$(fss_shunt_get_first_rule_target_id)"
	if [ -n "${node_id}" ] && fss_shunt_target_is_proxy_node "${node_id}"; then
		FSS_SHUNT_DEFAULT_NODE_ID_PICK="${node_id}"
		return 0
	fi
	node_id="$(
		fss_list_node_ids | while read -r node_id
		do
			[ -n "${node_id}" ] || continue
			if fss_shunt_target_is_proxy_node "${node_id}"; then
				echo "${node_id}"
				break
			fi
		done | sed -n '1p'
	)"
	FSS_SHUNT_DEFAULT_NODE_ID_PICK="${node_id}"
	[ -n "${FSS_SHUNT_DEFAULT_NODE_ID_PICK}" ]
}

fss_shunt_get_default_node_id() {
	fss_shunt_resolve_default_node_id "$@" || return 1
	printf '%s\n' "${FSS_SHUNT_DEFAULT_NODE_ID_PICK}"
}

fss_shunt_validate_current_node() {
	local node_id="$1"
	local node_type=""
	local ss_obfs=""

	[ -n "${node_id}" ] || node_id="$(fss_shunt_get_default_node_id)"
	[ -n "${node_id}" ] || {
		fss_shunt_log "错误：xray分流模式未找到可用的运行节点。"
		return 1
	}
	if fss_shunt_node_supported "${node_id}"; then
		return 0
	fi

	node_type="$(fss_get_node_field_plain "${node_id}" type)"
	if [ "${node_type}" = "0" ]; then
		ss_obfs="$(fss_get_node_field_plain "${node_id}" ss_obfs)"
		if [ -n "${ss_obfs}" ] && [ "${ss_obfs}" != "0" ] && [ "${ss_obfs}" != "http" ]; then
			fss_shunt_log "错误：xray分流模式暂不支持将带${ss_obfs} obfs的SS节点作为运行节点。"
			return 1
		fi
	fi
	fss_shunt_log "错误：xray分流模式当前仅支持 SS(无obfs/http obfs)/SSR/VMess/VLESS/Trojan/TUIC/Hysteria2/AnyTLS 节点作为运行节点。"
	return 1
}

fss_shunt_is_64bit_arch() {
	local arch="${ss_basic_pkg_arch:-}"
	[ -n "${arch}" ] || arch="$(dbus get ss_basic_pkg_arch 2>/dev/null || true)"
	if [ -z "${arch}" ] || [ "${arch}" = "unknown" ]; then
		arch="$(sed -n 's/^var PKG_ARCH="\([^"]*\)".*/\1/p' /koolshare/webs/Module_shadowsocks.asp 2>/dev/null | sed -n '1p')"
	fi
	case "${arch}" in
	hnd_v8|mtk|ipq64) return 0 ;;
	hnd|qca|ipq32|arm) return 1 ;;
	esac
	case "$(uname -m 2>/dev/null)" in
	aarch64|arm64|x86_64|amd64) return 0 ;;
	esac
	return 1
}

fss_shunt_protocol_limit() {
	local node_type="$1"
	case "${node_type}" in
	7)
		[ -x "/koolshare/bin/tuic-client" ] || { echo 0; return 0; }
		if fss_shunt_is_64bit_arch; then echo 2; else echo 1; fi
		;;
	1)
		[ -x "/koolshare/bin/rss-local" ] || { echo 0; return 0; }
		if fss_shunt_is_64bit_arch; then echo 3; else echo 2; fi
		;;
	*)
		echo 0
		;;
	esac
}

fss_shunt_expand_chain_ids() {
	local ids_file="$1"
	local tmp_file="${ids_file}.chain_exp.$$"
	local node_id="" node_type=""
	[ -f "${ids_file}" ] || return 0
	: > "${tmp_file}" || return 1
	while IFS= read -r node_id; do
		case "${node_id}" in ''|*[!0-9]*) continue ;; esac
		node_type="$(fss_get_node_field_plain "${node_id}" type 2>/dev/null || true)"
		if [ "${node_type}" = "10" ]; then
			if ! fss_chain_resolve_pair "${node_id}" 2>/dev/null; then
				rm -f "${tmp_file}"
				fss_shunt_log "错误：链式节点 ${node_id} 引用的前置或落地节点不存在。"
				return 1
			fi
			if ! fss_chain_validate_pair "${FSS_CHAIN_RESOLVED_RELAY_ID}" "${FSS_CHAIN_RESOLVED_LANDING_ID}" 0; then
				rm -f "${tmp_file}"
				fss_shunt_log "错误：链式节点 ${node_id} 校验失败：${FSS_CHAIN_VALIDATE_ERROR}"
				return 1
			fi
			echo "${FSS_CHAIN_RESOLVED_RELAY_ID}" >> "${tmp_file}"
		fi
		echo "${node_id}" >> "${tmp_file}"
	done < "${ids_file}"
	awk '!seen[$0]++' "${tmp_file}" > "${ids_file}" && rm -f "${tmp_file}"
}

fss_shunt_validate_protocol_quotas() {
	local ids_file="$1"
	local node_id="" ids_csv="" node_tool="" jq_bin="" node_type=""
	local tuic_count=0 ssr_count=0 tuic_limit=0 ssr_limit=0 arch_label="32位"

	[ -f "${ids_file}" ] || return 0
	if fss_shunt_is_64bit_arch; then
		arch_label="64位"
	fi
	tuic_limit="$(fss_shunt_protocol_limit 7)"
	ssr_limit="$(fss_shunt_protocol_limit 1)"

	while IFS= read -r node_id; do
		case "${node_id}" in ''|*[!0-9]*) continue ;; esac
		case ",${ids_csv}," in *",${node_id},"*) continue ;; esac
		ids_csv="${ids_csv:+${ids_csv},}${node_id}"
	done < "${ids_file}"
	[ -n "${ids_csv}" ] || return 0

	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] && node_tool="$(fss_pick_node_tool 2>/dev/null)" && jq_bin="$(fss_pick_jq_bin 2>/dev/null)"; then
		local counts=""
		counts="$("${node_tool}" node2json --ids "${ids_csv}" --format jsonl 2>/dev/null | "${jq_bin}" -rs '
			[( .[] | select((.type // "" | tostring) == "7") )] as $t
			| [( .[] | select((.type // "" | tostring) == "1") )] as $s
			| "\($t | length) \($s | length)"
		' 2>/dev/null || true)"
		if [ -n "${counts}" ]; then
			tuic_count="${counts%% *}"
			ssr_count="${counts#* }"
		fi
	else
		while IFS= read -r node_id; do
			case "${node_id}" in ''|*[!0-9]*) continue ;; esac
			node_type="$(fss_get_node_field_plain "${node_id}" type 2>/dev/null || true)"
			[ "${node_type}" = "7" ] && tuic_count=$((tuic_count + 1))
			[ "${node_type}" = "1" ] && ssr_count=$((ssr_count + 1))
		done < "${ids_file}"
	fi

	case "${tuic_count}" in ''|*[!0-9]*) tuic_count=0 ;; esac
	case "${ssr_count}" in ''|*[!0-9]*) ssr_count=0 ;; esac

	if [ "${tuic_count}" -gt "${tuic_limit}" ]; then
		if [ "${tuic_limit}" -eq 0 ]; then
			fss_shunt_log "错误：当前插件版本未包含 tuic-client，不支持 TUIC 节点参与 xray 分流。"
		else
			fss_shunt_log "错误：当前${arch_label}路由器在 xray 分流模式下最多允许 ${tuic_limit} 个 TUIC 节点参与分流（分流+兜底），当前已选 ${tuic_count} 个！"
		fi
		return 1
	fi
	if [ "${ssr_count}" -gt "${ssr_limit}" ]; then
		if [ "${ssr_limit}" -eq 0 ]; then
			fss_shunt_log "错误：当前插件未找到 rss-local，不支持 SSR 节点参与 xray 分流。"
		else
			fss_shunt_log "错误：当前${arch_label}路由器在 xray 分流模式下最多允许 ${ssr_limit} 个 SSR 节点参与分流（分流+兜底），当前已选 ${ssr_count} 个！"
		fi
		return 1
	fi
	return 0
}

fss_shunt_runtime_key() {
	local rule_ts=""
	local node_config_ts=""
	local ingress_mode=""

	rule_ts="${ss_basic_shunt_rule_ts}"
	[ -n "${rule_ts}" ] || rule_ts="$(dbus get ${FSS_SHUNT_RULE_TS_DBUS_KEY})"
	printf '%s' "${rule_ts}" | grep -Eq '^[0-9]+$' || rule_ts="0"
	node_config_ts="$(fss_get_node_config_ts)"
	printf '%s' "${node_config_ts}" | grep -Eq '^[0-9]+$' || node_config_ts="0"
	ingress_mode="$(fss_shunt_runtime_mode)"
	printf '2|%s|%s|%s\n' "${ingress_mode}" "${rule_ts}" "${node_config_ts}"
}

fss_shunt_runtime_meta_get() {
	local key="$1"

	[ -f "${FSS_SHUNT_RUNTIME_META_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${FSS_SHUNT_RUNTIME_META_FILE}" | sed -n '1p'
}

fss_shunt_proxy_meta_get() {
	local key="$1"

	[ -n "${key}" ] || return 1
	[ -f "${FSS_SHUNT_PROXY_META_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${FSS_SHUNT_PROXY_META_FILE}" | sed -n '1p'
}

fss_shunt_enabled_rule_count() {
	local json=""
	local jq_bin=""

	json="$(fss_shunt_rules_json)"
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || {
		echo "0"
		return 0
	}
	printf '%s' "${json}" | "${jq_bin}" -r '[.[]? | select((.enabled // 1 | tostring) != "0")] | length' 2>/dev/null | sed -n '1p'
}

fss_shunt_runtime_is_fresh() {
	local current_key=""
	local cached_key=""
	local enabled_rules="0"

	[ -f "${FSS_SHUNT_RUNTIME_META_FILE}" ] || return 1
	current_key="$(fss_shunt_runtime_key)"
	cached_key="$(fss_shunt_runtime_meta_get runtime_key)"
	[ -n "${cached_key}" ] || return 1
	[ "${cached_key}" = "${current_key}" ] || return 1
	enabled_rules="$(fss_shunt_enabled_rule_count)"
	printf '%s' "${enabled_rules}" | grep -Eq '^[0-9]+$' || enabled_rules="0"
	if [ "${enabled_rules}" -gt 0 ] 2>/dev/null; then
		[ -s "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}" ] || return 1
	fi
	return 0
}

fss_shunt_write_runtime_meta() {
	local runtime_key="$1"
	local tmp_file="${FSS_SHUNT_RUNTIME_META_FILE}.tmp.$$"

	mkdir -p "${FSS_SHUNT_RUNTIME_DIR}" >/dev/null 2>&1 || return 1
	cat > "${tmp_file}" <<-EOF
		runtime_key=${runtime_key}
		built_at=$(date +%s)
	EOF
	mv -f "${tmp_file}" "${FSS_SHUNT_RUNTIME_META_FILE}"
}

fss_shunt_write_proxy_meta() {
	local runtime_key="$1"
	local has_proxy="$2"
	local tmp_file="${FSS_SHUNT_PROXY_META_FILE}.tmp.$$"

	mkdir -p "${FSS_SHUNT_RUNTIME_DIR}" >/dev/null 2>&1 || return 1
	cat > "${tmp_file}" <<-EOF
		runtime_key=${runtime_key}
		has_proxy=${has_proxy}
		updated_at=$(date +%s)
	EOF
	mv -f "${tmp_file}" "${FSS_SHUNT_PROXY_META_FILE}"
}

fss_shunt_preset_cache_stamp() {
	ls -l "${FSS_SHUNT_GEOSITE_FILE}" "${FSS_SHUNT_GEOIP_FILE}" "${FSS_SHUNT_META_PRESETS_FILE}" 2>/dev/null |
		awk '{printf "%s|%s|%s|%s|%s\n", $5, $6, $7, $8, $NF}'
}

fss_shunt_ensure_preset_cache() {
	local stamp="" old_stamp=""
	fss_shunt_dat_store_ready || return 1
	[ -f "${FSS_SHUNT_META_PRESETS_FILE}" ] || return 1
	stamp="$(fss_shunt_preset_cache_stamp)"
	[ -n "${stamp}" ] || return 1
	if [ -f "${FSS_SHUNT_PRESET_CACHE_DIR}/stamp" ]; then
		old_stamp="$(cat "${FSS_SHUNT_PRESET_CACHE_DIR}/stamp" 2>/dev/null || true)"
		if [ "${old_stamp}" = "${stamp}" ]; then
			return 0
		fi
	fi
	rm -rf "${FSS_SHUNT_PRESET_CACHE_DIR}" >/dev/null 2>&1
	mkdir -p "${FSS_SHUNT_PRESET_CACHE_DIR}" >/dev/null 2>&1 || return 1
	printf '%s\n' "${stamp}" > "${FSS_SHUNT_PRESET_CACHE_DIR}/stamp" || return 1
}

fss_shunt_warm_builtin_preset_cache() {
	local rules_file="$1"
	local sep="$(printf '\037')"
	local rule_id="" source_type="" preset="" custom_b64="" target_id="" remark=""
	local missing_list="" jq_bin="" geotool_bin="" plan_file="" map_file=""
	local p_id="" site_csv="" ip_csv=""

	[ -s "${rules_file}" ] || return 0
	fss_shunt_ensure_preset_cache || return 0
	while IFS="${sep}" read -r rule_id source_type preset custom_b64 target_id remark
	do
		[ "${source_type}" = "builtin" ] || continue
		[ -n "${preset}" ] || continue
		case "${preset}" in *[!A-Za-z0-9._-]*) continue ;; esac
		fss_shunt_is_custom_preset "${preset}" && continue
		[ -f "${FSS_SHUNT_PRESET_CACHE_DIR}/${preset}.ready" ] && continue
		case " ${missing_list} " in *" ${preset} "*) continue ;; esac
		missing_list="${missing_list:+${missing_list} }${preset}"
	done < "${rules_file}"
	[ -n "${missing_list}" ] || return 0

	jq_bin="$(fss_pick_jq_bin)" || return 0
	geotool_bin="$(fss_shunt_pick_geotool)" || return 0
	plan_file="${FSS_SHUNT_PRESET_CACHE_DIR}/.plan.$$"
	map_file="${FSS_SHUNT_PRESET_CACHE_DIR}/.map.$$"
	: > "${plan_file}" || return 0
	"${jq_bin}" -r --arg wanted " ${missing_list} " '
		.[]?
		| (.id // "") as $id
		| select($id != "" and ($wanted | contains(" " + $id + " ")))
		| "\($id)|\((.site // []) | join(","))|\((.ip // []) | join(","))"
	' "${FSS_SHUNT_META_PRESETS_FILE}" 2>/dev/null > "${map_file}" || { rm -f "${plan_file}" "${map_file}"; return 0; }
	while IFS='|' read -r p_id site_csv ip_csv
	do
		[ -n "${p_id}" ] || continue
		[ -n "${site_csv}${ip_csv}" ] || continue
		: > "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.domains.tmp.$$"
		: > "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.ips.tmp.$$"
		if [ -n "${site_csv}" ]; then
			printf 'site|raw|%s|%s\n' "${site_csv}" "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.domains.tmp.$$" >> "${plan_file}"
		fi
		if [ -n "${ip_csv}" ]; then
			printf 'ip|cidr|%s|%s\n' "${ip_csv}" "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.ips.tmp.$$" >> "${plan_file}"
		fi
	done < "${map_file}"
	if [ -s "${plan_file}" ] && "${geotool_bin}" batch-export \
		--geosite "${FSS_SHUNT_GEOSITE_FILE}" \
		--geoip "${FSS_SHUNT_GEOIP_FILE}" \
		--plan "${plan_file}" >/dev/null 2>&1; then
		while IFS='|' read -r p_id site_csv ip_csv
		do
			local c_dom=0 c_ip=0
			[ -n "${p_id}" ] || continue
			[ -n "${site_csv}${ip_csv}" ] || continue
			mv -f "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.domains.tmp.$$" "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.domains" 2>/dev/null || continue
			mv -f "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.ips.tmp.$$" "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.ips" 2>/dev/null || continue
			[ -s "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.domains" ] && c_dom="$(wc -l < "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.domains" | tr -d ' ')"
			[ -s "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.ips" ] && c_ip="$(wc -l < "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.ips" | tr -d ' ')"
			printf '%s\n' $(( ${c_dom:-0} + ${c_ip:-0} )) > "${FSS_SHUNT_PRESET_CACHE_DIR}/${p_id}.ready"
		done < "${map_file}"
	else
		rm -f "${FSS_SHUNT_PRESET_CACHE_DIR}"/*.tmp.$$ >/dev/null 2>&1
	fi
	rm -f "${plan_file}" "${map_file}" >/dev/null 2>&1
}

fss_shunt_materialize_rule_domains() {
	local source_type="$1"
	local preset="$2"
	local custom_b64="$3"
	local domain_file="$4"
	local ip_file="${domain_file%.domains}.ips"
	local geoip_file="${domain_file%.domains}.geoips"
	local text=""
	local site_assets_csv=""
	local ip_assets_csv=""
	local count_domain=0
	local count_ip=0
	local count_geoip=0
	local custom_tmp=""

	[ -n "${domain_file}" ] || return 1
	: > "${domain_file}"
	: > "${ip_file}"
	: > "${geoip_file}"
	if [ "${source_type}" = "builtin" ]; then
		if fss_shunt_is_custom_preset "${preset}"; then
			local custom_domain_b64=""
			local custom_ip_b64=""
			local custom_domain_text=""
			local custom_ip_text=""
			custom_domain_b64="$(fss_shunt_custom_preset_get "${preset}" "domain_b64" 2>/dev/null)"
			custom_ip_b64="$(fss_shunt_custom_preset_get "${preset}" "ip_b64" 2>/dev/null)"
			custom_domain_text="$(fss_b64_decode "${custom_domain_b64}" 2>/dev/null)"
			custom_ip_text="$(fss_b64_decode "${custom_ip_b64}" 2>/dev/null)"
			if [ -n "${custom_domain_text}" ]; then
				printf '%s\n' "${custom_domain_text}" | fss_shunt_custom_domain_to_tokens > "${domain_file}" || return 1
				count_domain="$(wc -l < "${domain_file}" | tr -d ' ')"
				[ -n "${count_domain}" ] || count_domain=0
			fi
			if [ -n "${custom_ip_text}" ]; then
				printf '%s\n' "${custom_ip_text}" | fss_shunt_custom_ip_to_tokens "${ip_file}"
				count_ip="$(wc -l < "${ip_file}" | tr -d ' ')"
				[ -n "${count_ip}" ] || count_ip=0
			fi
			printf '%s\n' $((count_domain + count_ip))
			return 0
		fi
		if [ -f "${FSS_SHUNT_PRESET_CACHE_DIR}/${preset}.ready" ]; then
			[ -s "${FSS_SHUNT_PRESET_CACHE_DIR}/${preset}.domains" ] && cp -f "${FSS_SHUNT_PRESET_CACHE_DIR}/${preset}.domains" "${domain_file}"
			[ -s "${FSS_SHUNT_PRESET_CACHE_DIR}/${preset}.ips" ] && cp -f "${FSS_SHUNT_PRESET_CACHE_DIR}/${preset}.ips" "${ip_file}"
			if read -r count_domain < "${FSS_SHUNT_PRESET_CACHE_DIR}/${preset}.ready" 2>/dev/null; then
				case "${count_domain}" in
				''|*[!0-9]*)
					count_domain=0
					;;
				*)
					printf '%s\n' "${count_domain}"
					return 0
					;;
				esac
			fi
			if [ -s "${domain_file}" ]; then
				count_domain="$(wc -l < "${domain_file}" | tr -d ' ')"
				[ -n "${count_domain}" ] || count_domain=0
			fi
			if [ -s "${ip_file}" ]; then
				count_ip="$(wc -l < "${ip_file}" | tr -d ' ')"
				[ -n "${count_ip}" ] || count_ip=0
			fi
			printf '%s\n' $((count_domain + count_ip))
			return 0
		fi
		site_assets_csv="$(fss_shunt_preset_assets_csv "${preset}" site)"
		ip_assets_csv="$(fss_shunt_preset_assets_csv "${preset}" ip)"
		[ -n "${site_assets_csv}${ip_assets_csv}" ] || return 1
		if ! fss_shunt_batch_export_assets "${site_assets_csv}" "${domain_file}" "${ip_assets_csv}" "${ip_file}"; then
			fss_shunt_export_site_assets "${site_assets_csv}" "${domain_file}" || return 1
			fss_shunt_export_ip_assets "${ip_assets_csv}" "${ip_file}" || return 1
		fi
		if [ -s "${domain_file}" ]; then
			count_domain="$(wc -l < "${domain_file}" | tr -d ' ')"
			[ -n "${count_domain}" ] || count_domain=0
		fi
		if [ -s "${ip_file}" ]; then
			count_ip="$(wc -l < "${ip_file}" | tr -d ' ')"
			[ -n "${count_ip}" ] || count_ip=0
		fi
		printf '%s\n' $((count_domain + count_ip))
		return 0
	fi

	[ "${source_type}" = "custom" ] || return 1
	text="$(fss_b64_decode "${custom_b64}" 2>/dev/null)"
	[ -n "${text}" ] || return 1
	printf '%s\n' "${text}" | fss_shunt_custom_domain_to_tokens > "${domain_file}" || return 1
	custom_tmp="${domain_file}.custom.$$"
	printf '%s\n' "${text}" > "${custom_tmp}"
	sh "${KSROOT}/scripts/ss_parse_ip_geoip.sh" "${custom_tmp}" "${ip_file}" "${geoip_file}" >/dev/null 2>&1 || true
	rm -f "${custom_tmp}" >/dev/null 2>&1
	count_domain="$(wc -l < "${domain_file}" 2>/dev/null | tr -d ' ')"
	count_ip="$(wc -l < "${ip_file}" 2>/dev/null | tr -d ' ')"
	count_geoip="$(wc -l < "${geoip_file}" 2>/dev/null | tr -d ' ')"
	[ -n "${count_domain}" ] || count_domain=0
	[ -n "${count_ip}" ] || count_ip=0
	[ -n "${count_geoip}" ] || count_geoip=0
	printf '%s\n' $((count_domain + count_ip + count_geoip))
}

fss_shunt_rebuild_proxy_domains() {
	local active_file="$1"
	local proxy_file="$2"

	# Project only DNS-compatible tokens from the final, capped routing table.
	awk -F'|' '
	{
		target = toupper($2)
		if (target == "" || target == "DIRECT" || target == "REJECT") next
		file = $3
		while ((ret = (getline line < file)) > 0) {
			if (line !~ /^(full|domain):/) continue
			sub(/^[^:]*:/, "", line)
			sub(/[[:space:]].*$/, "", line)
			if (line != "") print line
		}
		close(file)
		if (ret < 0) exit 1
	}' "${active_file}" > "${proxy_file}" || return 1
	LC_ALL=C sort -u -o "${proxy_file}" "${proxy_file}" && mv -f "${proxy_file}" "${FSS_SHUNT_RUNTIME_PROXY_FILE}"
}

fss_shunt_get_proxy_domain_file() {
	fss_shunt_resolve_proxy_domain_file || return 1
	printf '%s\n' "${FSS_SHUNT_PROXY_DOMAIN_FILE_RESULT}"
}

fss_shunt_resolve_proxy_domain_file() {
	local runtime_key=""
	local cached_key=""
	local cached_has_proxy=""

	FSS_SHUNT_PROXY_DOMAIN_FILE_RESULT=""
	fss_shunt_mode_selected || return 1
	fss_shunt_rules_enabled || return 1
	runtime_key="$(fss_shunt_runtime_key)"
	if [ "${FSS_SHUNT_RUNTIME_READY}" = "1" ] && [ "${FSS_SHUNT_RUNTIME_READY_KEY}" = "${runtime_key}" ] && [ -s "${FSS_SHUNT_RUNTIME_PROXY_FILE}" ]; then
		FSS_SHUNT_PROXY_DOMAIN_FILE_RESULT="${FSS_SHUNT_RUNTIME_PROXY_FILE}"
		return 0
	fi
	cached_key="$(fss_shunt_proxy_meta_get runtime_key 2>/dev/null)"
	cached_has_proxy="$(fss_shunt_proxy_meta_get has_proxy 2>/dev/null)"
	if [ -n "${cached_key}" ] && [ "${cached_key}" = "${runtime_key}" ]; then
		if [ "${cached_has_proxy}" = "1" ] && [ -s "${FSS_SHUNT_RUNTIME_PROXY_FILE}" ]; then
			FSS_SHUNT_PROXY_DOMAIN_FILE_RESULT="${FSS_SHUNT_RUNTIME_PROXY_FILE}"
			return 0
		fi
		if [ "${cached_has_proxy}" = "0" ]; then
			return 1
		fi
	fi
	fss_shunt_prepare_runtime || return 1
	if [ -s "${FSS_SHUNT_RUNTIME_PROXY_FILE}" ]; then
		fss_shunt_write_proxy_meta "${runtime_key}" "1" >/dev/null 2>&1 || true
	else
		fss_shunt_write_proxy_meta "${runtime_key}" "0" >/dev/null 2>&1 || true
		return 1
	fi
	FSS_SHUNT_PROXY_DOMAIN_FILE_RESULT="${FSS_SHUNT_RUNTIME_PROXY_FILE}"
	return 0
}

fss_shunt_prepare_runtime() {
	local json=""
	local jq_bin=""
	local tmp_dir=""
	local active_tmp=""
	local proxy_tmp=""
	local targets_tmp=""
	local count=0
	local rule_id=""
	local source_type=""
	local preset=""
	local custom_b64=""
	local target_id=""
	local remark=""
	local domain_file=""
	local rule_count=0
	local target_count=0
	local runtime_key=""
	local sep="$(printf '\037')"

	fss_shunt_mode_selected || return 0
	fss_shunt_rules_enabled || return 0
	runtime_key="$(fss_shunt_runtime_key)"
	if [ "${FSS_SHUNT_RUNTIME_READY}" = "1" ] && [ "${FSS_SHUNT_RUNTIME_READY_KEY}" = "${runtime_key}" ]; then
		return 0
	fi
	if fss_shunt_runtime_is_fresh; then
		FSS_SHUNT_RUNTIME_READY="1"
		FSS_SHUNT_RUNTIME_READY_KEY="${runtime_key}"
		return 0
	fi
	fss_shunt_cleanup_runtime
	json="$(fss_shunt_rules_json)"
	fss_shunt_write_rules_mirror "${json}" >/dev/null 2>&1 || true
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || return 1
	mkdir -p "${FSS_SHUNT_RUNTIME_RULE_DIR}" >/dev/null 2>&1 || return 1
	tmp_dir="$(fss_mktemp_dir fss_shunt)" || return 1
	active_tmp="${tmp_dir}/active.tsv"
	proxy_tmp="${tmp_dir}/proxy.txt"
	targets_tmp="${tmp_dir}/targets.txt"
	: > "${active_tmp}"
	: > "${targets_tmp}"

	printf '%s' "${json}" | "${jq_bin}" -r '.[]? | select((.enabled // 1 | tostring) != "0") | "\(.id // "" | tostring)\u001f\(.source // "builtin" | tostring)\u001f\(.preset // "" | tostring)\u001f\(.custom_b64 // "" | tostring)\u001f\(.target_node_id // "" | tostring)\u001f\(.remark // "" | tostring)"' 2>/dev/null > "${tmp_dir}/rules.txt"
	type fss_shunt_warm_builtin_preset_cache >/dev/null 2>&1 && fss_shunt_warm_builtin_preset_cache "${tmp_dir}/rules.txt"

	while IFS="${sep}" read -r rule_id source_type preset custom_b64 target_id remark
	do
		if fss_shunt_target_is_direct "${target_id}"; then
			target_id="${FSS_SHUNT_DIRECT_TARGET}"
		elif fss_shunt_target_is_reject "${target_id}"; then
			target_id="${FSS_SHUNT_REJECT_TARGET}"
		else
			[ -n "${target_id}" ] && fss_shunt_target_is_proxy_node "${target_id}" || continue
		fi
		domain_file="${FSS_SHUNT_RUNTIME_RULE_DIR}/${rule_id}.domains"
		ip_file="${FSS_SHUNT_RUNTIME_RULE_DIR}/${rule_id}.ips"
		geoip_file="${FSS_SHUNT_RUNTIME_RULE_DIR}/${rule_id}.geoips"
		rm -f "${domain_file}" "${ip_file}" "${geoip_file}" >/dev/null 2>&1
		count="$(fss_shunt_materialize_rule_domains "${source_type}" "${preset}" "${custom_b64}" "${domain_file}" 2>/dev/null)"
		[ -n "${count}" ] || count=0
		if [ "${count}" -le 0 ] 2>/dev/null; then
			rm -f "${domain_file}" "${ip_file}" "${geoip_file}" >/dev/null 2>&1
			continue
		fi
		echo "${rule_id}|${target_id}|${domain_file}|${source_type}|${preset}|${remark}" >> "${active_tmp}"
		fss_shunt_target_is_special "${target_id}" || echo "${target_id}" >> "${targets_tmp}"
	done < "${tmp_dir}/rules.txt"

	if [ -s "${targets_tmp}" ]; then
		sort -u "${targets_tmp}" -o "${targets_tmp}" 2>/dev/null || true
	fi
	rule_count=$(wc -l < "${active_tmp}" 2>/dev/null | tr -d ' ')
	[ -n "${rule_count}" ] || rule_count=0
	target_count=$(wc -l < "${targets_tmp}" 2>/dev/null | tr -d ' ')
	[ -n "${target_count}" ] || target_count=0
	if [ "${rule_count}" -gt "${FSS_SHUNT_MAX_RULES}" ]; then
		head -n "${FSS_SHUNT_MAX_RULES}" "${active_tmp}" > "${active_tmp}.limit"
		mv -f "${active_tmp}.limit" "${active_tmp}"
		rule_count="${FSS_SHUNT_MAX_RULES}"
		awk -F '|' 'NF >= 2 && $2 != "DIRECT" && $2 != "REJECT" && !seen[$2]++ {print $2}' "${active_tmp}" > "${targets_tmp}"
		target_count=$(wc -l < "${targets_tmp}" 2>/dev/null | tr -d ' ')
		[ -n "${target_count}" ] || target_count=0
	fi
	if [ "${target_count}" -gt "${FSS_SHUNT_MAX_TARGETS}" ]; then
		head -n "${FSS_SHUNT_MAX_TARGETS}" "${targets_tmp}" > "${targets_tmp}.limit"
		mv -f "${targets_tmp}.limit" "${targets_tmp}"
		target_count="${FSS_SHUNT_MAX_TARGETS}"
		awk -F '|' 'FILENAME == ARGV[1] {keep[$1]=1; next} keep[$2] || $2 == "DIRECT" || $2 == "REJECT"' "${targets_tmp}" "${active_tmp}" > "${active_tmp}.keep"
		mv -f "${active_tmp}.keep" "${active_tmp}"
	fi
	fss_shunt_rebuild_proxy_domains "${active_tmp}" "${proxy_tmp}" || { rm -rf "${tmp_dir}"; return 1; }
	if [ -s "${active_tmp}" ]; then
		mv -f "${active_tmp}" "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}"
	else
		rm -f "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}" >/dev/null 2>&1
	fi
	if [ -s "${targets_tmp}" ]; then
		mv -f "${targets_tmp}" "${FSS_SHUNT_RUNTIME_TARGET_FILE}"
	else
		rm -f "${FSS_SHUNT_RUNTIME_TARGET_FILE}" >/dev/null 2>&1
	fi
	fss_shunt_write_runtime_meta "${runtime_key}" >/dev/null 2>&1 || true
	FSS_SHUNT_RUNTIME_READY="1"
	FSS_SHUNT_RUNTIME_READY_KEY="${runtime_key}"
	rm -rf "${tmp_dir}" >/dev/null 2>&1
}

fss_shunt_decode_b64_text() {
	local raw="$1"
	[ -n "${raw}" ] || return 0
	if type fss_b64_decode >/dev/null 2>&1; then
		fss_b64_decode "${raw}" 2>/dev/null || true
	elif type base64_decode >/dev/null 2>&1; then
		printf '%s' "${raw}" | base64_decode 2>/dev/null || true
	else
		printf '%s' "${raw}" | base64 -d 2>/dev/null || true
	fi
}

fss_shunt_parse_wblist_domains() {
	local b64_val="$1"
	[ -n "${b64_val}" ] || return 0
	fss_shunt_decode_b64_text "${b64_val}" | awk '
		{
			gsub(/\r/, "")
			sub(/#.*/, "")
			for (i = 1; i <= NF; i++) {
				d = tolower($i)
				gsub(/^[*.]+/, "", d)
				if (d ~ /^[a-z0-9-]+(\.[a-z0-9-]+)+$/ && !seen[d]++) {
					print "domain:" d
				}
			}
		}
	'
}

fss_shunt_parse_wblist_ips() {
	local b64_val="$1"
	[ -n "${b64_val}" ] || return 0
	fss_shunt_decode_b64_text "${b64_val}" | awk '
		function valid_v4(ip,    a, n, i) {
			n = split(ip, a, ".")
			if (n != 4) return 0
			for (i = 1; i <= 4; i++) {
				if (a[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || a[i] + 0 > 255) return 0
			}
			return 1
		}
		function parse_v6_side(side, allow_v4,    n, segs, i, seg, cnt) {
			if (side == "") return 0
			n = split(side, segs, ":")
			cnt = 0
			for (i = 1; i <= n; i++) {
				seg = segs[i]
				if (seg == "") return -1
				if (index(seg, ".") > 0) {
					if (!allow_v4 || i != n || !valid_v4(seg)) return -1
					cnt += 2
				} else {
					if (length(seg) > 4 || seg !~ /^[0-9a-f]+$/) return -1
					cnt += 1
				}
			}
			return cnt
		}
		function valid_v6(addr,    dc, lc, rc) {
			if (addr == "" || addr == ":" || index(addr, ":") == 0) return 0
			if (index(addr, ":::") > 0) return 0
			if (addr ~ /^:[^:]/ || addr ~ /[^:]:$/) return 0
			if (split(addr, dc, "::") > 2) return 0
			if (index(addr, "::") == 0) {
				return parse_v6_side(addr, 1) == 8
			}
			lc = parse_v6_side(dc[1], 0)
			rc = parse_v6_side(dc[2], 1)
			if (lc < 0 || rc < 0) return 0
			return (lc + rc) <= 7
		}
		function valid_entry(tok,    n, p, addr, mask) {
			n = split(tok, p, "/")
			if (n > 2) return 0
			addr = p[1]
			if (n == 2) {
				mask = p[2]
				if (mask !~ /^[0-9]+$/) return 0
				if (index(addr, ":") > 0) {
					return (valid_v6(addr) && (mask + 0) >= 1 && (mask + 0) <= 128)
				}
				return (valid_v4(addr) && (mask + 0) >= 1 && (mask + 0) <= 32)
			}
			if (index(addr, ":") > 0) {
				return valid_v6(addr)
			}
			return valid_v4(addr)
		}
		{
			gsub(/\r/, "")
			sub(/#.*/, "")
			gsub(/[,;]/, " ")
			for (i = 1; i <= NF; i++) {
				tok = tolower($i)
				if (tok ~ /^\[.*\](|\/[0-9]+)$/) {
					sub(/^\[/, "", tok)
					sub(/\]/, "", tok)
				}
				if (valid_entry(tok) && !seen[tok]++) {
					print tok
				}
			}
		}
	'
}

fss_shunt_emit_internal_policy_route_rules() {
	local current_id="$1"
	local white_dom_tmp="${TMPDIR:-/tmp}/fss_shunt_int_direct_dom.$$"
	local white_ip_tmp="${TMPDIR:-/tmp}/fss_shunt_int_direct_ip.$$"
	local black_dom_tmp="${TMPDIR:-/tmp}/fss_shunt_int_proxy_dom.$$"
	local black_ip_tmp="${TMPDIR:-/tmp}/fss_shunt_int_proxy_ip.$$"
	local white_dom_b64="${ss_wan_white_domain}"
	local white_ip_b64="${ss_wan_white_ip}"
	local black_dom_b64="${ss_wan_black_domain}"
	local black_ip_b64="${ss_wan_black_ip}"
	local proxy_newb="${ss_basic_proxy_newb}"
	local values_json=""
	local rules_out=""

	[ -n "${white_dom_b64}" ] || white_dom_b64="$(dbus get ss_wan_white_domain 2>/dev/null)"
	[ -n "${white_ip_b64}" ] || white_ip_b64="$(dbus get ss_wan_white_ip 2>/dev/null)"
	[ -n "${black_dom_b64}" ] || black_dom_b64="$(dbus get ss_wan_black_domain 2>/dev/null)"
	[ -n "${black_ip_b64}" ] || black_ip_b64="$(dbus get ss_wan_black_ip 2>/dev/null)"
	[ -n "${proxy_newb}" ] || proxy_newb="$(dbus get ss_basic_proxy_newb 2>/dev/null)"

	# 1. Built-in direct domains: pure domestic 204 connectivity-check hosts (exact full:) + user white domains
	cat > "${white_dom_tmp}" <<-EOF_INT_204
		full:connectivitycheck.platform.hicloud.com
		full:connectivitycheck.platform.hihonorcloud.com
		full:connectivitycheck.cbg-app.huawei.com
		full:connect.rom.miui.com
		full:wifi.vivo.com.cn
		full:conn1.oppomobile.com
		full:conn2.oppomobile.com
		full:connectivity.samsung.com.cn
		full:www.qualcomm.cn
	EOF_INT_204
	fss_shunt_parse_wblist_domains "${white_dom_b64}" >> "${white_dom_tmp}"
	if [ -s "${white_dom_tmp}" ]; then
		sort -u "${white_dom_tmp}" -o "${white_dom_tmp}" 2>/dev/null || true
		values_json="$(fss_shunt_json_array_from_file "${white_dom_tmp}" '')"
		if [ -n "${values_json}" ] && [ "${values_json}" != "[]" ]; then
			rules_out="${rules_out:+${rules_out},
}        {\"type\":\"field\",\"ruleTag\":\"fss_internal_direct_site\",\"domain\":${values_json},\"outboundTag\":\"direct\"}"
		fi
	fi

	# 2. Built-in direct IP/CIDR: user white IPs
	: > "${white_ip_tmp}"
	fss_shunt_parse_wblist_ips "${white_ip_b64}" >> "${white_ip_tmp}"
	if [ -s "${white_ip_tmp}" ]; then
		sort -u "${white_ip_tmp}" -o "${white_ip_tmp}" 2>/dev/null || true
		values_json="$(fss_shunt_json_array_from_file "${white_ip_tmp}" '')"
		if [ -n "${values_json}" ] && [ "${values_json}" != "[]" ]; then
			rules_out="${rules_out:+${rules_out},
}        {\"type\":\"field\",\"ruleTag\":\"fss_internal_direct_cidr\",\"ip\":${values_json},\"outboundTag\":\"direct\"}"
		fi
	fi

	# 3. Built-in proxy domains: user black domains (+ bing.com when New Bing mode is enabled) -> main node
	: > "${black_dom_tmp}"
	if [ "${proxy_newb}" = "1" ]; then
		printf '%s\n' "domain:bing.com" >> "${black_dom_tmp}"
	fi
	fss_shunt_parse_wblist_domains "${black_dom_b64}" >> "${black_dom_tmp}"
	if [ -s "${black_dom_tmp}" ]; then
		sort -u "${black_dom_tmp}" -o "${black_dom_tmp}" 2>/dev/null || true
		values_json="$(fss_shunt_json_array_from_file "${black_dom_tmp}" '')"
		if [ -n "${values_json}" ] && [ "${values_json}" != "[]" ]; then
			rules_out="${rules_out:+${rules_out},
}        {\"type\":\"field\",\"ruleTag\":\"fss_internal_proxy_site\",\"domain\":${values_json},\"outboundTag\":\"proxy${current_id}\"}"
		fi
	fi

	# 4. Built-in proxy IP/CIDR: user black IPs -> main node
	: > "${black_ip_tmp}"
	fss_shunt_parse_wblist_ips "${black_ip_b64}" >> "${black_ip_tmp}"
	if [ -s "${black_ip_tmp}" ]; then
		sort -u "${black_ip_tmp}" -o "${black_ip_tmp}" 2>/dev/null || true
		values_json="$(fss_shunt_json_array_from_file "${black_ip_tmp}" '')"
		if [ -n "${values_json}" ] && [ "${values_json}" != "[]" ]; then
			rules_out="${rules_out:+${rules_out},
}        {\"type\":\"field\",\"ruleTag\":\"fss_internal_proxy_cidr\",\"ip\":${values_json},\"outboundTag\":\"proxy${current_id}\"}"
		fi
	fi

	rm -f "${white_dom_tmp}" "${white_ip_tmp}" "${black_dom_tmp}" "${black_ip_tmp}" >/dev/null 2>&1
	[ -n "${rules_out}" ] && printf '%s\n' "${rules_out}"
}

fss_shunt_emit_outbounds_json() {
	local current_id="$1"
	local node_id=""
	local default_target=""
	local runtime_out=""

	runtime_out="${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${current_id}_outbounds.json"
	[ -s "${runtime_out}" ] || return 1
	cat "${runtime_out}"
	default_target="$(fss_shunt_get_effective_default_target 2>/dev/null)"
	if [ -n "${default_target}" ] && ! fss_shunt_target_is_special "${default_target}" && [ "${default_target}" != "${current_id}" ]; then
		runtime_out="${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${default_target}_outbounds.json"
		if [ -s "${runtime_out}" ]; then
			printf ',\n'
			cat "${runtime_out}"
		fi
	fi
	if [ -f "${FSS_SHUNT_RUNTIME_TARGET_FILE}" ]; then
		while IFS= read -r node_id
		do
			[ -n "${node_id}" ] || continue
			[ "${node_id}" = "${current_id}" ] && continue
			[ "${node_id}" = "${default_target}" ] && continue
			runtime_out="${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${node_id}_outbounds.json"
			[ -s "${runtime_out}" ] || continue
			printf ',\n'
			cat "${runtime_out}"
		done < "${FSS_SHUNT_RUNTIME_TARGET_FILE}"
	fi
	if [ -f "${FSS_SHUNT_RUNTIME_DIR}/cache_ids.txt" ]; then
		while IFS= read -r node_id
		do
			[ -n "${node_id}" ] || continue
			[ "${node_id}" = "${current_id}" ] && continue
			[ "${node_id}" = "${default_target}" ] && continue
			if [ -f "${FSS_SHUNT_RUNTIME_TARGET_FILE}" ] && grep -Fxq "${node_id}" "${FSS_SHUNT_RUNTIME_TARGET_FILE}" 2>/dev/null; then
				continue
			fi
			runtime_out="${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${node_id}_outbounds.json"
			[ -s "${runtime_out}" ] || continue
			printf ',\n'
			cat "${runtime_out}"
		done < "${FSS_SHUNT_RUNTIME_DIR}/cache_ids.txt"
	fi
	printf ',\n        {"tag":"direct","protocol":"freedom","settings":{}}'
	printf ',\n        {"tag":"reject","protocol":"blackhole","settings":{}}'
}

fss_shunt_json_array_from_file() {
	local file="$1"
	local prefix="$2"

	[ -f "${file}" ] || return 1
	awk -v prefix="${prefix}" '
		BEGIN {
			first = 1
			printf "["
		}
		NF {
			value = $0
			gsub(/\\/, "\\\\", value)
			gsub(/"/, "\\\"", value)
			if (prefix != "") {
				value = prefix value
			}
			if (!first) {
				printf ","
			}
			printf "\"%s\"", value
			first = 0
		}
		END {
			printf "]"
		}
	' "${file}"
}

fss_shunt_csv_to_xray_refs() {
	local csv="$1"
	local prefix="$2"
	local old_ifs="${IFS}"
	local item=""
	local first=1

	IFS=','
	printf '['
	for item in ${csv}
	do
		[ -n "${item}" ] || continue
		item="$(printf '%s' "${item}" | awk '{print toupper($0)}')"
		item="${prefix}${item}"
		item=$(printf '%s' "${item}" | sed 's/\\/\\\\/g; s/"/\\"/g')
		if [ "${first}" = "1" ]; then
			first=0
		else
			printf ','
		fi
		printf '"%s"' "${item}"
	done
	printf ']'
	IFS="${old_ifs}"
}

fss_shunt_emit_routing_rule_line() {
	local field_name="$1"
	local values_json="$2"
	local target_id="$3"
	local rule_tag="$4"
	local outbound_tag=""

	[ -n "${values_json}" ] || return 1
	outbound_tag="$(fss_shunt_target_outbound_tag "${target_id}")"
	if [ -n "${rule_tag}" ]; then
		printf '        {"type":"field","ruleTag":"%s","%s":%s,"outboundTag":"%s"}' "${rule_tag}" "${field_name}" "${values_json}" "${outbound_tag}"
	else
		printf '        {"type":"field","%s":%s,"outboundTag":"%s"}' "${field_name}" "${values_json}" "${outbound_tag}"
	fi
}

fss_shunt_make_rule_tag() {
	local rule_id="$1"
	local suffix="$2"
	[ -n "${rule_id}" ] || return 1
	[ -n "${suffix}" ] || return 1
	printf 'fss_%s_%s\n' "${rule_id}" "${suffix}"
}

fss_shunt_emit_routing_rules_json() {
	local backend=""
	local first_rule=1
	local rule_id=""
	local target_id=""
	local domain_file=""
	local source_type=""
	local preset=""
	local remark=""
	local ip_file=""
	local geoip_file=""
	local site_assets_csv=""
	local ip_assets_csv=""
	local values_json=""
	local rule_line=""

	[ -s "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}" ] || return 0
	backend="$(fss_shunt_rule_backend)"
	if [ "${backend}" != "geodata" ]; then
		awk -F'|' '
			function esc(s) {
				gsub(/\\/, "\\\\", s)
				gsub(/"/, "\\\"", s)
				return s
			}
			function outbound_tag(t, u) {
				u = toupper(t)
				if (u == "DIRECT") return "direct"
				if (u == "REJECT") return "reject"
				return "proxy" t
			}
			function emit_array(file, prefix, first_item, line, n) {
				n = 0
				while ((getline line < file) > 0) {
					if (line ~ /^[[:space:]]*$/) continue
					if (!first_item) printf ","
					printf "\"%s%s\"", prefix, esc(line)
					first_item = 0
					n++
				}
				close(file)
				return n
			}
			function file_has_items(file, line, ok) {
				ok = 0
				while ((getline line < file) > 0) {
					if (line !~ /^[[:space:]]*$/) { ok = 1; break }
				}
				close(file)
				return ok
			}
			BEGIN { first_rule = 1 }
			{
				rule_id = $1
				target_id = $2
				domain_file = $3
				if (target_id == "" || domain_file == "") next
				tag = outbound_tag(target_id)
				base = domain_file
				sub(/\.domains$/, "", base)
				ip_file = base ".ips"
				geoip_file = base ".geoips"
				if (file_has_items(domain_file)) {
					if (!first_rule) printf ",\n"
					first_rule = 0
					printf "        {\"type\":\"field\",\"ruleTag\":\"fss_%s_domain\",\"domain\":[", rule_id
					emit_array(domain_file, "", 1)
					printf "],\"outboundTag\":\"%s\"}", tag
				}
				has_ip = file_has_items(ip_file)
				has_geoip = file_has_items(geoip_file)
				if (has_ip || has_geoip) {
					if (!first_rule) printf ",\n"
					first_rule = 0
					printf "        {\"type\":\"field\",\"ruleTag\":\"fss_%s_ip\",\"ip\":[", rule_id
					wrote = 0
					if (has_ip) wrote = emit_array(ip_file, "", 1)
					if (has_geoip) emit_array(geoip_file, "geoip:", wrote == 0)
					printf "],\"outboundTag\":\"%s\"}", tag
				}
			}
		' "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}"
		return $?
	fi
	while IFS='|' read -r rule_id target_id domain_file source_type preset remark
	do
		[ -n "${target_id}" ] || continue
		[ -n "${domain_file}" ] || continue
		ip_file="${domain_file%.domains}.ips"
		geoip_file="${domain_file%.domains}.geoips"
		if [ "${backend}" = "geodata" ] && [ "${source_type}" = "builtin" ] && ! fss_shunt_is_custom_preset "${preset}"; then
			site_assets_csv="$(fss_shunt_preset_assets_csv "${preset}" site)"
			ip_assets_csv="$(fss_shunt_preset_assets_csv "${preset}" ip)"
			if [ -n "${site_assets_csv}" ]; then
				values_json="$(fss_shunt_csv_to_xray_refs "${site_assets_csv}" 'geosite:')"
				rule_line="$(fss_shunt_emit_routing_rule_line "domain" "${values_json}" "${target_id}" "$(fss_shunt_make_rule_tag "${rule_id}" domain)" 2>/dev/null || true)"
				if [ -n "${rule_line}" ]; then
					[ "${first_rule}" = "1" ] || printf ',\n'
					first_rule=0
					printf '%s' "${rule_line}"
				fi
			fi
			if [ -n "${ip_assets_csv}" ]; then
				values_json="$(fss_shunt_csv_to_xray_refs "${ip_assets_csv}" 'geoip:')"
				rule_line="$(fss_shunt_emit_routing_rule_line "ip" "${values_json}" "${target_id}" "$(fss_shunt_make_rule_tag "${rule_id}" ip)" 2>/dev/null || true)"
				if [ -n "${rule_line}" ]; then
					[ "${first_rule}" = "1" ] || printf ',\n'
					first_rule=0
					printf '%s' "${rule_line}"
				fi
			fi
			continue
		fi
		if [ -s "${domain_file}" ]; then
			[ "${first_rule}" = "1" ] || printf ',\n'
			first_rule=0
			printf '        {"type":"field","ruleTag":"%s","domain":' "fss_${rule_id}_domain"
			fss_shunt_json_array_from_file "${domain_file}" ''
			printf ',"outboundTag":"%s"}' "$(fss_shunt_target_outbound_tag "${target_id}")"
		fi
		if [ -s "${ip_file}" ] || [ -s "${geoip_file}" ]; then
			[ "${first_rule}" = "1" ] || printf ',\n'
			first_rule=0
			printf '        {"type":"field","ruleTag":"%s","ip":[' "fss_${rule_id}_ip"
			if [ -s "${ip_file}" ]; then
				fss_shunt_json_array_from_file "${ip_file}" '' | sed 's/^\[//; s/\]$//'
			fi
			if [ -s "${geoip_file}" ]; then
				[ -s "${ip_file}" ] && printf ','
				fss_shunt_json_array_from_file "${geoip_file}" 'geoip:' | sed 's/^\[//; s/\]$//'
			fi
			printf '],"outboundTag":"%s"}' "$(fss_shunt_target_outbound_tag "${target_id}")"
		fi
	done < "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}"
}

fss_shunt_write_hot_reload_state() {
	local out_file="${1:-${FSS_SHUNT_HOT_STATE_FILE}}"
	local backend=""
	local rule_id=""
	local target_id=""
	local domain_file=""
	local source_type=""
	local preset=""
	local remark=""
	local ip_file=""
	local geoip_file=""
	local site_assets_csv=""
	local ip_assets_csv=""
	local domain_rule_csv=""
	local ip_rule_csv=""
	local domain_rule_file=""
	local ip_rule_files=""

	[ -s "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}" ] || {
		: > "${out_file}"
		return 0
	}

	backend="$(fss_shunt_rule_backend)"
	: > "${out_file}" || return 1
	while IFS='|' read -r rule_id target_id domain_file source_type preset remark
	do
		[ -n "${rule_id}" ] || continue
		ip_file="${domain_file%.domains}.ips"
		geoip_file="${domain_file%.domains}.geoips"
		domain_rule_csv=""
		ip_rule_csv=""
		domain_rule_file="${domain_file}"
		ip_rule_files="${ip_file}${geoip_file:+,${geoip_file}}"
		if [ -s "${domain_file}" ]; then
			printf '%s|%s|%s|%s|%s|%s|%s\n' \
				"$(fss_shunt_make_rule_tag "${rule_id}" domain)" \
				"${target_id}" \
				"${domain_rule_file}" \
				"" \
				"${domain_rule_csv}" \
				"" \
				"prepend" >> "${out_file}"
		fi
		if [ -s "${ip_file}" ] || [ -s "${geoip_file}" ]; then
			printf '%s|%s|%s|%s|%s|%s|%s\n' \
				"$(fss_shunt_make_rule_tag "${rule_id}" ip)" \
				"${target_id}" \
				"" \
				"${ip_rule_files}" \
				"" \
				"${ip_rule_csv}" \
				"prepend" >> "${out_file}"
		fi
	done < "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}"

	printf '%s|%s|%s|%s|%s|%s|%s\n' \
		"fss_default" \
		"$(fss_shunt_get_effective_default_target)" \
		"" \
		"" \
		"" \
		"" \
		"append" >> "${out_file}"
}

fss_shunt_get_webtest_cache_meta() {
	local key="$1"

	[ -n "${key}" ] || return 1
	[ -f "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" | sed -n '1p'
}

fss_shunt_webtest_cache_node_is_fresh() {
	local node_id="$1"
	local cache_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
	local meta_file="${FSS_WEBTEST_CACHE_META_DIR}/${node_id}.meta"
	local current_rev=""
	local cached_rev=""
	local cache_linux_ver=""

	[ -n "${node_id}" ] || return 1
	[ -s "${cache_out}" ] || return 1
	[ -f "${meta_file}" ] || return 1
	[ -n "${LINUX_VER}" ] || LINUX_VER=$(uname -r|awk -F"." '{print $1$2}')
	current_rev="$(fss_get_node_field_plain "${node_id}" "_rev" 2>/dev/null)"
	[ -n "${current_rev}" ] || current_rev="0"
	cached_rev="$(sed -n 's/^node_rev=//p' "${meta_file}" | sed -n '1p')"
	[ -n "${cached_rev}" ] || cached_rev="0"
	cache_linux_ver="$(sed -n 's/^linux_ver=//p' "${meta_file}" | sed -n '1p')"
	[ "${cached_rev}" = "${current_rev}" ] || return 1
	[ "${cache_linux_ver}" = "${LINUX_VER}" ] || return 1
	return 0
}

fss_shunt_need_webtest_cache_rebuild() {
	local ids_file="$1"
	local node_id=""

	[ -f "${ids_file}" ] || return 0
	[ "$(fss_shunt_get_webtest_cache_meta gen_rev)" = "$FSS_WEBTEST_CACHE_GEN_REV" ] || return 0
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		fss_shunt_webtest_cache_node_is_fresh "${node_id}" || return 0
	done < "${ids_file}"
	return 1
}

fss_shunt_link_webtest_cache_outbounds() {
	local ids_file="$1"
	local node_id=""
	local cache_out=""

	[ -f "${ids_file}" ] || return 1
	rm -rf "${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}" >/dev/null 2>&1
	mkdir -p "${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}" || {
		fss_shunt_state_failed "runtime_artifact" "${ids_file}" "无法创建分流运行产物目录。"
		fss_shunt_runtime_artifact_lock_release
		return 1
	}
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		cache_out="${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json"
		[ -s "${cache_out}" ] || return 1
		ln -sf "${cache_out}" "${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${node_id}_outbounds.json" || return 1
	done < "${ids_file}"
	fss_shunt_start_runtime_helpers "${ids_file}" "${FSS_WEBTEST_CACHE_META_DIR}" "${FSS_WEBTEST_CACHE_NODE_DIR}" >/dev/null 2>&1 || true
}

fss_shunt_runtime_artifact_meta_get() {
	local key="$1"
	local meta_file="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/cache.meta"

	[ -n "${key}" ] || return 1
	[ -f "${meta_file}" ] || return 1
	sed -n "s/^${key}=//p" "${meta_file}" | sed -n '1p'
}

fss_shunt_log_node_tool_runtime_summary() {
	local native=""
	local shell=""
	local missing=""
	local other=""
	local reasons=""

	native="$(fss_shunt_runtime_artifact_meta_get "builder_native")"
	shell="$(fss_shunt_runtime_artifact_meta_get "builder_shell")"
	missing="$(fss_shunt_runtime_artifact_meta_get "builder_missing")"
	other="$(fss_shunt_runtime_artifact_meta_get "builder_other")"
	reasons="$(fss_shunt_runtime_artifact_meta_get "builder_shell_reasons")"
	[ -n "${native}${shell}${missing}${other}${reasons}" ] || return 0
	[ -n "${native}" ] || native="0"
	[ -n "${shell}" ] || shell="0"
	[ -n "${missing}" ] || missing="0"
	[ -n "${other}" ] || other="0"
	fss_shunt_log "ℹ️node-tool运行产物摘要：native ${native}，shell ${shell}，missing ${missing}，other ${other}。"
	[ "${shell}" = "0" ] || [ -z "${reasons}" ] || fss_shunt_log "ℹ️shell回退原因：${reasons}"
}

fss_shunt_stop_runtime_artifact_helpers() {
	local stop_script=""

	for stop_script in "${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}"/nodes/*_stop.sh
	do
		[ -x "${stop_script}" ] || continue
		sh "${stop_script}" >/dev/null 2>&1 || true
	done
}

fss_shunt_start_runtime_helpers() {
	local ids_file="$1"
	local meta_dir="$2"
	local node_dir="$3"
	local node_id=""
	local meta_file=""
	local start_script=""
	local has_start=""
	local started=0

	[ -f "${ids_file}" ] || return 0
	[ -n "${meta_dir}" ] || return 0
	[ -n "${node_dir}" ] || return 0
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		meta_file="${meta_dir}/${node_id}.meta"
		start_script="${node_dir}/${node_id}_start.sh"
		[ -f "${meta_file}" ] || continue
		# AnyTLS/TUIC/SSR shunt nodes are managed by dedicated sidecar launchers in start_xray_launch / hot_reload.
		grep -Eq '^node_type=(1|7|9)$' "${meta_file}" 2>/dev/null && continue
		has_start="$(sed -n 's/^has_start=//p' "${meta_file}" | sed -n '1p')"
		[ "${has_start}" = "1" ] || continue
		[ -x "${start_script}" ] || continue
		sh "${start_script}" >/dev/null 2>&1 || continue
		started=$((started + 1))
	done < "${ids_file}"
	[ "${started}" -gt 0 ] && fss_shunt_log "ℹ️已启动 ${started} 个分流节点辅助进程。"
	return 0
}

fss_shunt_start_runtime_artifact_helpers() {
	fss_shunt_start_runtime_helpers "$1" "${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/meta" "${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/nodes"
}

fss_shunt_runtime_artifacts_ready_for_ids() {
	local ids_file="$1"
	local node_id=""
	local artifact_out=""
	local meta_file="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/cache.meta"
	local cur_ts=""

	[ -f "${ids_file}" ] || return 1
	[ -f "${meta_file}" ] || return 1
	grep -Fxq "gen_rev=$FSS_SHUNT_CACHE_GEN_REV" "$meta_file" || return 1
	cur_ts="$(fss_get_node_config_ts 2>/dev/null || true)"
	if [ -n "${cur_ts}" ] && [ "${cur_ts}" != "0" ]; then
		grep -Fxq "node_config_ts=${cur_ts}" "$meta_file" || return 1
	fi
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		artifact_out="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/nodes/${node_id}_outbounds.json"
		[ -s "${artifact_out}" ] || return 1
	done < "${ids_file}"
	return 0
}

fss_shunt_try_prepare_node_tool_runtime_artifacts() {
	local ids_file="$1"
	local node_tool=""
	local node_id=""
	local artifact_out=""
	local ret=0

	[ -f "${ids_file}" ] || return 1
	node_tool="$(fss_pick_node_tool 2>/dev/null)" || return 1
	fss_node_tool_supports_command "${node_tool}" "runtime-artifact" || return 1
	fss_shunt_runtime_artifact_lock_acquire || return 1
	if ! fss_shunt_runtime_artifacts_ready_for_ids "${ids_file}"; then
		fss_shunt_state_begin "runtime_artifact" "${ids_file}" "检测到分流运行产物缺失或已过期，开始重建。"
		fss_shunt_log "ℹ️检测到分流运行产物缺失或已过期，开始重建。"
		fss_shunt_state_phase "build" "runtime_artifact" "${ids_file}" "正在生成当前分流所需节点运行产物。"
		fss_shunt_log "ℹ️正在生成当前分流所需节点运行产物。"
		"${node_tool}" runtime-artifact \
			--profile shunt \
			--effective \
			--ids-file "${ids_file}" \
			--output-dir "${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}" >/dev/null 2>&1 || ret=1
	else
		fss_shunt_log "ℹ️等待中的节点运行产物已就绪，继续复用。"
	fi
	[ "${ret}" = "0" ] || {
		fss_shunt_state_failed "runtime_artifact" "${ids_file}" "分流运行产物重建失败。"
		fss_shunt_runtime_artifact_lock_release
		return 1
	}
	rm -rf "${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}" >/dev/null 2>&1
	mkdir -p "${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}" || return 1
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		artifact_out="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/nodes/${node_id}_outbounds.json"
		[ -s "${artifact_out}" ] || {
			fss_shunt_state_failed "runtime_artifact" "${ids_file}" "分流运行产物缺少必要节点出站。"
			fss_shunt_runtime_artifact_lock_release
			return 1
		}
		ln -sf "${artifact_out}" "${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${node_id}_outbounds.json" || {
			fss_shunt_state_failed "runtime_artifact" "${ids_file}" "无法链接分流运行产物。"
			fss_shunt_runtime_artifact_lock_release
			return 1
		}
	done < "${ids_file}"
	fss_shunt_start_runtime_artifact_helpers "${ids_file}" >/dev/null 2>&1 || true
	fss_shunt_state_ready "runtime_artifact" "${ids_file}" "分流运行产物已就绪。"
	fss_shunt_runtime_artifact_lock_release
	fss_shunt_log "ℹ️通过node-tool生成shunt统一运行产物。"
	fss_shunt_log_node_tool_runtime_summary
	return 0
}

fss_shunt_try_prepare_webtest_outbounds() {
	local ids_file="$1"

	[ -f "${ids_file}" ] || return 1
	if fss_shunt_try_prepare_node_tool_runtime_artifacts "${ids_file}"; then
		return 0
	fi
	fss_refresh_node_json_cache >/dev/null 2>&1 || return 1
	if fss_shunt_need_webtest_cache_rebuild "${ids_file}"; then
		fss_shunt_log "复用webtest节点配置缓存：检测到缺失或过期，开始增量更新。"
		sh "${FSS_SHUNT_WEBTEST_HELPER}" ensure_cache_ids_file "${ids_file}" >/dev/null 2>&1 || return 1
	fi
	fss_shunt_link_webtest_cache_outbounds "${ids_file}" || return 1
}

fss_shunt_prune_runtime_targets_by_cache() {
	local tmp_targets="${FSS_SHUNT_RUNTIME_TARGET_FILE}.tmp.$$"
	local tmp_active="${FSS_SHUNT_RUNTIME_ACTIVE_FILE}.tmp.$$"
	local node_id=""
	local runtime_out=""
	local missing=0

	[ -f "${FSS_SHUNT_RUNTIME_TARGET_FILE}" ] || return 0
	: > "${tmp_targets}" || return 1
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		runtime_out="${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${node_id}_outbounds.json"
		[ -s "${runtime_out}" ] || { missing=1; continue; }
		echo "${node_id}" >> "${tmp_targets}"
	done < "${FSS_SHUNT_RUNTIME_TARGET_FILE}"
	if [ "${missing}" = 0 ]; then
		rm -f "${tmp_targets}"
		return 0
	fi
	# DIRECT and REJECT are built-in outbounds and have no node cache entry.
	awk -F '|' 'FILENAME == ARGV[1] {keep[$1]=1; next} keep[$2] || $2=="DIRECT" || $2=="REJECT"' \
		"${tmp_targets}" "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}" > "${tmp_active}" || return 1
	fss_shunt_rebuild_proxy_domains "${tmp_active}" "${tmp_active}.proxy" || return 1
	mv -f "${tmp_targets}" "${FSS_SHUNT_RUNTIME_TARGET_FILE}" &&
		mv -f "${tmp_active}" "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}"
}

fss_shunt_sync_anytls_config() {
	local current_id="$1"
	local ids_file="${FSS_SHUNT_RUNTIME_DIR}/cache_ids.txt"
	local out_conf="/tmp/anytls_shunt.json"
	local tmp_conf="${out_conf}.tmp.$$"
	local jq_bin=""
	local ep_files=""
	local node_id=""
	local ep=""
	local count=0

	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || return 0
	if [ -f "${ids_file}" ]; then
		while IFS= read -r node_id; do
			[ -n "${node_id}" ] || continue
			ep="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/nodes/${node_id}_anytls_endpoint.json"
			[ -s "${ep}" ] || ep="${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${node_id}_anytls_endpoint.json"
			if [ -s "${ep}" ]; then
				ep_files="${ep_files} ${ep}"
				count=$((count + 1))
			fi
		done < "${ids_file}"
	fi
	if [ "${count}" -eq 0 ]; then
		rm -f "${out_conf}" >/dev/null 2>&1
		return 0
	fi
	# shellcheck disable=SC2086
	"${jq_bin}" -s '{endpoints: .}' ${ep_files} > "${tmp_conf}" 2>/dev/null || {
		rm -f "${tmp_conf}" >/dev/null 2>&1
		return 1
	}
	mv -f "${tmp_conf}" "${out_conf}"
	return 0
}

fss_shunt_stop_anytls_sidecar() {
	local pid_file="/var/run/anytls_shunt.pid"
	local pid=""
	if [ -s "${pid_file}" ]; then
		read -r pid < "${pid_file}" 2>/dev/null || true
		[ -n "${pid}" ] && kill "${pid}" >/dev/null 2>&1 || true
		rm -f "${pid_file}" >/dev/null 2>&1
	fi
	rm -f /tmp/anytls_shunt.md5 >/dev/null 2>&1
}

fss_shunt_start_anytls_sidecar() {
	local out_conf="/tmp/anytls_shunt.json"
	local pid_file="/var/run/anytls_shunt.pid"
	local md5_file="/tmp/anytls_shunt.md5"
	local cur_md5="" old_md5="" old_pid="" new_pid="" ep_count=0 last_port="" last_port_hex="" _w=0
	local jq_bin=""

	if [ ! -s "${out_conf}" ] || [ ! -x "/koolshare/bin/anytls-zig" ]; then
		fss_shunt_stop_anytls_sidecar
		return 0
	fi
	cur_md5="$(md5sum "${out_conf}" 2>/dev/null | awk '{print $1}')"
	[ -s "${md5_file}" ] && read -r old_md5 < "${md5_file}" 2>/dev/null || true
	[ -s "${pid_file}" ] && read -r old_pid < "${pid_file}" 2>/dev/null || true
	if [ -n "${old_pid}" ] && kill -0 "${old_pid}" 2>/dev/null && [ -n "${cur_md5}" ] && [ "${cur_md5}" = "${old_md5}" ]; then
		return 0
	fi
	[ -n "${old_pid}" ] && kill "${old_pid}" >/dev/null 2>&1 || true
	rm -f "${pid_file}" >/dev/null 2>&1

	jq_bin="$(fss_pick_jq_bin)"
	if [ -n "${jq_bin}" ]; then
		local _meta=""
		_meta="$("${jq_bin}" -r '[(.endpoints | length | tostring), (.endpoints[-1].listen // "")] | join("\t")' "${out_conf}" 2>/dev/null || true)"
		ep_count="${_meta%%	*}"
		[ -n "${ep_count}" ] || ep_count=0
		last_port="${_meta#*	}"
		last_port="${last_port##*:}"
	fi
	fss_shunt_log "开启 anytls-zig 分流旁路进程（承载 ${ep_count} 个 AnyTLS 出站）..."
	/koolshare/bin/anytls-zig -c "${out_conf}" >/dev/null 2>&1 8>&- 9>&- &
	new_pid=$!
	printf '%s\n' "${new_pid}" > "${pid_file}"
	printf '%s\n' "${cur_md5}" > "${md5_file}"

	case "${last_port}" in
	''|*[!0-9]*) last_port="" ;;
	esac
	if [ -n "${last_port}" ] && [ -x /koolshare/bin/proc-tool ]; then
		/koolshare/bin/proc-tool wait --pid "${new_pid}" --port "${last_port}" --proto tcp --timeout-ms 2000 >/dev/null 2>&1
		case $? in
		0) return 0 ;;
		2) return 1 ;;
		esac
		kill -0 "${new_pid}" 2>/dev/null
		return $?
	fi
	[ -n "${last_port}" ] && last_port_hex="$(printf '%04X' "${last_port}" 2>/dev/null)" || last_port_hex=""
	_w=0
	while [ "${_w}" -lt 20 ]; do
		kill -0 "${new_pid}" 2>/dev/null || return 1
		if [ -z "${last_port_hex}" ] || grep -q ":${last_port_hex} " /proc/net/tcp 2>/dev/null; then
			return 0
		fi
		usleep 100000 2>/dev/null || sleep 1
		_w=$((_w + 1))
	done
	kill -0 "${new_pid}" 2>/dev/null
}

fss_shunt_merge_and_reload_anytls_sidecar() {
	local ep_file="$1"
	local out_conf="/tmp/anytls_shunt.json"
	local tmp_conf="${out_conf}.tmp.$$"
	local jq_bin=""

	[ -s "${ep_file}" ] || return 1
	jq_bin="$(fss_pick_jq_bin)"
	[ -n "${jq_bin}" ] || return 1
	if [ -s "${out_conf}" ]; then
		"${jq_bin}" --slurpfile ep "${ep_file}" '
			.endpoints = ([.endpoints[] | select(.listen != $ep[0].listen)] + [$ep[0]])
		' "${out_conf}" > "${tmp_conf}" 2>/dev/null || {
			rm -f "${tmp_conf}" >/dev/null 2>&1
			return 1
		}
	else
		"${jq_bin}" '{endpoints: [.]}' "${ep_file}" > "${tmp_conf}" 2>/dev/null || {
			rm -f "${tmp_conf}" >/dev/null 2>&1
			return 1
		}
	fi
	mv -f "${tmp_conf}" "${out_conf}"
	fss_shunt_start_anytls_sidecar
}

FSS_SHUNT_SIDECAR_DIR="/var/run/fss_shunt_sidecars"
FSS_SHUNT_SIDECAR_WANTED_FILE="${FSS_SHUNT_RUNTIME_DIR}/sidecars_wanted.tsv"

fss_shunt_stop_one_sidecar() {
	local proto="$1"
	local node_id="$2"
	local pid_file="${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.pid"
	local pid=""

	if [ -s "${pid_file}" ]; then
		read -r pid < "${pid_file}" 2>/dev/null || true
		[ -n "${pid}" ] && kill "${pid}" >/dev/null 2>&1 || true
	fi
	rm -f "${pid_file}" "${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.md5" "${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.port" "${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.json" >/dev/null 2>&1
}

fss_shunt_stop_protocol_sidecars() {
	local pid_file="" pid=""
	[ -d "${FSS_SHUNT_SIDECAR_DIR}" ] || return 0
	for pid_file in "${FSS_SHUNT_SIDECAR_DIR}"/*.pid; do
		[ -f "${pid_file}" ] || continue
		read -r pid < "${pid_file}" 2>/dev/null || true
		[ -n "${pid}" ] && kill "${pid}" >/dev/null 2>&1 || true
	done
	rm -rf "${FSS_SHUNT_SIDECAR_DIR}" >/dev/null 2>&1
}

# A TUIC process can be alive for several seconds before QUIC is
# connected. Never accept another process's socket or just a live PID.
fss_shunt_tuic_owned() {
	local pid="$1" cfg="$2"
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	[ "$pid" -gt 1 ] && { [ "/proc/$pid/exe" -ef /koolshare/bin/tuic-client ] || { [ -L "/proc/$pid/exe" ] && [ ! -e "/proc/$pid/exe" ] && [ "$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | sed -n '1p')" -ef /koolshare/bin/tuic-client ]; }; } &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | awk -v cfg="$cfg" 'prev=="-c" && $0==cfg{ok=1}{prev=$0}END{exit !ok}'
}

fss_shunt_tuic_wait() {
	local pid="$1" port="$2" cfg="$3" timeout="$4" hex inode fd
	if [ -x /koolshare/bin/proc-tool ]; then
		/koolshare/bin/proc-tool wait --pid "$pid" --port "$port" --proto tcp4 --bind local4 --timeout-ms "$timeout" >/dev/null 2>&1 &&
			fss_shunt_tuic_owned "$pid" "$cfg"
		return $?
	fi
	hex=$(printf '%04X' "$port") || return 1
	while kill -0 "$pid" 2>/dev/null; do
		inode=$(awk -v p="$hex" '$2=="0100007F:"p && $4=="0A"{print $10;exit}' /proc/net/tcp)
		if [ -n "$inode" ]; then
			for fd in /proc/"$pid"/fd/*; do
				if [ "$(readlink "$fd")" = "socket:[$inode]" ]; then
					fss_shunt_tuic_owned "$pid" "$cfg"
					return $?
				fi
			done
			return 1
		fi
		[ "$timeout" -gt 0 ] || return 1
		if usleep 100000 2>/dev/null; then timeout=$((timeout-100))
		else sleep 1; timeout=$((timeout-1000)); fi
	done
	return 1
}

fss_shunt_start_one_sidecar() {
	local proto="$1"
	local node_id="$2"
	local port="$3"
	local src_conf="$4"
	local bin=""
	local dst_conf="" pid_file="" md5_file="" port_file=""
	local cur_md5="" old_md5="" old_pid="" new_pid="" port_hex="" _w=0

	case "${proto}" in
	tuic) bin="/koolshare/bin/tuic-client" ;;
	ssr) bin="/koolshare/bin/rss-local" ;;
	*) return 1 ;;
	esac
	[ -x "${bin}" ] && [ -s "${src_conf}" ] || return 1
	case "${port}" in ''|*[!0-9]*) return 1 ;; esac

	mkdir -p "${FSS_SHUNT_SIDECAR_DIR}" >/dev/null 2>&1 || return 1
	chmod 700 "${FSS_SHUNT_SIDECAR_DIR}" >/dev/null 2>&1 || true
	dst_conf="${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.json"
	pid_file="${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.pid"
	md5_file="${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.md5"
	port_file="${FSS_SHUNT_SIDECAR_DIR}/${proto}_${node_id}.port"

	cur_md5="$(md5sum "${src_conf}" 2>/dev/null | awk '{print $1}')"
	[ -s "${md5_file}" ] && read -r old_md5 < "${md5_file}" 2>/dev/null || true
	[ -s "${pid_file}" ] && read -r old_pid < "${pid_file}" 2>/dev/null || true
	if [ "$proto" = tuic ] && ! fss_shunt_tuic_owned "$old_pid" "$dst_conf"; then
		old_pid=""
	fi
	if [ -n "${old_pid}" ] && kill -0 "${old_pid}" 2>/dev/null && [ -n "${cur_md5}" ] && [ "${cur_md5}" = "${old_md5}" ]; then
		[ "$proto" != tuic ] || fss_shunt_tuic_wait "$old_pid" "$port" "$dst_conf" 10000
		return $?
	fi
	[ -n "${old_pid}" ] && kill "${old_pid}" >/dev/null 2>&1 || true
	rm -f "${pid_file}" >/dev/null 2>&1

	(umask 077; cp -f "${src_conf}" "${dst_conf}") || return 1
	if [ "${proto}" = "tuic" ]; then
		"${bin}" -c "${dst_conf}" >/dev/null 2>&1 8>&- 9>&- &
	else
		"${bin}" -b 127.0.0.1 -l "${port}" -c "${dst_conf}" -u >/dev/null 2>&1 8>&- 9>&- &
	fi
	new_pid=$!
	printf '%s\n' "${new_pid}" > "${pid_file}"
	printf '%s\n' "${cur_md5}" > "${md5_file}"
	printf '%s\n' "${port}" > "${port_file}"

	if [ "$proto" = tuic ]; then
		fss_shunt_tuic_wait "$new_pid" "$port" "$dst_conf" 10000 && return 0
		if fss_shunt_tuic_owned "$new_pid" "$dst_conf"; then
			kill "$new_pid" 2>/dev/null || :
		fi
		rm -f "$pid_file" "$md5_file" "$port_file" "$dst_conf"
		return 1
	fi
	if [ -x /koolshare/bin/proc-tool ]; then
		/koolshare/bin/proc-tool wait --pid "${new_pid}" --port "${port}" --proto tcp --timeout-ms 2500 >/dev/null 2>&1
		case $? in
		0) return 0 ;;
		2) return 1 ;;
		esac
		kill -0 "${new_pid}" 2>/dev/null
		return $?
	fi
	port_hex="$(printf '%04X' "${port}" 2>/dev/null || true)"
	_w=0
	while [ "${_w}" -lt 25 ]; do
		kill -0 "${new_pid}" 2>/dev/null || return 1
		if [ -z "${port_hex}" ] || grep -q ":${port_hex} " /proc/net/tcp 2>/dev/null; then
			return 0
		fi
		usleep 100000 2>/dev/null || sleep 1
		_w=$((_w + 1))
	done
	kill -0 "${new_pid}" 2>/dev/null
}

fss_shunt_sync_protocol_sidecar_configs() {
	local ids_file="${FSS_SHUNT_RUNTIME_DIR}/cache_ids.txt"
	local wanted_file="${FSS_SHUNT_SIDECAR_WANTED_FILE}"
	local tmp_wanted="${wanted_file}.tmp.$$"
	local node_id="" meta_file="" ntype="" port="" conf=""

	mkdir -p "${FSS_SHUNT_RUNTIME_DIR}" "${FSS_SHUNT_SIDECAR_DIR}" >/dev/null 2>&1 || return 1
	chmod 700 "${FSS_SHUNT_SIDECAR_DIR}" >/dev/null 2>&1 || true
	: > "${tmp_wanted}" || return 1
	if [ -f "${ids_file}" ]; then
		while IFS= read -r node_id; do
			[ -n "${node_id}" ] || continue
			meta_file="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/meta/${node_id}.meta"
			[ -f "${meta_file}" ] || continue
			ntype=""; port=""
			local _mk="" _mv=""
			while IFS='=' read -r _mk _mv; do
				case "${_mk}" in
				node_type) [ -n "${ntype}" ] || ntype="${_mv}" ;;
				start_port) [ -n "${port}" ] || port="${_mv}" ;;
				esac
			done < "${meta_file}"
			if [ "${ntype}" = "7" ]; then
				conf="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/nodes/${node_id}_tuic.json"
				[ -s "${conf}" ] && printf 'tuic\t%s\t%s\t%s\n' "${node_id}" "${port}" "${conf}" >> "${tmp_wanted}"
			elif [ "${ntype}" = "1" ]; then
				conf="${FSS_SHUNT_RUNTIME_ARTIFACT_DIR}/nodes/${node_id}_ssr.json"
				[ -s "${conf}" ] && printf 'ssr\t%s\t%s\t%s\n' "${node_id}" "${port}" "${conf}" >> "${tmp_wanted}"
			fi
		done < "${ids_file}"
	fi
	mv -f "${tmp_wanted}" "${wanted_file}"
	return 0
}

fss_shunt_start_protocol_sidecars() {
	local wanted_file="${FSS_SHUNT_SIDECAR_WANTED_FILE}"
	local pid_file="" base="" proto="" node_id="" port="" conf=""
	local tuic_started=0 ssr_started=0 rc=0

	if [ ! -s "${wanted_file}" ]; then
		fss_shunt_stop_protocol_sidecars
		return 0
	fi
	for pid_file in "${FSS_SHUNT_SIDECAR_DIR}"/*.pid; do
		[ -f "${pid_file}" ] || continue
		base="${pid_file##*/}"
		base="${base%.pid}"
		proto="${base%%_*}"
		node_id="${base#*_}"
		if ! grep -Eq "^${proto}	${node_id}	" "${wanted_file}" 2>/dev/null; then
			fss_shunt_stop_one_sidecar "${proto}" "${node_id}"
		fi
	done
	while IFS="$(printf '\t')" read -r proto node_id port conf; do
		[ -n "${proto}" ] && [ -n "${node_id}" ] || continue
		if fss_shunt_start_one_sidecar "${proto}" "${node_id}" "${port}" "${conf}"; then
			[ "${proto}" = "tuic" ] && tuic_started=$((tuic_started + 1))
			[ "${proto}" = "ssr" ] && ssr_started=$((ssr_started + 1))
		else
			fss_shunt_log "⚠️${proto} 分流旁路节点 ${node_id}（端口 ${port}）启动失败。"
			rc=1
		fi
	done < "${wanted_file}"
	[ "${tuic_started}" -gt 0 ] && fss_shunt_log "开启 tuic-client 分流旁路进程（共 ${tuic_started} 个 TUIC 出站）..."
	[ "${ssr_started}" -gt 0 ] && fss_shunt_log "开启 rss-local 分流旁路进程（共 ${ssr_started} 个 SSR 出站）..."
	return "${rc}"
}

fss_shunt_prepare_outbound_cache() {
	local current_id="$1"
	local runtime_out="${FSS_SHUNT_RUNTIME_OUTBOUND_DIR}/${current_id}_outbounds.json"
	local ids_file="${FSS_SHUNT_RUNTIME_DIR}/cache_ids.txt"
	local node_id=""
	local default_target=""

	: > "${ids_file}" || return 1
	echo "${current_id}" >> "${ids_file}"
	default_target="$(fss_shunt_get_effective_default_target 2>/dev/null)"
	if [ -n "${default_target}" ] && ! fss_shunt_target_is_special "${default_target}"; then
		echo "${default_target}" >> "${ids_file}"
	fi
	if [ -f "${FSS_SHUNT_RUNTIME_TARGET_FILE}" ]; then
		while IFS= read -r node_id
		do
			[ -n "${node_id}" ] || continue
			echo "${node_id}" >> "${ids_file}"
		done < "${FSS_SHUNT_RUNTIME_TARGET_FILE}"
	fi
	sort -u "${ids_file}" -o "${ids_file}" 2>/dev/null || true
	fss_shunt_expand_chain_ids "${ids_file}" || return 1
	fss_shunt_validate_protocol_quotas "${ids_file}" || return 1
	if fss_shunt_try_prepare_webtest_outbounds "${ids_file}"; then
		[ -s "${runtime_out}" ] || return 1
		fss_shunt_prune_runtime_targets_by_cache
		return $?
	fi
	fss_shunt_log "⚠️复用webtest节点配置缓存失败，无法继续构建shunt运行时出站。"
	return 1
}

fss_shunt_build_xray_config() {
	local config_file="$1"
	local current_id="$2"
	local current_tag="proxy${current_id}"
	local default_target=""
	local default_outbound_tag=""
	local tmp_file="${config_file}.tmp.$$"
	local dns_rule=""
	local internal_rules=""
	local route_rules_file="${tmp_file}.rules"
	local build_started=0
	local build_elapsed=0

	[ -n "${config_file}" ] || return 1
	[ -n "${current_id}" ] || return 1
	fss_shunt_mode_selected || return 1
	build_started="$(date +%s)"
	fss_shunt_validate_current_node "${current_id}" || return 1
	fss_shunt_prepare_runtime || return 1

	local node_tool=""
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] && node_tool="$(fss_pick_node_tool 2>/dev/null)" && fss_node_tool_supports_command "${node_tool}" "build-shunt-config"; then
		local nt_backend="" nt_tuic_lim=0 nt_ssr_lim=0 nt_arch_label="32位"
		local nt_out="" nt_err_file="${tmp_file}.nt_err" nt_rc=0
		local nt_rebuilt=0 nt_pruned=0 nt_helpers=0 nt_native=0 nt_shell=0 nt_missing=0 nt_other=0
		local _k="" _v=""
		default_target="$(fss_shunt_get_effective_default_target 2>/dev/null || true)"
		[ -n "${default_target}" ] || default_target="${current_id}"
		nt_backend="$(fss_shunt_rule_backend)"
		nt_tuic_lim="$(fss_shunt_protocol_limit 7)"
		nt_ssr_lim="$(fss_shunt_protocol_limit 1)"
		fss_shunt_is_64bit_arch && nt_arch_label="64位"
		fss_shunt_runtime_artifact_lock_acquire || return 1
		nt_out="$("${node_tool}" build-shunt-config \
			--id "${current_id}" \
			--default-target "${default_target}" \
			--runtime-dir "${FSS_SHUNT_RUNTIME_DIR}" \
			--output "${tmp_file}" \
			--backend "${nt_backend}" \
			--presets-file "${FSS_SHUNT_META_PRESETS_FILE}" \
			--anytls-conf "/tmp/anytls_shunt.json" \
			--tuic-limit "${nt_tuic_lim}" \
			--ssr-limit "${nt_ssr_lim}" \
			--arch-label "${nt_arch_label}" 2>"${nt_err_file}")" || nt_rc=$?
		if [ "${nt_rc}" -eq 0 ] && [ -s "${tmp_file}" ]; then
			while IFS='=' read -r _k _v; do
				case "${_k}" in
				rebuilt) nt_rebuilt="${_v}" ;;
				pruned) nt_pruned="${_v}" ;;
				helpers) nt_helpers="${_v}" ;;
				native) nt_native="${_v}" ;;
				shell) nt_shell="${_v}" ;;
				missing) nt_missing="${_v}" ;;
				other) nt_other="${_v}" ;;
				esac
			done <<-EOF_NT_SHUNT
${nt_out}
EOF_NT_SHUNT
			if [ "${nt_helpers}" = "1" ]; then
				fss_shunt_start_runtime_artifact_helpers "${FSS_SHUNT_RUNTIME_DIR}/cache_ids.txt" >/dev/null 2>&1 || true
			fi
			if [ "${nt_pruned}" = "1" ] && [ -f "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}" ]; then
				fss_shunt_rebuild_proxy_domains "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}" "${FSS_SHUNT_RUNTIME_ACTIVE_FILE}.proxy.$$" >/dev/null 2>&1 || true
			fi
			fss_shunt_state_ready "runtime_artifact" "${FSS_SHUNT_RUNTIME_DIR}/cache_ids.txt" "分流运行产物已就绪。"
			fss_shunt_runtime_artifact_lock_release
			rm -f "${nt_err_file}" >/dev/null 2>&1
			if [ "${nt_rebuilt}" = "1" ]; then
				fss_shunt_log "ℹ️通过node-tool重建shunt统一运行产物与配置（native ${nt_native}，shell ${nt_shell}，missing ${nt_missing}，other ${nt_other}）。"
			else
				fss_shunt_log "ℹ️通过node-tool复用shunt运行产物并生成配置（native ${nt_native}，shell ${nt_shell}，missing ${nt_missing}，other ${nt_other}）。"
			fi
			mv -f "${tmp_file}" "${config_file}"
			build_elapsed=$(( $(date +%s) - build_started ))
			fss_shunt_log "xray分流配置已生成，用时${build_elapsed}s。"
			return 0
		fi
		fss_shunt_runtime_artifact_lock_release
		if [ -s "${nt_err_file}" ]; then
			local _err_line=""
			while IFS= read -r _err_line; do
				[ -n "${_err_line}" ] && fss_shunt_log "${_err_line}"
			done < "${nt_err_file}"
		fi
		rm -f "${nt_err_file}" "${tmp_file}" >/dev/null 2>&1
		return 1
	fi

	fss_shunt_prepare_outbound_cache "${current_id}" || return 1
	fss_shunt_sync_anytls_config "${current_id}" || return 1
	fss_shunt_sync_protocol_sidecar_configs || return 1
	fss_shunt_write_hot_reload_state >/dev/null 2>&1 || true
	default_target="$(fss_shunt_get_effective_default_target)"
	if fss_shunt_target_is_direct "${default_target}"; then
		default_outbound_tag="direct"
	else
		[ -n "${default_target}" ] || default_target="${current_id}"
		default_outbound_tag="proxy${default_target}"
	fi

	cat > "${tmp_file}" <<-EOF2
	{
	  "log": {
	    "access": "none",
	    "error": "none",
	    "loglevel": "warning"
	  },
	  "api": {
	    "tag": "api",
	    "services": ["StatsService", "HandlerService", "RoutingService"]
	  },
	  "stats": {},
	  "policy": {
	    "system": {
	      "statsOutboundUplink": true,
	      "statsOutboundDownlink": true
	    }
	  },
	  "inbounds": [
	    {
	      "tag": "socks-in",
	      "port": 23456,
	      "listen": "127.0.0.1",
	      "protocol": "socks",
	      "settings": {
	        "auth": "noauth",
	        "udp": true,
	        "ip": "127.0.0.1"
	      }
	    },
	    {
	      "tag": "tproxy-in",
	      "listen": "0.0.0.0",
	      "port": 3333,
	      "protocol": "dokodemo-door",
	      "settings": {
	        "network": "tcp,udp",
	        "followRedirect": true
	      },
	      "sniffing": {
	        "enabled": true,
	        "destOverride": ["http", "tls"],
	        "routeOnly": true
	      }
	    },
	    {
	      "tag": "api-in",
	      "listen": "127.0.0.1",
	      "port": 10085,
	      "protocol": "dokodemo-door",
	      "settings": {
	        "address": "127.0.0.1"
	      }
	    }
	  ],
	  "outbounds": [
EOF2
	fss_shunt_emit_outbounds_json "${current_id}" >> "${tmp_file}" || {
		rm -f "${tmp_file}" "${route_rules_file}" >/dev/null 2>&1
		return 1
	}
	cat >> "${tmp_file}" <<-EOF2
	  ,
	    {"tag":"api","protocol":"freedom","settings":{}}
	  ],
	  "routing": {
	    "domainStrategy": "AsIs",
	    "rules": [
	      {"type":"field","ruleTag":"fss_socks_in","inboundTag":["socks-in"],"outboundTag":"${current_tag}"},
	      {"type":"field","inboundTag":["api-in"],"outboundTag":"api"}
EOF2
	internal_rules="$(fss_shunt_emit_internal_policy_route_rules "${current_id}")"
	if [ -n "${internal_rules}" ]; then
		printf ',\n%s\n' "${internal_rules}" >> "${tmp_file}"
	fi
	fss_shunt_emit_routing_rules_json > "${route_rules_file}" 2>/dev/null
	if [ -s "${route_rules_file}" ]; then
		printf ',\n' >> "${tmp_file}"
		cat "${route_rules_file}" >> "${tmp_file}"
		printf '\n' >> "${tmp_file}"
	fi
	cat >> "${tmp_file}" <<-EOF2
	,
	      {"type":"field","ruleTag":"fss_default","network":"tcp,udp","outboundTag":"${default_outbound_tag}"}
	    ]
	  }
	}
EOF2
	rm -f "${route_rules_file}" >/dev/null 2>&1
	if ! fss_xray_update_runtime_config "${tmp_file}"; then
		rm -f "${tmp_file}"
		return 1
	fi
	mv -f "${tmp_file}" "${config_file}"
	build_elapsed=$(( $(date +%s) - build_started ))
	fss_shunt_log "xray分流配置已生成，用时${build_elapsed}s。"
}
