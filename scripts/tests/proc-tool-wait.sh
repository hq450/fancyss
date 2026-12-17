#!/bin/sh
# Regression test for A3: proc-tool wait strict PID / start-time / listener / zombie / allow-fork / stable-ms.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
VER="$(tr -d '\r\n' < "$REPO_ROOT/tool/proc-tool/VERSION")"
PT="$REPO_ROOT/binaries/proc-tool/proc-tool-v${VER}-linux-x86_64"
[ -x "$PT" ] || { echo "Missing $PT" >&2; exit 1; }

python3 - "$PT" <<'PY'
import os, signal, socket, subprocess, sys, tempfile, time

pt = sys.argv[1]

def free_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p

# Create a tiny helper symlink so /proc/<pid>/comm is a unique name "fsspttest"
tmpdir = tempfile.mkdtemp(prefix="fss_pt_test_")
helper_bin = os.path.join(tmpdir, "fsspttest")
os.symlink(sys.executable, helper_bin)

def spawn_listener(port, hold_sec=10, tag="srv", delay_bind=0.0):
    code = f"""
import socket, time
time.sleep({delay_bind})
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", {port}))
s.listen(1)
time.sleep({hold_sec})
"""
    return subprocess.Popen([helper_bin, "-c", code, f"--tag={tag}"])

def spawn_exiter(delay_sec=0.05, exit_code=23):
    code = f"import sys, time; time.sleep({delay_sec}); sys.exit({exit_code})"
    return subprocess.Popen([helper_bin, "-c", code])

