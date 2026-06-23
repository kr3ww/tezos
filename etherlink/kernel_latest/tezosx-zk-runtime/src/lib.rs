// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! The TezosX **zk runtime** — a stateless bundle of zero-knowledge / hashing
//! primitives reachable through the cross-runtime gateway.
//!
//! It exports three application-agnostic functions, each an HTTP endpoint a
//! Michelson contract (e.g. TzEL) reaches via the enshrined gateway
//! (`%call` for the async path, or a synchronous `VIEW` for inline results):
//!
//! | Endpoint | Function | Status |
//! |----------|----------|--------|
//! | `/verify_snark` | verify a gnark Groth16 BN254 proof (commitment-aware) | active |
//! | `/verify_stark` | verify a raw stwo Circle-STARK proof | exposed, dormant (needs DAL) |
//! | `/blake2s`      | personalized BLAKE2S-256 of `data` | active |
//!
//! All endpoints are **pure** (no storage / journal / alias state) and
//! side-effect free, so they are safe on the read-only `VIEW` path. The
//! application semantics (public-input assembly, OutHash binding, replay
//! protection, tree bookkeeping) live in the calling Michelson contract — this
//! runtime only offers the primitives.
//!
//! ## Wire formats (all length fields u32 big-endian)
//!
//! `POST/GET http://zk/verify_snark`:
//! ```text
//!   vk_len   : u32 ‖ vk      : [vk_len]       gnark VerifyingKey.WriteRawTo
//!   proof_len: u32 ‖ proof   : [proof_len]    gnark Proof.WriteRawTo
//!   n_publics: u32 ‖ ( scalar_len: u32 ‖ scalar: [scalar_len] ) * n_publics
//! ```
//! → `200` body `0x01` iff valid; `400` (reverting the caller) otherwise.
//!
//! `POST/GET http://zk/blake2s`:
//! ```text
//!   perso_len: u32 ‖ perso: [perso_len]   (0..=8 bytes; 0 = standard BLAKE2S)
//!   data     : [rest of body]
//! ```
//! → `200` body = 32-byte digest.
//!
//! `POST/GET http://zk/verify_stark`: currently `501` — the primitive is
//! exposed but the stwo verifier is not yet vendored, and a raw STARK proof
//! (multi-MB) exceeds the inbox cap, so it cannot be exercised until DAL
//! transport exists.

pub mod accumulator;
pub mod groth16_bn254;
pub mod merkle;
pub mod poseidon2_bn254;

use http::StatusCode;
use tezos_smart_rollup_host::storage::StorageV1;
use tezosx_interfaces::{
    AliasInfo, CrossRuntimeContext, Registry, RuntimeInterface, TezosXRuntimeError,
    X_TEZOS_GAS_CONSUMED, X_TEZOS_SENDER,
};
use tezosx_journal::TezosXJournal;

/// The URL host that routes a gateway request to this runtime.
pub const ZK_RUNTIME_HOST: &str = "zk";

pub const VERIFY_SNARK_PATH: &str = "/verify_snark";
pub const VERIFY_STARK_PATH: &str = "/verify_stark";
pub const BLAKE2S_PATH: &str = "/blake2s";
pub const POSEIDON2_BN254_PATH: &str = "/poseidon2_bn254";
/// A' accumulator: append leaves (state-mutating) / query a historical root.
pub const TREE_APPEND_PATH: &str = "/tree_append";
pub const TREE_KNOWN_ROOT_PATH: &str = "/tree_known_root";

/// BLAKE2S personalization is at most 8 bytes (BLAKE2 spec).
pub const BLAKE2S_PERSONAL_MAX: usize = 8;

/// Placeholder gas (Tezos milligas) for one Groth16 BN254 verification.
/// A real wrap verify is ~2 ms; protocol pricing TBD.
pub const VERIFY_SNARK_MILLIGAS: u64 = 2_000_000;
/// Placeholder gas for one personalized BLAKE2S-256.
pub const BLAKE2S_MILLIGAS: u64 = 50_000;
pub const POSEIDON2_BN254_MILLIGAS: u64 = 100_000;
/// Placeholder gas for an A' append (≈ DEPTH·n_leaves hashes + storage).
pub const TREE_APPEND_MILLIGAS: u64 = 500_000;
/// Placeholder gas for an A' known-root query.
pub const TREE_KNOWN_ROOT_MILLIGAS: u64 = 50_000;

/// Stateless zero-knowledge / hashing runtime.
#[derive(Default, Clone, Copy)]
pub struct ZkRuntime;

