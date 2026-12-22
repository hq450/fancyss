#!/usr/bin/env python3
"""B01 + R1–R10 + C1–C6. Interpret only the emitted plan and explicit
fixture evidence. No installed service, packet capture or live DAT lookup."""
import argparse
from copy import deepcopy
from hashlib import sha256
from ipaddress import ip_address, ip_network
import json
from pathlib import Path
import subprocess
import tempfile

FIX = Path(__file__).resolve().parents[1] / "shunt-v2"
PROFILES = json.loads((FIX / "catalog/profiles.json").read_bytes())
NODES = json.loads((FIX / "catalog/nodes.json").read_bytes())
CAPS = json.loads((FIX / "catalog/capabilities.json").read_bytes())
PRESETS = json.loads((FIX / "catalog/presets.json").read_bytes())
CASES = json.loads((FIX / "profiles-v2/cases.json").read_bytes())
DEFAULT = "remaining_xray"
TV = CASES[0]["input"]["query"]
PORTS = {"all": "1-65535", "common": "22,80,443,8080,8443", "web": "80,443", "443": "443"}


def expect(what, actual, expected):
    if actual != expected:
        raise ValueError("{}: got {}, expected {}".format(what, repr(actual)[:480], repr(expected)[:480]))


def request(case=None):
    src = case or {"profile": "mixed"}
    doc = deepcopy(PROFILES[src["profile"]])
    for path, value in src.get("set", {}).items():
        parts = path.split(".")
        obj = doc
        for key in parts[:-1]:
            obj = obj[int(key)] if isinstance(obj, list) else obj[key]
        obj[parts[-1]] = deepcopy(value)
    if "order" in src:
        rows = {r["id"]: r for r in doc["devices"]}
        doc["devices"] = [rows[k] for k in src["order"]]
    ctx = dict(profiles=doc, mainMode=src.get("mainMode", 7), mainId="1",
               nodes=deepcopy(NODES), presets=deepcopy(PRESETS), rulesetRev="B01",
               capabilities=deepcopy(CAPS[src.get("capabilities", "dual")]), proxyIpv6=True)
    ctx.update(src.get("envelope", {}))
    return ctx


def in_ports(number, text):
    if not text:
        return True
    for section in text.split(","):
        bounds = [int(p) for p in section.split("-")]
        if bounds[0] <= number <= bounds[-1]:
            return True
    return False


def source_matches(source, packet):
    if source["ip"] and ip_address(packet["ip"]) not in ip_network(source["ip"], strict=False):
        return False
    return not source["mac"] or packet["mac"].lower() == source["mac"].lower()


def path(plan, packet, sets=(), service=None):
    """Return owner, inbound, logical rule and outbound for the declared evidence."""
    system = plan["system"]
    family = plan[packet["family"]]
    if service in system["localServices"] or family["bypassSet"] in sets:
        return ("system", None, None, system["bypassAction"])
    if not family["enabled"]:
        return (None, None, None, "bypass")
    row = next(e for e in family["entries"] if source_matches(e["source"], packet))
    owner = None if row["deviceId"] == DEFAULT else row["deviceId"]
    stopped = (owner, None, None, "bypass")
    expect("first source is terminal", row["terminal"], True)
    network, port = packet["network"], packet["port"]
    quic = network == "udp" and port == 443
    action = row["udp443"] if quic else row[network]
    if action == "use_udp":
        action = row["udp"]
    if action == "bypass":
        return stopped
    gate = row["gate"]
    if action in ("redirect_selected", "tproxy_selected"):
        if not in_ports(port, PORTS.get(gate["ports"], gate["custom_ports"])):
            return stopped
    elif action not in ("return_then_filter", "tproxy_all"):
        raise ValueError("unexpected gate " + action)
    ip = packet.get("destIp")
    suffix = family["setSuffix"]
    pool = plan["routing"]["dns"]["static"]
    candidates = ip and any(not e["token"].startswith("geoip:") and e[packet["family"]] and
                            ip_address(ip) in ip_network(e["token"], strict=False) for e in pool)
    for test in row["policy"]:
        if test["set"] == "all" or test["set"] + suffix in sets or (test["set"] == "ondemand" and candidates):
            if not test["forward"]:
                return stopped
            break
    else:
        raise ValueError("unterminated gate")
    if action == "return_then_filter":
        return (owner, None, None, "kernel_reject")
    tag = row["inboundTag"]
    if tag == "redir-in":
        return (owner, tag, None, "proxy" + plan["mainId"])
    tree = next(t for t in plan["routing"]["trees"] if t["inboundTag"] == tag)
    host = packet.get("domain", "")
    if "full:" + host in system["guardDomains"] or "white_domain" in sets:
        return (owner, tag, "system", system["directTag"])
    for rule in tree["entries"]:
        expect("scope", rule["inboundTag"], tag)
        if network not in rule["network"].split(",") or not in_ports(port, rule["port"]):
            continue
        kind = rule["kind"]
        # B01 uses deterministic sample membership, not an inferred DAT result.
        if kind == "domain":
            if not any(d == "full:" + host or (d == "geosite:media" and host == "video.example.org")
                       for d in rule["domain"]):
                continue
        elif kind == "ip":
            if not ip or not any(ip_address(ip) in ip_network(s, strict=False)
                                 for s in rule["ip"] if not s.startswith("geoip:")):
                continue
        elif kind == "blacklist":
            if "black_domain" not in sets:
                continue
        elif kind == "protocol":
            if packet.get("protocol") not in rule["protocol"]:
                continue
        elif kind not in ("any", "pin_main", "default", "implicit_direct"):
            raise ValueError("unknown physical entry")
        return (owner, tag, None if kind == "pin_main" else rule["ruleId"], rule["outboundTag"])
    raise ValueError("no routing fallback")


