// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! OCaml bindings to the leanMultisig library: XMSS hash-based signatures
//! plus recursive aggregation.
//!
//! All entry points are namespaced `octez_lean_multisig_*` to avoid C-symbol
//! collisions when this archive is statically linked alongside other Octez
//! Rust archives. Errors are surfaced as `(t, string) result` rather than
//! exceptions so the OCaml side can pattern-match without try-with.
//!
//! Messages cross the FFI as 32-byte buffers and are decoded into 9
//! KoalaBear field elements by base-`P` decomposition; see the
//! `octez-rust-lean-multisig-encoding` sub-crate.

use lean_multisig::{
    AggregatedXMSS, F, MESSAGE_LEN_FE, XmssPublicKey, XmssSecretKey, XmssSignature, xmss_aggregate,
    xmss_key_gen, xmss_sign, xmss_verify, xmss_verify_aggregation,
};
use ocaml::{Pointer, Value};
use octez_rust_lean_multisig_encoding as encoding;
use rand::rngs::StdRng;

const SEED_LEN: usize = 20;
const MESSAGE_BYTES_LEN: usize = encoding::MESSAGE_BYTES_LEN;
const PUBLIC_KEY_BYTES_LEN: usize = encoding::PUBLIC_KEY_BYTES_LEN;
const SIGNATURE_BYTES_LEN: usize = encoding::SIGNATURE_BYTES_LEN;
/// Length of the compact secret-key transport form: 20-byte seed plus
/// `slot_start` and `slot_end` as little-endian u32s.
const SECRET_KEY_BYTES_LEN: usize = SEED_LEN + 4 + 4;

// The FFI must agree with the upstream signer on the number of message
// field elements; pin this at compile time.
const _: () = assert!(encoding::MESSAGE_LEN_FE == MESSAGE_LEN_FE);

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

/// Decode 32 message bytes into the `MESSAGE_LEN_FE` KoalaBear field
/// elements expected by the upstream signer.
fn decode_message(bytes: &[u8]) -> Result<[F; MESSAGE_LEN_FE], String> {
    encoding::message_to_field_elements(bytes).map_err(|_| {
        format!(
            "Invalid message size: expected {}, got {}",
            MESSAGE_BYTES_LEN,
            bytes.len()
        )
    })
}

/// Same as [`decode_message`] but returns [`None`] on a wrong-length input.
fn decode_message_opt(bytes: &[u8]) -> Option<[F; MESSAGE_LEN_FE]> {
    encoding::message_to_field_elements(bytes).ok()
}

// ---------------------------------------------------------------------------
// Fork-safe parallelism.
//
// The upstream XMSS and aggregation code parallelises with rayon's *global*
// thread pool. That pool is incompatible with `fork(2)` in two distinct ways:
//
//   1. Its worker threads do not survive a fork. A forked child inherits the
//      pool's bookkeeping but none of its worker threads, so the first
//      `par_iter` in the child blocks forever waiting on workers that no
//      longer exist. Octez's test runner (tezt) spawns its workers with
//      `fork` and no `exec`, which deadlocked every test on a parallel path.
//
//   2. Worker threads left alive in the parent make *any other* `fork(2)` in
//      the process unsafe, even on a path that never touches rayon. The
//      smart-rollup node's irmin-pack GC forks a worker process; with live
//      rayon threads around at fork time that child deadlocks (e.g. the
//      `lib_smart_rollup_node: Context (Garbage collection)` test).
//
// We avoid both by giving each call its own private pool whose worker threads
// we spawn ourselves (via `spawn_handler`) and *join synchronously* before
// returning. `install` routes every nested `par_iter` through this pool, so
// the global pool is never built; dropping the pool signals the workers to
// terminate, and joining their `JoinHandle`s blocks until every worker has
// actually exited. No rayon worker thread is alive once `run_in_pool` returns,
// hence none can be inherited by a later `fork(2)`.
//
// The explicit join is the load-bearing part. Neither `ThreadPoolBuilder::build`
// + drop nor `build_scoped` is sufficient on its own: dropping a pool only
// *signals* the workers to terminate (`Registry::terminate` sets latches; the
// threads "gradually terminate"), and `build_scoped`'s `std::thread::scope`
// join is reached only after teardown so the workers are still winding down for
// a short window after the call returns. Forking inside that window — as tezt
// does, running the next test (the smart-rollup-node irmin-pack GC) immediately
// after — inherits a live-but-doomed worker and deadlocks the child. Spawning
// the threads ourselves lets us `join()` them and close the window entirely.
//
// Every entry point that reaches parallel upstream code MUST go through
// `run_in_pool`; any path that bypasses it falls back to the global pool and
// reintroduces the hazard above.
// ---------------------------------------------------------------------------

