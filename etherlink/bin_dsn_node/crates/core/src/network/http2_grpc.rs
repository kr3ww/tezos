// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! gRPC on HTTP/2 backend for the Network trait using the Tonic library.

use prost::Message;
use std::collections::HashMap;
use std::future::Future;
use std::net::SocketAddr;
use std::pin::Pin;
use std::sync::Arc;
use tokio::sync::Mutex;

use anyhow::{Context, Error};
use async_trait::async_trait;
use dashmap::DashSet;
use futures::stream::StreamExt;
use tokio::sync::mpsc::{self, Receiver, Sender};
use tonic::transport::Endpoint;
use tonic::{Request, Response};

use pub_sub::pub_sub_client::PubSubClient;
use pub_sub::pub_sub_server::{PubSub, PubSubServer};
use tracing::debug;

use crate::network::{NetworkClient, NetworkError};
use dsn_types::topic::Topic;

pub mod pub_sub {
    tonic::include_proto!("pubsub");
}

#[derive(Debug, thiserror::Error)]
pub enum PubSubError {
    #[error("Peer {0} not found")]
    PeerNotFound(PeerId),
    #[error("Channel is closed")]
    ChannelClosed,
}

pub struct PubSubService<F>
where
    F: Fn(&Request<pub_sub::Request>) -> Pin<Box<dyn Send + 'static + Future<Output = Vec<u8>>>>
        + Send
        + Sync
        + 'static,
{
    handler: F,
    subscriptions: Arc<DashSet<Topic>>,
}

impl<F> PubSubService<F>
where
    F: Fn(&Request<pub_sub::Request>) -> Pin<Box<dyn Send + 'static + Future<Output = Vec<u8>>>>
        + Send
        + Sync
        + 'static,
{
    fn new(handler: F, subscriptions: Arc<DashSet<Topic>>) -> Self {
        PubSubService {
            handler,
            subscriptions,
        }
    }
}

#[tonic::async_trait]
impl<F> PubSub for PubSubService<F>
where
    F: Fn(&Request<pub_sub::Request>) -> Pin<Box<dyn Send + 'static + Future<Output = Vec<u8>>>>
        + Send
        + Sync
        + 'static,
{
    async fn send(
        &self,
        request: Request<pub_sub::Request>,
    ) -> Result<Response<pub_sub::Response>, tonic::Status> {
        let subscribed = self
            .subscriptions
            .contains(&Topic(request.get_ref().topic as u8));
        let payload = if subscribed {
            (self.handler)(&request).await
        } else {
            Vec::new()
        };
        let reply = pub_sub::Response {
            payload,
            subscribed,
        };
        Ok(Response::new(reply))
    }
}

pub type PeerId = u8;

type SenderByTopic = HashMap<Topic, Sender<(PeerId, Vec<u8>)>>;
type ReceiverByTopic = HashMap<Topic, Receiver<(PeerId, Vec<u8>)>>;

pub struct GRPCPeer {
    pub id: PeerId,
    peers: HashMap<PeerId, Endpoint>,
    pending_queries_senders: Arc<Mutex<SenderByTopic>>,
    pending_queries_receivers: ReceiverByTopic,
    subscriptions: Arc<DashSet<Topic>>,
}

#[derive(Debug, Clone)]
struct MyMiddlewareLayer {
    pending_queries_senders: Arc<Mutex<SenderByTopic>>,
    id: u8,
}

impl MyMiddlewareLayer {
    fn new(pending_queries_senders: Arc<Mutex<SenderByTopic>>, id: u8) -> Self {
        MyMiddlewareLayer {
            pending_queries_senders: pending_queries_senders.clone(),
            id,
        }
    }
}

impl<S> Layer<S> for MyMiddlewareLayer {
    type Service = MyMiddleware<S>;

    fn layer(&self, service: S) -> Self::Service {
        MyMiddleware {
            inner: service,
            pending_queries_senders: self.pending_queries_senders.clone(),
            id: self.id,
        }
    }
}

#[derive(Debug, Clone)]
struct MyMiddleware<S> {
    inner: S,
    pending_queries_senders: Arc<Mutex<SenderByTopic>>,
    id: u8,
}

type BoxFuture<'a, T> = Pin<Box<dyn std::future::Future<Output = T> + Send + 'a>>;

use std::task::Poll;
use tonic::body::BoxBody;
use tonic::transport::Body;
use tower::{Layer, Service};

