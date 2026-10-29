// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! Thin OCaml FFI binding over the vendored `zoda` crate (ZODA tensor
//! variation; see `src/rust_deps/starkdal/`).
//!
//! It exposes the narrow surface that `lib_crypto_zodal`'s `Cryptobox` needs:
//! `encode` (→ an opaque prover handle), row/column root + proof-vector
//! accessors, whole-line openings, per-line Merkle validation, erasure
//! reconstruction, and the Fiat–Shamir index sampler. Cell-level *page*
//! openings (rollup refutation) and the attestation-time proximity verifier
//! are added by later milestones.
//!
//! ## Wire encoding
//!
//! All field data crosses the FFI as raw little-endian bytes:
//! - a base-field element `F` (KoalaBear) is 4 bytes (its Montgomery `u32`);
//! - an extension-field element `EF` (degree-5) is `5 * 4 = 20` bytes, its
//!   basis coefficients in order;
//! - a Merkle hash is 32 bytes; a Merkle path is the concatenation of its
//!   sibling hashes.
//!
//! A row/column of `Z` is the little-endian concatenation of its `F` cells.

use ocaml::{Pointer, Value};
use zoda::*;

const F_BYTES: usize = 4;
const EF_BYTES: usize = DIM * F_BYTES;

// ── Field <-> bytes ─────────────────────────────────────────────────────────
// `F` is layout-compatible with its Montgomery `u32` (the vendored crate relies
// on the same reinterpretation when hashing and when feeding concrete-ntt).

#[inline]
fn f_from_raw(x: u32) -> F {
    unsafe { *(&x as *const u32 as *const F) }
}

#[inline]
fn f_to_raw(x: F) -> u32 {
    unsafe { *(&x as *const F as *const u32) }
}

fn f_vec_from_bytes(b: &[u8]) -> Result<Vec<F>, String> {
    if b.len() % F_BYTES != 0 {
        return Err(format!("field byte length {} not a multiple of 4", b.len()));
    }
    Ok(b.chunks_exact(F_BYTES)
        .map(|c| f_from_raw(u32::from_le_bytes([c[0], c[1], c[2], c[3]])))
        .collect())
}

fn f_vec_to_bytes(v: &[F]) -> Vec<u8> {
    let mut out = Vec::with_capacity(v.len() * F_BYTES);
    for &x in v {
        out.extend_from_slice(&f_to_raw(x).to_le_bytes());
    }
    out
}

fn ef_vec_to_bytes(v: &[EF]) -> Vec<u8> {
    let mut out = Vec::with_capacity(v.len() * EF_BYTES);
    for e in v {
        for &c in e.as_basis_coefficients_slice() {
            out.extend_from_slice(&f_to_raw(c).to_le_bytes());
        }
    }
    out
}

/// Inverse of [`ef_vec_to_bytes`]: parse a concatenation of `DIM`-coefficient
/// extension-field elements (each `EF_BYTES` little-endian bytes). Used to read
/// the proof vectors `(u, u')` back from the wire for the proximity test.
fn ef_vec_from_bytes(b: &[u8]) -> Result<Vec<EF>, String> {
    if b.len() % EF_BYTES != 0 {
        return Err(format!(
            "extension-field byte length {} not a multiple of {EF_BYTES}",
            b.len()
        ));
    }
    b.chunks_exact(EF_BYTES)
        .map(|chunk| {
            let coeffs: Vec<F> = (0..DIM)
                .map(|d| {
                    let o = d * F_BYTES;
                    f_from_raw(u32::from_le_bytes([
                        chunk[o],
                        chunk[o + 1],
                        chunk[o + 2],
                        chunk[o + 3],
                    ]))
                })
                .collect();
            EF::from_basis_coefficients_slice(&coeffs)
                .ok_or_else(|| "invalid extension-field element".to_string())
        })
        .collect()
}

