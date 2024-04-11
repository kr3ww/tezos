// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::error::Error;
use std::net::SocketAddr;
use std::sync::Arc;

use anyhow::{Context, Result};
use futures::TryStreamExt;
use http_body_util::combinators::BoxBody;
use http_body_util::{BodyExt, Full, StreamBody};
use hyper::body::{Bytes, Frame};
use hyper::client::conn::http1::SendRequest;
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::Method;
use hyper_util::rt::TokioIo;
use serde_json::Value;
use tokio::net::{TcpListener, TcpStream};
use tokio_stream::StreamExt;
use tracing::info;

use crate::blueprint_types;
use crate::json_http_rpc;

type Response = hyper::Response<BoxBody<Bytes, Box<dyn Error + Send + Sync>>>;

pub async fn main(listening_addr: SocketAddr, sequencer_enpoint: url::Url) -> Result<()> {
    proxy_server(listening_addr, sequencer_enpoint).await
}

fn parse_url(url: Arc<url::Url>) -> Result<(String, u16)> {
    let host = url.host_str().context("Uri has no host")?;
    let port = url.port().context("Uri has no port")?;
    Ok((host.to_string(), port))
}

async fn connect<B>(upstream_server: Arc<url::Url>) -> Result<SendRequest<B>>
where
    B: hyper::body::Body + 'static + Send,
    B::Data: Send,
    B::Error: Into<Box<dyn Error + Send + Sync>>,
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

async fn connect_exponential_backoff<B>(upstream_server: Arc<url::Url>) -> Result<SendRequest<B>>
where
    B: hyper::body::Body + 'static + Send,
    B::Data: Send,
    B::Error: Into<Box<dyn Error + Send + Sync>>,
{
    let retry_strategy = tokio_retry::strategy::ExponentialBackoff::from_millis(10)
        .map(tokio_retry::strategy::jitter) // add jitter to delays
        .take(3); // limit to 3 retries

    tokio_retry::Retry::spawn(retry_strategy, || connect(upstream_server.clone())).await
}

async fn proxy(
    req: hyper::Request<hyper::body::Incoming>,
    upstream_server: Arc<url::Url>,
) -> Result<Response> {
    let sender = connect_exponential_backoff(upstream_server).await?;
    if req.uri().path().starts_with("/evm/blueprints") && req.method() == Method::GET {
        let value_stream = json_http_rpc::receive_streamed_values::<
            blueprint_types::WithEventsEncoding,
        >(sender, req)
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
    } else {
        let value = json_http_rpc::receive_value::<Value>(sender, req).await?;
        let body = Full::new(serde_json::to_string(&value)?.into())
            .map_err(|e| match e {})
            .boxed();

        Ok(Response::new(BoxBody::new(body)))
    }
}

async fn proxy_server(listening_addr: SocketAddr, upstream_server: url::Url) -> Result<()> {
    let listener = TcpListener::bind(listening_addr).await?;
    info!("Listening on http://{}", listening_addr);

    let upstream = Arc::new(upstream_server);

    loop {
        let (tcp, _) = listener.accept().await?;

        let io = TokioIo::new(tcp);
        let upstream = upstream.clone();
        tokio::task::spawn(async move {
            if let Err(err) = http1::Builder::new()
                .serve_connection(io, service_fn(|req| proxy(req, upstream.clone())))
                .await
            {
                info!("Error serving connection: {:?}", err);
            }
        });
    }
}
