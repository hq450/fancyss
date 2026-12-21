#!/usr/bin/env python3
"""B17, isolated candidate and forwarding regression. See node-tool README."""
import argparse
from contextlib import contextmanager
from copy import deepcopy
import re
import ipaddress
import json
import os
from pathlib import Path
import runpy
import secrets
import select
import shutil
import socket
import subprocess as sp
import sys
import tempfile
import time

HERE=Path(__file__).resolve().parent
C=runpy.run_path(str(HERE/"shunt-cold.py"))
D,B,SS,TV,MAC,OTHER,DEST,PEER,V6,CLIENT,WAN,run=[C[k] for k in
    ("D","B","SS","TV","MAC","OTHER","DEST","PEER","V6","CLIENT","WAN","run")]
DAT=B["ASSETS"]/"dat"
RULE=B["rule"]
FILES=("ordinary.tokens","shunt_ondemand_domains.txt","shunt_ondemand_full.txt",
       "shunt_od_static.txt","shunt_od_static6.txt")
SETS=("shunt_od_dyn","shunt_od_static","shunt_od_dyn6","shunt_od_static6")


def fixture(auth,caps,arch="mtk"):
    doc=C["fixture"](auth,caps,arch)
    p=doc["profiles"]
    p["default_acl_mode"]=0
    p["default_gate"]["ingress_mode"]="on_demand"
    tv,pc=p["devices"]
    for dev in (tv,pc):
        dev.update(mode=7,enabled=True,rules=[],outbound_order=[],default_target=B["target"]("direct"))
        dev["gate"].update(ports="all",quic_block=False,udp=True,ingress_mode="on_demand")
    pc.update(ip=OTHER,port_slot=3342)
    doc["customPresets"]=[dict(id="hand",domains=["Manual.test","full:only.test","keyword:unbounded"],
                               ips=["203.0.113.33/24","2001:db8:fe::4/64"])]
    return doc


def cases(base):
    def stage(label,src=TV):
        return label,deepcopy(doc),src
    doc=deepcopy(base)
    p=doc["profiles"]
    a,b=p["devices"]
    b["enabled"]=False
    a["rules"]=[RULE("deny-game","block",ports="3000",net="udp")]
    yield stage("c6-only")
    a["rules"].append(RULE("seed","main",addresses=[DEST+"/32",PEER+"/128"]))
    yield stage("c6-seeded")
    a["rules"]=[RULE("first",2,addresses=[DEST,PEER])]
    b.update(enabled=True,rules=[RULE("second",3,addresses=[DEST+"/32",PEER+"/128"])])
    yield stage("same-a")
    yield stage("same-b",OTHER)
    b["enabled"]=False
    yield stage("one-static")
    a["rules"]=[]
    yield stage("last-static")
    a["rules"]=[RULE("pass","direct",addresses=[DEST,PEER],domains=["ignore.test"])]
    yield stage("explicit-direct")
    a["rules"]=[RULE("stop","block",addresses=[DEST,PEER],domains=["deny.test"])]
    yield stage("explicit-block")
    a["rules"]=[RULE("tcp-only",2,ports="22",net="tcp"),RULE("name-a",2,domains=["proxy.test"])]
    b.update(enabled=True,rules=[RULE("name-b",3,domains=["domain:PROXY.test"])])
    yield stage("two-dynamic")
    b["enabled"]=False
    yield stage("one-dynamic")
    a["rules"].pop()
    yield stage("last-dynamic")
    a["rules"]=[RULE("pack",2,preset="telegram"),RULE("manual","block",preset="hand"),
                RULE("simple",2,domains=["manual.test","full:exact.test","keyword:cloud","regexp:^abc$"],
                     addresses=["203.0.113.0/24","2001:db8:fe::/64"]),
                RULE("protocol","block",protocol=["bittorrent"])]
    yield stage("catalog")
    a["rules"]=[RULE("large",2,addresses=["geoip:cn"])]
    yield stage("large")
    a["rules"]=[RULE("still",2,addresses=[DEST,PEER],domains=["private-device.test"])]
    yield stage("before-broken")
    broken=deepcopy(doc)
    broken["profiles"]["devices"][0]["rules"]=[RULE("gone",2,addresses=["geoip:missing-b17"])]
    yield "bad-asset",broken,TV
    a.update(mode=5,outbound_policy="follow_shunt")
    p["remaining_xray"].update(rules=[RULE("shared",3,domains=["follow.test"],addresses=[DEST,PEER])])
    yield stage("no-gate")
    p["default_acl_mode"]="follow"
    yield stage("default-gate")
    p["default_acl_mode"]=0
    a["outbound_policy"]="pin_main"
    yield stage("pin-main")


