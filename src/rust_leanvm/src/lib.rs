//
// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//

//! OCaml bindings to the leanVM library: XMSS hash-based signatures plus
//! recursive aggregation.
//!
//! All entry points are namespaced `octez_leanvm_*` to avoid C-symbol
//! collisions when this archive is statically linked alongside other Octez
//! Rust archives. Errors are surfaced as `(t, string) result` rather than
//! exceptions so the OCaml side can pattern-match without try-with; the
//! only exception is a leanVM panic in an entry point with no failure case,
//! which raises `Failure` (see "Panics" below).
//!
//! Messages cross the FFI as 32 raw bytes, which is what the scheme signs;
//! public keys and signatures cross as their SSZ encodings.

mod allocator;

use std::sync::Mutex;

use leanvm::xmss::{Decode, Encode, XmssPublicKey, XmssSecretKey, XmssSignature};
use leanvm::{EthereumProof, xmss};
use ocaml::{Pointer, Value};

/// Seed of an XMSS key: the key's entire secret material.
const SEED_LEN: usize = 32;
const MESSAGE_BYTES_LEN: usize = xmss::MESSAGE_LEN;
const PUBLIC_KEY_BYTES_LEN: usize = xmss::PUB_KEY_SSZ_LEN;
const SIGNATURE_BYTES_LEN: usize = xmss::SIGNATURE_SSZ_LEN;
/// Length of the compact secret-key transport form: the seed plus
/// `slot_start` and `slot_end` as little-endian u32s.
const SECRET_KEY_BYTES_LEN: usize = SEED_LEN + 4 + 4;

/// Serializes proving. A proof's buffers peak at several GiB, so one
/// aggregation at a time bounds the process's memory to one proof's peak, and
/// the worker pool runs one dispatch at a time anyway.
static PROVING: Mutex<()> = Mutex::new(());

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Try to convert a byte slice to a fixed-size array, formatting a precise
/// error message that names the field and reports the actual length.
fn array_from_slice<const SIZE: usize>(bytes: &[u8], name: &str) -> Result<[u8; SIZE], String> {
    bytes
        .try_into()
        .map_err(|_| format!("Invalid {name} size: expected {SIZE}, got {}", bytes.len()))
}

/// Try to convert a byte slice to a fixed-size array.
///
/// Returns [`None`] if the slice length does not match the expected size.
/// Used by the `_opt` FFI entry points to skip error-string formatting.
fn array_from_slice_opt<const SIZE: usize>(bytes: &[u8]) -> Option<[u8; SIZE]> {
    bytes.try_into().ok()
}

/// A message as the scheme takes it: 32 raw bytes, no re-encoding.
fn decode_message(bytes: &[u8]) -> Result<xmss::Message, String> {
    array_from_slice::<MESSAGE_BYTES_LEN>(bytes, "message")
}

fn decode_message_opt(bytes: &[u8]) -> Option<xmss::Message> {
    array_from_slice_opt::<MESSAGE_BYTES_LEN>(bytes)
}

/// A slot as a leaf index, rejecting the negative half of OCaml's `int32`.
fn decode_slot(slot: i32, name: &str) -> Result<xmss::LeafIndex, String> {
    u32::try_from(slot).map_err(|_| format!("Invalid {name}: {slot} must be non-negative"))
}

/// Rebuild a secret key from the compact form's fields.
fn rebuild_secret_key(
    seed: [u8; SEED_LEN],
    slot_start: xmss::LeafIndex,
    slot_end: xmss::LeafIndex,
) -> Result<SecretKey, xmss::XmssKeyGenError> {
    let (inner, _) = xmss::key_gen_from_seed(seed, slot_start, slot_end)?;
    Ok(SecretKey {
        inner,
        seed,
        slot_start,
        slot_end,
    })
}

