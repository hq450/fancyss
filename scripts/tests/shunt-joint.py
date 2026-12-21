#!/usr/bin/env python3
"""B20 isolated DNS intersection, shared addresses and UDP 443. No production endpoints."""
import argparse
from copy import deepcopy
import json
import os
from pathlib import Path
import re
import runpy
import socket
import sys
import tempfile

HERE=Path(__file__).resolve().parent
S=runpy.run_path(str(HERE/"shunt-smartdns.py"))
H,O,C,D,B,SS,TV,run=[S[k] for k in ("H","O","C","D","B","SS","TV","run")]
PC=C["OTHER"]
MAC="02:00:00:13:00:20"
scripts=S["scripts"]+[SS.parent/"scripts/ss_dns_joint.sh"]


def clients(dev):
    # Keep the two peers in the disposable client namespace. A second
    # source-policy table sends PC traffic with its own L2 address.
    def ip(*args):
        run("ip","-n","client",*args)
    ip("link","add","link",dev,"name","pc20","address",MAC,"type","macvlan","mode","bridge")
    ip("link","set","pc20","up")
    v6=D["V6"][1]
    ip("-6","addr","del",v6+"/64","dev",dev)
    ip("-6","addr","add",v6+"/64","dev","pc20","nodad")
    ip("addr","add",PC+"/24","dev","pc20")
    for family,addr,gw in (("-4",PC,D["GW"]),("-6",v6,D["LAN6"]+"1")):
        ip(family,"route","add","table","220","default","via",gw,"dev","pc20","onlink")
        ip(family,"rule","add","from",addr,"lookup","220")
    run(*D["CLIENT"],"sysctl","-w","net.ipv4.conf.all.arp_ignore=1","net.ipv4.conf.all.rp_filter=0",
        "net.ipv4.conf.pc20.rp_filter=0")


def inject(name,data):
    return data


def fixture(auth,caps,arch,enabled=True):
    doc=O["fixture"](auth,caps,arch)
    doc["proxyIpv6"]=enabled
    doc["capabilities"]["dnsPlan"]="smartdns" if engine=="smart" else "chinadns-ng"
    p=doc["profiles"]
    a,b=p["devices"]
    b.update(mode=1,match_mode="ip_mac",mac=MAC,mac_hint=MAC,ipv6_mode="mac")
    a["rules"]=[B["rule"]("a",2,domains=["same.test","od.test","sub.gfw.test","deep.local.od.test",
                                           "full:only.fullparent.test","under.white.test","white.test",
                                           "triple.test","shared.test","dual-regular.test"])]
    p["default_acl_mode"]="follow"
    p["default_gate"].update(ingress_mode="chnroute",quic_block=False)
    p["remaining_xray"]["rules"]=[B["rule"]("regular",3,domains=["regular.test","dual-regular.test",
                                             "triple.test","full:regular.od.test","white.test"])]
    return doc


def doh(src,sport,crt):
    import ssl
    import http.client
    six=":" in src
    addr=D["PEER"] if six else D["DEST"]
    ctx=ssl.create_default_context(cafile=crt)
    query=os.urandom(2)+bytes.fromhex("01000001000000000000")+b"\x04same\x04test\x00"+bytes([0,28 if six else 1,0,1])
    with socket.create_connection((addr,443),5,(src,int(sport))) as raw:
        with ctx.wrap_socket(raw,server_hostname="b16.test") as s:
            s.sendall(b"POST /dns-query HTTP/1.1\r\nHost: b16.test\r\nContent-Type: application/dns-message\r\nContent-Length: "+
                      str(len(query)).encode()+b"\r\n\r\n"+query)
            response=http.client.HTTPResponse(s)
            response.begin()
            assert response.status==200 and response.getheader("Content-Type")=="application/dns-message"
            answer=response.read()
            assert answer[:2]==query[:2] and answer[6:8]==b"\x00\x01"
            print(socket.inet_ntop(socket.AF_INET6 if six else socket.AF_INET,answer[-16:] if six else answer[-4:]))


