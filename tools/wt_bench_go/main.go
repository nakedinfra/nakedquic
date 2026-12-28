// Lightweight native Go WebTransport / QUIC load generator for NakedWT.
// Supports binding across multiple local IPv4 aliases (--local-ips) to
// exceed macOS's 16,384 ephemeral UDP port limit per source IP.
package main

import (
	"context"
	"crypto/tls"
	"flag"
	"fmt"
	"io"
	"net"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/quic-go/quic-go"
	"github.com/quic-go/quic-go/quicvarint"
)

func encodeConnectRequest(authority, path, origin string) []byte {
	// QPACK static-table-encoded HEADERS frame (prefix 00 00) matching
	// NakedQUIC HTTP/3 parser (same layout as wt_cli_client.py / aioquic).
	var kv [][2]string
	kv = append(kv,
		[2]string{":method", "CONNECT"},
		[2]string{":protocol", "webtransport"},
		[2]string{":scheme", "https"},
		[2]string{":authority", authority},
		[2]string{":path", path},
		[2]string{"origin", origin},
	)
	var block []byte
	block = append(block, 0x00, 0x00) // Required Insert Count=0, Delta Base=0
	for _, pair := range kv {
		block = appendLiteralNoRef(block, pair[0], pair[1])
	}
	var frame []byte
	frame = quicvarint.Append(frame, 0x01) // HEADERS frame type
	frame = quicvarint.Append(frame, uint64(len(block)))
	frame = append(frame, block...)
	return frame
}

func appendPrefixedInt(dst []byte, prefix byte, prefixBits uint, val uint64) []byte {
	max := uint64((1 << prefixBits) - 1)
	if val < max {
		return append(dst, prefix|byte(val))
	}
	dst = append(dst, prefix|byte(max))
	val -= max
	for val >= 128 {
		dst = append(dst, byte((val&0x7f)|0x80))
		val >>= 7
	}
	return append(dst, byte(val))
}

func appendLiteralNoRef(dst []byte, name, value string) []byte {
	// RFC 9204 Section 4.5.6: Literal Field Line with Literal Name (0010 N=0 H=0)
	dst = appendPrefixedInt(dst, 0x20, 3, uint64(len(name)))
	dst = append(dst, name...)
	dst = appendPrefixedInt(dst, 0x00, 7, uint64(len(value)))
	dst = append(dst, value...)
	return dst
}

func buildWTSettingsFrame() []byte {
	// HTTP/3 control stream type (0x00) + SETTINGS frame (0x04) enabling
	// CONNECT protocol (0x08), H3 DATAGRAM (0x33), and WT max sessions (0xc671706a).
	var p []byte
	p = quicvarint.Append(p, 0x08)
	p = quicvarint.Append(p, 1)
	p = quicvarint.Append(p, 0x33)
	p = quicvarint.Append(p, 1)
	p = quicvarint.Append(p, 0xc671706a)
	p = quicvarint.Append(p, 1)

	var out []byte
	out = quicvarint.Append(out, 0x00) // control stream type
	out = quicvarint.Append(out, 0x04) // SETTINGS frame type
	out = quicvarint.Append(out, uint64(len(p)))
	out = append(out, p...)
	return out
}

func openWTBidiPayload(sessionID uint64, payload []byte) []byte {
	// WebTransport bidi stream prefix: 0x41 + varint(sessionID) + payload
	var out []byte
	out = quicvarint.Append(out, 0x41)
	out = quicvarint.Append(out, sessionID)
	out = append(out, payload...)
	return out
}

func hasStatus200(resp []byte) bool {
	// Look for QPACK indexed :status=200 (0xD9) or literal "200" inside HEADERS frame.
	if len(resp) < 3 {
		return false
	}
	for i := 0; i < len(resp); i++ {
		if resp[i] == 0xD9 {
			return true
		}
	}
	return strings.Contains(string(resp), "200")
}

