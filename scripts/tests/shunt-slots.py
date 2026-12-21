#!/usr/bin/env python3
"""B10 slot lifecycle. Only runs in new Linux namespaces, with private locks."""
import argparse
import json
import os
from pathlib import Path
import runpy
import secrets
import select
import shutil
import subprocess as sp
import sys
import time
from contextlib import ExitStack

HERE = Path(__file__).resolve().parent
SRC = HERE.parents[1] / "fancyss/ss"
KIT = HERE / "fixtures/shunt-v2-b10"
POOL = set(range(3341, 3400))


def encode(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":")).encode()


def fixture():
    # Only dedicated devices. No default, fixed, management or DNS listeners.
    doc = runpy.run_path(str(HERE / "fixtures/shunt-v2-b06/matrix.py"))["request"]()
    p = doc["profiles"]
    tv, _, nas = p["devices"]
    nas.update(mode=7, port_slot=None)
    tv.update(port_slot=3341)
    p.update(devices=[tv, nas], default_acl_mode=0)
    assert all(c["ipv6_mode"] == "mac" for c in p["devices"])
    return doc


def allocator(binary):
    """Pure checks, also usable with a QEMU wrapper without scanning the host."""
    def plan(doc, ok=True):
        child = sp.run([binary, "shunt-plan", "--stdin"], input=encode(doc), timeout=15, capture_output=True)
        result = json.loads(child.stdout)
        assert child.returncode == int(not ok) and result["ok"] == ok
        return result

    doc = fixture()
    doc["slots"] = {"sleeping": 3341, "nas": 3399}
    doc["occupiedPorts"] = [53, 3333, 3334, 3335, 7913, 7914, 7933, 10085, 23456]
    p = plan(doc)
    slots = {s["deviceId"]: s["port"] for s in p["slots"]}
    assert slots == {"sleeping": 3341, "nas": 3399, "tv": 3342}
    assert any(w["code"] == "slot_reserved" and w["deviceId"] == "tv" for w in p["warnings"])
    doc["slots"] = slots
    doc["profiles"]["devices"].reverse()
    p = plan(doc)
    assert {s["deviceId"]: s["port"] for s in p["slots"]} == slots
    assert any(w["code"] == "slot_local" and w["deviceId"] == "tv" for w in p["warnings"])
    doc["profiles"]["default_acl_mode"] = "follow"
    assert any(e["code"] == "listener_busy" and e["used"] == 3333 for e in plan(doc, False)["errors"])
    doc["profiles"]["default_acl_mode"] = 0
    doc["profiles"]["devices"][0].update(mode=2, outbound_policy="pin_main")
    assert any(e["code"] == "listener_busy" and e["used"] == 3335 for e in plan(doc, False)["errors"])
    return dict(retained=slots, blockedFixed=[3333, 3335])


class Worker:
    """The test process controls its own sockets. Never signal a supplied PID."""
    def __init__(self, cmd):
        self.p = sp.Popen(cmd, stdin=sp.PIPE, stdout=sp.PIPE, bufsize=0)
        self.identity = self.line()
        pid, start = self.identity.split()
        assert int(pid) > 1 and int(start) > 0
        self.pid = int(pid)
        self.start = start.decode()

    def line(self):
        assert select.select([self.p.stdout], [], [], 15)[0], "fixture timeout"
        data = self.p.stdout.readline()
        assert data, "fixture unexpectedly exited"
        return data

    def send(self, line):
        self.p.stdin.write(line.encode() + b"\n")
        assert self.line() == b"ok\n"

    def bind(self, *pairs):
        self.send(" ".join(proto + ":" + str(p) for proto, p in pairs))

    def close(self):
        self.p.stdin.close()
        self.p.stdout.close()
        assert self.p.wait(timeout=8) == 0


class Local:
    def __init__(self, root, args):
        self.root = root
        locks = root / "locks"
        locks.mkdir()
        for name in ("fancyss", "fancyss-online-update", "koolss", "fss_shunt_hot_reload"):
            (locks / (name + ".lock")).touch()
        code = (SRC / "ss_shunt_trial.sh").read_text().replace("/var/lock/", str(locks) + "/")
        code = code.replace("/koolshare/bin", str(root)).replace("/koolshare/ss/", str(root) + "/")
        assert "/var/lock/" not in code and "/koolshare/" not in code
        (root / "trial.sh").write_text(code)
        shutil.copyfile(SRC / "ss_shunt_slots.sh", root / "ss_shunt_slots.sh")
        for path, name in ((args.node, "node-tool"), (args.proc, "proc-tool"),
                           (args.helper, "slot-holder"), (args.helper, "occupier")):
            shutil.copyfile(path, root / name)
            (root / name).chmod(0o700)
        (root / "netstat").write_text("#!/bin/sh\necho netstat >>calls; exit 1\n")
        (root / "netstat").chmod(0o700)

    def worker(self, name):
        return Worker([self.root / name])

    def put(self, name, data):
        (self.root / name).write_bytes(data)

    def read(self, name):
        path = self.root / name
        return path.read_bytes() if path.exists() else b""

    def cli(self, action, rc=0, note=""):
        child = sp.run(["busybox", "ash", "trial.sh", "slots-" + action, self.root], cwd=self.root,
                       env={"FSS_SHUNT_TRIAL": "1"}, timeout=20, capture_output=True)
        assert child.returncode == rc and note.encode() in child.stdout + child.stderr, (
            action, child.returncode, child.stderr[:300], child.stdout[:180])
        return child.stdout


