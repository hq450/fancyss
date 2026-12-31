#!/bin/sh
# No DBus reads or writes at source time. Shared by the browser RPC and WS reader.
fss_admin_uint() {
	case "$1" in ''|*[!0-9]*) return 1 ;; esac
	[ "${#1}" -le 10 ]
}
fss_admin_random() {
	local token
	if type hexdump >/dev/null 2>&1; then
		token=$(hexdump -n 16 -e '16/1 "%02x"' /dev/urandom) || return 1
	else
		token=$(openssl rand -hex 16) || return 1
	fi
	fss_admin_token "$token" && printf '%s\n' "$token"
}
fss_admin_node() {
	fss_admin_uint "$1" || return 1
	case "$1" in 0*) return 1 ;; esac
}
# Shared by RPC admission and the worker. Keep expansion bounded even for
# a short string of repeated ranges. See encode_node_id_spec in the UI.
fss_admin_node_spec() {
	local spec="$1"
	[ -n "$spec" ] && [ "${#spec}" -le 65535 ] || return 1
	case "$spec" in *[!0-9.-]*) return 1 ;; esac
	awk -v spec="$spec" -v mode="${2:-}" '
		BEGIN {
			n = split(spec, parts, /[.]/)
			for (i = 1; i <= n; i++) {
				if (parts[i] !~ /^[1-9][0-9]*(-[1-9][0-9]*)?$/) exit 1
				m = split(parts[i], r, "-")
				if (length(r[1]) > 10 || length(r[m]) > 10) exit 1
				s = r[1] + 0; e = r[m] + 0
				if (s > e || e - s > 2000) exit 1
				total += e - s + 1
				if (total > 20000) exit 1
				if (mode == "expand") {
					for (k = s; k <= e; k++) {
						id = sprintf("%.0f", k)
						if (!(id in seen)) { seen[id] = 1; print id }
					}
				}
			}
		}
	'
}
fss_admin_token() {
	[ "${#1}" = 32 ] || return 1
	case "$1" in *[!0123456789abcdef]*) return 1 ;; esac
}
fss_admin_profile() {
	case "$1" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac
	[ "${#1}" -le 128 ]
}
fss_admin_domain() {
	case "$1" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
	[ "${#1}" -le 253 ]
}

