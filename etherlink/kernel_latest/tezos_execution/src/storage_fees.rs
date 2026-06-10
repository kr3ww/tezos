// SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

//! Storage-fee accounting: charges the cost of the storage
//! allocated by a manager operation to its source and records
//! the matching balance updates on the receipt.

use num_bigint::{BigInt, BigUint, TryFromBigIntError};
use num_traits::{ops::checked::CheckedSub, Zero};
use tezos_data_encoding::types::Zarith;
use tezos_protocol::contract::Contract;
use tezos_smart_rollup_host::storage::StorageV1;
use tezos_tezlink::operation::{OriginationContent, RevealContent, TransferContent};
use tezos_tezlink::operation_result::{
    ApplyOperationError, Balance, BalanceUpdate, ContentResult, EventContent,
    EventSuccess, InternalContentWithMetadata, InternalOperationSum, OperationKind,
    OriginationSuccess, RevealSuccess, TransferError, TransferSuccess, TransferTarget,
    UpdateOrigin,
};

use crate::account_storage::TezlinkAccount;
use crate::burn_tez;

// Values from src/proto_023_PtSeouLo/lib_parameters/default_parameters.ml.
pub const COST_PER_BYTES: u64 = 250;
pub const ORIGINATION_SIZE: u64 = 257;
pub const HARD_STORAGE_LIMIT_PER_OPERATION: u64 = 60_000;

/// Burns the cost of `nb_consumed_bytes` bytes from the payer and
/// returns the associated balance updates. Subtracts
/// `consumed_bytes` from `storage_limit_remaining`, refusing to
/// go negative.
fn burn_storage_fee<Host: StorageV1>(
    host: &mut Host,
    payer: &impl TezlinkAccount,
    storage_limit_remaining: &mut BigUint,
    nb_consumed_bytes: &Zarith,
) -> Result<Vec<BalanceUpdate>, ApplyOperationError> {
    let nb_consumed_bytes = BigUint::try_from(&nb_consumed_bytes.0).map_err(
        |e: num_bigint::TryFromBigIntError<()>| {
            ApplyOperationError::Transfer(TransferError::FailedToComputeBalanceUpdate(
                e.to_string(),
            ))
        },
    )?;

    *storage_limit_remaining = storage_limit_remaining
        .checked_sub(&nb_consumed_bytes)
        .ok_or(ApplyOperationError::OperationQuotaExceeded)?;

    let to_burn = BigUint::from(COST_PER_BYTES) * nb_consumed_bytes;
    if to_burn.is_zero() {
        return Ok(vec![]);
    }
    burn_tez(host, payer, &to_burn).map_err(|err| match err {
        TransferError::BalanceTooLow(btl) => {
            ApplyOperationError::CannotPayStorageFee(btl)
        }
        other => ApplyOperationError::Transfer(other),
    })?;
    compute_storage_balance_updates(payer.contract(), to_burn).map_err(|e| {
        ApplyOperationError::Transfer(TransferError::FailedToComputeBalanceUpdate(
            e.to_string(),
        ))
    })
}

/// Charge `mutez_cost` against the payer at the top-level Michelson
/// burn — the channel that absorbs storage costs delegated upward
/// from inner CRAC sub-executions (`X-Tezos-Storage-Cost` header) or
/// from inner alias materializations
/// (`AliasResolution::delegated_storage_cost`).
///
/// Mechanics:
/// - The byte-equivalent is `mutez_cost / COST_PER_BYTES`, exact in
///   practice because all delegated costs originate as
///   `bytes × COST_PER_BYTES` on the callee side. A `debug_assert`
///   pins the invariant in debug builds; release builds round down
///   (the worst-case drift is `COST_PER_BYTES - 1` mutez, irrelevant
///   in practice).
/// - The byte-equivalent is deducted from `storage_limit_remaining`;
///   overshoot raises `OperationQuotaExceeded`.
/// - The mutez is burned against the payer's balance via the same
///   path as `burn_storage_fee`; insufficient balance raises
///   `CannotPayStorageFee`. The returned balance updates carry the
///   standard `Debited(payer) / Credited(StorageFees)` pair.
///
/// No-op on `mutez_cost == 0`.
pub fn burn_received_storage_cost<Host: StorageV1>(
    host: &mut Host,
    payer: &impl TezlinkAccount,
    storage_limit_remaining: &mut BigUint,
    mutez_cost: u64,
) -> Result<Vec<BalanceUpdate>, ApplyOperationError> {
    if mutez_cost == 0 {
        return Ok(vec![]);
    }
    debug_assert_eq!(
        mutez_cost % COST_PER_BYTES,
        0,
        "received storage cost {mutez_cost} is not a multiple of COST_PER_BYTES \
         ({COST_PER_BYTES}); a Michelson-emitted cost is always bytes × COST_PER_BYTES, \
         so a non-multiple signals a foreign-runtime delegation that does not honour \
         the contract"
    );
    let bytes = mutez_cost / COST_PER_BYTES;
    burn_storage_fee(
        host,
        payer,
        storage_limit_remaining,
        &Zarith(BigInt::from(bytes)),
    )
}