def frozen_tag(label):
    if label.startswith("内核直连"):
        return "bypass"
    return {"主节点 · 主出口甲": "proxy1", "媒体出口乙": "proxy2", "Xray屏蔽 (reject)": "reject"}[label]


def materialize(binary, work, name, doc, ok=True):
    raw = json.dumps(doc, ensure_ascii=False, separators=(",", ":")).encode()
    file = work / "stored snapshot.json"
    file.write_bytes(raw)
    before = file.stat()
    def run(args, payload):
        proc = subprocess.run([binary, "shunt-plan", *args], cwd=work, input=payload, capture_output=True,
                              env={"HOME": str(work), "TMPDIR": str(work), "LC_ALL": "C"}, timeout=25)
        if proc.returncode != (0 if ok else 1):
            raise ValueError("{} exit {}: {}".format(name, proc.returncode, (proc.stderr or proc.stdout[-640:])[:640]))
        return proc.stdout
    packet = run(["--stdin"], raw)
    expect(name + " input methods", sha256(packet).hexdigest(), sha256(run(["--file", file], b"")).hexdigest())
    after = file.stat()
    expect(name + " untouched", (before.st_ino, before.st_mtime_ns, raw), (after.st_ino, after.st_mtime_ns, file.read_bytes()))
    expect(name + " no extra files", list(work.iterdir()), [file])
    result = json.loads(packet)
    expect(name + " ok", result["ok"], ok)
    expect(name + " errors", bool(result["errors"]), not ok)
    return result


