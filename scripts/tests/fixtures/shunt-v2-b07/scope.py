#!/usr/bin/env python3
"""Cross-scope B07 preview checks. All profiles and evidence are synthetic.

python3 -BS scope.py /absolute/path/to/node-tool
"""
import argparse
from copy import deepcopy
import json
from pathlib import Path
import runpy
import sys
import tempfile
from types import SimpleNamespace


sys.dont_write_bytecode = True
KIT = Path(__file__).resolve().parents[1]
B05 = SimpleNamespace(**runpy.run_path(str(KIT / "shunt-v2-b05/behavior.py")))
MATRIX = SimpleNamespace(**runpy.run_path(str(KIT / "shunt-v2-b06/matrix.py")))
DATA = SimpleNamespace(**runpy.run_path(str(KIT / "shunt-v2-b06/resources.py")))
equal = B05.equal
DEFAULT = "remaining_xray"


def _call(binary, work, current, candidate, *, queries=(), error=None, confirmation=None):
    command = "shunt-confirm" if confirmation is not None else "shunt-preview"
    doc = dict(baseRev=candidate["profiles"]["rev"], running=current, candidate=candidate, queries=queries)
    if confirmation is not None:
        doc["confirmation"] = confirmation
    result = B05._invoke(binary, command, B05.canonical(doc), work, int(bool(error)))
    equal("verdict", result["ok"], not error)
    if error:
        equal(error, error in [e["code"] for e in result["errors"]], True)
        equal("invalid credentials", [result.get(k) for k in ("planId", "confirmation")], [None, None])
    elif not result["confirmation"] or result["planId"] != result["confirmation"]["planId"]:
        raise ValueError("valid preview did not return a bound confirmation")
    return result


def _changed(plan, tier, affected, rules=0):
    equal("tier", plan["tier"], tier)
    equal("affected devices", sorted(d["id"] for d in plan["affectedDevices"]), sorted(affected))
    equal("changed rule count", plan["changedRuleCount"], rules)
    equal("reload estimate only", plan["hotReloadVerified"], False)


def _domain_cards(pool):
    cards = [DATA.device(i, 7, DATA.rule(i, 2)) for i in (1, 2, 3)]
    cards += [DATA.device(4, 2), DATA.device(5, 7)]
    if pool:
        # dev5 consumes the shared set despite having no rule of its own.
        for i in (0, 1, 4):
            cards[i]["gate"]["ingress_mode"] = "on_demand"
    return DATA.request(devices=cards, shared=False, nodes=[DATA.node(1), DATA.node(2)])


def _query(ip, mac="02:00:00:00:00:19", **kw):
    return dict(dict(family="ipv4", ip=ip, mac=mac, targetType="ip", network="tcp", port=443,
                     destIp="198.51.100.18", sets=[], dat=[], sniffed=True), **kw)


def global_scope(run):
    # Acknowledging a global fallback while LAN 3 is bypassed cannot also
    # acknowledge that LAN after its protecting prefix has been moved.
    prior = deepcopy(MATRIX.request()["profiles"]["devices"][1])
    doc = DATA.request(devices=[prior])
    doc["profiles"]["default_gate"].update(ingress_mode="all", ports="all")
    doc["profiles"]["remaining_xray"].update(rules=[], default_target={"kind": "main"})
    probe = _query("192.168.3.22")
    risk, = run("global-initial", doc, doc, error="global_risk")["risks"]
    equal("global owner", risk["deviceId"], DEFAULT)
    doc["profiles"]["remaining_xray"].update(global_ack=True, global_ack_digest=risk["digest"])
    valid = run("global-acknowledged", doc, doc)
    equal("same scope", valid["risks"][0]["acknowledged"], True)
    moved = deepcopy(doc)
    moved["profiles"]["devices"][0]["ip"] = "192.168.5.0/24"
    change = run("global-expanded", doc, moved, queries=[probe], error="global_risk")
    other, = change["risks"]
    equal("old acknowledgement invalid", [other["acknowledged"], other["digest"] == risk["digest"]], [False, False])
    pair, = change["traces"]
    equal("changed exposed source", [(pair[k]["deviceId"], pair[k]["outboundTag"])
                                     for k in ("running", "candidate")], [("lan", "direct"), (DEFAULT, "proxy1")])
    moved["profiles"]["remaining_xray"]["global_ack_digest"] = other["digest"]
    refreshed = run("global-renewed", doc, moved)
    equal("new scope", refreshed["risks"][0]["acknowledged"], True)
    run("global-old-confirmation", doc, moved, confirmation=valid["confirmation"], error="stale_confirmation")

    # Same issue for a dedicated Xray tree reached after a previous device.
    dedicated = DATA.device(2, 7)
    dedicated["gate"]["ingress_mode"] = "all"
    dedicated["ip"] = "192.168.3.22"
    doc = DATA.request(devices=[prior, dedicated], shared=False)
    risk, = run("dedicated-initial", doc, doc, error="global_risk")["risks"]
    equal("dedicated owner", risk["deviceId"], "dev2")
    dedicated.update(global_ack=True, global_ack_digest=risk["digest"])
    run("dedicated-acknowledged", doc, doc)
    moved = deepcopy(doc)
    moved["profiles"]["devices"][0]["ip"] = "192.168.4.0/24"
    other, = run("dedicated-expanded", doc, moved, error="global_risk")["risks"]
    equal("dedicated scope recheck", [other["acknowledged"], other["digest"] == risk["digest"]], [False, False])


