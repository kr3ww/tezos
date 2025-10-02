// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use crate::account_storage::TezlinkImplicitAccount;
use crate::address::OriginationNonce;
use crate::context::{big_maps::*, Context};
use crate::get_contract_entrypoint;
use mir::ast::big_map::Event;
use mir::context::TypecheckTrait;
use mir::parser::Parser;
use mir::{
    ast::{
        big_map::{BigMapId, LazyStorage, LazyStorageError},
        AddressHash, IntoMicheline, Micheline, PublicKeyHash, Type, TypedValue,
    },
    context::CtxTrait,
};
use num_bigint::BigUint;
use primitive_types::H256;
use std::collections::BTreeMap;
use tezos_crypto_rs::blake2b::digest_256;
use tezos_crypto_rs::hash::ChainId;
use tezos_data_encoding::types::Zarith;
use tezos_evm_runtime::runtime::Runtime;
use tezos_smart_rollup::types::Timestamp;
use tezos_storage::{read_nom_value, store_bin};
use tezos_tezlink::enc_wrappers::BlockNumber;
use tezos_tezlink::lazy_storage_diff::{
    Alloc, BigMapDiff, Copy, LazyStorageDiff, LazyStorageDiffList, StorageDiff, Update,
};
use typed_arena::Arena;

#[derive(Clone)]
pub struct TempMap {
    map: BTreeMap<Vec<u8>, Option<Vec<u8>>>,
    original: Option<BigMapId>,
    key_type: Type,
    value_type: Type,
}

impl TempMap {
    /// Construct a new, empty, in-memory storage.
    pub fn new(key_type: Type, value_type: Type, original: Option<BigMapId>) -> Self {
        TempMap {
            map: BTreeMap::new(),
            key_type,
            value_type,
            original,
        }
    }

    /// Construct a new, empty, in-memory storage.
    pub fn len(&self) -> usize {
        self.map
            .iter()
            .fold(0, |a, b| if b.1.is_some() { a + 1 } else { a })
    }
}

pub struct Ctx<Host, Context, Gas, OpCounter, OrigNonce, Source> {
    pub host: Host,
    pub context: Context,
    pub sender: AddressHash,
    pub amount: i64,
    pub self_address: AddressHash,
    pub balance: i64,
    pub level: BlockNumber,
    pub now: Timestamp,
    pub big_map_diff: BTreeMap<Zarith, StorageDiff>,
    pub temporary_id: i64,
    pub temp_maps: BTreeMap<Zarith, TempMap>,
    pub chain_id: ChainId,
    pub source: Source,
    pub gas: Gas,
    pub operation_counter: OpCounter,
    pub origination_nonce: OrigNonce,
}

pub type TezlinkCtx<'kernel, 'operation, Host> = Ctx<
    &'kernel mut Host,
    &'operation Context,
    &'operation mut mir::gas::Gas,
    &'operation mut u128,
    &'operation mut OriginationNonce,
    &'operation TezlinkImplicitAccount,
>;

impl<'kernel, 'operation, Host: Runtime> Event<'_>
    for TezlinkCtx<'kernel, 'operation, Host>
{
    fn event_new_temp_map(&mut self, id: &BigMapId, key_type: &Type, value_type: &Type) {
        let parser = Parser::new();
        let key_type_encoded = key_type
            .into_micheline_optimized_legacy(&parser.arena)
            .encode();
        let value_type_encoded = value_type
            .into_micheline_optimized_legacy(&parser.arena)
            .encode();
        self.big_map_diff_alloc(id.value.clone(), key_type_encoded, value_type_encoded);
    }

    fn temp_update(
        &mut self,
        id: &BigMapId,
        key: TypedValue<'_>,
        value: Option<TypedValue<'_>>,
    ) {
        let parser = Parser::new();
        let key_encoded = key.into_micheline_optimized_legacy(&parser.arena).encode();
        let key_hashed = digest_256(&key_encoded);
        let value_encoded = value.map(|value| {
            value
                .into_micheline_optimized_legacy(&parser.arena)
                .encode()
        });
        self.big_map_diff_update(&id.value, key_hashed, key_encoded, value_encoded);
    }

    fn event_copy_big_map(&mut self, origin_id: &BigMapId, dest_id: &BigMapId) {
        self.big_map_diff_copy(dest_id.value.clone(), origin_id.value.clone());
    }
}

