//! ZODA Tensor Variation (Appendix E of Evans, Mohnblatt, Angeris 2025/034).
//!
//! Standard tensor code Z = G·X̃·G'^T entirely over base field F (4× expansion).
//! Proof of correct encoding via two short random-linear-combination vectors
//! z_r and z'_{r'} in extension field E. All NTTs are base-field.
//!
//! ## Key types
//!
//! - [`encode`] — encodes data matrix, produces [`ZodaEncoding`]
//! - [`ZodaCommitment`] — what the verifier receives (roots + proof vectors)
//! - [`verify`] — checks consistency from commitment + opened rows/columns
//! - [`decode_from_rows`] — recovers original data from Z rows
//! - `systematic_extend` — cyclic-NTT systematic Reed–Solomon extension (the
//!   data appears verbatim in Z's top-left block)

// Vendored field closure. Upstream this was `pub use backend::*`; the leanVM
// `backend` crate is not vendored — only the field types ZODA uses are
// (`KoalaBear`, `QuinticExtensionFieldKB`, and the field traits).
pub use mt_field::*;
pub use mt_koala_bear::*;
#[allow(unused_imports)]
use rayon::prelude::*;
use std::collections::HashMap;
use std::sync::{OnceLock, RwLock};

/// Base field: KoalaBear (p = 2^31 - 2^24 + 1, 31-bit prime, Montgomery form).
pub type F = KoalaBear;
/// Extension field: degree-5 over KoalaBear (|E| ~ 2^155, for proof vector security).
pub type EF = QuinticExtensionFieldKB;

/// KoalaBear prime.
pub const P: u64 = 0x7F000001;
/// Extension field degree.
pub const DIM: usize = 5;
/// BLAKE3 output size in bytes.
pub const HASH_LEN: usize = 32;
/// A BLAKE3 hash digest.
pub type Hash = [u8; HASH_LEN];

// ═══════════════════════════════════════════════════════════════════════════
//  Hashing (BLAKE3, raw Montgomery bytes)
// ═══════════════════════════════════════════════════════════════════════════

/// Domain-separated leaf hash. `tag` distinguishes row vs column Merkle trees.
fn hash_f_slice_tagged(tag: u8, data: &[F]) -> Hash {
    let mut hasher = blake3::Hasher::new();
    hasher.update(&[tag]);
    let bytes = unsafe {
        std::slice::from_raw_parts(
            data.as_ptr().cast::<u8>(),
            data.len() * std::mem::size_of::<F>(),
        )
    };
    hasher.update(bytes);
    *hasher.finalize().as_bytes()
}

// Whole-row leaf tag (upstream flat row tree). The Tezos row tree is nested
// cell-level (design §2), so this tag is currently unused; kept reserved for a
// future flat whole-row path (sampling fetch, design §2).
#[allow(dead_code)]
const TAG_ROW: u8 = 0x00;
const TAG_COL: u8 = 0x01;

const TAG_INTERNAL: u8 = 0x02;

// Tezos integration (page-level row tree, design §2): leaf tag for one page (an
// aligned `cells_per_page`-cell block) in a row's inner Merkle tree.
// Domain-separated from whole-line leaves.
const TAG_PAGE: u8 = 0x03;

fn hash_pair(left: &Hash, right: &Hash) -> Hash {
    let mut hasher = blake3::Hasher::new();
    hasher.update(&[TAG_INTERNAL]);
    hasher.update(left);
    hasher.update(right);
    *hasher.finalize().as_bytes()
}

// ═══════════════════════════════════════════════════════════════════════════
//  Cyclic radix-2 NTT + systematic Reed–Solomon extension
// ═══════════════════════════════════════════════════════════════════════════
//
// Tezos integration: the design's rollup page openings (§2) need a *systematic*
// encoding — the data appearing verbatim in Z's top-left n×n' block. That
// requires Reed–Solomon evaluation on *nested* multiplicative subgroups
// (size k ⊂ size 2k), i.e. a CYCLIC NTT. starkdal upstream uses a negacyclic
// NTT (concrete-ntt), whose size-k and size-2k domains are not nested, so its
// encode is non-systematic. We replace that engine here with a cyclic radix-2
// NTT over KoalaBear's 2-adic subgroup plus a systematic low-degree extension.
// (Scalar/clear, not SIMD — perf tuning is a later milestone.)

fn bit_reverse(x: usize, bits: usize) -> usize {
    let mut r = 0;
    let mut v = x;
    for _ in 0..bits {
        r = (r << 1) | (v & 1);
        v >>= 1;
    }
    r
}

/// Twiddle table for a size-`2^log_n` NTT: `tab[t] = root^t` for
/// `t ∈ [0, 2^{log_n-1})`, where `root` is the `n`-th root of unity (forward) or
/// its inverse. The butterfly stage with sub-transform length `len` reads the
/// twiddle for column `k` as `tab[k · (n / len)]`, which is the same value the
/// naïve loop would build by repeated multiplication (`w *= w_len`) — so the
/// transform output is bit-identical, only the per-butterfly `exp_u64` /
/// running product are gone. Empty for `n ≤ 1` (no butterfly stages).
fn compute_twiddles(log_n: usize, inverse: bool) -> Vec<F> {
    if log_n == 0 {
        return Vec::new();
    }
    let n = 1usize << log_n;
    let root = {
        let g = F::two_adic_generator(log_n);
        if inverse { g.inverse() } else { g }
    };
    let mut tab = Vec::with_capacity(n / 2);
    let mut w = F::ONE;
    for _ in 0..n / 2 {
        tab.push(w);
        w *= root;
    }
    tab
}

/// Process-wide cache of twiddle tables, keyed by `(log_n, inverse)`. Encode
/// runs many NTTs of the same handful of sizes (`n`, `n'`), so each table is
/// built once and shared (read-mostly). Tables live for the whole process, so
/// they are leaked to a `&'static` slice: the per-call read path then takes a
/// shared lock and copies a fat pointer (no atomic refcount churn across the
/// `rayon`-parallel encode), which matters because `ntt_inplace` is hot.
fn twiddles(log_n: usize, inverse: bool) -> &'static [F] {
    static CACHE: OnceLock<RwLock<HashMap<(usize, bool), &'static [F]>>> = OnceLock::new();
    let cache = CACHE.get_or_init(|| RwLock::new(HashMap::new()));
    if let Some(&tab) = cache.read().unwrap().get(&(log_n, inverse)) {
        return tab;
    }
    // Compute outside the write lock, then insert; if another thread raced us to
    // the same key, keep the existing entry (the tables are equal anyway).
    let tab = compute_twiddles(log_n, inverse);
    *cache
        .write()
        .unwrap()
        .entry((log_n, inverse))
        .or_insert_with(|| Box::leak(tab.into_boxed_slice()))
}

/// In-place cyclic NTT over the size-`a.len()` multiplicative subgroup (length a
/// power of two). Natural order in and out: forward gives
/// `a[t] = Σ_j coeffs[j] · ω^{jt}` with `ω = two_adic_generator(log2 len)` a
/// primitive `len`-th root of unity; inverse divides by `len`. Twiddles are read
/// from a cached precomputed table (see [`twiddles`]).
fn ntt_inplace(a: &mut [F], inverse: bool) {
    let n = a.len();
    debug_assert!(n.is_power_of_two());
    let log_n = n.trailing_zeros() as usize;
    for i in 0..n {
        let j = bit_reverse(i, log_n);
        if i < j {
            a.swap(i, j);
        }
    }
    if n > 1 {
        let tab = twiddles(log_n, inverse);
        let mut len = 2;
        while len <= n {
            let half = len / 2;
            let stride = n / len; // twiddle for column k is tab[k · stride]
            let mut start = 0;
            while start < n {
                for k in 0..half {
                    let w = tab[k * stride];
                    let u = a[start + k];
                    let v = a[start + k + half] * w;
                    a[start + k] = u + v;
                    a[start + k + half] = u - v;
                }
                start += len;
            }
            len <<= 1;
        }
    }
    if inverse {
        let n_inv = F::from_u32(n as u32).inverse();
        for x in a.iter_mut() {
            *x *= n_inv;
        }
    }
}

/// Interpolate `evals` (values on the size-`len` subgroup) to polynomial coeffs.
fn interpolate(evals: &[F]) -> Vec<F> {
    let mut c = evals.to_vec();
    ntt_inplace(&mut c, true);
    c
}

