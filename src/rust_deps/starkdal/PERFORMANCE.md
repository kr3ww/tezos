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
`after` is this crate's cyclic-systematic encode **with the page-level row tree**.
`n = n'` runs from 128 up to the GB-class 16384 (~1 GiB slot):

| `n = n'` |    data | **before** — upstream negacyclic SIMD | **after** — cyclic systematic, page-level | slowdown |
|---:|---:|---:|---:|---:|
|   128 | 0.07 MB |  ~90 MB/s |  ~85 MB/s | ~1.1× |
|   256 | 0.26 MB | ~195 MB/s | ~179 MB/s | ~1.1× |
|   512 | 1.05 MB | ~342 MB/s | ~310 MB/s | ~1.1× |
|  1024 | 4.19 MB | ~579 MB/s | ~423 MB/s | ~1.4× |
|  2048 | 16.8 MB | ~748 MB/s | ~486 MB/s | ~1.5× |
|  4096 | 67.1 MB | ~847 MB/s | ~520 MB/s | ~1.6× |
|  8192 |  268 MB | ~862 MB/s | ~490 MB/s | ~1.8× |
| 16384 | 1.07 GB | ~588 MB/s | ~411 MB/s | ~1.4× |

With the page-level row tree, the encoder is near-parity (~1.1×) at small `n` but
the **gap widens with size** to ~1.5–1.8× at the GB-class — upstream's negacyclic
NTT is **SIMD** (`concrete-ntt`) and keeps scaling while our cyclic NTT is
**scalar** and plateaus (~500 MB/s); both fall off at 16384 (memory-bound). The
page tree itself adds essentially no throughput over the flat tree it replaced
(compare the previous commit). This widening gap is the NTT headroom a SIMD
kernel would recover (explored on branch `zodal-simd-ntt`, not merged).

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

## Encode phase breakdown (page-level)

Per-phase timing from `encode_bench` (the `EncodeTiming` fields), page-level
tree, best of 3 at `n = n' = 512` (AMD Ryzen 9 9950X):

| phase | scalar | share |
|---|---:|---:|
| `proof_vecs` | ~1.7 ms | **~48 %** |
| `row_fft` + `col_fft` (the NTTs) | ~1.1 ms | ~31 % |
| `commit` (Merkle / BLAKE3) | ~0.8 ms | ~21 % |
| **total** | **~3.6 ms** | |

Lever ranking: (1) `proof_vecs`, (2) the NTT, (3) `commit`. `proof_vecs` — the
Fiat–Shamir proof-vector step, two dense extension-field matrix-vector products
(`u = W·ḡ ∈ EF^n`, `u' = Zᵀ·ḡ' ∈ EF^{n'}`) — is the largest single phase: degree-5
`EF`×`F` arithmetic over the whole of `Z`, inherent to the ZODA proximity proof
and independent of the NTT. The page-level row tree keeps `commit` to ~⅕ of
`encode` (one BLAKE3 leaf per `cells_per_page` block, not per cell).
