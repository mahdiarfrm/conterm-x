// Package core is Conterm X's own machine on the user's tailnet: a userspace
// Tailscale node, driven by lines of JSON.
package core

import (
	"bufio"
	"cmp"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/netip"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"tailscale.com/client/local"
	"tailscale.com/envknob"
	"tailscale.com/health"
	"tailscale.com/ipn"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
	"tailscale.com/tsconst"
	"tailscale.com/tsnet"
)

// Logf takes what Tailscale's library says of itself. It can hold login pages
// and addresses, so it goes nowhere unless a developer asks.
var Logf = func(string, ...any) {}

// Port is where cxd is found on a tailnet.
const Port = 4279

type Machine struct {
	Name      string   `json:"name"`
	DNSName   string   `json:"dnsName"`
	Addresses []string `json:"addresses"`
	OS        string   `json:"os"`
	Online    bool     `json:"online"`
	User      int64    `json:"user"`
	Login     string   `json:"login"`
	Tags      []string `json:"tags"`
	// Of one that is offline, if known.
	LastSeen string `json:"lastSeen,omitempty"`
}

type Status struct {
	OK       bool      `json:"ok"`
	State    string    `json:"state"`
	LoginURL string    `json:"loginURL"`
	Error    string    `json:"error"`
	Me       *Machine  `json:"me,omitempty"`
	Peers    []Machine `json:"peers"`
}

type request struct {
	Op   string `json:"op"`
	On   bool   `json:"on"`
	Host string `json:"host"`
	Port int    `json:"port"`
}

type answer struct {
	OK    bool   `json:"ok"`
	Error string `json:"error,omitempty"`
}

type Core struct {
	dir, hostname, control, deliver string

	// Held while a node starts or stops, so there is never more than one.
	life sync.Mutex

	mu       sync.Mutex
	srv      *tsnet.Server
	lc       *local.Client
	cancel   context.CancelFunc
	listener net.Listener
	url      string
	problem  string
	// A page to sign in on has been asked for and isn't here yet.
	asked bool
	// Chooses the way out, anew for each start. Nil leaves that to the system.
	routes  func() *routes
	spares  *spares
	changed chan struct{}
}

func New(dir, hostname, control, deliver string) (*Core, error) {
	// Tailscale's library sends its logs to Tailscale unless told not to.
	envknob.SetNoLogsNoSupport()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return nil, err
	}
	c := &Core{dir: dir, hostname: hostname, control: control, deliver: deliver, changed: make(chan struct{})}
	c.spares = newSpares(func(ctx context.Context, to string) (net.Conn, error) {
		c.mu.Lock()
		s := c.srv
		c.mu.Unlock()
		if s == nil {
			return nil, errors.New("not signed in to Tailscale")
		}
		return s.Dial(ctx, "tcp", to)
	})
	if steers && !insideVPN {
		c.routes = func() *routes { return &routes{under: under, use: use, answers: c.answers} }
	}
	if c.signedIn() {
		go func() {
			if err := c.start(); err != nil {
				c.fail(err)
			}
		}()
	}
	return c, nil
}

// The marker says a login finished here; the node's key alone doesn't, since
// one is made before anyone signs in.
func (c *Core) marker() string { return c.dir + "/signed-in" }
func (c *Core) signedIn() bool { _, err := os.Stat(c.marker()); return err == nil }

func (c *Core) bump() {
	c.mu.Lock()
	close(c.changed)
	c.changed = make(chan struct{})
	c.mu.Unlock()
}

func (c *Core) fail(err error) {
	c.mu.Lock()
	c.problem = err.Error()
	c.mu.Unlock()
	c.bump()
}

func (c *Core) client() *local.Client {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.lc
}