// ---------------------------------------------------------------------------
// Panics.
//
// A panic must never leave an entry point: `#[ocaml::func]` functions are
// `extern "C"`, so unwinding out of one aborts the process. Upstream reports
// bad inputs as errors, an invalid raw signature to `aggregate` included, but
// it still asserts and `expect`s internally, and a worker-pool panic is
// re-raised on the calling thread, so every entry point
// runs its body under [`catch_panic`] and reports a panic the way it reports
// any other failure: `Error _`, `None`, `false`, or, for the entry points with
// no failure case, an OCaml `Failure`.
//
// Catching is sound here: the pool is left usable after a panic (see
// `vendors/leanVM/crates/parallel`), and `PROVING` ignores poisoning.
//
// Reporting a panic in verification as "invalid" must be deterministic: every
// node has to reach the same verdict on the same bytes. Only the input may
// decide it, never the machine. The library had one panic that depends on the
// machine, failing to spawn a pool worker, and it is patched out
// (`vendors/leanVM/VENDOR`, patch 7): the pool runs with fewer workers.
// A resource failure that is not a panic (allocation failure, stack overflow)
// still aborts the process.
// ---------------------------------------------------------------------------

/// Run `f`, turning a panic into `Err` with the panic's message.
fn catch_panic<R>(f: impl FnOnce() -> R) -> Result<R, String> {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)).map_err(|payload| {
        let msg = if let Some(s) = payload.downcast_ref::<&str>() {
            s
        } else if let Some(s) = payload.downcast_ref::<String>() {
            s.as_str()
        } else {
            "non-string payload"
        };
        format!("leanVM panicked: {msg}")
    })
}

/// [`catch_panic`] for an entry point that already returns a `Result`.
fn catch_panic_result<T>(f: impl FnOnce() -> Result<T, String>) -> Result<T, String> {
    catch_panic(f).and_then(|r| r)
}

/// [`catch_panic`] for an entry point that returns an `Option`.
fn catch_panic_opt<T>(f: impl FnOnce() -> Option<T>) -> Option<T> {
    catch_panic(f).ok().flatten()
}

/// [`catch_panic`] for an entry point with no failure case: a panic is raised
/// as an OCaml `Failure` by the `#[ocaml::func]` epilogue, with the runtime
/// lock held.
fn catch_panic_raise<T>(f: impl FnOnce() -> T) -> Result<T, ocaml::Error> {
    catch_panic(f).map_err(|msg| ocaml::Error::Error(msg.into()))
}

// ---------------------------------------------------------------------------
// Parallelism and fork safety.
//
// Upstream owns one process-wide worker pool (the `parallel` crate); it does
// not use rayon, and no pool is built or torn down per call. A child of
// `fork(2)` inherits that pool without its workers, which used to hang the
// child forever in its first dispatch, including a child that only verifies.
// The vendored library carries the fix: a `pthread_atfork` child handler flags
// the inherited pool and the next dispatch rebuilds it, so an embedder may
// fork after proving. See `vendors/leanVM/crates/parallel/tests/fork.rs`, and
// `forking_after_use_is_safe` below for the same property from here.
//
// `LEANVM_NUM_THREADS` sets the performance-worker count (efficiency cores are
// added on top); `1` makes it strictly sequential and spawns no workers at all.
// ---------------------------------------------------------------------------

/// Run `op` with the OCaml runtime lock released, then reacquire it before
/// returning.
///
/// XMSS reconstruction, key generation and aggregation are long, CPU-bound
/// computations. Because `#[ocaml::func]` does not release the runtime lock,
/// running them inline freezes every other OCaml thread, in particular a
/// baker's Lwt event loop, for the whole call, which shows up as
/// signature/RPC calls stalling for seconds. Releasing the lock lets those
/// threads make progress; callers that additionally want the *calling* thread
/// to yield should invoke this via `Lwt_preemptive.detach` on the OCaml side.
///
/// SAFETY: `op` MUST NOT touch any OCaml value. While the lock is released the
/// GC may run on another thread, and both a minor collection (which promotes
/// young blocks, including small custom blocks and short `bytes`) and
/// compaction move blocks, so any `Pointer<_>` or borrowed OCaml memory
/// dereferenced inside `op` could dangle. Every call site below passes a
/// closure over owned Rust data only (seeds and slots are `Copy`; aggregation
/// clones its keys, signatures and child proofs, verification clones the
/// proof, and loading an expanded key copies its bytes, into owned Rust values
/// first).
///
/// The lock is reacquired on the panic path as well: the `Reacquire` guard
/// runs while the panic unwinds, so by the time [`catch_panic`] in the
/// enclosing entry point stops it, the lock is held again. This relies on the
/// `no-panic-hook` feature of ocaml-rs, whose default hook raises an OCaml
/// exception before unwinding and so never runs the guard.
fn run_unlocked<OP, R>(gc: &ocaml::Runtime, op: OP) -> R
where
    OP: FnOnce() -> R,
{
    struct Reacquire<'a>(&'a ocaml::Runtime);
    impl Drop for Reacquire<'_> {
        fn drop(&mut self) {
            self.0.leave_blocking_section();
        }
    }
    gc.enter_blocking_section();
    let _guard = Reacquire(gc);
    op()
}

