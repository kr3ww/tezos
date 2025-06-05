(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** [run ?wait_finished ?force interpreter level] triggers garbage collection
    for the node in accordance with [node_ctxt.config.gc_parameters]. Upon
    completion, all data for L2 levels lower than [level] will be removed. If
    [wait_finished] is [true], the call blocks until the GC completes, otherwise
    it is run asynchronously. When [force = true], a GC is triggered
    independently of [node_ctxt.config.gc_parameters]. *)
val run :
  ?wait_finished:bool ->
  ?force:bool ->
  Interpreter_process.t ->
  level:int32 ->
  unit tzresult Lwt.t
