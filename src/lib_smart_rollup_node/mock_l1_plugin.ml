(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

let wrap (mock : Mock_l1.t) (module P : Protocol_plugin_sig.S) :
    (module Protocol_plugin_sig.S) =
  (module struct
    include P

    module Layer1_helpers = struct
      let prefetch_tezos_blocks _l1_ctxt _heads = ()

      let get_last_cemented_commitment _cctxt _rollup =
        Lwt_result_syntax.return (Mock_l1.lcc mock)

      let get_last_published_commitment ?allow_unstake:_ _cctxt _rollup
          _operator =
        Lwt_result_syntax.return_none

      let get_kind _cctxt _rollup =
        Lwt_result_syntax.return (Mock_l1.params mock).kind

      (* The mock inbox starts at the origination level from the predecessor
         of the origination block, as the protocol's inbox starts from the
         predecessor of its activation block. *)
      let genesis_inbox _cctxt ~genesis_level =
        let open Lwt_result_syntax in
        let* predecessor =
          Mock_l1.block_by_level mock (Int32.pred genesis_level)
        in
        return
          (P.Inbox.init
             ~predecessor_timestamp:predecessor.header.timestamp
             ~predecessor:predecessor.hash
             ~level:genesis_level)

      let retrieve_constants ?block:_ _cctxt =
        Lwt_result_syntax.return (Mock_l1.params mock).constants

      let retrieve_genesis_info _cctxt _rollup =
        Lwt_result_syntax.return (Mock_l1.genesis_info mock)

      let get_boot_sector _block_hash _node_ctxt =
        Lwt_result_syntax.return (Mock_l1.params mock).boot_sector

      (* The sandbox rollup is public. *)
      let find_whitelist _cctxt ?block:_ _rollup = Lwt_result_syntax.return_none

      let find_last_whitelist_update _cctxt _rollup =
        Lwt_result_syntax.return_none

      let get_commitment _cctxt ?block:_ _rollup commitment_hash =
        let open Lwt_result_syntax in
        let genesis_commitment = (Mock_l1.params mock).genesis_commitment in
        if
          Commitment.Hash.equal
            commitment_hash
            (Commitment.hash genesis_commitment)
        then return genesis_commitment
        else
          failwith
            "Mock Layer 1: unknown commitment %a"
            Commitment.Hash.pp
            commitment_hash

      (* Enough for any balance check the node may do. *)
      let get_balance_mutez _cctxt ?block:_ _pkh =
        Lwt_result_syntax.return 1_000_000_000_000L
    end

    module Inbox = struct
      include P.Inbox

      (* [Add_messages] carries raw payloads, which the protocol serializes as
         external messages; the sandbox-only case carries messages that are
         already serialized. Other Layer 1 operations add nothing to the
         inbox. *)
      let messages_of_content = function
        | Mock_l1.L1 (Add_messages {messages}) ->
            List.map_e P.Inbox.serialize_external_message messages
        | L1 _ -> Ok []
        | Serialized_messages messages -> Ok messages

      let process_head (node_ctxt : _ Node_context.rw_store)
          ~(predecessor : Layer1.header) (head : Layer1.header) =
        let open Lwt_result_syntax in
        let genesis_level = node_ctxt.genesis_info.level in
        if head.level > genesis_level then
          let* operations = Mock_l1.operations mock head.hash in
          let*? messages =
            List.concat_map_e
              (fun (op : Mock_l1.included_operation) ->
                messages_of_content op.operation.content)
              operations
          in
          let* head_proto =
            Node_context.protocol_of_level node_ctxt head.level
          in
          (* The sandbox is a testing facility: like the unit tests it builds
             inboxes from bare messages, without DAL attested slots. *)
          P.Inbox.Internal_for_tests.process_messages
            node_ctxt
            ~is_first_block:head_proto.first_level_of_protocol
            ~predecessor
            messages
        else
          (* Mirrors the genesis branch of the plugin's [process_head]. *)
          let* inbox =
            Layer1_helpers.genesis_inbox node_ctxt.cctxt ~genesis_level
          in
          let Octez_smart_rollup.Inbox.{hash = witness; _} =
            Octez_smart_rollup.Inbox.Skip_list.content inbox.old_levels_messages
          in
          let* () =
            Node_context.save_messages node_ctxt witness ~level:head.level []
          in
          let* inbox_hash = Node_context.save_inbox node_ctxt inbox in
          return (inbox_hash, inbox, witness, [])

      (* The mock chain's inbox is, by construction, the one the node
         computes. *)
      let same_as_layer_1 _node_ctxt _level _inbox =
        Lwt_result_syntax.return_unit
    end

    module L1_processing = struct
      (* Mock blocks carry inbox messages only: there are no smart rollup
         operations to react to. *)
      let process_l1_block_operations ~catching_up:_ _node_ctxt _head =
        Lwt_result_syntax.return_unit
    end
  end)