func (c *Core) start() error {
	c.life.Lock()
	defer c.life.Unlock()
	if c.client() != nil {
		return nil
	}
	s := &tsnet.Server{
		Dir: c.dir, Hostname: c.hostname, ControlURL: c.control,
		Logf: Logf, UserLogf: Logf,
	}
	var r *routes
	if c.routes != nil {
		// Before the first connection, which else leaves by a tunnel.
		r = c.routes()
		r.check(time.Now(), func() bool { return true })
	}
	if err := s.Start(); err != nil {
		s.Close()
		return err
	}
	lc, err := s.LocalClient()
	if err != nil {
		s.Close()
		return err
	}
	ctx, cancel := context.WithCancel(context.Background())
	c.mu.Lock()
	c.srv, c.lc, c.cancel, c.problem = s, lc, cancel, ""
	c.mu.Unlock()
	go c.follow(ctx, lc)
	if r != nil {
		go c.steer(ctx, r)
	}
	c.bump()
	return nil
}

func (c *Core) stop() {
	c.life.Lock()
	defer c.life.Unlock()
	c.mu.Lock()
	s, l, cancel := c.srv, c.listener, c.cancel
	c.srv, c.lc, c.cancel, c.listener, c.url, c.problem = nil, nil, nil, nil, "", ""
	c.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	if l != nil {
		l.Close()
	}
	if s != nil {
		s.Close()
	}
	c.bump()
}

// Stop ends the node and keeps the sign-in.
func (c *Core) Stop() { c.stop() }

func (c *Core) follow(ctx context.Context, lc *local.Client) {
	for ctx.Err() == nil {
		w, err := lc.WatchIPNBus(ctx, ipn.NotifyInitialState|ipn.NotifyPeerChanges)
		if err != nil {
			select {
			case <-ctx.Done():
			case <-time.After(time.Second):
			}
			continue
		}
		for {
			n, err := w.Next()
			if err != nil {
				break
			}
			c.mu.Lock()
			if n.BrowseToURL != nil {
				c.url, c.asked = *n.BrowseToURL, false
			}
			if n.ErrMessage != nil {
				c.problem = *n.ErrMessage
			}
			if n.State != nil && *n.State == ipn.Running {
				c.url, c.problem = "", ""
			}
			// Waiting for an admin is signed in too, and has to survive a restart.
			if n.State != nil && (*n.State == ipn.Running || *n.State == ipn.NeedsMachineAuth) {
				os.WriteFile(c.marker(), nil, 0o600)
			}
			c.mu.Unlock()
			c.bump()
		}
		w.Close()
	}
}

func machine(p *ipnstate.PeerStatus, users map[tailcfg.UserID]tailcfg.UserProfile) Machine {
	m := Machine{DNSName: strings.TrimSuffix(p.DNSName, "."), OS: p.OS, Online: p.Online,
		User: int64(p.UserID), Login: users[p.UserID].LoginName, Addresses: []string{}, Tags: []string{}}
	m.Name, _, _ = strings.Cut(m.DNSName, ".")
	if m.Name == "" {
		m.Name = p.HostName
	}
	if !p.Online && !p.LastSeen.IsZero() {
		m.LastSeen = p.LastSeen.UTC().Format(time.RFC3339)
	}
	for _, a := range p.TailscaleIPs {
		m.Addresses = append(m.Addresses, a.String())
	}
	if p.Tags != nil {
		m.Tags = p.Tags.AsSlice()
	}
	return m
}

func (c *Core) Status(ctx context.Context) Status {
	c.mu.Lock()
	lc := c.lc
	out := Status{OK: true, State: "off", LoginURL: c.url, Error: c.problem, Peers: []Machine{}}
	c.mu.Unlock()
	if lc == nil {
		if c.signedIn() && out.Error == "" {
			out.State = "starting"
		}
		return out
	}
	ctx, done := context.WithTimeout(ctx, 5*time.Second)
	defer done()
	st, err := lc.Status(ctx)
	if err != nil {
		out.State, out.Error = "starting", err.Error()
		return out
	}
	switch st.BackendState {
	case "Running":
		out.State = "running"
	case "NeedsLogin":
		out.State = "needsLogin"
		if out.LoginURL == "" {
			out.LoginURL = st.AuthURL
		}
	case "NeedsMachineAuth":
		out.State = "needsApproval"
	default:
		out.State = "starting"
	}
	if out.State != "needsLogin" {
		out.LoginURL = ""
	}
	if out.State == "running" || out.State == "needsApproval" {
		if st.Self != nil {
			m := machine(st.Self, st.User)
			m.Online = true
			out.Me = &m
		}
		for _, p := range st.Peer {
			out.Peers = append(out.Peers, machine(p, st.User))
		}
		sort.Slice(out.Peers, func(i, j int) bool { return out.Peers[i].Name < out.Peers[j].Name })
	}
	return out
}

