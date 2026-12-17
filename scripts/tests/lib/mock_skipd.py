#!/usr/bin/env python3
"""Minimal Unix-socket mock skipd server for host regression tests of node-tool."""
import json
import os
import socket
import sys

sys.dont_write_bytecode = True


def send_frame(conn, body: str):
    data = body.encode("utf-8")
    header = f"magicv1 {len(data):07d} ".encode("ascii")
    conn.sendall(header + data)


def read_exact(conn, n: int):
    buf = bytearray()
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            return None
        buf.extend(chunk)
    return bytes(buf)


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: mock_skipd.py <sock_path> <db_json_path>")
    sock_path, db_path = sys.argv[1], sys.argv[2]
    if os.path.exists(sock_path):
        os.unlink(sock_path)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(sock_path)
    srv.listen(16)
    while True:
        conn, _ = srv.accept()
        with conn:
            while True:
                hdr = read_exact(conn, 16)
                if not hdr:
                    break
                length = int(hdr[8:15].decode("ascii"))
                body = read_exact(conn, length)
                if not body:
                    break
                line = body.decode("utf-8").rstrip("\r\n")
                parts = line.split(" ", 1)
                cmd = parts[0]
                arg = parts[1] if len(parts) > 1 else ""
                with open(db_path, "r", encoding="utf-8") as f:
                    db = json.load(f)
                if cmd == "get":
                    val = db.get(arg)
                    if val is None:
                        send_frame(conn, f"get {arg} none\n")
                    else:
                        send_frame(conn, f"get {arg} {val}\n")
                elif cmd == "list":
                    for k in sorted(db):
                        if k.startswith(arg):
                            send_frame(conn, f"list {k} {db[k]}\n")
                    send_frame(conn, "list __end__\n")
                else:
                    send_frame(conn, f"{cmd} ok\n")


if __name__ == "__main__":
    main()
