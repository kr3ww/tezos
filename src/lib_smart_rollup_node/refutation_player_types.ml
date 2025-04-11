(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

type _ action =
  | Inject : unit action
  | Return_operation : L1_operation.t option action

module Request = struct
  type ('a, 'b) t =
    | Play : 'a action * Game.t -> ('a, error trace) t
    | Play_opening : 'a action * Game.conflict -> ('a, error trace) t

  type view = View : _ t -> view

  let view req = View req

  type eaction = Action : 'a action -> eaction

  let eaction_encoding =
    let open Data_encoding in
    string_enum
      [("inject", Action Inject); ("return_operation", Action Return_operation)]

  let encoding =
    let open Data_encoding in
    union
      [
        case
          (Tag 0)
          ~title:"Play"
          (obj3
             (req "request" (constant "play"))
             (req "action" eaction_encoding)
             (req "game" Game.encoding))
          (function View (Play (a, g)) -> Some ((), Action a, g) | _ -> None)
          (fun ((), Action a, g) -> View (Play (a, g)));
        case
          (Tag 1)
          ~title:"Play opening"
          (obj3
             (req "request" (constant "play_opening"))
             (req "action" eaction_encoding)
             (req "conflict" Game.conflict_encoding))
          (function
            | View (Play_opening (a, c)) -> Some ((), Action a, c) | _ -> None)
          (fun ((), Action a, c) -> View (Play_opening (a, c)));
      ]

  let pp ppf (View r) =
    match r with
    | Play (_, game) ->
        Format.fprintf
          ppf
          "Playing game %a"
          Data_encoding.Json.pp
          (Data_encoding.Json.construct Game.encoding game)
    | Play_opening (_, conflict) ->
        Format.fprintf
          ppf
          "Playing opening move for conflict against staker %a at our \
           commitment %a"
          Signature.Public_key_hash.pp
          conflict.other
          Data_encoding.Json.pp
          (Data_encoding.Json.construct
             Commitment.encoding
             conflict.our_commitment)
end
