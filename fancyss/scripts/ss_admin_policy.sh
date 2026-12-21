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
	1:shunt-host|1:shunt-monitor|1:wan-dns|1:wan-dns-slots|1:rule-summary|1:history-foreign-file|1:history-china-file|1:ping|1:status|1:status-native|1:status-cache|1:process|1:shunt|1:smartdns-cache|1:chinadns-cache|1:log-plugin|1:log-subscribe|1:history-foreign|1:history-china|1:test-cache|1:test-backup|1:test-live) return 0 ;;
	2:apply-result|2:apply-log|2:apply-stream) fss_admin_uint "$2" && [ "${#2}" -le 8 ] ;;
	2:shunt-preset-refs) fss_admin_profile "$2" ;;
	2:shunt-node-refs|2:test-node) fss_admin_node "$2" ;;
	2:log-import) fss_admin_token "$2" ;;
	*) return 1 ;;
	esac
}
fss_admin_control_allowed() {
	case "$#:$1" in
	1:start|1:start_shunt_hot|1:restart|1:stop|1:ack-heartbeat|1:test-auto|1:test-warm|1:node-direct-refresh|1:test-start|1:test-stop|1:test-close|1:test-clear|1:smartdns-cache-save|1:smartdns-cache-flush|1:smartdns-cache-snapshot|1:smartdns-custom-save|1:smartdns-dns-apply|1:chinadns-cache-save|1:chinadns-cache-flush) return 0 ;;
	2:chinadns-cache-remove) fss_admin_domain "$2" ;;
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
	loadProfiles|planChanges|saveProfiles|discardDraft|applyChanges|getApplyStatus|readPreset|savePreset|deletePreset) return 0 ;;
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
