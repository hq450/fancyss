#!/usr/bin/env python3
"""Check two independently built fancyss package directories against the source checkout."""
import argparse
import hashlib
import json
import os
import re
import tarfile
from pathlib import Path

ABIS = {
    "arm": "armv5te", "hnd": "armv7hf", "hnd_v8": "aarch64", "mtk": "aarch64",
    "ipq32": "armv7a", "ipq64": "aarch64", "qca": "armv7a",
}
# Executable, version submodule and distribution directory.
TOOLS = {
    "geotool": ("geotool", "geotool"), "xapi-tool": ("xapi-tool", "xapi-tool"),
    "sub-tool": ("sub-tool", "sub-tool"), "node-tool": ("node-tool", "node-tool"),
    "anytls-zig": ("anytls-zig", "anytls-zig"), "websocketd": ("ws-tool", "websocketd"),
    "status-tool": ("status-tool", "status-tool"), "statusctl": ("status-tool", "status-tool"),
    "webtest-tool": ("webtest-tool", "webtest-tool"), "webtestctl": ("webtest-tool", "webtest-tool"),
}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digests(path):
    sha, md5 = hashlib.sha256(), hashlib.md5()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            sha.update(block)
            md5.update(block)
    return sha.hexdigest(), md5.hexdigest()


def tool_hashes(repo, abi):
    result = {}
    for exe, (module, distribution) in TOOLS.items():
        if exe == "xapi-tool" and abi == "armv5te":
            continue
        version = (repo / "tool" / module / "VERSION").read_text().strip()
        folder = repo / "binaries" / distribution
        asset = f"{exe}-v{version}-linux-{abi}"
        entries = [line.split() for line in (folder / f"SHA256SUMS-v{version}").read_text().splitlines()]
        sha, _ = digests(folder / asset)
        require([h for h, name in entries if name == asset] == [sha], f"{asset}: distribution SHA256")
        result[exe] = sha
    return result


def rule_hashes(repo):
    root = repo / "rules_ng2"
    manifest = json.loads((root / "meta/rule_counts.json").read_text())["dat"]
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


def check_archive(path, arch, variant, version, tools, rules):
    edition = "lite" if variant == "lite" else "full"
    suffix = "_debug" if variant == "full_debug" else ""
    expected = dict(tools)
    seen_tools, seen_rules, names = set(), set(), set()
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
            if m.name in ("shadowsocks/.valid", "shadowsocks/ss/version"):
                value = archive.extractfile(m).read().decode().strip()
                require(value == (arch if m.name.endswith(".valid") else version), m.name)
            elif m.name == "shadowsocks/webs/Module_shadowsocks.asp":
                page = archive.extractfile(m).read().decode()
                fields = re.findall(r'^var PKG_(NAME|ARCH|TYPE|EXTA)="([^"]*)"', page, re.M)
                require(dict(fields) == dict(NAME="fancyss", ARCH=arch, TYPE=edition, EXTA=suffix), "web package metadata")
            elif m.name.startswith("shadowsocks/bin/") and Path(m.name).name in TOOLS:
                name = Path(m.name).name
                require(m.isfile() and m.mode == 0o755 and name in expected, m.name)
                require(hashlib.sha256(archive.extractfile(m).read()).hexdigest() == expected[name], m.name)
                seen_tools.add(name)
            elif not m.isdir() and m.name.startswith("shadowsocks/ss/rules_ng2/"):
                require(m.isfile() and m.name in rules, f"unexpected rule asset {m.name}")
                require(hashlib.sha256(archive.extractfile(m).read()).hexdigest() == rules[m.name], m.name)
                seen_rules.add(m.name)
            elif not m.isdir() and m.name.startswith("shadowsocks/ss/rules/"):
                require(m.name.split("/", 3)[-1] in ("airport-profile.json", "dnsmasq.postconf", "node-tool.conf"),
                        f"unexpected legacy rule asset {m.name}")
    require({"shadowsocks/.valid", "shadowsocks/ss/version", "shadowsocks/webs/Module_shadowsocks.asp"} <= names, "missing package metadata")
    require(seen_tools == set(expected), f"missing tools {set(expected) - seen_tools}")
    require(seen_rules == set(rules), f"missing rule assets {set(rules) - seen_rules}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("first", type=Path)
    parser.add_argument("second", type=Path)
    parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--debug", action="store_true", default=os.environ.get("BUILD_DEBUG") == "1",
                        help="also require full_debug packages (default follows BUILD_DEBUG=1)")
    args = parser.parse_args()
    repo = args.source
    version = (repo / "fancyss/ss/version").read_text().strip()
    raw = (args.first / "version.json.js").read_bytes()
    require(raw == (args.second / "version.json.js").read_bytes(), "version.json.js differs")
    pairs = json.loads(raw, object_pairs_hook=list)
    index = dict(pairs)
    require(len(pairs) == len(index), "duplicate release index key")
    require(index["name"] == "fancyss" and index["version"] == version, "index version")
    hashes = {abi: tool_hashes(repo, abi) for abi in set(ABIS.values())}
    rules = rule_hashes(repo)
    variants = ("full", "lite", "full_debug") if args.debug else ("full", "lite")
    archives, keys = set(), {"name", "version"}
    for arch, abi in ABIS.items():
        for variant in variants:
            name = f"fancyss_{arch}_{variant}.tar.gz"
            archives.add(name)
            try:
                sha, md5 = digests(args.first / name)
                require((sha, md5) == digests(args.second / name), "archive digest differs")
                check_archive(args.first / name, arch, variant, version, hashes[abi], rules)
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
