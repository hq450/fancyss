#!/usr/bin/env python3
"""B26: private archive fixtures plus verified B24 stop/start cycles."""
from copy import deepcopy
from pathlib import Path
import json
import re
import runpy
import shutil
import sys

HERE=Path(__file__).resolve().parent
A=runpy.run_path(str(HERE/"shunt-crash.py"))
G=runpy.run_path(str(HERE/"fixtures/shunt-v2-b05/guards.py"))
T,H,C,D,B,SS,src,put,msg,fixture,inject=[A[k] for k in ("T","H","C","D","B","SS","src","put","msg","fixture","inject")]
engine="china"


def inputs(folder,bins=None):
    A["inputs"](folder,bins)
    (folder/"configs").mkdir()
    shutil.copy(src/"ss_shunt_archive.sh",folder)
    shutil.copy(HERE/"fixtures/shunt-v2-b26/install.sh",folder/"check-install.sh")
    install=(SS.parent/"install.sh").read_text()
    first=install.index("# Capture ACL and the old shared tree")
    after=install.index('if [ -n "$archive_key" ]')
    assert first<install.index("# stop first",first)<install.index("fss_cleanup_acl_default_port_keys",first)<after
    for file,snippet in [("before",install[first:install.index("# stop first",first)]),
                         ("after",install[after:install.index("# dbus value",after)])]:
        (folder/(file+".sh")).write_text(snippet.replace("/koolshare/",'"$DIR"/'))
    # The profile branch runs under the usual locks and contains no crash hooks.
    shutil.copy(src/"ss_shunt_transaction.sh",folder)


class Worker:
    def __init__(self,p,launch):
        self.proc=p
        self.launch=launch
    def __getattr__(self,name):
        return getattr(self.proc,name)
    def restart(self):
        self.proc.communicate(timeout=35)
        assert self.proc.returncode==0
        self.proc=self.launch("cold-run")
        assert msg(self,None)["status"]=="ready"


class Archive:
    def __init__(self,io,suffix=""):
        self.io=io
        root=str(io.root)
        assert re.fullmatch("/tmp/fss-trial[.][a-f0-9]{16}",root)
        assert re.fullmatch("[a-z0-9-]*",suffix)
        self.dir=root+("/"+suffix if suffix else "")+"/configs/fancyss"
        if suffix:
            io.shell("umask 077; mkdir -p "+self.dir+"/shunt-ledger")
    def sh(self,cmd):
        return self.io.shell("set -e;umask 077;cd "+self.dir+"; "+cmd)
    def run(self,op,**fields):
        put(self.io,"archive.input",dict(op="archive-"+op,**fields))
        return self.command("<archive.input")
    def command(self,input_cmd):
        line=self.io.shell("cd "+str(self.io.root)+" && "+input_cmd+" ./node-tool shunt-journal --output-dir "+self.dir+"/shunt-ledger --stdin")
        return json.loads(line)
    def write(self,name,obj):
        assert name in ("shunt_profiles.json","shunt_applied.json","port_slots.json")
        put(self.io,"archive.input",obj)
        self.sh("cp "+str(self.io.root)+"/archive.input "+name+";chmod 600 "+name)
    def tree(self):
        return self.sh("for f in *.json shunt-ledger/*;do if [ -f \"$f\" ];then ls -id \"$f\";md5sum \"$f\";fi; done |sort")
    def private(self):
        self.sh("""ls -ldn . shunt-ledger | awk '$1!="drwx------"{exit 1}'
ls -ln *.json shunt-ledger/* | awk '$1!="-" "rw-------"{exit 1}'""")


