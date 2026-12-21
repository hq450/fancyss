#!/usr/bin/env python3
"""B07 offline preview of the legacy DBus matrix.

python3 -BS legacy.py /absolute/path/to/node-tool /path/to/B04-comparison.json

The old side is the pinned B04 Shell capture. No equivalent running v2
document is invented. Compare the preview to a separate shunt-plan call and
the frozen B06 Python walker. This exercises synthetic membership and
sniffing evidence only, never real ipsets, DNS or router traffic.
"""
import argparse
from collections import Counter
from copy import deepcopy
import json
from pathlib import Path
import runpy
import sys
import tempfile
from types import SimpleNamespace


sys.dont_write_bytecode = True
FIXTURES = Path(__file__).resolve().parents[1]
B06 = SimpleNamespace(**runpy.run_path(str(FIXTURES / "shunt-v2-b06/legacy.py")))
B05 = B06.B05
equal, digest, canonical = B06.equal, B06.digest, B06.canonical
DEFAULT = B06.DEFAULT
CATALOG = FIXTURES / "shunt-v2/catalog"
EMPTY_LISTS = dict(whiteDomains=[], whiteCidrs=[], blackDomains=[], blackCidrs=[])


def _query(packet):
    # Only L cases carry an actual test destination. In K cases the frozen
    # expectation depends on set names, not the address used to name the probe.
    ipv6 = packet["family"] == 6
    q = {k: packet[k] for k in ("ip", "mac", "network", "port", "sets")}
    # Explicitly model B04's lack of external Xray rules. The synthesized
    # ipset memberships must not invent user blacklist matches.
    q.update(family="ipv6" if ipv6 else "ipv4", sniffed=True, dat=[], xrayLists=EMPTY_LISTS,
             destIp=packet.get("destIp", "2001:db8:2::8" if ipv6 else "198.51.100.18"))
    if packet.get("domain"):
        q.update(targetType="domain", domain=packet["domain"])
    else:
        q.update(targetType="ip")
    return q


def _preview(binary, candidate, queries, running=None, accepted=False):
    if running is None:
        doc = dict(baseRev=0, legacyRunning=True, candidate=candidate, queries=queries)
    else:
        doc = dict(baseRev=running["profiles"]["rev"], running=running, candidate=candidate, queries=queries)
    with tempfile.TemporaryDirectory(prefix="fss-b07-legacy-", dir="/tmp") as work:
        result = B05._invoke(binary, "shunt-preview", canonical(doc), Path(work), int(not accepted))
    equal("preview revision", result["baseRev"], doc["baseRev"])
    equal("preview ok", result["ok"], accepted)
    if accepted:
        equal("v2-only control", bool(result["confirmation"] and result["planId"]), True)
    else:
        equal("no confirmation for diagnostics", [result["confirmation"], result["planId"]], [None, None])
    if running is None:
        equal("no v2 running projection", result["runningPlan"], None)
        equal("unknown difference cannot be treated as Tier 0",
              [result[k] for k in ("tier", "hasAnyDiff", "changedRuleCount", "actions")],
              [None, None, None, None])
        equal("no applied state", [result["confirmed"], result["hotReloadVerified"]], [False, False])
        equal("legacy running evidence missing",
              "legacy_running_unverified" in [e["code"] for e in result["errors"]], True)
        equal("no synthetic running traces", [r["running"] for r in result["traces"]],
              [None] * len(result["traces"]))
    return result


def _expected(plan, entries, packet):
    """Walk the separately compiled B06 plan using the original B04 query."""
    family = plan["ipv" + str(packet["family"])]
    entry = B06._select(family["entries"], packet)
    kernel, reason = B06._decision(entry, packet, family["setSuffix"])
    inbound = entry["inboundTag"] if kernel == "proxy" else ""
    main, = [o["tag"] for o in plan["outbounds"] if o["nodeId"] == plan["mainId"]]
    logical, tag = B06._route(entries, inbound, kernel, packet, main)
    rule_id = rule_tag = ""
    if inbound == "tproxy-in":
        rule_id = "__default__" if logical == "fss_default" else logical
        physical, = [e for e in entries if e["ruleId"] == rule_id and e["outboundTag"] == tag]
        rule_tag = physical["ruleTag"]
    fields = dict(deviceId=entry["deviceId"], kernelAction=kernel, inboundTag=inbound,
                  inboundPort=entry["port"] if inbound else 0, ruleId=rule_id, ruleTag=rule_tag,
                  action=tag if tag in ("direct", "reject") else "proxy", outboundTag=tag, certainty="certain")
    return fields, reason


