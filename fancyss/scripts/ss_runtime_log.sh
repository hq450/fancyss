#!/bin/sh
# On-demand bounded rolling runtime debug logs for Xray, ChinaDNS-NG, and SmartDNS.
# Guarantees <= 256KB tmpfs usage (128KB active + 128KB .1 backup) via O_APPEND + truncate,
# plus automatic TTL expiry so low-RAM routers never suffer idle overhead or /tmp bloat.

umask 077
PATH=/koolshare/bin:/koolshare/scripts:/bin:/sbin:/usr/bin:/usr/sbin
export PATH

DBG_DIR=/tmp/fancyss-debug
VNODE_DIR=/tmp/fancyss-vnode
HOST_ROOT=/tmp/fancyss-host
LEDGER=/koolshare/configs/fancyss/shunt-ledger
MAX_BYTES=131072
VNODE_MAX_BYTES=65536
TAIL_LINES=400

vnode_read_mode() {
	local m=""
	m=$(dbus get ss_vnode_log_mode 2>/dev/null || true)
	case "$m" in
	0|1|2) echo "$m" ;;
	*) echo 1 ;;
	esac
}

vnode_sync_mode_file() {
	local m=""
	m=$(vnode_read_mode)
	mkdir -p "$VNODE_DIR" 2>/dev/null || return 1
	chmod 700 "$VNODE_DIR" 2>/dev/null || :
	printf '%s\n' "$m" >"$VNODE_DIR/mode" 2>/dev/null || return 1
}

uptime_sec() {
	local up=""
	read -r up _ </proc/uptime 2>/dev/null || up=""
	up=${up%%.*}
	case "$up" in ''|*[!0-9]*) echo 0 ;; *) echo "$up" ;; esac
}

file_bytes() {
	[ -f "$1" ] || { echo 0; return 0; }
	local sz=""
	sz=$(wc -c <"$1" 2>/dev/null | tr -d ' ') || sz=0
	case "$sz" in ''|*[!0-9]*) echo 0 ;; *) echo "$sz" ;; esac
}

active_slot_dir() {
	local act=""
	[ -r "$HOST_ROOT/active" ] || return 1
	read -r act <"$HOST_ROOT/active" 2>/dev/null || return 1
	case "$act" in a|b) ;; *) return 1 ;; esac
	[ -d "$HOST_ROOT/$act" ] || return 1
	printf '%s\n' "$HOST_ROOT/$act"
}

active_iface() {
	local iface=""
	if [ -r "$LEDGER/ingress" ]; then
		read -r iface _ <"$LEDGER/ingress" 2>/dev/null || iface=""
	fi
	if [ -z "$iface" ]; then
		local slot=""
		slot=$(active_slot_dir) && [ -r "$slot/ingress" ] && read -r iface _ <"$slot/ingress" 2>/dev/null || iface=""
	fi
	printf '%s' "$iface" | grep -Eq '^br[0-9]{1,4}$' || iface=br0
	printf '%s\n' "$iface"
}

worker_alive() {
	local wfile="$1" pid=""
	[ -r "$wfile" ] || return 1
	read -r pid _ <"$wfile" 2>/dev/null || return 1
	case "$pid" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$pid" 2>/dev/null
}

read_state_kv() {
	local file="$1" key="$2"
	[ -r "$file" ] || return 1
	awk -F= -v k="$key" '$1==k{print substr($0, length(k)+2); exit}' "$file" 2>/dev/null
}

stop_guard() {
	local target="$1" gpid=""
	gpid=$(read_state_kv "$DBG_DIR/$target.state" guard_pid 2>/dev/null || true)
	case "$gpid" in
	''|*[!0-9]*) ;;
	*)
		if [ "$gpid" != "$$" ] && kill -0 "$gpid" 2>/dev/null; then
			kill "$gpid" 2>/dev/null || :
		fi ;;
	esac
}

ensure_dbg_dir() {
	mkdir -p "$DBG_DIR" 2>/dev/null || return 1
	chmod 700 "$DBG_DIR" 2>/dev/null || :
}

