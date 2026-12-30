#!/bin/sh
# Lazy-loaded legacy Schema 1 migration & source-meta repair module (loaded on demand by ss_node_common.sh).

fss_legacy_subscribe_group_from_legacy_nodes() {
	local source_tag="$1"
	local tmp_file="/tmp/.fss_legacy_group_${source_tag}.$$"
	local line value group_base match_count
	[ -n "${source_tag}" ] || return 1
	: > "${tmp_file}"
	dbus list ssconf_basic_group_ 2>/dev/null | while IFS='=' read -r _key value
	do
		[ -n "${value}" ] || continue
		group_base="$(fss_legacy_group_base_from_value "${value}" "${source_tag}" 2>/dev/null)" || continue
		[ -n "${group_base}" ] && printf '%s\n' "${group_base}"
	done | sort -u > "${tmp_file}"
	match_count="$(sed '/^$/d' "${tmp_file}" | wc -l | tr -d ' ')"
	if [ "${match_count}" = "1" ];then
		sed -n '1p' "${tmp_file}"
		rm -f "${tmp_file}"
		return 0
	fi
	line="$(sed '/^$/d' "${tmp_file}" | sed -n '1p')"
	rm -f "${tmp_file}"
	[ -n "${line}" ] || return 1
	printf '%s' "${line}"
}


fss_legacy_subscribe_group_from_schema2_nodes() {
	local source_tag="$1"
	local tmp_file="/tmp/.fss_schema2_group_${source_tag}.$$"
	local line key value node_json group_value group_base match_count
	[ -n "${source_tag}" ] || return 1
	: > "${tmp_file}"
	dbus list fss_node_ 2>/dev/null | while IFS='=' read -r key value
	do
		case "${key}" in
		fss_node_[0-9]*)
			node_json="$(fss_b64_decode "${value}" 2>/dev/null)" || continue
			group_value="$(printf '%s' "${node_json}" | jq -r '.group // empty' 2>/dev/null | sed -n '1p')"
			[ -n "${group_value}" ] || continue
			group_base="$(fss_legacy_group_base_from_value "${group_value}" "${source_tag}" 2>/dev/null)" || continue
			[ -n "${group_base}" ] && printf '%s\n' "${group_base}"
			;;
		esac
	done | sort -u > "${tmp_file}"
	match_count="$(sed '/^$/d' "${tmp_file}" | wc -l | tr -d ' ')"
	if [ "${match_count}" = "1" ];then
		sed -n '1p' "${tmp_file}"
		rm -f "${tmp_file}"
		return 0
	fi
	line="$(sed '/^$/d' "${tmp_file}" | sed -n '1p')"
	rm -f "${tmp_file}"
	[ -n "${line}" ] || return 1
	printf '%s' "${line}"
}


fss_legacy_subscribe_profile_id_by_url() {
	local sub_url="$1"
	local profile_id profile_json profile_url
	[ -n "${sub_url}" ] || return 1
	type subprof_list_profile_ids >/dev/null 2>&1 || return 1
	type subprof_profile_key >/dev/null 2>&1 || return 1
	type subprof_dbus_get_json_by_key >/dev/null 2>&1 || return 1
	for profile_id in $(subprof_list_profile_ids)
	do
		[ -n "${profile_id}" ] || continue
		profile_json="$(subprof_dbus_get_json_by_key "$(subprof_profile_key "${profile_id}")" 2>/dev/null)" || continue
		profile_url="$(printf '%s' "${profile_json}" | jq -r '.url // empty' 2>/dev/null | sed -n '1p')"
		[ "${profile_url}" = "${sub_url}" ] && {
			printf '%s' "${profile_id}"
			return 0
		}
	done
	return 1
}


fss_legacy_subscribe_emit_meta_row() {
	local source_tag="$1"
	local profile_id="$2"
	local group_label="$3"
	local url_hash="$4"
	local airport_identity="$5"
	local source_scope="$6"
	[ -n "${source_tag}" ] || return 0
	case "${source_tag}" in
	user|local|null)
		return 0
		;;
	esac
	printf '%s' "${source_tag}" | grep -Eq '^[A-Za-z0-9]+$' || return 0
	[ -n "${group_label}" ] || group_label="${source_tag}"
	[ -n "${airport_identity}" ] || airport_identity="$(fss_identity_slugify "${group_label}" "${source_tag}")"
	if [ -z "${source_scope}" ];then
		if [ -n "${profile_id}" ];then
			source_scope="profile_${profile_id}"
		else
			source_scope="${airport_identity}"
			[ -n "${url_hash}" ] && source_scope="${source_scope}_${url_hash}"
		fi
	fi
	printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${source_tag}" "${profile_id}" "${airport_identity}" "${source_scope}" "${url_hash}" "${group_label}"
}