def build(node,bins,snapshot,folder,ok=True):
    return B['invoke'](node,"shunt-ondemand",snapshot,"--bin-dir",bins,"--dat-dir",DAT,
                       "--output-dir",folder,ok=ok)


def static(node,bins):
    base=fixture(["a","b","c","d"],D["CAPS"])
    pool={k:v for k,v,_ in cases(base)}
    results={}
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        root=Path(tmp)
        for label,doc in pool.items():
            dest=root/label
            if label=="bad-asset":
                assert not build(node,bins,doc,dest,False)["ok"] and not dest.exists()
                continue
            r=build(node,bins,doc,dest)
            assert r==json.loads((dest/"receipt.json").read_bytes())
            for key,filename in zip(("ordinary","suffix","full","ipv4","ipv6"),FILES):
                assert B["digest"]((dest/filename).read_bytes())==r["digests"][key]
            results[label]=r
        assert build(node,bins,pool["one-static"],root/"one-static")==results["one-static"]
        assert not build(node,bins,pool["last-static"],root/"one-static",False)["ok"]
        assert (root/"one-static"/FILES[3]).read_text().splitlines()==[DEST+"/32"]
        c6=deepcopy(pool["c6-seeded"])
        c6["profiles"]["devices"][0]["rules"][1]["custom_ips"]=["8.8.8.8/32"]
        build(node,bins,c6,root/"c6")
        assert (root/"c6"/FILES[3]).read_text()=="8.8.8.8/32\n"
        for key in ("last-static","explicit-direct","no-gate","pin-main"):
            assert all(not (root/key/name).read_bytes() for name in FILES[1:])
        assert not (root/"explicit-block"/FILES[0]).read_bytes()
        assert (root/"explicit-block"/FILES[1]).read_text()=="deny.test\n"
        assert (root/"no-gate"/FILES[0]).read_text()=="domain:follow.test\n"
        assert (root/"default-gate"/FILES[1]).read_text()=="follow.test\n"
        assert (root/"catalog"/FILES[2]).read_text().splitlines()==["exact.test","only.test"]
        assert "only.test" not in (root/"catalog"/FILES[1]).read_text().splitlines()
        assert (root/"catalog"/FILES[3]).read_text().count("203.0.113.0/24")==1
        assert (root/"catalog"/FILES[4]).read_text().count("2001:db8:fe::/64")==1
        assert results["catalog"]["counts"]["unprojectable"]>=4
        for key in ["same-a","two-dynamic"]:
            data=json.loads((root/key/"sources.json").read_bytes())
            if key=="two-dynamic":
                assert len(data["dynamic"])==1 and len(data["dynamic"][0]["sources"])==2
            assert results[key]["counts"]["ipv4"]==int(key=="same-a")
        raw=run(bins/"geotool","geoip-export","-i",DAT/"geoip.dat","-c","cn").decode().splitlines()
        assert {ipaddress.ip_network(i)for i in raw}=={ipaddress.ip_network(i) for file in FILES[3:]
                                      for i in (root/"large"/file).read_text().splitlines()}
        for k in ("paused","default-disabled","normal","sleep","inactive6","off","rejected","disabled-rule"):
            doc=deepcopy(pool["before-broken"])
            a=doc["profiles"]["devices"][0]
            if k=="paused":a["enabled"]=False
            if k=="default-disabled":a.update(mode=2)
            if k=="normal":a["gate"]["ingress_mode"]="chnroute"
            if k=="sleep":doc["mainMode"]=2
            if k=="inactive6":doc["capabilities"]["ipv6Ready"]=False
            if k=="off":doc["proxyIpv6"]=False
            if k=="disabled-rule":a["rules"][0]["enabled"]=False
            if k=="rejected":
                doc["mainId"]="404"
                assert not build(node,bins,doc,root/k,False)["ok"] and not (root/k).exists()
                continue
            r=build(node,bins,doc,root/k)
            if k in ("inactive6","off"):
                assert r["filterOnDemandAAAA"] and len(r["sets"])==2 and r["counts"]["ipv6"]==0
            else:
                assert not r["counts"]["suffix"] and not r["counts"]["ipv4"] and not r["counts"]["ipv6"]
            results[k]=r
    return results