def _observations(key, plan, preview, previous, probes, b01):
    traces = preview["traces"]
    equal("one result per probe", len(traces), len(probes))
    entries = B06._trees(plan, key)
    decisions, routes, changes, owner_only = [], [], [], []
    for i, (old, pair) in enumerate(zip(probes, traces)):
        got = pair["candidate"]
        expected, reason = _expected(plan, entries, old["query"])
        equal("trace #{}".format(i), {k: got[k] for k in expected}, expected)
        equal("recorded trace path", bool(got["steps"]), True)
        device = "default" if got["deviceId"] == DEFAULT else got["deviceId"]
        action = got["kernelAction"]
        inbound = got["inboundTag"] or None
        rule = got["ruleId"] or None
        # The 3.6.11 harness labelled the current core and the unselected
        # default path fss_default. Verify native v2 IDs before normalizing.
        if inbound == "redir-in" or rule == "__default__":
            rule = "fss_default"
        decisions.append(dict(probe=i, owner=device, action=action, reason=reason, inbound=inbound))
        routes.append([inbound, rule, got["outboundTag"]])
        stage = next(old["stages"][t] for t in ("filter", "mangle", "nat") if t in old["stages"])
        old_owner, before = stage["device_id"], B05.ACTION[old["terminal"]]
        diff = None
        if before != action:
            diff = dict(reason=reason, legacy_action=before, planned_action=action,
                        legacy_device=old_owner, planned_device=device)
            code = B05.ISSUES[reason]
            index = "" if device == "default" else device[4:]
            compiled = preview["candidatePlan"]
            issues = [m for m in compiled["migration"]["issues"] if m["code"] == code and m["index"] == index]
            equal("blocked decision", [compiled["ok"], [m["blocking"] for m in issues]], [False, [True]])
            equal("device error", any(e["code"] == code and e["deviceId"] == got["deviceId"]
                                      for e in compiled["errors"]), True)
            message = issues[0]["message"].strip()
            equal("readable migration reason", bool(message) and message != code, True)
            equal("preview preserves reason and device", any(
                e["code"] == code and e["deviceId"] == got["deviceId"] and e["message"] == message
                for e in preview["errors"]), True)
            changes.append(dict(probe=i, query=old["query"], difference=diff,
                                issue=dict(code=code, index=index, blocking=True)))
        elif device != old_owner:
            owner_only.append(dict(probe=i, before=old_owner, planned=device, action=action))
        equal("original delta #{}".format(i), diff, old["difference"])

    result = dict(decisions_sha256=digest(canonical(decisions)), routes_sha256=digest(canonical(routes)),
                  changes=changes, owner_only=owner_only)
    if b01:
        prior = b01["expected"]
        result["b01_route"] = dict(before=[prior["inbound"], prior["logical_rule_id"], prior["outbound"]],
                                   candidate=routes[0])
    for field, value in result.items():
        equal("B06 " + field, value, previous[field])
    return result


def _case(binary, case, old, b01, presets, rev, caps, controls):
    key = case["id"]
    equal("pinned B04 input", digest(canonical(B05._snapshot(case))), old["input_sha256"])
    equal("probe count", len(case["queries"]), len(old["probes"]))
    snapshot = B05._migration_input(case, b01, presets, rev)
    receipt, profile, _, _ = B05._migrate(binary, snapshot, key in B05.BLOCKED)
    record = dict(id=key, packets=len(case["queries"]), status=receipt["status"])
    if profile is None:
        reason = B05.BLOCKED[key]
        equal("withheld migration", any(m["code"] == reason and m["blocking"] for m in receipt["issues"]), True)
        equal("withheld deltas", any(p["difference"] for p in old["probes"]), False)
        return dict(record, blocked=reason, error=receipt["errors"][0]["code"])

    candidate = B06._request(snapshot, profile, receipt, caps)
    standalone = B06._plan(binary, candidate)
    previous = B06._replay(key, standalone, case["queries"], old, b01)
    queries = [_query(p["query"]) for p in old["probes"]]
    preview = _preview(binary, candidate, queries)
    equal("preview compiled the same plan", preview["candidatePlan"], standalone)
    exposed = Counter(e["code"] for e in preview["errors"])
    missing = Counter(e["code"] for e in standalone["errors"]) - exposed
    equal("all migration errors visible in preview", missing, {})
    if key in ("K01", "K30", "L14"):
        controls[key] = (candidate, queries)
    record.update(_observations(key, standalone, preview, previous, old["probes"], b01))
    record.update(errors=[e["code"] for e in preview["errors"]],
                  confirmed=bool(preview["confirmation"]), actions=Counter(
                      p["candidate"]["kernelAction"] + "->" + p["candidate"]["action"]
                      for p in preview["traces"]),
                  plan_sha256=previous["plan_sha256"], trace_sha256=digest(canonical(preview["traces"])))
    return record