impl<'kernel, 'operation, Host: Runtime> CtxTrait<'_>
    for TezlinkCtx<'kernel, 'operation, Host>
{
    fn sender(&self) -> AddressHash {
        self.sender.clone()
    }

    fn source(&self) -> PublicKeyHash {
        self.source.pkh().clone()
    }

    fn amount(&self) -> i64 {
        self.amount
    }

    fn self_address(&self) -> AddressHash {
        self.self_address.clone()
    }

    fn balance(&self) -> i64 {
        self.balance
    }

    fn level(&self) -> BigUint {
        self.level.block_number.into()
    }

    fn min_block_time(&self) -> BigUint {
        1u32.into()
    }

    fn chain_id(&self) -> mir::ast::ChainId {
        self.chain_id.clone()
    }

    fn voting_power(&self, _: &PublicKeyHash) -> BigUint {
        0u32.into()
    }

    fn now(&self) -> num_bigint::BigInt {
        i64::from(self.now).into()
    }

    fn total_voting_power(&self) -> BigUint {
        1u32.into()
    }

    fn operation_group_hash(&self) -> [u8; 32] {
        self.origination_nonce.operation.0 .0
    }

    fn origination_counter(&mut self) -> u32 {
        let c: &mut u32 = &mut self.origination_nonce.index;
        *c += 1;
        *c
    }

    fn operation_counter(&mut self) -> u128 {
        let c: &mut u128 = self.operation_counter;
        *c += 1;
        *c
    }
}

impl<'a, 'b, Host: Runtime> TypecheckTrait<'_> for TezlinkCtx<'a, 'b, Host> {
    fn gas(&mut self) -> &mut mir::gas::Gas {
        self.gas
    }

    fn lookup_contract(
        &self,
        address: &AddressHash,
    ) -> Option<std::collections::HashMap<mir::ast::Entrypoint, mir::ast::Type>> {
        get_contract_entrypoint(self.host, self.context, address)
    }
}

impl<'kernel, 'operation, Host: Runtime> TezlinkCtx<'kernel, 'operation, Host> {
    /// Insert in the context a big_map diff that represents an allocation
    fn big_map_diff_alloc(&mut self, id: Zarith, key_type: Vec<u8>, value_type: Vec<u8>) {
        let allocation = StorageDiff::Alloc(Alloc {
            updates: vec![],
            key_type,
            value_type,
        });
        self.big_map_diff.insert(id, allocation);
    }

    /// Insert in the context a big_map diff that represents an update
    fn big_map_diff_update(
        &mut self,
        id: &Zarith,
        key_hash: Vec<u8>,
        key: Vec<u8>,
        value: Option<Vec<u8>>,
    ) {
        let update = Update {
            key_hash: H256::from_slice(&key_hash).into(),
            key,
            value,
        };
        match self.big_map_diff.get_mut(id) {
            None => {
                self.big_map_diff
                    .insert(id.clone(), StorageDiff::Update(vec![update]));
            }
            Some(diff) => diff.push_update(update),
        }
    }

    /// Insert in the context a big_map diff that represents a remove
    fn big_map_diff_remove(&mut self, id: Zarith) {
        self.big_map_diff.insert(id, StorageDiff::Remove);
    }

    /// Insert in the context a big_map diff that represents a copy
    fn big_map_diff_copy(&mut self, id: Zarith, source: Zarith) {
        self.big_map_diff.insert(
            id,
            StorageDiff::Copy(Copy {
                source,
                updates: vec![],
            }),
        );
    }

    /// Update fields related to an operation
    pub fn update(
        &mut self,
        sender: AddressHash,
        amount: i64,
        self_address: AddressHash,
        balance: i64,
    ) {
        self.sender = sender;
        self.amount = amount;
        self.self_address = self_address;
        self.balance = balance;
    }
    fn temp_next_id(&mut self) -> BigMapId {
        let id = self.temporary_id;
        self.temporary_id += 1;
        (-id).into()
    }

    fn get_temp_map(&self, id: &BigMapId) -> Result<&TempMap, LazyStorageError> {
        let info = self
            .temp_maps
            .get(&id.value)
            .ok_or(LazyStorageError::TcError(
                mir::typechecker::TcError::BigMapNotFound(id.value.0.clone()),
            ))?;
        Ok(info)
    }