/// Run `op` on a private, single-call rayon thread pool whose workers are
/// joined before this function returns, so that no rayon worker thread outlives
/// the call. See the section comment above for why fork-safety requires the
/// synchronous join.
fn run_in_pool<OP, R>(op: OP) -> R
where
    OP: FnOnce() -> R + Send,
    R: Send,
{
    // Collect the worker `JoinHandle`s as rayon spawns them so we can join
    // them synchronously below. The `spawn_handler` closure only ever runs on
    // this thread during `build`, so the `Mutex` is uncontended.
    let handles = std::sync::Mutex::new(Vec::new());

    let pool = rayon::ThreadPoolBuilder::new()
        .spawn_handler(|thread| {
            let handle = std::thread::Builder::new().spawn(move || thread.run())?;
            handles.lock().unwrap().push(handle);
            Ok(())
        })
        .build()
        .expect("failed to build rayon thread pool");

    // Run `op`, capturing a panic so we can still tear the pool down and join
    // the workers below. Leaving a worker alive on the panic path would
    // reintroduce the fork deadlock, and `ocaml::func` recovers Rust panics
    // into OCaml exceptions, so the process keeps running (and may fork) after
    // one. `AssertUnwindSafe` is sound here: we never observe broken invariants
    // across the boundary, we re-raise the panic unchanged.
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| pool.install(op)));

    // Drop the pool to signal the workers to terminate, then join them so that
    // no rayon worker thread is alive once this function returns.
    drop(pool);
    for handle in handles
        .into_inner()
        .expect("rayon worker handles mutex poisoned")
    {
        handle.join().expect("rayon worker thread panicked");
    }

    match result {
        Ok(value) => value,
        Err(payload) => std::panic::resume_unwind(payload),
    }
}

/// Run `op` with the OCaml runtime lock released, then reacquire it before
/// returning.
///
/// XMSS reconstruction, key generation and aggregation are long,
/// CPU-bound computations. Because `#[ocaml::func]` does not release the
/// runtime lock, running them inline freezes every other OCaml thread —
/// in particular a baker's Lwt event loop — for the whole call, which
/// shows up as signature/RPC calls stalling for minutes. Releasing the
/// lock lets those threads make progress; callers that additionally want
/// the *calling* thread to yield should invoke this via
/// `Lwt_preemptive.detach` on the OCaml side.
///
/// SAFETY: `op` MUST NOT touch any OCaml value. While the lock is released
/// the GC (including compaction, which moves major-heap blocks) may run on
/// another thread, so any `Pointer<_>` or borrowed OCaml memory dereferenced
/// inside `op` could dangle. Every call site below passes a closure over
/// owned Rust data only (seeds/slots are `Copy`; aggregation clones its
/// pubkeys/signatures into owned Rust values before calling this).
///
/// The lock is reacquired on the panic path as well: `run_in_pool` recovers
/// worker panics and re-raises them here, and the `#[ocaml::func]` epilogue
/// (raising that panic as an OCaml exception) requires the lock held.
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
/// We keep the seed and slot range alongside the upstream key so the
/// secret key can be (de)serialised: upstream stores those privately
/// and exposes no API to recover them, so the wrapper is the source
/// of truth for the compact transport form. The Merkle tree itself is
/// not serialised — it is recomputed by [`xmss_key_gen`] on the
/// deserialisation path (cost is proportional to the slot range).
#[ocaml::sig]
pub struct SecretKey {
    inner: XmssSecretKey,
    seed: [u8; SEED_LEN],
    slot_start: u32,
    slot_end: u32,
}

/// XMSS public key (Merkle root).
#[ocaml::sig]
pub struct PublicKey(XmssPublicKey);

/// XMSS signature (WOTS signature + Merkle authentication path).
#[ocaml::sig]
pub struct Signature(XmssSignature);

/// Aggregated XMSS proof: a recursive zkVM proof that every
/// `(pubkey, message)` pair in the associated list produced a valid
/// XMSS signature. Each signer's slot is bound inside its individual
/// signature, so signers in the same aggregate may be at different
/// slots; each signer may also sign a distinct message.
#[ocaml::sig]
pub struct AggregatedProof(AggregatedXMSS);

ocaml::custom!(SecretKey);
ocaml::custom!(PublicKey);
ocaml::custom!(Signature);
ocaml::custom!(AggregatedProof);

// ===========================================================================
// XMSS Signature Scheme
// ===========================================================================

// ---------------------------------------------------------------------------
// XMSS primitives.
// ---------------------------------------------------------------------------

/// Generate an XMSS key pair valid for slots in `[slot_start, slot_end]`
/// (inclusive).
///
/// # Security
///
/// `seed` must be cryptographically secure random bytes. It is used to
/// derive every WOTS sub-key and salt the Merkle tree padding.
#[ocaml::func]
#[ocaml::sig("bytes -> int32 -> int32 -> (secret_key * public_key, string) result")]
pub fn octez_lean_multisig_key_gen(
    seed: &[u8],
    slot_start: i32,
    slot_end: i32,
) -> Result<(Pointer<SecretKey>, Pointer<PublicKey>), String> {
    let seed = array_from_slice::<SEED_LEN>(seed, "seed")?;
    if slot_start < 0 || slot_end < 0 {
        return Err(format!(
            "Invalid slot range: slot_start={slot_start} and slot_end={slot_end} \
             must be non-negative"
        ));
    }
    let slot_start = slot_start as u32;
    let slot_end = slot_end as u32;
    let (sk, pk) = run_unlocked(gc, || {
        run_in_pool(move || xmss_key_gen(seed, slot_start, slot_end))
    })
    .map_err(|e| format!("Key generation failed: {e:?}"))?;
    Ok((
        SecretKey {
            inner: sk,
            seed,
            slot_start,
            slot_end,
        }
        .into(),
        PublicKey(pk).into(),
    ))
}

