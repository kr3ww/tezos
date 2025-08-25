use rlp::{Decodable, DecoderError, Encodable};
use tezos_crypto_rs::public_key::PublicKey;
use tezos_ethereum::rlp_helpers::{
    append_public_key, append_timestamp, decode_field, decode_public_key,
    decode_timestamp, next,
};
use tezos_evm_logging::{log, Level::Info};
use tezos_evm_runtime::runtime::Runtime;
use tezos_smart_rollup_encoding::timestamp::Timestamp;
use tezos_smart_rollup_host::path::OwnedPath;

use crate::{storage::world_state_handler::EVM_BASED_SEQUENCER_UPGRADE_PATH, Error};

#[derive(Debug, PartialEq, Clone)]
pub enum SequencerUpgrade {
    SequencerRotation {
        sequencer: PublicKey,
        activation_timestamp: Timestamp,
    },
}

impl SequencerUpgrade {
    fn rlp_size(id: u64) -> usize {
        // ID included
        match id {
            0 => 3,
            _ => 0,
        }
    }

    pub fn activation_timestamp(&self) -> Timestamp {
        match self {
            SequencerUpgrade::SequencerRotation {
                activation_timestamp,
                ..
            } => *activation_timestamp,
        }
    }
}

impl Decodable for SequencerUpgrade {
    fn decode(decoder: &rlp::Rlp) -> Result<Self, DecoderError> {
        if !decoder.is_list() {
            return Err(DecoderError::RlpExpectedToBeList);
        }

        let mut it = decoder.iter();
        let id = decode_field(&next(&mut it)?, "id")?;
        match id {
            0 => {
                if decoder.item_count()? != SequencerUpgrade::rlp_size(id) {
                    return Err(DecoderError::RlpIncorrectListLen);
                }
                let sequencer = decode_public_key(&next(&mut it)?)?;
                let activation_timestamp = decode_timestamp(&next(&mut it)?)?;
                Ok(SequencerUpgrade::SequencerRotation {
                    sequencer,
                    activation_timestamp,
                })
            }
            _ => Err(DecoderError::Custom("Unknown EVMBasedSequencerUpgrade id")),
        }
    }
}

impl Encodable for SequencerUpgrade {
    fn rlp_append(&self, stream: &mut rlp::RlpStream) {
        match self {
            SequencerUpgrade::SequencerRotation {
                sequencer,
                activation_timestamp,
            } => {
                let id = 0u64;
                stream.begin_list(SequencerUpgrade::rlp_size(id));
                stream.append(&id);
                append_public_key(stream, sequencer);
                append_timestamp(stream, *activation_timestamp);
            }
        }
    }
}

impl std::fmt::Display for SequencerUpgrade {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        match self {
            SequencerUpgrade::SequencerRotation {
                sequencer,
                activation_timestamp,
            } => {
                write!(
                    f,
                    "sequencer: {sequencer}, activation_timestamp: {activation_timestamp}",
                )
            }
        }
    }
}

pub fn store_evm_based_sequencer_upgrade<Host: Runtime>(
    host: &mut Host,
    sequencer_upgrade: SequencerUpgrade,
) -> Result<(), Error> {
    log!(
        host,
        Info,
        "A L2 based sequencer upgrade is planned: {}",
        sequencer_upgrade
    );
    let bytes = &sequencer_upgrade.rlp_bytes();
    let path = OwnedPath::from(EVM_BASED_SEQUENCER_UPGRADE_PATH);
    host.store_write_all(&path, bytes)?;
    Ok(())
}