    fn update_temp_map(
        &mut self,
        id: &BigMapId,
        key: Vec<u8>,
        value: Option<Vec<u8>>,
    ) -> Result<(), LazyStorageError> {
        let info = self
            .temp_maps
            .get_mut(&id.value)
            .ok_or(LazyStorageError::TcError(
                mir::typechecker::TcError::BigMapNotFound(id.value.0.clone()),
            ))?;
        info.map.insert(key, value);
        Ok(())
    }

    fn update_big_map(
        &mut self,
        id: &BigMapId,
        key_hashed: Vec<u8>,
        value: Option<Vec<u8>>,
    ) -> Result<(), LazyStorageError> {
        let value_path = value_path(self.context, id, &key_hashed)?;
        match value {
            None => {
                if self.host.store_has(&value_path)?.is_some() {
                    self.host.store_delete(&value_path)?;
                }

                Ok(())
            }
            Some(encoded) => {
                self.host.store_write_all(&value_path, &encoded)?;
                Ok(())
            }
        }
    }
}

/// Function to retrieve the hash of a TypedValue.
/// Used to retrieve the path where a value is stored in the
/// lazy storage.
fn hash_key(key: TypedValue<'_>) -> Vec<u8> {
    let parser = Parser::new();
    let key_encoded = key.into_micheline_optimized_legacy(&parser.arena).encode();
    digest_256(&key_encoded)
}

/// Function to convert a BtreeMap that represent the lazy_storage_diff
/// in a valid Tezos representation.
pub fn convert_big_map_diff(
    big_map_diff: BTreeMap<Zarith, StorageDiff>,
) -> Option<LazyStorageDiffList> {
    let mut list_diff = vec![];
    // L1 receipts big_map diffs are in reverse order, this is mandatory for external tools that
    // except such an order.
    for (id, storage_diff) in big_map_diff.into_iter().rev() {
        let diff = LazyStorageDiff::BigMap(BigMapDiff { id, storage_diff });
        list_diff.push(diff);
    }
    if list_diff.is_empty() {
        None
    } else {
        Some(LazyStorageDiffList { diff: list_diff })
    }
}

