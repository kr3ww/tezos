(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Event = struct
  open Internal_event.Simple

  let section = Events.section

  let started =
    declare_0
      ~section
      ~name:"threshold_encryption_preblocks_monitor_started"
      ~msg:"Threshold encryption preblocks monitor has been started"
      ~level:Notice
      ()

  let new_preblock =
    declare_1
      ~section
      ~name:"threshold_encryption_preblocks_monitor_new_preblock"
      ~msg:
        "Threshold encryption preblocks monitor detected a new preblock \
         (level: {block})"
      ~level:Info
      ("block", Ethereum_types.quantity_encoding)

  let received_preblock_at_old_level =
    declare_2
      ~section
      ~name:"threshold_encryption_preblocks_monitor_preblock_at_old_level"
      ~msg:
        "A preblock for level {preblock_level} has been received, but the EVM \
         state is already at level {evm_level}"
      ~level:Warning
      ("preblock_level", Ethereum_types.quantity_encoding)
      ("evm_level", Ethereum_types.quantity_encoding)

  let timeout_while_waiting_for_preblock =
    declare_1
      ~section
      ~name:
        "threshold_encryption_preblocks_monitor_timeout_while_waiting_for_preblock"
      ~msg:
        "No preblock was received for {timeout} seconds, delivering a 'no \
         preblock' notification instead"
      ~level:Warning
      ("timeout", Data_encoding.float)

  let shutdown =
    declare_0
      ~section
      ~name:"shutting_down_threshold_encryption_preblocks_monitor"
      ~msg:"Stopping the threshold encryption preblocks monitor"
      ~level:Notice
      ()

  let connection_acquired =
    declare_0
      ~section
      ~name:"threshold_encryption_preblocks_monitor_connection_acquired"
      ~msg:"Threshold_encryption blocks monitor connected to the dsn node"
      ~level:Info
      ()

  let connection_lost =
    declare_0
      ~section
      ~name:"threshold_encryption_preblocks_monitor_connection_lost"
      ~msg:"Connection with the dsn node has been lost"
      ~level:Error
      ()

  let trying_reconnection =
    declare_1
      ~section
      ~name:"threshold_encryption_preblocks_monitor_trying_reconnection"
      ~msg:
        "Waiting {duration} seconds before trying to reconnect to the dsn node"
      ~level:Info
      ("duration", Data_encoding.float)

  let no_preblock_notification =
    declare_0
      ~section
      ~name:"threshold_encryption_preblocks_monitor_no_preblock_notification"
      ~msg:"The sequencer received a No Preblock notification"
      ~level:Debug
      ()
end

let started = Internal_event.Simple.emit Event.started

let new_preblock = Internal_event.Simple.emit Event.new_preblock

let received_preblock_at_old_level preblock_level evm_level =
  Internal_event.Simple.emit
    Event.received_preblock_at_old_level
    (preblock_level, evm_level)

let timeout_while_waiting_for_preblock =
  Internal_event.Simple.emit Event.timeout_while_waiting_for_preblock

let shutdown = Internal_event.Simple.emit Event.shutdown

let connection_lost = Internal_event.Simple.emit Event.connection_lost

let trying_reconnection duration =
  Internal_event.Simple.emit Event.trying_reconnection duration

let connection_acquired = Internal_event.Simple.emit Event.connection_acquired

let no_preblock_notification =
  Internal_event.Simple.emit Event.no_preblock_notification
