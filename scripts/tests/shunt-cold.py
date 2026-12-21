#!/usr/bin/env python3
"""B16. Run locally with NODE_TOOL BIN_DIRECTORY ANYTLS_TEST_SERVER.
The hosts use B15's disposable namespaces. Never touch the host firewall."""
from contextlib import contextmanager
from copy import deepcopy
from pathlib import Path
import argparse
import json
import os
import re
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
KIT=HERE/"fixtures/shunt-v2-b16"
D=runpy.run_path(str(HERE/"shunt-dual.py"))
B,SS,TV,MAC,DEST,V6,PEER,CLIENT,WAN,run=[D[x] for x in
    ("B","SS","TV","MAC","DEST","V6","PEER","CLIENT","WAN","run")]
OTHER="192.0.2.20"
SCRIPTS=["trial","helpers","dual","launch","ondemand","cold"]


def fixture(auth,caps,arch="mtk"):
    doc=D['U']['TCP']['scenario']()
    doc["proxyIpv6"]=True
    doc["capabilities"].update(caps,arch=arch)
    doc["nodes"]=[dict(id=str(i),identity="test-"+str(i),type=0,server=DEST,port=str(38730+i),
                        method="aes-128-gcm",password=auth[i-1]) for i in (1,2,3)]
    doc["nodes"].append(dict(id="4",identity="test-4",type=9,server=DEST,port="38734",
        anytls_pass=auth[3],anytls_sni="b16.test",anytls_ai="1"))
    d=doc["profiles"]
    tv,pc=d["devices"]
    pc.update(mode=0)
    tv["rules"]=[B["rule"]("anytls",4,addresses=[DEST+"/32"],ports="443",net="tcp"),
                 B["rule"]("static",2,addresses=[DEST+"/32",PEER+"/128"]),
                 dict(B["rule"]("paused",1,ports="443"),enabled=False)]
    tv.update(outbound_order=["node:4@test-4","node:2@test-2","node:3@test-3"],default_target=B["target"](3))
    for gate in (d["default_gate"],tv["gate"],pc["gate"]):
        gate.update(udp=True,quic_block=True)
    return doc


def scenarios(base):
    def case(label,doc,source=TV):
        return label,deepcopy(doc),source
    doc=deepcopy(base)
    p=doc['profiles']
    tv,pc=p['devices']
    yield case('C1-first',doc)
    yield case('repeat',doc)
    yield case('C1-other',doc,OTHER)
    p['devices'].reverse()
    yield case('C1-reverse',doc)
    p['devices'].reverse()
    pc['mode']=2
    yield case('C2-port',doc)
    for mode in (0,1,2,3,5,6):
        tv['mode']=mode
        yield case('device-'+str(mode),doc)
        tv['mode']=7
        yield case('back-'+str(mode),doc)
    doc["mainMode"]=2
    yield case("C3-sleep",doc)
    doc["mainMode"]=7
    yield case("C3-awake",doc)
    yield case("stop",doc)
    yield case("enable",doc)
    yield case("bad-plan",dict(doc,mainId="404"))
    bad=deepcopy(doc)
    bad["nodes"][0]["port"]="38739"
    yield case("bad-proxy",bad)
    p.update(devices=[tv],default_acl_mode=0)
    # A separate household member must match neither the address nor the MAC.
    tv.update(mac="02:00:00:13:00:30",mac_hint="02:00:00:13:00:30")
    tv["mode"]=2
    yield case("C4-ordinary",doc,OTHER)
    tv["mode"]=7
    yield case("C4-special",doc,OTHER)
    tv["enabled"]=False
    yield case("C4-paused",doc,OTHER)
    p["devices"]=[]
    yield case("C4-delete",doc,OTHER)
    pc.update(mode=5,outbound_policy="follow_shunt",match_mode="mac",ip="",mac=MAC,mac_hint=MAC,ipv6_mode="mac")
    pc["gate"].update(ports="custom",custom_ports="22")
    p['devices']=[pc]
    yield case("C5-zero",doc)
    p["default_acl_mode"]="follow"
    p["default_gate"].update(ports="443")
    yield case("C5-filter",doc)
    pc["outbound_policy"]="pin_main"
    yield case("C5-pin",doc)
    yield case("stop-final",doc)


def scope(iface,first):
    s=D['scope'](iface,first)
    s["scope"].update(ports=[22,443,3478],last=first+127)
    return s