fn path_from_bytes(b: &[u8]) -> Result<Vec<Hash>, String> {
    if b.len() % HASH_LEN != 0 {
        return Err(format!("path byte length {} not a multiple of 32", b.len()));
    }
    Ok(b.chunks_exact(HASH_LEN)
        .map(|c| {
            let mut h = [0u8; HASH_LEN];
            h.copy_from_slice(c);
            h
        })
        .collect())
}

fn path_to_bytes(path: &[Hash]) -> Vec<u8> {
    let mut out = Vec::with_capacity(path.len() * HASH_LEN);
    for h in path {
        out.extend_from_slice(h);
    }
    out
}

fn hash_from_bytes(b: &[u8]) -> Result<Hash, String> {
    if b.len() != HASH_LEN {
        return Err(format!("root must be {HASH_LEN} bytes, got {}", b.len()));
    }
    let mut h = [0u8; HASH_LEN];
    h.copy_from_slice(b);
    Ok(h)
}

// ── Opaque prover handle ─────────────────────────────────────────────────────

/// A full ZODA encoding of one slot: the extended square `Z`, its two Merkle
/// trees, and the proof vectors. Held by the producer; never crosses the wire.
#[ocaml::sig]
pub struct Encoding(ZodaEncoding);

ocaml::custom!(Encoding);

// ── Encoding ─────────────────────────────────────────────────────────────────

/// Encode the `n * n'` data matrix `data` (row-major base-field cells) into the
/// tensor square `Z`. `n` and `n'` must be powers of two `>= 32`. The row tree's
/// leaves are pages of `cells_per_page` cells (the page size is fixed at commit
/// time, so `row_root` depends on it); `cells_per_page` must be a power of two
/// dividing `m' = 2·n'`.
#[ocaml::func]
#[ocaml::sig("bytes -> int -> int -> int -> (encoding, string) result")]
pub fn starkdal_encode(
    data: &[u8],
    n: ocaml::Int,
    n_prime: ocaml::Int,
    cells_per_page: ocaml::Int,
) -> Result<Pointer<Encoding>, String> {
    let (n, n_prime, cells_per_page) = (n as usize, n_prime as usize, cells_per_page as usize);
    if !(n.is_power_of_two() && n >= 32 && n_prime.is_power_of_two() && n_prime >= 32) {
        return Err(format!(
            "n={n}, n'={n_prime} must both be powers of two >= 32"
        ));
    }
    let m_prime = 2 * n_prime;
    if !(cells_per_page.is_power_of_two()
        && cells_per_page <= m_prime
        && m_prime % cells_per_page == 0)
    {
        return Err(format!(
            "cells_per_page={cells_per_page} must be a power of two dividing m'={m_prime}"
        ));
    }
    let expected = n * n_prime * F_BYTES;
    if data.len() != expected {
        return Err(format!("data length {} != n*n'*4 = {expected}", data.len()));
    }
    let x = f_vec_from_bytes(data)?;
    Ok(Pointer::alloc_custom(Encoding(encode(
        &x,
        n,
        n_prime,
        cells_per_page,
    ))))
}

/// The row-root of `Z` (the durable slot commitment; 32 bytes).
#[ocaml::func]
#[ocaml::sig("encoding -> bytes")]
pub fn starkdal_row_root(enc: &Encoding) -> Value {
    let root = enc.0.tree_rows.root();
    unsafe { Value::bytes(root) }
}

/// The column-root of `Z` (32 bytes; transient, attestation window only).
#[ocaml::func]
#[ocaml::sig("encoding -> bytes")]
pub fn starkdal_col_root(enc: &Encoding) -> Value {
    let root = enc.0.tree_cols.root();
    unsafe { Value::bytes(root) }
}

/// The first proof vector `u = z_r` (length `n`, extension-field bytes).
#[ocaml::func]
#[ocaml::sig("encoding -> bytes")]
pub fn starkdal_proof_u(enc: &Encoding) -> Value {
    unsafe { Value::bytes(ef_vec_to_bytes(&enc.0.z_r)) }
}

