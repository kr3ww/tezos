# Vendored `starkdal` / `zoda` (ZODA tensor-variation crypto)

This directory is an **in-tree vendored snapshot** of the `zoda` crate from the
`starkdal` research repository, together with the minimal leanVM field crates it
depends on. It backs the post-quantum DAL (`lib_crypto_zodal`); see
`dal-pq-notes/` for the design and `dal-pq-notes/implementation-plan.md` Phase 0.

## Source

| | |
|---|---|
| Upstream repo | <https://github.com/murbard/starkdal> |
| Upstream commit | `cbe5d27fa90c7c11e77018096fbb661c7b45003d` (2026-05-16) |
| Imported on | 2026-06-10 |

## What was vendored, and why these crates

`zoda` (upstream `zoda/`, package `zoda-bench`) implements exactly the ZODA
**tensor variation** (Appendix E of Evans–Mohnblatt–Angeris 2025/034): the
construction these notes target. Upstream it does `pub use backend::*` and uses
two field types — `KoalaBear` and `QuinticExtensionFieldKB`.

The **degree-5 quintic extension** (`|E| = p⁵ ≈ 2¹⁵⁵`, fixed by design §5) is a
**bespoke leanVM type** — it is *not* available on crates.io (stock Plonky3 ships
only degree-4 and degree-8 binomial extensions for KoalaBear), and it compiles
only against leanVM's own `field`/`koala-bear` (the latter a fork of
`p3-monty-31`). So the self-contained closure `zoda` actually needs was vendored:

| Dir | Upstream path | Role |
|---|---|---|
| `zoda/` | `zoda/` | the tensor-variation encoder/verifier/decoder |
| `koala-bear/` | `leanvm/crates/backend/koala-bear/` | KoalaBear field + degree-5 quintic extension |
| `field/` | `leanvm/crates/backend/field/` | the finite-field trait framework |
| `utils/` | `leanvm/crates/backend/utils/` | small serde/array helpers |

The unused leanVM sibling crates (`whir`, `sumcheck`, `air`, `poseidon`,
`fiat-shamir`, …) were **not** vendored. `concrete-ntt` (SIMD NTT) and `blake3`
stay as ordinary crates.io dependencies.

## License

The leanVM field crates credit Plonky3 (MIT / Apache-2.0); `LICENSE.leanvm`
(Apache-2.0) is the leanVM repository license, preserved here. The `zoda` crate
carries no separate license file upstream.

## Provenance discipline

Per `dal-pq-notes/implementation-plan.md` Phase 0: the verbatim upstream snapshot
landed as a **single import commit**; every local change (build-system flattening,
the row-tree adaptation, the FFI surface) lives in **separate follow-up
commits**, so the delta-from-upstream stays visible and re-vendoring stays
tractable. Vendored code is excluded from the repo's lint/format gates.

## Local modifications (delta from upstream)

Each lands in its own commit so the delta-from-upstream stays auditable:

1. **Import** — verbatim, no changes.
2. **Build-system flattening** — removed leanVM workspace inheritance
   (`version.workspace`/`edition.workspace`/`*.workspace = true` deps), repointed
   `zoda`'s `backend` dependency to the vendored field crates and its
   `pub use backend::*` to `mt_field`/`mt_koala_bear`, renamed the `zoda` package
   (was `zoda-bench`), dropped the upstream `zoda` benchmark binary.
3. **Systematic cyclic encode** (`zoda/src/lib.rs`, design §1/§2) — upstream's
   NTT is `concrete-ntt` **negacyclic**, whose size-`k`/`2k` domains are not
   nested, so its encode is **non-systematic** (`Z` holds evaluations; the data
   is not verbatim in `Z`). The design needs `X̃` verbatim in `Z`'s top-left
   block for page openings, so the NTT engine is replaced with a **cyclic
   radix-2 NTT** over KoalaBear's 2-adic subgroup plus a **systematic low-degree
   extension** (`systematic_extend`/`_ef`). `encode`/`verify`/`decode_from_rows`
   are rewired to the cyclic domain; `decode` becomes a top-left projection. The
   `concrete-ntt` dependency is dropped. (Scalar, not SIMD — perf tuning is a
   later milestone; the before/after throughput and the headroom are recorded in
   `PERFORMANCE.md`. The Appendix-E proximity check is generator-agnostic, so it
   holds unchanged on the systematic generators.)
4. **Precomputed NTT twiddles** (`zoda/src/lib.rs`) — the cyclic NTT (step 3)
   read its twiddles by recomputing a running product (`w *= w_len`) per
   butterfly; they are now read from a per-`(log_n, inverse)` table cached
   process-wide (`compute_twiddles` / `twiddles`, leaked `&'static`). The
   transform output is **bit-identical** (a reference test pins it against the
   old loop). Measured perf-neutral on the scalar path (see `PERFORMANCE.md`);
   kept as **groundwork for the SIMD milestone**, where a vectorised butterfly
   must gather twiddles from a table.
5. **Tezos FFI helper surface** (`zoda/src/lib.rs`) — added the public
   `verify_row_line` / `verify_col_line` Merkle-inclusion helpers used by the
   OCaml binding, keeping the leaf-hash/tag convention inside the crate.
6. **Page-level row tree** (`zoda/src/lib.rs`, design §2) — the row tree is
   nested: an inner Merkle tree over each row's `m' / cells_per_page` **pages**
   (one leaf per aligned `cells_per_page`-cell block, `TAG_PAGE`), the outer row
   tree committing the `m` inner roots (`row_root`). Adds `open_page` /
   `verify_page` (sub-row rollup pages = one inner-tree leaf); `encode`,
   `verify`, and `verify_row_line` take `cells_per_page` and use the nested
   scheme — and because the leaf granularity determines `row_root`,
   `cells_per_page` is **fixed at commit time** (`encode` gains it; the page size
   is a protocol constant). `verify_row_line` / `verify_col_line` reject an empty
   line / zero page size (which would otherwise panic in `from_leaves` /
   `chunks(0)`) — they take untrusted bytes (gossip lines). The column tree stays
   flat (cell-level column trees are a separate, repair-only milestone).
   (Leaves are pages, not single cells: the protocol opens whole pages and never
   sub-page, so per-cell leaves would only inflate `commit` — the dominant encode
   cost; see `PERFORMANCE.md`.) Tests (in `mod tests`) ship with this change:
   proximity completeness **and soundness** (a random non-codeword `Z` with
   honest Merkle openings is rejected by the fold checks), page openings
   (verbatim data, tamper- and wrong-row-rejection across page sizes), and a
   **fuzz** test feeding malformed inputs to the verifiers (no panic).
7. **cargo-fuzz harness** (`zoda/fuzz/`) — a coverage-guided (libFuzzer + ASan)
   target over the verify boundary, for deeper exploration than the in-crate
   fuzz test. Standalone crate (own `[workspace]`); not part of the consensus
   build. See `zoda/fuzz/README.md`.
8. **Erasure decode** (`zoda/src/lib.rs`, `decode_rows`) — recover the data from
   *any* `n` rows of `Z` (systematic or parity), not just the systematic block:
   each `Z` column is a degree-`<n` polynomial, Lagrange-interpolated from the
   `n` samples and re-evaluated on the systematic points. Exposed over FFI
   (`starkdal_decode_rows`) and used by `Cryptobox.reconstruct_from_lines`.
   O(n²·n'), unoptimised — off the hot path (the optimised repair path is later).
   Tested (in `mod tests` and the OCaml suite): erasure decode from a random
   `n`-subset and from the parity rows only, distinct-rows / unusable-lines
   handling, and no silent corruption on wrong-length lines.
