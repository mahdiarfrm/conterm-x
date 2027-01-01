package core

import (
	"slices"
	"time"

	"tailscale.com/envknob"
	"tailscale.com/net/netns"
)

const (
	// patience is how long the node may be out of touch before it tries another
	// way out. Changing networks alone takes a few seconds.
	patience = 15 * time.Second
	// haste is the same for one that never was in touch: somebody waits for it,
	// and it has nothing to lose.
	haste = 6 * time.Second
	// again is how long it stays with second best before it looks whether the
	// first choice has become better. When that was in vain it waits longer.
	again, seldom = time.Minute, 2 * time.Hour
	// proven is how long a way has to last for what went wrong before to count
	// no more.
	proven = 10 * time.Minute
)

var insideVPN bool

// StayInsideVPN leaves the way out to the system, as other programs do, for
// those who want nothing to go around their VPN. It is for the whole process,
// and has to come before New.
//
// Not choosing a network here isn't enough: the library binds to the one with
// the default route, which goes around a tunnel that covers that route with two
// halves instead of taking it.
func StayInsideVPN() {
	insideVPN = true
	netns.SetEnabled(false)
	// The router at home would be asked for the very address that the VPN
	// hides, and the other machines be told.
	envknob.Setenv("TS_DISABLE_PORTMAPPER", "true")
}

// routes chooses the network the node's own traffic leaves by.
//
// A VPN or a proxy that takes over the default route carries everything that
// doesn't ask for something else, and the node with it: when the tunnel dies,
// so does the way to the other machines, though the network under it is fine.
// So the node goes under a tunnel, as Tailscale's own app does. Some networks
// let it out through the tunnel only; that is found out by trying. Through the
// tunnel the other machines are often reached by a relay alone, which is slow,
// so that is never more than second best.
type routes struct {
	// The networks with a way out that are no tunnels, while a tunnel has the
	// default route. None without one: the system's choice is right then. False
	// if the system doesn't say.
	under func() ([]string, bool)
	// Leaves by a network from now on, or by the system's route if it is "".
	use func(string)
	// Whether there is an answer from the internet by that network.
	answers func(string) bool

	ways []string
	at   int
	// Since when it is out of touch, and since when it leaves this way.
	lost, since time.Time
	// It was in touch at some time. It has been shaken since it is out of it.
	been, shaken bool
	// How often it has moved in vain. With no network at all there is no
	// point in moving on every time.
	vain int
	// When to look at the first choice again, and how long to wait after that.
	back time.Time
	wait time.Duration
}

// A verdict is what the node is to do.
type verdict int

const (
	stay verdict = iota
	// Everything is to be connected anew. It may be stuck although its network
	// is fine.
	shake
	// It leaves by another way from now on.
	move
)

func (v verdict) String() string { return [...]string{"stays", "shaken", "moved"}[v] }

// check is to be called every few seconds. inTouch is asked only when there is
// a choice.
func (r *routes) check(now time.Time, inTouch func() bool) verdict {
	first := r.ways == nil
	names, known := r.under()
	if !known && !first {
		names = r.ways[:len(r.ways)-1]
	}
	if ways := append(slices.Clone(names), ""); !slices.Equal(ways, r.ways) {
		// What was found out about one network says nothing about another.
		was := ""
		if !first {
			was = r.ways[r.at]
		}
		r.ways, r.vain, r.wait, r.back = ways, 0, 0, time.Time{}
		r.take(0, now)
		if first || ways[0] != was {
			r.use(ways[0])
			return move
		}
		return stay
	}
	if len(r.ways) == 1 {
		return stay
	}
	if inTouch() {
		r.been, r.shaken, r.lost, r.vain = true, false, time.Time{}, 0
		if r.at == 0 {
			if now.Sub(r.since) >= proven {
				r.wait = 0
			}
			return stay
		}
		if now.Before(r.back) {
			return stay
		}
		if r.back = now.Add(r.later()); !r.answers(r.ways[0]) {
			return stay
		}
		r.take(0, now)
		r.use(r.ways[0])
		return move
	}
	if r.lost.IsZero() {
		r.lost = now
	}
	most := patience
	if !r.been {
		most = haste
	}
	most = min(most<<min(r.vain/len(r.ways), 5), patience<<3)
	switch gone := now.Sub(r.lost); {
	case gone >= most:
		r.vain++
		if r.at == 0 {
			r.back = now.Add(r.later())
		}
		r.take((r.at+1)%len(r.ways), now)
		r.lost = now
		r.use(r.ways[r.at])
		return move
	case gone >= most/2 && !r.shaken:
		r.shaken = true
		return shake
	}
	return stay
}

func (r *routes) take(at int, now time.Time) {
	r.at, r.since, r.lost, r.shaken = at, now, time.Time{}, false
}

func (r *routes) later() time.Duration {
	r.wait = min(max(again, r.wait*5), seldom)
	return r.wait
}

// way is a default route: the network it leads out by, and of what kind.
type way struct {
	name                    string
	tunnel, scoped, gateway bool
}

// beneath picks the networks under a tunnel from a machine's default routes.
// Some tunnels cover the default route with two halves instead of taking it,
// but those leave the system's own choice of network as it was.
func beneath(all []way) []string {
	if !slices.ContainsFunc(all, func(w way) bool { return w.tunnel && !w.scoped }) {
		return nil
	}
	var names []string
	for _, w := range all {
		if !w.tunnel && w.gateway && !slices.Contains(names, w.name) {
			names = append(names, w.name)
		}
	}
	return names
}
