#!/usr/bin/env python3
"""B14. python3 -BS scripts/tests/shunt-udp4.py NODE_TOOL PROC_TOOL XRAY
All networking, address lists, locks and listeners live in new namespaces.
"""
import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import runpy
import secrets
import select
import shutil
import socket
import subprocess as sp
import sys
import tempfile
import threading
import time

HERE = Path(__file__).resolve().parent
KIT = HERE / "fixtures/shunt-v2-b14"
SS = HERE.parents[1] / "fancyss/ss"
TCP = runpy.run_path(str(HERE/"shunt-tcp4.py"))
B = TCP["B11"]
TV, MAC, DEST, GW = [TCP[k] for k in ("TV","MAC","DEST","GW")]
PORTS = [3478,50000,443]
run = TCP["run"]
WAN = ["ip","netns","exec","wan"]
CLIENT = ["ip","netns","exec","client"]
GROUPS = {"overseas":(), "domestic":("chnroute",), "overlap":("black_list","white_list"),
          "force":("black_list","chnroute"), "home":("gfwlist","black_list")}


def endpoints(address):
    """All three authenticated test exits are restricted to this echo only."""
    server = dict(log={"loglevel":"warning"}, inbounds=[], routing={"rules":[]},
                  outbounds=[{"tag":"deny","protocol":"blackhole"}])
    fragments = []
    for n in ("1","2","3"):
        tag, port = "proxy"+n, 38730+int(n)
        auth = dict(method="aes-128-gcm",password=secrets.token_hex(24))
        endpoint = dict(address=address,port=port,**auth)
        fragments.append(dict(tag=tag,protocol="shadowsocks",settings={"servers":[endpoint]}))
        server["inbounds"].append(dict(tag="ss"+n,listen=address,port=port,protocol="shadowsocks",
                                        settings=dict(network="udp",**auth)))
        allow = dict(network="udp",ip=[address],port="3478,50000,443")
        server["routing"]["rules"].append(dict(type="field",inboundTag=["ss"+n],outboundTag=tag,**allow))
        server["outbounds"].append(dict(tag=tag,protocol="freedom",sendThrough="127.14.0."+n,
            settings=dict(finalRules=[dict(action="allow",**allow),dict(action="block")])))
    return fragments,server


def echo(address,token):
    return ("PEER=%r\nTOKEN=%r\n"%(address,token)+(KIT/"echo.py").read_text()).encode()


def request(binary,fragments,u,q,kind="new",tv=TV,mac=MAC,subnet="192.0.2.0/24"):
    doc = TCP["scenario"](tv,mac,subnet)
    p = doc["profiles"]
    a,b = p["devices"]
    a["rules"] = [B["rule"]("game",3,ports="50000",net="udp")]
    a["gate"].update(ports="custom",custom_ports="3478",udp=bool(u),quic_block=bool(q),
                     legacy_udp_port_coupling=kind=="old")
    b["gate"].update(udp=True,quic_block=True)
    p["default_gate"].update(udp=True,quic_block=True)
    if kind in ("direct","game","home"):
        a.update(mode={"direct":0,"game":3,"home":6}[kind],port_slot=None)
    elif kind=="off":
        b["gate"]["udp"] = p["default_gate"]["udp"] = False
    elif kind=="reverse":
        p["devices"].reverse()
    elif kind=="shared":
        a["enabled"] = b["enabled"] = False
    for item,ob in zip(doc["nodes"],fragments):
        item["configDigest"] = B["digest"](B["encode"](ob))
    plan = B["invoke"](binary,"shunt-plan",doc)
    required = {o["tag"] for o in plan["outbounds"]}
    return dict(snapshot=doc,plan=plan,outbounds=[o for o in fragments if o["tag"] in required])


