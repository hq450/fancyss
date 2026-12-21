#!/usr/bin/env bash
# Build trimmed static SmartDNS (Release48.5) with minimal OpenSSL 3.5 LTS (TLS 1.2/1.3 + QUIC/H3)
# for all fancyss platforms: arm64, armv7hf, armv7a, armv5te.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SMARTDNS_TAG="${SMARTDNS_TAG:-Release48.5}"
SMARTDNS_VER_STR="${SMARTDNS_VER_STR:-1.2026.11.20-0147 (Release48.5-fss3)}"
PATCH_DIR="${SCRIPT_DIR}/patches"
OPENSSL_VER="${OPENSSL_VER:-3.5.10}"
ZLIB_VER="${ZLIB_VER:-1.3.1}"
ZIG_BIN="${ZIG_BIN:-/home/sadog/.local/zig/zig-x86_64-linux-0.15.2/zig}"
UPX5="${UPX5:-/home/sadog/project/upx/upx-5.0.2}"
UPX4="${UPX4:-/home/sadog/project/upx/upx-4.2.4}"
JOBS="${JOBS:-$(nproc)}"

OUT_VER="v48.5-minimal"
OUT_DIR="${SCRIPT_DIR}/${OUT_VER}"
CACHE_DIR="${SCRIPT_DIR}/.cache"
WORK_DIR="$(mktemp -d /tmp/smartdns-minimal-build.XXXXXX)"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${CACHE_DIR}" "${OUT_DIR}"

for bin in "${ZIG_BIN}" "${UPX5}" "${UPX4}"; do
	[ -x "${bin}" ] || { echo "error: missing executable ${bin}" >&2; exit 1; }
done

fetch_if_missing() {
	local url="$1" dest="$2"
	if [ ! -s "${dest}" ]; then
		echo "==> Downloading $(basename "${dest}") ..."
		curl -fL --retry 3 --retry-delay 2 -o "${dest}.tmp" "${url}"
		mv -f "${dest}.tmp" "${dest}"
	fi
}

SMARTDNS_TAR="${CACHE_DIR}/smartdns-${SMARTDNS_TAG}.tar.gz"
OPENSSL_TAR="${CACHE_DIR}/openssl-${OPENSSL_VER}.tar.gz"
ZLIB_TAR="${CACHE_DIR}/zlib-${ZLIB_VER}.tar.gz"

fetch_if_missing "https://github.com/pymumu/smartdns/archive/refs/tags/${SMARTDNS_TAG}.tar.gz" "${SMARTDNS_TAR}"
fetch_if_missing "https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VER}/openssl-${OPENSSL_VER}.tar.gz" "${OPENSSL_TAR}"
# Reuse curl's cached zlib if present
if [ -s "${SCRIPT_DIR}/../curl/.cache/zlib-${ZLIB_VER}.tar.gz" ] && [ ! -s "${ZLIB_TAR}" ]; then
	cp -f "${SCRIPT_DIR}/../curl/.cache/zlib-${ZLIB_VER}.tar.gz" "${ZLIB_TAR}"
else
	fetch_if_missing "https://github.com/madler/zlib/releases/download/v${ZLIB_VER}/zlib-${ZLIB_VER}.tar.gz" "${ZLIB_TAR}"
fi

