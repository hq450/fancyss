#!/bin/sh
# B10 library, entered only under the B09 directory and writer locks. All
# files below live in the locked trial directory. No signal or service API.
slot_scan() {
	local pid ticks extra
	if [ -e ./worker.pid ] || [ -L ./worker.pid ]; then
		regular ./worker.pid && regular ./slot-holder || return 1
		read -r pid ticks extra <./worker.pid || return 1
		case "$pid:$ticks" in :*|*:|*[!0-9:]*) return 1 ;; esac
		[ -z "$extra" ] || return 1
		"$proc" slot-scan --owner "$pid" "$ticks" "$root/slot-holder"
	else
		"$proc" slot-scan
	fi
}

# One canonical record. A bad, non-canonical or duplicate-key ledger must
# not be treated as an empty pool. Retired slots are unavailable until reap.
slot_load() {
	local saved
	if [ ! -e ./port_slots.json ] && [ ! -L ./port_slots.json ]; then
		echo '{"retired":[],"slots":{},"version":1}'
		return
	fi
	regular ./port_slots.json || return 1
	saved=$(jq -cSes '
		def port: type=="number" and floor==. and .>=3341 and .<=3399;
		select(length==1) | .[0] |
		select(keys==["retired","slots","version"] and .version==1 and
		  (.slots|type=="object") and (.retired|type=="array") and
		  (.slots|keys|all(test("^[A-Za-z0-9_-]{1,64}$"))) and
		  ([.slots[],.retired[]] | all(port) and length==(unique|length)))
	' ./port_slots.json) || return 1
	[ "$saved" = "$(cat ./port_slots.json)" ] || return 1
	printf '%s\n' "$saved"
}

slot_publish() {
	local next="$1"
	if [ "$next" = "$prior" ] && [ -f ./port_slots.json ]; then
		echo 'slots: unchanged'
		return
	fi
	# A single rename is the publication point. Never reuse a stale temp
	# path, nor replace an externally modified ledger.
	[ "$(slot_load)" = "$prior" ] || fail stale_slots 75
	(umask 077; set -C; printf '%s\n' "$next" >"./slots.$$.tmp") || fail write_slots 70
	mv -f "./slots.$$.tmp" ./port_slots.json || { rm -f "./slots.$$.tmp"; fail publish_slots 70; }
	echo 'slots: committed'
}

slot_plan() {
	local input plan rc
	regular "$tool" && [ -x "$tool" ] && regular ./request.json || fail slot_input 64
	# Strict parsing before jq (which otherwise collapses duplicate keys).
	"$tool" shunt-plan --stdin <./request.json >/dev/null || fail invalid_plan 65
	input=$(printf '%s\n%s\n' "$prior" "$scan" | jq -ces --slurpfile req ./request.json '
		.[0] as $old | .[1] as $live |
		[$live.rows[] | select(.owned) | .port] as $owned |
		$req[0] | select((has("slots") or has("occupiedPorts")) | not) |
		.slots=$old.slots |
		.occupiedPorts=($old.retired + ($live.draining - $owned) +
		  [$live.rows[] | select(.owned|not) | .port] | unique)
	') || fail slot_input 64
	plan=$(printf '%s\n' "$input" | "$tool" shunt-plan --stdin)
	rc=$?
	if [ "$rc" != 0 ]; then
		printf '%s\n' "$plan"
		fail blocked 65
	fi
	printf '%s\n%s\n' "$prior" "$plan" | jq -ces '
		select(length==2 and .[1].ok==true and .[1].routingCompiled==true and
		  .[1].offline==true and .[1].schemaVersion==2 and .[1].planVersion==1) |
		{prior:.[0],plan:.[1]}'
}

# A wildcard IPv6 socket blocks both families during allocation, but is
# not evidence that IPv4 works. Require explicit per-family test listeners.
slot_commit() {
	local fresh="$1" next
	regular ./candidate.json || fail missing_candidate 64
	printf '%s\n' "$fresh" | jq -es --slurpfile c ./candidate.json \
		'length==1 and ($c|length)==1 and .[0]==$c[0]' >/dev/null || fail stale_candidate 75
	next=$(printf '%s\n%s\n' "$fresh" "$scan" | jq -ceSs '
		.[0].plan as $p | .[0].prior as $old | .[1] as $scan |
		[$p.listeners[] | select(.port>=3341 and .port<=3399) |
		  .port as $port | (if .ipv4 then "4" else empty end, if .ipv6 then "6" else empty end) as $af |
		  (if .tcp then "tcp" else empty end, if .udp then "udp" else empty end) |
		  [$port,.+$af]] | sort as $expected |
		[$scan.rows[] | select(.port>=3341 and .port<=3399 and .owned) | [.port,.proto]] |
		select(sort==$expected) |
		[$p.devices[].deviceId] as $ids |
		[$p.slots[] | .deviceId as $key | .port as $port |
		  select(($ids|index($key))!=null and $port!=null and ($old.retired|index($port))==null) |
		  {key:$key,value:$port}] | from_entries as $now |
		{version:1,slots:$now,retired:($old.retired + ([$old.slots[]] - [$now[]]) | unique)}
	') || fail listener_mismatch 75
	slot_recheck
	slot_publish "$next"
}

slot_recheck() {
	local current
	current=$(slot_scan) || fail scan_failed 70
	# Ignore activity outside the device pool. Do not accept even an
	# equivalent-looking replacement socket or PID within it.
	printf '%s\n%s\n' "$scan" "$current" | jq -es '
		map(.rows |= (map(select(.port>=3341 and .port<=3399)) | sort_by(.proto,.port,.inode))) |
		length==2 and .[0]==.[1]' >/dev/null || fail listener_changed 75
}

trial_slots() {
	local proc=./proc-tool prior scan proposal next rc
	if [ ! -e "$proc" ] && [ ! -L "$proc" ]; then proc=/koolshare/bin/proc-tool; fi
	regular "$proc" && [ -x "$proc" ] || fail missing_proc 64
	prior=$(slot_load) || fail invalid_slots 65
	scan=$(slot_scan) || fail scan_failed 70
	printf '%s\n' "$scan" | jq -es 'length==1 and (.[0] |
		(.ownerValid|type=="boolean") and (.rows|type=="array") and (.draining|type=="array"))' >/dev/null || fail scan_failed 70
	case "$1" in
	slots-status) printf '%s\n' "$scan" ;;
	slots-reap)
		next=$(printf '%s\n%s\n' "$prior" "$scan" | jq -ceSs '
			(.[1].draining + [.[1].rows[].port]) as $busy |
			.[0] | .retired |= map(. as $port | select($busy|index($port)))') || fail invalid_slots 65
		slot_recheck
		slot_publish "$next" ;;
	slots-plan) slot_plan ;;
	slots-commit)
		case "$(printf '%s\n' "$scan" | jq -r '.ownerStatus')" in
			verified) ;;
			start_mismatch) fail owner_start_mismatch 75 ;;
			exe_mismatch) fail owner_exe_mismatch 75 ;;
			*) fail missing_owner 75 ;;
		esac
		proposal=$(slot_plan) || {
			rc=$?
			[ -z "$proposal" ] || printf '%s\n' "$proposal"
			return "$rc"
		}
		slot_commit "$proposal" ;;
	esac
}
