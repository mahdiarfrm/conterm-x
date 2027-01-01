package core

import (
	"slices"
	"testing"
	"time"
)

// network plays a machine's networks: which are there, and which of them let
// the node through.
type network struct {
	r     routes
	under []string
	open  map[string]bool
	way   string
	uses  []string
	now   time.Time
}

func play(open ...string) *network {
	n := &network{open: map[string]bool{}, now: time.Unix(1, 0)}
	n.let(open...)
	n.r = routes{under: func() []string { return n.under }, use: func(w string) { n.way = w; n.uses = append(n.uses, w) }}
	return n
}

func (n *network) let(open ...string) {
	clear(n.open)
	for _, w := range open {
		n.open[w] = true
	}
}

func (n *network) pass(d time.Duration) {
	for end := n.now.Add(d); n.now.Before(end); n.now = n.now.Add(3 * time.Second) {
		n.r.check(n.now, func() bool { return n.open[n.way] })
	}
}

func (n *network) expect(t *testing.T, uses ...string) {
	t.Helper()
	if !slices.Equal(n.uses, uses) {
		t.Fatalf("left by %q, not %q", n.uses, uses)
	}
}

func TestWithoutATunnelTheSystemChooses(t *testing.T) {
	n := play("")
	n.pass(time.Minute)
	n.let()
	n.pass(5 * time.Minute)
	n.expect(t, "")
}

func TestGoesUnderATunnel(t *testing.T) {
	n := play("en0", "")
	n.under = []string{"en0"}
	n.pass(time.Minute)
	n.expect(t, "en0")
	// The tunnel dies, still holding the default route.
	n.let("en0")
	n.pass(10 * time.Minute)
	n.expect(t, "en0")
}

func TestATunnelComesAndGoes(t *testing.T) {
	n := play("en0", "")
	n.pass(time.Minute)
	n.under = []string{"en0"}
	n.pass(time.Minute)
	n.under = nil
	n.pass(time.Minute)
	n.expect(t, "", "en0", "")
}

func TestThroughTheTunnelWhereNothingElseIsLetOut(t *testing.T) {
	n := play("")
	n.under = []string{"en0"}
	n.pass(5 * time.Minute)
	n.expect(t, "en0", "")
	// And back when that ends.
	n.let("en0")
	n.pass(5 * time.Minute)
	n.expect(t, "en0", "", "en0")
}

func TestEveryNetworkGetsATry(t *testing.T) {
	n := play("en7")
	n.under = []string{"en0", "en7"}
	n.pass(5 * time.Minute)
	n.expect(t, "en0", "en7")
}

func TestWithNoNetworkItSettlesDown(t *testing.T) {
	n := play()
	n.under = []string{"en0"}
	n.pass(time.Hour)
	if len(n.uses) > 40 {
		t.Fatalf("moved %d times in an hour", len(n.uses))
	}
	n.let("en0")
	n.pass(5 * time.Minute)
	if n.way != "en0" {
		t.Fatalf("still by %q", n.way)
	}
}

func TestBeneath(t *testing.T) {
	wifi := way{name: "en0", gateway: true}
	under := way{name: "en0", gateway: true, scoped: true}
	cable := way{name: "en7", gateway: true, scoped: true}
	tunnel := way{name: "utun7", tunnel: true}
	other := way{name: "utun6", tunnel: true, scoped: true}
	for _, c := range []struct {
		what string
		all  []way
		want []string
	}{
		{"nothing", nil, nil},
		{"no tunnel", []way{wifi, cable}, nil},
		{"a tunnel that hasn't the default route", []way{wifi, other}, nil},
		{"a VPN", []way{tunnel, under, other}, []string{"en0"}},
		{"a VPN over two networks", []way{tunnel, under, cable, under}, []string{"en0", "en7"}},
		{"a tunnel alone", []way{tunnel}, nil},
	} {
		if got := beneath(c.all); !slices.Equal(got, c.want) {
			t.Errorf("%s: %q, not %q", c.what, got, c.want)
		}
	}
}

func TestAShortSilenceIsNoReasonToMove(t *testing.T) {
	n := play("en0", "")
	n.under = []string{"en0"}
	for range 20 {
		n.let("")
		n.pass(patience - 4*time.Second)
		n.let("en0", "")
		n.pass(6 * time.Second)
	}
	n.expect(t, "en0")
}