rotate_if_needed() {
	local logf="$1" sz=0
	[ -f "$logf" ] || return 0
	sz=$(file_bytes "$logf")
	if [ "$sz" -gt "$MAX_BYTES" ]; then
		cp -f "$logf" "$logf.1" 2>/dev/null || :
		: >"$logf" 2>/dev/null || :
	fi
}

cmd_cleanup() {
	stop_guard xray
	stop_guard chinadns
	rm -rf "$DBG_DIR" 2>/dev/null || :
	rm -f "$VNODE_DIR/events.jsonl" "$VNODE_DIR/events.jsonl.1" 2>/dev/null || :
}

cmd_status() {
	local en=0 slot="" core="none" xray_avail=false dns_eng="chinadns"
	local x_en=false x_lvl="info" x_rem=0 x_sz=0
	local c_en=false c_rem=0 c_sz=0
	local s_avail=false s_aud_sz=0 s_err_sz=0
	local v_mode=1 v_sz=0 xv_cap="missing" xv_ver="" xv_bld="" xv_ok=false
	local now=0 exp=0 gpid="" sz1=0 sz2=0

	[ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] && en=1
	if [ "$(dbus get ss_basic_dns_plan 2>/dev/null)" = "2" ]; then
		dns_eng="smartdns"
	fi
	slot=$(active_slot_dir 2>/dev/null || true)
	if [ "$en" = 1 ] && [ -n "$slot" ]; then
		if [ -f "$slot/smart" ]; then
			dns_eng="smartdns"
			s_avail=true
			s_aud_sz=$(file_bytes /tmp/smartdns_audit.txt)
			s_err_sz=$(file_bytes "$slot/smart.log")
		else
			dns_eng="chinadns"
		fi
		if [ -f "$slot/core.json" ] && grep -Eq '"mode"[[:space:]]*:[[:space:]]*"standalone"' "$slot/core.json" 2>/dev/null; then
			core=$(sed -n 's/.*"protocol"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$slot/core.json" 2>/dev/null | head -n 1)
			[ -n "$core" ] || core="standalone"
		elif [ -f "$slot/xray.json" ] && worker_alive "$slot/core.worker"; then
			core="xray"
			xray_avail=true
		fi
	fi

	now=$(uptime_sec)
	if [ "$xray_avail" = true ] && [ -r "$DBG_DIR/xray.state" ]; then
		gpid=$(read_state_kv "$DBG_DIR/xray.state" guard_pid 2>/dev/null || true)
		exp=$(read_state_kv "$DBG_DIR/xray.state" expire 2>/dev/null || echo 0)
		x_lvl=$(read_state_kv "$DBG_DIR/xray.state" level 2>/dev/null || echo info)
		case "$x_lvl" in info|warning) ;; *) x_lvl="info" ;; esac
		case "$exp" in ''|*[!0-9]*) exp=0 ;; esac
		if [ -n "$gpid" ] && kill -0 "$gpid" 2>/dev/null && [ "$exp" -gt "$now" ]; then
			x_en=true
			x_rem=$((exp - now))
			sz1=$(file_bytes "$DBG_DIR/xray.log")
			sz2=$(file_bytes "$DBG_DIR/xray.log.1")
			x_sz=$((sz1 + sz2))
		fi
	fi

	if [ "$en" = 1 ] && [ "$dns_eng" = "chinadns" ] && [ -n "$slot" ] && worker_alive "$slot/dns.worker" && [ -r "$DBG_DIR/chinadns.state" ]; then
		gpid=$(read_state_kv "$DBG_DIR/chinadns.state" guard_pid 2>/dev/null || true)
		exp=$(read_state_kv "$DBG_DIR/chinadns.state" expire 2>/dev/null || echo 0)
		case "$exp" in ''|*[!0-9]*) exp=0 ;; esac
		if [ -n "$gpid" ] && kill -0 "$gpid" 2>/dev/null && [ "$exp" -gt "$now" ]; then
			c_en=true
			c_rem=$((exp - now))
			sz1=$(file_bytes "$DBG_DIR/chinadns.log")
			sz2=$(file_bytes "$DBG_DIR/chinadns.log.1")
			c_sz=$((sz1 + sz2))
		fi
	fi

	v_mode=$(vnode_read_mode)
	sz1=$(file_bytes "$VNODE_DIR/events.jsonl")
	sz2=$(file_bytes "$VNODE_DIR/events.jsonl.1")
	v_sz=$((sz1 + sz2))
	if [ -r /koolshare/scripts/ss_common_util.sh ]; then
		. /koolshare/scripts/ss_common_util.sh
		IFS='	' read -r xv_cap xv_ver xv_bld <<-EOF
		$(fss_xray_probe_caps /koolshare/bin/xray 2>/dev/null || :)
		EOF
		[ -n "$xv_cap" ] || xv_cap="missing"
		[ "$xv_cap" = "fancyss-vnode:v2" ] && xv_ok=true
	fi

	printf '{"plugin_enabled":%s,"core":"%s","xray_available":%s,"xray_vnode_capable":%s,"xray_caps":"%s","xray_ver":"%s","dns_engine":"%s","max_bytes":%s,"xray":{"enabled":%s,"level":"%s","remaining_sec":%s,"size_bytes":%s},"chinadns":{"enabled":%s,"remaining_sec":%s,"size_bytes":%s},"smartdns":{"available":%s,"audit_bytes":%s,"error_bytes":%s},"vnode":{"mode":%s,"size_bytes":%s,"max_bytes":%s}}\n' \
		"$([ "$en" = 1 ] && echo true || echo false)" \
		"$core" \
		"$xray_avail" \
		"$xv_ok" "$xv_cap" "$xv_ver" \
		"$dns_eng" \
		"$((MAX_BYTES * 2))" \
		"$x_en" "$x_lvl" "$x_rem" "$x_sz" \
		"$c_en" "$c_rem" "$c_sz" \
		"$s_avail" "$s_aud_sz" "$s_err_sz" \
		"$v_mode" "$v_sz" "$((VNODE_MAX_BYTES * 2))"
}