impl ZkRuntime {
    pub fn new() -> Self {
        Self
    }
}

// ── request body framing ────────────────────────────────────────────────

/// A minimal big-endian length-prefix reader over the request body.
struct BodyCursor<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> BodyCursor<'a> {
    fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }

    fn take(&mut self, n: usize) -> Result<&'a [u8], TezosXRuntimeError> {
        let end = self
            .pos
            .checked_add(n)
            .filter(|&e| e <= self.buf.len())
            .ok_or_else(|| {
                TezosXRuntimeError::BadRequest(format!(
                    "truncated body: need {n} bytes at offset {}, have {}",
                    self.pos,
                    self.buf.len().saturating_sub(self.pos)
                ))
            })?;
        let s = &self.buf[self.pos..end];
        self.pos = end;
        Ok(s)
    }

    fn take_u32(&mut self) -> Result<usize, TezosXRuntimeError> {
        let b = self.take(4)?;
        Ok(u32::from_be_bytes([b[0], b[1], b[2], b[3]]) as usize)
    }

    /// `len: u32 ‖ bytes: [len]`.
    fn take_lp(&mut self) -> Result<&'a [u8], TezosXRuntimeError> {
        let n = self.take_u32()?;
        self.take(n)
    }

    fn rest(&self) -> &'a [u8] {
        &self.buf[self.pos..]
    }

    fn is_empty(&self) -> bool {
        self.pos == self.buf.len()
    }
}

// ── endpoint handlers (each returns the 200 body on success) ─────────────

/// `verify_snark`: `Ok(vec![1])` iff the proof verifies.
fn handle_verify_snark(body: &[u8]) -> Result<Vec<u8>, TezosXRuntimeError> {
    let mut cur = BodyCursor::new(body);
    let vk = cur.take_lp()?;
    let proof = cur.take_lp()?;
    let n = cur.take_u32()?;
    let mut scalars = Vec::with_capacity(n);
    for _ in 0..n {
        scalars.push(cur.take_lp()?);
    }
    if !cur.is_empty() {
        return Err(TezosXRuntimeError::BadRequest(
            "trailing bytes after verify_snark request".into(),
        ));
    }
    groth16_bn254::verify_snark(vk, proof, &scalars)
        .map(|()| vec![1u8])
        .map_err(|e| {
            // A rejected proof is surfaced as 400 so the calling cross-runtime
            // operation reverts — the security property a shielded pool needs.
            TezosXRuntimeError::BadRequest(format!("groth16 verification failed: {e}"))
        })
}

/// `blake2s`: `perso_len:u32 ‖ perso ‖ data` → 32-byte personalized digest.
fn handle_blake2s(body: &[u8]) -> Result<Vec<u8>, TezosXRuntimeError> {
    let mut cur = BodyCursor::new(body);
    let perso = cur.take_lp()?;
    if perso.len() > BLAKE2S_PERSONAL_MAX {
        return Err(TezosXRuntimeError::BadRequest(format!(
            "blake2s personalization is at most {BLAKE2S_PERSONAL_MAX} bytes, got {}",
            perso.len()
        )));
    }
    let data = cur.rest();
    let mut params = blake2s_simd::Params::new();
    params.hash_length(32);
    if !perso.is_empty() {
        // `personal` zero-pads to 8 bytes; empty == standard BLAKE2S-256.
        params.personal(perso);
    }
    Ok(params.hash(data).as_bytes().to_vec())
}

/// `poseidon2_bn254` (item-D OutHash binding): `root(32) ‖ lane(u32 BE)*n`
/// → the 8 M31 lanes of `out_hash = POSEIDON2_BN254(root ‖ output_values)`,
/// emitted as `lane(u32 BE)*8` (32 bytes). The Michelson contract calls this
/// to recompute the item-D OutHash for the proof↔op binding (the chip's
/// `outputHash` gadget mirror).
fn handle_poseidon2_bn254(body: &[u8]) -> Result<Vec<u8>, TezosXRuntimeError> {
    if body.len() < 32 || (body.len() - 32) % 4 != 0 {
        return Err(TezosXRuntimeError::BadRequest(format!(
            "poseidon2_bn254 body must be root(32) ‖ lane(u32)*n, got {} bytes",
            body.len()
        )));
    }
    let mut root = [0u8; 32];
    root.copy_from_slice(&body[..32]);
    let lanes: Vec<u32> = body[32..]
        .chunks_exact(4)
        .map(|c| u32::from_be_bytes([c[0], c[1], c[2], c[3]]))
        .collect();
    let out = crate::poseidon2_bn254::out_hash_poseidon2(&root, &lanes);
    let mut resp = Vec::with_capacity(32);
    for lane in out {
        resp.extend_from_slice(&lane.to_be_bytes());
    }
    Ok(resp)
}

