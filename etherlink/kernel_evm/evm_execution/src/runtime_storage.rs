// SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::ops::Range;

use evm::{
    Context, ExitError, ExitFatal, ExitReason, ExitSucceed, Machine, Memory,
    Runtime as EvmRuntime, Stack, Valids,
};
use host::{path::RefPath, runtime::RuntimeError};
use primitive_types::{H256, U256};
use tezos_smart_rollup_host::runtime::Runtime;

const MACHINE_RETURN_START: RefPath =
    RefPath::assert_from(b"/evm/runtime/machine/return/start");
const MACHINE_RETURN_END: RefPath =
    RefPath::assert_from(b"/evm/runtime/machine/return/end");
const MACHINE_POSITION_OK: RefPath =
    RefPath::assert_from(b"/evm/runtime/machine/position/ok");
const MACHINE_POSITION_ERROR: RefPath =
    RefPath::assert_from(b"/evm/runtime/machine/position/error");
const STACK_DATA_PATH: RefPath = RefPath::assert_from(b"/evm/runtime/stack/data");
const STACK_DATA_LEN: RefPath = RefPath::assert_from(b"/evm/runtime/stack/data_len");
const STACK_LIMIT_PATH: RefPath = RefPath::assert_from(b"/evm/runtime/stack/limit");
const VALIDS_VEC: RefPath = RefPath::assert_from(b"/evm/runtime/valids");
const MEMORY_LIMIT: RefPath = RefPath::assert_from(b"/evm/runtime/memory/limit");
const MEMORY_DATA: RefPath = RefPath::assert_from(b"/evm/runtime/memory/data");
const MEMORY_EFFECTIVE_LEN: RefPath =
    RefPath::assert_from(b"/evm/runtime/memory/effetive_len");

#[inline]
fn store_usize<Host: Runtime>(
    host: &mut Host,
    path: &RefPath,
    v: usize,
) -> Result<(), RuntimeError> {
    host.store_write_all(path, &v.to_le_bytes())
}

#[inline]
fn read_usize<Host: Runtime>(
    host: &mut Host,
    path: &RefPath,
) -> Result<usize, RuntimeError> {
    let mut bytes = [0; std::mem::size_of::<usize>()];
    host.store_read_slice(path, 0, bytes.as_mut_slice())?;
    Ok(usize::from_le_bytes(bytes))
}

#[inline]
fn store_u256<Host: Runtime>(
    host: &mut Host,
    path: &RefPath,
    v: U256,
) -> Result<(), RuntimeError> {
    let mut buffer = [0; 32];
    v.to_little_endian(&mut buffer);
    host.store_write_all(path, &buffer)
}

#[inline]
fn read_u256<Host: Runtime>(
    host: &mut Host,
    path: &RefPath,
) -> Result<U256, RuntimeError> {
    let mut bytes = [0; std::mem::size_of::<U256>()];
    host.store_read_slice(path, 0, bytes.as_mut_slice())?;
    Ok(U256::from_little_endian(&bytes))
}

pub fn store_stack<Host: Runtime>(
    host: &mut Host,
    stack: Stack,
) -> Result<(), RuntimeError> {
    let data = stack.data();
    for (offset, value) in data.iter().enumerate() {
        host.store_write(
            &STACK_DATA_PATH,
            value.as_bytes(),
            offset * H256::len_bytes(),
        )?
    }
    store_usize(host, &STACK_DATA_LEN, data.len())?;
    store_usize(host, &STACK_LIMIT_PATH, stack.limit())
}

pub fn read_stack<Host: Runtime>(host: &mut Host) -> Result<Stack, RuntimeError> {
    let data_len = read_usize(host, &STACK_DATA_LEN)?;
    let limit = read_usize(host, &STACK_DATA_PATH)?;
    let mut data = Vec::with_capacity(data_len);
    for offset in 0..data_len {
        let bytes_of_h256 = host.store_read(
            &STACK_DATA_PATH,
            offset * H256::len_bytes(),
            H256::len_bytes(),
        )?;
        let value = H256::from_slice(&bytes_of_h256);
        data.push(value)
    }
    Ok(Stack::rebuild(data, limit))
}

pub fn store_valids<Host: Runtime>(
    host: &mut Host,
    valids: Valids,
) -> Result<(), RuntimeError> {
    for (offset, bool) in valids.internal_vec().iter().enumerate() {
        host.store_write(&VALIDS_VEC, &[*bool as u8], offset)?
    }
    Ok(())
}

pub fn read_valids<Host: Runtime>(host: &mut Host) -> Result<Valids, RuntimeError> {
    let vec_length = host.store_value_size(&VALIDS_VEC)?;
    let mut valids = Vec::with_capacity(vec_length);
    for offset in 0..vec_length {
        let b = host.store_read(&VALIDS_VEC, offset, 1)?;
        valids.push(b[0] != 0)
    }
    Ok(Valids::rebuild(valids))
}

