use std::io::Write;
use std::time::{Duration, Instant};

use backend::*;
use lean_vm::F;
use rec_aggregation::{AggregatedXMSS, init_aggregation_bytecode, xmss_aggregate};
use xmss::signers_cache::{get_benchmark_signatures, message_for_benchmark};
use xmss::{MESSAGE_LEN_FE, XmssPublicKey, XmssSignature};

const LOG_INV_RATE: usize = 2;
const NS: &[usize] = &[150, 300, 500, 1000, 1500];

fn one_time_setup() {
    precompute_dft_twiddles::<F>(1 << 24);
    init_aggregation_bytecode();
    let _ = get_benchmark_signatures();
}

fn build_raw(
    start: usize,
    count: usize,
) -> Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE], XmssSignature)> {
    let cache = get_benchmark_signatures();
    let message = message_for_benchmark();
    cache[start..start + count]
        .iter()
        .map(|(pk, sig)| (pk.clone(), message, sig.clone()))
        .collect()
}

fn build_child(
    start: usize,
    count: usize,
) -> (
    Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])>,
    AggregatedXMSS,
) {
    let raw = build_raw(start, count);
    xmss_aggregate(&[], raw, LOG_INV_RATE)
}

struct ChildStat {
    size: usize,
    build_time: Duration,
    proof_fe: usize,
}

struct Row {
    variant: char,
    n: usize,
    ratio: f64,
    raw: usize,
    children: Vec<ChildStat>,
    merge_time: Duration,
    root_proof_fe: usize,
}

fn run_row(variant: char, n: usize, ratio: f64) -> Row {
    let m = (ratio * n as f64).round() as usize;
    let raw_count = n - m;
    let child_sizes: Vec<usize> = if m == 0 {
        vec![]
    } else {
        match variant {
            'a' => vec![m],
            'b' => vec![m.div_ceil(2), m / 2],
            _ => unreachable!(),
        }
    };

    let mut start = raw_count;
    let mut children_data: Vec<(Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])>, AggregatedXMSS)> = vec![];
    let mut children: Vec<ChildStat> = vec![];
    for &sz in &child_sizes {
        let t = Instant::now();
        let (pairs, proof) = build_child(start, sz);
        let build_time = t.elapsed();
        children.push(ChildStat {
            size: sz,
            build_time,
            proof_fe: proof.proof.proof_size_fe(),
        });
        children_data.push((pairs, proof));
        start += sz;
    }

    let raw = build_raw(0, raw_count);
    let children_refs: Vec<(
        &[(XmssPublicKey, [F; MESSAGE_LEN_FE])],
        AggregatedXMSS,
    )> = children_data
        .iter()
        .map(|(pairs, proof)| (pairs.as_slice(), proof.clone()))
        .collect();

    let merge_start = Instant::now();
    let (_pairs, root) = xmss_aggregate(&children_refs, raw, LOG_INV_RATE);
    let merge_time = merge_start.elapsed();
    let root_proof_fe = root.proof.proof_size_fe();

    Row {
        variant,
        n,
        ratio,
        raw: raw_count,
        children,
        merge_time,
        root_proof_fe,
    }
}

fn print_row(row: &Row) {
    let children_str = if row.children.is_empty() {
        "  (no children)".to_string()
    } else {
        row.children
            .iter()
            .enumerate()
            .map(|(i, c)| {
                format!(
                    "  child{i}(size={} build={:.2}s fe={})",
                    c.size,
                    c.build_time.as_secs_f64(),
                    c.proof_fe
                )
            })
            .collect::<Vec<_>>()
            .join("")
    };
    println!(
        "  ({})  n={:<5} ratio={:>3.0}%  raw={:<5}{}  merge={:>6.2}s  root_fe={}",
        row.variant,
        row.n,
        row.ratio * 100.0,
        row.raw,
        children_str,
        row.merge_time.as_secs_f64(),
        row.root_proof_fe,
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
    println!("=== build={build_label}  log_inv_rate={LOG_INV_RATE} ===");

    println!("\nvariant=(a) 1 child + raw");
    for &n in NS {
        for ratio in [0.0, 0.25, 0.50, 0.75] {
            let row = run_row('a', n, ratio);
            print_row(&row);
        }
    }

    println!("\nvariant=(b) 2 children + raw");
    for &n in NS {
        for ratio in [0.0, 0.25, 0.50, 0.75, 1.0] {
            let row = run_row('b', n, ratio);
            print_row(&row);
        }
    }
}
