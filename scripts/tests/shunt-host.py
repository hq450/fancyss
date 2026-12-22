#!/usr/bin/env python3
"""Native service lifecycle. Run with NODE_TOOL BIN_DIR ANYSERVER on Ubuntu.
Use real Xray, DNS, iptables, a client and three distinct upstream exits.
Only firmware paths and the local dbus/node2json read adapter are fixtures.
"""
import json
import os
from pathlib import Path
import runpy
import shutil
import select
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
DNS = runpy.run_path(str(HERE / "shunt-chinadns.py"))
C = DNS["C"]
D = C["D"]
SS = C["SS"]
run = C["run"]


def fixture(auth, v6=False):
    data = dict(ss_basic_enable="0", ss_basic_status="0", ss_basic_mode="7", ss_basic_type="0",
                ss_basic_dns_plan="1", ss_basic_shunt_ingress_mode="2",
                ss_basic_udpall="0", ss_basic_block_quic="0", ss_acl_default_mode_format="2",
                ss_acl_default_mode="follow", ss_acl_default_ports="all", ss_basic_shunt_rules="W10=",
                ss_basic_shunt_default_node="2", ss_basic_shunt_default_node_identity="test-2",
                ss_basic_proxy_ipv6=str(int(v6)), fss_node_current="1", fss_node_current_identity="test-1",
                ss_basic_furl="http://198.51.100.99:38080/b16", ss_basic_curl="http://health.test",
                ss_basic_chng_china_dns_1_chk="1", ss_basic_chng_china_net_1_typ="udp",
                ss_basic_chng_trust_dns_1_chk="1", ss_basic_chng_trust_net_1_typ="tcp",
                ss_basic_chng_china_udp_1_opt="198.51.100.99#39556",
                ss_basic_chng_trust_tcp_1_opt="198.51.100.99#39555")
    nodes = [dict(_id=str(i), _identity="test-"+str(i), type="0", name="Bridge "+str(i), server=D["DEST"],
                  method="aes-128-gcm", port=str(38730+i), password=auth[i-1],
                  _source="local", _schema=2, _source_scope="local", _airport_identity="local") for i in (1, 2, 3)]
    return data, nodes


def stage(tmp, node, bins, auth, v6=False, legacy=None):
    data, nodes = fixture(auth, v6)
    data.update(legacy or {})
    data.update(ss_basic_pkg_arch="qca", ss_basic_pkg_type="full")
    for item in ("bin", "ss", "scripts", "configs", "db", "jobs"):
        (tmp/item).mkdir()
    for k, v in data.items():
        (tmp/"db"/k).write_text(v)
    (tmp/"nodes").write_text(json.dumps(nodes))
    for f in bins.iterdir():
        if f.name not in ("node-tool", "curl-fancyss"):
            shutil.copy(f, tmp/"bin"/f.name)
    shutil.copy(shutil.which("curl"), tmp/"bin/curl-fancyss")
    (tmp/"ss/rules_ng2").symlink_to(SS/"rules_ng2")
    for sub in ("ss", "scripts"):
        for f in (SS.parent/sub).glob("ss*.sh"):
            body = f.read_text().replace("/koolshare", str(tmp)).replace("/tmp/fancyss-host", str(tmp/"host"))
            body = body.replace("/bin/sh ", "/usr/bin/busybox sh ")
            for prefix in ("fss-upgrade", "fss-owner"):
                body = body.replace("/tmp/" + prefix, str(tmp / prefix))
            if f.name == "ss_shunt_bridge.sh":
                body = body.split('[ "$#" = 1 ] && fss_admin_token')[0] + """
rid=$(jq -er .requestId body)
method=$(jq -er .method body)
bridge_host_call
"""
            (tmp/sub/f.name).write_text(body)
    (tmp/"bin/node-tool").write_text(f"""#!/bin/sh
if [ "$1" = node2json ];then
 case "$2" in --canonical) jq 'map({{id:._id,identity:._identity,type}})' {tmp}/nodes ;; *) cat {tmp}/nodes ;; esac
else exec {node} "$@"; fi
""")
    (tmp/"bin/dbus").write_text(f"""#!/bin/sh
cd {tmp}/db
case "$1" in
 get) if [ -f "$2" ];then cat "$2";fi ;;
 remove) rm -f "$2" ;;
 set) printf '%s' "${{2#*=}}" >"${{2%%=*}}" ;;
 list) for k in "$2"*; do [ ! -f "$k" ] || echo "$k=$(cat "$k")";done ;;
 *) exit 1 ;;
esac
""")
    for f in ("node-tool", "dbus"):
        (tmp/"bin"/f).chmod(0o700)
    os.environ.update(PATH=str(tmp/"bin")+":"+os.environ["PATH"], FSS_RULE_APPLY="1", FSS_JQ_PREPARED="1")
    run("busybox", "sh", "-c", f". {tmp}/scripts/ss_shunt_archive.sh; fss_archive_install {tmp}/bin/node-tool jq "
        f"{tmp}/ss/rules_ng2/meta/presets.json {tmp}/configs")


