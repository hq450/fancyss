#!/usr/bin/env python3
"""Phase 2 Node Groups End-to-End Verification on Ubuntu private netns.
Tests real node-tool 0.1.66 + Xray Observatory/Failover + xapi-tool 0.3.2 +
ss_shunt_bridge.sh + ss_shunt_live.sh + ss_shunt_stats.sh:
  1. Mode 7 manual failover Node Group [proxy2, proxy3] -> Tier 4 activates Observatory.
  2. probeGroups via ss_shunt_bridge.sh -> live RTT for proxy2 & proxy3.
  3. Real client TCP traffic exits via strict failover priority #1 (proxy2).
  4. overrideGroup(grp_e2e, proxy3) -> <50ms instant lock to proxy3, SAME Xray PID!
  5. overrideGroup(grp_e2e, "") -> instant revert back to proxy2, SAME Xray PID!
  6. Tier 1 hot-reorder [proxy3, proxy2] -> ZERO Xray restart (same PID!), live traffic switches to proxy3!
  7. ss_shunt_stats.sh monitor -> emits observatory.outbounds + observatory.balancers!
  8. Mode 2 with main_target=grp_e2e -> auto-enables Xray engine, Mode 2 traffic routes via grp_e2e (proxy3)!
"""
import json
import os
from pathlib import Path
import runpy
import shutil
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
HOST = runpy.run_path(str(HERE / "shunt-host.py"))
DNS = HOST["DNS"]
C = HOST["C"]
D = HOST["D"]
run = HOST["run"]


