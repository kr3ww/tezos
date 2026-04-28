// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! OCaml bindings to the leanMultisig library: XMSS hash-based signatures.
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
    F, MESSAGE_LEN_FE, XmssPublicKey, XmssSecretKey, XmssSignature, xmss_key_gen, xmss_sign,
    xmss_verify,
};
use ocaml::Pointer;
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

ocaml::custom!(SecretKey);
ocaml::custom!(PublicKey);
ocaml::custom!(Signature);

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
    let (sk, pk) = xmss_key_gen(seed, slot_start, slot_end)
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
    let (sk, pk) = xmss_key_gen(seed, slot_start, slot_end).ok()?;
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

/// Verify an XMSS signature against `pk`, `message`, and `slot`. Returns
/// `Ok ()` on a valid signature; `Err _` on a bad input or an invalid
/// signature.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes -> int32 -> signature -> (unit, string) result")]
pub fn octez_lean_multisig_verify(
    pk: Pointer<PublicKey>,
    message: &[u8],
    slot: i32,
    sig: Pointer<Signature>,
) -> Result<(), String> {
    let msg = decode_message(message)?;
    if slot < 0 {
        return Err(format!("Invalid slot: {slot} must be non-negative"));
    }
    xmss_verify(&pk.as_ref().0, &msg, &sig.as_ref().0, slot as u32)
        .map_err(|e| format!("Verification failed: {e:?}"))
}

/// Same as [`octez_lean_multisig_verify`] but collapses every failure
/// (bad inputs and invalid signatures alike) into `false`.
#[ocaml::func]
#[ocaml::sig("public_key -> bytes -> int32 -> signature -> bool")]
pub fn octez_lean_multisig_verify_b(
    pk: Pointer<PublicKey>,
    message: &[u8],
    slot: i32,
    sig: Pointer<Signature>,
) -> bool {
    if slot < 0 {
        return false;
    }
    match decode_message(message) {
        Err(_) => false,
        Ok(msg) => xmss_verify(&pk.as_ref().0, &msg, &sig.as_ref().0, slot as u32).is_ok(),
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
    let (inner, _pk) = xmss_key_gen(seed, slot_start, slot_end)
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
    let (inner, _pk) = xmss_key_gen(seed, slot_start, slot_end).ok()?;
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

/// Serialise an XMSS signature into its canonical 2322-byte representation.
#[ocaml::func]
#[ocaml::sig("signature -> bytes")]
pub fn octez_lean_multisig_signature_to_bytes(
    sig: Pointer<Signature>,
) -> [u8; SIGNATURE_BYTES_LEN] {
    encoding::signature_to_bytes(&sig.as_ref().0)
}

/// Deserialise an XMSS signature from canonical 2322 bytes. Inputs
/// whose integer is `>= P^599` are rejected as non-canonical rather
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