def frozen_cases(call):
    results = {}
    for case in CASES:
        key, src, expected = case["id"], case["input"], case["expected"]
        doc = request(src)
        reject = key in {"V21", "V23", "V26", "V27", "V28", "V29", "V30", "V31", "V32", "V34", "V35", "V38"}
        p = call(key, doc, not reject)
        op = src["op"]
        if op == "cycle":
            original = deepcopy(doc)
            observed = []
            for mode, step in zip(src["modes"], expected["sequence"].split("|")):
                if "deviceId" in src:
                    next(row for row in doc["profiles"]["devices"] if row["id"] == src["deviceId"])["mode"] = mode
                else:
                    doc["mainMode"] = mode
                stage = call(key + "-" + str(mode), doc)
                device, inbound, rule, label, _ = step.split(":")
                # Exercise the conditional forwarding branch with explicit set evidence.
                got = path(stage, src["query"], ("gfwlist",) if mode == 1 else ())
                want = tuple(None if v == "-" else v for v in (device, inbound, rule)) + (frozen_tag(label),)
                if "deviceId" in src:
                    expect(key, got, want)
                    if mode != 7:
                        expect("no sleeping tree", any(t["cardId"] == "tv" for t in stage["routing"]["trees"]), False)
                        expect("no sleeping outbound", "proxy2" in [t["tag"] for t in stage["outbounds"]], False)
                    else:
                        expect("restored plan", stage, p)
                else:
                    # Changing mainMode keeps Mode-7 device cards active; only remaining_xray changes.
                    expect(key, got, ("tv", "in_tv", "tv_media", "proxy2"))
                    expect("active device tree", any(t["cardId"] == "tv" for t in stage["routing"]["trees"]), True)
                    expect("active device outbound", "proxy2" in [t["tag"] for t in stage["outbounds"]], True)
                    if mode == 7:
                        expect("restored plan", stage, p)
                observed.append(got)
            expect(key + " states", len(observed), len(src["modes"]))
            expect(key + " original", doc, original)
            results[key] = observed
        elif op == "target":
            ref = next(r for r in p["references"]["references"] if r["ruleId"] == "tv_media")
            expect(key, [ref["status"], ref["nodeId"] or None, ref["outboundTag"] or None, len(ref["candidates"])],
                   [expected["status"], expected["resolvedId"], expected["candidateTag"], expected["candidates"]])
            expect(key + " blocked", not p["ok"], expected["blocking"])
            results[key] = [ref["status"], ref["active"], ref["outboundTag"]]
        elif reject:
            if key == "V38":
                expect("mac_hint cannot bind", p["errors"][0]["path"], "devices[0].mac")
            if key == "V29":
                expect("future version", p["status"], "future_schema")
            results[key] = p["errors"][0]["code"]
        elif op == "trace":
            q = src["query"]
            wanted = (expected["device"], expected["inbound"], expected["rule"], frozen_tag(expected["outbound"]))
            if key == "V20":
                expect("conditional candidate", expected["certainty"], "conditional")
                expect("no standalone evidence", path(p, q), ("ond", None, None, "bypass"))
                got = path(p, q, ("black_list",))
                results[key] = {"noCandidate": path(p, q), "blacklist": got}
            else:
                got = path(p, q)
                results[key] = got
            expect(key, got, wanted)
        elif key == "V25":
            expect("15 slots", p["ipv4"]["entries"][0]["gate"]["custom_ports"], src["set"]["devices.0.gate.custom_ports"])
            results[key] = "accepted"
        elif op == "expand":
            rules = p["routing"]["trees"][0]["entries"][:2]
            expect("domain/IP OR", [e["kind"] for e in rules], ["domain", "ip"])
            expect("regexp", rules[0]["domain"], [expected["domains"]])
            expect("dual IP", rules[1]["ip"], expected["ips"].split("|"))
            expect("same logical ID", [e["ruleId"] for e in rules], [expected["id"]] * 2)
            expect("outbound tags", [e["outboundTag"] for e in rules], expected["targets"].split("|"))
            results[key] = rules
        else:
            raise ValueError("unhandled " + key)
    expect("frozen IDs", list(results), ["V%02d" % i for i in range(1, 39)])
    return results


def paired_cases(call):
    # Keep B01's manually authored controls separate from actual B05 exports.
    # B02 established exactly which old controls lack the required slot key.
    pairs = json.loads((FIX / "pairs/cases.json").read_bytes())
    profiles = json.loads((FIX / "catalog/paired-profiles.json").read_bytes())
    old = {x["id"]: x for x in json.loads((FIX / "legacy-dbus/cases.json").read_bytes())}
    results = {}
    for pair in pairs:
        key, src = pair["id"], pair["input"]
        legacy = old[src["legacy"]]
        doc = request()
        doc["mainMode"] = int(legacy["dbus"]["ss_basic_mode"])
        doc["profiles"] = deepcopy(profiles[src["profile"]])
        for node in doc["nodes"]:
            node["identity"] = {"1": "main", "3": "new", "7": "old"}.get(node["id"], node["identity"])
        missing = [d for d in doc["profiles"]["devices"] if "port_slot" not in d]
        if missing:
            refused = call(key + "-raw", doc, False)
            expect(key + " original slot", refused["errors"][0]["path"], "devices[0].port_slot")
            for device in missing:
                device["port_slot"] = None
        plan = call(key, doc)
        q = legacy["query"]
        obs = path(plan, dict(q, family="ipv" + str(q["family"])), q["sets"])
        device, inbound, rule, outbound = obs
        if rule == "__default__" or inbound == "redir-in":
            rule = "fss_default"
        result = dict(device=device or "default", inbound=inbound, rule=rule,
                      outbound={"bypass": "direct", "kernel_reject": "reject"}.get(outbound, outbound))
        prior = legacy["expected"]
        previous = dict(device=prior["device_id"], inbound=prior["inbound"],
                        rule=prior["logical_rule_id"], outbound=prior["outbound"])
        result["changes"] = ",".join(k for k in sorted(previous) if previous[k] != result[k])
        expect(key, result, {k: pair["expected"][k] for k in result})
        results[key] = dict(result, supplemented_slot=bool(missing))
    expect("all pairs", len(results), 18)
    expect("B02 slot controls", sum(v["supplemented_slot"] for v in results.values()), 8)
    return results


