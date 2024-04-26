// SPDX-License-Identifier: INTERNET COMPUTER COMMUNITY SOURCE LICENSE v1.0

//! DISCLAIMER:
//!
//! Non-interactive DKG, whose implementation is the intellectual property of the DFINITY Foundation,
//! is distributed under the terms of the IC-1.0 license. You are not receiving the original Internet
//! Computer software. This is a derivative work of the code found under the
//! `https://github.com/dfinity/ic/blob/master/rs/crypto/internal/crypto_service_provider/src/threshold/ni_dkg/mod.rs`
//! directory.
//!
//! Please note:
//! - Modifications to the original software have been made.
//! - These modifications were implemented on April 29th, 2024.
//!
//! Refer to the IC-1.0 license for comprehensive details regarding your rights and obligations.
//!
//! END OF DISCLAIMER.

use std::collections::BTreeMap;

use anyhow::{format_err, Result};
use blstrs::{G2Affine, Scalar};
use ic_crypto_internal_csp::threshold::ni_dkg::specialise;
use ic_crypto_internal_seed::Seed;
use ic_crypto_internal_threshold_sig_bls12381::api::ni_dkg_errors;
use ic_crypto_internal_threshold_sig_bls12381::ni_dkg::groth20_bls12_381 as ni_dkg;
use ic_crypto_internal_threshold_sig_bls12381::ni_dkg::groth20_bls12_381::SecretKey;
use ic_crypto_internal_threshold_sig_bls12381::ni_dkg::types::CspFsEncryptionSecretKey;
use ic_crypto_internal_types::encrypt::forward_secure::{
    CspFsEncryptionPop, CspFsEncryptionPublicKey,
};
use ic_crypto_internal_types::sign::threshold_sig::ni_dkg::{CspNiDkgDealing, CspNiDkgTranscript};
use ic_crypto_internal_types::sign::threshold_sig::public_key::bls12_381::PublicKeyBytes;

use crate::error::ThresholdEncryptionError::{
    G2DeserializationFailure, PublicKeyNotOnCurve, ScalarDeserializationError,
};

mod error;

/// Client for a non-interactive distributed key generation.
///
/// Multiple parties collectively compute an asymmetric key pair
/// whose private key can be recovered with a threshold of private
/// key shares.
///
/// The process is non-interactive, meaning that there is no back-and-forth
/// exchanges between participants: they share their dealing to the other
/// participants, and once a threshold of dealings has been exchanged, and
/// compiled in a transcript they agree on, each party can derive a common public
/// key and a share of the associate private key.
///
/// In addition, a resharing protocol allows to refresh the private key
/// shares set when new participants join, or to update the threshold,
/// while keeping the existing public key. Another reason for resharing
/// is proactive security: in case shares are leaked one wants to reset
/// those keys to not compromise the security of the system.
pub trait NiDkgClient {
    type ForwardSecrecyEncryptionPublicKey;
    type ForwardSecrecyEncryptionPrivateKey;

    type ForwardSecrecyEncryptionProofOfPossession;
    type NiDkgDealing;
    type NiDkgPublicKey;
    type NiDkgPrivateKeyShare;
    type NiDkgTranscript;

    /// Randomized key generation that returns an asymmetric key pair initialized at epoch 0
    /// for a given participant identified by `node_id`.
    fn generate_dealing_encryption_key_pair(
        &self,
        node_id: u32,
    ) -> Result<(
        Self::ForwardSecrecyEncryptionPublicKey,
        Self::ForwardSecrecyEncryptionPrivateKey,
        Self::ForwardSecrecyEncryptionProofOfPossession,
    )>;

    /// Randomized dealing algorithm that given a `threshold` and a set of public keys
    /// `receiver_keys` generates a dealing for the given `epoch` and participant
    /// identified by `dealer_id`.
    fn create_dealing(
        &self,
        dealer_id: u32,
        threshold: u32,
        epoch: u32,
        receiver_keys: &BTreeMap<u32, Self::ForwardSecrecyEncryptionPublicKey>,
    ) -> Result<Self::NiDkgDealing>;

    /// Deterministic dealing verification.
    /// Arguments:
    /// * dealer_id: the index of the dealer, its identifier.
    /// * threshold: minimum number of participants required to generate a valid
    /// threshold signature or decrypt with threshold encryption.
    /// * epoch: monotonic increasing counter used to select forward secure keys.
    /// * receiver_keys: forward secure public keys of the receivers.
    /// * dealing: the dealing to be verified.
    fn verify_dealing(
        &self,
        dealer_id: u32,
        threshold: u32,
        epoch: u32,
        receiver_keys: &BTreeMap<u32, Self::ForwardSecrecyEncryptionPublicKey>,
        dealing: &Self::NiDkgDealing,
    ) -> Result<()>;

