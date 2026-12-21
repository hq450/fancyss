#!/usr/bin/env python3
"""B01 offline behavior baseline for fancyss 3.6.11 and 3.6.12.

No router, live DBus, DNS, or installed service is used. A passing run means
the frozen observations (including known limitations) were reproduced.
"""
import argparse
import collections
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / 'scripts/tests/fixtures/shunt-v2'
GROUPS = {'legacy-dbus': 'L', 'demo-v1': 'D', 'profiles-v2': 'V', 'pairs': 'P'}
LABELS = {'equivalent': '等价', 'expected_difference': '预期差异',
          'indeterminate': '无法判定', 'failed': '失败'}


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, FIXTURES / path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique(pairs):
    obj = {}
    for key, val in pairs:
        require(key not in obj, 'duplicate JSON field: ' + key)
        obj[key] = val
    return obj


def read_json(path):
    return json.loads(path.read_bytes(), object_pairs_hook=unique)


def canonical(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':'), allow_nan=False)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def release_sources(release, pins):
    # Read the fixed tag object, never the potentially altered working scripts.
    result = {}
    for name, expected in pins['legacyScripts'].items():
        path = 'fancyss/scripts/' + name
        if release:
            data = (release / path).read_bytes()
        else:
            data = subprocess.check_output(
                ['git', '--no-replace-objects', '-C', str(ROOT), 'show', pins['release'] + ':' + path],
                env=dict(os.environ, GIT_ALLOW_PROTOCOL='', GIT_OPTIONAL_LOCKS='0'), timeout=30)
        require(sha(data) == expected, 'unexpected 3.6.11 script: ' + name)
        result[name] = data.decode('utf-8')
    return result


def verify_packages(root, pins):
    path = root / 'packages/version.json.js'
    require(sha(path.read_bytes()) == pins['inputs']['packages/version.json.js'], 'release manifest changed')
    table = read_json(path)
    require(table['version'] == '3.6.11', 'unexpected package version')
    keys = pins['releasePackages']
    require(len(keys) == 14, 'expected seven platforms with full and lite packages')
    tools = ['node-tool', 'xapi-tool', 'chinadns-ng', 'smartdns', 'xray']
    for key, expected in keys.items():
        platform, edition = key.rsplit('_', 1)
        pkg = path.parent / ('fancyss_' + key + '.tar.gz')
        data = pkg.read_bytes()
        require(sha(data) == expected == table['sha256_' + key] and
                hashlib.md5(data).hexdigest() == table['md5_' + key], 'package digest: ' + key)
        # Check members without unpacking or running package contents.
        with tarfile.open(pkg, 'r:gz') as archive:
            require(archive.extractfile('shadowsocks/ss/version').read().strip() == b'3.6.11', key)
            names = set(archive.getnames())
            require(('shadowsocks/bin/tuic-client' in names) == (edition == 'full'), key + ' edition')
            for exe in tools:
                member = 'shadowsocks/bin/' + exe
                require(archive.getmember(member).isfile(), key + ' ' + exe)
                # build.sh gen_folder() uses bin-mtk as the IPQ64 staging directory.
                stage = 'mtk' if platform == 'ipq64' else platform
                binary = root / 'fancyss' / ('bin-' + stage) / exe
                require(sha(archive.extractfile(member).read()) == sha(binary.read_bytes()),
                        key + ' staged binary: ' + exe)
    return len(keys)


def load_cases():
    cases = {}
    for group, prefix in GROUPS.items():
        rows = read_json(FIXTURES / group / 'cases.json')
        require(isinstance(rows, list) and rows, group + ' missing')
        for row in rows:
            key = row['id']
            require(re.fullmatch(prefix + r'\d{2,}', key) and key not in cases, 'case ID: ' + key)
            require(row['status'] in LABELS and row['status'] != 'failed', key + ' status')
            require(row['title'] and row['note'] and row['covers'] and
                    all(re.fullmatch(r'T(0[1-9]|1[0-4])', t) for t in row['covers']), key + ' metadata')
            require(isinstance(row['expected'], dict) and row['expected'], key + ' expected fields')
            cases[key] = row
    return cases


def preview(root, tmp):
    source = root / 'webs'
    # Fresh process, no inherited NODE_OPTIONS or preload modules. Permit
    # reading only fixture/source trees, never allow Node to write files.
    node = shutil.which('node')
    require(node, 'Node 22 is required')
    env = {'HOME': str(tmp), 'TMPDIR': str(tmp), 'LC_ALL': 'C', 'PATH': '/usr/bin:/bin'}
    args = ['unshare', '-Urn', node, '--permission', '--allow-fs-read=' + str(FIXTURES),
            '--allow-fs-read=' + str(source), str(FIXTURES / 'preview.mjs'), str(source)]
    output = subprocess.check_output(args, cwd=tmp, env=env, timeout=30)
    return json.loads(output, object_pairs_hook=unique)


