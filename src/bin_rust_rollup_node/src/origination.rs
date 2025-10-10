use crate::octez::{
    OctezClient, OpContents, OpResult, Operation, OriginationMetadata, PVMKind, RollupMetadata,
};
use anyhow::{Error, Result};
use tezos_crypto_rs::hash::SmartRollupHash;

#[derive(Debug)]
pub struct Origination {
    pub level: u32,
    pub pvm: PVMKind,
    pub msg: Vec<u8>,
    pub address: SmartRollupHash,
    pub genesis_commitment_hash: tezos_crypto_rs::hash::SmartRollupCommitmentHash,
}

impl Origination {
    pub fn from_op_contents(level: u32, contents: &OpContents) -> Result<Self> {
        if let OpContents {
            pvm_kind: Some(pvm),
            kernel: Some(kernel),
            metadata:
                Some(OriginationMetadata {
                    operation_result:
                        Some(OpResult {
                            address: Some(address),
                            genesis_commitment_hash: Some(gch),
                            ..
                        }),
                }),
            ..
        } = contents
        {
            Ok(Self {
                level,
                pvm: pvm.clone(),
                msg: hex::decode(kernel)?,
                address: address.clone(),
                genesis_commitment_hash: gch.clone(),
            })
        } else {
            Err(Error::msg::<String>(
                "Misformed origination operation".into(),
            ))
        }
    }

    pub fn check(&self, address: &SmartRollupHash, metadata: &RollupMetadata) -> bool {
        match self.pvm {
            PVMKind::WASM => {
                println!("WASM origination. We do not handle this kind of PVM.");
                false
            }
            PVMKind::RiscV => {
                self.address == *address && self.genesis_commitment_hash == metadata.commitment_hash
            }
        }
    }
}

pub async fn retrieve(
    rollup_address: &SmartRollupHash,
    client: &OctezClient,
) -> Result<Origination> {
    let metadata = client.genesis_info(rollup_address).await?;

    let block = client.fetch_block_ops(metadata.level).await?;

    find_orig(&metadata, &block, rollup_address)
}

fn find_orig(
    metadata: &RollupMetadata,
    block: &[Operation],
    rollup_address: &SmartRollupHash,
) -> Result<Origination> {
    for op in block {
        if op.contents[0].kind == "smart_rollup_originate" {
            let orig = Origination::from_op_contents(metadata.level, &op.contents[0])?;
            if orig.check(rollup_address, metadata) {
                return Ok(orig);
            }
        }
    }
    Err(Error::msg::<String>("Could not find origination.".into()))
}
