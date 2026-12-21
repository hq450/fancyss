#!/bin/sh
# B23 private adapters for the B16 resident controller. No DBus, LAN or
# system resolver writes. Same B07 confirmation, B22 and apply dispatcher.
hot_log() { printf '%s\n' "$*" >>"$tier_work/hot.log"; }
hot_core_id() (
	local pid ticks root="$live"
	cd "$live" && read -r pid ticks <worker && dual_core_owned &&
		[ "$("$proc" owners --ports 39085 --proto tcp4 --pids "$pid")" = "39085 $pid" ] &&
		echo "$pid:$ticks"
)
fss_shunt_xray_asset_dir() { echo /koolshare/ss/rules_ng2/dat; }

tier_live_facts() (
	local healthy=true api=true pid ticks root="$live"
	hot_core_id >/dev/null && hot_check_live_rules "$live/listeners.json" || api=false
	cd "$live" || exit 1
	# Cold launch verifies both executables. Check actual process
	# identities and all mutable files at each preview and apply.
	regular files.md5 && awk '$2!="./dual-core" && $2!="./dns-core"' files.md5 >"$tier_work/check.md5" &&
		md5sum -c "$tier_work/check.md5" >/dev/null && md5sum -c dual.md5 >/dev/null &&
		md5sum -c dns-assets.md5 >/dev/null && read -r pid ticks <worker && dual_core_owned &&
		read -r pid ticks <dns.worker && cold_dns_owned || healthy=false
	printf '{"healthy":%s,"api":%s}\n' "$healthy" "$api"
)

tier_cron() (
	local ss_basic_rule_update=1 ss_basic_rule_update_time=4 ss_basic_rule_update_min
	ss_basic_rule_update_min=$(jq -er '.cron' "$tier_work/candidate.options") || exit 1
	cp "$root/cron.lab" "$tier_work/old.cron" &&
		rule_update_cron_expr >"$tier_work/next.cron" && mv "$tier_work/next.cron" "$root/cron.lab"
)

tier_restart() {
	local tier_force_cold=1 report
	report=$(cold_apply) || return 3
	case "$(printf '%s\n' "$report" | jq -r '.status')" in
	started) return 0 ;;
	rejected)
		if [ -n "${txn_id:-}" ] && [ ! -f "$tier_work/old.cron" ]; then
			: >"$tier_work/untouched"
		fi
		return 1 ;;
	rolled_back) return 1 ;;
	*) return 3 ;;
	esac
}

tier_prepare() {
	local steps material="$stage/material" file
	steps=$(jq -er '.steps | join(" ")' "$1") || return 1
	case "$steps" in ""|cron|*restart*) return 0 ;; esac
	mkdir "$stage" || return 1
	# For a hot transaction no extra helper lease may be created.
	jq -ce --slurpfile h helpers.json '{snapshot:.,leases:$h[0].active,availablePorts:[]}' request.json |
		"$tool" shunt-runtime --bin-dir "$bins" --stdin --output-dir "$material" >"$stage/material.json" || return 2
	jq -e 'all(.groups[];.reused)' "$stage/material.json" >/dev/null || return 2
	if [ "$steps" = routing ]; then
		mkdir "$stage/dual" && cp "$live/dual/dual.json" "$stage/dual/dual.json" || return 1
	else
		jq -ce --slurpfile s scope.json '{snapshot,plan,scope:$s[0].scope,v6:$s[0].v6}' "$material/xray-request.json" |
			"$tool" shunt-dual --stdin --output-dir "$stage/dual" >/dev/null || return 2
		# Never recycle a physical set or listener under a different identity.
		jq -e --slurpfile old "$live/dual/dual.json" '
			def layout: [.scope,.listeners,.v4.sets,.v6.sets,.v6.target,.v6.sources];
			layout==($old[0]|layout)' "$stage/dual/dual.json" >/dev/null || return 2
	fi
	case "$steps" in *routing*)
		"$tool" shunt-cold --stdin --output-dir "$stage/core" <"$material/xray-request.json" >/dev/null &&
			cold_project_listeners "$stage/core/xray.json" "$live" "$stage" || return 2
		# Validate the real handlers before touching any other service.
		tier_stage_routes "$stage/listeners.json" || return $? ;;
	esac
	case "$steps" in *static*|*dns*)
		od_render "$material/xray-request.json" "$stage" "$bins" || return 2 ;;
	esac
	case "$steps" in *dns*)
		local slot=tiers/job/stage
		od_dns_configure || return 2
		# Apply the resolver config against stable paths in the active slot.
		[ ! -f "$stage/joint.key" ] || return 2
		sed "s|$stage/|$live/|g" "$stage/dns.conf" >"$stage/dns.next" || return 1 ;;
	esac
	case "$steps" in *firewall*) tier_tables_prepare || return 2 ;; esac
}

