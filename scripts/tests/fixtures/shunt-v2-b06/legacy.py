#!/usr/bin/env python3
"""Replay the B04 LAN probes against actual shunt-plan output.

python3 -BS legacy.py /path/to/node-tool /path/to/B04-comparison.json

Only the synthetic B04 inputs and B05 CLI helpers are reused. The packet
walker consumes the emitted family entries, their ordered destination tests
and their routing trees. No fallback to a profile or a previous decision.
The reports describe offline policy evidence after system exemptions.
"""
import argparse
from collections import Counter
from copy import deepcopy
import ipaddress
import json
from pathlib import Path
import runpy
import sys
import tempfile
from types import SimpleNamespace


sys.dont_write_bytecode = True
FIXTURES = Path(__file__).resolve().parents[1]
B05 = SimpleNamespace(**runpy.run_path(str(FIXTURES / "shunt-v2-b05/behavior.py")))
canonical, digest, equal = B05.canonical, B05.digest, B05.equal
DEFAULT = "remaining_xray"

# Frozen B05 comparison.json, behavior.results. For each field below, take the
# SHA256 of canonical({r["id"]: r[field] for r in results if field in r}).
# The archive is not required to run this test.
B05_DECISIONS = "99e06ea5294537b8aa5a74cde5a41656bc1f332b3ceab4824137358aeca55e06"
B05_ROUTES = "3081005d70fd339059854bf72284c3424098d0251de801ea90571841ff3c97ac"
OWNER_ONLY = {("K01", 18), ("K01", 19), ("K19", 4), ("K19", 5)}


def _request(snapshot, profile, receipt, capabilities):
    source = canonical(snapshot)
    context = {k: v for k, v in snapshot.items() if k not in ("source", "dbus")}
    equal("source context", receipt["contextDigest"], "sha256:" + digest(canonical(context)))
    return dict(profiles=profile, nodes=snapshot["nodes"], mainId=snapshot["mainId"],
                mainMode=int(snapshot["dbus"]["ss_basic_mode"]), presets=snapshot["presets"],
                rulesetRev=snapshot["rulesetRev"], customPresets=[],
                proxyIpv6=True, capabilities=capabilities,
                migration=dict(sourceJson=source.decode(), report=receipt))


def _invoke(binary, doc, fails):
    with tempfile.TemporaryDirectory(prefix="fss-b06-legacy-", dir="/tmp") as work:
        plan = B05._invoke(binary, "shunt-plan", canonical(doc), Path(work), int(fails))
    equal("shunt-plan verdict", plan["ok"], not fails)
    return plan


def _plan(binary, doc):
    receipt = doc["migration"]["report"]
    review = receipt["status"] == "review"
    plan = _invoke(binary, doc, review)
    for key in ("mainMode", "mainId", "rulesetRev", "proxyIpv6"):
        equal("context " + key, plan[key], doc[key])
    equal("plan policy", (plan["defaultAclMode"], plan["blacklistPolicy"]),
          (doc["profiles"]["default_acl_mode"], "legacy_before_user_rules"))
    equal("migration evidence", [plan["migration"][k] for k in ("source", "matches", "migrationVerified")],
          ["dbus", True, False])
    for key in ("sourceDigest", "legacySourceDigest", "contextDigest", "issues"):
        equal("plan migration." + key, plan["migration"][key], receipt[key])
    for issue in receipt["issues"]:
        device = "acl_" + issue["index"] if issue["index"] else DEFAULT
        level = "errors" if issue["blocking"] else "warnings"
        equal("plan diagnostic " + issue["code"],
              any((d["code"], d["deviceId"], d["ruleId"]) == (issue["code"], device, issue["rule_id"])
                  for d in plan[level]), True)
    return plan


