(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Micheline = Tezos_micheline.Micheline

type error += Entrypoints_decode_error of string

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node.dev.tezosx.entrypoints_decode_error"
    ~title:"Entrypoints result decode error"
    ~description:
      "Failed to decode the entrypoints result returned by the kernel."
    ~pp:(fun ppf msg -> Format.fprintf ppf "Entrypoints decode error: %s" msg)
    Data_encoding.(obj1 (req "msg" string))
    (function Entrypoints_decode_error msg -> Some msg | _ -> None)
    (fun msg -> Entrypoints_decode_error msg)

type error +=
  | Run_script_view_decode_error of string
  | Run_script_view_failed of string
  | Run_script_view_host_error of string

let () =
  register_error_kind
    `Permanent
    ~id:"evm_node.dev.tezosx.run_script_view_decode_error"
    ~title:"run_script_view result decode error"
    ~description:
      "Failed to decode the run_script_view result returned by the kernel."
    ~pp:(fun ppf msg ->
      Format.fprintf ppf "run_script_view decode error: %s" msg)
    Data_encoding.(obj1 (req "msg" string))
    (function Run_script_view_decode_error msg -> Some msg | _ -> None)
    (fun msg -> Run_script_view_decode_error msg) ;
  register_error_kind
    `Permanent
    ~id:"evm_node.dev.tezosx.run_script_view_failed"
    ~title:"Michelson view simulation failed"
    ~description:"The simulation of a Michelson view failed."
    ~pp:(fun ppf msg ->
      Format.fprintf ppf "Michelson view simulation failed: %s" msg)
    Data_encoding.(obj1 (req "msg" string))
    (function Run_script_view_failed msg -> Some msg | _ -> None)
    (fun msg -> Run_script_view_failed msg) ;
  register_error_kind
    (* [`Temporary]: a storage/host failure is infrastructure, not a
       deterministic script rejection, so a client retrying on transient
       errors must be able to tell the two apart. *)
    `Temporary
    ~id:"evm_node.dev.tezosx.run_script_view_host_error"
    ~title:"Michelson view simulation could not read the state"
    ~description:
      "A durable-storage failure prevented the simulation of a Michelson view."
    ~pp:(fun ppf msg ->
      Format.fprintf
        ppf
        "Michelson view simulation could not read the state: %s"
        msg)
    Data_encoding.(obj1 (req "msg" string))
    (function Run_script_view_host_error msg -> Some msg | _ -> None)
    (fun msg -> Run_script_view_host_error msg)

(* Decode the entrypoints + synthetic-views result written by the
   kernel's tezosx_michelson_entrypoints entrypoint.

   Two RLP shapes are accepted, both wrapped by the canonical-option
   [Some] wrapper from [append_option_canonical] on the kernel side
   (empty list is the canonical [None]):

   - Current shape (kernels from !21936 onward):
       List []                  → None (contract not found)
       List [[entries, views]]  → Some ([], entries, views)
     where
     * [entries] is an RLP list of [name_bytes, micheline_type_bytes]
       pairs;
     * [views] is an RLP list of [name_bytes, parameter_type_bytes,
       return_type_bytes] triples (empty when the contract has no
       synthetic views).

   - Legacy shape (kernels predating !21936):
       List [entries]  → Some ([], entries, [])
     i.e. only the entries list, no views element. Required so the
     EVM node can be upgraded ahead of the rollup kernel upgrade
     that introduces the new shape — without this branch, every
     [/script] call against an enshrined contract on an old kernel
     would surface as a 500.

   The two shapes are distinguished by the structure of the first
   child of the inner list: in the new shape it is itself a list
   (the [entries_list]); in the legacy shape it is the first
   entrypoint pair, whose first element is a [Value name_bytes]. *)
let decode_entrypoints_result bytes =
  let open Lwt_result_syntax in
  let decode_type_bytes type_bytes =
    match
      Data_encoding.Binary.of_bytes_opt
        Tezlink_imports.Imported_context.Script.expr_encoding
        type_bytes
    with
    | None ->
        Result_syntax.tzfail
          (Entrypoints_decode_error "Failed to decode Micheline type bytes")
    | Some type_expr -> Result_syntax.return type_expr
  in
  let decode_entry = function
    | Rlp.List [Value name_bytes; Value type_bytes] ->
        let open Result_syntax in
        let name = Bytes.to_string name_bytes in
        let* type_expr = decode_type_bytes type_bytes in
        return (name, type_expr)
    | _ ->
        Result_syntax.tzfail
          (Entrypoints_decode_error "Invalid RLP entry format")
  in
  let decode_view = function
    | Rlp.List
        [Value name_bytes; Value param_type_bytes; Value return_type_bytes] ->
        let open Result_syntax in
        let name = Bytes.to_string name_bytes in
        let* param_expr = decode_type_bytes param_type_bytes in
        let* return_expr = decode_type_bytes return_type_bytes in
        return (name, param_expr, return_expr)
    | _ ->
        Result_syntax.tzfail
          (Entrypoints_decode_error "Invalid RLP view triple format")
  in
  let*? rlp = Rlp.decode bytes in
  match rlp with
  | Rlp.List [] -> return_none
  | Rlp.List [Rlp.List inner] -> (
      match inner with
      | [(Rlp.List (Rlp.List _ :: _) as entries_rlp); (Rlp.List _ as views_rlp)]
      | [(Rlp.List [] as entries_rlp); (Rlp.List _ as views_rlp)] ->
          (* New shape: the first child of [inner] is itself a list
             (the entries list, whose children are pairs), so we
             know the second child is the views list. *)
          let*? entries = Rlp.decode_list decode_entry entries_rlp in
          let*? views = Rlp.decode_list decode_view views_rlp in
          (* The kernel does not encode unreachable entrypoints;
             always return an empty list for the unreachable field. *)
          return_some ([], entries, views)
      | _ ->
          (* Legacy shape (`[entries]`): [inner] is the entries list
             itself. No views are reported, matching the pre-!21936
             behaviour. *)
          let*? entries = Rlp.decode_list decode_entry (Rlp.List inner) in
          return_some ([], entries, []))
  | _ ->
      tzfail
        (Entrypoints_decode_error "Invalid RLP structure for entrypoints result")

(* Kernel IPC for running an arbitrary Michelson script against the
   current state without originating it. The input is an RLP list
   mirroring the kernel's [decode_run_code_input]; the output is the
   tagged result documented on [encode_run_code_result] in
   [evm_node_entrypoint.rs]. Keep both sides in sync. *)
module Run_code = struct
  let int64_le i =
    let b = Bytes.create 8 in
    Bytes.set_int64_le b 0 i ;
    b

  let int32_le i =
    let b = Bytes.create 4 in
    Bytes.set_int32_le b 0 i ;
    b

  let option_item = function
    | None -> Rlp.List []
    | Some bytes -> Rlp.List [Rlp.Value bytes]

  (* [now] and [level] are unbounded on the wire (L1 types them as
     [Script_timestamp.t] and [Script_int.n num]) but the runtime carries
     them as an i64 and a u32. Reject out-of-range values instead of
     silently wrapping them. A negative [now] is rejected too: the
     cross-runtime gateway stamps `X-Tezos-Timestamp` from it and the EVM
     runtime parses that header as a u64. *)
  let bounded name fits convert z =
    let open Result_syntax in
    if fits z then return (convert z)
    else
      tzfail
        (Run_script_view_failed
           (Format.asprintf "`%s` is out of range: %a" name Z.pp_print z))

  let expr_bytes expr =
    Data_encoding.Binary.to_bytes_exn
      Tezlink_imports.Imported_context.Script.expr_encoding
      expr

  let contract_bytes c =
    Data_encoding.Binary.to_bytes_exn Tezos_types.Contract.encoding c

  let encode_input ~script ~storage ~input ~entrypoint ~chain_id ~self ~amount
      ~sender ~payer ~balance ~gas ~now ~level =
    let open Result_syntax in
    let* gas_bytes =
      Option.map_e
        (bounded
           "gas"
           (fun z -> Z.fits_int64 z && Z.geq z Z.zero)
           (fun z -> int64_le (Z.to_int64 z)))
        gas
    in
    let* now_bytes =
      Option.map_e
        (bounded
           "now"
           (fun z -> Z.fits_int64 z && Z.geq z Z.zero)
           (fun z -> int64_le (Z.to_int64 z)))
        now
    in
    let* level_bytes =
      Option.map_e
        (bounded
           "level"
           (fun z -> Z.fits_int32_unsigned z && Z.geq z Z.zero)
           (fun z -> int32_le (Z.to_int32_unsigned z)))
        level
    in
    return
    @@ Rlp.encode
         (Rlp.List
            [
              Rlp.Value (expr_bytes script);
              Rlp.Value (expr_bytes storage);
              Rlp.Value (expr_bytes input);
              Rlp.Value (Bytes.of_string entrypoint);
              Rlp.Value (Chain_id.to_bytes chain_id);
              Rlp.Value (contract_bytes self);
              Rlp.Value (int64_le amount);
              option_item (Option.map contract_bytes sender);
              option_item
                (Option.map
                   (fun pkh ->
                     contract_bytes (Tezos_types.Contract.of_implicit pkh))
                   payer);
              option_item (Option.map int64_le balance);
              option_item gas_bytes;
              option_item now_bytes;
              option_item level_bytes;
            ])

  (* Error codes are defined next to the kernel entrypoint. *)
  let decode_error = function
    | Rlp.List [Rlp.Value code; Rlp.Value message] ->
        let message = Bytes.to_string message in
        if Bytes.length code <> 1 then
          Result_syntax.tzfail
            (Run_script_view_decode_error "Invalid error code width")
        else if Bytes.get_uint8 code 0 = 4 then
          Result_syntax.tzfail (Run_script_view_host_error message)
        else Result_syntax.tzfail (Run_script_view_failed message)
    | _ ->
        Result_syntax.tzfail
          (Run_script_view_decode_error "Invalid error payload shape")

  (* Returns the script's resulting storage. *)
  let decode_result bytes =
    let open Lwt_result_syntax in
    let*? rlp = Rlp.decode bytes in
    let*? result =
      Rlp.decode_result
        (function
          | Rlp.List [Rlp.Value storage] -> Result_syntax.return storage
          | _ ->
              Result_syntax.tzfail
                (Run_script_view_decode_error "Invalid success payload shape"))
        decode_error
        rlp
    in
    (* [decode_error] always fails, so this branch is unreachable; keep
       the match total rather than relying on that. *)
    let*? storage =
      match result with
      | Ok storage -> Result_syntax.return storage
      | Error () ->
          Result_syntax.tzfail (Run_script_view_failed "The script failed")
    in
    match
      Data_encoding.Binary.of_bytes_opt
        Tezlink_imports.Imported_context.Script.expr_encoding
        storage
    with
    | Some expr -> return expr
    | None ->
        tzfail
          (Run_script_view_decode_error
             "Failed to decode the resulting storage as Micheline")

  (* [normalize_data] is documented as gas-free and independent of the
     context's contents, and a protocol context is a functional value, so
     the same one can back every call. Building it is not cheap —
     [init_dummy_context] constructs a genesis block and generates
     bootstrap keys — and this is a hot RPC, so force it once. *)
  let dummy_context = lazy (Tezlink_mock.init_dummy_context ())

  let normalize ~unparsing_mode ~output_type value =
    let open Lwt_result_syntax in
    match unparsing_mode with
    | Tezlink_imports.Imported_protocol.Script_ir_unparser.Optimized_legacy ->
        (* The kernel's native output form: normalizing to it is the
           identity for every constructor, so skip the context entirely. *)
        return value
    | Readable | Optimized ->
        let* ctxt = Lazy.force dummy_context in
        let*? Tezlink_imports.Imported_protocol.Script_typed_ir.Ex_ty ty, ctxt =
          Tezlink_imports.Imported_env.wrap_tzresult
          @@ Tezlink_imports.Imported_protocol.Script_ir_translator.parse_ty
               ctxt
               ~legacy:true
               ~allow_lazy_storage:true
               ~allow_operation:false
               ~allow_contract:true
               ~allow_ticket:true
               (Micheline.root output_type)
        in
        let normalized =
          Tezlink_imports.Imported_protocol_plugin.RPC.Scripts.Normalize_data
          .normalize_data
            ~unparsing_mode
            ty
            ctxt
            (Micheline.root value)
        in
        return (Micheline.strip_locations normalized)
end

let make (ctxt : Evm_ro_context.t) =
  (module struct
    type block_param =
      [ `Head of int32
      | `Level of int32
      | `Hash of Ethereum_types.block_hash * int32 ]

    let shell_block_param_to_block_number =
      let open Lwt_result_syntax in
      let compute_offset (Ethereum_types.Qty block_number) offset =
        let result = Int32.sub (Z.to_int32 block_number) offset in
        return (max 0l result)
      in
      function
      | `Head offset ->
          let* current_block_number =
            Evm_ro_context.block_param_to_block_number
              ctxt
              ~chain_family:L2_types.Michelson
              ~hash_column:`Michelson
              (Ethereum_types.Block_parameter.Block_parameter Latest)
          in
          compute_offset current_block_number offset
      | `Hash (hash, offset) ->
          let* current_block_number =
            Evm_ro_context.block_param_to_block_number
              ctxt
              ~chain_family:L2_types.Michelson
              ~hash_column:`Michelson
              (Ethereum_types.Block_parameter.Block_hash
                 {hash; require_canonical = false})
          in
          compute_offset current_block_number offset
      | `Level l -> return l

    let shell_block_param_to_eth_block_param =
      let open Lwt_result_syntax in
      function
      | `Head 0l ->
          return
          @@ Ethereum_types.Block_parameter.Block_parameter
               Ethereum_types.Block_parameter.Latest
      | block ->
          let* num = shell_block_param_to_block_number block in
          return
          @@ Ethereum_types.Block_parameter.Block_parameter
               (Number (Ethereum_types.quantity_of_z (Z.of_int32 num)))

    let on_implicit_account (c : Tezos_types.Contract.t) k =
      match c with
      | Implicit pkh -> k pkh
      | Originated _ -> failwith "Only implicit account are supported"

    let constants chain (_block : block_param) =
      let open Lwt_result_syntax in
      let `Main = chain in
      return
        (Tezlink_constants.all_constants
           ?hard_gas_limit_per_block:ctxt.michelson_hard_gas_limit_per_block
           ())

    let current_level chain block ~offset =
      let open Lwt_result_syntax in
      let `Main = chain in

      let* offset =
        (* Tezos l1 requires non-negative offset #7845 *)
        if offset >= 0l then return offset
        else failwith "The specified level offset should be positive."
      in

      let* block_number = shell_block_param_to_block_number block in

      let* constants = constants chain block in
      let level = Int32.add block_number offset in
      return
        Tezos_types.
          {
            level;
            cycle =
              Int32.(div (sub level 1l) constants.parametric.blocks_per_cycle);
            cycle_position =
              Int32.(rem (sub level 1l) constants.parametric.blocks_per_cycle);
          }

    let balance _chain block contract =
      let open Lwt_result_syntax in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      Tezlink_durable_storage.balance state contract

    let subkeys ~block p =
      let open Lwt_result_syntax in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      Evm_ro_context.subkeys state p

    let list_contracts chain block =
      let open Lwt_result_syntax in
      let `Main = chain in
      let* contracts_keys = subkeys ~block Michelson_runtime_contracts_index in
      let contracts =
        List.filter_map
          (fun k ->
            let open Option_syntax in
            let* bytes = Hex.to_string (`Hex k) in
            Data_encoding.Binary.of_string_opt
              Tezos_types.Contract.encoding
              bytes)
          contracts_keys
      in
      let* accounts_keys = subkeys ~block Michelson_runtime_ledger in
      let accounts =
        List.filter_map
          (fun k -> Result.to_option @@ Tezos_types.Contract.of_b58check k)
          accounts_keys
      in
      return (accounts @ contracts)

    let get_storage chain block c =
      let open Lwt_result_syntax in
      (* TODO: #7986
         Support unparsing_mode argument. *)
      let `Main = chain in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      Durable_storage.read_opt (Tezos_contract_storage c) state

    let get_code chain block c =
      let open Lwt_result_syntax in
      (* TODO: #7986
         Support unparsing_mode argument. *)
      let `Main = chain in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      (* Resolves a code-less alias to the shared implementation, so [/script]
         and [/entrypoints] match the kernel. A genuinely code-less,
         non-alias account (e.g. an enshrined contract) stays [None] and is
         handled by the kernel-entrypoints fall-through in [get_script]. *)
      Durable_storage.read_contract_code c state

    let get_script chain block c =
      let open Lwt_result_syntax in
      let* code = get_code chain block c in
      match code with
      | Some code -> (
          let* storage = get_storage chain block c in
          match storage with
          | Some storage ->
              return_some
                Tezlink_imports.Imported_context.Script.
                  {code = lazy_expr code; storage = lazy_expr storage}
          | None -> return_none)
      | None -> (
          match c with
          | Implicit _ -> return_none
          | Originated _ -> (
              (* Enshrined TezosX contract — no code in durable storage.
                 Derive the script from the entrypoints returned by the
                 kernel, using a unit storage and FAILWITH code as stubs. *)
              let* eth_block = shell_block_param_to_eth_block_param block in
              let addr_bytes =
                Data_encoding.Binary.to_bytes_exn
                  Tezos_types.Contract.encoding
                  c
              in
              let* state = Evm_ro_context.get_state ctxt ~block:eth_block () in
              let* bytes =
                Evm_ro_context.execute_entrypoint
                  ctxt
                  state
                  ~input_path:Durable_storage_path.Tezosx_entrypoints.input
                  ~input:addr_bytes
                  ~output_path:Durable_storage_path.Tezosx_entrypoints.result
                  ~entrypoint:"tezosx_michelson_entrypoints"
              in
              let* result = decode_entrypoints_result bytes in
              match result with
              | None -> return_none
              | Some (_, entries, views) ->
                  return_some (Tezlink_mock.script_of_metadata ~views entries)))

    let manager_key _chain block contract =
      let open Lwt_result_syntax in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      on_implicit_account contract @@ fun pkh ->
      let* info_opt = Durable_storage.read_opt (Tezos_account_info pkh) state in
      match info_opt with
      | Some info -> return info.public_key
      | None ->
          (* An implicit account absent from durable storage is treated
             as unrevealed, matching L1's `manager_key` RPC which returns
             null for any unrevealed implicit account. *)
          return_none

    let counter _chain block (contract : Tezos_types.Contract.t) =
      let open Lwt_result_syntax in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      match contract with
      | Originated _ -> return_none
      | Implicit pkh -> (
          let* info_opt =
            Durable_storage.read_opt (Tezos_account_info pkh) state
          in
          match info_opt with
          | Some info -> return_some (Z.of_int64 info.nonce)
          | None -> return_none)

    let used_storage_space _chain block (contract : Tezos_types.Contract.t) =
      let open Lwt_result_syntax in
      match contract with
      | Implicit _ -> return_none
      | Originated _ ->
          let* block = shell_block_param_to_eth_block_param block in
          let* state = Evm_ro_context.get_state ctxt ~block () in
          let* used =
            Durable_storage.michelson_contract_used_storage_space contract state
          in
          return_some used

    let paid_storage_space _chain block (contract : Tezos_types.Contract.t) =
      let open Lwt_result_syntax in
      match contract with
      | Implicit _ -> return_none
      | Originated _ ->
          let* block = shell_block_param_to_eth_block_param block in
          let* state = Evm_ro_context.get_state ctxt ~block () in
          let* paid =
            Durable_storage.michelson_contract_paid_storage_space contract state
          in
          return_some paid

    let address_registry_index _chain block destination =
      let open Lwt_result_syntax in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      Tezlink_durable_storage.address_registry_index state destination

    let big_map_get chain block id key_hash =
      let open Lwt_result_syntax in
      let `Main = chain in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      Durable_storage.read_opt (Tezos_big_map_value (id, key_hash)) state

    let big_map_key_type state id =
      Durable_storage.read_opt (Tezos_big_map_key_type id) state

    let big_map_value_type state id =
      Durable_storage.read_opt (Tezos_big_map_value_type id) state

    let big_map_raw_info chain block id =
      let open Lwt_result_syntax in
      let `Main = chain in
      let* block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block () in
      let* key_type = big_map_key_type state id in
      let* value_type = big_map_value_type state id in
      let* total_bytes =
        Durable_storage.read_opt (Tezos_big_map_total_bytes id) state
      in
      match (key_type, value_type) with
      | Some kt, Some vt ->
          (* [total_bytes] defaults to zero when the counter path is absent,
             which only happens for a big-map predating the kernel-side counter
             and not written since (the kernel migrates it lazily on write; this
             read-only RPC cannot trigger that migration).
             contents: intentionally empty, consistent with L1 raw context
             behavior (L1 never returns big_map contents in this RPC). *)
          return_some (kt, vt, Option.value ~default:Z.zero total_bytes, [])
      | _ -> return_none

    let block _chain block =
      let open Lwt_result_syntax in
      let* block_number = shell_block_param_to_block_number block in
      Evm_ro_context.tezosx_nth_block ctxt (Z.of_int32 block_number)

    let monitor_heads chain query =
      (* TODO: #7831
         take chain into account
         For the moment this implementation only supports the main chain, once
         the rpc support of tezlink is more stable, we can add support for other chains *)
      ignore (chain, query) ;

      let blueprint_stream, stopper = Broadcast.create_blueprint_stream () in

      let retry_delays_ms = [0.; 50.; 100.; 500.] in

      (* Convert blueprint notifications into full blocks, giving the store a
         short grace period if the block is not yet written.
         Note that this delay does not correspond to the time between blueprint production
         and block application, but rather from the time the Database says the data has been
         written in the storage and the moment it actually becomes available to be read. *)
      let rec fetch_block level =
        let open Lwt_syntax in
        function
        | [] ->
            (* After all retries failed, emit warning event. *)
            let* () = Events.missing_block @@ Z.to_int32 level in
            return_none
        | delay_ms :: rest -> (
            let* () = Lwt_unix.sleep (delay_ms /. 1000.) in
            let* block_result = Evm_ro_context.tezosx_nth_block ctxt level in
            match block_result with
            | Ok block -> return_some block
            | Error _ -> fetch_block level rest)
      in

      let block_stream =
        Lwt_stream.filter_map_s
          (fun (bp_with_events : Blueprint_types.Legacy.with_events) ->
            (* Extract the level from the blueprint. *)
            let (Ethereum_types.Qty level) = bp_with_events.blueprint.number in
            fetch_block level retry_delays_ms)
          blueprint_stream
      in
      (block_stream, stopper)

    (* TODO: #7963 Support Observer Mode
       Here the catchup mechanism to fetch blueprints is not taken into account as
       the observer mode is not supported yet *)
    let bootstrapped () =
      let open Lwt_result_syntax in
      let* (Qty current_block_number) =
        Evm_ro_context.block_param_to_block_number
          ctxt
          ~chain_family:L2_types.Michelson
          ~hash_column:`Michelson
          (Ethereum_types.Block_parameter.Block_parameter Latest)
      in
      let* (block : L2_types.Tezos_block.t) =
        Evm_ro_context.tezosx_nth_block ctxt current_block_number
      in
      return (block.hash, block.timestamp)

    let block_hash chain block =
      let open Lwt_result_syntax in
      let `Main = chain in
      let* number = shell_block_param_to_block_number block in
      Evm_ro_context.tezosx_nth_block_hash ctxt (Z.of_int32 number)

    let simulate_operation ~chain_id ~simulator_mode op hash block =
      let open Lwt_result_syntax in
      let* () =
        match block with
        | `Head 0l -> return_unit
        | _ ->
            failwith "operation simulation is only possible on the head block"
      in
      let block = Ethereum_types.Block_parameter.(Block_parameter Latest) in
      Simulator.TezosX.simulate_operation
        ctxt
        ~simulator_mode
        ~chain_id
        op
        hash
        block

    let get_entrypoints chain block contract ~normalize_types =
      let open Lwt_result_syntax in
      (* For originated contracts (code stored in durable storage), use the
         OCaml-side entrypoints extraction which follows L1 behavior exactly
         (correct handling of the implicit `default` entrypoint).
         For enshrined contracts (no code in durable storage, e.g. TezosX
         Gateway), fall through to the kernel via tezosx_michelson_entrypoints. *)
      let* code = get_code chain block contract in
      match code with
      | Some code -> Tezlink_mock.list_entrypoints code normalize_types
      | None -> (
          let* eth_block = shell_block_param_to_eth_block_param block in
          let addr_bytes =
            Bytes.to_string
              (Data_encoding.Binary.to_bytes_exn
                 Tezos_types.Contract.encoding
                 contract)
          in
          let* state = Evm_ro_context.get_state ctxt ~block:eth_block () in
          let* bytes =
            Evm_ro_context.execute_entrypoint
              ctxt
              state
              ~input_path:Durable_storage_path.Tezosx_entrypoints.input
              ~input:(Bytes.of_string addr_bytes)
              ~output_path:Durable_storage_path.Tezosx_entrypoints.result
              ~entrypoint:"tezosx_michelson_entrypoints"
          in
          let* result = decode_entrypoints_result bytes in
          match result with
          | None -> return_none
          | Some (unreachable, entries, _views) ->
              if normalize_types then
                let* normalized =
                  Tezlink_mock.normalize_entrypoint_type_exprs entries
                in
                return_some (unreachable, normalized)
              else return_some (unreachable, entries))

    (* Mirrors L1's `run_script_view` handler: resolve the view's declared
       types, synthesise the very same viewer script L1 builds
       (`View_helpers.make_michelson_viewer_script`), run it, and read the
       value back out of its storage. The only difference is where the
       script runs — the kernel's `run_code` entrypoint rather than an
       in-process `Script_interpreter.execute`. *)
    let run_script_view chain block ~contract ~view ~input ~chain_id
        ~unlimited_gas ~gas ~payer ~sender ~now ~level ~unparsing_mode =
      let open Lwt_result_syntax in
      let `Main = chain in
      let module Imported = Tezlink_imports.Imported_protocol in
      let module View_helpers =
        Tezlink_imports.Imported_protocol_plugin.View_helpers
      in
      let proto e =
        Result_syntax.tzfail (Tezlink_imports.Imported_env.wrap_tzerror e)
      in
      let*? contract_hash =
        match contract with
        | Tezlink_imports.Imported_context.Contract.Originated hash ->
            Result_syntax.return hash
        | Implicit _ ->
            (* Unreachable through the RPC: the service types the
               contract with [Contract.originated_encoding]. *)
            Result_syntax.tzfail
              (Run_script_view_failed
                 "A view can only be called on an originated contract")
      in
      (* An enshrined contract has no on-chain code, but [get_script]
         synthesises a stub carrying its synthetic views, so both kinds
         resolve here. *)
      let* script = get_script chain block contract in
      let*? code =
        match script with
        | None -> proto View_helpers.Viewed_contract_has_no_script
        | Some {code; _} -> (
            match Data_encoding.force_decode code with
            | Some code -> Result_syntax.return code
            | None ->
                Result_syntax.tzfail
                  (Run_script_view_decode_error "Cannot decode the script code")
            )
      in
      (* L1's `script_view_type`: parse the toplevel and look the view up
         by name, under unlimited gas — the requested budget only applies
         to the run itself. *)
      let* proto_ctxt = Lazy.force Run_code.dummy_context in
      let proto_ctxt =
        Tezlink_imports.Imported_context.Gas.set_unlimited proto_ctxt
      in
      let* toplevel, _ctxt =
        let*! res =
          Imported.Script_ir_translator.parse_toplevel proto_ctxt code
        in
        Lwt.return (Tezlink_imports.Imported_env.wrap_tzresult res)
      in
      let*? view_name =
        Tezlink_imports.Imported_env.wrap_tzresult
          (Imported.Script_string.of_string view)
      in
      let*? input_ty, output_ty =
        match
          Imported.Script_map.get
            view_name
            toplevel.Imported.Script_ir_translator.views
        with
        | None -> proto (View_helpers.View_not_found (contract_hash, view))
        | Some {Imported.Script_typed_ir.input_ty; output_ty; _} ->
            Result_syntax.return (input_ty, output_ty)
      in
      let viewer =
        View_helpers.make_michelson_viewer_script
          contract
          view
          input
          input_ty
          output_ty
      in
      let*? viewer_code, viewer_storage =
        match
          ( Data_encoding.force_decode viewer.code,
            Data_encoding.force_decode viewer.storage )
        with
        | Some code, Some storage -> Result_syntax.return (code, storage)
        | _ ->
            Result_syntax.tzfail
              (Run_script_view_decode_error "Cannot decode the viewer script")
      in
      (* L1 caps `unlimited_gas` at the largest representable milligas; the
         runtime's own per-operation cap is lower and the kernel clamps to
         it, so [None] already expresses "as much as allowed". *)
      let gas = if unlimited_gas then None else gas in
      (* L1's viewer script runs with `self` = the viewed contract, and
         for an ordinary view that is the only faithful value: `VIEW`
         overwrites `SENDER` with it, so `sender` cannot be observed.
         An enshrined contract has no on-chain code, and its synthetic
         views are dispatched *before* that overwrite — they read the
         viewer's `self` as the calling contract, which `staticcall_evm`
         forwards to the EVM as `msg.sender`. There, and only there, the
         caller's `sender` is the meaningful value. *)
      let* on_chain_code = get_code chain block contract in
      let self =
        match (on_chain_code, sender) with
        | ( None,
            Some (Tezlink_imports.Imported_context.Contract.Originated _ as s) )
          ->
            s
        | _ -> contract
      in
      let unit_parameter =
        Micheline.strip_locations
          (Micheline.Prim (0, Imported.Michelson_v1_primitives.D_Unit, [], []))
      in
      let*? input_bytes =
        Run_code.encode_input
          ~script:viewer_code
          ~storage:viewer_storage
          ~input:unit_parameter
          ~entrypoint:"default"
          ~chain_id
          ~self
          ~amount:0L
          ~sender
          ~payer
          ~balance:None
          ~gas
          ~now
          ~level
      in
      let* eth_block = shell_block_param_to_eth_block_param block in
      let* state = Evm_ro_context.get_state ctxt ~block:eth_block () in
      let* bytes =
        Evm_ro_context.execute_entrypoint
          ctxt
          state
          ~input_path:Durable_storage_path.Tezosx_run_code.input
          ~input:input_bytes
          ~output_path:Durable_storage_path.Tezosx_run_code.result
          ~entrypoint:"tezosx_run_code"
      in
      let* storage = Run_code.decode_result bytes in
      let*? value =
        Tezlink_imports.Imported_env.wrap_tzresult
          (View_helpers.extract_value_from_storage storage)
      in
      Run_code.normalize
        ~unparsing_mode
        ~output_type:(Micheline.strip_locations output_ty)
        (Micheline.strip_locations value)
  end : Tezlink_backend_sig.S)
