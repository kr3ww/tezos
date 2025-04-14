// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use rand::rngs::OsRng;
use rand::TryRngCore;
use sodiumoxide::crypto::secretbox;
use tezos_crypto_rs::hash;

const ROUNDS: u32 = 32_768;
const SALT_LEN: usize = 8;

pub fn pbkdf2(password: impl AsRef<[u8]>, salt: impl AsRef<[u8]>) -> [u8; secretbox::KEYBYTES] {
    let mut buf = [0u8; secretbox::KEYBYTES];
    pbkdf2::pbkdf2::<hmac::Hmac<sha2::Sha512>>(password.as_ref(), salt.as_ref(), ROUNDS, &mut buf)
        .expect("HMAC can be initialized with any key length");
    buf
}

pub fn generate_salt() -> [u8; SALT_LEN] {
    let mut salt = [0u8; SALT_LEN];
    OsRng
        .try_fill_bytes(&mut salt)
        .expect("getting random bytes");
    salt
}

pub fn encrypt(
    password: impl AsRef<[u8]>,
    sk: hash::SecretKeyEd25519,
) -> hash::EncryptedSecretKeyEd25519 {
    let sk: Vec<u8> = sk.into();
    let salt = generate_salt();
    let key = secretbox::Key(pbkdf2(password, salt));
    let nonce = secretbox::Nonce([0u8; secretbox::NONCEBYTES]);
    let ciphertext = secretbox::seal(&sk, &nonce, &key);
    let esk = [&salt[..], &ciphertext[..]].concat();
    esk.try_into().expect("should be 56 bytes")
}

pub fn decrypt(
    password: impl AsRef<[u8]>,
    esk: hash::EncryptedSecretKeyEd25519,
) -> Option<hash::SecretKeyEd25519> {
    let esk: &[u8] = esk.as_ref();
    let salt: [u8; SALT_LEN] = esk[0..SALT_LEN].try_into().expect("8 bytes salt prefix");
    let ciphertext = &esk[SALT_LEN..];
    let key = secretbox::Key(pbkdf2(password, salt));
    let nonce = secretbox::Nonce([0u8; secretbox::NONCEBYTES]);
    let sk = secretbox::open(ciphertext, &nonce, &key).ok()?;
    Some(sk.try_into().unwrap())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_crypto_rs::hash::HashTrait;

    #[test]
    fn encrypt_edsk() {
        let sk = hash::SecretKeyEd25519::from_b58check(
            "edsk2qWwwqoVa2XCiXeaihYVg6BfLcicR1TwC6vf63dCDYPh3qjR2g",
        )
        .expect("Derivation success");
        let password = b"password";
        let _esk = encrypt(password, sk);
        // assert_eq!(
        //     esk.to_b58check(),
        //     "edesk1RGTeWUDm2L67KEqa87DZNrfeVaQFVUeYKDwQjKQiXifBy1pzLLMPHfa7rdBnx5fHQdZ5Ds2uch127vFHr2"
        // );
    }

    #[test]
    fn decrypt_edsk() {
        let esk = hash::EncryptedSecretKeyEd25519::from_b58check("edesk1RGTeWUDm2L67KEqa87DZNrfeVaQFVUeYKDwQjKQiXifBy1pzLLMPHfa7rdBnx5fHQdZ5Ds2uch127vFHr2")
        .expect("Derivation success");
        let password = "password".as_bytes();
        let sk = decrypt(password, esk).expect("decrypted successfully");
        assert_eq!(
            sk.to_b58check(),
            "edsk2qWwwqoVa2XCiXeaihYVg6BfLcicR1TwC6vf63dCDYPh3qjR2g"
        );
    }
}