fss_admin_view_allowed() {
	case "$#:$1" in
	1:rpc|1:dbus-bundle|1:dbus-fss|1:shunt-host|1:shunt-monitor|1:lan-clients|1:lan-clients-refresh|1:tailscale-peers|1:tailscale-peers-refresh|1:wan-dns|1:wan-dns-slots|1:airport-dns|1:rule-summary|1:update-check|1:update-check-refresh|1:ping|1:status|1:status-native|1:status-cache|1:process|1:process-lite|1:process-net|1:process-probe|1:shunt|1:smartdns-cache|1:chinadns-cache|1:log-plugin|1:log-subscribe|1:log-runtime-status|1:log-xray|1:log-chinadns|1:log-smartdns-audit|1:log-smartdns-error|1:log-vnode|1:test-cache|1:test-backup|1:test-live) return 0 ;;
	2:dbus-bundle|2:dbus-fss) [ "$2" = gz ] ;;
	2:dbus-get) case "$2" in ss|fss_data|fss_node|ss_subprof_) return 0 ;; *) return 1 ;; esac ;;
	3:dbus-get) [ "$3" = gz ] && case "$2" in ss|fss_data|fss_node|ss_subprof_) return 0 ;; *) return 1 ;; esac ;;
	2:apply-result|2:apply-log|2:apply-stream) fss_admin_uint "$2" && [ "${#2}" -le 8 ] ;;
	2:shunt-preset-refs) fss_admin_profile "$2" ;;
	2:shunt-node-refs|2:test-node) fss_admin_node "$2" ;;
	2:log-import) fss_admin_token "$2" ;;
	2:log-dns) case "$2" in 1|2|3|4|5|6) return 0 ;; *) return 1 ;; esac ;;
	*) return 1 ;;
	esac
}
fss_admin_control_allowed() {
	case "$#:$1" in
	1:start|1:restart|1:stop|1:ack-heartbeat|1:status-settings|1:update-settings|1:test-auto|1:test-warm|1:node-direct-refresh|1:test-start|1:test-stop|1:test-close|1:test-clear|1:smartdns-cache-save|1:smartdns-cache-flush|1:smartdns-cache-snapshot|1:smartdns-custom-save|1:smartdns-dns-apply|1:chinadns-cache-save|1:chinadns-cache-flush|1:router-proxy-save|1:sniff-exclude-save|1:local-socks-save|1:subprof-save|1:subprof-delete|1:node-save|1:ui-pref-save|1:node-order-save) return 0 ;;
	2:node-save) fss_admin_node_spec "$2" ;;
	2:node-cache-prune) fss_admin_node "$2" ;;
	3:validate-chain) fss_admin_node "$2" && fss_admin_node "$3" ;;
	2:conf-action) case "$2" in 1|2|3|4|8|10|11|12|migrate_schema2) return 0 ;; *) return 1 ;; esac ;;
	2:dismiss-notice) case "$2" in migration|reference) return 0 ;; *) return 1 ;; esac ;;
	2:plugin-update) case "$2" in update|update-stable|update-prerelease) return 0 ;; *) return 1 ;; esac ;;
	2:rule-update) case "$2" in 1|2) return 0 ;; *) return 1 ;; esac ;;
	2:xray-update) [ "$2" = 2 ] ;;
	2:reboot-job) [ "$2" = 1 ] ;;
	2:dns-test) case "$2" in 1|2|3|4|5|6) return 0 ;; *) return 1 ;; esac ;;
	3:dns-test) [ "$2" = 6 ] && fss_admin_domain "$3" ;;
	4:dns-test) [ "$2" = 6 ] && fss_admin_domain "$3" && case "$4" in preset|custom) return 0 ;; *) return 1 ;; esac ;;
	2:chinadns-cache-remove) fss_admin_domain "$2" ;;
	4:runtime-log-enable)
		[ "$2" = xray ] && case "$3:$4" in info:5|info:10|info:15|info:30|warning:5|warning:10|warning:15|warning:30) return 0 ;; *) return 1 ;; esac ;;
	3:runtime-log-enable)
		[ "$2" = chinadns ] && case "$3" in 5|10|15|30) return 0 ;; *) return 1 ;; esac ;;
	2:runtime-log-disable)
		case "$2" in xray|chinadns) return 0 ;; *) return 1 ;; esac ;;
	2:runtime-log-clear)
		case "$2" in xray|chinadns|smartdns-audit|smartdns-error|vnode) return 0 ;; *) return 1 ;; esac ;;
	2:runtime-vnode-log-mode)
		case "$2" in 0|1|2) return 0 ;; *) return 1 ;; esac ;;
	2:test-settings) case "$2" in 0|1|2|3) return 0 ;; *) return 1 ;; esac ;;
	3:shunt-delete) fss_admin_node "$2" && fss_admin_profile "$3" ;;
	2:test-single) fss_admin_node "$2" ;;
	2:test-group) [ "${#2}" -le 2048 ] && fss_admin_node_spec "$2" ;;
	2:subscribe) case "$2" in 0|1|2|3|4) return 0 ;; *) return 1 ;; esac ;;
	3:subscribe)
		case "$2" in
		3) fss_admin_profile "$3" ;;
		5) fss_admin_token "$3" ;;
		*) return 1 ;;
		esac ;;
	*) return 1 ;;
	esac
}
fss_admin_form_allowed() {
	case "$1" in
	test-group) [ "$#" = 1 ] ;;
	start|stop|subscribe|status-settings|update-settings|test-settings|smartdns-cache-save|smartdns-custom-save|smartdns-dns-apply|chinadns-cache-save|router-proxy-save|sniff-exclude-save|local-socks-save|conf-action|dismiss-notice|rule-update|reboot-job|subprof-save|subprof-delete|node-save|ui-pref-save|node-order-save)
		fss_admin_control_allowed "$@" ;;
	*) return 1 ;;
	esac
}

fss_admin_reject_rpc() {
	. /koolshare/scripts/base.sh
	ID=$1
	http_response FSS_DENIED >/dev/null
	return 1
}
fss_admin_known_node() {
	fss_admin_node "$1" || return 1
	[ -n "$(dbus get "fss_node_$1" 2>/dev/null)" ] && return 0
	[ "$(dbus get fss_data_schema 2>/dev/null)" = "2" ] && return 1
	(
		. /koolshare/scripts/ss_node_common.sh
		fss_node_id_exists "$1"
	)
}

# Never add these to read/run/form_allowed. A new upload must pass two
# independent, same-origin firmware grants, even on a previously used socket.
fss_profile_method() {
	case "$1" in
	loadProfiles|planChanges|saveProfiles|discardDraft|applyChanges|getApplyStatus|readPreset|savePreset|deletePreset|overrideGroup|probeGroups) return 0 ;;
	*) return 1 ;;
	esac
}
fss_profile_hash() {
	[ "${#1}" = 64 ] || return 1
	case "$1" in *[!0-9a-f]*) return 1 ;; esac
}
fss_profile_id() {
	case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
	[ "${#1}" -le 64 ]
}

