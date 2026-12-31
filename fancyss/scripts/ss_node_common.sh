#!/bin/sh

# fancyss node helper functions

[ -z "${KSROOT}" ] && export KSROOT=/koolshare
type fss_prepare_jq >/dev/null 2>&1 || . "$KSROOT/scripts/ss_jq.sh"
[ -f "${KSROOT}/scripts/base.sh" ] && source ${KSROOT}/scripts/base.sh
. "${FSS_INSTALL_SCRIPTS:-$KSROOT/scripts}/ss_log.sh"

[ ! -f "${KSROOT}/scripts/ss_shunt_catalog.sh" ] || . "${KSROOT}/scripts/ss_shunt_catalog.sh"
FSS_WEBTEST_CACHE_GEN_REV="20261228_xray_flat_settings"
FSS_SHUNT_CACHE_GEN_REV="20261228_xray_flat_settings"

# simple-obfs HTTP requires an Upgrade request even though the payload is a
# Shadowsocks TCP stream. This is Xray's HTTP header, not a WebSocket transport.
fss_ss_http_obfs_tcp_settings() {
	jq -cn --arg host "$1" '{header:{type:"http",request:{version:"1.1",method:"GET",path:["/"],headers:{
		Host:[$host | select(. != "")],
		"User-Agent":["Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/55.0.2883.75 Safari/537.36"],
		"Accept-Encoding":["gzip, deflate"],Connection:["Upgrade"],Upgrade:["websocket"],Pragma:["no-cache"]
	}}}}'
}

FSS_NODE_BOOL_FIELDS="
v2ray_use_json
v2ray_mux_enable
v2ray_network_security_ai
v2ray_network_security_alpn_h3
v2ray_network_security_alpn_h2
v2ray_network_security_alpn_http
xray_use_json
xray_network_security_ai
xray_network_security_alpn_h3
xray_network_security_alpn_h2
xray_network_security_alpn_http
xray_show
trojan_ai
trojan_alpn_h3
trojan_alpn_h2
trojan_alpn_http
trojan_tfo
hy2_ai
hy2_tfo
anytls_ai
"

FSS_NODE_B64_FIELDS="
password
naive_pass
v2ray_json
xray_json
tuic_json
"

FSS_NODE_RUNTIME_FIELDS="
latency
ping
"

FSS_NODE_MIGRATION_DIR="/koolshare/configs/fancyss/migration"
FSS_NODE_MIGRATION_LOCK="/var/lock/fss_node_migrate.lock"
FSS_NODE_MIGRATION_KEEP=3
FSS_NODE_DIRECT_CACHE_FILE="/koolshare/configs/fancyss/node_direct_domains.txt"
FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE="/koolshare/configs/fancyss/node_airport_domains.txt"
FSS_NODE_DIRECT_RUNTIME_FILE="/tmp/ss_node_domains.txt"
FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="/tmp/ss_node_domains_other.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="/tmp/ss_node_domains_airport.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="/tmp/ss_node_domains_airport_dns.txt"
FSS_NODE_DIRECT_RETRY_FILE="/tmp/.fss_node_direct_dns.pending"
FSS_NODE_DIRECT_CACHE_META_FILE="/koolshare/configs/fancyss/node_direct_domains.meta"
FSS_NODE_JSON_CACHE_DIR="/koolshare/configs/fancyss/node_json_cache"
FSS_NODE_JSON_CACHE_META_FILE="/koolshare/configs/fancyss/node_json_cache.meta"
# Unified Xray-core retired / prohibited config detection (shared by subscribe, webtest, shunt, and startup).
FSS_XRAY_RETIRED_JQ='def is_private_ipv4($ip):
	if ($ip | test("^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$")) then
		($ip | split(".") | map(tonumber)) as $p
		| if ($p | all(. >= 0 and . <= 255)) then
			($p[0] == 127 or $p[0] == 10 or ($p[0] == 192 and $p[1] == 168) or ($p[0] == 169 and $p[1] == 254) or ($p[0] == 172 and $p[1] >= 16 and $p[1] <= 31))
		  else false end
	else false end;
