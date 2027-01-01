package core

import (
	"bufio"
	"context"
	"net"
	"sync"
	"testing"
	"time"
)

// greeter is a server that greets whoever comes and repeats what they say.
type greeter struct {
	net.Listener
	mu    sync.Mutex
	conns []net.Conn
}

func (g *greeter) count() int { g.mu.Lock(); defer g.mu.Unlock(); return len(g.conns) }

func greet(t *testing.T) *greeter {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	return serve(t, l)
}

func serve(t *testing.T, l net.Listener) *greeter {
	g := &greeter{Listener: l}
	t.Cleanup(func() { l.Close(); g.hangUp() })
	go func() {
		for {
			conn, err := l.Accept()
			if err != nil {
				return
			}
			g.mu.Lock()
			g.conns = append(g.conns, conn)
			g.mu.Unlock()
			go func() {
				conn.Write([]byte("hello\n"))
				for r := bufio.NewReader(conn); ; {
					s, err := r.ReadString('\n')
					if err != nil {
						return
					}
					conn.Write([]byte(s))
				}
			}()
		}
	}()
	return g
}

func (g *greeter) hangUp() {
	g.mu.Lock()
	defer g.mu.Unlock()
	for _, c := range g.conns {
		c.Close()
	}
}

func (s *spares) waiting(to string) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	if m := s.all[to]; m != nil {
		return len(m.ready)
	}
	return 0
}

func soon(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for start := time.Now(); !ok(); time.Sleep(10 * time.Millisecond) {
		if time.Since(start) > settled+3*time.Second {
			t.Fatal(what)
		}
	}
}

// slow plays a far network: dialling takes its time, and how often it was done.
type slow struct {
	mu    sync.Mutex
	dials int
}

func (d *slow) dial(ctx context.Context, to string) (net.Conn, error) {
	d.mu.Lock()
	d.dials++
	d.mu.Unlock()
	time.Sleep(50 * time.Millisecond)
	return (&net.Dialer{}).DialContext(ctx, "tcp", to)
}
func (d *slow) count() int { d.mu.Lock(); defer d.mu.Unlock(); return d.dials }

func talk(t *testing.T, c net.Conn) {
	t.Helper()
	c.SetDeadline(time.Now().Add(5 * time.Second))
	defer c.SetDeadline(time.Time{})
	c.Write([]byte("are you there\n"))
	r := bufio.NewReader(c)
	for _, want := range []string{"hello\n", "are you there\n"} {
		if got, err := r.ReadString('\n'); got != want || err != nil {
			t.Fatalf("%q, %v, not %q", got, err, want)
		}
	}
}

func get(t *testing.T, s *spares, to string) net.Conn {
	t.Helper()
	c, err := s.get(t.Context(), to)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func TestTheNextConnectionIsReady(t *testing.T) {
	t.Parallel()
	g, d := greet(t), &slow{}
	s, to := newSpares(d.dial), g.Addr().String()
	first := get(t, s, to)
	talk(t, first)
	soon(t, "none at hand", func() bool { return s.waiting(to) == atHand })
	start := time.Now()
	for range atHand {
		c := get(t, s, to)
		defer c.Close()
		talk(t, c)
	}
	if took := time.Since(start); took > 40*time.Millisecond {
		t.Fatalf("took %v", took)
	}
	soon(t, "not filled up again", func() bool { return s.waiting(to) == atHand })
}

func TestASingleQuestionMakesNoMore(t *testing.T) {
	t.Parallel()
	g, d := greet(t), &slow{}
	s, to := newSpares(d.dial), g.Addr().String()
	c := get(t, s, to)
	talk(t, c)
	c.Close()
	c.Close()
	time.Sleep(settled + 300*time.Millisecond)
	if n := d.count(); n != 1 {
		t.Fatalf("dialled %d times", n)
	}
}

func TestTheLastOneToLeaveTakesThemAlong(t *testing.T) {
	t.Parallel()
	g, d := greet(t), &slow{}
	s, to := newSpares(d.dial), g.Addr().String()
	c := get(t, s, to)
	soon(t, "none at hand", func() bool { return s.waiting(to) == atHand })
	c.Close()
	if n := s.waiting(to); n != 0 {
		t.Fatalf("%d left", n)
	}
}

func TestOneThatIsNotThereAnyMoreIsNotGiven(t *testing.T) {
	t.Parallel()
	g, d := greet(t), &slow{}
	s, to := newSpares(d.dial), g.Addr().String()
	var mu sync.Mutex
	late := time.Duration(0)
	s.now = func() time.Time { mu.Lock(); defer mu.Unlock(); return time.Now().Round(0).Add(late) }
	first := get(t, s, to)
	defer first.Close()
	soon(t, "none at hand", func() bool { return s.waiting(to) == atHand })
	// The server has let go of them.
	g.hangUp()
	soon(t, "still at hand", func() bool { return s.waiting(to) == 0 })
	talk(t, get(t, s, to))
	soon(t, "none at hand again", func() bool { return s.waiting(to) == atHand })
	// The computer slept, and nothing was heard since.
	mu.Lock()
	late = alive + time.Second
	mu.Unlock()
	before := d.count()
	talk(t, get(t, s, to))
	if d.count() == before {
		t.Fatal("gave one from before")
	}
}

func TestANewNetworkGetsNewOnes(t *testing.T) {
	t.Parallel()
	g, d := greet(t), &slow{}
	s, to := newSpares(d.dial), g.Addr().String()
	c := get(t, s, to)
	defer c.Close()
	soon(t, "none at hand", func() bool { return s.waiting(to) == atHand })
	before := d.count()
	s.drop()
	if n := s.waiting(to); n != 0 {
		t.Fatalf("%d from before", n)
	}
	soon(t, "none at hand after", func() bool { return s.waiting(to) == atHand })
	if n := d.count() - before; n != atHand {
		t.Fatalf("dialled %d times", n)
	}
}
