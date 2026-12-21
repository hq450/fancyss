#!/usr/bin/env python3
"""B25. Faults exist only in staged B24 workers and disposable storage."""
from pathlib import Path
from copy import deepcopy
import fcntl
import json
import os
import re
import runpy
import shutil
import subprocess as sp
import sys
from contextlib import contextmanager

A=runpy.run_path(str(Path(__file__).with_name("shunt-crash.py")))
T,H,C,D,B,SS,src,put,msg,fixture=[A[k] for k in ("T","H","C","D","B","SS","src","put","msg","fixture")]
engine="china"


def replace(data,old,new):
    assert data.count(old)==1,old
    return data.replace(old,new)


def inject(name,data):
    if name=="ss_shunt_helpers.sh":
        # The candidate's real AnyTLS command receives a nonexistent file.
        data=replace(data,b'set -- -c "$cfg"',b'''set -- -c "$cfg"
            if [ -f "$root/test-helper" ]; then
                echo helper >>"$root/observed"
                set -- -c "$root/nonexistent-config"
            fi''')
    return data


def inputs(folder,bins=None):
    A["inputs"](folder,bins)
    # Use the same dispatcher and signature as start / start_nat.
    entry=(SS/"ssconfig.sh").read_text()
    i=entry.index("handle_wan_event() {")
    with (folder/"tier_entry.sh").open("a") as stream:
        stream.write((src/"ss_wan.sh").read_text()+"\n")
        stream.write(entry[i:entry.index("\n}",i)+2]+"\n")
    path=folder/"ss_shunt_transaction.sh"
    path.write_text(replace((src/path.name).read_text(),"txn_boundary() { :; }",r'''txn_boundary() {
        if [ "$1" = verified ] && [ -f test-full ]; then
            # Never allocate unless the ledger itself is a private tmpfs.
            awk -v d="$txn_dir" '$2==d && $3=="tmpfs" {yes=1}END{exit !yes}' /proc/mounts || return 1
            dd if=/dev/zero of="$txn_dir/fill" bs=4096 count=130 2>full.log && return 1
            grep -qi 'no space' full.log || return 1
            echo full >>observed
        fi
        return 0
    }'''))
    path=folder/"ss_shunt_tiers.sh"
    data=replace(path.read_text(),'		"$bin" -n <"$stage/tables/$file.$1" || exit 1',r'''        if [ "$version:$1" = 6:new ] && [ -f "$root/test-v6" ]; then
            grep -q '^4 ' "$stage/done" || exit 69
            echo v4-before-v6 >>"$root/observed"
            printf 'invalid-test-table\n' | "$bin" -n 2>"$root/table.log" || exit 1
            exit 69
        fi
        if [ "$1" = old ] && [ -f "$root/test-inverse" ]; then
            echo inverse >>"$root/observed"
            printf 'invalid-test-table\n' | "$bin" -n 2>"$root/inverse.log" || exit 1
            exit 69
        fi
        "$bin" -n <"$stage/tables/$file.$1" || exit 1''')
    data=replace(data,'mv "$stage/dns.next" dns.conf && tier_sets dyn &&',r'''mv "$stage/dns.next" dns.conf && tier_sets dyn &&
            { [ ! -f "$tier_work/../../test-dns" ] || {
                echo dns >>"$tier_work/../../observed"; echo bad-key-b25 >>dns.conf; }; } &&''')
    path.write_text(data)
    path=folder/"ss_shunt_managed.sh"
    path.write_text(replace(path.read_text(),'hot_probe_added "$HOT_WORK/pre" || return 1',r'''hot_probe_added "$HOT_WORK/pre" || return 1
    if [ -f "$root/test-api" ]; then
        [ -s "$HOT_WORK/missing" ] && hot_list_outbounds "$root/actual.tags" && grep -qx proxy3 "$root/actual.tags" || return 1
        echo api-added >>"$root/observed"
        return 1
    fi'''))
    # This helper is an unrelated real listener. Its PID is never passed to
    # the controller or selected by port for termination.
    (folder/"occupy.sh").write_text(r'''#!/bin/sh
set -eu
umask 077
case "$1" in
start)
  read -r active <cold.active
  cp "$active/dual-core" holder
  echo '{"inbounds":[{"listen":"127.0.0.1","port":3342,"protocol":"socks","settings":{"udp":false}}],"outbounds":[{"protocol":"blackhole"}]}' >hold.json
  (trap '' HUP;exec ./holder run -c hold.json) </dev/null >hold.log 2>&1 &
  echo "$!" >holder.pid
  for n in 1 2 3 4 5;do
    sh ./occupy.sh check && exit 0
    sleep 1
  done
  exit 1 ;;
check|stop)
  read -r pid <holder.pid
  case "$pid" in ''|*[!0-9]*) exit 1 ;; esac
  [ "$pid" -gt 1 ] && [ "/proc/$pid/exe" -ef ./holder ] || exit 1
  if [ "$1" = stop ]; then kill -TERM "$pid"; exit; fi
  awk '$2=="0100007F:0D0E" && $4=="0A"{ok=1}END{exit !ok}' /proc/net/tcp ;;
*) exit 1 ;;
esac
''')


