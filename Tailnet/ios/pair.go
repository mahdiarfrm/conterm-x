package main

import "C"

import (
	"context"
	"encoding/json"
	"net"
	"os"
	"syscall"

	"app.conterm-x/tailnet/pair"
)

// A connection to the paired computer that the request describes. Lines of
// JSON say how it goes; after the one that says it is through, the rest is
// the computer's.
//
//export cxpair_open
func cxpair_open(request *C.char) C.int {
	var q pair.Request
	if json.Unmarshal([]byte(C.GoString(request)), &q) != nil {
		return -1
	}
	conn, fd := socketpair()
	if conn == nil {
		return -1
	}
	go pair.Dial(context.Background(), q, conn)
	return C.int(fd)
}

func socketpair() (net.Conn, int) {
	p, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_STREAM, 0)
	if err != nil {
		return nil, -1
	}
	// A write to a closed end must be an error, not the end of the app.
	for _, fd := range p {
		syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_NOSIGPIPE, 1)
		syscall.CloseOnExec(fd)
	}
	f := os.NewFile(uintptr(p[0]), "control")
	conn, err := net.FileConn(f)
	f.Close()
	if err != nil {
		syscall.Close(p[1])
		return nil, -1
	}
	return conn, p[1]
}
