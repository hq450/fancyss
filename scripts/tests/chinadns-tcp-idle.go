// Integration check for the first DNS-over-TCP query, including SOCKS negotiation.
// All sockets and Xray routes are confined to loopback.
// Run: go run chinadns-tcp-idle.go -bin /path/to/chinadns-ng -xray /path/to/xray
// For a router, cross-compile this file and pass the same flags there.
package main

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

var wire = binary.BigEndian
var epoch = time.Now()

type Event struct {
	Millis        int64
	Layer, Action string
	Conn          int
	Name          string
	Qid           int
}
type Result struct {
	Stage, Lane, Name               string
	Attempt, Rcode, Upstream, SOCKS int
	Millis                          int64
}

var logMu sync.Mutex
var events []Event
var results []Result

func record(layer, action string, id int, name string, qid int) {
	logMu.Lock()
	defer logMu.Unlock()
	events = append(events, Event{time.Since(epoch).Milliseconds(), layer, action, id, name, qid})
}
func offset() int {
	logMu.Lock()
	defer logMu.Unlock()
	return len(events)
}
func seen(at int, layer, name string) (conn, count int) {
	logMu.Lock()
	defer logMu.Unlock()
	for _, e := range events[at:] {
		if e.Layer == layer && e.Action == "query" && e.Name == name {
			conn = e.Conn
			count++
		}
	}
	return
}
func must(err error) {
	if err != nil {
		panic(err)
	}
}
func check(ok bool, why string) {
	if !ok {
		panic(why)
	}
}
func listener() net.Listener {
	l, e := net.Listen("tcp4", "127.0.0.1:0")
	must(e)
	return l
}
func port(a net.Addr) int {
	_, s, e := net.SplitHostPort(a.String())
	must(e)
	v, e := strconv.Atoi(s)
	must(e)
	return v
}
func unused(network string) int {
	if network == "udp" {
		l, e := net.ListenPacket("udp4", "127.0.0.1:0")
		must(e)
		defer l.Close()
		return port(l.LocalAddr())
	}
	l := listener()
	defer l.Close()
	return port(l.Addr())
}
func accept(l net.Listener, layer string, handle func(net.Conn, int)) {
	go func() {
		for i := 1; ; i++ {
			c, e := l.Accept()
			if e != nil {
				return
			}
			record(layer, "accept", i, "", 0)
			go func(c net.Conn, n int) {
				defer c.Close()
				defer record(layer, "close", n, "", 0)
				handle(c, n)
			}(c, i)
		}
	}()
}
func readN(r io.Reader, n int) ([]byte, error) {
	b := make([]byte, n)
	_, e := io.ReadFull(r, b)
	return b, e
}
func dnsFrame(r io.Reader) ([]byte, error) {
	b, e := readN(r, 2)
	if e != nil {
		return nil, e
	}
	return readN(r, int(wire.Uint16(b)))
}
func sendFrame(w io.Writer, b []byte) error {
	f := make([]byte, len(b)+2)
	wire.PutUint16(f, uint16(len(b)))
	copy(f[2:], b)
	_, e := w.Write(f)
	return e
}
func question(b []byte) (string, int) {
	var labels []string
	for p := 12; p < len(b); {
		n := int(b[p])
		p++
		if n == 0 && p+4 <= len(b) {
			return strings.Join(labels, "."), p + 4
		}
		if n < 1 || n > 63 || p+n > len(b) {
			break
		}
		labels = append(labels, string(b[p:p+n]))
		p += n
	}
	return "", 0
}

var answer = []byte{192, 0, 2, 42}

func serveDNS(c net.Conn, conn int) {
	for {
		b, e := dnsFrame(c)
		if e != nil {
			return
		}
		name, end := question(b)
		if !strings.HasSuffix(name, ".idle.test") || end == 0 {
			return
		}
		record("upstream", "query", conn, name, int(wire.Uint16(b)))
		resp := append([]byte{}, b[:end]...)
		wire.PutUint16(resp[2:], 0x8180)
		wire.PutUint16(resp[6:], 1)
		wire.PutUint32(resp[8:], 0)
		resp = append(resp, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 0, 0, 4)
		resp = append(resp, answer...)
		if sendFrame(c, resp) != nil {
			return
		}
	}
}

var gateMu sync.Mutex
var gateDelay time.Duration
var reject bool