def udp(src,port,sport):
    host=PEER if ":" in src else DEST
    s=socket.socket(socket.AF_INET6 if ":" in src else socket.AF_INET,socket.SOCK_DGRAM)
    s.bind((src,sport))
    s.settimeout(1.6)
    nonce=os.urandom(16)
    s.sendto(nonce,(host,port))
    try:
        data,addr=s.recvfrom(128)
    except socket.timeout:
        print("none")
        return
    assert addr[:2]==(host,port) and data.startswith(nonce)
    print(data[16:].decode())


def game_server():
    sockets=[]
    for addr in (DEST,PEER):
        s=socket.socket(socket.AF_INET6 if ":" in addr else socket.AF_INET,socket.SOCK_DGRAM)
        s.bind((addr,3000))
        sockets.append(s)
    print("ready",flush=True)
    while True:
        for s in select.select(sockets,[],[])[0]:
            data,peer=s.recvfrom(128)
            if len(data)==16:
                s.sendto(data+b"direct",peer)


@contextmanager
def server():
    child=sp.Popen([*WAN,sys.executable,"-BS",__file__,"game"],stdout=sp.PIPE)
    try:
        assert child.stdout.readline()==b"ready\n"
        yield
    finally:
        child.terminate()
        child.wait(timeout=4)


def readsets(io,slot,meta):
    sets={}
    for family in (meta["v4"],meta["v6"]):
        if family:
            for k,v in family["sets"].items():
                if k in SETS:
                    assert re.fullmatch(r"F15[46]_[a-f0-9]{12}_s\d+",v)
                    sets[k]=v
    report=io.read(slot,"ondemand/receipt.json")
    assert sorted(sets)==sorted(e["name"] for e in report["sets"])
    result={}
    for name,actual in sets.items():
        content=io.shell("ipset list "+actual+" -t")
        size=int(re.search("Size in memory: +([0-9]+)",content)[1])
        saved=io.shell("ipset save "+actual).splitlines()
        assert saved[0].startswith("create "+actual+" ")
        dynamic="dyn" in name
        six=name.endswith("6")
        assert ("family inet6" in saved[0])==six
        if dynamic:
            assert "hash:ip" in saved[0] and "timeout 86400" in saved[0]
        else:
            assert "hash:net" in saved[0] and "timeout" not in saved[0]
            target=io.text(slot,"ondemand/"+name+".txt").splitlines()
            assert {ipaddress.ip_network(l.split()[2]) for l in saved[1:]}=={ipaddress.ip_network(l)for l in target}
            assert len(saved)==len(target)+1
        result[name]=dict(entries=len(saved)-1,bytes=size,dynamic=dynamic)
        if dynamic and len(saved)>1:
            result[name]["left"]=int(saved[1].split()[4])
    return result,sets


def expect_route(io,slot,meta,src,sport,port,outcome):
    before=C["filter_stats"](meta,io.count(),src)
    if port==22:
        role=C["tcp"](src,sport,port)
    else:
        role=run(*CLIENT,sys.executable,"-BS",__file__,"send",src,str(port),str(sport)).decode().strip()
    after=C["filter_stats"](meta,io.count(),src)
    delta={key:[x-y for x,y in zip(row,before[key])] for key,row in after.items()}
    owner="pc" if src==OTHER else "tv"
    if owner not in delta:
        owner="remaining_xray"
    if owner=="tv" and "pc" in delta and delta["pc"][0]+delta["pc"][1]:
        owner="pc"
    assert all(not any(v) for k,v in delta.items() if k!=owner),delta
    proxy=int(outcome!="direct")
    assert delta[owner]==([1,0,0,proxy,0,0] if port==22 else [0,1,0,0,proxy,0]),(outcome,role,delta)
    assert role==("none" if outcome=="reject" else outcome),(outcome,role)
    hits=[l for l in io.log(slot).splitlines() if ":"+str(sport)+" accepted " in l and
          ("["+src+"]:" in l or " "+src+":" in l or "udp:"+src+":" in l or "tcp:"+src+":" in l)]
    if proxy:
        assert len(hits)==1 and outcome+"]" in hits[0],hits
    else:
        assert not hits,hits
    return dict(source=("ipv6" if ":" in src else "other" if src==OTHER else "ipv4"),sport=sport,port=port,
                device=owner,viaXray=bool(proxy),action=outcome,received=role,delta=delta[owner])


