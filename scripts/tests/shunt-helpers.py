#!/usr/bin/env python3
"""B12. Private netns and PID namespace, native renderers and loopback doubles."""
import argparse
from copy import deepcopy
import json
import os
from pathlib import Path
import runpy
import secrets
import shutil
import subprocess as sp
import sys
import time

HERE = Path(__file__).resolve().parent
HOME = HERE.parents[1]
R = runpy.run_path(str(HERE / "fixtures/shunt-v2-b06/resources.py"))
node, rule, device = R["node"], R["rule"], R["device"]
UUID = "45be6280-5da5-47a9-abd8-02b28ee48cd9"


def fixture():
    relay = dict(server="tuic.example.test:38452", ip="192.0.2.8", uuid=UUID,
                 password="test-tuic", alpn=["h3"], skip_cert_verify=False)
    nodes = [
        node(1, 0, server="192.0.2.44", port="12345", method="aes-128-gcm", password="test-a"),
        node(2, 1, server="192.0.2.8", port="38451", method="aes-256-cfb", password="test-ssr",
             rss_protocol="origin", rss_obfs="plain"),
        node(3, 7, server="192.0.2.8", port="38452", tuic_json=json.dumps(dict(relay=relay))),
        node(4, 9, server="192.0.2.8", port="38453", anytls_pass="test-any", anytls_sni="test.example"),
        R["chain"](5, 4, 1),
    ]
    doc = R["request"](devices=[device(1, 7, rule(12, 2), rule(13, 3), rule(14, 4), rule(15, 5)),
                                device(2, 7, rule(22, 2), rule(23, 3), rule(24, 4))],
                       nodes=nodes, shared=False, arch="qca")
    doc.update(proxyIpv6=False, xrayLists=dict(whiteDomains=[], whiteCidrs=[], blackDomains=[], blackCidrs=[]))
    return doc


def drop(doc, *ids):
    value = deepcopy(doc)
    for c in value["profiles"]["devices"]:
        c["rules"] = [r for r in c["rules"] if r["id"] not in ids]
    return value


def extra(doc, kind, num=6, **options):
    d = deepcopy(doc)
    old = next(n for n in d["nodes"] if n["type"] == kind)
    d["nodes"].append(dict(old, id=str(num), identity="identity-" + str(num), **options))
    d["profiles"]["devices"][0]["rules"].append(rule(100 + num, num))
    return d


def setup(root, args):
    tools = root / "bin"
    tools.mkdir()
    (root / "locks").mkdir()
    for lock in ("fancyss", "koolss", "fancyss-online-update", "fss_shunt_hot_reload"):
        (root/"locks"/(lock+".lock")).touch()
    for src in ("ss_shunt_trial.sh","ss_shunt_helpers.sh"):
        text = (HOME/"fancyss/ss"/src).read_text()
        text = text.replace("/koolshare/bin", str(tools)).replace("/var/lock/", str(root/"locks")+"/")
        text = text.replace("/koolshare/ss/rules_ng2/dat", str(HOME/"fancyss/ss/rules_ng2/dat"))
        text = text.replace("/koolshare/ss/", str(root)+"/")
        (root/("trial.sh" if src=="ss_shunt_trial.sh" else src)).write_text(text)
    for exe, path in [("node-tool",args.node),("proc-tool",args.proc),("xray",args.xray)]:
        shutil.copyfile(path, tools/exe)
        (tools/exe).chmod(0o700)
    fake = tools/"rss-local"
    sp.run(["cc","-O2","-Wall","-Werror",HERE/"fixtures/shunt-v2-b12/listen.c","-o",fake],check=True)
    for exe in ("anytls-zig","tuic-client"):
        shutil.copyfile(fake,tools/exe)
        (tools/exe).chmod(0o700)
    return tools


def rows(state):
    return {x["key"]:(x["pid"],x["ticks"],[n["port"] for n in x["nodes"]]) for x in state["active"]}


def alive(entry):
    path = Path("/proc")/str(entry["pid"])/"stat"
    try:
        fields = path.read_text().rsplit(")",1)[1].split()
    except FileNotFoundError:
        return False
    return fields[0] not in ("Z","X") and fields[19]==entry["ticks"]


