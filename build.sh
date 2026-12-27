#!/usr/bin/env bash
set -eo pipefail
CURR_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$CURR_PATH"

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

	python3 -B "$CURR_PATH/scripts/release_tools.py" --sync
}

verify_zig_tool_binaries(){
	python3 -B "$CURR_PATH/scripts/release_tools.py"
}

gen_folder(){
	local platform=$1
	local pkgtype=$2
	cd ${CURR_PATH}
	rm -rf shadowsocks
	cp -rf fancyss shadowsocks
	if [ -d "${CURR_PATH}/webs/dist" ];then
		mkdir -p ./shadowsocks/res/app
		cp -f "$CURR_PATH"/webs/dist/shunt-v2.{js,css} ./shadowsocks/res/app/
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
	
	# write package metadata into ASP entry
	set_pkg_web_meta ./shadowsocks/webs/Module_shadowsocks.asp "fancyss" "${platform}" "${pkgtype}" ""
	
	if [ "${pkgtype}" == "full" ];then
		# remove marked comment
		sed -i 's/#@//g' ./shadowsocks/scripts/ss_proc_status.sh
		sed -i 's/#@//g' ./shadowsocks/scripts/ss_conf.sh
	elif [ "${pkgtype}" == "lite" ];then
		# remove full-only binaries
		rm -rf ./shadowsocks/bin/naive
		rm -rf ./shadowsocks/bin/tuic-client
		rm -rf ./shadowsocks/bin/haveged
	fi

	# Auto-stamp cache-busting query version for static data scripts & compiled Vue3 bundles
	sed -i "s|shunt_manifest\.json\.js\(?v=[^\"']*\)\?|shunt_manifest.json.js?v=${VERSION}|g" ./shadowsocks/webs/Module_shadowsocks.asp
	sed -i "s|dns_servers\.json\.js\(?v=[^\"']*\)\?|dns_servers.json.js?v=${VERSION}|g" ./shadowsocks/webs/Module_shadowsocks.asp
	sed -Ei "s@(ss-(admin|shunt-page)\.js)(\?v=[^\"']*)?@\1?v=${VERSION}@g" ./shadowsocks/webs/Module_shadowsocks.asp
	# ASUS httpd returns 404 for CSS query strings. The loader checks the in-sheet revision.
	sed -Ei "s@(shunt-v2\.js)(\?v=[^\"']*)?@\1?v=${VERSION}@g" ./shadowsocks/webs/Module_shadowsocks.asp ./shadowsocks/res/ss-shunt-page.js

	# Both full and incremental installs need executable shell entry points.
	chmod 755 shadowsocks/{install,uninstall}.sh shadowsocks/scripts/*.sh shadowsocks/ss/*.sh shadowsocks/ss/websocket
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
	local platform=$1 pkgtype=$2 archive sha256value sizebytes
	archive="${CURR_PATH}/packages/fancyss_${platform}_${pkgtype}.tar.gz"
	echo "打包：${archive##*/}"
	write_archive "$archive" || return 1
	md5value=$(md5sum <"$archive") || return 1
	md5value=${md5value%% *}
	sha256value=$(sha256sum <"$archive") || return 1
	sha256value=${sha256value%% *}
	sizebytes=$(wc -c <"$archive" | tr -d ' ')
	cat >>"${CURR_PATH}/packages/version_tmp.json.js" <<-EOF
		,"md5_${platform}_${pkgtype}":"${md5value}"
		,"sha256_${platform}_${pkgtype}":"${sha256value}"
	EOF
	printf '%s\t%s\t%s\t%s\t%s\n' "${platform}_${pkgtype}" "fancyss_${platform}_${pkgtype}.tar.gz" "${sha256value}" "${md5value}" "${sizebytes}" >>"${CURR_PATH}/packages/.release_manifest_rows.tsv"
}

do_backup(){
	if [ -d "${CURR_PATH}/../fancyss_history_package" ];then
		local platform=$1
		local pkgtype=$2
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
}

