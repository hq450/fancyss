#!/usr/bin/env python3
"""B18. Linux-only isolated resolver tests. NODE BIN_DIR ANYSERVER.
The resolver under test is BIN_DIR/chinadns-ng. dnsmasq runs in DNS-only mode.
"""
import argparse
from contextlib import contextmanager
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import select
import shutil
import socket
import socketserver
import struct
import subprocess as sp
import sys
import tempfile
import threading
import time
import runpy

HERE=Path(__file__).resolve().parent
O=runpy.run_path(str(HERE/"shunt-ondemand.py"))
C=O["C"]
D=C["D"]
SS,B,TV,CLIENT,WAN,run=[C[k] for k in ("SS","B","TV","CLIENT","WAN","run")]
SCRIPT=SS.parent/"scripts/ss_dns_chinadns.sh"
TARGETS={1:["198.51.100.98",D["DEST"]],28:[D["PEER"],"2001:db8:15:2::3"]}
DIRECT={1:["198.51.100.88"],28:["2001:db8:15:2::88"]}


def exact(stream,n):
    buf=b''
    while len(buf)<n:
        part=stream.recv(n-len(buf))
        if not part:
            raise EOFError
        buf+=part
    return buf


def answer(packet,source,event_file):
    pos=12
    parts=[]
    while packet[pos]:
        end=pos+1+packet[pos]
        parts.append(packet[pos+1:end].decode().lower())
        pos=end
    kind=struct.unpack('!H',packet[pos+1:pos+3])[0]
    name='.'.join(parts)
    assert name.endswith(".test") and kind in (1,28)
    ips=(TARGETS if source.startswith("socks") or name=="cdn.white.test" else DIRECT)[kind]
    with open(event_file,'a') as events:
        print(name,kind,source,file=events)
    response=packet[:2]+struct.pack("!HHHHH",0x8180,1,len(ips),0,0)+packet[12:pos+5]
    for ip in ips:
        raw=ipaddress.ip_address(ip).packed
        response+=b"\xc0\x0c"+struct.pack("!HHIH",kind,1,600,len(raw))+raw
    return response


def upstream(events):
    class TCP(socketserver.BaseRequestHandler):
        def handle(self):
            try:
                while True:
                    data=exact(self.request,int.from_bytes(exact(self.request,2),'big'))
                    kind={"127.15.0.1":"socks4","2001:db8:15:2::a1":"socks6",
                          "127.15.0.3":"socks4-backup","2001:db8:15:2::a3":"socks6-backup"}.get(self.client_address[0],"unproxied")
                    r=answer(data,kind,events)
                    self.request.sendall(len(r).to_bytes(2,'big')+r)
            except (ConnectionError,EOFError):
                pass

    class UDP(socketserver.BaseRequestHandler):
        def handle(self):
            data,server=self.request
            server.sendto(answer(data,"local",events),self.client_address)

    class TCP6(socketserver.ThreadingTCPServer):
        address_family=socket.AF_INET6

    for family,host in ((socketserver.ThreadingTCPServer,D["DEST"]),(TCP6,D["PEER"])):
        tcp=family((host,39555),TCP)
        threading.Thread(target=tcp.serve_forever,daemon=True).start()
    udp=socketserver.UDPServer((D["DEST"],39556),UDP)
    print('ready',flush=True)
    udp.serve_forever()


@contextmanager
def authorities(folder):
    events=folder/"events"
    events.touch()
    p=sp.Popen([*WAN,sys.executable,"-BS",__file__,"serve",events],stdout=sp.PIPE)
    try:
        assert select.select([p.stdout],[],[],5)[0] and p.stdout.readline()==b"ready\n"
        yield events
    finally:
        p.terminate()
        p.wait(timeout=5)


def client(name,qtype,proto,sport):
    args=["dig","+time=4","+tries=1","+noedns","+nocookie","+noall","+answer","+comments",
          "+tcp" if proto=="tcp" else "+notcp","-b",TV+"#"+str(sport),"@192.0.2.1",
          name+".","A" if qtype==1 else "AAAA"]
    resp=run(*CLIENT,*args).decode()
    assert 'status: NOERROR' in resp,(name,qtype,proto,resp[:160])
    return sorted([l.split()[-1] for l in resp.splitlines() if l and not l.startswith(";")])


