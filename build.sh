#!/usr/bin/env bash

# The source tree can also be built outside a Git checkout.
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}"
if ! [[ "$SOURCE_DATE_EPOCH" =~ ^[0-9]+$ ]]; then
	echo "SOURCE_DATE_EPOCH must be a non-negative Unix timestamp" >&2
	exit 1
fi

MODULE=shadowsocks
VERSION=$(cat ./fancyss/ss/version|sed -n 1p)
TITLE="科学上网"
DESCRIPTION="科学上网"
HOME_URL=Module_shadowsocks.asp
CURR_PATH="$( cd "$( dirname "$BASH_SOURCE[0]" )" && pwd )"

cp_rules_ng2(){
	local src=${CURR_PATH}/rules_ng2
	local target=${CURR_PATH}/fancyss/ss/rules_ng2
	rm -rf ${target}
	if [ -d "${src}" ];then
		mkdir -p ${target}/dat ${target}/meta
		cp -f ${src}/dat/geosite.dat ${src}/dat/geoip.dat ${target}/dat/
		cp -f ${src}/meta/assets.json ${src}/meta/presets.json ${src}/meta/rule_counts.json ${target}/meta/
	fi
}

prepare_geodata_assets(){
	echo ">>> refresh rules_ng2 manifest and package mirror"
	${CURR_PATH}/scripts/update_geodata_assets.sh --no-fetch
}

zig_tool_version(){
	local tool_dir="$1"
	tr -d '\r\n' < "${CURR_PATH}/tool/${tool_dir}/VERSION"
}

set_pkg_web_meta(){
	local file_path="$1"
	local pkg_name="$2"
	local pkg_arch="$3"
	local pkg_type="$4"
	local pkg_exta="$5"
	sed -i "s/^var PKG_NAME=.*/var PKG_NAME=\"${pkg_name}\"/" "${file_path}"
	sed -i "s/^var PKG_ARCH=.*/var PKG_ARCH=\"${pkg_arch}\"/" "${file_path}"
	sed -i "s/^var PKG_TYPE=.*/var PKG_TYPE=\"${pkg_type}\"/" "${file_path}"
	sed -i "s/^var PKG_EXTA=.*/var PKG_EXTA=\"${pkg_exta}\"/" "${file_path}"
}

