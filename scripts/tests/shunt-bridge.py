#!/usr/bin/env python3
"""B27. Use the packaged socket, six real methods, B26 and a private B24 controller."""
from pathlib import Path
import json
import os
import re
import runpy
import shutil
import subprocess as sp
import sys
import time

HERE=Path(__file__).resolve().parent
M=runpy.run_path(str(HERE/"shunt-archive.py"))
A,T,H,C,D,B,SS,src,put,msg,fixture,inject=[M[k] for k in ("A","T","H","C","D","B","SS","src","put","msg","fixture","inject")]
engine="china"
BIN=SS.parents[1]/"binaries/websocketd/websocketd-v0.1.4-linux-x86_64"
KIT=HERE/"fixtures/shunt-v2-b27"


def inputs(folder,bins=None,where=None):
    M["inputs"](folder,bins)
    root=str(where or folder)
    assert re.fullmatch(r"/tmp/fss-trial[.][a-f0-9]{16}",root)
    local=bins is not None
    if local:
        (folder/"bridge-private").mkdir(mode=0o700)
    for name in ("ss_admin","ss_admin_policy","ss_admin_views","ss_admin_fields","ss_admin_profile",
                 "ss_shunt_bridge","ss_shunt_bridge_host","ss_jq","websocket"):
        f=src/(name+".sh") if name!="websocket" else SS/name
        s=f.read_text().replace("/koolshare/scripts/",root+"/").replace("/koolshare/bin/node-tool",root+"/node-tool")
        s=s.replace("/var/run/fancyss-profile",root+"/bridge-private").replace("/koolshare/configs/fancyss",root+"/configs/fancyss")
        if name=="ss_admin":
            s=s.replace(root+"/base.sh",root+"/rpc-base.sh" if local else "/koolshare/scripts/base.sh")
        if local:
            s=s.replace('port=$(nvram get http_lanport)','port=80')
            s=s.replace('exec /bin/sh "$profile_worker"', 'exec /usr/bin/busybox sh "$profile_worker"')
            if name=="websocket":s=s.replace("#!/bin/sh","#!/usr/bin/busybox sh",1)
        if name=="ss_shunt_bridge_host":
            s+="""
# The private B26 generation owns the lab nodes, presets and limits.
# No production catalog or live passwords enter the externally visible data.
bridge_live_source() {
  jq -c '.snapshot | {nodes:(.nodes|map({id,type,identity})|sort_by(.id)),mainId,rulesetRev,
    dbus:{ss_basic_mode:.mainMode,ss_basic_proxy_ipv6:(if .proxyIpv6 then "1" else "0" end)}}' saved
}
bridge_telemetry() {
  local lab="${ROOT}" active pid ticks
  read -r active <"$lab/cold.active" && read -r pid ticks <"$lab/$active/worker" || return 1
  awk 'NR>1 && $3=="0x2" && $6~/^b15c/ {print $1,$4}' /proc/net/arp |
    jq -Rsc 'split("\\n") | map(select(length>0)|split(" ")|{ip:.[0],mac:.[1],name:.[0]})' >lan || return 1
  awk '$1=="VmRSS:"{print $2}' /proc/"$pid"/status | jq -ce '{enabled:1,ok:1,summary:{traffic_ready:0,memory_kb:.},stats:{}}' >stats
}
""".replace("$"+"{ROOT}",root)
            if local:
                s+='\nbridge_page_signature() { cat "' + root + '/page-rev" | "$profile_tool" shunt-digest --stdin; }\n'
                (folder/"page-rev").write_text("original")
        path=folder/(name+".sh")
        path.write_text(s)
        path.chmod(0o700)
    if local:
        # The mock software centre has no HTTP callback daemon. Retain
        # the exact bytes so the client can validate the numbered grant.
        path=folder/"ss_admin.sh"
        path.write_text(path.read_text().replace('curl -q -fsS --noproxy \'*\' --max-time 10 --data-binary @- "http://127.0.0.1:3030/_resp/$rpc_id" >/dev/null','cat >"'+root+'/approval.$rpc_id"'))
        (folder/"rpc-base.sh").write_text('http_response() { echo "$1" >"'+root+'/rpc.$1"; }\n')


def exercise(io,p,launch,events,doc,scope,mode):
    db=M["Archive"](io)
    db.write("shunt_profiles.json",doc["profiles"])
    assert db.run("install",source={"source":"new"})["status"]=="adopted"
    return A["exercise"](io,p,launch,events,doc,scope,mode,scenario=matrix,original_revs=(9,))


def matrix(io,p,doc,s,pending,changed,ledger,config,verify,invoke,observations):
    root=str(io.root)
    assert msg(p,"txn-register")=={"status":"registered"}
    db=M["Archive"](io)
    server=None
    client=None
    if isinstance(io.root,Path):
        server=sp.Popen([BIN,"--address=127.0.0.1","--port=39827",root+"/websocket.sh"],
                        stdout=sp.DEVNULL,stderr=sp.DEVNULL)
        time.sleep(.25)
        assert server.poll() is None
        client=sp.Popen(["node",KIT/"local.mjs",root],stdout=sp.PIPE)
    else:
        client=io.browser()
    try:
        sent=0
        deadline=time.monotonic()+280
        while client.poll() is None:
            if io.shell("test ! -s "+root+"/bridge-private/pending || echo dispatch")=="dispatch":
                sent+=1
                report=invoke("txn-bridge")
                assert report["status"]=="dispatched",report
            assert time.monotonic()<deadline
            time.sleep(.15)
        out=client.communicate(timeout=5)[0]
        assert client.returncode==0
        results=json.loads(out)
        assert sent==1 and results["applied"]==10,results
        assert db.run("load")["appliedRev"]==10
        verify(dict(active=io.shell("cat "+root+"/cold.active"),rev=10))
        assert msg(p,"stop")["status"]=="stopped"
        p.communicate(timeout=20)
        assert p.returncode==0
        io.clean()
        return dict(cases=results,observations=observations,dispatches=sent)
    finally:
        for proc in (client,server):
            if proc is not None and proc.poll() is None:
                proc.terminate()
                try:proc.wait(timeout=1)
                except sp.TimeoutExpired:proc.kill();proc.wait(timeout=3)


if __name__=="__main__":A["main"](globals())
