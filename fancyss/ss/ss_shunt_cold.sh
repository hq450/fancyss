#!/bin/sh
# B16. Resident private controller. Two slots, one active manifest. The
# process holds the B09 directory lock and acquires shared locks per action.
cold_dir() {
	case "$1" in cold-a|cold-b) ;; *) return 1 ;; esac
	private_dir "$1" && regular "$1/owner" && [ "$(cat "$1/owner")" = "$id" ]
}

cold_remove() {
	cold_dir "$1" && [ ! -e "$1/dual.owned" ] && [ ! -e "$1/worker" ] &&
		[ ! -e "$1/dns.worker" ] && [ ! -e "$1/front.worker" ] && rm -r "./$1"
}

cold_fss_shunt_xray_stamp() {
	# Fingerprint the entire immutable input (including capability, ruleset,
	# node identity and profile metadata), plus the binaries that consume it.
	local file
	regular ./request.json && regular ./scope.json || return 1
	{
		for file in request.json scope.json ss_dns_joint.sh dns-mode od-chinadns od-smartdns od-dnsmasq "$tool" "$proc" "$bins/xray" "$bins/chinadns-ng" \
			"$bins/geotool" "$bins/anytls-zig" "$bins/tuic-client" "$bins/rss-local" "$bins/xapi-tool" "$bins/dnsclient" \
			/koolshare/ss/rules_ng2/dat/geosite.dat /koolshare/ss/rules_ng2/dat/geoip.dat; do
			if [ -f "$file" ]; then md5sum "$file" || exit 1; else echo "absent $file"; fi
		done
	} >./input.tmp || return 1
	md5sum ./input.tmp | awk '{print $1}'
}

