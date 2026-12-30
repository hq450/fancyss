#!/usr/bin/env bash
# Build minimal static curl-fancyss (HTTP/HTTPS/SOCKS5 + mbedTLS 3.6 + zlib)
# for all fancyss platforms: aarch64, armv7hf, armv7a, armv5te.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CURL_VER="${CURL_VER:-8.24.0}"
MBEDTLS_VER="${MBEDTLS_VER:-3.6.3.1}"
ZLIB_VER="${ZLIB_VER:-1.3.1}"
ZIG_BIN="${ZIG_BIN:-/home/sadog/.local/zig/zig-x86_64-linux-0.15.2/zig}"
UPX5="${UPX5:-/home/sadog/project/upx/upx-5.0.2}"
UPX4="${UPX4:-/home/sadog/project/upx/upx-4.2.4}"
JOBS="${JOBS:-$(nproc)}"

OUT_VER="v${CURL_VER}-minimal"
OUT_DIR="${SCRIPT_DIR}/${OUT_VER}"
CACHE_DIR="${SCRIPT_DIR}/.cache"
WORK_DIR="$(mktemp -d /tmp/curl-minimal-build.XXXXXX)"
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

CURL_TAR="${CACHE_DIR}/curl-${CURL_VER}.tar.xz"
MBEDTLS_TAR="${CACHE_DIR}/mbedtls-${MBEDTLS_VER}.tar.bz2"
ZLIB_TAR="${CACHE_DIR}/zlib-${ZLIB_VER}.tar.gz"

