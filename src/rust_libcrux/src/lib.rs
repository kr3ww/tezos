// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2026 Arthur Breitman
//
// SPDX-License-Identifier: MIT

//! OCaml bindings for the ML-DSA-44 signature scheme and the ML-KEM-768 key
//! encapsulation mechanism from libcrux, built into a single foreign archive.

use ocaml::Pointer;
use zeroize::Zeroize;

use libcrux_ml_kem::mlkem768::{self, MlKem768Ciphertext, MlKem768PrivateKey, MlKem768PublicKey};
use libcrux_ml_kem::{ENCAPS_SEED_SIZE, KEY_GENERATION_SEED_SIZE, SHARED_SECRET_SIZE};

use libcrux_ml_dsa::ml_dsa_44::{
    MLDSA44KeyPair, MLDSA44Signature, MLDSA44SigningKey, MLDSA44VerificationKey,
};
// This imports the multiplexing versions of these functions
use libcrux_ml_dsa::ml_dsa_44::{generate_key_pair, sign, verify};
use libcrux_ml_dsa::{KEY_GENERATION_RANDOMNESS_SIZE, SIGNING_RANDOMNESS_SIZE};

/// Verification key size for ML-DSA-44
const VERIFICATION_KEY_SIZE: usize = MLDSA44VerificationKey::len();

/// Signing key size for ML-DSA-44
const SIGNING_KEY_SIZE: usize = MLDSA44SigningKey::len();

/// Signature size for ML-DSA-44
const SIGNATURE_SIZE: usize = MLDSA44Signature::len();

/// Maximum signing context size
const MAX_CONTEXT_SIZE: usize = 255;

const EMPTY_CONTEXT: &[u8] = b"";

/// Encapsulation key size for ML-KEM-768
const ML_KEM_768_PUBLIC_KEY_SIZE: usize = MlKem768PublicKey::len();

/// Ciphertext size for ML-KEM-768
const ML_KEM_768_CIPHERTEXT_SIZE: usize = MlKem768Ciphertext::len();

/// Try to convert a byte slice to a fixed-size array.
///
/// Returns an error if the slice length does not match the expected size.
fn array_from_slice<const SIZE: usize>(bytes: &[u8], name: &str) -> Result<[u8; SIZE], String> {
    bytes
        .try_into()
        .map_err(|_| format!("Invalid {name} size: expected {SIZE}, got {}", bytes.len()))
}

/// Try to convert a byte slice to a fixed-size array.
///
/// Returns [`None`] if the slice length does not match the expected size.
fn array_from_slice_opt<const SIZE: usize>(bytes: &[u8]) -> Option<[u8; SIZE]> {
    bytes.try_into().ok()
}

/// Check that the given length is less than or equal to [`MAX_CONTEXT_SIZE`].
///
/// Returns an error otherwise.
fn check_context_len(len: usize) -> Result<(), String> {
    if len > MAX_CONTEXT_SIZE {
        return Err(format!(
            "Context too long: expected at most {MAX_CONTEXT_SIZE} bytes, got {len}"
        ));
    }
    Ok(())
}

/// An ML-DSA-44 key pair containing both signing and verification keys
#[ocaml::sig]
pub struct KeyPair(MLDSA44KeyPair);

impl Drop for KeyPair {
    fn drop(&mut self) {
        self.0.signing_key.as_ref_mut().zeroize()
    }
}

/// An ML-DSA-44 signing key
#[ocaml::sig]
pub struct SigningKey(MLDSA44SigningKey);

impl Drop for SigningKey {
    fn drop(&mut self) {
        self.0.as_ref_mut().zeroize()
    }
}

/// An ML-DSA-44 verification key
#[ocaml::sig]
pub struct VerificationKey(MLDSA44VerificationKey);

/// An ML-DSA-44 signature
#[ocaml::sig]
pub struct Signature(MLDSA44Signature);

ocaml::custom!(KeyPair);
ocaml::custom!(SigningKey);
ocaml::custom!(VerificationKey);
ocaml::custom!(Signature);

/// An ephemeral ML-KEM-768 decapsulation key. It can be explicitly destroyed
/// when a handshake ends; the finalizer also clears abandoned keys.
#[ocaml::sig]
pub struct MlKem768SecretKey(Option<MlKem768PrivateKey>);