def paths(io):
    cases=[]
    def ok(name):
        print("passed",name,file=sys.stderr,flush=True)
        cases.append(name)
    clean=dict(source="new")
    a=Archive(io,"new")
    assert a.run("info")["status"]=="missing"
    res=a.run("install",source=clean)
    assert res["status"]=="initialized" and res["appliedRev"] is None,res
    assert a.run("boot",enabled=True)["status"]=="unapplied"
    doc=a.run("load")["profiles"]
    assert doc["devices"]==[] and doc["version"]==2
    old=a.tree()
    assert a.run("install",source=clean)["status"]=="existing" and a.tree()==old
    a.private()
    ok("first-install-replay")
    draft=dict(doc,rev=2,default_acl_mode=0)
    assert a.run("save",baseRev=1,profiles=draft)["status"]=="saved"
    assert a.run("save",baseRev=1,profiles=draft)["status"]=="conflict"
    assert a.run("boot",enabled=False)==dict(ok=True,status="disabled")
    assert a.run("boot",enabled=True)["status"]=="unapplied"
    assert a.run("load")["profiles"]==draft
    ok("disabled-no-applied")
    legacy=G["snapshot"]([G["rule"]("game")],extra={"ss_acl_default_port":"22,443"})
    b=Archive(io,"old")
    first=b.run("install",source=legacy)
    assert first["status"]=="migrated" and first["appliedRev"] is None,first
    v=b.run("load")
    assert v["profiles"]["remaining_xray"]["rules"][0]["id"]=="game"
    assert v["profiles"]["migration_meta"]["legacy_source_digest"]==first["legacySourceDigest"]
    assert b.sh("jq -r '.data.source.dbus.ss_acl_default_port' shunt-ledger/source-*.json")=="22,443"
    ok("dbus-backup")
    post=deepcopy(legacy)
    post["dbus"]["ss_acl_default_ports"]=post["dbus"].pop("ss_acl_default_port")
    seal=dict(source=post,baseRev=1,sourceKey=first["sourceKey"])
    assert b.run("seal",**seal)["status"]=="sealed"
    assert b.run("seal",**seal)["status"]=="conflict"
    base=b.tree()
    assert b.run("install",source=post)["status"]=="existing"
    assert b.run("install",source=dict(post,dbus=dict(reversed(list(post["dbus"].items())))))["status"]=="existing"
    extra=dict(post,mainId="3")
    assert b.run("install",source=extra)["contextChanged"]
    assert base==b.tree()
    ok("post-defaults-replay")
    changed=deepcopy(post)
    changed["dbus"]["ss_acl_default_ports"]="8443"
    x=b.run("install",source=changed)
    assert int(b.sh("ls shunt-ledger/incoming-*|wc -l"))==1
    base=b.tree()
    assert x["status"]=="legacy_changed" and set(x["choices"])=={"keep","remigrate","diff"}
    assert x==b.run("diff",source=changed) and x["changedKeys"]==["ss_acl_default_ports"]
    choice=dict(baseRev=1,sourceDigest=x["sourceDigest"])
    assert b.run("keep",source=dict(changed,mainId="3"),**choice)["status"]=="conflict"
    assert b.tree()==base
    assert b.run("keep",source=changed,**choice)["status"]=="kept"
    assert b.run("load")["profiles"]==v["profiles"]
    assert b.run("install",source=changed)["status"]=="existing"
    ok("downgrade-diff-keep")
    newer=deepcopy(changed)
    newer["dbus"]["ss_basic_shunt_rules"]=G["b64"]([G["rule"]("second")])
    x=b.run("diff",source=newer)
    assert b.run("remigrate",source=newer,**choice)["status"]=="conflict"
    assert b.run("remigrate",source=newer,baseRev=1,sourceDigest=x["sourceDigest"])["status"]=="remigrated"
    v=b.run("load")
    assert v["savedRev"]==2 and v["appliedRev"] is None
    assert v["profiles"]["remaining_xray"]["rules"][0]["id"]=="second"
    assert int(b.sh("ls shunt-ledger/prior-*|wc -l"))==2
    b.private()
    ok("downgrade-remigrate")
    unknown=G["snapshot"](extra={"ss_acl_port_user_1":"extra"})
    r=Archive(io,"review").run("install",source=unknown)
    assert r["migration"]["status"]=="review" and r["appliedRev"] is None
    ok("legacy-review")
    c=Archive(io,"v1")
    demo=json.loads((HERE/"fixtures/shunt-v2/catalog/profiles.json").read_text())["legacy"]
    c.write("shunt_profiles.json",demo)
    c.write("shunt_applied.json",dict(demo,rev=3))
    assert c.run("install",source=clean)["origin"]=="v1"
    y=c.run("load")
    assert y["savedRev"]==4 and y["appliedRev"]==3
    assert [dev["id"] for dev in y["profiles"]["devices"]]==["old","paused","tv"]
    assert not y["profiles"]["devices"][1]["enabled"] and y["profiles"]["devices"][0]["mode"]==2
    assert c.run("boot",enabled=True)["profiles"]==y["appliedProfiles"]
    assert c.sh("jq -r '.data.saved|fromjson|.version' shunt-ledger/source-*.json")=="1"
    ok("v1-separate-snapshots")
    u=Archive(io,"v2")
    u.write("shunt_profiles.json",y["profiles"])
    u.write("shunt_applied.json",dict(demo,rev=3))
    assert u.run("install",source=clean)["status"]=="adopted"
    assert u.run("load")["appliedProfiles"]==y["appliedProfiles"]
    original=u.tree()
    assert u.run("install",source=clean)["status"]=="existing" and u.tree()==original
    ok("mixed-v2-v1")
    assert u.run("discard",baseRev=2)["status"]=="conflict"
    assert u.run("discard",baseRev=4)["status"]=="discarded"
    z=u.run("load")
    assert z["profiles"]==z["appliedProfiles"]==dict(y["appliedProfiles"],rev=5)
    ok("discard-monotonic")
    for name,payload,status in [("future",dict(doc,version=3),"future_schema"),("incomplete",dict(doc,devices=None),"corrupted")]:
        t=Archive(io,name)
        t.write("shunt_profiles.json",payload)
        before=t.tree()
        reply=t.run("install",source=clean)
        assert reply["status"]==status and reply["readOnly"] and t.tree()==before,reply
        ok(name)
    for fname in ["shunt_profiles.json","shunt_applied.json","port_slots.json","shunt-ledger/archive.json"]:
        u.sh("mv "+fname+" prior;echo broken >"+fname)
        prev=u.tree()
        assert u.run("install",source=clean)["status"]=="corrupted"
        assert not u.run("boot",enabled=True)["ok"] and u.tree()==prev
        u.sh("mv prior "+fname)
        ok("corrupt-"+fname)
    u.sh("mv shunt_profiles.json prior; ln -s prior shunt_profiles.json")
    assert not u.run("install",source=clean)["ok"]
    u.sh("rm shunt_profiles.json; mv prior shunt_profiles.json")
    ok("symlink")
    u.sh("mv shunt_applied.json prior")
    assert u.run("load")["status"]=="corrupted"
    u.sh("mv prior shunt_applied.json")
    u.private()
    ok("missing-running")
    return cases


