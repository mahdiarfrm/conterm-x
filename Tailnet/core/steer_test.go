//go:build darwin && !ios

package core

import (
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"sync"
	"syscall"
	"testing"
	"time"

	"tailscale.com/derp/derpserver"
	"tailscale.com/envknob"
	"tailscale.com/net/netmon"
	"tailscale.com/net/netns"
	"tailscale.com/tailcfg"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/key"
	"tailscale.com/types/logger"
)

// gate stands between a node and everything it talks to. It lets through what
// leaves by a network that is open, and what doesn't gets no answer, not even
// a refusal: a tunnel that died looks like that.
type gate struct {
	mu    sync.Mutex
	way   string
	open  map[string]bool
	turns []string
}

func (g *gate) use(way string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.way, g.turns = way, append(g.turns, way)
}

func (g *gate) let(open ...string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.open = map[string]bool{}
	for _, w := range open {
		g.open[w] = true
	}
}

func (g *gate) now() string { g.mu.Lock(); defer g.mu.Unlock(); return g.way }

func (g *gate) isOpen(way string) bool { g.mu.Lock(); defer g.mu.Unlock(); return g.open[way] }

func (g *gate) before(t *testing.T, to string) *net.TCPAddr {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	go func() {
		for {
			in, err := l.Accept()
			if err != nil {
				return
			}
			go g.pass(in, to, g.now())
		}
	}()
	return l.Addr().(*net.TCPAddr)
}

func (g *gate) pass(in net.Conn, to, way string) {
	defer in.Close()
	out, err := net.Dial("tcp", to)
	if err != nil {
		return
	}
	defer out.Close()
	carry := func(w, r net.Conn) {
		b := make([]byte, 32<<10)
		for {
			n, err := r.Read(b)
			for !g.isOpen(way) {
				time.Sleep(50 * time.Millisecond)
			}
			if _, werr := w.Write(b[:n]); err != nil || werr != nil {
				in.Close()
				out.Close()
				return
			}
		}
	}
	go carry(out, in)
	carry(in, out)
}

// node is a real one, with a tailnet of its own behind a gate. With nothing
// under the tunnel it doesn't choose, as after StayInsideVPN.
func node(t *testing.T, g *gate, under []string) *Core {
	t.Parallel()
	d := derpserver.New(key.NewNode(), logger.Discard)
	relay := httptest.NewUnstartedServer(derpserver.Handler(d))
	relay.Config.TLSNextProto = map[string]func(*http.Server, *tls.Conn, http.Handler){}
	relay.StartTLS()
	at := g.before(t, relay.Listener.Addr().String())
	control := &testcontrol.Server{Logf: logger.Discard, DERPMap: &tailcfg.DERPMap{Regions: map[tailcfg.DERPRegionID]*tailcfg.DERPRegion{
		1: {RegionID: 1, RegionCode: "test", Nodes: []*tailcfg.DERPNode{{
			Name: "1", RegionID: 1, HostName: "127.0.0.1", IPv4: "127.0.0.1", IPv6: "none", STUNPort: -1, DERPPort: at.Port, InsecureForTests: true,
		}}},
	}}}
	control.HTTPTestServer = httptest.NewServer(control)
	front := g.before(t, control.HTTPTestServer.Listener.Addr().String())
	dir, err := os.MkdirTemp("", "cxroute")
	if err != nil {
		t.Fatal(err)
	}
	c, err := New(dir, "here", "http://"+front.String(), "")
	if err != nil {
		t.Fatal(err)
	}
	c.routes = nil
	if under != nil {
		c.routes = func() *routes {
			return &routes{under: func() ([]string, bool) { return under, true }, use: g.use, answers: g.isOpen}
		}
	}
	t.Cleanup(func() {
		c.Stop()
		relay.CloseClientConnections()
		control.HTTPTestServer.CloseClientConnections()
		os.RemoveAll(dir)
	})
	go c.login(context.Background())
	go c.trace(t, g)
	return c
}

// trace tells what a failed test went through.
func (c *Core) trace(t *testing.T, g *gate) {
	was, start := "", time.Now()
	for t.Context().Err() == nil {
		c.mu.Lock()
		s := c.srv
		c.mu.Unlock()
		if s != nil && s.Sys() != nil {
			if h, ok := s.Sys().HealthTracker.GetOK(); ok {
				var codes []string
				for code := range h.CurrentState().Warnings {
					codes = append(codes, string(code))
				}
				slices.Sort(codes)
				if is := fmt.Sprintf("by %q, in touch: %v, %v", g.now(), c.inTouch(t.Context()), codes); is != was && t.Context().Err() == nil {
					was = is
					t.Logf("%5.1f s: %s", time.Since(start).Seconds(), is)
				}
			}
		}
		time.Sleep(500 * time.Millisecond)
	}
}

func (c *Core) until(t *testing.T, what string, within time.Duration, ok func() bool) {
	t.Helper()
	start := time.Now()
	for !ok() {
		if time.Since(start) > within {
			t.Fatalf("%s: not within %v; %+v", what, within, c.Status(context.Background()))
		}
		time.Sleep(200 * time.Millisecond)
	}
	t.Logf("%s after %.1f s", what, time.Since(start).Seconds())
}

func (c *Core) isUp() bool {
	return c.Status(context.Background()).State == "running" && c.inTouch(context.Background())
}

