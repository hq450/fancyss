#!/bin/sh
# B20. Classify DNS names before either resolver starts. No live set edits.
# Output files belong to the candidate, never to the user's lists.
# B33. Only the service owner can name an immediately preceding private
# generation. Keep classified names, never carry a config, cache-db or ipset.
# Do not use the plan digest as the classification key: changing a slot or
# a proxy endpoint need not change the DNS classification.
fss_joint_key() (
	local src digest
	{
		printf '%s\n' 'joint-lists-v1' "$engine" "$allow6" "$upstream"
		jq -ce '[.rulesetRev,.filterOnDemandAAAA,.sets]' "$od/receipt.json" || exit 1
		# Classification only depends on domain lists and effective engine/ipv6/policy
		# structure, never on DNS upstream servers, default-tag strategy, or AAAA drop flags
		# (those are hashed into the per-config cache-file/cache-db sig below).
		awk '
			$1~/^(proxy-server|proxy-group|proxy-protocol|group)$/ {print}
		' "$tmp/base" || exit 1
		for src in "$tmp/protected" "$gfw" "$chn" "$od/regular.tokens" \
			"$od/shunt_ondemand_domains.txt" "$od/shunt_ondemand_full.txt"; do
			[ -f "$src" ] && digest=$(md5sum <"$src") || exit 1
			echo "${digest%% *}"
		done
	} >"$tmp/inputs" || exit 1
	digest=$(md5sum <"$tmp/inputs") || exit 1
	echo "${digest%% *}"
)

# Cache files are data, not a shell or an md5sum command file. Check the
# fixed set of filenames and verify the bytes *after* making an independent
# copy, so a later failure or cleanup cannot damage the current generation.
fss_joint_manifest() (
	local name sum
	cd "$1" || exit 1
	for name in regular.list regular.full joint.list joint.full ondemand.list ondemand.full skip.list; do
		[ ! -L "$name" ] || exit 1
		[ -e "$name" ] || continue
		[ -s "$name" ] && [ -f "$name" ] && sum=$(md5sum "$name") || exit 1
		echo "$sum"
	done
)

fss_joint_reuse() (
	local source="$1" index="$1/joint.index" key generation name
	[ -n "$source" ] && [ -d "$source" ] && [ ! -L "$source" ] &&
		[ -f "$index" ] && [ ! -L "$index" ] || exit 1
	read -r key generation <"$index" && [ "$key" = "$class_key" ] || exit 1
	case "$generation" in *[!0-9a-f]*) exit 1 ;; esac
	[ "${#generation}" = 32 ] || exit 1
	source="$source/joint-$generation"
	[ -d "$source" ] && [ ! -L "$source" ] || exit 1
	for name in regular.list regular.full joint.list joint.full ondemand.list ondemand.full skip.list; do
		[ ! -L "$source/$name" ] || exit 1
		[ -e "$source/$name" ] || continue
		[ -f "$source/$name" ] && cp "$source/$name" "$tmp/lists/$name" || exit 1
	done
	fss_joint_manifest "$tmp/lists" >"$tmp/manifest" &&
		{ echo "$key $generation"; cat "$tmp/manifest"; } >"$tmp/check" &&
		cmp -s "$index" "$tmp/check"
)

fss_joint_classify() (
	local nt="${FSS_NODE_TOOL_BIN:-/koolshare/bin/node-tool}"
	[ -x "$nt" ] || return 1
	"$nt" dns-joint-classify \
		--engine "$engine" \
		--output-dir "$tmp/lists" \
		--protected "$tmp/protected" \
		--gfw "$gfw" \
		--regular-tokens "$od/regular.tokens" \
		--od-domains "$od/shunt_ondemand_domains.txt" \
		--od-full "$od/shunt_ondemand_full.txt" \
		--chn "$chn"
)