cold_scope() {
	regular ./scope.json || return 1
	iface=$(jq -er '.scope.interface | select(test("^b15c[0-9a-f]{8}$"))' ./scope.json) || return 1
	wan=b15w${iface#b15c}
	peer6=$(jq -er '.v6.target | select(test("^2001:db8:[0-9a-f:]+$"))' ./scope.json) || return 1
	# The B16 resolver and health targets are fixed to the private fixture.
	jq -e --arg key "$key" '.scope.id==$key and .scope.target=="198.51.100.99" and
		.scope.sharedPort==38333' ./scope.json >/dev/null || return 1
	ip route get 198.51.100.99 | awk -v d="$wan" '{for(i=1;i<NF;i++) if($i=="dev" && $(i+1)==d) ok=1}END{exit !ok}' || return 1
	ip route get 192.0.2.10 | awk -v d="$iface" '{for(i=1;i<NF;i++) if($i=="dev" && $(i+1)==d) ok=1}END{exit !ok}' || return 1
	local actual
	actual=$(dual_probe) || return 1
	jq -e --argjson a "$actual" '.capabilities as $c | $a | to_entries | all(. as $e | $c[$e.key]==$e.value)' ./request.json >/dev/null
}

cold_project_listeners() {
	# Keep API and SOCKS loopback-only. Use the same tags as the compiler.
	jq -ce --arg access "$2/access.log" --slurpfile t "$3/dual/dual.json" '
		.log.access=$access | .inbounds |= map(
			if .tag=="socks-in" then .port=39456
			elif .tag=="api-in" then .port=39085
			else (if .port==3333 then .port=$t[0].scope.sharedPort else . end) |
				(if .listen=="0.0.0.0" then .listen="192.0.2.1" else . end) end) |
		select(([.inbounds[]|select(.tag!="api-in" and .tag!="socks-in")|.port]|sort)==($t[0].listeners|sort)) |
		select(([.inbounds[].port]|unique|length)==(.inbounds|length))' \
		"$1" >"$3/listeners.json" || return 1
}

cold_creat_shunt_json() {
	local gen material
	trial_helpers helpers-stage cold >/dev/null || return 1
	regular ./helpers.pending && read -r gen <./helpers.pending || return 1
	printf '%s\n' "$gen" | grep -Eq '^h-[0-9]+-[0-9]+$' && private_dir "$gen" || return 1
	material="$gen/material"
	jq -ce --slurpfile s ./scope.json 'select(($s|length)==1) |
		{snapshot,plan,scope:$s[0].scope,v6:$s[0].v6} + (if $s[0].secondSource then {secondSource:$s[0].secondSource} else {} end)' "$material/xray-request.json" |
		"$tool" shunt-dual --stdin --output-dir "$root/$slot/dual" >/dev/null || return 1
	od_render "$material/xray-request.json" "$root/$slot" "$bins" || return 1
	jq -ce --arg hash "$stamp" --slurpfile request "$material/xray-request.json" --slurpfile material "$material/runtime.json" --slurpfile table "$slot/dual/dual.json" '
		select(.ok and .planDigest==$table[0].planDigest and .proxyOutbounds==$material[0].outbounds) |
		{stamp:$hash,mainId:$request[0].snapshot.mainId,planDigest,candidateDigest,configDigest,requestDigest:$material[0].requestDigest,
		indexDigest,proxyOutbounds,physicalRules,transparentListeners,helpers:$material[0].processes,
		ipv6:($table[0].v6!=null),reason:$table[0].reason}' "$gen/cold/receipt.json" >"$slot/runtime.json" || return 1
	cold_project_listeners "$gen/cold/xray.json" "$root/$slot" "$slot" || return 1
	# Xray creates a temporary UDP socket on SOCKS UDP ASSOCIATE, not at startup.
	jq -er '.inbounds[]|. as $i|
		(if .tag=="socks-in" or .tag=="api-in" then ["tcp"]
		else (.settings.network|split(",")) end)[] as $proto |
		[$i.port,$proto,(if $i.listen=="::" then "6" else "4" end)]|@tsv' \
		"$slot/listeners.json" >"$slot/ports" || return 1
	# Test DNS is confined to the private link. The original resolver stays up.
	printf '%s\n' direct.test >"$slot/chn" && printf '%s\n' proxy.test >"$slot/gfw" || return 1
	{
		echo 'bind-addr 192.0.2.1'
		echo 'bind-port 39553'
		echo 'china-dns udp://198.51.100.99#39554'
		echo 'trust-dns udp://198.51.100.99#39554'
		echo "chnlist-file $root/$slot/chn"
		echo "gfwlist-file $root/$slot/gfw"
		echo 'default-tag gfw'
		if ! dual_link; then echo no-ipv6
		elif jq -e .filterAAAA "$slot/dual/dual.json" >/dev/null; then echo 'no-ipv6 tag:gfw'; fi
	} >"$slot/dns.conf" || return 1
	cp "$bins/xray" "$slot/dual-core" && cp "$bins/chinadns-ng" "$slot/dns-core" &&
		chmod 700 "$slot/dual-core" "$slot/dns-core" || return 1
	if [ -n "${od_dns_path:-}" ]; then od_dns_configure || return 1; fi
	env -i PATH="$PATH" xray.location.asset=/koolshare/ss/rules_ng2/dat "$slot/dual-core" run -test \
		-c "$root/$slot/listeners.json" </dev/null >/dev/null 2>&1 || return 1
	(cd "$slot" && md5sum ./dual/* ./ondemand/* >./dual.md5 &&
		md5sum ./dual.md5 ./listeners.json ./ports ./runtime.json ./dns.conf ./chn ./gfw ./dual-core ./dns-core >./files.md5)
}

cold_dns_owned() {
	[ "$(dual_ticks "$pid")" = "$ticks" ] && [ "/proc/$pid/exe" -ef ./dns-core ] &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$root/dns.conf"
}

cold_dns_stop() {
	local pid ticks n
	if [ -n "${od_dns_path:-}" ]; then od_front_stop || return 1; fi
	[ -f ./dns.worker ] || return 0
	regular ./dns.worker && read -r pid ticks <./dns.worker || return 1
	case "$pid:$ticks" in :*|*:|*[!0-9:]*) return 1 ;; esac
	[ "$pid" -gt 1 ] && [ "$ticks" -gt 0 ] || return 1
	if [ -n "$(dual_ticks "$pid")" ]; then
		cold_dns_owned && kill -TERM "$pid" || return 1
		n=0
		while [ -n "$(dual_ticks "$pid")" ] && [ "$n" -lt 100 ]; do
			n=$((n+1))
			busybox usleep 50000 2>/dev/null || { sleep 1; n=$((n+19)); }
		done
		[ -z "$(dual_ticks "$pid")" ] || return 1
	fi
	rm ./dns.worker
}

cold_start_xray_launch() {
	local ports=""
	dual_core && cold_dns_start
}

cold_dns_start() {
	local pid ticks
	if [ "${od_engine:-}" = smartdns ]; then
		./dns-core -f -p - -c "$root/dns.conf" </dev/null >./dns.log 2>&1 5<&- 6<&- 7<&- 8<&- 9<&- &
	else
		./dns-core -C "$root/dns.conf" </dev/null >./dns.log 2>&1 5<&- 6<&- 7<&- 8<&- 9<&- &
	fi
	pid=$!
	ticks=$(dual_ticks "$pid")
	[ -n "$ticks" ] && echo "$pid $ticks" >./dns.worker || return 1
	if [ -n "${od_dns_path:-}" ]; then od_front_start || return 1; fi
	return 0
}

cold_listener() {
	local proto="$1" port="$2" family="$3"
	"$proc" wait --pid "$pid" --proto "$proto$family" --port "$port" --timeout-ms 3500 >/dev/null 2>&1 &&
		[ "$("$proc" owners --proto "$proto" --ports "$port" --pids all)" = "$port $pid" ]
}

cold_wait_xray_ready() {
	local pid ticks port proto af
	regular ./worker && read -r pid ticks <./worker && dual_core_owned || return 1
	while read -r port proto af; do
		cold_listener "$proto" "$port" "$af" || { echo "cold: listener $port/$proto$af" >&2; return 1; }
	done <./ports
	"$bins/xapi-tool" routing-list-rule --server 127.0.0.1:39085 2>/dev/null |
		jq -e '.rules|length>0' >/dev/null || return 1
	if [ -n "${od_dns_path:-}" ]; then
		od_dns_ready || return 1
	else
		regular ./dns.worker && read -r pid ticks <./dns.worker &&
			cold_dns_owned && cold_listener tcp 39553 4 && cold_listener udp 39553 4 || return 1
		[ "$("$bins/dnsclient" -q -4 -p 39553 -t 2 -i 0 @192.0.2.1 proxy.test 2>/dev/null | head -n1)" = 198.51.100.99 ] || return 1
	fi
	[ "$(curl -fsS --noproxy '' --socks5-hostname 127.0.0.1:39456 --max-time 5 \
		http://198.51.100.99:38080/b16 2>/dev/null)" = "proxy$(jq -er .mainId runtime.json)" ] || return 1
}

cold_context() {
	cold_dir "$1" && cd -P "$1" || return 1
	root="$root/$1"
	data=./dual/dual.json
	iface=$(jq -er .scope.interface "$data") || return 1
	six=$(jq -r '.v6!=null' "$data")
}

cold_files() {
	if [ -n "${od_dns_path:-}" ]; then regular ./dns-assets.md5 && md5sum -c ./dns-assets.md5 >/dev/null || return 1; fi
	regular ./files.md5 && regular ./dual.md5 && md5sum -c ./files.md5 >/dev/null && md5sum -c ./dual.md5 >/dev/null
}

cold_launch() (
	cold_context "$1" && cold_files || exit 1
	[ ! -f ./dual.owned ] && [ ! -f ./worker ] && [ ! -f ./dns.worker ] || exit 1
	while read -r port proto af; do
		[ -z "$("$proc" inodes --proto "$proto" --ports "$port")" ] || exit 1
	done <./ports
	if [ -n "${od_dns_path:-}" ]; then
		od_dns_free || exit 1
	else
		[ -z "$("$proc" inodes --proto any --ports 39553)" ] || exit 1
	fi
	echo "$id" >./dual.owned || exit 1
	dual_prepare 4 || exit 1
	if [ "$six" = true ]; then dual_prepare 6 || exit 1; fi
	start_xray_launch --cold-trial && wait_xray_ready --cold-trial || exit 1
	dual_attach 4 || exit 1
	if [ "$six" = true ]; then dual_link && dual_attach 6 || exit 1; fi
)

cold_down() (
	[ -n "$1" ] || exit 0
	cold_dir "$1" || exit 1
	[ -e "$1/dual.owned" ] || [ -e "$1/worker" ] || [ -e "$1/dns.worker" ] || [ -e "$1/front.worker" ] || exit 0
	cold_context "$1" && cold_dns_stop && dual_restore
)

cold_alive() (
	cold_context "$1" && cold_files && wait_xray_ready --cold-trial || exit 1
	for ver in 4 6; do
		[ "$ver" = 4 ] || [ "$six" = true ] || continue
		dual_select "$ver" || exit 1
		for pair in nat:N mangle:M filter:F filter:I; do
			dual_list "$xt" "${pair%:*}" "${prefix}_${pair#*:}" >/dev/null || exit 1
		done
	done
)

cold_helpers_ready() {
	local entry
	regular ./helpers.json && jq -c '.active[]' ./helpers.json >./check.helpers || return 1
	while IFS= read -r entry; do
		h_check ready "$entry" || return 1
	done <./check.helpers
}

cold_report() {
	local active=""
	if [ -f ./cold.active ]; then
		regular ./cold.active && read -r active <./cold.active && cold_dir "$active" || return 1
		jq -ce --arg status "$1" --arg slot "$active" '.+{status:$status,slot:$slot}' "$active/runtime.json"
	else
		printf '{"status":"%s","slot":null}\n' "$1"
	fi
}

cold_abort() {
	cold_down "$slot" && trial_helpers helpers-abort cold >/dev/null &&
		cold_remove "$slot"
}

# Verify newly introduced ports before taking the old instance down.
# cold_launch checks all ports again to cover the race after preflight.
cold_extra_ports_free() {
	local old="$1" next="$2" port proto af sockets
	[ -n "$old" ] || return 0
	while read -r port proto af; do
		grep -q "^$port[[:space:]]$proto[[:space:]]" "$old/ports" && continue
		# proc-tool inodes returns 1 for an empty match.
		case "$proto" in tcp|udp) ;; *) return 1 ;; esac
		sockets=$("$proc" inodes --proto "$proto" --ports "$port") || [ "$?" = 1 ] || return 1
		[ -z "$sockets" ] || { echo "cold: occupied $port/$proto" >&2; return 1; }
	done <"$next/ports"
}

cold_apply() {
	local active="" slot=cold-a stamp
	if [ -e ./cold.active ]; then
		regular ./cold.active && read -r active <./cold.active && cold_dir "$active" || return 1
		[ "$active" != cold-a ] || slot=cold-b
	fi
	[ ! -e "$slot" ] && [ ! -L "$slot" ] && [ ! -e ./helpers.pending ] || return 1
	if ! cold_scope || ! stamp=$(fss_shunt_xray_stamp --cold-trial) || [ -z "$stamp" ]; then
		cold_report rejected
		return
	fi
	if [ "${tier_force_cold:-0}" != 1 ] && [ -n "$active" ] && [ "$(jq -r .stamp "$active/runtime.json")" = "$stamp" ] &&
		cold_alive "$active" && cold_helpers_ready; then
		cold_report reused
		return
	fi
	mkdir "$slot" && echo "$id" >"$slot/owner" || return 1
	if ! creat_shunt_json --cold-trial || [ "$stamp" != "$(fss_shunt_xray_stamp --cold-trial)" ]; then
		cold_abort && cold_report rejected
		return
	fi
	# Keep all old material, helper leases and manifest until the new core,
	# resolver and both families have passed. No legacy teardown is invoked.
	if ! cold_extra_ports_free "$active" "$slot" || ! od_snapshot "$active" "$slot"; then
		cold_abort && cold_report rejected
		return
	fi
	cold_down "$active" || return 1
	if ! cold_launch "$slot" || ! trial_helpers helpers-commit cold >/dev/null; then
		# A failure after the lease publication point needs recovery, not
		# an unverified rollback to a potentially retired helper.
		[ -f ./helpers.pending ] && cold_abort || return 1
		if [ -n "$active" ]; then
			cold_helpers_ready && cold_launch "$active" || return 1
		fi
		cold_report rolled_back
		return
	fi
	printf '%s\n' "$slot" >./cold.next && mv ./cold.next ./cold.active || return 1
	if [ -n "$active" ] && [ -z "${txn_id:-}" ]; then cold_remove "$active" || return 1; fi
	cold_report started
}

cold_clear() {
	local slot
	for slot in cold-a cold-b; do
		[ ! -e "$slot" ] || cold_down "$slot" || return 1
	done
	trial_helpers helpers-clear cold >/dev/null || return 1
	if type tier_clear >/dev/null 2>&1; then tier_clear || return 1; fi
	for slot in cold-a cold-b; do
		[ ! -e "$slot" ] || cold_remove "$slot" || return 1
	done
	rm -f ./cold.active ./cold.next ./input.tmp ./check.helpers
}

cold_exit() {
	trap - EXIT
	trap '' HUP INT TERM
	if ! cold_clear; then echo 'cold: recovery_required' >&2; rc=70; fi
	exit "$rc"
}

trial_cold() {
	local action16
	key=$(printf '%.12s' "$id")
	bins=/koolshare/bin
	proc="$bins/proc-tool"
	regular "$tool" && [ -x "$proc" ] || fail missing_tool 65
	if [ "$1" = cold-recover ]; then
		take_shared
		cold_clear || fail recovery_required 70
		cold_report restored
		return
	fi
	if [ "$1" = cold-resume ]; then
		type trial_txn >/dev/null 2>&1 && private_dir "$cold_ledger" &&
			{ regular "$cold_ledger/txn.json" || regular "$cold_ledger/catalog.pending"; } || fail no_transaction 65
	else
		[ ! -e ./helpers.json ] && [ ! -e ./helpers.pending ] && [ ! -e ./cold.active ] &&
			[ ! -e ./cold-a ] && [ ! -e ./cold-b ] || fail pending 75
	fi
	trap 'rc=$?; cold_exit' EXIT
	cold_report ready
	while IFS= read -r -t 120 action16; do
		# Contention is not a stop request. Never run cold_exit without
		# owning all four locks, especially while an update owns fd 7.
		trap - EXIT
		if ! take_shared try; then
			exec 9<&- 8<&- 7<&- 6<&-
			echo '{"status":"busy"}'
			continue
		fi
		trap 'rc=$?; cold_exit' EXIT
		if [ -e "$cold_ledger/catalog.pending" ]; then
			case "$action16" in
			txn-start|txn-wan|txn-reapply|txn-boot|quit) ;;
			*) echo '{"status":"recovery_required"}'; exec 9<&- 8<&- 7<&- 6<&-; continue ;;
			esac
		fi
		if [ -e "$cold_ledger/txn.json" ]; then
			case "$action16" in
			txn-status|txn-start|txn-wan|txn-reapply|txn-wan-start|txn-nat-start|quit) ;;
			*) echo '{"status":"recovery_required"}'; exec 9<&- 8<&- 7<&- 6<&-; continue ;;
			esac
		fi
		case "$action16" in
		txn-init|txn-catalog|txn-register|txn-bridge|txn-boot|txn-save|txn-apply|txn-status|txn-start|txn-wan|txn-reapply|txn-wan-start|txn-nat-start)
			type trial_txn >/dev/null 2>&1 && trial_txn "$action16" || fail transaction 70 ;;
		start) cold_apply || fail recovery_required 70 ;;
		tier-init|tier-preview|tier-apply)
			type trial_tiers >/dev/null 2>&1 && trial_tiers "$action16" || fail tier_failed 70 ;;
		stop)
			if [ -d "$cold_ledger" ]; then : >txn.disabled || fail disable 70; fi
			cold_clear && cold_report stopped || fail recovery_required 70 ;;
		dns-reload)
			[ -n "${od_dns_path:-}" ] && od_dns_reload || fail reload_failed 70 ;;
		status)
			if [ -f ./cold.active ]; then
				cold_alive "$(cat ./cold.active)" && cold_helpers_ready && cold_report healthy || fail unhealthy 70
			else cold_report stopped; fi ;;
		quit) break ;;
		*) fail usage 64 ;;
		esac
		exec 9<&- 8<&- 7<&- 6<&-
	done
	trap - EXIT
	exec 9<&- 8<&- 7<&- 6<&-
	take_shared
	rc=0
	cold_exit
}
