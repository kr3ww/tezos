// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::collections::HashSet;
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
use ethers::types::transaction;
use ethers::types::{TransactionRequest, H160};
use ethers::utils::rlp::{Decodable, Rlp, RlpStream};
use tokio::sync::mpsc;
use tokio::sync::oneshot;
use tokio::time::Instant;
use url::Url;

use crate::error::BundlerError;

fn assert_all_elements_distinct<T: Eq + std::hash::Hash>(vec: &Vec<T>) {
    let unique_elements: HashSet<_> = vec.iter().collect();
    assert_eq!(unique_elements.len(), vec.len(), "Vector contains duplicate elements");
}


const MAX_BATCH_SIZE : usize = 70;

//#[derive(Clone)]
pub struct BundlerClient {
    client: SignerMiddleware<Provider<Http>, Wallet<SigningKey>>,
    address: H160,
    mpk: G1Affine,
    wallet: LocalWallet,
    pending_tx: mpsc::UnboundedSender<(Vec<u8>, oneshot::Sender<[u8; 32]>)>,
    enable_batch_mode: bool,
}

impl BundlerClient {
    pub fn new(
        sequencer_url: Url,
        address: H160,
        mpk: &G1Affine,
        wallet: LocalWallet,
        pending_tx: mpsc::UnboundedSender<(Vec<u8>, oneshot::Sender<[u8; 32]>)>,
        enable_batch_mode: bool,
    ) -> Self {
        let provider = Provider::new(Http::new(sequencer_url));
        let client = SignerMiddleware::new(provider, wallet.clone());
        //let pending = Arc::new(Mutex::new(vec![]));
        println!("BUNDLE MODE: {:?}", enable_batch_mode);
        Self {
            client,
            address,
            mpk: *mpk,
            wallet,
            pending_tx, //pending,
            enable_batch_mode,
        }
    }

    pub fn start_bundler_service(
        self: Arc<Self>,
        mut pending_rx: mpsc::UnboundedReceiver<(Vec<u8>, oneshot::Sender<[u8; 32]>)>,
    ) {

   
        tokio::spawn(async move {
            let mut batch: Vec<(Vec<u8>, tokio::sync::oneshot::Sender<[u8; 32]>)> = Vec::new();
            let mut interval = tokio::time::interval(Duration::from_millis(100));
            loop {
                // select with either duration ended (and then broadcast result), or push data to pending vector
                tokio::select! {
                    _ = interval.tick() => {
                        if batch.len() >= MAX_BATCH_SIZE || batch.len() == 1 {
                            println!("Batch size: {:?}", batch.len());

                            let mut unique_elements = HashSet::new();
                            let mut batch_content = Vec::new();
                            let mut remaining_batch = Vec::new();

                            let mut n = 0;
                            for (data, sender) in std::mem::take(&mut batch) {
                                if unique_elements.insert(data.clone()) {
                                    if n >= MAX_BATCH_SIZE {
                                        remaining_batch.push((data, sender));
                                        continue;
                                    }
                                    batch_content.push((data, sender));
                                    n += 1;
                                } else {
                                    remaining_batch.push((data, sender));
                                }
                            }

                            // Put unprocessed elements back into batch
                            batch.extend(remaining_batch);

                            let (a_batch, senders): (
                                Vec<Vec<u8>>,
                                Vec<oneshot::Sender<[u8; 32]>>,
                            ) = batch_content.into_iter().unzip();

                            assert_all_elements_distinct(&a_batch);

                            let self_clone = self.clone();
                            tokio::spawn(async move {
                                println!("Starting to bundle raw transactions.");
                                if let Ok(bundled_hash) = self_clone.bundle_raw_transactions(a_batch.clone()).await {
                                    for sender in senders {
                                        if sender.send(bundled_hash).is_err() {
                                            println!(
                                                "Failed to send result {:?} back through oneshot channel.",
                                                bundled_hash
                                            );
                                        }
                                    }
                                } else {
                                    println!("Failed to bundle transactions");
                                }
                            });


                        }
                    },
                    Some(transaction) = pending_rx.recv() => {
                        let tx: Vec<u8> = transaction.0.clone();
                        println!("Pushing tx: {:?}", ethers::types::Transaction::decode(&Rlp::new(&tx)));
                        batch.push(transaction);
                        /*if batch.len() >= MAX_BATCH_SIZE || batch.len() == 1 {
                            let mut unique_elements = HashSet::new();
                            let mut batch_content = Vec::new();
                            let mut remaining_batch = Vec::new();

                            let mut n = 0;
                            for (data, sender) in std::mem::take(&mut batch) {
                                if unique_elements.insert(data.clone()) {
                                    if n >= MAX_BATCH_SIZE {
                                        remaining_batch.push((data, sender));
                                        continue;
                                    }
                                    batch_content.push((data, sender));
                                    n += 1;
                                } else {
                                    remaining_batch.push((data, sender));
                                }
                            }

                            // Put unprocessed elements back into batch
                            batch.extend(remaining_batch);

                            let (a_batch, senders): (
                                Vec<Vec<u8>>,
                                Vec<oneshot::Sender<[u8; 32]>>,
                            ) = batch_content.into_iter().unzip();

                            assert_all_elements_distinct(&a_batch);

                            let self_clone = self.clone();
                            tokio::spawn(async move {
                                println!("Starting to bundle raw transactions.");
                                if let Ok(bundled_hash) = self_clone.bundle_raw_transactions(a_batch.clone()).await {
                                    for sender in senders {
                                        if sender.send(bundled_hash).is_err() {
                                            println!(
                                                "Failed to send result {:?} back through oneshot channel.",
                                                bundled_hash
                                            );
                                        }
                                    }
                                } else {
                                    println!("Failed to bundle transactions");
                                }
                            });
                        }*/

                    }
                }
            }
        });
    }