/// Evaluate `coeffs` on the coset `shift · ⟨ω⟩`: twist by `shift^j`, then NTT.
fn coset_evaluate(coeffs: &[F], shift: F) -> Vec<F> {
    let mut twisted = coeffs.to_vec();
    let mut s = F::ONE;
    for c in twisted.iter_mut() {
        *c *= s;
        s *= shift;
    }
    ntt_inplace(&mut twisted, false);
    twisted
}

/// Systematic rate-1/2 Reed–Solomon extension: `data` (length `k`, a power of
/// two) → a length-`2k` codeword `[data ‖ parity]`. The first `k` entries are
/// `data` verbatim (its evaluations on the size-`k` subgroup `⟨ω_k⟩`); the last
/// `k` are the parity (evaluations on the disjoint coset `ω_{2k}·⟨ω_k⟩`). Both
/// halves are evaluations of the unique degree-`<k` polynomial interpolating
/// `data`, so the whole is an `[2k, k]` RS codeword — systematic in this
/// `[systematic ‖ parity]` ordering (used consistently by encode/verify).
fn systematic_extend(data: &[F]) -> Vec<F> {
    let k = data.len();
    let coeffs = interpolate(data);
    // ω_{2k} generates the size-2k subgroup; ω_{2k}·⟨ω_k⟩ (with ⟨ω_k⟩ = the
    // squares ⟨ω_{2k}²⟩) is the disjoint coset, their union the whole group.
    let shift = F::two_adic_generator((2 * k).trailing_zeros() as usize);
    let parity = coset_evaluate(&coeffs, shift);
    let mut out = data.to_vec();
    out.extend_from_slice(&parity);
    out
}

/// [`systematic_extend`] lifted to the extension field, component-wise: the NTT
/// roots live in the base field, so each of the `DIM` `E`-coordinates extends
/// independently. Used by the verifier to apply the same generator `G`/`G'` to
/// the proof vectors.
fn systematic_extend_ef(data: &[EF]) -> Vec<EF> {
    let comps: Vec<Vec<F>> = (0..DIM)
        .map(|d| {
            let coord: Vec<F> = data
                .iter()
                .map(|e| e.as_basis_coefficients_slice()[d])
                .collect();
            systematic_extend(&coord)
        })
        .collect();
    (0..2 * data.len())
        .map(|i| {
            EF::from_basis_coefficients_slice(&[
                comps[0][i],
                comps[1][i],
                comps[2][i],
                comps[3][i],
                comps[4][i],
            ])
            .unwrap()
        })
        .collect()
}

// ═══════════════════════════════════════════════════════════════════════════
//  Merkle tree (BLAKE3)
// ═══════════════════════════════════════════════════════════════════════════

#[derive(Clone)]
pub struct MerkleTree {
    pub layers: Vec<Vec<Hash>>,
}

/// Sentinel for padding odd-length layers (distinct from any real hash).
const MERKLE_PAD: Hash = [0xFF; HASH_LEN];

impl MerkleTree {
    pub fn from_leaves(leaves: Vec<Hash>) -> Self {
        assert!(!leaves.is_empty());
        let mut layers = vec![leaves];
        while layers.last().unwrap().len() > 1 {
            let prev = layers.last().unwrap();
            let n = prev.len();
            let pairs = n / 2;
            let mut next = Vec::with_capacity(pairs + (n & 1));
            for i in 0..pairs {
                next.push(hash_pair(&prev[2 * i], &prev[2 * i + 1]));
            }
            if n % 2 != 0 {
                next.push(hash_pair(&prev[n - 1], &MERKLE_PAD));
            }
            layers.push(next);
        }
        Self { layers }
    }
    pub fn root(&self) -> Hash {
        self.layers.last().unwrap()[0]
    }
    pub fn open(&self, index: usize) -> MerkleProof {
        let mut path = Vec::with_capacity(self.layers.len() - 1);
        let mut idx = index;
        for layer in &self.layers[..self.layers.len() - 1] {
            let sibling = if idx % 2 == 0 {
                if idx + 1 < layer.len() {
                    layer[idx + 1]
                } else {
                    MERKLE_PAD
                }
            } else {
                layer[idx - 1]
            };
            path.push(sibling);
            idx /= 2;
        }
        MerkleProof { index, path }
    }
}

#[derive(Clone)]
pub struct MerkleProof {
    pub index: usize,
    pub path: Vec<Hash>,
}

impl MerkleProof {
    pub fn verify(&self, leaf_hash: &Hash, root: &Hash) -> bool {
        let mut current = *leaf_hash;
        let mut idx = self.index;
        for sibling in &self.path {
            current = if idx % 2 == 0 {
                hash_pair(&current, sibling)
            } else {
                hash_pair(sibling, &current)
            };
            idx /= 2;
        }
        current == *root
    }
    pub fn byte_size(&self) -> usize {
        self.path.len() * HASH_LEN
    }
}

// ── Page-level row tree (Tezos integration, design §2) ───────────────────────
//
// The protocol opens sub-row *pages*, which the upstream flat per-line tree
// cannot. So a row of `Z` is committed by a nested tree: an inner Merkle tree
// over its `m' / cells_per_page` PAGES (one leaf per aligned `cells_per_page`-
// cell block), and the outer row tree commits the `m` inner roots — its root is
// `row_root`. A whole-row open is still one outer path (recompute the inner root
// from the row's cells); a page open is one inner leaf path + that outer path.
// `cells_per_page` is fixed at encode time (the protocol's page size is a
// constant), so `row_root` depends on it. The column tree stays flat (upstream).
//
// (Leaves are pages, not single cells: the protocol opens whole pages and never
// sub-page, so one leaf per cell would only inflate the commitment — see
// PERFORMANCE.md / dal-pq-notes.)

/// Page-level leaf hash for a row's inner tree (one aligned `cells_per_page`
/// block per leaf).
fn page_leaf(page_cells: &[F]) -> Hash {
    hash_f_slice_tagged(TAG_PAGE, page_cells)
}

/// Inner Merkle tree over one row, chunked into `m' / cells_per_page` page
/// leaves. `cells_per_page` must divide `row_cells.len()`.
fn row_inner_tree(row_cells: &[F], cells_per_page: usize) -> MerkleTree {
    MerkleTree::from_leaves(row_cells.chunks(cells_per_page).map(page_leaf).collect())
}

/// Root of a row's inner page-level tree — i.e. that row's leaf in the outer
/// row tree.
fn row_inner_root(row_cells: &[F], cells_per_page: usize) -> Hash {
    row_inner_tree(row_cells, cells_per_page).root()
}

/// Fold a Merkle authentication `path` from `leaf` (at `index` in its layer) up
/// to the implied root, using the same node-hashing convention as
/// [`MerkleProof::verify`].
fn fold_path(index: usize, leaf: Hash, path: &[Hash]) -> Hash {
    let mut current = leaf;
    let mut idx = index;
    for sibling in path {
        current = if idx % 2 == 0 {
            hash_pair(&current, sibling)
        } else {
            hash_pair(sibling, &current)
        };
        idx /= 2;
    }
    current
}

// ═══════════════════════════════════════════════════════════════════════════
//  ZODA Tensor Variation (Appendix E)
// ═══════════════════════════════════════════════════════════════════════════

/// Breakdown of encode wall-clock time by phase.
pub struct EncodeTiming {
    /// Row encode: W' = X̃·G'^T (n base-field NTTs of size m').
    pub row_fft: std::time::Duration,
    /// Column encode: Z = G·W' (m' base-field NTTs of size m).
    pub col_fft: std::time::Duration,
    /// Merkle commitment of Z (two trees: by rows and by columns).
    pub commit: std::time::Duration,
    /// Proof vector computation (Fiat-Shamir + EF dot products + extra column NTTs).
    pub proof_vecs: std::time::Duration,
    /// Total wall time including all overhead.
    pub total: std::time::Duration,
}

/// Full encoding output. Contains the encoded matrix Z, Merkle trees,
/// proof vectors, and timing breakdown.
pub struct ZodaEncoding {
    /// Merkle tree committing Z row-by-row.
    pub tree_rows: MerkleTree,
    /// Merkle tree committing Z column-by-column.
    pub tree_cols: MerkleTree,
    /// Z in column-major layout: `z_col_vecs[col][row]` (m' columns of length m).
    pub z_col_vecs: Vec<Vec<F>>,
    /// Proof vector z_r = (X̃·G'^T)·ḡ_r (length n, in extension field).
    pub z_r: Vec<EF>,
    /// Proof vector z'_{r'} = (G·X̃)^T·ḡ'_{r'} (length n', in extension field).
    pub z_r_prime: Vec<EF>,
    /// Number of data rows.
    pub n: usize,
    /// Number of data columns.
    pub n_prime: usize,
    /// Codeword length for column code (= 2n).
    pub m: usize,
    /// Codeword length for row code (= 2n').
    pub m_prime: usize,
    /// Per-phase timing breakdown.
    pub timing: EncodeTiming,
}

