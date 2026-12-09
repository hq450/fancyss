#!/usr/bin/env bash

set -e
cd "$(dirname "$0")"

PROJECT="klzgrad/naiveproxy"
BIN_NAME="naive"
BIN_NAME_IN_ARCHIVE_PATTERN="$BIN_NAME"
FILE_NAME_PATTERN="naiveproxy-v{version}-{file_arch}.tar.xz"

find_strip_for_elf() {
  local bin="$1"
  local info cand
  info="$(file -b "${bin}" 2>/dev/null || true)"
  case "${info}" in
    *aarch64*|*ARM\ aarch64*)
      for cand in \
        "${STRIP_ARM64:-}" \
        llvm-strip \
        aarch64-linux-gnu-strip \
        aarch64-linux-musl-strip \
        aarch64-openwrt-linux-musl-strip \
        /opt/openwrt-gcc840_musl.aarch64/bin/aarch64-openwrt-linux-musl-strip \
        /opt/openwrt-gcc750_musl1124.aarch64/bin/aarch64-openwrt-linux-musl-strip \
        /home/sadog/merlin/aarch64-linux-musl-cross/bin/aarch64-linux-musl-strip; do
        [ -n "${cand}" ] || continue
        if command -v "${cand}" >/dev/null 2>&1; then
          command -v "${cand}"
          return 0
        elif [ -x "${cand}" ]; then
          echo "${cand}"
          return 0
        fi
      done
      ;;
    *ARM*)
      for cand in \
        "${STRIP_ARM:-}" \
        llvm-strip \
        arm-linux-gnueabi-strip \
        arm-linux-gnueabihf-strip \
        arm-linux-musleabi-strip \
        arm-openwrt-linux-muslgnueabi-strip \
        /opt/openwrt-gcc750_musl1124.arm/bin/arm-openwrt-linux-muslgnueabi-strip \
        /opt/openwrt-gcc463.arm/bin/arm-openwrt-linux-uclibcgnueabi-strip; do
        [ -n "${cand}" ] || continue
        if command -v "${cand}" >/dev/null 2>&1; then
          command -v "${cand}"
          return 0
        elif [ -x "${cand}" ]; then
          echo "${cand}"
          return 0
        fi
      done
      ;;
  esac
  echo "error: no compatible strip tool found for ${bin} (${info})" >&2
  return 1
}

strip_naive_binary() {
  local bin="$1"
  local strip_bin before after
  strip_bin="$(find_strip_for_elf "${bin}")"
  before="$(stat -c %s "${bin}")"
  "${strip_bin}" --strip-all "${bin}"
  after="$(stat -c %s "${bin}")"
  echo "stripped ${bin} with ${strip_bin}: ${before} -> ${after} bytes"
}

extract_archive() {
  tar -xvf "$1" --wildcards "*/$2"
  find . -name "naive" -type f | xargs -I file mv file ./
  find . -name "naiveproxy-v*" -type d|xargs rm -rf
  strip_naive_binary "./$2"
}

. ../scripts/update_include.sh

update_armv5_upx424() {
  # Keep the same update() workflow, but force armv5 to be packed by upx-4.2.4
  # by temporarily shadowing upx-5.0.2 in PATH for this call only.
  (
  local tmp_path
  tmp_path="$(mktemp -d)"
  trap 'rm -rf "${tmp_path}"' EXIT
  cat > "${tmp_path}/upx-5.0.2" <<'EOF'
#!/usr/bin/env sh
exec upx-4.2.4 "$@"
EOF
  chmod +x "${tmp_path}/upx-5.0.2"
  PATH="${tmp_path}:${PATH}" update "$@"
  )
}

make(){
  set_latest_release_version
  update openwrt-aarch64_cortex-a53-static arm64
  # use --lzma --ultra-brute to compress armv5 armnv7
  update_armv5_upx424 openwrt-arm_cortex-a9-static armv5
  update openwrt-arm_cortex-a9-static armv7
  md5_binaries
  echo -n "v$LATEST_VERSION" > latest.txt
}

make
