#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
sed -n '/^sub_url_cache_hash()/,/^}/p; /^sub_collect_active_link_hashes_from_profiles_file()/,/^}/p; /^sub_collect_active_link_hashes()/,/^}/p; /^sub_prune_subscribe_cache()/,/^}/p' \
    "$repo/fancyss/scripts/ss_node_subscribe.sh" > helpers.sh
source ./helpers.sh
echo_date() { :; }
SUB_RAW_CACHE_DIR=raw
SUB_PARSED_CACHE_DIR=parsed
mkdir raw parsed

url='https://feed.invalid/sub?group=A%2BB&name=test'
# Old installations named raw/parsed/meta files with md5(URL + LF).
key=$(printf '%s\n' "$url" | md5sum | cut -d' ' -f1)
printf 'profile\tname\t%s\tsettings\n' "$url" > profile
sub_collect_active_link_hashes_from_profiles_file profile.keys profile
sub_collect_active_link_hashes legacy.keys "$url"
printf '%s\n' "$key" > expected
cmp expected profile.keys
cmp expected legacy.keys
for list in profile.keys legacy.keys; do
    touch "raw/sub_$key.txt" "parsed/sub_$key.txt" "parsed/sub_$key.meta"
    touch raw/sub_obsolete.txt parsed/sub_obsolete.txt parsed/sub_obsolete.meta
    sub_prune_subscribe_cache "$list"
    for path in "raw/sub_$key.txt" "parsed/sub_$key.txt" "parsed/sub_$key.meta"; do test -f "$path"; done
    for path in raw/sub_obsolete.txt parsed/sub_obsolete.txt parsed/sub_obsolete.meta; do test ! -e "$path"; done
done
