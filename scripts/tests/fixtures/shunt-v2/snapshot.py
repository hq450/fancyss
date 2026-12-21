#!/usr/bin/env python3
"""Restore both pinned B01 trees from local Git objects, including gitlinks.

This never checks out, fetches or changes the source repository. The destination
must be new. Only regular files are present in these two pinned trees.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tarfile

BASE = Path(__file__).resolve().parent
REPO = BASE.parents[3]
PINS = json.loads((BASE / 'baseline.json').read_text())


def require(ok, why):
    if not ok:
        raise ValueError(why)


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for data in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(data)
    return h.hexdigest()


def web_files(root):
    """Include all project files, not installed dependencies or build output."""
    return {p.relative_to(root).as_posix(): p for p in (root / 'webs').rglob('*')
            if p.is_file() and p.relative_to(root / 'webs').parts[0] not in
            ('node_modules', 'dist', '.vite')}


def check_webs(root):
    files = web_files(root)
    expected = PINS['webs']
    require(set(files) == set(expected), 'webs file set changed: ' +
            str(sorted(set(files) ^ set(expected))))
    for name, path in files.items():
        require(not path.is_symlink() and digest(path) == expected[name]['sha256'],
                'webs source changed: ' + name)
        require(bool(path.stat().st_mode & 0o111) == (expected[name]['mode'] == '755'),
                'webs executable bit changed: ' + name)


def export_git(repo, rev, dest, skip_webs=False, links=None):
    cmd = ['git', '--no-replace-objects', '-C', str(repo)]
    env = dict(os.environ, GIT_OPTIONAL_LOCKS='0', GIT_ALLOW_PROTOCOL='')
    tree = subprocess.check_output(cmd + ['ls-tree', '-rz', rev], env=env)
    pending = {}
    with subprocess.Popen(cmd + ['cat-file', '--batch'], env=env,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as blobs:
        for entry in tree.split(b'\0'):
            if not entry:
                continue
            info, raw = entry.split(b'\t', 1)
            mode, kind, oid = info.decode('ascii').split()
            path = Path(os.fsdecode(raw))
            require(not path.is_absolute() and '..' not in path.parts, 'unsafe Git path')
            if skip_webs and path.parts[0] == 'webs':
                continue
            if kind == 'commit':
                pending[path.as_posix()] = oid
                continue
            require(mode in ('100644', '100755') and kind == 'blob', str(path))
            blobs.stdin.write((oid + '\n').encode('ascii'))
            blobs.stdin.flush()
            obj, typ, size = blobs.stdout.readline().decode('ascii').split()
            require(obj == oid and typ == kind, str(path))
            output = dest / path
            output.parent.mkdir(parents=True, exist_ok=True)
            # Verify the bytes against the pinned Git object, not a working file.
            checksum = hashlib.sha1(('blob ' + size + '\0').encode('ascii'))
            remaining = int(size)
            with output.open('xb') as out:
                while remaining:
                    data = blobs.stdout.read(min(remaining, 1024 * 1024))
                    require(data, 'truncated Git object ' + oid)
                    out.write(data)
                    checksum.update(data)
                    remaining -= len(data)
            require(checksum.hexdigest() == oid and blobs.stdout.read(1) == b'\n', str(path))
            output.chmod(int(mode[-3:], 8))
        blobs.stdin.close()
        require(blobs.wait() == 0, 'git cat-file failed')
    require(pending == (links or {}), 'unexpected submodule set')
    for name, commit in pending.items():
        export_git(repo / name, commit, dest / name)


def overlay(dest, archive):
    if archive:
        require(digest(archive) == PINS['websArchive'], 'wrong webs archive')
        with tarfile.open(archive, 'r:gz') as tar:
            for item in tar:
                require(item.isfile() and item.name in PINS['webs'], 'unexpected overlay entry')
                path = dest / item.name
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open('xb') as out:
                    out.write(tar.extractfile(item).read())
                path.chmod(int(PINS['webs'][item.name]['mode'], 8))
    else:
        check_webs(REPO)
        for name, path in web_files(REPO).items():
            target = dest / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(path.read_bytes())
            target.chmod(int(PINS['webs'][name]['mode'], 8))
    check_webs(dest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('destination', type=Path)
    parser.add_argument('--webs-archive', type=Path, help='B01 webs-3.6.12.tar.gz')
    args = parser.parse_args()
    root = args.destination.resolve()
    require(root != REPO and REPO not in root.parents, 'restore outside the repository')
    root.mkdir(mode=0o700, parents=True, exist_ok=False)
    for version, rev in [('3.6.11', 'release'), ('3.6.12', 'development')]:
        dest = root / version
        export_git(REPO, PINS[rev], dest, rev == 'development', PINS['submodules'])
        if rev == 'development':
            overlay(dest, args.webs_archive)
        files = sorted(p for p in dest.rglob('*') if p.is_file())
        with (root / (version + '.sha256')).open('x', encoding='utf-8') as output:
            for path in files:
                print(digest(path), path.relative_to(dest).as_posix(), sep='  ', file=output)
        require(digest(root / (version + '.sha256')) == PINS['fileInventories'][version],
                'restored tree differs from B01: ' + version)
        print(version, PINS[rev], len(files), 'files', flush=True)


if __name__ == '__main__':
    main()