def _guards(binary, docs):
    """Use a clean candidate for most tests so rejection cannot be incidental."""
    results = {}

    def check(name, change, source="K30", code="migration_mismatch"):
        value = deepcopy(docs[source])
        change(value)
        result = _invoke(binary, value, code is not None)
        if code:
            equal(name, code in [e["code"] for e in result["errors"]], True)
        results[name] = code or "accepted"

    def plain_v2(d):
        del d["migration"]
        del d["profiles"]["migration_meta"]

    def changed_ports(d):
        # Matching hashes alone do not prove the profile follows the source.
        receipt = d["migration"]["report"]
        source = json.loads(d["migration"]["sourceJson"])
        source["dbus"]["ss_acl_default_ports"] = "80"
        raw = canonical(source)
        d["migration"]["sourceJson"] = raw.decode()
        receipt["sourceDigest"] = "sha256:" + digest(raw)
        receipt["legacySourceDigest"] = "sha256:" + digest(canonical(source["dbus"]))
        d["profiles"]["migration_meta"]["legacy_source_digest"] = receipt["legacySourceDigest"]

    equal("guard control", docs["K30"]["migration"]["report"]["status"], "candidate")
    check("standalone_v2", plain_v2, code=None)
    check("missing_receipt", lambda d: d.pop("migration"), code="migration_missing")
    check("raw_bytes", lambda d: d["migration"].update(sourceJson=d["migration"]["sourceJson"] + " "))
    check("altered_source", lambda d: d["migration"].update(
        sourceJson=d["migration"]["sourceJson"].replace('"ss_basic_mode":"5"', '"ss_basic_mode":"2"')))
    check("different_source_with_matching_digests", changed_ports)
    check("receipt_digest", lambda d: d["migration"]["report"].update(sourceDigest="sha256:" + "0" * 64))
    check("receipt_context", lambda d: d["migration"]["report"].update(contextDigest="sha256:" + "1" * 64))
    check("receipt_review_removed", lambda d: d["migration"]["report"].update(status="candidate", issues=[]), "K01")
    check("node_rebound_hidden", lambda d: d["migration"]["report"].update(
        issues=[m for m in d["migration"]["report"]["issues"] if m["code"] != "node_rebound"]), "L14")
    check("catalog_identity", lambda d: d["nodes"][0].update(identity="new-main"))
    check("catalog_main", lambda d: d.update(mainId="3"))
    check("catalog_preset", lambda d: d["presets"][0].update(site=["changed"]))
    check("catalog_revision", lambda d: d.update(rulesetRev="sha256:" + "b" * 64))
    check("candidate_gate", lambda d: d["profiles"]["default_gate"].update(ports="443"))
    check("candidate_order", lambda d: d["profiles"]["devices"].reverse(), "K01")
    return results