fetch_if_missing "https://github.com/curl/curl/releases/download/curl-${CURL_VER//./_}/curl-${CURL_VER}.tar.xz" "${CURL_TAR}"
fetch_if_missing "https://github.com/Mbed-TLS/mbedtls/releases/download/v${MBEDTLS_VER}/mbedtls-${MBEDTLS_VER}.tar.bz2" "${MBEDTLS_TAR}"
fetch_if_missing "https://github.com/madler/zlib/releases/download/v${ZLIB_VER}/zlib-${ZLIB_VER}.tar.gz" "${ZLIB_TAR}"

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

	local common_cflags="-Os -ffunction-sections -fdata-sections -fomit-frame-pointer -DNDEBUG"

	echo "=========================================="
	echo "==> Building ${name} (${zig_target}, cpu=${cpu})"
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

	# 2. mbedTLS 3.6 (client-only minimal TLS 1.2 + TLS 1.3)
	tar -xf "${MBEDTLS_TAR}" -C "${tdir}"
	(
		cd "${tdir}/mbedtls-${MBEDTLS_VER}"
		python3 scripts/config.py unset MBEDTLS_SSL_SRV_C || true
		python3 scripts/config.py unset MBEDTLS_SSL_PROTO_DTLS || true
		python3 scripts/config.py unset MBEDTLS_SSL_DTLS_ANTI_REPLAY || true
		python3 scripts/config.py unset MBEDTLS_SSL_DTLS_HELLO_VERIFY || true
		python3 scripts/config.py unset MBEDTLS_SSL_DTLS_CLIENT_PORT_REUSE || true
		python3 scripts/config.py unset MBEDTLS_SSL_DTLS_CONNECTION_ID || true
		python3 scripts/config.py unset MBEDTLS_SSL_COOKIE_C || true
		python3 scripts/config.py unset MBEDTLS_DEBUG_C || true
		python3 scripts/config.py unset MBEDTLS_SELF_TEST || true
		python3 scripts/config.py unset MBEDTLS_CAMELLIA_C || true
		python3 scripts/config.py unset MBEDTLS_ARIA_C || true
		python3 scripts/config.py unset MBEDTLS_DES_C || true
		python3 scripts/config.py unset MBEDTLS_RIPEMD160_C || true
		python3 scripts/config.py unset MBEDTLS_NIST_KW_C || true
		python3 scripts/config.py unset MBEDTLS_X509_CREATE_C || true
		python3 scripts/config.py unset MBEDTLS_X509_CRT_WRITE_C || true
		python3 scripts/config.py unset MBEDTLS_X509_CSR_WRITE_C || true
		python3 scripts/config.py unset MBEDTLS_PK_WRITE_C || true
		python3 scripts/config.py unset MBEDTLS_PEM_WRITE_C || true
		python3 scripts/config.py unset MBEDTLS_SSL_CACHE_C || true
		python3 scripts/config.py unset MBEDTLS_VERSION_FEATURES || true
		python3 scripts/config.py set MBEDTLS_SSL_PROTO_TLS1_2 || true
		python3 scripts/config.py set MBEDTLS_SSL_PROTO_TLS1_3 || true
		python3 scripts/config.py set MBEDTLS_SSL_CLI_C || true

		cmake -S . -B build \
			-DCMAKE_SYSTEM_NAME=Linux \
			-DCMAKE_C_COMPILER="${wrap}/cc" \
			-DCMAKE_AR="${wrap}/ar" \
			-DCMAKE_RANLIB="${wrap}/ranlib" \
			-DCMAKE_C_FLAGS="${common_cflags}" \
			-DCMAKE_INSTALL_PREFIX="${prefix}" \
			-DENABLE_TESTING=OFF \
			-DENABLE_PROGRAMS=OFF \
			-DUSE_SHARED_MBEDTLS_LIBRARY=OFF \
			-DUSE_STATIC_MBEDTLS_LIBRARY=ON >/dev/null
		cmake --build build -j"${JOBS}" >/dev/null
		cmake --install build >/dev/null
	)

	# 3. curl minimal (HTTP/HTTPS/SOCKS5/IPv6/threaded-resolver)
	tar -xf "${CURL_TAR}" -C "${tdir}"
	(
		cd "${tdir}/curl-${CURL_VER}"
		CC="${wrap}/cc" AR="${wrap}/ar" RANLIB="${wrap}/ranlib" \
		CFLAGS="${common_cflags} -I${prefix}/include" \
		CPPFLAGS="-I${prefix}/include" \
		LDFLAGS="-static -Wl,--gc-sections -L${prefix}/lib" \
		LIBS="-lmbedtls -lmbedx509 -lmbedcrypto -lz" \
		./configure \
			--host="${host_triple}" \
			--disable-shared --enable-static \
			--with-mbedtls="${prefix}" \
			--with-zlib="${prefix}" \
			--with-ca-bundle=/etc/ssl/certs/ca-certificates.crt \
			--without-libpsl \
			--without-libidn2 \
			--without-nghttp2 \
			--without-nghttp3 \
			--without-ngtcp2 \
			--without-brotli \
			--without-zstd \
			--without-libssh2 \
			--without-libssh \
			--enable-http \
			--enable-proxy \
			--enable-ipv6 \
			--enable-cookies \
			--enable-threaded-resolver \
			--disable-ftp \
			--disable-file \
			--disable-ldap \
			--disable-ldaps \
			--disable-rtsp \
			--disable-dict \
			--disable-telnet \
			--disable-tftp \
			--disable-pop3 \
			--disable-imap \
			--disable-smtp \
			--disable-gopher \
			--disable-mqtt \
			--disable-websockets \
			--disable-ipfs \
			--disable-manual \
			--disable-docs \
			--disable-unix-sockets \
			--disable-alt-svc \
			--disable-hsts \
			--disable-libcurl-option \
			--disable-doh \
			--disable-mime \
			--disable-dateparse \
			--disable-netrc \
			--disable-dnsshuffle \
			--disable-sspi \
			--disable-kerberos-auth \
			--disable-negotiate-auth \
			--disable-aws \
			--disable-bearer-auth \
			--disable-digest-auth >/dev/null
		make -j"${JOBS}" LDFLAGS="-static -all-static -Wl,--gc-sections -Wl,--strip-all -L${prefix}/lib" >/dev/null

		local out_bin="${OUT_DIR}/curl_${name}"
		cp -f src/curl "${out_bin}"
		chmod +x "${out_bin}"
		file "${out_bin}"

		local raw_sz
		raw_sz="$(stat -c %s "${out_bin}")"
		if [ -n "${upx_bin}" ]; then
			"${upx_bin}" -q --lzma --ultra-brute "${out_bin}"
			"${upx_bin}" -q -t "${out_bin}"
			local upx_sz
			upx_sz="$(stat -c %s "${out_bin}")"
			echo "RESULT curl ${name}: raw=${raw_sz} upx=${upx_sz} ($((upx_sz / 1024)) KB)"
		else
			echo "RESULT curl ${name}: raw=${raw_sz} ($((raw_sz / 1024)) KB, UPX skipped for Linux 2.6.36 SMP safety)"
		fi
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
		armv5te) build_target armv5te arm-linux-musleabi   arm926ej_s  arm-linux-musleabi   "" ;;
		*) echo "unsupported target: ${t}" >&2; exit 1 ;;
	esac
done

(
	cd "${OUT_DIR}"
	md5sum curl_* > md5sum.txt
	sha256sum curl_* > sha256sum.txt
)
echo "Done! Artifacts in ${OUT_DIR}:"
ls -lh "${OUT_DIR}"