def lab():
    run("mount","-t","tmpfs","tmpfs","/run")
    Path("/run/lock").mkdir()
    for name in ("fancyss.lock","fancyss-online-update.lock","koolss.lock","fss_shunt_hot_reload.lock"):
        Path("/run/lock",name).touch()
    run("ip","link","set","lo","up")
    run("sysctl","-w","net.ipv4.ip_forward=1")
    for name,iface,addr,gw in (("client","lan14",TV,GW),("wan","wan14",DEST,"198.51.100.1"),
                               ("guest","guest14","192.0.3.20","192.0.3.1")):
        run("ip","netns","add",name)
        run("ip","link","add",iface,"type","veth","peer","name","remote")
        run("ip","link","set","remote","netns",name)
        run("ip","addr","add",gw+"/24","dev",iface)
        run("ip","link","set",iface,"up")
        other = ["ip","-n",name]
        run(*other,"link","set","lo","up")
        if name=="client":
            run(*other,"link","set","remote","address",MAC)
        run(*other,"addr","add",addr+"/24","dev","remote")
        run(*other,"link","set","remote","up")
        run(*other,"route","add","default","via",gw)
    run("ipset","create","ignlist","hash:net")
    run("iptables","-N","SHADOWSOCKS")
    run("iptables","-A","SHADOWSOCKS","-i","lan14","-j","REJECT")
    run("iptables","-A","FORWARD","-p","udp","--dport","443","-j","SHADOWSOCKS")
    run("iptables","-A","FORWARD","-p","udp","--dport","443","-j","ACCEPT")
    run("iptables","-t","nat","-A","PREROUTING","-i","lan14","-p","udp","--dport","53",
        "-j","DNAT","--to-destination",GW+":53")
    for proto in ("udp","tcp"):
        threading.Thread(target=dns,args=(proto,),daemon=True).start()


def dns(proto):
    s = socket.socket(socket.AF_INET,socket.SOCK_DGRAM if proto=="udp" else socket.SOCK_STREAM)
    s.bind((GW,53))
    if proto=="tcp":
        s.listen()
    while True:
        if proto=="tcp":
            conn,_=s.accept()
            data=conn.recv(33,socket.MSG_WAITALL)[2:]
        else:
            data,addr=s.recvfrom(512)
        ans=data[:2]+bytes.fromhex("81800001000100000000")+data[12:]+bytes.fromhex("c00c000100010000003c0004c0000201")
        if proto=="tcp":
            conn.sendall(len(ans).to_bytes(2,"big")+ans)
            conn.close()
        else:
            s.sendto(ans,addr)


def prepare(opt,root,packet,sc):
    shutil.copy(opt.node,root/"node-tool")
    (root/"scope.json").write_bytes(B["encode"](sc))
    (root/"xray-request.json").write_bytes(B["encode"](packet))
    for name in ("ss_shunt_trial.sh","ss_shunt_udp4.sh"):
        data=(SS/name).read_text().replace("/koolshare/bin/proc-tool",str(opt.proc)).replace("/koolshare/bin/xray",str(opt.xray))
        (root/name).write_text(data)


@contextmanager
def trial(opt,packet,sc,fail=None,stale=False,interrupt=False):
    root = Path("/tmp/fss-trial."+sc["id"]+secrets.token_hex(2))
    root.mkdir(mode=0o700)
    try:
        with control(opt,root,packet,sc,fail,stale,interrupt) as result:
            yield result
    finally:
        shutil.rmtree(root)


@contextmanager
def control(opt,root,packet,sc,fail,stale,interrupt):
    prepare(opt,root,packet,sc)
    if stale:
        (root/("F14_"+sc["id"]+"_s1.owned")).touch()
    command=["busybox","sh",root/"ss_shunt_trial.sh"]
    env=dict(os.environ,FSS_SHUNT_TRIAL="1")
    before=state()
    p=sp.Popen([*command,"udp4-run",root],stdin=sp.PIPE,stdout=sp.PIPE,env=env)
    try:
        assert select.select([p.stdout],[],[],12)[0]
        line=p.stdout.readline()
        if fail:
            assert line!=b"udp4: ready\n" and p.wait()==fail, (line,p.returncode)
            yield
        else:
            assert line==b"udp4: ready\n", (line,p.poll())
            yield root,json.loads((root/"udp4/udp4.json").read_bytes())
    finally:
        if interrupt and p.poll() is None:
            p.kill()
        output=p.communicate(timeout=12)[0]
        if interrupt:
            assert p.returncode==-9 and (root/"udp4.owned").exists()
        elif not fail:
            assert p.returncode==0 and b"restored" in output,output
        assert b"clean" in run(*command,"udp4-recover",root,env=env)
        after=state()
        assert after==before,[(i,str(x)[-230:],str(y)[-230:]) for i,(x,y) in enumerate(zip(before,after)) if x!=y]


def state():
    return ([run("iptables","-t",table,"-S") for table in ("nat","mangle","filter")],run("ip","rule"),run("ip","-4","route","show","table","all"),
            run("ipset","save"),run("ip","-6","rule"))


def counts(meta):
    result={}
    for table in ("mangle","filter"):
        lines=run("iptables","-t",table,"-nvxL").decode().splitlines()
        for line in lines:
            cols=line.split()
            if line.startswith("Chain "):
                chain=cols[1]
            elif cols and cols[0].isdigit() and chain.startswith(meta["root"]):
                result[chain,cols[2]]=result.get((chain,cols[2]),0)+int(cols[0])
    return result


