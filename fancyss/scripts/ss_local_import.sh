#!/bin/sh
# Sourced by ss_node_subscribe.sh for one local file, under the subscription lock.

sub_import_prepare_nodes(){
	local tool="$1" input="$2" summary="$DIR/summary.json"
	"$tool" parse-uri-lines --input "$input" --output "$DIR/parsed" --format fancyss \
		--pkg-type "$3" --mode "${SUB_MODE:-2}" --keep-info-node 1 --summary-output "$summary" 2>/dev/null || return 1
	jq -e '(.kind == "clash-yaml" or .kind == "uri-lines" or .kind == "base64-uri-lines")
		and .invalid_lines == 0 and .kept_nodes > 0' "$summary" >/dev/null || return 1
	# The parser produces subscription records. Drop their ownership and identities;
	# the existing node writer assigns local IDs and normalizes the encoded fields.
	jq -c 'del(.group) | with_entries(select(.key | startswith("_") | not))' \
		"$DIR/parsed" > "$DIR/input" && sub_validate_jsonl_file "$DIR/input"
}

sub_import_stage_append(){
	local native="$1" first
	if [ "$SUB_STORAGE_SCHEMA" = 2 ]; then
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
	else
		sub_prepare_current_nodes_identity_export "$DIR/current" || return 1
		sub_prepare_identity_view_file "$DIR/input" "$DIR/preview" local local "" manual || return 1
		jq -nc --slurpfile old "$DIR/current" '
			def key: [.name, ._identity_secondary] | tojson;
			foreach inputs as $n ({seen:(reduce $old[] as $o ({}; .[$o|key]=true))};
				($n|key) as $k | .emit=(.seen[$k]!=true) | .seen[$k]=true;
				select(.emit) | $n | with_entries(select(.key | startswith("_") | not)))
		' "$DIR/preview" > "$DIR/pending.txt" || return 1
		first=$(sub_list_node_ids | sort -n | tail -n1)
		jq -nr --argjson first "${first:-0}" 'foreach inputs as $n ($first; .+1;
			. as $id | $n | to_entries[] |
			[("ssconf_basic_" + .key + "_" + ($id|tostring)), (.value | tostring | @base64)] | @tsv)' \
			"$DIR/pending.txt" > "$DIR/new.keys"
	fi
}

sub_import_commit(){
	local key expected actual saved current restore_ok=1 touched=0
	local catalog="fss_node_order fss_node_next_id fss_node_catalog_ts fss_node_config_ts fss_data_schema
		fss_node_current fss_node_current_identity fss_node_failover_backup fss_node_failover_identity ssconf_basic_node ss_failover_s4_3"
	[ -s "$DIR/pending.txt" ] || return 0
	# Save the small set of catalog/selection keys the native append can change.
	# Node data is append-only. The shunt configuration is never in the write set.
	: > "$DIR/before" || return 1
	if [ "$SUB_STORAGE_SCHEMA" = 2 ]; then
		for key in ${catalog}; do
			dbus list "$key" > "$DIR/read" || return 1
			awk -v k="$key" 'index($0,k "=")==1 {print}' "$DIR/read" >> "$DIR/before" || return 1
		done
	fi
	# A legacy database can have orphan fields beyond its last named node.
	# Never claim a key that already exists.
	if [ "$SUB_STORAGE_SCHEMA" = 2 ]; then key=fss_node_; else key=ssconf_basic_; fi
	dbus list "$key" > "$DIR/read" || return 1
	awk -F= 'NR==FNR {split($0,a,"\t"); wanted[a[1]]=1;next} $1 in wanted {exit 1}' "$DIR/new.keys" "$DIR/read" || return 1

	SUB_FAST_APPEND=1
	SUB_FAST_APPEND_REUSE=0
	if json2skipd pending native; then
		SUB_FAST_APPEND_USED=1
		sub_after_nodes_written "$DIR/pending.txt"
		return 0
	fi
	# Roll back only values from this append. An ID conflict with a different
	# writer must not remove that writer's node or reset its selection.
	while IFS='	' read -r key expected; do
		actual=$(dbus get "$key") || { restore_ok=0; continue; }
		[ -n "$actual" ] || continue
		if [ "$SUB_STORAGE_SCHEMA" = 2 ]; then
			actual=$(printf '%s' "$actual" | base64 -d | jq -r '._identity') || continue
		else
			actual=$(printf '%s' "$actual" | base64 | tr -d '\n')
		fi
		[ "$actual" = "$expected" ] || continue
		touched=1
		dbus remove "$key" >/dev/null || restore_ok=0
	done < "$DIR/new.keys"

	if [ "$SUB_STORAGE_SCHEMA" = 2 ] && [ "$touched" = 1 ]; then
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
	local token="$1" upload="/tmp/upload/fss_import_$1.yaml" tool native="" pkg size added total ignored legacy_count
	DIR="/tmp/fss_import_$token"
	SCHEMA2_EXPORT_JSONL="$DIR/nodes.jsonl"
	SCHEMA2_RAW_JSONL="$DIR/raw.jsonl"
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
	# Only inspect storage here. Online subscription initialization also cleans up
	# legacy keys, which must survive a failed import or a duplicate-only file.
	SUB_STORAGE_SCHEMA=$(dbus get fss_data_schema) || return 1
	if [ "$SUB_STORAGE_SCHEMA" != 2 ]; then
		legacy_count=$(fss_legacy_node_count | tr -d '[:space:]') || return 1
		case "$legacy_count" in
			0) SUB_STORAGE_SCHEMA=2 ;;
			""|*[!0-9]*) return 1 ;;
			*) SUB_STORAGE_SCHEMA=1 ;;
		esac
	fi
	if [ "$SUB_STORAGE_SCHEMA" = 2 ]; then
		native=$(pick_node_tool) || { echo_date "找不到 node-tool，无法写入节点库。"; return 1; }
	fi
	sub_import_stage_append "$native" || { echo_date "导入失败：无法预检节点。"; return 1; }
	added=$(wc -l < "$DIR/pending.txt")
	total=$(jq -r '.kept_nodes' "$DIR/summary.json")
	ignored=$(jq -r '.ignored_lines + .filtered_nodes' "$DIR/summary.json")
	sub_import_commit || { echo_date "导入失败：节点写入未完成。"; return 1; }
	echo_date "本地文件导入完成：新增 $((added)) 个，跳过重复 $((total-added)) 个，忽略不支持或已过滤 $((ignored)) 个。"
)
