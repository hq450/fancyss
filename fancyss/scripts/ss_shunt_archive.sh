#!/bin/sh
# Host-only API. Paths and operations are supplied by the installer / runtime,
# never by HTTP fields. The caller already holds the appropriate writer lock.
fss_archive_prepare() (
	umask 077
	local base="$1" dir
	[ -d "$base" ] || return 1
	cd -P "$base" || return 1
	for dir in fancyss fancyss/shunt-ledger; do
		[ ! -L "$dir" ] || return 1
		if [ ! -e "$dir" ]; then mkdir "$dir" || return 1; fi
		[ -d "$dir" ] || return 1
		ls -ldn "$dir" | grep -q '^drwx------ ' || chmod 700 "$dir" || return 1
	done
	cd -P fancyss/shunt-ledger && pwd -P
)

# A category list may stay byte-identical when its DAT membership changes.
# Use the verified manifest and both DATs. Do not include absolute paths.
fss_ruleset_revision() (
	local meta="${1%/*}" file row key=""
	[ -r "$1" ] || exit 1
	for file in "$1" "$meta/rule_counts.json" "$meta/../dat/geosite.dat" "$meta/../dat/geoip.dat"; do
		if [ -f "$file" ]; then
			row=$(md5sum <"$file") || exit 1
			key="$key:${row%% *}"
		else
			key="$key:-"
		fi
	done
	row=$(printf '%s' "$key" | md5sum) || exit 1
	printf '%s\n' "${row%% *}"
)

# Select only routing and ACL keys. Keep '=' inside Base64 and reject
# duplicates. The catalog carries only IDs, protocol numbers and identities.
fss_archive_source() (
	umask 077
	local node="$1" parser="$2" presets="$3" main rev key rows part db nodes
	# Keep raw records in this subshell. Some firmware ash builds drop
	# function-local variables before an EXIT trap runs.
	rows=$(dbus list ss_acl_) || return 1
	part=$(dbus list ss_basic_shunt_) || return 1
	rows="$rows
$part"
	for key in mode type ss_obfs block_quic udpall proxy_ipv6; do
		part=$(dbus list "ss_basic_$key") || return 1
		part=$(printf '%s\n' "$part" | awk -v k="ss_basic_$key" 'index($0,k"=")==1') || return 1
		rows="$rows
$part"
	done
	db=$(printf '%s\n' "$rows" | "$parser" -Rsc 'split("\n")|map(select(length>0))|
		reduce .[] as $line ({};
		  ($line|index("=")) as $n | ($line[:$n]) as $k |
		  if ($n==null or ($k|test("^ss_(acl_|basic_)[A-Za-z0-9_]+$")|not) or has($k))
		  then error("invalid legacy key")
		  elif ($k=="ss_basic_shunt_rule_ts" or $k=="ss_basic_shunt_hot_reload") then .
		  else .[$k]=$line[$n+1:] end)') || return 1
	if [ "$db" = '{}' ]; then
		[ ! -f /koolshare/ss/version ] || return 1
		echo '{"source":"new"}'
		return
	fi
	main=$(dbus get fss_node_current)
	[ -n "$main" ] || main=$(dbus get ssconf_basic_node)
	case "$main" in *[!0-9]*) return 1 ;; esac
	# Older installations without nodes still have no activated advanced
	# profile. Never turn a failed DBus or node read into an empty catalog.
	if [ -n "$main" ]; then
		local catalog
		catalog=$("$node" node2json --canonical --format json) || return 1
		nodes=$(printf '%s\n' "$catalog" | "$parser" -ces '
			select(length==1 and (.[0]|type=="array")) | .[0] |
			map({id,identity,type:(.type|tonumber)}) | sort_by(.id)') || return 1
	else
		nodes='[]'
	fi
	rev=$(fss_ruleset_revision "$presets") || return 1
	printf '%s\n' "$db" "$nodes" | "$parser" -ces --slurpfile presets "$presets" \
		--arg current "$main" --arg rev "${rev%% *}" '
		select(length==2 and (.[0]|type=="object") and (.[1]|type=="array") and ($presets|length)==1) |
		{source:"dbus",dbus:.[0],mainId:$current,nodes:.[1],
		 sourceNodes:(.[1]|map({id,identity})),presets:($presets[0]|map({id,site,ip})),rulesetRev:$rev} |
		if (.dbus.ss_basic_type//"")=="" then
			([.nodes[]|select(.id==$current)][0].type) as $t |
			if $t!=null then .udp_capable=($t!=6 and ($t!=0 or .dbus.ss_basic_ss_obfs!="tls")) else . end
		else . end'
)

fss_archive_install() (
	local node="$1" parser="$2" presets="$3" base="$4" ledger source
	ledger=$(fss_archive_prepare "$base") || return 1
	source=$(fss_archive_source "$node" "$parser" "$presets") || return 1
	printf '%s\n' "$source" | "$parser" -ce '{op:"archive-install",source:.}' |
		"$node" shunt-journal --output-dir "$ledger" --stdin
)

# Remember the installer's own normalization of legacy keys only on the
# first successful capture. Reinstallation cannot accept later changes.
fss_archive_seal() (
	local node="$1" parser="$2" presets="$3" base="$4" rev="$5" key="$6" ledger source
	ledger=$(fss_archive_prepare "$base") || return 1
	source=$(fss_archive_source "$node" "$parser" "$presets") || return 1
	printf '%s\n' "$source" | "$parser" -ce --arg key "$key" --argjson rev "$rev" \
		'{op:"archive-seal",source:.,baseRev:$rev,sourceKey:$key}' |
		"$node" shunt-journal --output-dir "$ledger" --stdin |
		"$parser" -e '.ok and .status=="sealed"' >/dev/null
)

# Boot material is private. No saved profile is ever used as a fallback.
fss_archive_boot() {
	local enabled
	case "$3" in 0) enabled=false ;; 1) enabled=true ;; *) return 1 ;; esac
	printf '{"op":"archive-boot","enabled":%s}\n' "$enabled" |
		"$1" shunt-journal --output-dir "$2" --stdin
}

# Called under the runtime lock after pending transaction recovery. A legacy
# installation can carry a staged archive without enabling its data plane.
# An attached archive may never fall through to the legacy DBus launcher.
fss_archive_start() {
	local dir node=/koolshare/bin/node-tool state
	if type txn_host_boot >/dev/null 2>&1 && [ -n "${txn_dir:-}" ]; then
		txn_host_boot || return 3
		return 10
	fi
	dir=/koolshare/configs/fancyss/shunt-ledger
	[ -e "$dir/state.json" ] || [ -L "$dir/state.json" ] || return 0
	[ ! -L "$dir" ] && dir=$(cd -P "$dir" && pwd -P) || return 3
	state=$(fss_archive_boot "$node" "$dir" 1 | jq -er 'if .ok then .status else "error" end') || return 3
	if [ "$state" = ready ]; then
		echo_date "高级分流运行档案已保存，运行宿主尚未接入，已阻止旧配置覆盖。"
	else
		echo_date "高级分流运行档案无法读取，保留原件，停止启动。"
	fi
	return 3
}
