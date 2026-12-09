// wsbench drives a WebSocket server for benchmark/ws.sh. It is a port of
// http-kit's test/go/wsbench.go (Apache-2.0) from the retired
// code.google.com/p/go.net/websocket to golang.org/x/net/websocket, with its
// flags kept: -c connections, -n messages, -m message size.
//
// Two modes:
//
//	-mode echo  each connection writes an m-byte message and reads the echo,
//	            until n round trips are done; prints one RESULT line.
//	-mode idle  opens c connections and never reads from them, for -hold;
//	            the server's pushes pile up behind full TCP buffers.
package main

import (
	"flag"
	"fmt"
	"log"
	"os"
	"sync"
	"sync/atomic"
	"time"

	"golang.org/x/net/websocket"
)

var (
	url         = flag.String("url", "ws://127.0.0.1:8096/ws/echo", "server url")
	mode        = flag.String("mode", "echo", "echo or idle")
	concurrency = flag.Int("c", 100, "connections")
	total       = flag.Int("n", 400000, "round trips in all (echo)")
	messageSize = flag.Int("m", 512, "message size in bytes (echo)")
	hold        = flag.Duration("hold", 60*time.Second, "how long idle connections stay open")
)

func dial() *websocket.Conn {
	ws, err := websocket.Dial(*url, "", "http://127.0.0.1/")
	if err != nil {
		log.Fatal(err)
	}
	return ws
}

func echo() {
	var done, short int64
	msg := make([]byte, *messageSize)
	for i := range msg {
		msg[i] = 'A'
	}
	per := *total / *concurrency
	conns := make([]*websocket.Conn, *concurrency)
	for i := range conns {
		conns[i] = dial()
	}
	var wg sync.WaitGroup
	start := time.Now()
	for _, ws := range conns {
		wg.Add(1)
		go func(ws *websocket.Conn) {
			defer wg.Done()
			buf := make([]byte, *messageSize+1)
			for i := 0; i < per; i++ {
				if _, err := ws.Write(msg); err != nil {
					log.Fatal(err)
				}
				// one Read can return part of a frame; read until the echo is whole
				got := 0
				for got < *messageSize {
					n, err := ws.Read(buf[got:])
					if err != nil {
						log.Fatal(err)
					}
					got += n
				}
				if got != *messageSize {
					atomic.AddInt64(&short, 1)
				}
				atomic.AddInt64(&done, 1)
			}
		}(ws)
	}
	wg.Wait()
	secs := time.Since(start).Seconds()
	for _, ws := range conns {
		ws.Close()
	}
	rate := float64(done) / secs
	fmt.Printf("RESULT msgs=%d secs=%.2f msgs_per_s=%.0f mb_per_s=%.2f wrong_size=%d\n",
		done, secs, rate, rate*float64(*messageSize)/1024/1024, short)
}

func idle() {
	conns := make([]*websocket.Conn, *concurrency)
	for i := range conns {
		conns[i] = dial()
	}
	fmt.Printf("OPEN %d\n", len(conns))
	os.Stdout.Sync()
	time.Sleep(*hold)
	for _, ws := range conns {
		ws.Close()
	}
}

func main() {
	flag.Parse()
	switch *mode {
	case "echo":
		echo()
	case "idle":
		idle()
	default:
		log.Fatalf("unknown -mode %q", *mode)
	}
}
