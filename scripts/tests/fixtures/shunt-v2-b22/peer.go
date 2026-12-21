// B22. Test-only loopback SOCKS endpoints with distinct HTTP replies.
// They cannot forward arbitrary requests. One fixed local relay is allowed.
package main

import (
	"bufio"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"net/http"
	"time"
)

func accept(c net.Conn, role string) {
	defer c.Close()
	c.SetDeadline(time.Now().Add(8 * time.Second))
	var buf [260]byte
	read := func(n int) bool { _, e := io.ReadFull(c, buf[:n]); return e == nil }
	if !read(2) || buf[0] != 5 || !read(int(buf[1])) {
		return
	}
	c.Write([]byte{5, 0})
	if !read(4) || buf[0] != 5 || buf[1] != 1 {
		return
	}
	var host string
	switch buf[3] {
	case 1:
		if !read(4) {
			return
		}
		host = net.IP(buf[:4]).String()
	case 4:
		if !read(16) {
			return
		}
		host = net.IP(buf[:16]).String()
	case 3:
		if !read(1) {
			return
		}
		n := int(buf[0])
		if !read(n) {
			return
		}
		host = string(buf[:n])
	default:
		return
	}
	if !read(2) {
		return
	}
	port := int(binary.BigEndian.Uint16(buf[:2]))
	ok := []byte{5, 0, 0, 1, 127, 0, 0, 1, 0, 0}
	if role == "blue" && host == "::1" && port == 28234 {
		upstream, err := net.DialTimeout("tcp6", "[::1]:28234", time.Second)
		if err != nil {
			return
		}
		defer upstream.Close()
		fmt.Println("relay blue inner")
		c.Write(ok)
		c.SetDeadline(time.Time{})
		go io.Copy(upstream, c)
		io.Copy(c, upstream)
		return
	}
	if port < 80 || port > 83 {
		return
	}
	c.Write(ok)
	req, err := http.ReadRequest(bufio.NewReader(c))
	if err != nil {
		return
	}
	defer req.Body.Close()
	fmt.Println(role, host, port, req.URL.Path)
	if role == "bad" {
		fmt.Fprint(c, "HTTP/1.0 503 Bad endpoint\r\nContent-Length: 0\r\n\r\n")
		return
	}
	if req.URL.Path != "/hold" {
		fmt.Fprintf(c, "HTTP/1.0 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s\n", len(role), role)
		return
	}
	fmt.Fprint(c, "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\n")
	for i := 1; i <= 4000; i++ {
		c.SetWriteDeadline(time.Now().Add(3 * time.Second))
		if _, err := fmt.Fprintln(c, role, i); err != nil {
			return
		}
		time.Sleep(60 * time.Millisecond)
	}
}

func main() {
	for _, item := range []struct{ addr, role string }{
		{"127.0.0.1:28231", "old"}, {"127.0.0.1:28232", "blue"}, {"[::1]:28233", "green"},
		{"[::1]:28234", "inner"}, {"127.0.0.1:28238", "pass"}, {"127.0.0.1:28239", "bad"}} {
		l, e := net.Listen("tcp", item.addr)
		if e != nil {
			panic(e)
		}
		go func(l net.Listener, role string) {
			for {
				c, e := l.Accept()
				if e != nil {
					return
				}
				go accept(c, role)
			}
		}(l, item.role)
	}
	fmt.Println("ready")
	select {}
}
