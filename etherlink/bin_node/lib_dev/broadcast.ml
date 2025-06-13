(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(** Stream on which only blueprints are broadcasted. *)
let blueprint_watcher : Blueprint_types.with_events Lwt_watcher.input =
  Lwt_watcher.create_input ()

let notify_blueprint = Lwt_watcher.notify blueprint_watcher

let create_blueprint_stream () = Lwt_watcher.create_stream blueprint_watcher

type message =
  | Blueprint of Blueprint_types.with_events
  | Sequencer_upgrade of Evm_events.Sequencer_upgrade.t

let message_encoding =
  let open Data_encoding in
  Data_encoding.union
    [
      case
        ~title:"Blueprint"
        (Tag 0)
        (obj2
           (req "kind" (constant "blueprint"))
           (req "blueprint" Blueprint_types.with_events_encoding))
        (function Blueprint bp -> Some ((), bp) | _ -> None)
        (fun ((), bp) -> Blueprint bp);
      case
        ~title:"Sequencer_upgrade"
        (Tag 1)
        (obj2
           (req "kind" (constant "sequencer_upgrade"))
           (req "sequencer_upgrade" Evm_events.Sequencer_upgrade.encoding))
        (function Sequencer_upgrade upgrade -> Some ((), upgrade) | _ -> None)
        (fun ((), upgrade) -> Sequencer_upgrade upgrade);
    ]

(** Stream on which all messages are broadcasted *)
let message_watcher : message Lwt_watcher.input = Lwt_watcher.create_input ()

let create_broadcast_stream () = Lwt_watcher.create_stream message_watcher

let notify = function
  | Blueprint b ->
      let () = notify_blueprint b in
      Lwt_watcher.notify message_watcher (Blueprint b)
  | Sequencer_upgrade u ->
      Lwt_watcher.notify message_watcher (Sequencer_upgrade u)
