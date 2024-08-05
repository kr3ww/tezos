//! A module containing data types for keeping track of the kinds of calls
//! (CALL vs CREATE) in the EVM call stack.

use crate::maybe_borrowed::MaybeBorrowed;
use crate::Runtime;
use evm_runtime::{CallScheme, CreateScheme};
use primitive_types::H160;

pub struct TaggedRuntime<'borrow> {
	pub kind: RuntimeKind,
	pub inner: MaybeBorrowed<'borrow, Runtime>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RuntimeCreateInfo {
	pub address: H160,
	pub gas_before: u64,
	pub target_gas: Option<u64>,
	pub scheme: CreateScheme,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RuntimeCallInfo {
	pub address: H160,
	pub gas_before: u64,
	pub target_gas: Option<u64>,
	pub scheme: CallScheme,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RuntimeKind {
	Create(RuntimeCreateInfo),
	Call(RuntimeCallInfo),
	/// Special variant used only in `StackExecutor::execute`
	Execute,
}
