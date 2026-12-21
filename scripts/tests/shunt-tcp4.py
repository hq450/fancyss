#!/usr/bin/env python3
"""Actual IPv4 TCP PREROUTING + Xray in disposable Linux namespaces.
Run with python3 -BS scripts/tests/shunt-tcp4.py NODE_TOOL XRAY.
"""
import argparse
from contextlib import ExitStack, contextmanager
import copy
import hashlib
import json
import os
from pathlib import Path
import re
import select
import shutil
import runpy
import socket
import socketserver
import subprocess as sp
import sys
import tempfile
import threading
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
B11 = runpy.run_path(str(HERE/"shunt-xray.py"))
TV, PC, REST = "192.0.2.10", "192.0.2.20", "192.0.3.30"
GW, DEST = "192.0.2.1", "198.51.100.99"
MAC = "02:00:00:13:00:10"
SETS = ("ignlist","white_list","black_list","chnroute","gfwlist","router","shunt_od_dyn","shunt_od_static")


def run(*args, **kwargs):
    return sp.check_output(args, timeout=12, **kwargs)


def scenario(tv=TV, mac=MAC, subnet="192.0.2.0/24", reverse=False):
    doc = B11["fixture"]()
    doc["proxyIpv6"] = False
    p = doc["profiles"]
    special, _, ordinary, _ = p["devices"]
    special.update(ip=tv, mac=mac, mac_hint=mac, rules=[], default_target=B11["target"](2))
    special["gate"].update(ports="443")
    ordinary.update(ip=subnet, match_mode="ip", mac="", mac_hint="", ipv6_mode="skip", rules=[])
    ordinary["gate"].update(ports="all")
    p["devices"] = [ordinary, special] if reverse else [special, ordinary]
    p["remaining_xray"].update(rules=[], default_target=B11["target"](3))
    return doc


def scope(src=TV, target=DEST, iface="lan13", token="abcd01234567", shared=3333):
    return dict(id=token, interface=iface, source=src, target=target,
                first=43100,last=43199,ports=[22,443],sharedPort=shared)


def compile_case(binary, work, snap, sc, fragments=None):
    invoke = B11["invoke"]
    if fragments is None:
        packet = B11["envelope"](binary,snap)
    else:
        packet = dict(snapshot=snap,plan=invoke(binary,"shunt-plan",snap),outbounds=fragments)
    receipt = B11["export"](binary,work/"cold",packet)
    inp = dict(snapshot=snap,plan=packet["plan"],scope=sc)
    tcp = invoke(binary,"shunt-tcp4",inp,"--output-dir",work/"tcp4")
    assert tcp["planDigest"] == receipt["planDigest"]
    assert tcp == json.loads((work/"tcp4/tcp4.json").read_bytes())
    assert tcp["applied"] is False
    assert [r["deviceId"] for r in tcp["rows"]] == [e["deviceId"] for e in packet["plan"]["ipv4"]["entries"]]
    assert len(tcp["listeners"]) == len(set(tcp["listeners"]))
    # Restrict the B11 candidate to TCP on the trial gateway. Never bind
    # production API, SOCKS, UDP or wildcard addresses for this experiment.
    cfg = json.loads((work/"cold/xray.json").read_bytes())
    cfg["inbounds"] = [i for i in cfg["inbounds"] if i["tag"] not in ("api-in","socks-in")]
    for item in cfg["inbounds"]:
        item["listen"] = GW
        item["settings"]["network"] = "tcp"
        if item["tag"] == "tproxy-in":
            item["port"] = sc["sharedPort"]
    assert sorted(i["port"] for i in cfg["inbounds"]) == sorted(tcp["listeners"])
    for k in ("api","stats","policy"):
        del cfg[k]
    cfg["routing"]["rules"] = [r for r in cfg["routing"]["rules"] if r["ruleTag"] not in ("fss_socks_in","fss_api_in")]
    return inp,tcp,cfg


def read_exact(sock,n):
    data=b""
    while len(data)<n:
        chunk=sock.recv(n-len(data))
        if not chunk:
            raise EOFError
        data+=chunk
    return data


