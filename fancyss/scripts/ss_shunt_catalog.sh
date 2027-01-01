#!/bin/sh
# Catalog events contain no credentials. Re-read the actual catalog under
# the runtime locks; do not trust an ID or a mapping supplied by a browser.
fss_catalog_bound() {
	local dir="${KSROOT:-/koolshare}/configs/fancyss/shunt-ledger"
	[ -e "$dir/state.json" ] || [ -L "$dir/state.json" ] || [ -L "$dir" ] || [ -e "$dir/catalog.pending" ]
}
fss_catalog_archived() {
	local dir="${KSROOT:-/koolshare}/configs/fancyss/shunt-ledger"
	[ ! -L "$dir" ] && [ -f "$dir/archive.json" ] && [ ! -L "$dir/archive.json" ]
}
fss_catalog_notify() (
	fss_catalog_bound || exit 0
	case "$1" in nodes|presets|rules|compact) ;; *) exit 1 ;; esac
	umask 077
	local dir="${profile_root:-/var/run/fancyss-profile}"
	[ ! -L "$dir" ] && mkdir -p "$dir" &&
		ls -ldn "$dir" | awk '$1=="drwx------" && $3==0 {ok=1}END{exit !ok}' || exit 1
	echo "$1" >"$dir/catalog.event.$$" && mv -f "$dir/catalog.event.$$" "$dir/catalog.event"
)