def observe(sources, root, cases, legacy):
    with tempfile.TemporaryDirectory(prefix='fss-b01-') as work:
        tmp = Path(work)
        old = legacy.run(sources, tmp)
        modern = preview(root, tmp)
        require(not list(tmp.iterdir()), 'unexpected leftover files in the sandbox')
    require(set(old) == {k for k in cases if k.startswith('L')}, 'legacy case set differs')
    require(set(modern) == set(cases) - set(old), 'preview case set differs')
    for key, case in cases.items():
        if not key.startswith('P'):
            continue
        # Compare device, logical route and exit for the same source packet.
        # Both sides are observed first; expected values never feed the adapters.
        source = old[case['input']['legacy']]
        before = {'device': source['device_id'], 'inbound': source['inbound'],
                  'rule': source['logical_rule_id'], 'outbound': source['outbound']}
        after = modern[key]
        after['changes'] = ','.join(sorted(k for k, v in before.items() if after[k] != v))
    return {**old, **modern}


def compare(cases, observations):
    results = []
    for key, case in cases.items():
        row = {k: case[k] for k in ('id', 'title', 'covers', 'note')}
        actual = observations[key]
        expected = case['expected']
        # Compare JSON types as well as values (in Python, 1 == True).
        fields = sorted(set(actual) | set(expected))
        mismatch = [f for f in fields if f not in expected or f not in actual or
                    canonical(actual[f]) != canonical(expected[f])]
        row.update(status='failed' if mismatch else case['status'], actual=actual)
        if key.startswith('P'):
            row['legacy'] = case['input']['legacy']
        if mismatch:
            row.update(mismatch=mismatch, expected=expected)
        results.append(row)
    return results


def run(args):
    snap = module('snapshot', 'snapshot.py')
    legacy = module('legacy', 'legacy-dbus/legacy.py')
    pins = snap.PINS
    root = args.dev_root.resolve()
    release = args.release_root.resolve() if args.release_root else None
    sources = release_sources(release, pins)
    # Strict by default. Only the explicit candidate mode allows a new JS implementation.
    if not args.candidate:
        snap.check_webs(root)
    for name, expected in pins['inputs'].items():
        if name == 'packages/version.json.js':
            continue
        require(snap.digest(root / name) == expected, 'baseline input changed: ' + name)
    pkg_count = verify_packages(release or root, pins)
    if release:
        require((release / 'fancyss/ss/version').read_text().strip() == '3.6.11', 'wrong release tree')
    cases = load_cases()
    require(set(cases) == set(pins['caseIds']), 'fixture IDs changed; missing or unexpected cases')
    files = list(FIXTURES.rglob('*.json')) + list(FIXTURES.rglob('*.mjs')) + list(FIXTURES.rglob('*.py'))
    files += list(snap.web_files(root).values()) + [Path(__file__).resolve()]
    fingerprint = {p: snap.digest(p) for p in files}
    observed = observe(sources, root, cases, legacy)
    for i in range(1, args.repeat):
        repeated = observe(sources, root, cases, legacy)
        unstable = [key for key in cases if canonical(observed[key]) != canonical(repeated[key])]
        require(not unstable, 'non-deterministic results: ' + ', '.join(unstable))
    require(all(snap.digest(f) == before for f, before in fingerprint.items()), 'test modified input files')
    results = compare(cases, observed)
    counts = collections.Counter(r['status'] for r in results)
    report = {
        'release': pins['release'], 'devBase': pins['development'], 'candidate': args.candidate,
        'checkedPackages': pkg_count, 'repeat': args.repeat, 'guardSelfTest': legacy.guard_checks,
        'websSha256': sha(''.join(fingerprint[p] + '  ' + name + '\n' for name, p in
                                  sorted(snap.web_files(root).items())).encode()),
        'observationsSha256': sha(canonical(observed).encode()),
        'counts': {k: counts[k] for k in LABELS}, 'results': results,
    }
    if args.json:
        print(json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2))
    else:
        for row in results:
            print(row['id'], LABELS[row['status']], row['title'])
            if row.get('mismatch'):
                print('  fields:', ', '.join(row['mismatch']))
                print('  expected:', canonical(row['expected']))
                print('  actual:  ', canonical(row['actual']))
        print('B01 |', len(results), 'cases x', args.repeat, '|', pkg_count, 'packages |',
              ' / '.join(LABELS[k] + ' ' + str(counts[k]) for k in LABELS))
        print('Observation SHA256:', report['observationsSha256'])
    return 1 if counts['failed'] else 0


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release-root', type=Path, help='extracted B01 release instead of local Git')
    parser.add_argument('--dev-root', type=Path, default=ROOT, help='extracted B01 dev tree (default: checkout)')
    parser.add_argument('--candidate', action='store_true', help='allow changed webs sources; still compare every case')
    parser.add_argument('--repeat', type=int, default=2, choices=range(1, 11))
    parser.add_argument('--json', action='store_true', help='emit deterministic machine-readable report')
    args = parser.parse_args()
    try:
        sys.exit(run(args))
    except (ValueError, KeyError, OSError, subprocess.SubprocessError, RuntimeError, tarfile.TarError) as exc:
        print('B01: ' + str(exc), file=sys.stderr)
        sys.exit(2)
