// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use blstrs::{Bls12, G1Affine, G1Projective, Gt, Scalar};
use pairing_lib::{group::Group, MillerLoopResult, MultiMillerLoop};
use rlp::{Decodable, DecoderError, Encodable};
use std::ops::Mul;

use crate::{
    ciphertext::UHW,
    error::ThresholdEncryptionError,
    helpers::{lagrange_coeff, rlp_decode_array, G1Compressed},
    key_shares::{PublicKeyShare, SecretKeyShare},
};

pub type DSH = (u8, G1Affine);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DecryptionShare {
    authority: u8,
    share: G1Compressed,
}

impl DecryptionShare {
    pub fn create(ciphertext: &UHW, secret_key_share: &SecretKeyShare) -> Self {
        let (u_nonce, _, _) = ciphertext;
        let share = u_nonce.mul(secret_key_share.as_ref()).to_compressed();
        Self {
            share,
            authority: secret_key_share.authority,
        }
    }

    pub fn decode_unchecked(&self) -> Option<DSH> {
        G1Affine::from_compressed_unchecked(&self.share)
            .map(|g1| (self.authority, g1))
            .into()
    }

    pub fn verify_decode(
        &self,
        ciphertext: &UHW,
        public_key_share: &PublicKeyShare,
    ) -> Result<DSH, ThresholdEncryptionError> {
        let dsh: G1Affine = match G1Affine::from_compressed(&self.share).into() {
            Some(g1) => g1,
            None => {
                return Err(ThresholdEncryptionError::DecryptionShareInvalid(
                    "failed to decompress decryption share",
                ))
            }
        };

        let (_, h, w) = ciphertext.clone();
        let pk_inv = public_key_share.inv();

        let res = Bls12::multi_miller_loop(&[(pk_inv, &w.into()), (&dsh, &h.into())])
            .final_exponentiation();
        if res != Gt::identity() {
            return Err(ThresholdEncryptionError::DecryptionShareInvalid(
                "product of pairings is not 1",
            ));
        }
        Ok((self.authority, dsh))
    }

    pub fn batch_verify_decode(
        shares: &[DecryptionShare],
        ciphertexts: &[UHW],
        public_key_share: &PublicKeyShare,
    ) -> Result<Vec<DSH>, ThresholdEncryptionError> {
        todo!()
    }

    pub fn combine(shares: &[DSH]) -> Result<G1Affine, ThresholdEncryptionError> {
        // Authorities are indexed from 0, but their shares were obtained by evaluating
        // the polynomial in points j > 0, so we need to add one to all indices.
        let mut indices: Vec<Scalar> = shares
            .iter()
            .map(|(j, _)| Scalar::from((*j + 1) as u64))
            .collect();
        indices.sort_unstable();

        let points: Vec<G1Projective> = shares.iter().map(|(_, g1)| g1.into()).collect();
        let scalars: Result<Vec<Scalar>, ThresholdEncryptionError> = shares
            .iter()
            .map(|(j, _)| lagrange_coeff(&indices, Scalar::from((*j + 1) as u64)))
            .collect();
        let y = G1Projective::multi_exp(&points, &scalars?);
        Ok(y.into())
    }
}

impl Encodable for DecryptionShare {
    fn rlp_append(&self, s: &mut rlp::RlpStream) {
        s.begin_list(2)
            .append(&self.authority)
            .append_iter(self.share);
    }
}

impl Decodable for DecryptionShare {
    fn decode(rlp: &rlp::Rlp) -> Result<Self, rlp::DecoderError> {
        let mut it = rlp.iter();
        Ok(DecryptionShare {
            authority: it
                .next()
                .ok_or(DecoderError::RlpIncorrectListLen)?
                .as_val()?,
            share: rlp_decode_array(&mut it)?,
        })
    }
}

#[cfg(test)]
mod tests {
    use std::ops::Mul;

    use blstrs::{G1Affine, G2Affine, Scalar};
    use ff::Field;
    use pairing_lib::group::prime::PrimeCurveAffine;
    use rand::rngs::OsRng;

    use crate::{
        decryption_share::{DecryptionShare, DSH},
        key_shares::sss::{keygen, KeygenResult},
    };

    #[test]
    fn test_combine_decryption_shares_unverified() {
        let KeygenResult {
            master_public_key,
            public_key_shares: _,
            secret_key_shares,
            secret_key: _,
        } = keygen(7, 4, 1);

        let r = Scalar::random(&mut OsRng);
        let u_nonce = G1Affine::generator().mul(r).into();
        let y = master_public_key.mul(r).into();

        let shares: Vec<DSH> = secret_key_shares
            .iter()
            .take(4)
            .map(|sks| {
                DecryptionShare::create(
                    &(u_nonce, G2Affine::identity(), G2Affine::identity()),
                    &sks,
                )
            })
            .map(|dsh| dsh.decode_unchecked().unwrap())
            .collect();

        let res = DecryptionShare::combine(&shares).unwrap();
        assert_eq!(res, y);
    }
}
