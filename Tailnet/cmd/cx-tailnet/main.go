// cx-tailnet is started by cxd and ends with it.
package main

import (
	"flag"
	"io"
	"log"
	"net"
	"os"
	"os/signal"
	"syscall"

	"app.conterm-x/tailnet/core"
)

func main() {
	log.SetFlags(0)
	log.SetPrefix("cx-tailnet: ")
	if len(os.Args) > 1 && os.Args[1] == "pair" {
		servePairs(os.Args[2:])
		return
	}
	dir := flag.String("dir", "", "where the sign-in is kept")
	socket := flag.String("socket", "", "where to take requests")
	host := flag.String("hostname", "conterm-x", "this machine's name on the tailnet")
	control := flag.String("control-url", "", "a control server other than Tailscale's")
	deliver := flag.String("deliver", "", "the socket callers are handed to")
	verbose := flag.Bool("verbose", false, "for developers: print what Tailscale's library says, private parts included")
	flag.Parse()
	if *verbose {
		core.Logf = log.Printf
	}
	if *dir == "" || *socket == "" || flag.NArg() > 0 {
		flag.Usage()
		os.Exit(2)
	}
	c, err := core.New(*dir, *host, *control, *deliver)
	if err != nil {
		log.Fatal(err)
	}
	if fi, err := os.Lstat(*socket); err == nil {
		if fi.Mode()&os.ModeSocket == 0 {
			log.Fatal("something that is not a socket is at the socket's path")
		}
		os.Remove(*socket)
	}
	old := syscall.Umask(0o177)
	l, err := net.Listen("unix", *socket)
	syscall.Umask(old)
	if err != nil {
		log.Fatal(err)
	}
	end := func() { l.Close(); c.Stop(); os.Exit(0) }
	go func() { io.Copy(io.Discard, os.Stdin); end() }()
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGTERM, syscall.SIGINT)
	go func() { <-sig; end() }()
	for {
		conn, err := l.Accept()
		if err != nil {
			select {}
		}
		go c.Serve(conn)
	}
}
