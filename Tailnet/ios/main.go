// The same core inside an app, which can't start other programs.
package main

import "C"

import (
	"sync"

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
	conn, fd := socketpair()
	if conn == nil {
		return -1
	}
	go c.Serve(conn)
	return C.int(fd)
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
