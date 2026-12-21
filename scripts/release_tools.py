#!/usr/bin/env python3
"""Verify pinned distributions before populating the platform mirrors."""
import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import platform
import re
import shutil
import subprocess


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def verify_sums(directory, filename, expected):
    rows = {}
    for line in (directory / filename).read_text().splitlines():
        checksum, name = line.split()
        require(name not in rows and name in expected, f"{directory}/{filename}: unexpected or duplicate {name}")
        path = directory / name
        require(path.is_file() and not path.is_symlink() and path.stat().st_mode & 0o111,
                f"missing/non-executable {path}")
        require(digest(path) == checksum, f"SHA256 mismatch: {path}")
        rows[name] = checksum
    require(rows.keys() == expected, f"{directory}/{filename}: missing {expected - rows.keys()}")


def release_plan(repo, run_host=True):
    manifest = json.loads((repo / 'scripts/release_manifest.json').read_text())
    abis = manifest['abis']
    targets = {*abis.values(), 'x86_64'}
    binaries = repo / 'binaries'
    plan = {p: {} for p in abis}
    by_dist = defaultdict(set)
    for tool in manifest['zig_tools']:
        exe, module = tool['exe'], tool['module']
        ver = (repo / 'tool' / module / 'VERSION').read_text().strip()
        require(re.fullmatch(r'\d+\.\d+(?:\.\d+)?', ver), f"{module}: invalid version {ver!r}")
        folder = binaries / tool['dist']
        prefix = f'{exe}-v{ver}-linux-'
        expected = {prefix + abi for abi in targets}
        require({p.name for p in folder.glob(f'{exe}-v*-linux-*')} == expected, f"{module}: unexpected distribution versions or targets")
        by_dist[folder, ver].update(expected)
        for p, abi in abis.items():
            require(exe not in plan[p], f'duplicate executable {exe}')
            plan[p][exe] = folder / (prefix + abi)
    for (folder, ver), names in by_dist.items():
        filename = f'SHA256SUMS-v{ver}'
        require({p.name for p in folder.glob('SHA256SUMS-v*')} == {filename}, f"{folder}: stale checksum index")
        verify_sums(folder, filename, names)
    if run_host and platform.machine() == 'x86_64':
        for item in manifest['zig_tools']:
            ver = (repo / 'tool' / item['module'] / 'VERSION').read_text().strip()
            path = binaries / item['dist'] / f"{item['exe']}-v{ver}-linux-x86_64"
            result = subprocess.check_output([str(path), item['version_arg']], stderr=subprocess.STDOUT,
                                             timeout=10, text=True).splitlines()
            require(result and result[0].strip() == ver, f"{path}: embedded version mismatch")
    smart, china = manifest['smartdns'], manifest['chinadns_ng']
    sd = binaries / 'smartdns' / smart['version']
    cd = binaries / 'chinadns-ng'
    require((sd.parent / 'latest.txt').read_text().strip() == sd.name, 'SmartDNS version pointer')
    verify_sums(sd, 'sha256sum.txt', {'smartdns_' + target for target in smart['targets'].values()})
    raw = {'chinadns-ng+wolfssl@' + cpu + '@fast+lto' for cpu in china['targets'].values()}
    cache = {'aarch64': 'aarch64-linux-musl', 'armv7a': 'arm-linux-musleabi@v7a',
             'armv7hf': 'arm-linux-musleabi@v7a', 'armv5te': 'arm-linux-musleabi@v5te'}
    verify_sums(cd, 'SHA256SUMS', raw | {p + '.upx' for p in raw} |
                {'chinadns-ng+wolfssl@' + china['targets']['aarch64'] + '@debug'} |
                {'dns_cache_mgr@' + t for t in cache.values()})
    for p, abi in abis.items():
        plan[p]['chinadns-ng'] = cd / ('chinadns-ng+wolfssl@' + china['targets'][abi] + '@fast+lto.upx')
        plan[p]['dns_cache_mgr'] = cd / ('dns_cache_mgr@' + cache[abi])
        plan[p]['smartdns'] = sd / ('smartdns_' + smart['targets'][abi])
        donor = manifest['platform_bin_source'].get(p, p)
        require(abis[donor] == abi, f"incompatible bin source: {p} <- {donor}")
    return plan


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sync', action='store_true')
    parser.add_argument('--repo', type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    repo = args.repo.resolve()
    plan = release_plan(repo)
    for platform_name, tools in plan.items():
        for exe, src in tools.items():
            dst = repo / 'fancyss' / ('bin-' + platform_name) / exe
            require(not dst.is_symlink(), f"unexpected symlink {dst}")
            if args.sync:
                shutil.copy2(src, dst)
            require(dst.is_file() and dst.stat().st_mode & 0o111 and digest(dst) == digest(src), f"stale {dst}")
    print(f"Verified {sum(map(len, plan.values()))} platform binaries")


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        raise SystemExit(str(exc))
