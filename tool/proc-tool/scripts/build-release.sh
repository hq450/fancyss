#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(tr -d '\r\n' < "$ROOT_DIR/VERSION")"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/dist}"
FANCYSS_BINARIES_ROOT="${FANCYSS_BINARIES_ROOT:-}"
LOCAL_CACHE_BASE="${LOCAL_CACHE_BASE:-$ROOT_DIR/.zig-cache/release}"
GLOBAL_CACHE_DIR="${GLOBAL_CACHE_DIR:-$ROOT_DIR/.zig-cache/release-global}"
BUILT_FILES=()

find_latest_zig() {
    local candidates=()
    local path
    if [[ -n "${ZIG:-}" ]]; then
        printf '%s\n' "$ZIG"
        return 0
    fi
    if command -v zig >/dev/null 2>&1; then
        candidates+=("$(command -v zig)")
    fi
    while IFS= read -r path; do
        candidates+=("$path")
    done < <(find /tmp/zig /tmp "$HOME/.local/zig" -maxdepth 3 -type f -name zig 2>/dev/null | sort -V)
    [[ ${#candidates[@]} -gt 0 ]] || { echo "error: Zig not found" >&2; exit 1; }
    printf '%s\n' "${candidates[@]}" | awk 'NF' | tail -n 1
}

resolve_fancyss_binaries_dir() {
    local subdir="$1"
    local fancyss_root=""
    if [[ -n "${FANCYSS_BINARIES_ROOT:-}" ]]; then
        printf '%s/%s\n' "${FANCYSS_BINARIES_ROOT%/}" "$subdir"
        return 0
    fi
    fancyss_root="$(cd "$ROOT_DIR/../.." && pwd)"
    if [[ -d "$fancyss_root/binaries" ]]; then
        printf '%s/binaries/%s\n' "$fancyss_root" "$subdir"
        return 0
    fi
    return 1
}

build_target() {
    local name="$1"
    local zig_target="$2"
    local cpu="$3"
    local output="$OUT_DIR/proc-tool-v${VERSION}-linux-$name"
    local local_cache_dir="$LOCAL_CACHE_BASE/$name"

    mkdir -p "$OUT_DIR" "$local_cache_dir" "$GLOBAL_CACHE_DIR"
    rm -f "$output"
    rm -rf "$ROOT_DIR/zig-out"

    echo "==> building $name ($zig_target, cpu=$cpu, stripped, no UPX)"
    ZIG_LOCAL_CACHE_DIR="$local_cache_dir" \
    ZIG_GLOBAL_CACHE_DIR="$GLOBAL_CACHE_DIR" \
    "$ZIG_BIN" build \
        -Dtarget="$zig_target" \
        -Dcpu="$cpu" \
        -Doptimize=ReleaseSmall

    cp -f "$ROOT_DIR/zig-out/bin/proc-tool" "$output"
    chmod 0755 "$output"
    if [[ "$name" == x86_64 && "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]]; then
        [[ "$("$output" --version)" == "$VERSION" ]] || { echo "error: embedded version differs from VERSION" >&2; exit 1; }
    fi

    file "$output"
    stat -c '%n %s bytes' "$output"
    BUILT_FILES+=("$(basename "$output")")
}

TARGETS=("$@")
if [[ ${#TARGETS[@]} -eq 0 ]]; then
    TARGETS=(x86_64 armv5te armv7a armv7hf aarch64)
fi

ZIG_BIN="$(find_latest_zig)"
mkdir -p "$OUT_DIR"

echo "Version: $VERSION"
echo "Using Zig: $ZIG_BIN ($("$ZIG_BIN" version))"
echo "UPX: disabled (tiny stripped static binary)"
echo

for target in "${TARGETS[@]}"; do
    case "$target" in
        x86_64)  build_target x86_64  x86_64-linux-none  baseline ;;
        armv5te) build_target armv5te arm-linux-none     arm1176jzf_s ;;
        armv7a)  build_target armv7a  arm-linux-none     mpcorenovfp ;;
        armv7hf) build_target armv7hf arm-linux-none     cortex_a9 ;;
        aarch64) build_target aarch64 aarch64-linux-none generic ;;
        *) echo "unsupported target: $target" >&2; exit 1 ;;
    esac
    echo
done

(
    cd "$OUT_DIR"
    sha256sum "${BUILT_FILES[@]}" > "SHA256SUMS-v${VERSION}"
)

if binaries_dir="$(resolve_fancyss_binaries_dir "proc-tool")"; then
    mkdir -p "$binaries_dir"
    if [[ ${#TARGETS[@]} -eq 5 ]]; then
        find "$binaries_dir" -maxdepth 1 -type f \( -name 'proc-tool-v*-linux-*' -o -name 'SHA256SUMS-v*' \) ! -name "proc-tool-v${VERSION}-linux-*" ! -name "SHA256SUMS-v${VERSION}" -delete
    fi
    for f in "${BUILT_FILES[@]}"; do
        cp -f "$OUT_DIR/$f" "$binaries_dir/"
        chmod 0755 "$binaries_dir/$f"
    done
    cp -f "$OUT_DIR/SHA256SUMS-v${VERSION}" "$binaries_dir/"
    echo "Synced artifacts to: $binaries_dir"
fi
