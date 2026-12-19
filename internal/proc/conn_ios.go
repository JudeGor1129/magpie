//go:build ios

package proc

import (
	"errors"
	"net/netip"
)

// iOS does not expose a supported API for enumerating other apps' TCP sockets.
func connOwner(netip.AddrPort, netip.AddrPort) (int, error) {
	return 0, errors.ErrUnsupported
}

func parent(int) int { return 0 }
