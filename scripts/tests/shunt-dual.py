#!/usr/bin/env python3
"""B15. Disposable IPv4+IPv6 links. No production profile or public network.
python3 -BS scripts/tests/shunt-dual.py NODE_TOOL PROC_TOOL XRAY CHINADNS
CHINADNS can be a wrapper for the packaged AArch64 binary under QEMU.
"""
import argparse
import copy
from contextlib import contextmanager, ExitStack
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

HERE=Path(__file__).resolve().parent
KIT=HERE/"fixtures/shunt-v2-b15"
U=runpy.run_path(str(HERE/"shunt-udp4.py"))
B,SS,TV,MAC,DEST,GW=[U[k] for k in ("B","SS","TV","MAC","DEST","GW")]
LAN6="2001:db8:15:1::"
WAN6="2001:db8:15:2::"
V6=[LAN6+"10",LAN6+"11"]
PEER=WAN6+"2"
V4WAN="198.51.100.1"
CAPS=dict(ipv6Ready=True,ip6tables=True,redirectV6=True,ipsetV6=True,xtMacV6=True,policyRoutingV6=True,tproxyV6=True)
CLIENT=["ip","netns","exec","client"]
WAN=["ip","netns","exec","wan"]
CASES={"nas":("tv","tv"), "mac":("tv","tv"), "wrong-mac":("pc","remaining_xray"),
       "wrong-ip":("pc","tv"), "shared":("tv","pc"), "cidr":("pc","tv"),
       "skip":("tv","remaining_xray"), "pure-ip":("tv","remaining_xray")}
EXITS={"tv":"proxy2","pc":"proxy1","remaining_xray":"proxy3"}
TAGS={"tv":"in_tv","pc":"direct-main-in","remaining_xray":"tproxy-in"}
run=U["run"]


def scope(iface,first):
    s=U["TCP"]["scope"](iface=iface,token=secrets.token_hex(6),shared=38333)
    s.update(ports=[443,3478],first=first,last=first+39)
    return dict(scope=s,v6=dict(sources=V6,target=PEER))


def request(node,fragments,case,caps,enabled=True):
    snap=U['TCP']['scenario']()
    snap['proxyIpv6']=enabled
    snap['capabilities'].update(caps)
    p=snap["profiles"]
    a,b=p["devices"]
    a["rules"]=[B["rule"]("nas_rule",2,addresses=[DEST+"/32",PEER+"/128"])]
    a["default_target"]=B["target"](3)
    for gate in (p["default_gate"],a["gate"],b["gate"]):
        gate.update(udp=True,quic_block=True)
    if case=="shared":
        b.update(match_mode="ip_mac",ip="192.0.2.20",mac=MAC,mac_hint=MAC,ipv6_mode="mac")
    if case in ("cidr","shared"):
        p["devices"].reverse()
    if case=="wrong-mac":
        a.update(mac="02:00:00:13:00:20",mac_hint="02:00:00:13:00:20")
    if case=="wrong-ip":
        a.update(ip="192.0.2.20")
    if case=="skip":
        a.update(ipv6_mode="skip")
    if case=="pure-ip":
        a.update(match_mode="ip",mac="",mac_hint="",ipv6_mode="skip")
    if case=="mac":
        a.update(ip="",match_mode="mac")
    for item,ob in zip(snap["nodes"],fragments):
        item["configDigest"]=B["digest"](B["encode"](ob))
    plan=B['invoke'](node,"shunt-plan",snap)
    required={o['tag'] for o in plan['outbounds']}
    return dict(snapshot=snap,plan=plan,outbounds=[o for o in fragments if o['tag'] in required])


def render(node,path,req,s):
    return B['invoke'](node,'shunt-dual',dict(snapshot=req["snapshot"],plan=req["plan"],**s),"--output-dir",path)


