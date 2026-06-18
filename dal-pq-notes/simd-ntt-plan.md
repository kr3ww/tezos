# SIMD cyclic-NTT — implementation plan

*(2026-06-16. Companion to `PERFORMANCE.md` and `VENDORED.md` modification 9 in
the vendored `starkdal`.)*

## Goal

Recover most of the 2–4.5× encode slowdown (`PERFORMANCE.md` cause 1) by
vectorising the **base-field** cyclic NTT, keeping output **bit-identical**
(golden vectors hold on every target) and the systematic `[data ‖ parity]`
layout intact. Encode is a producer-side CPU cost, so this is a throughput
optimisation, not a consensus change.

## Survey findings (what the tree gives us)

- **No NTT in the vendored crates** — must write one. Plonky3 `p3-dft` exists
  upstream and our field is a `p3-monty-31` fork, so it's a usable reference /
  fallback, not a drop-in.
- **Packed KoalaBear already exists:** `F::Packing : PackedField<Scalar = F>`,
  `WIDTH` = 8 (AVX2) / 16 (AVX-512) / 4 (NEON) / 1 (`no_packing` scalar
  fallback). Provides broadcast (`F -> Packing` via `.into()`), packed ±,
  packed×packed, packed×broadcast-scalar, `from_slice`/`as_slice`, `interleave`,
  `packed_powers`. So we do **not** write field arithmetic.
- **Encode is already `rayon`-parallel per line** (`into_par_iter` over the `n`
  rows / `m'` columns, each calling `systematic_extend`).

## Decided forks

1. **Vectorisation strategy: batch across transforms (lane *i* = transform
   *i*).** Encode is many *independent same-size* transforms, so packing one
   transform per lane makes every op naturally packed, keeps twiddles as scalar
   broadcasts, needs **no intra-transform shuffles**, and adapts to any `WIDTH`
   automatically. Cost: a transpose/gather of `WIDTH` lines into a
   lane-interleaved buffer (cheap, localised).
   *Rejected:* vectorise-within-one-transform — the radix-2 butterfly's two
   halves are adjacent in early stages, forcing shuffles / a six-step reorder;
   more intricate for no extra benefit given our shape.
2. **Route: hand-write a batched NTT generic over `F::Packing`; do not vendor
   `p3-dft`.** We need the systematic `[data ‖ parity]` cyclic LDE specifically
   (not a plain DFT); the packed primitives already exist; writing generic over
   `F::Packing` gives the scalar fallback, portability, and cross-target
   determinism *for free* (same exact modular arithmetic at every width).
   *Fallback:* adapt `p3-dft` if hand-writing underperforms.

## Build & dispatch — how the SIMD actually reaches the binary

*(The "A vs B" question, investigated 2026-06-16.)*

Findings from the build system:

- The `rust_deps` build (which compiles zoda) is governed by
  `src/rust_deps/.cargo/config.toml` → `rustflags = ["-Awarnings"]` only. **No
  `target-cpu`, no `target-feature`.** The root `.cargo/config.toml`'s
  `+crt-static` is scoped to the riscv musl target, not the host build.
- The vendored field SIMD is **compile-time `target_feature`-gated**:
  `#[cfg(all(target_arch = "x86_64", target_feature = "avx2"))]` selects the
  AVX2 packed type, else `no_packing` (scalar). The intrinsic fns are `#[inline]`
  but carry **no `#[target_feature(enable = …)]`**, so they are compiled only
  when the whole crate is built with the feature — **not runtime-dispatchable as
  vendored.**
- Octez ships a **`static`/release** profile (musl static binaries, portable)
  built for the **baseline x86-64** target (must run on any x86-64 → no AVX2).
  **No first-party runtime-feature-detection precedent** (`is_x86_feature_-
  detected!` / `#[target_feature]`) exists.

Consequences:

- On **x86-64**: the default / release / static binary compiles the **scalar**
  path. A `F::Packing`-generic kernel stays scalar there; it lights up only when
  built with `RUSTFLAGS=-C target-cpu=native` (or `+avx2`, or an `x86-64-v3`
  baseline).