/// What the verifier receives: Merkle roots + proof vectors + parameters.
/// Random vectors ḡ_r and ḡ'_{r'} are NOT stored — the verifier re-derives
/// them from the roots via Fiat-Shamir (prevents a malicious prover from
/// substituting different random vectors).
pub struct ZodaCommitment {
    pub root_rows: Hash,
    pub root_cols: Hash,
    pub z_r: Vec<EF>,       // proof vector (length n)
    pub z_r_prime: Vec<EF>, // proof vector (length n')
    pub n: usize,
    pub n_prime: usize,
    pub m: usize,
    pub m_prime: usize,
}

impl From<&ZodaEncoding> for ZodaCommitment {
    fn from(enc: &ZodaEncoding) -> Self {
        Self {
            root_rows: enc.tree_rows.root(),
            root_cols: enc.tree_cols.root(),
            z_r: enc.z_r.clone(),
            z_r_prime: enc.z_r_prime.clone(),
            n: enc.n,
            n_prime: enc.n_prime,
            m: enc.m,
            m_prime: enc.m_prime,
        }
    }
}

/// Derive the Fiat-Shamir seed from both Merkle roots.
fn fs_seed(root_rows: &Hash, root_cols: &Hash) -> Hash {
    let mut hasher = blake3::Hasher::new();
    hasher.update(root_rows);
    hasher.update(root_cols);
    *hasher.finalize().as_bytes()
}

/// Encode data matrix X̃ (n × n', row-major) using the tensor variation.
/// Z = G·X̃·G'^T is entirely base-field. Proof vectors z_r, z'_{r'} are in EF.
pub fn encode(data: &[F], n: usize, n_prime: usize, cells_per_page: usize) -> ZodaEncoding {
    assert_eq!(data.len(), n * n_prime);
    assert!(n.is_power_of_two() && n >= 32);
    assert!(n_prime.is_power_of_two() && n_prime >= 32);

    let m = 2 * n;
    let m_prime = 2 * n_prime;
    // `cells_per_page` is fixed at commit time: the row tree's leaves are pages,
    // so `row_root` depends on it (design §2; page size is a protocol constant).
    assert!(
        cells_per_page.is_power_of_two() && m_prime % cells_per_page == 0,
        "cells_per_page must be a power of two dividing m'"
    );
    // Rayon's global thread pool does not survive `fork()`, and the tezt test
    // runner executes tests in forked worker processes: a forked worker inherits
    // the pool's bookkeeping but none of its worker threads, so any rayon call
    // deadlocks. Real (node-sized) encodes (n in the hundreds) are worth
    // parallelizing; the tiny test-sized encodes (n = 32) run serially and stay
    // fork-safe. (A proper fix would make the FFI/pool fork-safe.)
    let parallel = n.saturating_mul(n_prime) >= 4096;

    let t_total = std::time::Instant::now();

    // Step 1: systematic row encode, W = X̃·G'^T (each data row of length n'
    // extended to m'). Systematic ⇒ W[i][0..n'] == X̃[i] verbatim.
    let t0 = std::time::Instant::now();
    let w_rows: Vec<Vec<F>> = if parallel {
        (0..n)
            .into_par_iter()
            .map(|row| systematic_extend(&data[row * n_prime..(row + 1) * n_prime]))
            .collect()
    } else {
        (0..n)
            .map(|row| systematic_extend(&data[row * n_prime..(row + 1) * n_prime]))
            .collect()
    };
    let row_fft = t0.elapsed();

    // Step 2: systematic column encode, Z = G·W (each column of length n
    // extended to m), stored column-major as z_col_vecs[col][row] = Z[row][col].
    // Systematic in both dimensions ⇒ Z[0..n][0..n'] == X̃ (the page quadrant).
    let t0 = std::time::Instant::now();
    let z_col_vecs: Vec<Vec<F>> = if parallel {
        (0..m_prime)
            .into_par_iter()
            .map(|col| {
                let column: Vec<F> = (0..n).map(|row| w_rows[row][col]).collect();
                systematic_extend(&column)
            })
            .collect()
    } else {
        (0..m_prime)
            .map(|col| {
                let column: Vec<F> = (0..n).map(|row| w_rows[row][col]).collect();
                systematic_extend(&column)
            })
            .collect()
    };
    let col_fft = t0.elapsed();

    // Step 3: Commit Z by rows AND by columns (domain-separated hashes)
    let t0 = std::time::Instant::now();
    let col_leaves: Vec<Hash> = if parallel {
        z_col_vecs
            .par_iter()
            .map(|col| hash_f_slice_tagged(TAG_COL, col))
            .collect()
    } else {
        z_col_vecs
            .iter()
            .map(|col| hash_f_slice_tagged(TAG_COL, col))
            .collect()
    };
    // Row tree is nested (page-level): each row's outer leaf is the root of its
    // inner page-tree, so the protocol can open sub-row pages (design §2). The
    // column tree stays flat (one whole-column leaf).
    let row_leaves: Vec<Hash> = if parallel {
        (0..m)
            .into_par_iter()
            .map(|row| {
                let row_data: Vec<F> = (0..m_prime).map(|col| z_col_vecs[col][row]).collect();
                row_inner_root(&row_data, cells_per_page)
            })
            .collect()
    } else {
        (0..m)
            .map(|row| {
                let row_data: Vec<F> = (0..m_prime).map(|col| z_col_vecs[col][row]).collect();
                row_inner_root(&row_data, cells_per_page)
            })
            .collect()
    };
    let tree_rows = MerkleTree::from_leaves(row_leaves);
    let tree_cols = MerkleTree::from_leaves(col_leaves);
    let commit = t0.elapsed();

    // Step 4: Proof vectors via Fiat-Shamir (randomness binds BOTH roots)
    let t0 = std::time::Instant::now();
    let seed = fs_seed(&tree_rows.root(), &tree_cols.root());
    let g_bar: Vec<EF> = derive_ef_vector(&seed, m_prime, b"ZODA_G_BAR");
    let g_bar_prime: Vec<EF> = derive_ef_vector(&seed, m, b"ZODA_G_BAR_PRIME");

    // u = W · ḡ_r ∈ EF^n  (W = X̃·G'^T, the systematic row encoding from step 1)
    let z_r: Vec<EF> = if parallel {
        (0..n)
            .into_par_iter()
            .map(|row| {
                let mut acc = EF::ZERO;
                for j in 0..m_prime {
                    acc += EF::from(w_rows[row][j]) * g_bar[j];
                }
                acc
            })
            .collect()
    } else {
        (0..n)
            .map(|row| {
                let mut acc = EF::ZERO;
                for j in 0..m_prime {
                    acc += EF::from(w_rows[row][j]) * g_bar[j];
                }
                acc
            })
            .collect()
    };

    // u' = (G·X̃)^T · ḡ'_{r'} ∈ EF^{n'}. The systematic column code gives
    // (G·X̃)[:,col] = Z[:,col] = z_col_vecs[col] for the data columns col < n'.
    let z_r_prime: Vec<EF> = if parallel {
        (0..n_prime)
            .into_par_iter()
            .map(|col| {
                let mut acc = EF::ZERO;
                for eval in 0..m {
                    acc += EF::from(z_col_vecs[col][eval]) * g_bar_prime[eval];
                }
                acc
            })
            .collect()
    } else {
        (0..n_prime)
            .map(|col| {
                let mut acc = EF::ZERO;
                for eval in 0..m {
                    acc += EF::from(z_col_vecs[col][eval]) * g_bar_prime[eval];
                }
                acc
            })
            .collect()
    };

    let proof_vecs = t0.elapsed();
    let total = t_total.elapsed();

    ZodaEncoding {
        tree_rows,
        tree_cols,
        z_col_vecs,
        z_r,
        z_r_prime,
        n,
        n_prime,
        m,
        m_prime,
        timing: EncodeTiming {
            row_fft,
            col_fft,
            commit,
            proof_vecs,
            total,
        },
    }
}