// ---------------------------------------------------------------------------
// Opaque types exposed to OCaml as custom blocks.
// ---------------------------------------------------------------------------

/// XMSS secret key (Merkle tree + seed).
///
/// The seed and slot range are kept alongside the upstream key so the secret
/// key can be (de)serialised into the compact transport form: the tree itself
/// is not serialised, it is recomputed by `key_gen_from_seed` on the
/// deserialisation path (cost proportional to the slot range).
#[ocaml::sig]
pub struct SecretKey {
    inner: XmssSecretKey,
    seed: [u8; SEED_LEN],
    slot_start: xmss::LeafIndex,
    slot_end: xmss::LeafIndex,
}

#[ocaml::sig]
pub struct PublicKey(XmssPublicKey);

#[ocaml::sig]
pub struct Signature(XmssSignature);

/// Aggregated proof: a recursive zkVM proof that every `(pubkey, message)`
/// claim it carries produced a valid XMSS signature. The slot a signature was
/// made at rides the signature and is no part of the claim, so one aggregate
/// may hold signers at different slots signing different messages.
#[ocaml::sig]
pub struct AggregatedProof(EthereumProof);

ocaml::custom!(SecretKey);
ocaml::custom!(PublicKey);
ocaml::custom!(Signature);
ocaml::custom!(AggregatedProof);

// ===========================================================================
// XMSS Signature Scheme
// ===========================================================================

/// Generate an XMSS key pair valid for slots in `[slot_start, slot_end]`
/// (inclusive).
///
/// # Security
///
/// `seed` must be cryptographically secure random bytes. It is the key's
/// entire secret material.
#[ocaml::func]
#[ocaml::sig("bytes -> int32 -> int32 -> (secret_key * public_key, string) result")]
pub fn octez_leanvm_key_gen(
    seed: &[u8],
    slot_start: i32,
    slot_end: i32,
) -> Result<(Pointer<SecretKey>, Pointer<PublicKey>), String> {
    catch_panic_result(|| {
        let seed = array_from_slice::<SEED_LEN>(seed, "seed")?;
        let slot_start = decode_slot(slot_start, "slot_start")?;
        let slot_end = decode_slot(slot_end, "slot_end")?;
        let sk = run_unlocked(gc, || rebuild_secret_key(seed, slot_start, slot_end))
            .map_err(|e| format!("Key generation failed: {e}"))?;
        let pk = sk.inner.public_key();
        Ok((sk.into(), PublicKey(pk).into()))
    })
}

/// Same as [`octez_leanvm_key_gen`] but collapses every failure into
/// [`None`], skipping the error-string allocation when the caller does not
/// need it.
#[ocaml::func]
#[ocaml::sig("bytes -> int32 -> int32 -> (secret_key * public_key) option")]
pub fn octez_leanvm_key_gen_opt(
    seed: &[u8],
    slot_start: i32,
    slot_end: i32,
) -> Option<(Pointer<SecretKey>, Pointer<PublicKey>)> {
    catch_panic_opt(|| {
        let seed = array_from_slice_opt::<SEED_LEN>(seed)?;
        let slot_start = u32::try_from(slot_start).ok()?;
        let slot_end = u32::try_from(slot_end).ok()?;
        let sk = run_unlocked(gc, || rebuild_secret_key(seed, slot_start, slot_end)).ok()?;
        let pk = sk.inner.public_key();
        Some((sk.into(), PublicKey(pk).into()))
    })
}

/// Sign `message` at `slot`. The slot must lie in the key's range, and each
/// slot may sign only one message: signing twice at one slot breaks the
/// one-time signature underneath.
#[ocaml::func]
#[ocaml::sig("secret_key -> bytes -> int32 -> (signature, string) result")]
pub fn octez_leanvm_sign(
    sk: Pointer<SecretKey>,
    message: &[u8],
    slot: i32,
) -> Result<Pointer<Signature>, String> {
    catch_panic_result(|| {
        let message = decode_message(message)?;
        let slot = decode_slot(slot, "slot")?;
        let sig = xmss::sign(&sk.as_ref().inner, &message, slot)
            .map_err(|e| format!("Signing failed: {e}"))?;
        Ok(Signature(sig).into())
    })
}

