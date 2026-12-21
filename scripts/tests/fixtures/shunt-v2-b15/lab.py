"""Peers for shunt-dual.py. Bind only to the private documentation ranges."""
import json
import os
import select
import socket
import sys

D4="198.51.100.99"
D6="2001:db8:15:2::2"
LOCAL="192.0.2.1"


def doh(c):
    import ssl
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain("lab.crt","lab.key")
    with ctx.wrap_socket(c,server_side=True) as stream:
        with stream.makefile("rb") as reader:
            assert reader.readline(100)==b"POST /dns-query HTTP/1.1\r\n"
            length=0
            for line in iter(lambda:reader.readline(256),b"\r\n"):
                assert line
                if line.lower().startswith(b"content-length:"):
                    length=int(line.split(b":")[1])
            assert 0<length<=512
            query=reader.read(length)
            assert query[12:-4]==b"\x04same\x04test\x00"
            family=socket.AF_INET6 if query[-4:-2]==b"\x00\x1c" else socket.AF_INET
            raw=socket.inet_pton(family,D6 if family==socket.AF_INET6 else D4)
            reply=(query[:2]+bytes.fromhex("81800001000100000000")+query[12:]+b"\xc0\x0c"+
                   query[-4:]+bytes.fromhex("00000258")+len(raw).to_bytes(2,"big")+raw)
            stream.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/dns-message\r\nContent-Length: "+
                           str(len(reply)).encode()+b"\r\nConnection: close\r\n\r\n"+reply)


def server():
    sockets={}
    for host in (D4,D6):
        for port in ([3478,443,39554] if host==D4 else [3478,443]):
            tcp=port==443
            s=socket.socket(socket.AF_INET6 if ":" in host else socket.AF_INET,
                            socket.SOCK_STREAM if tcp else socket.SOCK_DGRAM)
            s.bind((host,port))
            if tcp:
                s.listen()
            sockets[s]=port
    if "joint" in sys.argv:
        for addr in (D4,D6):
            s=socket.socket(socket.AF_INET6 if addr==D6 else socket.AF_INET,socket.SOCK_DGRAM)
            s.bind((addr,443))
            sockets[s]=443
    print("ready",flush=True)
    while True:
        for s in select.select(list(sockets),[],[])[0]:
            tcp=s.type==socket.SOCK_STREAM
            if tcp:
                c,addr=s.accept()
                c.settimeout(4)
                if "joint" in sys.argv and c.recv(1,socket.MSG_PEEK)==b"\x16":
                    doh(c)
                    continue
                data=c.recv(16,socket.MSG_WAITALL)
                if data.startswith(b"GET "):
                    while b"\r\n\r\n" not in data and len(data)<1024:
                        chunk=c.recv(1024)
                        if not chunk:break
                        data+=chunk
            else:
                data,addr=s.recvfrom(512)
            if sockets[s]==39554:
                pos=data.index(b"\0",12)+1
                kind=data[pos:pos+2]
                ip=socket.inet_pton(socket.AF_INET,D4) if kind==b"\0\1" else socket.inet_pton(socket.AF_INET6,D6)
                msg=(data[:2]+bytes.fromhex("81800001000100000000")+data[12:pos+4]+b"\xc0\x0c"+
                     kind+bytes.fromhex("00010000000f")+len(ip).to_bytes(2,"big")+ip)
                s.sendto(msg,addr)
            else:
                ip=addr[0]
                role="direct"
                for n in ("1","2","3"):
                    if ip in ("127.15.0."+n,"2001:db8:15:2::a"+n):
                        role="proxy"+n
                reply=data+role.encode()
                if tcp:
                    c.sendall(reply)
                    c.close()
                else:
                    s.sendto(reply,addr)


def dns():
    answers={}
    for group in ("direct","proxy"):
        for name,qtype in (("A",1),("AAAA",28)):
            s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
            s.settimeout(3)
            s.bind(("192.0.2.10",0))
            s.connect((LOCAL,39553))
            ident=os.urandom(2)
            q=ident+bytes.fromhex("01000001000000000000")+bytes([len(group)])+group.encode()+b"\x04test\0\0"+bytes([qtype])+b"\0\1"
            s.send(q)
            r=s.recv(2048)
            assert r[:2]==ident and r[2]&128 and not r[3]&15
            count=int.from_bytes(r[6:8],"big")
            if count:
                expected=socket.inet_pton(socket.AF_INET,D4) if qtype==1 else socket.inet_pton(socket.AF_INET6,D6)
                assert expected in r
            answers[group+name]=bool(count)
            s.close()
    print(json.dumps(answers))


def echo(kind,src,sport):
    tcp=kind=="tcp"
    host=D6 if ":" in src else D4
    s=socket.socket(socket.AF_INET6 if ":" in src else socket.AF_INET,
                    socket.SOCK_STREAM if tcp else socket.SOCK_DGRAM)
    s.bind((src,sport))
    s.settimeout(5 if kind!="block" else 1.2)
    s.connect((host,3478 if kind=="udp" else 443))
    # Joint tests also serve DoH (0x16) and HTTP on this port. An
    # arbitrary first byte can otherwise send an echo down the TLS path.
    nonce=b"E"+os.urandom(15)
    s.sendall(nonce)
    try:
        data=s.recv(48)
    except (socket.timeout,ConnectionRefusedError):
        if kind!="block":
            raise
        print("none")
        return
    assert data[:16]==nonce
    print(data[16:].decode())


if __name__=="__main__":
    if sys.argv[1]=="server":
        server()
    elif sys.argv[1]=="dns":
        dns()
    else:
        echo(sys.argv[1],sys.argv[2],int(sys.argv[3]))