func pct(sorted []float64, p float64) float64 {
	if len(sorted) == 0 {
		return 0
	}
	idx := int((p/100.0)*float64(len(sorted)-1) + 0.5)
	if idx < 0 {
		idx = 0
	}
	if idx >= len(sorted) {
		idx = len(sorted) - 1
	}
	return sorted[idx]
}

func main() {
	host := flag.String("host", "192.168.50.2", "Server IP")
	port := flag.Int("port", 443, "Server UDP port")
	path := flag.String("path", "/echo", "WebTransport path")
	origin := flag.String("origin", "https://nakedinfra.dev", "Origin header")
	conns := flag.Int("conns", 1000, "Total concurrent WebTransport sessions")
	duration := flag.Duration("duration", 15*time.Second, "Hold/heartbeat duration per session")
	interval := flag.Duration("interval", 5*time.Second, "Heartbeat interval (0 = hold idle)")
	payloadBytes := flag.Int("payload-bytes", 64, "Heartbeat payload size in bytes")
	rampRate := flag.Float64("ramp-rate", 500, "New connections per second")
	localIPs := flag.String("local-ips", "192.168.50.10,192.168.50.11,192.168.50.12,192.168.50.13,192.168.50.14,192.168.50.15,192.168.50.16,192.168.50.17", "Comma-separated local IPv4 aliases")
	flag.Parse()

	ips := strings.Split(*localIPs, ",")
	if len(ips) == 0 || (len(ips) == 1 && ips[0] == "") {
		ips = []string{"0.0.0.0"}
	}
	// Pre-create one quic.Transport per local IP alias (reuses one UDP socket? No,
	// we need distinct ephemeral ports per connection so each goroutine binds :0).
	serverAddr := &net.UDPAddr{IP: net.ParseIP(*host), Port: *port}
	authority := fmt.Sprintf("%s:%d", *host, *port)
	settingsBytes := buildWTSettingsFrame()
	connectFrame := encodeConnectRequest(authority, *path, *origin)
	basePayload := make([]byte, *payloadBytes)
	for i := range basePayload {
		basePayload[i] = 'X'
	}

	tlsCfg := &tls.Config{
		InsecureSkipVerify: true,
		NextProtos:         []string{"h3"},
		ServerName:         *host,
	}
	quicCfg := &quic.Config{
		MaxIdleTimeout:                 180 * time.Second,
		KeepAlivePeriod:                22 * time.Second,
		InitialStreamReceiveWindow:     16 * 1024,
		MaxStreamReceiveWindow:         16 * 1024,
		InitialConnectionReceiveWindow: 32 * 1024,
		MaxConnectionReceiveWindow:     32 * 1024,
		EnableDatagrams:                true,
	}

	var connOK, connFail, connLive, msgOK, msgErr int64
	var rttMu sync.Mutex
	rtts := make([]float64, 0, min(*conns*4, 500000))

	var wg sync.WaitGroup
	start := time.Now()
	gap := time.Duration(0)
	if *rampRate > 0 {
		gap = time.Duration(float64(time.Second) / *rampRate)
	}

	// Progress printer
	doneProg := make(chan struct{})
	go func() {
		tk := time.NewTicker(2 * time.Second)
		defer tk.Stop()
		for {
			select {
			case <-doneProg:
				return
			case <-tk.C:
				fmt.Printf("[go-bench] t=%.0fs live=%d ok=%d fail=%d msg_ok=%d msg_err=%d\n",
					time.Since(start).Seconds(),
					atomic.LoadInt64(&connLive),
					atomic.LoadInt64(&connOK),
					atomic.LoadInt64(&connFail),
					atomic.LoadInt64(&msgOK),
					atomic.LoadInt64(&msgErr))
			}
		}
	}()

	for i := 0; i < *conns; i++ {
		if gap > 0 && i > 0 {
			target := start.Add(time.Duration(i) * gap)
			if d := time.Until(target); d > 0 {
				time.Sleep(d)
			}
		}
		lip := net.ParseIP(strings.TrimSpace(ips[i%len(ips)]))
		wg.Add(1)
		go func(id int, localIP net.IP) {
			defer wg.Done()
			udpConn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: localIP, Port: 0})
			if err != nil {
				atomic.AddInt64(&connFail, 1)
				return
			}
			_ = udpConn.SetReadBuffer(16384)
			_ = udpConn.SetWriteBuffer(16384)
			defer udpConn.Close()
			tr := &quic.Transport{Conn: udpConn}
			defer tr.Close()

			ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			conn, err := tr.Dial(ctx, serverAddr, tlsCfg, quicCfg)
			cancel()
			if err != nil {
				atomic.AddInt64(&connFail, 1)
				return
			}
			defer conn.CloseWithError(0, "")

			// Send HTTP/3 control stream SETTINGS
			ctrl, err := conn.OpenUniStream()
			if err == nil {
				_, _ = ctrl.Write(settingsBytes)
			}

			// Open Extended CONNECT WebTransport session
			cs, err := conn.OpenStream()
			if err != nil {
				atomic.AddInt64(&connFail, 1)
				return
			}
			sessID := uint64(cs.StreamID())
			if _, err := cs.Write(connectFrame); err != nil {
				atomic.AddInt64(&connFail, 1)
				return
			}
			_ = cs.SetReadDeadline(time.Now().Add(8 * time.Second))
			resp := make([]byte, 256)
			n, err := cs.Read(resp)
			if err != nil && err != io.EOF {
				atomic.AddInt64(&connFail, 1)
				return
			}
			if !hasStatus200(resp[:n]) {
				atomic.AddInt64(&connFail, 1)
				return
			}

			atomic.AddInt64(&connOK, 1)
			atomic.AddInt64(&connLive, 1)
			defer atomic.AddInt64(&connLive, -1)

			endAt := time.Now().Add(*duration)
			if *interval <= 0 {
				time.Sleep(*duration)
				return
			}
			for time.Now().Before(endAt) {
				t0 := time.Now()
				st, err := conn.OpenStream()
				if err != nil {
					atomic.AddInt64(&msgErr, 1)
					time.Sleep(*interval)
					continue
				}
				frame := openWTBidiPayload(sessID, basePayload)
				_ = st.SetWriteDeadline(time.Now().Add(3 * time.Second))
				_, err = st.Write(frame)
				_ = st.Close()
				if err != nil {
					atomic.AddInt64(&msgErr, 1)
					time.Sleep(*interval)
					continue
				}
				_ = st.SetReadDeadline(time.Now().Add(3 * time.Second))
				buf, err := io.ReadAll(st)
				if err == nil && len(buf) >= len(basePayload) {
					dt := float64(time.Since(t0).Microseconds()) / 1000.0
					atomic.AddInt64(&msgOK, 1)
					if id%10 == 0 || *conns <= 2000 {
						rttMu.Lock()
						if len(rtts) < cap(rtts) {
							rtts = append(rtts, dt)
						}
						rttMu.Unlock()
					}
				} else {
					atomic.AddInt64(&msgErr, 1)
				}
				if rem := *interval - time.Since(t0); rem > 0 {
					time.Sleep(rem)
				}
			}
		}(i, lip)
	}

	wg.Wait()
	close(doneProg)

	elapsed := time.Since(start).Seconds()
	sort.Float64s(rtts)
	fmt.Printf("=== NakedWT Go Bench Summary (conns=%d, elapsed=%.1fs) ===\n", *conns, elapsed)
	fmt.Printf("  conns_ok=%d/%d (%.1f%%) conn_fail=%d\n", connOK, *conns, 100.0*float64(connOK)/float64(*conns), connFail)
	fmt.Printf("  msg_ok=%d msg_err=%d rate=%.1f msg/s\n", msgOK, msgErr, float64(msgOK)/elapsed)
	if len(rtts) > 0 {
		fmt.Printf("  RTT (sampled=%d): min=%.2f ms | p50=%.2f ms | p95=%.2f ms | p99=%.2f ms | max=%.2f ms\n",
			len(rtts), rtts[0], pct(rtts, 50), pct(rtts, 95), pct(rtts, 99), rtts[len(rtts)-1])
	}
}
