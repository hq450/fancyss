#!/usr/bin/env python3
"""B23, real controller, loopback proxies and private B15 links only."""
import argparse
import copy
import json
import os
from pathlib import Path
import re
import runpy
import select
import shlex
import shutil
import subprocess as sp
import sys
import tempfile
import time

HERE=Path(__file__).resolve().parent
H=runpy.run_path(str(HERE/"shunt-chinadns.py"))
O,C,D,B,SS,TV,run=[H[k] for k in ("O","C","D","B","SS","TV","run")]
J=runpy.run_path(str(HERE/"shunt-joint.py"))
L=runpy.run_path(str(HERE/"shunt-managed.py"))
scripts=[]
engine="china"
COPY=copy.deepcopy
R=B["rule"]
T=B["target"]
HOST=D["DEST"]
PEER=D["PEER"]
PORT=38080


def inputs(where,bins=None):
    L["functions"](where)
    entry=(SS/"ssconfig.sh").read_text()
    i=entry.index("apply_saved_settings() {")
    (where/"tier_entry.sh").write_text(entry[i:entry.index("\n}",i)+2]+"\n")
    for f in ("ss_cron","ss_partial_apply","ss_shunt_dispatch"):
        shutil.copy(SS.parent/"scripts"/(f+".sh"),where)
    (where/"ss_shunt_tiers.sh").write_bytes(inject("tiers",(SS/"ss_shunt_tiers.sh").read_bytes()))
    if bins:shutil.copy(bins/"xapi-tool",where/"xapi23")


def inject(name,data):
    # Only the private staged script receives this resolver failure.
    if name=="tiers":
        hook=b'mv "$stage/dns.next" dns.conf && tier_sets dyn &&'
        assert data.count(hook)==1
        return data.replace(hook,hook+b'\n            { [ ! -f "$tier_work/inject" ] || echo "bad-key-b23" >>dns.conf; } &&')
    return data


def fixture(auth,caps,arch,enabled=True):
    doc=O["fixture"](auth,caps,arch)
    doc["proxyIpv6"]=enabled
    doc["xrayLists"]=COPY(B["EMPTY"])
    tv,pc=doc["profiles"]["devices"]
    pc.update(mode=0,ip="192.0.2.0/24")
    tv["gate"]["ingress_mode"]="chnroute"
    tv["rules"]=[R("video",2,ports="22",net="tcp"),R("secondary",1,ports="80,443",net="tcp")]
    tv["default_target"]=T(1)
    return doc


def cases(first):
    d=COPY(first)
    p=d["profiles"]
    tv,pc=p["devices"]
    opt=dict(cron=0,dns=128)
    def emit(label,tier,steps="",op="apply",hot=True,status="ok"):
        return (label,COPY(d),dict(opt,operation=op,hot=hot),tier,steps.split(),status)
    yield emit("same",0)
    tv.update(name="TV main",icon="tv")
    yield emit("metadata",0)
    tv.update(outbound_order=["node:2@test-2","node:1@test-1"])
    yield emit("display-order",0)
    pc["rules"]=[R("sleep",3,ports="8443")]
    yield emit("sleeping",0)
    opt["cron"]=7
    yield emit("cron",0,"cron")
    tv["rules"][0]["port"]="443-444"
    yield emit("rule-port",1,"routing")
    tv["rules"].reverse()
    yield emit("rule-order",1,"routing")
    tv["rules"].reverse()
    tv["rules"][0]["target"]=T(3)
    yield emit("add-outbound",2,"routing")
    p["devices"].reverse()
    yield emit("device-order",2,"firewall")
    p["devices"].reverse()
    tv["gate"]["ports"]="web"
    yield emit("gate",2,"firewall")
    tv["gate"].update(ports="all",udp=False)
    yield emit("udp-off",2,"firewall")
    tv["gate"]["udp"]=True
    tv["rules"][0]["port"]="22"
    opt["cron"]=13
    yield emit("mixed2",2,"cron firewall routing")
    opt["dns"]=256
    yield emit("dns-cache",3,"dns")
    tv["rules"][0]["port"]="443"
    yield emit("api-loss",1,"routing",status="preview_required")
    yield emit("escalate",1,"routing",status="preview_required")
    yield emit("hot-off",4,"restart",hot=False)
    yield emit("off-same",0,hot=False)
    yield emit("forced",4,"restart",op="restart")
    yield emit("cold",4,"restart",op="cold_restart")
    pc.update(mode=2,outbound_policy="pin_main")
    yield emit("first-3335",4,"restart")
    pc["mode"]=0
    yield emit("last-3335",4,"restart")
    pc["mode"]=7
    pc["rules"]=[]
    pc["gate"]["ingress_mode"]="chnroute"
    opt.update(cron=15,dns=128)
    yield emit("dedicated-add",4,"cron restart")
    pc["mode"]=0
    yield emit("dedicated-remove",4,"restart")
    p["default_acl_mode"]="follow"
    d["mainMode"]=2
    yield emit("main-off",4,"restart")
    p["default_acl_mode"]=0
    d["mainMode"]=7
    tv["rules"]=[R("helper",4,ports="443",net="tcp")]
    yield emit("sidecar",4,"restart")
    tv["gate"]["ingress_mode"]="on_demand"
    tv["rules"]=[R("site",2,domains=["full:alpha.test"]),
                 R("net",2,addresses=[HOST+"/32",PEER+"/128"])]
    yield emit("demand",4,"restart")
    tv["rules"][1]["custom_ips"]=["198.51.100.98/32","2001:db8:15:2::3/128"]
    yield emit("static",2,"static routing")
    tv["rules"][0]["custom_domains"]=["full:beta.test"]
    yield emit("dynamic",3,"dns routing")
    tv["gate"]["ports"]="443"
    tv["rules"][0]["custom_domains"]=["full:gamma.test"]
    tv["rules"][1]["custom_ips"]=[HOST+"/32",PEER+"/128"]
    opt.update(cron=19,dns=512)
    yield emit("dns-fail",3,"cron static firewall dns routing",status="rolled_back")
    yield emit("mixed3",3,"cron static firewall dns routing")
    tv["rules"].pop(0)
    yield emit("last-domain",3,"dns routing")
    yield emit("final-same",0)


