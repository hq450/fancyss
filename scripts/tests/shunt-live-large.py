#!/usr/bin/env python3
"""Ubuntu user+network namespaces, real bridge apply and a quota-limited private tmpfs.
Usage: python3 -uBS shunt-live-large.py NODE_TOOL BIN_DIR ANYSERVER
"""
import ipaddress
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess as sp
import sys
import threading
import time

S = runpy.run_path(str(Path(__file__).with_name("shunt-live-static.py")))
H, C, D, V4, V6, run = (S[k] for k in ("H", "C", "D", "V4", "V6", "run"))
LEVELS = (256, 1024, 4096, 8192, 16384)


def payload(n, variant, v4=V4, v6=V6):
    """All addresses other than the two sentinels are benchmark/documentation space."""
    names = ["domain:%s%05d.load.test" % (variant, i) for i in range(n)]
    seq = range(1, n//2)
    ipv4 = [v4] + ["%s/%d" % (ipaddress.IPv4Address(0xc6120000 + i*4), 30) for i in seq]
    ipv6 = [v6] + ["2001:db8:abcd:%x::/64" % i for i in seq]
    return names, ipv4, ipv6


def sample(tmp, path, op, n, callback):
    stop = threading.Event()
    mem = []
    pages = os.sysconf("SC_PAGE_SIZE")//1024
    shared = path.stat().st_dev == (tmp/"jobs").stat().st_dev

    def measure():
        while not stop.is_set():
            fs = os.statvfs(path)
            rss = 0
            for p in Path("/proc").glob("[0-9]*/statm"):
                try:
                    cwd = os.readlink(p.parent/"cwd")
                    if cwd == str(path) or cwd.startswith((str(tmp/"jobs")+"/", str(tmp/"host")+"/", str(tmp/"configs")+"/")):
                        rss += int(p.read_text().split()[1])*pages
                except (FileNotFoundError, ProcessLookupError, PermissionError):
                    pass
            jobs = os.statvfs(tmp/"jobs")
            mem.append((rss, (fs.f_blocks-fs.f_bfree)*fs.f_frsize//1024,
                        0 if shared else (jobs.f_blocks-jobs.f_bfree)*jobs.f_frsize//1024))
            stop.wait(.02)

    reader = threading.Thread(target=measure)
    reader.start()
    while not mem:
        if not reader.is_alive():
            raise RuntimeError("measurement failed")
        time.sleep(.001)
    start = time.monotonic()
    try:
        result = callback()
    finally:
        stop.set()
        reader.join()
    print("SAMPLE", json.dumps(dict(op=op, n=n, ms=round((time.monotonic()-start)*1000),
                                    count=len(mem), shared=shared, rssKiB=max(m[0] for m in mem), usedKiB=max(m[1] for m in mem),
                                    baseKiB=mem[0][1], jobKiB=max(m[2] for m in mem)-mem[0][2],
                                    totalKiB=max(m[1]+m[2] for m in mem)-mem[0][2], status=result.get("status"),
                                    execution=result.get("execution"), hostMs=result.get("elapsedMs"))))
    return result


def exercise(tmp, dual):
    S["prepare"](tmp, dual)
    (tmp/"bin/ipset").unlink()
    (tmp/"host").mkdir()
    root = tmp/"host"
    run("mount", "-t", "tmpfs", "-o", "size=128m,mode=0700", "tmpfs", root)
    run("mount", "-t", "tmpfs", "-o", "size=256m,mode=0700", "tmpfs", tmp/"jobs")
    # Exercise the external-applet path even on hosts with builtin printf.
    txn = tmp/"scripts/ss_shunt_transaction.sh"
    txn.write_text(txn.read_text().replace("printf ", "/usr/bin/printf "))
    p = tmp/"ss/ss_shunt_live.sh"
    script = p.read_text().replace("live_publish() (", """live_publish() (
	if [ "$1" = "$stage" ] && [ -e "$root/late" ];then
		mv "$root/late" "$root/tight" || exit 1
		used=$(df -Pk "$root"|awk 'NR==2 {print $3}')
		/usr/bin/mount -t tmpfs -o remount,nodev,nosuid,size=$((used+24))k tmpfs "$root" || exit 1
		df -Pk "$root" >"$root/tight" || exit 1
	fi""")
    p.write_text(script)
    try:
        matrix(tmp, root, dual)
    finally:
        run("umount", tmp/"jobs")
        run("umount", root)


def matrix(tmp, root, dual):
    call = H["bridge_caller"](tmp)
    H["automatic_start"](tmp, call)

    def apply(n, variant, op):
        view = call("loadProfiles")
        doc = view["profiles"]
        doc["default_gate"].update(ingress_mode="on_demand", ports="all")
        rule = C["B"]["rule"]
        rows = [rule("pin", 3, domains=["domain:pin.test"])]
        if n:
            names, v4, v6 = payload(n, variant)
            if op != "normal":
                v4[0], v6[0] = "198.51.100.128/29", "2001:db8:15:2::130/124"
            rows.append(rule("large", 3, domains=names, addresses=v4+v6))
        doc["remaining_xray"].update(default_target=dict(kind="direct"), rules=rows)
        request = dict(baseRev=view["savedRev"], profiles=doc)
        plan = call("planChanges", **request)
        assert plan["ok"], str(plan.get("errors"))[:150]
        request.update(planId=plan["planId"], candidateDigest=plan["candidateDigest"])
        body = json.dumps(dict(method="applyChanges", requestId="large", **request), separators=(",", ":")).encode()
        sp.run([tmp/"bin/node-tool", "shunt-request", "--stdin"], input=body, check=True, stdout=sp.DEVNULL)
        if op in ("late", "shrink"):
            (root/"late").touch()
        if op == "health":
            (tmp/"reject-once").touch()
            os.environ["FSS_VERIFY_FULL_PROBE"] = "1"
        try:
            return sample(tmp, root, op, n, lambda: call("applyChanges", **request))
        finally:
            if op == "health":
                os.environ.pop("FSS_VERIFY_FULL_PROBE", None)

    assert apply(0, "boot", "boot")["ok"]
    live = root/(root/"active").read_text().strip()
    initial = (live/"core.worker").read_bytes()
    meta = json.loads((live/"dual/dual.json").read_bytes())
    assert (meta["v6"] is not None) == dual
    families = [(meta["v4"]["sets"]["shunt_od_static"], 1)]
    if dual:
        families.append((meta["v6"]["sets"]["shunt_od_static6"], 2))

    def check(n, idx, rev):
        assert (live/"core.worker").read_bytes() == initial
        assert not (root/"change").exists() and b"FL_" not in run("ipset", "list", "-n")
        assert not (tmp/"configs/fancyss/shunt-ledger/txn.json").exists()
        for key, i in families:
            ips = run("ipset", "save", key).decode().splitlines()
            got = set(str(ipaddress.ip_network(row.split()[2])) for row in ips if row.startswith("add "))
            assert got == set(payload(n, "a")[i]), (key, len(got))
        actual = [C["tcp"](src, 36400+idx*10+j, 22) for j, src in enumerate([C["TV"], *D["V6"]])]
        assert actual == ["proxy3", *(["proxy3"]*2 if dual else ["direct"]*2)], actual
        assert call("loadProfiles")["appliedRev"] == rev
        print("CHECK", n, idx, rev, actual)

    def digest():
        return (live/"files.md5").read_bytes()

    held = None
    ticks = 0

    def drain():
        nonlocal ticks
        for line in held.stdout:
            if not line.startswith(b"proxy3 "):
                break
            ticks += 1

    def beat():
        before = ticks
        for _ in range(100):
            if held.poll() is None and ticks > before:
                return
            time.sleep(.02)
        raise AssertionError("hold stream failed")

    try:
        for i, n in enumerate(LEVELS):
            res = apply(n, "a", "normal")
            assert res["ok"] and res["tier"] == 3
            rev = res["appliedRev"]
            if held is None:
                held = sp.Popen([*C["CLIENT"], "curl", "-qsSN", "--noproxy", "*", "--max-time", "540",
                                 "http://198.51.100.99:38080/hold"], stdout=sp.PIPE, bufsize=0)
                threading.Thread(target=drain, daemon=True).start()
            beat()
            check(n, 5*i, rev)
            old = digest()
            bad = apply(n, "b", "health")
            assert bad["status"] == "failed_rolled_back" and not (tmp/"reject-once").exists()
            assert bad["appliedRev"] == rev < bad["savedRev"] and old == digest()
            check(n, 5*i+1, rev)
            beat()
            if n in (1024, 8192):
                for off, (op, free) in enumerate((("early", 224), ("prepare", 1536), ("late", None))):
                    try:
                        if free:
                            fs = os.statvfs(root)
                            limit = (fs.f_blocks-fs.f_bfree)*fs.f_frsize//1024+free
                            run("mount", "-t", "tmpfs", "-o", "remount,nodev,nosuid,size=%dk" % limit, "tmpfs", root)
                        result = apply(n, "cde"[off], op)
                        if op == "late":
                            assert (root/"tight").read_text().strip().splitlines()[-1].split()[3] == "24"
                            assert result["execution"][-1]["step"] == "routing"
                        if op == "early":
                            assert result["status"] == "failed" and "空间不足" in result["message"]
                        else:
                            assert result["status"] == "failed_rolled_back"
                        assert result["appliedRev"] == rev < result["savedRev"] and digest() == old
                        check(n, 5*i+2+off, rev)
                        beat()
                    finally:
                        run("mount", "-t", "tmpfs", "-o", "remount,nodev,nosuid,size=128m", "tmpfs", root)
            if n == 4096:
                # The firmware normally keeps both jobs and the runtime on
                # /tmp. Force publication to fill that shared filesystem
                # while replacing a large generation with a tiny candidate.
                (root/"ops").mkdir()
                run("mount", "--bind", root/"ops", tmp/"jobs")
                try:
                    result = apply(4, "small", "shrink")
                    assert result["status"] == "failed_rolled_back"
                    assert result["appliedRev"] == rev < result["savedRev"] and digest() == old
                    assert result["execution"][-1]["step"] == "routing"
                    check(n, 5*i+2, rev)
                    beat()
                finally:
                    run("mount", "-t", "tmpfs", "-o", "remount,nodev,nosuid,size=128m", "tmpfs", root)
                    run("umount", tmp/"jobs")
                    shutil.rmtree(root/"ops")
            for job in (tmp/"jobs").iterdir():
                shutil.rmtree(job)
    finally:
        if held:
            held.terminate()
            held.wait(timeout=5)
            print("STREAM", ticks)
        run("busybox", "sh", tmp/"ss/ssconfig.sh", "stop")


if __name__ == "__main__":
    if os.getpid() != 1 or os.environ.get("FSS_STATIC_NS") not in ("dual", "degraded"):
        for m in ("dual", "degraded"):
            sp.run(["unshare", "-Urnpf", "--mount-proc", sys.executable, "-uBS", *sys.argv],
                   env=dict(os.environ, FSS_STATIC_NS=m), check=True, timeout=600)
    else:
        S["main"](exercise)