# Verified WS session markers live only in root-owned 0700 tmpfs and are
# created exclusively by ss_admin.sh behind firmware httpd authentication.
# Every reuse checks REMOTE_ADDR, live ASUS login_ip_str and http_autologout.
fss_ws_session_root=${FSS_WS_SESSION_ROOT:-/var/run/fancyss-ws}
fss_ws_remote_addr() {
	local ip="${REMOTE_ADDR:-}"
	ip=${ip#::ffff:}
	case "$ip" in ''|*[!0-9a-fA-F.:]*) return 1 ;; esac
	[ "${#ip}" -le 64 ] || return 1
	printf '%s\n' "$ip"
}
fss_ws_cookie_session() {
	local tool="${1:-/koolshare/bin/node-tool}" cookie=";${HTTP_COOKIE:-}" hash
	case "$cookie" in
	*"; asus_token="*) cookie=${cookie#*; asus_token=} ;;
	*";asus_token="*) cookie=${cookie#*;asus_token=} ;;
	*) return 1 ;;
	esac
	cookie=${cookie%%;*}
	[ -n "$cookie" ] && [ "${#cookie}" -le 256 ] || return 1
	hash=$(printf '%s' "$cookie" | "$tool" shunt-digest --stdin) || return 1
	unset cookie
	fss_profile_hash "$hash" && printf '%s\n' "$hash"
}
fss_ws_session_ttl() {
	local m=""
	if type nvram >/dev/null 2>&1; then
		m=$(nvram get http_autologout 2>/dev/null)
	fi
	case "$m" in
	''|0|*[!0-9]*) echo 86400 ;;
	*)
		if [ "$m" -gt 1440 ]; then echo 86400
		else echo $((m * 60))
		fi ;;
	esac
}
fss_ws_session_issue() (
	local session="$1" addr="$2" now rest f root="$fss_ws_session_root"
	fss_profile_hash "$session" || exit 1
	case "$addr" in ''|*[!0-9a-fA-F.:]*) exit 1 ;; esac
	[ "${#addr}" -le 64 ] || exit 1
	umask 077
	mkdir -p "$root" && [ ! -L "$root" ] &&
		[ "$(ls -nd "$root" | awk '{print $1 ":" $3}')" = "drwx------:0" ] || exit 1
	read -r now rest </proc/uptime || exit 1
	now=${now%%.*}
	fss_admin_uint "$now" || exit 1
	if type nvram >/dev/null 2>&1; then
		set +f
		for f in "$root"/sess-*; do
			[ -e "$f" ] || continue
			[ "$f" = "$root/sess-$session" ] || rm -f "$f" 2>/dev/null || :
		done
		set -f
	fi
	printf '%s %s\n' "$addr" "$now" >"$root/sess-$session.tmp.$$" &&
		mv -f "$root/sess-$session.tmp.$$" "$root/sess-$session"
)
fss_ws_session_valid() {
	local session="$1" addr="$2" root="$fss_ws_session_root"
	local file="$root/sess-$session" s_addr s_ts now rest ttl live_ip
	fss_profile_hash "$session" || return 1
	case "$addr" in ''|*[!0-9a-fA-F.:]*) return 1 ;; esac
	[ -d "$root" ] && [ ! -L "$root" ] &&
		[ "$(ls -nd "$root" | awk '{print $1 ":" $3}')" = "drwx------:0" ] || return 1
	[ -f "$file" ] && [ ! -L "$file" ] || return 1
	read -r s_addr s_ts <"$file" || return 1
	[ "$s_addr" = "$addr" ] && fss_admin_uint "$s_ts" || return 1
	if type nvram >/dev/null 2>&1; then
		live_ip=$(nvram get login_ip_str 2>/dev/null)
		if [ -z "$live_ip" ] || [ "$live_ip" != "$addr" ]; then
			rm -f "$file" 2>/dev/null || :
			return 1
		fi
	fi
	read -r now rest </proc/uptime || return 1
	now=${now%%.*}
	fss_admin_uint "$now" && [ "$now" -ge "$s_ts" ] || return 1
	ttl=$(fss_ws_session_ttl)
	if [ "$((now - s_ts))" -ge "$ttl" ]; then
		rm -f "$file" 2>/dev/null || :
		return 1
	fi
	if [ "$((now - s_ts))" -ge 60 ]; then
		(umask 077; printf '%s %s\n' "$addr" "$now" >"$file.tmp.$$" && mv -f "$file.tmp.$$" "$file") 2>/dev/null || :
	fi
	return 0
}
