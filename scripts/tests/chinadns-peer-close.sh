#!/bin/sh
# Regression test for #33989: chinadns-ng TCP/TLS upstream peer-close teardown,
# zero CLOSE_WAIT leak, transparent reconnect+resend on stale socket race, and backoff on broken server.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
CHNG_BIN="${1:-$REPO_ROOT/tool/chinadns-ng/zig-out/bin/chinadns-ng+wolfssl@x86_64-linux-musl@x86_64@fast+lto}"

if [ ! -x "$CHNG_BIN" ]; then
	echo "SKIP: x86_64 chinadns-ng binary not found at $CHNG_BIN"
	exit 0
fi

python3 - "$CHNG_BIN" <<'PY'
import os, socket, ssl, struct, subprocess, sys, tempfile, threading, time

chng_bin = sys.argv[1]

def free_udp_port():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p

def build_dns_query(qid, name):
    labels = b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\x00"
    # standard A query, RD=1
    return struct.pack("!HHHHHH", qid, 0x0100, 1, 0, 0, 0) + labels + struct.pack("!HH", 1, 1)

def build_dns_reply(query, ip_bytes):
    qid = struct.unpack("!H", query[:2])[0]
    # echo question verbatim
    q_end = 12
    while query[q_end] != 0:
        q_end += 1 + query[q_end]
    q_end += 5  # null + qtype + qclass
    question = query[12:q_end]
    hdr = struct.pack("!HHHHHH", qid, 0x8180, 1, 1, 0, 0)
    ans = struct.pack("!HHHIH", 0xC00C, 1, 1, 60, 4) + ip_bytes
    return hdr + question + ans

def dns_udp_query(port, name, qid, timeout=2.0):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(timeout)
    try:
        t0 = time.monotonic()
        s.sendto(build_dns_query(qid, name), ("127.0.0.1", port))
        data, _ = s.recvfrom(512)
        dt = time.monotonic() - t0
        rcode = struct.unpack("!H", data[2:4])[0] & 0x0F
        return rcode, data[-4:], dt
    finally:
        s.close()

def recv_exact(conn, n):
    buf = b""
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            return None
        buf += chunk
    return buf

def recv_dns_tcp(conn):
    hdr = recv_exact(conn, 2)
    if not hdr:
        return None
    length = struct.unpack("!H", hdr)[0]
    return recv_exact(conn, length)

def send_dns_tcp(conn, payload):
    conn.sendall(struct.pack("!H", len(payload)) + payload)

def count_close_wait_to_port(pid, remote_port):
    # Parse /proc/<pid>/fd socket inodes matched against /proc/net/tcp state 08 (TCP_CLOSE_WAIT)
    inodes = set()
    fd_dir = f"/proc/{pid}/fd"
    try:
        for fn in os.listdir(fd_dir):
            try:
                tgt = os.readlink(os.path.join(fd_dir, fn))
                if tgt.startswith("socket:[") and tgt.endswith("]"):
                    inodes.add(tgt[8:-1])
            except OSError:
                pass
    except OSError:
        return 0
    cnt = 0
    port_hex = f"{remote_port:04X}"
    with open("/proc/net/tcp") as f:
        next(f)
        for line in f:
            cols = line.split()
            if len(cols) >= 10 and cols[3] == "08" and cols[2].endswith(":" + port_hex) and cols[9] in inodes:
                cnt += 1
    return cnt

def make_self_signed_cert(tmpdir):
    cert = os.path.join(tmpdir, "srv.crt")
    key = os.path.join(tmpdir, "srv.key")
    subprocess.run(
        ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
         "-keyout", key, "-out", cert, "-days", "1", "-subj", "/CN=dot.test"],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    return cert, key

