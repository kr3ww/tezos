extern crate dsn_integration_tests;

use chrono::DateTime;
use dsn_core::{
    hex_string::HexString,
    types::{BlockHash, DelayedTransactionHash, Proposal, Transaction},
};
use dsn_integration_tests::node::RpcNode;
use dsn_sequencer::sequencer_blueprint::SequencerBlueprint;
use dsn_types::signature::Signature;
use futures_util::StreamExt;

fn dummy_proposal() -> Proposal {
    Proposal {
        transactions: vec![
            Transaction(vec![1u8; 1]),
            Transaction(vec![2u8; 2]),
            Transaction(vec![3u8; 3]),
        ],
        delayed_transaction_hashes: vec![
            DelayedTransactionHash([4u8; 32]),
            DelayedTransactionHash([5u8; 32]),
            DelayedTransactionHash([6u8; 32]),
        ],
        current_blueprint_number: 1,
        timestamp: DateTime::from_timestamp_millis(1000000000000).unwrap(),
        previous_block_hash: BlockHash(HexString(vec![])),
    }
}

#[tokio::test]
async fn test_sequencer_accepts_proposals_and_returns_blueprints() {
    let mut node = RpcNode::run("dsn-node", vec!["sequencer", "--preblock-time", "1000"]);
    node.wait_till_started().await;

    let client = reqwest::Client::new();

    // Subscribe to blueprint
    let blueprint_stream = client
        .get(node.endpoint().join("monitor/preblocks").unwrap())
        .send()
        .await
        .unwrap();
    assert!(blueprint_stream.status().is_success());

    // Send proposal
    let proposal = dummy_proposal();
    let res = client
        .post(node.endpoint().join("proposal").unwrap())
        .json(&proposal)
        .send()
        .await
        .unwrap();
    assert!(res.status().is_success());

    let mut stream = blueprint_stream.bytes_stream();
    let frame = stream.next().await.unwrap().unwrap();

    let blueprint: SequencerBlueprint = serde_json::from_slice(&frame).unwrap();
    assert_eq!(
        SequencerBlueprint {
            signatures: vec![Signature([1; 65])],
            bundle_content_bytes: vec![vec![1, 2, 3], vec![4, 5, 6], vec![7, 8, 9]],
            delayed_transaction_hashes: vec![DelayedTransactionHash([1; 32])],
            decrypted_transactions: vec![]
        },
        blueprint
    );
}
