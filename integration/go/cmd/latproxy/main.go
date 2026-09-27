// Command latproxy is a TCP proxy that emulates a WAN link for transfer
// benchmarks (client/packages/buffer_core/tool/bench): every byte is
// delivered rtt/2 after it was read, per direction, optionally serialized at
// a bandwidth cap. Settings apply to all connections at once and can be
// changed at runtime with lines on stdin:
//
//	rtt=60ms rate=100   (rate in Mbit/s, 0 = unlimited)
//
//	latproxy --target 127.0.0.1:7443 [--listen 127.0.0.1:0] [--rtt 20ms] [--rate 0]
//
// Prints "listening <addr>" on stdout once ready and "ok" after each
// settings line.
package main

import (
	"bufio"
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
)

var (
	halfRTT atomic.Int64 // nanoseconds
	rateBps atomic.Int64 // bytes per second, 0 = unlimited
)

// maxInFlight bounds bytes read but not yet delivered per direction (the
// emulated link's buffer); beyond it the reader stops, like a full pipe.
const maxInFlight = 64 << 20

type segment struct {
	data []byte
	at   time.Time
}

func main() {
	listen := flag.String("listen", "127.0.0.1:0", "listen address")
	target := flag.String("target", "", "upstream address")
	rtt := flag.Duration("rtt", 0, "round-trip time added")
	rate := flag.Float64("rate", 0, "bandwidth cap per direction, Mbit/s (0 = none)")
	flag.Parse()
	if *target == "" {
		log.Fatal("--target required")
	}
	set(*rtt, *rate)
	ln, err := net.Listen("tcp", *listen)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("listening %s\n", ln.Addr())
	go control()
	for {
		c, err := ln.Accept()
		if err != nil {
			log.Fatal(err)
		}
		go handle(c, *target)
	}
}

func set(rtt time.Duration, mbit float64) {
	halfRTT.Store(int64(rtt / 2))
	rateBps.Store(int64(mbit * 1e6 / 8))
}

func control() {
	sc := bufio.NewScanner(os.Stdin)
	for sc.Scan() {
		rtt, mbit := time.Duration(halfRTT.Load()*2), float64(rateBps.Load())*8/1e6
		for _, kv := range strings.Fields(sc.Text()) {
			k, v, _ := strings.Cut(kv, "=")
			switch k {
			case "rtt":
				if d, err := time.ParseDuration(v); err == nil {
					rtt = d
				}
			case "rate":
				if f, err := strconv.ParseFloat(v, 64); err == nil {
					mbit = f
				}
			}
		}
		set(rtt, mbit)
		fmt.Println("ok")
	}
	os.Exit(0)
}

func handle(c net.Conn, target string) {
	u, err := net.Dial("tcp", target)
	if err != nil {
		c.Close()
		return
	}
	for _, x := range []net.Conn{c, u} {
		if t, ok := x.(*net.TCPConn); ok {
			t.SetNoDelay(true)
		}
	}
	done := make(chan struct{}, 2)
	go pipe(u, c, done)
	go pipe(c, u, done)
	<-done
	c.Close()
	u.Close()
	<-done
}

func pipe(dst, src net.Conn, done chan<- struct{}) {
	defer func() { done <- struct{}{} }()
	q := make(chan segment, 1<<16)
	var inFlight atomic.Int64
	wake := make(chan struct{}, 1)
	go func() {
		defer close(q)
		var busyUntil time.Time // link serialization (rate cap)
		for {
			for inFlight.Load() > maxInFlight {
				<-wake
			}
			buf := make([]byte, 32<<10)
			n, err := src.Read(buf)
			if n > 0 {
				now := time.Now()
				at := now
				if r := rateBps.Load(); r > 0 {
					if busyUntil.Before(now) {
						busyUntil = now
					}
					busyUntil = busyUntil.Add(time.Duration(float64(n) / float64(r) * 1e9))
					at = busyUntil
				}
				inFlight.Add(int64(n))
				q <- segment{buf[:n], at.Add(time.Duration(halfRTT.Load()))}
			}
			if err != nil {
				return
			}
		}
	}()
	for s := range q {
		if d := time.Until(s.at); d > 0 {
			time.Sleep(d)
		}
		_, err := dst.Write(s.data)
		inFlight.Add(-int64(len(s.data)))
		select {
		case wake <- struct{}{}:
		default:
		}
		if err != nil {
			return
		}
	}
	if t, ok := dst.(*net.TCPConn); ok {
		t.CloseWrite()
	}
}