def decision_table(call):
    rows = {}
    def check(key, plan, packet, want, sets=(), service=None):
        got = path(plan, packet, sets, service)
        expect(key, got, want)
        rows.setdefault(key.split("/")[0], []).append({"case": key, "path": got})
    base = request()
    p = call("system", base)
    for svc in ("api", "socks", "dns", "probe"):
        check("R1/" + svc, p, TV, ("system", None, None, "return"), service=svc)
    for family, exempt in (("ipv4", "ignlist"), ("ipv6", "ignlist6")):
        check("R1/" + family, p, dict(TV, family=family), ("system", None, None, "return"), (exempt,))
    check("R1/204", p, dict(TV, domain="connectivitycheck.platform.hicloud.com"),
          ("tv", "in_tv", "system", "direct"))
    check("R1/whitelist", p, TV, ("tv", "in_tv", "system", "direct"), ("white_domain",))

    reversed_doc = deepcopy(base)
    reversed_doc["profiles"]["devices"][:2] = reversed(reversed_doc["profiles"]["devices"][:2])
    first_direct = call("direct-network-first", reversed_doc)
    for net, port in (("tcp", 443), ("udp", 3478), ("udp", 443)):
        check("R2/" + net + str(port), first_direct, dict(TV, network=net, port=port),
              ("lan", None, None, "bypass"), ("black_list",))

    gate = deepcopy(base)
    gate["profiles"]["default_acl_mode"] = "follow"
    gate["profiles"]["default_gate"].update(ports="all", quic_block=True)
    gate["profiles"]["devices"][0]["gate"].update(udp=False, quic_block=True)
    restricted = call("restricted", gate)
    for net, port in (("tcp", 22), ("udp", 3478)):
        check("R3/" + net, restricted, dict(TV, network=net, port=port),
              ("tv", None, None, "bypass"), ("black_list",))
    quic = dict(TV, network="udp")
    check("R3/force", restricted, quic, ("tv", None, None, "kernel_reject"))
    check("R3/white", restricted, quic, ("tv", None, None, "bypass"), ("white_list", "black_list"))
    gate["profiles"]["devices"][0]["gate"]["quic_block"] = False
    check("R3/independent", call("independent", gate), quic, ("tv", None, None, "bypass"))
    no_candidate = request(CASES[19]["input"])
    check("R3/no-demand", call("no-demand", no_candidate), CASES[19]["input"]["query"],
          ("ond", None, None, "bypass"))

    shared = request({"profile": "shared"})
    old = CASES[11]["input"]["query"]
    for default in (0, "follow"):
        shared["profiles"]["default_acl_mode"] = default
        check("R4/" + str(default), call("legacy-follower", shared), old,
              ("follow", "tproxy-in", "via", "proxy2"))
    pinned = request(CASES[12]["input"])
    pin_plan = call("pin", pinned)
    check("R5/main7", pin_plan, old, ("follow", "direct-main-in", None, "proxy1"))
    expect("no unused shared tree", [l["port"] for l in pin_plan["listeners"]], [3335])
    check("R5/main5", call("normal-core", dict(pinned, mainMode=5)), old, ("follow", "redir-in", None, "proxy1"))
    check("R6/active", p, TV, ("tv", "in_tv", "tv_media", "proxy2"))
    # Under all-mode Xray cards, TV remains active under Mode 2!
    check("R6/active-mode2", call("mode2-active", dict(base, mainMode=2)), TV, ("tv", "in_tv", "tv_media", "proxy2"))
    check("R6/reordered-v6", first_direct, dict(TV, family="ipv6", ip="2001:db8::1"),
          ("tv", "in_tv", "tv_media", "proxy2"))

    empty = request(CASES[10]["input"])
    for mode in (1, 2, 3, 5, 6, 7):
        case = deepcopy(empty)
        case["mainMode"] = mode
        check("R7/" + str(mode), call("empty-direct", case), TV, (None, None, None, "bypass"))
        case["profiles"]["default_acl_mode"] = "follow"
        follow = call("empty-follow", case)
        check("R8/" + str(mode), follow, TV, (None, "tproxy-in" if mode == 7 else "redir-in",
              "__default__" if mode == 7 else None, "proxy1"), ("gfwlist",) if mode == 1 else ())
    check("R7/follower-alone", call("follow-only", request({"profile": "shared"})), TV, (None, None, None, "bypass"))

    split = deepcopy(base)
    rule = split["profiles"]["devices"][0]["rules"][0]
    rule.update(match_type="custom", custom_domains=["full:video.example.org"], custom_ips=["203.0.113.0/24"],
                preset_id="", network="tcp", port="443")
    expanded = call("split", split)
    tree = expanded["routing"]["trees"][0]
    expect("R9 split", [e["kind"] for e in tree["entries"][:2]], ["domain", "ip"])
    for e in tree["entries"][:2]:
        expect("R9 scope", [e[k] for k in ("network", "port", "outboundTag", "ruleId", "inboundTag")],
               ["tcp", "443", "proxy2", "tv_media", "in_tv"])
    check("R9/domain", expanded, TV, ("tv", "in_tv", "tv_media", "proxy2"))
    check("R9/IP", expanded, dict(TV, domain="", destIp="203.0.113.8"), ("tv", "in_tv", "tv_media", "proxy2"))
    check("R9/after", expanded, TV, ("tv", "in_tv", "tv_media", "proxy2"), ("black_list", "black_domain"))
    split["profiles"]["blacklist_policy"] = "legacy_before_user_rules"
    legacy = call("legacy-black", split)
    check("R9/before", legacy, TV, ("tv", "in_tv", "__blacklist__", "proxy1"), ("black_list", "black_domain"))
    check("R9/dns-only", legacy, TV, ("tv", "in_tv", "tv_media", "proxy2"), ("black_list",))

    sleeping = request()
    sleeping["nodes"][1]["type"] = 9
    sleeping["profiles"]["devices"][0]["gate"]["ingress_mode"] = "on_demand"
    active = call("wake", sleeping)
    expect("active helper", [s["nodeId"] for s in active["sidecars"]], ["2"])
    expect("active token", active["routing"]["dns"]["dynamic"][0]["token"], "geosite:media")
    for what in ("mode", "device", "rule"):
        item = deepcopy(sleeping)
        card = item["profiles"]["devices"][0]
        if what == "mode":
            card["mode"] = 2
        if what == "device":
            card["enabled"] = False
        if what == "rule":
            card["rules"][0]["enabled"] = False
        hidden = call("sleep-" + what, item)
        expect("sleeping helpers", hidden["sidecars"], [])
        expect("sleeping candidates", hidden["routing"]["dns"]["dynamic"], [])
        ref = next(r for r in hidden["references"]["references"] if r["ruleId"] == "tv_media")
        expect("still referenced", [ref["active"], ref["identity"]], [False, "media-b"])
        expect("listener ownership", "in_tv" in [l["inboundTag"] for l in hidden["listeners"]], what == "rule")
        rows.setdefault("R10", []).append({"case": what, "kept": ref["ruleId"], "active": False})
    expect("wake same inputs", call("wake-again", sleeping), active)
    expect("coverage", list(rows), ["R%d" % i for i in range(1, 11)])
    return rows


