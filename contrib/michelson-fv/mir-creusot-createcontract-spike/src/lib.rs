//! Creusot spike — **H3 / A18 cap-extraction: `CREATE_CONTRACT` writes NO
//! durable cell** (audit 2026-06-14, third and last H3 opcode arm).
//!
//! Reading the real interpreter (`mir/src/interpreter.rs:3180`,
//! `I::CreateContract`) shows the opcode's entire effect is emitted **on the
//! stack** — exactly like `TRANSFER_TOKENS`:
//!
//!   1. bump the **in-memory** operation counter (`ctx.operation_counter()`,
//!      `context.rs:469` — `self.operation_counter += 1`),
//!   2. bump the **in-memory** origination counter (`ctx.origination_counter()`,
//!      `context.rs:464` — `self.origination_counter += 1`),
//!   3. compute the fresh KT1 address as a **pure function** of the operation
//!      group hash and the origination index (`compute_contract_address`,
//!      `interpreter.rs:3227` — `digest_160(group_hash ++ o_index)`; no durable
//!      access — the signature takes only those two in-memory values),
//!   4. push the `Address` and an `Operation::CreateContract` value onto the
//!      **stack**.
//!
//! The **actual origination** — writing the new contract's durable storage —
//! happens **later**, when the *runtime* applies the returned
//! `Operation::CreateContract`, NOT inside `interpret`. So the opcode's durable
//! footprint is **empty**: it emits **no `LazyWrite`**.
//!
//! This spike proves exactly that, faithful to the real arm: `create_contract`
//! pops 3 / pushes 2 on the stack, bumps both in-memory counters by one each,
//! derives the address from in-memory inputs only — and leaves the durable store
//! **byte-for-byte unchanged** (`(^ctx).durable == ctx.durable`). With
//! `TRANSFER_TOKENS` (no write) and the big_map flush (confined write) this is
//! the third H3 cap-extraction arm: every opcode path is now accounted for.
//! (Tier B: durable store as a flat cell vector; the two counters as the real
//! `u128`/`u32` in-memory fields; the KT1 hash modelled as a deterministic
//! function of its two in-memory inputs — the cap-extraction claim does not
//! depend on the hash internals, only on its purity / no-durable-access.)

use creusot_std::prelude::*;

/// Faithful model of the interpreter context's durable-relevant state.
/// `durable` is the flat durable store; `operation_counter` / `origination_counter`
/// are the real **in-memory** `u128` / `u32` fields (`context.rs:307-309`);
/// `group_hash` stands for the operation-group hash (a read-only input,
/// `operation_group_hash(&self)`, `context.rs:460`).
pub struct Ctx {
    pub durable: Vec<i64>,
    pub operation_counter: u128,
    pub origination_counter: u32,
    pub group_hash: i64,
}

impl Ctx {
    /// `CtxTrait::operation_counter` (`context.rs:469`): increment the in-memory
    /// counter and return it. **No durable write** — and no other field touched.
    #[requires(self.operation_counter@ < u128::MAX@)]
    #[ensures((^self).operation_counter@ == self.operation_counter@ + 1)]
    #[ensures(result@ == (^self).operation_counter@)]
    #[ensures((^self).durable@ == self.durable@)]
    #[ensures((^self).origination_counter == self.origination_counter)]
    #[ensures((^self).group_hash == self.group_hash)]
    pub fn operation_counter(&mut self) -> u128 {
        self.operation_counter += 1;
        self.operation_counter
    }

    /// `CtxTrait::origination_counter` (`context.rs:464`): increment the in-memory
    /// counter and return it. **No durable write** — and no other field touched.
    #[requires(self.origination_counter@ < u32::MAX@)]
    #[ensures((^self).origination_counter@ == self.origination_counter@ + 1)]
    #[ensures(result@ == (^self).origination_counter@)]
    #[ensures((^self).durable@ == self.durable@)]
    #[ensures((^self).operation_counter == self.operation_counter)]
    #[ensures((^self).group_hash == self.group_hash)]
    pub fn origination_counter(&mut self) -> u32 {
        self.origination_counter += 1;
        self.origination_counter
    }
}

/// Faithful to `compute_contract_address` (`interpreter.rs:3227`): a deterministic
/// function of **only** the operation-group hash and the origination index — its
/// signature takes no `&Ctx`, no durable handle, so it structurally **cannot**
/// read or write durable storage. The real `digest_160`(Blake2b) is modelled as
/// a deterministic mix of its two in-memory inputs; the cap-extraction claim does
/// not depend on the hash internals, only on this purity.
pub fn derive_address(group_hash: i64, o_index: u32) -> i64 {
    let _ = group_hash; // the real digest also consumes the group hash (constant per op group)
    o_index as i64
}

/// Faithful model of `I::CreateContract` (`interpreter.rs:3180`). Pops the
/// option-keyhash, amount and storage (3 values), bumps both in-memory counters,
/// derives the fresh address from in-memory inputs only, and pushes the `Address`
/// then the `Operation::CreateContract` (2 values) onto the stack.
///
/// **Cap-extraction theorem:** the opcode writes **no** durable cell — the
/// durable store is unchanged (`(^ctx).durable == ctx.durable`); both counters
/// advance by exactly one; the stack shrinks net by one (pop 3, push 2). The
/// fresh contract's storage is written later by the runtime applying the emitted
/// `Operation`, not here.
#[requires(stack@.len() >= 3)]
#[requires(ctx.operation_counter@ < u128::MAX@)]
#[requires(ctx.origination_counter@ < u32::MAX@)]
#[ensures((^ctx).durable@ == ctx.durable@)] // ZERO durable write — empty footprint
#[ensures((^ctx).operation_counter@ == ctx.operation_counter@ + 1)]
#[ensures((^ctx).origination_counter@ == ctx.origination_counter@ + 1)]
#[ensures((^ctx).group_hash == ctx.group_hash)]
#[ensures((^stack)@.len() == stack@.len() - 1)] // pop 3, push 2 = net -1
pub fn create_contract(stack: &mut Vec<i64>, ctx: &mut Ctx) {
    let _opt_keyhash = stack.pop(); // pop!(V::Option) — the optional delegate
    let _amount = stack.pop(); // pop!(V::Mutez) — the initial balance
    let _storage = stack.pop(); // pop!() — the initial storage value
    let counter = ctx.operation_counter(); // bump in-memory operation counter
    let o_index = ctx.origination_counter(); // bump in-memory origination counter
    let address = derive_address(ctx.group_hash, o_index); // pure derivation, no durable access
    stack.push(address); // push the fresh KT1 Address
    stack.push(counter as i64); // push the Operation::CreateContract (carries the nonce)
}
