// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! Representation for typed Michelson `operation` values.

use std::rc::Rc;

use super::{Address, ContractScript, FieldAnnotation, Micheline, Or, Type, TypedValue};
use tezos_crypto_rs::{hash::ContractKt1Hash, public_key_hash::PublicKeyHash};

/// Representation of token transfer operation, created by `TRANSFER_TOKENS`
/// instruction.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub struct TransferTokens<'a> {
    /// Transfer parameter.
    pub param: TypedValue<'a>,
    /// Transfer destination.
    pub destination_address: Address,
    /// Transfer amount.
    pub amount: i64,
}

/// Representation of set delegate operation, created by `SET_DELEGATE` instruction.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub struct SetDelegate(pub Option<PublicKeyHash>);

/// Representation of emit operation, created by `EMIT` instruction.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub struct Emit<'a> {
    /// Event tag.
    pub tag: Option<FieldAnnotation<'a>>,
    /// Event value.
    pub value: TypedValue<'a>,

    /// Event type.
    ///
    /// Here an `Or` type is used, (instead of a single `Type` or `Micheline`
    /// field), for two reasons:
    ///
    /// 1. Emit type annotation is special when explicit in that it must
    ///    preserve annotations. That is currently only representable as [Micheline].
    /// 2. If the type is implicit, and comes from the stack, we must use the
    ///    [Type] from the typechecker. Converting it to [Micheline] is
    ///    complicated, as [Micheline] requires an arena.
    pub arg_ty: Or<Type, Micheline<'a>>,
}

/// Representation of create contract operation, created by `CREATE_CONTRACT` instruction.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub struct CreateContract<'a> {
    /// Contract's optional delegate.
    pub delegate: Option<PublicKeyHash>,
    /// Contract's inital balance.
    pub amount: i64,
    /// Contract's initial storage.
    pub storage: TypedValue<'a>,
    /// Contract's typechecked code.
    pub code: Rc<ContractScript<'a>>,
    /// Raw [Micheline] representation of the contract's code. The operation
    /// encoding must survive round-trip via `PACK`/`UNPACK`, so raw code has to
    /// be stored.
    pub micheline_code: &'a Micheline<'a>,
    /// The address at which the contract must be originated.
    pub address: ContractKt1Hash,
}

/// Enum corresponding to values of the `operation` Michelson type.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub enum Operation<'a> {
    /// Transfer tokens operation.
    TransferTokens(TransferTokens<'a>),
    /// Set delegate operation.
    SetDelegate(SetDelegate),
    /// Emit operation.
    Emit(Emit<'a>),
    /// Create contract operation.
    CreateContract(CreateContract<'a>),
}

/// Operation with a nonce attached.
#[derive(Debug, Clone)]
#[cfg_attr(not(creusot), derive(Eq, PartialEq))]
pub struct OperationInfo<'a> {
    /// Operation.
    pub operation: Operation<'a>,
    /// Nonce.
    pub counter: u128,
}

// MIR-UNIFY (COMPARE wall): the operation types above derive `Eq`/`PartialEq`,
// whose bodies would demand `DeepModel` on foreign crypto payloads
// (`PublicKeyHash`, `ContractKt1Hash`) and the opaque `Micheline`. `operation`
// is not a Michelson-comparable value (no COMPARE/SET/MAP key path on
// operations), so structural equality is a Rust-level artifact, not a verified-
// core obligation. Under creusot give each a single opaque `DeepModel` and a
// `#[trusted]` faithful `eq` leaf; production keeps the real derive (byte-
// identical). A18 (effect confinement) reasons about the durable-write footprint,
// not operation-payload equality, so the opaque model is sufficient (H3).
#[cfg(creusot)]
mod operation_compare_model {
    use super::{CreateContract, Emit, Operation, OperationInfo, SetDelegate, TransferTokens};
    use creusot_std::prelude::*;

    macro_rules! opaque_eq_model {
        ($ty:ident, $model:ident) => {
            #[opaque]
            pub struct $model(u8);

            impl<'a> DeepModel for $ty<'a> {
                type DeepModelTy = $model;
                #[logic(opaque)]
                fn deep_model(self) -> $model {
                    dead
                }
            }
            impl<'a> PartialEq for $ty<'a> {
                #[trusted]
                #[ensures(result == (self.deep_model() == other.deep_model()))]
                fn eq(&self, other: &Self) -> bool {
                    let _ = other;
                    unreachable!(concat!(stringify!($ty), " equality is not on a verified path"))
                }
            }
            impl<'a> Eq for $ty<'a> {}
        };
    }

    opaque_eq_model!(TransferTokens, MTransferTokens);
    opaque_eq_model!(Emit, MEmit);
    opaque_eq_model!(CreateContract, MCreateContract);
    opaque_eq_model!(Operation, MOperation);
    opaque_eq_model!(OperationInfo, MOperationInfo);

    // `SetDelegate` is not lifetime-parameterized.
    #[opaque]
    pub struct MSetDelegate(u8);

    impl DeepModel for SetDelegate {
        type DeepModelTy = MSetDelegate;
        #[logic(opaque)]
        fn deep_model(self) -> MSetDelegate {
            dead
        }
    }
    impl PartialEq for SetDelegate {
        #[trusted]
        #[ensures(result == (self.deep_model() == other.deep_model()))]
        fn eq(&self, other: &Self) -> bool {
            let _ = other;
            unreachable!("SetDelegate equality is not on a verified path")
        }
    }
    impl Eq for SetDelegate {}
}