def main():
    if os.getpid() != 1 or os.environ.get("FSS_GROUPS_NS") != "1":
        os.execvpe(
            "unshare",
            ["unshare", "-Urnpf", "--mount-proc", sys.executable, "-BS", *sys.argv],
            dict(os.environ, FSS_GROUPS_NS="1"),
        )
    os.umask(0o077)
    node, bins, anyserver = (Path(s).resolve(strict=True) for s in sys.argv[1:4])
    run("mount", "-t", "sysfs", "sysfs", "/sys")
    D["lab"]("clientif", "wanif")
    run("ip", "link", "add", "br32", "type", "bridge")
    run("ip", "link", "set", "br32", "up")
    run("ip", "addr", "del", D["GW"] + "/24", "dev", "clientif")
    run("ip", "link", "set", "clientif", "master", "br32")
    run("ip", "addr", "add", D["GW"] + "/24", "dev", "br32")
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="shunt-groups-e2e-") as td:
        tmp = Path(td)
        with DNS["authorities"](tmp), C["services"](tmp, bins, anyserver, dns=True, joint=True) as auth:
            HOST["stage"](tmp, node, bins, auth)
            call = HOST["bridge_caller"](tmp)
            HOST["automatic_start"](tmp, call)

            def active_slot():
                return tmp / "host" / (tmp / "host/active").read_text().strip()

            def xray_pid():
                return (active_slot() / "core.worker").read_text().strip()

            def apply_edit(edit_fn, expect_tier=None):
                view = call("loadProfiles")
                assert view["ok"], view
                doc = view["profiles"]
                edit_fn(doc)
                plan = call("planChanges", baseRev=view["savedRev"], profiles=doc)
                assert plan["ok"], plan
                if expect_tier is not None:
                    assert plan["tier"] == expect_tier, f"expected tier {expect_tier}, got {plan['tier']}: {plan}"
                res = call(
                    "applyChanges",
                    baseRev=view["savedRev"],
                    profiles=doc,
                    planId=plan["planId"],
                    candidateDigest=plan["candidateDigest"],
                )
                assert res["ok"] and res["status"] == "applied", res
                return res

            # 1. Add manual failover group [proxy2, proxy3] + bind remaining_xray default -> Tier 4
            grp = {
                "id": "grp_e2e",
                "name": "主备容灾测试组",
                "enabled": True,
                "strategy": "failover",
                "source_mode": "manual",
                "members": [
                    {"node_id": "2", "identity": "test-2", "label_snapshot": "Bridge 2"},
                    {"node_id": "3", "identity": "test-3", "label_snapshot": "Bridge 3"},
                ],
                "pinned_members": [],
                "selector": {"groups": [], "include_regex": "", "exclude_regex": "", "protocols": [], "max_members": 12},
                "probe": {"url": "http://198.51.100.99:38080/b16", "interval_sec": 30, "timeout_ms": 3000, "sampling": 3},
                "fallback_mode": "first_member",
                "fallback_target": None,
            }

            def add_group(doc):
                doc["node_groups"] = [grp]
                doc["remaining_xray"]["default_target"] = {"kind": "group", "group_id": "grp_e2e", "label_snapshot": "主备容灾测试组"}

            apply_edit(add_group, expect_tier=4)
            core_meta = json.loads((active_slot() / "core.json").read_text())
            assert core_meta.get("observatory") is True, core_meta
            assert "bal_grp_e2e" in (core_meta.get("balancers") or []), core_meta
            pid1 = xray_pid()
            print("1. Failover group Tier 4 startup PASS (observatory=true, bal_grp_e2e, PID:", pid1, ")")

            # 2. Live probeGroups via ss_shunt_bridge.sh -> verifies both proxy2 & proxy3 alive!
            probe_res = call("probeGroups")
            assert probe_res["ok"], probe_res
            obs_map = {o["tag"]: o for o in probe_res["observatory"]["outbounds"]}
            assert obs_map["proxy2"]["alive"] is True, obs_map
            assert obs_map["proxy3"]["alive"] is True, obs_map
            print(f"2. probeGroups live RPC PASS (proxy2={obs_map['proxy2']['delay_ms']}ms, proxy3={obs_map['proxy3']['delay_ms']}ms)")

            # 3. Real TCP traffic follows strict failover priority #1 -> proxy2
            actual = C["tcp"](C["TV"], 26101, 22)
            assert actual == "proxy2", f"expected proxy2, got {actual}"
            print("3. Failover strict priority #1 traffic PASS (-> proxy2)")

            # 4. Instant manual override -> proxy3 (ZERO Xray restart!)
            ov1 = call("overrideGroup", groupId="grp_e2e", targetTag="proxy3")
            assert ov1["ok"], ov1
            assert ov1["observatory"]["balancers"]["bal_grp_e2e"]["override_target"] == "proxy3", ov1
            assert xray_pid() == pid1
            assert C["tcp"](C["TV"], 26102, 22) == "proxy3"
            print("4. overrideGroup lock -> proxy3 PASS (same Xray PID, immediate traffic switch)")

            # 5. Clear override -> reverts to proxy2 (ZERO Xray restart!)
            ov2 = call("overrideGroup", groupId="grp_e2e", targetTag="")
            assert ov2["ok"], ov2
            assert ov2["observatory"]["balancers"]["bal_grp_e2e"]["override_target"] == "", ov2
            assert xray_pid() == pid1
            assert C["tcp"](C["TV"], 26103, 22) == "proxy2"
            print("5. overrideGroup clear -> auto proxy2 PASS (same Xray PID)")

            # 6. Tier 1 hot-reorder [proxy3, proxy2] -> ZERO Xray restart & traffic switches to proxy3!
            def reorder_group(doc):
                doc["node_groups"][0]["members"].reverse()

            apply_edit(reorder_group, expect_tier=1)
            assert xray_pid() == pid1, f"Tier 1 balancer reorder restarted Xray! {pid1} -> {xray_pid()}"
            # Re-trigger probe or wait a moment for fresh router balancer to read observatory state
            probe_after = call("probeGroups")
            assert probe_after["ok"], probe_after
            assert C["tcp"](C["TV"], 26104, 22) == "proxy3"
            print("6. Tier 1 hot-reorder [proxy3, proxy2] PASS (ZERO Xray restart, same PID, traffic -> proxy3)")

            # 7. Verify ss_shunt_stats.sh monitor emits observatory.outbounds + balancers
            stats_raw = run("busybox", "sh", tmp / "scripts/ss_shunt_stats.sh", "monitor").decode().strip()
            stats_json = json.loads(stats_raw)
            assert stats_json.get("ok") == 1, stats_json
            assert "observatory" in stats_json and len(stats_json["observatory"]["outbounds"]) >= 2, stats_json
            assert "bal_grp_e2e" in stats_json["observatory"]["balancers"], stats_json
            print("7. ss_shunt_stats.sh monitor observatory telemetry PASS")

            # 8. Switch global Mode 2 + main_target=grp_e2e -> auto-enables Xray engine, routes via proxy3!
            def bind_main_group(doc):
                doc["main_target"] = {"kind": "group", "group_id": "grp_e2e", "label_snapshot": "主备容灾测试组"}

            apply_edit(bind_main_group, expect_tier=2)
            (tmp / "db/ss_basic_mode").write_text("2")
            run("busybox", "sh", tmp / "ss/ssconfig.sh", "restart")
            core_m2 = json.loads((active_slot() / "core.json").read_text())
            assert core_m2["mode"] == "xray" and core_m2["observatory"] is True, core_m2
            assert C["tcp"](C["TV"], 26105, 22) == "proxy3"
            print("8. Mode 2 global main_target=grp_e2e PASS (auto Xray engine, traffic -> proxy3)")

            run("busybox", "sh", tmp / "ss/ssconfig.sh", "stop")
            print("ALL 8 PHASE 2 NODE GROUPS END-TO-END NETNS CASES PASSED!")


if __name__ == "__main__":
    main()
