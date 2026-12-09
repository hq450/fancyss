#!/usr/bin/env bash
set -euo pipefail

# Build fancyss TUIC client (Lite / Option B):
#   - Removes Quiche / BoringSSL backend (keeps full Quinn + rustls + aws-lc-rs,
#     which in TUIC v2.2+ natively supports ECH & post-quantum TLS on both arm64 & armv7)
#   - Enables panic = "abort", debug = 0, force-unwind-tables=no, fat LTO, opt-level = "z"
#   - Keeps full CLI (clap), JSON/JSON5/TOML/YAML config formats, upstream proxy & port forwarding
#   - Cross-compiles static musl binaries for arm64 & armv7 and packs with UPX

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

export PATH="${HOME}/.cargo/bin:${PATH}"
UPX5="${UPX5:-upx-5.0.2}"
UPX4="${UPX4:-upx-4.2.4}"
REPO_URL="${REPO_URL:-https://github.com/Itsusinn/tuic.git}"
API_URL="${API_URL:-https://api.github.com/repos/Itsusinn/tuic/releases/latest}"
TAG="${TAG:-}"
APPLY_LATEST="${APPLY_LATEST:-0}"
KEEP_WORK="${KEEP_WORK:-0}"

find_zig() {
	if [ -n "${ZIG_BIN:-}" ] && [ -x "${ZIG_BIN}" ]; then
		echo "${ZIG_BIN}"
		return 0
	fi
	if command -v zig >/dev/null 2>&1; then
		command -v zig
		return 0
	fi
	local p
	p="$(find "${HOME}/.local/zig" /tmp/zig -maxdepth 3 -type f -name zig 2>/dev/null | sort -V | tail -n 1 || true)"
	if [ -n "${p}" ] && [ -x "${p}" ]; then
		echo "${p}"
		return 0
	fi
	echo "error: zig (>= 0.13) not found; install zig or set ZIG_BIN" >&2
	exit 127
}

require_cmd() {
	if ! command -v "$1" >/dev/null 2>&1; then
		echo "error: missing command: $1" >&2
		exit 127
	fi
}

require_cmd git
require_cmd cargo
require_cmd rustc
require_cmd rustup
require_cmd cmake
require_cmd python3
require_cmd md5sum
require_cmd "${UPX5}"
require_cmd "${UPX4}"
ZIG_BIN="$(find_zig)"

if [ -z "${TAG}" ]; then
	echo "fetching latest tuic release tag ..."
	TAG="$(curl -fsSL --retry 3 --retry-delay 1 "${API_URL}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')"
fi
[ -n "${TAG}" ] || { echo "error: empty TAG" >&2; exit 1; }

VER="${TAG#v}"
OUT_DIR="${OUT_DIR:-v${VER}-lite}"
WORK_DIR="${WORK_DIR:-/tmp/tuic-build-lite-${VER}}"

echo "=== TUIC Lite (Option B) build ==="
echo "Tag:     ${TAG}"
echo "Rustc:   $(rustc --version)"
echo "Zig CC:  ${ZIG_BIN} ($("${ZIG_BIN}" version))"
echo "Out dir: ${SCRIPT_DIR}/${OUT_DIR}"

rustup target add aarch64-unknown-linux-musl armv7-unknown-linux-musleabi >/dev/null

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}/wrappers"
git clone --depth 1 --branch "${TAG}" "${REPO_URL}" "${WORK_DIR}/src"

# Create zig cc / ar wrappers for musl cross-compilation (strip rustc's --target=<rust-triple> which zig cc rejects)
cat > "${WORK_DIR}/wrappers/cc-aarch64" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" cc -target aarch64-linux-musl "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/cxx-aarch64" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" c++ -target aarch64-linux-musl "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/cc-armv7" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" cc -target arm-linux-musleabi -mcpu=generic+v7a "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/cxx-armv7" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" c++ -target arm-linux-musleabi -mcpu=generic+v7a "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/ar-zig" <<EOF
#!/usr/bin/env bash
exec "${ZIG_BIN}" ar "\$@"
EOF
cat > "${WORK_DIR}/wrappers/ranlib-zig" <<EOF
#!/usr/bin/env bash
exec "${ZIG_BIN}" ranlib "\$@"
EOF
chmod +x "${WORK_DIR}/wrappers/"*

# Apply Option B (Lite) patches: remove Quiche/BoringSSL + optimize release profile
python3 - "${WORK_DIR}/src" <<'PY'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])

