#!/bin/sh
# Browser-facing RPC. The firmware authenticates the same-origin /_api/ request.
. /koolshare/scripts/base.sh
. /koolshare/scripts/ss_admin_policy.sh
. /koolshare/scripts/ss_admin_fields.sh
. /koolshare/scripts/ss_jq.sh
umask 077
set -f
fss_admin_uint "$1" && [ "${#1}" -le 8 ] || exit 1
rpc_id=$1
shift
deny() { ID=$rpc_id; http_response "FSS_DENIED" >/dev/null; exit 1; }
# A group form carries only transient IDs. It must never reach the DBus writer.
form_allowed() { fss_admin_form_allowed "$@"; }
# Some centre versions truncate native params arrays. Carry one canonical
# comma-separated argument; none of the supported tokens contains a comma.
[ "$#" = 1 ] || deny
case "$1" in ''|,*|*,|*,,*|*[!a-zA-Z0-9,._/+=-]*) deny ;; esac
wire=$1
IFS=,; set -- $wire; unset IFS
case "$1" in
profile-grant)
	shift
	. /koolshare/scripts/ss_admin_profile.sh || deny
	fss_profile_grant "$@" || deny
	# Do not rely on the global ID or the firmware LAN address in base.sh.
	# Only the approval for this challenge, phase and RPC is a valid ACK.
	printf 'FSS-GRANT.%s.%s.%s' "$rpc_id" "$2" "$1" |
		curl -q -fsS --noproxy '*' --max-time 10 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc_id" >/dev/null || exit 1
	exit 0 ;;
profile-http)
	shift
	. /koolshare/scripts/ss_admin_profile.sh || deny
	fss_profile_http_exec "$rpc_id" "$@" || deny
	exit 0 ;;
profile-begin)
	shift
	. /koolshare/scripts/ss_admin_profile.sh || deny
	fss_profile_http_begin "$rpc_id" "$@" || deny
	exit 0 ;;
profile-part)
	shift
	. /koolshare/scripts/ss_admin_profile.sh || deny
	fss_profile_http_part "$rpc_id" "$@" || deny
	exit 0 ;;
profile-commit)
	shift
	. /koolshare/scripts/ss_admin_profile.sh || deny
	fss_profile_http_commit "$rpc_id" "$@" || deny
	exit 0 ;;
profile-poll)
	shift
	. /koolshare/scripts/ss_admin_profile.sh || deny
	fss_profile_http_poll "$rpc_id" "$@" || deny
	exit 0 ;;
read)
	shift
	[ "$1" != rpc ] || deny
	fss_admin_view_allowed "$@" || deny
	[ "$1" != test-node ] || fss_admin_known_node "$2" || deny
	. /koolshare/scripts/ss_admin_views.sh
	# The callback carries fixed-view bytes without putting large log text in argv.
	fss_admin_private_root "$fss_admin_fields_root" || deny
	token=$(fss_admin_new_form) || deny
	dir=$fss_admin_fields_root/$token
	trap 'rm -rf "$dir"' EXIT
	trap 'exit 1' INT TERM HUP
	previous_view=; previous_inode=; previous_lines=0; view="$*"
	fss_admin_show_view "$@" >"$dir/result" || deny
	{ printf 'FSS-DATA '; base64 <"$dir/result" | tr -d '\n'; } |
		curl -fsS --noproxy '*' --max-time 30 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc_id" >/dev/null
	;;
grant)
	shift
	fss_admin_token "$1" || deny
	nonce=$1
	shift
	fss_admin_view_allowed "$@" || deny
	[ "$1" != test-node ] || fss_admin_known_node "$2" || deny
	# The socket generates the challenge. The browser must confirm its *own*
	# expected operation, not echo a server-supplied operation.
	(
		umask 077
		cd "$fss_ws_session_root/$nonce" || exit 1
		read -r issued <time && read -r wanted <view || exit 1
		fss_admin_uint "$issued" && [ "$wanted" = "$*" ] || exit 1
		read -r now rest </proc/uptime; now=${now%%.*}
		[ "$now" -ge "$issued" ] && [ "$((now-issued))" -lt 20 ] || exit 1
		set -C; : >approved
		if [ -f session ] && [ -f addr ]; then
			read -r sess <session && read -r addr <addr && fss_ws_session_issue "$sess" "$addr" || :
		fi
	) 2>/dev/null || deny
	http_response "$rpc_id" >/dev/null
	;;
