#!/bin/sh
# B27. Only a firmware RPC may turn received bytes into a job. All handles,
# paths and lifetimes are owned by the host. No form or DBus writer here.
profile_root=/var/run/fancyss-profile
profile_tool=/koolshare/bin/node-tool
profile_worker=/koolshare/scripts/ss_shunt_bridge.sh

profile_clock() {
	read -r profile_now rest </proc/uptime || return 1
	profile_now=${profile_now%%.*}
}
profile_live() {
	local issued
	read -r issued <"$1" && profile_clock && fss_admin_uint "$issued" &&
		[ "$profile_now" -ge "$issued" ] && [ "$((profile_now-issued))" -lt "$2" ]
}
profile_reserve() (
	local item count=0
	exec 6<"$profile_root" && flock -x 6 || exit 1
	set +f
	# Ten minutes for private transfers, one hour for small receipts.
	for item in "$profile_root"/r-*; do
		[ -d "$item" ] && [ ! -L "$item" ] && [ -s "$item/time" ] || continue
		if ! profile_live "$item/time" 3600; then rm -rf "$item" || exit 1; fi
	done
	for item in "$profile_root"/t-* "$profile_root"/h-* "$profile_root"/job-*; do
		[ -d "$item" ] || continue
		[ ! -L "$item" ] || exit 1
		case "$item" in
		"$profile_root"/t-*)
			# SIGKILL cannot run an EXIT trap. A PID alone cannot prove
			# that its original socket worker is still alive.
			if read -r sock_pid sock_ticks <"$item/worker" &&
				fss_admin_uint "$sock_pid" &&
				[ "$(awk '$3!="Z"{print $22}' "/proc/$sock_pid/stat" 2>/dev/null)" != "$sock_ticks" ]; then
				rm -rf "$item" || exit 1
				continue
			fi ;;
		"$profile_root"/h-*)
			if [ -s "$item/born" ] && ! profile_live "$item/born" 120; then
				rm -rf "$item" || exit 1
				continue
			fi ;;
		esac
		if [ -s "$item/born" ] && ! profile_live "$item/born" 600; then
			rm -rf "$item" || exit 1
		else
			count=$((count+1))
		fi
	done
	[ "$count" -lt 4 ] && mkdir "$1" && profile_clock && echo "$profile_now" >"$1/born" &&
		awk '{print $1,$22}' "/proc/$$/stat" >"$1/worker"
)
profile_challenge() {
	local phase="$1" reply
	profile_clock && echo "$profile_now" >"$challenge_dir/time" &&
		printf '%s\n' "$phase $profile_method $profile_id $profile_digest" >"$challenge_dir/expected" || return 1
	printf 'PROFILE-AUTH %s %s\n' "$phase" "$nonce"
	IFS= read -r -t 20 reply && [ "$reply" = "confirm $phase $nonce" ]
}

fss_profile_grant() (
	[ "$#" = 6 ] || exit 1
	local nonce="$1" stage="$2" method="$3" req="$4" digest="$5" client="$6"
	local job owner session action prior addr="" client_hash=""
	fss_admin_token "$nonce" && fss_admin_token "$client" &&
		fss_profile_method "$method" && fss_profile_id "$req" && fss_profile_hash "$digest" || exit 1
	fss_admin_private_root "$profile_root" && cd "$profile_root/t-$nonce" || exit 1
	exec 5<. && flock -x 5 || exit 1
	[ . -ef "$profile_root/t-$nonce" ] && profile_live time 20 && profile_live born 120 &&
		read -r action <expected && [ "$action" = "$stage $method $req $digest" ] &&
		read -r session <session && fss_profile_hash "$session" || exit 1
	if [ -f addr ]; then read -r addr <addr 2>/dev/null || addr=""; fi
	owner=$(printf '%s' "$session/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$owner" || exit 1
	client_hash=$(printf '%s' "client/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$client_hash" || exit 1
	case "$stage" in
	open)
		( set -C; echo "$owner" >owner ) || exit 1
		echo "$client_hash" >client_hash || exit 1
		[ -z "$addr" ] || fss_ws_session_issue "$session" "$addr" || :
		;;
	commit)
		read -r prior <owner && [ "$prior" = "$owner" ] &&
			[ -s body ] && [ -s meta ] && [ -f checked ] || exit 1
		[ -s client_hash ] || echo "$client_hash" >client_hash || exit 1
		[ -z "$addr" ] || fss_ws_session_issue "$session" "$addr" || :
		job="$profile_root/job-$nonce"
		[ ! -e "$job" ] && mv "$profile_root/t-$nonce" "$job" || exit 1
		# Admission and execution are separate. Losing the WS cannot
		# terminate the apply or turn an accepted job into a second one.
		(trap '' HUP; exec /bin/sh "$profile_worker" "$nonce") </dev/null >/dev/null 2>&1 5<&- &
		;;
	read)
		[ "$method" = loadProfiles ] && [ ! -e owner ] &&
			[ -s body ] && [ -s meta ] && [ -f checked ] || exit 1
		( set -C; echo "$owner" >owner ) || exit 1
		echo "$client_hash" >client_hash || exit 1
		[ -z "$addr" ] || fss_ws_session_issue "$session" "$addr" || :
		job="$profile_root/job-$nonce"
		[ ! -e "$job" ] && mv "$profile_root/t-$nonce" "$job" || exit 1
		(trap '' HUP; exec /bin/sh "$profile_worker" "$nonce") </dev/null >/dev/null 2>&1 5<&- &
		;;
	*) exit 1 ;;
	esac
)

