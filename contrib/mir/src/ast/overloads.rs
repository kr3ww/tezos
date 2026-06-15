// SPDX-FileCopyrightText: [2023] Serokell <hi@serokell.io>
//
// SPDX-License-Identifier: MIT

//! Various overloads for different instructions. The name of the enum
//! corresponds to the name of the instruction, while the variant name
//! corresponds to the stack types used for the particular overload.

#![allow(missing_docs)]

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Add {
    IntInt,
    NatNat,
    IntNat,
    NatInt,
    MutezMutez,
    #[cfg(feature = "bls")]
    Bls12381G1,
    #[cfg(feature = "bls")]
    Bls12381G2,
    #[cfg(feature = "bls")]
    Bls12381Fr,
    TimestampInt,
    IntTimestamp,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Sub {
    NatNat,
    NatInt,
    IntNat,
    IntInt,
    TimestampInt,
    TimestampTimestamp,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum And {
    Bool,
    NatNat,
    IntNat,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Or {
    Bool,
    Nat,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Xor {
    Bool,
    Nat,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Not {
    Bool,
    Nat,
    Int,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Mem {
    Set,
    Map,
    BigMap,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Mul {
    NatNat,
    NatInt,
    IntNat,
    IntInt,
    MutezNat,
    NatMutez,
    #[cfg(feature = "bls")]
    Bls12381G1Bls12381Fr,
    #[cfg(feature = "bls")]
    Bls12381G2Bls12381Fr,
    #[cfg(feature = "bls")]
    Bls12381FrBls12381Fr,
    #[cfg(feature = "bls")]
    NatBls12381Fr,
    #[cfg(feature = "bls")]
    IntBls12381Fr,
    #[cfg(feature = "bls")]
    Bls12381FrNat,
    #[cfg(feature = "bls")]
    Bls12381FrInt,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum EDiv {
    NatNat,
    NatInt,
    IntNat,
    IntInt,
    MutezNat,
    MutezMutez,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Neg {
    Nat,
    Int,
    #[cfg(feature = "bls")]
    Bls12381G1,
    #[cfg(feature = "bls")]
    Bls12381G2,
    #[cfg(feature = "bls")]
    Bls12381Fr,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Lsl {
    Nat,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Lsr {
    Nat,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Get {
    Map,
    BigMap,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Update {
    Set,
    Map,
    BigMap,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum GetAndUpdate {
    Map,
    BigMap,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Size {
    String,
    Bytes,
    List,
    Set,
    Map,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Iter {
    List,
    Set,
    Map,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Slice {
    String,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Concat {
    TwoStrings,
    TwoBytes,
    ListOfStrings,
    ListOfBytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Int {
    Nat,
    #[cfg(feature = "bls")]
    Bls12381Fr,
    Bytes,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Bytes {
    Int,
    Nat,
}

#[derive(Debug, Clone, Copy)]
#[cfg_attr(not(creusot), derive(PartialEq, Eq))]
pub enum Map {
    List,
    Option,
    Map,
}

// MIR-UNIFY (Phase A): the instruction-overload selector enums derive
// `Eq`/`PartialEq`, reached via `Instruction`'s derived `PartialEq`. They are
// not Michelson-comparable values (they select an opcode overload); equality is
// an AST/test artifact. Opaque model + `#[trusted]` faithful `eq` leaf (same
// recipe as the other AST containers). Production keeps the real derive
// (byte-identical).

// MIR-UNIFY (Phase A): opaque model + trusted `eq` for the instruction-overload
// selector enums (reached via `Instruction`'s derived `PartialEq`; not Michelson-
// comparable values). Enum names are `super::`-qualified to avoid clashing with
// creusot's `Int` in the prelude. Production keeps the real derive.
#[cfg(creusot)]
mod overloads_models {
    use creusot_std::prelude::*;
    #[opaque] pub struct MAdd(u8);
    impl DeepModel for super::Add { type DeepModelTy = MAdd; #[logic(opaque)] fn deep_model(self) -> MAdd { dead } }
    impl PartialEq for super::Add { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Add {}
    #[opaque] pub struct MSub(u8);
    impl DeepModel for super::Sub { type DeepModelTy = MSub; #[logic(opaque)] fn deep_model(self) -> MSub { dead } }
    impl PartialEq for super::Sub { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Sub {}
    #[opaque] pub struct MAnd(u8);
    impl DeepModel for super::And { type DeepModelTy = MAnd; #[logic(opaque)] fn deep_model(self) -> MAnd { dead } }
    impl PartialEq for super::And { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::And {}
    #[opaque] pub struct MOr(u8);
    impl DeepModel for super::Or { type DeepModelTy = MOr; #[logic(opaque)] fn deep_model(self) -> MOr { dead } }
    impl PartialEq for super::Or { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Or {}
    #[opaque] pub struct MXor(u8);
    impl DeepModel for super::Xor { type DeepModelTy = MXor; #[logic(opaque)] fn deep_model(self) -> MXor { dead } }
    impl PartialEq for super::Xor { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Xor {}
    #[opaque] pub struct MNot(u8);
    impl DeepModel for super::Not { type DeepModelTy = MNot; #[logic(opaque)] fn deep_model(self) -> MNot { dead } }
    impl PartialEq for super::Not { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Not {}
    #[opaque] pub struct MMem(u8);
    impl DeepModel for super::Mem { type DeepModelTy = MMem; #[logic(opaque)] fn deep_model(self) -> MMem { dead } }
    impl PartialEq for super::Mem { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Mem {}
    #[opaque] pub struct MMul(u8);
    impl DeepModel for super::Mul { type DeepModelTy = MMul; #[logic(opaque)] fn deep_model(self) -> MMul { dead } }
    impl PartialEq for super::Mul { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Mul {}
    #[opaque] pub struct MEDiv(u8);
    impl DeepModel for super::EDiv { type DeepModelTy = MEDiv; #[logic(opaque)] fn deep_model(self) -> MEDiv { dead } }
    impl PartialEq for super::EDiv { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::EDiv {}
    #[opaque] pub struct MNeg(u8);
    impl DeepModel for super::Neg { type DeepModelTy = MNeg; #[logic(opaque)] fn deep_model(self) -> MNeg { dead } }
    impl PartialEq for super::Neg { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Neg {}
    #[opaque] pub struct MLsl(u8);
    impl DeepModel for super::Lsl { type DeepModelTy = MLsl; #[logic(opaque)] fn deep_model(self) -> MLsl { dead } }
    impl PartialEq for super::Lsl { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Lsl {}
    #[opaque] pub struct MLsr(u8);
    impl DeepModel for super::Lsr { type DeepModelTy = MLsr; #[logic(opaque)] fn deep_model(self) -> MLsr { dead } }
    impl PartialEq for super::Lsr { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Lsr {}
    #[opaque] pub struct MGet(u8);
    impl DeepModel for super::Get { type DeepModelTy = MGet; #[logic(opaque)] fn deep_model(self) -> MGet { dead } }
    impl PartialEq for super::Get { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Get {}
    #[opaque] pub struct MUpdate(u8);
    impl DeepModel for super::Update { type DeepModelTy = MUpdate; #[logic(opaque)] fn deep_model(self) -> MUpdate { dead } }
    impl PartialEq for super::Update { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Update {}
    #[opaque] pub struct MGetAndUpdate(u8);
    impl DeepModel for super::GetAndUpdate { type DeepModelTy = MGetAndUpdate; #[logic(opaque)] fn deep_model(self) -> MGetAndUpdate { dead } }
    impl PartialEq for super::GetAndUpdate { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::GetAndUpdate {}
    #[opaque] pub struct MSize(u8);
    impl DeepModel for super::Size { type DeepModelTy = MSize; #[logic(opaque)] fn deep_model(self) -> MSize { dead } }
    impl PartialEq for super::Size { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Size {}
    #[opaque] pub struct MIter(u8);
    impl DeepModel for super::Iter { type DeepModelTy = MIter; #[logic(opaque)] fn deep_model(self) -> MIter { dead } }
    impl PartialEq for super::Iter { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Iter {}
    #[opaque] pub struct MSlice(u8);
    impl DeepModel for super::Slice { type DeepModelTy = MSlice; #[logic(opaque)] fn deep_model(self) -> MSlice { dead } }
    impl PartialEq for super::Slice { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Slice {}
    #[opaque] pub struct MConcat(u8);
    impl DeepModel for super::Concat { type DeepModelTy = MConcat; #[logic(opaque)] fn deep_model(self) -> MConcat { dead } }
    impl PartialEq for super::Concat { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Concat {}
    #[opaque] pub struct MInt(u8);
    impl DeepModel for super::Int { type DeepModelTy = MInt; #[logic(opaque)] fn deep_model(self) -> MInt { dead } }
    impl PartialEq for super::Int { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Int {}
    #[opaque] pub struct MBytes(u8);
    impl DeepModel for super::Bytes { type DeepModelTy = MBytes; #[logic(opaque)] fn deep_model(self) -> MBytes { dead } }
    impl PartialEq for super::Bytes { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Bytes {}
    #[opaque] pub struct MMap(u8);
    impl DeepModel for super::Map { type DeepModelTy = MMap; #[logic(opaque)] fn deep_model(self) -> MMap { dead } }
    impl PartialEq for super::Map { #[trusted] #[ensures(result == (self.deep_model() == other.deep_model()))] fn eq(&self, other: &Self) -> bool { let _ = other; unreachable!() } }
    impl Eq for super::Map {}
}
