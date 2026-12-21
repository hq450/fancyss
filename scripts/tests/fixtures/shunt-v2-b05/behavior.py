#!/usr/bin/env python3
"""B05 offline DBus migration regression.

Run with python3 -BS behavior.py /path/to/node-tool /path/to/B04-comparison.json.
The old observations come from B04's pinned shell run. The new decisions come
only from reading each emitted v2 profile and applying the design's packet
semantics here, without importing the B04 evaluator or the Vue implementation.
This is a policy comparison after system exemptions, not a router or DNS test.
"""
import argparse
import base64
from collections import Counter
import hashlib
import ipaddress
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile


sys.dont_write_bytecode = True
FIXTURES = Path(__file__).resolve().parents[1]
RULES = FIXTURES.parents[2] / "rules_ng2"
PORTS = {"common": "22,80,443,8080,8443", "all": "all", "web": "80,443", "443": "443"}
ACTION = {"REDIRECT": "proxy", "TPROXY": "proxy", "RETURN": "direct", "UNHOOKED": "direct",
          "FALLTHROUGH": "direct", "REJECT": "reject"}
BLOCKED = {"L17": "no_source", "K08": "no_source", "K35": "incompatible_ip",
           "K36": "incompatible_mac", "K43": "no_source"}
DELTAS = {"home_gfw_before_black": 6, "home_tcp_tail": 5, "tcp_port_fallthrough": 10,
          "udp443_fallthrough": 2, "udp_port_fallthrough": 5, "white_before_black": 25}
ISSUES = {"home_gfw_before_black": "home_gfw_order", "home_tcp_tail": "home_tcp_tail",
          "tcp_port_fallthrough": "port_fallthrough", "udp_port_fallthrough": "port_fallthrough",
          "udp443_fallthrough": "port_fallthrough", "white_before_black": "black_before_white"}
FILES = ("source.json", "profiles.json", "custom_presets.json", "resolved.json", "report.json")


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def equal(name, actual, expected):
    if canonical(actual) != canonical(expected):
        raise ValueError("{}: got {}, expected {}".format(name, repr(actual)[:350], repr(expected)[:350]))


def _ruleset():
    # Same digest definition as B03's ruleset.mjs. No user preset sets in B01.
    files = {name: digest((RULES / name).read_bytes()) for name in (
        "dat/geoip.dat", "dat/geosite.dat", "meta/assets.json", "meta/presets.json", "meta/rule_counts.json")}
    rev = "sha256:" + digest(canonical(dict(files=files, customPresets=[])))
    return json.loads((RULES / "meta/presets.json").read_bytes()), rev


def _snapshot(case):
    doc = dict(dbus=case["dbus"], ipv6_active=True)
    if "udp_capable" in case or "ss_basic_type" not in case["dbus"]:
        doc["udp_capable"] = case.get("udp_capable", True)
    if "neighbors" in case:
        doc["neighbors"] = case["neighbors"]
    return doc


def _migration_input(case, b01, presets, rev):
    snapshot = _snapshot(case)
    # Recreate both layers of B01's encoding, including its JSON whitespace.
    rules = []
    if b01:
        equal("B01 snapshot", snapshot["dbus"], b01["dbus"])
        for rule in b01["rules"]:
            item = rule.copy()
            item["custom_b64"] = base64.b64encode(item.pop("text").encode()).decode()
            rules.append(item)
    data = dict(snapshot["dbus"], ss_basic_shunt_rules=base64.b64encode(json.dumps(rules).encode()).decode())
    nodes = [dict(id=n, type=4, identity=identity) for n, identity in
             (("1", "main"), ("3", "new"), ("7", "old"))]
    # K24–K26 and K39–K40 change the running protocol. Use the same
    # capability in the destination snapshot except in dedicated guard tests.
    nodes[0]["type"] = int(data.get("ss_basic_type", "4"))
    if "ss_basic_ss_obfs" in data:
        nodes[0]["ss_obfs"] = data["ss_basic_ss_obfs"]
    return dict(snapshot, source="dbus", dbus=data, mainId="1", nodes=nodes, presets=presets, rulesetRev=rev)


