//! Lightweight zero-GC Rust WebTransport/QUIC load generator for NakedWT.
//! Multiplexes N connections over a small pool of UDP endpoints bound across
//! multiple local IPv4 aliases (--local-ips) so macOS uses only ~128 FDs
//! while steering evenly across all 7 Dell SMP worker cores.

use std::env;
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use quinn::crypto::rustls::QuicClientConfig;
use quinn::{ClientConfig, Endpoint, TransportConfig};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{DigitallySignedStruct, SignatureScheme};

#[derive(Debug)]
struct NoVerify;

impl ServerCertVerifier for NoVerify {
    fn verify_server_cert(
        &self,
        _end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        Ok(ServerCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        Ok(HandshakeSignatureValid::assertion())
    }
    fn verify_tls13_signature(
        &self,
        _message: &[u8],
        _cert: &CertificateDer<'_>,
        _dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        Ok(HandshakeSignatureValid::assertion())
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![
            SignatureScheme::ED25519,
            SignatureScheme::ECDSA_NISTP256_SHA256,
            SignatureScheme::RSA_PSS_SHA256,
        ]
    }
}

fn push_varint(dst: &mut Vec<u8>, v: u64) {
    if v < 64 {
        dst.push(v as u8);
    } else if v < 16384 {
        let b = (0x4000 | v as u16).to_be_bytes();
        dst.extend_from_slice(&b);
    } else if v < (1 << 30) {
        let b = (0x8000_0000 | v as u32).to_be_bytes();
        dst.extend_from_slice(&b);
    } else {
        let b = (0xC000_0000_0000_0000 | v).to_be_bytes();
        dst.extend_from_slice(&b);
    }
}

fn push_prefixed_int(dst: &mut Vec<u8>, prefix: u8, bits: u32, mut val: u64) {
    let max = (1u64 << bits) - 1;
    if val < max {
        dst.push(prefix | val as u8);
        return;
    }
    dst.push(prefix | max as u8);
    val -= max;
    while val >= 128 {
        dst.push(((val & 0x7f) | 0x80) as u8);
        val >>= 7;
    }
    dst.push(val as u8);
}

fn push_lit(dst: &mut Vec<u8>, name: &str, value: &str) {
    push_prefixed_int(dst, 0x20, 3, name.len() as u64);
    dst.extend_from_slice(name.as_bytes());
    push_prefixed_int(dst, 0x00, 7, value.len() as u64);
    dst.extend_from_slice(value.as_bytes());
}

fn build_wt_settings() -> Vec<u8> {
    let mut p = Vec::new();
    push_varint(&mut p, 0x08);
    push_varint(&mut p, 1);
    push_varint(&mut p, 0x33);
    push_varint(&mut p, 1);
    push_varint(&mut p, 0xc671706a);
    push_varint(&mut p, 1);

    let mut out = Vec::new();
    push_varint(&mut out, 0x00);
    push_varint(&mut out, 0x04);
    push_varint(&mut out, p.len() as u64);
    out.extend_from_slice(&p);
    out
}

fn build_connect_headers(authority: &str, path: &str, origin: &str) -> Vec<u8> {
    let mut blk = vec![0x00, 0x00];
    push_lit(&mut blk, ":method", "CONNECT");
    push_lit(&mut blk, ":protocol", "webtransport");
    push_lit(&mut blk, ":scheme", "https");
    push_lit(&mut blk, ":authority", authority);
    push_lit(&mut blk, ":path", path);
    push_lit(&mut blk, "origin", origin);

    let mut frame = Vec::new();
    push_varint(&mut frame, 0x01);
    push_varint(&mut frame, blk.len() as u64);
    frame.extend_from_slice(&blk);
    frame
}

fn has_status_200(buf: &[u8]) -> bool {
    buf.contains(&0xD9) || buf.windows(3).any(|w| w == b"200")
}

#[tokio::main]
async fn main() {
    let args: Vec<String> = env::args().collect();
    let get_arg = |k: &str, def: &str| -> String {
        args.windows(2)
            .find(|w| w[0] == k)
            .map(|w| w[1].clone())
            .unwrap_or_else(|| def.to_string())
    };

    let host = get_arg("--host", "192.168.50.2");
    let port: u16 = get_arg("--port", "443").parse().unwrap();
    let conns: usize = get_arg("--conns", "1000").parse().unwrap();
    let active_conns: usize = get_arg("--active-conns", "0").parse().unwrap();
    let active_bytes: usize = get_arg("--active-bytes", "1024").parse().unwrap();
    let ramp_rate: f64 = get_arg("--ramp-rate", "500").parse().unwrap();
    let hold_secs: u64 = get_arg("--duration", "180").parse().unwrap();
    let keepalive_secs: u64 = get_arg("--keepalive", "20").parse().unwrap();
    let sockets_per_ip: usize = get_arg("--sockets-per-ip", "16").parse().unwrap();
    let local_ips_s = get_arg(
        "--local-ips",
        "192.168.50.10,192.168.50.11,192.168.50.12,192.168.50.13,192.168.50.14,192.168.50.15,192.168.50.16,192.168.50.17",
    );

    let server_addr: SocketAddr = format!("{host}:{port}").parse().unwrap();
    let authority = format!("{host}:{port}");
    let settings = Arc::new(build_wt_settings());
    let connect_hdr = Arc::new(build_connect_headers(&authority, "/echo", "https://nakedinfra.dev"));

    let mut tls = rustls::ClientConfig::builder()
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(NoVerify))
        .with_no_client_auth();
    tls.alpn_protocols = vec![b"h3".to_vec()];