/// The second proof vector `u' = z'_{r'}` (length `n'`, extension-field bytes).
#[ocaml::func]
#[ocaml::sig("encoding -> bytes")]
pub fn starkdal_proof_u_prime(enc: &Encoding) -> Value {
    unsafe { Value::bytes(ef_vec_to_bytes(&enc.0.z_r_prime)) }
}

/// The proof-vector digest `H(len(u) ‖ u ‖ len(u') ‖ u')` (BLAKE3, 32 bytes) —
/// the on-chain pin for the off-chain proof vectors (design §1). Computed over
/// the wire bytes of `u` and `u'` (as returned by
/// `starkdal_proof_u`/`_u_prime`), length-prefixed (8-byte LE) so the digest
/// binds the `(u, u')` *pair* and not just the concatenation — otherwise the
/// encoder could equivocate different splits of the same byte stream to
/// different attesters. BLAKE3 is kept in Rust (the protocol never hashes).
#[ocaml::func]
#[ocaml::sig("u:bytes -> u_prime:bytes -> bytes")]
pub fn starkdal_proof_digest(u: &[u8], u_prime: &[u8]) -> Value {
    let mut hasher = blake3::Hasher::new();
    hasher.update(&(u.len() as u64).to_le_bytes());
    hasher.update(u);
    hasher.update(&(u_prime.len() as u64).to_le_bytes());
    hasher.update(u_prime);
    let digest = *hasher.finalize().as_bytes();
    unsafe { Value::bytes(digest) }
}

/// The dimensions `(n, n', m, m')`: data side lengths and codeword side lengths
/// (`m = 2n`, `m' = 2n'` at rate 1/2).
#[ocaml::func]
#[ocaml::sig("encoding -> int * int * int * int")]
pub fn starkdal_dims(enc: &Encoding) -> (ocaml::Int, ocaml::Int, ocaml::Int, ocaml::Int) {
    let e = &enc.0;
    (
        e.n as ocaml::Int,
        e.n_prime as ocaml::Int,
        e.m as ocaml::Int,
        e.m_prime as ocaml::Int,
    )
}

/// Open row `i` of `Z`: `(cells, merkle_path)`, the path authenticating it
/// against the row-root.
#[ocaml::func]
#[ocaml::sig("encoding -> int -> (bytes * bytes, string) result")]
pub fn starkdal_open_row(enc: &Encoding, i: ocaml::Int) -> Result<(Value, Value), String> {
    let i = i as usize;
    if i >= enc.0.m {
        return Err(format!("row index {i} out of range (m = {})", enc.0.m));
    }
    let ro = enc.0.open_row(i);
    let cells = f_vec_to_bytes(&ro.data);
    let path = path_to_bytes(&ro.proof.path);
    Ok(unsafe { (Value::bytes(cells), Value::bytes(path)) })
}

/// Open column `j` of `Z`: `(cells, merkle_path)` against the column-root.
#[ocaml::func]
#[ocaml::sig("encoding -> int -> (bytes * bytes, string) result")]
pub fn starkdal_open_col(enc: &Encoding, j: ocaml::Int) -> Result<(Value, Value), String> {
    let j = j as usize;
    if j >= enc.0.m_prime {
        return Err(format!(
            "column index {j} out of range (m' = {})",
            enc.0.m_prime
        ));
    }
    let co = enc.0.open_col(j);
    let cells = f_vec_to_bytes(&co.data);
    let path = path_to_bytes(&co.proof.path);
    Ok(unsafe { (Value::bytes(cells), Value::bytes(path)) })
}

// ── Attestation-time proximity test (design §3) ──────────────────────────────