def fixture(auth,caps,arch,enabled=True):
    doc=O["fixture"](auth,caps,arch)
    doc["proxyIpv6"]=enabled
    tv,pc=doc["profiles"]["devices"]
    pc["enabled"]=False
    tv["rules"]=[B["rule"]("after-dns",2,ports="22",net="tcp"),
                 B["rule"]("sites",2,domains=["od.test","full:only.test"])]
    return doc


def edit_set(io,name,op):
    assert re.fullmatch('F15[46]_[0-9a-f]{12}_s[0-9]+',name)
    if op=="empty":
        io.shell("ipset flush "+name)
    else:
        alt=name+"_r"
        fam="inet6" if name.startswith("F156") else "inet"
        io.shell("set -e; ipset create "+alt+" hash:ip family "+fam+" hashsize 64 maxelem 65536 timeout 86400; "
                 "trap 'ipset destroy "+alt+"' EXIT; ipset swap "+name+" "+alt)


def case(io,proc,events,doc,s,mode,smart=None):
    io.store(s,doc)
    status=C["message"](proc,'start')
    assert status["status"]=="started",status
    slot=status["slot"]
    info=io.info(slot)
    meta=info['meta']
    v6=status["ipv6"]
    assert v6==(doc["proxyIpv6"] and doc["capabilities"]["policyRoutingV6"])
    cfg=io.text(slot,"dns.conf")
    if smart:
        smart["check_conf"](cfg,v6,mode)
    else:
        assert "group ondemand\n" in cfg and "proxy-group ondemand,gfw,black,router" in cfg
        assert ("no-ipv6 tag:ondemand" in cfg)!=v6
        assert 'group-dnl-exact ' in cfg and "group-ipset-on-hit" in cfg
        fdns="tcp://2001:db8:15:2::2#39555" if mode.startswith("forward") else "tcp://198.51.100.99#39555"
        assert cfg.count("group-upstream "+fdns)==3
    assert ('cache-size=0' in io.text(slot,"front.conf"))
    names={1:meta["v4"]["sets"]["shunt_od_dyn"]}
    if v6:names[28]=meta["v6"]["sets"]["shunt_od_dyn6"]
    if smart:
        for qtype,st in names.items():
            assert ("ipset-on-hit"+("4" if qtype==1 else "6")+" "+st) in cfg
    else:
        assert ('group-ipset '+','.join(names.values())+'\n') in cfg
    assert all(re.fullmatch("F15[46]_[0-9a-f]{12}_s[0-9]+",x) for x in names.values())
    checks=[]
    out=dict(path=mode,ipv6=v6,reason=status['reason'],queries=checks,flows=[],coldReload=False)
    start=s["scope"]["first"]
    def verify(phase,name,qtype,proto,source,net=False):
        offset=len(checks)
        count=len(events.read_text().splitlines())
        lookup=smart["client"] if smart else client
        actual=lookup(name,qtype,proto,start+offset)
        added=events.read_text().splitlines()[count:]
        expected=sorted((DIRECT if source=="local" else TARGETS)[qtype]) if source else []
        assert actual==expected,(phase,name,proto,qtype,source,actual)
        if net:
            origin=("socks6" if mode.startswith("forward") else "socks4") if source=="socks" else source
            assert added==[f"{name.lower()} {qtype} {origin}"],(phase,name,added)
        else:
            assert not added,(phase,name,added)
        members={}
        for kind,setname in names.items():
            saved=io.shell("ipset save "+setname)
            ips=sorted(x.split()[2]for x in saved.splitlines()if x.startswith("add "))
            if source=="socks" and name not in ("gfw.test","router.test","black.test") and kind==qtype:
                assert ips==actual,(phase,name,kind,ips,actual)
            assert set(ips)<=set(TARGETS[kind])
            members[str(kind)]=ips
        checks.append(dict(phase=phase,name=name,qtype=qtype,transport=proto,answer=actual,
                           upstream=origin if added else "",members=members))
    def clear(op):
        for setname in names.values():
            edit_set(io,setname,op)
            assert "add " not in io.shell("ipset save "+setname)
    def route(expected):
        for ip in [TV]+([D['V6'][0]]if v6 else []):
            out['flows'].append(O['expect_route'](io,slot,meta,ip,start+80+len(out['flows']),22,expected))
    def pair(phase,proto,network):
        for qtype in (1,28):
            eligible=qtype==1 or v6
            verify(phase,proto+".od.test",qtype,proto,"socks" if eligible else "",eligible and network)
    def identity():
        return io.text(slot,"worker"),io.text(slot,"dns.worker")
    ident=identity()
    clear('empty')
    route("direct")
    for proto in ("udp","tcp"):
        clear('empty')
        pair("cold",proto,True)
        pair("warm",proto,False)
        route("proxy2")
        clear("empty")
        route("direct")
        pair("warm-empty",proto,False)
        route("proxy2")
        clear("swap")
        pair("warm-new-set",proto,False)
        route("proxy2")
    assert identity()==ident
    reload_status=C["message"](proc,"dns-reload")
    assert reload_status=={"status":"dns-reloaded"}
    core,dns=identity()
    assert core==ident[0] and dns!=ident[1]
    after=io.text(slot,"dns.conf")
    if smart:
        smart["check_reload"](io,slot,cfg,after)
    else:
        assert io.shell("test -s "+str(io.root)+"/"+slot+"/dns.cache && echo yes")=="yes"
        assert after==cfg.replace("cache 128","cache 256") and "cache 256" in after
    out['coldReload']=True
    for proto in ("udp","tcp"):
        clear("swap")
        pair("import",proto,False)
        clear("empty")
        pair("import-warm",proto,False)
        route("proxy2")
    clear("empty")
    for name in ("direct.test","node.test","bootstrap.test","airport.test","white.test","child.only.test"):
        for qtype in (1,28):
            verify("direct",name,qtype,"udp","local",True)
    for name in ("black.test","router.test","gfw.test"):
        for qtype in (1,28):
            eligible=qtype==1 or v6
            verify("legacy",name,qtype,"tcp","socks" if eligible else "",eligible)
    if smart:
        smart["priority"](verify,clear,v6,io,names)
    verify("block","ads.test",1,"udp","",False)
    assert all("add " not in io.shell("ipset save "+st) for st in names.values())
    for qtype in (1,28):
        eligible=qtype==1 or v6
        verify("exact","only.test",qtype,"tcp","socks" if eligible else "",eligible)
    route("proxy2")
    io.isolated()
    assert C["message"](proc,"status")["status"]=="healthy"
    print(mode,v6,len(checks),len(out['flows']),file=sys.stderr,flush=True)
    return out

