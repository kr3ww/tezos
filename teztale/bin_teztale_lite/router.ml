(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Inbound P2P message router.

    Implements:
    - Tier 1 good-citizen replies served from [Header_store]:
      [Get_current_head], [Get_block_headers], [Get_predecessor_header].
    - Tier 2 good-citizen replies served from [Op_store]:
      [Get_operations].
    - Silent drop for every other request, matching the protocol-correct
      convention used by [octez-node] when a resource is unavailable (see
      [src/lib_shell/p2p_reader.ml:507-606]).  In Tezos P2P, "no reply" is
      itself a valid response — there is no empty-payload reply variant.

    NOTE on outbound advertisements: this module never sends [Current_head]
    or [Operation] proactively.  We only respond to direct requests.  As a
    result, peers won't see new gossip from us — that's intentional, see
    README.md. *)

type t = {
  headers : Header_store.t;
  ops : Op_store.t;
  pool : Db.t;
  rights : Rights.t;
  self_node_name : string;
}

let create ~headers ~ops ~pool ~rights ~self_node_name =
  {headers; ops; pool; rights; self_node_name}

let iso_now () =
  let t = Unix.gettimeofday () in
  let tm = Unix.gmtime t in
  let ms = int_of_float ((t -. floor t) *. 1000.) in
  Format.asprintf
    "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ"
    (tm.tm_year + 1900)
    (tm.tm_mon + 1)
    tm.tm_mday
    tm.tm_hour
    tm.tm_min
    tm.tm_sec
    ms

(* Persist a block we just received.  Requires the round (from fitness) and
   the baker pkh (from the rights cache).  If the rights for this level
   aren't cached yet, [Rights.ensure_level] fetches them on demand.  Skips
   silently if the fetch fails or the cache doesn't contain a proposer for
   this round. *)
let persist_block t ~hash hdr =
  let open Lwt_syntax in
  let level = hdr.Block_header.shell.level in
  let predecessor = hdr.shell.predecessor in
  let timestamp = hdr.shell.timestamp in
  match Decoder.round_of_block_header hdr with
  | None -> Lwt.return_unit
  | Some round -> (
      let* () = Rights.ensure_level t.rights ~level in
      match Rights.proposer t.rights ~level ~round with
      | None -> Lwt.return_unit
      | Some baker_pkh ->
          let* _ =
            Db.insert_block
              t.pool
              ~level
              ~timestamp
              ~hash
              ~round
              ~predecessor:(Some predecessor)
              ~baker_pkh
          in
          let* _ =
            Db.insert_block_reception
              t.pool
              ~iso_timestamp:(iso_now ())
              ~block_hash:hash
              ~source:t.self_node_name
          in
          (* If [Missing.run_loop] previously marked this (level, round)
             as missing, clear that entry: the block has now arrived. *)
          let* _ =
            Db.delete_missing_block
              t.pool
              ~source:t.self_node_name
              ~level
              ~round
          in
          Lwt.return_unit)

