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
		{ok:$p.ok,routingCompiled:$p.routingCompiled,mainMode:$s.mainMode,proxyIpv6:$s.proxyIpv6,routerProxy:($s.capabilities.routerProxy // false),dnsHijack:($s.capabilities.dnsHijack // 1),sniffOverride:($s.capabilities.sniffOverride // true),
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

# Mirror committed main_target kind ('main' or group_id) to DBus so AccountSettingsApp
# can render physical/virtual nodes immediately on page refresh without waiting for loadProfiles.
bridge_sync_main_group_dbus() {
	local src="$1" rstate="$2" want="" cur=""
	type dbus >/dev/null 2>&1 || return 0
	[ -s "$src" ] || return 0
	want=$(jq -r --arg rstate "$rstate" '
		(.payload // .) |
		(if $rstate == "disabled" then .profiles.main_target
		 elif (.appliedProfiles | type) == "object" then .appliedProfiles.main_target
		 else .profiles.main_target end) as $mt |
		if ($mt | type) == "object" and $mt.kind == "group" and (($mt.group_id // "") | length) > 0
		then $mt.group_id else "main" end
	' "$src" 2>/dev/null) || return 0
	[ -n "$want" ] || return 0
	cur=$(dbus get fss_data_main_group 2>/dev/null || true)
	[ "$cur" = "$want" ] || dbus set fss_data_main_group="$want" >/dev/null 2>&1 || :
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
			  ($p.node_groups[]?.members[]?.node_id?), ($p.node_groups[]?.selected_member?.node_id?), ($p.node_groups[]?.fallback_target?.node_id?),
			  ($ap.remaining_xray.default_target.node_id?), ($ap.remaining_xray.rules[]?.target.node_id?),
			  ($ap.devices[]?.default_target.node_id?), ($ap.devices[]?.rules[]?.target.node_id?),
			  ($ap.node_groups[]?.members[]?.node_id?), ($ap.node_groups[]?.selected_member?.node_id?), ($ap.node_groups[]?.fallback_target?.node_id?)]
			 | map(select(type=="string" and length>0)) | unique) as $direct |
			([($p.remaining_xray.default_target.identity?), ($p.remaining_xray.rules[]?.target.identity?),
			  ($p.devices[]?.default_target.identity?), ($p.devices[]?.rules[]?.target.identity?),
			  ($p.node_groups[]?.members[]?.identity?), ($p.node_groups[]?.selected_member?.identity?), ($p.node_groups[]?.fallback_target?.identity?),
			  ($ap.remaining_xray.default_target.identity?), ($ap.remaining_xray.rules[]?.target.identity?),
			  ($ap.devices[]?.default_target.identity?), ($ap.devices[]?.rules[]?.target.identity?),
			  ($ap.node_groups[]?.members[]?.identity?), ($ap.node_groups[]?.selected_member?.identity?), ($ap.node_groups[]?.fallback_target?.identity?)]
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
	bridge_sync_main_group_dbus "$cache" "$rstate"
	bridge_project_view "$cache" "$compact" "$fast" 0 "$rstate"
}

bridge_pick_fallback_main_id() {
	jq -r '
		(.nodes // []) as $ns |
		if ($ns | length) == 0 then ""
		else
			([$ns[] | select(((.type // 0) | tostring) != "6" and ((.name // "") | test("剩余|到期|过期|套餐|官网|网址|重置|Traffic|Expire|Sync"; "i") | not))][0].id // $ns[0].id // "")
		end
	' "$1" 2>/dev/null || true
}

bridge_emit_empty_load() {
	if [ -f catalog_only ]; then
		jq -cn --slurpfile s initial --slurpfile r body '
			{ok:true,status:"ok",method:"loadProfiles",requestId:$r[0].requestId,
			 catalogOnly:true,catalogRev:"empty",rulesetRev:$s[0].rulesetRev,
			 nodes:[],lanDevices:[],tailscalePeers:[],presetMeta:{},runningNodes:null}'
	else
		jq -cn --slurpfile s initial --slurpfile a archive --slurpfile r body '
			$a[0] as $ar | $s[0] as $src |
			{nodes:[],currentNode:null,presets:($src.presets+$ar.customPresets),
			 mainMode:$src.mainMode,proxyIpv6:$src.proxyIpv6,routerProxy:($src.capabilities.routerProxy // false),dnsHijack:($src.capabilities.dnsHijack // 1),sniffOverride:($src.capabilities.sniffOverride // true),capabilities:($src.capabilities | if .localSocks then .localSocks |= del(.pass) else . end),
			 rulesetRev:$src.rulesetRev,catalogRev:"empty",slots:{},occupiedPorts:[],lanDevices:[]} as $ctx |
			{method:"loadProfiles",requestId:$r[0].requestId,ok:true,status:"ok",schemaVersion:2,profiles:$ar.profiles,
			 appliedProfiles:$src.profiles,savedRev:$ar.savedRev,appliedRev:$src.profiles.rev,
			 runtimeState:"disabled",context:$ctx,runningContext:($ctx+{awaitingNode:true}),rulesetRev:$src.rulesetRev,catalogRev:"empty"}'
	fi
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
	jq -ce --arg catalog "$(cat catalog.rev)" --arg rstate "$rstate" --argjson awaiting "${bridge_awaiting_main:-0}" \
		--slurpfile req body --slurpfile saved saved.context --slurpfile live applied.context '
		($saved[0] + {catalogRev:$catalog} | if $awaiting == 1 then .currentNode = null else . end) as $sctx |
		($live[0]
			| if $rstate == "disabled" then .ok = true | .routingCompiled = true else . end
			| if $awaiting == 1 then .nodes = [] | .currentNode = null | .awaitingNode = true else . end) as $lctx |
		{ok:true,status:"ok",schemaVersion:2,profiles,appliedProfiles,savedRev,appliedRev,
		 runtimeState:(if $rstate=="disabled" then "disabled" elif .appliedRev==.savedRev then "applied" else "draft_pending" end),
		 runningContext:$lctx,context:$sctx,catalogRev:$catalog,rulesetRev:$saved[0].rulesetRev}
		 + ($req[0]|{method,requestId})' archive >view.raw || return 1
	[ "$catalog_only" = 1 ] || bridge_sync_main_group_dbus view.raw "$rstate"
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
	bridge_stopped_running_blocked=0
	bridge_vnode_draft_only=0
	bridge_partial_draft_only=0
	bridge_need_cold_restart=0
	if bridge_runtime_ready 2>/dev/null && bridge_runtime_inactive 2>/dev/null; then
		bridge_need_cold_restart=1
	fi
	jq -cen --slurpfile a applied --slurpfile b saved --slurpfile req body '
		{baseRev:$req[0].baseRev,running:$a[0].snapshot,
		 candidate:($b[0].snapshot | .profiles=$req[0].profiles |
		   if ($req[0].mainNodeId // "") != "" then .mainId=$req[0].mainNodeId else . end)}' >pair || return 1
	"$profile_tool" shunt-preview --stdin <pair >preview || [ -s preview ] || return 1
	# When the service is stopped or suspended, an outdated appliedProfiles (e.g. a node deleted
	# by a subscription refresh or manual edit) must not deadlock the user from saving or applying
	# a valid repaired candidate. Only recover when candidatePlan compiles cleanly with zero errors
	# and running_blocked is the sole error.
	if { ! bridge_runtime_ready 2>/dev/null || [ "$bridge_need_cold_restart" = 1 ]; } &&
		jq -e '.ok != true and .conflict != true and .candidatePlan.ok == true and .candidatePlan.routingCompiled == true and ((.errors // []) | length > 0) and ([(.errors // [])[] | select(.code != "running_blocked")] | length == 0)' preview >/dev/null 2>&1; then
		bridge_stopped_running_blocked=1
		jq -cen --slurpfile a applied --slurpfile b saved --slurpfile req body '
			($b[0].snapshot | .profiles = $req[0].profiles |
			  if ($req[0].mainNodeId // "") != "" then .mainId = $req[0].mainNodeId else . end) as $cand |
			($a[0].snapshot.profiles.rev // $req[0].baseRev) as $arev |
			{baseRev:$req[0].baseRev,
			 running:($cand | .profiles.rev = $arev),
			 candidate:$cand}' >pair || return 1
		"$profile_tool" shunt-preview --stdin <pair >preview || [ -s preview ] || return 1
	elif [ "$method" != applyChanges ] &&
		jq -e '
			.ok != true and .conflict != true and
			((.errors // []) | length > 0) and
			any((.errors // [])[];
				.code == "missing" or .code == "group_empty" or .code == "group_fallback_missing" or
				.code == "main_group_missing" or .code == "main_unavailable" or
				.code == "chain_endpoint" or .code == "unsupported_node" or .code == "unresolved_preset"
			) and
			all((.errors // [])[];
				.code == "missing" or .code == "group_empty" or .code == "group_fallback_missing" or
				.code == "main_group_missing" or .code == "main_unavailable" or
				.code == "chain_endpoint" or .code == "unsupported_node" or .code == "unresolved_preset" or
				.code == "routing_unresolved" or .code == "running_blocked"
			)
		' preview >/dev/null 2>&1; then
		# Allow step-by-step repair via draft save (both in Virtual Nodes and Advanced Shunt)
		# whenever the ONLY validation errors are recoverable broken references (deleted/changed
		# nodes, empty virtual nodes, missing group fallback, or missing presets). Never allow
		# partial drafts on applyChanges, and validate structural/quota/slot constraints via a
		# shadow preview that masks only the explicitly reported broken references.
		cp preview preview.orig || return 1
		jq -cen --slurpfile a applied --slurpfile b saved --slurpfile req body --slurpfile orig preview.orig '
			($orig[0].errors // []) as $errs |
			([$errs[] | select(.code == "group_empty" or .code == "main_group_missing") | (.deviceId // "")] | map(select(length > 0)) | unique) as $drop_groups |
			([$errs[] | select(.code == "group_fallback_missing") | (.deviceId // "")] | map(select(length > 0)) | unique) as $bad_fb_groups |
			([$errs[] | select(.code == "missing" or .code == "chain_endpoint" or .code == "unsupported_node") | {d:(.deviceId // ""), r:(.ruleId // "")}]) as $bad_targets |
			([$errs[] | select(.code == "unresolved_preset") | {d:(.deviceId // ""), r:(.ruleId // "")}]) as $bad_presets |
			(any($errs[]; .code == "main_unavailable" or (.deviceId == "__main__" and (.code == "missing" or .code == "chain_endpoint" or .code == "unsupported_node")))) as $bad_main |
			def is_bad_target($dev; $rid):
				any($bad_targets[]; .d == $dev and .r == $rid);
			def is_bad_preset($dev; $rid):
				any($bad_presets[]; .d == $dev and .r == $rid);
			def sanitize_target($dev; $rid):
				if type != "object" then .
				elif .kind == "group" and ((.group_id // "") as $gid | ($drop_groups | index($gid)) != null) then {kind:"direct"}
				elif .kind == "node" and is_bad_target($dev; $rid) then {kind:"direct"}
				else . end;
			def sanitize_tree($dev):
				if type == "object" then
					(if has("default_target") then .default_target |= sanitize_target($dev; "__default__") else . end) |
					(if (.rules | type) == "array" then .rules |= map(
						. as $rule | ($rule.id // "") as $rid |
						(if has("target") then .target |= sanitize_target($dev; $rid) else . end) |
						(if is_bad_preset($dev; $rid) then .enabled = false else . end)
					) else . end)
				else . end;
			($b[0].snapshot.nodes // []) as $nodes |
			([$nodes[] | select((.shuntSupported // true) != false and ((.type // 0) | tostring) != "10" and ((.type // 0) | tostring) != "6")][0].id // $nodes[0].id // "") as $fallback_main |
			($req[0].profiles
				| (if (.default_gate | type) == "object" and .default_gate.ingress_mode == "all" then .default_gate.ingress_mode = "chnroute" else . end)
				| (if (.node_groups | type) == "array" then
					.node_groups |= (
						map(select((.id // "") as $gid | ($drop_groups | index($gid)) == null))
						| map(
							if ((.id // "") as $gid | ($bad_fb_groups | index($gid)) != null) then
								.fallback_mode = "first_member" | del(.fallback_target)
							else . end
						)
					)
				   else . end)
				| (if (.main_target | type) == "object" and .main_target.kind == "group" and ((.main_target.group_id // "") as $gid | ($drop_groups | index($gid)) != null) then
					del(.main_target)
				   else . end)
				| .remaining_xray |= sanitize_tree("remaining_xray")
				| .devices |= ((. // []) | map(. as $d |
					(if (.gate | type) == "object" and .gate.ingress_mode == "all" then .gate.ingress_mode = "chnroute" else . end) |
					sanitize_tree($d.id // "")
				))
			) as $shadow_profiles |
			($b[0].snapshot | .profiles = $shadow_profiles |
			  if ($req[0].mainNodeId // "") != "" then .mainId = $req[0].mainNodeId
			  elif $bad_main and $fallback_main != "" then .mainId = $fallback_main
			  else . end) as $cand |
			($a[0].snapshot.profiles.rev // $req[0].baseRev) as $arev |
			(($orig[0].runningPlan.ok == true) and ($orig[0].runningPlan.routingCompiled == true)) as $run_ok |
			{
				baseRev: $req[0].baseRev,
				running: (if $run_ok then $a[0].snapshot else ($cand | .profiles.rev = $arev) end),
				candidate: $cand
			}
		' >pair.shadow &&
		"$profile_tool" shunt-preview --stdin <pair.shadow >preview.shadow || [ -s preview.shadow ] || :
		if [ -s preview.shadow ] && jq -e '.ok == true and .confirmation != null' preview.shadow >/dev/null 2>&1; then
			bridge_partial_draft_only=1
			if jq -en --slurpfile ar archive --slurpfile req body '
				($req[0].profiles | del(.rev, .updated_at, .node_groups, .main_target)) == ($ar[0].profiles | del(.rev, .updated_at, .node_groups, .main_target)) and
				(
					(($req[0].profiles.node_groups // []) != ($ar[0].profiles.node_groups // [])) or
					(($req[0].profiles.main_target // null) != ($ar[0].profiles.main_target // null))
				)
			' >/dev/null 2>&1; then
				bridge_vnode_draft_only=1
			fi
			mv preview.shadow preview
		elif [ -s preview.shadow ] && jq -e '((.errors // []) | length) > 0' preview.shadow >/dev/null 2>&1; then
			mv preview.shadow preview
		else
			rm -f preview.shadow preview.orig
		fi
	fi
	# When stopped and the user saves a fully valid repaired config, verify whether the old
	# applied snapshot still compiles against the LIVE catalog (not just its own stale nodes).
	# If old applied is broken against live nodes, trigger full_repair so enabling the plugin
	# boots cleanly instead of re-entering a permanent suspend loop.
	if ! bridge_runtime_ready 2>/dev/null &&
		[ "$bridge_stopped_running_blocked" = 0 ] &&
		[ "$bridge_partial_draft_only" = 0 ] &&
		jq -e '.ok == true and .confirmation != null' preview >/dev/null 2>&1 &&
		jq -en --slurpfile a applied --slurpfile b saved '
			($a[0].snapshot.nodes != $b[0].snapshot.nodes) or
			($a[0].snapshot.rulesetRev != $b[0].snapshot.rulesetRev) or
			($a[0].snapshot.mainId != $b[0].snapshot.mainId) or
			($a[0].snapshot.mainMode != $b[0].snapshot.mainMode)
		' >/dev/null 2>&1; then
		jq -cen --slurpfile a applied --slurpfile b saved --slurpfile ar archive '
			$b[0].snapshot |
			.profiles = ($ar[0].appliedProfiles // $a[0].snapshot.profiles) |
			.customPresets = ($ar[0].appliedCustomPresets // $a[0].snapshot.customPresets // [])
		' >applied.live.in 2>/dev/null &&
		"$profile_tool" shunt-plan --stdin <applied.live.in >applied.live.out 2>/dev/null || :
		if [ -s applied.live.out ] && ! jq -e '.ok == true and .routingCompiled == true' applied.live.out >/dev/null 2>&1; then
			bridge_stopped_running_blocked=1
		fi
	fi
	# When the service is suspended/inactive (ss_basic_enable=1 but core not active), applying a
	# valid configuration requires a Tier 4 controlled cold start to bring the service back online.
	if [ "$bridge_need_cold_restart" = 1 ] && [ "$bridge_partial_draft_only" = 0 ] &&
		jq -e '.ok == true and .confirmation != null' preview >/dev/null 2>&1; then
		jq -ce '.tier = 4 | .tierLabel = "Tier 4 · 服务已挂起，应用后将重新拉起代理核心" | .needsRestart = true | .mayInterruptConnections = true | .hasAnyDiff = true' preview >preview.cold &&
			mv preview.cold preview || return 1
	fi
	# Keep B07's native confirmation private. Bind the external plan ID
	# to all five groups of page settings, excluding telemetry.
	local native external page real_hash=""
	native=$(jq -r '.planId//empty' preview) || return 1
	page=$(bridge_page_signature) && fss_profile_hash "$page" || return 1
	if [ "$bridge_partial_draft_only" = 1 ]; then
		real_hash=$(jq -ceS '.profiles' body | bridge_sha256_stdin) && fss_profile_hash "$real_hash" || return 1
		external=$(printf '%s\n%s\n%s' "$native" "$page" "$real_hash" | bridge_sha256_stdin) &&
			fss_profile_hash "$external" || return 1
	else
		external=$(printf '%s\n%s' "$native" "$page" | bridge_sha256_stdin) &&
			fss_profile_hash "$external" || return 1
	fi
	external="sha256:$external"
	if [ "$method" = planChanges ]; then
		if [ "$bridge_partial_draft_only" = 1 ] && [ -s preview.orig ]; then
			jq -ce --arg external "$external" --argjson vdo "$bridge_vnode_draft_only" --slurpfile req body --slurpfile orig preview.orig '
				[($orig[0].errors // [])[] | select(.code != "routing_unresolved" and .code != "running_blocked")] as $concrete |
				{ok:false,status:"draft_only",canSaveDraft:true,partialDraftOnly:true,vnodeDraftOnly:($vdo == 1),
				 baseRev,planId:(if .planId then $external else null end),candidateDigest,catalogRev,rulesetRev,
				 tier:4,tierLabel:"Tier 4 · 需先修复失效引用",needsRestart:true,mayInterruptConnections:true,
				 affectedDevices:[],changedServices:[],changedRuleCount:0,
				 errors:(if ($concrete | length) > 0 then $concrete else ($orig[0].errors // []) end),
				 warnings,risks,hasAnyDiff:true,
				 quota:(.quota|.rules=.logicalRules),appliedRev:(.confirmation.appliedRev // .runningPlan.profileRev)}
				 + ($req[0]|{method,requestId})' preview
			return $?
		fi
		jq -ce --arg external "$external" --argjson stopped_repaired "$bridge_stopped_running_blocked" --slurpfile req body '
			{ok,status,baseRev,planId:(if .planId then $external else null end),candidateDigest,catalogRev,rulesetRev,
			 tier:(if $stopped_repaired == 1 then 4 else .tier end),
			 tierLabel:(if $stopped_repaired == 1 then "Tier 4 · 需受控重启代理核心" else .tierLabel end),
			 needsRestart:(if $stopped_repaired == 1 then true else .needsRestart end),
			 mayInterruptConnections:(if $stopped_repaired == 1 then true else .mayInterruptConnections end),
			 affectedDevices,changedServices,changedRuleCount,errors,warnings,risks,
			 hasAnyDiff:(if $stopped_repaired == 1 then true else .hasAnyDiff end),
			 quota:(.quota|.rules=.logicalRules),appliedRev:(.confirmation.appliedRev // .runningPlan.profileRev)}
			 + ($req[0]|{method,requestId})' preview
		return $?
	fi
	jq -e --arg external "$external" --slurpfile req body '.ok and .confirmation!=null and $external==$req[0].planId and
		.candidateDigest==$req[0].candidateDigest and .baseRev==$req[0].baseRev' preview >/dev/null || return 2
}

bridge_sync_stopped_main_exit() {
	! bridge_runtime_ready || return 0
	local full_repair="${bridge_stopped_running_blocked:-0}"
	if [ "$full_repair" != 1 ]; then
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
	fi

	echo '{"op":"archive-load"}' | bridge_store >sync.archive || return 0
	jq -e '.ok == true and .appliedProfiles != null' sync.archive >/dev/null 2>&1 || return 0

	if [ "$full_repair" = 1 ]; then
		# The previous appliedProfiles was uncompilable against live nodes while the newly
		# saved profiles compiled cleanly; promote it (preserving appliedRev for
		# archive-normalize) so enabling the plugin can succeed.
		jq -ce '(.appliedProfiles.rev // .appliedRev) as $arev | .profiles | .rev = $arev' sync.archive >sync.applied 2>/dev/null || return 0
	else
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
	fi

	# Validate the projected appliedProfiles against current catalog before persisting.
	jq -cen --argjson full "$full_repair" --slurpfile base saved --slurpfile ap sync.applied --slurpfile ar sync.archive '
		$base[0].snapshot | .profiles = $ap[0] |
		.customPresets = (if $full == 1 then ($ar[0].customPresets // []) else ($ar[0].appliedCustomPresets // $ar[0].customPresets // []) end)
	' >sync.plan.in 2>/dev/null || return 0
	"$profile_tool" shunt-plan --stdin <sync.plan.in >sync.plan.out 2>/dev/null || return 0
	jq -e '.ok == true' sync.plan.out >/dev/null 2>&1 || return 0

	jq -ce --argjson full "$full_repair" --slurpfile ap sync.applied --slurpfile base saved '
		{
			op: "archive-normalize",
			baseRev: .savedRev,
			profiles: .profiles,
			appliedProfiles: $ap[0],
			customPresets: (.customPresets // []),
			appliedCustomPresets: (if $full == 1 then (.customPresets // []) else (.appliedCustomPresets // .customPresets // []) end)
		} + (if $full == 1 then {
			catalog: ($base[0].snapshot | {nodes, presets, rulesetRev, mainId, mainMode, proxyIpv6, capabilities, xrayLists} | with_entries(select(.value != null)))
		} else {} end)
	' sync.archive >sync.norm.req 2>/dev/null || return 0
	bridge_store <sync.norm.req >sync.norm.res 2>/dev/null || return 0
	jq -e '.ok == true and .status == "normalized"' sync.norm.res >/dev/null 2>&1 || return 0
	if [ "$full_repair" = 1 ]; then
		rm -f "$profile_root/catalog.event" "$profile_root/catalog.processing" "$profile_root/view.cache" 2>/dev/null || :
	fi

	# If there is no unrelated pending Advanced Shunt draft (devices/remaining_xray/customPresets
	# match), align appliedRev == savedRev via archive-discard so enabling the plugin later does
	# not show a ghost draft_pending banner.
	if [ "$full_repair" = 1 ] || jq -e --slurpfile ap sync.applied '
		((.profiles | del(.rev, .updated_at)) == ($ap[0] | del(.rev, .updated_at))) and
		((.customPresets // []) == (.appliedCustomPresets // .customPresets // []))
	' sync.archive >/dev/null 2>&1; then
		jq -ce '{op:"archive-discard", baseRev:.savedRev}' sync.archive | bridge_store >sync.disc.res 2>/dev/null || :
		if jq -e '.ok == true and .status == "discarded"' sync.disc.res >/dev/null 2>&1; then
			jq -ce --argjson full "$full_repair" '
				{ok:true, status:"saved", savedRev, appliedRev, appliedMainSynced:true} +
				(if $full == 1 then {appliedFullSynced:true} else {} end)
			' sync.disc.res >saved.result.next 2>/dev/null &&
				mv saved.result.next saved.result
			return 0
		fi
	fi

	jq -ce --argjson full "$full_repair" '
		. + {appliedMainSynced:true} + (if $full == 1 then {appliedFullSynced:true} else {} end)
	' saved.result >saved.result.next 2>/dev/null &&
		mv saved.result.next saved.result
	return 0
}

bridge_locked() {
	if [ "$method" = overrideGroup ] || [ "$method" = probeGroups ]; then bridge_group_live_op; return; fi
	local rc=0 bridge_catalog_fresh=0 bridge_applied_loaded=0 bridge_saved_unchanged=0 bridge_catalog_overlay=0 bridge_awaiting_main=0 bridge_stopped_running_blocked=0 bridge_vnode_draft_only=0 bridge_partial_draft_only=0 bridge_need_cold_restart=0 fb_main="" req_main_id="" req_main_ident="" saved_main_id=""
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
		if jq -e '.ok and .status=="discarded"' discard.result >/dev/null 2>&1; then
			if type host_sync_applied_rev >/dev/null 2>&1; then
				host_sync_applied_rev >/dev/null 2>&1 || :
			fi
			echo '{"op":"archive-load"}' | bridge_store >archive.after 2>/dev/null &&
				bridge_sync_main_group_dbus archive.after "$(bridge_runtime_state)"
			rm -f archive.after
		fi
		jq -ce '{ok,status,savedRev,appliedRev,conflict:(.status=="conflict")}' discard.result | bridge_receipt
		return $?
	fi
	if [ ! -s "$ledger/state.json" ];then
		host_prepare || return 1
		if ! jq -e '(.mainId // "") as $m | $m != "" and ([(.nodes // [])[] | select(.id == $m)] | length > 0)' initial >/dev/null 2>&1; then
			bridge_awaiting_main=1
			fb_main=$(bridge_pick_fallback_main_id initial)
			if [ -n "$fb_main" ]; then
				jq -ce --arg m "$fb_main" '.mainId = $m' initial >initial.fb && mv initial.fb initial || return 1
			elif [ "$method" = loadProfiles ]; then
				bridge_emit_empty_load
				return
			fi
		fi
		jq -ce '{snapshot:.}' initial >applied &&
			jq -ce --slurpfile a archive '{snapshot:(. + {profiles:$a[0].profiles,customPresets:$a[0].customPresets})}' initial >saved || return 1
	else
		if [ "$ar_same_rev" = true ]; then
			echo '{"op":"load","side":"applied"}' | bridge_store >applied && cp applied saved || return 1
		else
			echo '{"op":"load-pair"}' | bridge_store >pair.load &&
				jq -ce 'select(.ok==true)|.applied' pair.load >applied &&
				{ jq -e '.sameKey==true' pair.load >/dev/null && cp applied saved || jq -ce '.saved' pair.load >saved; } || return 1
			rm -f pair.load
		fi
		bridge_applied_loaded=1
		if ! bridge_refresh; then
			if type host_prepare >/dev/null 2>&1 && host_prepare; then
				if ! jq -e '(.mainId // "") as $m | $m != "" and ([(.nodes // [])[] | select(.id == $m)] | length > 0)' initial >/dev/null 2>&1; then
					! bridge_runtime_ready 2>/dev/null && bridge_awaiting_main=1 || :
					fb_main=$(bridge_pick_fallback_main_id initial)
					if [ -n "$fb_main" ]; then
						jq -ce --arg m "$fb_main" '.mainId = $m' initial >initial.fb && mv initial.fb initial || :
					elif [ "$method" = loadProfiles ] && [ "$bridge_awaiting_main" = 1 ]; then
						bridge_emit_empty_load
						return
					fi
				fi
				if jq -ce --slurpfile cur saved '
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
			else
				bridge_error conflict "节点、规则库或运行环境已变更，请刷新后重试。"; return
			fi
		fi
	fi
	if [ "$method" = loadProfiles ]; then bridge_load;return $?;fi
	req_main_id=$(jq -r '.mainNodeId // empty' body 2>/dev/null || true)
	if [ -n "$req_main_id" ]; then
		saved_main_id=$(jq -r '.snapshot.mainId // empty' saved 2>/dev/null || true)
		req_main_ident=$(jq -r --arg id "$req_main_id" 'first(.snapshot.nodes[]? | select(.id == $id) | (.identity // "")) // "__MISSING__"' saved 2>/dev/null || echo "__MISSING__")
		if [ "$req_main_ident" = "__MISSING__" ]; then
			bridge_error failed "所选主节点不存在，请刷新节点列表后重试。"; return
		fi
	fi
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
	if [ "$method" = applyChanges ] && [ -d /tmp/upload ] && type nvram >/dev/null 2>&1 &&
		jq -e '.tier == 4' preview >/dev/null 2>&1; then
		(
			[ -r /koolshare/scripts/ss_log.sh ] && . /koolshare/scripts/ss_log.sh || echo_date() { printf '【%s】: %s\n' "$(date '+%Y%m%d %H:%M:%S')" "$*"; }
			echo_date "======================= 梅林固件 - 【科学上网】 ========================"
			echo_date ""
			echo_date "------------------------- 重启【科学上网】 -----------------------------"
			echo_date "📋 正在保存分流与虚拟节点配置档案，准备受控重启服务..."
		) >/tmp/upload/ss_log.txt 2>/dev/null && export FSS_APPLY_LOG_SEEDED=1 || :
	fi
	if [ "$method" = saveProfiles ] || [ "$bridge_catalog_overlay" = 1 ] || [ "$bridge_need_cold_restart" = 1 ] ||
		{ [ -n "$req_main_id" ] && [ "$req_main_id" != "$saved_main_id" ]; } ||
		! jq -e --slurpfile r body '.profiles==$r[0].profiles' archive >/dev/null; then
		if [ "$bridge_catalog_overlay" = 1 ] && [ -s overlay ]; then
			jq -ce --slurpfile ov overlay --arg mid "$req_main_id" --argjson pd "$bridge_partial_draft_only" '
				{op:"archive-save",baseRev,profiles:(.profiles|.rev+=1),
				 catalog:($ov[0] + (if $mid != "" then {mainId:$mid} else {} end))} +
				(if $pd == 1 then {partialDraft:true} else {} end)
			' body | bridge_store >saved.result || return 1
		elif [ -n "$req_main_id" ] && [ "$req_main_id" != "$saved_main_id" ]; then
			jq -ce --arg mid "$req_main_id" --argjson pd "$bridge_partial_draft_only" '
				{op:"archive-save",baseRev,profiles:(.profiles|.rev+=1),catalog:{mainId:$mid}} +
				(if $pd == 1 then {partialDraft:true} else {} end)
			' body | bridge_store >saved.result || return 1
		else
			jq -ce --argjson pd "$bridge_partial_draft_only" '
				{op:"archive-save",baseRev,profiles:(.profiles|.rev+=1)} +
				(if $pd == 1 then {partialDraft:true} else {} end)
			' body | bridge_store >saved.result || return 1
		fi
		if ! jq -e '.ok and .status=="saved"' saved.result >/dev/null;then
			bridge_error conflict "保存版本冲突或候选不可用。";return
		fi
		if [ "$method" = saveProfiles ]; then
			[ "$bridge_partial_draft_only" = 1 ] || bridge_sync_stopped_main_exit
			if ! bridge_runtime_ready 2>/dev/null; then
				if [ -n "$req_main_id" ] && type dbus >/dev/null 2>&1; then
					dbus set fss_node_current="$req_main_id" >/dev/null 2>&1 || :
					dbus set ssconf_basic_node="$req_main_id" >/dev/null 2>&1 || :
					[ -z "$req_main_ident" ] || dbus set fss_node_current_identity="$req_main_ident" >/dev/null 2>&1 || :
				fi
				bridge_sync_main_group_dbus body "disabled"
			fi
			jq -ce --argjson vdo "$bridge_vnode_draft_only" --argjson pdo "$bridge_partial_draft_only" '
				{ok,status,savedRev,appliedRev} +
				(if .appliedMainSynced == true then {appliedMainSynced:true} else {} end) +
				(if .appliedFullSynced == true then {appliedFullSynced:true} else {} end) +
				(if $vdo == 1 then {vnodeDraftOnly:true} else {} end) +
				(if $pdo == 1 then {partialDraftOnly:true} else {} end)
			' saved.result | bridge_receipt
			return $?
		fi
	elif [ "$bridge_applied_loaded" = 1 ]; then
		bridge_saved_unchanged=1
	fi
	# B24 rechecks the new internal revision. Preserve the browser's
	# original pre-save confirmation separately in the external receipt.
	bridge_runtime_apply || return 1
	if jq -e '.ok and .done and (.status=="applied" or .status=="noop")' runtime.result >/dev/null 2>&1; then
		if [ -n "$req_main_id" ] && type dbus >/dev/null 2>&1; then
			dbus set fss_node_current="$req_main_id" >/dev/null 2>&1 || :
			dbus set ssconf_basic_node="$req_main_id" >/dev/null 2>&1 || :
			[ -z "$req_main_ident" ] || dbus set fss_node_current_identity="$req_main_ident" >/dev/null 2>&1 || :
			! type host_save_sig >/dev/null 2>&1 || host_save_sig >/dev/null 2>&1 || :
		fi
		bridge_sync_main_group_dbus body "$(bridge_runtime_state)"
	fi
	if { [ "$bridge_catalog_overlay" = 1 ] || [ "$bridge_need_cold_restart" = 1 ]; } && jq -e '.ok and .done and (.status=="applied" or .status=="noop")' runtime.result >/dev/null 2>&1; then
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
	local owner kind rc_cli="" req_cli="" w_pid="" w_ticks="" live_ticks="" stage_detail="" jstat=""
	if [ ! -d "$receipt" ]; then
		jq -cn --arg id "$rid" '{ok:true,method:"getApplyStatus",requestId:$id,done:false,stage:"not_found",message:"路由器未找到该应用请求记录（请求可能在送达前已断开、超时或未通过预校验）。"}'
		return 0
	fi
	[ -f "$receipt/owner" ] && read -r owner <"$receipt/owner" || owner=""
	[ -f "$receipt/method" ] && read -r kind <"$receipt/method" || kind=""
	[ -f "$receipt/client_hash" ] && read -r rc_cli <"$receipt/client_hash" || rc_cli=""
	[ -f client_hash ] && read -r req_cli <client_hash || req_cli=""
	if [ "$kind" != applyChanges ] || { [ "$owner" != "$actor" ] && { [ -z "$rc_cli" ] || [ "$rc_cli" != "$req_cli" ]; }; }; then
		bridge_error denied "该应用请求不属于当前管理页面或会话，请点击「刷新状态」核对。"; return
	fi
	if [ -s "$receipt/result" ]; then
		jq -ce --arg id "$rid" 'select(.requestId==$id and .method=="applyChanges") |
			{ok:true,method:"getApplyStatus",requestId:$id,done:true,result:.}' "$receipt/result"
		return $?
	fi
	# Detect whether the apply worker is still alive. If it died without writing
	# $receipt/result, inspect the ledger journal instead of spinning forever.
	if [ -s "$receipt/worker" ] && read -r w_pid w_ticks <"$receipt/worker" && fss_admin_uint "$w_pid"; then
		live_ticks=$(awk '{sub(/^[^)]*\) /, ""); if($1!="Z") print $20}' "/proc/$w_pid/stat" 2>/dev/null || true)
		if [ -n "$live_ticks" ] && [ "$live_ticks" = "$w_ticks" ]; then
			if [ -s /tmp/fancyss-host/apply.result ]; then
				stage_detail=$(awk '{for(i=6;i<=NF;i++) printf "%s%s",(i==6?"":" "),$i; print ""}' /tmp/fancyss-host/apply.result 2>/dev/null | head -n 1 || true)
			fi
			jq -cn --arg id "$rid" --arg detail "$stage_detail" '{ok:true,method:"getApplyStatus",requestId:$id,done:false,stage:"applying",stageDetail:$detail}'
			return 0
		fi
		# Worker process is gone without publishing a receipt. Check ledger journal first.
		if [ -d "$ledger" ]; then
			jstat=$(jq -cn --arg id "$rid" '{op:"status",requestId:$id}' | bridge_store 2>/dev/null || true)
			if [ -n "$jstat" ] && printf '%s\n' "$jstat" | jq -e '.done==true and (.status|type=="string")' >/dev/null 2>&1; then
				printf '%s\n' "$jstat" | jq -ce --arg id "$rid" '
					{ok:(.ok==true),status,baseRev,planId,candidateDigest,savedRev,appliedRev,tier,affectedServices,message,recovery,
					 method:"applyChanges",requestId:$id} |
					{ok:true,method:"getApplyStatus",requestId:$id,done:true,result:.}'
				return $?
			fi
		fi
		jq -cn --arg id "$rid" '{ok:true,method:"getApplyStatus",requestId:$id,done:true,result:{ok:false,status:"failed",method:"applyChanges",requestId:$id,message:"路由器应用进程已异常退出，未生成完整回执，请点击「刷新状态」核对当前运行配置。"}}'
		return 0
	fi
	jq -cn --arg id "$rid" '{ok:true,method:"getApplyStatus",requestId:$id,done:false,stage:"applying"}'
}

bridge_group_live_op() {
	local xapi=/koolshare/bin/xapi-tool slot="" core="" bal_csv="" gid="" tgt="" obs=""
	local is_manual=0 prev_tgt="" ingress="" node_id="" prev_nid=""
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
		if [ -s "$core" ] && jq -e --arg gid "$gid" 'any((.manualOverrides // [])[]; .groupId == $gid)' "$core" >/dev/null 2>&1; then
			is_manual=1
		fi
		if [ "$is_manual" = 1 ]; then
			[ -n "$tgt" ] || { bridge_error failed "手动选择虚拟节点必须指定具体成员。"; return; }
			node_id="${tgt#proxy}"
			(
				exec 4>"$profile_root/serialize" && flock -x 4 &&
				exec 6>>/var/lock/fancyss.lock 7>>/var/lock/fancyss-online-update.lock 8>>/var/lock/koolss.lock 9>>/var/lock/fss_shunt_hot_reload.lock &&
				flock -x 6 && flock -x 7 && flock -x 8 && flock -x 9 || exit 1
				if [ -s "$ledger/txn.json" ] || [ -e /tmp/fancyss-host/change ]; then
					bridge_error conflict "当前有正在进行的配置事务，请稍后重试。"; exit 0
				fi
				if [ -f /tmp/fancyss-host/active ]; then
					read -r slot </tmp/fancyss-host/active 2>/dev/null || slot=""
					case "$slot" in a|b) core="/tmp/fancyss-host/$slot/core.json" ;; *) core="" ;; esac
				fi
				[ -s "$core" ] || { bridge_error failed "代理核心未就绪，请先启用插件。"; exit 0; }
				bal_csv=$(jq -r '(.balancers // []) | join(",")' "$core" 2>/dev/null || true)
				prev_tgt=$(jq -r --arg gid "$gid" 'first((.manualOverrides // [])[] | select(.groupId == $gid) | .targetTag) // ""' "$core" 2>/dev/null || true)
				if [ -z "$prev_tgt" ]; then
					bridge_error conflict "该虚拟节点状态已变化，请刷新后重试。"; exit 0
				fi
				if ! "$xapi" routing-override-balancer-target --balancer-tag "bal_$gid" --target "$tgt" --server 127.0.0.1:10085 >/dev/null 2>&1; then
					bridge_error failed "无法切换出站，请确认该虚拟节点已生效且 Xray 正在运行。"; exit 0
				fi
				if ! jq -cn --arg gid "$gid" --arg nid "$node_id" '{op:"archive-manual-select",groupId:$gid,nodeId:$nid}' | bridge_store >manual.res ||
					! jq -e '.ok == true and .status == "updated"' manual.res >/dev/null 2>&1; then
					"$xapi" routing-override-balancer-target --balancer-tag "bal_$gid" --target "$prev_tgt" --server 127.0.0.1:10085 >/dev/null 2>&1 || :
					bridge_error failed "保存所选出口失败，已恢复原出口。"; exit 0
				fi
				if ! { [ -s "$ledger/ingress" ] && read -r ingress <"$ledger/ingress" &&
					echo '{"op":"load","side":"applied"}' | bridge_store >applied &&
					/bin/sh /koolshare/ss/ss_shunt_engine.sh sync-manual "$ingress" "$PWD/applied" "$gid" "$tgt" >/dev/null 2>&1; }; then
					prev_nid="${prev_tgt#proxy}"
					jq -cn --arg gid "$gid" --arg nid "$prev_nid" '{op:"archive-manual-select",groupId:$gid,nodeId:$nid}' | bridge_store >/dev/null 2>&1 || :
					"$xapi" routing-override-balancer-target --balancer-tag "bal_$gid" --target "$prev_tgt" --server 127.0.0.1:10085 >/dev/null 2>&1 || :
					bridge_error failed "同步运行态快照失败，已恢复原出口。"; exit 0
				fi
				! bridge_cache_usable || rm -f "$profile_root/view.cache" 2>/dev/null || :
				obs=$("$xapi" observatory-status --server 127.0.0.1:10085 --balancers "${bal_csv:-bal_$gid}" 2>/dev/null || echo '{"outbounds":[],"balancers":{}}')
				jq -cn --arg id "$rid" --arg gid "$gid" --arg tgt "$tgt" --argjson obs "$obs" --slurpfile m manual.res '
					{ok:true,status:"ok",method:"overrideGroup",requestId:$id,groupId:$gid,targetTag:$tgt,
					 persisted:true,selectedMember:($m[0].selectedMember // null),
					 savedRev:($m[0].savedRev // null),appliedRev:($m[0].appliedRev // null),
					 observatory:$obs}'
			)
			return
		fi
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
		[ -x /koolshare/scripts/ss_runtime_log.sh ] && /bin/sh /koolshare/scripts/ss_runtime_log.sh vnode-probe-event "$bal_csv" >/dev/null 2>&1 || :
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
			local prior_cli="" req_cli=""
			[ -f "$receipt/client_hash" ] && read -r prior_cli <"$receipt/client_hash" || prior_cli=""
			[ -f client_hash ] && read -r req_cli <client_hash || req_cli=""
			read -r prior <"$receipt/owner" && { [ "$prior" = "$actor" ] || { [ -n "$prior_cli" ] && [ "$prior_cli" = "$req_cli" ]; }; } &&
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
			echo "$method" >"$receipt/method" && profile_clock && echo "$profile_now" >"$receipt/time" &&
			awk -v pid="$$" '{sub(/^[^)]*\) /, ""); print pid,$20}' "/proc/$$/stat" >"$receipt/worker" || exit 1
		[ ! -s client_hash ] || cp client_hash "$receipt/client_hash" 2>/dev/null || :
	fi
	if ! { bridge_host_call >reply 2>bridge.err && jq -e --arg method "$method" --arg id "$rid" \
		'.method==$method and .requestId==$id and (.ok|type=="boolean")' reply >/dev/null; }; then
		local _diag=""
		if [ -s fail.reason ]; then
			_diag=$(head -n 1 fail.reason 2>/dev/null | tr -d '\r' | cut -c1-180)
		elif [ -s bridge.err ]; then
			_diag=$(grep -v '^$' bridge.err 2>/dev/null | tail -n 1 | tr -d '\r' | cut -c1-180)
		fi
		if [ -n "$_diag" ]; then
			bridge_error failed "未取得有效回执（${_diag}），请检查运行状态或查看日志。" >reply || exit 1
		else
			bridge_error failed "未取得有效回执，请检查运行状态。" >reply || exit 1
		fi
	fi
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
rm -f prior item text extra.keep legacy.rows legacy.part legacy.db legacy.raw legacy.s1 legacy.nodes sync.archive sync.applied sync.plan.in sync.plan.out sync.norm.req sync.norm.res sync.disc.res saved.result.next initial.fb preview.orig preview.shadow pair.shadow manual.res bridge.err fail.reason client_hash
: >done
i=0
while [ -d "$job" ] && [ "$i" -lt 30 ];do sleep 1;i=$((i+1));done
rm -rf "$job"
