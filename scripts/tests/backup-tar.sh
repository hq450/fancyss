#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 1. Verify backup_tar covers every packaged bin/ and res/ asset across all 7 platforms.
python3 - "$repo" <<'PY'
import pathlib, re, sys

repo = pathlib.Path(sys.argv[1])
ss_conf = (repo / "fancyss/scripts/ss_conf.sh").read_text(encoding="utf-8")
m = re.search(r"backup_tar_do\(\)\{(.*?)\n\}", ss_conf, re.S)
assert m, "backup_tar_do() not found"
body = m.group(1)

expected_bins = set()
for bdir in (repo / "fancyss").glob("bin-*"):
    for item in bdir.iterdir():
        if item.name in {"README.md", "uredir"}:
            continue
        expected_bins.add(item.name)

expected_res = {
    p.name for p in (repo / "fancyss/res").iterdir()
    if p.name != "icon-shadowsocks_debug.png"
}

missing_bins = sorted(name for name in expected_bins if name not in body)
missing_res = sorted(name for name in expected_res if name not in body)
assert not missing_bins, f"backup_tar missing bins: {missing_bins}"
assert not missing_res, f"backup_tar missing res: {missing_res}"
PY

# 2. Exercise backup_tar() under BusyBox ash for full (including /data symlink & layer/layer.js) and lite.
sed -n '/^backup_tar_copy_file()/,/^}/p;/^backup_tar_copy_bin()/,/^}/p;/^backup_tar_generate_manifest()/,/^}/p;/^backup_tar_write_ready_marker()/,/^}/p;/^backup_tar_do()/,/^}/p;/^backup_tar()/,/^}/p' "$repo/fancyss/scripts/ss_conf.sh" |
	sed -e "s#^		/data/#		$tmp/data/#" -e "s#/koolshare/#$tmp/ks/#g" \
		-e "s#/koolshare\$#$tmp/ks#g" \
		-e "s# /koolshare # $tmp/ks #g" \
		-e "s#cd /tmp#cd \"$tmp\"#g" \
		-e "s#/tmp/files#$tmp/files#g" \
		-e "s#/tmp/fancyss_pack_stage#$tmp/fancyss_pack_stage#g" \
		-e "s#/tmp/shadowsocks#$tmp/shadowsocks#g" >"$tmp/backup.sh"

