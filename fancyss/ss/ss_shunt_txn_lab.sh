#!/bin/sh
# B24 adapters only for the locked B16 controller. All paths relative to
# its pinned private directory. Never use the system profile or WAN hooks.
txn_lab_active() {
	regular cold.active && read -r active <cold.active && cold_dir "$active" || return 1
	live="$root/$active"
	XRAY_CONFIG="$live/listeners.json"
}

txn_lab_generation() {
	jq -ce --arg op "$1" --slurpfile opts tier.options --slurpfile verified "$txn_work/proof" '
		{op:$op,snapshot:.,options:$opts[0],baseRev:(.profiles.rev-1),verified:$verified[0]}' request.json |
		txn_store
}

txn_lab_materialize() {
	local path="$1"
	jq -ce '.snapshot' "$path" >request.next && mv request.next request.json &&
		jq -ce '.options' "$path" >opts.next && mv opts.next tier.options
}

txn_host_publish() {
	if jq -e '.steps | index("firewall")!=null' "$tier_work/effective.json" >/dev/null; then
		mv "$live/dual" "$stage/previous.dual" && txn_boundary publishing || return 1
	fi
	tier_publish
}

# Verify the files used by the live workers, not just the requested revision.
# The client then independently checks real DNS answers, ipset members,
# transparent traffic, Xray inbound tag and the controlled remote endpoint.
txn_host_verify() {
	local gen="$1" response before tag name expected
	txn_lab_active && cold_alive "$active" && cold_helpers_ready || return 1
	before=$(hot_core_id) || return 1
	hot_check_live_rules "$XRAY_CONFIG" && hot_managed_handlers "$XRAY_CONFIG" || return 1
	jq -e --slurpfile generation "$gen" '
		. as $d | all($generation[0].slots[]|select(.active); . as $s |
			any($d.v4.rows[]; .deviceId==$s.deviceId and .port==$s.port))' "$live/dual/dual.json" >/dev/null || return 1
	grep -qx "cache $(jq -er .options.dns "$gen")" "$live/dns.conf" || return 1
	[ "$(cat cron.lab)" = "$(jq -er .options.cron "$gen") 4 * * *" ] || return 1
	jq -er '[.v4,.v6] | .[] | objects | .sets | to_entries[] | [.key,.value]|@tsv' "$live/dual/dual.json" >"$txn_work/sets" || return 1
	while read -r tag name; do
		case "$name" in F154_"$key"_s*|F156_"$key"_s*) ;; *) return 1 ;; esac
		regular "$live/$name.owned" && ipset list "$name" -t >/dev/null || return 1
		case "$tag" in
		shunt_od_static*)
			while read -r expected; do
				ipset test "$name" "${expected%/*}" >/dev/null 2>&1 || return 1
			done <"$live/ondemand/$tag.txt" ;;
		esac
	done <"$txn_work/sets"
	jq -c --arg active "$active" '{status:"probe",active:$active,rev:.snapshot.profiles.rev}' "$gen" || return 1
	IFS= read -r -t 40 response && [ "$response" = verified ] || return 1
	# No PID turnover while the client was checking actual flows.
	[ "$before" = "$(hot_core_id)" ] && (cd "$live" && read -r pid ticks <dns.worker && root="$live" && cold_dns_owned)
}

txn_host_finish() {
	local other
	txn_action load applied >"$txn_work/current" &&
		jq -ce .snapshot "$txn_work/current" >tiers/applied.next &&
		mv tiers/applied.next tiers/applied.json &&
		jq -ce .options "$txn_work/current" >tiers/options.next &&
		mv tiers/options.next tiers/applied.options || return 1
	tier_cleanup || return 1
	txn_lab_active || return 1
	for other in cold-a cold-b; do
		[ "$other" = "$active" ] || [ ! -d "$other" ] || cold_remove "$other" || return 1
	done
	if [ -d "$tier_work" ]; then private_dir "$tier_work" && rm -r "$tier_work" || return 1; fi
	return 0
}

