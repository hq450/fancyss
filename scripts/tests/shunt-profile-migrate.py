#!/usr/bin/env python3
"""B05 offline regression. No fetch, live DBus, installation or router access."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
import tempfile


HERE = Path(__file__).resolve().parent
FIXTURES = HERE / "fixtures/shunt-v2-b05"
B04 = "2b4a8f61619d0747bca989bc7e7f59c53cbbf740955f8c0c7133d1e62df7c0a3"


def execute(*cmd):
    return subprocess.check_output(["unshare", "-Urn", *cmd], stdin=subprocess.DEVNULL, timeout=240)


def regression(binary, old):
    python = [sys.executable, "-BS"]
    return {
        "suite": "B05",
        "behavior": json.loads(execute(*python, FIXTURES / "behavior.py", binary, old)),
        "demo": json.loads(execute("node", FIXTURES / "demo.mjs", binary)),
        "guards": json.loads(execute(*python, FIXTURES / "guards.py", binary)),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, nargs="+", help="node-tool or QEMU wrapper")
    parser.add_argument("--b04-report", type=Path, help="reuse a digest-checked B04 report instead of replaying ash")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    binaries = [p.resolve(strict=True) for p in args.binary]
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="fancyss-b05-") as tmp:
        old = args.b04_report
        if old is None:
            old = Path(tmp, "b04.json")
            old.write_bytes(execute(sys.executable, "-BS", HERE / "shunt-legacy-acl.py", binaries[0], "--json"))
        if sha256(old.read_bytes()).hexdigest() != B04:
            raise ValueError("B04 report differs from the frozen observations")
        report = regression(binaries[0], old)
        for binary in binaries[1:]:
            other = regression(binary, old)
            if other != report:
                raise ValueError("B05 output differs for " + str(binary))
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True))
    else:
        print("DBus: {snapshots} inputs, {idempotent_outputs} stable exports, {replayed} probes, "
              "{different_actions} flagged policy changes".format(**report["behavior"]))
        print("Demo:", report["demo"]["total"], "guards:", report["guards"]["total"],
              "identical targets:", len(binaries))


if __name__ == "__main__":
    main()
