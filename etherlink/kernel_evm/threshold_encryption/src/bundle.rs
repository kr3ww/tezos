use evm_execution::account_storage::EthereumAccountStorage;
use tezos_ethereum::tx_common::EthereumTransactionCommon;
use tezos_smart_rollup_host::runtime::Runtime;

use crate::{error::TpkeError, TpkeBundle};

pub fn unbundle<Host: Runtime>(
    host: &mut Host,
    evm_account_storage: &mut EthereumAccountStorage,
    bundle: &TpkeBundle,
) -> Result<EthereumTransactionCommon, TpkeError> {
    todo!()
}