fss_collect_legacy_subscribe_source_meta_from_profiles() {
	local profile_id profile_key state_key profile_json state_json profile_url profile_name
	local last_group last_url_hash raw_tag canonical_tag legacy_tag group_label airport_identity source_scope group_value suffix
	local profile_host group_base profile_count match_group
	type subprof_list_profile_ids >/dev/null 2>&1 || return 1
	type subprof_profile_key >/dev/null 2>&1 || return 1
	type subprof_state_key >/dev/null 2>&1 || return 1
	type subprof_dbus_get_json_by_key >/dev/null 2>&1 || return 1
	profile_count="$(subprof_list_profile_ids 2>/dev/null | sed '/^$/d' | wc -l | tr -d ' ')"
	for profile_id in $(subprof_list_profile_ids)
	do
		[ -n "${profile_id}" ] || continue
		profile_key="$(subprof_profile_key "${profile_id}" 2>/dev/null)" || continue
		profile_json="$(subprof_dbus_get_json_by_key "${profile_key}" 2>/dev/null)" || continue
		[ -n "${profile_json}" ] || continue
		state_key="$(subprof_state_key "${profile_id}" 2>/dev/null)" || continue
		state_json="$(subprof_dbus_get_json_by_key "${state_key}" 2>/dev/null)" || state_json=""
		profile_url="$(printf '%s' "${profile_json}" | jq -r '.url // empty' 2>/dev/null | sed -n '1p')"
		profile_name="$(printf '%s' "${profile_json}" | jq -r '.name // empty' 2>/dev/null | sed -n '1p')"
		[ -n "${profile_url}" ] || continue
		profile_host="$(fss_legacy_subscribe_host_from_url "${profile_url}" 2>/dev/null)" || profile_host=""
		last_group="$(printf '%s' "${state_json}" | jq -r '.last_group // empty' 2>/dev/null | sed -n '1p')"
		last_url_hash="$(printf '%s' "${state_json}" | jq -r '.last_url_hash // empty' 2>/dev/null | sed -n '1p')"
		raw_tag="$(fss_legacy_subscribe_domain_tag_from_url "${profile_url}" 2>/dev/null)" || raw_tag=""
		canonical_tag=""
		[ -n "${raw_tag}" ] && canonical_tag="$(dbus get ss_online_hash_${raw_tag} 2>/dev/null)"
		[ -n "${canonical_tag}" ] || canonical_tag="${raw_tag}"
		legacy_tag="$(fss_legacy_subscribe_url_hash "${profile_url}" 2>/dev/null)" || legacy_tag=""
		[ -n "${last_url_hash}" ] || last_url_hash="${legacy_tag}"
		group_label="${last_group}"
		[ -n "${group_label}" ] || group_label="$(fss_legacy_subscribe_group_from_tags "${canonical_tag}" "${raw_tag}" "${legacy_tag}" 2>/dev/null)"
		[ -n "${group_label}" ] || group_label="${profile_name}"
		[ -n "${group_label}" ] || group_label="$(fss_legacy_subscribe_host_from_url "${profile_url}" 2>/dev/null)"
		airport_identity="$(fss_identity_slugify "${group_label}" "${canonical_tag:-${raw_tag:-sub}}")"
		source_scope="profile_${profile_id}"
		fss_legacy_subscribe_emit_meta_row "${canonical_tag}" "${profile_id}" "${group_label}" "${last_url_hash}" "${airport_identity}" "${source_scope}"
		[ "${raw_tag}" != "${canonical_tag}" ] && fss_legacy_subscribe_emit_meta_row "${raw_tag}" "${profile_id}" "${group_label}" "${last_url_hash}" "${airport_identity}" "${source_scope}"
		[ "${legacy_tag}" != "${canonical_tag}" ] && [ "${legacy_tag}" != "${raw_tag}" ] && fss_legacy_subscribe_emit_meta_row "${legacy_tag}" "${profile_id}" "${group_label}" "${last_url_hash}" "${airport_identity}" "${source_scope}"
		dbus list ssconf_basic_group_ 2>/dev/null | cut -d "=" -f 2- | sed '/^$/d' | sort -u | while IFS= read -r group_value
		do
			suffix="${group_value##*_}"
			[ "${suffix}" != "${group_value}" ] || continue
			printf '%s' "${suffix}" | grep -Eq '^[A-Za-z0-9]{4}$' || continue
			group_base="${group_value%_*}"
			match_group=0
			case "${group_base}" in
			"${group_label}"|"${profile_name}"|"${profile_host}")
				match_group=1
				;;
			esac
			[ "${profile_count}" = "1" ] && match_group=1
			[ "${match_group}" = "1" ] || continue
			fss_legacy_subscribe_emit_meta_row "${suffix}" "${profile_id}" "${group_base}" "${suffix}" "${airport_identity}" "profile_${profile_id}"
		done
	done
}


fss_collect_schema2_subscribe_group_meta_from_profiles() {
	local profile_id profile_key state_key profile_json state_json profile_url profile_name
	local last_group last_url_hash raw_tag canonical_tag legacy_tag group_label airport_identity source_scope group_value suffix
	type subprof_list_profile_ids >/dev/null 2>&1 || return 1
	type subprof_profile_key >/dev/null 2>&1 || return 1
	type subprof_state_key >/dev/null 2>&1 || return 1
	type subprof_dbus_get_json_by_key >/dev/null 2>&1 || return 1
	for profile_id in $(subprof_list_profile_ids)
	do
		[ -n "${profile_id}" ] || continue
		profile_key="$(subprof_profile_key "${profile_id}" 2>/dev/null)" || continue
		profile_json="$(subprof_dbus_get_json_by_key "${profile_key}" 2>/dev/null)" || continue
		[ -n "${profile_json}" ] || continue
		state_key="$(subprof_state_key "${profile_id}" 2>/dev/null)" || continue
		state_json="$(subprof_dbus_get_json_by_key "${state_key}" 2>/dev/null)" || state_json=""
		profile_url="$(printf '%s' "${profile_json}" | jq -r '.url // empty' 2>/dev/null | sed -n '1p')"
		profile_name="$(printf '%s' "${profile_json}" | jq -r '.name // empty' 2>/dev/null | sed -n '1p')"
		[ -n "${profile_url}" ] || continue
		last_group="$(printf '%s' "${state_json}" | jq -r '.last_group // empty' 2>/dev/null | sed -n '1p')"
		last_url_hash="$(printf '%s' "${state_json}" | jq -r '.last_url_hash // empty' 2>/dev/null | sed -n '1p')"
		raw_tag="$(fss_legacy_subscribe_domain_tag_from_url "${profile_url}" 2>/dev/null)" || raw_tag=""
		canonical_tag=""
		[ -n "${raw_tag}" ] && canonical_tag="$(dbus get ss_online_hash_${raw_tag} 2>/dev/null)"
		[ -n "${canonical_tag}" ] || canonical_tag="${raw_tag}"
		legacy_tag="$(fss_legacy_subscribe_url_hash "${profile_url}" 2>/dev/null)" || legacy_tag=""
		[ -n "${last_url_hash}" ] || last_url_hash="${legacy_tag}"
		group_label="${last_group}"
		[ -n "${group_label}" ] || group_label="${profile_name}"
		[ -n "${group_label}" ] || group_label="$(fss_legacy_subscribe_host_from_url "${profile_url}" 2>/dev/null)"
		[ -n "${group_label}" ] || continue
		airport_identity="$(fss_identity_slugify "${group_label}" "${canonical_tag:-${raw_tag:-sub}}")"
		source_scope="profile_${profile_id}"
		fss_legacy_subscribe_emit_meta_row "${group_label}" "${profile_id}" "${group_label}" "${last_url_hash}" "${airport_identity}" "${source_scope}"
		{
			dbus list ssconf_basic_group_ 2>/dev/null | cut -d "=" -f 2-
			if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ];then
				dbus list fss_node_ 2>/dev/null | while IFS='=' read -r key value
				do
					case "${key}" in
					fss_node_[0-9]*)
						fss_b64_decode "${value}" 2>/dev/null | jq -r '.group // empty' 2>/dev/null
						;;
					esac
				done
			fi
		} | sed '/^$/d' | sort -u | while IFS= read -r group_value
		do
			case "${group_value}" in
			"${group_label}"_*)
				suffix="${group_value##*_}"
				fss_legacy_subscribe_emit_meta_row "${suffix}" "${profile_id}" "${group_label}" "${last_url_hash}" "${airport_identity}" "profile_${profile_id}"
				;;
			esac
		done
	done
}


