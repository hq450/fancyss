#!/bin/sh
# All data-plane inputs are backend owned. The editor may supply profiles
# only. Re-evaluate the live catalog under the same locks as the save.
bridge_settings=/koolshare/configs/fancyss
ledger=$bridge_settings/shunt-ledger
if [ -d "$ledger" ] && [ ! -L "$ledger" ]; then
	ledger=$(cd -P "$ledger" && pwd -P) || exit 1
fi

bridge_host_call() (
	exec 6>>/var/lock/fancyss.lock 7>>/var/lock/fancyss-online-update.lock 8>>/var/lock/koolss.lock 9>>/var/lock/fss_shunt_hot_reload.lock || exit 1
	flock -x 6 && flock -x 7 && flock -x 8 && flock -x 9 || exit 1
	bridge_locked
)

bridge_page_signature() (
	. /koolshare/scripts/ss_partial_apply.sh || exit 1
	local signature
	signature=$(apply_settings_signature) || exit 1
	printf '%s' "$signature" | "$profile_tool" shunt-digest --stdin
)

bridge_collect_lan() {
	local leases=/dev/null
	[ -r /var/lib/misc/dnsmasq.leases ] && leases=/var/lib/misc/dnsmasq.leases
	awk '
		FNR==NR {
			if (NF>=4 && $4!="*" && $4!="") {
				host[tolower($2)]=$4
				hostip[$3]=$4
			}
			next
		}
		FNR>1 && $3=="0x2" && $4!="00:00:00:00:00:00" && $6~/^br[0-9]+$/ {
			mac=toupper($4)
			name=(tolower($4) in host ? host[tolower($4)] : ($1 in hostip ? hostip[$1] : $1))
			print $1 "\t" mac "\t" name
		}
	' "$leases" /proc/net/arp 2>/dev/null |
		jq -Rsc 'split("\n") | map(select(length>0)|split("\t")|{ip:.[0],mac:.[1],name:(.[2]//.[0]),source:"lan"})' >lan || echo '[]' >lan
}

