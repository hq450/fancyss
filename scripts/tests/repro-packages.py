#!/usr/bin/env python3
"""Check two independently built fancyss package directories against the source checkout."""
import argparse
import hashlib
import importlib.util
import json
import os
import re
import sys
import tarfile
from pathlib import Path

sys.dont_write_bytecode = True

MD5_RE = re.compile(r"^[0-9a-f]{32}$")
INT_RE = re.compile(r"^[0-9]+$")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def load_release_manifest(repo):
    manifest_path = repo / "scripts/release_manifest.json"
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    abis = data["abis"]
    tools = {item["exe"]: (item["module"], item["dist"]) for item in data["zig_tools"]}
    require(bool(abis) and bool(tools), "empty release_manifest.json")
    return abis, tools


def load_size_manifest_module(repo):
    mod_path = repo / "scripts/generate_size_manifest.py"
    spec = importlib.util.spec_from_file_location("generate_size_manifest", mod_path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def digests(path):
    sha, md5 = hashlib.sha256(), hashlib.md5()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            sha.update(block)
            md5.update(block)
    return sha.hexdigest(), md5.hexdigest()


def tool_hashes(repo, abi, tools):
    result = {}
    for exe, (module, distribution) in tools.items():
        version = (repo / "tool" / module / "VERSION").read_text(encoding="utf-8").strip()
        folder = repo / "binaries" / distribution
        asset = f"{exe}-v{version}-linux-{abi}"
        entries = [
            line.split()
            for line in (folder / f"SHA256SUMS-v{version}").read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        sha, _ = digests(folder / asset)
        require([h for h, name in entries if name == asset] == [sha], f"{asset}: distribution SHA256")
        result[exe] = sha
    return result


def rule_hashes(repo):
    root = repo / "rules_ng2"
    manifest = json.loads((root / "meta/rule_counts.json").read_text(encoding="utf-8"))["dat"]
    assets = {}
    for path in ("dat/geosite.dat", "dat/geoip.dat", "meta/assets.json",
                 "meta/presets.json", "meta/rule_counts.json"):
        source = root / path
        sha, md5 = digests(source)
        if path.startswith("dat/"):
            item = manifest[source.name]
            require(md5 == item["md5"] and source.stat().st_size == item["size"],
                    f"{path}: source rule manifest")
        assets["shadowsocks/ss/rules_ng2/" + path] = sha
    return assets


def check_size_manifest(manifest_bytes, regular_files, size_mod):
    require(manifest_bytes is not None, "missing shadowsocks/.size_manifest")
    text = manifest_bytes.decode("utf-8")
    lines = text.splitlines()
    require(len(lines) >= 1 and re.match(r"^# format=1 lzo=[01]$", lines[0]),
            ".size_manifest: invalid header")
    seen_rel = set()
    seen_dst = set()
    for lineno, raw in enumerate(lines, start=1):
        if not raw or raw.startswith("#"):
            continue
        parts = raw.split("\t")
        require(len(parts) == 7, f".size_manifest:{lineno}: expected 7 tab-separated columns")
        rel_path, dst_rel, raw_s, md5_hex, ext4_s, jffs2_s, ubifs_s = parts
        require(rel_path and not rel_path.startswith("/") and ".." not in rel_path.split("/"),
                f".size_manifest:{lineno}: invalid rel_path {rel_path}")
        require(rel_path not in seen_rel, f".size_manifest:{lineno}: duplicate rel_path {rel_path}")
        require(dst_rel not in seen_dst, f".size_manifest:{lineno}: duplicate dst_rel {dst_rel}")
        expected_dst = size_mod.map_dst_rel(rel_path)
        require(expected_dst is not None and dst_rel == expected_dst,
                f".size_manifest:{lineno}: unexpected dst_rel {dst_rel} for {rel_path}")
        for label, num_s in (("raw_bytes", raw_s), ("ext4_b", ext4_s), ("jffs2_b", jffs2_s), ("ubifs_b", ubifs_s)):
            require(INT_RE.match(num_s) is not None, f".size_manifest:{lineno}: invalid {label} {num_s}")
        require(MD5_RE.match(md5_hex) is not None, f".size_manifest:{lineno}: invalid md5 {md5_hex}")
        member_name = "shadowsocks/" + rel_path
        require(member_name in regular_files, f".size_manifest:{lineno}: missing archive member {member_name}")
        actual_size, actual_md5 = regular_files[member_name]
        raw_bytes = int(raw_s)
        require(actual_size == raw_bytes,
                f".size_manifest:{lineno}: raw_bytes mismatch for {rel_path} ({raw_bytes} != {actual_size})")
        require(actual_md5 == md5_hex,
                f".size_manifest:{lineno}: md5 mismatch for {rel_path} ({md5_hex} != {actual_md5})")
        require(int(ext4_s) == size_mod.calc_ext4_bytes(raw_bytes),
                f".size_manifest:{lineno}: ext4_b mismatch for {rel_path}")
        seen_rel.add(rel_path)
        seen_dst.add(dst_rel)

    expected_rels = set()
    for member_name in regular_files:
        if member_name.startswith("shadowsocks/"):
            rel = member_name[len("shadowsocks/"):]
            if size_mod.map_dst_rel(rel) is not None:
                expected_rels.add(rel)
    require(seen_rel == expected_rels,
            f".size_manifest: entry set mismatch (missing={sorted(expected_rels - seen_rel)}, extra={sorted(seen_rel - expected_rels)})")


def check_archive(path, arch, variant, version, tools, rules, size_mod):
    edition = "lite" if variant == "lite" else "full"
    suffix = "_debug" if variant == "full_debug" else ""
    expected = dict(tools)
    seen_tools, seen_rules, names = set(), set(), set()
    regular_files = {}
    size_manifest_bytes = None
    with path.open("rb") as f:
        header = f.read(10)
    require(header[:8] == b"\x1f\x8b\x08\x00\x00\x00\x00\x00", "gzip header has a name, flags or timestamp")
    timestamp = None
    previous = ()
    with tarfile.open(path, "r|gz") as archive:
        for m in archive:
            current = tuple(m.name.split("/"))
            require(current > previous, f"unsorted or duplicate member {m.name}")
            previous = current
            if timestamp is None:
                timestamp = m.mtime
            require(m.mtime == timestamp and (m.uid, m.gid) == (0, 0), f"tar metadata: {m.name}")
            if m.isfile() or m.isdir():
                modes = (0o755,) if m.isdir() else (0o644, 0o755)
                require(m.mode in modes, f"mode: {m.name}")
            names.add(m.name)
            data = archive.extractfile(m).read() if m.isfile() else None
            if data is not None:
                regular_files[m.name] = (len(data), hashlib.md5(data).hexdigest())
            if m.name == "shadowsocks/.size_manifest":
                require(m.isfile(), "shadowsocks/.size_manifest must be a regular file")
                size_manifest_bytes = data
            elif m.name in ("shadowsocks/.valid", "shadowsocks/ss/version"):
                require(data is not None, m.name)
                value = data.decode("utf-8").strip()
                require(value == (arch if m.name.endswith(".valid") else version), m.name)
            elif m.name == "shadowsocks/webs/Module_shadowsocks.asp":
                require(data is not None, m.name)
                page = data.decode("utf-8")
                fields = re.findall(r'^var PKG_(NAME|ARCH|TYPE|EXTA)="([^"]*)"', page, re.M)
                require(dict(fields) == dict(NAME="fancyss", ARCH=arch, TYPE=edition, EXTA=suffix), "web package metadata")
            elif m.name.startswith("shadowsocks/bin/") and Path(m.name).name in expected:
                name = Path(m.name).name
                require(m.isfile() and m.mode == 0o755 and name in expected, m.name)
                require(hashlib.sha256(data).hexdigest() == expected[name], m.name)
                seen_tools.add(name)
            elif not m.isdir() and m.name.startswith("shadowsocks/ss/rules_ng2/"):
                require(m.isfile() and m.name in rules, f"unexpected rule asset {m.name}")
                require(hashlib.sha256(data).hexdigest() == rules[m.name], m.name)
                seen_rules.add(m.name)
            elif not m.isdir() and m.name.startswith("shadowsocks/ss/rules/"):
                require(m.name.split("/", 3)[-1] in ("airport-profile.json", "dnsmasq.postconf", "node-tool.conf"),
                        f"unexpected legacy rule asset {m.name}")
    require({"shadowsocks/.valid", "shadowsocks/ss/version", "shadowsocks/webs/Module_shadowsocks.asp", "shadowsocks/.size_manifest"} <= names,
            "missing package metadata")
    require(seen_tools == set(expected), f"missing tools {sorted(set(expected) - seen_tools)}")
    require(seen_rules == set(rules), f"missing rule assets {sorted(set(rules) - seen_rules)}")
    check_size_manifest(size_manifest_bytes, regular_files, size_mod)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("first", type=Path)
    parser.add_argument("second", type=Path)
    parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--debug", action="store_true", default=os.environ.get("BUILD_DEBUG") == "1",
                        help="also require full_debug packages (default follows BUILD_DEBUG=1)")
    args = parser.parse_args()
    repo = args.source
    abis, tools = load_release_manifest(repo)
    size_mod = load_size_manifest_module(repo)
    version = (repo / "fancyss/ss/version").read_text(encoding="utf-8").strip()
    raw = (args.first / "version.json.js").read_bytes()
    require(raw == (args.second / "version.json.js").read_bytes(), "version.json.js differs")
    pairs = json.loads(raw, object_pairs_hook=list)
    index = dict(pairs)
    require(len(pairs) == len(index), "duplicate release index key")
    require(index["name"] == "fancyss" and index["version"] == version, "index version")
    hashes = {abi: tool_hashes(repo, abi, tools) for abi in set(abis.values())}
    rules = rule_hashes(repo)
    variants = ("full", "lite", "full_debug") if args.debug else ("full", "lite")
    archives, keys = set(), {"name", "version"}
    for arch, abi in abis.items():
        for variant in variants:
            name = f"fancyss_{arch}_{variant}.tar.gz"
            archives.add(name)
            try:
                sha, md5 = digests(args.first / name)
                require((sha, md5) == digests(args.second / name), "archive digest differs")
                check_archive(args.first / name, arch, variant, version, hashes[abi], rules, size_mod)
                if variant != "full_debug":
                    for algorithm, digest in (("sha256", sha), ("md5", md5)):
                        key = f"{algorithm}_{arch}_{variant}"
                        require(index.get(key) == digest, key)
                        keys.add(key)
            except (OSError, ValueError, tarfile.TarError) as exc:
                raise SystemExit(f"{name}: {exc}") from exc
            print(f"{sha}  {name}")
    for directory in (args.first, args.second):
        require({p.name for p in directory.glob("*.tar.gz")} == archives, f"{directory}: archive set")
    require(set(index) == keys, "unexpected release index fields")


if __name__ == "__main__":
    main()
