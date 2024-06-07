// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use dsn_core::network::simulated::SimulatedPeer;
use dsn_core::network::{HasTopic, NetworkClient, NetworkError, Topic};
use futures_util::future::try_join_all;
use itertools::Itertools;
use serde::{Deserialize, Serialize};
use tokio::join;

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

pub async fn main() {
    // KH get blueprint from sequencer by sequencer broadcast (this requires RPC)
    // each KH broadcasts ping to all key holders (corresponds to the exchange of decryption key shares) (using mock interface)
    // each KH send back blueprint
    let (mut p0, mut p1, mut p2) = SimulatedPeer::create_network(3)
        .into_iter()
        .collect_tuple()
        .unwrap();

    p0 = p0.subscribe(&MessageA::topic(), 1).unwrap();
    p1 = p1.subscribe(&MessageB::topic(), 2).unwrap();
    p2 = p2.subscribe(&MessageB::topic(), 1).unwrap();

    let h0 = tokio::spawn(async move {
        assert_eq!(2, p0.broadcast(&MessageB { b: 1 }).unwrap());
        assert_eq!(1, p0.broadcast(&MessageB { b: 2 }).unwrap());

        let (peer, msg): (u8, MessageA) = p0.recv().await.unwrap();
        assert_eq!(peer, 1u8);
        assert_eq!(msg.a, 3);
    });

    let h1 = tokio::spawn(async move {
        assert_eq!(1, p1.broadcast(&MessageA { a: 3 }).unwrap());

        let (peer, msg): (u8, MessageB) = p1.recv().await.unwrap();
        assert_eq!(peer, 0u8);
        assert_eq!(msg.b, 1);

        let (peer, msg): (u8, MessageB) = p1.recv().await.unwrap();
        assert_eq!(peer, 0u8);
        assert_eq!(msg.b, 2);
    });

    let h2 = tokio::spawn(async move {
        let (peer, msg): (u8, MessageB) = p2.recv().await.unwrap();
        assert_eq!(peer, 0u8);
        assert_eq!(msg.b, 1);

        let res: Result<(u8, MessageA), NetworkError> = p2.recv().await;
        if let Err(NetworkError::NotSubscribed(_)) = res {
        } else {
            assert!(false)
        }

        p2.send_router.clear().unwrap();
        let res: Result<(u8, MessageA), NetworkError> = p2.recv().await;
        if let Err(NetworkError::ShutdownInProgress) = res {
        } else {
            assert!(true)
        }
    });

    try_join_all([h0, h1, h2]).await.unwrap();
}
