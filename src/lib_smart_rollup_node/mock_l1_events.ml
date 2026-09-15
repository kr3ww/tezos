(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

include Internal_event.Simple

let section = ["smart_rollup_node"; "mock_l1"]

let bootstrapped =
  declare_3
    ~section
    ~name:"mock_l1_bootstrapped"
    ~msg:
      "mock Layer 1 chain created: rollup {rollup} of kind {kind} originated \
       at level {level}"
    ~level:Notice
    ("rollup", Octez_smart_rollup.Address.encoding)
    ("kind", Octez_smart_rollup.Kind.encoding)
    ("level", Data_encoding.int32)

let resumed =
  declare_1
    ~section
    ~name:"mock_l1_resumed"
    ~msg:"mock Layer 1 chain resumed at level {level}"
    ~level:Notice
    ("level", Data_encoding.int32)

let ignored_genesis_parameters =
  declare_0
    ~section
    ~name:"mock_l1_ignored_genesis_parameters"
    ~msg:
      "the data directory already holds a mock Layer 1 chain: the boot sector \
       and genesis parameters given on the command line are ignored"
    ~level:Warning
    ()

let baked_block =
  declare_3
    ~section
    ~name:"mock_l1_baked_block"
    ~msg:
      "baked Layer 1 block {level} ({hash}) with {num_messages} inbox messages"
    ~level:Notice
    ("level", Data_encoding.int32)
    ("hash", Block_hash.encoding)
    ("num_messages", Data_encoding.int31)

let injected_messages =
  declare_2
    ~section
    ~name:"mock_l1_injected_messages"
    ~msg:
      "buffered {count} inbox messages for the next block ({pending} pending)"
    ~level:Info
    ("count", Data_encoding.int31)
    ("pending", Data_encoding.int31)

let auto_bake_started =
  declare_1
    ~section
    ~name:"mock_l1_auto_bake_started"
    ~msg:"baking a Layer 1 block every {block_time} seconds"
    ~level:Notice
    ("block_time", Data_encoding.int64)

let auto_bake_error =
  declare_1
    ~section
    ~name:"mock_l1_auto_bake_error"
    ~msg:"automatic block production failed: {error}"
    ~level:Error
    ~pp1:pp_print_trace
    ("error", Error_monad.trace_encoding)

let server_started =
  declare_2
    ~section
    ~name:"mock_l1_server_started"
    ~msg:"mock Layer 1 node listening on {addr}:{port}"
    ~level:Notice
    ("addr", Data_encoding.string)
    ("port", Data_encoding.int31)
