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
