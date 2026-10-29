(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — gossip message validation (ZODA step 8)
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      [Message_validation.validate] accepts an honest line (carried on
                 the virtual topic π maps to its physical index, step 9-c) / proof
                 vector against the cached on-chain publication bundle and rejects every
                 mismatch (tampered cell, forged Merkle path, wrong π coordinates,
                 wrong commitment, cross-slot publication bundle, kind/content disagreement);
                 returns [`Unknown] when the publication bundle is not cached yet, and admits
                 the identifier-only pre-check once it is. Also pins the
                 gossip-retention relationship: the publication-bundle retention
                 window covers a slot's attestation window yet expires within the
                 gossipsub seen-message window, so a re-delivered stale line is
                 dropped ([`Outdated]) rather than re-amplified. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

let random_slot ?(seed = 1) () =
  let state = Random.State.make [|seed|] in
  Cryptobox.Internal_for_tests.generate_slot t ~state

let encode_ok slot =
  match Cryptobox.encode t slot with Ok r -> r | Error _ -> assert false

let extract enc ~kind ~index =
  match Cryptobox.extract_line enc ~kind ~index with
  | Ok line -> line
  | Error (`Index_out_of_range s) -> Alcotest.failf "extract_line: %s" s

(* The (level, slot index) the messages under test are published at. *)
let level = 42l

let slot_index = 3

(* The shownet's [dal_attestation_lag]; also the lag the node serves attesters
   at. A unit test cannot read protocol parameters, so it is hardcoded (an
   assumption, not a live value). *)
let attestation_lag = 5

(* A publication bundle cache holding a single publication bundle at [(level, slot_index)]. *)
let publish pc =
  let p = Published_commitments.create () in
  Published_commitments.add p ~level ~slot_index pc ;
  p

let line_mid ~commitment ~kind ~index =
  Types.Message_id.
    {commitment; level; slot_index; content = Line_id {kind; index}}

let proof_vecs_mid ~commitment =
  Types.Message_id.{commitment; level; slot_index; content = Proof_vecs_id}

let verdict_str = function
  | `Valid -> "Valid"
  | `Invalid -> "Invalid"
  | `Unknown -> "Unknown"
  | `Outdated -> "Outdated"

let expect msg expected verdict =
  Alcotest.(check string) msg (verdict_str expected) (verdict_str verdict)

(* Finalized level for the common case: [0], so the derived freshness floor
   ([finalized - publication_bundle_retention]) sits below every message level under test and
   no message is ever deemed aged-out (the [`Outdated] path has its own test). *)
let finalized = ref 0l

(* The commitment (both roots) of a publication bundle. *)
let commitment_of (pc : Cryptobox.publication_commitment) =
  pc.Cryptobox.commitment

(* The per-slot permutation π (step 9-b): a virtual line topic [t] carries the
   physical line π(t). The validator (step 9-c) accepts a line announced on
   virtual topic [index] iff its physical index is π(index). [lines_per_topic = 1]
   so the number of topics is the number of rows. *)
let number_of_topics = Cryptobox.number_of_rows t

let pi pc = Topic_permutation.permutation (commitment_of pc) ~number_of_topics

