// Package pair lets a user's own devices in over any network: TLS 1.3 with a
// key on each side that the other knows. A device's key becomes known by
// pairing, which takes a one-time code and a yes at the computer.
package pair

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

const (
	protocol = "conterm-x-pair/1"
	// A caller that hasn't shown who it is gets this long, and no more than
	// this many at once.
	patience  = 10 * time.Second
	strangers = 32
	longest   = 4096
)

// Certificate wraps a key for TLS. Nothing in it is trusted but the key.
func Certificate(seed []byte) (tls.Certificate, error) {
	if len(seed) != ed25519.SeedSize {
		return tls.Certificate{}, errors.New("not a key")
	}
	key := ed25519.NewKeyFromSeed(seed)
	t := x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "conterm-x"},
		NotBefore: time.Unix(0, 0), NotAfter: time.Date(9999, 1, 1, 0, 0, 0, 0, time.UTC)}
	der, err := x509.CreateCertificate(rand.Reader, &t, &t, key.Public(), key)
	if err != nil {
		return tls.Certificate{}, err
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, nil
}

// ID names a key: the SHA-256 of its public half.
func ID(c *x509.Certificate) string {
	sum := sha256.Sum256(c.RawSubjectPublicKeyInfo)
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

func ownID(c tls.Certificate) (string, error) {
	x, err := x509.ParseCertificate(c.Certificate[0])
	if err != nil {
		return "", err
	}
	return ID(x), nil
}

func peer(s tls.ConnectionState) (string, error) {
	if s.Version != tls.VersionTLS13 || s.NegotiatedProtocol != protocol || len(s.PeerCertificates) != 1 {
		return "", errors.New("not a device of Conterm X")
	}
	if _, ok := s.PeerCertificates[0].PublicKey.(ed25519.PublicKey); !ok {
		return "", errors.New("not a key of Conterm X")
	}
	return ID(s.PeerCertificates[0]), nil
}

func config(c tls.Certificate) *tls.Config {
	return &tls.Config{Certificates: []tls.Certificate{c}, MinVersion: tls.VersionTLS13, NextProtos: []string{protocol},
		SessionTicketsDisabled: true}
}

// digits come from the connection itself, so both ends of one show the same
// and a different connection shows others.
func digits(s tls.ConnectionState, server, client string) (string, error) {
	b, err := s.ExportKeyingMaterial("EXPORTER-conterm-x-pair", []byte(server+client), 8)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", binary.BigEndian.Uint64(b)%1_000_000), nil
}

// plain is a name fit to be shown: a device may call itself anything.
func plain(s string) string {
	var b strings.Builder
	n := 0
	for _, r := range s {
		if unicode.IsPrint(r) && n < 40 {
			b.WriteRune(r)
			n++
		}
	}
	if t := strings.TrimSpace(b.String()); t != "" {
		return t
	}
	return "a device"
}

type hello struct {
	Code string `json:"code,omitempty"`
	Name string `json:"name,omitempty"`
}

// Answer is a line for the one who asked.
type Answer struct {
	OK     bool   `json:"ok"`
	Error  string `json:"error,omitempty"`
	Digits string `json:"digits,omitempty"`
	Host   string `json:"host,omitempty"`
}

func readLine(r *bufio.Reader, into any) error {
	line, err := r.ReadSlice('\n')
	if err != nil {
		return err
	}
	return json.Unmarshal(line, into)
}

func say(w io.Writer, v any) error {
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	_, err = w.Write(append(b, '\n'))
	return err
}

// MARK: The computer

// State is what the server is to do, given whole each time.
type State struct {
	Devices []string `json:"devices"`
	Code    string   `json:"code,omitempty"`
	Seconds int      `json:"seconds,omitempty"`
}

// Event is told to cxd: a device that is in, one that asks to be, or how the
// listening goes.
type Event struct {
	Device  string   `json:"device,omitempty"`
	Asks    string   `json:"asks,omitempty"`
	Name    string   `json:"name,omitempty"`
	Digits  string   `json:"digits,omitempty"`
	Address string   `json:"address,omitempty"`
	Key     string   `json:"key,omitempty"`
	Port    int      `json:"port,omitempty"`
	Hosts   []string `json:"hosts,omitempty"`
	Problem string   `json:"problem,omitempty"`
}

type Server struct {
	cert tls.Certificate
	id   string
	// deliver opens a connection to cxd.
	deliver func() (net.Conn, error)

	mu      sync.Mutex
	devices map[string]bool
	code    string
	until   time.Time
	used    string
	open    map[net.Conn]string
	slots   chan struct{}
}

func NewServer(seed []byte, deliver func() (net.Conn, error)) (*Server, error) {
	c, err := Certificate(seed)
	if err != nil {
		return nil, err
	}
	id, err := ownID(c)
	if err != nil {
		return nil, err
	}
	return &Server{cert: c, id: id, deliver: deliver, devices: map[string]bool{}, open: map[net.Conn]string{},
		slots: make(chan struct{}, strangers)}, nil
}

func (s *Server) ID() string { return s.id }

// Set takes the devices and the code. One that was removed is cut off.
func (s *Server) Set(st State) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.devices = map[string]bool{}
	for _, d := range st.Devices {
		s.devices[d] = true
	}
	if st.Code != s.used {
		s.code, s.until = st.Code, time.Now().Add(time.Duration(st.Seconds)*time.Second)
	}
	for c, id := range s.open {
		if !s.devices[id] {
			c.Close()
		}
	}
}

