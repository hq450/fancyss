#!/usr/bin/env python3
"""End-to-end hot-reload matrix verification on Ubuntu private netns.
Covers:
1. Mode 7 main-node hot switch (same Xray PID, continuous held TCP stream).
2. Mode 7 TUIC sidecar hot add -> hot retire (grace + reap) -> hot re-add on fresh port.
3. Mode 7 Chain (SS relay -> SS landing) hot add & retire (same Xray PID, skip-relay-probe).
4. Hy2-landing (hy2_server without server) chain shunt-plan + shunt-bundle + xray -test.
5. Fast-fail on unreachable/broken main node (live Xray PID untouched, held stream unbroken).
6. Mode 2 single-node Xray main-node hot switch (same Xray PID, live traffic switches exit).
"""
import json
import os
from pathlib import Path
import runpy
import select
import shutil
import subprocess as sp
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
HOST = runpy.run_path(str(HERE / "shunt-host.py"))
DNS = HOST["DNS"]
C = HOST["C"]
D = HOST["D"]
run = HOST["run"]

# Minimal loopback-only SOCKS5 relay double for tuic-client sidecar tests.
# Reads "local": { "server": "127.0.0.1:<port>" } from -c <cfg>, binds loopback,
# and tunnels SOCKS5 IPv4 CONNECT sessions directly to the destination in the
# private test netns (so real curl --socks5-hostname & Xray socks outbound work).
SOCKS5_SIDECAR_C = r"""
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <unistd.h>

static int read_full(int fd, unsigned char *buf, size_t n) {
    size_t got = 0;
    while (got < n) {
        ssize_t r = read(fd, buf + got, n - got);
        if (r <= 0) return -1;
        got += (size_t)r;
    }
    return 0;
}

static void handle(int c) {
    unsigned char h[4], buf[4096];
    if (read_full(c, h, 2) < 0 || h[0] != 5) { close(c); return; }
    unsigned char methods[256];
    if (h[1] > 0 && read_full(c, methods, h[1]) < 0) { close(c); return; }
    unsigned char auth[2] = {5, 0};
    if (write(c, auth, 2) != 2) { close(c); return; }
    if (read_full(c, h, 4) < 0 || h[0] != 5 || h[1] != 1) { close(c); return; }
    struct sockaddr_in dst;
    memset(&dst, 0, sizeof(dst));
    dst.sin_family = AF_INET;
    if (h[3] == 1) {
        unsigned char ap[6];
        if (read_full(c, ap, 6) < 0) { close(c); return; }
        memcpy(&dst.sin_addr, ap, 4);
        memcpy(&dst.sin_port, ap + 4, 2);
    } else if (h[3] == 3) {
        unsigned char len;
        if (read_full(c, &len, 1) < 0) { close(c); return; }
        unsigned char host[258];
        if (read_full(c, host, (size_t)len + 2) < 0) { close(c); return; }
        memcpy(&dst.sin_port, host + len, 2);
        host[len] = 0;
        if (inet_pton(AF_INET, (char *)host, &dst.sin_addr) != 1) { close(c); return; }
    } else {
        close(c); return;
    }
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0 || connect(s, (struct sockaddr *)&dst, sizeof(dst)) < 0) {
        if (s >= 0) close(s);
        close(c); return;
    }
    unsigned char rep[10] = {5, 0, 0, 1, 127, 0, 0, 1, 0, 0};
    if (write(c, rep, 10) != 10) { close(s); close(c); return; }
    for (;;) {
        fd_set fds;
        FD_ZERO(&fds);
        FD_SET(c, &fds);
        FD_SET(s, &fds);
        int mx = (c > s ? c : s) + 1;
        if (select(mx, &fds, NULL, NULL, NULL) <= 0) break;
        if (FD_ISSET(c, &fds)) {
            ssize_t r = read(c, buf, sizeof(buf));
            if (r <= 0 || write(s, buf, (size_t)r) != r) break;
        }
        if (FD_ISSET(s, &fds)) {
            ssize_t r = read(s, buf, sizeof(buf));
            if (r <= 0 || write(c, buf, (size_t)r) != r) break;
        }
    }
    close(s);
    close(c);
}

int main(int argc, char **argv) {
    const char *cfg = NULL;
    for (int i = 1; i + 1 < argc; i++) {
        if (strcmp(argv[i], "-c") == 0) cfg = argv[i + 1];
    }
    if (!cfg) return 2;
    FILE *f = fopen(cfg, "r");
    if (!f) return 2;
    char text[8192];
    size_t n = fread(text, 1, sizeof(text) - 1, f);
    fclose(f);
    text[n] = 0;
    const char *p = strstr(text, "127.0.0.1:");
    if (!p) return 2;
    int port = atoi(p + 10);
    if (port <= 0 || port > 65535) return 2;
    signal(SIGCHLD, SIG_IGN);
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(fd, 16) < 0) return 3;
    for (;;) {
        int c = accept(fd, NULL, NULL);
        if (c < 0) continue;
        if (fork() == 0) { close(fd); handle(c); _exit(0); }
        close(c);
    }
}
"""