/// Per-line ROW proximity check (the encoding-correctness fold, not Merkle):
/// fold the row `cells` against the Fiat–Shamir random vector re-derived from
/// the two roots, and match the RS-extended proof vector `u` at `index`. `u` is
/// the off-chain proof vector `z_r` in extension-field bytes (`EF_BYTES` per
/// element). See `zoda::verify_row_proximity`.
#[ocaml::func]
#[ocaml::sig(
    "root_rows:bytes -> root_cols:bytes -> u:bytes -> index:int -> cells:bytes -> (bool, string) result"
)]
pub fn starkdal_verify_row_proximity(
    root_rows: &[u8],
    root_cols: &[u8],
    u: &[u8],
    index: ocaml::Int,
    cells: &[u8],
) -> Result<bool, String> {
    let rr = hash_from_bytes(root_rows)?;
    let rc = hash_from_bytes(root_cols)?;
    let u = ef_vec_from_bytes(u)?;
    let cells = f_vec_from_bytes(cells)?;
    Ok(verify_row_proximity(&rr, &rc, &u, index as usize, &cells))
}

/// As [`starkdal_verify_row_proximity`], for a COLUMN line against the proof
/// vector `u_prime` (`z_r_prime`). See `zoda::verify_col_proximity`.
#[ocaml::func]
#[ocaml::sig(
    "root_rows:bytes -> root_cols:bytes -> u_prime:bytes -> index:int -> cells:bytes -> (bool, string) result"
)]
pub fn starkdal_verify_col_proximity(
    root_rows: &[u8],
    root_cols: &[u8],
    u_prime: &[u8],
    index: ocaml::Int,
    cells: &[u8],
) -> Result<bool, String> {
    let rr = hash_from_bytes(root_rows)?;
    let rc = hash_from_bytes(root_cols)?;
    let u_prime = ef_vec_from_bytes(u_prime)?;
    let cells = f_vec_from_bytes(cells)?;
    Ok(verify_col_proximity(
        &rr,
        &rc,
        &u_prime,
        index as usize,
        &cells,
    ))
}

/// The slot-global proof-vector cross-check binding `(u, u')` to each other and
/// to the roots-derived randomness. Run once per slot before vouching. See
/// `zoda::verify_proof_cross_check`.
#[ocaml::func]
#[ocaml::sig(
    "root_rows:bytes -> root_cols:bytes -> u:bytes -> u_prime:bytes -> (bool, string) result"
)]
pub fn starkdal_verify_proof_cross_check(
    root_rows: &[u8],
    root_cols: &[u8],
    u: &[u8],
    u_prime: &[u8],
) -> Result<bool, String> {
    let rr = hash_from_bytes(root_rows)?;
    let rc = hash_from_bytes(root_cols)?;
    let u = ef_vec_from_bytes(u)?;
    let u_prime = ef_vec_from_bytes(u_prime)?;
    Ok(verify_proof_cross_check(&rr, &rc, &u, &u_prime))
}

// ── Stateless verification / reconstruction ──────────────────────────────────

/// Check that `cells` is the row at `index` committed by `row_root`
/// (Merkle inclusion only — the gossip-validation check, not the proximity
/// test). The row tree is page-level, so `cells_per_page` must match the value
/// used at encode time.
#[ocaml::func]
#[ocaml::sig(
    "row_root:bytes -> index:int -> cells:bytes -> path:bytes -> cells_per_page:int -> (bool, string) result"
)]
pub fn starkdal_verify_row_line(
    row_root: &[u8],
    index: ocaml::Int,
    cells: &[u8],
    path: &[u8],
    cells_per_page: ocaml::Int,
) -> Result<bool, String> {
    let root = hash_from_bytes(row_root)?;
    let cells = f_vec_from_bytes(cells)?;
    let path = path_from_bytes(path)?;
    Ok(verify_row_line(
        &root,
        index as usize,
        &cells,
        &path,
        cells_per_page as usize,
    ))
}

