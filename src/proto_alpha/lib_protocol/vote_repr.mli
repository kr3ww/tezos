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

(** a protocol change proposal *)
type proposal = Protocol_hash.t

(** votes can be for, against or neutral.
    Neutral serves to count towards a quorum *)
type ballot = Yay | Nay | Pass

val ballot_encoding : ballot Data_encoding.t

val equal_ballot : ballot -> ballot -> bool

val pp_ballot : Format.formatter -> ballot -> unit

(** Governance participation choice for delegates.
    [Opt_out] excludes the delegate from governance voting.
    [Opt_in] includes the delegate in governance voting (re-joins). *)
type governance_participation = Opt_out | Opt_in

(** Encoding for {!governance_participation}. *)
val governance_participation_encoding : governance_participation Data_encoding.t

(** Pretty-printer for {!governance_participation}. *)
val pp_governance_participation :
  Format.formatter -> governance_participation -> unit

(** String representation of {!governance_participation}. *)
val governance_participation_to_string : governance_participation -> string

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

(** Encoding for {!governance_participation_status}. *)
val governance_participation_status_encoding :
  governance_participation_status Data_encoding.t
