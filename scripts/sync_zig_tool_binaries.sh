#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD=0
BUILD_UPX_ARG=()
REQUESTED_TOOLS=()

print_usage() {
	cat <<'EOF'
Usage:
  scripts/sync_zig_tool_binaries.sh [options] [tool...]

Tools:
  Use module names from scripts/release_manifest.json. Omit to sync all packaged tools.

Options:
  --build       Build tools before syncing into binaries/
  --no-build    Only sync existing tool/*/dist artifacts into binaries/ (default)
  --no-upx      Pass --no-upx to each tool build-release script
  --upx         Pass --upx to each tool build-release script
  -h, --help    Show this help

Environment:
  ZIG, UPX_4_2_4, UPX_5_0_2 and cache variables are forwarded
  to each tool's own scripts/build-release.sh.
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--build)
			BUILD=1
			shift
			;;
		--no-build)
			BUILD=0
			shift
			;;
		--no-upx)
			BUILD_UPX_ARG=(--no-upx)
			shift
			;;
		--upx)
			BUILD_UPX_ARG=(--upx)
			shift
			;;
		-h|--help)
			print_usage
			exit 0
			;;
		*)
			REQUESTED_TOOLS+=("$1")
			shift
			;;
	esac
done

# Keep the exact same executable and ABI matrix as build.sh. Standalone
# projects (including sub-get and the separate ChinaDNS build) are outside it.
CONFIG=$(python3 - "$ROOT_DIR/scripts/release_manifest.json" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
targets = " ".join(["x86_64"] + sorted(set(manifest["abis"].values())))
modules = {}
for row in manifest["zig_tools"]:
    folder, names = modules.setdefault(row["module"], (row["dist"], []))
    if folder != row["dist"] or row["exe"] in names:
        sys.exit("inconsistent tool distribution")
    names.append(row["exe"])
for module, (directory, names) in modules.items():
    print(f"tool/{module}|binaries/{directory}|{' '.join(names)}|{targets}")
PY
)

all_tools() {
	printf '%s\n' "$CONFIG" | cut -d'|' -f1 | cut -d/ -f2
}

tool_selected() {
	local name
	[[ ${#REQUESTED_TOOLS[@]} -gt 0 ]] || return 0
	for name in "${REQUESTED_TOOLS[@]}"; do
		[[ "$1" == "$name" ]] && return 0
	done
	return 1
}

tool_config() {
	printf '%s\n' "$CONFIG" | awk -F'|' -v key="tool/$1" '$1==key { print; ok=1 } END {exit !ok}'
}

read_tool_version() {
	local tool_dir="$1"
	local version_file="${ROOT_DIR}/${tool_dir}/VERSION"

	[[ -f "$version_file" ]] || {
		echo "error: VERSION file not found: $version_file" >&2
		return 1
	}
	tr -d '\r\n' < "$version_file"
}

assert_artifacts() {
	local dist_dir="$1"
	local version="$2"
	local prefixes="$3"
	local targets="$4"
	local prefix=""
	local target=""
	local artifact=""

	for prefix in $prefixes; do
		for target in $targets; do
			artifact="${dist_dir}/${prefix}-v${version}-linux-${target}"
			[[ -s "$artifact" ]] || {
				echo "error: missing artifact: $artifact" >&2
				return 1
			}
		done
	done
}

copy_artifacts() {
	local dist_dir="$1"
	local binaries_dir="$2"
	local version="$3"
	local prefixes="$4"
	local checksum="SHA256SUMS-v${version}"
	local prefix=""
	local found=0
	local known_artifacts=()
	local existing_artifacts=()
	local artifact=""
	local filename=""
	local checksum_tmp=""
	local seen=0

	mkdir -p "$binaries_dir"
	for prefix in $prefixes; do
		while IFS= read -r artifact; do
			[[ -n "$artifact" ]] || continue
			cp -f "$artifact" "$binaries_dir/"
			chmod 0755 "${binaries_dir}/$(basename "$artifact")"
			found=1
		done < <(find "$dist_dir" -maxdepth 1 -type f -name "${prefix}-v${version}-linux-*" | sort)
	done
	[[ "$found" == "1" ]] || {
		echo "error: no artifacts found in $dist_dir for v${version}" >&2
		return 1
	}
	if [[ -f "$binaries_dir/$checksum" ]]; then
		while read -r _ filename; do
			[[ -n "${filename:-}" && -f "$binaries_dir/$filename" ]] && existing_artifacts+=("$filename")
		done < "$binaries_dir/$checksum"
	fi
	for prefix in $prefixes; do
		while IFS= read -r artifact; do
			known_artifacts+=("$artifact")
		done < <(find "$binaries_dir" -maxdepth 1 -type f -name "${prefix}-v${version}-linux-*" -printf '%f\n' | sort)
	done
	[[ ${#known_artifacts[@]} -gt 0 ]] || {
		echo "error: no binaries found in $binaries_dir for v${version}" >&2
		return 1
	}
	checksum_tmp="$(mktemp "$binaries_dir/.${checksum}.tmp.XXXXXX")"
	(
		cd "$binaries_dir"
		for artifact in "${existing_artifacts[@]}"; do
			sha256sum "$artifact"
		done
		for artifact in "${known_artifacts[@]}"; do
			seen=0
			for filename in "${existing_artifacts[@]}"; do
				if [[ "$artifact" == "$filename" ]]; then
					seen=1
					break
				fi
			done
			if [[ "$seen" == "0" ]]; then
				sha256sum "$artifact"
			fi
		done
	) > "$checksum_tmp"
	mv -f "$checksum_tmp" "$binaries_dir/$checksum"
}

verify_checksums() {
	local binaries_dir="$1"
	local version="$2"
	local checksum="SHA256SUMS-v${version}"

	(
		cd "$binaries_dir"
		sha256sum -c "$checksum"
	)
}

sync_tool() {
	local tool="$1"
	local config="" prefix=""
	local tool_dir=""
	local binaries_dir=""
	local prefixes=""
	local targets=""
	local version=""
	local dist_dir=""

	config="$(tool_config "$tool")"
	IFS='|' read -r tool_dir binaries_dir prefixes targets <<< "$config"
	version="$(read_tool_version "$tool_dir")"
	dist_dir="${ROOT_DIR}/${tool_dir}/dist"

	echo ">>> sync Zig tool: ${tool} v${version}"
	if [[ "$BUILD" == "1" ]]; then
		(
			cd "${ROOT_DIR}/${tool_dir}"
			local -a opts=()
			case "$tool" in
				proc-tool|dnsclient-zig|timeout-zig) ;;
				*) opts=("${BUILD_UPX_ARG[@]}") ;;
			esac
			# UPX itself parses $UPX as options, never as a program name.
			unset UPX
			bash ./scripts/build-release.sh "${opts[@]}" $targets
		)
	fi

	assert_artifacts "$dist_dir" "$version" "$prefixes" "$targets"
	verify_checksums "$dist_dir" "$version" >/dev/null
	copy_artifacts "$dist_dir" "${ROOT_DIR}/${binaries_dir}" "$version" "$prefixes"
	verify_checksums "${ROOT_DIR}/${binaries_dir}" "$version" >/dev/null
	for prefix in $prefixes; do
		find "$ROOT_DIR/$binaries_dir" -maxdepth 1 -type f -name "$prefix-v*-linux-*" ! -name "$prefix-v$version-linux-*" -delete
	done
	find "$ROOT_DIR/$binaries_dir" -maxdepth 1 -type f -name 'SHA256SUMS-v*' ! -name "SHA256SUMS-v$version" -delete
	echo ">>> synced ${tool} v${version} -> ${binaries_dir}"
}

main() {
	local tool=""
	local selected=0

	for tool in "${REQUESTED_TOOLS[@]}"; do
		tool_config "$tool" >/dev/null || { echo "unknown release module: $tool" >&2; return 1; }
	done

	for tool in $(all_tools); do
		tool_selected "$tool" || continue
		selected=1
		sync_tool "$tool"
	done

	[[ "$selected" == "1" ]] || {
		echo "error: no supported Zig tools selected" >&2
		exit 1
	}
}

main "$@"
