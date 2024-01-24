type state

let pp _state = assert false

type context

type hash = Hash of bytes

type proof

let proof_encoding = assert false

let proof_start_state _state = assert false

let proof_stop_state _state = assert false

let state_hash _state = assert false

let initial_state ~empty:_empty = assert false

let install_boot_sector _state _boot_sector = assert false

let is_input_state ~is_reveal_enabled:_ _state = assert false

let set_input _input _state = assert false

let eval _state = assert false

let verify_proof ~is_reveal_enabled:_ _input _proof = assert false

let produce_proof _context ~is_reveal_enabled:_ _input _state = assert false

type output_proof

let output_proof_encoding = assert false

let output_of_output_proof _proof = assert false

let state_of_output_proof _proof = assert false

let verify_output_proof _proof = assert false

let produce_output_proof _contxet _state _output = assert false

let check_dissection ~default_number_of_sections:_ ~start_chunk:_ ~stop_chunk:_
    _chunks =
  assert false

let get_current_level _state = assert false

module Internal_for_tests = struct
  let insert_falure _state = assert false
end