cmd_read() {
	local kind="$1" slot="" f1="" f2=""
	case "$kind" in
	xray)
		f1="$DBG_DIR/xray.log.1"
		f2="$DBG_DIR/xray.log"
		;;
	chinadns)
		f1="$DBG_DIR/chinadns.log.1"
		f2="$DBG_DIR/chinadns.log"
		;;
	smartdns-audit)
		slot=$(active_slot_dir 2>/dev/null || true)
		[ -n "$slot" ] && [ -f "$slot/smart" ] && f2="/tmp/smartdns_audit.txt"
		;;
	smartdns-error)
		slot=$(active_slot_dir 2>/dev/null || true)
		[ -n "$slot" ] && [ -f "$slot/smart" ] && f2="$slot/smart.log"
		;;
	vnode)
		f1="$VNODE_DIR/events.jsonl.1"
		f2="$VNODE_DIR/events.jsonl"
		;;
	*)
		return 1
		;;
	esac
	if [ -n "$f1" ] && [ -s "$f1" ] && [ -n "$f2" ] && [ -s "$f2" ]; then
		{ cat "$f1"; cat "$f2"; } 2>/dev/null | tail -n "$TAIL_LINES" | awk '{print}'
	elif [ -n "$f2" ] && [ -s "$f2" ]; then
		tail -n "$TAIL_LINES" "$f2" 2>/dev/null | awk '{print}'
	elif [ -n "$f1" ] && [ -s "$f1" ]; then
		tail -n "$TAIL_LINES" "$f1" 2>/dev/null | awk '{print}'
	fi
}

cmd_clear() {
	local kind="$1" slot=""
	case "$kind" in
	xray)
		rm -f "$DBG_DIR/xray.log.1" 2>/dev/null || :
		[ -f "$DBG_DIR/xray.log" ] && : >"$DBG_DIR/xray.log" 2>/dev/null || :
		;;
	chinadns)
		rm -f "$DBG_DIR/chinadns.log.1" 2>/dev/null || :
		[ -f "$DBG_DIR/chinadns.log" ] && : >"$DBG_DIR/chinadns.log" 2>/dev/null || :
		;;
	smartdns-audit)
		rm -f /tmp/smartdns_audit.txt-* 2>/dev/null || :
		[ -f /tmp/smartdns_audit.txt ] && : > /tmp/smartdns_audit.txt 2>/dev/null || :
		;;
	smartdns-error)
		slot=$(active_slot_dir 2>/dev/null || true)
		[ -n "$slot" ] && [ -f "$slot/smart.log" ] && : >"$slot/smart.log" 2>/dev/null || :
		;;
	vnode)
		rm -f "$VNODE_DIR/events.jsonl" "$VNODE_DIR/events.jsonl.1" 2>/dev/null || :
		;;
	*)
		return 1
		;;
	esac
	return 0
}