def http(src,sport,name):
    host=D["PEER"] if ":" in src else D["DEST"]
    with socket.socket(socket.AF_INET6 if ":" in src else socket.AF_INET) as s:
        s.settimeout(6)
        s.bind((src,int(sport)))
        s.connect((host,443))
        packet=b"GET / HTTP/1.1\r\nHost: "+name.encode()+b"\r\nConnection: close\r\n\r\n"
        s.sendall(packet)
        result=s.recv(len(packet)+8,socket.MSG_WAITALL)
        assert result.startswith(packet),result[:14]
        print(result[len(packet):].decode())


def execute(io,p,events,doc,scope,mode):
    base=scope["scope"]["first"]
    scope["secondSource"]=PC
    result=dict(engine=engine,path=mode,queries=[],flows=[],stages=[])
    def activate(label):
        nonlocal slot,meta,sets
        io.store(scope,doc)
        status=C["message"](p,"start")
        assert status["status"]=="started",(label,status.get("status"))
        slot=status["slot"]
        meta=io.info(slot)["meta"]
        result["ipv6"]=status["ipv6"]
        result["reason"]=status["reason"]
        assert meta["v4"]["sources"]==[TV,PC]
        sets={}
        for fam,kind in (("v4",1),("v6",28)):
            if not meta[fam]:continue
            names=meta[fam]["sets"]
            for name,key in (("g","gfwlist"),("o","shunt_od_dyn6" if kind==28 else "shunt_od_dyn"),("w","white_list")):
                st=names[key]
                assert re.fullmatch(r"F15[46]_[a-f0-9]{12}_s\d+",st)
                sets[(kind,name)]=st
        cfg=io.text(slot,"dns.conf")
        assert ("group-ipset-also gfw" if engine=="china" else "ipset-on-hit-extra4 ") in cfg
        regular=io.text(slot,"ondemand/regular.tokens").splitlines()
        assert "domain:shared.test" not in regular
        result["stages"].append(dict(label=label,regular=regular))
        print(engine,label,status["ipv6"],file=sys.stderr,flush=True)
        io.isolated()
    def clear(swap=False):
        if swap:
            for key,st in sets.items():
                if key[1]!="w":H["edit_set"](io,st,"swap")
        io.shell("set -e; "+"; ".join("ipset flush "+st for (kind,key),st in sets.items() if not swap or key=="w"))
    def contents():
        raw=io.shell("set -e; "+"; ".join("ipset save "+st for st in sets.values()))
        entries={st:[] for st in sets.values()}
        for line in raw.splitlines():
            if line.startswith("add "):
                st,ip=line.split()[1:3]
                entries[st].append(ip)
        return {str(kind)+key:sorted(entries[st]) for (kind,key),st in sets.items()}
    def lookup(host,kind,want,phase="cold",transport="udp"):
        before=len(events.read_text().splitlines())
        records=H["client"](host,kind,transport,base+len(result["queries"]))
        new=events.read_text().splitlines()[before:]
        blocked=kind==28 and not result["ipv6"] and want!="w" and want!=""
        expected=[] if blocked else sorted((H["DIRECT"] if want in ("w","") and host!="cdn.white.test" else H["TARGETS"])[kind])
        assert records==expected,(phase,host,kind,records,expected,new)
        source="local" if want in ("w","") else "socks6" if mode.startswith("forward") else "socks4"
        if phase in ("warm","reloaded") or blocked:source=""
        assert new==([f"{host} {kind} {source}"] if source else []),(phase,host,new,source)
        members=contents()
        for k,ips in members.items():
            assert ips==(records if k[:-1]==str(kind) and k[-1] in want else []),(host,phase,kind,want,members)
        result["queries"].append(dict(phase=phase,name=host,qtype=kind,transport=transport,upstream=source,answer=records,members=members))
    def flow(label,device,six,host,action,entry=False,udp=False):
        src=D["V6"][int(device=="pc")] if six else PC if device=="pc" else TV
        sport=base+72+len(result["flows"])
        assert sport<=base+127
        before=C["filter_stats"](meta,io.count(),src)
        if udp:
            actual=D["client"](src,sport,"block")
        else:
            actual=run(*D["CLIENT"],sys.executable,"-BS",__file__,"http",src,str(sport),host).decode().strip()
        after=C["filter_stats"](meta,io.count(),src)
        counts={k:[a-b for a,b in zip(after[k],before[k])] for k in after}
        denied=action=="reject"
        expected=[0,1,int(not entry),0,int(entry),int(denied)] if udp else [1,0,0,int(entry),0,0]
        assert counts[device]==expected and not any(any(v) for k,v in counts.items() if k!=device),(label,src,actual,counts)
        assert actual==("none" if denied else action),(label,device,actual,action,counts)
        hits=[line for line in io.log(slot).splitlines() if ":"+str(sport)+" accepted " in line]
        assert len(hits)==int(entry),(label,hits)
        inbound=""
        if hits:
            inbound=next(row["inboundTag"]for row in meta["v6" if six else "v4"]["rows"] if row["deviceId"]==device)
            assert "["+inbound+" " in hits[0] and action+"]" in hits[0],hits
        result["flows"].append(dict(stage=label,device=device,family=6 if six else 4,protocol="udp" if udp else "tcp",
                                     host=host,action=action,arrival=actual,inbound=inbound,counts=counts[device]))
    slot=meta=sets=None
    activate("A-then-B")
    families=[False,True] if result["ipv6"] else [False]
    clear()
    result["bypass"]=[]
    for v6 in families:
        src=D["V6"][0] if v6 else TV
        before=events.stat().st_size
        addr=run(*D["CLIENT"],sys.executable,"-BS",__file__,"doh",src,str(base+65+int(v6)),events.parent/"lab.crt").decode().strip()
        assert addr==(D["PEER"] if v6 else D["DEST"])
        assert not any(contents().values()) and events.stat().st_size==before
        result["bypass"].append(dict(transport="DoH",answer=addr,gatewayQueries=0,filled=False))
        flow("client-doh","tv",v6,"same.test","direct")
        flow("client-cache","tv",v6,"same.test","direct")
        flow("ip-literal","tv",v6,addr,"direct")
    for host,want in [("same.test","go"),("triple.test","go"),("od.test","o"),("sub.od.test","go"),("sub.gfw.test","go"),
                      ("gfw.test","g"),("only.fullparent.test","go"),("child.only.fullparent.test","g"),
                      ("regular.test","g"),("dual-regular.test","go"),("regular.od.test","go"),
                      ("child.regular.od.test","o"),("white.test","w"),("under.white.test","w"),
                      ("white.od.test","w"),("local.od.test",""),("deep.local.od.test","o")]:
        for kind in (1,28):
            clear()
            lookup(host,kind,want)
    for v6 in families:
        clear(True)
        lookup("same.test",28 if v6 else 1,"go","warm","tcp")
        flow("intersection","tv",v6,"same.test","proxy2",True)
        flow("intersection","pc",v6,"same.test","proxy1",True)
    ids=io.info(slot)["owners"]
    assert C["message"](p,"dns-reload")=={"status":"dns-reloaded"}
    current=io.info(slot)["owners"]
    assert ids[0]==current[0] and ids[1]!=current[1]
    for v6 in families:
        clear(True)
        lookup("same.test",28 if v6 else 1,"go","reloaded")
        flow("after-reload","pc",v6,"same.test","proxy1",True)
        flow("after-reload","tv",v6,"same.test","proxy2",True)
    profiles=doc["profiles"]
    a,b=profiles["devices"]
    # Both devices now consume a common OD pool. Preserve an independent
    # GFW consumer, without admitting a third test source.
    spare=deepcopy(b)
    spare.update(id="gfw",name="gfw",ip="192.0.2.30",port_slot=3343,mac="02:00:00:13:00:30",mac_hint="02:00:00:13:00:30")
    b["mode"]=7
    b["rules"]=[B["rule"]("pc-rule",3,domains=["shared.test","pc-only.test"])]
    b["gate"].update(quic_block=True,udp=False)
    profiles["devices"]=[b,a,spare]
    profiles["remaining_xray"]["rules"][0]["custom_domains"].remove("dual-regular.test")
    activate("B-then-A")
    assert not any(contents().values()),"stale learned members"
    for v6 in families:
        kind=28 if v6 else 1
        clear()
        flow("before-cdn","pc",v6,"","direct",udp=True)
        lookup("dual-regular.test",kind,"o","removed","tcp")
        clear()
        lookup("shared.test",kind,"o","cdn")
        flow("shared","pc",v6,"shared.test","proxy3",True)
        flow("shared","tv",v6,"shared.test","proxy2",True)
        flow("other-host","pc",v6,"unrelated.test","direct",True)
        flow("other-host","tv",v6,"unrelated.test","direct",True)
        clear()
        lookup("only-a.od.test",kind,"o","a-only")
        flow("another-device","pc",v6,"only-a.od.test","direct",True)
        flow("cdn-reject","pc",v6,"","reject",udp=True)
        flow("cdn-allow","tv",v6,"","direct",True,True)
        clear()
        lookup("cdn.white.test",kind,"w","white-cold")
        clear()
        lookup("only-a.od.test",kind,"o","warm")
        lookup("cdn.white.test",kind,"ow","warm","tcp")
        flow("white-wins","pc",v6,"","direct",udp=True)
        flow("white-wins","tv",v6,"only-a.od.test","direct")
    profiles["devices"]=[a,b,spare]
    b["gate"]["quic_block"]=False
    profiles["remaining_xray"]["rules"][0]["custom_domains"].append("dual-regular.test")
    activate("restore")
    assert not any(contents().values())
    for v6 in families:
        clear()
        lookup("dual-regular.test",28 if v6 else 1,"go","restored")
        flow("disabled","pc",v6,"","direct",udp=True)
        flow("restored","tv",v6,"shared.test","proxy2",True)
        flow("restored","pc",v6,"shared.test","proxy3",True)
    io.isolated()
    assert C["message"](p,"status")["status"]=="healthy"
    return result