// take uses the code up, if it is the right one.
func (s *Server) take(code string) (time.Time, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.code == "" || !time.Now().Before(s.until) || subtle.ConstantTimeCompare([]byte(code), []byte(s.code)) != 1 {
		return time.Time{}, false
	}
	s.used, s.code = s.code, ""
	return s.until, true
}

// enter notes a connection to be cut when its device is removed.
func (s *Server) enter(c net.Conn, id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.devices[id] {
		return false
	}
	s.open[c] = id
	return true
}

// await gives a device time to appear in the list. Whether it may enter is for
// enter to say.
func (s *Server) await(id string, most time.Duration) {
	for end := time.Now().Add(most); time.Now().Before(end); time.Sleep(5 * time.Millisecond) {
		s.mu.Lock()
		known := s.devices[id]
		s.mu.Unlock()
		if known {
			return
		}
	}
}

func (s *Server) leave(c net.Conn) {
	s.mu.Lock()
	delete(s.open, c)
	s.mu.Unlock()
}

func (s *Server) Serve(l net.Listener) error {
	for {
		c, err := l.Accept()
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return err
			}
			time.Sleep(100 * time.Millisecond)
			continue
		}
		select {
		case s.slots <- struct{}{}:
			go s.meet(c)
		default:
			c.Close()
		}
	}
}

func (s *Server) meet(raw net.Conn) {
	defer raw.Close()
	stranger := true
	known := func() {
		if stranger {
			stranger = false
			<-s.slots
		}
	}
	defer known()
	raw.SetDeadline(time.Now().Add(patience))
	cfg := config(s.cert)
	// Any key may say hello; which one it is decides what it gets.
	cfg.ClientAuth = tls.RequireAnyClientCert
	c := tls.Server(raw, cfg)
	if c.Handshake() != nil {
		return
	}
	id, err := peer(c.ConnectionState())
	if err != nil {
		return
	}
	r := bufio.NewReaderSize(c, longest)
	var h hello
	if readLine(r, &h) != nil {
		return
	}
	if h.Code != "" {
		until, ok := s.take(h.Code)
		if !ok {
			say(c, Answer{Error: "This code has been used or is too old. Make a new one with: cx pair"})
			return
		}
		if !s.ask(c, r, id, h.Name, until) {
			return
		}
		// The answer and the list with the new device come separately.
		s.await(id, 2*time.Second)
	}
	if !s.enter(c, id) {
		say(c, Answer{Error: "This device isn't paired with the computer any more."})
		return
	}
	defer s.leave(c)
	known()
	d, err := s.deliver()
	if err != nil {
		say(c, Answer{Error: "Conterm X isn't running there."})
		return
	}
	defer d.Close()
	host, _, _ := net.SplitHostPort(raw.RemoteAddr().String())
	if say(d, Event{Device: id, Address: host}) != nil || say(c, Answer{OK: true}) != nil {
		return
	}
	raw.SetDeadline(time.Time{})
	Join(r, c, d, d)
}