# Pin the archives used to reproduce the bundled patch set. A custom
# upstream version requires an explicit change of the source lock.
(
	cd "$CACHE_DIR"
	sha256sum -c "$SCRIPT_DIR/sources.sha256"
)
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}"
build_target() {
	local name="$1" zig_target="$2" cpu="$3" ossl_target="$4" ossl_extra="$5" upx_bin="$6"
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

	local common_cflags="-ffile-prefix-map=${tdir}=. -Os -ffunction-sections -fdata-sections -fomit-frame-pointer -fno-unwind-tables -fno-asynchronous-unwind-tables -DNDEBUG"

	echo "=========================================="
	echo "==> Building smartdns ${name} (${zig_target}, cpu=${cpu})"
	echo "=========================================="

	# 1. zlib
	tar -xf "${ZLIB_TAR}" -C "${tdir}"
	(
		cd "${tdir}/zlib-${ZLIB_VER}"
		CC="${wrap}/cc" AR="${wrap}/ar" RANLIB="${wrap}/ranlib" \
		CFLAGS="${common_cflags}" \
		./configure --static --prefix="${prefix}" >/dev/null
		make -j"${JOBS}" libz.a >/dev/null
		make install >/dev/null
	)

	# 2. Trimmed OpenSSL 3.5 LTS (TLS 1.2 + TLS 1.3 + QUIC/H3, zero legacy/unused bloat)
	tar -xf "${OPENSSL_TAR}" -C "${tdir}"
	(
		cd "${tdir}/openssl-${OPENSSL_VER}"
		CC="${wrap}/cc" AR="${wrap}/ar" RANLIB="${wrap}/ranlib" \
		./Configure "${ossl_target}" ${ossl_extra} \
			--prefix="${prefix}" \
			--libdir=lib \
			no-shared \
			no-module \
			no-engine \
			no-dso \
			no-legacy \
			no-tests \
			no-apps \
			no-docs \
			no-cms \
			no-ts \
			no-ocsp \
			no-srp \
			no-camellia \
			no-aria \
			no-idea \
			no-seed \
			no-sm2 \
			no-sm3 \
			no-sm4 \
			no-bf \
			no-cast \
			no-rc2 \
			no-rc4 \
			no-des \
			no-md2 \
			no-md4 \
			no-mdc2 \
			no-rmd160 \
			no-whirlpool \
			no-comp \
			no-gost \
			no-dtls \
			no-ssl3 \
			no-tls1 \
			no-tls1_1 \
			no-ui-console \
			no-async \
			no-sctp \
			no-ct \
			no-cmp \
			no-http \
			no-nextprotoneg \
			no-psk \
			no-rfc3779 \
			no-uplink \
			no-acvp-tests \
			no-fips \
			no-filenames \
			no-err \
			no-ml-dsa \
			no-slh-dsa \
			no-ec2m \
			no-dsa \
			no-scrypt \
			no-argon2 \
			no-blake2 \
			no-siphash \
			no-siv \
			no-ocb \
			${common_cflags} >/dev/null
		make -j"${JOBS}" build_libs >/dev/null
		make install_dev >/dev/null
	)

	# 3. SmartDNS (static musl, gc-sections, stripped, no -rdynamic, no unwind tables)
	tar -xf "${SMARTDNS_TAR}" -C "${tdir}"
	if [ -d "${PATCH_DIR}" ]; then
		for pf in "${PATCH_DIR}"/*.patch; do
			[ -f "${pf}" ] || continue
			echo "==> Applying patch $(basename "${pf}") ..."
			patch -d "${tdir}/smartdns-${SMARTDNS_TAG}" -p1 < "${pf}"
		done
	fi
	(
		cd "${tdir}/smartdns-${SMARTDNS_TAG}/src"
		# Remove -rdynamic, --whole-archive -lpthread, and -latomic (musl/clang builtins handle atomics)
		sed -i 's/-Wl,--whole-archive -lpthread -Wl,--no-whole-archive/-lpthread/g' Makefile
		sed -i 's/ -rdynamic//g' Makefile
		sed -i 's/-fno-omit-frame-pointer//g' Makefile
		sed -i 's/-funwind-tables//g' Makefile
		sed -i 's/override CFLAGS += -DHAVE_UNWIND_BACKTRACE//g' Makefile

		local shim_objs=""
		if [ "${name}" = "armv5te" ]; then
			cat > "${tdir}/armv5_sync_shim.c" <<'SHIMEOF'
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <pthread.h>

#define SHIM_BUCKETS 64
static pthread_mutex_t shim_locks[SHIM_BUCKETS] = {
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER, PTHREAD_MUTEX_INITIALIZER
};

static inline pthread_mutex_t *lock_for(const volatile void *p) {
	return &shim_locks[(((uintptr_t)p) >> 3) & (SHIM_BUCKETS - 1)];
}

void shim_sync_synchronize(void) __asm__("__sync_synchronize");
void shim_sync_synchronize(void) {
	pthread_mutex_lock(&shim_locks[0]);
	pthread_mutex_unlock(&shim_locks[0]);
}

bool shim_atomic_is_lock_free(size_t size, const volatile void *ptr) __asm__("__atomic_is_lock_free");
bool shim_atomic_is_lock_free(size_t size, const volatile void *ptr) {
	(void)size; (void)ptr;
	return false;
}

#define DEFINE_SYNC_OPS(BITS, TYPE) \
TYPE shim_val_cas_##BITS(volatile void *p, TYPE oldv, TYPE newv) __asm__("__sync_val_compare_and_swap_" #BITS); \
TYPE shim_val_cas_##BITS(volatile void *p, TYPE oldv, TYPE newv) { \
	pthread_mutex_t *m = lock_for(p); pthread_mutex_lock(m); \
	TYPE cur = *(volatile TYPE *)p; \
	if (cur == oldv) *(volatile TYPE *)p = newv; \
	pthread_mutex_unlock(m); return cur; \
} \
bool shim_bool_cas_##BITS(volatile void *p, TYPE oldv, TYPE newv) __asm__("__sync_bool_compare_and_swap_" #BITS); \
bool shim_bool_cas_##BITS(volatile void *p, TYPE oldv, TYPE newv) { \
	return shim_val_cas_##BITS(p, oldv, newv) == oldv; \
} \
TYPE shim_tas_##BITS(volatile void *p, TYPE v) __asm__("__sync_lock_test_and_set_" #BITS); \
TYPE shim_tas_##BITS(volatile void *p, TYPE v) { \
	pthread_mutex_t *m = lock_for(p); pthread_mutex_lock(m); \
	TYPE cur = *(volatile TYPE *)p; *(volatile TYPE *)p = v; \
	pthread_mutex_unlock(m); return cur; \
} \
TYPE shim_add_##BITS(volatile void *p, TYPE v) __asm__("__sync_fetch_and_add_" #BITS); \
TYPE shim_add_##BITS(volatile void *p, TYPE v) { \
	pthread_mutex_t *m = lock_for(p); pthread_mutex_lock(m); \
	TYPE cur = *(volatile TYPE *)p; *(volatile TYPE *)p = cur + v; \
	pthread_mutex_unlock(m); return cur; \
} \
TYPE shim_sub_##BITS(volatile void *p, TYPE v) __asm__("__sync_fetch_and_sub_" #BITS); \
TYPE shim_sub_##BITS(volatile void *p, TYPE v) { \
	pthread_mutex_t *m = lock_for(p); pthread_mutex_lock(m); \
	TYPE cur = *(volatile TYPE *)p; *(volatile TYPE *)p = cur - v; \
	pthread_mutex_unlock(m); return cur; \
} \
TYPE shim_or_##BITS(volatile void *p, TYPE v) __asm__("__sync_fetch_and_or_" #BITS); \
TYPE shim_or_##BITS(volatile void *p, TYPE v) { \
	pthread_mutex_t *m = lock_for(p); pthread_mutex_lock(m); \
	TYPE cur = *(volatile TYPE *)p; *(volatile TYPE *)p = cur | v; \
	pthread_mutex_unlock(m); return cur; \
} \
TYPE shim_and_##BITS(volatile void *p, TYPE v) __asm__("__sync_fetch_and_and_" #BITS); \
TYPE shim_and_##BITS(volatile void *p, TYPE v) { \
	pthread_mutex_t *m = lock_for(p); pthread_mutex_lock(m); \
	TYPE cur = *(volatile TYPE *)p; *(volatile TYPE *)p = cur & v; \
	pthread_mutex_unlock(m); return cur; \
} \
TYPE shim_xor_##BITS(volatile void *p, TYPE v) __asm__("__sync_fetch_and_xor_" #BITS); \
TYPE shim_xor_##BITS(volatile void *p, TYPE v) { \
	pthread_mutex_t *m = lock_for(p); pthread_mutex_lock(m); \
	TYPE cur = *(volatile TYPE *)p; *(volatile TYPE *)p = cur ^ v; \
	pthread_mutex_unlock(m); return cur; \
}

DEFINE_SYNC_OPS(1, uint8_t)
DEFINE_SYNC_OPS(2, uint16_t)
DEFINE_SYNC_OPS(4, uint32_t)
DEFINE_SYNC_OPS(8, uint64_t)
SHIMEOF
			"${wrap}/cc" ${common_cflags} -fno-builtin -c "${tdir}/armv5_sync_shim.c" -o "${tdir}/armv5_sync_shim.o"
			shim_objs="${tdir}/armv5_sync_shim.o"
		fi

		make -j"${JOBS}" \
			CC="${wrap}/cc" \
			AR="${wrap}/ar" \
			STATIC=yes \
			WITH_ZLIB=1 \
			NO_GIT_VER=1 \
			VER="${SMARTDNS_VER_STR}" \
			CFLAGS="${common_cflags} -Wno-date-time -Wall -Wstrict-prototypes -I${prefix}/include" \
			LDFLAGS="-L${prefix}/lib" \
			EXTRA_LDFLAGS="${shim_objs} -L${prefix}/lib -lz -Wl,--gc-sections -Wl,--strip-all" \
			smartdns >/dev/null

		local out_bin="${OUT_DIR}/smartdns_${name}"
		cp -f smartdns "${out_bin}"
		chmod +x "${out_bin}"
		file "${out_bin}"

		local raw_sz
		raw_sz="$(stat -c %s "${out_bin}")"
		"${upx_bin}" -q --lzma --ultra-brute "${out_bin}"
		"${upx_bin}" -q -t "${out_bin}"
		local upx_sz
		upx_sz="$(stat -c %s "${out_bin}")"
		echo "RESULT smartdns ${name}: raw=${raw_sz} upx=${upx_sz} ($((upx_sz / 1024)) KB)"
	)
}

TARGETS=("$@")
if [ ${#TARGETS[@]} -eq 0 ]; then
	TARGETS=(arm64 armv7hf armv7a armv5te)
fi

for t in "${TARGETS[@]}"; do
	case "${t}" in
		arm64)   build_target arm64   aarch64-linux-musl   generic     linux-aarch64 ""       "${UPX5}" ;;
		armv7hf) build_target armv7hf arm-linux-musleabihf cortex_a9   linux-armv4   "no-asm" "${UPX5}" ;;
		armv7a)  build_target armv7a  arm-linux-musleabi   mpcorenovfp linux-armv4   "no-asm" "${UPX5}" ;;
		armv5te) build_target armv5te arm-linux-musleabi   arm926ej_s  linux-armv4   "no-asm" "${UPX4}" ;;
		*) echo "unsupported target: ${t}" >&2; exit 1 ;;
	esac
done

(
	cd "${OUT_DIR}"
	md5sum smartdns_* > md5sum.txt
	sha256sum smartdns_* > sha256sum.txt
)
echo "Done! Artifacts in ${OUT_DIR}:"
ls -lh "${OUT_DIR}"
