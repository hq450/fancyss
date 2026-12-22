#!/usr/bin/env python3
"""Bridge static sets and rollback. Ubuntu: python3 -BS shunt-live-static.py NODE_TOOL BIN_DIR ANYSERVER."""
import ipaddress
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess as sp
import sys
import tempfile

H = runpy.run_path(str(Path(__file__).with_name("shunt-host.py")))
D, C, DNS, run = (H[k] for k in ("D", "C", "DNS", "run"))
V4, V6 = "198.51.100.96/29", "2001:db8:15:2::/124"


def prepare(tmp, dual):
    # /proc/net/ip6_tables_* may be unreadable in the user namespace.
    # Supply only discovery flags. The actual rules, sets and forwarding run here.
    p = tmp/"scripts/ss_shunt_backup.sh"
    line = 'ip6=true; sets=true; redir=true; tproxy=true; policy=' + ("true" if dual else "false")
    p.write_text(p.read_text().replace('ip -6 rule show >/dev/null 2>&1 && policy=true', line))
    wrapper = tmp/"bin/ipset"
    wrapper.write_text(f"""#!/bin/sh
real={shutil.which("ipset")}
case "$1:$2" in
swap:FL_*_static6)
    if [ -f {tmp}/fail6 ]; then
        v4=$(cat {tmp}/v4)
        "$real" test "$v4" {D['DEST']} >/dev/null 2>&1 && echo switched >{tmp}/proof
        mv {tmp}/fail6 {tmp}/failed
        exit 1
    fi ;;
esac
exec "$real" "$@"
""")
    wrapper.chmod(0o700)


def exercise(tmp, dual):
    prepare(tmp, dual)
    call = H["bridge_caller"](tmp)
    H["automatic_start"](tmp, call)

    def apply(nets):
        view = call("loadProfiles")
        doc = view["profiles"]
        doc["default_gate"].update(ingress_mode="on_demand", ports="all")
        rule = C["B"]["rule"]
        rows = [rule("pin", 3, domains=["domain:pin.test"])]
        if nets:
            rows.append(rule("cidrs", 3, addresses=nets))
        doc["remaining_xray"].update(default_target=dict(kind="direct"), rules=rows)
        args = dict(baseRev=view["savedRev"], profiles=doc)
        plan = call("planChanges", **args)
        assert plan["ok"], plan.get("errors")
        res = call("applyChanges", **args, planId=plan["planId"], candidateDigest=plan["candidateDigest"])
        print("tier", plan["tier"], res.get("execution"))
        return res

    base = apply([])
    assert base["ok"] and base["tier"] == 4
    live = tmp/"host"/(tmp/"host/active").read_text().strip()
    meta = json.loads((live/"dual/dual.json").read_bytes())
    print("mode", meta["requested"], meta["reason"], meta["v4"]["sets"])
    assert meta["requested"] and meta["filterAAAA"] != dual
    assert meta["reason"] == ("" if dual else "policy_routing6_unavailable")
    assert (meta["v6"] is not None) == dual
    names = [meta["v4"]["sets"]["shunt_od_static"]]
    if dual:
        names.append(meta["v6"]["sets"]["shunt_od_static6"])
    (tmp/"v4").write_text(names[0])
    workers = [live/k for k in ("core.worker", "dns.worker")]
    initial = [f.read_bytes() for f in workers]

    def check(i, nets):
        assert [f.read_bytes() for f in workers] == initial
        assert not (tmp/"host/change").exists() and b"FL_" not in run("ipset", "list", "-n")
        for name, net in zip(names, (V4, V6)):
            rows = run("ipset", "save", name).decode().splitlines()
            assert [ipaddress.ip_network(l.split()[2]) for l in rows if l.startswith("add ")] == (
                [ipaddress.ip_network(net)] if net in nets else []), rows
        for k, addr in enumerate([C["TV"], *D["V6"]]):
            expected = (V4 in nets) if not k else (dual and V6 in nets)
            got = C["tcp"](addr, 32000+10*i+k, 22)
            assert got == ("proxy3" if expected else "direct"), (i, k, got)
        assert DNS["client"]("pin.test", 28, "udp", 33000+i) == (
            sorted(DNS["TARGETS"][28]) if dual else [])
        print("verified", i, nets)

    check(0, [])
    last = []
    rev = base["appliedRev"]
    steps = [("add4", [V4]), ("add6", [V4,V6]), ("del4", [V6]), ("del6", [])]
    if dual:
        steps.append(("partial", [V4,V6]))
    steps.extend([("both", [V4,V6]), ("health", []), ("retry", [])])
    for i, (op, nets) in enumerate(steps, 1):
        if op == "partial":
            (tmp/"fail6").touch()
        if op == "health":
            (tmp/"reject-once").touch()
            os.environ["FSS_VERIFY_FULL_PROBE"] = "1"
        files = [live/k for k in ("snapshot", "files.md5", "xray.json", "dual/dual.json",
                                  "ondemand/shunt_od_static.txt", "ondemand/shunt_od_static6.txt")]
        before = [f.read_bytes() for f in files]
        try:
            reply = apply(nets)
        finally:
            if op == "health":
                os.environ.pop("FSS_VERIFY_FULL_PROBE", None)
        tier = 1 if not dual and op in ("add6", "del6") else 2
        assert reply["tier"] == tier
        steps_run = [row["step"] for row in reply["execution"]]
        assert steps_run == (["prepare"] + (["static"] if tier == 2 else []) +
                             ([] if op == "partial" else ["routing"]))
        print(op, reply.get("status"), reply.get("tier"))
        if op in ("partial", "health"):
            assert reply["status"] == "failed_rolled_back"
            assert reply["savedRev"] > reply["appliedRev"] == rev
            assert [f.read_bytes() for f in files] == before
            view = call("loadProfiles")
            def entries(doc):
                return [ip for rule in doc["remaining_xray"]["rules"] for ip in rule["custom_ips"]]
            assert entries(view["profiles"]) == nets
            assert entries(view["appliedProfiles"]) == last
            if op == "partial":
                assert (tmp/"proof").read_text().strip() == "switched" and (tmp/"failed").exists()
            else:
                assert not (tmp/"reject-once").exists()
        else:
            assert reply["ok"] and reply["savedRev"] == reply["appliedRev"] > rev
            last, rev = nets, reply["appliedRev"]
        check(i, last)
    run("busybox", "sh", tmp/"ss/ssconfig.sh", "stop")
    stopped_sets = run("ipset", "list", "-n")
    assert b"fss_" not in stopped_sets and b"FSH" not in stopped_sets