def matrix(controller,doc,s,io):
    result=[]
    previous=None
    for index,(label,request,source) in enumerate(cases(doc)):
        print("stage",label,file=sys.stderr,flush=True)
        s["scope"]["source"]=source
        io.store(s,request)
        start=time.monotonic()
        status=C["message"](controller,"start")
        duration=round((time.monotonic()-start)*1000)
        if label=="bad-asset":
            assert status["status"]=="rejected" and status["stamp"]==previous["stamp"],status["status"]
        else:
            assert status["status"]=="started",status["status"]
        previous=status
        slot=status["slot"]
        detail=io.info(slot)
        meta=detail["meta"]
        report=io.read(slot,"ondemand/receipt.json")
        assert report["planDigest"]==status["planDigest"]==meta["planDigest"]
        assert not status["helpers"]
        assert C["message"](controller,"status")["status"]=="healthy"
        stats,names=readsets(io,slot,meta)
        assert len(stats)==(0 if label in ("no-gate","pin-main") else 4 if status["ipv6"] else 2)
        sources=io.read(slot,"ondemand/sources.json")
        row=dict(case=label,receipt=status["status"],ms=duration,sets=stats,counts=report["counts"],
                 contributors=sources["contributors"],unprojectable=[r["reason"]for r in sources["unprojectable"]],
                 flows=[],importMs={k:int(v)for k,v in [x.split() for x in io.text(slot,"od-times",True).splitlines()]})
        addrs=[source]+([V6[0]] if status["ipv6"] and source==TV else [])
        number=s["scope"]["first"]+index*5
        def flow(port,expected):
            nonlocal number
            for addr in addrs:
                row["flows"].append(expect_route(io,slot,meta,addr,number,port,expected))
            number+=1
        if label in ("c6-only","c6-seeded"):
            flow(3000,"reject" if label=="c6-seeded" else "direct")
            flow(3478,"proxy1" if label=="c6-seeded" else "direct")
        elif label in ("same-a","same-b","one-static","before-broken","bad-asset","default-gate"):
            flow(3478,"proxy3" if label in ("same-b","default-gate") else "proxy2")
        elif label in ("last-static","explicit-direct","large","catalog"):
            flow(3478,"direct")
        elif label=="explicit-block":
            flow(3478,"reject")
        elif label in ("two-dynamic","one-dynamic","last-dynamic"):
            if label=="two-dynamic":
                flow(22,"direct")
                row["dns"]=D["dns_result"]("none" if status["ipv6"] else "proxy")
                # D.dns_result validated the exact A/AAAA of proxy.test.
                # B17 injects only those fixture answers; resolver hooks are B18/B19.
                assert io.text(slot,"ondemand/shunt_ondemand_domains.txt").strip()=="proxy.test"
                for addr in addrs:
                    name=names["shunt_od_dyn6" if ":" in addr else "shunt_od_dyn"]
                    io.shell("ipset add "+name+" "+(PEER if ":" in addr else DEST))
                row["sets"],_=readsets(io,slot,meta)
            flow(22,"direct" if label=="last-dynamic" else "proxy2")
            for k,detail in row["sets"].items():
                if "dyn" not in k:continue
                assert detail["entries"]==int(label!="last-dynamic")
                if label=="one-dynamic":
                    assert 0<detail["left"]<result[-1]["sets"][k]["left"]
            if label!="last-dynamic":
                row["sources"]=len(sources["dynamic"][0]["sources"])
                assert row["sources"]==(2 if label=="two-dynamic" else 1)
        elif label=="no-gate":
            assert not row["contributors"] and not stats and row["counts"]["ordinary"]==1
            flow(3478,"proxy3")
        elif label=="pin-main":
            assert not stats and row["counts"]["ordinary"]==0
            flow(3478,"proxy1")
        if label=="explicit-direct":
            assert not any(report["counts"].values())
        if label=="catalog":
            assert io.text(slot,"ondemand/shunt_ondemand_full.txt").splitlines()==["exact.test","only.test"]
        io.isolated()
        result.append(row)
    assert C["message"](controller,"stop")["status"]=="stopped"
    io.clean()
    return result


