#!/bin/sh
# Called with the profile writer lock. The only persistent inputs to an
# external selector are its validated digest and the fixed category FSS.
extra_hash() {
	[ "${#1}" = 32 ] || return 1
	case "$1" in *[!a-f0-9]*) return 1 ;; esac
}
extra_file() {
	extra_hash "$2" || return 1
	case "$1" in site|ip) ;; *) return 1 ;; esac
	printf 'geo%s_extra_%.16s.dat\n' "$1" "$2"
}
extra_check() {
	local digest
	[ -f "$1" ] && [ ! -L "$1" ] || return 1
	digest=$(md5sum <"$1") && [ "${digest%% *}" = "$2" ]
}
extra_put() (
	local type="$1" source="$2" dir="$3" digest file
	[ -s "$source" ] || exit 0
	digest=$(md5sum <"$source") || exit 1
	digest=${digest%% *}
	file=$(extra_file "$type" "$digest") || exit 1
	[ ! -L "$dir" ] && mkdir -p "$dir" && chmod 700 "$dir" || exit 1
	if [ ! -e "$dir/$file" ] && [ ! -L "$dir/$file" ];then
		local stage="$dir/.new-$file"
		rm -f "$stage" && cp "$source" "$stage" &&
			extra_check "$stage" "$digest" && mv "$stage" "$dir/$file" ||
			{ rm -f "$stage"; exit 1; }
	fi
	extra_check "$dir/$file" "$digest" && echo "$digest"
)

# Bind only regular content-addressed objects. Keep the current generation
# accessible when a draft is edited or an apply is rolled back.
extra_assets() (
	local src="$1" dir="$2" view="$3" builtin="$4" kind sum file
	[ ! -L "$view" ] && mkdir -p "$view" && chmod 700 "$view" || exit 1
	for file in geoip.dat geosite.dat;do
		[ -s "$builtin/$file" ] && ln -sfn "$builtin/$file" "$view/$file" || exit 1
	done
	jq -r '(.snapshot//.).customPresets[]? | .extra? | objects |
		(["site",.site],["ip",.ip]) | select(.[1]!="") | @tsv' "$src" >"$view/links" || exit 1
	while read -r kind sum;do
		file=$(extra_file "$kind" "$sum") && extra_check "$dir/$file" "$sum" &&
			ln -sfn "$dir/$file" "$view/$file" || exit 1
	done <"$view/links"
	rm "$view/links"
)

