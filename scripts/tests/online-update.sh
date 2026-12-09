#!/usr/bin/env bash
# Pure comparisons and digest validation, plus cross-checks of the published bytes.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
source "$repo/fancyss/scripts/ss_listeners.sh"
source <(sed '/^\. \/koolshare\/scripts\/ss_\(pkg_meta\|listeners\)\.sh$/d' "$repo/fancyss/scripts/ss_update_common.sh")
source <(sed -n '/^xray_arch() {/,/^}/p' "$repo/fancyss/scripts/ss_xray.sh")
source <(sed -n '/^xray_parse_ref() {/,/^}/p' "$repo/fancyss/scripts/ss_xray.sh")
source <(sed -n '/^xray_same_commit() {/,/^}/p' "$repo/fancyss/scripts/ss_xray.sh")
[[ $(xray_parse_ref v26.11.9) == "26.11.9" ]]
[[ $(xray_parse_ref v26.11.9-676eaf6) == "26.11.9 676eaf6" ]]
[[ $(xray_parse_ref v26.11.9-676eaf6-lite) == "26.11.9 676eaf6" ]]
[[ $(xray_parse_ref v26.11.9-676eaf6-minimal) == "26.11.9 676eaf6" ]]
for bad_ref in '' 26.11.9 v26.11.9- v26.11.9-xyz1234 v26.11.9-676eaf6-bad v26.11.9-676ea-lite; do
	if xray_parse_ref "$bad_ref" >/dev/null; then exit 1; fi
done
xray_same_commit 676eaf6 676eaf654321
xray_same_commit 676eaf654321 676eaf6
if xray_same_commit 676eaf6 0000000 || xray_same_commit 676ea 676eaf6; then exit 1; fi
[[ $(update_compare 3.5.30 3.5.9) == 1 ]]
[[ $(update_compare 26.6.1 26.11.9) == -1 ]]
[[ $(update_compare 3.5.030 3.5.30) == 0 ]]
for malformed in '' 3.5 3.5.30.0 3.5.30-rc1 3.bad.1 3..1 v3.5.30 3.5.1234567890; do
	if update_compare "$malformed" 3.5.30 >/dev/null || update_compare 3.5.30 "$malformed" >/dev/null; then exit 1; fi
done
for pair in arm:armv5 hnd:armv7 hnd_v8:arm64 mtk:arm64 ipq32:armv7 ipq64:arm64 qca:armv7; do
	[[ $(xray_arch "${pair%:*}") == "${pair#*:}" ]]
done
if xray_arch unrelated; then exit 1; fi
empty_digest=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
update_verify /dev/null "$empty_digest" >/dev/null
for wrong in '' "$empty_digest$empty_digest" 0000000000000000000000000000000000000000000000000000000000000000; do
	if update_verify /dev/null "$wrong" >/dev/null; then exit 1; fi
done
# Exercise the router worker with private paths. An invalid release must
# release its staging directory so the next click can retry immediately.
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/payload/shadowsocks/ss" "$scratch/tmp" "$scratch/locks" "$scratch/bin"
touch "$scratch/payload/shadowsocks/install.sh"
echo 3.5.30 >"$scratch/payload/shadowsocks/ss/version"
tar -czf "$scratch/package.tgz" -C "$scratch/payload" shadowsocks
{
	cat "$repo/fancyss/scripts/ss_listeners.sh"
	sed '/^\. \/koolshare\/scripts\/ss_\(pkg_meta\|listeners\)\.sh$/d' "$repo/fancyss/scripts/ss_update_common.sh"
	sed -n '/^install_verified_package() {/,/^}/p' "$repo/fancyss/scripts/ss_update.sh"
	sed -n '/^install_xray() {/,/^}/p' "$repo/fancyss/scripts/ss_xray.sh"
} | sed -e "s|/tmp|$scratch/tmp|g" -e "s|/var/lock|$scratch/locks|g" -e "s|/koolshare/bin|$scratch/bin|g" >"$scratch/functions"
cat >"$scratch/check" <<'SH'
. "$1/functions"
scratch=$1
http_response() { :; }
bad_package() { install_verified_package "$scratch/package.tgz" 3.5.31 qca full; }
bad_core() { : >"$work/xray"; install_xray "$scratch/bin/xray" invalid; }
update_rpc 10 bad_package && exit 1
grep -Fq "包内版本或包型与清单不一致" "$scratch/tmp/upload/ss_log.txt" || exit 1
[ ! -e "$scratch/tmp/shadowsocks" ] || exit 1
update_rpc 11 bad_core && exit 1
grep -Fq "SHA-256 清单无效" "$scratch/tmp/upload/ss_log.txt" || exit 1
for p in "$scratch/bin"/.fancyss-xray.* "$scratch/tmp"/fancyss-update.*; do [ ! -e "$p" ] || exit 1; done
mkdir "$scratch/tmp/shadowsocks" || exit 1
update_rpc 12 bad_package && exit 1
[ -d "$scratch/tmp/shadowsocks" ]
SH
if command -v busybox >/dev/null; then busybox ash "$scratch/check" "$scratch"; else sh "$scratch/check" "$scratch"; fi

python3 - "$repo" <<'PY'
from pathlib import Path
import hashlib
import json
import sys
pkg = Path(sys.argv[1]) / 'packages'
index = json.loads((pkg / 'version.json.js').read_text())
for arch in ('arm', 'hnd', 'hnd_v8', 'qca', 'mtk', 'ipq32', 'ipq64'):
    for edition in ('full', 'lite'):
        key = f'{arch}_{edition}'
        blob = (pkg / f'fancyss_{key}.tar.gz').read_bytes()
        assert hashlib.sha256(blob).hexdigest() == index['sha256_' + key], key
        assert hashlib.md5(blob).hexdigest() == index['md5_' + key], key
PY
cd "$repo/binaries/xray/$(cat "$repo/binaries/xray/latest_2.txt")"
[[ $(awk '{print $2}' sha256sum.txt | LC_ALL=C sort) == $'xray_arm64\nxray_armv5\nxray_armv7' ]]
sha256sum -c sha256sum.txt
echo 'Online update version, architecture and release digests passed.'
