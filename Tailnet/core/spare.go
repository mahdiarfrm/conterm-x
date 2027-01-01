package core

import (
	"context"
	"errors"
	"net"
	"sync"
	"time"
)

const (
	// atHand is how many connections to a machine wait for who asks next. A
	// window opens one for each of its terminals.
	atHand = 3
	// settled is how long somebody has to stay connected to a machine before
	// more are made. One who asks a single thing needs no second connection.
	settled = 2 * time.Second
	// alive is how long a machine counts as there after it was last heard. Who
	// listens to a server asks it for a word after 15 seconds of silence.
	alive = 25 * time.Second
)

// spares keeps connections open to the machines that are being spoken with, for
// whoever wants one next.
//
// Before the first answer a new connection takes three round trips: TCP's own,
// one until the server has found out who is calling and greets, and the
// question's. Through a relay each is a quarter of a second. One that waits here
// has been greeted already.
//
// Nothing is sent on one that waits, so its network can go without a sign. It is
// handed out only if the machine was heard a moment ago on a connection in use.
type spares struct {
	dial func(ctx context.Context, to string) (net.Conn, error)
	// Goes on while the computer sleeps, as the monotonic clock doesn't.
	now func() time.Time

	mu  sync.Mutex
	all map[string]*machineInUse
	// What was being made before is for a network that is gone.
	round int
}

type machineInUse struct {
	used, coming int
	heard        time.Time
	ready        []*spare
}

func newSpares(dial func(context.Context, string) (net.Conn, error)) *spares {
	return &spares{dial: dial, now: func() time.Time { return time.Now().Round(0) }, all: map[string]*machineInUse{}}
}

// get gives a connection to an address, one that is ready if there is any.
func (s *spares) get(ctx context.Context, to string) (net.Conn, error) {
	l := &line{s: s, to: to}
	if ready := s.take(to); ready != nil {
		l.Conn, l.said = ready.Conn, ready.said
	} else {
		conn, err := s.dial(ctx, to)
		if err != nil {
			return nil, err
		}
		l.Conn = conn
	}
	s.mu.Lock()
	m := s.all[to]
	if m == nil {
		m = &machineInUse{heard: s.now()}
		s.all[to] = m
	}
	m.used++
	s.mu.Unlock()
	time.AfterFunc(settled, func() { s.fill(to) })
	return l, nil
}

func (s *spares) take(to string) *spare {
	for {
		s.mu.Lock()
		m := s.all[to]
		if m == nil || len(m.ready) == 0 {
			s.mu.Unlock()
			return nil
		}
		if since := s.now().Sub(m.heard); since < 0 || since > alive {
			old := m.ready
			m.ready = nil
			s.mu.Unlock()
			closeAll(old)
			return nil
		}
		next := m.ready[0]
		m.ready = m.ready[1:]
		s.mu.Unlock()
		if next.stop() {
			return next
		}
	}
}

// fill makes as many as are missing, while the machine is in use.
func (s *spares) fill(to string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	m := s.all[to]
	if m == nil {
		return
	}
	for round := s.round; len(m.ready)+m.coming < atHand; {
		m.coming++
		go func() {
			ctx, done := context.WithTimeout(context.Background(), 10*time.Second)
			defer done()
			conn, err := s.dial(ctx, to)
			s.mu.Lock()
			m.coming--
			wanted := err == nil && s.round == round && s.all[to] == m
			if wanted {
				n := &spare{Conn: conn, over: make(chan struct{})}
				m.ready = append(m.ready, n)
				go n.listen(func() { s.lost(m, n) })
			}
			s.mu.Unlock()
			if err == nil && !wanted {
				conn.Close()
			}
		}()
	}
}

// lost takes one away that its server has closed. Another is made when one is
// next asked for: the server may be on its way out.
func (s *spares) lost(m *machineInUse, gone *spare) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, r := range m.ready {
		if r == gone {
			m.ready = append(m.ready[:i:i], m.ready[i+1:]...)
			return
		}
	}
}

func (s *spares) heard(to string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if m := s.all[to]; m != nil {
		m.heard = s.now()
	}
}

func (s *spares) left(to string) {
	s.mu.Lock()
	m := s.all[to]
	m.used--
	if m.used > 0 {
		s.mu.Unlock()
		return
	}
	delete(s.all, to)
	s.mu.Unlock()
	closeAll(m.ready)
}

// drop lets go of all, as when the network has changed.
func (s *spares) drop() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.round++
	for to, m := range s.all {
		go closeAll(m.ready)
		m.ready = nil
		time.AfterFunc(settled, func() { s.fill(to) })
	}
}

func closeAll(all []*spare) {
	for _, n := range all {
		n.Close()
	}
}

// spare is a connection that nobody has yet, and what its server has said.
type spare struct {
	net.Conn
	said []byte
	// It was taken from the one who listens, and not ended.
	isTaken, isFine bool
	mu              sync.Mutex
	over            chan struct{}
}

// listen takes what is said, and notices if the connection ends.
func (n *spare) listen(lost func()) {
	b := make([]byte, 1024)
	// Nobody has asked it anything, so there isn't much to say.
	for len(n.said) < len(b) {
		k, err := n.Read(b)
		n.said = append(n.said, b[:k]...)
		if err != nil {
			// Tailscale's connections have a timeout of their own kind, and a
			// network that is gone has one too.
			var late net.Error
			n.mu.Lock()
			n.isFine = n.isTaken && errors.As(err, &late) && late.Timeout()
			n.mu.Unlock()
			break
		}
	}
	close(n.over)
	if !n.isFine {
		lost()
		n.Close()
	}
}

// stop ends the listening, and says whether the connection is of use.
func (n *spare) stop() bool {
	n.mu.Lock()
	n.isTaken = true
	n.mu.Unlock()
	n.SetReadDeadline(time.Unix(1, 0))
	<-n.over
	return n.isFine && n.SetReadDeadline(time.Time{}) == nil
}

// line is a connection that somebody has.
type line struct {
	net.Conn
	s    *spares
	to   string
	said []byte
	once sync.Once
}

func (l *line) Read(b []byte) (int, error) {
	if len(l.said) > 0 {
		n := copy(b, l.said)
		l.said = l.said[n:]
		return n, nil
	}
	n, err := l.Conn.Read(b)
	if n > 0 {
		l.s.heard(l.to)
	}
	return n, err
}

func (l *line) CloseWrite() error {
	if h, ok := l.Conn.(halfCloser); ok {
		return h.CloseWrite()
	}
	return l.Close()
}

func (l *line) Close() error {
	l.once.Do(func() { l.s.left(l.to) })
	return l.Conn.Close()
}