/// Same as [`octez_lean_multisig_key_gen`] but collapses every failure into
/// [`None`], skipping the error-string allocation when the caller does not
/// need it.
#[ocaml::func]
#[ocaml::sig("bytes -> int32 -> int32 -> (secret_key * public_key) option")]
pub fn octez_lean_multisig_key_gen_opt(
    seed: &[u8],
    slot_start: i32,
    slot_end: i32,
) -> Option<(Pointer<SecretKey>, Pointer<PublicKey>)> {
    let seed = array_from_slice_opt::<SEED_LEN>(seed)?;
    if slot_start < 0 || slot_end < 0 {
        return None;
    }
    let slot_start = slot_start as u32;
    let slot_end = slot_end as u32;
    let (sk, pk) = run_unlocked(gc, || {
        run_in_pool(move || xmss_key_gen(seed, slot_start, slot_end))
    })
    .ok()?;
    Some((
        SecretKey {
            inner: sk,
            seed,
            slot_start,
            slot_end,
        }
        .into(),
        PublicKey(pk).into(),
    ))
}

/// Produce an XMSS signature on `message` at `slot` using `sk`. Internal
/// randomness is sampled from the OS RNG.
#[ocaml::func]
#[ocaml::sig("secret_key -> bytes -> int32 -> (signature, string) result")]
pub fn octez_lean_multisig_sign(
    sk: Pointer<SecretKey>,
    message: &[u8],
    slot: i32,
) -> Result<Pointer<Signature>, String> {
    let msg = decode_message(message)?;
    if slot < 0 {
        return Err(format!("Invalid slot: {slot} must be non-negative"));
    }
    let mut rng: StdRng = rand::make_rng();
    let sig = xmss_sign(&mut rng, &sk.as_ref().inner, &msg, slot as u32)
        .map_err(|e| format!("Signing failed: {e:?}"))?;
    Ok(Signature(sig).into())
}

/// Same as [`octez_lean_multisig_sign`] but collapses every failure into
/// [`None`].
#[ocaml::func]
#[ocaml::sig("secret_key -> bytes -> int32 -> signature option")]
pub fn octez_lean_multisig_sign_opt(
    sk: Pointer<SecretKey>,
    message: &[u8],
    slot: i32,
) -> Option<Pointer<Signature>> {
    let msg = decode_message_opt(message)?;
    if slot < 0 {
        return None;
    }
    let mut rng: StdRng = rand::make_rng();
    let sig = xmss_sign(&mut rng, &sk.as_ref().inner, &msg, slot as u32).ok()?;
    Some(Signature(sig).into())
}

/// Verify an XMSS signature against `pk` and `message`. The slot the
/// signer used is read from the signature itself. Returns `Ok ()` on a
/// valid signature; `Err _` on a bad input or an invalid signature.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes -> signature -> (unit, string) result")]
pub fn octez_lean_multisig_verify(
    pk: Pointer<PublicKey>,
    message: &[u8],
    sig: Pointer<Signature>,
) -> Result<(), String> {
    let msg = decode_message(message)?;
    xmss_verify(&pk.as_ref().0, &msg, &sig.as_ref().0)
        .map_err(|e| format!("Verification failed: {e:?}"))
}

/// Same as [`octez_lean_multisig_verify`] but collapses every failure
/// (bad inputs and invalid signatures alike) into `false`.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes -> signature -> bool")]
pub fn octez_lean_multisig_verify_b(
    pk: Pointer<PublicKey>,
    message: &[u8],
    sig: Pointer<Signature>,
) -> bool {
    match decode_message(message) {
        Err(_) => false,
        Ok(msg) => xmss_verify(&pk.as_ref().0, &msg, &sig.as_ref().0).is_ok(),
    }
}

// ---------------------------------------------------------------------------
// Byte (de)serialization for the XMSS transportable types.
//
// Secret keys cross as the compact `(seed, slot_start, slot_end)` triple;
// the Merkle tree is rebuilt by `xmss_key_gen` on the deserialise path.
// Public keys and signatures cross the FFI as canonical base-`P` byte
// buffers; the conversions live in `octez-rust-lean-multisig-encoding`
// (see its module docs for the math).
// ---------------------------------------------------------------------------