def listener_scope(run):
    for mode, tier in ((2, 4), (7, 2)):
        prior = DATA.request(main=mode)
        prior["profiles"]["default_gate"].update(udp=False, quic_block=True)
        current = deepcopy(prior)
        current["profiles"]["default_gate"]["udp"] = True
        for old, new, name in ((prior, current, "enable"), (current, prior, "disable")):
            result = run("mode{}-udp-{}".format(mode, name), old, new)
            _changed(result, tier, [DEFAULT])
            for side, doc in (("runningPlan", old), ("candidatePlan", new)):
                listener, = result[side]["listeners"]
                equal("UDP listener", listener["udp"], mode == 7 or doc["profiles"]["default_gate"]["udp"])
            # The current core's socket changed. Xray already listens on
            # both transports; in that case only the firewall has to change.
            equal("transport change", (result["actions"]["listeners"], result["needsRestart"],
                                       "代理核心" in result["changedServices"]), (mode == 2,) * 3)
            equal("firewall change", result["actions"]["firewall"], True)


def preset_scope(run):
    current = MATRIX.request()
    receipt = run("preset-initial", current, current)["confirmation"]
    candidate = deepcopy(current)
    candidate["presets"][0]["site"] = ["test-new"]
    tv = dict(MATRIX.TV, sets=[], dat=["geosite:media"], sniffed=True, destIp="198.51.100.18")
    result = run("active-preset-only", current, candidate, queries=[tv])
    _changed(result, 3, ["tv"], 1)
    equal("affected logical rule", result["affectedDevices"][0]["ruleIds"], ["tv_media"])
    trace, = result["traces"]
    equal("changed match", (trace["running"]["outboundTag"], trace["candidate"]["outboundTag"]),
          ("proxy2", "direct"))
    run("active-preset-stale", current, candidate, confirmation=receipt, error="stale_confirmation")

    # A legacy follower can keep the shared tree active with no default
    # listener owner. Attribute the rule to its origin once, not to each user.
    shared = deepcopy(current)
    profiles = shared["profiles"]
    client = profiles["devices"][0]
    profiles["remaining_xray"].update(rules=[client["rules"][0]], default_target={"kind": "main"})
    profiles["devices"] = [dict(client, mode=2, outbound_policy="follow_shunt", rules=[], port_slot=None)]
    changed = deepcopy(shared)
    changed["presets"][0]["site"] = ["test-new"]
    result = run("shared-preset-default-direct", shared, changed,
                 queries=[tv, _query("192.168.8.19")])
    _changed(result, 3, ["tv", DEFAULT], 1)
    equal("shared origin", {d["id"]: d["ruleIds"] for d in result["affectedDevices"]},
          {DEFAULT: ["tv_media"], "tv": []})
    follower, other = result["traces"]
    equal("follower exit", [follower[k]["outboundTag"] for k in ("running", "candidate")], ["proxy2", "proxy1"])
    equal("default still bypasses tree",
          [(other[k]["deviceId"], other[k]["kernelAction"]) for k in ("running", "candidate")],
          [(DEFAULT, "direct"), (DEFAULT, "direct")])

    inactive = deepcopy(current)
    inactive["presets"].append(dict(id="unused", site=["new"], ip=[]))
    _changed(run("unused-preset", current, inactive), 0, [])
    run("unused-preset-stale", current, inactive, confirmation=receipt, error="stale_confirmation")
    mode = deepcopy(current)
    mode["mainMode"] = 2
    result = run("main-mode-only", current, mode)
    equal("main mode", (result["tier"], result["actions"]["main"]), (4, True))
    run("main-mode-stale", current, mode, confirmation=receipt, error="stale_confirmation")