/// Same as [`octez_leanvm_sign`] but collapses every failure into
/// [`None`].
#[ocaml::func]
#[ocaml::sig("secret_key -> bytes -> int32 -> signature option")]
pub fn octez_leanvm_sign_opt(
    sk: Pointer<SecretKey>,
    message: &[u8],
    slot: i32,
) -> Option<Pointer<Signature>> {
    catch_panic_opt(|| {
        let message = decode_message_opt(message)?;
        let slot = u32::try_from(slot).ok()?;
        xmss::sign(&sk.as_ref().inner, &message, slot)
            .ok()
            .map(|sig| Signature(sig).into())
    })
}

/// Verify an XMSS signature against `pk` and `message`. The slot the signer
/// used is carried by the signature itself. Returns `Ok ()` on a valid
/// signature; `Err _` on a bad input or an invalid signature.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes -> signature -> (unit, string) result")]
pub fn octez_leanvm_verify(
    pk: Pointer<PublicKey>,
    message: &[u8],
    sig: Pointer<Signature>,
) -> Result<(), String> {
    catch_panic_result(|| {
        let message = decode_message(message)?;
        xmss::verify(&pk.as_ref().0, &message, &sig.as_ref().0)
            .map_err(|e| format!("Verification failed: {e}"))
    })
}

/// Same as [`octez_leanvm_verify`] but collapses every failure (bad
/// inputs and invalid signatures alike) into `false`.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes -> signature -> bool")]
pub fn octez_leanvm_verify_b(
    pk: Pointer<PublicKey>,
    message: &[u8],
    sig: Pointer<Signature>,
) -> bool {
    catch_panic(|| match decode_message(message) {
        Err(_) => false,
        Ok(message) => xmss::verify(&pk.as_ref().0, &message, &sig.as_ref().0).is_ok(),
    })
    .unwrap_or(false)
}

// ---------------------------------------------------------------------------
// Byte (de)serialization for the XMSS transportable types.
//
// Secret keys cross as the compact `(seed, slot_start, slot_end)` triple; the
// Merkle tree is rebuilt on the deserialise path. Public keys and signatures
// cross as their SSZ encodings, which are the consensus-layer forms.
// ---------------------------------------------------------------------------

/// Serialise an XMSS secret key to its compact representation: the seed
/// followed by `slot_start` and `slot_end` as little-endian u32s. The Merkle
/// tree is not written; deserialising reruns key generation.
#[ocaml::func]
#[ocaml::sig("secret_key -> bytes")]
pub fn octez_leanvm_secret_key_to_bytes(
    sk: Pointer<SecretKey>,
) -> Result<[u8; SECRET_KEY_BYTES_LEN], ocaml::Error> {
    catch_panic_raise(|| {
        let sk = sk.as_ref();
        let mut out = [0u8; SECRET_KEY_BYTES_LEN];
        out[..SEED_LEN].copy_from_slice(&sk.seed);
        out[SEED_LEN..SEED_LEN + 4].copy_from_slice(&sk.slot_start.to_le_bytes());
        out[SEED_LEN + 4..].copy_from_slice(&sk.slot_end.to_le_bytes());
        out
    })
}

/// Deserialise an XMSS secret key from its compact form by rerunning key
/// generation on the embedded seed and slot range. Reconstruction dominates
/// the cost on this path; expect work proportional to the slot range.
#[ocaml::func]
#[ocaml::sig("bytes -> (secret_key, string) result")]
pub fn octez_leanvm_secret_key_of_bytes(bytes: &[u8]) -> Result<Pointer<SecretKey>, String> {
    catch_panic_result(|| {
        let bytes = array_from_slice::<SECRET_KEY_BYTES_LEN>(bytes, "secret key")?;
        let seed: [u8; SEED_LEN] = bytes[..SEED_LEN].try_into().expect("checked length");
        let slot_start = u32::from_le_bytes(
            bytes[SEED_LEN..SEED_LEN + 4]
                .try_into()
                .expect("checked length"),
        );
        let slot_end =
            u32::from_le_bytes(bytes[SEED_LEN + 4..].try_into().expect("checked length"));
        let sk = run_unlocked(gc, || rebuild_secret_key(seed, slot_start, slot_end))
            .map_err(|e| format!("Secret key reconstruction failed: {e}"))?;
        Ok(sk.into())
    })
}