def exercise(io,p,launch,events,doc,scope,mode):
    controller=Worker(p,launch)
    try:
        assert io.shell("cd "+str(io.root)+" && sh ./check-install.sh")=="installer-ok"
        storage=paths(io)+["installer-hooks"]
        db=Archive(io)
        db.write("shunt_profiles.json",doc["profiles"])
        assert db.run("install",source={"source":"new"})["status"]=="adopted"
        output=A["exercise"](io,controller,launch,events,doc,scope,mode,scenario=matrix,original_revs=(9,))
        output["storage"]=storage
        return output
    finally:
        if controller.poll() is None:controller.communicate(timeout=30)


def matrix(io,p,doc,s,pending,changed,unused,config,verify,invoke,observations):
    db=Archive(io)
    reports=[]
    def record(name,saved,live):
        info=db.run("load")
        assert info["savedRev"]==saved and info["appliedRev"]==live,(name,info["status"])
        assert info["profiles"]["rev"]==saved and info["appliedProfiles"]["rev"]==live
        if saved==live:assert info["profiles"]==info["appliedProfiles"]
        assert info["slots"]["slots"]["tv"]==3341
        assert info["runtimeState"]==("stored" if saved==live else "draft_pending")
        assert db.run("boot",enabled=True)["profiles"]==info["appliedProfiles"]
        db.private()
        io.isolated()
        reports.append(dict(name=name,saved=saved,applied=live,slot=3341))
        print("passed",name,file=sys.stderr,flush=True)
    def restart(live):
        p.restart()
        config("boot")
        assert invoke("txn-boot")==dict(status="started",appliedRev=live)
        assert msg(p,"status")["status"]=="healthy"
    def salt():
        return io.info(db.sh("cat "+str(io.root)+"/cold.active"))["owners"]
    record("initialized-verified",7,7)
    identity=salt()
    io.store(s,pending)
    put(io,"tier.options",changed)
    assert invoke("txn-save")==dict(status="saved",savedRev=8,appliedRev=7)
    record("save-only",8,7)
    assert salt()==identity
    before=db.tree()
    assert db.run("install",source={"source":"new"})["status"]=="existing" and db.tree()==before
    record("installed-again",8,7)
    # Leave request.json pointing at the edited candidate. A fresh worker
    # MUST reload the older applied generation instead of that mutable file.
    restart(7)
    assert identity!=salt()
    record("restart-with-draft",8,7)
    assert db.run("load")["profiles"]==pending["profiles"]
    identity=salt()
    assert db.run("discard",baseRev=7)["status"]=="conflict"
    assert db.run("discard",baseRev=8)["status"]=="discarded"
    assert salt()==identity
    record("discard-while-running",9,9)
    restart(9)
    record("restart-after-discard",9,9)
    assert msg(p,"stop")["status"]=="stopped"
    assert db.run("boot",enabled=False)["status"]=="disabled"
    pending["profiles"]["rev"]=10
    io.store(s,pending)
    put(io,"tier.options",changed)
    assert invoke("txn-save")==dict(status="saved",savedRev=10,appliedRev=9)
    assert msg(p,"status")["status"]=="stopped"
    record("saved-disabled",10,9)
    restart(9)
    record("reenable-with-draft",10,9)
    # Compare the actual stored snapshots again under the B23 preview gate.
    put(io,"tier.probes",T["witnesses"](doc,pending))
    config("explicit")
    receipt=invoke("txn-apply")
    assert receipt["status"]=="applied" and receipt["appliedRev"]==10,receipt.get("status")
    record("explicit-apply",10,10)
    # Reinstall with a changed legacy source. Keeping the newer profile
    # must not touch either the running processes or their routing plan.
    legacy=G["snapshot"]()
    request=db.run("install",source=legacy)
    assert request["status"]=="legacy_changed"
    identity=salt()
    assert db.run("keep",source=legacy,baseRev=10,sourceDigest=request["sourceDigest"])["status"]=="kept"
    assert identity==salt()
    record("keep-after-rollback",10,10)
    restart(10)
    record("restart-after-apply",10,10)
    later=deepcopy(pending)
    later["profiles"]["rev"]=11
    later["profiles"]["devices"][0]["name"]="new draft"
    io.store(s,later)
    options=dict(changed,dns=128,cron=19)
    put(io,"tier.options",options)
    assert invoke("txn-save")==dict(status="saved",savedRev=11,appliedRev=10)
    later["profiles"]["rev"]=12
    later["profiles"]["devices"][0]["name"]="second edit"
    assert db.run("save",baseRev=11,profiles=later["profiles"])["status"]=="saved"
    def stored_options(which):
        command="cd "+str(io.root)+"; echo '"+json.dumps(dict(op="load",side=which))+"' | ./node-tool shunt-journal --output-dir "+db.dir+"/shunt-ledger --stdin | jq -ce .options"
        return json.loads(io.shell(command))
    assert stored_options("saved")==options and stored_options("applied")==changed
    record("second-edit",12,10)
    restart(10)
    record("restart-after-second-edit",12,10)
    identity=salt()
    assert db.run("discard",baseRev=12)["status"]=="discarded"
    assert stored_options("saved")==changed and salt()==identity
    record("restore-options",13,13)
    assert msg(p,"stop")["status"]=="stopped"
    p.communicate(timeout=30)
    assert p.returncode==0
    io.clean()
    return dict(cases=reports,observations=observations)


if __name__=="__main__":A["main"](globals())
