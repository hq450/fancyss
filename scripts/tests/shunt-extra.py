#!/usr/bin/env python3
"""Use a real Xray, resolver and dual-stack ipsets. Same CLI as shunt-live-static.py."""
from pathlib import Path
import json
import base64
import os
import runpy
import shutil
S = runpy.run_path(str(Path(__file__).with_name("shunt-live-static.py")))
H, C, D, run = (S[k] for k in ("H","C","D","run"))

def exercise(tmp, dual):
    S["prepare"](tmp,dual)
    (tmp/"bin/ipset").unlink()
    if os.environ.get("FSS_EXTRA_SMART"):
        (tmp/"db/ss_basic_dns_plan").write_text("2")
        for group, proto, port in [("chn","udp",39556),("gfw","tcp",39555)]:
            source = dict(version=1,items=[dict(proto=proto,addr=D["DEST"],port=port,kind="custom")])
            (tmp/"db"/("ss_basic_smrt_"+group+"_dns")).write_text("j1:"+base64.b64encode(json.dumps(source).encode()).decode())
        # Keep the simulated WAN and generated lookup cache private.
        f = tmp/"scripts/ss_base_dns.sh"
        f.write_text(f.read_text().replace("/tmp/fss_smartdns_items_",str(tmp)+"/items_").replace("|| fss_wan_refresh","|| :"))
    call=H["bridge_caller"](tmp)
    H["automatic_start"](tmp, call)
    def save(name, cidr):
        view=call("loadProfiles")
        row=dict(id="custom_work",label="Office",domains=["domain:"+name],ips=[cidr,S["V6"]])
        run(tmp/"bin/node-tool","shunt-request","--file",write_request(tmp,view["savedRev"],row))
        res=call("savePreset",baseRev=view["savedRev"],preset=row)
        assert res["ok"],res
        entry=call("readPreset",baseRev=res["savedRev"],preset={"id":"custom_work"})
        assert entry["ok"] and entry["preset"]["domains"]==row["domains"] and cidr in entry["preset"]["ips"]
        return res
    def apply():
        view=call("loadProfiles")
        p=view["profiles"]
        p["default_gate"].update(ingress_mode="on_demand",ports="all")
        rule=C["B"]["rule"]("work",3,preset="custom_work")
        p["remaining_xray"].update(default_target=dict(kind="direct"),rules=[rule])
        args=dict(baseRev=view["savedRev"],profiles=p)
        plan=call("planChanges",**args)
        assert plan["ok"],plan.get("errors")
        return call("applyChanges",**args,planId=plan["planId"],candidateDigest=plan["candidateDigest"])
    assert save("office.test",S["V4"])["status"]=="saved"
    vault=tmp/"configs/fancyss/shunt-ledger/extra"
    before={p.name:p.stat().st_mtime_ns for p in vault.iterdir()}
    assert len(before)==2 and save("office.test",S["V4"])["status"]=="noop"
    assert before=={p.name:p.stat().st_mtime_ns for p in vault.iterdir()}
    assert apply()["ok"]
    live=tmp/"host"/(tmp/"host/active").read_text().strip()
    pid=(live/"core.worker").read_text()
    text=(live/"xray.json").read_text()
    assert "ext:geosite_extra_" in text and "ext:geoip_extra_" in text and "office.test" not in text
    assert C["tcp"](C["TV"],40931,22)=="proxy3"
    assert S["DNS"]["client"]("office.test",1,"udp",40941)==sorted(S["DNS"]["TARGETS"][1])
    assert call("deletePreset",baseRev=call("loadProfiles")["savedRev"],preset={"id":"custom_work"})["status"]=="conflict"
    save("other.test","198.51.100.128/29")
    (tmp/"reject-once").touch()
    os.environ["FSS_VERIFY_FULL_PROBE"] = "1"
    try:
        assert apply()["status"]=="failed_rolled_back"
    finally:
        os.environ.pop("FSS_VERIFY_FULL_PROBE", None)
    assert C["tcp"](C["TV"],40932,22)=="proxy3"
    assert apply()["ok"]
    assert C["tcp"](C["TV"],40933,22)=="direct"
    assert S["DNS"]["client"]("other.test",1,"udp",40942)==sorted(S["DNS"]["TARGETS"][1])
    assert pid==(live/"core.worker").read_text()
    save("office.test",S["V4"])
    assert apply()["ok"] and C["tcp"](C["TV"],40934,22)=="proxy3"
    run("busybox","sh",tmp/"ss/ssconfig.sh","stop")
    shutil.rmtree(tmp/"host")
    run("busybox","sh",tmp/"ss/ssconfig.sh","start")
    assert C["tcp"](C["TV"],40935,22)=="proxy3"
    run("busybox","sh",tmp/"ss/ssconfig.sh","stop")
    print("custom DAT and DNS verified",dual)

def write_request(tmp,rev,item):
    path=tmp/"request"
    path.write_text(json.dumps(dict(baseRev=rev,preset=item,method="savePreset",requestId="test")))
    return path

if __name__=="__main__":
    S["main"](exercise)
