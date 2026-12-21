#!/usr/bin/env python3
"""Host-only cold-process measurements. No proxy, router or DNS is running."""
import argparse
from hashlib import sha256
import json
from math import ceil
from pathlib import Path
import runpy
from statistics import median
import subprocess
import tempfile
import time


HERE = Path(__file__).resolve().parent


def boundary():
    cases = runpy.run_path(str(HERE / "resources.py"))
    device, rule, node = (cases[key] for key in ("device", "rule", "node"))
    cards = [device(i, 2) for i in range(1, 33)]
    for i in range(24):
        calls = [rule(n, (n - 1) % 16 + 1, pair=True) for n in range(i + 1, 65, 24)]
        card = device(i + 33, 7, *calls)
        card.update(match_mode="ip_mac", mac="02:00:00:00:03:%02X" % (i + 1), ipv6_mode="mac")
        card["gate"]["ingress_mode"] = "on_demand"
        cards.append(card)
    nodes = [node(i, {2: 1, 3: 7, 4: 9, 5: 9}.get(i, 4)) for i in range(1, 17)]
    return cases["request"](nodes=nodes, devices=cards, limits={
        "maxDevices": 56, "maxKernelCards": 32, "maxXrayCards": 24, "maxRules": 64,
        "maxPhysicalRules": 128, "maxSidecars": 4, "maxTargets": 16,
    })


def measure(binary, name, snapshot, repetitions, work):
    src = json.dumps(snapshot, ensure_ascii=False, separators=(",", ":")).encode()
    durations, peaks = [], []
    output = None
    for i in range(repetitions + 1):
        start = time.monotonic_ns()
        r = subprocess.run(["/usr/bin/time", "-f", "%M", binary, "shunt-plan", "--stdin"],
                           input=src, capture_output=True, check=True, cwd=work, timeout=15)
        ms = (time.monotonic_ns() - start) / 1e6
        if i == 0:
            output = r.stdout
            continue
        if r.stdout != output:
            raise ValueError("plan changed between identical inputs")
        durations.append(ms)
        peaks.append(int(r.stderr))
    usage = json.loads(output)["resources"]
    if name == "at-limits":
        for key, value in dict(devices=56, kernelCards=32, xrayCards=24, logicalRules=64,
                               physicalRules=128, targets=16, sidecars=4, sidecarProcesses=3,
                               listeners=26, listenerFds=52).items():
            if usage[key] != value:
                raise ValueError("unexpected {}: {}".format(key, usage[key]))
    return dict(name=name, repetitions=repetitions, inputBytes=len(src), outputBytes=len(output),
                outputSha256=sha256(output).hexdigest(), peakRssKiB=max(peaks),
                medianMs=round(median(durations), 3),
                p95Ms=round(sorted(durations)[ceil(repetitions * 0.95) - 1], 3), resources=usage)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    demo = runpy.run_path(str(HERE / "matrix.py"))["request"]()
    with tempfile.TemporaryDirectory() as work:
        results = [measure(args.binary.resolve(strict=True), k, doc, 31, work)
                   for k, doc in [("B01-mixed", demo), ("at-limits", boundary())]]
    print(json.dumps(results, indent=2))
