#!/usr/bin/env bash
# Build minimal static haveged (v1.9.27) for fancyss platforms.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HAVEGED_VER="${HAVEGED_VER:-1.9.27}"
ZIG_BIN="${ZIG_BIN:-/home/sadog/.local/zig/zig-x86_64-linux-0.15.2/zig}"
UPX5="${UPX5:-/home/sadog/project/upx/upx-5.0.2}"
UPX4="${UPX4:-/home/sadog/project/upx/upx-4.2.4}"
JOBS="${JOBS:-$(nproc)}"

OUT_VER="v${HAVEGED_VER}-minimal"
OUT_DIR="${SCRIPT_DIR}/${OUT_VER}"
CACHE_DIR="${SCRIPT_DIR}/.cache"
WORK_DIR="$(mktemp -d /tmp/haveged-minimal-build.XXXXXX)"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${CACHE_DIR}" "${OUT_DIR}"

HAVEGED_TAR="${CACHE_DIR}/haveged-${HAVEGED_VER}.tar.gz"
if [ ! -s "${HAVEGED_TAR}" ]; then
	echo "==> Downloading haveged-${HAVEGED_VER}.tar.gz ..."
	curl -fL --retry 3 -o "${HAVEGED_TAR}.tmp" "https://github.com/jirka-h/haveged/archive/refs/tags/v${HAVEGED_VER}.tar.gz"
	mv -f "${HAVEGED_TAR}.tmp" "${HAVEGED_TAR}"
fi

build_target() {
	local name="$1" zig_target="$2" cpu="$3" host_triple="$4" upx_bin="$5"
	local tdir="${WORK_DIR}/${name}"
	local wrap="${tdir}/wrap"
	mkdir -p "${tdir}" "${wrap}"

	cat > "${wrap}/cc" <<EOF
#!/usr/bin/env bash
exec "${ZIG_BIN}" cc -target "${zig_target}" -mcpu="${cpu}" "\$@"
EOF
	cat > "${wrap}/ar" <<EOF
#!/usr/bin/env bash
exec "${ZIG_BIN}" ar "\$@"
EOF
	cat > "${wrap}/ranlib" <<EOF
#!/usr/bin/env bash
exec "${ZIG_BIN}" ranlib "\$@"
EOF
	chmod +x "${wrap}/cc" "${wrap}/ar" "${wrap}/ranlib"

	local common_cflags="-Os -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-unwind-tables -fno-asynchronous-unwind-tables -DNDEBUG"

	echo "==> Building haveged ${name} (${zig_target}, cpu=${cpu})"
	tar -xf "${HAVEGED_TAR}" -C "${tdir}"
	(
		cd "${tdir}/haveged-${HAVEGED_VER}"
		[ -f configure ] || autoreconf -fi >/dev/null 2>&1
		CC="${wrap}/cc" AR="${wrap}/ar" RANLIB="${wrap}/ranlib" \
		CFLAGS="${common_cflags}" \
		LDFLAGS="-static -Wl,--gc-sections -Wl,--strip-all" \
		./configure \
			--host="${host_triple}" \
			--disable-shared \
			--enable-static \
			--enable-daemon=yes \
			--enable-nistest=no \
			--enable-olt=no \
			--enable-diagnostic=no \
			--enable-threads=no >/dev/null
		make -j"${JOBS}" -C src LDFLAGS="-static -all-static -Wl,--gc-sections -Wl,--strip-all" haveged >/dev/null

		local out_bin="${OUT_DIR}/haveged_${name}"
		cp -f src/haveged "${out_bin}"
		chmod +x "${out_bin}"
		file "${out_bin}"

		local raw_sz
		raw_sz="$(stat -c %s "${out_bin}")"
		"${upx_bin}" -q --lzma --ultra-brute "${out_bin}"
		"${upx_bin}" -q -t "${out_bin}"
		local upx_sz
		upx_sz="$(stat -c %s "${out_bin}")"
		echo "RESULT haveged ${name}: raw=${raw_sz} upx=${upx_sz} ($((upx_sz / 1024)) KB)"
	)
}

TARGETS=("$@")
if [ ${#TARGETS[@]} -eq 0 ]; then
	TARGETS=(arm64 armv7hf armv7a armv5te)
fi

for t in "${TARGETS[@]}"; do
	case "${t}" in
		arm64)   build_target arm64   aarch64-linux-musl   generic     aarch64-linux-musl   "${UPX5}" ;;
		armv7hf) build_target armv7hf arm-linux-musleabihf cortex_a9   arm-linux-musleabihf "${UPX5}" ;;
		armv7a)  build_target armv7a  arm-linux-musleabi   mpcorenovfp arm-linux-musleabi   "${UPX5}" ;;
		armv5te) build_target armv5te arm-linux-musleabi   arm926ej_s  arm-linux-musleabi   "${UPX4}" ;;
		*) echo "unsupported target: ${t}" >&2; exit 1 ;;
	esac
done

(
	cd "${OUT_DIR}"
	md5sum haveged_* > md5sum.txt
	sha256sum haveged_* > sha256sum.txt
)
ls -lh "${OUT_DIR}"
