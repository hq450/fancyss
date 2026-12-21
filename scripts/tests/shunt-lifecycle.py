#!/usr/bin/env python3
"""Private B30 host. The only live traffic is the B24 scoped client."""
import io as stream
import json
from pathlib import Path
import re
import runpy
import shutil
import sys
import subprocess
import tarfile

HERE=Path(__file__).resolve().parent
M=runpy.run_path(str(HERE/"shunt-archive.py"))
A,T,H,C,D,B,SS,src,put,msg,inject=[M[k] for k in ("A","T","H","C","D","B","SS","src","put","msg","inject")]
engine="china"

def fixture(auth,caps,arch,enabled=True):
    doc=A["fixture"](auth,caps,arch,enabled)
    for i,n in enumerate(doc["nodes"]):n["name"]="lab-node-"+str(i+1)
    doc["customPresets"]=[dict(id="hand",domains=["full:alpha.test"],ips=[])]
    tv,pc=doc["profiles"]["devices"]
    tv["rules"].append(dict(B["rule"]("paused",2,preset="hand"),enabled=False))
    pc["rules"]=[B["rule"]("sleeper",2,ports="443")]
    return doc

def inputs(folder,bins=None):
    M["inputs"](folder,bins)
    payload=folder/"b30.tar.gz"
    with tarfile.open(payload,"w:gz") as tf:
        def add(name,text):
            data=text.encode()
            info=tarfile.TarInfo(name)
            info.mode=0o700
            info.size=len(data)
            tf.addfile(info,stream.BytesIO(data))
        # Only run the scoped copies of installer helpers. All package files
        # stay untouched and inert inside the private program tree.
        for f in src.glob("ss_*"):
            if f.is_file():tf.add(f,"ks/scripts/"+f.name,recursive=False)
        for f in (SS.parent/"res").glob("*"):
            if f.is_file():tf.add(f,"ks/res/"+f.name,recursive=False)
        assets=(bins.parent/"webdist") if bins else Path("webdist")
        for name in ("shunt-v2.js","shunt-v2.css"):tf.add(assets/name,"ks/res/app/"+name)
        for f in SS.glob("ss*.sh"):tf.add(f,"ks/ss/"+f.name)
        for f in (SS/"rules").glob("*"):
            if f.is_file():tf.add(f,"ks/ss/rules/"+f.name)
        tf.add(SS/"websocket","ks/ss/websocket")
        tf.add(SS.parent/"webs/Module_shadowsocks.asp","ks/webs/Module_shadowsocks.asp")
        tf.add(SS.parent/"install.sh","ks/scripts/ss_install.sh")
        tf.add(SS.parent/"uninstall.sh","ks/scripts/uninstall_shadowsocks.sh")
        tf.add(HERE/"fixtures/shunt-v2-b30/lifecycle.sh","check30.sh")
        def fn(text,name):
            first=text.index("\n"+name+"(")+1
            return text[first:text.index("\n}",first)+2]+"\n"
        old=subprocess.check_output(["git","show","d7bd927:fancyss/scripts/ss_node_backup.sh"],cwd=src).decode()
        add("old-export.src","".join(fn(old,n) for n in ("fss_prepare_backup_node_json","fss_export_native_backup")))
        conf=(src/"ss_conf.sh").read_text()
        install=(SS.parent/"install.sh").read_text()
        uninstall=(SS.parent/"uninstall.sh").read_text()
        add("helper.src",fn(install,"atomic_install_file")+fn(uninstall,"remove_dbus_prefix")+fn(uninstall,"purge_fancyss_dbus")+
            "".join(fn(conf,f) for f in ("prepare_download_dir","backup_tar_copy_file","backup_tar_copy_bin",
             "backup_tar_generate_manifest","backup_tar_write_ready_marker","backup_tar_do","list_ss_clearable_keys","clear_ss_config_storage")))
        if bins: tf.add(bins/"geotool","ks/bin/geotool")
        for name in ("ss_shunt_presets","ss_node_common","ss_log","ss_node_backup","ss_shunt_backup","ss_lifecycle","ss_shunt_archive","ss_jq","ss_node_migrate"):
            tf.add(src/(name+".sh"),"copy/"+name+".sh")