let persist_consensus_op t (op : Operation.t) =
  let open Lwt_syntax in
  match Decoder.parse_consensus_op op with
  | None -> Lwt.return_unit
  | Some {kind; level; round; slot; aggregated; committee} -> (
      let* () = Rights.ensure_level t.rights ~level in
      match Rights.endorser t.rights ~level ~slot with
      | None -> Lwt.return_unit
      | Some endorser_pkh ->
          let endorsement =
            match kind with
            | Decoder.Attestation -> true
            | Preattestation -> false
          in
          let hash = Operation.hash op in
          let* _ =
            Db.insert_operation
              t.pool
              ~level
              ~hash
              ~endorsement
              ~round:(Some round)
              ~endorser_pkh
              ~is_aggregated:aggregated
          in
          let* _ =
            Db.insert_operation_reception
              t.pool
              ~iso_timestamp:(iso_now ())
              ~op_hash:hash
              ~source:t.self_node_name
          in
          (* For aggregates, also persist one row per committee member into
             [aggregated_operations].  Skipped silently if a slot's delegate
             isn't in the rights cache (e.g. inconsistent slot range). *)
          let* () =
            Lwt_list.iter_s
              (fun s ->
                match Rights.endorser t.rights ~level ~slot:s with
                | None -> Lwt.return_unit
                | Some delegate_pkh ->
                    let* _ =
                      Db.insert_aggregated_operation
                        t.pool
                        ~op_hash:hash
                        ~delegate_pkh
                    in
                    Lwt.return_unit)
              committee
          in
          Lwt.return_unit)

let persist_inclusion t ~block_hash (op : Operation.t) =
  let open Lwt_syntax in
  let op_hash = Operation.hash op in
  let* _ = Db.insert_operation_inclusion t.pool ~block_hash ~op_hash in
  Lwt.return_unit

(* Convenience: discard the boolean from [try_send] — we treat send failure
   the same as not sending.  Peers re-request. *)
let send_ p2p conn msg = ignore (P2p.try_send p2p conn msg : bool)

(* Size of the sparse history in a [Get_current_branch] response.  Small,
   matching the limited window of headers we maintain. *)
let locator_size = 10

let respond_current_branch t p2p conn chain_id =
  let open Lwt_syntax in
  match (Header_store.current t.headers, Header_store.caboose t.headers) with
  | Some (head_hash, head_header), Some (caboose_hash, _) ->
      let sender_id = P2p.peer_id p2p in
      let receiver_id = (P2p.connection_info p2p conn).peer_id in
      let seed = {Block_locator.sender_id; receiver_id} in
      let get_predecessor h ofs =
        Lwt.return
          (Option.map
             Block_header.hash
             (Header_store.predecessor t.headers h ofs))
      in
      let* locator =
        Block_locator.compute
          ~get_predecessor
          ~caboose:caboose_hash
          ~size:locator_size
          head_hash
          head_header
          seed
      in
      send_ p2p conn (Distributed_db_message.Current_branch (chain_id, locator)) ;
      return_unit
  | _ ->
      (* Not bootstrapped yet — no head or no caboose.  Silent. *)
      return_unit

let handle t p2p (conn : P2p_observer.connection)
    (msg : Distributed_db_message.t) =
  let open Lwt_syntax in
  let sync side_effect =
    side_effect () ;
    return_unit
  in
  (* Ingest a header from [conn].  On first observation issue
     [Get_operations_for_blocks (hash, 0)] back to the same peer so we
     receive the consensus operations included in the block — peers never
     push [Operations_for_block] unsolicited. *)
  let ingest_header hdr =
    let hash = Block_header.hash hdr in
    let is_new = Option.is_none (Header_store.find t.headers hash) in
    Header_store.add t.headers hash hdr ;
    if is_new then (
      send_ p2p conn (Get_operations_for_blocks [(hash, 0)]) ;
      Lwt.async (fun () -> persist_block t ~hash hdr))
  in
  match msg with
  (* ====================== INGEST ====================== *)
  | Block_header hdr -> sync (fun () -> ingest_header hdr)
  | Current_head (_chain_id, hdr, mempool) ->
      (* Ingest the head, then pull the mempool ops we haven't seen — this
         is the only path for preattestations, which are consumed during
         round resolution and never reach [Operations_for_block].  We diff
         against the in-memory op LRU to avoid re-requesting ops we already
         have. *)
      sync (fun () ->
          ingest_header hdr ;
          let want hash = Option.is_none (Op_store.find t.ops hash) in
          let needed =
            Operation_hash.Set.filter want mempool.known_valid
            |> Operation_hash.Set.union
                 (Operation_hash.Set.filter want mempool.pending)
            |> Operation_hash.Set.elements
          in
          if needed <> [] then send_ p2p conn (Get_operations needed))
  | Current_branch (_chain_id, locator) ->
      (* The locator gives us the head; the history is a sparse list of
         ancestor hashes we may not have headers for, so we just take the
         head here.  If we want full backfill we can issue
         [Get_block_headers] for the history hashes later. *)
      sync (fun () -> ingest_header locator.head_header)
  | Operations_for_block (block_hash, pass, ops, _path) when pass = 0 ->
      (* Pass 0 is consensus operations (preattestations + attestations). *)
      sync (fun () ->
          List.iter
            (fun op ->
              Op_store.add t.ops op ;
              Lwt.async (fun () -> persist_consensus_op t op) ;
              Lwt.async (fun () -> persist_inclusion t ~block_hash op))
            ops)
  | Operations_for_block _ ->
      (* Pass 1/2/3: voting / anonymous / manager — deliberately uninterested. *)
      return_unit
  | Operation op ->
      (* Solicited or unsolicited mempool gossip.  Cache in the LRU (for
         later good-citizen replies) and try to persist: [persist_consensus_op]
         decodes the op and silently no-ops for non-consensus tags, so manager /
         voting / anonymous ops pass through harmlessly.  Preattestations are
         only ever seen via this path — they never reach
         [Operations_for_block]. *)
      sync (fun () ->
          Op_store.add t.ops op ;
          Lwt.async (fun () -> persist_consensus_op t op))
  (* ====================== TIER 1 GOOD-CITIZEN ====================== *)
  | Get_block_headers hashes ->
      sync (fun () ->
          List.iter
            (fun h ->
              match Header_store.find t.headers h with
              | Some hdr -> send_ p2p conn (Block_header hdr)
              | None -> (* Rolling-node-past-its-window equivalent. *) ())
            hashes)
  | Get_current_head chain_id ->
      sync (fun () ->
          match Header_store.current t.headers with
          | Some (_h, hdr) ->
              (* We always advertise an empty mempool — we don't keep one. *)
              send_ p2p conn (Current_head (chain_id, hdr, Mempool.empty))
          | None ->
              (* Bootstrapping: no head yet. *)
              ())
  | Get_current_branch chain_id -> respond_current_branch t p2p conn chain_id
  | Get_predecessor_header (hash, offset) ->
      sync (fun () ->
          match
            Header_store.predecessor t.headers hash (Int32.to_int offset)
          with
          | Some hdr -> send_ p2p conn (Predecessor_header (hash, offset, hdr))
          | None -> ())
  (* ====================== TIER 2 GOOD-CITIZEN ====================== *)
  | Get_operations hashes ->
      sync (fun () ->
          List.iter
            (fun h ->
              match Op_store.find t.ops h with
              | Some op -> send_ p2p conn (Operation op)
              | None -> ())
            hashes)
  (* ====================== SILENT DROPS ====================== *)
  | Get_operations_for_blocks _ ->
      (* We have pass-0 ops but reconstructing [Operations_for_block]
         requires the Merkle path over all four passes' op-list hashes — we
         deliberately ingest only pass 0, so we cannot construct it.  Silent
         drop is protocol-correct and indistinguishable from a rolling node
         past its window. *)
      return_unit
  | Get_protocols _ ->
      (* We never store protocol bodies. *)
      return_unit
  | Get_checkpoint _ ->
      (* We maintain no checkpoint state. *)
      return_unit
  | Get_protocol_branch _ ->
      (* Used during protocol-transition sync; not in our scope. *)
      return_unit
  | Deactivate _ ->
      (* Multi-chain (test-chain) deactivation: we only care about the main
         chain. *)
      return_unit
  (* ====================== UNSOLICITED IGNORED ====================== *)
  | Protocol _ | Checkpoint _ | Protocol_branch _ | Predecessor_header _ ->
      (* Responses to requests we never make. *)
      return_unit