def _invoke(binary, subcommand, payload, work, status, *options):
    child = subprocess.run([binary, subcommand, "--stdin", *options], input=payload, cwd=work,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30,
                           env={"PATH": "/usr/bin:/bin", "HOME": str(work), "LC_ALL": "C"})
    if child.returncode != status:
        raise ValueError("{} returned {}: {!r}".format(subcommand, child.returncode,
                                                       (child.stderr or child.stdout)[:400]))
    return json.loads(child.stdout)


def _migrate(binary, doc, blocked):
    payload = canonical(doc)
    with tempfile.TemporaryDirectory(prefix="fss-b05-policy-", dir="/tmp") as tmp:
        work = Path(tmp)
        for attempt in ("first", "repeat"):
            leaf = work / attempt
            result = _invoke(binary, "shunt-profile-migrate", payload, work, int(blocked),
                             "--output-dir", leaf)
            equal("success flag", result["ok"], not blocked)
            if blocked:
                equal("blocked output directory", leaf.exists(), False)
                files = {}
            else:
                equal("candidate files", sorted(p.name for p in leaf.iterdir()), sorted(FILES))
                files = {name: (leaf / name).read_bytes() for name in FILES}
                equal("stdout/report", result, json.loads(files["report.json"]))
                equal("source bytes", digest(files["source.json"]), digest(payload))
            if attempt == "first":
                report, artifacts = result, files
            else:
                equal("repeat result", result, report)
                for name in artifacts:
                    if artifacts[name] != files[name]:
                        raise ValueError("non-repeatable migration: " + name)
        equal("migrationVerified", report["migrationVerified"], False)
        equal("source digest", report["sourceDigest"], "sha256:" + digest(payload))
        legacy_digest = "sha256:" + digest(canonical(doc["dbus"]))
        equal("legacy source digest", report["legacySourceDigest"], legacy_digest)
        if blocked:
            equal("blocked status", report["status"], "blocked")
            equal("blocked reason", [(e["code"], e["blocking"]) for e in report["errors"]],
                  [("UnrepresentableSource", True)])
            return report, None, None, {}
        equal("source", report["source"], "dbus")
        equal("candidate status", report["status"],
              "review" if any(m["blocking"] for m in report["issues"]) else "candidate")
        equal("no custom sets", json.loads(artifacts["custom_presets.json"]), [])
        profile = json.loads(artifacts["profiles.json"])
        checks = _invoke(binary, "shunt-profile-validate", artifacts["profiles.json"], work, 0)
        equal("B02 validation", (checks["ok"], checks["schemaVersion"]), (True, 2))
        equal("stored source digest", profile["migration_meta"]["legacy_source_digest"], legacy_digest)
        resolved = json.loads(artifacts["resolved.json"])
        equal("B03 ruleset", resolved["rulesetRev"], doc["rulesetRev"])
        equal("B03 references", resolved["ok"], True)
        return report, profile, resolved, {k: digest(v) for k, v in artifacts.items()}


def _ports(expr):
    if expr == "all":
        return [(1, 65535)]
    result = []
    for section in expr.replace(":", "-").split(","):
        low, _, high = section.partition("-")
        result.append((int(low), int(high or low)))
    return result


def _gate_ports(gate):
    return _ports(gate["custom_ports"] if gate["ports"] == "custom" else PORTS[gate["ports"]])


def _matches(card, packet):
    kind = card["match_mode"]
    if packet["family"] == 6:
        if card["ipv6_mode"] != "mac" or kind == "ip":
            return False
    elif kind in ("ip", "ip_mac"):
        if ipaddress.ip_address(packet["ip"]) not in ipaddress.ip_network(card["ip"], strict=False):
            return False
    return kind == "ip" or card["mac"].lower() == packet["mac"].lower()


def _select(profile, main, packet):
    for card in profile["devices"]:
        if not card["enabled"] or (main != 7 and card["mode"] == 7):
            continue
        if _matches(card, packet):
            return card["id"], card["mode"], card["gate"], card["outbound_policy"]
    mode = main if profile["default_acl_mode"] == "follow" else 0
    return "default", mode, profile["default_gate"], "follow_shunt"


