#!/usr/bin/env python3
"""B29. Real private controller and socket, no installed settings or public uplinks."""
from copy import deepcopy
from pathlib import Path
import runpy
import subprocess as sp
import sys
import json
import shutil
import re

HERE=Path(__file__).resolve().parent
M=runpy.run_path(str(HERE/"shunt-archive.py"))
A,T,H,C,D,B,SS,src,put,msg,inject=[M[k] for k in ("A","T","H","C","D","B","SS","src","put","msg","inject")]
KIT=HERE/"fixtures/shunt-v2-b29"
engine="china"

def inputs(folder,bins=None):
    M["inputs"](folder,bins)
    shutil.copy(src/"ss_shunt_catalog.sh",folder)
    # Mock only the current catalog. Exercise the actual queue, drain
    # and failover code without using system DBus or production paths.
    lab=folder/"ss_shunt_txn_lab.sh"
    code=lab.read_text()
    assert 'fss_catalog_apply "$root/catalog.request"' in code
    lab.write_text(code.replace('fss_catalog_apply "$root/catalog.request"','lab_event')+r"""
lab_event() {
    fss_catalog_input() { jq -ce 'del(.switchMain)' "$root/catalog.request"; }
    local KSROOT="$root" profile_root="$root/catalog-queue" rc=0 a b c d
    rm -f "$txn_work/catalog.reply"
    if jq -e '.switchMain' catalog.request >/dev/null; then
        read -r a b c d <<EOF
$(jq -r '.switchMain|[.fromId,.fromIdentity,.toId,.toIdentity]|@tsv' catalog.request)
EOF
        fss_catalog_switch "$a" "$b" "$c" "$d" || rc=1
    else
        fss_catalog_notify nodes && fss_catalog_notify rules || return 1
        fss_catalog_drain || rc=1
        if [ "$rc" = 0 ]; then
            [ ! -e "$profile_root/catalog.processing" ] && [ ! -e "$profile_root/catalog.event" ] || return 1
            fss_catalog_drain || return 1
        else
            [ -e "$profile_root/catalog.processing" ] || return 1
        fi
    fi
    jq -ce --argjson rc "$rc" 'select(.ok==($rc==0))' "$txn_work/catalog.reply"
}
""")
    shutil.copy(KIT/"nodes.sh",folder)
    if bins:shutil.copy(bins/"private-skipd",folder)

def fixture(auth,caps,arch,enabled=True):
    doc=A["fixture"](auth,caps,arch,enabled)
    tv,pc=doc["profiles"]["devices"]
    doc["customPresets"]=[dict(id="hand",domains=["full:alpha.test"],ips=[])]
    doc["nodes"].append(dict(id="5",identity="test-5",type=10,chain_relay_id="2",chain_relay_identity="test-2",
        chain_landing_id="1",chain_landing_identity="test-1"))
    pair=[D["DEST"]+"/32",D["PEER"]+"/128"]
    tv["rules"]=[B["rule"]("follow","main",addresses=pair,ports="22"),
                 B["rule"]("fixed",2,addresses=pair,ports="443"),
                 B["rule"]("site",2,preset="hand"),
                 dict(B["rule"]("paused",2,preset="ai"),enabled=False)]
    tv.update(default_target=B["target"](2),outbound_order=["main","node:2@test-2"])
    pc["rules"]=[B["rule"]("sleep",2,ports="22"),B["rule"]("chain",5,ports="443")]
    doc["profiles"]["remaining_xray"]["default_target"]=B["target"](2)
    return doc

