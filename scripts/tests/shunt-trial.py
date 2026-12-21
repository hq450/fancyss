#!/usr/bin/env python3
"""B09. Run with python3 -BS scripts/tests/shunt-trial.py /path/to/node-tool.
Fresh network namespace, private filesystem paths, real flock, mock ipset.
"""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import runpy
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SRC = ROOT / "fancyss/ss/ss_shunt_trial.sh"
LOCKS = ("fancyss.lock", "fancyss-online-update.lock", "koolss.lock", "fss_shunt_hot_reload.lock")
ID = "2d3cb07efedc091a"
SET = "fsv2_" + ID
MATRIX = runpy.run_path(str(HERE / "fixtures/shunt-v2-b06/matrix.py"))
# Each simulated resource has the same text representation as ipset save.
MOCK = r"""#!/bin/sh
set -eu
echo "$*" >>"$WORK/actions"
case "$1" in
list)
    [ "$2" = -n ] && [ "$FAULT" != list ] || exit 1
    ls "$WORK/sets"
    exit ;;
esac
[ "$2" = "$EXPECTED" ] || { echo wrong-target >>"$WORK/forbidden"; exit 2; }
item=$WORK/sets/$2
case "$1" in
create)
    [ "$FAULT" != create ] || exit 1
    if [ "$FAULT" = race ]; then echo foreign >"$item"; exit 1; fi
    set -C
    echo "$*" >"$item"
    ;;
add)
    [ "$FAULT" != add ] || exit 1
    echo "$*" >>"$item"
    if [ "$FAULT" = pause ]; then
        touch "$WORK/entered"
        while [ ! -e "$WORK/release" ]; do sleep 0.02; done
    fi ;;
save) [ "$FAULT" != save ] && cat "$item" ;;
destroy) [ "$FAULT" != destroy ] && rm "$item" ;;
*) echo unexpected >>"$WORK/forbidden"; exit 1 ;;
esac
"""


def script(path, text):
    path.write_text(text)
    path.chmod(0o700)


def snapshot(paths):
    return [(p.stat().st_ino, p.stat().st_mtime_ns, hashlib.sha256(p.read_bytes()).hexdigest()) for p in paths]