- On **aarch64** (Graviton, Apple Silicon, ARM servers): **NEON is part of the
  ARMv8-A baseline and on by default in rustc**, so the WIDTH-4 NEON packed path
  is compiled **automatically** — the kernel gets SIMD for free on ARM, even in
  the shipped binary. *(Confirm once: `rustc --print cfg --target
  aarch64-unknown-linux-gnu | grep neon`.)*

So the choice is:

- **(A) compile-time, generic over `F::Packing`** — free NEON SIMD on ARM; x86
  needs `target-cpu=native` / `+avx2` / a v3 baseline (operator rebuild or a
  release-baseline policy change). Minimal code, no new `unsafe`, automatic
  scalar fallback + cross-target determinism.
- **(B) x86 runtime dispatch** — would need either invasive surgery on the
  vendored `field`/`koala-bear` crates (un-gate the avx2 modules + add
  `#[target_feature(enable = "avx2")]` to the intrinsics + a multiversion
  wrapper), which fights upstream's design and bloats the re-vendoring delta; or
  a per-crate build-flag / build-std hack. Substantially more work **specifically
  because the vendored SIMD isn't dispatch-ready.**

### Recommendation: do A

Write the kernel generic over `F::Packing`. That delivers:

- free SIMD on aarch64 release binaries (NEON);
- AVX2/AVX-512 for any x86 operator who rebuilds with `target-cpu=native` (a
  documented dal-node tuning step — encode is a producer cost, so
  operator-tunable is acceptable, and this is a research/shownet deployment, not
  mainnet);
- a portable, deterministic, scalar default on x86 with zero risk.

Then, if/when the official **x86** portable binary must be fast *without*
operator rebuild, evaluate as a **separate** effort (its own plan): either raise
the release x86 baseline to `x86-64-v3` (AVX2 included; a release-team
portability-policy call — Haswell+, ~2015) or the full runtime-dispatch route
(B). Don't take on B's vendored-crate surgery now, before the kernel's speedup is
even measured.

## Implementation steps

1. Confirm `F::Packing`'s ops cover the butterfly; build a local `+avx2`
   (`target-cpu=native`) toolchain setup for benchmarking.
2. `ntt_batched(cols: &mut [F::Packing], log_n, inverse)` — the same radix-2
   algorithm as `ntt_inplace`, over `Packing` lanes, reading scalar twiddles
   from the existing precomputed table (modification 9) and broadcasting per
   butterfly; bit-reversal on the packed array.
3. Transpose helpers: gather `WIDTH` scalar lines (rows/cols of the matrix) into
   a `Vec<F::Packing>` and scatter back; route the remainder (#lines not a
   multiple of `WIDTH`) through the scalar `ntt_inplace`.
4. Rewire `encode` steps 1–2: chunk the `n` row-extends / `m'` column-extends
   into `WIDTH`-groups, batched-NTT each group, `rayon` across groups; add a
   batched sibling of `systematic_extend` (interpolate + coset-evaluate over
   `Packing`).
5. Keep scalar `ntt_inplace` as the reference + remainder path, and for the
   verifier's EF transforms (`systematic_extend_ef`) — **EF SIMD is out of
   scope** (verifier-side, lower priority).

## Testing / determinism gates

- **Reference-equality:** batched NTT == scalar `ntt_inplace` per lane, across
  sizes / directions / random data (extend `ntt_matches_reference_recompute`).
- **Golden vectors unchanged** — the cross-target determinism guarantee. Must
  match the *same* hex on x86 scalar, x86 `+avx2`, and ideally aarch64/NEON in
  CI.
- Existing zoda + OCaml suites green.
- **Benchmark gate: ≥2× on `n = 512`** (best-of-N, on a `+avx2` build) or stop
  and reconsider — don't pay the `unsafe`/complexity cost for less. Re-run
  `encode_bench` before/after (as for twiddles — that taught us to *measure*,
  not assume).

## Effort / risk

Medium–High, ~days to ~1.5 weeks. Risk concentrated in the encode-path refactor
(transpose + batching) and cross-target determinism verification. The kernel
itself is low-risk — generic over the existing, tested packed ops. The
build/dispatch decision is settled (A); B is explicitly deferred.
