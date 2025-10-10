use anyhow::{Context, Result, anyhow};
use std::{io, pin::Pin, str::FromStr, time::Duration};
use tezos_crypto_rs::hash::{BlockHash, ContractTz1Hash, OperationHash, SmartRollupHash};
use tezos_data_encoding::types::Narith;
use tokio_util::{
    codec::{FramedRead, LinesCodec},
    io::StreamReader,
};

use futures_util::{Stream, StreamExt, TryStreamExt};
use reqwest::{Client, Url};
use serde::Deserialize;

#[derive(Deserialize, Debug)]
struct Constants {
    smart_rollup_commitment_period_in_blocks: u64,
}

#[derive(Clone)]
pub struct OctezClient {
    client: Client,
    octez_node_endpoint: Url,
    octez_rollup_node_endpoint: Url,
}

impl OctezClient {
    /// Creates a new client for interacting with the Octez Node
    /// listening on [`endpoint`]
    pub fn new(octez_node_endpoint: &str, octez_rollup_node_endpoint: &str) -> Result<Self> {
        let octez_node_endpoint = Url::from_str(octez_node_endpoint)?;
        let octez_rollup_node_endpoint = Url::from_str(octez_rollup_node_endpoint)?;
        let client = Client::builder()
            .tcp_keepalive(Some(Duration::from_secs(10)))
            .build()?;
        Ok(Self {
            client,
            octez_node_endpoint,
            octez_rollup_node_endpoint,
        })
    }

    /// Establishes a streaming connection to monitor new blocks from the rollup node.
    /// This function creates a long-lived connection that will receive updates whenever
    /// new blocks are produced by the rollup node.
    ///
    /// # Note
    /// The connection uses TCP keepalive to maintain the connection and will automatically
    /// attempt to reconnect if the connection is lost.
    pub async fn monitor_blocks(&self) -> Result<BlockStream> {
        let url = self.octez_node_endpoint.join("monitor/heads/main")?;
        let response = self.client.get(url).send().await?;
        let bytes_stream = response.bytes_stream().map_err(io::Error::other);
        let stream_reader = StreamReader::new(bytes_stream);
        let line_stream = FramedRead::new(stream_reader, LinesCodec::new());
        let response_stream = line_stream.map(|result| match result {
            Ok(line) => {
                let block_meta = serde_json::from_str::<BlockMetadata>(&line).unwrap();
                if block_meta.level == 3 {
                    return Err(anyhow!("Waiting 1 more level"));
                }
                Ok(block_meta)
            }
            Err(e) => Err(anyhow!(e)),
        });
        Ok(response_stream.boxed())
    }

    pub async fn get_tz1_manager_counter(&self, address: &ContractTz1Hash) -> Result<Narith> {
        let address = address.to_base58_check();
        let url = self.octez_node_endpoint.join(&format!(
            "chains/main/blocks/head/context/contracts/{address}/counter"
        ))?;
        let response = self.client.get(url).send().await?;
        if !response.status().is_success() {
            anyhow::bail!("Failed to get counter for address {address}: HTTP {response:?}");
        }
        let counter = response.json::<Narith>().await?;
        Ok(counter)
    }

    pub async fn inject_operation(&self, operation: &[u8]) -> Result<OperationHash> {
        // Make sure your base is something like "http://host:8732/"
        let url = self
            .octez_node_endpoint
            .join("/injection/operation?chain=main")?; // leading slash!

        let signed_hex = hex::encode(operation);

        let msg = self.client.post(url).json(&signed_hex);

        let response = msg.send().await?;
        // If the node returns a JSON string (operation hash), parse it
        // Otherwise, print the raw text for diagnostics
        let status = response.status();
        let bytes = response.bytes().await?;
        if !status.is_success() {
            let body = String::from_utf8_lossy(&bytes);
            anyhow::bail!("Injection failed ({status}): {body}");
        }

        let op_hash = serde_json::from_slice::<OperationHash>(&bytes)
            .context("Failed to parse operation injection response")?;
        Ok(op_hash)
    }

    pub async fn get_recent_head_blockhash(&self) -> Result<BlockHash> {
        let url = self
            .octez_node_endpoint
            .join("chains/main/blocks/head/hash")?;
        let response = self.client.get(url).send().await?;
        let read = response.bytes().await?;
        serde_json::from_slice::<BlockHash>(&read).context("Failed to parse head block hash")
    }

    pub async fn get_head_level(&self) -> Result<BlockLevel> {
        #[derive(Deserialize)]
        struct BlockLevelResponse {
            level: u32
        }

        let url = self
            .octez_node_endpoint
            .join("chains/main/blocks/head/header")?;
        let response = self.client.get(url).send().await?;
        let BlockLevelResponse {
            level
        } = response.json().await?;
        Ok(level)
    }

    /// Fetch inbox from rollup node
    pub async fn fetch_inbox(&self, block_level: u32) -> Result<Inbox> {
        let url = self
            .octez_rollup_node_endpoint
            .join(format!("global/block/{}", block_level - 1).as_str())?;
        let response = self.client.get(url).send().await?;
        Ok(response.json().await?)
    }

