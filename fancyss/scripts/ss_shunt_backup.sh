#!/bin/sh
# Loaded by the node backup module. The installed DBus store and private
# views are never staging areas. Shell backups are parsed only as data.
. "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_lifecycle.sh"
. "${FSS_INSTALL_SCRIPTS:-${KSROOT:-/koolshare}/scripts}/ss_shunt_archive.sh"

fss_backup_lock() {
	exec 5>/var/lock/fss-lifecycle.lock 6>/var/lock/fancyss.lock 7>/var/lock/fancyss-online-update.lock 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock || return 1
	flock -n 5 && flock -n 6 && flock -n 7 && flock -n 8 && flock -n 9
}

fss_backup_hash() {
	jq -ceS 'del(.digest)' "$1" | "$node" shunt-digest --stdin
}

fss_backup_validate() {
	jq -es '
		def id: tostring | test("^[1-9][0-9]{0,8}\\z");
		def values_ok: all(.[]; (type=="string" or type=="number" or type=="boolean") and (tostring|test("[\u0000\r\n]")|not));
		length==1 and (.[0] |
			.format=="fancyss-backup" and (.schema_version|tostring|IN("2","3")) and
			(.global|type=="object" and values_ok and (keys|all(test("^ss(r_subscribe)?_[a-zA-Z0-9_]+\\z") and (startswith("ss_acl_")|not)))) and
			(.acl|type=="object" and values_ok and (keys|all(test("^ss_acl_[a-zA-Z0-9_]+\\z")))) and
			(.nodes|type=="array" and all(.[];type=="object" and (._id|id) and
				(.name|type=="string" and length>0) and (.type|tostring|IN("0","1","3","4","5","6","7","8","9","10","11")))) and
			(.nodes|map(._id|tostring)) as $ids |
			(($ids|unique|length)==($ids|length) and
			(.node_order|type=="array" and (map(tostring)|sort)==($ids|sort)) and
			([.node_current,.node_failover_backup]|all(.[]; tostring as $i | $i=="" or ($ids|index($i))!=null)) and
			((.node_next_id|id) or (($ids|length)==0 and .node_next_id=="")) and
			(if (.schema_version|tostring)=="3" then
				has("shunt_profiles") and (.shunt_profiles==null or (.shunt_profiles|type=="object")) and
				(.digest|type=="string" and test("^[0-9a-f]{64}\\z")) and
				(.nodes|map({key:(._id|tostring),value:(._identity//"")})|from_entries) as $map |
				((.bindings.current==($map[.node_current|tostring]//"")) and
				 (.bindings.backup==($map[.node_failover_backup|tostring]//"")))
			else (has("shunt_profiles") or has("bindings") or has("digest"))|not end)))
	' "$1" >/dev/null 2>&1
}

fss_export_native_backup() (
	umask 077
	local root="${KSROOT:-/koolshare}" FSS_NODE_READONLY=1 ledger digest _pending_markers
	local node="$root/bin/node-tool" out="$1"
	[ -n "$out" ] || exit 1
	if ! fss_backup_lock; then
		echo_date "检测到另一个插件配置或更新任务正在进行，请稍后重试。" >&2
		exit 1
	fi
	if ! fss_profile_idle "$root/configs/fancyss"; then
		_pending_markers=$(fss_profile_pending_markers "$root/configs/fancyss")
		if fss_profile_recover_offline "$root/configs/fancyss" "$node"; then
			echo_date "检测到上次中断遗留的分流事务（${_pending_markers}），已自动离线恢复。" >&2
		else
			echo_date "检测到未完成的分流配置事务（${_pending_markers:-pending}），请先等待应用完成或重启插件后再导出。" >&2
			exit 1
		fi
	fi
	work=$(fss_private_dir /tmp/fss_export) || exit 1
	trap 'rm -rf "$work"' EXIT
	fss_export_node_payload "$work/base" "${2:-}" || { echo_date "导出节点与基础配置失败。" >&2; exit 1; }
	ledger="$root/configs/fancyss/shunt-ledger"
	if [ -f "$ledger/archive.json" ]; then
		ledger=$(cd -P "$ledger" && pwd -P) || exit 1
		printf '%s\n' '{"op":"archive-export"}' | "$node" shunt-journal --output-dir "$ledger" --stdin >"$work/profile" 2>"$work/profile.err" &&
			jq -e '.version==1 and .profiles.version==2' "$work/profile" >/dev/null || {
				[ -s "$work/profile.err" ] && echo_date "高级分流档案导出失败：$(head -n 1 "$work/profile.err")" >&2
				exit 1
			}
		if [ -d "$ledger/extra" ];then
			. "$root/scripts/ss_shunt_presets.sh" && extra_pack "$ledger" "$work/profile" "$work" || exit 1
		fi
	else
		[ ! -e "$ledger/state.json" ] && [ ! -L "$ledger/archive.json" ] || exit 1
		echo null >"$work/profile"
	fi
	jq -ce --slurpfile p "$work/profile" '
		(.nodes|map({key:(._id|tostring),value:(._identity//"")})|from_entries) as $map |
		.schema_version=3 | .shunt_profiles=$p[0] |
		.bindings={current:($map[.node_current|tostring]//""),backup:($map[.node_failover_backup|tostring]//"")}' \
		"$work/base" >"$work/all" || exit 1
	digest=$(fss_backup_hash "$work/all") &&
		jq -ce --arg d "$digest" '.digest=$d' "$work/all" >"$out" && fss_backup_validate "$out" || { rm -f "$out"; exit 1; }
)

# Only accept the literal dbus assignments emitted by the compatibility
# exporter, including shell-quoted apostrophes. No expansion or execution.
fss_capture_legacy_backup_sh() {
	awk -v q="'" '
		{ sub(/\r$/,"") }
		/^[[:space:]]*(#.*)?$/ || $0=="source /koolshare/scripts/base.sh" || $0==". /koolshare/scripts/base.sh" {next}
		{
			if (!sub(/^dbus set /,"") || !match($0,/^ss[a-zA-Z0-9_]+=/)) exit 1
			k=substr($0,1,RLENGTH); v=substr($0,RLENGTH+1); out=""
			if (substr(v,1,1)==q && substr(v,length(v))==q && length(v)>=2) {
				v=substr(v,2,length(v)-2)
				while ((n=index(v,q))) {
					if (substr(v,n,4)!=q "\\" q q) exit 1
					out=out substr(v,1,n-1) q; v=substr(v,n+4)
				}
			} else if (v !~ /^[A-Za-z0-9_.:\/=,+%~-]*$/) exit 1
			print k out v
		}
	' "$1" >"$2"
}

# The host provides its own capabilities. Never deserialize another
# router's network probes, old port assignments, PIDs or quotas.
fss_restore_host() (
	local arch lite=false v6=false mac=false policy=false redir=false ip6=false sets=false tproxy=false dns=chinadns-ng
	local port files="" f mod_dir=""
	arch=$(get_pkg_arch) || exit 1
	case "$(get_pkg_type)" in lite) lite=true ;; full) ;; *) exit 1 ;; esac
	for f in /proc/net/tcp /proc/net/tcp6 /proc/net/udp /proc/net/udp6; do
		[ ! -r "$f" ] || files="$files $f"
	done
	[ -r /proc/net/tcp ] && [ -r /proc/net/udp ] || exit 1
	port=$(awk '$2 ~ /:0D[0-9A-F][0-9A-F]$/ && ($4=="0A" || $4=="07"){print substr($2,length($2)-3)}' $files |
		while read -r f; do printf "%d\n" "0x$f"; done | jq -sc 'map(select(.==3333 or .==3335 or (.>=3341 and .<=3399)))|unique') || exit 1
	ip -6 route show default 2>/dev/null | grep -q default && v6=true
	ip -6 rule show >/dev/null 2>&1 && policy=true
	ip6tables -t nat -nL PREROUTING >/dev/null 2>&1 && ip6=true
	grep -q '^mac$' /proc/net/ip_tables_matches 2>/dev/null && mac=true
	if [ "$tproxy" != true ] && ! grep -q '^TPROXY$' /proc/net/ip6_tables_targets 2>/dev/null; then
		mod_dir="/lib/modules/$(uname -r 2>/dev/null)/kernel/net/netfilter"
		if [ -f "$mod_dir/xt_TPROXY.ko" ] && type modprobe >/dev/null 2>&1; then
			modprobe xt_TPROXY >/dev/null 2>&1 || modprobe xt_TPROXY.ko >/dev/null 2>&1 || :
		fi
	fi
	if [ "$redir" != true ]; then
		if grep -q '^REDIRECT$' /proc/net/ip6_tables_targets 2>/dev/null; then
			if [ -f /usr/lib/xtables/libip6t_REDIRECT.so ] || [ -f /usr/lib/xtables/libxt_REDIRECT.so ] ||
				ip6tables -t nat -j REDIRECT -h 2>/dev/null | grep -q -e '--to-ports'; then
				redir=true
			fi
		elif [ "$ip6" = true ] && ip6tables -t nat -j REDIRECT -h 2>/dev/null | grep -q -e '--to-ports'; then
			if [ ! -r /proc/net/ip6_tables_targets ] ||
				printf '*nat\n-N FSS_PROBE_R6\n-A FSS_PROBE_R6 -p tcp -j REDIRECT --to-ports 3341\nCOMMIT\n' |
					ip6tables-restore -n -t >/dev/null 2>&1; then
				redir=true
			fi
		fi
	fi
	grep -q '^TPROXY$' /proc/net/ip6_tables_targets 2>/dev/null && tproxy=true
	grep -q '^set$' /proc/net/ip6_tables_matches 2>/dev/null && sets=true
	[ "$(jq -r '.global.ss_basic_dns_plan // ""' "$1")" != 2 ] || dns=smartdns
	jq -cn --arg arch "$arch" --arg dns "$dns" --argjson lite "$lite" --argjson ports "$port" \
		--argjson v6 "$v6" --argjson mac "$mac" --argjson policy "$policy" --argjson tables "$ip6" \
		--argjson redirect "$redir" --argjson sets "$sets" --argjson tproxy "$tproxy" '
		{occupiedPorts:$ports,capabilities:{arch:$arch,isLite:$lite,ipv6Ready:$v6,ipv6Deferred:false,
			xtMacV4:$mac,xtMacV6:$mac,policyRoutingV6:$policy,ip6tables:$tables,redirectV6:$redirect,ipsetV6:$sets,tproxyV6:$tproxy,
			dnsPlan:$dns,dnsGroupsUsed:0,dnsGroupsMax:64,supportedSidecars:(if $lite then ["anytls","ssr"] else ["anytls","ssr","tuic"] end),
			unsupportedProtocols:(if $lite then ["naive","tuic"] else [] end)}}'
)
fss_copy_strip_bom() {
	local src="$1" dst="$2"
	if [ "$(head -c 3 "$src" 2>/dev/null)" = "$(printf '\357\273\277')" ]; then
		tail -c +4 "$src" >"$dst"
	else
		cp "$src" "$dst"
	fi
}

# Normalize 3.6.x (schema_version=2) JSON backups and .sh-converted payloads
# before strict schema validation. Never runs on signed schema_version=3 backups.
fss_normalize_legacy_backup_v2() {
	local input="$1" output="$2" summary_file="$3"
	jq -es '
		length == 1 and (.[0] |
			type == "object" and
			.format == "fancyss-backup" and
			(.schema_version | tostring) == "2" and
			((has("shunt_profiles") or has("bindings") or has("digest")) | not) and
			(.global | type == "object") and
			(.nodes | type == "array") and
			((.acl == null) or (.acl | type == "object")))
	' "$input" >/dev/null 2>&1 || return 2

	jq -ce '
		def is_id: tostring | test("^[1-9][0-9]{0,8}\\z");
		def valid_type: tostring | IN("0","1","3","4","5","6","7","8","9","10","11");
		def clean_val:
			if type == "string" then gsub("\r"; "")
			elif type == "number" or type == "boolean" then .
			else error("invalid_scalar") end
			| if (tostring | test("[\u0000\n]")) then error("invalid_ctrl") else . end;
		def clean_map($re; $no_acl):
			to_entries | reduce .[] as $e ({map:{}, dropped:[]};
				if $e.value == null then .
				elif ($e.key | test($re)) and (($no_acl | not) or ($e.key | startswith("ss_acl_") | not)) then
					.map[$e.key] = ($e.value | clean_val)
				else
					.dropped += [$e.key]
				end);
		def has_endpoint:
			((.server // "") | tostring | length) > 0
			or ((.hy2_server // "") | tostring | length) > 0
			or ((.anytls_server // "") | tostring | length) > 0
			or ((.mieru_server // "") | tostring | length) > 0
			or ((.naive_server // "") | tostring | length) > 0
			or ((.xray_json // "") | tostring | length) > 0
			or ((.v2ray_json // "") | tostring | length) > 0
			or ((.tuic_json // "") | tostring | length) > 0
			or ((.chain_relay_id // "") | tostring | length) > 0;
		(.global | clean_map("^ss(r_subscribe)?_[a-zA-Z0-9_]+\\z"; true)) as $g |
		((.acl // {}) | clean_map("^ss_acl_[a-zA-Z0-9_]+\\z"; false)) as $a |
		(.nodes | map(select(type == "object") | ((._id // .id // "") | tostring) | select(is_id) | tonumber) | max // 0) as $init_max |
		(reduce .nodes[] as $raw ({nodes:[], used:{}, next:($init_max + 1), skipped:0, repaired_nodes:0};
			if $raw == null then
				.skipped += 1
			elif ($raw | type) != "object" then
				error("invalid_node_item")
			else
				(($raw.type // "") | tostring) as $t |
				if ($t == "2" or ($t == "" and ($raw | has_endpoint | not))) then
					.skipped += 1
				elif ($t | valid_type | not) then
					error("invalid_node_type")
				else
					(($raw._id // $raw.id // "") | tostring) as $rid |
					(if ($rid | is_id) and (.used[$rid] | not) then
						{id: $rid, next: .next, changed: false}
					 else
						{id: (.next | tostring), next: (.next + 1), changed: true}
					 end) as $alloc |
					($raw.name | if type == "string" and length > 0 then .
						elif type == "number" or type == "boolean" then tostring
						else "" end) as $nm |
					if ($nm == "" and ($raw | has_endpoint | not)) then
						.skipped += 1
					else
						(if $nm != "" then $nm else ("节点 " + $alloc.id) end) as $final_name |
						($raw | ._id = $alloc.id | .name = $final_name | .type = $t) as $norm |
						.nodes += [$norm] |
						.used[$alloc.id] = true |
						.next = $alloc.next |
						.repaired_nodes += (if ($alloc.changed or $nm == "" or (($raw._id // "") | tostring) != $alloc.id) then 1 else 0 end)
					end
				end
			end)) as $nr |
		($nr.nodes | map(._id | tostring)) as $ids |
		($ids | map({key: ., value: true}) | from_entries) as $id_set |
		((if (.node_order | type) == "array" then (.node_order | map(tostring)) else [] end) + $ids
			| reduce .[] as $id ({list:[], seen:{}};
				if ($id_set[$id] == true) and (.seen[$id] | not) then
					.list += [$id] | .seen[$id] = true
				else . end)
			| .list) as $order |
		((.node_current // "") | tostring) as $raw_cur |
		(if $raw_cur != "" and $id_set[$raw_cur] == true then $raw_cur
		 elif $raw_cur != "" then ($order[0] // "")
		 else "" end) as $cur |
		((.node_failover_backup // "") | tostring) as $raw_fo |
		(if $raw_fo != "" and $id_set[$raw_fo] == true then $raw_fo else "" end) as $fo |
		((.node_next_id // "") | tostring) as $raw_next |
		((([$ids[] | tonumber] | max) // 0) + 1) as $min_next |
		(if ($ids | length) == 0 then
			(if ($raw_next | is_id) then $raw_next else "" end)
		 elif ($raw_next | is_id) and (($raw_next | tonumber) >= $min_next) then
			$raw_next
		 else
			($min_next | tostring)
		 end) as $next_id |
		{
			doc: (. | .global = $g.map | .acl = $a.map | .nodes = $nr.nodes |
				.node_order = $order | .node_current = $cur |
				.node_failover_backup = $fo | .node_next_id = $next_id),
			meta: {
				dropped_global: $g.dropped,
				dropped_acl: $a.dropped,
				skipped_nodes: $nr.skipped,
				repaired_nodes: $nr.repaired_nodes,
				repaired_order: (((.node_order // []) | if type == "array" then map(tostring) else [] end) != $order),
				repaired_refs: ($cur != $raw_cur or $fo != $raw_fo or $next_id != $raw_next)
			}
		}
	' "$input" >"$summary_file" 2>/dev/null || return 1
	jq -ce '.doc' "$summary_file" >"$output" || return 1
	local notes=""
	notes=$(jq -r '
		.meta | [
			(if (.dropped_global | length) > 0 then "忽略非本插件配置键 " + (.dropped_global | length | tostring) + " 项（" + ((.dropped_global[:3]) | join(", ")) + (if (.dropped_global | length) > 3 then " 等" else "" end) + "）" else empty end),
			(if (.dropped_acl | length) > 0 then "忽略异常 ACL 键 " + (.dropped_acl | length | tostring) + " 项" else empty end),
			(if .skipped_nodes > 0 then "跳过无效/已淘汰节点 " + (.skipped_nodes | tostring) + " 个" else empty end),
			(if .repaired_nodes > 0 then "补齐节点 ID/名称 " + (.repaired_nodes | tostring) + " 个" else empty end),
			(if .repaired_order then "修正节点排序索引" else empty end),
			(if .repaired_refs then "修正失效主节点/故障转移/next_id 引用" else empty end)
		] | join("；")
	' "$summary_file" 2>/dev/null || true)
	[ -n "$notes" ] && echo_date "ℹ️旧版备份已自动兼容规整：${notes}。"
	return 0
}

fss_backup_diagnose() {
	local file="$1" reason=""
	if ! jq -e . "$file" >/dev/null 2>&1; then
		echo_date "⚠️备份文件不是有效的 JSON（可能已截断或格式损坏）。"
		return 0
	fi
	reason=$(jq -rs '
		def id: tostring | test("^[1-9][0-9]{0,8}\\z");
		def values_ok: all(.[]; (type=="string" or type=="number" or type=="boolean") and (tostring|test("[\u0000\r\n]")|not));
		if length != 1 then "JSON 文件包含多个顶层对象"
		else .[0] |
			if .format != "fancyss-backup" then "格式标识不符（format=" + ((.format // "") | tostring) + "）"
			elif ((.schema_version | tostring | IN("2","3")) | not) then "不支持的备份版本（schema_version=" + ((.schema_version // "") | tostring) + "）"
			elif ((.global | type == "object" and values_ok and (keys | all(test("^ss(r_subscribe)?_[a-zA-Z0-9_]+\\z") and (startswith("ss_acl_") | not)))) | not) then "global 字段包含非法键名、非法类型或换行符"
			elif ((.acl | type == "object" and values_ok and (keys | all(test("^ss_acl_[a-zA-Z0-9_]+\\z")))) | not) then "acl 字段包含非法键名、非法类型或换行符"
			elif ((.nodes | type == "array" and all(.[]; type == "object" and (._id | id) and (.name | type == "string" and length > 0) and (.type | tostring | IN("0","1","3","4","5","6","7","8","9","10","11")))) | not) then "nodes 列表存在缺失 ID/名称或不支持协议类型的节点"
			else
				(.nodes | map(._id | tostring)) as $ids |
				if (($ids | unique | length) != ($ids | length)) then "nodes 存在重复节点 ID"
				elif ((.node_order | type == "array" and (map(tostring) | sort) == ($ids | sort)) | not) then "node_order 与 nodes 节点集合不一致"
				elif (([.node_current, .node_failover_backup] | all(.[]; tostring as $i | $i == "" or ($ids | index($i)) != null)) | not) then "node_current 或 node_failover_backup 指向不存在的节点"
				elif (((.node_next_id | id) or (($ids | length) == 0 and .node_next_id == "")) | not) then "node_next_id 格式异常"
				elif (.schema_version | tostring) == "3" then "v3 备份的 shunt_profiles、bindings 或 digest 字段校验不通过"
				else "v2 备份包含异常的 v3 字段" end
			end
		end
	' "$file" 2>/dev/null || true)
	[ -n "$reason" ] && echo_date "⚠️备份格式校验未通过：${reason}。"
}

fss_build_restore_stage() {
	local input="$1" dir="$2" ledger rev presets="$root/ss/rules_ng2/meta/presets.json" count
	local node_ts nodes_tsv="$dir/nodes.tsv" json_file="$input" norm_rc=0 rc_code=""
	fss_normalize_legacy_backup_v2 "$input" "$dir/normalized.json" "$dir/norm.summary"
	norm_rc=$?
	if [ "$norm_rc" = 0 ]; then
		input="$dir/normalized.json"
		json_file="$input"
	elif [ "$norm_rc" = 1 ]; then
		echo_date "⚠️旧版备份规整失败（包含非法字段值或损坏的节点条目）。"
		return 1
	fi
	if ! fss_backup_validate "$input"; then
		fss_backup_diagnose "$input"
		return 1
	fi
	if [ "$(jq -r .schema_version "$input")" = 3 ]; then
		if [ "$(fss_backup_hash "$input")" != "$(jq -er .digest "$input")" ]; then
			echo_date "⚠️备份文件完整性校验（digest）未通过，文件可能已损坏或被修改。"
			return 1
		fi
	fi
	fss_restore_host "$input" >"$dir/target" || return 1
	# Lite cannot materialize a Naive or TUIC node. Never silently discard
	# one, including a hidden dependency in a disabled chain.
	jq -e --slurpfile host "$dir/target" '
		($host[0].capabilities.isLite|not) or all(.nodes[]; (.type|tostring|IN("6","7"))|not)
	' "$input" >/dev/null || { echo_date "备份包含仅 full 版支持的节点，请使用 full 版恢复。"; return 1; }
	node_ts=$(fss_now_ts_ms) || return 1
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
					$k == "anytls_server" or $k == "anytls_port" or $k == "anytls_pass" or $k == "anytls_sni" or $k == "anytls_pcs" or $k == "anytls_no_reuse" or $k == "anytls_dial_timeout" or $k == "anytls_idle_check" or $k == "anytls_idle_timeout" or $k == "anytls_min_idle" or $k == "anytls_ai"
				elif $type == "10" then
					$k == "chain_relay_id" or $k == "chain_relay_identity" or $k == "chain_landing_id" or $k == "chain_landing_identity"
				elif $type == "11" then
					$k == "mieru_server" or $k == "mieru_port" or $k == "mieru_transport" or $k == "mieru_user" or $k == "mieru_pass" or $k == "mieru_mux" or $k == "mieru_handshake" or $k == "mieru_mtu" or $k == "mieru_tp"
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
			' "${json_file}" > "${nodes_tsv}" || return 1
	count=$(jq -er '.nodes|length' "$input") || return 1
	[ "$(wc -l <"$nodes_tsv")" -eq "$count" ] || return 1
	# Use the exact normalized records about to be written, including the
	# backup's identity. No lookup in the target DBus is allowed here.
	jq -Rsc 'split("\n")|map(select(length>0)|split("\t")|.[1]|@base64d|fromjson|
		.id=((._id // .id)|tostring)|
		.identity=((._identity//"")|tostring|gsub("^\\s+|\\s+$";""))|
		.type=(.type | if type=="number" and .>=0 and floor==. then . elif type=="string" and test("^[0-9]+$") then tonumber else 99 end)|
		del(._rev,._updated_at,.server_ip,.ping,.latency))' "$nodes_tsv" >"$dir/nodes" || return 1
	rev=$(fss_ruleset_revision "$presets") || return 1
	jq -ce --slurpfile target "$dir/target" --slurpfile p "$presets" --slurpfile n "$dir/nodes" --arg rev "$rev" '
		def norm_flag($v):
			($v | tostring | ascii_downcase) as $s |
			if $s == "1" or $s == "true" then "1"
			elif $s == "0" or $s == "false" then "0"
			else "" end;
		def norm_ports($v):
			($v | tostring) as $s |
			if $s == "" or $s == "0" then ""
			elif $s == "all" then "all"
			else ($s | gsub("-"; ":")) end;
		def default_only_db:
			((.ss_basic_mode // "") == "") and
			(keys | all(
				. == "ss_acl_default_mode" or
				. == "ss_acl_default_mode_format" or
				. == "ss_acl_default_port" or
				. == "ss_acl_default_ports" or
				. == "ss_acl_default_udp" or
				. == "ss_acl_default_quic" or
				. == "ss_basic_type" or
				. == "ss_basic_ss_obfs" or
				. == "ss_basic_block_quic" or
				. == "ss_basic_udpall" or
				. == "ss_basic_proxy_ipv6"
			));
		. as $b | $n[0] as $nodes |
		($nodes|map({id,identity,type})) as $refs |
		($p[0]|map({id,site,ip})) as $presets |
		(($b.global+$b.acl)|with_entries(select(.key|test("^ss_(acl_|basic_(shunt_|(mode|type|ss_obfs|block_quic|udpall|proxy_ipv6)$))")) |
			.value|=tostring)|del(.ss_basic_shunt_rule_ts,.ss_basic_shunt_hot_reload)) as $raw_db |
		(if ($raw_db|length)==0 or ($raw_db|default_only_db) then {source:"new"} else
			([$nodes[]|select(.id==($b.node_current|tostring))][0]) as $cur_node |
			($raw_db
				| if ((.ss_basic_mode // "") | IN("1","2","3","5","6","7") | not) then .ss_basic_mode = "2" else . end
				| if has("ss_basic_udpall") then .ss_basic_udpall = norm_flag(.ss_basic_udpall) else . end
				| if has("ss_basic_block_quic") then .ss_basic_block_quic = norm_flag(.ss_basic_block_quic) else . end
				| if has("ss_basic_proxy_ipv6") then .ss_basic_proxy_ipv6 = norm_flag(.ss_basic_proxy_ipv6) else . end
				| if has("ss_acl_default_udp") then .ss_acl_default_udp = norm_flag(.ss_acl_default_udp) else . end
				| if has("ss_acl_default_quic") then .ss_acl_default_quic = norm_flag(.ss_acl_default_quic) else . end
				| if has("ss_acl_default_ports") then .ss_acl_default_ports = norm_ports(.ss_acl_default_ports) else . end
				| if has("ss_acl_default_port") then .ss_acl_default_port = norm_ports(.ss_acl_default_port) else . end
				| if (.ss_basic_shunt_default_node // "") == "0" then .ss_basic_shunt_default_node = "" else . end
			) as $db1 |
			(if $cur_node != null then
				{
					db: ($db1 | del(.ss_basic_type, .ss_basic_ss_obfs)),
					cap: ($cur_node.type != 6 and ($cur_node.type != 0 or (($cur_node.ss_obfs // "") != "tls")))
				}
			 elif (($db1.ss_basic_type // "") | IN("0","1","3","4","5","6","7","8","9","10","11") | not) then
				{
					db: ($db1 | del(.ss_basic_type, .ss_basic_ss_obfs)),
					cap: true
				}
			 else
				{
					db: $db1,
					cap: ($db1.ss_basic_type != "6" and ($db1.ss_basic_type != "0" or (($db1.ss_basic_ss_obfs // "") != "tls")))
				}
			 end) as $resolved |
			{source:"dbus",dbus:$resolved.db,nodes:$refs,sourceNodes:($refs|map({id,identity})),presets:$presets,
			 mainId:($b.node_current|tostring),rulesetRev:$rev,
			 udp_capable:$resolved.cap} end) as $source |
		if $b.shunt_profiles==null then {op:"archive-install",source:$source}
		else {op:"archive-restore",source:$source,backup:$b.shunt_profiles,
			host:($target[0]+{nodes:$nodes,presets:$presets,rulesetRev:$rev})} end
	' "$input" >"$dir/request" || return 1
	ledger=$(fss_archive_prepare "$dir/configs") || return 1
	if jq -e 'any(.shunt_profiles|objects|(.customPresets[],.appliedCustomPresets[]?); has("extra"))' "$input" >/dev/null;then
		. "${node%/bin/node-tool}/scripts/ss_shunt_presets.sh" &&
			extra_unpack "$ledger" "$input" "${node%/*}/geotool" "$dir" || return 1
	fi
	if ! "$node" shunt-journal --output-dir "$ledger" --stdin <"$dir/request" >"$dir/receipt" 2>"$dir/receipt.err" ||
		! jq -e '.ok and (.status|IN("restored","initialized","migrated","adopted"))' "$dir/receipt" >/dev/null 2>&1; then
		rc_code=$(jq -r '.code // .error // .status // empty' "$dir/receipt" 2>/dev/null || true)
		[ -n "$rc_code" ] || rc_code=$(head -n 1 "$dir/receipt.err" 2>/dev/null || true)
		echo_date "⚠️高级分流档案转换或恢复未通过${rc_code:+（${rc_code}）}。"
		return 1
	fi
	if [ -f "${node%/bin/node-tool}/scripts/ss_shunt_presets.sh" ];then
		. "${node%/bin/node-tool}/scripts/ss_shunt_presets.sh" || return 1
		mkdir "$dir/compact" && extra_normalize "$node" "$ledger" "$dir/compact" >"$dir/new.receipt" &&
			jq -e '.ok' "$dir/new.receipt" >/dev/null || return 1
		echo '{"op":"archive-info"}' | "$node" shunt-journal --output-dir "$ledger" --stdin >"$dir/receipt" || return 1
	else return 1;fi
	# Preserve the target package registration. Construct all node and
	# selector writes before taking the first mutation step.
	awk -F= '$1~/^(softcenter_module_shadowsocks_|ss_basic_pkg_|ss_basic_version_local$)/' "$dir/db" >"$dir/nextdb" || return 1
	jq -r --slurpfile n "$dir/nodes" --arg ts "$node_ts" '
		. as $b | ($n[0]|map({key:.id,value:.identity})|from_entries) as $ids |
		(.node_current|tostring) as $cur | (.node_failover_backup|tostring) as $fo |
		((.global+.acl)|with_entries(select(.key|test("^(ss_acl_|ss_basic_shunt_|ss_basic_(pkg_|version_local$|enable$|status$)|ss_failover_(s4_3|pending)$)")|not)) |
		. + {ss_basic_enable:0,ss_basic_status:0,fss_data_schema:2,fss_data_migrated:1,
		fss_node_next_id:([($b.node_next_id|tonumber? // 1),(($b.nodes|map(._id|tonumber)|max//0)+1)]|max),
		fss_node_current:$cur,ssconf_basic_node:$cur,fss_node_current_identity:($ids[$cur]//""),
		fss_node_failover_backup:$fo,ss_failover_s4_3:$fo,fss_node_failover_identity:($ids[$fo]//""),
		fss_node_catalog_ts:$ts,fss_node_config_ts:$ts} +
		(if ($n[0]|length)>0 then {fss_node_order:($n[0]|map(.id)|join(","))} else {} end)
		|to_entries[]|"\(.key)=\(.value)")' "$input" >"$dir/pairs" || return 1
	fss_owned_settings <"$dir/pairs" >>"$dir/nextdb" &&
		awk -F '\t' 'NF!=2||$1!~/^[0-9]+$/||!length($2){exit 1}{print "fss_node_" $1 "=" $2}' "$nodes_tsv" >>"$dir/nextdb" || return 1
	awk -F= 'NF<2 || seen[$1]++ {exit 1}' "$dir/nextdb"
}

fss_restore_publish() {
	local item ok=1 rc=0
	# The candidate and originals are siblings on the same filesystem.
	# Use a marker for each rename. Even a partial move can be reversed.
	for item in $(fss_profile_files); do
		if [ -e "$live/$item" ] || [ -L "$live/$item" ]; then
			mv "$live/$item" "$work/original/$item" || { ok=0; break; }
		fi
		if [ -e "$work/configs/fancyss/$item" ]; then
			mv "$work/configs/fancyss/$item" "$live/$item" || { ok=0; break; }
		fi
	done
	if [ "$ok" = 1 ] && fss_settings_replace "$work/nextdb" "$work" &&
		echo '{"op":"archive-info"}' | "$node" shunt-journal --output-dir "$live/shunt-ledger" --stdin |
			jq -es --slurpfile want "$work/receipt" 'length==1 and (.[0]|.ok and .savedRev==$want[0].savedRev and .appliedRev==$want[0].appliedRev)' >/dev/null; then
		return 0
	fi
	for item in $(fss_profile_files); do
		if [ -e "$work/original/$item" ] || [ -L "$work/original/$item" ]; then
			rm -rf "$live/$item" && mv "$work/original/$item" "$live/$item" || rc=1
		elif [ ! -e "$work/existed/$item" ]; then
			rm -rf "$live/$item" || rc=1
		fi
	done
	fss_settings_replace "$work/db" "$work" || rc=1
	if [ "$rc" != 0 ]; then
		retain=1
		echo_date "恢复未完成，保留私有回滚目录 $work，请勿分享。"
	else
		echo_date "写入失败，原配置已恢复。"
	fi
	return 1
}

fss_restore_native_backup_v2() (
	umask 077
	local root="${KSROOT:-/koolshare}" item live size avail
	retain=0
	local node="$root/bin/node-tool"
	[ -s "$1" ] && [ ! -L "$1" ] || { echo_date "⚠️备份文件不存在、为空或为异常软链。"; exit 1; }
	if ! fss_backup_lock; then
		echo_date "检测到另一个插件配置或更新任务正在进行，请稍后重试。"
		exit 1
	fi
	live=$(cd -P "$root/configs" && pwd -P)/fancyss || exit 1
	[ -n "${live%/fancyss}" ] || exit 1
	if ! fss_profile_idle "$live"; then
		if ! fss_profile_recover_offline "$live" "$node"; then
			echo_date "检测到未完成的分流配置事务（$(fss_profile_pending_markers "$live")），已取消恢复。"
			exit 1
		fi
	fi
	[ "$(dbus get ss_basic_enable)" != 1 ] || { echo_date "请先停用插件后再恢复配置，当前服务未改变。";exit 1; }
	size=$(wc -c <"$1") || exit 1
	avail=$(fss_free_kb "$root/configs") || exit 1
	[ "$size" -le 16777216 ] && [ "$avail" -gt $((size/1024+128)) ] || { echo_date "备份过大或可用空间不足，保留原配置。";exit 1; }
	work=$(fss_private_dir "${live%/*}/.fss-restore") || exit 1
	trap '[ "$retain" = 1 ] || rm -rf "$work"' EXIT
	mkdir "$work/configs" "$work/original" "$work/existed" && fss_copy_strip_bom "$1" "$work/input" &&
		fss_settings_snapshot "$work/db" && fss_build_restore_stage "$work/input" "$work" || exit 1
	fss_settings_snapshot "$work/check" && cmp -s "$work/db" "$work/check" && fss_profile_idle "$live" || exit 1
	mkdir -p "$live" && chmod 700 "$live" || exit 1
	for item in $(fss_profile_files); do
		if [ -e "$live/$item" ] || [ -L "$live/$item" ]; then : >"$work/existed/$item" || exit 1; fi
	done
	fss_restore_publish || exit 1
	fss_set_storage_schema_cache 2
	rm -f /var/run/fancyss-profile/catalog.event /var/run/fancyss-profile/catalog.processing
	echo_date "配置恢复完成。插件保持停用，重新启用时仅使用已应用版。"
)