def run(root, args):
    tools = setup(root,args)
    obs = {}
    def cmd(action, rc=0, error=""):
        for _ in range(60):
            p = sp.run(["busybox","ash","./trial.sh","helpers-"+action,root],cwd=root,timeout=25,
                       env={"FSS_SHUNT_TRIAL":"1"},capture_output=True)
            # The delayed reaper owns the same nonblocking writer lock.
            if p.returncode!=75 or b"trial: busy:" not in p.stderr:
                break
            time.sleep(.1)
        assert p.returncode==rc and error.encode() in p.stderr+p.stdout, (action,p.returncode,p.stderr[-320:])
        return p.stdout
    def read():
        return json.loads(cmd("status"))
    def store(data):
        (root/"request.json").write_text(json.dumps(data))
    def commit(data):
        store(data)
        cmd("stage")
        cmd("commit")
        return read()
    def refuse(name, data, error, code=65):
        before = read()
        store(data)
        cmd("stage",code,error)
        assert not (root/"helpers.pending").exists()
        assert before==read() and all(alive(r) for r in before["active"])
        obs[name]=error

    base=fixture()
    try:
        first=commit(base)
        assert len(rows(first))==3
        refs={entry["key"]:entry["nodes"][0]["refs"] for entry in first["active"]}
        assert refs=={"ssr:2":2,"tuic:3":2,"anytls":3}
        tuic = next(entry for entry in first["active"] if entry["key"] == "tuic:3")
        transport = json.loads((root/tuic["gen"]/"material"/tuic["config"]).read_bytes())
        assert transport["lazy"] is False and "startup_mode" not in transport["relay"]
        assert transport["local"]["server"] == "127.0.0.1:"+str(tuic["nodes"][0]["port"])
        cfg=json.loads((root/first["gen"]/"cold/xray.json").read_bytes())
        out={e["tag"]:e for e in cfg["outbounds"]}
        assert out["proxy5"]["streamSettings"]["sockopt"]["dialerProxy"]=="proxy4"
        assert len(out)==7 and out["proxy5"]["protocol"]=="shadowsocks"
        obs["refs"]=refs
        reverse=deepcopy(base)
        reverse["profiles"]["devices"].reverse()
        assert rows(first)==rows(commit(reverse))
        partial=drop(base,"r12","r13","r14","r24")
        p=commit(partial)
        assert rows(p)==rows(first) and all(r["nodes"][0]["refs"]==1 for r in p["active"])
        obs["referenceDrop"]=True
        only=drop(partial,"r15")
        retiring=commit(only)
        assert len(retiring["retiring"])==1 and alive(retiring["retiring"][0])
        assert rows(first)==rows(commit(base))
        obs["cancelRetirement"]=True
        for field in ("relay","landing"):
            bad=deepcopy(base)
            bad["nodes"][4]["chain_"+field+"_identity"]="missing"
            refuse("missing-"+field,bad,"chain_endpoint")
        refuse("tuic32",extra(base,7),"quota_exceeded")
        refuse("ssr32",extra(extra(base,1),1,7),"quota_exceeded")
        wrong=deepcopy(base)
        wrong["nodes"][3]["type"]=6
        refuse("naive",wrong,"invalid_plan")
        lite=deepcopy(base)
        lite["capabilities"]["isLite"]=True
        (tools/"tuic-client").rename(tools/"absent")
        try:
            refuse("lite",lite,"missing_binary")
            saved=(tools/"absent").read_bytes()
            (tools/"tuic-client").write_bytes(saved[:18]+b"\x28\x00"+saved[20:])
            (tools/"tuic-client").chmod(0o700)
            refuse("wrongABI",lite,"invalid_abi")
        finally:
            (tools/"absent").replace(tools/"tuic-client")
        changed=deepcopy(base)
        changed["nodes"][2]["tuic_json"]=changed["nodes"][2]["tuic_json"].replace("test-tuic","new-tuic")
        refuse("peak",changed,"peak_quota")
        refuse("start",extra(base,1,password="fail-start"),"start_failed",69)
        refuse("partial-bind",extra(base,9,anytls_pass="omit-second"),"not_ready",69)
        # A temporary second process has started, then the next helper fails.
        bad=extra(extra(base,1),9,7,anytls_pass="omit-second")
        bad["limits"]["maxSidecars"]=6
        refuse("late-failure",bad,"not_ready",69)
        stage=extra(base,1)
        store(stage)
        cmd("stage")
        store(base)
        cmd("commit",75,"stale")
        cmd("abort")
        assert rows(read())==rows(first)
        obs["stale"]=True
        # Quota is based on executable ABI, even when a test fixture declares 64-bit.
        wide=extra(extra(extra(base,1),1,7),7,8)
        wide["capabilities"]["arch"]="aarch64"
        wide["limits"]["maxSidecars"]=8
        refuse("tuic64",extra(wide,7,9),"quota_exceeded")
        refuse("ssr64",extra(wide,1,9),"quota_exceeded")
        store(wide)
        cmd("stage")
        cmd("abort")
        obs["limits64"]=True
        # Validate all native leaf renderers with no extra active helper.
        native=drop(base,"r12","r13","r14","r15","r22","r23","r24")
        for i, kind, cfg in [
            (6,3,dict(v2ray_uuid=UUID,v2ray_network="tcp")),
            (7,4,dict(xray_prot="vless",xray_uuid=UUID,xray_network="tcp",xray_encryption="none",
                      xray_network_security="tls",xray_network_security_sni="test.example")),
            (8,5,dict(trojan_uuid="test-trojan",trojan_sni="test.example")),
            (9,8,dict(hy2_server="192.0.2.31",hy2_port="7443",hy2_pass="test-hy2",hy2_sni="test.example",hy2_cg="bbr")),
        ]:
            native["nodes"].append(node(i,kind,server="192.0.2.31",port="7443",**cfg))
            native["profiles"]["devices"][0]["rules"].append(rule(100+i,i))
        store(native)
        cmd("stage")
        stage=(root/"helpers.pending").read_text().strip()
        cfg=json.loads((root/stage/"cold/xray.json").read_bytes())
        obs["native"]=[o["protocol"] for o in cfg["outbounds"]]
        assert obs["native"]==["shadowsocks","vmess","vless","trojan","hysteria","freedom","blackhole"]
        cmd("abort")
        more=extra(base,9,anytls_pass="another")
        grouped=commit(more)
        group,=[a for a in grouped["active"] if a["protocol"]=="anytls"]
        assert len(group["nodes"])==2 and len(grouped["active"])==3
        conf=json.loads((root/group["gen"]/"material"/group["config"]).read_bytes())
        assert [ep["server"] for ep in conf["endpoints"]]==["192.0.2.8:38453"]*2
        assert [ep["listen"] for ep in conf["endpoints"]]==["127.0.0.1:"+str(n["port"]) for n in group["nodes"]]
        obs["anytlsEndpoints"]=2
        paused=deepcopy(base)
        for card in paused["profiles"]["devices"]:
            card["enabled"]=False
        empty=commit(paused)
        assert not empty["active"] and len(empty["retiring"])==4
        cmd("reap")
        assert all(alive(x) for x in empty["retiring"])
        for _ in range(48):
            if not read()["retiring"]:
                break
            time.sleep(.5)
        assert not read()["retiring"] and not any(alive(x) for x in empty["retiring"])
        obs["deferredGC"]=True
        cmd("clear")
        assert not list(root.glob("h-*")) and not (root/"helpers.json").exists()
        return obs
    finally:
        cmd("clear")


def main():
    p=argparse.ArgumentParser()
    for key in ["node","proc","xray"]:
        p.add_argument(key,type=lambda n: Path(n).resolve(strict=True))
    args=p.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if not os.environ.get("B12_NS"):
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,B12_NS="1"))
    assert os.getpid()==1
    sp.run(["ip","link","set","lo","up"],check=True)
    assert not Path("/proc/net/route").read_text().splitlines()[1:]
    root=Path("/tmp/fss-trial."+secrets.token_hex(8))
    root.mkdir(mode=0o700)
    try:
        print(json.dumps(run(root,args),indent=2,sort_keys=True))
    finally:
        shutil.rmtree(root)


if __name__=="__main__":
    main()
