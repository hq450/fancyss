#!/bin/sh
# Zero-side-effect shared utility library for fancyss scripts.
# No DBus reads/writes, no file I/O, no forks at source time.

[ "${FSS_COMMON_UTIL_LOADED:-0}" = "1" ] && return 0
FSS_COMMON_UTIL_LOADED=1

run() {
	env -i PATH=${PATH} "$@"
}

run_bg() {
	env -i PATH=${PATH} "$@" >/dev/null 2>&1 &
}

__timeout_run() {
	# Usage: __timeout_run <seconds> <cmd...>
	# Always uses bundled /koolshare/bin/timeout-zig (GNU semantics, returns 124 on timeout).
	local _t="$1"
	local _rc=0
	shift

	[ -z "${1}" ] && return 127

	env -i PATH="${PATH}" ${TZ:+TZ="${TZ}"} /koolshare/bin/timeout-zig -k 2 "${_t}" "$@"
	_rc=$?
	[ "${_rc}" = "137" ] && return 124
	return "${_rc}"
}

run5() {
	__timeout_run 5 "$@"
}

get_type_name() {
	case "$1" in
	0) echo "SS" ;;
	1) echo "SSR" ;;
	3) echo "V2Ray" ;;
	4) echo "Xray" ;;
	5) echo "Trojan" ;;
	6) echo "NaïveProxy" ;;
	7) echo "TUIC" ;;
	8) echo "Hysteria2" ;;
	9) echo "AnyTLS" ;;
	10) echo "Chain" ;;
	11) echo "Mieru" ;;
	*) echo "未知协议" ;;
	esac
}

# Pure-shell IPv4 validation (0 forks).
fss_valid_ip4() {
	local raw="$1" o1="" o2="" o3="" o4="" extra=""
	case "${raw}" in
	*.*.*.*)
		case "${raw}" in
		*[!0-9.]*|.*|*.|*..*) return 1 ;;
		esac
		IFS='.' read -r o1 o2 o3 o4 extra <<-EOF
		${raw}
		EOF
		[ -z "${extra}" ] && [ -n "${o1}" ] && [ -n "${o2}" ] && [ -n "${o3}" ] && [ -n "${o4}" ] &&
		[ "${o1}" -le 255 ] 2>/dev/null && [ "${o2}" -le 255 ] 2>/dev/null &&
		[ "${o3}" -le 255 ] 2>/dev/null && [ "${o4}" -le 255 ] 2>/dev/null
		return $?
		;;
	esac
	return 1
}

# Pure-shell IPv4 validation (0 forks) + POSIX-safe IPv6 validation (no PCRE \d/\s).
# Returns: 0 = IPv4, 1 = IPv6, 2 = invalid.
fss_valid_ip46() {
	local raw="$1"
	[ -n "${raw}" ] || return 2
	fss_valid_ip4 "${raw}" && return 0
	case "${raw}" in
	*:*)
		local addr="${raw%%\%*}"
		printf '%s\n' "${addr}" | awk '
			function v4(s, a, i) {
				if (split(s, a, ".") != 4) return 0
				for (i = 1; i <= 4; i++) if (a[i] !~ /^[0-9]+$/ || length(a[i]) > 3 || a[i]+0 > 255) return 0
				return 1
			}
			{
				s = $0
				if (s ~ /[^0-9A-Fa-f:.]/ || s ~ /:::/ || s ~ /::.*::/ || s ~ /^:[^:]/ || s ~ /[^:]:$/) exit 1
				shortened = (s ~ /::/)
				if (!shortened && (s ~ /^:/ || s ~ /:$/)) exit 1
				has_v4 = (index(s, ".") > 0)
				if (has_v4) {
					n = split(s, p, ":")
					if (!v4(p[n])) exit 1
					sub(/:[^:]+$/, "", s)
					if (s == "") exit 1
					s = s ":0:0"
				}
				n = split(s, a, ":")
				for (i = 1; i <= n; i++) if (a[i] != "" && (length(a[i]) > 4 || a[i] !~ /^[0-9A-Fa-f]+$/)) exit 1
				gsub(/::/, " ", s); gsub(/:/, " ", s)
				cnt = split(s, b, " ")
				if (shortened ? (cnt < 8) : (cnt == 8)) exit 0
				exit 1
			}
		' && return 1
		;;
	esac
	return 2
}