/// Serialise an XMSS secret key to its 28-byte compact representation:
/// the 20-byte seed followed by `slot_start` and `slot_end` as
/// little-endian u32s. The Merkle tree is not written; reconstructing a
/// secret key via [`octez_lean_multisig_secret_key_of_bytes`] reruns
/// [`xmss_key_gen`].
#[ocaml::func]
#[ocaml::sig("secret_key -> bytes")]
pub fn octez_lean_multisig_secret_key_to_bytes(
    sk: Pointer<SecretKey>,
) -> [u8; SECRET_KEY_BYTES_LEN] {
    let sk = sk.as_ref();
    let mut out = [0u8; SECRET_KEY_BYTES_LEN];
    out[..SEED_LEN].copy_from_slice(&sk.seed);
    out[SEED_LEN..SEED_LEN + 4].copy_from_slice(&sk.slot_start.to_le_bytes());
    out[SEED_LEN + 4..].copy_from_slice(&sk.slot_end.to_le_bytes());
    out
}

/// Deserialise an XMSS secret key from its 28-byte compact form by
/// rerunning [`xmss_key_gen`] on the embedded seed and slot range.
/// Reconstruction dominates the cost on this path; expect work
/// proportional to the slot range.
#[ocaml::func]
#[ocaml::sig("bytes -> (secret_key, string) result")]
pub fn octez_lean_multisig_secret_key_of_bytes(bytes: &[u8]) -> Result<Pointer<SecretKey>, String> {
    let arr = array_from_slice::<SECRET_KEY_BYTES_LEN>(bytes, "secret key")?;
    let mut seed = [0u8; SEED_LEN];
    seed.copy_from_slice(&arr[..SEED_LEN]);
    let slot_start = u32::from_le_bytes(arr[SEED_LEN..SEED_LEN + 4].try_into().unwrap());
    let slot_end = u32::from_le_bytes(arr[SEED_LEN + 4..].try_into().unwrap());
    let (inner, _pk) = run_unlocked(gc, || {
        run_in_pool(move || xmss_key_gen(seed, slot_start, slot_end))
    })
    .map_err(|e| format!("Secret key reconstruction failed: {e:?}"))?;
    Ok(SecretKey {
        inner,
        seed,
        slot_start,
        slot_end,
    }
    .into())
}

/// Same as [`octez_lean_multisig_secret_key_of_bytes`] but collapses
/// failure into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> secret_key option")]
pub fn octez_lean_multisig_secret_key_of_bytes_opt(bytes: &[u8]) -> Option<Pointer<SecretKey>> {
    let arr = array_from_slice_opt::<SECRET_KEY_BYTES_LEN>(bytes)?;
    let mut seed = [0u8; SEED_LEN];
    seed.copy_from_slice(&arr[..SEED_LEN]);
    let slot_start = u32::from_le_bytes(arr[SEED_LEN..SEED_LEN + 4].try_into().unwrap());
    let slot_end = u32::from_le_bytes(arr[SEED_LEN + 4..].try_into().unwrap());
    let (inner, _pk) = run_unlocked(gc, || {
        run_in_pool(move || xmss_key_gen(seed, slot_start, slot_end))
    })
    .ok()?;
    Some(
        SecretKey {
            inner,
            seed,
            slot_start,
            slot_end,
        }
        .into(),
    )
}

/// Serialise an XMSS public key into its canonical 31-byte representation.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes")]
pub fn octez_lean_multisig_public_key_to_bytes(
    pk: Pointer<PublicKey>,
) -> [u8; PUBLIC_KEY_BYTES_LEN] {
    encoding::public_key_to_bytes(&pk.as_ref().0)
}

/// Deserialise an XMSS public key from canonical 31 bytes. Inputs whose
/// integer is `>= P^8` are rejected as non-canonical rather than having
/// their high overflow silently dropped.
#[ocaml::func]
#[ocaml::sig("bytes -> (public_key, string) result")]
pub fn octez_lean_multisig_public_key_of_bytes(bytes: &[u8]) -> Result<Pointer<PublicKey>, String> {
    encoding::public_key_from_bytes(bytes)
        .map(|pk| PublicKey(pk).into())
        .map_err(|e| match e {
            encoding::DecodeError::InvalidInputLength => format!(
                "Invalid public key size: expected {}, got {}",
                encoding::PUBLIC_KEY_BYTES_LEN,
                bytes.len()
            ),
            encoding::DecodeError::NonCanonicalEncoding => {
                "Non-canonical public key encoding: integer >= P^8".to_string()
            }
        })
}

/// Same as [`octez_lean_multisig_public_key_of_bytes`] but collapses
/// failure into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> public_key option")]
pub fn octez_lean_multisig_public_key_of_bytes_opt(bytes: &[u8]) -> Option<Pointer<PublicKey>> {
    encoding::public_key_from_bytes(bytes)
        .ok()
        .map(|pk| PublicKey(pk).into())
}