def static(node):
    fragments=[B['fragment'](str(i)) for i in (1,2,3)]
    reasons={}
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        s=scope("b15c00000001",62010)
        s["scope"]["id"]="0123456789ab"
        for flag,reason in (("disabled","disabled"),("ipv6Deferred","deferred"),("ipv6Ready","wan_not_ready"),
                            ("ip6tables","ip6tables_unavailable"),("ipsetV6","ipset6_unavailable"),
                            ("policyRoutingV6","policy_routing6_unavailable"),("redirectV6","redirect6_unavailable"),
                            ("tproxyV6","tproxy6_unavailable"),
                            ("xtMacV6",""),("ready","")):
            caps=dict(CAPS)
            if flag not in ("disabled","ready"):
                caps[flag]=flag=="ipv6Deferred"
            r=request(node,fragments,"nas",caps,flag!="disabled")
            path=Path(tmp)/flag
            meta=render(node,path,r,s)
            assert meta["reason"]==reason and meta["filterAAAA"]==bool(reason)
            assert meta["requested"]==(flag!="disabled")
            assert (meta["v6"] is None)==bool(reason)
            assert bool(list(path.glob("v6.*")))==(not reason)
            assert meta["v4"]["rows"][0]["deviceId"]=="tv"
            if flag=="xtMacV6":
                assert meta["devices"][0]["ipv6Skip"]=="xt_mac_unavailable"
                assert [e["deviceId"] for e in meta["v6"]["rows"]]==["remaining_xray"]
            if not reason:
                for table in ("filter","mangle","nat"):
                    lines=(path/("v6."+table+".add")).read_text()
                    assert TV not in lines and "192.0.2.0/24" not in lines
            reasons[flag]=reason or ("skip_to_default" if flag=="xtMacV6" else "dual")
        # AX89X has readable tables but lacks both the rule family and REDIRECT userspace.
        both=request(node,fragments,"nas",dict(CAPS,policyRoutingV6=False,redirectV6=False))
        warnings={w["code"] for w in both["plan"]["warnings"]}
        assert {"policy_routing6_unavailable","redirect6_unavailable"} <= warnings
        assert both["plan"]["ipv6"]["reason"]=="policy_routing6_unavailable"
        bad=Path(tmp)/"bad"
        for v in (dict(s,v6=dict(target=PEER,sources=[V6[0],LAN6+"0010"])),
                  dict(s,scope=dict(s["scope"],interface="br0")),
                  dict(s,scope=dict(s["scope"],ports=[53,443])),
                  dict(s,v6=dict(target="::1",sources=V6))):
            B['invoke'](node,'shunt-dual',dict(snapshot=r["snapshot"],plan=r["plan"],**v),"--output-dir",bad,ok=False)
            assert not bad.exists()
    return reasons


def endpoints():
    fragments,server=U["endpoints"](DEST)
    server.update(routing={"rules":[]},outbounds=[dict(tag="deny",protocol="blackhole")])
    for n,i in enumerate(server['inbounds'],1):
        i['settings']['network']="tcp,udp"
        for addr,src in ((DEST,"127.15.0."+str(n)),(PEER,WAN6+"a"+str(n))):
            tag="exit%d_%s"%(n,"6" if addr==PEER else "4")
            allow=dict(network="tcp,udp",ip=[addr],port="3478,443")
            server["routing"]["rules"].append(dict(type="field",inboundTag=[i['tag']],outboundTag=tag,**allow))
            server["outbounds"].append(dict(tag=tag,protocol="freedom",sendThrough=src,
                settings=dict(finalRules=[dict(action="allow",**allow),dict(action="block")])))
    # Exercise IPv6 on the proxy transport itself, separately from the
    # IPv4-carried node which stays available during the outage test.
    extra=copy.deepcopy(server["inbounds"][1])
    extra.update(tag="ss2v6",listen=PEER,port=38735)
    server["inbounds"].append(extra)
    for r in server["routing"]["rules"]:
        if r["inboundTag"]==["ss2"]:
            r["inboundTag"].append("ss2v6")
    return fragments,server


def transport6(fragments):
    native=copy.deepcopy(fragments)
    native[1]["settings"]["servers"][0].update(address=PEER,port=38735)
    return native


def guest(name,iface):
    run("ip","netns","add",name)
    run("ip","link","add",iface,"type","veth","peer","name","remote")
    run("ip","link","set","remote","netns",name)
    run("ip","link","set",iface,"up")