extra_compile() (
	local input="$1" dir="$2" tool="$3" work="$4" kind command digest file
	umask 077
	mkdir "$work" && cd "$work" || exit 1
	# Split references to built-in categories from the user's own entries.
	jq -ce '
		def entries($key;$encoded):
			if has($encoded) then (.[$encoded]|@base64d|split("\n")) else .[$key]//[] end |
			arrays | map(sub("^\\s+|\\s+$";"";"g") | select(length!=0 and (startswith("#")|not)));
		def clean: sub("\\s+#.*$";"") | sub("\\s+$";"");
		def domain:
			if startswith("regexp:") then . else clean |
			sub("^domain-suffix,";"domain:";"i") | sub("^domain-keyword,";"keyword:";"i") |
			sub("^domain,";"full:";"i") | sub("^(?<prefix>(?:domain:|full:)?)\\*\\.";"\(.prefix)") end;
		. as $row | (entries("domains";"domain_b64")|map(domain)) as $d |
		(entries("ips";"ip_b64")|map(clean|sub("^ip-cidr:";"";"i"))) as $i |
		{group:{id:"FSS",domains:[$d[]|select(startswith("geosite:")|not)],
			ips:[$i[]|select(startswith("geoip:")|not)]},
		 meta:{id:$row.id,label:($row.label//$row.name//$row.id),description:($row.description//""),
			policy:($row.policy//"proxy"),custom:true,group:"定制规则",
			extra:{siteRefs:[$d[]|select(startswith("geosite:"))|.[8:]],
			ipRefs:[$i[]|select(startswith("geoip:"))|.[6:]]}}} |
		select((.meta.id|test("^[A-Za-z0-9_-]{1,64}$")) and (.meta.label|type=="string" and length>0 and length<=128) and
			(.meta.description|type=="string" and length<=1024) and (.meta.policy|type=="string") and
			all(.meta.extra[][];test("^[a-zA-Z0-9_@.-]+$")) and ($d+$i|length)>0)
	' "$input" >input.json || exit 1
	jq -ce '[.group|select((.domains+.ips|length)>0)]' input.json >compile.json &&
		"$tool" compile -i compile.json -o out || exit 1
	for kind in site ip;do
		command=export; [ "$kind" = site ] || command=geoip-export
		file="out/geo${kind}_extra.dat"
		: >"$kind.lines"
		if [ -s "$file" ];then
			"$tool" "$command" -i "$file" -c FSS -o "$kind.lines" && [ -s "$kind.lines" ] || exit 1
		fi
		extra_put "$kind" "$file" "$dir" >"$kind.hash" || exit 1
	done
	jq -ce --arg site "$(cat site.hash)" --arg ip "$(cat ip.hash)" \
		--argjson ns "$(wc -l <site.lines)" --argjson ni "$(wc -l <ip.lines)" '
		.meta | .extra += {site:$site,ip:$ip} |
		.site_count=($ns+(.extra.siteRefs|length))|.ip_count=($ni+(.extra.ipRefs|length))' input.json
)

extra_read() (
	local input="$1" dir="$2" tool="$3" work="$4" kind sum file command
	mkdir "$work" && cd "$work" || exit 1
	for kind in site ip;do
		command=export; [ "$kind" = site ] || command=geoip-export
		sum=$(jq -er --arg k "$kind" '.extra[$k]' "$input") || exit 1
		: >"$kind.lines"
		[ -n "$sum" ] || continue
		file=$(extra_file "$kind" "$sum") && extra_check "$dir/$file" "$sum" &&
			"$tool" "$command" -i "$dir/$file" -c FSS -o "$kind.lines" || exit 1
	done
	jq -ce --rawfile d site.lines --rawfile i ip.lines '
		.domains=(($d|split("\n")|map(select(length>0))) + [.extra.siteRefs[]?|"geosite:"+.]) |
		.ips=(($i|split("\n")|map(select(length>0))) + [.extra.ipRefs[]?|"geoip:"+.])' "$input"
)

extra_gc() (
	set +f
	local ledger="$1" dir="$1/extra" file kind sum
	[ -d "$dir" ] || exit 0
	[ ! -L "$dir" ] && [ ! -e "$ledger/txn.json" ] && [ ! -e "$ledger/catalog.pending" ] || exit 1
	echo '{"op":"archive-load"}' | "$profile_tool" shunt-journal --output-dir "$ledger" --stdin |
		jq -er 'select(.ok)|[.customPresets[],.appliedCustomPresets[]?] |
			[.[]|.extra?|objects|(.site,.ip)|select(length>0)|.[0:16]]|join(" ")' >extra.keep || exit 1
	for file in "$dir"/geo*_extra_*.dat;do
		[ -f "$file" ] && [ ! -L "$file" ] || continue
		sum=${file##*_}; sum=${sum%.dat}
		case "$sum" in *[!a-f0-9]*) continue ;; esac
		[ "${#sum}" = 16 ] || continue
		grep -Fq "$sum" extra.keep && continue
		rm -f "$file" || exit 1
	done
	rm -f extra.keep
)

# These operations share the authenticated, revision-bound profile bridge.
# Updating a library advances the saved generation only. The caller still
# explicitly applies the draft through the normal preview/confirm transaction.
extra_request() (
	local lib="$ledger/extra" tool="/koolshare/bin/geotool" id bind="$PWD" rc
	id=$(jq -er '.preset.id | strings | select(test("^[A-Za-z0-9_-]{1,64}\\z"))' body) || exit 1
	jq -ce --arg id "$id" '[.customPresets[]|select(.id==$id)]|if length>1 then error("duplicate") else .[0] end//{}' archive >prior || exit 1
	case "$method" in
	readPreset)
		jq -e 'has("id")' prior >/dev/null || exit 1
		if jq -e '.extra!=null' prior >/dev/null; then
			extra_read "$bind/prior" "$lib" "$tool" "$bind/decoded" >item || exit 1
		else
			jq -ce '.domains=(.domains//((.domain_b64//"")|@base64d|split("\n"))) |
				.ips=(.ips//((.ip_b64//"")|@base64d|split("\n")))' prior >item || exit 1
		fi
		jq -ce '{ok:true,status:"ok",preset:.}' item | bridge_receipt
		exit $? ;;
	deletePreset)
		jq -e 'has("id")' prior >/dev/null || exit 1
		if jq -e --arg id "$id" 'any((.profiles,.appliedProfiles)|objects|(.remaining_xray,.devices[])|.rules[]?;
			.match_type=="preset" and .preset_id==$id)' archive >/dev/null;then
			bridge_error conflict "运行版或草稿仍引用这个集合，请先移除引用并应用，含暂停和休眠的规则。"
			exit $?
		fi
		echo null >item ;;
	savePreset)
		jq -e --arg id "$id" 'all(.[]; .id!=$id)' /koolshare/ss/rules_ng2/meta/presets.json >/dev/null || exit 1
		jq -ce '.preset | select((.label|type)=="string" and (.domains|type)=="array" and (.ips|type)=="array" and
			all(.domains[],.ips[];type=="string" and (explode|all(.>=32)))) |
			{id,label:.label,description,policy,domains,ips}' body >text &&
			extra_compile "$bind/text" "$lib" "$tool" "$bind/compiled" >item || {
				bridge_error failed "无法编译定制规则，请检查域名、地址、分类和可用空间。"
				exit $?
			}
		if jq -e --slurpfile old prior '.==$old[0]' item >/dev/null;then
			jq -c '{ok:true,status:"noop",savedRev,appliedRev}' archive|bridge_receipt
			exit $?
		fi ;;
	*) exit 1 ;;
	esac
	jq -ce --slurpfile row item --arg id "$id" '
		{op:"archive-save",baseRev:.savedRev,profiles:(.profiles|.rev+=1),
		customPresets:([.customPresets[]|select(.id!=$id)] + [$row[0]|objects])}' archive |
		bridge_store >saved.result && jq -e '.ok and .status=="saved"' saved.result >/dev/null || exit 1
	extra_gc "$ledger" || :
	jq -ce '{ok,status,savedRev,appliedRev}' saved.result | bridge_receipt
)