def main():
    global engine
    if sys.argv[1]=="doh":return doh(*sys.argv[2:])
    if sys.argv[1]=="http":
        return http(*sys.argv[2:])
    parser=argparse.ArgumentParser()
    for name in ("node","bins","anyserver"):
        parser.add_argument(name,type=lambda s:Path(s).resolve(strict=True))
    parser.add_argument("--engine",choices=["china","smart"])
    opt=parser.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B20")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B20="isolated"))
    os.umask(0o077)
    iface="b15c00000020"
    D["lab"](iface,"b15w00000020")
    clients("remote")
    for name,af in (("black_list","inet"),("black_list6","inet6")):
        run("ipset","create",name,"hash:ip","family",af)
    results=[]
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        tmp=Path(folder)
        with H["authorities"](tmp) as events,C["services"](tmp,opt.bins,opt.anyserver,dns=True,joint=True) as auth:
            for engine in ([opt.engine] if opt.engine else ["china","smart"]):
                for mode,enabled in [("direct",True),("forward",False),("direct",False),("forward",True)]:
                    scope=C["scope"](iface,62000+len(results)*150)
                    doc=fixture(auth,D["CAPS"],"mtk",enabled)
                    results.append(H["trial"](opt,scope,events,doc,mode,globals()))
    print(json.dumps(dict(ok=True,results=results)))


if __name__=="__main__":
    main()