def bridge_caller(tmp):
    idx = 0

    def call(method, **fields):
        nonlocal idx
        idx += 1
        job = tmp/"jobs"/str(idx)
        job.mkdir()
        req = dict(method=method, requestId="host-"+str(idx), **fields)
        (job/"body").write_text(json.dumps(req))
        out = sp.check_output(["busybox", "sh", tmp/"scripts/ss_shunt_bridge.sh"], cwd=job, timeout=70)
        res = json.loads(out)
        print(method, res.get("status"), res.get("message"), res.get("issues"), res.get("savedRev"), res.get("appliedRev"))
        return res

    return call


def automatic_start(tmp, call):
    assert not (tmp/"host/active").exists()
    assert (tmp/"db/ss_basic_enable").read_text() == "0"
    view = call("loadProfiles")
    assert view["ok"] and view["savedRev"] == view["appliedRev"]
    assert not (tmp/"host/active").exists()
    (tmp/"db/ss_basic_enable").write_text("1")
    run("busybox", "sh", tmp/"ss/ssconfig.sh", "start")
    assert (tmp/"host/active").is_file()
    assert call("loadProfiles")["ok"]


def exercise(tmp):
    call = bridge_caller(tmp)

    def control(op):
        run("busybox", "sh", tmp/"ss/ssconfig.sh", op)

    def cache_status():
        slot = tmp/"host"/(tmp/"host/active").read_text().strip()
        return (slot/"joint.status").read_text().strip()

    def check(n, sport):
        pid = ((tmp/"host"/(tmp/"host/active").read_text().strip())/"core.worker").read_text()
        actual = C["tcp"](C["TV"], sport, 22)
        assert actual == "proxy"+str(n), actual
        assert DNS["client"]("health.test", 1, "udp", sport+100) == ["198.51.100.88"]
        print("verified", actual)
        return pid

    def change(method, target, edit=None):
        view = call("loadProfiles")
        args = dict(baseRev=view["savedRev"], profiles=view["profiles"])
        args["profiles"]["remaining_xray"]["default_target"] = dict(kind="node", node_id=str(target), identity="test-"+str(target), label_snapshot="")
        if edit:
            edit(args["profiles"])
        plan = call("planChanges", **args)
        assert plan["ok"], plan["errors"]
        result = call(method, **args, planId=plan["planId"], candidateDigest=plan["candidateDigest"])
        if method == "applyChanges":
            assert result["status"] in ("failed_rolled_back","applied","noop") and plan["tier"] == result["tier"], (plan["tier"], result)
            print("tier", result["tier"], result["affectedServices"], result["execution"])
        return result

    automatic_start(tmp, call)
    old = check(2, 24600)
    assert cache_status() == "miss"
    res = change("saveProfiles", 3)
    assert res["ok"] and res["savedRev"] > res["appliedRev"]
    control("restart")
    current = check(2, 24601)
    assert current != old and cache_status() == "hit"
    for op in ("start", "start_nat"):
        control(op)
        assert check(2, 24602+int(op=="start_nat")) == current
    slot = tmp/"host"/(tmp/"host/active").read_text().strip()
    def resolver():
        return (slot/"dns.worker").read_text()
    def via(host):
        return run(*C["CLIENT"], "curl", "-qsS", "--noproxy", "*", "--max-time", "4",
                   "-H", "Host: "+host, "http://198.51.100.99:38080/probe").decode()

    held = sp.Popen([*C["CLIENT"], "curl", "-qsSN", "--noproxy", "*", "--max-time", "80",
                     "http://198.51.100.99:38080/hold"], stdout=sp.PIPE, stderr=sp.DEVNULL, bufsize=0)
    def tick():
        assert held.poll() is None and select.select([held.stdout], [], [], 3)[0]
        assert held.stdout.readline().startswith(b"proxy2 ")

    def digest():
        return [(slot/name).read_bytes() for name in ("snapshot", "xray.json", "dns.conf", "files.md5")]
    tick()
    dns0 = resolver()
    result = change("applyChanges", 3)
    assert result["ok"] and result["appliedRev"] == res["savedRev"]
    assert check(3, 24604) == current and resolver() == dns0 and result["tier"] == 2
    tick()
    assert cache_status() == "hit"
    # Reject the next health check under full probe mode, then allow the previous generation.
    (tmp/"reject-once").touch()
    os.environ["FSS_VERIFY_FULL_PROBE"] = "1"
    try:
        failed = change("applyChanges", 2)
    finally:
        os.environ.pop("FSS_VERIFY_FULL_PROBE", None)
    assert failed["status"] == "failed_rolled_back"
    assert failed["appliedRev"] == result["appliedRev"] < failed["savedRev"]
    assert check(3, 24605) == current and resolver() == dns0
    tick()
    view = call("loadProfiles")
    assert view["profiles"]["remaining_xray"]["default_target"]["node_id"] == "2"
    assert view["appliedProfiles"]["remaining_xray"]["default_target"]["node_id"] == "3"
    def rules(domain, target):
        def edit(profiles):
            profiles["remaining_xray"]["rules"] = [
                dict(id="rule77", enabled=True, match_type="custom", custom_domains=["domain:"+domain],
                     custom_ips=[], network="tcp,udp", port="", target=dict(kind="node",
                     node_id=str(target), identity="test-"+str(target), label_snapshot=""))]
        return edit

    assert change("applyChanges", 3, rules("one.test", 1))["tier"] == 3
    assert resolver() != dns0 and via("one.test") == "proxy1"
    assert DNS["client"]("one.test", 1, "udp", 25120) == sorted(DNS["TARGETS"][1])
    dns1 = resolver()
    assert change("applyChanges", 3, rules("one.test", 3))["tier"] == 1
    assert resolver() == dns1 and via("one.test") == "proxy3"
    assert change("applyChanges", 1)["tier"] == 1 and via("fallback.test") == "proxy1"
    assert change("applyChanges", 3)["tier"] == 1
    tick()
    previous = digest()
    (tmp/"reject-once").touch()
    os.environ["FSS_VERIFY_FULL_PROBE"] = "1"
    try:
        rejected = change("applyChanges", 3, rules("new.test", 1))
    finally:
        os.environ.pop("FSS_VERIFY_FULL_PROBE", None)
    assert rejected["status"] == "failed_rolled_back" and digest() == previous
    assert DNS["client"]("new.test", 1, "udp", 25121) == DNS["DIRECT"][1]
    assert DNS["client"]("one.test", 1, "tcp", 25122) == sorted(DNS["TARGETS"][1])
    assert via("new.test") == "proxy3"
    assert change("applyChanges", 3, rules("new.test", 1))["ok"]
    assert via("new.test") == "proxy1" and via("one.test") == "proxy3"
    assert DNS["client"]("one.test", 1, "tcp", 25123) == DNS["DIRECT"][1]
    assert DNS["client"]("new.test", 1, "udp", 25124) == sorted(DNS["TARGETS"][1])
    assert check(3, 24607) == current
    tick()
    clean = change("applyChanges", 3)
    assert clean["status"] == "noop" and clean["tier"] == 0
    def rename(doc):
        doc["remaining_xray"]["rules"][0]["name"] = "edited title"
    assert change("applyChanges", 3, rename)["tier"] == 0
    assert check(3, 24608) == current
    def ports(doc):
        doc["default_gate"]["ports"] = "web"
    # Verify Tier 2 firewall-only apply skips redundant public HTTP 204 probe.
    (tmp/"reject-once").touch()
    assert change("applyChanges", 3, ports)["ok"]
    assert (tmp/"reject-once").exists(), "Tier 2 verify unexpectedly ran public HTTP probe"
    (tmp/"reject-once").unlink()
    assert C["tcp"](C["TV"], 24609, 22) == "direct"
    def udp(doc):
        doc["default_gate"].update(ports="all", udp=True, quic_block=False)
    assert change("applyChanges", 3, udp)["ok"]
    assert check(3, 24610) == current
    assert b"10146:" in run("ip", "rule", "show")
    def revert(doc):
        doc["default_gate"].update(ports="all", udp=False, quic_block=True)
    (tmp/"reject-once").touch()
    os.environ["FSS_VERIFY_FULL_PROBE"] = "1"
    try:
        assert change("applyChanges", 3, revert)["status"] == "failed_rolled_back"
    finally:
        os.environ.pop("FSS_VERIFY_FULL_PROBE", None)
    assert b"10146:" in run("ip", "rule", "show")
    assert change("applyChanges", 3, revert)["ok"]
    assert b"10146:" not in run("ip", "rule", "show")
    assert check(3, 24611) == current

    # A disappearing control plane must not turn a confirmed Tier 1
    # request into a disruptive Tier 4 restart.
    view = call("loadProfiles")
    args = dict(profiles=view["profiles"], baseRev=view["savedRev"])
    args["profiles"]["remaining_xray"]["rules"][0]["target"] = dict(kind="node", node_id="3", identity="test-3", label_snapshot="")
    approved = call("planChanges", **args)
    assert approved["ok"] and approved["tier"] == 1
    api = tmp/"bin/xapi-tool"
    missing = tmp/"api-unavailable"
    api.rename(missing)
    try:
        blocked = call("applyChanges", **args, planId=approved["planId"], candidateDigest=approved["candidateDigest"])
        assert not blocked["ok"] and blocked["status"] == "conflict"
    finally:
        missing.rename(api)
    view = call("loadProfiles")
    assert view["appliedRev"] == args["baseRev"] < view["savedRev"]
    assert check(3, 24612) == current
    tick()
    # Discarding a draft advances appliedRev monotonically; the live slot
    # snapshot must follow so subsequent Tier 0/1/2/3 edits stay in-place.
    discarded = call("discardDraft", baseRev=view["savedRev"])
    assert discarded["ok"] and discarded["status"] == "discarded"
    assert discarded["savedRev"] == discarded["appliedRev"] == view["savedRev"] + 1
    assert json.loads((slot/"snapshot").read_bytes())["profiles"]["rev"] == discarded["appliedRev"]
    run("sh", "-c", f'cd "{slot}" && md5sum -c files.md5 >/dev/null')
    def rename_after_discard(doc):
        doc["remaining_xray"]["rules"][0]["name"] = "after discard"
    t0 = change("applyChanges", 3, rename_after_discard)
    assert t0["ok"] and t0["tier"] == 0 and t0["appliedRev"] == discarded["appliedRev"] + 1
    assert check(3, 24613) == current
    tick()
    # Simulate crash between archive-discard and host sync-rev: live slot
    # keeps the older rev while ledger applied has the bumped rev.
    res_d2 = change("saveProfiles", 2)
    assert res_d2["ok"] and res_d2["savedRev"] > res_d2["appliedRev"]
    disc2 = call("discardDraft", baseRev=res_d2["savedRev"])
    assert disc2["ok"] and disc2["savedRev"] == disc2["appliedRev"]
    stale_snap = json.loads((slot/"snapshot").read_bytes())
    stale_snap["profiles"]["rev"] = t0["appliedRev"]
    (slot/"snapshot").write_text(json.dumps(stale_snap, separators=(",", ":")))
    run("sh", "-c", f'cd "{slot}" && md5sum snapshot ingress core.json xray.json dns.conf ports dual/* ondemand/* >files.md5')
    def rename_crash_window(doc):
        doc["remaining_xray"]["rules"][0]["name"] = "after crash window"
    t0_cw = change("applyChanges", 3, rename_crash_window)
    assert t0_cw["ok"] and t0_cw["tier"] == 0 and t0_cw["appliedRev"] == disc2["appliedRev"] + 1
    assert json.loads((slot/"snapshot").read_bytes())["profiles"]["rev"] == t0_cw["appliedRev"]
    assert check(3, 24614) == current
    tick()
    held.terminate()
    held.wait(timeout=4)
    # Simulate an interrupted Tier 0/1/2/3 apply where the live core died so
    # in-place undo cannot pass verify: recovery must abort change/ and replace.
    res_fail = change("saveProfiles", 2)
    assert res_fail["ok"] and res_fail["savedRev"] > res_fail["appliedRev"]
    view_f = call("loadProfiles")
    args_f = dict(baseRev=view_f["savedRev"], profiles=view_f["profiles"])
    plan_f = call("planChanges", **args_f)
    assert plan_f["ok"] and plan_f["tier"] in (1, 2), plan_f
    core_pid = int((slot/"core.worker").read_text().split()[0])
    os.kill(core_pid, 9)
    # Wait briefly for kernel to reap killed xray before submitting applyChanges.
    import time
    for _ in range(30):
        try:
            os.kill(core_pid, 0)
            time.sleep(0.05)
        except ProcessLookupError:
            break
    # Manually stage an in-flight Tier <4 txn + change/ to verify loadProfiles
    # self-heals via abort + replace instead of deadlocking permanently.
    ledger = tmp/"configs/fancyss/shunt-ledger"
    live_key = (slot/"owner").read_text().strip()
    begin_req = dict(op="begin", requestId="req_dead_core_heal",
                     confirmation=dict(baseRev=view_f["savedRev"], appliedRev=view_f["appliedRev"],
                                       editGeneration=0, planId="", runningDigest="", candidateDigest=""),
                     tier=plan_f["tier"], steps=["routing"], policy=dict(dns=0, cron=0, hot=True, operation="apply"))
    # Use real shunt-preview confirmation from ledger generations so shunt-journal accepts begin.
    st_applied = json.loads(run(tmp/"bin/node-tool", "shunt-journal", "--output-dir", ledger, "--stdin",
                                input=b'{"op":"load","side":"applied"}'))
    st_saved = json.loads(run(tmp/"bin/node-tool", "shunt-journal", "--output-dir", ledger, "--stdin",
                              input=b'{"op":"load","side":"saved"}'))
    pv = json.loads(run(tmp/"bin/node-tool", "shunt-preview", "--stdin",
                        input=json.dumps(dict(baseRev=view_f["savedRev"], running=st_applied["snapshot"],
                                              candidate=st_saved["snapshot"])).encode()))
    begin_req["confirmation"] = pv["confirmation"]
    begin_req["policy"] = st_saved["options"]
    beg = json.loads(run(tmp/"bin/node-tool", "shunt-journal", "--output-dir", ledger, "--stdin",
                         input=json.dumps(begin_req).encode()))
    assert beg.get("stage") == "prepared", beg
    (tmp/"host/change").mkdir(mode=0o700)
    (tmp/"host/change/request.id").write_text("req_dead_core_heal\n")
    (tmp/"host/change/owner").write_text(live_key + "\n")
    (tmp/"db/ss_basic_status").write_text("0")
    healed = call("loadProfiles")
    assert healed["ok"] and healed["appliedRev"] == view_f["appliedRev"] and healed["savedRev"] == view_f["savedRev"], healed
    assert (tmp/"db/ss_basic_status").read_text().strip() == "1"
    assert not (ledger/"txn.json").exists()
    assert not (tmp/"host/change").exists()
    assert b"FL_" not in run("ipset", "list", "-n")
    check(3, 24615)
    control("stop")
    control("start")
    check(3, 24606)
    assert cache_status() == "miss"
    # Verify classic SHADOWSOCKS chain names and readable fss_* ipset names while active.
    assert b"SHADOWSOCKS" in run("iptables", "-t", "nat", "-S", "PREROUTING")
    assert b"SHADOWSOCKS_DNS" in run("iptables", "-t", "nat", "-S", "PREROUTING")
    assert b"SHADOWSOCKS" in run("iptables", "-t", "mangle", "-S", "PREROUTING")
    assert b"SHADOWSOCKS_IN" in run("iptables", "-t", "filter", "-S", "INPUT")
    assert b"Chain SHADOWSOCKS " in run("iptables", "-t", "filter", "-nL", "SHADOWSOCKS")
    live_sets = run("ipset", "list", "-n")
    for prefix in (b"fss_ignlist_", b"fss_white_list_", b"fss_black_list_", b"fss_chnroute_", b"fss_gfwlist_"):
        assert prefix in live_sets, (prefix, live_sets)
    control("stop")
    assert not (tmp/"host/active").exists()
    for table in ("nat", "mangle", "filter"):
        dump = run("iptables", "-t", table, "-nL")
        assert b"SHADOWSOCKS" not in dump and b"FSH4_" not in dump
    stopped_sets = run("ipset", "list", "-n")
    assert b"fss_" not in stopped_sets and b"FSH4_" not in stopped_sets
    print("cleanup ok")


