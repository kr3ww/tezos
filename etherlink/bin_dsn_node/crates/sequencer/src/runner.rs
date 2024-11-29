// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MITxw

use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::str::FromStr;
use std::sync::Arc;
use std::{collections::HashMap, ops::Mul};

use blstrs::{G1Affine, G2Affine};
use dsn_core::network::http2_grpc::create_fn_instance;
use dsn_core::network::NetworkClient;
use dsn_core::{network::http2_grpc::GRPCPeer, types::Proposal};
use dsn_types::attested_blueprint::AttestedBlueprint;
use dsn_types::topic::HasTopic;
use ethers::types::H160;
use ethers::utils::hex;
use group::prime::PrimeCurveAffine;
use sha3::{Digest, Keccak256};
use tezos_ethereum::{rlp_helpers::FromRlpBytes, tx_common::EthereumTransactionCommon};
use threshold_encryption::{
    decryption_share::DSH, encrypted_payload::EncryptedPayload, key_shares::PublicKeyShare,
};
use tokio::sync::Mutex;
use tokio::{
    sync::{broadcast, mpsc},
    time::Instant,
};
use tonic::transport::Endpoint;
use tracing::{error, info, warn};

use crate::sequencer_blueprint::Preblock;
use crate::{config::SequencerConfig, error::SequencerError};

use tokio::time::Duration;

pub const PRIVATE_KEY_SHARES: [&'static str; 10] = [
    "0x201b17d27b5d42d7fe024ff2cd5c63d2186eb65e225f5b6abd95745d92e0a996",
    "0x33997afaed9dcef1d218ff2091d3f4e9ba8e7de68faf9e939bfc0d63c6f06ed1",
    "0x5adf82d903586665c8755177ae13fe4ba3ac5174baa22c7bbc5167bc1ec19dd0",
    "0x3aae8dbed2f46b339721eab677994a0022eee155d6e481dbb05212acae9757a4",
    "0x5fa348a4c61439eb5a9d1eab5724521a2ef825dd1820d36a09ba9d798ab4bd60",
    "0x6e7f11dcf31f348cc8f19114a231e0a216eecf57b2049ddf5a479768c75cf015",
    "0x0c0347b9707cbd179829e5b0ae3ebfa029f98e12d83d5df433b58fc078d310d4",
    "0x38ba3e85d16cad6417fe4855edad412cb277fe64be73a45e27c115c3b35a40b1",
    "0x2577ad4102b8ea29cb3f84baac58574aabd32c97985691d6c826b8b98b35a0bc",
    "0x5ed840e36e03cff8ce6beead53007c0d0cad10fe99905b14a6a307e614a85208",
];

