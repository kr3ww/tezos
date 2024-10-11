// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::sync::Arc;
use std::time::Duration;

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
use futures::lock::Mutex;
use tokio::sync::oneshot;
use tokio::time::interval;
use tokio::time::Instant;
use url::Url;

use crate::error::BundlerError;

#[derive(Clone)]
pub struct BundlerClient {
    client: SignerMiddleware<Provider<Http>, Wallet<SigningKey>>,
    address: H160,
    mpk: G1Affine,
    wallet: LocalWallet,
    pending: Arc<
        Mutex<
            Vec<(
                Vec<u8>,
                oneshot::Sender<Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>>>,
            )>,
        >,
    >,
}

impl BundlerClient {
    pub fn new(sequencer_url: Url, address: H160, mpk: &G1Affine, wallet: LocalWallet) -> Self {
        let provider = Provider::new(Http::new(sequencer_url));
        let client = SignerMiddleware::new(provider, wallet.clone());
        let pending = Arc::new(Mutex::new(vec![]));

        Self {
            client,
            address,
            mpk: *mpk,
            wallet,
            pending,
        }
    }

    pub fn start_bundler_service(self: Arc<Self>) {
        let pending_clone = Arc::clone(&self.pending);

        tokio::spawn(async move {
            loop {
                tokio::time::sleep(Duration::from_millis(1000)).await;

                let batch = {
                    let mut pending_lock = pending_clone.lock().await;
                    if pending_lock.is_empty() {
                        println!("Empty batch");
                        continue;
                    }
                    let batch = std::mem::take(&mut *pending_lock);
                    std::mem::drop(pending_lock);
                    batch
                };

                println!("Batch size: {:?}", batch.len());

                if !batch.is_empty() {
                    let (a_batch, senders): (
                        Vec<Vec<u8>>,
                        Vec<
                            oneshot::Sender<
                                Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>>,
                            >,
                        >,
                    ) = batch.into_iter().unzip();

                    // Use the cloned `Arc<Self>` inside the async task
                    let results = self.bundle_raw_transactions(a_batch).await;

                    for (hash, sender) in results.into_iter().zip(senders) {
                        let _ = sender.send(Ok(hash));
                    }
                }
            }
        });
    }

    pub async fn bundle_raw_transaction_batch_mode(
        &self,
        raw_transaction: &[u8],
    ) -> Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>> {
        let (sender, receiver) = oneshot::channel();

        {
            let mut pending_lock = self.pending.lock().await;

            println!("List_len before push: {:?}", pending_lock.len());
            pending_lock.push((raw_transaction.to_vec(), sender));
            println!("List_len after push: {:?}", pending_lock.len());
            std::mem::drop(pending_lock);
        }

        // Wait for the result
        receiver.await.expect("Batch processor dropped")
    }

    pub async fn bundle_raw_transactions(
        &self,
        raw_transaction: Vec<Vec<u8>>,
    ) -> Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>> {
        let now = Instant::now();
        // TODO: send transaction requests to the bundler runner
        // Bundler runner will make sure the encrypted transaction is applied and re-send it
        // in case there's a problem with nonce or others.

        println!("got tx {:?}", raw_transaction);
        // TODO sanity checks on tx contents?
        // let tx = ethers::types::Transaction::decode(&Rlp::new(raw_transaction))?;

        // For now we produce bundles containing only one transaction
        let encrypted_payload = threshold_encryption::encrypted_payload::EncryptedPayload::encrypt(
            raw_transaction,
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
            .gas(20_000_000); // cover bad bundle (conservative estimate)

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
