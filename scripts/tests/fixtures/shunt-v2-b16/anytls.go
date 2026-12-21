// Private AnyTLS peer. Respond only to one test destination, never dial it.
package main

import (
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"time"

	at "github.com/anytls/sing-anytls"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

type responder struct{}

func (responder) NewConnectionEx(_ context.Context, c net.Conn, src, dst M.Socksaddr, done N.CloseHandlerFunc) {
	defer c.Close()
	if dst.String() != "198.51.100.99:443" {
		return
	}
	c.SetDeadline(time.Now().Add(5 * time.Second))
	b := make([]byte, 16)
	if _, e := io.ReadFull(c, b); e == nil {
		c.Write(append(b, []byte("proxy4")...))
	}
}
func must(err error) {
	if err != nil {
		panic(err)
	}
}
func main() {
	cert, err := tls.LoadX509KeyPair("lab.crt", "lab.key")
	must(err)
	pw, err := os.ReadFile("password")
	must(err)
	svc, err := at.NewService(at.ServiceConfig{Users: []at.User{{Name: "trial", Password: strings.TrimSpace(string(pw))}}, PaddingScheme: []byte("stop=5\n0=41-41\n1=180-180\n2=64-64,c,256-256\n3=96-96\n4=128-128"), Logger: logger.NOP(), Handler: responder{}})
	must(err)
	ln, err := tls.Listen("tcp4", "198.51.100.99:38734", &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS12})
	must(err)
	fmt.Println("ready")
	for {
		c, err := ln.Accept()
		must(err)
		go func() { defer c.Close(); svc.NewConnection(context.Background(), c, M.Socksaddr{}, nil) }()
	}
}
