"""TCP 22 echo, SOCKS health endpoint and TCP DNS probe for the isolated link."""
import os
import threading
import time
import select
import socket
import sys

IP="198.51.100.99"
V6="2001:db8:15:2::2"


def hold(sock,reply):
    with sock:
        try:
            sock.sendall(b"HTTP/1.0 200 OK\r\nConnection: close\r\n\r\n")
            for n in range(1,6001):
                sock.sendall(reply+b" "+str(n).encode()+b"\n")
                time.sleep(.05)
        except OSError:
            pass


def serve():
    servers=[]
    for address,port in ((IP,22),(V6,22),(IP,38080)):
        s=socket.socket(socket.AF_INET6 if address==V6 else socket.AF_INET)
        s.bind((address,port))
        s.listen()
        servers.append(s)
    print("ready",flush=True)
    while True:
        for s in select.select(servers,[],[])[0]:
            conn,addr=s.accept()
            with conn:
                conn.settimeout(5)
                reply=b"direct"
                for i in ("1","2","3"):
                    if addr[0] in ("127.15.0."+i,"2001:db8:15:2::a"+i):
                        reply=("proxy"+i).encode()
                if s.getsockname()[1]==38080:
                    request=conn.recv(4096)
                    # Opt-in fault in the isolated WAN working directory.
                    if request.startswith(b"GET /b16 ") and os.path.isfile("reject-once"):
                        os.unlink("reject-once")
                        conn.sendall(b"HTTP/1.1 503 Unavailable\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
                        continue
                    if request.startswith(b"GET /hold "):
                        threading.Thread(target=hold,args=(conn.dup(),reply),daemon=True).start()
                        continue
                    conn.sendall(b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: "+
                                 str(len(reply)).encode()+b"\r\n\r\n"+reply)
                else:
                    conn.sendall(conn.recv(16,socket.MSG_WAITALL)+reply)


def probe(src,sport,port):
    s=socket.socket(socket.AF_INET6 if ":" in src else socket.AF_INET)
    s.settimeout(5)
    s.bind((src,int(sport)))
    if port=="53":
        host="192.0.2.1"
        s.connect((host,39553))
        q=bytes.fromhex("164501000001000000000000")+b"\x05proxy\x04test\x00\x00\x01\x00\x01"
        s.sendall(len(q).to_bytes(2,"big")+q)
        n=int.from_bytes(s.recv(2,socket.MSG_WAITALL),"big")
        data=s.recv(n,socket.MSG_WAITALL)
        assert data[:2]==q[:2] and not data[3]&15 and socket.inet_aton(IP) in data
        print("dns")
        return
    s.connect((V6 if ":" in src else IP,int(port)))
    challenge=os.urandom(16)
    s.sendall(challenge)
    data=s.recv(22,socket.MSG_WAITALL)
    assert data[:16]==challenge
    print(data[16:].decode())


if __name__=="__main__":
    if sys.argv[1]=="serve":
        serve()
    else:
        probe(*sys.argv[1:])
