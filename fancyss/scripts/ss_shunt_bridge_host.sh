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
		"$profile_tool" node2json --canonical --format json |
			jq -ces --arg current "$main" --arg mode "$mode" --arg ipv6 "$ipv6" --arg rev "${rev%% *}" '
				select(length==1 and (.[0]|type=="array")) |
				{source:"dbus",dbus:{ss_basic_mode:$mode,ss_basic_proxy_ipv6:$ipv6},mainId:$current,
				 nodes:(.[0]|map({id,identity,type:(.type|tonumber)})|sort_by(.id)),rulesetRev:$rev}'
		return $?
	fi
	fss_archive_source "$profile_tool" jq /koolshare/ss/rules_ng2/meta/presets.json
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

bridge_runtime_ready() {
	[ -s "$ledger/ingress" ] && host_attached && [ "$(dbus get ss_basic_enable)" = 1 ]
}
bridge_runtime_apply() {
	[ -s "$ledger/ingress" ] && host_apply
}
