#!/bin/sh
# Sourced by ss_node_subscribe.sh for one local file, under the subscription lock.

sub_import_diagnose_input(){
	local input="$1" err_file="$2" clean="$DIR/diag.clean"
	local has_proxies=0 has_top_proxies=0 has_providers=0 has_payload=0 has_anchors=0 has_multiline_flow=0 first_char=""
	tr -d '\r' < "$input" | awk 'NR==1{sub(/^\357\273\277/,"")}1' > "$clean" 2>/dev/null || cp -f "$input" "$clean" 2>/dev/null || return 0
	grep -Eq '^[[:space:]]*(proxies|Proxy):[[:space:]]*(#.*)?$' "$clean" 2>/dev/null && has_proxies=1
	grep -Eq '^(proxies|Proxy):[[:space:]]*(#.*)?$' "$clean" 2>/dev/null && has_top_proxies=1
	grep -Eq '^proxy-providers:[[:space:]]*(#.*)?$' "$clean" 2>/dev/null && has_providers=1
	grep -Eq '^payload:[[:space:]]*(#.*)?$' "$clean" 2>/dev/null && has_payload=1
	grep -Eq '^[[:space:]]*<<:[[:space:]]*\*' "$clean" 2>/dev/null && has_anchors=1
	grep -Eq '^[[:space:]]*-[[:space:]]+\{[^}]*$' "$clean" 2>/dev/null && has_multiline_flow=1
	first_char=$(sed -n '/^[[:space:]]*[^[:space:]]/{ s/^[[:space:]]*\(.\).*/\1/p; q; }' "$clean" 2>/dev/null)
	rm -f "$clean"

	if [ "$has_multiline_flow" = "1" ] && grep -qi "InvalidUri" "$err_file" 2>/dev/null; then
		echo_date "诊断：检测到 Clash YAML 中存在跨行花括号节点（- { ... ），当前仅支持单行花括号或标准缩进块格式。"
	elif [ "$has_proxies" = "0" ] && [ "$has_providers" = "1" ]; then
		echo_date "诊断：文件仅包含 proxy-providers（远程订阅引用），不含展开的顶层 proxies: 节点列表；请直接使用机场订阅或导出完整 Clash 配置。"
	elif [ "$has_proxies" = "0" ] && [ "$has_payload" = "1" ]; then
		echo_date "诊断：文件为规则列表（payload:），不含 proxies: 节点列表；导入分流规则请前往「高级分流 → 自定义规则」。"
	elif [ "$first_char" = "{" ] || [ "$first_char" = "[" ]; then
		echo_date "诊断：检测到 JSON 格式文件，本地节点导入仅支持 Clash/Mihomo YAML（含顶层 proxies:）或明文/Base64 节点链接（.txt）。"
	elif [ "$has_proxies" = "1" ] && [ "$has_anchors" = "1" ]; then
		echo_date "诊断：检测到 YAML 锚点合并语法（<<: *xxx），当前轻量解析器不展开锚点，请先导出展开后的标准 Clash YAML。"
	elif [ "$has_proxies" = "1" ] && [ "$has_top_proxies" = "0" ]; then
		echo_date "诊断：检测到 proxies: 前存在多余缩进，proxies: 必须位于顶层（行首无空格）。"
	elif [ "$has_proxies" = "0" ]; then
		echo_date "诊断：未检测到顶层 proxies: 节点段，也未识别到有效的节点分享链接（ss/ssr/vmess/vless/trojan/hy2/tuic/anytls/socks5）。"
	fi
}