def hosts(name,dev="remote"):
    def ip(*args):
        run("ip","-n",name,*args)
    ip("link","set","lo","up")
    if name=="client":
        ip("link","set",dev,"address",MAC)
    ip("link","set",dev,"up")
    ip("addr","add",(TV if name=="client" else DEST)+"/24","dev",dev)
    if name=="client":
        # Limit sysctls to this disposable Ubuntu client, never the gateway.
        run(*CLIENT,"sysctl","-w","net.ipv6.conf."+dev+".use_tempaddr=2")
        run(*CLIENT,"sysctl","-w","net.ipv6.conf."+dev+".dad_transmits=0")
        for tail in ("201","202"):
            ip("-6","addr","add",LAN6+tail+"/64","dev",dev,"mngtmpaddr","nodad")
        for _ in range(50):
            addresses=run("ip","-n",name,"-6","-o","addr","show","dev",dev,"scope","global").decode()
            temporary=[l.split()[3].split("/")[0] for l in addresses.splitlines()
                       if " temporary " in l and " tentative " not in l]
            if len(set(temporary))==2:
                break
            time.sleep(.05)
        assert len(set(temporary))==2, "two temporary IPv6 addresses required"
        V6[:]=sorted(temporary)
        ip("route","add","default","via",GW)
        ip("-6","route","add","default","via",LAN6+"1")
    else:
        ip("-6","addr","add",PEER+"/64","dev",dev,"nodad")
        for n in (1,2,3):
            ip("-6","addr","add",WAN6+"a"+str(n)+"/128","dev","lo","nodad")
        ip("route","add","default","via",V4WAN)
        ip("-6","route","add","default","via",WAN6+"1")


def lab(client,wan):
    run("mount","-t","tmpfs","tmpfs","/run")
    Path("/run/lock").mkdir()
    for lock in ("fancyss.lock","fancyss-online-update.lock","koolss.lock","fss_shunt_hot_reload.lock"):
        Path("/run/lock",lock).touch()
    run("ip","link","set","lo","up")
    for key in ("net.ipv4.ip_forward","net.ipv6.conf.all.forwarding"):
        run("sysctl","-w",key+"=1")
    for name,dev,addr,v6 in (("client",client,GW,LAN6),("wan",wan,V4WAN,WAN6)):
        guest(name,dev)
        run("ip","addr","add",addr+"/24","dev",dev)
        run("ip","-6","addr","add",v6+"1/64","dev",dev,"nodad")
        hosts(name)


@contextmanager
def services(tmp,xray):
    fragments,server=endpoints()
    path=tmp/"server.json"
    path.write_bytes(B["encode"](server))
    peer=sp.Popen([*WAN,sys.executable,"-BS",KIT/"lab.py","server"],stdout=sp.PIPE)
    core=sp.Popen([*WAN,xray,"run","-c",path],stdout=sys.stderr)
    try:
        assert select.select([peer.stdout],[],[],6)[0] and peer.stdout.readline()==b'ready\n'
        time.sleep(.15)
        assert core.poll() is None
        yield fragments
    finally:
        for child in (core,peer):
            child.terminate()
            child.wait(timeout=5)


def client(src,sport,kind):
    raw=run(*CLIENT,sys.executable,"-BS",KIT/"lab.py",kind,src,str(sport))
    return raw.decode().strip()


def dns_config(work,policy):
    return ("bind-addr "+GW+"\nbind-port 39553\nchina-dns "+DEST+"#39554\ntrust-dns "+DEST+"#39554\n"
            "chnlist-file "+str(work)+"/chn\ngfwlist-file "+str(work)+"/gfw\ndefault-tag gfw\n"+
            {"all":"no-ipv6\n","proxy":"no-ipv6 tag:gfw\n","none":""}[policy])


def dns_result(policy):
    data=run(*CLIENT,sys.executable,"-BS",KIT/"lab.py","dns").decode()
    result=json.loads(data)
    assert result=={"proxyA":True,"directA":True,"proxyAAAA":policy=="none","directAAAA":policy!="all"},result
    return result

# Fail the real final IPv6 NAT transaction. All earlier hooks must be present.
# Installed by the disposable test harness only, never shipped in the controller.
FAULT="""if [ "$family.$1" = 6.nat ]; then
            iptables -t nat -nL "F154_${key}_N" >/dev/null &&
            iptables -t mangle -nL "F154_${key}_M" >/dev/null &&
            ip6tables -t mangle -nL "F156_${key}_M" >/dev/null || return 1
            echo reached > ./late
            awk '$1=="COMMIT"{print "-A MISSING_B15_TRIAL -j RETURN"} {print}' "$file.add" | ip6tables-restore -n
        else
            "$xt-restore" -n <"$file.add"
        fi"""


