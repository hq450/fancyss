#!/bin/sh
# B22. Library only. The caller holds the same hot-reload lock as hot_change.
# Inputs are a trusted compiled Xray candidate and paired TestRoute witnesses,
# never executable text, a DBus draft, or a list reconstructed from ListRule.

hot_check_witnesses() {
	local inbound network port domain ip protocol target result allowed got
	[ -s "$1" ] || return 1
	while IFS='|' read -r inbound network port domain ip protocol target; do
		set -- routing-test-route --server "$XRAY_API_SERVER" --inbound-tag "$inbound" --network "$network" --port "$port"
		[ -z "$domain" ] || set -- "$@" --domain "$domain"
		[ -z "$ip" ] || set -- "$@" --ip "$ip"
		[ -z "$protocol" ] || set -- "$@" --protocol "$protocol"
		result=$(run "$XAPI_TOOL_BIN" "$@") || return 1
		case "$target" in
		@*:*)
			allowed="${target#*:}"
			got=$(printf '%s' "$result" | jq -er '.outbound_tag | strings | select(length>0)' 2>/dev/null) || {
				hot_log "试路由均衡组结果异常，入口 $inbound，$network/$port。"
				return 1
			}
			case ",$allowed," in
			*",$got,"*) ;;
			*)
				hot_log "试路由均衡组出口 $got 不在预期成员集合内，入口 $inbound，$network/$port。"
				return 1 ;;
			esac ;;
		*)
			[ "$result" = "{\"outbound_tag\":\"$target\"}" ] || {
				hot_log "试路由与预期不符，入口 $inbound，$network/$port。"
				return 1
			} ;;
		esac
	done <"$1"
}

