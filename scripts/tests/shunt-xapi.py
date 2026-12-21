#!/usr/bin/env python3
"""B21. Compare real AddRule RPCs, TestRoute and loopback data-plane probes.
Run under an isolated Linux network namespace. --export keeps the generated offline fixture and its logs.
"""
import argparse
import base64
from contextlib import contextmanager
import ipaddress
import json
import os
from pathlib import Path
import re
import runpy
import select
import shlex
import shutil
import socket
import threading
import subprocess as sp
import sys
import tempfile
import time

HERE=Path(__file__).resolve().parent
B=runpy.run_path(str(HERE/"shunt-xray.py"))
API="127.0.0.1:28121"
TAIL={"network":"tcp,udp","ruleTag":"tail","outboundTag":"miss"}


def rule(**fields):
    return dict(type="field",inboundTag=["probe"],outboundTag="hit",ruleTag="pick",**fields)


def config(*rules):
    return dict(routing=dict(domainStrategy="AsIs",rules=list(rules)))


def batch(**fields):
    return config(rule(**fields),TAIL)


def samples():
    target=dict(domain="www.example.test",ip="192.0.2.7",network="tcp",protocol="tls",port=443)
    def q(expected=True,**changes):
        fields=dict(target,**changes)
        return ("hit" if expected else "miss",{k:v for k,v in fields.items() if v is not None})
    def ports(*items):
        return [q(ok,port=n) for n,ok in items]
    boundary=ports((442,False),(443,True),(444,False))
    yield "numeric",batch(port=443),boundary
    yield "string",batch(port="443"),boundary
    yield "moved",batch(port=444),ports((442,False),(443,False),(444,True))
    yield "mixed",batch(port="1, 80,443-445, 8443,10000-10002,65535"),[
        q(n in [1,80,443,444,445,8443,10000,10001,10002,65535],port=n)
        for n in (1,2,79,80,81,442,443,444,445,446,8442,8443,8444,9999,10000,10001,10002,10003,65534,65535)]
    yield "full",batch(port="1-65535",network=["tcp","udp"]),[q(port=1),q(network="udp",port=65535)]
    yield "and",batch(domain=["domain:example.test"],ip=["192.0.2.0/24","2001:db8:21::/64"],
                     port="80,443-444",network="tcp",protocol=["tls"]),[
        q(),q(protocol="tls1.3"),q(port=444),q(ip="2001:db8:21::1"),
        q(False,port=442),q(False,network="udp"),q(False,protocol="http"),q(False,protocol=None),
        q(False,ip="192.0.3.1"),q(False,ip="2001:db8:22::1"),q(False,ip=None),
        q(False,domain=None),q(False,domain="notexample.test"),q(False,inbound_tag="other")]
    yield "udp",batch(network="udp",port="443,3478-3480",protocol=["quic","bittorrent"]),[
        q(network="udp",protocol="quic"),q(network="udp",protocol="bittorrent",port=3480),
        q(False,network="udp",protocol="quic",port=3481),q(False,protocol="quic"),
        q(False,network="udp",protocol="tls")]
    yield "regexp",batch(domain=[r"regexp:^ab{1,2}\.example\.test$","full:only.test"],port=443),[
        q(domain="abb.example.test"),q(domain="only.test"),q(False,domain="abbb.example.test"),
        q(False,domain="child.only.test")]
    extra=dict(source_ip="198.51.100.1",source_port=50001,local_ip="2001:db8:30::2",local_port=3341,user="lab@test")
    yield "endpoints",batch(sourceIP=["198.51.100.0/24"],sourcePort="50000-50002",
                           localIP=["2001:db8:30::/64"],localPort="3341,3343",user=["lab@test"],port=443),[
        q(**extra),*[q(False,**dict(extra,**{k:v})) for k,v in dict(source_ip="203.0.113.1",source_port=50003,
                            local_ip="2001:db8:31::2",local_port=3342,user="other@test").items()]]


def cases(node,tmp):
    rows=list(samples())
    for name,doc,probes in B["scenarios"]():
        if name not in ("mixed","legacy","on-demand"):continue
        folder=tmp/("seed-"+name)
        B["export"](node,folder,B["envelope"](node,doc))
        cfg=json.loads((folder/"xray.json").read_bytes())
        def convert(q):
            values=dict(domain=q["domain"],port=q["port"],network=q["network"],
                        protocol=q["protocol"],inbound_tag=q["inbound"])
            if q["ipHex"]:values["ip"]=str(ipaddress.ip_address(bytes.fromhex(q["ipHex"])))
            return q["expected"],{k:v for k,v in values.items() if v!=""}
        rows.append(("b11-"+name,dict(routing=cfg["routing"]),[convert(q) for q in probes]))
    return rows


