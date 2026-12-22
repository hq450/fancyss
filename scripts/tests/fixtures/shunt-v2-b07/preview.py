#!/usr/bin/env python3
"""Independent B07 expectations, including stale and replayed confirmations."""
import argparse
from collections import Counter
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import runpy
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
M = runpy.run_path(str(HERE.parent / "shunt-v2-b06/matrix.py"))
sample, expect = M["request"], M["expect"]
TV = dict(M["TV"], destIp="198.51.100.23", sniffed=True, sets=[], dat=["geosite:media"])
DEFAULT = "remaining_xray"


def encode(obj):
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":"), sort_keys=True).encode()


def request(ctx=None):
    snap = ctx or sample()
    return dict(baseRev=snap["profiles"]["rev"], running=deepcopy(snap), candidate=deepcopy(snap))


def tv(s):
    return s["profiles"]["devices"][0]


def rule(name, kind="any", target="direct", **extra):
    return dict(dict(id=name, enabled=True, match_type=kind, target={"kind": target},
                     network="tcp,udp", port=""), **extra)


def freeze(challenge, response):
    assert response["confirmation"] and response["ok"]
    return dict(deepcopy(challenge), confirmation=deepcopy(response["confirmation"]))


class Suite:
    def __init__(self, exe, work):
        self.exe, self.work, self.calls = exe, work, 0
        self.changes, self.guards, self.risks = {}, {}, {}
        self.tier_requests = {}

    def invoke(self, doc, ok=True, op="shunt-preview", file=False):
        raw = encode(doc)
        args = [self.exe, op]
        src = self.work / "input file.json"
        if file:
            src.write_bytes(raw)
            before = src.stat()
            args.extend(["--file", str(src)])
        else:
            args.append("--stdin")
        p = subprocess.run(args, capture_output=True, cwd=self.work, input=b"" if file else raw,
                           env={"HOME": str(self.work), "LC_ALL": "C", "PATH": "/usr/bin:/bin"}, timeout=20)
        self.calls += 1
        if file:
            expect("input unchanged", (src.read_bytes(), src.stat().st_mtime_ns), (raw, before.st_mtime_ns))
            src.unlink()
        expect("no persisted preview", list(self.work.iterdir()), [])
        if p.returncode != int(not ok) or p.stderr:
            raise ValueError("{} rc={} {!r}".format(op, p.returncode, (p.stderr or p.stdout)[:500]))
        result = json.loads(p.stdout)
        expect("verdict", result["ok"], ok)
        if not ok and (result.get("planId") or result.get("confirmation") or result.get("confirmed")):
            raise ValueError("an invalid request obtained a confirmation")
        return result

    def tier(self, name, base, update, tier, devices=(), services=()):
        doc = request(base)
        update(doc["candidate"])
        self.tier_requests[name] = deepcopy(doc)
        result = self.invoke(doc)
        expect(name + "/tier", result["tier"], tier)
        expect(name + "/restart", result["needsRestart"], tier == 4)
        expect(name + "/mayInterrupt", result["mayInterruptConnections"], tier > 0)
        expect(name + "/not-verified", result["hotReloadVerified"], False)
        expect(name + "/repeat", self.invoke(doc, file=True), result)
        proof = freeze(doc, result)
        checked = self.invoke(proof, op="shunt-confirm")
        expect(name + "/verified", checked["confirmed"], True)
        expect(name + "/same-id", checked["planId"], result["planId"])
        affected = [d["id"] for d in result["affectedDevices"]]
        for device in devices:
            expect(name + "/" + device, device in affected, True)
        for service in services:
            expect(name + "/" + service, service in result["changedServices"], True)
        if not tier:
            expect("no service", result["changedServices"], [])
        self.changes[name] = dict(tier=tier, actions=result["actions"], affected=affected,
                                  services=result["changedServices"], count=result["changedRuleCount"],
                                  changed=result["hasAnyDiff"], digest=sha256(encode(result)).hexdigest())
        return result

    def guard(self, name, accepted, doc):
        r = self.invoke(doc, accepted, "shunt-confirm")
        if not accepted:
            expect(name + " stale", "stale_confirmation" in [e["code"] for e in r["errors"]], True)
        expect(name, r["confirmed"], accepted)
        self.guards[name] = r["status"]

    def risk(self, name, snap, reason, acknowledged=False):
        accepted = reason == "complete" or acknowledged
        result = self.invoke(request(snap), accepted)
        risk, = result["risks"]
        expect(name + " protection", risk["protected"], reason == "complete")
        expect(name + " reason", risk["reason"], reason)
        expect(name + " ack", risk["acknowledged"], acknowledged)
        expect(name + " availability", risk["cnAvailable"], reason != "chnlist_unavailable")
        expect(name + " challenge", bool(risk["digest"]), True)
        if not accepted:
            expect(name + " blocked", "global_risk" in [e["code"] for e in result["errors"]], True)
        self.risks[name] = dict(reason=reason, acknowledged=acknowledged, granted=accepted)
        return risk["digest"]


