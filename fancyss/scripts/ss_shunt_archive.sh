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
fss_file_sig() {
	if type stat >/dev/null 2>&1; then
		stat -L -c '%i:%s:%Y:%Z' "$1" 2>/dev/null && return 0
	fi
	ls -Li -e "$1" 2>/dev/null || ls -Li --full-time "$1" 2>/dev/null
}

fss_ruleset_revision() (
	local meta="${1%/*}" file row key="" sig="" cached="" cache_dir="${profile_root:-/var/run/fancyss-profile}" cache_ok=0 cache_file=""
	local dat_file dat_sig dat_sum new_cache="" dirty=0
	[ -r "$1" ] || exit 1
	if [ -d "$cache_dir" ] && [ ! -L "$cache_dir" ] &&
		ls -nd "$cache_dir" 2>/dev/null | awk '$1=="drwx------" && $3==0{ok=1}END{exit !ok}'; then
		cache_ok=1
		cache_file="$cache_dir/ruleset-dat.cache"
	fi
	for file in "$1" "$meta/rule_counts.json" "$meta/../dat/geosite.dat" "$meta/../dat/geoip.dat"; do
		if [ -f "$file" ]; then
			row=""
			case "$file" in
			*.dat)
				if [ "$cache_ok" = 1 ]; then
					sig=$(fss_file_sig "$file") || sig=""
					if [ -n "$sig" ] && [ -f "$cache_file" ] && [ ! -L "$cache_file" ]; then
						row=$(awk -F'|' -v f="$file" -v s="$sig" '$1==f && $2==s && $3~/^[0-9a-f]{32}$/{print $3; exit}' "$cache_file" 2>/dev/null)
					fi
				fi ;;
			esac
			if [ -z "$row" ]; then
				row=$(md5sum <"$file") || exit 1
				row=${row%% *}
				case "$file" in
				*.dat)
					if [ "$cache_ok" = 1 ] && [ -n "$sig" ]; then
						dirty=1
					fi ;;
				esac
			fi
			case "$file" in
			*.dat)
				if [ "$cache_ok" = 1 ] && [ -n "$sig" ]; then
					new_cache="${new_cache}${file}|${sig}|${row}
"
				fi ;;
			esac
			key="$key:${row}"
		else
			key="$key:-"
		fi
	done
	if [ "$cache_ok" = 1 ] && [ "$dirty" = 1 ] && [ -n "$new_cache" ]; then
		(umask 077; printf '%s' "$new_cache" >"$cache_file.tmp.$$" && mv -f "$cache_file.tmp.$$" "$cache_file") 2>/dev/null || :
	fi
	row=$(printf '%s' "$key" | md5sum) || exit 1
	printf '%s\n' "${row%% *}"
)