txn_lab_reset() {
	# A partial hot switch can have live candidate chains while dual.md5
	# still describes the old rules. Undo only the recorded private tables
	# before delegating teardown to the normal B16 ownership checks.
	if [ -e cold.active ]; then
		txn_lab_active || return 1
		# A directory pair cannot be renamed atomically. Until the new
		# manifest is published, put the old pair back and reverse the
		# already installed tables using their original ownership files.
		if [ -d "$stage/previous.dual" ] && ! (cd "$live" && md5sum -c dual.md5 >/dev/null 2>&1); then
			if [ -d "$live/dual" ]; then mv "$live/dual" "$stage/dual" || return 1; fi
			mv "$stage/previous.dual" "$live/dual" || return 1
		fi
		if [ -d "$stage/previous.od" ] && ! (cd "$live" && md5sum -c dual.md5 >/dev/null 2>&1); then
			if [ -d "$live/ondemand" ]; then mv "$live/ondemand" "$stage/ondemand" || return 1; fi
			mv "$stage/previous.od" "$live/ondemand" || return 1
		fi
		if [ -s "$stage/done" ] && [ ! -d "$stage/previous.dual" ]; then
			tier_tables old && mv "$stage/done" "$stage/reverted" || return 1
		fi
		if [ -d "$stage/old.od" ] && ! (cd "$live" && md5sum -c dual.md5 >/dev/null 2>&1); then
			if [ -d "$live/ondemand" ]; then mv "$live/ondemand" "$stage/aborted.od" || return 1; fi
			mv "$stage/old.od" "$live/ondemand" || return 1
		fi
	fi
	cold_clear
}

txn_host_restore() {
	local report tier_force_cold=1 ss_basic_rule_update=1 ss_basic_rule_update_time=4 ss_basic_rule_update_min
	txn_action load applied >"$txn_work/current" || return 1
	# Always validate the last-good snapshot before stopping any owned service.
	jq -ce .snapshot "$txn_work/current" | "$tool" shunt-plan --stdin >/dev/null || return 1
	txn_lab_materialize "$txn_work/current" || return 1
	# A link transition may change the available family, never the saved
	# policy. Re-check capabilities against a disposable runtime copy.
	if [ -n "${txn_ipv6_ready:-}" ]; then
		jq -ce --argjson ready "$txn_ipv6_ready" '.capabilities.ipv6Ready=$ready' request.json >request.next &&
			mv request.next request.json || return 1
	fi
	cold_scope || return 1
	if regular "$tier_work/untouched" && txn_lab_active && cold_alive "$active" && cold_helpers_ready; then
		return 0
	fi
	txn_lab_reset || return 1
	tier_cache=$(jq -er .dns tier.options) || return 1
	ss_basic_rule_update_min=$(jq -er .cron tier.options) || return 1
	report=$(cold_apply) || return 1
	txn_rebuilt=1
	[ "$(printf '%s\n' "$report" | jq -r .status)" = started ] &&
		trial_tiers tier-init >/dev/null && rule_update_cron_expr >cron.lab && txn_lab_active
}

