#!/bin/sh
# Private in-place operations. ss_shunt_engine.sh owns the active generation;
# the caller holds the service locks and the B24 journal owns the commit.
FSS_HOST_RPC_LIBRARY=1
. /koolshare/scripts/ss_shunt_hot_reload.sh || exit 1
. /koolshare/scripts/ss_shunt_managed.sh || exit 1
. /koolshare/scripts/ss_shunt_dispatch.sh || exit 1
. /koolshare/scripts/ss_shunt_transaction.sh || exit 1

run() { "$@"; }
hot_log() { printf '%s\n' "$*" >>"$tier_work/log"; }
live_fail_reason() {
	[ -n "${txn_work:-}" ] && [ -n "${1:-}" ] && [ ! -s "$txn_work/fail.reason" ] &&
		printf '%s\n' "$1" >"$txn_work/fail.reason" 2>/dev/null || :
}
apply_progress() {
	[ -n "${FSS_APPLY_RESULT:-}" ] || return 0
	printf 'running %s %s - %s -%s\n' "$1" "${FSS_APPLY_OLD_PID:--}" "${FSS_APPLY_OLD_TAG:--}" "${2:+ $2}" >"$FSS_APPLY_RESULT.tmp" && mv -f "$FSS_APPLY_RESULT.tmp" "$FSS_APPLY_RESULT"
}
fss_shunt_xray_asset_dir() { echo "$dat"; }
hot_core_id() (
	local pid ticks
	owned "$live/core.worker" "$XRAY_BIN" "$XRAY_CONFIG" &&
		read -r pid ticks <"$live/core.worker" &&
		[ "$("$proc" owners --proto tcp4 --ports 10085 --pids all)" = "10085 $pid" ] &&
		echo "$pid:$ticks"
)
live_has() { grep -Fxq "$1" "$tier_work/actions"; }