def shell_code(fault=False):
    t=(SS/"ss_shunt_dual.sh").read_text()
    if fault:
        cmd='"$xt-restore" -n <"$file.add"'
        assert t.count(cmd)==1
        t=t.replace(cmd,FAULT)
    return t


def read_status(p):
    assert select.select([p.stdout],[],[],20)[0]
    line=p.stdout.readline()
    assert line,(p.poll(),"controller closed")
    st=json.loads(line)
    assert st["filterAAAA"]== (not st["ipv6"])
    return st


def snapshot():
    return ([run(cmd,"-t",t,"-S") for cmd in ("iptables","ip6tables") for t in ("nat","mangle","filter")],
            [run("ip",flag,"rule") for flag in ("-4","-6")],
            [run("ip",flag,"route","show","table","315",stderr=sp.DEVNULL) if
             b"lookup 315" in run("ip",flag,"rule") else b"" for flag in ("-4","-6")],run("ipset","save"))


def changes(root,opt,s,packet,fail):
    shutil.copy(opt.node,root/"node-tool")
    (root/"scope.json").write_bytes(B["encode"](s))
    (root/"xray-request.json").write_bytes(B["encode"](packet))
    shutil.copy(SS/"ss_shunt_trial.sh",root/"trial.sh")
    shutil.copy(SS/"ss_shunt_ondemand.sh",root/"ss_shunt_ondemand.sh")
    t=shell_code(fail).replace("/koolshare/bin/proc-tool",str(opt.proc)).replace("/koolshare/bin/xray",str(opt.xray))
    (root/"ss_shunt_dual.sh").write_text(t)


@contextmanager
def board(opt,fragments,case,s,fail=False,disabled=False):
    root=Path("/tmp/fss-trial."+s["scope"]["id"]+secrets.token_hex(2))
    root.mkdir(mode=0o700)
    before=snapshot()
    try:
        packet=request(opt.node,fragments,case,CAPS,not disabled)
        changes(root,opt,s,packet,fail)
        cmd=["busybox","sh",root/"trial.sh"]
        env=dict(os.environ,FSS_SHUNT_TRIAL="1")
        caps=json.loads(run(*cmd,"dual-probe",root,env=env))
        assert caps==CAPS,caps
        p=sp.Popen([*cmd,"dual-run",root],stdin=sp.PIPE,stdout=sp.PIPE,env=env)
        try:
            if fail:
                assert p.wait(timeout=15)==70 and (root/"late").is_file()
                assert snapshot()==before
                yield None
            else:
                st=read_status(p)
                yield p,st,root,json.loads((root/"dual/dual.json").read_bytes())
        finally:
            out=p.communicate(timeout=12)[0]
            if not fail:
                assert p.returncode==0 and b"dual: restored" in out
            assert b"clean" in run(*cmd,"dual-recover",root,env=env)
            assert snapshot()==before
    finally:
        shutil.rmtree(root)


def hits(data):
    chain=""
    result={}
    for raw in data.splitlines():
        line=raw.split()
        if raw.startswith("Chain "):
            chain=line[1]
        elif line and line[0].isdigit() and chain.startswith("F15"):
            k=chain+"/"+line[2]
            result[k]=result.get(k,0)+int(line[0])
    return result


def counters():
    return hits("".join(run(cmd,"-t",t,"-nvxL").decode()
                        for cmd in ("iptables","ip6tables") for t in ("nat","mangle","filter")))


def assert_flow(meta,before,after,addr,name,action):
    family=meta['v6' if ":" in addr else 'v4']
    row=next(r for r in family['rows'] if r["deviceId"]==name)
    def delta(c,t):
        k=c+"/"+t
        return after.get(k,0)-before.get(k,0)
    ans={table:delta(family['prefix']+"_"+table[0].upper(),row[table])
         for table in ("nat","mangle","filter")}
    ans.update(redirect=delta(row['nat'],"REDIRECT"),tproxy=delta(row['mangle'],"TPROXY"),
               reject=delta(row['filter'],"REJECT"))
    expected={"tcp":(1,0,0,1,0,0),"udp":(0,1,0,0,1,0),"block":(0,1,1,0,0,1)}
    assert tuple(ans.values())==expected[action],(addr,name,action,ans)
    return ans