def _decide(profile, main, packet):
    """Select the v2 owner once, then apply its gate and destination priority."""
    owner, mode, gate, policy = _select(profile, main, packet)
    if mode == 7:
        mode = {"all": 5, "chnroute": 2}[gate["ingress_mode"]]
    udp = packet["network"] == "udp"
    port = packet["port"]
    intercept = udp and port == 443 and gate["quic_block"]
    if mode == 0 or (udp and not gate["udp"] and not intercept):
        return owner, "direct", "bypass", None
    if not intercept and (not udp or gate["legacy_udp_port_coupling"]):
        if not any(lo <= port <= hi for lo, hi in _gate_ports(gate)):
            reason = "udp443_fallthrough" if udp and port == 443 else packet["network"] + "_port_fallthrough"
            return owner, "direct", reason, None

    suffix = "6" if packet["family"] == 6 else ""
    targets = set(packet["sets"])
    black = "black_list" + suffix in targets
    gfw = "gfwlist" + suffix in targets
    if "white_list" + suffix in targets:
        return owner, "direct", "white_before_black" if black else "white", None
    if mode == 6 and gfw:
        return owner, "direct", "home_gfw_before_black" if black else "home_gfw", None
    if not black:
        if mode == 1 and not (gfw or "router" + suffix in targets):
            return owner, "direct", "gfw_miss", None
        if mode in (2, 3) and "chnroute" + suffix in targets:
            return owner, "direct", "cn", None
    if intercept:
        return owner, "reject", "quic", None
    reason = "home_tcp_tail" if mode == 6 and not udp and not black else "forward"
    inbound = "redir-in" if main != 7 else ("tproxy-in" if policy == "follow_shunt" else "direct-main-in")
    return owner, "proxy", reason, inbound


def _check_gate(gate, row, dbus):
    index = row["index"]
    ports, udp, quic = row["ports"], row["udp"], row["quic"]
    if row["mode"] == 0:
        # Dormant preferences may differ from the effective unconditional bypass.
        if index:
            port_value = dbus.get("ss_acl_port_" + index)
            u, q = dbus.get("ss_acl_udp_" + index), dbus.get("ss_acl_quic_" + index)
        else:
            port_value = dbus.get("ss_acl_default_ports") or dbus.get("ss_acl_default_port")
            u, q = dbus.get("ss_acl_default_udp"), dbus.get("ss_acl_default_quic")
        ports = port_value or ports
        udp = u == "1" if u else udp
        quic = q == "1" if q else quic
    equal("ports " + index, _gate_ports(gate), _ports(ports))
    equal("gate " + index, (gate["udp"], gate["quic_block"], gate["legacy_udp_port_coupling"]),
          (udp, quic, True))


def _check_profile(profile, acl, doc):
    equal("priority after kernel interception", profile["blacklist_policy"], "legacy_before_user_rules")
    equal("effective default", profile["default_acl_mode"], 0 if not acl["default"]["mode"] else "follow")
    equal("default ingress", profile["default_gate"]["ingress_mode"],
          "all" if acl["shunt_ingress"] == 5 else "chnroute")
    _check_gate(profile["default_gate"], acl["default"], doc["dbus"])
    equal("order", [d["id"] for d in profile["devices"]], ["acl_" + r["index"] for r in acl["rows"]])
    for card, row in zip(profile["devices"], acl["rows"]):
        mode = row["action_mode"] if row["action_mode"] != 7 else acl["shunt_ingress"]
        equal("mode", (card["enabled"], card["mode"], card["match_mode"]), (True, mode, row["match"]))
        equal("IPv6 range", card["ipv6_mode"], "mac" if row["source6"] else "skip")
        if row["match"] != "mac":
            equal("IPv4 source", card["ip"], row["ip"])
        if row["match"] != "ip":
            equal("source MAC", card["mac"].lower(), row["mac"].lower())
        equal("legacy shared tree", card["outbound_policy"],
              "follow_shunt" if acl["main_mode"] == 7 and mode != 0 else "pin_main")
        equal("MAC hint", card.get("mac_hint", "").lower(), row["mac_hint"].lower())
        _check_gate(card["gate"], row, doc["dbus"])


def _check_tree(profile, b01):
    # L09 deliberately misses its rule. Its continued existence and fixed
    # binding cannot be established from that packet's final tag alone.
    tree = profile["remaining_xray"]
    source = b01["rules"] if b01 else []
    equal("shared rule order", [r["id"] for r in tree["rules"]], [r["id"] for r in source])
    fallback = "direct" if b01 and b01["id"] == "L09" else "main"
    equal("shared fallback", tree["default_target"], {"kind": fallback})
    for old, rule in zip(source, tree["rules"]):
        equal("legacy condition", (rule["enabled"], rule["match_type"], rule["network"], rule["port"],
                                   rule["custom_domains"], rule.get("custom_ips", [])),
              (old["enabled"] == "1", "custom", "tcp,udp", "", [old["text"]], []))
        target = rule["target"]
        if old["target_node_id"] == "REJECT":
            equal("block target", target, {"kind": "block"})
        else:
            identity = old["target_node_identity"]
            equal("fixed node", (target["kind"], target["node_id"], target["identity"]),
                  ("node", {"main": "1", "old": "7"}[identity], identity))


