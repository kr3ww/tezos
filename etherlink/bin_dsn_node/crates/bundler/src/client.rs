// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use blstrs::G1Affine;
use ethers::core::k256::ecdsa::SigningKey;
use ethers::middleware::SignerMiddleware;
use ethers::prelude::Http;
use ethers::prelude::Wallet;
use ethers::providers::{Middleware, Provider};
use ethers::signers::LocalWallet;
use ethers::signers::Signer;
use ethers::types::{TransactionRequest, H160};
use ethers::utils::rlp::{Decodable, Rlp, RlpStream};
use tokio::time::Instant;
use url::Url;

use crate::error::BundlerError;

#[derive(Clone)]
pub struct BundlerClient {
    client: SignerMiddleware<Provider<Http>, Wallet<SigningKey>>,
    address: H160,
    mpk: G1Affine,
    wallet: LocalWallet,
}

impl BundlerClient {
    pub fn new(sequencer_url: Url, address: H160, mpk: &G1Affine, wallet: LocalWallet) -> Self {
        let provider = Provider::new(Http::new(sequencer_url));
        let client = SignerMiddleware::new(provider, wallet.clone());
        Self {
            client,
            address,
            mpk: *mpk,
            wallet,
        }
    }

    pub async fn bundle_raw_transaction(
        &self,
        raw_transaction: &[u8],
    ) -> Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>> {
        let now = Instant::now();
        // TODO: send transaction requests to the bundler runner
        // Bundler runner will make sure the encrypted transaction is applied and re-send it
        // in case there's a problem with nonce or others.

        println!("got tx {:?}", raw_transaction);
        // TODO sanity checks on tx contents?
        let tx = ethers::types::Transaction::decode(&Rlp::new(raw_transaction))?;

        // For now we produce bundles containing only one transaction
        let encrypted_payload = threshold_encryption::encrypted_payload::EncryptedPayload::encrypt(
            [raw_transaction],
            &self.mpk,
        )?;

        let mut stream = RlpStream::new();
        stream.append(&encrypted_payload);
        let encoded: Vec<u8> = stream.out().to_vec();

        let tx = TransactionRequest::new()
            .chain_id(1337) // (Ethereum local test network id 0x1337) TODO make chain id configurable in CLI
            .to(self.address) // TODO not sure what to set
            .from(self.address)
            .data(encoded)
            .gas_price(1_000_000_000u64) // Set the gas price in wei (1 Gwei)
            .gas(tx.gas + 20_000_000); // cover bad bundle (conservative estimate)

        let tx_sig = self.wallet.sign_transaction(&tx.clone().into()).await?;

        let signed_tx_bytes = tx.rlp_signed(&tx_sig);

        // TODO do we need to prepend tx by EIP tx format?
        //const EIP1559_TX_ID: u8 = 2;
        //signed_tx_bytes.insert(0, EIP1559_TX_ID);
        //println!("encrypted tx {:?} in {:?} secs", signed_tx_bytes.clone(), now.elapsed());
        let res = self.client.send_raw_transaction(signed_tx_bytes).await?;
        println!(
            "encrypted tx {:?} in {:?}",
            encrypted_payload.clone(),
            now.elapsed()
        );

        Ok(res.tx_hash().0)
    }
}
