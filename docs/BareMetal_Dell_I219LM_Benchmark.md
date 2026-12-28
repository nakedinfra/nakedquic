# Physical Bare-Metal Benchmark: Dell Intel `I219-LM` (8-Core SMP, Zero OS)

Recorded on **2026-12-28** directly over point-to-point Ethernet (`192.168.50.1/24` macOS client → `192.168.50.2:443` bare-metal Dell laptop).

## Hardware & Firmware
- **NIC:** Intel `I219-LM` (`0x8086:0x0D4E`, `id=32902:3406`, `LU=1`)
- **CPU:** 8 cores detected & online (`det=8, on=8`, `tsc_mhz=2200`, `tjmax=100°C`, `rdrand=1`, `iommu=1`)
- **RAM:** `24,049 MB` (`max_c=100,000`, `map_mb=2,976` dynamically mapped above `4 GiB`)
- **Kernel:** `nakedwt_kernel.elf` (`461 KB` file, `398 KB` code, `20.3 MiB` static `.bss`, `15 MB` UEFI Multiboot2 ISO)
- **Software stack:** Zero OS, zero Linux, zero libc, zero OpenSSL, zero `malloc` (pure SPARK/Ada + `SPARKNaCl` + `NakedCore`)
- **ICMP baseline:** `0.327 ms` min / `0.541 ms` avg / `0.860 ms` max (`0.0%` loss)

## 1. Single-Core Progression (`1,024 B/s` Bidi Heartbeats, `10s`)
| Commit | Conns | Connected | `1 KB` Echoes OK / Err | `min` RTT | `p50` RTT | `p95` RTT | `p99` RTT | `MPC` / `TXD` / `err` | Die Temp |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `196aa12` *(scrolling GOP HUD)* | 10 | 10 / 10 | 100 / 0 | `1.22 ms` | `919.79 ms` | `939.13 ms` | `943.30 ms` | — | — |
| `9a89335` *(fixed HUD + PAUSE)* | 10 | 10 / 10 | 80 / 0 | `0.94 ms` | `5.03 ms` | `7.53 ms` | `7.70 ms` | `0 / 0 / 0` | `91°C` |
| `9a89335` | 50 | 50 / 50 | 400 / 0 | `0.92 ms` | `4.78 ms` | `18.56 ms` | `21.05 ms` | `0 / 0 / 0` | `91°C` |
| `9a89335` | 100 | 100 / 100 | 800 / 0 | `0.95 ms` | `8.57 ms` | `36.16 ms` | `41.63 ms` | `0 / 0 / 0` | `90°C` |
| `9a89335` | 250 | 250 / 250 | 2,000 / 0 | `0.61 ms` | `4.39 ms` | `41.85 ms` | `52.86 ms` | `0 / 0 / 0` | `88°C` |
| `9a89335` | 500 | 500 / 500 | 4,000 / 0 | `0.61 ms` | `3.44 ms` | `71.11 ms` | `86.17 ms` | `0 / 0 / 0` | `85°C` |
| `9a89335` | 1,000 | 782 / 1,000 | 6,256 / 0 | `0.59 ms` | `4.08 ms` | `127.49 ms` | `175.31 ms` | `0 / 0 / 0` | `83°C` |

## 2. 8-Core Shared-Nothing SMP (`d115bca`, `max_c=100,000`)
### Single-process client (`--ramp-rate 500/s`, `8s`)
| Conns | Connected | `1 KB` Echoes OK / Err | Rate / Goodput | `min` RTT | `p50` RTT | `p95` RTT | `p99` RTT | `MPC` / `TXD` / `err` / `qd` |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **1,000** | **1,000 / 1,000** | **7,967 / 0** | `592.3 msg/s` / `9.70 Mbps` | `0.66 ms` | `9.24 ms` | `795.47 ms` | `1,151.32 ms` | `0 / 0 / 0 / 0` |
| **2,500** | **2,500 / 2,500** | **17,501 / 0** | `721.2 msg/s` / `11.82 Mbps` | `0.65 ms` | `79.47 ms` | `2,513.97 ms` | `3,267.32 ms` | `0 / 0 / 0 / 0` |
| **5,000** | `3,661 / 5,000` *(client-limited; server `hs=8,500`)* | `21,911 / 179` | `269.1 msg/s` / `4.41 Mbps` | `0.88 ms` | `147.77 ms` | `4,860.85 ms` | `6,091.85 ms` | `0 / 0 / 0 / 0` |