func setGate(delay time.Duration, fail bool) {
	gateMu.Lock()
	gateDelay = delay
	reject = fail
	gateMu.Unlock()
}
func observeSOCKS(xport int, dest int) func(net.Conn, int) {
	return func(c net.Conn, id int) {
		// Relay a real handshake to Xray. Admit only the private DNS fixture.
		g, e := readN(c, 2)
		if e != nil || g[0] != 5 {
			return
		}
		methods, e := readN(c, int(g[1]))
		if e != nil {
			return
		}
		x, e := net.DialTimeout("tcp4", fmt.Sprintf("127.0.0.1:%d", xport), time.Second)
		if e != nil {
			return
		}
		defer x.Close()
		if _, e = x.Write(append(g, methods...)); e != nil {
			return
		}
		sel, e := readN(x, 2)
		if e != nil {
			return
		}
		if _, e = c.Write(sel); e != nil {
			return
		}
		req, e := readN(c, 10)
		if e != nil || !bytes.Equal(req[:8], []byte{5, 1, 0, 1, 127, 0, 0, 1}) || int(wire.Uint16(req[8:])) != dest {
			return
		}
		record("socks", "connect", id, "", 0)
		gateMu.Lock()
		delay, fail := gateDelay, reject
		gateMu.Unlock()
		time.Sleep(delay)
		if fail {
			c.Write([]byte{5, 5, 0, 1, 0, 0, 0, 0, 0, 0})
			return
		}
		if _, e = x.Write(req); e != nil {
			return
		}
		hdr, e := readN(x, 4)
		if e != nil {
			return
		}
		length := 4
		switch hdr[3] {
		case 1:
		case 4:
			length = 16
		case 3:
			sz, e := readN(x, 1)
			if e != nil {
				return
			}
			hdr = append(hdr, sz...)
			length = int(sz[0])
		default:
			return
		}
		addr, e := readN(x, length+2)
		if e != nil {
			return
		}
		if _, e = c.Write(append(hdr, addr...)); e != nil || hdr[1] != 0 {
			return
		}
		record("socks", "ready", id, "", 0)
		go func() { io.Copy(c, x); c.Close() }()
		for {
			b, e := dnsFrame(c)
			if e != nil {
				return
			}
			name, _ := question(b)
			if !strings.HasSuffix(name, ".idle.test") {
				return
			}
			record("socks", "query", id, name, int(wire.Uint16(b)))
			if sendFrame(x, b) != nil {
				return
			}
		}
	}
}
func ask(p int, name string, id int) (int, error) {
	b := make([]byte, 12)
	wire.PutUint16(b, uint16(id))
	wire.PutUint16(b[2:], 0x0100)
	wire.PutUint16(b[4:], 1)
	for _, s := range strings.Split(name, ".") {
		b = append(b, byte(len(s)))
		b = append(b, s...)
	}
	b = append(b, 0, 0, 1, 0, 1)
	c, e := net.Dial("udp4", fmt.Sprintf("127.0.0.1:%d", p))
	if e != nil {
		return 0, e
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(6 * time.Second))
	if _, e = c.Write(b); e != nil {
		return 0, e
	}
	reply := make([]byte, 1500)
	n, e := c.Read(reply)
	if e != nil {
		return 0, e
	}
	reply = reply[:n]
	q, _ := question(reply)
	if n < 12 || int(wire.Uint16(reply)) != id || q != name {
		return 0, fmt.Errorf("invalid reply for %s", name)
	}
	rc := int(reply[3] & 15)
	if rc == 0 && (wire.Uint16(reply[6:]) != 1 || !bytes.HasSuffix(reply, answer)) {
		return 0, fmt.Errorf("incorrect A record for %s", name)
	}
	return rc, nil
}

type Lane struct {
	name              string
	port              int
	proxy, persistent bool
	lastUp, lastTap   int
}
type Lab struct {
	dir, bin, xray, mode string
	up, tap              net.Listener
	xport                int
	procs                []*exec.Cmd
	seq                  int
}