fn remove_leading_zeros(bytes: &[u8]) -> Vec<u8> {
    if let Some(first_non_zero) = bytes.iter().position(|&x| x != 0) {
        bytes[first_non_zero..].to_vec()
    } else {
        Vec::new()
    }
}

fn log2up(n: usize) -> usize {
    if n <= 1 {
        return 0;
    }
    (64 - n.leading_zeros()) as usize
}

fn divide_up(num: usize, denom: usize) -> usize {
    if denom == 0 {
        panic!("Denominator cannot be zero");
    }
    (num + denom - 1) / denom
}

impl<S> Service<tonic::codegen::http::request::Request<Body>> for MyMiddleware<S>
where
    S: Service<
            tonic::codegen::http::request::Request<Body>,
            Response = tonic::codegen::http::Response<BoxBody>,
        > + Clone
        + Send
        + 'static,
    S::Future: Send + 'static,
{
    type Response = S::Response;
    type Error = S::Error;
    type Future = BoxFuture<'static, Result<Self::Response, Self::Error>>;

    fn poll_ready(&mut self, cx: &mut std::task::Context<'_>) -> Poll<Result<(), Self::Error>> {
        self.inner.poll_ready(cx)
    }

    fn call(&mut self, request: tonic::codegen::http::request::Request<Body>) -> Self::Future {
        use futures::stream::TryStreamExt;
        let clone = self.inner.clone();
        let mut inner = std::mem::replace(&mut self.inner, clone);

        let pending_queries = self.pending_queries_senders.clone();
        let id = self.id;

        Box::pin(async move {
            // Perform any additional processing here.

            let proxied_request = tonic::codegen::http::request::Request::builder()
                .method(request.method())
                .uri(request.uri());

            let mut request = request;

            let request_body: Vec<u8> = request
                .body_mut()
                .try_collect::<Vec<hyper::body::Bytes>>()
                .await
                .unwrap()
                .to_vec()
                .concat();

            let len: usize = divide_up(log2up(request_body.len()), 8);

            debug!(
                "len {}, request body {:?}, after = {:?}",
                len,
                request_body,
                remove_leading_zeros(&request_body)[1..].to_vec()
            );

            let dec: pub_sub::Request = pub_sub::Request::decode(prost::bytes::Bytes::from(
                remove_leading_zeros(&request_body)[len..].to_vec(),
            ))
            .expect("protobuf");

            debug!(
                "{} received ({:?}, {:?}) from {}",
                id, dec.topic, dec.payload, dec.peer
            );

            let mut binding = pending_queries.lock().await;
            let topic_queries = binding.get_mut(&Topic(dec.topic as u8));

            if let Some(sender) = { topic_queries } {
                let _ = sender
                    .send((dec.peer.try_into().unwrap(), dec.payload.clone()))
                    .await;
            }

            use tonic::codegen::Bytes;

            let transformed_request_body = Body::from(Bytes::from(request_body));

            let proxied_request = proxied_request.body(transformed_request_body).unwrap();

            let response = inner.call(proxied_request).await?;
            Ok(response)
        })
    }
}

#[allow(dead_code)]
impl GRPCPeer {
    pub async fn new<F>(
        id: PeerId,
        addr: SocketAddr,
        handler: F,
        peers: &HashMap<PeerId, Endpoint>,
    ) -> Result<GRPCPeer, Error>
    where
        F: Fn(
                &Request<pub_sub::Request>,
            ) -> Pin<Box<dyn Send + 'static + Future<Output = Vec<u8>>>>
            + Send
            + Sync
            + 'static,
    {
        let subscriptions = Arc::new(DashSet::new());

        let service = PubSubService::new(handler, subscriptions.clone());

        let pending_queries_senders: Arc<Mutex<SenderByTopic>> =
            Arc::new(Mutex::new(HashMap::new()));
        let pending_queries_receivers: ReceiverByTopic = HashMap::new();

        let layer = tower::ServiceBuilder::new()
            .layer(MyMiddlewareLayer::new(pending_queries_senders.clone(), id))
            .into_inner();

        tokio::spawn(async move {
            tonic::transport::Server::builder()
                .layer(layer)
                .add_service(PubSubServer::new(service))
                .serve(addr)
                .await
                .context("Error while serving gRPC")?;

            Ok::<(), Error>(())
        });
        let mut peers = peers.clone();
        peers.remove(&id);
        Ok(GRPCPeer {
            id,
            peers: peers.clone(),
            pending_queries_senders,
            pending_queries_receivers,
            subscriptions,
        })
    }
}

