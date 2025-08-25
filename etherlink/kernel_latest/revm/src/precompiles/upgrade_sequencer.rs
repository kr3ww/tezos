use alloy_sol_types::{sol, SolInterface};
use revm::{
    context::{Block, ContextTr, JournalTr},
    interpreter::{Gas, InputsImpl, InstructionResult, InterpreterResult},
    primitives::{alloy_primitives::IntoLogData, Bytes, Log, U256},
};
use tezos_crypto_rs::{
    public_key::PublicKey, signature::Signature, PublicKeySignatureVerifier,
};
use tezos_data_encoding::nom::NomReader;
use tezos_smart_rollup_encoding::timestamp::Timestamp;

use crate::{
    database::PrecompileDatabase,
    precompiles::{
        constants::{PRECOMPILE_BASE_COST, UPGRADE_SEQUENCER_PRECOMPILE_ADDRESS},
        send_outbox_message::revert,
        upgrade_sequencer::UpgradeSequencer::UpgradeSequencerCalls,
    },
    storage::sequencer_upgrade::SequencerUpgrade,
};

sol! {
    contract UpgradeSequencer {
        function upgradeSequencerKey(
            bytes publicKey,
            bytes signature
        ) external;
    }

    event UpgradeSequencerKey(
        string oldPublicKey,
        string newPublicKey,
        string signature
    );
}

pub(crate) fn upgrade_sequencer_precompile<CTX>(
    input: &[u8],
    context: &mut CTX,
    is_static: bool,
    transfer: &InputsImpl,
    gas_limit: u64,
) -> Result<InterpreterResult, String>
where
    CTX: ContextTr,
    CTX::Db: PrecompileDatabase,
{
    if transfer.target_address != UPGRADE_SEQUENCER_PRECOMPILE_ADDRESS {
        return Ok(revert("invalid transfer target address"));
    }

    if is_static {
        return Ok(revert("static calls are not allowed"));
    }

    let mut gas = Gas::new(gas_limit);

    if !gas.record_cost(PRECOMPILE_BASE_COST) {
        return Ok(revert("base cost is not covered"));
    }

    let update_delay: U256 = U256::from(60 * 60 * 24); // 24 hours

    let Ok(function_call) = UpgradeSequencerCalls::abi_decode(input) else {
        return Ok(revert("invalid input encoding"));
    };

    match function_call {
        UpgradeSequencerCalls::upgradeSequencerKey(call) => {
            let Ok(public_key) = PublicKey::nom_read_exact(&call.publicKey) else {
                return Ok(revert("invalid public key encoding"));
            };

            let Ok(signature) = Signature::nom_read_exact(&call.signature) else {
                return Ok(revert("invalid signature encoding"));
            };

            let Ok(sequencer_key) = context.db().sequencer_key() else {
                return Ok(revert("failed to read current sequencer key"));
            };

            if sequencer_key
                .verify_signature(&signature, &call.publicKey)
                .is_err()
            {
                return Ok(revert("invalid signature"));
            }

            let update_timestamp =
                context.block().timestamp().saturating_add(update_delay);
            let Ok(update_timestamp_i64): Result<i64, _> = update_timestamp.try_into()
            else {
                return Ok(revert("invalid update timestamp"));
            };

            context
                .db_mut()
                .store_sequencer_upgrade(SequencerUpgrade::SequencerRotation {
                    sequencer: public_key.clone(),
                    activation_timestamp: Timestamp::from(update_timestamp_i64),
                })
                .map_err(|e| e.to_string())?;

            let log_data = UpgradeSequencerKey {
                oldPublicKey: sequencer_key.to_b58check(),
                newPublicKey: public_key.to_b58check(),
                signature: signature.to_base58_check(),
            };
            let log = Log {
                address: UPGRADE_SEQUENCER_PRECOMPILE_ADDRESS,
                data: log_data.into_log_data(),
            };
            context.journal_mut().log(log);
        }
    }

    let result = InterpreterResult {
        result: InstructionResult::Return,
        gas,
        output: Bytes::new(),
    };
    Ok(result)
}