/// Serialise an XMSS signature into its canonical 2329-byte representation.
#[ocaml::func]
#[ocaml::sig("signature -> bytes")]
pub fn octez_lean_multisig_signature_to_bytes(
    sig: Pointer<Signature>,
) -> [u8; SIGNATURE_BYTES_LEN] {
    encoding::signature_to_bytes(&sig.as_ref().0)
}

/// Deserialise an XMSS signature from canonical 2329 bytes. Inputs
/// whose integer is `>= P^601` are rejected as non-canonical rather
/// than having their high overflow silently dropped.
#[ocaml::func]
#[ocaml::sig("bytes -> (signature, string) result")]
pub fn octez_lean_multisig_signature_of_bytes(bytes: &[u8]) -> Result<Pointer<Signature>, String> {
    encoding::signature_from_bytes(bytes)
        .map(|sig| Signature(sig).into())
        .map_err(|e| match e {
            encoding::DecodeError::InvalidInputLength => format!(
                "Invalid signature size: expected {}, got {}",
                encoding::SIGNATURE_BYTES_LEN,
                bytes.len()
            ),
            encoding::DecodeError::NonCanonicalEncoding => {
                "Non-canonical signature encoding: integer >= P^599".to_string()
            }
        })
}

/// Same as [`octez_lean_multisig_signature_of_bytes`] but collapses
/// failure into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> signature option")]
pub fn octez_lean_multisig_signature_of_bytes_opt(bytes: &[u8]) -> Option<Pointer<Signature>> {
    encoding::signature_from_bytes(bytes)
        .ok()
        .map(|sig| Signature(sig).into())
}

// ===========================================================================
// XMSS Aggregate Signature Scheme
// ===========================================================================

// ---------------------------------------------------------------------------
// Setup. `setup_prover` additionally precomputes DFT twiddle factors;
// `setup_verifier` is a strict subset and need not be called if the prover is
// already initialised.
// ---------------------------------------------------------------------------

/// Compile the recursive-aggregation bytecode and precompute the prover's
/// DFT twiddle factors. Safe to call multiple times — only the first call
/// in a process does the work.
#[ocaml::func]
#[ocaml::sig("unit -> unit")]
pub fn octez_lean_multisig_setup_prover() {
    run_unlocked(gc, || run_in_pool(lean_multisig::setup_prover));
}

/// Compile the recursive-aggregation bytecode. Safe to call multiple times
/// — only the first call in a process does the work. Strict subset of
/// `octez_lean_multisig_setup_prover`.
#[ocaml::func]
#[ocaml::sig("unit -> unit")]
pub fn octez_lean_multisig_setup_verifier() {
    run_unlocked(gc, || run_in_pool(lean_multisig::setup_verifier));
}

// ---------------------------------------------------------------------------
// Aggregation. `children` carries previously-aggregated proofs together with
// their public-key sets; `raw` carries fresh single XMSS signatures to merge
// into this round of aggregation. `log_inv_rate` selects a WHIR rate.
// ---------------------------------------------------------------------------

/// Decode a list of `(pubkey, bytes)` pairs from the FFI into `(pubkey,
/// [F; MESSAGE_LEN_FE])` pairs, propagating per-pair `decode_message`
/// failures. Used for both `raw` (without signature) and child pair lists.
fn decode_pk_msg_pair(
    pk: &Pointer<PublicKey>,
    message: &[u8],
) -> Result<(XmssPublicKey, [F; MESSAGE_LEN_FE]), String> {
    let msg = decode_message(message)?;
    Ok((pk.as_ref().0.clone(), msg))
}

fn decode_pk_msg_pair_opt(
    pk: &Pointer<PublicKey>,
    message: &[u8],
) -> Option<(XmssPublicKey, [F; MESSAGE_LEN_FE])> {
    let msg = decode_message_opt(message)?;
    Some((pk.as_ref().0.clone(), msg))
}

/// Re-encode a `[F; MESSAGE_LEN_FE]` returned from the aggregator back to
/// the 32-byte canonical message form the FFI exposes to OCaml. Safe
/// because every message originated as 32 bytes via `decode_message`, so
/// the integer it represents stays below `2^256 < P^MESSAGE_LEN_FE`.
fn encode_message(msg: &[F; MESSAGE_LEN_FE]) -> [u8; MESSAGE_BYTES_LEN] {
    encoding::message_from_field_elements(msg)
}

/// Common body for [`octez_lean_multisig_aggregate`] and its `_opt`
/// counterpart. Decoding errors (bad message bytes in `raw` or
/// `children`) are surfaced via the `Result` so callers can distinguish
/// them from a successful aggregation. The upstream `xmss_aggregate`
/// itself has no `Result` return.
fn aggregate_inner(
    gc: &ocaml::Runtime,
    children: ocaml::List<(
        ocaml::List<(Pointer<PublicKey>, &[u8])>,
        Pointer<AggregatedProof>,
    )>,
    raw: ocaml::List<(Pointer<PublicKey>, &[u8], Pointer<Signature>)>,
    log_inv_rate: ocaml::Int,
) -> Result<
    (
        Vec<(Pointer<PublicKey>, [u8; MESSAGE_BYTES_LEN])>,
        Pointer<AggregatedProof>,
    ),
    String,
