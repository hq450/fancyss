#!/usr/bin/env python3
"""B22. Run the real managed functions with private Xray and synthetic SOCKS endpoints."""
import argparse
import json
import runpy
import os
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile

HERE=Path(__file__).resolve().parent
SRC=HERE.parents[1]/"fancyss/scripts"
KIT=HERE/"fixtures/shunt-v2-b22"
HOST="127.0.0.1"
FALLBACK="fss_m_2_tv___default___default"
MATCH="fss_m_2_tv_video_domain"


def dump(p,data):
    p.write_text(json.dumps(data,sort_keys=True,separators=(",",":"))+"\n")


def functions(root):
    source=(SRC/"ss_shunt_hot_reload.sh").read_text()
    names=("hot_proc_start_time","hot_copy","hot_render_rules","hot_write_candidate_config",
           "hot_check_live_rules","hot_list_outbounds","hot_add_outbounds","hot_replace_rules",
           "hot_remove_added","hot_remove_outbound_confirmed","hot_ensure_ignlist_ips","hot_rollback_ignlist_ips")
    with (root/"hot.sh").open("w") as f:
        for name in names:
            start=source.index("\n"+name+"() ")+1
            end="\n)" if name=="hot_render_rules" else "\n}"
            f.write(source[start:source.index(end,start)+2]+"\n")
    for n in ("ss_common_util","ss_shunt_managed"):
        shutil.copy(SRC/(n+".sh"),root)
    shutil.copy(KIT/"check.sh",root)


def config(n,port):
    def proxy(i):
        addr="::1" if i in (3,4) else HOST
        ob=dict(tag="proxy"+str(i),protocol="socks",settings=dict(servers=[dict(address=addr,port=28230+i)]))
        if i==4:ob["streamSettings"]=dict(sockopt=dict(dialerProxy="proxy2"))
        return ob
    def rule(tag,source,dest,**cond):
        return dict(type="field",ruleTag=tag,inboundTag=[source],outboundTag="proxy"+str(dest),**cond)
    rows=[rule("fss_socks_in","socks-in",1),rule("fss_customer_ip","foreign",8,domain=["full:foreign.test"]),
          rule(MATCH,"in_tv",n,network="tcp",port=str(port),domain=["full:video.test"]),
          rule(FALLBACK,"in_tv",8,network="tcp,udp"),rule("foreign_tail","foreign",1,network="tcp,udp")]
    return dict(log=dict(access="access.log",loglevel="warning"),
        api=dict(tag="api",listen=HOST+":28221",services=["RoutingService","HandlerService"]),
        inbounds=[dict(protocol="socks",port=p,tag=t,listen=HOST,settings=dict(auth="noauth",udp=False))
                  for p,t in enumerate(["socks-in","in_tv","foreign"],28222)],
        outbounds=[proxy(i) for i in ([1,8] if n==1 else [1,n])],
        routing=dict(domainStrategy="AsIs",rules=rows if n==1 else rows[2:4]))


def fixture(root):
    root.mkdir(mode=0o700)
    functions(root)
    docs={"base":(1,80),"blue":(2,80),"moved":(2,81),"green":(3,80),"chain":(4,80),"dead":(9,80)}
    for k,args in docs.items():
        dump(root/(k+".json"),config(*args))
    # Present landing first to exercise the dependency sort.
    full=config(4,80)
    full["outbounds"].append(config(2,80)["outbounds"][1])
    dump(root/"full-chain.json",full)
    docs["full-chain"]=(4,80)
    bad=("duplicate","collision","cycle","legacy-dialer","listener")
    for name in bad:
        v=config(2,80)
        if name=="duplicate":v["routing"]["rules"].append(v["routing"]["rules"][0])
        if name=="collision":v["outbounds"][0]["settings"]["servers"][0]["port"]=28238
        if name=="cycle":v["outbounds"][1]["streamSettings"]=dict(sockopt=dict(dialerProxy="proxy2"))
        if name=="legacy-dialer":v["outbounds"][1]["proxySettings"]=dict(tag="proxy1")
        if name=="listener":v["inbounds"][0]["port"]+=100
        dump(root/(name+".json"),v)
        docs[name]=(2,80)
    stages=[]
    def step(label,old,new,result=0,fault="none"):
        def hit(key,port):
            n,p=docs[key]
            return "proxy"+str(n if port==p else 8)
        proof=[dict(inbound="in_tv",domain="video.test",port=p,network="tcp",
                    before=hit(old,p),after=hit(new,p)) for p in (80,81,82)]
        proof += [dict(inbound="foreign",domain="foreign.test",port=80,network="tcp",before="proxy8",after="proxy8")]
        if fault=="no-proof":proof=proof[-1:]
        if fault=="bad-pre":proof[0]["before"]="proxy8"
        dump(root/(label+".checks"),proof)
        stages.append(f"step {label} {new} {result} {fault} {old if result else new}")
    step("unchanged","base","base")
    step("unverified","base","blue",2,"no-proof")
    step("wrong-live","base","blue",2,"bad-pre")
    for name in (*bad,"chain"):
        step("reject-"+name,"base",name,2)
    step("bad-endpoint","base","dead",1)
    step("lost-add","base","blue",1,"lost-add")
    step("first","base","blue")
    step("idempotent","blue","blue")
    step("stale-conditions","blue","moved",1,"stale")
    step("lost-replace","blue","moved",1,"lost-replace")
    step("port-change","blue","moved")
    step("relay","moved","chain")
    step("relay-repeat","chain","chain")
    step("refuse-cleanup","chain","green",1,"refuse-remove")
    step("retire","chain","green")
    previous="green"
    for i,next_node in enumerate(["blue","green","blue","green","base"]):
        step("cycle"+str(i+1),previous,next_node)
        previous=next_node
    step("both-new","base","full-chain")
    step("both-remove","full-chain","base")
    (root/"commands").write_text("\n".join(stages)+"\n")


