// SPDX-FileCopyrightText: 2023 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::ffi::c_void;

///
pub struct State;

///
pub struct Proof;

///
pub struct Hash;

///
pub struct Input;

///
pub struct InputRequest;

///
pub struct OutputProof;

///
pub struct Output;

///
#[no_mangle]
pub extern "C" fn octez_risc_v_state_hash(_state: &State) -> Box<Hash> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_initial_state() -> Box<State> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_install_boot_sector(
    _state: &State,
    _boot_sector: *const u8,
    _boot_sector_len: usize,
) -> Box<State> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_is_input_state(_state: &State) -> Box<InputRequest> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_set_input(_state: &State, _input: &Input) -> Box<State> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_eval(_state: &State) -> Box<State> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_get_current_level(_state: &State) -> usize {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_proof_start(_proof: &Proof) -> Box<Hash> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_proof_stop(_proof: &Proof) -> Box<Hash> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_verify_proof(
    _proof: &Proof,
    _input: Option<&Input>,
) -> Option<Box<InputRequest>> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_produce_proof(
    _state: &State,
    _input: Option<&Input>,
) -> Option<Box<Proof>> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_output_of_output_proof(_proof: &OutputProof) -> Box<Output> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_state_of_output_proof(_proof: &OutputProof) -> Box<Hash> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_verify_output_proof(_proof: &OutputProof) -> Option<Box<Output>> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_produce_output_proof(
    _state: &State,
    _output: &Output,
) -> Option<Box<OutputProof>> {
    todo!()
}

///
#[no_mangle]
pub extern "C" fn octez_risc_v_check_dissection(
    _default_sections: usize,
    _start_chunk: *const c_void,
    _stop_chunk: *const c_void,
    _chunks: *const c_void,
    _chunks_len: usize,
) -> bool {
    todo!()
}
