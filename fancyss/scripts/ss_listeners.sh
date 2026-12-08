#!/bin/sh
# Match the local port and kernel socket inode before consulting process FDs.
# Port lists may be separated by spaces or | (the SmartDNS startup check).
fss_listener_inodes() {
	local protocol="$1" ports="$2" bind="${3:-any}" tables table
	case "$protocol" in
	tcp4) tables=tcp ;; tcp6) tables=tcp6 ;; tcp) tables="tcp tcp6" ;;
	udp4) tables=udp ;; udp6) tables=udp6 ;; udp) tables="udp udp6" ;;
	any) tables="tcp tcp6 udp udp6" ;; *) return 1 ;;
	esac
	set --
	for table in $tables; do
		[ ! -r "/proc/net/$table" ] || set -- "$@" "/proc/net/$table"
	done
	[ "$#" -gt 0 ] || return 1
	LC_ALL=C awk -v ports="$ports" -v bind="$bind" '
		BEGIN {
			n=split(ports,p,/[ |]+/)
			for(i=1;i<=n;i++) if(p[i]~/^[0-9]+$/ && p[i]+0>0 && p[i]+0<=65535)
				want[sprintf("%04X",p[i]+0)]=p[i]+0
		}
		FNR==1 || $10 !~ /^[1-9][0-9]*$/ {next}
		FILENAME ~ /tcp6?$/ && $4!="0A" {next}
		FILENAME ~ /udp6?$/ && ($4!="07" || $3 !~ /:0000$/) {next}
		{
			split($2,a,":")
			if (!(a[2] in want)) next
			if (bind=="local4") {
				key=(FILENAME ~ /tcp/ ? "tcp" : "udp") a[2]
				# A separate IPv4 listener takes precedence over an IPv6 wildcard.
				if (a[1]=="00000000000000000000000000000000") {
					wild[$10]=key; wildport[$10]=want[a[2]]; next
				}
				if(a[1]!="0100007F" && a[1]!="00000000" && a[1]!="0000000000000000FFFF00000100007F") next
				local4[key]=1
			}
			print want[a[2]],$10
		}
		END {
			for (inode in wild) if (!(wild[inode] in local4)) print wildport[inode],inode
		}' "$@"
}

# Print "port pid" for every proven owner in the supplied PID list.
fss_listener_owners() {
	local sockets pid dir pids="$3"
	[ -n "$pids" ] || return 1
	sockets=$(fss_listener_inodes "$1" "$2" "${4:-any}") || return 1
	[ -n "$sockets" ] || return 1
	{
		if [ "$pids" = all ]; then
			set -- /proc/[0-9]*/fd
		else
			set --
			for pid in $pids; do
				case "$pid" in ''|*[!0-9]*) continue ;; esac
				set -- "$@" "/proc/$pid/fd"
			done
		fi
		for dir do
			pid=${dir%/fd}
			printf 'PID %s\n' "${pid##*/}"
			ls -l "$dir/" 2>/dev/null
		done
	} | awk -v sockets="$sockets" '
		BEGIN {
			n=split(sockets,rows,"\n")
			for(i=1;i<=n;i++) {split(rows[i],a," "); port["socket:[" a[2] "]"]=a[1]}
		}
		$1=="PID" {pid=$2; next}
		$NF in port && $(NF-1)=="->" {
			p=port[$NF]
			if (!seen[p,pid]++) {print p,pid; found=1}
		}
		END {exit !found}'
}

# Names are literal binary names. Empty output and a failure status mean no
# matching listener, even if the requested binary is running on another port.
fss_named_listener() {
	local owners port pid name
	owners=$(fss_listener_owners "$1" "$2" "$(pidof $3 2>/dev/null)" "${4:-any}") || return 1
	while read -r port pid; do
		IFS= read -r name <"/proc/$pid/comm" 2>/dev/null || continue
		case " $3 " in *" $name "*) printf '%s\n' "$pid"; return 0 ;; esac
	done <<-PIDS
	$owners
	PIDS
	return 1
}

fss_socks_listener() {
	fss_named_listener tcp 23456 'v2ray xray naive tuic-client anytls-zig rss-local' local4
}

# Only stop known plugin instances with our executable and runtime arguments.
fss_plugin_listener_process() {
	local pid="$1" name="$2" expected flag=-c args
	case "$name" in
	xray) expected=/koolshare/ss/xray.json ;;
	smartdns) expected=/tmp/smartdns_fancyss.conf ;;
	chinadns-ng) flag=-C; expected=/tmp/chinadns_ng.conf ;;
	rss-redir|rss-local) expected=/koolshare/ss/ssr.json ;;
	tuic-client) expected=/koolshare/ss/tuic.json ;;
	anytls-zig) flag=--password-file; expected=/tmp/anytls_pass ;;
	ipt2socks) expected="" ;;
	naive) expected=/proc/self/fd/0 ;;
	*) return 1 ;;
	esac
	# Compare the executable itself: symlinks, bind mounts and chroots can
	# give the same file different pathnames.
	[ "$pid" -gt 1 ] && [ "/proc/$pid/exe" -ef "/koolshare/bin/$name" ] || return 1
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
