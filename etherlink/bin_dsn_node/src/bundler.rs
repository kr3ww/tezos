// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::error::Error as StdError;
use std::ffi::OsString;
use std::fs;
use std::fs::File;
use std::io::Write;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use anyhow::Result;
use futures::{stream, TryStreamExt};
use http_body_util::{BodyExt, Full, StreamBody};
use http_body_util::combinators::BoxBody;
use hyper::{Method, Request};
use hyper::body::{Bytes, Frame, Incoming};
use hyper::client::conn::http1::SendRequest;
use hyper_util::rt::TokioIo;
use nix::libc::stat;
use nix::unistd;
use serde_json::Value;
use tokio::join;
use tokio::net::TcpStream;
use tokio::sync::Mutex;
use tokio_stream::StreamExt;
use tracing::info;
use tracing_subscriber::fmt::format;
use url::Url;

use crate::{blueprint_types, json_http_rpc};
use crate::errors::Error;
use crate::server;

type Response = hyper::Response<BoxBody<Bytes, Box<dyn StdError + Send + Sync>>>;

pub async fn main(listening_addr: SocketAddr, sequencer_endpoint: Url) -> Result<()> {
    proxy_server(listening_addr, sequencer_endpoint).await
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
        .take(100); // limit to 100 retries

    tokio_retry::Retry::spawn(retry_strategy, || connect(upstream_server.clone())).await
}

async fn stream_blueprint(
    req: Request<Incoming>,
    tx: Arc<tokio::sync::broadcast::Sender<blueprint_types::WithEventsEncoding>>,
) -> Result<Response> {
    let rx = Arc::new(Mutex::new(tx.subscribe()));
    let stream = stream::unfold((), move |_| {
        let rx = rx.clone();
        async move {
            // get frame. parse it. if level is above asked level from req, then fetch from history previous values
            let frame = rx
                .lock()
                .await
                .recv()
                .await
                .map_err(|e| Box::new(e) as Box<dyn StdError + Send + Sync>);
            Some((frame.map(|f| serde_json::to_string(&f)?.into()), ()))
        }
    });

    let body = BoxBody::new(StreamBody::new(TryStreamExt::map_ok(stream, Frame::data)));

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

async fn redirect_blueprints(
    upstream_server: Arc<Url>,
    tx: Arc<tokio::sync::broadcast::Sender<blueprint_types::WithEventsEncoding>>,
) -> Result<()> {
    let sender = connect_exponential_backoff(&upstream_server).await?;

    let mut value_stream = json_http_rpc::receive_streamed_values::<
        blueprint_types::WithEventsEncoding,
    >(sender, "/evm/blueprints?from_level=0")
        .await?;
        /*.map(|v| {
            let v = v?.clone();
            Ok::<Vec<u8>, Box<dyn StdError + Send + Sync>>(
                serde_json::to_string::<blueprint_types::WithEventsEncoding>(&v)?.into_bytes(),
            )
        });*/

    while let Some(item) = value_stream.next().await {
        let tx = tx.clone();
        if let Err(_) = item {
            break;
        }
        if let Err(_) = tx.send(item.unwrap()) {
            // If sending fails, break the loop (TODO error management)
            break;
        }
    }
    Ok(())
}

async fn proxy_server(listening_addr: SocketAddr, upstream_server: Url) -> Result<()> {
    let upstream_server = Arc::new(upstream_server);

    let (tx, _) = tokio::sync::broadcast::channel::<blueprint_types::WithEventsEncoding>(100);
    let tx = Arc::new(tx);

    let _rx = Arc::new(Mutex::new(tx.subscribe()));

    let tx_clone = tx.clone();
    let app = {
        server::Router::new()
            .route("/", Method::POST, {
                let upstream_server = upstream_server.clone();
                move |req| proxy_service(req, upstream_server.clone())
            })
            .route("/evm/blueprints", Method::GET, {
                let tx = tx_clone.clone();
                move |req| stream_blueprint(req, tx.clone())
            })
            .route("/evm/smart_rollup_address", Method::GET, {
                let upstream_server = upstream_server.clone();
                move |req| proxy_service(req, upstream_server.clone())
            })
    };

    let server_handle = server::serve(listening_addr, app);

    join!(server_handle, redirect_blueprints(upstream_server, tx));

    Ok(())
}