func (c *Core) login(ctx context.Context) error {
	if err := c.start(); err != nil {
		return err
	}
	lc := c.client()
	if lc == nil {
		return errors.New("signing in was cancelled")
	}
	st, err := lc.Status(ctx)
	if err != nil {
		return err
	}
	if st.BackendState == "Running" {
		return nil
	}
	c.mu.Lock()
	c.asked = c.url == ""
	c.mu.Unlock()
	return lc.StartLoginInteractive(ctx)
}

func (c *Core) logout(ctx context.Context) error {
	var err error
	was := c.signedIn()
	if lc := c.client(); lc != nil {
		ctx, done := context.WithTimeout(ctx, 10*time.Second)
		err = lc.Logout(ctx)
		done()
	}
	c.stop()
	// Offline the network can't be told, but this device forgets its key
	// all the same.
	es, rerr := os.ReadDir(c.dir)
	if rerr != nil {
		return rerr
	}
	for _, e := range es {
		if n := e.Name(); n == "signed-in" || strings.HasPrefix(n, "tailscaled") {
			if rerr := os.RemoveAll(c.dir + "/" + n); rerr != nil {
				return rerr
			}
		}
	}
	c.bump()
	// Whoever only gave up on signing in left nothing behind there.
	if err != nil && was {
		return errors.New("signed out here, but Tailscale could not be told")
	}
	return nil
}

func (c *Core) listen(on bool) error {
	c.life.Lock()
	defer c.life.Unlock()
	c.mu.Lock()
	s, l := c.srv, c.listener
	c.mu.Unlock()
	if !on {
		if l != nil {
			l.Close()
		}
		c.mu.Lock()
		c.listener = nil
		c.mu.Unlock()
		return nil
	}
	if c.deliver == "" {
		return errors.New("this device takes no connections")
	}
	if s == nil {
		return errors.New("not signed in to Tailscale")
	}
	if l != nil {
		return nil
	}
	l, err := s.Listen("tcp", ":"+strconv.Itoa(Port))
	if err != nil {
		return err
	}
	c.mu.Lock()
	c.listener = l
	c.mu.Unlock()
	go func() {
		for {
			conn, err := l.Accept()
			if err != nil {
				return
			}
			go c.incoming(conn)
		}
	}()
	return nil
}

// Who is calling goes ahead of what they say; cxd decides whether to talk.
func (c *Core) incoming(conn net.Conn) {
	defer conn.Close()
	lc := c.client()
	if lc == nil {
		return
	}
	ctx, done := context.WithTimeout(context.Background(), 5*time.Second)
	defer done()
	who, err := lc.WhoIs(ctx, conn.RemoteAddr().String())
	if err != nil || who.Node == nil || who.UserProfile == nil {
		return
	}
	n := who.Node
	from, err := netip.ParseAddrPort(conn.RemoteAddr().String())
	if err != nil {
		return
	}
	m := Machine{DNSName: strings.TrimSuffix(n.Name, "."), Online: true, User: int64(n.User),
		Login: who.UserProfile.LoginName, Addresses: []string{}, Tags: append([]string{}, n.Tags...)}
	m.Name, _, _ = strings.Cut(m.DNSName, ".")
	if n.Hostinfo.Valid() {
		m.OS = n.Hostinfo.OS()
	}
	for _, a := range n.Addresses {
		m.Addresses = append(m.Addresses, a.Addr().String())
	}
	in, err := net.Dial("unix", c.deliver)
	if err != nil {
		return
	}
	defer in.Close()
	if json.NewEncoder(in).Encode(map[string]any{"peer": m, "address": from.Addr().Unmap().String()}) != nil {
		return
	}
	splice(conn, conn, in)
}