    let mut tcfg = TransportConfig::default();
    tcfg.max_idle_timeout(Some(Duration::from_secs(180).try_into().unwrap()));
    if keepalive_secs > 0 {
        tcfg.keep_alive_interval(Some(Duration::from_secs(keepalive_secs)));
    }
    tcfg.receive_window(16384u32.into());
    tcfg.stream_receive_window(8192u32.into());
    tcfg.send_window(16384);

    let mut ccfg = ClientConfig::new(Arc::new(QuicClientConfig::try_from(tls).unwrap()));
    ccfg.transport_config(Arc::new(tcfg));

    let mut endpoints = Vec::new();
    for ip_s in local_ips_s.split(',') {
        let ip: IpAddr = ip_s.trim().parse().unwrap();
        for _ in 0..sockets_per_ip {
            let mut ep = Endpoint::client(SocketAddr::new(ip, 0)).expect("bind endpoint");
            ep.set_default_client_config(ccfg.clone());
            endpoints.push(ep);
        }
    }
    println!(
        "[rs-bench] target={server_addr} conns={conns} ramp={ramp_rate}/s endpoints={} keepalive={keepalive_secs}s",
        endpoints.len()
    );

    let ok = Arc::new(AtomicU64::new(0));
    let fail = Arc::new(AtomicU64::new(0));
    let live = Arc::new(AtomicU64::new(0));
    let msg_ok = Arc::new(AtomicU64::new(0));
    let msg_err = Arc::new(AtomicU64::new(0));
    let active_payload = Arc::new(vec![b'X'; active_bytes]);

    let start = Instant::now();
    let p_ok = ok.clone();
    let p_fail = fail.clone();
    let p_live = live.clone();
    let p_mok = msg_ok.clone();
    let p_merr = msg_err.clone();
    tokio::spawn(async move {
        let mut iv = tokio::time::interval(Duration::from_secs(2));
        loop {
            iv.tick().await;
            println!(
                "[rs-bench] t={:.0}s live={} ok={} fail={} msg_ok={} msg_err={}",
                start.elapsed().as_secs_f64(),
                p_live.load(Ordering::Relaxed),
                p_ok.load(Ordering::Relaxed),
                p_fail.load(Ordering::Relaxed),
                p_mok.load(Ordering::Relaxed),
                p_merr.load(Ordering::Relaxed),
            );
        }
    });

