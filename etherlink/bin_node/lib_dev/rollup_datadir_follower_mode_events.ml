(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Event = struct
  open Internal_event.Simple

  let section = Events.section

  let started =
    declare_0
      ~section
      ~name:"rollup_datadir_follower_mode_started"
      ~msg:"rollup datadir follower mode has been started"
      ~level:Notice
      ()

  let blueprint_applied =
    declare_1
      ~section
      ~name:"rollup_datadir_follower_mode_blueprint_applied"
      ~msg:"rollup datadir follower mode applied blueprint {number}"
      ~level:Info
      ("number", Data_encoding.z)

  let no_blueprints_at_level =
    declare_1
      ~section
      ~name:"rollup_datadir_follower_mode_no_blueprints_at_level"
      ~msg:
        "rollup datadir follower mode found no blueprints at L1 level \
         {l1_level}"
      ~level:Debug
      ("l1_level", Data_encoding.int32)

  let store_read_error =
    declare_2
      ~section
      ~name:"rollup_datadir_follower_mode_store_read_error"
      ~msg:
        "rollup datadir follower mode encountered an error reading store at L1 \
         level {l1_level}: {error}"
      ~level:Warning
      ("l1_level", Data_encoding.int32)
      ("error", Data_encoding.string)

  let shutdown =
    declare_0
      ~section
      ~name:"rollup_datadir_follower_mode_shutdown"
      ~msg:"stopping the rollup datadir follower mode"
      ~level:Notice
      ()

  let kernel_execution_started =
    declare_1
      ~section
      ~name:"rollup_datadir_follower_mode_kernel_execution_started"
      ~msg:
        "rollup datadir follower mode starting kernel execution for L1 level \
         {l1_level}"
      ~level:Debug
      ("l1_level", Data_encoding.int32)

  let kernel_execution_completed =
    declare_1
      ~section
      ~name:"rollup_datadir_follower_mode_kernel_execution_completed"
      ~msg:
        "rollup datadir follower mode completed kernel execution for L1 level \
         {l1_level}"
      ~level:Debug
      ("l1_level", Data_encoding.int32)

  let block_indexed =
    declare_2
      ~section
      ~name:"rollup_datadir_follower_mode_block_indexed"
      ~msg:
        "rollup datadir follower mode indexed EVM block {block_number} from L1 \
         level {l1_level}"
      ~level:Info
      ("block_number", Data_encoding.z)
      ("l1_level", Data_encoding.int32)

  let no_block_produced =
    declare_1
      ~section
      ~name:"rollup_datadir_follower_mode_no_block_produced"
      ~msg:
        "rollup datadir follower mode: no EVM block produced at L1 level \
         {l1_level}"
      ~level:Debug
      ("l1_level", Data_encoding.int32)

  let bootstrap_block =
    declare_1
      ~section
      ~name:"rollup_datadir_follower_mode_bootstrap_block"
      ~msg:
        "rollup datadir follower mode: bootstrapping from EVM block \
         {block_number}"
      ~level:Notice
      ("block_number", Data_encoding.z)

  let multiple_blocks_produced =
    declare_3
      ~section
      ~name:"rollup_datadir_follower_mode_multiple_blocks_produced"
      ~msg:
        "rollup datadir follower mode: {blocks_produced} EVM blocks produced \
         at L1 level {l1_level} (from {start_block} onwards)"
      ~level:Info
      ("blocks_produced", Data_encoding.z)
      ("l1_level", Data_encoding.int32)
      ("start_block", Data_encoding.z)

  let iterative_application_error =
    declare_2
      ~section
      ~name:"rollup_datadir_follower_mode_iterative_application_error"
      ~msg:
        "rollup datadir follower mode: iterative blueprint application failed \
         at L1 level {l1_level}: {error}"
      ~level:Warning
      ("l1_level", Data_encoding.int32)
      ("error", Data_encoding.string)
end

let started = Internal_event.Simple.emit Event.started

let blueprint_applied number =
  Internal_event.Simple.emit Event.blueprint_applied number

let no_blueprints_at_level l1_level =
  Internal_event.Simple.emit Event.no_blueprints_at_level l1_level

let store_read_error ~l1_level ~error =
  Internal_event.Simple.emit Event.store_read_error (l1_level, error)

let shutdown = Internal_event.Simple.emit Event.shutdown

let kernel_execution_started l1_level =
  Internal_event.Simple.emit Event.kernel_execution_started l1_level

let kernel_execution_completed l1_level =
  Internal_event.Simple.emit Event.kernel_execution_completed l1_level

let block_indexed ~block_number ~l1_level =
  Internal_event.Simple.emit Event.block_indexed (block_number, l1_level)

let no_block_produced l1_level =
  Internal_event.Simple.emit Event.no_block_produced l1_level

let bootstrap_block block_number =
  Internal_event.Simple.emit Event.bootstrap_block block_number

let multiple_blocks_produced ~blocks_produced ~l1_level ~start_block =
  Internal_event.Simple.emit
    Event.multiple_blocks_produced
    (blocks_produced, l1_level, start_block)

let iterative_application_error ~l1_level ~error =
  Internal_event.Simple.emit Event.iterative_application_error (l1_level, error)