def tiers(s):
    base = sample()
    no = s.tier("same", base, lambda x: None, 0)
    expect("no update", [no["affectedDevices"], no["hasAnyDiff"]], [[], False])
    s.tier("name-and-icon", base, lambda x: tv(x).update(name="别名", icon="pc"), 0, ["tv"])
    s.tier("display-order", base, lambda x: tv(x)["outbound_order"].reverse(), 0, ["tv"])
    s.tier("dormant", base, lambda x: x["profiles"]["devices"][2]["rules"].clear(), 0, ["nas"])
    s.tier("paused", base, lambda x: tv(x)["rules"][1].update(port="445"), 0, ["tv"])
    s.tier("mode-zero-gate", base, lambda x: x["profiles"]["devices"][1]["gate"].update(ports="443"), 0)
    s.tier("latent-node", base, lambda x: x["nodes"][4].update(configDigest="next"), 0)
    s.tier("rule-port", base, lambda x: tv(x)["rules"][0].update(port="443"), 1, ["tv"], ["代理核心"])
    s.tier("blacklist-priority", base, lambda x: x["profiles"].update(blacklist_policy="legacy_before_user_rules"), 1)
    dual = deepcopy(base)
    tv(dual)["rules"].append(rule("a", "protocol", protocol=["tls"]))
    s.tier("active-rule-order", dual, lambda x: tv(x)["rules"].reverse(), 1, ["tv"])
    tv(dual)["rules"][-1]["target"] = dict(kind="node", node_id="2", identity="media-b")
    s.tier("already-loaded", dual, lambda x: tv(x)["rules"][-1].update(target=dict(kind="main")), 1, ["tv"])
    def fresh(x):
        tv(x)["rules"][0].update(target=dict(kind="node", node_id="7", identity="moved"))
    s.tier("new-native", dual, fresh, 2, ["tv"])
    def reorder(x):
        d = x["profiles"]["devices"]
        d[0], d[1] = d[1], d[0]
    moved = s.tier("mixed-priority", base, reorder, 2, ["lan", "tv"], ["防火墙与地址集合"])
    expect("no listener reorder", moved["actions"]["listeners"], False)
    expect("no rule reorder", moved["actions"]["routing"], False)
    expect("stable slots", moved["candidatePlan"]["slots"], moved["runningPlan"]["slots"])
    s.tier("gate", base, lambda x: tv(x)["gate"].update(ports="all"), 2)
    s.tier("udp-coupled", base, lambda x: tv(x)["gate"].update(legacy_udp_port_coupling=True), 2)
    s.tier("udp-off", base, lambda x: tv(x)["gate"].update(udp=False), 2)
    od = sample({"profile": "ondemand"})
    static = s.tier("static-cidr", od, lambda x: tv(x)["rules"][1].update(custom_ips=["203.0.113.0/24"]), 2)
    expect("stable CIDR slots", static["actions"]["setLayout"], False)
    for capability in (None, "policyRoutingV6", "redirectV6"):
        dual = deepcopy(od)
        tv(dual).update(match_mode="mac", mac="02:00:00:00:00:65", mac_hint="02:00:00:00:00:65",
                        ip="", ipv6_mode="mac")
        if capability:
            dual["capabilities"][capability] = False
        change = s.tier("cidr6-" + (capability or "dual"), dual,
                        lambda x: tv(x)["rules"][1]["custom_ips"].append("2001:db8:15:2::/124"),
                        1 if capability else 2)
        expect("IPv6 membership", change["actions"]["staticSets"], not capability)
    ordinary = deepcopy(od)
    tv(ordinary)["gate"].update(ingress_mode="chnroute")
    for name, initial, mode in (("first-demand", ordinary, "on_demand"), ("last-demand", od, "chnroute")):
        change = s.tier(name, initial, lambda x: tv(x)["gate"].update(ingress_mode=mode), 4)
        expect(name + "/layout", change["actions"]["setLayout"], True)
        expect(name + "/stable-listeners", change["actions"]["listeners"], False)
    s.tier("nonprojectable", od, lambda x: tv(x)["rules"][1].update(custom_domains=["keyword:abc"]), 1)
    s.tier("ordinary-domain", base, lambda x: x["presets"][0].update(site=["changed"]), 3)
    s.tier("dat-revision", base, lambda x: x.update(rulesetRev="next"), 3)
    s.tier("resolver", base, lambda x: x["capabilities"].update(dnsPlan="smartdns"), 3)
    s.tier("ondemand-domain", od, lambda x: tv(x)["rules"][1].update(custom_domains=["domain:new.test"]), 3)
    tv(od)["rules"][1].update(custom_domains=["domain:live.test"])
    removed = s.tier("last-dynamic", od, lambda x: tv(x)["rules"][1].update(custom_domains=[]), 3, ["ond"])
    expect("empty dynamic", removed["candidatePlan"]["routing"]["dns"]["dynamic"], [])
    # B20. No change to either union, but the last regular owner is gone.
    both = deepcopy(od)
    both["profiles"]["default_acl_mode"] = "follow"
    regular = deepcopy(tv(both)["rules"][1])
    regular.update(id="also_regular",custom_ips=[])
    both["profiles"]["remaining_xray"]["rules"] = [regular]
    joint = s.tier("last-regular-owner", both, lambda x: x["profiles"]["remaining_xray"]["rules"].clear(), 3)
    for group in ("ordinary", "dynamic"):
        expected = lambda side: [t["token"] for t in joint[side]["routing"]["dns"][group]]
        expect("stable union " + group, expected("runningPlan"), expected("candidatePlan"))
    s.tier("main-mode", base, lambda x: x.update(mainMode=2), 4, ["nas"])
    s.tier("main-id", base, lambda x: x.update(mainId="2"), 2)
    s.tier("same-id-config", base, lambda x: x["nodes"][1].update(configDigest="cfg2"), 2, ["tv"])
    s.tier("same-id-rev", base, lambda x: x["nodes"][1].update(_rev=2), 2)
    s.tier("same-id-endpoint", base, lambda x: x["nodes"][1].update(server="new.example.org"), 2)
    s.tier("disable-dedicated", base, lambda x: tv(x).update(enabled=False), 4)
    s.tier("change-slot", base, lambda x: tv(x).update(port_slot=3348), 4)
    s.tier("trial-slot-busy", base, lambda x: x.update(occupiedPorts=[3341]), 4)
    follow = sample({"profile": "shared"})
    follow["profiles"]["default_acl_mode"] = "follow"
    s.tier("first-3335", follow, lambda x: tv(x).update(outbound_policy="pin_main"), 4)
    tv(follow)["outbound_policy"] = "pin_main"
    s.tier("last-3335", follow, lambda x: tv(x).update(outbound_policy="follow_shunt"), 4)
    def several(x):
        x["nodes"][1]["type"] = 9
        x["presets"][0]["site"] = ["new"]
        tv(x)["gate"]["quic_block"] = False
    s.tier("multiple-highest", base, several, 3, ["tv"], ["ChinaDNS-NG", "防火墙与地址集合", "代理核心", "旁路进程"])