    /// Collects all valid dealings into a single record.
    /// Arguments:
    /// * threshold: minimum number of participants required to generate a valid
    /// threshold signature or decrypt with threshold encryption.
    /// * number_of_receivers: number of receivers that should have shares in each
    /// dealing.
    /// * dealings: dealing verified correct with `verify_dealing`.
    /// * dealing_threshold: number of dealings to include in the transcript.
    fn create_transcript(
        &self,
        threshold: u32,
        number_of_receivers: u32,
        dealings: BTreeMap<u32, Self::NiDkgDealing>,
        dealing_threshold: u32,
    ) -> Result<Self::NiDkgTranscript>;

    /// Returns the master public key given a valid transcript (whose dealings have
    /// been verified valid).
    fn extract_public_key(
        &self,
        transcript: &Self::NiDkgTranscript,
    ) -> Result<Self::NiDkgPublicKey>;

    /// Returns a share of the secret key derived from the transcript for `receiver_id`
    /// and verifies it correct.
    /// Arguments:
    /// * epoch: monotonic increasing counter used to select forward secure keys.
    /// * transcript: summary of the DKG protocol execution.
    /// * receiver_id: index of the current node in the list of receivers.
    fn extract_private_key(
        &self,
        epoch: u32,
        transcript: &Self::NiDkgTranscript,
        receiver_id: u32,
        fs_private_key: Self::ForwardSecrecyEncryptionPrivateKey,
    ) -> Result<Self::NiDkgPrivateKeyShare>;
}

// TODO add key resharing functionality

#[derive(Clone)]
struct NiDkgClientImpl {}

fn gen_dealing_encryption_key_pair_from_seed(
    node_id: u32,
    seed: Seed,
) -> (
    CspFsEncryptionPublicKey,
    CspFsEncryptionPop,
    CspFsEncryptionSecretKey,
) {
    let key_set = ni_dkg::create_forward_secure_key_pair(seed, node_id.to_ne_bytes().as_slice());
    let public_key = CspFsEncryptionPublicKey::Groth20_Bls12_381(key_set.public_key);
    let pop = CspFsEncryptionPop::Groth20WithPop_Bls12_381(key_set.pop);
    let key_set = CspFsEncryptionSecretKey::Groth20_Bls12_381(key_set.secret_key.clone());
    (public_key, pop, key_set)
}

impl NiDkgClient for NiDkgClientImpl {
    type ForwardSecrecyEncryptionPublicKey = CspFsEncryptionPublicKey;
    type ForwardSecrecyEncryptionPrivateKey = CspFsEncryptionSecretKey;

    type ForwardSecrecyEncryptionProofOfPossession = CspFsEncryptionPop;

    type NiDkgDealing = CspNiDkgDealing;

    // element in the G2 curve
    type NiDkgPublicKey = G2Affine;

    // scalar element
    type NiDkgPrivateKeyShare = Scalar;
    type NiDkgTranscript = CspNiDkgTranscript;

    fn generate_dealing_encryption_key_pair(
        &self,
        node_id: u32,
    ) -> Result<(
        Self::ForwardSecrecyEncryptionPublicKey,
        Self::ForwardSecrecyEncryptionPrivateKey,
        Self::ForwardSecrecyEncryptionProofOfPossession,
    )> {
        let mut rng = rand_core::OsRng;
        let seed = Seed::from_rng(&mut rng);
        let (public_key, pop, secret_key) =
            gen_dealing_encryption_key_pair_from_seed(node_id, seed);
        Ok((public_key, secret_key, pop))
    }

    fn create_dealing(
        &self,
        dealer_id: u32,
        threshold: u32,
        epoch: u32,
        receiver_keys: &BTreeMap<u32, Self::ForwardSecrecyEncryptionPublicKey>,
    ) -> Result<Self::NiDkgDealing> {
        let receiver_keys = specialise::groth20::receiver_keys(receiver_keys)
            .map_err(|(receiver_index, error)| {
                ni_dkg_errors::CspDkgCreateReshareDealingError::MalformedFsPublicKeyError {
                    receiver_index,
                    error,
                }
            })
            .map_err(|e| format_err!("{:?}", e))?;
        let mut rng = rand_core::OsRng;
        let (keygen_seed, encryption_seed) =
            { (Seed::from_rng(&mut rng), Seed::from_rng(&mut rng)) };
        let dealing = ni_dkg::create_dealing(
            keygen_seed,
            encryption_seed,
            threshold.into(),
            &receiver_keys,
            epoch.into(),
            dealer_id,
            None,
        )
        .map_err(|e| format_err!("{:?}", e))?;
        Ok(CspNiDkgDealing::Groth20_Bls12_381(dealing))
    }