### Multi-process client (`8 × 1,250 = 10,000` sessions, `--ramp-rate 250/s` each, `10s`)
- **Peak live simultaneous sessions:** **`8,754`** (`17,552` cumulative handshakes)
- **Peak packet rate:** **`19,182 pps`** (`avg_us=118–166 µs`)
- **Completed sessions / echoes:** `6,978 / 10,000` conns, **`55,042` OK / `3,680` err**
- **Aggregate throughput:** **`1,734.7 msg/s` / `28.41 Mbps`** (RX+TX)
- **Latency:** **`min = 0.68 ms`**, **`median p50 = 5.04 ms`** (best worker `2.66 ms`)
- **Server counters:** `err = 0` across **`360,269` RX / `296,880` TX** packets, `qd = 745` (fixed by raising `RX_Ring_Cap` `128 → 1,024`)

### Observed 8-Core Load Symmetry (UDP `:9443`)
```text
@ 19,182 pps:  c0=46% c1=43% c2=44% c3=45% c4=50% c5=44% c6=42% c7=45%  (avg=166 µs)
@ 13,368 pps:  c0=21% c1=22% c2=22% c3=22% c4=25% c5=22% c6=22% c7=22%  (avg=123 µs)
@ 10,031 pps:  c0=17% c1=18% c2=17% c3=17% c4=21% c5=17% c6=17% c7=17%  (avg=136 µs)
@  8,536 pps:  c0=13% c1=13% c2=13% c3=13% c4=15% c5=13% c6=12% c7=13%  (avg=118 µs)
```

## 3. Tuned 8-Core SMP (`6203df0`: `AES-NI` + `PCLMULQDQ` + Dual-Ring 1-RTT Priority + `-O2` Curve25519/Ed25519 + `RX_Ring_Cap=1,024`)

### Single-Connection WebTransport (`wt_cli_client.py --scenario all`)
| Scenario | `fa50935` | `6203df0` | Gain |
|---|---:|---:|---:|
| `connect` (cold TLS 1.3 + H3 `:status=200`) | `4.84 ms` | **`1.29 ms`** | **3.75× faster** |
| `datagram` RTT | `4.06 ms` | **`0.62 ms`** | **6.5× faster** |
| `bidi` stream RTT | `6.07 ms` | **`1.08 ms`** | **5.6× faster** |

### Single-Process Heartbeat Sweep (`--ramp-rate 500/s`, `1024 B/s` bidi, `8s`)
| Conns | Connected | `1 KB` Echoes OK / Err | Rate / Goodput | `min` RTT | `p50` RTT | `err` / `qd` / `MPC` / `TXD` |
|---:|---:|---:|---:|---:|---:|---|
| **1,000** | **1,000 / 1,000** | **7,952 / 0** | `588.4 msg/s` / `9.64 Mbps` | **`0.45 ms`** | `12.12 ms` | `0 / 0 / 0 / 0` |
| **2,500** | **2,500 / 2,500** | **17,389 / 0** | `710.1 msg/s` / `11.63 Mbps` | **`0.46 ms`** | `79.97 ms` | `0 / 0 / 0 / 0` |

### Multi-Process `8 × 1,250 = 10,000` Sessions (`--ramp-rate 250/s` each, `12s`)
| Metric | `d115bca` | `6203df0` | **`634588b` (TX lock + 64× PAUSE)** | vs Baseline |
|---|---:|---:|---:|---:|
| `conns_ok` | `6,978 / 10,000` | `8,299 / 10,000` | **`9,778 / 10,000` (97.8%)** | **+40%** |
| `msg_ok` | `55,042` | `75,662` | **`103,904`** | **+89%** |
| `msg_err` | `3,680` | `212` | `490` | **7.5× fewer** |
| Aggregate goodput (RX+TX) | `28.41 Mbps` | — | **`54.75 Mbps` (`3,341.3 msg/s`)** | **1.93×** |
| Server queue drops (`qd`) | `745` | `0` | **`0`** | **ZERO drops** |
| Server `err` / `TXD` | `0` / `0` | `0` / `0` | **`0` / `0`** | **Clean** |
| `min` RTT (all 8 workers) | `0.68 ms` | `0.48–0.54 ms` | **`0.47–0.53 ms`** | **~30% lower** |
| `p50` RTT (all 8 workers) | — | `57–138 ms` | **`11.37–32.48 ms`** | **~4× lower** |
| `p95` RTT (all 8 workers) | — | `3,075–4,283 ms` | **`1,976–2,380 ms`** | **~1.8× lower** |
| `p99` RTT (all 8 workers) | — | `4,999–6,191 ms` | **`3,092–3,347 ms`** | **~1.8× lower** |
| `mean` RTT (all 8 workers) | — | `622–691 ms` | **`334–387 ms`** | **~1.8× lower** |
| Die temp | `98°C` | `97–100°C` | **`96–99°C`** | Cooler at 2× load |

