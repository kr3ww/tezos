// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::error::Error as StdError;
use std::net::SocketAddr;
use std::sync::Arc;

use anyhow::Result;
use futures::TryStreamExt;
use http_body_util::combinators::BoxBody;
use http_body_util::{BodyExt, Full, StreamBody};
use hyper::body::{Bytes, Frame, Incoming};
use hyper::client::conn::http1::SendRequest;
use hyper::{Method, Request};
use hyper_util::rt::TokioIo;
use serde_json::Value;
use tokio::net::TcpStream;
use tokio::sync::broadcast;
use tokio_stream::StreamExt;
use tracing::info;
use url::Url;

use crate::errors::Error;
use crate::server;
use crate::server::RpcServer;
use crate::{blueprint_types, json_http_rpc};

type Response = hyper::Response<BoxBody<Bytes, Box<dyn StdError + Send + Sync>>>;

pub async fn main(
    listening_addr: SocketAddr,
    sequencer_endpoint: Url,
    rx_shutdown: broadcast::Receiver<Arc<dyn StdError + Send+ Sync>>,
    tx_shutdown: broadcast::Sender<Arc<dyn StdError + Send+ Sync>>,
) -> Result<()> {
    proxy_server(listening_addr, sequencer_endpoint, rx_shutdown, tx_shutdown).await
}

fn parse_url(url: Url) -> Result<(String, u16)> {
    let host = url.host_str().ok_or(Error::UriHostMissing)?;
    let port = url.port().ok_or(Error::UriPortMissing)?;
    Ok((host.to_string(), port))
}

async fn connect<B>(upstream_server: Url) -> Result<SendRequest<B>>
where
    B: hyper::body::Body + 'static + Send,
    B::Data: Send,
    B::Error: Into<Box<dyn StdError + Send + Sync>>,
{
    let stream = TcpStream::connect(parse_url(upstream_server)?).await?;
    let io = TokioIo::new(stream);

    let (sender, conn) = hyper::client::conn::http1::handshake(io).await?;
    tokio::task::spawn(async move {
        if let Err(err) = conn.await {
            info!("Connection failed: {:?}", err);
        }
    });
    Ok(sender)
}

async fn connect_exponential_backoff<B>(upstream_server: &Url) -> Result<SendRequest<B>>
where
    B: hyper::body::Body + 'static + Send,
    B::Data: Send,
    B::Error: Into<Box<dyn StdError + Send + Sync>>,
{
    let retry_strategy = tokio_retry::strategy::ExponentialBackoff::from_millis(10)
        .map(tokio_retry::strategy::jitter) // add jitter to delays
        .take(3); // limit to 3 retries

    tokio_retry::Retry::spawn(retry_strategy, || connect(upstream_server.clone())).await
}

async fn stream_blueprint(req: Request<Incoming>, upstream_server: Arc<Url>) -> Result<Response> {
    let sender = connect_exponential_backoff(&upstream_server).await?;
    let value_stream =
        json_http_rpc::receive_streamed_values::<blueprint_types::WithEventsEncoding>(sender, req)
            .await?
            .map(|v| {
                Ok(
                    serde_json::to_string::<blueprint_types::WithEventsEncoding>(&v?)?
                        .into_bytes()
                        .into(),
                )
            });

    let body = BoxBody::new(StreamBody::new(TryStreamExt::map_ok(
        value_stream,
        Frame::data,
    )));

    Ok(hyper::Response::builder().body(body)?)
}

async fn proxy_service(req: Request<Incoming>, upstream_server: Arc<Url>) -> Result<Response> {
    let sender = connect_exponential_backoff(&upstream_server).await?;
    let value = json_http_rpc::receive_value::<Value>(sender, req).await?;
    let body = Full::new(serde_json::to_string(&value)?.into())
        .map_err(|e| match e {})
        .boxed();

    Ok(Response::new(BoxBody::new(body)))
}

async fn proxy_server(
    listening_addr: SocketAddr,
    upstream_server: Url,
    rx_shutdown: broadcast::Receiver<Arc<dyn StdError + Send+ Sync>>,
    tx_shutdown: broadcast::Sender<Arc<dyn StdError + Send+ Sync>>,
) -> Result<()> {
    let upstream_server = Arc::new(upstream_server);
    let app = {
        server::Router::new()
            .route("/", Method::POST, {
                let upstream_server = upstream_server.clone();
                move |req| proxy_service(req, upstream_server.clone())
            })
            .route("/evm/blueprints", Method::GET, {
                let upstream_server = upstream_server.clone();
                move |req| stream_blueprint(req, upstream_server.clone())
            })
            .route("/evm/smart_rollup_address", Method::GET, {
                move |req| proxy_service(req, upstream_server.clone())
            })
    };

    let server = RpcServer::new(listening_addr, rx_shutdown, tx_shutdown);

    Ok(server.serve(app).await?)
}
