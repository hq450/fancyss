#!/usr/bin/env python3
"""B11. Build and test synthetic candidates inside a loopback-only netns.
python3 -BS scripts/tests/shunt-xray.py --xray /path/to/xray /path/to/node-tool
No production snapshot, runtime cache, router or server is needed.
"""
import argparse
from copy import deepcopy
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import runpy
import socket
import subprocess as sp
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
KIT = HERE / "fixtures/shunt-v2-b11"
BASE = runpy.run_path(str(HERE / "fixtures/shunt-v2-b06/matrix.py"))["request"]
ASSETS = ROOT / "fancyss/ss/rules_ng2"
API_VERSION = (ROOT / "tool/xapi-tool/VERSION").read_text().strip()
API = ROOT / f"binaries/xapi-tool/xapi-tool-v{API_VERSION}-linux-x86_64"
EMPTY = dict(whiteDomains=[], whiteCidrs=[], blackDomains=[], blackCidrs=[])
LISTS = dict(whiteDomains=["white.test", "full:exact.test", "white-black.test"],
             whiteCidrs=["198.51.100.128/25", "2001:db8:20::/64"],
             blackDomains=["both.test", "forced.test", "white-black.test"],
             blackCidrs=["203.0.113.224/27", "2001:db8:40::/64"])