/// Derive EF random vector via BLAKE3 XOF with rejection sampling.
fn derive_ef_vector(seed: &Hash, len: usize, domain: &[u8]) -> Vec<EF> {
    let mut base_hasher = blake3::Hasher::new();
    base_hasher.update(seed);
    base_hasher.update(domain);
    let mut reader = base_hasher.finalize_xof();

    let mut vec = Vec::with_capacity(len);
    for _ in 0..len {
        let mut comps = [F::ZERO; DIM];
        for comp in &mut comps {
            loop {
                let mut buf = [0u8; 4];
                reader.fill(&mut buf);
                let val = u32::from_le_bytes(buf);
                if val < P as u32 {
                    *comp = F::from_u32(val);
                    break;
                }
                // Rejection: val >= P, XOF automatically advances to next bytes
            }
        }
        vec.push(EF::from_basis_coefficients_slice(&comps).unwrap());
    }
    vec
}

// ═══════════════════════════════════════════════════════════════════════════
//  Openings
// ═══════════════════════════════════════════════════════════════════════════

/// A row of Z with its Merkle authentication path (the outer path; the verifier
/// recomputes the row's inner cell-tree root from `data`).
pub struct RowOpening {
    pub index: usize,
    pub data: Vec<F>,
    pub proof: MerkleProof,
}
/// A column of Z with its Merkle authentication path (flat column tree).
pub struct ColOpening {
    pub index: usize,
    pub data: Vec<F>,
    pub proof: MerkleProof,
}

/// A rollup page (Tezos, design §2): an aligned, power-of-two block of
/// `cells_per_page` cells of row `row` of `Z`, with the two Merkle paths that
/// authenticate it against `row_root` — the in-row path (the page leaf up to the
/// row's inner page-tree root) and the row-to-`Z` path (that inner root up to
/// `row_root`). Verified by [`verify_page`].
pub struct PageOpening {
    pub row: usize,
    pub page_index: usize,
    pub cells_per_page: usize,
    pub cells: Vec<F>,
    pub in_row_path: Vec<Hash>,
    pub row_path: Vec<Hash>,
}

impl ZodaEncoding {
    pub fn open_row(&self, i: usize) -> RowOpening {
        let data: Vec<F> = (0..self.m_prime)
            .map(|col| self.z_col_vecs[col][i])
            .collect();
        RowOpening {
            index: i,
            data,
            proof: self.tree_rows.open(i),
        }
    }
    pub fn open_col(&self, j: usize) -> ColOpening {
        ColOpening {
            index: j,
            data: self.z_col_vecs[j].clone(),
            proof: self.tree_cols.open(j),
        }
    }

    /// Open the `page_index`-th aligned `cells_per_page`-cell page in row `row`
    /// of `Z` (a rollup page; design §2). `cells_per_page` must match the value
    /// `encode` committed to (the page size is fixed at commit time) and be a
    /// power of two dividing `m'`; the page must lie within the row.
    pub fn open_page(&self, row: usize, page_index: usize, cells_per_page: usize) -> PageOpening {
        assert!(row < self.m, "row index out of range");
        assert!(
            cells_per_page.is_power_of_two()
                && cells_per_page <= self.m_prime
                && self.m_prime % cells_per_page == 0,
            "cells_per_page must be a power of two dividing m'"
        );
        let pages_per_row = self.m_prime / cells_per_page;
        assert!(page_index < pages_per_row, "page index out of range");
        let start = page_index * cells_per_page;
        let row_cells: Vec<F> = (0..self.m_prime).map(|c| self.z_col_vecs[c][row]).collect();
        // The page is leaf `page_index` of the row's inner page-tree; the in-row
        // path runs from that leaf up to the inner root.
        let inner = row_inner_tree(&row_cells, cells_per_page);
        let in_row_path = inner.open(page_index).path;
        let row_path = self.tree_rows.open(row).path;
        PageOpening {
            row,
            page_index,
            cells_per_page,
            cells: row_cells[start..start + cells_per_page].to_vec(),
            in_row_path,
            row_path,
        }
    }
}

/// Verify a rollup page against `row_root` (design §2): rebuild the page leaf
/// from `cells`, fold the in-row path up to the row's inner page-tree root, then
/// fold the row-to-`Z` path up to `row_root`. `cells_per_page` must be a power
/// of two and equal to `cells.len()` (and match the value `encode` committed).
pub fn verify_page(
    row_root: &Hash,
    row: usize,
    page_index: usize,
    cells_per_page: usize,
    cells: &[F],
    in_row_path: &[Hash],
    row_path: &[Hash],
) -> bool {
    if !cells_per_page.is_power_of_two() || cells.len() != cells_per_page {
        return false;
    }
    let leaf = page_leaf(cells);
    let inner_root = fold_path(page_index, leaf, in_row_path);
    fold_path(row, inner_root, row_path) == *row_root
}

// ═══════════════════════════════════════════════════════════════════════════
//  Verification (Appendix E sampling algorithm)
// ═══════════════════════════════════════════════════════════════════════════

/// Outcome of the ZODA verification protocol (three checks + Merkle proofs).
pub struct VerifyResult {
    /// Number of row consistency checks attempted.
    pub row_checks: usize,
    /// Number of row consistency checks passed.
    pub row_passed: usize,
    /// Number of column consistency checks attempted.
    pub col_checks: usize,
    /// Number of column consistency checks passed.
    pub col_passed: usize,
    /// Whether the cross-check (ḡ'^T · G · z_r = ḡ^T · G' · z'_{r'}) passed.
    pub cross_check: bool,
    /// Whether all Merkle proofs verified against the committed roots.
    pub merkle_ok: bool,
}

impl VerifyResult {
    pub fn accept(&self) -> bool {
        self.merkle_ok
            && self.row_passed == self.row_checks
            && self.col_passed == self.col_checks
            && self.cross_check
    }
}

/// Verify ZODA proof from commitment + opened rows/columns.
/// Re-derives random vectors from the roots (doesn't trust the prover).
pub fn verify(
    comm: &ZodaCommitment,
    row_openings: &[RowOpening],
    col_openings: &[ColOpening],
    cells_per_page: usize,
) -> VerifyResult {
    // Re-derive random vectors from roots (Fiat-Shamir)
    let seed = fs_seed(&comm.root_rows, &comm.root_cols);
    let g_bar: Vec<EF> = derive_ef_vector(&seed, comm.m_prime, b"ZODA_G_BAR");
    let g_bar_prime: Vec<EF> = derive_ef_vector(&seed, comm.m, b"ZODA_G_BAR_PRIME");

    // Verify Merkle proofs (domain-separated hashes)
    let mut merkle_ok = true;
    for ro in row_openings {
        // Nested row tree: recompute the row's inner page-tree root, then check
        // the outer path to root_rows (design §2). Column tree stays flat.
        if !ro
            .proof
            .verify(&row_inner_root(&ro.data, cells_per_page), &comm.root_rows)
        {
            merkle_ok = false;
        }
    }
    for co in col_openings {
        if !co
            .proof
            .verify(&hash_f_slice_tagged(TAG_COL, &co.data), &comm.root_cols)
        {
            merkle_ok = false;
        }
    }

    // Check 6: W_S · ḡ_r = G_S · z_r  (G applied to the proof vector u = z_r)
    let g_zr = systematic_extend_ef(&comm.z_r);

    let mut row_checks = 0usize;
    let mut row_passed = 0usize;
    for ro in row_openings {
        let mut lhs = EF::ZERO;
        for j in 0..comm.m_prime {
            lhs += EF::from(ro.data[j]) * g_bar[j];
        }
        row_checks += 1;
        if lhs == g_zr[ro.index] {
            row_passed += 1;
        }
    }

    // Check 7: (Y^T)_{S'} · ḡ'_{r'} = G'_{S'} · z'_{r'}  (G' applied to u' = z'_{r'})
    let g_prime_zrp = systematic_extend_ef(&comm.z_r_prime);

    let mut col_checks = 0usize;
    let mut col_passed = 0usize;
    for co in col_openings {
        let mut lhs = EF::ZERO;
        for i in 0..comm.m {
            lhs += EF::from(co.data[i]) * g_bar_prime[i];
        }
        col_checks += 1;
        if lhs == g_prime_zrp[co.index] {
            col_passed += 1;
        }
    }

    // Check 8: ḡ'^T_{r'} · G · z_r = ḡ^T_r · G' · z'_{r'}
    let mut cross_lhs = EF::ZERO;
    for i in 0..comm.m {
        cross_lhs += g_bar_prime[i] * g_zr[i];
    }
    let mut cross_rhs = EF::ZERO;
    for j in 0..comm.m_prime {
        cross_rhs += g_bar[j] * g_prime_zrp[j];
    }

    VerifyResult {
        row_checks,
        row_passed,
        col_checks,
        col_passed,
        cross_check: cross_lhs == cross_rhs,
        merkle_ok,
    }
}