# Replace only the controller's own atoms within each kernel table. Removal
# and creation are committed together, so PREROUTING never loses its jump.
tier_tables_prepare() (
	local version table bin a b file
	mkdir "$stage/tables" || exit 1
	: >"$stage/fw"
	for version in 4 6; do
		[ -f "$live/dual/v$version.nat.add" ] || continue
		bin=iptables-restore
		[ "$version" = 4 ] || bin=ip6tables-restore
		for table in filter mangle nat; do
			file="v$version.$table"
			cmp -s "$live/dual/$file.add" "$stage/dual/$file.add" && continue
			a="$live/dual"; b="$stage/dual"
			{ sed '/^COMMIT$/d' "$a/$file.del" && sed '1d' "$b/$file.add"; } >"$stage/tables/$file.new" || exit 1
			{ sed '/^COMMIT$/d' "$b/$file.del" && sed '1d' "$a/$file.add"; } >"$stage/tables/$file.old" || exit 1
			"$bin" -n -t <"$stage/tables/$file.new" || exit 1
			echo "$version $file" >>"$stage/fw"
		done
	done
)

tier_tables() (
	local version file bin data old new family prefix addrtype dest suffix
	cd "$live" || exit 1
	if [ "$1" = old ]; then
		awk '{a[NR]=$0} END{for(i=NR;i;i--)print a[i]}' "$stage/done" >"$stage/reverse" || exit 1
		file="$stage/reverse"
	else
		: >"$stage/done" || exit 1
		file="$stage/fw"
	fi
	local stream="$file"
	for version in 4 6; do
		[ -f "dual/v$version.nat.add" ] || continue
		old=$(jq -r ".v$version.udpRoute" dual/dual.json)
		new=$(jq -r ".v$version.udpRoute" "$stage/dual/dual.json")
		[ "$old" != "$new" ] || continue
		if [ "$1" = new ]; then data="$stage/dual/dual.json"; else data=./dual/dual.json; fi
		dual_select "$version" || exit 1
		if [ "$(jq -r ".v$version.udpRoute" "$data")" = true ] && [ ! -f "./v$version.rule.owned" ]; then
			dual_routes add || exit 1
		fi
	done
	while read -r version file; do
		bin=iptables-restore
		[ "$version" = 4 ] || bin=ip6tables-restore
		"$bin" -n <"$stage/tables/$file.$1" || exit 1
		if [ "$1" = new ]; then echo "$version $file" >>"$stage/done"; fi
	done <"$stream"
	for version in 4 6; do
		[ -f "dual/v$version.nat.add" ] || continue
		if [ "$1" = new ]; then data="$stage/dual/dual.json"; else data=./dual/dual.json; fi
		dual_select "$version" || exit 1
		if [ "$(jq -r ".v$version.udpRoute" "$data")" = false ] && [ -f "./v$version.rule.owned" ]; then
			dual_routes del || exit 1
		fi
	done
)

tier_firewall() {
	tier_tables new && return 0
	# The transaction owner will reverse the recorded tables exactly once.
	[ -z "${txn_id:-}" ] || return 1
	tier_tables old || return 3
	return 1
}

# Hold the former contents under a private name until all steps succeed.
tier_sets() (
	local kind="$1" family setname logical tmp addrtype input
	for family in 4 6; do
		logical=shunt_od_$kind
		addrtype=inet
		if [ "$family" = 6 ]; then logical=${logical}6; addrtype=inet6; fi
		setname=$(jq -r --arg k "$logical" ".v$family.sets[\$k] // empty" "$live/dual/dual.json") || exit 1
		[ -n "$setname" ] || continue
		regular "$live/$setname.owned" || exit 1
		tmp="T23_${key}_${kind}$family"
		if [ "$kind" = static ]; then
			ipset create "$tmp" hash:net family "$addrtype" hashsize 64 maxelem 65536 || exit 1
		else
			ipset create "$tmp" hash:ip family "$addrtype" hashsize 64 maxelem 65536 timeout 86400 || exit 1
		fi
		echo "$tmp" >>"$tier_work/created" || { ipset destroy "$tmp";exit 1; }
		if [ "$kind" = static ]; then
			input="$stage/ondemand/$logical.txt"
			awk -v n="$tmp" 'NF!=1 || $1!~/^[0-9a-fA-F:.]+\/[0-9]+$/ {exit 1} {print "add",n,$1}' "$input" >"$stage/set.in" || exit 1
			[ ! -s "$stage/set.in" ] || ipset restore <"$stage/set.in" || exit 1
		fi
		ipset swap "$tmp" "$setname" || exit 1
		echo "$tmp $setname" >>"$tier_work/swapped.$kind" || exit 1
	done
)

