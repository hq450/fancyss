#!/bin/sh
# B15. Two private test links only. Never call the v1 DBus fallback.
# Old xtables has no bounded -w. Retry only listing operations and only
# when another reader/writer holds its lock. Never replay a restore.
dual_list() {
	local result rc n=0
	while :; do
		if result=$("$1" -t "$2" -nL ${3:+"$3"} 2>&1); then
			printf '%s\n' "$result"
			return 0
		else
			rc=$?
		fi
		case "$result" in
			*"xtables lock"*) [ "$n" -lt 5 ] || return "$rc" ;;
			*) return "$rc" ;;
		esac
		n=$((n+1))
		if command -v usleep >/dev/null 2>&1; then usleep 100000; else sleep 0.1 2>/dev/null || sleep 1; fi
	done
}

dual_link() {
	ip -6 route get "$peer6" 2>/dev/null | awk -v name="$wan" '
		{for(i=1;i<NF;i++) if($i=="dev" && $(i+1)==name) seen=1} END{exit !seen}'
}

dual_probe() {
	local ready=false tables=false redirect=false mac=false sets=false rules=false tproxy=false
	local probe="B15p_$id"
	if dual_link; then ready=true; fi
	if ip -6 rule show >/dev/null 2>&1; then rules=true; fi
	if dual_list ip6tables filter FORWARD >/dev/null &&
		dual_list ip6tables mangle PREROUTING >/dev/null &&
		dual_list ip6tables nat PREROUTING >/dev/null; then tables=true; fi
	if printf '*nat\n-N %s\n-A %s -p tcp -j REDIRECT --to-ports 3341\nCOMMIT\n' "$probe" "$probe" |
		ip6tables-restore -n -t >/dev/null 2>&1; then redirect=true; fi
	if printf '*mangle\n-N %s\n-A %s -m mac --mac-source 02:00:00:15:00:01 -j RETURN\nCOMMIT\n' "$probe" "$probe" |
		ip6tables-restore -n -t >/dev/null 2>&1; then mac=true; fi
	if printf '*mangle\n-N %s\n-A %s -p udp -j TPROXY --on-port 3341 --tproxy-mark 0x07\nCOMMIT\n' "$probe" "$probe" |
		ip6tables-restore -n -t >/dev/null 2>&1; then tproxy=true; fi
	if ipset create "$probe" hash:ip family inet6 hashsize 64 maxelem 1 >/dev/null 2>&1; then
		if printf '*mangle\n-N %s\n-A %s -m set --match-set %s dst -j RETURN\nCOMMIT\n' "$probe" "$probe" "$probe" |
			ip6tables-restore -n -t >/dev/null 2>&1; then sets=true; fi
		ipset destroy "$probe" || return 1
	fi
	printf '{"ipv6Ready":%s,"ip6tables":%s,"redirectV6":%s,"xtMacV6":%s,"ipsetV6":%s,"policyRoutingV6":%s,"tproxyV6":%s}\n' \
		"$ready" "$tables" "$redirect" "$mac" "$sets" "$rules" "$tproxy"
}

dual_ticks() {
	awk '{sub(/^.*\) /,""); if ($1!="Z" && $1!="X") print $20}' "/proc/$1/stat" 2>/dev/null
}

