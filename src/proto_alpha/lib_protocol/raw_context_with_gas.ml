(*

include Raw_context

type gas = Raw_context_intf.gas

include Raw_context_intf.With_gas (Raw_context)

(* Generic context ********************************************************)

type root = t_with_gas

let project x = x

module type T =
  Raw_context_intf.T_with_gas
    with type root := root
     and type key := key
     and type value := value
     and type tree := tree

(* type local_context = {tree : tree; path : key}
 * 
 * let with_local_context ctxt key f =
 *   let open Lwt_result_syntax in
 *   let*! tree_opt = find_tree ctxt key in
 *   let tree =
 *     match tree_opt with None -> Tree.empty ctxt | Some tree -> tree
 *   in
 *   let local_ctxt =
 *     {
 *       tree;
 *       path = key;
 *       remaining_operation_gas = remaining_operation_gas ctxt;
 *       unlimited_operation_gas = unlimited_operation_gas ctxt;
 *     }
 *   in
 *   let* local_ctxt, res = f local_ctxt in
 *   let*! ctxt = add_tree ctxt key local_ctxt.tree in
 *   update_remaining_operation_gas ctxt local_ctxt.remaining_operation_gas
 *   |> fun ctxt ->
 *   update_unlimited_operation_gas ctxt local_ctxt.unlimited_operation_gas
 *   |> fun ctxt -> return (ctxt, res)
 * 
 * module Local_context : sig
 *   include
 *     Raw_context_intf.VIEW
 *       with type t = local_context
 *        and type key := key
 *        and type value := value
 *        and type tree := tree
 * 
 *   val consume_gas :
 *     local_context -> Gas_limit_repr.cost -> local_context tzresult
 * 
 *   val absolute_key : local_context -> key -> key
 * end = struct
 *   type t = local_context
 * 
 *   let consume_gas local cost =
 *     let open Result_syntax in
 *     match Gas_limit_repr.raw_consume local.remaining_operation_gas cost with
 *     | Some gas_counter -> Ok {local with remaining_operation_gas = gas_counter}
 *     | None ->
 *         if local.unlimited_operation_gas then return local
 *         else tzfail Operation_quota_exceeded
 * end *)

 *)
