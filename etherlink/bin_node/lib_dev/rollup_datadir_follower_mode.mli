(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [main ?network ?kernel_path ~rollup_node_data_dir ~config
    ~init_from_snapshot ()]
    starts the main event-loop of the Rollup Datadir Follower mode.

    This mode reads the rollup node's irmin context and raw inbox messages
    directly from the filesystem. For each finalized L1 level, it checks
    out the previous PVM state, re-executes the kernel on the inbox
    messages, and extracts block data (receipts, transaction objects) to
    index in its own SQLite store. It still uses the rollup node's
    streaming RPC for discovering finalized L1 levels and EVM events.

    This works uniformly for both Proxy mode (Internal messages, kernel
    builds blueprints) and Sequencer mode (External blueprint chunks,
    multiple blocks per L1 level).

    The mode is read-only (no transaction injection).

    [rollup_node_data_dir] is the path to the rollup node's data directory
    containing the SQLite store and irmin context. *)
val main :
  ?network:Configuration.supported_network ->
  ?kernel_path:Pvm_types.kernel ->
  rollup_node_data_dir:string ->
  config:Configuration.t ->
  init_from_snapshot:string option ->
  unit ->
  unit tzresult Lwt.t