pub async fn verify_attested_blueprint(
    attested_blueprint: &AttestedBlueprint,
    proposal: &Proposal,
    public_keyshare: PublicKeyShare, // keyholder_keyshare_map: BTreeMap<H160, PublicKeyShare>,
) -> Vec<DSH> {
    // If one of the decryption shares are invalid, the whole attested_blueprint would be considered invalid
    // returns vec![] if attested_blueprint is invalid
    if attested_blueprint.decryption_key_shares.len() != proposal.transactions.len() {
        println!("NOOOOOOO -1");
        return vec![];
    }
    let mut signed_content = vec![];
    signed_content.extend_from_slice(&attested_blueprint.blueprint_index.to_le_bytes());
    // TODO compute tx_ordering
    let decryption_shares_bytes: Vec<u8> = attested_blueprint
        .decryption_key_shares
        .clone()
        .into_iter()
        .map(|share| rlp::encode(&share))
        .flat_map(|b| b.as_ref().to_vec())
        .collect();
    signed_content.extend_from_slice(decryption_shares_bytes.as_slice());
    let digest: [u8; 32] = Keccak256::digest(signed_content).into();
    let public_key_result = attested_blueprint.signature.recover_pubkey(&digest);
    if let Ok(_public_key) = public_key_result {
        let mut dsh_list: Vec<DSH> = vec![];
        for i in 0..attested_blueprint.decryption_key_shares.len() {
            let decryption_share = &attested_blueprint.decryption_key_shares[i];
            if let Ok(transaction) =
                EthereumTransactionCommon::try_from(proposal.transactions[i].0.as_slice())
            {
                if let Ok(encrypted_payload) = EncryptedPayload::from_rlp_bytes(&transaction.data) {
                    println!("Encrypted payload decoded");
                    if let Ok(ciphertext) = encrypted_payload.ciphertext.verify_decode() {
                        println!("Ciphertex payload decoded");
                        if let Ok(dsh) =
                            decryption_share.verify_decode(&ciphertext, &public_keyshare)
                        {
                            dsh_list.push(dsh);
                        } else {
                            println!("Verify decode failed");
                            return vec![];
                        }
                    } else {
                        println!("Ciphertext decode failed");
                        return vec![];
                    }
                } else {
                    println!("Encrypted payload decode failed");
                    return vec![];
                }
            } else {
                println!("Eth transaction decode failed");
                return vec![];
            }
        }
        dsh_list
    } else {
        vec![]
    }
}

pub struct SequencerRunner {
    rx_proposal: mpsc::Receiver<Proposal>,
    tx_blueprints: broadcast::Sender<Preblock>,
    rx_shutdown: broadcast::Receiver<()>,
    _config: SequencerConfig,
    grpc_peer: Option<GRPCPeer>,
}

impl SequencerRunner {
    pub fn new(
        rx_proposal: mpsc::Receiver<Proposal>,
        tx_blueprints: broadcast::Sender<Preblock>,
        rx_shutdown: broadcast::Receiver<()>,
        _config: SequencerConfig,
    ) -> Self {
        Self {
            rx_proposal,
            tx_blueprints,
            rx_shutdown,
            _config,
            grpc_peer: None,
        }
    }

    async fn run_inner(&mut self) -> Result<(), SequencerError> {
        info!("Starting threshold encryption protocol");

        loop {
            tokio::select! {
                Some(proposal) = self.rx_proposal.recv() => {
                    println!("Received proposal for runner.rs runner inner: {proposal:?}");

                    let now = Instant::now();
                    let time_for_crypto  = Arc::new(Mutex::new(Duration::from_millis(0)));
                    // let output_proposal:Proposal = if proposal.current_blueprint_number == 1 || proposal.transactions.is_empty()
                    // {
                    //     proposal
                    // }

                    // // Tempoary fix. Should not be here
                    // else if  EthereumTransactionCommon::try_from(proposal.transactions.get(0).unwrap().0.as_slice()).unwrap().to.unwrap() != H160::from_low_u64_le(42) {
                    //     println!("Unencrypted Transaction ?????");
                    //     proposal
                    // }

                    // else {

                    let output_proposal:Preblock = {

                    let attested_blueprint_dsh_list = self.get_decryption_share(&proposal).await;

                        let attested_blueprint:Vec<AttestedBlueprint> = attested_blueprint_dsh_list.iter().map(|e| e.clone().0).collect();

                        let dshs :Vec<Vec<DSH>> = attested_blueprint_dsh_list.iter().map(|e| e.clone().1).collect();

                        println!("DSHs {:?}", dshs);
                        println!("Decryption_shares: {:?}", attested_blueprint);
                        let preblock = Preblock::new(&proposal, attested_blueprint, dshs).unwrap();

                        //  sequencer_blueprint.get_output_proposal(&proposal)
                        preblock

                };
                let time_elapsed = Instant::now() - now;

                println!("Time elapsed: {:?}", time_elapsed);
                println!("Time spent for crypto: {:?}", *time_for_crypto);

                let duration = Duration::checked_sub (Duration::from_millis(150),time_elapsed).unwrap_or_default()+*time_for_crypto.lock().await;
                tokio::time::sleep(duration).await;
                // tokio::time::sleep( Duration::checked_sub  (Duration::from_millis(150),time_elapsed).unwrap_or_default()+*time_for_crypto.lock().await).await;
                let time_elapsed = Instant::now() - now;

                println!("Time elapsed in run_inner: {:?}", time_elapsed);

                if self.tx_blueprints.send(output_proposal).is_err() {
                    warn!("Cannot broadcast blueprint: is the sequencer shutting down?")
                };

                },
                _ = self.rx_shutdown.recv() => {
                    return Ok(())
                }
            }
        }
    }