cmd_vnode_mode() {
	local mode="$1"
	case "$mode" in
	0|1|2) ;;
	*) return 1 ;;
	esac
	dbus set ss_vnode_log_mode="$mode" >/dev/null 2>&1 || return 1
	vnode_sync_mode_file || return 1
	return 0
}

cmd_vnode_probe_event() {
	local bal_csv="$1" mode="" ts="" b="" old_ifs=""
	mode=$(vnode_read_mode)
	[ "$mode" -ge 1 ] 2>/dev/null || return 0
	mkdir -p "$VNODE_DIR" 2>/dev/null || return 0
	chmod 700 "$VNODE_DIR" 2>/dev/null || :
	ts=$(date +%s 2>/dev/null || echo 0)
	if [ -z "$bal_csv" ]; then
		printf '{"ts":%s,"bal":"*","lvl":1,"ev":"probe_now"}\n' "$ts" >>"$VNODE_DIR/events.jsonl" 2>/dev/null || :
		return 0
	fi
	old_ifs=$IFS
	IFS=,
	for b in $bal_csv; do
		case "$b" in
		''|*[!A-Za-z0-9_.-]*) continue ;;
		esac
		printf '{"ts":%s,"bal":"%s","lvl":1,"ev":"probe_now"}\n' "$ts" "$b" >>"$VNODE_DIR/events.jsonl" 2>/dev/null || :
	done
	IFS=$old_ifs
	return 0
}

run_engine_locked() {
	(
		exec 8>/var/lock/koolss.lock 9>/var/lock/fss_shunt_hot_reload.lock || exit 1
		flock -x 8 && flock -x 9 || exit 1
		/bin/sh /koolshare/ss/ss_shunt_engine.sh "$@" 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null
	)
}

cmd_enable() {
	local target="$1" level="" ttl_min="" ttl_sec=600 now=0 exp=0 iface="" logf="" gpid=""
	[ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ] || return 1
	iface=$(active_iface)
	ensure_dbg_dir || return 1

	if [ "$target" = "xray" ]; then
		level="$2"
		ttl_min="$3"
		case "$level" in info|warning) ;; *) return 1 ;; esac
		case "$ttl_min" in 5|10|15|30) ;; *) ttl_min=10 ;; esac
		ttl_sec=$((ttl_min * 60))
		logf="$DBG_DIR/xray.log"
		stop_guard xray
		rm -f "$logf.1" "$DBG_DIR/xray.state" 2>/dev/null || :
		: >"$logf" || return 1
		run_engine_locked debug-xray "$iface" "$level" "$logf" || { rm -f "$logf"; return 1; }
		now=$(uptime_sec)
		exp=$((now + ttl_sec))
		(
			trap '' HUP
			exec /bin/sh /koolshare/scripts/ss_runtime_log.sh guard xray "$exp" "$ttl_sec"
		) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
		gpid=$!
		printf 'level=%s\nexpire=%s\nttl=%s\nguard_pid=%s\n' "$level" "$exp" "$ttl_sec" "$gpid" >"$DBG_DIR/xray.state"
		return 0
	elif [ "$target" = "chinadns" ]; then
		ttl_min="$2"
		case "$ttl_min" in 5|10|15|30) ;; *) ttl_min=10 ;; esac
		ttl_sec=$((ttl_min * 60))
		logf="$DBG_DIR/chinadns.log"
		stop_guard chinadns
		rm -f "$logf.1" "$DBG_DIR/chinadns.state" 2>/dev/null || :
		: >"$logf" || return 1
		run_engine_locked debug-chinadns "$iface" on "$logf" || { rm -f "$logf"; return 1; }
		now=$(uptime_sec)
		exp=$((now + ttl_sec))
		(
			trap '' HUP
			exec /bin/sh /koolshare/scripts/ss_runtime_log.sh guard chinadns "$exp" "$ttl_sec"
		) 3<&- 4<&- 5<&- 6<&- 7<&- 8<&- 9<&- </dev/null >/dev/null 2>&1 &
		gpid=$!
		printf 'expire=%s\nttl=%s\nguard_pid=%s\n' "$exp" "$ttl_sec" "$gpid" >"$DBG_DIR/chinadns.state"
		return 0
	fi
	return 1
}