sub_import_prepare_nodes(){
	local tool="$1" input="$2" pkg="$3" summary="$DIR/summary.json" err_file="$DIR/parse.err"
	local kind="" total=0 valid=0 invalid=0 ignored=0 filtered=0 kept=0
	rm -f "$summary" "$err_file" "$DIR/parsed" "$DIR/input"
	if ! "$tool" parse-uri-lines --input "$input" --output "$DIR/parsed" --format fancyss \
		--pkg-type "$pkg" --mode "7" --keep-info-node 1 --summary-output "$summary" 2>"$err_file"; then
		sub_import_diagnose_input "$input" "$err_file"
		return 1
	fi
	if [ ! -s "$summary" ]; then
		sub_import_diagnose_input "$input" "$err_file"
		return 1
	fi
	kind=$(jq -r '.kind // "unknown"' "$summary" 2>/dev/null)
	total=$(jq -r '.total_lines // 0' "$summary" 2>/dev/null)
	valid=$(jq -r '.valid_lines // 0' "$summary" 2>/dev/null)
	invalid=$(jq -r '.invalid_lines // 0' "$summary" 2>/dev/null)
	ignored=$(jq -r '.ignored_lines // 0' "$summary" 2>/dev/null)
	filtered=$(jq -r '.filtered_nodes // 0' "$summary" 2>/dev/null)
	kept=$(jq -r '.kept_nodes // 0' "$summary" 2>/dev/null)

	case "$kind" in
	clash-yaml|uri-lines|base64-uri-lines) ;;
	*)
		echo_date "诊断：文件格式不被支持（识别结果：${kind}），仅支持 Clash/Mihomo YAML（含顶层 proxies:）或明文/Base64 节点列表。"
		return 1
		;;
	esac

	if [ "${kept:-0}" -le 0 ] 2>/dev/null; then
		if [ "${filtered:-0}" -gt 0 ] 2>/dev/null; then
			echo_date "诊断：识别为 ${kind}，解析到 ${valid} 个节点，但全部 ${filtered} 个被当前 ${pkg} 包型过滤（如 TUIC/Naïve 仅 full 版支持）。"
		elif [ "${invalid:-0}" -gt 0 ] && [ "${ignored:-0}" -eq 0 ] 2>/dev/null; then
			echo_date "诊断：识别为 ${kind}，共 ${total} 条节点条目，但全部 ${invalid} 条字段缺失或格式无效（如缺少 server/port/password/uuid，或含未展开 YAML 锚点）。"
		elif [ "${ignored:-0}" -gt 0 ] 2>/dev/null; then
			echo_date "诊断：识别为 ${kind}，共 ${total} 条条目，其中 ${ignored} 条为不支持的协议/插件，${invalid} 条格式无效，无可用节点。"
		else
			echo_date "诊断：识别为 ${kind}，但 proxies: / 列表为空，未提取到任何节点。"
		fi
		return 1
	fi

	if [ "${invalid:-0}" -gt 0 ] 2>/dev/null; then
		echo_date "⚠️检测到 ${invalid} 条字段缺失或格式异常的节点条目，已跳过并继续导入其余 ${kept} 个有效节点。"
	fi

	# The parser produces subscription records. Drop their ownership and identities;
	# the existing node writer assigns local IDs and normalizes the encoded fields.
	jq -c 'del(.group) | with_entries(select(.key | startswith("_") | not))' \
		"$DIR/parsed" > "$DIR/input" && sub_validate_jsonl_file "$DIR/input"
}

sub_import_stage_append(){
	local native="$1"
	# Normalize with the same defaults and credential decoding as the actual append.
	"$native" json2node --input "$DIR/input" --mode append --dry-run \
		--normalized-output "$DIR/preview" --plan-output "$DIR/plan" --plan-format json >/dev/null || return 1
	# Existing records come first in the append preview. Compare across sources,
	# but only take new records and never use an imported ID to update a node.
	jq -nc --slurpfile plan "$DIR/plan" '
		($plan[0] | if (.removed|length) + (.updated|length) > 0 then error("expected append plan")
			else .added | INDEX(.[]; .id) end) as $new
		| foreach inputs as $n ({seen:{}};
			([$n.name,$n._identity_secondary] | tojson) as $k
			| .emit = ($new[$n._id] != null and .seen[$k] != true) | .seen[$k] = true;
			select(.emit) | $n)
	' "$DIR/preview" > "$DIR/pending.txt" || return 1
	jq -r '[("fss_node_" + ._id),._identity] | @tsv' "$DIR/pending.txt" > "$DIR/new.keys"
}

