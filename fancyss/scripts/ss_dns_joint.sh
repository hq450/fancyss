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
	local file nt=""
	nt="${FSS_NODE_TOOL_BIN:-/koolshare/bin/node-tool}"
	if [ -x "$nt" ] && "$nt" dns-joint-classify --help >/dev/null 2>&1; then
		"$nt" dns-joint-classify \
			--engine "$engine" \
			--output-dir "$tmp/lists" \
			--protected "$tmp/protected" \
			--gfw "$gfw" \
			--regular-tokens "$od/regular.tokens" \
			--od-domains "$od/shunt_ondemand_domains.txt" \
			--od-full "$od/shunt_ondemand_full.txt" \
			--chn "$chn"
		return $?
	fi
	# Longest suffix wins. A protected parent excludes the whole branch.
	# A full match only contributes to that name. A domestic child cancels
	# inherited proxy sets until another explicit proxy selector is met.
	awk -v out="$tmp/lists/" -v engine="$engine" '
		function covered(d,m,  i) {
			while(d!=""){if(d in m)return 1; i=index(d,"."); if(!i)break; d=substr(d,i+1)}
			return 0
		}
		function emit(d,full,  a,b,name) {
			if(covered(d,guard))return
			a=covered(d,proxy) || (full && (d in pf))
			b=covered(d,od) || (full && (d in of))
			name=(a && b ? "joint" : a ? "regular" : "ondemand")
			if (engine=="china" && !full && split(d,p,".")>8) {print "ChinaDNS-NG 后缀超过八级，无法安全投射。" >"/dev/stderr"; exit 1}
			if(engine=="smart") print (full?"-.":"") d > (out name ".list")
			else {ext=full?".full":".list";print d > (out name ext)}
		}
		{
			d=tolower($1); sub(/\.$/,"",d); if(d==""||substr(d,1,1)=="#")next
			if(FILENAME==ARGV[1]) {guard[d]=1;next}
			if(FILENAME==ARGV[6]) {
				if(!(d in suffix) && !(d in guard)) {
					t=d; p=0; g=0
					while(t!=""){
						if(t in guard){g=1;break}
						if(t in any_p)p=1
						i=index(t,"."); if(!i)break; t=substr(t,i+1)
					}
					if(p && !g) print d > (out "skip.list")
				}
				next
			}
			full=(FILENAME==ARGV[5] || (FILENAME==ARGV[3] && d~/^full:/))
			if(FILENAME==ARGV[3])sub(/^(domain|full):/,"",d)
			if(d!~/^[a-z0-9_-]+(\.[a-z0-9_-]+)*$/ || length(d)>253)exit 1
			if(full){exact[d]=1;if(FILENAME==ARGV[5])of[d]=1;else pf[d]=1}
			else{suffix[d]=1;any_p[d]=1;if(FILENAME==ARGV[4])od[d]=1;else proxy[d]=1}
		}
		END {for (d in suffix)emit(d,0);for (d in exact)emit(d,1)}
	' "$tmp/protected" "$gfw" "$od/regular.tokens" "$od/shunt_ondemand_domains.txt" "$od/shunt_ondemand_full.txt" "$chn" || return 1
	# Stable iteration across awk implementations and input ordering.
	for file in "$tmp/lists/"*; do
		[ -f "$file" ] || continue
		LC_ALL=C sort -u "$file" >"$tmp/sorted" && mv "$tmp/sorted" "$file" || return 1
	done
)

fss_dns_joint() (
	local engine="$1" conf="$2" od="$3" map="$4" core="$5" allow6="$6" upstream="$7"
	local dir="${od%/*}" tmp sig dest file tag groups="" gf4=gfwlist gf6=gfwlist6
	local w4=white_list w6=white_list6 ig4=ignlist ig6=ignlist6
	local od4=shunt_od_dyn od6=shunt_od_dyn6 gfw="" chn="" sets="" flags="" cache="" feature=""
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
		ig4=$(jq -er '.v4.sets.ignlist' "$map") || return 1
		ig6=$(jq -r '.v6.sets.ignlist6 // empty' "$map") || return 1
		gf4=$(jq -er '.v4.sets.gfwlist' "$map") || return 1
		gf6=$(jq -r '.v6.sets.gfwlist // empty' "$map") || return 1
		od4=$(jq -r '.v4.sets.shunt_od_dyn // empty' "$map") || return 1
		od6=$(jq -r '.v6.sets.shunt_od_dyn6 // empty' "$map") || return 1
	fi
	if [ "$allow6" != 1 ]; then gf6=""; od6=""; fi
	if jq -e '.filterOnDemandAAAA or (all(.sets[];.name!="shunt_od_dyn6"))' "$od/receipt.json" >/dev/null; then od6=""; fi
	case "$gf4$gf6$od4$od6$w4$w6$ig4$ig6" in *[!a-zA-Z0-9_.-]*) return 1 ;; esac
	feature=$("$core" -h 2>&1) || return 1
	if [ "$engine" = smart ]; then
		case "$feature" in *ipset-on-hit-extra4*) ;; *) echo '需要支持交集回填的 SmartDNS。' >&2;return 1;; esac
	else
		case "$feature" in *--group-ipset-also*) ;; *) echo '需要支持交集回填的 ChinaDNS-NG。' >&2;return 1;; esac
		[ -n "$upstream" ] || return 1
	fi
	{
		printf '%s\n' "$engine" "$gf4,$gf6" "$od4,$od6" "$upstream"
		awk '$1~/^(server|server-tcp|server-tls|server-https|server-quic|china-dns|trust-dns|default-tag|address|force-AAAA-SOA|domain-rules|group-upstream|no-ipv6)$/ {print}' "$tmp/base"
		md5sum "$tmp/protected" "$chn" "$od/receipt.json" | awk '{print $1}'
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
	if [ "$engine" = china ]; then
		awk -v groups="$groups" -v target="$gf4${gf6:+,$gf6}" -v sig="$sig" '
			$1=="gfwlist-file" || $1=="add-taggfw-ip" {next}
			$1=="group" {g=$2}
			$1=="group-ipset" && g~/^(white|node|airport_.+)$/ {print;print "group-ipset-on-hit";next}
			$1=="proxy-group" {print "proxy-group " groups $2; print "add-taggfw-ip " target; found=1;next}
			$1=="cache-db" || $1=="verdict-cache-db" {sub(/[.]joint-[0-9a-f]+$/,"",$2);print $1 " " $2 ".joint-" sig; next}
			{print}
			END{if(!found)exit 1}
		' "$tmp/base" >"$tmp/conf" || return 1
		echo "# FSS_JOINT $sig" >>"$tmp/conf" || return 1
		cat "$tmp/overlay" >>"$tmp/conf" && chinadns_group_budget "$tmp/conf" || return 1
	else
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
			echo "ipset-on-hit-extra4 $gf4,$w4,$ig4"
			[ -z "$gf6" ] || echo "ipset-on-hit-extra6 $gf6,$w6,$ig6"
			cat "$tmp/overlay" || return 1
			if [ -s "$dest/skip.list" ]; then
				echo "domain-set -name shunt_joint_skip -file $dest/skip.list"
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
