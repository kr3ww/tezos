# Vendored `zoda` — encode performance

This records the throughput impact of the **systematic cyclic-NTT encode** (the
local change in `VENDORED.md` step 3) versus the upstream **negacyclic** encode,
and the headroom for recovering the difference. See that change for *why* the
swap was necessary (page openings need a systematic encode; the negacyclic NTT
cannot provide one — design §1/§2).

## Before / after

Full-`encode` throughput (slot bytes ÷ wall-clock around `encode()`), best of 3,
release build, `rayon` parallel across lines, same development machine
(AMD Ryzen 9 9950X / 32 threads). `before` is upstream's negacyclic SIMD encoder;
`after` is this crate's cyclic-systematic encode — the **row tree is still the
flat per-line tree** here (the page-level tree comes later). `n = n'` runs from
128 up to the GB-class 16384 (~1 GiB slot):

| `n = n'` |    data | **before** — upstream negacyclic SIMD | **after** — cyclic systematic | slowdown |
|---:|---:|---:|---:|---:|
|   128 | 0.07 MB |  ~90 MB/s |  ~88 MB/s | ~1.0× |
|   256 | 0.26 MB | ~195 MB/s | ~175 MB/s | ~1.1× |
|   512 | 1.05 MB | ~342 MB/s | ~293 MB/s | ~1.2× |
|  1024 | 4.19 MB | ~579 MB/s | ~402 MB/s | ~1.4× |
|  2048 | 16.8 MB | ~748 MB/s | ~481 MB/s | ~1.6× |
|  4096 | 67.1 MB | ~847 MB/s | ~521 MB/s | ~1.6× |
|  8192 |  268 MB | ~862 MB/s | ~514 MB/s | ~1.7× |
| 16384 | 1.07 GB | ~588 MB/s | ~407 MB/s | ~1.4× |

Going systematic is near-parity at small `n` but the **gap widens with size** —
~1.0× at `n = 128` to ~1.6–1.7× at the GB-class — because upstream's negacyclic
NTT is **SIMD** (`concrete-ntt`) and keeps scaling, while our cyclic NTT is
**scalar** and plateaus (~500 MB/s); both fall off at 16384 (memory-bound). The
row tree is unchanged here (flat); the page-level tree's (small) extra cost is in
the next commit.

> These are machine-dependent and well below `starkdal`'s reported ~660 MB/s
> (measured on a 32-core Graviton4); only the **ratio** and the **trend** are
> meaningful here. before/after were measured on the same machine.

## How the figures were obtained

- **after** (current crate): `cargo run --release --example encode_bench` from
  `zoda/` — committed and reproducible (`zoda/examples/encode_bench.rs`). It
  times `encode()` at `n = n'` from 128 up to 16384, best of 3.
- **before** (upstream negacyclic): the same bench run on a **worktree at the
  *buildable* commit** ("make vendored zoda crate buildable standalone", before
  "make encode systematic"), where the crate is still upstream's negacyclic
  `concrete-ntt` encoder (`git worktree add <dir> <that commit>`; `cargo run
  --release --example …`). It's not reproducible from HEAD — this tree replaced
  that engine and dropped `concrete-ntt` — but it is from that earlier commit, on
  the same machine and in the same MB unit as `after`.

## Why it is slower, and the headroom

Three causes, all addressable — so the table is a **pessimistic floor**, not a
fundamental cost:

1. **Scalar vs SIMD.** `concrete-ntt` uses AVX2/NEON; the vendored cyclic NTT is
   plain scalar. It grows with size.
2. **~2 transforms per line.** The systematic extension does an interpolate
   (inverse NTT) plus a coset evaluate (forward NTT) per line, vs upstream's
   single forward NTT.
3. **Naïve NTT.** Twiddles are derived on the fly (no precomputed tables); the
   transform is a textbook radix-2 Cooley–Tukey.

Recovering it (a later, perf-focused milestone — *not* M1 foundation):
precompute twiddle tables; SIMD-vectorise the cyclic NTT (or derive a cyclic
transform from a negacyclic SIMD kernel via twisting); and look for a
single-transform systematic formulation. Encoder throughput is a **producer**
concern (per-line repair and attestation are not bottlenecked by it) and is
exactly what the parameter-selection / perf-validation milestone must settle at
the chosen slot size.

### Update: precomputed twiddles — a ~10% win on the flat tree

Cause 3 (on-the-fly twiddles) has been addressed — the NTT now reads twiddles
from a cached precomputed table (`compute_twiddles`/`twiddles` in
`zoda/src/lib.rs`; local modification 4 in `VENDORED.md`). Output is
bit-identical (a reference test pins it against the old loop; the OCaml golden
vectors are unchanged).

Measured impact: **~6–11% faster at `n ≥ 1024`** — interleaved best-of-3,
on-the-fly vs precomputed, on the (flat) tree of this commit, same machine:

| `n = n'` | on-the-fly | precomputed |    Δ |
|---:|---:|---:|---:|
|   128 |  ~85 MB/s |  ~86 MB/s |  +1% |
|   256 | ~173 MB/s | ~179 MB/s |  +4% |
|   512 | ~292 MB/s | ~306 MB/s |  +5% |
|  1024 | ~389 MB/s | ~428 MB/s | +10% |
|  2048 | ~469 MB/s | ~499 MB/s |  +6% |
|  4096 | ~490 MB/s | ~537 MB/s | +10% |
|  8192 | ~472 MB/s | ~522 MB/s | +11% |
| 16384 | ~386 MB/s | ~419 MB/s |  +9% |

Replacing the per-butterfly running product (`w *= w_len`) with a table read is a
real win once the NTT is a meaningful share of `encode` — i.e. on the flat row
tree of this commit (and the later page-level tree), where the commit phase is
cheap. The gain is small/noisy at small `n`, where the NTT time is tiny and
overhead-dominated. *(It first looked perf-neutral when measured on an earlier
per-cell row tree, whose dominant Merkle commit — ~77% of `encode` — swamped the
NTT.)* The table is also a prerequisite for a SIMD butterfly, which gathers
twiddles from a table rather than carrying a per-lane running product.
