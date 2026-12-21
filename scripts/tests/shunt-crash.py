#!/usr/bin/env python3
"""B24: restart the apply worker at real checkpoints, never the host."""
import argparse
from copy import deepcopy
import json
import os
from pathlib import Path
import re
import runpy
import secrets
import shutil
import subprocess as sp
import sys
import tempfile
import time

HERE=Path(__file__).resolve().parent
T=runpy.run_path(str(HERE/"shunt-tiers.py"))
H,O,C,D,B,SS,TV,run=[T[k] for k in ("H","O","C","D","B","SS","TV","run")]
msg=C["message"]
put=T["put"]
inject=lambda name,data:data
engine="china"
src=SS.parent/"scripts"


def inputs(folder,bins=None):
    T["inputs"](folder,bins)
    # No B23 startup injection in the commit suite.
    shutil.copy(SS/"ss_shunt_tiers.sh",folder)
    shutil.copy(SS/"ss_shunt_txn_lab.sh",folder)
    source=(src/"ss_shunt_hot_reload.sh").read_text()
    with (folder/"hot.sh").open("a") as f:
        for name in ("hot_backup","hot_apply_transaction","hot_rollback"):
            start=source.index("\n"+name+"() {")+1
            f.write(source[start:source.index("\n}",start)+2]+"\n")
    # SIGKILL exists only in the staged test copy. $$ is this trial.sh
    # process, never a PID taken from user input, DNS or production Xray.
    hook=r'''txn_boundary() {
        local me extra stop
        stop=$(jq -r .stop tx.request) || return 1
        if [ "$stop" = "$1" ]; then
            read -r me extra </proc/self/stat
            [ "$me" = "$$" ] && [ "$me" -gt 1 ] || return 1
            printf '{"status":"interrupt","stage":"%s"}\n' "$1"
            kill -KILL "$$"
        fi
        return 0
    }'''
    body=(src/"ss_shunt_transaction.sh").read_text()
    assert body.count("txn_boundary() { :; }")==1
    (folder/"ss_shunt_transaction.sh").write_text(body.replace("txn_boundary() { :; }",hook))


def fixture(auth,caps,arch,enabled=True):
    d=T["fixture"](auth,caps,arch,enabled)
    tv=d["profiles"]["devices"][0]
    tv["gate"].update(ingress_mode="on_demand",ports="all")
    tv["rules"]=[B["rule"]("site",2,domains=["full:alpha.test"]),
                 B["rule"]("net",2,addresses=[D["DEST"]+"/32",D["PEER"]+"/128"])]
    return d


