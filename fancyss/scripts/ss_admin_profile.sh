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
	for item in "$profile_root"/t-* "$profile_root"/job-*; do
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
	local job owner session action prior
	fss_admin_token "$nonce" && fss_admin_token "$client" &&
		fss_profile_method "$method" && fss_profile_id "$req" && fss_profile_hash "$digest" || exit 1
	fss_admin_private_root "$profile_root" && cd "$profile_root/t-$nonce" || exit 1
	exec 5<. && flock -x 5 || exit 1
	[ . -ef "$profile_root/t-$nonce" ] && profile_live time 20 && profile_live born 120 &&
		read -r action <expected && [ "$action" = "$stage $method $req $digest" ] &&
		read -r session <session && fss_profile_hash "$session" || exit 1
	owner=$(printf '%s' "$session/$client" | "$profile_tool" shunt-digest --stdin) && fss_profile_hash "$owner" || exit 1
	case "$stage" in
	open)
		( set -C; echo "$owner" >owner ) || exit 1 ;;
	commit)
		read -r prior <owner && [ "$prior" = "$owner" ] &&
			[ -s body ] && [ -s meta ] && [ -f checked ] || exit 1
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
		job="$profile_root/job-$nonce"
		[ ! -e "$job" ] && mv "$profile_root/t-$nonce" "$job" || exit 1
		(trap '' HUP; exec /bin/sh "$profile_worker" "$nonce") </dev/null >/dev/null 2>&1 5<&- &
		;;
	*) exit 1 ;;
	esac
)

fss_profile_upload() {
	local profile_method="$1" profile_id profile_digest size count extra nonce job header
	local part i=0 encoded want session line cookie now_wait=0
	# Derive an opaque session scope, never log or persist the cookie.
	cookie=";${HTTP_COOKIE:-}"
	unset HTTP_COOKIE HTTP_AUTHORIZATION
	case "$cookie" in
	*"; asus_token="*) cookie=${cookie#*; asus_token=} ;;
	*";asus_token="*) cookie=${cookie#*;asus_token=} ;;
	*) return 1 ;;
	esac
	cookie=${cookie%%;*}
	[ -n "$cookie" ] && [ "${#cookie}" -le 256 ] || return 1
	session=$(printf '%s' "$cookie" | "$profile_tool" shunt-digest --stdin) || return 1
	unset cookie
	fss_profile_hash "$session" && fss_admin_private_root "$profile_root" || return 1
	IFS=' ' read -r -t 10 header profile_id size count profile_digest extra || return 1
	if [ "$header" = READ ]; then
		profile_digest=$size
		[ "$profile_method" = loadProfiles ] && [ -z "$count" ] && [ -z "$extra" ] &&
			fss_profile_id "$profile_id" && fss_profile_hash "$profile_digest" || return 1
		nonce=$(fss_admin_random) && fss_admin_token "$nonce" || return 1
		local target="$profile_root/t-$nonce"
		profile_reserve "$target" || return 1
		challenge_dir=$target
		echo "$session" >"$target/session" || return 1
		printf '{"requestId":"%s","method":"loadProfiles"}' "$profile_id" >"$target/body" &&
			"$profile_tool" shunt-request --stdin <"$target/body" >"$target/meta" &&
			jq -e --arg id "$profile_id" --arg sum "$profile_digest" \
				'.method=="loadProfiles" and .requestId==$id and .digest==$sum' "$target/meta" >/dev/null &&
			: >"$target/checked" || return 1
		profile_challenge read || return 1
	else
		[ "$header" = BEGIN ] && [ -z "$extra" ] && fss_profile_id "$profile_id" &&
			fss_profile_hash "$profile_digest" || return 1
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
		profile_challenge open && profile_live "$target/time" 20 && [ -s "$target/owner" ] || return 1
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
		profile_challenge commit || return 1
	fi
	job=$profile_root/job-$nonce
	[ -d "$job" ] && [ ! -e "$target" ] || return 1
	challenge_dir=
	printf 'PROFILE-ACCEPTED %s\n' "$profile_id"
	while [ ! -f "$job/done" ]; do
		profile_live "$job/born" 300 && [ "$now_wait" -lt 2500 ] || return 1
		if type usleep >/dev/null 2>&1; then
			if [ "$now_wait" -lt 25 ]; then usleep 20000
			elif [ "$now_wait" -lt 75 ]; then usleep 50000
			else usleep 150000; fi
		else
			sleep 0.05 2>/dev/null || sleep 1
		fi
		now_wait=$((now_wait+1))
	done
	fss_profile_view "$job/result" "$profile_id" || return 1
	rm -rf "$job"
}
