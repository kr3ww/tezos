open Api
open Ctypes

let add (x : int) (y : int) =
  let x_ptr = Uintptr.of_int x in
  let y_ptr = Uintptr.of_int y in
  let res = Functions.add x_ptr y_ptr in
  Uintptr.to_int res

module State = struct
  type t = Types.State.t ptr

  let new_ () =
    let state = Functions.state_new () in
    match state with
    | None -> assert false
    | Some state ->
        Gc.finalise Functions.state_finalise state ;
        state

  let setup_boot state boot_sector =
    let data = CArray.of_string boot_sector in
    let state =
      Functions.state_setup_boot
        state
        (CArray.start data |> coerce (ptr char) (ptr uint8_t))
        (String.length boot_sector |> Unsigned.Size_t.of_int)
    in
    match state with None -> assert false | Some state -> state
end
