// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Encode-throughput micro-benchmark for the (cyclic, systematic) `zoda`
//! encoder — reproduces the "after" column of `../../PERFORMANCE.md`.
//!
//! Run from the `zoda` crate directory:
//!
//! ```text
//! cargo run --release --example encode_bench
//! ```
//!
//! Examples are not built by `cargo build`, so this is excluded from the Octez
//! consensus archive. Numbers are machine-dependent; only the relative figures
//! (and trends with slot size) are meaningful.

use std::time::Instant;
use zoda::*;

fn main() {
    println!("zoda encode throughput (cyclic, scalar) — best of 3, rayon across lines");
    println!("{:>7}  {:>9}  {:>10}  {:>12}", "n=n'", "data", "encode", "throughput");
    // Up to n = 16384 — the GB-class "big square" the parameters target (≈1 GiB
    // slot). Memory bounds the top: `encode` holds `Z` (≈16·n² bytes) + its tree,
    // so n = 16384 peaks at ~7.4 GiB and a few seconds.
    for &s in &[128usize, 256, 512, 1024, 2048, 4096, 8192, 16384] {
        let (n, n_prime) = (s, s);
        // ~4 KiB page ≈ 1024 cells at KoalaBear (the protocol's page granularity).
        let cells_per_page = 1024.min(2 * n_prime);
        let data: Vec<F> = (0..n * n_prime).map(|i| F::from_u32((i as u32) % 1000)).collect();
        let mut best = f64::MAX;
        for _ in 0..3 {
            let t = Instant::now();
            let enc = encode(&data, n, n_prime, cells_per_page);
            let secs = t.elapsed().as_secs_f64();
            std::hint::black_box(&enc.z_col_vecs[0][0]);
            best = best.min(secs);
        }
        let mb = (n * n_prime * 4) as f64 / 1e6;
        println!("{s:>7}  {mb:>6.2} MB  {:>7.1} ms  {:>8.1} MB/s", best * 1e3, mb / best);
    }

    // Per-phase breakdown (EncodeTiming) at n=n'=512, best-of-3 by total — shows
    // which phase dominates `encode` on the page-level tree.
    println!("\nphase breakdown @ n=n'=512 (best of 3), cells_per_page=1024:");
    let (n, np, cpp) = (512usize, 512usize, 1024usize);
    let data: Vec<F> = (0..n * np).map(|i| F::from_u32((i as u32) % 1000)).collect();
    let mut best = encode(&data, n, np, cpp).timing;
    for _ in 0..2 {
        let t = encode(&data, n, np, cpp).timing;
        if t.total < best.total {
            best = t;
        }
    }
    let ms = |d: std::time::Duration| d.as_secs_f64() * 1e3;
    let pct = |d: std::time::Duration| 100.0 * d.as_secs_f64() / best.total.as_secs_f64();
    let ntt = best.row_fft + best.col_fft;
    println!("  row_fft+col_fft (NTT) : {:>7.2} ms  ({:>4.1} %)", ms(ntt), pct(ntt));
    println!("  commit (Merkle/BLAKE3): {:>7.2} ms  ({:>4.1} %)", ms(best.commit), pct(best.commit));
    println!("  proof_vecs            : {:>7.2} ms  ({:>4.1} %)", ms(best.proof_vecs), pct(best.proof_vecs));
    println!("  total                 : {:>7.2} ms", ms(best.total));
}