def _evidence(binary, controls):
    # Independent v2 control, never used as a substitute for a legacy router.
    matrix = runpy.run_path(str(FIXTURES / "shunt-v2-b06/matrix.py"))
    running = matrix["request"]()
    tv = dict(matrix["TV"], destIp="198.51.100.18", sets=[], sniffed=True, xrayLists=EMPTY_LISTS)
    probes = [dict(tv, dat=["geosite:media"]), tv]
    control = _preview(binary, running, probes, running=running, accepted=True)
    equal("B01 mixed baseline", running["profiles"]["rev"], control["baseRev"])
    equal("unchanged v2 plan", control["runningPlan"], control["candidatePlan"])
    # A real confirmation from the independent v2 control must not authorize
    # an otherwise clean B05 candidate when the running side is legacy-only.
    with tempfile.TemporaryDirectory(prefix="fss-b07-confirm-", dir="/tmp") as work:
        payload = dict(baseRev=control["baseRev"], running=running, candidate=running,
                       confirmation=control["confirmation"])
        valid = B05._invoke(binary, "shunt-confirm", canonical(payload), Path(work), 0)
        equal("v2 confirmation", [valid["confirmed"], valid["planId"]], [True, control["planId"]])
        stale = dict(baseRev=0, legacyRunning=True, candidate=controls["K30"][0],
                     confirmation=control["confirmation"])
        denied = B05._invoke(binary, "shunt-confirm", canonical(stale), Path(work), 1)
        equal("v2 confirmation cannot authorize legacy",
              [denied[k] for k in ("ok", "confirmed", "confirmation", "planId", "runningPlan")],
              [False, False, None, None, None])
        equal("reject stale token", {"legacy_running_unverified", "stale_confirmation"}.issubset(
            e["code"] for e in denied["errors"]), True)
    certain, unknown = control["traces"]
    equal("same v2 trace", certain["candidate"], certain["running"])
    got = certain["candidate"]
    equal("explicit DAT witness", (got["certainty"], got["ruleId"], got["outboundTag"]),
          ("certain", "tv_media", "proxy2"))
    result = {"v2_control": "accepted", "explicit_dat": got["certainty"]}

    def uncertain(name, trace):
        if trace["certainty"] not in ("insufficient", "conditional") or not trace["notes"]:
            raise ValueError("unsupported certainty without " + name)
        result["missing_" + name] = trace["certainty"]

    # B01's sampleDomains are display hints, never DAT evidence.
    uncertain("dat", unknown["candidate"])
    for key, field in (("K30", "sets"), ("L14", "sniffed")):
        candidate, queries = controls[key]
        query = next(dict(q) for q in queries if not q["sets"] and q["network"] == "tcp")
        del query[field]
        preview = _preview(binary, candidate, [query])
        uncertain(field, preview["traces"][0]["candidate"])
    return result


def _guards(binary, controls):
    results = {}

    def check(name, mutate, key="K30", expected="migration_mismatch"):
        doc, queries = controls[key]
        candidate = deepcopy(doc)
        mutate(candidate)
        preview = _preview(binary, candidate, queries[:1])
        equal(name + " no traces", preview["traces"], [])
        for source in (preview, preview["candidatePlan"]):
            equal(name + " diagnosis", expected in [e["code"] for e in source["errors"]], True)
        results[name] = expected

    # K30 normally compiles without any blocking issue, so the evidence
    # diagnostic cannot be confused with a pre-existing migration warning.
    equal("clean evidence control", controls["K30"][0]["migration"]["report"]["status"], "candidate")
    check("evidence_absent", lambda d: d.pop("migration"), expected="migration_missing")
    check("receipt_absent", lambda d: d["migration"].pop("report"))
    check("source_absent", lambda d: d["migration"].pop("sourceJson"))
    check("source_bytes", lambda d: d["migration"].update(sourceJson=d["migration"]["sourceJson"] + " "))
    check("receipt_digest", lambda d: d["migration"]["report"].update(sourceDigest="sha256:" + "0" * 64))
    check("context_digest", lambda d: d["migration"]["report"].update(contextDigest="sha256:" + "f" * 64))
    check("candidate_changed", lambda d: d["profiles"]["default_gate"].update(ports="443"))
    check("main_identity", lambda d: d["nodes"][0].update(identity="different"))
    check("rules_changed", lambda d: d.update(rulesetRev="sha256:" + "b" * 64))
    check("sources_reordered", lambda d: d["profiles"]["devices"].reverse(), "K01")
    check("review_removed", lambda d: d["migration"]["report"].update(status="candidate", issues=[]), "K01")
    check("rebound_hidden", lambda d: d["migration"]["report"].update(
        issues=[m for m in d["migration"]["report"]["issues"] if m["code"] != "node_rebound"]), "L14")
    return results


