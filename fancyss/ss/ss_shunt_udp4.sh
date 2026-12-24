#!/bin/sh
# B14. Sourced only by the private B09 foreground harness. No global
# ipset writes. The caller can classify its target in the receipt's sets.
udp4_chain() {
	iptables -t "$1" -nL "$2" >/dev/null 2>&1
}

udp4_ticks() {
	awk '{sub(/^.*\) /,""); if ($1!="Z" && $1!="X") print $20}' "/proc/$1/stat" 2>/dev/null
}

udp4_owned() {
	[ "$(udp4_ticks "$pid")" = "$ticks" ] &&
		{ [ "/proc/$pid/exe" -ef ./udp4-core ] || { [ -L "/proc/$pid/exe" ] && [ ! -e "/proc/$pid/exe" ] && [ "$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | sed -n '1p')" -ef ./udp4-core ]; }; } &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$root/listeners.json"
}

udp4_scope() {
	iface=$(jq -er .scope.interface ./udp4/udp4.json) &&
	src=$(jq -er .scope.source ./udp4/udp4.json) &&
	dst=$(jq -er .scope.target ./udp4/udp4.json) &&
	sets=$(jq -er '.sets|values|join(" ")' ./udp4/udp4.json)
}

udp4_rule() {
	ip rule "$1" from "$src/32" to "$dst/32" iif "$iface" fwmark 0x07 pref 10014 table 314
}

udp4_route() {
	# Reuse 310 only as a complete pair. Never repair/delete the live pair.
	if ip rule show | grep -Eq 'from all fwmark 0x7( |/0xffffffff ).*(lookup|table) 310 *$' &&
		ip route show table 310 | grep -Eq '^local (default|0.0.0.0/0) dev lo '; then
		return 0
	fi
	[ -z "$(ip route show table 314 2>/dev/null)" ] || return 1
	ip rule show | grep -Eq '^10014:|(lookup|table) 314( |$)' && return 1
	ip route add local "$dst/32" dev lo table 314 || return 1
	: >./route.owned || { ip route del local "$dst/32" dev lo table 314; return 1; }
	udp4_rule add || return 1
	: >./rule.owned || { udp4_rule del; return 1; }
}

udp4_restore() {
	local pid ticks n item
	[ -e ./udp4.owned ] || return 0
	regular ./udp4.owned && [ "$(cat ./udp4.owned)" = "$id" ] || return 1
	regular ./tables.md5 && md5sum -c ./tables.md5 >/dev/null && udp4_scope || return 1
	if [ -f ./mangle.intent ] && udp4_chain mangle "${chain}_M"; then
		iptables-restore -n <./udp4/mangle.del || return 1
	fi
	if [ -f ./rule.owned ]; then
		udp4_rule del && rm ./rule.owned || return 1
	fi
	if [ -f ./route.owned ]; then
		ip route del local "$dst/32" dev lo table 314 && rm ./route.owned || return 1
	fi
	if [ -f ./worker ]; then
		regular ./worker && read -r pid ticks <./worker || return 1
		case "$pid:$ticks" in :*|*:|*[!0-9:]*) return 1 ;; esac
		[ "$pid" -gt 1 ] && [ "$ticks" -gt 0 ] || return 1
		if [ -n "$(udp4_ticks "$pid")" ]; then
			udp4_owned && kill -TERM "$pid" || return 1
			for n in 1 2 3 4 5; do
				[ -n "$(udp4_ticks "$pid")" ] || break
				sleep 1
			done
			[ -z "$(udp4_ticks "$pid")" ] || return 1
		fi
		rm ./worker || return 1
	fi
	if [ -f ./filter.intent ] && udp4_chain filter "${chain}_F"; then
		iptables-restore -n <./udp4/filter.del || return 1
	fi
	if udp4_chain mangle "${chain}_M" || udp4_chain filter "${chain}_F"; then return 1; fi
	for item in $sets; do
		[ -f "./$item.owned" ] || continue
		ipset destroy "$item" && rm "./$item.owned" || return 1
	done
	rm -f ./mangle.intent ./filter.intent ./udp4.owned
}

udp4_exit() {
	trap - EXIT
	trap '' INT HUP TERM
	if udp4_restore; then
		echo 'udp4: restored'
	else
		echo 'udp4: recovery_required' >&2
		rc=70
	fi
	exit "$rc"
}

