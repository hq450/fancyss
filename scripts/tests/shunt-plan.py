#!/usr/bin/env python3
"""B06 read-only plan regression. The legacy suite also creates temporary
B05 exports, never applied configurations. All children run without network."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
FIX = HERE / "fixtures/shunt-v2-b06"
B04 = "2b4a8f61619d0747bca989bc7e7f59c53cbbf740955f8c0c7133d1e62df7c0a3"


def run(*cmd):
    return subprocess.check_output(["unshare", "-Urn", *cmd], stdin=subprocess.DEVNULL, timeout=300)


def compare(binary, source):
    py = [sys.executable, "-BS"]
    reports = {"suite": "B06"}
    for group in ("matrix", "resources", "dns", "legacy", "demo"):
        extra = [source] if group == "legacy" else []
        reports[group] = json.loads(run(*py, FIX / (group + ".py"), binary, *extra))
    reports["conflicts"] = json.loads(run("node", FIX / "conflicts.mjs", binary))
    return reports


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, nargs="+", help="node-tool binary or QEMU wrapper")
    parser.add_argument("--b04-report", type=Path, help="optional frozen report to skip regenerating the 3.6.11 observations")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    targets = [p.resolve(strict=True) for p in args.binary]
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="fss-b06-") as root:
        source = args.b04_report
        if source is None:
            source = Path(root, "observations.json")
            source.write_bytes(run(sys.executable, "-BS", HERE / "shunt-legacy-acl.py", targets[0], "--json"))
        if sha256(source.read_bytes()).hexdigest() != B04:
            raise ValueError("B04 digest differs from frozen observations")
        result = compare(targets[0], source)
        for target in targets[1:]:
            other = compare(target, source)
            for group in result:
                if other[group] != result[group]:
                    raise ValueError("{} differs for {}".format(group, target))
    if args.json:
        print(json.dumps(result, sort_keys=True, ensure_ascii=False, indent=2))
    else:
        print("B06: v2={}, pairs={}, decisions={}, examples={}, conflicts={}, DNS={}, resources={}".format(
            len(result["matrix"]["baseline"]), len(result["matrix"]["pairs"]), len(result["matrix"]["decisions"]),
            len(result["matrix"]["examples"]), result["conflicts"]["total"],
            result["dns"]["cases"], result["resources"]["total"]))
        print("Legacy: {snapshots} snapshots, {replayed} probes, "
              "{different_actions} action changes with blocking reports".format(**result["legacy"]))
        print("Identical targets:", len(targets))


if __name__ == "__main__":
    main()
