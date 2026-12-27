# NakedQUIC (`nakedinfra/nakedquic`)

**Bare-metal, formally verified QUIC v1/v2 + TLS 1.3 + HTTP/3 engine** for the [NakedInfra](https://github.com/nakedinfra) ecosystem.

Derived from [`naughtcrash/sparquic`](https://github.com/naughtcrash/sparquic) (MIT License preserved) and extended for zero-OS deployment on [NakedCore](https://github.com/nakedinfra/nakedcore) and [NakedHyper](https://github.com/nakedinfra/nakedhyper). Serves as the foundation for **`NakedWebTransport`** (referencing [webtransport4j](https://github.com/webtransport4j/webtransport4j)).

## What's Added for the Naked Ecosystem

- **`src/naked/nakedquic_nic_adapter.{ads,adb}`** — `SPARK_Mode => On`, zero-heap L2–L4 UDP `:443` adapter over `NakedCore.Networking.{Ethernet, ARP, IPv4, UDP}`.
  - Verified: **`gnatprove` FSF 16.2.0 (`--level=2`) — 19/19 checks proved (0 errors, 0 warnings, 0 `pragma Assume`)**.
- **`src/naked/nakedquic_virtio.{ads,adb}`** — Direct binding to `NakedCore.Drivers.Virtio.Net` (`x86_64-elf` & `aarch64-elf`).
- **`nakedquic_baremetal.gpr`** — Zero C, zero OpenSSL, zero POSIX bare-metal build.
- **`guest/`** — `NakedHyper` `Guest ABI v1` freestanding ELF64 entry stubs (`x86_64` & `aarch64`).
- **`tests/naked/test_nakedquic_nic.adb`** — `-gnata` host test suite for ARP, ICMP, UDP `:443` QUIC v1 Initial dispatch, TX frame building, and non-443 drop.

## Preserved Reference Suites (from `nakedquic`)

- `tests/fuzz/` — Parser, H3 property, and state-machine fuzzing harnesses (`run_parser_fuzz_ci.sh`, `run_h3_property_fuzz_ci.sh`, `run_quicfuzz_ci.sh`, `run_q3fuzz_ci.sh`).
- `tests/interop/` — Interoperability clients (`go_quic_client`, `rust_quinn_client`) and soak tests (`run_interop.sh`, `run_soak.sh`).
- `tests/bench/` — `quiche` comparison benchmark suite.

## Next Milestones (Honest Status)

| Item | Status |
| --- | --- |
| `NakedCore` L2–L4 UDP `:443` adapter (`nakedquic_nic_adapter`) | Implemented, **5/5** `-gnata` tests, **19/19** `gnatprove` proved |
| `VirtIO-Net` binding (`nakedquic_virtio`) | Cross-compiled clean on `x86_64-elf` & `aarch64-elf` |
| `NakedHyper` `Guest ABI v1` stubs | Added |
| Pure-SPARK `nakedquic-hw_crypto.adb` bare-metal replacement (zero C/OpenSSL) | Next |
| Wire `nakedquic_nic_adapter` directly into `nakedquic-server_engine` | Next |
| `NakedWebTransport` (`draft-ietf-webtrans-http3`, `webtransport4j`-inspired API) | Next |
| Full bare-metal fuzz + Go/Rust interop run | Planned |

## License

- New NakedInfra files (`src/naked/`, `tests/naked/`, `guest/`, `nakedquic_*.gpr`): **Apache-2.0**.
- Inherited `nakedquic` protocol/TLS/HTTP3 engine & tests: **MIT License** (see [LICENSE](LICENSE)).