fss_profile_wait_sleep() {
	local n="$1"
	if type usleep >/dev/null 2>&1; then
		if [ "$n" -lt 25 ]; then usleep 20000
		elif [ "$n" -lt 75 ]; then usleep 50000
		else usleep 150000; fi
	else
		sleep 0.05 2>/dev/null || sleep 1
	fi
}

fss_profile_upload() {
	local profile_method="$1" profile_id profile_digest size count extra nonce job header
	local f3 f4 f5 f6 f7 client="" want_gz=0 read_stage="" direct_session=0 owner="" client_hash=""
	local part i=0 encoded want session line now_wait=0
	if [ -n "${ws_session:-}" ] && fss_profile_hash "$ws_session"; then
		session=$ws_session
	else
		session=$(fss_ws_cookie_session "$profile_tool") || return 1
		unset HTTP_COOKIE HTTP_AUTHORIZATION
	fi
	local remote="${ws_remote:-}"
	[ -n "$remote" ] || remote=$(fss_ws_remote_addr 2>/dev/null) || remote=""
	fss_profile_hash "$session" && fss_admin_private_root "$profile_root" || return 1
	IFS=' ' read -r -t 10 header profile_id f3 f4 f5 f6 f7 extra || return 1
	if [ "$header" = READ ]; then
		profile_digest=$f3
		[ "$profile_method" = loadProfiles ] && [ -z "$f7" ] && [ -z "$extra" ] &&
			fss_profile_id "$profile_id" && fss_profile_hash "$profile_digest" || return 1
		if [ -n "$f4" ]; then
			case "$f4" in
			gz)
				want_gz=1
				if [ -n "$f5" ]; then
					case "$f5" in fast|catalog) read_stage=$f5 ;; *) return 1 ;; esac
					[ -z "$f6" ] || return 1
				fi ;;
			fast|catalog)
				read_stage=$f4
				[ -z "$f5" ] && [ -z "$f6" ] || return 1 ;;
			*)
				fss_admin_token "$f4" || return 1
				client=$f4
				if [ -n "$f5" ]; then
					case "$f5" in
					gz)
						want_gz=1
						if [ -n "$f6" ]; then
							case "$f6" in fast|catalog) read_stage=$f6 ;; *) return 1 ;; esac
						fi ;;
					fast|catalog)
						read_stage=$f5
						[ -z "$f6" ] || return 1 ;;
					*) return 1 ;;
					esac
				fi ;;
			esac
		fi
		nonce=$(fss_admin_random) && fss_admin_token "$nonce" || return 1
		local target="$profile_root/t-$nonce"
		profile_reserve "$target" || return 1
		challenge_dir=$target
		echo "$session" >"$target/session" || return 1
		[ -z "$remote" ] || printf '%s\n' "$remote" >"$target/addr" || return 1
		if [ "$want_gz" = 1 ]; then : >"$target/compact" || return 1; fi
		if [ "$read_stage" = fast ]; then : >"$target/fast" || return 1
		elif [ "$read_stage" = catalog ]; then : >"$target/catalog_only" || return 1; fi
		printf '{"requestId":"%s","method":"loadProfiles"}' "$profile_id" >"$target/body" &&
			"$profile_tool" shunt-request --stdin <"$target/body" >"$target/meta" &&
			jq -e --arg id "$profile_id" --arg sum "$profile_digest" \
				'.method=="loadProfiles" and .requestId==$id and .digest==$sum' "$target/meta" >/dev/null &&
			: >"$target/checked" || return 1
		if [ -n "$client" ] && [ -n "$remote" ] && fss_ws_session_valid "$session" "$remote"; then
			owner=$(printf '%s' "$session/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$owner" || return 1
			client_hash=$(printf '%s' "client/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$client_hash" || return 1
			( set -C; echo "$owner" >"$target/owner" ) || return 1
			echo "$client_hash" >"$target/client_hash" || return 1
			job="$profile_root/job-$nonce"
			[ ! -e "$job" ] && mv "$target" "$job" || return 1
			challenge_dir=
			(trap '' HUP; exec /bin/sh "$profile_worker" "$nonce") </dev/null >/dev/null 2>&1 &
		else
			profile_challenge read || return 1
		fi
	else
		size=$f3; count=$f4; profile_digest=$f5
		[ "$header" = BEGIN ] && [ -z "$extra" ] && fss_profile_id "$profile_id" &&
			fss_profile_hash "$profile_digest" || return 1
		if [ -n "$f6" ]; then
			if [ "$f6" = gz ] && [ -z "$f7" ]; then
				want_gz=1
			else
				fss_admin_token "$f6" || return 1
				client=$f6
				if [ -n "$f7" ]; then [ "$f7" = gz ] || return 1; want_gz=1; fi
			fi
		fi
		case "$size:$count" in *[!0-9:]*|0*|*:0*|:*|*:) return 1 ;; esac
		[ "${#size}" -le 7 ] && [ "${#count}" -le 3 ] &&
			[ "$size" -le 1048576 ] && [ "$count" -le 683 ] || return 1
		encoded=$(((size+2)/3*4))
		[ "$count" = "$(((encoded+2047)/2048))" ] || return 1
		nonce=$(fss_admin_random) && fss_admin_token "$nonce" || return 1
		local target="$profile_root/t-$nonce"
		profile_reserve "$target" || return 1
		challenge_dir=$target
		echo "$session" >"$target/session" || return 1
		[ -z "$remote" ] || printf '%s\n' "$remote" >"$target/addr" || return 1
		if [ "$want_gz" = 1 ]; then : >"$target/compact" || return 1; fi
		if [ -n "$client" ] && [ -n "$remote" ] && fss_ws_session_valid "$session" "$remote"; then
			owner=$(printf '%s' "$session/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$owner" || return 1
			client_hash=$(printf '%s' "client/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$client_hash" || return 1
			( set -C; echo "$owner" >"$target/owner" ) || return 1
			echo "$client_hash" >"$target/client_hash" || return 1
			direct_session=1
		else
			profile_challenge open && profile_live "$target/time" 20 && [ -s "$target/owner" ] || return 1
		fi
		echo "PROFILE-READY $nonce"
		: >"$target/encoded" || return 1
		while [ "$i" -lt "$count" ]; do
			IFS= read -r -t 15 line && profile_live "$target/born" 120 || return 1
			case "$line" in "PART $i "*) part=${line#"PART $i "} ;; *) return 1 ;; esac
			want=2048
			[ "$((i+1))" -lt "$count" ] || want=$((encoded-2048*i))
			fss_profile_part "$part" "$want" >>"$target/encoded" || return 1
			i=$((i+1))
		done
		IFS= read -r -t 15 line && [ "$line" = "END $nonce" ] && profile_live "$target/born" 120 || return 1
		base64 -d <"$target/encoded" >"$target/body" &&
			"$profile_tool" shunt-request --stdin <"$target/body" >"$target/meta" &&
			jq -e --arg op "$profile_method" --arg id "$profile_id" --arg sum "$profile_digest" --argjson n "$size" \
				'.method==$op and .requestId==$id and .digest==$sum and .size==$n' "$target/meta" >/dev/null || return 1
		rm "$target/encoded" && : >"$target/checked" || return 1
		if [ "$direct_session" = 1 ]; then
			fss_ws_session_valid "$session" "$remote" || return 1
			job="$profile_root/job-$nonce"
			[ ! -e "$job" ] && mv "$target" "$job" || return 1
			challenge_dir=
			(trap '' HUP; exec /bin/sh "$profile_worker" "$nonce") </dev/null >/dev/null 2>&1 &
		else
			profile_challenge commit || return 1
		fi
	fi
	job=$profile_root/job-$nonce
	[ -d "$job" ] && [ ! -e "$target" ] || return 1
	challenge_dir=
	printf 'PROFILE-ACCEPTED %s\n' "$profile_id"
	while [ ! -f "$job/done" ]; do
		profile_live "$job/born" 300 && [ "$now_wait" -lt 2500 ] || return 1
		fss_profile_wait_sleep "$now_wait"
		now_wait=$((now_wait+1))
	done
	fss_profile_view "$job/result" "$profile_id" "$want_gz" || return 1
	rm -rf "$job"
}

# HTTP /_api/ fallback for environments where WS (:803) is unavailable (HTTPS,
# disabled WS, or blocked port). Runs behind firmware httpd authentication.
fss_profile_http_send_result() {
	local file="$1" id="$2" want_gz="$3" rpc="$4"
	local bytes payload="$1" tag="FSS-PROFILE" gzfile="" sum
	[ -s "$file" ] && [ ! -L "$file" ] || return 1
	bytes=$(wc -c <"$file" | tr -d ' ') || return 1
	[ "$bytes" -gt 0 ] && [ "$bytes" -le 8388608 ] || return 1
	if [ "$want_gz" = 1 ] && [ "$bytes" -gt 2048 ] && type gzip >/dev/null 2>&1; then
		gzfile="${file}.gz.$$"
		if gzip -c "$file" >"$gzfile" 2>/dev/null && [ -s "$gzfile" ]; then
			local gzbytes
			gzbytes=$(wc -c <"$gzfile" | tr -d ' ') || gzbytes=0
			if [ "$gzbytes" -gt 0 ] && [ "$gzbytes" -lt "$bytes" ]; then
				payload=$gzfile; bytes=$gzbytes; tag="FSS-PROFILE-GZ"
			else
				rm -f "$gzfile" 2>/dev/null || :; gzfile=""
			fi
		else
			rm -f "$gzfile" 2>/dev/null || :; gzfile=""
		fi
	fi
	sum=$("$profile_tool" shunt-digest --stdin <"$payload") && fss_profile_hash "$sum" || {
		[ -z "$gzfile" ] || rm -f "$gzfile" 2>/dev/null || :
		return 1
	}
	{ printf '%s %s %s %s ' "$tag" "$id" "$bytes" "$sum"; base64 <"$payload" | tr -d '\n'; } |
		curl -q -fsS --noproxy '*' --max-time 30 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc" >/dev/null
	local rc=$?
	[ -z "$gzfile" ] || rm -f "$gzfile" 2>/dev/null || :
	return "$rc"
}

fss_profile_http_wait() {
	local nonce="$1" id="$2" want_gz="$3" rpc="$4"
	local job="$profile_root/job-$nonce" now_wait=0
	while [ ! -f "$job/done" ]; do
		[ -d "$job" ] && profile_live "$job/born" 300 || return 1
		if [ "$now_wait" -ge 120 ]; then
			printf 'FSS-PROFILE-PENDING %s' "$nonce" |
				curl -q -fsS --noproxy '*' --max-time 10 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc" >/dev/null
			return $?
		fi
		fss_profile_wait_sleep "$now_wait"
		now_wait=$((now_wait+1))
	done
	fss_profile_http_send_result "$job/result" "$id" "$want_gz" "$rpc" || return 1
	rm -rf "$job"
}

fss_profile_http_exec() (
	[ "$#" = 7 ] || exit 1
	local rpc="$1" method="$2" id="$3" digest="$4" client="$5" mode_flag="$6" b64="$7"
	local nonce target job owner want_gz=0 read_stage=""
	fss_profile_method "$method" && fss_profile_id "$id" && fss_profile_hash "$digest" && fss_admin_token "$client" || exit 1
	case "$mode_flag" in
	0) want_gz=0 ;;
	1) want_gz=1 ;;
	2) [ "$method" = loadProfiles ] || exit 1; want_gz=1; read_stage=fast ;;
	3) [ "$method" = loadProfiles ] || exit 1; want_gz=1; read_stage=catalog ;;
	4) [ "$method" = loadProfiles ] || exit 1; want_gz=0; read_stage=fast ;;
	5) [ "$method" = loadProfiles ] || exit 1; want_gz=0; read_stage=catalog ;;
	*) exit 1 ;;
	esac
	fss_admin_private_root "$profile_root" || exit 1
	nonce=$(fss_admin_random) && fss_admin_token "$nonce" || exit 1
	target="$profile_root/h-$nonce"
	profile_reserve "$target" || exit 1
	trap 'rm -rf "$target" 2>/dev/null' EXIT
	if [ "$b64" = "-" ]; then
		[ "$method" = loadProfiles ] || exit 1
		printf '{"requestId":"%s","method":"loadProfiles"}' "$id" >"$target/body" || exit 1
	else
		fss_admin_part_ok "$b64" || exit 1
		printf '%s' "$b64" | base64 -d >"$target/body" || exit 1
	fi
	"$profile_tool" shunt-request --stdin <"$target/body" >"$target/meta" &&
		jq -e --arg op "$method" --arg id "$id" --arg sum "$digest" \
			'.method==$op and .requestId==$id and .digest==$sum' "$target/meta" >/dev/null || exit 1
	owner=$(printf '%s' "http/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$owner" || exit 1
	local client_hash
	client_hash=$(printf '%s' "client/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$client_hash" || exit 1
	echo "$owner" >"$target/owner" && echo "$owner" >"$target/http.owner" && echo "$client_hash" >"$target/client_hash" && : >"$target/checked" || exit 1
	if [ "$want_gz" = 1 ]; then : >"$target/compact" || exit 1; fi
	if [ "$read_stage" = fast ]; then : >"$target/fast" || exit 1
	elif [ "$read_stage" = catalog ]; then : >"$target/catalog_only" || exit 1; fi
	job="$profile_root/job-$nonce"
	[ ! -e "$job" ] && mv "$target" "$job" || exit 1
	trap - EXIT
	(trap '' HUP; exec /bin/sh "$profile_worker" "$nonce") </dev/null >/dev/null 2>&1 &
	fss_profile_http_wait "$nonce" "$id" "$want_gz" "$rpc"
)

fss_profile_http_begin() (
	[ "$#" = 8 ] || exit 1
	local rpc="$1" parts="$2" method="$3" id="$4" size="$5" digest="$6" client="$7" want_gz="$8"
	local nonce target owner encoded
	fss_admin_uint "$parts" && [ "$parts" -ge 2 ] && [ "$parts" -le 2732 ] &&
		fss_admin_uint "$size" && [ "$size" -gt 0 ] && [ "$size" -le 1048576 ] &&
		fss_profile_method "$method" && fss_profile_id "$id" && fss_profile_hash "$digest" &&
		fss_admin_token "$client" || exit 1
	case "$want_gz" in 0|1) ;; *) exit 1 ;; esac
	encoded=$(((size+2)/3*4))
	[ "$parts" = "$(((encoded+511)/512))" ] || exit 1
	fss_admin_private_root "$profile_root" || exit 1
	nonce=$(fss_admin_random) && fss_admin_token "$nonce" || exit 1
	target="$profile_root/h-$nonce"
	profile_reserve "$target" || exit 1
	owner=$(printf '%s' "http/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$owner" || { rm -rf "$target"; exit 1; }
	local client_hash
	client_hash=$(printf '%s' "client/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$client_hash" || { rm -rf "$target"; exit 1; }
	printf '%s %s %s %s %s %s\n' "$parts" "$method" "$id" "$size" "$digest" "$want_gz" >"$target/plan" &&
		echo "$owner" >"$target/owner" && echo "$client_hash" >"$target/client_hash" || { rm -rf "$target"; exit 1; }
	printf 'FSS-PROFILE-BEGIN.%s.%s' "$rpc" "$nonce" |
		curl -q -fsS --noproxy '*' --max-time 10 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc" >/dev/null
)

fss_profile_http_part() (
	[ "$#" = 4 ] || exit 1
	local rpc="$1" nonce="$2" idx="$3" part="$4"
	local target parts method id size digest want_gz
	fss_admin_token "$nonce" && fss_admin_uint "$idx" && fss_admin_part_ok "$part" || exit 1
	fss_admin_private_root "$profile_root" || exit 1
	target="$profile_root/h-$nonce"
	[ -d "$target" ] && [ ! -L "$target" ] && [ ! -d "$target/consuming" ] && profile_live "$target/born" 120 || exit 1
	read -r parts method id size digest want_gz <"$target/plan" || exit 1
	[ "$idx" -lt "$parts" ] || exit 1
	(umask 077; set -C; printf '%s' "$part" >"$target/$idx.tmp" && ln "$target/$idx.tmp" "$target/$idx" && rm -f "$target/$idx.tmp") 2>/dev/null || exit 1
	printf '%s' "$rpc" |
		curl -q -fsS --noproxy '*' --max-time 10 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc" >/dev/null
)

fss_profile_http_commit() (
	[ "$#" = 7 ] || exit 1
	local rpc="$1" nonce="$2" method="$3" id="$4" digest="$5" client="$6" want_gz="$7"
	local target parts p_method p_id size p_digest p_gz owner prior i=0 job
	fss_admin_token "$nonce" && fss_profile_method "$method" && fss_profile_id "$id" &&
		fss_profile_hash "$digest" && fss_admin_token "$client" || exit 1
	case "$want_gz" in 0|1) ;; *) exit 1 ;; esac
	fss_admin_private_root "$profile_root" || exit 1
	target="$profile_root/h-$nonce"
	[ -d "$target" ] && [ ! -L "$target" ] && profile_live "$target/born" 120 && mkdir "$target/consuming" || exit 1
	trap 'rm -rf "$target" 2>/dev/null' EXIT
	read -r parts p_method p_id size p_digest p_gz <"$target/plan" &&
		[ "$p_method" = "$method" ] && [ "$p_id" = "$id" ] && [ "$p_digest" = "$digest" ] && [ "$p_gz" = "$want_gz" ] || exit 1
	owner=$(printf '%s' "http/$client" | "$profile_tool" shunt-digest --stdin) &&
		read -r prior <"$target/owner" && [ "$prior" = "$owner" ] || exit 1
	: >"$target/encoded" || exit 1
	while [ "$i" -lt "$parts" ]; do
		cat "$target/$i" >>"$target/encoded" || exit 1
		rm -f "$target/$i"
		i=$((i+1))
	done
	base64 -d <"$target/encoded" >"$target/body" &&
		"$profile_tool" shunt-request --stdin <"$target/body" >"$target/meta" &&
		jq -e --arg op "$method" --arg id "$id" --arg sum "$digest" --argjson n "$size" \
			'.method==$op and .requestId==$id and .digest==$sum and .size==$n' "$target/meta" >/dev/null || exit 1
	rm -rf "$target/encoded" "$target/plan" "$target/consuming" && echo "$owner" >"$target/http.owner" && : >"$target/checked" || exit 1
	if [ "$want_gz" = 1 ]; then : >"$target/compact" || exit 1; fi
	job="$profile_root/job-$nonce"
	[ ! -e "$job" ] && mv "$target" "$job" || exit 1
	trap - EXIT
	(trap '' HUP; exec /bin/sh "$profile_worker" "$nonce") </dev/null >/dev/null 2>&1 &
	fss_profile_http_wait "$nonce" "$id" "$want_gz" "$rpc"
)

