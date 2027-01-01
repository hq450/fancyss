#!/bin/sh

[ -z "${KSROOT}" ] && export KSROOT=/koolshare
[ -f "${KSROOT}/scripts/base.sh" ] && source "${KSROOT}/scripts/base.sh"
[ -f "${KSROOT}/scripts/ss_node_common.sh" ] && source "${KSROOT}/scripts/ss_node_common.sh"

fss_postsave_rebuild_identity_by_id() {
	local node_id="$1"
	local node_json=""
	local updated_json=""
	local new_identity=""
	local source=""
	local airport_identity=""
	local source_scope=""
	local source_url_hash=""

	[ "$(fss_detect_storage_schema)" = "2" ] || return 0
	[ -n "${node_id}" ] || return 1
	node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null)" || return 1
	[ -n "${node_json}" ] || return 1
	fss_unpack_node_meta "${node_json}" || return 1
	source="${FSS_NODE_META_SOURCE}"
	airport_identity="${FSS_NODE_META_AIRPORT_IDENTITY}"
	source_scope="${FSS_NODE_META_SOURCE_SCOPE}"
	source_url_hash="${FSS_NODE_META_SOURCE_URL_HASH}"
	updated_json="$(fss_enrich_node_identity_json "${node_json}" "${airport_identity}" "${source_scope}" "${source_url_hash}" "${source}")" || return 1
	fss_unpack_node_meta "${updated_json}" || return 1
	new_identity="${FSS_NODE_META_IDENTITY}"
	[ -n "${new_identity}" ] || return 1
	if [ "${updated_json}" != "${node_json}" ];then
		dbus set fss_node_${node_id}="$(fss_b64_encode "${updated_json}")" || return 1
	fi
	return 0
}

rebuild_nodes_identity() {
	local ids_csv="$1"
	local node_id=""
	local saved_ids=""

	[ "$(fss_detect_storage_schema)" = "2" ] || return 0
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		if fss_postsave_rebuild_identity_by_id "${node_id}" >/dev/null 2>&1; then
			saved_ids="$saved_ids $node_id"
		fi
	done <<-EOF
$(printf '%s' "${ids_csv}" | tr ',' '\n' | sed '/^$/d')
	EOF

	if [ -n "$saved_ids" ];then
		if type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound; then
			fss_catalog_notify nodes || return 1
		fi
		fss_sync_reference_identity_shadows "$saved_ids" >/dev/null 2>&1 || true
		fss_chain_sync_identity_shadows "$saved_ids" >/dev/null 2>&1 || true
		fss_cn_nodes_sync_identity_shadows "$saved_ids" >/dev/null 2>&1 || true
		fss_touch_node_config_ts >/dev/null 2>&1 || true
		fss_touch_node_catalog_ts >/dev/null 2>&1 || true
		# Ensure empty ss_basic_mode initializes from the newly saved node (default 7: Xray shunt)
		if [ -z "$(dbus get ss_basic_mode 2>/dev/null)" ]; then
			local _first_id="" _first_mode=""
			_first_id="$(printf '%s' "${saved_ids}" | awk '{print $1}')"
			[ -n "${_first_id}" ] && _first_mode="$(fss_get_node_field_plain "${_first_id}" "mode" 2>/dev/null)"
			case "${_first_mode}" in 1|2|3|5|6|7) ;; *) _first_mode="7" ;; esac
			dbus set ss_basic_mode="${_first_mode}" >/dev/null 2>&1 || true
		fi
		# A changed transport or credential can keep the same node identity.
		fss_prune_webtest_runtime_nodes "${saved_ids}" >/dev/null 2>&1 || true
		if [ "${WEB_RPC:-0}" = "1" ]; then
			fss_postsave_sync_shunt_catalog
		fi
	fi
}

