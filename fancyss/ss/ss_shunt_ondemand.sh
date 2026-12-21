#!/bin/sh
# B17: private B15/B16 candidate lifecycle. The logical names in the
# receipt map to per-trial names in dual.json, never to the live lists.
od_render() {
	local input="$1" folder="$2" tools="$3"
	jq -ce '.snapshot' "$input" |
		"$tool" shunt-ondemand --stdin --bin-dir "$tools" --dat-dir /koolshare/ss/rules_ng2/dat \
			--output-dir "$folder/ondemand" >/dev/null || return 1
	jq -e --slurpfile map "$folder/dual/dual.json" '
		. as $od | $map[0] as $m |
		.ok and .planDigest==$m.planDigest and
		([.sets[].name]|sort) ==
		([$m.v4.sets,$m.v6.sets|objects|keys[]|select(startswith("shunt_od_"))]|sort)
	' "$folder/ondemand/receipt.json" >/dev/null
}

od_clock() {
	awk '{ print int($1*1000) }' /proc/uptime
}

# Do not reset a learned address to the full timeout on a cold switch.
# Only carry when the effective host lists are identical. ipset contains
# no host provenance: a changed list must be refilled by the resolver.
od_snapshot() {
	local old="$1" new="$2" ver logical setfile set now carry=0
	[ -n "$old" ] || return 0
	if cmp -s "$old/ondemand/shunt_ondemand_domains.txt" "$new/ondemand/shunt_ondemand_domains.txt" &&
		cmp -s "$old/ondemand/shunt_ondemand_full.txt" "$new/ondemand/shunt_ondemand_full.txt" &&
		jq -e --slurpfile next "$new/ondemand/receipt.json" '.rulesetRev==$next[0].rulesetRev' "$old/ondemand/receipt.json" >/dev/null; then
		carry=1
		# On a change to the regular list, upstream or guard inputs, an
		# old IP has no reliable name/owner. Refill after reclassification.
		if [ -f "$old/joint.key" ] || [ -f "$new/joint.key" ]; then
			cmp -s "$old/joint.key" "$new/joint.key" || carry=0
		fi
	fi
	for ver in 4 6; do
		logical=shunt_od_dyn
		[ "$ver" = 4 ] || logical=shunt_od_dyn6
		set=$(jq -r --arg k "$logical" ".v$ver.sets[\$k] // empty" "$old/dual/dual.json") || return 1
		[ -n "$set" ] || continue
		regular "$old/$set.owned" || return 1
		setfile=$old/learned$ver
		now=$(od_clock) || return 1
		ipset save "$set" >"$setfile.raw" || return 1
		awk -v name="$set" -v now="$now" '
			$1=="create" {next}
			$1=="add" && $2==name && $3~/^[0-9a-fA-F:.]+$/ && $4=="timeout" && $5~/^[0-9]+$/ {
				if ($5>0 && $5<=86400) printf "%s %.0f\n",$3,now+1000*$5
				next
			}
			{ exit 1 }' "$setfile.raw" >"$setfile" && rm "$setfile.raw" || return 1
		if [ "$carry" = 1 ]; then cp "$setfile" "$new/learned$ver" || return 1; fi
	done
}

od_import() {
	local name="$1" logical="$2" t0 now input="./ondemand/$2.txt" restore="./od.$family.restore"
	t0=$(od_clock) || return 1
	case "$logical" in
	shunt_od_dyn|shunt_od_dyn6)
		input="./learned$family"
		[ -s "$input" ] || return 0
		regular "$input" || return 1
		awk -v s="$name" -v now="$t0" '
			NF!=2 || $1!~/^[0-9a-fA-F:.]+$/ || $2!~/^[0-9]+$/ {exit 1}
			{left=int(($2-now)/1000); if(left>0 && left<=86400) print "add",s,$1,"timeout",left}
		' "$input" >"$restore" || return 1 ;;
	shunt_od_static|shunt_od_static6)
		regular "$input" || return 1
		awk -v s="$name" '
			NF!=1 || $1!~/^[0-9a-fA-F:.]+\/[0-9]+$/ {exit 1}
			{ print "add",s,$1 }
		' "$input" >"$restore" || return 1 ;;
	*) return 1 ;;
	esac
	if [ -s "$restore" ]; then ipset restore <"$restore" || return 1; fi
	rm "$restore" || return 1
	now=$(od_clock) || return 1
	awk -v name="$logical" -v t="$t0" -v n="$now" 'BEGIN{printf "%s %.0f\n",name,n-t}' >>./od-times
}

od_create() {
	local item="$1" logical size count
	case "$item" in "${prefix}_s"*) ;; *) return 1 ;; esac
	logical=$(jq -er --arg set "$item" ".v$family.sets|to_entries[]|select(.value==\$set)|.key" "$data") || return 1
	case "$logical" in
	shunt_od_dyn|shunt_od_dyn6)
		regular ./ondemand/receipt.json &&
			ipset create "$item" hash:ip family "$addrtype" hashsize 64 maxelem 65536 timeout 86400 || return 1 ;;
	shunt_od_static|shunt_od_static6)
		regular "./ondemand/$logical.txt" || return 1
		count=$(wc -l <"./ondemand/$logical.txt") || return 1
		size=64
		while [ "$size" -lt "$count" ] && [ "$size" -lt 65536 ]; do size=$((size * 2)); done
		ipset create "$item" hash:net family "$addrtype" hashsize "$size" maxelem "$size" || return 1 ;;
	gfwlist|white_list|black_list|ignlist|ignlist6|router)
		ipset create "$item" hash:ip family "$addrtype" hashsize 64 maxelem 65536 timeout 86400 || return 1 ;;
	*) ipset create "$item" hash:ip family "$addrtype" hashsize 64 maxelem 1 || return 1 ;;
	esac
	: >"./$item.owned" || { ipset destroy "$item"; return 1; }
	case "$logical" in shunt_od_*) od_import "$item" "$logical" || return 1 ;; esac
	return 0
}