func (l *Lab) process(bin, name string, args ...string) {
	log, e := os.Create(filepath.Join(l.dir, name+".log"))
	must(e)
	defer log.Close()
	c := exec.Command(bin, args...)
	// A lost monitoring shell must not leave a test resolver or proxy running.
	c.SysProcAttr = &syscall.SysProcAttr{Pdeathsig: syscall.SIGTERM}
	c.Stdout, c.Stderr = log, log
	must(c.Start())
	l.procs = append(l.procs, c)
}
func (l *Lab) close() {
	for i := len(l.procs) - 1; i >= 0; i-- {
		c := l.procs[i]
		c.Process.Kill()
		c.Wait()
	}
	l.tap.Close()
	l.up.Close()
}
func (l *Lab) lane(name string, proxy, persistent bool) Lane {
	p := unused("udp")
	proto := fmt.Sprintf("tcp://127.0.0.1#%d", port(l.up.Addr()))
	if persistent {
		proto += "?count=0?life=0"
	}
	cfg := fmt.Sprintf("bind-addr 127.0.0.1\nbind-port %d@udp\ndefault-tag chn\nchina-dns %s\ntrust-dns %s\ntimeout-sec 2\ngroup black\ngroup-dnl %s/domains\ngroup-upstream %s\n", p, proto, proto, l.dir, proto)
	if proxy {
		cfg += fmt.Sprintf("proxy-server socks5://127.0.0.1:%d\nproxy-group black\nproxy-protocol tcp\n", port(l.tap.Addr()))
	}
	conf := filepath.Join(l.dir, name+".conf")
	must(os.WriteFile(conf, []byte(cfg), 0600))
	l.process(l.bin, name, "-v", "-C", conf)
	return Lane{name: name, port: p, proxy: proxy, persistent: persistent}
}
func (l *Lab) pair(s *Lane, stage string, renew bool) {
	name := s.name + "-" + stage + ".idle.test"
	prevU, prevS := s.lastUp, s.lastTap
	for a := 1; a <= 2; a++ {
		at := offset()
		start := time.Now()
		l.seq++
		record("client", "send", 0, name, l.seq)
		rc, e := ask(s.port, name, l.seq)
		record("client", "reply", 0, name, l.seq)
		must(e)
		u, uc := seen(at, "upstream", name)
		t, tc := seen(at, "socks", name)
		r := Result{stage, s.name, name, a, rc, u, t, time.Since(start).Milliseconds()}
		results = append(results, r)
		fmt.Printf("%s %s #%d rcode=%d upstream=%d socks=%d\n", s.name, stage, a, rc, u, t)
		lost := s.proxy && l.mode == "before" && renew && a == 1
		if lost {
			check(rc == 2 && uc == 0 && tc == 0, "expected unforwarded first query")
			continue
		}
		check(rc == 0 && uc == 1 && ((s.proxy && tc == 1) || (!s.proxy && tc == 0)), "unexpected forwarding")
		if a == 1 || (a == 2 && renew && s.proxy && l.mode == "before") {
			if renew {
				check(u != prevU && (!s.proxy || t != prevS), "expected new session")
			} else {
				check(u == prevU && (!s.proxy || t == prevS), "expected reuse")
			}
		} else {
			check(u == s.lastUp && (!s.proxy || t == s.lastTap), "retry did not reuse session")
		}
		s.lastUp, s.lastTap = u, t
	}
}

// Recheck the entire trace after both requests, including any late delivery
// between the individual request windows. Every forwarded query occurs once.
func checkTotals() {
	type key struct{ layer, name string }
	want := make(map[key]int)
	for _, r := range results {
		if r.Rcode == 0 {
			want[key{"upstream", r.Name}]++
			if r.SOCKS != 0 {
				want[key{"socks", r.Name}]++
			}
		}
	}
	for k, n := range want {
		_, got := seen(0, k.layer, k.name)
		check(got == n, "unexpected total forwards for "+k.name)
	}
}

