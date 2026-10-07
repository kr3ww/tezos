// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! The EVM ledger as the kernel sees it outside a transaction.

use revm::primitives::U256;
use tezos_ethereum::keyspace::KeySpaceExtU256;
use tezos_evm_runtime::runtime_keyspaces::RuntimeKeyspaces;
use tezos_evm_runtime::safe_storage::TransactionalHost;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_smart_rollup_keyspace::{KeySpace, KeySpaceLoader};
use tezosx_token::{AccountRef, EvmHolder, EvmLedger, Sink, Source, TokenError};
use tezosx_types::Wei;

use crate::error::EvmDbError;
use crate::helpers::legacy::{alloy_to_u256, h160_to_alloy, u256_to_alloy};
use crate::storage::fees::{read_da_fees_pot, update_burned_fees, DA_FEES_POT};
use crate::storage::world_state_handler::StorageAccount;

/// The block-level EVM ledger: the balances as the kernel moves them
/// between transactions — the fee pre-charge, the settlement that follows
/// it.
///
/// `Host: TransactionalHost` is structural rather than a convenience: the
/// handle must be built over a SafeStorage mirror, so every write of this
/// ledger, keyspace and host paths alike, lands in a mirror a revert
/// discards. A handle over the live host cannot build the ledger at all.
/// The bound does not say which mirror: that it is the block's, and that
/// its roots cover what the ledger writes, belongs to the site that opens
/// it. In-transaction moves are revm's, journalled and committed through
/// its own funnel; they do not come through here.
pub struct BlockScope<'a, 'host, Host: KeySpaceLoader>(
    &'a mut RuntimeKeyspaces<'host, Host>,
);

impl<'a, 'host, Host> BlockScope<'a, 'host, Host>
where
    Host: TransactionalHost + KeySpaceLoader,
{
    pub fn new(rk: &'a mut RuntimeKeyspaces<'host, Host>) -> Self {
        Self(rk)
    }
}

impl<Host> BlockScope<'_, '_, Host>
where
    Host: TransactionalHost + KeySpaceLoader,
{
    /// Fails unless the DA-fee container is empty.
    ///
    /// The container lives for one transaction: the pre-charge fills it
    /// and the settlement drains it, so anything left after the
    /// settlement is a mis-split. If its lifetime changes, this check
    /// moves with it.
    pub fn ensure_da_fees_drained(&self) -> Result<(), TokenError<Wei>> {
        let balance = read_da_fees_pot(self.0.eth_accounts())
            .map_err(|e| as_token_error(&EvmHolder::DaFees, e))?;
        if balance.is_zero() {
            Ok(())
        } else {
            Err(TokenError::NotDrained {
                holder: AccountRef::Evm(EvmHolder::DaFees),
                balance: wei(balance),
            })
        }
    }
}

/// Add `amount` to the DA-fee pot.
///
/// Module-private, like the account writers it sits beside: moving
/// value on the pot carries the same authority as a balance write, so
/// the ledger below is the only thing that can name it.
fn add_to_da_fees_pot(
    eth_accounts: &mut impl KeySpace,
    amount: U256,
) -> Result<(), EvmDbError> {
    let current = read_da_fees_pot(eth_accounts)?;
    let new = current
        .checked_add(amount)
        .ok_or(EvmDbError::BalanceOverflow { current, amount })?;
    Ok(eth_accounts.store_evm_u256_le(&DA_FEES_POT, new)?)
}

/// Take `amount` off the DA-fee pot, removing its key when that empties
/// it — see [`DA_FEES_POT`] for why the drained pot leaves no trace.
fn sub_from_da_fees_pot(
    eth_accounts: &mut impl KeySpace,
    amount: U256,
) -> Result<(), EvmDbError> {
    let current = read_da_fees_pot(eth_accounts)?;
    let new = current
        .checked_sub(amount)
        .ok_or(EvmDbError::BalanceUnderflow { current, amount })?;
    if new.is_zero() {
        eth_accounts.delete(&DA_FEES_POT);
        return Ok(());
    }
    Ok(eth_accounts.store_evm_u256_le(&DA_FEES_POT, new)?)
}

fn wei(amount: U256) -> Wei {
    Wei::from_u256(alloy_to_u256(&amount))
}

fn evm_u256(amount: Wei) -> U256 {
    u256_to_alloy(&amount.as_u256())
}

/// Report a storage failure in the token module's terms. The two balance
/// bounds have a name there; nothing else does.
fn as_token_error(holder: &EvmHolder, err: EvmDbError) -> TokenError<Wei> {
    match err {
        EvmDbError::BalanceUnderflow { current, amount } => TokenError::BalanceTooLow {
            holder: AccountRef::Evm(*holder),
            balance: wei(current),
            amount: wei(amount),
        },
        EvmDbError::BalanceOverflow { current, amount } => TokenError::BalanceOverflow {
            holder: AccountRef::Evm(*holder),
            balance: wei(current),
            amount: wei(amount),
        },
        other => TokenError::Backend(other.to_string()),
    }
}