// ═══════════════════════════════════════════════════════════════════════════
//  Decoding
// ═══════════════════════════════════════════════════════════════════════════

/// Recover the data matrix X̃ (`n × n'`, row-major) from a full set of the `m`
/// rows of `Z`. Because the encoding is systematic, X̃ is exactly Z's top-left
/// `n × n'` block, so decoding is a projection — no inverse transform needed.
/// (Erasure reconstruction from an arbitrary `n`-row subset is a separate
/// capability, added with the repair / amplification work.)
pub fn decode_from_rows(
    z_rows: &[Vec<F>],
    _m: usize,
    _m_prime: usize,
    n: usize,
    n_prime: usize,
) -> Vec<F> {
    let mut data = Vec::with_capacity(n * n_prime);
    for row in z_rows.iter().take(n) {
        data.extend_from_slice(&row[..n_prime]);
    }
    data
}

/// The evaluation point of row `r` of `Z` under the `[systematic ‖ coset]`
/// ordering used by [`systematic_extend`] in the column dimension: rows
/// `0..n` are the systematic points `ω_n^r`, rows `n..m` the coset points
/// `ω_m^{2(r-n)+1}`. (All `m` points are distinct.)
fn column_point(r: usize, n: usize, m: usize) -> F {
    if r < n {
        F::two_adic_generator(n.trailing_zeros() as usize).exp_u64(r as u64)
    } else {
        F::two_adic_generator(m.trailing_zeros() as usize).exp_u64((2 * (r - n) + 1) as u64)
    }
}

/// Erasure-decode the data matrix X̃ (`n × n'`, row-major) from ANY `n` rows of
/// `Z`, given as `(row_index, full_row_of_m'_cells)` pairs. Each column of `Z`
/// is a degree-`<n` polynomial evaluated on the `m` row-points; we
/// Lagrange-interpolate that polynomial from the `n` provided samples and
/// re-evaluate it on the systematic points `H_n` to recover the data. Uses the
/// first `n` rows; the indices must be distinct. O(n²·n') — unoptimised, off the
/// hot path. (`decode_from_rows` is the fast systematic special case.)
pub fn decode_rows(
    indices: &[usize],
    rows: &[Vec<F>],
    n: usize,
    n_prime: usize,
    m: usize,
) -> Vec<F> {
    assert!(indices.len() >= n && rows.len() == indices.len());
    let xs: Vec<F> = (0..n).map(|i| column_point(indices[i], n, m)).collect();

    // master(X) = ∏ (X − xs[i]), ascending coeffs (length n+1).
    let mut master = vec![F::ZERO; n + 1];
    master[0] = F::ONE;
    let mut deg = 0usize;
    for &x in &xs {
        deg += 1;
        for k in (1..=deg).rev() {
            master[k] = master[k - 1] - x * master[k];
        }
        master[0] = F::ZERO - x * master[0];
    }

    // Per sample r: q_r(X) = master(X)/(X − xs[r]) (synthetic division) and the
    // Lagrange weight w_r = 1/q_r(xs[r]).
    let mut q = vec![vec![F::ZERO; n]; n];
    let mut w = vec![F::ZERO; n];
    for r in 0..n {
        let x = xs[r];
        let mut quo = vec![F::ZERO; n];
        quo[n - 1] = master[n];
        for k in (1..n).rev() {
            quo[k - 1] = master[k] + x * quo[k];
        }
        let mut qe = F::ZERO;
        for k in (0..n).rev() {
            qe = qe * x + quo[k];
        }
        w[r] = qe.inverse();
        q[r] = quo;
    }

    // Per data column j: interpolate coeffs P_j = Σ_r (y_{r,j}·w_r)·q_r, then
    // NTT to evaluate on H_n (natural order) → the data rows of that column.
    let mut data = vec![F::ZERO; n * n_prime];
    let mut coeffs = vec![F::ZERO; n];
    for j in 0..n_prime {
        for c in coeffs.iter_mut() {
            *c = F::ZERO;
        }
        for r in 0..n {
            let scale = rows[r][j] * w[r];
            for k in 0..n {
                coeffs[k] += scale * q[r][k];
            }
        }
        ntt_inplace(&mut coeffs, false);
        for t in 0..n {
            data[(t * n_prime) + j] = coeffs[t];
        }
    }
    data
}

/// Erasure-decode the data matrix X̃ (`n × n'`, row-major) from ANY `n'` columns
/// of `Z`, given as `(col_index, full_column_of_m_cells)` pairs. Each row of `Z`
/// is a degree-`<n'` polynomial (the systematic row encode `G'`) evaluated on the
/// `m'` column-points; we Lagrange-interpolate that polynomial from the `n'`
/// provided samples and re-evaluate it on the systematic points `H_{n'}` to
/// recover the data. Uses the first `n'` columns; the indices must be distinct.
/// O(n'²·n) — the column-dimension mirror of [`decode_rows`], for a repairer that
/// holds a column-majority instead of a row-majority (design §6).
pub fn decode_cols(
    indices: &[usize],
    cols: &[Vec<F>],
    n: usize,
    n_prime: usize,
    m_prime: usize,
) -> Vec<F> {
    assert!(indices.len() >= n_prime && cols.len() == indices.len());
    // Column `c` of `Z` sits at the systematic‖coset point of the *row* encoding;
    // `column_point` is parameterised by (index, data-dim, extended-dim), so it
    // serves the row dimension unchanged with (n', m').
    let xs: Vec<F> = (0..n_prime)
        .map(|i| column_point(indices[i], n_prime, m_prime))
        .collect();

    // master(X) = ∏ (X − xs[i]), ascending coeffs (length n'+1).
    let mut master = vec![F::ZERO; n_prime + 1];
    master[0] = F::ONE;
    let mut deg = 0usize;
    for &x in &xs {
        deg += 1;
        for k in (1..=deg).rev() {
            master[k] = master[k - 1] - x * master[k];
        }
        master[0] = F::ZERO - x * master[0];
    }

    // Per sample c: q_c(X) = master(X)/(X − xs[c]) (synthetic division) and the
    // Lagrange weight w_c = 1/q_c(xs[c]).
    let mut q = vec![vec![F::ZERO; n_prime]; n_prime];
    let mut w = vec![F::ZERO; n_prime];
    for c in 0..n_prime {
        let x = xs[c];
        let mut quo = vec![F::ZERO; n_prime];
        quo[n_prime - 1] = master[n_prime];
        for k in (1..n_prime).rev() {
            quo[k - 1] = master[k] + x * quo[k];
        }
        let mut qe = F::ZERO;
        for k in (0..n_prime).rev() {
            qe = qe * x + quo[k];
        }
        w[c] = qe.inverse();
        q[c] = quo;
    }

    // Per data row t: interpolate coeffs P_t = Σ_c (y_{c,t}·w_c)·q_c from the n'
    // column samples cols[c][t] (= Z[t][col_c]), then NTT to evaluate on H_{n'}
    // (natural order) → the data cells of that row. Output is row-major X̃.
    let mut data = vec![F::ZERO; n * n_prime];
    let mut coeffs = vec![F::ZERO; n_prime];
    for t in 0..n {
        for cf in coeffs.iter_mut() {
            *cf = F::ZERO;
        }
        for c in 0..n_prime {
            let scale = cols[c][t] * w[c];
            for k in 0..n_prime {
                coeffs[k] += scale * q[c][k];
            }
        }
        ntt_inplace(&mut coeffs, false);
        for j in 0..n_prime {
            data[(t * n_prime) + j] = coeffs[j];
        }
    }
    data
}

// ═══════════════════════════════════════════════════════════════════════════
//  Sampling helpers
// ═══════════════════════════════════════════════════════════════════════════

/// Generate unique sample indices via BLAKE3 XOF (cryptographic PRNG).
pub fn sample_indices(root: &Hash, domain_sep: u32, count: usize, modulus: usize) -> Vec<usize> {
    assert!(count <= modulus);
    let mut hasher = blake3::Hasher::new_keyed(root);
    hasher.update(&domain_sep.to_le_bytes());
    let mut reader = hasher.finalize_xof();

    let mut indices = Vec::with_capacity(count);
    let mut seen = vec![false; modulus];
    while indices.len() < count {
        let mut buf = [0u8; 8];
        reader.fill(&mut buf);
        let val = u64::from_le_bytes(buf);
        let idx = (val as usize) % modulus;
        if !seen[idx] {
            seen[idx] = true;
            indices.push(idx);
        }
    }
    indices
}