cmd_disable() {
	local target="$1" iface=""
	iface=$(active_iface)
	case "$target" in
	xray)
		stop_guard xray
		rm -f "$DBG_DIR/xray.state" 2>/dev/null || :
		if [ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ]; then
			run_engine_locked debug-xray "$iface" off || :
		fi
		rm -f "$DBG_DIR/xray.log" "$DBG_DIR/xray.log.1" 2>/dev/null || :
		return 0
		;;
	chinadns)
		stop_guard chinadns
		rm -f "$DBG_DIR/chinadns.state" 2>/dev/null || :
		if [ "$(dbus get ss_basic_enable 2>/dev/null)" = "1" ]; then
			run_engine_locked debug-chinadns "$iface" off || :
		fi
		rm -f "$DBG_DIR/chinadns.log" "$DBG_DIR/chinadns.log.1" 2>/dev/null || :
		return 0
		;;
	esac
	return 1
}

cmd_guard() {
	local target="$1" exp="$2" statef="$DBG_DIR/$1.state" logf="$DBG_DIR/$1.log" now=0 owner=""
	sleep 1
	while [ -r "$statef" ]; do
		owner=$(read_state_kv "$statef" guard_pid 2>/dev/null || true)
		[ "$owner" = "$$" ] || exit 0
		if [ "$(dbus get ss_basic_enable 2>/dev/null)" != "1" ] || [ ! -r "$HOST_ROOT/active" ]; then
			rm -f "$statef" "$logf" "$logf.1" 2>/dev/null || :
			exit 0
		fi
		rotate_if_needed "$logf"
		now=$(uptime_sec)
		if [ "$now" -ge "$exp" ]; then
			cmd_disable "$target" >/dev/null 2>&1 || :
			exit 0
		fi
		sleep 5
	done
}

rpc_reply() {
	local id="$1" val="$2"
	. /koolshare/scripts/base.sh
	ID="$id"
	http_response "$val" >/dev/null 2>&1
}

case "$1" in
status) cmd_status ;;
read) cmd_read "$2" ;;
clear) cmd_clear "$2" ;;
enable) shift; cmd_enable "$@" ;;
disable) cmd_disable "$2" ;;
guard) cmd_guard "$2" "$3" ;;
cleanup) cmd_cleanup ;;
vnode-sync-mode) vnode_sync_mode_file ;;
vnode-mode) cmd_vnode_mode "$2" ;;
vnode-probe-event) cmd_vnode_probe_event "$2" ;;
rpc-vnode-mode)
	rpc_id="$2"; shift 2
	if cmd_vnode_mode "$1"; then
		rpc_reply "$rpc_id" "$rpc_id"
	else
		rpc_reply "$rpc_id" "FSS_LOG_ERR"
		exit 1
	fi
	;;
rpc-enable)
	rpc_id="$2"; shift 2
	if cmd_enable "$@"; then
		rpc_reply "$rpc_id" "$rpc_id"
	else
		rpc_reply "$rpc_id" "FSS_LOG_ERR"
		exit 1
	fi
	;;
rpc-disable)
	rpc_id="$2"; shift 2
	if cmd_disable "$@"; then
		rpc_reply "$rpc_id" "$rpc_id"
	else
		rpc_reply "$rpc_id" "FSS_LOG_ERR"
		exit 1
	fi
	;;
rpc-clear)
	rpc_id="$2"; shift 2
	if cmd_clear "$@"; then
		rpc_reply "$rpc_id" "$rpc_id"
	else
		rpc_reply "$rpc_id" "FSS_LOG_ERR"
		exit 1
	fi
	;;
*)
	exit 1
	;;
esac