udp4_prepare() {
	local port
	for port in $ports; do
		[ -z "$("$proc" inodes --proto udp --ports "$port")" ] || fail listener_busy 75
	done
	jq -ce --arg gw "$gw" --arg log "$root/access.log" --slurpfile table ./udp4/udp4.json '
		del(.api,.stats,.policy) |
		.log={access:$log,error:"none",loglevel:"warning"} |
		.inbounds |= (map(select(.tag!="api-in" and .tag!="socks-in")) |
			map(.listen=$gw | .settings.network="udp" | .streamSettings.sockopt.tproxy="tproxy" |
			if .tag=="tproxy-in" then .port=$table[0].scope.sharedPort else . end)) |
		.routing.rules |= map(select(.ruleTag!="fss_api_in" and .ruleTag!="fss_socks_in")) |
		select(([.inbounds[].port]|sort)==($table[0].listeners|sort))
	' ./cold/xray.json >./listeners.json || fail listener_config 65
	[ ! -e ./udp4-core ] && [ ! -L ./udp4-core ] && cp /koolshare/bin/xray ./udp4-core &&
		chmod 700 ./udp4-core && cmp -s /koolshare/bin/xray ./udp4-core || fail binary 65
	env -i PATH="$PATH" "xray.location.asset=/koolshare/ss/rules_ng2/dat" ./udp4-core run -test -c ./listeners.json >/dev/null 2>&1 || fail xray_rejected 65
}

trial_udp4() {
	chain="F14_$(printf '%.12s' "$id")"
	if [ "$1" = udp4-recover ]; then
		udp4_restore || fail recovery_required 70
		echo 'udp4: clean'
		return 0
	fi
	[ ! -e ./udp4.owned ] && [ ! -e ./udp4 ] && [ ! -e ./cold ] && [ ! -e ./worker ] &&
		[ ! -e ./rule.owned ] && [ ! -e ./route.owned ] || fail pending 75
	regular ./xray-request.json && regular ./scope.json && regular "$tool" || fail request 64
	"$tool" shunt-xray --stdin --output-dir "$root/cold" <./xray-request.json >/dev/null || fail candidate_rejected 65
	jq -ce --slurpfile scope ./scope.json 'select(($scope|length)==1) |
		{snapshot,plan,scope:$scope[0]}' ./xray-request.json |
		"$tool" shunt-udp4 --stdin --output-dir "$root/udp4" >/dev/null || fail invalid_udp4 65
	jq -e --arg root "$chain" --slurpfile receipt ./cold/receipt.json '
		.root==$root and .planDigest==$receipt[0].planDigest and
		(.requiresUdpRoute == ((.listeners|length)>0))' ./udp4/udp4.json >/dev/null || fail plan_mismatch 65
	local gw ports port item pid ticks msg proc=/koolshare/bin/proc-tool
	udp4_scope || fail scope 65
	# Never treat an old per-set journal as proof that this run owns it.
	for item in $sets; do
		[ ! -e "./$item.owned" ] && [ ! -L "./$item.owned" ] || fail pending 75
	done
	gw=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$gw" ] && ip route get "$src" | awk -v i="$iface" '{for(n=1;n<NF;n++) if($n=="dev" && $(n+1)==i) found=1}END{exit !found}' ||
		fail wrong_interface 65
	iptables -t filter -nL FORWARD | grep -Eq '^SHADOWSOCKS +udp .*dpt:443 *$' || fail quic_anchor 65
	if udp4_chain mangle "${chain}_M" || udp4_chain filter "${chain}_F"; then fail chain_exists 75; fi
	ports=$(jq -er '.listeners|join(" ")' ./udp4/udp4.json) || fail ports 65
	if [ -n "$ports" ]; then
		[ -x "$proc" ] || fail preflight 65
		udp4_prepare
	fi
	md5sum ./udp4/udp4.json ./udp4/mangle.add ./udp4/mangle.del ./udp4/filter.add ./udp4/filter.del >./tables.md5 || fail journal 70
	trap 'rc=$?; udp4_exit' EXIT
	echo "$id" >./udp4.owned || fail journal 70
	for item in $sets; do
		ipset create "$item" hash:ip family inet hashsize 64 maxelem 1 || fail set_exists 75
		: >"./$item.owned" || { ipset destroy "$item"; fail journal 70; }
	done
	iptables-restore -n -t <./udp4/filter.add && iptables-restore -n -t <./udp4/mangle.add || fail rules_invalid 65
	: >./filter.intent && iptables-restore -n <./udp4/filter.add || fail filter_failed 70
	if [ -n "$ports" ]; then
		udp4_route || fail route_failed 70
		env -i PATH="$PATH" "xray.location.asset=/koolshare/ss/rules_ng2/dat" ./udp4-core run -c "$root/listeners.json" \
			</dev/null >/dev/null 2>&1 5<&- 6<&- 7<&- 8<&- 9<&- &
		pid=$!
		ticks=$(udp4_ticks "$pid")
		[ -n "$ticks" ] && echo "$pid $ticks" >./worker || fail worker_failed 70
		for port in $ports; do
			"$proc" wait --pid "$pid" --proto udp4 --port "$port" --timeout-ms 3000 >/dev/null 2>&1 &&
				[ "$("$proc" owners --proto udp4 --ports "$port" --pids all)" = "$port $pid" ] || fail not_ready 70
		done
		udp4_owned || fail worker_changed 70
	fi
	: >./mangle.intent && iptables-restore -n <./udp4/mangle.add || fail mangle_failed 70
	exec 9<&- 8<&- 7<&- 6<&-
	echo 'udp4: ready'
	IFS= read -r -t 90 msg || :
	return 0
}
