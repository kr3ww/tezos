(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Opaque handle to a pre-parsed, pre-typechecked Michelson script. *)
type prepared_script

(** [mir_prepare_script script parameter storage milligas] parses and
    typechecks the Michelson [script], storing the result along with the
    [parameter] and [storage] source strings for later interpretation.
    [milligas] controls the gas limit for typechecking.

    This function is meant to be called once, outside the benchmark loop. *)
val mir_prepare_script : string -> string -> string -> int -> prepared_script

(** [mir_run_interpret prepared milligas] runs only the interpreter on a
    previously prepared script. The parameter and storage are parsed (from the
    strings provided to {!mir_prepare_script}) and then interpreted.

    Returns the resulting storage as a string, or an error message prefixed
    with ["error: "].

    This is the function that should be timed by snoop. *)
val mir_run_interpret : prepared_script -> int -> string