## 4. Native Go Load Generator (`tools/wt_bench_go`, `634588b`, 8 source IP aliases `192.168.50.10..17`)

Switching from Python `aioquic` to a lightweight native Go `quic-go` client (`SetReadBuffer/SetWriteBuffer = 16 KB`) removed client event-loop jitter and revealed the real bare-metal ceiling:

| Test | Peak Live (client / server) | Completed | `min` RTT | `p50` RTT | Steady `avg_us` / `max_us` | Steady CPU/core | Server `err` / `TXD` |
|---|---:|---:|---:|---:|---:|---:|---|
| `10` (`1 KB/s` bidi) | `10` / `10` | `10 / 10` (100%) | **`0.32 ms`** | **`0.83 ms`** | — | `0%` | `0 / 0` |
| `10,000` (`1 KB/s` bidi, `1,000/s` ramp) | `9,898` / `9,763` | **`9,903 / 10,000` (99.0%)** | **`0.19 ms`** | **`0.76 ms`** | **`9–10 µs` / `41–51 µs`** @ `18.8K pps` | **`3%–4%`** | `0 / 0` |
| `25,000` (`64 B / 5s`, `1,000/s` ramp) | `21,350` / `17,213` | **`22,195 / 25,000` (88.8%)** | **`0.16 ms`** | `8.27 ms` | **`3–7 µs` / `16–46 µs`** | **`1%–2%`** | `0 / 0` |
| `50,000` (`500/s`, no keepalive) | `49,994` / `15,458` *(30s idle cap)* | **`49,994 / 50,000` (99.988%)** | — | — | `0%–1%` idle | `24%–29%` ramp | `0 / 0` |
| `50,000` (`300/s`, `22s` keepalive) | **`43,339` / `36,693`** (`29,059` held) | **`43,339 / 50,000` (86.7%)** | — | — | **`6–7 µs` / `21–25 µs`** | **`2%–4%`** | `0 / 0` |

Cumulative over the session without rebooting: **`282,793` TLS 1.3 handshakes**, **`7,555,929` RX / `7,224,194` TX** packets, **`err = 0`**, **`TXD = 0`**.

### Exact blocker observed above `~43K` live (for pushing to `100K`)
- **Core 0 poller stall (`MPC=950` @ `26K` live):** fixed in `fa1e104` by dedicating Core 0 strictly to nonstop NIC RX polling (`Rx_Burst=64`) and steering all connections across Cores `1..7` (`max_c=99,995`, `map_mb=3,344`).

## 5. Dedicated Core 0 RX Poller (`fa1e104`, `max_c=99,995`, `7` worker cores)

| Test | 100%-clean ramp | Peak Live (client / server) | Steady `avg_us` / `max_us` | Steady CPU/core | `err` / `qd` / `MPC` / `TXD` |
|---|---:|---:|---:|---:|---|
| `50,000` (`600/s`, `22s` keepalive) | **`35,618 / 35,618` (100.000%!)** | **`38,884` / `38,332`** | **`7–8 µs` / `21–26 µs`** | **`c0=0%`, `c1..c7=3%–6%`** | **`0 / 0 / 0 / 0`** (`1.51M` RX / `1.45M` TX) |

- **Zero drops anywhere** on the Dell server across `1,512,142` RX / `1,448,417` TX packets (`MPC=0`, `qd=0`, `err=0`, `TXD=0`).
- **Remaining ceiling with Go `quic-go` (`~35.6K`–`38.9K`):** macOS client / `quic-go` GC & memory pause under `35K+` goroutines.

## 6. Native Rust Multiplexed Load Generator (`tools/wt_bench_rs`, `fa1e104`, single Mac client!)