impl<Host> EvmLedger for BlockScope<'_, '_, Host>
where
    Host: StorageV1 + TransactionalHost + KeySpaceLoader,
{
    // Sanctioned account-balance write: this is where the seal sends
    // every credit on this ledger.
    #[allow(clippy::disallowed_methods)]
    fn credit(&mut self, holder: &EvmHolder, amount: Wei) -> Result<(), TokenError<Wei>> {
        let amount = evm_u256(amount);
        match holder {
            EvmHolder::Account(address) => {
                let mut account = StorageAccount::from_address(&h160_to_alloy(address))
                    .map_err(|e| as_token_error(holder, e.into()))?;
                account
                    .add_balance(self.0.eth_accounts_mut(), amount)
                    .map_err(|e| as_token_error(holder, e))
            }
            EvmHolder::DaFees => add_to_da_fees_pot(self.0.eth_accounts_mut(), amount)
                .map_err(|e| as_token_error(holder, e)),
        }
    }

    // Sanctioned account-balance write, as for `credit`.
    #[allow(clippy::disallowed_methods)]
    fn debit(&mut self, holder: &EvmHolder, amount: Wei) -> Result<(), TokenError<Wei>> {
        let amount = evm_u256(amount);
        match holder {
            EvmHolder::Account(address) => {
                let mut account = StorageAccount::from_address(&h160_to_alloy(address))
                    .map_err(|e| as_token_error(holder, e.into()))?;
                account
                    .sub_balance(self.0.eth_accounts_mut(), amount)
                    .map_err(|e| as_token_error(holder, e))
            }
            EvmHolder::DaFees => sub_from_da_fees_pot(self.0.eth_accounts_mut(), amount)
                .map_err(|e| as_token_error(holder, e)),
        }
    }

    fn record_mint(
        &mut self,
        source: &Source,
        _amount: Wei,
    ) -> Result<(), TokenError<Wei>> {
        match source {
            Source::L1Deposit => Err(TokenError::Backend(format!(
                "{source:?} is not minted in the block's scope"
            ))),
        }
    }

    // Sanctioned write of the burned-fees record: the burns made through
    // Token are recorded here.
    #[allow(clippy::disallowed_methods)]
    fn record_burn(&mut self, sink: &Sink, amount: Wei) -> Result<(), TokenError<Wei>> {
        match sink {
            Sink::UnclaimedDaFee => {
                update_burned_fees(self.0.host_mut(), evm_u256(amount))
                    .map_err(|e| TokenError::Backend(e.to_string()))
            }
            Sink::FailedDeposit => Err(TokenError::Backend(format!(
                "{sink:?} is not recorded in the block's scope"
            ))),
        }
    }
}

#[cfg(test)]
mod tests {
    #![allow(clippy::disallowed_methods)]

    use primitive_types::{H160, U256 as LegacyU256};
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_evm_runtime::runtime_keyspaces::{
        MockRuntimeKeyspaces, ETH_ACCOUNTS_ROOT_PATH,
    };
    use tezos_evm_runtime::safe_storage::SafeStorage;
    use tezosx_token::{Giver, Receiver, Token};

    use super::*;
    use crate::storage::fees::{read_burned_fees, read_da_fees_pot};
    use crate::storage::world_state_handler::AccountInfo;

    fn holder(byte: u8) -> EvmHolder {
        EvmHolder::Account(H160::from([byte; 20]))
    }

    fn amount(wei: u64) -> Wei {
        Wei::from_u256(LegacyU256::from(wei))
    }

    fn block_mirror(host: &mut MockKernelHost) -> SafeStorage<&mut MockKernelHost> {
        let mut safe_host = SafeStorage {
            host,
            world_states: vec![],
        };
        safe_host.start().unwrap();
        safe_host
    }

    fn fund<Host: KeySpaceLoader>(
        rk: &mut RuntimeKeyspaces<'_, Host>,
        holder: &EvmHolder,
        balance: u64,
    ) {
        let EvmHolder::Account(address) = holder else {
            panic!("only accounts are funded through the account map")
        };
        let mut account = StorageAccount::from_address(&h160_to_alloy(address)).unwrap();
        account
            .set_info_without_code(
                rk.eth_accounts_mut(),
                AccountInfo {
                    balance: U256::from(balance),
                    ..AccountInfo::default()
                },
            )
            .unwrap();
    }