fss_dns_joint() (
	local engine="$1" conf="$2" od="$3" map="$4" core="$5" allow6="$6" upstream="$7"
	local dir="${od%/*}" tmp sig dest file tag groups="" r_groups="" gf4=gfwlist gf6=gfwlist6
	local w4=white_list w6=white_list6 bk4=black_list bk6=black_list6 ig4=ignlist ig6=ignlist6 rt4="" rt6=""
	local od4=shunt_od_dyn od6=shunt_od_dyn6 gfw="" chn="" sets="" flags="" cache="" feature="" od_target=""
	[ "$dir" != "$od" ] && [ "$dir" != /tmp ] && [ -d "$dir" ] && [ ! -L "$dir" ] && [ ! -L "$od" ] || return 1
	[ -s "$conf" ] && [ -f "$od/regular.tokens" ] && [ -x "$core" ] || return 1
	jq -e '.ok and (.sets|type=="array")' "$od/receipt.json" >/dev/null || return 1
	umask 077
	tmp="$dir/.joint.$$"
	mkdir "$tmp" || return 1
	# BusyBox ash drops locals before a subshell EXIT trap runs.
	joint_work="$tmp"
	trap 'test -n "$joint_work" && rm -rf "$joint_work"' EXIT

	# Recover only our own commented source entries on a SmartDNS refresh.
	awk '
		/^# FSS_OD_BEGIN$/ {if (skip) exit 1; skip=1; next}
		/^# FSS_OD_END$/ {skip=0; next}
		!skip {sub(/^# FSS_BASE /,""); print}
		END {if (skip) exit 1}
	' "$conf" >"$tmp/base" || return 1
	awk '
		$1=="group" {g=$2}
		$1=="group-dnl" && g~/^(white|node|airport_.+|null)$/ {n=split($2,a,","); for(i=1;i<=n;i++)print a[i]}
		$1=="domain-set" && $3~/^(white_list|node_direct|airport_.+|block_list)$/ {print $5}
	' "$tmp/base" >"$tmp/guards" || return 1
	: >"$tmp/protected"
	while IFS= read -r file; do
		[ -f "$file" ] && cat "$file" >>"$tmp/protected" && echo >>"$tmp/protected" || return 1
	done <"$tmp/guards"
	gfw=$(awk '$1=="gfwlist-file"{print $2;exit} $1=="domain-set"&&$3=="gfwlist"{print $5;exit}' "$tmp/base")
	chn=$(awk '$1=="chnlist-file"{print $2;exit} $1=="domain-set"&&$3=="chnlist"{print $5;exit}' "$tmp/base")
	[ -f "$gfw" ] && [ -f "$chn" ] || return 1
	mkdir "$tmp/lists" || return 1
	local class_key="" reuse=miss
	if [ "${fss_joint_owner:-0}" = 1 ]; then
		class_key=$(fss_joint_key) || return 1
		if fss_joint_reuse "${fss_joint_previous:-}"; then
			reuse=hit
		else
			# A damaged previous entry is only a miss. Discard partial copies.
			rm -rf "$tmp/lists" && mkdir "$tmp/lists" || return 1
		fi
	fi
	if [ "$reuse" = miss ]; then
		fss_joint_classify || return 1
		[ -z "$class_key" ] || fss_joint_manifest "$tmp/lists" >"$tmp/manifest" || return 1
	fi
	if [ -n "$map" ]; then
		w4=$(jq -er '.v4.sets.white_list' "$map") || return 1
		w6=$(jq -r '.v6.sets.white_list // empty' "$map") || return 1
		bk4=$(jq -r '.v4.sets.black_list // empty' "$map") || return 1
		bk6=$(jq -r '.v6.sets.black_list // empty' "$map") || return 1
		ig4=$(jq -er '.v4.sets.ignlist' "$map") || return 1
		ig6=$(jq -r '.v6.sets.ignlist6 // empty' "$map") || return 1
		gf4=$(jq -er '.v4.sets.gfwlist' "$map") || return 1
		gf6=$(jq -r '.v6.sets.gfwlist // empty' "$map") || return 1
		od4=$(jq -r '.v4.sets.shunt_od_dyn // empty' "$map") || return 1
		od6=$(jq -r '.v6.sets.shunt_od_dyn6 // empty' "$map") || return 1
		rt4=$(jq -r '.v4.sets.router // empty' "$map") || return 1
		rt6=$(jq -r '.v6.sets.router // empty' "$map") || return 1
	fi
	if [ "$allow6" != 1 ]; then gf6=""; od6=""; rt6=""; bk6=""; fi
	if jq -e '.filterOnDemandAAAA or (all(.sets[];.name!="shunt_od_dyn6"))' "$od/receipt.json" >/dev/null; then od6=""; fi
	case "$gf4$gf6$od4$od6$w4$w6$bk4$bk6$ig4$ig6$rt4$rt6" in *[!a-zA-Z0-9_.-]*) return 1 ;; esac
	feature=$("$core" -h 2>&1) || return 1
	if [ "$engine" = smart ]; then
		case "$feature" in *ipset-on-hit-extra4*) ;; *) echo '需要支持交集回填的 SmartDNS。' >&2;return 1;; esac
	else
		case "$feature" in *--group-ipset-also*) ;; *) echo '需要支持交集回填的 ChinaDNS-NG。' >&2;return 1;; esac
		[ -n "$upstream" ] || return 1
	fi
	{
		printf '%s\n' "$engine" "$gf4,$gf6" "$od4,$od6" "$rt4,$rt6" "$upstream"
		awk '$1~/^(server|server-tcp|server-tls|server-https|server-quic|china-dns|trust-dns|default-tag|address|force-AAAA-SOA|domain-rules|group-upstream|no-ipv6)$/ {print}' "$tmp/base"
		md5sum "$tmp/protected" "$chn" "$od/receipt.json" | awk '{print $1}'
		[ -s "$dir/router.list" ] && md5sum "$dir/router.list" | awk '{print $1}'
		(cd "$tmp/lists" && for file in *;do [ ! -f "$file" ] || md5sum "$file";done)
	} >"$tmp/key" || return 1
	sig=$(md5sum "$tmp/key" | awk '{print $1}')
	[ "${#sig}" = 32 ] || return 1
	dest="$dir/joint-$sig"
	if [ -d "$dest" ]; then
		[ ! -L "$dest" ] || return 1
		for file in "$tmp/lists/"*; do
			[ -f "$file" ] || continue
			cmp -s "$file" "$dest/${file##*/}" || return 1
		done
	else
		mv "$tmp/lists" "$dest" || return 1
	fi
	: >"$tmp/overlay"
	for tag in regular ondemand joint; do
		[ -s "$dest/$tag.list" ] || [ -s "$dest/$tag.full" ] || continue
		if [ "$tag" = regular ]; then
			sets="$gf4${gf6:+,$gf6}"
			flags="#4:$gf4${gf6:+,#6:$gf6}"
		else
			[ -n "$od4" ] || return 1
			sets="$od4${od6:+,$od6}"
			flags="#4:$od4${od6:+,#6:$od6}"
		fi
		if [ "$engine" = china ]; then
			groups="$groups$tag,"
			{
				echo "group $tag"
				[ ! -s "$dest/$tag.list" ] || echo "group-dnl $dest/$tag.list"
				[ ! -s "$dest/$tag.full" ] || echo "group-dnl-exact $dest/$tag.full"
				echo "group-upstream $upstream"
				echo "group-ipset $sets"
				[ "$tag" != joint ] || echo 'group-ipset-also gfw'
				echo 'group-ipset-on-hit'
				case "$sets" in *,*) ;; *) echo "no-ipv6 tag:$tag";; esac
			} >>"$tmp/overlay" || return 1
		else
			{
				echo "domain-set -name shunt_$tag -file $dest/$tag.list"
				echo "domain-rules /domain-set:shunt_$tag/ -p $flags -c none -d no -n gfw"
				if [ "$tag" = joint ]; then
					echo "domain-rules /domain-set:shunt_joint/ -p #4:$gf4${gf6:+,#6:$gf6}"
				fi
				case "$sets" in *,*) ;; *) echo "address /domain-set:shunt_$tag/#6";; esac
			} >>"$tmp/overlay" || return 1
		fi
	done
	local blk_file="$dir/black.list" has_blk=0 has_od=0
	if [ "$engine" = china ]; then
		[ -s "$blk_file" ] && grep -q '^group black$' "$tmp/base" && has_blk=1
		case ",$groups" in
		*,ondemand,*) od_target="ondemand"; has_od=1 ;;
		*,joint,*) od_target="joint"; has_od=1 ;;
		*) od_target=""; has_od=0 ;;
		esac
	else
		[ -s "$blk_file" ] && grep -q '^domain-set -name black_list ' "$tmp/base" && has_blk=1
		if [ -s "$dest/ondemand.list" ] || [ -s "$dest/joint.list" ]; then
			has_od=1
			[ -s "$dest/ondemand.list" ] && od_target="ondemand" || od_target="joint"
		fi
	fi
	if [ -n "$rt4" ] && [ -s "$dir/router.list" ]; then
		rm -f "$dest/router_only.list" "$dest/router_gfw.list" "$dest/router_od.list" "$dest/router_joint.list" "$dest/router_black.list"
		awk -v engine="$engine" -v pfile="$tmp/protected" -v bfile="$blk_file" -v has_blk="$has_blk" \
			-v odfile="$dest/ondemand.list" -v jfile="$dest/joint.list" -v rfile="$dest/regular.list" \
			-v has_od="$has_od" \
			-v out_only="$dest/router_only.list" -v out_gfw="$dest/router_gfw.list" \
			-v out_od="$dest/router_od.list" -v out_joint="$dest/router_joint.list" -v out_blk="$dest/router_black.list" '
			function norm(s) {
				sub(/\r$/, "", s); sub(/#.*/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s)
				sub(/^-\./, "", s); sub(/\.+$/, "", s); return tolower(s)
			}
			function load_set(path, map,   line, d) {
				if (path == "") return
				while ((getline line < path) > 0) {
					d = norm(line)
					if (d != "") map[d] = 1
				}
				close(path)
			}
			function cov(d, map,   s, p) {
				s = d
				while (s != "") {
					if (s in map) return 1
					p = index(s, ".")
					if (p == 0) break
					s = substr(s, p + 1)
				}
				return 0
			}
			BEGIN {
				load_set(pfile, prot)
				if (has_blk == 1) load_set(bfile, blk)
				if (has_od == 1) { load_set(odfile, od); load_set(jfile, od) }
				load_set(rfile, gfw); load_set(jfile, gfw)
			}
			{
				d = norm($0)
				if (d == "" || cov(d, prot)) next
				rot[d] = 1
			}
			END {
				for (d in rot) {
					if (has_blk == 1 && cov(d, blk)) r_blk[d] = 1
					else if (has_od == 1 && cov(d, od)) {
						if (engine == "smart" && cov(d, gfw)) r_joint[d] = 1
						else r_od[d] = 1
					} else if (cov(d, gfw)) r_gfw[d] = 1
					else r_only[d] = 1
				}
				if (has_blk == 1) {
					for (x in blk) if (!cov(x, prot) && cov(x, rot)) { r_blk[x] = 1; delete r_joint[x]; delete r_od[x]; delete r_gfw[x]; delete r_only[x] }
				}
				if (has_od == 1) {
					for (x in od) if (!cov(x, prot) && !(x in r_blk) && cov(x, rot)) {
						if (engine == "smart" && cov(x, gfw)) { r_joint[x] = 1; delete r_od[x] }
						else r_od[x] = 1
						delete r_gfw[x]; delete r_only[x]
					}
				}
				for (x in gfw) if (!cov(x, prot) && !(x in r_blk) && !(x in r_od) && !(x in r_joint) && cov(x, rot)) { r_gfw[x] = 1; delete r_only[x] }
				for (d in r_only) print d > out_only
				for (d in r_gfw) print d > out_gfw
				for (d in r_od) print d > out_od
				for (d in r_joint) print d > out_joint
				for (d in r_blk) print d > out_blk
				close(out_only); close(out_gfw); close(out_od); close(out_joint); close(out_blk)
			}
		' "$dir/router.list" || return 1
	fi
	if [ "$engine" = china ]; then
		if [ -n "$rt4" ] && [ -s "$dir/router.list" ]; then
			local rsets="$rt4${rt6:+,$rt6}" rg_name="" rg_file="" rg_also=""
			for rg_spec in "router:router_only.list:" "router_gfw:router_gfw.list:gfw" "router_od:router_od.list:$od_target" "router_black:router_black.list:black"; do
				rg_name="${rg_spec%%:*}"
				rg_file="${rg_spec#*:}"; rg_also="${rg_file#*:}"; rg_file="${rg_file%%:*}"
				[ -s "$dest/$rg_file" ] || { rm -f "$dest/$rg_file"; continue; }
				r_groups="${r_groups},${rg_name}"
				{
					echo "group $rg_name"
					echo "group-dnl $dest/$rg_file"
					echo "group-upstream $upstream"
					echo "group-ipset $rsets"
					[ -z "$rg_also" ] || echo "group-ipset-also $rg_also"
					echo 'group-ipset-on-hit'
					[ -n "$rt6" ] || echo "no-ipv6 tag:$rg_name"
				} >>"$tmp/overlay" || return 1
			done
		fi
		awk -v groups="$groups" -v rgroups="$r_groups" -v target="$gf4${gf6:+,$gf6}" -v sig="$sig" '
			$1=="gfwlist-file" || $1=="add-taggfw-ip" {next}
			$1=="group" {g=$2}
			$1=="group-ipset" && g~/^(white|node|airport_.+)$/ {print;print "group-ipset-on-hit";next}
			$1=="proxy-group" {print "proxy-group " groups $2 rgroups; print "add-taggfw-ip " target; found=1;next}
			$1=="cache-db" || $1=="verdict-cache-db" {sub(/[.]joint-[0-9a-f]+$/,"",$2);print $1 " " $2 ".joint-" sig; next}
			{print}
			END{if(!found)exit 1}
		' "$tmp/base" >"$tmp/conf" || return 1
		echo "# FSS_JOINT $sig" >>"$tmp/conf" || return 1
		cat "$tmp/overlay" >>"$tmp/conf" && chinadns_group_budget "$tmp/conf" || return 1
	else
		local skip_file="$dest/skip.list"
		if [ -s "$dest/skip.list" ] && { { [ -n "$rt4" ] && [ -s "$dir/router.list" ]; } || [ "$has_blk" = 1 ]; }; then
			rm -f "$dest/skip.smart.list"
			awk -v rfile="$([ -n "$rt4" ] && [ -s "$dir/router.list" ] && echo "$dir/router.list")" \
				-v bfile="$([ "$has_blk" = 1 ] && echo "$blk_file")" '
				function norm(s) {
					sub(/\r$/, "", s); sub(/#.*/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s)
					sub(/^-\./, "", s); sub(/\.+$/, "", s); return tolower(s)
				}
				function load_set(path, map,   line, d) {
					if (path == "") return
					while ((getline line < path) > 0) {
						d = norm(line)
						if (d != "") map[d] = 1
					}
					close(path)
				}
				function cov(d, map,   s, p) {
					s = d
					while (s != "") {
						if (s in map) return 1
						p = index(s, ".")
						if (p == 0) break
						s = substr(s, p + 1)
					}
					return 0
				}
				BEGIN { load_set(rfile, rexact); load_set(bfile, blk) }
				{
					d = norm($0)
					if (d != "" && !(d in rexact) && !cov(d, blk)) print d
				}
			' "$dest/skip.list" >"$dest/skip.smart.list" || return 1
			skip_file="$dest/skip.smart.list"
		fi
		cache=$(awk '$1=="cache-file"{print $2;exit}' "$tmp/base")
		[ -n "$cache" ] || return 1
		cache=$(printf '%s\n' "$cache"|sed -E 's/(_od_[a-f0-9]{32})?\.cache$//')
		awk -v cache="${cache}_od_$sig.cache" '
			$1=="cache-file"{print "cache-file " cache; next}
			$1=="domain-set"&&($3=="gfwlist"||$3=="shunt_proxy"){print "# FSS_BASE " $0;next}
			$2~/^\/domain-set:(gfwlist|shunt_proxy)\//{print "# FSS_BASE " $0;next}
			{print}
		' "$tmp/base" >"$tmp/conf" || return 1
		{
			echo '# FSS_OD_BEGIN'
			echo "ipset-on-hit4 ${od4:-$gf4}"
			[ -z "$od6$gf6" ] || echo "ipset-on-hit6 ${od6:-$gf6}"
			if [ -z "$od4" ] && [ -n "$rt4" ]; then
				echo "ipset-on-hit-extra4 $rt4,$w4,$ig4"
			else
				echo "ipset-on-hit-extra4 $gf4,$w4,$ig4"
			fi
			if [ -n "$gf6" ]; then
				if [ -z "$od6" ] && [ -n "$rt6" ]; then
					echo "ipset-on-hit-extra6 $rt6,$w6,$ig6"
				else
					echo "ipset-on-hit-extra6 $gf6,$w6,$ig6"
				fi
			fi
			cat "$tmp/overlay" || return 1
			if [ -n "$rt4" ] && [ -s "$dir/router.list" ]; then
				local rflags="#4:$rt4${rt6:+,#6:$rt6}" rg_name="" rg_file=""
				for rg_spec in "router_only:router_only.list" "router_gfw:router_gfw.list" "router_od:router_od.list" "router_joint:router_joint.list" "router_black:router_black.list"; do
					rg_name="${rg_spec%%:*}"
					rg_file="${rg_spec#*:}"
					[ -s "$dest/$rg_file" ] || { rm -f "$dest/$rg_file"; continue; }
					echo "domain-set -name $rg_name -file $dest/$rg_file"
					echo "domain-rules /domain-set:$rg_name/ -p $rflags -c none -d no -n gfw"
					case "$rg_name" in
					router_gfw)
						echo "domain-rules /domain-set:$rg_name/ -p #4:$gf4${gf6:+,#6:$gf6}" ;;
					router_od)
						[ -z "$od4" ] || echo "domain-rules /domain-set:$rg_name/ -p #4:$od4${od6:+,#6:$od6}" ;;
					router_joint)
						[ -z "$od4" ] || echo "domain-rules /domain-set:$rg_name/ -p #4:$od4${od6:+,#6:$od6}"
						echo "domain-rules /domain-set:$rg_name/ -p #4:$gf4${gf6:+,#6:$gf6}" ;;
					router_black)
						[ -z "$bk4" ] || echo "domain-rules /domain-set:$rg_name/ -p #4:$bk4${bk6:+,#6:$bk6}" ;;
					esac
					[ -n "$rt6" ] || echo "address /domain-set:$rg_name/#6"
				done
			fi
			if [ -s "$skip_file" ]; then
				echo "domain-set -name shunt_joint_skip -file $skip_file"
				echo 'domain-rules /domain-set:shunt_joint_skip/ -p #4:-,#6:-'
				[ -n "$gf6" ] || echo 'address /domain-set:shunt_joint_skip/-6'
			fi
			echo '# FSS_OD_END'
		} >>"$tmp/conf" || return 1
	fi
	if [ -n "$class_key" ]; then
		{ echo "$class_key $sig"; cat "$tmp/manifest"; } >"$tmp/index" &&
			mv -f "$tmp/index" "$dir/joint.index" && echo "$reuse" >"$dir/joint.status" || return 1
	fi
	mv -f "$tmp/conf" "$conf"
)