/// Same as [`octez_leanvm_secret_key_of_bytes`] but collapses failure
/// into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> secret_key option")]
pub fn octez_leanvm_secret_key_of_bytes_opt(bytes: &[u8]) -> Option<Pointer<SecretKey>> {
    catch_panic_opt(|| {
        let bytes = array_from_slice_opt::<SECRET_KEY_BYTES_LEN>(bytes)?;
        let seed: [u8; SEED_LEN] = bytes[..SEED_LEN].try_into().ok()?;
        let slot_start = u32::from_le_bytes(bytes[SEED_LEN..SEED_LEN + 4].try_into().ok()?);
        let slot_end = u32::from_le_bytes(bytes[SEED_LEN + 4..].try_into().ok()?);
        run_unlocked(gc, || rebuild_secret_key(seed, slot_start, slot_end))
            .ok()
            .map(Into::into)
    })
}

/// Serialise an XMSS secret key in its EXPANDED form: the whole reconstructed
/// key, Merkle tree included, rather than the compact triple.
///
/// This exists so a caller can cache the reconstruction. Rebuilding the tree
/// costs time proportional to the slot range (about 9 s over a million slots),
/// while this blob grows as its square root (about 32 KiB there) and loads back
/// in well under a millisecond. It is NOT a transport format: it is tied to
/// this implementation's layout, so a reader must verify it (see
/// [`octez_leanvm_secret_key_to_public_key`]) and fall back to
/// reconstructing from the compact form if it does not match.
///
/// It carries the seed, so it is secret key material exactly as the compact
/// form is.
#[ocaml::func]
#[ocaml::sig("secret_key -> bytes")]
pub fn octez_leanvm_secret_key_to_expanded_bytes(
    sk: Pointer<SecretKey>,
) -> Result<Value, ocaml::Error> {
    catch_panic_raise(|| {
        let bytes = bincode::serialize(&sk.as_ref().inner).expect("an XMSS secret key serialises");
        unsafe { Value::bytes(&bytes) }
    })
}

/// Load a secret key from its expanded form, alongside the compact form it
/// expands. The compact bytes are what the wallet holds and are authoritative:
/// the seed and slot range come from them, so the expanded blob can only ever
/// supply the tree. A blob for a different key still has to be caught by
/// checking the public key, which the caller does.
#[ocaml::func]
#[ocaml::sig("bytes -> bytes -> (secret_key, string) result")]
pub fn octez_leanvm_secret_key_of_expanded_bytes(
    compact: &[u8],
    expanded: &[u8],
) -> Result<Pointer<SecretKey>, String> {
    catch_panic_result(|| {
        let compact = array_from_slice::<SECRET_KEY_BYTES_LEN>(compact, "secret key")?;
        let seed: [u8; SEED_LEN] = compact[..SEED_LEN].try_into().expect("checked length");
        let slot_start = u32::from_le_bytes(
            compact[SEED_LEN..SEED_LEN + 4]
                .try_into()
                .expect("checked length"),
        );
        let slot_end =
            u32::from_le_bytes(compact[SEED_LEN + 4..].try_into().expect("checked length"));
        // Owned copy: `expanded` borrows OCaml memory, which the GC may move
        // once the lock is released.
        let expanded = expanded.to_vec();
        let inner: XmssSecretKey = run_unlocked(gc, move || bincode::deserialize(&expanded))
            .map_err(|e| format!("Invalid expanded secret key: {e}"))?;
        if inner.leaf_index_range() != (slot_start..=slot_end) {
            return Err("Expanded secret key covers a different slot range".to_string());
        }
        Ok(SecretKey {
            inner,
            seed,
            slot_start,
            slot_end,
        }
        .into())
    })
}

/// The public key of a secret key, read off the top of its Merkle tree rather
/// than recomputed. This is what makes verifying a cached expanded key cheap.
#[ocaml::func]
#[ocaml::sig("secret_key -> public_key")]
pub fn octez_leanvm_secret_key_to_public_key(
    sk: Pointer<SecretKey>,
) -> Result<Pointer<PublicKey>, ocaml::Error> {
    catch_panic_raise(|| PublicKey(sk.as_ref().inner.public_key()).into())
}