tmpdir = tempfile.mkdtemp(prefix="fss_chng_peerclose_")
procs = []
try:
    # ------------------------------------------------------------------
    # Case 1: TCP upstream closes idle connection after 80ms (< life=10s)
    # ------------------------------------------------------------------
    srv1 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv1.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv1.bind(("127.0.0.1", 0))
    srv1.listen(8)
    port1 = srv1.getsockname()[1]
    conns1 = []

    def run_srv1():
        idx = 0
        while True:
            try:
                c, _ = srv1.accept()
            except OSError:
                break
            idx += 1
            conns1.append(idx)
            q = recv_dns_tcp(c)
            if q:
                send_dns_tcp(c, build_dns_reply(q, bytes([10, 1, 1, idx])))
            # Close idle connection after 80ms (simulating AliDNS 5s idle close)
            time.sleep(0.08)
            c.close()

    threading.Thread(target=run_srv1, daemon=True).start()
    lport1 = free_udp_port()
    p1 = subprocess.Popen(
        [chng_bin, "-b", "127.0.0.1", "-l", str(lport1), "-d", "chn",
         "-c", f"tcp://127.0.0.1#{port1}", "-t", f"tcp://127.0.0.1#{port1}", "-o", "2"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    procs.append(p1)
    time.sleep(0.15)

    rc, ip, dt = dns_udp_query(lport1, "q1.tcp.test", 0x1001)
    assert rc == 0 and ip == bytes([10, 1, 1, 1]), f"Case1 Q1 failed: rc={rc} ip={ip}"
    time.sleep(0.25)  # server has closed idle conn; chinadns-ng MUST have closed its fd too
    cw = count_close_wait_to_port(p1.pid, port1)
    assert cw == 0, f"Case1 leaked {cw} CLOSE_WAIT socket(s) after peer FIN!"

    rc, ip, dt = dns_udp_query(lport1, "q2.tcp.test", 0x1002)
    assert rc == 0 and ip == bytes([10, 1, 1, 2]) and dt < 0.8, f"Case1 Q2 failed: rc={rc} ip={ip} dt={dt:.3f}s"
    assert len(conns1) == 2, f"Case1 expected 2 conns, got {len(conns1)}"
    p1.terminate(); p1.wait(timeout=2); srv1.close()

    # ------------------------------------------------------------------
    # Case 2: TLS (DoT) upstream sends TLS close_notify + FIN after 80ms
    # (Exact #33989 AliDNS / DNSPod DoT scenario)
    # ------------------------------------------------------------------
    cert, key = make_self_signed_cert(tmpdir)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(certfile=cert, keyfile=key)

    srv2 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv2.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv2.bind(("127.0.0.1", 0))
    srv2.listen(8)
    port2 = srv2.getsockname()[1]
    conns2 = []

    def run_srv2():
        idx = 0
        while True:
            try:
                raw, _ = srv2.accept()
            except OSError:
                break
            idx += 1
            try:
                tls = ctx.wrap_socket(raw, server_side=True)
                conns2.append(idx)
                q = recv_dns_tcp(tls)
                if q:
                    send_dns_tcp(tls, build_dns_reply(q, bytes([10, 2, 2, idx])))
                time.sleep(0.08)
                try:
                    tls.unwrap()  # TLS close_notify
                except Exception:
                    pass
                tls.close()
            except Exception:
                try:
                    raw.close()
                except Exception:
                    pass

    threading.Thread(target=run_srv2, daemon=True).start()
    lport2 = free_udp_port()
    p2 = subprocess.Popen(
        [chng_bin, "-b", "127.0.0.1", "-l", str(lport2), "-d", "chn",
         "-c", f"tls://dot.test@127.0.0.1#{port2}", "-t", f"tls://dot.test@127.0.0.1#{port2}", "-o", "2"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    procs.append(p2)
    time.sleep(0.15)

    for i in range(1, 5):
        rc, ip, dt = dns_udp_query(lport2, f"q{i}.dot.test", 0x2000 + i)
        assert rc == 0 and ip == bytes([10, 2, 2, i]) and dt < 0.8, f"Case2 Q{i} failed: rc={rc} ip={ip} dt={dt:.3f}s"
        time.sleep(0.22)
        cw = count_close_wait_to_port(p2.pid, port2)
        assert cw == 0, f"Case2 after Q{i}: leaked {cw} CLOSE_WAIT socket(s)!"
    assert len(conns2) == 4, f"Case2 expected 4 TLS conns, got {len(conns2)}"
    p2.terminate(); p2.wait(timeout=2); srv2.close()

    # ------------------------------------------------------------------
    # Case 3: Race — reused connection drops Q2 on EOF without replying;
    # chinadns-ng MUST immediately reconnect and resend Q2 with zero timeout.
    # ------------------------------------------------------------------
    srv3 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv3.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv3.bind(("127.0.0.1", 0))
    srv3.listen(8)
    port3 = srv3.getsockname()[1]
    conns3 = []

    def run_srv3():
        idx = 0
        while True:
            try:
                c, _ = srv3.accept()
            except OSError:
                break
            idx += 1
            conns3.append(idx)
            if idx == 1:
                q1 = recv_dns_tcp(c)
                if q1:
                    send_dns_tcp(c, build_dns_reply(q1, bytes([10, 3, 3, 1])))
                # Wait for Q2 on the reused conn, then close WITHOUT replying (stale-conn race)
                _ = recv_dns_tcp(c)
                c.close()
            else:
                q2 = recv_dns_tcp(c)
                if q2:
                    send_dns_tcp(c, build_dns_reply(q2, bytes([10, 3, 3, 2])))
                time.sleep(0.3)
                c.close()

    threading.Thread(target=run_srv3, daemon=True).start()
    lport3 = free_udp_port()
    p3 = subprocess.Popen(
        [chng_bin, "-b", "127.0.0.1", "-l", str(lport3), "-d", "chn",
         "-c", f"tcp://127.0.0.1#{port3}", "-t", f"tcp://127.0.0.1#{port3}", "-o", "2"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    procs.append(p3)
    time.sleep(0.15)

    rc, ip, dt = dns_udp_query(lport3, "q1.race.test", 0x3001)
    assert rc == 0 and ip == bytes([10, 3, 3, 1]), f"Case3 Q1 failed: rc={rc} ip={ip}"
    rc, ip, dt = dns_udp_query(lport3, "q2.race.test", 0x3002)
    assert rc == 0 and ip == bytes([10, 3, 3, 2]) and dt < 0.8, f"Case3 Q2 resend failed: rc={rc} ip={ip} dt={dt:.3f}s"
    assert len(conns3) == 2, f"Case3 expected 2 conns, got {len(conns3)}"
    p3.terminate(); p3.wait(timeout=2); srv3.close()

    # ------------------------------------------------------------------
    # Case 4: Broken server accepts fresh TCP and closes immediately without replying ->
    # MUST NOT spin infinitely (backoff engages after 1st empty EOF).
    # ------------------------------------------------------------------
    srv4 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv4.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv4.bind(("127.0.0.1", 0))
    srv4.listen(32)
    port4 = srv4.getsockname()[1]
    accepts4 = []

    def run_srv4():
        while True:
            try:
                c, _ = srv4.accept()
            except OSError:
                break
            accepts4.append(time.monotonic())
            c.close()

    threading.Thread(target=run_srv4, daemon=True).start()
    lport4 = free_udp_port()
    p4 = subprocess.Popen(
        [chng_bin, "-b", "127.0.0.1", "-l", str(lport4), "-d", "chn",
         "-c", f"tcp://127.0.0.1#{port4}", "-t", f"tcp://127.0.0.1#{port4}", "-o", "1"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    procs.append(p4)
    time.sleep(0.15)

    # Fire 1 query, wait 500ms; accept count must stay tiny (1, not hundreds!)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.sendto(build_dns_query(0x4001, "broken.test"), ("127.0.0.1", lport4))
    s.close()
    time.sleep(0.5)
    assert len(accepts4) <= 2, f"Case4 spin loop detected! accepts={len(accepts4)} in 0.5s"
    p4.terminate(); p4.wait(timeout=2); srv4.close()

    print("chinadns-peer-close.sh passed all 4 cases (TCP idle FIN, DoT TLS close_notify, stale-race resend, broken-EOF backoff).")
finally:
    for p in procs:
        try:
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=1)
        except Exception:
            try:
                p.kill()
            except Exception:
                pass
    import shutil
    shutil.rmtree(tmpdir, ignore_errors=True)
PY
