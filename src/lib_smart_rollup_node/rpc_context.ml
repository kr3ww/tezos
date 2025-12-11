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
    }
      -> 'a t_

type 'a t = 'a t_
  constraint 'a = < store : 'store ; context : 'context >
  constraint 'store = [< `Read | `Write > `Read]
  constraint 'context = [< `Read | `Write > `Read]

type rw = < store : [`Read | `Write] ; context : [`Read | `Write] > t

type ro = < store : [`Read] ; context : [`Read] > t

let make node_ctxt current_ctxt =
  Rpc_ctxt {node_ctxt; current_ctxt = Reference.readonly current_ctxt}

let node_ctxt (Rpc_ctxt {node_ctxt; _}) = node_ctxt

let readonly (Rpc_ctxt {node_ctxt; current_ctxt}) =
  Rpc_ctxt {node_ctxt = Node_context.readonly node_ctxt; current_ctxt}

(* TODO: TZX-64
   Use PVM state of current context when RPC is on head but block with a lock
   when reading from the state. *)
let get_pvm_state (Rpc_ctxt {node_ctxt; _}) block_hash =
  let open Lwt_result_syntax in
  let* ctxt = Node_context.checkout_context node_ctxt block_hash in
  let*! state = Context.PVMState.find ctxt in
  match state with
  | None -> failwith "No state"
  | Some state -> return (Context.PVMState.readonly state)
