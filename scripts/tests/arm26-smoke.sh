#!/usr/bin/env bash
# Run untouched packed executables in a Linux 2.6.36 RealView PBX-A9 guest.
set -euo pipefail
[[ $# == 2 ]] || { echo "usage: CC=... $0 KERNEL_BUILD ARM_FULL_PACKAGE" >&2; exit 2; }
repo=$(cd "$(dirname "$0")/../.." && pwd)
kernel=$(realpath "$1")
package=$(realpath "$2")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
"${CC:?set CC to a static-capable ARM Linux cross compiler}" -std=gnu99 -static -Os \
    "$repo/scripts/tests/arm26-init.c" -Wl,--start-group -lc -lgcc_eh -lgcc -Wl,--end-group -o init
cat >files <<'LIST'
dir /bin 0755 0 0
dir /dev 0755 0 0
dir /proc 0755 0 0
dir /tmp 01777 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/null 0666 0 0 c 1 3
nod /dev/zero 0666 0 0 c 1 5
nod /dev/random 0666 0 0 c 1 8
nod /dev/urandom 0666 0 0 c 1 9
file /init init 0755 0 0
file /versions versions 0644 0 0
file /versions_count versions_count 0644 0 0
file /probe.json probe.json 0644 0 0
LIST
echo '{"probes":[{"name":"offline-probe","url":"http://127.0.0.1:9/","family":"ipv4","warmup":0,"attempts":1,"timeout_ms":100}],"output":"json"}' >probe.json
python3 - "$repo" "$package" <<'PY'
import json, sys, tarfile
from pathlib import Path
repo = Path(sys.argv[1])
manifest = json.loads((repo / "scripts/release_manifest.json").read_text(encoding="utf-8"))
zig_tools = manifest["zig_tools"]
with tarfile.open(sys.argv[2]) as archive, open("versions", "w") as versions, open("files", "a") as files:
    if archive.extractfile("shadowsocks/.valid").read().strip() != b"arm":
        sys.exit("expected a legacy arm package")
    for item in zig_tools:
        name = item["exe"]
        module = item["module"]
        option = item["version_arg"]
        version = (repo / "tool" / module / "VERSION").read_text(encoding="utf-8").strip()
        Path(name).write_bytes(archive.extractfile("shadowsocks/bin/" + name).read())
        print("/bin/" + name, option, version, file=versions)
        print("file /bin/" + name, name, "0755 0 0", file=files)
Path("versions_count").write_text(f"{len(zig_tools)}\n", encoding="utf-8")
PY
"$kernel/usr/gen_init_cpio" files | gzip -n >initrd.gz
QEMU_AUDIO_DRV=none timeout 45 qemu-system-arm -M realview-pbx-a9 -cpu cortex-a9 -m 256M \
    -nographic -monitor none -serial stdio -net none -no-reboot \
    -kernel "$kernel/arch/arm/boot/zImage" -initrd initrd.gz \
    -append 'mem=256M@0x0 console=ttyAMA0,115200 rdinit=/init panic=1' \
    >console.log 2>&1 || { tail -30 console.log >&2; exit 1; }
tr -d '\000\r' <console.log | grep -E '^kernel |^/bin/|^probe output:|^read probe|^WebTest |^FSS_ARM26_'
tr -d '\000\r' <console.log | grep -Fx 'FSS_ARM26_PASS' >/dev/null