fss_collect_legacy_subscribe_source_meta_from_links() {
	local raw_links="" link raw_tag canonical_tag legacy_tag profile_id group_label airport_identity source_scope host
	local group_value group_base suffix
	raw_links="$(dbus get ss_online_links | base64 -d 2>/dev/null)" || raw_links=""
	[ -n "${raw_links}" ] || return 1
	printf '%s\n' "${raw_links}" \
		| sed '/^$/d' \
		| sed '/^#/d' \
		| sed 's/^[[:space:]]*//;s/[[:space:]]*$//' \
		| grep -E '^https?://' | while IFS= read -r link
	do
		[ -n "${link}" ] || continue
		raw_tag="$(fss_legacy_subscribe_domain_tag_from_url "${link}" 2>/dev/null)" || raw_tag=""
		canonical_tag=""
		[ -n "${raw_tag}" ] && canonical_tag="$(dbus get ss_online_hash_${raw_tag} 2>/dev/null)"
		[ -n "${canonical_tag}" ] || canonical_tag="${raw_tag}"
		legacy_tag="$(fss_legacy_subscribe_url_hash "${link}" 2>/dev/null)" || legacy_tag=""
		profile_id="$(fss_legacy_subscribe_profile_id_by_url "${link}" 2>/dev/null)" || profile_id=""
		group_label="$(fss_legacy_subscribe_group_from_tags "${canonical_tag}" "${raw_tag}" "${legacy_tag}" 2>/dev/null)" || group_label=""
		if [ -z "${group_label}" ];then
			host="$(fss_legacy_subscribe_host_from_url "${link}" 2>/dev/null)" || host=""
			group_label="${host}"
		fi
		airport_identity="$(fss_identity_slugify "${group_label}" "${canonical_tag:-${raw_tag:-sub}}")"
		if [ -n "${profile_id}" ];then
			source_scope="profile_${profile_id}"
		else
			source_scope="${airport_identity}"
			[ -n "${legacy_tag}" ] && source_scope="${source_scope}_${legacy_tag}"
		fi
		fss_legacy_subscribe_emit_meta_row "${canonical_tag}" "${profile_id}" "${group_label}" "${legacy_tag}" "${airport_identity}" "${source_scope}"
		[ "${raw_tag}" != "${canonical_tag}" ] && fss_legacy_subscribe_emit_meta_row "${raw_tag}" "${profile_id}" "${group_label}" "${legacy_tag}" "${airport_identity}" "${source_scope}"
		[ "${legacy_tag}" != "${canonical_tag}" ] && [ "${legacy_tag}" != "${raw_tag}" ] && fss_legacy_subscribe_emit_meta_row "${legacy_tag}" "${profile_id}" "${group_label}" "${legacy_tag}" "${airport_identity}" "${source_scope}"
		dbus list ssconf_basic_group_ 2>/dev/null | cut -d "=" -f 2- | sed '/^$/d' | sort -u | while IFS= read -r group_value
		do
			suffix="${group_value##*_}"
			[ "${suffix}" != "${group_value}" ] || continue
			printf '%s' "${suffix}" | grep -Eq '^[A-Za-z0-9]{4}$' || continue
			group_base="${group_value%_*}"
			case "${group_base}" in
			"${group_label}"|"${host}")
				fss_legacy_subscribe_emit_meta_row "${suffix}" "${profile_id}" "${group_base}" "${suffix}" "${airport_identity}" "profile_${profile_id}"
				;;
			esac
		done
	done
}


fss_collect_legacy_subscribe_source_meta() {
	local output_file="$1"
	local tmp_file=""
	[ -n "${output_file}" ] || return 1
	tmp_file="${output_file}.tmp.$$"
	: > "${tmp_file}"
	fss_collect_legacy_subscribe_source_meta_from_links >> "${tmp_file}" 2>/dev/null || true
	fss_collect_legacy_subscribe_source_meta_from_profiles >> "${tmp_file}" 2>/dev/null || true
	fss_collect_schema2_subscribe_group_meta_from_profiles >> "${tmp_file}" 2>/dev/null || true
	if [ -s "${tmp_file}" ];then
		awk -F '\t' '
			NF >= 6 && $1 != "" {
				key = $1
				if (!(key in seen_order)) {
					order[++count] = key
					seen_order[key] = 1
				}
				if (!(key in row) || (profile_id[key] == "" && $2 != "")) {
					row[key] = $0
					profile_id[key] = $2
				}
			}
			END {
				for (i = 1; i <= count; i++) {
					key = order[i]
					if (row[key] != "") print row[key]
				}
			}
		' "${tmp_file}" > "${output_file}"
	else
		: > "${output_file}"
	fi
	rm -f "${tmp_file}"
	[ -s "${output_file}" ]
}