def compare(binary, comparison):
    if not binary.is_absolute():
        raise ValueError("absolute path to node-tool required")
    data = comparison.read_bytes()
    old = json.loads(data)
    equal("B04 suite", (old["suite"], old["snapshots"], old["packets"]), ("B04", 66, 481))
    legacy = json.loads((FIXTURES / "shunt-v2/legacy-dbus/cases.json").read_bytes())
    b01 = {item["id"]: item for item in legacy}
    caps = json.loads((CATALOG / "capabilities.json").read_bytes())["dual"]
    cases = runpy.run_path(str(FIXTURES / "shunt-v2-b04/cases.py"))["make_cases"]()
    equal("B04 IDs", [c["id"] for c in cases], [r["id"] for r in old["results"]])
    equal("B01 IDs", [c["id"] for c in cases if c["id"].startswith("L")], list(b01))
    presets, rev = B05._ruleset()
    results, controls, actions = [], {}, Counter()
    changes, directions, families, traffic = Counter(), Counter(), Counter(), Counter()
    for case, previous in zip(cases, old["results"]):
        key = case["id"]
        try:
            r = _case(binary, case, previous, b01.get(key), presets, rev, caps, controls)
        except Exception as exc:
            raise ValueError("{}: {}".format(key, exc)) from exc
        results.append(r)
        if "blocked" in r:
            continue
        actions.update(r["actions"])
        for q in case["queries"]:
            traffic[str(q["family"]) + "/" + q["network"]] += 1
        for item in r["changes"]:
            d = item["difference"]
            changes[d["reason"]] += 1
            directions[d["legacy_action"] + "->" + d["planned_action"]] += 1
            families[str(item["query"]["family"])] += 1

    statuses = Counter(r["status"] for r in results)
    equal("B05 statuses", statuses, {"blocked": 5, "review": 51, "candidate": 10})
    blocked = [r for r in results if "blocked" in r]
    equal("no safe candidate", {r["id"]: r["blocked"] for r in blocked}, B05.BLOCKED)
    equal("coverage", [sum(traffic.values()), sum(r["packets"] for r in blocked)], [466, 15])
    equal("B04 changes", changes, B05.DELTAS)
    equal("directions", directions, {"direct->proxy": 5, "proxy->direct": 38, "reject->direct": 10})
    equal("kernel vs final action", actions, {"direct->direct": 226, "reject->reject": 55,
                                             "proxy->proxy": 183, "proxy->direct": 1, "proxy->reject": 1})
    equal("address families", families, {"4": 30, "6": 23})
    shifted = {(r["id"], q["probe"]) for r in results for q in r.get("owner_only", [])}
    equal("only owner changed", sorted(shifted), sorted(B06.OWNER_ONLY))
    identity = next(r["b01_route"] for r in results if r["id"] == "L14")
    equal("identity correction", [identity["before"][2], identity["candidate"][2]], ["proxy3", "proxy7"])
    decisions = digest(canonical({r["id"]: r["decisions_sha256"] for r in results if "decisions_sha256" in r}))
    routes = digest(canonical({r["id"]: r["b01_route"] for r in results if "b01_route" in r}))
    equal("B05 decisions", decisions, B06.B05_DECISIONS)
    equal("B05 old/new routes", routes, B06.B05_ROUTES)
    return dict(suite="B07-legacy-preview", b04_sha256=digest(data), snapshots=len(results), statuses=statuses,
                legacy_previews=len(results) - len(blocked),
                legacy_confirmations=sum(r.get("confirmed", False) for r in results), actions=actions,
                replayed=sum(traffic.values()), traffic=traffic, blocked_packets=sum(r["packets"] for r in blocked),
                blocked=B05.BLOCKED, different_actions=sum(changes.values()), changes=changes,
                directions=directions, families=families, owner_only=len(shifted),
                identity_change=dict(case="L14", before=identity["before"][2], planned=identity["candidate"][2]),
                decisions_sha256=decisions, b01_routes_sha256=routes,
                evidence=_evidence(binary, controls), guards=_guards(binary, controls), results=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("comparison", type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(args.binary, args.comparison), ensure_ascii=False, sort_keys=True, indent=2))