def exercise(io,initial,launch,events,doc,scope,mode,scenario=None,original_revs=()):
    root=str(io.root)
    p=initial
    baseline=doc["profiles"]["rev"]
    pending=deepcopy(doc)
    card=pending["profiles"]["devices"][0]
    pending["profiles"]["rev"]=baseline+1
    card.update(name="pending")
    card["gate"]["ports"]="443"
    card["rules"]=[B["rule"]("site",3,domains=["full:beta.test"]),
                   B["rule"]("net",3,addresses=[D["DEST"]+"/32",D["PEER"]+"/128","198.51.100.98/32"])]
    options=dict(operation="apply",hot=True,cron=0,dns=128)
    changed=dict(options,cron=17,dns=256)
    old,new=baseline,baseline+1
    first=scope["scope"]["first"]
    serial=first
    reports=[]
    observations=[]
    def ledger(op,**fields):
        # Read only the scrubbed metadata or a digest of the private generation.
        assert op in ("state","pending","status")
        return json.loads(io.shell("cd "+root+" && echo '"+json.dumps(dict(op=op,**fields),separators=(",",":"))+
            "'| ./node-tool shunt-journal --output-dir "+root+"/shunt-ledger --stdin"))
    def config(request,stop=""):
        assert re.fullmatch("[a-zA-Z0-9_-]+",request)
        put(io,"tx.request",dict(requestId=request,stop=stop))
    def verify(response):
        nonlocal serial
        slot=response["active"]
        rev=response["rev"]
        assert old<=rev<=new+4
        current=io.info(slot)
        meta=current["meta"]
        assert [x["port"] for x in meta["v4"]["rows"]if x["deviceId"]=="tv"]==[3341]
        initial_policy=rev==old or rev in original_revs
        chosen,other=("alpha.test","beta.test") if initial_policy else ("beta.test","alpha.test")
        expected="proxy2" if initial_policy else "proxy3"
        row=dict(rev=rev,traffic=[],dns=[])
        for family,kind,source in (("v4",1,TV),("v6",28,D["V6"][0])):
            if not meta[family]:continue
            st=meta[family]["sets"]["shunt_od_dyn"+("6" if kind==28 else "")]
            H["edit_set"](io,st,"empty")
            answers=H["client"](other,kind,"udp",first+110)
            assert answers==H["DIRECT"][kind] and 'add ' not in io.shell("ipset save "+st),(other,answers)
            answers=H["client"](chosen,kind,"tcp",first+110)
            ips=sorted(line.split()[2]for line in io.shell("ipset save "+st).splitlines()if line.startswith("add "))
            assert answers==sorted(H["TARGETS"][kind])==ips
            row["dns"].append(dict(type=kind,matched=chosen,removed=other,members=len(ips)))
            for port in (22,443):
                want="direct" if not initial_policy and port==22 else expected
                row["traffic"].append(T["tcp"](io,slot,meta,serial,source,port,want))
                serial+=1
                assert serial<first+118
        io.isolated()
        observations.append(row)
        return row
    def invoke(verb,fail_verify=False):
        response=msg(p,verb)
        while response["status"]=="probe":
            verify(response)
            reply="denied" if fail_verify else "verified"
            fail_verify=False
            response=msg(p,reply)
        return response
    def restart():
        nonlocal p
        out,err=p.communicate(timeout=12)
        assert p.returncode in (-9,137,255),(p.returncode,err[-180:] if err else "")
        p=launch("cold-resume")
        assert msg(p,None)["status"]=="ready"
    try:
        io.store(scope,doc)
        put(io,"tier.options",options)
        put(io,"tier.probes",T["witnesses"](doc,pending))
        config("init")
        assert msg(p,"start")["status"]=="started"
        assert msg(p,"tier-init")["status"]=="initialized"
        assert invoke("txn-init")["status"]=="initialized"
        if scenario:
            return scenario(io,p,doc,scope,pending,changed,ledger,config,verify,invoke,observations)
        io.store(scope,pending)
        put(io,"tier.options",changed)
        assert invoke("txn-save")==dict(status="saved",savedRev=new,appliedRev=old)
        head=ledger("state")
        assert head["saved"]["key"]!=head["applied"]["key"]
        # Rotate callback types so all entry paths run against a fresh
        # controller. No normal exit trap can mask a missing recovery.
        phases=["prepared","cron","static","firewall","dns","routing","publishing","published","verified"]
        for i,phase in enumerate(phases):
            req="interrupted-"+phase
            trigger=["txn-start","txn-reapply","txn-wan"][i%3]
            print("interrupt",phase,trigger,file=sys.stderr,flush=True)
            config(req,phase)
            result=invoke("txn-apply")
            assert result==dict(status="interrupt",stage=phase),result
            restart()
            pre=ledger("pending")
            assert pre["pending"]["phase"]==("routing" if phase=="publishing" else phase) and not pre["committed"] and ledger("state")==head
            assert msg(p,"txn-status")["done"] is False
            # The caller must not be able to overwrite the interrupted job.
            assert msg(p,"txn-apply")==dict(status="recovery_required")
            recovered=invoke(trigger)
            assert recovered["status"]=="failed_rolled_back" and recovered["requestId"]==req,recovered
            assert recovered["savedRev"]==new and recovered["appliedRev"]==old
            assert msg(p,"txn-status")==recovered and ledger("state")==head
            assert ledger("pending")["pending"] is None
            assert msg(p,trigger)==dict(status="clean")
            reports.append(dict(stage=phase,trigger=trigger,receipt=recovered,observation=observations[-1]))
        config("verify-denied")
        result=invoke("txn-apply",True)
        assert result["status"]=="failed_rolled_back" and ledger("state")==head,result
        assert observations[-2]["rev"]==new and observations[-1]["rev"]==old
        reports.append(dict(stage="negative-probe",receipt=result,observation=observations[-1]))
        config("recovery-denied","prepared")
        assert invoke("txn-apply")["status"]=="interrupt"
        restart()
        problem=invoke("txn-wan",True)
        assert problem["status"]=="failed_rollback_error" and problem["recovery"] and problem["affectedServices"],problem
        assert msg(p,"txn-status")==problem and ledger("state")==head
        assert ledger("pending")["pending"] is not None
        retry=invoke("txn-start")
        assert retry["status"]=="failed_rolled_back" and ledger("state")==head
        reports.append(dict(stage="retry",failure=problem,receipt=retry,observation=observations[-1]))
        config("post-commit","committed")
        assert invoke("txn-apply")["status"]=="interrupt"
        restart()
        assert ledger("pending")["committed"]
        assert not msg(p,"txn-status")["done"]
        assert ledger("state")["applied"]==head["saved"]
        result=invoke("txn-reapply")
        assert result["status"]=="applied" and result["appliedRev"]==new,result
        assert msg(p,"txn-status")==result
        reports.append(dict(stage="committed",trigger="txn-reapply",receipt=result,observation=observations[-1]))

        third=deepcopy(pending)
        third["profiles"]["rev"]+=1
        third["profiles"]["devices"][0]["name"]="forced"
        io.store(scope,third)
        put(io,"tier.probes",T["witnesses"](pending,third))
        put(io,"tier.options",dict(changed,operation="restart"))
        config("cold-interrupt","restart")
        assert invoke("txn-save")==dict(status="saved",savedRev=new+1,appliedRev=new)
        head=ledger("state")
        assert invoke("txn-apply")==dict(status="interrupt",stage="restart")
        restart()
        result=invoke("txn-wan")
        assert result["status"]=="failed_rolled_back" and ledger("state")==head,result
        reports.append(dict(stage="restart",trigger="txn-wan",receipt=result,observation=observations[-1]))
        config("post-receipt","receipt")
        assert invoke("txn-apply")==dict(status="interrupt",stage="receipt")
        restart()
        receipt=msg(p,"txn-status")
        assert receipt["done"] and receipt["status"]=="applied" and ledger("pending")["committed"]
        assert invoke("txn-start")==receipt and ledger("pending")["pending"] is None
        reports.append(dict(stage="receipt",trigger="txn-start",receipt=receipt,observation=observations[-1]))
        final=deepcopy(third)
        final["profiles"]["rev"]+=1
        final["profiles"]["devices"][0]["name"]="final"
        io.store(scope,final)
        put(io,"tier.options",changed)
        config("post-cleanup","cleanup")
        assert invoke("txn-save")==dict(status="saved",savedRev=new+2,appliedRev=new+1)
        assert invoke("txn-apply")==dict(status="interrupt",stage="cleanup")
        restart()
        receipt=msg(p,"txn-status")
        config("post-cleanup")
        assert invoke("txn-wan")==receipt and ledger("pending")["pending"] is None
        reports.append(dict(stage="cleanup",trigger="txn-wan",receipt=receipt,observation=observations[-1]))
        final["profiles"]["rev"]+=1
        final["profiles"]["devices"][0]["name"]="published"
        io.store(scope,final)
        config("normal")
        assert invoke("txn-save")==dict(status="saved",savedRev=new+3,appliedRev=new+2)
        receipt=invoke("txn-apply")
        assert receipt==msg(p,"txn-status") and receipt["status"]=="applied" and receipt["appliedRev"]==new+3,receipt
        reports.append(dict(stage="normal",receipt=receipt,observation=observations[-1]))
        config("same")
        result=invoke("txn-apply")
        assert result["status"]=="noop" and result==msg(p,"txn-status"),result
        reports.append(dict(stage="same",receipt=result))
        assert msg(p,"stop")["status"]=="stopped"
        p.communicate(timeout=20)
        assert p.returncode==0
        io.clean()
        return dict(cases=reports,observations=observations)
    finally:
        if p.poll() is None:
            p.communicate(timeout=30)