def joint_cache(tmp, auth, events):
    """Use the real resolver. A warm answer must repopulate both new sets."""
    base = runpy.run_path(str(HERE/"shunt-bundle.py"))
    doc = base["fixture"](1, 3, 3)
    for i, n in enumerate(doc["nodes"]):
        n.update(port=str(38731+i), password=auth[i])
    doc["xrayLists"]["blackCidrs"] = []
    card = doc["profiles"]["devices"][0]
    card["gate"].update(ingress_mode="on_demand", ports="all", udp=False)
    card.update(mode=7, outbound_policy="pin_main")
    target = base["R"]["target"](3)
    card["rules"] = [dict(base["R"]["rule"](99), port="", target=target,
                          custom_domains=["domain:shared.test", "domain:od.test", "domain:under.white.test"])]
    rules = doc["profiles"]["remaining_xray"]["rules"]
    rules[0]["custom_domains"] = ["domain:shared.test"]
    rules[1]["custom_domains"] = ["domain:proxy.test"]
    source = tmp/"candidate.host"
    engine = ["busybox", "sh", tmp/"ss/ss_shunt_engine.sh"]
    previous = None
    try:
        for index, (op, cache) in enumerate((("initial","miss"), ("target","hit"), ("delete","miss"),
                                             ("damage","miss"), ("revision","miss"), ("same","hit"))):
            if op == "target":
                rules[1]["target"] = target
            elif op == "delete":
                rules.pop(1)
            elif op == "damage":
                next(slot.glob("joint-*/regular.list")).write_text("wrong.test\\n")
            elif op == "revision":
                doc["rulesetRev"] = "updated"
            source.write_text(json.dumps(dict(snapshot=doc)))
            for verb in ("replace", "verify"):
                run(*engine, verb, "br32", source)
            slot = tmp/"host"/(tmp/"host/active").read_text().strip()
            assert (slot/"joint.status").read_text().strip() == cache, op
            sets = json.loads((slot/"dual/dual.json").read_bytes())["v4"]["sets"]
            names = {"g":sets["gfwlist"], "o":sets["shunt_od_dyn"]}
            assert names != previous
            previous = names
            for case, (host, goal) in enumerate((("shared.test","go"), ("od.test","o"),
                                                ("proxy.test","g" if index < 2 else ""), ("under.white.test",""))):
                port = 27000+40*index+4*case
                for step, proto in enumerate(("udp","tcp")):
                    for name in names.values():
                        assert name.startswith("fss_") and (slot/(name+".owned")).is_file()
                        run("ipset", "flush", name)
                    before = len(events.read_text().splitlines())
                    ips = DNS["client"](host, 1, proto, port+step)
                    assert ips == sorted(DNS["TARGETS" if goal else "DIRECT"][1])
                    assert len(events.read_text().splitlines())-before == int(step==0)
                    for key, name in names.items():
                        rows = run("ipset", "save", name).decode().splitlines()
                        members = sorted(line.split()[2] for line in rows if line.startswith("add "))
                        assert members == (ips if key in goal else []), (op, host, proto, members)
                if goal:
                    assert not DNS["client"](host, 28, "udp", port+2)
            print("DNS", op, cache)
    finally:
        run(*engine, "stop", "br32")


def main():
    if os.getpid() != 1 or os.environ.get("FSS_HOST_NS") != "1":
        os.execvpe("unshare", ["unshare", "-Urnpf", "--mount-proc", sys.executable, "-BS", *sys.argv],
                   dict(os.environ, FSS_HOST_NS="1"))
    os.umask(0o077)
    node, bins, peer = [Path(p).resolve(strict=True) for p in sys.argv[1:]]
    run("mount", "-t", "sysfs", "sysfs", "/sys")
    D["lab"]("clientif", "wanif")
    run("ip", "link", "add", "br32", "type", "bridge")
    run("ip", "link", "set", "br32", "up")
    run("ip", "addr", "del", D["GW"]+"/24", "dev", "clientif")
    run("ip", "link", "set", "clientif", "master", "br32")
    run("ip", "addr", "add", D["GW"]+"/24", "dev", "br32")
    with tempfile.TemporaryDirectory(dir="/tmp") as wd:
        tmp = Path(wd)
        with DNS["authorities"](tmp) as events, C["services"](tmp, bins, peer, dns=True, joint=True) as auth:
            stage(tmp, node, bins, auth)
            exercise(tmp)
            joint_cache(tmp, auth, events)


if __name__ == "__main__":
    main()