# Select only routing and ACL keys. Keep '=' inside Base64 and reject
# duplicates. The catalog carries only IDs, protocol numbers and identities.
fss_archive_source() (
	umask 077
	local node="$1" parser="$2" presets="$3" main rev key spool="${4:-$PWD}"
	# Two legacy Base64 fields may exceed the firmware's single-argument limit.
	# Both callers own private temporary directories.
	dbus list ss_acl_ >"$spool/legacy.rows" && dbus list ss_basic_shunt_ >>"$spool/legacy.rows" || exit 1
	for key in mode type ss_obfs block_quic udpall proxy_ipv6; do
		dbus list "ss_basic_$key" >"$spool/legacy.part" &&
			awk -v k="ss_basic_$key" 'index($0,k"=")==1' "$spool/legacy.part" >>"$spool/legacy.rows" || exit 1
	done
	"$parser" -Rsc 'split("\n")|map(select(length>0))|
		reduce .[] as $line ({};
		  ($line|index("=")) as $n | ($line[:$n]) as $k |
		  if ($n==null or ($k|test("^ss_(acl_|basic_)[A-Za-z0-9_]+$")|not) or has($k))
		  then error("invalid legacy key")
		  elif ($k=="ss_basic_shunt_rule_ts" or $k=="ss_basic_shunt_hot_reload") then .
		  else .[$k]=$line[$n+1:] end)' "$spool/legacy.rows" >"$spool/legacy.db" || exit 1
	if "$parser" -e 'length==0' "$spool/legacy.db" >/dev/null; then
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
		"$node" node2json --canonical --format json >"$spool/legacy.raw" &&
			"$parser" -ces 'select(length==1 and (.[0]|type=="array")) | .[0] |
				map({id,identity,type:(.type|tonumber)}) | sort_by(.id)' "$spool/legacy.raw" >"$spool/legacy.nodes" || exit 1
	else
		echo '[]' >"$spool/legacy.nodes" || exit 1
	fi
	rev=$(fss_ruleset_revision "$presets") || return 1
	"$parser" -ces --slurpfile presets "$presets" \
		--arg current "$main" --arg rev "${rev%% *}" '
		select(length==2 and (.[0]|type=="object") and (.[1]|type=="array") and ($presets|length)==1) |
		{source:"dbus",dbus:.[0],mainId:$current,nodes:.[1],
		 sourceNodes:(.[1]|map({id,identity})),presets:($presets[0]|map({id,site,ip})),rulesetRev:$rev} |
		if (.dbus.ss_basic_type//"")=="" then
			([.nodes[]|select(.id==$current)][0].type) as $t |
			if $t!=null then .udp_capable=($t!=6 and ($t!=0 or .dbus.ss_basic_ss_obfs!="tls")) else . end
		else . end' "$spool/legacy.db" "$spool/legacy.nodes"
)

fss_archive_install() (
	umask 077
	local node="$1" parser="$2" presets="$3" base="$4" ledger work lib
	ledger=$(fss_archive_prepare "$base") || exit 1
	local i=0
	while :; do
		work=/tmp/fss-upgrade.$$.${RANDOM:-0}.$i
		mkdir "$work" 2>/dev/null && break
		i=$((i+1)); [ "$i" -lt 16 ] || exit 1
	done
	# BusyBox ash can pop function locals before the subshell EXIT trap.
	upgrade_cleanup=$work
	trap 'case "$upgrade_cleanup" in /tmp/fss-upgrade.*) rm -rf "$upgrade_cleanup" ;; esac' EXIT
	lib="${node%/bin/node-tool}/scripts/ss_shunt_presets.sh"
	[ -f "$lib" ] || exit 1
	. "$lib" || exit 1
	# The first pass runs before legacy defaults and node conversions.
	# Never recapture the retired DBus mirror over a native archive.
	if [ -s "$ledger/archive.json" ];then
		echo '{"op":"archive-info"}' | "$node" shunt-journal --output-dir "$ledger" --stdin >"$work/info" &&
			"$parser" -e '.ok' "$work/info" >/dev/null || exit 1
		if "$parser" -e '.origin=="native"' "$work/info" >/dev/null;then
			echo '{"ok":true,"status":"existing"}'
			exit 0
		fi
	fi
	fss_archive_source "$node" "$parser" "$presets" "$work" >"$work/source" &&
		"$parser" -ce '{op:"archive-install",source:.}' "$work/source" >"$work/input" &&
		"$node" shunt-journal --output-dir "$ledger" --stdin <"$work/input" >"$work/response" &&
		"$parser" -e '.ok' "$work/response" >/dev/null || exit 1
	PATH="${parser%/*}:$PATH"
	extra_normalize "$node" "$ledger" "$work"
)

# Initialize a fresh normalized native empty archive after a full configuration reset.
fss_archive_init_empty() (
	umask 077
	local node="$1" parser="$2" base="$3" ledger work lib
	ledger=$(fss_archive_prepare "$base") || exit 1
	[ ! -s "$ledger/archive.json" ] || exit 0
	local i=0
	while :; do
		work=/tmp/fss-reset-arch.$$.${RANDOM:-0}.$i
		mkdir "$work" 2>/dev/null && break
		i=$((i+1)); [ "$i" -lt 16 ] || exit 1
	done
	upgrade_cleanup=$work
	trap 'case "$upgrade_cleanup" in /tmp/fss-reset-arch.*) rm -rf "$upgrade_cleanup" ;; esac' EXIT
	lib="${node%/bin/node-tool}/scripts/ss_shunt_presets.sh"
	[ -f "$lib" ] || exit 1
	. "$lib" || exit 1
	printf '{"op":"archive-install","source":{"source":"new"}}\n' |
		"$node" shunt-journal --output-dir "$ledger" --stdin >"$work/response" &&
		"$parser" -e '.ok' "$work/response" >/dev/null || exit 1
	PATH="${parser%/*}:$PATH"
	extra_normalize "$node" "$ledger" "$work" >/dev/null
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

# Only after the install checkpoint can still undo a failed activation.
fss_retire_old_routing() (
	local root="${KSROOT:-/koolshare}" key ledger
	# /koolshare is a firmware symlink. Resolve the trusted base only.
	# Never follow links in the private tree or create a missing archive here.
	ledger=$(cd -P "$root/configs" && pwd -P) || exit 1
	ledger="$ledger/fancyss/shunt-ledger"
	[ ! -L "${ledger%/*}" ] && [ ! -L "$ledger" ] && [ -f "$ledger/archive.json" ] || exit 1
	echo '{"op":"archive-info"}' | "$root/bin/node-tool" shunt-journal --output-dir "$ledger" --stdin |
		jq -e '.ok and .origin=="native" and .appliedRev!=null' >/dev/null || exit 1
	dbus list ss_acl_ | cut -d= -f1 |
		while read -r key;do
			case "$key" in
			ss_acl_default_mode|ss_acl_default_mode_format|ss_acl_default_port|ss_acl_default_ports|ss_acl_default_udp|ss_acl_default_quic) ;;
			ss_acl_*) printf '%s\n' "$key" | grep -Eq '^ss_acl_(ip|mac|name|match|mode|port|port_user|udp|quic)_[0-9]+$' || continue ;;
			*) continue ;;
			esac
			dbus remove "$key" || exit 1
		done || exit 1
	for key in rules default_node default_node_identity ingress_mode custom_presets rule_ts rule_backend hot_reload;do
		dbus remove "ss_basic_shunt_$key" >/dev/null 2>&1 || [ -z "$(dbus get "ss_basic_shunt_$key")" ] || exit 1
	done
)