def is_private_xray_host($raw):
	($raw // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "") | ascii_downcase | gsub("^\\[|\\]$"; "") | sub("%.*$"; "") | gsub("\\.+$"; "")) as $h0
	| (if ($h0 | test("^::ffff:[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$")) then ($h0 | sub("^::ffff:"; "")) else $h0 end) as $h
	| if $h == "" then false
	  elif is_private_ipv4($h) then true
	  elif ($h | test("^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$")) then false
	  elif ($h | contains(":")) then
		($h == "::1" or ($h | test("^::0*1$")) or ($h | test("^(0+:){7}0*1$")) or ($h | test("^f[cd][0-9a-f]{2}:")) or ($h | test("^fe[89ab][0-9a-f]:")))
	  elif ($h == "localhost" or ($h | test("\\.(local|lan|home\\.arpa|internal|localhost)$"))) then true
	  elif (($h | contains(".")) | not) then true
	  else false end;
def hard_retired_reason:
	(.type // "" | tostring) as $t
	| (if $t=="4" then "xray_" else "v2ray_" end) as $p
	| (.[$p+"use_json"] // "0" | tostring) as $uj
	| (.[$p+"network"] // "" | tostring | ascii_downcase) as $net
	| (.[$p+"network_security"] // "" | tostring | ascii_downcase) as $sec
	| (.[$p+"headtype_kcp"] // "" | tostring | ascii_downcase) as $kcp_h
	| (.[$p+"kcp_seed"] // "" | tostring) as $kcp_s
	| if ($t != "3" and $t != "4") then ""
	  elif $uj == "1" then
		(.[$p+"json"] // "" | tostring) as $jraw
		| (if ($jraw | test("^[[:space:]]*\\{")) then $jraw else (try ($jraw | @base64d) catch "") end) as $jtxt
		| if ($jtxt != "" and ($jtxt | test("\"allowInsecure\"[[:space:]]*:[[:space:]]*true"))) then
			"自定义 JSON 中包含 allowInsecure: true。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName"
		  else "" end
	  elif (["h2","h3","http","quic"] | index($net)) != null then
		"使用了已移除的 " + $net + " 传输协议（Xray-core 新版已移除该传输，并非 fancyss 插件故障；请升级服务端配置改用 XHTTP / WS / gRPC）"
	  elif ($net == "kcp" and ($kcp_s != "" or ($kcp_h != "" and $kcp_h != "none"))) then
		"使用了已弃用的 mKCP seed/header 伪装参数（Xray-core 新版已忽略旧参数，并非 fancyss 插件故障；需与服务端对齐 FinalMask）"
	  elif ($t == "4" and $sec == "xtls") then
		"使用了已移除的旧版 XTLS 安全层（Xray-core 新版已移除旧 XTLS，并非 fancyss 插件故障；请升级服务端改用 TLS/REALITY + Vision）"
	  elif ($t == "4" and ((.xray_flow // "" | tostring) as $f | (["","xtls-rprx-vision","xtls-rprx-vision-udp443"] | index($f)) == null)) then
		"使用了已移除的旧版 VLESS 流控 " + (.xray_flow | tostring) + "（Xray-core 新版仅保留 Vision 流控，并非 fancyss 插件故障）"
	  elif ($t == "4" and $net != "xdrive" and ((.xray_prot // "" | tostring | ascii_downcase) as $xp | $xp != "socks" and $xp != "socks5" and $xp != "wireguard" and $xp != "vmess")
	        and ($sec == "" or $sec == "none")
	        and ((.xray_encryption // "" | tostring | ascii_downcase) as $enc | $enc == "" or $enc == "none")
	        and (is_private_xray_host(.server // "") | not)) then
		"公网明文 VLESS 未开启 TLS/REALITY 且未配置 VLESS 加密（Xray-core 新版仅允许内网/本地地址使用明文 VLESS，公网地址禁止无加密传输；此为 Xray-core 上游安全策略，并非 fancyss 插件故障，请开启 TLS/REALITY 或升级服务端配置）"
	  else "" end;
def allow_insecure_flag_reason:
	(.type // "" | tostring) as $t
	| (if $t=="4" then "xray_" else "v2ray_" end) as $p
	| (.[$p+"use_json"] // "0" | tostring) as $uj
	| (.[$p+"network"] // "" | tostring | ascii_downcase) as $net
	| (.[$p+"network_security"] // "" | tostring | ascii_downcase) as $sec
	| if $t == "5" then
		if ((.trojan_ai // "" | tostring) == "1") then
			"开启了已移除的跳过证书验证 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“跳过证书验证 (AllowInsecure)”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName"
		else "" end
	  elif $t == "8" then
		if ((.hy2_ai // "" | tostring) == "1") then
			"开启了已移除的允许不安全 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“允许不安全”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName"
		else "" end
	  elif (($t == "3" or $t == "4") and $uj != "1" and $sec == "tls" and ((.[$p+"network_security_ai"] // "" | tostring) == "1")
	        and ($t == "3" or ($net != "xdrive" and ((.xray_prot // "" | tostring | ascii_downcase) as $xp | $xp != "socks" and $xp != "socks5" and $xp != "wireguard")))) then
		"开启了已移除的跳过证书验证 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“跳过证书验证 (AllowInsecure)”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName"
	  elif ($t == "4" and $uj != "1" and $net == "xhttp" and ((.xray_xhttp_extra // "" | tostring) | test("\"allowInsecure\"[[:space:]]*:[[:space:]]*true"))) then
		"xhttp extra / downloadSettings 中开启了已移除的跳过证书验证 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请在订阅中开启「强制安全」或移除 downloadSettings.tlsSettings.allowInsecure"
	  else "" end;
def retired_reason:
	hard_retired_reason as $h | if $h != "" then $h else allow_insecure_flag_reason end;
def retired_transport: (retired_reason != "");'
FSS_NODE_JSON_INDEX_FILE="${FSS_NODE_JSON_CACHE_DIR}/nodes_index.txt"
FSS_NODE_ENV_CACHE_DIR="/koolshare/configs/fancyss/node_env_cache"
FSS_NODE_ENV_CACHE_META_FILE="/koolshare/configs/fancyss/node_env_cache.meta"
FSS_NODE_ENV_CACHE_OBFS_FILE="${FSS_NODE_ENV_CACHE_DIR}/ss_obfs_ids.txt"
FSS_WEBTEST_CACHE_DIR="/koolshare/configs/fancyss/webtest_cache"
FSS_WEBTEST_CACHE_NODE_DIR="${FSS_WEBTEST_CACHE_DIR}/nodes"
FSS_WEBTEST_CACHE_META_DIR="${FSS_WEBTEST_CACHE_DIR}/meta"
FSS_WEBTEST_CACHE_GLOBAL_META_FILE="${FSS_WEBTEST_CACHE_DIR}/cache.meta"
FSS_WEBTEST_CACHE_INDEX_FILE="${FSS_WEBTEST_CACHE_DIR}/materialize_index.txt"
FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE="${FSS_WEBTEST_CACHE_DIR}/all_outbounds.json"
FSS_WEBTEST_RUNTIME_FILE="/tmp/upload/webtest.txt"
FSS_WEBTEST_RUNTIME_STREAM_FILE="/tmp/upload/webtest.stream"
FSS_WEBTEST_RUNTIME_BACKUP_FILE="/tmp/upload/webtest_bakcup.txt"
FSS_CURRENT_NODE_IDENTITY_DBUS_KEY="fss_node_current_identity"
FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY="fss_node_failover_identity"
FSS_REFERENCE_NOTICE_DBUS_KEY="fss_data_reference_notice"
FSS_REFERENCE_NOTICE_TS_DBUS_KEY="fss_data_reference_notice_ts"
FSS_CURRENT_NODE_IDENTITY_DBUS_KEY_LEGACY="fss_current_node_identity"
FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY_LEGACY="fss_failover_node_identity"
FSS_REFERENCE_NOTICE_DBUS_KEY_LEGACY="fss_reference_notice"
FSS_REFERENCE_NOTICE_TS_DBUS_KEY_LEGACY="fss_reference_notice_ts"
FSS_AIRPORT_PROFILE_FILE="/koolshare/ss/rules/airport-profile.json"
FSS_AIRPORT_SPECIAL_INDEX_FILE="/koolshare/configs/fancyss/airport_special.list"

fss_decode_json_field_plain() {
	local raw="$1"
	[ -n "${raw}" ] || return 1
	case "${raw}" in
	\{*) printf '%s' "${raw}"; return 0 ;;
	*\{*)
		if [ "$(printf '%s' "${raw}" | tr -d ' \t\r\n' | cut -c1)" = "{" ]; then
			printf '%s' "${raw}"
			return 0
		fi ;;
	esac
	fss_b64_decode "${raw}" 2>/dev/null
}

fss_json_field_has_allow_insecure() {
	local txt=""
	txt="$(fss_decode_json_field_plain "$1")" || return 1
	[ -n "${txt}" ] && printf '%s' "${txt}" | grep -Eq '"allowInsecure"[[:space:]]*:[[:space:]]*true'
}

fss_pick_node_tool() {
	if [ -n "${FSS_NODE_TOOL_PICKED:-}" ]; then
		if [ "${FSS_NODE_TOOL_PICKED}" != "none" ] && [ -x "${FSS_NODE_TOOL_PICKED}" ]; then
			if [ "${FSS_NODE_TOOL_TRUST_PICKED:-}" = "1" ];then
				printf '%s\n' "${FSS_NODE_TOOL_PICKED}"
				return 0
			fi
			if ! "${FSS_NODE_TOOL_PICKED}" version >/dev/null 2>&1; then
				unset FSS_NODE_TOOL_PICKED
				unset FSS_NODE_TOOL_TRUST_PICKED
			else
				printf '%s\n' "${FSS_NODE_TOOL_PICKED}"
				return 0
			fi
		fi
		unset FSS_NODE_TOOL_PICKED
		unset FSS_NODE_TOOL_TRUST_PICKED
	fi
	if [ -x "/koolshare/bin/node-tool" ];then
		FSS_NODE_TOOL_PICKED="/koolshare/bin/node-tool"
		export FSS_NODE_TOOL_PICKED
		echo "/koolshare/bin/node-tool"
		return 0
	fi
	if command -v node-tool >/dev/null 2>&1; then
		if "$(command -v node-tool)" version >/dev/null 2>&1; then
			FSS_NODE_TOOL_PICKED="$(command -v node-tool)"
			export FSS_NODE_TOOL_PICKED
			command -v node-tool
			return 0
		fi
	fi
	return 1
}

fss_node_tool_supports_command() {
	local node_tool="$1"
	local command_name="$2"
	[ -n "${node_tool}" ] || return 1
	[ -n "${command_name}" ] || return 1
	"${node_tool}" "${command_name}" --help >/dev/null 2>&1 && return 0
	"${node_tool}" --help 2>&1 | grep -Eq "^[[:space:]]*node-tool[[:space:]]+${command_name}([[:space:]]|$)"
}

fss_run_node_tool() {
	local node_tool="$1"
	shift
	if [ "${FSS_NODE_TOOL_CLEAN_ENV:-}" = "1" ];then
		env -i PATH="/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin" "${node_tool}" "$@"
		return "$?"
	fi
	"${node_tool}" "$@"
}

fss_run_node_tool_with_clean_retry() {
	local node_tool="$1"
	local output_file="$2"
	shift 2
	fss_run_node_tool "${node_tool}" "$@" > "${output_file}" 2>&1
	local node_tool_rc="$?"
	if [ "${node_tool_rc}" = "127" ];then
		env -i PATH="/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin" "${node_tool}" "$@" > "${output_file}" 2>&1
		node_tool_rc="$?"
	fi
	return "${node_tool_rc}"
}

fss_airport_special_conf_path() {
	local airport_identity="$1"
	[ -n "${airport_identity}" ] || return 1
	printf '%s/%s.conf\n' "/koolshare/configs/fancyss" "${airport_identity}"
}

fss_sync_airport_special_dbus() {
	local index_file="${FSS_AIRPORT_SPECIAL_INDEX_FILE}"
	local aid="" conf_path="" joined="" cur=""
	type dbus >/dev/null 2>&1 || return 0
	if [ -s "${index_file}" ];then
		joined="$(while IFS= read -r aid
		do
			[ -n "${aid}" ] || continue
			conf_path="$(fss_airport_special_conf_path "${aid}" 2>/dev/null)" || continue
			[ -s "${conf_path}" ] || continue
			printf '%s\n' "${aid}"
		done < "${index_file}" | tr 'A-Z' 'a-z' | sort -u | awk 'NF { out = (out ? out "," $0 : $0) } END { print out }')"
	fi
	cur="$(dbus get fss_data_airport_special_ids 2>/dev/null)"
	if [ -n "${joined}" ];then
		[ "${cur}" = "${joined}" ] || dbus set fss_data_airport_special_ids="${joined}" >/dev/null 2>&1 || true
	else
		[ -z "${cur}" ] || dbus remove fss_data_airport_special_ids >/dev/null 2>&1 || true
	fi
}

fss_airport_special_conf_register() {
	local airport_identity="$1"
	local index_file="${FSS_AIRPORT_SPECIAL_INDEX_FILE}"
	local tmp_file="${index_file}.tmp.$$"
	local index_dir="${index_file%/*}"
	[ -n "${airport_identity}" ] || return 1
	mkdir -p "${index_dir}" || return 1
	{
		[ -f "${index_file}" ] && cat "${index_file}"
		printf '%s\n' "${airport_identity}"
	} | sed '/^$/d' | sort -u > "${tmp_file}" 2>/dev/null || {
		rm -f "${tmp_file}"
		return 1
	}
	mv -f "${tmp_file}" "${index_file}"
	fss_sync_airport_special_dbus >/dev/null 2>&1 || true
}

fss_airport_special_conf_unregister() {
	local airport_identity="$1"
	local index_file="${FSS_AIRPORT_SPECIAL_INDEX_FILE}"
	local tmp_file="${index_file}.tmp.$$"
	[ -n "${airport_identity}" ] || return 1
	[ -f "${index_file}" ] || {
		fss_sync_airport_special_dbus >/dev/null 2>&1 || true
		return 0
	}
	grep -Fvx "${airport_identity}" "${index_file}" > "${tmp_file}" 2>/dev/null || true
	if [ -s "${tmp_file}" ];then
		mv -f "${tmp_file}" "${index_file}"
	else
		rm -f "${tmp_file}" "${index_file}"
	fi
	fss_sync_airport_special_dbus >/dev/null 2>&1 || true
}

fss_remove_airport_special_conf() {
	local airport_identity="$1"
	local conf_path=""
	[ -n "${airport_identity}" ] || return 1
	conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || return 1
	rm -f "${conf_path}" >/dev/null 2>&1
	fss_airport_special_conf_unregister "${airport_identity}" >/dev/null 2>&1 || true
}

fss_airport_special_conf_signature() {
	local airport_identity="$1"
	local conf_path=""
	[ -n "${airport_identity}" ] || {
		echo "missing"
		return 0
	}
	conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || {
		echo "missing"
		return 0
	}
	if [ -f "${conf_path}" ];then
		md5sum "${conf_path}" 2>/dev/null | awk '{print $1}'
	else
		echo "missing"
	fi
}

fss_clear_airport_special_confs() {
	local index_file="${FSS_AIRPORT_SPECIAL_INDEX_FILE}"
	local airport_identity=""
	local conf_path=""
	if [ -f "${index_file}" ];then
		while IFS= read -r airport_identity
		do
			[ -n "${airport_identity}" ] || continue
			conf_path="$(fss_airport_special_conf_path "${airport_identity}" 2>/dev/null)" || continue
			rm -f "${conf_path}" >/dev/null 2>&1
		done < "${index_file}"
	fi
	rm -f "${index_file}" >/dev/null 2>&1
	fss_sync_airport_special_dbus >/dev/null 2>&1 || true
}

# Hysteria and Xray both use whole seconds, with a five-second minimum.
fss_hy2_hop_seconds() {
	local seconds="${1%s}"
	case "$seconds" in ""|*[!0-9]*) return 1 ;; esac
	printf '%s\n' "$seconds" | awk '$0+0 >= 5 && $0+0 <= 2147483647 { printf "%.0f", $0+0; ok=1 } END { exit !ok }'
}

fss_clear_webtest_cache_node() {
	local node_id="$1"

	[ -n "${node_id}" ] || return 0
	rm -f "${FSS_WEBTEST_CACHE_META_DIR}/${node_id}.meta" \
		"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_outbounds.json" \
		"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_start.sh" \
		"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_stop.sh" \
		"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_anytls.pass" \
		"${FSS_WEBTEST_CACHE_NODE_DIR}/${node_id}_anytls.pid" \
		"${FSS_WEBTEST_CACHE_AGG_OUTBOUNDS_FILE}" \
		"${FSS_WEBTEST_CACHE_INDEX_FILE}" \
		"${FSS_WEBTEST_CACHE_GLOBAL_META_FILE}" >/dev/null 2>&1
}

fss_clear_node_json_cache_node() {
	local node_id="$1"

	[ -n "${node_id}" ] || return 0
	rm -f "${FSS_NODE_JSON_CACHE_DIR}/${node_id}.json" \
		"${FSS_NODE_JSON_INDEX_FILE}" \
		"${FSS_NODE_JSON_CACHE_META_FILE}" >/dev/null 2>&1
}

fss_clear_node_cache_node() {
	local node_id="$1"

	[ -n "${node_id}" ] || return 0
	fss_clear_node_json_cache_node "${node_id}" >/dev/null 2>&1 || true
	fss_clear_webtest_cache_node "${node_id}" >/dev/null 2>&1 || true
}

fss_clear_webtest_cache_all() {
	rm -rf "${FSS_WEBTEST_CACHE_DIR}" >/dev/null 2>&1
}

fss_clear_webtest_runtime_results() {
	rm -f "${FSS_WEBTEST_RUNTIME_FILE}" \
		"${FSS_WEBTEST_RUNTIME_STREAM_FILE}" \
		"${FSS_WEBTEST_RUNTIME_BACKUP_FILE}" >/dev/null 2>&1
	dbus remove ss_basic_webtest_ts >/dev/null 2>&1
	dbus remove ss_basic_webtest_ts_epoch >/dev/null 2>&1
}

fss_prune_webtest_runtime_nodes() {
	local ids_raw="$1"
	local ids_csv=""
	local file_path=""
	local tmp_file=""

	ids_csv="$(printf '%s' "${ids_raw}" | tr ' \t\r\n' ',' | sed 's/,\+/,/g; s/^,//; s/,$//')"
	[ -n "${ids_csv}" ] || return 0
	for file_path in "${FSS_WEBTEST_RUNTIME_FILE}" "${FSS_WEBTEST_RUNTIME_STREAM_FILE}" "${FSS_WEBTEST_RUNTIME_BACKUP_FILE}"
	do
		[ -f "${file_path}" ] || continue
		tmp_file="${file_path}.prune.$$"
		awk -F '>' -v csv=",${ids_csv}," '
			{
				if ($1 != "" && index(csv, "," $1 ",") > 0) next
				print
			}
		' "${file_path}" > "${tmp_file}" 2>/dev/null && mv -f "${tmp_file}" "${file_path}" || rm -f "${tmp_file}" >/dev/null 2>&1
	done
}

fss_prune_webtest_runtime_stale_nodes() {
	local keep_csv=""
	local file_path=""
	local tmp_file=""

	keep_csv="$(dbus get fss_node_order 2>/dev/null | tr -d ' \t\r\n')"
	if [ -z "${keep_csv}" ]; then
		fss_clear_webtest_runtime_results
		return 0
	fi
	for file_path in "${FSS_WEBTEST_RUNTIME_FILE}" "${FSS_WEBTEST_RUNTIME_STREAM_FILE}" "${FSS_WEBTEST_RUNTIME_BACKUP_FILE}"
	do
		[ -f "${file_path}" ] || continue
		tmp_file="${file_path}.stale.$$"
		awk -F '>' -v csv=",${keep_csv}," '
			{
				if ($1 ~ /^[0-9]+$/ && index(csv, "," $1 ",") == 0) next
				print
			}
		' "${file_path}" > "${tmp_file}" 2>/dev/null && mv -f "${tmp_file}" "${file_path}" || rm -f "${tmp_file}" >/dev/null 2>&1
	done
}

fss_clear_reference_notice() {
	dbus remove "${FSS_REFERENCE_NOTICE_DBUS_KEY}" >/dev/null 2>&1
	dbus remove "${FSS_REFERENCE_NOTICE_TS_DBUS_KEY}" >/dev/null 2>&1
	dbus remove "${FSS_REFERENCE_NOTICE_DBUS_KEY_LEGACY}" >/dev/null 2>&1
	dbus remove "${FSS_REFERENCE_NOTICE_TS_DBUS_KEY_LEGACY}" >/dev/null 2>&1
}

fss_get_node_catalog_ts() {
	local ts

	ts=$(dbus get fss_node_catalog_ts)
	printf '%s' "${ts}" | grep -Eq '^[0-9]+$' || ts="0"
	printf '%s' "${ts}"
}

fss_now_ts_ms() {
	local now_sec

	now_sec=$(date +%s)
	printf '%s' "${now_sec}" | grep -Eq '^[0-9]+$' || now_sec="0"
	printf '%s000' "${now_sec}"
}

fss_next_ts_ms() {
	local old_ts="$1"
	local now_ts

	now_ts=$(fss_now_ts_ms)
	awk -v now="${now_ts}" -v old="${old_ts}" 'BEGIN {
		if (now !~ /^[0-9]+$/) now = 0
		if (old !~ /^[0-9]+$/) old = 0
		if ((now + 0) <= (old + 0)) now = (old + 0) + 1
		printf "%.0f", now + 0
	}'
}

fss_touch_node_catalog_ts() {
	local old_ts now_ts

	old_ts=$(fss_get_node_catalog_ts)
	now_ts=$(fss_next_ts_ms "${old_ts}")
	dbus set fss_node_catalog_ts="${now_ts}"
	printf '%s' "${now_ts}"
}

fss_get_node_config_ts() {
	local ts

	ts=$(dbus get fss_node_config_ts)
	printf '%s' "${ts}" | grep -Eq '^[0-9]+$' || ts="0"
	printf '%s' "${ts}"
}

fss_touch_node_config_ts() {
	local old_ts now_ts

	old_ts=$(fss_get_node_config_ts)
	now_ts=$(fss_next_ts_ms "${old_ts}")
	dbus set fss_node_config_ts="${now_ts}"
	printf '%s' "${now_ts}"
}

fss_node_field_affects_direct_domains() {
	case "$1" in
	type|server|naive_server|hy2_server|anytls_server|mieru_server|v2ray_use_json|v2ray_json|xray_use_json|xray_json|xray_xhttp_extra|tuic_json|chain_relay_id|chain_landing_id)
		return 0
		;;
	esac
	return 1
}

fss_get_node_direct_cache_meta_value() {
	local key="$1"

	[ -f "${FSS_NODE_DIRECT_CACHE_META_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${FSS_NODE_DIRECT_CACHE_META_FILE}" | sed -n '1p'
}

fss_write_node_direct_cache_meta() {
	local catalog_ts="$1"
	local is_empty="${2:-0}"
	local cache_dir="${FSS_NODE_DIRECT_CACHE_META_FILE%/*}"
	local tmp_file="${FSS_NODE_DIRECT_CACHE_META_FILE}.tmp.$$"

	mkdir -p "${cache_dir}" || return 1
	cat > "${tmp_file}" <<-EOF
		catalog_ts=${catalog_ts}
		built_at=$(date +%s)
		empty=${is_empty}
	EOF
	mv -f "${tmp_file}" "${FSS_NODE_DIRECT_CACHE_META_FILE}"
}

fss_node_direct_cache_is_fresh() {
	local catalog_ts=""
	local cached_ts=""
	local cached_empty=""

	[ -f "${FSS_NODE_DIRECT_CACHE_META_FILE}" ] || return 1
	catalog_ts=$(fss_get_node_catalog_ts)
	[ "${catalog_ts}" != "0" ] || return 1
	cached_ts=$(fss_get_node_direct_cache_meta_value "catalog_ts")
	[ -n "${cached_ts}" ] || return 1
	[ "${cached_ts}" = "${catalog_ts}" ] || return 1
	cached_empty=$(fss_get_node_direct_cache_meta_value "empty")
	if [ "${cached_empty}" = "1" ]; then
		[ ! -s "${FSS_NODE_DIRECT_CACHE_FILE}" ] && [ ! -s "${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}" ]
		return $?
	fi
	[ -s "${FSS_NODE_DIRECT_CACHE_FILE}" ] || return 1
	[ -s "${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}" ] || return 1
	return 0
}

fss_get_node_json_cache_meta_value() {
	local key="$1"

	[ -f "${FSS_NODE_JSON_CACHE_META_FILE}" ] || return 1
	sed -n "s/^${key}=//p" "${FSS_NODE_JSON_CACHE_META_FILE}" | sed -n '1p'
}

fss_write_node_json_cache_meta() {
	local config_ts="$1"
	local cache_dir="${FSS_NODE_JSON_CACHE_META_FILE%/*}"
	local tmp_file="${FSS_NODE_JSON_CACHE_META_FILE}.tmp.$$"

	mkdir -p "${cache_dir}" || return 1
	cat > "${tmp_file}" <<-EOF
		config_ts=${config_ts}
		built_at=$(date +%s)
	EOF
	mv -f "${tmp_file}" "${FSS_NODE_JSON_CACHE_META_FILE}"
}

fss_node_json_cache_is_fresh() {
	local config_ts=""
	local cached_ts=""

	ls "${FSS_NODE_JSON_CACHE_DIR}"/*.json >/dev/null 2>&1 || return 1
	[ -f "${FSS_NODE_JSON_CACHE_META_FILE}" ] || return 1
	config_ts=$(fss_get_node_config_ts)
	[ "${config_ts}" != "0" ] || return 1
	cached_ts=$(fss_get_node_json_cache_meta_value "config_ts")
	[ -n "${cached_ts}" ] || cached_ts=$(fss_get_node_json_cache_meta_value "catalog_ts")
	[ -n "${cached_ts}" ] || return 1
	[ "${cached_ts}" = "${config_ts}" ]
}

fss_clear_node_env_cache_artifacts() {
	rm -rf "${FSS_NODE_ENV_CACHE_DIR}" \
		"${FSS_NODE_ENV_CACHE_DIR}.tmp."* \
		"${FSS_NODE_ENV_CACHE_DIR}.old."* \
		"${FSS_NODE_ENV_CACHE_DIR}.tmp.node_tool" \
		"${FSS_NODE_ENV_CACHE_DIR}.old.node_tool" >/dev/null 2>&1
	rm -f "${FSS_NODE_ENV_CACHE_META_FILE}" >/dev/null 2>&1
}

fss_schedule_webtest_cache_warm() {
	local warm_log="${2:-/tmp/upload/ss_webtest_cache.log}"
	local ignore_pid="$1"
	local webtest_pids=""

	[ -x "${KSROOT}/scripts/ss_webtest.sh" ] || return 0
	[ "$(fss_detect_storage_schema)" = "2" ] || return 0
	[ -n "$(fss_list_node_ids | sed -n '1p')" ] || return 0
	webtest_pids=$(ps | grep -E "ss_webtest\.sh" | awk '{print $1}' | grep -v "^${ignore_pid}$" 2>/dev/null)
	if [ -n "${webtest_pids}" ]; then
		return 0
	fi
	mkdir -p /tmp/upload >/dev/null 2>&1
	if [ "${warm_log}" = "/tmp/upload/ss_log.txt" ]; then
		sh "${KSROOT}/scripts/ss_webtest.sh" warm_cache >> "${warm_log}" 2>&1 &
	else
		sh "${KSROOT}/scripts/ss_webtest.sh" warm_cache > "${warm_log}" 2>&1 &
	fi
}

fss_get_acl_default_ports_value() {
	local modern legacy
	modern=$(dbus get ss_acl_default_ports)
	if [ -n "${modern}" ]; then
		printf '%s' "${modern}"
		return 0
	fi
	legacy=$(dbus get ss_acl_default_port)
	if [ -n "${legacy}" ]; then
		printf '%s' "${legacy}"
		return 0
	fi
	return 1
}

fss_cleanup_acl_default_port_keys() {
	local modern legacy
	modern=$(dbus get ss_acl_default_ports)
	legacy=$(dbus get ss_acl_default_port)
	if [ -z "${modern}" ] && [ -n "${legacy}" ]; then
		dbus set ss_acl_default_ports="${legacy}" || return 1
		modern="${legacy}"
	fi
	if [ -n "${legacy}" ]; then
		dbus remove ss_acl_default_port
	fi
	[ -n "${modern}" ]
}

fss_b64_encode() {
	printf '%s' "$1" | base64 | tr -d '\n'
}

fss_b64_decode() {
	local compact=""
	compact="$(printf '%s' "$1" | tr -d ' \t\r\n')"
	[ -n "${compact}" ] || return 1
	printf '%s' "${compact}" | grep -Eq '^[A-Za-z0-9+/=_-]+$' || return 1
	[ "$(( ${#compact} % 4 ))" -ne "1" ] 2>/dev/null || return 1
	printf '%s' "${compact}" | base64 -d 2>/dev/null || printf '%s' "${compact}" | base64 --decode 2>/dev/null
}

fss_node_json_meta_assignments() {
	local node_json="$1"
	[ -n "${node_json}" ] || return 0
	printf '%s' "${node_json}" | jq -r '
		def text($v):
			if $v == null then
				""
			elif ($v | type) == "string" then
				$v
			else
				($v | tostring)
			end;
		@sh "FSS_NODE_META_B64_MODE=\(text(._b64_mode)); FSS_NODE_META_SOURCE=\(text(._source)); FSS_NODE_META_NAME=\(text(.name)); FSS_NODE_META_GROUP=\(text(.group)); FSS_NODE_META_PROFILE_ID=\(text(._profile_id)); FSS_NODE_META_AIRPORT_IDENTITY=\(text(._airport_identity)); FSS_NODE_META_SOURCE_SCOPE=\(text(._source_scope)); FSS_NODE_META_SOURCE_URL_HASH=\(text(._source_url_hash)); FSS_NODE_META_IDENTITY=\(text(._identity))"
	' 2>/dev/null
}

fss_unpack_node_meta() {
	local node_json="$1"
	local meta_assignments=""

	FSS_NODE_META_B64_MODE=""
	FSS_NODE_META_SOURCE=""
	FSS_NODE_META_NAME=""
	FSS_NODE_META_GROUP=""
	FSS_NODE_META_PROFILE_ID=""
	FSS_NODE_META_AIRPORT_IDENTITY=""
	FSS_NODE_META_SOURCE_SCOPE=""
	FSS_NODE_META_SOURCE_URL_HASH=""
	FSS_NODE_META_IDENTITY=""

	[ -n "${node_json}" ] || return 0
	meta_assignments="$(fss_node_json_meta_assignments "${node_json}")" || return 1
	[ -n "${meta_assignments}" ] && eval "${meta_assignments}"
}

fss_node_json_field_meta_assignments() {
	local node_json="$1"
	local field="$2"
	[ -n "${field}" ] || return 1
	[ -n "${node_json}" ] || return 0
	printf '%s' "${node_json}" | jq -r --arg k "${field}" '
		def text($v):
			if $v == null then
				""
			elif ($v | type) == "string" then
				$v
			else
				($v | tostring)
			end;
		@sh "FSS_NODE_FIELD_VALUE=\(text(.[$k])); FSS_NODE_FIELD_B64_MODE=\(text(._b64_mode)); FSS_NODE_FIELD_SOURCE=\(text(._source))"
	' 2>/dev/null
}

fss_unpack_node_field_meta() {
	local node_json="$1"
	local field="$2"
	local field_assignments=""

	FSS_NODE_FIELD_VALUE=""
	FSS_NODE_FIELD_B64_MODE=""
	FSS_NODE_FIELD_SOURCE=""

	[ -n "${field}" ] || return 1
	[ -n "${node_json}" ] || return 0
	field_assignments="$(fss_node_json_field_meta_assignments "${node_json}" "${field}")" || return 1
	[ -n "${field_assignments}" ] && eval "${field_assignments}"
}

fss_node_json_snapshot_tsv() {
	local node_json="$1"
	[ -n "${node_json}" ] || return 0
	printf '%s' "${node_json}" | jq -r '
		def text($v):
			if $v == null then
				""
			elif ($v | type) == "string" then
				$v
			else
				($v | tostring)
			end;
		[
			text(.name),
			text(.type),
			text((.server // .hy2_server // .anytls_server // .mieru_server)),
			text((.port // .hy2_port // .anytls_port // .mieru_port)),
			text(._identity)
		] | join("\u001f")
	' 2>/dev/null
}

fss_v2_field_plain_value() {
	local node_json="$1"
	local field="$2"
	local value="$3"
	local mode="$4"
	local source="$5"
	local decoded

	[ -n "${field}" ] || return 1
	if ! fss_is_b64_field "${field}"; then
		printf '%s' "${value}"
		return 0
	fi

	if [ -z "${mode}" ] || [ -z "${source}" ]; then
		fss_unpack_node_meta "${node_json}" || return 1
		mode="${FSS_NODE_META_B64_MODE}"
		source="${FSS_NODE_META_SOURCE}"
	fi
	if [ "${mode}" = "raw" ] || [ "${source}" != "subscribe" ]; then
		printf '%s' "${value}"
		return 0
	fi

	decoded=$(fss_b64_decode "${value}")
	if [ "$?" = "0" ]; then
		printf '%s' "${decoded}"
	else
		printf '%s' "${value}"
	fi
}

fss_shell_quote() {
	printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

fss_is_bool_field() {
	printf '%s\n' ${FSS_NODE_BOOL_FIELDS} | grep -Fxq "$1"
}

fss_is_b64_field() {
	printf '%s\n' ${FSS_NODE_B64_FIELDS} | grep -Fxq "$1"
}

fss_is_runtime_field() {
	printf '%s\n' ${FSS_NODE_RUNTIME_FIELDS} | grep -Fxq "$1"
}

fss_resolve_node_field_name() {
	case "$1" in
	xray_svn)
		echo "xray_vcn"
		;;
	hy2_svn)
		echo "hy2_vcn"
		;;
	*)
		echo "$1"
		;;
	esac
}

fss_identity_hash_v1() {
	local sum
	if type cksum >/dev/null 2>&1; then
		sum=$(printf '%s' "$1" | cksum) || return 1
		LC_ALL=C awk -v n="${sum%% *}" 'BEGIN {printf "%04x%04x",int(n/65536),n%65536}'
	else
		printf '%s\n' "$1" | LC_ALL=C awk -f "$KSROOT/scripts/ss_posix_cksum.awk"
	fi
}

fss_identity_slugify() {
	local raw="$1"
	local fallback="$2"
	local slug=""
	slug=$(printf '%s' "${raw}" \
		| tr 'A-Z' 'a-z' \
		| sed 's/[^a-z0-9]\+/_/g; s/^_//; s/_$//')
	[ -n "${slug}" ] || slug="${fallback}"
	printf '%s' "${slug}"
}

fss_legacy_subscribe_url_hash() {
	local sub_url="$1"
	[ -n "${sub_url}" ] || return 1
	sub_url=$(printf '%s' "${sub_url}" | sed 's/%20/ /g')
	printf '%s' "${sub_url}" | md5sum | awk '{print substr($1, 1, 4)}'
}

fss_legacy_subscribe_host_from_url() {
	local sub_url="$1"
	[ -n "${sub_url}" ] || return 1
	sub_url=$(printf '%s' "${sub_url}" | sed 's/%20/ /g')
	printf '%s' "${sub_url}" \
		| sed 's#^[A-Za-z][A-Za-z0-9+.-]*://##' \
		| sed 's#/.*$##' \
		| sed 's#^[^@]*@##' \
		| sed 's#^\[\([^]]*\)\].*$#\1#' \
		| sed 's#:.*$##' \
		| sed -n '1p'
}

fss_legacy_subscribe_domain_tag_from_url() {
	local host=""
	host="$(fss_legacy_subscribe_host_from_url "$1" 2>/dev/null)" || host=""
	[ -n "${host}" ] || return 1
	printf '%s' "${host}" | md5sum | awk '{print substr($1, 1, 4)}'
}

fss_legacy_group_base_from_value() {
	local raw_group="$1"
	local source_tag="$2"
	local group_base=""
	[ -n "${raw_group}" ] || return 1
	[ -n "${source_tag}" ] || return 1
	case "${raw_group}" in
	*_"${source_tag}")
		group_base="${raw_group%_"${source_tag}"}"
		;;
	*)
		return 1
		;;
	esac
	case "${group_base}" in
	""|"null"|"_")
		return 1
		;;
	esac
	printf '%s' "${group_base}"
}

fss_legacy_subscribe_group_from_tags() {
	local source_tag group_label
	for source_tag in "$@"
	do
		[ -n "${source_tag}" ] || continue
		group_label="$(dbus get ss_online_group_${source_tag} 2>/dev/null)"
		[ -n "${group_label}" ] && {
			printf '%s' "${group_label}"
			return 0
		}
	done
	for source_tag in "$@"
	do
		[ -n "${source_tag}" ] || continue
		group_label="$(fss_legacy_subscribe_group_from_legacy_nodes "${source_tag}" 2>/dev/null)" || group_label=""
		[ -n "${group_label}" ] && {
			printf '%s' "${group_label}"
			return 0
		}
	done
	for source_tag in "$@"
	do
		[ -n "${source_tag}" ] || continue
		group_label="$(fss_legacy_subscribe_group_from_schema2_nodes "${source_tag}" 2>/dev/null)" || group_label=""
		[ -n "${group_label}" ] && {
			printf '%s' "${group_label}"
			return 0
		}
	done
	return 1
}

fss_identity_secondary_payload_json() {
	local canonical
	canonical=$(if [ "$#" -gt 0 ]; then
		printf '%s' "$1"
	else
		cat
	fi | jq -L "$KSROOT/scripts" -S -c --arg hint "${2:-}" '
		include "ss_node_defaults";
		# Inputs from a legacy subscription may still have encoded credentials
		# or JSON. Normalize only the hash projection; keep stored fields intact.
		def decode_field($k):
			.[$k] as $v | if ($v|type)!="string" or $v=="" then .
			else .[$k] = (try ($v | gsub("[[:space:]]";"") | gsub("-";"+") | gsub("_";"/")
				| @base64d | if ($k|endswith("_json")) then . as $text | try (fromjson|tojson) catch $text else . end)
				catch $v) end;
		(if $hint!="" then $hint else (._source // "") end) as $src
		| if ._b64_mode!="raw" and ($src=="" or $src=="subscribe") then
			reduce ["password","naive_pass","xray_json","v2ray_json","tuic_json"][] as $k (.; decode_field($k))
		  else . end
		| default_empty_fields | del(
			.name,
			.group,
			.mode,
			._id,
			._schema,
			._rev,
			._source,
			._updated_at,
			._created_at,
			._migrated_from,
			._b64_mode,
			._profile_id,
			._airport_identity,
			._source_scope,
			._source_url_hash,
			._identity_primary,
			._identity_secondary,
			._identity,
			._identity_ver,
			._identity_slot,
			.server_ip,
			.latency,
			.ping
		)
	') || return 1
	case "$canonical" in
	*'\b'*|*'\f'*|*'\u00'*)
		# node-tool emits uppercase hex for C0 controls and a literal DEL.
		# Consume escape pairs so literal backslashes inside JSON stay intact.
		printf '%s\n' "$canonical" | LC_ALL=C awk '{
			while ((i=index($0,"\\"))) {
				printf "%s",substr($0,1,i-1)
				e=substr($0,i+1,1); $0=substr($0,i+2)
				if (e=="b") printf "\\u0008"
				else if (e=="f") printf "\\u000C"
				else if (e=="u" && substr($0,1,4)=="007f") {printf "%c",127; $0=substr($0,5)}
				else if (e=="u") {printf "\\u%s",toupper(substr($0,1,4)); $0=substr($0,5)}
				else printf "\\%s",e
			}
			print
		}' ;;
	*) printf '%s\n' "$canonical" ;;
	esac
}

fss_enrich_node_identity_json() {
	local node_json="$1"
	local explicit_airport="$2"
	local explicit_scope="$3"
	local explicit_url_hash="$4"
	local explicit_source="$5"
	local explicit_profile_id="$6"
	local source=""
	local raw_name=""
	local group_value=""
	local profile_id=""
	local airport_identity=""
	local source_scope=""
	local source_url_hash=""
	local group_base=""
	local primary=""
	local secondary_payload=""
	local secondary=""

	[ -n "${node_json}" ] || return 1
	fss_unpack_node_meta "${node_json}" || return 1
	source="${FSS_NODE_META_SOURCE}"
	[ -n "${source}" ] || source="${explicit_source}"
	[ -n "${source}" ] || source="manual"
	raw_name="${FSS_NODE_META_NAME}"
	group_value="${FSS_NODE_META_GROUP}"
	profile_id="${FSS_NODE_META_PROFILE_ID}"
	[ -n "${explicit_profile_id}" ] && profile_id="${explicit_profile_id}"
	source_url_hash="${FSS_NODE_META_SOURCE_URL_HASH}"
	[ -n "${explicit_url_hash}" ] && source_url_hash="${explicit_url_hash}"
	airport_identity="${FSS_NODE_META_AIRPORT_IDENTITY}"
	[ -n "${explicit_airport}" ] && airport_identity="${explicit_airport}"
	source_scope="${FSS_NODE_META_SOURCE_SCOPE}"
	[ -n "${explicit_scope}" ] && source_scope="${explicit_scope}"

	if [ "${source}" = "subscribe" ]; then
		group_base="$group_value"
		case "$group_value" in
		?*_[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
			group_base=${group_value%_*}
			[ -n "$source_url_hash" ] || source_url_hash=${group_value##*_}
			;;
		esac
		[ -n "$airport_identity" ] || airport_identity=$(fss_identity_slugify "$group_base" sub)
		if [ -n "$profile_id" ]; then
			source_scope="profile_$profile_id"
		elif [ -z "$source_scope" ]; then
			source_scope="${airport_identity}${source_url_hash:+_$source_url_hash}"
		fi
	else
		[ -n "${airport_identity}" ] || airport_identity="local"
		[ -n "${source_scope}" ] || source_scope="local"
		if [ "${source_scope}" = "local" ]; then
			source_url_hash=""
		fi
	fi

	primary=$(fss_identity_hash_v1 "${source_scope}$(printf '\037')${raw_name}") || return 1
	secondary_payload=$(fss_identity_secondary_payload_json "${node_json}" "${explicit_source}") || return 1
	secondary=$(fss_identity_hash_v1 "${secondary_payload}") || return 1

	printf '%s' "${node_json}" | jq -c \
		--arg source "${source}" \
		--arg profile_id "${profile_id}" \
		--arg airport_identity "${airport_identity}" \
		--arg source_scope "${source_scope}" \
		--arg source_url_hash "${source_url_hash}" \
		--arg identity_primary "${primary}" \
		--arg identity_secondary "${secondary}" \
		'
		. + {
			"_source": (if (._source // "") == "" then $source else ._source end),
			"_profile_id": $profile_id,
			"_airport_identity": $airport_identity,
			"_source_scope": $source_scope,
			"_source_url_hash": $source_url_hash,
			"_identity_primary": $identity_primary,
			"_identity_secondary": $identity_secondary,
			"_identity": ($identity_primary + "_" + $identity_secondary),
			"_identity_ver": "1"
		}
	'
}

fss_enrich_node_identity_file() {
	local input_file="$1"
	local output_file="$2"
	local explicit_airport="$3"
	local explicit_scope="$4"
	local explicit_url_hash="$5"
	local explicit_source="$6"
	local explicit_profile_id="$7"
	local line=""

	[ -f "${input_file}" ] || return 1
	[ -n "${output_file}" ] || return 1
	: > "${output_file}"
	while IFS= read -r line || [ -n "${line}" ]
	do
		[ -n "${line}" ] || continue
		fss_enrich_node_identity_json "${line}" "${explicit_airport}" "${explicit_scope}" "${explicit_url_hash}" "${explicit_source}" "${explicit_profile_id}" >> "${output_file}" || return 1
	done < "${input_file}"
}

fss_prune_node_json() {
	if [ "$#" -gt 0 ]; then
		printf '%s' "$1"
	else
		cat
	fi | jq -c '
		def keep_common($k):
			$k == "group"
			or $k == "name"
			or $k == "mode"
			or $k == "type";
		def keep_type($type; $k):
			if $type == "0" then
				$k == "server"
				or $k == "port"
				or $k == "method"
				or $k == "password"
				or $k == "ss_obfs"
				or $k == "ss_obfs_host"
			elif $type == "1" then
				$k == "server"
				or $k == "port"
				or $k == "method"
				or $k == "password"
				or $k == "rss_protocol"
				or $k == "rss_protocol_param"
				or $k == "rss_obfs"
				or $k == "rss_obfs_param"
			elif $type == "3" then
				$k == "server"
				or $k == "port"
				or $k == "v2ray_uuid"
				or $k == "v2ray_alterid"
				or $k == "v2ray_security"
				or $k == "v2ray_network"
				or $k == "v2ray_headtype_tcp"
				or $k == "v2ray_headtype_kcp"
				or $k == "v2ray_kcp_seed"
				or $k == "v2ray_headtype_quic"
				or $k == "v2ray_grpc_mode"
				or $k == "v2ray_grpc_authority"
				or $k == "v2ray_network_path"
				or $k == "v2ray_network_host"
				or $k == "v2ray_network_security"
				or $k == "v2ray_network_security_ai"
				or $k == "v2ray_network_security_alpn_h3"
				or $k == "v2ray_network_security_alpn_h2"
				or $k == "v2ray_network_security_alpn_http"
				or $k == "v2ray_network_security_sni"
				or $k == "v2ray_mux_concurrency"
				or $k == "v2ray_json"
				or $k == "v2ray_use_json"
				or $k == "v2ray_mux_enable"
			elif $type == "4" then
				$k == "server"
				or $k == "port"
				or $k == "xray_uuid"
				or $k == "xray_alterid"
				or $k == "xray_prot"
				or $k == "xray_encryption"
				or $k == "xray_flow"
				or $k == "xray_network"
				or $k == "xray_headtype_tcp"
				or $k == "xray_headtype_kcp"
				or $k == "xray_kcp_seed"
				or $k == "xray_headtype_quic"
				or $k == "xray_grpc_mode"
				or $k == "xray_grpc_authority"
				or $k == "xray_xhttp_mode" or $k == "xray_xhttp_extra" or $k == "xray_fm"
				or $k == "xray_network_path"
				or $k == "xray_network_host"
				or $k == "xray_network_security"
				or $k == "xray_network_security_ai"
				or $k == "xray_network_security_alpn_h3"
				or $k == "xray_network_security_alpn_h2"
				or $k == "xray_network_security_alpn_http"
				or $k == "xray_network_security_sni"
				or $k == "xray_pcs"
				or $k == "xray_vcn"
				or $k == "xray_fingerprint"
				or $k == "xray_publickey"
				or $k == "xray_shortid"
				or $k == "xray_spiderx"
				or $k == "xray_show"
				or $k == "xray_json"
				or $k == "xray_use_json"
			elif $type == "5" then
				$k == "server"
				or $k == "port"
				or $k == "trojan_ai"
				or $k == "trojan_alpn_h3"
				or $k == "trojan_alpn_h2"
				or $k == "trojan_alpn_http"
				or $k == "trojan_uuid"
				or $k == "trojan_sni"
				or $k == "trojan_pcs"
				or $k == "trojan_vcn"
				or $k == "trojan_tfo"
				or $k == "trojan_plugin"
				or $k == "trojan_obfs"
				or $k == "trojan_obfshost"
				or $k == "trojan_obfsuri"
			elif $type == "6" then
				$k == "naive_prot"
				or $k == "naive_server"
				or $k == "naive_port"
				or $k == "naive_user"
				or $k == "naive_pass"
			elif $type == "7" then
				$k == "tuic_json"
			elif $type == "8" then
				$k == "hy2_server"
				or $k == "hy2_port" or $k == "hy2_hop_interval"
				or $k == "hy2_pass"
				or $k == "hy2_up"
				or $k == "hy2_dl"
				or $k == "hy2_obfs"
				or $k == "hy2_obfs_pass"
				or $k == "hy2_sni"
				or $k == "hy2_pcs"
				or $k == "hy2_vcn"
				or $k == "hy2_ai"
				or $k == "hy2_tfo"
				or $k == "hy2_cg"
				or $k == "hy2_fm"
			elif $type == "9" then
				$k == "anytls_server"
				or $k == "anytls_port"
				or $k == "anytls_pass"
				or $k == "anytls_sni" or $k == "anytls_pcs" or $k == "anytls_no_reuse" or $k == "anytls_dial_timeout" or $k == "anytls_idle_check" or $k == "anytls_idle_timeout" or $k == "anytls_min_idle"
				or $k == "anytls_ai"
			elif $type == "10" then
				$k == "chain_relay_id"
				or $k == "chain_relay_identity"
				or $k == "chain_landing_id"
				or $k == "chain_landing_identity"
			elif $type == "11" then
				$k == "mieru_server"
				or $k == "mieru_port"
				or $k == "mieru_transport"
				or $k == "mieru_user"
				or $k == "mieru_pass"
				or $k == "mieru_mux"
				or $k == "mieru_handshake"
				or $k == "mieru_mtu"
				or $k == "mieru_tp"
			else
				false
			end;
		. as $root
		| (($root.type // "") | tostring) as $type
		| with_entries(select((.key | startswith("_")) or keep_common(.key) or keep_type($type; .key)))
	'
}

fss_get_plugin_version() {
	local version
	version=$(dbus get ss_basic_version_local)
	[ -n "${version}" ] && {
		echo "${version}"
		return
	}
	[ -f "${KSROOT}/ss/version" ] && cat ${KSROOT}/ss/version
}

fss_detect_storage_schema() {
	local schema
	if [ -n "${FSS_STORAGE_SCHEMA_CACHE:-}" ]; then
		printf '%s\n' "${FSS_STORAGE_SCHEMA_CACHE}"
		return 0
	fi
	schema=$(dbus get fss_data_schema)
	if [ "${schema}" = "2" ];then
		FSS_STORAGE_SCHEMA_CACHE="2"
	else
		FSS_STORAGE_SCHEMA_CACHE="1"
	fi
	export FSS_STORAGE_SCHEMA_CACHE
	printf '%s\n' "${FSS_STORAGE_SCHEMA_CACHE}"
}

fss_set_storage_schema_cache() {
	case "$1" in
	2)
		FSS_STORAGE_SCHEMA_CACHE="2"
		;;
	*)
		FSS_STORAGE_SCHEMA_CACHE="1"
		;;
	esac
	export FSS_STORAGE_SCHEMA_CACHE
}

fss_clear_schema2_migration_notice() {
	dbus remove fss_data_migration_notice
	dbus remove fss_data_migration_time
	dbus remove fss_data_legacy_snapshot
	dbus remove fss_data_migrating
}

fss_mark_native_schema2_storage() {
	local next_id=""
	local max_id=""

	dbus set fss_data_schema=2
	fss_set_storage_schema_cache 2 >/dev/null 2>&1 || true
	next_id=$(dbus get fss_node_next_id)
	if [ -z "${next_id}" ];then
		max_id=$(dbus get fss_node_order | tr ',' '\n' | sed '/^$/d' | sort -n | tail -n1)
		[ -n "${max_id}" ] || max_id=0
		dbus set fss_node_next_id="$((max_id + 1))"
	fi
	dbus set fss_data_migrated=1
	fss_clear_schema2_migration_notice
	fss_clear_legacy_nodes >/dev/null 2>&1 || true
}

fss_legacy_node_count() {
	fss_list_legacy_node_indices | sed '/^$/d' | wc -l
}

fss_kv_lines_to_json() {
	jq -Rs '
		split("\u0000") as $kv
		| reduce range(0; ($kv | length) - 1; 2) as $i ({};
			if ($kv[$i] // "") == "" then
				.
			else
				. + {($kv[$i]): ($kv[$i + 1] // "")}
			end
		)
	'
}

fss_emit_kv_lines() {
	while IFS= read -r line
	do
		[ -z "${line}" ] && continue
		local key=${line%%=*}
		local value=${line#*=}
		printf '%s\0%s\0' "${key}" "${value}"
	done
}

fss_csv_to_json_array() {
	local csv="$1"
	if [ -z "${csv}" ];then
		echo '[]'
		return
	fi
	printf '%s' "${csv}" | tr ',' '\n' | sed '/^$/d' | jq -Rsc 'split("\n") | map(select(length > 0))'
}

fss_mktemp_dir() {
	local prefix="$1"
	local base_dir="/tmp"
	local try path

	[ -n "${prefix}" ] || prefix="fss_tmp"
	if command -v mktemp >/dev/null 2>&1;then
		mktemp -d "${base_dir}/${prefix}.XXXXXX" 2>/dev/null && return 0
	fi

	try=0
	while [ "${try}" -lt 16 ]
	do
		path="${base_dir}/${prefix}.$$.${RANDOM:-0}.${try}"
		if mkdir -p "${path}" 2>/dev/null;then
			echo "${path}"
			return 0
		fi
		try=$((try + 1))
	done

	return 1
}

fss_list_legacy_node_indices() {
	dbus list ssconf_basic_name_ | while IFS= read -r line
	do
		[ -z "${line}" ] && continue
		line=${line%%=*}
		echo "${line}" | sed -n 's/^.*_\([0-9]\+\)$/\1/p'
	done | sort -n
}

fss_clear_v2_nodes() {
	fss_clear_webtest_cache_all
	fss_clear_webtest_runtime_results
	rm -f "${FSS_NODE_DIRECT_CACHE_FILE}" \
		"${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}" \
		"${FSS_NODE_DIRECT_RUNTIME_FILE}" \
		"${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}" \
		"${FSS_NODE_DIRECT_RUNTIME_OTHER_FILE}" \
		"${FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE}" \
		"${FSS_NODE_DIRECT_RETRY_FILE}" \
		"${FSS_NODE_DIRECT_CACHE_META_FILE}" >/dev/null 2>&1
	fss_clear_airport_special_confs >/dev/null 2>&1 || true
	dbus list fss_node_ | while IFS= read -r line
	do
		[ -z "${line}" ] && continue
		dbus remove "${line%%=*}"
	done
	dbus remove fss_node_order
	dbus remove fss_node_current
	dbus remove fss_node_failover_backup
	dbus remove "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}"
	dbus remove "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}"
	dbus remove "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY_LEGACY}"
	dbus remove "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY_LEGACY}"
	fss_clear_reference_notice
	dbus remove fss_data_airport_dns_conflicts >/dev/null 2>&1 || true
	dbus remove fss_node_next_id
	dbus remove fss_data_schema
	fss_set_storage_schema_cache 1
	dbus remove fss_data_migrated
	dbus remove fss_data_migration_notice
	dbus remove fss_data_migration_time
	dbus remove fss_data_legacy_snapshot
	dbus remove fss_data_migrating
	fss_touch_node_catalog_ts >/dev/null 2>&1
	fss_touch_node_config_ts >/dev/null 2>&1
}

fss_clear_legacy_nodes() {
	dbus list ssconf_basic_ | while IFS= read -r line
	do
		[ -z "${line}" ] && continue
		line=${line%%=*}
		echo "${line}" | grep -Eq '_[0-9]+$' || continue
		dbus remove "${line}"
	done
	if [ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ];then
		local current_id=""
		current_id=$(dbus get fss_node_current)
		[ -n "${current_id}" ] && dbus set ssconf_basic_node="${current_id}" || dbus remove ssconf_basic_node
	else
		dbus remove ssconf_basic_node
	fi
}

fss_clear_all_node_storage() {
	fss_clear_legacy_nodes
	fss_clear_v2_nodes
	dbus remove ss_failover_s4_3
}

fss_prepare_migration_state() {
	if [ "$(dbus get fss_data_migrating)" = "1" ] && [ "$(fss_detect_storage_schema)" != "2" ];then
		fss_clear_v2_nodes
	fi
}

fss_migration_snapshot_path() {
	local ts="$1"
	[ -z "${ts}" ] && ts=$(date +%Y%m%d_%H%M%S)
	mkdir -p "${FSS_NODE_MIGRATION_DIR}" >/dev/null 2>&1
	echo "${FSS_NODE_MIGRATION_DIR}/legacy_migration_${ts}.sh"
}

fss_latest_migration_snapshot() {
	set -- "${FSS_NODE_MIGRATION_DIR}"/legacy_migration_[0-9]*_[0-9]*.sh
	[ -e "$1" ] || return 1
	ls -1t "$@" 2>/dev/null | sed -n '1p'
}

fss_resolve_migration_snapshot() {
	local snapshot_path latest_snapshot

	snapshot_path=$(dbus get fss_data_legacy_snapshot)
	if [ -n "${snapshot_path}" ] && [ -f "${snapshot_path}" ];then
		echo "${snapshot_path}"
		return 0
	fi

	latest_snapshot=$(fss_latest_migration_snapshot) || return 1
	[ -n "${latest_snapshot}" ] || return 1
	dbus set fss_data_legacy_snapshot="${latest_snapshot}"
	echo "${latest_snapshot}"
}

fss_prune_migration_snapshots() {
	local keep_count="$1"
	local current_snapshot keep_file keep_sorted entry kept=0

	[ -d "${FSS_NODE_MIGRATION_DIR}" ] || return 0
	[ -n "${keep_count}" ] || keep_count="${FSS_NODE_MIGRATION_KEEP}"
	keep_file="/tmp/fss_migration_keep.$$"
	keep_sorted="${keep_file}.sorted"
	: > "${keep_file}"

	current_snapshot=$(fss_resolve_migration_snapshot 2>/dev/null)
	if [ -n "${current_snapshot}" ] && [ -f "${current_snapshot}" ];then
		echo "${current_snapshot}" >> "${keep_file}"
	fi

	set -- "${FSS_NODE_MIGRATION_DIR}"/legacy_migration_[0-9]*_[0-9]*.sh
	if [ ! -e "$1" ];then
		rm -f "${keep_file}" "${keep_sorted}"
		return 0
	fi

	for entry in $(ls -1t "$@" 2>/dev/null)
	do
		kept=$((kept + 1))
		[ "${kept}" -le "${keep_count}" ] && echo "${entry}" >> "${keep_file}"
	done

	sort -u "${keep_file}" > "${keep_sorted}" 2>/dev/null || cp -f "${keep_file}" "${keep_sorted}"
	for entry in "$@"
	do
		[ -e "${entry}" ] || continue
		grep -Fxq "${entry}" "${keep_sorted}" || rm -f "${entry}"
	done
	rm -f "${keep_file}" "${keep_sorted}"
}

fss_report_progress() {
	local progress_cb="$1"
	shift
	[ -n "${progress_cb}" ] || return 0
	type "${progress_cb}" >/dev/null 2>&1 || return 0
	"${progress_cb}" "$@"
}

fss_create_migration_snapshot() {
	local snapshot_path="$1"
	local progress_cb="$2"
	[ -z "${snapshot_path}" ] && snapshot_path=$(fss_migration_snapshot_path)
	fss_report_progress "${progress_cb}" "阶段1/4：生成旧版兼容快照..."
	fss_export_legacy_backup "${snapshot_path}" || return 1
	fss_prune_migration_snapshots
}

fss_auto_migrate_if_needed() {
	local remove_legacy="$1"
	local progress_cb="$2"
	local legacy_count=0

	[ -n "${remove_legacy}" ] || remove_legacy=1
	fss_prepare_migration_state
	[ "$(fss_detect_storage_schema)" = "2" ] && return 0

	legacy_count=$(fss_legacy_node_count)
	[ "${legacy_count}" -gt 0 ] || return 2

	fss_migrate_legacy_nodes "${remove_legacy}" "${progress_cb}" || return 1
	if [ "${remove_legacy}" = "1" ] && [ "$(fss_legacy_node_count)" -gt 0 ];then
		fss_clear_legacy_nodes
	fi
	return 0
}

fss_compact_json_value() {
	printf '%s' "$1" | jq -c . 2>/dev/null || printf '%s' "$1"
}

fss_export_global_json() {
	type fss_owned_settings >/dev/null 2>&1 || . "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_lifecycle.sh" || return 1
	dbus list ss | fss_owned_settings | grep -v '^ssconf_basic_' | grep -v '^ss_acl_' | grep -v '^ssid_' | grep -v '^ss_failover_s4_3=' | fss_emit_kv_lines | fss_kv_lines_to_json
}

fss_export_acl_json() {
	local acl_default_ports=""
	acl_default_ports=$(fss_get_acl_default_ports_value)
	{
		dbus list ss_acl_ | grep -v '^ss_acl_default_port=' | grep -v '^ss_acl_default_ports='
		[ -n "${acl_default_ports}" ] && printf 'ss_acl_default_ports=%s\n' "${acl_default_ports}"
	} | fss_emit_kv_lines | fss_kv_lines_to_json
}

fss_clear_global_config_storage() {
	dbus list ss 2>/dev/null | cut -d "=" -f 1 | grep -v '^ssconf_basic_' | grep -v '^ss_acl_' | grep -v '^ssid_' | grep -v '^ss_failover_s4_3$' | while IFS= read -r key
	do
		[ -n "${key}" ] || continue
		dbus remove "${key}"
	done
}

fss_clear_acl_config_storage() {
	dbus list ss_acl_ 2>/dev/null | cut -d "=" -f 1 | while IFS= read -r key
	do
		[ -n "${key}" ] || continue
		dbus remove "${key}"
	done
}

fss_clear_global_and_acl_storage() {
	fss_clear_global_config_storage
	fss_clear_acl_config_storage
	fss_cleanup_acl_default_port_keys >/dev/null 2>&1
}

fss_node_json_has_identity_meta() {
	local node_json="$1"
	[ -n "${node_json}" ] || return 1
	case "${node_json}" in
	*'"_identity"'*)
		;;
	*)
		return 1
		;;
	esac
	case "${node_json}" in
	*'"_source"'*)
		;;
	*)
		return 1
		;;
	esac
	case "${node_json}" in
	*'"_airport_identity"'*)
		;;
	*)
		return 1
		;;
	esac
	case "${node_json}" in
	*'"_source_scope"'*)
		;;
	*)
		return 1
		;;
	esac
	return 0
}

fss_node_json_simple_value() {
	local node_json="$1"
	local field="$2"
	local value=""
	[ -n "${node_json}" ] || return 1
	[ -n "${field}" ] || return 1
	value="$(printf '%s' "${node_json}" | sed -n 's/.*"'"${field}"'"[[:space:]]*:[[:space:]]*"\([^"\\]*\)".*/\1/p' | sed -n '1p')"
	if [ -z "${value}" ];then
		value="$(printf '%s' "${node_json}" | sed -n 's/.*"'"${field}"'"[[:space:]]*:[[:space:]]*\([^,}][^,}]*\).*/\1/p' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed -n '1p')"
	fi
	printf '%s' "${value}"
}

fss_v2_get_node_json_by_id() {
	local node_id="$1"
	local blob=""
	local node_json=""
	local enriched_json=""
	blob=$(dbus get fss_node_${node_id})
	[ -z "${blob}" ] && return 1
	node_json="$(fss_b64_decode "${blob}")" || return 1
	[ -n "${node_json}" ] || return 1
	if fss_node_json_has_identity_meta "${node_json}"; then
		printf '%s' "${node_json}"
		return 0
	fi
	enriched_json="$(fss_enrich_node_identity_json "${node_json}" "" "" "" "" 2>/dev/null)" || return 1
	if [ "${FSS_NODE_READONLY:-0}" != 1 ] && [ -n "${enriched_json}" ] && [ "${enriched_json}" != "${node_json}" ]; then
		dbus set fss_node_${node_id}="$(fss_b64_encode "${enriched_json}")" >/dev/null 2>&1 || true
	fi
	printf '%s' "${enriched_json:-${node_json}}"
}

fss_dump_v2_node_json_dir() {
	local output_dir="$1"
	local line key value node_id

	[ -n "${output_dir}" ] || return 1
	mkdir -p "${output_dir}" || return 1
	dbus list fss_node_ 2>/dev/null | while IFS= read -r line
	do
		[ -n "${line}" ] || continue
		key=${line%%=*}
		value=${line#*=}
		case "${key}" in
		fss_node_[0-9]*)
			node_id=${key#fss_node_}
			printf '%s' "${node_id}" | grep -Eq '^[0-9]+$' || continue
			fss_b64_decode "${value}" > "${output_dir}/${node_id}.json" 2>/dev/null || {
				return 1
			}
			;;
		esac
	done
}

fss_list_node_ids() {
	local schema
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		printf '%s\n' "$(dbus get fss_node_order)" | tr ',' '\n' | sed '/^$/d'
	else
		fss_list_legacy_node_indices
	fi
}

fss_get_node_count() {
	fss_list_node_ids | sed '/^$/d' | wc -l
}

fss_get_first_node_id() {
	local schema=""
	local order=""

	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		order="$(dbus get fss_node_order)"
		[ -n "${order}" ] || return 1
		printf '%s\n' "${order%%,*}"
		return 0
	fi
	fss_list_node_ids | sed -n '1p'
}

fss_node_id_exists() {
	local node_id="$1"
	local schema=""
	local blob=""

	[ -n "${node_id}" ] || return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		printf '%s' "${node_id}" | grep -Eq '^[0-9]+$' || return 1
		blob="$(dbus get fss_node_${node_id})"
		[ -n "${blob}" ]
		return $?
	fi
	fss_list_node_ids | grep -Fxq "${node_id}"
}

fss_resolve_reference_node_id() {
	local node_id="$1"
	local node_identity="$2"
	local allow_blank="$3"
	local resolved_id=""

	[ -n "${allow_blank}" ] || allow_blank="0"
	if [ -n "${node_id}" ] && fss_node_id_exists "${node_id}" &&
		{ [ -z "$node_identity" ] || [ "$(fss_get_node_identity_by_id "$node_id")" = "$node_identity" ]; }; then
		printf '%s' "${node_id}"
		return 0
	fi
	if [ -n "${node_identity}" ]; then
		resolved_id=$(fss_find_node_id_by_identity "${node_identity}" 2>/dev/null)
		if [ -n "${resolved_id}" ]; then
			printf '%s' "${resolved_id}"
			return 0
		fi
		return 1
	fi
	if [ "${allow_blank}" = "1" ]; then
		return 1
	fi
	resolved_id=$(fss_get_first_node_id)
	[ -n "${resolved_id}" ] || return 1
	printf '%s' "${resolved_id}"
}

fss_set_schema2_reference_node_id() {
	local id_key="$1"
	local identity_key="$2"
	local node_id="$3"
	local node_identity=""

	[ -n "${id_key}" ] || return 1
	[ -n "${identity_key}" ] || return 1
	if [ -n "${node_id}" ]; then
		if ! fss_node_id_exists "${node_id}"; then
			dbus remove "${id_key}"
			dbus remove "${identity_key}"
			case "${identity_key}" in
			"${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}")
				dbus remove "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY_LEGACY}"
				;;
			"${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}")
				dbus remove "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY_LEGACY}"
				;;
			esac
			return 0
		fi
		dbus set "${id_key}=${node_id}"
		node_identity=$(fss_get_node_identity_by_id "${node_id}" 2>/dev/null)
		if [ -n "${node_identity}" ]; then
			dbus set "${identity_key}=${node_identity}"
			case "${identity_key}" in
			"${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}")
				dbus remove "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY_LEGACY}"
				;;
			"${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}")
				dbus remove "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY_LEGACY}"
				;;
			esac
		else
			dbus remove "${identity_key}"
			case "${identity_key}" in
			"${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}")
				dbus remove "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY_LEGACY}"
				;;
			"${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}")
				dbus remove "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY_LEGACY}"
				;;
			esac
		fi
	else
		dbus remove "${id_key}"
		dbus remove "${identity_key}"
		case "${identity_key}" in
		"${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}")
			dbus remove "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY_LEGACY}"
			;;
		"${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}")
			dbus remove "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY_LEGACY}"
			;;
		esac
	fi
}

fss_resolve_current_node_id() {
	local schema current_id current_identity resolved_id
	FSS_CURRENT_NODE_ID_RESULT=""
	if [ -n "${fss_trial_node:-}" ]; then
		FSS_CURRENT_NODE_ID_RESULT=$fss_trial_node
		return 0
	fi
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		current_id=$(dbus get fss_node_current)
		current_identity=$(dbus get "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}")
		[ -n "${current_identity}" ] || current_identity=$(dbus get "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY_LEGACY}")
		resolved_id=$(fss_resolve_reference_node_id "${current_id}" "${current_identity}" "0" 2>/dev/null)
		[ -n "$resolved_id" ] || [ -z "$current_identity" ] || return 1
		[ -n "${resolved_id}" ] || resolved_id=$(fss_get_first_node_id)
		if [ "${FSS_NODE_READONLY:-0}" != 1 ]; then
			if [ -n "${resolved_id}" ] && [ "${resolved_id}" != "${current_id}" ]; then
				fss_set_schema2_reference_node_id "fss_node_current" "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}" "${resolved_id}" >/dev/null 2>&1
			elif [ -z "${resolved_id}" ] && [ -n "${current_id}${current_identity}" ]; then
				fss_set_schema2_reference_node_id "fss_node_current" "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}" "" >/dev/null 2>&1
			fi
		fi
		current_id="${resolved_id}"
	else
		current_id=$(dbus get ssconf_basic_node)
		[ -z "${current_id}" ] && current_id=$(fss_get_first_node_id)
	fi
	FSS_CURRENT_NODE_ID_RESULT="${current_id}"
	[ -n "${FSS_CURRENT_NODE_ID_RESULT}" ]
}

fss_get_current_node_id() {
	fss_resolve_current_node_id || return 1
	printf '%s\n' "${FSS_CURRENT_NODE_ID_RESULT}"
}

fss_resolve_failover_node_id() {
	local schema failover_id failover_identity resolved_id
	FSS_FAILOVER_NODE_ID_RESULT=""
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		failover_id=$(dbus get fss_node_failover_backup)
		failover_identity=$(dbus get "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}")
		[ -n "${failover_identity}" ] || failover_identity=$(dbus get "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY_LEGACY}")
		resolved_id=$(fss_resolve_reference_node_id "${failover_id}" "${failover_identity}" "1" 2>/dev/null)
		[ -n "$resolved_id" ] || [ -z "$failover_identity" ] || return 1
		if [ -n "${resolved_id}" ]; then
			if [ "${FSS_NODE_READONLY:-0}" != 1 ] && [ "${resolved_id}" != "${failover_id}" ]; then
				fss_set_schema2_reference_node_id "fss_node_failover_backup" "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}" "${resolved_id}" >/dev/null 2>&1
			fi
			FSS_FAILOVER_NODE_ID_RESULT="${resolved_id}"
			return 0
		else
			[ "${FSS_NODE_READONLY:-0}" != 1 ] && [ -n "${failover_id}${failover_identity}" ] && fss_set_schema2_reference_node_id "fss_node_failover_backup" "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}" "" >/dev/null 2>&1
			return 1
		fi
	else
		FSS_FAILOVER_NODE_ID_RESULT="$(dbus get ss_failover_s4_3)"
		[ -n "${FSS_FAILOVER_NODE_ID_RESULT}" ]
	fi
}

fss_get_failover_node_id() {
	fss_resolve_failover_node_id || return 1
	printf '%s\n' "${FSS_FAILOVER_NODE_ID_RESULT}"
}

fss_get_node_identity_by_id() {
	local node_id="$1"
	local schema node_json node_identity=""

	[ -n "${node_id}" ] || return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		node_json=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null) || return 1
		node_identity="$(fss_node_json_simple_value "${node_json}" "_identity" 2>/dev/null)"
		if [ -z "${node_identity}" ]; then
			node_json=$(fss_enrich_node_identity_json "${node_json}" "" "" "" "" 2>/dev/null) || return 1
			node_identity="$(fss_node_json_simple_value "${node_json}" "_identity" 2>/dev/null)"
			[ "${FSS_NODE_READONLY:-0}" != 1 ] && [ -n "${node_identity}" ] && dbus set fss_node_${node_id}="$(fss_b64_encode "${node_json}")"
		fi
	else
		node_json=$(fss_node_legacy_to_v2_json "${node_id}" "${node_id}" "legacy-runtime" "" 2>/dev/null) || return 1
		node_json=$(fss_enrich_node_identity_json "${node_json}" "" "" "" "" 2>/dev/null) || return 1
		fss_unpack_node_meta "${node_json}" || return 1
		node_identity="${FSS_NODE_META_IDENTITY}"
	fi
	printf '%s' "${node_identity}"
}

fss_get_node_source_scope_by_id() {
	local node_id="$1"
	local schema node_json node_scope=""

	[ -n "${node_id}" ] || return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		node_json=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null) || return 1
		node_scope="$(fss_node_json_simple_value "${node_json}" "_source_scope" 2>/dev/null)"
	else
		node_json=$(fss_node_legacy_to_v2_json "${node_id}" "${node_id}" "legacy-runtime" "" 2>/dev/null) || return 1
		node_json=$(fss_enrich_node_identity_json "${node_json}" "" "" "" "" 2>/dev/null) || return 1
		fss_unpack_node_meta "${node_json}" || return 1
		node_scope="${FSS_NODE_META_SOURCE_SCOPE}"
	fi
	printf '%s' "${node_scope}"
}

fss_get_node_profile_id_by_id() {
	local node_id="$1"
	local schema node_json profile_id=""

	[ -n "${node_id}" ] || return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		node_json=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null) || return 1
		profile_id="$(fss_node_json_simple_value "${node_json}" "_profile_id" 2>/dev/null)"
	else
		node_json=$(fss_node_legacy_to_v2_json "${node_id}" "${node_id}" "legacy-runtime" "" 2>/dev/null) || return 1
		node_json=$(fss_enrich_node_identity_json "${node_json}" "" "" "" "" 2>/dev/null) || return 1
		fss_unpack_node_meta "${node_json}" || return 1
		profile_id="${FSS_NODE_META_PROFILE_ID}"
	fi
	printf '%s' "${profile_id}"
}

fss_get_node_airport_identity_by_id() {
	local node_id="$1"
	local schema node_json airport=""

	[ -n "${node_id}" ] || return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		node_json=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null) || return 1
		airport="$(fss_node_json_simple_value "${node_json}" "_airport_identity" 2>/dev/null)"
	else
		node_json=$(fss_node_legacy_to_v2_json "${node_id}" "${node_id}" "legacy-runtime" "" 2>/dev/null) || return 1
		node_json=$(fss_enrich_node_identity_json "${node_json}" "" "" "" "" 2>/dev/null) || return 1
		fss_unpack_node_meta "${node_json}" || return 1
		airport="${FSS_NODE_META_AIRPORT_IDENTITY}"
	fi
	printf '%s' "${airport}"
}

fss_get_current_node_airport_identity() {
	local node_id
	node_id=$(fss_get_current_node_id 2>/dev/null) || return 1
	[ -n "${node_id}" ] || return 1
	fss_get_node_airport_identity_by_id "${node_id}"
}

fss_sync_reference_identity_shadows() {
	local saved_ids="${1:-}" ref id key identity
	[ "$(fss_detect_storage_schema)" = "2" ] || return 0
	for ref in current failover; do
		case "$ref" in
		current) id=$(fss_get_current_node_id) || continue; key=$FSS_CURRENT_NODE_IDENTITY_DBUS_KEY ;;
		failover) id=$(fss_get_failover_node_id) || continue; key=$FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY ;;
		esac
		case " $saved_ids " in
		*" $id "*)
			identity=$(fss_get_node_identity_by_id "$id") || return 1
			if [ -n "$identity" ] && [ "$identity" != "$(dbus get "$key")" ]; then
				dbus set "$key=$identity" || return 1
			fi ;;
		esac
	done
}

# Domestic (CN) local-node tagging stored externally in ss_basic_cn_nodes as
# comma-separated "<id>:<identity_primary>_<identity_secondary>" entries.
# Only local (non-subscribe) nodes are ever eligible; runtime matching always
# verifies identity (never trusting bare IDs alone).
fss_cn_nodes_raw() {
	dbus get ss_basic_cn_nodes 2>/dev/null | tr -d ' \t\r\n'
}

fss_cn_nodes_stream_local_jsons() {
	local cache_dir="${1:-}"
	local found_cache=0 f="" line="" key="" value=""
	if [ -n "${cache_dir}" ] && [ -d "${cache_dir}" ]; then
		for f in "${cache_dir}"/*.json; do
			[ -f "${f}" ] || continue
			found_cache=1
			cat "${f}" 2>/dev/null || true
			printf '\n'
		done
		[ "${found_cache}" = "1" ] && return 0
	fi
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	dbus list fss_node_ 2>/dev/null | while IFS= read -r line; do
		[ -n "${line}" ] || continue
		key=${line%%=*}
		value=${line#*=}
		case "${key}" in
		fss_node_[0-9]*)
			fss_b64_decode "${value}" 2>/dev/null || true
			printf '\n'
			;;
		esac
	done
}

# Resolve ss_basic_cn_nodes into ",id1,id2," (or empty when none match).
# Zero overhead when ss_basic_cn_nodes is empty.
fss_cn_nodes_resolve_ids_from_dir() {
	local cache_dir="${1:-}" raw="" jq_bin="" resolved=""
	raw="$(fss_cn_nodes_raw)"
	[ -n "${raw}" ] || return 0
	jq_bin="$(fss_pick_jq_bin 2>/dev/null || command -v jq 2>/dev/null || true)"
	[ -n "${jq_bin}" ] || return 0
	resolved="$(
		fss_cn_nodes_stream_local_jsons "${cache_dir}" | "${jq_bin}" -rs --arg raw "${raw}" '
			def is_non_empty_airport_key($v):
				(($v // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "") | ascii_downcase) as $s | ($s != "" and $s != "local" and $s != "sub"));
			def is_local_node:
				(((._source // "" | tostring | ascii_downcase) != "subscribe")
				and ((._profile_id // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
				and (is_non_empty_airport_key(._airport_identity) | not)
				and (is_non_empty_airport_key(._source_scope) | not)
				and ((._source_url_hash // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
				and ((.group // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == ""));
			def parse_entries:
				($raw | split(",") | map(select(length > 0)) | map(
					capture("^(?<id>[1-9][0-9]*):(?<p>[0-9a-fA-F]{4,32})_(?<s>[0-9a-fA-F]{4,32})$")? // empty
				));
			[ .[] | select(type == "object" and is_local_node and ((._id // "") | tostring | test("^[1-9][0-9]*$"))) ] as $locals
			| (reduce $locals[] as $n ({}; .[(($n._id // "") | tostring)] = $n)) as $by_id
			| (reduce $locals[] as $n ({};
				(($n._identity // "") | tostring) as $ident
				| if $ident != "" then .[$ident] = ((.[$ident] // []) + [(($n._id // "") | tostring)]) else . end
			)) as $by_ident
			| (reduce $locals[] as $n ({};
				(($n._identity_primary // "") | tostring) as $p
				| if $p != "" then .[$p] = ((.[$p] // []) + [(($n._id // "") | tostring)]) else . end
			)) as $by_pri
			| (reduce $locals[] as $n ({};
				(($n._identity_secondary // "") | tostring) as $s
				| if $s != "" then .[$s] = ((.[$s] // []) + [(($n._id // "") | tostring)]) else . end
			)) as $by_sec
			| [ parse_entries[] as $e |
				($e.p + "_" + $e.s) as $full
				| ($by_ident[$full] // []) as $ihits
				| if ($ihits | length) == 1 then $ihits[0]
				  elif (($ihits | length) > 1 and ($ihits | index($e.id) != null)) then $e.id
				  elif ($by_id[$e.id] != null and (((($by_id[$e.id]._identity_primary // "") | tostring) == $e.p) or ((($by_id[$e.id]._identity_secondary // "") | tostring) == $e.s))) then $e.id
				  elif (($by_pri[$e.p] // []) | length) == 1 then $by_pri[$e.p][0]
				  elif (($by_sec[$e.s] // []) | length) == 1 then $by_sec[$e.s][0]
				  else empty end
			  ] | unique | if length > 0 then "," + join(",") + "," else "" end
		' 2>/dev/null
	)"
	[ -n "${resolved}" ] && printf '%s' "${resolved}"
}

# Fast single-node check for hot-reload probe and failover picker.
# Short-circuits immediately when ss_basic_cn_nodes is empty.
fss_cn_node_is_marked() {
	local node_id="$1" raw="" jq_bin="" node_json=""
	[ -n "${node_id}" ] || return 1
	raw="$(fss_cn_nodes_raw)"
	[ -n "${raw}" ] || return 1
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 1
	node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null)" || return 1
	[ -n "${node_json}" ] || return 1
	jq_bin="$(fss_pick_jq_bin 2>/dev/null || command -v jq 2>/dev/null || true)"
	[ -n "${jq_bin}" ] || return 1
	printf '%s' "${node_json}" | "${jq_bin}" -e --arg id "${node_id}" --arg raw "${raw}" '
		def is_non_empty_airport_key($v):
			(($v // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "") | ascii_downcase) as $s | ($s != "" and $s != "local" and $s != "sub"));
		def is_local_node:
			(((._source // "" | tostring | ascii_downcase) != "subscribe")
			and ((._profile_id // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
			and (is_non_empty_airport_key(._airport_identity) | not)
			and (is_non_empty_airport_key(._source_scope) | not)
			and ((._source_url_hash // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
			and ((.group // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == ""));
		if is_local_node then
			((._identity // "") | tostring) as $ident
			| ((._identity_primary // "") | tostring) as $pri
			| ((._identity_secondary // "") | tostring) as $sec
			| ($raw | split(",") | map(select(length > 0)) | any(
				(capture("^(?<eid>[1-9][0-9]*):(?<ep>[0-9a-fA-F]{4,32})_(?<es>[0-9a-fA-F]{4,32})$")? // null) as $e
				| ($e != null) and (
					($ident != "" and $ident == ($e.ep + "_" + $e.es))
					or ($e.eid == $id and (($pri != "" and $pri == $e.ep) or ($sec != "" and $sec == $e.es)))
				)
			))
		else false end
	' >/dev/null 2>&1
}

# Keep ss_basic_cn_nodes identity shadows synced when a marked local node is
# edited (including simultaneous rename + parameter changes).
fss_cn_nodes_sync_identity_shadows() {
	local saved_ids="${1:-}" raw="" jq_bin="" updated="" item="" eid="" node_json="" new_ident=""
	raw="$(fss_cn_nodes_raw)"
	[ -n "${raw}" ] || return 0
	[ -n "${saved_ids}" ] || return 0
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	jq_bin="$(fss_pick_jq_bin 2>/dev/null || command -v jq 2>/dev/null || true)"
	[ -n "${jq_bin}" ] || return 0
	local old_ifs="${IFS}"
	IFS=','
	for item in ${raw}; do
		IFS="${old_ifs}"
		[ -n "${item}" ] || { IFS=','; continue; }
		eid="${item%%:*}"
		case " ${saved_ids} " in
		*" ${eid} "*)
			node_json="$(fss_v2_get_node_json_by_id "${eid}" 2>/dev/null || true)"
			if [ -n "${node_json}" ]; then
				new_ident="$(printf '%s' "${node_json}" | "${jq_bin}" -r '
					def is_non_empty_airport_key($v):
						(($v // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "") | ascii_downcase) as $s | ($s != "" and $s != "local" and $s != "sub"));
					if (((._source // "" | tostring | ascii_downcase) != "subscribe")
						and ((._profile_id // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
						and (is_non_empty_airport_key(._airport_identity) | not)
						and (is_non_empty_airport_key(._source_scope) | not)
						and ((._source_url_hash // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
						and ((.group // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == ""))
					then (._identity // "") else "" end
				' 2>/dev/null || true)"
				if [ -n "${new_ident}" ]; then
					item="${eid}:${new_ident}"
				else
					IFS=','
					continue
				fi
			fi
			;;
		esac
		updated="${updated:+${updated},}${item}"
		IFS=','
	done
	IFS="${old_ifs}"
	if [ "${updated}" != "${raw}" ]; then
		if [ -n "${updated}" ]; then
			dbus set ss_basic_cn_nodes="${updated}" >/dev/null 2>&1 || true
		else
			dbus remove ss_basic_cn_nodes >/dev/null 2>&1 || true
		fi
	fi
}

# Rebind cached id prefixes after compact-ids renumbers nodes (strict identity match).
fss_cn_nodes_rebind_after_compact() {
	local raw="" jq_bin="" rebound=""
	raw="$(fss_cn_nodes_raw)"
	[ -n "${raw}" ] || return 0
	[ "$(fss_detect_storage_schema 2>/dev/null)" = "2" ] || return 0
	jq_bin="$(fss_pick_jq_bin 2>/dev/null || command -v jq 2>/dev/null || true)"
	[ -n "${jq_bin}" ] || return 0
	rebound="$(
		fss_cn_nodes_stream_local_jsons "" | "${jq_bin}" -rs --arg raw "${raw}" '
			def is_non_empty_airport_key($v):
				(($v // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "") | ascii_downcase) as $s | ($s != "" and $s != "local" and $s != "sub"));
			def is_local_node:
				(((._source // "" | tostring | ascii_downcase) != "subscribe")
				and ((._profile_id // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
				and (is_non_empty_airport_key(._airport_identity) | not)
				and (is_non_empty_airport_key(._source_scope) | not)
				and ((._source_url_hash // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == "")
				and ((.group // "" | tostring | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == ""));
			def parse_entries:
				($raw | split(",") | map(select(length > 0)) | map(
					capture("^(?<id>[1-9][0-9]*):(?<p>[0-9a-fA-F]{4,32})_(?<s>[0-9a-fA-F]{4,32})$")? // empty
				));
			[ .[] | select(type == "object" and is_local_node and ((._id // "") | tostring | test("^[1-9][0-9]*$")) and ((._identity // "") | tostring | length > 0)) ] as $locals
			| (reduce $locals[] as $n ({}; ($n._identity | tostring) as $k | .[$k] = ((.[$k] // []) + [$n]))) as $by_ident
			| (reduce $locals[] as $n ({}; (($n._identity_primary // "") | tostring) as $k | if $k != "" then .[$k] = ((.[$k] // []) + [$n]) else . end)) as $by_pri
			| (reduce $locals[] as $n ({}; (($n._identity_secondary // "") | tostring) as $k | if $k != "" then .[$k] = ((.[$k] // []) + [$n]) else . end)) as $by_sec
			| [ parse_entries[] as $e |
				($e.p + "_" + $e.s) as $full
				| if (($by_ident[$full] // []) | length) == 1 then $by_ident[$full][0]
				  elif (($by_pri[$e.p] // []) | length) == 1 then $by_pri[$e.p][0]
				  elif (($by_sec[$e.s] // []) | length) == 1 then $by_sec[$e.s][0]
				  else empty end
				| ((._id | tostring) + ":" + (._identity | tostring))
			  ] | unique | join(",")
		' 2>/dev/null
	)"
	if [ "${rebound}" != "${raw}" ]; then
		if [ -n "${rebound}" ]; then
			dbus set ss_basic_cn_nodes="${rebound}" >/dev/null 2>&1 || true
		else
			dbus remove ss_basic_cn_nodes >/dev/null 2>&1 || true
		fi
	fi
}

fss_find_node_id_by_identity() {
	local identity="$1"
	local schema=""
	local node_tool=""
	local node_id=""
	local current_identity=""

	[ -n "${identity}" ] || return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ]; then
		node_tool="$(fss_pick_node_tool 2>/dev/null || true)"
		if [ -n "${node_tool}" ]; then
			node_id="$("${node_tool}" list --format jsonl 2>/dev/null | jq -r --arg identity "${identity}" 'select((.identity // "") == $identity) | .id // empty' 2>/dev/null | awk 'NF {id=$0; n++} END {if (n==1) print id}')"
			if [ -n "${node_id}" ]; then
				printf '%s' "${node_id}"
				return 0
			fi
			return 1
		fi
		node_id=$(
			dbus list fss_node_ 2>/dev/null | while IFS= read -r line
			do
				[ -n "${line}" ] || continue
				key=${line%%=*}
				value=${line#*=}
				case "${key}" in
				fss_node_[0-9]*)
					fss_b64_decode "${value}" 2>/dev/null || true
					printf '\n'
					;;
				esac
			done | jq -r --arg identity "${identity}" 'select((._identity // "") == $identity) | ._id // empty' 2>/dev/null | awk 'NF {id=$0; n++} END {if (n==1) print id}'
		)
		if [ -n "${node_id}" ];then
			printf '%s' "${node_id}"
			return 0
		fi
		return 1
	fi
	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		current_identity=$(fss_get_node_identity_by_id "${node_id}" 2>/dev/null) || continue
		[ -n "${current_identity}" ] || continue
		if [ "${current_identity}" = "${identity}" ];then
			printf '%s' "${node_id}"
			return 0
		fi
	done <<-EOF
$(fss_list_node_ids)
	EOF
	return 1
}

fss_get_next_node_id_in_order() {
	local current_id="$1"
	local first_id=""
	local hit="0"
	local node_id=""

	while IFS= read -r node_id
	do
		[ -z "${node_id}" ] && continue
		[ -z "${first_id}" ] && first_id="${node_id}"
		if [ "${hit}" = "1" ];then
			echo "${node_id}"
			return 0
		fi
		[ "${node_id}" = "${current_id}" ] && hit="1"
	done <<EOF
$(fss_list_node_ids)
EOF

	echo "${first_id}"
}

fss_get_node_field_plain() {
	local node_id="$1"
	local field="$2"
	local store_field=""
	local schema value="" node_json=""

	[ -z "${node_id}" ] && return 1
	[ -z "${field}" ] && return 1
	store_field=$(fss_resolve_node_field_name "${field}")

	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		node_json=$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null) || return 1
		if ! fss_is_b64_field "${store_field}"; then
			fss_node_json_simple_value "${node_json}" "${store_field}"
			return 0
		fi
		fss_unpack_node_field_meta "${node_json}" "${store_field}" || return 1
		value="${FSS_NODE_FIELD_VALUE}"
		[ -n "${value}" ] && value=$(fss_v2_field_plain_value "${node_json}" "${store_field}" "${value}" "${FSS_NODE_FIELD_B64_MODE}" "${FSS_NODE_FIELD_SOURCE}")
	else
		value=$(dbus get ssconf_basic_${store_field}_${node_id})
		if [ -n "${value}" ] && fss_is_b64_field "${store_field}"; then
			value=$(fss_b64_decode "${value}")
		fi
	fi

	printf '%s' "${value}"
}

fss_get_node_field_legacy() {
	local node_id="$1"
	local field="$2"
	local store_field=""
	local schema value=""

	[ -z "${node_id}" ] && return 1
	[ -z "${field}" ] && return 1
	store_field=$(fss_resolve_node_field_name "${field}")

	schema=$(fss_detect_storage_schema)
	if [ "${schema}" != "2" ];then
		value=$(dbus get ssconf_basic_${store_field}_${node_id})
		[ -z "${value}" ] && [ "${store_field}" != "${field}" ] && value=$(dbus get ssconf_basic_${field}_${node_id})
		printf '%s' "${value}"
		return 0
	fi

	value=$(fss_get_node_field_plain "${node_id}" "${field}")
	if [ -z "${value}" ];then
		return 0
	fi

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
}

fss_extract_tuic_server_host_port() {
	local tuic_server_raw="$1"
	local tuic_server=""
	local tuic_port=""

	case "${tuic_server_raw}" in
	\[*\]:*)
		tuic_server="${tuic_server_raw#\[}"
		tuic_server="${tuic_server%\]:*}"
		tuic_port="${tuic_server_raw##*\]:}"
		;;
	\[*\])
		tuic_server="${tuic_server_raw#\[}"
		tuic_server="${tuic_server%\]}"
		;;
	*:* )
		tuic_server="${tuic_server_raw%:*}"
		tuic_port="${tuic_server_raw##*:}"
		;;
	*)
		tuic_server="${tuic_server_raw}"
		;;
	esac

	printf '%s\n%s\n' "${tuic_server}" "${tuic_port}"
}

fss_extract_xray_like_server_field_from_json_text() {
	local json_text="$1"
	local field="$2"

	printf '%s' "${json_text}" | jq -r --arg field "${field}" '
		def text($v):
			if $v == null then ""
			elif ($v | type) == "string" then $v
			else ($v | tostring)
			end;
		def split_host_port($raw):
			($raw // "") as $s
			| if $s == "" then ["", ""]
			  elif ($s | startswith("[")) then
				[
					(try ($s | capture("^\\[(?<host>[^\\]]+)\\](?::.*)?$").host) catch ""),
					(try ($s | capture("^\\[[^\\]]+\\]:(?<port>.*)$").port) catch "")
				]
			  elif ($s | contains(":")) then
				[
					($s | sub(":.*$"; "")),
					(try ($s | capture(":(?<port>[^:]*)$").port) catch "")
				]
			  else [$s, ""]
			  end;
		def url_host_port($raw):
			($raw // "") as $s
			| if ($s | test("^https?://"; "i")) then
				($s | sub("^https?://"; ""; "i") | sub("[/?#].*$"; "") | sub("^.*@"; "")) as $auth
				| split_host_port($auth)
			  else ["", ""]
			  end;
		def is_loopback($h):
			($h == "" or $h == "127.0.0.1" or $h == "::1" or $h == "localhost");
		def xdrive_primary_host_port($ob):
			($ob.streamSettings.xdriveSettings // {}) as $xd
			| [
				$xd.s3.endpoint,
				$xd.template.put.url,
				$xd.template.get.url,
				$xd.template.delete.url,
				$xd.template.list.url,
				$xd.template.auth.tokenUrl
			  ]
			| map(select(type == "string" and length > 0) | url_host_port(.))
			| map(select(.[0] != "" and ((.[0] | contains("{")) | not)))
			| (.[0] // ["", ""]);
		(.outbound // (.outbounds[0] // {})) as $ob
		| ($ob.protocol // "") as $protocol
		| (if ($protocol == "vmess" or $protocol == "vless") then
			[text($ob.settings.address // $ob.settings.vnext[0].address), text($ob.settings.port // $ob.settings.vnext[0].port)] as $hp
			| if is_loopback($hp[0]) and (($ob.streamSettings.network // "") == "xdrive" or (($ob.streamSettings.xdriveSettings | type) == "object")) then
				xdrive_primary_host_port($ob) as $xdhp
				| if $xdhp[0] != "" then [$xdhp[0], (if $xdhp[1] != "" then $xdhp[1] else $hp[1] end)] else $hp end
			  else $hp
			  end
		   elif ($protocol == "socks" or $protocol == "shadowsocks" or $protocol == "trojan" or $protocol == "http") then
			[text($ob.settings.address // $ob.settings.servers[0].address), text($ob.settings.port // $ob.settings.servers[0].port)]
		   elif ($protocol == "hysteria") then
			[text($ob.settings.address), text($ob.settings.port)]
		   elif ($protocol == "wireguard") then
			split_host_port(text($ob.settings.peers[0].endpoint))
		   else
			["", ""]
		   end) as $res
		| if $field == "host" then $res[0] else $res[1] end
	' 2>/dev/null
}

fss_is_domain_name() {
	[ -n "$1" ] || return 1
	printf '%s' "$1" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$|:' && return 1
	printf '%s\n' "$1" | awk 'BEGIN {regex = "^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$"} $0 ~ regex { print }'
}

fss_node_json_server_host_port() {
	local node_json="$1"
	[ -n "${node_json}" ] || return 1
	printf '%s' "${node_json}" | jq -r '
		def text($v):
			if $v == null then
				""
			elif ($v | type) == "string" then
				$v
			else
				($v | tostring)
			end;
		def parse_embedded_json($raw):
			if (($raw | type) != "string") or $raw == "" then
				{}
			else
				(try ($raw | fromjson) catch {})
			end;
		def split_host_port($raw):
			($raw // "") as $s
			| if $s == "" then ["", ""]
			  elif ($s | startswith("[")) then
				[
					(try ($s | capture("^\\[(?<host>[^\\]]+)\\](?::.*)?$").host) catch ""),
					(try ($s | capture("^\\[[^\\]]+\\]:(?<port>.*)$").port) catch "")
				]
			  elif ($s | contains(":")) then
				[
					($s | sub(":.*$"; "")),
					(try ($s | capture(":(?<port>[^:]*)$").port) catch "")
				]
			  else [$s, ""]
			  end;
		def url_host_port($raw):
			($raw // "") as $s
			| if ($s | test("^https?://"; "i")) then
				($s | sub("^https?://"; ""; "i") | sub("[/?#].*$"; "") | sub("^.*@"; "")) as $auth
				| split_host_port($auth)
			  else ["", ""]
			  end;
		def is_loopback($h):
			($h == "" or $h == "127.0.0.1" or $h == "::1" or $h == "localhost");
		def xdrive_primary_host_port($ob):
			($ob.streamSettings.xdriveSettings // {}) as $xd
			| [
				$xd.s3.endpoint,
				$xd.template.put.url,
				$xd.template.get.url,
				$xd.template.delete.url,
				$xd.template.list.url,
				$xd.template.auth.tokenUrl
			  ]
			| map(select(type == "string" and length > 0) | url_host_port(.))
			| map(select(.[0] != "" and ((.[0] | contains("{")) | not)))
			| (.[0] // ["", ""]);
		def xray_like_host_port($cfg):
			($cfg.outbound // ($cfg.outbounds[0] // {})) as $ob
			| ($ob.protocol // "") as $protocol
			| if ($protocol == "vmess" or $protocol == "vless") then
				[
					text($ob.settings.address // $ob.settings.vnext[0].address),
					text($ob.settings.port // $ob.settings.vnext[0].port)
				] as $hp
				| if is_loopback($hp[0]) and (($ob.streamSettings.network // "") == "xdrive" or (($ob.streamSettings.xdriveSettings | type) == "object")) then
					xdrive_primary_host_port($ob) as $xdhp
					| if $xdhp[0] != "" then [$xdhp[0], (if $xdhp[1] != "" then $xdhp[1] else $hp[1] end)] else $hp end
				  else
					$hp
				  end
			elif ($protocol == "socks" or $protocol == "shadowsocks" or $protocol == "trojan" or $protocol == "http") then
				[
					text($ob.settings.address // $ob.settings.servers[0].address),
					text($ob.settings.port // $ob.settings.servers[0].port)
				]
			elif ($protocol == "hysteria") then
				[
					text($ob.settings.address),
					text($ob.settings.port)
				]
			elif ($protocol == "wireguard") then
				split_host_port(text($ob.settings.peers[0].endpoint))
			else
				["", ""]
			end;
		def split_tuic_server($raw):
			if $raw == "" then
				["", ""]
			elif ($raw | startswith("[")) then
				[
					(try ($raw | capture("^\\[(?<host>[^\\]]+)\\](?::.*)?$").host) catch ""),
					(try ($raw | capture("^\\[[^\\]]+\\]:(?<port>.*)$").port) catch "")
				]
			elif ($raw | contains(":")) then
				[
					($raw | sub(":.*$"; "")),
					($raw | capture(":(?<port>[^:]*)$").port)
				]
			else
				[$raw, ""]
			end;
		(.type // "") as $type
		| if ($type == "0" or $type == "1" or $type == "5") then
			[
				text(.server),
				text(.port)
			]
		elif $type == "3" then
			if text(.v2ray_use_json) == "1" then
				xray_like_host_port(parse_embedded_json(.v2ray_json))
			else
				[
					text(.server),
					text(.port)
				]
			end
		elif $type == "4" then
			if text(.xray_use_json) == "1" then
				xray_like_host_port(parse_embedded_json(.xray_json))
			else
				[
					text(.server),
					text(.port)
				]
			end
		elif $type == "6" then
			[
				text(.naive_server),
				text(.naive_port)
			]
		elif $type == "7" then
			parse_embedded_json(.tuic_json) as $cfg
			| split_tuic_server(text($cfg.server // $cfg.relay.server))
			| ($cfg.ip // $cfg.relay.ip // "") as $ip
			| if $ip != "" then .[0] = $ip else . end
		elif $type == "8" then
			[
				text(.hy2_server),
				text(.hy2_port)
			]
		elif $type == "9" then
			[
				text(.anytls_server),
				text(.anytls_port)
			]
		elif $type == "10" then
			[
				"",
				""
			]
		elif $type == "11" then
			[
				text(.mieru_server),
				text(.mieru_port)
			]
		else
			[
				text(.server),
				text(.port)
			]
		end
		| .[]
	' 2>/dev/null
}

fss_get_node_server_host_port() {
	local node_id="$1"
	local node_type="" host="" port="" json_text="" relay_server="" node_json="" schema=""

	[ -n "${node_id}" ] || return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null)" || return 1
		local relay_id="" relay_identity="" resolved_relay="" _meta=""
		_meta="$(printf '%s' "${node_json}" | jq -r '[(.type // "" | tostring), (.chain_relay_id // "" | tostring), (.chain_relay_identity // "" | tostring)] | join("|")' 2>/dev/null || true)"
		IFS='|' read -r node_type relay_id relay_identity <<-EOF
		${_meta}
		EOF
		if [ "${node_type}" = "10" ]; then
			resolved_relay="$(fss_chain_resolve_target_id "${relay_id}" "${relay_identity}" 2>/dev/null || true)"
			[ -n "${resolved_relay}" ] && [ "${resolved_relay}" != "${node_id}" ] && {
				node_json="$(fss_v2_get_node_json_by_id "${resolved_relay}" 2>/dev/null)" || return 1
				fss_node_json_server_host_port "${node_json}"
				return 0
			}
			printf '\n\n'
			return 0
		fi
		fss_node_json_server_host_port "${node_json}"
		return 0
	fi
	node_type="$(fss_get_node_field_plain "${node_id}" "type")"

	case "${node_type}" in
	0|1|5)
		host="$(fss_get_node_field_plain "${node_id}" "server")"
		port="$(fss_get_node_field_plain "${node_id}" "port")"
		;;
	3)
		if [ "$(fss_get_node_field_plain "${node_id}" "v2ray_use_json")" = "1" ]; then
			json_text="$(fss_get_node_field_plain "${node_id}" "v2ray_json")"
			host="$(fss_extract_xray_like_server_field_from_json_text "${json_text}" host)"
			port="$(fss_extract_xray_like_server_field_from_json_text "${json_text}" port)"
		else
			host="$(fss_get_node_field_plain "${node_id}" "server")"
			port="$(fss_get_node_field_plain "${node_id}" "port")"
		fi
		;;
	4)
		if [ "$(fss_get_node_field_plain "${node_id}" "xray_use_json")" = "1" ]; then
			json_text="$(fss_get_node_field_plain "${node_id}" "xray_json")"
			host="$(fss_extract_xray_like_server_field_from_json_text "${json_text}" host)"
			port="$(fss_extract_xray_like_server_field_from_json_text "${json_text}" port)"
		else
			host="$(fss_get_node_field_plain "${node_id}" "server")"
			port="$(fss_get_node_field_plain "${node_id}" "port")"
		fi
		;;
	6)
		host="$(fss_get_node_field_plain "${node_id}" "naive_server")"
		port="$(fss_get_node_field_plain "${node_id}" "naive_port")"
		;;
	7)
		json_text="$(fss_get_node_field_plain "${node_id}" "tuic_json")"
		local _tuic_meta="" pinned_ip=""
		_tuic_meta="$(printf '%s' "${json_text}" | jq -r '[(.server // .relay.server // "" | tostring), (.ip // .relay.ip // "" | tostring)] | join("|")' 2>/dev/null || true)"
		IFS='|' read -r relay_server pinned_ip <<-EOF
		${_tuic_meta}
		EOF
		{
			read -r host
			read -r port
		} <<-EOF
		$(fss_extract_tuic_server_host_port "${relay_server}")
		EOF
		[ -z "${pinned_ip}" ] || host="${pinned_ip}"
		;;
	8)
		host="$(fss_get_node_field_plain "${node_id}" "hy2_server")"
		port="$(fss_get_node_field_plain "${node_id}" "hy2_port")"
		;;
	9)
		host="$(fss_get_node_field_plain "${node_id}" "anytls_server")"
		port="$(fss_get_node_field_plain "${node_id}" "anytls_port")"
		;;
	11)
		host="$(fss_get_node_field_plain "${node_id}" "mieru_server")"
		port="$(fss_get_node_field_plain "${node_id}" "mieru_port")"
		;;
	*)
		host="$(fss_get_node_field_plain "${node_id}" "server")"
		port="$(fss_get_node_field_plain "${node_id}" "port")"
		;;
	esac

	printf '%s\n%s\n' "${host}" "${port}"
}

fss_list_node_airport_domains() {
	local node_id=""
	local airport_identity=""
	local host=""
	local port=""

	while IFS= read -r node_id
	do
		[ -n "${node_id}" ] || continue
		airport_identity="$(fss_get_node_airport_identity_by_id "${node_id}" 2>/dev/null)"
		[ -n "${airport_identity}" ] || airport_identity="local"
		{
			read -r host
			read -r port
		} <<-EOF
		$(fss_get_node_server_host_port "${node_id}" 2>/dev/null)
		EOF
		[ -n "${host}" ] && [ -n "$(fss_is_domain_name "${host}")" ] && printf '%s\t%s\n' "${airport_identity}" "${host}"
		local extra_raw="" dl_host=""
		extra_raw="$(fss_get_node_field "${node_id}" "xray_xhttp_extra" 2>/dev/null)" || extra_raw=""
		if [ -n "${extra_raw}" ]; then
			dl_host="$(printf '%s' "${extra_raw}" | jq -r '.downloadSettings.address // empty' 2>/dev/null || true)"
			[ -n "${dl_host}" ] && [ -n "$(fss_is_domain_name "${dl_host}")" ] && printf '%s\t%s\n' "${airport_identity}" "${dl_host}"
		fi
	done <<-EOF
	$(fss_list_node_ids)
	EOF
}

fss_refresh_node_direct_cache() {
	local cache_file="${FSS_NODE_DIRECT_CACHE_FILE}"
	local airport_cache_file="${FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE}"
	local cache_dir="${cache_file%/*}"
	local tmp_file="${cache_file}.tmp.$$"
	local airport_tmp="${airport_cache_file}.tmp.$$"
	local catalog_ts="0"
	local node_tool=""

	fss_sync_airport_special_dbus >/dev/null 2>&1 || true
	if [ "$(fss_detect_storage_schema)" = "2" ] && fss_node_direct_cache_is_fresh; then
		return 0
	fi
	mkdir -p "${cache_dir}" || return 1
	rm -f "${tmp_file}" "${airport_tmp}"
	node_tool="$(fss_pick_node_tool 2>/dev/null)" || node_tool=""
	if [ -n "${node_tool}" ] && fss_node_tool_supports_command "${node_tool}" "airport-domains"; then
		if "${node_tool}" warm-cache --direct-domains >/dev/null 2>&1 && "${node_tool}" airport-domains --format text > "${airport_tmp}" 2>/dev/null; then
			sort -u "${airport_tmp}" -o "${airport_tmp}" 2>/dev/null || true
			if [ -s "${airport_tmp}" ];then
				mv -f "${airport_tmp}" "${airport_cache_file}"
			else
				rm -f "${airport_tmp}" "${airport_cache_file}"
			fi
			catalog_ts=$(fss_get_node_catalog_ts)
			[ "${catalog_ts}" != "0" ] || catalog_ts=$(fss_touch_node_catalog_ts)
			if [ -s "${FSS_NODE_DIRECT_CACHE_FILE}" ] && [ -s "${airport_cache_file}" ];then
				fss_write_node_direct_cache_meta "${catalog_ts}" "0"
				return 0
			fi
			if [ ! -s "${FSS_NODE_DIRECT_CACHE_FILE}" ] && [ ! -s "${airport_cache_file}" ];then
				rm -f "${cache_file}" "${airport_cache_file}"
				fss_write_node_direct_cache_meta "${catalog_ts}" "1"
				return 0
			fi
		fi
	fi
	fss_list_node_airport_domains | sort -u > "${airport_tmp}"
	awk -F '\t' 'NF >= 2 && $2 != "" {print $2}' "${airport_tmp}" | sort -u > "${tmp_file}"
	catalog_ts=$(fss_get_node_catalog_ts)
	[ "${catalog_ts}" != "0" ] || catalog_ts=$(fss_touch_node_catalog_ts)
	if [ -s "${tmp_file}" ] && [ -s "${airport_tmp}" ]; then
		mv -f "${tmp_file}" "${cache_file}"
		mv -f "${airport_tmp}" "${airport_cache_file}"
		fss_write_node_direct_cache_meta "${catalog_ts}" "0"
	else
		rm -f "${tmp_file}" "${airport_tmp}" "${cache_file}" "${airport_cache_file}"
		fss_write_node_direct_cache_meta "${catalog_ts}" "1"
	fi
}

fss_refresh_node_json_cache() {
	local cache_dir="${FSS_NODE_JSON_CACHE_DIR}"
	local tmp_dir="${cache_dir}.tmp.$$"
	local old_dir="${cache_dir}.old.$$"
	local config_ts="0"
	local jq_bin=""
	local json_files=""

	if [ "$(fss_detect_storage_schema)" = "2" ] && fss_node_json_cache_is_fresh; then
		return 0
	fi
	mkdir -p "${cache_dir%/*}" || return 1
	rm -rf "${tmp_dir}" "${old_dir}"
	mkdir -p "${tmp_dir}" || return 1
	fss_dump_v2_node_json_dir "${tmp_dir}" || {
		rm -rf "${tmp_dir}"
		return 1
	}
	ls "${tmp_dir}"/*.json >/dev/null 2>&1 || {
		rm -rf "${tmp_dir}"
		return 1
	}
	jq_bin=$(fss_pick_jq_bin)
	json_files=$(ls "${tmp_dir}"/*.json 2>/dev/null)
	if [ -n "${jq_bin}" ] && [ -n "${json_files}" ]; then
		# 节点索引只在缓存重建时生成，批量测速热路径直接复用，避免每次再扫整批 JSON。
		# shellcheck disable=SC2086
		"${jq_bin}" -r "${FSS_XRAY_RETIRED_JQ}"'
			[
				(input_filename | split("/")[-1] | rtrimstr(".json")),
				(
					((.type // "") | tostring) as $type
					| if ($type | length) == 1 then "0" + $type else $type end
				),
				((.ss_obfs // "") | tostring),
				((.method // "") | tostring)
			] + (if retired_transport then ["retired"] else [] end) | join("|")
		' ${json_files} 2>/dev/null > "${tmp_dir}/nodes_index.txt" || rm -f "${tmp_dir}/nodes_index.txt"
		[ -s "${tmp_dir}/nodes_index.txt" ] && sort -t "|" -nk1 "${tmp_dir}/nodes_index.txt" -o "${tmp_dir}/nodes_index.txt" 2>/dev/null
	fi
	config_ts=$(fss_get_node_config_ts)
	[ "${config_ts}" != "0" ] || config_ts=$(fss_touch_node_config_ts)
	[ -d "${cache_dir}" ] && mv -f "${cache_dir}" "${old_dir}" >/dev/null 2>&1
	mv -f "${tmp_dir}" "${cache_dir}" || {
		rm -rf "${tmp_dir}"
		[ -d "${old_dir}" ] && mv -f "${old_dir}" "${cache_dir}" >/dev/null 2>&1
		return 1
	}
	rm -rf "${old_dir}"
	fss_write_node_json_cache_meta "${config_ts}"
}

fss_sync_node_direct_runtime() {
	local runtime_file="${FSS_NODE_DIRECT_RUNTIME_FILE}"
	local tmp_file="${runtime_file}.tmp.$$"

	rm -f "${tmp_file}"
	if [ -s "${FSS_NODE_DIRECT_CACHE_FILE}" ]; then
		if [ -s "${runtime_file}" ] && cmp -s "${FSS_NODE_DIRECT_CACHE_FILE}" "${runtime_file}" >/dev/null 2>&1; then
			return 0
		fi
		cat "${FSS_NODE_DIRECT_CACHE_FILE}" > "${tmp_file}" || {
			rm -f "${tmp_file}"
			return 1
		}
		mv -f "${tmp_file}" "${runtime_file}"
	else
		rm -f "${tmp_file}" "${runtime_file}"
	fi
}

fss_node_direct_cache_differs_from_runtime() {
	local cache_exists="0"
	local runtime_exists="0"
	local airport_exists="0"
	local tmp_cache="" tmp_runtime="" rc=0

	[ -n "${FSS_NODE_DIRECT_RETRY_FILE:-}" ] && [ -f "${FSS_NODE_DIRECT_RETRY_FILE}" ] && return 0

	[ -s "${FSS_NODE_DIRECT_CACHE_FILE}" ] && cache_exists="1"
	[ -s "${FSS_NODE_DIRECT_RUNTIME_FILE}" ] && runtime_exists="1"
	[ -s "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}" ] && airport_exists="1"

	if [ "${cache_exists}" = "0" ] && [ "${runtime_exists}" = "0" ] && [ "${airport_exists}" = "0" ]; then
		return 1
	fi

	if [ "${cache_exists}" = "0" ]; then
		return 0
	fi

	if [ "${airport_exists}" = "1" ]; then
		# When airport-specific DNS split is active, runtime domains are split across
		# FSS_NODE_DIRECT_RUNTIME_FILE (non-airport) and FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE.
		tmp_cache="/tmp/.fss_nd_cache.$$"
		tmp_runtime="/tmp/.fss_nd_run.$$"
		sort -u "${FSS_NODE_DIRECT_CACHE_FILE}" > "${tmp_cache}" 2>/dev/null
		{
			[ "${runtime_exists}" = "1" ] && cat "${FSS_NODE_DIRECT_RUNTIME_FILE}"
			cat "${FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE}"
		} | sort -u > "${tmp_runtime}" 2>/dev/null
		cmp -s "${tmp_cache}" "${tmp_runtime}" >/dev/null 2>&1
		rc=$?
		rm -f "${tmp_cache}" "${tmp_runtime}" >/dev/null 2>&1
		[ "${rc}" != "0" ]
		return $?
	fi

	if [ "${runtime_exists}" = "0" ]; then
		return 0
	fi

	cmp -s "${FSS_NODE_DIRECT_CACHE_FILE}" "${FSS_NODE_DIRECT_RUNTIME_FILE}" >/dev/null 2>&1
	[ "$?" != "0" ]
}

fss_export_current_node_env_with_node_tool() {
	local node_id="$1"
	shift
	local node_tool=""
	local fields_csv="$*"
	local tmp_file=""

	node_tool="$(fss_pick_node_tool 2>/dev/null)" || return 1
	[ -n "${fields_csv}" ] || return 1
	tmp_file="/tmp/fss_node_env.${node_id}.$$.$RANDOM"
	"${node_tool}" current-env --ids "${node_id}" --fields "${fields_csv}" > "${tmp_file}" 2>/dev/null || {
		rm -f "${tmp_file}"
		return 1
	}
	[ -s "${tmp_file}" ] || {
		rm -f "${tmp_file}"
		return 1
	}
	. "${tmp_file}" || {
		rm -f "${tmp_file}"
		return 1
	}
	rm -f "${tmp_file}"
	return 0
}

fss_export_current_node_env() {
	local node_id="$1"
	shift
	local field value schema node_json meta_file encoded_value

	[ -z "${node_id}" ] && node_id=$(fss_get_current_node_id)
	[ -z "${node_id}" ] && return 1

	export FSS_NODE_CURRENT_ID="${node_id}"
	export ssconf_basic_node="${node_id}"

	schema=$(fss_detect_storage_schema)
	if [ "${schema}" = "2" ];then
		fss_export_current_node_env_with_node_tool "${node_id}" "$@" && return 0
		node_json=$(fss_v2_get_node_json_by_id "${node_id}") || return 1
		meta_file="/tmp/fss_export_env.${node_id}.$$.$RANDOM"
		: > "${meta_file}" || return 1
		for field in "$@"
		do
			[ -z "${field}" ] && continue
			printf '%s\t%s\n' "${field}" "$(fss_resolve_node_field_name "${field}")" >> "${meta_file}"
		done

		while IFS='	' read -r field encoded_value
		do
			[ -n "${field}" ] || continue
			[ -n "${encoded_value}" ] || continue
			value=$(fss_b64_decode "${encoded_value}")
			[ -n "${value}" ] && export ss_basic_${field}="${value}"
		done <<EOF
$(printf '%s' "${node_json}" | jq -r --rawfile meta "${meta_file}" '
	def is_bool($f):
		$f == "v2ray_use_json"
		or $f == "v2ray_mux_enable"
		or $f == "v2ray_network_security_ai"
		or $f == "v2ray_network_security_alpn_h3"
		or $f == "v2ray_network_security_alpn_h2"
		or $f == "v2ray_network_security_alpn_http"
		or $f == "xray_use_json"
		or $f == "xray_network_security_ai"
		or $f == "xray_network_security_alpn_h3"
		or $f == "xray_network_security_alpn_h2"
		or $f == "xray_network_security_alpn_http"
		or $f == "xray_show"
		or $f == "trojan_ai"
		or $f == "trojan_alpn_h3"
		or $f == "trojan_alpn_h2"
		or $f == "trojan_alpn_http"
		or $f == "trojan_tfo"
		or $f == "hy2_ai"
		or $f == "hy2_tfo"
		or $f == "anytls_ai";
	def is_b64($f):
		$f == "password"
		or $f == "naive_pass"
		or $f == "v2ray_json"
		or $f == "xray_json"
		or $f == "tuic_json";
	def need_compact_json($f):
		$f == "v2ray_json"
		or $f == "xray_json"
		or $f == "tuic_json";
	def compact_json_string:
		try (fromjson | tojson) catch .;
	def to_plain_value($root; $field; $value):
		if is_b64($field) then
			if (($root._b64_mode // "") == "raw") or (($root._source // "") != "subscribe") then
				$value
			else
				(try ($value | @base64d) catch $value)
			end
		else
			$value
		end;
	. as $root
	| ($meta | split("\n") | map(select(length > 0) | split("\t")))[] as $item
	| ($item[0]) as $field
	| ($item[1]) as $store_field
	| ($root[$store_field] // empty | if type == "string" then . else tostring end) as $raw_value
	| select($raw_value != "")
	| (to_plain_value($root; $store_field; $raw_value)) as $plain_value
	| (
		if is_b64($store_field) and $store_field != "password" and $store_field != "naive_pass" then
			(if need_compact_json($store_field) then ($plain_value | compact_json_string) else $plain_value end) | @base64
		else
			$plain_value
		end
	  ) as $legacy_value
	| "\($field)\t\($legacy_value | @base64)"
')
EOF
		rm -f "${meta_file}"
		return 0
	fi

	for field in "$@"
	do
		[ -z "${field}" ] && continue
		value=$(fss_get_node_field_legacy "${node_id}" "${field}")
		[ -z "${value}" ] && continue
		export ss_basic_${field}="${value}"
	done
}

fss_set_current_node_id() {
	local node_id="$1"
	if [ "$(fss_detect_storage_schema)" = "2" ];then
		if [ -n "${node_id}" ]; then
			fss_set_schema2_reference_node_id "fss_node_current" "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}" "${node_id}"
			dbus set ssconf_basic_node="${node_id}"
		else
			fss_set_schema2_reference_node_id "fss_node_current" "${FSS_CURRENT_NODE_IDENTITY_DBUS_KEY}" ""
			dbus remove ssconf_basic_node
		fi
	else
		[ -n "${node_id}" ] && dbus set ssconf_basic_node="${node_id}" || dbus remove ssconf_basic_node
	fi
}

fss_set_failover_node_id() {
	local node_id="$1"
	if [ "$(fss_detect_storage_schema)" = "2" ];then
		fss_set_schema2_reference_node_id "fss_node_failover_backup" "${FSS_FAILOVER_NODE_IDENTITY_DBUS_KEY}" "${node_id}"
		[ -n "${node_id}" ] && dbus set ss_failover_s4_3="${node_id}" || dbus remove ss_failover_s4_3
	else
		[ -n "${node_id}" ] && dbus set ss_failover_s4_3="${node_id}" || dbus remove ss_failover_s4_3
	fi
}

fss_set_node_field_plain() {
	local node_id="$1"
	local field="$2"
	local value="$3"
	local schema node_json updated_json current_value updated_at is_runtime="0"

	[ -z "${node_id}" ] && return 1
	[ -z "${field}" ] && return 1

	schema=$(fss_detect_storage_schema)
	if [ "${schema}" != "2" ];then
		dbus set ssconf_basic_${field}_${node_id}="${value}"
		return 0
	fi

	node_json=$(fss_v2_get_node_json_by_id "${node_id}") || return 1
	if fss_is_bool_field "${field}"; then
		[ "${value}" = "1" ] && value="1" || value="0"
	fi
	current_value=$(fss_get_node_field_plain "${node_id}" "${field}" 2>/dev/null)
	[ "${current_value}" = "${value}" ] && return 0
	fss_is_runtime_field "${field}" && is_runtime="1"
	updated_at=$(fss_now_ts_ms)
	if [ "${is_runtime}" = "1" ]; then
		updated_json=$(printf '%s' "${node_json}" | jq -c --arg k "${field}" --arg v "${value}" '
			if $v == "" then
				del(.[$k])
			else
				.[$k] = $v
			end
		') || return 1
	else
		updated_json=$(printf '%s' "${node_json}" | jq -c --arg k "${field}" --arg v "${value}" --argjson updated_at "${updated_at}" '
			if $v == "" then
				del(.[$k])
			else
				.[$k] = $v
			end
			| ._rev = (((._rev // 0) | tonumber? // 0) + 1)
			| ._updated_at = $updated_at
		') || return 1
	fi
	dbus set fss_node_${node_id}="$(fss_b64_encode "${updated_json}")"
	if [ "${is_runtime}" != "1" ]; then
		fss_clear_webtest_cache_node "${node_id}"
		fss_prune_webtest_runtime_nodes "${node_id}"
		fss_touch_node_config_ts >/dev/null 2>&1
	fi
	if fss_node_field_affects_direct_domains "${field}"; then
		fss_touch_node_catalog_ts >/dev/null 2>&1
	fi
}

fss_clear_node_runtime_fields() {
	local node_id="$1"
	local schema node_json updated_json

	[ -z "${node_id}" ] && return 1
	schema=$(fss_detect_storage_schema)
	if [ "${schema}" != "2" ];then
		dbus remove ssconf_basic_server_ip_${node_id}
		dbus remove ssconf_basic_latency_${node_id}
		dbus remove ssconf_basic_ping_${node_id}
		return 0
	fi

	node_json=$(fss_v2_get_node_json_by_id "${node_id}") || return 1
	updated_json=$(printf '%s' "${node_json}" | jq -c '
		del(.server_ip, .latency, .ping)
	') || return 1
	dbus set fss_node_${node_id}="$(fss_b64_encode "${updated_json}")"
}

fss_clear_all_runtime_fields() {
	local node_id

	if [ "$(fss_detect_storage_schema)" = "2" ];then
		for node_id in $(fss_list_node_ids)
		do
			[ -z "${node_id}" ] && continue
			fss_clear_node_runtime_fields "${node_id}" >/dev/null 2>&1
		done
	else
		dbus list ssconf_basic_server_ip_ | sort -n -t "_" -k 4 | cut -d "=" -f 1 | while IFS= read -r key
		do
			[ -z "${key}" ] && continue
			dbus remove "${key}"
		done
		dbus list ssconf_basic_latency_ | sort -n -t "_" -k 4 | cut -d "=" -f 1 | while IFS= read -r key
		do
			[ -z "${key}" ] && continue
			dbus remove "${key}"
		done
		dbus list ssconf_basic_ping_ | sort -n -t "_" -k 4 | cut -d "=" -f 1 | while IFS= read -r key
		do
			[ -z "${key}" ] && continue
			dbus remove "${key}"
		done
	fi
}

fss_set_current_node_field_plain() {
	local field="$1"
	local value="$2"
	local node_id

	node_id=$(fss_get_current_node_id)
	[ -z "${node_id}" ] && return 1
	fss_set_node_field_plain "${node_id}" "${field}" "${value}"
}

# Normalize optional AnyTLS integer settings before they enter a command line.
fss_anytls_uint(){
	local value="$1" min="$2" max="$3"
	[ -n "$value" ] || return 0
	[ "$4" != "seconds" ] || value="${value%s}"
	case "$value" in ''|*[!0-9]*) return 1 ;; esac
	while [ "${value#0}" != "$value" ] && [ "$value" != 0 ]; do value="${value#0}"; done
	[ "${#value}" -le 5 ] && [ "$value" -ge "$min" ] && [ "$value" -le "$max" ] || return 1
	printf '%s' "$value"
}

fss_anytls_flags(){
	local result="" flag min max kind value
	case "$1" in 1) result=" --no-reuse" ;; 0|'') ;; *) return 1 ;; esac
	shift
	for flag in dial-timeout idle-session-check-interval idle-session-timeout min-idle-session; do
		kind=seconds
		case "$flag" in
		dial-timeout) min=1; max=3600 ;;
		min-idle-session) min=0; max=32; kind=count ;;
		*) min=6; max=86400 ;;
		esac
		value=$(fss_anytls_uint "$1" "$min" "$max" "$kind") || return 1
		[ -z "$value" ] || result="$result --$flag $value"
		shift
	done
	printf '%s' "$result"
}

fss_chain_normalize_host() {
	local h="$1"
	h="$(printf '%s' "${h}" | tr 'A-Z' 'a-z' | tr -d ' \t\r\n')"
	h="${h#\[}"
	h="${h%\]}"
	h="${h%.}"
	printf '%s' "${h}"
}

fss_chain_is_ip_literal() {
	local h="$1"
	[ -n "${h}" ] || return 1
	printf '%s' "${h}" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' && return 0
	printf '%s' "${h}" | grep -Eq '^[0-9a-fA-F:]+$' && printf '%s' "${h}" | grep -q ':' && return 0
	return 1
}

fss_chain_resolve_host_ips() {
	local raw="$1"
	local host="" out=""
	host="$(fss_chain_normalize_host "${raw}")"
	[ -n "${host}" ] || return 0
	if fss_chain_is_ip_literal "${host}"; then
		printf '%s\n' "${host}"
		return 0
	fi
	out="$(/koolshare/bin/timeout-zig -k 1 3 nslookup "${host}" 2>/dev/null || true)"
	printf '%s\n' "${out}" | awk '
		/^Name:/ { in_ans=1; next }
		in_ans && /^Address/ {
			for (i=2; i<=NF; i++) {
				tok=$i
				gsub(/[\[\]]/, "", tok)
				if (tok ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || (tok ~ /^[0-9a-fA-F:]+$/ && index(tok, ":") > 0)) {
					print tolower(tok)
					break
				}
			}
		}
	' | sort -u
}

fss_chain_resolve_target_id() {
	local target_id="$1"
	local target_identity="$2"
	local node_json="" cur_identity="" found_id=""

	if [ -n "${target_id}" ]; then
		node_json="$(fss_v2_get_node_json_by_id "${target_id}" 2>/dev/null || true)"
		if [ -n "${node_json}" ]; then
			if [ -z "${target_identity}" ]; then
				printf '%s' "${target_id}"
				return 0
			fi
			cur_identity="$(printf '%s' "${node_json}" | jq -r '._identity // ""' 2>/dev/null)"
			if [ "${cur_identity}" = "${target_identity}" ]; then
				printf '%s' "${target_id}"
				return 0
			fi
		fi
	fi
	if [ -n "${target_identity}" ]; then
		found_id="$(fss_find_node_id_by_identity "${target_identity}" 2>/dev/null || true)"
		if [ -n "${found_id}" ]; then
			printf '%s' "${found_id}"
			return 0
		fi
	fi
	return 1
}

fss_chain_resolve_pair() {
	local chain_id="$1"
	local chain_json="" c_type="" r_id="" r_ident="" l_id="" l_ident="" _meta=""
	FSS_CHAIN_RESOLVED_RELAY_ID=""
	FSS_CHAIN_RESOLVED_LANDING_ID=""
	chain_json="$(fss_v2_get_node_json_by_id "${chain_id}" 2>/dev/null)" || return 1
	_meta="$(printf '%s' "${chain_json}" | jq -r '[(.type // "" | tostring), (.chain_relay_id // "" | tostring), (.chain_relay_identity // "" | tostring), (.chain_landing_id // "" | tostring), (.chain_landing_identity // "" | tostring)] | join("|")' 2>/dev/null || true)"
	IFS='|' read -r c_type r_id r_ident l_id l_ident <<-EOF
	${_meta}
	EOF
	[ "${c_type}" = "10" ] || return 1
	FSS_CHAIN_RESOLVED_RELAY_ID="$(fss_chain_resolve_target_id "${r_id}" "${r_ident}" 2>/dev/null || true)"
	FSS_CHAIN_RESOLVED_LANDING_ID="$(fss_chain_resolve_target_id "${l_id}" "${l_ident}" 2>/dev/null || true)"
	[ -n "${FSS_CHAIN_RESOLVED_RELAY_ID}" ] && [ -n "${FSS_CHAIN_RESOLVED_LANDING_ID}" ]
}

fss_chain_validate_pair() {
	local relay_id="$1"
	local landing_id="$2"
	local resolve_dns="${3:-1}"
	local node_tool="" tool_out=""
	FSS_CHAIN_VALIDATE_ERROR=""

	if [ -z "${relay_id}" ] || [ -z "${landing_id}" ]; then
		FSS_CHAIN_VALIDATE_ERROR="请选择前置节点和落地节点"
		return 1
	fi
	node_tool="$(fss_pick_node_tool 2>/dev/null || true)"
	if [ -n "${node_tool}" ] && fss_node_tool_supports_command "${node_tool}" "validate-chain" >/dev/null 2>&1; then
		if [ "${resolve_dns}" = "1" ]; then
			tool_out="$("${node_tool}" validate-chain --relay-id "${relay_id}" --landing-id "${landing_id}" --resolve-dns 2>&1)" && return 0
		else
			tool_out="$("${node_tool}" validate-chain --relay-id "${relay_id}" --landing-id "${landing_id}" 2>&1)" && return 0
		fi
		FSS_CHAIN_VALIDATE_ERROR="$(printf '%s' "${tool_out}" | sed -n 's/^error:[[:space:]]*//p' | sed -n '1p')"
		[ -n "${FSS_CHAIN_VALIDATE_ERROR}" ] || FSS_CHAIN_VALIDATE_ERROR="${tool_out}"
		return 1
	fi

	# Shell fallback validation
	local r_json="" l_json="" r_type="" l_type="" r_ident="" l_ident="" same_sub="" _vmeta=""
	r_json="$(fss_v2_get_node_json_by_id "${relay_id}" 2>/dev/null)" || { FSS_CHAIN_VALIDATE_ERROR="前置节点不存在"; return 1; }
	l_json="$(fss_v2_get_node_json_by_id "${landing_id}" 2>/dev/null)" || { FSS_CHAIN_VALIDATE_ERROR="落地节点不存在"; return 1; }
	[ "${relay_id}" = "${landing_id}" ] && { FSS_CHAIN_VALIDATE_ERROR="前置节点与落地节点不能为同一节点"; return 1; }
	_vmeta="$(jq -rn --argjson r "${r_json}" --argjson l "${l_json}" '
		def norm($v): (($v // "") | tostring | ascii_downcase | gsub("^\\s+|\\s+$"; ""));
		def is_sub($n):
			norm($n._source) == "subscribe"
			or norm($n._profile_id) != ""
			or (norm($n._airport_identity) != "" and norm($n._airport_identity) != "local")
			or (norm($n._source_scope) != "" and norm($n._source_scope) != "local")
			or norm($n._source_url_hash) != ""
			or norm($n.group) != "";
		def same_nz($a; $b): ($a != "" and $a == $b);
		def same_airport_key($a; $b): ($a != "" and $a != "local" and $a != "sub" and $a == $b);
		(is_sub($r) and is_sub($l) and (
			same_nz(norm($r._profile_id); norm($l._profile_id))
			or same_airport_key(norm($r._airport_identity); norm($l._airport_identity))
			or same_airport_key(norm($r._source_scope); norm($l._source_scope))
			or same_nz(norm($r._source_url_hash); norm($l._source_url_hash))
			or same_nz(norm($r.group); norm($l.group))
		)) as $same
		| [($r.type // "" | tostring), ($l.type // "" | tostring), ($r._identity // "" | tostring), ($l._identity // "" | tostring), (if $same then "1" else "0" end)] | join("|")
	' 2>/dev/null || true)"
	IFS='|' read -r r_type l_type r_ident l_ident same_sub <<-EOF
	${_vmeta}
	EOF
	case "${r_type}" in
	0|1|3|4|5|8|11) ;;
	7) [ -x "/koolshare/bin/tuic-client" ] || { FSS_CHAIN_VALIDATE_ERROR="当前固件缺少 tuic-client，无法将该节点作为前置"; return 1; } ;;
	9) [ -x "/koolshare/bin/anytls-zig" ] || { FSS_CHAIN_VALIDATE_ERROR="当前固件缺少 anytls-zig，无法将该节点作为前置"; return 1; } ;;
	*) FSS_CHAIN_VALIDATE_ERROR="该协议暂不支持作为前置节点"; return 1 ;;
	esac
	case "${l_type}" in
	0|3|4|5|8|11) ;;
	*) FSS_CHAIN_VALIDATE_ERROR="该协议暂不支持作为落地节点（落地需为 Xray 原生协议）"; return 1 ;;
	esac
	if [ -n "${r_ident}" ] && [ "${r_ident}" = "${l_ident}" ]; then
		FSS_CHAIN_VALIDATE_ERROR="前置节点与落地节点不能为同一节点"
		return 1
	fi
	if [ "${same_sub}" = "1" ]; then
		FSS_CHAIN_VALIDATE_ERROR="同一机场的节点不能互为链式代理"
		return 1
	fi
	local r_host="" l_host=""
	r_host="$(fss_node_json_server_host_port "${r_json}" | sed -n '1p')"
	l_host="$(fss_node_json_server_host_port "${l_json}" | sed -n '1p')"
	r_host="$(fss_chain_normalize_host "${r_host}")"
	l_host="$(fss_chain_normalize_host "${l_host}")"
	if [ -n "${r_host}" ] && [ -n "${l_host}" ] && [ "${r_host}" = "${l_host}" ]; then
		FSS_CHAIN_VALIDATE_ERROR="前置节点与落地节点服务器地址相同（${r_host}），禁止互链"
		return 1
	fi
	if [ "${resolve_dns}" = "1" ] && [ -n "${r_host}" ] && [ -n "${l_host}" ]; then
		local r_ips="" l_ips="" ip=""
		r_ips="$(fss_chain_resolve_host_ips "${r_host}")"
		l_ips="$(fss_chain_resolve_host_ips "${l_host}")"
		if [ -n "${r_ips}" ] && [ -n "${l_ips}" ]; then
			for ip in ${r_ips}; do
				case " ${l_ips} " in
				*" ${ip} "*|*"
${ip}"*|*"${ip}
"*)
					FSS_CHAIN_VALIDATE_ERROR="前置节点与落地节点解析到相同服务器 IP（${ip}），禁止互链"
					return 1
					;;
				esac
			done
		fi
	fi
	return 0
}

fss_chain_sync_identity_shadows() {
	local saved_ids="${1:-}"
	local node_tool="" chain_ids="" node_id="" node_json="" node_type=""
	local key="" val="" line="" map_file=""
	local r_id="" r_ident="" l_id="" l_ident="" new_r_id="" new_l_id="" new_r_ident="" new_l_ident="" updated=""
	[ "$(fss_detect_storage_schema)" = "2" ] || return 0
	node_tool="$(fss_pick_node_tool 2>/dev/null || true)"
	if [ -n "${node_tool}" ]; then
		map_file="/tmp/fss_chain_ident_map.$$"
		"${node_tool}" list --format jsonl 2>/dev/null | jq -r '[(.id // "" | tostring), (.protocol // ""), (.identity // "")] | @tsv' 2>/dev/null > "${map_file}" || : > "${map_file}"
		chain_ids="$(awk -F '\t' '$2 == "chain" && $1 != "" { print $1 }' "${map_file}" 2>/dev/null)"
		if [ -z "${chain_ids}" ]; then
			rm -f "${map_file}" >/dev/null 2>&1
			return 0
		fi
		printf '%s\n' "${chain_ids}" | while IFS= read -r node_id; do
			[ -n "${node_id}" ] || continue
			node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null || true)"
			[ -n "${node_json}" ] || continue
			eval "$(printf '%s' "${node_json}" | jq -r '
				"r_id=" + ((.chain_relay_id // "" | tostring) | @sh),
				"r_ident=" + ((.chain_relay_identity // "" | tostring) | @sh),
				"l_id=" + ((.chain_landing_id // "" | tostring) | @sh),
				"l_ident=" + ((.chain_landing_identity // "" | tostring) | @sh)
			' 2>/dev/null)"
			new_r_ident="${r_ident}"
			new_l_ident="${l_ident}"
			if [ -n "${saved_ids}" ] && [ "${2:-}" = manual ]; then
				case " ${saved_ids} " in *" ${r_id} "*)
					val="$(awk -F '\t' -v id="${r_id}" '$1 == id { print $3; exit }' "${map_file}")"
					[ -n "${val}" ] && new_r_ident="${val}"
					;;
				esac
				case " ${saved_ids} " in *" ${l_id} "*)
					val="$(awk -F '\t' -v id="${l_id}" '$1 == id { print $3; exit }' "${map_file}")"
					[ -n "${val}" ] && new_l_ident="${val}"
					;;
				esac
			fi
			if [ -z "${new_r_ident}" ] && [ -n "${r_id}" ]; then
				new_r_ident="$(awk -F '\t' -v id="${r_id}" '$1 == id { print $3; exit }' "${map_file}")"
			fi
			if [ -z "${new_l_ident}" ] && [ -n "${l_id}" ]; then
				new_l_ident="$(awk -F '\t' -v id="${l_id}" '$1 == id { print $3; exit }' "${map_file}")"
			fi
			new_r_id="$(awk -F '\t' -v tid="${r_id}" -v tident="${new_r_ident}" '
				$1 == tid && tid != "" && (tident == "" || $3 == tident) { print $1; found=1; exit }
				tident != "" && $3 == tident { fallback=$1; count++ }
				END { if (!found) print (count==1 ? fallback : tid) }
			' "${map_file}")"
			new_l_id="$(awk -F '\t' -v tid="${l_id}" -v tident="${new_l_ident}" '
				$1 == tid && tid != "" && (tident == "" || $3 == tident) { print $1; found=1; exit }
				tident != "" && $3 == tident { fallback=$1; count++ }
				END { if (!found) print (count==1 ? fallback : tid) }
			' "${map_file}")"
			if [ "${new_r_id}" != "${r_id}" ] || [ "${new_l_id}" != "${l_id}" ] || [ "${new_r_ident}" != "${r_ident}" ] || [ "${new_l_ident}" != "${l_ident}" ]; then
				updated="$(printf '%s' "${node_json}" | jq -c \
					--arg rid "${new_r_id}" --arg rident "${new_r_ident}" \
					--arg lid "${new_l_id}" --arg lident "${new_l_ident}" \
					'.chain_relay_id = $rid | .chain_relay_identity = $rident | .chain_landing_id = $lid | .chain_landing_identity = $lident' 2>/dev/null || true)"
				if [ -n "${updated}" ] && [ "${updated}" != "${node_json}" ]; then
					dbus set "fss_node_${node_id}=$(fss_b64_encode "${updated}")" >/dev/null 2>&1 || true
				fi
			fi
		done
		rm -f "${map_file}" >/dev/null 2>&1
		return 0
	fi
	chain_ids="$(dbus list fss_node_ 2>/dev/null | while IFS= read -r line; do
		key="${line%%=*}"
		val="${line#*=}"
		case "${key}" in
		fss_node_[0-9]*) node_id="${key#fss_node_}" ;;
		*) continue ;;
		esac
		node_json="$(fss_b64_decode "${val}" 2>/dev/null || true)"
		[ -n "${node_json}" ] || continue
		node_type="$(printf '%s' "${node_json}" | jq -r '.type // "" | tostring' 2>/dev/null)"
		[ "${node_type}" = "10" ] && printf '%s\n' "${node_id}"
	done)"
	[ -n "${chain_ids}" ] || return 0
	printf '%s\n' "${chain_ids}" | while IFS= read -r node_id; do
		[ -n "${node_id}" ] || continue
		node_json="$(fss_v2_get_node_json_by_id "${node_id}" 2>/dev/null || true)"
		[ -n "${node_json}" ] || continue
		local _cmeta=""
		_cmeta="$(printf '%s' "${node_json}" | jq -r '[(.chain_relay_id // "" | tostring), (.chain_relay_identity // "" | tostring), (.chain_landing_id // "" | tostring), (.chain_landing_identity // "" | tostring)] | join("|")' 2>/dev/null || true)"
		IFS='|' read -r r_id r_ident l_id l_ident <<-EOF
		${_cmeta}
		EOF
		new_r_id="${r_id}"
		new_l_id="${l_id}"
		new_r_ident="${r_ident}"
		new_l_ident="${l_ident}"
		if [ -n "${saved_ids}" ] && [ "${2:-}" = manual ]; then
			case " ${saved_ids} " in *" ${r_id} "*) new_r_ident="$(fss_get_node_identity_by_id "${r_id}" 2>/dev/null || printf '%s' "${r_ident}")" ;; esac
			case " ${saved_ids} " in *" ${l_id} "*) new_l_ident="$(fss_get_node_identity_by_id "${l_id}" 2>/dev/null || printf '%s' "${l_ident}")" ;; esac
		fi
		[ -n "${new_r_ident}" ] || new_r_ident="$(fss_get_node_identity_by_id "${r_id}" 2>/dev/null || true)"
		[ -n "${new_l_ident}" ] || new_l_ident="$(fss_get_node_identity_by_id "${l_id}" 2>/dev/null || true)"
		new_r_id="$(fss_chain_resolve_target_id "${r_id}" "${new_r_ident}" 2>/dev/null || printf '%s' "${r_id}")"
		new_l_id="$(fss_chain_resolve_target_id "${l_id}" "${new_l_ident}" 2>/dev/null || printf '%s' "${l_id}")"
		if [ "${new_r_id}" != "${r_id}" ] || [ "${new_l_id}" != "${l_id}" ] || [ "${new_r_ident}" != "${r_ident}" ] || [ "${new_l_ident}" != "${l_ident}" ]; then
			updated="$(printf '%s' "${node_json}" | jq -c \
				--arg rid "${new_r_id}" --arg rident "${new_r_ident}" \
				--arg lid "${new_l_id}" --arg lident "${new_l_ident}" \
				'.chain_relay_id = $rid | .chain_relay_identity = $rident | .chain_landing_id = $lid | .chain_landing_identity = $lident' 2>/dev/null || true)"
			if [ -n "${updated}" ] && [ "${updated}" != "${node_json}" ]; then
				dbus set "fss_node_${node_id}=$(fss_b64_encode "${updated}")" >/dev/null 2>&1 || true
			fi
		fi
	done
}

# Lazy-loaded cold modules (backup/restore & legacy Schema 1 migration)
FSS_NODE_BACKUP_LOADED=0
fss_require_node_backup() {
	[ "${FSS_NODE_BACKUP_LOADED}" = "1" ] && return 0
	. "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_node_backup.sh" || return 1
	FSS_NODE_BACKUP_LOADED=1
}

FSS_NODE_MIGRATE_LOADED=0
fss_require_node_migrate() {
	[ "${FSS_NODE_MIGRATE_LOADED}" = "1" ] && return 0
	. "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_node_migrate.sh" || return 1
	FSS_NODE_MIGRATE_LOADED=1
}

fss_export_native_backup() { fss_require_node_backup || return 1; fss_export_native_backup "$@"; }
fss_export_legacy_backup() { fss_require_node_backup || return 1; fss_export_legacy_backup "$@"; }
fss_restore_legacy_backup_sh_fast() { fss_require_node_backup || return 1; fss_restore_legacy_backup_sh_fast "$@"; }
fss_restore_native_backup_v2() { fss_require_node_backup || return 1; fss_restore_native_backup_v2 "$@"; }
fss_repair_legacy_subscribe_source_meta() { fss_require_node_migrate || return 1; fss_repair_legacy_subscribe_source_meta "$@"; }
fss_migrate_legacy_nodes() { fss_require_node_migrate || return 1; fss_migrate_legacy_nodes "$@"; }
fss_legacy_node_dump_to_v2_tsv() { fss_require_node_migrate || return 1; fss_legacy_node_dump_to_v2_tsv "$@"; }
fss_node_legacy_to_v2_json() { fss_require_node_migrate || return 1; fss_node_legacy_to_v2_json "$@"; }