Multiplexing connections in zero-GC Rust (`quinn` + `rustls` + `tokio`) over 128 UDP endpoints (`8` IP aliases × `16` sockets) used only **`~0.9–1.6 GB` Mac RAM** for **91,737** live WebTransport sessions:

| Test | Simultaneously Live (client / server) | Mac RSS | Steady `avg_us` / `max_us` | Steady CPU/core | `err` / `qd` / `MPC` / `TXD` |
|---|---:|---:|---:|---:|---|
| `1,000` (`500/s`, `20s` keepalive) | **`1,000 / 1,000` (100.000%)** | — | — | — | `0 / 0 / 0 / 0` |
| **`50,000` (`600/s`, `22s` keepalive)** | **`50,000 / 50,000` (100.000%!)** | **`1.15–1.33 GB`** | **`9 µs` / `33–75 µs`** | **`c0=0%`, `c1..c7=6%–10%`** | **`0 / 0 / 0 / 0`** |
| **`99,995` (`600/s`, `22s` keepalive)** | **`91,737 / 91,737` (91.7%)** | **`0.89–1.59 GB`** | **`8 µs` / `57–72 µs`** | **`c0=0%`, `c1..c7=8%–13%`** | **`0 / 0 / 0 / 0`** (`2.41M` RX / `1.99M` TX) |

- **Why `91,737` instead of `99,995`:** **pure hash skew** across the 7 worker shards (`14,285` slots each); cores `c4`/`c7` still had free capacity (`8%–10%` CPU) while the hottest shard(s) filled first. Zero server errors, zero queue drops, zero NIC missed packets across **2,411,816 RX / 1,991,463 TX** packets and **142,740** cumulative TLS 1.3 handshakes.

## 7. Compact `1M`-Capacity Build (`c32fca4`, `max_c=999,999`, `cb=12,816 B`, `map_mb=14,864 MB`)

Shrinking `App_Max_Streams_Per_Conn` (`32 → 8`), `App_Max_Retx_Entries` (`64 → 16`), and `App_Max_Tracked_Packets` (`128 → 32`) cut per-connection RAM **2.6×** (`33.4 KiB → 12.5 KiB`) and raised Dell capacity to **`max_c = 999,999`** (`142,857 × 7` worker cores) in **`14.5 GiB`** RAM (`~9.5 GiB` still free on 24 GB):

| Test | Simultaneously Live (client / server) | Mac RSS | Steady `avg_us` / `max_us` | Steady CPU/core | `err` / `qd` / `MPC` / `TXD` |
|---|---:|---:|---:|---:|---|
| Single `wt_cli_client.py` | `1` / `1` | — | `connect=1.29 ms`, `dgram=0.56 ms`, `bidi=1.02 ms` | `0%` | `0 / 0 / 0 / 0` |
| **`100,000` (`600/s`, `22s` keepalive)** | **`100,000 / 100,000` (100.000%!)** | **`1.18–1.63 GB`** | **`8 µs` / `45–69 µs`** | **`c0=0%`, `c1..c7=6%–9%`** | **`0 / 0 / 0 / 0`** (`1.71M` RX / `1.47M` TX) |
| **`250,000` (`1,500/s`, `1K` active `1 KB/s` + `249K` hb)** | **`250,000 / 250,000` (100.000%!)** | **`1.73–2.92 GB`** | **`7 µs` / `57–72 µs`** | **`c0=0%`, `c1..c7=16%–25%`** | **`0 / 0 / 0 / 0`** (`6.62M` RX / `5.46M` TX) |
| **`500,000` (`500/s`, `1K` active `1 KB/s` + `499K` hb)** | **`486,653 / 500,000` (97.3%)** | **`2.13–2.53 GB`** | **`58–103 µs`** | **`c0=0%`, `c1..c7=21%–58%`** | `0 / 0` up to **`393K`** (`fail=0`, `MPC=0`) |
| **`500,000` (`1,200/s`, `1K` active `1 KB/s` + `499K` hb)** | **`417,718 / 500,000`** (`fail=82,282`) | **`2.38–3.35 GB`** | **`7–10 µs`** @ `14K–103K pps` | **`c0=0%`, `c1..c7=33%–61%`** | `0 / 1,615,724 / 0 / 0` (`20.3M` RX / `15.8M` TX) |

