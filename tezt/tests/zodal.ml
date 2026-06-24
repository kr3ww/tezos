(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Post-quantum (ZODA) DAL — Layer 1 integration
   Invocation:   dune exec tezt/tests/main.exe -- --file zodal.ml
   Subject:      Publishing a ZODA DAL commitment operation on Layer 1.

   This is the {b skeleton} of the ZODA tezt suite (a sibling of [dal.ml]). For
   now it has a single scenario that drives the publish path end-to-end:

   1. mint a ZODA publication-commitment bundle with the offline
      [octez-zodal-node compute-publication-commitment] tool;
   2. submit it with [octez-client publish dal commitment];
   3. bake and check the operation is applied on-chain.

   No DAL node is involved (the client injects straight to L1). Porting more of
   the [dal.ml] scenarios is tracked in [dal-pq-notes/implementation-plan.md]. *)

module Dal = Dal_common

(* Enable the DAL feature in the protocol parameters (the cryptobox uses the
   default rate-1/2 parameters, which the ZODA backend requires). *)
let init_layer1_with_dal protocol =
  let open Lwt.Syntax in
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Either.right (protocol, None))
      [
        (["dal_parametric"; "feature_enable"], `Bool true);
        (* Use the small shownet square (n = 32, so m = m' = 64): the ZODA DAL
           node builds its cryptobox from these on-chain parameters, and the
           dissemination tests below assume a 64-row/64-column square. The
           proto_alpha default slot is mainnet-scale; pin it small here so the
           tests stay fast and their line counts (128) hold. *)
        (["dal_parametric"; "slot_size"], `Int 1024);
        (["dal_parametric"; "page_size"], `Int 15);
      ]
  in
  Client.init_with_protocol `Client ~protocol ~parameter_file ()

(* The baked block must contain a [dal_publish_commitment] manager operation with
   an [applied] result. *)
let check_applied_publish_in_block node =
  let open Lwt.Syntax in
  let* operations = Node.RPC.call node @@ RPC.get_chain_block_operations () in
  (* Manager operations are in the 4th (index 3) validation pass. *)
  let manager_ops = JSON.(operations |=> 3 |> as_list) in
  let is_applied_publish op =
    JSON.(op |-> "contents" |> as_list)
    |> List.exists (fun content ->
           JSON.(content |-> "kind" |> as_string) = "dal_publish_commitment"
           && JSON.(
                content |-> "metadata" |-> "operation_result" |-> "status"
                |> as_string)
              = "applied")
  in
  if not (List.exists is_applied_publish manager_ops) then
    Test.fail
      "Expected an applied [dal_publish_commitment] operation in the baked \
       block." ;
  Lwt.return_unit

let test_publish_commitment_basic_logic protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let* publication_commitment =
    Zodal_common.Helpers.compute_publication_commitment
      ~slot_content:"hello zoda"
      ()
  in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  check_applied_publish_in_block node

(* The ZODA DAL node daemon (step 6a) connects to a Layer 1 node and follows the
   chain. With no RPC server or data plane yet, readiness and head tracking are
   observed through the node's internal events. *)
let test_node_follows_chain protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_node = Zodal_node.create_from_l1_node node in
  (* Register the head waiter before starting, so an early event is not missed. *)
  let head_seen = Zodal_node.wait_for_layer1_head dal_node in
  (* [run] resolves once the node reports it is ready. *)
  let* () = Zodal_node.run dal_node in
  (* Produce a couple of new heads for the node to observe. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* level = head_seen in
  Log.info "ZODA DAL node observed Layer 1 head at level %d" level ;
  (* The node shuts down cleanly. *)
  Zodal_node.terminate dal_node

(* A slot posted to the node's [POST /slots] RPC is ZODA-encoded and the
   returned publication-commitment bundle is accepted and applied on-chain. *)
let test_post_slot_rpc protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_node = Zodal_node.create_from_l1_node node in
  let* () = Zodal_node.run dal_node in
  let slot_content = "hello zoda" in
  let* publication_commitment =
    Zodal_node.post_slot dal_node ~slot_index:0 slot_content
  in
  (* Content fidelity: the RPC must encode the posted content exactly as the
     offline [compute-publication-commitment] tool does, so the bundles are
     byte-identical. The node now encodes with the cryptobox parameters it
     fetched from L1, so the offline tool must be given those same parameters. *)
  let* constants =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let dal = JSON.(constants |-> "dal_parametric") in
  let redundancy_factor = JSON.(dal |-> "redundancy_factor" |> as_int) in
  let page_size = JSON.(dal |-> "page_size" |> as_int) in
  let slot_size = JSON.(dal |-> "slot_size" |> as_int) in
  let* expected =
    Zodal_common.Helpers.compute_publication_commitment
      ~slot_content
      ~redundancy_factor
      ~page_size
      ~slot_size
      ()
  in
  Check.(
    (publication_commitment = expected)
      string
      ~error_msg:
        "POST /slots returned bundle %L but compute-publication-commitment \
         produced %R for the same content") ;
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* () = check_applied_publish_in_block node in
  Zodal_node.terminate dal_node

(* Two ZODA DAL nodes, following the same L1, connect over the gossipsub/P2P
   layer and join the same topic — the mesh forms (step 6b). *)
let test_two_nodes_mesh protocol =
  let open Lwt.Syntax in
  let* node, _client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node in
  let dal_b =
    Zodal_node.create_from_l1_node node ~peers:[Zodal_node.point dal_a]
  in
  let* () = Zodal_node.run dal_a in
  (* Register the connection waiter on A before starting B. *)
  let connected = Zodal_node.wait_for_new_connection dal_a in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  Log.info "ZODA DAL nodes A and B formed a gossip connection" ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* Race [published] against a publication failure so a malformed operation (a
   drift in the node's replica of the protocol operation encoding) fails the
   test fast with a clear message instead of timing out. *)
let wait_for_publish_or_fail dal_node =
  let open Lwt.Syntax in
  let published =
    let* slot_index, op_hash =
      Zodal_node.wait_for_published_commitment dal_node
    in
    Lwt.return (`Published (slot_index, op_hash))
  in
  let failed =
    let* level = Zodal_node.wait_for_publication_failed dal_node in
    Lwt.return (`Failed level)
  in
  let* result = Lwt.pick [published; failed] in
  match result with
  | `Failed level ->
      Test.fail
        "the ZODA DAL node failed to publish a slot at level %d (the forged \
         operation was likely rejected at injection)"
        level
  | `Published x -> Lwt.return x

(* A producer node ([--publish-slots-regularly]) ZODA-encodes a dummy slot and
   forges, signs and injects its [Publish_commitment] operation on L1 itself;
   the operation is accepted and applied on-chain (step 6c-i). This drives the
   node's binary-compatible replica of the protocol operation encoding
   end-to-end: a malformed operation would be rejected at injection, before any
   block is baked. *)
let test_node_publishes_commitment protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let secret_key =
    Account.require_unencrypted_secret_key
      ~__LOC__
      Constant.bootstrap1.secret_key
  in
  let dal_node =
    Zodal_node.create_from_l1_node
      node
      ~publish_slots_regularly:(1, 0, secret_key)
  in
  (* Register the publish waiter before baking, so the publish event cannot be
     emitted before we subscribe. *)
  let published = wait_for_publish_or_fail dal_node in
  let* () = Zodal_node.run dal_node in
  (* Advance heads until a finalized level (head-2) triggers a publish; with
     frequency 1 the first trigger is at head 3 (finalized level 1). *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  (* Wait until the node has injected the operation into the mempool. *)
  let* _slot_index, _op_hash = published in
  (* Bake it into a block and check it applied. *)
  let* () = Client.bake_for_and_wait client in
  let* () = check_applied_publish_in_block node in
  Zodal_node.terminate dal_node

(* End-to-end step 6: producer node A encodes and publishes a slot; once the
   publication is finalized on L1, A broadcasts the slot's proof vectors, which
   subscriber node B — connected to A and joined to the same topic — receives. *)
let test_publish_disseminates_proof_vectors protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node in
  let* () = Zodal_node.run dal_a in
  (* Stage the slot through the [POST /slots] RPC; it is cached for
     dissemination and returns the bundle to publish on L1. *)
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node node ~peers:[Zodal_node.point dal_a]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* Register the reception waiter before B starts so no event is missed. *)
  let received = Zodal_node.wait_for_message dal_b in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  (* Let the mesh graft before the single-shot broadcast. *)
  let* () = Lwt_unix.sleep 2. in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  (* Bake the publish block and two more so it becomes finalized (head-2). *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = received in
  Log.info "Node B received node A's proof vectors over gossip" ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* A producer node encodes and publishes a slot; once the publication is
   finalized on L1, it broadcasts every row and every column of the slot on
   their [Line] topics (step 7b). We observe the producer's own broadcast event:
   subscribers join the line topics only at step 7c. *)
let test_publish_broadcasts_lines protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node in
  (* Register the broadcast waiter before starting, so it is not missed. *)
  let lines_seen = Zodal_node.wait_for_broadcast_lines dal_a in
  let* () = Zodal_node.run dal_a in
  (* Stage the slot through the [POST /slots] RPC (cached for dissemination). *)
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  (* Bake the publish block and two more so it becomes finalized (head-2). *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* count = lines_seen in
  Log.info "ZODA DAL producer broadcast %d lines" count ;
  (* The shownet uses fixed parameters (slot_size 1024, rate 1/2) ⇒ a 32×32 data
     square, so m = m' = 64 and the producer broadcasts 64 rows + 64 columns. *)
  Check.((count = 128) int)
    ~error_msg:"expected the producer to broadcast %R lines, got %L" ;
  Zodal_node.terminate dal_a

(* End-to-end step 7c: producer A publishes a slot and broadcasts its lines;
   subscriber B — joined to the slot's line topics — receives every row and
   column and persists them in its line store. We assert B stores all
   64 + 64 = 128 lines (the fixed shownet 32×32 square). *)
let test_subscriber_stores_lines protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node in
  let* () = Zodal_node.run dal_a in
  (* Stage the slot through the [POST /slots] RPC (cached for dissemination). *)
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node node ~peers:[Zodal_node.point dal_a]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* Register the storage waiter before B starts so no event is missed. *)
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  (* Let the mesh graft on every line topic before the single-shot broadcast. *)
  let* () = Lwt_unix.sleep 2. in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  (* Bake the publish block and two more so it becomes finalized (head-2). *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* count = all_stored in
  Log.info "Subscriber B stored %d lines received over gossip" count ;
  Check.((count = 128) int) ~error_msg:"expected B to store %R lines, got %L" ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* End-to-end Seam 1 (dal-pq-notes/attestation-interface.md): subscriber B
   receives all 128 lines of a published slot over gossip, and its streaming
   [GET /profiles/<pkh>/monitor/attestable_slots] RPC then reports an
   [Attestable_slot {row = true; col = true}] for that slot — the node can vouch
   for both ZODA dimensions.

   Presence-based: holding a dimension's full set of lines stands in for the
   step-8 proximity test, and the report is node-global, ignoring [pkh] (the
   step-9-c per-delegate assignment is deferred). The node re-evaluates recently
   published slots on each head, so the positive vouch arrives a few levels after
   the publication finalizes, once B has received its lines. *)
let test_monitor_attestable_slots protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node in
  let* () = Zodal_node.run dal_a in
  (* Stage the slot through the [POST /slots] RPC (cached for dissemination). *)
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node node ~peers:[Zodal_node.point dal_a]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* Register the storage waiter before B starts so no event is missed. *)
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  (* Subscribe to B's attestable-slots stream now its RPC server is up, before
     the publication finalizes, so the event is not missed. [pkh] is ignored by
     the node at this milestone (step-9-c stub). *)
  let monitor =
    Zodal_node.monitor_attestable_slots
      dal_b
      ~pkh:Constant.bootstrap1.public_key_hash
  in
  let* () = connected in
  (* Let the mesh graft on every line topic, and the monitor connection open. *)
  let* () = Lwt_unix.sleep 2. in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  (* Bake the publish block and two more so it becomes finalized (head-2) and B
     receives all the lines. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* count = all_stored in
  Log.info "Subscriber B stored %d lines received over gossip" count ;
  Check.((count = 128) int) ~error_msg:"expected B to store %R lines, got %L" ;
  (* Bake further heads so B re-evaluates the now-complete slot and streams a
     positive vouch. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let matched =
    Zodal_node.wait_for_attestable_slot monitor (fun json ->
        if
          String.equal JSON.(json |-> "kind" |> as_string) "attestable_slot"
          && JSON.(json |-> "slot_id" |-> "slot_index" |> as_int) = 0
          && JSON.(json |-> "dimensions" |-> "row" |> as_bool)
          && JSON.(json |-> "dimensions" |-> "col" |> as_bool)
        then Some ()
        else None)
  in
  let timeout =
    let* () = Lwt_unix.sleep 60. in
    Test.fail
      "no [Attestable_slot {row = true; col = true}] event arrived on the \
       monitor/attestable_slots stream within 60s"
  in
  let* () = Lwt.pick [matched; timeout] in
  Log.info
    "Subscriber B's monitor stream reported slot 0 attestable on both \
     dimensions {row = true; col = true}" ;
  Zodal_node.stop_attestable_monitor monitor ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* End-to-end (HLP step 10): a baker driven by a ZODA DAL node attests a
   published slot on both dimensions, and the protocol marks the slot available.

   Producer A posts and disseminates the slot; subscriber B receives all 128
   lines, so its [monitor/attestable_slots] vouches {row = true; col = true}.
   We then bake with [octez-client bake --dal-node B] (the dal.ml pattern, no
   baker daemon): each bake's DAL worker subscribes to B, is backfilled with the
   current verdict, and sets both the row and the column bit (Track C). With the
   default committee (each delegate assigned every topic at k = 8) the distinct
   row/column coverage clears the threshold, so the slot's availability bit
   appears in the block metadata. *)
let test_attest_to_available protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node in
  let* () = Zodal_node.run dal_a in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node node ~peers:[Zodal_node.point dal_a]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* Register the storage waiter before B starts so no event is missed. *)
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  (* Let the mesh graft on every line topic. *)
  let* () = Lwt_unix.sleep 2. in
  (* Publish the slot and bake it in; record its published level. *)
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* published_level = Client.level client in
  Log.info "Slot 0 published at level %d" published_level ;
  (* Bake a few blocks so A disseminates the slot and B stores all its lines and
     can vouch for both dimensions. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* count = all_stored in
  Log.info "Subscriber B stored %d lines received over gossip" count ;
  Check.((count = 128) int) ~error_msg:"expected B to store %R lines, got %L" ;
  (* Now bake with B as the DAL node so the attestations carry the 2-bit DAL
     content; poll the block metadata for the slot-availability bitset and decode
     it with the protocol's [decode_dal_slot_availability] RPC. Availability is a
     single bitset (one bit per slot, distinct from the 2-bit attestation), so we
     check that slot 0 is reported available in some lag. *)
  let* parameters = Dal.Parameters.from_client client in
  let dal_node_endpoint =
    Endpoint.as_string (Zodal_node.as_rpc_endpoint dal_b)
  in
  let max_bakes = 15 in
  let rec drive n =
    if n > max_bakes then
      Test.fail
        "slot 0 never became available on L1 after %d DAL-attesting bakes"
        max_bakes
    else
      let* () = Client.bake_for_and_wait client ~dal_node_endpoint in
      let* metadata = Node.RPC.call node @@ RPC.get_chain_block_metadata () in
      match metadata.RPC.dal_attestation with
      | Some bitset when not (String.equal bitset "0") ->
          let* decoded =
            Dal.Slot_availability.decode
              protocol
              (Node.as_rpc_endpoint node)
              parameters
              bitset
          in
          if Array.exists (fun availability -> availability.(0)) decoded then (
            let* level = Client.level client in
            Log.info
              "Slot 0 available at level %d (availability bitset %s)"
              level
              bitset ;
            return ())
          else drive (n + 1)
      | _ -> drive (n + 1)
  in
  let* () = drive 1 in
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

let register ~protocols =
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL L1 integration (publish commitment basic logic)"
    ~tags:["zodal"; "dal"; "l1"; "publish"]
      (* ZODA exists only on alpha (number 026); older protocols are KZG and
         their [publish dal commitment] command has a different signature. *)
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_publish_commitment_basic_logic
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL node follows the L1 chain"
    ~tags:["zodal"; "dal"; "l1"; "node"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_node_follows_chain
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL node POST /slots RPC"
    ~tags:["zodal"; "dal"; "node"; "rpc"; "publish"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_post_slot_rpc
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL nodes form a gossip mesh"
    ~tags:["zodal"; "dal"; "p2p"; "gossip"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_two_nodes_mesh
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL node publishes a commitment on L1"
    ~tags:["zodal"; "dal"; "node"; "publish"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_node_publishes_commitment
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL publish disseminates proof vectors"
    ~tags:["zodal"; "dal"; "p2p"; "disseminate"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_publish_disseminates_proof_vectors
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL publish broadcasts every line"
    ~tags:["zodal"; "dal"; "p2p"; "disseminate"; "lines"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_publish_broadcasts_lines
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL subscriber stores received lines"
    ~tags:["zodal"; "dal"; "p2p"; "disseminate"; "store"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_subscriber_stores_lines
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL node streams attestable slots"
    ~tags:["zodal"; "dal"; "node"; "rpc"; "attestable"; "monitor"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_monitor_attestable_slots
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL baker attests a slot to availability"
    ~tags:["zodal"; "dal"; "baker"; "attest"; "availability"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_attest_to_available
    protocols