// ═══════════════════════════════════════════════════════════════════════════
//  Tezos integration surface
// ═══════════════════════════════════════════════════════════════════════════
//
// Thin public helpers used by the OCaml FFI binding
// (`src/rust_deps/rust_starkdal`). They keep the leaf-hashing / domain-tag and
// Merkle-walk convention inside this crate, so the binding never re-implements
// it. Local addition on top of the upstream snapshot — see VENDORED.md.

/// Merkle-inclusion check that `cells` is the row at `index` of `Z` committed
/// by `root_rows`. Recomputes the row's inner page-tree root from `cells` (the
/// nested row tree, design §2; `cells_per_page` must match what `encode`
/// committed), then checks the outer `path`. This is the per-line
/// gossip-validation check (design §4) — it confirms the line is the *committed*
/// one, and is **not** the proximity test (which folds whole lines against the
/// proof vectors at attestation).
pub fn verify_row_line(
    root_rows: &Hash,
    index: usize,
    cells: &[F],
    path: &[Hash],
    cells_per_page: usize,
) -> bool {
    // Reject malformed (untrusted) input without panicking: an empty line or a
    // zero page size has no inner tree (would panic in `chunks(0)` /
    // `from_leaves`). Any other length builds a (padded) tree and simply fails
    // to match the root.
    if cells.is_empty() || cells_per_page == 0 {
        return false;
    }
    MerkleProof {
        index,
        path: path.to_vec(),
    }
    .verify(&row_inner_root(cells, cells_per_page), root_rows)
}

/// As [`verify_row_line`], for a column of `Z` against `root_cols`.
pub fn verify_col_line(root_cols: &Hash, index: usize, cells: &[F], path: &[Hash]) -> bool {
    if cells.is_empty() {
        return false;
    }
    MerkleProof {
        index,
        path: path.to_vec(),
    }
    .verify(&hash_f_slice_tagged(TAG_COL, cells), root_cols)
}

// ── Attestation-time proximity test (design §3) ──────────────────────────────
//
// The encoding-correctness check: a held line is folded against the proof
// vectors `(u, u') = (z_r, z_r_prime)` with the Fiat–Shamir random vectors
// re-derived from the two roots, and matched against the RS-extension of the
// proof vector. This is the per-line slice of [`verify`]'s Check 6 / Check 7,
// plus the slot-global cross-check (Check 8) that binds `u` and `u'` together.
// Distinct from [`verify_row_line`]/[`verify_col_line`], which only Merkle-prove
// a line is the *committed* one — they do not certify `Z` is a tensor codeword.
//
// The proof vectors crossing the FFI are re-derived randomness, not trusted:
// `g_bar`/`g_bar_prime` come from the roots (not from the prover), exactly as in
// [`verify`], so a prover cannot substitute its own random vectors.

/// Proximity (proof-vector consistency) check for one ROW line of `Z`
/// (Check 6 of [`verify`], for a single opening): re-derive `ḡ_r` from the two
/// roots, fold the row's `cells` with it, and match against the `index`-th entry
/// of the RS-extended proof vector `u = z_r`. `u` has length `n`, so the
/// extension has length `m = 2·u.len()`; `cells` is a full row (`m'` cells).
/// Returns false on an out-of-range index or empty `cells`.
pub fn verify_row_proximity(
    root_rows: &Hash,
    root_cols: &Hash,
    u: &[EF],
    index: usize,
    cells: &[F],
) -> bool {
    let m = 2 * u.len();
    let m_prime = cells.len();
    if m_prime == 0 || index >= m {
        return false;
    }
    let seed = fs_seed(root_rows, root_cols);
    let g_bar = derive_ef_vector(&seed, m_prime, b"ZODA_G_BAR");
    let g_zr = systematic_extend_ef(u);
    let mut lhs = EF::ZERO;
    for j in 0..m_prime {
        lhs += EF::from(cells[j]) * g_bar[j];
    }
    lhs == g_zr[index]
}

/// As [`verify_row_proximity`], for one COLUMN line of `Z` (Check 7): fold the
/// column's `cells` with `ḡ'_{r'}` and match against the `index`-th entry of the
/// RS-extended proof vector `u' = z_r_prime` (length `n'`, extension length
/// `m' = 2·u_prime.len()`); `cells` is a full column (`m` cells).
pub fn verify_col_proximity(
    root_rows: &Hash,
    root_cols: &Hash,
    u_prime: &[EF],
    index: usize,
    cells: &[F],
) -> bool {
    let m_prime = 2 * u_prime.len();
    let m = cells.len();
    if m == 0 || index >= m_prime {
        return false;
    }
    let seed = fs_seed(root_rows, root_cols);
    let g_bar_prime = derive_ef_vector(&seed, m, b"ZODA_G_BAR_PRIME");
    let g_prime_zrp = systematic_extend_ef(u_prime);
    let mut lhs = EF::ZERO;
    for i in 0..m {
        lhs += EF::from(cells[i]) * g_bar_prime[i];
    }
    lhs == g_prime_zrp[index]
}

/// The slot-global proof-vector cross-check (Check 8 of [`verify`]):
/// `ḡ'^T · G · z_r = ḡ^T · G' · z'_{r'}`, binding the two proof vectors to each
/// other and to the roots-derived randomness. Independent of any opened line, so
/// every attester runs it once per slot before vouching for either dimension.
pub fn verify_proof_cross_check(
    root_rows: &Hash,
    root_cols: &Hash,
    u: &[EF],
    u_prime: &[EF],
) -> bool {
    let m = 2 * u.len();
    let m_prime = 2 * u_prime.len();
    let seed = fs_seed(root_rows, root_cols);
    let g_bar = derive_ef_vector(&seed, m_prime, b"ZODA_G_BAR");
    let g_bar_prime = derive_ef_vector(&seed, m, b"ZODA_G_BAR_PRIME");
    let g_zr = systematic_extend_ef(u);
    let g_prime_zrp = systematic_extend_ef(u_prime);
    let mut lhs = EF::ZERO;
    for i in 0..m {
        lhs += g_bar_prime[i] * g_zr[i];
    }
    let mut rhs = EF::ZERO;
    for j in 0..m_prime {
        rhs += g_bar[j] * g_prime_zrp[j];
    }
    lhs == rhs
}

// ═══════════════════════════════════════════════════════════════════════════
//  Tests (Tezos integration: randomized correctness + soundness)
// ═══════════════════════════════════════════════════════════════════════════

#[cfg(test)]
mod tests {
    use super::*;

    /// Tiny deterministic PRNG (SplitMix64) — randomized testing with no dev-deps.
    struct Rng(u64);
    impl Rng {
        fn new(seed: u64) -> Self {
            Rng(seed)
        }
        fn next_u64(&mut self) -> u64 {
            self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
            let mut z = self.0;
            z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
            z ^ (z >> 31)
        }
        fn f(&mut self) -> F {
            F::from_u32((self.next_u64() % P) as u32)
        }
        fn below(&mut self, n: usize) -> usize {
            (self.next_u64() % n as u64) as usize
        }
        fn data(&mut self, len: usize) -> Vec<F> {
            (0..len).map(|_| self.f()).collect()
        }
    }

    /// Independent `[2k, k]` RS-codeword check: reorder `cw` (in `[H_k ‖ coset]`
    /// order) to the natural size-`2k` subgroup order, inverse-NTT, and require
    /// the degree-`≥k` coefficients to vanish.
    fn is_rs_codeword(cw: &[F], k: usize) -> bool {
        if cw.len() != 2 * k {
            return false;
        }
        let mut nat = vec![F::ZERO; 2 * k];
        for t in 0..k {
            nat[2 * t] = cw[t];
            nat[2 * t + 1] = cw[k + t];
        }
        let coeffs = interpolate(&nat);
        coeffs[k..].iter().all(|&c| c == F::ZERO)
    }

    #[test]
    fn ntt_matches_naive_dft_and_inverts() {
        let mut rng = Rng::new(1);
        for log_n in [5usize, 6, 7] {
            let n = 1 << log_n;
            let coeffs = rng.data(n);
            let mut got = coeffs.clone();
            ntt_inplace(&mut got, false);
            let w = F::two_adic_generator(log_n);
            for k in 0..n {
                let wk = w.exp_u64(k as u64);
                let mut acc = F::ZERO;
                let mut p = F::ONE;
                for &c in &coeffs {
                    acc += c * p;
                    p *= wk;
                }
                assert_eq!(got[k], acc, "NTT != naive DFT (n={n}, k={k})");
            }
            let mut back = got.clone();
            ntt_inplace(&mut back, true);
            assert_eq!(back, coeffs, "INTT did not invert (n={n})");
        }
    }

