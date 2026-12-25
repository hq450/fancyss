#!/bin/sh
# Private worker. Only a firmware-approved profile-grant can publish a
# job directory. The WS reader has no permission to invoke service actions.
umask 077
set -f
. /koolshare/scripts/ss_admin_policy.sh || exit 1
. /koolshare/scripts/ss_admin_fields.sh || exit 1
. /koolshare/scripts/ss_admin_profile.sh || exit 1
. /koolshare/scripts/ss_shunt_archive.sh || exit 1
. /koolshare/scripts/ss_shunt_bridge_host.sh || exit 1
if [ -f /koolshare/scripts/ss_shunt_host.sh ]; then
	. /koolshare/scripts/ss_shunt_host.sh || exit 1
fi

bridge_store() {
	"$profile_tool" shunt-journal --output-dir "$ledger" --stdin
}
bridge_error() {
	jq -cn --slurpfile req body --arg status "$1" --arg text "$2" '
		($req[0]|{method,requestId,baseRev,planId,candidateDigest}) +
		{ok:false,status:$status,conflict:($status=="conflict"),message:$text}'
}
bridge_receipt() {
	jq -ce --slurpfile req body '
		. + ($req[0]|{method,requestId,baseRev,planId,candidateDigest})'
}

# A stored generation includes credentials. It never crosses the view
# boundary. Project only the fields used by the profile editor.
bridge_context() {
	[ -s ts_peers ] || echo '[]' >ts_peers
	[ -s pmeta ] || echo '{}' >pmeta
	jq -ce --slurpfile plan "$2" --slurpfile lan lan --slurpfile ts ts_peers --slurpfile pmeta pmeta --slurpfile stats stats '
		.snapshot as $s | $plan[0] as $p |
		($s.nodes|map({id,identity,type,name:(.name // ("节点 "+.id)),typeName,group,shuntSupported,cfgErr,
			ss_obfs,chainNodeId,chain_relay_id,chain_landing_id,chain_relay_identity,chain_landing_identity} | with_entries(select(.value!=null)))) as $nodes |
		{ok:$p.ok,routingCompiled:$p.routingCompiled,mainMode:$s.mainMode,proxyIpv6:$s.proxyIpv6,
		nodes:$nodes,currentNode:([$nodes[]|select(.id==$s.mainId)][0]),
		presets:(($s.presets//[])+($s.customPresets//[])),rulesetRev:$s.rulesetRev,
		catalogRev:($s.catalogRev//$p.catalogRev),capabilities:$p.capabilities,limits:$p.resources.limits,
		slots:($p.slots|map(select(.port!=null)|{key:.deviceId,value:.port})|from_entries),occupiedPorts:($s.occupiedPorts//[]),
		lanDevices:($lan[0]//[]),tailscalePeers:($ts[0]//[]),presetMeta:($pmeta[0]//{}),trafficStats:($stats[0]//{})} ' "$1"
}

bridge_cache_usable() {
	[ -n "${profile_root:-}" ] && [ -d "$profile_root" ] && [ ! -L "$profile_root" ] &&
		ls -nd "$profile_root" 2>/dev/null | awk '$1=="drwx------" && $3==0{ok=1}END{exit !ok}'
}

bridge_runtime_state() {
	if bridge_runtime_ready 2>/dev/null; then
		printf 'active\n'
	else
		printf 'disabled\n'
	fi
}

bridge_lan_only() {
	bridge_collect_lan
	bridge_collect_tailscale
	bridge_collect_preset_meta
}

bridge_project_view() {
	local src="$1" compact="$2" fast="$3" catalog_only="$4" rstate="$5"
	[ -s ts_peers ] || echo '[]' >ts_peers
	[ -s pmeta ] || echo '{}' >pmeta
	if [ "$catalog_only" = 1 ]; then
		jq -ce --slurpfile req body --slurpfile lan lan --slurpfile ts ts_peers --slurpfile pmeta pmeta '
			(.payload // .) |
			{ok:true,status:"ok",method:$req[0].method,requestId:$req[0].requestId,
			 catalogOnly:true,catalogRev:.catalogRev,rulesetRev:.rulesetRev,
			 nodes:(.context.nodes // []),
			 lanDevices:($lan[0] // []),
			 tailscalePeers:($ts[0] // []),
			 presetMeta:($pmeta[0] // {}),
			 runningNodes:(if (.runningContext.nodes // []) == (.context.nodes // []) then null else (.runningContext.nodes // []) end)}' "$src"
		return $?
	fi
	jq -ce --arg rstate "$rstate" --argjson compact "$compact" --argjson fast "$fast" --slurpfile req body --slurpfile lan lan --slurpfile ts ts_peers --slurpfile pmeta pmeta --slurpfile stats stats '
		def used_ids($p; $ap; $cur; $nodes):
			([($cur.id?),
			  ($p.remaining_xray.default_target.node_id?), ($p.remaining_xray.rules[]?.target.node_id?),
			  ($p.devices[]?.default_target.node_id?), ($p.devices[]?.rules[]?.target.node_id?),
			  ($p.node_groups[]?.members[]?.node_id?), ($p.node_groups[]?.pinned_members[]?.node_id?), ($p.node_groups[]?.selected_member?.node_id?), ($p.node_groups[]?.fallback_target?.node_id?),
			  ($ap.remaining_xray.default_target.node_id?), ($ap.remaining_xray.rules[]?.target.node_id?),
			  ($ap.devices[]?.default_target.node_id?), ($ap.devices[]?.rules[]?.target.node_id?),
			  ($ap.node_groups[]?.members[]?.node_id?), ($ap.node_groups[]?.pinned_members[]?.node_id?), ($ap.node_groups[]?.selected_member?.node_id?), ($ap.node_groups[]?.fallback_target?.node_id?)]
			 | map(select(type=="string" and length>0)) | unique) as $direct |
			([($p.remaining_xray.default_target.identity?), ($p.remaining_xray.rules[]?.target.identity?),
			  ($p.devices[]?.default_target.identity?), ($p.devices[]?.rules[]?.target.identity?),
			  ($p.node_groups[]?.members[]?.identity?), ($p.node_groups[]?.pinned_members[]?.identity?), ($p.node_groups[]?.selected_member?.identity?), ($p.node_groups[]?.fallback_target?.identity?),
			  ($ap.remaining_xray.default_target.identity?), ($ap.remaining_xray.rules[]?.target.identity?),
			  ($ap.devices[]?.default_target.identity?), ($ap.devices[]?.rules[]?.target.identity?),
			  ($ap.node_groups[]?.members[]?.identity?), ($ap.node_groups[]?.pinned_members[]?.identity?), ($ap.node_groups[]?.selected_member?.identity?), ($ap.node_groups[]?.fallback_target?.identity?)]
			 | map(select(type=="string" and length>0)) | unique) as $idents |
			(($nodes // []) | map(select((.id as $id | $direct | index($id) != null) or (.identity as $k | $idents | index($k) != null)))) as $matched |
			($direct + [$matched[] | .id?, .chain_relay_id?, .chain_landing_id?, .chainNodeId?]
			 | map(select(type=="string" and length>0)) | unique);
		(.payload // .) |
		.runtimeState=(if $rstate=="disabled" then "disabled" elif .appliedRev==.savedRev then "applied" else "draft_pending" end) |
		.runningContext.lanDevices=($lan[0]//[]) | .runningContext.tailscalePeers=($ts[0]//[]) | .runningContext.presetMeta=($pmeta[0]//{}) | .runningContext.trafficStats=($stats[0]//{}) |
		.context.lanDevices=($lan[0]//[]) | .context.tailscalePeers=($ts[0]//[]) | .context.presetMeta=($pmeta[0]//{}) | .context.trafficStats=($stats[0]//{}) |
		(if $fast == 1 then
			used_ids(.profiles; .appliedProfiles; .context.currentNode; .context.nodes) as $ids |
			used_ids(.profiles; .appliedProfiles; .runningContext.currentNode; .runningContext.nodes) as $rids |
			.context.nodes |= map(select(.id as $id | $ids | index($id) != null)) |
			.runningContext.nodes |= map(select(.id as $id | $rids | index($id) != null)) |
			. + {partialCatalog:true}
		 else . end) |
		(if $compact == 1 or $fast == 1 then
			(if .appliedProfiles == .profiles then del(.appliedProfiles) + {"$appliedSame": true} else . end) |
			.context as $ctx |
			(if .runningContext == $ctx then del(.runningContext) + {"$runningSame": true}
			 elif (.runningContext|type=="object") and ($ctx|type=="object") then
				.runningContext |= (
					(if .nodes == $ctx.nodes then del(.nodes) + {"$nodesSame": true} else . end) |
					(if .presets == $ctx.presets then del(.presets) + {"$presetsSame": true} else . end) |
					(if .presetMeta == $ctx.presetMeta then del(.presetMeta) + {"$presetMetaSame": true} else . end)
				)
			 else . end)
		 else . end) |
		. + ($req[0]|{method,requestId})' "$src"
}

bridge_try_view_cache() {
	local cache="$profile_root/view.cache" asig rstate compact=0 fast=0 catalog_only=0
	[ ! -f compact ] || compact=1
	[ ! -f fast ] || fast=1
	[ ! -f catalog_only ] || catalog_only=1
	bridge_cache_usable && [ -f "$cache" ] && [ ! -L "$cache" ] || return 1
	[ -s "$ledger/state.json" ] && [ ! -L "$ledger/state.json" ] && [ -f "$ledger/archive.json" ] && [ ! -L "$ledger/archive.json" ] || return 1
	[ ! -e "$profile_root/catalog.event" ] && [ ! -e "$profile_root/catalog.processing" ] || return 1
	asig=$(fss_file_sig "$ledger/archive.json") && [ -n "$asig" ] || return 1
	bridge_live_source >catalog 2>/dev/null && [ -s catalog ] || { rm -f catalog; return 1; }
	bridge_catalog_fresh=1
	jq -e --arg ledger "$ledger" --arg asig "$asig" --slurpfile st "$ledger/state.json" --slurpfile cat catalog '
		.version==1 and .ledger==$ledger and .archiveSig==$asig and .state==$st[0] and .catalog==$cat[0] and (.payload|type=="object")
	' "$cache" >/dev/null 2>&1 || return 1
	if [ "$catalog_only" = 1 ]; then
		bridge_lan_only
		bridge_project_view "$cache" "$compact" 0 1 ""
		return $?
	elif [ "$fast" = 1 ]; then
		echo '[]' >lan && echo '[]' >ts_peers && echo '{}' >pmeta && echo '{}' >stats
	else
		bridge_telemetry || return 1
	fi
	rstate=$(bridge_runtime_state)
	bridge_project_view "$cache" "$compact" "$fast" 0 "$rstate"
}

bridge_load() {
	local same_rev=0 rstate asig cache="$profile_root/view.cache" compact=0 fast=0 catalog_only=0
	[ ! -f compact ] || compact=1
	[ ! -f fast ] || fast=1
	[ ! -f catalog_only ] || catalog_only=1
	if [ "$fast" = 1 ]; then
		echo '[]' >lan && echo '[]' >ts_peers && echo '{}' >pmeta && echo '{}' >stats
	elif [ "$catalog_only" = 1 ]; then
		bridge_lan_only
		echo '{}' >stats
	else
		bridge_telemetry || return 1
	fi
	if [ "${bridge_catalog_overlay:-0}" = 0 ] && jq -e '.appliedRev==.savedRev' archive >/dev/null 2>&1; then same_rev=1; fi
	if [ "$same_rev" = 1 ]; then
		jq -ce .snapshot applied | "$profile_tool" shunt-plan --stdin >applied.plan || [ -s applied.plan ] || return 1
		bridge_context applied applied.plan >applied.context || return 1
		cp applied.context saved.context || return 1
	else
		for side in applied saved; do
			jq -ce .snapshot "$side" | "$profile_tool" shunt-plan --stdin >"$side.plan" || [ -s "$side.plan" ] || return 1
			bridge_context "$side" "$side.plan" >"$side.context" || return 1
		done
	fi
	jq -cn --slurpfile a applied --slurpfile b saved \
		'{running:$a[0].snapshot,candidate:$b[0].snapshot,baseRev:$b[0].snapshot.profiles.rev}' |
		"$profile_tool" shunt-preview --stdin >load.preview || [ -s load.preview ] || return 1
	jq -er .catalogRev load.preview >catalog.rev || return 1
	rstate=$(bridge_runtime_state)
	jq -ce --arg catalog "$(cat catalog.rev)" --arg rstate "$rstate" --slurpfile req body --slurpfile saved saved.context --slurpfile live applied.context '
		{ok:true,status:"ok",schemaVersion:2,profiles,appliedProfiles,savedRev,appliedRev,
		 runtimeState:(if $rstate=="disabled" then "disabled" elif .appliedRev==.savedRev then "applied" else "draft_pending" end),
		 runningContext:$live[0],context:($saved[0]+{catalogRev:$catalog}),catalogRev:$catalog,rulesetRev:$saved[0].rulesetRev}
		 + ($req[0]|{method,requestId})' archive >view.raw || return 1
	if [ "${bridge_catalog_overlay:-0}" = 0 ] && [ -s "$ledger/state.json" ] && [ -s catalog ] && bridge_cache_usable; then
		asig=$(fss_file_sig "$ledger/archive.json" 2>/dev/null) || asig=""
		if [ -n "$asig" ]; then
			jq -cn --arg ledger "$ledger" --arg asig "$asig" --slurpfile st "$ledger/state.json" --slurpfile cat catalog --slurpfile p view.raw '
				{version:1,ledger:$ledger,archiveSig:$asig,state:$st[0],catalog:$cat[0],
				 payload:($p[0] | del(.method,.requestId,.runtimeState) |
				   .runningContext.lanDevices=[] | .runningContext.tailscalePeers=[] | .runningContext.presetMeta={} | .runningContext.trafficStats={} |
				   .context.lanDevices=[] | .context.tailscalePeers=[] | .context.presetMeta={} | .context.trafficStats={})}
			' >"$cache.tmp.$$" 2>/dev/null && mv -f "$cache.tmp.$$" "$cache" 2>/dev/null || rm -f "$cache.tmp.$$" 2>/dev/null
		fi
	fi
	if [ "$compact" = 1 ] || [ "$fast" = 1 ] || [ "$catalog_only" = 1 ]; then
		bridge_project_view view.raw "$compact" "$fast" "$catalog_only" "$rstate"
	else
		cat view.raw
	fi
}

bridge_plan() {
	jq -cen --slurpfile a applied --slurpfile b saved --slurpfile req body '
		{baseRev:$req[0].baseRev,running:$a[0].snapshot,
		 candidate:($b[0].snapshot|.profiles=$req[0].profiles)}' >pair || return 1
	"$profile_tool" shunt-preview --stdin <pair >preview || [ -s preview ] || return 1
	# Keep B07's native confirmation private. Bind the external plan ID
	# to all five groups of page settings, excluding telemetry.
	local native external page
	native=$(jq -r '.planId//empty' preview) || return 1
	page=$(bridge_page_signature) && fss_profile_hash "$page" || return 1
	external=$(printf '%s\n%s' "$native" "$page" | "$profile_tool" shunt-digest --stdin) &&
		fss_profile_hash "$external" || return 1
	external="sha256:$external"
	if [ "$method" = planChanges ]; then
		jq -ce --arg external "$external" --slurpfile req body '
			{ok,status,baseRev,planId:(if .planId then $external else null end),candidateDigest,catalogRev,rulesetRev,tier,tierLabel,needsRestart,
			 mayInterruptConnections,affectedDevices,changedServices,changedRuleCount,errors,warnings,risks,hasAnyDiff,
			 quota:(.quota|.rules=.logicalRules),appliedRev:(.confirmation.appliedRev // .runningPlan.profileRev)}
			 + ($req[0]|{method,requestId})' preview
		return $?
	fi
	jq -e --arg external "$external" --slurpfile req body '.ok and .confirmation!=null and $external==$req[0].planId and
		.candidateDigest==$req[0].candidateDigest and .baseRev==$req[0].baseRev' preview >/dev/null || return 2
}

bridge_sync_stopped_main_exit() {
	! bridge_runtime_ready || return 0
	# Only project main_target / node_groups onto appliedProfiles when stopped AND
	# this saveProfiles actually modified main_target/node_groups (or only those differ
	# from appliedProfiles while devices/remaining_xray stayed unchanged).
	jq -en --slurpfile prev archive --slurpfile req body '
		($prev[0].profiles) as $ps |
		($prev[0].appliedProfiles // null) as $pa |
		($req[0].profiles) as $in |
		$pa != null and (
			(($in.main_target // null) != ($ps.main_target // null)) or
			(($in.node_groups // []) != ($ps.node_groups // [])) or
			(
				(($in.devices // []) == ($ps.devices // [])) and
				(($in.remaining_xray // {}) == ($ps.remaining_xray // {})) and
				(
					(($in.main_target // null) != ($pa.main_target // null)) or
					(($in.node_groups // []) != ($pa.node_groups // []))
				)
			)
		)
	' >/dev/null 2>&1 || return 0

	echo '{"op":"archive-load"}' | bridge_store >sync.archive || return 0
	jq -e '.ok == true and .appliedProfiles != null' sync.archive >/dev/null 2>&1 || return 0

	# Project ONLY main_target and node_groups onto appliedProfiles; preserve any old
	# applied group still referenced by applied devices/remaining_xray rules, and never
	# leak draft devices/remaining_xray/customPresets into appliedProfiles.
	jq -ce '
		(.appliedProfiles) as $ap |
		(.profiles) as $sp |
		([
			($ap.remaining_xray.default_target? | select(type=="object" and .kind=="group") | .group_id?),
			($ap.remaining_xray.rules[]?.target? | select(type=="object" and .kind=="group") | .group_id?),
			($ap.devices[]?.default_target? | select(type=="object" and .kind=="group") | .group_id?),
			($ap.devices[]?.rules[]?.target? | select(type=="object" and .kind=="group") | .group_id?)
		] | map(select(type=="string" and length>0)) | unique) as $ref_ids |
		($sp.node_groups // []) as $new_groups |
		($new_groups | map({key:.id, value:true}) | from_entries) as $new_by_id |
		(($ap.node_groups // []) | map(select(.id as $gid | (($ref_ids | index($gid)) != null) and ($new_by_id[$gid] != true)))) as $keep_old |
		($ap
			| .node_groups = ($new_groups + $keep_old)
			| (if ($sp.main_target // null) != null then .main_target = $sp.main_target else del(.main_target) end)
			| (if ($sp.updated_at // null) != null then .updated_at = $sp.updated_at else . end)
		)
	' sync.archive >sync.applied 2>/dev/null || return 0

	# Validate the projected appliedProfiles against current catalog before persisting.
	jq -cen --slurpfile base saved --slurpfile ap sync.applied --slurpfile ar sync.archive '
		$base[0].snapshot | .profiles = $ap[0] | .customPresets = ($ar[0].appliedCustomPresets // $ar[0].customPresets // [])
	' >sync.plan.in 2>/dev/null || return 0
	"$profile_tool" shunt-plan --stdin <sync.plan.in >sync.plan.out 2>/dev/null || return 0
	jq -e '.ok == true' sync.plan.out >/dev/null 2>&1 || return 0

	jq -ce --slurpfile ap sync.applied '
		{
			op: "archive-normalize",
			baseRev: .savedRev,
			profiles: .profiles,
			appliedProfiles: $ap[0],
			customPresets: (.customPresets // []),
			appliedCustomPresets: (.appliedCustomPresets // .customPresets // [])
		}
	' sync.archive >sync.norm.req 2>/dev/null || return 0
	bridge_store <sync.norm.req >sync.norm.res 2>/dev/null || return 0
	jq -e '.ok == true and .status == "normalized"' sync.norm.res >/dev/null 2>&1 || return 0

	# If there is no unrelated pending Advanced Shunt draft (devices/remaining_xray/customPresets
	# match), align appliedRev == savedRev via archive-discard so enabling the plugin later does
	# not show a ghost draft_pending banner.
	if jq -e --slurpfile ap sync.applied '
		((.profiles | del(.rev, .updated_at)) == ($ap[0] | del(.rev, .updated_at))) and
		((.customPresets // []) == (.appliedCustomPresets // .customPresets // []))
	' sync.archive >/dev/null 2>&1; then
		jq -ce '{op:"archive-discard", baseRev:.savedRev}' sync.archive | bridge_store >sync.disc.res 2>/dev/null || :
		if jq -e '.ok == true and .status == "discarded"' sync.disc.res >/dev/null 2>&1; then
			jq -ce '{ok:true, status:"saved", savedRev, appliedRev, appliedMainSynced:true}' sync.disc.res >saved.result.next 2>/dev/null &&
				mv saved.result.next saved.result
			return 0
		fi
	fi

	jq -ce '. + {appliedMainSynced:true}' saved.result >saved.result.next 2>/dev/null &&
		mv saved.result.next saved.result
	return 0
}

bridge_locked() {
	if [ "$method" = overrideGroup ] || [ "$method" = probeGroups ]; then bridge_group_live_op; return; fi
	local rc=0 bridge_catalog_fresh=0 bridge_applied_loaded=0 bridge_saved_unchanged=0 bridge_catalog_overlay=0
	if [ ! -d "$ledger" ]; then bridge_error not_initialized "设备还没有高级分流档案。"; return; fi
	if [ -s "$ledger/ingress" ] && [ -s "$ledger/txn.json" ];then
		host_recover_locked || { bridge_error failed "上次操作尚未恢复，已保留运行版和草稿。";return; }
		! bridge_cache_usable || rm -f "$profile_root/view.cache" 2>/dev/null || :
		# Never let a mutation submitted against a partially switched runtime
		# also apply or discard the recovered draft in this request.
		case "$method" in
		loadProfiles|planChanges) ;;
		*) bridge_error conflict "已恢复上次确认的运行版，草稿已保留。请刷新后重新预览。";return ;;
		esac
	fi
	if [ "$method" = loadProfiles ] && bridge_try_view_cache; then
		return 0
	fi
	case "$method" in
	saveProfiles|discardDraft|applyChanges|savePreset|deletePreset)
		! bridge_cache_usable || rm -f "$profile_root/view.cache" 2>/dev/null || : ;;
	esac
	echo '{"op":"archive-load"}' | bridge_store >archive || return 1
	local ar_ok ar_status ar_base_ok ar_same_rev
	read -r ar_ok ar_status ar_base_ok ar_same_rev <<-EOF
	$(jq -r --slurpfile r body '[(.ok==true), (.status//""), (.savedRev==$r[0].baseRev), (.appliedRev==.savedRev)] | @tsv' archive)
	EOF
	if [ "$ar_ok" != true ]; then
		case "$ar_status" in
		missing) bridge_error not_initialized "等待初始化。" ;;
		corrupted|future_schema) bridge_error "$ar_status" "档案受保护，请检查原件。" ;;
		*) bridge_error error "档案不可用或存在待恢复事务。" ;;
		esac
		return
	fi
	if [ "$method" != loadProfiles ] && [ "$ar_base_ok" != true ]; then
		bridge_error conflict "另一页面已更新档案，请重新读取。";return
	fi
	case "$method" in
	readPreset|savePreset|deletePreset)
		. /koolshare/scripts/ss_shunt_presets.sh || return 1
		extra_request || bridge_error failed "定制规则操作失败，请刷新档案后重试。"
		return ;;
	esac
	if [ "$method" = discardDraft ]; then
		jq -ce '{op:"archive-discard",baseRev}' body | bridge_store >discard.result || return 1
		if jq -e '.ok and .status=="discarded"' discard.result >/dev/null 2>&1 && type host_sync_applied_rev >/dev/null 2>&1; then
			host_sync_applied_rev >/dev/null 2>&1 || :
		fi
		jq -ce '{ok,status,savedRev,appliedRev,conflict:(.status=="conflict")}' discard.result | bridge_receipt
		return $?
	fi
	if [ ! -s "$ledger/state.json" ];then
		if ! type host_prepare >/dev/null 2>&1;then bridge_unattached;return;fi
		host_prepare &&
			jq -ce '{snapshot:.}' initial >applied &&
			jq -ce --slurpfile a archive '{snapshot:(. + {profiles:$a[0].profiles,customPresets:$a[0].customPresets})}' initial >saved || return 1
		if [ "$method" = loadProfiles ] && ! jq -e '.mainId!=""' initial >/dev/null;then
			jq -cn --slurpfile s initial --slurpfile a archive --slurpfile r body '
				$a[0] as $ar | $s[0] as $src |
				{nodes:[],currentNode:null,presets:($src.presets+$ar.customPresets),
				 mainMode:$src.mainMode,proxyIpv6:$src.proxyIpv6,capabilities:$src.capabilities,
				 rulesetRev:$src.rulesetRev,catalogRev:"empty",slots:{},occupiedPorts:[],lanDevices:[]} as $ctx |
				{method:"loadProfiles",requestId:$r[0].requestId,ok:true,status:"ok",schemaVersion:2,profiles:$ar.profiles,
				 appliedProfiles:$src.profiles,savedRev:$ar.savedRev,appliedRev:$src.profiles.rev,
				 runtimeState:"disabled",context:$ctx,runningContext:($ctx+{awaitingNode:true}),rulesetRev:$src.rulesetRev,catalogRev:"empty"}'
			return
		fi
	else
		if [ "$ar_same_rev" = true ]; then
			echo '{"op":"load","side":"applied"}' | bridge_store >applied && cp applied saved || return 1
		else
			echo '{"op":"load","side":"applied"}' | bridge_store >applied &&
				echo '{"op":"load","side":"saved"}' | bridge_store >saved || return 1
		fi
		bridge_applied_loaded=1
		if ! bridge_refresh; then
			if type host_prepare >/dev/null 2>&1 && host_prepare &&
				jq -ce --slurpfile cur saved '
					($cur[0].snapshot.mainId // "") as $oldMain |
					([.nodes[]? | select(.id == $oldMain)] | length > 0) as $keepMain |
					{nodes,presets,rulesetRev,mainMode,proxyIpv6,capabilities,xrayLists} +
					(if $keepMain then {} else {mainId} end)
				' initial >overlay &&
				jq -ce --slurpfile ov overlay '.snapshot = ((.snapshot | del(.catalogRev)) + $ov[0])' saved >saved.live &&
				mv saved.live saved; then
				bridge_catalog_overlay=1
			else
				bridge_error conflict "节点、规则库或运行环境已变更，请刷新后重试。"; return
			fi
		fi
	fi
	if [ "$method" = loadProfiles ]; then bridge_load;return $?;fi
	bridge_plan || rc=$?
	case "$rc" in
	2) bridge_error conflict "原预览已失效，请重新预览。"; return ;;
	0) ;;
	*) return 1 ;;
	esac
	[ "$method" != planChanges ] || return 0
	if [ "$method" = applyChanges ] && ! bridge_runtime_ready; then
		bridge_error failed "插件未运行，请先暂存分流配置，启用后再应用。";return
	fi
	if [ "$method" = saveProfiles ] || [ "$bridge_catalog_overlay" = 1 ] || ! jq -e --slurpfile r body '.profiles==$r[0].profiles' archive >/dev/null; then
		if [ "$bridge_catalog_overlay" = 1 ] && [ -s overlay ]; then
			jq -ce --slurpfile ov overlay '{op:"archive-save",baseRev,profiles:(.profiles|.rev+=1),catalog:$ov[0]}' body | bridge_store >saved.result || return 1
		else
			jq -ce '{op:"archive-save",baseRev,profiles:(.profiles|.rev+=1)}' body | bridge_store >saved.result || return 1
		fi
		if ! jq -e '.ok and .status=="saved"' saved.result >/dev/null;then
			bridge_error conflict "保存版本冲突或候选不可用。";return
		fi
		if [ "$method" = saveProfiles ]; then
			bridge_sync_stopped_main_exit
			jq -ce '{ok,status,savedRev,appliedRev} + (if .appliedMainSynced == true then {appliedMainSynced:true} else {} end)' saved.result | bridge_receipt
			return $?
		fi
	elif [ "$bridge_applied_loaded" = 1 ]; then
		bridge_saved_unchanged=1
	fi
	# B24 rechecks the new internal revision. Preserve the browser's
	# original pre-save confirmation separately in the external receipt.
	bridge_runtime_apply || return 1
	if [ "$bridge_catalog_overlay" = 1 ] && jq -e '.ok and .done and (.status=="applied" or .status=="noop")' runtime.result >/dev/null 2>&1; then
		rm -f "$profile_root/catalog.event" "$profile_root/catalog.processing" "$profile_root/view.cache" 2>/dev/null || :
	fi
	if [ -d "$ledger/extra" ] && jq -e '.ok and .done' runtime.result >/dev/null;then
		. /koolshare/scripts/ss_shunt_presets.sh && extra_gc "$ledger" || :
	fi
	jq -ce --arg id "$rid" 'select(.requestId==$id and .done==true and
		(.status|IN("applied","noop","conflict","failed","failed_rolled_back","failed_rollback_error"))) |
		{ok,status,savedRev,appliedRev,tier,affectedServices,message,recovery,execution,elapsedMs}' runtime.result | bridge_receipt
}

bridge_status() {
	local owner kind
	[ -f "$receipt/owner" ] && read -r owner <"$receipt/owner" &&
		[ "$owner" = "$actor" ] && read -r kind <"$receipt/method" && [ "$kind" = applyChanges ] ||
		{ bridge_error denied "未找到本会话的应用请求。";return; }
	if [ -s "$receipt/result" ]; then
		jq -ce --arg id "$rid" 'select(.requestId==$id and .method=="applyChanges") |
			{ok:true,method:"getApplyStatus",requestId:$id,done:true,result:.}' "$receipt/result"
	else
		jq -cn --arg id "$rid" '{ok:true,method:"getApplyStatus",requestId:$id,done:false,stage:"applying"}'
	fi
}

bridge_group_live_op() {
	local xapi=/koolshare/bin/xapi-tool slot="" core="" bal_csv="" gid="" tgt="" obs=""
	[ -x "$xapi" ] || { bridge_error failed "xapi-tool 不可用。"; return; }
	if [ -f /tmp/fancyss-host/active ]; then
		read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
		case "$slot" in a|b) core="/tmp/fancyss-host/$slot/core.json" ;; esac
	fi
	if [ -s "$core" ]; then
		bal_csv=$(jq -r '(.balancers // []) | join(",")' "$core" 2>/dev/null || true)
	fi
	if [ "$method" = overrideGroup ]; then
		read -r gid tgt <<-EOF
		$(jq -r '[(.groupId // ""), (.targetTag // "")] | @tsv' body 2>/dev/null)
		EOF
		fss_profile_id "$gid" || { bridge_error failed "节点分组 ID 无效。"; return; }
		case "$tgt" in
		""|proxy[0-9]*) ;;
		*) bridge_error failed "目标出站标签无效。"; return ;;
		esac
		if ! "$xapi" routing-override-balancer-target --balancer-tag "bal_$gid" --target "$tgt" --server 127.0.0.1:10085 >/dev/null 2>&1; then
			bridge_error failed "无法锁定出站，请确认该分组已应用且 Xray 正在运行。"; return
		fi
		obs=$("$xapi" observatory-status --server 127.0.0.1:10085 --balancers "${bal_csv:-bal_$gid}" 2>/dev/null || echo '{"outbounds":[],"balancers":{}}')
		jq -cn --arg id "$rid" --arg gid "$gid" --arg tgt "$tgt" --argjson obs "$obs" \
			'{ok:true,status:"ok",method:"overrideGroup",requestId:$id,groupId:$gid,targetTag:$tgt,observatory:$obs}'
		return
	fi
	if [ "$method" = probeGroups ]; then
		if [ -n "$bal_csv" ]; then
			obs=$("$xapi" observatory-probe --server 127.0.0.1:10085 --balancers "$bal_csv" 2>/dev/null) || {
				bridge_error failed "立即复测失败，请确认存在已生效的节点分组。"; return
			}
		else
			obs=$("$xapi" observatory-probe --server 127.0.0.1:10085 2>/dev/null) || {
				bridge_error failed "立即复测失败，请确认 Xray 探活服务已启用。"; return
			}
		fi
		jq -cn --arg id "$rid" --argjson obs "$obs" \
			'{ok:true,status:"ok",method:"probeGroups",requestId:$id,observatory:$obs}'
		return
	fi
}

bridge_execute() (
	local prior signature
	if [ "$method" = getApplyStatus ]; then bridge_status;return;fi
	if [ "$method" = overrideGroup ] || [ "$method" = probeGroups ]; then bridge_group_live_op;return;fi
	case "$method" in
	planChanges|saveProfiles|applyChanges)
		if [ -s "$ledger/archive.json" ] && jq -e '.data.origin=="native"' "$ledger/archive.json" >/dev/null &&
			! jq -e 'all(.profiles|(.devices[],.remaining_xray)|.rules[];
				.match_type!="custom" and ((.custom_domains//[])+(.custom_ips//[])|length)==0)' body >/dev/null;then
			bridge_error failed "请先在定制规则中建立集合，再选择集合及出口。";return
		fi ;;
	esac
	exec 4>"$profile_root/serialize" && flock -x 4 || exit 1
	if [ "$method" != loadProfiles ] && [ "$method" != readPreset ] && [ "$method" != planChanges ]; then
		signature=$(jq -er .intent meta) || exit 1
		if [ -e "$receipt" ]; then
			read -r prior <"$receipt/owner" && [ "$prior" = "$actor" ] &&
				read -r prior <"$receipt/intent" && [ "$prior" = "$signature" ] ||
				{ bridge_error conflict "请求编号已被使用。";return; }
			[ -s "$receipt/result" ] && cat "$receipt/result" || bridge_error failed "请查询原请求状态。"
			return
		fi
		# Bound the number of retained IDs even for a very busy session.
		set +f
		set -- "$profile_root"/r-*
		set -f
		[ "$#" -lt 256 ] || { bridge_error failed "回执数量达到上限，请稍后重试。";return; }
		mkdir "$receipt" && echo "$actor" >"$receipt/owner" && echo "$signature" >"$receipt/intent" &&
			echo "$method" >"$receipt/method" && profile_clock && echo "$profile_now" >"$receipt/time" || exit 1
	fi
	bridge_host_call >reply && jq -e --arg method "$method" --arg id "$rid" \
		'.method==$method and .requestId==$id and (.ok|type=="boolean")' reply >/dev/null ||
		bridge_error failed "未取得有效回执，请检查运行状态。" >reply || exit 1
	if [ "$method" != loadProfiles ] && [ "$method" != readPreset ] && [ "$method" != planChanges ]; then
		cp reply "$receipt/next" && mv "$receipt/next" "$receipt/result" || exit 1
	fi
	cat reply
)

[ "$#" = 1 ] && fss_admin_token "$1" || exit 1
job=$profile_root/job-$1
cd "$job" && [ ! -L "$job" ] && read -r actor <owner && fss_profile_hash "$actor" || exit 1
read -r rid method <<-EOF
$(jq -er '[.requestId, .method] | @tsv' meta)
EOF
[ -n "$rid" ] && [ -n "$method" ] && fss_profile_id "$rid" && fss_profile_method "$method" || exit 1
receipt=$profile_root/r-$rid
bridge_execute >out && [ -s out ] && mv out result || bridge_error failed "执行未完成。" >result || exit 1
# Only the response and a bounded, session-bound receipt survive execution.
rm -f source lists adoption initial candidate initial.plan initial.preview bridges caps dns.settings white_domain white_ip black_domain black_ip seed first head \
	old next restore old.options next.options host.facts execution host.plan confirmed.host proof result.tmp catalog catalog.rev target applied saved archive body pair preview confirmed saved.result discard.result runtime.result lan stats view.raw \
	applied.context saved.context applied.plan saved.plan reply meta owner session expected checked time addr compact fast catalog_only overlay saved.live load.preview
rm -rf compiled decoded
rm -f prior item text extra.keep legacy.rows legacy.part legacy.db legacy.raw legacy.nodes sync.archive sync.applied sync.plan.in sync.plan.out sync.norm.req sync.norm.res sync.disc.res saved.result.next
: >done
i=0
while [ -d "$job" ] && [ "$i" -lt 30 ];do sleep 1;i=$((i+1));done
rm -rf "$job"
