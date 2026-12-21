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


# Explicit requirements protect against the same accidental deletion in
# both trees. Source-derived hashes catch stale copies with valid manifests.
SHUNT_REQUIRED = set("""
install.sh uninstall.sh ss/ssconfig.sh ss/websocket ss/ss_shunt_launch.sh
scripts/ss_admin.sh scripts/ss_admin_profile.sh scripts/ss_admin_fields.sh
scripts/ss_admin_policy.sh scripts/ss_admin_views.sh scripts/ss_shunt_bridge.sh
scripts/ss_shunt_bridge_host.sh scripts/ss_shunt_archive.sh scripts/ss_shunt_catalog.sh
scripts/ss_shunt_dispatch.sh scripts/ss_shunt_managed.sh scripts/ss_shunt_transaction.sh
scripts/ss_shunt_stats.sh scripts/ss_shunt_hot_reload.sh scripts/ss_shunt_backup.sh
scripts/ss_partial_apply.sh scripts/ss_lifecycle.sh scripts/ss_node_backup.sh
scripts/ss_dns_joint.sh scripts/ss_dns_chinadns.sh scripts/ss_dns_smartdns.sh
res/ss-admin.js res/ss-shunt-page.js res/app/shunt-v2.js res/app/shunt-v2.css
""".split())
FULL_ONLY = {"tuic-client", "naive", "haveged"}


def runtime_assets(repo, version):
    root = repo / "fancyss"
    expected = {}
    loader_file = root / "res/ss-shunt-page.js"
    revision = re.search(r"var revision = '([^']+)'", loader_file.read_text())
    require(revision and ('"revision":"' + revision[1] + '"') in (root / 'scripts/ss_admin_views.sh').read_text(),
            "incompatible shunt page and host revisions")
    paths = SHUNT_REQUIRED | {p.relative_to(root).as_posix() for folder in ("ss", "scripts")
                              for p in (root / folder).glob("ss_shunt*.sh")}
    for rel in sorted(paths):
        path = repo / "webs/dist" / Path(rel).name if rel.startswith("res/app/") else root / rel
        data = path.read_bytes()
        require(data and not path.is_symlink(), f"missing regular production asset {rel}")
        if rel == "res/ss-shunt-page.js":
            data = re.sub(rb"""(shunt-v2\.js)(?:\?v=[^"']*)?""",
                          lambda m: m[1] + b"?v=" + version.encode(), data)
            require(f"/res/app/shunt-v2.js?v={version}".encode() in data, "loader URL: js")
            require(b"'/res/app/shunt-v2.css'" in data and b"shunt-v2.css?" not in data and
                    b"--fss-page-revision" in data, "CSS must use a plain URL and a revision marker")
            require(b"createFssBridge" in data and b"fssAdminProfileGrant" in data, "loader bridge binding")
        if rel == "res/app/shunt-v2.js":
            for token in (b"FssShuntV2", b"createFssBridge", b"fssAdminProfileGrant", b"loadProfiles",
                          b"preview", b"pageRevision", version.encode()):
                require(token in data, f"missing production bridge export {token!r}")
            for token in (b"createMockBridge", b"A4:83:E7:11:22:33", b"mockDevices", b"localhost:5179"):
                require(token not in data, "preview-only fixture in production bundle")
        if rel == "res/app/shunt-v2.css":
            require(b"#fss_shunt_v2" in data and b"--fss-page-revision" in data, "advanced stylesheet")
        if rel.startswith("res/app/"):
            require(revision[1].encode() in data, f"wrong page revision: {rel}")
        expected["shadowsocks/" + rel] = hashlib.sha256(data).hexdigest()
    return expected


def platform_files(repo, platform, variant, manifest):
    donor = manifest["platform_bin_source"].get(platform, platform)
    require(donor == ("mtk" if platform == "ipq64" else platform), f"{platform}: wrong binary source")
    folder = repo / "fancyss" / ("bin-" + donor)
    omitted = {"README.md", "uredir"}
    if platform in ("ipq32", "ipq64"):
        omitted.add("curl-fancyss")
    if variant == "lite":
        omitted.update(FULL_ONLY)
    result = {p.name: digests(p)[0] for p in sorted(folder.iterdir()) if p.is_file() and p.name not in omitted}
    if variant != "lite":
        require(FULL_ONLY <= result.keys(), "full-only binary missing")
    return result


# Compression is expensive and most files occur in all fourteen packages.
# Retain only block counts, not the payloads.
storage_cache = {}


def storage_bytes(data, size_mod):
    key = hashlib.sha256(data).digest()
    if key not in storage_cache:
        storage_cache[key] = size_mod.calc_jffs2_bytes(data), size_mod.calc_ubifs_bytes(data)
    return storage_cache[key]


