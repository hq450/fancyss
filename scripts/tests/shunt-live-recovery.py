#!/usr/bin/env python3
"""Repeated process loss in the actual bridge host. Same arguments as shunt-live-static.py."""
import ipaddress
import json
from pathlib import Path
import runpy
import shutil
import subprocess as sp
import time

S = runpy.run_path(str(Path(__file__).with_name("shunt-live-static.py")))
H, C, D, V4, V6, run = (S[k] for k in ("H", "C", "D", "V4", "V6", "run"))


def instrument(tmp):
    """Only the fixture's private copy may stop its own ash worker."""
    cut = r'''
fixture_cut() {
    local me rest
    [ -s "@ROOT@/cut" ] && [ "$(cat "@ROOT@/cut")" = "$1" ] || return 0
    read -r me rest </proc/self/stat || exit 96
    [ "$me" -gt 1 ] && tr '\000' '\n' <"/proc/$me/cmdline" | grep -Fq "@ROOT@/" || exit 96
    mv "@ROOT@/cut" "@ROOT@/hit" || exit 96
    kill -KILL "$me"
    exit 97
}
'''.replace("@ROOT@", str(tmp))
    p = tmp/"ss/ss_shunt_live.sh"
    p.write_text(p.read_text() + cut + r'''
txn_boundary() { fixture_cut "$1"; }
ipset() {
    @IPSET@ "$@" || return 1
    case "$2" in FL_*_static[46]|FL_*_dyn[46]|FL_*_regular[46]) fixture_cut "$1-${2##*_}" ;; esac
}
'''.replace('@IPSET@', shutil.which('ipset')))
    p = tmp/"scripts/ss_shunt_host.sh"
    text = p.read_text().replace('txn_recover || { dbus set ss_basic_status=0;',
                                 f'[ ! -f "{tmp}/hit" ] || exit 98\n\t\t\ttxn_recover || {{ dbus set ss_basic_status=0;')
    p.write_text(text + cut + '\ntxn_boundary() { fixture_cut "$1"; }\n')