def projection_scope(run):
    for pool, expected in ((False, ["dev1"]), (True, ["dev1", "dev2", "dev5"])):
        prior = _domain_cards(pool)
        updated = deepcopy(prior)
        updated["profiles"]["devices"][0]["rules"][0]["custom_domains"] = ["full:new.example"]
        result = run("domain-pool" if pool else "independent-domains", prior, updated)
        _changed(result, 3, expected, 1)
        equal("rule origin", {d["id"]: d["ruleIds"] for d in result["affectedDevices"] if d["ruleIds"]},
              {"dev1": ["r1"]})

    prior = _domain_cards(True)
    prior["profiles"]["devices"][0]["rules"][0].update(custom_domains=[], custom_ips=["198.51.100.0/24"])
    updated = deepcopy(prior)
    updated["profiles"]["devices"][0]["rules"][0]["custom_ips"] = ["203.0.113.0/24"]
    result = run("static-pool", prior, updated)
    _changed(result, 2, ["dev1", "dev2", "dev5"], 1)
    equal("static only", (result["actions"]["staticSets"], result["actions"]["dns"]), (True, False))

    prior = _domain_cards(True)
    prior["profiles"]["devices"][1]["rules"][0]["custom_domains"] = ["full:r1.example"]
    updated = deepcopy(prior)
    updated["profiles"]["devices"][0]["rules"][0]["enabled"] = False
    result = run("duplicate-contribution-retained", prior, updated)
    _changed(result, 1, ["dev1"], 1)
    equal("surviving contributor", result["actions"]["dns"], False)


def chain_scope(run):
    for kind, helper in ((4, False), (9, True)):
        doc = _domain_cards(False)
        doc["nodes"] = [DATA.node(1), DATA.chain(), DATA.node(3, kind, server="relay.example"),
                        DATA.node(4, server="landing.example")]
        doc["profiles"]["devices"][2]["rules"][0]["target"] = {"kind": "main"}
        label = "helper" if helper else "native"
        receipt = run(label + "-initial", doc, doc)["confirmation"]
        changed = deepcopy(doc)
        changed["nodes"][2]["server"] = "new-relay.example"
        result = run(label + "-relay-only", doc, changed)
        _changed(result, 4 if helper else 2, ["dev1", "dev2"])
        equal("replaced relay", (result["actions"]["replaced"], result["actions"]["sidecars"]), (True, helper))
        run(label + "-relay-stale", doc, changed, confirmation=receipt, error="stale_confirmation")


def invalid_scope(run):
    valid = _domain_cards(False)
    plan = run("live-control", valid, valid)
    invalid = deepcopy(valid)
    invalid["profiles"]["devices"][0]["rules"][0]["target"]["identity"] = "absent"
    result = run("unresolved-running", invalid, valid, error="running_blocked", queries=[_query("192.0.2.1")])
    equal("no running artifacts", [result["runningPlan"]["routingCompiled"], result["tier"], result["traces"]],
          [False, None, []])
    run("unresolved-running-stale", invalid, valid, error="stale_confirmation", confirmation=plan["confirmation"])
    invalid = deepcopy(valid)
    del invalid["profiles"]["devices"][0]["gate"]
    run("invalid-running", invalid, valid, error="invalid_running")


def compare(binary):
    if not binary.is_absolute():
        raise ValueError("node-tool must be an absolute path")
    results = []
    with tempfile.TemporaryDirectory(prefix="fss-b07-scopes-", dir="/tmp") as work:
        def run(name, *args, **kwargs):
            try:
                outcome = _call(binary, Path(work), *args, **kwargs)
            except Exception as exc:
                raise ValueError("{}: {}".format(name, exc)) from exc
            results.append(dict(id=name, tier=outcome.get("tier"), rules=outcome.get("changedRuleCount"),
                                affected=[row["id"] for row in outcome.get("affectedDevices", [])],
                                errors=[e["code"] for e in outcome["errors"]]))
            return outcome

        for group in (global_scope, listener_scope, preset_scope, projection_scope, chain_scope, invalid_scope):
            group(run)
    equal("unique cases", len({r["id"] for r in results}), len(results))
    return dict(suite="B07-scope", total=len(results), results=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(args.binary), sort_keys=True, ensure_ascii=False, indent=2))