    // ── twiddle-table precomputation (the perf fix) ──────────────────────────
    //
    // The cached twiddle table must produce a bit-identical NTT to the naïve
    // recompute-on-the-fly version it replaced. These tests pin that property
    // directly (against a reference copy of the old loop), independently of the
    // higher-level encode/golden-vector tests.

    /// A verbatim copy of the pre-optimisation NTT (twiddles built by an
    /// `exp_u64` per stage and a running `w *= w_len` per butterfly). The
    /// optimised `ntt_inplace` must match this exactly.
    fn ntt_inplace_reference(a: &mut [F], inverse: bool) {
        let n = a.len();
        assert!(n.is_power_of_two());
        let log_n = n.trailing_zeros() as usize;
        for i in 0..n {
            let j = bit_reverse(i, log_n);
            if i < j {
                a.swap(i, j);
            }
        }
        let root = {
            let g = F::two_adic_generator(log_n);
            if inverse { g.inverse() } else { g }
        };
        let mut len = 2;
        while len <= n {
            let w_len = root.exp_u64((n / len) as u64);
            let half = len / 2;
            let mut start = 0;
            while start < n {
                let mut w = F::ONE;
                for k in 0..half {
                    let u = a[start + k];
                    let v = a[start + k + half] * w;
                    a[start + k] = u + v;
                    a[start + k + half] = u - v;
                    w *= w_len;
                }
                start += len;
            }
            len <<= 1;
        }
        if inverse {
            let n_inv = F::from_u32(n as u32).inverse();
            for x in a.iter_mut() {
                *x *= n_inv;
            }
        }
    }

    #[test]
    fn twiddle_table_is_root_powers_and_in_bounds() {
        for log_n in 0..=10usize {
            let n = 1usize << log_n;
            for inverse in [false, true] {
                let tab = compute_twiddles(log_n, inverse);
                assert_eq!(tab.len(), n / 2, "table size (log_n={log_n})");
                if n == 1 {
                    continue;
                }
                let root = {
                    let g = F::two_adic_generator(log_n);
                    if inverse { g.inverse() } else { g }
                };
                // tab[t] == root^t
                let mut want = F::ONE;
                for (t, &got) in tab.iter().enumerate() {
                    assert_eq!(got, want, "tab[{t}] (log_n={log_n})");
                    want *= root;
                }
                // every index the butterfly reads (k·stride) is within bounds
                let mut len = 2;
                while len <= n {
                    let stride = n / len;
                    let max_k = len / 2 - 1;
                    assert!(
                        max_k * stride < tab.len(),
                        "index out of range (n={n}, len={len})"
                    );
                    len <<= 1;
                }
            }
        }
    }

    #[test]
    fn ntt_matches_reference_recompute() {
        let mut rng = Rng::new(42);
        // include the smallest sizes (1, 2) and the sizes encode actually uses
        for log_n in 0..=10usize {
            let n = 1usize << log_n;
            for _ in 0..8 {
                let input = rng.data(n);
                for inverse in [false, true] {
                    let mut got = input.clone();
                    let mut want = input.clone();
                    ntt_inplace(&mut got, inverse);
                    ntt_inplace_reference(&mut want, inverse);
                    assert_eq!(
                        got, want,
                        "optimised NTT != reference (n={n}, inverse={inverse})"
                    );
                }
                // forward then inverse round-trips back to the input
                let mut rt = input.clone();
                ntt_inplace(&mut rt, false);
                ntt_inplace(&mut rt, true);
                assert_eq!(rt, input, "round-trip (n={n})");
            }
        }
    }

    #[test]
    fn twiddles_cache_returns_consistent_tables() {
        // repeated calls (warm cache) yield identical contents to a fresh
        // compute, for both directions
        for log_n in [5usize, 6, 9] {
            for inverse in [false, true] {
                let fresh = compute_twiddles(log_n, inverse);
                let a = twiddles(log_n, inverse);
                let b = twiddles(log_n, inverse);
                assert_eq!(a, fresh.as_slice());
                assert_eq!(b, fresh.as_slice());
                assert!(std::ptr::eq(a, b), "cache should hand back the same table");
            }
        }
    }

    #[test]
    fn ntt_is_threadsafe_under_concurrent_first_use() {
        // Hammer the lazily-populated cache from many threads on sizes not used
        // by other tests, so first-insert races are actually exercised; each
        // thread must still get the reference result.
        let handles: Vec<_> = (0..16)
            .map(|seed| {
                std::thread::spawn(move || {
                    let mut rng = Rng::new(1000 + seed);
                    for &log_n in &[8usize, 10, 11] {
                        let n = 1usize << log_n;
                        let input = rng.data(n);
                        let mut got = input.clone();
                        let mut want = input.clone();
                        ntt_inplace(&mut got, false);
                        ntt_inplace_reference(&mut want, false);
                        assert_eq!(got, want, "race result (n={n})");
                    }
                })
            })
            .collect();
        for h in handles {
            h.join().unwrap();
        }
    }

    #[test]
    fn systematic_extend_is_systematic_codeword_and_deterministic() {
        let mut rng = Rng::new(2);
        for k in [32usize, 64, 128] {
            let data = rng.data(k);
            let cw = systematic_extend(&data);
            assert_eq!(cw.len(), 2 * k);
            assert_eq!(&cw[..k], &data[..], "data not verbatim (k={k})");
            assert!(is_rs_codeword(&cw, k), "not a degree-<k codeword (k={k})");
            assert_eq!(cw, systematic_extend(&data), "encode not deterministic");
        }
    }

    #[test]
    fn encode_is_systematic_decodes_and_yields_codewords() {
        let mut rng = Rng::new(3);
        for &(n, np) in &[(32usize, 32usize), (32, 64), (64, 32), (64, 128)] {
            let data = rng.data(n * np);
            let enc = encode(&data, n, np, 4);
            let z = |i: usize, j: usize| enc.z_col_vecs[j][i];
            // X̃ verbatim in the top-left n×n' block
            for i in 0..n {
                for j in 0..np {
                    assert_eq!(z(i, j), data[i * np + j], "not verbatim n={n} np={np}");
                }
            }
            // decode round-trips
            let z_rows: Vec<Vec<F>> = (0..enc.m)
                .map(|r| (0..enc.m_prime).map(|c| z(r, c)).collect())
                .collect();
            assert_eq!(decode_from_rows(&z_rows, enc.m, enc.m_prime, n, np), data);
            // every row is a G'-codeword, every column a G-codeword
            for i in 0..enc.m {
                let row: Vec<F> = (0..enc.m_prime).map(|c| z(i, c)).collect();
                assert!(is_rs_codeword(&row, np), "row {i} not a codeword");
            }
            for j in 0..enc.m_prime {
                assert!(
                    is_rs_codeword(&enc.z_col_vecs[j], n),
                    "col {j} not a codeword"
                );
            }
        }
    }

    #[test]
    fn proximity_accepts_honest_rejects_malformed() {
        let mut rng = Rng::new(4);
        let (n, np) = (32usize, 64usize);
        let cpp = 4usize;
        let enc = encode(&rng.data(n * np), n, np, cpp);
        let comm = ZodaCommitment::from(&enc);
        let rows: Vec<_> = (0..enc.m).map(|i| enc.open_row(i)).collect();
        let cols: Vec<_> = (0..enc.m_prime).map(|j| enc.open_col(j)).collect();
        assert!(
            verify(&comm, &rows, &cols, cpp).accept(),
            "honest encoding rejected"
        );

        // Soundness: a random (non-codeword) Z with *honest* Merkle openings and
        // mismatched proof vectors must be rejected by the fold/cross checks.
        let (m, mp) = (enc.m, enc.m_prime);
        let bad: Vec<Vec<F>> = (0..mp).map(|_| rng.data(m)).collect();
        let col_leaves: Vec<Hash> = bad
            .iter()
            .map(|c| hash_f_slice_tagged(TAG_COL, c))
            .collect();
        let row_leaves: Vec<Hash> = (0..m)
            .map(|r| row_inner_root(&(0..mp).map(|c| bad[c][r]).collect::<Vec<_>>(), cpp))
            .collect();
        let tr = MerkleTree::from_leaves(row_leaves);
        let tc = MerkleTree::from_leaves(col_leaves);
        let bad_comm = ZodaCommitment {
            root_rows: tr.root(),
            root_cols: tc.root(),
            z_r: enc.z_r.clone(),
            z_r_prime: enc.z_r_prime.clone(),
            n,
            n_prime: np,
            m,
            m_prime: mp,
        };
        let bad_rows: Vec<RowOpening> = (0..m)
            .map(|i| RowOpening {
                index: i,
                data: (0..mp).map(|c| bad[c][i]).collect(),
                proof: tr.open(i),
            })
            .collect();
        let bad_cols: Vec<ColOpening> = (0..mp)
            .map(|j| ColOpening {
                index: j,
                data: bad[j].clone(),
                proof: tc.open(j),
            })
            .collect();
        let res = verify(&bad_comm, &bad_rows, &bad_cols, cpp);
        assert!(
            res.merkle_ok,
            "Merkle should pass (honest openings to the bad roots)"
        );
        assert!(
            !res.accept(),
            "malformed Z accepted — proximity check failed to reject"
        );
    }