def check_size_manifest(manifest_bytes, regular_files, size_mod):
    require(manifest_bytes is not None, "missing shadowsocks/.size_manifest")
    text = manifest_bytes.decode("utf-8")
    lines = text.splitlines()
    require(len(lines) >= 1 and re.match(r"^# format=1 lzo=[01]$", lines[0]),
            ".size_manifest: invalid header")
    require(lines[0] == f"# format=1 lzo={int(size_mod.HAS_LZO)}", ".size_manifest: different LZO environment")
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
        actual_size, actual_md5, storage = regular_files[member_name]
        raw_bytes = int(raw_s)
        require(actual_size == raw_bytes,
                f".size_manifest:{lineno}: raw_bytes mismatch for {rel_path} ({raw_bytes} != {actual_size})")
        require(actual_md5 == md5_hex,
                f".size_manifest:{lineno}: md5 mismatch for {rel_path} ({md5_hex} != {actual_md5})")
        require(int(ext4_s) == size_mod.calc_ext4_bytes(raw_bytes),
                f".size_manifest:{lineno}: ext4_b mismatch for {rel_path}")
        require((int(jffs2_s), int(ubifs_s)) == storage, f".size_manifest:{lineno}: flash usage mismatch for {rel_path}")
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


def check_archive(path, arch, variant, version, tools, rules, size_mod, assets, binaries):
    edition = "lite" if variant == "lite" else "full"
    suffix = "_debug" if variant == "full_debug" else ""
    expected = dict(tools)
    seen_tools, seen_rules, names = set(), set(), set()
    regular_files, bin_hashes, asset_hashes = {}, {}, {}
    size_manifest_bytes = None
    with path.open("rb") as f:
        header = f.read(10)
    require(header[:8] == b"\x1f\x8b\x08\x00\x00\x00\x00\x00", "gzip header has a name, flags or timestamp")
    timestamp = None
    previous = ()
    with tarfile.open(path, "r|gz") as archive:
        for m in archive:
            require(m.isfile() or m.isdir(), f"unsafe member: {m.name}")
            require(m.name.split("/")[0] == "shadowsocks" and ".." not in m.name.split("/"), f"invalid path: {m.name}")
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
                regular_files[m.name] = (len(data), hashlib.md5(data).hexdigest(), storage_bytes(data, size_mod))
                if m.name.endswith(".sh") or m.name.startswith("shadowsocks/bin/") or m.name == "shadowsocks/ss/websocket":
                    require(m.mode == 0o755, f"not executable: {m.name}")
                if m.name.startswith("shadowsocks/bin/"):
                    bin_hashes[m.name[len("shadowsocks/bin/"):]] = hashlib.sha256(data).hexdigest()
                if m.name in assets or m.name.startswith("shadowsocks/res/app/"):
                    asset_hashes[m.name] = hashlib.sha256(data).hexdigest()
                require(not m.name.startswith(("shadowsocks/configs/", "shadowsocks/ss/shunt-ledger/")) and
                        Path(m.name).name not in ("sslinks_login.sh","shunt_profiles.json","port_slots.json","shunt_applied.json"),
                        f"private or unshipped file {m.name}")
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
                for token in (f"/res/ss-shunt-page.js?v={version}", f"/res/ss-admin.js?v={version}",
                              'id="fss_shunt_v2"', "fssShuntPage.init()", "fssShuntPage.save()"):
                    require(token in page, f"advanced page entry {token}")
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
    for name in asset_hashes.keys() | assets.keys():
        require(asset_hashes.get(name) == assets.get(name), f"advanced asset: {name}")
    if edition == "lite":
        require(not FULL_ONLY.intersection(bin_hashes), "full-only binary in lite")
    for name in bin_hashes.keys() | binaries.keys():
        require(bin_hashes.get(name) == binaries.get(name), f"platform binary: {name}")
    return len(regular_files)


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
    manifest = json.loads((repo / "scripts/release_manifest.json").read_text())
    sys.path.insert(0, str(repo / "scripts"))
    from release_tools import release_plan
    plan = release_plan(repo)
    require(set(abis) == {"arm","hnd","hnd_v8","mtk","ipq32","ipq64","qca"}, "platform matrix")
    for target, items in plan.items():
        donor = manifest["platform_bin_source"].get(target, target)
        for name, path in items.items():
            require(digests(path)[0] == digests(repo / "fancyss" / ("bin-" + donor) / name)[0],
                    f"{target}: stale mirror {name}")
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
    assets = runtime_assets(repo, version)
    variants = ("full", "lite", "full_debug") if args.debug else ("full", "lite")
    archives, keys = set(), {"name", "version"}
    for arch, abi in abis.items():
        for variant in variants:
            name = f"fancyss_{arch}_{variant}.tar.gz"
            archives.add(name)
            try:
                sha, md5 = digests(args.first / name)
                require((sha, md5) == digests(args.second / name), "archive digest differs")
                check_archive(args.first / name, arch, variant, version, hashes[abi], rules, size_mod, assets,
                              platform_files(repo, arch, variant, manifest))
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