sync_binary(){
	# BINS_REMOVE="naive"
	# for BIN_REMOVE in $BINS_REMOVE;
	# do
	# 	echo ">>> remove old bin $BIN_REMOVE"
	# 	rm -rf ${CURR_PATH}/fancyss/bin-mtk/${BIN_REMOVE}
	# 	rm -rf ${CURR_PATH}/fancyss/bin-hnd_v8/${BIN_REMOVE}
	# 	rm -rf ${CURR_PATH}/fancyss/bin-hnd/${BIN_REMOVE}
	# 	rm -rf ${CURR_PATH}/fancyss/bin-qca/${BIN_REMOVE}
	# 	rm -rf ${CURR_PATH}/fancyss/bin-arm/${BIN_REMOVE}
	# 	rm -rf ${CURR_PATH}/fancyss/bin-ipq32/${BIN_REMOVE}
	# 	rm -rf ${CURR_PATH}/fancyss/bin-ipq64/${BIN_REMOVE}
	# done

	# update to latest binary
	BINS_COPY="xray naive ipt2socks"
	for BIN in $BINS_COPY;
	do
		local VERSION_FLAG="latest.txt"

		if [ "${BIN}" == "xray" ];then
			local VERSION_FLAG="latest_2.txt"
		fi

		local version=$(cat ${CURR_PATH}/binaries/${BIN}/${VERSION_FLAG})
		echo ">>> start to copy latest ${BIN}, version: ${version}"
		cp -rf ${CURR_PATH}/binaries/${BIN}/${version}/${BIN}_arm64 ${CURR_PATH}/fancyss/bin-mtk/${BIN}
		cp -rf ${CURR_PATH}/binaries/${BIN}/${version}/${BIN}_arm64 ${CURR_PATH}/fancyss/bin-hnd_v8/${BIN}
		cp -rf ${CURR_PATH}/binaries/${BIN}/${version}/${BIN}_armv7 ${CURR_PATH}/fancyss/bin-ipq32/${BIN}
		cp -rf ${CURR_PATH}/binaries/${BIN}/${version}/${BIN}_armv7 ${CURR_PATH}/fancyss/bin-hnd/${BIN}
		cp -rf ${CURR_PATH}/binaries/${BIN}/${version}/${BIN}_armv7 ${CURR_PATH}/fancyss/bin-qca/${BIN}
		cp -rf ${CURR_PATH}/binaries/${BIN}/${version}/${BIN}_armv5 ${CURR_PATH}/fancyss/bin-arm/${BIN}
	done

	local TUIC_VERSION=$(cat ${CURR_PATH}/binaries/tuic-client/latest.txt)
	echo ">>> start to copy latest tuic-client, version: ${TUIC_VERSION}"
	cp -rf ${CURR_PATH}/binaries/tuic-client/${TUIC_VERSION}/tuic-client_arm64 ${CURR_PATH}/fancyss/bin-mtk/tuic-client
	cp -rf ${CURR_PATH}/binaries/tuic-client/${TUIC_VERSION}/tuic-client_arm64 ${CURR_PATH}/fancyss/bin-hnd_v8/tuic-client
	cp -rf ${CURR_PATH}/binaries/tuic-client/${TUIC_VERSION}/tuic-client_armv7 ${CURR_PATH}/fancyss/bin-ipq32/tuic-client
	cp -rf ${CURR_PATH}/binaries/tuic-client/${TUIC_VERSION}/tuic-client_armv7 ${CURR_PATH}/fancyss/bin-hnd/tuic-client
	cp -rf ${CURR_PATH}/binaries/tuic-client/${TUIC_VERSION}/tuic-client_armv7 ${CURR_PATH}/fancyss/bin-qca/tuic-client
	cp -rf ${CURR_PATH}/binaries/tuic-client/${TUIC_VERSION}/tuic-client_armv7 ${CURR_PATH}/fancyss/bin-arm/tuic-client

	local upx=".upx"
	
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@aarch64-linux-musl@generic+v8a@fast+lto$upx ${CURR_PATH}/fancyss/bin-mtk/chinadns-ng
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@aarch64-linux-musl@generic+v8a@fast+lto$upx ${CURR_PATH}/fancyss/bin-hnd_v8/chinadns-ng
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@aarch64-linux-musl@generic+v8a@fast+lto$upx ${CURR_PATH}/fancyss/bin-ipq64/chinadns-ng
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@arm-linux-musleabi@generic+v7a@fast+lto$upx ${CURR_PATH}/fancyss/bin-ipq32/chinadns-ng
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@arm-linux-musleabi@generic+v7a@fast+lto$upx ${CURR_PATH}/fancyss/bin-hnd/chinadns-ng
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@arm-linux-musleabi@generic+v7a@fast+lto$upx ${CURR_PATH}/fancyss/bin-qca/chinadns-ng
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@arm-linux-musleabi@generic+v5te+soft_float@fast+lto$upx ${CURR_PATH}/fancyss/bin-arm/chinadns-ng

	cp -rf ${CURR_PATH}/binaries/chinadns-ng/dns_cache_mgr@aarch64-linux-musl ${CURR_PATH}/fancyss/bin-mtk/dns_cache_mgr
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/dns_cache_mgr@aarch64-linux-musl ${CURR_PATH}/fancyss/bin-hnd_v8/dns_cache_mgr
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/dns_cache_mgr@aarch64-linux-musl ${CURR_PATH}/fancyss/bin-ipq64/dns_cache_mgr
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/dns_cache_mgr@arm-linux-musleabi@v7a ${CURR_PATH}/fancyss/bin-ipq32/dns_cache_mgr
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/dns_cache_mgr@arm-linux-musleabi@v7a ${CURR_PATH}/fancyss/bin-hnd/dns_cache_mgr
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/dns_cache_mgr@arm-linux-musleabi@v7a ${CURR_PATH}/fancyss/bin-qca/dns_cache_mgr
	cp -rf ${CURR_PATH}/binaries/chinadns-ng/dns_cache_mgr@arm-linux-musleabi@v5te ${CURR_PATH}/fancyss/bin-arm/dns_cache_mgr

	# Sync all Zig tools from shared scripts/release_manifest.json across all platforms
	python3 - "${CURR_PATH}" <<'PY' || return 1
import json, shutil, sys
from pathlib import Path
repo = Path(sys.argv[1])
manifest = json.loads((repo / "scripts/release_manifest.json").read_text(encoding="utf-8"))
for tool in manifest["zig_tools"]:
    ver = "v" + (repo / "tool" / tool["module"] / "VERSION").read_text(encoding="utf-8").strip()
    for plat, abi in manifest["abis"].items():
        src = repo / "binaries" / tool["dist"] / f'{tool["exe"]}-{ver}-linux-{abi}'
        dst = repo / "fancyss" / f"bin-{plat}" / tool["exe"]
        shutil.copy2(src, dst)
PY
}

