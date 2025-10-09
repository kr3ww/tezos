use crate::octez::{OctezClient, OpContents, OpResult, Operation, OriginationMetadata, PVMKind};
use anyhow::{Context, Error, Result};
use hex::decode;

#[derive(Debug)]
pub struct Origination {
    pub level: u32,
    pub pvm: PVMKind,
    pub msg: Vec<u8>,
    pub address: String,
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
                address: address.into(),
            })
        } else {
            Err(Error::msg::<String>(
                "Misformed origination operation".into(),
            ))
        }
    }

    pub fn check(&self, address: &str) -> bool {
        match self.pvm {
            PVMKind::WASM => {
                println!("WASM origination. We do not handle this kind of PVM.");
                false
            }
            PVMKind::RiscV => self.address == address,
        }
    }
}

pub async fn retrieve(rollup_address: &str, client: &OctezClient) -> Result<Origination> {
    let metadata = client.genesis_info(rollup_address).await?;

    let block = client.fetch_block_ops(metadata.level).await?;

    find_orig(metadata.level, &block, rollup_address)
}

fn find_orig(level: u32, block: &[Operation], rollup_address: &str) -> Result<Origination> {
    for op in block {
        if op.contents[0].kind == "smart_rollup_originate" {
            let orig = Origination::from_op_contents(level, &op.contents[0])?;
            if orig.check(rollup_address) {
                return Ok(orig);
            }
        }
    }
    Err(Error::msg::<String>("Could not find origination.".into()))
}