def compiler_checks(node,tmp):
    # Feed the original node-tool output directly into the Shell renderer.
    # A third party owns even "fss_..." suffixes without an active ID.
    b=runpy.run_path(str(HERE/"shunt-xray.py"))
    configs=[]
    for name,sample,_ in b["scenarios"]():
        if name not in ("mixed","legacy"):continue
        folder=tmp/name
        b["export"](node,folder,b["envelope"](node,sample))
        configs.append(json.loads((folder/"xray.json").read_bytes()))
    before,after=configs
    lab=tmp/"merge"
    lab.mkdir()
    functions(lab)
    dump(lab/"compiled.json",after)
    (lab/"additions").write_text("")
    (lab/"active").write_text("retired|1|old.domains\n")
    def extra(name):
        return dict(type="field",ruleTag=name,network="tcp",inboundTag=["external"],outboundTag="direct")
    def apply(old,expected):
        dump(lab/"before.json",old)
        rc=sp.run(["busybox","sh","-ec",r"""
          . ./hot.sh
          HOT_WORK=$PWD
          XRAY_CONFIG=$PWD/before.json
          FSS_SHUNT_RUNTIME_ACTIVE_FILE=$PWD/active
          hot_render_rules compiled.json
          hot_write_candidate_config ""
        """],cwd=lab).returncode
        assert (rc==0)==expected,rc
        assert json.loads((lab/"before.json").read_bytes())==old
        if expected:return json.loads((lab/"next.json").read_bytes())
    import copy
    mixed=copy.deepcopy(before)
    rules=mixed["routing"]["rules"]
    start=next(i for i,r in enumerate(rules) if r["ruleTag"].startswith("fss_m_"))
    suffix=extra("foreign_tail")
    prefix=extra("fss_third_party_domain")
    rules[start:start]=[prefix,extra("fss_retired_ip__100"),extra("fss_default"),rules[start]]
    rules.append(suffix)
    merged=apply(mixed,True)
    desired=copy.deepcopy(after)
    desired["routing"]["rules"].insert(start,prefix)
    desired["routing"]["rules"].append(suffix)
    assert merged["routing"]["rules"]==desired["routing"]["rules"]
    assert merged["outbounds"]==before["outbounds"]
    assert apply(merged,True)==merged
    crossed=copy.deepcopy(mixed)
    crossed["routing"]["rules"].insert(start+2,extra("foreign_inside"))
    apply(crossed,False)
    dup=copy.deepcopy(mixed)
    dup["routing"]["rules"].append(suffix)
    apply(dup,False)
    print("B11 merge, legacy cleanup, idempotence, interleave and foreign duplicate checks passed",file=sys.stderr)


def main():
    p=argparse.ArgumentParser()
    for name in ("xray","tool","peer"):
        p.add_argument(name,type=lambda f:Path(f).resolve(strict=True))
    p.add_argument("--export",type=lambda f:Path(f).resolve())
    p.add_argument("--node",type=lambda f:Path(f).resolve(strict=True))
    opt=p.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B22")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B22="isolated"))
    os.umask(0o077)
    sp.run(["ip","link","set","lo","up"],check=True)
    assert not Path("/proc/net/route").read_text().splitlines()[1:]
    with tempfile.TemporaryDirectory() as tmp:
        if opt.node:compiler_checks(opt.node,Path(tmp))
        root=opt.export or Path(tmp)/"lab"
        fixture(root)
        env=dict(os.environ,CORE=str(opt.xray),TOOL=str(opt.tool),PEER=str(opt.peer))
        sp.run(["busybox","sh","check.sh"],cwd=root,env=env,timeout=240,check=True)


if __name__=="__main__":main()