# 1. Root Cargo.toml: set debug = 0 and panic = "abort" in [profile.release]
root_toml = root / "Cargo.toml"
text = root_toml.read_text(encoding="utf-8")
text = re.sub(r'(?m)^debug\s*=\s*.*$', 'debug = 0', text)
if 'panic = "abort"' not in text:
    text = text.replace('[profile.release]\n', '[profile.release]\npanic = "abort"\n', 1)
root_toml.write_text(text, encoding="utf-8")

# 2. crates/tuic-client/Cargo.toml: make quiche optional (off by default)
client_toml = root / "crates/tuic-client/Cargo.toml"
ct = client_toml.read_text(encoding="utf-8")
ct = ct.replace(
    'jemallocator = ["tikv-jemallocator"]',
    'jemallocator = ["tikv-jemallocator"]\nquiche = ["wind-tuic/quiche"]',
)
ct = re.sub(
    r"(?ms)^# BoringSSL does not support LoongArch64\.\n\[target\.'cfg\(not\(target_arch = \"loongarch64\"\)\)'\.dependencies\]\nwind-tuic\s*=\s*\{[^\n]+\}\n?",
    "",
    ct,
)
client_toml.write_text(ct, encoding="utf-8")

# 3. crates/tuic-client/src/plugin.rs: gate Quiche behind feature = "quiche" instead of target_arch
plugin_rs = root / "crates/tuic-client/src/plugin.rs"
pr = plugin_rs.read_text(encoding="utf-8")
pr = pr.replace('cfg(not(target_arch = "loongarch64"))', 'cfg(feature = "quiche")')
pr = pr.replace('cfg(target_arch = "loongarch64")', 'cfg(not(feature = "quiche"))')
plugin_rs.write_text(pr, encoding="utf-8")
print("Applied Option B (Lite) patches successfully.")
PY

build_target() {
	local rust_target="$1"
	local env_target="$2"
	local cc_wrap="$3"
	local cxx_wrap="$4"
	local out_name="$5"
	local upx_bin="$6"

	echo "=== Building ${rust_target} (${out_name}) ==="
	(
		cd "${WORK_DIR}/src"
		export "CC_${env_target}=${cc_wrap}"
		export "CXX_${env_target}=${cxx_wrap}"
		export "AR_${env_target}=${WORK_DIR}/wrappers/ar-zig"
		export "RANLIB_${env_target}=${WORK_DIR}/wrappers/ranlib-zig"
		export "CARGO_TARGET_${env_target^^}_LINKER=${cc_wrap}"
		export RUSTFLAGS="-C target-feature=+crt-static -C link-self-contained=no -C force-unwind-tables=no -C link-arg=-s"
		cargo build --release --package tuic-client --target "${rust_target}" --features aws-lc-rs
	)

	local raw_bin="${WORK_DIR}/src/target/${rust_target}/release/tuic-client"
	local raw_sz upx_sz
	raw_sz="$(stat -c %s "${raw_bin}")"
	mkdir -p "${OUT_DIR}"
	cp -f "${raw_bin}" "${OUT_DIR}/${out_name}"
	chmod +x "${OUT_DIR}/${out_name}"
	echo "packing ${out_name} with ${upx_bin} (raw: ${raw_sz} bytes) ..."
	"${upx_bin}" --lzma --ultra-brute "${OUT_DIR}/${out_name}"
	upx_sz="$(stat -c %s "${OUT_DIR}/${out_name}")"
	printf 'RESULT %s raw=%s upx=%s\n' "${out_name}" "${raw_sz}" "${upx_sz}"
}

build_target \
	"aarch64-unknown-linux-musl" \
	"aarch64_unknown_linux_musl" \
	"${WORK_DIR}/wrappers/cc-aarch64" \
	"${WORK_DIR}/wrappers/cxx-aarch64" \
	"tuic-client_arm64" \
	"${UPX5}"

build_target \
	"armv7-unknown-linux-musleabi" \
	"armv7_unknown_linux_musleabi" \
	"${WORK_DIR}/wrappers/cc-armv7" \
	"${WORK_DIR}/wrappers/cxx-armv7" \
	"tuic-client_armv7" \
	"${UPX4}"

(
	cd "${OUT_DIR}"
	md5sum tuic-client_arm64 tuic-client_armv7 > md5sum.txt
	cat md5sum.txt
)

if [ "${APPLY_LATEST}" = "1" ]; then
	printf '%s' "${OUT_DIR}" > latest.txt
	echo "Updated latest.txt -> ${OUT_DIR}"
fi

if [ "${KEEP_WORK}" != "1" ]; then
	rm -rf "${WORK_DIR}"
fi

echo "Done! Artifacts in ${SCRIPT_DIR}/${OUT_DIR}"
