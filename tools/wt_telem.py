#!/usr/bin/env python3
"""Pull live bare-metal telemetry from NakedWebTransport over UDP :9443."""
import argparse, socket, time

ap = argparse.ArgumentParser()
ap.add_argument("--host", default="192.168.50.2")
ap.add_argument("--port", type=int, default=9443)
ap.add_argument("--watch", action="store_true")
ap.add_argument("--interval", type=float, default=1.0)
args = ap.parse_args()

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(2.0)

while True:
    try:
        s.sendto(b"TELEM", (args.host, args.port))
        deadline = time.monotonic() + 2.0
        while True:
            rem = deadline - time.monotonic()
            if rem <= 0:
                raise socket.timeout
            s.settimeout(rem)
            data, addr = s.recvfrom(2048)
            # Ignore stray UDP packets from recently reused ephemeral ports
            # (e.g. QUIC v1 replies arriving from :443 under 10K churn).
            if addr == (args.host, args.port) and data.startswith(b"[TELEM]"):
                break
        if args.watch:
            print("\033[2J\033[H", end="")
        print(f"=== NakedWT Live Telemetry ({args.host}:{args.port}) ===")
        print(data.decode("ascii", errors="replace"))
    except socket.timeout:
        print(f"[timeout] no reply from {args.host}:{args.port}")
    if not args.watch:
        break
    time.sleep(args.interval)