> {
    // Materialise children into owned Vecs in a single pass: `ocaml::List`
    // is not Clone, so we cannot iterate the outer Vec twice. Owned Vecs
    // keep the `&[(pk, msg)]` slices alive across the `xmss_aggregate`
    // call.
    let children_vec = children.into_vec();
    let raw_vec = raw.into_vec();
    if children_vec.is_empty() && raw_vec.is_empty() {
        // Upstream `xmss_aggregate` hashes the (pubkey, message) pair set
        // via `poseidon_compress_slice`, which panics on an empty slice;
        // reject the empty case at the FFI boundary instead. We check
        // after `into_vec` because `ocaml::List::is_empty` returns false
        // for incoming lists (it compares the enum variant against a
        // freshly built `Raw(UNIT)`, which never matches a rooted value).
        return Err("aggregate requires at least one signer or child proof".to_string());
    }
    let mut owned_pairs: Vec<Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])>> =
        Vec::with_capacity(children_vec.len());
    let mut aggs: Vec<AggregatedXMSS> = Vec::with_capacity(children_vec.len());
    for (pairs_list, agg_ptr) in children_vec.into_iter() {
        let pairs: Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])> = pairs_list
            .into_vec()
            .iter()
            .map(|(pk, msg)| decode_pk_msg_pair(pk, msg))
            .collect::<Result<_, _>>()?;
        owned_pairs.push(pairs);
        aggs.push(agg_ptr.as_ref().0.clone());
    }
    let children_borrowed: Vec<(&[(XmssPublicKey, [F; MESSAGE_LEN_FE])], AggregatedXMSS)> =
        owned_pairs
            .iter()
            .zip(aggs)
            .map(|(p, a)| (p.as_slice(), a))
            .collect();

    let raw_owned: Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE], XmssSignature)> = raw_vec
        .iter()
        .map(|(pk, msg, sg)| {
            let m = decode_message(msg)?;
            Ok::<_, String>((pk.as_ref().0.clone(), m, sg.as_ref().0.clone()))
        })
        .collect::<Result<_, _>>()?;

    let (pairs, agg) = run_unlocked(gc, || {
        run_in_pool(move || xmss_aggregate(&children_borrowed, raw_owned, log_inv_rate as usize))
    });
    // Re-emit (pubkey, bytes) for OCaml. The byte form must be a fixed-size
    // array so the `ocaml-rs` `ToValue` impl writes an OCaml `bytes` value;
    // a `Vec<u8>` would be marshalled as an `int array` instead and break
    // the `(public_key * bytes)` signature on the OCaml side.
    // Re-encoding is canonical because every message was originally 32 bytes.
    let pair_ptrs: Vec<(Pointer<PublicKey>, [u8; MESSAGE_BYTES_LEN])> = pairs
        .into_iter()
        .map(|(pk, msg)| (PublicKey(pk).into(), encode_message(&msg)))
        .collect();
    Ok((pair_ptrs, AggregatedProof(agg).into()))
}

/// Fold `children` (previously-aggregated proofs) with `raw` (fresh single
/// XMSS signatures, each on its own message) into one aggregated proof.
/// Each `raw` entry is `(pubkey, message, signature)`; each child entry
/// supplies the `(pubkey, message)` pairs the child proof is committed to.
/// Each signer carries its own slot inside its signature, so signers in
/// the same aggregate may be at different slots and signing different
/// messages. `log_inv_rate` selects the WHIR rate; smaller means a larger
/// proof and faster verification.
#[ocaml::func]
#[ocaml::sig(
    "((public_key * bytes) list * aggregated_proof) list -> (public_key * bytes * signature) list -> int -> ((public_key * bytes) array * aggregated_proof, string) result"
)]
pub fn octez_lean_multisig_aggregate(
    children: ocaml::List<(
        ocaml::List<(Pointer<PublicKey>, &[u8])>,
        Pointer<AggregatedProof>,
    )>,
    raw: ocaml::List<(Pointer<PublicKey>, &[u8], Pointer<Signature>)>,
    log_inv_rate: ocaml::Int,
) -> Result<
    (
        Vec<(Pointer<PublicKey>, [u8; MESSAGE_BYTES_LEN])>,
        Pointer<AggregatedProof>,
    ),
    String,
> {
    if log_inv_rate < 0 {
        return Err(format!(
            "Invalid log_inv_rate: {log_inv_rate} must be non-negative"
        ));
    }
    aggregate_inner(gc, children, raw, log_inv_rate)
}