# Only private backups include referenced DAT objects (running and saved).
# Derive paths from the verified index, never from a backup filename.
extra_manifest() {
	jq -er '[.customPresets[],.appliedCustomPresets[]?] |
		[.[]|.extra?|objects|(["site",.site],["ip",.ip])|select(.[1]!="")|@tsv]
		|unique|join("\n")' "$1"
}
extra_pack() (
	local ledger="$1" path="$2" work="$3" kind sum file
	extra_manifest "$path" >"$work/dat.list" || exit 1
	: >"$work/dat.ndjson"
	while read -r kind sum;do
		[ -n "$kind" ] || continue
		file=$(extra_file "$kind" "$sum") && extra_check "$ledger/extra/$file" "$sum" &&
			base64 <"$ledger/extra/$file" >"$work/dat.b64" &&
			jq -cn --arg h "$sum" --rawfile b "$work/dat.b64" '{key:$h,value:($b|gsub("\\s";""))}' >>"$work/dat.ndjson" || exit 1
	done <"$work/dat.list"
	[ -s "$work/dat.ndjson" ] || exit 0
	jq -c --slurpfile b "$work/dat.ndjson" '.extraBlobs=($b|from_entries)' "$path" >"$work/dat.backup" &&
		mv "$work/dat.backup" "$path"
)
extra_unpack() (
	local ledger="$1" source="$2" tool="$3" work="$4" kind sum file op
	jq -ce .shunt_profiles "$source" >"$work/dat.source" &&
		extra_manifest "$work/dat.source" >"$work/dat.list" || exit 1
	while read -r kind sum;do
		[ -n "$kind" ] || continue
		file=$(extra_file "$kind" "$sum") || exit 1
		op=stat; [ "$kind" = site ] || op=geoip-stat
		[ ! -L "$ledger/extra" ] && mkdir -p "$ledger/extra" &&
			jq -er --arg k "$sum" '.extraBlobs[$k]|strings' "$work/dat.source" >"$work/dat.b64" &&
			base64 -d <"$work/dat.b64" >"$ledger/extra/$file" &&
			extra_check "$ledger/extra/$file" "$sum" &&
			"$tool" "$op" -i "$ledger/extra/$file" -c FSS >/dev/null || exit 1
	done <"$work/dat.list"
)

