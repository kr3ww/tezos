// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use dsn_core::network::NetworkClient;

use crate::{error::ProtocolError, messages::Message};

#[derive(Debug, Clone)]
pub struct ProtocolNetwork<Client: NetworkClient> {
    client: Client,
}

impl<Client: NetworkClient> ProtocolNetwork<Client> {
    pub fn new(client: Client) -> Self {
        Self { client }
    }

    pub async fn broadcast(&mut self, message: &Message) -> Result<(), ProtocolError> {
        // TODO: propagate the number of broadcast receivers
        // (basically how many established outbound connections we have).
        // If it's not enough for quorum, implement retry logic here.
        self.client
            .broadcast(bcs::to_bytes(message)?)
            .await
            .map_err(Into::into)
    }

    pub async fn recv(&mut self) -> Result<(Client::PeerId, Message), ProtocolError> {
        let (peer, bytes) = self.client.recv().await?;
        let message = bcs::from_bytes(&bytes)?;
        Ok((peer, message))
    }

    pub async fn send(
        &mut self,
        peer: &Client::PeerId,
        message: &Message,
    ) -> Result<(), ProtocolError> {
        self.client
            .send(peer, bcs::to_bytes(message)?)
            .await
            .map_err(Into::into)
    }
}