def check_access(rows,log):
    for row in rows:
        entries=[line for line in log.splitlines() if ":"+str(row["sport"])+" accepted " in line]
        if row["protocol"]=="block":
            assert not entries
        else:
            assert len(entries)==1 and row["exit"]+"]" in entries[0] and "["+row["tag"]+" " in entries[0],entries
            row["accessVerified"]=True


def exercise(meta,case,sport,count,fetch,block=False,up=True):
    rows=[]
    for i,addr in enumerate([TV]+(V6 if up else [])):
        name=CASES[case][int(i>0)]
        for proto in (["tcp","udp","block"] if block else ["tcp","udp"]):
            before=count()
            actual=client(addr,sport,proto)
            delta=assert_flow(meta,before,count(),addr,name,proto)
            assert actual==("none" if proto=="block" else EXITS[name]),(name,actual,proto)
            rows.append(dict(source=["ipv4","ipv6-a","ipv6-b"][i],sport=sport,protocol=proto,
                        tag=TAGS[name] if proto!="block" else "",device=name,exit=actual,counts=delta))
            sport+=1
    check_access(rows,fetch())
    return rows


def dns(opt,tmp,status):
    policy=status["dns"]
    (tmp/"chn").write_text("direct.test\n")
    (tmp/"gfw").write_text("proxy.test\n")
    (tmp/"dns.conf").write_text(dns_config(tmp,policy))
    child=sp.Popen([opt.dns,"-C",tmp/"dns.conf"],stdout=sp.DEVNULL)
    try:
        time.sleep(.25)
        assert child.poll() is None
        return dns_result(policy)
    finally:
        child.terminate()
        child.wait(timeout=5)


def execute(opt,tmp,fragments,iface,wan):
    results=[]
    for n,case in enumerate([*CASES,"disabled","fail","native6"]):
        scenario=case if case in CASES else "nas"
        first=62010+n*50
        s=scope(iface,first)
        print("testing",case,file=sys.stderr,flush=True)
        result=dict(case=case)
        relay=transport6(fragments) if case=="native6" else fragments
        with board(opt,relay,scenario,s,case=="fail",case=="disabled") as ctx:
            if case=="fail":
                result["rolledBack"]=True
                for i,addr in enumerate([TV]+V6):
                    for j,proto in enumerate(["tcp","udp"]):
                        assert client(addr,first+i*2+j,proto)=="direct"
            else:
                p,st,root,meta=ctx
                fetch=lambda:(root/"access.log").read_text()
                assert st["ipv6"]==(case!="disabled")
                result["runs"]=[]
                for i,phase in enumerate(("ready","down","resume") if n==0 else ("ready",)):
                    if i:
                        run("ip","-6","addr","del" if i==1 else "add",WAN6+"1/64","dev",wan,*([] if i==1 else ["nodad"]))
                        p.stdin.write(b"refresh\n")
                        p.stdin.flush()
                        st=read_status(p)
                        assert st["ipv6"]==(i==2) and st["reason"]==("wan_not_ready" if i==1 else "")
                    if not st["ipv6"]:
                        assert not any("_M" in c or "_N" in c or "_F" in c for c in counters() if c.startswith("F156_"))
                    rows=exercise(meta,scenario,first+i*12,counters,fetch,n==0,st["ipv6"])
                    item=dict(phase=phase,policy=st,flows=rows)
                    if case in ("nas","disabled"):
                        item["dns"]=dns(opt,tmp,st)
                    result["runs"].append(item)
        result["restored"]=True
        results.append(result)
    return results


def main():
    p=argparse.ArgumentParser()
    for name in ("node","proc","xray","dns"):
        p.add_argument(name,type=lambda s:Path(s).resolve(strict=True))
    opt=p.parse_args()
    if not __debug__:
        raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B15")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B15="isolated"))
    os.umask(0o077)
    reasons=static(opt.node)
    clientif,wan="b15c00000001","b15w00000001"
    lab(clientif,wan)
    with tempfile.TemporaryDirectory(dir="/tmp") as root:
        tmp=Path(root)
        with services(tmp,opt.xray) as fragments:
            results=execute(opt,tmp,fragments,clientif,wan)
    print(json.dumps(dict(capabilities=reasons,temporaryIPv6=len(set(V6)),results=results,ok=True)))


if __name__=="__main__":
    main()