def invalid():
    for i,p in enumerate((0,-1,65536,1.5,True,None,[],[443],"","0","65536","  ","-1",
                           "080","443-","-443","443-442","1-2-3","1_0","1,","443,,444",
                           "1- 2","env:PORT","1,9999999999999999999999")):
        yield "port-"+str(i),batch(port=p)
    for k,v in (("network","tcp,sctp"),("protocol",[""]),("inboundTag",[]),("domain",[]),
                ("ip",["192.0.2.1/33"]),("attrs",{"a":"x"}),("unexpected","tls"),
                ("protcol",["tls"]),("Port","443"),("localPort","bad"),("webhook",{}),("vlessRoute","1")):
        a=rule(port=443)
        a[k]=v
        yield "bad-"+k,config(a,TAIL)
    yield "bad-batch",config(rule(localOS=["linux"]),dict(TAIL,otherCondition=True))
    yield "unknown-routing",dict(routing=dict(rules=[TAIL],mystery=True))
    yield "strategy",dict(routing=dict(rules=[TAIL],domainStrategy="IPOnDemand"))
    yield "mixed-alias",batch(domain=["full:a.test"],domains=["full:b.test"])
    yield "empty",config()
    yield "absent",{"routing":{}}
    yield "null",{"routing":{"rules":None}}
    yield "no-condition",config({"outboundTag":"hit"})
    yield "duplicate",'{"routing":{"rules":[{"outboundTag":"hit","port":443,"port":444}]}}'
    yield "broken",'{"routing":{'


def arguments(query):
    return [str(v) for k,value in dict({"inbound_tag":"probe"},**query).items()
            for v in ("--"+k.replace("_","-"),value)]


def write_file(path,value):
    path.write_text(value if isinstance(value,str) else json.dumps(value,separators=(",",":")))


def export(dest,node,tmp):
    dest.mkdir(mode=0o700)
    rows=cases(node,tmp)
    base=dict(log=dict(access="access.log",loglevel="warning"),api=dict(tag="api",listen=API,services=["RoutingService"]),
              inbounds=[dict(tag="probe",listen="127.0.0.1",port=28122,protocol="socks",settings=dict(udp=False),
                             sniffing=dict(enabled=True,routeOnly=True,destOverride=["http","tls"])),
                        dict(tag="datagram",listen="127.0.0.1",port=28123,protocol="dokodemo-door",
                             settings=dict(address="192.0.2.7",port=443,network="udp"))],
              outbounds=[dict(tag=tag,protocol="blackhole",settings=dict(response=dict(type="http")))
                         for tag in ("miss","hit","direct","reject","proxy1","proxy2","proxy3")],
              routing=config(TAIL)["routing"])
    write_file(dest/"base.json",base)
    commands=[]
    for name,cfg,tests in rows:
        write_file(dest/(name+".json"),cfg)
        for client in ("native","zig"):
            commands.append(f"apply {client} {name}")
            for i,(want,q) in enumerate(tests):
                commands.append(shlex.join(["probe",f"{name}.{i}",want,*arguments(q)]))
            if name in ("numeric","moved"):
                commands.append("wireports "+("443" if name=="numeric" else "444"))
    commands+=["apply zig moved"]
    for name,cfg in invalid():
        write_file(dest/(name+".json"),cfg)
        commands.append("reject "+name+" 4")
    write_file(dest/"fallback.json",batch(localOS=["linux"],port=443))
    commands+=["reject fallback 3","checkold","native_fallback"]
    write_file(dest/"repeat.json",config(rule(port=80),rule(port=90)))
    write_file(dest/"packet.json",config(dict(rule(port=443,protocol=["http"],domain=["full:probe.test"]),network="tcp"),
                        dict(rule(port=443,network="udp"),inboundTag=["datagram"],ruleTag="datagram"),TAIL))
    write_file(dest/"before-append.json",config(dict(TAIL,inboundTag=["another"])))
    write_file(dest/"os-miss.json",batch(localOS=["windows"],port=443))
    write_file(dest/"native-fail.json",config(rule(localOS=["linux"]),rule(port=90)))
    src=(HERE.parents[1]/"fancyss/scripts/ss_shunt_hot_reload.sh").read_text()
    with (dest/"hot.sh").open("w") as helper:
        for fn in ("hot_check_live_rules","hot_replace_rules"):
            start=src.index(fn+"() {")
            helper.write(src[start:src.index("\n}",start)+2]+"\n")
    commands+=["api_errors","shell_policy","wirecombo","append"]
    (dest/"commands").write_text("\n".join(commands)+"\n")
    shutil.copy(HERE/"fixtures/shunt-v2-b21/check.sh",dest/"check.sh")
    return rows


def line(p):
    assert select.select([p.stdout],[],[],8)[0],"capture timeout"
    v=p.stdout.readline()
    assert v,p.poll()
    return v.strip()


