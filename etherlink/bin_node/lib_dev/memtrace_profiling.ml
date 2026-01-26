(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Memory profiling using Memtrace.

    This module uses the Memtrace library for memory profiling.
*)

module Events = struct
  include Internal_event.Simple

  let section = ["evm_node"; "memtrace_profiling"]

  let memtrace_started =
    declare_2
      ~section
      ~name:"memtrace_started"
      ~msg:"Memtrace profiling started (output: {file}, sampling_rate: {rate})"
      ~level:Notice
      ("file", Data_encoding.string)
      ("rate", Data_encoding.float)
end

(** Start memtrace profiling *)

let start () =
  let open Lwt_syntax in
  match Sys.getenv_opt "MEMTRACE" with
  | None -> return_unit
  | Some output_file ->
      let sampling_rate =
        Option.value
          (Sys.getenv_opt "MEMTRACE_RATE" |> Option.map float_of_string)
          ~default:Memtrace.default_sampling_rate
      in
      let* () = Events.(emit memtrace_started) (output_file, sampling_rate) in
      (* Start memtrace with the configured parameters *)
      let _tracer =
        Memtrace.trace_if_requested ~context:"octez-evm-node" ~sampling_rate ()
      in
      return_unit
