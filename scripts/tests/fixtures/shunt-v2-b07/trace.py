#!/usr/bin/env python3
"""CLI checks for the B07 offline packet simulator, without running any service.

python3 -BS trace.py /path/to/node-tool

The B01 snapshots and query shapes are reused. Sets, target IPs and DAT
membership below are explicit test evidence, never inferred from samples.
"""
import argparse
from collections import Counter
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import runpy
import subprocess
import tempfile


M = runpy.run_path(str(Path(__file__).resolve().parents[1] / "shunt-v2-b06/matrix.py"))
expect, request, cases = M["expect"], M["request"], M["CASES"]
EMPTY_LISTS = dict(whiteDomains=[], whiteCidrs=[], blackDomains=[], blackCidrs=[])
TV = dict(M["TV"], destIp="198.51.100.10", sniffed=True, sets=[], dat=["geosite:media"], xrayLists=EMPTY_LISTS)
TV6 = dict(TV, family="ipv6", ip="2001:db8:3::22", destIp="2001:db8:1::1")
DEFAULT = "remaining_xray"


def payload(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


class Suite:
    def __init__(self, binary, work):
        self.binary = binary
        self.work = work
        self.records = {}
        self.counts = Counter()

    def run(self, label, doc, queries, error=None, running=None):
        if label in self.records:
            raise ValueError("duplicate case " + label)
        if running is None:
            command = "shunt-trace"
            data = payload(dict(snapshot=doc, queries=queries))
        else:
            command = "shunt-preview"
            data = payload(dict(baseRev=running["profiles"]["rev"], running=running, candidate=doc, queries=queries))

        def invoke(args, stdin):
            proc = subprocess.run([self.binary, command, *args], input=stdin, cwd=self.work,
                                  env={"HOME": str(self.work), "LC_ALL": "C", "PATH": "/usr/bin:/bin"},
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
            if proc.returncode != int(bool(error)) or proc.stderr:
                raise ValueError("{} rc={} {!r}".format(label, proc.returncode, (proc.stderr or proc.stdout)[-500:]))
            return proc.stdout

        raw = invoke(["--stdin"], data)
        if label == "source":
            path = self.work / "trace input.json"
            path.write_bytes(data)
            before = path.stat()
            expect("file/stdin", invoke(["--file", path], b""), raw)
            expect("input preserved", (path.read_bytes(), path.stat().st_mtime_ns), (data, before.st_mtime_ns))
            path.unlink()
        expect("no files from CLI", list(self.work.iterdir()), [])
        result = json.loads(raw)
        expect(label + " status", result["ok"], not error)
        if error:
            expect(label, error in [e["code"] for e in result["errors"]], True)
            if running is not None:
                expect("blocked preview has no confirmation", result["confirmation"], None)
                which = "runningPlan" if error == "running_blocked" else "candidatePlan"
                expect("invalid chain in blocked side", "invalid_chain" in [e["code"] for e in result[which]["errors"]], True)
        traces = result.get("traces", [])
        self.records[label] = traces if not error else [error, traces]
        return traces

    def check(self, label, doc, *cases_, error=None):
        traces = self.run(label, doc, [q for q, _ in cases_], error)
        expect(label + " count", len(traces), len(cases_))
        for i, (trace, (_, fields)) in enumerate(zip(traces, cases_)):
            key = "{}[{}]".format(label, i)
            for name, value in fields.items():
                expect(key + "/" + name, trace[name], value)
            level = trace["certainty"]
            self.counts[level] += 1
            if level != "certain":
                expect(key + " uncertainty note", bool(trace["notes"]), True)
            else:
                expect(key + " decision path", bool(trace["steps"]), True)
            if trace["ruleId"]:
                expect(key + " rule origin", bool(trace["ruleTag"]) or level == "conditional", True)


def want(device, target="direct", inbound="", rule="", level="certain", kernel=None):
    action = target if target in ("direct", "reject") else ("proxy" if target else "unknown")
    return dict(deviceId=device, inboundTag=inbound, ruleId=rule, action=action, outboundTag=target,
                kernelAction=kernel or ("proxy" if inbound else action), certainty=level)


def selection(s):
    base = request()
    media = want("tv", "proxy2", "in_tv", "tv_media")
    missing = want("", "", level="insufficient")
    s.check("source", base,
            (TV, dict(media, inboundPort=3341)), (TV6, media),
            (dict(TV, dat=["geosite:MEDIA"]), media),
            (dict(TV, mac=""), missing), (dict(TV, ip=""), missing),
            (dict(TV, ip="192.168.3.24", mac=""), want("lan")),
            (dict(TV, mac="02:00:00:00:00:99"), want("lan")),
            (dict(TV, skipDeviceMatch=True), want(DEFAULT)),
            (dict(TV, port=22), want("tv")),
            (dict(TV, destIp="10.2.3.4"), want("")),
            (dict(TV6, destIp="fe80::42"), want("")),
            (dict(TV6, sets=["ignlist6"]), want("")),
            (dict(TV, system="system_probe"), want("")),
            (dict(TV, system="socks"), want("")),
            (dict(TV, domain="connectivitycheck.platform.hicloud.com"), want("tv", "direct", "in_tv")),
            (dict(TV, sets=["white_domain", "black_domain"], xrayLists={}), want("tv", "direct", "in_tv")),
            (dict(TV, sets=["white_list", "black_list"]), want("tv")),
            (dict(TV, sets=["black_list", "chnroute"]), media),
            (dict(TV, sets=["chnroute"]), want("tv")),
            (dict(TV6, sets=["chnroute6"]), want("tv")),
            (dict(TV, sets=["black_domain"], xrayLists=dict(whiteDomains=[], whiteCidrs=[])), media),
            (dict(TV, dat=[]), want("tv", "direct", "in_tv", "__default__")))
    # Under Mode 2, active Mode-7 device cards still match on both IPv4 and IPv6.
    s.check("non7", dict(base, mainMode=2), (TV, media), (TV6, media))
    reverse = deepcopy(base)
    reverse["profiles"]["devices"][:2] = reversed(reverse["profiles"]["devices"][:2])
    s.check("reverse", reverse, (TV, want("lan")), (TV6, media))
    s.check("no_ipv6", dict(base, proxyIpv6=False), (TV6, want("")))
    no_mac = deepcopy(base)
    no_mac["capabilities"]["xtMacV6"] = False
    s.check("default_v6", no_mac, (TV6, want(DEFAULT)))
    base["profiles"]["blacklist_policy"] = "legacy_before_user_rules"
    early = want("tv", "proxy1", "in_tv", "__blacklist__")
    s.check("early_blacklist", base, (dict(TV, sets=["black_list"]), media),
            (dict(TV, sets=["black_domain"], xrayLists=dict(whiteDomains=[], whiteCidrs=[])), early),
            (dict(TV6, sets=["black_list6", "white_list6"]), want("tv")))
    base["profiles"]["devices"][0]["rules"][0]["enabled"] = False
    s.check("paused_rule", base, (TV, want("tv", "direct", "in_tv", "__default__")))
    base["profiles"]["devices"][0]["enabled"] = False
    s.check("paused_card", base, (TV, want("lan")))


def user_lists(s):
    raw = Path(__file__).with_name("blacklist-probe.json").read_bytes()
    expect("frozen B08 probe", sha256(raw).hexdigest(),
           "e16780946724b377065a4395a8bb21cb65fb761952cf5c7714400470750db95f")
    fixture = json.loads(raw)
    legacy = fixture["snapshot"]
    newer = deepcopy(legacy)
    newer["profiles"]["blacklist_policy"] = "after_user_rules"
    demo = want(DEFAULT, "proxy2", "tproxy-in", "demo")
    force = want(DEFAULT, "proxy1", "tproxy-in", "__blacklist__")
    fallback = want(DEFAULT, "proxy1", "tproxy-in", "__default__")
    white = want(DEFAULT, "direct", "tproxy-in")
    maybe = dict(demo, certainty="conditional")
    for i, suffix in enumerate(("", "6")):
        plain, dns, witnessed, overlap = fixture["queries"][4*i:4*i+4]
        s.check("B08-original-"+str(i), legacy, (plain, maybe), (dns, maybe),
                (witnessed, dict(force, certainty="conditional")), (overlap, want(DEFAULT)))
        lists = dict(EMPTY_LISTS, blackDomains=["domain:other.test"], whiteDomains=["full:white.test"])
        base = dict(dns, xrayLists=lists)
        blocked = dict(base, domain="X.OTHER.TEST.")
        cidr = "2001:db8:2::/65" if suffix else "198.51.100.0/25"
        outside = "2001:db8:2:0:8000::" if suffix else "198.51.100.128"
        opposite = "198.51.100.0/24" if suffix else "2001:db8:2::/64"
        black = dict(EMPTY_LISTS, blackCidrs=[opposite, cidr])
        static = dict(dns, xrayLists=black)
        # These names share the exact same destination and DNS ipset membership.
        s.check("shared-ip-"+str(i), legacy,
                (base, demo), (blocked, force), (dict(base, domain="notother.test"), fallback),
                (dict(base, domain="white.test"), white), (dict(base, domain="a.white.test"), fallback),
                (dict(dns, xrayLists=dict(EMPTY_LISTS, blackDomains=["full:video.example.test"])), force),
                (dict(base, sets=["shunt_od_dyn"+suffix]), demo),
                (dict(base, sets=["shunt_od_static"+suffix]), demo),
                (dict(base, sets=["white_list"+suffix]), want(DEFAULT)),
                (dict(base, sets=["chnroute"+suffix]), want(DEFAULT)),
                (dict(base, sets=["chnroute"+suffix, "black_list"+suffix]), demo))
        s.check("address-"+str(i), legacy,
                (static, force), (dict(static, destIp=outside), demo),
                (dict(plain, xrayLists=black), force),
                (dict(static, xrayLists=dict(black, whiteCidrs=[cidr])), white),
                (dict(blocked, xrayLists=dict(lists, whiteCidrs=[dns["destIp"]])), white),
                (dict(static, domain="", targetType="ip"), force),
                (dict(static, destIp=""), maybe),
                (dict(static, xrayLists=dict(EMPTY_LISTS, blackCidrs=[opposite])), demo),
                (dict(static, sets=["black_list"+suffix, "white_list"+suffix]), want(DEFAULT)))
        s.check("after-"+str(i), newer,
                (base, demo), (blocked, force), (static, demo),
                (dict(static, domain="other.test"), force),
                (dict(base, domain="white.test"), white),
                (dict(static, xrayLists=dict(black, whiteCidrs=[cidr])), white),
                (dict(dns, xrayLists=dict(whiteDomains=[], whiteCidrs=[])), demo),
                (dict(dns, xrayLists=dict(blackDomains=[], blackCidrs=[])), maybe),
                (dict(dns, domain="other.test", xrayLists=dict(whiteDomains=[], whiteCidrs=[])),
                 dict(fallback, certainty="conditional")))
        s.check("evidence-"+str(i), legacy,
                (dict(dns, xrayLists=dict(whiteDomains=[], whiteCidrs=[], blackDomains=[])), maybe),
                (dict(dns, xrayLists=dict(whiteDomains=[], whiteCidrs=[], blackCidrs=[])), maybe),
                (dict(dns, xrayLists=dict(black, whiteDomains=["full:unseen.test"]), sniffed=False),
                 dict(force, certainty="conditional")),
                (dict(base, xrayLists=EMPTY_LISTS), demo),
                (dict(witnessed, xrayLists=dict(whiteDomains=[], whiteCidrs=[])), force))
        pair, = s.run("separate-lists-"+str(i), legacy, [dict(running=base, candidate=static)], running=legacy)
        expect("separate user evidence", [pair[k]["ruleId"] for k in ("running", "candidate")],
               ["demo", "__blacklist__"])
        s.counts.update(t["certainty"] for t in pair.values())
    for n, bad in enumerate((None, [], {"unknown": []}, {"whiteDomains": True},
                             {"blackCidrs": ["geoip:cn"]}, {"blackCidrs": ["192.0.2.0/33"]},
                             {"whiteCidrs": ["2001:db8::/129"]}, {"whiteDomains": ["regexp:.*"]},
                             {"blackDomains": ["full:"]}, {"blackDomains": ["domain:ok.test", None]},
                             {"blackCidrs": ["2001:db8:2::/64", "invalid"]})):
        expect("invalid evidence rejected", s.run("invalid-list-"+str(n), legacy,
               [dict(dns, xrayLists=bad)], "invalid_query"), [])
    expect("contradictory witness rejected", s.run("conflicting-witness", legacy,
           [dict(witnessed, xrayLists=EMPTY_LISTS)], "invalid_query"), [])


def gates(s):
    doc = request()
    gate = doc["profiles"]["devices"][0]["gate"]
    gate.update(ports="custom", custom_ports="22, 80-82,65535", udp=False, quic_block=True)
    enter = want("tv", "proxy2", "in_tv", "tv_media")
    udp = dict(TV, network="udp")
    tests = [(dict(TV, port=n), enter if n in (22, 80, 81, 82, 65535) else want("tv"))
             for n in (1, 21, 22, 23, 79, 80, 81, 82, 83, 443, 65535)]
    s.check("ranges", doc, *tests,
            (udp, want("tv", "reject")), (dict(udp, sets=["white_list"]), want("tv")),
            (dict(udp, sets=["chnroute"]), want("tv")),
            (dict(udp, port=80), want("tv")))
    gate.update(udp=True, quic_block=False)
    s.check("new_udp", doc, (udp, enter), (dict(udp, port=3478), enter))
    gate.update(legacy_udp_port_coupling=True)
    s.check("old_udp", doc, (udp, want("tv")), (dict(udp, port=81), enter))
    doc["profiles"]["default_acl_mode"] = "follow"
    s.check("terminal_port_miss", doc, (TV, want("tv")), (dict(TV, skipDeviceMatch=True),
            want(DEFAULT, "proxy1", "tproxy-in", "__default__")))
    old = dict(cases[11]["input"]["query"], sets=[], dat=[], sniffed=True, xrayLists=EMPTY_LISTS)
    shared = request(cases[11]["input"])
    for fallback in (0, "follow"):
        shared["profiles"]["default_acl_mode"] = fallback
        s.check("follow_" + str(fallback), shared, (old, want("follow", "proxy2", "tproxy-in", "via")))
    pinned = request(cases[12]["input"])
    s.check("pin", pinned, (old, want("follow", "proxy1", "direct-main-in", "__main__")))
    s.check("core", dict(pinned, mainMode=5), (old, want("follow", "proxy1", "redir-in")))


def rules(s):
    doc = request()
    tv = doc["profiles"]["devices"][0]
    tv["gate"].update(ingress_mode="all", ports="all", quic_block=False)
    first = tv["rules"][0]
    first.update(match_type="custom", preset_id="", port="80,443-444", network="tcp",
                 custom_domains=["domain:example.org", "keyword:tracer", "full:single.test"],
                 custom_ips=["198.51.100.128/25", "2001:db8:1:0:8000::/65"])
    yes = want("tv", "proxy2", "in_tv", "tv_media")
    no = want("tv", "direct", "in_tv", "__default__")
    unknown = want("tv", "", "in_tv", level="insufficient")
    v4 = dict(TV, domain="other.test")
    v6 = dict(TV6, domain="other.test")
    s.check("or", doc,
            (TV, yes), (dict(TV, domain="EXAMPLE.ORG."), yes), (dict(TV, domain="notexample.org"), no),
            (dict(TV, domain="x-TrAcEr-y.test"), yes), (dict(TV, domain="single.test"), yes),
            (dict(TV, domain="a.single.test"), no),
            (dict(v4, destIp="198.51.100.127"), no), (dict(v4, destIp="198.51.100.128"), yes),
            (dict(v6, destIp="2001:db8:1:0:7fff::"), no), (dict(v6, destIp="2001:db8:1:0:8000::"), yes),
            (dict(TV, network="udp"), no), (dict(TV, port=442), no), (dict(TV, port=444), yes), (dict(TV, port=445), no))
    first.update(custom_domains=["regexp:^v[0-9]{1,3}\\.example\\.org$"])
    s.check("regexp", doc, (TV, unknown),
            (dict(v4, destIp="198.51.100.128"), dict(yes, ruleTag="", certainty="conditional")),
            (dict(TV, network="udp"), no))
    first.update(custom_domains=[], custom_ips=["geoip:private"])
    s.check("geoip", doc, (TV, no), (dict(TV, dat=["geoip:PRIVATE"]), yes),
            ({k: v for k, v in TV.items() if k != "dat"}, unknown))
    first.update(match_type="protocol", protocol=["tls"], custom_ips=[])
    s.check("protocol", doc, (dict(TV, protocol="tls"), yes),
            (dict(TV, protocol="tls", sniffed=False), dict(yes, certainty="conditional")),
            (dict(TV, protocol="unknown"), unknown),
            (dict(TV, protocol="http"), no), (dict(TV, sniffed=False), unknown))
    missing = request()
    missing["nodes"] = missing["nodes"][:1]
    expect("no partial routing", s.run("unresolved", missing, [TV], "routing_unresolved"), [])
    incomplete = {k: v for k, v in TV.items() if k != "dat"}
    hypothetical = dict(yes, certainty="conditional")
    s.check("evidence", request(), (incomplete, unknown), (M["TV"], unknown),
            (dict(TV, sniffed=False), hypothetical), (dict(TV, destIp=""), hypothetical),
            ({k: v for k, v in TV.items() if k != "sets"}, hypothetical),
            (dict(TV, destIp="", domain=""), want("tv", "", level="insufficient")))


def demand(s):
    doc = request(cases[18]["input"])
    packet = dict(cases[18]["input"]["query"], sniffed=True, sets=[], dat=[], xrayLists=EMPTY_LISTS)
    deny = want("ond", "reject", "in_ond", "udp_block")
    s.check("C6", doc, (packet, deny), (dict(packet, port=3001), want("ond", "proxy1", "in_ond", "static")),
            (dict(packet, port=443), want("ond", "reject")),
            (dict(packet, sets=["white_list"]), want("ond")))
    alone = request(cases[19]["input"])
    s.check("C6_only_any", alone, (packet, want("ond")),
            (cases[19]["input"]["query"], dict(deny, certainty="conditional")))
    other = deepcopy(request()["profiles"]["devices"][0])
    other["gate"].update(ingress_mode="on_demand")
    other["rules"][0].update(match_type="custom", preset_id="", custom_domains=["full:dns.test"])
    alone["profiles"]["devices"].append(other)
    lookup = dict(packet, domain="dns.test", targetType="domain", destIp="198.51.100.2")
    s.check("shared_dynamic", alone, (lookup, want("ond")),
            (dict(lookup, sets=["shunt_od_dyn"]), deny),
            (dict(lookup, port=443, sets=["shunt_od_dyn"]), want("ond", "reject")),
            (dict(lookup, port=50000, sets=["shunt_od_dyn"]), want("ond", "direct", "in_ond", "__ondemand_direct__")),
            ({k: v for k, v in lookup.items() if k != "sets"}, dict(deny, certainty="conditional")))
    traces = s.records["shared_dynamic"]
    assert "DoH" in "".join(traces[0]["steps"]) and "未观察" in "".join(traces[0]["steps"])
    assert "共享 CDN" in "".join(traces[2]["steps"]) and "误拦" in "".join(traces[2]["steps"])
    assert "DoH" in "".join(traces[4]["notes"])
    s.check("shared_v6", alone, (dict(TV6, domain="dns.test", sets=["shunt_od_dyn6"]),
            want("tv", "proxy2", "in_tv", "tv_media")))


def comparison(s):
    before = request()
    no_dat = {k: v for k, v in TV.items() if k != "dat"}
    queries = [
        dict(running=TV, candidate=dict(TV, sets=["white_list"])),
        dict(running=no_dat, candidate=TV),
        dict(running=TV, candidate=dict(TV, dat=[])),
        dict(running=dict(TV, sniffed=False), candidate=TV),
    ]
    pairs = s.run("independent_evidence", before, queries, running=before)
    expect("paired query count", len(pairs), len(queries))
    expect("independent ipset/DAT/sniffing", [
        tuple((p[k]["outboundTag"], p[k]["certainty"]) for k in ("running", "candidate")) for p in pairs
    ], [(("proxy2", "certain"), ("direct", "certain")),
        (("", "insufficient"), ("proxy2", "certain")),
        (("proxy2", "certain"), ("direct", "certain")),
        (("proxy2", "conditional"), ("proxy2", "certain"))])
    running_off = deepcopy(before)
    running_off["profiles"]["devices"][0]["enabled"] = False
    changed = s.run("separate_modes", before, [TV], running=running_off)
    expect("different plan, same packet", [changed[0][k]["deviceId"] for k in ("running", "candidate")], ["lan", "tv"])
    for pair in pairs + changed:
        s.counts.update(t["certainty"] for t in pair.values())
    chain = request()
    chain["nodes"][1].update(type=10, chain_relay_id="3", chain_relay_identity="reused",
                            chain_landing_id="3", chain_landing_identity="reused")
    expect("invalid chain not traced", s.run("chain", chain, [TV], "invalid_chain"), [])
    for name, running, candidate in (("bad_running", chain, before), ("bad_candidate", before, chain)):
        error = "running_blocked" if running is chain else "invalid_chain"
        expect(name, s.run(name, candidate, [TV], error, running), [])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    with tempfile.TemporaryDirectory(prefix="fss-b07-trace-") as tmp:
        suite = Suite(parser.parse_args().binary.resolve(strict=True), Path(tmp))
        selection(suite)
        user_lists(suite)
        gates(suite)
        rules(suite)
        demand(suite)
        comparison(suite)
        for key, value in (("port", 0), ("port", 65536), ("port", "443"), ("family", "6"),
                           ("ip", "192.0.2.0/24"), ("mac", "bad"), ("destIp", "2001:db8::1"),
                           ("network", "sctp"), ("protocol", "ssh"), ("sniffed", "1"),
                           ("dat", ["media"]), ("sets", ["white_list6"]), ("domain", "8.8.8.8"), ("unknown", 1)):
            name = "invalid_" + key + str(len(suite.records))
            expect(name, suite.run(name, request(), [dict(TV, **{key: value})], "invalid_query"), [])
        for ip in ("::1:", "::00000"):
            expect(ip, suite.run(ip, request(), [dict(TV6, destIp=ip)], "invalid_query"), [])
        expect("query count guard", suite.run("limit", request(), [TV]*257, "invalid_query"), [])
    print(payload(dict(suite="B07-trace", cases=len(suite.records), queries=sum(suite.counts.values()),
                       certainty=suite.counts, results_sha256=sha256(payload(suite.records)).hexdigest())).decode())


if __name__ == "__main__":
    main()
