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
      ~msg:"Threshold encryption preblocks monitor has been started."
      ~level:Notice
      ()

  let shutdown =
    declare_0
      ~section
      ~name:"shutting_down_threshold_encryption_preblocks_monitor"
      ~msg:"Stopping the Threshold encryption preblocks monitor."
      ~level:Notice
      ()

  let received_preblock =
    declare_1
      ~section
      ~name:"threshold_encryption_preblocks_monitor_received_preblock"
      ~msg:
        "Received a new preblock for blueprint number {number} from the DSN \
         node."
      ~level:Debug
      ("number", Ethereum_types.quantity_encoding)

  let received_proposal_submission_request =
    declare_0
      ~section
      ~name:
        "threshold_encryption_preblocks_monitor_received_proposal_submittion_request"
      ~msg:"New request to submit a proposal to the DSN node"
      ~level:Debug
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
      ~msg:"Waiting {duration} sec before trying to reconnect to the dsn node"
      ~level:Info
      ("duration", Data_encoding.float)
end

let started = Internal_event.Simple.emit Event.started

let received_preblock level =
  Internal_event.Simple.emit Event.received_preblock level

let shutdown = Internal_event.Simple.emit Event.shutdown

let connection_lost = Internal_event.Simple.emit Event.connection_lost

let trying_reconnection duration =
  Internal_event.Simple.emit Event.trying_reconnection duration

let connection_acquired = Internal_event.Simple.emit Event.connection_acquired

let received_proposal_submission_request =
  Internal_event.Simple.emit Event.received_proposal_submission_request