verify_zig_tool_binaries(){
	python3 - "${CURR_PATH}" <<'PY'
import filecmp, json, os, platform, subprocess, sys
from pathlib import Path
repo = Path(sys.argv[1])
manifest = json.loads((repo / "scripts/release_manifest.json").read_text(encoding="utf-8"))
host_arch = platform.machine()
missing = 0
for tool in manifest["zig_tools"]:
    ver_num = (repo / "tool" / tool["module"] / "VERSION").read_text(encoding="utf-8").strip()
    ver = "v" + ver_num
    for plat, abi in manifest["abis"].items():
        src = repo / "binaries" / tool["dist"] / f'{tool["exe"]}-{ver}-linux-{abi}'
        dst = repo / "fancyss" / f"bin-{plat}" / tool["exe"]
        if not dst.is_file() or not os.access(dst, os.X_OK):
            print(f"!!! missing Zig tool binary: {dst.relative_to(repo)}", file=sys.stderr)
            missing = 1
            continue
        if not src.is_file() or not filecmp.cmp(src, dst, shallow=False):
            print(f"!!! stale Zig tool binary: {dst.relative_to(repo)} != {src.relative_to(repo)}", file=sys.stderr)
            missing = 1
    if host_arch == "x86_64":
        host_bin = repo / "binaries" / tool["dist"] / f'{tool["exe"]}-{ver}-linux-x86_64'
        if host_bin.is_file() and os.access(host_bin, os.X_OK):
            out = subprocess.check_output([str(host_bin), tool["version_arg"]], stderr=subprocess.STDOUT, text=True).splitlines()[0].strip()
            if out != ver_num:
                print(f"!!! Zig tool version string mismatch: {host_bin.relative_to(repo)} printed {out!r} != {ver_num!r}", file=sys.stderr)
                missing = 1
    dist_dir = repo / "binaries" / tool["dist"]
    stale_sums = sorted(p.name for p in dist_dir.glob("SHA256SUMS-v*") if p.name != f"SHA256SUMS-{ver}")
    if stale_sums:
        print(f"!!! stale historical checksums in {dist_dir.relative_to(repo)}: {stale_sums}", file=sys.stderr)
        missing = 1
sys.exit(missing)
PY
}

