#!/usr/bin/env python3
"""
Generate shadowsocks/.size_manifest during fancyss packaging.

Each row records exact per-file metadata and precomputed filesystem storage bytes:
  rel_path<TAB>dst_rel<TAB>raw_bytes<TAB>md5<TAB>ext4_b<TAB>jffs2_b<TAB>ubifs_b

- ext4_b:  exact 4KiB block allocation for ext2/ext3/ext4.
- jffs2_b: Linux fs/jffs2/compr_zlib.c 4KiB independent page zlib(level=3) + 68B node header
           (4-byte aligned) + 128B per-file inode/dirent metadata.
- ubifs_b: Linux fs/ubifs/compress.c 4KiB independent page LZO1X-1 + 48B data node header
           (8-byte aligned) + 240B per-file inode/dentry metadata (before router LEB statfs
           scaling; install.sh scales by floor(LEB/4144)*4096/LEB using real /sys/class/ubi).
"""

import hashlib
import os
import sys
import zlib

try:
    import lzo  # type: ignore
    HAS_LZO = True
except Exception:
    lzo = None
    HAS_LZO = False


def map_dst_rel(rel_path: str):
    """Map archive-relative path under shadowsocks/ to target path under /koolshare/."""
    if rel_path == "install.sh":
        return "scripts/ss_install.sh"
    if rel_path == "uninstall.sh":
        return "scripts/uninstall_shadowsocks.sh"
    if rel_path == "res/layer.js":
        # Handled conditionally by install.sh legacy layer.js MD5 check.
        return None
    if rel_path.startswith(("bin/", "ss/", "scripts/", "webs/", "res/")):
        return rel_path
    return None


def calc_ext4_bytes(size: int) -> int:
    if size <= 0:
        return 0
    return ((size + 4095) // 4096) * 4096


def calc_jffs2_bytes(data: bytes) -> int:
    total = 128  # inode + dirent node metadata
    n = len(data)
    for off in range(0, n, 4096):
        chunk = data[off:off + 4096]
        cz = zlib.compress(chunk, 3)
        cl = len(cz) if len(cz) < len(chunk) else len(chunk)
        total += ((cl + 68 + 3) // 4) * 4
    return total


def calc_ubifs_bytes(data: bytes) -> int:
    total = 240  # inode (160B) + dentry (~80B) metadata
    n = len(data)
    for off in range(0, n, 4096):
        chunk = data[off:off + 4096]
        if len(chunk) < 128:
            cl = len(chunk)
        elif HAS_LZO:
            clzo = lzo.compress(chunk, 1, False)
            cl = len(clzo) if len(clzo) < len(chunk) else len(chunk)
        else:
            # Conservative fallback if python3-lzo is unavailable on a build host.
            cz = zlib.compress(chunk, 6)
            if len(cz) < int(len(chunk) * 0.92):
                cl = min(len(chunk), int(len(cz) * 1.18))
            else:
                cl = len(chunk)
        total += ((cl + 48 + 7) // 8) * 8
    return total


def generate_manifest(pkg_root: str, out_path: str) -> int:
    rows = []
    for dirpath, dirnames, filenames in os.walk(pkg_root):
        dirnames.sort()
        filenames.sort()
        for fname in filenames:
            full = os.path.join(dirpath, fname)
            if os.path.islink(full) or not os.path.isfile(full):
                continue
            rel = os.path.relpath(full, pkg_root).replace(os.sep, "/")
            dst_rel = map_dst_rel(rel)
            if not dst_rel:
                continue
            with open(full, "rb") as f:
                data = f.read()
            raw_bytes = len(data)
            md5_hex = hashlib.md5(data).hexdigest()
            ext4_b = calc_ext4_bytes(raw_bytes)
            jffs2_b = calc_jffs2_bytes(data)
            ubifs_b = calc_ubifs_bytes(data)
            rows.append((rel, dst_rel, raw_bytes, md5_hex, ext4_b, jffs2_b, ubifs_b))

    rows.sort(key=lambda r: r[0])
    tmp_path = out_path + ".tmp"
    with open(tmp_path, "w", encoding="utf-8", newline="\n") as out:
        out.write("# format=1 lzo=%d\n" % (1 if HAS_LZO else 0))
        out.write("# rel_path\tdst_rel\traw_bytes\tmd5\text4_b\tjffs2_b\tubifs_b\n")
        for r in rows:
            out.write("%s\t%s\t%d\t%s\t%d\t%d\t%d\n" % r)
    os.replace(tmp_path, out_path)
    return len(rows)


def main() -> int:
    if len(sys.argv) < 2:
        sys.stderr.write("Usage: generate_size_manifest.py <shadowsocks_dir> [output_file]\n")
        return 2
    pkg_root = os.path.abspath(sys.argv[1])
    out_path = os.path.abspath(sys.argv[2]) if len(sys.argv) >= 3 else os.path.join(pkg_root, ".size_manifest")
    if not os.path.isdir(pkg_root):
        sys.stderr.write(f"Error: directory not found: {pkg_root}\n")
        return 1
    if not HAS_LZO:
        sys.stderr.write("Warning: python3-lzo not found, using zlib heuristic for ubifs_b\n")
    generate_manifest(pkg_root, out_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
