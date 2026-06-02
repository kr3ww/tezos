use std::io::Write;
use std::time::{Duration, Instant};

use backend::*;
use lean_vm::F;
use rec_aggregation::{AggregatedXMSS, init_aggregation_bytecode, xmss_aggregate};
use xmss::signers_cache::{get_benchmark_signatures, message_for_benchmark};
use xmss::{MESSAGE_LEN_FE, XmssPublicKey};

const LOG_INV_RATE: usize = 2;
const NS: &[usize] = &[150, 300, 500, 1000, 1500];
const KS: &[usize] = &[2, 4, 8];

fn one_time_setup() {
    precompute_dft_twiddles::<F>(1 << 24);
    init_aggregation_bytecode();
    let _ = get_benchmark_signatures();
}

fn build_child(
    start: usize,
    count: usize,
) -> (Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])>, AggregatedXMSS) {
    let cache = get_benchmark_signatures();
    let message = message_for_benchmark();
    let raw: Vec<_> = cache[start..start + count]
        .iter()
        .map(|(pk, sig)| (pk.clone(), message, sig.clone()))
        .collect();
    xmss_aggregate(&[], raw, LOG_INV_RATE)
}

/// Split `n` into `k` near-equal parts: the first `n % k` parts get one extra.
fn split_evenly(n: usize, k: usize) -> Vec<usize> {
    let base = n / k;
    let rem = n % k;
    (0..k).map(|i| if i < rem { base + 1 } else { base }).collect()
}

fn run_row(n: usize, k: usize) {
    let sizes = split_evenly(n, k);
    let mut start = 0;
    let mut build_times: Vec<Duration> = vec![];
    let mut child_fes: Vec<usize> = vec![];
    let mut children_data: Vec<(Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])>, AggregatedXMSS)> = vec![];
    for &sz in &sizes {
        let t = Instant::now();
        let (pairs, proof) = build_child(start, sz);
        build_times.push(t.elapsed());
        child_fes.push(proof.proof.proof_size_fe());
        children_data.push((pairs, proof));
        start += sz;
    }

    let children_refs: Vec<(&[(XmssPublicKey, [F; MESSAGE_LEN_FE])], AggregatedXMSS)> =
        children_data
            .iter()
            .map(|(pairs, proof)| (pairs.as_slice(), proof.clone()))
            .collect();

    let t = Instant::now();
    let (_pairs, root) = xmss_aggregate(&children_refs, vec![], LOG_INV_RATE);
    let merge_time = t.elapsed();

    let setup: Duration = build_times.iter().sum();
    let sizes_str = sizes
        .iter()
        .map(|s| s.to_string())
        .collect::<Vec<_>>()
        .join(",");
    let builds_str = build_times
        .iter()
        .map(|d| format!("{:.2}", d.as_secs_f64()))
        .collect::<Vec<_>>()
        .join(",");
    let fes_str = child_fes
        .iter()
        .map(|f| f.to_string())
        .collect::<Vec<_>>()
        .join(",");
    println!(
        "  k={:<2} n={:<5} sizes=[{}]  child_build=[{}]s sum={:>6.2}s  child_fe=[{}]  merge={:>6.2}s  root_fe={}",
        k,
        n,
        sizes_str,
        builds_str,
        setup.as_secs_f64(),
        fes_str,
        merge_time.as_secs_f64(),
        root.proof.proof_size_fe(),
    );
    std::io::stdout().flush().ok();
}

fn main() {
    one_time_setup();
    let build_label = if cfg!(feature = "prox-gaps-conjecture") {
        "conjectured"
    } else {
        "proven"
    };
    println!(
        "=== build={build_label}  log_inv_rate={LOG_INV_RATE}  ratio=100% (pure k-child merge) ==="
    );
    for &n in NS {
        for &k in KS {
            run_row(n, k);
        }
    }
}
