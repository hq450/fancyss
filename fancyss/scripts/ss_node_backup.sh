#!/bin/sh
# Lazy-loaded node backup/restore module (loaded on demand by ss_node_common.sh).

fss_prepare_backup_node_json() {
	if [ "$#" -gt 0 ]; then
		printf '%s' "$1"
	else
		cat
	fi | jq -c '
		with_entries(select(.value != "" and .value != null))
		| del(
			.server_ip,
			.latency,
			.ping,
			._schema,
			._rev,
			._updated_at,
			._migrated_from,
			._created_at
		)
		| if ((.type // "") == "4" and ((.xray_prot // "") == "")) then .xray_prot = "vless" else . end
	' | fss_prune_node_json
}


. "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_shunt_backup.sh"

fss_node_v2_to_legacy_script_lines() {
	local node_index="$1"
	local node_json

	node_json=$(cat)
	[ -z "${node_json}" ] && return 0

	printf '%s' "${node_json}" | jq -r --arg idx "${node_index}" '
		def is_runtime: . == "server_ip" or . == "latency" or . == "ping";
		def is_bool: . == "v2ray_use_json" or . == "v2ray_mux_enable" or . == "v2ray_network_security_ai" or . == "v2ray_network_security_alpn_h3" or . == "v2ray_network_security_alpn_h2" or . == "v2ray_network_security_alpn_http" or . == "xray_use_json" or . == "xray_network_security_ai" or . == "xray_network_security_alpn_h3" or . == "xray_network_security_alpn_h2" or . == "xray_network_security_alpn_http" or . == "xray_show" or . == "trojan_ai" or . == "trojan_alpn_h3" or . == "trojan_alpn_h2" or . == "trojan_alpn_http" or . == "trojan_tfo" or . == "hy2_ai" or . == "hy2_tfo" or . == "anytls_ai";
		def is_b64: . == "password" or . == "naive_pass" or . == "v2ray_json" or . == "xray_json" or . == "tuic_json";
		def need_compact_json: . == "v2ray_json" or . == "xray_json" or . == "tuic_json";
		def compact_json_string: try (fromjson | tojson) catch .;
		to_entries[]
		| select(.key | startswith("_") | not)
		| select(.key | is_runtime | not)
		| .key as $k
		| (.value | if type == "string" then . else tostring end) as $v0
		| select($v0 != "")
		| select(($k | is_bool | not) or $v0 == "1")
		| (
			if ($k | is_b64) then
				(if ($k | need_compact_json) then ($v0 | compact_json_string) else $v0 end) | @base64
			else
				$v0
			end
		  ) as $v
		| "dbus set ssconf_basic_\($k)_\($idx)=\($v | @sh)"
	'
}


fss_export_node_payload() {
	local output_file="$1"
	local progress_cb="$2"
	local schema=$(fss_detect_storage_schema)
	local tmp_dir
	local global_json acl_json order_json
	local node_current="" node_failover="" node_next_id=""
	local plugin_version created_at
	local dump_file="" node_cache_dir=""
	local progress_enabled=0
	local node_total=0 idx=0

	[ -z "${output_file}" ] && return 1
	if [ -n "${progress_cb}" ] && type "${progress_cb}" >/dev/null 2>&1; then
		progress_enabled=1
	fi
	tmp_dir=$(fss_mktemp_dir fss_backup) || return 1
	if [ "${progress_enabled}" = "1" ];then
		"${progress_cb}" "阶段1/5：准备导出环境..."
	fi
	created_at=$(date '+%Y-%m-%dT%H:%M:%S%z')
	plugin_version=$(fss_get_plugin_version)
	if [ "${progress_enabled}" = "1" ];then
		"${progress_cb}" "阶段2/5：导出普通配置..."
	fi
	global_json=$(fss_export_global_json) || { rm -rf "$tmp_dir"; return 1; }
	if [ "${progress_enabled}" = "1" ];then
		"${progress_cb}" "阶段3/5：导出访问控制配置..."
	fi
	acl_json=$(fss_export_acl_json) || { rm -rf "$tmp_dir"; return 1; }
	printf '%s' "${global_json}" > "${tmp_dir}/global.json"
	printf '%s' "${acl_json}" > "${tmp_dir}/acl.json"

	if [ "${schema}" = "2" ];then
		local node_order_csv
		local node_id
		node_order_csv=$(dbus get fss_node_order)
		order_json=$(fss_csv_to_json_array "${node_order_csv}")
		node_current=$(fss_get_current_node_id)
		node_failover=$(fss_get_failover_node_id)
		node_next_id=$(dbus get fss_node_next_id)
		node_cache_dir="${tmp_dir}/nodes_v2"
		node_total=$(printf '%s' "${node_order_csv}" | tr ',' '\n' | sed '/^$/d' | awk 'END{print NR + 0}')
		if [ "${progress_enabled}" = "1" ];then
			"${progress_cb}" "阶段4/5：批量读取 schema 2 节点数据，共 ${node_total} 个节点..."
			[ "${node_total}" -gt 80 ] && "${progress_cb}" "节点数量较多，本阶段需要读取并规整每个节点，可能需要几十秒，请不要关闭窗口。"
		fi
		fss_dump_v2_node_json_dir "${node_cache_dir}" || {
			rm -rf "${tmp_dir}"
			return 1
		}
		printf '%s' "${order_json}" > "${tmp_dir}/order.json"
		: > "${tmp_dir}/nodes.jsonl"
		if [ "${progress_enabled}" = "1" ];then
			"${progress_cb}" "阶段5/5：规整节点并组装JSON备份..."
		fi
		idx=0
		for node_id in $(printf '%s' "${node_order_csv}" | tr ',' ' ')
		do
			idx=$((idx + 1))
			fss_prepare_backup_node_json "$(cat "${node_cache_dir}/${node_id}.json")" >> "${tmp_dir}/nodes.jsonl" || {
				rm -rf "${tmp_dir}"
				return 1
			}
			printf '\n' >> "${tmp_dir}/nodes.jsonl"
			if [ "${progress_enabled}" = "1" ];then
				if [ "${idx}" = "1" ] || [ $((idx % 25)) -eq 0 ] || [ "${idx}" = "${node_total}" ];then
					"${progress_cb}" "节点JSON导出进度：${idx}/${node_total}"
				fi
			fi
		done
	else
		local node_ids
		local max_node=0
		node_current=$(dbus get ssconf_basic_node)
		node_failover=$(dbus get ss_failover_s4_3)
		dump_file="${tmp_dir}/legacy_nodes.txt"
		dbus list ssconf_basic_ | grep -E '_[0-9]+=' | sed '/^ssconf_basic_.\+_[0-9]\+=$/d' > "${dump_file}"
		node_ids=$(fss_list_legacy_node_indices)
		order_json=$(printf '%s\n' ${node_ids} | sed '/^$/d' | jq -Rsc 'split("\n")[:-1]')
		printf '%s' "${order_json}" > "${tmp_dir}/order.json"
		: > "${tmp_dir}/nodes.jsonl"
		node_total=$(printf '%s\n' ${node_ids} | sed '/^$/d' | awk 'END{print NR + 0}')
		if [ "${progress_enabled}" = "1" ];then
			"${progress_cb}" "阶段4/5：读取旧版节点数据，共 ${node_total} 个节点..."
			[ "${node_total}" -gt 80 ] && "${progress_cb}" "旧版节点导出需要逐个转换为新JSON结构，节点较多时耗时较长，请不要关闭窗口。"
			"${progress_cb}" "阶段5/5：转换节点并组装JSON备份..."
		fi
		idx=0
		for node_id in ${node_ids}
		do
			idx=$((idx + 1))
			[ "${node_id}" -gt "${max_node}" ] && max_node="${node_id}"
			fss_node_legacy_to_v2_json "${node_id}" "${node_id}" "legacy-export" "${dump_file}" | fss_prepare_backup_node_json >> "${tmp_dir}/nodes.jsonl" || {
				rm -rf "${tmp_dir}"
				return 1
			}
			printf '\n' >> "${tmp_dir}/nodes.jsonl"
			if [ "${progress_enabled}" = "1" ];then
				if [ "${idx}" = "1" ] || [ $((idx % 25)) -eq 0 ] || [ "${idx}" = "${node_total}" ];then
					"${progress_cb}" "节点JSON导出进度：${idx}/${node_total}"
				fi
			fi
		done
		node_next_id=$((max_node + 1))
	fi

	if [ "${progress_enabled}" = "1" ];then
		"${progress_cb}" "正在生成最终JSON文件..."
	fi
	jq -s '.' "${tmp_dir}/nodes.jsonl" > "${tmp_dir}/nodes.json"
	jq -n \
		--arg created_at "${created_at}" \
		--arg plugin_version "${plugin_version}" \
		--arg node_current "${node_current}" \
		--arg node_failover "${node_failover}" \
		--arg node_next_id "${node_next_id}" \
		--arg storage_schema "${schema}" \
		--slurpfile global "${tmp_dir}/global.json" \
		--slurpfile acl "${tmp_dir}/acl.json" \
		--slurpfile nodes "${tmp_dir}/nodes.json" \
		--slurpfile order "${tmp_dir}/order.json" \
		'
		{
			format: "fancyss-backup",
			schema_version: 2,
			created_at: $created_at,
			plugin_version: $plugin_version,
			storage_schema: $storage_schema,
			global: $global[0],
			nodes: $nodes[0],
			node_order: $order[0],
			node_current: $node_current,
			node_failover_backup: $node_failover,
			node_next_id: $node_next_id,
			acl: $acl[0]
		}
		' > "${output_file}" || { rm -rf "$tmp_dir"; return 1; }
	if [ "${progress_enabled}" = "1" ];then
		local output_size
		output_size=$(du -h "${output_file}" 2>/dev/null | awk '{print $1}')
		"${progress_cb}" "最终JSON文件生成完成${output_size:+，大小 ${output_size}}。"
	fi

	rm -rf "${tmp_dir}"
}


fss_export_legacy_backup() {
	local output_file="$1"
	local progress_cb="$2"
	local schema=$(fss_detect_storage_schema)
	local key value idx node_id node_json
	local node_order_csv node_current node_failover current_pos="" failover_pos=""
	local tmp_dir="" node_cache_dir="" node_total=0
	local acl_default_ports=""

	[ -z "${output_file}" ] && return 1
	if [ "${schema}" = "2" ];then
		tmp_dir=$(fss_mktemp_dir fss_legacy) || return 1
		node_cache_dir="${tmp_dir}/nodes_v2"
		if [ -n "${progress_cb}" ] && type "${progress_cb}" >/dev/null 2>&1; then
			"${progress_cb}" "阶段1/4：批量读取节点数据..."
		fi
		fss_dump_v2_node_json_dir "${node_cache_dir}" || {
			rm -rf "${tmp_dir}"
			return 1
		}
	fi
	{
	cat <<-EOF
#!/bin/sh
source /koolshare/scripts/base.sh
EOF

	if [ "${schema}" = "2" ];then
		type fss_owned_settings >/dev/null 2>&1 || . "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_lifecycle.sh" || return 1
		if [ -n "${progress_cb}" ] && type "${progress_cb}" >/dev/null 2>&1; then
			"${progress_cb}" "阶段2/4：导出全局配置..."
		fi
		dbus list ss | fss_owned_settings | grep -v '^ssconf_basic_' | grep -v '^ss_acl_' | grep -v '^ss_basic_enable=' | grep -v '^ssid_' | grep -v '^ss_failover_s4_3=' | while IFS= read -r line
		do
			[ -z "${line}" ] && continue
			key=${line%%=*}
			value=${line#*=}
			printf 'dbus set %s=%s\n' "${key}" "$(fss_shell_quote "${value}")"
		done

		if [ -n "${progress_cb}" ] && type "${progress_cb}" >/dev/null 2>&1; then
			"${progress_cb}" "阶段3/4：导出访问控制配置..."
		fi
		acl_default_ports=$(fss_get_acl_default_ports_value)
		{
		dbus list ss_acl_ | grep -v '^ss_acl_default_port=' | grep -v '^ss_acl_default_ports='
		[ -n "${acl_default_ports}" ] && printf 'ss_acl_default_ports=%s\n' "${acl_default_ports}"
		[ -n "${acl_default_ports}" ] && printf 'ss_acl_default_port=%s\n' "${acl_default_ports}"
		} | while IFS= read -r line
		do
			[ -z "${line}" ] && continue
			key=${line%%=*}
			value=${line#*=}
			printf 'dbus set %s=%s\n' "${key}" "$(fss_shell_quote "${value}")"
		done

		node_order_csv=$(dbus get fss_node_order)
		node_current=$(fss_get_current_node_id)
		node_failover=$(fss_get_failover_node_id)
		node_total=$(printf '%s' "${node_order_csv}" | tr ',' '\n' | sed '/^$/d' | awk 'END{print NR + 0}')
		if [ -n "${progress_cb}" ] && type "${progress_cb}" >/dev/null 2>&1; then
			"${progress_cb}" "阶段4/4：导出节点配置，共 ${node_total} 个节点..."
		fi
		idx=0
		for node_id in $(printf '%s' "${node_order_csv}" | tr ',' ' ')
		do
			idx=$((idx + 1))
			[ "${node_current}" = "${node_id}" ] && current_pos="${idx}"
			[ "${node_failover}" = "${node_id}" ] && failover_pos="${idx}"
			node_json=$(cat "${node_cache_dir}/${node_id}.json" 2>/dev/null)
			[ -z "${node_json}" ] && node_json=$(fss_v2_get_node_json_by_id "${node_id}")
			printf '%s' "${node_json}" | fss_node_v2_to_legacy_script_lines "${idx}"
			if [ -n "${progress_cb}" ] && type "${progress_cb}" >/dev/null 2>&1; then
				if [ "${idx}" = "1" ] || [ $((idx % 20)) -eq 0 ] || [ "${idx}" = "${node_total}" ];then
					"${progress_cb}" "节点配置导出进度：${idx}/${node_total}"
				fi
			fi
		done

		[ -n "${current_pos}" ] && printf 'dbus set ssconf_basic_node=%s\n' "$(fss_shell_quote "${current_pos}")"
		[ -n "${failover_pos}" ] && printf 'dbus set ss_failover_s4_3=%s\n' "$(fss_shell_quote "${failover_pos}")"
	else
		type fss_owned_settings >/dev/null 2>&1 || . "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_lifecycle.sh" || return 1
		dbus list ss | fss_owned_settings | grep -v '^ss_basic_enable=' | grep -v '^ssid_' | while IFS= read -r line
		do
			[ -z "${line}" ] && continue
			key=${line%%=*}
			value=${line#*=}
			printf 'dbus set %s=%s\n' "${key}" "$(fss_shell_quote "${value}")"
		done
		acl_default_ports=$(fss_get_acl_default_ports_value)
		[ -n "${acl_default_ports}" ] && printf 'dbus set ss_acl_default_ports=%s\n' "$(fss_shell_quote "${acl_default_ports}")"
		[ -n "${acl_default_ports}" ] && printf 'dbus set ss_acl_default_port=%s\n' "$(fss_shell_quote "${acl_default_ports}")"
	fi
	} > "${output_file}"

	chmod +x "${output_file}"
	rm -rf "${tmp_dir}"
}


fss_restore_legacy_backup_sh_fast() {
	local script_file="$1"
	local tmp_dir capture_file global_file order_file node_dump_file
	local line payload key value field
	local node_id order_csv="" node_ts=""
	local node_b64=""
	local current_id="" failover_id="" next_id=1 max_id=0
	local global_count=0 acl_count=0 node_count=0 restored_nodes=0
	local acl_default_port_legacy=""
	local acl_default_ports_seen=0

	[ -f "${script_file}" ] || return 1
	tmp_dir=$(fss_mktemp_dir fss_restore_sh) || return 1
	capture_file="${tmp_dir}/kv.txt"
	global_file="${tmp_dir}/global.txt"
	order_file="${tmp_dir}/order.txt"
	node_dump_file="${tmp_dir}/nodes.dump"
	: > "${capture_file}"
	: > "${global_file}"
	: > "${order_file}"
	: > "${node_dump_file}"

	fss_capture_legacy_backup_sh "${script_file}" "${capture_file}" || {
		rm -rf "${tmp_dir}"
		return 1
	}
	[ -s "${capture_file}" ] || {
		rm -rf "${tmp_dir}"
		return 1
	}

	while IFS= read -r payload
	do
		[ -n "${payload}" ] || continue
		key=${payload%%=*}
		value=${payload#*=}
		[ -n "${key}" ] || continue
		[ "${payload}" != "${key}" ] || continue
		case "${key}" in
		ssconf_basic_name_*)
			node_id=${key##*_}
			field=${key#ssconf_basic_}
			field=${field%_"${node_id}"}
			printf '%s\0%s\0%s\0' "${node_id}" "${field}" "${value}" >> "${node_dump_file}"
			printf '%s\n' "${node_id}" >> "${order_file}"
			node_count=$((node_count + 1))
			;;
		ssconf_basic_node)
			current_id="${value}"
			;;
		ss_failover_s4_3)
			failover_id="${value}"
			;;
		ss_acl_default_ports)
			printf '%s=%s\n' "${key}" "${value}" >> "${global_file}"
			acl_default_ports_seen=1
			acl_count=$((acl_count + 1))
			;;
		ss_acl_default_port)
			acl_default_port_legacy="${value}"
			;;
		ssconf_basic_*_[0-9]*)
			node_id=${key##*_}
			field=${key#ssconf_basic_}
			field=${field%_"${node_id}"}
			printf '%s\0%s\0%s\0' "${node_id}" "${field}" "${value}" >> "${node_dump_file}"
			:
			;;
		ss_acl_*)
			printf '%s=%s\n' "${key}" "${value}" >> "${global_file}"
			acl_count=$((acl_count + 1))
			;;
		ss_*|ssr_subscribe_*)
			printf '%s=%s\n' "${key}" "${value}" >> "${global_file}"
			global_count=$((global_count + 1))
			;;
		esac
	done < "${capture_file}"

	if [ "${acl_default_ports_seen}" != "1" ] && [ -n "${acl_default_port_legacy}" ]; then
		printf 'ss_acl_default_ports=%s\n' "${acl_default_port_legacy}" >> "${global_file}"
		acl_count=$((acl_count + 1))
	fi

	if [ -s "${order_file}" ];then
		sort -n -u "${order_file}" -o "${order_file}"
		node_count=$(wc -l < "${order_file}")
	fi

	echo_date "检测到兼容SH备份：普通配置${global_count}项，ACL配置${acl_count}项，节点${node_count}个。"
	: > "$tmp_dir/nodes.tsv"
	if [ -s "$order_file" ]; then
		node_ts=$(fss_now_ts_ms)
		fss_legacy_node_dump_to_v2_tsv "$node_dump_file" "$order_file" "restore-sh" "$node_ts" >"$tmp_dir/nodes.tsv" || {
			rm -rf "$tmp_dir"; return 1
		}
		[ -n "$current_id" ] || current_id=$(sed -n '1p' "$order_file")
	fi
	local rc=0
	jq -Rn --arg cur "$current_id" --arg fo "$failover_id" --rawfile vals "$global_file" --rawfile rows "$tmp_dir/nodes.tsv" --rawfile ids "$order_file" '
		(reduce ($vals|split("\n")[]|select(length>0)) as $line ({};
			($line|index("=")) as $at | .[$line[:$at]]=$line[$at+1:])) as $db |
		($ids|split("\n")|map(select(length>0))) as $order |
		{format:"fancyss-backup",schema_version:2,global:($db|with_entries(select(.key|startswith("ss_acl_")|not))),
		 acl:($db|with_entries(select(.key|startswith("ss_acl_")))),
		 nodes:($rows|split("\n")|map(select(length>0)|split("\t")|.[1]|@base64d|fromjson)),
		 node_order:$order,node_current:$cur,node_failover_backup:$fo,node_next_id:((($order|map(tonumber)|max)//0)+1)}' >"$tmp_dir/legacy.json" &&
		fss_restore_native_backup_v2 "$tmp_dir/legacy.json" || rc=1
	rm -rf "$tmp_dir"
	return "$rc"
}