impl MlKem768SecretKey {
    fn clear(&mut self) {
        if let Some(key) = self.0.as_mut() {
            key[0..MlKem768PrivateKey::len()].zeroize();
        }
        self.0 = None;
    }
}

impl Drop for MlKem768SecretKey {
    fn drop(&mut self) {
        self.clear();
    }
}

ocaml::custom!(MlKem768SecretKey);

/// An ML-KEM-768 shared secret, erased once copied into an OCaml value.
struct SharedSecret([u8; SHARED_SECRET_SIZE]);

impl Drop for SharedSecret {
    fn drop(&mut self) {
        self.0.zeroize();
    }
}

unsafe impl ocaml::ToValue for SharedSecret {
    fn to_value(&self, rt: &ocaml::Runtime) -> ocaml::Value {
        self.0.to_value(rt)
    }
}

/// Generate an ephemeral ML-KEM-768 key from [`KEY_GENERATION_SEED_SIZE`]
/// cryptographically random bytes.
#[ocaml::func]
#[ocaml::sig("bytes -> (ml_kem768_secret_key * bytes, string) result")]
pub fn octez_libcrux_ml_kem_768_generate(
    randomness: &[u8],
) -> Result<(Pointer<MlKem768SecretKey>, [u8; ML_KEM_768_PUBLIC_KEY_SIZE]), String> {
    let mut seed = array_from_slice::<KEY_GENERATION_SEED_SIZE>(
        randomness,
        "ML-KEM key generation randomness",
    )?;
    let (sk, pk) = mlkem768::generate_key_pair(seed).into_parts();
    seed.zeroize();
    Ok((MlKem768SecretKey(Some(sk)).into(), pk.into()))
}

/// Validate the peer's encapsulation key before encapsulating, as required by
/// FIPS 203. Randomness must contain [`ENCAPS_SEED_SIZE`] cryptographically
/// random bytes.
#[ocaml::func]
#[ocaml::sig("bytes -> bytes -> (bytes * bytes, string) result")]
pub fn octez_libcrux_ml_kem_768_encapsulate(
    public_key: &[u8],
    randomness: &[u8],
) -> Result<([u8; ML_KEM_768_CIPHERTEXT_SIZE], SharedSecret), String> {
    let pk = MlKem768PublicKey::try_from(public_key)
        .map_err(|_| "Invalid ML-KEM-768 encapsulation key length".to_string())?;
    if !mlkem768::validate_public_key(&pk) {
        return Err("Invalid ML-KEM-768 encapsulation key".to_string());
    }
    let mut seed =
        array_from_slice::<ENCAPS_SEED_SIZE>(randomness, "ML-KEM encapsulation randomness")?;
    let (ciphertext, shared_secret) = mlkem768::encapsulate(&pk, seed);
    seed.zeroize();
    Ok((ciphertext.into(), SharedSecret(shared_secret)))
}

/// Decapsulate once, preserving ML-KEM's implicit rejection for invalid
/// ciphertexts. The key is consumed even when the ciphertext length is wrong.
#[ocaml::func]
#[ocaml::sig("ml_kem768_secret_key -> bytes -> (bytes, string) result")]
pub fn octez_libcrux_ml_kem_768_decapsulate(
    mut secret_key: Pointer<MlKem768SecretKey>,
    ciphertext: &[u8],
) -> Result<SharedSecret, String> {
    let state = secret_key.as_mut();
    let key = state
        .0
        .as_ref()
        .ok_or_else(|| "ML-KEM-768 key has already been destroyed".to_string())?;
    let result = MlKem768Ciphertext::try_from(ciphertext)
        .map_err(|_| "Invalid ML-KEM-768 ciphertext length".to_string())
        .map(|ct| SharedSecret(mlkem768::decapsulate(key, &ct)));
    state.clear();
    result
}

/// Erase an ephemeral key, including on handshake cancellation.
#[ocaml::func]
#[ocaml::sig("ml_kem768_secret_key -> unit")]
pub fn octez_libcrux_ml_kem_768_destroy(mut secret_key: Pointer<MlKem768SecretKey>) {
    secret_key.as_mut().clear();
}

