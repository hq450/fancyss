#!/bin/sh
# Shared by locked service and isolated test adapters. An immutable generation
# owns its credentials; the small manifest is the only publication point.
# No global PID files, restart, port cleanup or generated shell scripts.
h_now() { awk '{print int($1)}' /proc/uptime; }
h_start() {
	# stat field 22 after the last closing parenthesis of comm.
	awk '{sub(/^.*\) /,"");if ($1!="Z" && $1!="X") print $20}' "/proc/$1/stat" 2>/dev/null
}
h_binary() {
	case "$1" in
	ssr) echo "$bins/rss-local" ;;
	tuic) echo "$bins/tuic-client" ;;
	anytls) echo "$bins/anytls-zig" ;;
	*) return 1 ;;
	esac
}

h_exe_match() {
	local pid="$1" bin="$2" argv0 cwd
	if [ -e "/proc/$pid/exe" ]; then
		[ "/proc/$pid/exe" -ef "$bin" ]
		return $?
	fi
	# Linux 2.6.36 (arm): UPX-packed C/Rust binaries unmap the packed file after
	# in-memory decompression, leaving /proc/$pid/exe as a dangling symlink.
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

# A missing PID is harmless on removal. An unproved owner is not.
h_check() {
	local op="$1" entry="$2" proto gen file pid ticks ports_csv bin cfg port n old_ifs
	read -r proto gen file pid ticks ports_csv <<-EOF
	$(printf '%s\n' "$entry" | jq -er '[.protocol,.gen,.config,.pid,.ticks,([.nodes[].port|tostring]|join(","))]|@tsv')
	EOF
	case "$pid:$ticks" in :*|*:|*[!0-9:]*) return 1 ;; esac
	[ "$pid" -gt 1 ] && [ "$ticks" -gt 0 ] || return 1
	printf '%s\n' "$gen/$file" | grep -Eq '^h-[0-9]+-[0-9]+/helper-[0-9]+\.json$' || return 1
	bin=$(h_binary "$proto") || return 1
	cfg="$root/$gen/material/$file"
	if [ ! -d "/proc/$pid" ] || grep -q '^State:.*Z' "/proc/$pid/status" 2>/dev/null; then [ "$op" = stop ]; return; fi
	[ "$(h_start "$pid")" = "$ticks" ] &&
		h_exe_match "$pid" "$bin" &&
		tr '\000' '\n' <"/proc/$pid/cmdline" | awk -v f="$cfg" 'prev=="-c" && $0==f {yes=1} {prev=$0} END {exit !yes}' || return 1
	if [ "$op" = stop ]; then
		[ "$(h_start "$pid")" = "$ticks" ] && h_exe_match "$pid" "$bin" || return 1
		if type eng_log >/dev/null 2>&1; then eng_log "关闭辅助代理进程 ${proto}（PID ${pid}）..."; fi
		kill -TERM "$pid" 2>/dev/null || [ ! -d "/proc/$pid" ] || return 1
		for n in 1 2 3 4 5 6 7 8 9 10; do
			[ "$(h_start "$pid")" = "$ticks" ] || return 0
			if type usleep >/dev/null 2>&1; then usleep 100000; else sleep 0.1 2>/dev/null || sleep 1; fi
		done
		return 1
	fi
	regular "$cfg" || return 1
	[ -n "$ports_csv" ] || return 1
	old_ifs=$IFS
	IFS=,
	set -- $ports_csv
	IFS=$old_ifs
	for port in "$@"; do
		[ "$("$proc" owners --proto tcp4 --ports "$port" --pids all --bind local4)" = "$port $pid" ] || return 1
		# --bind local4 also accepts wildcards. A sidecar must be loopback-only.
		awk -v p="$(printf '%04X' "$port")" '
			$2=="0100007F:"p && $4=="0A" {ok++}
			$2~(":"p"$") && $4=="0A" {n++}
			END {exit !(ok==1 && n==1)}' /proc/net/tcp /proc/net/tcp6 || return 1
	done
	[ "$(h_start "$pid")" = "$ticks" ] && h_exe_match "$pid" "$bin"
}

h_stop_rows() {
	local row
	while IFS= read -r row; do
		[ -z "$row" ] || h_check stop "$row" || return 1
	done
}