def main(suite=exercise, legacy=None):
    mode = os.environ.get("FSS_STATIC_NS")
    if os.getpid() != 1 or mode not in ("dual", "degraded"):
        for mode in ("dual", "degraded"):
            sp.run(["unshare", "-Urnpf", "--mount-proc", sys.executable, "-uBS", *sys.argv],
                   env=dict(os.environ, FSS_STATIC_NS=mode), check=True, timeout=150)
        return
    os.umask(0o077)
    node, bins, peer = [Path(p).resolve(strict=True) for p in sys.argv[1:]]
    run("mount", "-t", "sysfs", "sysfs", "/sys")
    D["lab"]("clientif", "wanif")
    run("ip", "link", "add", "br32", "type", "bridge")
    run("ip", "link", "set", "br32", "up")
    run("ip", "addr", "del", D["GW"]+"/24", "dev", "clientif")
    run("ip", "-6", "addr", "del", D["LAN6"]+"1/64", "dev", "clientif")
    run("ip", "link", "set", "clientif", "master", "br32")
    run("ip", "addr", "add", D["GW"]+"/24", "dev", "br32")
    run("ip", "-6", "addr", "add", D["LAN6"]+"1/64", "dev", "br32", "nodad")
    run("ip", "-6", "route", "add", "default", "via", D["PEER"])
    with tempfile.TemporaryDirectory(dir="/tmp") as wd:
        tmp = Path(wd)
        with DNS["authorities"](tmp), C["services"](tmp, bins, peer, dns=True, joint=True) as auth:
            H["stage"](tmp, node, bins, auth, v6=True, legacy=legacy)
            suite(tmp, mode == "dual")


if __name__ == "__main__":
    main()