/// Same as [`octez_lean_multisig_aggregate`] but collapses an invalid
/// message length or negative `log_inv_rate` into [`None`].
#[ocaml::func]
#[ocaml::sig(
    "((public_key * bytes) list * aggregated_proof) list -> (public_key * bytes * signature) list -> int -> ((public_key * bytes) array * aggregated_proof) option"
)]
pub fn octez_lean_multisig_aggregate_opt(
    children: ocaml::List<(
        ocaml::List<(Pointer<PublicKey>, &[u8])>,
        Pointer<AggregatedProof>,
    )>,
    raw: ocaml::List<(Pointer<PublicKey>, &[u8], Pointer<Signature>)>,
    log_inv_rate: ocaml::Int,
) -> Option<(
    Vec<(Pointer<PublicKey>, [u8; MESSAGE_BYTES_LEN])>,
    Pointer<AggregatedProof>,
)> {
    if log_inv_rate < 0 {
        return None;
    }
    let children_vec = children.into_vec();
    let raw_vec = raw.into_vec();
    if children_vec.is_empty() && raw_vec.is_empty() {
        // Same upstream-panic guard as in the non-`_opt` variant; see the
        // sibling function for details (including why we check after
        // `into_vec` rather than via `ocaml::List::is_empty`).
        return None;
    }
    let mut owned_pairs: Vec<Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])>> =
        Vec::with_capacity(children_vec.len());
    let mut aggs: Vec<AggregatedXMSS> = Vec::with_capacity(children_vec.len());
    for (pairs_list, agg_ptr) in children_vec.into_iter() {
        let pairs: Option<Vec<_>> = pairs_list
            .into_vec()
            .iter()
            .map(|(pk, msg)| decode_pk_msg_pair_opt(pk, msg))
            .collect();
        owned_pairs.push(pairs?);
        aggs.push(agg_ptr.as_ref().0.clone());
    }
    let children_borrowed: Vec<(&[(XmssPublicKey, [F; MESSAGE_LEN_FE])], AggregatedXMSS)> =
        owned_pairs
            .iter()
            .zip(aggs)
            .map(|(p, a)| (p.as_slice(), a))
            .collect();

    let raw_owned: Option<Vec<_>> = raw_vec
        .iter()
        .map(|(pk, msg, sg)| {
            decode_message_opt(msg).map(|m| (pk.as_ref().0.clone(), m, sg.as_ref().0.clone()))
        })
        .collect();
    let raw_owned = raw_owned?;

    let (pairs, agg) = run_unlocked(gc, || {
        run_in_pool(move || xmss_aggregate(&children_borrowed, raw_owned, log_inv_rate as usize))
    });
    let pair_ptrs: Vec<(Pointer<PublicKey>, [u8; MESSAGE_BYTES_LEN])> = pairs
        .into_iter()
        .map(|(pk, msg)| (PublicKey(pk).into(), encode_message(&msg)))
        .collect();
    Some((pair_ptrs, AggregatedProof(agg).into()))
}

/// Check that `agg` proves each `(pubkey, message)` pair in `pairs`
/// produced a valid XMSS signature. The per-signer slots are bound inside
/// the proof; the verifier does not need them as input. Returns `Ok ()`
/// on a valid aggregate; `Err _` on a bad input or an invalid aggregate.
#[ocaml::func]
#[ocaml::sig("(public_key * bytes) list -> aggregated_proof -> (unit, string) result")]
pub fn octez_lean_multisig_verify_aggregate(
    pairs: ocaml::List<(Pointer<PublicKey>, &[u8])>,
    agg: Pointer<AggregatedProof>,
) -> Result<(), String> {
    let pairs_owned: Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])> = pairs
        .into_vec()
        .iter()
        .map(|(pk, msg)| decode_pk_msg_pair(pk, msg))
        .collect::<Result<_, _>>()?;
    // Bind the proof reference before entering the pool: the closure must be
    // `Send`, and `&AggregatedXMSS` is `Send` whereas the OCaml `Pointer` is
    // not.
    let agg = &agg.as_ref().0;
    run_in_pool(move || xmss_verify_aggregation(&pairs_owned, agg))
        .map(|_details| ())
        .map_err(|e| format!("Aggregated verification failed: {e:?}"))
}

/// Same as [`octez_lean_multisig_verify_aggregate`] but collapses every
/// failure (bad inputs and invalid aggregates alike) into `false`.
#[ocaml::func]
#[ocaml::sig("(public_key * bytes) list -> aggregated_proof -> bool")]
pub fn octez_lean_multisig_verify_aggregate_b(
    pairs: ocaml::List<(Pointer<PublicKey>, &[u8])>,
    agg: Pointer<AggregatedProof>,
) -> bool {
    let pairs_owned: Option<Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])>> = pairs
        .into_vec()
        .iter()
        .map(|(pk, msg)| decode_pk_msg_pair_opt(pk, msg))
        .collect();
    match pairs_owned {
        None => false,
        Some(p) => {
            // See `octez_lean_multisig_verify_aggregate`: bind the proof
            // reference before entering the `Send` pool closure.
            let agg = &agg.as_ref().0;
            run_in_pool(move || xmss_verify_aggregation(&p, agg)).is_ok()
        }
    }
}

