#!/bin/sh
# B13: foreground only, no DBus, no global chain flush. Caller owns the
# locked B09 directory. A closed control pipe or time limit ends the trial.
tcp4_ticks() {
	awk '{sub(/^.*\) /,""); if ($1!="Z" && $1!="X") print $20}' "/proc/$1/stat" 2>/dev/null
}

tcp4_chain() {
	iptables -t "$1" -nL "$2" >/dev/null 2>&1
}

tcp4_owned() {
	[ "$(tcp4_ticks "$pid")" = "$ticks" ] &&
		{ [ "/proc/$pid/exe" -ef ./tcp4-core ] || { [ -L "/proc/$pid/exe" ] && [ ! -e "/proc/$pid/exe" ] && [ "$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | sed -n '1p')" -ef ./tcp4-core ]; }; } &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$root/listeners.json"
}

tcp4_restore() {
	local pid ticks n
	[ -e ./tcp4.owned ] || return 0
	regular ./tcp4.owned && [ "$(cat ./tcp4.owned)" = "$id" ] || return 1
	regular ./tables.md5 && md5sum -c ./tables.md5 >/dev/null || return 1
	# Undo the hook before stopping the private core. Keep INPUT guarded
	# until all its sockets close. Each inverse uses exact rule specs.
	if [ -f ./nat.intent ] && tcp4_chain nat "$chain"; then
		iptables-restore -n <./tcp4/nat.del || return 1
	fi
	if [ -f ./worker ]; then
		regular ./worker && read -r pid ticks <./worker || return 1
		case "$pid:$ticks" in :*|*:|*[!0-9:]*) return 1 ;; esac
		[ "$pid" -gt 1 ] && [ "$ticks" -gt 0 ] || return 1
		if [ -n "$(tcp4_ticks "$pid")" ]; then
			tcp4_owned || return 1
			kill -TERM "$pid" || return 1
			for n in 1 2 3 4 5; do
				[ -n "$(tcp4_ticks "$pid")" ] || break
				sleep 1
			done
			[ -z "$(tcp4_ticks "$pid")" ] || return 1
		fi
	fi
	if [ -f ./filter.intent ] && tcp4_chain filter "$guard"; then
		iptables-restore -n <./tcp4/filter.del || return 1
	fi
	if tcp4_chain nat "$chain" || tcp4_chain filter "$guard"; then return 1; fi
	rm -f ./worker ./nat.intent ./filter.intent ./tcp4.owned
}

tcp4_exit() {
	trap - EXIT
	trap '' INT HUP TERM
	if tcp4_restore; then
		echo 'tcp4: restored'
	else
		echo 'tcp4: recovery_required' >&2
		rc=70
	fi
	exit "$rc"
}

trial_tcp4() {
	chain="F13_$(printf '%.12s' "$id")"
	guard="${chain}_I"
	if [ "$1" = tcp4-recover ]; then
		tcp4_restore || fail recovery_required 70
		echo 'tcp4: clean'
		return 0
	fi
	[ ! -e ./tcp4.owned ] && [ ! -e ./tcp4 ] && [ ! -e ./cold ] || fail pending 75
	regular ./xray-request.json && regular ./scope.json && regular "$tool" || fail request 64
	"$tool" shunt-xray --stdin --output-dir "$root/cold" <./xray-request.json >/dev/null || fail candidate_rejected 65
	jq -ce --slurpfile scope ./scope.json 'select(($scope|length)==1) |
		{snapshot,plan,scope:$scope[0]}' ./xray-request.json |
		"$tool" shunt-tcp4 --stdin --output-dir "$root/tcp4" >/dev/null || fail invalid_tcp4 65
	jq -e --arg root "$chain" --slurpfile receipt ./cold/receipt.json '
		.root==$root and .planDigest==$receipt[0].planDigest and (.listeners|length)>0' ./tcp4/tcp4.json >/dev/null ||
		fail plan_mismatch 65
	local iface src gw ports port pid ticks msg
	iface=$(jq -r .scope.interface ./tcp4/tcp4.json)
	src=$(jq -r .scope.source ./tcp4/tcp4.json)
	gw=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$gw" ] && ip route get "$src" | awk -v i="$iface" '{for(n=1;n<NF;n++) if($n=="dev" && $(n+1)==i) found=1}END{exit !found}' ||
		fail wrong_interface 65
	ports=$(jq -r '.listeners|join(" ")' ./tcp4/tcp4.json)
	local proc=/koolshare/bin/proc-tool
	[ -x "$proc" ] && [ -n "$ports" ] || fail preflight 65
	for port in $ports; do
		[ -z "$("$proc" inodes --proto tcp --ports "$port")" ] || fail listener_busy 75
	done
	if tcp4_chain nat "$chain" || tcp4_chain filter "$guard"; then fail chain_exists 75; fi
	# Keep B11 route tags, conditions and actual outbounds. The production
	# core keeps both loopback services. Bind TCP to this interface IP only.
	jq -ce --arg gw "$gw" --arg log "$root/access.log" --slurpfile table ./tcp4/tcp4.json '
		del(.api,.stats,.policy) |
		.log={access:$log,error:"none",loglevel:"warning"} |
		.inbounds |= (map(select(.tag!="api-in" and .tag!="socks-in")) |
			map(.listen=$gw | .settings.network="tcp" |
			if .tag=="tproxy-in" then .port=$table[0].scope.sharedPort else . end)) |
		.routing.rules |= map(select(.ruleTag!="fss_api_in" and .ruleTag!="fss_socks_in")) |
		select(([.inbounds[].port]|sort)==($table[0].listeners|sort))
	' ./cold/xray.json >./listeners.json || fail listener_config 65
	[ ! -e ./tcp4-core ] && [ ! -L ./tcp4-core ] && cp /koolshare/bin/xray ./tcp4-core &&
		chmod 700 ./tcp4-core && cmp -s /koolshare/bin/xray ./tcp4-core || fail binary 65
	env -i PATH="$PATH" "xray.location.asset=/koolshare/ss/rules_ng2/dat" ./tcp4-core run -test -c ./listeners.json >/dev/null 2>&1 || fail xray_rejected 65
	md5sum ./tcp4/nat.add ./tcp4/nat.del ./tcp4/filter.add ./tcp4/filter.del >./tables.md5 || fail journal 70
	trap 'rc=$?; tcp4_exit' EXIT
	echo "$id" >./tcp4.owned && : >./filter.intent || fail journal 70
	iptables-restore -n <./tcp4/filter.add || fail filter_failed 70
	env -i PATH="$PATH" "xray.location.asset=/koolshare/ss/rules_ng2/dat" ./tcp4-core run -c "$root/listeners.json" \
		</dev/null >/dev/null 2>&1 5<&- 6<&- 7<&- 8<&- 9<&- &
	pid=$!
	ticks=$(tcp4_ticks "$pid")
	[ -n "$ticks" ] && echo "$pid $ticks" >./worker || fail worker_failed 70
	for port in $ports; do
		"$proc" wait --pid "$pid" --proto tcp4 --port "$port" --timeout-ms 3000 >/dev/null 2>&1 &&
			[ "$("$proc" owners --proto tcp4 --ports "$port" --pids all)" = "$port $pid" ] || fail not_ready 70
	done
	tcp4_owned || fail worker_changed 70
	: >./nat.intent && iptables-restore -n <./tcp4/nat.add || fail nat_failed 70
	exec 9<&- 8<&- 7<&- 6<&-
	echo 'tcp4: ready'
	IFS= read -r -t 90 msg || :
	return 0
}