sub_import_commit(){
	local key expected actual saved current restore_ok=1 touched=0
	local catalog="fss_node_order fss_node_next_id fss_node_catalog_ts fss_node_config_ts fss_data_schema
		fss_node_current fss_node_current_identity fss_node_failover_backup fss_node_failover_identity ssconf_basic_node ss_failover_s4_3"
	[ -s "$DIR/pending.txt" ] || return 0
	# Save the small set of catalog/selection keys the native append can change.
	# Node data is append-only. The shunt configuration is never in the write set.
	: > "$DIR/before" || return 1
	for key in ${catalog}; do
		dbus list "$key" > "$DIR/read" || return 1
		awk -v k="$key" 'index($0,k "=")==1 {print}' "$DIR/read" >> "$DIR/before" || return 1
	done
	# Never claim a key that already exists.
	dbus list fss_node_ > "$DIR/read" || return 1
	awk -F= 'NR==FNR {split($0,a,"\t"); wanted[a[1]]=1;next} $1 in wanted {exit 1}' "$DIR/new.keys" "$DIR/read" || return 1

	SUB_FAST_APPEND=1
	SUB_FAST_APPEND_REUSE=0
	if json2skipd pending; then
		SUB_FAST_APPEND_USED=1
		sub_after_nodes_written "$DIR/pending.txt"
		return 0
	fi
	# Roll back only values from this append. An ID conflict with a different
	# writer must not remove that writer's node or reset its selection.
	while IFS='	' read -r key expected; do
		actual=$(dbus get "$key") || { restore_ok=0; continue; }
		[ -n "$actual" ] || continue
		actual=$(printf '%s' "$actual" | base64 -d | jq -r '._identity') || continue
		[ "$actual" = "$expected" ] || continue
		touched=1
		dbus remove "$key" >/dev/null || restore_ok=0
	done < "$DIR/new.keys"

	if [ "$touched" = 1 ]; then
		for key in ${catalog}; do
			saved=$(awk -v k="$key" 'index($0,k "=")==1' "$DIR/before")
			dbus list "$key" > "$DIR/read" || { restore_ok=0; continue; }
			current=$(awk -v k="$key" 'index($0,k "=")==1' "$DIR/read")
			[ "$saved" != "$current" ] || continue
			if [ -n "$saved" ]; then dbus set "$saved"; else dbus remove "$key"; fi || restore_ok=0
		done
	fi
	[ "$restore_ok" = 1 ] || echo_date "回滚未完成，请检查 DBus 状态。"
	return 1
}

sub_import_local_file() (
	umask 077
	local token="$1" upload="/tmp/upload/fss_import_$1.yaml" tool native="" pkg size added total ignored invalid
	DIR="/tmp/fss_import_$token"
	SCHEMA2_EXPORT_JSONL="$DIR/nodes.jsonl"
	[ -f "$upload" ] && [ ! -L "$upload" ] || { echo_date "未收到本次上传的文件，请重新选择。"; return 1; }
	mkdir "$DIR" || return 1
	trap 'rm -f "$upload"; rm -rf "$DIR"' EXIT
	mv "$upload" "$DIR/upload" || return 1
	size=$(wc -c < "$DIR/upload")
	[ "$size" -gt 0 ] && [ "$size" -le 4194304 ] || { echo_date "请选择非空且不超过 4 MiB 的文件。"; return 1; }
	set_lock
	# Explicitly unlock before exiting: cache warmers can inherit the lock FD.
	trap 'unset_lock; rm -rf "$DIR"' EXIT
	tool=$(pick_sub_tool) || { echo_date "找不到 sub-tool，无法解析文件。"; return 1; }
	pkg=$(dbus get ss_basic_pkg_type)
	[ -n "$pkg" ] || pkg=$(sed -n 's/^var PKG_TYPE="\([^"]*\)".*/\1/p' /koolshare/webs/Module_shadowsocks.asp | head -1)
	case "$pkg" in full|lite) ;; *) echo_date "无法读取安装包类型。"; return 1 ;; esac
	echo_date "正在解析本地文件..."
	sub_import_prepare_nodes "$tool" "$DIR/upload" "$pkg" || {
		echo_date "导入失败：文件无效或没有当前包型可导入的节点。"; return 1
	}
	sub_init_storage_schema || return 1
	native=$(pick_node_tool) || { echo_date "找不到 node-tool，无法写入节点库。"; return 1; }
	sub_import_stage_append "$native" || { echo_date "导入失败：无法预检节点。"; return 1; }
	added=$(wc -l < "$DIR/pending.txt")
	total=$(jq -r '.kept_nodes // 0' "$DIR/summary.json")
	ignored=$(jq -r '(.ignored_lines // 0) + (.filtered_nodes // 0)' "$DIR/summary.json")
	invalid=$(jq -r '.invalid_lines // 0' "$DIR/summary.json")
	sub_import_commit || { echo_date "导入失败：节点写入未完成。"; return 1; }
	if [ "${invalid:-0}" -gt 0 ] 2>/dev/null; then
		echo_date "本地文件导入完成：新增 $((added)) 个，跳过重复 $((total-added)) 个，忽略不支持或已过滤 $((ignored)) 个，跳过残缺条目 $((invalid)) 个。"
	else
		echo_date "本地文件导入完成：新增 $((added)) 个，跳过重复 $((total-added)) 个，忽略不支持或已过滤 $((ignored)) 个。"
	fi
)