@contextmanager
def services(tmp,bins,anyserver,dns=False,joint=False):
    fragments,server=D["endpoints"]()
    auth=[ob["settings"]["servers"][0]["password"] for ob in fragments]+[secrets.token_hex(16)]
    ports="22,443,3478,38080"+(",39555" if dns else "")
    for r in server["routing"]["rules"]:
        r["port"]=ports
    for o in server["outbounds"][1:]:
        o["settings"]["finalRules"][0]["port"]=ports
    (tmp/"server.json").write_bytes(B["encode"](server))
    (tmp/"password").write_text(auth[-1])
    run("openssl","req","-x509","-newkey","rsa:2048","-nodes","-subj","/CN=b16.test",
        "-keyout",tmp/"lab.key","-out",tmp/"lab.crt","-days","1",stderr=sp.DEVNULL)
    children=[]
    try:
        for argv in ([sys.executable,"-BS",D["KIT"]/"lab.py","server",*(["joint"] if joint else [])],
                     [sys.executable,"-BS",KIT/"peer.py","serve"],[anyserver]):
            c=sp.Popen([*WAN,*argv],cwd=tmp,stdout=sp.PIPE)
            children.append(c)
            assert select.select([c.stdout],[],[],6)[0] and c.stdout.readline()==b"ready\n"
        c=sp.Popen([*WAN,bins/"xray","run","-c",tmp/"server.json"],stdout=sys.stderr)
        children.append(c)
        time.sleep(.15)
        assert c.poll() is None
        yield auth
    finally:
        for c in children:
            c.terminate()
            c.wait(timeout=6)


def launch_files(bins=None,emulated=None):
    results={}
    for key in SCRIPTS:
        f="ss_shunt_"+key+".sh"
        text=(SS/f).read_text()
        if bins:
            text=text.replace("/koolshare/bin",str(bins)).replace("/koolshare/ss/rules_ng2/dat",str(B["ASSETS"]/"dat"))
        if emulated and key=="cold":
            text=text.replace("./dns-core -C ",'./dns-core "' +str(emulated)+'" -C ')
        results["trial.sh" if key=="trial" else f]=text.encode()
    return results


def message(proc,verb=None):
    if verb:
        proc.stdin.write((verb+"\n").encode())
        proc.stdin.flush()
    assert select.select([proc.stdout],[],[],45)[0],verb
    line=proc.stdout.readline()
    assert line,(verb,proc.poll())
    return json.loads(line)


def tcp(src,sport,port):
    return run(*CLIENT,sys.executable,"-BS",KIT/"peer.py",src,str(sport),str(port)).decode().strip()


def check_links(pid_root,slot):
    x,d=[(pid_root/slot/file).read_text().strip() for file in ("worker","dns.worker")]
    helpers=json.loads((pid_root/"helpers.json").read_bytes())
    assert not helpers["retiring"]
    return [x,d]+[str(r["pid"])+" "+r["ticks"] for r in helpers["active"]]


def filter_stats(meta,count,addr):
    fam=meta["v6" if ":" in addr else "v4"]
    totals={}
    for row in fam["rows"]:
        def val(tbl,tag):
            return count.get(tbl+"/"+tag,0)
        totals[row["deviceId"]]=[val(fam["prefix"]+"_"+n,row[k])
                    for n,k in (("N","nat"),("M","mangle"),("F","filter"))]+[
                    val(row["nat"],"REDIRECT"),val(row["mangle"],"TPROXY"),val(row["filter"],"REJECT")]
    return totals


def want(case,six,port):
    if case=="C1-other" or case.startswith("C4-"):
        return ("pc" if case=="C1-other" else "remaining_xray","direct","")
    if case=="C1-reverse" and not six:
        return "pc","direct",""
    if case=="C3-sleep":
        return ("remaining_xray" if six else "pc"),"proxy1","redir-in"
    if case.startswith("C5-"):
        if port!=22:
            return "pc","direct",""
        return ("pc","proxy1","direct-main-in") if case=="C5-pin" else ("pc","proxy3","tproxy-in")
    if port==22 or case in ("device-0","device-1"):
        return "tv","direct",""
    if case.startswith("device-"):
        return "tv","proxy1","direct-main-in"
    return "tv",("proxy4" if port==443 and not six else "proxy2"),"in_tv"


def verify_flow(meta,case,addr,sport,port,count,log):
    device,expected,tag=want(case,":" in addr,port)
    before=filter_stats(meta,count(),addr)
    actual=tcp(addr,sport,port) if port!=3478 else D["client"](addr,sport,'udp')
    after=filter_stats(meta,count(),addr)
    changes={k:[y-x for y,x in zip(after[k],v)] for k,v in before.items()}
    assert actual==expected,(case,addr,sport,port,expected,actual,changes)
    assert all(not any(v) for k,v in changes.items() if k!=device),changes
    delta=changes[device]
    assert delta==([0,1,0,0,int(bool(tag)),0] if port==3478 else [1,0,0,int(bool(tag)),0,0]),changes
    hits=[l for l in log().splitlines() if ":"+str(sport)+" accepted " in l and
          ("["+addr+"]:" in l or " "+addr+":" in l or "udp:"+addr+":" in l or "tcp:"+addr+":" in l)]
    if tag:
        assert len(hits)==1 and "["+tag+" " in hits[0] and actual+"]" in hits[0],(case,hits)
    else:
        assert not hits,(case,hits)
    return dict(source="v6" if ":" in addr else ("other" if addr==OTHER else "v4"),
                sport=sport,port=port,device=device,exit=actual,tag=tag,delta=delta)


