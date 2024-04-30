extern crate dsn_integration_tests;

use dsn_integration_tests::node::RpcNode;
use ethers::{
    abi::AbiDecode,
    providers::{Middleware, ProviderError},
    types::{Bytes, H256},
};

#[tokio::test]
async fn test_bundler_proxies_only_raw_transaction_requests() {
    let mut mock = RpcNode::run("jsonrpc-mock", vec![]);
    mock.wait_till_started().await;

    let sequencer_url = mock.endpoint().to_string();

    let mut node = RpcNode::run(
        "dsn-node",
        vec!["bundler", "--sequencer-url", sequencer_url.as_str()],
    );
    node.wait_till_started().await;

    let provider = node.as_provider();

    // Bundler does not support methods other from send raw tx
    if let Err(ProviderError::JsonRpcClientError(_)) = provider.get_block_number().await {
    } else {
        panic!("Expected JSON-RPC error")
    }

    let pending_tx = provider.send_raw_transaction(Bytes::new()).await.unwrap();
    // Expected mocked value
    assert_eq!(
        pending_tx.tx_hash(),
        H256::decode_hex("0x73a5b33d17d3d1d78a5133a01870717af2f96d93cf8047de7c52ba184d2a29cf")
            .unwrap()
    );
}