build_webs_assets(){
	if [ ! -s "$CURR_PATH/webs/package-lock.json" ] || [ ! -s "$CURR_PATH/webs/package.json" ];then
		echo "Missing locked frontend project" >&2
		return 1
	fi
	if ! command -v npm >/dev/null 2>&1;then
		echo "ERROR: npm not found; cannot build webs/ frontend assets!" >&2
		return 1
	fi
	echo ">>> build webs/ Vue3 frontend assets"
	(
		cd "${CURR_PATH}/webs" || exit 1
		if [ ! -d node_modules ] || [ "${FSS_CLEAN_BUILD:-0}" = 1 ];then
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
	mkdir -p "$CURR_PATH/packages"
	rm -f "$CURR_PATH"/packages/{fancyss_*.tar.gz,version*.json.js,release-manifest.json,.release_manifest_rows.tsv}
	: >"${CURR_PATH}/packages/.release_manifest_rows.tsv"
	cat >${CURR_PATH}/packages/version_tmp.json.js <<-EOF
	{
	"name":"fancyss"
	,"version":"${VERSION}"
	EOF
}

write_release_manifest(){
	python3 - "${CURR_PATH}" "${VERSION}" "${FSS_PRERELEASE:-0}" <<'PY'
import datetime, json, re, sys
from pathlib import Path

root = Path(sys.argv[1])
version = sys.argv[2].strip()
prerelease = sys.argv[3].strip() == "1"
rows_path = root / "packages" / ".release_manifest_rows.tsv"
changelog_path = root / "Changelog.txt"
out_path = root / "packages" / "release-manifest.json"

packages = {}
if rows_path.exists():
    for line in rows_path.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        key, fname, sha256, md5, sz = line.split("\t")
        packages[key] = {
            "file": fname,
            "sha256": sha256,
            "md5": md5,
            "size": int(sz),
        }

notes = []
if changelog_path.exists():
    in_section = False
    for raw in changelog_path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.rstrip()
        if re.match(rf"^{re.escape(version)}(?:[（(]|\s|$)", line):
            in_section = True
            continue
        if in_section and re.match(r"^[0-9]+\.[0-9]+\.[0-9]+", line):
            break
        if in_section:
            m = re.match(r"^\s*-\s*(?:add|fix|update|perf|refactor)\s+(.+)$", line)
            if m:
                txt = m.group(1).strip()
                txt = re.sub(r"\s+", " ", txt)
                if len(txt) > 120:
                    txt = txt[:118].rstrip("，、；： ") + "…"
                notes.append(txt)
                if len(notes) >= 5:
                    break

manifest = {
    "schema": 1,
    "name": "fancyss",
    "version": version,
    "tag": version,
    "prerelease": prerelease,
    "published_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "notes": notes,
    "packages": packages,
}
out_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
PY
	rm -f "${CURR_PATH}/packages/.release_manifest_rows.tsv"
}

finish(){
	echo "}" >>${CURR_PATH}/packages/version_tmp.json.js
	cat ${CURR_PATH}/packages/version_tmp.json.js | jq '.' >${CURR_PATH}/packages/version.json.js
	rm -rf ${CURR_PATH}/packages/version_tmp.json.js
	write_release_manifest
	echo "完成！生成的离线安装包与 release-manifest.json 在：${CURR_PATH}/packages"
}

pack(){
	gen_folder "$1" "$2"
	build_pkg "$1" "$2" || exit 1
	do_backup "$1" "$2"
	rm -rf "${CURR_PATH}/shadowsocks/"
}

make(){
	papare
	pack hnd full
	pack hnd lite
	pack hnd_v8 full
	pack hnd_v8 lite
	pack qca full
	pack qca lite
	pack arm full
	pack arm lite
	pack mtk full
	pack mtk lite
	pack ipq32 full
	pack ipq32 lite
	pack ipq64 full
	pack ipq64 lite
	finish
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then make; fi
