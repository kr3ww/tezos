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
   default rate-1/2 parameters, which the ZODA backend requires). When
   [dal_topic_coverage] is given it overrides the committee coverage factor [k]
   (used by the step-9-c test to make the bootstrap delegates' assignment a
   strict subset of all topics — see {!test_committee_driven_subscription}). *)
let init_layer1_with_dal ?dal_topic_coverage ?blocks_per_cycle
    ?attestation_threshold ?commitment_period ?challenge_window ?timeout
    ?dal_attested_slots_validity_lag ?(slot_size = 1024) ?timestamp protocol =
  let open Lwt.Syntax in
  let coverage_param =
    match dal_topic_coverage with
    | None -> []
    | Some k -> [(["dal_parametric"; "dal_topic_coverage"], `Int k)]
  in
  (* Smart-rollup game parameters. The sandbox defaults are mainnet-scale
     (challenge window 201600, commitment period 150, timeout 100800) — far too
     large for a test that must drive a refutation game to resolution — so the
     ZODA refutation test overrides them (mirroring [Sc_rollup_helpers.setup_l1]).
     Absent for every other caller, which keeps the sandbox defaults. *)
  let sc_rollup_param name = function
    | None -> []
    | Some n -> [(["smart_rollup_" ^ name], `Int n)]
  in
  let sc_rollup_params =
    sc_rollup_param "commitment_period_in_blocks" commitment_period
    @ sc_rollup_param "challenge_window_in_blocks" challenge_window
    @ sc_rollup_param "timeout_period_in_blocks" timeout
    (* The DAL-attested-slot import-validity TTL lives under
       [smart_rollup_reveal_activation_level] (see [dal_helpers.ml]); the
       inbox-level sweep of {!test_refutation_dal_page} shrinks it so the
       post-TTL-expiry flip positions are reachable in a test's block budget. *)
    @
    match dal_attested_slots_validity_lag with
    | None -> []
    | Some n ->
        [
          ( [
              "smart_rollup_reveal_activation_level";
              "dal_attested_slots_validity_lag";
            ],
            `Int n );
        ]
  in
  let threshold_param =
    (* Per-dimension availability threshold (percent of committee stake — the
       stake-weighted sum of availability-accounting.md). Lowered by the
       availability tests so the (limited) DAL-attesting stake reachable without a
       baker daemon clears it: one delegate's share for {!test_attest_to_available},
       the two small bakers' combined share for the two-small-bakers tests. The
       production default is 80% (design §3). *)
    match attestation_threshold with
    | None -> []
    | Some t ->
        [
          (["dal_parametric"; "attestation_threshold_rows"], `Int t);
          (["dal_parametric"; "attestation_threshold_cols"], `Int t);
        ]
  in
  let blocks_per_cycle_param =
    match blocks_per_cycle with
    | None -> []
    | Some n ->
        (* Shorten cycles so a stake change activates within a short test (the
           cross-cycle assignment tests). [cycles_per_voting_period] must stay
           consistent. *)
        [(["blocks_per_cycle"], `Int n); (["cycles_per_voting_period"], `Int 1)]
  in
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Either.right (protocol, None))
      ([
         (["dal_parametric"; "feature_enable"], `Bool true);
         (* Use the small shownet square (n = 32, so m = m' = 64): the ZODA DAL
            node builds its cryptobox from these on-chain parameters, and the
            dissemination tests below assume a 64-row/64-column square. The
            proto_alpha default slot is mainnet-scale; pin it small here so the
            tests stay fast and their line counts (128) hold. *)
         (["dal_parametric"; "slot_size"], `Int slot_size);
         (["dal_parametric"; "page_size"], `Int 15);
         (* The node subscribes to its line topics on {e every} slot (step 9-c),
            so pin a small slot count (default is mainnet-scale, 160) to keep the
            gossip topic set manageable while still exercising several slots —
            see {!test_serves_multiple_slots}. *)
         (["dal_parametric"; "number_of_slots"], `Int 4);
       ]
      @ coverage_param @ threshold_param @ blocks_per_cycle_param
      @ sc_rollup_params)
  in
  Client.init_with_protocol `Client ~protocol ~parameter_file ?timestamp ()

(* Whether the current head carries an applied [dal_publish_commitment] manager
   operation. *)
let has_applied_publish_in_block node =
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
  Lwt.return (List.exists is_applied_publish manager_ops)

(* The baked block must contain a [dal_publish_commitment] manager operation with
   an [applied] result. *)
let check_applied_publish_in_block node =
  let open Lwt.Syntax in
  let* found = has_applied_publish_in_block node in
  if not found then
    Test.fail
      "Expected an applied [dal_publish_commitment] operation in the baked \
       block." ;
  Lwt.return_unit

(* Bake up to [attempts] blocks, stopping as soon as one carries an applied
   [dal_publish_commitment]. A producer node injects one publish per finalized
   level, but the exact block that first includes one depends on how many blocks
   were baked during set-up (e.g. funding + revealing a fresh source), so a caller
   with a variable-length prologue cannot check a fixed block offset. *)
let rec bake_until_publish_applied client node ~attempts =
  let open Lwt.Syntax in
  let* () = Client.bake_for_and_wait client in
  let* found = has_applied_publish_in_block node in
  if found then Lwt.return_unit
  else if attempts <= 1 then
    Test.fail
      "Expected an applied [dal_publish_commitment] operation within the baked \
       blocks."
  else bake_until_publish_applied client node ~attempts:(attempts - 1)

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
  (* The gossipsub-introspection RPCs are served: A's
     [GET /p2p/gossipsub/connections] lists the freshly formed connection. This
     is race-free — [connected] waited on the worker's [new_connection.v0] event,
     emitted once the worker records the peer, i.e. after [state.connections] is
     updated. *)
  let* connections = Zodal_node.get_gossipsub_connections dal_a in
  Check.(
    (List.length connections > 0)
      int
      ~error_msg:
        "expected node A to report at least one gossipsub connection over \
         /p2p/gossipsub/connections, got %L") ;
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

(* Same as {!test_node_publishes_commitment}, but the producer's publisher key is
   a tz5 (ML-DSA) key — the regression test for the split-signature forging path.
   An ML-DSA signature is 2420 bytes, far larger than the 64-byte trailing slot a
   naive append fills; proto_alpha stores such signatures split (a
   [signature_prefix] element in the contents list plus a 64-byte suffix — see
   [Operation_repr]'s [protocol_data_binary_encoding]). A publisher that just
   appended the whole signature (as the old node did) produced bytes the protocol
   could not decode, so every injection was rejected with "Operation parsing error
   in prevalidation". That failure is invisible to the tz1 test above (a tz1
   signature is exactly 64 bytes, so append happens to match), which is why the
   parameter here is a large post-quantum key. *)
let test_node_publishes_commitment_tz5 protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  (* A fresh tz5 (ML-DSA) account, funded and revealed so it can be the manager
     source of the publish operation: the publish op carries no reveal, so the
     source's public key must already be on chain. Revealing also goes through
     [octez-client]'s own (protocol-linked) signing path, independent of the node
     path under test. *)
  let* tz5 = Client.gen_and_show_keys ~sig_alg:"mldsa44" client in
  let* () =
    Client.transfer
      ~giver:Constant.bootstrap1.alias
      ~receiver:tz5.alias
      ~amount:(Tez.of_int 1000)
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for_and_wait client in
  let*! () = Client.reveal ~fee:Tez.one ~src:tz5.alias client in
  let* () = Client.bake_for_and_wait client in
  let secret_key =
    Account.require_unencrypted_secret_key ~__LOC__ tz5.secret_key
  in
  let dal_node =
    Zodal_node.create_from_l1_node
      node
      ~publish_slots_regularly:(1, 0, secret_key)
  in
  (* Race the publish success against a publication failure, so a rejected
     operation fails the test fast rather than timing out. *)
  let published = wait_for_publish_or_fail dal_node in
  let* () = Zodal_node.run dal_node in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  (* Injection succeeded (no parse error) — the crux of this regression test. *)
  let* _slot_index, _op_hash = published in
  (* Confirm the tz5-signed operation is also accepted and applied on-chain. *)
  let* () = bake_until_publish_applied client node ~attempts:6 in
  Zodal_node.terminate dal_node

(* End-to-end step 6: producer node A encodes and publishes a slot; once the
   publication is finalized on L1, A broadcasts the slot's proof vectors, which
   subscriber node B — connected to A and joined to the same topic — receives. *)
let test_publish_disseminates_proof_vectors protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node ~operators:[0] in
  let* () = Zodal_node.run dal_a in
  (* Stage the slot through the [POST /slots] RPC; it is cached for
     dissemination and returns the bundle to publish on L1. *)
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~observers:[0]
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
  let dal_a = Zodal_node.create_from_l1_node node ~operators:[0] in
  let* () = Zodal_node.run dal_a in
  (* Stage the slot through the [POST /slots] RPC (cached for dissemination). *)
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~observers:[0]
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

(* The line store is bounded, but the {e pruning} floor is decoupled from — and
   far older than — the {e validation} floor, and this test pins that separation
   (see {!Window.line_retention}). Two independent slacks, mirroring the KZG node:

   - validation: a line stays gossip-acceptable (and its bundle cached) for
     [attestation_lag + Window.validation_slack] levels; older ones are dropped
     as [`Outdated] and their in-memory bundle GC'd;
   - pruning: the on-disk line store is only pruned below
     [finalized_level - Window.line_retention] (~150 levels).

   Because pruning trails validation by ~150 levels, on-disk GC never targets a
   slot the gossip layer still accepts, so it can never race a concurrent line
   write (the [rmdir]-vs-[save] crash this decoupling closes). Producer A
   publishes a slot and subscriber B stores its 128 lines; we then bake {e past
   the validation floor but well short of the line-retention floor} and check B
   {e still holds} the slot (pre-fix it was pruned here, at the validation
   floor); finally we bake past [line_retention] and observe B prune it and empty
   its store — proving the daemon survives the whole window and prunes without
   crashing (a crashed node emits no [lines_pruned]). *)
let test_prune_old_lines protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let* proto_params =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let attestation_lag =
    JSON.(proto_params |-> "dal_parametric" |-> "attestation_lag" |> as_int)
  in
  (* Mirror of {!Window} (a tezt cannot read the node's constants): the two
     independent slacks under test. *)
  let bundle_retention =
    attestation_lag + 4
    (* Window.validation_slack *)
  in
  let line_retention =
    max bundle_retention 150
    (* shard_retention_period *)
  in
  let dal_a = Zodal_node.create_from_l1_node node ~operators:[0] in
  let* () = Zodal_node.run dal_a in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~observers:[0]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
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
  (* Bake the publish block (which carries the operation, so it fixes the slot's
     published level) and two more so it becomes finalized (head-2). *)
  let* () = Client.bake_for_and_wait client in
  let* published_level = Client.level client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* (_ : int) = all_stored in
  (* B now holds exactly one slot directory: the slot it just received. *)
  let lines_dir = Filename.concat (Zodal_node.data_dir dal_b) "lines" in
  let slot_dir_count () =
    if Sys.file_exists lines_dir then Array.length (Sys.readdir lines_dir)
    else 0
  in
  Check.((slot_dir_count () = 1) int)
    ~error_msg:"expected B to hold %R stored slot dir, got %L" ;
  (* Bake past the validation floor but well short of the line-retention floor:
     [published_level + bundle_retention + 5] finalizes at
     [published_level + bundle_retention + 3], so the slot is below the in-memory
     bundle floor yet ~[line_retention] levels above the prune floor. Pre-fix
     (prune floor = bundle floor) B would prune here; post-fix it retains. *)
  let* () =
    Client.bake_until_level
      ~target_level:(published_level + bundle_retention + 5)
      client
  in
  (* Give B a moment to process those heads (and run its per-head GC). *)
  let* () = Lwt_unix.sleep 1. in
  Check.((slot_dir_count () = 1) int)
    ~error_msg:
      "expected B to STILL hold %R slot dir past the validation floor (pruning \
       must trail by line_retention), got %L" ;
  (* Now bake past the line-retention floor. The slot published at
     [published_level] is pruned once [finalized_level - line_retention >
     published_level], i.e. head [> published_level + line_retention + 2]; target
     a few levels beyond for margin. Wait for the prune event — its arrival also
     proves B processed the whole window without crashing. *)
  let pruned = Zodal_node.wait_for_lines_pruned dal_b in
  let* () =
    Client.bake_until_level
      ~target_level:(published_level + line_retention + 6)
      client
  in
  let* pruned_count, _floor = pruned in
  Log.info "Subscriber B pruned %d slot dir(s) from its line store" pruned_count ;
  Check.((pruned_count >= 1) int)
    ~error_msg:"expected B to prune at least %R slot dir, got %L" ;
  (* The only stored slot fell below the line-retention floor, so the store is
     now empty. *)
  Check.((slot_dir_count () = 0) int)
    ~error_msg:"expected B's line store to be empty after pruning, got %L dirs" ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* Steps 14-15, Gap 4 — the in-memory {!Slot_cache} of produced slots is bounded.
   A producer's prover handle for a slot is kept only for a retention window
   ([Window.slot_cache_retention]) and evicted afterwards, rather than growing one
   square per produced slot for the node's whole lifetime.

   Producer A encodes and publishes a slot; A observes it on L1 (which stamps the
   cached handle with its published level) and can serve its pages while the handle
   is cached. We then bake past the retention floor and assert A emits a
   [slot_cache_gc] eviction for that slot — the handle is dropped, so memory is
   bounded. (Past this floor the slot's lines are pruned too, so the slot is simply
   out of the serving window — the same window the layer-(b) cells use.) Modelled
   on {!test_prune_old_lines}, which does the same for the on-disk line store. *)
let test_prune_old_slot_cache protocol =
  let open Lwt.Syntax in
  let slot_size = 3840 in
  let page_size = 15 in
  let* node, client = init_layer1_with_dal ~slot_size protocol in
  let* proto_params =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let attestation_lag =
    JSON.(proto_params |-> "dal_parametric" |-> "attestation_lag" |> as_int)
  in
  (* Mirror of {!Window.slot_cache_retention} (a tezt cannot read the node's
     constants): the short hot-cache window [bundle_retention = attestation_lag +
     validation_slack]. Serving a slot past this re-encodes it from the on-disk
     payload store, so the RAM handle is dropped here regardless. *)
  let slot_cache_retention = attestation_lag + 4 in
  let dal_a = Zodal_node.create_from_l1_node node ~observers:[0] in
  let* () = Zodal_node.run dal_a in
  let slot_content =
    String.init slot_size (fun i -> Char.chr (((i * 7) + 13) land 0xff))
  in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 slot_content
  in
  (* A broadcasts the lines right after it processes the finalized publish block —
     the same point at which it stamps the cached handle with the published level,
     so once [broadcast] resolves the handle is both cached and stampable/evictable. *)
  let broadcast = Zodal_node.wait_for_broadcast_lines dal_a in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* published_level = Client.level client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* _nb_lines = broadcast in
  (* While the handle is cached (well within the retention window), A serves the
     slot's pages from it — so there is a real handle to evict below. *)
  let* pages =
    Zodal_node.get_slot_pages
      dal_a
      ~published_level:(Int32.of_int published_level)
      ~slot_index:0
  in
  Check.(
    (List.length pages = slot_size / page_size)
      int
      ~error_msg:"expected A to serve %R pages from the cached handle, got %L") ;
  (* Register the eviction waiter before baking past the retention floor. *)
  let evicted = Zodal_node.wait_for_slot_cache_gc dal_a in
  let* () =
    Client.bake_until_level
      ~target_level:(published_level + slot_cache_retention + 6)
      client
  in
  let* count, _floor = evicted in
  Log.info "producer A evicted %d cached slot handle(s) from memory" count ;
  Check.((count >= 1) int)
    ~error_msg:"expected A to evict at least %R cached slot handle, got %L" ;
  Zodal_node.terminate dal_a

(* End-to-end Seam 1 (dal-pq-notes/attestation-interface.md): subscriber B
   receives all 128 lines of a published slot over gossip, and its streaming
   [GET /profiles/<pkh>/monitor/attestable_slots] RPC then reports an
   [Attestable_slot {row = true; col = true}] for that slot — the node can vouch
   for both ZODA dimensions.

   Presence-based: a delegate vouches a dimension iff the node holds every line
   that delegate is {e accountable} for on it ({!Attestable.dimension_vouched}).
   Producer A is an [observer] of slot 0 (holds and disseminates the whole square);
   B is an [attester] for {e all five} bootstrap delegates, so it subscribes to the
   union of their assignments — which at any [dal_topic_coverage] covers the full
   slot (every topic index is held by some delegate), so B stores all 128 lines.
   The verdict streamed for [bootstrap1] is then {row = true; col = true}: B holds
   [bootstrap1]'s assignment (a subset of that union) in full. B must attest for all
   the delegates rather than [bootstrap1] alone because at the default
   [dal_topic_coverage = 4] a single delegate is assigned only a strict subset of
   the topics (~52 of 64), so a lone-delegate node would never receive all 128
   lines (the [wait_for_stored_lines ~count:128] below would hang). The node
   re-evaluates recently published slots on each head, so the positive vouch
   arrives a few levels after the publication finalizes, once B has its lines. *)
let test_monitor_attestable_slots protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a =
    Zodal_node.create_from_l1_node
      node
      ~observers:[0]
        (* Metrics on the producer too, to observe the #2 dissemination hold and
           the broadcast-lines counter after A disseminates the staged slot. *)
      ~metrics_addr:
        (Format.sprintf "%s:%d" Constant.default_host (Port.fresh ()))
  in
  let* () = Zodal_node.run dal_a in
  (* Stage the slot through the [POST /slots] RPC (cached for dissemination). *)
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let bootstrap_pkhs =
    List.map
      (fun (a : Account.key) -> a.public_key_hash)
      [
        Constant.bootstrap1;
        Constant.bootstrap2;
        Constant.bootstrap3;
        Constant.bootstrap4;
        Constant.bootstrap5;
      ]
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~attesters:bootstrap_pkhs
        (* Enable the Prometheus metrics server so the verdict-latency histograms
           are observable once B reaches its positive vouch (asserted below). *)
      ~metrics_addr:
        (Format.sprintf "%s:%d" Constant.default_host (Port.fresh ()))
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* Register the storage waiter before B starts so no event is missed. *)
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  (* Subscribe to B's attestable-slots stream for the served delegate now its RPC
     server is up, before the publication finalizes, so the event is not missed. *)
  let monitor =
    Zodal_node.monitor_attestable_slots
      dal_b
      ~pkh:Constant.bootstrap1.public_key_hash
  in
  let* () = connected in
  (* Advance a few heads so the attester reads its assignment from L1 and joins
     its line topics, and the mesh grafts, before anything is broadcast. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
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
  (* Metric #1: B having vouched both dimensions means the proximity test reached
     full candidate coverage on each, so the coverage-latency histograms must each
     carry at least one observation. Scraping proves the metrics server is up and
     that the verdict-path hook fired (an empty histogram here would mean the
     server serves but the hook never ran). *)
  let* metrics = Zodal_node.fetch_metrics dal_b in
  let count name =
    match Zodal_node.get_metric_value metrics ~name with
    | Some v -> v
    | None ->
        Test.fail
          "metric %s absent from B's /metrics exposition:@.%s"
          name
          metrics
  in
  let row_count =
    count "dal_node_proximity_coverage_row_latency_seconds_count"
  in
  let col_count =
    count "dal_node_proximity_coverage_col_latency_seconds_count"
  in
  Check.((row_count >= 1.) float)
    ~error_msg:"expected the row coverage-latency histogram count >= %R, got %L" ;
  Check.((col_count >= 1.) float)
    ~error_msg:"expected the col coverage-latency histogram count >= %R, got %L" ;
  Log.info
    "B's /metrics reports row/col coverage-latency histogram counts of %g/%g"
    row_count
    col_count ;
  (* #4 gossipsub introspection: B meshed with A and received the slot's 128
     lines, so the [dal_gs_*] collectors must be populated from the worker.
     count_topics / count_received_valid_messages are robust unlabelled signals
     that the pre-collect callback ran and read real worker stats; the per-topic
     mesh-degree family (the note's x4 signal) must also be exposed. *)
  Check.((count "dal_gs_count_topics" >= 1.) float)
    ~error_msg:"expected the node to have joined >= %R gossip topics, got %L" ;
  Check.((count "dal_gs_count_received_valid_messages" >= 1.) float)
    ~error_msg:"expected >= %R valid gossip messages received, got %L" ;
  (* Require a populated sample line ("dal_gs_count_peers_per_topic{...} <degree>"),
     not just the always-present "# HELP/# TYPE" header: B is grafted to A on the
     line topics, so its mesh degree there is >= 1. This actually verifies the
     mesh-degree collector read a non-empty mesh (the note's x4 signal). *)
  let mesh_degree_populated =
    String.split_on_char '\n' metrics
    |> List.exists (fun line ->
           String.starts_with ~prefix:"dal_gs_count_peers_per_topic{" line
           &&
           match List.rev (String.split_on_char ' ' line) with
           | value :: _ -> (
               match float_of_string_opt value with
               | Some v -> v >= 1.
               | None -> false)
           | [] -> false)
  in
  if not mesh_degree_populated then
    Test.fail
      "no populated per-topic mesh-degree sample \
       (dal_gs_count_peers_per_topic{...}) in B's /metrics exposition" ;
  (* #3 propagation: B received (stored) all 128 lines over gossip, so the
     stored-lines counter must have advanced accordingly. *)
  Check.((count "dal_node_number_of_stored_lines" >= 128.) float)
    ~error_msg:"expected >= %R lines counted as stored, got %L" ;
  (* #2 dissemination: A staged the slot and, once its publication finalized,
     broadcast all 128 lines — so A's producer metrics must show the broadcast
     count and at least one dissemination-hold observation. *)
  let* a_metrics = Zodal_node.fetch_metrics dal_a in
  let a_count name =
    match Zodal_node.get_metric_value a_metrics ~name with
    | Some v -> v
    | None ->
        Test.fail
          "metric %s absent from A's /metrics exposition:@.%s"
          name
          a_metrics
  in
  Check.((a_count "dal_node_number_of_broadcast_lines" >= 128.) float)
    ~error_msg:"expected A to have broadcast >= %R lines, got %L" ;
  Check.((a_count "dal_node_slot_dissemination_hold_seconds_count" >= 1.) float)
    ~error_msg:
      "expected >= %R dissemination-hold observation on the producer, got %L" ;
  Zodal_node.stop_attestable_monitor monitor ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* End-to-end (HLP step 10): a baker driven by a ZODA DAL node attests a
   published slot on both dimensions, and the protocol marks the slot available.

   Producer A posts and disseminates the slot; subscriber B receives all 128
   lines, so its [monitor/attestable_slots] vouches {row = true; col = true}.
   We then bake with [octez-client bake --dal-node B] (the dal.ml pattern, no
   baker daemon): each bake's DAL worker subscribes to B, is backfilled with the
   current verdict, and sets both the row and the column bit (Track C). The
   protocol tally is a *stake-weighted sum* (availability-accounting.md): a
   dimension clears once its attesters carry >= [attestation_threshold]% of the
   committee stake. Baking with [~keys:[]] (all delegates, round 0) has every
   bootstrap attest with DAL content from B, so the whole committee stake vouches
   the slot and clears the default 80% threshold (design §3). *)
let test_attest_to_available protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  let dal_a = Zodal_node.create_from_l1_node node ~observers:[0] in
  let* () = Zodal_node.run dal_a in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  (* B is the baker's DAL node: an attester for every bootstrap delegate, so
     whichever delegate bakes, its per-pkh verdict is available. B subscribes to
     the union of all five delegates' topic assignments, which covers the full
     slot (every topic index is held by some delegate). *)
  let bootstrap_pkhs =
    List.map
      (fun (a : Account.key) -> a.public_key_hash)
      [
        Constant.bootstrap1;
        Constant.bootstrap2;
        Constant.bootstrap3;
        Constant.bootstrap4;
        Constant.bootstrap5;
      ]
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~attesters:bootstrap_pkhs
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* Register the storage waiter before B starts so no event is missed. *)
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  (* Advance a few heads so the attester reads its assignment and joins its line
     topics, then let the mesh graft, before the slot is published/broadcast. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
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
      (* [~keys:[]] bakes with ALL delegates (round 0), so every bootstrap's
         attestation is included and carries DAL content from [dal_b]: the whole
         committee stake vouches slot 0, clearing the 80% stake threshold. Baking
         with a single delegate would muster only its ~20% share. *)
      let* () = Client.bake_for_and_wait client ~keys:[] ~dal_node_endpoint in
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

(* End-to-end step 9-c (dal-pq-notes/step-9a-topic-assignment.md + step-9b +
   attestation-interface.md): a node serving a delegate as a DAL attester
   ([--attester <pkh>]) subscribes to {e exactly} that delegate's
   protocol-assigned line topics [T_A] — not the fixed full slot.

   We make [T_A] a strict subset by lowering the coverage factor [k] to 4: each
   of the (equal-stake) bootstrap delegates then has stake fraction below the
   [1/k = 25%] saturation point, so it is assigned [ceil(k · frac · 64) < 64]
   topics rather than all 64. The producer A broadcasts all 128 lines, but the
   attester node B — joined only to its delegate's [2 · |T_A|] line topics
   (a row and a column per assigned index) — stores exactly those and {e not}
   the full slot, proving the subscription is committee-driven. *)
let test_committee_driven_subscription protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal ~dal_topic_coverage:4 protocol in
  let attester = Constant.bootstrap1.public_key_hash in
  (* The delegate's per-cycle line-topic assignment, read from L1 — the same
     [topic_assignment] the node consumes. *)
  let* assignment_json =
    Node.RPC.call node
    @@ RPC.get_chain_block_context_dal_topic_assignment ~delegates:[attester] ()
  in
  let topics =
    match JSON.as_list assignment_json with
    | [entry] -> JSON.(entry |-> "topics" |> as_list |> List.map as_int)
    | entries ->
        Test.fail
          "expected one topic_assignment entry for %s, got %d"
          attester
          (List.length entries)
  in
  let nb_topics = List.length topics in
  Log.info "Attester %s is assigned %d of the 64 line topics" attester nb_topics ;
  (* The test is only meaningful if the assignment is a strict subset of all 64
     topics (else committee-driven subscription would coincide with the full
     one). With k = 4 and equal-stake bootstraps this holds. *)
  Check.((nb_topics > 0) int)
    ~error_msg:"expected a non-empty assignment, got %L topics" ;
  Check.((nb_topics < 64) int)
    ~error_msg:
      "expected the assignment (%L topics) to be a strict subset of the 64 \
       topics — lower dal_topic_coverage" ;
  let dal_a = Zodal_node.create_from_l1_node node in
  let* () = Zodal_node.run dal_a in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 "hello zoda"
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~attesters:[attester]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* B subscribes to both the row and the column line topic of each assigned
     index, so it should store exactly [2 · |T_A|] lines — and never all 128. *)
  let expected_lines = 2 * nb_topics in
  let assigned_stored =
    Zodal_node.wait_for_stored_lines dal_b ~count:expected_lines
  in
  let full_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  (* Record the physical line indices B stores, to cross-check the node's local π
     against the protocol's line_assignment below. *)
  let stored = Zodal_node.collect_stored_lines dal_b in
  let* () = Zodal_node.run dal_b in
  (* Subscribe to the served delegate's attestable-slots stream to exercise the
     attester-mode, committee-level-aligned verdict (asserted at the end). *)
  let monitor = Zodal_node.monitor_attestable_slots dal_b ~pkh:attester in
  let* () = connected in
  (* Advance heads so B processes them, reads its assignment from L1, joins its
     line topics, and the gossip mesh grafts — all before the broadcast (an
     attester node only joins once it has seen a head, unlike the
     full-subscription nodes). Nothing is broadcast yet: the slot is only cached
     in A, published below. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Lwt_unix.sleep 2. in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  (* Bake the publish block and two more so it finalizes (head-2) and A
     broadcasts the slot's lines. *)
  let* () = Client.bake_for_and_wait client in
  let* published_level = Client.level client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* count = assigned_stored in
  Log.info
    "Attester node B stored %d lines (= 2 * %d assigned topics)"
    count
    nb_topics ;
  Check.((count = expected_lines) int)
    ~error_msg:"expected B to store %R assigned lines, got %L" ;
  (* The subscription is restricted: B must {e not} go on to store the full 128
     lines. Give the broadcast ample time to deliver any extra lines; the 128
     waiter must time out. *)
  let* overshot =
    Lwt.pick
      [
        (let* (_ : int) = full_stored in
         Lwt.return_true);
        (let* () = Lwt_unix.sleep 5. in
         Lwt.return_false);
      ]
  in
  if overshot then
    Test.fail
      "attester node B stored all 128 lines: its subscription was not \
       restricted to its %d assigned topics"
      nb_topics ;
  (* Cross-check the node's local π against the protocol's: the physical line
     indices B stored must equal the protocol's [line_assignment] for the served
     delegate (= {π(t) : t ∈ T_A}), on both dimensions. This guards the
     determinism of the node's π replica (step 9-b) against the protocol. *)
  let* line_json =
    Node.RPC.call node
    @@ RPC.get_chain_block_context_dal_line_assignment
         ~slot_index:0
         ~level:published_level
         ~delegates:[attester]
         ()
  in
  let protocol_lines =
    match JSON.as_list line_json with
    | [entry] ->
        JSON.(entry |-> "topics" |> as_list |> List.map as_int)
        |> List.sort_uniq Int.compare
    | entries ->
        Test.fail
          "expected one line_assignment entry for %s, got %d"
          attester
          (List.length entries)
  in
  let stored_of kind =
    List.filter_map
      (fun (k, i) -> if String.equal k kind then Some i else None)
      !stored
    |> List.sort_uniq Int.compare
  in
  Check.((stored_of "row" = protocol_lines) (list int))
    ~error_msg:
      "stored row line indices %L disagree with the protocol line_assignment \
       %R: the node's π does not match the protocol's" ;
  Check.((stored_of "col" = protocol_lines) (list int))
    ~error_msg:
      "stored col line indices %L disagree with the protocol line_assignment %R" ;
  Log.info
    "Node π matches the protocol line_assignment (%d physical lines per \
     dimension)"
    (List.length protocol_lines) ;
  (* Attester-mode verdict (committee-level aligned, step 9-c): the verdict for a
     slot published at [L] counts the assignment at [L + attestation_lag - 1], so
     it is only emitted once that committee level is on-chain. Bake a few more
     heads to reach it, then assert B's monitor vouches {row = true; col = true}
     for the served delegate on slot 0 — it holds all its assigned lines. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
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
      "no committee-aligned [Attestable_slot {row = true; col = true}] arrived \
       for the served delegate within 60s"
  in
  let* () = Lwt.pick [matched; timeout] in
  Log.info
    "Attester %s monitor reports slot 0 attestable {row = true; col = true} \
     (committee-level aligned)"
    attester ;
  Zodal_node.stop_attestable_monitor monitor ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* End-to-end (HLP step 9-c, multi-slot): a node subscribes to its line topics on
   {e every} slot index, not just slot 0. Producer A publishes a slot on a
   non-zero index; subscriber B receives and stores all 128 of that slot's lines
   — which it can only do by being subscribed to that slot's topics. With the
   former slot-0-only subscription B would receive nothing and the storage waiter
   would time out. *)
let test_serves_multiple_slots protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal protocol in
  (* A non-zero slot index, within the pinned [number_of_slots = 4]. *)
  let slot_index = 3 in
  let dal_a = Zodal_node.create_from_l1_node node ~operators:[slot_index] in
  let* () = Zodal_node.run dal_a in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index "hello zoda"
  in
  (* B is an observer of every slot index, so it serves the non-zero slot too. *)
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~observers:[0; 1; 2; 3]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  (* Only slot [slot_index] is published, so the 128 stored lines are exactly its
     rows and columns — evidence B subscribed to that (non-zero) slot. *)
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  (* Let the mesh graft on every line topic before the single-shot broadcast. *)
  let* () = Lwt_unix.sleep 2. in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* count = all_stored in
  Log.info "Subscriber B stored %d lines of slot %d" count slot_index ;
  Check.((count = 128) int)
    ~error_msg:"expected B to store %R lines of the non-zero slot, got %L" ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* The delegate's ZODA virtual topic assignment [T_A] at the chain head, as
   integer indices (empty if the delegate is not in the committee). *)
let topic_indices ?level node ~delegate =
  let open Lwt.Syntax in
  let* json =
    Node.RPC.call node
    @@ RPC.get_chain_block_context_dal_topic_assignment
         ?level
         ~delegates:[delegate]
         ()
  in
  match JSON.as_list json with
  | [] -> return []
  | entry :: _ ->
      return
        JSON.(
          entry |-> "topics" |> as_list |> List.map as_int
          |> List.sort_uniq compare)

(* End-to-end (HLP step 9-a/9-c, cross-cycle): the committee's per-cycle topic
   assignment [T_A] tracks stake, so it changes across a cycle boundary when the
   stake distribution changes. This is exactly the divergence the node's
   committee-level verdict alignment accounts for (the verdict for a slot counts
   the assignment at [published_level + attestation_lag - 1], not the current
   head's cycle). We pin short cycles ([blocks_per_cycle = 16]) and a low
   coverage factor ([k = 4], so delegates sit below the [1/k] saturation cap and
   [T_A] varies with the stake fraction), apply a stake change, and check the
   tracked delegate's [T_A] differs between cycle 0 and a cycle past the change's
   activation ([consensus_rights_delay] later). Three variants exercise the kinds
   of change. *)
let test_cross_cycle_assignment variant protocol =
  let open Lwt.Syntax in
  let open Runnable.Syntax in
  let* node, client =
    init_layer1_with_dal ~dal_topic_coverage:4 ~blocks_per_cycle:16 protocol
  in
  let* proto_params =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let consensus_rights_delay =
    JSON.(proto_params |-> "consensus_rights_delay" |> as_int)
  in
  (* Apply the stake change and return the delegate whose assignment we track. *)
  let* tracked =
    match variant with
    | `Add_baker ->
        (* Fund, reveal, register and stake a fresh delegate; track it (its
           [T_A] goes from empty to non-empty once it joins the committee). *)
        let* newacc = Client.gen_and_show_keys client in
        let* balance =
          Client.get_balance_for ~account:Constant.bootstrap2.alias client
        in
        let amount = Tez.(balance /! 2L) in
        let* () =
          Client.transfer
            ~giver:Constant.bootstrap2.alias
            ~receiver:newacc.alias
            ~amount
            ~burn_cap:Tez.one
            client
        in
        let* () = Client.bake_for_and_wait client in
        let*! () = Client.reveal ~fee:Tez.one ~src:newacc.alias client in
        let* () = Client.bake_for_and_wait client in
        let* () = Client.register_key newacc.alias client in
        let* () = Client.bake_for_and_wait client in
        let* () = Client.stake ~staker:newacc.alias Tez.(amount /! 2L) client in
        let* () = Client.bake_for_and_wait client in
        return newacc.public_key_hash
    | `Large_transfer ->
        (* Move most of bootstrap1's balance to bootstrap2, changing both
           delegates' baking power; track bootstrap1 (its [T_A] shrinks). *)
        let* balance =
          Client.get_balance_for ~account:Constant.bootstrap1.alias client
        in
        let amount = Tez.(balance - of_int 100_000) in
        let* () =
          Client.transfer
            ~giver:Constant.bootstrap1.alias
            ~receiver:Constant.bootstrap2.alias
            ~amount
            ~burn_cap:Tez.one
            client
        in
        let* () = Client.bake_for_and_wait client in
        return Constant.bootstrap1.public_key_hash
    | `Remove_baker ->
        (* Make bootstrap5 stop being a baker: unstake its frozen stake and drain
           its spendable balance below [minimal_stake] (6000 tez), so its baking
           power drops out of the selected stake distribution. Track it: its
           [T_A] goes to empty. *)
        let* staked =
          Node.RPC.call node
          @@ RPC.get_chain_block_context_contract_staked_balance
               Constant.bootstrap5.public_key_hash
        in
        let* () =
          Client.unstake
            (Tez.of_mutez_int staked)
            ~staker:Constant.bootstrap5.alias
            client
        in
        let* () = Client.bake_for_and_wait client in
        let* balance =
          Client.get_balance_for ~account:Constant.bootstrap5.alias client
        in
        let* () =
          Client.transfer
            ~giver:Constant.bootstrap5.alias
            ~receiver:Constant.bootstrap1.alias
            ~amount:Tez.(balance - of_int 1_000)
            ~burn_cap:Tez.one
            client
        in
        let* () = Client.bake_for_and_wait client in
        return Constant.bootstrap5.public_key_hash
  in
  (* The change is applied in cycle 0 but only activates [consensus_rights_delay]
     cycles later, so [t_early] (cycle 0) still reflects the genesis stake. *)
  let* t_early = topic_indices node ~delegate:tracked in
  let target_cycle = consensus_rights_delay + 2 in
  let* () = Client.bake_until_cycle ~target_cycle client in
  let* t_late = topic_indices node ~delegate:tracked in
  Log.info
    "tracked delegate T_A: %d topics early (cycle 0), %d topics late (cycle %d)"
    (List.length t_early)
    (List.length t_late)
    target_cycle ;
  if List.equal Int.equal t_early t_late then
    Test.fail
      "the topic assignment did not change across the cycle boundary after the \
       stake change (%d topics, unchanged): the committee is not tracking the \
       stake change"
      (List.length t_early) ;
  unit

(* End-to-end (HLP step 9-c, cross-cycle pre-subscription): an attester node
   joins its delegate's line topics for a cycle {e before} that cycle starts, so
   it is already subscribed when a slot published in the last [attestation_lag]
   levels of the previous cycle (attested under this cycle's committee) is
   disseminated. We serve a freshly-added baker: its assignment is empty until it
   joins the committee at level [(1 + consensus_rights_delay) * blocks_per_cycle
   + 1]. With the lookahead band the node joins that baker's topics {e before}
   that level; without it, only at/after it. *)
let test_pre_subscription_across_cycle protocol =
  let open Lwt.Syntax in
  let open Runnable.Syntax in
  let* node, client =
    init_layer1_with_dal ~dal_topic_coverage:4 ~blocks_per_cycle:16 protocol
  in
  let* proto_params =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let consensus_rights_delay =
    JSON.(proto_params |-> "consensus_rights_delay" |> as_int)
  in
  let blocks_per_cycle = JSON.(proto_params |-> "blocks_per_cycle" |> as_int) in
  let first_level_in_committee =
    ((1 + consensus_rights_delay) * blocks_per_cycle) + 1
  in
  (* Fund, reveal, register and stake a fresh delegate. *)
  let* newacc = Client.gen_and_show_keys client in
  let* balance =
    Client.get_balance_for ~account:Constant.bootstrap2.alias client
  in
  let amount = Tez.(balance /! 2L) in
  let* () =
    Client.transfer
      ~giver:Constant.bootstrap2.alias
      ~receiver:newacc.alias
      ~amount
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for_and_wait client in
  let*! () = Client.reveal ~fee:Tez.one ~src:newacc.alias client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.register_key newacc.alias client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.stake ~staker:newacc.alias Tez.(amount /! 2L) client in
  let* () = Client.bake_for_and_wait client in
  (* Serve the new baker and record its subscription changes. *)
  let dal =
    Zodal_node.create_from_l1_node node ~attesters:[newacc.public_key_hash]
  in
  let updates = Zodal_node.collect_subscription_updates dal in
  let* () = Zodal_node.run dal in
  (* Bake a couple of levels past the new baker's first committee level so the
     node has processed the pre-boundary heads (its lookahead reaches into that
     cycle [attestation_lag] levels early). *)
  let* () =
    Client.bake_until_level ~target_level:(first_level_in_committee + 3) client
  in
  (* The new baker's assignment in its first committee cycle. *)
  let* in_committee = topic_indices node ~delegate:newacc.public_key_hash in
  let size = List.length in_committee in
  Log.info
    "new baker joins the committee at level %d with %d topics"
    first_level_in_committee
    size ;
  Check.((size > 0) int)
    ~error_msg:"expected the new baker to have a non-empty assignment (%L)" ;
  (* The node must have joined those topics BEFORE the baker's first committee
     level — only possible via the cross-cycle lookahead. *)
  let pre_boundary_joins =
    List.filter
      (fun (level, count) -> count >= size && level < first_level_in_committee)
      !updates
  in
  if pre_boundary_joins = [] then
    Test.fail
      "the node never joined the new baker's %d topics before its first \
       committee level %d: cross-cycle pre-subscription did not happen \
       (subscription updates: %s)"
      size
      first_level_in_committee
      (String.concat
         ", "
         (List.map (fun (l, c) -> Format.sprintf "(lvl %d: %d)" l c) !updates)) ;
  Log.info
    "node pre-joined the new baker's %d topics at level %d (< committee level \
     %d): cross-cycle pre-subscription works"
    size
    (fst (List.hd pre_boundary_joins))
    first_level_in_committee ;
  Zodal_node.terminate dal

(* HLP step 9-b / step 10, cross-cycle: a slot's line assignment must be that of
   the committee that ATTESTS it — the committee at the committee level
   [published_level + attestation_lag - 1] — not the publication level's. The two
   diverge for a slot published in the last [attestation_lag - 1] levels of a cycle
   whose committee differs from the next one's. We add a fresh baker that only
   enters the committee at a known cycle boundary, publish a slot at the last level
   of the previous cycle, and check the protocol's [line_assignment] for that baker
   is its committee-cycle assignment (non-empty, same cardinality as its
   committee-level [T_A] since π is a bijection) — never the publication-cycle one
   (empty, the baker is not yet in the committee). This is purely a protocol-RPC
   check; no DAL node is involved. *)
let test_line_assignment_committee_level protocol =
  let open Lwt.Syntax in
  let open Runnable.Syntax in
  let* node, client =
    init_layer1_with_dal ~dal_topic_coverage:4 ~blocks_per_cycle:16 protocol
  in
  let* proto_params =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let consensus_rights_delay =
    JSON.(proto_params |-> "consensus_rights_delay" |> as_int)
  in
  let blocks_per_cycle = JSON.(proto_params |-> "blocks_per_cycle" |> as_int) in
  let attestation_lag =
    JSON.(proto_params |-> "dal_parametric" |-> "attestation_lag" |> as_int)
  in
  let first_level_in_committee =
    ((1 + consensus_rights_delay) * blocks_per_cycle) + 1
  in
  (* Slot published at the last level of the cycle before the new baker joins; its
     committee level is [attestation_lag - 1] levels later, inside the join cycle. *)
  let published_level = first_level_in_committee - 1 in
  let committee_level = published_level + attestation_lag - 1 in
  (* Fund, reveal, register and stake a fresh delegate (enters the committee at
     [first_level_in_committee]). *)
  let* newacc = Client.gen_and_show_keys client in
  let* balance =
    Client.get_balance_for ~account:Constant.bootstrap2.alias client
  in
  let amount = Tez.(balance /! 2L) in
  let* () =
    Client.transfer
      ~giver:Constant.bootstrap2.alias
      ~receiver:newacc.alias
      ~amount
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for_and_wait client in
  let*! () = Client.reveal ~fee:Tez.one ~src:newacc.alias client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.register_key newacc.alias client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.stake ~staker:newacc.alias Tez.(amount /! 2L) client in
  let* () = Client.bake_for_and_wait client in
  (* Publish a ZODA slot at exactly [published_level]. *)
  let* publication_commitment =
    Zodal_common.Helpers.compute_publication_commitment
      ~slot_content:"cross-cycle line assignment"
      ()
  in
  let* () =
    Client.bake_until_level ~target_level:(published_level - 1) client
  in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* lvl = Client.level client in
  Check.((lvl = published_level) int)
    ~error_msg:"slot published at level %L, expected %R" ;
  (* Bake until the committee level is on-chain so its committee is resolvable. *)
  let* () =
    Client.bake_until_level ~target_level:(committee_level + 2) client
  in
  (* Precondition: the new baker is in the committee at [committee_level] but not
     at [published_level] — so the two assignments genuinely differ. *)
  let* at_publication =
    topic_indices node ~level:published_level ~delegate:newacc.public_key_hash
  in
  let* at_committee =
    topic_indices node ~level:committee_level ~delegate:newacc.public_key_hash
  in
  Check.((at_publication = []) (list int))
    ~error_msg:
      "precondition: the new baker should have no assignment at the \
       publication cycle, got %L" ;
  Check.((List.length at_committee > 0) int)
    ~error_msg:
      "precondition: the new baker should be in the committee at the committee \
       level, got %L topics" ;
  (* [line_assignment] for the new baker must reflect the committee cycle: a
     non-empty set of the same cardinality as its committee-level [T_A]. With the
     publication-cycle assignment it would be empty. *)
  let* line_json =
    Node.RPC.call node
    @@ RPC.get_chain_block_context_dal_line_assignment
         ~slot_index:0
         ~level:published_level
         ~delegates:[newacc.public_key_hash]
         ()
  in
  let line_count =
    match JSON.as_list line_json with
    | [] -> 0
    | [entry] -> JSON.(entry |-> "topics" |> as_list |> List.length)
    | entries ->
        Test.fail
          "expected at most one line_assignment entry, got %d"
          (List.length entries)
  in
  Check.((line_count = List.length at_committee) int)
    ~error_msg:
      "line_assignment for the freshly-joined baker has %L lines but its \
       committee-level assignment has %R topics: line_assignment was computed \
       for the publication cycle (where the baker is not in the committee) \
       instead of the committee level" ;
  Log.info
    "line_assignment at the cycle boundary uses the committee level (%d lines)"
    line_count ;
  unit

(* Shared setup for the two-small-bakers end-to-end scenarios (HLP step 10,
   multi-baker): two "small" bakers together make a published slot
   protocol-attested while neither can alone. Two drivers build on it — variant A
   ({!test_two_small_bakers_attest}) drives attestation with synchronous
   [octez-client bake --dal-node], variant B
   ({!test_two_small_bakers_attest_with_daemons}) with real [octez-baker] daemons.

   The tally is a stake-weighted sum (availability-accounting.md): a dimension
   clears once its attesters carry >= [attestation_threshold]% of the committee
   stake. The small bakers' stake is sized (low coverage [k = 4] so each stays
   below the [1/k] cap) so that each one's stake alone is below the threshold but
   their combined stake clears it (asserted as a precondition): the availability
   bit appears only because both vouch. *)
type two_small_bakers_env = {
  node : Node.t;
  client : Client.t;
  small_a : Account.key;
  small_b : Account.key;
  consensus_rights_delay : int;
  attestation_lag : int;
  ta_a : int list;  (** [small_a]'s line assignment [T_A] after activation *)
  ta_b : int list;
  union : int;
      (** [|T_A(a) ∪ T_A(b)|] — the distinct line topics the attester stores *)
}

(* Create a fresh delegate funded from [giver], staking a quarter of [giver]'s
   balance — smaller than a bootstrap, but enough to sit in the DAL committee.
   Bakes with [~keys:[]] (all delegates, so round 0): baking for a single fixed
   delegate would, once the small bakers hold rights, be pushed to ever-higher
   rounds whose minimal timestamps sit far in the future, stalling a [Now]-genesis
   run (variant B). *)
let make_small_baker client ~giver =
  let open Lwt.Syntax in
  let open Runnable.Syntax in
  let* acc = Client.gen_and_show_keys client in
  let* giver_balance = Client.get_balance_for ~account:giver client in
  let stake_amount = Tez.(giver_balance /! 4L) in
  let* () =
    Client.transfer
      ~giver
      ~receiver:acc.alias
      ~amount:Tez.(stake_amount + of_int 10_000)
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let*! () = Client.reveal ~fee:Tez.one ~src:acc.alias client in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.register_key acc.alias client in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.stake ~staker:acc.alias stake_amount client in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  return acc

(* Layer 1 + two staked small bakers with active rights + the stake
   precondition. A low coverage factor [k = 4] keeps each delegate below the
   [1/k = 25%] saturation cap, so [T_A] tracks the stake fraction and stays a
   strict subset of all 64 topics. All baking uses [~keys:[]] (round 0) so a
   [Now]-genesis setup does not stall (see {!make_small_baker}). *)
let setup_two_small_baker_env ?timestamp ~blocks_per_cycle protocol =
  let open Lwt.Syntax in
  let k = 4 in
  (* Stake threshold sized to bracket the two small bakers: each carries ~11% of
     the committee stake (see the precondition below), so 16% sits strictly
     between one baker's stake and the two combined. *)
  let* node, client =
    init_layer1_with_dal
      ~dal_topic_coverage:k
      ~attestation_threshold:16
      ~blocks_per_cycle
      ?timestamp
      protocol
  in
  let* proto_params =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let consensus_rights_delay =
    JSON.(proto_params |-> "consensus_rights_delay" |> as_int)
  in
  let attestation_lag =
    JSON.(proto_params |-> "dal_parametric" |-> "attestation_lag" |> as_int)
  in
  let threshold_rows =
    JSON.(
      proto_params |-> "dal_parametric" |-> "attestation_threshold_rows"
      |> as_int)
  in
  (* The test square is 32x32 (slot_size 1024, rate 1/2) => 64 line topics. Below
     the [1/k] cap a delegate is assigned [ceil (k · σ · number_of_topics)] line
     topics, so its committee stake fraction is [σ ≈ |T_A| / (k · number_of_topics)]:
     the topic count is a proxy for the stake the stake-sum tally uses. *)
  let number_of_topics = 64 in
  let topic_capacity = k * number_of_topics in
  (* [σ] of a delegate in per-mille, from its topic count. *)
  let stake_permille topics = topics * 1000 / topic_capacity in
  let threshold_permille = threshold_rows * 10 in
  let* small_a = make_small_baker client ~giver:Constant.bootstrap1.alias in
  let* small_b = make_small_baker client ~giver:Constant.bootstrap2.alias in
  (* The staked rights activate [consensus_rights_delay] cycles later. Advance
     [+3], not [+2]: with a small [blocks_per_cycle] the two [make_small_baker]
     runs can straddle a cycle boundary, so the second baker's stake activates one
     cycle after the first — [+3] guarantees both are in the committee here. *)
  let* () =
    Client.bake_until_cycle
      ~target_cycle:(consensus_rights_delay + 3)
      ~keys:[]
      client
  in
  (* Precondition (stake, via the topic-count proxy): each small baker alone
     carries less than the threshold of the committee stake, but their combined
     stake clears it — so availability appears only because both vouch. *)
  let* ta_a = topic_indices node ~delegate:small_a.public_key_hash in
  let* ta_b = topic_indices node ~delegate:small_b.public_key_hash in
  let union = List.sort_uniq compare (ta_a @ ta_b) |> List.length in
  Log.info
    "stake (per-mille, from topics): σ(a) = %d, σ(b) = %d, σ(a)+σ(b) = %d, \
     threshold = %d; line coverage: |T_A(a)| = %d, |T_A(b)| = %d, union = %d"
    (stake_permille (List.length ta_a))
    (stake_permille (List.length ta_b))
    (stake_permille (List.length ta_a + List.length ta_b))
    threshold_permille
    (List.length ta_a)
    (List.length ta_b)
    union ;
  Check.((stake_permille (List.length ta_a) < threshold_permille) int)
    ~error_msg:
      "baker A alone carries %L per-mille stake >= threshold %R: lower the \
       small bakers' stake so one cannot attest by itself" ;
  Check.((stake_permille (List.length ta_b) < threshold_permille) int)
    ~error_msg:"baker B alone carries %L per-mille stake >= threshold %R" ;
  Check.(
    (stake_permille (List.length ta_a + List.length ta_b) >= threshold_permille)
      int)
    ~error_msg:
      "the two bakers together carry only %L per-mille stake < threshold %R: \
       raise their stake so together they can attest" ;
  Lwt.return
    {
      node;
      client;
      small_a;
      small_b;
      consensus_rights_delay;
      attestation_lag;
      ta_a;
      ta_b;
      union;
    }

(* Same-cycle sanity, shared by both drivers: the committee level the verdict used
   sees the same per-cycle assignment [T_A] as the [~ta_a]/[~ta_b] snapshot. If it
   fails, the publish crossed a cycle boundary where the (reward-perturbed) stake
   tipped a delegate's topic count — publish nearer a cycle start, or raise
   [blocks_per_cycle]. *)
let check_committee_assignment_unchanged ~node ~(small_a : Account.key)
    ~(small_b : Account.key) ~ta_a ~ta_b ~committee_level =
  let open Lwt.Syntax in
  let* ta_a' =
    topic_indices node ~level:committee_level ~delegate:small_a.public_key_hash
  in
  let* ta_b' =
    topic_indices node ~level:committee_level ~delegate:small_b.public_key_hash
  in
  Check.((ta_a' = ta_a) (list int))
    ~error_msg:
      "baker A's committee-level assignment %L differs from the snapshot %R" ;
  Check.((ta_b' = ta_b) (list int))
    ~error_msg:
      "baker B's committee-level assignment %L differs from the snapshot %R" ;
  Lwt.return_unit

(* Variant A — synchronous client baking. A producer node observes slot 0 (holds
   and disseminates the whole square); a single attester node serves BOTH small
   bakers. Drive attestation with [octez-client bake --dal-node <attester>],
   baking for ALL delegates ([~keys:[]]) so the two small bakers' 2-bit DAL
   attestations are forged from the node's per-pkh verdict while the five
   bootstraps attest with no DAL content. Poll block metadata until slot 0's
   availability bit appears.

   No baker daemon: with the default [Ago] genesis a real-time daemon jumps to an
   astronomical round and stalls; synchronous [--minimal-timestamp] baking is
   immune. The daemon path is exercised by variant B. *)
let test_two_small_bakers_attest protocol =
  let open Lwt.Syntax in
  let* {node; client; small_a; small_b; attestation_lag; ta_a; ta_b; union; _} =
    setup_two_small_baker_env ~blocks_per_cycle:16 protocol
  in
  let dal_prod = Zodal_node.create_from_l1_node node ~observers:[0] in
  let* () = Zodal_node.run dal_prod in
  let dal_att =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_prod]
      ~attesters:[small_a.public_key_hash; small_b.public_key_hash]
  in
  let connected = Zodal_node.wait_for_new_connection dal_prod in
  let expected_lines = 2 * union in
  let assigned_stored =
    Zodal_node.wait_for_stored_lines dal_att ~count:expected_lines
  in
  let* () = Zodal_node.run dal_att in
  let* () = connected in
  (* Warm-up: let the attester read its assignment, join its line topics, graft. *)
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Lwt_unix.sleep 2. in
  let* publication_commitment =
    Zodal_node.post_slot dal_prod ~slot_index:0 "two small bakers zoda"
  in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* published_level = Client.level client in
  let committee_level = published_level + attestation_lag - 1 in
  Log.info
    "Slot 0 published at level %d (committee level %d)"
    published_level
    committee_level ;
  (* Bake so the producer disseminates and the attester stores its lines. *)
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* count = assigned_stored in
  Check.((count = expected_lines) int)
    ~error_msg:"expected the attester to store %R lines (2 * union), got %L" ;
  let* parameters = Dal.Parameters.from_client client in
  let dal_node_endpoint =
    Endpoint.as_string (Zodal_node.as_rpc_endpoint dal_att)
  in
  let max_bakes = 15 in
  let rec drive n =
    if n > max_bakes then
      Test.fail
        "slot 0 never became available after %d DAL-attesting bakes: the two \
         small bakers' combined stake did not clear the per-dimension \
         threshold"
        max_bakes
    else
      let* () = Client.bake_for_and_wait client ~keys:[] ~dal_node_endpoint in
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
  let* () =
    check_committee_assignment_unchanged
      ~node
      ~small_a
      ~small_b
      ~ta_a
      ~ta_b
      ~committee_level
  in
  let* () = Zodal_node.terminate dal_att in
  Zodal_node.terminate dal_prod

(* Variant B — three baker daemons, continuous publishing. The producer publishes
   slot 0 on {e every} finalized level ([--publish-slots-regularly]); three
   daemons — one for the bootstraps (no DAL, keeps the chain live) and one per
   small baker attached to its {e own} attester node ([dal_a] serves [small_a],
   [dal_b] serves [small_b]) — drive the chain and attest. Over at least a full
   cycle we then check the two small bakers keep clearing the published slots to
   availability: real, sustained, per-baker daemon-driven per-dimension
   attestation — the path the live shownet exercised (where the empty bitset
   showed up).

   Genesis is [Now] so the daemons don't derive an astronomical round from a
   year-old head; [blocks_per_cycle = 8] keeps rights activation short; and all
   setup baking uses [~keys:[]] (round 0) so it does not stall on future-dated
   minimal timestamps (baking for a single fixed delegate would be forced to
   ever-higher rounds). *)
let test_two_small_bakers_attest_with_daemons protocol =
  let open Lwt.Syntax in
  let blocks_per_cycle = 8 in
  let* {node; client; small_a; small_b; attestation_lag; _} =
    setup_two_small_baker_env ~timestamp:Client.Now ~blocks_per_cycle protocol
  in
  (* The producer publishes slot 0 on every finalized level; one attester node per
     small baker receives its own assigned lines over gossip. *)
  let publisher_sk =
    Account.require_unencrypted_secret_key
      ~__LOC__
      Constant.bootstrap1.secret_key
  in
  let dal_prod =
    Zodal_node.create_from_l1_node
      node
      ~observers:[0]
      ~publish_slots_regularly:(1, 0, publisher_sk)
  in
  let* () = Zodal_node.run dal_prod in
  let dal_a =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_prod]
      ~attesters:[small_a.public_key_hash]
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_prod]
      ~attesters:[small_b.public_key_hash]
  in
  let* () = Zodal_node.run dal_a in
  let* () = Zodal_node.run dal_b in
  (* Warm-up: let both attester nodes read their assignment, join their line topics
     and graft the mesh before the daemons take over. *)
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Lwt_unix.sleep 2. in
  let* parameters = Dal.Parameters.from_client client in
  (* Three daemons: bootstraps (no DAL, keeps the chain live), and one per small
     baker attached to its own attester node. *)
  let bootstrap_delegates =
    Array.to_list Account.Bootstrap.keys |> List.map (fun k -> k.Account.alias)
  in
  let baker_bootstraps =
    Agnostic_baker.create
      ~name:"zodal-baker-bootstraps"
      ~delegates:bootstrap_delegates
      node
      client
  in
  let baker_a =
    Agnostic_baker.create
      ~name:"zodal-baker-a"
      ~delegates:[small_a.alias]
      ~dal_node_rpc_endpoint:(Zodal_node.as_rpc_endpoint dal_a)
      node
      client
  in
  let baker_b =
    Agnostic_baker.create
      ~name:"zodal-baker-b"
      ~delegates:[small_b.alias]
      ~dal_node_rpc_endpoint:(Zodal_node.as_rpc_endpoint dal_b)
      node
      client
  in
  let* () = Agnostic_baker.run baker_bootstraps in
  let* () = Agnostic_baker.run baker_a in
  let* () = Agnostic_baker.run baker_b in
  Log.info
    "Three baker daemons running (bootstraps with no DAL; small_a via dal_a, \
     small_b via dal_b)" ;
  (* Observe at least one full cycle of continuous publishing, then check — per
     individual slot, at the exact lag index, so a neighbouring publication cannot
     mask a miss — that every slot 0 published in the window is attested at one of
     its lag levels. Skip an initial ramp so the daemons and the first
     publications have settled. *)
  let* start = Client.level client in
  let first_pub = start + 2 in
  let last_pub = first_pub + blocks_per_cycle in
  let* (_ : int) = Node.wait_for_level node (last_pub + attestation_lag + 2) in
  let slot0_published_at level =
    let* operations =
      Node.RPC.call node
      @@ RPC.get_chain_block_operations ~block:(string_of_int level) ()
    in
    (* Manager operations are in the 4th (index 3) validation pass. *)
    Lwt.return
    @@ List.exists
         (fun op ->
           JSON.(op |-> "contents" |> as_list)
           |> List.exists (fun content ->
                  JSON.(content |-> "kind" |> as_string)
                  = "dal_publish_commitment"
                  && JSON.(content |-> "slot_header" |-> "slot_index" |> as_int)
                     = 0
                  && JSON.(
                       content |-> "metadata" |-> "operation_result"
                       |-> "status" |> as_string)
                     = "applied"))
         JSON.(operations |=> 3 |> as_list)
  in
  (* Collect the levels at which slot 0 was actually published. *)
  let rec collect_published p acc =
    if p > last_pub then Lwt.return (List.rev acc)
    else
      let* is_published = slot0_published_at p in
      collect_published (p + 1) (if is_published then p :: acc else acc)
  in
  let* published_levels = collect_published first_pub [] in
  Check.((List.length published_levels >= blocks_per_cycle) int)
    ~error_msg:
      "only %L slot-0 publications in a cycle-long window (expected >= %R): \
       the producer did not publish continuously" ;
  (* Strict per-slot accounting: for a slot published at [p],
     [Dal.is_slot_attested] reads the exact [lag_index] of the availability array
     at each candidate level [p + lag], so a publication at a neighbouring level
     cannot mask an individual miss. *)
  let endpoint = Node.as_rpc_endpoint node in
  let to_attested_levels =
    Dal.to_attested_levels ~protocol ~dal_parameters:parameters
  in
  let attested_levels =
    List.concat_map
      (fun p ->
        List.map
          (fun (level, _, _, _) -> level)
          (to_attested_levels ~published_level:p))
      published_levels
    |> List.sort_uniq Int.compare
  in
  let* slot_availabilities =
    Dal.collect_slot_availabilities node ~attested_levels
  in
  let* () =
    Lwt_list.iter_s
      (fun published_level ->
        let* attested =
          Dal.is_slot_attested
            ~endpoint
            ~published_level
            ~slot_index:0
            ~to_attested_levels
            slot_availabilities
        in
        if not attested then
          Test.fail
            "slot 0 published at level %d was not attested at any of its lag \
             levels: a continuously-published slot went unattested"
            published_level ;
        Lwt.return_unit)
      published_levels
  in
  Log.info
    "continuous publishing: all %d slot-0 publications over the window attested"
    (List.length published_levels) ;
  let* () = Agnostic_baker.terminate baker_a in
  let* () = Agnostic_baker.terminate baker_b in
  let* () = Agnostic_baker.terminate baker_bootstraps in
  let* () = Zodal_node.terminate dal_a in
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_prod

(* ZODA step 14 (node page-serving): the ZODA DAL node serves a produced slot as
   the ordered list of raw [page_size]-byte pages a rollup consumes, via
   [GET /levels/<l>/slots/<i>/pages] (each page opened from the cached encoding
   through [Cryptobox.open_page]). We assert the pages concatenate {e byte-for-
   byte} to the original slot content — the crux of the rollup↔DAL page path, and
   a direct check that the raw-page ↔ field-cell packing is transparent (the
   [page_size*8 = cells_per_page*30] alignment).

   The slot is actually {e published} on L1 and the producer node observes it, so
   the query goes through the real level-keyed path: [get_slot_pages] resolves
   [(published_level, slot_index)] to the slot's commitment via the node's
   published-bundle map (not an ambiguous by-index scan of the cache — the RPC
   honours the level). This exercises the exact serving path the full rollup
   end-to-end test below relies on, but with only L1 + one DAL node, so it is
   robust in the constrained sandbox. *)
let test_node_serves_slot_pages protocol =
  let open Lwt.Syntax in
  (* Square-filling, ZODA-aligned: page_size 15, slot_size 3840 = 256 pages. *)
  let slot_size = 3840 in
  let page_size = 15 in
  let* node, client = init_layer1_with_dal ~slot_size protocol in
  let dal_a = Zodal_node.create_from_l1_node node ~observers:[0] in
  let* () = Zodal_node.run dal_a in
  (* Distinct-per-byte content: a strong check the pages carry the real bytes. *)
  let slot_content =
    String.init slot_size (fun i -> Char.chr (((i * 7) + 13) land 0xff))
  in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 slot_content
  in
  (* Publish the slot on L1 and let A observe it: [get_slot_pages] resolves the
     queried level through A's published-bundle map, which is filled only once A
     processes the (finalized) publish block. We wait for A to broadcast the
     slot's lines — emitted right after that map is populated — before querying. *)
  let broadcast = Zodal_node.wait_for_broadcast_lines dal_a in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* published_level = Client.level client in
  (* Two more blocks so the publish block (at [published_level]) is finalized
     (finality = head − 2) and A processes it. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* _nb_lines = broadcast in
  let* pages_hex =
    Zodal_node.get_slot_pages
      dal_a
      ~published_level:(Int32.of_int published_level)
      ~slot_index:0
  in
  Check.(
    (List.length pages_hex = slot_size / page_size)
      int
      ~error_msg:"expected %R pages, got %L") ;
  let concatenated = String.concat "" pages_hex in
  let expected = match Hex.of_string slot_content with `Hex s -> s in
  Check.(
    (concatenated = expected)
      string
      ~error_msg:
        "get_slot_pages must concatenate to the exact slot content (raw \
         page↔cell mapping): expected %R, got %L") ;
  Zodal_node.terminate dal_a

(* Step 15, Gap 2 — a {e non-producer} node serves page content and page proofs.
   Producer A encodes and publishes the slot; subscriber B only {e receives} its
   lines over gossip (it never [post_slot]s it, so it holds no prover handle in its
   {!Slot_cache}). We then query B's [get_slot_pages] / [get_slot_page_proof]: B
   must reconstruct the square from the lines it stored ({!Amplificator.reconstruct_
   entry}, wired into the serving path) and serve pages/proofs identical to the
   producer's. This is what lets an honest rollup operator that did not produce a
   slot still defend a DAL-page import in a refutation game.

   B is an [observer] of slot 0, so at any [dal_topic_coverage] it subscribes to
   the whole square and stores all 128 lines — more than the ≥ n (half a dimension)
   needed to reconstruct; a node holding only a reconstructible subset would serve
   the same way. *)
let test_non_producer_serves_slot_pages protocol =
  let open Lwt.Syntax in
  let slot_size = 3840 in
  let page_size = 15 in
  let* node, client = init_layer1_with_dal ~slot_size protocol in
  (* Producer A: encodes and holds the slot. *)
  let dal_a = Zodal_node.create_from_l1_node node ~observers:[0] in
  let* () = Zodal_node.run dal_a in
  let slot_content =
    String.init slot_size (fun i -> Char.chr (((i * 7) + 13) land 0xff))
  in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 slot_content
  in
  (* Subscriber B: peers A and observes slot 0, but never posts it — so it only
     receives the lines and holds no prover handle of its own. *)
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~observers:[0]
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  (* Let the mesh graft on every line topic before A's single-shot broadcast. *)
  let* () = Lwt_unix.sleep 2. in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* published_level = Client.level client in
  (* Two more blocks so the publish block is finalized (head-2); A then observes
     it, populates its published-bundle map and broadcasts the lines, and B (which
     also observes the block) populates its own map and stores the lines. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* (_ : int) = all_stored in
  (* B receives the lines over gossip (resolving [all_stored]) independently of B's
     own L1 processing, which is what fills B's published-bundle map (the serving
     RPC resolves [(level, index) -> commitment] through it). Bake two more heads
     and pause so B's L1 tracker has surely processed the publish block before we
     query — otherwise the query could race ahead and see "no slot published". *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Lwt_unix.sleep 1. in
  let published_level = Int32.of_int published_level in
  (* B reconstructs from the stored lines and serves the pages. *)
  let* pages_b =
    Zodal_node.get_slot_pages dal_b ~published_level ~slot_index:0
  in
  Check.(
    (List.length pages_b = slot_size / page_size)
      int
      ~error_msg:"expected B to serve %R reconstructed pages, got %L") ;
  let expected = match Hex.of_string slot_content with `Hex s -> s in
  Check.(
    (String.concat "" pages_b = expected)
      string
      ~error_msg:
        "the non-producer's reconstructed pages must concatenate to the exact \
         slot content: expected %R, got %L") ;
  (* The producer serves the same pages — a cross-check that B's reconstruction is
     the very square A encoded, not merely self-consistent. *)
  let* pages_a =
    Zodal_node.get_slot_pages dal_a ~published_level ~slot_index:0
  in
  Check.(
    (pages_b = pages_a)
      (list string)
      ~error_msg:"non-producer pages must equal the producer's") ;
  (* And B serves a page {e proof} (the layer-(a) object a rollup reveals in a
     refutation), identical to the producer's proof for the same page. *)
  let page_index = 2 in
  let* proof_b =
    Zodal_node.get_slot_page_proof
      dal_b
      ~published_level
      ~slot_index:0
      ~page_index
  in
  let* proof_a =
    Zodal_node.get_slot_page_proof
      dal_a
      ~published_level
      ~slot_index:0
      ~page_index
  in
  Check.(
    (JSON.encode proof_b = JSON.encode proof_a)
      string
      ~error_msg:"non-producer page proof must equal the producer's") ;
  let* () = Zodal_node.terminate dal_b in
  Zodal_node.terminate dal_a

(* Steps 14-15, Gap 4 / tier-2 serving: a producer serves a page proof from the
   compact on-disk payload store {e after} its in-memory prover handle has been
   evicted (the short hot-cache window). This is the path a producer takes to defend
   a page during a refutation game, which reaches back long after the handle aged
   out — the very path the refutation grid exercises once the slot cache is bounded.
   We assert the proof served post-eviction (re-encoded from the stored payload)
   equals the one served while the handle was hot: re-encoding is deterministic, so
   the on-chain verifier accepts it identically. *)
let test_producer_serves_after_eviction protocol =
  let open Lwt.Syntax in
  let slot_size = 3840 in
  let* node, client = init_layer1_with_dal ~slot_size protocol in
  let* proto_params =
    Node.RPC.call node @@ RPC.get_chain_block_context_constants ()
  in
  let attestation_lag =
    JSON.(proto_params |-> "dal_parametric" |-> "attestation_lag" |> as_int)
  in
  (* Mirror of {!Window.slot_cache_retention} (the short hot-cache window). *)
  let slot_cache_retention = attestation_lag + 4 in
  let dal_a = Zodal_node.create_from_l1_node node ~observers:[0] in
  let* () = Zodal_node.run dal_a in
  let slot_content =
    String.init slot_size (fun i -> Char.chr (((i * 7) + 13) land 0xff))
  in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 slot_content
  in
  (* A broadcasts (and self-stores lines + payload) once it processes the finalized
     publish block. *)
  let broadcast = Zodal_node.wait_for_broadcast_lines dal_a in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* published_level = Client.level client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* _nb_lines = broadcast in
  let published_level = Int32.of_int published_level in
  let page_index = 2 in
  (* Proof while the RAM handle is hot (served from the Slot_cache, tier 1). *)
  let* proof_hot =
    Zodal_node.get_slot_page_proof
      dal_a
      ~published_level
      ~slot_index:0
      ~page_index
  in
  (* Bake past the hot-cache window so A evicts the RAM handle, then confirm the
     eviction fired before querying again. *)
  let evicted = Zodal_node.wait_for_slot_cache_gc dal_a in
  let* () =
    Client.bake_until_level
      ~target_level:(Int32.to_int published_level + slot_cache_retention + 6)
      client
  in
  let* _count, _floor = evicted in
  (* Proof after eviction: re-encoded from the on-disk payload (tier 2). It must be
     byte-identical to the hot one. *)
  let* proof_cold =
    Zodal_node.get_slot_page_proof
      dal_a
      ~published_level
      ~slot_index:0
      ~page_index
  in
  Check.(
    (JSON.encode proof_cold = JSON.encode proof_hot)
      string
      ~error_msg:
        "the page proof served from the payload store after cache eviction \
         (tier 2) must equal the one served from the hot cache (tier 1)") ;
  Zodal_node.terminate dal_a

(* End-to-end (ZODA step 14): a smart rollup consumes DAL data. A producer DAL
   node [dal_a] ZODA-encodes and holds a slot; the slot is published and
   DAL-attested (step 10, 2-bit); the [dal_echo_kernel] rollup — pointed at
   [dal_a] via [--dal-node] — reveals every page of the slot (each served by
   [dal_a]'s [get_slot_pages], opened from the cached encoding via
   [Cryptobox.open_page]) and writes the reassembled slot to durable storage.
   We assert the durable value equals the original slot bytes: the raw
   page↔cell packing is transparent all the way to the rollup. No refutation
   (that is step 15).

   Attestation is driven with synchronous [bake --dal-node-endpoint] against the
   attester node [dal_b] (as in {!test_attest_to_available}); the daemon-only
   monitor-attestable-slots worker is therefore not exercised here (zoda-agents
   §3) — it is covered by {!test_two_small_bakers_attest_with_daemons}. *)
let test_rollup_consumes_dal_page protocol =
  let open Lwt.Syntax in
  (* Square-filling, ZODA-aligned parameters: page_size 15 (= 4 cells, so
     15*8 = 4*30) and slot_size 3840 (= 32×32×30/8 ⇒ 256 pages) — the slot fills
     the 32×32 square exactly, [slot_size mod page_size = 0], and [get_slot_pages]
     tiles it into whole cell-blocks the echo kernel reassembles byte-for-byte. *)
  let slot_size = 3840 in
  let* node, client = init_layer1_with_dal ~slot_size protocol in
  let* parameters = Dal.Parameters.from_client client in
  let attestation_lag = parameters.Dal.Parameters.attestation_lag in
  (* Producer/observer DAL node A: it POSTs and holds the encoded slot, and
     serves its pages to the rollup. *)
  let dal_a = Zodal_node.create_from_l1_node node ~observers:[0] in
  let* () = Zodal_node.run dal_a in
  (* Distinct-per-byte content: a strong check that the reassembled slot is
     exactly the original (not e.g. all-padding). *)
  let slot_content =
    String.init slot_size (fun i -> Char.chr (((i * 7) + 13) land 0xff))
  in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index:0 slot_content
  in
  Log.info
    "[step 1] producer node A posted slot 0 (%d bytes) and returned its \
     publication commitment"
    slot_size ;
  (* Attester DAL node B for the baker: an attester for every bootstrap delegate,
     so it subscribes to the union of their topic assignments, which covers the
     full slot; a [bake --dal-node] therefore attests it in both dimensions. *)
  let bootstrap_pkhs =
    List.map
      (fun (a : Account.key) -> a.public_key_hash)
      [
        Constant.bootstrap1;
        Constant.bootstrap2;
        Constant.bootstrap3;
        Constant.bootstrap4;
        Constant.bootstrap5;
      ]
  in
  let dal_b =
    Zodal_node.create_from_l1_node
      node
      ~peers:[Zodal_node.point dal_a]
      ~attesters:bootstrap_pkhs
  in
  let connected = Zodal_node.wait_for_new_connection dal_a in
  let all_stored = Zodal_node.wait_for_stored_lines dal_b ~count:128 in
  let* () = Zodal_node.run dal_b in
  let* () = connected in
  Log.info "[step 2] attester node B started and connected to A" ;
  (* Advance heads so B reads its assignment and joins its line topics. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Lwt_unix.sleep 2. in
  (* Originate the echo-kernel rollup on-chain BEFORE publishing (so its
     origination level precedes the slot's attestation window), pointed at A
     which serves the pages — but do {b not} start the node yet. We start it later,
     after the attester B is gone, so its catch-up runs under low L1 load; it then
     replays from origination through the max-lag attested block (recording slot
     0's confirmation) and the reveal block. The kernel, at inbox level [L], calls
     [reveal_dal_page] for the slot published at [L - attestation_lag - 3] and
     writes the reassembled slot to [/output/slot-<index>]. *)
  let sc_rollup_node =
    Sc_rollup_node.create
      Sc_rollup_node.Operator
      node
      ~base_dir:(Client.base_dir client)
      ~default_operator:Constant.bootstrap1.public_key_hash
      ~kind:"wasm_2_0_0"
      ~dal_node_endpoint:(Endpoint.as_string (Zodal_node.as_rpc_endpoint dal_a))
  in
  let* {boot_sector; _} =
    Sc_rollup_helpers.prepare_installer_kernel
      ~preimages_dir:
        (Filename.concat (Sc_rollup_node.data_dir sc_rollup_node) "wasm_2_0_0")
      Constant.WASM.dal_echo_kernel
  in
  let* sc_rollup_address =
    Client.Sc_rollup.originate
      ~burn_cap:Tez.(of_int 9999999)
      ~alias:"dal_echo_kernel"
      ~src:Constant.bootstrap1.alias
      ~kind:"wasm_2_0_0"
      ~boot_sector
      ~parameters_ty:"unit"
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "[step 3] originated echo-kernel rollup %s on-chain (node NOT started yet)"
    sc_rollup_address ;
  (* Publish the slot and record its published level. *)
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  let dal_node_endpoint =
    Endpoint.as_string (Zodal_node.as_rpc_endpoint dal_b)
  in
  let* () = Client.bake_for_and_wait client ~keys:[] ~dal_node_endpoint in
  let* published_level = Client.level client in
  Log.info "[step 4] published slot 0 at level %d" published_level ;
  Log.info
    "[step 5] driving attestation (baking with B's DAL endpoint) until slot 0 \
     is available AND head > max-lag level %d"
    (published_level + attestation_lag) ;
  (* Drive attestation with B as the baker's DAL endpoint (mirrors
     {!test_attest_to_available}). Bake — advancing the head past the
     publication's finalization (head − 2), so A broadcasts the lines and B stores
     them — until slot 0 is available on L1 {e and} the head has passed
     [published_level + attestation_lag], the attested level at the {b maximum}
     lag. That max-lag level is where the rollup's page reveal checks confirmation
     ([dal_pages_request] uses [dal_attestation_lag = attestation_lag]); baking
     every block in the window [~dal_node_endpoint] attests the slot at all lags,
     so stopping at the first (smaller-lag) availability would leave the max-lag
     level unattested and the rollup would read the slot as unconfirmed. We must
     {b not} block on [all_stored] before this loop: A broadcasts only once
     [published_level] is finalized, which needs these bakes, so waiting for the
     lines first would deadlock. *)
  let attested_at_max_lag = published_level + attestation_lag in
  let rec attest ~seen_available n =
    let* level = Client.level client in
    if seen_available && level > attested_at_max_lag then return ()
    else if n > 25 then
      Test.fail
        "slot 0 never became available on L1 through its max-lag attested \
         level %d"
        attested_at_max_lag
    else
      (* [~keys:[]] bakes with ALL delegates so the whole committee stake vouches
         slot 0 (B serves every bootstrap), clearing the 80% stake threshold. *)
      let* () = Client.bake_for_and_wait client ~keys:[] ~dal_node_endpoint in
      let* seen_available =
        if seen_available then return true
        else
          let* metadata =
            Node.RPC.call node @@ RPC.get_chain_block_metadata ()
          in
          match metadata.RPC.dal_attestation with
          | Some bitset when not (String.equal bitset "0") ->
              let* decoded =
                Dal.Slot_availability.decode
                  protocol
                  (Node.as_rpc_endpoint node)
                  parameters
                  bitset
              in
              if Array.exists (fun availability -> availability.(0)) decoded
              then (
                let* l = Client.level client in
                Log.info
                  "[step 6] slot 0 reported AVAILABLE on L1 at level %d"
                  l ;
                return true)
              else return false
          | _ -> return false
      in
      attest ~seen_available (n + 1)
  in
  let* () = attest ~seen_available:false 1 in
  (* By the time slot 0 is available, B has received and stored all its lines. *)
  let* count = all_stored in
  Log.info "[step 7] attester B stored all %d lines" count ;
  Check.((count = 128) int) ~error_msg:"expected B to store %R lines, got %L" ;
  (* Free B (attestation done, and slot 0 is confirmed on-chain permanently)
     before starting the rollup, so the single-process L1 node's head-monitor is
     not shared between two DAL nodes and the rollup during the rollup's catch-up
     (which otherwise starves it). *)
  let* () = Zodal_node.terminate dal_b in
  Log.info
    "[step 8] terminated B; starting the rollup node (catch-up from \
     origination)" ;
  (* Start the rollup node now (low load): it catches up from its origination
     level, processing the max-lag attested block — recording slot 0's
     confirmation — and then the reveal block. *)
  let* () =
    Sc_rollup_node.run
      sc_rollup_node
      sc_rollup_address
      [Sc_rollup_node.Log_kernel_debug]
  in
  (* Advance (quiescently) past the reveal level and let the rollup reach it. *)
  let reveal_level = published_level + attestation_lag + 3 in
  Log.info
    "[step 9] baking to reveal level %d (kernel reveals the slot published at \
     level - attestation_lag - 3 = %d there)"
    reveal_level
    published_level ;
  let rec bake_until () =
    let* level = Client.level client in
    if level > reveal_level + 1 then return ()
    else
      let* () = Client.bake_for_and_wait client in
      bake_until ()
  in
  let* () = bake_until () in
  let* _ = Sc_rollup_node.wait_sync ~timeout:180. sc_rollup_node in
  let* _ =
    Sc_rollup_node.wait_for_level ~timeout:180. sc_rollup_node reveal_level
  in
  Log.info
    "[step 10] rollup reached reveal level %d; reading /output/slot-0 from its \
     durable storage"
    reveal_level ;
  let* value_written =
    Sc_rollup_node.RPC.call sc_rollup_node
    @@ Sc_rollup_rpc.get_global_block_durable_state_value
         ~pvm_kind:"wasm_2_0_0"
         ~operation:Sc_rollup_rpc.Value
         ~key:"/output/slot-0"
         ()
  in
  let encoded_slot_content =
    match Hex.of_string slot_content with `Hex s -> s
  in
  Check.(
    (Some encoded_slot_content = value_written)
      (option string)
      ~error_msg:
        "rollup durable /output/slot-0: expected the published slot bytes %L, \
         got %R") ;
  (* M5 (step 14): exercise the {e producer} side of the rollup refutation page
     proof over the wire. The rollup node's [refutation_game_helpers] fetches a
     ZODA page proof from its DAL node through the new
     [GET .../pages/<page_index>/proof] RPC; drive that same RPC directly against
     [dal_a] (the producer serving the slot). We fetch two distinct pages and
     assert their proofs differ: this proves the handler computes a real
     per-page proof from the cached encoding via [Cryptobox.open_page] (a canned
     stub would return identical proofs) and that it round-trips the ZODA
     [page_proof] wire encoding. The proof's cryptographic validity and the
     protocol verifier are covered by unit tests ([test_cryptobox.ml]
     open/verify round-trip, [test_dal_slot_proof.ml]); the full refutation game
     is step 15. *)
  let published_level32 = Int32.of_int published_level in
  let* proof_page_0 =
    Zodal_node.get_slot_page_proof
      dal_a
      ~published_level:published_level32
      ~slot_index:0
      ~page_index:0
  in
  let* proof_page_1 =
    Zodal_node.get_slot_page_proof
      dal_a
      ~published_level:published_level32
      ~slot_index:0
      ~page_index:1
  in
  Log.info "[step 11] producer node A served ZODA page proofs for pages 0 and 1" ;
  Check.(
    (JSON.encode proof_page_0 <> JSON.encode proof_page_1)
      string
      ~error_msg:
        "get_slot_page_proof must return distinct proofs for distinct pages \
         (per-page [open_page] proof, not a canned value)") ;
  (* [dal_b] was terminated once the rollup recorded the confirmation. *)
  Zodal_node.terminate dal_a

(* Step 15 — DAL-page refutation game (dal-pq-notes/step-15-refutation-game.md).
   Two rollup nodes disagree on a [reveal_dal_page] import: the honest node builds
   the correct state from the real DAL page, the loser flips that page. Their
   commitments conflict on L1, a refutation game opens, the honest node produces a
   ZODA [Dal_page_proof] — layer (a) page↔commitment proof AND the layer (b)
   confirmed-slots skip-list walk — the on-chain verifier accepts it, and the loser
   is slashed. This is the end-to-end validation of the step-15 Gap-1a plumbing: the
   honest node's layer-(b) walk resolves each skip-list cell {e by hash} through the
   ZODA DAL node's new [/plugin/<proto>/commitments_history/hash/<hash>] RPC (served
   from the cells the node tracked from L1 — see [Skip_list_cell_store]).

   Faithful sibling of the KZG [test_refutation_with_dal_page_import]
   ([tezt/tests/sc_rollup.ml]). Divergences, all booked:

   - {b Own game driver, not [Sc_rollup_helpers.test_refutation_scenario_aux].}
     That engine wires its rollup nodes to a KZG [Dal_node.t] and builds its L1 via
     the KZG [setup_l1]; the ZODA DAL node is a [Zodal_node.t] served over its RPC
     endpoint, and the L1 needs the ZODA square geometry ([From_protocol 026]).
     Rather than generalise the shared engine, both rollup nodes are created here
     and the game is driven and asserted inline — the {e same} assertions the engine
     makes: a conflict appears in [staker_games], the honest participant keeps its
     full stake, the loser's frozen bond → 0, and the honest node still serves its
     state hash. The kernel is the KZG anchor's own [echo_dal_reveal_pages] (its DAL
     reveal is crypto-agnostic), kept tiny so the dissection stays shallow.

   - {b Producer = honest} (zoda-agents §2): the honest rollup's DAL node is the
     slot {e producer}, so it serves the layer-(a) page content/proof from its
     in-memory {!Slot_cache}. A refutation between independent operators (whose DAL
     node only {e received} lines and must reconstruct-from-lines to serve) is tied
     to step 13 / amplification and is out of scope here. The layer-(b) cell RPC has
     no such limit — it serves any confirmed slot the node tracked from L1.

   - {b Full KZG grid: inbox-level sweep × attestation_status × priority.} Three
     dimensions, matching the KZG anchor:
     - [import_position] — the inbox level at which the loser flips, relative to the
       publish / attest / TTL boundaries (nine positions). It selects which proof
       the honest produces: [Page_confirmed] inside the import-validity window
       [[published + lag, published + lag + TTL]], [Invalid_page_id] outside it (too
       recent or TTL-expired), [Page_unconfirmed] for an unattested slot.
     - [attestation_status] — [`Attested] vs [`Unattested] (the latter exercises the
       layer-(b) {e non-confirmation} walk).
     - [priority] — which player's refutation moves are fee-prioritized
       ([`Priority_honest] / [`Priority_loser], via
       {!Sc_rollup_helpers.prioritize_refute_operations}).
     The attest boundary is meaningful only because the attestation lag is pinned to
     the MAX (see the attestation phase): ZODA otherwise attests at a {e dynamic}
     lag < max (as soon as the stake threshold is met), which would move
     [attested_level] run-to-run and make the boundary positions non-deterministic
     in which branch they hit. In every case the loser [Flip]s (toggles page
     presence), so honest and loser always diverge and the honest always wins — the
     assertions are uniform across the whole grid. *)
let test_refutation_dal_page ~attestation_status ~import_position ~priority
    protocol =
  let open Lwt.Syntax in
  (* The tiny [echo_dal_reveal_pages] kernel (the KZG anchor's kernel; its DAL
     reveal is crypto-agnostic) reveals a single hardcoded page — [page_index 2] of
     [slot_index 1] published at level 15 — appending it to [/dal/page] on every
     level. A single small page keeps the refutation dissection shallow so the game
     resolves fast (the general [dal_echo_kernel] reveals all 256 pages of a slot,
     making the tick range — hence the dissection — far too deep for a test). It is
     a 470-byte raw boot sector: no installer, no per-node reveal preimages. *)
  let published_level = 15 in
  let slot_index = 1 in
  let page_index = 2 in
  let slot_size = 3840 in
  (* Small game params so the game resolves fast; challenge window kept large
     (like the KZG anchor's 150) and above [final_level] so the honest commitment
     is never cemented/recovered within the test — its bond must stay frozen at
     [stake_amount] for the final assertion. The loser is slashed by losing the
     game (the honest [Dal_page_proof]), not by cementation or timeout. *)
  let commitment_period = 10 in
  let challenge_window = 150 in
  (* Small import-validity TTL so the post-expiry sweep positions
     ([`Before_ttl] / [`At_ttl] / [`After_ttl] below) land within a test's block
     budget: an attested page is importable only in [[published + lag, published +
     lag + dal_ttl]] (Dal_helpers.import_level_is_valid). *)
  let dal_ttl = 6 in
  let* node, client =
    init_layer1_with_dal
      ~slot_size
      ~commitment_period
      ~challenge_window
      ~timeout:120
      ~dal_attested_slots_validity_lag:dal_ttl
      protocol
  in
  let* parameters = Dal.Parameters.from_client client in
  (* Pin the attestation lag to the MAXIMUM (below) so [attested_level =
     published_level + attestation_lag] is deterministic and the sweep positions
     are meaningful; ZODA otherwise attests at a dynamic lag < max (as soon as the
     stake threshold is met), which would make the publish/attest boundary cases
     non-deterministic in which proof branch they hit. *)
  let attestation_lag = parameters.Dal.Parameters.attestation_lag in
  (* The inbox level at which the loser flips the page, relative to the three
     import-validity boundaries. The honest node always wins (the loser's [Flip]
     toggles page presence, so the two always diverge); the position determines
     which proof the honest produces — [Page_confirmed] inside the validity window,
     [Invalid_page_id] outside it, [Page_unconfirmed] for an unattested slot. *)
  let import_inbox_level =
    match import_position with
    | `Before_publish -> published_level - 1
    | `At_publish -> published_level
    | `After_publish -> published_level + 1
    | `Before_attest -> published_level + attestation_lag - 1
    | `At_attest -> published_level + attestation_lag
    | `After_attest -> published_level + attestation_lag + 1
    | `Before_ttl -> published_level + attestation_lag + dal_ttl - 1
    | `At_ttl -> published_level + attestation_lag + dal_ttl
    | `After_ttl -> published_level + attestation_lag + dal_ttl + 1
  in
  (* Producer DAL node A: it POSTs and holds slot [slot_index], and serves — to
     BOTH rollup nodes — its pages and page proofs (layer (a)) and, tracked from L1
     each head, its confirmed-slots skip-list cells (layer (b), the step-15
     addition). *)
  let dal_a = Zodal_node.create_from_l1_node node ~observers:[slot_index] in
  let* () = Zodal_node.run dal_a in
  let slot_content =
    String.init slot_size (fun i -> Char.chr (((i * 7) + 13) land 0xff))
  in
  let* publication_commitment =
    Zodal_node.post_slot dal_a ~slot_index slot_content
  in
  Log.info
    "[step 1] producer node A posted slot %d (%d bytes)"
    slot_index
    slot_size ;
  (* Attester node B drives the baker's attestation of the slot (as in
     {!test_rollup_consumes_dal_page}): it peers A, receives the lines and
     subscribes to the union of all bootstrap delegates' assignments (the full
     slot). Only needed for [`Attested]; in [`Unattested] no attestation is driven
     so B is not created. *)
  let bootstrap_pkhs =
    List.map
      (fun (a : Account.key) -> a.public_key_hash)
      [
        Constant.bootstrap1;
        Constant.bootstrap2;
        Constant.bootstrap3;
        Constant.bootstrap4;
        Constant.bootstrap5;
      ]
  in
  let* dal_b_opt =
    match attestation_status with
    | `Unattested -> return None
    | `Attested ->
        let dal_b =
          Zodal_node.create_from_l1_node
            node
            ~peers:[Zodal_node.point dal_a]
            ~attesters:bootstrap_pkhs
        in
        let connected = Zodal_node.wait_for_new_connection dal_a in
        let* () = Zodal_node.run dal_b in
        let* () = connected in
        Log.info "[step 2] attester node B started and connected to A" ;
        return (Some dal_b)
  in
  (* Raw boot sector (470 bytes) — no installer, no reveal preimages — so both
     rollup nodes share the same kernel directly from origination. *)
  let boot_sector =
    Sc_rollup_helpers.read_kernel
      ~base:""
      ~suffix:""
      (Uses.path Constant.WASM.echo_dal_reveal_pages)
  in
  let make_rollup_node ~name ~operator ?loser_mode () =
    Sc_rollup_node.create
      Sc_rollup_node.Operator
      node
      ~base_dir:(Client.base_dir client)
      ~default_operator:operator
      ~kind:"wasm_2_0_0"
      ~name
      ?loser_mode
      ~dal_node_endpoint:(Endpoint.as_string (Zodal_node.as_rpc_endpoint dal_a))
  in
  let honest_node =
    make_rollup_node
      ~name:"honest"
      ~operator:Constant.bootstrap1.public_key_hash
      ()
  in
  (* Bake up to [published_level - 2], then originate so the rollup's origination
     lands at [published_level - 1] and the publish operation at [published_level]
     (the level hardcoded in the kernel's [reveal_dal_page]). Originating this late
     keeps the rollup nodes' catch-up on startup short: a long catch-up over the
     single-process sandbox L1 node is flaky (it fails resolving an old block's
     predecessor). {!test_rollup_consumes_dal_page} likewise starts its rollup a
     few blocks behind the head. Origination must still precede the slot's
     publication — a slot published at or before origination can never be imported. *)
  let rec bake_until_level target =
    let* level = Client.level client in
    if level >= target then return ()
    else
      let* () = Client.bake_for_and_wait client in
      bake_until_level target
  in
  let* () = bake_until_level (published_level - 3) in
  let* sc_rollup_address =
    Client.Sc_rollup.originate
      ~burn_cap:Tez.(of_int 9999999)
      ~alias:"echo_dal_reveal_pages"
      ~src:Constant.bootstrap1.alias
      ~kind:"wasm_2_0_0"
      ~boot_sector
      ~parameters_ty:"unit"
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "[step 3] originated echo-reveal rollup %s at level %d"
    sc_rollup_address
    (published_level - 2) ;
  (* Advance to one level before publication, then publish so the slot lands at
     [published_level]. Origination at [published_level - 2] keeps the rollup
     nodes' start-up catch-up short (as {!test_rollup_consumes_dal_page}) while
     leaving [published_level - 1] — the earliest sweep flip position — a normal
     post-origination inbox level. The publish bake is plain: attestation is pinned
     deterministically to the max lag in the attestation phase below, so no DAL
     attestation must be included before then. *)
  let* () = bake_until_level (published_level - 1) in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index
      ~publication_commitment
  in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  Check.((level = published_level) int)
    ~error_msg:"expected the slot to be published at level %R, got %L" ;
  Log.info "[step 4] published slot %d at level %d" slot_index published_level ;
  (* Attestation phase. [`Attested]: pin the attestation to the MAX lag so
     [attested_level = published_level + attestation_lag] is deterministic — bake
     PLAIN (no DAL endpoint) through the attestation window up to just before the
     max lag, so the slot cannot attest early, then bake WITH B as the baker's DAL
     endpoint, landing the first (and only, since larger lags fall outside
     [attestation_lags]) attestation at exactly the max lag. [~keys:[]] bakes with
     ALL delegates so the whole committee stake vouches (B serves every bootstrap),
     clearing the stake-weighted availability threshold (80% by default); a single
     delegate would contribute only its ~20% and the slot would never become
     available. [`Unattested]: advance past the attestation window with plain bakes
     (no DAL endpoint) so the slot's skip-list cell stays Published-but-unattested —
     node A still tracks those cells from L1 for the honest node's {e
     non-confirmation} proof. Then free B (if any): the single-process L1 node's
     head-monitor is not shared during the game; A keeps running to serve both
     rollup nodes and track skip-list cells. *)
  let* () =
    match dal_b_opt with
    | None ->
        let target = published_level + attestation_lag + 1 in
        let* () = bake_until_level target in
        Log.info
          "[step 5] slot %d left unattested through level %d"
          slot_index
          target ;
        return ()
    | Some dal_b ->
        (* Plain bakes up to [published + attestation_lag - 1]: no DAL attestation
           is included, so the slot cannot attest before the max lag. *)
        let* () = bake_until_level (published_level + attestation_lag - 1) in
        let dal_node_endpoint_b =
          Endpoint.as_string (Zodal_node.as_rpc_endpoint dal_b)
        in
        let attested_at_max_lag = published_level + attestation_lag in
        let rec attest ~seen_available n =
          let* level = Client.level client in
          if seen_available && level > attested_at_max_lag then return ()
          else if n > 25 then
            Test.fail
              "slot %d never became available on L1 through its max-lag \
               attested level %d"
              slot_index
              attested_at_max_lag
          else
            let* () =
              Client.bake_for_and_wait
                client
                ~keys:[]
                ~dal_node_endpoint:dal_node_endpoint_b
            in
            let* seen_available =
              if seen_available then return true
              else
                let* metadata =
                  Node.RPC.call node @@ RPC.get_chain_block_metadata ()
                in
                match metadata.RPC.dal_attestation with
                | Some bitset when not (String.equal bitset "0") ->
                    let* decoded =
                      Dal.Slot_availability.decode
                        protocol
                        (Node.as_rpc_endpoint node)
                        parameters
                        bitset
                    in
                    return
                      (Array.exists
                         (fun availability -> availability.(slot_index))
                         decoded)
                | _ -> return false
            in
            attest ~seen_available (n + 1)
        in
        let* () = attest ~seen_available:false 1 in
        Log.info
          "[step 5] slot %d attested through its max-lag level %d"
          slot_index
          attested_at_max_lag ;
        Zodal_node.terminate dal_b
  in
  (* [import_inbox_level] (the loser's flip level) was computed from
     [import_position] above, relative to the now-deterministic attested level. *)
  let loser_mode =
    Format.sprintf
      "reveal_dal_page published_level:%d slot_index:%d page_index:%d \
       strategy:flip inbox_level:%d"
      published_level
      slot_index
      page_index
      import_inbox_level
  in
  let loser_node =
    make_rollup_node
      ~name:"loser"
      ~operator:Constant.bootstrap2.public_key_hash
      ~loser_mode
      ()
  in
  (* Fee-prioritize one player's refutation operations (mirrors the KZG engine:
     [config_init] then [prioritize_refute_operations] then [run]). This stresses
     the honest node's proof machinery whether it moves first ([`Priority_honest])
     or must defend against an aggressive loser ([`Priority_loser]); the honest
     wins either way. *)
  let* _ = Sc_rollup_node.config_init honest_node sc_rollup_address in
  let* _ = Sc_rollup_node.config_init loser_node sc_rollup_address in
  (match priority with
  | `Priority_honest ->
      Sc_rollup_helpers.prioritize_refute_operations honest_node
  | `Priority_loser -> Sc_rollup_helpers.prioritize_refute_operations loser_node) ;
  let* () =
    Sc_rollup_node.run ~event_level:`Debug honest_node sc_rollup_address []
  in
  let* () = Sc_rollup_node.run loser_node sc_rollup_address [] in
  Log.info
    "[step 6] honest + loser rollup nodes running; loser flips page %d at \
     inbox level %d"
    page_index
    import_inbox_level ;
  (* Drive the game: bake past the import level and through the refutation, polling
     [staker_games] to record that a conflict was detected. Stop once the loser's
     bond is slashed to zero after a game appeared, or at [final_level]. *)
  let honest_key = Constant.bootstrap1.public_key_hash in
  let loser_key = Constant.bootstrap2.public_key_hash in
  let final_level = import_inbox_level + 90 in
  let conflict_detected = ref false in
  let frozen_bond id =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_frozen_bonds ~id ()
  in
  let rec drive () =
    let* level = Client.level client in
    let* games =
      Client.RPC.call client
      @@ RPC.get_chain_block_context_smart_rollups_smart_rollup_staker_games
           ~staker:honest_key
           sc_rollup_address
           ()
    in
    if JSON.as_list games <> [] then conflict_detected := true ;
    let* loser_bond = frozen_bond loser_key in
    if !conflict_detected && Tez.(loser_bond = zero) then return ()
    else if level > final_level then return ()
    else
      let* () = Client.bake_for_and_wait client in
      let* () = Lwt_unix.sleep 0.1 in
      drive ()
  in
  let* () = drive () in
  if not !conflict_detected then
    Test.fail "Honest node did not detect the conflict over the DAL page import" ;
  Log.info "[step 7] conflict detected; checking stake outcomes" ;
  (* Crime does not pay: the honest participant keeps its full stake, the loser's
     frozen bond is slashed to zero. *)
  let* {stake_amount; _} = Sc_rollup_helpers.get_sc_rollup_constants client in
  let* honest_bond = frozen_bond honest_key in
  let* loser_bond = frozen_bond loser_key in
  Check.(
    (honest_bond = stake_amount)
      Tez.typ
      ~error_msg:"expecting the honest participant's stake = %R, got %L") ;
  Check.(
    (loser_bond = Tez.zero)
      Tez.typ
      ~error_msg:"expecting the loser's bond to be slashed to %R, got %L") ;
  (* The honest node did not crash: it still answers a state-hash query. *)
  let* _state_hash =
    Sc_rollup_node.RPC.call honest_node
    @@ Sc_rollup_rpc.get_global_block_state_hash ()
  in
  Log.info
    "[step 8] honest kept its stake, loser was slashed, honest node alive" ;
  let* () = Sc_rollup_node.terminate honest_node in
  let* () = Sc_rollup_node.terminate loser_node in
  Zodal_node.terminate dal_a

(* Step 13 — line amplification. An observer that receives only part of a slot's
   square reconstructs the whole square from the ~half a dimension it holds and
   rebroadcasts the missing lines on their topics.

   Topology (mirrors the KZG [dal_amplification.ml] shape, adapted to ZODA's
   pkh-free line topics):

     producer ──▶ 3 attesters ──▶ observer

   - the producer (operator of slot 0) holds the whole square and broadcasts all
     128 lines;
   - each attester peers the producer and, at [dal_topic_coverage = 2],
     subscribes to ~26 of the 64 line topics (rows + columns of its assigned
     indices); relayed to the observer, their union is a strict subset of the 64
     — enough to reconstruct (≥ n = 32 indices ⇒ ≥ 32 rows and ≥ 32 columns) but
     incomplete;
   - the observer peers the attesters (its data source) and the producer *only so
     the producer learns its peer id*; the producer then {b bans} it. The ban
     (blacklist + disconnect) is what makes the topology hold under gossipsub peer
     exchange — without it PX would let the observer discover and connect to the
     producer directly and receive the whole square, needing no reconstruction.
     So the ban is the decisive mechanism the test exercises.

   With the producer unreachable, the observer's only source is the attesters (a
   strict subset), and nothing else holds the missing indices (the producer is
   banned; no other node holds them), so the observer stays incomplete and must
   reconstruct. The [zodal_amplification_done] event is emitted only after the
   re-encoded square matches the on-chain commitment (see [Amplificator]), so it
   attests a correct reconstruction; that the rebroadcast lines then verify is
   covered by the crypto unit tests (`reconstruct` round-trip + `verify_line`).

   Deliberately a *single* reconstructing node: a downstream observer would also
   reconstruct and rebroadcast its result back, completing this observer and
   racing its own amplification away — a second reconstructor makes the outcome
   nondeterministic, so it is left out.

   CI-flakiness guard (read-verify): the committee assignment is pseudo-random
   per pkh, so we read the three attesters' topic assignments and assert their
   union is in [n, 63] — reconstructable yet incomplete. At k = 2 the union is
   ~50 of 64, so this holds with overwhelming probability (P(< 32) ~ 1e-9,
   P(= 64) ~ 1e-7); the assertion fails loudly rather than hanging in the
   astronomically rare bad draw, keeping induced CI flakiness well under the
   ~1/1000 bar. *)
let test_amplification protocol =
  let open Lwt.Syntax in
  let* node, client = init_layer1_with_dal ~dal_topic_coverage:2 protocol in
  let attesters =
    [Constant.bootstrap1; Constant.bootstrap2; Constant.bootstrap3]
  in
  (* Read-verify: the attesters' assigned line-topic indices, unioned, must be a
     strict subset of the 64 of size ≥ n — what the observer can receive over the
     relay, which must be reconstructable (≥ 32) and incomplete (< 64). *)
  let module IS = Set.Make (Int) in
  let n = 32 in
  let* union =
    Lwt_list.fold_left_s
      (fun acc (a : Account.key) ->
        let* json =
          Node.RPC.call node
          @@ RPC.get_chain_block_context_dal_topic_assignment
               ~delegates:[a.public_key_hash]
               ()
        in
        let topics =
          match JSON.as_list json with
          | [entry] -> JSON.(entry |-> "topics" |> as_list |> List.map as_int)
          | l ->
              Test.fail
                "expected one topic_assignment entry per delegate, got %d"
                (List.length l)
        in
        Lwt.return (IS.union acc (IS.of_list topics)))
      IS.empty
      attesters
  in
  let union_size = IS.cardinal union in
  Log.info
    "the 3 attesters cover %d of the 64 line indices (observer receives that \
     many rows and columns over the relay)"
    union_size ;
  Check.((union_size >= n) int)
    ~error_msg:
      "the attesters cover only %L indices (< %R): the observer could not \
       reconstruct — assignments too sparse (astronomically rare at k = 2)" ;
  Check.((union_size < 64) int)
    ~error_msg:
      "the attesters cover all %R indices: the observer would be complete and \
       need no amplification — assignments too dense (astronomically rare at k \
       = 2)" ;
  (* Producer: holds the whole square, broadcasts all 128 lines. *)
  let producer =
    Zodal_node.create_from_l1_node node ~name:"producer" ~operators:[0]
  in
  let* () = Zodal_node.run producer in
  let* publication_commitment =
    Zodal_node.post_slot producer ~slot_index:0 "hello zoda amplification"
  in
  let producer_point = Zodal_node.point producer in
  (* Attesters: each peers the producer, so it feeds them their assigned lines. *)
  let attester_nodes =
    List.map
      (fun (a : Account.key) ->
        Zodal_node.create_from_l1_node
          node
          ~name:("attester-" ^ a.alias)
          ~peers:[producer_point]
          ~attesters:[a.public_key_hash])
      attesters
  in
  let* () = Lwt_list.iter_s Zodal_node.run attester_nodes in
  (* Observer peers the attesters (its data source) and the producer (only so the
     producer learns its peer id, to ban it below). *)
  let observer =
    Zodal_node.create_from_l1_node
      node
      ~name:"observer"
      ~observers:[0]
      ~peers:(producer_point :: List.map Zodal_node.point attester_nodes)
  in
  let amplified = Zodal_node.wait_for_amplification_done observer in
  let* () = Zodal_node.run observer in
  (* Let the observer↔producer connection establish, so the producer knows the
     peer and the ban below hits a live connection (banning a never-seen peer id
     would 404). *)
  let* () = Lwt_unix.sleep 2. in
  (* Ban the observer *on the producer*, so peer exchange cannot give it the whole
     square directly — the ban both disconnects the current connection and
     blacklists the peer id against reconnection. Done before any slot is
     published, so no line has been disseminated yet. *)
  let* observer_id = Zodal_node.read_identity observer in
  let observer_banned =
    Zodal_node.wait_for_disconnection producer ~peer_id:observer_id
  in
  let* () = Zodal_node.ban_peer producer ~peer_id:observer_id in
  let* () = observer_banned in
  Log.info "producer banned the observer" ;
  (* Advance heads so the attesters read their assignment, join their line
     topics, and the meshes graft — all before the broadcast. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Lwt_unix.sleep 2. in
  let* () =
    Zodal_common.Helpers.publish_commitment
      client
      ~source:Constant.bootstrap1.alias
      ~slot_index:0
      ~publication_commitment
  in
  (* Bake the publish block and two more so it finalizes (head-2) and the
     producer broadcasts the slot's lines to the attesters. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* slot_index, lines = amplified in
  Log.info
    "observer reconstructed slot %d and rebroadcast %d lines"
    slot_index
    lines ;
  Check.((slot_index = 0) int) ~error_msg:"amplified slot %L, expected %R" ;
  Check.((lines = 128) int)
    ~error_msg:"observer rebroadcast %L lines, expected %R (2 * 64)" ;
  let* () = Zodal_node.terminate observer in
  let* () = Lwt_list.iter_s Zodal_node.terminate attester_nodes in
  Zodal_node.terminate producer

(* A producer publishes slot 0 on every finalized level and we check that
   publications are attested both BEFORE and AFTER the tz6 consensus-key
   activation — i.e. that DAL availability survives the switch from tz1
   (individual [Attestation] ops carrying [dal_content]) to tz6 (per-slot
   [dal_content] inside an [Xmss_attestations_aggregate]).

   Topology: 5 tz1 bootstrap delegates, four of which switch to a fresh XMSS
   (tz6) consensus key ([bootstrap5] stays tz1), each driven by its own
   [octez-baker] daemon (the production monitor/forge path). The daemons run from
   level 1 against a [~timestamp:Now] genesis so they pace blocks in real
   wall-clock time and it is the daemons — not [bake_for] — that cross the
   activation boundary. DAL wiring is one node per baker key, matching a real
   deployment: a DAL bootstrap node for peer discovery, one producer node
   (observer on slot 0, publishing regularly), and one dedicated attester node
   per delegate — each attached to its own baker daemon. [dal_topic_coverage = 8] is saturating (every delegate covers all line
   topics), so availability is robust: this test checks the tz6/DAL interaction,
   not topic-selection (zoda-agents.md §3), so a saturating coverage is
   deliberate.

   Dynamic lag: a slot published at level [p] may be attested at any [p + lag]
   for [lag] in [attestation_lags] (default [1;2;3;4;5]). We use
   [Dal.is_slot_attested], which reads the exact [lag_index] slice of the
   availability array at every candidate level, so a neighbouring publication
   cannot mask an individual miss. The BEFORE window is sized so all its lag
   levels fall strictly before activation (tz1-attested); the AFTER window starts
   at activation so all its lag levels are past it (tz6-attested). *)
let test_dal_attested_across_tz6_activation protocol =
  let open Lwt.Syntax in
  let consensus_rights_delay = 1 in
  let blocks_per_cycle = 8 in
  let block_time = 6 in
  (* DAL params mirror [init_layer1_with_dal]; the consensus-timing overrides
     (small cycles, fast activation, XMSS-friendly block time) are added on top,
     which that helper does not expose. *)
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Right (protocol, None))
      ([
         (["dal_parametric"; "feature_enable"], `Bool true);
         (["dal_parametric"; "slot_size"], `Int 1024);
         (["dal_parametric"; "page_size"], `Int 15);
         (["dal_parametric"; "number_of_slots"], `Int 4);
         (["dal_parametric"; "dal_topic_coverage"], `Int 8);
         (["dal_parametric"; "attestation_threshold_rows"], `Int 16);
         (["dal_parametric"; "attestation_threshold_cols"], `Int 16);
         (["blocks_per_cycle"], `Int blocks_per_cycle);
         (["cycles_per_voting_period"], `Int 1);
         (["nonce_revelation_threshold"], `Int 1);
         (["minimal_block_delay"], `String (string_of_int block_time));
         (["delay_increment_per_round"], `String "0");
       ]
      |> Protocol.parameters_with_custom_consensus_rights_delay
           ~protocol
           ~consensus_rights_delay)
  in
  let* node, client =
    Client.init_with_protocol
      `Client
      ~protocol
      ~parameter_file
        (* Archive mode: the before-window blocks (levels 6-11) sit ~20 levels
           below the head by the time we inspect them, so a store-pruning node
           404s on their operations (GET /blocks/6/operations) — reproducible in
           multiprocess mode. Keep the sandbox connectivity defaults
           ([Connections 0; Synchronisation_threshold 0]) that [~nodes_args]
           would otherwise replace. *)
      ~nodes_args:
        Node.[Connections 0; Synchronisation_threshold 0; History_mode Archive]
      ()
      ~timestamp:Now
  in
  let* (_ : int) = Node.wait_for_level node 1 in
  (* bootstrap1..4 switch to a fresh tz6 consensus key; bootstrap5 stays tz1. *)
  let* x1 =
    Client.update_fresh_consensus_key ~algo:"xmss" Constant.bootstrap1 client
  in
  let* x2 =
    Client.update_fresh_consensus_key ~algo:"xmss" Constant.bootstrap2 client
  in
  let* x3 =
    Client.update_fresh_consensus_key ~algo:"xmss" Constant.bootstrap3 client
  in
  let* x4 =
    Client.update_fresh_consensus_key ~algo:"xmss" Constant.bootstrap4 client
  in
  (* A DAL bootstrap node provides peer discovery for the now-many DAL nodes. *)
  let dal_bootstrap =
    Zodal_node.create_from_l1_node
      node
      ~name:"zodal-dal-bootstrap"
      ~bootstrap:true
  in
  let* () = Zodal_node.run dal_bootstrap in
  let bootstrap_peer = Zodal_node.point dal_bootstrap in
  (* One producer node publishes slot 0 every finalized level. bootstrap5's (tz1)
     manager key signs the publications — the consensus-key switch does not touch
     manager keys. *)
  let publisher_sk =
    Account.require_unencrypted_secret_key
      ~__LOC__
      Constant.bootstrap5.secret_key
  in
  let dal_prod =
    Zodal_node.create_from_l1_node
      node
      ~name:"zodal-dal-producer"
      ~observers:[0]
      ~peers:[bootstrap_peer]
      ~publish_slots_regularly:(1, 0, publisher_sk)
  in
  let* () = Zodal_node.run dal_prod in
  let producer_peer = Zodal_node.point dal_prod in
  (* Each delegate's consensus key (tz6 for bootstrap1..4, none for the tz1
     bootstrap5). *)
  let consensus_alias_of =
    [
      (Constant.bootstrap1.alias, Some x1.Account.alias);
      (Constant.bootstrap2.alias, Some x2.Account.alias);
      (Constant.bootstrap3.alias, Some x3.Account.alias);
      (Constant.bootstrap4.alias, Some x4.Account.alias);
      (Constant.bootstrap5.alias, None);
    ]
  in
  (* One dedicated attester DAL node per delegate. Each peers to the bootstrap
     node (discovery) and directly to the producer (guaranteed line delivery). *)
  let* wiring =
    Lwt_list.map_s
      (fun (k : Account.key) ->
        let dal =
          Zodal_node.create_from_l1_node
            node
            ~name:("zodal-dal-" ^ k.Account.alias)
            ~peers:[bootstrap_peer; producer_peer]
            ~attesters:[k.public_key_hash]
        in
        let* () = Zodal_node.run dal in
        let delegates =
          match List.assoc k.Account.alias consensus_alias_of with
          | Some consensus_alias -> [consensus_alias; k.Account.alias]
          | None -> [k.Account.alias]
        in
        Lwt.return (k.Account.alias, delegates, dal))
      (Array.to_list Account.Bootstrap.keys)
  in
  (* Warm-up: a few synchronous blocks let each attester node read its
     assignment, discover the producer and graft its line-topic meshes, and land
     the four [update_consensus_key] operations — all before the daemons take
     over. The warm-up is short so the head timestamp stays close to wall-clock
     and the daemons do not idle waiting for it to catch up. *)
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Client.bake_for_and_wait client ~keys:[] in
  let* () = Lwt_unix.sleep 4. in
  (* One baker daemon per delegate, each attached to that delegate's own DAL
     attester node; bootstrap1..4 use their tz6 consensus keys after activation,
     bootstrap5 stays tz1. Regression assertion: the DAL dedup cache must not
     emit [dal_cache_update_error] (the "Committee not found" / dedup-cache
     failures); fail the moment any baker does. *)
  let* (_ : Agnostic_baker.t list) =
    Lwt_list.map_s
      (fun (alias, delegates, dal) ->
        let baker =
          Agnostic_baker.create
            ~name:("zodal-baker-" ^ alias)
            ~delegates
            ~dal_node_rpc_endpoint:(Zodal_node.as_rpc_endpoint dal)
            node
            client
        in
        Agnostic_baker.on_event baker (fun (event : Agnostic_baker.event) ->
            if String.starts_with ~prefix:"dal_cache_update_error" event.name
            then
              Test.fail
                "baker %s emitted a DAL dedup-cache error (%s): %s"
                alias
                event.name
                (JSON.encode event.value)) ;
        let* () = Agnostic_baker.run baker in
        Lwt.return baker)
      wiring
  in
  let* parameters = Dal.Parameters.from_client client in
  let to_attested_levels =
    Dal.to_attested_levels ~protocol ~dal_parameters:parameters
  in
  (* [max_lag] via the helper (published_level 0 => attested levels = the lags),
     avoiding a direct record-field access. *)
  let max_lag =
    to_attested_levels ~published_level:0
    |> List.map (fun (level, _, _, _) -> level)
    |> List.fold_left max 0
  in
  let activation_level =
    (blocks_per_cycle * (consensus_rights_delay + 1)) + 1
  in
  (* Windows (a slot published at [p] is attested at some [p + lag]):
     - BEFORE: [p + max_lag < activation_level] => all lag levels tz1-attested;
     - AFTER:  [p >= activation_level] => all lag levels tz6-attested. *)
  let before_lo = 6 and before_hi = activation_level - 1 - max_lag in
  let after_lo = activation_level and after_hi = activation_level + 6 in
  (* Drive the daemons until every AFTER-window publication is fully lagged in. *)
  let* (_ : int) = Node.wait_for_level node (after_hi + max_lag + 1) in
  Log.info
    "reached target; activation_level = %d, max_lag = %d, before = [%d,%d], \
     after = [%d,%d]"
    activation_level
    max_lag
    before_lo
    before_hi
    after_lo
    after_hi ;
  (* A slot-0 publication is an applied [dal_publish_commitment] (manager op, 4th
     validation pass) with [slot_index = 0]. *)
  let slot0_published_at level =
    let* operations =
      Node.RPC.call node
      @@ RPC.get_chain_block_operations ~block:(string_of_int level) ()
    in
    Lwt.return
    @@ List.exists
         (fun op ->
           JSON.(op |-> "contents" |> as_list)
           |> List.exists (fun content ->
                  JSON.(content |-> "kind" |> as_string)
                  = "dal_publish_commitment"
                  && JSON.(content |-> "slot_header" |-> "slot_index" |> as_int)
                     = 0
                  && JSON.(
                       content |-> "metadata" |-> "operation_result"
                       |-> "status" |> as_string)
                     = "applied"))
         JSON.(operations |=> 3 |> as_list)
  in
  let rec collect lo hi acc =
    if lo > hi then Lwt.return (List.rev acc)
    else
      let* published = slot0_published_at lo in
      collect (lo + 1) hi (if published then lo :: acc else acc)
  in
  let* before_pubs = collect before_lo before_hi [] in
  let* after_pubs = collect after_lo after_hi [] in
  Check.((List.length before_pubs >= 3) int)
    ~error_msg:
      "only %L slot-0 publications before the tz6 activation (expected >= %R): \
       the producer did not publish continuously" ;
  Check.((List.length after_pubs >= 3) int)
    ~error_msg:
      "only %L slot-0 publications after the tz6 activation (expected >= %R): \
       the producer did not publish continuously" ;
  let endpoint = Node.as_rpc_endpoint node in
  let all_pubs = before_pubs @ after_pubs in
  let attested_levels =
    List.concat_map
      (fun p ->
        List.map
          (fun (level, _, _, _) -> level)
          (to_attested_levels ~published_level:p))
      all_pubs
    |> List.sort_uniq Int.compare
  in
  let* slot_availabilities =
    Dal.collect_slot_availabilities node ~attested_levels
  in
  let check_all ~phase pubs =
    Lwt_list.iter_s
      (fun published_level ->
        let* attested =
          Dal.is_slot_attested
            ~endpoint
            ~published_level
            ~slot_index:0
            ~to_attested_levels
            slot_availabilities
        in
        if not attested then
          Test.fail
            "slot 0 published at level %d (%s the tz6 activation) was not \
             attested at any of its lag levels"
            published_level
            phase ;
        Lwt.return_unit)
      pubs
  in
  let* () = check_all ~phase:"before" before_pubs in
  let* () = check_all ~phase:"after" after_pubs in
  Log.info
    "DAL availability held across tz6 activation: %d publications attested \
     before, %d after"
    (List.length before_pubs)
    (List.length after_pubs) ;
  unit

let register ~protocols =
  Protocol.register_test
    ~__FILE__
    ~title:
      "Testing ZODA DAL slots attested across the tz6 activation boundary \
       (producer + baker daemons)"
    ~tags:
      [
        "zodal";
        "dal";
        "consensus_key";
        "xmss";
        "tz6";
        "baker";
        "daemon";
        "attest";
        "activation";
        "dal_across_activation";
      ]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol ->
      [Constant.octez_zodal_node; Constant.octez_agnostic_baker])
    test_dal_attested_across_tz6_activation
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL node serves a slot's raw pages"
    ~tags:["zodal"; "dal"; "node"; "rollup"; "page"; "serve"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_node_serves_slot_pages
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL non-producer node serves pages via reconstruction"
    ~tags:["zodal"; "dal"; "node"; "rollup"; "page"; "serve"; "reconstruct"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_non_producer_serves_slot_pages
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL producer serves pages after cache eviction"
    ~tags:["zodal"; "dal"; "node"; "page"; "serve"; "payload"; "eviction"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_producer_serves_after_eviction
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL rollup consumes a slot page end-to-end"
      (* Un-gated by the ZODA rollup-node DAL port (KZG->ZODA, M3): the shell
         [Octez_smart_rollup.Dal.Commitment] is now a crypto-agnostic opaque byte
         blob, so the rollup node no longer crashes decoding the on-chain ZODA
         commitment (two BLAKE roots) as a KZG BLS12-381 G1 point. Its full
         reveal path (publish → disseminate → attest → available → rollup reveals
         the page) now runs end-to-end. Requires a multiprocess-capable
         environment (see [dal-pq-notes/rollup-node-dal-port.md]). *)
    ~tags:["zodal"; "dal"; "rollup"; "reveal"; "page"; "e2e"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol ->
      [
        Constant.octez_zodal_node;
        Constant.octez_smart_rollup_node;
        Constant.smart_rollup_installer;
        Constant.WASM.dal_echo_kernel;
      ])
    test_rollup_consumes_dal_page
    protocols ;
  let register_refutation ~att_label ~attestation_status ~pos_label
      ~import_position ~prio_label ~priority =
    Protocol.register_test
      ~__FILE__
      ~title:
        (Format.sprintf
           "Testing ZODA DAL-page refutation game (%s, %s, %s; honest wins, \
            loser slashed)"
           att_label
           pos_label
           prio_label)
      ~tags:
        [
          "zodal";
          "dal";
          "rollup";
          "refutation";
          "page";
          "e2e";
          att_label;
          pos_label;
          prio_label;
        ]
      ~supports:(Protocol.From_protocol 026)
      ~uses:(fun _protocol ->
        [
          Constant.octez_zodal_node;
          Constant.octez_smart_rollup_node;
          Constant.WASM.echo_dal_reveal_pages;
        ])
      (test_refutation_dal_page ~attestation_status ~import_position ~priority)
      protocols
  in
  (* Inbox-level sweep — attested slot, honest priority, nine flip positions
     around the publish / attest / TTL import-validity boundaries (the KZG
     anchor's inbox dimension). *)
  List.iter
    (fun (pos_label, import_position) ->
      register_refutation
        ~att_label:"attested"
        ~attestation_status:`Attested
        ~pos_label
        ~import_position
        ~prio_label:"honest_priority"
        ~priority:`Priority_honest)
    [
      ("before_publish", `Before_publish);
      ("at_publish", `At_publish);
      ("after_publish", `After_publish);
      ("before_attest", `Before_attest);
      ("at_attest", `At_attest);
      ("after_attest", `After_attest);
      ("before_ttl", `Before_ttl);
      ("at_ttl", `At_ttl);
      ("after_ttl", `After_ttl);
    ] ;
  (* Remaining dimensions at the canonical [at_attest] position: the unattested
     non-confirmation case, and both attestation statuses under loser priority. *)
  List.iter
    (fun (att_label, attestation_status, prio_label, priority) ->
      register_refutation
        ~att_label
        ~attestation_status
        ~pos_label:"at_attest"
        ~import_position:`At_attest
        ~prio_label
        ~priority)
    [
      ("unattested", `Unattested, "honest_priority", `Priority_honest);
      ("attested", `Attested, "loser_priority", `Priority_loser);
      ("unattested", `Unattested, "loser_priority", `Priority_loser);
    ] ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL two small bakers attest a slot to availability"
    ~tags:["zodal"; "dal"; "baker"; "attest"; "availability"; "multibaker"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_two_small_bakers_attest
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:
      "Testing ZODA DAL two small bakers attest a slot to availability (baker \
       daemons)"
    ~tags:
      [
        "zodal"; "dal"; "baker"; "attest"; "availability"; "multibaker"; "daemon";
      ]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol ->
      [Constant.octez_zodal_node; Constant.octez_agnostic_baker])
    test_two_small_bakers_attest_with_daemons
    protocols ;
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
    ~title:"Testing ZODA DAL node publishes a commitment with a tz5 key"
    ~tags:["zodal"; "dal"; "node"; "publish"; "tz5"; "mldsa44"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_node_publishes_commitment_tz5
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
    ~title:
      "Testing ZODA DAL node prunes old lines on a floor decoupled from \
       validation"
    ~tags:["zodal"; "dal"; "store"; "prune"; "gc"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_prune_old_lines
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL node bounds its in-memory slot cache"
    ~tags:["zodal"; "dal"; "cache"; "prune"; "gc"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_prune_old_slot_cache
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
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL committee-driven subscription"
    ~tags:["zodal"; "dal"; "node"; "subscription"; "committee"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_committee_driven_subscription
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL node serves multiple slots"
    ~tags:["zodal"; "dal"; "node"; "subscription"; "multislot"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_serves_multiple_slots
    protocols ;
  List.iter
    (fun (label, variant) ->
      Protocol.register_test
        ~__FILE__
        ~title:
          (Format.sprintf
             "Testing ZODA DAL cross-cycle topic assignment (%s)"
             label)
        ~tags:["zodal"; "dal"; "committee"; "cross_cycle"; label]
        ~supports:(Protocol.From_protocol 026)
        ~uses:(fun _protocol -> [])
        (test_cross_cycle_assignment variant)
        protocols)
    [
      ("transfer", `Large_transfer);
      ("add_baker", `Add_baker);
      ("remove_baker", `Remove_baker);
    ] ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL cross-cycle pre-subscription"
    ~tags:["zodal"; "dal"; "node"; "subscription"; "cross_cycle"; "presub"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_pre_subscription_across_cycle
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL cross-cycle line assignment (committee level)"
    ~tags:["zodal"; "dal"; "committee"; "cross_cycle"; "line_assignment"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_line_assignment_committee_level
    protocols ;
  Protocol.register_test
    ~__FILE__
    ~title:"Testing ZODA DAL line amplification (observer reconstructs)"
    ~tags:["zodal"; "dal"; "amplification"; "observer"; "reconstruct"]
    ~supports:(Protocol.From_protocol 026)
    ~uses:(fun _protocol -> [Constant.octez_zodal_node])
    test_amplification
    protocols
