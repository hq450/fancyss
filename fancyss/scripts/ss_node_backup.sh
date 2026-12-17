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


fss_capture_legacy_backup_sh() {
	local script_file="$1"
	local output_file="$2"

	[ -f "${script_file}" ] || return 1
	[ -n "${output_file}" ] || return 1
	: > "${output_file}"

	(
		_FSS_RESTORE_CAPTURE_OUT="${output_file}"
		dbus() {
			[ "$1" = "set" ] || return 0
			[ -n "$2" ] || return 0
			printf '%s\n' "$2" >> "${_FSS_RESTORE_CAPTURE_OUT}"
		}
		. "${script_file}"
	) >/dev/null 2>&1
}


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


fss_export_native_backup() {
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
	tmp_dir=$(fss_mktemp_dir fss_backup)
	if [ "${progress_enabled}" = "1" ];then
		"${progress_cb}" "阶段1/5：准备导出环境..."
	fi
	created_at=$(date '+%Y-%m-%dT%H:%M:%S%z')
	plugin_version=$(fss_get_plugin_version)
	if [ "${progress_enabled}" = "1" ];then
		"${progress_cb}" "阶段2/5：导出普通配置..."
	fi
	global_json=$(fss_export_global_json)
	if [ "${progress_enabled}" = "1" ];then
		"${progress_cb}" "阶段3/5：导出访问控制配置..."
	fi
	acl_json=$(fss_export_acl_json)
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
		' > "${output_file}"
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
		if [ -n "${progress_cb}" ] && type "${progress_cb}" >/dev/null 2>&1; then
			"${progress_cb}" "阶段2/4：导出全局配置..."
		fi
		dbus list ss | grep -v '^ssconf_basic_' | grep -v '^ss_acl_' | grep -v '^ss_basic_enable=' | grep -v '^ssid_' | grep -v '^ss_failover_s4_3=' | while IFS= read -r line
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
		dbus list ss | grep -v '^ss_basic_enable=' | grep -v '^ssid_' | while IFS= read -r line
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
		ss*)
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
	echo_date "开始恢复普通配置和ACL配置..."

	fss_clear_all_node_storage
	fss_clear_global_and_acl_storage
	while IFS= read -r line
	do
		[ -n "${line}" ] || continue
		key=${line%%=*}
		value=${line#*=}
		dbus set "${key}=${value}"
	done < "${global_file}"
	fss_cleanup_acl_default_port_keys >/dev/null 2>&1
	echo_date "普通配置和ACL配置恢复完成！"

	if [ ! -s "${order_file}" ];then
		dbus set fss_data_schema=2
		fss_set_storage_schema_cache 2
		dbus set fss_node_next_id=1
		dbus set fss_data_migrated=1
		dbus remove fss_data_migration_notice
		dbus remove fss_data_migration_time
		dbus remove fss_data_legacy_snapshot
		dbus remove fss_data_migrating
		rm -rf "${tmp_dir}"
		return 0
	fi

	echo_date "开始恢复节点到新存储结构..."
	node_ts="$(fss_now_ts_ms)"
	fss_legacy_node_dump_to_v2_tsv "${node_dump_file}" "${order_file}" "restore-sh" "${node_ts}" > "${tmp_dir}/nodes.tsv" || {
		rm -rf "${tmp_dir}"
		return 1
	}
	while IFS='	' read -r node_id node_b64
	do
		[ -n "${node_id}" ] || continue
		[ -n "${node_b64}" ] || continue
		dbus set "fss_node_${node_id}=${node_b64}"
		restored_nodes=$((restored_nodes + 1))
		if [ "${restored_nodes}" = "${node_count}" ] || [ $((restored_nodes % 50)) = 0 ];then
			echo_date "恢复节点进度：${restored_nodes}/${node_count}"
		fi
	done < "${tmp_dir}/nodes.tsv" || {
		rm -rf "${tmp_dir}"
		return 1
	}

	order_csv=$(tr '\n' ',' < "${order_file}" | sed 's/,$//')
	max_id=$(sed -n '$p' "${order_file}")
	[ -n "${max_id}" ] || max_id=0

	next_id=$((max_id + 1))
	dbus set fss_node_order="${order_csv}"
	if [ -n "${current_id}" ];then
		grep -Fxq "${current_id}" "${order_file}" || current_id="$(sed -n '1p' "${order_file}")"
	else
		current_id="$(sed -n '1p' "${order_file}")"
	fi
	if [ -n "${failover_id}" ];then
		grep -Fxq "${failover_id}" "${order_file}" || failover_id=""
	fi
	fss_set_current_node_id "${current_id}"
	fss_set_failover_node_id "${failover_id}"
	dbus set fss_node_next_id="${next_id}"
	fss_touch_node_catalog_ts >/dev/null 2>&1
	fss_touch_node_config_ts >/dev/null 2>&1
	dbus set fss_data_schema=2
	fss_set_storage_schema_cache 2
	dbus set fss_data_migrated=1
	dbus remove fss_data_migration_notice
	dbus remove fss_data_migration_time
	dbus remove fss_data_legacy_snapshot
	dbus remove fss_data_migrating
	echo_date "节点恢复完成：${restored_nodes}个节点。"

	rm -rf "${tmp_dir}"
	return 0
}