def exercise(io,p,launch,events,doc,scope,mode):
    controller=M["Worker"](p,launch)
    root=str(io.root)
    try:
        assert re.fullmatch("/tmp/fss-trial[.][a-f0-9]{16}",root)
        assert io.shell("cd "+root+" && sh ./check-install.sh")=="installer-ok"
        db=M["Archive"](io)
        db.write("shunt_profiles.json",doc["profiles"])
        assert db.run("install",source={"source":"new"})["status"]=="adopted"
        return A["exercise"](io,controller,launch,events,doc,scope,mode,scenario=matrix)
    finally:
        if controller.poll() is None:controller.communicate(timeout=35)

def matrix(io,p,doc,s,pending,changed,unused,config,verify,invoke,observations):
    db=M["Archive"](io)
    root=str(io.root)
    sh=lambda c:io.shell("set -e; umask 077; cd "+root+"; "+c)
    sh("cp request.json original.json; tar -xzf b30.tar.gz")
    io.store(s,pending)
    put(io,"tier.options",changed)
    assert invoke("txn-save")==dict(status="saved",savedRev=8,appliedRev=7)
    compact = None
    def check():
        live=db.run("load")
        if compact:
            assert live["profiles"]==compact["profiles"]
            assert live["appliedProfiles"]==compact["appliedProfiles"]
            assert all("extra" in r for r in live["customPresets"]+live["appliedCustomPresets"])
            return
        assert live["profiles"]==pending["profiles"]
        assert live["appliedProfiles"]==doc["profiles"]
        assert live["customPresets"]==live["appliedCustomPresets"]==doc["customPresets"]
        assert live["slots"]["slots"]["tv"]==3341
        db.private()
    check()
    assert msg(p,"stop")["status"]=="stopped"
    p.communicate(timeout=40)
    assert p.returncode==0
    io.clean()
    text=sh("if busybox sh ./check30.sh >checks 2>failures;then cat checks;else tail -5 checks;tail -3 failures |cut -c1-110;echo FAILED;fi")
    if text.endswith("FAILED"):
        raise AssertionError(text[-290:])
    cases=text.splitlines()
    assert cases[-1]=="complete",cases[-2:]
    compact=db.run("load")
    for field, prior in [("profiles",pending),("appliedProfiles",doc)]:
        for before,after in zip(prior["profiles"]["devices"],compact[field]["devices"]):
            assert before["id"]==after["id"] and before["gate"]==after["gate"]
            assert [(r["id"],r["target"],r["enabled"])for r in before["rules"]]==[(r["id"],r["target"],r["enabled"])for r in after["rules"]]
    sh("mkdir -p bindings; cp "+str(B["ASSETS"]/"dat")+"/*.dat configs/fancyss/shunt-ledger/extra/*.dat bindings/; "+
       "sed -i 's|"+str(B["ASSETS"]/"dat")+"|"+root+"/bindings|g' ss_shunt_*.sh trial.sh")
    check()
    print("passed",len(cases)-1,"storage checks",file=sys.stderr,flush=True)
    # The backup contains draft revision 8. Rebooted service must use 7.
    p.restart()
    config("boot")
    assert invoke("txn-boot")==dict(status="started",appliedRev=7)
    assert msg(p,"status")["status"]=="healthy"
    check()
    put(io,"tier.probes",T["witnesses"](doc,pending))
    config("explicit")
    receipt=invoke("txn-apply")
    assert receipt["status"]=="applied" and receipt["appliedRev"]==8,(receipt.get("status"),receipt.get("code"),receipt.get("stage"))
    assert db.run("load")["appliedProfiles"]==compact["profiles"]
    assert msg(p,"stop")["status"]=="stopped"
    p.communicate(timeout=35)
    assert p.returncode==0
    io.clean()
    return dict(cases=cases[:-1],observations=observations)

if __name__=="__main__":A["main"](globals())