(* The physical line index carried by virtual topic [topic] of [pc]'s slot. *)
let physical pc topic = pi pc topic

(* The honest line on virtual topic [topic] of [pc]'s slot: the physical line at
   π(topic). *)
let honest_line enc pc ~kind ~topic =
  extract enc ~kind ~index:(physical pc topic)

(* The virtual topic of [pc]'s slot whose physical line is [phys] (i.e. π⁻¹). *)
let topic_of_physical pc phys =
  let pi = pi pc in
  let rec find t =
    if t >= number_of_topics then
      Alcotest.failf "no virtual topic maps to physical line %d" phys
    else if pi t = phys then t
    else find (t + 1)
  in
  find 0

(* An honest row carried on its assigned virtual topic (the physical line π(0)),
   with a matching identifier and the publication bundle cached, is valid. *)
let test_honest_line_valid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = honest_line enc pc ~kind:Cryptobox.Row ~topic:0 in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "honest line is Valid"
    `Valid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* The identifier-only pre-check (no payload) must admit the message once its
   publication bundle is known — this is the gating fixed after the first step-8 wiring. *)
let test_id_only_bundle_known_valid () =
  let _enc, pc, _pv = encode_ok (random_slot ()) in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "id-only with known publication bundle is Valid"
    `Valid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message_id
       ())

(* No publication bundle cached for the publication: defer (so it is retried), do not reject. *)
let test_bundle_absent_unknown () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let empty = Published_commitments.create () in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "absent publication bundle is Unknown"
    `Unknown
    (Message_validation.validate
       t
       empty
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* The identifier's commitment does not match the cached publication row-root. *)
let test_commitment_mismatch_invalid () =
  let enc_a, pc_a, _pv_a = encode_ok (random_slot ~seed:1 ()) in
  let _enc_b, pc_b, _pv_b = encode_ok (random_slot ~seed:2 ()) in
  let line = extract enc_a ~kind:Cryptobox.Row ~index:0 in
  let published = publish pc_a in
  (* Identifier announces slot B's row-root, but the cache holds slot A's. *)
  let message_id =
    line_mid ~commitment:(commitment_of pc_b) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "commitment mismatch is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* A corrupted cell makes the Merkle check fail (the coordinates match, so the
   π check passes and the line reaches [verify_line]). *)
let test_tampered_cell_invalid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let phys = physical pc 0 in
  let line = extract enc ~kind:Cryptobox.Row ~index:phys in
  let cells, path = Cryptobox.Internal_for_tests.line_parts line in
  let bad = Bytes.copy cells in
  Bytes.set bad 0 (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
  let tampered =
    Cryptobox.Internal_for_tests.make_line
      Cryptobox.Row
      ~index:phys
      ~cells:bad
      ~path
  in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "tampered cell is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line tampered)
       ~message_id
       ())

(* A forged Merkle path makes the inclusion check fail (coordinates match, so the
   line reaches [verify_line]). *)
let test_forged_path_invalid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let phys = physical pc 0 in
  let line = extract enc ~kind:Cryptobox.Row ~index:phys in
  let cells, path = Cryptobox.Internal_for_tests.line_parts line in
  let bad_path = Bytes.copy path in
  if Bytes.length bad_path > 0 then
    Bytes.set bad_path 0 (Char.chr (Char.code (Bytes.get bad_path 0) lxor 0xff)) ;
  let tampered =
    Cryptobox.Internal_for_tests.make_line
      Cryptobox.Row
      ~index:phys
      ~cells
      ~path:bad_path
  in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "forged path is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line tampered)
       ~message_id
       ())

(* The carried line must be the one the announced topic maps to under π, and of
   the announced kind. *)
let test_wrong_coordinates_invalid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = honest_line enc pc ~kind:Cryptobox.Row ~topic:0 in
  let published = publish pc in
  (* The honest topic-0 line (physical π(0)) announced under virtual topic 1: π
     is a bijection, so π(1) ≠ π(0) and the coordinates do not match. *)
  let wrong_index =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:1
  in
  expect
    "wrong index is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line line)
       ~message_id:wrong_index
       ()) ;
  (* ... and under the wrong kind. *)
  let wrong_kind =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Col ~index:0
  in
  expect
    "wrong kind is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line line)
       ~message_id:wrong_kind
       ())

(* An honest line of slot A, announced under the virtual topic of slot B that
   maps to its physical index (so the π coordinate check passes), but verified
   against slot B's cached publication bundle: the Merkle check against the wrong roots fails. *)
let test_cross_slot_bundle_invalid () =
  let enc_a, pc_a, _pv_a = encode_ok (random_slot ~seed:1 ()) in
  let _enc_b, pc_b, _pv_b = encode_ok (random_slot ~seed:2 ()) in
  let phys_a = physical pc_a 0 in
  let line_a = extract enc_a ~kind:Cryptobox.Row ~index:phys_a in
  let published = publish pc_b in
  (* Pick B's virtual topic carrying the same physical index, so the coordinates
     match and the failure is the Merkle check, not the π check. *)
  let topic_b = topic_of_physical pc_b phys_a in
  let message_id =
    line_mid ~commitment:(commitment_of pc_b) ~kind:Cryptobox.Row ~index:topic_b
  in
  expect
    "line verified against another slot's publication bundle is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line line_a)
       ~message_id
       ())

(* Honest proof vectors hash to the on-chain proof digest. *)
let test_honest_proof_vecs_valid () =
  let _enc, pc, pv = encode_ok (random_slot ()) in
  let published = publish pc in
  let message_id = proof_vecs_mid ~commitment:(commitment_of pc) in
  expect
    "honest proof vectors are Valid"
    `Valid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Proof_vecs pv)
       ~message_id
       ())

(* Proof vectors from another slot do not match the cached proof digest. *)
let test_wrong_proof_vecs_invalid () =
  let _enc_a, pc_a, _pv_a = encode_ok (random_slot ~seed:1 ()) in
  let _enc_b, _pc_b, pv_b = encode_ok (random_slot ~seed:2 ()) in
  let published = publish pc_a in
  let message_id = proof_vecs_mid ~commitment:(commitment_of pc_a) in
  expect
    "foreign proof vectors are Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Proof_vecs pv_b)
       ~message_id
       ())

