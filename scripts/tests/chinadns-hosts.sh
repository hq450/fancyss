#!/usr/bin/env bash
# Run the startup script's hosts preparation in a disposable directory.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
script=${1:-"$repo/fancyss/ss/ssconfig.sh"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Keep the packaged sed expressions intact and relocate only absolute file paths.
awk '/^start_chinadns_ng\(\)/ { active=1 }
     active && /^[[:space:]]*# for hosts file$/ { copy=1; next }
     copy && /^[[:space:]]*cat >>/ { exit }
     copy { print }
     /^}/ { active=0 }' "$script" |
    sed -E 's@(^|[[:space:]])/(tmp/etc|etc)/@\1./\2/@g' > "$tmp/prepare.sh"
hosts_path=$(awk '/^start_chinadns_ng\(\)/ { active=1 }
                 active && $1 == "hosts" { print $2 }
                 /^}/ { active=0 }' "$script")
[[ "$hosts_path" == /tmp/etc/chng_hosts ]]

cd "$tmp"
mkdir -p tmp/etc etc
printf '%s\n' \
    '192.0.2.10 camera.' \
    $'192.0.2.20 desk.home.test.\tprinter.   keep.home.test' \
    $'2001:db8::30 store.home.test.\told.home.test\tlast.home.test.' \
    $'192.0.2.40 host.home.test\talias.home.test' > input
printf '%s\n' \
    '192.0.2.10 camera' \
    '192.0.2.20 desk.home.test printer   keep.home.test' \
    $'2001:db8::30 store.home.test old.home.test\tlast.home.test' \
    $'192.0.2.40 host.home.test\talias.home.test' > expected
cp input tmp/etc/hosts
sh -e prepare.sh
cmp input tmp/etc/hosts
diff -u expected ".${hosts_path}"
echo 'ChinaDNS-NG hosts preparation passed'