fss_repair_legacy_subscribe_source_meta() {
	local source_meta_file="/tmp/.fss_legacy_subscribe_source_meta.$$"
	local jq_filter_file="/tmp/.fss_legacy_subscribe_repair_filter.$$"
	local node_id blob node_json updated_json enriched_json
	local changed=0

	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || {
		printf '%s\n' "0"
		return 0
	}
	fss_collect_legacy_subscribe_source_meta "${source_meta_file}" >/dev/null 2>&1 || {
		rm -f "${source_meta_file}"
		printf '%s\n' "0"
		return 0
	}
	cat > "${jq_filter_file}" <<-'EOF'
		def slugify($raw; $fallback):
			($raw | tostring | ascii_downcase | gsub("[^a-z0-9]+"; "_") | gsub("^_+|_+$"; "")) as $slug
			| if $slug == "" then $fallback else $slug end;
		def source_meta_by_tag:
			$source_meta
			| split("\n")
			| map(select(length > 0))
			| map(split("\t"))
			| map(select(length >= 6 and .[0] != "")
				| {
					tag: .[0],
					profile_id: .[1],
					airport_identity: .[2],
					source_scope: .[3],
					url_hash: .[4],
					group_label: .[5]
				})
			| map({key: .tag, value: .})
			| from_entries;
		def source_meta_by_group($group_label):
			[
				$source_meta
				| split("\n")
				| map(select(length > 0))
				| map(split("\t"))
				| map(select(length >= 6 and .[5] == $group_label)
					| {
						tag: .[0],
						profile_id: .[1],
						airport_identity: .[2],
						source_scope: .[3],
						url_hash: .[4],
						group_label: .[5]
					})
				| unique_by((.profile_id // "") + "\t" + (.source_scope // ""))
				| .[]
			] as $matches
			| if ($matches | length) == 1 then $matches[0] else null end;
		def subscription_meta($group):
			($group // "" | tostring) as $raw_group
			| (source_meta_by_group($raw_group)) as $direct_meta
			| if $direct_meta != null then
				($direct_meta.group_label // $raw_group) as $group_label_jq
				| ($direct_meta.url_hash // "") as $url_hash
				| ($direct_meta.airport_identity // slugify($group_label_jq; ($direct_meta.tag // "sub"))) as $airport_identity
				| ($direct_meta.source_scope // ($airport_identity + (if $url_hash == "" then "" else "_" + $url_hash end))) as $source_scope
				| {
					"_source": "subscribe",
					"_profile_id": ($direct_meta.profile_id // ""),
					"_airport_identity": $airport_identity,
					"_source_scope": $source_scope,
					"_source_url_hash": $url_hash
				}
			elif ($raw_group | test("_[A-Za-z0-9]+$")) then
				($raw_group | capture("^(?<base>.*)_(?<tag>[A-Za-z0-9]+)$")) as $parts
				| (source_meta_by_tag[$parts.tag] // null) as $tag_meta
				| (($tag_meta // null) // source_meta_by_group($parts.base)) as $meta
				| if $meta == null or ($tag_meta == null and (($meta.group_label // "") != "" and $parts.base != ($meta.group_label // ""))) then
					null
				else
					($meta.group_label // $parts.base) as $group_label_jq
					| ($meta.url_hash // "") as $url_hash
					| ($meta.airport_identity // slugify($group_label_jq; $parts.tag)) as $airport_identity
					| ($meta.source_scope // ($airport_identity + (if $url_hash == "" then "" else "_" + $url_hash end))) as $source_scope
					| {
						"_source": "subscribe",
						"_profile_id": ($meta.profile_id // ""),
						"_airport_identity": $airport_identity,
						"_source_scope": $source_scope,
						"_source_url_hash": $url_hash
					}
				end
			else
				null
			end;
		(subscription_meta(.group) // {}) as $sub_meta
		| if (($sub_meta._source // "") == "subscribe")
			and ((._migrated_from // "") != "" or ((["migration", "install", "legacy", "legacy-runtime", "restore-sh", "legacy-export"] | index(._source // "")) != null))
			and ((._source // "") != "subscribe" or (._source_scope // "") != ($sub_meta._source_scope // "") or ((._profile_id // "") == "" and ($sub_meta._profile_id // "") != "")) then
			. + $sub_meta
		else
			.
		end
EOF
	for node_id in $(fss_list_node_ids)
	do
		[ -n "${node_id}" ] || continue
		blob="$(dbus get fss_node_${node_id})"
		[ -n "${blob}" ] || continue
		node_json="$(fss_b64_decode "${blob}" 2>/dev/null)" || continue
		[ -n "${node_json}" ] || continue
		updated_json="$(printf '%s' "${node_json}" | jq -c --rawfile source_meta "${source_meta_file}" -f "${jq_filter_file}" 2>/dev/null)" || continue
		[ -n "${updated_json}" ] || continue
		[ "${updated_json}" != "${node_json}" ] || continue
		enriched_json="$(fss_enrich_node_identity_json "${updated_json}" "" "" "" "" 2>/dev/null)" || enriched_json="${updated_json}"
		dbus set fss_node_${node_id}="$(fss_b64_encode "${enriched_json}")" >/dev/null 2>&1 || continue
		changed=$((changed + 1))
	done
	rm -f "${source_meta_file}" "${jq_filter_file}"
	if [ "${changed}" -gt 0 ] 2>/dev/null;then
		fss_touch_node_catalog_ts >/dev/null 2>&1 || true
		fss_touch_node_config_ts >/dev/null 2>&1 || true
	fi
	printf '%s\n' "${changed}"
	return 0
}


fss_migrate_legacy_nodes() {
	local remove_legacy="$1"
	local progress_cb="$2"
	local ts snapshot_path
	local tmp_dir expected_count=0 actual_count=0 migrated_nodes=0
	local node_id node_b64 current_id failover_id max_id=0 order_csv=""
	local order_file="" node_dump_file="" nodes_tsv="" source_meta_file="" node_ts=""
	local old_current old_failover
	local node_tool="" node_tool_output="" node_tool_output_file="" node_tool_rc="" migrated_count="" subscribe_nodes="" legacy_keys_removed=""
	local node_tool_attempt=0
	local key value field

	[ "$(fss_detect_storage_schema)" = "2" ] && return 0
	old_current=$(dbus get ssconf_basic_node)
	old_failover=$(dbus get ss_failover_s4_3)
	expected_count=$(fss_legacy_node_count)
	[ "${expected_count}" -gt 0 ] || return 1

	exec 234>"${FSS_NODE_MIGRATION_LOCK}"
	flock -n 234 || return 1

	tmp_dir=$(fss_mktemp_dir fss_migrate)
	ts=$(date +%Y%m%d_%H%M%S)
	snapshot_path=$(fss_migration_snapshot_path "${ts}")
	order_file="${tmp_dir}/order"
	node_dump_file="${tmp_dir}/nodes.dump"
	nodes_tsv="${tmp_dir}/nodes.tsv"
	source_meta_file="${tmp_dir}/legacy_subscribe_sources.tsv"
	dbus set fss_data_migrating=1
	fss_report_progress "${progress_cb}" "节点数据配置升级中，此步耗时可能较长，请耐心等待..."

	if ! fss_create_migration_snapshot "${snapshot_path}" "${progress_cb}"; then
		rm -rf "${tmp_dir}"
		dbus remove fss_data_migrating
		flock -u 234
		return 1
	fi

	fss_collect_legacy_subscribe_source_meta "${source_meta_file}" >/dev/null 2>&1 || : > "${source_meta_file}"
	node_tool="$(fss_pick_node_tool 2>/dev/null)" || node_tool=""
	if [ -n "${node_tool}" ];then
		fss_report_progress "${progress_cb}" "阶段2/4：检测到 node-tool：${node_tool}"
	else
		fss_report_progress "${progress_cb}" "阶段2/4：未检测到可用 node-tool，回退 shell 迁移流程..."
	fi
	if [ -n "${node_tool}" ];then
		fss_report_progress "${progress_cb}" "阶段2/4：使用 node-tool 快速迁移旧版节点数据..."
		fss_clear_v2_nodes >/dev/null 2>&1 || true
		dbus set fss_data_migrating=1
		node_tool_output_file="${tmp_dir}/node_tool_migrate.out"
		while [ "${node_tool_attempt}" -lt 2 ]
		do
			: > "${node_tool_output_file}"
			fss_run_node_tool_with_clean_retry "${node_tool}" "${node_tool_output_file}" migrate-legacy --meta "${source_meta_file}"
			node_tool_rc="$?"
			[ "${node_tool_rc}" != "127" ] && break
			node_tool_attempt=$((node_tool_attempt + 1))
			[ "${node_tool_attempt}" -lt 2 ] || break
			fss_report_progress "${progress_cb}" "node-tool 首次执行返回 127，等待 1 秒后重试..."
			sleep 1
		done
		node_tool_output="$(cat "${node_tool_output_file}" 2>/dev/null)"
		if [ "${node_tool_rc}" = "0" ];then
			migrated_count="$(printf '%s\n' "${node_tool_output}" | awk -F': ' '$1 == "migrated" {print $2}' | sed -n '1p')"
			if [ "${migrated_count}" = "${expected_count}" ];then
				subscribe_nodes="$(printf '%s\n' "${node_tool_output}" | awk -F': ' '$1 == "subscribe_nodes" {print $2}' | sed -n '1p')"
				legacy_keys_removed="$(printf '%s\n' "${node_tool_output}" | awk -F': ' '$1 == "legacy_keys_removed" {print $2}' | sed -n '1p')"
				fss_set_storage_schema_cache 2
				dbus set fss_data_migrated=1
				dbus set fss_data_secret_mode=raw
				dbus set fss_data_migration_tool=node-tool
				if [ "${subscribe_nodes:-0}" -gt 0 ] 2>/dev/null || [ ! -s "${source_meta_file}" ];then
					dbus set fss_data_source_meta_repaired=1
				else
					dbus remove fss_data_source_meta_repaired
				fi
				dbus set fss_data_migration_notice=1
				dbus set fss_data_migration_time="${ts}"
				dbus set fss_data_legacy_snapshot="${snapshot_path}"
				fss_touch_node_catalog_ts >/dev/null 2>&1
				fss_touch_node_config_ts >/dev/null 2>&1
				[ -n "$(dbus get fss_node_current)" ] && dbus set ssconf_basic_node="$(dbus get fss_node_current)" || dbus remove ssconf_basic_node
				[ -n "$(dbus get fss_node_failover_backup)" ] && dbus set ss_failover_s4_3="$(dbus get fss_node_failover_backup)" || dbus remove ss_failover_s4_3
				fss_report_progress "${progress_cb}" "node-tool 快速迁移完成：${migrated_count}/${expected_count} 个节点。"
				[ -n "${subscribe_nodes}" ] && fss_report_progress "${progress_cb}" "node-tool 已写入 ${subscribe_nodes} 个订阅节点来源归属。"
				[ -n "${legacy_keys_removed}" ] && fss_report_progress "${progress_cb}" "node-tool 已清理 ${legacy_keys_removed} 个旧版节点键。"
				if [ "${remove_legacy}" = "1" ] && [ "${legacy_keys_removed:-0}" = "0" ];then
					fss_clear_legacy_nodes
				fi
				dbus remove fss_data_migrating
				rm -rf "${tmp_dir}"
				flock -u 234
				return 0
			fi
			fss_report_progress "${progress_cb}" "node-tool 迁移结果数量异常，回退 shell 迁移流程..."
			printf '%s\n' "${node_tool_output}" | sed -n '1,20p' | while IFS= read -r line
			do
				[ -n "${line}" ] && fss_report_progress "${progress_cb}" "node-tool 输出：${line}"
			done
		else
			fss_report_progress "${progress_cb}" "node-tool 快速迁移失败（退出码 ${node_tool_rc}），回退 shell 迁移流程..."
			printf '%s\n' "${node_tool_output}" | sed -n '1,20p' | while IFS= read -r line
			do
				[ -n "${line}" ] && fss_report_progress "${progress_cb}" "node-tool 输出：${line}"
			done
		fi
	fi

	fss_report_progress "${progress_cb}" "阶段2/4：批量读取旧版节点数据..."
	: > "${order_file}"
	: > "${node_dump_file}"
	dbus list ssconf_basic_ | while IFS= read -r line
	do
		[ -n "${line}" ] || continue
		node_id=""
		key=${line%%=*}
		value=${line#*=}
		case "${key}" in
		ssconf_basic_name_*)
			node_id=${key##*_}
			case "${node_id}" in ''|*[!0-9]*) continue ;; esac
			field=${key#ssconf_basic_}
			field=${field%_"${node_id}"}
			printf '%s\0%s\0%s\0' "${node_id}" "${field}" "${value}" >> "${node_dump_file}"
			printf '%s\n' "${node_id}" >> "${order_file}"
			;;
		ssconf_basic_*_[0-9]*)
			node_id=${key##*_}
			case "${node_id}" in ''|*[!0-9]*) continue ;; esac
			field=${key#ssconf_basic_}
			field=${field%_"${node_id}"}
			printf '%s\0%s\0%s\0' "${node_id}" "${field}" "${value}" >> "${node_dump_file}"
			;;
		esac
	done
	sort -n -u "${order_file}" -o "${order_file}"
	actual_count=$(awk 'END{print NR + 0}' "${order_file}")
	[ "${actual_count}" = "${expected_count}" ] || {
		rm -rf "${tmp_dir}"
		dbus remove fss_data_migrating
		flock -u 234
		return 1
	}

	current_id="${old_current}"
	failover_id="${old_failover}"
	[ -n "${current_id}" ] && grep -Fxq "${current_id}" "${order_file}" || current_id="$(sed -n '1p' "${order_file}")"
	[ -n "${failover_id}" ] && grep -Fxq "${failover_id}" "${order_file}" || failover_id=""

	fss_report_progress "${progress_cb}" "阶段3/4：转换节点到新存储结构，共 ${expected_count} 个节点..."
	node_ts="$(fss_now_ts_ms)"
	fss_legacy_node_dump_to_v2_tsv "${node_dump_file}" "${order_file}" "migration" "${node_ts}" "${source_meta_file}" > "${nodes_tsv}" || {
		rm -rf "${tmp_dir}"
		dbus remove fss_data_migrating
		flock -u 234
		return 1
	}
	actual_count=$(awk 'END{print NR + 0}' "${nodes_tsv}")
	[ "${actual_count}" = "${expected_count}" ] || {
		rm -rf "${tmp_dir}"
		dbus remove fss_data_migrating
		flock -u 234
		return 1
	}

	fss_clear_v2_nodes
	fss_report_progress "${progress_cb}" "阶段4/4：写入新存储结构，共 ${expected_count} 个节点..."
	while IFS='	' read -r node_id node_b64
	do
		[ -z "${node_id}" ] && continue
		[ -n "${node_b64}" ] || continue
		dbus set "fss_node_${node_id}=${node_b64}"
		migrated_nodes=$((migrated_nodes + 1))
		if [ "${node_id}" -gt "${max_id}" ] 2>/dev/null;then
			max_id="${node_id}"
		fi
		if [ "${migrated_nodes}" = "1" ] || [ $((migrated_nodes % 20)) -eq 0 ] || [ "${migrated_nodes}" = "${expected_count}" ];then
			fss_report_progress "${progress_cb}" "节点数据升级进度：${migrated_nodes}/${expected_count}"
		fi
	done < "${nodes_tsv}"
	[ "${migrated_nodes}" = "${expected_count}" ] || {
		rm -rf "${tmp_dir}"
		dbus remove fss_data_migrating
		flock -u 234
		return 1
	}

	order_csv=$(tr '\n' ',' < "${order_file}" | sed 's/,$//')
	dbus set fss_node_order="${order_csv}"
	dbus set fss_data_schema=2
	fss_set_storage_schema_cache 2
	fss_set_current_node_id "${current_id}"
	fss_set_failover_node_id "${failover_id}"
	dbus set fss_node_next_id="$((max_id + 1))"
	fss_touch_node_catalog_ts >/dev/null 2>&1
	fss_touch_node_config_ts >/dev/null 2>&1
	dbus set fss_data_migrated=1
	dbus set fss_data_secret_mode=raw
	dbus set fss_data_migration_tool=shell
	dbus set fss_data_migration_notice=1
	dbus set fss_data_migration_time="${ts}"
	dbus set fss_data_legacy_snapshot="${snapshot_path}"

	if [ "${remove_legacy}" = "1" ];then
		fss_clear_legacy_nodes
	fi

	dbus remove fss_data_migrating
	rm -rf "${tmp_dir}"
	flock -u 234
	return 0
}


fss_build_legacy_node_json() {
	local node_index="$1"
	local dump_file="$2"

	if [ -n "${dump_file}" ] && [ -f "${dump_file}" ];then
		while IFS= read -r line
		do
			local key=${line%%=*}
			local value=${line#*=}
			case "${key}" in
			ssconf_basic_*_"${node_index}")
				key=${key#ssconf_basic_}
				key=${key%_"${node_index}"}
				[ -z "${value}" ] && continue
				printf '%s\0%s\0' "${key}" "${value}"
				;;
			esac
		done < "${dump_file}" | fss_kv_lines_to_json
	else
		dbus list ssconf_basic_ | while IFS= read -r line
		do
			local key=${line%%=*}
			local value=${line#*=}
			case "${key}" in
			ssconf_basic_*_"${node_index}")
				key=${key#ssconf_basic_}
				key=${key%_"${node_index}"}
				[ -z "${value}" ] && continue
				printf '%s\0%s\0' "${key}" "${value}"
				;;
			esac
		done | fss_kv_lines_to_json
	fi
}


fss_legacy_node_dump_to_v2_tsv() {
	local dump_file="$1"
	local order_file="$2"
	local source="$3"
	local node_ts="$4"
	local source_meta_file="$5"
	local source_meta_tmp=""

	[ -f "${dump_file}" ] || return 1
	[ -f "${order_file}" ] || return 1
	[ -n "${source}" ] || source="legacy"
	[ -n "${node_ts}" ] || node_ts="$(fss_now_ts_ms)"
	if [ -z "${source_meta_file}" ] || [ ! -f "${source_meta_file}" ];then
		source_meta_tmp="/tmp/.fss_legacy_source_meta.$$"
		: > "${source_meta_tmp}"
		source_meta_file="${source_meta_tmp}"
	fi

	local jq_bin=""
	jq_bin="$(fss_pick_jq_bin 2>/dev/null || echo jq)"
	"${jq_bin}" -L "$KSROOT/scripts" -Rnrc \
		--rawfile dump "${dump_file}" \
		--rawfile order "${order_file}" \
		--rawfile source_meta "${source_meta_file}" \
		--arg source "${source}" \
		--argjson updated_at "${node_ts}" \
		'
		include "ss_node_defaults";
		def valid_ids:
			$order | split("\n") | map(select(length > 0));
		def slugify($raw; $fallback):
			($raw | tostring | ascii_downcase | gsub("[^a-z0-9]+"; "_") | gsub("^_+|_+$"; "")) as $slug
			| if $slug == "" then $fallback else $slug end;
		def source_meta_rows:
			$source_meta
			| split("\n")
			| map(select(length > 0))
			| map(split("\t"))
			| map(select(length >= 6 and .[0] != "")
				| {
					tag: .[0],
					profile_id: .[1],
					airport_identity: .[2],
					source_scope: .[3],
					url_hash: .[4],
					group_label: .[5]
				});
		def source_meta_by_tag:
			source_meta_rows | map({key: .tag, value: .}) | from_entries;
		def source_meta_by_group($group_label):
			[source_meta_rows[] | select(.group_label == $group_label)]
			| unique_by((.profile_id // "") + "\t" + (.source_scope // "")) as $matches
			| if ($matches | length) == 1 then $matches[0] else null end;
		def subscription_meta($group):
			($group // "" | tostring) as $raw_group
			| (source_meta_by_group($raw_group)) as $direct_meta
			| if $direct_meta != null then
				($direct_meta.group_label // $raw_group) as $group_label_jq
				| ($direct_meta.url_hash // "") as $url_hash
				| ($direct_meta.airport_identity // slugify($group_label_jq; ($direct_meta.tag // "sub"))) as $airport_identity
				| ($direct_meta.source_scope // ($airport_identity + (if $url_hash == "" then "" else "_" + $url_hash end))) as $source_scope
				| {
					"_source": "subscribe",
					"_profile_id": ($direct_meta.profile_id // ""),
					"_airport_identity": $airport_identity,
					"_source_scope": $source_scope,
					"_source_url_hash": $url_hash
				}
			elif ($raw_group | test("_[A-Za-z0-9]+$")) then
				($raw_group | capture("^(?<base>.*)_(?<tag>[A-Za-z0-9]+)$")) as $parts
				| (source_meta_by_tag[$parts.tag] // null) as $tag_meta
				| (($tag_meta // null) // source_meta_by_group($parts.base)) as $meta
				| if $meta == null or ($tag_meta == null and (($meta.group_label // "") != "" and $parts.base != ($meta.group_label // ""))) then
					null
				else
					($meta.group_label // $parts.base) as $group_label_jq
					| ($meta.url_hash // "") as $url_hash
					| ($meta.airport_identity // slugify($group_label_jq; $parts.tag)) as $airport_identity
					| ($meta.source_scope // ($airport_identity + (if $url_hash == "" then "" else "_" + $url_hash end))) as $source_scope
					| {
						"_source": "subscribe",
						"_profile_id": ($meta.profile_id // ""),
						"_airport_identity": $airport_identity,
						"_source_scope": $source_scope,
						"_source_url_hash": $url_hash
					}
				end
			else
				null
			end;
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
				$k == "anytls_server" or $k == "anytls_port" or $k == "anytls_pass" or $k == "anytls_sni" or $k == "anytls_pcs" or $k == "anytls_no_reuse" or $k == "anytls_dial_timeout" or $k == "anytls_idle_check" or $k == "anytls_idle_timeout" or $k == "anytls_min_idle" or $k == "anytls_ai"
			elif $type == "10" then
				$k == "chain_relay_id" or $k == "chain_relay_identity" or $k == "chain_landing_id" or $k == "chain_landing_identity"
			elif $type == "11" then
				$k == "mieru_server" or $k == "mieru_port" or $k == "mieru_transport" or $k == "mieru_user" or $k == "mieru_pass" or $k == "mieru_mux" or $k == "mieru_handshake" or $k == "mieru_mtu" or $k == "mieru_tp"
			else
				false
			end;
		def prune:
			. as $root
			| (($root.type // "") | tostring) as $type
			| with_entries(select((.key | startswith("_")) or keep_common(.key) or keep_type($type; .key)));
		def is_b64_field($key):
			$key == "password"
			or $key == "naive_pass"
			or $key == "v2ray_json"
			or $key == "xray_json"
			or $key == "tuic_json";
		def decode_value($key; $value):
			if is_b64_field($key) and ($value != "" and $value != null) then
				try ($value | @base64d) catch $value
			else
				$value
			end;
		def bool_value($value):
			if $value == "1" then "1" else "0" end;
		($dump | split("\u0000")) as $items
		| (valid_ids) as $valid
		| reduce range(0; ($items | length) - 2; 3) as $i ({};
			($items[$i] // "") as $id
			| ($items[$i + 1] // "") as $key
			| ($items[$i + 2] // "") as $value
			| if $id == "" or $key == "" or (($valid | index($id)) == null) then
				.
			else
				.[$id] = ((.[$id] // {}) + {($key): decode_value($key; $value)})
			end
		)
		| to_entries[]
		| . as $entry
		| (
			$entry.value
			| .v2ray_use_json = bool_value(.v2ray_use_json // "")
			| .v2ray_mux_enable = bool_value(.v2ray_mux_enable // "")
			| .v2ray_network_security_ai = bool_value(.v2ray_network_security_ai // "")
			| .v2ray_network_security_alpn_h3 = bool_value(.v2ray_network_security_alpn_h3 // "")
			| .v2ray_network_security_alpn_h2 = bool_value(.v2ray_network_security_alpn_h2 // "")
			| .v2ray_network_security_alpn_http = bool_value(.v2ray_network_security_alpn_http // "")
			| .xray_use_json = bool_value(.xray_use_json // "")
			| .xray_network_security_ai = bool_value(.xray_network_security_ai // "")
			| .xray_network_security_alpn_h3 = bool_value(.xray_network_security_alpn_h3 // "")
			| .xray_network_security_alpn_h2 = bool_value(.xray_network_security_alpn_h2 // "")
			| .xray_network_security_alpn_http = bool_value(.xray_network_security_alpn_http // "")
			| .xray_show = bool_value(.xray_show // "")
			| .trojan_ai = bool_value(.trojan_ai // "")
			| .trojan_alpn_h3 = bool_value(.trojan_alpn_h3 // "")
			| .trojan_alpn_h2 = bool_value(.trojan_alpn_h2 // "")
			| .trojan_alpn_http = bool_value(.trojan_alpn_http // "")
			| .trojan_tfo = bool_value(.trojan_tfo // "")
			| .hy2_ai = bool_value(.hy2_ai // "")
			| .hy2_tfo = bool_value(.hy2_tfo // "")
			| .anytls_ai = bool_value(.anytls_ai // "")
			| with_entries(select(.value != "" and .value != null))
			| del(.server_ip, .latency, .ping)
			| default_empty_fields
			| if ((.type // "") == "4" and ((.xray_prot // "") == "")) then .xray_prot = "vless" else . end
			| (subscription_meta(.group) // {}) as $sub_meta
			| . + {
				"_schema": 2,
				"_id": $entry.key,
				"_rev": 1,
				"_b64_mode": "raw",
				"_source": ($sub_meta._source // $source),
				"_updated_at": $updated_at,
				"_created_at": $updated_at,
				"_migrated_from": $entry.key
			} + $sub_meta
			| prune
		) as $node
		| [$entry.key, ($node | @base64)] | @tsv
		'
	local rc=$?
	[ -n "${source_meta_tmp}" ] && rm -f "${source_meta_tmp}"
	return ${rc}
}


fss_node_legacy_to_v2_json() {
	local node_index="$1"
	local node_id="$2"
	local source="$3"
	local dump_file="$4"
	local node_json=""
	local node_ts="$(fss_now_ts_ms)"
	local source_meta_file="/tmp/.fss_legacy_source_meta_single.$$"
	local key value

	[ -z "${node_id}" ] && node_id="${node_index}"
	[ -z "${source}" ] && source="legacy"
	if [ -n "${dump_file}" ] && [ -f "${dump_file}" ];then
		node_json=$(
			while IFS= read -r line
			do
				key=${line%%=*}
				value=${line#*=}
				case "${key}" in
				ssconf_basic_*_"${node_index}")
					key=${key#ssconf_basic_}
					key=${key%_"${node_index}"}
					[ -z "${value}" ] && continue
					if fss_is_b64_field "${key}"; then
						value=$(fss_b64_decode "${value}")
					fi
					if fss_is_bool_field "${key}"; then
						[ "${value}" = "1" ] && value="1" || value="0"
					fi
					printf '%s\0%s\0' "${key}" "${value}"
					;;
				esac
			done < "${dump_file}" | fss_kv_lines_to_json
		)
		else
			node_json=$(fss_build_legacy_node_json "${node_index}" "${dump_file}")
			node_json=$(printf '%s' "${node_json}" | jq -c '
				with_entries(
					if (
						(
							.key == "password"
							or .key == "naive_pass"
							or .key == "v2ray_json"
							or .key == "xray_json"
							or .key == "tuic_json"
						)
						and (.value != "" and .value != null)
					)
					then . as $entry | .value = (try (.value | @base64d) catch $entry.value)
					else .
					end
				)
				| .v2ray_use_json = (if .v2ray_use_json == "1" then "1" else "0" end)
			| .v2ray_mux_enable = (if .v2ray_mux_enable == "1" then "1" else "0" end)
			| .v2ray_network_security_ai = (if .v2ray_network_security_ai == "1" then "1" else "0" end)
			| .v2ray_network_security_alpn_h3 = (if .v2ray_network_security_alpn_h3 == "1" then "1" else "0" end)
			| .v2ray_network_security_alpn_h2 = (if .v2ray_network_security_alpn_h2 == "1" then "1" else "0" end)
			| .v2ray_network_security_alpn_http = (if .v2ray_network_security_alpn_http == "1" then "1" else "0" end)
			| .xray_use_json = (if .xray_use_json == "1" then "1" else "0" end)
			| .xray_network_security_ai = (if .xray_network_security_ai == "1" then "1" else "0" end)
			| .xray_network_security_alpn_h3 = (if .xray_network_security_alpn_h3 == "1" then "1" else "0" end)
			| .xray_network_security_alpn_h2 = (if .xray_network_security_alpn_h2 == "1" then "1" else "0" end)
			| .xray_network_security_alpn_http = (if .xray_network_security_alpn_http == "1" then "1" else "0" end)
			| .xray_show = (if .xray_show == "1" then "1" else "0" end)
			| .trojan_ai = (if .trojan_ai == "1" then "1" else "0" end)
			| .trojan_alpn_h3 = (if .trojan_alpn_h3 == "1" then "1" else "0" end)
			| .trojan_alpn_h2 = (if .trojan_alpn_h2 == "1" then "1" else "0" end)
			| .trojan_alpn_http = (if .trojan_alpn_http == "1" then "1" else "0" end)
			| .trojan_tfo = (if .trojan_tfo == "1" then "1" else "0" end)
			| .hy2_ai = (if .hy2_ai == "1" then "1" else "0" end)
			| .hy2_tfo = (if .hy2_tfo == "1" then "1" else "0" end)
			| .anytls_ai = (if .anytls_ai == "1" then "1" else "0" end)
		')
	fi

	local jq_bin=""
	jq_bin="$(fss_pick_jq_bin 2>/dev/null || echo jq)"
	fss_collect_legacy_subscribe_source_meta "${source_meta_file}" >/dev/null 2>&1 || : > "${source_meta_file}"
	printf '%s' "${node_json}" | "${jq_bin}" -L "$KSROOT/scripts" -c \
		--rawfile source_meta "${source_meta_file}" \
		--arg id "${node_id}" \
		--arg source "${source}" \
		--arg migrated_from "${node_index}" \
		--argjson updated_at "${node_ts}" \
		'
		include "ss_node_defaults";
		def slugify($raw; $fallback):
			($raw | tostring | ascii_downcase | gsub("[^a-z0-9]+"; "_") | gsub("^_+|_+$"; "")) as $slug
			| if $slug == "" then $fallback else $slug end;
		def source_meta_by_tag:
			$source_meta
			| split("\n")
			| map(select(length > 0))
			| map(split("\t"))
			| map(select(length >= 6 and .[0] != "")
				| {
					tag: .[0],
					profile_id: .[1],
					airport_identity: .[2],
					source_scope: .[3],
					url_hash: .[4],
					group_label: .[5]
				})
			| map({key: .tag, value: .})
			| from_entries;
		def source_meta_by_group($group_label):
			[
				$source_meta
				| split("\n")
				| map(select(length > 0))
				| map(split("\t"))
				| map(select(length >= 6 and .[5] == $group_label)
					| {
						tag: .[0],
						profile_id: .[1],
						airport_identity: .[2],
						source_scope: .[3],
						url_hash: .[4],
						group_label: .[5]
					})
				| unique_by((.profile_id // "") + "\t" + (.source_scope // ""))
				| .[]
			] as $matches
			| if ($matches | length) == 1 then $matches[0] else null end;
		def subscription_meta($group):
			($group // "" | tostring) as $raw_group
			| (source_meta_by_group($raw_group)) as $direct_meta
			| if $direct_meta != null then
				($direct_meta.group_label // $raw_group) as $group_label_jq
				| ($direct_meta.url_hash // "") as $url_hash
				| ($direct_meta.airport_identity // slugify($group_label_jq; ($direct_meta.tag // "sub"))) as $airport_identity
				| ($direct_meta.source_scope // ($airport_identity + (if $url_hash == "" then "" else "_" + $url_hash end))) as $source_scope
				| {
					"_source": "subscribe",
					"_profile_id": ($direct_meta.profile_id // ""),
					"_airport_identity": $airport_identity,
					"_source_scope": $source_scope,
					"_source_url_hash": $url_hash
				}
			elif ($raw_group | test("_[A-Za-z0-9]+$")) then
				($raw_group | capture("^(?<base>.*)_(?<tag>[A-Za-z0-9]+)$")) as $parts
				| (source_meta_by_tag[$parts.tag] // null) as $tag_meta
				| (($tag_meta // null) // source_meta_by_group($parts.base)) as $meta
				| if $meta == null or ($tag_meta == null and (($meta.group_label // "") != "" and $parts.base != ($meta.group_label // ""))) then
					null
				else
					($meta.group_label // $parts.base) as $group_label_jq
					| ($meta.url_hash // "") as $url_hash
					| ($meta.airport_identity // slugify($group_label_jq; $parts.tag)) as $airport_identity
					| ($meta.source_scope // ($airport_identity + (if $url_hash == "" then "" else "_" + $url_hash end))) as $source_scope
					| {
						"_source": "subscribe",
						"_profile_id": ($meta.profile_id // ""),
						"_airport_identity": $airport_identity,
						"_source_scope": $source_scope,
						"_source_url_hash": $url_hash
					}
				end
			else
				null
			end;
		with_entries(select(.value != "" and .value != null))
		| del(.server_ip, .latency, .ping)
		| default_empty_fields
		| if ((.type // "") == "4" and ((.xray_prot // "") == "")) then .xray_prot = "vless" else . end
		'"${jq_bool_fix}"'
		| (subscription_meta(.group) // {}) as $sub_meta
		| . + {
			"_schema": 2,
			"_id": $id,
			"_rev": 1,
			"_b64_mode": "raw",
			"_source": ($sub_meta._source // $source),
			"_updated_at": $updated_at,
			"_created_at": $updated_at,
			"_migrated_from": $migrated_from
		} + $sub_meta
		' | fss_prune_node_json
	local rc=$?
	rm -f "${source_meta_file}"
	return ${rc}
}

