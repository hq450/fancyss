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


def stage(tmp, node, bins, auth):
    data, nodes = fixture(auth)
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


def exercise(tmp):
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

    def change(method, target):
        view = call("loadProfiles")
        args = dict(baseRev=view["savedRev"], profiles=view["profiles"])
        args["profiles"]["remaining_xray"]["default_target"] = dict(kind="node", node_id=str(target), identity="test-"+str(target), label_snapshot="")
        plan = call("planChanges", **args)
        assert plan["ok"], plan["errors"]
        return call(method, **args, planId=plan["planId"], candidateDigest=plan["candidateDigest"])

    view = call("loadProfiles")
    assert view["canActivate"] and view["bridges"] == ["br32"]
    args = dict(baseRev=view["savedRev"], planId=view["planId"])
    assert call("confirmMigration", bridge="br0", **args)["status"] == "conflict"
    (tmp/"db/ss_basic_block_quic").write_text("1")
    assert call("confirmMigration", bridge="br32", **args)["status"] == "conflict"
    (tmp/"db/ss_basic_block_quic").write_text("0")
    assert call("confirmMigration", bridge="br32", **args)["ok"]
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
    result = change("applyChanges", 3)
    assert result["ok"] and result["appliedRev"] == res["savedRev"]
    check(3, 24604)
    assert cache_status() == "hit"
    # Reject the next health check, then allow the previous generation.
    (tmp/"reject-once").touch()
    failed = change("applyChanges", 2)
    assert failed["status"] == "failed_rolled_back"
    assert failed["appliedRev"] == result["appliedRev"] < failed["savedRev"]
    check(3, 24605)
    view = call("loadProfiles")
    assert view["profiles"]["remaining_xray"]["default_target"]["node_id"] == "2"
    assert view["appliedProfiles"]["remaining_xray"]["default_target"]["node_id"] == "3"
    control("stop")
    control("start")
    check(3, 24606)
    assert cache_status() == "miss"
    control("stop")
    assert not (tmp/"host/active").exists()
    for table in ("nat", "mangle", "filter"):
        assert b"FSH4_" not in run("iptables", "-t", table, "-nL")
    assert b"FSH4_" not in run("ipset", "list", "-n")
    print("cleanup ok")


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
        with DNS["authorities"](tmp), C["services"](tmp, bins, peer, dns=True, joint=True) as auth:
            stage(tmp, node, bins, auth)
            exercise(tmp)


if __name__ == "__main__":
    main()
