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
			sig=""
			if [ "$cache_ok" = 1 ]; then
				sig=$(fss_file_sig "$file") || sig=""
				if [ -n "$sig" ] && [ -f "$cache_file" ] && [ ! -L "$cache_file" ]; then
					row=$(awk -F'|' -v f="$file" -v s="$sig" '$1==f && $2==s && $3~/^[0-9a-f]{32}$/{print $3; exit}' "$cache_file" 2>/dev/null)
				fi
			fi
			if [ -z "$row" ]; then
				row=$(md5sum <"$file") || exit 1
				row=${row%% *}
				if [ "$cache_ok" = 1 ] && [ -n "$sig" ]; then
					dirty=1
				fi
			fi
			if [ "$cache_ok" = 1 ] && [ -n "$sig" ]; then
				new_cache="${new_cache}${file}|${sig}|${row}
"
			fi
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
		if [ ! -f /koolshare/ss/version ]; then
			echo '{"source":"new"}'
			return
		fi
	fi
	main=$(dbus get fss_node_current)
	[ -n "$main" ] || main=$(dbus get ssconf_basic_node)
	case "$main" in *[!0-9]*) return 1 ;; esac
	# Unconfigured installs or routers with leftover default keys after uninstalling
	# an old version (e.g. 3.3.x leaving ss_acl_default_mode=1 / ss_acl_default_port=all
	# without ss_basic_mode or device ACL/shunt rules) have no routing rules to migrate.
	if "$parser" -e '
		((.ss_basic_mode // "") == "") and
		(keys | all(
			. == "ss_acl_default_mode" or
			. == "ss_acl_default_mode_format" or
			. == "ss_acl_default_port" or
			. == "ss_acl_default_ports" or
			. == "ss_acl_default_udp" or
			. == "ss_acl_default_quic" or
			. == "ss_basic_type" or
			. == "ss_basic_ss_obfs" or
			. == "ss_basic_block_quic" or
			. == "ss_basic_udpall" or
			. == "ss_basic_proxy_ipv6"
		))
	' "$spool/legacy.db" >/dev/null; then
		if [ "$(dbus get fss_data_schema 2>/dev/null)" = "2" ]; then
			"$node" node2json --canonical --format json >"$spool/legacy.raw" &&
				"$parser" -es 'length==1 and (.[0]|type=="array")' "$spool/legacy.raw" >/dev/null || return 1
		fi
		echo '{"source":"new"}'
		return
	fi
	if "$parser" -e 'length==0' "$spool/legacy.db" >/dev/null; then
		return 1
	fi
	# Older installations without nodes still have no activated advanced
	# profile. Never turn a failed DBus or node read into an empty catalog.
	if [ -n "$main" ]; then
		if [ "$(dbus get fss_data_schema 2>/dev/null)" = "2" ]; then
			"$node" node2json --canonical --format json >"$spool/legacy.raw" &&
				"$parser" -ces 'select(length==1 and (.[0]|type=="array")) | .[0] |
					map(select(((.id // "") | tostring | test("^[1-9][0-9]*$"))) | {
						id: (.id | tostring),
						identity: ((.identity // "") | tostring | gsub("^\\s+|\\s+$";"")),
						type: (.type | if type=="number" and .>=0 and floor==. then . elif type=="string" and test("^[0-9]+$") then tonumber else 99 end)
					}) | sort_by(.id)' "$spool/legacy.raw" >"$spool/legacy.nodes" || exit 1
		else
			dbus list ssconf_basic_name_ >"$spool/legacy.s1" &&
				dbus list ssconf_basic_type_ >>"$spool/legacy.s1" &&
				"$parser" -Rsc 'split("\n") | map(select(length>0)) |
					reduce .[] as $line ({};
						($line | index("=")) as $eq |
						if $eq != null then
							($line[:$eq]) as $k | ($line[$eq+1:]) as $v |
							if ($k | startswith("ssconf_basic_name_")) then
								($k[18:]) as $id | if ($id | test("^[1-9][0-9]*$")) then .[$id].name = $v else . end
							elif ($k | startswith("ssconf_basic_type_")) then
								($k[18:]) as $id | if ($id | test("^[1-9][0-9]*$")) then .[$id].type = $v else . end
							else . end
						else . end) |
					to_entries | map(select((.value.name // "") != "" or (.value.type // "") != "") | {
						id: .key,
						identity: "",
						type: ((.value.type // "") | if test("^[0-9]+$") then tonumber else 0 end)
					}) | sort_by(.id)' "$spool/legacy.s1" >"$spool/legacy.nodes" || exit 1
		fi
	else
		echo '[]' >"$spool/legacy.nodes" || exit 1
	fi
	rev=$(fss_ruleset_revision "$presets") || return 1
	"$parser" -ces --slurpfile presets "$presets" \
		--arg current "$main" --arg rev "${rev%% *}" '
		def norm_flag($v):
			($v | tostring | ascii_downcase) as $s |
			if $s == "1" or $s == "true" then "1"
			elif $s == "0" or $s == "false" then "0"
			else "" end;
		def norm_ports($v):
			($v | tostring) as $s |
			if $s == "" or $s == "0" then ""
			elif $s == "all" then "all"
			else ($s | gsub("-"; ":")) end;
		select(length==2 and (.[0]|type=="object") and (.[1]|type=="array") and ($presets|length)==1) |
		{source:"dbus",dbus:.[0],mainId:$current,nodes:.[1],
		 sourceNodes:(.[1]|map({id,identity})),presets:($presets[0]|map({id,site,ip})),rulesetRev:$rev} |
		.dbus |= (
			if ((.ss_basic_mode // "") | IN("1","2","3","5","6","7") | not) then .ss_basic_mode = "2" else . end |
			if has("ss_basic_udpall") then .ss_basic_udpall = norm_flag(.ss_basic_udpall) else . end |
			if has("ss_basic_block_quic") then .ss_basic_block_quic = norm_flag(.ss_basic_block_quic) else . end |
			if has("ss_basic_proxy_ipv6") then .ss_basic_proxy_ipv6 = norm_flag(.ss_basic_proxy_ipv6) else . end |
			if has("ss_acl_default_udp") then .ss_acl_default_udp = norm_flag(.ss_acl_default_udp) else . end |
			if has("ss_acl_default_quic") then .ss_acl_default_quic = norm_flag(.ss_acl_default_quic) else . end |
			if has("ss_acl_default_ports") then .ss_acl_default_ports = norm_ports(.ss_acl_default_ports) else . end |
			if has("ss_acl_default_port") then .ss_acl_default_port = norm_ports(.ss_acl_default_port) else . end |
			if (.ss_basic_shunt_default_node // "") == "0" then .ss_basic_shunt_default_node = "" else . end
		) |
		if (.dbus.ss_basic_type//"")=="2" then
			.dbus.ss_basic_type="" | .udp_capable=true
		elif (.dbus.ss_basic_type//"")=="" then
			([.nodes[]|select(.id==$current)][0].type) as $t |
			if $t!=null then .udp_capable=($t!=6 and ($t!=0 or .dbus.ss_basic_ss_obfs!="tls"))
			else .udp_capable=true end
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
	if ! fss_archive_source "$node" "$parser" "$presets" "$work" >"$work/source"; then
		echo "archive-install: failed to read legacy DBus source" >&2
		exit 1
	fi
	if ! "$parser" -ce '{op:"archive-install",source:.}' "$work/source" >"$work/input"; then
		echo "archive-install: invalid source JSON" >&2
		exit 1
	fi
	if ! "$node" shunt-journal --output-dir "$ledger" --stdin <"$work/input" >"$work/response" ||
		! "$parser" -e '.ok' "$work/response" >/dev/null; then
		if [ -s "$work/response" ]; then
			echo "archive-install rejected: $(head -c 240 "$work/response")" >&2
		fi
		exit 1
	fi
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

# Conditional one-time migration from legacy failover (ss_failover_enable=1,
# ss_failover_s4_1=2) to a Virtual Node bound as main_target.
# Never creates any virtual node when legacy failover was disabled, or when
# user already has virtual nodes configured.
fss_archive_migrate_legacy_failover() (
	umask 077
	local node="$1" parser="$2" base="$3" wt_bak="${4:-}" ledger work
	local fo_en fo_act fo_mode main_id backup_id card_order
	fo_en=$(dbus get ss_failover_enable 2>/dev/null || true)
	[ "$fo_en" = "1" ] || exit 0
	[ "$(dbus get fss_failover_migrated 2>/dev/null || true)" != "1" ] || exit 0
	fo_act=$(dbus get ss_failover_s4_1 2>/dev/null || true)
	[ "$fo_act" = "2" ] || exit 0
	fo_mode=$(dbus get ss_failover_s4_2 2>/dev/null || true)
	case "$fo_mode" in 1|2|3) ;; *) fo_mode=2 ;; esac

	main_id=$(dbus get fss_node_current 2>/dev/null || true)
	[ -n "$main_id" ] || main_id=$(dbus get ssconf_basic_node 2>/dev/null || true)
	case "$main_id" in ''|*[!0-9]*) exit 0 ;; esac

	backup_id=$(dbus get fss_node_failover_backup 2>/dev/null || true)
	[ -n "$backup_id" ] || backup_id=$(dbus get ss_failover_s4_3 2>/dev/null || true)
	case "$backup_id" in *[!0-9]*) backup_id="" ;; esac
	card_order=$(dbus get ss_basic_node_card_order 2>/dev/null || true)

	ledger=$(fss_archive_prepare "$base") || exit 0
	[ -s "$ledger/archive.json" ] || exit 0

	local i=0
	while :; do
		work=/tmp/fss-fo-mig.$$.${RANDOM:-0}.$i
		mkdir "$work" 2>/dev/null && break
		i=$((i+1)); [ "$i" -lt 16 ] || exit 0
	done
	fo_mig_cleanup=$work
	trap 'case "$fo_mig_cleanup" in /tmp/fss-fo-mig.*) rm -rf "$fo_mig_cleanup" ;; esac' EXIT

	echo '{"op":"archive-load"}' | "$node" shunt-journal --output-dir "$ledger" --stdin >"$work/archive" || exit 0
	"$parser" -e '.ok == true' "$work/archive" >/dev/null 2>&1 || exit 0
	# Do not clobber existing virtual nodes or an already bound main group
	if "$parser" -e '((.profiles.node_groups // []) | length) > 0 or ((.profiles.main_target.kind // "") == "group")' "$work/archive" >/dev/null 2>&1; then
		dbus set fss_failover_migrated=1 >/dev/null 2>&1 || true
		exit 0
	fi

	"$node" node2json --canonical --format json >"$work/nodes.raw" 2>/dev/null || exit 0
	"$parser" -e 'type == "array" and length > 0' "$work/nodes.raw" >/dev/null 2>&1 || exit 0

	# Collect optional cached latency rankings from pre-clean webtest snapshot
	local wt_src=""
	if [ -n "$wt_bak" ] && [ -s "$wt_bak" ]; then
		wt_src="$wt_bak"
	elif [ -s /tmp/upload/webtest_bakcup.txt ]; then
		wt_src=/tmp/upload/webtest_bakcup.txt
	elif [ -s /tmp/upload/webtest.txt ]; then
		wt_src=/tmp/upload/webtest.txt
	fi
	if [ -n "$wt_src" ]; then
		awk -F '>' '
			$1 ~ /^[0-9]+$/ {
				if (!seen[$1]) { order[++count] = $1; seen[$1] = 1 }
				lat[$1] = $2
			}
			END {
				for (i = 1; i <= count; i++) {
					id = order[i]
					if (lat[id] ~ /^[0-9]+$/ && (lat[id] + 0) > 0) printf "%d\t%s\n", lat[id], id
				}
			}
		' "$wt_src" 2>/dev/null | sort -n -k1,1 -k2,2n | awk -F '\t' '{print $2}' |
			"$parser" -Rsc 'split("\n") | map(select(length > 0))' >"$work/fastest.json" 2>/dev/null || echo '[]' >"$work/fastest.json"
	else
		echo '[]' >"$work/fastest.json"
	fi

	"$parser" -cn \
		--slurpfile nodes "$work/nodes.raw" \
		--slurpfile fastest "$work/fastest.json" \
		--arg main_id "$main_id" \
		--arg backup_id "$backup_id" \
		--arg fo_mode "$fo_mode" \
		--arg card_order "$card_order" '
		def eligible:
			((.type | tostring) as $t | ($t != "6") and ($t != "")) and
			((.retired // false) | not) and
			((.cfgErr // "") == "") and
			(((.type | tostring) != "0") or (((.ss_obfs // "") | tostring) | IN("", "0", "http")));
		def mref: { node_id: (.id | tostring), identity: (.identity // ""), label_snapshot: (.name // ("节点 " + (.id | tostring))) };
		def regions: [
			{ label: "香港", re: "(香港|HK|Hong\\s*Kong)" },
			{ label: "台湾", re: "(台湾|台灣|TW|Taiwan|台北|新北)" },
			{ label: "新加坡", re: "(新加坡|狮城|獅城|SG|Singapore)" },
			{ label: "日本", re: "(日本|JP|Japan|东京|東京|大阪|埼玉)" },
			{ label: "美国", re: "(美国|美國|US|USA|United\\s*States|洛杉矶|洛杉磯|硅谷|圣何塞|西雅图|纽约|芝加哥|达拉斯|凤凰城)" },
			{ label: "韩国", re: "(韩国|韓國|KR|Korea|首尔|首爾|春川)" },
			{ label: "英国", re: "(英国|英國|UK|GB|Britain|London|伦敦|倫敦)" }
		];
		def exc_re: "剩余|到期|过期|套餐|官网|网址|重置|测试|Traffic|Expire";
		($nodes[0] | map(select(eligible))) as $elig |
		($elig | map({key: (.id | tostring), value: .}) | from_entries) as $by_id |
		($by_id[$main_id] // null) as $main |
		if $main == null then null
		else
			# Build ordered eligible list respecting ss_basic_node_card_order when present
			(($card_order | split(",") | map(select(length > 0))) as $ord |
			 ($ord | map($by_id[.] | select(. != null))) as $ordered_head |
			 ($ordered_head | map(.id | tostring) | INDEX(.)) as $seen_ord |
			 ($ordered_head + ($elig | map(select($seen_ord[(.id | tostring)] == null)) | sort_by(.id | tonumber? // 0)))) as $ordered |
			(($ordered | map(.id | tostring) | index($main_id)) // 0) as $main_idx |
			(($ordered[$main_idx + 1:] + $ordered[:$main_idx]) | map(select((.id | tostring) != $main_id))) as $after_main |
			if $fo_mode == "1" then
				($by_id[$backup_id] // null) as $bak |
				if $bak == null or (($bak.id | tostring) == $main_id) then null
				else {
					group: {
						id: "grp_failover_legacy",
						name: "故障转移",
						strategy: "failover",
						members: [($main | mref), ($bak | mref)],
						probe: { url: "http://www.gstatic.com/generate_204", interval_sec: 30, timeout_ms: 2500, sampling: 2 },
						fallback_mode: "first_member"
					},
					summary: ("已将旧版【备用节点】故障转移迁移为虚拟节点「故障转移」（自动容灾，2 节点）并设为主出口。")
				} end
			elif $fo_mode == "2" then
				([($main | mref)] + ($after_main[:5] | map(mref))) as $mems |
				if ($mems | length) < 2 then null
				else {
					group: {
						id: "grp_failover_legacy",
						name: "故障转移",
						strategy: "failover",
						members: $mems,
						probe: { url: "http://www.gstatic.com/generate_204", interval_sec: 30, timeout_ms: 2500, sampling: 2 },
						fallback_mode: "first_member"
					},
					summary: ("已将旧版【下个节点】故障转移迁移为虚拟节点「故障转移」（自动容灾，" + (($mems | length) | tostring) + " 节点）并设为主出口。")
				} end
			else
				# Mode 3: lowest latency — prefer region least_load if main is an airport node matching a mainstream region
				($main.group // "") as $mgrp |
				((($main._source // "") == "subscribe") or ($mgrp != "" and $mgrp != "self")) as $is_airport |
				(if $is_airport and ($mgrp != "") then
					(regions | map(. as $r | select(($main.name // "") | test($r.re; "i"))) | .[0] // null)
				 else null end) as $reg |
				(if $reg != null then
					($elig | map(select((.group // "") == $mgrp and ((.name // "") | test($reg.re; "i")) and (((.name // "") | test(exc_re; "i")) | not))))
				 else [] end) as $reg_hits |
				(([($main | mref)] + ($reg_hits | map(select((.id | tostring) != $main_id) | mref)))[:12]) as $reg_mems |
				if ($reg != null) and (($reg_mems | length) >= 2) then {
					group: {
						id: "grp_failover_legacy",
						name: ("故障转移（" + $reg.label + "）"),
						strategy: "least_load",
						members: $reg_mems,
						probe: { url: "http://www.gstatic.com/generate_204", interval_sec: 60, timeout_ms: 3000, sampling: 6, max_rtt_ms: 1000, tolerance_pct: 1 },
						fallback_mode: "first_member"
					},
					summary: ("检测到机场【" + $reg.label + "】主节点，已将旧版【延迟最低】故障转移迁移为虚拟节点「故障转移（" + $reg.label + "）」（综合优选，" + (($reg_mems | length) | tostring) + " 节点）并设为主出口。")
				} else
					(($fastest[0] | map(select(. != $main_id) | $by_id[.] | select(. != null)))[:5]) as $fast_pick |
					($fast_pick | map(.id | tostring) | INDEX(.)) as $fast_seen |
					((5 - ($fast_pick | length)) as $need |
					 if $need > 0 then ($after_main | map(select($fast_seen[(.id | tostring)] == null)))[:$need] else [] end) as $pad_pick |
					([($main | mref)] + (($fast_pick + $pad_pick) | map(mref))) as $mems |
					if ($mems | length) < 2 then null
					else {
						group: {
							id: "grp_failover_legacy",
							name: "故障转移",
							strategy: "least_ping",
							members: $mems,
							probe: { url: "http://www.gstatic.com/generate_204", interval_sec: 60, timeout_ms: 3000, sampling: 3 },
							fallback_mode: "first_member"
						},
						summary: ("已将旧版【延迟最低】故障转移迁移为虚拟节点「故障转移」（最低延迟，" + (($mems | length) | tostring) + " 节点）并设为主出口。")
					} end
				end
			end
		end
	' >"$work/plan.json" 2>/dev/null || exit 0

	"$parser" -e '. != null and (.group | type == "object")' "$work/plan.json" >/dev/null 2>&1 || exit 0

	"$parser" -ce --slurpfile plan "$work/plan.json" --arg main_id "$main_id" '
		($plan[0].group) as $g |
		($g.members[0].identity // "") as $main_ident |
		{ kind: "group", group_id: $g.id, label_snapshot: $g.name } as $mt |
		def rebind_rem_default:
			if (.remaining_xray? | type) == "object" then
				(.remaining_xray.default_target // null) as $dt |
				if $dt == null or (($dt.kind // "") == "node" and ((($dt.node_id // "") | tostring) == $main_id or ($main_ident != "" and ($dt.identity // "") == $main_ident))) then
					.remaining_xray.default_target = { kind: "main" }
				else . end
			else . end;
		(.profiles | .node_groups = [$g] | .main_target = $mt | rebind_rem_default) as $p_saved |
		((.appliedProfiles // .profiles) | .node_groups = [$g] | .main_target = $mt | rebind_rem_default) as $p_applied |
		{
			op: "archive-normalize",
			baseRev: .profiles.rev,
			profiles: $p_saved,
			customPresets: (.customPresets // []),
			appliedProfiles: $p_applied,
			appliedCustomPresets: (.appliedCustomPresets // .customPresets // [])
		}
	' "$work/archive" >"$work/req.json" 2>/dev/null || exit 0

	"$node" shunt-journal --output-dir "$ledger" --stdin <"$work/req.json" >"$work/resp.json" 2>/dev/null || exit 0
	if "$parser" -e '.ok == true and .status == "normalized"' "$work/resp.json" >/dev/null 2>&1; then
		dbus set fss_failover_migrated=1 >/dev/null 2>&1 || true
		dbus set ss_failover_enable=0 >/dev/null 2>&1 || true
		"$parser" -r '.summary // empty' "$work/plan.json" 2>/dev/null || true
	fi
)
