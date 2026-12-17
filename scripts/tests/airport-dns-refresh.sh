#!/usr/bin/env bash
# Exercise the DNS file lifecycle after the subscription catalog has been synchronized.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
startup=$(realpath "${1:-"$repo/fancyss/ss/ssconfig.sh"}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
source "$repo/fancyss/scripts/ss_common_util.sh"
source "$repo/fancyss/scripts/ss_base_dns.sh"
sed -n '/^refresh_node_direct_domain_file() {/,/^}/p' "$startup" > refresh.sh
sed -n '/^fss_sync_node_direct_runtime() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh" >> refresh.sh
source refresh.sh
FSS_AIRPORT_SPECIAL_INDEX_FILE="$tmp/active"
FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE="$tmp/catalog"
FSS_NODE_DIRECT_CACHE_FILE="$tmp/all"
FSS_NODE_DIRECT_RUNTIME_DIR="$tmp"
FSS_NODE_DIRECT_RUNTIME_FILE="$tmp/ss_node_domains.txt"
FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="$tmp/ss_node_domains_other.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="$tmp/ss_node_domains_airport.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="$tmp/ss_node_domains_airport_dns.txt"
FSS_NODE_DIRECT_RETRY_FILE="$tmp/.pending"
fss_require_base_dns() { :; }
fss_require_dns_smartdns() { :; }
fss_refresh_node_direct_cache() { :; }
fss_detect_storage_schema() { echo 1; }
fss_get_node_catalog_ts() { echo 1; }
fss_get_current_node_airport_identity() { echo alpha; }
fss_airport_special_conf_path() { echo "$tmp/$1.conf"; }
fss_is_domain_name() { case "$1" in *.example.test) echo "$1";; esac; }
check_list() { local file=$1; shift; printf '%s\n' "$@" | diff -u - "$file"; }

printf 'alpha\ta.example.test\nbeta\tb.example.test\nlocal\tlocal.example.test\n' > catalog
cut -f2 catalog > all
echo 'https://dns-a.example.test/dns-query' > alpha.conf
echo 'udp://dns-b.example.test:5300' > beta.conf
echo alpha > active
refresh_node_direct_domain_file
check_list ss_node_domains_airport_dns_alpha.txt dns-a.example.test
check_list ss_node_domains.txt b.example.test local.example.test

printf 'alpha\nbeta\n' > active
refresh_node_direct_domain_file
check_list ss_node_domains_airport_dns.txt dns-a.example.test dns-b.example.test
check_list ss_node_domains_airport_dns_alpha.txt dns-a.example.test
check_list ss_node_domains_airport_dns_beta.txt dns-b.example.test
check_list ss_node_domains_airport_alpha.txt a.example.test
check_list ss_node_domains_airport_beta.txt b.example.test
check_list ss_node_domains.txt local.example.test

echo beta > active
echo 'https://new-b.example.test/dns-query' > beta.conf
refresh_node_direct_domain_file
[[ ! -e ss_node_domains_airport_dns_alpha.txt && ! -e ss_node_domains_airport_alpha.txt ]]
check_list ss_node_domains_airport_dns_beta.txt new-b.example.test
check_list ss_node_domains_airport_dns.txt new-b.example.test
check_list ss_node_domains.txt a.example.test local.example.test

: > active
refresh_node_direct_domain_file
if compgen -G 'ss_node_domains_airport*.txt' >/dev/null; then
    echo 'Dedicated runtime files remain after disabling both subscriptions' >&2
    exit 1
fi
[[ ! -e ss_node_domains_other.txt ]]
cmp all ss_node_domains.txt
echo 'airport DNS refresh passed'

# Exercise the same server-line emitter used before the public listener opens.
sed -n '/^smartdns_format_addr() {/,/^}/p; /^smartdns_airport_group_name() {/,/^}/p; /^smartdns_airport_servers_by_target() {/,/^}/p; /^smartdns_append_server_line() {/,/^}/p' \
    "$repo/fancyss/scripts/ss_dns_smartdns.sh" > servers.sh
source servers.sh
printf 'dns-a.example.test 192.0.2.1\ndns6.example.test 2001:db8::1\n' > map
cat > alpha.conf <<'EOF'
https://dns-a.example.test:8443/dns-query
tls://dns6.example.test:8853
tls://pin.example.test@[2001:db8::2]:8853
udp://[2001:db8::3]:5053
tcp://192.0.2.4:5053
quic://later.example.test:8853
EOF
smartdns_airport_servers_by_target alpha alpha.conf map > servers
cat > expected <<'EOF'
server-https https://dns-a.example.test:8443/dns-query -group airport_alpha -exclude-default-group -host-ip 192.0.2.1
server-tls dns6.example.test:8853 -group airport_alpha -exclude-default-group -host-ip 2001:db8::1
server-tls pin.example.test:8853 -group airport_alpha -exclude-default-group -host-ip 2001:db8::2
server [2001:db8::3]:5053 -group airport_alpha -exclude-default-group
server-tcp 192.0.2.4:5053 -group airport_alpha -exclude-default-group
server-quic quic://later.example.test:8853 -group airport_alpha -exclude-default-group
EOF
diff -u expected servers
echo 'https://later.example.test/dns-query' > alpha.conf
if smartdns_airport_servers_by_target alpha alpha.conf map >/dev/null; then
    echo 'Accepted a dedicated group with no registered endpoint' >&2
    exit 1
fi
echo 'airport DNS cold-start configuration passed'

# A failed preflight must not mutate the live domain sets or stop a working resolver (B9).
sed -n '/^refresh_node_direct_dns() {/,/^}/p' "$startup" > reload.sh
source reload.sh
echo alpha > active
echo 'https://dns-a.example.test/dns-query' > alpha.conf
printf 'alpha\told.example.test\nlocal\tlocal.example.test\n' > catalog
cut -f2 catalog > all
refresh_node_direct_domain_file
check_list ss_node_domains_airport_alpha.txt old.example.test

printf 'alpha\tnew.example.test\nlocal\tlocal.example.test\n' > catalog
cut -f2 catalog > all
stop_dns_process() { echo stop >> events; }
restart_dnsmasq() { echo dnsmasq >> events; }
start_dns_x() { echo "start $1" >> events; }
smartdns_prepare_airport_servers() { return 1; }
ss_basic_enable=1
ss_basic_dns_plan=2
if refresh_node_direct_dns; then exit 1; fi
[[ ! -e events ]]
[[ -f "$FSS_NODE_DIRECT_RETRY_FILE" ]]
check_list ss_node_domains_airport_alpha.txt old.example.test

smartdns_prepare_airport_servers() { echo prepared; }
refresh_node_direct_dns
check_list events stop dnsmasq 'start prepared'
[[ ! -e "$FSS_NODE_DIRECT_RETRY_FILE" ]]
check_list ss_node_domains_airport_alpha.txt new.example.test

: > events
printf 'alpha\tdisabled.example.test\nlocal\tlocal.example.test\n' > catalog
cut -f2 catalog > all
ss_basic_enable=0
refresh_node_direct_dns
[[ ! -s events ]]
check_list ss_node_domains_airport_alpha.txt disabled.example.test
echo 'airport DNS refresh preflight passed'

smartdns_append_server_line domestic dot '' 8853 chn.example.test 192.0.2.5 '-group chn' 0
smartdns_append_server_line domestic dot '' 853 chn.example.test 192.0.2.5 '-group chn' 0
check_list domestic 'server-tls chn.example.test:8853 -group chn -host-ip 192.0.2.5' \
    'server-tls chn.example.test -group chn -host-ip 192.0.2.5'