def encode(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()


def digest(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


def invoke(binary, command, doc, *args, ok=True):
    data = doc if isinstance(doc, bytes) else encode(doc)
    r = sp.run([binary, command, "--stdin", *args], input=data, capture_output=True, timeout=30)
    assert r.returncode == int(not ok) and not r.stderr, (command, r.returncode, r.stderr[:180], r.stdout[:280])
    obj = json.loads(r.stdout)
    assert obj["ok"] is ok, (command, obj.get("errors"))
    return obj


def fragment(n):
    # Deliberately non-routable test endpoints. TestRoute never dials them.
    return dict(tag="proxy" + n, protocol="socks",
                settings=dict(servers=[dict(address="127.0.0.1", port=27000 + int(n))]))


def target(n):
    if isinstance(n, str):
        return dict(kind=n)
    return dict(kind="node", node_id=str(n), identity="test-" + str(n), label_snapshot="")


def rule(rid, dest, domains=(), addresses=(), ports="", net="tcp,udp", protocol=(), preset=""):
    kind = "preset" if preset else "protocol" if protocol else "custom" if domains or addresses else "any"
    return dict(id=rid, enabled=True, name=rid, match_type=kind, network=net, port=ports,
                protocol=list(protocol), preset_id=preset, custom_domains=list(domains),
                custom_ips=list(addresses), target=target(dest))


def fixture():
    doc = BASE()
    p = doc["profiles"]
    p.update(blacklist_policy="after_user_rules", default_acl_mode="follow")
    p["default_gate"].update(ingress_mode="chnroute", ports="all", quic_block=False)
    doc["nodes"] = [dict(id=str(n), identity="test-"+str(n), type=4,
                         configDigest=digest(encode(fragment(str(n))))) for n in [1, 2, 3]]
    doc["xrayLists"] = deepcopy(LISTS)
    doc["presets"] = json.loads((ASSETS / "meta/presets.json").read_bytes())
    files = {str(f.relative_to(ASSETS)): hashlib.sha256(f.read_bytes()).hexdigest()
             for f in ASSETS.glob("*/*") if f.is_file()}
    doc["rulesetRev"] = digest(encode(dict(files=files, customPresets=[])))
    p["remaining_xray"].update(rules=[rule("shared", 3, ["domain:shared.test"])],
                                default_target=target("direct"), outbound_order=[])
    prototype = p["devices"][0]
    p["devices"] = []
    for i, (key, mode) in enumerate([("tv", 7), ("nas", 7), ("pc", 2), ("old", 2)], 1):
        card = deepcopy(prototype)
        mac = "02:00:00:00:01:%02d" % i
        card.update(id=key, name=key, ip="192.0.2."+str(i), mac=mac, mac_hint=mac, mode=mode,
                    port_slot=3340+i if mode == 7 else None, rules=[], outbound_order=[],
                    outbound_policy="follow_shunt" if key == "old" else "pin_main",
                    default_target=target("block" if i == 1 else "main"))
        card["gate"].update(ports="all", quic_block=False)
        p["devices"].append(card)
    tv, nas, _, _ = p["devices"]
    tv["rules"] = [
        rule("t_or", 2, ["both.test", "video.test", "white.test", "full:exact.test",
                         "full:connectivitycheck.platform.hicloud.com"],
             ["198.51.100.0/25", "2001:db8:10::/65"], "80,443-444", "tcp"),
        rule("t_block", "block", ["blocked.test"]),
        rule("t_bt", "direct", protocol=["bittorrent"]),
        rule("t_dns", 3, ports="53", net="udp"),
        dict(rule("asleep", 3), enabled=False),
    ]
    nas["rules"] = [rule("n_video", 3, ["video.test", "both.test"])]
    return doc


def envelope(binary, snapshot):
    plan = invoke(binary, "shunt-plan", snapshot)
    materials = [fragment(n["nodeId"]) for n in reversed(plan["outbounds"])]
    return dict(snapshot=snapshot, plan=plan, outbounds=materials)


def probes():
    def q(name, inbound, expected, domain="", ip="", port=443, network="tcp", protocol="tls"):
        return dict(name=name, inbound=inbound, expected=expected, domain=domain,
                    ipHex=ipaddress.ip_address(ip).packed.hex() if ip else "", port=port,
                    network=network, protocol=protocol)
    tv, nas, pin, shared = "in_tv", "in_nas", "direct-main-in", "tproxy-in"
    common = [
        q("tv", tv, "proxy2", "video.test"), q("nas", nas, "proxy3", "video.test"),
        q("pc", pin, "proxy1", "video.test"), q("shared-miss", shared, "direct", "video.test"),
        q("old-shared", shared, "proxy3", "shared.test"),
        q("tv-not-shared", tv, "reject", "shared.test"),
        q("white-on-pin", pin, "direct", "white.test"),
        q("white-on-tv", tv, "direct", "sub.white.test"),
        q("white-and-black", nas, "direct", "white-black.test"),
        q("white-exact", tv, "direct", "exact.test"),
        q("white-exact-miss", tv, "reject", "sub.exact.test"),
        q("204-pin", pin, "direct", "connectivitycheck.platform.hicloud.com"),
        q("204-tv", tv, "direct", "connectivitycheck.platform.hicloud.com"),
        q("ip-only", tv, "proxy2", ip="198.51.100.7"),
        q("ip6-only", tv, "proxy2", ip="2001:db8:10::8"),
        q("ip6-outside", tv, "reject", ip="2001:db8:10:0:8000::"),
        q("white-cidr", tv, "direct", ip="198.51.100.145"),
        q("white-cidr6", tv, "direct", ip="2001:db8:20::23"),
        q("black-cidr", tv, "proxy1", ip="203.0.113.224"),
        q("black-cidr6", tv, "proxy1", ip="2001:db8:40::1"),
        q("black", tv, "proxy1", "forced.test"),
        q("black-shared", shared, "proxy1", "forced.test"),
        q("block", tv, "reject", "blocked.test"),
        q("app", tv, "direct", protocol="bittorrent"),
        q("or-port442", tv, "reject", "video.test", port=442),
        q("or-port444", tv, "proxy2", "video.test", port=444),
        q("or-ip-port445", tv, "reject", ip="198.51.100.8", port=445),
        q("or-udp", tv, "reject", "video.test", network="udp"),
        q("udp53", tv, "proxy3", "dns.test", port=53, network="udp"),
        q("proxy-dns", "socks-in", "proxy1", "dns.test", port=53),
        q("socks", "socks-in", "proxy1", "video.test"),
        q("api", "api-in", "api", "video.test"),
    ]
    return common, q


def scenarios():
    base = fixture()
    common, q = probes()
    for legacy in (False, True):
        s = deepcopy(base)
        if legacy:
            s["profiles"]["blacklist_policy"] = "legacy_before_user_rules"
        yield ("legacy" if legacy else "mixed"), s, common + [
            q("tv-both", "in_tv", "proxy1" if legacy else "proxy2", "both.test"),
            q("nas-both", "in_nas", "proxy1" if legacy else "proxy3", "both.test")]
    for kind, tag in (("main", "proxy1"), ("direct", "direct"), ("block", "reject"), (2, "proxy2")):
        s = fixture()
        s["profiles"]["devices"] = []
        s["profiles"]["remaining_xray"].update(rules=[], default_target=target(kind))
        s["xrayLists"] = deepcopy(EMPTY)
        yield "empty-"+str(kind), s, [q("no-rules", "tproxy-in", tag, "unknown.test")]
    s = fixture()
    s["profiles"]["devices"][0]["gate"]["ingress_mode"] = "on_demand"
    s["profiles"]["devices"][0]["default_target"] = target("block")
    yield "on-demand", s, [q("implicit", "in_tv", "direct", "unknown.test"),
                            q("on-demand-black", "in_tv", "proxy1", "forced.test"),
                            q("on-demand-explicit", "in_tv", "reject", "blocked.test")]
    s = fixture()
    s["profiles"]["default_acl_mode"] = 0
    s["profiles"]["devices"][0]["enabled"] = False
    yield "follow-only", deepcopy(s), [q("old", "tproxy-in", "proxy3", "shared.test"),
                             q("pin", "direct-main-in", "proxy1", "shared.test")]
    s["profiles"]["devices"].pop()
    yield "no-shared", deepcopy(s), [q("active", "in_nas", "proxy3", "video.test")]
    for card in s["profiles"]["devices"]:
        card["enabled"] = False
    yield "services-only", s, [q("local", "socks-in", "proxy1", "example.test")]
    s = fixture()
    s["profiles"]["devices"].reverse()
    s["profiles"]["devices"][-1]["name"] = "renamed"
    s.update(slots={"tv": 3350, "nas": 3351}, proxyIpv6=False)
    yield "moved", s, [q("stable-tag", "in_tv", "proxy2", "video.test")]
    s = fixture()
    s["profiles"]["devices"][0]["gate"]["ingress_mode"] = "all"
    s["profiles"]["devices"][0]["rules"].insert(0, rule("china", "direct", preset="chnlist"))
    yield "protected", s, [q("cn", "in_tv", "direct", ip="10.0.0.6"), q("country", "in_tv", "direct", ip="223.5.5.5")]


def test_core(xray, cfg, queries):
    cmd = [xray, "run", "-c", cfg]
    env = dict(os.environ, **{"xray.location.asset": str(ASSETS/"dat")})
    check = sp.run(cmd[:2]+["-test"]+cmd[2:], env=env, capture_output=True, timeout=30)
    assert not check.returncode and b"Configuration OK" in check.stdout + check.stderr, check.stdout[-400:]
    with sp.Popen(cmd, env=env, stdout=sp.DEVNULL, stderr=sp.DEVNULL) as server:
        try:
            for _ in range(150):
                assert server.poll() is None, "isolated core exited"
                try:
                    with socket.create_connection(("127.0.0.1", 10085), timeout=.1):
                        break
                except OSError:
                    time.sleep(.02)
            else:
                raise AssertionError("API readiness")
            raw = sp.check_output([API, "routing-list-rule", "--server", "127.0.0.1:10085"], timeout=8)
            actual = json.loads(raw)["rules"]
            expected = [{"rule_tag":r["ruleTag"], "tag":r["outboundTag"]}
                        for r in json.loads(cfg.read_bytes())["routing"]["rules"]]
            assert actual == expected, "loaded rule order"
            return json.loads(sp.check_output(["node", KIT/"routes.mjs"], input=encode(queries), timeout=20))
        finally:
            server.terminate()
            server.wait(timeout=5)


def export(binary, d, obj, error=None):
    result = invoke(binary, "shunt-xray", obj, "--output-dir", d, ok=not error)
    if error:
        assert error in [e["code"] for e in result["errors"]], (error,result)
        return result
    assert result["applied"] is False and result["offline"] and result["status"] == "candidate"
    assert json.loads((d/"receipt.json").read_bytes()) == result
    assert result["configDigest"] == digest((d/"xray.json").read_bytes())
    assert result["indexDigest"] == digest((d/"rules.json").read_bytes())
    assert d.stat().st_mode & 0o777 == 0o700
    assert sorted(x.name for x in d.iterdir()) == ["receipt.json","rules.json","xray.json"]
    assert all(x.stat().st_mode & 0o777 == 0o600 for x in d.iterdir())
    return result


def verify(binary, obj, d, queries):
    snap, p = obj["snapshot"], obj["plan"]
    config = json.loads((d/"xray.json").read_bytes())
    assert config["stats"] == {} and config["api"]["tag"] == "api"
    assert config["policy"]["system"] == dict(statsOutboundUplink=True, statsOutboundDownlink=True)
    assert config["outbounds"] == list(reversed(obj["outbounds"])) + [
        dict(tag="direct", protocol="freedom", settings={}), dict(tag="reject", protocol="blackhole", settings={})]
    assert config["routing"]["domainStrategy"] == "AsIs"
    rules = config["routing"]["rules"]
    index = json.loads((d/"rules.json").read_bytes())
    tags = {row["tag"]:row for row in config["inbounds"]}
    assert len(tags) == len(config["inbounds"]) == len(p["listeners"]) + 2
    for tag, port in [("api-in",10085), ("socks-in",23456)]:
        assert (tags[tag]["listen"],tags[tag]["port"]) == ("127.0.0.1",port)
    for item in p["listeners"]:
        row = tags[item["inboundTag"]]
        assert row["port"] == item["port"] and row["protocol"] == "dokodemo-door"
        assert row["settings"] == {"network":"tcp,udp","followRedirect":True}
        assert (row["sniffing"]["routeOnly"] is False) and row["sniffing"]["enabled"]
        assert row["listen"] == ("::" if item["ipv6"] else "0.0.0.0")
    assert len(rules) == len(index) == len(set(r["ruleTag"] for r in rules))
    reverse = {}
    for i,(r, ref) in enumerate(zip(rules,index)):
        assert all(ref[k] == r[k] for k in ("ruleTag","outboundTag","inboundTag"))
        assert r["inboundTag"] and set(r["inboundTag"]) <= set(tags)
        assert not ("domain" in r and "ip" in r)
        assert "proxyREJECT" not in r["outboundTag"]
        reverse[r["ruleTag"]] = ref
        if ref["cardId"] != "__system__":
            assert len(r["inboundTag"]) == 1 and r["ruleTag"].startswith("fss_m_")
        if ref["ruleId"] == "__blacklist__":
            assert r.get("domain") or r.get("ip")
        if ref["ruleId"] == "t_or" and ref["branch"] == "domain":
            other = rules[i+1]
            assert index[i+1]["ruleId"] == "t_or" and index[i+1]["branch"] == "ip"
            assert r["domain"] and other["ip"] and r["network"] == "tcp" and r["port"] == "80,443-444"
            assert all(other[k]==r[k] for k in ("inboundTag","port","network","outboundTag"))
    assert not any(ref["ruleId"] == "asleep" for ref in index)
    for tree in p["routing"]["trees"]:
        actual = [r["ruleTag"] for r in rules if r["inboundTag"] == [tree["inboundTag"]] and r["ruleTag"].startswith("fss_m_")]
        expect = []
        for e in tree["entries"]:
            if e["kind"]=="blacklist":
                for field,suffix in (("blackDomains","_d"),("blackCidrs","_i")):
                    if snap["xrayLists"][field]:
                        expect.append(e["ruleTag"]+suffix)
            else:
                expect.append(e["ruleTag"])
        assert actual == expect
    return reverse


def compare_trace(binary, doc, probes, reverse):
    items, rows = [], []
    for q in probes:
        if q["inbound"] in ("api-in","socks-in") or q["name"] in ("cn","country"):
            continue
        six = len(q["ipHex"])==32
        index = {"in_tv":1,"in_nas":2,"direct-main-in":3,"tproxy-in":4 if q["name"]=="old" else 99}[q["inbound"]]
        addr = str(ipaddress.ip_address(bytes.fromhex(q["ipHex"]))) if q["ipHex"] else "192.0.2.201"
        t = dict(family="ipv6" if six else "ipv4", ip=("2001:db8:5::" if six else "192.0.2.")+str(index),
                 mac="02:00:00:00:01:%02d"%index, domain=q["domain"], destIp=addr, protocol=q["protocol"],
                 port=q["port"], network=q["network"], sniffed=True, sets=[])
        if q["name"].startswith("on-demand") or q["name"]=="implicit": t["sets"]=["shunt_od_dyn"]
        items.append(t)
        rows.append(q)
    if not rows:
        return 0
    traces=invoke(binary,"shunt-trace",dict(snapshot=doc["snapshot"],queries=items))["traces"]
    assert len(traces)==len(items)
    for q,r in zip(rows,traces):
        assert (r["inboundTag"],r["outboundTag"],r["certainty"])==(q["inbound"],q["expected"],"certain"), (q,r)
        if r["ruleId"]:
            assert reverse[r["ruleTag"]]["ruleId"]==r["ruleId"]
    return len(traces)


def guarded(binary, root, mixed):
    checks = {}
    def reject(key, obj, code):
        leaf = root/key
        reply = export(binary, leaf, obj, code)
        assert not leaf.exists()
        checks[key] = code
        return reply
    for key, code, mutate in [
        ("plan-field","plan_mismatch",lambda v:v["plan"]["listeners"][0].update(port=3399)),
        ("slot","plan_mismatch",lambda v:v["snapshot"].update(slots={"tv":3378})),
        ("reorder","plan_mismatch",lambda v:v["snapshot"]["profiles"]["devices"].reverse()),
        ("source","plan_mismatch",lambda v:v["snapshot"]["nodes"][0].update(configDigest="stale")),
        ("list-changed","plan_mismatch",lambda v:v["snapshot"]["xrayLists"]["blackDomains"].append("added.test")),
        ("list-missing","invalid_lists",lambda v:v["snapshot"].pop("xrayLists")),
        ("list-bad","invalid_lists",lambda v:v["snapshot"]["xrayLists"].update(blackCidrs=["::/129"])),
        ("dns-confusion","invalid_lists",lambda v:v["snapshot"]["xrayLists"].update(blackDomains=["geosite:media"])),
        ("missing","invalid_outbound",lambda v:v["outbounds"].pop()),
        ("duplicate","invalid_outbound",lambda v:v["outbounds"].__setitem__(0,v["outbounds"][1])),
        ("mutated","outbound_mismatch",lambda v:v["outbounds"][0]["settings"]["servers"][0].update(port=29999)),
        ("direct-proxy","invalid_outbound",lambda v:v["outbounds"][0].update(protocol="freedom")),
        ("no-fallback","inactive_mode",lambda v:v["snapshot"].update(mainMode=2)),
        ("busy","slot_exhausted",lambda v:v["snapshot"].update(occupiedPorts=list(range(3341,3400)))),
    ]:
        obj=deepcopy(mixed)
        mutate(obj)
        reject(key,obj,code)
    p = deepcopy(mixed)
    p["outbounds"].reverse()
    export(binary,root/"mixed",p)
    moved = envelope(binary,dict(fixture(),slots={"tv":3380}))
    original=(root/"mixed/xray.json").read_bytes()
    export(binary,root/"mixed",moved,"output_conflict")
    assert original==(root/"mixed/xray.json").read_bytes()
    checks["keep-existing"]="output_conflict"
    (root/"public").mkdir(mode=0o755)
    (root/"public").chmod(0o755)
    reject("public/output",mixed,"unsafe_output")
    (root/"redirect").symlink_to(root)
    reject("redirect/output",mixed,"unsafe_output")
    for options in (["--stdin"],["--output-dir",root/"illegal","--socket","/tmp/absent"],
                    ["--output-dir",root/"illegal","--output","/tmp/unwanted"]):
        proc=sp.run([binary,"shunt-xray",*options],input=encode(mixed),capture_output=True,timeout=8)
        assert proc.returncode and not (root/"illegal").exists()
    snap=mixed["snapshot"]
    request=dict(running=snap,candidate=deepcopy(snap),baseRev=snap["profiles"]["rev"])
    conf=invoke(binary,"shunt-preview",request)["confirmation"]
    request["candidate"]["xrayLists"]["blackDomains"].append("change.test")
    update=invoke(binary,"shunt-preview",request)
    assert update["tier"]==1 and update["actions"]["routing"]
    stale=invoke(binary,"shunt-confirm",dict(request,confirmation=conf),ok=False)
    assert stale["conflict"] and not stale["confirmed"]
    checks["list-confirmation"]="stale_confirmation"
    s=fixture()
    tv=s["profiles"]["devices"][0]
    tv["gate"]["ingress_mode"]="all"
    tv["rules"]=[]
    risk=reject("global",envelope(binary,s),"global_risk")
    tv.update(global_ack=True,global_ack_digest=risk["risks"][0]["digest"])
    confirmed=envelope(binary,s)
    copy=deepcopy(s)
    copy["xrayLists"]["blackDomains"].append("changed.test")
    reject("global-changed",envelope(binary,copy),"global_risk")
    protected=next(v for name,v,q in scenarios() if name=="protected")
    protected["profiles"]["blacklist_policy"]="legacy_before_user_rules"
    reject("global-shadow",envelope(binary,protected),"global_risk")
    return checks,confirmed


def execute(binary, xray, root):
    samples={}
    docs={}
    bindings={}
    for name, snap, qs in scenarios():
        docs[name]=(envelope(binary,snap),qs)
    # A protected global case and an unprotected one with deliberate acknowledgement.
    def one(k,doc,qs):
        leaf=root/k
        receipt=export(binary,leaf,doc)
        before={f.name:f.stat().st_mtime_ns for f in leaf.iterdir()}
        assert receipt==export(binary,leaf,doc)
        assert before=={f.name:f.stat().st_mtime_ns for f in leaf.iterdir()}
        rev=verify(binary,doc,leaf,qs)
        bindings[k]=rev
        traced=compare_trace(binary,doc,qs,rev)
        tested=test_core(xray,leaf/"xray.json",qs) if xray else []
        samples[k]=dict(receipt=receipt,traceCount=traced,api=tested)
    for name, (obj,qs) in docs.items():
        one(name,obj,qs)
    assert set(bindings["mixed"])==set(bindings["moved"])
    assert "__ondemand_direct__" in {r["ruleId"] for r in bindings["on-demand"].values()}
    assert not any("tproxy-in" in r["inboundTag"] for r in bindings["no-shared"].values())
    assert not any("in_tv" in r["inboundTag"] for r in bindings["follow-only"].values())
    checks,accepted=guarded(binary,root,docs["mixed"][0])
    _,q=probes()
    one("confirmed",accepted,[q("acknowledged","in_tv","reject","other.test")])
    return dict(samples=samples,guards=checks,apiTotal=sum(len(v["api"])for v in samples.values()),
                traceTotal=sum(v["traceCount"]for v in samples.values()))


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("binary",type=Path)
    parser.add_argument("--xray",type=Path)
    args=parser.parse_args()
    if not __debug__:
        raise SystemExit("assertions required")
    if os.environ.get("B11_NS")!="1":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,B11_NS="1"))
    assert os.getpid()==1
    sp.run(["ip","link","set","lo","up"],check=True)
    assert not Path("/proc/net/route").read_text().splitlines()[1:]
    with tempfile.TemporaryDirectory(dir="/tmp",prefix="fss-b11-") as tmp:
        data=execute(args.binary.resolve(strict=True),args.xray.resolve(strict=True) if args.xray else None,Path(tmp))
        print(json.dumps(data,ensure_ascii=False,indent=2,sort_keys=True))


if __name__ == "__main__":
    main()