func (c *Core) dial(ctx context.Context, host string, port int) (net.Conn, error) {
	c.mu.Lock()
	s := c.srv
	c.mu.Unlock()
	if s == nil {
		return nil, errors.New("not signed in to Tailscale")
	}
	st := c.Status(ctx)
	if st.State != "running" {
		return nil, errors.New("not connected to Tailscale yet")
	}
	// Only machines of the tailnet: a name found nowhere there must not go
	// out to the internet's DNS.
	for _, m := range st.Peers {
		hit := strings.EqualFold(m.Name, host) || strings.EqualFold(m.DNSName, strings.TrimSuffix(host, "."))
		for _, a := range m.Addresses {
			hit = hit || a == host
		}
		if hit && len(m.Addresses) > 0 {
			ctx, done := context.WithTimeout(ctx, 10*time.Second)
			defer done()
			conn, err := c.spares.get(ctx, net.JoinHostPort(m.Addresses[0], strconv.Itoa(port)))
			if err != nil {
				if ctx.Err() != nil {
					return nil, errors.New(m.Name + " does not answer")
				}
				return nil, errors.New(m.Name + " does not answer: " + err.Error())
			}
			return conn, nil
		}
	}
	return nil, errors.New("no machine named " + host + " on your tailnet")
}

type halfCloser interface{ CloseWrite() error }

// Each way ends on its own, so an answer still arrives after the question
// is finished.
func splice(remoteR io.Reader, remote net.Conn, localConn net.Conn) {
	join(remoteR, remote, localConn, localConn)
}

