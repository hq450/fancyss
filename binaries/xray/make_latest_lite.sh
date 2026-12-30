#!/usr/bin/env bash
# Build fancyss customized & trimmed Xray-core (Option B / Lite) for arm64, armv7, armv5.
#
# All Xray-core source modifications are maintained as standard unified patches under:
#   binaries/xray/patch/<VERSIONTAG>-<COMMITHASH>/
# (real directory or symlink to the latest compatible patch directory).
# See binaries/xray/README.md for full details of each patch and the upgrade workflow.

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base_dir="${DIR}/.build_xray"
PATCH_ROOT="${DIR}/patch"
mkdir -p "${base_dir}"

GO_VERSION="${GO_VERSION:-1.27.3}"
APPLY_LATEST="${APPLY_LATEST:-0}"
SKIP_FETCH="${SKIP_FETCH:-0}"
KEEP_WORK="${KEEP_WORK:-0}"
RUN_TESTS="${RUN_TESTS:-0}"
CHECK_ONLY="${CHECK_ONLY:-0}"
PATCH_DIR="${PATCH_DIR:-}"

BUILD_REF="tag" # tag | main
BUILD_TAG="${BUILD_TAG:-}"
case "${1-}" in
	--main|main)
		BUILD_REF="main"
		shift
		;;
	v*|676eaf6*)
		BUILD_TAG="$1"
		shift
		;;
	--help|-h)
		cat <<-EOF
		Usage:
		  $(basename "$0")            # build latest tag (lite build)
		  $(basename "$0") v26.11.9   # build specified tag (lite build)
		  $(basename "$0") --main     # build latest commit of main (lite build)

		Patch resolution:
		  Default: ${PATCH_ROOT}/<VERSIONTAG>-<COMMITHASH>/
		  Supports both real directories and symlinks to a previous compatible patch dir.

		Environment variables:
		  PATCH_DIR=...    Override patch directory (absolute path or name under patch/)
		  RUN_TESTS=1      Run fancyss Go -race unit tests before compiling (default: 0)
		  CHECK_ONLY=1     Verify patch apply + optional tests + arm64 compile & audit only,
		                   without UPX packing or touching output directories (default: 0)
		  APPLY_LATEST=1   Update latest_2.txt (or latest_2_main.txt) after build (default: 0)
		  SKIP_FETCH=1     Skip git fetch/pull when local repo already has the target ref
		  KEEP_WORK=1      Keep /tmp/xray-build-lite.* temporary directory after exit
		  GO_VERSION=...   Go toolchain version under .build_xray/ (default: ${GO_VERSION})
		EOF
		exit 0
		;;
esac

echo "-----------------------------------------------------------------"
echo "Building Xray-core Option B (Lite)"

# Prepare Go toolchain under .build_xray/
GO_TARBALL="${base_dir}/go${GO_VERSION}.linux-amd64.tar.gz"
if [ ! -x "${base_dir}/go/bin/go" ] || ! "${base_dir}/go/bin/go" version 2>/dev/null | grep -q "go${GO_VERSION} "; then
	rm -rf "${base_dir}/go"
	[ ! -f "${GO_TARBALL}" ] && \
		wget "https://dl.google.com/go/go${GO_VERSION}.linux-amd64.tar.gz" -O "${GO_TARBALL}"
	tar -C "${base_dir}" -xzf "${GO_TARBALL}"
fi

export PATH="${base_dir}/go/bin:${PATH}"
go version

echo "-----------------------------------------------------------------"

# Ensure Xray-core git cache exists
if [ ! -d "${base_dir}/Xray-core/.git" ]; then
	echo "Clone XTLS/Xray-core repo..."
	git clone https://github.com/XTLS/Xray-core.git "${base_dir}/Xray-core"
fi

if [ "${SKIP_FETCH}" != "1" ]; then
	git -C "${base_dir}/Xray-core" fetch --prune origin || true
	git -C "${base_dir}/Xray-core" fetch --tags origin || true
fi

if [ "${BUILD_REF}" = "tag" ]; then
	if [ -n "${BUILD_TAG}" ]; then
		VERSIONTAG="${BUILD_TAG}"
	else
		VERSIONTAG="$(git -C "${base_dir}/Xray-core" tag -l 'v*' --sort=-v:refname | head -n 1)"
		[ -z "${VERSIONTAG}" ] && VERSIONTAG="$(git -C "${base_dir}/Xray-core" describe --abbrev=0 --tags)"
	fi
	TARGET_REF="${VERSIONTAG}"