/// As [`starkdal_verify_row_line`], for a column against `col_root`.
#[ocaml::func]
#[ocaml::sig("col_root:bytes -> index:int -> cells:bytes -> path:bytes -> (bool, string) result")]
pub fn starkdal_verify_col_line(
    col_root: &[u8],
    index: ocaml::Int,
    cells: &[u8],
    path: &[u8],
) -> Result<bool, String> {
    let root = hash_from_bytes(col_root)?;
    let cells = f_vec_from_bytes(cells)?;
    let path = path_from_bytes(path)?;
    Ok(verify_col_line(&root, index as usize, &cells, &path))
}

/// Reconstruct the original `n * n'` data matrix from all `m` rows of `Z`.
/// `rows` is the row-major concatenation of the `m` rows, each of `m'` cells.
#[ocaml::func]
#[ocaml::sig(
    "rows:bytes -> m:int -> m_prime:int -> n:int -> n_prime:int -> (bytes, string) result"
)]
pub fn starkdal_reconstruct_from_rows(
    rows: &[u8],
    m: ocaml::Int,
    m_prime: ocaml::Int,
    n: ocaml::Int,
    n_prime: ocaml::Int,
) -> Result<Value, String> {
    let (m, m_prime, n, n_prime) = (m as usize, m_prime as usize, n as usize, n_prime as usize);
    // Validate the geometry before any indexing/allocation (untrusted sizes):
    // non-empty, data dims within codeword dims, and no size overflow.
    if m == 0 || m_prime == 0 || n > m || n_prime > m_prime {
        return Err(format!(
            "bad dims: n={n}, n'={n_prime}, m={m}, m'={m_prime}"
        ));
    }
    let row_len = match m_prime.checked_mul(F_BYTES) {
        Some(x) => x,
        None => return Err("m' too large".to_string()),
    };
    let total = match m.checked_mul(row_len) {
        Some(x) => x,
        None => return Err("m too large".to_string()),
    };
    if rows.len() != total {
        return Err(format!("rows length {} != m*m'*4 = {total}", rows.len()));
    }
    let z_rows: Result<Vec<Vec<F>>, String> = (0..m)
        .map(|r| f_vec_from_bytes(&rows[r * row_len..(r + 1) * row_len]))
        .collect();
    let z_rows = z_rows?;
    let data = decode_from_rows(&z_rows, m, m_prime, n, n_prime);
    Ok(unsafe { Value::bytes(f_vec_to_bytes(&data)) })
}

/// Erasure-decode the data matrix from ANY `n` rows of `Z`. `indices` is the
/// little-endian 4-byte row index per line; `rows` is the concatenation of those
/// lines' cells (each a full row of `m'` cells). The indices must be distinct
/// and `< m`; the first `n` lines are used. Returns the `n*n'` data cells.
#[ocaml::func]
#[ocaml::sig(
    "indices:bytes -> rows:bytes -> n:int -> n_prime:int -> m:int -> m_prime:int -> (bytes, string) result"
)]
pub fn starkdal_decode_rows(
    indices: &[u8],
    rows: &[u8],
    n: ocaml::Int,
    n_prime: ocaml::Int,
    m: ocaml::Int,
    m_prime: ocaml::Int,
) -> Result<Value, String> {
    let (n, n_prime, m, m_prime) = (n as usize, n_prime as usize, m as usize, m_prime as usize);
    if n == 0 || n_prime > m_prime || n > m {
        return Err(format!(
            "bad dims: n={n}, n'={n_prime}, m={m}, m'={m_prime}"
        ));
    }
    if indices.len() % 4 != 0 {
        return Err("indices length not a multiple of 4".to_string());
    }
    let n_lines = indices.len() / 4;
    if n_lines < n {
        return Err(format!("not enough lines: {n_lines} < {n}"));
    }
    let row_len = match m_prime.checked_mul(F_BYTES) {
        Some(x) => x,
        None => return Err("m' too large".to_string()),
    };
    let total = match n_lines.checked_mul(row_len) {
        Some(x) => x,
        None => return Err("rows too large".to_string()),
    };
    if rows.len() != total {
        return Err(format!(
            "rows length {} != n_lines*m'*4 = {total}",
            rows.len()
        ));
    }
    // first n indices, validated distinct and in range
    let idx: Vec<usize> = (0..n)
        .map(|i| {
            let o = i * 4;
            u32::from_le_bytes([indices[o], indices[o + 1], indices[o + 2], indices[o + 3]])
                as usize
        })
        .collect();
    if idx.iter().any(|&x| x >= m) {
        return Err("row index out of range".to_string());
    }
    let mut sorted = idx.clone();
    sorted.sort_unstable();
    sorted.dedup();
    if sorted.len() != n {
        return Err("row indices must be distinct".to_string());
    }
    let row_vecs: Result<Vec<Vec<F>>, String> = (0..n)
        .map(|i| f_vec_from_bytes(&rows[i * row_len..(i + 1) * row_len]))
        .collect();
    let row_vecs = row_vecs?;
    let data = decode_rows(&idx, &row_vecs, n, n_prime, m);
    Ok(unsafe { Value::bytes(f_vec_to_bytes(&data)) })
}