gen_folder(){
	local platform=$1
	local pkgtype=$2
	local release_type=$3
	local pkg_exta="_debug"
	cd ${CURR_PATH}
	rm -rf shadowsocks
	cp -rf fancyss shadowsocks
	if [ -d "${CURR_PATH}/webs/dist" ];then
		mkdir -p ./shadowsocks/res/app
		cp -f "${CURR_PATH}/webs/dist/"* ./shadowsocks/res/app/
	fi
	# ssLinks dedicated API is not ready yet; keep the UI/helper code in source,
	# but do not ship the login backend in release packages for now.
	rm -rf ./shadowsocks/scripts/sslinks_login.sh

	# different platform	
	if [ "${platform}" == "hnd" ];then
		rm -rf ./shadowsocks/bin-arm
		rm -rf ./shadowsocks/bin-hnd_v8
		rm -rf ./shadowsocks/bin-qca
		rm -rf ./shadowsocks/bin-mtk
		rm -rf ./shadowsocks/bin-ipq32
		rm -rf ./shadowsocks/bin-ipq64
		mv ./shadowsocks/bin-hnd ./shadowsocks/bin
		rm -rf ./shadowsocks/bin/uredir
		echo hnd > ./shadowsocks/.valid
	fi
	if [ "${platform}" == "hnd_v8" ];then
		rm -rf ./shadowsocks/bin-arm
		rm -rf ./shadowsocks/bin-hnd
		rm -rf ./shadowsocks/bin-qca
		rm -rf ./shadowsocks/bin-mtk
		rm -rf ./shadowsocks/bin-ipq32
		rm -rf ./shadowsocks/bin-ipq64
		mv ./shadowsocks/bin-hnd_v8 ./shadowsocks/bin
		rm -rf ./shadowsocks/bin/uredir
		echo hnd_v8 > ./shadowsocks/.valid
	fi
	if [ "${platform}" == "qca" ];then
		rm -rf ./shadowsocks/bin-arm
		rm -rf ./shadowsocks/bin-hnd
		rm -rf ./shadowsocks/bin-hnd_v8
		rm -rf ./shadowsocks/bin-mtk
		rm -rf ./shadowsocks/bin-ipq32
		rm -rf ./shadowsocks/bin-ipq64
		mv ./shadowsocks/bin-qca ./shadowsocks/bin
		rm -rf ./shadowsocks/bin/uredir
		echo qca > ./shadowsocks/.valid
	fi
	if [ "${platform}" == "arm" ];then
		rm -rf ./shadowsocks/bin-hnd
		rm -rf ./shadowsocks/bin-hnd_v8
		rm -rf ./shadowsocks/bin-qca
		rm -rf ./shadowsocks/bin-mtk
		rm -rf ./shadowsocks/bin-ipq32
		rm -rf ./shadowsocks/bin-ipq64
		mv ./shadowsocks/bin-arm ./shadowsocks/bin
		echo arm > ./shadowsocks/.valid
		sed -i '/fancyss-hnd/d' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i '/ss_basic_mcore/d' ./shadowsocks/webs/Module_shadowsocks.asp
	fi
	if [ "${platform}" == "mtk" ];then
		rm -rf ./shadowsocks/bin-arm
		rm -rf ./shadowsocks/bin-hnd
		rm -rf ./shadowsocks/bin-hnd_v8
		rm -rf ./shadowsocks/bin-qca
		rm -rf ./shadowsocks/bin-ipq32
		rm -rf ./shadowsocks/bin-ipq64
		mv ./shadowsocks/bin-mtk ./shadowsocks/bin
		rm -rf ./shadowsocks/bin/uredir
		rm -rf ./shadowsocks/bin/README.md
		echo mtk > ./shadowsocks/.valid
	fi
	if [ "${platform}" == "ipq32" ];then
		rm -rf ./shadowsocks/bin-arm
		rm -rf ./shadowsocks/bin-hnd
		rm -rf ./shadowsocks/bin-hnd_v8
		rm -rf ./shadowsocks/bin-qca
		rm -rf ./shadowsocks/bin-mtk
		rm -rf ./shadowsocks/bin-ipq64
		mv ./shadowsocks/bin-ipq32 ./shadowsocks/bin
		rm -rf ./shadowsocks/bin/uredir
		rm -rf ./shadowsocks/bin/README.md
		# BD4 includes curl with proxy support.
		rm -rf ./shadowsocks/bin/curl-fancyss
		# bd4 jffs2 space to small, use xray run ss
		echo ipq32 > ./shadowsocks/.valid
	fi
	if [ "${platform}" == "ipq64" ];then
		rm -rf ./shadowsocks/bin-arm
		rm -rf ./shadowsocks/bin-hnd
		rm -rf ./shadowsocks/bin-hnd_v8
		rm -rf ./shadowsocks/bin-qca
		rm -rf ./shadowsocks/bin-ipq32
		rm -rf ./shadowsocks/bin-ipq64
		mv ./shadowsocks/bin-mtk ./shadowsocks/bin
		rm -rf ./shadowsocks/bin/uredir
		rm -rf ./shadowsocks/bin/README.md
		# TUF-BE6500 includes curl with proxy support.
		rm -rf ./shadowsocks/bin/curl-fancyss
		echo ipq64 > ./shadowsocks/.valid
	fi
	
	# remove some binary because it's not default provide by install packages
	# find ./shadowsocks/bin -name "tuic-client" | xargs rm -rf
	# find ./shadowsocks/bin -name "naive" | xargs rm -rf

	# use debug version of chinadns-ng for aarch64 platform
	# if [ "${platform}" == "hnd_v8" -o "${platform}" == "mtk" -o "${platform}" == "ipq64" ];then
	# 	if [ "${pkgtype}" == "full" -a "${release_type}" == "debug" ];then
	# 		cp -rf ${CURR_PATH}/binaries/chinadns-ng/chinadns-ng+wolfssl@aarch64-linux-musl@generic+v8a@debug ./shadowsocks/bin/chinadns-ng
	# 	fi
	# fi
	
	# wirte type string
	if [ "${release_type}" != "debug" ];then
		pkg_exta=""
	fi
	set_pkg_web_meta ./shadowsocks/webs/Module_shadowsocks.asp "fancyss" "${platform}" "${pkgtype}" "${pkg_exta}"
	
	if [ "${pkgtype}" == "full" ];then
		# remove marked comment
		sed -i 's/#@//g' ./shadowsocks/scripts/ss_proc_status.sh
		sed -i 's/#@//g' ./shadowsocks/scripts/ss_conf.sh
	elif [ "${pkgtype}" == "lite" ];then
		# remove binaries
		rm -rf ./shadowsocks/bin/naive
		rm -rf ./shadowsocks/bin/tuic-client
		rm -rf ./shadowsocks/bin/haveged

		# remove scripts
		rm -rf ./shadowsocks/scripts/ss_v2ray.sh
		# remove rules
		rm -rf ./shadowsocks/ss/rules/chn.acl
		rm -rf ./shadowsocks/ss/rules/gfwlist.acl
		# remove line
		sed -i '/fancyss-full/d' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i '/fancyss-full/d' ./shadowsocks/res/ss-menu.js
		sed -i '/fancyss-dns/d' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i '/naiveproxy/d' ./shadowsocks/res/ss-menu.js
		sed -i '/naiveproxy/d' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/，比如NaïveProxy节点//g' ./shadowsocks/res/ss-menu.js
		sed -i '/NaïveProxy由于自身特性/d' ./shadowsocks/res/ss-menu.js
		sed -i '/tuic/d' ./shadowsocks/res/ss-menu.js
		# remove lines bewteen matchs
		sed -i '/fancyss_full_1/,/fancyss_full_2/d' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i '/fancyss_naive_1/,/fancyss_naive_2/d' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i '/fancyss_tuic_1/,/fancyss_tuic_2/d' ./shadowsocks/webs/Module_shadowsocks.asp
		# remove strings from page
		sed -i 's/,[[:space:]]*"naive_prot"[[:space:]]*:[[:space:]]*"[^"]*"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_server"[[:space:]]*:[[:space:]]*"[^"]*"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_port"[[:space:]]*:[[:space:]]*"[^"]*"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_user"[[:space:]]*:[[:space:]]*"[^"]*"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_pass"[[:space:]]*:[[:space:]]*"[^"]*"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_json"[[:space:]]*:[[:space:]]*"[^"]*"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"tuic_json"[[:space:]]*:[[:space:]]*"[^"]*"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_prot"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_server"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_port"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_user"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_pass"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"naive_json"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/,[[:space:]]*"tuic_json"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/\,\s\"ss_basic_vcore\"//g' ./shadowsocks/webs/Module_shadowsocks.asp
		# modify words
		# trojan 用xray运行，所以trojan多核心功能删除
		sed -i 's/ss\/ssr\/trojan/ss\/ssr/g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/的科学上网工具。/九种协议的科学上网工具。/g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/九种协议/七种协议/g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/科学上网工具/科学上网、游戏加速工具/g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/11\.111/14.2857/g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/\s\&\&\s\!\snaive_on//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/九种客户端/七种客户端/g' ./shadowsocks/res/ss-menu.js
		sed -i 's/shadowsocks_2/shadowsocks_lite_2/g' ./shadowsocks/res/ss-menu.js
		sed -i 's/config\.json\.js/config_lite\.json\.js/g' ./shadowsocks/res/ss-menu.js
	fi

	# Auto-stamp cache-busting query version for static data scripts & compiled Vue3 bundles
	sed -i "s|shunt_manifest\.json\.js\(?v=[^\"']*\)\?|shunt_manifest.json.js?v=${VERSION}|g" ./shadowsocks/webs/Module_shadowsocks.asp
	sed -i "s|dns_servers\.json\.js\(?v=[^\"']*\)\?|dns_servers.json.js?v=${VERSION}|g" ./shadowsocks/webs/Module_shadowsocks.asp
	sed -i "s|shunt-v2\.js\(?v=[^\"']*\)\?|shunt-v2.js?v=${VERSION}|g" ./shadowsocks/webs/Module_shadowsocks.asp
	sed -i "s|shunt-v2\.css\(?v=[^\"']*\)\?|shunt-v2.css?v=${VERSION}|g" ./shadowsocks/webs/Module_shadowsocks.asp

	if [ "${release_type}" == "release" ];then
		# 移除注释
		# remove match words: //fancyss-full //fancyss-full_1 //fancyss-full_2
		sed -i 's/[ \t]*\/\/fancyss-full//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/[ \t]*\/\/fancyss-full//g' ./shadowsocks/res/ss-menu.js

		# remove match words: <!--fancyss-full-->
		sed -i 's/[ \t]*<!--fancyss-full-->//g' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i 's/[ \t]*<!--fancyss-full-->//g' ./shadowsocks/res/ss-menu.js

		# remove line contain: <!--fancyss_full_1--> <!--fancyss_full_1-->
		sed -i 's/[ \t]*<!--fancyss_full_[1-2]-->//g' ./shadowsocks/webs/Module_shadowsocks.asp
		
		# remove line start of: //
		sed -i '/^[ \t]*\/\//d' ./shadowsocks/webs/Module_shadowsocks.asp
		sed -i '/^[ \t]*\/\//d' ./shadowsocks/res/ss-menu.js

		# remove line <!-- ?? -->
		sed -i 's/<!--.*-->//g' ./shadowsocks/webs/Module_shadowsocks.asp

		# remove empty line
		sed -i '/^[[:space:]]*$/d' ./shadowsocks/webs/Module_shadowsocks.asp

		# icon
		rm -rf ./shadowsocks/res/icon-shadowsocks_debug.png
	else
		mv -f ./shadowsocks/res/icon-shadowsocks_debug.png ./shadowsocks/res/icon-shadowsocks.png
	fi

	# Generate precomputed per-file size/md5 manifest for fast incremental & atomic install.sh
	python3 "${CURR_PATH}/scripts/generate_size_manifest.py" "${CURR_PATH}/shadowsocks" "${CURR_PATH}/shadowsocks/.size_manifest" || exit 1
}