def witnesses(old,new):
    # Independent decisions for every synthetic rule, including misses.
    def decide(d,host,ip,port):
        a=next(r for r in d["profiles"]["devices"] if r["id"]=="tv")
        for r in a["rules"]:
            if not r["enabled"]:continue
            if r["port"] and not any(int(v.split("-")[0])<=port<=int(v.split("-")[-1]) for v in r["port"].split(",")):continue
            if r["custom_domains"] and ("full:"+host) not in r["custom_domains"]:continue
            if r["custom_ips"] and ip not in [a.split("/")[0]for a in r["custom_ips"]]:continue
            return "proxy"+str(r["target"]["node_id"])
        return "direct" if a["gate"]["ingress_mode"]=="on_demand" else "proxy1"
    result=[]
    for port in (22,80,443,444,9999):
        for domain,ip in ([("test.test",HOST)] if port!=9999 else [
                ("other.test","192.0.2.81"),("alpha.test","192.0.2.81"),("beta.test","192.0.2.81"),
                ("gamma.test","192.0.2.81"),("net.test",HOST),("net.test","198.51.100.98")]):
            result.append(dict(inbound="in_tv",network="tcp",port=port,ip=ip,domain=domain,
                before=decide(old,domain,ip,port),after=decide(new,domain,ip,port)))
    return result


def put(io,name,data):
    file=str(io.root)+"/"+name
    if hasattr(io,"put"):
        io.put(file,B["encode"](data))
    else:Path(file).write_bytes(B["encode"](data))


def msg(p,verb):
    p.stdin.write((verb+"\n").encode())
    p.stdin.flush()
    assert select.select([p.stdout],[],[],65)[0],verb
    line=p.stdout.readline()
    assert line,(verb,p.poll())
    return json.loads(line)


def stream(io):
    out=io.shell(f"""cd {io.root}
    curl -fsSN --max-time 300 --noproxy '' --socks5-hostname 127.0.0.1:39456 http://198.51.100.99:38080/hold </dev/null >hold.log 2>hold.err 5<&- 6<&- 7<&- 8<&- 9<&- &
    echo $!""")
    assert out.isdecimal(),out
    for _ in range(30):
        if io.shell(f"test -s {io.root}/hold.log && echo ok || :"):return out
        time.sleep(.1)
    raise AssertionError("stream not established")


def sequence(io,pid):
    return int(io.shell(f"""cd {io.root}
    if [ -r /proc/{pid}/stat ] && [ "$(awk '{{print $3}}' /proc/{pid}/stat)" != Z ];then
      awk '$1!="proxy1"||$2!=NR{{exit 1}} END{{print NR}}' hold.log
    else echo -1;fi"""))