(* The message kind must agree with its identifier's content. *)
let test_kind_content_mismatch_invalid () =
  let enc, pc, pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let published = publish pc in
  (* A line carried under a proof-vectors identifier. *)
  let as_proof_vecs = proof_vecs_mid ~commitment:(commitment_of pc) in
  expect
    "line under a Proof_vecs id is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Line line)
       ~message_id:as_proof_vecs
       ()) ;
  (* Proof vectors carried under a line identifier. *)
  let as_line =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "proof vectors under a Line id are Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~attestation_lag
       finalized
       ~message:(Types.Message.Proof_vecs pv)
       ~message_id:as_line
       ())

(* A message for a publication below the derived freshness floor is [`Outdated]
   (its publication bundle is gone, so it can never be verified), not [`Unknown] (kept for
   retry). *)
let test_aged_out_outdated () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = honest_line enc pc ~kind:Cryptobox.Row ~topic:0 in
  let empty = Published_commitments.create () in
  (* A finalized level far enough ahead that the freshness floor [finalized -
     publication_bundle_retention] is strictly above the message's level [level]. *)
  let aged = ref (Int32.add level 100l) in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "aged-out message is Outdated"
    `Outdated
    (Message_validation.validate
       t
       empty
       ~attestation_lag
       aged
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* The freshness floor is decided from the message level alone, {e before} the
   publication bundle is looked up — so an aged-out message is [`Outdated] even when its
   publication bundle is {e still cached} (as an operator retaining a produced slot for the
   refutation window would keep it). This pins the decoupling of the gossip
   freshness policy from the publication bundle cache's retention: without it, the [Some]
   branch (which has no level check) would re-verify and accept the old line the
   moment its publication bundle is kept for any reason. *)
