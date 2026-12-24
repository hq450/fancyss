#!/usr/bin/env python3
"""Offline resource boundaries for shunt-plan. No executable from a node is run.

python3 -BS resources.py /absolute/path/to/node-tool
"""
import argparse
from copy import deepcopy
import json
from pathlib import Path
import subprocess
import tempfile


CATALOG = Path(__file__).resolve().parents[1] / "shunt-v2/catalog"
BASE = json.loads((CATALOG / "profiles.json").read_bytes())["mixed"]
CAPS = json.loads((CATALOG / "capabilities.json").read_bytes())
HELPERS = {1: "ssr", 7: "tuic", 9: "anytls"}
SHARED = "remaining_xray"


def equal(key, got, want):
    if json.dumps(got, sort_keys=True) != json.dumps(want, sort_keys=True):
        raise ValueError("{}: got {}, expected {}".format(key, repr(got)[:500], repr(want)[:500]))


def node(num, kind=4, **meta):
    return dict(dict(id=str(num), type=kind, identity="identity-{}".format(num)), **meta)


def target(num):
    if not num:
        return {"kind": "main"}
    return dict(kind="node", node_id=str(num), identity="identity-{}".format(num))


def rule(num, dest=0, *, pair=False, enabled=True):
    return dict(id="r" + str(num), enabled=enabled, match_type="custom",
                custom_domains=["full:r{}.example".format(num)],
                custom_ips=["192.0.2.{}/32".format(num)] if pair else [],
                network="tcp,udp", port="443", target=target(dest))


def device(num, mode, *rules, enabled=True, default=0):
    return dict(id="dev" + str(num), mode=mode, enabled=enabled,
                members=[dict(id="m_" + str(num), label="dev" + str(num), enabled=True,
                              match_mode="ip", ipv6_mode="skip", ip="192.0.2." + str(num), mac="", mac_hint="")],
                gate=deepcopy(BASE["default_gate"]), port_slot=None,
                outbound_policy="pin_main", rules=list(rules), default_target=target(default),
                outbound_order=[], global_ack=False, global_ack_digest="")


def request(*, devices=(), rules=(), nodes=None, arch="hnd_v8", shared=True, main=7,
            caps=None, limits=None):
    p = deepcopy(BASE)
    p.update(devices=list(devices), default_acl_mode="follow" if shared else 0)
    p["remaining_xray"].update(rules=list(rules), default_target=target(0), outbound_order=[])
    return dict(profiles=p, nodes=nodes or [node(1)], mainId="1", mainMode=main, proxyIpv6=True,
                presets=[], rulesetRev="synthetic-b06-quota", capabilities=dict(caps or CAPS["dual"], arch=arch),
                limits=limits or {})


def with_targets(types, **context):
    return request(nodes=[node(1)] + [node(i, t) for i, t in enumerate(types, 2)],
                   rules=[rule(i, i) for i in range(2, len(types) + 2)], **context)


def quota(field, used, limit):
    return ("quota_exceeded", field, "", used, limit)


def error(code, num, field=""):
    return (code, field, str(num), None, None)


def _complete(plan, doc):
    """Check all retained records, not just the reported 'used' counters."""
    r = plan["resources"]
    for key in ("devices", "listeners", "sidecars"):
        equal(key, r[key], len(plan[key]))
    equal("devices in input order", [d["deviceId"] for d in plan["devices"]],
          [d["id"] for d in doc["profiles"]["devices"]])
    equal("target records", r["targets"], len(plan["outbounds"]))
    tags = [o["tag"] for o in plan["outbounds"]]
    equal("outbound uniqueness", len(set(tags)), len(tags))
    equal("every target has a source", all(o["owners"] for o in plan["outbounds"]), True)
    equal("processes", r["sidecarProcesses"], len({s["processKey"] for s in plan["sidecars"]}))
    for protocol in HELPERS.values():
        equal(protocol, r[protocol], sum(s["protocol"] == protocol for s in plan["sidecars"]))
    trees = plan["routing"]["trees"]
    rows = [e for t in trees for e in t["entries"]]
    users = [e for e in rows if e["kind"] in ("domain", "ip", "any", "protocol")]
    equal("routing entries", r["routingEntries"], len(rows))
    equal("physical entries", r["physicalRules"], len(users))
    equal("logical entries", r["logicalRules"], len({(e["cardId"], e["ruleId"]) for e in users}))
    equal("physical tag uniqueness", len({e["ruleTag"] for e in rows}), len(rows))
    equal("complete route targets", all(e["outboundTag"] in tags + ["direct", "reject"] for e in rows), True)