    fn verify_dealing(
        &self,
        dealer_id: u32,
        threshold: u32,
        epoch: u32,
        receiver_keys: &BTreeMap<u32, Self::ForwardSecrecyEncryptionPublicKey>,
        dealing: &Self::NiDkgDealing,
    ) -> Result<()> {
        let dealing =
            specialise::groth20::dealing(dealing.clone()).map_err(|e| format_err!("{:?}", e))?;
        let receiver_keys = specialise::groth20::receiver_keys(receiver_keys)
            .map_err(|(receiver_index, error)| {
                ni_dkg_errors::CspDkgVerifyDealingError::MalformedFsPublicKeyError {
                    receiver_index,
                    error,
                }
            })
            .map_err(|e| format_err!("{:?}", e))?;
        ni_dkg::verify_dealing(
            dealer_id,
            threshold.into(),
            epoch.into(),
            &receiver_keys,
            &dealing,
        )
        .map_err(|e| format_err!("{:?}", e))
    }

    fn create_transcript(
        &self,
        threshold: u32,
        number_of_receivers: u32,
        dealings: BTreeMap<u32, Self::NiDkgDealing>,
        dealing_threshold: u32,
    ) -> Result<Self::NiDkgTranscript> {
        let dealings = specialise::groth20::dealings(dealings)
            .map_err(|(dealer_index, error)| {
                ni_dkg_errors::CspDkgCreateTranscriptError::InvalidDealingError {
                    dealer_index,
                    error,
                }
            })
            .map_err(|e| format_err!("{:?}", e))?;
        let transcript = ni_dkg::create_transcript(
            threshold.into(),
            number_of_receivers.into(),
            &dealings,
            dealing_threshold.into(),
        )
        .map_err(|e| format_err!("{:?}", e))?;
        let transcript = CspNiDkgTranscript::Groth20_Bls12_381(transcript);
        Ok(transcript)
    }

    fn extract_public_key(
        &self,
        transcript: &Self::NiDkgTranscript,
    ) -> Result<Self::NiDkgPublicKey> {
        let pk: PublicKeyBytes = transcript.try_into().map_err(|e| format_err!("{:?}", e))?;
        let pk: G2Affine = match G2Affine::from_compressed(pk.as_bytes()).into() {
            Some(pk) => Ok(pk),
            None => Err(G2DeserializationFailure),
        }?;
        let is_on_curve: bool = pk.is_on_curve().into();
        if !is_on_curve {
            Err(PublicKeyNotOnCurve.into())
        } else {
            Ok(pk)
        }
    }

    fn extract_private_key(
        &self,
        epoch: u32,
        transcript: &Self::NiDkgTranscript,
        receiver_id: u32,
        fs_private_key: Self::ForwardSecrecyEncryptionPrivateKey,
    ) -> Result<Self::NiDkgPrivateKeyShare> {
        let transcript = specialise::groth20::transcript(transcript.clone())
            .map_err(ni_dkg_errors::CspDkgLoadPrivateKeyError::MalformedTranscriptError)
            .map_err(|e| format_err!("{:?}", e))?;
        let key = match fs_private_key {
            CspFsEncryptionSecretKey::Groth20_Bls12_381(ref fs_private_key) => {
                let fs_private_key = SecretKey::deserialize(fs_private_key);
                ni_dkg::compute_threshold_signing_key(
                    &transcript,
                    receiver_id,
                    &fs_private_key,
                    epoch.into(),
                )
                .map_err(|e| format_err!("{:?}", e))
            }
        }?;
        // TODO the serialization could be improved
        let sk = serde_json::to_string(&key)?;
        let sk = serde_json::from_str::<Vec<u8>>(&sk)?;
        let mut res: [u8; 32] = [0; 32];
        res.copy_from_slice(sk.as_slice());
        match Scalar::from_bytes_be(&res).into() {
            Some(s) => Ok(s),
            None => Err(ScalarDeserializationError.into()),
        }
        // TODO check key share against transcript
    }
}

