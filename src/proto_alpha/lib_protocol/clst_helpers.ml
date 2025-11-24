(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Alpha_context
open Script_native_types
open Script_typed_ir

(* `get_storage` cannot be retrieved as is, as returning it directly from
   `with_storage` will return a GADT error (basically the storage escaping its
   scope, due to `Ex_kind_and_types`). As such we first go through a function
   that takes a callback, and use this function to retrieve the storage using
   the identity function.

   It might be possible to avoid this issue, though as the time of writing this
   comment I don't have a clear idea how (@picdc).
*)
let with_storage_opt ctxt
    ~(callback : Alpha_context.t -> CLST_types.storage -> 'a) =
  let open Lwt_result_syntax in
  let* clst_contract_hash = Contract.get_clst_contract_hash ctxt in
  let* ctxt, clst_storage = Contract.get_storage ctxt clst_contract_hash in
  match clst_storage with
  | Some clst_storage ->
      let*? (Ex_kind_and_types (CLST_kind, {storage_type; _})) =
        Script_native_types.get_typed_kind_and_types Script_native_repr.CLST
      in
      let elab_conf = Script_ir_translator_config.make ~legacy:true () in
      let* storage, ctxt =
        Script_ir_translator.parse_storage
          ~elab_conf
          ctxt
          ~allow_forged_tickets:true
          ~allow_forged_lazy_storage_id:true
          storage_type
          ~storage:(Script.lazy_expr clst_storage)
      in
      callback ctxt storage
  | None -> return (None, ctxt)

let get_storage ctxt =
  with_storage_opt ctxt ~callback:(fun ctxt storage ->
      return (Some storage, ctxt))

let get_balance_from_storage ctxt storage contract =
  let open Lwt_result_syntax in
  let* balance, ctxt = Script_big_map.get ctxt contract storage in
  return (Option.value balance ~default:Script_int.zero_n, ctxt)

let get_balance ctxt contract =
  let open Lwt_result_syntax in
  let contract =
    Script_typed_ir.
      {
        destination = Destination.Contract contract;
        entrypoint = Entrypoint.default;
      }
  in
  let* storage_opt, ctxt = get_storage ctxt in
  match storage_opt with
  | Some storage -> get_balance_from_storage ctxt storage contract
  | None -> return (Script_int.zero_n, ctxt)