/// Generate a new ML-DSA-44 key pair and return pointers to each key.
///
/// Returns an error if the size of `randomness` is not [`KEY_GENERATION_RANDOMNESS_SIZE`].
///
/// # Security
///
/// `randomness` must be cryptographically secure random bytes.
#[ocaml::func]
#[ocaml::sig("bytes -> (signing_key * verification_key, string) result")]
pub fn octez_libcrux_ml_dsa_44_generate_keys(
    randomness: &[u8],
) -> Result<(Pointer<SigningKey>, Pointer<VerificationKey>), String> {
    let randomness_bytes = array_from_slice::<KEY_GENERATION_RANDOMNESS_SIZE>(
        randomness,
        "key generation randomness",
    )?;

    let key_pair = generate_key_pair(randomness_bytes);
    let signing_key = SigningKey(key_pair.signing_key).into();
    let verification_key = VerificationKey(key_pair.verification_key).into();
    Ok((signing_key, verification_key))
}

/// Generate a new ML-DSA-44 key pair and return pointers to each key.
///
/// Returns [`None`] if the size of `randomness` is not [`KEY_GENERATION_RANDOMNESS_SIZE`].
///
/// # Security
///
/// `randomness` must be cryptographically secure random bytes.
#[ocaml::func]
#[ocaml::sig("bytes -> (signing_key * verification_key) option")]
pub fn octez_libcrux_ml_dsa_44_generate_keys_opt(
    randomness: &[u8],
) -> Option<(Pointer<SigningKey>, Pointer<VerificationKey>)> {
    let randomness_bytes = array_from_slice_opt::<KEY_GENERATION_RANDOMNESS_SIZE>(randomness)?;

    let key_pair = generate_key_pair(randomness_bytes);
    let signing_key = SigningKey(key_pair.signing_key).into();
    let verification_key = VerificationKey(key_pair.verification_key).into();
    Some((signing_key, verification_key))
}

/// Generate a new ML-DSA-44 key pair.
///
/// Should only be used when a [`KeyPair`] needs to be manipulated in OCaml. If the goal is
/// to immediately obtain a signing and a verification key, prefer [`octez_libcrux_ml_dsa_44_generate_keys`]
/// or [`octez_libcrux_ml_dsa_44_generate_keys_opt`] instead as it will result in fewer calls to the FFI
/// and eliminate the need for cloning the key pair.
///
/// Returns an error if the size of `randomness` is not [`KEY_GENERATION_RANDOMNESS_SIZE`].
///
/// # Security
///
/// `randomness` must be cryptographically secure random bytes.
#[ocaml::func]
#[ocaml::sig("bytes -> (key_pair, string) result")]
pub fn octez_libcrux_ml_dsa_44_generate_key_pair(
    randomness: &[u8],
) -> Result<Pointer<KeyPair>, String> {
    let randomness_bytes = array_from_slice::<KEY_GENERATION_RANDOMNESS_SIZE>(
        randomness,
        "key generation randomness",
    )?;

    let key_pair = generate_key_pair(randomness_bytes);
    Ok(KeyPair(key_pair).into())
}

/// Extract the signing key from a key pair by cloning it.
#[ocaml::func]
#[ocaml::sig("key_pair -> signing_key")]
pub fn octez_libcrux_ml_dsa_44_key_pair_get_signing_key(
    key_pair: Pointer<KeyPair>,
) -> Pointer<SigningKey> {
    let signing_key = key_pair.as_ref().0.signing_key.clone();
    SigningKey(signing_key).into()
}

/// Extract the verification key from a key pair by cloning it.
#[ocaml::func]
#[ocaml::sig("key_pair -> verification_key")]
pub fn octez_libcrux_ml_dsa_44_key_pair_get_verification_key(
    key_pair: Pointer<KeyPair>,
) -> Pointer<VerificationKey> {
    let verification_key = key_pair.as_ref().0.verification_key.clone();
    VerificationKey(verification_key).into()
}

