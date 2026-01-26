(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2026 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Memory profiling using Memtrace for comprehensive memory tracing.

    This module provides instrumentation for memory profiling of the EVM node
    using the Memtrace library.

    Memtrace produces CTF (Common Trace Format) files that can be analyzed with
    various tools including the memtrace viewer.

    {2 Usage Example}

    {[
      MEMTRACE=rpc_trace.cft ./octez-evm-node experimental run rpc --config-file config.json
    ]}

    {2 Analyzing Memtrace Output}

    The module generates CTF files that can be analyzed with:

    {[
      # Using memtrace viewer (interactive web-based viewer)
      memtrace_viewer rpc_trace.ctf
    ]}
*)

(** Start memtrace profiling.

    This function starts memtrace memory profiling. The tracer will write
    allocation events to a CTF file.
*)
val start : unit -> unit Lwt.t