class Echo(socketserver.BaseRequestHandler):
    def handle(self):
        s=self.request
        s.settimeout(4)
        if self.server.role!="direct":
            assert read_exact(s,1)==b"\x05"
            read_exact(s,read_exact(s,1)[0])
            s.sendall(b"\x05\x00")
            assert read_exact(s,4)==b"\x05\x01\x00\x01"
            addr=socket.inet_ntoa(read_exact(s,4))
            port=int.from_bytes(read_exact(s,2),"big")
            s.sendall(b"\x05\x00\x00\x01"+b"\x00"*6)
        else:
            addr,port=self.server.server_address
        with s.makefile("rb") as stream:
            while True:
                data=stream.readline(90)
                if not data:
                    break
                s.sendall(("%s %s %d "%(self.server.role,addr,port)).encode()+data)


class Service(socketserver.ThreadingTCPServer):
    allow_reuse_address=True
    daemon_threads=True


def services(stack):
    for address,port,label in [(DEST,22,"direct"),(DEST,443,"direct")]+[
            ("127.0.0.1",27000+i,"proxy"+str(i)) for i in range(1,4)]:
        server=stack.enter_context(Service((address,port),Echo))
        server.role=label
        threading.Thread(target=server.serve_forever,kwargs={"poll_interval":.02},daemon=True).start()
        stack.callback(server.shutdown)


def lab():
    assert os.getpid()==1 and not Path("/proc/net/route").read_text().splitlines()[1:]
    # iptables and ip-netns lock paths also stay private.
    run("mount","-t","tmpfs","tmpfs","/run")
    run("ip","link","set","lo","up")
    run("ip","netns","add","client")
    run("ip","link","add","lan13","type","veth","peer","name","pc13")
    run("ip","link","set","pc13","netns","client")
    run("ip","addr","add",GW+"/23","dev","lan13")
    run("ip","addr","add",DEST+"/32","dev","lo")
    run("ip","link","set","lan13","up")
    for addr in (TV,PC,REST):
        run("ip","-n","client","addr","add",addr+"/23","dev","pc13")
    run("ip","-n","client","link","set","pc13","address",MAC,"up")
    run("ip","-n","client","route","add",DEST+"/32","via",GW)
    run("ip","netns","add","wan")
    run("ip","link","add","wan13","type","veth","peer","name","outside")
    run("ip","link","set","outside","netns","wan")
    run("ip","addr","add","203.0.113.1/30","dev","wan13")
    run("ip","link","set","wan13","up")
    run("ip","-n","wan","addr","add","203.0.113.2/30","dev","outside")
    run("ip","-n","wan","link","set","outside","up")
    run("ip","-n","wan","route","add",GW+"/32","via","203.0.113.1")
    for name in SETS:
        run("ipset","create",name,"hash:net")
    # If a direct branch mistakenly returns to the old hook it will hit this
    # closed port. Only the test netns contains this sentinel.
    run("iptables","-t","nat","-A","PREROUTING","-p","tcp","-i","lan13","-d",DEST,
        "-j","REDIRECT","--to-ports","39199")


def table_state():
    return b"".join(run("iptables","-t",name,"-S") for name in ("nat","filter"))


def restore(folder,name):
    run("iptables-restore","-n",input=(folder/name).read_bytes())


def client(source,source_port,port,dest=DEST,namespace="client"):
    return run("ip","netns","exec",namespace,sys.executable,"-BS",__file__,
               "--client",source,str(source_port),dest,str(port)).decode().strip()


def probe():
    src,sport,dest,port=sys.argv[2:]
    with socket.socket() as s:
        s.settimeout(1.2)
        s.bind((src,int(sport)))
        try:
            s.connect((dest,int(port)))
            s.sendall(("request-"+sport+"\n").encode())
            print(s.recv(256).decode().strip())
        except (OSError,TimeoutError):
            print("blocked")


def counters(table,chain):
    data=run("iptables","-t",table,"-nvxL",chain).decode()
    return [int(line.split()[0]) for line in data.splitlines() if re.match(r"^\s*\d+\s",line)]


@contextmanager
def core(xray,cfg,work):
    cfg["log"]=dict(access=str(work/"access"),error="none",loglevel="warning")
    (work/"proxy.json").write_bytes(B11["encode"](cfg))
    p=sp.Popen([xray,"run","-c",work/"proxy.json"],stdout=sp.DEVNULL,stderr=sp.DEVNULL)
    try:
        for _ in range(100):
            assert p.poll() is None
            ports={int(line.split()[1].split(":")[1],16) for line in Path("/proc/net/tcp").read_text().splitlines()[1:] if line.split()[3]=="0A"}
            if all(i["port"] in ports for i in cfg["inbounds"]):
                break
            time.sleep(.02)
        else:
            raise RuntimeError("missing listener")
        yield
    finally:
        p.terminate()
        p.wait(timeout=5)