/// The owning contract, from the gateway-injected `X-Tezos-Sender` header.
fn caller_bytes(request: &http::Request<Vec<u8>>) -> Result<Vec<u8>, TezosXRuntimeError> {
    request
        .headers()
        .get(X_TEZOS_SENDER)
        .map(|v| v.as_bytes().to_vec())
        .ok_or_else(|| TezosXRuntimeError::BadRequest("missing X-Tezos-Sender".into()))
}

/// `tree_append` (A'): `tag(lp) ‖ n:u32 ‖ leaf(32)*n` → `root(32) ‖ count(u64 BE)`.
fn handle_tree_append<H: StorageV1>(
    host: &mut H,
    request: &http::Request<Vec<u8>>,
) -> Result<Vec<u8>, TezosXRuntimeError> {
    let caller = caller_bytes(request)?;
    let mut cur = BodyCursor::new(request.body());
    let tag = cur.take_lp()?.to_vec();
    let n = cur.take_u32()?;
    let mut leaves = Vec::with_capacity(n);
    for _ in 0..n {
        let mut leaf = [0u8; 32];
        leaf.copy_from_slice(cur.take(32)?);
        leaves.push(leaf);
    }
    if !cur.is_empty() {
        return Err(TezosXRuntimeError::BadRequest(
            "trailing bytes after tree_append".into(),
        ));
    }
    let (root, count) = accumulator::append(host, &caller, &tag, &leaves)?;
    let mut out = Vec::with_capacity(40);
    out.extend_from_slice(&root);
    out.extend_from_slice(&count.to_be_bytes());
    Ok(out)
}

/// `tree_known_root` (A'): `tag(lp) ‖ root(32)` → `0x01` if known else `0x00`.
fn handle_tree_known_root<H: StorageV1>(
    host: &mut H,
    request: &http::Request<Vec<u8>>,
) -> Result<Vec<u8>, TezosXRuntimeError> {
    let caller = caller_bytes(request)?;
    let mut cur = BodyCursor::new(request.body());
    let tag = cur.take_lp()?.to_vec();
    let mut root = [0u8; 32];
    root.copy_from_slice(cur.take(32)?);
    if !cur.is_empty() {
        return Err(TezosXRuntimeError::BadRequest(
            "trailing bytes after tree_known_root".into(),
        ));
    }
    let known = accumulator::is_known_root(host, &caller, &tag, &root)?;
    Ok(vec![u8::from(known)])
}

/// Dispatch a request to its endpoint, producing the full HTTP response.
fn handle(request: &http::Request<Vec<u8>>) -> http::Response<Vec<u8>> {
    match request.uri().path() {
        VERIFY_SNARK_PATH => {
            build_response(handle_verify_snark(request.body()), VERIFY_SNARK_MILLIGAS)
        }
        BLAKE2S_PATH => build_response(handle_blake2s(request.body()), BLAKE2S_MILLIGAS),
        POSEIDON2_BN254_PATH => build_response(
            handle_poseidon2_bn254(request.body()),
            POSEIDON2_BN254_MILLIGAS,
        ),
        VERIFY_STARK_PATH => {
            // Exposed but dormant: the stwo verifier is not vendored yet, and a
            // raw STARK proof exceeds the inbox cap (needs DAL transport).
            http::Response::builder()
                .status(StatusCode::NOT_IMPLEMENTED)
                .header(X_TEZOS_GAS_CONSUMED, "0")
                .body(
                    b"verify_stark: primitive exposed but dormant (stwo verifier \
                      not vendored; raw STARK proofs require DAL transport)"
                        .to_vec(),
                )
                .unwrap()
        }
        other => http::Response::builder()
            .status(StatusCode::NOT_FOUND)
            .header(X_TEZOS_GAS_CONSUMED, "0")
            .body(format!("unknown zk runtime endpoint: {other}").into_bytes())
            .unwrap(),
    }
}