@contextmanager
def volume(io):
    root=str(io.root)
    assert re.fullmatch("/tmp/fss-trial[.][0-9a-f]{16}",root)
    path=root+"/shunt-ledger"
    def sh(c):return io.shell("set -e; cd "+root+"; "+c)
    sh("mkdir disk-copy; cp shunt-ledger/*.json disk-copy/; mount -t tmpfs -o size=512k,mode=0700,nodev,nosuid,noexec tmpfs "+path)
    try:
        sh("awk -v d="+path+" '$2==d && $3==\"tmpfs\" {ok=1}END{exit !ok}' /proc/mounts; cp disk-copy/*.json shunt-ledger/;chmod 600 shunt-ledger/*.json")
        yield path
    finally:
        sh("umount "+path+"; rm disk-copy/*.json; rmdir disk-copy")


def exercise(io,initial,launch,events,doc,scope,mode):
    return A["exercise"](io,initial,launch,events,doc,scope,mode,scenario=matrix)


def matrix(io,p,doc,s,pending,changed,ledger,config,verify,invoke,observations):
    root=str(io.root)
    assert re.fullmatch(r"/tmp/fss-trial[.][0-9a-f]{16}",root)
    iface=s["scope"]["interface"]
    assert re.fullmatch("b15c[0-9a-f]{8}",iface)
    wan="b15w"+iface[4:]
    islocal=isinstance(io.root,Path)
    cases=[]
    old=doc["profiles"]["rev"]
    dual=doc["capabilities"]["policyRoutingV6"]
    head=ledger("state")
    def sh(c):return io.shell("set -e; cd "+root+"; "+c)
    def record(name,**kw):
        h=ledger("state")
        assert h==head,name
        assert ledger("pending")["pending"] is None,name
        io.isolated()
        print("passed",name,file=sys.stderr,flush=True)
        cases.append(dict(name=name,saved=h["saved"]["rev"],applied=h["applied"]["rev"],**kw))
    def active():
        slot=sh("cat cold.active")
        assert slot in ("cold-a","cold-b")
        return slot
    def identity():
        info=io.info(active())
        return info["owners"],info["ports"],io.rules()
    def snapshot():
        return dict(rev=head["applied"]["rev"],active=active())
    def check():
        return verify(snapshot())
    def store(data,options=changed):
        io.store(s,data)
        put(io,"tier.options",options)
        put(io,"tier.probes",T["witnesses"](doc,data))
    def save(data,options=changed):
        nonlocal head
        store(data,options)
        response=invoke("txn-save")
        assert response==dict(status="saved",savedRev=data["profiles"]["rev"],appliedRev=old),response
        head=ledger("state")
    def markers(*keys):
        sh(": >observed; touch "+" ".join("test-"+k for k in keys))
    def unmark(*keys):
        sh("rm "+" ".join("test-"+k for k in keys))
    def evidence():
        return sh("cat observed").splitlines()
    def failure(name,keys,expected,untouched=False):
        before=identity()
        config(name)
        if keys:markers(*keys)
        report=invoke("txn-apply")
        if keys:unmark(*keys)
        assert report["status"]=="failed_rolled_back" and report==msg(p,"txn-status"),(name,report)
        if keys:assert evidence()==expected,(name,evidence())
        after=identity()
        assert before[1:]==after[1:],name
        if untouched:assert before==after,name
        record(name,status=report["status"],steps=report["affectedServices"],observed=expected,
               sameProcesses=before[0]==after[0],sameTables=True)

    initial=identity()
    store(pending)
    config("storage")
    with volume(io) as disk:
        if islocal:
            sh("mount -o remount,bind,ro "+disk)
            assert invoke("txn-save")==dict(status="failed",stage="save")
            assert ledger("state")==head
            sh("mount -o remount,bind,rw "+disk)
            record("readonly")
        sh("if dd if=/dev/zero of=shunt-ledger/fill bs=4096 count=130 2>full.log;then exit 1;fi;grep -qi 'no space' full.log")
        assert invoke("txn-save")==dict(status="failed",stage="save")
        assert initial==identity()
        record("save-enospc",sameProcesses=True)
    save(pending)
    assert initial==identity()
    path="shunt-ledger/generation-"+head["saved"]["key"]+".json"
    assert re.fullmatch("shunt-ledger/generation-[a-f0-9]{64}.json",path)
    sh("mv "+path+" good; echo broken >"+path+";chmod 600 "+path)
    try:
        assert invoke("txn-apply")==dict(status="failed",stage="candidate")
        assert identity()==initial
    finally:sh("mv good "+path)
    check()
    record("corrupt-candidate",sameProcesses=True)
    if islocal:
        # D.lab created this lock on a private /run tmpfs.
        with open("/run/lock/fancyss-online-update.lock") as lock:
            fcntl.flock(lock,fcntl.LOCK_EX)
            for verb in ("txn-apply","txn-nat-start"):
                assert msg(p,verb)==dict(status="busy")
            assert identity()==initial
        assert msg(p,"status")["status"]=="healthy"
        record("rule-update-lock",sameProcesses=True)
    with volume(io):
        config("head-full")
        markers("full")
        result=invoke("txn-apply")
        assert result["status"]=="failed" and evidence()==["full"],result
        assert ledger("state")==head and ledger("pending")["pending"]["phase"]=="verified"
        sh("rm shunt-ledger/fill")
        unmark("full")
        retry=invoke("txn-nat-start")
        assert retry["status"]=="failed_rolled_back",retry
        record("commit-enospc",status=retry["status"],pendingUntilSpace=True)
    assert head==ledger("state")
    failure("dns-error",["dns"],["dns"])
    failure("xray-after-add",["api"],["api-added"])
    before=identity()
    replay=invoke("txn-apply")
    assert replay==msg(p,"txn-status") and replay["requestId"]=="xray-after-add"
    assert identity()==before
    record("repeat-request",sameProcesses=True)
    if dual:
        failure("dual-partial",["v6"],["v4-before-v6"])
    keys=["inverse","v6" if dual else "dns"]
    config("rollback-error")
    markers(*keys)
    first=invoke("txn-apply")
    assert first["status"]=="failed_rollback_error" and first["affectedServices"] and first["recovery"],first
    assert msg(p,"txn-status")==first and ledger("state")==head
    assert msg(p,"txn-apply")==dict(status="recovery_required")
    observed=evidence()
    assert observed==(["v4-before-v6"]if dual else ["dns"])+["inverse"],observed
    unmark(*keys)
    # WAN returns with IPv4 only while the rollback itself is pending.
    # The immediately following nat-start must not repeat the rebuild.
    peer=D["WAN6"]+"1/64 dev "+wan
    sh("ip -6 addr del "+peer)
    try:
        recovered=invoke("txn-wan-start")
        assert recovered["status"]=="failed_rolled_back",recovered
        assert not io.info(active())["meta"]["v6"]
        restored=identity()
        replay=invoke("txn-nat-start")
        assert replay["status"]=="reused" and identity()==restored,replay
        record("paired-recovery",sameProcesses=True,sameTables=True,status=replay["status"])
    finally:sh("ip -6 addr add "+peer+" nodad")
    assert invoke("txn-wan-start")["status"]=="restored"
    assert identity()[1:]==initial[1:]
    record("inverse-failure",first=first["status"],retry=recovered["status"],observed=observed,
           affected=first["affectedServices"],recovery=first["recovery"])

    opt=dict(changed,operation="restart",cron=0,dns=128)
    add=deepcopy(doc)
    add["profiles"]["rev"]=old+2
    pc=add["profiles"]["devices"][1]
    pc.update(mode=7,enabled=True,rules=[B["rule"]("pcnet",1,ports="443")])
    save(add,opt)
    try:
        sh("sh ./occupy.sh start")
        failure("new-port-occupied",[],[],untouched=True)
        sh("sh ./occupy.sh check")
    finally:
        sh("sh ./occupy.sh stop")
    helper=deepcopy(doc)
    helper["profiles"]["rev"]=old+3
    helper["profiles"]["devices"][0]["rules"].insert(0,B["rule"]("helper",4,ports="443"))
    save(helper,opt)
    failure("sidecar-error",["helper"],["helper"],untouched=True)
    assert sh("test ! -f helpers.pending && jq -e '.active==[] and .retiring==[]' helpers.json")=="true"
    final=deepcopy(pending)
    final["profiles"]["rev"]=old+4
    save(final)

    def callback(verb,want,ready):
        before=identity()
        out=invoke("txn-"+verb)
        assert out["status"]==want,(verb,out)
        info=io.info(active())
        if want in ("reused","waiting"):
            assert identity()==before
        if want!="waiting":
            assert out["ipv6Ready"]==ready
            assert bool(info["meta"]["v6"])==(ready and dual)
            if not ready or not dual:
                assert H["client"]("alpha.test" if head["applied"]["rev"]==old else "beta.test",28,"udp",s["scope"]["first"]+111)==[]
        record(verb+"-"+str(len(cases)),status=want,ready=ready,sameProcesses=identity()[0]==before[0],
               sameTables=identity()[2]==before[2],dual=bool(info["meta"]["v6"]),filteredAAAA=want!="waiting" and not(ready and dual))

    # The saved draft is 11, callbacks must continue to select 7.
    for verb in ("wan-start","nat-start","nat-start"):
        callback(verb,"reused",True)
    # Only the private documentation-prefix link is touched. Keep the
    # original gateway as a secondary address for the controlled peer.
    link=" dev "+wan
    ip="198.51.100.1/24"
    new="198.51.100.4/24"
    ip6=D["WAN6"]+"1/64"
    assert "dev "+wan in sh("ip route get "+D["DEST"])
    assert "dev "+wan in sh("ip -6 route get "+D["PEER"])
    try:
        sh("ip -6 addr del "+ip6+link+"; ip addr del "+ip+link)
        for verb in ("wan-start","nat-start"):
            callback(verb,"waiting",False)
        sh("ip addr add "+new+link+"; ip addr add "+ip+link)
        assert "198.51.100.4" in sh("ip route get "+D["DEST"])
        callback("nat-start","restored",False)
        callback("wan-start","reused",False)
        sh("ip -6 addr add "+ip6+link+" nodad")
        callback("wan-start","restored",True)
        callback("nat-start","reused",True)
    finally:
        # Removing a primary can drop its secondaries, even on Linux.
        sh("ip addr del "+new+link+" 2>/dev/null || :; ip -4 addr show dev "+wan+" | grep -q '198[.]51[.]100[.]1/24' || ip addr add "+ip+link+
           "; ip -6 addr show dev "+wan+" | grep -q '"+ip6+"' || ip -6 addr add "+ip6+link+" nodad")
    callback("wan-start","restored",True)
    callback("nat-start","reused",True)
    config("after-redial")
    answer=invoke("txn-apply")
    assert answer["status"]=="applied" and answer["appliedRev"]==old+4,answer
    head=ledger("state")
    assert head["saved"]==head["applied"]
    record("after-redial",status=answer["status"])
    for verb in ("nat-start","wan-start"):
        callback(verb,"reused",True)

    # Retry the same new listener after releasing the unrelated owner.
    free=deepcopy(final)
    free["profiles"]["rev"]+=1
    free["profiles"]["devices"][1]=deepcopy(pc)
    config("new-port-free")
    io.store(s,free)
    put(io,"tier.options",dict(changed,operation="restart"))
    put(io,"tier.probes",T["witnesses"](final,free))
    assert invoke("txn-save")==dict(status="saved",appliedRev=old+4,savedRev=old+5)
    out=invoke("txn-apply")
    assert out["status"]=="applied" and out["appliedRev"]==old+5,out
    head=ledger("state")
    info=io.info(active())
    assert any(line.split()[:2]==["3342","tcp"] for line in info["ports"]),info["ports"]
    assert any(row["port"]==3342 and row["deviceId"]=="pc" for row in info["meta"]["v4"]["rows"])
    record("new-port-free",status=out["status"],listener=3342)
    callback("nat-start","reused",True)
    assert msg(p,"stop")["status"]=="stopped"
    for verb in ("txn-wan-start","txn-nat-start"):
        assert msg(p,verb)==dict(status="disabled")
        assert msg(p,"status")["status"]=="stopped"
    record("disabled")
    p.communicate(timeout=30)
    assert p.returncode==0
    io.clean()
    return dict(cases=cases,observations=observations)


if __name__=="__main__":A["main"](globals())