set_skin() {
	local UI_TYPE="ASUSWRT"
	local SC_SKIN=$(nvram get sc_skin)
	if [ -r /www/css/difference.css ] && grep -q "2ED9C3" /www/css/difference.css 2>/dev/null; then
		UI_TYPE="TS"
	elif [ -r /www/form_style.css ]; then
		UI_TYPE=$(awk '
			/\.tab_NW:hover\{/ { want = 2; next }
			want > 0 {
				want--
				if (/background/) {
					line = $0
					gsub(/,/, "", line)
					if (index(line, "2071044")) { ui = "ROG"; exit }
					if (index(line, "D0982C")) { ui = "TUF"; exit }
					if (index(line, "4F5B5F")) { ui = "ASUSWRT"; exit }
				}
			}
			END { print (ui != "" ? ui : "ASUSWRT") }
		' /www/form_style.css 2>/dev/null)
		[ -n "${UI_TYPE}" ] || UI_TYPE="ASUSWRT"
	fi
	if [ -z "${SC_SKIN}" -o "${SC_SKIN}" != "${UI_TYPE}" ]; then
		nvram set sc_skin="${UI_TYPE}"
		nvram commit
	fi
}

fss_dbus_set_if_diff() {
	local key="$1" val="$2" cur=""
	eval "cur=\${${key}:-}"
	if [ "${cur}" != "${val}" ]; then
		eval "${key}=\$val"
		dbus set "${key}=${val}"
	fi
}

# Lightweight cached Xray capability check (~1ms on cache hit via realpath + size:mtime).
# Prints 3 tab-separated fields: <caps>\t<version>\t<build>
#   caps = "fancyss-vnode:v2" (supports fancyss dual-track virtual nodes & event logs)
#        | "upstream"         (official/third-party or legacy Xray without fancyss-vnode:v2)
#        | "missing"          (binary missing or unexecutable)
# Exit code: 0 if fancyss-vnode:v2, non-zero otherwise.
fss_xray_probe_caps() {
	local bin="${1:-/koolshare/bin/xray}" cache="/tmp/fancyss-xray-caps.cache"
	local real="" meta="" c_real="" c_meta="" c_caps="" c_ver="" c_bld=""
	local out="" ver="" bld="" caps="upstream"
	if [ ! -x "$bin" ]; then
		printf 'missing\t\t\n'
		return 1
	fi
	real=$(readlink -f "$bin" 2>/dev/null || printf '%s' "$bin")
	meta=$(stat -c '%i:%s:%Y' "$real" 2>/dev/null || ls -liL "$real" 2>/dev/null | awk '{print $1 ":" $6 ":" $7 "-" $8 "-" $9}')
	if [ -n "$meta" ] && [ -r "$cache" ]; then
		IFS='	' read -r c_real c_meta c_caps c_ver c_bld <"$cache" 2>/dev/null || true
		if [ "$c_real" = "$real" ] && [ "$c_meta" = "$meta" ] && [ -n "$c_caps" ]; then
			printf '%s\t%s\t%s\n' "$c_caps" "$c_ver" "$c_bld"
			[ "$c_caps" = "fancyss-vnode:v2" ]
			return $?
		fi
	fi
	out=$(env -i PATH="/koolshare/bin:/bin:/sbin:/usr/bin:/usr/sbin" "$real" version 2>/dev/null || true)
	if [ -z "$out" ]; then
		printf 'missing\t\t\n'
		return 1
	fi
	ver=$(printf '%s\n' "$out" | awk 'NR==1 && $1=="Xray"{print $2; exit}')
	bld=$(printf '%s\n' "$out" | awk 'NR==1 && $1=="Xray"{for(i=3;i<NF;i++) if($i ~ /^[0-9a-f]+$/ && $(i+1) ~ /^\(go/) {print $i; exit}}')
	case "$out" in
	*'[fancyss-vnode:v2]'*) caps="fancyss-vnode:v2" ;;
	*) caps="upstream" ;;
	esac
	if [ -n "$meta" ]; then
		(umask 077; printf '%s\t%s\t%s\t%s\t%s\n' "$real" "$meta" "$caps" "$ver" "$bld" >"$cache.tmp.$$" && mv -f "$cache.tmp.$$" "$cache") 2>/dev/null || :
	fi
	printf '%s\t%s\t%s\n' "$caps" "$ver" "$bld"
	[ "$caps" = "fancyss-vnode:v2" ]
}