func (l *Lab) run(rounds int) {
	l.xport = unused("tcp")
	up := port(l.up.Addr())
	cfg := fmt.Sprintf(`{"inbounds":[{"listen":"127.0.0.1","port":%d,"protocol":"socks","settings":{"auth":"noauth","udp":false}}],"outbounds":[{"tag":"deny","protocol":"blackhole"},{"tag":"dns","protocol":"freedom","settings":{"finalRules":[{"action":"allow","network":"tcp","ip":["127.0.0.1/32"],"port":%d}]}}],"routing":{"rules":[{"type":"field","ip":["127.0.0.1/32"],"network":"tcp","port":%d,"outboundTag":"dns"}]}}`, l.xport, up, up)
	path := filepath.Join(l.dir, "xray.json")
	must(os.WriteFile(path, []byte(cfg), 0600))
	l.process(l.xray, "xray", "run", "-c", path)
	for i := 0; ; i++ {
		c, e := net.DialTimeout("tcp4", fmt.Sprintf("127.0.0.1:%d", l.xport), 50*time.Millisecond)
		if e == nil {
			c.Close()
			break
		}
		check(i < 80, "Xray did not start")
		time.Sleep(100 * time.Millisecond)
	}
	accept(l.up, "upstream", serveDNS)
	accept(l.tap, "socks", observeSOCKS(l.xport, up))
	must(os.WriteFile(filepath.Join(l.dir, "domains"), []byte("idle.test\n"), 0600))
	lanes := []Lane{l.lane("direct", false, false), l.lane("socks", true, false), l.lane("directkeep", false, true), l.lane("sockskeep", true, true)}
	time.Sleep(1200 * time.Millisecond)
	for i := range lanes {
		l.pair(&lanes[i], "cold", true)
	}
	time.Sleep(500 * time.Millisecond)
	for i := range lanes {
		l.pair(&lanes[i], "warm", false)
	}
	for r := 1; r <= rounds; r++ {
		time.Sleep(13 * time.Second)
		for i := range lanes {
			l.pair(&lanes[i], fmt.Sprintf("idle%d", r), !lanes[i].persistent)
		}
	}
	if l.mode == "after" {
		l.edges()
	}
}
func (l *Lab) edges() {
	s := l.lane("parallel", true, false)
	time.Sleep(400 * time.Millisecond)
	setGate(250*time.Millisecond, false)
	type answer struct {
		rc int
		e  error
	}
	ch := make(chan answer, 4)
	at := offset()
	for i := 0; i < 4; i++ {
		go func(i int) { rc, e := ask(s.port, fmt.Sprintf("burst%d.idle.test", i), 5200+i); ch <- answer{rc, e} }(i)
	}
	for i := 0; i < 4; i++ {
		a := <-ch
		must(a.e)
		check(a.rc == 0, "delayed handshake lost query")
	}
	first := 0
	for i := 0; i < 4; i++ {
		conn, n := seen(at, "upstream", fmt.Sprintf("burst%d.idle.test", i))
		check(n == 1 && (first == 0 || conn == first), "duplicated burst or dial")
		first = conn
	}
	setGate(0, true)
	f := l.lane("refused", true, false)
	time.Sleep(400 * time.Millisecond)
	at = offset()
	rc, e := ask(f.port, "denied.idle.test", 5401)
	must(e)
	check(rc == 2, "expected genuine failure")
	_, n := seen(at, "upstream", "denied.idle.test")
	check(n == 0, "unexpected upstream query")
	setGate(0, false)
	time.Sleep(650 * time.Millisecond)
	rc, e = ask(f.port, "recover.idle.test", 5402)
	must(e)
	check(rc == 0, "did not recover")
	fmt.Println("four concurrent queries during handshake; genuine SOCKS refusal and recovery passed")
}
func main() {
	var l Lab
	var rounds int
	var out string
	flag.StringVar(&l.bin, "bin", "", "ChinaDNS-NG binary")
	flag.StringVar(&l.xray, "xray", "", "Xray binary")
	flag.StringVar(&l.mode, "mode", "after", "before or after")
	flag.IntVar(&rounds, "rounds", 4, "13-second idle rounds")
	flag.StringVar(&out, "out", "", "optional JSON trace output")
	flag.Parse()
	check(l.mode == "before" || l.mode == "after", "unknown mode")
	var e error
	check(l.bin != "" && l.xray != "" && rounds > 0, "expected -bin, -xray and positive -rounds")
	l.dir, e = os.MkdirTemp("", "fancyss-dns-idle-")
	must(e)
	defer os.RemoveAll(l.dir)
	l.dir, e = filepath.Abs(l.dir)
	must(e)
	l.up = listener()
	l.tap = listener()
	defer func() {
		l.close()
		if out == "" {
			return
		}
		logMu.Lock()
		payload, e := json.MarshalIndent(map[string]any{"events": events, "results": results}, "", " ")
		logMu.Unlock()
		must(e)
		must(os.WriteFile(out, payload, 0600))
	}()
	l.run(rounds)
	checkTotals()
}
