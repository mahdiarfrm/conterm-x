package core

import (
	"slices"
	"time"

	"tailscale.com/envknob"
	"tailscale.com/net/netns"
)

// patience is how long the node may be out of touch before it tries another
// way out. Changing networks alone takes a few seconds.
const patience = 15 * time.Second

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
// let it out through the tunnel only; that is found out by trying.
type routes struct {
	// The networks with a way out that are no tunnels, while a tunnel has the
	// default route. None without one: the system's choice is right then.
	under func() []string
	// Leaves by a network from now on, or by the system's route if it is "".
	use func(string)

	ways []string
	at   int
	lost time.Time
	// How often it has moved in vain. With no network at all there is no
	// point in moving on every time.
	vain int
}

// check is to be called every few seconds. It says whether the node leaves by
// another way than before. inTouch is asked only when there is a choice.
func (r *routes) check(now time.Time, inTouch func() bool) bool {
	was, first := "", r.ways == nil
	if !first {
		was = r.ways[r.at]
	}
	ways := append(slices.Clone(r.under()), "")
	switch {
	case !slices.Equal(ways, r.ways):
		// What was found out about one network says nothing about another.
		r.ways, r.at, r.lost, r.vain = ways, 0, time.Time{}, 0
	case len(ways) == 1:
	case inTouch():
		r.lost, r.vain = time.Time{}, 0
	case r.lost.IsZero():
		r.lost = now
	case now.Sub(r.lost) >= patience<<min(r.vain/len(ways), 3):
		r.at, r.lost = (r.at+1)%len(ways), now
		r.vain++
	}
	way := r.ways[r.at]
	if way == was && !first {
		return false
	}
	r.use(way)
	return true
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
