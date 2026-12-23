package main

import (
	"crypto/rand"
	"errors"
	"flag"
	"io/fs"
	"log"
	"net"
	"os"
	"os/signal"
	"strconv"
	"syscall"

	"app.conterm-x/tailnet/pair"
	"encoding/json"
)

// servePairs lets paired devices in, over any network. What it may do comes
// in on stdin, and it ends when that does.
func servePairs(args []string) {
	f := flag.NewFlagSet("pair", flag.ExitOnError)
	key := f.String("key", "", "the file with this machine's key")
	port := f.Int("port", 0, "where to listen")
	deliver := f.String("deliver", "", "the socket callers are handed to")
	f.Parse(args)
	if *key == "" || *port <= 0 || *deliver == "" || f.NArg() > 0 {
		f.Usage()
		os.Exit(2)
	}
	open := func() (net.Conn, error) { return net.Dial("unix", *deliver) }
	tell := func(e pair.Event) {
		if c, err := open(); err == nil {
			json.NewEncoder(c).Encode(e)
			c.Close()
		}
	}
	fail := func(err error) {
		tell(pair.Event{Problem: err.Error()})
		log.Fatal(err)
	}
	seed, err := seedAt(*key)
	if err != nil {
		fail(err)
	}
	s, err := pair.NewServer(seed, open)
	if err != nil {
		fail(err)
	}
	l, err := net.Listen("tcp", ":"+strconv.Itoa(*port))
	if errors.Is(err, syscall.EADDRINUSE) {
		err = errors.New("port " + strconv.Itoa(*port) + " is taken")
	}
	if err != nil {
		fail(err)
	}
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGTERM, syscall.SIGINT)
	go func() { <-sig; os.Exit(0) }()
	go func() { s.Control(os.Stdin); os.Exit(0) }()
	tell(pair.Event{Key: s.ID(), Port: *port, Hosts: pair.Hosts()})
	log.Fatal(s.Serve(l))
}

func seedAt(path string) ([]byte, error) {
	b, err := os.ReadFile(path)
	if err == nil {
		if len(b) != 32 {
			return nil, errors.New("this machine's key can't be read: " + path)
		}
		return b, nil
	}
	if !errors.Is(err, fs.ErrNotExist) {
		return nil, err
	}
	b = make([]byte, 32)
	rand.Read(b)
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return nil, err
	}
	if _, err = f.Write(b); err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		os.Remove(path)
		return nil, err
	}
	return b, nil
}
