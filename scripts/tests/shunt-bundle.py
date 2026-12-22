#!/usr/bin/env python3
"""Compare the in-process host projection against each independent consumer.
Usage: python3 -BS shunt-bundle.py NODE_TOOL BIN_DIR [BASELINE_NODE_TOOL]
"""
import json
import os
from pathlib import Path
import runpy
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
R = runpy.run_path(str(HERE/"fixtures/shunt-v2-b06/resources.py"))
DAT = HERE.parents[1]/"fancyss/ss/rules_ng2/dat"
INGRESS = dict(bridge="br33", id="1234567890ab")


def fixture(devices, rules, targets, extra=0, dual=False):
    nodes = []
    for i in range(1, targets+1):
        entry = R["node"](i, 0, name="Example"+str(i), server="198.51.100.99",
                          port=str(38700+i), method="aes-128-gcm", password="synthetic")
        if i > targets-4 and targets >= 8:
            entry.update(type=9, anytls_pass="example", anytls_sni="fixture.test", anytls_ai="1")
        nodes.append(entry)
    cards = [R["device"](i+30, 2 if i<32 else 7) for i in range(devices)]
    for c in cards:
        c.update(outbound_policy="follow_shunt" if c["mode"] == 2 else "pin_main")
    rows = [R["rule"](i, i % targets+1, pair=extra>0) for i in range(rules)]
    for i, rule in enumerate(rows):
        rule["custom_domains"] = [f"domain:r{i}d{n}.b33.test" for n in range(1+extra)]
    doc = R["request"](nodes=nodes, devices=cards, rules=rows, arch="mtk")
    doc.update(proxyIpv6=dual, xrayLists=dict(whiteDomains=["white.test"], blackDomains=[],
                                              whiteCidrs=[], blackCidrs=[]))
    return doc


def invoke(binary, sub, obj, folder, bins, reject=False):
    args = [binary, "shunt-"+sub, "--stdin", "--output-dir", folder]
    if sub in ("runtime", "bundle", "ondemand"):
        args += ["--bin-dir", bins]
    if sub in ("bundle", "ondemand"):
        args += ["--dat-dir", DAT]
    raw = obj if isinstance(obj, bytes) else json.dumps(obj, separators=(",", ":")).encode()
    p = sp.run(args, input=raw, capture_output=True, timeout=30)
    reply = json.loads(p.stdout)
    if reject:
        assert p.returncode and not reply.get("ok") and not folder.exists(), sub
        return
    assert not p.returncode and reply["ok"], (sub, str(reply.get("errors", ""))[:160])


def compare(root, tool, bins, reference, doc):
    req = dict(snapshot=doc, leases=[], availablePorts=list(range(22000, 22016)))
    target = root/"bundle"
    invoke(tool, "bundle", dict(req, ingress=INGRESS), target, bins)
    invoke(reference, "runtime", req, root/"runtime", bins)
    packet = json.loads((root/"runtime/xray-request.json").read_bytes())
    invoke(reference, "cold", packet, root/"cold", bins)
    invoke(reference, "ondemand", packet["snapshot"], root/"ondemand", bins)
    dual = dict(snapshot=packet["snapshot"], plan=packet["plan"], ingress=INGRESS)
    invoke(reference, "dual", dual, root/"dual", bins)
    expected = {}
    for kind in ("cold", "runtime", "dual", "ondemand"):
        for f in (root/kind).iterdir():
            if f.name == "xray-request.json":
                continue
            name = kind+".receipt" if f.name == "receipt.json" else f.name
            expected[name] = f.read_bytes()
    expected["core.json"] = b'{"mode":"xray"}'
    assert set(expected) == {p.name for p in target.iterdir()}
    for name, content in expected.items():
        assert (target/name).read_bytes() == content, name
        assert (target/name).stat().st_mode & 0o777 == 0o600
    return len(expected)


def main():
    assert __debug__
    os.umask(0o077)
    tool, bins = (Path(s).resolve(strict=True) for s in sys.argv[1:3])
    reference = Path(sys.argv[3]).resolve(strict=True) if len(sys.argv)>3 else tool
    with tempfile.TemporaryDirectory(dir="/tmp") as w:
        root = Path(w)
        for i, spec in enumerate(((0,0,1), (32,16,8), (56,64,16), (56,64,16,63), (8,8,4,0,True))):
            folder = root/str(i)
            folder.mkdir()
            print(spec, compare(folder, tool, bins, reference, fixture(*spec)), "identical")
        req = dict(snapshot=fixture(8,4,2), leases=[], availablePorts=[], ingress=INGRESS)
        for item in (dict(req, plan={}), dict(req, ingress=dict(INGRESS, bridge="eth0")),
                     dict(req, snapshot=fixture(33,65,1)), dict(req, snapshot=fixture(8,8,8)),
                     b'{"leases":[],'+json.dumps(req).encode()[1:]):
            invoke(tool, "bundle", item, root/"blocked", bins, True)
        req["snapshot"]["profiles"]["default_gate"]["ingress_mode"] = "all"
        invoke(tool, "bundle", req, root/"blocked", bins, True)
        print("rejected external plan, invalid ingress, over-limit, missing ports, duplicate keys and unacknowledged global risk")


if __name__ == "__main__":
    main()