pub fn exit_succeed_to_byte(e: &ExitSucceed) -> u8 {
    match e {
        ExitSucceed::Stopped => 0,
        ExitSucceed::Returned => 1,
        ExitSucceed::Suicided => 2,
    }
}

pub fn exit_error_to_bytes(e: &ExitError) -> Vec<u8> {
    match e {
        ExitError::StackUnderflow => vec![0],
        ExitError::StackOverflow => vec![1],
        ExitError::InvalidJump => vec![2],
        ExitError::InvalidRange => vec![3],
        ExitError::DesignatedInvalid => vec![4],
        ExitError::CallTooDeep => vec![5],
        ExitError::CreateCollision => vec![6],
        ExitError::CreateContractLimit => vec![7],
        ExitError::InvalidCode(opcode) => vec![8, opcode.as_u8()],
        ExitError::OutOfOffset => vec![9],
        ExitError::OutOfGas => vec![10],
        ExitError::OutOfFund => vec![11],
        ExitError::PCUnderflow => vec![12],
        ExitError::CreateEmpty => vec![13],
        ExitError::Other(msg) => {
            let mut bytes = msg.as_bytes().to_vec();
            bytes.insert(0, 14);
            bytes
        }
        ExitError::MaxNonce => vec![15],
    }
}

pub fn exit_fatal_to_bytes(e: &ExitFatal) -> Vec<u8> {
    match e {
        ExitFatal::NotSupported => vec![0],
        ExitFatal::UnhandledInterrupt => vec![1],
        ExitFatal::CallErrorAsFatal(e) => {
            let mut bytes = exit_error_to_bytes(e);
            bytes.insert(0, 2);
            bytes
        }
        ExitFatal::Other(msg) => {
            let mut bytes = msg.as_bytes().to_vec();
            bytes.insert(0, 3);
            bytes
        }
    }
}

pub fn exit_reason_to_bytes(e: &ExitReason) -> Vec<u8> {
    match e {
        ExitReason::Succeed(s) => {
            let byte = exit_succeed_to_byte(s);
            vec![0, byte]
        }
        ExitReason::Error(s) => {
            let mut bytes = exit_error_to_bytes(s);
            bytes.insert(0, 1);
            bytes
        }
        ExitReason::Revert(_) => {
            // There's only one revert case
            vec![2]
        }
        ExitReason::Fatal(f) => {
            let mut bytes = exit_fatal_to_bytes(f);
            bytes.insert(0, 3);
            bytes
        }
    }
}

pub fn store_position<Host: Runtime>(
    host: &mut Host,
    position: &Result<usize, ExitReason>,
) -> Result<(), RuntimeError> {
    match position {
        Ok(v) => store_usize(host, &MACHINE_POSITION_OK, *v),
        Err(e) => host.store_write_all(&MACHINE_POSITION_ERROR, &exit_reason_to_bytes(e)),
    }
}

pub fn read_position<Host: Runtime>(
    host: &mut Host,
) -> Result<Result<usize, ExitReason>, RuntimeError> {
    // TODO: implement reading exit reason
    let v = read_usize(host, &MACHINE_POSITION_OK)?;
    Ok(Ok(v))
}

pub fn store_memory<Host: Runtime>(
    host: &mut Host,
    memory: &Memory,
) -> Result<(), RuntimeError> {
    store_usize(host, &MEMORY_LIMIT, memory.limit())?;
    store_u256(host, &MEMORY_EFFECTIVE_LEN, memory.effective_len())?;
    host.store_write_all(&MEMORY_DATA, memory.data())
}

pub fn read_memory<Host: Runtime>(host: &mut Host) -> Result<Memory, RuntimeError> {
    let limit = read_usize(host, &MEMORY_LIMIT)?;
    let effective_len = read_u256(host, &MEMORY_EFFECTIVE_LEN)?;
    let data = host.store_read_all(&MEMORY_DATA)?.to_vec();
    Ok(Memory::rebuild(data, effective_len, limit))
}

pub fn store_range<Host: Runtime>(
    host: &mut Host,
    r: Range<U256>,
) -> Result<(), RuntimeError> {
    store_u256(host, &MACHINE_RETURN_START, r.start)?;
    store_u256(host, &MACHINE_RETURN_END, r.end)
}

pub fn read_range<Host: Runtime>(host: &mut Host) -> Result<Range<U256>, RuntimeError> {
    let start = read_u256(host, &MACHINE_RETURN_START)?;
    let end = read_u256(host, &MACHINE_RETURN_END)?;
    Ok(Range { start, end })
}

pub fn store_machine(_machine: Machine) {}

pub fn store_context(_context: Context) {}

pub fn store_runtime(_runtime: EvmRuntime) {}