def _entries(plan, acl, profile):
    """Assert projection separately from the packet walker, including idle rows."""
    ids = ["acl_" + row["index"] for row in acl["rows"]]
    equal("legacy order", [d["id"] for d in profile["devices"]], ids)
    gates = {d["id"]: d["gate"] for d in profile["devices"]}
    gates[DEFAULT] = profile["default_gate"]
    for family in (4, 6):
        side = plan["ipv" + str(family)]
        equal("dual stack", side["enabled"], True)
        suffix = "6" if family == 6 else ""
        equal("family sets", [side["setSuffix"], side["bypassSet"]], [suffix, "ignlist" + suffix])
        equal("source lock", [side["portMiss"], side["policyMiss"]], ["return", "return"])
        rows = [row for row in acl["rows"] if row["source" + str(family)]] + [acl["default"]]
        order = ["acl_" + row["index"] if row["index"] else DEFAULT for row in rows]
        equal("IPv{} entry order".format(family), [e["deviceId"] for e in side["entries"]], order)
        equal("needs UDP routing", side["requiresUdpRoute"], any(r["mode"] and r["udp"] for r in rows))
        equal("needs UDP 443 filter", side["needsQuicFilter"], any(r["mode"] and r["quic"] for r in rows))
        for e, old in zip(side["entries"], rows):
            device = e["deviceId"]
            kind = old["match"]
            source = e["source"]
            equal("source kind", source["kind"], kind)
            equal("source address", source["ip"], old["ip"] if kind in ("ip", "ip_mac") else "")
            equal("source hardware address", source["mac"].lower(),
                  old["mac"].lower() if kind in ("mac", "ip_mac") else "")
            mode = old["action_mode"]
            if mode == 7 and device != DEFAULT:
                mode = acl["shunt_ingress"]
            equal("mode and terminal", (e["mode"], e["terminal"]), (mode, True))
            equal("unconditional tail", e["policy"][-1]["set"], "all")
            if not mode:
                equal("mode 0 bypass", [(s["set"], s["forward"]) for s in e["policy"]], [("all", False)])
            equal("effective gate", e["gate"], gates[device])
            equal("UDP coupling", e["gate"]["legacy_udp_port_coupling"], True)
            udp = mode and old["udp"]
            equal("compiled transport",
                  (e["tcp"], e["udp"], e["udp443"]),
                  ("redirect_selected" if mode else "bypass", "tproxy_selected" if udp else "bypass",
                   "return_then_filter" if mode and old["quic"] else "use_udp" if udp else "bypass"))
            if mode:
                equal("old gate flags", [e["gate"]["udp"], e["gate"]["quic_block"]], [old["udp"], old["quic"]])
                equal("old gate ports", _ranges(e["gate"]), B05._ports(old["ports"]))
            expected = ("tproxy-in" if acl["main_mode"] == 7 else "redir-in", 3333) if mode else ("", 0)
            equal("inbound", (e["inboundTag"], e["port"]), expected)
    active = [e for e in plan["ipv4"]["entries"] if e["mode"]]
    equal("legacy listener count", len(plan["listeners"]), int(bool(active)))
    if active:
        listener, = plan["listeners"]
        equal("listener owners", listener["owners"], [e["deviceId"] for e in active])
        equal("listener families", [listener["ipv4"], listener["ipv6"]],
              [True, any(e["mode"] for e in plan["ipv6"]["entries"])])
        equal("listener target", (listener["inboundTag"], listener["port"]), (active[0]["inboundTag"], 3333))


def _ranges(gate):
    if gate["ports"] == "all":
        return [(1, 65535)]
    presets = {"web": "80,443", "common": "22,80,443,8080,8443", "443": "443"}
    ports = gate["custom_ports"] if gate["ports"] == "custom" else presets[gate["ports"]]
    ranges = []
    for part in ports.split(","):
        low, _, high = part.partition("-")
        ranges.append((int(low), int(high or low)))
    return ranges


def _select(entries, packet):
    for entry in entries:
        src = entry["source"]
        kind = src["kind"]
        if kind in ("ip", "ip_mac"):
            if ipaddress.ip_address(packet["ip"]) not in ipaddress.ip_network(src["ip"], strict=False):
                continue
        if kind in ("mac", "ip_mac") and src["mac"].lower() != packet["mac"].lower():
            continue
        return entry
    raise ValueError("missing terminal default")


def _decision(entry, packet, suffix):
    """Match the first emitted policy step. Mode only labels a HOM tail change."""
    udp, port = packet["network"] == "udp", packet["port"]
    gate = entry["gate"]
    transport = entry["udp443"] if udp and port == 443 else entry[packet["network"]]
    if transport == "use_udp":
        transport = entry["udp"]
    if transport == "bypass":
        return "direct", "bypass"
    if transport in ("redirect_selected", "tproxy_selected"):
        if not any(start <= port <= end for start, end in _ranges(gate)):
            kind = "udp443" if udp and port == 443 else packet["network"] + "_port"
            return "direct", kind + "_fallthrough"
    elif transport not in ("tproxy_all", "return_then_filter"):
        raise ValueError("unrecognized transport " + transport)
    black = "black_list" + suffix in packet["sets"]
    for step in entry["policy"]:
        selector = step["set"]
        if selector != "all" and selector + suffix not in packet["sets"]:
            continue
        if not step["forward"]:
            return "direct", {
                "white_list": "white_before_black" if black else "white",
                "gfwlist": "home_gfw_before_black" if black else "home_gfw",
                "chnroute": "cn", "all": "gfw_miss",
            }[selector]
        if transport == "return_then_filter":
            return "reject", "quic"
        if entry["mode"] == 6 and not udp and not black:
            return "proxy", "home_tcp_tail"
        return "proxy", "forward"
    raise ValueError("incomplete destination policy")