# Scope WAN checks to the two private interfaces. No production default
# route or nvram writes. The real signature includes ifindex and both leases.
txn_lab_link() {
	regular ./scope.json || return 1
	iface=$(jq -er --arg key "$key" 'select(.scope.id==$key) | .scope.interface |
		select(test("^b15c[0-9a-f]{8}$"))' scope.json) || return 1
	wan=b15w${iface#b15c}
	peer6=2001:db8:15:2::2
	ip route get 198.51.100.99 | awk -v d="$wan" '{for(i=1;i<NF;i++) if($i=="dev" && $(i+1)==d) ok=1}END{exit !ok}' || return 1
	txn_ipv6_ready=false
	if dual_link; then txn_ipv6_ready=true; fi
}

txn_lab_signature() (
	local FSS_WAN_IF="$wan" FSS_WAN_UNIT=0 FSS_WAN6_IF="" FSS_WAN_ADDR FSS_WAN_DNS=198.51.100.99 FSS_WAN_DNS6=""
	nvram() { [ "$2" != wan0_gateway ] || echo 198.51.100.99; }
	FSS_WAN_ADDR=$(ip -4 addr show dev "$wan" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	fss_wan_ipv4 "$FSS_WAN_ADDR" || exit 1
	if [ "$txn_ipv6_ready" = true ]; then FSS_WAN6_IF="$wan"; FSS_WAN_DNS6=$peer6; fi
	fss_wan_signature
)

txn_lab_save_link() {
	local signature="$1"
	[ -n "$signature" ] && txn_lab_link && [ "$(txn_lab_signature)" = "$signature" ] || return 1
	printf '%s\n' "$signature" >"$txn_work/wan.next" && mv "$txn_work/wan.next" "$txn_work/wan"
}

txn_host_network() {
	local signature result=reused
	signature=$(txn_lab_signature) && [ -n "$signature" ] || return 1
	# Callback replay must check live services. Same service revision does
	# not imply a healthy listener or a still attached firewall.
	if [ ! -s "$txn_work/wan" ] || [ "$(cat "$txn_work/wan")" != "$signature" ] ||
		! txn_lab_active || ! cold_alive "$active" || ! cold_helpers_ready; then
		txn_host_restore || return 1
		result=restored
	fi
	txn_verify applied || return 1
	if [ "$result" = restored ]; then
		txn_lab_save_link "$signature" || return 1
	else
		txn_lab_link && [ "$(txn_lab_signature)" = "$signature" ] || return 1
	fi
	jq -cn --arg service "$SERVICE_ACTION" --arg status "$result" --argjson ready "$txn_ipv6_ready" \
		'{status:$status,action:$service,ipv6Ready:$ready}'
}

# A fresh controller must reconstruct from the durable applied generation.
# Never accept the mutable input file left by an editor or a previous worker.
txn_host_boot() {
	local boot="$txn_work/boot" txn_ipv6_ready=false
	fss_archive_boot "$txn_tool" "$txn_dir" 1 >"$boot" || return 1
	jq -e '.ok and .status=="ready" and (.appliedKey|type=="string")' "$boot" >/dev/null &&
		txn_action load applied >"$txn_work/current" &&
		jq -e --slurpfile view "$boot" '.snapshot.profiles==$view[0].profiles' "$txn_work/current" >/dev/null || return 1
	txn_lab_link && txn_host_restore && txn_verify applied || return 1
	rm -f ./txn.disabled
	jq -c '{status:"started",appliedRev}' "$boot"
}

trial_txn() {
	local txn_dir="$cold_ledger" txn_work="$root/operation" txn_tool="$tool"
	local tier_work="$root/tiers/job" stage="$root/tiers/job/stage" scope=advanced
	local active live XRAY_CONFIG managed_core tier_cache rc=0 status result trigger
	local HOT_STATE_DIR="$root/tiers/handlers" XRAY_BIN="$bins/xray" XAPI_TOOL_BIN="$root/xapi23"
	local XRAY_API_SERVER=127.0.0.1:39085 ss_basic_furl=http://198.51.100.99:38080/b16
	local HOT_IGN4="T23_${key}_node4" HOT_IGN6="T23_${key}_node6" FSS_SHUNT_RUNTIME_ACTIVE_FILE=/dev/null
	local txn_id="" txn_rebuilt=0
	local HOT_WORK="$txn_work"
	regular tx.request && txn_id=$(jq -er '.requestId|select(test("^[A-Za-z0-9_-]{1,64}$"))' tx.request) || return 1
	if [ "$1" = txn-init ]; then
		if [ "$txn_dir" = "$root/shunt-ledger" ]; then mkdir "$txn_dir" || return 1; fi
		mkdir "$txn_work" || return 1
	fi
	if [ "$1" = txn-boot ] && [ ! -e "$txn_work" ]; then mkdir "$txn_work" || return 1; fi
	private_dir "$txn_dir" && private_dir "$txn_work" || return 1
	: >"$txn_work/result"
	if [ -e "$txn_dir/catalog.pending" ]; then
		fss_catalog_recover && cat "$txn_work/catalog.result"
		return $?
	fi
	if [ -n "${profile_root:-}" ] && { [ -e "$profile_root/catalog.event" ] || [ -e "$profile_root/catalog.processing" ]; }; then
		case "$1" in
		txn-bridge|txn-start|txn-wan|txn-reapply|txn-wan-start|txn-nat-start)
			fss_catalog_drain || { echo '{"status":"conflict"}'; return; } ;;
		esac
	fi
	case "$1" in
	txn-catalog)
		regular catalog.request && jq -e '.op=="catalog-check"' catalog.request >/dev/null &&
			fss_catalog_apply "$root/catalog.request" ;;
	txn-register)
		private_dir "$profile_root" && txn_lab_active && cold_alive "$active" && bridge_register_runtime &&
			echo '{"status":"registered"}' ;;
	txn-bridge)
		bridge_consume && echo '{"status":"dispatched"}' ;;
	txn-boot)
		[ ! -e cold.active ] || return 1
		fss_archive_start || rc=$?
		[ "$rc" = 10 ] ;;
	txn-init)
		if type fss_wan_signature >/dev/null 2>&1; then
			local txn_ipv6_ready=false
			txn_lab_link && txn_lab_signature >"$txn_work/wan" || return 1
		fi
		: >"$txn_work/proof"
		txn_lab_generation seed >"$txn_work/first" || return 1
		"$tool" shunt-plan --stdin <request.json | jq -c --slurpfile snap request.json --slurpfile opts tier.options \
			'{snapshot:$snap[0],options:$opts[0],slots}' >"$txn_work/expected" || return 1
		txn_host_verify "$txn_work/expected" || return 1
		jq -c '{key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' "$txn_work/first" >"$txn_work/proof" &&
			txn_lab_generation init | jq -ce '{status:"initialized",appliedRev:.applied.rev,savedRev:.saved.rev}' ;;
	txn-save)
		result=$(txn_lab_generation save) || { echo '{"status":"failed","stage":"save"}'; return; }
		printf '%s\n' "$result" | jq -ce 'if .status=="conflict" then . else
			{status:"saved",appliedRev:.applied.rev,savedRev:.saved.rev} end' ;;
	txn-status) txn_read status ;;
	txn-apply)
		if [ -e "$txn_dir/txn.json" ]; then return 1; fi
		txn_lab_active || return 1
		txn_action load saved >"$txn_work/current" && txn_lab_materialize "$txn_work/current" ||
			{ echo '{"status":"failed","stage":"candidate"}'; return; }
		# A new worker has no inherited WAN interface or IPv6 peer. Recheck
		# both before rendering a hot resolver or reusing the cold slot.
		cold_scope || { echo '{"status":"preview_required"}'; return; }
		if [ -e "$tier_work" ]; then private_dir "$tier_work" && rm -r "$tier_work" || return 1; fi
		mkdir "$tier_work" && : >"$tier_work/preview.json" && : >"$tier_work/timing" || return 1
		tier_cache=$(jq -er .dns tier.options) || return 1
		tier_inputs shunt-preview && tier_live_facts >"$tier_work/live.json" &&
			tier_plan "$tier_work/confirmed.json" "$tier_work/running.options" "$tier_work/candidate.options" "$tier_work/live.json" \
				>"$tier_work/preview.json" && tier_inputs shunt-confirm || return 1
		apply_saved_settings || rc=$?
		[ -s "$txn_work/result" ] || { printf '{"status":"failed","code":%s}\n' "$rc";return; }
		if [ -z "${bridge_reply:-}" ]; then cat "$txn_work/result"; fi ;;
	txn-nat-start|txn-wan-start)
		local SERVICE_ACTION=start txn_ipv6_ready=false link_before
		[ "$1" != txn-nat-start ] || SERVICE_ACTION=start_nat
		if [ -f ./txn.disabled ]; then echo '{"status":"disabled"}'; return; fi
		txn_lab_link || { echo '{"status":"waiting"}'; return; }
		link_before=$(txn_lab_signature) || { echo '{"status":"waiting"}'; return; }
		apply_pending_transaction "$SERVICE_ACTION" || rc=$?
		# If recovering the interrupted job already rebuilt the applied
		# snapshot on this lease, its paired hook must not rebuild it again.
		if [ "$rc" = 10 ] && [ "$txn_rebuilt" = 1 ]; then
			txn_lab_save_link "$link_before" || { echo '{"status":"retry_link"}'; return; }
		fi
		case "$rc" in
		0) handle_wan_event || echo '{"status":"failed","stage":"wan"}' ;;
		10|3) [ -s "$txn_work/result" ] && cat "$txn_work/result" || echo '{"status":"recovery_required"}' ;;
		*) return 1 ;;
		esac ;;
	txn-start|txn-wan|txn-reapply)
		case "$1" in txn-start) trigger=start ;; txn-wan) trigger=start_nat ;; *) trigger=apply ;; esac
		apply_pending_transaction "$trigger" || rc=$?
		case "$rc" in
		0) echo '{"status":"clean"}' ;;
		10|3) [ -s "$txn_work/result" ] && cat "$txn_work/result" ;;
		*) return 1 ;;
		esac ;;
	*) return 1 ;;
	esac
}

