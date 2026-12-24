#!/bin/sh
# Process/socket listener helpers powered by bundled static /koolshare/bin/proc-tool.
# Zero-fork Linux /proc inspection (compatible with Linux 2.6.36+).

FSS_PROC_TOOL="${FSS_PROC_TOOL:-/koolshare/bin/proc-tool}"

fss_listener_inodes() {
	"${FSS_PROC_TOOL}" inodes --proto "${1:-any}" --ports "${2:-}" --bind "${3:-any}"
}

# Print "port pid" for every proven owner in the supplied PID list ("all" or space/comma PIDs).
fss_listener_owners() {
	[ -n "$3" ] || return 1
	"${FSS_PROC_TOOL}" owners --proto "${1:-any}" --ports "${2:-}" --pids "$3" --bind "${4:-any}"
}

# Print PID of the first named binary listening on the requested port(s).
fss_named_listener() {
	"${FSS_PROC_TOOL}" named-listener --proto "${1:-any}" --ports "${2:-}" --bins "${3:-}" --bind "${4:-any}"
}

fss_socks_listener() {
	fss_named_listener tcp 23456 'v2ray xray naive tuic-client anytls-zig rss-local' local4
}

fss_pid_exe_match() {
	local pid="$1" bin="$2" argv0 cwd
	if [ -e "/proc/$pid/exe" ]; then
		[ "/proc/$pid/exe" -ef "$bin" ]
		return $?
	fi
	[ -L "/proc/$pid/exe" ] || return 1
	argv0=$(tr '\000' '\n' <"/proc/$pid/cmdline" 2>/dev/null | sed -n '1p')
	[ -n "$argv0" ] || return 1
	case "$argv0" in
	/*) [ "$argv0" -ef "$bin" ] ;;
	*)
		[ "$argv0" -ef "$bin" ] && return 0
		cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null || true)
		[ -n "$cwd" ] && [ "$cwd/$argv0" -ef "$bin" ]
		;;
	esac
}

# Only stop known plugin instances with our executable and runtime arguments.
fss_plugin_listener_process() {
	local pid="$1" name="$2" expected flag=-c args
	case "$name" in
	xray) expected=/koolshare/ss/xray.json ;;
	smartdns) expected=/tmp/smartdns_fancyss.conf ;;
	chinadns-ng) flag=-C; expected=/tmp/chinadns_ng.conf ;;
	rss-local) expected=/koolshare/ss/ssr.json ;;
	tuic-client) expected=/koolshare/ss/tuic.json ;;
	anytls-zig) flag=--password-file; expected=/tmp/anytls_pass ;;
	ipt2socks) expected="" ;;
	naive) expected=/proc/self/fd/0 ;;
	*) return 1 ;;
	esac
	[ "$pid" -gt 1 ] && fss_pid_exe_match "$pid" "/koolshare/bin/$name" || return 1
	args=$(tr '\000' '\n' <"/proc/$pid/cmdline") || return 1
	if [ "$name" = ipt2socks ]; then
		[ "$(printf '%s\n' "$args" | sed '1d' | tr '\n' ' ')" = "-p 23456 -l 3333 -b 0.0.0.0 -B :: -n 10000 -R " ]
	elif [ "$name" = naive ]; then
		[ "$(printf '%s\n' "$args" | sed '1d' | tr '\n' ' ')" = "/proc/self/fd/0 " ]
	else
		printf '%s\n' "$args" | awk -v flag="$flag" -v path="$expected" '
			prev==flag && $0==path {ok=1} {prev=$0} END {exit !ok}'
	fi
}
