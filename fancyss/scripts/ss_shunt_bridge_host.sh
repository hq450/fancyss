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

bridge_sha256_stdin() {
	if type sha256sum >/dev/null 2>&1; then
		sha256sum | awk '{print $1}'
	elif type openssl >/dev/null 2>&1; then
		openssl dgst -sha256 2>/dev/null | awk '{print $NF}'
	else
		"$profile_tool" shunt-digest --stdin
	fi
}

bridge_page_signature() (
	. /koolshare/scripts/ss_partial_apply.sh || exit 1
	local signature
	signature=$(apply_settings_signature) || exit 1
	printf '%s' "$signature" | bridge_sha256_stdin
)

bridge_collect_lan() {
	if [ -f /koolshare/scripts/ss_lan_clients.sh ]; then
		/bin/sh /koolshare/scripts/ss_lan_clients.sh list >lan 2>/dev/null && [ -s lan ] && return 0
	fi
	echo '[]' >lan
}

bridge_collect_tailscale() {
	# Tailscale peers are fetched lazily on demand via tailscale-peers (1h cache)
	# when opening policy modals, never blocking loadProfiles / loadCatalog boot.
	echo '[]' >ts_peers
}

bridge_collect_preset_meta() {
	local dir="/koolshare/ss/rules_ng2/meta" sig="" cache="${profile_root:-}/preset_meta.cache"
	if [ ! -s "$dir/presets.json" ] || [ ! -s "$dir/rule_counts.json" ] || [ ! -s "$dir/assets.json" ]; then
		echo '{}' >pmeta
		return 0
	fi
	if type bridge_cache_usable >/dev/null 2>&1 && bridge_cache_usable && type fss_file_sig >/dev/null 2>&1; then
		sig="$(fss_file_sig "$dir/presets.json" 2>/dev/null)|$(fss_file_sig "$dir/rule_counts.json" 2>/dev/null)" || sig=""
		case "$sig" in \|*|"|"|*"|") sig="" ;; esac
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
		local main mode ipv6 rproxy dhijack sover sexcl_raw sexcl_json rev
		local ls_en ls_port ls_scope ls_mode ls_user ls_pass_b64 ls_pass
		main=$(dbus get fss_node_current)
		[ -n "$main" ] || main=$(dbus get ssconf_basic_node)
		case "$main" in *[!0-9]*) return 1 ;; esac
		mode=$(dbus get ss_basic_mode)
		case "$mode" in 1|2|3|5|6|7) ;; *) mode="7" ;; esac
		ipv6=$(dbus get ss_basic_proxy_ipv6)
		rproxy=$(dbus get ss_basic_router_proxy 2>/dev/null)
		dhijack=$(dbus get ss_basic_dns_hijack 2>/dev/null)
		case "$dhijack" in 0|1|2) ;; *) dhijack="1" ;; esac
		sover=$(dbus get ss_basic_sniff_override 2>/dev/null)
		sexcl_raw=$(dbus get ss_basic_sniff_exclude 2>/dev/null)
		if [ -n "$sexcl_raw" ]; then
			sexcl_json=$(printf '%s' "$sexcl_raw" | base64 -d 2>/dev/null | jq -Rsc '
				split("\n") | map(
					if test("^\\s*#") then ""
					elif test("^\\s*regexp:"; "i") then gsub("^\\s+|\\s+$";"")
					else sub("#.*$";"") | gsub("^\\s+|\\s+$";"") end
				) | map(select(length>0))
				| reduce .[] as $x ([]; if index($x) then . else . + [$x] end)
			' 2>/dev/null || printf '[]')
		else
			sexcl_json='[]'
		fi
		ls_en=$(dbus get ss_basic_lsocks_enable 2>/dev/null)
		[ "$ls_en" = "1" ] || ls_en="0"
		ls_port=$(dbus get ss_basic_lsocks_port 2>/dev/null)
		case "$ls_port" in ''|*[!0-9]*) ls_port="10808" ;; *) [ "$ls_port" -ge 1024 ] && [ "$ls_port" -le 65535 ] || ls_port="10808" ;; esac
		ls_scope=$(dbus get ss_basic_lsocks_scope 2>/dev/null)
		case "$ls_scope" in lan|wan) ;; *) ls_scope="lan" ;; esac
		ls_mode=$(dbus get ss_basic_lsocks_mode 2>/dev/null)
		case "$ls_mode" in proxy|direct) ;; *) ls_mode="proxy" ;; esac
		ls_user=$(dbus get ss_basic_lsocks_user 2>/dev/null | tr -d '\r\n')
		ls_pass_b64=$(dbus get ss_basic_lsocks_pass 2>/dev/null | tr -d '\r\n')
		ls_pass=""
		[ -z "$ls_pass_b64" ] || ls_pass=$(printf '%s' "$ls_pass_b64" | base64 -d 2>/dev/null | tr -d '\r\n' || true)
		rev=$(fss_ruleset_revision /koolshare/ss/rules_ng2/meta/presets.json) || return 1
		"$profile_tool" node2json --canonical --format json |
			jq -ces --arg current "$main" --arg mode "$mode" --arg ipv6 "$ipv6" --arg rproxy "$rproxy" --arg dhijack "$dhijack" --arg sover "$sover" --argjson sexcl "$sexcl_json" --arg rev "${rev%% *}" \
				--arg ls_en "$ls_en" --arg ls_port "$ls_port" --arg ls_scope "$ls_scope" --arg ls_mode "$ls_mode" --arg ls_user "$ls_user" --arg ls_pass "$ls_pass" '
				select(length==1 and (.[0]|type=="array")) |
				{source:"dbus",dbus:{ss_basic_mode:$mode,ss_basic_proxy_ipv6:$ipv6,ss_basic_router_proxy:(if $rproxy=="0" then "0" else "1" end),ss_basic_dns_hijack:$dhijack,ss_basic_sniff_override:(if $sover=="0" then "0" else "1" end),ss_basic_sniff_exclude:$sexcl,ss_basic_lsocks:{enabled:($ls_en=="1"),requestedPort:($ls_port|tonumber),scope:$ls_scope,mode:$ls_mode,user:$ls_user,pass:$ls_pass}},mainId:$current,
				 nodes:(.[0]|map(select(((.id // "") | tostring | test("^[1-9][0-9]*$"))) | {
				   id:(.id|tostring),
				   identity:((.identity//"")|tostring|gsub("^\\s+|\\s+$";"")),
				   type:(.type | if type=="number" and .>=0 and floor==. then . elif type=="string" and test("^[0-9]+$") then tonumber else 99 end)
				 })|sort_by(.id)),rulesetRev:$rev}'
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
		$s.proxyIpv6==($live.dbus.ss_basic_proxy_ipv6=="1") and
		(($live.dbus|has("ss_basic_router_proxy")|not) or (($s.capabilities.routerProxy // false)==($live.dbus.ss_basic_router_proxy!="0"))) and
		(($live.dbus|has("ss_basic_dns_hijack")|not) or ((($s.capabilities.dnsHijack // 1)|tostring)==$live.dbus.ss_basic_dns_hijack)) and
		(($live.dbus|has("ss_basic_sniff_override")|not) or (($s.capabilities.sniffOverride // true)==($live.dbus.ss_basic_sniff_override!="0"))) and
		(($live.dbus|has("ss_basic_sniff_exclude")|not) or (($s.capabilities.sniffExclude // [])==$live.dbus.ss_basic_sniff_exclude)) and
		(($live.dbus|has("ss_basic_lsocks")|not) or (
			($s.capabilities.localSocks // {}) as $sls |
			(($sls.enabled // false) == $live.dbus.ss_basic_lsocks.enabled) and
			(($sls.requestedPort // $sls.port // 10808) == $live.dbus.ss_basic_lsocks.requestedPort) and
			(($sls.scope // "lan") == $live.dbus.ss_basic_lsocks.scope) and
			(($sls.mode // "proxy") == $live.dbus.ss_basic_lsocks.mode) and
			(($sls.user // "") == $live.dbus.ss_basic_lsocks.user) and
			(($sls.pass // "") == $live.dbus.ss_basic_lsocks.pass)
		)) and
		$s.rulesetRev==$live.rulesetRev' saved >/dev/null
}

bridge_runtime_ready() {
	[ -s "$ledger/ingress" ] && host_attached && [ "$(dbus get ss_basic_enable)" = 1 ]
}
bridge_runtime_inactive() {
	[ -f /tmp/fancyss-host/suspended ] || [ ! -s /tmp/fancyss-host/active ]
}
bridge_runtime_apply() {
	[ -s "$ledger/ingress" ] && host_apply
}
