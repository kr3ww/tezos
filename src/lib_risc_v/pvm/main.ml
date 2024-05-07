open Tezos_layer2_store

module Make (I: Context_sigs.S) = struct
  type state = unit

  let pp state = failwith "Risc-V PVM: pp"

  type context = unit (* I.context *)

  (*type hash = Sc_rollup_repr.State_hash.t*)
  type hash = I.hash

  (*type proof = I.Proof.t*)
  type proof = unit

  let proof_encoding = failwith "Risc-V PVM: proof_encoding not implemented"

  let proof_start_state = failwith "Risc-V PVM: proof_start_state not implemented"

  let proof_stop_state = failwith "Risc-V PVM: proof_stop_state not implemented"

  let state_hash state = failwith "Risc-V PVM: state_hash not implemented"

  let initial_state empty_state = failwith "Risc-V PVM: initial_state not implemented"

  let install_boot_sector state s = failwith "Risc-V PVM: install_boot_loader not implemented"

  let is_input_state is_reveal_enabled state = failwith "Risc-V PVM: is_input_state not implemented"

  let set_input input state = failwith "Risc-V PVM: set_input not implemented"

  let eval state = failwith "Risc-V PVM: eval not implemented"

  let verify_proof is_reveal_enabled input_opt proof = failwith "Risc-V PVM: verify_proof not implemented"

  let produce_proof context is_reveal_enabled input_opt state = failwith "Risc-V PVM: verify_proof not implemented"

  type output_proof = proof

  let output_proof_encoding = failwith "Risc-V PVM: output_proof_encoding not implemented"

  let output_of_output_proof output_proof = failwith "Risc-V PVM: output_of_output_proof not implemented"

  let state_of_output_proof output_proof = failwith "Risc-V PVM: state_of_output_proof not implemented"

  let verify_output_proof output_proof = failwith "Risc-V PVM: verify_output_proof not implemented"

  let produce_output_proof context state output = failwith "Risc-V PVM: produce_output_proof not implemented"

  let check_dissection
    default_number_of_sections
    start_chunk
    stop_chunk
    dissection_chunks = failwith "Risc-V PVM: check_dissection not implemented"

  let get_current_level state = failwith "Risc-V PVM: get_current_level not implemented"
end

module risc_v_pvm = Make(Riscv_context)