    pub async fn get_decryption_share(
        &mut self,
        proposal: &Proposal,
    ) -> Vec<(AttestedBlueprint, Vec<(u8, G1Affine)>)> {
        let public_key_shares: Vec<[u8; 48]> = vec![
            [
                175, 53, 165, 33, 169, 131, 153, 181, 110, 33, 175, 231, 86, 122, 244, 3, 76, 243,
                254, 6, 11, 172, 171, 113, 132, 226, 79, 90, 234, 11, 43, 122, 207, 9, 118, 119,
                34, 30, 251, 70, 96, 66, 115, 0, 123, 223, 131, 104,
            ],
            [
                144, 28, 7, 139, 205, 218, 102, 134, 111, 204, 119, 113, 56, 160, 92, 177, 52, 199,
                178, 86, 179, 175, 47, 167, 20, 189, 147, 10, 151, 63, 159, 182, 161, 173, 90, 192,
                18, 41, 195, 13, 254, 196, 127, 73, 18, 190, 180, 201,
            ],
            [
                184, 35, 67, 228, 250, 182, 207, 76, 70, 157, 73, 10, 2, 19, 242, 69, 210, 41, 19,
                229, 69, 16, 247, 175, 7, 114, 0, 33, 174, 197, 140, 81, 237, 173, 180, 88, 76,
                228, 15, 17, 3, 216, 252, 55, 135, 108, 171, 235,
            ],
            [
                153, 212, 100, 11, 14, 81, 199, 213, 181, 44, 128, 142, 51, 124, 121, 128, 232, 14,
                1, 115, 186, 87, 1, 132, 251, 79, 97, 193, 155, 65, 113, 88, 46, 143, 79, 122, 108,
                25, 94, 208, 27, 120, 90, 127, 99, 222, 237, 122,
            ],
            [
                178, 131, 5, 102, 16, 12, 7, 225, 185, 197, 145, 116, 111, 36, 49, 243, 247, 62,
                17, 47, 104, 106, 54, 72, 121, 254, 220, 55, 117, 222, 88, 251, 150, 136, 103, 89,
                47, 55, 104, 175, 2, 64, 239, 245, 91, 76, 65, 107,
            ],
            [
                169, 82, 150, 206, 158, 163, 147, 48, 35, 204, 67, 170, 244, 27, 219, 214, 61, 150,
                185, 131, 3, 154, 58, 7, 78, 146, 124, 227, 176, 98, 49, 154, 119, 223, 29, 10, 36,
                100, 156, 240, 203, 178, 255, 18, 197, 182, 28, 40,
            ],
            [
                134, 182, 90, 77, 189, 16, 77, 120, 53, 211, 65, 182, 0, 137, 233, 217, 36, 5, 92,
                237, 53, 110, 33, 114, 72, 78, 150, 133, 129, 15, 105, 149, 63, 39, 130, 59, 50,
                13, 98, 214, 131, 244, 66, 170, 182, 228, 29, 211,
            ],
            [
                135, 81, 96, 249, 227, 146, 21, 70, 156, 117, 142, 80, 104, 168, 213, 42, 58, 106,
                74, 183, 191, 75, 65, 154, 192, 127, 172, 160, 236, 235, 227, 93, 123, 92, 44, 70,
                45, 186, 82, 121, 21, 50, 79, 138, 174, 76, 251, 107,
            ],
            [
                178, 209, 230, 205, 93, 41, 107, 99, 158, 232, 162, 214, 164, 84, 83, 105, 3, 36,
                111, 169, 17, 233, 19, 183, 223, 42, 214, 226, 66, 83, 201, 22, 20, 115, 22, 62,
                225, 110, 58, 2, 218, 67, 214, 18, 232, 0, 143, 251,
            ],
            [
                177, 41, 47, 46, 249, 103, 166, 41, 95, 157, 13, 211, 102, 63, 145, 78, 73, 42,
                182, 149, 81, 212, 241, 93, 67, 208, 178, 68, 216, 61, 229, 172, 195, 8, 26, 2, 29,
                49, 53, 69, 189, 209, 54, 81, 101, 124, 34, 77,
            ],
        ];

        println!("function get_decryption_share");

        if let Some(peer) = &mut self.grpc_peer {
            peer.broadcast(proposal).await.unwrap();
            println!("broadcasting blueprint proposal: {:?}", proposal);

            let mut attested_blueprints: Vec<(AttestedBlueprint, Vec<(u8, G1Affine)>)> = Vec::new();

            while attested_blueprints.len() < 7 {
                match peer.recv::<AttestedBlueprint>().await {
                    Ok((peer_id, attested_blueprint)) => {
                        println!("Receive attested blueprint");

                        let share_g1 =
                            G1Affine::from_compressed(&public_key_shares[peer_id as usize])
                                .unwrap();

                        let share = blstrs::Scalar::from_bytes_be(
                            &hex::decode(PRIVATE_KEY_SHARES[peer_id as usize])
                                .unwrap()
                                .try_into()
                                .unwrap(),
                        )
                        .unwrap();

                        let share_g2 = G2Affine::generator().mul(share);

                        let dsh_list = verify_attested_blueprint(
                            &attested_blueprint,
                            &proposal,
                            PublicKeyShare::new(peer_id, share_g1, share_g2.into()),
                        )
                        .await;

                        attested_blueprints.push((attested_blueprint, dsh_list));
                    }
                    Err(e) => {
                        println!("Error: {}", e);
                        return vec![];
                    }
                }
            }

            attested_blueprints
        } else {
            println!("SCHEISSSE");
            vec![]
        }
    }