fss_postsave_sync_shunt_catalog() {
	type fss_catalog_bound >/dev/null 2>&1 && fss_catalog_bound || return 0
	local pdir="${profile_root:-/var/run/fancyss-profile}"
	if [ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] &&
		[ -s /tmp/fancyss-host/active ] &&
		[ ! -f /tmp/fancyss-host/suspended ] &&
		[ -r "${KSROOT}/scripts/ss_shunt_host.sh" ]; then
		(
			. "${KSROOT}/scripts/ss_shunt_host.sh" && host_service catalog_sync
		) >/dev/null 2>&1 || true
		return 0
	fi
	# Stopped or suspended: rebase rotated manual/local node identities in shunt-ledger
	# offline (without launching Xray) so Advanced Shunt and subsequent start see the
	# updated identities immediately instead of false missing-node errors.
	local ledger="${KSROOT}/configs/fancyss/shunt-ledger"
	local tool="${KSROOT}/bin/node-tool"
	[ -d "$ledger" ] && [ ! -L "$ledger" ] && [ -s "$ledger/state.json" ] && [ -x "$tool" ] || return 0
	(
		exec 6>/var/lock/fancyss.lock 7>/var/lock/fancyss-online-update.lock 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock || exit 0
		flock -x 6 && flock -x 7 && flock -x 8 && flock -x 9 || exit 0
		[ ! -e "$ledger/txn.json" ] && [ ! -e "$ledger/catalog.pending" ] || exit 0
		[ -r "${KSROOT}/scripts/ss_shunt_catalog.sh" ] && . "${KSROOT}/scripts/ss_shunt_catalog.sh" || exit 0
		local real_ledger res
		real_ledger=$(cd -P "$ledger" && pwd -P) || exit 0
		res=$(fss_catalog_input | jq -ce '.op="catalog-rebase-offline"' | "$tool" shunt-journal --output-dir "$real_ledger" --stdin 2>/dev/null) || exit 0
		if printf '%s\n' "$res" | jq -e '.ok == true and (.status == "rebased" or .status == "noop")' >/dev/null 2>&1; then
			rm -f "$pdir/catalog.event" "$pdir/catalog.processing" "$pdir/view.cache" 2>/dev/null || :
		fi
	) >/dev/null 2>&1 || true
}

compact_node_ids_if_needed() {
	local threshold="${FSS_NODE_ID_COMPACT_THRESHOLD:-9999}"
	local next_id=""
	local node_tool=""

	printf '%s' "${threshold}" | grep -Eq '^[0-9]+$' || threshold="9999"
	next_id="$(dbus get fss_node_next_id)"
	printf '%s' "${next_id}" | grep -Eq '^[0-9]+$' || return 0
	[ "${next_id}" -gt "${threshold}" ] || return 0

	node_tool="$(fss_pick_node_tool 2>/dev/null)" || return 0
	fss_node_tool_supports_command "${node_tool}" "compact-ids" || return 0
	local report
	report=$("${node_tool}" compact-ids 2>/dev/null) || return 1
	printf '%s\n' "$report" | grep -q '^changed: 0$' && return 0
	if type fss_catalog_notify >/dev/null 2>&1; then fss_catalog_notify compact || return 1; fi
	fss_cn_nodes_rebind_after_compact >/dev/null 2>&1 || true
	fss_clear_webtest_cache_all >/dev/null 2>&1 || true
	fss_clear_webtest_runtime_results >/dev/null 2>&1 || true
	fss_refresh_node_direct_cache >/dev/null 2>&1 || true
	return 0
}

ACTION=""
IDS=""
ARG3=""
ARG4=""
WEB_RPC=0
if [ "$1" = "rebuild" ] || [ "$1" = "validate_chain" ];then
	ACTION="$1"
	IDS="$2"
	ARG3="$3"
elif [ -n "$2" ];then
	WEB_RPC=1
	ACTION="$2"
	IDS="$3"
	ARG3="$4"
elif [ -n "$1" ];then
	ACTION="$1"
fi

case "${ACTION}" in
rebuild)
	rebuild_nodes_identity "${IDS}"
	compact_node_ids_if_needed >/dev/null 2>&1 || true
	[ "${WEB_RPC}" = "1" ] && http_response "${ID:-fancyss}" >/dev/null 2>&1 || echo "fancyss"
	;;
validate_chain)
	RELAY_ID="${IDS}"
	LANDING_ID="${ARG3}"
	if fss_chain_validate_pair "${RELAY_ID}" "${LANDING_ID}" 1; then
		[ "${WEB_RPC}" = "1" ] && http_response "OK" >/dev/null 2>&1 || echo "OK"
	else
		ERR_MSG="$(printf '%s' "${FSS_CHAIN_VALIDATE_ERROR:-链式节点校验失败}" | tr '\r\n"' '   ')"
		[ "${WEB_RPC}" = "1" ] && http_response "ERR:${ERR_MSG}" >/dev/null 2>&1 || echo "ERR:${ERR_MSG}"
	fi
	;;
*)
	[ "${WEB_RPC}" = "1" ] && http_response "${ID:-fancyss}" >/dev/null 2>&1 || echo "fancyss"
	;;
esac
