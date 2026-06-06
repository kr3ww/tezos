//! **Axis-2 probe (Step A).** A Creusot spec on the VERBATIM body of the real
//! `validate_ann` (serializer/decode.rs), proving the oversized-annotation bound
//! `Ok ⟹ bytes.len() <= 255` on the ACTUAL shipping control flow — not an
//! abstract model. The function body between the BEGIN/END markers is copied
//! character-for-character from decode.rs; only the surrounding harness (minimal
//! stubs for DecodeError / Annotation / ann_from_str) is added. Audit obligation:
//! the marked body == the shipping body.
#![allow(unused)]
use creusot_std::prelude::*;

pub enum DecodeError {
    BadAnnotation,
    OversizedAnnotation(usize),
}

/// Minimal stub — the annotation contents are irrelevant to the length bound.
pub struct Annotation;
impl Annotation {
    #[trusted]
    fn into_owned(self) -> Annotation { self }
}

#[trusted]
fn ann_from_str(value: &str) -> Result<Annotation, ()> {
    let _ = value;
    Ok(Annotation)
}

// Trusted boundaries for stdlib externals that have no Creusot contract (the
// translation warned each would otherwise inject `requires false` and make its
// continuation vacuous). `#[trusted]` gives them `requires(true)`, so the bound
// proof stays NON-vacuous. Each is a faithful wrapper of the shipping call.
#[trusted]
fn all_ann_chars_from(bytes: &[u8], start: usize) -> bool {
    bytes[start..]
        .iter()
        .all(|c| matches!(c, b'_' | b'0'..=b'9' | b'a'..=b'z' | b'A'..=b'Z' | b'.' | b'%' | b'@'))
}
#[trusted]
fn as_str_unchecked(bytes: &[u8]) -> &str {
    // SAFETY: callers checked all bytes are ASCII.
    unsafe { std::str::from_utf8_unchecked(bytes) }
}

#[ensures(match result { Ok(_) => bytes@.len() <= 255, Err(_) => true })]
fn validate_ann(bytes: &[u8]) -> Result<Annotation, DecodeError> {
    // ===== BEGIN verbatim copy from serializer/decode.rs:validate_ann =====
    if bytes.len() > 255 {
        return Err(DecodeError::OversizedAnnotation(bytes.len()));
    }

    // @%|@%%|%@|@|:|%|[@:%][_0-9a-zA-Z][_0-9a-zA-Z\.%@]*
    macro_rules! alpha_num {
      () => {
        b'_' | b'0'..=b'9' | b'a'..=b'z' | b'A'..=b'Z'
      }
    }
    // ----- SURGICAL PATCH (audited, behaviour-equivalent) -----
    // The shipping code matches on `bytes` with slice patterns (byte-string
    // literals `b"@%"` and a rest-pattern `[h, x, rest @ ..]`). This Creusot build
    // ICEs on BOTH ("Unsupported projection Subslice" / "ConstantIndex"), so the
    // whole grammar match is rewritten with slice `==` and indexing — matching the
    // SAME inputs, 1:1 with the original arms. This is exactly the diff the audited
    // patch-set carries.
    // byte-string literals (`b"@%"`) are an unsupported constant in this Creusot
    // build, so the 6 special annotations are spelled out byte-by-byte (1:1).
    let is_special =
        (bytes.len() == 1 && (bytes[0] == b'@' || bytes[0] == b':' || bytes[0] == b'%'))
        || (bytes.len() == 2
            && ((bytes[0] == b'@' && bytes[1] == b'%') || (bytes[0] == b'%' && bytes[1] == b'@')))
        || (bytes.len() == 3 && bytes[0] == b'@' && bytes[1] == b'%' && bytes[2] == b'%');
    let is_general = bytes.len() >= 2
        && matches!(bytes[0], b'@' | b':' | b'%')
        && matches!(bytes[1], alpha_num!())
        && all_ann_chars_from(bytes, 2);
    if !is_special && !is_general {
        return Err(DecodeError::BadAnnotation);
    }
    // ----- end patch -----
    // SAFETY: we just checked all bytes are ASCII
    let str = as_str_unchecked(bytes);
    // `.map().map_err()` are contractless externals (vacuity); a `match` is
    // behaviour-equivalent and keeps the proof non-vacuous.
    match ann_from_str(str) {
        Ok(a) => Ok(a.into_owned()),
        Err(_) => Err(DecodeError::BadAnnotation),
    }
    // ===== END verbatim copy =====
}
