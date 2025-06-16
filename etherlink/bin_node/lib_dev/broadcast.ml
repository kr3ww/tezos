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
  | Latest_finalized_number of {finalized_number : int32}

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
        ~title:"Latest_finalized_number"
        (Tag 1)
        (obj2
           (req "kind" (constant "latest_finalized_number"))
           (req "latest_finalized_number" int32))
        (function
          | Latest_finalized_number {finalized_number} ->
              Some ((), finalized_number)
          | _ -> None)
        (fun ((), finalized_number) ->
          Latest_finalized_number {finalized_number});
    ]

(** Stream on which all messages are broadcasted *)
let message_watcher : message Lwt_watcher.input = Lwt_watcher.create_input ()

let create_broadcast_stream () = Lwt_watcher.create_stream message_watcher

let notify = function
  | Blueprint b ->
      let () = notify_blueprint b in
      Lwt_watcher.notify message_watcher (Blueprint b)
  | Latest_finalized_number {finalized_number} ->
      Lwt_watcher.notify
        message_watcher
        (Latest_finalized_number {finalized_number})

let notify_blueprint blueprint_with_events =
  notify (Blueprint blueprint_with_events)

let notify_latest_finalized_number ~finalized_number =
  notify (Latest_finalized_number {finalized_number})