/// Serialise an XMSS public key to its SSZ encoding.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes")]
pub fn octez_leanvm_public_key_to_bytes(
    pk: Pointer<PublicKey>,
) -> Result<[u8; PUBLIC_KEY_BYTES_LEN], ocaml::Error> {
    catch_panic_raise(|| pk.as_ref().0.flatten())
}

/// Deserialise an XMSS public key from its SSZ encoding.
#[ocaml::func]
#[ocaml::sig("bytes -> (public_key, string) result")]
pub fn octez_leanvm_public_key_of_bytes(bytes: &[u8]) -> Result<Pointer<PublicKey>, String> {
    catch_panic_result(|| {
        XmssPublicKey::from_ssz_bytes(bytes)
            .map(|pk| PublicKey(pk).into())
            .map_err(|_| {
                format!(
                    "Invalid public key size: expected {PUBLIC_KEY_BYTES_LEN}, got {}",
                    bytes.len()
                )
            })
    })
}

/// Same as [`octez_leanvm_public_key_of_bytes`] but collapses failure
/// into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> public_key option")]
pub fn octez_leanvm_public_key_of_bytes_opt(bytes: &[u8]) -> Option<Pointer<PublicKey>> {
    catch_panic_opt(|| {
        XmssPublicKey::from_ssz_bytes(bytes)
            .ok()
            .map(|pk| PublicKey(pk).into())
    })
}

/// Serialise an XMSS signature to its SSZ encoding.
#[ocaml::func]
#[ocaml::sig("signature -> bytes")]
pub fn octez_leanvm_signature_to_bytes(sig: Pointer<Signature>) -> Result<Value, ocaml::Error> {
    catch_panic_raise(|| {
        let bytes = sig.as_ref().0.as_ssz_bytes();
        unsafe { Value::bytes(&bytes) }
    })
}

/// Deserialise an XMSS signature from its SSZ encoding.
#[ocaml::func]
#[ocaml::sig("bytes -> (signature, string) result")]
pub fn octez_leanvm_signature_of_bytes(bytes: &[u8]) -> Result<Pointer<Signature>, String> {
    catch_panic_result(|| {
        XmssSignature::from_ssz_bytes(bytes)
            .map(|sig| Signature(sig).into())
            .map_err(|_| {
                format!(
                    "Invalid signature size: expected {SIGNATURE_BYTES_LEN}, got {}",
                    bytes.len()
                )
            })
    })
}

/// Same as [`octez_leanvm_signature_of_bytes`] but collapses failure
/// into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> signature option")]
pub fn octez_leanvm_signature_of_bytes_opt(bytes: &[u8]) -> Option<Pointer<Signature>> {
    catch_panic_opt(|| {
        XmssSignature::from_ssz_bytes(bytes)
            .ok()
            .map(|sig| Signature(sig).into())
    })
}

// ===========================================================================
// Aggregation
// ===========================================================================

/// Compile the aggregation guest and warm the prover. Safe to call multiple
/// times; only the first call in a process does the work. Must be called once
/// before [`octez_leanvm_aggregate`].
///
/// This also stops the Rust global allocator (jemalloc, see `allocator.rs`)
/// from returning freed pages to the OS, for the rest of the process, so each
/// proof reuses the previous one's memory instead of faulting it in again.
#[ocaml::func]
#[ocaml::sig("unit -> unit")]
pub fn octez_leanvm_setup_prover() -> Result<(), ocaml::Error> {
    catch_panic_raise(|| {
        run_unlocked(gc, || {
            allocator::retain_freed_pages();
            leanvm::setup_prover()
        })
    })
}

/// Compile the aggregation guest. Safe to call multiple times; only the first
/// call in a process does the work. Strict subset of
/// [`octez_leanvm_setup_prover`].
#[ocaml::func]
#[ocaml::sig("unit -> unit")]
pub fn octez_leanvm_setup_verifier() -> Result<(), ocaml::Error> {
    catch_panic_raise(|| run_unlocked(gc, leanvm::setup_verifier))
}