def tcp(io,slot,meta,sport,src,port,expected,owner="tv"):
    before=C["filter_stats"](meta,io.count(),src)
    if port==22:actual=C["tcp"](src,sport,22)
    elif port==443:actual=D["client"](src,sport,"tcp")
    else:actual=D["client"](src,sport,"udp")
    now=C["filter_stats"](meta,io.count(),src)
    delta={key:[a-b for a,b in zip(row,before[key])] for key,row in now.items()}
    assert actual==expected,(port,actual,expected,delta)
    assert delta[owner][int(port==3478)]==1,(owner,delta)
    assert not any(any(v)for k,v in delta.items()if k!=owner),delta
    entered=delta[owner][4 if port==3478 else 3]==1
    assert entered==(expected!="direct"),(entered,expected,delta)
    if entered:
        hits=[r for r in io.log(slot).splitlines()if ":"+str(sport)+" accepted " in r]
        assert len(hits)==1 and expected+"]" in hits[0],hits
    return dict(family=6 if ":"in src else 4,port=port,device=owner,counts=delta[owner],exit=actual)

def execute(io,p,events,doc,scope,mode):
    first=scope["scope"]["first"]
    io.store(scope,doc)
    put(io,"tier.options",dict(cron=0,dns=128,operation="apply",hot=True))
    start=msg(p,"start")
    assert start["status"]=="started",start
    slot=start["slot"]
    assert msg(p,"tier-init")["status"]=="initialized"
    io.isolated()
    watch=stream(io)
    results=[]
    serial=first
    actual=doc
    minute=0
    current=128
    for name,candidate,opt,tier,steps,status in cases(doc):
        print("begin",name,file=sys.stderr,flush=True)
        prior=io.info(slot)
        fw=io.rules()
        old_stamp=io.shell(f"ls -i {io.root}/tiers/applied.json").split()[0]
        identities=prior["owners"]
        prev=sequence(io,watch)
        assert prev>0
        io.store(scope,candidate)
        put(io,"tier.options",opt)
        put(io,"tier.probes",witnesses(actual,candidate))
        t=time.monotonic()
        forecast=msg(p,"tier-preview")
        assert (forecast.get("tier"),forecast.get("steps"))==(tier,steps),(name,forecast,tier,steps)
        if name=="escalate":put(io,"tier.options",dict(opt,hot=False))
        if name=="api-loss":io.shell(f"chmod 600 {io.root}/xapi23")
        if name=="dns-fail":io.shell(f"touch {io.root}/tiers/job/inject")
        sent=time.monotonic()
        try:r=msg(p,"tier-apply")
        finally:
            if name=="api-loss":io.shell(f"chmod 700 {io.root}/xapi23")
        done=time.monotonic()
        print(name,r,file=sys.stderr,flush=True)
        assert r["status"]==status,(name,r)
        assert r["tier"]==(4 if name in ("escalate","api-loss") else tier)
        if status=="ok":
            actual=candidate
            minute=opt["cron"]
            current=opt["dns"]
        assert r["cron"]==f"{minute} 4 * * *"
        slot=r["active"]
        after=io.info(slot)
        new_stamp=io.shell(f"ls -i {io.root}/tiers/applied.json").split()[0]
        fw_changed=fw!=io.rules()
        if tier!=4:assert fw_changed==("firewall" in steps and status=="ok"),(name,fw_changed)
        if not r["save"] or status!="ok":assert new_stamp==old_stamp,name
        owners=after["owners"]
        meta=after["meta"]
        assert (owners[0]!=identities[0])==(tier==4)
        assert (owners[1]!=identities[1])==(tier==4 or "dns" in steps)
        assert ("cache "+str(current)+"\n") in io.text(slot,"dns.conf")
        if tier==0 and name in ("same","off-same","final-same"):assert not r["save"]
        assert (3335 in [int(x.split()[0]) for x in after["ports"]])==(name=="first-3335")
        assert (len(owners)>2)==(name=="sidecar")
        assert msg(p,"status")["status"]=="healthy"
        for _ in range(25):
            last=sequence(io,watch)
            if (tier==4 and last<0) or (tier!=4 and last>prev):break
            time.sleep(.06)
        assert (last<0 if tier==4 else last>prev),(name,prev,last)
        if tier==4:watch=stream(io)
        tested=[]
        families=[TV]+([D["V6"][0]] if meta["v6"] else [])
        query=[]
        tv=next(a for a in actual["profiles"]["devices"]if a["id"]=="tv")
        demand=tv["gate"]["ingress_mode"]=="on_demand"
        for src in families:
            v6=src!=TV
            owner="pc" if name=="device-order" and not v6 else "tv"
            port=443 if name not in ("same","metadata","display-order","sleeping","cron","gate","mixed2","dns-cache","escalate","api-loss") else 22
            if name=="udp-off":port=3478
            if name=="sidecar" and v6:port=22
            if name=="main-off":
                owner="remaining_xray" if v6 else "pc"
                expected="proxy1" if v6 else "direct"
            elif owner=="pc" or name in ("udp-off","gate"):expected="direct"
            elif demand:
                expected="proxy2" if name in ("demand","mixed3","last-domain","final-same") else "direct"
            else:
                expected="proxy1"
                for rule in tv["rules"]:
                    if rule["network"] in ("tcp","tcp,udp") and any(int(x.split("-")[0])<=port<=int(x.split("-")[-1]) for x in rule["port"].split(",")):
                        expected="proxy"+rule["target"]["node_id"]
                        break
            tested.append(tcp(io,slot,meta,serial,src,port,expected,owner))
            serial+=1
        if name in ("mixed2","udp-off"):
            tested.append(tcp(io,slot,meta,serial,TV,3478 if name=="mixed2" else 443,"proxy1" if name=="mixed2" else "proxy3"))
            serial+=1
        if demand:
            active=next((r["custom_domains"][0][5:] for r in tv["rules"] if r["custom_domains"]),None)
            for family,key,kind in (("v4","shunt_od_dyn",1),("v6","shunt_od_dyn6",28)):
                if not meta[family]:continue
                st=meta[family]["sets"][key]
                assert re.fullmatch("F15[46]_[0-9a-f]{12}_s[0-9]+",st)
                if name in ("mixed3","dynamic","last-domain"):
                    assert "add " not in io.shell("ipset save "+st)
                if active and name not in ("static",):
                    for proto in ("udp","tcp"):
                        H["edit_set"](io,st,"empty")
                        n=events.stat().st_size
                        answers=H["client"](active,kind,proto,first+110)
                        assert sorted(H["TARGETS"][kind])==answers
                        cached=n==events.stat().st_size
                        if proto=="tcp":assert cached
                        ips=sorted(line.split()[2]for line in io.shell("ipset save "+st).splitlines()if line.startswith("add "))
                        assert answers==ips
                        query.append(dict(name=active,kind=kind,proto=proto,cache=cached,filled=len(ips)))
                if active and name not in ("static",):
                    src=TV if kind==1 else D["V6"][0]
                    data=run(*D["CLIENT"],sys.executable,"-BS",HERE/"shunt-joint.py","http",src,str(serial),active)
                    serial+=1
                    assert data.strip()==b"proxy2",(name,data)
                    query.append(dict(name=active,kind=kind,exit="proxy2"))
                if name in ("dynamic","mixed3","last-domain"):
                    host={"dynamic":"alpha.test","mixed3":"beta.test","last-domain":"gamma.test"}[name]
                    assert H["client"](host,kind,"udp",first+111)==H["DIRECT"][kind]
                    query.append(dict(name=host,kind=kind,removed=True))
            if name in ("demand","static"):
                for family,key in (("v4","shunt_od_dyn"),("v6","shunt_od_dyn6")):
                    if meta[family]:H["edit_set"](io,meta[family]["sets"][key],"empty")
            if name=="dynamic":
                for family,key in (("v4","shunt_od_dyn"),("v6","shunt_od_dyn6")):
                    if meta[family]:H["edit_set"](io,meta[family]["sets"][key],"empty")
        io.isolated()
        r.update(name=name,forecast=forecast,elapsedMs=round((done-sent)*1000),
            withPreviewMs=round((done-t)*1000),flows=tested,dns=query,
            listenerPorts=sorted(set(int(x.split()[0])for x in after["ports"])),
            firewallChanged=fw_changed,coreChanged=owners[0]!=identities[0],dnsChanged=owners[1]!=identities[1],
            sidecars=len(owners)-2,continuous=last>prev,longConnection=[prev,last])
        results.append(r)
    return dict(engine=engine,results=results,queries=[q for r in results for q in r["dns"]])


def main():
    parser=argparse.ArgumentParser()
    for x in ("node","bins","anyserver"):parser.add_argument(x,type=lambda s:Path(s).resolve(strict=True))
    opt=parser.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B23")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],dict(os.environ,FSS_B23="isolated"))
    os.umask(0o077)
    iface="b15c00000023"
    D["lab"](iface,"b15w00000023")
    for name,af in (("black_list","inet"),("black_list6","inet6")):
        run("ipset","create",name,"hash:ip","family",af)
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        tmp=Path(folder)
        inputs(tmp,opt.bins)
        scripts.extend(tmp/f for f in ("hot.sh","tier_entry.sh","ss_shunt_managed.sh","ss_shunt_tiers.sh","ss_common_util.sh","ss_cron.sh","ss_partial_apply.sh","ss_shunt_dispatch.sh","xapi23"))
        with H["authorities"](tmp) as events,C["services"](tmp,opt.bins,opt.anyserver,dns=True,joint=True) as auth:
            scenario=fixture(auth,D["CAPS"],"mtk")
            result=H["trial"](opt,C["scope"](iface,62000),events,scenario,"direct",globals())
    print(json.dumps(result))


if __name__=="__main__":main()