def delta(meta,after,before):
    def n(table,target):
        key=(table,target)
        return after.get(key,0)-before.get(key,0)
    return [dict(id=r["deviceId"],m=n(meta["mangle"],r["mangle"]),f=n(meta["filter"],r["filter"]),
                 proxy=n(r["mangle"],"TPROXY"),reject=n(r["filter"],"REJECT")) for r in meta["rows"]]


def matrix():
    for u in (0,1):
        for q in (0,1):
            yield "new",u,q,["overseas","domestic","overlap","force"]
            yield "direct",u,q,["overseas"]
    yield "old",1,0,["overseas"]
    yield "old",1,1,["overseas"]
    yield "off",0,1,["overseas"]
    yield "game",1,0,["overseas","domestic"]
    yield "home",1,1,["overseas","home"]
    yield "reverse",1,1,["overseas"]
    yield "shared",1,1,["overseas"]


def expected(kind,u,q,group,port):
    if kind=="direct" or group in ("domestic","overlap","home","ignore"):
        return "direct"
    if port==443 and q:
        return "none"
    if not u or (kind=="old" and port!=3478):
        return "direct"
    if kind in ("game","home","reverse"):
        return "proxy1"
    return "proxy3" if port==50000 or kind=="shared" else "proxy2"


def sequences(kind,u,q,group):
    yield from [[p] for p in PORTS]
    if group=="overseas" and ((kind=="new" and not q) or (kind in ("old","game") and not q)):
        yield [3478,50000]
        yield [50000,3478]


def decode_probe(data):
    return [(int(port),role,int(nat)) for port,role,nat in [line.split() for line in data.decode().splitlines()]]


def verify(kind,u,q,group,ports,results,stats):
    want=[expected(kind,u,q,group,p) for p in ports]
    assert [r[0] for r in results]==ports
    actual=[r[1] for r in results]
    assert actual==want or (len(want)==2 and all(x.startswith("proxy") for x in want)
                           and actual==[want[0],want[0]]), (kind,u,q,group,ports,actual,want)
    if group=="ignore":
        assert all(not r["m"] and not r["f"] for r in stats)
        return
    assert stats[0]["m"]==len(ports) and stats[0]["proxy"]==sum(x.startswith("proxy") for x in want), stats
    assert stats[0]["reject"]==want.count("none"), stats
    assert stats[0]["f"]==sum(p==443 and not r.startswith("proxy") for p,r in zip(ports,want)),stats
    assert all(not r["m"] and not r["f"] for r in stats[1:]),stats