/// Wrap a handler result into an HTTP response, stamping `X-Tezos-Gas-Consumed`.
fn build_response(
    result: Result<Vec<u8>, TezosXRuntimeError>,
    consumed_milligas: u64,
) -> http::Response<Vec<u8>> {
    let gas_header = consumed_milligas.to_string();
    let mut builder = http::Response::builder().header(X_TEZOS_GAS_CONSUMED, &gas_header);
    let (status, body): (StatusCode, Vec<u8>) = match result {
        Ok(body) => {
            builder =
                builder.header(http::header::CONTENT_TYPE, "application/octet-stream");
            (StatusCode::OK, body)
        }
        Err(TezosXRuntimeError::BadRequest(msg)) => (StatusCode::BAD_REQUEST, msg.into_bytes()),
        Err(TezosXRuntimeError::NotFound(msg)) => (StatusCode::NOT_FOUND, msg.into_bytes()),
        Err(TezosXRuntimeError::MethodNotAllowed(msg)) => {
            (StatusCode::METHOD_NOT_ALLOWED, msg.into_bytes())
        }
        Err(e) => (
            StatusCode::INTERNAL_SERVER_ERROR,
            format!("{e:?}").into_bytes(),
        ),
    };
    // Safe to unwrap: status is a constant, header names/values are ASCII.
    builder.status(status).body(body).unwrap()
}

impl RuntimeInterface for ZkRuntime {
    fn serve<Host>(
        &self,
        _registry: &impl Registry,
        host: &mut Host,
        _journal: &mut TezosXJournal,
        request: http::Request<Vec<u8>>,
    ) -> http::Response<Vec<u8>>
    where
        Host: StorageV1,
    {
        // The A' accumulator endpoints need durable storage; the rest are pure.
        match request.uri().path() {
            TREE_APPEND_PATH => {
                build_response(handle_tree_append(host, &request), TREE_APPEND_MILLIGAS)
            }
            TREE_KNOWN_ROOT_PATH => {
                build_response(handle_tree_known_root(host, &request), TREE_KNOWN_ROOT_MILLIGAS)
            }
            _ => handle(&request),
        }
    }

