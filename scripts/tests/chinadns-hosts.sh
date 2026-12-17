#!/usr/bin/env bash
# Run the unified runtime hosts preparation (used by ChinaDNS-NG and SmartDNS) in a disposable directory.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
startup=${1:-"$repo/fancyss/ss/ssconfig.sh"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Verify both ChinaDNS-NG and SmartDNS point to /tmp/etc/fss_hosts.
chng_hosts=$(awk '/^chinadns_generate_runtime_conf\(\)/ { active=1 }
                  active && $1 == "hosts" { print $2 }
                  /^}/ { active=0 }' "$repo/fancyss/scripts/ss_dns_chinadns.sh")
[[ "$chng_hosts" == /tmp/etc/fss_hosts ]]
grep -Fq 'hosts-file /tmp/etc/fss_hosts' "$repo/fancyss/scripts/ss_dns_smartdns.sh"

# Extract the production generate_runtime_hosts_file() intact, relocating only /etc and /tmp/etc prefixes.
sed -n '/^generate_runtime_hosts_file() {/,/^}/p' "$startup" |
    sed -E 's@(^|[[:space:]"])/(tmp/etc|etc)/@\1./\2/@g' > "$tmp/hosts_fn.sh"

cd "$tmp"
mkdir -p tmp/etc etc

printf '%s\n' \
    '# comment line' \
    '' \
    '192.0.2.10 camera.' \
    $'192.0.2.20 desk.home.test.\tprinter.   keep.home.test' \
    $'2001:db8::30 store.home.test.\told.home.test\tlast.home.test.' \
    $'192.0.2.40 host.home.test\talias.home.test' \
    '0.0.0.0 ignored.example' > input
cp input tmp/etc/hosts

printf '%s\n' '192.0.2.50 router.asus.com.' > tmp/etc/extra_hosts
cat > tmp/etc/dnsmasq.conf <<'EOF'
addn-hosts=./tmp/etc/extra_hosts
address=/findasus.local/192.0.2.1
address=/blocked.example/0.0.0.0
EOF

printf '%s\n' \
    '192.0.2.10 camera' \
    '192.0.2.20 desk.home.test printer keep.home.test' \
    '2001:db8::30 store.home.test old.home.test last.home.test' \
    '192.0.2.40 host.home.test alias.home.test' \
    '192.0.2.50 router.asus.com' \
    '192.0.2.1 findasus.local' > expected

sh -eu -c '. ./hosts_fn.sh; generate_runtime_hosts_file "./tmp/etc/fss_hosts"'
cmp input tmp/etc/hosts
diff -u expected "./tmp/etc/fss_hosts"
if command -v busybox >/dev/null; then
    rm -f "./tmp/etc/fss_hosts"
    busybox ash -eu -c '. ./hosts_fn.sh; generate_runtime_hosts_file "./tmp/etc/fss_hosts"'
    diff -u expected "./tmp/etc/fss_hosts"
fi
echo 'ChinaDNS-NG & SmartDNS runtime hosts preparation passed'