    #[test]
    fn per_line_proximity_accepts_honest_rejects_tampered() {
        let mut rng = Rng::new(9);
        let (n, np) = (32usize, 64usize);
        let cpp = 4usize;
        let enc = encode(&rng.data(n * np), n, np, cpp);
        let rr = enc.tree_rows.root();
        let rc = enc.tree_cols.root();
        let row = |i: usize| {
            (0..enc.m_prime)
                .map(|c| enc.z_col_vecs[c][i])
                .collect::<Vec<F>>()
        };

        // Honest rows and columns pass their per-line fold; the cross-check holds.
        for i in 0..enc.m {
            assert!(
                verify_row_proximity(&rr, &rc, &enc.z_r, i, &row(i)),
                "honest row {i} rejected by proximity"
            );
        }
        for j in 0..enc.m_prime {
            assert!(
                verify_col_proximity(&rr, &rc, &enc.z_r_prime, j, &enc.z_col_vecs[j]),
                "honest col {j} rejected by proximity"
            );
        }
        assert!(
            verify_proof_cross_check(&rr, &rc, &enc.z_r, &enc.z_r_prime),
            "honest cross-check failed"
        );

        // A tampered cell breaks that line's fold (Merkle would catch it too, but
        // this is the proximity slice). Out-of-range indices are rejected.
        let mut bad = row(0);
        bad[rng.below(np * 2)] += F::from_u32(1);
        assert!(
            !verify_row_proximity(&rr, &rc, &enc.z_r, 0, &bad),
            "tampered row accepted by proximity"
        );
        assert!(
            !verify_row_proximity(&rr, &rc, &enc.z_r, enc.m, &row(0)),
            "out-of-range row index accepted"
        );

        // The cross-check binds (u, u'): swapping in another slot's u' fails it,
        // catching an encoder that ships mutually-inconsistent proof vectors.
        let other = encode(&rng.data(n * np), n, np, cpp);
        assert!(
            !verify_proof_cross_check(&rr, &rc, &enc.z_r, &other.z_r_prime),
            "cross-check accepted a foreign u'"
        );
    }

    #[test]
    fn pages_open_verbatim_data_and_reject_tampering() {
        let mut rng = Rng::new(5);
        let (n, np) = (64usize, 64usize);
        let data = rng.data(n * np);
        // `cells_per_page` is fixed at commit time now, so re-encode per cpp.
        for &cpp in &[1usize, 4, 16, np] {
            let enc = encode(&data, n, np, cpp);
            let comm = ZodaCommitment::from(&enc);
            let pages = np / cpp;
            for _ in 0..20 {
                let row = rng.below(n);
                let pidx = rng.below(pages);
                let p = enc.open_page(row, pidx, cpp);
                assert!(verify_page(
                    &comm.root_rows,
                    row,
                    pidx,
                    cpp,
                    &p.cells,
                    &p.in_row_path,
                    &p.row_path
                ));
                for k in 0..cpp {
                    assert_eq!(
                        p.cells[k],
                        data[row * np + pidx * cpp + k],
                        "page cell != data"
                    );
                }
                let mut tampered = p.cells.clone();
                tampered[rng.below(cpp)] += F::from_u32(1);
                assert!(!verify_page(
                    &comm.root_rows,
                    row,
                    pidx,
                    cpp,
                    &tampered,
                    &p.in_row_path,
                    &p.row_path
                ));
                let wrong_row = (row + 1) % n;
                assert!(!verify_page(
                    &comm.root_rows,
                    wrong_row,
                    pidx,
                    cpp,
                    &p.cells,
                    &p.in_row_path,
                    &p.row_path
                ));
            }
        }
    }

    #[test]
    fn erasure_decode_from_any_n_rows() {
        let mut rng = Rng::new(11);
        for &(n, np) in &[(32usize, 32usize), (32, 64), (64, 32)] {
            let data = rng.data(n * np);
            let enc = encode(&data, n, np, 4);
            let m = enc.m;
            let z = |i: usize, j: usize| enc.z_col_vecs[j][i];
            let full_row = |i: usize| (0..enc.m_prime).map(|j| z(i, j)).collect::<Vec<F>>();
            // a few random n-subsets of the m rows (mixing systematic + parity)
            for _ in 0..5 {
                let mut seen = vec![false; m];
                let mut indices = Vec::with_capacity(n);
                while indices.len() < n {
                    let r = rng.below(m);
                    if !seen[r] {
                        seen[r] = true;
                        indices.push(r);
                    }
                }
                let rows: Vec<Vec<F>> = indices.iter().map(|&r| full_row(r)).collect();
                let recovered = decode_rows(&indices, &rows, n, np, m);
                assert_eq!(recovered, data, "erasure decode mismatch (n={n}, n'={np})");
            }
        }
    }

    #[test]
    fn erasure_decode_from_any_n_cols() {
        let mut rng = Rng::new(13);
        for &(n, np) in &[(32usize, 32usize), (32, 64), (64, 32)] {
            let data = rng.data(n * np);
            let enc = encode(&data, n, np, 4);
            let m_prime = enc.m_prime;
            // `z_col_vecs[j]` is already the full column j of Z (length m).
            let full_col = |j: usize| enc.z_col_vecs[j].clone();
            // a few random n'-subsets of the m' columns (mixing systematic + parity)
            for _ in 0..5 {
                let mut seen = vec![false; m_prime];
                let mut indices = Vec::with_capacity(np);
                while indices.len() < np {
                    let c = rng.below(m_prime);
                    if !seen[c] {
                        seen[c] = true;
                        indices.push(c);
                    }
                }
                let cols: Vec<Vec<F>> = indices.iter().map(|&c| full_col(c)).collect();
                let recovered = decode_cols(&indices, &cols, n, np, m_prime);
                assert_eq!(
                    recovered, data,
                    "erasure decode-cols mismatch (n={n}, n'={np})"
                );
            }
        }
    }

    // Parse-boundary fuzzing: the verifiers take untrusted bytes (gossip lines,
    // refutation page proofs), so on *any* malformed input — empty/odd-length
    // cells, mismatched paths, huge indices, arbitrary cells_per_page — they must
    // return `false`, never panic.
    #[test]
    fn fuzz_verifiers_no_panic_on_malformed() {
        let mut rng = Rng::new(7);
        let rand_hash = |r: &mut Rng| {
            let mut h = [0u8; HASH_LEN];
            for b in h.iter_mut() {
                *b = (r.next_u64() & 0xff) as u8;
            }
            h
        };
        for _ in 0..3000 {
            let root = rand_hash(&mut rng);
            let index = rng.next_u64() as usize; // arbitrary, incl. out-of-range
            let cells: Vec<F> = (0..rng.below(70)).map(|_| rng.f()).collect(); // incl. 0
            let path: Vec<Hash> = (0..rng.below(20)).map(|_| rand_hash(&mut rng)).collect();
            let cpp = rng.below(70); // incl. 0 and non-powers-of-two
            let page_cells: Vec<F> = (0..rng.below(70)).map(|_| rng.f()).collect();
            let in_row: Vec<Hash> = (0..rng.below(20)).map(|_| rand_hash(&mut rng)).collect();
            let res = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                let a = verify_row_line(&root, index, &cells, &path, cpp);
                let b = verify_col_line(&root, index, &cells, &path);
                let c = verify_page(&root, index, index, cpp, &page_cells, &in_row, &path);
                a || b || c
            }));
            assert!(res.is_ok(), "a verifier panicked on malformed input");
        }
    }
}
