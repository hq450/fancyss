"""Controlled IPv4 echo. Supply PEER and TOKEN via the launcher."""
import re
import select
import socket

sockets = []
for port in (3478, 50000, 443):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind((PEER, port))
    sockets.append(sock)
print("ready", flush=True)
while True:
    for sock in select.select(sockets, [], [])[0]:
        data, (ip, sport) = sock.recvfrom(256)
        prefix, _, key = data.partition(b" ")
        if prefix != TOKEN.encode() or not re.fullmatch(rb"[0-9]{4,5}-[0-5]", key):
            continue
        role = "proxy"+ip[-1] if ip in ("127.14.0.1","127.14.0.2","127.14.0.3") else "direct"
        answer = "%s %s %d" % (key.decode(), role, sport)
        print(sock.getsockname()[1], answer, flush=True)
        sock.sendto(answer.encode(), (ip, sport))