def suite(work, binary):
    trial = work / ("fss-trial." + ID)
    pending = trial / "pending"
    tools, locks, sets = (work / name for name in ("bin", "locks", "sets"))
    for path in (trial, tools, locks, sets):
        path.mkdir(mode=0o700)
    paths = [locks / lock for lock in LOCKS]
    sentinels = paths + [sets / "black_list", sets / "foreign", work / "dns", work / "xray", work / "dbus"]
    for i, path in enumerate(sentinels):
        path.write_text("old-" + str(i))
    initial = snapshot(sentinels)
    installed = work / "trial.sh"
    # No runtime option to change lock locations or inject commands on a router.
    code = SRC.read_text().replace("/tmp/fss-trial.", str(work) + "/fss-trial.")
    code = code.replace("/var/lock/", str(locks) + "/").replace("/koolshare/bin", str(tools))
    code = code.replace("/koolshare/ss/", str(work / "ss") + "/")
    assert "/var/lock/" not in code and "/koolshare/" not in code
    script(installed, code)
    script(tools / "ipset", MOCK)
    script(tools / "flock", '#!/bin/sh\necho "$2" >>"$WORK/locks.log"\nexec ' + shutil.which("flock") + ' "$@"\n')
    for cmd in ("dbus", "nvram", "iptables", "ip6tables", "service", "killall", "xray", "dnsmasq", "ip", "curl"):
        script(tools / cmd, '#!/bin/sh\necho "$0" >>"$WORK/forbidden"; exit 1\n')
    copy = trial / "node-tool"
    request = trial / "request.json"
    request.write_text(json.dumps(MATRIX["request"]()))
    marker = sets / SET
    order = work / "locks.log"
    checks = []

    def run(action, status, message, fault="", root=trial, enabled="1", extra=None, wait=True):
        env = dict(PATH="/usr/bin:/bin", WORK=str(work), EXPECTED=SET, FAULT=fault, FSS_SHUNT_TRIAL=enabled)
        env.update(extra or {})
        proc = subprocess.Popen(["busybox", "ash", installed, action, root], env=env, cwd=work,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
        if not wait:
            return proc
        output = proc.communicate(timeout=15)[0].decode()
        assert proc.returncode == status and "trial: " + message in output, (action, fault, output, proc.returncode)
        checks.append([action, status, message, fault])
        assert not (work / "forbidden").exists()
        return output

    def free():
        for path in [trial] + paths:
            fd = os.open(path, os.O_RDONLY)
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            finally:
                os.close(fd)

    def clean():
        assert not pending.exists() and not marker.exists()
        assert snapshot(sentinels) == initial
        free()

    run("stage", 0, "disabled", enabled="0")
    run("stage", 0, "legacy")
    script(copy, "#!/bin/sh\necho old\n")
    run("stage", 0, "legacy")
    script(copy, '#!/bin/sh\ncase "$1" in --help) echo "node-tool shunt-plan [--stdin]" ;; *) echo "{}" ;; esac\n')
    run("stage", 1, "rejected")
    shutil.copyfile(binary, copy)
    copy.chmod(0o700)
    run("stage", 64, "directory", root=trial / "..")
    link = work / ("fss-trial." + "1" * 16)
    link.symlink_to(trial)
    run("stage", 64, "directory", root=link)
    trial.chmod(0o755)
    run("stage", 64, "directory")
    trial.chmod(0o700)
    run("apply", 64, "usage")
    for key in ("FSS_CONFIG_FORM_LOCK", "FSS_RULE_APPLY"):
        run("stage", 75, "nested", extra={key: "1"})
    before = snapshot([request, copy])
    run("check", 0, "checked")
    run("recover", 0, "clean")
    assert before == snapshot([request, copy]) and not (work / "actions").exists()
    clean()
    request.write_text("{}")
    run("stage", 1, "rejected")
    request.write_text(json.dumps(MATRIX["request"]()))
    full = ["5", "6", "7", "8", "9"]
    for i, path in enumerate(paths):
        order.write_text("")
        with path.open() as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            run("stage", 75, "busy: " + path.name)
            assert not (work / "actions").exists()
        assert order.read_text().split() == full[:i+2]
        clean()
    paths[1].rename(locks / "hold")
    run("stage", 75, "missing or unsafe lock")
    (locks / "hold").rename(paths[1])
    marker.write_text("existing")
    run("stage", 75, "set busy")
    assert marker.read_text() == "existing"
    marker.unlink()
    run("stage", 75, "set busy", "list")
    run("stage", 1, "create", "create")
    clean()
    run("stage", 70, "recovery_required", "race")
    assert marker.read_bytes() == b"foreign\n"
    run("recover", 70, "recovery_required")
    marker.unlink()
    run("recover", 0, "recovered")
    clean()
    run("stage", 1, "rolled_back", "add")
    clean()
    order.write_text("")
    run("abort", 1, "rolled_back")
    assert order.read_text().split() == full
    clean()
    run("stage", 70, "recovery_required", "save")
    assert marker.exists()
    run("recover", 0, "recovered")
    clean()
    run("stage", 0, "staged")
    free()
    assert json.loads((pending / "plan").read_text())["routingCompiled"]
    run("stage", 75, "pending")
    run("recover", 70, "recovery_required", "list")
    run("recover", 70, "recovery_required", "destroy")
    assert marker.exists()
    data = marker.read_bytes()
    for foreign in (b"foreign", data + b"add " + SET.encode() + b" 192.0.2.222\n", data.splitlines()[0]):
        marker.write_bytes(foreign)
        run("recover", 70, "recovery_required")
        assert marker.read_bytes() == foreign
    marker.write_bytes(data)
    claim = pending / "created"
    proof = claim.read_bytes()
    claim.write_text("foreign")
    run("recover", 70, "recovery_required")
    assert marker.read_bytes() == data
    claim.write_bytes(proof)
    claim.unlink()
    claim.symlink_to(sentinels[-1])
    run("recover", 70, "recovery_required")
    claim.unlink()
    claim.write_bytes(proof)
    with paths[2].open() as other:
        fcntl.flock(other, fcntl.LOCK_EX)
        run("recover", 75, "busy: koolss.lock")
    assert marker.read_bytes() == data
    copy.rename(work / "absent")
    run("recover", 0, "recovered")
    run("recover", 0, "clean")
    (work / "absent").rename(copy)
    clean()
    for sig in (signal.SIGTERM, signal.SIGKILL):
        proc = run("stage", None, None, "pause", wait=False)
        try:
            for _ in range(250):
                if (work / "entered").exists():
                    break
                time.sleep(0.02)
            assert (work / "entered").exists() and marker.exists()
            run("recover", 75, "busy:")
            for path in paths:
                with path.open() as lock:
                    try:
                        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    except BlockingIOError:
                        continue
                    raise AssertionError("lock not held " + path.name)
            proc.send_signal(sig)
            (work / "release").touch()
            out = proc.communicate(timeout=5)[0]
            if sig == signal.SIGTERM:
                assert proc.returncode == 143 and b"rolled_back" in out, out
            else:
                assert proc.returncode == -9 and marker.exists()
                # The mock command inherited the descriptors only until it returned.
                for _ in range(100):
                    try:
                        free()
                        break
                    except BlockingIOError:
                        time.sleep(0.02)
                run("recover", 0, "recovered")
            clean()
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
            for name in ("entered", "release"):
                (work / name).unlink(missing_ok=True)
    return dict(calls=len(checks), checks=checks, locks=LOCKS, stages=["abort", "SIGTERM", "SIGKILL"],
                sentinelsUnchanged=True, realFlock=True, namespace="network-offline")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    if sys.flags.optimize:
        raise SystemExit("assertions required")
    if os.environ.get("B09_NETNS") != "1":
        os.environ["B09_NETNS"] = "1"
        os.execvp("unshare", ["unshare", "-Urn", sys.executable, "-BS", __file__, *sys.argv[1:]])
    assert not Path("/proc/net/route").read_text().splitlines()[1:]
    with tempfile.TemporaryDirectory(prefix="fss-b09-", dir="/tmp") as tmp:
        print(json.dumps(suite(Path(tmp), args.binary.resolve(strict=True)), indent=2))