def _run(binary, work, results, name, doc, *, errors=(), **counts):
    child = subprocess.run([binary, "shunt-plan", "--stdin"], input=json.dumps(doc).encode(),
                           cwd=work, env={"PATH": "/usr/bin:/bin", "HOME": work, "LC_ALL": "C"},
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
    if child.returncode not in (0, 1):
        raise ValueError("{}: node-tool rc={} {!r}".format(name, child.returncode, child.stderr[:250]))
    plan = json.loads(child.stdout)
    got = [(e["code"], e.get("field", ""), e.get("nodeId", ""), e.get("used"), e.get("limit"))
           for e in plan["errors"]]
    equal(name + " diagnostics", sorted(got), sorted(errors))
    equal(name + " verdict", [plan["ok"], child.returncode], [not errors, int(bool(errors))])
    r = plan["resources"]
    equal(name + " resource usage", {k: r[k] for k in counts}, counts)
    for code, field, _, _, limit in errors:
        if code == "quota_exceeded":
            equal(name + " effective ceiling", r["limits"][field], limit)
    _complete(plan, doc)
    results.append(dict(id=name, ok=plan["ok"], usage=counts,
                        errors=[dict(code=c, field=f, nodeId=n, used=u, limit=l) for c, f, n, u, l in got]))
    return plan


def boundaries(run):
    # Add a paused card to isolate the stored-device cap from active card caps.
    for extra in (0, 1):
        for name, kernel, xray, paused, field, limit in (
            ("devices", 32, 24, extra, "maxDevices", 56),
            ("kernel", 32 + extra, 0, 0, "maxKernelCards", 32),
            ("xray", 0, 24 + extra, 0, "maxXrayCards", 24),
        ):
            cards = [device(i, 2) for i in range(1, kernel + 1)]
            cards.extend(device(i, 7) for i in range(kernel + 1, kernel + xray + 1))
            if paused:
                cards.append(device(57, 2, enabled=False))
            doc = request(devices=cards, shared=False)
            p = run(name + "-" + str(limit + extra), doc, devices=len(cards), kernelCards=kernel,
                    xrayCards=xray, listeners=xray + int(kernel > 0), targets=1,
                    errors=[quota(field, limit + 1, limit)] if extra else [])
            equal("active card order", [e["deviceId"] for e in p["ipv4"]["entries"]],
                  [d["id"] for d in cards if d["enabled"]] + [SHARED])
            equal("complete dedicated trees", [t["cardId"] for t in p["routing"]["trees"] if t["cardId"] != "__main__"],
                  [d["id"] for d in cards if d["mode"] == 7])

        for split in (False, True):
            # The last domain-only rule gives exactly one physical entry over.
            # The logical quota is across two trees, not per-device.
            count = (32 if split else 64) + extra
            rules = [rule(i, pair=split and i <= 32) for i in range(1, count + 1)]
            cut = count // 2
            doc = request(devices=[device(1, 7, *rules[:cut]), device(2, 7, *rules[cut:])],
                          shared=False, limits={"maxPhysicalRules": 64} if split else {})
            field = "maxPhysicalRules" if split else "maxRules"
            p = run(field + "-" + str(64 + extra), doc, logicalRules=count, physicalRules=64 + extra,
                    routingEntries=68 + extra, errors=[quota(field, 65, 64)] if extra else [])
            user_rows = [e for t in p["routing"]["trees"] for e in t["entries"] if e["kind"] in ("domain", "ip")]
            equal("both OR branches in original order",
                  [(e["cardId"], e["ruleId"], e["kind"], e["outboundTag"], e["network"], e["port"]) for e in user_rows],
                  [("dev1" if i <= cut else "dev2", row["id"], k, "proxy1", "tcp,udp", "443")
                   for i, row in enumerate(rules, 1) for k in (["domain", "ip"] if row["custom_ips"] else ["domain"])])

        # The system main is a real outbound, even without a fixed reference.
        n = 256 + extra
        p = run("targets-" + str(n), with_targets([4] * (n - 1), limits={"maxRules": 300}), targets=n, logicalRules=n - 1,
                errors=[quota("maxTargets", 257, 256)] if extra else [])
        equal("all physical target records", [o["nodeId"] for o in p["outbounds"]], list(map(str, range(1, n + 1))))

        n = 16 + extra
        p = run("anytls-sidecars-" + str(n), with_targets([9] * n), sidecars=n, anytls=n,
                sidecarProcesses=1, targets=n + 1, errors=[quota("maxSidecars", 17, 16)] if extra else [])
        equal("one process with many AnyTLS owners",
              [(s["nodeId"], s["processKey"]) for s in p["sidecars"]],
              [(str(i), "anytls") for i in range(2, n + 2)])
        run("anytls-limit-" + str(2 + extra), with_targets([9] * (2 + extra), limits={"maxAnytls": 2}),
            anytls=2 + extra, sidecarProcesses=1, errors=[quota("maxAnytls", 3, 2)] if extra else [])
        kinds = [9, 7, 1] + [1] * extra
        run("processes-" + str(len(kinds)), with_targets(kinds, limits={"maxSidecarProcesses": 3}),
            sidecars=len(kinds), sidecarProcesses=len(kinds), anytls=1, tuic=1, ssr=1 + extra,
            errors=[quota("maxSidecarProcesses", 4, 3)] if extra else [])


def platforms(run):
    # ss_node_shunt.sh uses the package architecture first. E.g. the hnd
    # package is in the 32-bit group, even on a 64-bit kernel.
    for arches, tuic, ssr in (
        (("arm", "hnd", "qca", "ipq32", "armv7l"), 1, 2),
        (("hnd_v8", "ipq64", "mtk", "aarch64", "amd64"), 2, 3),
    ):
        for arch in arches:
            for kind, field, limit in ((7, "maxTuic", tuic), (1, "maxSsr", ssr)):
                proto = HELPERS[kind]
                for n in (limit, limit + 1):
                    # A too-generous host limit must not raise the platform ceiling.
                    doc = with_targets([kind] * n, arch=arch, limits={field: 99} if n > limit else {})
                    p = run("{}-{}-{}".format(arch, proto, n), doc,
                            sidecars=n, sidecarProcesses=n, targets=n + 1,
                            errors=[] if n == limit else [quota(field, n, limit)], **{proto: n})
                    equal(arch + " " + field, p["resources"]["limits"][field], limit)
                    equal("separate helper processes", [(s["nodeId"], s["processKey"]) for s in p["sidecars"]],
                          [(str(i), "{}:{}".format(proto, i)) for i in range(2, n + 2)])
    run("lower-platform-limit", with_targets([7, 7], arch="mtk", limits={"maxTuic": 1}),
        tuic=2, sidecarProcesses=2, errors=[quota("maxTuic", 2, 1)])

    # B01's Lite snapshot explicitly disallows TUIC and includes the other
    # two helpers. Availability is a capability, not a blanket Lite rule.
    lite = CAPS["noMac6"]
    run("lite-lists-programs", with_targets([1, 9], caps=lite), ssr=1, anytls=1,
        sidecars=2, sidecarProcesses=2)
    for kind, field in ((1, "maxSsr"), (7, "maxTuic"), (9, "maxAnytls")):
        proto = HELPERS[kind]
        caps = dict(lite, supportedSidecars=[s for s in lite["supportedSidecars"] if s != proto])
        errors = [error("sidecar_unavailable", 2, proto), quota(field, 1, 0)]
        if kind == 7:
            errors.append(error("unsupported_node", 2))
        run("lite-missing-" + proto, with_targets([kind], caps=caps, limits={field: 4}),
            sidecars=1, targets=2, errors=errors)


def sharing(run):
    # Two active trees, a paused device, a retained Xray tree on an ordinary
    # card and the shared fallback all have distinct origins.
    nodes = [node(1, 9), node(2, 9), node(3, 7), node(4, 1)]
    cards = [device(1, 7, rule(1, 1), rule(2, 2)),
             device(2, 7, rule(3, 2), rule(4, 3, enabled=False)),
             device(3, 7, rule(5, 3), enabled=False),
             device(4, 2, rule(6, 4))]
    doc = request(devices=cards, nodes=nodes, rules=[rule(7, 2)])
    active = run("shared-main-fixed", doc, targets=2, sidecars=2, anytls=2, sidecarProcesses=1,
                 logicalRules=4, physicalRules=4, devices=4, kernelCards=1, xrayCards=2)
    main, second = active["outbounds"]
    equal("main deduplicated", [main["tag"], second["tag"]], ["proxy1", "proxy2"])
    equal("dynamic and fixed uses of one outbound",
          sorted((o["deviceId"], o["ruleId"], o["role"]) for o in main["owners"]),
          sorted([("__main__", "__main__", "system"), ("dev1", "r1", "node"),
                  ("dev1", "__default__", "main"), ("dev2", "__default__", "main"),
                  (SHARED, "__default__", "main"), ("dev4", "__main__", "main")]))
    equal("all consumers", [(o["deviceId"], o["ruleId"]) for o in second["owners"]],
          [("dev1", "r2"), ("dev2", "r3"), (SHARED, "r7")])
    equal("retained rule references",
          [(r["cardId"], r["ruleId"]) for r in active["references"]["references"]
           if not r["active"] and r["kind"] == "node"],
          [("dev2", "r4"), ("dev3", "r5"), ("dev4", "r6")])
    equal("shared AnyTLS process", [s["processKey"] for s in active["sidecars"]], ["anytls", "anytls"])
    # Mode-7 device cards remain active under Mode 2 (only remaining_xray sleeps).
    normal = run("shared-mixed-mode2", dict(doc, mainMode=2), targets=2, sidecars=2, anytls=2, sidecarProcesses=1,
                 logicalRules=3, physicalRules=3, devices=4, kernelCards=1, xrayCards=2)
    equal("mixed mode2 keeps active mode-7 outbounds", [o["tag"] for o in normal["outbounds"]], ["proxy1", "proxy2"])
    # When all mode-7 cards are paused/non-7 in Mode 2, pure kernel mode uses 0 sidecars.
    pure_doc = deepcopy(doc)
    pure_doc["mainMode"] = 2
    pure_doc["profiles"]["devices"][0]["enabled"] = False
    pure_doc["profiles"]["devices"][1]["enabled"] = False
    pure = run("shared-pure-kernel", pure_doc, targets=1, sidecars=0, sidecarProcesses=0,
               logicalRules=0, physicalRules=0, devices=4, kernelCards=1, xrayCards=0)
    equal("ordinary main handled by current core", [o["tag"] for o in pure["outbounds"]], ["proxy1"])
    equal("no active references", any(r["active"] for r in pure["references"]["references"]), False)
    resumed = run("shared-resume", doc, targets=2, sidecars=2, anytls=2, sidecarProcesses=1)
    equal("resume identical", resumed, active)
    enabled = deepcopy(doc)
    enabled["profiles"]["devices"][2]["enabled"] = True
    enabled["profiles"]["devices"][3]["mode"] = 7
    run("shared-reactivated", enabled, targets=4, sidecars=4, sidecarProcesses=3,
        tuic=1, ssr=1, anytls=2, logicalRules=6, xrayCards=4)


def chain(num=2, relay=3, landing=4):
    return node(num, 10, chain_relay_id=str(relay), chain_relay_identity="identity-" + str(relay),
                chain_landing_id=str(landing), chain_landing_identity="identity-" + str(landing))


def chains(run):
    relay = node(3, 9, server="relay.example")
    landing = node(4, 4, server="landing.example")

    def pair(r=relay, l=landing, *, spec=None, more=()):
        return request(nodes=[node(1), spec or chain(), r, l, *more], rules=[rule(1, 2)])

    initial = run("chain-embedded-landing", pair(), targets=3, sidecars=1, anytls=1)
    equal("landing embedded, relay counted", [o["tag"] for o in initial["outbounds"]],
          ["proxy1", "proxy2", "proxy3"])
    equal("resolved pair", [(o["relayId"], o["landingId"]) for o in initial["outbounds"]
                             if o["nodeId"] == "2"], [("3", "4")])
    shared = pair(more=[chain(5, 3, 6), node(6, 5, server="other.example")])
    shared["profiles"]["remaining_xray"]["rules"].extend([rule(2, 5), rule(3, 3)])
    result = run("chain-shared-relay", shared, targets=4, sidecars=1, sidecarProcesses=1)
    r, = [o for o in result["outbounds"] if o["nodeId"] == "3"]
    equal("relay also directly selected", sorted((o["ruleId"], o["role"]) for o in r["owners"]),
          [("r1", "chain_relay"), ("r2", "chain_relay"), ("r3", "node")])

    # 16 rule/main targets plus an otherwise unreferenced relay must hit
    # the real target cap. The embedded landing must not become target 18.
    extra = [node(i) for i in range(5, 19)]
    doc = pair(more=extra)
    doc["limits"]["maxTargets"] = 16
    doc["profiles"]["remaining_xray"]["rules"].extend(rule(i, i) for i in range(5, 19))
    run("chain-relay-over-target-cap", doc, targets=17, sidecars=1, logicalRules=15,
        errors=[quota("maxTargets", 17, 16)])

    moved = pair(dict(relay, identity="recycled-relay"), dict(landing, identity="recycled-landing"),
                 more=[dict(relay, id="5"), dict(landing, id="6")])
    rebound = run("chain-both-rebound", moved, targets=3, sidecars=1)
    equal("identity over recycled numbers",
          [(o["relayId"], o["landingId"]) for o in rebound["outbounds"] if o["nodeId"] == "2"], [("5", "6")])
    equal("both rebinding notices", [(w["nodeId"], w["field"]) for w in rebound["warnings"]
                                     if w["code"] == "chain_rebound"],
          [("5", "chain_relay_id"), ("6", "chain_landing_id")])
    for role, original in (("relay", relay), ("landing", landing)):
        key = "chain_" + role
        # Exact id + identity is safe even when another row shares identity.
        run("chain-exact-" + role, pair(more=[dict(original, id="8")]), targets=3, anytls=1)
        for state in ("missing", "ambiguous", "bare"):
            spec = chain()
            more = []
            if state == "bare":
                del spec[key + "_identity"]
            elif state == "missing":
                spec[key + "_identity"] = "deleted"
            else:
                spec[key + "_id"] = "99"
                more.append(dict(original, id="8"))
            run("chain-{}-{}".format(role, state), pair(spec=spec, more=more), targets=2,
                errors=[error("chain_endpoint", 2, key + "_id")])

    for name, doc in (("self", pair(spec=chain(landing=3))),
                      ("nested", pair(r=chain(3, 1, 4))),
                      ("helper-landing", pair(l=dict(landing, type=9)))):
        run("chain-invalid-" + name, doc, targets=2, errors=[error("invalid_chain", 2)])
    for field in ("_profile_id", "_airport_identity", "_source_scope", "_source_url_hash", "group"):
        doc = pair(dict(relay, **{field: " Same-Source "}), dict(landing, **{field: "same-source"}))
        run("chain-source-" + field, doc, targets=2, errors=[error("chain_same_source", 2)])
    for placeholder in ("local", "sub"):
        attrs = dict(_airport_identity=placeholder, _source_scope=placeholder)
        run("chain-non-source-" + placeholder, pair(dict(relay, **attrs), dict(landing, **attrs)), targets=3)
    for name, host, other in (("hostname", "ONE.example.", "one.example"),
                              ("ipv6", "[2001:db8::18]", "2001:db8::18")):
        run("chain-same-" + name, pair(dict(relay, server=host), dict(landing, server=other)), targets=2,
            errors=[error("chain_same_server", 2)])
    unchecked = run("chain-host-incomplete", pair(node(3, 9)), targets=3)
    equal("missing endpoint host notice", [w["nodeId"] for w in unchecked["warnings"]
                                           if w["code"] == "chain_host_unverified"], ["2"])


def compare(binary):
    if not binary.is_absolute():
        raise ValueError("node-tool path must be absolute")
    results = []
    with tempfile.TemporaryDirectory(prefix="fss-b06-resources-") as work:
        def run(name, doc, **expected):
            return _run(binary, work, results, name, doc, **expected)
        for group in (boundaries, platforms, sharing, chains):
            group(run)
    equal("unique test IDs", len(set(r["id"] for r in results)), len(results))
    return dict(suite="B06-resources", total=len(results), accepted=sum(r["ok"] for r in results),
                rejected=sum(not r["ok"] for r in results), results=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(args.binary), sort_keys=True, ensure_ascii=False, indent=2))