def _trees(plan, key):
    """All migrated ordinary mode-7 clients share the remaining-host tree."""
    trees = plan["routing"]["trees"]
    dns = plan["routing"]["dns"]
    domain = "full:other.example" if key == "L09" else "full:probe.example"
    ordinary = [dict(token=domain, ipv4=True, ipv6=True,
                     sources=[dict(cardId=DEFAULT, ruleId="probe", ipv6=True)])]
    equal("shared proxy domains", dns["ordinary"], ordinary if key in ("L09", "L14") else [])
    equal("no on-demand projections", [dns[k] for k in ("dynamic", "static", "contributors", "sets")],
          [[], [], [], []])
    owners = [e["deviceId"] for e in plan["ipv4"]["entries"] if e["inboundTag"] == "tproxy-in"]
    equal("shared owners", [(t["cardId"], t["inboundTag"], t["owners"]) for t in trees],
          [(DEFAULT, "tproxy-in", owners)] if owners else [])
    if not owners:
        return []
    v6 = any(e["inboundTag"] == "tproxy-in" for e in plan["ipv6"]["entries"])
    equal("shared scope", [trees[0][k] for k in ("ipv6", "exposesGate", "ondemand")],
          [v6, DEFAULT in owners, False])
    entries = trees[0]["entries"]
    targets = {"L09": "proxy1", "L14": "proxy7", "L15": "reject"}
    expected = [("__blacklist__", "blacklist", "proxy1")]
    if key in targets:
        expected.append(("probe", "domain", targets[key]))
    expected.append(("__default__", "default", "direct" if key == "L09" else "proxy1"))
    equal("physical rule sequence", [(e["ruleId"], e["kind"], e["outboundTag"]) for e in entries], expected)
    for e in entries:
        equal("physical origin", (e["cardId"], e["inboundTag"]), (DEFAULT, "tproxy-in"))
        if e["kind"] == "domain":
            equal("full domain match", (e["domain"], e["network"], e["port"]), ([domain], "tcp,udp", ""))
    return entries


def _route(entries, inbound, action, packet, main_tag):
    if action != "proxy":
        return None, action
    if inbound == "redir-in":
        return "fss_default", main_tag
    equal("shared ingress", inbound, "tproxy-in")
    for e in entries:
        if e["kind"] == "default":
            return "fss_default", e["outboundTag"]
        if e["kind"] == "blacklist":
            # The frozen B04 inputs supply kernel memberships only. No
            # external Xray list was configured in this controlled replay.
            if "black_domain" not in packet["sets"]:
                continue
        elif e["kind"] == "domain":
            if "full:" + packet["domain"] not in e["domain"]:
                continue
        else:
            raise ValueError("unsupported legacy route " + e["kind"])
        return e["ruleId"], e["outboundTag"]
    raise ValueError("no route in shared tree")


