// The same core inside an app, which can't start other programs.
package main

import "C"

import (
	"net"
	"os"
	"sync"
	"syscall"

	"app.conterm-x/tailnet/core"
)

var (
	mu  sync.Mutex
	one *core.Core
)

//export cxnet_start
func cxnet_start(dir, hostname, control *C.char) C.int {
	mu.Lock()
	defer mu.Unlock()
	if one != nil {
		return 0
	}
	url := ""
	if control != nil {
		url = C.GoString(control)
	}
	c, err := core.New(C.GoString(dir), C.GoString(hostname), url, "")
	if err != nil {
		return -1
	}
	one = c
	return 0
}

//export cxnet_connect
func cxnet_connect() C.int {
	mu.Lock()
	c := one
	mu.Unlock()
	if c == nil {
		return -1
	}
	p, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_STREAM, 0)
	if err != nil {
		return -1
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
		return -1
	}
	go c.Serve(conn)
	return C.int(p[1])
}

//export cxnet_stop
func cxnet_stop() {
	mu.Lock()
	c := one
	one = nil
	mu.Unlock()
	if c != nil {
		c.Stop()
	}
}

func main() {}
