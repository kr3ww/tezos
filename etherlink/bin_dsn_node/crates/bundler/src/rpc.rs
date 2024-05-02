// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::net::SocketAddr;

use dsn_core::types;
use dsn_rpc::errors::RpcError;
use dsn_rpc::handlers::Resp;
use dsn_rpc::responses::{bad_request, bad_request2, internal_server_error};
use dsn_rpc::router::Router;
use futures::FutureExt;
use http_body_util::{BodyExt, Full};
use hyper::body::Incoming;
use hyper::{Method, Request, Response};
use jsonrpsee_types::{ErrorCode, ErrorObjectOwned, Id, ResponsePayload, TwoPointZero};
use serde::{Deserialize, Deserializer, Serialize};
use tokio::sync::broadcast;
use tracing::{error, info, warn};

use crate::client::BundlerClient;
use dsn_rpc::server::RpcServer;

// TODO: switch to json-http-server?
pub struct BundlerRpc(RpcServer<BundlerClient>);

impl BundlerRpc {
    pub fn new(
        listening_addr: SocketAddr,
        rx_shutdown: broadcast::Receiver<()>,
        client: BundlerClient,
    ) -> Self {
        Self(RpcServer::new(listening_addr, rx_shutdown, client))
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

fn router() -> Router<BundlerClient> {
    Router::builder()
        .with_route("/", Method::POST, {
            move |bundler, req| handle_http_request(bundler, req).boxed()
        })
        .build()
}

async fn handle_http_request(
    client: BundlerClient,
    req: Request<Incoming>,
) -> Result<Resp, RpcError> {
    let request_body = &req.collect().await?.to_bytes();
    info!("GOT IT");
    let Ok(json_rpc_req) = serde_json::from_slice::<types::Request>(request_body) else {
        info!("FAIL");
        return bad_request2(request_body.clone());
    };
    info!("GOTCHA");

    let req_id = json_rpc_req.id();
    let json_rpc_res = match handle_json_rpc_request(client, &json_rpc_req).await {
        Ok(res) => serde_json::to_vec(&res),
        Err(err) => serde_json::to_vec(&jsonrpc_err_response(err, req_id)),
    };
    let Ok(response_body) = json_rpc_res else {
        return internal_server_error();
    };

    let res = Full::new(response_body.into()).boxed();
    Ok(Response::new(res))
}

fn jsonrpc_err_response(
    err: ErrorObjectOwned,
    id: Id<'_>,
) -> jsonrpsee_types::Response<'static, ()> {
    jsonrpsee_types::Response {
        jsonrpc: Some(TwoPointZero),
        payload: ResponsePayload::Error(err),
        id: id.into_owned(),
    }
}

async fn handle_json_rpc_request<'a>(
    client: BundlerClient,
    req: &types::Request<'a>,
) -> Result<jsonrpsee_types::Response<'a, HexString>, ErrorObjectOwned> {
    info!("HOLA");

    match req.method_name().as_ref() {
        "eth_sendRawTransaction" => {
            info!("HEYYAAA");
            let tx = req.params().one::<HexString>()?;
            let tx_hash = client.bundle_raw_transaction(&tx.0).await.map_err(|e| {
                warn!("Bundler failed with {}", e);
                ErrorObjectOwned::from(ErrorCode::InternalError)
            })?;
            Ok(jsonrpsee_types::Response {
                jsonrpc: Some(req.version()),
                payload: ResponsePayload::success(HexString(tx_hash.to_vec())),
                id: req.id(),
            })
        }
        method => {
            warn!("Method not supported: {}", method);
            Err(ErrorObjectOwned::from(ErrorCode::MethodNotFound))
        }
    }
}

#[derive(Debug, Clone)]
pub struct HexString(pub Vec<u8>);

impl Serialize for HexString {
    fn serialize<S>(&self, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: serde::Serializer,
    {
        let hex = format!("0x{}", hex::encode(&self.0));
        serializer.serialize_str(&hex)
    }
}

impl<'de> Deserialize<'de> for HexString {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        let value: String = Deserialize::deserialize(deserializer)?;
        if let Some(hex) = value.strip_prefix("0x") {
            let bytes = hex::decode(hex).map_err(serde::de::Error::custom)?;
            Ok(Self(bytes))
        } else {
            Err(serde::de::Error::custom(
                "Hex string is missing '0x' prefix",
            ))
        }
    }
}