/// Common body for [`octez_leanvm_aggregate`] and its `_opt`
/// counterpart.
fn aggregate_inner(
    gc: &ocaml::Runtime,
    children: ocaml::List<Pointer<AggregatedProof>>,
    raw: ocaml::List<(Pointer<PublicKey>, &[u8], Pointer<Signature>)>,
    log_inv_rate: ocaml::Int,
) -> Result<Pointer<AggregatedProof>, String> {
    let log_inv_rate = usize::try_from(log_inv_rate)
        .map_err(|_| format!("Invalid log_inv_rate: {log_inv_rate} must be non-negative"))?;
    // Owned copies: the closure below runs with the OCaml lock released, so it
    // must not hold anything the GC may move.
    let children: Vec<EthereumProof> = children
        .into_vec()
        .into_iter()
        .map(|child| child.as_ref().0.clone())
        .collect();
    let raw: Vec<(XmssPublicKey, xmss::Message, XmssSignature)> = raw
        .into_vec()
        .iter()
        .map(|(pk, message, sig)| {
            let message = decode_message(message)?;
            Ok::<_, String>((pk.as_ref().0.clone(), message, sig.as_ref().0.clone()))
        })
        .collect::<Result<_, _>>()?;

    let aggregated = run_unlocked(gc, move || {
        // One aggregation at a time, see `PROVING`.
        let _proving = PROVING
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        leanvm::aggregate(&children, raw, vec![], &[], None, log_inv_rate)
    })
    .map_err(|e| format!("Aggregation failed: {e:?}"))?;
    Ok(AggregatedProof(aggregated).into())
}

/// Fold `children` (previously-aggregated proofs) with `raw` (fresh single
/// XMSS signatures, each on its own message) into one aggregated proof. Each
/// `raw` entry is `(pubkey, message, signature)`; a child proof carries the
/// claims it covers, so nothing else has to be supplied for it.
///
/// Each signature carries its own slot, so signers in one aggregate may be at
/// different slots and on different messages. `log_inv_rate` selects the WHIR
/// rate; smaller means a larger proof and faster proving.
///
/// Every raw signature should already verify. An invalid one is reported as
/// an error, but only once proving reaches it, so the work spent until then
/// is wasted: callers should check signatures first.
#[ocaml::func]
#[ocaml::sig(
    "aggregated_proof list -> (public_key * bytes * signature) list -> int -> (aggregated_proof, string) result"
)]
pub fn octez_leanvm_aggregate(
    children: ocaml::List<Pointer<AggregatedProof>>,
    raw: ocaml::List<(Pointer<PublicKey>, &[u8], Pointer<Signature>)>,
    log_inv_rate: ocaml::Int,
) -> Result<Pointer<AggregatedProof>, String> {
    catch_panic_result(|| aggregate_inner(gc, children, raw, log_inv_rate))
}

/// Same as [`octez_leanvm_aggregate`] but collapses every failure into
/// [`None`].
#[ocaml::func]
#[ocaml::sig(
    "aggregated_proof list -> (public_key * bytes * signature) list -> int -> aggregated_proof option"
)]
pub fn octez_leanvm_aggregate_opt(
    children: ocaml::List<Pointer<AggregatedProof>>,
    raw: ocaml::List<(Pointer<PublicKey>, &[u8], Pointer<Signature>)>,
    log_inv_rate: ocaml::Int,
) -> Option<Pointer<AggregatedProof>> {
    catch_panic_result(|| aggregate_inner(gc, children, raw, log_inv_rate)).ok()
}

/// Verify an aggregated proof. The claims it asserts are its own, read back
/// with [`octez_leanvm_aggregated_proof_claims`], so verification takes
/// no key list: a caller checks the proof, then checks that the claims are the
/// ones it expected.
#[ocaml::func]
#[ocaml::sig("aggregated_proof -> (unit, string) result")]
pub fn octez_leanvm_verify_aggregate(agg: Pointer<AggregatedProof>) -> Result<(), String> {
    catch_panic_result(|| {
        // Owned copy: the custom block may be moved by the GC once the lock
        // is released. The clone is negligible next to verification.
        let agg = agg.as_ref().0.clone();
        run_unlocked(gc, move || agg.verify())
            .map_err(|e| format!("Aggregated verification failed: {e:?}"))
    })
}

/// Same as [`octez_leanvm_verify_aggregate`] but collapses failure into
/// `false`.
#[ocaml::func]
#[ocaml::sig("aggregated_proof -> bool")]
pub fn octez_leanvm_verify_aggregate_b(agg: Pointer<AggregatedProof>) -> bool {
    catch_panic(|| {
        // Owned copy, as in [`octez_leanvm_verify_aggregate`].
        let agg = agg.as_ref().0.clone();
        run_unlocked(gc, move || agg.verify()).is_ok()
    })
    .unwrap_or(false)
}