run_case() {
	local pkg_type=$1
	rm -rf "$tmp/ks" "$tmp/files" "$tmp/data" "$tmp/work" "$tmp/shadowsocks" "$tmp/shadowsocks.tar.gz"
	mkdir -p "$tmp/ks"/{bin,scripts,webs,res/layer,ss/rules} "$tmp/data" "$tmp/work"

	printf '#!/bin/sh\n' >"$tmp/ks/scripts/ss_install.sh"
	printf '#!/bin/sh\n' >"$tmp/ks/scripts/uninstall_shadowsocks.sh"
	printf '#!/bin/sh\n' >"$tmp/ks/scripts/ss_config.sh"
	printf '<h1>ui</h1>\n' >"$tmp/ks/webs/Module_shadowsocks.asp"
	mkdir -p "$tmp/ks/res/app" "$tmp/ks/ss/rules_ng2/"{meta,dat}
	for item in res/app/shunt-v2.js res/app/shunt-v2.css scripts/ss_shunt_backup.sh scripts/ss_lifecycle.sh scripts/ss_shunt_archive.sh ss/ssconfig.sh ss/rules_ng2/dat/{geosite,geoip}.dat ss/rules_ng2/meta/{assets,presets,rule_counts}.json; do
		echo asset >"$tmp/ks/$item"
	done
	printf 'version\n' >"$tmp/ks/ss/version"
	printf 'gfw\n' >"$tmp/ks/ss/rules/gfwlist.gz"
	printf '{"stale":1}\n' >"$tmp/ks/ss/xray.json"
	printf 'stale=1\n' >"$tmp/ks/ss/smartdns.conf"
	printf 'stale: 1\n' >"$tmp/ks/ss/clash.yaml"

	for f in "$repo"/fancyss/bin-qca/*; do
		b=$(basename "$f")
		[ "$b" = "README.md" ] && continue
		[ "$b" = "uredir" ] && continue
		if [ "$b" = "xray" ]; then
			printf 'real-xray\n' >"$tmp/data/xray"
			ln -sf "$tmp/data/xray" "$tmp/ks/bin/xray"
		else
			printf 'bin-%s\n' "$b" >"$tmp/ks/bin/$b"
		fi
	done
	for f in "$repo"/fancyss/res/*; do
		r=$(basename "$f")
		[ "$r" = "icon-shadowsocks_debug.png" ] && continue
		if [ "$r" = "layer.js" ]; then
			printf 'layerjs\n' >"$tmp/ks/res/layer/layer.js"
		else
			printf 'res-%s\n' "$r" >"$tmp/ks/res/$r"
		fi
	done

	cat >"$tmp/run-$pkg_type.sh" <<EOF
set -eu
echo_date() { :; }
prepare_download_dir() { mkdir -p "$tmp/files"; }
with_download_job_lock() { shift; "\$@"; }
df() { printf 'Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/root 1048576 100000 948576 10%% /tmp\n'; }
get_pkg_name() { echo fancyss; }
get_pkg_arch() { echo qca; }
get_pkg_type() { echo "$pkg_type"; }
get_pkg_exta() { echo ""; }
dbus() { echo "3.5.31"; }
. "$repo/fancyss/scripts/ss_lifecycle.sh"
. "$tmp/backup.sh"
backup_tar
EOF

	if command -v busybox >/dev/null; then
		busybox ash "$tmp/run-$pkg_type.sh" >"$tmp/out.log" 2>"$tmp/err.log"
	else
		sh "$tmp/run-$pkg_type.sh" >"$tmp/out.log" 2>"$tmp/err.log"
	fi
	if [ -s "$tmp/err.log" ]; then
		cat "$tmp/err.log" >&2
		exit 1
	fi

	tar -tzf "$tmp/files/shadowsocks.tar.gz" >"$tmp/members.txt"
	for req in \
		shadowsocks/.valid \
		shadowsocks/.size_manifest \
		shadowsocks/install.sh \
		shadowsocks/uninstall.sh \
		shadowsocks/webs/Module_shadowsocks.asp \
		shadowsocks/res/app/shunt-v2.js shadowsocks/res/app/shunt-v2.css shadowsocks/res/ss-shunt-page.js \
		shadowsocks/res/ss-admin.js \
		shadowsocks/res/ss-xdrive.js \
		shadowsocks/res/dns_servers.json.js \
		shadowsocks/res/shunt_manifest.json.js \
		shadowsocks/res/flag-emoji.css \
		shadowsocks/res/layer.js \
		shadowsocks/bin/geotool \
		shadowsocks/bin/proc-tool \
		shadowsocks/bin/dnsclient \
		shadowsocks/bin/timeout-zig \
		shadowsocks/bin/xapi-tool \
		shadowsocks/bin/webtest-tool \
		shadowsocks/bin/webtestctl \
		shadowsocks/bin/anytls-zig \
		shadowsocks/bin/ipt2socks \
		shadowsocks/bin/xray
	do
		grep -Fxq "$req" "$tmp/members.txt" || { echo "missing $req in $pkg_type archive" >&2; exit 1; }
	done
	grep -q '^OK|' "$tmp/files/.fancyss_pack_ready" || { echo "missing OK pack ready marker" >&2; exit 1; }

	# Symlinked binaries like /data/xray must be packed as regular files, not dangling symlinks.
	mkdir -p "$tmp/unpack-$pkg_type"
	tar -xzf "$tmp/files/shadowsocks.tar.gz" -C "$tmp/unpack-$pkg_type"
	[ ! -L "$tmp/unpack-$pkg_type/shadowsocks/bin/xray" ]
	[ "$(cat "$tmp/unpack-$pkg_type/shadowsocks/bin/xray")" = "real-xray" ]
	[ ! -e "$tmp/unpack-$pkg_type/shadowsocks/ss/xray.json" ]

	if [ "$pkg_type" = "lite" ]; then
		for excluded in naive tuic-client haveged; do
			if grep -Fqx "shadowsocks/bin/$excluded" "$tmp/members.txt"; then
				echo "unexpected full-only binary $excluded in lite archive" >&2
				exit 1
			fi
		done
	else
		for included in anytls-zig ipt2socks naive tuic-client; do
			grep -Fqx "shadowsocks/bin/$included" "$tmp/members.txt"
		done
	fi
}

run_case full
run_case lite
busybox ash -n "$repo/fancyss/scripts/ss_conf.sh"
echo "backup_tar packaging parity and dereference checks passed"