/// Sort and deduplicate `(pubkey, message)` pairs into the canonical order
/// the aggregator commits to: lexicographic over the KoalaBear
/// field-element representation of `(pubkey, message)`, with exact
/// `(merkle_root, message)` duplicates collapsed. This mirrors the
/// `sort` + `dedup` upstream `xmss_aggregate` applies when building the
/// committed pair set, and is exactly the order
/// [`octez_lean_multisig_verify_aggregate_b`] requires. The byte
/// encodings exposed to OCaml do not preserve field-element order, so
/// callers cannot reproduce this ordering from the bytes alone.
///
/// A pair whose message is not a valid `MESSAGE_BYTES_LEN`-byte encoding
/// is dropped; the resulting pair set then no longer matches the proof,
/// so the subsequent verification rejects it.
#[ocaml::func]
#[ocaml::sig("(public_key * bytes) list -> (public_key * bytes) array")]
pub fn octez_lean_multisig_sort_pairs(
    pairs: ocaml::List<(Pointer<PublicKey>, &[u8])>,
) -> Vec<(Pointer<PublicKey>, [u8; MESSAGE_BYTES_LEN])> {
    let mut decoded: Vec<(XmssPublicKey, [F; MESSAGE_LEN_FE])> = pairs
        .into_vec()
        .iter()
        .filter_map(|(pk, msg)| decode_pk_msg_pair_opt(pk, msg))
        .collect();
    // The derived `Ord`/`Eq` on `(XmssPublicKey, [F; MESSAGE_LEN_FE])`
    // matches upstream: `XmssPublicKey` orders/compares by `merkle_root`,
    // and the message array compares lexicographically over field elements.
    decoded.sort();
    decoded.dedup();
    decoded
        .into_iter()
        .map(|(pk, msg)| (PublicKey(pk).into(), encode_message(&msg)))
        .collect()
}

// ---------------------------------------------------------------------------
// Byte (de)serialization for the aggregated transportable type.
//
// Aggregated proofs cross as the upstream postcard+lz4 payload — the
// recursive proof is not a flat field-element vector and is not amenable
// to base-`P` packing.
// ---------------------------------------------------------------------------

/// Serialise an aggregated proof to upstream's postcard+lz4 byte payload.
/// The output length is variable, so this still returns OCaml [`bytes`].
#[ocaml::func]
#[ocaml::sig("aggregated_proof -> bytes")]
pub fn octez_lean_multisig_aggregated_proof_to_bytes(agg: Pointer<AggregatedProof>) -> Value {
    let bytes = agg.as_ref().0.serialize();
    unsafe { Value::bytes(&bytes) }
}

/// Deserialise an aggregated proof from upstream's postcard+lz4 payload.
#[ocaml::func]
#[ocaml::sig("bytes -> (aggregated_proof, string) result")]
pub fn octez_lean_multisig_aggregated_proof_of_bytes(
    bytes: &[u8],
) -> Result<Pointer<AggregatedProof>, String> {
    AggregatedXMSS::deserialize(bytes)
        .map(|agg| AggregatedProof(agg).into())
        .ok_or_else(|| "Invalid aggregated proof bytes".to_string())
}

/// Same as [`octez_lean_multisig_aggregated_proof_of_bytes`] but collapses
/// failure into [`None`].
#[ocaml::func]
#[ocaml::sig("bytes -> aggregated_proof option")]
pub fn octez_lean_multisig_aggregated_proof_of_bytes_opt(
    bytes: &[u8],
) -> Option<Pointer<AggregatedProof>> {
    AggregatedXMSS::deserialize(bytes).map(|agg| AggregatedProof(agg).into())
}

#[cfg(all(test, target_os = "linux"))]
mod fork_safety_tests {
    use super::run_in_pool;
    use rayon::prelude::*;

    /// Number of live threads in this process (one entry per kernel task).
    fn live_thread_count() -> usize {
        std::fs::read_dir("/proc/self/task")
            .expect("read /proc/self/task")
            .count()
    }

    /// Fork-safety invariant: no rayon worker thread may outlive a
    /// `run_in_pool` call (see the section comment on `run_in_pool`). A worker
    /// left alive across a later `fork(2)` deadlocks the child, which caused
    /// the `lib_smart_rollup_node: Context (Garbage collection)` tezt hang.
    ///
    /// Because `run_in_pool` joins its workers synchronously, the thread count
    /// is back to baseline immediately on return. A pool that only *signals*
    /// termination (plain `build` + drop, or `build_scoped`, both of which tear
    /// down asynchronously) would leave workers winding down here and fail this
    /// check.
    #[test]
    fn run_in_pool_joins_all_workers_before_returning() {
        let before = live_thread_count();
        // Real parallel work forces the worker threads to actually spin up.
        let sum: u64 = run_in_pool(|| (0..1_000_000u64).into_par_iter().sum());
        assert_eq!(sum, 499_999_500_000);
        let after = live_thread_count();
        assert_eq!(
            after, before,
            "rayon workers outlived run_in_pool ({before} -> {after} threads)"
        );
    }
}