let test_aged_out_with_bundle_present_outdated () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = honest_line enc pc ~kind:Cryptobox.Row ~topic:0 in
  (* The publication bundle IS cached (unlike {!test_aged_out_outdated}, which uses an empty
     cache): the verdict must still be [`Outdated], from the level alone. *)
  let published = publish pc in
  let aged = ref (Int32.add level 100l) in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "aged-out message with a still-cached publication bundle is Outdated"
    `Outdated
    (Message_validation.validate
       t
       published
       ~attestation_lag
       aged
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* ----- Gossip-retention regression (seen-window vs publication bundle retention) --------

   The gossipsub automaton dedups a message-id in its "seen" cache for
   [seen_history_length] heartbeat ticks (gs_default_parameters.ml). Once the id
   is evicted, a re-delivered copy is treated as new and re-validated — and, if
   accepted, re-stored and re-broadcast (the automaton's [Route_message] path).
   The node must therefore have aged the slot past its publication-bundle
   retention by the time the seen-cache lapses, so [Message_validation.validate]
   returns [`Outdated] and drops the copy instead of re-amplifying it (the gossip
   storm seen with the former 256-level retention). The tests below pin that
   relationship by exercising the real validator at the head where the seen-cache
   lapses; they fail if [publication_bundle_retention] is made too large, or
   [seen_history_length] too small. *)

(* The gossip "seen" window, in heartbeat ticks; read live so shrinking it trips
   the test. *)
let seen_history_length =
  Tezos_zodal_node_gossipsub_lib.Gs_default_parameters.Limits
  .seen_history_length

(* The gossip heartbeat interval, in seconds, read live from the node's gossipsub
   defaults so a change there trips this test. A level spans
   [block_delay_s / heartbeat_s] heartbeats, so the seen window covers
   [seen_window_levels] levels of chain progress. *)
let heartbeat_s =
  Types.Span.to_int_s
    Tezos_zodal_node_gossipsub_lib.Gs_default_parameters.Limits
    .heartbeat_interval

(* The shownet block delay ([minimal_block_delay]) and [attestation_lag] (above)
   are protocol parameters the node only learns at runtime via RPC; a unit test
   cannot read them without depending on the protocol, so they are hardcoded as
   the shownet's current values. They are assumptions, not live values: a drift
   in either (e.g. much slower blocks, or a larger lag, eroding the margin) is
   not caught here. *)
let block_delay_s = 6

let seen_window_levels = seen_history_length * heartbeat_s / block_delay_s

(* The live retention window the daemon uses (= [attestation_lag + slack]).
   Read from the leaf {!Window} module rather than {!Daemon}: pulling [Daemon]
   into the unified tezt runner would link the node's gossip stack (and its
   [dal.gs] event / [dal_p2p_message] encoding registrations), clashing with the
   KZG node's identical registrations. *)
let publication_bundle_retention =
  Int32.to_int (Window.publication_bundle_retention ~attestation_lag)

(* The verdict the node returns for [line]/[message_id] when the chain's finalized
   level is [finalized], with the publication bundle cache GC'd exactly as {!Daemon}'s per-head
   [cache_publication_bundles_and_gc] leaves it (publication bundle retained iff the slot is within
   [publication_bundle_retention] of [finalized]) and the validator handed the same [finalized]
   level it reads, from which it derives that very floor. *)
let verdict_at pc line message_id ~finalized =
  let publication_bundle_floor =
    Int32.sub finalized (Int32.of_int publication_bundle_retention)
  in
  let published = publish pc in
  Published_commitments.gc published ~below_level:publication_bundle_floor ;
  Message_validation.validate
    t
    published
    ~attestation_lag
    (ref finalized)
    ~message:(Types.Message.Line line)
    ~message_id
    ()

(* A line first received when its publication finalizes (head [L+2], so
   [finalized = L]) is accepted; by the time a duplicate could escape the gossip
   seen-cache — [seen_window_levels] levels later — the slot has aged past
   [publication_bundle_retention], so the same line is now [`Outdated] (dropped). The second
   verdict is the one that, were it [`Valid]/[`Unknown], would let the node
   re-store and re-broadcast the stale line and re-seed the gossip storm. *)
let test_seen_window_outlasts_retention () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = honest_line enc pc ~kind:Cryptobox.Row ~topic:0 in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "first delivery (publication just finalized) is accepted"
    `Valid
    (verdict_at pc line message_id ~finalized:level) ;
  let redelivery_finalized =
    Int32.add level (Int32.of_int seen_window_levels)
  in
  expect
    "re-delivery after the seen-cache lapses is Outdated (dropped, not \
     re-amplified)"
    `Outdated
    (verdict_at pc line message_id ~finalized:redelivery_finalized)

(* The retention window must (i) cover a slot's whole attestation window — else
   lines still needed to attest are dropped — and (ii) end shortly after, so
   stale lines do not linger. Both checks are independent of block time. *)
let test_retention_window_bounds () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = honest_line enc pc ~kind:Cryptobox.Row ~topic:0 in
  let message_id =
    line_mid ~commitment:(commitment_of pc) ~kind:Cryptobox.Row ~index:0
  in
  (* Still within the attestation window ([L + attestation_lag]): accepted. *)
  expect
    "line is still accepted at the latest attestation level"
    `Valid
    (verdict_at
       pc
       line
       message_id
       ~finalized:(Int32.add level (Int32.of_int attestation_lag))) ;
  (* One level past the retention window: aged out. *)
  expect
    "line is Outdated one level past the retention window"
    `Outdated
    (verdict_at
       pc
       line
       message_id
       ~finalized:
         (Int32.add level (Int32.of_int (publication_bundle_retention + 1))))

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node message validation"
    [
      ( "message validation",
        [
          Alcotest.test_case "honest line is valid" `Quick test_honest_line_valid;
          Alcotest.test_case
            "id-only pre-check with known publication bundle"
            `Quick
            test_id_only_bundle_known_valid;
          Alcotest.test_case
            "absent publication bundle is unknown"
            `Quick
            test_bundle_absent_unknown;
          Alcotest.test_case
            "commitment mismatch is invalid"
            `Quick
            test_commitment_mismatch_invalid;
          Alcotest.test_case
            "tampered cell is invalid"
            `Quick
            test_tampered_cell_invalid;
          Alcotest.test_case
            "forged path is invalid"
            `Quick
            test_forged_path_invalid;
          Alcotest.test_case
            "wrong coordinates are invalid"
            `Quick
            test_wrong_coordinates_invalid;
          Alcotest.test_case
            "cross-slot publication bundle is invalid"
            `Quick
            test_cross_slot_bundle_invalid;
          Alcotest.test_case
            "honest proof vectors are valid"
            `Quick
            test_honest_proof_vecs_valid;
          Alcotest.test_case
            "wrong proof vectors are invalid"
            `Quick
            test_wrong_proof_vecs_invalid;
          Alcotest.test_case
            "kind/content mismatch is invalid"
            `Quick
            test_kind_content_mismatch_invalid;
          Alcotest.test_case
            "aged-out message is outdated"
            `Quick
            test_aged_out_outdated;
          Alcotest.test_case
            "aged-out message with cached publication bundle is outdated"
            `Quick
            test_aged_out_with_bundle_present_outdated;
          Alcotest.test_case
            "seen-window outlasts publication bundle retention"
            `Quick
            test_seen_window_outlasts_retention;
          Alcotest.test_case
            "retention window covers attestation, drops after"
            `Quick
            test_retention_window_bounds;
        ] );
    ]