def exercise(box):
    results = {}
    ledger = "port_slots.json"
    doc = fixture()
    cards = doc["profiles"]["devices"]
    tv, nas = cards
    with ExitStack() as stack:
        owner = box.worker("slot-holder")
        stack.callback(owner.close)
        other = box.worker("occupier")
        stack.callback(other.close)
        box.put("worker.pid", owner.identity)

        def scan():
            data = json.loads(box.cli("status"))
            return data, [r for r in data["rows"] if r["port"] in POOL]

        def plan():
            before = box.read(ledger)
            box.put("request.json", encode(doc))
            body = box.cli("plan")
            parsed = json.loads(body)
            assert parsed["plan"]["ok"] and box.read(ledger) == before
            box.put("candidate.json", body)
            return parsed["plan"]

        def apply(name, expected, unchanged=False):
            proposal = plan()
            selected = {r["deviceId"]: r["port"] for r in proposal["slots"] if r["active"]}
            assert selected == expected, (name, selected)
            assert all(p in POOL for p in selected.values())
            listeners = proposal["listeners"]
            assert {r["inboundTag"]: r["port"] for r in listeners} == {"in_" + k: v for k, v in expected.items()}
            desired = [(proto, p) for p in selected.values() for proto in ("tcp4", "udp4", "tcp6", "udp6")]
            owner.bind(*desired)
            box.cli("commit", note="unchanged" if unchanged else "committed")
            state = json.loads(box.read(ledger))
            assert all(state["slots"][k] == v for k, v in expected.items())
            data, rows = scan()
            assert data["ownerValid"]
            assert sorted((r["proto"], r["port"]) for r in rows if r["owned"]) == sorted(desired)
            assert all(r["pid"] == owner.pid and r["start"] == owner.start for r in rows if r["owned"])
            results[name] = dict(assigned=state["slots"], active=selected, retired=state["retired"],
                                 warnings=[w["code"] for w in proposal["warnings"] if w["code"].startswith("slot_")])
            return {r["inode"] for r in rows if r["owned"]}

        data, rows = scan()
        assert data["ownerValid"] and not rows and not data["draining"], "requires an unused test pool"
        base = {"tv": 3341, "nas": 3342}
        # No ledger until all expected address families and protocols exist.
        plan()
        for incomplete in (("tcp4",), ("udp4",), ("tcp6w", "udp6w")):
            owner.bind(*[(proto, port) for proto in incomplete for port in base.values()])
            box.cli("commit", 75, "listener_mismatch")
            assert not box.read(ledger)
        owner.bind()
        first = apply("initial", base)
        valid = box.read(ledger)
        for bad in (valid + valid, b'{"retired":[3341],"slots":{"tv":3341},"version":1}\n'):
            box.put(ledger, bad)
            box.cli("reap", 65, "invalid_slots")
            assert box.read(ledger) == bad
        box.put(ledger, valid)
        cards.reverse()
        assert first == apply("reorder", base, True)
        nas["name"] = "renamed"
        assert first == apply("rename", base, True)
        nas["enabled"] = False
        kept = apply("pause-other", {"tv": 3341}, True)
        assert kept < first and len(kept) == 4
        assert results["pause-other"]["assigned"] == base
        nas["enabled"] = True
        apply("resume-other", base, True)
        # A main-mode switch deactivates all dedicated cards without
        # reallocating any of the saved slots.
        doc["mainMode"] = 2
        apply("dormant", {}, True)
        doc["mainMode"] = 7
        apply("wake", base, True)
        tv["enabled"] = False
        apply("pause", {"nas": 3342}, True)
        tv["enabled"] = True
        candidate = plan()
        assert not any(w["code"] == "slot_reassigned" for w in candidate["warnings"])
        previous = box.read(ledger)
        box.cli("commit", 75, "listener_mismatch")
        # Race: another process binds the port after preview, before readiness.
        other.bind(("tcp4", 3341))
        box.cli("commit", 75, "stale_candidate")
        assert box.read(ledger) == previous
        old = 3341
        occupied = []
        for proto, target in (("tcp4", 3343), ("udp4", 3344), ("tcp6w", 3345), ("udp6w", 3346)):
            occupied.append((proto, old))
            other.bind(*occupied)
            rows = [r for r in scan()[1] if r["port"] == old]
            assert len(rows) == 1
            seen = rows[0]
            assert seen["proto"] == proto[:4] and seen["wildcard"] == proto.endswith("w")
            assert seen["pid"] == other.pid and seen["start"] == other.start and not seen["owned"]
            assignment = {"tv": target, "nas": 3342}
            apply(proto, assignment)
            assert "slot_reassigned" in results[proto]["warnings"]
            other.send("ping")
            assert any(r["inode"] == seen["inode"] and not r["owned"] for r in scan()[1])
            box.cli("reap")
            assert old in json.loads(box.read(ledger))["retired"]
            # The original profile still contains 3341. A committed remap wins.
            apply(proto + "-repeat", assignment, True)
            tv["enabled"] = False
            apply(proto + "-paused", {"nas": 3342}, True)
            tv["enabled"] = True
            old = target
        other.bind()
        apply("resume-moved", {"tv": 3346, "nas": 3342}, True)
        box.cli("reap")
        assert json.loads(box.read(ledger))["retired"] == []
        # Same PID, live sockets, stale /proc start time and wrong executable.
        saved = box.read(ledger)
        plan()
        for why, identity in (("start", f"{owner.pid} {int(owner.start)-1}\n".encode()), ("exe", other.identity)):
            box.put("worker.pid", identity)
            data, rows = scan()
            assert not data["ownerValid"] and not any(r["owned"] for r in rows)
            assert data["ownerStatus"] == why + "_mismatch"
            box.cli("commit", 75, "owner_" + why + "_mismatch")
            assert box.read(ledger) == saved
            owner.send("ping")
            other.send("ping")
            results["reject-" + why] = True
        box.put("worker.pid", owner.identity)
        # Retire a deleted device with an accepted TCP connection still open.
        owner.send("connect 3346")
        cards.remove(tv)
        apply("delete", {"nas": 3342})
        owner.send("ping")
        assert 3346 in scan()[0]["draining"]
        box.cli("reap")
        assert 3346 in json.loads(box.read(ledger))["retired"]
        owner.send("drain")
        for _ in range(20):
            if 3346 not in scan()[0]["draining"]:
                break
            time.sleep(.1)
        box.cli("reap")
        assert not json.loads(box.read(ledger))["retired"]
        tv["port_slot"] = 3346
        cards.append(tv)
        apply("after-drain", {"tv": 3346, "nas": 3342})
        # Real one-protocol binds on every port. No simulated occupiedPorts.
        tv["enabled"] = nas["enabled"] = False
        apply("pause-all", {}, True)
        other.bind(*[("udp4", p) for p in sorted(POOL)])
        tv["enabled"] = True
        box.put("request.json", encode(doc))
        saved = box.read(ledger)
        blocked = json.loads(box.cli("plan", 65, "blocked"))
        assert json.loads(box.cli("commit", 65, "blocked")) == blocked
        err, = [e for e in blocked["errors"] if e["code"] == "slot_exhausted"]
        assert err["deviceId"] == "tv" and err["used"] == err["limit"] == 59
        assert not blocked["ok"] and box.read(ledger) == saved
        assert len([r for r in scan()[1] if r["pid"] == other.pid]) == 59
        results["exhausted"] = err
        other.send("ping")
        other.bind()
        nas["enabled"] = True
        apply("restore", {"tv": 3346, "nas": 3342}, True)
        owner.bind()
    return results