h_clean_dir() {
	local dir="$1" file
	printf '%s\n' "$dir" | grep -Eq '^h-[0-9]+-[0-9]+$' || return 1
	private_dir "$dir" && regular "$dir/owner" && [ "$(cat "$dir/owner")" = "$id" ] || return 1
	for file in material cold; do
		[ -d "$dir/$file" ] || continue
		private_dir "$dir/$file" || return 1
		case "$file" in
		material)
			# A failed host prepare may leave all or part of the private bundle.
			rm -f "$dir/material/runtime.json" "$dir/material/xray-request.json" "$dir"/material/helper-[0-9]*.json \
				"$dir/material/core.json" "$dir/material/standalone.json" \
				"$dir/material/xray.json" "$dir/material/rules.json" "$dir/material/cold.receipt" \
				"$dir/material/dual.json" "$dir"/material/v[46].*.add "$dir"/material/v[46].*.del \
				"$dir/material/ondemand.receipt" "$dir/material/sources.json" "$dir"/material/shunt_od_static*.txt "$dir"/material/shunt_ondemand_*.txt \
				"$dir/material/regular.tokens" "$dir/material/ordinary.tokens" ;;
		cold) rm -f "$dir/cold/xray.json" "$dir/cold/rules.json" "$dir/cold/receipt.json" ;;
		esac
		rmdir "$dir/$file" || return 1
	done
	rm -f "$dir"/new "$dir"/rows "$dir"/request "$dir"/envelope "$dir"/prior "$dir"/leases "$dir"/stage "$dir"/next "$dir"/bundle.out "$dir"/bundle.err "$dir"/xray.err || return 1
	rm -f "$dir/owner" && rmdir "$dir"
}

h_gc() {
	local dir keep_dirs=""
	if [ -f helpers.json ]; then
		keep_dirs=$(jq -r '[.gen, .active[].gen, .retiring[].gen] | map(select(type=="string" and length>0)) | unique | join(" ")' helpers.json 2>/dev/null) || return 1
	fi
	for dir in h-[0-9]*; do
		[ -d "$dir" ] && private_dir "$dir" && regular "$dir/owner" && [ "$(cat "$dir/owner")" = "$id" ] || continue
		case " $keep_dirs " in *" $dir "*) continue ;; esac
		h_clean_dir "$dir" || return 1
	done
}

h_cancel() {
	local gen="$1"
	private_dir "$gen" && regular "$gen/owner" && [ "$(cat "$gen/owner")" = "$id" ] || return 1
	if [ -f helpers.json ] && [ "$(jq -r .gen helpers.json)" = "$gen" ]; then
		rm -f helpers.pending
		return
	fi
	if [ -f "$gen/new" ]; then h_stop_rows <"$gen/new" || return 1; fi
	h_clean_dir "$gen" && rm -f helpers.pending
}

