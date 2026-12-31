# Physical Bare-Metal Benchmark: Dell Intel `I219-LM` (Commit `564b788`)

Measured directly over point-to-point Ethernet (`192.168.50.1/24` single 16 GB macOS client → `192.168.50.2:443` bare-metal Dell laptop) running **NakedQUIC / NakedWebTransport** commit **`564b788`**.

## Hardware, Firmware & Build Config (`564b788`)
- **NIC:** Intel `I219-LM` (`0x8086:0x0D4E`, `id=32902:3406`, `LU=1`)
- **CPU:** 8 cores detected & online (`det=8, on=8`), die temp `97–98°C` under sustained load
- **RAM:** `24,049 MB` (`max_c=999,999`, `map_mb=14,928 MB`, `cb=12,816 B` per connection slot)
- **Kernel:** `nakedwt_kernel.elf` (`465 KB`, `15 MB` UEFI Multiboot2 ISO)
- **Software stack:** Zero OS, zero Linux, zero libc, zero OpenSSL, zero `malloc` (pure SPARK/Ada + `SPARKNaCl` + `NakedCore`)
- **Active optimizations:** Runtime CPUID-gated `AES-NI` + `PCLMULQDQ` `GHASH`, dual-ring 1-RTT priority (`Fast_Ring=1,024`, `HS_Ring=256`), targeted `-O2` Curve25519/Ed25519, dedicated Core 0 nonstop NIC RX poller (`Rx_Burst=64`), `500 ms` `Tick_Connections` interval, SplitMix 32-bit avalanche steering across Cores `1..7`, `512K CID_Hash_Buckets` per core
- **ICMP baseline:** `0.698 ms` min / `0.720 ms` avg / `0.742 ms` max (`0.0%` loss)

## 1. Single-Connection WebTransport (`wt_cli_client.py --scenario all`)
| Scenario | Result |
|---|---:|
| `connect` (cold TLS 1.3 + HTTP/3 `:status=200`) | **`1.26 ms`** |
| `datagram` RTT | **`0.57 ms`** |
| `bidi` stream RTT | **`0.98 ms`** |
| `uni` + `close` (`CLOSE_WT_SESSION` capsule, `15 B`) | **PASS** |

## 2. Live Scale Benchmarks (`tools/wt_bench_rs`, Single 16 GB Mac, `256` Endpoints)

| Test | Simultaneously Live | Active Echoes | Mac RSS | Rate & Per-Packet Latency | Dell CPU (`c0..c7`) | Server Counters |
|---|---:|---:|---:|---:|---|---|
| **`500,000`** (`500/s` ramp, `1,000` active `1 KB/s` + `499,000` hb, `28s` keepalive) | **`500,000 / 500,000` (100.000%, `fail = 0`)** | `msg_ok = 7,082` / `msg_err = 0` *(pre-`MAX_STREAMS` window)* | **`2.49 GB`** | `20,188 pps` · **`avg_us = 8 µs`** · **`max_us = 68 µs`** | `c0=0%`, `c1..c7=5%–11%` (`5/7/5/11/8/5/10`) | `17,169,437` RX / `15,134,406` TX · `err = 0`, `MPC = 0`, `TXD = 0`, `qd = 14,222` *(frozen from ramp)* |
| **`999,999` target** (`500/s` ramp, `100,000` active `64 B` + `899,999` hb, `28s` keepalive) | **`709,803`** (`live = 708,857` client / `conns = 709,803` server @ `t=1418s`, `fail = 0`, `hs = 1,209,439`) | **`712,690` OK / `348` err (`0.048%`)** @ `t=1418s` *(`0` err before Mac swap)* | `1.68–5.32 GB` *(hit swap @ `t=1418s`)* | `51,143 pps` · **`avg_us = 29 µs`** · `max_us = 5,486 µs` *(with ongoing `500/s` handshakes)* | `c0=0%`, `c1..c7=24%–38%` (`25/33/28/28/24/32/38`) | `59,458,579` RX / `48,206,780` TX *(`44 min` uptime, no reboot)* · `err = 0`, `TXD = 0`, `MPC = 1,900` *(peak burst; `0` after reap)*, `qd = 15,566` *(`+1,344` from `14,222`)* |

### Notes on the 1M Target Run
- **Clean reap after client swap:** When the single 16 GB Mac hit swap right after `t=1418s` and stalled keepalives past 30s, the Dell server cleanly reaped all sessions back to **`conns = 0`, `c0..c7 = 0%`, `MPC = 0`, `TXD = 0`, `err = 0`**.
- **Die temperature:** `98°C` on the 500K run; `97–98°C` on the 1M target run.
- **Headroom:** At `709,803` live sessions, Cores `1..7` still had **`~62%–76%` CPU free** and **`290,196` open slots** (`max_c = 999,999`).

## Reproducibility
```bash
# Build Dell UEFI Multiboot2 ISO
NAKEDWT_IP=192.168.50.2 NAKEDWT_ISO_NAME=nakedwt_uefi.iso ./tools/build_baremetal_iso.sh

# Live telemetry
python3 tools/wt_telem.py --host 192.168.50.2 --watch

# Single-connection WebTransport smoke test
python3 /Users/sam/Documents/NakedWebTransport/tools/wt_cli_client.py \
  --url https://192.168.50.2:443/echo --scenario all --insecure

# High-scale Rust load generator (requires IP aliases 192.168.50.10..17)
cargo run --release --manifest-path tools/wt_bench_rs/Cargo.toml -- --help
```
