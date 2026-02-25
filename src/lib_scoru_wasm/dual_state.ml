(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Wasm_pvm_state.Internal_state

module Make_two (T : sig
  include Tezos_tree_encoding.TREE

  val new_tree : unit -> tree
end) =
struct
  module Single_tree = Tree_state.Make (T)

  type state = T.tree * T.tree

  module Encoding_runner = struct
    let _new_ds () =
      let tree = T.new_tree () in
      Single_tree.Tree_encoding_runner.decode
        Tree_state.durable_storage_encoding
        tree

    (** Tree encoding that stores Kv_durable state as a serialized blob
        at path ["kv_state"] in the secondary tree. Uses [value_option] so
        that an empty secondary tree decodes as [Kv_durable.empty]. *)
    let kv_durable_tree_encoding =
      Tezos_tree_encoding.value_option ["kv_state"] Kv_durable.data_encoding

    let decode_kv secondary_state =
      let open Lwt.Syntax in
      let+ opt =
        Single_tree.Tree_encoding_runner.decode
          kv_durable_tree_encoding
          secondary_state
      in
      match opt with Some kv -> kv | None -> Kv_durable.empty

    let encode_kv secondary secondary_state =
      Single_tree.Tree_encoding_runner.encode
        kv_durable_tree_encoding
        (Some secondary)
        secondary_state

    let encode pvm_state (primary_state, secondary_state) =
      let open Lwt.Syntax in
      let* primary_state =
        Single_tree.Encoding_runner.encode pvm_state primary_state
      in
      let* secondary_state =
        match pvm_state.durable with
        | Pair {secondary; primary = _} -> encode_kv secondary secondary_state
        | Unique _ -> Lwt.return secondary_state
      in
      Lwt.return (primary_state, secondary_state)

    let decode (primary_state, secondary_state) =
      let open Lwt.Syntax in
      let* pvm_state = Single_tree.Encoding_runner.decode primary_state in
      let primary =
        Wasm_pvm_state.Internal_state.primary_durable pvm_state.durable
      in
      let* secondary = decode_kv secondary_state in
      Lwt.return {pvm_state with durable = Pair {primary; secondary}}

    let encode_durable_storage durable (primary_state, secondary_state) =
      let open Lwt.Syntax in
      match durable with
      | Unique durable ->
          let* primary_state =
            Single_tree.Tree_encoding_runner.encode
              Tree_state.durable_storage_encoding
              durable
              primary_state
          in
          Lwt.return (primary_state, secondary_state)
      | Pair {primary; secondary} ->
          let* primary_state =
            Single_tree.Tree_encoding_runner.encode
              Tree_state.durable_storage_encoding
              primary
              primary_state
          in
          let* secondary_state = encode_kv secondary secondary_state in
          Lwt.return (primary_state, secondary_state)

    let decode_durable_storage (primary_state, secondary_state) =
      let open Lwt.Syntax in
      let* primary =
        Single_tree.Tree_encoding_runner.decode
          Tree_state.durable_storage_encoding
          primary_state
      in
      let* secondary = decode_kv secondary_state in
      Lwt.return (Pair {primary; secondary})

    let decode_buffers (primary_state, _) =
      Single_tree.Encoding_runner.decode_buffers primary_state
  end

  module Internal_for_tests = struct
    let insert_failure (primary_state, secondary_state) =
      let open Lwt_syntax in
      let* primary_state =
        Single_tree.Internal_for_tests.insert_failure primary_state
      in
      let* secondary_state =
        Single_tree.Internal_for_tests.insert_failure secondary_state
      in
      return (primary_state, secondary_state)
  end
end

module Two_state_in_memory = struct
  module Context = Tezos_context_memory.Context_binary

  type context = Context.context * Context.context

  type Tezos_tree_encoding.tree_instance += PVM_tree of Context.tree

  module Wrapped_tree = struct
    include Context.Tree

    type tree = Context.tree

    let select = function
      | PVM_tree t -> t
      | _ -> raise Tezos_tree_encoding.Incorrect_tree_type

    let wrap t = PVM_tree t
  end

  let new_tree () = Context.make_empty_context () |> Wrapped_tree.empty

  include Make_two (struct
    include Wrapped_tree

    let new_tree = new_tree
  end)

  let empty_state () =
    let primary = new_tree () in
    let secondary = new_tree () in
    (primary, secondary)

  let state_hash (primary, secondary) =
    let primary_hash =
      Context.Tree.hash primary
      |> Tezos_crypto.Hashed.Smart_rollup_state_hash.context_hash_to_state_hash
    in
    let secondary_hash =
      Context.Tree.hash secondary
      |> Tezos_crypto.Hashed.Smart_rollup_state_hash.context_hash_to_state_hash
    in
    let open Tezos_crypto.Hashed.Smart_rollup_state_hash in
    Lwt.return
      (unsafe_hash_string [to_string primary_hash; to_string secondary_hash])

  type proof = Context.Proof.(tree t * tree t option)

  let tree_proof_encoding =
    Tezos_context_merkle_proof_encoding.Merkle_proof_encoding.V2.Tree2
    .tree_proof_encoding

  let proof_encoding =
    Data_encoding.tup2
      tree_proof_encoding
      (Data_encoding.option tree_proof_encoding)

  let kinded_hash_to_state_hash = function
    | `Value hash | `Node hash ->
        Tezos_crypto.Hashed.Smart_rollup_state_hash.context_hash_to_state_hash
          hash

  let empty_tree_state_hash =
    Context.Tree.hash (Wrapped_tree.empty (Context.make_empty_context ()))
    |> Tezos_crypto.Hashed.Smart_rollup_state_hash.context_hash_to_state_hash

  let proof_start_state (primary_proof, secondary_proof_opt) =
    let primary_hash =
      kinded_hash_to_state_hash primary_proof.Context.Proof.before
    in
    let secondary_hash =
      match secondary_proof_opt with
      | Some secondary_proof ->
          kinded_hash_to_state_hash secondary_proof.Context.Proof.before
      | None -> empty_tree_state_hash
    in
    let open Tezos_crypto.Hashed.Smart_rollup_state_hash in
    unsafe_hash_string [to_string primary_hash; to_string secondary_hash]

  let proof_stop_state (primary_proof, secondary_proof_opt) =
    let primary_hash =
      kinded_hash_to_state_hash primary_proof.Context.Proof.after
    in
    let secondary_hash =
      match secondary_proof_opt with
      | Some secondary_proof ->
          kinded_hash_to_state_hash secondary_proof.Context.Proof.after
      | None -> empty_tree_state_hash
    in
    let open Tezos_crypto.Hashed.Smart_rollup_state_hash in
    unsafe_hash_string [to_string primary_hash; to_string secondary_hash]

  let cast_read_only (primary_proof, secondary_proof_opt) =
    let primary =
      Context.Proof.{primary_proof with after = primary_proof.before}
    in
    let secondary =
      Option.map
        (fun p -> Context.Proof.{p with after = p.before})
        secondary_proof_opt
    in
    (primary, secondary)

  let produce_proof (context1, context2) (primary_tree, secondary_tree) step =
    let open Lwt_syntax in
    let* context1 = Context.add_tree context1 [] primary_tree in
    let* _hash1 = Context.commit ~time:Time.Protocol.epoch context1 in
    let index1 = Context.index context1 in
    match Context.Tree.kinded_key primary_tree with
    | None -> return_none
    | Some k1 ->
        (* Only commit secondary if it has content, to avoid irmin-pack
           errors on empty nodes *)
        let* secondary_len = Context.Tree.length secondary_tree [] in
        if secondary_len > 0 then
          let* context2 = Context.add_tree context2 [] secondary_tree in
          let* _hash2 = Context.commit ~time:Time.Protocol.epoch context2 in
          let index2 = Context.index context2 in
          match Context.Tree.kinded_key secondary_tree with
          | Some k2 ->
              let primary_step primary_tree =
                let* (primary', _), result =
                  step (primary_tree, secondary_tree)
                in
                return (primary', (primary', result))
              in
              let* p1, (updated_primary, result) =
                Context.produce_tree_proof index1 k1 primary_step
              in
              let secondary_step secondary_tree =
                let* (_, secondary'), _ =
                  step (updated_primary, secondary_tree)
                in
                return (secondary', ())
              in
              let* p2, () =
                Context.produce_tree_proof index2 k2 secondary_step
              in
              return_some ((p1, Some p2), result)
          | None -> return_none
        else
          (* Secondary tree is empty: produce primary-only proof *)
          let primary_step primary_tree =
            let* (primary', _), result = step (primary_tree, secondary_tree) in
            return (primary', (primary', result))
          in
          let* p1, (_, result) =
            Context.produce_tree_proof index1 k1 primary_step
          in
          return_some ((p1, None), result)

  type error += Expected_binary_proof

  let () =
    register_error_kind
      `Permanent
      ~id:"Expected_binary_proof_two_state"
      ~title:"Expected binary proof"
      ~description:"An invalid proof has been submitted"
      Data_encoding.empty
      (function Expected_binary_proof -> Some () | _ -> None)
      (fun () -> Expected_binary_proof)

  (* TODO: https://gitlab.com/tezos/tezos/-/issues/4386 Extracted and
   adapted from {!Tezos_context_memory}. Ideally, this function should
   be exported there.

   In a nutshell, the context library exposed by the environment is
   implemented such that it can verify proofs generated by both
   [Context] and [Context_binary], and the only thing that
   differentiate these proofs from its perspective is the second bit
   of the [version] field of the proof.

   To ensure we only consider proofs computed against a binary tree,
   we check said bit. This prevents a 32-ary proof to be accepted by
   the protocol in the case where a given key-value store has the same
   hash with both [Context] and [Context_binary] (something that
   happens when the tree contains only one entry). *)
  let check_is_binary proof =
    let extract_bit v mask = Compare.Int.(v land mask <> 0) in
    let binary_mask = 0b10 in
    let is_binary = extract_bit proof.Context.Proof.version binary_mask in
    error_unless is_binary Expected_binary_proof

  let verify_proof (primary_proof, secondary_proof_opt) step =
    let open Lwt_option_syntax in
    let*? () = Result.to_option (check_is_binary primary_proof) in
    match secondary_proof_opt with
    | None ->
        (* No secondary proof: verify primary only with empty secondary *)
        let empty_secondary = new_tree () in
        let primary_step primary_tree =
          let open Lwt_syntax in
          let* (primary', _), result = step (primary_tree, empty_secondary) in
          return (primary', (primary', result))
        in
        let* _, (updated_primary, result) =
          Lwt.map
            Result.to_option
            (Context.verify_tree_proof primary_proof primary_step)
        in
        return ((updated_primary, empty_secondary), result)
    | Some secondary_proof ->
        (* Nested verification: verify secondary inside primary step *)
        let*? () = Result.to_option (check_is_binary secondary_proof) in
        let second_step primary_tree secondary_tree =
          let open Lwt_syntax in
          let* (primary_tree, secondary_tree), res =
            step (primary_tree, secondary_tree)
          in
          return (secondary_tree, (primary_tree, res))
        in
        let first_step primary_tree =
          let open Lwt_syntax in
          let* res =
            Context.verify_tree_proof secondary_proof (second_step primary_tree)
          in
          match res with
          | Ok (updated_secondary, (updated_primary, res)) ->
              return (updated_primary, (updated_secondary, res))
          | Error _ -> Stdlib.failwith "inner proof verification failed"
        in
        let* updated_primary, (updated_secondary, result) =
          Lwt.map
            Result.to_option
            (Context.verify_tree_proof primary_proof first_step)
        in
        return ((updated_primary, updated_secondary), result)
end

module Two_state :
  Wasm_pvm_sig.S
    with type context = Two_state_in_memory.context
     and type state = Two_state_in_memory.state
     and type proof = Two_state_in_memory.proof =
  Wasm_pvm.Make_pvm_machine (Two_state_in_memory)