class Local(C["Local"]):
    def shell(self,c):
        return run("sh","-ec",c).decode().strip()

    def read(self,slot,name):
        return json.loads((self.root/slot/name).read_bytes())

    def text(self,slot,name,empty=False):
        p=self.root/slot/name
        return "" if empty and not p.exists() else p.read_text()

    def isolated(self):
        assert self.shell("ipset save black_list") == self.original
        assert self.shell("ipset save black_list6") == self.original6
        assert not (self.root/"ss_shunt_proxy.txt").exists()


def lock_checks():
    # A real BusyBox function invocation with a deterministic xtables double.
    with tempfile.TemporaryDirectory(dir="/tmp") as d:
        run("busybox","sh","-ec",r'''
            . "$1"
            usleep() { :; }
            probe() {
                echo x >> calls
                case "$mode" in
                    gone) echo 'No chain/target/match' >&2; return 1 ;;
                    briefly) if [ "$(wc -l < calls)" -ge 3 ]; then echo recovered; return 0; fi ;;
                esac
                echo 'Another app is currently holding the xtables lock.' >&2
                return 4
            }
            mode=briefly
            [ "$(dual_list probe filter check)" = recovered ] && [ "$(wc -l < calls)" = 3 ] || exit 1
            : >calls; mode=gone
            if dual_list probe filter check; then exit 1; else [ "$?" = 1 ]; fi
            [ "$(wc -l < calls)" = 1 ]
            : >calls; mode=locked
            if dual_list probe nat; then exit 1; else [ "$?" = 4 ]; fi
            [ "$(wc -l < calls)" = 6 ]
        ''',"test",SS/"ss_shunt_dual.sh",cwd=d)


def main():
    if sys.argv[1]=="game":
        return game_server()
    if sys.argv[1]=="send":
        return udp(sys.argv[2],int(sys.argv[3]),int(sys.argv[4]))
    p=argparse.ArgumentParser()
    for k in ('node','bins','anyserver'):
        p.add_argument(k,type=lambda x:Path(x).resolve(strict=True))
    p.add_argument("--emulated",type=lambda x:Path(x).resolve(strict=True))
    opt=p.parse_args()
    if not __debug__:
        raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B17")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B17="isolated"))
    os.umask(0o077)
    lock_checks()
    projections=static(opt.node,opt.bins)
    iface="b15c00000017"
    D["lab"](iface,"b15w00000017")
    run("ip","-n","client","addr","add",OTHER+"/24","dev","remote")
    for name,af,addr in (("black_list","inet","192.0.2.166"),("black_list6","inet6","2001:db8::55")):
        run("ipset","create",name,"hash:ip","family",af)
        run("ipset","add",name,addr)
    s=C["scope"](iface,62400)
    s["scope"]["ports"].append(3000)
    root=Path("/tmp/fss-trial."+s["scope"]["id"]+secrets.token_hex(2))
    root.mkdir(mode=0o700)
    try:
        with tempfile.TemporaryDirectory(dir="/tmp") as d,server(),C["services"](Path(d),opt.bins,opt.anyserver) as auth:
            shutil.copy(opt.node,root/"node-tool")
            for f,content in C["launch_files"](opt.bins,opt.emulated).items():
                (root/f).write_bytes(content)
            io=Local(root,D["snapshot"]())
            io.original=io.shell("ipset save black_list")
            io.original6=io.shell("ipset save black_list6")
            env=dict(os.environ,FSS_SHUNT_TRIAL="1")
            ctl=sp.Popen(["busybox","sh",root/"trial.sh","cold-run",root],stdin=sp.PIPE,stdout=sp.PIPE,env=env)
            try:
                assert C["message"](ctl)["status"]=="ready"
                results=matrix(ctl,fixture(auth,D["CAPS"]),s,io)
            finally:
                ctl.communicate(timeout=24)
                assert ctl.returncode==0
                io.clean()
    finally:
        shutil.rmtree(root)
    print(json.dumps(dict(ok=True,projectionCases=len(projections),lockChecks=3,results=results)))

if __name__=="__main__":
    main()