def compare(root,args,rows):
    p=sp.Popen([args.reference],stdout=sp.PIPE)
    try:
        address=line(p).decode()
        result=[]
        for name,cfg,_ in rows:
            file=root/(name+".json")
            native=[args.xray,"api","adrules","--server="+address,file]
            zig=[args.tool,"routing-replace-rules","--server",address,"--config",file]
            sp.run(native,check=True,stdout=sp.DEVNULL,timeout=8)
            ref=json.loads(line(p))
            sp.run(zig,check=True,stdout=sp.DEVNULL,timeout=8)
            actual=json.loads(line(p))
            raw=sp.check_output(zig+["--dump-hex"],timeout=8).strip()
            dump=json.loads(sp.check_output([args.reference,raw],timeout=8))
            assert ref==actual==dump,(name,ref["rule"][:1],actual["rule"][:1])
            result.append(dict(name=name,rules=len(ref["rule"]),sha256=B["digest"](B["encode"](ref))))
        test=["--domain","abc.test","--ip","192.0.2.7","--target-ip","2001:db8::1","--source-ip","198.51.100.1",
              "--local-ip","::1","--port","443","--source-port","12345","--local-port","3341","--network","udp",
              "--protocol","quic","--user","u","--inbound-tag","probe","--attribute","k=v","--vless-route","100"]
        sp.run([args.tool,"routing-test-route","--server",address,*test],check=True,stdout=sp.DEVNULL,timeout=6)
        ctx=json.loads(line(p))["RoutingContext"]
        def ip(s):return base64.b64encode(ipaddress.ip_address(s).packed).decode()
        assert ctx==dict(InboundTag="probe",Network="UDP",SourceIPs=[ip("198.51.100.1")],
            TargetIPs=[ip("192.0.2.7"),ip("2001:db8::1")],SourcePort=12345,TargetPort=443,
            TargetDomain="abc.test",Protocol="quic",User="u",Attributes={"k":"v"},LocalIPs=[ip("::1")],
            LocalPort=3341,VlessRoute=100),ctx
        return dict(configs=result,context=ctx)
    finally:
        p.terminate()
        p.wait(timeout=6)


def guards(tool,root):
    # Rejection (including native fallback) must precede any RPC. Keep the
    # listener open for the whole loop, so even an attempted connect fails
    # the check. The only peer here is our own disposable socket.
    with socket.socket() as server:
        server.bind(("127.0.0.1",0))
        server.listen(8)
        endpoint="127.0.0.1:"+str(server.getsockname()[1])
        checks=[]
        for command in (root/"commands").read_text().splitlines():
            if command.startswith("reject "):
                _,name,code=command.split()
                checks.append((["routing-replace-rules","--config",root/(name+".json")],int(code)))
        for args in (["--ip","192.0.2.0/24"],["--port","443,444"],["--port","443","--port","80"],
                     ["--domain","test","--foo","bar"],["--protocol","tls","--ip"],
                     ["--ip","127.0.0.1","--network","tcp,udp"]):
            checks.append((["routing-test-route",*args],1))
        for args,rc in checks:
            p=sp.run([tool,*args,"--server",endpoint],capture_output=True,timeout=4)
            assert p.returncode==rc and p.stderr and not p.stdout,(args,p.returncode,p.stderr)
        assert not select.select([server],[],[],.1)[0]
        result=dict(noConnections=len(checks),earlyEOF={})
        server.settimeout(4)
        def disconnect():
            conn,_=server.accept()
            with conn:
                conn.settimeout(3)
                if conn.recv(4096):
                    conn.shutdown(socket.SHUT_WR)
                    while conn.recv(4096):pass
        for args in (["routing-add-rule","--target-tag","hit","--port","443"],
                     ["routing-replace-rules","--config",root/"moved.json"],["routing-test-route","--port","443"]):
            t=threading.Thread(target=disconnect)
            t.start()
            p=sp.run([tool,*args,"--server",endpoint],capture_output=True,timeout=5)
            t.join()
            assert p.returncode and not p.stdout and b"UnexpectedEof" in p.stderr
            result["earlyEOF"][args[0]]="UnexpectedEof"
        return result


def main():
    ap=argparse.ArgumentParser()
    for arg in ("node","tool","xray","reference"):
        ap.add_argument(arg,type=lambda v:Path(v).resolve(strict=True))
    ap.add_argument("--export",type=lambda p:Path(p).resolve())
    opt=ap.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B21")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B21="isolated"))
    os.umask(0o077)
    sp.check_call(["ip","link","set","lo","up"])
    with tempfile.TemporaryDirectory(dir="/tmp") as work:
        tmp=Path(work)
        root=opt.export or tmp/"run"
        rows=export(root,opt.node,tmp)
        codec=compare(root,opt,rows)
        negative=guards(opt.tool,root)
        proc=sp.run(["busybox","sh","check.sh"],cwd=root,env=dict(os.environ,CORE=str(opt.xray),TOOL=str(opt.tool)),
                    capture_output=True,timeout=120)
        log=proc.stdout.decode().splitlines()
        assert proc.returncode==0 and log[-1]=="DONE",(proc.returncode,log[-6:],proc.stderr[-450:])
        print(json.dumps(dict(codec=codec,guards=negative,log=log,ok=True)))


if __name__=="__main__":
    main()