fss_catalog_usage() (
	local dir tool
	case "$1" in node|preset) ;; *) exit 1 ;; esac
	if fss_catalog_bound; then
		dir=$(cd -P "${KSROOT:-/koolshare}/configs/fancyss/shunt-ledger" && pwd -P) || exit 1
		tool="${KSROOT:-/koolshare}/bin/node-tool"
		jq -cn --arg kind "$1" --arg id "$2" --arg identity "${3:-}" \
			'{op:"catalog-usage",query:{kind:$kind,id:$id,identity:$identity}}' |
			"$tool" shunt-journal --output-dir "$dir" --stdin
		exit $?
	fi
	if fss_catalog_archived; then
		dir=$(cd -P "${KSROOT:-/koolshare}/configs/fancyss/shunt-ledger" && pwd -P) || exit 1
		tool="${KSROOT:-/koolshare}/bin/node-tool"
		printf '{"op":"archive-load"}\n' | "$tool" shunt-journal --output-dir "$dir" --stdin |
			jq -ce --arg kind "$1" --arg id "$2" --arg identity "${3:-}" '
			select(.ok == true) |
			def match_node: ((.node_id? // "") | tostring) == $id or ($identity != "" and (.identity? // "") == $identity);
			def side_hits($side; $p):
				if ($p | type) != "object" then []
				elif $kind == "node" then
					[($p.devices // [])[] as $d |
					 ($d.enabled != false) as $don |
					 (if ($d.default_target? | type) == "object" and ($d.default_target | match_node)
					  then {side:$side, cardId:($d.id // ""), field:"default_target", active:$don} else empty end),
					 (($d.rules // [])[] | select((.target? | type) == "object" and (.target | match_node)) |
					  {side:$side, cardId:($d.id // ""), ruleId:(.id // ""), field:"rule_target", active:($don and .enabled != false)})] +
					[($p.remaining_xray // {}) as $r |
					 (if ($r.default_target? | type) == "object" and ($r.default_target | match_node)
					  then {side:$side, cardId:"remaining_xray", field:"default_target", active:true} else empty end),
					 (($r.rules // [])[] | select((.target? | type) == "object" and (.target | match_node)) |
					  {side:$side, cardId:"remaining_xray", ruleId:(.id // ""), field:"rule_target", active:(.enabled != false)})] +
					[($p.node_groups // [])[] as $g |
					 (($g.members // [])[] | select(match_node) |
					  {side:$side, cardId:"__group__", ruleId:($g.id // ""), field:"group_member", active:true}),
					 (if ($g.selected_member? | type) == "object" and ($g.selected_member | match_node)
					  then {side:$side, cardId:"__group__", ruleId:($g.id // ""), field:"group_selected", active:true} else empty end),
					 (if ($g.fallback_target? | type) == "object" and ($g.fallback_target | match_node)
					  then {side:$side, cardId:"__group__", ruleId:($g.id // ""), field:"group_fallback", active:true} else empty end)]
				else
					[($p.devices // [])[] as $d |
					 ($d.enabled != false) as $don |
					 (($d.rules // [])[] | select(.match_type == "preset" and .preset_id == $id) |
					  {side:$side, cardId:($d.id // ""), ruleId:(.id // ""), field:"rule_preset", active:($don and .enabled != false)})] +
					[(($p.remaining_xray.rules // [])[] | select(.match_type == "preset" and .preset_id == $id) |
					  {side:$side, cardId:"remaining_xray", ruleId:(.id // ""), field:"rule_preset", active:(.enabled != false)})]
				end;
			(.appliedRev != .savedRev) as $sep |
			(side_hits("applied"; .appliedProfiles) + (if $sep then side_hits("saved"; .profiles) else [] end)) as $hits |
			{ok:true, inUse:($hits | length > 0), report:{hits:$hits, separate:$sep}}'
		exit $?
	fi
	echo '{"ok":true,"inUse":false,"legacy":true,"report":{"hits":[],"separate":false}}'
)

# This pipe is private. The unredacted catalog must never reach an admin
# response, shell argument or /tmp/upload.
fss_catalog_input() (
	local dir="${1:-${KSROOT:-/koolshare}/ss/rules_ng2}" node="${KSROOT:-/koolshare}/bin/node-tool" rev
	type fss_ruleset_revision >/dev/null 2>&1 || . "${KSROOT:-/koolshare}/scripts/ss_shunt_archive.sh" || exit 1
	rev=$(fss_ruleset_revision "$dir/meta/presets.json") || exit 1
	# The v2 archive owns custom presets. Do not inject stale legacy DBus
	# definitions during an unrelated node or DAT update.
	"$node" node2json --format json |
		jq -ces --slurpfile p "$dir/meta/presets.json" --arg rev "$rev" '
		select(length==1 and (.[0]|type=="array") and ($p|length)==1) |
		{op:"catalog-check",catalog:{
		nodes:(.[0]|map(select(((._id // .id // "") | tostring | test("^[1-9][0-9]*$"))) |
			.id=((._id // .id)|tostring)|
			.identity=((._identity//"")|tostring|gsub("^\\s+|\\s+$";""))|
			.type=(.type | if type=="number" and .>=0 and floor==. then . elif type=="string" and test("^[0-9]+$") then tonumber else 99 end)|
			del(._rev,._updated_at,.server_ip,.latency,.ping))),
		presets:($p[0]|map({id,site,ip})),rulesetRev:$rev}}'
)

# The runtime supplies txn_store, txn_host_verify and txn_host_restore.
# The saved generation may be a newer draft. It is never a launch input.
fss_catalog_finish() {
	local action="$1" proof_key="$2"
	jq -cn --arg ticket "$catalog_ticket" --arg op "catalog-$action" --arg key "$proof_key" '
		{op:$op,ticket:$ticket,verified:{key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}}' |
		txn_store >"$txn_work/catalog.result" &&
		jq -e .ok "$txn_work/catalog.result" >/dev/null
}
fss_catalog_recover() {
	local catalog_ticket key_before status
	status=$(echo '{"op":"catalog-status"}' | txn_store) || return 1
	printf '%s\n' "$status" | jq -e '.pending' >/dev/null || return 0
	catalog_ticket=$(printf '%s\n' "$status" | jq -er .ticket) || return 1
	key_before=$(txn_read state | jq -er .applied.key) || return 1
	if { type txn_host_dirty >/dev/null 2>&1 && txn_host_dirty; } || ! txn_verify applied local; then
		txn_host_restore && txn_verify applied || return 1
		! type txn_host_finish >/dev/null 2>&1 || txn_host_finish || return 1
	fi
	if printf '%s\n' "$status" | jq -e .committed >/dev/null; then
		fss_catalog_finish commit "$key_before"
	else
		fss_catalog_finish abort "$key_before"
	fi
}

# Keep the runtime verification channel available for probes. Only the
# final reply may be redirected to a caller-owned private file.
fss_catalog_reply() {
	if [ -n "$catalog_output" ]; then
		jq -ce "$@" >"$catalog_output"
	else
		jq -ce "$@"
	fi
}

fss_catalog_apply() {
	local catalog_output="${2:-}"
	local request="$1" prep="$txn_work/catalog.prep" catalog_ticket="" candidate_key="" old_key=""
	local file="$txn_work/catalog.candidate" state="" old_opts="" next_opts=""
	local catalog_precomputed=0 catalog_old_key="" catalog_candidate_key="" catalog_was_stopped=0 FSS_VERIFY_KEY=""
	local _cat_stage_ok=0 _cat_err=""
	if [ -e "$txn_dir/txn.json" ] || [ -e "$txn_dir/catalog.pending" ]; then
		! type host_record_fail >/dev/null 2>&1 || host_record_fail "配置核验" "检测到未清理的事务残留（txn.json/catalog.pending），请重试或重启路由器"
		return 1
	fi
	if grep -Fq '"catalog-prepare"' "$request" 2>/dev/null; then
		txn_store <"$request" >"$prep" 2>"$txn_work/catalog.prep.err" || {
			! type host_record_fail >/dev/null 2>&1 || host_record_fail "配置核验" "生成分流候选配置（catalog-prepare）失败" "$(head -n 1 "$txn_work/catalog.prep.err" 2>/dev/null)"
			return 1
		}
	else
		jq -ce '.op="catalog-prepare"' "$request" | txn_store >"$prep" 2>"$txn_work/catalog.prep.err" || {
			! type host_record_fail >/dev/null 2>&1 || host_record_fail "配置核验" "生成分流候选配置（catalog-prepare）失败" "$(head -n 1 "$txn_work/catalog.prep.err" 2>/dev/null)"
			return 1
		}
	fi
	IFS="$(printf '\t')" read -r state catalog_ticket candidate_key old_key old_opts next_opts <<-EOF
	$(jq -r '[(.status // ""), (.ticket // ""), (.key // ""), (.oldKey // ""), ((.oldOptions // null) | if . == null then "" else tojson end), ((.nextOptions // null) | if . == null then "" else tojson end)] | @tsv' "$prep")
	EOF
	case "$state" in
	need_full_catalog) return 2 ;;
	noop|blocked) fss_catalog_reply '{ok,status,savedRev,appliedRev,report}' "$prep"; return 0 ;;
	staged) ;;
	*)
		_cat_err=$(jq -r '.message // .error // empty' "$prep" 2>/dev/null || true)
		! type host_record_fail >/dev/null 2>&1 || host_record_fail "配置核验" "分流配置预检返回异常状态（${state:-empty}）" "$_cat_err"
		return 1 ;;
	esac
	[ -n "$catalog_ticket" ] && [ -n "$candidate_key" ] || {
		! type host_record_fail >/dev/null 2>&1 || host_record_fail "配置核验" "分流配置预检未返回有效票据或快照键"
		return 1
	}
	jq -ce .candidate "$prep" >"$file" &&
		jq -ce .preview "$prep" >"$txn_work/host.plan" &&
		printf '%s\n' "$old_opts" >"$txn_work/old.options" &&
		printf '%s\n' "$next_opts" >"$txn_work/next.options" || {
		! type host_record_fail >/dev/null 2>&1 || host_record_fail "配置核验" "写出候选配置临时文件失败（请检查 /tmp 剩余空间）"
		return 1
	}
	catalog_precomputed=1
	catalog_old_key="$old_key"
	catalog_candidate_key="$candidate_key"
	if txn_catalog_launch "$file" &&
		FSS_VERIFY_KEY="$candidate_key" txn_host_verify "$file" "${catalog_verify_mode:-full}"; then
		if [ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] && [ "${catalog_hot:-0}" != 1 ] && type echo_date >/dev/null 2>&1; then
			echo_date "📝 正在提交配置档案与运行状态..."
		fi
		if fss_catalog_finish commit "$candidate_key" 2>"$txn_work/catalog.commit.err"; then
			_cat_stage_ok=1
		else
			_cat_err=$(head -n 1 "$txn_work/catalog.commit.err" 2>/dev/null || true)
			! type host_record_fail >/dev/null 2>&1 || host_record_fail "提交配置档案" "写入分流状态档案（state.json）失败，请检查 /jffs 剩余空间或文件系统权限" "$_cat_err"
		fi
	fi
	if [ "$_cat_stage_ok" = 1 ]; then
		txn_host_finish || {
			! type host_record_fail >/dev/null 2>&1 || host_record_fail "收尾清理" "清理临时切换目录失败"
			return 1
		}
	else
		# A lost commit reply is resolved using the actual head. Never
		# roll back a generation which already won the atomic rename.
		if [ -e "$txn_dir/catalog.pending" ]; then
			if [ "${catalog_was_stopped:-0}" = 1 ] &&
				! echo '{"op":"catalog-status"}' | txn_store 2>/dev/null | jq -e '.committed == true' >/dev/null 2>&1; then
				if [ -n "${ingress:-}" ] && { [ -s /tmp/fancyss-host/active ] || { type txn_host_dirty >/dev/null 2>&1 && txn_host_dirty; }; }; then
					( FSS_HOST_VERBOSE_LOG=0; host_engine stop "$ingress" ) >/dev/null 2>&1 || :
				fi
				fss_catalog_finish abort "$old_key" >/dev/null 2>&1 || :
				return 1
			fi
			fss_catalog_recover || { fss_catalog_reply -n '{"ok":false,"status":"failed_rollback_error"}'; return; }
		elif [ "$(txn_read state|jq -er .applied.key)" != "$candidate_key" ]; then
			return 1
		fi
	fi
	fss_catalog_reply --slurpfile p "$prep" '.+{ok:(.status=="applied"),report:$p[0].report}' "$txn_work/catalog.result"
}

# Consume only while the service owner holds the writer locks. An event
# arriving after the rename stays queued, even on a failed attempt.
fss_catalog_drain() {
	local dir="${profile_root:-/var/run/fancyss-profile}" req="$txn_work/catalog.live"
	local rc=0
	if [ -f "$dir/catalog.event" ]; then
		mv "$dir/catalog.event" "$dir/catalog.processing" || return 1
	fi
	[ -f "$dir/catalog.processing" ] || return 0
	fss_catalog_input >"$req" && fss_catalog_apply "$req" "$txn_work/catalog.reply" &&
		jq -e '.ok and (.status=="applied" or .status=="noop")' "$txn_work/catalog.reply" >/dev/null || rc=1
	rm -f "$req"
	[ "$rc" = 0 ] && rm "$dir/catalog.processing"
}

fss_catalog_switch() {
	local req
	[ -n "${txn_work:-}" ] && type txn_catalog_launch >/dev/null 2>&1 || return 1
	req="$txn_work/catalog.switch"
	fss_catalog_input | jq -ce --arg a "$1" --arg b "$2" --arg c "$3" --arg d "$4" \
		'.switchMain={fromId:$a,fromIdentity:$b,toId:$c,toIdentity:$d}' >"$req" && [ -s "$req" ] &&
		fss_catalog_apply "$req" "$txn_work/catalog.reply" &&
		jq -e '.ok and .status=="applied"' "$txn_work/catalog.reply" >/dev/null
}

fss_catalog_check_rules() (
	local ledger
	ledger=$(cd -P "${KSROOT:-/koolshare}/configs/fancyss/shunt-ledger" && pwd -P) || exit 1
	fss_catalog_input "$1" | "${KSROOT:-/koolshare}/bin/node-tool" shunt-journal --output-dir "$ledger" --stdin |
		jq -es 'length==1 and .[0].ok' >/dev/null
)

# Verify again inside the writer critical section. Never let a stale page
# submit an unqualified DBus removal ahead of the reference check.
fss_catalog_delete() (
	local id="$1" identity="$2" tool="${KSROOT:-/koolshare}/bin/node-tool" out cur_node fss_cur legacy_cur enabled fo_bak fo_ident
	exec 6>/var/lock/fancyss.lock 7>/var/lock/fancyss-online-update.lock 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock || exit 1
	flock -n 6 && flock -n 7 && flock -n 8 && flock -n 9 && { fss_catalog_bound || fss_catalog_archived; } || exit 1
	[ -n "$identity" ] || exit 1
	enabled=$(dbus get ss_basic_enable 2>/dev/null || true)
	fss_cur=$(dbus get fss_node_current 2>/dev/null || true)
	legacy_cur=$(dbus get ssconf_basic_node 2>/dev/null || true)
	if [ -n "$fss_cur" ]; then
		cur_node="$fss_cur"
	else
		cur_node="$legacy_cur"
	fi
	fo_bak=$(dbus get fss_node_failover_backup 2>/dev/null || true)
	fo_ident=$(dbus get fss_node_failover_identity 2>/dev/null || true)
	if [ "$enabled" != "0" ]; then
		[ "$id" != "$cur_node" ] || exit 1
		[ "$id" != "$fo_bak" ] && [ "$identity" != "$fo_ident" ] || exit 1
		fss_catalog_usage node "$id" "$identity" | jq -es 'length==1 and .[0].ok and (.[0].inUse==false)' >/dev/null || exit 1
		"$tool" node2json --format json | jq -es --arg id "$id" --arg key "$identity" '
			length==1 and (.[0]|type=="array" and
			any(.[];(._id|tostring)==$id and ._identity==$key) and
			all(.[];(.type|tostring)!="10" or
				((.chain_relay_id|tostring)!=$id and (.chain_landing_id|tostring)!=$id and
				.chain_relay_identity!=$key and .chain_landing_identity!=$key)))' >/dev/null || exit 1
	else
		# Plugin is stopped: allow deleting any node (including saved main/shunt/group/chain-referenced nodes)
		# while still strictly verifying node existence and identity match inside the writer lock.
		"$tool" node2json --format json | jq -es --arg id "$id" --arg key "$identity" '
			length==1 and (.[0]|type=="array" and
			any(.[];(._id|tostring)==$id and ._identity==$key))' >/dev/null || exit 1
	fi
	out=$("$tool" delete-node --ids "$id" --identity "$identity") &&
		printf '%s\n' "$out" | grep -qx 'removed: 1' && {
			if [ "$id" = "$cur_node" ] || [ "$id" = "$fss_cur" ]; then
				dbus remove fss_node_current >/dev/null 2>&1 || :
				dbus remove fss_node_current_identity >/dev/null 2>&1 || :
				dbus remove ssconf_basic_node >/dev/null 2>&1 || :
			elif [ "$id" = "$legacy_cur" ]; then
				dbus remove ssconf_basic_node >/dev/null 2>&1 || :
			fi
			if [ "$enabled" = "0" ] && { [ "$id" = "$fo_bak" ] || [ "$identity" = "$fo_ident" ]; }; then
				dbus remove fss_node_failover_backup >/dev/null 2>&1 || :
				dbus remove fss_node_failover_identity >/dev/null 2>&1 || :
			fi
			rm -f "${profile_root:-/var/run/fancyss-profile}/view.cache" 2>/dev/null || :
			fss_catalog_notify nodes
		}
)