impl From<tonic::transport::Error> for NetworkError {
    fn from(error: tonic::transport::Error) -> Self {
        NetworkError::Internal(Box::new(error))
    }
}

impl From<tonic::Status> for NetworkError {
    fn from(status: tonic::Status) -> Self {
        NetworkError::Internal(Box::new(status))
    }
}

impl<T: Send + Sync + 'static> From<mpsc::error::SendError<T>> for NetworkError {
    fn from(e: mpsc::error::SendError<T>) -> Self {
        NetworkError::Internal(Box::new(e))
    }
}

impl Clone for GRPCPeer {
    fn clone(&self) -> Self {
        Self {
            id: self.id,
            peers: self.peers.clone(),
            pending_queries_senders: self.pending_queries_senders.clone(),
            pending_queries_receivers: HashMap::new(),
            subscriptions: self.subscriptions.clone(),
        }
    }
}

#[async_trait]
impl NetworkClient for GRPCPeer {
    type PeerId = PeerId;

    async fn subscribe(self, topic: &Topic, queue_size: usize) -> Result<Self, NetworkError> {
        let mut client = self;
        client.subscriptions.insert(*topic);
        let (sender, receiver) = mpsc::channel(queue_size);
        client
            .pending_queries_senders
            .lock()
            .await
            .insert(*topic, sender);
        client.pending_queries_receivers.insert(*topic, receiver);
        Ok(client)
    }

    async fn send_bytes(
        &mut self,
        topic: &Topic,
        peer: &Self::PeerId,
        message: Vec<u8>,
    ) -> Result<(), NetworkError> {
        let mut client = PubSubClient::connect(
            self.peers
                .get(peer)
                .ok_or_else(|| NetworkError::Internal(Box::new(PubSubError::PeerNotFound(*peer))))?
                .clone(),
        )
        .await?; // TODO connection pool

        let request = Request::new(pub_sub::Request {
            peer: *peer as i32,
            payload: message,
            topic: topic.0.into(),
        });

        let payload = client.send(request).await?.into_parts().1.payload;

        if let Some(sender) = self.pending_queries_senders.lock().await.get_mut(topic) {
            Ok(sender
                .send((*peer, payload))
                .await
                .map_err(|e| NetworkError::Internal(Box::new(e)))?)
        } else {
            Ok(())
        }
        //else {
        //    Err(NetworkError::NotSubscribed(*topic))
        //}
    }

    async fn broadcast_bytes(
        &self,
        topic: &Topic,
        message: Vec<u8>,
    ) -> Result<usize, NetworkError> {
        Ok(futures::stream::iter(&self.peers)
            .filter_map(|(_id, endpoint)| async {
                let mut client = PubSubClient::connect(endpoint.uri().clone())
                    .await
                    .expect("noo");

                debug!(
                    "{} is broadcasting ({:?}, {:?}) to {}",
                    self.id,
                    topic,
                    message,
                    endpoint.uri()
                );

                let req = Request::new(pub_sub::Request {
                    peer: self.id as i32,
                    payload: message.clone(),
                    topic: topic.0.into(),
                });

                debug!(
                    "req={:?}, msg {:?}",
                    req,
                    pub_sub::Request {
                        peer: self.id as i32,
                        payload: message.clone(),
                        topic: topic.0.into(),
                    }
                    .encode_to_vec()
                );

                let response = client.send(req).await;

                let response: pub_sub::Response = response.ok()?.into_parts().1;

                debug!(
                    "{} received response={:?} from {} ",
                    self.id,
                    response,
                    endpoint.uri()
                );

                if response.subscribed {
                    Some(1)
                } else {
                    None
                }
            })
            .count()
            .await)
    }

    async fn recv_bytes(&mut self, topic: &Topic) -> Result<(Self::PeerId, Vec<u8>), NetworkError> {
        if !self.subscriptions.contains(topic) {
            return Err(NetworkError::NotSubscribed(*topic));
        };

        if let Some(receiver) = self.pending_queries_receivers.get_mut(topic) {
            let result = receiver.recv().await;
            if let Some(response) = result {
                Ok(response)
            } else {
                Err(NetworkError::Internal(Box::new(PubSubError::ChannelClosed)))
            }
        } else {
            Err(NetworkError::NotSubscribed(*topic))
        }
    }
}

