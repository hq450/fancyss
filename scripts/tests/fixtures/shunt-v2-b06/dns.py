#!/usr/bin/env python3
"""Cross-target B06 route and DNS evidence. No resolver or network access.

python3 -BS dns.py /path/to/node-tool

Expected selectors come from the shipped site/ip arrays or the literal cases
below. This tests planning, not DAT expansion, traffic flow or DNS cache fills.
"""
import argparse
from base64 import b64encode
from copy import deepcopy
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[4]
SHARED = "remaining_xray"


def canonical(v):
    return json.dumps(v, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode()


def check(label, got, expected):
    if canonical(got) != canonical(expected):
        raise ValueError("{}: got {!r}, expected {!r}".format(label, str(got)[:400], str(expected)[:400]))


def assets():
    files = {}
    for path in ("dat/geosite.dat", "dat/geoip.dat", "meta/presets.json",
                 "meta/rule_counts.json", "meta/assets.json"):
        live = (ROOT / "rules_ng2" / path).read_bytes()
        if not live or live != (ROOT / "fancyss/ss/rules_ng2" / path).read_bytes():
            raise ValueError("package copy differs: " + path)
        files[path] = sha256(live).hexdigest()
    return files, json.loads((ROOT / "rules_ng2/meta/presets.json").read_bytes())


def rule(key, kind="custom", target="main", **conditions):
    target = dict(kind=target) if isinstance(target, str) else target
    item = dict(id=key, name="same label", enabled=True, target=target, match_type=kind,
                network="tcp,udp", port="", custom_domains=[], custom_ips=[], protocol=[])
    item.update(conditions)
    return item


def gate(ingress="on_demand"):
    return dict(ingress_mode=ingress, ports="all", custom_ports="", udp=True,
                quic_block=False, legacy_udp_port_coupling=False)


def tree(rules):
    return dict(rules=rules, default_target=dict(kind="block"), outbound_order=[],
                global_ack=False, global_ack_digest="")


def device(key, n, rules, *, mode=7, ingress="on_demand", dual=True, policy="pin_main"):
    return dict(tree(rules), id=key, name="same label", enabled=True, mode=mode, port_slot=None,
                match_mode="mac" if dual else "ip", ipv6_mode="mac" if dual else "skip",
                mac="02:00:00:00:00:{:02x}".format(n) if dual else "",
                ip="" if dual else "192.0.2." + str(n), gate=gate(ingress), outbound_policy=policy)


def request(cards, shared=None):
    profiles = dict(version=2, rev=41, updated_at=0, devices=cards, default_acl_mode=0,
                    default_gate=gate(), remaining_xray=tree(shared or []),
                    blacklist_policy="after_user_rules")
    caps = dict(ipv6Ready=True, ipv6Deferred=False, xtMacV4=True, xtMacV6=True,
                ipsetV6=True, dnsPlan="chinadns-ng", dnsGroupsUsed=19, dnsGroupsMax=20,
                isLite=False, supportedSidecars=["ssr", "anytls", "tuic"], unsupportedProtocols=["naive"])
    return dict(profiles=profiles, mainId="1", mainMode=7, proxyIpv6=True,
                capabilities=caps, customPresets=[], presets=[],
                nodes=[dict(id="1", type=4, identity="main"), dict(id="2", type=4, identity="other")])


def by_key(rows, key="token"):
    result = {row[key]: row for row in rows}
    check("no duplicate " + key, len(result), len(rows))
    return result


def custom(text):
    return b64encode(text.encode()).decode()


def preset_checks(run, presets):
    check("built-in count", len(by_key(presets, "id")), 40)
    items = [rule("p_" + p["id"], "preset", preset_id=p["id"]) for p in presets]
    items += [rule("mine", "preset", preset_id="local_set")]
    doc = request([device("all_sets", 1, items)])
    doc["presets"] = presets
    doc["customPresets"] = [dict(
        id="local_set", customPreset=True,
        domain_b64=custom("DOMAIN,Only.Example\nDOMAIN-SUFFIX,*.Sub.Example\nDOMAIN-KEYWORD,Text\n"),
        ip_b64=custom("ip-cidr:192.0.2.0/24\n192.0.2.0/24\n2001:DB8::/32\n"))]
    plan = run("all_presets", doc)
    expected = []
    for p in presets:
        for field, prefix, kind in (("site", "geosite:", "domain"), ("ip", "geoip:", "ip")):
            if p[field]:
                expected.append(("p_" + p["id"], kind, [prefix + token for token in p[field]]))
    expected += [("mine", "domain", ["full:only.example", "domain:sub.example", "keyword:text"]),
                 ("mine", "ip", ["192.0.2.0/24", "2001:db8::/32"])]
    entries = plan["routing"]["trees"][0]["entries"]
    check("preset expansion and OR order",
          [(e["ruleId"], e["kind"], e[e["kind"]]) for e in entries[:-2]], expected)
    check("logical rules", plan["resources"]["logicalRules"], len(items))
    check("physical rules", plan["resources"]["physicalRules"], len(expected))
    dns = plan["routing"]["dns"]
    for kind, fields in (("domain", ("ordinary", "dynamic")), ("ip", ("static",))):
        want = {}
        for rid, typ, tokens in expected:
            if typ != kind:
                continue
            for token in tokens:
                if not token.startswith("keyword:"):
                    want.setdefault(token, []).append(dict(cardId="all_sets", ruleId=rid, ipv6=True))
        for field in fields:
            check(field, {k: v["sources"] for k, v in by_key(dns[field]).items()}, want)
    check("custom keyword", [(u["ruleId"], u["reason"]) for u in dns["unprojectable"]], [("mine", "keyword")])
    over = run("physical_limit", dict(doc, limits={"maxPhysicalRules": len(expected)-1}), "quota_exceeded")
    check("no rule truncation", over["routing"], plan["routing"])
    collision = deepcopy(doc)
    collision["customPresets"][0]["id"] = presets[0]["id"]
    collision["profiles"]["devices"][0]["rules"].pop()
    bad = run("ambiguous_preset", collision, "unresolved_preset")
    check("unresolved input cannot produce partial rules", [bad["routingCompiled"], bad["routing"]["trees"]], [False, []])
    return dict(builtin=len(presets), logical=len(items), physical=len(expected),
                geosite=sum(len(p["site"]) for p in presets), geoip=sum(len(p["ip"]) for p in presets))


def mixed_request():
    fixed = dict(kind="node", node_id="2", identity="other")
    one = device("a_b", 1, [
        rule("c", target=fixed, port="80, 443",
             custom_domains=["Full.Invalid", "full:one.example", "regexp:^a[0-9]{1,3}\\.test$", "keyword:word"],
             custom_ips=["8.8.8.8/32", "2001:db8::/32"]),
        rule("local", target="direct", custom_domains=["local.example"], custom_ips=["192.0.2.0/24"]),
        rule("off", target="block", enabled=False, custom_domains=["never.example"]),
    ], dual=False)
    two = device("a", 2, [
        rule("b_c", target="block", custom_domains=["full:ONE.example", "full:one.example", "denied.test"],
             custom_ips=["8.8.8.8/32", "2001:db8:1::/48"]),
        rule("bt", "protocol", "block", protocol=["bittorrent"]),
    ])
    plain = device("regular", 3, [rule("ordinary", custom_domains=["proxy.example"])], ingress="chnroute")
    dormant = [rule("sleep", custom_domains=["never.example"])]
    follower = device("old", 4, dormant, mode=5, policy="follow_shunt")
    pinned = device("pin", 5, [], mode=1)
    return request([one, two, plain, follower, pinned], [rule("shared", custom_domains=["shared.example"])])


def tags(plan):
    entries = [e for t in plan["routing"]["trees"] for e in t["entries"]]
    return {k: (e["cardId"], e["ruleId"], e["kind"], e["outboundTag"])
            for k, e in by_key(entries, "ruleTag").items()}


def mixed_checks(run):
    doc = mixed_request()
    base = run("mixed", doc)
    routing = base["routing"]
    dns = routing["dns"]
    trees = by_key(routing["trees"], "cardId")
    ordinary = by_key(dns["ordinary"])
    dynamic = by_key(dns["dynamic"])
    fixed = by_key(dns["static"])
    check("ordinary only includes proxy targets", sorted(ordinary),
          ["domain:full.invalid", "domain:proxy.example", "domain:shared.example", "full:one.example"])
    check("dynamic excludes old-only and pure ordinary trees", sorted(dynamic),
          ["domain:denied.test", "domain:full.invalid", "full:one.example"])
    check("static", sorted(fixed), ["2001:db8:1::/48", "2001:db8::/32", "8.8.8.8/32"])
    check("legacy owners", trees[SHARED]["owners"], ["old"])
    check("shared tree has no entrance", trees[SHARED]["exposesGate"], False)
    check("shared fallback", trees[SHARED]["entries"][-1]["kind"], "implicit_direct")
    check("on-demand entrance list", dns["contributors"], ["a_b", "a"])
    check("only protocol or nonfinite", [u["reason"] for u in dns["unprojectable"]], ["regexp", "keyword", "protocol"])
    check("shared pool warning", {"conditional_ondemand", "shared_ondemand_pool"} <=
          {w["code"] for w in base["warnings"]}, True)
    origins = [dict(cardId="a_b", ruleId="c", ipv6=False), dict(cardId="a", ruleId="b_c", ipv6=True)]
    for token in (fixed["8.8.8.8/32"], dynamic["full:one.example"]):
        check("source retention", token["sources"], origins)
    check("single-origin dynamic v6 consumer", dynamic["domain:full.invalid"]["ipv6"], True)
    check("no AAAA filtering when shared pool is dual-stack", dns["filterOnDemandAAAA"], False)
    check("IPv4 literal", fixed["8.8.8.8/32"]["ipv6"], False)
    check("IPv6 literal", fixed["2001:db8::/32"]["ipv4"], False)
    check("set families and timeouts",
          sorted([s["name"], s["family"], s["timeoutSec"]] for s in dns["sets"]),
          [["shunt_od_dyn", 4, 86400], ["shunt_od_dyn6", 6, 86400],
           ["shunt_od_static", 4, 0], ["shunt_od_static6", 6, 0]])
    check("adjacent OR", [(e["kind"], e["network"], e["port"], e["outboundTag"])
          for e in trees["a_b"]["entries"][:2]], [(k, "tcp,udp", "80,443", "proxy2") for k in ("domain", "ip")])
    check("regexp intact", trees["a_b"]["entries"][0]["domain"][2], "regexp:^a[0-9]{1,3}\\.test$")
    check("pin bypass", trees["__main__"]["entries"][0]["kind"], "pin_main")
    baseline = tags(base)
    swapped = deepcopy(doc)
    swapped["profiles"]["devices"].reverse()
    check("stable tags after reordering", tags(run("reverse_order", swapped)), baseline)
    # Mode 2 with no active Mode-7 cards (all paused) has empty trees and DNS.
    pure_m2 = deepcopy(doc)
    pure_m2["mainMode"] = 2
    for c in pure_m2["profiles"]["devices"]:
        if c["mode"] == 7:
            c["enabled"] = False
    no_shunt = run("main_2_pure", pure_m2)
    check("suspended", no_shunt["routing"]["trees"], [])
    check("suspended DNS", no_shunt["routing"]["dns"], empty_dns())
    check("same plan on return to 7", run("main_7_again", doc), base)
    paused = deepcopy(doc)
    cards = paused["profiles"]["devices"]
    cards[1]["enabled"] = False
    only4 = run("pause_dual", paused)["routing"]["dns"]
    check("remaining owner", by_key(only4["dynamic"])["full:one.example"]["sources"], origins[:1])
    check("no remaining v6 consumer", [s["family"] for s in only4["sets"]], [4, 4])
    check("scope AAAA to remaining v4-only pool", only4["filterOnDemandAAAA"], True)
    check("no IPv6 literals without a consumer", list(by_key(only4["static"])), ["8.8.8.8/32"])
    cards[0]["enabled"] = False
    last = run("pause_last", paused)["routing"]["dns"]
    check("last contribution removed", dict(last, ordinary=[]), empty_dns())
    check("active ordinary domains survive", sorted(by_key(last["ordinary"])), ["domain:proxy.example", "domain:shared.example"])
    return doc, base


def empty_dns():
    return dict(ordinary=[], dynamic=[], static=[], unprojectable=[], contributors=[], sets=[],
                additionalGroups=0, filterOnDemandAAAA=False)


def families_and_groups(run, doc, base):
    for field, reason in (("proxyIpv6", "disabled"), ("ipv6Ready", "wan_not_ready"),
                          ("ipv6Deferred", "deferred"), ("ipsetV6", "ipset6_unavailable"),
                          ("ip6tables", "ip6tables_unavailable"), ("policyRoutingV6", "policy_routing6_unavailable"),
                          ("tproxyV6", "tproxy6_unavailable")):
        item = deepcopy(doc)
        (item if field == "proxyIpv6" else item["capabilities"])[field] = field == "ipv6Deferred"
        plan = run(reason, item)
        check("AAAA policy", [plan["ipv6"]["reason"], plan["dnsFilterAAAA"]], [reason, True])
        dns = plan["routing"]["dns"]
        check("group AAAA filtering", dns["filterOnDemandAAAA"], True)
        check("IPv4 only", [s["family"] for s in dns["sets"]], [4, 4])
        check("no AAAA filling", any(t["ipv6"] for field in ("ordinary", "dynamic", "static")
              for t in dns[field]), False)
        check("IPv6 literal exclusion", list(by_key(dns["static"])), ["8.8.8.8/32"])
    missing = deepcopy(doc)
    missing["capabilities"]["xtMacV6"] = False
    plan = run("no_mac6", missing)
    check("global IPv6 stays available", [plan["ipv6"]["enabled"], plan["dnsFilterAAAA"]], [True, False])
    check("no active IPv6 OD entrance", [s["family"] for s in plan["routing"]["dns"]["sets"]], [4, 4])
    check("only ondemand filters AAAA", plan["routing"]["dns"]["filterOnDemandAAAA"], True)
    missing["profiles"]["default_acl_mode"] = "follow"
    follow = run("default_only_v6", missing)
    dns = follow["routing"]["dns"]
    check("IPv6 default is independent from xt_mac", by_key(dns["dynamic"])["domain:shared.example"]["ipv6"], True)
    check("default accepts AAAA", dns["filterOnDemandAAAA"], False)
    check("consumer set", dns["contributors"], ["a_b", "a", SHARED])
    check("default can consume shared candidate", by_key(dns["dynamic"])["domain:full.invalid"]["ipv6"], True)

    def quota(plan):
        return [plan["resources"][k] for k in ("dnsGroupsAdded", "dnsGroups", "dnsGroupsLimit")]

    check("ChinaDNS-NG at capacity", quota(base), [1, 20, 20])
    high = deepcopy(doc)
    high["capabilities"].update(dnsGroupsUsed=20, dnsGroupsMax=30)
    over = run("chinadns_full", high, "quota_exceeded")
    check("ChinaDNS-NG hard limit", quota(over), [1, 21, 20])
    check("scope of limit", [e["field"] for e in over["errors"]], ["dnsGroupsMax"])
    high["capabilities"]["dnsPlan"] = "smartdns"
    smart = run("smartdns", high)
    check("SmartDNS uses no custom ChinaDNS-NG groups", quota(smart), [0, 20, None])
    check("same projection", smart["routing"]["dns"], base["routing"]["dns"])


def ipv6_only_diagnostics(run):
    # Missing xt_mac on IPv4 blocks apply. The diagnostic plan must still
    # distinguish traffic the MAC card can receive over IPv6 from IPv4.
    doc = request([device("v6", 4, [rule("both", custom_domains=["one.example"],
                  custom_ips=["8.8.8.8/32", "2001:db8::/32", "geoip:cn"])])])
    doc["capabilities"]["xtMacV4"] = False
    plan = run("blocked_v6_only", doc, "xt_mac_v4")
    t, = plan["routing"]["trees"]
    check("v6-only tree", [t["ipv4"], t["ipv6"]], [False, True])
    dns = plan["routing"]["dns"]
    check("set families", [s["family"] for s in dns["sets"]], [6, 6])
    check("IPv4 literal omitted", list(by_key(dns["static"])), ["2001:db8::/32", "geoip:cn"])
    check("IPv4 diagnostic", [i["reason"] for i in dns["unprojectable"]], ["ipv4_inactive"])
    for token in dns["ordinary"] + dns["dynamic"] + dns["static"]:
        check("no IPv4 candidates", [token["ipv4"], token["ipv6"]], [False, True])
    check("v6-only allows AAAA", dns["filterOnDemandAAAA"], False)
    doc["profiles"]["devices"].append(device("v4", 5, [], dual=False))
    dns = run("blocked_shared_dual", doc, "xt_mac_v4")["routing"]["dns"]
    check("v4-only other consumer restores IPv4", list(by_key(dns["static"])),
          ["8.8.8.8/32", "2001:db8::/32", "geoip:cn"])
    check("ordinary vs shared IPv4", [dns[k][0]["ipv4"] for k in ("ordinary", "dynamic")], [False, True])
    doc["capabilities"]["xtMacV6"] = False
    unavailable = run("blocked_no_family", doc, "xt_mac_v4")
    check("unavailable card excluded", unavailable["routing"]["dns"]["contributors"], ["v4"])
    check("no leaked conditions", unavailable["routing"]["logicalRules"], 0)


def c6(run):
    broad = rule("all_udp", "any", "block", port="3000", network="udp")
    fixed = rule("static_ip", custom_ips=["8.8.8.8/32"])
    doc = request([device("c6", 1, [broad, fixed])])
    doc["capabilities"]["dnsGroupsUsed"] = 20
    plan = run("C6", doc)
    dns = plan["routing"]["dns"]
    check("static pool only", [t["token"] for t in dns["static"]], ["8.8.8.8/32"])
    check("no DNS group needed", [dns["dynamic"], plan["resources"]["dnsGroupsAdded"]], [[], 0])
    check("static candidates do not filter AAAA", dns["filterOnDemandAAAA"], False)
    check("C6 broad rule takes priority", [(e["ruleId"], e["network"], e["port"], e["outboundTag"])
          for e in plan["routing"]["trees"][0]["entries"][:2]],
          [("all_udp", "udp", "3000", "reject"), ("static_ip", "tcp,udp", "", "proxy1")])
    doc["profiles"]["devices"][0]["rules"].pop()
    solo = run("C6_sole_broad_rule", doc)["routing"]["dns"]
    check("broad condition cannot attract packets", solo["dynamic"] + solo["static"], [])
    check("no unqualified guarantee", [(e["ruleId"], e["reason"]) for e in solo["unprojectable"]], [("all_udp", "any")])


def main():
    arg = argparse.ArgumentParser(description=__doc__)
    arg.add_argument("binary", type=Path)
    binary = arg.parse_args().binary.resolve(strict=True)
    files, presets = assets()
    fingerprints = {}
    with tempfile.TemporaryDirectory(prefix="shunt-b06-dns-") as work:
        def run(name, doc, error=None):
            if name in fingerprints:
                raise ValueError("repeated case: " + name)
            revision = canonical(dict(files=files, customPresets=doc["customPresets"]))
            payload = canonical(dict(doc, rulesetRev="sha256:" + sha256(revision).hexdigest()))
            child = subprocess.run([binary, "shunt-plan", "--stdin"], input=payload, cwd=work, timeout=30,
                                   env={"PATH": "/usr/bin:/bin", "HOME": work, "LC_ALL": "C"},
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if child.returncode != int(bool(error)) or child.stderr:
                raise ValueError("{} rc={} {!r}".format(name, child.returncode, (child.stderr or child.stdout)[-500:]))
            check("no persistent output", os.listdir(work), [])
            plan = json.loads(child.stdout)
            check(name + " status", plan["ok"], not error)
            if error:
                check(name + " failure", error in [e["code"] for e in plan["errors"]], True)
            fingerprints[name] = sha256(canonical(plan)).hexdigest()
            return plan

        counts = preset_checks(run, presets)
        doc, base = mixed_checks(run)
        families_and_groups(run, doc, base)
        ipv6_only_diagnostics(run)
        c6(run)
    print(canonical(dict(suite="B06-dns", cases=len(fingerprints), presets=counts,
                         results_sha256=sha256(canonical(fingerprints)).hexdigest())).decode())


if __name__ == "__main__":
    main()