def confirmations(s):
    doc = request()
    doc["editGeneration"] = 5
    doc["savedRev"] = doc["baseRev"]
    doc["appliedRev"] = doc["baseRev"]
    control = s.invoke(doc)
    proof = freeze(doc, control)
    s.guard("unchanged", True, proof)
    for side in ("running", "candidate"):
        for label, change in [
            ("configDigest", lambda x: x["nodes"][1].update(configDigest="new")),
            ("same-id-server", lambda x: x["nodes"][1].update(server="new.example")),
            ("inactive-node", lambda x: x["nodes"][3].update(rev=99)),
            ("identity", lambda x: x["nodes"][1].update(identity="new-user")),
            ("rulesetRev", lambda x: x.update(rulesetRev="new")),
            ("catalogRev", lambda x: x.update(catalogRev="changed")),
            ("same-preset-id", lambda x: x["presets"][0].update(site=["new-site"])),
            ("mainMode", lambda x: x.update(mainMode=2)),
            ("mainId", lambda x: x.update(mainId="2")),
            ("limits", lambda x: x.update(limits={"maxRules": 80})),
            ("slot-ownership", lambda x: x.update(occupiedPorts=[3341])),
            ("ipv6", lambda x: x.update(proxyIpv6=False)),
            ("rule-order", lambda x: tv(x)["rules"].reverse()),
            ("rule-target", lambda x: tv(x)["rules"][0].update(target={"kind": "main"})),
            ("device-order", lambda x: x["profiles"]["devices"].reverse()),
        ]:
            changed = deepcopy(proof)
            change(changed[side])
            s.guard(side + "/" + label, False, changed)

    for field in proof["confirmation"]:
        tampered = deepcopy(proof)
        del tampered["confirmation"][field]
        s.guard("omit-" + field, False, tampered)
    for label, patch in [
        ("without-confirmation", {"confirmation": None}), ("changed-revision", {"baseRev": 8}),
        ("pending-stale", {"savedRev": 9}), ("wrong-running", {"appliedRev": 4}), ("new-edit", {"editGeneration": 6}),
    ]:
        s.guard(label, False, dict(proof, **patch))

    for i in range(3):
        live = deepcopy(proof)
        for side in ("running", "candidate"):
            x = live[side]
            x.update(stats={"txBytes": 200 + i}, trafficStats={"proxy2": 20 * i}, skin="ROG",
                     pagePreferences={"collapsed": [i]})
            for n in x["nodes"]:
                n.update(latency=str(i), traffic={"up": i}, rxBytes=i, uptime=i, statsRev=i, speed=1000*i, uplink=i, downlink=i, lastUpdated=i)
        s.guard("statistics-" + str(i), True, live)
        expect("polling preview stable", s.invoke({k: v for k, v in live.items() if k != "confirmation"})["confirmation"],
               control["confirmation"])

    pending = request()
    pending["running"]["profiles"].update(rev=4)
    pending.update(appliedRev=4, savedRev=7)
    prev = s.invoke(pending)
    expect("pending pair", prev["confirmation"]["appliedRev"], 4)
    s.guard("pending-pair", True, freeze(pending, prev))
    invalid = request()
    invalid["running"]["profiles"]["devices"][0]["rules"][0]["target"]["identity"] = "gone"
    no = s.invoke(invalid, False)
    expect("bad running snapshot", no["tier"], None)
    expect("bad running snapshot code", "running_blocked" in [e["code"] for e in no["errors"]], True)
    bad = deepcopy(doc)
    del bad["running"]
    s.invoke(bad, False)
    bad["legacyRunning"] = True
    expect("no baseline", s.invoke(bad, False)["tier"], None)