def checks(folder,bins):
    od=folder/"ondemand"
    od.mkdir(mode=0o700)
    (od/"receipt.json").write_text(json.dumps(dict(ok=True,sets=[dict(name="shunt_od_dyn")],filterOnDemandAAAA=True)))
    (od/"shunt_ondemand_domains.txt").write_text("proxy.test\n")
    (od/"shunt_ondemand_full.txt").write_text("only.test\n")
    def attempt(extra,ok,active=True):
        base="proxy-group gfw,black,router\nno-ipv6 tag:black,tag:router\n"
        names=["node","airport_1","black","router","white","null","intersection"]+["ap"+str(i) for i in range(extra)]
        base+="".join("group "+n+"\n" for n in names)
        conf=folder/"base"
        conf.write_text(base)
        fdns="tcp://198.51.100.99#39555,tls://resolver.test@198.51.100.99#853"
        r=sp.run(["busybox","sh","-c",'. "$1"; chinadns_attach_ondemand "$2" "$3" "$4" "" "$5"',
                  "test",SCRIPT,conf,fdns,od,bins/"chinadns-ng"],capture_output=True)
        assert ok==(r.returncode==0),r.stderr[:180]
        if not (ok and active):
            assert conf.read_text()==base
        else:
            result=conf.read_text()
            assert "group-upstream "+fdns+"\n" in result and "no-ipv6 tag:ondemand" in result
    # Also run the resolver with the actual 20-group boundary, including
    # an airport, the ad group and an intersection. The compiler must
    # reject 21 before replacing a previously usable file.
    def at_limit(count):
        conf=folder/"limit"
        names=["black","router","node","white","airport_1","null","intersection"]+["group_"+str(i) for i in range(count-8)]
        body=["bind-port 39557","bind-addr 127.0.0.1","default-tag chn",
              "china-dns udp://198.51.100.99#39556","trust-dns udp://198.51.100.99#39556",
              "proxy-group gfw,black,router"]
        for i,name in enumerate(names):
            (folder/name).write_text(("ads" if name=="null" else name.replace("_","-"))+".test\n")
            body.extend(["group "+name,"group-dnl "+str(folder/name)])
            if name!="null":
                body.append("group-upstream udp://198.51.100.99#39556")
        conf.write_text("\n".join(body)+"\n")
        before=conf.read_bytes()
        r=sp.run(["busybox","sh","-c",'. "$1"; chinadns_attach_ondemand "$2" "$3" "$4" "" "$5"',
                  "test",SCRIPT,conf,"udp://198.51.100.99#39556",od,bins/"chinadns-ng"],capture_output=True)
        if count==21:
            assert r.returncode and conf.read_bytes()==before
            return
        assert not r.returncode and conf.read_text().count("\ngroup ")==count
        c=sp.Popen([bins/"chinadns-ng","-C",conf],stdout=sp.DEVNULL)
        try:
            time.sleep(.15)
            assert c.poll() is None
            for proto in (socket.SOCK_STREAM,socket.SOCK_DGRAM):
                with socket.socket(socket.AF_INET,proto) as s:
                    s.settimeout(2)
                    s.connect(("127.0.0.1",39557))
                    query=bytes.fromhex("180101000001000000000000")+b"\x03ads\x04test\x00\x00\x01\x00\x01"
                    if proto==socket.SOCK_STREAM:
                        s.sendall(len(query).to_bytes(2,"big")+query)
                        reply=exact(s,int.from_bytes(exact(s,2),"big"))
                    else:
                        s.send(query)
                        reply=s.recv(4096)
                    assert reply[:2]==query[:2] and not reply[3]&15
        finally:
            c.terminate()
            c.wait(timeout=5)
    run("ipset","create","shunt_od_dyn","hash:ip","timeout","86400")
    try:
        at_limit(20)
        at_limit(21)
    finally:
        run("ipset","destroy","shunt_od_dyn")
    attempt(12,True)
    attempt(13,False)
    (od/"shunt_ondemand_domains.txt").write_text("")
    attempt(12,True)
    (od/"shunt_ondemand_full.txt").write_text("")
    attempt(13,True,False)
    attempt(14,False,False)