def namespace_probe(args):
    # The same numeric PID in two new PID namespaces, same executable,
    # different launch ticks. No writes to ns_last_pid or host sysctls.
    worker = Worker([args.helper])
    try:
        worker.bind(("tcp4", 3341))
        expected = os.environ.get("EXPECTED_TICKS", worker.start)
        command = [args.proc, "slot-scan", "--owner", str(worker.pid), expected, args.helper]
        data = json.loads(sp.check_output(command))
        assert len(data["rows"]) == 1 and data["rows"][0]["owned"] == (expected == worker.start)
        assert data["ownerStatus"] == ("verified" if expected == worker.start else "start_mismatch")
        print(worker.pid, worker.start)
    finally:
        worker.close()


def main():
    p = argparse.ArgumentParser()
    for name in ("node", "proc", "helper"):
        p.add_argument(name, type=lambda s: Path(s).resolve(strict=True))
    args = p.parse_args()
    if not __debug__:
        raise SystemExit("assertions required")
    if not os.environ.get("B10_NAMESPACE"):
        prefix = ["unshare", "-Urnpf", "--mount-proc", sys.executable, "-BS", __file__, *sys.argv[1:]]
        env = dict(os.environ, B10_NAMESPACE="pid")
        pid, ticks = sp.check_output(prefix, env=env).decode().split()
        time.sleep(.1)
        other, second = sp.check_output(prefix, env=dict(env, EXPECTED_TICKS=ticks)).decode().split()
        assert pid == other and ticks != second
        os.execvpe("unshare", prefix, dict(env, B10_NAMESPACE="test"))
    assert os.getpid() == 1
    sp.run(["ip", "link", "set", "lo", "up"], check=True)
    if os.environ["B10_NAMESPACE"] == "pid":
        namespace_probe(args)
        return
    root = Path("/tmp/fss-trial." + secrets.token_hex(8))
    root.mkdir(mode=0o700)
    try:
        allocation = allocator(args.node)
        results = exercise(Local(root, args))
        assert not (root / "calls").exists()
        print(json.dumps(dict(cases=results, allocation=allocation, pidNamespaceReuse=True, netstatCalls=0), indent=2))
    finally:
        shutil.rmtree(root)


if __name__ == "__main__":
    main()