tier_unswap() {
	local tmp setname
	[ -s "$tier_work/swapped.$1" ] || return 0
	while read -r tmp setname; do ipset swap "$tmp" "$setname" || return 1; done <"$tier_work/swapped.$1"
}
tier_static() {
	tier_sets static && return 0
	tier_unswap static || return 3
	return 1
}

tier_restore_dns() (
	cd "$live" || exit 1
	local root="$live"
	cold_dns_stop || exit 1
	if [ -d "$stage/old.od" ]; then
		if [ -d ondemand ]; then mv ondemand "$stage/rejected.od" || exit 1; fi
		mv "$stage/old.od" ondemand || exit 1
	fi
	cp "$stage/old.dns" dns.conf && tier_unswap dyn || exit 1
	rm -f dns.cache
	[ ! -f "$stage/cache" ] || mv "$stage/cache" dns.cache || exit 1
	cold_dns_start && od_dns_ready
)

tier_dns() {
	cp "$live/dns.conf" "$stage/old.dns" || return 1
	if (
		cd "$live" || exit 1
		root="$live"
		cold_dns_stop || exit 1
		[ ! -f dns.cache ] || mv dns.cache "$stage/cache" || exit 1
		mv ondemand "$stage/old.od" && mv "$stage/ondemand" ondemand &&
			mv "$stage/dns.next" dns.conf && tier_sets dyn &&
			cold_dns_start && od_dns_ready
	); then return 0; fi
	tier_restore_dns || return 3
	return 1
}

tier_undo() {
	case "$1" in
	cron) mv "$tier_work/old.cron" "$root/cron.lab" ;;
	dns) tier_restore_dns ;;
	static) tier_unswap static ;;
	firewall) tier_tables old ;;
	*) return 1 ;;
	esac
}

tier_cleanup() {
	local tmp
	[ -f "$tier_work/created" ] || return 0
	while read -r tmp; do
		case "$tmp" in T23_"$key"_*) ipset destroy "$tmp" || return 1 ;; *) return 1 ;; esac
	done <"$tier_work/created"
	rm "$tier_work/created"
}

