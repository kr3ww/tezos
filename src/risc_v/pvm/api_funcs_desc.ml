open Ctypes
module Types = Api_types

module Functions (S : FOREIGN) = struct
  open S
  open Types

  let opt_box = ptr_opt

  let box = ptr

  let add =
    foreign "octez_risc_v_add" (uintptr_t @-> uintptr_t @-> returning uintptr_t)

  let state_new =
    foreign "octez_risc_v_pvm_state_new" (void @-> returning (opt_box State.t))

  let state_finalise =
    foreign "octez_risc_v_pvm_state_finalise" (box State.t @-> returning void)

  let state_setup_boot =
    foreign
      "octez_risc_v_pvm_state_setup_boot"
      (ptr State.t @-> ptr uint8_t @-> size_t @-> returning (opt_box State.t))

  let state_setup_hash =
    foreign "octez_risc_v_pvm_state_hash" (ptr State.t @-> returning uint64_t)

  let state_setup_status =
    foreign "octez_risc_v_pvm_state_status" (ptr State.t @-> returning Status.t)
end
