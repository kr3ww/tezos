(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 TriliTech <contact@trilitech.com>                      *)
(*                                                                           *)
(*****************************************************************************)

type state = Riscv.state

type proof = Riscv.proof

val make_empty_state : unit -> state

module type S = sig
  include Sc_rollup_PVM_sig.S

  val parse_boot_sector : string -> string option

  val pp_boot_sector : Format.formatter -> string -> unit
end

module Protocol_implementation :
  S
    with type context = unit
     and type state = Riscv.state
     and type proof = Riscv.proof