def execute(opt,fragments,token,probe):
    records=[]
    sport=61300
    for k,(kind,u,q,groups) in enumerate(matrix()):
        packet=request(opt.node,fragments,u,q,kind)
        sc=TCP["scope"](iface="lan14",token=secrets.token_hex(6))
        sc.update(ports=PORTS,first=sport,last=sport+31)
        if k==0:
            # Refuse DNS, a forged plan and an existing, unrelated set.
            inp=dict(snapshot=packet["snapshot"],plan=packet["plan"],scope=dict(sc,ports=[53,443]))
            with tempfile.TemporaryDirectory() as path:
                def reject():
                    B["invoke"](opt.node,"shunt-udp4",inp,"--output-dir",path+"/bad",ok=False)
                    assert not Path(path,"bad").exists()
                reject()
                inp.update(scope=sc,plan=dict(packet["plan"],ipv4={}))
                reject()
            prior="F14_"+sc["id"]+"_s1"
            run("ipset","create",prior,"hash:ip")
            with trial(opt,packet,sc,75):
                pass
            with trial(opt,packet,sc,75,stale=True):
                pass
            run("ipset","destroy",prior)
            run("ip","rule","add","pref","10014","table","main")
            with trial(opt,packet,sc,70):
                pass
            run("ip","rule","del","pref","10014","table","main")
            with trial(opt,packet,sc,interrupt=True) as (root,meta):
                assert (root/"worker").is_file()
        if k==6:
            run("ip","route","add","local","default","dev","lo","table","310")
            run("ip","rule","add","fwmark","7","table","310")
        with trial(opt,packet,sc) as (root,meta):
            assert [row["deviceId"] for row in meta["rows"]]==[e["deviceId"] for e in packet["plan"]["ipv4"]["entries"]]
            assert meta["requiresUdpRoute"]==(kind!="off")
            assert (root/"rule.owned").exists()==(k<6 and kind!="off")
            if k==4:
                for dst,proto in [(DEST,"dns"),(GW,"tcpdns")]:
                    assert run(*CLIENT,probe,TV,str(sport),dst,proto)==b"DNS OK\n"
                    sport+=1
                guest=run("ip","netns","exec","guest",probe,"192.0.3.20",str(sport),DEST,"443",
                          input=token.encode())
                assert decode_probe(guest)[0][1]=="direct"
                sport+=1
                assert not any(counts(meta).values())
                groups=groups+["ignore"]
                # Non-transparent traffic to a trial listener is dropped.
                def dropped():
                    data=run("iptables","-nvxL","INPUT").decode().splitlines()
                    return sum(int(c[0]) for c in map(str.split,data) if c and c[0].isdigit() and c[2]=="DROP")
                old=dropped()
                run(*CLIENT,sys.executable,"-BS","-c","import socket;socket.socket(2,2).sendto(b'check',('192.0.2.1',3341))")
                assert dropped()==old+1 and not any(counts(meta).values())
            for group in groups:
                names=["ignlist"] if group=="ignore" else [meta["sets"][s] for s in GROUPS[group]]
                for name in names:
                    run("ipset","add",name,DEST)
                for ports in sequences(kind,u,q,group):
                    before=counts(meta)
                    result=decode_probe(run(*CLIENT,probe,TV,str(sport),DEST,*map(str,ports),input=token.encode()))
                    stats=delta(meta,counts(meta),before)
                    try:
                        verify(kind,u,q,group,ports,result,stats)
                    except AssertionError:
                        print(kind,u,q,group,ports,result,stats,file=sys.stderr)
                        if (root/"access.log").exists():
                            print((root/"access.log").read_text()[-400:],file=sys.stderr)
                        raise
                    records.append(dict(case=kind,udp=u,quic=q,group=group,sport=sport,out=result,hit=stats[0]))
                    sport+=1
                for name in names:
                    run("ipset","del",name,DEST)
            log = root/"access.log"
            text = log.read_text() if log.exists() else ""
            hits = re.findall(r"from (?:udp:)?192\.0\.2\.10:(\d+) accepted udp:198\.51\.100\.99:(\d+) \[([\w-]+) (?:->|>>|==>) (proxy[123])\]",text)
            assert len(hits)==len(text.splitlines())
            for row in records:
                if row["sport"]<sc["first"]:
                    continue
                chosen=[(p,role) for p,role,_ in row["out"] if role.startswith("proxy")]
                routes=[(int(p),exit_tag) for s,p,tag,exit_tag in hits if int(s)==row["sport"]]
                assert routes==chosen or routes==chosen[:1]
                row["access"]=routes
            assert all(tag==meta["rows"][0]["inboundTag"] for _,_,tag,_ in hits)
    return records


def main():
    p=argparse.ArgumentParser()
    for key in ("node","proc","xray"):
        p.add_argument(key,type=lambda x:Path(x).resolve(strict=True))
    opt=p.parse_args()
    if not __debug__:
        raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B14")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B14="isolated"))
    os.umask(0o077)
    lab()
    fragments,server=endpoints(DEST)
    token=secrets.token_hex(16)
    with tempfile.TemporaryDirectory(dir="/tmp") as temp:
        path=Path(temp)
        probe=path/"probe"
        run("cc","-O2","-Wall","-Werror",KIT/"probe.c","-o",probe)
        (path/"server.json").write_bytes(B["encode"](server))
        (path/"echo.py").write_bytes(echo(DEST,token))
        with sp.Popen([*WAN,sys.executable,"-BS",path/"echo.py"],stdout=sp.PIPE) as peer, \
             sp.Popen([*WAN,opt.xray,"run","-c",path/"server.json"],stdout=sys.stderr) as xray:
            try:
                assert peer.stdout.readline()==b"ready\n"
                time.sleep(.12)
                assert xray.poll() is None
                results=execute(opt,fragments,token,probe)
            finally:
                xray.terminate()
                peer.terminate()
                events=peer.communicate(timeout=5)[0].decode().splitlines()
        wanted=["%d %d-%d %s %d"%(port,r["sport"],i,role,nat)
                for r in results for i,(port,role,nat) in enumerate(r["out"]) if role!="none"]
        assert all(events.count(e)==1 for e in wanted)
        extra=[e for e in events if e not in wanted]
        assert len(extra)==1 and extra[0].startswith("443 ") and " direct " in extra[0]
        print(json.dumps(dict(ok=True,records=results,echo=len(events),restored=True,
            controls=["guest","dns","tcpdns","ignlist","dns_scope_rejected","stale_plan","set_collision","route_collision","310_reuse",
                      "stale_marker","controller_sigkill","direct_listener_drop","access_log"])))

if __name__=="__main__":
    main()
