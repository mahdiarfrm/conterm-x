package pair

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"io"
	"net"
	"strings"
	"testing"
	"time"
)

func seed() []byte { b := make([]byte, 32); rand.Read(b); return b }

type computer struct {
	*Server
	port   int
	events chan call
}
type call struct {
	Event
	c net.Conn
	r *bufio.Reader
}

func start(t *testing.T) *computer {
	c := &computer{events: make(chan call, 64)}
	s, err := NewServer(seed(), func() (net.Conn, error) {
		a, b := net.Pipe()
		go func() {
			r := bufio.NewReader(b)
			var e Event
			if readLine(r, &e) == nil {
				c.events <- call{e, b, r}
			}
		}()
		return a, nil
	})
	if err != nil {
		t.Fatal(err)
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	c.Server, c.port = s, l.Addr().(*net.TCPAddr).Port
	go s.Serve(l)
	return c
}

func (c *computer) next(t *testing.T) call {
	t.Helper()
	select {
	case e := <-c.events:
		return e
	case <-time.After(5 * time.Second):
		t.Fatal("nothing was told")
		panic("")
	}
}

type device struct {
	c net.Conn
	r *bufio.Reader
}

func (c *computer) dial(s []byte, change func(*Request)) device {
	q := Request{Seed: base64.StdEncoding.EncodeToString(s), Server: c.ID(), Hosts: []string{"127.0.0.1"}, Port: c.port, Name: "Phone"}
	if change != nil {
		change(&q)
	}
	a, b := net.Pipe()
	go Dial(context.Background(), q, b)
	a.SetDeadline(time.Now().Add(15 * time.Second))
	return device{a, bufio.NewReader(a)}
}
func (d device) answer(t *testing.T) Answer {
	t.Helper()
	var a Answer
	if err := readLine(d.r, &a); err != nil {
		t.Fatal(err)
	}
	return a
}
func with(code string) func(*Request) { return func(q *Request) { q.Code = code } }

func idOf(t *testing.T, s []byte) string {
	c, err := Certificate(s)
	if err != nil {
		t.Fatal(err)
	}
	id, _ := ownID(c)
	return id
}

func TestPairing(t *testing.T) {
	c, s := start(t), seed()
	id := idOf(t, s)
	c.Set(State{Code: "right", Seconds: 60})
	if a := c.dial(s, with("wrong")); !a.answer(t).OK || !strings.Contains(a.answer(t).Error, "used or is too old") {
		t.Fatal("a wrong code")
	}
	d := c.dial(s, func(q *Request) { q.Code = "right"; q.Name = "My\x1b]0;x\x07 Phone\n" })
	shown := d.answer(t).Digits
	e := c.next(t)
	if e.Asks != id || e.Digits != shown || len(shown) != 6 || e.Name != "My]0;x Phone" || e.Address != "127.0.0.1" {
		t.Fatalf("%+v, shown %s", e.Event, shown)
	}
	// Once only, even while it is asked about, and even if it is set again.
	c.Set(State{Code: "right", Seconds: 60})
	other := c.dial(seed(), with("right"))
	other.answer(t)
	if other.answer(t).OK {
		t.Fatal("a code worked twice")
	}
	c.Set(State{Devices: []string{id}})
	say(e.c, Answer{OK: true})
	if a := d.answer(t); !a.OK || a.Host != "127.0.0.1" {
		t.Fatalf("%+v", a)
	}
	echo(t, c, d, id)
}

// The yes may be read before the list that goes with it.
func TestYesBeforeTheList(t *testing.T) {
	c, s := start(t), seed()
	id := idOf(t, s)
	c.Set(State{Code: "x", Seconds: 60})
	d := c.dial(s, with("x"))
	d.answer(t)
	say(c.next(t).c, Answer{OK: true})
	time.Sleep(100 * time.Millisecond)
	c.Set(State{Devices: []string{id}})
	if a := d.answer(t); !a.OK {
		t.Fatalf("%+v", a)
	}
	echo(t, c, d, id)
}

func echo(t *testing.T, c *computer, d device, id string) call {
	t.Helper()
	in := c.next(t)
	if in.Device != id {
		t.Fatalf("%+v", in.Event)
	}
	go io.WriteString(d.c, "hello\n")
	if l, _ := in.r.ReadString('\n'); l != "hello\n" {
		t.Fatalf("got %q", l)
	}
	go io.WriteString(in.c, "back\n")
	if l, _ := d.r.ReadString('\n'); l != "back\n" {
		t.Fatalf("got %q", l)
	}
	return in
}

func TestRefusedAtTheComputer(t *testing.T) {
	c, s := start(t), seed()
	c.Set(State{Code: "x", Seconds: 60})
	d := c.dial(s, with("x"))
	d.answer(t)
	say(c.next(t).c, Answer{})
	if a := d.answer(t); a.OK || !strings.Contains(a.Error, "didn't let") {
		t.Fatalf("%+v", a)
	}
	if a := c.dial(s, nil).answer(t); a.OK {
		t.Fatal("let in all the same")
	}
}

func TestCodeExpires(t *testing.T) {
	c := start(t)
	c.Set(State{Code: "x", Seconds: 0})
	d := c.dial(seed(), with("x"))
	d.answer(t)
	if d.answer(t).OK {
		t.Fatal("too old")
	}
	if a := c.dial(seed(), nil).answer(t); a.OK {
		t.Fatal("a stranger")
	}
}

// Nobody answers the question and the device leaves: cxd hears of it.
func TestDeviceLeaves(t *testing.T) {
	c := start(t)
	c.Set(State{Code: "x", Seconds: 60})
	d := c.dial(seed(), with("x"))
	d.answer(t)
	e := c.next(t)
	d.c.Close()
	e.c.SetReadDeadline(time.Now().Add(3 * time.Second))
	if _, err := e.r.ReadByte(); err != io.EOF {
		t.Fatal(err)
	}
}

func TestRemovedIsCutOff(t *testing.T) {
	c, s := start(t), seed()
	id := idOf(t, s)
	c.Set(State{Devices: []string{id, "another"}})
	d := c.dial(s, nil)
	if a := d.answer(t); !a.OK {
		t.Fatalf("%+v", a)
	}
	echo(t, c, d, id)
	c.Set(State{Devices: []string{"another"}})
	if _, err := d.r.ReadByte(); err == nil {
		t.Fatal("still there")
	}
	if a := c.dial(s, nil).answer(t); a.OK {
		t.Fatal("back again")
	}
}

// Someone else at the computer's address learns neither the code nor a byte.
func TestAnotherComputer(t *testing.T) {
	real, false_ := start(t), start(t)
	false_.Set(State{Code: "x", Seconds: 60})
	d := real.dial(seed(), func(q *Request) { q.Code = "x"; q.Port = false_.port })
	if a := d.answer(t); a.OK || a.Error != errOther.Error() {
		t.Fatalf("%+v", a)
	}
	if _, ok := false_.take("x"); !ok {
		t.Fatal("the code was given away")
	}
	// The right one is found behind addresses that don't answer.
	s := seed()
	real.Set(State{Devices: []string{idOf(t, s)}})
	if a := real.dial(s, func(q *Request) { q.Hosts = []string{"no.invalid", "127.0.0.1"} }).answer(t); !a.OK {
		t.Fatalf("%+v", a)
	}
}

func TestOldTLSAndSilence(t *testing.T) {
	c := start(t)
	cert, _ := Certificate(seed())
	cfg := config(cert)
	cfg.InsecureSkipVerify, cfg.MinVersion, cfg.MaxVersion = true, tls.VersionTLS12, tls.VersionTLS12
	if _, err := tls.Dial("tcp", net.JoinHostPort("127.0.0.1", itoa(c.port)), cfg); err == nil {
		t.Fatal("TLS 1.2")
	}
	cfg = config(cert)
	cfg.InsecureSkipVerify, cfg.Certificates = true, nil
	if d, err := tls.Dial("tcp", net.JoinHostPort("127.0.0.1", itoa(c.port)), cfg); err == nil {
		if _, err = d.Read(make([]byte, 1)); err == nil {
			t.Fatal("no key")
		}
	}
	// Silent callers can't keep a device out for longer than their time.
	for range strangers + 8 {
		n, err := net.Dial("tcp", net.JoinHostPort("127.0.0.1", itoa(c.port)))
		if err != nil {
			t.Fatal(err)
		}
		defer n.Close()
	}
	time.Sleep(patience + 500*time.Millisecond)
	s := seed()
	c.Set(State{Devices: []string{idOf(t, s)}})
	if a := c.dial(s, nil).answer(t); !a.OK {
		t.Fatalf("%+v", a)
	}
}
func itoa(n int) string { b, _ := json.Marshal(n); return string(b) }
