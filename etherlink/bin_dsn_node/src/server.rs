// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::error::Error;
use std::future::Future;
use std::net::SocketAddr;
use std::pin::Pin;
use std::sync::Arc;

use anyhow::Result;
use http_body_util::combinators::BoxBody;
use hyper::body::{Bytes, Incoming};
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::{Method, Request, StatusCode};
use hyper_util::rt::TokioIo;
use serde_derive::{Deserialize, Serialize};
use tokio::net::TcpListener;
use tokio::sync::broadcast;
use tracing::info;
use url::Url;

type Response = hyper::Response<BoxBody<Bytes, Box<dyn Error + Send + Sync>>>;

pub(crate) struct Router {
    routes: Vec<(
        Method,
        String,
        Box<
            dyn Fn(
                    Request<Incoming>,
                )
                    -> Pin<Box<dyn Future<Output = Result<Response>> + Send + Sync + 'static>>
                + Send
                + Sync
                + 'static,
        >,
    )>,
}

impl Router {
    pub(crate) fn new() -> Self {
        Router { routes: Vec::new() }
    }

    pub(crate) fn route<F, Fut>(mut self, path: &str, method: Method, handler: F) -> Self
    where
        F: Fn(Request<Incoming>) -> Fut + Send + Sync + 'static,
        Fut: Future<Output = Result<Response>> + Send + Sync + 'static,
    {
        let service = move |req| {
            Box::pin(handler(req))
                as Pin<Box<dyn Future<Output = Result<Response>> + Send + Sync + 'static>>
        };
        self.routes
            .push((method, path.to_string(), Box::new(service)));
        self
    }

    async fn handle_request(&self, req: Request<Incoming>) -> Result<Response> {
        for (method, path, handler) in &self.routes {
            if req.method() == *method && req.uri().path() == *path {
                return handler(req).await;
            }
        }
        Ok(hyper::Response::builder()
            .status(StatusCode::NOT_FOUND)
            .body(BoxBody::default())
            .unwrap())
    }
}

/// A singleton for spawning main RPC server thread.
#[derive(Debug)]
pub struct RpcServer {
    /// RPC server configuration.
    config: RpcConfig,
    /// Shutdown receiver.
    rx_shutdown: broadcast::Receiver<Arc<dyn Error + Send+ Sync>>,
    /// Shutdown sender.
    tx_shutdown: broadcast::Sender<Arc<dyn Error + Send+ Sync>>,
}

/// RPC server configuration.
#[derive(Debug, Serialize, Deserialize)]
pub struct RpcConfig {
    host: String,
    port: u16,
    socket_addr: SocketAddr,
}

impl RpcServer {
    pub(crate) fn new(
        listening_addr: SocketAddr,
        rx_shutdown: broadcast::Receiver<Arc<dyn Error + Send + Sync>>,
        tx_shutdown: broadcast::Sender<Arc<dyn Error + Send + Sync>>,
    ) -> RpcServer {
        RpcServer {
            config: RpcConfig {
                host: listening_addr.ip().to_string(),
                port: listening_addr.port(),
                socket_addr: listening_addr,
            },
            rx_shutdown,
            tx_shutdown,
        }
    }

    pub(crate) async fn serve(self, app: Router) -> Result<()> {
        let listener = TcpListener::bind(self.config.socket_addr).await?;
        info!("Listening on http://{}", self.config.socket_addr);
        let app = Arc::new(app);
        let tx_shutdown = Arc::new(self.tx_shutdown);
        loop {
            let (tcp, _) = listener.accept().await?;
            let io = TokioIo::new(tcp);
            let app = app.clone();
            let tx_shutdown = tx_shutdown.clone();
            tokio::task::spawn(async move {
                if let Err(err) = http1::Builder::new()
                    .serve_connection(io, service_fn(|req| app.handle_request(req)))
                    .await
                {
                    // Signal shutdown
                    info!("Error serving connection: {:?}", err);
                    if let Err(_) = tx_shutdown.clone().send(Arc::new(err)) {
                        // Handle error if necessary
                    }
                }
            });
        }
    }
}