    fn host(&self) -> &'static str {
        ZK_RUNTIME_HOST
    }

    // ── Stateless / aliasless: the remaining trait surface is N/A ──────────

    fn ensure_alias<Host>(
        &self,
        _registry: &impl Registry,
        _host: &mut Host,
        _journal: &mut TezosXJournal,
        _alias_info: AliasInfo,
        _native_public_key: Option<&[u8]>,
        _context: CrossRuntimeContext,
        _gas_remaining: u64,
    ) -> Result<(String, u64), TezosXRuntimeError>
    where
        Host: StorageV1,
    {
        Err(TezosXRuntimeError::Custom(
            "zk runtime is stateless and has no aliases".into(),
        ))
    }

    fn compute_alias(&self, _native_address: &[u8]) -> Result<String, TezosXRuntimeError> {
        Err(TezosXRuntimeError::Custom(
            "zk runtime is stateless and has no aliases".into(),
        ))
    }

    fn address_from_string(
        &self,
        _address_str: &str,
    ) -> Result<Vec<u8>, TezosXRuntimeError> {
        Err(TezosXRuntimeError::Custom(
            "zk runtime has no addresses".into(),
        ))
    }

    #[cfg(feature = "testing")]
    fn string_from_address(&self, _address: &[u8]) -> Result<String, TezosXRuntimeError> {
        Err(TezosXRuntimeError::Custom(
            "zk runtime has no addresses".into(),
        ))
    }

    #[cfg(feature = "testing")]
    fn get_balance(
        &self,
        _host: &mut impl StorageV1,
        _address: &[u8],
    ) -> Result<primitive_types::U256, TezosXRuntimeError> {
        Err(TezosXRuntimeError::Custom(
            "zk runtime holds no balances".into(),
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PROOF_BIN: &[u8] = include_bytes!("../testdata/proof.bin");
    const VK_BIN: &[u8] = include_bytes!("../testdata/vk.bin");
    const PUBLIC_WITNESS_TXT: &str = include_str!("../testdata/wrap_public_witness.txt");

    fn fixture_public_scalars() -> Vec<Vec<u8>> {
        use ark_bn254::Fr;
        use ark_ff::{BigInteger, PrimeField};
        use core::str::FromStr;
        PUBLIC_WITNESS_TXT
            .lines()
            .filter(|l| !l.trim().is_empty())
            .map(|line| {
                // item-D: TreeRoots are full 254-bit BN254 Fr scalars (not
                // per-byte u64s); parse the decimal as Fr, emit 32-byte BE.
                let dec = line.split_whitespace().nth(1).unwrap();
                Fr::from_str(dec)
                    .expect("decimal Fr scalar")
                    .into_bigint()
                    .to_bytes_be()
            })
            .collect()
    }

    fn lp(b: &mut Vec<u8>, s: &[u8]) {
        b.extend_from_slice(&(s.len() as u32).to_be_bytes());
        b.extend_from_slice(s);
    }

    fn encode_verify_snark(vk: &[u8], proof: &[u8], scalars: &[Vec<u8>]) -> Vec<u8> {
        let mut b = Vec::new();
        lp(&mut b, vk);
        lp(&mut b, proof);
        b.extend_from_slice(&(scalars.len() as u32).to_be_bytes());
        for s in scalars {
            lp(&mut b, s);
        }
        b
    }

    fn encode_blake2s(perso: &[u8], data: &[u8]) -> Vec<u8> {
        let mut b = Vec::new();
        lp(&mut b, perso);
        b.extend_from_slice(data);
        b
    }

    fn request(path: &str, body: Vec<u8>) -> http::Request<Vec<u8>> {
        http::Request::builder()
            .method(http::Method::POST)
            .uri(format!("http://zk{path}"))
            .body(body)
            .unwrap()
    }

    #[test]
    fn host_is_zk() {
        assert_eq!(ZkRuntime::new().host(), "zk");
    }

    #[test]
    fn verify_snark_accepts_real_proof() {
        let body = encode_verify_snark(VK_BIN, PROOF_BIN, &fixture_public_scalars());
        let resp = handle(&request(VERIFY_SNARK_PATH, body));
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(resp.body(), &vec![1u8]);
        assert_eq!(
            resp.headers().get(X_TEZOS_GAS_CONSUMED).unwrap(),
            &VERIFY_SNARK_MILLIGAS.to_string()
        );
    }

    #[test]
    fn verify_snark_rejects_tampered_proof_with_400() {
        let mut proof = PROOF_BIN.to_vec();
        proof[130] ^= 0x01;
        let body = encode_verify_snark(VK_BIN, &proof, &fixture_public_scalars());
        let resp = handle(&request(VERIFY_SNARK_PATH, body));
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
    }

    #[test]
    fn verify_snark_rejects_truncated_body_with_400() {
        let mut body = encode_verify_snark(VK_BIN, PROOF_BIN, &fixture_public_scalars());
        body.truncate(body.len() - 10);
        let resp = handle(&request(VERIFY_SNARK_PATH, body));
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
    }

    /// Standard BLAKE2S-256 (empty personalization), RFC 7693 vector for "abc".
    #[test]
    fn blake2s_standard_vector() {
        let resp = handle(&request(BLAKE2S_PATH, encode_blake2s(&[], b"abc")));
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(
            hex::encode(resp.body()),
            "508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982"
        );
    }

    /// Empty personalization must equal standard BLAKE2S.
    #[test]
    fn blake2s_empty_perso_is_standard() {
        let a = handle(&request(BLAKE2S_PATH, encode_blake2s(&[], b"hello")));
        let expected = blake2s_simd::Params::new()
            .hash_length(32)
            .hash(b"hello")
            .as_bytes()
            .to_vec();
        assert_eq!(a.body(), &expected);
    }

    #[test]
    fn blake2s_personalized_differs() {
        let plain = handle(&request(BLAKE2S_PATH, encode_blake2s(&[], b"x")));
        let perso = handle(&request(BLAKE2S_PATH, encode_blake2s(b"mrklSP__", b"x")));
        assert_eq!(plain.status(), StatusCode::OK);
        assert_eq!(perso.status(), StatusCode::OK);
        assert_ne!(plain.body(), perso.body());
        let expected = blake2s_simd::Params::new()
            .hash_length(32)
            .personal(b"mrklSP__")
            .hash(b"x")
            .as_bytes()
            .to_vec();
        assert_eq!(perso.body(), &expected);
    }

    #[test]
    fn blake2s_rejects_overlong_perso() {
        let resp = handle(&request(BLAKE2S_PATH, encode_blake2s(b"123456789", b"x")));
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
    }

    #[test]
    fn verify_stark_is_dormant_501() {
        let resp = handle(&request(VERIFY_STARK_PATH, Vec::new()));
        assert_eq!(resp.status(), StatusCode::NOT_IMPLEMENTED);
    }

    #[test]
    fn unknown_endpoint_is_404() {
        let resp = handle(&request("/bogus", Vec::new()));
        assert_eq!(resp.status(), StatusCode::NOT_FOUND);
    }
}