tier_publish() (
	local steps stamp
	steps=$(jq -er '.steps|join(" ")' "$tier_work/effective.json") || exit 1
	case "$steps" in
	*restart*|""|cron) ;;
	*)
		# Never let an older cold stamp authorize reuse after a hot edit.
		stamp=$(jq -er .candidateDigest "$tier_work/confirmed.json") || exit 1
		cd "$live" || exit 1
		case "$steps" in
		*firewall*)
			if [ -z "${txn_id:-}" ]; then mv dual "$stage/previous.dual" || exit 1; fi
			mv "$stage/dual" dual || exit 1 ;;
		esac
		if [ -d "$stage/ondemand" ]; then
			mv ondemand "$stage/previous.od" && mv "$stage/ondemand" ondemand || exit 1
		fi
		jq -ce --arg stamp "$stamp" --slurpfile m "$stage/material.json" \
			'.stamp=$stamp | .requestDigest=$m[0].requestDigest | .proxyOutbounds=$m[0].outbounds' runtime.json >runtime.next &&
			mv runtime.next runtime.json || exit 1
		md5sum ./dual/* ./ondemand/* >dual.next && mv dual.next dual.md5 &&
			md5sum ./dual.md5 ./listeners.json ./ports ./runtime.json ./dns.conf ./chn ./gfw >files.tmp &&
			awk '$2=="./dual-core" || $2=="./dns-core" {print;n++} END{exit n!=2}' files.md5 >>files.tmp &&
			mv files.tmp files.md5 || exit 1
		;;
	esac
	[ -z "${txn_id:-}" ] || exit 0
	if jq -e '.save' "$tier_work/effective.json" >/dev/null; then
		cp "$root/request.json" "$root/tiers/next.applied" && mv "$root/tiers/next.applied" "$root/tiers/applied.json" &&
			cp "$tier_work/candidate.options" "$root/tiers/applied.options" || exit 1
	fi
)

tier_inputs() {
	local phase="$1"
	regular request.json && regular tier.options && regular tier.probes || return 1
	jq -ce 'select((.operation|IN("apply","restart","cold_restart")) and (.hot|type=="boolean") and
		(.dns|IN(128,256,512)) and (.cron|type=="number" and floor==. and .>=0 and .<60))' tier.options >"$tier_work/candidate.options" || return 1
	cp ./tiers/applied.options "$tier_work/running.options" || return 1
	cp tier.probes "$tier_work/probes" || return 1
	tier_compare "$phase" "$tool" ./tiers/applied.json ./request.json
}

trial_tiers() (
	local tier_work="$root/tiers/job" stage="$root/tiers/job/stage" scope=advanced
	local active live tier_cache started status=ok rc=0 t managed_core=""
	local HOT_STATE_DIR="$root/tiers/handlers" XRAY_BIN="$bins/xray" XAPI_TOOL_BIN="$root/xapi23"
	local XRAY_API_SERVER=127.0.0.1:39085 ss_basic_furl=http://198.51.100.99:38080/b16
	local HOT_IGN4="T23_${key}_node4" HOT_IGN6="T23_${key}_node6"
	local FSS_SHUNT_RUNTIME_ACTIVE_FILE=/dev/null
	started=$(tier_clock)
	regular ./cold.active && read -r active <cold.active && cold_dir "$active" || exit 1
	live="$root/$active"
	local XRAY_CONFIG="$live/listeners.json"
	case "$1" in
	tier-init)
		mkdir tiers && mkdir "$HOT_STATE_DIR" &&
			cp request.json tiers/applied.json && cp tier.options tiers/applied.options || exit 1
		echo "0 4 * * *" >cron.lab
		# The peer also acts as the test target. Server exemptions must
		# never go into a production set, nor bypass the test target.
		ipset create "$HOT_IGN4" hash:ip family inet || exit 1
		: >tiers/own4
		ipset create "$HOT_IGN6" hash:ip family inet6 || exit 1
		: >tiers/own6
		echo '{"status":"initialized"}'
		;;
	tier-preview)
		if [ -e "$tier_work" ]; then private_dir "$tier_work" && rm -r "$tier_work" || exit 1; fi
		mkdir "$tier_work" || exit 1
		: >"$tier_work/preview.json"
		tier_inputs shunt-preview && tier_live_facts >"$tier_work/live.json" &&
			tier_plan "$tier_work/confirmed.json" "$tier_work/running.options" "$tier_work/candidate.options" "$tier_work/live.json" \
				>"$tier_work/preview.json" || { echo '{"status":"blocked"}';exit 0; }
		jq -c --argjson ms "$(( $(tier_clock)-started ))" '{status:"preview",tier,steps,save,ms:$ms}' "$tier_work/preview.json"
		;;
	tier-apply)
		regular "$tier_work/preview.json" && [ -s "$tier_work/preview.json" ] || exit 1
		: >"$tier_work/timing"
		if ! tier_inputs shunt-confirm; then
			rc=2
		else
			tier_cache=$(jq -er '.dns' "$tier_work/candidate.options") || exit 1
			tier_record confirm "$started"
			apply_saved_settings || rc=$?
		fi
		t=$(tier_clock)
		case "$rc" in
		0) tier_publish || exit 1 ;;
		1) status=rolled_back ;;
		2) status=preview_required ;;
		*) exit 1 ;;
		esac
		tier_cleanup || exit 1
		tier_record finish "$t"
		[ -f "$tier_work/effective.json" ] || cp "$tier_work/preview.json" "$tier_work/effective.json"
		jq -ce --arg status "$status" --argjson ms "$(( $(tier_clock)-started ))" --rawfile log "$tier_work/timing" \
			--rawfile active ./cold.active --rawfile cron ./cron.lab '
			{status:$status,tier,steps,save,ms:$ms,active:($active|rtrimstr("\n")),cron:($cron|rtrimstr("\n")),
			 phases:($log|split("\n")|map(select(length>0)|split(" ")|{key:.[0],value:(.[1]|tonumber)})|from_entries)}
		' "$tier_work/effective.json" || exit 1
		rm -r "$tier_work"
		;;
	esac
)

tier_clear() {
	local tier_work="$root/tiers/job" family
	[ -d ./tiers ] || return 0
	tier_cleanup || return 1
	for family in 4 6; do
		[ ! -f "./tiers/own$family" ] || {
			ipset destroy "T23_${key}_node$family" && rm "./tiers/own$family" || return 1
		}
	done
	private_dir ./tiers && rm -r ./tiers
}