    pub async fn bundle_raw_transaction_batch_mode(
        &self,
        //pending_tx: &mut mpsc::Sender<(Vec<u8>, Arc<oneshot::Sender<[u8; 32]>>)>,
        raw_transaction: &[u8],
    ) -> Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>> {
        if self.enable_batch_mode {
            println!("HOY!");
        }
        let (sender, receiver) = oneshot::channel();

        let _ = self
            .pending_tx
            .send((raw_transaction.to_vec(), sender))
            .expect("Sending tx to queue failed");

        let res = receiver.await;
        if self.enable_batch_mode {
            println!("HEY!");
        }
        // Wait for the result
        Ok(res.expect("Batch processor dropped"))
        //let res = [0u8; 32];
        //Ok(res)
    }

    pub async fn bundle_raw_transactions(
        &self,
        raw_transaction: Vec<Vec<u8>>,
    ) -> Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>> {
        let now = Instant::now();
        // TODO: send transaction requests to the bundler runner
        // Bundler runner will make sure the encrypted transaction is applied and re-send it
        // in case there's a problem with nonce or others.

        // TODO sanity checks on tx contents?
        // let tx = ethers::types::Transaction::decode(&Rlp::new(raw_transaction))?;

        // For now we produce bundles containing only one transaction
        let encrypted_payload = threshold_encryption::encrypted_payload::EncryptedPayload::encrypt(
            raw_transaction.clone(),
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
        let res = self
            .client
            .send_raw_transaction(signed_tx_bytes.clone())
            .await?;
        let hexes: Vec<String> = raw_transaction
            .clone()
            .iter()
            .map(|e| hex::encode(e.clone()))
            .collect();
        println!(
            "got bundle {:?} encrypted payload hex {} in {:?}",
            hexes,
            hex::encode(signed_tx_bytes.clone()),
            now.elapsed()
        );

        Ok(res.tx_hash().0)
    }

    pub async fn bundle_raw_transaction_single_mode(
        &self,
        raw_transaction: &[u8],
    ) -> Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>> {
        let now = Instant::now();
        // TODO: send transaction requests to the bundler runner
        // Bundler runner will make sure the encrypted transaction is applied and re-send it
        // in case there's a problem with nonce or others.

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
            "got tx {:?} encrypted tx {:?} in {:?}",
            hex::encode(raw_transaction),
            encrypted_payload.clone(),
            now.elapsed()
        );

        Ok(res.tx_hash().0)
    }

    pub async fn run_transaction(
        &self,
        raw_transaction: &[u8],
    ) -> Result<[u8; 32], BundlerError<Provider<Http>, Wallet<SigningKey>>> {
        if self.enable_batch_mode {
            println!("HAY!");
        }
        if self.enable_batch_mode {
            println!("Batch mode enabled");
            let res = self
                .bundle_raw_transaction_batch_mode(raw_transaction)
                .await;
            println!("res={:?}", res);
            res
        } else {
            println!("Batch mode disabled");
            self.bundle_raw_transaction_single_mode(raw_transaction)
                .await
        }
    }
}
