#!/usr/bin/env bash
# Check the installer reader and the DNS diagnostic decision without mounting filesystems.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

sed -n '/^mount_available_kb() {/,/^}/p' "$repo/fancyss/install.sh" > installer-fn
sed -n '/^detect_dig(){/,/^}/p' "$repo/fancyss/scripts/ss_dns_test.sh" |
    sed 's@/koolshare/bin/dig@./jffs-dig@g; s@/tmp/dig_install/dig@./tmp-dig@g' > dns-fn
source installer-fn
source dns-fn
df() { cat mounts; }
echo_date() { :; }
install_dig_jffs() { DIG_BIN=jffs; }
install_dig_tmp() { DIG_BIN=tmp; }

# Put a nested mount on either side of a parent row. BusyBox may wrap long source names.
cat > mounts <<'ROWS'
Filesystem           1K-blocks      Used Available Use% Mounted on
bind                  24576      4096    20480  16% /jffs/.koolshare/bin/asd
source-name-too-long-for-the-first-column
                      16384      4096    12288  25% /jffs
data                  16384      8192     8192  50% /data
child                  8192      8088      104  98% /data/cache
ROWS
[[ $(mount_available_kb /jffs) == 12288 ]]
[[ $(mount_available_kb /data) == 8192 ]]
detect_dig
[[ $DIG_BIN == jffs ]]

for free in 0 6108 8152 8156 8160; do
    printf 'jffs 16384 %s %s 50%% /jffs\nchild 65536 0 65536 0%% /jffs/sub\n' "$((16384-free))" "$free" > mounts
    DIG_BIN=
    detect_dig
    if (( free >= 8156 )); then [[ $DIG_BIN == jffs ]]; else [[ $DIG_BIN == tmp ]]; fi
done

printf 'child 65536 0 65536 0%% /jffs/sub\nchild 8192 0 8192 0%% /data/cache\n' > mounts
[[ -z $(mount_available_kb /jffs) && -z $(mount_available_kb /data) ]]
DIG_BIN=
detect_dig
[[ $DIG_BIN == tmp ]]
echo 'mount space and dig selection passed'