else
	TARGET_REF="origin/main"
	if ! git -C "${base_dir}/Xray-core" rev-parse --verify "${TARGET_REF}" >/dev/null 2>&1; then
		TARGET_REF="main"
	fi
	VERSIONTAG="$(git -C "${base_dir}/Xray-core" tag -l 'v*' --sort=-v:refname | head -n 1)"
	[ -z "${VERSIONTAG}" ] && VERSIONTAG="v0.0.0"
fi

COMMITHASH="$(git -C "${base_dir}/Xray-core" rev-parse --short=7 "${TARGET_REF}")"
VERSION_KEY="${VERSIONTAG}-${COMMITHASH}"
OUTDIR="${VERSION_KEY}-lite"

# Resolve versioned patch directory (supports real dirs, symlinks, and PATCH_DIR override)
if [ -n "${PATCH_DIR}" ]; then
	if [ "${PATCH_DIR#*/}" = "${PATCH_DIR}" ] && [ -d "${PATCH_ROOT}/${PATCH_DIR}" ]; then
		RESOLVED_PATCH_DIR="${PATCH_ROOT}/${PATCH_DIR}"
	elif [ -d "${PATCH_DIR}" ]; then
		RESOLVED_PATCH_DIR="$(cd "$(dirname "${PATCH_DIR}")" && pwd)/$(basename "${PATCH_DIR}")"
	elif [ -d "${PATCH_ROOT}/${PATCH_DIR}" ]; then
		RESOLVED_PATCH_DIR="${PATCH_ROOT}/${PATCH_DIR}"
	else
		echo "ERROR: Specified PATCH_DIR not found: ${PATCH_DIR}" >&2
		exit 1
	fi
else
	RESOLVED_PATCH_DIR="${PATCH_ROOT}/${VERSION_KEY}"
	if [ ! -d "${RESOLVED_PATCH_DIR}" ]; then
		LATEST_PATCH=""
		if [ -d "${PATCH_ROOT}" ]; then
			LATEST_PATCH="$(find "${PATCH_ROOT}" -mindepth 1 -maxdepth 1 \( -type d -o -type l \) -printf '%f\n' | sort -V | tail -n 1 || true)"
		fi
		echo "ERROR: Patch directory not found for ${VERSION_KEY}: ${RESOLVED_PATCH_DIR}" >&2
		if [ -n "${LATEST_PATCH}" ]; then
			echo "Hint: Test compatibility against the latest existing patch set (${LATEST_PATCH}):" >&2
			echo "  PATCH_DIR=${LATEST_PATCH} SKIP_FETCH=1 RUN_TESTS=1 CHECK_ONLY=1 ./$(basename "$0") ${VERSIONTAG}" >&2
			echo "If it passes cleanly, create a symlink instead of duplicating patches:" >&2
			echo "  ln -s ${LATEST_PATCH} ${RESOLVED_PATCH_DIR}" >&2
			echo "Otherwise, copy and adapt the patches into a new directory ${RESOLVED_PATCH_DIR}/." >&2
		fi
		exit 1
	fi
fi

PATCH_LINK_INFO=""
if [ -L "${RESOLVED_PATCH_DIR}" ]; then
	PATCH_LINK_INFO=" -> $(readlink "${RESOLVED_PATCH_DIR}")"
fi

echo "Build ref   : ${BUILD_REF} (${TARGET_REF})"
echo "Version tag : ${VERSIONTAG}"
echo "Commit hash : ${COMMITHASH}"
echo "Patch dir   : ${RESOLVED_PATCH_DIR}${PATCH_LINK_INFO}"
echo "Output dir  : ${OUTDIR}"

WORK_DIR="$(mktemp -d /tmp/xray-build-lite.XXXXXX)"
cleanup() {
	if [ "${KEEP_WORK}" != "1" ]; then
		rm -rf "${WORK_DIR}"
	else
		echo "Keeping work dir: ${WORK_DIR}"
	fi
}
trap cleanup EXIT

