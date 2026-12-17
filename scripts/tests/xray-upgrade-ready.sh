#!/bin/sh
# Regression test for A4: online Xray core upgrade must verify port binding + short-term
# stability via proc-tool v0.1.4 and roll back cleanly on both foreground and perp modes.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
SS_XRAY="$REPO_ROOT/fancyss/scripts/ss_xray.sh"
PT_VER="$(tr -d '\r\n' < "$REPO_ROOT/tool/proc-tool/VERSION")"
PT="$REPO_ROOT/binaries/proc-tool/proc-tool-v${PT_VER}-linux-x86_64"

sh -n "$SS_XRAY"
if command -v busybox >/dev/null 2>&1; then
	busybox sh -n "$SS_XRAY"
fi
[ -x "$PT" ] || { echo "Missing $PT" >&2; exit 1; }

python3 - "$REPO_ROOT" "$PT" <<'PY'
import hashlib, os, shutil, signal, socket, subprocess, sys, tempfile, time

repo = sys.argv[1]
pt = sys.argv[2]

def free_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p

# Build a tiny C binary named "xray" so /proc/<pid>/comm is genuinely "xray"
# and behavior is driven by an embedded marker string + port in config JSON.
c_src = r'''
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <arpa/inet.h>
#include <sys/socket.h>

static volatile sig_atomic_t stop = 0;
static void on_sig(int s) { (void)s; stop = 1; }

int main(int argc, char **argv) {
    const char *mode = MODE_STR;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-test") == 0) return 0;
        if (strcmp(argv[i], "version") == 0) {
            printf("Xray %s\n", VER_STR);
            return 0;
        }
    }
    if (strcmp(mode, "crash_nolisten") == 0) {
        usleep(200000);
        return 23;
    }
    int port = LISTEN_PORT;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return 24;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = htons((unsigned short)port);
    if (bind(fd, (struct sockaddr *)&sa, sizeof(sa)) < 0) { close(fd); return 25; }
    if (listen(fd, 8) < 0) { close(fd); return 26; }
    if (strcmp(mode, "crash_after_bind") == 0) {
        usleep(120000);
        close(fd);
        return 27;
    }
    signal(SIGTERM, on_sig);
    signal(SIGINT, on_sig);
    while (!stop) usleep(50000);
    close(fd);
    return 0;
}
'''

