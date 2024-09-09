// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use ethers::{
    middleware::signer::SignerMiddlewareError,
    prelude::{Middleware, Signer},
    providers::ProviderError,
    signers::WalletError,
    utils::rlp::DecoderError,
};
use threshold_encryption::error::ThresholdEncryptionError;

#[derive(Debug, thiserror::Error)]
pub enum BundlerError<M: Middleware, S: Signer> {
    #[error("Http provider error: {0}")]
    Provider(#[from] ProviderError),
    #[error("Decoder error: {0}")]
    Decoder(#[from] DecoderError),
    #[error("Threshold encryption error: {0}")]
    ThresholdEncryption(#[from] ThresholdEncryptionError),
    #[error("Wallet error: {0}")]
    Wallet(#[from] WalletError),
    #[error("Signer middleware error: {0}")]
    SignerMiddleware(#[from] SignerMiddlewareError<M, S>),
}
