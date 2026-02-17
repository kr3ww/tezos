(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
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

type proposal = Protocol_hash.t

type ballot = Yay | Nay | Pass

let ballot_encoding =
  let of_int8 = function
    | 0 -> Ok Yay
    | 1 -> Ok Nay
    | 2 -> Ok Pass
    | _ -> Error "ballot_of_int8"
  in
  let to_int8 = function Yay -> 0 | Nay -> 1 | Pass -> 2 in
  let open Data_encoding in
  (* union *)
  splitted
    ~binary:(conv_with_guard to_int8 of_int8 int8)
    ~json:(string_enum [("yay", Yay); ("nay", Nay); ("pass", Pass)])

let equal_ballot a b =
  match (a, b) with Yay, Yay | Nay, Nay | Pass, Pass -> true | _ -> false

let pp_ballot ppf = function
  | Yay -> Format.fprintf ppf "yay"
  | Nay -> Format.fprintf ppf "nay"
  | Pass -> Format.fprintf ppf "pass"

type governance_participation = Opt_out | Opt_in

let governance_participation_to_string = function
  | Opt_out -> "opt_out"
  | Opt_in -> "opt_in"

let pp_governance_participation ppf participation =
  Format.fprintf ppf "%s" (governance_participation_to_string participation)

let governance_participation_encoding =
  Data_encoding.string_enum [("opt_out", Opt_out); ("opt_in", Opt_in)]

(** Status stored for delegates who have changed their governance participation.
    Delegates not in storage are participating (the default).
    
    - [Opted_out]: Delegate is currently opted out of governance
    - [Pending_opt_out]: Delegate will opt out at end of current voting period
    - [Pending_opt_in]: Delegate is opted out but will rejoin at end of current
      voting period
    
    Note: The presence of a [Pending_*] entry implicitly indicates the delegate
    has already submitted a governance participation operation this period,
    since pending states are resolved at each period boundary. *)
type governance_participation_status =
  | Opted_out
  | Pending_opt_out
  | Pending_opt_in

let governance_participation_status_encoding =
  let open Data_encoding in
  union
    [
      case
        (Tag 0)
        ~title:"Opted_out"
        (obj1 (req "status" (constant "opted_out")))
        (function Opted_out -> Some () | _ -> None)
        (fun () -> Opted_out);
      case
        (Tag 1)
        ~title:"Pending_opt_out"
        (obj1 (req "status" (constant "pending_opt_out")))
        (function Pending_opt_out -> Some () | _ -> None)
        (fun () -> Pending_opt_out);
      case
        (Tag 2)
        ~title:"Pending_opt_in"
        (obj1 (req "status" (constant "pending_opt_in")))
        (function Pending_opt_in -> Some () | _ -> None)
        (fun () -> Pending_opt_in);
    ]
