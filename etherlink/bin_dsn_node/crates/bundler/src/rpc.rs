// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::net::SocketAddr;
use std::sync::Arc;

use dsn_core::hex_string::{HexString, HexString2};
use dsn_rpc::errors::RpcError;
use dsn_rpc::handlers::Resp;
use dsn_rpc::jsonrpc::{handle_jsonrpc_request, JsonRpcRequest};
use dsn_rpc::router::Router;
use ethers::utils::rlp::{Decodable, Rlp};
use futures::FutureExt;
use hyper::body::Incoming;
use hyper::{Method, Request};
use jsonrpsee_types::{ErrorCode, ErrorObjectOwned};
use tokio::sync::broadcast;
use tracing::{error, info, warn};

use crate::client::BundlerClient;
use dsn_rpc::server::RpcServer;

// pub struct BundlerRpc(RpcServer<BundlerClient>);

pub struct BundlerRpc(RpcServer<Arc<BundlerClient>>);

impl BundlerRpc {
    pub fn new(
        listening_addr: SocketAddr,
        rx_shutdown: broadcast::Receiver<()>,
        client: Arc<BundlerClient>, // Accept Arc<BundlerClient>
    ) -> Self {
        Self(RpcServer::new(listening_addr, rx_shutdown, client)) // Pass Arc<BundlerClient> to RpcServer
    }

    pub async fn run(&mut self) -> Result<(), ()> {
        match self.0.serve(router()).await {
            Err(err) => {
                error!("RPC server failed with {}", err);
                Err(())
            }
            Ok(()) => {
                info!("RPC server terminated");
                Ok(())
            }
        }
    }
}

fn router() -> Router<Arc<BundlerClient>> {
    Router::builder()
        .with_route("/", Method::POST, move |client: Arc<BundlerClient>, req| {
            handle_http_post_request(client, req).boxed() // Pass Arc<BundlerClient> to handler
        })
        .build()
}

async fn handle_http_post_request(
    client: Arc<BundlerClient>, // Accept Arc<BundlerClient>
    req: Request<Incoming>,
) -> Result<Resp, RpcError> {
    handle_jsonrpc_request(req, move |jsonrpc_req| {
        handle_eth_jsonrpc_request(Arc::clone(&client), jsonrpc_req).boxed() // Clone Arc for async move
    })
    .await
}

async fn handle_eth_jsonrpc_request(
    client: Arc<BundlerClient>, // Accept Arc<BundlerClient>
    req: JsonRpcRequest,
) -> Result<HexString, ErrorObjectOwned> {
    match req.method.as_str() {
        "eth_sendRawTransaction" => {
            let tx = req.params().one::<HexString>()?;
            println!(
                "Sending tx: {:?}",
                ethers::types::Transaction::decode(&Rlp::new(&tx.0))
            );
            //let tx = ethers::types::Transaction::decode(&Rlp::new(&tx.0)).unwrap();
            let _tx_hash = client.run_transaction(&tx.0).await.map_err(|e| {
                warn!("Bundler failed with {}", e);
                ErrorObjectOwned::from(ErrorCode::InternalError)
            })?;
            // Create a transaction from the raw bytes
            let transaction = ethers::types::Transaction::decode(&Rlp::new(&tx.0)).unwrap();

            // Compute the transaction hash
            let tx_hash: ethers::types::H256 = transaction.hash();
            println!("About to return {}, {:?}", hex::encode(tx_hash), HexString2(tx_hash.0.to_vec()));
            Ok(HexString(tx_hash.0.to_vec()))
        }
        method => {
            warn!("Method not supported: {}", method);
            Err(ErrorObjectOwned::from(ErrorCode::MethodNotFound))
        }
    }
}