# Use real TestRoute calls in addition to the complete ordered tag/target
# comparison. Only predict a domain when no earlier unsupported selector
# could shadow it. Never take a packet or an expected tag from the browser.
host_route_checks() {
	jq -er '
		def ordinary: test("^(domain:|full:)[a-zA-Z0-9_.-]+$");
		def selects($name):
			if startswith("full:") then .[5:]==$name
			else .[7:] as $s | $s==$name or ($name|endswith("."+$s)) end;
		(.routing.balancers // [] | INDEX(.tag)) as $bals |
		def target_spec($r):
			if ($r.outboundTag | type=="string" and length>0) then $r.outboundTag
			elif ($r.balancerTag | type=="string" and length>0) and ($bals[$r.balancerTag] != null) then
				"@" + $r.balancerTag + ":" + (
					([($bals[$r.balancerTag].selector // [])[] | ltrimstr("=")] +
					 (if ($bals[$r.balancerTag].fallbackTag | type=="string" and length>0) then [$bals[$r.balancerTag].fallbackTag] else [] end))
					| unique | join(",")
				)
			else empty end;
		.routing.rules as $rules |
		($rules[]|select(.ruleTag=="fss_socks_in")|target_spec(.) as $t|["socks-in","tcp","80","","","",$t]|join("|")),
		($rules[]|select(.ruleTag=="fss_current_main")|target_spec(.) as $t|["redir-in","tcp","443","","","",$t]|join("|")),
		([ $rules[] | select(.ruleTag|startswith("fss_m_")) |
			.inboundTag[] as $i | [$i, "probe.fss.invalid"],
			(.domain[0]? | strings | select(ordinary) | [$i,sub("^(domain:|full:)";"")])
		] | unique | .[:32] | .[] | .[0] as $in | .[1] as $name |
			first($rules[] | select(.inboundTag | index($in)!=null) |
				select((.network//"tcp,udp")|split(",")|index("tcp")!=null) |
				select(.ip==null and .protocol==null) |
				select(.domain==null or any(.domain[]; (ordinary|not) or selects($name)))) |
			select(.port==null and (.outboundTag!=null or .balancerTag!=null) and (.domain==null or all(.domain[];ordinary))) |
			target_spec(.) as $t |
			[$in,"tcp","443",$name,"","",$t]|join("|"))
	' "$1"
}

live_helpers() {
	local entry
	jq -ce '.active|arrays' helpers.json >"$tier_work/current" || return 1
	[ "$(cat "$tier_work/current")" != "[]" ] || return 0
	jq -c '.[]' "$tier_work/current" >"$tier_work/rows" || return 1
	while IFS= read -r entry; do h_check ready "$entry" || return 1;done <"$tier_work/rows"
}

live_material() {
	local m="$tier_work/material" file previous gen err_code err_msg need_helpers=0
	# Pre-check whether the referenced sidecar node set differs from active
	# helpers. Avoids a doomed availablePorts:[] shunt-bundle pass (~270ms).
	if ! jq -e --slurpfile h helpers.json '
		.snapshot as $sn | ($sn.nodes // [] | INDEX(.id)) as $nodes |
		(($sn.mainMode == 7) or any($sn.profiles.devices[]?; .enabled != false and .mode == 7) or
		 (($sn.profiles.main_target.kind // "") == "group")) as $uses_xray |
		([ (if ($sn.profiles.main_target.kind // "") == "group" then $sn.profiles.main_target.group_id else empty end),
		   (if $sn.mainMode == 7 then ($sn.profiles.remaining_xray.default_target | select(type=="object" and .kind=="group") | .group_id // empty) else empty end),
		   (if $sn.mainMode == 7 then ($sn.profiles.remaining_xray.rules[]? | select(.enabled != false) | .target | select(type=="object" and .kind=="group") | .group_id // empty) else empty end),
		   ($sn.profiles.devices[]? | select(.enabled != false and .mode == 7) |
		     (.default_target | select(type=="object" and .kind=="group") | .group_id // empty),
		     (.rules[]? | select(.enabled != false) | .target | select(type=="object" and .kind=="group") | .group_id // empty)) ] |
		 map(select(type=="string" and length>0)) | unique) as $active_gids |
		([ ($sn.profiles.node_groups // [])[] | select(.id as $gid | ($active_gids | index($gid)) != null) |
		   (.members[]?.node_id // empty), (.selected_member.node_id // empty), (.fallback_target.node_id // empty) ]) as $grp_nodes |
		([ (if $uses_xray or ($nodes[$sn.mainId]?.type == 10) then $sn.mainId else empty end),
		   (if $sn.mainMode == 7 then ($sn.profiles.remaining_xray.default_target.node_id // empty) else empty end),
		   (if $sn.mainMode == 7 then ($sn.profiles.remaining_xray.rules[]? | select(.enabled != false) | .target.node_id // empty) else empty end),
		   ($sn.profiles.devices[]? | select(.enabled != false and .mode == 7) |
		     (.default_target.node_id // empty),
		     (.rules[]? | select(.enabled != false) | .target.node_id // empty)) ] + $grp_nodes |
		 map(select(type=="string" and length>0)) | unique) as $direct |
		($direct + [ $direct[] | $nodes[.]? | select(.type == 10) | .chain_relay_id?, .chain_landing_id? ] |
		 map(select(type=="string" and length>0)) | unique) as $all |
		([ $all[] | select(($nodes[.]?.type // -1) | IN(1, 7, 9)) ] | sort) as $want |
		([ ($h[0].active // [])[].nodes[]?.nodeId ] | unique | sort) as $have |
		$want == $have
	' "$source_file" >/dev/null 2>&1; then
		need_helpers=1
	fi
	# Fast path: reuse existing helpers without allocating ports or spawning
	# new sidecars when the sidecar set is completely unchanged.
	if [ "$need_helpers" = 0 ]; then
		if jq -ce --slurpfile leases "$tier_work/current" --arg id "$key" --arg bridge "$iface" '
			{snapshot:.snapshot,availablePorts:[],leases:$leases[0],ingress:{id:$id,bridge:$bridge}}
		' "$source_file" | "$tool" shunt-bundle --bin-dir "$bins" --dat-dir "$dat" \
			--stdin --output-dir "$m" >"$tier_work/summary" 2>"$tier_work/bundle.err"; then
			if jq -er --slurpfile new "$m/runtime.json" '
				. as $old | ($new[0].groups|INDEX(.key)) as $rows |
				select(($rows|length)==($old.active|length)) |
				.active |= map(. as $h|$rows[$h.key] as $n |
					if $n.reused and $n.digest==$h.digest and
						($n.nodes|map(del(.refs)))==($h.nodes|map(del(.refs)))
					then .nodes=$n.nodes else error("helper lease changed") end)
			' helpers.json >"$stage/helpers.json" 2>/dev/null; then
				jq -r --slurpfile h "$stage/helpers.json" '
					($h[0].active|INDEX(.key)) as $old | .groups[] |
					[.config,($old[.key]|.gen+"/material/"+.config)]|@tsv' "$m/runtime.json" >"$tier_work/cmp" || return 1
				while read -r file previous;do
					cmp -s "$m/$file" "$previous" || { need_helpers=1; break; }
				done <"$tier_work/cmp"
			else
				need_helpers=1
			fi
		else
			read -r err_code err_msg <<-EOF
			$(jq -r '.errors[0] // {} | [(.code // "-"), (.message // .code // "")] | @tsv' "$tier_work/summary" 2>/dev/null)
			EOF
			if [ "$err_code" = invalid_port ]; then
				need_helpers=1
			else
				if [ -n "$err_msg" ]; then
					echo "shunt: material_rejected: $err_msg" >&2
					live_fail_reason "生成出站配置失败：${err_msg}"
				else
					echo "shunt: material_rejected" >&2
					live_fail_reason "生成出站配置材料失败"
				fi
				return 1
			fi
		fi
	fi
	if [ "$need_helpers" = 1 ]; then
		apply_progress shunt "正在准备辅助代理与运行配置" || :
		rm -rf "$m" "$stage/helpers.json"
		mkdir "$m" || return 1
		fss_shunt_helpers helpers-stage live "$iface" "$key" &&
			regular helpers.pending && read -r gen <helpers.pending || {
			live_fail_reason "启动或准备旁路辅助代理进程失败"
			return 1
		}
		echo "$gen" >"$tier_work/helpers.gen" || return 1
		m="$root/$gen/material"
	fi
	(cd "$stage" && project_material "$m" "$key" "$tier_work/request") || {
		live_fail_reason "装配运行配置目录失败"
		return 1
	}
	jq -e --slurpfile old "$live/dual/dual.json" '
		def layout: [.ingress,(.listeners|sort),.v4.sets,.v6.sets,.filterAAAA,(.localSocks | if . then {active,port,scope,ipv6} else null end)];
		layout==($old[0]|layout)' "$stage/dual/dual.json" >/dev/null || {
		live_fail_reason "防火墙/监听拓扑已变化，超出原地热重载范围，请重启插件生效"
		return 1
	}
	if slot_is_standalone "$live"; then
		slot_is_standalone "$stage" && cmp -s "$live/core.json" "$stage/core.json" && cmp -s "$live/standalone.json" "$stage/standalone.json" || {
			live_fail_reason "代理核心类型或独立核心配置已变化，需受控重启"
			return 1
		}
	else
		! slot_is_standalone "$stage" && check_xray_vnode_compat "$stage" && jq -e --slurpfile old "$live/xray.json" '
			(.inbounds|sort_by(.tag))==($old[0].inbounds|sort_by(.tag)) and
			((.api.services // [])|sort)==(($old[0].api.services // [])|sort)' "$stage/xray.json" >/dev/null || {
			live_fail_reason "Xray 入站监听或核心模块发生变化，需受控重启"
			return 1
		}
	fi
	if ! live_has dns; then
		for file in regular.tokens shunt_ondemand_domains.txt shunt_ondemand_full.txt; do
			cmp -s "$stage/ondemand/$file" "$live/ondemand/$file" || return 1
		done
	fi
	if ! live_has static;then
		for file in shunt_od_static.txt shunt_od_static6.txt;do
			cmp -s "$stage/ondemand/$file" "$live/ondemand/$file" || return 1
		done
	fi
}

# Keep both directions until the transaction is acknowledged. Each restore
# changes only this bridge's named chains within one table.
live_tables_prepare() {
	local family t base cmd
	: >"$tier_work/tables" || return 1
	for family in 4 6;do
		[ -f "$live/dual/v$family.nat.add" ] || continue
		select_family "$family" || return 1
		for t in guard filter mangle nat;do
			base=v$family.$t
			cmp -s "$live/dual/$base.add" "$stage/dual/$base.add" && continue
			live_has firewall || return 1
			{ sed '/^COMMIT$/d' "$live/dual/$base.del" && sed '1d' "$stage/dual/$base.add"; } >"$tier_work/$base.new" &&
			{ sed '/^COMMIT$/d' "$stage/dual/$base.del" && sed '1d' "$live/dual/$base.add"; } >"$tier_work/$base.old" &&
			"$xt-restore" -n -t <"$tier_work/$base.new" && echo "$family $base" >>"$tier_work/tables" || return 1
		done
	done
}

live_policy() (
	local direction="$1" family data udp4 udp6 f_udp
	cd "$live" || exit 1
	if [ "$direction" = new ];then data=$stage;else data=$backup;fi
	read -r udp4 udp6 <<-EOF
	$(jq -r '[(.v4.udpRoute==true), (.v6.udpRoute==true)] | @tsv' "$data/dual/dual.json")
	EOF
	for family in 4 6;do
		[ -f "$data/dual/v$family.nat.add" ] || continue
		select_family "$family" || exit 1
		if [ "$family" = 4 ]; then f_udp=$udp4; else f_udp=$udp6; fi
		if [ "$f_udp" = true ];then
			if [ "$2" = before ] && [ ! -f "v$family.rule" ];then
				host_routes add "$data/dual/dual.json" || exit 1
			fi
		elif [ "$2" = after ];then host_routes del || exit 1;fi
	done
)

tier_firewall() {
	local family base
	: >"$tier_work/fw.started" && live_policy new before || return 1
	while read -r family base;do
		select_family "$family" && "$xt-restore" -n <"$tier_work/$base.new" || return 1
		echo "$family $base" >>"$tier_work/done" || return 1
	done <"$tier_work/tables"
	live_policy new after
}
live_tables_undo() {
	local family base
	live_policy old before || return 1
	if [ -s "$tier_work/done" ];then
		awk '{v[NR]=$0}END{for(i=NR;i;i--)print v[i]}' "$tier_work/done" >"$tier_work/reverse" || return 1
		while read -r family base;do
			select_family "$family" && "$xt-restore" -n <"$tier_work/$base.old" || return 1
		done <"$tier_work/reverse"
	fi
	live_policy old after
}

# Each family has its own write-ahead record. A swap is its own inverse,
# so a crash between the syscall and a checkpoint cannot be replayed blindly.
# The saved kernel image also covers DNS entries populated since startup.
live_set_image() {
	local set="$1" dest="$2"
	ipset save "$set" >"$dest.raw" || return 1
	awk -v s="$set" '
		NR==1 && $1=="create" && $2==s && ($3=="hash:net" || $3=="hash:ip") {next}
		NR==1 || $1!="add" || $2!=s || $3!~/^[0-9a-fA-F:.\/]+$/ {exit 1}
		NF==3 {print $3;next}
		NF==5 && $4=="timeout" && $5~/^[0-9]+$/ {print $3,$5;next}
		{exit 1}
		END {if (!NR) exit 1}
	' "$dest.raw" >"$dest" && rm "$dest.raw"
}

live_swap() {
	local kind="$1" family logical set name type addrtype input lease state k4 k6 set4 set6 slot_tag="${key#"${key%?}"}"
	case "$kind" in
	static) k4=shunt_od_static; k6=shunt_od_static6 ;;
	dyn) k4=shunt_od_dyn; k6=shunt_od_dyn6 ;;
	regular) k4=gfwlist; k6=gfwlist ;;
	white) k4=white_list; k6=white_list ;;
	black) k4=black_list; k6=black_list ;;
	esac
	if [ "$kind" = white ] || [ "$kind" = black ]; then
		if cmp -s "$stage/$kind.list" "$backup/$kind.list" &&
			jq -en --arg k "${kind}Cidrs" --slurpfile prev "$backup/snapshot" --slurpfile next "$stage/snapshot" \
				'($prev[0].xrayLists[$k] // []) == ($next[0].xrayLists[$k] // [])' >/dev/null 2>&1; then
			return 0
		fi
	fi
	read -r set4 set6 <<-EOF
	$(jq -r --arg k4 "$k4" --arg k6 "$k6" '[(.v4.sets[$k4] // "-"), (.v6.sets[$k6] // "-")] | @tsv' "$live/dual/dual.json")
	EOF
	for family in 4 6;do
		if [ "$family" = 4 ]; then logical=$k4; set=$set4; else logical=$k6; set=$set6; fi
		[ -n "$set" ] && [ "$set" != "-" ] || continue
		case "$family:$set" in
		4:fss_[a-z_]*_"$slot_tag"|6:fss_[a-z_]*6_"$slot_tag") ;;
		*) return 1 ;;
		esac
		regular "$live/$set.owned" || return 1
		addrtype=inet; [ "$family" = 4 ] || addrtype=inet6
		name="FL_${key}_${kind}${family}"
		state="$tier_work/$kind$family"
		type=hash:net; lease=""
		if [ "$kind" = dyn ];then type=hash:ip; lease="timeout 600";fi
		if [ "$kind" = static ];then
			input="$stage/ondemand/$logical.txt"
			cmp -s "$input" "$backup/ondemand/$logical.txt" && continue
		fi
		# Reserve only an absent name in our private generation. Persist the
		# claim before create, including the window before the first swap.
		ipset list -n >"$tier_work/remaining" || return 1
		if grep -Fxq "$name" "$tier_work/remaining";then return 1;fi
		: >"$state.claim" || return 1
		if ! ipset create "$name" "$type" family "$addrtype" hashsize 128 maxelem 131072 $lease;then
			rm "$state.claim"
			return 1
		fi
		if [ "$kind" = static ];then
			awk -v n="$name" 'NF!=1 || $1!~/^[0-9a-fA-F:.]+\/[0-9]+$/ {exit 1} {print "add",n,$1}' "$input" >"$tier_work/entries" || return 1
			[ ! -s "$tier_work/entries" ] || ipset restore <"$tier_work/entries" || return 1
		elif [ "$kind" = regular ]; then
			host_write_gfwlist_static_ips "$family" "$tier_work/gfw_static" || return 1
			awk -v n="$name" 'NF && $1 !~ /^#/ {if(NF!=1||$1!~/^[0-9a-fA-F:.\/]+$/)exit 1;print "add",n,$1}' "$tier_work/gfw_static" >"$tier_work/entries" || return 1
			[ ! -s "$tier_work/entries" ] || ipset -! restore <"$tier_work/entries" || return 1
		elif [ "$kind" = white ] || [ "$kind" = black ]; then
			jq -r --arg k "${kind}Cidrs" --arg v "$family" '.xrayLists[$k][]? | select(contains(":")==($v=="6"))' "$stage/snapshot" >"$tier_work/cidrs" || return 1
			awk -v n="$name" 'NF && $1 !~ /^#/ {if(NF!=1||$1!~/^[0-9a-fA-F:.\/]+$/)exit 1;print "add",n,$1}' "$tier_work/cidrs" >"$tier_work/entries" || return 1
			[ ! -s "$tier_work/entries" ] || ipset -! restore <"$tier_work/entries" || return 1
		fi
		awk '{print int($1)}' /proc/uptime >"$state.time" &&
			live_set_image "$set" "$state.old" && echo "$set" >"$state.next" &&
			mv "$state.next" "$state.intent" && ipset swap "$name" "$set" &&
			mv "$state.intent" "$state.swapped" || return 1
	done
}
tier_static() { live_swap static; }

live_sets_undo() {
	local id state name set age
	for id in static4 static6 regular4 regular6 dyn4 dyn6 white4 white6 black4 black6;do
		state="$tier_work/$id"
		[ -f "$state.intent" ] || [ -f "$state.swapped" ] || continue
		name="FL_${key}_$id"
		regular "$state.claim" && regular "$state.old" || return 1
		if [ -f "$state.swapped" ];then
			# Normal rollback keeps the original kernel object and timeouts.
			mv "$state.swapped" "$state.intent" || return 1
		else
			# Either direction may have completed. Rebuild only the detached
			# set. Never flush a name referenced by live packet filters.
			age=$(awk 'NR==1{t=$1;next} {print int($1)-t}' "$state.time" /proc/uptime) || return 1
			case "$age" in ''|*[!0-9]*) return 1 ;; esac
			awk -v n="$name" -v age="$age" '
				NF==1 {print "add",n,$1;next}
				NF!=2 {exit 1}
				$2==0 || $2>age {print "add",n,$1,"timeout",($2==0 ? 0 : $2-age)}
			' "$state.old" >"$tier_work/entries" && ipset flush "$name" || return 1
			[ ! -s "$tier_work/entries" ] || ipset restore <"$tier_work/entries" || return 1
		fi
		regular "$state.intent" && read -r set <"$state.intent" || return 1
		local slot_tag="${key#"${key%?}"}" fam="${id#${id%?}}"
		case "$fam:$set" in
		4:fss_[a-z_]*_"$slot_tag"|6:fss_[a-z_]*6_"$slot_tag") ;;
		*) return 1 ;;
		esac
		regular "$live/$set.owned" && ipset swap "$name" "$set" || return 1
		case "$id" in
		static*)
			live_set_image "$set" "$state.check" &&
				sort "$state.old" >"$state.expected" && sort "$state.check" >"$state.actual" &&
				cmp -s "$state.expected" "$state.actual" || return 1 ;;
		esac
		rm "$state.intent" || return 1
	done
}

live_dns_files() (
	local dir="$1" item
	cd "$live" || exit 1
	for item in joint-*;do
		[ -d "$item" ] || continue
		case "$item" in joint-*[!0-9a-f]*) exit 1 ;; esac
		private_dir "$item" && rm -r "$item" || exit 1
	done
	for item in "$dir"/joint-*;do
		[ -d "$item" ] || continue
		private_dir "$item" && cp -R "$item" . || exit 1
	done
	if [ -d "$live/airport" ]; then private_dir "$live/airport" && rm -r "$live/airport" || exit 1; fi
	if [ -d "$dir/airport" ]; then cp -R "$dir/airport" "$live/airport" && rm -f "$live"/airport/sidecar_*.worker || exit 1; fi
	for item in chn gfw white.list black.list joint.index joint.status dns.conf;do
		hot_copy "$dir/$item" "$live/$item" || exit 1
	done
	for item in smart block_list rotlist router.list fss_hosts nocache.txt whitelist_ip.txt;do
		if [ -f "$dir/$item" ]; then
			hot_copy "$dir/$item" "$live/$item" || exit 1
		else
			rm -f "$live/$item"
		fi
	done
)
live_dns_start() (
	local pid ticks wait_ms=5000 core_bin="" dns_specs="--spec tcp4:1053 --spec udp4:1053"
	cd "$live" &&
		host_dns_start &&
		read -r pid ticks <dns.worker &&
		{ [ ! -f smart ] || wait_ms=8000; } &&
		{ [ ! -f v6.sets ] || dns_specs="--spec tcp6:1053 --spec udp6:1053"; } &&
		"$proc" wait-all --pid "$pid" --start-time "$ticks" $dns_specs --timeout-ms "$wait_ms" >/dev/null &&
		if slot_is_standalone .; then
			core_bin=$(slot_core_bin .) && owned core.worker "$core_bin" "$PWD/standalone.json"
		else
			owned core.worker "$bins/xray" "$PWD/xray.json"
		fi
)
live_dns_stop() { stop_worker "$live/dns.worker" "$(host_dns_bin "$live")" "$live/dns.conf" && host_stop_airport_sidecars "$live"; }
tier_dns() {
	: >"$tier_work/dns.started" && live_dns_stop && live_dns_files "$stage" &&
		live_swap regular && live_swap dyn && live_swap white && live_swap black && live_dns_start
}

tier_routing() {
	hot_managed_core && cmp -s "$XRAY_CONFIG" "$HOT_WORK/old.json" &&
		: >"$tier_work/api.started" || return 1
	if cmp -s "$stage/xray.json" "$XRAY_CONFIG"; then
		apply_manual_overrides "$stage/core.json"
	else
		hot_managed_switch bridge && apply_manual_overrides "$stage/core.json"
	fi
}

live_prepare() {
	local file row
	mkdir "$stage" "$backup" || return 1
	jq -ce .snapshot "$source_file" >"$tier_work/request" &&
		jq -r '.steps[]' "$txn_work/confirmed.host" >"$tier_work/actions" || return 1
	cmp -s "$live/owner" "$tier_work/owner" || { live_fail_reason "运行槽位归属已变化，请刷新页面后重试"; return 1; }
	(cd "$live" && md5sum -c files.md5 >/dev/null && listeners) &&
		[ "$(cat "$live/ingress")" = "$iface $addr" ] || { live_fail_reason "运行槽位文件、监听端口或网桥 IP 已变化，建议重启插件后重试"; return 1; }
	if [ -n "${FSS_OLD_KEY:-}" ] && [ -s "$live/snapshot.key" ] && [ "$(cat "$live/snapshot.key")" = "$FSS_OLD_KEY" ]; then
		:
	elif [ -s "$txn_work/old" ]; then
		if ! jq -e --slurpfile prev "$live/snapshot" '.snapshot==$prev[0]' "$txn_work/old" >/dev/null; then
			sync_rev_from "$txn_work/old" "$active" || { live_fail_reason "运行快照修订同步失败"; return 1; }
		fi
	fi
	live_helpers || { live_fail_reason "旁路辅助代理进程状态异常，请先重启插件恢复"; return 1; }
	cp "$live/snapshot" "$live/files.md5" "$root/helpers.json" "$backup/" || return 1
	[ ! -f "$live/snapshot.key" ] || cp "$live/snapshot.key" "$backup/" || return 1
	[ ! -f "$live/core.json" ] || cp "$live/core.json" "$backup/" || return 1
	[ -s "$tier_work/actions" ] || return 0
	if slot_is_standalone "$live"; then
		! live_has routing || { live_fail_reason "当前核心为独立代理模式，不支持 Xray 路由原地热重载"; return 1; }
	else
		managed_core=$(hot_core_id) && [ -n "$managed_core" ] && echo "$managed_core" >"$tier_work/core" || { live_fail_reason "Xray 核心进程或 10085 控制端口未就绪"; return 1; }
	fi
	live_material || return 1
	live_tables_prepare || { live_fail_reason "防火墙规则预校验（iptables-restore -t）未通过"; return 1; }
	cp -R "$live/dual" "$live/ondemand" "$backup/" || return 1
	if ! slot_is_standalone "$live"; then
		mkdir "$HOT_WORK" || return 1
		if live_has routing;then
			local prep_rc=0 _hlog=""
			[ ! -s "$live/managed.tags" ] || cp "$live/managed.tags" "$HOT_WORK/old.owned" || return 1
			hot_managed_prepare "$stage/xray.json" "" host || prep_rc=$?
			if [ "$prep_rc" != 0 ]; then
				_hlog=$(tail -n 1 "$tier_work/log" 2>/dev/null | tr -d '\r' | cut -c1-120 || true)
				live_fail_reason "Xray 路由热重载预检未通过${_hlog:+（${_hlog}）}"
				return "$prep_rc"
			fi
		else
			hot_check_live_rules "$XRAY_CONFIG" && hot_managed_handlers "$XRAY_CONFIG" || { live_fail_reason "当前运行态 Xray 规则与出站核验不一致"; return 1; }
			jq -e --slurpfile old "$XRAY_CONFIG" '
				.routing.rules==$old[0].routing.rules and
				(.routing.balancers // [])==($old[0].routing.balancers // []) and
				(.burstObservatory // null)==($old[0].burstObservatory // null) and
				all(.outbounds[]; . as $b | any($old[0].outbounds[];.==$b))' "$stage/xray.json" >/dev/null || { live_fail_reason "Xray 路由或出站发生计划外变化"; return 1; }
		fi
	fi
	if live_has dns; then
		for file in "$live"/joint-* "$live"/joint.index "$live"/joint.status "$live"/airport;do
			[ ! -e "$file" ] || cp -R "$file" "$backup/" || return 1
		done
		cp "$live/chn" "$live/gfw" "$live/white.list" "$live/black.list" "$live/dns.conf" "$backup/" || return 1
		for file in smart block_list rotlist router.list fss_hosts nocache.txt whitelist_ip.txt;do
			[ ! -f "$live/$file" ] || cp "$live/$file" "$backup/" || return 1
		done
		(
			cd "$stage" || exit 1
			[ ! -f "$live/v6.sets" ] || : >v6.sets
			if [ -s "$live/snapshot" ] &&
				jq -e --slurpfile prev "$live/snapshot" '.rulesetRev!=null and .rulesetRev==$prev[0].rulesetRev and (.proxyIpv6==$prev[0].proxyIpv6) and ((.capabilities.routerProxy // false)==($prev[0].capabilities.routerProxy // false))' snapshot >/dev/null 2>&1; then
				[ ! -s "$live/whitelist_ip.txt" ] || cp "$live/whitelist_ip.txt" whitelist_ip.txt || :
				[ ! -s "$live/cn4" ] || cp "$live/cn4" cn4 || :
				[ ! -s "$live/cn6" ] || cp "$live/cn6" cn6 || :
			fi
			render_dns && sed "s|$stage/|$live/|g" dns.conf >next && mv next dns.conf || exit 1
			if [ -f airport/ss_node_domains_airport_targets.tsv ]; then
				sed "s|$stage/|$live/|g" airport/ss_node_domains_airport_targets.tsv >airport/ss_node_domains_airport_targets.tsv.next &&
					mv airport/ss_node_domains_airport_targets.tsv.next airport/ss_node_domains_airport_targets.tsv || exit 1
			fi
		) || { live_fail_reason "生成分流 DNS 运行配置失败"; return 1; }
	fi
	slot_is_standalone "$live" || hot_managed_core
}

# Rollback may need the old config, the old DNS files and scratch space
# for rebuilding and checking static sets. The candidate is disposable on
# undo. Back the difference with real blocks, even for a large -> small edit.
live_reserve() {
	local need blocks sizes free_kb=""
	# When /tmp has ample headroom (>= 32 MiB), skip writing/deleting zero blocks on every hot switch.
	free_kb=$(df -Pk "$root" 2>/dev/null | awk 'NR==2 && $4~/^[0-9]+$/ {print $4; exit}')
	if [ -n "$free_kb" ] && [ "$free_kb" -ge 32768 ]; then
		return 0
	fi
	set -- "$backup" "$stage" "$tier_work/material" "$tier_work/request"
	[ ! -s "$HOT_WORK/old.json" ] || set -- "$@" "$HOT_WORK/old.json"
	sizes=$(du -sk "$@") || return 1
	need=$(printf '%s\n' "$sizes" | awk '
		$1!~/^[0-9]+$/ {exit 1}
		NR==1 {kb=3*$1+512;next}
		NR<=4 {kb-=$1;next}
		{kb+=$1}
		END{if (NR<4) exit 1;print (kb>0 ? kb : 0)}') || return 1
	[ "$need" -gt 0 ] || return 0
	blocks=$(((need+63)/64))
	dd if=/dev/zero of="$tier_work/reserve" bs=65536 count="$blocks" 2>/dev/null &&
		[ "$(wc -c <"$tier_work/reserve")" -eq "$((blocks*65536))" ]
}

# Free the reserve before any command that needs to write a file. None of
# these paths holds the previous generation, API undo log or ipset images.
live_reclaim() {
	local dir
	rm -f "$tier_work/reserve" "$tier_work/request" || return 1
	for dir in "$stage" "$tier_work/material";do
		[ -d "$dir" ] || continue
		private_dir "$dir" && rm -r "$dir" || return 1
	done
}

live_publish() (
	local from="$1" file
	cd "$live" || exit 1
	if [ -s "$tier_work/actions" ];then
		for file in dual ondemand;do
			if [ -d "$file.next" ];then private_dir "$file.next" && rm -r "$file.next" || exit 1;fi
			private_dir "$from/$file" && cp -R "$from/$file" "$live/$file.next" || exit 1
			if [ -d "$file" ];then private_dir "$file" && rm -r "$file" || exit 1;fi
			mv "$file.next" "$file" || exit 1
		done
		if [ ! -f "$tier_work/helpers.gen" ]; then
			hot_copy "$from/helpers.json" "$root/helpers.json" || exit 1
		fi
		[ ! -f "$from/core.json" ] || hot_copy "$from/core.json" "$live/core.json" || exit 1
	fi
	if [ "$from" = "$backup" ];then
		if [ -f "$backup/snapshot.key" ]; then
			hot_copy "$backup/snapshot.key" "$live/snapshot.key" || exit 1
		else
			rm -f "$live/snapshot.key"
		fi
		hot_copy "$backup/snapshot" "$live/snapshot" && hot_copy "$backup/files.md5" "$live/files.md5" || exit 1
	else
		if [ -n "${FSS_CANDIDATE_KEY:-}" ]; then
			printf '%s\n' "$FSS_CANDIDATE_KEY" >"$live/snapshot.key"
		else
			rm -f "$live/snapshot.key"
		fi
		hot_copy "$tier_work/request" "$live/snapshot" &&
			slot_md5_manifest >files.next &&
			mv files.next files.md5 || exit 1
	fi
	hot_copy "$live/snapshot" "$root/request.json" &&
		{ host_prune_stale_dns_caches "$live" || :; }
)

live_undo() {
	live_reclaim || return 1
	if [ -f "$tier_work/prepared" ]; then
		if [ -f "$tier_work/api.started" ];then
			read -r managed_core <"$tier_work/core" && hot_managed_restore || return 1
			[ ! -f "$backup/core.json" ] || apply_manual_overrides "$backup/core.json" || return 1
		fi
		if [ -f "$tier_work/dns.started" ];then live_dns_stop || return 1;fi
		live_sets_undo || return 1
		if [ -f "$tier_work/fw.started" ];then live_tables_undo || return 1;fi
		if [ -f "$tier_work/publishing" ];then live_publish "$backup" || return 1;fi
		if [ -f "$tier_work/dns.started" ];then
			live_dns_files "$backup" && live_dns_start || return 1
		fi
		rm "$tier_work/prepared"
	fi
	if [ -f "$tier_work/helpers.gen" ]; then
		fss_shunt_helpers helpers-abort live || return 1
		rm -f "$tier_work/helpers.gen"
	fi
}

live_finish() {
	local set_id name
	if [ -f "$tier_work/helpers.gen" ]; then
		fss_shunt_helpers helpers-commit live || return 1
		rm -f "$tier_work/helpers.gen"
	fi
	ipset list -n >"$tier_work/remaining" || return 1
	for set_id in static4 static6 regular4 regular6 dyn4 dyn6 white4 white6 black4 black6;do
		[ -f "$tier_work/$set_id.claim" ] || continue
		name="FL_${key}_$set_id"
		grep -Fxq "$name" "$tier_work/remaining" || continue
		ipset destroy "$name" || return 1
	done
	# Don't leave a half-deleted change/ missing its transaction identity.
	mv "$tier_work" "$root/finished" && rm -r "$root/finished"
}

live_abort() {
	local set_id name owner_key=""
	live_reclaim || :
	if [ -f "$tier_work/helpers.gen" ]; then
		fss_shunt_helpers helpers-abort live || :
		rm -f "$tier_work/helpers.gen"
	fi
	owner_key=$(cat "$tier_work/owner" 2>/dev/null || true)
	if [ -n "$owner_key" ] && ipset list -n >"$tier_work/remaining" 2>/dev/null; then
		for set_id in static4 static6 regular4 regular6 dyn4 dyn6 white4 white6 black4 black6;do
			[ -f "$tier_work/$set_id.claim" ] || continue
			name="FL_${owner_key}_$set_id"
			grep -Fxq "$name" "$tier_work/remaining" || continue
			ipset destroy "$name" 2>/dev/null || :
		done
	fi
	mv "$tier_work" "$root/finished" && rm -rf "$root/finished"
}

live_command() (
	local txn_id="$4" txn_dir="$5" txn_tool="$tool" txn_work="${3%/*}"
	local tier_work="$root/change" live="$root/$active" key="${id%?}$active"
	local stage="$tier_work/stage" backup="$tier_work/backup" start rc=0 managed_core=""
	local HOT_STATE_DIR="$live" HOT_WORK="$tier_work/routing" XRAY_CONFIG="$live/xray.json"
	local XAPI_TOOL_BIN="$bins/xapi-tool" XRAY_BIN="$bins/xray" XRAY_API_SERVER=127.0.0.1:10085
	local HOT_CURL_BIN="$bins/curl-fancyss"
	local FSS_SHUNT_RUNTIME_ACTIVE_FILE=/dev/null ss_basic_furl
	case "$1" in
	undo|finish|abort)
		if [ "$1" != undo ] && [ -d "$root/finished" ];then
			private_dir "$root/finished" && rm -r "$root/finished" || exit 1
		fi
		[ -e "$tier_work" ] || exit 0
		private_dir "$tier_work" && [ "$(cat "$tier_work/request.id")" = "$txn_id" ] || exit 1
		if [ "$1" = abort ];then
			case "$(cat "$tier_work/owner" 2>/dev/null)" in "${id%?}"[ab]) ;; *) exit 1 ;; esac
			live_abort
			exit $?
		fi
		[ "$(cat "$tier_work/owner")" = "$key" ] || exit 1
		if [ "$1" = finish ];then live_finish;else live_undo;fi
		exit $? ;;
	esac
	[ -n "$active" ] && private_dir "$live" && regular "$source_file" &&
		regular "$txn_work/confirmed.host" && [ -d "/sys/class/net/$iface/bridge" ] || exit 1
	addr=$(ip -4 addr show dev "$iface" | awk '$1=="inet"{split($2,a,"/");print a[1];exit}')
	[ -n "$addr" ] && mkdir "$tier_work" && echo "$txn_id" >"$tier_work/request.id" &&
		echo "$key" >"$tier_work/owner" || exit 1
	ss_basic_furl=$(dbus get ss_basic_furl)
	[ -n "$ss_basic_furl" ] || ss_basic_furl=https://www.google.com/generate_204
	start=$(tier_clock)
	live_prepare || rc=$?
	if [ "$rc" = 0 ]; then
		{ [ ! -s "$tier_work/actions" ] || live_reserve; } && : >"$tier_work/prepared" || { live_fail_reason "临时目录空间不足，无法预留回滚空间"; rc=1; }
	fi
	tier_record prepare "$start" || exit 1
	if [ "$rc" = 0 ];then
		case "$txn_id" in
		cat-*) ( txn_id=""; tier_run "$txn_work/confirmed.host" ) || rc=1 ;;
		*) tier_run "$txn_work/confirmed.host" || rc=1 ;;
		esac
		if [ "$rc" != 0 ] && [ ! -s "$txn_work/fail.reason" ]; then
			local _last_step="" _last_log=""
			_last_step=$(tail -n 1 "$tier_work/timing" 2>/dev/null | awk '{print $1}' || true)
			_last_log=$(tail -n 1 "$tier_work/log" 2>/dev/null | tr -d '\r' | cut -c1-120 || true)
			case "$_last_step" in
			static) _last_step="切换静态地址集合" ;;
			firewall) _last_step="更新设备入口与防火墙规则" ;;
			dns) _last_step="重载分流 DNS 与地址集合" ;;
			routing) _last_step="热更新 Xray 分流规则与出站" ;;
			cron) _last_step="更新定时任务" ;;
			esac
			live_fail_reason "热切换步骤${_last_step:+「${_last_step}」}执行失败${_last_log:+（${_last_log}）}"
		fi
	fi
	# Keep step timings when the job shares /tmp with the generation and
	# the final publication runs out of space.
	cp "$tier_work/timing" "$txn_work/execution" || exit 1
	if [ "$rc" = 0 ];then
		: >"$tier_work/publishing" && live_publish "$stage" || { live_fail_reason "写入新运行快照失败，请检查 /tmp 剩余空间"; rc=1; }
	fi
	# Inline local verification right after publish for Tier 0/1/2 (no DNS restart),
	# eliminating a redundant cold ss_shunt_engine.sh verify local process spawn.
	if [ "$rc" = 0 ] && [ "${FSS_VERIFY_FULL_PROBE:-0}" != 1 ] && ! live_has dns; then
		if ( cd "$live" && listeners && verify_firewall_sets ); then
			printf '%s %s\n' "$txn_id" "${FSS_CANDIDATE_KEY:-}" >"$txn_work/live.verified" 2>/dev/null || :
		else
			live_fail_reason "热切换后监听端口或防火墙集合核验未通过"
			rc=1
		fi
	fi
	if [ "$rc" != 0 ] && [ -s "$tier_work/log" ]; then
		tail -n 3 "$tier_work/log" >&2
	fi
	exit "$rc"
)
