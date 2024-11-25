// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::{
    collections::HashMap,
    future::Future,
    net::{IpAddr, Ipv4Addr, SocketAddr},
    pin::Pin,
    str::FromStr,
    sync::Arc,
    vec,
};

use crate::client::SequencerClient;
use dsn_core::{
    network::{
        http2_grpc::{pub_sub, GRPCPeer},
        NetworkClient,
    },
    types::Proposal,
};
use dsn_rpc::{
    errors::RpcError,
    handlers::{handle_monitor_request_with_broadcast_receiver, handle_post_request, Resp},
    router::Router,
    server::RpcServer,
};
use dsn_types::topic::HasTopic;
use dsn_types::{attested_blueprint::AttestedBlueprint, signature::Signature};
use futures::FutureExt;
use hyper::{body::Incoming, Method, Request};
use tokio::sync::broadcast;
use tokio::sync::RwLock;
use tonic::transport::Endpoint;
use tracing::{debug, error, info};

pub struct SequencerRpc {
    pub server: RpcServer<SequencerClient>,
    peer: Arc<RwLock<GRPCPeer>>,
}

fn create_fn_instance() -> impl Fn(
    &tonic::Request<pub_sub::Request>,
) -> Pin<Box<dyn Future<Output = Vec<u8>> + Send + 'static>>
       + Send
       + Sync
       + 'static {
    // Define the closure, capturing the `pending_queries` and `id` by reference
    move |_req: &tonic::Request<pub_sub::Request>| -> Pin<Box<dyn Future<Output = Vec<u8>> + Send + 'static>> {

        // Create the future inside the async block
        let future = async move {
            let response_data: Vec<u8> = Vec::new();
            response_data
        };

        // Box and pin the future
        Box::pin(future)
    }
}

impl SequencerRpc {
    pub async fn new(
        listening_addr: SocketAddr,
        rx_shutdown: broadcast::Receiver<()>,
        client: SequencerClient,
    ) -> Self {
        // TODO configurable peers list, keep it in sync with keyholder elections
        let mut peers = HashMap::new();

        for i in 0..10 {
            let addr = Endpoint::from_str(format!("http://localhost:{}", 9200 + i as u16).as_str())
                .unwrap();

            peers.insert(i, addr);
        }

        // TODO proper error handling
        let ip = IpAddr::V4(Ipv4Addr::LOCALHOST);
        let port = 9200_u16;
        let socket_addr = SocketAddr::new(ip, port);
        let peer = dsn_core::network::http2_grpc::GRPCPeer::new(
            0,
            socket_addr,
            create_fn_instance(),
            &peers,
        )
        .await
        .unwrap();

        let peer = peer
            .subscribe(&AttestedBlueprint::topic(), 1)
            .await
            .unwrap();

        let peer = Arc::new(RwLock::new(peer));

        for i in 1..10 {
            let ip = IpAddr::V4(Ipv4Addr::LOCALHOST);
            let port = 9200 + i as u16;
            let socket_addr = SocketAddr::new(ip, port);
            let mut _peer = dsn_core::network::http2_grpc::GRPCPeer::new(
                i,
                socket_addr,
                create_fn_instance(),
                &peers,
            )
            .await
            .unwrap();

            let mut _peer = _peer.subscribe(&Proposal::topic(), 1).await.unwrap();

            tokio::spawn(async move {
                loop {
                    let (_topic, _message) = _peer.recv::<Proposal>().await.unwrap();
                    _peer
                        .send(
                            &0,
                            &AttestedBlueprint {
                                blueprint_index: _message.current_blueprint_number,
                                decryption_key_shares: vec![],
                                signature: Signature::zero(),
                            },
                        )
                        .await
                        .unwrap();
                }
            });
        }

        Self {
            server: RpcServer::new(listening_addr, rx_shutdown, client),
            peer,
        }
    }

    pub async fn run(&mut self) -> Result<(), ()> {
        match self.server.serve(router(self.peer.clone())).await {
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

fn router(peer: Arc<RwLock<GRPCPeer>>) -> Router<SequencerClient> {
    let post_proposal = {
        let peer = peer.clone();
        move |client: SequencerClient, req| {
            let peer = peer.clone();
            async { post_proposal(client, peer, req).await }.boxed()
        }
    };

    let monitor_proposal =
        |client: SequencerClient, req| async { monitor_proposal(client, req).await }.boxed();

    Router::builder()
        .with_route("/proposal", Method::POST, post_proposal)
        .with_route("/monitor/preblocks", Method::GET, monitor_proposal)
        .build()
}

// Allows clients to stream proposals originating from the preblocks stream
async fn monitor_proposal(
    client: SequencerClient,
    _req: Request<Incoming>,
) -> Result<Resp, RpcError> {
    debug!("New subscription to preblocks");
    let receiver = client.blueprint_streams().await;
    handle_monitor_request_with_broadcast_receiver(receiver).await
}

// Allows the OCaml sequencer to forward a proposal to the sequencer's Rust sidecar
async fn post_proposal(
    client: SequencerClient,
    peer: Arc<RwLock<GRPCPeer>>,
    req: Request<Incoming>,
) -> Result<Resp, RpcError> {
    let client = client.clone();
    let f = |proposal: Proposal| {
        async move {
            // wait for message from broadcast
            // println!("received Proposal {:?}, broadcasting it...", proposal);

            // let n_acks = peer.read().await.broadcast(&proposal).await?;
            // println!(
            //     "Proposal {:?} has been broadcasted to {} peers! waiting for the attestations...",
            //     proposal, n_acks
            // );

            // let blueprint_number = proposal.current_blueprint_number;

            // let mut blueprints = vec![];
            // loop {
            //     let (_topic, _message) = peer
            //         .write()
            //         .await
            //         .recv::<AttestedBlueprint>()
            //         .await
            //         .unwrap();

            //     println!("Pushing {:?}", _message);
            //     if _message.blueprint_index == blueprint_number {
            //         blueprints.push(_message);
            //     }

            //     if blueprints.len() >= 4 {
            //         break;
            //     }
            // }

            // println!("Attestations received!");
            // println!("submitting");
            client.submit_proposal(proposal).await?;
            Ok(())
        }
        .boxed()
    };

    handle_post_request(req, f).await
}