def execute(binary,xray,root):
    reports={}
    baseline=table_state()
    def check(name,snap,src,port,device,tag,expected,sets=(),other=False,shared=3333):
        work=root/name
        work.mkdir(mode=0o700)
        inp,index,cfg=compile_case(binary,work,snap,scope(src,shared=shared))
        for k in sets:
            run("ipset","add",k,DEST)
        q=dict(family="ipv4",ip=src,mac=MAC,port=port,destIp=DEST,network="tcp",targetType="ip",
               sets=list(sets),sniffed=True,dat=[])
        tr=B11["invoke"](binary,"shunt-trace",dict(snapshot=snap,queries=[q]))["traces"][0]
        assert tr["inboundTag"]==tag and tr["outboundTag"]==expected,(name,tr)
        assert tr["deviceId"]==device,(name,tr)
        sport=43100+len(reports)
        d=work/"tcp4"
        restore(d,"filter.add")
        try:
            with core(xray,cfg,work):
                prior=counters("nat","PREROUTING")
                restore(d,"nat.add")
                try:
                    answer=client(src,sport,port)
                    assert answer==f"{expected} {DEST} {port} request-{sport}",(name,answer)
                    roots=counters("nat",index["root"])
                    assert sum(roots)==1 and counters("nat","PREROUTING")==[1]+prior,(name,roots)
                    rows={e["deviceId"]:counters("nat",e["chain"]) for e in index["rows"]}
                    assert all(sum(c)==int(k==device) for k,c in rows.items()),(name,rows)
                    assert bool(sum(counters("filter",index["guard"])[:-1]))==bool(tag)
                    if tag:
                        text=(work/"access").read_text()
                        assert tag+" -> "+expected in text or tag+" >> "+expected in text,(name,text[:200])
                    if other:
                        for i,p in enumerate(index["listeners"]):
                            assert client(src,sport+40+i,p,GW)=="blocked"
                            assert client("203.0.113.2",sport+45+i,p,GW,"wan")=="blocked"
                        assert counters("filter",index["guard"])[-1]>=2*len(index["listeners"])
                        assert client(PC,sport+40,port)=="blocked"
                        assert client(src,sport+250,port)=="blocked"
                        assert counters("nat","PREROUTING")==[1,2]
                    reports[name]=dict(inbound=tag,port=tr["inboundPort"],outbound=expected,owner=device,
                                       destPort=port,root=roots,branches=rows,guard=counters("filter",index["guard"]))
                finally:
                    restore(d,"nat.del")
        finally:
            restore(d,"filter.del")
            for k in sets:
                run("ipset","del",k,DEST)
        assert table_state()==baseline
        return inp

    doc=scenario()
    base=check("dedicated",copy.deepcopy(doc),TV,443,"tv","in_tv","proxy2",other=True)
    check("ordinary",doc,PC,443,"pc","direct-main-in","proxy1")
    check("remaining",doc,REST,443,"remaining_xray","tproxy-in","proxy3")
    check("remap",doc,REST,443,"remaining_xray","tproxy-in","proxy3",shared=38333)
    check("port-miss",doc,TV,22,"tv","","direct")
    check("subnet-first",scenario(reverse=True),TV,443,"pc","direct-main-in","proxy1")
    check("subnet-port",scenario(reverse=True),TV,22,"pc","direct-main-in","proxy1")
    check("whitelist",doc,TV,443,"tv","","direct",["white_list","black_list"])
    check("blacklist",doc,TV,443,"tv","in_tv","proxy2",["black_list","chnroute"])
    check("cn",doc,TV,443,"tv","","direct",["chnroute"])
    check("exempt",doc,TV,443,"","","direct",["ignlist","black_list"])
    check("mac-miss",scenario(mac="02:00:00:13:00:11"),TV,443,"pc","direct-main-in","proxy1")
    tv=doc["profiles"]["devices"][0]
    tv["enabled"]=False
    check("paused",doc,TV,443,"pc","direct-main-in","proxy1")
    tv["enabled"]=True
    tv["mode"]=0
    check("mode-zero",doc,TV,443,"tv","","direct")
    tv["mode"]=7
    tv["gate"].update(ports="custom",custom_ports="22, 442-444")
    check("range",doc,TV,443,"tv","in_tv","proxy2")
    tv["gate"].update(ports="web",custom_ports="")
    check("web",doc,TV,22,"tv","","direct")
    tv["gate"]["ingress_mode"]="on_demand"
    tv["rules"]=[B11["rule"]("demand",2,domains=["domain:ond.example.test"],addresses=[]),
                 B11["rule"]("any",2)]
    check("no-target",doc,TV,443,"tv","","direct")
    check("demand",doc,TV,443,"tv","in_tv","proxy2",["shunt_od_dyn"])
    check("demand-static",doc,TV,443,"tv","in_tv","proxy2",["shunt_od_static"])
    doc["profiles"]["default_acl_mode"]=0
    check("default-zero",doc,REST,443,"remaining_xray","","direct")
    blocked=[]
    for k,v in (("id","bad"),("interface","br+"),("source","192.0.2.0/24"),("target","0.0.0.0"),
                ("last",45000),("first",0),("ports",[]),("ports",[443,443]),("sharedPort",2244)):
        wrong=copy.deepcopy(base)
        wrong["scope"][k]=v
        B11["invoke"](binary,"shunt-tcp4",wrong,"--output-dir",root/"invalid",ok=False)
        assert not (root/"invalid").exists()
        blocked.append(k)
    changed=copy.deepcopy(base)
    changed["plan"]["ipv4"]["entries"].reverse()
    invalid=B11["invoke"](binary,"shunt-tcp4",changed,"--output-dir",root/"invalid",ok=False)
    assert invalid["errors"][0]["code"]=="plan_mismatch" and not (root/"invalid").exists()
    blocked.append("plan_mismatch")
    return dict(scenarios=reports,invalid=blocked,restored=True)