def decisions(io):
    # Late ACKs on the preceding connection can advance INPUT while an
    # unchanged start is being checked. Only compare new routing verdicts.
    return {k:v for k,v in io.count().items() if "_I/" not in k}


def matrix(opt,root,controller,base,s,io):
    results=[]
    prev=None
    prev_count=None
    hashes={}
    for index,(label,doc,src) in enumerate(scenarios(base)):
        print("stage",label,file=sys.stderr,flush=True)
        item=dict(case=label,mode=doc["mainMode"])
        if label.startswith("stop"):
            ans=message(controller,"stop")
            assert ans['status']=='stopped'
            assert message(controller,"stop")==ans
            io.clean()
            assert all(not io.live(x) for x in prev[1])
            assert not io.count()
            item.update(clean=True,twice=True)
            results.append(item)
            prev=None
            continue
        s["scope"]["source"]=src
        io.store(s,doc)
        ans=message(controller,"start")
        expect={"repeat":"reused","bad-plan":"rejected","bad-proxy":"rolled_back"}.get(label,"started")
        assert ans['status']==expect,(label,ans)
        slot=ans["slot"]
        assert slot in ("cold-a","cold-b")
        detail=io.info(slot)
        meta,owners,ports=detail["meta"],detail["owners"],detail["ports"]
        assert len(owners)==len(set(owners))==ans["helpers"]+2
        assert ans["helpers"]==int(label in ("C1-first","repeat","C1-other","C1-reverse","C2-port",
            "C3-awake","enable","bad-plan","bad-proxy","C4-special") or label.startswith("back-")),(label,owners)
        assert len(meta["listeners"])==ans["transparentListeners"]
        assert len(ports)==2+2*len(meta["listeners"])
        assert sorted([int(x.split()[0])for x in ports])==sorted([39085,39456]+meta["listeners"]*2)
        assert all(io.live(x)for x in owners)
        if prev:
            old,old_owners=prev
            if label in ("repeat","bad-plan","bad-proxy"):
                assert all(ans[k]==v for k,v in old.items() if k!="status")
                if label!="bad-proxy":
                    assert owners==old_owners and decisions(io)==prev_count
                    assert io.rules()==prev_rules
                else:
                    assert owners[:2]!=old_owners[:2] and old_owners[2:]==owners[2:]
            else:
                assert ans["stamp"]!=old["stamp"] and slot!=old["slot"]
            for gone in set(old_owners)-set(owners):
                assert not io.live(gone),label
        if label.startswith("back-") or label in ("C3-awake","enable"):
            assert doc["profiles"]["devices"][0]==base["profiles"]["devices"][0]
            assert hashes["C2-port"]==ans["stamp"]
        hashes[label]=ans["stamp"]
        assert message(controller,"status")["status"]=="healthy"
        tests=[]
        addresses=[src]+([V6[0]] if ans["ipv6"] and label!="C1-other" else [])
        for addr in addresses:
            testports=[443,22] if label.startswith("C5-") or label.startswith("C2-") else [443]
            if label in ("C1-first","C2-port","C3-sleep","C3-awake","bad-proxy","enable"):
                testports.append(3478)
            for i,port in enumerate(testports):
                tests.append(verify_flow(meta,label,addr,s["scope"]["first"]+index*4+i,port,
                                         io.count,lambda:io.log(slot)))
        policy="none" if ans["ipv6"] else "proxy"
        query=D['dns_result'](policy)
        assert tcp(TV,0,53)=="dns"
        item.update(state=expect,helpers=ans["helpers"],listeners=ports,flows=tests,
                    ipv6=ans["ipv6"],reason=ans["reason"],dns=query,stamp=ans["stamp"],
                    digest=ans["planDigest"],tcpDNS=True,verified=True)
        prev=(ans,owners)
        prev_count=decisions(io)
        prev_rules=io.rules()
        results.append(item)
    return results