mkdir -p "${WORK_DIR}/src" "${WORK_DIR}/out"
git -C "${base_dir}/Xray-core" archive "${TARGET_REF}" | tar -x -C "${WORK_DIR}/src"

echo "Applying fancyss Xray patches from ${RESOLVED_PATCH_DIR}${PATCH_LINK_INFO}..."
PATCH_FILES=()
while IFS= read -r p; do
	PATCH_FILES+=("$p")
done < <(LC_ALL=C find -L "${RESOLVED_PATCH_DIR}" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort)

if [ "${#PATCH_FILES[@]}" -eq 0 ]; then
	echo "ERROR: No *.patch files found in ${RESOLVED_PATCH_DIR}" >&2
	exit 1
fi

for patch_file in "${PATCH_FILES[@]}"; do
	patch_name="$(basename "${patch_file}")"
	if ! (cd "${WORK_DIR}/src" && git apply --check "${patch_file}"); then
		echo "ERROR: Patch failed cleanly check: ${patch_file}" >&2
		echo "Upstream ${VERSION_KEY} changed context touched by ${patch_name}; create a new patch directory for ${VERSION_KEY} and refresh it." >&2
		exit 1
	fi
	(cd "${WORK_DIR}/src" && git apply "${patch_file}")
	echo "  [OK] ${patch_name}"
done
echo "All ${#PATCH_FILES[@]} patches applied successfully."

if [ "${RUN_TESTS}" = "1" ]; then
	echo "Running fancyss Go unit tests (-race)..."
	(
		cd "${WORK_DIR}/src"
		go test -race -v ./app/observatory/burst ./app/observatory/command ./app/router ./app/dispatcher ./proxy/freedom ./proxy/dokodemo ./proxy/mieru ./app/proxyman/command \
			-run 'TestDualTrack|TestFastTracker|TestStratified|TestHealthPing|TestObserverHotUpdate|TestObservatoryUpdateConfig|TestVNodeEventLog|TestSniffPreserves|TestFreedomPreservesOriginalIP|TestDokodemoPacketWriterPinsSniffOverriddenUDP|TestMieru|TestAddOutboundJSON'
	)
fi

build_one() {
	local arch="$1"
	local GOARM=""
	local GOARCH=""

	case "${arch}" in
		armv5)
			GOARM=5
			GOARCH=arm
			;;
		armv7)
			GOARM=7
			GOARCH=arm
			;;
		arm64)
			GOARM=""
			GOARCH=arm64
			;;
		amd64)
			GOARM=""
			GOARCH=amd64
			;;
		*)
			echo "Unknown arch: ${arch}" >&2
			exit 1
			;;
	esac

	local LDFLAGS="-s -w -buildid= -X github.com/xtls/xray-core/core.build=${COMMITHASH} -X 'github.com/xtls/xray-core/core.intro=A unified platform for anti-censorship. [fancyss-vnode:v2]'"
	echo "Compile xray (lite) ${arch} GOARM=${GOARM:-} GOARCH=${GOARCH}..."
	(
		cd "${WORK_DIR}/src"
		env CGO_ENABLED=0 GOOS=linux GOARM="${GOARM}" GOARCH="${GOARCH}" \
			go build -o "${WORK_DIR}/out/xray_${arch}" -trimpath -ldflags "${LDFLAGS}" ./main
	)
}

audit_arm64() {
	local bin="$1"
	local FORBIDDEN_RE='vishvananda/netlink|yuin/gopher-lua|layeh\.com/gopher-luar|pelletier/go-toml|gopkg\.in/yaml|libp2p/go-nat|huin/goupnp'
	if grep -a -qE "${FORBIDDEN_RE}" "${bin}"; then
		echo "ERROR: Forbidden trimmed dependency still present in xray_arm64!" >&2
		strings "${bin}" | grep -E "${FORBIDDEN_RE}" | head -n 20 >&2 || true
		exit 1
	fi
	if ! grep -a -q "xray-core/app/dns" "${bin}"; then
		echo "ERROR: Built-in app/dns missing from xray_arm64!" >&2
		exit 1
	fi
	if ! grep -a -q "xray-core/app/observatory/burst" "${bin}"; then
		echo "ERROR: Built-in app/observatory/burst missing from xray_arm64!" >&2
		exit 1
	fi
	if ! grep -a -q "xray-core/proxy/mieru" "${bin}"; then
		echo "ERROR: Built-in proxy/mieru missing from xray_arm64!" >&2
		exit 1
	fi
	if ! grep -a -q '\[fancyss-vnode:v2\]' "${bin}"; then
		echo "ERROR: Capability marker [fancyss-vnode:v2] missing from xray_arm64!" >&2
		exit 1
	fi
	echo "Dependency audit OK: netlink, gopher-lua, toml, yaml, go-nat/goupnp eliminated; app/dns, app/observatory/burst, proxy/mieru & [fancyss-vnode:v2] preserved."
}