def main(suite=None):
    parser=argparse.ArgumentParser()
    for x in ("node","bins","anyserver"):parser.add_argument(x,type=lambda s:Path(s).resolve(strict=True))
    opt=parser.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B24")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",suite["__file__"] if suite else __file__,*sys.argv[1:]],dict(os.environ,FSS_B24="isolated"))
    os.umask(0o077)
    iface="b15c00000024"
    D["lab"](iface,"b15w00000024")
    for name,af in (("black_list","inet"),("black_list6","inet6")):
        run("ipset","create",name,"hash:ip","family",af)
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        tmp=Path(folder)
        with H["authorities"](tmp) as events,C["services"](tmp,opt.bins,opt.anyserver,dns=True,joint=True) as auth:
            doc=(suite["fixture"] if suite else fixture)(auth,D["CAPS"],"mtk")
            scope=C["scope"](iface,62000)
            before=D["snapshot"]()
            root=Path("/tmp/fss-trial."+scope["scope"]["id"]+secrets.token_hex(2))
            root.mkdir(mode=0o700)
            try:
                (suite["inputs"] if suite else inputs)(root,opt.bins)
                shutil.copy(opt.node,root/"node-tool")
                shutil.copy(opt.bins/"chinadns-ng",root/"od-chinadns")
                shutil.copy(opt.bins/"dnsmasq",root/"od-dnsmasq")
                shutil.copy(H["SCRIPT"],root)
                shutil.copy(SS/"ss_shunt_chinadns.sh",root)
                (root/"dns-mode").write_text("direct\n")
                for name,data in C["launch_files"](opt.bins).items():
                    (root/name).write_bytes(suite["inject"](name,data) if suite else data)
                io=O["Local"](root,before)
                io.original=io.shell("ipset save black_list")
                io.original6=io.shell("ipset save black_list6")
                def launch(verb):
                    return sp.Popen(["busybox","sh",root/"trial.sh",verb,root],stdin=sp.PIPE,stdout=sp.PIPE,
                                     env=dict(os.environ,FSS_SHUNT_TRIAL="1"))
                p=launch("cold-run")
                assert msg(p,None)["status"]=="ready"
                result=(suite["exercise"] if suite else exercise)(io,p,launch,events,doc,scope,"direct")
            finally:
                shutil.rmtree(root)
    print(json.dumps(result))


if __name__=="__main__":main()
