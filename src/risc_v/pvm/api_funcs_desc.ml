open Ctypes
module Types = Api_types

module Functions (S : FOREIGN) = struct
  open S

  let add =
    foreign "octez_risc_v_add" (uintptr_t @-> uintptr_t @-> returning uintptr_t)

  open Types

  let state_new =
    foreign "octez_risc_v_pvm_state_new" (void @-> returning (ptr State.t))
end
