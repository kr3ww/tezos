(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Crypto
    Invocation:   dune exec src/lib_crypto/test/main.exe
    Subject:      The XMSS aggregate-signature wrapper
                  ({!Xmss.aggregate}, {!Xmss.verify_aggregate}) layered on
                  top of leanMultisig: per-signer-message/per-signer-slot
                  aggregation, the wrapper's malformed-signature guard, and
                  aggregated proof (de)serialisation. *)

module Xmss = Signature.Xmss

(* Generate a key pair valid over [slot_start..slot_end] and sign [msg] at
   [slot], returning the [(public_key, signature, message)] triple the
   aggregate wrapper consumes. [i] only varies the seed so distinct signers
   get distinct keys. *)
let signer ~i ~slot ~slot_start ~slot_end msg =
  let seed = Bytes.make 24 (Char.chr (Char.code 'a' + i)) in
  let _pkh, pk, sk = Xmss.generate_key ~seed ~slot_start ~slot_end () in
  (pk, Xmss.sign ~slot sk msg, msg)

(* A signature shorter than a serialised XMSS signature must be rejected up
   front, without invoking the prover. *)
let test_malformed_signature_is_rejected () =
  let _pkh, pk, sk = Xmss.generate_key ~slot_start:0l ~slot_end:15l () in
  let message = Bytes.make 16 'm' in
  let truncated = Bytes.sub (Xmss.sign ~slot:0l sk message) 0 4 in
  match Xmss.aggregate [(pk, truncated, message)] with
  | None -> ()
  | Some _ -> Alcotest.failf "aggregate accepted a malformed signature"

