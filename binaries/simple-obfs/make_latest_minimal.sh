#!/usr/bin/env bash
# Build minimal static obfs-local (simple-obfs v0.0.5 + libev) for fancyss platforms.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIBEV_VER="${LIBEV_VER:-4.33}"
OBFS_VER="${OBFS_VER:-0.0.5}"
ZIG_BIN="${ZIG_BIN:-/home/sadog/.local/zig/zig-x86_64-linux-0.15.2/zig}"
UPX5="${UPX5:-/home/sadog/project/upx/upx-5.0.2}"
UPX4="${UPX4:-/home/sadog/project/upx/upx-4.2.4}"
JOBS="${JOBS:-$(nproc)}"

OUT_VER="v${OBFS_VER}-minimal"
OUT_DIR="${SCRIPT_DIR}/${OUT_VER}"
CACHE_DIR="${SCRIPT_DIR}/.cache"
WORK_DIR="$(mktemp -d /tmp/obfs-minimal-build.XXXXXX)"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${CACHE_DIR}" "${OUT_DIR}"

LIBEV_TAR="${CACHE_DIR}/libev-${LIBEV_VER}.tar.gz"
if [ ! -s "${LIBEV_TAR}" ]; then
	echo "==> Downloading libev-${LIBEV_VER}.tar.gz ..."
	curl -fL --retry 3 -o "${LIBEV_TAR}.tmp" "http://dist.schmorp.de/libev/Attic/libev-${LIBEV_VER}.tar.gz" \
		|| curl -fL --retry 3 -o "${LIBEV_TAR}.tmp" "http://dist.schmorp.de/libev/libev-${LIBEV_VER}.tar.gz" \
		|| curl -fL --retry 3 -o "${LIBEV_TAR}.tmp" "https://fossies.org/linux/misc/libev-${LIBEV_VER}.tar.gz"
	mv -f "${LIBEV_TAR}.tmp" "${LIBEV_TAR}"
fi

OBFS_SRC="${CACHE_DIR}/simple-obfs-${OBFS_VER}"
if [ ! -d "${OBFS_SRC}/src" ] || [ ! -d "${OBFS_SRC}/libcork/include" ]; then
	echo "==> Cloning simple-obfs v${OBFS_VER} with submodules ..."
	rm -rf "${OBFS_SRC}"
	git clone --depth 1 --recurse-submodules -b "v${OBFS_VER}" https://github.com/shadowsocks/simple-obfs.git "${OBFS_SRC}"
fi

build_target() {
	local name="$1" zig_target="$2" cpu="$3" host_triple="$4" upx_bin="$5"
	local tdir="${WORK_DIR}/${name}"
	local prefix="${tdir}/prefix"
	local wrap="${tdir}/wrap"
	mkdir -p "${tdir}" "${prefix}" "${wrap}"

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

	echo "==> Building obfs-local ${name} (${zig_target}, cpu=${cpu})"

	# 1. libev
	tar -xf "${LIBEV_TAR}" -C "${tdir}"
	(
		cd "${tdir}/libev-${LIBEV_VER}"
		CC="${wrap}/cc" AR="${wrap}/ar" RANLIB="${wrap}/ranlib" \
		CFLAGS="${common_cflags}" \
		./configure --host="${host_triple}" --disable-shared --enable-static --prefix="${prefix}" >/dev/null
		make -j"${JOBS}" >/dev/null
		make install >/dev/null
	)

	# 2. simple-obfs (obfs-local only)
	cp -a "${OBFS_SRC}" "${tdir}/simple-obfs"
	(
		cd "${tdir}/simple-obfs"
		[ -f configure ] || ./autogen.sh >/dev/null 2>&1
		CC="${wrap}/cc" AR="${wrap}/ar" RANLIB="${wrap}/ranlib" \
		CFLAGS="${common_cflags} -Wno-error -Wno-unused-but-set-variable -I${prefix}/include" \
		LDFLAGS="-static -Wl,--gc-sections -Wl,--strip-all -L${prefix}/lib" \
		./configure \
			--host="${host_triple}" \
			--disable-documentation \
			--disable-ssp \
			--with-ev="${prefix}" >/dev/null
		make -j"${JOBS}" -C libcork >/dev/null
		local shim_ld=""
		if [ "${name}" = "armv5te" ]; then
			cat > "${tdir}/armv5_sync_shim.c" <<'SHIMEOF'
#include <stdint.h>
#include <pthread.h>
static pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER;
void shim_sync_synchronize(void) __asm__("__sync_synchronize");
void shim_sync_synchronize(void) { pthread_mutex_lock(&m); pthread_mutex_unlock(&m); }
uint32_t shim_cas_4(volatile void *p, uint32_t o, uint32_t n) __asm__("__sync_val_compare_and_swap_4");
uint32_t shim_cas_4(volatile void *p, uint32_t o, uint32_t n) {
	pthread_mutex_lock(&m); uint32_t c = *(volatile uint32_t *)p;
	if (c == o) *(volatile uint32_t *)p = n;
	pthread_mutex_unlock(&m); return c;
}
SHIMEOF
			"${wrap}/cc" ${common_cflags} -fno-builtin -c "${tdir}/armv5_sync_shim.c" -o "${tdir}/armv5_sync_shim.o"
			shim_ld="${tdir}/armv5_sync_shim.o"
		fi
		make -j"${JOBS}" -C src obfs-local LDFLAGS="${shim_ld} -static -all-static -Wl,--gc-sections -Wl,--strip-all -L${prefix}/lib" >/dev/null

		local out_bin="${OUT_DIR}/obfs-local_${name}"
		cp -f src/obfs-local "${out_bin}"
		chmod +x "${out_bin}"
		file "${out_bin}"

		local raw_sz
		raw_sz="$(stat -c %s "${out_bin}")"
		"${upx_bin}" -q --lzma --ultra-brute "${out_bin}"
		"${upx_bin}" -q -t "${out_bin}"
		local upx_sz
		upx_sz="$(stat -c %s "${out_bin}")"
		echo "RESULT obfs-local ${name}: raw=${raw_sz} upx=${upx_sz} ($((upx_sz / 1024)) KB)"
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
	md5sum obfs-local_* > md5sum.txt
	sha256sum obfs-local_* > sha256sum.txt
)
ls -lh "${OUT_DIR}"
