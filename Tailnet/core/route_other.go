//go:build !darwin || ios

package core

import (
	"errors"
	"syscall"
)

// Elsewhere Tailscale's library finds the way by itself.
const steers = false

func under() ([]string, bool) { return nil, true }

func use(string) {}

func by(string) (func(string, string, syscall.RawConn) error, error) {
	return nil, errors.New("there is no choice here")
}