def _replay(key, plan, queries, old, legacy):
    """No profile or old projection is consulted to select a planned action."""
    entries = _trees(plan, key)
    main_tag, = [o["tag"] for o in plan["outbounds"] if o["nodeId"] == plan["mainId"]]
    issues = plan["migration"]["issues"]
    result = dict(changes=[], owner_only=[], plan_sha256=digest(canonical(plan)))
    decisions, routes = [], []
    for i, (q, previous) in enumerate(zip(queries, old["probes"])):
        packet = {k: v for k, v in q.items() if k != "expected"}
        equal("B04 packet", packet, previous["query"])
        stage = next(previous["stages"][t] for t in ("filter", "mangle", "nat") if t in previous["stages"])
        equal("B04 old verdict", stage, q["expected"])
        equal("B04 hook", previous["terminal"], stage["terminal"] if previous["hooked_tables"] else "UNHOOKED")
        side = plan["ipv" + str(packet["family"])]
        entry = _select(side["entries"], packet)
        owner = "default" if entry["deviceId"] == DEFAULT else entry["deviceId"]
        action, reason = _decision(entry, packet, side["setSuffix"])
        inbound = entry["inboundTag"] if action == "proxy" else None
        rule, tag = _route(entries, inbound, action, packet, main_tag)
        decisions.append(dict(probe=i, owner=owner, action=action, reason=reason, inbound=inbound))
        routes.append([inbound, rule, tag])
        if legacy:
            prior = legacy["expected"]
            before = [prior["inbound"], prior["logical_rule_id"], prior["outbound"]]
            result["b01_route"] = dict(before=before, candidate=routes[-1])
            if key == "L14":
                equal("rebound outbound", (before[2], tag), ("proxy3", "proxy7"))
                equal("rebound issue", [(m["rule_id"], m["old_id"], m["new_id"], m["blocking"])
                                        for m in issues if m["code"] == "node_rebound"],
                      [("probe", "3", "7", True)])

        old_action, old_owner = B05.ACTION[previous["terminal"]], stage["device_id"]
        diff = None
        if old_action != action:
            diff = dict(reason=reason, legacy_action=old_action, planned_action=action,
                        legacy_device=old_owner, planned_device=owner)
            code = B05.ISSUES[reason]
            index = "" if owner == "default" else owner[4:]
            alerts = [m for m in issues if m["code"] == code and m["index"] == index]
            equal("blocked change", (plan["ok"], [m["blocking"] for m in alerts]), (False, [True]))
            result["changes"].append(dict(probe=i, query=packet, difference=diff,
                                          issue=dict(code=code, index=index, blocking=True)))
        elif old_owner != owner:
            result["owner_only"].append(dict(probe=i, before=old_owner, planned=owner, action=action))
        equal("B04 delta #{}".format(i), diff, previous["difference"])
    result["decisions_sha256"] = digest(canonical(decisions))
    result["routes_sha256"] = digest(canonical(routes))
    return result


def _case(binary, case, old, legacy, presets, rev, capabilities, controls):
    key = case["id"]
    equal("B04 input", digest(canonical(B05._snapshot(case))), old["input_sha256"])
    equal("packet count", len(case["queries"]), len(old["probes"]))
    snapshot = B05._migration_input(case, legacy, presets, rev)
    receipt, profile, resolved, _ = B05._migrate(binary, snapshot, key in B05.BLOCKED)
    result = dict(id=key, packets=len(case["queries"]), status=receipt["status"])
    if profile is None:
        reason = B05.BLOCKED[key]
        equal("source rejection", any(m["blocking"] and m["code"] == reason for m in receipt["issues"]), True)
        equal("no concealed deltas", any(q["difference"] for q in old["probes"]), False)
        return dict(result, blocked=reason, error=receipt["errors"][0]["code"])

    doc = _request(snapshot, profile, receipt, capabilities)
    if key in ("K01", "K30", "L14"):
        controls[key] = doc
    plan = _plan(binary, doc)
    equal("planned references", plan["references"], resolved)
    targets = [("proxy1", "1", "main")]
    if key == "L14":
        targets.append(("proxy7", "7", "old"))
    equal("physical outbounds", [(o["tag"], o["nodeId"], o["identity"]) for o in plan["outbounds"]], targets)
    _entries(plan, old["acl"], profile)
    if key == "K37":
        equal("fully shadowed second MAC",
              [(c["deviceId"], c["kind"], [b["deviceId"] for b in c["blockers"]]) for c in plan["conflicts"]],
              [("acl_9", "full_shadow", ["acl_1"])])
        equal("shadow warning", bool(plan["warnings"]), True)
    result.update(ok=plan["ok"], sourceDigest=receipt["sourceDigest"],
                  legacySourceDigest=receipt["legacySourceDigest"], contextDigest=receipt["contextDigest"],
                  errors=[e["code"] for e in plan["errors"]], warnings=[w["code"] for w in plan["warnings"]],
                  issues=[dict(code=m["code"], index=m["index"], blocking=m["blocking"])
                          for m in plan["migration"]["issues"]])
    result.update(_replay(key, plan, case["queries"], old, legacy))
    return result


