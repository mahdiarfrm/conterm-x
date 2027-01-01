// cx-tailnet is started by cxd, or by launchd for it, and ends with it.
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
	life := flag.String("life", "", "a socket of cxd's: when it hangs up there, or on standard input without one, this ends")
	inside := flag.Bool("inside-vpn", false, "leave by the system's route only, and so never around a VPN")
	verbose := flag.Bool("verbose", false, "for developers: print what Tailscale's library says, private parts included")
	flag.Parse()
	if *verbose {
		core.Logf = log.Printf
	}
	if *inside {
		core.StayInsideVPN()
	}
	if *dir == "" || *socket == "" || flag.NArg() > 0 {
		flag.Usage()
		os.Exit(2)
	}
	held := io.Reader(os.Stdin)
	if *life != "" {
		// First of all: one that comes too late is not wanted any more.
		conn, err := net.Dial("unix", *life)
		if err != nil {
			log.Fatal(err)
		}
		held = conn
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
	go func() { io.Copy(io.Discard, held); end() }()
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