    let gap = if ramp_rate > 0.0 {
        Duration::from_secs_f64(1.0 / ramp_rate)
    } else {
        Duration::ZERO
    };
    let mut handles = Vec::with_capacity(conns);
    for i in 0..conns {
        if i > 0 && !gap.is_zero() {
            let target = start + gap.mul_f64(i as f64);
            let now = Instant::now();
            if target > now {
                tokio::time::sleep(target - now).await;
            }
        }
        let ep = endpoints[i % endpoints.len()].clone();
        let settings = settings.clone();
        let connect_hdr = connect_hdr.clone();
        let host = host.clone();
        let ok = ok.clone();
        let fail = fail.clone();
        let live = live.clone();
        let msg_ok = msg_ok.clone();
        let msg_err = msg_err.clone();
        let active_payload = active_payload.clone();
        let is_active = i < active_conns;
        let sess_id_slot = 0u64;
        let _ = sess_id_slot;

        handles.push(tokio::spawn(async move {
            let connecting = match ep.connect(server_addr, &host) {
                Ok(c) => c,
                Err(e) => {
                    if i < 3 {
                        eprintln!("[rs-bench] conn {i} ep.connect err: {e}");
                    }
                    fail.fetch_add(1, Ordering::Relaxed);
                    return;
                }
            };
            let conn = match tokio::time::timeout(Duration::from_secs(12), connecting).await {
                Ok(Ok(c)) => c,
                Ok(Err(e)) => {
                    if i < 3 {
                        eprintln!("[rs-bench] conn {i} handshake err: {e}");
                    }
                    fail.fetch_add(1, Ordering::Relaxed);
                    return;
                }
                Err(_) => {
                    if i < 3 {
                        eprintln!("[rs-bench] conn {i} handshake timeout");
                    }
                    fail.fetch_add(1, Ordering::Relaxed);
                    return;
                }
            };
            let mut _ctrl = match conn.open_uni().await {
                Ok(mut ctrl) => {
                    let _ = ctrl.write_all(&settings).await;
                    Some(ctrl)
                }
                Err(_) => None,
            };
            let (mut send, mut recv) = match conn.open_bi().await {
                Ok(s) => s,
                Err(e) => {
                    if i < 3 {
                        eprintln!("[rs-bench] conn {i} open_bi err: {e}");
                    }
                    fail.fetch_add(1, Ordering::Relaxed);
                    return;
                }
            };
            if let Err(e) = send.write_all(&connect_hdr).await {
                if i < 3 {
                    eprintln!("[rs-bench] conn {i} write connect err: {e}");
                }
                fail.fetch_add(1, Ordering::Relaxed);
                return;
            }
            let mut buf = [0u8; 256];
            match tokio::time::timeout(Duration::from_secs(10), recv.read(&mut buf)).await {
                Ok(Ok(Some(n))) if has_status_200(&buf[..n]) => {}
                Ok(Ok(Some(n))) => {
                    if i < 3 {
                        eprintln!("[rs-bench] conn {i} non-200 resp len={n}: {:02x?}", &buf[..n]);
                    }
                    fail.fetch_add(1, Ordering::Relaxed);
                    return;
                }
                other => {
                    if i < 3 {
                        eprintln!("[rs-bench] conn {i} read resp err: {other:?}");
                    }
                    fail.fetch_add(1, Ordering::Relaxed);
                    return;
                }
            }
            ok.fetch_add(1, Ordering::Relaxed);
            live.fetch_add(1, Ordering::Relaxed);
            if is_active {
                let end_at = Instant::now() + Duration::from_secs(hold_secs);
                let mut hdr = Vec::with_capacity(8 + active_payload.len());
                push_varint(&mut hdr, 0x41);
                push_varint(&mut hdr, 0); // bidi session 0
                hdr.extend_from_slice(&active_payload);
                while Instant::now() < end_at {
                    let t0 = Instant::now();
                    let ok_echo = match conn.open_bi().await {
                        Ok((mut s, mut r)) => {
                            if s.write_all(&hdr).await.is_ok() && s.finish().is_ok() {
                                matches!(
                                    tokio::time::timeout(Duration::from_secs(3), r.read_to_end(active_payload.len() + 64)).await,
                                    Ok(Ok(v)) if v.len() >= active_payload.len()
                                )
                            } else {
                                false
                            }
                        }
                        Err(_) => false,
                    };
                    if ok_echo {
                        msg_ok.fetch_add(1, Ordering::Relaxed);
                    } else {
                        msg_err.fetch_add(1, Ordering::Relaxed);
                    }
                    let used = t0.elapsed();
                    if used < Duration::from_secs(1) {
                        tokio::time::sleep(Duration::from_secs(1) - used).await;
                    }
                }
            } else {
                tokio::time::sleep(Duration::from_secs(hold_secs)).await;
            }
            live.fetch_sub(1, Ordering::Relaxed);
            conn.close(0u32.into(), b"done");
        }));
    }

    for h in handles {
        let _ = h.await;
    }
    println!(
        "=== NakedWT Rust Bench Summary ===\n  conns_ok={}/{} fail={} elapsed={:.1}s",
        ok.load(Ordering::Relaxed),
        conns,
        fail.load(Ordering::Relaxed),
        start.elapsed().as_secs_f64()
    );
}