def stale_import(folder,core,events,configure=None):
    # Import a genuine dual-stack cache into an IPv4-only resolver, with
    # no suffix DNL. Check the exact-name path and the no-IPv6 gate before
    # a cached AAAA answer can escape.
    filename=folder/"stale.conf"
    domains=folder/"names.full"
    domains.write_text("only.test\n")
    saved=folder/"saved.cache"
    for name,af in (("od4","inet"),("od6","inet6")):
        run("ipset","create",name,"hash:ip","family",af,"timeout","86400")
    try:
        for n in range(2):
            txt=("bind-addr 192.0.2.1\nbind-port 53\ndefault-tag chn\n"
                 "china-dns udp://198.51.100.99#39556\ntrust-dns udp://198.51.100.99#39556\n"
                 "group ondemand\ngroup-dnl-exact "+str(domains)+"\n"
                 "group-upstream udp://198.51.100.99#39556\ngroup-ipset-on-hit\n"
                 "cache 128\ncache-db "+str(saved)+"\n")
            txt+=("group-ipset od4,od6\n" if n==0 else "group-ipset od4\nno-ipv6 tag:ondemand\n")
            if configure:
                args=configure(filename,domains,saved,n)
            else:
                filename.write_text(txt)
                args=["-C",filename]
            proc=sp.Popen([core,*args],stdout=sp.DEVNULL)
            try:
                time.sleep(.35 if configure else .12)
                assert proc.poll() is None
                before=events.stat().st_size
                for i,qtype in enumerate((1,28)):
                    records=client("only.test",qtype,"udp" if n==0 else "tcp",61300+2*n+i)
                    assert records==([] if n==1 and i else DIRECT[qtype])
                assert DIRECT[1][0].encode() in run("ipset","save","od4")
                assert (DIRECT[28][0].encode() in run("ipset","save","od6"))==(n==0)
                if n:
                    assert before==events.stat().st_size
            finally:
                proc.terminate()
                proc.wait(timeout=5)
            assert saved.stat().st_size>0
            for name in ("od4","od6"):
                run("ipset","flush",name)
    finally:
        for name in ("od4","od6"):
            run("ipset","destroy",name)