def exercise(io,p,launch,events,doc,scope,mode):
    root=str(io.root)
    assert re.fullmatch("/tmp/fss-trial[.][0-9a-f]{16}",root)
    db=M["Archive"](io)
    def sh(c):return io.shell("set -e;umask 077;cd "+root+"; "+c)
    opt=dict(operation="apply",hot=True,cron=0,dns=128)
    def write(name,data):put(io,name,data)
    def j(op,**data):
        write("archive.input",dict(op=op,**data))
        return db.command("<archive.input")
    def state():return j("state")
    def slot():return sh("cat cold.active")
    def ages():return io.info(slot())["owners"]
    def summary(side):
        line=sh("echo '{\"op\":\"load\",\"side\":\""+side+"\"}' | ./node-tool shunt-journal --output-dir "+db.dir+
             """/shunt-ledger --stdin | jq -ce '.snapshot|{mainId,rulesetRev,relay:([.nodes[]|select(.id=="5")][0].chain_relay_id),
              active:.profiles.devices[0].rules[1].target.node_id,follow:.profiles.devices[0].rules[0].target.kind,
              inactive:.profiles.devices[1].rules[0].target.node_id,paused:.profiles.devices[0].rules[3].target.node_id,
              order:.profiles.devices[0].outbound_order,default:.profiles.remaining_xray.default_target.node_id,
              identity:.profiles.devices[0].rules[1].target.identity,rev:.profiles.rev}'""")
        return json.loads(line)
    first=scope["scope"]["first"]
    serial=first
    observations=[]
    cases=[]
    def verify(primary,number):
        nonlocal serial
        loc=slot()
        meta=io.info(loc)["meta"]
        rows=[]
        for key,addr,kind in (("v4",D["TV"],1),("v6",D["V6"][0],28)):
            if not meta[key]:continue
            st=meta[key]["sets"]["shunt_od_dyn"+("6"if kind==28 else "")]
            H["edit_set"](io,st,"empty")
            answers=H["client"]("alpha.test",kind,"tcp",first+115)
            members=sorted(v.split()[2]for v in sh("ipset save "+st).splitlines()if v.startswith("add "))
            assert answers==members==sorted(H["TARGETS"][kind])
            sources=[ln.split()[-1]for ln in events.read_text().splitlines()if ln.startswith("alpha.test "+str(kind)+" ")]
            assert sources and sources[-1]==("socks4-backup" if primary==3 else "socks4"),sources[-1:]
            for port in (22,443):
                sport=serial
                serial+=1
                assert sport<first+110
                before=C["filter_stats"](meta,io.count(),addr)
                exit=C["tcp"](addr,sport,22) if port==22 else D["client"](addr,sport,"tcp")
                after=C["filter_stats"](meta,io.count(),addr)
                delta={k:[x-y for x,y in zip(v,before[k])]for k,v in after.items()}
                assert delta["tv"]==[1,0,0,1,0,0] and not any(any(v)for k,v in delta.items()if k!="tv"),delta
                tag="proxy"+str(primary if port==22 else number)
                assert exit=="proxy"+str(primary if port==22 else 2),(port,exit)
                hits=[r for r in io.log(loc).splitlines()if ":"+str(sport)+" accepted "in r]
                assert len(hits)==1 and tag+"]"in hits[0],(tag,port)
                rows.append(dict(port=port,family=key,exit=exit,tag=tag,dnsMembers=len(members),resolver=sources[-1],device="tv"))
        observations.append(rows)
        io.isolated()
    def run(verb,primary=1,number=2,head=None):
        r=msg(p,verb)
        while r["status"]=="probe":
            if head:assert state()==head,"head moved before confirmation"
            verify(primary,number)
            r=msg(p,"verified")
        return r

    def case(label,input_doc,want,primary=1,number=2):
        h=state()
        old=ages()
        before=db.tree()
        write("catalog.request",dict(input_doc,op="catalog-check"))
        result=run("txn-catalog",primary,number,h)
        assert result["status"]==want,(label,result)
        next_head=state()
        if want!="applied":
            assert h==next_head
            if want!="rolled_back":
                assert old==ages()
                assert before==db.tree(),label
                verify(primary,number)
        assert j("catalog-status")=={"pending":False}
        live=summary("applied")
        saved=summary("saved")
        for side in (live,saved):
            assert side["mainId"]==str(primary) and side["follow"]=="main"
            assert side["inactive"]==side["paused"]==side["default"]==str(number),side
            assert side["relay"]==(None if label=="chain-asleep" else str(number))
            assert side["order"][1]=="node:"+str(number)+"@test-2"
        assert live["active"]==str(number) and saved["active"]=="3"
        assert saved["rev"]>live["rev"]
        cases.append(dict(name=label,status=want,live=live,draft=saved,report=result.get("report",{}),preserved=h==next_head))
        print("passed",label,file=sys.stderr,flush=True)
    try:
        store=json.loads(sh("sh ./nodes.sh"))
        def source(filename):
            n=json.loads(sh("cat "+filename))
            return dict(n,id="6",_id="6",identity=n["_identity"],type=int(n["type"]))
        old,new=source("a.before"),source("a.after")
        assert old["identity"]!=new["identity"]
        doc["nodes"].append(old)
        rule=B["rule"]("sub",6,ports="8443")
        rule["target"]["identity"]=old["identity"]
        doc["profiles"]["devices"][1]["rules"].append(rule)
        db.write("shunt_profiles.json",doc["profiles"])
        assert db.run("install",source={"source":"new"})["status"]=="adopted"
        io.store(scope,doc)
        write("tx.request",dict(requestId="catalog"))
        write("tier.options",opt)
        assert msg(p,"start")["status"]=="started"
        assert msg(p,"tier-init")["status"]=="initialized"
        assert run("txn-init")["status"]=="initialized"
        draft=deepcopy(doc)
        draft["profiles"]["rev"]+=1
        draft["profiles"]["devices"][0]["rules"][1]["target"]=B["target"](3)
        draft["profiles"]["devices"][0]["name"]="saved only"
        io.store(scope,draft)
        assert msg(p,"txn-save")==dict(status="saved",savedRev=8,appliedRev=7)
        catalog=dict(nodes=doc["nodes"],presets=doc["presets"],customPresets=doc["customPresets"],rulesetRev=doc["rulesetRev"])
        usage=j("catalog-usage",query=dict(kind="node",id="2",identity="test-2"))
        assert usage["inUse"] and any(x["field"]=="chain_relay_id" for x in usage["report"]["hits"])
        assert {x["side"]for x in usage["report"]["hits"]}=={"applied","saved"}
        assert j("catalog-usage",query=dict(kind="preset",id="hand"))["inUse"]
        assert not j("catalog-usage",query=dict(kind="node",id="999"))["inUse"]
        # A revision-only update or a different catalog must invalidate a
        # previously prepared ticket. No write is permitted on conflict.
        preview=j("catalog-check",catalog=dict(catalog,rulesetRev="future"))
        assert preview["status"]=="changed"
        def denied(payload):
            write("archive.input",payload)
            assert sh("if ./node-tool shunt-journal --output-dir "+db.dir+
                "/shunt-ledger --stdin <archive.input >/dev/null 2>&1;then echo fail;else echo denied;fi")=="denied"
        denied(dict(op="catalog-stage",ticket=preview["ticket"],catalog=dict(catalog,rulesetRev="stale")))
        denied(dict(op="catalog-check",catalog=catalog,switchMain=dict(fromId="1",fromIdentity="test-1",toId="3",toIdentity="old")))
        assert not j("catalog-status")["pending"]
        case("same",dict(catalog=catalog),"noop")
        noisy=deepcopy(catalog)
        noisy["nodes"][0]["ping"]=17
        case("metrics",dict(catalog=noisy),"noop")
        gone=deepcopy(catalog)
        gone["nodes"].pop(1)
        case("deleted",dict(catalog=gone),"blocked")
        draft_missing=deepcopy(catalog)
        draft_missing["nodes"].pop(2)
        case("draft-only-deleted",dict(catalog=draft_missing),"blocked")
        assert all(x["side"]=="saved" for x in cases[-1]["report"]["hits"])
        other=deepcopy(catalog)
        other["nodes"][1]["identity"]="replacement"
        case("reused",dict(catalog=other),"blocked")
        many=deepcopy(other)
        many["nodes"].extend([dict(catalog["nodes"][1],id=str(i)) for i in (12,13)])
        case("ambiguous",dict(catalog=many),"blocked")
        case("preset-deleted",dict(catalog=dict(catalog,customPresets=[])),"blocked")
        sleeping=deepcopy(catalog)
        sleeping["nodes"].pop(4)
        case("chain-asleep",dict(catalog=sleeping),"applied")
        assert not j("catalog-usage",query=dict(kind="node",id="5",identity="new"))["inUse"]
        assert j("catalog-usage",query=dict(kind="node",id="5",identity="test-5"))["inUse"]
        case("chain-back",dict(catalog=catalog),"applied")
        edited=deepcopy(catalog)
        edited["nodes"][-1]=new
        case("sni-only",dict(catalog=edited),"applied")
        q=j("catalog-usage",query=dict(kind="node",id="6",identity=new["identity"]))
        assert len(q["report"]["hits"])==2 and all(not x["active"] for x in q["report"]["hits"])
        assert not j("catalog-usage",query=dict(kind="node",id="6",identity=old["identity"]))["inUse"]
        moved=deepcopy(other)
        moved["nodes"][-1]=new
        moved["nodes"].append(dict(catalog["nodes"][1],id="12"))
        case("renumber-reuse",dict(catalog=moved),"applied",1,12)
        moved["nodes"][4]["chain_relay_id"]="12"
        case("repeat-after-move",dict(catalog=moved),"noop",1,12)
        rev=sh(". ./ss_shunt_archive.sh; mkdir -p lib/meta lib/dat; echo '[]' >lib/meta/presets.json; "+
               "echo one >lib/dat/geosite.dat; fss_ruleset_revision lib/meta/presets.json; "+
               "echo two >lib/dat/geosite.dat; fss_ruleset_revision lib/meta/presets.json").split()
        assert len(rev)==2 and rev[0]!=rev[1]
        case("rules-update",dict(catalog=dict(moved,rulesetRev=rev[1])),"applied",1,12)
        moved["rulesetRev"]=rev[1]
        switch=dict(fromId="1",fromIdentity="test-1",toId="3",toIdentity="test-3")
        dead=deepcopy(moved)
        dead["nodes"][2]["port"]="38739"
        case("bad-backup",dict(catalog=dead,switchMain=switch),"rolled_back",1,12)
        case("failover",dict(catalog=moved,switchMain=switch),"applied",3,12)
        back=dict(fromId="3",fromIdentity="test-3",toId="1",toIdentity="test-1")
        case("recover",dict(catalog=moved,switchMain=back),"applied",1,12)
        assert msg(p,"stop")["status"]=="stopped"
        p.communicate(timeout=30)
        assert p.returncode==0
        io.clean()
        return dict(cases=cases,observations=observations,usage=usage["report"],writes=store)
    finally:
        if p.poll() is None:p.communicate(timeout=30)

if __name__=="__main__":A["main"](globals())