    fn balance_of<Host: KeySpaceLoader>(
        rk: &mut RuntimeKeyspaces<'_, Host>,
        holder: &EvmHolder,
    ) -> U256 {
        let EvmHolder::Account(address) = holder else {
            panic!("the pot is read with `read_da_fees_pot`")
        };
        StorageAccount::from_address(&h160_to_alloy(address))
            .unwrap()
            .info(rk.eth_accounts_mut())
            .unwrap()
            .balance
    }

    #[test]
    fn a_transfer_between_accounts_moves_the_balances() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);
        let bob = holder(2);
        fund(&mut rk, &alice, 100);

        Token::transfer_wei(
            &mut BlockScope::new(&mut rk),
            Giver::Holder(alice),
            Receiver::Holder(bob),
            amount(30),
        )
        .unwrap();

        assert_eq!(balance_of(&mut rk, &alice), U256::from(70));
        assert_eq!(balance_of(&mut rk, &bob), U256::from(30));
    }

    #[test]
    fn the_l1_deposit_is_minted_in_no_block_scope() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);

        assert!(Token::transfer_wei(
            &mut BlockScope::new(&mut rk),
            Giver::Mint(Source::L1Deposit),
            Receiver::Holder(alice),
            amount(30),
        )
        .is_err());
        assert_eq!(balance_of(&mut rk, &alice), U256::ZERO);
    }

    #[test]
    fn a_failed_deposit_is_burned_in_no_block_scope() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);
        fund(&mut rk, &alice, 100);

        assert!(Token::transfer_wei(
            &mut BlockScope::new(&mut rk),
            Giver::Holder(alice),
            Receiver::Burn(Sink::FailedDeposit),
            amount(30),
        )
        .is_err());
    }

    #[test]
    fn transfer_fills_pot_from_payer() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);
        fund(&mut rk, &alice, 100);

        Token::transfer_wei(
            &mut BlockScope::new(&mut rk),
            Giver::Holder(alice),
            Receiver::Holder(EvmHolder::DaFees),
            amount(40),
        )
        .unwrap();

        assert_eq!(balance_of(&mut rk, &alice), U256::from(60));
        assert_eq!(read_da_fees_pot(rk.eth_accounts()).unwrap(), U256::from(40));
    }

    #[test]
    fn a_drained_pot_passes_the_drain_check() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);
        let bob = holder(2);
        fund(&mut rk, &alice, 100);

        let mut ledger = BlockScope::new(&mut rk);
        Token::transfer_wei(
            &mut ledger,
            Giver::Holder(alice),
            Receiver::Holder(EvmHolder::DaFees),
            amount(40),
        )
        .unwrap();
        Token::transfer_wei(
            &mut ledger,
            Giver::Holder(EvmHolder::DaFees),
            Receiver::Holder(bob),
            amount(40),
        )
        .unwrap();

        assert_eq!(ledger.ensure_da_fees_drained(), Ok(()));
    }

    #[test]
    fn a_pot_left_with_a_residue_fails_the_drain_check() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);
        let bob = holder(2);
        fund(&mut rk, &alice, 100);

        let mut ledger = BlockScope::new(&mut rk);
        Token::transfer_wei(
            &mut ledger,
            Giver::Holder(alice),
            Receiver::Holder(EvmHolder::DaFees),
            amount(40),
        )
        .unwrap();
        Token::transfer_wei(
            &mut ledger,
            Giver::Holder(EvmHolder::DaFees),
            Receiver::Holder(bob),
            amount(39),
        )
        .unwrap();

        assert_eq!(
            ledger.ensure_da_fees_drained(),
            Err(TokenError::NotDrained {
                holder: AccountRef::Evm(EvmHolder::DaFees),
                balance: amount(1),
            })
        );
    }

    #[test]
    fn burn_drain_reaches_the_counter() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);
        fund(&mut rk, &alice, 100);

        let mut ledger = BlockScope::new(&mut rk);
        Token::transfer_wei(
            &mut ledger,
            Giver::Holder(alice),
            Receiver::Holder(EvmHolder::DaFees),
            amount(40),
        )
        .unwrap();
        Token::transfer_wei(
            &mut ledger,
            Giver::Holder(EvmHolder::DaFees),
            Receiver::Burn(Sink::UnclaimedDaFee),
            amount(40),
        )
        .unwrap();

        assert_eq!(read_da_fees_pot(rk.eth_accounts()).unwrap(), U256::ZERO);
        assert_eq!(read_burned_fees(rk.host()), U256::from(40));
        assert_eq!(balance_of(&mut rk, &alice), U256::from(60));
    }

    #[test]
    fn revert_restores_pot_and_payer() {
        let mut host = MockKernelHost::default();
        let alice = holder(1);
        fund(
            &mut MockRuntimeKeyspaces::init(&mut host).unwrap(),
            &alice,
            100,
        );

        let mut safe_host = SafeStorage {
            host: &mut host,
            world_states: vec![ETH_ACCOUNTS_ROOT_PATH.into()],
        };
        safe_host.start().unwrap();
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        Token::transfer_wei(
            &mut BlockScope::new(&mut rk),
            Giver::Holder(alice),
            Receiver::Holder(EvmHolder::DaFees),
            amount(40),
        )
        .unwrap();
        assert_eq!(read_da_fees_pot(rk.eth_accounts()).unwrap(), U256::from(40));
        drop(rk);

        safe_host.revert().unwrap();

        let mut rk = MockRuntimeKeyspaces::init(&mut host).unwrap();
        assert_eq!(read_da_fees_pot(rk.eth_accounts()).unwrap(), U256::ZERO);
        assert_eq!(balance_of(&mut rk, &alice), U256::from(100));
    }

    #[test]
    fn short_payer_reports_balance_too_low() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let alice = holder(1);
        fund(&mut rk, &alice, 10);

        let error = Token::transfer_wei(
            &mut BlockScope::new(&mut rk),
            Giver::Holder(alice),
            Receiver::Holder(EvmHolder::DaFees),
            amount(11),
        )
        .unwrap_err();

        assert_eq!(
            error,
            TokenError::BalanceTooLow {
                holder: AccountRef::Evm(alice),
                balance: amount(10),
                amount: amount(11),
            }
        );
        assert_eq!(read_da_fees_pot(rk.eth_accounts()).unwrap(), U256::ZERO);
    }

    #[test]
    fn an_empty_pot_cannot_pay_the_sequencer() {
        let mut host = MockKernelHost::default();
        let mut safe_host = block_mirror(&mut host);
        let mut rk = RuntimeKeyspaces::init(&mut safe_host).unwrap();
        let sequencer = holder(9);

        let error = Token::transfer_wei(
            &mut BlockScope::new(&mut rk),
            Giver::Holder(EvmHolder::DaFees),
            Receiver::Holder(sequencer),
            amount(1),
        )
        .unwrap_err();

        assert_eq!(
            error,
            TokenError::BalanceTooLow {
                holder: AccountRef::Evm(EvmHolder::DaFees),
                balance: amount(0),
                amount: amount(1),
            }
        );
        assert_eq!(balance_of(&mut rk, &sequencer), U256::ZERO);
    }

    #[test]
    fn the_pot_fills_and_drains() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).unwrap();
        let eth_accounts = rk.eth_accounts_mut();

        add_to_da_fees_pot(eth_accounts, U256::from(7)).unwrap();
        add_to_da_fees_pot(eth_accounts, U256::from(5)).unwrap();
        assert_eq!(read_da_fees_pot(eth_accounts).unwrap(), U256::from(12));

        sub_from_da_fees_pot(eth_accounts, U256::from(12)).unwrap();
        assert_eq!(read_da_fees_pot(eth_accounts).unwrap(), U256::ZERO);
    }

    #[test]
    fn a_full_drain_removes_the_key() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).unwrap();
        let eth_accounts = rk.eth_accounts_mut();

        add_to_da_fees_pot(eth_accounts, U256::from(9)).unwrap();
        assert!(eth_accounts.get(&DA_FEES_POT).is_some());

        sub_from_da_fees_pot(eth_accounts, U256::from(4)).unwrap();
        assert!(
            eth_accounts.get(&DA_FEES_POT).is_some(),
            "a partial drain leaves the remainder"
        );

        sub_from_da_fees_pot(eth_accounts, U256::from(5)).unwrap();
        // Nothing left behind: the keyspace hash, which feeds
        // `state_root`, is the same as if the pot had never been used.
        assert!(eth_accounts.get(&DA_FEES_POT).is_none());
    }

    #[test]
    fn the_pot_refuses_to_overflow() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).unwrap();
        let eth_accounts = rk.eth_accounts_mut();

        add_to_da_fees_pot(eth_accounts, U256::MAX).unwrap();
        assert!(matches!(
            add_to_da_fees_pot(eth_accounts, U256::from(1)),
            Err(EvmDbError::BalanceOverflow { .. })
        ));
        assert_eq!(read_da_fees_pot(eth_accounts).unwrap(), U256::MAX);
    }

    #[test]
    fn pot_refuses_overdraw() {
        let mut host = MockKernelHost::default();
        let mut rk = MockRuntimeKeyspaces::init(&mut host).unwrap();
        let eth_accounts = rk.eth_accounts_mut();

        add_to_da_fees_pot(eth_accounts, U256::from(3)).unwrap();
        assert!(matches!(
            sub_from_da_fees_pot(eth_accounts, U256::from(4)),
            Err(EvmDbError::BalanceUnderflow { .. })
        ));
        assert_eq!(read_da_fees_pot(eth_accounts).unwrap(), U256::from(3));
    }
}