/// Sign a message using ML-DSA-44
///
/// Returns an error if:
/// - The size of `randomness` is not [`SIGNING_RANDOMNESS_SIZE`]
/// - The size of `context` exceeds [`MAX_CONTEXT_SIZE`]
/// - Signing fails
///
/// # Security
///
/// `randomness` must be cryptographically secure random bytes.
#[ocaml::func]
#[ocaml::sig("signing_key -> bytes -> bytes -> bytes -> (signature, string) result")]
pub fn octez_libcrux_ml_dsa_44_sign(
    signing_key: Pointer<SigningKey>,
    message: &[u8],
    context: &[u8],
    randomness: &[u8],
) -> Result<Pointer<Signature>, String> {
    let randomness_bytes =
        array_from_slice::<SIGNING_RANDOMNESS_SIZE>(randomness, "signing randomness")?;

    check_context_len(context.len())?;

    match sign(&signing_key.as_ref().0, message, context, randomness_bytes) {
        Ok(signature) => Ok(Signature(signature).into()),
        Err(e) => Err(format!("Signing failed: {e:?}")),
    }
}

/// Sign a message using ML-DSA-44 with an empty signing context
///
/// Returns [`None`] if:
/// - The size of `randomness` is not [`SIGNING_RANDOMNESS_SIZE`]
/// - Signing fails
///
/// # Security
///
/// `randomness` must be cryptographically secure random bytes.
#[ocaml::func]
#[ocaml::sig("signing_key -> bytes -> bytes -> signature option")]
pub fn octez_libcrux_ml_dsa_44_sign_opt(
    signing_key: Pointer<SigningKey>,
    message: &[u8],
    randomness: &[u8],
) -> Option<Pointer<Signature>> {
    let randomness_bytes = array_from_slice_opt::<SIGNING_RANDOMNESS_SIZE>(randomness)?;
    sign(
        &signing_key.as_ref().0,
        message,
        EMPTY_CONTEXT,
        randomness_bytes,
    )
    .ok()
    .map(|signature| Signature(signature).into())
}

/// Verify an ML-DSA-44 signature
///
/// Returns an error if:
/// - The size of `context` exceeds [`MAX_CONTEXT_SIZE`]
/// - Verification fails
#[ocaml::func]
#[ocaml::sig("verification_key -> bytes -> bytes -> signature -> (unit, string) result")]
pub fn octez_libcrux_ml_dsa_44_verify(
    verification_key: Pointer<VerificationKey>,
    message: &[u8],
    context: &[u8],
    signature: Pointer<Signature>,
) -> Result<(), String> {
    check_context_len(context.len())?;

    verify(
        &verification_key.as_ref().0,
        message,
        context,
        &signature.as_ref().0,
    )
    .map_err(|e| format!("Verification failed: {e:?}"))
}

/// Verify an ML-DSA-44 signature with an empty signing context
///
/// Returns false if:
/// - The size of `context` exceeds [`MAX_CONTEXT_SIZE`]
/// - Verification fails
#[ocaml::func]
#[ocaml::sig("verification_key -> bytes -> signature -> bool")]
pub fn octez_libcrux_ml_dsa_44_verify_b(
    verification_key: Pointer<VerificationKey>,
    message: &[u8],
    signature: Pointer<Signature>,
) -> bool {
    verify(
        &verification_key.as_ref().0,
        message,
        EMPTY_CONTEXT,
        &signature.as_ref().0,
    )
    .is_ok()
}

/// Return a new byte buffer of size [`VERIFICATION_KEY_SIZE`] containing
/// the verification key bytes.
#[ocaml::func]
#[ocaml::sig("verification_key -> bytes")]
pub fn octez_libcrux_ml_dsa_44_verification_key_to_bytes(
    verification_key: Pointer<VerificationKey>,
) -> [u8; VERIFICATION_KEY_SIZE] {
    *verification_key.as_ref().0.as_ref()
}

/// Create a new verification key from bytes.
///
/// Returns an error if the size of `bytes` is not [`VERIFICATION_KEY_SIZE`].
#[ocaml::func]
#[ocaml::sig("bytes -> (verification_key, string) result")]
pub fn octez_libcrux_ml_dsa_44_verification_key_from_bytes(
    bytes: &[u8],
) -> Result<Pointer<VerificationKey>, String> {
    let verification_key_bytes =
        array_from_slice::<VERIFICATION_KEY_SIZE>(bytes, "verification key")?;

    Ok(VerificationKey(MLDSA44VerificationKey::new(verification_key_bytes)).into())
}