tmpdir = tempfile.mkdtemp(prefix="fss_a4_")
spawned_pids = []
try:
    def compile_fake_xray(out_path, mode, ver, port):
        src = os.path.join(tmpdir, f"fake_{mode}.c")
        with open(src, "w") as f:
            f.write(c_src)
        subprocess.run(
            ["cc", "-O2", f'-DMODE_STR="{mode}"', f'-DVER_STR="{ver}"', f"-DLISTEN_PORT={port}", src, "-o", out_path],
            check=True
        )
        return hashlib.sha256(open(out_path, "rb").read()).hexdigest()

    def run_upgrade_scenario(name, cand_mode, supervised):
        port = free_port()
        sdir = os.path.join(tmpdir, name)
        os.makedirs(os.path.join(sdir, "bin"), exist_ok=True)
        os.makedirs(os.path.join(sdir, "ss"), exist_ok=True)
        os.makedirs(os.path.join(sdir, "work"), exist_ok=True)
        if supervised:
            os.makedirs(os.path.join(sdir, "perp/xray"), exist_ok=True)
            open(os.path.join(sdir, "perp/xray/rc.main"), "w").write("#!/bin/sh\n")

        shutil.copy2(pt, os.path.join(sdir, "bin/proc-tool"))
        old_bin = os.path.join(sdir, "bin/xray")
        cand_bin = os.path.join(sdir, "work/xray")
        compile_fake_xray(old_bin, "healthy", "1.0.0", port)
        old_digest = hashlib.sha256(open(old_bin, "rb").read()).hexdigest()
        cand_digest = compile_fake_xray(cand_bin, cand_mode, "2.0.0", port)

        cfg = os.path.join(sdir, "ss/xray.json")
        with open(cfg, "w") as f:
            f.write(f'{{"inbounds":[{{"port":{port},"protocol":"socks"}}]}}\n')

        # Start the live old xray process
        old_proc = subprocess.Popen([old_bin, "run", "-c", cfg])
        spawned_pids.append(old_proc.pid)
        # Wait until old_proc binds port
        r = subprocess.run([pt, "wait", "--bin", "xray", "--pid", str(old_proc.pid),
                            "--port", str(port), "--proto", "tcp", "--timeout-ms", "2000"])
        assert r.returncode == 0, f"{name}: old xray failed to bind"

        # Prepare isolated ss_xray.sh functions with sandboxed paths
        raw_xray = open(os.path.join(repo, "fancyss/scripts/ss_xray.sh")).read()
        raw_common = open(os.path.join(repo, "fancyss/scripts/ss_update_common.sh")).read()
        # Strip top-level sourcing & RPC trigger
        body_common = "\n".join(
            l for l in raw_common.splitlines()
            if not l.startswith(". /koolshare/scripts/")
        )
        body_xray = "\n".join(
            l for l in raw_xray.splitlines()
            if not l.startswith(". /koolshare/scripts/") and not l.startswith('[ "$2" = 2 ]')
        )
        patched = (body_common + "\n" + body_xray) \
            .replace("/koolshare/bin", os.path.join(sdir, "bin")) \
            .replace("/koolshare/ss", os.path.join(sdir, "ss")) \
            .replace("/koolshare/perp", os.path.join(sdir, "perp"))

        dbus_file = os.path.join(sdir, "dbus.log")
        log_file = os.path.join(sdir, "update.log")
        perp_pid_file = os.path.join(sdir, "perp.pid")
        open(perp_pid_file, "w").write(str(old_proc.pid))

        script = os.path.join(sdir, "run.sh")
        with open(script, "w") as f:
            f.write(f"""#!/bin/sh
set -u
export XRAY_UPGRADE_STABLE_MS=400
work="{sdir}/work"
online="2.0.0"
ref="v2.0.0"
update_log() {{ printf '%s\\n' "$*" >> "{log_file}"; }}
dbus() {{ printf '%s\\n' "$*" >> "{dbus_file}"; }}
perpctl() {{
	case "$1" in
	d)
		if [ -s "{perp_pid_file}" ]; then
			_pp=$(cat "{perp_pid_file}")
			kill "$_pp" 2>/dev/null || true
			: > "{perp_pid_file}"
		fi
		;;
	u)
		"{sdir}/bin/xray" run -c "{cfg}" </dev/null >/dev/null 2>&1 &
		echo $! > "{perp_pid_file}"
		;;
	esac
}}
{patched}
install_xray "{sdir}/bin/xray" "{cand_digest}"
""")
        res = subprocess.run(["sh", script], capture_output=True, text=True)
        cur_digest = hashlib.sha256(open(old_bin, "rb").read()).hexdigest()
        dbus_txt = open(dbus_file).read() if os.path.exists(dbus_file) else ""

        # Cleanup any surviving xray matching this cfg
        def find_live_pids():
            out = []
            for ent in os.listdir("/proc"):
                if not ent.isdigit(): continue
                try:
                    cmd = open(f"/proc/{ent}/cmdline", "rb").read().decode("utf-8", "ignore")
                    if cfg in cmd:
                        st = open(f"/proc/{ent}/stat").read()
                        state = st.rsplit(")", 1)[1].strip().split()[0]
                        if state not in ("Z", "X", "x"):
                            out.append(int(ent))
                except OSError:
                    pass
            return out

        live = find_live_pids()
        # Verify port is STILL served by a live xray (either restored old or new healthy)
        pcheck = subprocess.run([pt, "owners", "--proto", "tcp", "--ports", str(port)], capture_output=True, text=True)

        try:
            if cand_mode == "healthy":
                assert res.returncode == 0, f"{name}: expected rc=0, got {res.returncode}, err={res.stderr}"
                assert cur_digest == cand_digest, f"{name}: expected new binary installed"
                assert "ss_basic_xray_version=2.0.0" in dbus_txt, f"{name}: missing version update"
                assert pcheck.returncode == 0, f"{name}: new xray not listening on {port}"
            else:
                assert res.returncode != 0, f"{name}: expected failure rc!=0, got 0! log={open(log_file).read() if os.path.exists(log_file) else ''}"
                assert cur_digest == old_digest, f"{name}: old binary was NOT restored!"
                assert "ss_basic_xray_version=2.0.0" not in dbus_txt, f"{name}: erroneously recorded 2.0.0!"
                assert pcheck.returncode == 0, f"{name}: restored old xray not listening on {port}!"
        finally:
            for p in live + [old_proc.pid]:
                try: os.kill(p, signal.SIGTERM)
                except OSError: pass
            try: old_proc.wait(timeout=1)
            except Exception: pass

    run_upgrade_scenario("fg_crash_nolisten", "crash_nolisten", False)
    run_upgrade_scenario("fg_crash_after_bind", "crash_after_bind", False)
    run_upgrade_scenario("fg_healthy", "healthy", False)
    run_upgrade_scenario("perp_crash_nolisten", "crash_nolisten", True)
    run_upgrade_scenario("perp_healthy", "healthy", True)
    print("xray-upgrade-ready.sh passed all 5 A4 foreground & perp upgrade/rollback scenarios.")
finally:
    for p in spawned_pids:
        try: os.kill(p, signal.SIGKILL)
        except OSError: pass
    shutil.rmtree(tmpdir, ignore_errors=True)
PY
