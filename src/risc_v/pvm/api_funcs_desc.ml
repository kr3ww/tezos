open Ctypes
open Api_types

module Functions (S : FOREIGN) = struct
  open S

  (** Reference to an owned value *)
  let ref = ptr

  (** Owned value *)
  let owned = ptr

  (** Owned optional value *)
  let opt_owned = ptr_opt

  let state_hash =
    foreign "octez_risc_v_state_hash" (ptr State.t @-> returning (owned Hash.t))

  let set_input =
    foreign
      "octez_risc_v_set_input"
      (ptr State.t @-> ptr Input.t @-> returning (owned State.t))

  let eval =
    foreign "octez_risc_v_eval" (ptr State.t @-> returning (owned State.t))

  let get_current_level =
    foreign "octez_risc_v_get_current_level" (ptr State.t @-> returning size_t)

  let proof_start =
    foreign "octez_risc_v_proof_start" (ptr Proof.t @-> returning (owned Hash.t))

  let proof_stop =
    foreign "octez_risc_v_proof_stop" (ptr Proof.t @-> returning (owned Hash.t))

  let verify_proof =
    foreign
      "octez_risc_v_verify_proof"
      (ptr Proof.t @-> ptr_opt Input.t @-> returning (owned InputRequest.t))

  let produce_proof =
    foreign
      "octez_risc_v_produce_proof"
      (ptr State.t @-> ptr_opt Input.t @-> returning (opt_owned Proof.t))

  let output_of_output_proof =
    foreign
      "octez_risc_v_output_of_output_proof"
      (ptr OutputProof.t @-> returning (owned Output.t))

  let state_of_output_proof =
    foreign
      "octez_risc_v_state_of_output_proof"
      (ptr OutputProof.t @-> returning (owned Hash.t))

  let verify_output_proof =
    foreign
      "octez_risc_v_verify_output_proof"
      (ptr OutputProof.t @-> returning (opt_owned Output.t))

  let produce_output_proof =
    foreign
      "octez_risc_v_produce_output_proof"
      (ptr State.t @-> ptr Output.t @-> returning (opt_owned OutputProof.t))

  let check_dissection =
    foreign
      "octez_risc_v_check_dissection"
      (size_t @-> ptr void @-> ptr void @-> ptr void @-> size_t
     @-> returning bool)
end