/// Prepares balance updates when accounting storage fees in the format expected by the Tezos operation.
fn compute_storage_balance_updates(
    source_contract: Contract,
    fee: BigUint,
) -> Result<Vec<BalanceUpdate>, TryFromBigIntError<BigInt>> {
    if fee.is_zero() {
        return Ok(vec![]);
    };
    let source_delta = BigInt::from_biguint(num_bigint::Sign::Minus, fee.clone());
    let block_fees = BigInt::from_biguint(num_bigint::Sign::Plus, fee);

    let source_update = BalanceUpdate {
        balance: Balance::Account(source_contract),
        changes: source_delta.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    let block_fees = BalanceUpdate {
        balance: Balance::StorageFees,
        changes: block_fees.try_into()?,
        update_origin: UpdateOrigin::BlockApplication,
    };

    Ok(vec![source_update, block_fees])
}

/// Per-`OperationKind` storage-burn behaviour. Each implementation
/// describes how the payer is charged for the storage allocated by a
/// successful operation of that kind, and how the resulting balance
/// updates are recorded on the operation's success structure.
///
/// The receiver (`success`) is reached only when the operation's
/// [`ContentResult`] is `Applied`; non-Applied content results are
/// skipped at the dispatch layer, so implementations never see them.
pub trait StorageFeesBurn: OperationKind {
    fn burn_storage_fees<Host: StorageV1>(
        host: &mut Host,
        payer: &impl TezlinkAccount,
        storage_limit_remaining: &mut BigUint,
        success: &mut Self::Success,
    ) -> Result<(), ApplyOperationError>;

    /// Compute, in mutez, the storage cost of `success` without
    /// mutating the receipt, without debiting the payer, and without
    /// consuming `storage_limit`. Sister of `burn_storage_fees` for
    /// the delegation paths where the cost is reported to a foreign
    /// caller (`X-Tezos-Storage-Cost` header, `alias_storage_cost`)
    /// rather than burned locally.
    ///
    /// Saturating at `u64::MAX` on overflow — practically unreachable
    /// since `paid_storage_size_diff` is bounded by
    /// `HARD_STORAGE_LIMIT_PER_OPERATION` (60_000) bytes per op and
    /// `COST_PER_BYTES = 250` mutez, but `u64::try_from` may
    /// theoretically fail and we want a defined fall-through.
    fn compute_storage_fees(success: &Self::Success) -> u64;
}

impl StorageFeesBurn for TransferContent {
    fn burn_storage_fees<Host: StorageV1>(
        host: &mut Host,
        payer: &impl TezlinkAccount,
        storage_limit_remaining: &mut BigUint,
        success: &mut TransferTarget,
    ) -> Result<(), ApplyOperationError> {
        let TransferTarget::ToContrat(success) = success;
        let updates = burn_for_transfer(host, payer, storage_limit_remaining, success)?;
        success.balance_updates = updates;
        Ok(())
    }

    fn compute_storage_fees(success: &TransferTarget) -> u64 {
        let TransferTarget::ToContrat(success) = success;
        let mut cost = mutez_from_bytes(&success.paid_storage_size_diff);
        if success.allocated_destination_contract {
            cost = cost.saturating_add(ORIGINATION_SIZE.saturating_mul(COST_PER_BYTES));
        }
        cost
    }
}

impl StorageFeesBurn for OriginationContent {
    fn burn_storage_fees<Host: StorageV1>(
        host: &mut Host,
        payer: &impl TezlinkAccount,
        storage_limit_remaining: &mut BigUint,
        success: &mut OriginationSuccess,
    ) -> Result<(), ApplyOperationError> {
        let updates =
            burn_for_origination(host, payer, storage_limit_remaining, success)?;
        success.balance_updates = updates;
        Ok(())
    }

    fn compute_storage_fees(success: &OriginationSuccess) -> u64 {
        mutez_from_bytes(&success.paid_storage_size_diff)
            .saturating_add(ORIGINATION_SIZE.saturating_mul(COST_PER_BYTES))
    }
}

impl StorageFeesBurn for RevealContent {
    fn burn_storage_fees<Host: StorageV1>(
        _host: &mut Host,
        _payer: &impl TezlinkAccount,
        _storage_limit_remaining: &mut BigUint,
        _success: &mut RevealSuccess,
    ) -> Result<(), ApplyOperationError> {
        Ok(())
    }

    fn compute_storage_fees(_success: &RevealSuccess) -> u64 {
        0
    }
}

impl StorageFeesBurn for EventContent {
    fn burn_storage_fees<Host: StorageV1>(
        _host: &mut Host,
        _payer: &impl TezlinkAccount,
        _storage_limit_remaining: &mut BigUint,
        _success: &mut EventSuccess,
    ) -> Result<(), ApplyOperationError> {
        Ok(())
    }

    fn compute_storage_fees(_success: &EventSuccess) -> u64 {
        0
    }
}

/// Convert a byte count (as a `Zarith` field of a receipt) into the
/// mutez cost of that many bytes at the standard `COST_PER_BYTES`
/// rate. Saturating on `u64` overflow.
fn mutez_from_bytes(bytes: &Zarith) -> u64 {
    BigUint::try_from(&bytes.0)
        .ok()
        .and_then(|n| u64::try_from(n).ok())
        .unwrap_or(u64::MAX)
        .saturating_mul(COST_PER_BYTES)
}

/// Charge the payer for the storage allocated by `content`, when its
/// status is `Applied`. No-op on every other status: a non-Applied
/// content result records work that did not allocate anything (Failed,
/// Skipped) or that has been rolled back (BackTracked).
pub fn burn_content_storage_fees<Host: StorageV1, M: StorageFeesBurn>(
    host: &mut Host,
    payer: &impl TezlinkAccount,
    storage_limit_remaining: &mut BigUint,
    content: &mut ContentResult<M>,
) -> Result<(), ApplyOperationError> {
    match content {
        ContentResult::Applied(success) => {
            M::burn_storage_fees(host, payer, storage_limit_remaining, success)
        }
        _ => Ok(()),
    }
}

fn burn_internal_meta_storage_fees<Host: StorageV1, M: StorageFeesBurn>(
    host: &mut Host,
    payer: &impl TezlinkAccount,
    storage_limit_remaining: &mut BigUint,
    meta: &mut InternalContentWithMetadata<M>,
) -> Result<(), ApplyOperationError> {
    burn_content_storage_fees(host, payer, storage_limit_remaining, &mut meta.result)
}

/// Charge the payer for the storage allocated by a single internal
/// operation, dispatching on its [`InternalOperationSum`] variant.
pub fn burn_internal_op_storage_fees<Host: StorageV1>(
    host: &mut Host,
    payer: &impl TezlinkAccount,
    storage_limit_remaining: &mut BigUint,
    op: &mut InternalOperationSum,
) -> Result<(), ApplyOperationError> {
    match op {
        InternalOperationSum::Transfer(meta) => {
            burn_internal_meta_storage_fees(host, payer, storage_limit_remaining, meta)
        }
        InternalOperationSum::Origination(meta) => {
            burn_internal_meta_storage_fees(host, payer, storage_limit_remaining, meta)
        }
        InternalOperationSum::Event(meta) => {
            burn_internal_meta_storage_fees(host, payer, storage_limit_remaining, meta)
        }
    }
}

/// Compute, in mutez, the storage cost a `content` would burn if it
/// were submitted to [`burn_content_storage_fees`]. No mutation. Used
/// by the delegation paths where the callee reports its cost to a
/// caller (e.g. `X-Tezos-Storage-Cost` header) instead of burning
/// locally. Returns 0 on every non-Applied content result.
pub fn compute_content_storage_fees<M: StorageFeesBurn>(
    content: &ContentResult<M>,
) -> u64 {
    match content {
        ContentResult::Applied(success) => M::compute_storage_fees(success),
        _ => 0,
    }
}

fn compute_internal_meta_storage_fees<M: StorageFeesBurn>(
    meta: &InternalContentWithMetadata<M>,
) -> u64 {
    compute_content_storage_fees(&meta.result)
}

/// Compute, in mutez, the storage cost a single internal operation
/// would burn — sister of [`burn_internal_op_storage_fees`]. No
/// mutation. Dispatches on [`InternalOperationSum`].
pub fn compute_internal_op_storage_fees(op: &InternalOperationSum) -> u64 {
    match op {
        InternalOperationSum::Transfer(meta) => compute_internal_meta_storage_fees(meta),
        InternalOperationSum::Origination(meta) => {
            compute_internal_meta_storage_fees(meta)
        }
        InternalOperationSum::Event(meta) => compute_internal_meta_storage_fees(meta),
    }
}

/// Charge the source for the storage allocated by a successful
/// transfer to a contract, plus the contract slot when the
/// transfer freshly allocates the destination.
fn burn_for_transfer<Host: StorageV1>(
    host: &mut Host,
    payer: &impl TezlinkAccount,
    storage_limit_remaining: &mut BigUint,
    success: &TransferSuccess,
) -> Result<Vec<BalanceUpdate>, ApplyOperationError> {
    let mut updates = burn_storage_fee(
        host,
        payer,
        storage_limit_remaining,
        &success.paid_storage_size_diff,
    )?;
    updates.extend(success.balance_updates.iter().cloned());
    if success.allocated_destination_contract {
        updates.extend(burn_storage_fee(
            host,
            payer,
            storage_limit_remaining,
            &ORIGINATION_SIZE.into(),
        )?);
    }
    Ok(updates)
}

/// Charge the source for the storage allocated by a successful
/// origination: the initial content of the contract and the
/// contract slot itself.
fn burn_for_origination<Host: StorageV1>(
    host: &mut Host,
    payer: &impl TezlinkAccount,
    storage_limit_remaining: &mut BigUint,
    success: &OriginationSuccess,
) -> Result<Vec<BalanceUpdate>, ApplyOperationError> {
    let mut updates = burn_storage_fee(
        host,
        payer,
        storage_limit_remaining,
        &success.paid_storage_size_diff,
    )?;
    updates.extend(burn_storage_fee(
        host,
        payer,
        storage_limit_remaining,
        &ORIGINATION_SIZE.into(),
    )?);
    updates.extend(success.balance_updates.iter().cloned());
    Ok(updates)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tezos_crypto_rs::hash::ContractKt1Hash;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_smart_rollup::types::PublicKeyHash;
    use tezos_tezlink::operation::{
        OriginationContent, Parameters, Script, TransferContent,
    };
    use tezos_tezlink::operation_result::{
        ApplyOperationErrors, Balance, BalanceTooLow, BalanceUpdate,
        InternalContentWithMetadata, Originated, RevealSuccess, TransferSuccess,
        UpdateOrigin,
    };

    use crate::account_storage::{TezlinkImplicitAccount, TezosImplicitAccount};
    use crate::context::{self, Context};

    const SOURCE_PKH: &str = "tz1KqTpEZ7Yob7QbPE4Hy4Wo8fHG8LhKxZSx";
    const ORIGINATED_KT1: &str = "KT1EFxv88KpjxzGNu1ozh9Vta4BaV3psNknp";
    const SLOT_BURN: u64 = ORIGINATION_SIZE * COST_PER_BYTES;

    fn origination_success(paid_storage_size_diff: u64) -> OriginationSuccess {
        OriginationSuccess {
            balance_updates: vec![],
            originated_contracts: vec![Originated {
                contract: ContractKt1Hash::from_base58_check(ORIGINATED_KT1).unwrap(),
            }],
            consumed_milligas: 0_u64.into(),
            storage_size: paid_storage_size_diff.into(),
            paid_storage_size_diff: paid_storage_size_diff.into(),
            lazy_storage_diff: None,
        }
    }

    fn applied_origination(
        success: OriginationSuccess,
    ) -> ContentResult<OriginationContent> {
        ContentResult::Applied(success)
    }

    fn init_payer(host: &mut MockKernelHost, balance: u64) -> TezlinkImplicitAccount {
        let pkh = PublicKeyHash::from_b58check(SOURCE_PKH).unwrap();
        let context = context::TezlinkContext::init_context();
        let account = context.implicit_from_public_key_hash(&pkh).unwrap();
        account.allocate(host).unwrap();
        account.set_balance(host, &balance.into()).unwrap();
        account
    }

    /// Test wrapper around [`burn_content_storage_fees`] that builds
    /// the `storage_limit_remaining` accumulator from a `u64`.
    fn burn_content<M: StorageFeesBurn>(
        host: &mut MockKernelHost,
        payer: &impl TezlinkAccount,
        storage_limit: u64,
        content: &mut ContentResult<M>,
    ) -> Result<(), ApplyOperationError> {
        let mut storage_limit_remaining = BigUint::from(storage_limit);
        burn_content_storage_fees(host, payer, &mut storage_limit_remaining, content)
    }

    /// Test wrapper around [`burn_internal_op_storage_fees`] that
    /// builds the `storage_limit_remaining` accumulator from a `u64`.
    fn burn_internal_op(
        host: &mut MockKernelHost,
        payer: &impl TezlinkAccount,
        storage_limit: u64,
        op: &mut InternalOperationSum,
    ) -> Result<(), ApplyOperationError> {
        let mut storage_limit_remaining = BigUint::from(storage_limit);
        burn_internal_op_storage_fees(host, payer, &mut storage_limit_remaining, op)
    }

    /// On a zero-byte input, `burn_storage_fee` returns no balance
    /// updates and does not touch the payer's balance.
    #[test]
    fn burn_storage_fee_zero_bytes_is_noop() {
        let mut host = MockKernelHost::default();
        let initial_balance = 50_u64;
        let payer = init_payer(&mut host, initial_balance);

        let updates =
            burn_storage_fee(&mut host, &payer, &mut BigUint::from(u64::MAX), &0.into())
                .expect("zero-byte burn cannot fail");

        assert!(updates.is_empty(), "zero-byte burn must emit no updates");
        assert_eq!(
            payer.balance(&host).expect("read balance"),
            initial_balance.into(),
            "payer balance must be unchanged",
        );
    }

    /// A non-zero burn debits `nb_consumed_bytes × COST_PER_BYTES` from the
    /// payer and emits the matching `Debited(payer) /
    /// Credited(StorageFees)` pair.
    #[test]
    fn burn_storage_fee_emits_balance_pair() {
        let mut host = MockKernelHost::default();
        let initial_balance = 100_000_u64;
        let nb_consumed_bytes = 10_u64;
        let payer = init_payer(&mut host, initial_balance);

        let updates = burn_storage_fee(
            &mut host,
            &payer,
            &mut BigUint::from(u64::MAX),
            &nb_consumed_bytes.into(),
        )
        .expect("non-zero burn against funded payer must succeed");

        let expected_to_burn = nb_consumed_bytes * COST_PER_BYTES;
        assert_eq!(updates.len(), 2, "expected exactly two balance updates");
        assert_eq!(updates[0].balance, Balance::Account(payer.contract()));
        assert_eq!(updates[0].changes, -(expected_to_burn as i64));
        assert_eq!(updates[1].balance, Balance::StorageFees);
        assert_eq!(updates[1].changes, expected_to_burn as i64);
        assert_eq!(
            payer.balance(&host).expect("read balance"),
            (initial_balance - expected_to_burn).into(),
            "payer balance must drop by the burn amount",
        );
    }

    /// When the payer's balance does not cover the burn, the helper
    /// returns a single [`ApplyOperationError::CannotPayStorageFee`]
    /// carrying the underlying `BalanceTooLow` with the payer's exact
    /// balance and the burn amount.
    #[test]
    fn burn_storage_fee_insolvent_returns_cannot_pay() {
        let mut host = MockKernelHost::default();
        let initial_balance = 100_u64;
        let nb_consumed_bytes = 10_u64;
        let payer = init_payer(&mut host, initial_balance);

        let err = burn_storage_fee(
            &mut host,
            &payer,
            &mut BigUint::from(u64::MAX),
            &nb_consumed_bytes.into(),
        )
        .expect_err("burn must fail when payer is insolvent");

        match err {
            ApplyOperationError::CannotPayStorageFee(b) => {
                assert_eq!(b.contract, payer.contract());
                assert_eq!(b.balance, initial_balance.into());
                assert_eq!(b.amount, (nb_consumed_bytes * COST_PER_BYTES).into());
            }
            other => panic!("expected CannotPayStorageFee(_), got {other:?}"),
        }
    }

    fn applied_transfer(success: TransferSuccess) -> ContentResult<TransferContent> {
        ContentResult::Applied(TransferTarget::ToContrat(success))
    }

    /// A successful Reveal allocates no storage and leaves the payer
    /// balance untouched.
    #[test]
    fn applied_reveal_is_a_noop() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000);
        let mut content: ContentResult<RevealContent> =
            ContentResult::Applied(RevealSuccess {
                consumed_milligas: 0_u64.into(),
            });
        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();
        assert_eq!(payer.balance(&host).unwrap(), 1_000_u64.into());
    }

    /// A Transfer with `paid_storage_size_diff > 0` debits the payer
    /// `bytes × COST_PER_BYTES` mutez and appends the
    /// `Debited(payer) / Credited(StorageFees)` pair to the
    /// receipt's inner `balance_updates`.
    #[test]
    fn transfer_with_storage_growth_fires_variable_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 100_000);
        let mut content = applied_transfer(TransferSuccess {
            paid_storage_size_diff: 10_u64.into(),
            ..Default::default()
        });

        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();

        let burn = 10 * COST_PER_BYTES;
        assert_eq!(
            payer.balance(&host).unwrap(),
            (100_000 - burn).into(),
            "payer must drop by the burn amount"
        );
        let ContentResult::Applied(TransferTarget::ToContrat(success)) = &content else {
            panic!("expected Applied target");
        };

        assert_eq!(
            success.balance_updates,
            vec![
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(burn as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (burn as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// A Transfer with `paid_storage_size_diff == 0` short-circuits:
    /// no balance update is added and the payer is not touched.
    #[test]
    fn transfer_with_no_storage_growth_is_a_noop() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000);
        let mut content = applied_transfer(TransferSuccess::default());
        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();
        assert_eq!(payer.balance(&host).unwrap(), 1_000_u64.into());
        let ContentResult::Applied(TransferTarget::ToContrat(success)) = &content else {
            panic!("expected Applied target");
        };
        assert!(success.balance_updates.is_empty());
    }

    /// A non-Applied top-level (here Failed) does not trigger any
    /// burn — the body is not a successful operation.
    #[test]
    fn failed_top_level_does_not_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000);
        let mut content: ContentResult<TransferContent> =
            ContentResult::Failed(ApplyOperationErrors { errors: vec![] });
        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();
        assert_eq!(payer.balance(&host).unwrap(), 1_000_u64.into());
    }

    /// Insolvent payer for the top-level burn: returns a single
    /// [`ApplyOperationError::CannotPayStorageFee`] carrying the
    /// underlying `BalanceTooLow`.
    #[test]
    fn insolvent_payer_returns_cannot_pay() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 100);
        let mut content = applied_transfer(TransferSuccess {
            paid_storage_size_diff: 10_u64.into(),
            ..Default::default()
        });
        let err = burn_content(&mut host, &payer, u64::MAX, &mut content)
            .expect_err("burn must fail when payer is insolvent");

        assert_eq!(
            err,
            ApplyOperationError::CannotPayStorageFee(BalanceTooLow {
                contract: payer.contract(),
                balance: 100_u64.into(),
                amount: (10 * COST_PER_BYTES).into(),
            }),
        );
    }

    /// An `Applied` internal Transfer with storage growth fires its
    /// own burn against the same payer; the burn pair lands on the
    /// internal op's success body, not the top-level.
    #[test]
    fn applied_internal_transfer_fires_its_own_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 100_000);
        let mut op = InternalOperationSum::Transfer(InternalContentWithMetadata {
            sender: payer.contract(),
            nonce: 0,
            content: TransferContent {
                amount: 0_u64.into(),
                destination: payer.contract(),
                parameters: Parameters::default(),
            },
            result: ContentResult::Applied(TransferTarget::ToContrat(TransferSuccess {
                paid_storage_size_diff: 4_u64.into(),
                ..Default::default()
            })),
        });

        burn_internal_op(&mut host, &payer, u64::MAX, &mut op).unwrap();

        let burn = 4 * COST_PER_BYTES;
        assert_eq!(payer.balance(&host).unwrap(), (100_000 - burn).into());

        let InternalOperationSum::Transfer(inner) = &op else {
            panic!("expected internal Transfer");
        };
        let ContentResult::Applied(TransferTarget::ToContrat(s)) = &inner.result else {
            panic!("expected Applied internal target");
        };

        assert_eq!(
            s.balance_updates,
            vec![
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(burn as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (burn as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// An Origination with `paid_storage_size_diff > 0` fires the
    /// double burn: variable on `paid_storage_size_diff` then the
    /// fixed slot burn. The receipt's `balance_updates` is extended
    /// by both pairs (4 entries total).
    #[test]
    fn origination_with_storage_growth_fires_double_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut content = applied_origination(origination_success(38));

        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();

        let variable = 38 * COST_PER_BYTES;
        let total = variable + SLOT_BURN;
        assert_eq!(payer.balance(&host).unwrap(), (1_000_000 - total).into());
        let ContentResult::Applied(success) = &content else {
            panic!("expected Applied origination");
        };

        assert_eq!(
            success.balance_updates,
            vec![
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(variable as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (variable as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// An Origination with `paid_storage_size_diff == 0` short-circuits
    /// the variable burn (no balance update added), but the fixed slot
    /// burn still fires.
    #[test]
    fn origination_with_no_growth_only_fires_slot_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut content = applied_origination(origination_success(0));

        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();

        assert_eq!(
            payer.balance(&host).unwrap(),
            (1_000_000 - SLOT_BURN).into()
        );
        let ContentResult::Applied(success) = &content else {
            panic!("expected Applied origination");
        };

        assert_eq!(
            success.balance_updates,
            vec![
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// Insolvent payer on the slot burn (after the variable burn
    /// succeeded): the L1-shaped trace is returned and the success
    /// body's `balance_updates` is left in its pre-burn state — no
    /// half-applied burn pair survives in the receipt. The variable
    /// burn was applied to the payer's balance; SafeStorage revert
    /// at the caller level is what undoes that state effect.
    #[test]
    fn origination_insolvent_on_slot_burn_returns_cannot_pay() {
        let mut host = MockKernelHost::default();
        // Cover variable burn (38 × COST_PER_BYTES = 9_500) but not the slot burn.
        // 10_000 - 9_500 = 500 remaining
        let payer = init_payer(&mut host, 10_000);
        let mut content = applied_origination(origination_success(38));

        let err = burn_content(&mut host, &payer, u64::MAX, &mut content)
            .expect_err("slot burn must fail when payer is insolvent");

        assert_eq!(
            err,
            ApplyOperationError::CannotPayStorageFee(BalanceTooLow {
                contract: payer.contract(),
                balance: 500_u64.into(),
                amount: SLOT_BURN.into(),
            }),
        );

        let ContentResult::Applied(success) = &content else {
            panic!("expected Applied origination");
        };

        assert!(
            success.balance_updates.is_empty(),
            "atomic-assignment: the variable burn pair must not land on \
             the success body when the slot burn fails (got {:?})",
            success.balance_updates
        );
    }

    /// An `Applied` internal Origination fires the double burn
    /// against the same payer; the burn pairs land on the internal
    /// op's success body.
    #[test]
    fn applied_internal_origination_fires_double_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut op = InternalOperationSum::Origination(InternalContentWithMetadata {
            sender: payer.contract(),
            nonce: 0,
            content: OriginationContent {
                balance: 0_u64.into(),
                delegate: None,
                script: Script {
                    code: vec![],
                    storage: vec![],
                },
            },
            result: ContentResult::Applied(origination_success(10)),
        });

        burn_internal_op(&mut host, &payer, u64::MAX, &mut op).unwrap();

        let variable = 10 * COST_PER_BYTES;
        let total = variable + SLOT_BURN;
        assert_eq!(payer.balance(&host).unwrap(), (1_000_000 - total).into());

        let InternalOperationSum::Origination(inner) = &op else {
            panic!("expected internal Origination");
        };
        let ContentResult::Applied(success) = &inner.result else {
            panic!("expected Applied internal origination");
        };

        assert_eq!(
            success.balance_updates,
            vec![
                // Variable burn (paid_storage_size_diff = 10).
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(variable as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (variable as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                // Slot burn.
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// A Transfer that freshly allocated an implicit destination
    /// (`allocated_destination_contract: true`) without storage
    /// growth fires only the slot burn — variable burn short-circuits
    /// on the zero `paid_storage_size_diff`.
    #[test]
    fn transfer_with_allocation_only_fires_slot_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut content = applied_transfer(TransferSuccess {
            allocated_destination_contract: true,
            ..Default::default()
        });

        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();

        assert_eq!(
            payer.balance(&host).unwrap(),
            (1_000_000 - SLOT_BURN).into()
        );
        let ContentResult::Applied(TransferTarget::ToContrat(success)) = &content else {
            panic!("expected Applied target");
        };

        assert_eq!(
            success.balance_updates,
            vec![
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// A Transfer that grew storage AND freshly allocated an
    /// implicit destination fires both burns. Edge case — rare in
    /// practice — but the burn pass must compose correctly.
    #[test]
    fn transfer_with_growth_and_allocation_fires_both_burns() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut content = applied_transfer(TransferSuccess {
            paid_storage_size_diff: 10_u64.into(),
            allocated_destination_contract: true,
            ..Default::default()
        });

        burn_content(&mut host, &payer, u64::MAX, &mut content).unwrap();

        let variable = 10 * COST_PER_BYTES;
        let total = variable + SLOT_BURN;
        assert_eq!(payer.balance(&host).unwrap(), (1_000_000 - total).into());
        let ContentResult::Applied(TransferTarget::ToContrat(success)) = &content else {
            panic!("expected Applied target");
        };

        assert_eq!(
            success.balance_updates,
            vec![
                // Variable burn (paid_storage_size_diff = 10).
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(variable as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (variable as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                // Slot burn (allocated_destination_contract = true).
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// Insolvent payer on the slot burn (after the variable burn
    /// succeeded): the L1-shaped trace is returned and the success
    /// body's `balance_updates` is left in its pre-burn state — no
    /// half-applied burn pair survives in the receipt.
    #[test]
    fn transfer_insolvent_on_slot_burn_returns_cannot_pay() {
        let mut host = MockKernelHost::default();
        // Cover variable burn (10 × COST_PER_BYTES = 2_500) but not the slot burn.
        // 3_000 - 2_500 = 500 remaining
        let payer = init_payer(&mut host, 3_000);
        let mut content = applied_transfer(TransferSuccess {
            paid_storage_size_diff: 10_u64.into(),
            allocated_destination_contract: true,
            ..Default::default()
        });

        let err = burn_content(&mut host, &payer, u64::MAX, &mut content)
            .expect_err("slot burn must fail when payer is insolvent");

        assert_eq!(
            err,
            ApplyOperationError::CannotPayStorageFee(BalanceTooLow {
                contract: payer.contract(),
                balance: 500_u64.into(),
                amount: SLOT_BURN.into(),
            }),
        );

        let ContentResult::Applied(TransferTarget::ToContrat(success)) = &content else {
            panic!("expected Applied target");
        };

        assert!(
            success.balance_updates.is_empty(),
            "atomic-assignment: the variable burn pair must not land on \
             the success body when the slot burn fails (got {:?})",
            success.balance_updates
        );
    }

    /// An `Applied` internal Transfer with
    /// `allocated_destination_contract: true` fires its slot burn
    /// against the same payer; the pair lands on the internal op's
    /// success body.
    #[test]
    fn applied_internal_allocation_fires_slot_burn() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut op = InternalOperationSum::Transfer(InternalContentWithMetadata {
            sender: payer.contract(),
            nonce: 0,
            content: TransferContent {
                amount: 0_u64.into(),
                destination: payer.contract(),
                parameters: Parameters::default(),
            },
            result: ContentResult::Applied(TransferTarget::ToContrat(TransferSuccess {
                allocated_destination_contract: true,
                ..Default::default()
            })),
        });

        burn_internal_op(&mut host, &payer, u64::MAX, &mut op).unwrap();

        assert_eq!(
            payer.balance(&host).unwrap(),
            (1_000_000 - SLOT_BURN).into()
        );
        let InternalOperationSum::Transfer(inner) = &op else {
            panic!("expected internal Transfer");
        };
        let ContentResult::Applied(TransferTarget::ToContrat(success)) = &inner.result
        else {
            panic!("expected Applied internal target");
        };

        assert_eq!(
            success.balance_updates,
            vec![
                BalanceUpdate {
                    balance: Balance::Account(payer.contract()),
                    changes: -(SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
                BalanceUpdate {
                    balance: Balance::StorageFees,
                    changes: (SLOT_BURN as i64),
                    update_origin: UpdateOrigin::BlockApplication,
                },
            ]
        );
    }

    /// A top-level Transfer whose `paid_storage_size_diff` exceeds
    /// the operation's declared `storage_limit` returns the
    /// single-element trace `[OperationQuotaExceeded]` and does not
    /// touch the payer's balance (decrement-before-burn).
    #[test]
    fn transfer_overshoot_returns_quota_exceeded() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut content = applied_transfer(TransferSuccess {
            paid_storage_size_diff: 10_u64.into(),
            ..Default::default()
        });

        let trace = burn_content(&mut host, &payer, 9, &mut content)
            .expect_err("burn must fail when consumed exceeds storage_limit");

        assert_eq!(trace, ApplyOperationError::OperationQuotaExceeded);
        assert_eq!(
            payer.balance(&host).unwrap(),
            1_000_000_u64.into(),
            "payer balance must be untouched on quota failure",
        );
    }

    /// An Origination whose variable burn fits exactly within
    /// `storage_limit` but whose slot burn pushes the running total
    /// over the cap returns `[OperationQuotaExceeded]`. The variable
    /// burn already debited the payer; SafeStorage rollback at the
    /// caller is what reverts that — the trace itself is single-element.
    #[test]
    fn origination_overshoot_on_slot_burn_returns_quota_exceeded() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 10_000_000);
        let mut content = applied_origination(origination_success(38));

        let trace = burn_content(
            &mut host,
            &payer,
            38_u64 + ORIGINATION_SIZE - 1,
            &mut content,
        )
        .expect_err("slot burn must fail when budget cannot cover both burns");

        assert_eq!(trace, ApplyOperationError::OperationQuotaExceeded);
    }

    /// `consumed_bytes == storage_limit_remaining` succeeds; a
    /// subsequent non-zero burn against the now-zero remainder fails.
    /// Boundary test: full-budget consumption is allowed, one byte
    /// beyond is not.
    #[test]
    fn burn_at_exact_storage_limit_succeeds() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut storage_limit_remaining = BigUint::from(10_u64);

        let updates = burn_storage_fee(
            &mut host,
            &payer,
            &mut storage_limit_remaining,
            &10_u64.into(),
        )
        .expect("exact-equality burn must succeed");
        assert_eq!(updates.len(), 2);
        assert!(storage_limit_remaining.is_zero());

        let zero_updates = burn_storage_fee(
            &mut host,
            &payer,
            &mut storage_limit_remaining,
            &0_u64.into(),
        )
        .expect("zero-byte burn against an exhausted budget is still a no-op");
        assert!(zero_updates.is_empty());

        let trace = burn_storage_fee(
            &mut host,
            &payer,
            &mut storage_limit_remaining,
            &1_u64.into(),
        )
        .expect_err("any positive burn against a zero remainder must fail");
        assert_eq!(trace, ApplyOperationError::OperationQuotaExceeded);
    }

    /// `burn_received_storage_cost(0, ...)` is a no-op: no payer
    /// debit, no `storage_limit` consumed, no balance updates.
    #[test]
    fn burn_received_storage_cost_zero_is_noop() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        let mut storage_limit_remaining = BigUint::from(100u64);
        let updates = burn_received_storage_cost(
            &mut host,
            &payer,
            &mut storage_limit_remaining,
            0,
        )
        .unwrap();
        assert!(updates.is_empty());
        assert_eq!(storage_limit_remaining, BigUint::from(100u64));
        assert_eq!(payer.balance(&host).unwrap(), 1_000_000_u64.into());
    }

    /// `burn_received_storage_cost(V, ...)` with V a multiple of
    /// `COST_PER_BYTES` and budget large enough: bytes are deducted
    /// from `storage_limit_remaining` exactly (`V / COST_PER_BYTES`),
    /// the payer is debited `V` mutez, and the returned balance
    /// updates carry the standard `Debited(payer) / Credited(StorageFees)`
    /// pair.
    #[test]
    fn burn_received_storage_cost_within_limit_debits_payer() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        // Pick V = 10 × COST_PER_BYTES to land exactly on 10 bytes.
        let mutez_cost: u64 = 10 * COST_PER_BYTES;
        let mut storage_limit_remaining = BigUint::from(100u64);
        let updates = burn_received_storage_cost(
            &mut host,
            &payer,
            &mut storage_limit_remaining,
            mutez_cost,
        )
        .expect("absorption must succeed when limit and balance suffice");
        assert_eq!(storage_limit_remaining, BigUint::from(90u64));
        assert_eq!(
            payer.balance(&host).unwrap(),
            (1_000_000_u64 - mutez_cost).into()
        );
        assert_eq!(updates.len(), 2);
        assert!(
            matches!(updates[0].balance, Balance::Account(_)),
            "first update must debit the payer's account"
        );
        assert!(updates[0].changes < 0);
        assert!(matches!(updates[1].balance, Balance::StorageFees));
        assert!(updates[1].changes > 0);
    }

    /// `burn_received_storage_cost(V, ...)` overshoots
    /// `storage_limit_remaining`: `OperationQuotaExceeded` and the
    /// payer's balance is left intact.
    #[test]
    fn burn_received_storage_cost_overshoot_returns_quota_exceeded() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 1_000_000);
        // 10 bytes worth of cost, but the budget only allows 9.
        let mutez_cost: u64 = 10 * COST_PER_BYTES;
        let mut storage_limit_remaining = BigUint::from(9u64);
        let err = burn_received_storage_cost(
            &mut host,
            &payer,
            &mut storage_limit_remaining,
            mutez_cost,
        )
        .expect_err("overshoot must surface OperationQuotaExceeded");
        assert!(matches!(err, ApplyOperationError::OperationQuotaExceeded));
        assert_eq!(
            payer.balance(&host).unwrap(),
            1_000_000_u64.into(),
            "payer balance must be untouched when the limit check rejects the burn"
        );
    }

    /// `burn_received_storage_cost(V, ...)` with insufficient payer
    /// balance: `CannotPayStorageFee` carrying the would-be debit.
    #[test]
    fn burn_received_storage_cost_insolvent_returns_cannot_pay() {
        let mut host = MockKernelHost::default();
        let payer = init_payer(&mut host, 100);
        let mutez_cost: u64 = 10 * COST_PER_BYTES;
        let mut storage_limit_remaining = BigUint::from(100u64);
        let err = burn_received_storage_cost(
            &mut host,
            &payer,
            &mut storage_limit_remaining,
            mutez_cost,
        )
        .expect_err("insufficient balance must surface CannotPayStorageFee");
        assert!(matches!(err, ApplyOperationError::CannotPayStorageFee(_)));
    }
}