fss_profile_http_poll() (
	[ "$#" = 5 ] || exit 1
	local rpc="$1" nonce="$2" id="$3" client="$4" want_gz="$5"
	local job owner prior
	fss_admin_token "$nonce" && fss_profile_id "$id" && fss_admin_token "$client" || exit 1
	case "$want_gz" in 0|1) ;; *) exit 1 ;; esac
	fss_admin_private_root "$profile_root" || exit 1
	job="$profile_root/job-$nonce"
	[ -d "$job" ] && [ ! -L "$job" ] && profile_live "$job/born" 300 || exit 1
	owner=$(printf '%s' "http/$client" | "$profile_tool" shunt-digest --stdin) || exit 1
	if [ -f "$job/http.owner" ]; then
		read -r prior <"$job/http.owner" && [ "$prior" = "$owner" ] || exit 1
	elif [ -f "$job/owner" ]; then
		read -r prior <"$job/owner" && [ "$prior" = "$owner" ] || exit 1
	else
		exit 1
	fi
	if [ ! -f "$job/done" ]; then
		printf 'FSS-PROFILE-PENDING %s' "$nonce" |
			curl -q -fsS --noproxy '*' --max-time 10 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc" >/dev/null
		exit $?
	fi
	fss_profile_http_send_result "$job/result" "$id" "$want_gz" "$rpc" || exit 1
	rm -rf "$job"
)