/// Erasure-decode the data matrix from ANY `n'` columns of `Z`. `indices` is the
/// little-endian 4-byte column index per line; `cols` is the concatenation of
/// those lines' cells (each a full column of `m` cells). The indices must be
/// distinct and `< m'`; the first `n'` lines are used. Returns the `n*n'` data
/// cells. Column-dimension mirror of [`starkdal_decode_rows`].
#[ocaml::func]
#[ocaml::sig(
    "indices:bytes -> cols:bytes -> n:int -> n_prime:int -> m:int -> m_prime:int -> (bytes, string) result"
)]
pub fn starkdal_decode_cols(
    indices: &[u8],
    cols: &[u8],
    n: ocaml::Int,
    n_prime: ocaml::Int,
    m: ocaml::Int,
    m_prime: ocaml::Int,
) -> Result<Value, String> {
    let (n, n_prime, m, m_prime) = (n as usize, n_prime as usize, m as usize, m_prime as usize);
    if n_prime == 0 || n_prime > m_prime || n > m {
        return Err(format!(
            "bad dims: n={n}, n'={n_prime}, m={m}, m'={m_prime}"
        ));
    }
    if indices.len() % 4 != 0 {
        return Err("indices length not a multiple of 4".to_string());
    }
    let n_lines = indices.len() / 4;
    if n_lines < n_prime {
        return Err(format!("not enough lines: {n_lines} < {n_prime}"));
    }
    let col_len = match m.checked_mul(F_BYTES) {
        Some(x) => x,
        None => return Err("m too large".to_string()),
    };
    let total = match n_lines.checked_mul(col_len) {
        Some(x) => x,
        None => return Err("cols too large".to_string()),
    };
    if cols.len() != total {
        return Err(format!(
            "cols length {} != n_lines*m*4 = {total}",
            cols.len()
        ));
    }
    // first n' indices, validated distinct and in range
    let idx: Vec<usize> = (0..n_prime)
        .map(|i| {
            let o = i * 4;
            u32::from_le_bytes([indices[o], indices[o + 1], indices[o + 2], indices[o + 3]])
                as usize
        })
        .collect();
    if idx.iter().any(|&x| x >= m_prime) {
        return Err("column index out of range".to_string());
    }
    let mut sorted = idx.clone();
    sorted.sort_unstable();
    sorted.dedup();
    if sorted.len() != n_prime {
        return Err("column indices must be distinct".to_string());
    }
    let col_vecs: Result<Vec<Vec<F>>, String> = (0..n_prime)
        .map(|i| f_vec_from_bytes(&cols[i * col_len..(i + 1) * col_len]))
        .collect();
    let col_vecs = col_vecs?;
    let data = decode_cols(&idx, &col_vecs, n, n_prime, m_prime);
    Ok(unsafe { Value::bytes(f_vec_to_bytes(&data)) })
}