# The worker is not trusted to name a path or supply its own runtime
# confirmation. Reuse the verified generation and the B23/24 dispatcher.
bridge_apply_saved() {
	local bridge_reply="$2"
	txn_action load applied >"$txn_work/current" &&
		jq -ce .snapshot "$txn_work/current" >tiers/applied.json &&
		jq -ce .options "$txn_work/current" >tiers/applied.options || return 1
	jq -cn --arg id "$1" '{requestId:$id}' >tx.request || return 1
	: >"$txn_work/bridge.timing" || return 1
	trial_txn txn-apply || return 1
	[ -s "$txn_work/result" ] && jq -ce --rawfile events "$txn_work/bridge.timing" '
		.execution = ($events | split("\n") | map(select(test("^(prepare|cron|static|firewall|dns|routing|restart) [0-9]+$")) |
			split(" ") | {step:.[0],ms:(.[1]|tonumber)}))' "$txn_work/result" >"$bridge_reply"
}

txn_catalog_launch() {
	local tier_force_cold=1 report
	txn_lab_materialize "$1" && cold_scope || return 1
	tier_cache=$(jq -er .dns tier.options) || return 1
	report=$(cold_apply) || return 1
	[ "$(printf '%s\n' "$report"|jq -r .status)" = started ] && txn_lab_active
}