write_archive() (
	local archive="$1"
	set -o pipefail
	export LC_ALL=C TZ=UTC
	unset TAR_OPTIONS GZIP POSIXLY_CORRECT
	if tar --format=gnu --sort=name --mtime="@$SOURCE_DATE_EPOCH" \
		--owner=0 --group=0 --numeric-owner --mode='u=rwX,go=rX' \
		-cf - shadowsocks | gzip -n -6 >"$archive.tmp"; then
		mv -f "$archive.tmp" "$archive"
	else
		rm -f "$archive.tmp"
		return 1
	fi
)

build_pkg() {
	local platform=$1 pkgtype=$2 release_type=$3 suffix="" archive sha256value
	if [ "$release_type" = debug ]; then suffix=_debug; fi
	archive="${CURR_PATH}/packages/fancyss_${platform}_${pkgtype}${suffix}.tar.gz"
	echo "打包：${archive##*/}"
	write_archive "$archive" || return 1
	if [ "$release_type" = release ]; then
		md5value=$(md5sum <"$archive") || return 1
		md5value=${md5value%% *}
		sha256value=$(sha256sum <"$archive") || return 1
		cat >>"${CURR_PATH}/packages/version_tmp.json.js" <<-EOF
			,"md5_${platform}_${pkgtype}":"${md5value}"
			,"sha256_${platform}_${pkgtype}":"${sha256value%% *}"
		EOF
	fi
}