/// Sample `count` distinct indices in `[0, modulus)` deterministically from
/// `root` via the Fiat–Shamir XOF (the same sampler the verifier uses).
#[ocaml::func]
#[ocaml::sig(
    "root:bytes -> domain_sep:int -> count:int -> modulus:int -> (int array, string) result"
)]
pub fn starkdal_sample_indices(
    root: &[u8],
    domain_sep: ocaml::Int,
    count: ocaml::Int,
    modulus: ocaml::Int,
) -> Result<Vec<ocaml::Int>, String> {
    let root = hash_from_bytes(root)?;
    let (count, modulus) = (count as usize, modulus as usize);
    if count > modulus {
        return Err(format!("count {count} > modulus {modulus}"));
    }
    Ok(sample_indices(&root, domain_sep as u32, count, modulus)
        .into_iter()
        .map(|i| i as ocaml::Int)
        .collect())
}

// ── Rollup page openings (cell-level row tree) ───────────────────────────────

/// Open the `page_index`-th aligned block of `cells_per_page` cells in row `row`
/// of `Z` (a rollup page; design §2). Returns `(cells, in_row_path, row_path)`:
/// the page cells, the in-row Merkle path (block node → the row's inner
/// cell-tree root) and the row-to-`Z` path (inner root → `row_root`).
/// `cells_per_page` must be a power of two dividing `m'`.
#[ocaml::func]
#[ocaml::sig(
    "encoding -> row:int -> page_index:int -> cells_per_page:int -> (bytes * bytes * bytes, string) result"
)]
pub fn starkdal_open_page(
    enc: &Encoding,
    row: ocaml::Int,
    page_index: ocaml::Int,
    cells_per_page: ocaml::Int,
) -> Result<(Value, Value, Value), String> {
    let (row, page_index, cpp) = (row as usize, page_index as usize, cells_per_page as usize);
    let m_prime = enc.0.m_prime;
    if row >= enc.0.m {
        return Err(format!("row index {row} out of range (m = {})", enc.0.m));
    }
    if !(cpp.is_power_of_two() && cpp <= m_prime && m_prime % cpp == 0) {
        return Err(format!(
            "cells_per_page {cpp} must be a power of two dividing m' = {m_prime}"
        ));
    }
    if (page_index + 1) * cpp > m_prime {
        return Err(format!(
            "page_index {page_index} out of range ({} pages)",
            m_prime / cpp
        ));
    }
    let p = enc.0.open_page(row, page_index, cpp);
    let cells = f_vec_to_bytes(&p.cells);
    let in_row = path_to_bytes(&p.in_row_path);
    let row_path = path_to_bytes(&p.row_path);
    Ok(unsafe {
        (
            Value::bytes(cells),
            Value::bytes(in_row),
            Value::bytes(row_path),
        )
    })
}

/// Verify a rollup page against `row_root` (design §2): rebuild the block's
/// subtree node from `cells`, fold the in-row path to the row's inner root, then
/// fold the row-to-`Z` path to `row_root`. `cells_per_page` must be a power of
/// two and equal to the number of `cells`.
#[ocaml::func]
#[ocaml::sig(
    "row_root:bytes -> row:int -> page_index:int -> cells_per_page:int -> cells:bytes -> in_row_path:bytes -> row_path:bytes -> (bool, string) result"
)]
pub fn starkdal_verify_page(
    row_root: &[u8],
    row: ocaml::Int,
    page_index: ocaml::Int,
    cells_per_page: ocaml::Int,
    cells: &[u8],
    in_row_path: &[u8],
    row_path: &[u8],
) -> Result<bool, String> {
    let root = hash_from_bytes(row_root)?;
    let cells = f_vec_from_bytes(cells)?;
    let in_row_path = path_from_bytes(in_row_path)?;
    let row_path = path_from_bytes(row_path)?;
    Ok(verify_page(
        &root,
        row as usize,
        page_index as usize,
        cells_per_page as usize,
        &cells,
        &in_row_path,
        &row_path,
    ))
}
