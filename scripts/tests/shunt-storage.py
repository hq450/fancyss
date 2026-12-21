#!/usr/bin/env python3
"""Exercise the physical /jffs and /data path branches with a bounded tmpfs.
No router filesystem or directory on the host is remounted."""
from copy import deepcopy
from pathlib import Path
import argparse
import json
import os
import runpy
import shutil
import subprocess as sp
import sys
import tempfile

J=runpy.run_path(str(Path(__file__).with_name("shunt-journal.py")))
T=J["T"]


def check(root,name):
    mount=root/name
    mount.mkdir()
    sub=Path("koolshare/configs/fancyss/shunt-ledger")
    ledger=mount/sub
    def journal(op,error=None,**params):
        cmd=["chroot",root,"/node-tool","shunt-journal","--stdin","--output-dir","/"+name+"/"+str(sub)]
        p=sp.run(cmd,input=json.dumps(dict(op=op,**params)).encode(),capture_output=True,timeout=10)
        if error:
            assert p.returncode!=0 and error in p.stderr.decode(),p.stderr[:120]
        else:
            assert p.returncode==0,p.stderr[:120]
            return json.loads(p.stdout)
    doc=T["fixture"](["a","b","c","d"],T["D"]["CAPS"],"mtk")
    baseline=doc["profiles"]["rev"]
    draft=deepcopy(doc)
    draft["profiles"]["rev"]+=1
    draft["profiles"]["devices"][0]["name"]="new"
    params=dict(snapshot=doc,options=J["opt"])
    update=dict(snapshot=draft,baseRev=baseline,options=dict(J["opt"],dns=256,cron=17))
    sp.check_call(["mount","-t","tmpfs","-o","size=512k,nodev,nosuid,noexec","tmpfs",mount])
    try:
        ledger.mkdir(mode=0o700,parents=True)
        prior=journal("archive-install",source=dict(source="demo",profiles=doc["profiles"]))
        assert prior["appliedRev"] is None
        owner=journal("seed",**params)
        proof=dict(dict.fromkeys(J["keys"],True),key=owner["key"])
        before=journal("init",verified=proof,**params)
        # Leave less space than the new snapshot, then less than one block.
        for spare in (4096,0):
            stat=os.statvfs(mount)
            free=stat.f_bavail*stat.f_frsize
            assert 0<free<=512*1024
            (mount/"fill").write_bytes(b"0"*(free-spare))
            journal("save","NoSpaceLeft",**update)
            assert journal("state")==before and journal("load",side="applied")["snapshot"]==doc
            (mount/"fill").unlink()
        sp.check_call(["mount","-o","remount,bind,ro",mount])
        journal("save","ReadOnlyFileSystem",**update)
        assert journal("state")==before
        sp.check_call(["mount","-o","remount,bind,rw",mount])
        after=journal("save",**update)
        assert after["saved"]["rev"]==baseline+1 and after["applied"]==before["applied"]
        assert journal("load",side="saved")["snapshot"]==draft
        views=journal("archive-load")
        assert views["profiles"]==draft["profiles"] and views["appliedProfiles"]==doc["profiles"]
        # Saving a second profile edit must carry forward the unsent
        # resolver and schedule settings of the first draft.
        newer=deepcopy(draft["profiles"])
        newer["rev"]+=1
        newer["devices"][0]["name"]="second edit"
        assert journal("archive-save",profiles=newer,baseRev=baseline+1)["status"]=="saved"
        assert journal("load",side="saved")["options"]==update["options"]
        assert journal("load",side="applied")["options"]==params["options"]
        assert journal("archive-discard",baseRev=baseline+2)["status"]=="discarded"
        assert journal("load",side="saved")["options"]==params["options"]
        # Allow one block for the durable intent, none for the next view.
        sub=Path("restart/configs/fancyss/shunt-ledger")
        ledger=mount/sub
        ledger.mkdir(mode=0o700,parents=True)
        journal("archive-install",source=dict(source="new"))
        staged=dict(journal("archive-load")["profiles"],rev=2,default_acl_mode=0)
        free=os.statvfs(mount)
        (mount/"fill").write_bytes(b"0"*(free.f_bavail*free.f_frsize-4096))
        r=journal("archive-save",profiles=staged,baseRev=1)
        assert not r["ok"] and r["code"]=="NoSpaceLeft" and (ledger/"archive.next").is_file(),r
        (mount/"fill").unlink()
        assert journal("archive-load")["profiles"]==staged and not (ledger/"archive.next").exists()
        assert journal("archive-boot",enabled=True)["status"]=="unapplied"
        return dict(path=name,filesystem="tmpfs",enospc=3,readOnly=1,retry=True,intentRecovered=True,secondEdit=True,
                    saved=after["saved"]["rev"],applied=after["applied"]["rev"])
    finally:
        sp.check_call(["umount",mount])


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("tool",type=Path)
    args=parser.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B25_DISK")!="isolated":
        os.execvpe("unshare",["unshare","-Urnmpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B25_DISK="isolated"))
    os.umask(0o077)
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        root=Path(tmp)
        shutil.copy(args.tool.resolve(strict=True),root/"node-tool")
        print(json.dumps([check(root,name) for name in ("jffs","data")]))
