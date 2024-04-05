// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use anyhow::Context;
use http_body_util::BodyExt;
use http_body_util::BodyStream;
use hyper::body::{Buf, Bytes};
use hyper::client::conn::http1::SendRequest;
use serde::de::DeserializeOwned;
use serde::Serialize;
use tokio::io::AsyncRead;
use tokio_stream::{Stream, StreamExt};
use tokio_util::codec::{FramedRead, LinesCodec};
use tokio_util::io::StreamReader;

async fn parse_json_stream<T, R: AsyncRead>(stream: R) -> impl Stream<Item = anyhow::Result<T>>
where
    T: DeserializeOwned,
{
    let framed_stream = FramedRead::new(stream, LinesCodec::new());
    framed_stream.map(|line| Ok(serde_json::from_str::<T>(&line?)?))
}

pub(crate) async fn receive_streamed_values<T>(
    mut request_sender: SendRequest<hyper::body::Incoming>,
    req: hyper::Request<hyper::body::Incoming>,
) -> anyhow::Result<impl Stream<Item = anyhow::Result<T>> + Sized>
where
    T: DeserializeOwned,
{
    let path = req
        .uri()
        .path_and_query()
        .context("No path and query component")?
        .to_string();

    let request = hyper::Request::builder()
        .method(req.method())
        .uri(path)
        .body(req.into_body())?;

    let response = request_sender.send_request(request).await?;

    let stream = StreamReader::new(BodyStream::new(response).filter_map(|s| {
        let s = s.ok()?;
        if s.is_data() {
            let s = s.into_data().ok()?;
            Some(Ok::<Bytes, std::io::Error>(s))
        } else {
            None // TODO handle trailer frames
        }
    }));

    Ok(parse_json_stream(stream).await)
}

pub(crate) async fn receive_value<T>(
    mut request_sender: SendRequest<hyper::body::Incoming>,
    req: hyper::Request<hyper::body::Incoming>,
) -> anyhow::Result<T>
where
    T: Serialize + DeserializeOwned,
{
    let path = req
        .uri()
        .path_and_query()
        .context("No path and query component")?
        .to_string();

    let request = hyper::Request::builder()
        .method(req.method())
        .uri(path)
        .body(req.into_body())?;

    let response = request_sender.send_request(request).await?;

    // Asynchronously aggregate the chunks of the body
    let body = response.collect().await?.aggregate();

    // Try to parse as json with serde_json
    Ok(serde_json::from_reader::<_, T>(body.reader())?)
}