h_stage() {
	local gen="$1" entry proto file cfg port bin pid ticks ports r prior previous
	local bridge="$2" instance="$3" candidate wait_ms req_file="./request.json" err_msg
	[ "$compiler" != shunt-live ] || req_file="./change/request"
	regular "$req_file" && regular "$tool" && regular "$proc" || fail missing_tool 64
	# The host passes the original snapshot bytes directly to the strict
	# bundle reader. The independent commands still need their own preflight.
	if [ -z "$bridge" ]; then
		prior=$("$tool" shunt-plan --stdin <"$req_file") || {
			printf '%s\n' "$prior" | jq -c '{ok,errors:[.errors[]|{code,field,used,limit}]}' >&2
			fail invalid_plan 65
		}
	fi
	mkdir "$gen" && echo "$id" >"$gen/owner" || fail generation 70
	echo "$gen" >helpers.pending || fail journal 70
	# ash unwinds function locals before its EXIT trap.
	h_pending=$gen
	trap 'r=$?; trap - EXIT; h_cancel "$h_pending" || r=70; exit "$r"' EXIT
	printf '%s\n' "$state" >"$gen/prior" || exit 70
	jq -c '.active[],.retiring[]' "$gen/prior" >"$gen/rows" || exit 70
	: >"$gen/leases" || exit 70
	while IFS= read -r entry; do
		if h_check ready "$entry"; then printf '%s\n' "$entry" >>"$gen/leases" || exit 70; fi
	done <"$gen/rows"
	ports=$("$proc" avail-ports --count 32 --min 12000 --max 31999) || fail no_ports 65
	if [ -n "$bridge" ]; then
		case "$compiler" in shunt-cold|shunt-live) ;; *) fail invalid_scope 65 ;; esac
		printf '%s\n' "$ports" | jq -ecs --slurpfile leases "$gen/leases" --arg i "$bridge" --arg id "$instance" '
			{leases:$leases, availablePorts:map(select(.!=23456)), ingress:{bridge:$i,id:$id}}' >"$gen/envelope" || exit 70
		# Join two independently delimited objects without a jq round trip
		# through a potentially large profile or user-supplied node material.
		{ printf '{"snapshot":' && cat "$req_file" && sed 's/^{/,/' "$gen/envelope"; } >"$gen/request" || exit 70
		if ! "$tool" shunt-bundle --bin-dir "$bins" --dat-dir "$dat" --stdin \
			--output-dir "$root/$gen/material" <"$gen/request" >"$gen/bundle.out" 2>"$gen/bundle.err"; then
			err_msg=$(jq -r '.errors[0] | select(.!=null) | [(.code//empty), (.message//empty)] | join(" ")' "$gen/bundle.out" 2>/dev/null)
			[ -n "$err_msg" ] && fail "material_rejected: $err_msg" 65 || fail material_rejected 65
		fi
		candidate="$root/$gen/material/xray.json"
	else
		printf '%s\n' "$ports" | jq -es --slurpfile leases "$gen/leases" --slurpfile req "$req_file" '
			{snapshot:$req[0], leases:$leases, availablePorts:map(select(.!=23456))}' >"$gen/request" || exit 70
		if ! "$tool" shunt-runtime --bin-dir "$bins" --stdin --output-dir "$root/$gen/material" <"$gen/request" >"$gen/bundle.out" 2>"$gen/bundle.err"; then
			err_msg=$(jq -r '.errors[0] | select(.!=null) | [(.code//empty), (.message//empty)] | join(" ")' "$gen/bundle.out" 2>/dev/null)
			[ -n "$err_msg" ] && fail "material_rejected: $err_msg" 65 || fail material_rejected 65
		fi
		if [ "$(jq -r '.standalone // false' "$gen/material/runtime.json" 2>/dev/null)" != true ]; then
			"$tool" "$compiler" --stdin --output-dir "$root/$gen/cold" <"$gen/material/xray-request.json" >/dev/null ||
				fail candidate_rejected 65
			candidate="$root/$gen/cold/xray.json"
		else
			candidate=""
		fi
	fi
	# Bridge cold-start and live hot-reload validate config directly during
	# xray startup / xray api ado with atomic rollback. Skipping a redundant
	# UPX xray -test saves ~1s on every router start, restart and hot reload.
	if [ -z "$bridge" ] && [ "$compiler" != shunt-live ] && [ -n "$candidate" ]; then
		if ! env -i PATH="$PATH" "xray.location.asset=${dat:-/koolshare/ss/rules_ng2/dat}" "$bins/xray" run -test -c "$candidate" </dev/null >"$gen/xray.err" 2>&1; then
			err_msg=$(grep -m1 -E 'Failed to|Error|error' "$gen/xray.err" 2>/dev/null || true)
			[ -n "$err_msg" ] && fail "xray_rejected: $err_msg" 65 || fail xray_rejected 65
		fi
	fi
	# Never evict an old outlet to make space. Include retiring processes
	# in the peak count. A lease returning within the grace period is reused.
	jq -e --slurpfile known "$gen/leases" '
		.limits as $l | ($known + [.groups[]|select(.reused|not)]) as $peak |
		([$peak[]|select(.protocol=="ssr")]|length)<=$l.maxSsr and
		([$peak[]|select(.protocol=="tuic")]|length)<=$l.maxTuic and
		($l.maxSidecarProcesses==null or ($peak|length)<=$l.maxSidecarProcesses)
	' "$gen/material/runtime.json" >/dev/null || fail peak_quota 65
	: >"$gen/new" && : >"$gen/stage" || exit 70
	local reused tab
	tab=$(printf '\t')
	jq -r --slurpfile prev "$gen/leases" '
		.groups[] |
		if .reused then
			. as $new |
			([ $prev[] | select(.key==$new.key and .digest==$new.digest) ] |
				if length != 1 then error("invalid_reuse") else .[0] end) as $old |
			($old | .nodes=$new.nodes | .reused=true | del(.after)) as $resolved |
			["true", ($new.protocol//""), $new.config, (($new.nodes[0].port//0)|tostring), ($resolved.gen+"/material/"+$resolved.config), ($resolved|tojson)] | @tsv
		else
			["false", .protocol, .config, (.nodes[0].port|tostring), "-", (.|tojson)] | @tsv
		end
	' "$gen/material/runtime.json" >"$gen/rows" || fail invalid_reuse 70
	while IFS="$tab" read -r reused proto file port previous entry; do
		[ -n "$reused" ] || continue
		if [ "$reused" = true ]; then
			cmp -s "$gen/material/$file" "$previous" || fail helper_config_changed 75
		else
			bin=$(h_binary "$proto") || fail unknown_process 70
			cfg="$root/$gen/material/$file"
			regular "$cfg" || fail bad_material 70
			set -- -c "$cfg"
			[ "$proto" != ssr ] || set -- -b 127.0.0.1 -l "$port" -c "$cfg" -u
			(trap '' HUP; exec "$bin" "$@") </dev/null >/dev/null 2>&1 5<&- 6<&- 7<&- 8<&- 9<&- &
			pid=$!
			ticks=$(h_start "$pid")
			[ -n "$ticks" ] || fail start_failed 69
			if type eng_log >/dev/null 2>&1; then eng_log "启动辅助代理进程 ${proto}（本地 127.0.0.1:${port}，PID ${pid}）..."; fi
			entry=$(printf '%s\n' "$entry" | jq -ce --arg gen "$gen" --arg ticks "$ticks" --argjson pid "$pid" \
				'.+{gen:$gen,ticks:$ticks,pid:$pid}') || exit 70
			printf '%s\n' "$entry" >>"$gen/new" || exit 70
			# TUIC connects before opening its listener. Give only newly
			# spawned TUIC relays the main client's startup budget. Live
			# leases skip this wait and must still pass h_check below.
			wait_ms=3000
			[ "$proto" != tuic ] || wait_ms=10000
			"$proc" wait --pid "$pid" --port "$port" --proto tcp4 --timeout-ms "$wait_ms" >/dev/null 2>&1 || fail start_failed 69
		fi
		h_check ready "$entry" || fail not_ready 69
		printf '%s\n' "$entry" >>"$gen/stage" || exit 70
	done <"$gen/rows"
	trap - EXIT
	[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] || echo 'helpers: staged'
}

h_commit() {
	local gen="$1" row now grace=15 req_file="./request.json"
	[ "$compiler" != shunt-live ] || req_file="./change/request"
	regular "$gen/stage" && regular "$gen/prior" || fail incomplete 70
	regular "$req_file" && [ "$(cat "$gen/prior")" = "$state" ] &&
		jq -e --slurpfile req "$req_file" '($req|length)==1 and .snapshot==$req[0]' "$gen/request" >/dev/null || fail stale 75
	while IFS= read -r row; do h_check ready "$row" || fail not_ready 69; done <"$gen/stage"
	now=$(h_now) || exit 70
	# A cold replacement already drained the previous Xray process.
	[ "$compiler" != shunt-cold ] || grace=0
	jq -ce --arg g "$gen" --argjson deadline "$((now + grace))" --slurpfile active "$gen/stage" '
		def keep: . as $old | all($active[]; .pid!=$old.pid or .ticks!=$old.ticks);
		{version:1,gen:$g,active:$active,
		 retiring:([.retiring[]|select(keep)]+[.active[]|select(keep)|.after=$deadline])}
	' "$gen/prior" >"$gen/next" && mv -f "$gen/next" helpers.json || fail publish_failed 70
	rm -f helpers.pending
	h_gc || fail cleanup_required 70
	if [ "$compiler" = shunt-cold ]; then h_reap || fail cleanup_required 70; else h_schedule; fi
	[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] || echo 'helpers: committed'
}

# Do not inherit any writer lock during the grace period. Re-enter through
# the same lock order and re-read the ledger; another commit can cancel GC.
h_schedule() {
	[ -f helpers.json ] && jq -e '.retiring|length>0' helpers.json >/dev/null || return 0
	local mode="$compiler"
	(
		trap - EXIT
		trap '' HUP
		exec 9<&- 8<&- 7<&- 6<&- 5<&-
		sleep 16
		# A separate shell must own its own /proc/$$/fd checks. ash keeps
		# the initial shell's $$ in subshells, even after that shell exits.
		for attempt in 1 2 3 4; do
			[ . -ef "$root" ] && private_dir . && regular ./helpers.json || exit 0
			if [ "$mode" = shunt-live ]; then
				[ -f /koolshare/ss/ss_shunt_engine.sh ] || exit 0
				/bin/sh /koolshare/ss/ss_shunt_engine.sh reap && exit 0
			else
				regular "$launcher" || exit 0
				FSS_SHUNT_TRIAL=1 /bin/sh "$launcher" helpers-reap "$root" && exit 0
			fi
			[ "$?" = 75 ] || exit 1
			sleep 1
		done
	) </dev/null >/dev/null 2>&1 &
}

h_reap() {
	local now row
	[ -f helpers.json ] || return 0
	now=$(h_now) || return 1
	jq -c --argjson now "$now" '.retiring[]|select(.after<=$now)' helpers.json | h_stop_rows || return 1
	jq -ce --argjson now "$now" '.retiring|=map(select(.after>$now))' helpers.json >"reap.$$.tmp" &&
		mv -f "reap.$$.tmp" helpers.json && h_gc
}

fss_shunt_helpers() (
	launcher="$root/trial.sh"
	[ -e "$launcher" ] || launcher=/koolshare/ss/ss_shunt_trial.sh
	bins=/koolshare/bin
	proc=/koolshare/bin/proc-tool
	local compiler=shunt-xray gen="" state='{"version":1,"gen":"","active":[],"retiring":[]}'
	trap 'exit 1' INT HUP TERM
	case "${2:-}" in
	cold) compiler=shunt-cold ;;
	live) compiler=shunt-live ;;
	esac
	if [ -e helpers.json ] || [ -L helpers.json ]; then
		regular helpers.json && jq -e '.version==1 and (.active|type=="array") and (.retiring|type=="array")' helpers.json >/dev/null || fail invalid_state 70
		state=$(cat helpers.json) || exit 70
	fi
	if [ -e helpers.pending ] || [ -L helpers.pending ]; then
		regular helpers.pending && read -r gen <helpers.pending &&
			printf '%s\n' "$gen" | grep -Eq '^h-[0-9]+-[0-9]+$' && private_dir "$gen" &&
			regular "$gen/owner" && [ "$(cat "$gen/owner")" = "$id" ] || fail invalid_pending 70
	fi
	case "$1" in
	helpers-status) printf '%s\n' "$state" ;;
	helpers-stage)
		[ -z "$gen" ] || fail pending 75
		# A resident controller can prepare multiple generations per second.
		local seq
		seq=$(h_now) || exit 70
		while [ -e "h-$seq-$$" ]; do seq=$((seq + 1)); done
		h_stage "h-$seq-$$" "${3:-}" "${4:-}" ;;
	helpers-commit)
		[ -n "$gen" ] || fail no_candidate 64
		h_commit "$gen" ;;
	helpers-abort)
		[ -z "$gen" ] || h_cancel "$gen" || fail cleanup_required 70
		h_schedule ;;
	helpers-reap)
		[ -z "$gen" ] || fail pending 75
		h_reap || fail cleanup_required 70 ;;
	helpers-clear)
		[ -z "$gen" ] || h_cancel "$gen" || fail cleanup_required 70
		printf '%s\n' "$state" | jq -c '.active[],.retiring[]' | h_stop_rows || fail cleanup_required 70
		rm -f helpers.json && h_gc || fail cleanup_required 70
		[ "${FSS_HOST_VERBOSE_LOG:-0}" = 1 ] || echo 'helpers: cleared' ;;
	esac
)

trial_helpers() { fss_shunt_helpers "$@"; }
