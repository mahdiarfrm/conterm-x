//go:build darwin && !ios

package core

import (
	"net"
	"syscall"

	"golang.org/x/net/route"
	"tailscale.com/net/netmon"
)

// steers: here a tunnel can have the default route, and the library follows it.
const steers = true

// under lists the networks that have a way out of their own while a tunnel
// has the default route, as the system lists them.
func under() ([]string, bool) {
	var rib []byte
	err := error(syscall.ENOMEM)
	// The table may grow between the question for its size and the one for it.
	for tries := 0; err != nil && tries < 4; tries++ {
		rib, err = route.FetchRIB(syscall.AF_UNSPEC, syscall.NET_RT_DUMP2, 0)
	}
	if err != nil {
		return nil, false
	}
	ms, err := route.ParseRIB(syscall.NET_RT_IFLIST2, rib)
	if err != nil {
		return nil, false
	}
	var ways []way
	for _, m := range ms {
		m, ok := m.(*route.RouteMessage)
		if !ok || m.Flags&syscall.RTF_UP == 0 || len(m.Addrs) <= syscall.RTAX_NETMASK || !isDefault(m.Addrs) {
			continue
		}
		i, err := net.InterfaceByIndex(m.Index)
		if err != nil || i.Flags&net.FlagUp == 0 {
			continue
		}
		ways = append(ways, way{
			name: i.Name, tunnel: i.Flags&net.FlagPointToPoint != 0,
			// The system keeps one for each network, and marks those that
			// are only for who asks for that network.
			scoped: m.Flags&syscall.RTF_IFSCOPE != 0, gateway: m.Flags&syscall.RTF_GATEWAY != 0,
		})
	}
	return beneath(ways), true
}

// by makes what is dialled leave by a network, whatever the system's route.
func by(name string) (func(network, address string, c syscall.RawConn) error, error) {
	i, err := net.InterfaceByName(name)
	if err != nil {
		return nil, err
	}
	return func(_, _ string, c syscall.RawConn) (err error) {
		if e := c.Control(func(fd uintptr) {
			err = syscall.SetsockoptInt(int(fd), syscall.IPPROTO_IP, syscall.IP_BOUND_IF, i.Index)
		}); e != nil {
			return e
		}
		return err
	}, nil
}

func isDefault(a []route.Addr) bool {
	switch d := a[syscall.RTAX_DST].(type) {
	case *route.Inet4Addr:
		if d.IP != [4]byte{} {
			return false
		}
	case *route.Inet6Addr:
		if d.IP != [16]byte{} {
			return false
		}
	default:
		return false
	}
	switch m := a[syscall.RTAX_NETMASK].(type) {
	case nil:
		return true
	case *route.Inet4Addr:
		return m.IP == [4]byte{}
	case *route.Inet6Addr:
		return m.IP == [16]byte{}
	}
	return false
}

// use makes Tailscale's library bind to a network. It takes the name of one
// that is there, and for any other goes by the system's route.
func use(name string) {
	if name == "" {
		name = "none"
	}
	netmon.UpdateLastKnownDefaultRouteInterface(name)
}