bridge_collect_tailscale() {
	if [ -x /koolshare/bin/tailscale ] && pidof tailscaled >/dev/null 2>&1; then
		/koolshare/bin/tailscale status --json 2>/dev/null |
			jq -ce '[.Peer // {} | to_entries[].value |
				{name:((.HostName // "") | if length>0 then . else ((.DNSName // "") | split(".")[0]) end),
				 ip:((.TailscaleIPs // []) | map(select(contains(":") | not)) | .[0] // ""),
				 online:(.Online == true), os:(.OS // ""), source:"tailscale"} |
				select(.ip != "")] | sort_by((if .online then 0 else 1 end), .name)' >ts_peers 2>/dev/null || echo '[]' >ts_peers
	else
		echo '[]' >ts_peers
	fi
}

bridge_collect_preset_meta() {
	local dir="/koolshare/ss/rules_ng2/meta" sig="" cache="${profile_root:-}/preset_meta.cache"
	if [ ! -s "$dir/presets.json" ] || [ ! -s "$dir/rule_counts.json" ] || [ ! -s "$dir/assets.json" ]; then
		echo '{}' >pmeta
		return 0
	fi
	if type bridge_cache_usable >/dev/null 2>&1 && bridge_cache_usable && type fss_file_sig >/dev/null 2>&1; then
		sig=$(fss_file_sig "$dir/rule_counts.json" 2>/dev/null) || sig=""
		if [ -n "$sig" ] && [ -s "$cache" ] && [ ! -L "$cache" ] &&
			jq -e --arg sig "$sig" '.sig==$sig and (.meta|type=="object")' "$cache" >/dev/null 2>&1; then
			jq -ce '.meta' "$cache" >pmeta 2>/dev/null && return 0
		fi
	fi
	jq -cen --slurpfile p "$dir/presets.json" --slurpfile c "$dir/rule_counts.json" --slurpfile a "$dir/assets.json" '
		($c[0] // {}) as $cnt | ($a[0] // {}) as $ast |
		(($ast.site // []) | map({key:.id, value:([.sources[]?.url // empty] | unique)}) | from_entries) as $ss |
		(($ast.ip // []) | map({key:.id, value:([.sources[]?.url // empty] | unique)}) | from_entries) as $si |
		{
			date: ($cnt.date // ""),
			items: (($p[0] // []) | map(. as $item | {
				key: $item.id,
				value: {
					label: ($item.label // $item.id),
					description: ($item.description // ""),
					policy: ($item.policy // "proxy"),
					siteCount: ([($item.site // [])[] | ($cnt.site[.].total // 0)] | add // 0),
					ipCount: ([($item.ip // [])[] | ($cnt.ip[.].total // 0)] | add // 0),
					sources: (([($item.site // [])[] | ($ss[.] // [])[]] + [($item.ip // [])[] | ($si[.] // [])[]]) | unique)
				}
			}) | from_entries)
		}' >pmeta 2>/dev/null || echo '{}' >pmeta
	if [ -n "$sig" ] && [ -s pmeta ] && type bridge_cache_usable >/dev/null 2>&1 && bridge_cache_usable; then
		jq -cn --arg sig "$sig" --slurpfile m pmeta '{sig:$sig,meta:$m[0]}' >"$cache.tmp.$$" 2>/dev/null &&
			mv -f "$cache.tmp.$$" "$cache" 2>/dev/null || rm -f "$cache.tmp.$$" 2>/dev/null
	fi
}

bridge_telemetry() {
	# Optional telemetry is never part of a preview confirmation.
	bridge_collect_lan
	bridge_collect_tailscale
	bridge_collect_preset_meta
	/bin/sh /koolshare/scripts/ss_shunt_stats.sh monitor 2>/dev/null | jq -ces 'select(length==1)|.[0]|
		{ok,enabled,summary,stats,observatory}' >stats || echo '{}' >stats
}

bridge_live_source() {
	if [ -s "$ledger/state.json" ]; then
		local main mode ipv6 rev
		main=$(dbus get fss_node_current)
		[ -n "$main" ] || main=$(dbus get ssconf_basic_node)
		case "$main" in *[!0-9]*) return 1 ;; esac
		mode=$(dbus get ss_basic_mode)
		ipv6=$(dbus get ss_basic_proxy_ipv6)
		rev=$(fss_ruleset_revision /koolshare/ss/rules_ng2/meta/presets.json) || return 1
		if [ -n "$main" ]; then
			"$profile_tool" node2json --canonical --format json |
				jq -ces --arg current "$main" --arg mode "$mode" --arg ipv6 "$ipv6" --arg rev "${rev%% *}" '
					select(length==1 and (.[0]|type=="array")) |
					{source:"dbus",dbus:{ss_basic_mode:$mode,ss_basic_proxy_ipv6:$ipv6},mainId:$current,
					 nodes:(.[0]|map({id,identity,type:(.type|tonumber)})|sort_by(.id)),rulesetRev:$rev}'
		else
			jq -cn --arg current "$main" --arg mode "$mode" --arg ipv6 "$ipv6" --arg rev "${rev%% *}" '
				{source:"dbus",dbus:{ss_basic_mode:$mode,ss_basic_proxy_ipv6:$ipv6},mainId:$current,nodes:[],rulesetRev:$rev}'
		fi
		return $?
	fi
	fss_archive_source "$profile_tool" jq /koolshare/ss/rules_ng2/meta/presets.json
}

bridge_unattached() {
	# Initialization/migration review has no verified running v2 snapshot.
	# It must never issue a ticket against the staged document as running.
	if [ "$method" != loadProfiles ]; then bridge_error failed "尚未核验运行版，拒绝应用。";return;fi
	bridge_live_source >catalog || return 1
	bridge_telemetry || return 1
	jq -cen --slurpfile req body --slurpfile a archive --slurpfile c catalog --slurpfile lan lan --slurpfile stats stats '
		$c[0] as $s | {ok:false,status:"not_initialized",method:$req[0].method,requestId:$req[0].requestId,
		message:"尚未核验高级分流运行快照，请先完成初始化或迁移确认。",
		savedRev:$a[0].savedRev,appliedRev:null,context:{nodes:($s.nodes//[]),
		currentNode:([$s.nodes[]?|select(.id==$s.mainId)][0]),presets:(($s.presets//[])+($a[0].customPresets//[])),
		rulesetRev:$s.rulesetRev,mainMode:($s.dbus.ss_basic_mode|tonumber?),proxyIpv6:($s.dbus.ss_basic_proxy_ipv6=="1"),
		lanDevices:$lan[0],trafficStats:$stats[0]}}'
}

bridge_refresh() {
	# Reject even same-ID transport edits until the service owner has
	# verified the rebased running snapshot.
	[ ! -e "$profile_root/catalog.event" ] && [ ! -e "$profile_root/catalog.processing" ] || return 1
	if [ "${bridge_catalog_fresh:-0}" != 1 ] || [ ! -s catalog ]; then
		bridge_live_source >catalog || return 1
	fi
	jq -e --slurpfile c catalog '
		.snapshot as $s | $c[0] as $live |
		($s.nodes|map({id,identity,type})|sort_by(.id))==$live.nodes and
		(($live|has("customPresets")|not) or $s.customPresets==$live.customPresets) and
		$s.mainId==$live.mainId and $s.mainMode==($live.dbus.ss_basic_mode|tonumber) and
		$s.proxyIpv6==($live.dbus.ss_basic_proxy_ipv6=="1") and $s.rulesetRev==$live.rulesetRev' saved >/dev/null
}

# Registration is local to the owner of a verified service instance. Waiting
# on the worker never holds a form/rule/runtime lock. The runtime must repeat
# the revision, key and tier checks under those locks.
bridge_runtime_ready() {
	if [ -s "$ledger/ingress" ]; then host_attached && [ "$(dbus get ss_basic_enable)" = 1 ]; return; fi
	local pid start
	read -r pid start <"$profile_root/runtime" || return 1
	fss_admin_uint "$pid" && [ "$pid" -gt 1 ] &&
		[ "$(awk '$3!="Z"{print $22}' "/proc/$pid/stat" 2>/dev/null)" = "$start" ]
}
bridge_runtime_apply() {
	if [ -s "$ledger/ingress" ]; then host_apply; return; fi
	local n=0
	echo '{"op":"state"}' | bridge_store |
		jq -ce --arg id "$rid" --slurpfile plan preview '{requestId:$id,key:.saved.key,rev:.saved.rev,tier:$plan[0].tier}' >target || return 1
	# The internal journal uses a separate, post-save confirmation.
	printf '%s\n' "${job##*/job-}" >"$profile_root/pending.next" &&
		mv "$profile_root/pending.next" "$profile_root/pending" || return 1
	exec 9<&- 8<&- 7<&- 6<&-
	while [ ! -s runtime.result ]; do
		[ "$n" -lt 180 ] && bridge_runtime_ready || return 1
		sleep 1
		n=$((n+1))
	done
}

bridge_register_runtime() {
	local start
	start=$(awk '{print $22}' "/proc/$$/stat") && [ -n "$start" ] &&
		printf '%s %s\n' "$$" "$start" >"$profile_root/runtime.next" &&
		mv "$profile_root/runtime.next" "$profile_root/runtime"
}

bridge_consume() {
	local token job_dir bridge_id apply_ceiling current
	read -r token <"$profile_root/pending" && fss_admin_token "$token" || return 1
	job_dir="$profile_root/job-$token"
	[ -s "$job_dir/target" ] && [ ! -e "$job_dir/runtime.result" ] || return 1
	bridge_id=$(jq -er .requestId "$job_dir/target") && fss_profile_id "$bridge_id" || return 1
	apply_ceiling=$(jq -er '.tier|select(.>=0 and .<=4)' "$job_dir/target") || return 1
	rm "$profile_root/pending" || return 1
	current=$(echo '{"op":"state"}' | txn_store) || return 1
	if printf '%s\n' "$current" | jq -e --slurpfile t "$job_dir/target" \
		'.saved.rev==$t[0].rev and .saved.key==$t[0].key' >/dev/null; then
		bridge_apply_saved "$bridge_id" "$job_dir/runtime.next" || return 1
	else
		jq -cn --arg id "$bridge_id" '{ok:false,done:true,status:"conflict",requestId:$id}' >"$job_dir/runtime.next" || return 1
	fi
	mv "$job_dir/runtime.next" "$job_dir/runtime.result"
}