# Only the installer/restore job calls this function. Profiles keep rule
# and target identities; equal saved and running inputs share the same DATs.
extra_compact_tree() (
	local input="$1" dir="$2" tool="$3" dst="$4" seq=0
	mkdir "$dst" && cd "$dst" || exit 1
	jq -ce '
	  def convert($card):
	    .rules |= map(if .match_type!="custom" then . else
	      .preset_id=("import_"+$card+"_"+.id) |
	      ._import={id:.preset_id,label:(if (.name//"")!="" then .name else ("导入规则 "+.id) end),
	        domains:.custom_domains,ips:.custom_ips} |
	      .match_type="preset" | .custom_domains=[] | .custom_ips=[] end);
	  .doc.migration_meta=null |
	  .doc.remaining_xray |= convert("default") |
	  .doc.devices |= (to_entries|map(.key as $n|.value|convert("d"+($n|tostring)))) |
	  .items += [.doc|(.remaining_xray,.devices[])|.rules[]|._import? // empty] |
	  del(.doc.remaining_xray.rules[]._import,.doc.devices[].rules[]._import)
	' "$input" >converted || exit 1
	jq -r '.items|keys[]' converted >items || exit 1
	: >list
	while IFS= read -r item;do
		seq=$((seq+1))
		# read via jq so an external printf never receives a full preset
		jq -ce --argjson n "$seq" '.items[$n-1]' converted >row || exit 1
		if jq -e '.extra!=null' row >/dev/null;then
			cat row >>list || exit 1
		else
			extra_compile "$PWD/row" "$dir" "$tool" "$PWD/new-$seq" >>list || exit 1
		fi
	done <items
	jq -ce --slurpfile items list '{doc,items:$items}' converted
)
extra_normalize() (
	local node="$1" ledger="$2" dir="$3" tool="${1%/*}/geotool" side
	cd "$dir" || exit 1
	echo '{"op":"archive-load"}' | "$node" shunt-journal --output-dir "$ledger" --stdin >archive &&
		jq -e '.ok' archive >/dev/null || exit 1
	if jq -e '.origin=="native"' archive >/dev/null;then
		echo '{"ok":true,"status":"existing"}'
		exit 0
	fi
	jq -ce '{doc:.profiles,items:.customPresets}' archive >saved.json &&
		jq -ce '{doc:(.appliedProfiles//.profiles),items:(.appliedCustomPresets//.customPresets)}' archive >running.json || exit 1
	extra_compact_tree "$dir/saved.json" "$ledger/extra" "$tool" "$dir/s" >saved || exit 1
	if cmp -s running.json saved.json;then cp saved applied || exit 1
	else extra_compact_tree "$dir/running.json" "$ledger/extra" "$tool" "$dir/a" >applied || exit 1;fi
	jq -cen --slurpfile s saved --slurpfile a applied '
		{op:"archive-normalize",baseRev:$s[0].doc.rev,profiles:$s[0].doc,customPresets:$s[0].items,
		appliedProfiles:$a[0].doc,appliedCustomPresets:$a[0].items}' >request &&
		"$node" shunt-journal --output-dir "$ledger" --stdin <request >normalized &&
		jq -ce 'select(.ok and .status=="normalized")' normalized
)