begin)
	shift
	parts=$1; shift
	fss_admin_uint "$parts" && [ "$parts" -ge 2 ] && [ "$parts" -le 32768 ] || deny
	form_allowed "$@" || deny
	# 65535 bytes plus the JSON envelope, base64 encoded in 512-byte parts.
	[ "$1" != test-group ] || [ "$parts" -le 171 ] || deny
	token=$(fss_admin_new_form) || deny
	dir=$fss_admin_fields_root/$token
	printf '%s\n' "$*" >"$dir/action" && echo "$parts" >"$dir/count" && fss_admin_touch_form "$dir" || { rm -rf "$dir"; deny; }
	(while [ -d "$dir" ] && fss_admin_form_live "$dir"; do sleep 15; done; rm -rf "$dir") </dev/null >/dev/null 2>&1 &
	http_response "$token" >/dev/null
	exit 0
	;;
part)
	[ "$#" = 4 ] && fss_admin_token "$2" && fss_admin_uint "$3" && fss_admin_part_ok "$4" || deny
	dir=$fss_admin_fields_root/$2
	[ ! -d "$dir/consuming" ] && fss_admin_form_live "$dir" && read -r parts <"$dir/count" && [ "$3" -lt "$parts" ] && [ "$3" -ge 0 ] || deny
	(umask 077; set -C; printf '%s' "$4" >"$dir/$3.tmp" && ln "$dir/$3.tmp" "$dir/$3" && rm -f "$dir/$3.tmp") 2>/dev/null || deny
	fss_admin_touch_form "$dir" || deny
	http_response "$rpc_id" >/dev/null
	exit 0
	;;
