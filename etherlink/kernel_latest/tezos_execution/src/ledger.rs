// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! The Michelson ledger of the token module, over the Tezos accounts
//! keyspace.

use tezos_protocol::contract::Contract;
use tezos_smart_rollup_keyspace::KeySpace;
use tezosx_token::{AccountRef, Sink, Source, TezosHolder, TezosLedger, TokenError};
use tezosx_types::Mutez;

use crate::account_storage::TezosAccount;
use crate::context;

/// Why the Michelson ledger failed on its own.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AccountsLedgerError {
    /// Reading the balance of the debited holder.
    DebitRead,
    /// Writing the balance of the debited holder.
    DebitWrite,
    /// Reading the balance of the credited holder.
    CreditRead,
    /// Writing the balance of the credited holder.
    CreditWrite,
    /// Minting from a source that does not feed the Michelson ledger.
    UnsupportedSource(Source),
    /// Burning into a sink that the Michelson ledger does not feed.
    UnsupportedSink(Sink),
}

type Result<T> = core::result::Result<T, TokenError<Mutez, AccountsLedgerError>>;

/// The Michelson ledger: the balances of the accounts of a Tezos
/// accounts keyspace.
pub struct AccountsLedger<'a, K>(&'a mut K);

impl<'a, K: KeySpace> AccountsLedger<'a, K> {
    pub fn new(tez_accounts: &'a mut K) -> Self {
        Self(tez_accounts)
    }
}

fn debit_account(
    tez_accounts: &mut impl KeySpace,
    holder: &TezosHolder,
    account: &impl TezosAccount,
    amount: Mutez,
) -> Result<()> {
    let balance = account
        .balance(tez_accounts)
        .map_err(|_| TokenError::Backend(AccountsLedgerError::DebitRead))?;
    let new_balance =
        balance
            .checked_sub(amount)
            .map_err(|_| TokenError::BalanceTooLow {
                holder: AccountRef::Tezos(holder.clone()),
                balance,
                amount,
            })?;
    // Sanctioned account-balance write: this is where the seal sends every
    // debit on this ledger.
    #[allow(clippy::disallowed_methods)]
    account
        .set_balance(tez_accounts, &new_balance)
        .map_err(|_| TokenError::Backend(AccountsLedgerError::DebitWrite))
}

fn credit_account(
    tez_accounts: &mut impl KeySpace,
    holder: &TezosHolder,
    account: &impl TezosAccount,
    amount: Mutez,
) -> Result<()> {
    let balance = account
        .balance(tez_accounts)
        .map_err(|_| TokenError::Backend(AccountsLedgerError::CreditRead))?;
    let new_balance =
        balance
            .checked_add(amount)
            .map_err(|_| TokenError::BalanceOverflow {
                holder: AccountRef::Tezos(holder.clone()),
                balance,
                amount,
            })?;
    // Sanctioned account-balance write: this is where the seal sends every
    // credit on this ledger.
    #[allow(clippy::disallowed_methods)]
    account
        .set_balance(tez_accounts, &new_balance)
        .map_err(|_| TokenError::Backend(AccountsLedgerError::CreditWrite))
}

impl<K: KeySpace> TezosLedger for AccountsLedger<'_, K> {
    type Error = AccountsLedgerError;

    fn credit(&mut self, holder: &TezosHolder, amount: Mutez) -> Result<()> {
        let read_failure = |_| TokenError::Backend(AccountsLedgerError::CreditRead);
        let TezosHolder::Account(contract) = holder;
        match contract {
            Contract::Implicit(pkh) => {
                let account =
                    context::implicit_from_public_key_hash(pkh).map_err(read_failure)?;
                credit_account(self.0, holder, &account, amount)
            }
            Contract::Originated(kt1) => {
                let account = context::originated_from_kt1(kt1).map_err(read_failure)?;
                credit_account(self.0, holder, &account, amount)
            }
        }
    }

    fn debit(&mut self, holder: &TezosHolder, amount: Mutez) -> Result<()> {
        let read_failure = |_| TokenError::Backend(AccountsLedgerError::DebitRead);
        let TezosHolder::Account(contract) = holder;
        match contract {
            Contract::Implicit(pkh) => {
                let account =
                    context::implicit_from_public_key_hash(pkh).map_err(read_failure)?;
                debit_account(self.0, holder, &account, amount)
            }
            Contract::Originated(kt1) => {
                let account = context::originated_from_kt1(kt1).map_err(read_failure)?;
                debit_account(self.0, holder, &account, amount)
            }
        }
    }

    fn record_mint(&mut self, source: &Source, _amount: Mutez) -> Result<()> {
        match source {
            Source::L1Deposit => Err(TokenError::Backend(
                AccountsLedgerError::UnsupportedSource(*source),
            )),
        }
    }

    fn record_burn(&mut self, sink: &Sink, _amount: Mutez) -> Result<()> {
        match sink {
            Sink::UnclaimedDaFee | Sink::FailedDeposit => Err(TokenError::Backend(
                AccountsLedgerError::UnsupportedSink(*sink),
            )),
        }
    }
}