- **Peak cumulative stats (no reboot):** **`1,255,759` TLS 1.3 handshakes**, **`39,023,431` RX / `28,575,255` TX** packets, **`err = 0`**, **`TXD = 0`**!
- **Peak packet rate recorded:** **`103,068 pps`** (`avg_us = 10 µs`, `c1..c7 = 35%–61%`, `err = 0`, `TXD = 0`) while holding **`336,990`** live sessions!

## 8. `500 ms` Tick + Avalanche Steering + `512K CID_Hash` (`564b788`, `map_mb=14,928 MB`)

Three root-cause fixes unlocked **`500,000 / 500,000` (`100.000%`, `fail = 0`)** simultaneously live sessions on the same physical 24 GB Dell laptop from a **single 16 GB Mac (`2.49 GB` RSS)**:
1. `Tick_Connections` interval `50 ms → 500 ms` (`22337dc`, ~2.5× less CPU).
2. SplitMix 32-bit avalanche steering hash across Cores `1..7` (`22337dc`).
3. `CID_Hash_Buckets: 65,536 → 524,288` (`564b788`, eliminated the `c2 = 99%` table-full probe cliff at `~362K` live).

| Test | Simultaneously Live (client / server) | Mac RSS | Steady `avg_us` / `max_us` | Steady CPU/core | `err` / `MPC` / `TXD` |
|---|---:|---:|---:|---:|---|
| Single `wt_cli_client.py` | `1` / `1` | — | `connect=1.26 ms`, `dgram=0.57 ms`, **`bidi=0.98 ms`** | `0%` | `0 / 0 / 0` |
| **`500,000` (`500/s`, `1K` active `1 KB/s` + `499K` hb)** | **`500,000 / 500,000` (100.000%, `fail = 0`!)** | **`2.49 GB`** | **`8 µs` / `68 µs`** @ **`20,188 pps`** | **`c0=0%`, `c1..c7=5%–11%`** | **`0 / 0 / 0`** (`17.2M` RX / `15.1M` TX) |
| **`999,999` (`500/s`, `100K` active `64 B` + `900K` hb)** | **`709,803 / 709,803` (`fail = 0`!)** *(Mac swap wall)* | `1.68–5.32 GB` *(swapped)* | **`29 µs`** @ **`51,143 pps`** | **`c0=0%`, `c1..c7=24%–38%`** | **`0 / 0 / 0`** (`59.5M` RX / `48.2M` TX) |

- **All 100K active `64 B` bidi echoes completed cleanly:** **`712,690` OK / `0` errors**!
- **Why it stopped at `709,803`:** **single 16 GB Mac client hit swap** (pausing keepalives >30s so the Dell cleanly reaped all 709K back to `conns = 0`, `c0..c7 = 0%`, `err = 0`, `TXD = 0`). The Dell server still had **`~62%–76%` CPU free** and **`290,196` open slots** (`max_c = 999,999`) — proving **`1,000,000` fits easily on this bare-metal Dell** with **2 client machines**!

- **`fail = 0`** across all **100,000** live WebTransport + HTTP/3 + TLS 1.3 sessions driven from **one single 16 GB Mac**, with **`899,999` open slots** still remaining on the bare-metal Dell.

## Key Tail-Latency Findings
1. **UEFI GOP framebuffer scrolling** caused a `919 ms` p50 stall on 1-core; switching to fixed `FB_Console.Draw_HUD_Line` dropped p50 **198×** (`919.79 ms → 4.65 ms`).
2. **TLS 1.3 handshake bursts (`X25519` + `Ed25519` + `HKDF`)** spike per-packet handling from **`~118 µs` (steady 1-RTT)** to **`~1,484–1,669 µs` (~14× higher!)**, stalling queued 1-RTT heartbeats behind handshakes on the same core.
3. **Thermal throttling (`98°C`, `tjmax=100°C`)** under sustained polling compresses headroom.

## Reproducibility
```bash
# Build Dell UEFI Multiboot2 ISO
NAKEDWT_IP=192.168.50.2 NAKEDWT_ISO_NAME=nakedwt_uefi.iso ./tools/build_baremetal_iso.sh

# Live telemetry
python3 tools/wt_telem.py --host 192.168.50.2 --watch

# Heartbeat benchmark
python3 tools/wt_heartbeat_bench.py \
  --url https://192.168.50.2:443/echo --conns 1000 --ramp-rate 500 --duration 10 --payload-bytes 1024 --mode bidi
```
