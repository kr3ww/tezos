use std::time::Duration;

use backend::*;
use criterion::{
    BenchmarkId, Criterion, SamplingMode, Throughput, criterion_group, criterion_main,
};
use lean_vm::F;
use rec_aggregation::{init_aggregation_bytecode, xmss_aggregate, xmss_verify_aggregation};
use xmss::signers_cache::{get_benchmark_signatures, message_for_benchmark};

const LOG_INV_RATE: usize = 2;
const N_VALUES: &[usize] = &[10, 25, 50, 100, 150, 300, 500, 1000, 1500];

fn one_time_setup() {
    precompute_dft_twiddles::<F>(1 << 24);
    init_aggregation_bytecode();
    // Force the signer cache to materialise here so we don't pay for it
    // inside any individual bench's measurement window.
    let _ = get_benchmark_signatures();
}

fn make_raw(n: usize) -> Vec<(xmss::XmssPublicKey, [F; xmss::MESSAGE_LEN_FE], xmss::XmssSignature)> {
    let cache = get_benchmark_signatures();
    assert!(cache.len() >= n, "signer cache too small: have {}, need {}", cache.len(), n);
    let message = message_for_benchmark();
    cache[..n]
        .iter()
        .map(|(pk, sig)| (pk.clone(), message, sig.clone()))
        .collect()
}

fn bench_aggregate(c: &mut Criterion) {
    let mut group = c.benchmark_group("xmss_aggregate");
    group.sampling_mode(SamplingMode::Flat);
    group.sample_size(10);
    group.measurement_time(Duration::from_secs(60));

    for &n in N_VALUES {
        // One-shot run to report proof size before measuring.
        let raw = make_raw(n);
        let (_pairs, agg) = xmss_aggregate(&[], raw, LOG_INV_RATE);
        println!(
            "xmss_aggregate n={n} log_inv_rate={LOG_INV_RATE} proof_size_fe={}",
            agg.proof.proof_size_fe()
        );

        group.throughput(Throughput::Elements(n as u64));
        group.bench_with_input(BenchmarkId::from_parameter(n), &n, |b, &n| {
            b.iter_batched(
                || make_raw(n),
                |raw| xmss_aggregate(&[], raw, LOG_INV_RATE),
                criterion::BatchSize::SmallInput,
            );
        });
    }
    group.finish();
}

fn bench_verify(c: &mut Criterion) {
    let mut group = c.benchmark_group("xmss_verify_aggregation");
    group.sampling_mode(SamplingMode::Flat);
    group.sample_size(10);
    group.measurement_time(Duration::from_secs(60));

    for &n in N_VALUES {
        let raw = make_raw(n);
        let (pairs, agg) = xmss_aggregate(&[], raw, LOG_INV_RATE);
        println!(
            "xmss_verify_aggregation n={n} log_inv_rate={LOG_INV_RATE} proof_size_fe={}",
            agg.proof.proof_size_fe()
        );

        group.throughput(Throughput::Elements(n as u64));
        group.bench_with_input(BenchmarkId::from_parameter(n), &n, |b, _| {
            b.iter(|| xmss_verify_aggregation(&pairs, &agg).unwrap());
        });
    }
    group.finish();
}

fn config() -> Criterion {
    one_time_setup();
    Criterion::default()
}

criterion_group! {
    name = benches;
    config = config();
    targets = bench_aggregate, bench_verify
}
criterion_main!(benches);