    /// Fetch the commitment period in blocks.
    pub async fn fetch_commitment_period(&self) -> Result<u64> {
        let url = self
            .octez_node_endpoint
            .join("chains/main/blocks/head/context/constants")?;
        let response = self.client.get(url).send().await?;
        let constants: Constants = response.json().await?;
        Ok(constants.smart_rollup_commitment_period_in_blocks)
    }

    pub async fn genesis_info(&self, rollup_address: &SmartRollupHash) -> Result<RollupMetadata> {
        let url = self.octez_node_endpoint.join(&format!(
            "chains/main/blocks/head/context/smart_rollups/smart_rollup/{rollup_address}/genesis_info"
        ))?;
        let response = self.client.get(url).send().await?;
        if response.status() == 404 {
            panic!("Could not find smart rollup {rollup_address}.");
        }
        let metadata = response.json::<RollupMetadata>().await?;

        Ok(metadata)
    }

    pub async fn fetch_block_ops(&self, level: u32) -> Result<Vec<Operation>> {
        let url = self
            .octez_node_endpoint
            .join(&format!("/chains/main/blocks/{level}/operations"))?;

        let response = self.client.get(url).send().await?;

        let ops = response.json::<Vec<Vec<Operation>>>().await?;

        Ok(ops.into_iter().flatten().collect())
    }
}

#[derive(Debug, Deserialize)]
pub struct RollupMetadata {
    pub level: BlockLevel,
    pub commitment_hash: tezos_crypto_rs::hash::SmartRollupCommitmentHash,
}

#[derive(Debug, Deserialize)]
pub struct Operation {
    pub protocol: String,
    pub chain_id: String,
    pub hash: String,
    pub branch: String,
    pub contents: Vec<OpContents>,
}

#[derive(Debug, Deserialize)]
pub struct OpContents {
    pub kind: String,
    pub source: Option<String>,
    pub pvm_kind: Option<PVMKind>,
    pub kernel: Option<String>,
    pub fee: Option<String>,
    pub counter: Option<String>,
    pub gas_limit: Option<String>,
    pub storage_limit: Option<String>,
    pub metadata: Option<OriginationMetadata>,
}

#[derive(Debug, Deserialize)]
pub struct OriginationMetadata {
    pub operation_result: Option<OpResult>,
}

#[derive(Debug, Deserialize)]
pub struct OpResult {
    pub status: Option<String>,
    pub genesis_commitment_hash: Option<tezos_crypto_rs::hash::SmartRollupCommitmentHash>,
    pub address: Option<SmartRollupHash>,
}

#[derive(Debug, Deserialize, Clone)]
#[serde(rename_all = "lowercase")]
pub enum PVMKind {
    RiscV,
    WASM,
}

#[derive(Debug, Deserialize)]
pub struct BlockData {
    pub level: BlockLevel,
}

/// Response structure for block monitoring, containing the block level information.
#[derive(Debug, Deserialize)]
pub struct BlockMetadata {
    pub level: BlockLevel,
}

type BlockLevel = u32;
type Messages = Vec<String>;
type BlockStream = Pin<Box<dyn Stream<Item = Result<BlockMetadata>>>>;

#[derive(Debug, Deserialize)]
pub struct Inbox {
    pub level: BlockLevel,
    pub messages: Messages,
}

#[tokio::test]
async fn test_monitor_blocks() -> Result<()> {
    let client = OctezClient::new("http://localhost:18731", "http://localhost:8932")?;
    let mut stream = client.monitor_blocks().await?;

    while let Some(message) = stream.next().await {
        match message {
            Ok(block) => println!("New block: {block:?}"),
            Err(e) => eprintln!("Error: {e:?}"),
        }
    }
    Ok(())
}

#[tokio::test]
async fn test_get_tz1_manager_counter() -> Result<()> {
    let client = OctezClient::new("http://localhost:18731", "http://localhost:8932")?;
    let tz1address =
        tezos_crypto_rs::hash::ContractTz1Hash::from_str("tz1gjaF81ZRRvdzjobyfVNsAeSC6PScjfQwN")?;
    let counter = client.get_tz1_manager_counter(&tz1address).await?;
    println!("Counter: {counter:?}");
    Ok(())
}

#[tokio::test]
async fn test_fetch_commitment_period() -> Result<()> {
    let client = OctezClient::new("http://localhost:18731", "http://localhost:8932")?;
    let period = client.fetch_commitment_period().await?;
    println!("Commitment period in blocks: {period}");
    Ok(())
}

#[tokio::test]
async fn test_get_finalised_head_blockhash() -> Result<()> {
    let client = OctezClient::new("http://localhost:18731", "http://localhost:8932")?;
    let blockhash = client.get_recent_head_blockhash().await?;
    println!("Block hash: {blockhash:?}");
    Ok(())
}
