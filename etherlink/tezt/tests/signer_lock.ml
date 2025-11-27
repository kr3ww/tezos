(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

open Test_helpers

(** Manual event listeners.

    These functions provide a lightweight alternative to [wait_for_event] for
    scenarios where the standard event waiting mechanism cannot be used:

    - Listening for events on nodes that are intentionally prevented from
      starting successfully (e.g., when testing startup failures due to lock
      contention)
    - Listening for events emitted during node shutdown sequences

    Using [wait_for_event] in these cases would raise exceptions because it
    expects the node process to be running and responsive. These listeners
    instead capture events as they occur without making assumptions about
    process state, allowing tests to verify the complete event sequence even
    when nodes fail to start or are being terminated.
*)

type listener = {
  event_name : string;
  evm_node_name : string;
  mutable value : JSON.t option;
}

let listen_event evm_node event_name =
  let evm_node_name = Evm_node.name evm_node in
  let listener = {event_name; evm_node_name; value = None} in
  Evm_node.on_event evm_node (fun {name; value; _} ->
      if name = event_name then listener.value <- Some value) ;
  listener

let check_listener ?sleep listener =
  let* () =
    match sleep with None -> Lwt.return_unit | Some v -> Lwt_unix.sleep v
  in
  match listener.value with
  | Some v -> Lwt.return v
  | None ->
      Test.fail
        "Could not find event %s in node %s."
        listener.event_name
        listener.evm_node_name

(* This test verifies the signer lock mechanism prevents multiple EVM
   sequencers from running simultaneously with the same signer
   configuration. It ensures that:
   1. A primary sequencer can successfully acquire a signer lock
   2. A secondary sequencer fails to start when the lock is already
   held
   3. After the primary sequencer terminates and releases the lock,
   the secondary sequencer can then acquire it and start successfully.

   This prevents multiple sequencers from signing transactions with
   the same key. *)
let test_sequencer_signer_lock () =
  register_sandbox
    ~__FILE__
    ~tags:["evm"; "signer"; "lock"]
    ~title:
      "Starting a secondary EVM sequencer should fail at start up if the \
       provided lock is already owned by another sequencer."
  @@ fun primary_sequencer ->
  let* () = Evm_node.terminate primary_sequencer in
  let path = Temp.dir "sequencer-lock" // "lock.json" in
  let patch_config host_id json =
    json
    |> Evm_node.patch_config_with_experimental_feature
         ~signer_lock:(Evm_node.Internal_for_test {path; host_id})
         ()
  in
  let secondary_sequencer =
    Evm_node.create
      ~mode:(Evm_node.mode primary_sequencer)
      Uri.(to_string empty)
  in
  let primary_sequencer_host_id = Evm_node.name primary_sequencer in
  let secondary_sequencer_host_id = Evm_node.name secondary_sequencer in
  let* () =
    Evm_node.Config_file.update
      primary_sequencer
      (patch_config primary_sequencer_host_id)
  in
  let listen_for_signer_lock_acquiring =
    listen_event primary_sequencer "signer_lock_acquiring.v0"
  in
  let listen_for_signer_lock_created =
    listen_event primary_sequencer "signer_lock_created.v0"
  in
  let listen_for_signer_lock_acquired =
    listen_event primary_sequencer "signer_lock_acquired.v0"
  in
  let* () = Evm_node.run primary_sequencer in
  let* _ = check_listener listen_for_signer_lock_acquiring in
  let* _ = check_listener listen_for_signer_lock_created in
  let* _ = check_listener listen_for_signer_lock_acquired in
  let* () = Process.check (Evm_node.spawn_init_config secondary_sequencer) in
  let* () =
    Evm_node.Config_file.update
      secondary_sequencer
      (patch_config secondary_sequencer_host_id)
  in
  let listen_for_signer_lock_owned_by_other =
    listen_event secondary_sequencer "signer_lock_owned_by_other.v0"
  in
  let* () = Evm_node.run ~wait:false secondary_sequencer in
  (* Here we need to wait 1 second because the signer lock mechanism
     prevents secondary_sequencer from starting successfully. *)
  let* v = check_listener ~sleep:1. listen_for_signer_lock_owned_by_other in
  Check.((JSON.as_string v = primary_sequencer_host_id) string)
    ~error_msg:"Unexpected signer lock owner, got %L instead of %R" ;
  let listen_for_signer_lock_releasing =
    listen_event primary_sequencer "signer_lock_releasing.v0"
  in
  let listen_for_signer_lock_released =
    listen_event primary_sequencer "signer_lock_released.v0"
  in
  let* () = Evm_node.terminate primary_sequencer in
  let* _ = check_listener listen_for_signer_lock_releasing in
  let* _ = check_listener listen_for_signer_lock_released in
  let listen_for_signer_lock_acquiring =
    listen_event secondary_sequencer "signer_lock_acquiring.v0"
  in
  let listen_for_signer_lock_created =
    listen_event secondary_sequencer "signer_lock_created.v0"
  in
  let listen_for_signer_lock_acquired =
    listen_event secondary_sequencer "signer_lock_acquired.v0"
  in
  let* () = Evm_node.run secondary_sequencer in
  let* _ = check_listener listen_for_signer_lock_acquiring in
  let* _ = check_listener listen_for_signer_lock_created in
  let* _ = check_listener listen_for_signer_lock_acquired in
  unit

let () = test_sequencer_signer_lock ()
