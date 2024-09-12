(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

val alpha_to_alpha : Constants_parametric_repr.t -> Constants_parametric_repr.t

val from_previous_protocol :
  Constants_parametric_previous_repr.t -> Constants_parametric_repr.t