def _route_b01(profile, action, inbound, packet, resolved):
    """Only B01's real custom full: domain forms are allowed in this check."""
    if action != "proxy":
        return None, action
    if inbound == "redir-in":
        return "fss_default", "proxy1"
    equal("shared ingress", inbound, "tproxy-in")
    tree = profile["remaining_xray"]
    rule_id, target = "fss_default", tree["default_target"]
    for rule in tree["rules"]:
        if not rule["enabled"]:
            continue
        if "full:" + packet["domain"] in rule["custom_domains"]:
            rule_id, target = rule["id"], rule["target"]
            break
    kind = target["kind"]
    tag = ("proxy" + target["node_id"] if kind == "node" else
           {"main": "proxy1", "direct": "direct", "block": "reject"}[kind])
    key = "__default__" if rule_id == "fss_default" else rule_id
    ref, = [r for r in resolved["references"] if r["cardId"] == "remaining_xray" and r["ruleId"] == key]
    equal("resolved candidate", (ref["kind"], ref["active"], ref["status"], ref["outboundTag"]),
          (kind, True, "exact", tag))
    return rule_id, tag


def _check_b01(key, profile, resolved, legacy, decision, packet):
    _, action, _, inbound = decision
    rule_id, tag = _route_b01(profile, action, inbound, packet, resolved)
    before = legacy["expected"]
    old = [before["inbound"], before["logical_rule_id"], before["outbound"]]
    new = [inbound, rule_id, tag]
    # L14's 3 has a new owner. B03 must rebind to the unique original identity.
    # L18/L19/L20 change at the kernel boundary, before Xray is involved.
    expected = {"L14": ["tproxy-in", "probe", "proxy7"],
                "L18": ["redir-in", "fss_default", "proxy1"],
                "L19": [None, None, "direct"], "L20": [None, None, "direct"]}
    equal("B01 route", new, expected.get(key, old))
    return dict(before=old, candidate=new)


def _replay(case, observation, b01, presets, rev, binary):
    key = case["id"]
    acl, probes = observation["acl"], observation["probes"]
    equal("old input", digest(canonical(_snapshot(case))), observation["input_sha256"])
    equal("query count", len(probes), len(case["queries"]))
    for q, old in zip(case["queries"], probes):
        equal("old packet", {k: v for k, v in q.items() if k != "expected"}, old["query"])
        last = next(old["stages"][k] for k in ("filter", "mangle", "nat") if k in old["stages"])
        equal("old decision", last, q["expected"])
        if old["hooked_tables"]:
            equal("old terminal", old["terminal"], last["terminal"])
        else:
            # A synthetic mangle RETURN records the old ACL's owner. When
            # unhooked, only the bypass action is observed on this path.
            equal("unhooked", (old["terminal"], last["terminal"], q["network"], acl["mangle"]),
                  ("UNHOOKED", "RETURN", "udp", False))

    doc = _migration_input(case, b01, presets, rev)
    report, profile, resolved, hashes = _migrate(binary, doc, key in BLOCKED)
    issues = sorted({issue["code"] for issue in report["issues"]})
    for risk in acl["review"]:
        found = [m["blocking"] for m in report["issues"]
                 if m["index"] == risk["index"] and m["code"] == risk["reason"]]
        equal("ACL review " + risk["reason"], found, [risk["reason"] != "default_zero_ignored"])
    if profile is None:
        equal("blocked probes cannot hide any B04 delta", any(p["difference"] for p in probes), False)
        equal("specific blocked reason", BLOCKED[key] in issues, True)
        return dict(id=key, blocked=BLOCKED[key], error=report["errors"][0]["code"],
                    issues=issues, packets=len(probes))

    _check_profile(profile, acl, doc)
    _check_tree(profile, b01)
    if key in ("K06", "K12", "K44") or any(p["difference"] for p in probes):
        equal("requires review", report["status"], "review")
    if key == "L14":
        equal("identity notice", "node_rebound" in issues, True)
    if key == "L08":
        equal("DIRECT fallback notice", "direct_without_rules" in issues, True)
    result = dict(id=key, packets=len(probes), status=report["status"], issues=issues,
                  file_sha256=hashes, changes=[], owner_only=[])
    decisions = []
    for i, (q, old) in enumerate(zip(case["queries"], probes)):
        packet = old["query"]
        # runtime_mode is deliberately absent from these synthetic snapshots.
        decision = _decide(profile, int(doc["dbus"]["ss_basic_mode"]), packet)
        owner, action, reason, inbound = decision
        decisions.append(dict(probe=i, owner=owner, action=action, reason=reason, inbound=inbound))
        before, previous = ACTION[old["terminal"]], q["expected"]["device_id"]
        change = None
        if before != action:
            change = dict(reason=reason, legacy_action=before, planned_action=action,
                          legacy_device=previous, planned_device=owner)
            index = "" if owner == "default" else owner[4:]
            code = ISSUES[reason]
            matching = [m for m in report["issues"] if m["code"] == code and m.get("index", "") == index]
            equal("blocking warning for probe {}".format(i), [m["blocking"] for m in matching], [True])
            result["changes"].append(dict(probe=i, query=packet, difference=change,
                                           issue=dict(code=code, index=index, blocking=True)))
        elif owner != previous:
            result["owner_only"].append(dict(probe=i, before=previous, candidate=owner, action=action))
        equal("delta {}".format(i), change, old["difference"])
        if b01:
            result["b01_route"] = _check_b01(key, profile, resolved, b01, decision, packet)
    result["decisions_sha256"] = digest(canonical(decisions))
    return result