def global_cases(s):
    base = sample()
    tv(base)["gate"]["ingress_mode"] = "all"
    tv(base)["default_target"] = {"kind": "main"}
    cn = rule("cn", "preset", preset_id="chnlist")
    tv(base)["rules"] = []
    key = s.risk("none", base, "no_full_chnlist")
    for name, rules, reason in [
        ("exact", [cn], "complete"),
        ("direct-any", [rule("any")], "no_full_chnlist"),
        ("direct-bt", [rule("bt", "protocol", protocol=["bittorrent"])], "no_full_chnlist"),
        ("udp53", [dict(cn, network="udp", port="53")], "no_full_chnlist"),
        ("tcp443", [dict(cn, network="tcp", port="443")], "no_full_chnlist"),
        ("disabled", [dict(cn, enabled=False)], "no_full_chnlist"),
        ("earlier-proxy", [rule("a", target="main"), cn], "possible_shadow"),
        ("earlier-reject-part", [rule("a", target="block", port="53"), cn], "possible_shadow"),
        ("earlier-paused", [rule("a", target="main", enabled=False), cn], "complete"),
        ("direct-then-cn", [rule("a", port="22"), cn], "complete"),
        ("cn-before-proxy", [cn, rule("a", target="main")], "complete"),
    ]:
        doc = deepcopy(base)
        tv(doc)["rules"] = rules
        s.risk(name, doc, reason)
    doc = deepcopy(base)
    doc["presets"] = []
    s.risk("missing", doc, "chnlist_unavailable")
    doc = deepcopy(base)
    doc["presets"][-1]["ip"] = ["cn"]
    s.risk("no-private", doc, "chnlist_unavailable")
    doc = deepcopy(base)
    doc["presets"].append(deepcopy(doc["presets"][-1]))
    s.risk("ambiguous", doc, "chnlist_unavailable")
    saved = deepcopy(base)
    tv(saved).update(global_ack=True, global_ack_digest=key)
    s.risk("ack", saved, "no_full_chnlist", True)
    for label, update in [
        ("gate", lambda x: tv(x)["gate"].update(ports="web")),
        ("device-order", lambda x: x["profiles"]["devices"].reverse()),
        ("node", lambda x: x["nodes"][0].update(configDigest="next")),
        ("catalog", lambda x: x.update(catalogRev="next")),
        ("ruleset", lambda x: x.update(rulesetRev="next")),
        ("target-kind", lambda x: tv(x).update(default_target={"kind":"node", "node_id":"1","identity":"main-a"})),
        ("added-rule", lambda x: tv(x)["rules"].append(rule("new", port="443"))),
    ]:
        doc = deepcopy(saved)
        update(doc)
        s.risk("ack-invalid-" + label, doc, "no_full_chnlist")
    tv(saved).update(name="display-only", outbound_order=["main","block","direct"])
    saved["nodes"][0]["latency"] = "1"
    s.risk("ack-display-and-stats", saved, "no_full_chnlist", True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="fss-b07-preview-") as tmp:
        suite = Suite(args.binary.resolve(strict=True), Path(tmp))
        tiers(suite)
        frontend = json.loads(subprocess.check_output(["node", HERE / "tiers.mjs"], input=encode(suite.tier_requests)))
        expect("same frontend cases", sorted(frontend), sorted(suite.changes))
        for name, projection in frontend.items():
            change = suite.changes[name]
            expect(name + "/UI verdict", projection["ok"], True)
            expect(name + "/UI tier", projection["tier"], change["tier"])
            expect(name + "/UI services", sorted(projection["services"]), sorted(change["services"]))
            expect(name + "/UI restart", projection["needsRestart"], change["tier"] == 4)
            expect(name + "/UI interruption", projection["mayInterrupt"], change["tier"] != 0)
        confirmations(suite)
        global_cases(suite)
    print(json.dumps(dict(suite="B07-preview", calls=suite.calls, frontendCompared=len(frontend), changes=suite.changes,
          tiers=Counter(e["tier"] for e in suite.changes.values()), guards=suite.guards,
          risks=suite.risks), ensure_ascii=False, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