fss_restore_native_backup_v2() {
	local json_file="$1"
	local tmp_dir node_order_file global_tsv acl_tsv nodes_tsv
	local node_id node_b64 current_id failover_id next_id max_id=0 restored_nodes=0
	local key value_b64 value
	local node_count=0 global_count=0 acl_count=0 node_ts=0

	[ -f "${json_file}" ] || return 1
	jq -e '.format == "fancyss-backup" and (.schema_version | tostring) == "2"' "${json_file}" >/dev/null 2>&1 || return 1

	tmp_dir=$(fss_mktemp_dir fss_restore) || return 1
	node_order_file="${tmp_dir}/order"
	global_tsv="${tmp_dir}/global.tsv"
	acl_tsv="${tmp_dir}/acl.tsv"
	nodes_tsv="${tmp_dir}/nodes.tsv"

	echo_date "JSON备份节点较多时可能耗时较长，请耐心等待..."
	echo_date "阶段1/4：校验备份结构..."
	jq -r '
		if ((.node_order // []) | length) > 0 then
			.node_order[]
		else
			.nodes[]._id // empty
		end
	' "${json_file}" | sed '/^$/d' | awk '!seen[$0]++' > "${node_order_file}" || {
		rm -rf "${tmp_dir}"
		return 1
	}
	node_count=$(wc -l < "${node_order_file}" 2>/dev/null)
	global_count=$(jq '(.global // {}) | length' "${json_file}" 2>/dev/null)
	acl_count=$(jq '(.acl // {}) | length' "${json_file}" 2>/dev/null)
	[ -n "${global_count}" ] || global_count=0
	[ -n "${acl_count}" ] || acl_count=0
	[ -n "${node_count}" ] || node_count=0
	echo_date "检测到JSON备份：普通配置${global_count}项，ACL配置${acl_count}项，节点${node_count}个。"

	echo_date "阶段2/4：恢复普通配置和ACL配置..."
	jq -r '
		.global // {}
		| to_entries[]?
		| [.key, ((.value | if type == "string" then . else tostring end) | @base64)]
		| @tsv
	' "${json_file}" > "${global_tsv}" || {
		rm -rf "${tmp_dir}"
		return 1
	}
	jq -r '
		.acl // {}
		| to_entries[]?
		| [.key, ((.value | if type == "string" then . else tostring end) | @base64)]
		| @tsv
	' "${json_file}" > "${acl_tsv}" || {
		rm -rf "${tmp_dir}"
		return 1
	}

	fss_clear_all_node_storage
	fss_clear_global_and_acl_storage

	while IFS='	' read -r key value_b64
	do
		[ -n "${key}" ] || continue
		value=$(fss_b64_decode "${value_b64}")
		dbus set "${key}=${value}"
	done < "${global_tsv}"

	while IFS='	' read -r key value_b64
	do
		[ -n "${key}" ] || continue
		value=$(fss_b64_decode "${value_b64}")
		dbus set "${key}=${value}"
	done < "${acl_tsv}"
	fss_cleanup_acl_default_port_keys >/dev/null 2>&1
	echo_date "普通配置和ACL配置恢复完成！"

	current_id=$(jq -r '.node_current // empty' "${json_file}")
	failover_id=$(jq -r '.node_failover_backup // empty' "${json_file}")
	next_id=$(jq -r '.node_next_id // empty' "${json_file}")
	node_ts=$(fss_now_ts_ms)

	if [ "${node_count}" -gt 0 ];then
		echo_date "阶段3/4：准备节点数据，共 ${node_count} 个节点..."
		jq -r \
			--argjson ts "${node_ts}" '
			def keep_common($k):
				$k == "group"
				or $k == "name"
				or $k == "mode"
				or $k == "type";
			def keep_type($type; $k):
				if $type == "0" then
					$k == "server" or $k == "port" or $k == "method" or $k == "password" or $k == "ss_obfs" or $k == "ss_obfs_host"
				elif $type == "1" then
					$k == "server" or $k == "port" or $k == "method" or $k == "password" or $k == "rss_protocol" or $k == "rss_protocol_param" or $k == "rss_obfs" or $k == "rss_obfs_param"
				elif $type == "3" then
					$k == "server" or $k == "port" or $k == "v2ray_uuid" or $k == "v2ray_alterid" or $k == "v2ray_security" or $k == "v2ray_network" or $k == "v2ray_headtype_tcp" or $k == "v2ray_headtype_kcp" or $k == "v2ray_kcp_seed" or $k == "v2ray_headtype_quic" or $k == "v2ray_grpc_mode" or $k == "v2ray_grpc_authority" or $k == "v2ray_network_path" or $k == "v2ray_network_host" or $k == "v2ray_network_security" or $k == "v2ray_network_security_ai" or $k == "v2ray_network_security_alpn_h3" or $k == "v2ray_network_security_alpn_h2" or $k == "v2ray_network_security_alpn_http" or $k == "v2ray_network_security_sni" or $k == "v2ray_mux_concurrency" or $k == "v2ray_json" or $k == "v2ray_use_json" or $k == "v2ray_mux_enable"
				elif $type == "4" then
					$k == "server" or $k == "port" or $k == "xray_uuid" or $k == "xray_alterid" or $k == "xray_prot" or $k == "xray_encryption" or $k == "xray_flow" or $k == "xray_network" or $k == "xray_headtype_tcp" or $k == "xray_headtype_kcp" or $k == "xray_kcp_seed" or $k == "xray_headtype_quic" or $k == "xray_grpc_mode" or $k == "xray_grpc_authority" or $k == "xray_xhttp_mode" or $k == "xray_xhttp_extra" or $k == "xray_fm" or $k == "xray_network_path" or $k == "xray_network_host" or $k == "xray_network_security" or $k == "xray_network_security_ai" or $k == "xray_network_security_alpn_h3" or $k == "xray_network_security_alpn_h2" or $k == "xray_network_security_alpn_http" or $k == "xray_network_security_sni" or $k == "xray_pcs" or $k == "xray_vcn" or $k == "xray_fingerprint" or $k == "xray_publickey" or $k == "xray_shortid" or $k == "xray_spiderx" or $k == "xray_show" or $k == "xray_json" or $k == "xray_use_json"
				elif $type == "5" then
					$k == "server" or $k == "port" or $k == "trojan_ai" or $k == "trojan_alpn_h3" or $k == "trojan_alpn_h2" or $k == "trojan_alpn_http" or $k == "trojan_uuid" or $k == "trojan_sni" or $k == "trojan_pcs" or $k == "trojan_vcn" or $k == "trojan_tfo" or $k == "trojan_plugin" or $k == "trojan_obfs" or $k == "trojan_obfshost" or $k == "trojan_obfsuri"
				elif $type == "6" then
					$k == "naive_prot" or $k == "naive_server" or $k == "naive_port" or $k == "naive_user" or $k == "naive_pass"
				elif $type == "7" then
					$k == "tuic_json"
				elif $type == "8" then
					$k == "hy2_server" or $k == "hy2_port" or $k == "hy2_hop_interval" or $k == "hy2_pass" or $k == "hy2_up" or $k == "hy2_dl" or $k == "hy2_obfs" or $k == "hy2_obfs_pass" or $k == "hy2_sni" or $k == "hy2_pcs" or $k == "hy2_vcn" or $k == "hy2_ai" or $k == "hy2_tfo" or $k == "hy2_cg" or $k == "hy2_fm"
				elif $type == "9" then
					$k == "anytls_server" or $k == "anytls_port" or $k == "anytls_pass" or $k == "anytls_sni" or $k == "anytls_no_reuse" or $k == "anytls_dial_timeout" or $k == "anytls_idle_check" or $k == "anytls_idle_timeout" or $k == "anytls_min_idle" or $k == "anytls_ai"
				elif $type == "10" then
					$k == "chain_relay_id" or $k == "chain_relay_identity" or $k == "chain_landing_id" or $k == "chain_landing_identity"
				else
					false
				end;
			def restore_source:
				if ((._source // "") != "") then
					.
				elif ((._profile_id // "") != "") then
					._source = "subscribe"
				elif ((._source_scope // "") != "" and (._source_scope // "") != "local") then
					._source = "subscribe"
				elif ((._airport_identity // "") != "" and (._airport_identity // "") != "local") then
					._source = "subscribe"
				elif ((._source_url_hash // "") != "") then
					._source = "subscribe"
				else
					._source = "restore"
				end;
			def prune:
				. as $root
				| (($root.type // "") | tostring) as $type
				| with_entries(select((.key | startswith("_")) or keep_common(.key) or keep_type($type; .key)));
			(.nodes | map({key: ((._id // "") | tostring), value: .}) | from_entries) as $nodes_map
			| ((.node_order // []) | map(tostring) | map(select(length > 0))) as $order0
			| ($order0 | if length > 0 then . else (.nodes | map((._id // "") | tostring) | map(select(length > 0))) end) as $order
			| $order[]
			| . as $id
			| ($nodes_map[$id] // empty)
			| with_entries(select(.value != "" and .value != null))
			| del(.server_ip, .latency, .ping)
				| if ((.type // "") == "4" and ((.xray_prot // "") == "")) then .xray_prot = "vless" else . end
				| ._schema = 2
				| ._id = $id
				| ._rev = (((._rev // 0) | tonumber? // 0) + 1)
				| ._b64_mode = ((._b64_mode // "") | if . == "" then "raw" else . end)
				| ._updated_at = $ts
				| ._created_at = (((._created_at // $ts) | tonumber? // $ts) | if . < 1000000000000 then (. * 1000) else . end)
				| restore_source
				| prune
				| [$id, (tojson | @base64)] | @tsv
			' "${json_file}" > "${nodes_tsv}" || {
			rm -rf "${tmp_dir}"
			return 1
		}
		restored_nodes=$(wc -l < "${nodes_tsv}" 2>/dev/null)
		[ -n "${restored_nodes}" ] || restored_nodes=0
		[ "${restored_nodes}" = "${node_count}" ] || {
			rm -rf "${tmp_dir}"
			return 1
		}
	else
		: > "${nodes_tsv}"
	fi

	echo_date "阶段4/4：写入节点数据..."
	restored_nodes=0
	max_id=0
	while IFS='	' read -r node_id node_b64
	do
		[ -n "${node_id}" ] || continue
		[ -n "${node_b64}" ] || continue
		dbus set "fss_node_${node_id}=${node_b64}"
		restored_nodes=$((restored_nodes + 1))
		if [ "${node_id}" -gt "${max_id}" ] 2>/dev/null;then
			max_id="${node_id}"
		fi
		if [ "${restored_nodes}" = "1" ] || [ $((restored_nodes % 25)) = 0 ] || [ "${restored_nodes}" = "${node_count}" ];then
			echo_date "JSON节点恢复进度：${restored_nodes}/${node_count}"
		fi
	done < "${nodes_tsv}"

	if [ -z "${next_id}" ] || [ "${next_id}" -le "${max_id}" ] 2>/dev/null;then
		next_id=$((max_id + 1))
	fi
	[ "${node_count}" -gt 0 ] || next_id=1

	dbus set fss_data_schema=2
	fss_set_storage_schema_cache 2
	if [ "${node_count}" -gt 0 ];then
		dbus set fss_node_order="$(tr '\n' ',' < "${node_order_file}" | sed 's/,$//')"
		if [ -n "${current_id}" ];then
			grep -Fxq "${current_id}" "${node_order_file}" || current_id=$(sed -n '1p' "${node_order_file}")
		else
			current_id=$(sed -n '1p' "${node_order_file}")
		fi
		if [ -n "${failover_id}" ];then
			grep -Fxq "${failover_id}" "${node_order_file}" || failover_id=""
		fi
		fss_set_current_node_id "${current_id}"
		fss_set_failover_node_id "${failover_id}"
	else
		dbus remove fss_node_order
		fss_set_current_node_id ""
		fss_set_failover_node_id ""
	fi
	dbus set fss_node_next_id="${next_id}"
	fss_touch_node_catalog_ts >/dev/null 2>&1
	fss_touch_node_config_ts >/dev/null 2>&1
	dbus set fss_data_migrated=1
	dbus remove fss_data_migration_notice
	dbus remove fss_data_migration_time
	dbus remove fss_data_legacy_snapshot
	dbus remove fss_data_migrating
	dbus set ss_basic_enable="0"
	echo_date "节点恢复完成：${restored_nodes}个节点。"

	rm -rf "${tmp_dir}"
	return 0
}