(* Full round trip with a message shared by every signer: aggregating valid
   signatures yields a proof that verifies for the returned (pubkey, message)
   pairs and fails for tampered inputs. Marked [`Slow] because recursive
   aggregation runs the zkVM prover. *)
let test_aggregate_shared_message () =
  let message = Bytes.make 16 'm' in
  let pk_sig_msgs =
    Stdlib.List.init 2 (fun i ->
        signer ~i ~slot:3l ~slot_start:0l ~slot_end:15l message)
  in
  let proof =
    match Xmss.aggregate pk_sig_msgs with
    | Some p -> p
    | None -> Alcotest.failf "aggregate failed on valid signatures"
  in
  (* verify_aggregate re-derives the canonical order itself, so the caller
     just supplies the (pubkey, message) pairs it already holds. *)
  let pairs = List.map (fun (pk, _sig, msg) -> (pk, msg)) pk_sig_msgs in
  Alcotest.(check bool)
    "aggregated proof verifies"
    true
    (Xmss.verify_aggregate pairs proof) ;
  let tampered = List.map (fun (pk, _msg) -> (pk, Bytes.make 16 'x')) pairs in
  Alcotest.(check bool)
    "verification fails on a different message"
    false
    (Xmss.verify_aggregate tampered proof)

(* The new capability: signers may sign distinct messages at distinct slots in
   the same aggregate, and the proof still verifies for the matching
   (pubkey, message) pairs. *)
let test_aggregate_distinct_messages () =
  let pk_sig_msgs =
    [
      signer ~i:0 ~slot:1l ~slot_start:0l ~slot_end:15l (Bytes.make 16 'a');
      signer ~i:1 ~slot:7l ~slot_start:0l ~slot_end:15l (Bytes.make 16 'b');
      signer ~i:2 ~slot:4l ~slot_start:0l ~slot_end:15l (Bytes.make 24 'c');
    ]
  in
  let proof =
    match Xmss.aggregate pk_sig_msgs with
    | Some p -> p
    | None ->
        Alcotest.failf "aggregate failed on valid distinct-message signatures"
  in
  let pairs = List.map (fun (pk, _sig, msg) -> (pk, msg)) pk_sig_msgs in
  Alcotest.(check bool)
    "aggregated proof verifies for the distinct messages"
    true
    (Xmss.verify_aggregate pairs proof) ;
  (* verify_aggregate sorts internally, so the pairs may be passed in any
     order — here, reversed. *)
  Alcotest.(check bool)
    "aggregated proof verifies regardless of pair order"
    true
    (Xmss.verify_aggregate (List.rev pairs) proof) ;
  (* Swapping any signer's message breaks verification. *)
  let swapped =
    match pairs with
    | (pk, _msg) :: rest -> (pk, Bytes.make 16 'z') :: rest
    | [] -> []
  in
  Alcotest.(check bool)
    "verification fails when a message is swapped"
    false
    (Xmss.verify_aggregate swapped proof) ;
  (* Aggregated-proof (de)serialisation round trips. *)
  (match
     Xmss.Aggregated_proof.of_bytes_opt (Xmss.Aggregated_proof.to_bytes proof)
   with
  | Some proof' ->
      Alcotest.(check bool)
        "proof survives bytes round trip"
        true
        (Xmss.Aggregated_proof.equal proof proof')
  | None -> Alcotest.failf "of_bytes_opt rejected a freshly serialised proof") ;
  let encoded =
    Data_encoding.Binary.to_bytes_exn Xmss.Aggregated_proof.encoding proof
  in
  let decoded =
    Data_encoding.Binary.of_bytes_exn Xmss.Aggregated_proof.encoding encoded
  in
  Alcotest.(check bool)
    "proof survives data-encoding round trip"
    true
    (Xmss.Aggregated_proof.equal proof decoded)

(* [verify_aggregate] re-derives the canonical pair set via [sort_pairs],
   which collapses exact duplicates. A caller passing the same (pubkey,
   message) pair twice must be rejected rather than silently verified against
   the deduplicated subset, so the pair count cannot be inflated past the
   distinct signers the proof commits to. *)
let test_verify_rejects_duplicate_pairs () =
  let pk_sig_msgs =
    [
      signer ~i:0 ~slot:1l ~slot_start:0l ~slot_end:15l (Bytes.make 16 'a');
      signer ~i:1 ~slot:7l ~slot_start:0l ~slot_end:15l (Bytes.make 16 'b');
    ]
  in
  let proof =
    match Xmss.aggregate pk_sig_msgs with
    | Some p -> p
    | None -> Alcotest.failf "aggregate failed on valid signatures"
  in
  let pairs = List.map (fun (pk, _sig, msg) -> (pk, msg)) pk_sig_msgs in
  (* The honest, duplicate-free pair set still verifies. *)
  Alcotest.(check bool)
    "distinct pair set verifies"
    true
    (Xmss.verify_aggregate pairs proof) ;
  (* Duplicating a pair grows the input past the deduplicated set: rejected. *)
  let with_duplicate =
    match pairs with first :: _ -> first :: pairs | [] -> []
  in
  Alcotest.(check bool)
    "verification fails when a pair is duplicated"
    false
    (Xmss.verify_aggregate with_duplicate proof)

(* [verify_aggregate] is consensus-critical: every node must return the same
   bool for the same (pairs, proof). It draws no OS randomness (challenges are
   Fiat–Shamir draws from the proof transcript) and does only exact field
   arithmetic, so the result must be a pure function of its inputs. This pins
   that purity: the accept verdict and the reject verdict are each stable
   across many repeated calls and across a proof serialisation round trip (the
   form a node receives off the wire). Cross-architecture and thread-count
   invariance are covered by running this under arm64 and under differing
   RAYON_NUM_THREADS. *)
let test_verify_aggregate_deterministic () =
  let pk_sig_msgs =
    [
      signer ~i:0 ~slot:1l ~slot_start:0l ~slot_end:15l (Bytes.make 16 'a');
      signer ~i:1 ~slot:7l ~slot_start:0l ~slot_end:15l (Bytes.make 16 'b');
      signer ~i:2 ~slot:4l ~slot_start:0l ~slot_end:15l (Bytes.make 24 'c');
    ]
  in
  let proof =
    match Xmss.aggregate pk_sig_msgs with
    | Some p -> p
    | None -> Alcotest.failf "aggregate failed on valid signatures"
  in
  let pairs = List.map (fun (pk, _sig, msg) -> (pk, msg)) pk_sig_msgs in
  let tampered = List.map (fun (pk, _msg) -> (pk, Bytes.make 16 'x')) pairs in
  (* Round-trip through bytes so determinism is checked on a decoded proof,
     not only the freshly built one. *)
  let proof' =
    Data_encoding.Binary.of_bytes_exn
      Xmss.Aggregated_proof.encoding
      (Data_encoding.Binary.to_bytes_exn Xmss.Aggregated_proof.encoding proof)
  in
  for _ = 1 to 64 do
    Alcotest.(check bool)
      "accept verdict is stable"
      true
      (Xmss.verify_aggregate pairs proof) ;
    Alcotest.(check bool)
      "accept verdict stable on decoded proof"
      true
      (Xmss.verify_aggregate pairs proof') ;
    Alcotest.(check bool)
      "reject verdict is stable"
      false
      (Xmss.verify_aggregate tampered proof)
  done

let tests =
  [
    ( "xmss_aggregate",
      [
        ( "malformed_signature_is_rejected",
          `Quick,
          test_malformed_signature_is_rejected );
        ("aggregate_shared_message", `Slow, test_aggregate_shared_message);
        ("aggregate_distinct_messages", `Slow, test_aggregate_distinct_messages);
        ( "verify_rejects_duplicate_pairs",
          `Slow,
          test_verify_rejects_duplicate_pairs );
        ( "verify_aggregate_deterministic",
          `Slow,
          test_verify_aggregate_deterministic );
      ] );
  ]
