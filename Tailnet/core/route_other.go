//go:build !darwin || ios

package core

// Elsewhere Tailscale's library finds the way by itself.
const steers = false

func under() []string { return nil }

func use(string) {}