def main():
    if os.getpid() != 1 or os.environ.get("FSS_HOT_MATRIX_NS") != "1":
        os.execvpe("unshare", ["unshare", "-Urnpf", "--mount-proc", sys.executable, "-BS", *sys.argv],
                   dict(os.environ, FSS_HOT_MATRIX_NS="1"))
    os.umask(0o077)
    node, bins, peer = [Path(p).resolve(strict=True) for p in sys.argv[1:]]
    run("mount", "-t", "sysfs", "sysfs", "/sys")
    D["lab"]("clientif", "wanif")
    run("ip", "link", "add", "br32", "type", "bridge")
    run("ip", "link", "set", "br32", "up")
    run("ip", "addr", "del", D["GW"] + "/24", "dev", "clientif")
    run("ip", "link", "set", "clientif", "master", "br32")
    run("ip", "addr", "add", D["GW"] + "/24", "dev", "br32")
    # Add secondary IP 198.51.100.98 on wan namespace for real SS-relay -> SS-landing chain test
    wan_dev = run(*C["WAN"], "sh", "-c", "ip -4 -o addr show | awk '/198\\.51\\.100\\.99\\//{print $2; exit}'").decode().strip()
    run(*C["WAN"], "ip", "addr", "add", "198.51.100.98/24", "dev", wan_dev)

    with tempfile.TemporaryDirectory(dir="/tmp") as wd:
        tmp = Path(wd)
        with DNS["authorities"](tmp), C["services"](tmp, bins, peer, dns=True, joint=True) as auth:
            HOST["stage"](tmp, node, bins, auth)
            (tmp / "scripts/base.sh").write_text("#!/bin/sh\n")
            profile_dir = tmp / "profile-events"
            profile_dir.mkdir(mode=0o700, exist_ok=True)
            for p_sh in (tmp / "scripts").glob("ss_*.sh"):
                txt = p_sh.read_text()
                if "/var/run/fancyss-profile" in txt:
                    p_sh.write_text(txt.replace("/var/run/fancyss-profile", str(profile_dir)))
            # Compile loopback SOCKS5 tuic-client sidecar double into tmp/bin/tuic-client
            src_c = tmp / "tuic_double.c"
            src_c.write_text(SOCKS5_SIDECAR_C)
            sp.run(["cc", "-O2", "-Wall", "-Werror", str(src_c), "-o", str(tmp / "bin/tuic-client")], check=True)
            (tmp / "bin/tuic-client").chmod(0o700)

            # Launch a real Xray relay+landing pair in WAN netns:
            # - relay SS at 198.51.100.99:38737 -> ONLY allowed to dial landing 198.51.100.98:38736
            #   (intentionally CANNOT reach 198.51.100.99:38080 directly — proves relay-probe skip works!)
            # - landing SS at 198.51.100.98:38736 -> exits via 127.15.0.3 (responds "proxy3" on port 22, 200 on 38080)
            chain_srv = dict(
                log=dict(loglevel="warning"),
                inbounds=[
                    dict(tag="relay_in", listen="198.51.100.99", port=38737, protocol="shadowsocks",
                         settings=dict(method="aes-128-gcm", password=auth[0], network="tcp,udp")),
                    dict(tag="land_in", listen="198.51.100.98", port=38736, protocol="shadowsocks",
                         settings=dict(method="aes-128-gcm", password=auth[2], network="tcp,udp")),
                ],
                outbounds=[
                    dict(tag="deny", protocol="blackhole"),
                    dict(tag="to_land", protocol="freedom", settings=dict(
                        finalRules=[dict(action="allow", network="tcp,udp", ip=["198.51.100.98/32"], port="38736"), dict(action="block")])),
                    dict(tag="exit_land", protocol="freedom", sendThrough="127.15.0.3", settings=dict(
                        finalRules=[dict(action="allow", network="tcp,udp", ip=["198.51.100.99/32"], port="22,38080"), dict(action="block")])),
                ],
                routing=dict(rules=[
                    dict(type="field", inboundTag=["relay_in"], ip=["198.51.100.98/32"], port="38736", outboundTag="to_land"),
                    dict(type="field", inboundTag=["relay_in"], outboundTag="deny"),
                    dict(type="field", inboundTag=["land_in"], ip=["198.51.100.99/32"], port="22,38080", outboundTag="exit_land"),
                    dict(type="field", inboundTag=["land_in"], outboundTag="deny"),
                ]),
            )
            (tmp / "chain_srv.json").write_text(json.dumps(chain_srv))
            chain_proc = sp.Popen([*C["WAN"], str(bins / "xray"), "run", "-c", str(tmp / "chain_srv.json")],
                                  stdout=sp.DEVNULL, stderr=sp.DEVNULL)
            time.sleep(0.25)
            assert chain_proc.poll() is None

            def proc_alive(pid):
                p = Path(f"/proc/{pid}/stat")
                try:
                    return p.read_text().rsplit(")", 1)[1].split()[0] not in ("Z", "X")
                except FileNotFoundError:
                    return False

            try:
                nodes = json.loads((tmp / "nodes").read_text())
                tuic_cfg = json.dumps(dict(relay=dict(
                    server="tuic.example.test:38739", ip=D["DEST"],
                    uuid="45be6280-5da5-47a9-abd8-02b28ee48cd9", password="test-tuic",
                    alpn=["h3"], skip_cert_verify=True)))
                nodes.extend([
                    dict(_id="4", _identity="test-4", type="7", name="TUIC 4",
                         tuic_json=tuic_cfg,
                         _source="local", _schema=2, _source_scope="local", _airport_identity="local-tuic"),
                    dict(_id="5", _identity="test-5", type="0", name="Relay 5 (restricted)",
                         server=D["DEST"], method="aes-128-gcm", port="38737", password=auth[0],
                         _source="subscribe", _schema=2, _source_scope="sub", _airport_identity="air-relay"),
                    dict(_id="6", _identity="test-6", type="0", name="Landing 6",
                         server="198.51.100.98", method="aes-128-gcm", port="38736", password=auth[2],
                         _source="local", _schema=2, _source_scope="local", _airport_identity="local-land"),
                    dict(_id="7", _identity="test-7", type="10", name="Relay5 -> Landing6",
                         chain_relay_id="5", chain_relay_identity="test-5",
                         chain_landing_id="6", chain_landing_identity="test-6",
                         _source="local", _schema=2, _source_scope="local", _airport_identity="local"),
                    dict(_id="8", _identity="test-8", type="8", name="Hy2 8",
                         hy2_server="198.51.100.77", hy2_port="443", hy2_pass="secret-hy2",
                         hy2_up="50", hy2_dl="100", hy2_sni="hy2.example.test", hy2_ai="1",
                         _source="local", _schema=2, _source_scope="local", _airport_identity="local-hy2"),
                    dict(_id="10", _identity="test-10", type="10", name="SS2 -> Hy2",
                         chain_relay_id="2", chain_relay_identity="test-2",
                         chain_landing_id="8", chain_landing_identity="test-8",
                         _source="local", _schema=2, _source_scope="local", _airport_identity="local"),
                    dict(_id="9", _identity="test-9", type="0", name="Dead 9",
                         server=D["DEST"], method="aes-128-gcm", port="38799", password=auth[0],
                         _source="local", _schema=2, _source_scope="local", _airport_identity="local"),
                    dict(_id="11", _identity="aabbccdd_11111111", _identity_primary="aabbccdd",
                         _identity_secondary="11111111", type="0", name="SubNode 11",
                         server=D["DEST"], method="aes-128-gcm", port="38732", password=auth[1],
                         _source="subscribe", _profile_id="prof_sub1", _schema=2,
                         _source_scope="profile_prof_sub1", _airport_identity="air_sub1"),
                ])
                (tmp / "nodes").write_text(json.dumps(nodes))

                call = HOST["bridge_caller"](tmp)

                def active_slot():
                    return tmp / "host" / (tmp / "host/active").read_text().strip()

                def core_worker():
                    return (active_slot() / "core.worker").read_text().strip()

                def helpers_state():
                    p = tmp / "host/helpers.json"
                    return json.loads(p.read_text()) if p.is_file() else {"active": [], "retiring": []}

                def switch_main(nid, expect_ok=True, expect_scope="shunt"):
                    (tmp / "db/fss_node_current").write_text(str(nid))
                    (tmp / "db/fss_node_current_identity").write_text("test-" + str(nid))
                    res_file = tmp / "apply.result"
                    res_file.write_text("running checking 1 - proxy1 -\n")
                    env = dict(os.environ, FSS_GLOBAL_APPLY="1", FSS_APPLY_RESULT=str(res_file),
                               FSS_APPLY_OLD_PID="1", FSS_APPLY_OLD_TAG="proxy1")
                    p = sp.run(["busybox", "sh", tmp / "ss/ssconfig.sh", "apply"],
                               capture_output=True, text=True, env=env, timeout=45)
                    if expect_ok:
                        assert p.returncode == 0, f"switch_main({nid}) failed rc={p.returncode}\nout={p.stdout}\nerr={p.stderr}"
                        if expect_scope is not None:
                            got_scope = res_file.read_text().strip().split()[1]
                            assert got_scope == expect_scope, f"expected scope {expect_scope}, got {res_file.read_text()!r}"
                    else:
                        assert p.returncode != 0, f"switch_main({nid}) unexpectedly succeeded"
                    return p.stdout, p.stderr

                def apply_default(target_id, ident=None):
                    view = call("loadProfiles")
                    assert view["ok"], view
                    args = dict(baseRev=view["savedRev"], profiles=view["profiles"])
                    args["profiles"]["remaining_xray"]["default_target"] = dict(
                        kind="node", node_id=str(target_id), identity=ident or ("test-" + str(target_id)), label_snapshot="")
                    plan = call("planChanges", **args)
                    assert plan["ok"], plan
                    res = call("applyChanges", **args, planId=plan["planId"], candidateDigest=plan["candidateDigest"])
                    assert res["ok"] and res["status"] == "applied", res
                    return plan, res

                # 1. Start initial Mode 7 service (main=1, default=2)
                (tmp / "db/ss_basic_enable").write_text("1")
                run("busybox", "sh", tmp / "ss/ssconfig.sh", "start")
                pid0 = core_worker()
                assert C["tcp"](C["TV"], 26000, 22) == "proxy2"
                print("1. initial Mode 7 started, worker:", pid0)

                held = sp.Popen([*C["CLIENT"], "curl", "-qsSN", "--noproxy", "*", "--max-time", "120",
                                 "http://198.51.100.99:38080/hold"], stdout=sp.PIPE, stderr=sp.DEVNULL, bufsize=0)

                def tick():
                    assert held.poll() is None and select.select([held.stdout], [], [], 4)[0]
                    line = held.stdout.readline()
                    assert line.startswith(b"proxy2 "), line

                tick()

                out_pid = sp.check_output(
                    ["busybox", "sh", "-c", f". {tmp}/scripts/ss_partial_apply.sh; echo $(apply_xray_pid) $(apply_default_tag)"],
                    text=True).strip()
                assert out_pid == f"{pid0.split()[0]} proxy1", out_pid

                # 2. Mode 7 Main-Node Hot Switch (1 -> 3)
                out, err = switch_main(3, expect_ok=True)
                assert "热重载" in out, (out, err)
                assert core_worker() == pid0, "Mode 7 main switch restarted Xray!"
                out_pid = sp.check_output(
                    ["busybox", "sh", "-c", f". {tmp}/scripts/ss_partial_apply.sh; echo $(apply_xray_pid) $(apply_default_tag)"],
                    text=True).strip()
                assert out_pid == f"{pid0.split()[0]} proxy3", out_pid
                tick()
                print("2. Mode 7 main-node hot switch 1->3 PASS (same Xray PID, held stream alive)")

                # 3. Mode 7 TUIC Sidecar Hot Add (0 -> 1) via Main-Node Switch (3 -> 4)
                out, err = switch_main(4, expect_ok=True)
                assert "热重载" in out, (out, err)
                assert core_worker() == pid0, "TUIC main hot add restarted Xray!"
                hs = helpers_state()
                assert len(hs["active"]) == 1 and hs["active"][0]["protocol"] == "tuic", hs
                tuic_port_1 = hs["active"][0]["nodes"][0]["port"]
                tuic_pid_1 = hs["active"][0]["pid"]
                tick()
                print(f"3. Mode 7 TUIC sidecar hot add via main switch PASS (same Xray PID, port={tuic_port_1})")

                # 4. Mode 7 Main-Node Switch from TUIC (4) -> Chain (7: restricted relay 5 -> landing 6)!
                #    (Directly mirrors GS7 user scenario: LA-tuic -> Chain!)
                out, err = switch_main(7, expect_ok=True)
                assert "热重载" in out, (out, err)
                assert core_worker() == pid0, "TUIC->Chain main hot switch restarted Xray!"
                hs2 = helpers_state()
                assert len(hs2["active"]) == 0 and len(hs2["retiring"]) == 1, hs2
                # Verify host reap cleans up retired TUIC cleanly
                hs2["retiring"][0]["after"] = 0
                (tmp / "host/helpers.json").write_text(json.dumps(hs2))
                run("busybox", "sh", tmp / "ss/ss_shunt_engine.sh", "reap")
                hs3 = helpers_state()
                assert len(hs3["active"]) == 0 and len(hs3["retiring"]) == 0, hs3
                assert not proc_alive(tuic_pid_1), "Retired TUIC process survived reap!"
                tick()
                print("4. Mode 7 TUIC(4)->Chain(7) main hot switch + host reap PASS (same Xray PID, restricted relay skipped direct probe)")

                # 5. Mode 7 Chain (7) Hot Add & Retire via Advanced Shunt applyChanges
                plan, res = apply_default(7)
                assert plan["tier"] == 2 and res["tier"] == 2, (plan, res)  # retires proxy2!
                assert core_worker() == pid0
                assert C["tcp"](C["TV"], 26002, 22) == "proxy3"  # landing 6 exits via 127.15.0.3 ("proxy3")
                plan2, res2 = apply_default(2)
                assert plan2["tier"] == 2 and res2["tier"] == 2, (plan2, res2)
                assert core_worker() == pid0
                assert C["tcp"](C["TV"], 26003, 22) == "proxy2"
                tick()
                print("5. Mode 7 Advanced Shunt Chain default switch PASS (traffic verified via chain -> proxy3)")

                # 6. Switch BACK to SAME TUIC (4) on a fresh port with SAME Xray PID (proves outbounds[0] retirement works!)
                out, err = switch_main(4, expect_ok=True)
                assert "热重载" in out, (out, err)
                assert core_worker() == pid0, "TUIC hot re-add restarted Xray!"
                hs4 = helpers_state()
                assert len(hs4["active"]) == 1 and hs4["active"][0]["nodes"][0]["nodeId"] == "4", hs4
                # Switch main back to 1
                out, err = switch_main(1, expect_ok=True)
                assert "热重载" in out and core_worker() == pid0
                tick()
                print("6. Mode 7 TUIC hot re-add on fresh port & switch back to native PASS (same Xray PID)")

                # 7. Fast-Fail on broken/unreachable main node (id=9): live slot & held stream UNTOUCHED!
                t0 = time.monotonic()
                out, err = switch_main(9, expect_ok=False)
                dt = time.monotonic() - t0
                assert core_worker() == pid0, "Fast-fail unexpectedly cold-restarted healthy Xray!"
                assert "连接检查失败" in err or "material_rejected" in err, (out, err)
                assert C["tcp"](C["TV"], 26005, 22) == "proxy2"
                tick()
                print(f"7. Fast-fail on dead main node PASS in {dt:.2f}s (Xray PID untouched, held stream alive)")

                # 8. Hy2-landing (hy2_server, no server) Chain shunt-plan + shunt-bundle + xray -test!
                snap = json.loads((active_slot() / "snapshot").read_text())
                snap["mainId"] = "10"
                snap["profiles"]["remaining_xray"]["default_target"] = dict(
                    kind="node", node_id="10", identity="test-10", label_snapshot="")
                plan_hy2 = json.loads(sp.check_output(
                    [str(node), "shunt-plan", "--stdin"], input=json.dumps(snap).encode()))
                assert plan_hy2["ok"] and not any(w["code"] == "chain_host_unverified" for w in plan_hy2["warnings"]), plan_hy2
                mat_dir = tmp / "hy2_mat"
                req_hy2 = dict(snapshot=snap, leases=[], availablePorts=[15101, 15102],
                               ingress=dict(bridge="br32", id="abcdef01234a"))
                bun_hy2 = json.loads(sp.check_output(
                    [str(node), "shunt-bundle", "--bin-dir", str(bins), "--dat-dir", str(tmp / "ss/rules_ng2/dat"),
                     "--stdin", "--output-dir", str(mat_dir)], input=json.dumps(req_hy2).encode()))
                assert bun_hy2["ok"], bun_hy2
                env_x = dict(PATH=os.environ["PATH"], **{"xray.location.asset": str(tmp / "ss/rules_ng2/dat")})
                sp.run([str(bins / "xray"), "run", "-test", "-c", str(mat_dir / "xray.json")],
                       env=env_x, check=True, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
                print("8. Hy2-landing (hy2_server without server) chain plan + bundle + xray -test PASS")

                # 10. Airport subscription endpoint rotation -> host_service catalog_sync Tier 2 in-place outbound replacement!
                plan_sub, res_sub = apply_default(11, ident="aabbccdd_11111111")
                assert res_sub["ok"] and core_worker() == pid0
                assert C["tcp"](C["TV"], 26006, 22) == "proxy2"
                nodes_rot = json.loads((tmp / "nodes").read_text())
                for row in nodes_rot:
                    if row["_id"] == "11":
                        row["port"] = "38733"
                        row["password"] = auth[2]
                        row["_identity_secondary"] = "22222222"
                        row["_identity"] = "aabbccdd_22222222"
                (tmp / "nodes").write_text(json.dumps(nodes_rot))
                profile_dir = tmp / "profile-events"
                profile_dir.mkdir(mode=0o700, exist_ok=True)
                (profile_dir / "catalog.event").write_text("nodes\n")
                sync_env = dict(os.environ, profile_root=str(profile_dir), KSROOT=str(tmp))
                sync_p = sp.run(
                    ["busybox", "sh", "-c",
                     f"echo_date() {{ echo \"$*\"; }}; . {tmp}/scripts/ss_shunt_host.sh && host_service catalog_sync"],
                    env=sync_env, capture_output=True, text=True, timeout=60)
                assert sync_p.returncode == 0, (sync_p.stdout, sync_p.stderr)
                assert "热重载" in sync_p.stdout and "SubNode 11" in sync_p.stdout, (sync_p.stdout, sync_p.stderr)
                assert core_worker() == pid0, "Airport domain/port rotation restarted Xray!"
                assert not (profile_dir / "catalog.processing").exists()
                assert C["tcp"](C["TV"], 26007, 22) == "proxy3", "In-place replaced outbound did not switch to new port!"
                print("10. Airport subscription rotation -> catalog_sync Tier 2 in-place outbound replace PASS (same Xray PID!)")

                # 11. Deleted referenced node -> catalog_sync blocked with rule detail -> Editor opens & repairs without deadlock!
                nodes_del = [row for row in nodes_rot if row["_id"] != "11"]
                (tmp / "nodes").write_text(json.dumps(nodes_del))
                (profile_dir / "catalog.event").write_text("nodes\n")
                blk_p = sp.run(
                    ["busybox", "sh", "-c",
                     f"echo_date() {{ echo \"$*\"; }}; . {tmp}/scripts/ss_shunt_host.sh && host_service catalog_sync"],
                    env=sync_env, capture_output=True, text=True, timeout=60)
                assert blk_p.returncode != 0 and "失效" in blk_p.stdout and "兜底出站" in blk_p.stdout, (blk_p.stdout, blk_p.stderr)
                assert (profile_dir / "catalog.processing").is_file()
                assert core_worker() == pid0, "Blocked catalog_sync disturbed healthy Xray!"
                orig_profile_env = os.environ.get("profile_root")
                os.environ["profile_root"] = str(profile_dir)
                try:
                    view_broken = call("loadProfiles")
                    assert view_broken["ok"], view_broken
                    assert all(n["id"] != "11" for n in view_broken["context"]["nodes"]), "Live catalog overlay missing!"
                    doc_fix = view_broken["profiles"]
                    doc_fix["remaining_xray"]["default_target"] = dict(
                        kind="node", node_id="2", identity="test-2", label_snapshot="")
                    plan_fix = call("planChanges", profiles=doc_fix, baseRev=view_broken["savedRev"])
                    assert plan_fix["ok"], plan_fix
                    res_fix = call("applyChanges", profiles=doc_fix, baseRev=view_broken["savedRev"],
                                   planId=plan_fix["planId"], candidateDigest=plan_fix["candidateDigest"])
                    assert res_fix["ok"] and res_fix["status"] == "applied", res_fix
                    assert core_worker() == pid0, "Repairing deleted node via overlay restarted Xray!"
                    assert not (profile_dir / "catalog.processing").exists()
                    assert C["tcp"](C["TV"], 26008, 22) == "proxy2"
                finally:
                    if orig_profile_env is None:
                        os.environ.pop("profile_root", None)
                    else:
                        os.environ["profile_root"] = orig_profile_env
                print("11. Deleted node -> blocked notice -> deadlock-free live overlay repair PASS (same Xray PID!)")

                # 12. No-op Save & Apply -> fast "unchanged" receipt (never restarts Xray!)
                out_noop, err_noop = switch_main(1, expect_ok=True, expect_scope="unchanged")
                assert "没有检测到配置更改" in out_noop, (out_noop, err_noop)
                assert core_worker() == pid0, "No-op Save & Apply restarted Xray!"
                tick()
                print("12. Mode 7 no-op Save & Apply -> unchanged receipt PASS (Xray PID untouched)")

                held.terminate()
                held.wait(timeout=4)

                # 9. Mode 2 Single-Node Xray Main-Node Hot Switch (1 -> 2 -> 3 -> Chain 7 -> 1)
                (tmp / "db/ss_basic_mode").write_text("2")
                switch_main(1, expect_ok=True, expect_scope=None)
                pid_m2 = core_worker()
                assert C["tcp"](C["TV"], 26010, 22) == "proxy1"
                out, err = switch_main(2, expect_ok=True)
                assert "热重载" in out and core_worker() == pid_m2, (out, err)
                assert C["tcp"](C["TV"], 26011, 22) == "proxy2"
                out, err = switch_main(7, expect_ok=True)
                assert "热重载" in out and core_worker() == pid_m2, (out, err)
                assert C["tcp"](C["TV"], 26012, 22) == "proxy3"  # Chain 7 exits via landing 6 -> proxy3!
                out, err = switch_main(1, expect_ok=True)
                assert "热重载" in out and core_worker() == pid_m2, (out, err)
                assert C["tcp"](C["TV"], 26013, 22) == "proxy1"
                print("9. Mode 2 single-node Xray main-node hot switch 1->2->Chain7->1 PASS (same Xray PID!)")

                # 13. Non-catalog setting change (ss_basic_curl) -> detected via apply.state, rebuilds cleanly!
                (tmp / "db/ss_basic_curl").write_text("http://health.test/v2")
                out_cfg, err_cfg = switch_main(1, expect_ok=True, expect_scope="full")
                assert core_worker() != pid_m2, "Non-catalog setting change should trigger rebuild!"
                print("13. Non-catalog DBus setting change detected via apply.state -> rebuild PASS")

                # 14. Mode 2 + active Mode-7 Xray Shunt device card (mixed mode) + Tier 1 hot reload!
                view_m2 = call("loadProfiles")
                assert view_m2["ok"], view_m2
                doc_m2 = view_m2["profiles"]
                doc_m2["default_acl_mode"] = "follow"
                doc_m2["devices"] = [dict(
                    id="tv_m2", name="TV Mode2 Xray", icon="tv", enabled=True,
                    members=[dict(
                        id="m_tv_m2", label="TV", enabled=True,
                        match_mode="ip", ip=C["TV"], mac="", mac_hint="", ipv6_mode="skip",
                    )],
                    mode=7, outbound_policy="pin_main", port_slot=None,
                    gate=dict(ports="all", ingress_mode="chnroute", udp=False, quic_block=True,
                              custom_ports="", legacy_udp_port_coupling=False),
                    rules=[dict(
                        id="r_tv_m2", name="TV port22", enabled=True, match_type="custom",
                        preset_id="", custom_domains=[], custom_ips=["198.51.100.99/32"],
                        protocol=[], network="tcp", port="22",
                        target=dict(kind="node", node_id="2", identity="test-2", label_snapshot=""),
                    )],
                    default_target=dict(kind="main"),
                    outbound_order=["direct", "block", "main"],
                    global_ack=False, global_ack_digest="",
                )]
                plan_m2 = call("planChanges", profiles=doc_m2, baseRev=view_m2["savedRev"])
                assert plan_m2["ok"] and plan_m2["tier"] == 4, plan_m2
                res_m2 = call("applyChanges", profiles=doc_m2, baseRev=view_m2["savedRev"],
                              planId=plan_m2["planId"], candidateDigest=plan_m2["candidateDigest"])
                assert res_m2["ok"] and res_m2["status"] == "applied", res_m2
                pid_mixed = core_worker()
                cli_if = [line.split()[1] for line in run(*C["CLIENT"], "ip", "-4", "-o", "addr", "show").decode().splitlines() if C["TV"] in line][0]
                sp.run([*C["CLIENT"], "ip", "addr", "replace", C["OTHER"] + "/24", "dev", cli_if], check=True)
                assert C["tcp"](C["TV"], 26020, 22) == "proxy2", "Mode 2 Xray device card did not route TV to proxy2!"
                assert C["tcp"](C["OTHER"], 26021, 22) == "proxy1", "Mode 2 remaining host did not route via redir-in to proxy1!"
                # Edit TV rule under Mode 2 from proxy2 -> proxy3: must hot reload (same Xray PID)!
                view_m2b = call("loadProfiles")
                doc_m2b = view_m2b["profiles"]
                doc_m2b["devices"][0]["rules"][0]["target"] = dict(
                    kind="node", node_id="3", identity="test-3", label_snapshot="")
                plan_m2b = call("planChanges", profiles=doc_m2b, baseRev=view_m2b["savedRev"])
                assert plan_m2b["ok"] and plan_m2b["tier"] <= 2, plan_m2b
                res_m2b = call("applyChanges", profiles=doc_m2b, baseRev=view_m2b["savedRev"],
                               planId=plan_m2b["planId"], candidateDigest=plan_m2b["candidateDigest"])
                assert res_m2b["ok"] and res_m2b["status"] == "applied", res_m2b
                assert core_worker() == pid_mixed, "Mode 2 Xray device card rule edit restarted Xray!"
                assert C["tcp"](C["TV"], 26022, 22) == "proxy3", "Mode 2 Xray device card hot-reloaded rule did not take effect!"
                assert C["tcp"](C["OTHER"], 26023, 22) == "proxy1"
                print("14. Mode 2 + active Xray Shunt device card + Tier 2 hot reload PASS (same Xray PID!)")

                # 14b. Multi-member policy card: add OTHER as 2nd member -> Tier 2 firewall-only hot reload, SAME Xray PID & port!
                view_mm = call("loadProfiles")
                doc_mm = view_mm["profiles"]
                doc_mm["devices"][0]["members"].append(dict(
                    id="m_other_m2", label="Other Client", enabled=True,
                    match_mode="ip", ip=C["OTHER"], mac="", mac_hint="", ipv6_mode="skip",
                ))
                plan_mm = call("planChanges", profiles=doc_mm, baseRev=view_mm["savedRev"])
                assert plan_mm["ok"] and plan_mm["tier"] == 2, plan_mm
                res_mm = call("applyChanges", profiles=doc_mm, baseRev=view_mm["savedRev"],
                              planId=plan_mm["planId"], candidateDigest=plan_mm["candidateDigest"])
                assert res_mm["ok"] and res_mm["status"] == "applied", res_mm
                assert core_worker() == pid_mixed, "Adding 2nd member to active policy card restarted Xray!"
                acl_rules = run("iptables", "-t", "nat", "-S", "SHADOWSOCKS_ACL").decode()
                assert f"-s {C['TV']}/32 -g SHADOWSOCKS_N0" in acl_rules and f"-s {C['OTHER']}/32 -g SHADOWSOCKS_N0" in acl_rules, acl_rules
                assert C["tcp"](C["TV"], 26090, 22) == "proxy3", "1st member failed after multi-member hot-add!"
                assert C["tcp"](C["OTHER"], 26091, 22) == "proxy3", "2nd member did not share policy card outbound!"
                print("14b. Multi-member policy card (2 IPs -> 1 chain + 1 Xray port) + Tier 2 hot-add PASS (same Xray PID!)")

                # 15. Stage 3 Standalone AnyTLS pure-kernel (ZERO xray) <-> mixed Mode 2 Xray+AnyTLS sidecar!
                # Use default_acl_mode=0 (redirPort=0) so Ubuntu netns tests standalone anytls-zig without needing x86_64 ipt2socks.
                view_st = call("loadProfiles")
                doc_st = view_st["profiles"]
                doc_st["devices"] = []
                doc_st["default_acl_mode"] = 0
                plan_st = call("planChanges", profiles=doc_st, baseRev=view_st["savedRev"])
                assert plan_st["ok"], plan_st
                res_st = call("applyChanges", profiles=doc_st, baseRev=view_st["savedRev"],
                              planId=plan_st["planId"], candidateDigest=plan_st["candidateDigest"])
                assert res_st["ok"] and res_st["status"] == "applied", res_st
                # Switch main node to TUIC (node 4) under Mode 2 with 0 Xray cards -> standalone tuic-client, NO xray!
                switch_main(4, expect_ok=True, expect_scope="full")
                core_meta = json.loads((active_slot() / "core.json").read_text())
                assert core_meta["mode"] == "standalone" and core_meta["binary"] == "tuic-client", core_meta
                assert not (active_slot() / "xray.json").exists(), "Standalone slot should not have xray.json!"
                assert helpers_state()["active"] == [], "Standalone TUIC should have 0 sidecars!"
                core_pid = int(core_worker().split()[0])
                assert Path(f"/proc/{core_pid}/exe").resolve().name == "tuic-client"
                # Add a Mode-7 Xray card -> Tier 4 switches cleanly to Xray + tuic-client sidecar!
                view_st2 = call("loadProfiles")
                doc_st2 = view_st2["profiles"]
                doc_st2["devices"] = doc_m2b["devices"]
                plan_st2 = call("planChanges", profiles=doc_st2, baseRev=view_st2["savedRev"])
                assert plan_st2["ok"] and plan_st2["tier"] == 4, plan_st2
                res_st2 = call("applyChanges", profiles=doc_st2, baseRev=view_st2["savedRev"],
                               planId=plan_st2["planId"], candidateDigest=plan_st2["candidateDigest"])
                assert res_st2["ok"] and res_st2["status"] == "applied", res_st2
                core_meta2 = json.loads((active_slot() / "core.json").read_text())
                assert core_meta2["mode"] == "xray", core_meta2
                assert len(helpers_state()["active"]) == 1 and helpers_state()["active"][0]["protocol"] == "tuic"
                assert C["tcp"](C["TV"], 26024, 22) == "proxy3"
                # Remove the Mode-7 Xray card -> Tier 4 switches cleanly back to standalone tuic-client (ZERO xray)!
                view_st3 = call("loadProfiles")
                doc_st3 = view_st3["profiles"]
                doc_st3["devices"] = []
                plan_st3 = call("planChanges", profiles=doc_st3, baseRev=view_st3["savedRev"])
                assert plan_st3["ok"] and plan_st3["tier"] == 4, plan_st3
                res_st3 = call("applyChanges", profiles=doc_st3, baseRev=view_st3["savedRev"],
                               planId=plan_st3["planId"], candidateDigest=plan_st3["candidateDigest"])
                assert res_st3["ok"] and res_st3["status"] == "applied", res_st3
                core_meta3 = json.loads((active_slot() / "core.json").read_text())
                assert core_meta3["mode"] == "standalone" and core_meta3["binary"] == "tuic-client", core_meta3
                assert helpers_state()["active"] == []
                print("15. Stage 3 Standalone TUIC (zero Xray) <-> Mode 2 Xray+TUIC sidecar Tier 4 round-trip PASS!")

                run("busybox", "sh", tmp / "ss/ssconfig.sh", "stop")
                print("ALL 15 HOT-RELOAD MATRIX END-TO-END CASES PASSED!")
            finally:
                chain_proc.terminate()
                chain_proc.wait(timeout=4)


if __name__ == "__main__":
    main()
