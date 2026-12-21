#!/usr/bin/env python3
"""B24 state machine, storage faults and restarts; no system configuration."""
from pathlib import Path
import argparse
import copy
import fcntl
import json
import os
import runpy
import subprocess as sp
import tempfile

T=runpy.run_path(str(Path(__file__).with_name("shunt-tiers.py")))
B=T["B"]
opt=dict(hot=True,operation="apply",cron=0,dns=128)
keys="pid listeners rules sets dns exit slots files".split()


def tests(tool,root):
    db=root/"shunt-ledger"
    db.mkdir(mode=0o700)
    def j(op,ok=True,**data):
        r=sp.run([tool,"shunt-journal","--stdin","--output-dir",db],
                 input=B["encode"](dict(op=op,**data)),capture_output=True,timeout=8)
        assert bool(r.returncode)!=ok,(op,r.stderr[:180],r.stdout[:90])
        if ok:return json.loads(r.stdout)
    old=T["fixture"](["a","b","c","d"],T["D"]["CAPS"],"mtk")
    new=copy.deepcopy(old)
    rev=old["profiles"]["rev"]
    new["profiles"]["rev"]+=1
    new["profiles"]["devices"][0]["rules"][0]["port"]="443"
    def valid(ref):return dict(dict.fromkeys(keys,True),key=ref["key"])
    initial=dict(snapshot=old,options=opt)
    a=j("seed",**initial)
    j("init",False,**initial)
    h=j("init",verified=valid(a),**initial)
    assert h["applied"]==h["saved"]==a
    assert j("load",side="applied")["snapshot"]==old
    # An interrupted writer may leave a short staging file, never a new head.
    with (db/".publishing").open("wb") as f:
        f.write(b'{"digest":"truncated')
    assert j("state")==h
    directory=os.open(db,os.O_RDONLY|os.O_DIRECTORY)
    try:
        fcntl.flock(directory,fcntl.LOCK_EX)
        j("save",False,baseRev=rev,snapshot=new,options=opt)
    finally:os.close(directory)
    assert j("state")==h
    assert j("save",baseRev=rev,snapshot=old,options=opt)["status"]=="conflict"
    assert j("save",baseRev=rev+1,snapshot=new,options=opt)["status"]=="conflict"
    h=j("save",baseRev=rev,snapshot=new,options=opt)
    assert h["saved"]["rev"]==rev+1 and h["applied"]==a
    plan=B["invoke"](tool,"shunt-preview",dict(running=old,candidate=new,baseRev=rev+1))
    b=h["saved"]
    req=dict(requestId="j1")
    start=dict(confirmation=plan["confirmation"],tier=1,steps=["routing"],policy=opt)
    assert j("begin",**req,**dict(start,policy=dict(opt,dns=256)))["status"]=="conflict"
    assert j("begin",**req,**start)["stage"]=="prepared"
    assert j("save",baseRev=rev+1,snapshot=new,options=opt)["status"]=="conflict"
    assert j("load",side="last_good")["snapshot"]==old
    assert j("load",side="candidate")["snapshot"]==new
    assert not (db/".publishing").exists()
    assert j("load",side="candidate")["slots"]==B["invoke"](tool,"shunt-plan",new)["slots"]
    assert j("status",requestId="unrelated")["stage"]=="unknown"
    j("clear",False,**req)
    j("mark",False,**req,phase="published")
    j("commit",False,**req,verified=valid(b))
    j("mark",**req,phase="routing")
    j("mark",**req,phase="published")
    for key in keys:
        j("mark",False,**req,phase="verified",verified=dict(valid(b),**{key:False}))
        assert j("state")==h
    assert j("status",**req)["done"] is False
    j("mark",**req,phase="verified",verified=valid(b))
    assert j("state")==h
    j("commit",False,**req,verified=valid(a))
    blob=db/("generation-"+b["key"]+".json")
    raw=blob.read_bytes()
    blob.write_bytes(raw[:-10])
    j("commit",False,**req,verified=valid(b))
    assert j("state")==h
    blob.write_bytes(raw)
    err=j("error",**req)
    assert err["status"]=="failed_rollback_error" and err["affectedServices"] and err["recovery"]
    assert j("status",**req)==err
    j("rollback",False,**req,verified=valid(b))
    j("rollback",**req,verified=valid(a))
    old_result=j("clear",**req)
    assert old_result==j("status",**req)==j("begin",**req,**start)
    assert j("state")==h
    mismatch=dict(plan["confirmation"],candidateDigest="changed")
    assert j("begin",**req,**dict(start,confirmation=mismatch))["status"]=="conflict"
    for changed in [dict(tier=4,steps=["restart"]),dict(policy=dict(opt,dns=256))]:
        assert j("begin",**req,**dict(start,**changed))["status"]=="conflict"
    req["requestId"]="j2"
    j("begin",False,**req,**dict(start,tier=0))
    j("begin",**req,**start)
    for phase in ("routing","published","verified"):j("mark",**req,phase=phase,verified=valid(b))
    h2=j("commit",**req,verified=valid(b))
    assert h2["applied"]==h2["saved"]==b and h2["previous"]==a
    assert j("pending")["committed"]
    j("rollback",False,**req,verified=valid(a))
    j("clear",False,**req)
    j("ack",**req,verified=valid(b))
    r=j("clear",**req)
    assert r["status"]=="applied" and j("begin",**req,**start)==r
    assert j("pending")["pending"] is None
    newer=copy.deepcopy(new)
    newer["profiles"]["rev"]+=1
    newer["profiles"]["devices"][0]["name"]="later draft"
    preview=B["invoke"](tool,"shunt-preview",dict(running=new,candidate=new,baseRev=rev+1))
    assert j("begin",requestId="same",steps=[],tier=0,policy=opt,confirmation=preview["confirmation"])["status"]=="noop"
    assert j("save",baseRev=rev+1,snapshot=newer,options=opt)["applied"]==b
    assert j("load",side="saved")["snapshot"]==newer
    # Replaying the original caller after a later save must return the original receipt.
    assert j("status",**req)==j("begin",**req,**start)==r
    assert j("load",side="applied")["snapshot"]==new
    assert (db/("generation-"+a["key"]+".json")).is_file()
    stale=(db/"state.json").read_bytes()
    (db/"state.json").write_bytes(stale.replace(b'"rev":8',b'"rev":6'))
    j("state",False)
    (db/"state.json").write_bytes(stale)
    assert j("state")["applied"]==b
    j("status",False,requestId="../state")
    assert all((f.stat().st_mode&0o777)==0o600 for f in db.iterdir())
    db.chmod(0o755)
    j("state",False)
    db.chmod(0o700)
    os.symlink(db/"state.json",db/"txn.json")
    j("state",False)
    return dict(verificationFields=keys,base=rev,saved=rev+2,applied=rev+1,conflict=True,corruptRejected=True,unsafeRejected=True,
                busyRejected=True,stagingIgnored=True,slotCheck=True,receiptAfterSave=True,wrongIntentRejected=True,
                replay=True,noop=True,verifyBeforeCommit=True,committedRecovery=True,rollbackError=True)


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("tool",type=Path)
    args=parser.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    with tempfile.TemporaryDirectory(dir="/tmp") as temp:
        print(json.dumps(tests(args.tool.resolve(strict=True),Path(temp))))