procs = []
try:
    port = free_port()
    old_srv = spawn_listener(port, hold_sec=20, tag="old")
    procs.append(old_srv)

    # Wait until old_srv is actually listening on port
    r = subprocess.run([pt, "wait", "--bin", "fsspttest", "--pid", str(old_srv.pid),
                        "--port", str(port), "--proto", "tcp", "--timeout-ms", "2000"],
                       capture_output=True, text=True)
    assert r.returncode == 0 and r.stdout.strip() == str(old_srv.pid), f"Case0 failed: rc={r.returncode} out={r.stdout}"

    # Case 1 (exact A3 repro): old_srv listening on port, wait with non-existent PID 99999999 -> MUST fail (rc=2)
    r = subprocess.run([pt, "wait", "--bin", "fsspttest", "--pid", "99999999",
                        "--port", str(port), "--proto", "tcp", "--timeout-ms", "200", "--report-conflicts"],
                       capture_output=True, text=True)
    assert r.returncode == 2, f"Case1 failed: expected rc=2, got rc={r.returncode} out={r.stdout} err={r.stderr}"
    assert f"CONFLICT {port} {old_srv.pid}" in r.stderr, f"Case1 missing conflict: {r.stderr}"

    # Case 2 (exact A3 repro): old_srv listening on port, wait with unrelated live PID (this python process) -> MUST timeout (rc=1)
    r = subprocess.run([pt, "wait", "--bin", "fsspttest", "--pid", str(os.getpid()),
                        "--port", str(port), "--proto", "tcp", "--timeout-ms", "150"],
                       capture_output=True, text=True)
    assert r.returncode == 1, f"Case2 failed: expected rc=1, got rc={r.returncode} out={r.stdout}"

    # Case 3: old_srv listening on port, new same-name process exits without binding -> MUST fail-fast (rc=2), NOT accept old_srv!
    bad_new = spawn_exiter(delay_sec=0.03, exit_code=23)
    procs.append(bad_new)
    r = subprocess.run([pt, "wait", "--bin", "fsspttest", "--pid", str(bad_new.pid),
                        "--port", str(port), "--proto", "tcp", "--timeout-ms", "1500", "--report-conflicts"],
                       capture_output=True, text=True)
    assert r.returncode == 2, f"Case3 failed: expected rc=2, got rc={r.returncode} out={r.stdout} err={r.stderr}"
    assert f"CONFLICT {port} {old_srv.pid}" in r.stderr, f"Case3 missing conflict: {r.stderr}"
    bad_new.wait()

    # Case 4: Same-name --match with wrong PID must NOT match old_srv!
    r = subprocess.run([pt, "wait", "--bin", "fsspttest", "--match", "--tag=old", "--pid", "99999999",
                        "--timeout-ms", "150"], capture_output=True, text=True)
    assert r.returncode == 2, f"Case4 failed: expected rc=2, got rc={r.returncode} out={r.stdout}"

    # Case 5: Zombie-only same-name process must NOT satisfy wait --bin (no port)
    zbin = os.path.join(tmpdir, "fsszmbtest")
    os.symlink(sys.executable, zbin)
    zproc = subprocess.Popen([zbin, "-c", "import sys; sys.exit(0)"])
    procs.append(zproc)
    time.sleep(0.08)  # zproc is now a zombie (unreaped by parent!)
    r = subprocess.run([pt, "wait", "--bin", "fsszmbtest", "--timeout-ms", "120"],
                       capture_output=True, text=True)
    assert r.returncode == 1, f"Case5 zombie failed: expected rc=1, got rc={r.returncode} out={r.stdout}"
    zproc.wait()

    # Case 6: --allow-fork daemonizing child with pre-existing old instance on another port
    port_old2 = free_port()
    port_new2 = free_port()
    fbin = os.path.join(tmpdir, "fssforktest")
    os.symlink(sys.executable, fbin)
    old_fork = subprocess.Popen([fbin, "-c", f"""
import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", {port_old2})); s.listen(1); time.sleep(15)
"""])
    procs.append(old_fork)
    time.sleep(0.15)  # ensure distinct starttime ticks between old_fork and new parent
    # Parent forks child that binds port_new2, then parent exits
    child_pid_file = os.path.join(tmpdir, "child.pid")
    fork_parent = subprocess.Popen([fbin, "-c", f"""
import os, socket, sys, time
pid = os.fork()
if pid > 0:
    with open({child_pid_file!r}, "w") as f:
        f.write(str(pid))
    time.sleep(0.05)
    os._exit(0)
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", {port_new2})); s.listen(1)
time.sleep(10)
"""])
    procs.append(fork_parent)
    r = subprocess.run([pt, "wait", "--bin", "fssforktest", "--pid", str(fork_parent.pid),
                        "--allow-fork", "--port", str(port_new2), "--proto", "tcp", "--timeout-ms", "2000"],
                       capture_output=True, text=True)
    assert r.returncode == 0, f"Case6 allow-fork failed: rc={r.returncode} out={r.stdout} err={r.stderr}"
    child_pid = int(open(child_pid_file).read().strip())
    assert r.stdout.strip() == str(child_pid), f"Case6 wrong pid: got={r.stdout.strip()} want={child_pid}"
    try:
        os.kill(child_pid, signal.SIGTERM)
    except OSError:
        pass

    # Case 7: --stable-ms catches short-lived listener that exits after 100ms
    port_short = free_port()
    short_srv = spawn_listener(port_short, hold_sec=0.12, tag="short")
    procs.append(short_srv)
    r = subprocess.run([pt, "wait", "--bin", "fsspttest", "--pid", str(short_srv.pid),
                        "--port", str(port_short), "--proto", "tcp", "--stable-ms", "350", "--timeout-ms", "2000"],
                       capture_output=True, text=True)
    assert r.returncode == 2, f"Case7 stable-ms failed: expected rc=2, got rc={r.returncode} out={r.stdout}"
    short_srv.wait()

    print("proc-tool-wait.sh passed all 7 A3 strict/zombie/fork/stable-ms checks.")
finally:
    for p in procs:
        try:
            p.terminate()
        except Exception:
            pass
    for p in procs:
        try:
            p.wait(timeout=1)
        except Exception:
            try:
                p.kill()
            except Exception:
                pass
    import shutil
    shutil.rmtree(tmpdir, ignore_errors=True)
PY