#[cfg(test)]
mod tests {
    use crate::network::NetworkClient;
    use futures::future::join_all;
    use itertools::Itertools;
    use serde::{Deserialize, Serialize};
    use std::future::Future;
    use tonic::transport::Endpoint;
    use tonic::Request;

    use super::{pub_sub, GRPCPeer};
    use crate::network::{HasTopic, NetworkError, Topic};
    use std::net::{IpAddr, Ipv4Addr};
    use std::pin::Pin;
    use std::{collections::HashMap, net::SocketAddr, str::FromStr};

    fn create_fn_instance(
    ) -> impl Fn(&Request<pub_sub::Request>) -> Pin<Box<dyn Future<Output = Vec<u8>> + Send + 'static>>
           + Send
           + Sync
           + 'static {
        // Define the closure, capturing the `pending_queries` and `id` by reference
        let closure = move |_req: &Request<pub_sub::Request>| -> Pin<Box<dyn Future<Output = Vec<u8>> + Send + 'static>> {

            // Create the future inside the async block
            let future = async move {
                let response_data: Vec<u8> = Vec::new();
                response_data
            };

            // Box and pin the future
            Box::pin(future)
        };

        closure
    }

    pub async fn create_network(size: u8) -> Vec<GRPCPeer> {
        let mut peers = HashMap::new();
        for i in 0..size {
            peers.insert(
                i,
                Endpoint::from_str(format!("http://localhost:{}", 9200 + i as u16).as_str())
                    .unwrap(),
            );
        }

        let futs = (0..size).map(|id| {
            let ip = IpAddr::V4(Ipv4Addr::LOCALHOST);
            let port = 9200 + id as u16;
            let socket_addr = SocketAddr::new(ip, port);
            let handler = create_fn_instance();
            GRPCPeer::new(id, socket_addr, handler, &peers)
        });
        join_all(futs)
            .await
            .into_iter()
            .map(|p| p.unwrap())
            .collect()
    }

    #[derive(Debug, Clone, Serialize, Deserialize)]
    struct MessageA {
        a: u32,
    }

    #[derive(Debug, Clone, Serialize, Deserialize)]
    struct MessageB {
        b: u32,
    }

    impl HasTopic for MessageA {
        fn topic() -> Topic {
            Topic(1u8)
        }
    }

    impl HasTopic for MessageB {
        fn topic() -> Topic {
            Topic(2u8)
        }
    }

    use tracing_test::traced_test;

    #[traced_test]
    #[tokio::test]
    async fn test_network() {
        let (mut p0, mut p1, mut p2) = create_network(3).await.into_iter().collect_tuple().unwrap();

        p0 = p0.subscribe(&MessageA::topic(), 1).await.unwrap();
        p1 = p1.subscribe(&MessageB::topic(), 2).await.unwrap();
        p2 = p2.subscribe(&MessageB::topic(), 1).await.unwrap();

        let h0 = tokio::spawn(async move {
            assert_eq!(2, p0.broadcast(&MessageB { b: 1 }).await.unwrap());
            assert_eq!(2, p0.broadcast(&MessageB { b: 2 }).await.unwrap());
            let (peer, msg): (u8, MessageA) = p0.recv().await.unwrap();
            assert_eq!(peer, 1u8);
            assert_eq!(msg.a, 3);
        });

        let h1 = tokio::spawn(async move {
            assert_eq!(1, p1.broadcast(&MessageA { a: 3 }).await.unwrap());
            let (peer, msg): (u8, MessageB) = p1.recv().await.unwrap();
            assert_eq!(peer, 0u8);
            assert_eq!(msg.b, 1);

            let (peer, msg): (u8, MessageB) = p1.recv().await.unwrap();
            assert_eq!(peer, 0u8);
            assert_eq!(msg.b, 2);
        });

        let h2: tokio::task::JoinHandle<()> = tokio::spawn(async move {
            let (peer, msg): (u8, MessageB) = p2.recv().await.unwrap();
            assert_eq!(peer, 0u8);
            assert_eq!(msg.b, 1);

            let res: Result<(u8, MessageA), NetworkError> = p2.recv().await;
            if let Err(NetworkError::NotSubscribed(_)) = res {
            } else {
                assert!(false)
            }

            /*p2.send_router.clear().unwrap();
            let res: Result<(u8, MessageB), NetworkError> = p2.recv().await;
            if let Err(NetworkError::ShutdownInProgress) = res {
            } else {
                assert!(false)
            }*/
        });

        join_all([h0, h1, h2]).await;
    }
}