apply|commit|run)
	mode=$1; shift
	if [ "$mode" != run ]; then body=$1; shift; fi
	if [ "$mode" = run ]; then
		fss_admin_control_allowed "$@" || deny
	else
		form_allowed "$@" || deny
	fi
	if [ "$1" = test-single ]; then
		fss_admin_known_node "$2" || deny
	elif [ "$1" = subscribe ] && [ "$2" = 3 ] && [ "$#" = 3 ]; then
		. /koolshare/scripts/ss_subscribe_profile_lib.sh
		subprof_profile_id_exists "$3" || deny
	elif [ "$1:$2" = subscribe:5 ]; then
		upload="/tmp/upload/fss_import_$3.yaml"
		[ -f "/tmp/upload/ss_import_$3.log" ] || { [ -f "$upload" ] && [ ! -L "$upload" ]; } || deny
	fi
	case "$1" in start|restart)
		exec 8>/var/lock/fancyss.lock
		flock -x 8 || deny
		export FSS_CONFIG_FORM_LOCK=1 ;;
	esac
	if [ "$mode" != run ]; then
		if [ "$mode" = apply ]; then
			fss_admin_part_ok "$body" || deny
			token=$(fss_admin_new_form) || deny
			dir=$fss_admin_fields_root/$token
			printf '%s' "$body" >"$dir/b64" || { rm -rf "$dir"; deny; }
		else
			fss_admin_token "$body" || deny
			dir=$fss_admin_fields_root/$body
			fss_admin_form_live "$dir" && read -r expected <"$dir/action" && [ "$expected" = "$*" ] && mkdir "$dir/consuming" || deny
			read -r parts <"$dir/count" || { rm -rf "$dir"; deny; }
			i=0
			while [ "$i" -lt "$parts" ]; do
				cat "$dir/$i" >>"$dir/b64" || { rm -rf "$dir"; deny; }
				i=$((i+1))
			done
		fi
	fi
	case "$1" in
	start|restart)
		if ! fss_prepare_jq; then
			[ "$mode" = run ] || rm -rf "$dir"
			export FSS_ADMIN_RPC=1
			exec /bin/sh /koolshare/scripts/ss_config.sh "$rpc_id" "$1"
		fi ;;
	stop)
		if [ "$mode" != run ] && ! fss_prepare_jq; then
			rm -rf "$dir"
			dbus set ss_basic_enable=0 >/dev/null 2>&1 || :
			export FSS_ADMIN_RPC=1
			exec /bin/sh /koolshare/scripts/ss_config.sh "$rpc_id" stop
		fi ;;
	esac
	if [ "$mode" != run ]; then
		base64 -d <"$dir/b64" >"$dir/fields" || { rm -rf "$dir"; deny; }
		if [ "$1" = test-group ]; then
			jq_bin=$(fss_pick_jq_bin) || { rm -rf "$dir"; deny; }
			spec=$("$jq_bin" -ers 'select(length == 1) | .[0] |
				select(type == "object" and keys == ["ids"]) | .ids |
				select(type == "string" and test("^[0-9.-]+\\z"))' "$dir/fields") &&
				fss_admin_node_spec "$spec" || { rm -rf "$dir"; deny; }
			set -- test-group "$spec"
		else
			fss_admin_fields_commit "$dir" "$1" "$2" || { rm -rf "$dir"; deny; }
		fi
		rm -rf "$dir"
	fi
	export FSS_ADMIN_RPC=1
	if [ "$mode" = run ] && [ "$1" = stop ]; then export FSS_CHECK_STOPPED=1; fi
	case "$1" in
	shunt-delete)
		[ "$mode" = run ] || deny
		. /koolshare/scripts/ss_shunt_catalog.sh || deny
		fss_catalog_delete "$2" "$3" || deny
		ID=$rpc_id; http_response "$rpc_id" >/dev/null ;;
	ack-heartbeat)
		consumed=$(
			exec 9>/var/lock/fancyss-heartbeat.lock
			flock -x 9 || exit 1
			if [ "$(dbus get ss_heart_beat)" = 1 ]; then
				dbus set ss_heart_beat=0 || exit 1
				echo 1
			else
				echo 0
			fi
		) || deny
		http_response "$consumed" >/dev/null ;;
	start|restart|stop) exec /bin/sh /koolshare/scripts/ss_config.sh "$rpc_id" "$1" ;;
	status-settings) exec /bin/sh /koolshare/scripts/ss_status_reset.sh "$rpc_id" ;;
	update-settings) rm -f /tmp/fancyss_update_index.cache /tmp/fancyss_update_index.meta >/dev/null 2>&1 || :; ID=$rpc_id; http_response "$rpc_id" >/dev/null ;;
	subscribe) shift; exec /bin/sh /koolshare/scripts/ss_node_subscribe.sh "$rpc_id" "$@" ;;
	test-single) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" single_test "$2" ;;
	test-warm) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" schedule_warm ;;
	node-direct-refresh) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" schedule_node_direct_refresh ;;
	test-auto) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" web_webtest ;;
	test-settings) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" "$2" ;;
	test-start) dbus set ss_basic_latency_val=2 || deny; exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" manual_webtest ;;
	test-group) dbus set ss_basic_latency_val=2 || deny; exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" group_webtest "$2" ;;
	test-stop) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" stop_webtest ;;
	test-close) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" close_latency_test ;;
	test-clear) exec /bin/sh /koolshare/scripts/ss_webtest.sh "$rpc_id" clear_webtest ;;
	smartdns-cache-save) exec /bin/sh /koolshare/scripts/ss_smartdns_cache.sh "$rpc_id" apply ;;
	smartdns-cache-flush) exec /bin/sh /koolshare/scripts/ss_smartdns_cache.sh "$rpc_id" flush ;;
	smartdns-cache-snapshot) exec /bin/sh /koolshare/scripts/ss_smartdns_cache.sh "$rpc_id" snapshot ;;
	smartdns-custom-save) ID=$rpc_id; http_response "$rpc_id" >/dev/null ;;
	smartdns-dns-apply) exec /bin/sh /koolshare/scripts/ss_smartdns_cache.sh "$rpc_id" apply ;;
	chinadns-cache-save) exec /bin/sh /koolshare/scripts/ss_chinadns_cache.sh "$rpc_id" apply ;;
	chinadns-cache-flush) exec /bin/sh /koolshare/scripts/ss_chinadns_cache.sh "$rpc_id" flush ;;
	chinadns-cache-remove) exec /bin/sh /koolshare/scripts/ss_chinadns_cache.sh "$rpc_id" remove "$2" ;;
	router-proxy-save)
		ID=$rpc_id
		out=$(/bin/sh /koolshare/ss/ssconfig.sh reload_router_proxy 2>&1)
		rc=$?
		if [ "$rc" = 0 ]; then
			case "$out" in
			*ROUTER_PROXY_RELOADED*) http_response "ok:reloaded" >/dev/null ;;
			*ROUTER_PROXY_SAVED_IDLE*) http_response "ok:saved" >/dev/null ;;
			*)
				err_msg=$(printf '%s' "$out" | tr '\r\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')
				http_response "err:${err_msg:-router proxy reload failed}" >/dev/null
				exit 1 ;;
			esac
		else
			err_msg=$(printf '%s' "$out" | tr '\r\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//')
			http_response "err:${err_msg:-router proxy reload failed}" >/dev/null
			exit 1
		fi ;;
	sniff-exclude-save|local-socks-save)
		ID=$rpc_id
		http_response "ok:saved" >/dev/null ;;
	dns-test)
		shift
		exec /bin/sh /koolshare/scripts/ss_dns_test.sh "$rpc_id" "$@" ;;
	validate-chain)
		exec /bin/sh /koolshare/scripts/ss_node_postsave.sh "$rpc_id" validate_chain "$2" "$3" ;;
	node-cache-prune)
		( set +f; . /koolshare/scripts/ss_node_common.sh && fss_prune_webtest_runtime_nodes "$2" ) >/dev/null 2>&1 || :
		ID=$rpc_id; http_response "$rpc_id" >/dev/null ;;
	conf-action)
		exec /bin/sh /koolshare/scripts/ss_conf.sh "$rpc_id" "$2" ;;
	dismiss-notice|ui-pref-save|node-order-save)
		ID=$rpc_id; http_response "$rpc_id" >/dev/null ;;
	plugin-update)
		exec /bin/sh /koolshare/scripts/ss_update.sh "$rpc_id" "$2" ;;
	rule-update)
		exec /bin/sh /koolshare/scripts/ss_rule_update.sh "$rpc_id" "$2" ;;
	xray-update)
		exec /bin/sh /koolshare/scripts/ss_xray.sh "$rpc_id" 2 ;;
	reboot-job)
		exec /bin/sh /koolshare/scripts/ss_reboot_job.sh "$rpc_id" 1 ;;
	subprof-save)
		exec /bin/sh /koolshare/scripts/ss_subscribe_profile.sh "$rpc_id" save ;;
	subprof-delete)
		exec /bin/sh /koolshare/scripts/ss_subscribe_profile.sh "$rpc_id" delete ;;
	node-save)
		if [ -n "${2:-}" ]; then
			exec /bin/sh /koolshare/scripts/ss_node_postsave.sh "$rpc_id" rebuild "$(printf '%s' "$2" | tr '.' ',')"
		else
			ID=$rpc_id; http_response "$rpc_id" >/dev/null
		fi ;;
	runtime-log-enable) shift; exec /bin/sh /koolshare/scripts/ss_runtime_log.sh rpc-enable "$rpc_id" "$@" ;;
	runtime-log-disable) exec /bin/sh /koolshare/scripts/ss_runtime_log.sh rpc-disable "$rpc_id" "$2" ;;
	runtime-log-clear) exec /bin/sh /koolshare/scripts/ss_runtime_log.sh rpc-clear "$rpc_id" "$2" ;;
	runtime-vnode-log-mode) exec /bin/sh /koolshare/scripts/ss_runtime_log.sh rpc-vnode-mode "$rpc_id" "$2" ;;
	esac
	;;
*) deny ;;
esac
