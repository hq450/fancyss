#!/usr/bin/env bash
# Build the same commit twice without touching the current package directory.
# Optional FSS_GO_CACHE_DIR can supply the pinned Go toolchain tarball offline.
set -euo pipefail
[[ $# -ge 1 && $# -le 2 ]] || { echo "usage: $0 OUTPUT_PARENT [REVISION]" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
rev=$(git -C "$repo" rev-parse --verify "${2:-HEAD}^{commit}")
mkdir -p "$1"
parent=$(cd "$1" && pwd)
work=$(mktemp -d "$parent/repro-XXXXXXXX")
echo "Building $rev in $work" >&2

build_copy() (
    local name="$1" tree="$work/$1/fancyss" key path archive
    mkdir "$work/$name"
    git clone -q --shared --no-checkout "$repo" "$tree"
    cd "$tree"
    git -c advice.detachedHead=false checkout -q --detach "$rev"
    while read -r key path; do
        if [[ -e "$repo/$path/.git" ]]; then
            git config "${key%.path}.url" "$repo/$path"
        fi
    done < <(git config -f .gitmodules --get-regexp '^submodule\..*\.path$')
    git -c protocol.file.allow=always submodule update --quiet --init --recursive
    [[ -z $(git status --porcelain) ]] || { echo "unexpected checkout changes" >&2; exit 1; }
    for archive in "${FSS_GO_CACHE_DIR:-$repo/.build_geodata}"/go*.tar.gz; do
        [[ -f "$archive" ]] || continue
        mkdir -p .build_geodata
        cp "$archive" .build_geodata/
    done
    bash build.sh
)
(umask 022; TZ=UTC LC_ALL=C build_copy a) >"$work/a.log" 2>&1 || { tail -25 "$work/a.log" >&2; exit 1; }
(umask 077; TZ=Asia/Shanghai LC_ALL=C build_copy b) >"$work/b.log" 2>&1 || { tail -25 "$work/b.log" >&2; exit 1; }
python3 "$repo/scripts/tests/repro-packages.py" --source "$work/a/fancyss" \
    "$work/a/fancyss/packages" "$work/b/fancyss/packages" | tee "$work/SHA256SUMS"