def boundaries(call):
    base = request()
    p = base["profiles"]
    tv, _, nas = p["devices"]
    nas["mode"] = 7
    tv["port_slot"] = None
    def ports(result):
        return {l["inboundTag"]: l["port"] for l in result["listeners"]}
    def slots(result):
        return {slot["deviceId"]: slot["port"] for slot in result["slots"]}
    one = call("no-prior-slots", base)
    initial = slots(one)
    expect("ID allocation", initial, {"nas": 3341, "tv": 3342})
    p["devices"].reverse()
    tv["name"] = "renamed"
    second = call("slot-order", base)
    expect("order-independent", slots(second), initial)
    expect("physical tags stable", {e["ruleTag"] for t in one["routing"]["trees"] for e in t["entries"]},
           {e["ruleTag"] for t in second["routing"]["trees"] for e in t["entries"]})
    base.update(slots=initial)
    nas["enabled"] = False
    expect("disabled reservation", ports(call("pause", base)), {"in_tv": 3342})
    alt = call("new-slot", dict(base, occupiedPorts=[3342]))
    expect("conflict skips reserved", ports(alt), {"in_tv": 3343})
    expect("one assignment warning", [i["deviceId"] for i in alt["warnings"] if i["code"] == "slot_reassigned"], ["tv"])
    nas["enabled"] = True
    expect("reactivate original", slots(call("restore-slot", base)), initial)
    tests = []
    def refused(name, doc, code):
        result = call(name, doc, False)
        if code not in [issue["code"] for issue in result["errors"]]:
            raise ValueError(name + ": " + repr(result["errors"]))
        tests.append(name)
    refused("exhausted", dict(base, occupiedPorts=list(range(3341, 3400))), "slot_exhausted")
    refused("duplicate-slot", dict(base, slots={"nas": 3341, "tv": 3341}), "invalid_slots")
    refused("invalid-slot", dict(base, slots={"tv": 3335}), "invalid_slots")
    refused("bad-occupied", dict(base, occupiedPorts=[0]), "invalid_slots")
    refused("busy-main", dict(request(), occupiedPorts=[3335]), "listener_busy")
    refused("busy-shared", dict(request({"profile": "shared"}), occupiedPorts=[3333]), "listener_busy")
    refused("no-tproxy4", dict(base, capabilities=dict(CAPS["dual"], tproxyV4=False)), "udp_route_unavailable")
    refused("no-routing4", dict(base, capabilities=dict(CAPS["dual"], policyRoutingV4=False)), "udp_route_unavailable")
    refused("unknown-option", dict(base, output="forbidden"), "invalid_context")
    refused("bad-limit", dict(base, limits={"maxRules": "1"}), "invalid_context")
    refused("bad-mode", dict(base, mainMode=0), "invalid_context")
    bad = request()
    bad["profiles"]["devices"][0]["rules"][0]["id"] = "__blacklist__"
    refused("synthetic-id-reserved", bad, "reserved_id")
    refused("invalid-dns-type", dict(base, capabilities=dict(CAPS["dual"], dnsPlan=list(b"chinadns-ng"))), "invalid_context")
    bad = request()
    bad["limits"] = {"maxRules": 0, "maxPhysicalRules": 0}
    bad["capabilities"]["dnsGroupsUsed"] = 20
    bad["profiles"]["devices"][0]["gate"]["ingress_mode"] = "on_demand"
    bad["profiles"]["devices"][0]["rules"][0]["target"]["identity"] = "missing"
    blocked = call("unresolved-resource-accounting", bad, False)
    expect("no partial routing", (blocked["routingCompiled"], blocked["routing"]["trees"]), (False, []))
    expect("known lower bounds", [blocked["resources"][k] for k in
           ("lowerBound", "logicalRules", "physicalRules", "dnsGroups")], [True, 1, 1, 21])
    expect("quota issues still visible", sorted(e["field"] for e in blocked["errors"] if e["code"] == "quota_exceeded"),
           ["dnsGroupsMax", "maxPhysicalRules", "maxRules"])
    tests.append("unresolved-resource-accounting")
    return {"original": initial, "conflictTrial": slots(alt), "rejected": tests}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    binary = args.binary.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="fss-b06-matrix-", dir="/tmp") as scratch:
        invocations = []
        def call(*params):
            invocations.append(params[0])
            return materialize(binary, Path(scratch), *params)
        frozen = frozen_cases(call)
        paired = paired_cases(call)
        evidence = decision_table(call)
        limits = boundaries(call)
        examples = {"C1": ["V01","V02","V03","V04"], "C2": ["V05","V06","V36"],
                    "C3": ["V07"], "C4": ["V08","V09","V10","V11"], "C5": ["V12","V13"], "C6": ["V19","V20"]}
        report = dict(suite="B06-matrix", baseline=frozen, pairs=paired, decisions=evidence,
                      examples=examples, boundaries=limits, invocations=len(invocations) * 2)
    print(json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