def controller(binary,xray,proc):
    # Exercise the actual trial entry, including EOF cleanup, under private locks.
    base=table_state()
    import secrets
    token=secrets.token_hex(8)
    d=Path("/tmp/fss-trial."+token)
    d.mkdir(mode=0o700)
    try:
        for name,src in (("node-tool",binary),("xray",xray),("proc-tool",proc)):
            shutil.copyfile(src,d/name)
            (d/name).chmod(0o700)
        for lock in ("fancyss","koolss","fancyss-online-update","fss_shunt_hot_reload"):
            (d/(lock+".lock")).touch()
        for name in ("ss_shunt_trial.sh","ss_shunt_tcp4.sh"):
            text=(ROOT/"fancyss/ss"/name).read_text()
            text=text.replace("/var/lock/",str(d)+"/").replace("/koolshare/bin",str(d))
            text=text.replace("/koolshare/ss/rules_ng2/dat",str(B11["ASSETS"]/"dat")).replace("/koolshare/ss/",str(d)+"/")
            (d/name).write_text(text)
        doc=B11["envelope"](binary,scenario())
        (d/"xray-request.json").write_bytes(B11["encode"](doc))
        (d/"scope.json").write_bytes(B11["encode"](scope(token=token[:12])))
        def launch(op):
            return ["busybox","ash","./ss_shunt_trial.sh","tcp4-"+op,d]
        env={"FSS_SHUNT_TRIAL":"1"}
        p=sp.Popen(launch("run"),cwd=d,env=env,stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.PIPE)
        try:
            assert select.select([p.stdout],[],[],12)[0]
            ready=p.stdout.readline()
            assert ready==b"tcp4: ready\n",(ready,p.stderr.read(200))
            assert client(TV,43195,443).startswith("proxy2 ")
        finally:
            log,err=p.communicate(timeout=9)
            assert p.returncode==0 and b"restored" in log,(p.returncode,log,err[:300])
        assert b"clean" in sp.check_output(launch("recover"),env=env,cwd=d)
        assert base==table_state()
    finally:
        shutil.rmtree(d)


def main():
    if len(sys.argv)>1 and sys.argv[1]=="--client":
        probe()
        return
    parser=argparse.ArgumentParser()
    for name in ("binary","xray"):
        parser.add_argument(name,type=lambda x:Path(x).resolve(strict=True))
    parser.add_argument("--proc",type=lambda x:Path(x).resolve(strict=True),
                        default=ROOT/"binaries/proc-tool/proc-tool-v0.1.4-linux-x86_64")
    opts=parser.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if not os.environ.get("B13_NS"):
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,B13_NS="1"))
    lab()
    with tempfile.TemporaryDirectory(dir="/tmp",prefix="fss-b13-")as d, ExitStack()as stack:
        services(stack)
        results=execute(opts.binary,opts.xray,Path(d))
        controller(opts.binary,opts.xray,opts.proc)
        results["eofRecovery"]=True
        print(json.dumps(results,indent=2,sort_keys=True))


if __name__=="__main__":
    main()