def exercise(tmp, dual):
    S["prepare"](tmp, dual)
    (tmp/"bin/ipset").unlink()
    (tmp/"scripts/base.sh").touch()
    instrument(tmp)
    call = H["bridge_caller"](tmp)
    first = call("loadProfiles")
    assert call("confirmMigration", bridge="br32", baseRev=first["savedRev"], planId=first["planId"])["ok"]

    def args(nets, domain="pin.test"):
        view = call("loadProfiles")
        doc = view["profiles"]
        doc["default_gate"].update(ingress_mode="on_demand", ports="all")
        rule = C["B"]["rule"]
        rules = [rule("pin", 3, domains=["domain:"+domain])]
        if nets:
            rules.append(rule("nets", 3, addresses=nets))
        doc["remaining_xray"].update(default_target={"kind": "direct"}, rules=rules)
        req = dict(baseRev=view["savedRev"], profiles=doc)
        plan = call("planChanges", **req)
        assert plan["ok"]
        return dict(req, planId=plan["planId"], candidateDigest=plan["candidateDigest"])

    assert call("applyChanges", **args([V4, V6]))["ok"]
    ledger = tmp/"configs/fancyss/shunt-ledger"
    live = tmp/"host"/(tmp/"host/active").read_text().strip()
    meta = json.loads((live/"dual/dual.json").read_bytes())
    assert (meta["v6"] is not None) == dual
    sets = [meta["v4"]["sets"]["shunt_od_static"]]
    if dual:
        sets.append(meta["v6"]["sets"]["shunt_od_static6"])

    def members():
        return [sorted(str(ipaddress.ip_network(line.split()[2])) for line in
                       run("ipset", "save", name).decode().splitlines() if line.startswith("add ")) for name in sets]

    def rules():
        return [run(xt, "-t", table, "-S") for xt in ("iptables", "ip6tables")
                for table in ("filter", "mangle", "nat")]

    def interrupt(point, fn):
        (tmp/"cut").write_text(point)
        try:
            fn()
        except sp.CalledProcessError:
            pass
        else:
            raise AssertionError("worker survived " + point)
        assert (tmp/"hit").read_text() == point and (ledger/"txn.json").exists()
        (tmp/"hit").unlink()
        print("interrupted", point, members())

    def control(op):
        sp.run(["busybox", "sh", tmp/"ss/ssconfig.sh", op], check=True, timeout=40)

    prev = members()
    tables = rules()
    core = (live/"core.worker").read_bytes()
    expected = ["proxy3", *(["proxy3"]*2 if dual else ["direct"]*2)]
    # A collision must not grant the transaction ownership of another set.
    foreign = "FL_" + (live/"owner").read_text().strip() + "_static4"
    run("ipset", "create", foreign, "hash:net")
    run("ipset", "add", foreign, "203.0.113.64/28")
    assert call("applyChanges", **args([]))["status"] == "failed_rolled_back"
    assert b"203.0.113.64/28" in run("ipset", "save", foreign) and members() == prev
    run("ipset", "destroy", foreign)

    steps = [("swap-static4", None, "start"), ("static", "swap-static4", "apply"),
             ("published", "swap-static4", "start_nat"), ("create-static4", None, "start_nat"),
             ("published", "destroy-static4", "start"),
             ("static", "swap-static4", "bridge")]
    if dual:
        steps.append(("swap-static6", "swap-static6", "apply"))
    for i, (point, again, op) in enumerate(steps):
        request = args([])
        interrupt(point, lambda: call("applyChanges", **request))
        if again:
            interrupt(again, lambda: control("start"))
            if point == "static" and op == "apply":
                interrupt(again, lambda: control("start_nat"))
        if op == "bridge":
            res = call("applyChanges", **request)
            assert res["status"] == "conflict" and "草稿已保留" in res["message"]
        else:
            control(op)
        view = call("loadProfiles")
        print("recovered", op, members(), view.get("appliedRev"), view.get("savedRev"))
        assert view["savedRev"] == 3 and view["appliedRev"] == 2
        assert len(view["profiles"]["remaining_xray"]["rules"]) == 1
        assert view["appliedProfiles"]["remaining_xray"]["rules"][1]["custom_ips"] == [V4, V6]
        assert not (tmp/"host/change").exists() and not (ledger/"txn.json").exists()
        assert b"FL_" not in run("ipset", "list", "-n")
        assert members() == prev and rules() == tables
        assert (live/"core.worker").read_bytes() == core
        assert [C["tcp"](src, 34100+10*i+j, 22) for j, src in enumerate([C["TV"], *D["V6"]])] == expected
        assert S["DNS"]["client"]("pin.test", 1, "udp", 35100+i) == sorted(S["DNS"]["TARGETS"][1])
    # Repeated receipts cannot trigger an unsolicited publish. A forced
    # restart is different: expect fresh processes, still on revision 2.
    interrupt("published", lambda: call("applyChanges", **args([])))
    interrupt("swap-static4", lambda: control("start_nat"))
    control("restart")
    view = call("loadProfiles")
    assert view["appliedRev"] == 2 and view["savedRev"] == 3
    live = tmp/"host"/(tmp/"host/active").read_text().strip()
    assert (live/"core.worker").read_bytes() != core
    assert [C["tcp"](src, 35300+j, 22) for j, src in enumerate([C["TV"], *D["V6"]])] == expected
    assert b"FL_" not in run("ipset", "list", "-n")
    # An expired lease must not be resurrected by a second rollback attempt.
    meta = json.loads((live/"dual/dual.json").read_bytes())
    sets = [meta["v4"]["sets"]["shunt_od_static"]]
    if dual:
        sets.append(meta["v6"]["sets"]["shunt_od_static6"])
    assert members() == prev
    dyn = meta["v4"]["sets"]["shunt_od_dyn"]
    next_request = args([], "revised.test")
    run("ipset", "add", dyn, "192.0.2.40", "timeout", "120")
    run("ipset", "add", dyn, "192.0.2.41", "timeout", "5")
    interrupt("swap-dyn4", lambda: call("applyChanges", **next_request))
    image = (tmp/"host/change/dyn4.old").read_text()
    assert "192.0.2.41 " in image
    time.sleep(5)
    interrupt("swap-dyn4", lambda: control("apply"))
    control("start_nat")
    view = call("loadProfiles")
    assert view["appliedRev"] == 2 and view["savedRev"] == 4
    leases = {r.split()[2]: int(r.split()[4]) for r in run("ipset", "save", dyn).decode().splitlines()
              if r.startswith("add ")}
    assert 0 < leases["192.0.2.40"] < 120 and "192.0.2.41" not in leases
    assert S["DNS"]["client"]("pin.test", 1, "tcp", 35325) == sorted(S["DNS"]["TARGETS"][1])
    # Only cleanup remains after commit. Keep the verified new generation.
    interrupt("destroy-static4", lambda: call("applyChanges", **args([], "revised.test")))
    control("start")
    view = call("loadProfiles")
    assert view["appliedRev"] == view["savedRev"] == 4
    assert C["tcp"](C["TV"], 35400, 22) == "direct"
    assert not (tmp/"host/change").exists() and not (ledger/"txn.json").exists()
    assert b"FL_" not in run("ipset", "list", "-n")
    control("stop")
    assert b"FSH" not in run("ipset", "list", "-n")
    print("passed", dual, len(steps)+3)


if __name__ == "__main__":
    S["main"](exercise)
