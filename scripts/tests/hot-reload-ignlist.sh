#!/bin/sh
# Regression test for B4: hot_ensure_ignlist_ips must handle IPv6 return code 1 from fss_valid_ip46,
# track only newly-added entries, preserve pre-existing shared entries, and roll back on failure.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
UTIL_SH="$REPO_ROOT/fancyss/scripts/ss_common_util.sh"
HOT_SH="$REPO_ROOT/fancyss/scripts/ss_shunt_hot_reload.sh"

for f in "$UTIL_SH" "$HOT_SH"; do
	sh -n "$f"
	if command -v busybox >/dev/null 2>&1; then
		busybox sh -n "$f"
	fi
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

awk '
	/^hot_ensure_ignlist_ips\(\)/ { on = 1 }
	/^hot_prune_single_mode_old_outbounds\(\)/ { on = 0 }
	on { print }
' "$HOT_SH" > "$TMP/ign_funcs.sh"

(
	# shellcheck source=/dev/null
	. "$UTIL_SH"
	# shellcheck source=/dev/null
	. "$TMP/ign_funcs.sh"

	HOT_WORK="$TMP/work"
	mkdir -p "$HOT_WORK"
	SET_DIR="$TMP/sets"
	mkdir -p "$SET_DIR"
	# Pre-populate shared entry 198.51.100.1 in ignlist and 2001:db8::99 in ignlist6
	printf '198.51.100.1\n' > "$SET_DIR/ignlist"
	printf '2001:db8::99\n' > "$SET_DIR/ignlist6"
	: > "$TMP/ipset.ops"

	ipset() {
		local flag="" cmd="" setname="" addr=""
		if [ "$1" = "-!" ]; then flag="-!"; shift; fi
		cmd="$1"; setname="$2"; addr="$3"
		case "$cmd" in
		test)
			grep -Fxq "$addr" "$SET_DIR/$setname" 2>/dev/null ;;
		add)
			printf 'ADD %s %s\n' "$setname" "$addr" >> "$TMP/ipset.ops"
			grep -Fxq "$addr" "$SET_DIR/$setname" 2>/dev/null || printf '%s\n' "$addr" >> "$SET_DIR/$setname"
			return 0 ;;
		del)
			printf 'DEL %s %s\n' "$setname" "$addr" >> "$TMP/ipset.ops"
			grep -Fxv "$addr" "$SET_DIR/$setname" > "$SET_DIR/$setname.tmp" 2>/dev/null || true
			mv -f "$SET_DIR/$setname.tmp" "$SET_DIR/$setname"
			return 0 ;;
		esac
	}

	cat > "$HOT_WORK/next.json" <<'JSON'
{
  "outbounds": [
    {"tag": "proxy1", "settings": {"vnext": [{"address": "192.0.2.9"}]}},
    {"tag": "proxy2", "settings": {"servers": [{"address": "2001:db8::1"}]}},
    {"tag": "proxy3", "settings": {"address": "198.51.100.1"}},
    {"tag": "proxy4", "settings": {"address": "[2001:db8::99]"}},
    {"tag": "proxy5", "settings": {"address": "127.0.0.1"}}
  ]
}
JSON
	printf '1\n2\n3\n4\n5\n' > "$HOT_WORK/wanted.ids"

	hot_ensure_ignlist_ips

	# Both new IPv4 (192.0.2.9) and new IPv6 (2001:db8::1) MUST be added!
	grep -Fxq "192.0.2.9" "$SET_DIR/ignlist" || fail "IPv4 192.0.2.9 not added to ignlist"
	grep -Fxq "2001:db8::1" "$SET_DIR/ignlist6" || fail "IPv6 2001:db8::1 not added to ignlist6"
	# Pre-existing shared entries must NOT be recorded in added.ignlist
	grep -Fq "198.51.100.1" "$HOT_WORK/added.ignlist" && fail "shared IPv4 recorded for rollback"
	grep -Fq "2001:db8::99" "$HOT_WORK/added.ignlist" && fail "shared IPv6 recorded for rollback"
	# Rollback must remove ONLY the newly added IPv4 & IPv6 entries and keep shared entries!
	hot_rollback_ignlist_ips
	grep -Fxq "192.0.2.9" "$SET_DIR/ignlist" && fail "IPv4 192.0.2.9 leaked after rollback"
	grep -Fxq "2001:db8::1" "$SET_DIR/ignlist6" && fail "IPv6 2001:db8::1 leaked after rollback"
	grep -Fxq "198.51.100.1" "$SET_DIR/ignlist" || fail "shared IPv4 lost on rollback"
	grep -Fxq "2001:db8::99" "$SET_DIR/ignlist6" || fail "shared IPv6 lost on rollback"
	[ ! -f "$HOT_WORK/added.ignlist" ] || fail "added.ignlist not cleaned"
)

echo "hot-reload-ignlist.sh passed all B4 IPv4/IPv6 addition & rollback checks."