def compare(binary, comparison):
    data = comparison.read_bytes()
    old = json.loads(data)
    equal("old suite", (old["suite"], old["snapshots"], old["packets"]), ("B04", 66, 481))
    original = json.loads((FIXTURES / "shunt-v2/legacy-dbus/cases.json").read_bytes())
    b01 = {c["id"]: c for c in original}
    capabilities = json.loads((FIXTURES / "shunt-v2/catalog/capabilities.json").read_bytes())["dual"]
    cases = runpy.run_path(str(FIXTURES / "shunt-v2-b04/cases.py"))["make_cases"]()
    equal("B04 cases", [c["id"] for c in cases], [r["id"] for r in old["results"]])
    equal("B01 data", [c["id"] for c in cases if c["id"].startswith("L")], list(b01))
    presets, rev = B05._ruleset()
    results, controls = [], {}
    changes, families, directions, traffic = Counter(), Counter(), Counter(), Counter()
    for case, observation in zip(cases, old["results"]):
        try:
            r = _case(binary, case, observation, b01.get(case["id"]), presets, rev, capabilities, controls)
        except Exception as error:
            raise ValueError("{}: {}".format(case["id"], error)) from error
        results.append(r)
        if "blocked" in r:
            continue
        for packet in case["queries"]:
            traffic[str(packet["family"]) + "/" + packet["network"]] += 1
        for item in r["changes"]:
            diff = item["difference"]
            changes[diff["reason"]] += 1
            families[str(item["query"]["family"])] += 1
            directions[diff["legacy_action"] + "->" + diff["planned_action"]] += 1

    blocked = [r for r in results if "blocked" in r]
    statuses = Counter(r["status"] for r in results)
    equal("B05 coverage", statuses, {"candidate": 10, "review": 51, "blocked": 5})
    equal("refused snapshots", {r["id"]: r["blocked"] for r in blocked}, B05.BLOCKED)
    equal("replayed queries", sum(traffic.values()), 466)
    equal("withheld queries", sum(r["packets"] for r in blocked), 15)
    equal("B04 deltas", changes, B05.DELTAS)
    equal("families", families, {"4": 30, "6": 23})
    equal("directions", directions, {"direct->proxy": 5, "proxy->direct": 38, "reject->direct": 10})
    shifted = {(r["id"], item["probe"]) for r in results for item in r.get("owner_only", [])}
    equal("owner only", sorted(shifted), sorted(OWNER_ONLY))
    decisions = digest(canonical({r["id"]: r["decisions_sha256"] for r in results if "decisions_sha256" in r}))
    routes = digest(canonical({r["id"]: r["b01_route"] for r in results if "b01_route" in r}))
    equal("B05 decision hashes", decisions, B05_DECISIONS)
    equal("B05 legacy route evidence", routes, B05_ROUTES)

    return dict(suite="B06-legacy-plan", b04_sha256=digest(data), rulesetRev=rev,
                snapshots=len(results), statuses=statuses, replayed=sum(traffic.values()), traffic=traffic,
                blocked=B05.BLOCKED, blocked_packets=sum(r["packets"] for r in blocked),
                different_actions=sum(changes.values()), changes=changes, families=families, directions=directions,
                owner_only=len(shifted), identity_change=dict(case="L14", before="proxy3", planned="proxy7"),
                decisions_sha256=decisions, b01_routes_sha256=routes, guards=_guards(binary, controls),
                results=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("comparison", type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(args.binary.resolve(strict=True), args.comparison),
                     sort_keys=True, ensure_ascii=False, indent=2))