    pub async fn initialize_grpc_peer(&mut self) {
        let mut peers = HashMap::new();
        for i in 0..8 {
            // peer 0,1,2,3,4,5,6 are the 7 keyholders and peer 7 would be the sequencer
            peers.insert(
                i,
                Endpoint::from_str(format!("http://localhost:{}", 9200 + i as u16).as_str())
                    .unwrap(),
            );
        }

        let ip = IpAddr::V4(Ipv4Addr::LOCALHOST);
        let port = 9200 + 7 as u16;
        let socket_addr = SocketAddr::new(ip, port);
        let handler = create_fn_instance();
        let grpc_peer: GRPCPeer = GRPCPeer::new(7_u8, socket_addr, handler, &peers)
            .await
            .unwrap();

        let grpc_peer = grpc_peer
            .subscribe(&AttestedBlueprint::topic(), 10)
            .await
            .unwrap();

        self.grpc_peer = Some(grpc_peer);
    }

    pub async fn run(&mut self) -> Result<(), ()> {
        println!("RUN!");
        self.initialize_grpc_peer().await;
        println!("initialize_grpc_peer");
        assert!(!self.grpc_peer.is_none());
        println!("!self.grpc_peer.is_none()");
        match self.run_inner().await {
            Err(err) => {
                error!("Protocol runner failed with {}", err);
                Err(())
            }
            Ok(()) => {
                info!("Protocol runner terminated");
                Ok(())
            }
        }
    }
}