class Local:
    def __init__(self,root,state):
        self.root=root
        self.before=state

    def store(self,scope_data,doc):
        (self.root/"scope.json").write_bytes(B["encode"](scope_data))
        (self.root/"request.json").write_bytes(B["encode"](doc))

    def log(self,slot):
        return (self.root/slot/"access.log").read_text()

    def count(self):
        return D["counters"]()

    def rules(self):
        return D["snapshot"]()[0]

    def info(self,slot):
        loc=self.root/slot
        return dict(meta=json.loads((loc/"dual/dual.json").read_bytes()),owners=check_links(self.root,slot),
                    ports=(loc/"ports").read_text().splitlines())

    def live(self,value):
        pid,ticks=value.split()
        file=Path("/proc",pid,"stat")
        if not file.exists():
            return False
        stat=file.read_text().split(") ")[1].split()
        return stat[0]!="Z" and stat[19]==ticks

    def clean(self):
        assert D["snapshot"]()==self.before
        for file in ("cold.active","cold-a","cold-b","helpers.json","helpers.pending"):
            assert not (self.root/file).exists(),file
        assert not list(self.root.glob("h-*"))


def failure_checks(controller,base,s,io):
    """Late failures after a healthy C1. Only the test copy changes DNS port."""
    io.store(s,base)
    current=message(controller,"start")
    assert current["status"]=="started" and current["slot"]=="cold-a"
    previous=io.info(current["slot"])
    before=io.rules()
    changed=deepcopy(base)
    changed["profiles"]["devices"][1]["mode"]=2
    io.store(s,changed)
    failures=[]
    for n,label in enumerate(("occupied-3335","wrong-dns-listener")):
        with socket.socket() as other:
            if not n:
                other.bind(("127.0.0.1",3335))
                other.listen()
            result=message(controller,"start")
            if not n:
                assert other.getsockopt(socket.SOL_SOCKET,socket.SO_ACCEPTCONN)==1
        assert result["status"]=="rolled_back" and result["slot"]=="cold-a"
        assert result["stamp"]==current["stamp"] and result["planDigest"]==current["planDigest"]
        assert message(controller,"status")["status"]=="healthy"
        active=io.info("cold-a")
        assert previous["owners"][2:]==active["owners"][2:] and len(active["owners"])==3
        assert all(not io.live(owner) for owner in previous["owners"][:2])
        assert io.rules()==before and not (io.root/"cold-b").exists()
        assert tcp(TV,0,53)=="dns"
        flows=[verify_flow(active["meta"],label,src,s["scope"]["first"]+n,443,
                           io.count,lambda:io.log("cold-a")) for src in (TV,V6[0])]
        failures.append(dict(case=label,status=result["status"],oldStamp=True,sameHelper=True,
                             independentListenerPreserved=not n,flows=flows,dns=D["dns_result"]("none")))
        previous=active
    assert message(controller,"stop")["status"]=="stopped"
    io.clean()
    return failures


def execute(opt,fragments,iface):
    s=scope(iface,62300)
    root=Path("/tmp/fss-trial."+s["scope"]["id"]+secrets.token_hex(2))
    root.mkdir(mode=0o700)
    shutil.copy(opt.node,root/"node-tool")
    for filename,data in launch_files(opt.bins,opt.emulated).items():
        if opt.faults and filename=="ss_shunt_cold.sh":
            # Leave the original slot untouched. The candidate resolver
            # will listen successfully, but on a different port.
            directive=b"echo 'bind-port 39553'"
            assert data.count(directive)==1
            data=data.replace(directive,b'if [ "$slot" = cold-b ]; then echo "bind-port 39552"; else echo "bind-port 39553"; fi')
        (root/filename).write_bytes(data)
    doc=fixture(fragments,D["CAPS"])
    env=dict(os.environ,FSS_SHUNT_TRIAL="1")
    script=["busybox","sh",root/"trial.sh"]
    before=D['snapshot']()
    p=sp.Popen([*script,"cold-run",root],stdin=sp.PIPE,stdout=sp.PIPE,env=env)
    try:
        assert message(p)["status"]=="ready"
        if opt.faults:
            result=failure_checks(p,doc,s,Local(root,before))
        else:
            result=matrix(opt,root,p,doc,s,Local(root,before))
        assert message(p,'status')['status']=='stopped'
    finally:
        p.communicate(timeout=30)
        assert not p.returncode
        assert json.loads(run(*script,"cold-recover",root,env=env))["status"]=="restored"
        assert D['snapshot']()==before
        shutil.rmtree(root)
    return result


def main():
    parser=argparse.ArgumentParser()
    for k in ('node','bins','anyserver'):
        parser.add_argument(k,type=lambda x:Path(x).resolve(strict=True))
    parser.add_argument("--emulated",type=lambda x:Path(x).resolve(strict=True))
    parser.add_argument("--faults",action="store_true")
    opt=parser.parse_args()
    if not __debug__:
        raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B16")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B16="isolated"))
    os.umask(0o077)
    iface="b15c00000016"
    D['lab'](iface,"b15w00000016")
    run("ip","-n","client","addr","add",OTHER+"/24","dev","remote")
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        tmp=Path(folder)
        with services(tmp,opt.bins,opt.anyserver) as fragments:
            result=execute(opt,fragments,iface)
    print(json.dumps(result))


if __name__=="__main__":
    main()
