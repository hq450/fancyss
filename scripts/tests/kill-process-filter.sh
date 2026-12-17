#!/bin/sh
# Regression test for A6: kill_process / stop_dns_process must match only
# exact fancyss-managed executables and never hit argument mentions or unrelated instances.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
SSCONFIG="$REPO_ROOT/fancyss/ss/ssconfig.sh"

# Syntax check first
sh -n "$SSCONFIG"
if command -v busybox >/dev/null 2>&1; then
	busybox sh -n "$SSCONFIG"
fi

# Extract helper functions from ssconfig.sh
TMP_FUNCS="$(mktemp)"
trap 'rm -f "$TMP_FUNCS"' EXIT
awk '
	/^fss_proc_start_time\(\)/ { on = 1 }
	/^kill_process\(\)/ { on = 0 }
	on { print }
' "$SSCONFIG" > "$TMP_FUNCS"

# shellcheck source=/dev/null
. "$TMP_FUNCS"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

assert_eq() {
	local label="$1" got="$2" want="$3"
	[ "$got" = "$want" ] || fail "$label: got='$got' want='$want'"
}

# 1. Audit A6 exact reproduction + independent instances + genuine fancyss daemons (BusyBox ps w header)
PS_BB='  PID USER       VSZ STAT COMMAND
  101 admin    51200 S    /koolshare/bin/xray run -c /koolshare/ss/xray.json
  102 admin     1500 S    sh /tmp/watchdog.sh xray
  103 admin     1500 S    sha256sum /koolshare/bin/xray
  104 admin     1500 S    sh /tmp/some_script.sh smartdns
  105 admin    51200 S    /opt/bin/xray run -c /opt/etc/xray.json
  106 admin    51200 S    /koolshare/bin/xray run -c /tmp/wt_999/xray.json
  107 admin     4200 S    smartdns -c /tmp/smartdns_fancyss.conf
  108 admin     4200 S    /opt/bin/smartdns -c /opt/etc/smartdns.conf
  109 admin     4200 S    smartdns -f -p - -c /tmp/smartdns_airport_sidecar_1.conf
  110 admin     3000 S    chinadns-ng -C /tmp/chinadns_ng.conf
  111 admin     3000 S    /opt/bin/chinadns-ng -C /opt/etc/chinadns.conf
  112 admin     1200 S    /koolshare/bin/haveged -w 1024
  113 admin     1200 S    sha256sum /koolshare/bin/haveged
  114 admin     1800 S    ipt2socks -p 23456 -l 3333 -b 0.0.0.0 -B :: -n 10000 -R
  115 admin     1800 S    /opt/bin/ipt2socks -p 1080 -l 1081
  116 admin     2000 S    rss-local -b 127.0.0.1 -l 23456 -c /koolshare/ss/ssr.json -u -f /var/run/ssrlocal.pid
  117 admin     2000 S    rss-local -b 127.0.0.1 -l 20001 -c /var/run/fss_shunt_sidecars/ssr_1.json
  118 admin     2000 S    /koolshare/bin/anytls-zig -server 1.2.3.4:443 --password-file /tmp/anytls_pass -l 127.0.0.1:23456 --verify
  119 admin     2000 S    /koolshare/bin/anytls-zig -c /tmp/anytls_shunt.json
  120 admin     2000 S    /opt/bin/anytls-zig -c /opt/etc/anytls.json
  121 admin     1600 S    obfs-local -s 1.2.3.4 -p 443 -l 12345 --obfs tls -f /var/run/obfs_local.pid
  122 admin     1600 S    /var/run/fancyss-shunt-hot/shunt-obfs -s 1.2.3.4 -p 443 -l 12346 --obfs tls
  123 admin     1600 S    /opt/bin/obfs-local -s 5.6.7.8 -p 443 -l 1080 --obfs tls
  124 admin     1500 S    tuic-client -c /koolshare/ss/tuic.json
  125 admin     1500 S    /opt/bin/tuic-client -c /opt/etc/tuic.json
  126 admin     1500 S    naive /proc/self/fd/0
  127 admin     1500 S    /opt/bin/naive /opt/etc/naive.json
  128 admin        0 SW   [xray]
'

eval "$(fss_collect_managed_pids "$PS_BB")"
assert_eq "p_xray" "$p_xray" " 101"
assert_eq "p_sdns" "$p_sdns" " 107 109"
assert_eq "p_chng" "$p_chng" " 110"
assert_eq "p_haveged" "$p_haveged" " 112"
assert_eq "p_ipt2socks" "$p_ipt2socks" " 114"
assert_eq "p_ssrlocal" "$p_ssrlocal" " 116"
assert_eq "p_ssrshunt" "$p_ssrshunt" " 117"
assert_eq "p_anytls" "$p_anytls" " 118 119"
assert_eq "p_obfs" "$p_obfs" " 121 122"
assert_eq "p_tuic" "$p_tuic" " 124"
assert_eq "p_naive" "$p_naive" " 126"

# 2. Headerless snapshot (default 5-column BusyBox layout)
PS_NOHDR='  201 admin 51200 S /koolshare/bin/xray run -c /koolshare/ss/xray.json
  202 admin  1500 S sh /tmp/watchdog.sh xray'
eval "$(fss_collect_managed_pids "$PS_NOHDR")"
assert_eq "headerless p_xray" "$p_xray" " 201"

# 3. 4-column header (PID USER STAT COMMAND)
PS_4COL='  PID USER STAT COMMAND
  301 admin S /koolshare/bin/xray run -c /koolshare/ss/xray.json
  302 admin S sh /tmp/watchdog.sh xray'
eval "$(fss_collect_managed_pids "$PS_4COL")"
assert_eq "4-col p_xray" "$p_xray" " 301"

echo "kill-process-filter.sh passed: exact executable + fancyss ownership filtering verified."