do_backup(){
	if [ "${CURR_PATH}/../fancyss_history_package" ];then
		local platform=$1
		local pkgtype=$2
		local release_type=$3
		if [ ${release_type} == "release" ];then
			cd ${CURR_PATH}
			HISTORY_DIR="${CURR_PATH}/../fancyss_history_package/fancyss_${platform}"
			mkdir -p ${HISTORY_DIR}
			# backup latested package after pack
			local backup_version=${VERSION}
			local backup_tar_md5=${md5value}
			
			echo "备份：fancyss_${platform}_${pkgtype}_${backup_version}.tar.gz"
			cp ${CURR_PATH}/packages/fancyss_${platform}_${pkgtype}.tar.gz ${HISTORY_DIR}/fancyss_${platform}_${pkgtype}_${backup_version}.tar.gz
			if [ -f "${HISTORY_DIR}/md5sum.txt" ];then
				sed -i "/fancyss_${platform}_${pkgtype}_${backup_version}/d" "${HISTORY_DIR}/md5sum.txt"
			fi
			echo ${backup_tar_md5} fancyss_${platform}_${pkgtype}_${backup_version}.tar.gz >> ${HISTORY_DIR}/md5sum.txt
		fi
	fi
}

build_webs_assets(){
	if [ ! -f "${CURR_PATH}/webs/package.json" ];then
		return 0
	fi
	if ! command -v npm >/dev/null 2>&1;then
		echo "ERROR: npm not found; cannot build webs/ frontend assets!" >&2
		return 1
	fi
	echo ">>> build webs/ Vue3 frontend assets"
	(
		cd "${CURR_PATH}/webs" || exit 1
		if [ ! -d node_modules ];then
			npm ci --no-audit --no-fund || exit 1
		fi
		npm run build || exit 1
	) || return 1
	if [ ! -s "${CURR_PATH}/webs/dist/shunt-v2.js" ] || [ ! -s "${CURR_PATH}/webs/dist/shunt-v2.css" ];then
		echo "ERROR: webs/dist/shunt-v2.{js,css} missing after build!" >&2
		return 1
	fi
}