// ask has the user compare the digits, for as long as the code would have
// been good and the device stays.
func (s *Server) ask(c *tls.Conn, r *bufio.Reader, id, name string, until time.Time) bool {
	n, err := digits(c.ConnectionState(), s.id, id)
	if err != nil {
		return false
	}
	d, err := s.deliver()
	if err != nil {
		return false
	}
	defer d.Close()
	host, _, _ := net.SplitHostPort(c.RemoteAddr().String())
	if say(d, Event{Asks: id, Name: plain(name), Digits: n, Address: host}) != nil {
		return false
	}
	c.SetDeadline(until)
	d.SetDeadline(until)
	// It has nothing to say until it is let in, so this ends only when it
	// has left; or below.
	left := make(chan struct{})
	go func() {
		if _, err := r.Peek(1); err != nil {
			d.Close()
		}
		close(left)
	}()
	var a Answer
	err = readLine(bufio.NewReaderSize(d, longest), &a)
	c.SetReadDeadline(time.Unix(1, 0))
	<-left
	// A deadline that has passed leaves a TLS connection readable.
	c.SetDeadline(time.Now().Add(patience))
	if err != nil || !a.OK {
		say(c, Answer{Error: "The computer didn't let this device in."})
		return false
	}
	return true
}

// Hosts are the addresses of this machine that others on its networks may
// reach. Tunnels and the networks of containers aren't among them.
func Hosts() []string {
	all, _ := net.Interfaces()
	var out []string
	for _, i := range all {
		if i.Flags&net.FlagUp == 0 || i.Flags&(net.FlagLoopback|net.FlagPointToPoint) != 0 || virtual(i.Name) {
			continue
		}
		as, _ := i.Addrs()
		for _, a := range as {
			if n, ok := a.(*net.IPNet); ok {
				if v4 := n.IP.To4(); v4 != nil && v4.IsGlobalUnicast() {
					out = append(out, v4.String())
				}
			}
		}
	}
	return out
}

func virtual(name string) bool {
	for _, p := range []string{"utun", "tun", "tap", "awdl", "llw", "bridge", "br-", "docker", "veth", "virbr", "vmnet", "tailscale", "cni", "podman"} {
		if strings.HasPrefix(name, p) {
			return true
		}
	}
	return false
}

// MARK: The device

// Request is what a device needs to reach its computer.
type Request struct {
	Seed   string   `json:"seed"`
	Server string   `json:"server"`
	Hosts  []string `json:"hosts"`
	Port   int      `json:"port"`
	Code   string   `json:"code,omitempty"`
	Name   string   `json:"name,omitempty"`
}