func (c *Core) stays(t *testing.T, d time.Duration) {
	t.Helper()
	for end := time.Now().Add(d); time.Now().Before(end); time.Sleep(time.Second) {
		if !c.isUp() {
			t.Fatal("out of touch")
		}
	}
}

func TestATunnelThatDiesTakesNothingAlong(t *testing.T) {
	g := &gate{}
	g.let("en0", "")
	c := node(t, g, []string{"en0"})
	c.until(t, "up", 30*time.Second, c.isUp)
	g.let("en0")
	c.stays(t, 40*time.Second)
	if g.now() != "en0" {
		t.Fatalf("by %q", g.now())
	}
}

func TestGoesBackUnderTheTunnel(t *testing.T) {
	g := &gate{}
	g.let("")
	c := node(t, g, []string{"en0"})
	c.until(t, "up by the tunnel", 100*time.Second, func() bool { return c.isUp() && g.now() == "" })
	g.let("en0", "")
	c.until(t, "under it again", 2*time.Minute, func() bool { return g.now() == "en0" })
	c.stays(t, 30*time.Second)
}

// What the system and the relays say, without a tunnel in the way.
func TestANetworkAnswers(t *testing.T) {
	g := &gate{}
	g.let("")
	c := node(t, g, nil)
	c.until(t, "up", 30*time.Second, c.isUp)
	// The relay is on this very machine.
	if !c.answers("lo0") {
		t.Fatal("no answer")
	}
	if c.answers("nothing7") {
		t.Fatal("an answer from nowhere")
	}
	g.let()
	if c.answers("lo0") {
		t.Fatal("an answer although nothing is let through")
	}
}

func TestSignsInThroughTheTunnelIfItMust(t *testing.T) {
	g := &gate{}
	g.let("")
	c := node(t, g, []string{"en0"})
	c.until(t, "up by the tunnel", 100*time.Second, c.isUp)
	if g.now() != "" {
		t.Fatalf("by %q", g.now())
	}
	c.stays(t, 20*time.Second)
}

func TestLeavesATunnelThatDied(t *testing.T) {
	g := &gate{}
	g.let("")
	c := node(t, g, []string{"en0"})
	c.until(t, "up by the tunnel", 100*time.Second, c.isUp)
	g.let("en0")
	c.until(t, "noticed", 4*time.Minute, func() bool { return !c.isUp() })
	c.until(t, "up again under it", 2*time.Minute, func() bool { return c.isUp() && g.now() == "en0" })
}

func TestStaysInsideATunnelThatDied(t *testing.T) {
	g := &gate{}
	g.let("en0", "")
	c := node(t, g, nil)
	c.until(t, "up by the tunnel", 30*time.Second, c.isUp)
	g.let("en0")
	c.until(t, "noticed", 4*time.Minute, func() bool { return !c.isUp() })
	// As long as it takes one that chooses to have moved twice.
	time.Sleep(3 * patience)
	if c.isUp() || len(g.turns) > 0 {
		t.Fatalf("went around it: %q", g.turns)
	}
	g.let("en0", "")
	c.until(t, "up again by the tunnel", 2*time.Minute, c.isUp)
	if len(g.turns) > 0 {
		t.Fatalf("went around it: %q", g.turns)
	}
}

// Tailscale's connections are not the system's, and behave in their own ways.
func TestConnectionsAtHandOnATailnet(t *testing.T) {
	g := &gate{}
	g.let("")
	c := node(t, g, nil)
	c.until(t, "up", 30*time.Second, c.isUp)
	l, err := c.srv.Listen("tcp", fmt.Sprintf(":%d", Port))
	if err != nil {
		t.Fatal(err)
	}
	serve(t, l)
	to := net.JoinHostPort(c.Status(t.Context()).Me.Addresses[0], fmt.Sprint(Port))
	talk(t, get(t, c.spares, to))
	soon(t, "none at hand", func() bool { return c.spares.waiting(to) == atHand })
	c.spares.dial = func(context.Context, string) (net.Conn, error) { return nil, fmt.Errorf("dialled anew") }
	for range atHand {
		talk(t, get(t, c.spares, to))
	}
}

// bound is the network that the library ties what it opens to, or 0.
func bound(t *testing.T) (index int) {
	t.Helper()
	conn, err := netns.Listener(logger.Discard, netmon.NewStatic()).ListenPacket(t.Context(), "udp4", ":0")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	raw, err := conn.(*net.UDPConn).SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	raw.Control(func(fd uintptr) { index, err = syscall.GetsockoptInt(int(fd), syscall.IPPROTO_IP, syscall.IP_BOUND_IF) })
	if err != nil {
		t.Fatal(err)
	}
	return index
}

func TestInsideAVPNTheSystemChooses(t *testing.T) {
	// The one network that every machine has.
	use("lo0")
	if bound(t) == 0 {
		t.Fatal("the library ties nothing to a network any more")
	}
	t.Cleanup(func() {
		use("")
		insideVPN = false
		netns.SetEnabled(true)
		envknob.Setenv("TS_DISABLE_PORTMAPPER", "")
	})
	StayInsideVPN()
	if i := bound(t); i != 0 {
		t.Fatalf("tied to network %d", i)
	}
	c, err := New(t.TempDir(), "here", "", "")
	if err != nil {
		t.Fatal(err)
	}
	if c.routes != nil {
		t.Fatal("it still chooses")
	}
}