papare(){
	prepare_geodata_assets || exit 1
	cp_rules_ng2
	sync_binary
	verify_zig_tool_binaries || exit 1
	build_webs_assets || exit 1
	rm -f ${CURR_PATH}/packages/*
	cat >${CURR_PATH}/packages/version_tmp.json.js <<-EOF
	{
	"name":"fancyss"
	,"version":"${VERSION}"
	EOF
}

finish(){
	echo "}" >>${CURR_PATH}/packages/version_tmp.json.js
	cat ${CURR_PATH}/packages/version_tmp.json.js | jq '.' >${CURR_PATH}/packages/version.json.js
	rm -rf ${CURR_PATH}/packages/version_tmp.json.js
	echo "完成！生成的离线安装包在：${CURR_PATH}/packages"
}

pack(){
	gen_folder $1 $2 $3
	build_pkg "$1" "$2" "$3" || exit 1
	if [ "$3" == "release" ];then
		do_backup  $1 $2 $3
	fi
	rm -rf ${CURR_PATH}/shadowsocks/
}

make(){
	papare
	# --- for release ---
	pack hnd full release
	pack hnd lite release
	pack hnd_v8 full release
	pack hnd_v8 lite release
	pack qca full release
	pack qca lite release
	pack arm full release
	pack arm lite release
	pack mtk full release
	pack mtk lite release
	pack ipq32 full release
	pack ipq32 lite release
	pack ipq64 full release
	pack ipq64 lite release
	# --- for debug (disabled by default; set BUILD_DEBUG=1 to enable) ---
	if [ "${BUILD_DEBUG:-0}" = "1" ]; then
		pack hnd full debug
		pack hnd_v8 full debug
		pack qca full debug
		pack arm full debug
		pack mtk full debug
		pack ipq32 full debug
		pack ipq64 full debug
	fi
	finish
}

make