#[cfg(test)]
mod tests {
    use pairing_lib::group::prime::PrimeCurveAffine;
    use std::collections::BTreeMap;
    use std::ops::Mul;

    use blstrs::{G1Affine, Scalar};
    use ic_crypto_internal_types::sign::threshold_sig::ni_dkg::CspNiDkgDealing;

    use threshold_encryption::ciphertext::Ciphertext;
    use threshold_encryption::decryption_share::{DecryptionShare, DSH};
    use threshold_encryption::key_shares::SecretKeyShare;

    use crate::{NiDkgClient, NiDkgClientImpl};

    fn public_key_g1(verification_key_shares: Vec<(u8, G1Affine)>) -> anyhow::Result<G1Affine> {
        Ok(
            threshold_encryption::decryption_share::DecryptionShare::combine(
                &verification_key_shares,
            )?,
        )
    }

    #[test]
    fn test_dkg_with_threshold_encryption() {
        let number_of_participants: u32 = 10;
        let threshold: u32 = 4;
        let dkg_clients: Vec<NiDkgClientImpl> =
            vec![NiDkgClientImpl {}; number_of_participants as usize];

        // generate forward-secrecy keys
        let fs_keys: Vec<_> = dkg_clients
            .iter()
            .enumerate()
            .map(|(i, c)| c.generate_dealing_encryption_key_pair(i as u32).unwrap())
            .collect();

        let receiver_keys =
            BTreeMap::from_iter(fs_keys.iter().enumerate().map(|(i, k)| (i as u32, k.0)));

        // dealing phase
        let dealings: Vec<CspNiDkgDealing> = dkg_clients
            .iter()
            .enumerate()
            .map(|(i, c)| {
                c.create_dealing(i as u32, threshold, 0, &receiver_keys)
                    .unwrap()
            })
            .collect();

        let dealings =
            BTreeMap::from_iter(dealings.into_iter().enumerate().map(|(i, d)| (i as u32, d)));

        // verify dealing phase
        let () = dkg_clients.iter().enumerate().for_each(|(i, c)| {
            c.verify_dealing(
                i as u32,
                threshold,
                0,
                &receiver_keys,
                dealings.get(&(i as u32)).unwrap(),
            )
            .unwrap()
        });

        // the dealing phase verified successfully, we can now create a transcript
        // of its execution to extract the DKG master public key, and for the nodes
        // participating in the DKG extract a share of the master private key.
        let client0 = dkg_clients.get(0).unwrap();

        // the participants must agree on a single transcript
        // to do so, they post their dealings on-chain, then monitor the chain
        // for new dealings and collect them until they reach a threshold
        let transcript = client0
            .create_transcript(threshold, number_of_participants, dealings, threshold)
            .unwrap();

        let _pk = client0.extract_public_key(&transcript).unwrap();

        // each participant extracts its private key share
        let sks: Vec<Scalar> = dkg_clients
            .iter()
            .enumerate()
            .map(|(i, c)| {
                c.extract_private_key(0, &transcript, i as u32, fs_keys.get(i).unwrap().clone().1)
                    .unwrap()
            })
            .collect();

        let vks_g1: Vec<G1Affine> = sks
            .iter()
            .map(|sk| G1Affine::generator().mul(sk).into())
            .collect();

        let pk_g1 = public_key_g1(
            vks_g1
                .into_iter()
                .enumerate()
                .map(|(i, vk)| (i as u8, vk))
                .collect(),
        )
        .unwrap();

        let msg = "hello world!";
        let enc = Ciphertext::encrypt(msg.as_ref(), &pk_g1).unwrap();

        let uhw = enc.verify_decode().unwrap();
        let dsks: Vec<DSH> = sks
            .iter()
            .enumerate()
            .map(|(i, sk)| {
                let sk = SecretKeyShare::new(i as u8, *sk);
                DecryptionShare::create(&uhw, &sk)
                    .decode_unchecked()
                    .unwrap()
            })
            .collect();

        let valid_key_shares: Vec<DSH> = dsks.into_iter().take(threshold as usize).collect();
        let key = DecryptionShare::combine(valid_key_shares.as_slice()).unwrap();

        assert_eq!(enc.decrypt(&key).unwrap(), msg.as_bytes());

        let invalid_key_shares: Vec<DSH> = valid_key_shares
            .into_iter()
            .take((threshold - 1) as usize)
            .collect();
        let invalid_key = DecryptionShare::combine(invalid_key_shares.as_slice()).unwrap();

        assert!(enc.decrypt(&invalid_key).is_err());
    }
}