#[cfg(test)]
mod tests {
    #![allow(clippy::disallowed_methods)]
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_evm_runtime::runtime_keyspaces::RuntimeKeyspaces;
    use tezosx_token::{Giver, Receiver, Token};

    use super::*;

    const ALICE: &str = "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx";
    const KT1: &str = "KT1RJ6PbjHpwc3M5rw5s2Nbmefwbuwbdxton";

    fn mutez(amount: u64) -> Mutez {
        Mutez::try_from(amount).unwrap()
    }

    fn funded_implicit(
        tez_accounts: &mut impl KeySpace,
        amount: u64,
    ) -> (TezosHolder, impl TezosAccount) {
        let contract = Contract::from_b58check(ALICE).unwrap();
        let account = context::implicit_from_contract(&contract).unwrap();
        account.allocate(tez_accounts).unwrap();
        account.set_balance(tez_accounts, &mutez(amount)).unwrap();
        (TezosHolder::Account(contract), account)
    }

    fn originated() -> (TezosHolder, impl TezosAccount) {
        let contract = Contract::from_b58check(KT1).unwrap();
        let account = context::originated_from_contract(&contract).unwrap();
        (TezosHolder::Account(contract), account)
    }

    #[test]
    fn transfer_moves_the_balance_between_accounts() {
        let mut host = MockKernelHost::default();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let (alice, alice_account) = funded_implicit(rk.tez_accounts_mut(), 100);
        let (contract, contract_account) = originated();

        Token::transfer_mutez(
            &mut AccountsLedger::new(rk.tez_accounts_mut()),
            Giver::Holder(alice),
            Receiver::Holder(contract),
            mutez(30),
        )
        .unwrap();

        assert_eq!(alice_account.balance(rk.tez_accounts()).unwrap(), mutez(70));
        assert_eq!(
            contract_account.balance(rk.tez_accounts()).unwrap(),
            mutez(30)
        );
    }

    #[test]
    fn a_giver_that_cannot_pay_is_reported_with_its_balance() {
        let mut host = MockKernelHost::default();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let (alice, _) = funded_implicit(rk.tez_accounts_mut(), 5);
        let (contract, contract_account) = originated();

        let error = Token::transfer_mutez(
            &mut AccountsLedger::new(rk.tez_accounts_mut()),
            Giver::Holder(alice.clone()),
            Receiver::Holder(contract),
            mutez(6),
        )
        .unwrap_err();

        assert_eq!(
            error,
            TokenError::BalanceTooLow {
                holder: AccountRef::Tezos(alice),
                balance: mutez(5),
                amount: mutez(6),
            }
        );
        assert_eq!(
            contract_account.balance(rk.tez_accounts()).unwrap(),
            Mutez::ZERO
        );
    }

    #[test]
    fn evm_sources_and_sinks_are_refused() {
        let mut host = MockKernelHost::default();
        let mut rk = RuntimeKeyspaces::init(&mut host).unwrap();
        let (alice, _) = funded_implicit(rk.tez_accounts_mut(), 5);

        let mint = Token::transfer_mutez(
            &mut AccountsLedger::new(rk.tez_accounts_mut()),
            Giver::Mint(Source::L1Deposit),
            Receiver::Holder(alice.clone()),
            mutez(1),
        )
        .unwrap_err();
        let burn = Token::transfer_mutez(
            &mut AccountsLedger::new(rk.tez_accounts_mut()),
            Giver::Holder(alice),
            Receiver::Burn(Sink::FailedDeposit),
            mutez(1),
        )
        .unwrap_err();

        assert_eq!(
            mint,
            TokenError::Backend(AccountsLedgerError::UnsupportedSource(
                Source::L1Deposit
            ))
        );
        assert_eq!(
            burn,
            TokenError::Backend(AccountsLedgerError::UnsupportedSink(
                Sink::FailedDeposit
            ))
        );
    }
}