def trial(opt,scope,events,doc,mode,smart=None):
    root=Path("/tmp/fss-trial."+scope["scope"]["id"]+secrets.token_hex(2))
    root.mkdir(mode=0o700)
    before=D['snapshot']()
    try:
        shutil.copy(opt.node,root/"node-tool")
        if smart:
            if smart.get("engine","smart")=="smart":
                shutil.copy(opt.bins/"smartdns",root/"od-smartdns")
            for src in smart["scripts"]:
                shutil.copy(src,root/src.name)
        if not smart or smart.get("engine","smart")=="china":
            shutil.copy(opt.bins/"chinadns-ng",root/"od-chinadns")
        shutil.copy(opt.bins/"dnsmasq",root/"od-dnsmasq")
        shutil.copy(SCRIPT,root/SCRIPT.name)
        shutil.copy(SS/"ss_shunt_chinadns.sh",root/"ss_shunt_chinadns.sh")
        (root/"dns-mode").write_text(mode+"\n")
        for name,data in C["launch_files"](opt.bins).items():
            (root/name).write_bytes(smart["inject"](name,data) if smart else data)
        io=O["Local"](root,before)
        io.original=io.shell("ipset save black_list")
        io.original6=io.shell("ipset save black_list6")
        p=sp.Popen(["busybox","sh",root/"trial.sh","cold-run",root],stdin=sp.PIPE,stdout=sp.PIPE,
                   env=dict(os.environ,FSS_SHUNT_TRIAL="1"))
        try:
            assert C["message"](p)["status"]=="ready"
            result=smart["execute"](io,p,events,doc,scope,mode) if smart else case(io,p,events,doc,scope,mode)
            assert C["message"](p,"stop")["status"]=="stopped"
        except Exception:
            for path in root.glob("cold-*/*.log"):
                print(path.name,path.read_text()[-440:],file=sys.stderr)
            raise
        finally:
            p.communicate(timeout=20)
            assert p.returncode==0,p.returncode
            io.clean()
        return result
    finally:
        shutil.rmtree(root)


def main():
    if sys.argv[1]=="serve":
        return upstream(sys.argv[2])
    p=argparse.ArgumentParser()
    for name in ("node","bins","anyserver"):
        p.add_argument(name,type=lambda s:Path(s).resolve(strict=True))
    opt=p.parse_args()
    if not __debug__:
        raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B18")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B18="isolated"))
    os.umask(0o077)
    iface="b15c00000018"
    D["lab"](iface,"b15w00000018")
    for name,af in (("black_list","inet"),("black_list6","inet6")):
        run("ipset","create",name,"hash:ip","family",af)
    results=[]
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        tmp=Path(folder)
        checks(tmp,opt.bins)
        with authorities(tmp) as events,C["services"](tmp,opt.bins,opt.anyserver,dns=True) as auth:
            stale_import(tmp,opt.bins/"chinadns-ng",events)
            for path in ("direct","forward"):
                for enabled in (True,False):
                    doc=fixture(auth,D["CAPS"],"mtk",enabled)
                    scope=C["scope"](iface,62000+len(results)*150)
                    results.append(trial(opt,scope,events,doc,path))
    print(json.dumps(dict(ok=True,limits=True,staleImport=True,results=results)))


if __name__=="__main__":
    main()
