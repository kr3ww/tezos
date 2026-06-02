use std::time::Duration;

use backend::*;
use criterion::{Criterion, Throughput, criterion_group, criterion_main};
use rand::{SeedableRng, rngs::StdRng};
use xmss::*;

type F = KoalaBear;

const SLOT_START: u32 = 0;
const SLOT_END: u32 = 1023;
const SLOT: u32 = 512;

fn make_message() -> [F; MESSAGE_LEN_FE] {
    std::array::from_fn(|i| F::from_usize(i * 3 + 7))
}

fn make_keypair() -> (XmssSecretKey, XmssPublicKey) {
    let seed: [u8; 20] = std::array::from_fn(|i| i as u8);
    xmss_key_gen(seed, SLOT_START, SLOT_END).unwrap()
}

fn bench_sign(c: &mut Criterion) {
    let (sk, _pk) = make_keypair();
    let message = make_message();

    let mut group = c.benchmark_group("xmss_sign");
    group.throughput(Throughput::Elements(1));
    group.bench_function("range=1024", |b| {
        let mut counter: u64 = 0;
        b.iter(|| {
            counter = counter.wrapping_add(1);
            let mut rng = StdRng::seed_from_u64(counter);
            xmss_sign(&mut rng, &sk, &message, SLOT).unwrap()
        });
    });
    group.finish();
}

fn bench_verify(c: &mut Criterion) {
    let (sk, pk) = make_keypair();
    let message = make_message();
    let sig = xmss_sign(&mut StdRng::seed_from_u64(0), &sk, &message, SLOT).unwrap();

    let mut group = c.benchmark_group("xmss_verify");
    group.throughput(Throughput::Elements(1));
    group.bench_function("range=1024", |b| {
        b.iter(|| xmss_verify(&pk, &message, &sig).unwrap());
    });
    group.finish();
}

fn config() -> Criterion {
    Criterion::default().measurement_time(Duration::from_secs(15))
}

criterion_group! {
    name = benches;
    config = config();
    targets = bench_sign, bench_verify
}
criterion_main!(benches);