func join(ar io.Reader, a net.Conn, br io.Reader, b net.Conn) {
	var wg sync.WaitGroup
	one := func(dst net.Conn, src io.Reader, from net.Conn) {
		defer wg.Done()
		_, err := io.Copy(dst, src)
		if h, ok := dst.(halfCloser); ok && err == nil {
			h.CloseWrite()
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

// Serve answers one control connection.
func (c *Core) Serve(conn net.Conn) {
	defer conn.Close()
	r := bufio.NewReaderSize(conn, 4096)
	line, err := r.ReadSlice('\n')
	if err != nil {
		return
	}
	var q request
	enc := json.NewEncoder(conn)
	enc.SetEscapeHTML(false)
	if json.Unmarshal(line, &q) != nil {
		enc.Encode(answer{Error: "not understood"})
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	say := func(err error) {
		if err != nil {
			enc.Encode(answer{Error: err.Error()})
		} else {
			enc.Encode(answer{OK: true})
		}
	}
	switch q.Op {
	case "status":
		enc.Encode(c.Status(ctx))
	case "watch":
		go func() { io.Copy(io.Discard, r); cancel() }()
		var last string
		for ctx.Err() == nil {
			c.mu.Lock()
			next := c.changed
			c.mu.Unlock()
			b, _ := json.Marshal(c.Status(ctx))
			if ctx.Err() != nil {
				return
			}
			if s := string(b); s != last {
				last = s
				if _, err := conn.Write(append(b, '\n')); err != nil {
					return
				}
			}
			select {
			case <-ctx.Done():
				return
			case <-next:
				// Changes come in bursts.
				time.Sleep(50 * time.Millisecond)
			case <-time.After(15 * time.Second):
				// Peers going on and off line aren't always announced.
			}
		}
	case "login":
		say(c.login(ctx))
	case "logout":
		say(c.logout(ctx))
	case "listen":
		say(c.listen(q.On))
	case "wake":
		say(c.wake(ctx))
	case "dial":
		if q.Port <= 0 || q.Port > 65535 {
			say(errors.New("no such port"))
			return
		}
		far, err := c.dial(ctx, q.Host, q.Port)
		say(err)
		if err != nil {
			return
		}
		defer far.Close()
		join(far, far, r, conn)
	default:
		say(errors.New("not understood"))
	}
}

// steer keeps the node on a way out that works.
func (c *Core) steer(ctx context.Context, r *routes) {
	for start := time.Now(); ; {
		pause := 5 * time.Second
		if len(r.ways) > 1 && (!r.been || !r.lost.IsZero()) {
			pause = 2 * time.Second
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(pause):
		}
		isFine := r.been && r.lost.IsZero()
		v := r.check(time.Now(), func() bool { return c.inTouch(ctx) })
		if is := r.been && r.lost.IsZero(); is != isFine || v != stay {
			log.Printf("%s after %.0f s, leaving by %s, in touch: %v", v, time.Since(start).Seconds(), cmp.Or(r.ways[r.at], "the system's route"), is)
		}
		if v != stay {
			c.wake(ctx)
		}
	}
}

// answers says whether a relay can be spoken to by a network. What only takes
// connections, as a page to sign in on does, is no answer.
func (c *Core) answers(way string) bool {
	lc := c.client()
	if lc == nil {
		return false
	}
	ctx, done := context.WithTimeout(context.Background(), 3*time.Second)
	defer done()
	m, err := lc.CurrentDERPMap(ctx)
	st, serr := lc.StatusWithoutPeers(ctx)
	if err != nil || serr != nil || m == nil || st.Self == nil {
		return false
	}
	bind, err := by(way)
	if err != nil {
		return false
	}
	for _, r := range m.Regions {
		if r.RegionCode != st.Self.Relay {
			continue
		}
		for _, n := range r.Nodes {
			if n.IPv4 == "" || n.STUNOnly {
				continue
			}
			d := tls.Dialer{NetDialer: &net.Dialer{Control: bind}, Config: &tls.Config{ServerName: n.HostName, InsecureSkipVerify: n.InsecureForTests}}
			conn, err := d.DialContext(ctx, "tcp4", net.JoinHostPort(n.IPv4, strconv.Itoa(cmp.Or(n.DERPPort, 443))))
			if err == nil {
				conn.Close()
				return true
			}
		}
	}
	return false
}

// inTouch says whether the node reaches Tailscale. The relays are what counts
// once it runs: the other machines are found through them, while the
// coordination server can be away for a while without harm.
func (c *Core) inTouch(ctx context.Context) bool {
	c.mu.Lock()
	s, lc, asked := c.srv, c.lc, c.asked
	c.mu.Unlock()
	if s == nil || lc == nil {
		return true
	}
	ctx, done := context.WithTimeout(ctx, 2*time.Second)
	defer done()
	st, err := lc.StatusWithoutPeers(ctx)
	if err != nil {
		return true
	}
	switch st.BackendState {
	case "Running":
		h, ok := s.Sys().HealthTracker.GetOK()
		if !ok {
			return true
		}
		for code := range h.CurrentState().Warnings {
			switch code {
			case tsconst.HealthWarnableNoDERPHome, tsconst.HealthWarnableNoDERPConnection, tsconst.HealthWarnableDERPTimedOut:
				return false
			}
		}
		return heard(ctx, lc, h)
	case "NeedsLogin":
		return !asked
	case "NoState", "Starting":
		return false
	}
	return true
}

// silence is longer than a relay is ever quiet: it sends something each minute.
const silence = 90 * time.Second

// heard says whether a relay was heard from of late. A way out that died makes
// no sound, and the library has moments without a warning while it finds out.
func heard(ctx context.Context, lc *local.Client, h *health.Tracker) bool {
	m, err := lc.CurrentDERPMap(ctx)
	if err != nil || m == nil || len(m.Regions) == 0 {
		return true
	}
	for id := range m.Regions {
		if at := h.GetDERPRegionReceivedTime(id); !at.IsZero() && time.Since(at) < silence {
			return true
		}
	}
	return false
}

func (c *Core) wake(ctx context.Context) error {
	lc := c.client()
	if lc == nil {
		return nil
	}
	c.spares.drop()
	c.mu.Lock()
	s := c.srv
	c.mu.Unlock()
	// The monitor doesn't notice a pause by itself on iOS, where its check
	// for jumps in time is off.
	if s != nil {
		if sys := s.Sys(); sys != nil {
			if m, ok := sys.NetMon.GetOK(); ok {
				m.InjectEvent()
			}
		}
	}
	ctx, done := context.WithTimeout(ctx, 5*time.Second)
	defer done()
	err := lc.DebugAction(ctx, "rebind")
	if e := lc.DebugAction(ctx, "restun"); err == nil {
		err = e
	}
	c.bump()
	return err
}
