(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2022 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2022-2023 TriliTech <contact@trili.tech>                    *)
(* Copyright (c) 2023 Functori, <contact@functori.com>                       *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

open Rpc_directory_helpers
module Block = Block_services.Make (Protocol) (Protocol)

let find_index predicate l =
  let rec aux acc = function
    | [] -> None
    | x :: _ when predicate x -> Some acc
    | _ :: xs -> aux (acc + 1) xs
  in
  aux 0 l

let map_index = function 0 -> "left" | 1 -> "right" | _ -> assert false

let read_boot_sector node_ctxt left_or_right =
  let open Lwt_result_syntax in
  let* block =
    Node_context.find_l2_block_by_level node_ctxt node_ctxt.genesis_info.level
  in
  match block with
  | None -> assert false
  | Some Sc_rollup_block.{header; _} -> (
      let* ctxt = Node_context.checkout_context node_ctxt header.block_hash in
      let*! state = Context.PVMState.find ctxt in
      match state with
      | None -> failwith "No state"
      | Some state -> (
          let (module PVM) = Pvm.of_kind node_ctxt.Node_context.kind in
          let*! boot_sector =
            PVM.State.lookup
              (PVM.Ctxt_wrapper.of_node_pvmstate state)
              ["boot_sector_" ^ left_or_right]
          in
          match boot_sector with
          | None -> failwith "No boot sector"
          | Some boot_sector ->
              return
                (Option.value
                   ~default:""
                   (Hex.to_string (Hex.of_bytes boot_sector)))))

let kind_of_index node_ctxt _i =
  let open Node_context in
  match node_ctxt.kind with
  | Octez_smart_rollup.Kind.Product_wasm ->
      Protocol.Alpha_context.Sc_rollup.Kind.Wasm_2_0_0
  | kind -> Sc_rollup_proto_types.Kind.of_octez kind

let convert_kind kind =
  match kind with
  | Octez_smart_rollup.Kind.Example_arith ->
      Protocol.Sc_rollups.Kind.Example_arith
  | Octez_smart_rollup.Kind.Wasm_2_0_0 -> Protocol.Sc_rollups.Kind.Wasm_2_0_0
  | Octez_smart_rollup.Kind.Riscv -> Protocol.Sc_rollups.Kind.Riscv
  | Octez_smart_rollup.Kind.Product_wasm ->
      Protocol.Sc_rollups.Kind.Product_wasm

let simulate_operation = RPC.Scripts.S.simulate_operation

let constants = Protocol.Constants_services.S.all

let genesis_info = RPC.Sc_rollup.S.genesis_info

let sc_rollups_inbox = RPC.Sc_rollup.S.inbox

let counter = Contract_services.External_S.counter

let manager_key = Contract_services.External_S.manager_key

let balance = Contract_services.External_S.balance

let last_cemented_commitment_hash_with_level =
  RPC.Sc_rollup.S.last_cemented_commitment_hash_with_level

let kind = RPC.Sc_rollup.S.kind

let last_whitelist_update = RPC.Sc_rollup.S.last_whitelist_update

let whitelist = RPC.Sc_rollup.S.whitelist

let block_prefix = Block.path

module Help_services = struct
  open Environment

  type prefix = unit

  let prefix : (unit, prefix) RPC_path.t = RPC_path.open_root

  let get_boot_sector =
    Tezos_rpc.Service.get_service
      ~query:Tezos_rpc.Query.empty
      ~output:Data_encoding.(string Plain)
      RPC_path.(
        prefix / "boot_sector"
        /: Protocol.Alpha_context.Sc_rollup.Address.rpc_arg)
end

module Help_directory = Make_directory (struct
  include Help_services

  type context = Node_context.rw

  type subcontext = context

  let context_of_prefix node_context () = Lwt_result.return node_context
end)

let () =
  Help_directory.register1 Help_services.get_boot_sector
  @@ fun node_context rollup () () ->
  match
    find_index
      (Protocol.Alpha_context.Sc_rollup.Address.equal rollup)
      node_context.config.sub_rollups
  with
  | None -> failwith "Not a sub rollup"
  | Some index -> read_boot_sector node_context (map_index index)

module Fake_block_directory = Make_directory (struct
  type prefix = Block_services.prefix

  let prefix = block_prefix

  type context = Node_context.rw

  type subcontext =
    Node_context.rw * Block_services.chain * Block_services.block

  let context_of_prefix node_context (((), chain), block) =
    Lwt_result.return (node_context, chain, block)
end)

let proxy_service0 service (node_ctxt, chain, block) query input =
  let open Lwt_result_syntax in
  let service =
    Tezos_rpc.Service.prefix block_prefix (Tezos_rpc.Service.subst0 service)
  in
  let*! result =
    Tezos_rpc.Context.make_call2
      service
      node_ctxt.Node_context.cctxt
      chain
      block
      query
      input
  in
  match result with
  | Error err -> Tezos_rpc.Answer.fail err
  | Ok result -> Tezos_rpc.Answer.return result

let proxy_service1 service (node_ctxt, chain, block) arg query input =
  let open Lwt_result_syntax in
  let service =
    Tezos_rpc.Service.prefix block_prefix (Tezos_rpc.Service.subst1 service)
  in
  let*! result =
    Tezos_rpc.Context.make_call3
      service
      node_ctxt.Node_context.cctxt
      chain
      block
      arg
      query
      input
  in
  match result with
  | Error err -> Tezos_rpc.Answer.fail err
  | Ok result -> Tezos_rpc.Answer.return result

let apply_f_for_sub_rollup service f (node_ctxt, chain, block) rollup () () =
  let open Lwt_syntax in
  match
    find_index
      (Protocol.Alpha_context.Sc_rollup.Address.equal rollup)
      node_ctxt.Node_context.config.sub_rollups
  with
  | None -> proxy_service1 service (node_ctxt, chain, block) rollup () ()
  | Some index -> (
      let* result = f (node_ctxt, chain, block, rollup) index in
      match result with
      | Error err -> Tezos_rpc.Answer.fail err
      | Ok result -> Tezos_rpc.Answer.return result)

let generate_genesis_info (node_ctxt, _, _, _) index =
  let open Lwt_result_syntax in
  let open Protocol.Alpha_context in
  let open Node_context in
  let* boot_sector = read_boot_sector node_ctxt (map_index index) in
  let kind = kind_of_index node_ctxt index in
  let*! genesis_hash = Sc_rollup.genesis_state_hash_of kind ~boot_sector in
  let genesis_level = Raw_level.of_int32_exn node_ctxt.genesis_info.level in
  let genesis_commitment =
    Sc_rollup.Commitment.genesis_commitment
      ~genesis_state_hash:genesis_hash
      ~origination_level:genesis_level
  in
  let genesis_commitment_hash =
    Sc_rollup.Commitment.hash_uncarbonated genesis_commitment
  in
  return
    Sc_rollup.Commitment.
      {level = genesis_level; commitment_hash = genesis_commitment_hash}

let fake_last_cemented prefix index =
  let open Lwt_result_syntax in
  let open Protocol.Alpha_context.Sc_rollup.Commitment in
  let* genesis_info = generate_genesis_info prefix index in
  return (genesis_info.commitment_hash, genesis_info.level)

let () =
  Fake_block_directory.gen_register0 constants (proxy_service0 constants) ;
  Fake_block_directory.gen_register1
    genesis_info
    (apply_f_for_sub_rollup genesis_info generate_genesis_info) ;
  Fake_block_directory.gen_register0
    sc_rollups_inbox
    (proxy_service0 sc_rollups_inbox) ;
  Fake_block_directory.gen_register1 counter (proxy_service1 counter) ;
  Fake_block_directory.gen_register1 manager_key (proxy_service1 manager_key) ;
  Fake_block_directory.gen_register1 balance (proxy_service1 balance) ;
  Fake_block_directory.gen_register1
    last_cemented_commitment_hash_with_level
    (apply_f_for_sub_rollup
       last_cemented_commitment_hash_with_level
       fake_last_cemented) ;
  Fake_block_directory.gen_register1
    kind
    (apply_f_for_sub_rollup kind (fun (node_ctxt, _, _, _) index ->
         Lwt_result.return (kind_of_index node_ctxt index))) ;
  Fake_block_directory.gen_register1
    last_whitelist_update
    (proxy_service1 last_whitelist_update) ;
  Fake_block_directory.gen_register1 whitelist (proxy_service1 whitelist) ;
  Fake_block_directory.gen_register0
    simulate_operation
    (proxy_service0 simulate_operation)

module Monitor_directory = Make_directory (struct
  type prefix = unit

  let prefix = Tezos_rpc.Path.open_root

  type context = Node_context.rw

  type subcontext = Node_context.rw

  let context_of_prefix ctxt () = Lwt_result.return ctxt
end)

(* This help function takes a stream in parameter and forwards it *)
let stream_call_helper stream =
  match stream with
  | Error err -> Tezos_rpc.Answer.fail err
  | Ok (stream, stopper) ->
      let next () = Lwt_stream.get stream in
      Tezos_rpc.Answer.return_stream {next; shutdown = stopper}

let () =
  Monitor_directory.gen_register1
    Monitor_services.S.heads
    (fun node_ctxt chain query () ->
      let open Lwt_syntax in
      let* stream =
        Monitor_services.heads
          node_ctxt.cctxt
          ~protocols:query#protocols
          ~next_protocols:query#next_protocols
          chain
      in
      stream_call_helper stream)

let () =
  Monitor_directory.gen_register0
    Monitor_services.S.bootstrapped
    (fun node_ctxt () () ->
      let open Lwt_syntax in
      let* stream = Monitor_services.bootstrapped node_ctxt.cctxt in
      stream_call_helper stream)

let () =
  Fake_block_directory.gen_register0
    Block.S.Header.shell_header
    (proxy_service0 Block.S.Header.shell_header)

let () =
  Fake_block_directory.gen_register0
    Block.S.protocols
    (proxy_service0 Block.S.protocols)

let () =
  Fake_block_directory.gen_register0 Block.S.info (proxy_service0 Block.S.info)

let () =
  Fake_block_directory.gen_register0 Block.S.hash (proxy_service0 Block.S.hash)

let () =
  Fake_block_directory.gen_register0
    Block.S.Operation_hashes.operation_hashes
    (proxy_service0 Block.S.Operation_hashes.operation_hashes)

let () =
  Fake_block_directory.gen_register1
    Block.S.Operations.operations_in_pass
    (proxy_service1 Block.S.Operations.operations_in_pass)

let () =
  Fake_block_directory.gen_register1
    Block.S.Operation_hashes.operation_hashes_in_pass
    (proxy_service1 Block.S.Operation_hashes.operation_hashes_in_pass)

module Chain_directory = Make_directory (struct
  type prefix = Chain_services.prefix

  let prefix = Chain_services.path

  type context = Node_context.rw

  type subcontext = Node_context.rw * Chain_services.chain

  let context_of_prefix node_ctxt ((), chain) =
    Lwt_result.return (node_ctxt, chain)
end)

let () =
  Chain_directory.register0
    Chain_services.S.chain_id
    (fun (node_ctxt, chain) () () ->
      Chain_services.chain_id node_ctxt.cctxt ~chain ())

module Injection_directory = Make_directory (struct
  type prefix = unit

  let prefix = Tezos_rpc.Path.open_root

  type context = Node_context.rw

  type subcontext = Node_context.rw

  let context_of_prefix node_context () = Lwt_result.return node_context
end)

let () =
  Injection_directory.register0
    Shell_services.Injection.S.operation
    (fun node_ctxt query input ->
      Shell_services.Injection.operation
        node_ctxt.Node_context.cctxt
        ~async:query#async
        ?chain:query#chain
        input)

let build_directory node_context =
  let open Tezos_rpc in
  List.fold_left
    (fun dir f -> Directory.merge dir (f node_context))
    Directory.empty

let directory node_context =
  let open Tezos_rpc in
  List.fold_left
    (fun dir f -> Directory.merge dir (f node_context))
    Directory.empty
    [
      Fake_block_directory.build_directory;
      Help_directory.build_directory;
      Monitor_directory.build_directory;
      Chain_directory.build_directory;
      Injection_directory.build_directory;
    ]