hot_managed_witnesses() {
	local plan="$1"
	# The two columns must be predictions for the SAME packets. Require
	# observable evidence of each changed rule, including disappearing hits.
	jq -er --slurpfile old "$HOT_WORK/old.json" --slurpfile next "$HOT_WORK/next.json" '
		def token: type=="string" and test("^[a-zA-Z0-9_.:-]+$");
		def valid: type=="object" and
			((keys - ["inbound","network","port","domain","ip","protocol","before","after"])|length==0)
			and (.inbound|token) and (.network|IN("udp","tcp"))
			and (.port|type=="number" and floor==. and .>0 and .<=65535)
			and ([.domain,.ip,.protocol]|all(.[];.==null or token))
			and (.before|token) and (.after|token);
		def managed: (.ruleTag // "")|startswith("fss_m_");
		def covers($r;$k):
			. as $q | .[$k]==$r.outboundTag and ($r.inboundTag|index($q.inbound)!=null)
			and (($r.network // "tcp,udp") | if type=="array" then . else split(",") end | index($q.network)!=null)
			and ($r.protocol==null or ($q.protocol!=null and any($r.protocol[]; . as $p|$q.protocol|startswith($p))))
			and ($r.domain==null or $q.domain!=null)
			and ($r.ip==null or $q.ip!=null)
			and ($r.port==null or any(($r.port|tostring|split(","))[];
				(split("-") | map(tonumber)) as $p | $p[0]<=$q.port and $q.port<=$p[-1]));
		def covered($a;$b;$key):
			. as $qs | all($a[]|select(managed); . as $r |
				any($qs[];covers($r;$key) and (($b|index($r))!=null or .before!=.after)));
		$old[0].routing.rules as $a | $next[0].routing.rules as $b |
		select(type=="array" and length>0 and length<=1024 and all(.[];valid)) |
		select(covered($a;$b;"before") and covered($b;$a;"after")) |
		select($a==$b or any(.[];.before!=.after)) |
		.[] | [.inbound,.network,.port,(.domain//""),(.ip//""),(.protocol//""),.before,.after] | join("|")
	' "$plan" >"$HOT_WORK/checks" || return 2
	cut -d'|' -f1-7 "$HOT_WORK/checks" >"$HOT_WORK/pre" &&
		cut -d'|' -f1-6,8 "$HOT_WORK/checks" >"$HOT_WORK/post"
}

# AddRule is a complete replacement. Stage ONLY a local, source-port-limited
# SOCKS probe in front of the old rules. No user ingress changes until curl
# has completed a real request on this handler. Each probe replaces the last.
hot_probe_port() {
	# Avoid both listeners and recently closed sockets, particularly on
	# consecutive retries after a lost response. A bind race fails closed.
	awk -v pid="$$" -v n="$1" '
		FILENAME==ARGV[1] {start=int(($1*100+pid+n*521)%26000);next}
		{split($2,addr,":"); used[toupper(addr[2])]=1}
		END {for(i=0;i<256;i++){
			p=33000+((start+i)%26000)
			if (!(sprintf("%04X",p) in used)) {print p; exit}
		}exit 1}' /proc/uptime /proc/net/tcp /proc/net/tcp6
}

hot_probe_tag() {
	local tag="$1" restore_checks="${2:-}" n="${3:-1}" socks="${4:-}" port status url="${ss_basic_furl:-}" answer
	case "$tag" in proxy[0-9]*) ;; *) return 1 ;; esac
	[ -n "$url" ] || url=$(get_fancyss_default_furl) || return 1
	case "$url" in http://*|https://*) ;; *) return 1 ;; esac
	if [ -z "$socks" ]; then
		socks=$(jq -er '[.inbounds[]|select(.tag=="socks-in" and .protocol=="socks")|.port] |
			select(length==1)|.[0]|numbers|select(.>0 and .<=65535)' "$HOT_WORK/old.json") || return 1
	fi
	port=$(hot_probe_port "$n") || return 1
	jq -e --arg tag "$tag" --argjson p "$port" '
		.routing.rules = ([{type:"field",ruleTag:"fss_m__stage_probe",inboundTag:["socks-in"],
		sourceIP:["127.0.0.1/32"],sourcePort:$p,network:"tcp",outboundTag:$tag}] + .routing.rules)
	' "$HOT_WORK/old.json" >"$HOT_WORK/probe.json" || return 1
	touch "$HOT_WORK/routing" && hot_replace_rules "$HOT_WORK/probe.json" "$restore_checks" || return 1
	answer=$(run "$XAPI_TOOL_BIN" routing-test-route --server "$XRAY_API_SERVER" \
		--inbound-tag socks-in --source-ip 127.0.0.1 --source-port "$port" --port 80 --network tcp) || return 1
	[ "$answer" = "{\"outbound_tag\":\"$tag\"}" ] || return 1
	status=$(run "${HOT_CURL_BIN:-curl}" --noproxy '' --socks5-hostname "127.0.0.1:$socks" --local-port "$port" \
		--connect-timeout 4 --max-time 7 -s -o /dev/null -w '%{http_code}:%{local_port}' "$url") || {
		hot_log "出站 $tag 连接检查失败，curl 返回 $?。"
		return 1
	}
	case "$status" in 2[0-9][0-9]:"$port"|3[0-9][0-9]:"$port") ;; *) return 1 ;; esac
	hot_log "出站 $tag 已通过连接检查。"
}

hot_probe_added() {
	local tag n=0 mode="${2:-}" socks="" skip_tags=""
	[ -s "$HOT_WORK/added" ] || return 0
	socks=$(jq -er '[.inbounds[]|select(.tag=="socks-in" and .protocol=="socks")|.port] |
		select(length==1)|.[0]|numbers|select(.>0 and .<=65535)' "$HOT_WORK/old.json") || return 1
	if [ "$mode" = bridge ]; then
		skip_tags=$(jq -r --rawfile added "$HOT_WORK/added" '
			. as $root |
			($added|split("\n")|map(select(length>0))) as $a |
			($a | map(. as $t | select(
				all($root.routing.rules[]; .outboundTag != $t) and
				all($root.routing.balancers[]?; (.fallbackTag != $t) and all(.selector[]?; . != $t and . != ("=" + $t))) and
				any($root.outbounds[]; (.tag as $ct | ($a|index($ct)!=null)) and
					(.streamSettings.sockopt.dialerProxy == $t or .proxySettings.tag == $t))
			))) | join(" ")
		' "$HOT_WORK/next.json" 2>/dev/null || true)
	fi
	while IFS= read -r tag; do
		case "$tag" in proxy[0-9]*) ;; *) return 1 ;; esac
		case " $skip_tags " in
		*" $tag "*)
			hot_log "跳过仅作中继的出站 $tag 直连探测（将通过链式落地端到端验证）。"
			continue ;;
		esac
		n=$((n+1))
		hot_probe_tag "$tag" "${1:-}" "$n" "$socks" || return 1
	done <"$HOT_WORK/added"
}

hot_replace_outbounds() {
	local restore_checks="${1:-}" tag main_tag=""
	[ -s "$HOT_WORK/replacements" ] || return 0
	awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/replace.tags" >"$HOT_WORK/replace.rev" || return 1
	while IFS= read -r tag; do
		[ -n "$tag" ] || continue
		hot_managed_core || return 1
		run "$XAPI_TOOL_BIN" handler-remove-outbound --server "$XRAY_API_SERVER" --tag "$tag" >"$HOT_WORK/rep.rm.log" 2>&1 || return 1
		echo "$tag" >>"$HOT_WORK/replaced.removed" || return 1
	done <"$HOT_WORK/replace.rev"
	hot_managed_core || return 1
	jq -es '{outbounds:.}' "$HOT_WORK/replacements" >"$HOT_WORK/rep.add.json" || return 1
	cat "$HOT_WORK/replace.tags" >>"$HOT_WORK/replaced.added" || return 1
	run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api ado \
		--server="$XRAY_API_SERVER" "$HOT_WORK/rep.add.json" >"$HOT_WORK/rep.add.log" 2>&1 || return 1
	hot_log "已批量热更新出站（$(wc -l <"$HOT_WORK/replace.tags" | tr -d ' ') 个）。"
	main_tag=$(jq -r '[.routing.rules[] | select((.ruleTag//"") | IN("fss_socks_in","fss_current_main")) | .outboundTag][0] // empty' "$HOT_WORK/next.json" 2>/dev/null || true)
	if [ -n "$main_tag" ] && grep -Fxq "$main_tag" "$HOT_WORK/replace.tags" 2>/dev/null; then
		hot_probe_tag "$main_tag" "$restore_checks" 99 || return 1
	fi
}

hot_managed_core() {
	local core
	core=$(hot_core_id) && [ -n "$core" ] && [ "$core" = "$managed_core" ]
}

hot_managed_prepare() {
	local candidate="$1" witnesses="$2"
	cp "$XRAY_CONFIG" "$HOT_WORK/old.json" || return 1
	hot_render_rules "$candidate" || return 2
	hot_list_outbounds "$HOT_WORK/before.tags" || return 1
	# No changes to listeners, global policy or an existing handler under
	# a reused tag. Resolve both chain encodings in dependency-first order.
	jq -e --slurpfile old "$HOT_WORK/old.json" --rawfile live "$HOT_WORK/before.tags" --arg mode "${3:-}" '
		def indexUnique: select((map(.tag)|unique|length)==length) | INDEX(.tag);
		def fixed: if $mode=="host" then del(.routing.rules,.routing.balancers,.outbounds) else del(.routing.rules,.outbounds) end;
		def edges: [.proxySettings.tag,.streamSettings.sockopt.dialerProxy] | map(select(.!=null and .!=""));
		$old[0] as $base | . as $want |
		def main_rule_match($r):
			$mode=="host" and
			(($r.ruleTag // "") | IN("fss_socks_in","fss_current_main")) and
			((($r.outboundTag // "") | test("^proxy[1-9][0-9]*$")) or (($r.balancerTag // "") | test("^bal_[a-zA-Z0-9_-]+$"))) and
			any($base.routing.rules[]; .ruleTag==$r.ruleTag and del(.outboundTag,.balancerTag)==($r|del(.outboundTag,.balancerTag)));
		select(fixed==($base|fixed)) |
		select(all(.routing.rules[]; . as $r |
			((.ruleTag//"")|startswith("fss_m_")) or (($base.routing.rules|index($r))!=null) or main_rule_match($r))) |
		($base.outbounds|indexUnique) as $prev |
		(.outbounds|indexUnique) as $new |
		($live|split("\n")|map(select(length>0))) as $tags |
		select((($prev|keys) - $tags | length)==0 and ($tags|unique|length)==($tags|length)
			and (($tags-($prev|keys)-[($base.api.tag//"api")])|length)==0) |
		select(all($new|keys[];. as $t | if $prev[$t] then
				($prev[$t]==$new[$t]) or ($mode=="host" and ($t|test("^proxy[1-9][0-9]*$")) and ($new[$t]|has("proxySettings")|not))
			else ($t|test("^proxy[1-9][0-9]*$")) and ($tags|index($t)==null)
				and ($new[$t]|has("proxySettings")|not) end)) |
		($prev+$new) as $all |
		def visit($t):
			if .done[$t] then .
			elif .stack[$t] or $all[$t]==null then error("missing or cyclic outbound")
			else .stack[$t]=true | reduce ($all[$t]|edges[]) as $d (.;visit($d)) |
				.done[$t]=true | .stack[$t]=false | .order+=[$t] end;
		(reduce ($want.outbounds[].tag) as $t ({order:[],stack:{},done:{}};visit($t))) as $sorted |
		(reduce ($sorted.order[]) as $t ({};
			. as $acc |
			if ($prev[$t]!=null and $new[$t]!=null) and
				(($prev[$t]!=$new[$t]) or any($new[$t]|edges[]; . as $d | $acc[$d]==true))
			then .[$t]=true else . end)) as $rep |
		{missing:[$sorted.order[] | select($prev[.]==null) | $all[.]],
		 replaced:[$sorted.order[] | select($rep[.]==true) | $new[.]]}
	' "$candidate" >"$HOT_WORK/graph" || return 2
	jq -c '.missing[]' "$HOT_WORK/graph" >"$HOT_WORK/additions" &&
		jq -r '.missing[].tag|ltrimstr("proxy")' "$HOT_WORK/graph" >"$HOT_WORK/missing" &&
		jq -c '.replaced[]' "$HOT_WORK/graph" >"$HOT_WORK/replacements" &&
		jq -r '.replaced[].tag' "$HOT_WORK/graph" >"$HOT_WORK/replace.tags" || return 1
	if jq -e 'length > 0' "$HOT_WORK/rules.json" >/dev/null; then
		hot_write_candidate_config "" || return 2
		if [ "${3:-}" = host ]; then
			jq -e --slurpfile want "$candidate" --slurpfile rep "$HOT_WORK/replacements" '
				($want[0].routing.rules | map(select((.ruleTag//"") | IN("fss_socks_in","fss_current_main"))) | INDEX(.ruleTag)) as $m |
				($rep | INDEX(.tag)) as $r |
				.routing.rules |= map(if $m[.ruleTag // ""] then $m[.ruleTag] else . end) |
				(if ($want[0].routing | has("balancers")) then .routing.balancers = $want[0].routing.balancers else del(.routing.balancers) end) |
				.outbounds |= map(if $r[.tag] then $r[.tag] else . end)
			' "$HOT_WORK/next.json" >"$HOT_WORK/next.main.json" && mv "$HOT_WORK/next.main.json" "$HOT_WORK/next.json" || return 2
		fi
	elif [ "${3:-}" = host ]; then
		jq -e --slurpfile want "$candidate" --slurpfile add "$HOT_WORK/additions" --slurpfile rep "$HOT_WORK/replacements" '
			($want[0].routing.rules | map(select((.ruleTag//"") | IN("fss_socks_in","fss_current_main"))) | INDEX(.ruleTag)) as $m |
			($rep | INDEX(.tag)) as $r |
			select(($m|length)>0 or (($want[0].routing.balancers // null) != (.routing.balancers // null))) |
			.routing.rules |= map(if $m[.ruleTag // ""] then $m[.ruleTag] else . end) |
			(if ($want[0].routing | has("balancers")) then .routing.balancers = $want[0].routing.balancers else del(.routing.balancers) end) |
			.outbounds |= (map(if $r[.tag] then $r[.tag] else . end) + $add) |
			select(([.outbounds[].tag]|unique|length)==(.outbounds|length))
		' "$XRAY_CONFIG" >"$HOT_WORK/next.json" || return 2
	else
		return 2
	fi
	hot_managed_plan_retirement "$candidate" "${3:-}" || return 2
	if [ "${3:-}" = host ]; then
		# The host derives its probes from the two compiled rule sets.
		host_route_checks "$HOT_WORK/old.json" >"$HOT_WORK/pre" &&
			host_route_checks "$HOT_WORK/final.json" >"$HOT_WORK/post" || return 2
	else
		hot_managed_witnesses "$witnesses" || return 2
	fi
	# Force B21 validation for both forward and restore paths BEFORE any RPC
	# mutates the running instance. Unsupported typed rules require cold apply.
	local file
	for file in old next; do
		run "$XAPI_TOOL_BIN" routing-replace-rules --config "$HOT_WORK/$file.json" --dump-hex >/dev/null 2>&1 || return 2
	done
	hot_managed_core && hot_check_live_rules "$HOT_WORK/old.json" "$HOT_WORK/pre" || return 2
}

# Own only additions recorded for this exact core. Never retire cold, external
# or default handlers. Start at all retained roots, including foreign rules.
hot_managed_plan_retirement() {
	local owned="$HOT_STATE_DIR/managed.tags" mode="${2:-}"
	[ -f "$owned" ] || owned=/dev/null
	jq -e --arg core "$managed_core" --arg mode "$mode" --rawfile owned "$owned" --slurpfile want "$1" --slurpfile graph "$HOT_WORK/graph" '
		($owned|split("\n")) as $prior |
		(if $prior[0]==$core then $prior[1:]|map(select(length>0)) else [] end) as $known |
		.outbounds as $out | ($out|INDEX(.tag)) as $all |
		(if $mode=="host" then
			[$out[].tag | select(test("^proxy[1-9][0-9]*$"))]
		 else
			($known + [$graph[0].missing[].tag] | unique)
		 end) as $ours |
		def visit($t):
			if .seen[$t] then .
			elif .stack[$t] or $all[$t]==null then error("missing or cyclic dependency")
			else .stack[$t]=true |
				reduce ($all[$t] | (.proxySettings.tag,.streamSettings.sockopt.dialerProxy)|strings|select(length>0)) as $d
					(.;visit($d)) | .stack[$t]=false | .seen[$t]=true | .order+=[$t] end;
		(.api.tag // "api") as $api_tag |
		(([.routing.rules[].outboundTag | select(.!=null)] +
		  [.routing.balancers[]? | (.fallbackTag // empty), (.selector[]? | ltrimstr("="))] +
		  [.burstObservatory.subjectSelector[]? | ltrimstr("=")]) |
		 map(select(type=="string" and length>0)) | unique - [$api_tag]) as $targets |
		(([$out[].tag] - $ours) + (if $mode=="host" then [] else [$out[0].tag] end) + $targets + [$want[0].outbounds[].tag]) as $roots |
		(reduce $roots[] as $t ({stack:{},seen:{},order:[]};visit($t))) as $live |
		(reduce $out[].tag as $t ($live;visit($t))) as $sorted |
		select(all($graph[0].missing[];.tag as $t|($targets|index($t))!=null or
			any($out[]; .proxySettings.tag==$t or .streamSettings.sockopt.dialerProxy==$t))) |
		{keep:$live.order, retire:($sorted.order-$live.order|reverse), owned:[$ours[]|select(. as $t|$live.seen[$t])]}
	' "$HOT_WORK/next.json" >"$HOT_WORK/lifecycle" || return 1
	jq -r '.keep[]|select(test("^proxy[0-9]+$"))|ltrimstr("proxy")' "$HOT_WORK/lifecycle" >"$HOT_WORK/wanted.ids" &&
		jq -r '.retire[]' "$HOT_WORK/lifecycle" >"$HOT_WORK/retire" &&
		jq -r --arg core "$managed_core" '$core,.owned[]' "$HOT_WORK/lifecycle" >"$HOT_WORK/next.owned" &&
		jq -e --slurpfile life "$HOT_WORK/lifecycle" '.outbounds |= map(select(.tag as $t| $life[0].keep|index($t)!=null))' \
			"$HOT_WORK/next.json" >"$HOT_WORK/final.json"
}

# Retain only exemptions actually inserted by this core. Never subtract a
# pre-existing member, or one still needed through a chain or foreign rule.
hot_managed_exemptions() {
	local setname addr
	{
		if [ -s "$HOT_WORK/old.ign" ] && [ "$(head -1 "$HOT_WORK/old.ign")" = "$managed_core" ]; then
			sed '1d' "$HOT_WORK/old.ign"
		fi
		if [ -f "$HOT_WORK/added.ignlist" ]; then cat "$HOT_WORK/added.ignlist"; fi
	} >"$HOT_WORK/check.ign" || return 1
	echo "$managed_core" >"$HOT_WORK/next.ign" || return 1
	while read -r setname addr; do
		case "$setname" in "${HOT_IGN4:-ignlist}"|"${HOT_IGN6:-ignlist6}") ;; *) return 1 ;; esac
		if grep -Fxq "$setname $addr" "$HOT_WORK/wanted.ignlist"; then
			grep -Fxq "$setname $addr" "$HOT_WORK/next.ign" ||
				echo "$setname $addr" >>"$HOT_WORK/next.ign" || return 1
		elif ipset test "$setname" "$addr" >/dev/null 2>&1; then
			echo "$setname $addr" >>"$HOT_WORK/released.ign" || return 1
			ipset del "$setname" "$addr" >/dev/null 2>&1 || return 1
		fi
	done <"$HOT_WORK/check.ign"
	hot_copy "$HOT_WORK/next.ign" "$HOT_STATE_DIR/managed.ign"
}

hot_managed_handlers() {
	hot_list_outbounds "$HOT_WORK/verified.tags" &&
		jq -e --rawfile live "$HOT_WORK/verified.tags" '
			(.api.tag // "api") as $api |
			($live|split("\n")|map(select(length>0 and .!=$api))|sort) == ([.outbounds[].tag]|sort)
		' "$1" >/dev/null
}

hot_managed_restore() {
	local tag setname addr
	hot_managed_core || return 1
	if [ -s "$HOT_WORK/released.ign" ]; then
		while read -r setname addr; do
			ipset -! add "$setname" "$addr" >/dev/null 2>&1 || return 1
		done <"$HOT_WORK/released.ign"
	fi
	# A failed replace may have removed old handlers or inserted new ones.
	if [ -s "$HOT_WORK/replaced.added" ]; then
		hot_list_outbounds "$HOT_WORK/rep.live" || return 1
		awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/replaced.added" >"$HOT_WORK/rep.undo.rm" || return 1
		while IFS= read -r tag; do
			[ -n "$tag" ] || continue
			grep -Fxq "$tag" "$HOT_WORK/rep.live" || continue
			run "$XAPI_TOOL_BIN" handler-remove-outbound --server "$XRAY_API_SERVER" --tag "$tag" >/dev/null 2>&1 || return 1
		done <"$HOT_WORK/rep.undo.rm"
	fi
	if [ -s "$HOT_WORK/replaced.removed" ]; then
		hot_list_outbounds "$HOT_WORK/remain" || return 1
		awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/replaced.removed" >"$HOT_WORK/rep.recreate" || return 1
		if jq -e --rawfile want "$HOT_WORK/rep.recreate" --rawfile have "$HOT_WORK/remain" '
			($have|split("\n")|map(select(length>0))) as $h |
			($want|split("\n")|map(select(length>0) | select(. as $t | ($h|index($t))==null))) as $need |
			(.outbounds|INDEX(.tag)) as $m |
			{outbounds: [$need[] | ($m[.] // error("missing_old_outbound"))]}
		' "$HOT_WORK/old.json" >"$HOT_WORK/restore.json"; then
			if jq -e '(.outbounds|length)>0' "$HOT_WORK/restore.json" >/dev/null; then
				run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api ado \
					--server="$XRAY_API_SERVER" "$HOT_WORK/restore.json" >"$HOT_WORK/restore.log" 2>&1 || return 1
			fi
		else
			return 1
		fi
	fi
	# A failed remove may have reached the API. Recreate only recorded old
	# handlers, in dependency order, before restoring any of their rules.
	if [ -s "$HOT_WORK/removing" ]; then
		hot_list_outbounds "$HOT_WORK/remain" || return 1
		awk '{x[NR]=$0}END{for(i=NR;i>0;i--)print x[i]}' "$HOT_WORK/removing" >"$HOT_WORK/recreate" || return 1
		if jq -e --rawfile want "$HOT_WORK/recreate" --rawfile have "$HOT_WORK/remain" '
			($have|split("\n")|map(select(length>0))) as $h |
			($want|split("\n")|map(select(length>0) | select(. as $t | ($h|index($t))==null))) as $need |
			(.outbounds|INDEX(.tag)) as $m |
			{outbounds: [$need[] | ($m[.] // error("missing_old_outbound"))]}
		' "$HOT_WORK/old.json" >"$HOT_WORK/restore.json"; then
			if jq -e '(.outbounds|length)>0' "$HOT_WORK/restore.json" >/dev/null; then
				run env "xray.location.asset=$(fss_shunt_xray_asset_dir)" "$XRAY_BIN" api ado \
					--server="$XRAY_API_SERVER" "$HOT_WORK/restore.json" >"$HOT_WORK/restore.log" 2>&1 || return 1
			fi
		else
			return 1
		fi
	fi
	if [ -f "$HOT_WORK/routing" ]; then
		hot_replace_rules "$HOT_WORK/old.json" "$HOT_WORK/pre" || return 1
	fi
	hot_remove_added && hot_managed_handlers "$HOT_WORK/old.json" && hot_rollback_ignlist_ips || return 1
	hot_copy "$HOT_WORK/old.ign" "$HOT_STATE_DIR/managed.ign" || return 1
	hot_copy "$HOT_WORK/old.json" "$XRAY_CONFIG" && hot_copy "$HOT_WORK/old.owned" "$HOT_STATE_DIR/managed.tags"
}

hot_managed_switch() {
	local tag
	# The bridge-only host has no OUTPUT hook. Adding endpoint addresses
	# to its bypass set would also exempt client traffic to those addresses.
	[ "${1:-}" = bridge ] || hot_ensure_ignlist_ips || return 1
	hot_managed_core && hot_add_outbounds managed || return 1
	hot_probe_added "$HOT_WORK/pre" "${1:-}" || return 1
	hot_managed_core && hot_replace_outbounds "$HOT_WORK/pre" || return 1
	hot_managed_core && touch "$HOT_WORK/routing" &&
		hot_replace_rules "$HOT_WORK/next.json" "$HOT_WORK/post" || return 1
	while IFS= read -r tag; do
		hot_managed_core && echo "$tag" >>"$HOT_WORK/removing" && hot_remove_outbound_confirmed "$tag" "$HOT_WORK/final.json" || return 1
	done <"$HOT_WORK/retire"
	hot_managed_core && hot_check_live_rules "$HOT_WORK/final.json" "$HOT_WORK/post" &&
		hot_managed_handlers "$HOT_WORK/final.json" &&
		{ [ "${1:-}" = bridge ] || hot_managed_exemptions; } &&
		hot_copy "$HOT_WORK/final.json" "$XRAY_CONFIG" &&
		hot_copy "$HOT_WORK/next.owned" "$HOT_STATE_DIR/managed.tags"
}

# Contract for the B23 dispatcher. The B12 caller owns sidecar leases until
# this returns. No sidecar is killed here. 2 = preflight needs cold apply,
# 1 = failed and rolled back, 3 = recovery incomplete, retain the journal.
hot_managed_apply() (
	local managed_core rc=0
	local HOT_WORK="$HOT_STATE_DIR/managed.pending"
	umask 077
	managed_core=$(hot_core_id) && [ -n "$managed_core" ] || return 2
	mkdir "$HOT_WORK" || return 3
	if [ -f "$HOT_STATE_DIR/managed.ign" ]; then cp "$HOT_STATE_DIR/managed.ign" "$HOT_WORK/old.ign" || return 3; fi
	if [ -e "$HOT_STATE_DIR/managed.tags" ]; then
		cp "$HOT_STATE_DIR/managed.tags" "$HOT_WORK/old.owned" || return 3
	fi
	hot_managed_prepare "$1" "$2" || rc=$?
	if [ "$rc" = 0 ]; then
		if [ ! -s "$HOT_WORK/retire" ] && [ ! -s "$HOT_WORK/missing" ] && [ ! -s "$HOT_WORK/replace.tags" ] &&
			jq -e --slurpfile old "$HOT_WORK/old.json" '.==$old[0]' "$HOT_WORK/final.json" >/dev/null; then
			hot_log "受管规则与已验证的运行配置一致。"
		else
			hot_managed_switch || {
				hot_managed_restore || return 3
				rc=1
			}
		fi
	else
		rc=2
	fi
	rm -rf "$HOT_WORK" || return 3
	return "$rc"
)