/// Create a new verification key from bytes.
///
/// Returns [`None`] if the size of `bytes` is not [`VERIFICATION_KEY_SIZE`].
#[ocaml::func]
#[ocaml::sig("bytes -> verification_key option")]
pub fn octez_libcrux_ml_dsa_44_verification_key_from_bytes_opt(
    bytes: &[u8],
) -> Option<Pointer<VerificationKey>> {
    let verification_key_bytes = array_from_slice_opt::<VERIFICATION_KEY_SIZE>(bytes)?;

    Some(VerificationKey(MLDSA44VerificationKey::new(verification_key_bytes)).into())
}

/// Return a new byte buffer of size [`SIGNING_KEY_SIZE`] containing
/// the signing key bytes.
///
/// # Security
///
/// This function exposes sensitive key material. Callers are responsible for
/// securely handling the returned bytes.
#[ocaml::func]
#[ocaml::sig("signing_key -> bytes")]
pub fn octez_libcrux_ml_dsa_44_signing_key_to_bytes(
    signing_key: Pointer<SigningKey>,
) -> [u8; SIGNING_KEY_SIZE] {
    *signing_key.as_ref().0.as_ref()
}

/// Create a new signing key from bytes.
///
/// Returns an error if the size of `bytes` is not [`SIGNING_KEY_SIZE`].
#[ocaml::func]
#[ocaml::sig("bytes -> (signing_key, string) result")]
pub fn octez_libcrux_ml_dsa_44_signing_key_from_bytes(
    bytes: &[u8],
) -> Result<Pointer<SigningKey>, String> {
    let mut signing_key_bytes = array_from_slice::<SIGNING_KEY_SIZE>(bytes, "signing key")?;

    let signing_key = SigningKey(MLDSA44SigningKey::new(signing_key_bytes)).into();

    signing_key_bytes.zeroize();

    Ok(signing_key)
}

/// Create a new signing key from bytes.
///
/// Returns [`None`] if the size of `bytes` is not [`SIGNING_KEY_SIZE`].
#[ocaml::func]
#[ocaml::sig("bytes -> signing_key option")]
pub fn octez_libcrux_ml_dsa_44_signing_key_from_bytes_opt(
    bytes: &[u8],
) -> Option<Pointer<SigningKey>> {
    let mut signing_key_bytes = array_from_slice_opt::<SIGNING_KEY_SIZE>(bytes)?;

    let signing_key = SigningKey(MLDSA44SigningKey::new(signing_key_bytes)).into();

    signing_key_bytes.zeroize();

    Some(signing_key)
}

/// Return a new byte buffer of size [`SIGNATURE_SIZE`] containing
/// the signature bytes.
#[ocaml::func]
#[ocaml::sig("signature -> bytes")]
pub fn octez_libcrux_ml_dsa_44_signature_to_bytes(
    signature: Pointer<Signature>,
) -> [u8; SIGNATURE_SIZE] {
    *signature.as_ref().0.as_ref()
}

/// Create a new signature from bytes.
///
/// Returns an error if the size of `bytes` is not [`SIGNATURE_SIZE`].
#[ocaml::func]
#[ocaml::sig("bytes -> (signature, string) result")]
pub fn octez_libcrux_ml_dsa_44_signature_from_bytes(
    bytes: &[u8],
) -> Result<Pointer<Signature>, String> {
    let signature_bytes = array_from_slice::<SIGNATURE_SIZE>(bytes, "signature")?;

    Ok(Signature(MLDSA44Signature::new(signature_bytes)).into())
}

/// Create a new signature from bytes.
///
/// Returns [`None`] if the size of `bytes` is not [`SIGNATURE_SIZE`].
#[ocaml::func]
#[ocaml::sig("bytes -> signature option")]
pub fn octez_libcrux_ml_dsa_44_signature_from_bytes_opt(
    bytes: &[u8],
) -> Option<Pointer<Signature>> {
    let signature_bytes = array_from_slice_opt::<SIGNATURE_SIZE>(bytes)?;

    Some(Signature(MLDSA44Signature::new(signature_bytes)).into())
}
