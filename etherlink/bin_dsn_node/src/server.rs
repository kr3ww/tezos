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
use tokio::net::TcpListener;
use tracing::info;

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

pub(crate) async fn serve(listening_addr: SocketAddr, app: Router) -> Result<()> {
    let listener = TcpListener::bind(listening_addr).await?;
    info!("Listening on http://{}", listening_addr);
    let app = Arc::new(app);
    loop {
        let (tcp, _) = listener.accept().await?;
        let io = TokioIo::new(tcp);
        let app = app.clone();
        tokio::task::spawn(async move {
            if let Err(err) = http1::Builder::new()
                .serve_connection(io, service_fn(|req| app.handle_request(req)))
                .await
            {
                info!("Error serving connection: {:?}", err);
            }
        });
    }
}