def compare(binary, comparison):
    data = comparison.read_bytes()
    old = json.loads(data)
    equal("reference suite", (old["suite"], old["snapshots"], old["packets"]), ("B04", 66, 481))
    equal("reference changes", old["changes"], DELTAS)
    b01 = json.loads((FIXTURES / "shunt-v2/legacy-dbus/cases.json").read_bytes())
    original = {r["id"]: r for r in b01}
    cases = runpy.run_path(str(FIXTURES / "shunt-v2-b04/cases.py"))["make_cases"]()
    equal("case IDs", [r["id"] for r in cases], [r["id"] for r in old["results"]])
    equal("B01 coverage", [r["id"] for r in cases if r["id"].startswith("L")], list(original))
    presets, rev = _ruleset()
    results = []
    traffic, families, changes, directions = Counter(), Counter(), Counter(), Counter()
    for case, observation in zip(cases, old["results"]):
        try:
            result = _replay(case, observation, original.get(case["id"]), presets, rev, binary)
        except Exception as exc:
            raise ValueError("{}: {}".format(case["id"], exc)) from exc
        results.append(result)
        if "blocked" in result:
            continue
        for q in case["queries"]:
            traffic[str(q["family"]) + "/" + q["network"]] += 1
        for item in result["changes"]:
            diff = item["difference"]
            changes[diff["reason"]] += 1
            families[str(item["query"]["family"])] += 1
            directions[diff["legacy_action"] + "->" + diff["planned_action"]] += 1
    blocked = [r for r in results if "blocked" in r]
    equal("blocked", {r["id"]: r["blocked"] for r in blocked}, BLOCKED)
    equal("replayed deltas", changes, DELTAS)
    equal("family split", families, {"4": 30, "6": 23})
    equal("directions", directions, {"direct->proxy": 5, "proxy->direct": 38, "reject->direct": 10})
    equal("coverage", sum(traffic.values()) + sum(r["packets"] for r in blocked), old["packets"])
    return dict(suite="B05-dbus-behavior", b04_sha256=digest(data), rulesetRev=rev,
                snapshots=len(results), replayed=sum(traffic.values()), traffic=traffic,
                blocked_packets=sum(r["packets"] for r in blocked), blocked=BLOCKED,
                idempotent_outputs=len(results) - len(blocked),
                statuses=Counter(r["status"] for r in results if "status" in r),
                different_actions=sum(changes.values()), changes=changes, families=families,
                directions=directions, owner_only=sum(len(r.get("owner_only", [])) for r in results),
                results=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("comparison", type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(args.binary.resolve(strict=True), args.comparison),
                     sort_keys=True, ensure_ascii=False, indent=2))