/// The `(pubkey, message)` claims of an aggregated proof.
type Claims = Vec<(Pointer<PublicKey>, [u8; MESSAGE_BYTES_LEN])>;

/// The `(pubkey, message)` claims an aggregated proof asserts, in the proof's
/// own canonical order: strictly sorted and deduplicated on the whole pair.
#[ocaml::func]
#[ocaml::sig("aggregated_proof -> (public_key * bytes) array")]
pub fn octez_leanvm_aggregated_proof_claims(
    agg: Pointer<AggregatedProof>,
) -> Result<Claims, ocaml::Error> {
    catch_panic_raise(|| {
        agg.as_ref()
            .0
            .xmss_signers()
            .iter()
            .map(|(pk, message)| (PublicKey(pk.clone()).into(), *message))
            .collect()
    })
}

// ---------------------------------------------------------------------------
// Byte (de)serialization for the aggregated transportable type.
// ---------------------------------------------------------------------------

/// Serialise an aggregated proof to its wire encoding, which carries the
/// claims alongside the proof. The length is variable, so this returns OCaml
/// [`bytes`].
#[ocaml::func]
#[ocaml::sig("aggregated_proof -> bytes")]
pub fn octez_leanvm_aggregated_proof_to_bytes(
    agg: Pointer<AggregatedProof>,
) -> Result<Value, ocaml::Error> {
    catch_panic_raise(|| {
        let bytes = agg.as_ref().0.to_bytes();
        unsafe { Value::bytes(&bytes) }
    })
}

/// Deserialise an aggregated proof from its wire encoding. The encoding is
/// canonical: trailing bytes are rejected, so one proof has one encoding.
#[ocaml::func]
#[ocaml::sig("bytes -> (aggregated_proof, string) result")]
pub fn octez_leanvm_aggregated_proof_of_bytes(
    bytes: &[u8],
) -> Result<Pointer<AggregatedProof>, String> {
    catch_panic_result(|| {
        EthereumProof::from_bytes(bytes)
            .map(|agg| AggregatedProof(agg).into())
            .map_err(|e| format!("Invalid aggregated proof bytes: {e:?}"))
    })
}

/// Same as [`octez_leanvm_aggregated_proof_of_bytes`] but collapses
/// failure into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> aggregated_proof option")]
pub fn octez_leanvm_aggregated_proof_of_bytes_opt(
    bytes: &[u8],
) -> Option<Pointer<AggregatedProof>> {
    catch_panic_opt(|| {
        EthereumProof::from_bytes(bytes)
            .ok()
            .map(|agg| AggregatedProof(agg).into())
    })
}

#[cfg(all(test, target_os = "linux"))]
mod fork_safety_tests {
    /// The embedder's invariant: a process that has used the library may still
    /// `fork(2)`, and the child may use it too. Before the vendored
    /// `pthread_atfork` fix the child hung forever in its first dispatch,
    /// which is what deadlocked tezt (whose workers fork without exec) and the
    /// smart-rollup node's irmin-pack GC.
    ///
    /// The child is bounded by `alarm(2)`, so a regression is a SIGALRM rather
    /// than a wedged test run.
    #[test]
    fn forking_after_use_is_safe() {
        use leanvm::xmss;

        // Touch the pool in the parent, so the child inherits a live one.
        let (sk, pk) = xmss::key_gen_from_seed([7; 32], 7, 7).expect("keygen");
        let message = [3; xmss::MESSAGE_LEN];
        let sig = xmss::sign(&sk, &message, 7).expect("sign");
        xmss::verify(&pk, &message, &sig).expect("the parent verifies");

        // SAFETY: the child only calls into the library and `_exit`s, so it
        // touches no lock this process could have held at fork time.
        let pid = unsafe { libc::fork() };
        assert!(pid >= 0, "fork failed");
        if pid == 0 {
            unsafe { libc::alarm(120) };
            let ok = xmss::verify(&pk, &message, &sig).is_ok();
            unsafe { libc::_exit(i32::from(!ok)) };
        }
        let mut status = 0;
        unsafe { libc::waitpid(pid, &mut status, 0) };
        assert!(
            libc::WIFEXITED(status),
            "the child did not exit normally, so it hung: {status}"
        );
        assert_eq!(
            libc::WEXITSTATUS(status),
            0,
            "the child's verification went wrong"
        );
    }
}