impl<'parser, 'kernel, 'operation, Host: Runtime> LazyStorage<'parser>
    for TezlinkCtx<'kernel, 'operation, Host>
{
    fn big_map_get(
        &mut self,
        arena: &'parser Arena<Micheline<'parser>>,
        id: &BigMapId,
        key: &TypedValue,
    ) -> Result<Option<TypedValue<'parser>>, LazyStorageError> {
        let key_hashed = hash_key(key.clone());
        if id.is_temporary() {
            let info = self.get_temp_map(id)?;
            match info.map.get(&key_hashed) {
                None => info
                    .original
                    .clone()
                    .map(|original_id| self.big_map_get(arena, &original_id, key))
                    .unwrap_or(Ok(None)),
                Some(value) => {
                    let value_type =
                        &info.value_type.into_micheline_optimized_legacy(arena);
                    value
                        .clone()
                        .map(|encoded_value| {
                            let micheline = Micheline::decode_raw(arena, &encoded_value)?;
                            let decoded_value =
                                micheline.typecheck_value(self, value_type)?;
                            Ok(Some(decoded_value))
                        })
                        .unwrap_or(Ok(None))
                }
            }
        } else {
            let value_path = value_path(self.context, id, &key_hashed)?;
            if self.host.store_has(&value_path)?.is_none() {
                return Ok(None);
            }

            let value_type_path = value_type_path(self.context, id)?;
            let encoded_value_type = self.host.store_read_all(&value_type_path)?;
            let value_type = Micheline::decode_raw(arena, &encoded_value_type)?;

            let encoded_value = self.host.store_read_all(&value_path)?;
            let value = Micheline::decode_raw(arena, &encoded_value)?;
            Ok(Some(value.typecheck_value(self, &value_type)?))
        }
    }

    fn big_map_mem(
        &mut self,
        id: &BigMapId,
        key: &TypedValue,
    ) -> Result<bool, LazyStorageError> {
        let key_hashed = hash_key(key.clone());
        if id.is_temporary() {
            let info = self.get_temp_map(id)?;
            match info.map.get(&key_hashed) {
                None => info
                    .original
                    .clone()
                    .map(|original_id| self.big_map_mem(&original_id, key))
                    .unwrap_or(Ok(false)),
                Some(value) => Ok(value.is_some()),
            }
        } else {
            let path = value_path(self.context, id, &key_hashed)?;
            Ok(self.host.store_has(&path)?.is_some())
        }
    }

    fn big_map_update(
        &mut self,
        id: &BigMapId,
        key: TypedValue<'parser>,
        value: Option<TypedValue<'parser>>,
        emit: bool,
    ) -> Result<(), LazyStorageError> {
        let parser = Parser::new();
        let key_encoded = key.into_micheline_optimized_legacy(&parser.arena).encode();
        let key_hashed = digest_256(&key_encoded);
        let value_encoded =
            value.map(|v| v.into_micheline_optimized_legacy(&parser.arena).encode());
        if id.is_temporary() {
            self.update_temp_map(id, key_hashed.clone(), value_encoded.clone())?;
        } else {
            self.update_big_map(id, key_hashed.clone(), value_encoded.clone())?;
        }
        if emit {
            self.big_map_diff_update(&id.value, key_hashed, key_encoded, value_encoded);
        }
        Ok(())
    }

    fn big_map_get_type(
        &mut self,
        id: &BigMapId,
    ) -> Result<Option<(Type, Type)>, LazyStorageError> {
        if id.is_temporary() {
            let info = self.temp_maps.get(&id.value);
            Ok(info.map(|info| (info.key_type.clone(), info.value_type.clone())))
        } else {
            let big_map_path = big_map_path(self.context, id)?;
            if self.host.store_has(&big_map_path)?.is_none() {
                return Ok(None);
            }

            let arena = Arena::new();
            let key_type_path = key_type_path(self.context, id)?;
            let value_type_path = value_type_path(self.context, id)?;

            let encoded_key_type = self.host.store_read_all(&key_type_path)?;
            let key_type =
                Micheline::decode_raw(&arena, &encoded_key_type)?.parse_ty(self)?;

            let encoded_value_type = self.host.store_read_all(&value_type_path)?;
            let value_type =
                Micheline::decode_raw(&arena, &encoded_value_type)?.parse_ty(self)?;

            Ok(Some((key_type, value_type)))
        }
    }

    fn big_map_new(
        &mut self,
        key_type: &Type,
        value_type: &Type,
        emit: bool,
    ) -> Result<BigMapId, LazyStorageError> {
        let arena = Arena::new();
        let next_id_path = next_id_path(self.context)?;
        let id: BigMapId = read_nom_value(self.host, &next_id_path).unwrap_or(0.into());
        let key_type_path = key_type_path(self.context, &id)?;
        let value_type_path = value_type_path(self.context, &id)?;
        let key_type_encoded = key_type.into_micheline_optimized_legacy(&arena).encode();
        let value_type_encoded =
            value_type.into_micheline_optimized_legacy(&arena).encode();
        self.host
            .store_write_all(&value_type_path, &value_type_encoded)?;
        self.host
            .store_write_all(&key_type_path, &key_type_encoded)?;
        store_bin(&id.succ(), self.host, &next_id_path)
            .map_err(|e| LazyStorageError::BinWriteError(e.to_string()))?;

        // Write in the diff that there was an allocation
        if emit {
            self.big_map_diff_alloc(
                id.value.clone(),
                key_type_encoded,
                value_type_encoded,
            );
        }
        Ok(id)
    }

    fn big_map_copy(
        &mut self,
        id: &BigMapId,
        emit: bool,
    ) -> Result<BigMapId, LazyStorageError> {
        if id.is_temporary() {
            let info = self.get_temp_map(id)?.clone();
            let dest_id = match info.original {
                None => self.big_map_new(&info.key_type, &info.value_type, false),
                Some(original) => self.big_map_copy(&original, false),
            }?;
            for (key, value) in info.map {
                self.update_big_map(&dest_id, key, value)?;
            }
            if emit {
                self.big_map_diff_copy(dest_id.value.clone(), id.value.clone());
            }
            Ok(dest_id)
        } else {
            let next_id_path = next_id_path(self.context)?;
            let dest_id: BigMapId = read_nom_value(self.host, &next_id_path)
                .map_err(|e| LazyStorageError::NomReadError(e.to_string()))?;
            store_bin(&dest_id.succ(), self.host, &next_id_path)
                .map_err(|e| LazyStorageError::BinWriteError(e.to_string()))?;
            let src_path = big_map_path(self.context, id)?;

            let dest_path = big_map_path(self.context, &dest_id)?;
            self.host.store_copy(&src_path, &dest_path)?;

            if emit {
                self.big_map_diff_copy(dest_id.value.clone(), id.value.clone());
            }
            Ok(dest_id)
        }
    }

    fn big_map_remove(&mut self, id: &BigMapId) -> Result<(), LazyStorageError> {
        let big_map_path = big_map_path(self.context, id)?;
        self.host.store_delete(&big_map_path)?;

        // Write in the diff that there was a remove
        self.big_map_diff_remove(id.value.clone());
        Ok(())
    }

    fn next_temp_id(&mut self) -> BigMapId {
        let id = self.temporary_id;
        self.temporary_id += 1;
        (-id).into()
    }

    fn temp_map_new(
        &mut self,
        key_type: &Type,
        value_type: &Type,
    ) -> Result<BigMapId, LazyStorageError> {
        let new_id = self.temp_next_id();
        let info = TempMap::new(key_type.clone(), value_type.clone(), None);
        self.temp_maps.insert(new_id.value.clone(), info);

        let parser = Parser::new();
        self.big_map_diff_alloc(
            new_id.value.clone(),
            key_type
                .into_micheline_optimized_legacy(&parser.arena)
                .encode(),
            value_type
                .into_micheline_optimized_legacy(&parser.arena)
                .encode(),
        );
        Ok(new_id)
    }

    fn temp_map_copy(
        &mut self,
        origin: &BigMapId,
    ) -> Result<(BigMapId, usize), LazyStorageError> {
        let id = self.temp_next_id();
        if origin.is_temporary() {
            let info = self.temp_maps.get(&origin.value);
            match info {
                None => Err(LazyStorageError::TcError(
                    mir::typechecker::TcError::BigMapNotFound(origin.value.0.clone()),
                )),
                Some(info) => {
                    let info = info.clone();
                    let len = info.len();
                    self.temp_maps.insert(id.value.clone(), info);
                    Ok((id, len))
                }
            }
        } else {
            let types = self.big_map_get_type(origin)?;
            match types {
                None => Err(LazyStorageError::TcError(
                    mir::typechecker::TcError::BigMapNotFound(origin.value.0.clone()),
                )),
                Some((key_type, value_type)) => {
                    let info = TempMap::new(key_type, value_type, Some(origin.clone()));
                    self.temp_maps.insert(id.value.clone(), info);

                    self.big_map_diff_copy(id.value.clone(), origin.value.clone());
                    Ok((id, 0))
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use mir::ast::big_map::{
        dump_big_map_updates, BigMap, BigMapContent, BigMapFromLazyStorage,
    };
    use primitive_types::H256;
    use std::collections::BTreeMap;
    use tezos_evm_runtime::runtime::MockKernelHost;
    use tezos_tezlink::enc_wrappers::OperationHash;

    macro_rules! make_default_ctx {
        ($ctx:ident, $host: expr, $context: expr) => {
            let mut gas = mir::gas::Gas::default();
            let mut operation_counter = 0;
            let mut origination_nonce =
                OriginationNonce::initial(OperationHash(H256::zero()));
            let source = TezlinkImplicitAccount::from_public_key_hash(
                $context,
                &"tz1TSbthBCECxmnABv73icw7yyyvUWFLAoSP".try_into().unwrap(),
            )
            .unwrap();
            let mut $ctx = Ctx {
                host: $host,
                context: $context,
                gas: &mut gas,
                balance: 0,
                amount: 0,
                level: 0u32.into(),
                now: 0i64.into(),
                // default chain id NetXynUjJNZm7wi
                chain_id: tezos_crypto_rs::hash::ChainId::try_from(vec![
                    0xf3, 0xd4, 0x85, 0x54,
                ])
                .unwrap(),
                big_map_diff: BTreeMap::new(),
                self_address: "KT1BEqzn5Wx8uJrZNvuS9DVHmLvG9td3fDLi".try_into().unwrap(),
                sender: "KT1BEqzn5Wx8uJrZNvuS9DVHmLvG9td3fDLi".try_into().unwrap(),
                source: &source,
                temporary_id: 1,
                temp_maps: BTreeMap::new(),
                operation_counter: &mut operation_counter,
                origination_nonce: &mut origination_nonce,
            };
        };
    }

    #[track_caller]
    fn check_is_dumped_map(map: BigMap, id: BigMapId) {
        match map.content {
            BigMapContent::InMemory(_) => panic!("Big map has not been dumped"),
            BigMapContent::FromLazyStorage(map) => {
                assert_eq!((map.id, map.overlay), (id, BTreeMap::new()))
            }
            BigMapContent::Temporary {
                id: _,
                len: _,
                overlay: _,
            } => (),
        };
    }

    fn assert_big_map_eq<'a, Host: Runtime>(
        ctx: &mut TezlinkCtx<'_, '_, Host>,
        arena: &'a Arena<Micheline<'a>>,
        id: &BigMapId,
        key_type: Type,
        value_type: Type,
        content: BTreeMap<TypedValue<'a>, TypedValue<'a>>,
    ) {
        let (stored_key_type, stored_value_type) = ctx
            .big_map_get_type(id)
            .expect("Failed to read key and value types from storage")
            .expect("Big map should be present in storage");

        assert_eq!(stored_key_type, key_type);
        assert_eq!(stored_value_type, value_type);

        let big_map_path = big_map_path(ctx.context, id).unwrap();
        let nb_passed_keys = content.len();
        let nb_stored_keys = ctx.host.store_count_subkeys(&big_map_path).unwrap();
        // The big_map storage contains the key_type and value_type subkeys followed by the other keys corresponding to values
        assert_eq!(nb_passed_keys + 2, nb_stored_keys.try_into().unwrap());

        for (key, value) in &content {
            let stored_value = ctx
                .big_map_get(arena, id, key)
                .expect("Failed to read value from storage")
                .expect("Key should be present in storage");
            assert_eq!(&stored_value, value);
        }
    }

    #[test]
    fn test_map_from_memory() {
        let mut host = MockKernelHost::default();
        make_default_ctx!(storage, &mut host, &Context::init_context());
        let content = BTreeMap::from([
            (TypedValue::int(1), TypedValue::String("one".into())),
            (TypedValue::int(2), TypedValue::String("two".into())),
        ]);

        let mut map = BigMap {
            content: BigMapContent::InMemory(content.clone()),
            key_type: Type::Int,
            value_type: Type::String,
        };
        dump_big_map_updates(&mut storage, &[], &mut [&mut map]).unwrap();

        check_is_dumped_map(map, 0.into());

        assert_big_map_eq(
            &mut storage,
            &Arena::new(),
            &0.into(),
            Type::Int,
            Type::String,
            content,
        );
    }

    #[test]
    fn test_map_updates_to_storage() {
        let mut host = MockKernelHost::default();
        make_default_ctx!(storage, &mut host, &Context::init_context());
        let map_id = storage
            .big_map_new(&Type::Int, &Type::String, false)
            .unwrap();
        storage
            .big_map_update(
                &map_id,
                TypedValue::int(1),
                Some(TypedValue::String("a".into())),
                false,
            )
            .unwrap();
        storage
            .big_map_update(
                &map_id,
                TypedValue::int(2),
                Some(TypedValue::String("b".into())),
                false,
            )
            .unwrap();
        storage
            .big_map_update(
                &map_id,
                TypedValue::int(3),
                Some(TypedValue::String("c".into())),
                false,
            )
            .unwrap();

        storage
            .big_map_update(&map_id, TypedValue::int(2), None, false)
            .unwrap();
        storage
            .big_map_update(
                &map_id,
                TypedValue::int(3),
                Some(TypedValue::String("gamma".into())),
                false,
            )
            .unwrap();

        let expected_content = BTreeMap::from([
            (TypedValue::int(1), TypedValue::String("a".into())),
            (TypedValue::int(3), TypedValue::String("gamma".into())),
        ]);

        assert_big_map_eq(
            &mut storage,
            &Arena::new(),
            &map_id,
            Type::Int,
            Type::String,
            expected_content,
        );
    }

    #[test]
    fn test_copy() {
        let mut host = MockKernelHost::default();
        make_default_ctx!(storage, &mut host, &Context::init_context());
        let content = BTreeMap::from([
            (TypedValue::int(1), TypedValue::String("one".into())),
            (TypedValue::int(2), TypedValue::String("two".into())),
        ]);

        let mut map = BigMap {
            content: BigMapContent::InMemory(content.clone()),
            key_type: Type::Int,
            value_type: Type::String,
        };
        dump_big_map_updates(&mut storage, &[], &mut [&mut map]).unwrap();

        check_is_dumped_map(map, 0.into());

        let copied_id = storage
            .big_map_copy(&0.into(), false)
            .expect("Failed to copy big_map in storage");

        assert_eq!(copied_id, 1.into());

        assert_big_map_eq(
            &mut storage,
            &Arena::new(),
            &copied_id,
            Type::Int,
            Type::String,
            content,
        );
    }

    #[test]
    fn test_remove_big_map() {
        let mut host = MockKernelHost::default();
        make_default_ctx!(storage, &mut host, &Context::init_context());
        let map_id = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        storage
            .big_map_update(&map_id, TypedValue::int(0), Some(TypedValue::int(0)), false)
            .unwrap();
        storage.big_map_remove(&map_id).unwrap();
        assert!(!storage.big_map_mem(&map_id, &TypedValue::int(0)).unwrap());
    }

    #[test]
    fn test_remove_with_dump() {
        let mut host = MockKernelHost::default();
        make_default_ctx!(storage, &mut host, &Context::init_context());
        let map_id1 = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        storage
            .big_map_update(
                &map_id1,
                TypedValue::int(0),
                Some(TypedValue::int(0)),
                false,
            )
            .unwrap();
        let map_id2 = storage.big_map_new(&Type::Int, &Type::Int, false).unwrap();
        storage
            .big_map_update(
                &map_id2,
                TypedValue::int(0),
                Some(TypedValue::int(0)),
                false,
            )
            .unwrap();
        let content_diff = BigMapContent::FromLazyStorage(BigMapFromLazyStorage {
            id: map_id1.clone(),
            overlay: BTreeMap::from([(TypedValue::int(1), Some(TypedValue::int(1)))]),
        });
        let mut map1 = BigMap {
            content: content_diff,
            key_type: Type::Int,
            value_type: Type::Int,
        };

        dump_big_map_updates(
            &mut storage,
            &[map_id1.clone(), map_id2.clone()],
            &mut [&mut map1],
        )
        .unwrap();

        let expected_content = BTreeMap::from([
            (TypedValue::int(0), TypedValue::int(0)),
            (TypedValue::int(1), TypedValue::int(1)),
        ]);

        assert!(!storage.big_map_mem(&map_id2, &TypedValue::int(0)).unwrap());

        assert_big_map_eq(
            &mut storage,
            &Arena::new(),
            &map_id1,
            Type::Int,
            Type::Int,
            expected_content,
        );
    }

    // L1 receipts big_map diffs are in reverse order, this is mandatory for external tools that
    // except such an order.
    #[test]
    fn test_convert_big_map_diff_order() {
        let key_type = mir::ast::Micheline::prim0(mir::lexer::Prim::nat).encode();
        let value_type = mir::ast::Micheline::prim0(mir::lexer::Prim::unit).encode();
        let alloc_0 = StorageDiff::Alloc(Alloc {
            updates: vec![],
            key_type: key_type.clone(),
            value_type: value_type.clone(),
        });
        let alloc_5 = StorageDiff::Alloc(Alloc {
            updates: vec![],
            key_type: key_type.clone(),
            value_type: value_type.clone(),
        });
        let alloc_4 = StorageDiff::Alloc(Alloc {
            updates: vec![],
            key_type: key_type.clone(),
            value_type: value_type.clone(),
        });
        let mut map: BTreeMap<Zarith, StorageDiff> = BTreeMap::new();
        map.insert(0u64.into(), alloc_0.clone());
        map.insert(5u64.into(), alloc_5.clone());
        map.insert(4u64.into(), alloc_4.clone());
        let diff_list = convert_big_map_diff(map);
        let expected = Some(LazyStorageDiffList {
            diff: vec![
                LazyStorageDiff::BigMap(BigMapDiff {
                    id: 5u64.into(),
                    storage_diff: alloc_5,
                }),
                LazyStorageDiff::BigMap(BigMapDiff {
                    id: 4u64.into(),
                    storage_diff: alloc_4,
                }),
                LazyStorageDiff::BigMap(BigMapDiff {
                    id: 0u64.into(),
                    storage_diff: alloc_0,
                }),
            ],
        });
        assert_eq!(diff_list, expected, "Receipt should be in reverse order");
    }
}