if [ "${CHECK_ONLY}" = "1" ]; then
	build_one arm64
	RAW_ARM64="$(stat -c %s "${WORK_DIR}/out/xray_arm64")"
	audit_arm64 "${WORK_DIR}/out/xray_arm64"
	echo "CHECK_ONLY OK: ${VERSION_KEY} arm64 raw=${RAW_ARM64} (output dir untouched)"
	exit 0
fi

build_one armv5
build_one armv7
build_one arm64
if [ "${BUILD_AMD64:-0}" = "1" ]; then
	build_one amd64
	if [ -n "${AMD64_OUT:-}" ]; then
		cp -f "${WORK_DIR}/out/xray_amd64" "${AMD64_OUT}"
	fi
	rm -f "${WORK_DIR}/out/xray_amd64"
fi

echo "-----------------------------------------------------------------"
echo "RAW sizes (Option B / Lite):"
ls -l "${WORK_DIR}/out/"*
RAW_ARM64="$(stat -c %s "${WORK_DIR}/out/xray_arm64")"
RAW_ARMV7="$(stat -c %s "${WORK_DIR}/out/xray_armv7")"
RAW_ARMV5="$(stat -c %s "${WORK_DIR}/out/xray_armv5")"
echo "-----------------------------------------------------------------"

audit_arm64 "${WORK_DIR}/out/xray_arm64"

# Keep existing UPX policy:
# - arm64/armv7: upx-5.0.2
# - armv5:       upx-4.2.4
echo "Compressing with UPX (arm64/armv7: upx-5.0.2, armv5: upx-4.2.4)..."
upx-5.0.2 -q --lzma --ultra-brute "${WORK_DIR}/out/xray_arm64"
upx-5.0.2 -q --lzma --ultra-brute "${WORK_DIR}/out/xray_armv7"
upx-4.2.4 -q --lzma --ultra-brute "${WORK_DIR}/out/xray_armv5"

upx-5.0.2 -q -t "${WORK_DIR}/out/xray_arm64"
upx-5.0.2 -q -t "${WORK_DIR}/out/xray_armv7"
upx-4.2.4 -q -t "${WORK_DIR}/out/xray_armv5"

UPX_ARM64="$(stat -c %s "${WORK_DIR}/out/xray_arm64")"
UPX_ARMV7="$(stat -c %s "${WORK_DIR}/out/xray_armv7")"
UPX_ARMV5="$(stat -c %s "${WORK_DIR}/out/xray_armv5")"

(
	cd "${WORK_DIR}/out"
	md5sum xray_arm64 xray_armv5 xray_armv7 > md5sum.txt
	sha256sum xray_arm64 xray_armv5 xray_armv7 > sha256sum.txt
)

rm -rf "${DIR:?}/${OUTDIR}"
mv -f "${WORK_DIR}/out" "${DIR}/${OUTDIR}"

if [ "${APPLY_LATEST}" = "1" ]; then
	if [ "${BUILD_REF}" = "tag" ]; then
		echo -n "${OUTDIR}" > "${DIR}/latest_2.txt"
	else
		echo -n "${OUTDIR}" > "${DIR}/latest_2_main.txt"
	fi
fi

echo "-----------------------------------------------------------------"
echo "RESULT lite arm64 raw=${RAW_ARM64} upx=${UPX_ARM64}"
echo "RESULT lite armv7 raw=${RAW_ARMV7} upx=${UPX_ARMV7}"
echo "RESULT lite armv5 raw=${RAW_ARMV5} upx=${UPX_ARMV5}"
echo "done: ${DIR}/${OUTDIR}"
