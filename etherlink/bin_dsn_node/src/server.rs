// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::error::Error;
use std::fs;
use std::fs::File;
use std::future::Future;
use std::io::Write;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::Arc;

use anyhow::Result;
use http_body_util::combinators::BoxBody;
use hyper::{Method, Request, StatusCode};
use hyper::body::{Bytes, Incoming};
use hyper::server::conn::http1;
use hyper::service::service_fn;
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

fn tezt_dir() -> Result<Option<PathBuf>> {
    Ok(fs::read_dir("/tmp")?
        .into_iter()
        .filter_map(Result::ok)
        .find(|entry| {
            entry
                .file_name()
                .into_string()
                .ok()
                .map_or(false, |name| name.starts_with("tezt"))
        })
        .map(|e| e.path()))
}

pub(crate) async fn serve(listening_addr: SocketAddr, app: Router) -> Result<()> {
    let listener = TcpListener::bind(listening_addr).await?;
    {
        info!(
            "tezt dir : {}/1/evm_node1-event-pipe",
            tezt_dir()?.unwrap().into_os_string().into_string().unwrap()
        );

        let fifo_path = tezt_dir()?
            .unwrap()
            .into_os_string()
            .into_string()
            .unwrap();
        let fifo_path = format!("{}/1/evm_node1-event-pipe", fifo_path);
        let mut file = File::create(fifo_path)?;

        let current_time = chrono::Utc::now();

        // Convert the current time to a UNIX timestamp with fractional seconds
        let timestamp_with_frac = current_time.timestamp() as f64
            + (current_time.timestamp_subsec_micros() as f64 / 1_000_000.0);

        // Format the timestamp to match the desired format
        let formatted_timestamp = format!("{:.6}", timestamp_with_frac);

        println!("Formatted timestamp: {}", formatted_timestamp);
        // Define the JSON data
        let json_data = r#"{"fd-sink-item.v0":{"hostname":"Juliens-MacBook-Pro.local","time_stamp":1713196028.809376,"section":["dsn_node"],"event":{"start.v0":{}}}}\n"#;
        // Write the JSON data to the named pipe
        file.write_all(json_data.as_bytes())?;
        file.flush().expect("could not flush test pipe");
    }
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