// Dial reaches the computer at whichever address answers with the right key,
// says what there is to say on out, and joins the two once it is let in.
func Dial(ctx context.Context, q Request, out net.Conn) {
	defer out.Close()
	no := func(why string) { say(out, Answer{Error: why}) }
	seed, err := base64.StdEncoding.DecodeString(q.Seed)
	if err != nil {
		no("This device has no key.")
		return
	}
	cert, err := Certificate(seed)
	if err != nil {
		no("This device has no key.")
		return
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	// Hung up on, there is no more need to look.
	local := bufio.NewReaderSize(out, longest)
	gone := make(chan struct{})
	go func() {
		if _, err := local.Peek(1); err != nil {
			cancel()
		}
		close(gone)
	}()
	c, host, err := reach(ctx, cert, q)
	if err != nil {
		no(err.Error())
		return
	}
	defer c.Close()
	stop := context.AfterFunc(ctx, func() { c.Close() })
	defer stop()
	c.SetDeadline(time.Now().Add(patience))
	if q.Code != "" {
		me, err := ownID(cert)
		if err != nil {
			no("This device has no key.")
			return
		}
		n, err := digits(c.ConnectionState(), q.Server, me)
		if err != nil || say(c, hello{Code: q.Code, Name: q.Name}) != nil {
			no("The connection was lost.")
			return
		}
		say(out, Answer{OK: true, Digits: n})
		c.SetDeadline(time.Now().Add(6 * time.Minute))
	} else if say(c, hello{}) != nil {
		no("The connection was lost.")
		return
	}
	r := bufio.NewReaderSize(c, longest)
	var a Answer
	if readLine(r, &a) != nil {
		no("The computer hung up.")
		return
	}
	a.Digits, a.Host = "", host
	if say(out, a) != nil || !a.OK {
		return
	}
	c.SetDeadline(time.Time{})
	Join(r, c, after{gone, local}, out)
}

// after leaves the reader to whoever has it until they are done.
type after struct {
	done <-chan struct{}
	r    io.Reader
}

func (a after) Read(p []byte) (int, error) { <-a.done; return a.r.Read(p) }

func reach(ctx context.Context, cert tls.Certificate, q Request) (*tls.Conn, string, error) {
	if len(q.Hosts) == 0 || q.Port <= 0 || q.Port > 65535 || len(q.Server) != 43 {
		return nil, "", errors.New("This isn't a computer's address.")
	}
	ctx, cancel := context.WithTimeout(ctx, patience)
	defer cancel()
	type found struct {
		c    *tls.Conn
		host string
		err  error
	}
	results := make(chan found, len(q.Hosts))
	for i, h := range q.Hosts {
		go func() {
			// The first is the likeliest; the others wait a moment.
			select {
			case <-time.After(time.Duration(i) * 250 * time.Millisecond):
			case <-ctx.Done():
				results <- found{err: ctx.Err()}
				return
			}
			raw, err := (&net.Dialer{}).DialContext(ctx, "tcp", net.JoinHostPort(h, strconv.Itoa(q.Port)))
			if err != nil {
				results <- found{err: err}
				return
			}
			cfg := config(cert)
			// Its key is checked in place of a name and an issuer.
			cfg.InsecureSkipVerify = true
			cfg.VerifyConnection = func(s tls.ConnectionState) error {
				id, err := peer(s)
				if err == nil && subtle.ConstantTimeCompare([]byte(id), []byte(q.Server)) != 1 {
					err = errOther
				}
				return err
			}
			c := tls.Client(raw, cfg)
			if err := c.HandshakeContext(ctx); err != nil {
				raw.Close()
				results <- found{err: err}
				return
			}
			results <- found{c: c, host: h}
		}()
	}
	var why error
	for n := range q.Hosts {
		f := <-results
		if f.c != nil {
			go func() {
				for range len(q.Hosts) - n - 1 {
					if o := <-results; o.c != nil {
						o.c.Close()
					}
				}
			}()
			return f.c, f.host, nil
		}
		if errors.Is(f.err, errOther) || why == nil {
			why = f.err
		}
	}
	if errors.Is(why, errOther) {
		return nil, "", errOther
	}
	return nil, "", errors.New("The computer can't be reached. It has to be on, and on the same network or at an address this device can reach.")
}

var errOther = errors.New("Another computer answered at this address. Nothing was sent to it.")

type halfCloser interface{ CloseWrite() error }

// Join copies both ways until both have ended.
func Join(ar io.Reader, a net.Conn, br io.Reader, b net.Conn) {
	var wg sync.WaitGroup
	one := func(dst net.Conn, src io.Reader, from net.Conn) {
		defer wg.Done()
		_, err := io.Copy(dst, src)
		if h, ok := dst.(halfCloser); ok && err == nil && h.CloseWrite() == nil {
			return
		}
		dst.Close()
		from.Close()
	}
	wg.Add(2)
	go one(b, ar, a)
	go one(a, br, b)
	wg.Wait()
}

// Control takes a State from each line of r until it ends.
func (s *Server) Control(r io.Reader) {
	in := bufio.NewReaderSize(r, 1<<20)
	for {
		line, err := in.ReadSlice('\n')
		if err != nil {
			return
		}
		var st State
		if json.Unmarshal(bytes.TrimSpace(line), &st) == nil {
			s.Set(st)
		}
	}
}
