// SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

//! DAL proof carriage — **Model B helper (FR-019 revised), NOT the v1 path.**
//!
//! v1 uses **Model A**: the proof rides in the operation, the sequencer blueprint
//! that carries it is DAL-delivered, and the gateway reads the proof **inline** at
//! apply (no per-op `reveal_dal_page`). This module implements **Model B** — where
//! the operation carries a DAL *slot reference* and the runtime reassembles the proof
//! blob from DAL pages — for the later case where blueprint saturation requires
//! keeping the proof off the blueprint (this is what TzEL does, forced by its 4 KB
//! inbox). Kept decoupled from the rollup host via [`DalPageReader`] so it is
//! unit-testable; mirrors the kernel's `import_dal_slot`.

use crate::VerifyError;

/// Minimal page-reveal capability — the rollup host's `reveal_dal_page`, abstracted
/// so the reassembly logic does not depend on the SDK and can be tested with a fake.
pub trait DalPageReader {
    /// Reveal one DAL page into `buf`; return the number of bytes written
    /// (0 — or anything `!= buf.len()` — means the page is unavailable).
    fn reveal_dal_page(
        &mut self,
        published_level: i32,
        slot_index: u8,
        page_index: i16,
        buf: &mut [u8],
    ) -> usize;
}

/// A reference to a proof published on the DAL (FR-019). `proof_len` is the proof's
/// actual byte length within the (page-padded) slot.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DalProofRef {
    pub published_level: u32,
    pub slot_index: u8,
    pub slot_size: u64,
    pub page_size: u64,
    pub proof_len: usize,
}

/// Reassemble the proof bytes from DAL pages (mirrors the kernel's `import_dal_slot`).
/// Any short/unavailable page → [`VerifyError::DalUnavailable`] (maps to a clean
/// revert — FR-019). The returned vec is exactly `proof_len` bytes.
pub fn reassemble_dal_proof<R: DalPageReader>(
    reader: &mut R,
    r: &DalProofRef,
) -> Result<Vec<u8>, VerifyError> {
    // From the protocol's perspective levels are in [0; 2^31[; reject anything else,
    // a zero/non-dividing page size, or a proof longer than the slot.
    if r.published_level > i32::MAX as u32
        || r.page_size == 0
        || r.slot_size == 0
        || r.slot_size % r.page_size != 0
        || r.proof_len as u64 > r.slot_size
    {
        return Err(VerifyError::DalUnavailable);
    }
    let page_size = r.page_size as usize;
    let mut slot = vec![0u8; r.slot_size as usize];
    let number_of_pages = (r.slot_size / r.page_size) as i16;
    let mut page_start = 0usize;
    for page_index in 0..number_of_pages {
        let imported = reader.reveal_dal_page(
            r.published_level as i32,
            r.slot_index,
            page_index,
            &mut slot[page_start..page_start + page_size],
        );
        if imported == page_size {
            page_start += page_size;
        } else {
            return Err(VerifyError::DalUnavailable);
        }
    }
    slot.truncate(r.proof_len);
    Ok(slot)
}
