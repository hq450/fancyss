#!/usr/bin/env python3
"""One-way upgrade, DAT backup, automatic startup and ordinary mode switches."""
import base64
import json
from pathlib import Path
import runpy
import subprocess as sp

S = runpy.run_path(str(Path(__file__).with_name("shunt-live-static.py")))
H, C, run = (S[k] for k in ("H", "C", "run"))

def b64(text):
    return base64.b64encode(text.encode()).decode()

raw = [
    dict(id="shared", source="builtin", preset="custom_preset_1", enabled="1",
         target_node_id="3", target_node_identity="test-3", remark="Work"),
    dict(id="old_inline", source="custom", enabled="0", target_node_id="direct",
         custom_b64=b64("DOMAIN,old.example\nip-cidr: 192.0.2.8\n"), remark="Old"),
]
legacy = dict(ss_acl_ip_1="192.0.2.88",ss_acl_mode_1="0",ss_acl_name_1="NAS",
              ss_acl_match_1="ip",ss_acl_port_1="all",ss_acl_udp_1="0",ss_acl_quic_1="0",
              ss_basic_shunt_rules=b64(json.dumps(raw)),
              ss_basic_shunt_custom_presets=b64(json.dumps([dict(id="custom_preset_1", label="Work",
                domain_b64=b64("work.test"),ip_b64=b64("198.51.100.96/29"))])))

def exercise(tmp, dual):
    S["prepare"](tmp,dual)
    assert not list(tmp.glob("fss-upgrade.*"))
    (tmp/"bin/ipset").unlink()
    ledger=tmp/"configs/fancyss/shunt-ledger"
    node=tmp/"bin/node-tool"
    def store(op):
        return json.loads(sp.check_output([node,"shunt-journal","--output-dir",ledger,"--stdin"],
                                          input=json.dumps({"op":"archive-"+op}).encode()))
    def command(text):
        return run("busybox","sh","-c",f"cd {tmp};. ./scripts/ss_shunt_archive.sh; . ./scripts/ss_shunt_presets.sh; "+text)
    a=store("load")
    assert a["origin"]=="native" and a["profiles"]==a["appliedProfiles"]
    assert a["profiles"]["devices"][0]["members"][0]["ip"]=="192.0.2.88"
    tree=a["profiles"]["remaining_xray"]
    assert tree["default_target"]["node_id"]=="2"
    assert [r["id"] for r in tree["rules"]]==["shared","old_inline"]
    assert tree["rules"][0]["target"]["identity"]=="test-3"
    assert not tree["rules"][1]["enabled"]
    assert all(r["match_type"]=="preset" and not r["custom_domains"] and not r["custom_ips"] for r in tree["rules"])
    assert {r["preset_id"] for r in tree["rules"]}=={r["id"] for r in a["customPresets"]}
    assert all("extra" in x for x in a["customPresets"])
    # ASUS presents the package root through a symlink. The private ledger
    # must still be a real directory when the final check retires DBus keys.
    (tmp/"koolshare").symlink_to(tmp, target_is_directory=True)
    ledger.rename(ledger.with_name("actual"))
    ledger.symlink_to("actual",target_is_directory=True)
    command('KSROOT="$PWD/koolshare"; ! fss_retire_old_routing')
    assert all((tmp/"db"/key).exists() for key in legacy)
    ledger.unlink()
    ledger.with_name("actual").rename(ledger)
    (tmp/"db/ss_acl_port_user_1").touch()
    command('KSROOT="$PWD/koolshare"; fss_retire_old_routing')
    assert all(not (tmp/"db"/key).exists() for key in legacy)
    assert not list((tmp/"db").glob("ss_acl_*"))
    before={p:p.stat().st_mtime_ns for p in ledger.rglob("*") if p.is_file()}
    command('fss_archive_install "$PWD/bin/node-tool" jq "$PWD/ss/rules_ng2/meta/presets.json" "$PWD/configs"')
    assert store("load")==a
    assert all(p.stat().st_mtime_ns==t for p,t in before.items())
    (tmp/"profile").write_text(json.dumps(store("export")))
    command('mkdir restored;extra_pack "$PWD/configs/fancyss/shunt-ledger" "$PWD/profile" "$PWD" && jq \'{shunt_profiles:.}\' profile >input && extra_unpack "$PWD/restored" "$PWD/input" "$PWD/bin/geotool" "$PWD"')
    for f in (ledger/"extra").iterdir():
        assert (tmp/"restored/extra"/f.name).read_bytes()==f.read_bytes()
    call=H["bridge_caller"](tmp)
    (tmp/"db/fss_node_current").write_text("")
    empty=call("loadProfiles")
    assert empty["ok"] and empty["runningContext"]["awaitingNode"] and empty["runtimeState"]=="disabled"
    (tmp/"db/fss_node_current").write_text("1")
    # Ordinary ASP Save & Apply uses "apply" even on the first enable.
    # A successful service exit with a "checking" receipt is an error.
    assert call("loadProfiles")["ok"]
    (tmp/"scripts/base.sh").write_text("# firmware helpers are supplied by the fixture PATH\n")
    for flag, scope in (("0","off"),("1","full")):
        (tmp/"db/ss_basic_enable").write_text(flag)
        progress=tmp/"apply-result"
        progress.write_text("running checking - - - -\n")
        run("env","FSS_APPLY_RESULT="+str(progress),"FSS_GLOBAL_APPLY=1",
            "busybox","sh",tmp/"ss/ssconfig.sh","apply")
        assert progress.read_text().split()[:2]==["running",scope]
        assert (tmp/"host/active").exists()==(flag=="1")
    assert (tmp/"db/ss_basic_status").read_text()=="1"
    assert call("loadProfiles")["ok"]
    assert not list(tmp.glob("fss-owner.*"))
    # Reproduce the latency-test callback on a live profile. The refreshed
    # node direct DNS helper must not start or restart dnsmasq on the host's behalf.
    source=(tmp/"scripts/ss_shunt_host.sh").read_text()
    start=source.index("host_refresh_node_direct_dns() (")
    body=source[start:source.index("\n)",start)+2]
    command(body + """
FSS_NODE_DIRECT_RETRY_FILE="$PWD/test.pending"
FSS_NODE_DIRECT_RUNTIME_FILE="$PWD/runtime.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="$PWD/airport.txt"
FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="$PWD/other.txt"
FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="$PWD/airport_dns.txt"
touch test.pending
fss_refresh_node_direct_cache() { touch refreshed; }
fss_sync_node_direct_runtime() { touch synced; }
fss_require_base_dns() { exit 71; }
host_refresh_node_direct_dns && test -f refreshed && test -f synced && test ! -f test.pending
""")
    def control(op):
        run("busybox","sh",tmp/"ss/ssconfig.sh",op)
    assert C["tcp"](C["TV"],39230,22)=="proxy3"
    for i,mode in enumerate((2,1,3,5,6,7)):
        (tmp/"db/ss_basic_mode").write_text(str(mode))
        control("restart")
        live=tmp/"host"/(tmp/"host/active").read_text().strip()
        snap=json.loads((live/"snapshot").read_text())
        assert snap["mainMode"]==mode, (mode,snap["mainMode"])
        assert snap["profiles"]["remaining_xray"]["rules"]==tree["rules"]
        if mode==7:
            assert C["tcp"](C["TV"],39231+i,22)=="proxy3"
    control("stop")
    print("verified upgrade",dual)

if __name__=="__main__":
    S["main"](exercise,legacy)
