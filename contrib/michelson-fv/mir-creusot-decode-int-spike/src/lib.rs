//! **Axis-2 probe (Step B).** A Creusot spec on the REAL `decode_int` LOOP
//! structure (serializer/decode.rs), with `bitvec` + `num-bigint` isolated as
//! trusted boundaries (the audited "bitvec -> primitives" patch). The control
//! flow (first-byte sign via bit 6, continuation via bit 7, the `break`, the `?`)
//! is kept faithful. Goal of this first cut: the loop is panic-free, and it
//! TERMINATES (totality — the no-stack-overflow / no-hang property class) with an
//! explicit loop variant over the remaining input.
#![allow(unused)]
use creusot_std::prelude::*;

pub enum DecodeError { UnexpectedEOF }
pub enum Sign { Plus, Minus }
/// num-bigint boundary (trusted leaf).
pub struct BigIntM;
pub enum Micheline { Int(BigIntM) }

#[trusted]
fn from_bytes_le(sign: Sign, bytes: &[u8]) -> BigIntM { let _ = sign; let _ = bytes; BigIntM }

/// bit access (the `view_bits::<Lsb0>()` + indexing of `bitvec`) — trusted leaf.
#[trusted]
fn bit(byte: u8, i: usize) -> bool { (byte >> i) & 1 == 1 }

/// the bit accumulator (`BitVec<u8, Lsb0>`) — trusted leaf.
struct BitAcc { bytes: Vec<u8> }
impl BitAcc {
    #[trusted] fn new() -> Self { BitAcc { bytes: Vec::new() } }
    #[trusted] fn extend(&mut self, byte: u8, n: usize) { let _ = (byte, n); }
    #[trusted] fn finish(self) -> Vec<u8> { self.bytes }
}

/// the byte iterator (`BytesIt`) — trusted leaf; the contract pins what the loop
/// variant needs: a successful read strictly advances `pos`, and `None` only at end.
struct BytesIt<'a> { data: &'a [u8], pos: usize }
impl<'a> BytesIt<'a> {
    #[trusted]
    #[ensures(match result {
        Some(_) => (^self).pos@ == self.pos@ + 1 && self.pos@ < self.data@.len()
                   && (^self).data@ == self.data@,
        None    => ^self == *self && self.pos@ >= self.data@.len(),
    })]
    fn next_ref(&mut self) -> Option<u8> {
        if self.pos < self.data.len() { let b = self.data[self.pos]; self.pos += 1; Some(b) } else { None }
    }
}

#[requires(bytes.pos@ <= bytes.data@.len())]
fn decode_int(bytes: &mut BytesIt) -> Result<Micheline, DecodeError> {
    let mut acc = BitAcc::new();
    let mut sign = Sign::Plus;
    let mut first = true;
    let n = snapshot!(bytes.data@.len());
    // ===== loop structure verbatim from decode.rs (bitvec calls -> trusted helpers) =====
    #[invariant(bytes.data@.len() == *n)]
    #[invariant(bytes.pos@ <= *n)]
    #[variant(*n - bytes.pos@)]
    loop {
        let byte = match bytes.next_ref() {
            Some(b) => b,
            None => return Err(DecodeError::UnexpectedEOF),
        };
        let data_len: usize = if first {
            sign = if bit(byte, 6) { Sign::Minus } else { Sign::Plus };
            first = false;
            6
        } else {
            7
        };
        acc.extend(byte, data_len);
        if !bit(byte, 7) {
            break;
        }
    }
    Ok(Micheline::Int(from_bytes_le(sign, &acc.finish())))
}
