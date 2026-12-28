#!/usr/bin/env python3
"""
Progressive WebTransport 1 KB/s Heartbeat Benchmark (aioquic client)
====================================================================
Opens N concurrent WebTransport sessions, each sending & receiving a
configurable payload (default 1024 B) every second for D seconds.

Example:
  python3 tools/wt_heartbeat_bench.py --url https://192.168.50.2:443/echo \
    --conns 10 --duration 10 --payload-bytes 1024 --mode datagram
"""
from __future__ import annotations

import argparse
import asyncio
from contextlib import asynccontextmanager
import socket
import ssl
import statistics
import sys
import time
from urllib.parse import urlparse

sys.path.insert(0, "/Users/sam/Documents/NakedWebTransport/tools")
from aioquic.asyncio import connect
from aioquic.quic.configuration import QuicConfiguration
from aioquic.quic.connection import QuicConnection
from wt_cli_client import WTClientProtocol, encode_close_capsule


@asynccontextmanager
async def connect_from_ip(host: str, port: int, local_ip: str, cfg: QuicConfiguration):
    loop = asyncio.get_running_loop()
    quic = QuicConnection(configuration=cfg)
    transport, proto = await loop.create_datagram_endpoint(
        lambda: WTClientProtocol(quic),
        local_addr=(local_ip, 0),
        family=socket.AF_INET,
    )
    try:
        proto.connect((host, port))
        await proto.wait_connected()
        yield proto
    finally:
        proto.close()
        await proto.wait_closed()
        transport.close()


def pct(vals: list[float], p: float) -> float:
    s = sorted(vals)
    idx = min(len(s) - 1, max(0, int(round((p / 100.0) * (len(s) - 1)))))
    return s[idx]


async def worker(
    wid: int,
    host: str,
    port: int,
    path: str,
    origin: str,
    payload_bytes: int,
    duration_s: float,
    mode: str,
    interval_s: float,
    rtts: list[float],
    stats: dict[str, int],
    sem: asyncio.Semaphore,
    local_ip: str | None = None,
) -> None:
    cfg = QuicConfiguration(alpn_protocols=["h3"], is_client=True, verify_mode=ssl.CERT_NONE)
    async with sem:
        try:
            ctx = (
                connect_from_ip(host, port, local_ip, cfg)
                if local_ip
                else connect(host, port, configuration=cfg, create_protocol=WTClientProtocol)
            )
            async with ctx as proto:
                st = await proto.open_session(f"{host}:{port}", path, origin)
                if st != "200":
                    stats["conn_fail"] += 1
                    return
                stats["conn_ok"] += 1
                msg = (f"w{wid:05d}:".encode() + (b"X" * payload_bytes))[:payload_bytes]
                end_t = time.monotonic() + duration_s
                while time.monotonic() < end_t:
                    t0 = time.perf_counter()
                    try:
                        if mode == "datagram":
                            proto._h3.send_datagram(proto.session_id, msg)
                            proto.transmit()
                            got = await asyncio.wait_for(proto.datagrams.get(), timeout=2.0)
                        else:
                            sid = proto._h3.create_webtransport_stream(proto.session_id, is_unidirectional=False)
                            proto.stream_done[sid] = asyncio.Event()
                            proto._quic.send_stream_data(sid, msg, end_stream=True)
                            proto.transmit()
                            await asyncio.wait_for(proto.stream_done[sid].wait(), timeout=2.0)
                            got = proto.stream_data.get(sid, b"")
                        dt_ms = (time.perf_counter() - t0) * 1000.0
                        if got == msg:
                            rtts.append(dt_ms)
                            stats["msg_ok"] += 1
                            stats["bytes"] += len(msg) + len(got)
                        else:
                            stats["msg_err"] += 1
                    except Exception:
                        stats["msg_err"] += 1
                    rem = interval_s - (time.perf_counter() - t0)
                    if rem > 0:
                        await asyncio.sleep(rem)
                cap = encode_close_capsule(0, b"done")
                proto._quic.send_stream_data(proto.session_id, cap, end_stream=True)
                proto.transmit()
        except Exception:
            stats["conn_fail"] += 1


async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--conns", type=int, default=10)
    ap.add_argument("--duration", type=float, default=10.0)
    ap.add_argument("--payload-bytes", type=int, default=1024)
    ap.add_argument("--interval", type=float, default=1.0)
    ap.add_argument("--ramp-rate", type=float, default=200.0, help="New connections per second (0=instant burst)")
    ap.add_argument("--mode", choices=["datagram", "bidi"], default="bidi")
    ap.add_argument("--origin", default="https://nakedinfra.dev")
    ap.add_argument("--local-ip", default=None, help="Bind client UDP socket to a specific local IPv4 alias")
    args = ap.parse_args()

    u = urlparse(args.url)
    host = u.hostname or "192.168.50.2"
    port = u.port or 443
    path = u.path or "/echo"

    rtts: list[float] = []
    stats = {"conn_ok": 0, "conn_fail": 0, "msg_ok": 0, "msg_err": 0, "bytes": 0}
    sem = asyncio.Semaphore(max(1, args.conns))

    t0 = time.perf_counter()
    async def launch(i: int) -> None:
        if args.ramp_rate > 0 and i > 0:
            await asyncio.sleep(i / args.ramp_rate)
        await worker(i, host, port, path, args.origin, args.payload_bytes, args.duration, args.mode, args.interval, rtts, stats, sem, args.local_ip)

    await asyncio.gather(*[launch(i) for i in range(args.conns)])
    elapsed = max(0.001, time.perf_counter() - t0)
    mbps = (stats["bytes"] * 8.0) / (elapsed * 1_000_000.0)
    mps = stats["msg_ok"] / elapsed

    print(f"=== NakedWT Heartbeat Benchmark ({host}:{port}, mode={args.mode}) ===")
    print(f"  conns_ok={stats['conn_ok']}/{args.conns} conn_fail={stats['conn_fail']} payload={args.payload_bytes}B interval={args.interval}s")
    print(f"  msg_ok={stats['msg_ok']} msg_err={stats['msg_err']} rate={mps:.1f} msg/s goodput={mbps:.2f} Mbps (RX+TX)")
    if rtts:
        print(
            f"  RTT: min={min(rtts):.2f} ms | p50={pct(rtts,50):.2f} ms | "
            f"p95={pct(rtts,95):.2f} ms | p99={pct(rtts,99):.2f} ms | "
            f"max={max(rtts):.2f} ms | mean={statistics.mean(rtts):.2f} ms"
        )


if __name__ == "__main__":
    asyncio.run(main())