dual_exe_match() {
	local pid="$1" bin="$2" argv0 cwd
	if [ -e "/proc/$pid/exe" ]; then
		[ "/proc/$pid/exe" -ef "$bin" ]
		return $?
	fi
	[ -L "/proc/$pid/exe" ] || return 1
	argv0=$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | sed -n '1p')
	[ -n "$argv0" ] || return 1
	case "$argv0" in
	/*) [ "$argv0" -ef "$bin" ] ;;
	*)
		[ "$argv0" -ef "$bin" ] && return 0
		cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null || true)
		[ -n "$cwd" ] && [ "$cwd/$argv0" -ef "$bin" ]
		;;
	esac
}

dual_core_owned() {
	[ "$(dual_ticks "$pid")" = "$ticks" ] && dual_exe_match "$pid" ./dual-core &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | grep -Fxq "$root/listeners.json"
}

dual_stop() {
	local pid ticks n
	[ -f ./worker ] || return 0
	regular ./worker && read -r pid ticks <./worker || return 1
	case "$pid:$ticks" in :*|*:|*[!0-9:]*) return 1 ;; esac
	[ "$pid" -gt 1 ] && [ "$ticks" -gt 0 ] || return 1
	if [ -n "$(dual_ticks "$pid")" ]; then
		dual_core_owned && kill -TERM "$pid" || return 1
		n=0
		while [ -n "$(dual_ticks "$pid")" ] && [ "$n" -lt 100 ]; do
			n=$((n+1))
			busybox usleep 50000 2>/dev/null || { sleep 1; n=$((n+19)); }
		done
		[ -z "$(dual_ticks "$pid")" ] || return 1
	fi
	rm ./worker
}

dual_select() {
	family=$1
	case "$family" in
	4) xt=iptables; addrtype=inet; suffix=32 ;;
	6) xt=ip6tables; addrtype=inet6; suffix=128 ;;
	*) return 1 ;;
	esac
	prefix="F15${family}_$key"
	dest=$(jq -er ".v$family.target" "$data") || return 1
	setnames=$(jq -er ".v$family.sets|join(\" \")" "$data") || return 1
}

dual_table() {
	local file="./dual/v$family.$1" marker="./v$family.$1.intent" tag table="$1" prev_del="${3:-}" root="" chains_re=""
	case "$1" in guard) tag=I; table=filter ;; nat) tag=N ;; mangle) tag=M ;; filter) tag=F ;; *) return 1 ;; esac
	case "$2" in
	check)
		if [ -n "$prev_del" ] && [ -f "$prev_del" ]; then
			if ! { sed '/^COMMIT$/d' "$prev_del" && sed '1d' "$file.add"; } | "$xt-restore" -n -t 2>/dev/null; then
				local prev_add="${prev_del%.del}.add"
				chains_re=$(awk '$1=="-N" && $2!="" {printf "%s%s", (n++?"|":""), $2}' "$prev_add" 2>/dev/null)
				[ -n "$chains_re" ] || return 1
				{
					"$xt" -t "$table" -S 2>/dev/null | awk -v tbl="$table" -v re="^-(A|N) (${chains_re})( |$)" -v jre=" -[jg] (${chains_re})( |$)" '
						$1=="-A" && ($0 ~ re || $0 ~ jre) { sub(/^-A /,"-D "); d[++nd]=$0; next }
						$1=="-N" && $0 ~ re { c[++nc]=$2 }
						END {
							print "*" tbl
							for (i=1; i<=nd; i++) print d[i]
							for (i=1; i<=nc; i++) print "-X " c[i]
						}
					'
					sed '1d' "$file.add"
				} | "$xt-restore" -n -t
			fi
		else
			"$xt-restore" -n -t <"$file.add"
		fi ;;
	add)
		[ ! -e "$marker" ] && : >"$marker" && "$xt-restore" -n <"$file.add" ;;
	del)
		[ -f "$marker" ] || return 0
		case "$prefix:$1" in
		SHADOWSOCKS*:guard) root="${prefix}_IN" ;;
		SHADOWSOCKS*:*) root="$prefix" ;;
		*) root="${prefix}_$tag" ;;
		esac
		chains_re=$(awk '$1=="-N" && $2!="" {printf "%s%s", (n++?"|":""), $2}' "$file.add" 2>/dev/null)
		[ -n "$chains_re" ] || chains_re="$root"
		if dual_list "$xt" "$table" "$root" >/dev/null; then
			if ! "$xt-restore" -n <"$file.del" 2>/dev/null; then
				# Third-party plugins (e.g. Tailscale) may add FORWARD jumps to SHADOWSOCKS(6).
				"$xt" -t "$table" -S 2>/dev/null | awk -v tbl="$table" -v re="^-(A|N) (${chains_re})( |$)" -v jre=" -[jg] (${chains_re})( |$)" '
					$1=="-A" && ($0 ~ re || $0 ~ jre) { sub(/^-A /,"-D "); d[++nd]=$0; next }
					$1=="-N" && $0 ~ re { c[++nc]=$2 }
					END {
						if (nd || nc) {
							print "*" tbl
							for (i=1; i<=nd; i++) print d[i]
							for (i=1; i<=nc; i++) print "-X " c[i]
							print "COMMIT"
						}
					}
				' | "$xt-restore" -n || return 1
			fi
		fi
		# A failed dump must not be mistaken for a successful removal.
		local dump
		dump=$(dual_list "$xt" "$table") || return 1
		printf '%s\n' "$dump" | grep -Eq "(^| )(${chains_re})( |$)" && return 1
		rm "$marker" ;;
	esac
}

dual_rule() {
	ip "-$family" rule "$1" to "$dest/$suffix" iif "$iface" fwmark 0x07 pref 10115 table 315
}

dual_routes() {
	local route="./v$family.route.owned" rule="./v$family.rule.owned" existing
	if [ "$1" = del ]; then
		if [ -f "$rule" ]; then dual_rule del && rm "$rule" || return 1; fi
		if [ -f "$route" ]; then
			ip "-$family" route del local "$dest/$suffix" dev lo table 315 && rm "$route" || return 1
		fi
		return 0
	fi
	[ "$(jq -r ".v$family.udpRoute" "$data")" = true ] || return 0
	[ -z "$(ip "-$family" route show table 315 2>/dev/null)" ] || return 1
	existing=$(ip "-$family" rule show) || return 1
	printf '%s\n' "$existing" | grep -Eq '^10115:|(lookup|table) 315( |$)' && return 1
	ip "-$family" route add local "$dest/$suffix" dev lo table 315 || return 1
	: >"$route" || { ip "-$family" route del local "$dest/$suffix" dev lo table 315; return 1; }
	dual_rule add || return 1
	: >"$rule" || { dual_rule del; return 1; }
}

dual_detach() {
	dual_select "$1" && dual_table nat del && dual_table mangle del && dual_table filter del && dual_routes del
}

dual_attach() {
	dual_select "$1" && dual_routes add && dual_table filter add && dual_table mangle add && dual_table nat add
}

dual_restore() {
	local ver item
	[ -e ./dual.owned ] || return 0
	regular ./dual.owned && [ "$(cat ./dual.owned)" = "$id" ] &&
		regular ./dual.md5 && md5sum -c ./dual.md5 >/dev/null || return 1
	if [ -f ./dual/v6.filter.add ]; then dual_detach 6 || return 1; fi
	dual_detach 4 && dual_stop || return 1
	for ver in 6 4; do
		[ -f "./dual/v$ver.filter.add" ] || continue
		dual_select "$ver" && dual_table guard del || return 1
		for item in $setnames; do
			[ -f "./$item.owned" ] || continue
			ipset destroy "$item" && rm "./$item.owned" || return 1
		done
	done
	rm ./dual.owned
}

dual_exit() {
	trap - EXIT
	trap '' INT HUP TERM
	if ! dual_restore; then
		echo 'dual: recovery_required' >&2
		rc=70
	elif [ "$rc" = 0 ]; then
		echo 'dual: restored'
	else
		echo 'dual: rolled_back' >&2
	fi
	exit "$rc"
}

dual_prepare() {
	local item table
	dual_select "$1" || return 1
	for item in $setnames; do
		[ ! -e "./$item.owned" ] && [ ! -L "./$item.owned" ] && od_create "$item" || return 1
	done
	for table in guard filter mangle nat; do
		dual_table "$table" check || return 1
	done
	dual_table guard add
}

dual_core() {
	local pid ticks proto port
	env -i PATH="$PATH" "xray.location.asset=/koolshare/ss/rules_ng2/dat" ./dual-core run -c "$root/listeners.json" \
		</dev/null >/dev/null 2>&1 5<&- 6<&- 7<&- 8<&- 9<&- &
	pid=$!
	ticks=$(dual_ticks "$pid")
	[ -n "$ticks" ] && echo "$pid $ticks" >./worker || return 1
	for port in $ports; do
		for proto in tcp udp; do
			"$proc" wait --pid "$pid" --proto "$proto" --port "$port" --timeout-ms 3000 >/dev/null 2>&1 &&
				[ "$("$proc" owners --proto "$proto" --ports "$port" --pids all)" = "$port $pid" ] || return 1
		done
	done
	dual_core_owned
}

dual_status() {
	# Test DNS is separate from the home's resolver. Publish the effective
	# directive together with the verdict, never modify the requested switch.
	local policy=none
	if [ "$effective" = false ]; then
		policy=proxy
		if ! dual_link; then policy=all; fi
	fi
	jq -cn --arg reason "$reason" --arg policy "$policy" --argjson six "$effective" \
		'{ipv6:$six,reason:$reason,filterAAAA:($six|not),dns:$policy}'
}

dual_watch() {
	local msg
	exec 9<&- 8<&- 7<&- 6<&-
	dual_status || return 1
	while IFS= read -r -t 90 msg; do
		[ "$msg" = refresh ] || break
		# Only a plan prepared for both families can resume without a replan.
		if [ "$six" = true ]; then
			take_shared
			if dual_link; then
				if [ "$effective" = false ]; then
					dual_attach 6 || return 1
					effective=true
					reason=""
				fi
			elif [ "$effective" = true ]; then
				dual_detach 6 || return 1
				effective=false
				reason=wan_not_ready
			fi
			exec 9<&- 8<&- 7<&- 6<&-
		fi
		dual_status || return 1
	done
	return 0
}

trial_dual() {
	local port probe
	key=$(printf '%.12s' "$id")
	data=./dual/dual.json
	proc=/koolshare/bin/proc-tool
	if [ "$1" = dual-recover ]; then
		if [ -f ./dual.owned ]; then
			iface=$(jq -er '.scope.interface' "$data") || fail journal 70
			dual_restore || fail recovery_required 70
		fi
		echo 'dual: clean'
		return 0
	fi
	regular ./scope.json || fail scope 64
	iface=$(jq -er '.scope.interface | select(test("^b15c[0-9a-f]{8}$"))' ./scope.json) || fail scope 64
	wan=b15w${iface#b15c}
	peer6=$(jq -er '.v6.target | select(test("^2001:db8:[0-9a-f:]+$"))' ./scope.json) || fail peer 64
	if [ "$1" = dual-probe ]; then
		dual_probe || fail probe 65
		return 0
	fi
	for marker in ./*.owned ./*.intent ./worker ./dual ./cold ./dual-core ./listeners.json; do
		[ ! -e "$marker" ] && [ ! -L "$marker" ] || fail pending 75
	done
	regular ./xray-request.json && regular "$tool" && [ -x "$proc" ] || fail request 64
	probe=$(dual_probe) || fail probe 65
	jq -e --argjson actual "$probe" '.snapshot.capabilities as $caps |
		$actual | to_entries | all(. as $entry | $caps[$entry.key] == $entry.value)' ./xray-request.json >/dev/null ||
		fail stale_capabilities 65
	"$tool" shunt-xray --stdin --output-dir "$root/cold" <./xray-request.json >/dev/null || fail candidate_rejected 65
	jq -ce --slurpfile s ./scope.json 'select(($s|length)==1) |
		{snapshot,plan,scope:$s[0].scope,v6:$s[0].v6}' ./xray-request.json |
		"$tool" shunt-dual --stdin --output-dir "$root/dual" >/dev/null || fail invalid_dual 65
	jq -e --arg key "$key" --slurpfile receipt ./cold/receipt.json '
		.scope.id==$key and .planDigest==$receipt[0].planDigest and (.listeners|length)>0 and
		(.filterAAAA == (.v6==null))' "$data" >/dev/null || fail plan_mismatch 65
	od_render ./xray-request.json "$root" /koolshare/bin || fail ondemand 65
	src=$(jq -er '.scope.source' "$data") || fail scope 65
	ip route get "$src" | awk -v name="$iface" '{for(i=1;i<NF;i++) if($i=="dev" && $(i+1)==name) ok=1}END{exit !ok}' || fail wrong_interface 65
	dst=$(jq -er '.scope.target' "$data") || fail scope 65
	ip route get "$dst" | awk -v name="$wan" '{for(i=1;i<NF;i++) if($i=="dev" && $(i+1)==name) ok=1}END{exit !ok}' || fail wrong_peer 65
	six=$(jq -r '.v6!=null' "$data")
	effective=$six
	reason=$(jq -r .reason "$data")
	ports=$(jq -er '.listeners|join(" ")' "$data") || fail ports 65
	for port in $ports; do
		[ -z "$("$proc" inodes --proto any --ports "$port")" ] || fail listener_busy 75
	done
	# followRedirect selects REDIRECT for TCP and enables IP_TRANSPARENT
	# and receipt of the original destination for UDP in this Xray build.
	jq -ce --arg log "$root/access.log" --slurpfile table "$data" '
		del(.api,.stats,.policy) |
		.log={access:$log,error:"none",loglevel:"warning"} |
		.inbounds |= (map(select(.tag!="api-in" and .tag!="socks-in")) |
			map(if .tag=="tproxy-in" then .port=$table[0].scope.sharedPort else . end)) |
		.routing.rules |= map(select(.ruleTag!="fss_api_in" and .ruleTag!="fss_socks_in")) |
		select(([.inbounds[].port]|sort)==($table[0].listeners|sort))
	' ./cold/xray.json >./listeners.json || fail listener_config 65
	cp /koolshare/bin/xray ./dual-core && chmod 700 ./dual-core && cmp -s /koolshare/bin/xray ./dual-core || fail binary 65
	env -i PATH="$PATH" "xray.location.asset=/koolshare/ss/rules_ng2/dat" ./dual-core run -test -c ./listeners.json >/dev/null 2>&1 || fail xray_rejected 65
	md5sum ./dual/* ./ondemand/* >./dual.md5 || fail journal 70
	trap 'rc=$?; dual_exit' EXIT
	echo "$id" >./dual.owned || fail journal 70
	dual_prepare 4 || fail guard4 70
	if [ "$six" = true ]; then dual_prepare 6 || fail guard6 70; fi
	dual_core || fail not_ready 70
	dual_attach 4 || fail attach4 70
	if [ "$six" = true ]; then dual_link && dual_attach 6 || fail attach6 70; fi
	dual_watch || fail refresh 70
	return 0
}
