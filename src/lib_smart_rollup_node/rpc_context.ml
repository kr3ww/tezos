(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

type 'a t_ =
  | Rpc_ctxt : {
      node_ctxt : 'a Node_context.t;
      current_ctxt :
        (* Effectively, this forces a read-only access to the index through the
           current context for RPCs. *)
        _ Node_context.context_state option Reference.ro;
      rwlock : Lwt_rwlock.t;
    }
      -> 'a t_

type 'a t = 'a t_
  constraint 'a = < store : 'store ; context : 'context >
  constraint 'store = [< `Read | `Write > `Read]
  constraint 'context = [< `Read | `Write > `Read]

type rw = < store : [`Read | `Write] ; context : [`Read | `Write] > t

type ro = < store : [`Read] ; context : [`Read] > t

let make node_ctxt current_ctxt rwlock =
  Rpc_ctxt {node_ctxt; current_ctxt = Reference.readonly current_ctxt; rwlock}

let node_ctxt (Rpc_ctxt {node_ctxt; _}) = node_ctxt

let get_current_ctxt (Rpc_ctxt {current_ctxt; _}) :
    Access_mode.ro Node_context.context_state option =
  match Reference.get current_ctxt with
  | None -> None
  | Some {ctxt; status; block} ->
      Some {ctxt = Context.readonly_index ctxt; status; block}

let readonly (Rpc_ctxt {node_ctxt; current_ctxt; rwlock}) =
  Rpc_ctxt {node_ctxt = Node_context.readonly node_ctxt; current_ctxt; rwlock}

(* Helper to get PVM state from a context *)
let pvm_state_of_ctxt ctxt =
  let open Lwt_result_syntax in
  let*! state = Context.PVMState.find ctxt in
  match state with
  | None -> failwith "No state"
  | Some state -> return (Context.PVMState.readonly state)

let with_lock_on_head (Rpc_ctxt {node_ctxt; rwlock; _} as rpc_ctxt) block_id
    block_hash ~on_valid_head_with_lock ~on_invalid_head_with_checkout =
  let open Lwt_result_syntax in
  let on_read_dirty = Context.on_read_dirty node_ctxt.context in
  (* Only wait if user explicitly requested `Head and backend wants to wait *)
  match (on_read_dirty, block_id) with
  | `Wait, `Head -> (
      (* Use read lock to wait for context to become valid *)
      let* on_valid_result =
        Lwt_rwlock.with_read_lock rwlock @@ fun () ->
        (* Read current context inside the lock *)
        match get_current_ctxt rpc_ctxt with
        | Some {ctxt; status = Valid; _} ->
            (* Execute callback with read lock *)
            let* res = on_valid_head_with_lock ctxt in
            return_some res
        | _ -> return_none
      in
      match on_valid_result with
      | Some res -> return res
      | None ->
          (* Was still dirty inside the lock: Shouldn't happen, but checkout
             outside the lock to be safe *)
          let* ctxt = Node_context.checkout_context node_ctxt block_hash in
          on_invalid_head_with_checkout ctxt)
  | _ ->
      (* In this case, either:
         - backend prefers checkout (e.g. Irmin), or
         - backend need to wait for a lock to retrieve current context but
           we're not requesting the `Head block state.
           In both cases we need to checkout.
           NOTE: we don't reuse the current context with Irmin when requesting
           `Head because a checkout is cheap. *)
      let* ctxt = Node_context.checkout_context node_ctxt block_hash in
      on_invalid_head_with_checkout ctxt

let with_pvm_state rpc_ctxt block_id block_hash f =
  let open Lwt_result_syntax in
  let f ctxt =
    let* state = pvm_state_of_ctxt ctxt in
    f state
  in
  with_lock_on_head
    rpc_ctxt
    block_id
    block_hash
    ~on_valid_head_with_lock:f
    ~on_invalid_head_with_checkout:f

let checkout_context_rw rpc_ctxt block_id block_hash =
  let open Lwt_result_syntax in
  with_lock_on_head
    rpc_ctxt
    block_id
    block_hash
    ~on_valid_head_with_lock:(fun ctxt ->
      (* Make a copy of current_ctxt inside the lock *)
      return (Context.copy Read_write ctxt))
    ~on_invalid_head_with_checkout:(fun ctxt ->
      return (Context.readonly_index ctxt))
