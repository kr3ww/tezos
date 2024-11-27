use std::{
    collections::HashMap,
    future::Future,
    net::{IpAddr, Ipv4Addr, SocketAddr},
    pin::Pin,
    str::FromStr,
};

use dsn_core::{
    network::{
        http2_grpc::{
            create_fn_instance,
            pub_sub::{self, Request},
            GRPCPeer,
        },
        NetworkClient,
    },
    types::Proposal,
};
use dsn_types::{
    attested_blueprint::AttestedBlueprint,
    signature::Signature,
    topic::{HasTopic, Topic},
};
use ethers::utils::hex;
use libsecp256k1::SecretKey;
use rlp::{DecoderError, Rlp};
use sha3::{Digest, Keccak256};
use tezos_ethereum::tx_common::EthereumTransactionCommon;
use threshold_encryption::{
    decryption_share::{self, DecryptionShare},
    encrypted_payload::EncryptedPayload,
    key_shares::SecretKeyShare,
};
use tonic::transport::Endpoint;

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

pub async fn provide_decryption_share(
    proposal: &Proposal,
    secret_key_share: &SecretKeyShare,
    signing_key: &SecretKey,
) -> AttestedBlueprint {
    //sleep(Duration::from_millis(self.network_delay)).await;

    let mut decryption_shares = vec![];
    for tx in &proposal.transactions {
        if let Ok(transaction) = EthereumTransactionCommon::try_from(tx.0.as_slice()) {
            //let from = transaction.to.unwrap();
            /*if !from.eq(&H160::from_str("0x93a831bb4d09873b2dc49eccfe74dd63b16ddd7c").unwrap())
            {
                println!("not to bundler");
                return None;
            }*/

            if transaction.data.is_empty() {
                println!("empty tx data for tx {:?}", transaction);
            }
            let rlp = Rlp::new(&transaction.data);
            // println!("tx data = {:?}\n", transaction.data);
            let encrypted_payload_result: Result<EncryptedPayload, DecoderError> = rlp.as_val();
            if let Ok(encrypted_payload) = encrypted_payload_result {
                // println!("tx data parsed correctly!!!!!!\n");
                let uhw_result = encrypted_payload.ciphertext.verify_decode();
                if let Ok(uhw) = uhw_result {
                    let decryption_share = DecryptionShare::create(&uhw, &secret_key_share);
                    decryption_shares.push(decryption_share);
                    // println!("decryption share produced correctly!!!!!!\n");
                } else {
                    println!("DecryptionShare::create");
                    //return None;
                }
            } else {
                println!("not an encrypted_payload_result");
                //return None;
            }
        } else {
            println!("EthereumTransactionCommon");
            //return None;
        }
    }
    let mut content_to_sign: Vec<u8> = vec![];
    content_to_sign.extend_from_slice(&proposal.current_blueprint_number.to_le_bytes());

    // println!("computed DSHs {:?}", decryption_shares);
    // TODO: compute and sign tx_ordering
    let decryption_shares_bytes: Vec<u8> = decryption_shares
        .clone()
        .into_iter()
        .map(|share| rlp::encode(&share))
        .flat_map(|b| b.as_ref().to_vec())
        .collect();
    content_to_sign.extend_from_slice(decryption_shares_bytes.as_slice());
    let digest: [u8; 32] = Keccak256::digest(content_to_sign).into();
    let signature = Signature::create(&digest, &signing_key);
    AttestedBlueprint {
        blueprint_index: proposal.current_blueprint_number,
        decryption_key_shares: decryption_shares,
        signature,
    }
}

pub async fn generate_grpc_peer(index: usize) -> GRPCPeer {
    let mut peers = HashMap::new();
    for i in 0..8 {
        // peer 0,1,2,3,4,5,6 are the 7 keyholders and peer 7 would be the sequencer
        peers.insert(
            i,
            Endpoint::from_str(format!("http://localhost:{}", 9200 + i as u16).as_str()).unwrap(),
        );
    }

    let ip = IpAddr::V4(Ipv4Addr::LOCALHOST);
    let port = 9200 + index as u16;
    let socket_addr = SocketAddr::new(ip, port);
    let handler = create_fn_instance();
    let grpc_peer: GRPCPeer = GRPCPeer::new(index as u8, socket_addr, handler, &peers)
        .await
        .unwrap();
    let grpc_peer = grpc_peer.subscribe(&Proposal::topic(), 100).await.unwrap();
    grpc_peer
}

pub async fn start_grpc_peer_event_loop(mut grpc_peer: GRPCPeer, index: usize) {
    let share = blstrs::Scalar::from_bytes_be(
        &hex::decode(PRIVATE_KEY_SHARES[index])
            .unwrap()
            .try_into()
            .unwrap(),
    )
    .unwrap();
    let secret_key_share = SecretKeyShare::new(index as u8, share);

    loop {
        println!("waiting for recv");
        let message = grpc_peer.recv().await;
        println!("Receives {:?}", message);
        if let Ok((_peer, proposal)) = message {
            // println!("Recv {:?}!", proposal);
            let decryption_share: AttestedBlueprint =
                provide_decryption_share(&proposal, &secret_key_share, &SecretKey::default()).await;

            println!("Returning decryption share {:?}", decryption_share);
            let _ = grpc_peer.send(&7, &decryption_share).await;
        }
    }
}
