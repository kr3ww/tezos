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
                  top of leanVM: per-signer-message/per-signer-slot
                  aggregation, the wrapper's malformed-signature guard, and
                  aggregated proof (de)serialisation. *)

module Xmss = Signature.Xmss

(* Generate a key pair valid over [slot_start..slot_end] and sign [msg] at
   [slot], returning the [(public_key, signature, message)] triple the
   aggregate wrapper consumes. [i] only varies the seed so distinct signers
   get distinct keys. *)
let signer ~i ~slot ~slot_start ~slot_end msg =
  let seed = Bytes.make 32 (Char.chr (Char.code 'a' + i)) in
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
   pairs and fails for tampered inputs or a corrupted proof. Marked [`Slow]
   because aggregation runs the zkVM prover. *)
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
    (Xmss.verify_aggregate tampered proof) ;
  (* An empty signer set is never a valid attestation, even against a real
     proof. *)
  Alcotest.(check bool)
    "verification fails on an empty signer set"
    false
    (Xmss.verify_aggregate [] proof) ;
  (* [verify_aggregate] compares the claims before verifying the proof, so a
     proof whose claims match must still fail verification. The claims are
     serialised first and the proof last, so flipping a byte in the middle of
     the encoding corrupts the proof and leaves the claims as they were. Some
     flips do not decode at all; use the first one that does. *)
  let bytes = Xmss.Aggregated_proof.to_bytes proof in
  let mid = Bytes.length bytes / 2 in
  let rec corrupted i =
    if i >= 64 then Alcotest.fail "no corrupted proof decodes"
    else
      let b = Bytes.copy bytes in
      Bytes.set_uint8 b (mid + i) (Bytes.get_uint8 b (mid + i) lxor 0x01) ;
      match Xmss.Aggregated_proof.of_bytes_opt b with
      | Some p -> p
      | None -> corrupted (i + 1)
  in
  Alcotest.(check bool)
    "verification fails on a corrupted proof with the same claims"
    false
    (Xmss.verify_aggregate pairs (corrupted 0))

(* [aggregate] rejects an empty signer set up front, without invoking the
   prover (so this stays [`Quick]). *)
let test_aggregate_empty_is_rejected () =
  match Xmss.aggregate [] with
  | None -> ()
  | Some _ -> Alcotest.failf "aggregate accepted an empty signer set"

(* Signers may sign distinct messages at distinct slots in the same
   aggregate, and the proof still verifies for the matching (pubkey, message)
   pairs. *)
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

(* [verify_aggregate] compares against the claims the proof publishes, which
   are deduplicated. A caller passing the same (pubkey, message) pair twice
   must be rejected rather than silently verified against the deduplicated
   subset, so the pair count cannot be inflated past the distinct signers the
   proof commits to. *)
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

(* Recursive aggregation: a fresh signature is folded into a pre-existing
   aggregate supplied as a [child]. A child proof carries the claims it covers,
   so it is passed as itself and nothing has to be ordered to match it. The
   merged proof must verify over the union of all signers and only that
   union. *)
let test_aggregate_with_children () =
  let child_signers =
    Stdlib.List.init 5 (fun i ->
        signer
          ~i
          ~slot:(Int32.of_int (1 + i))
          ~slot_start:0l
          ~slot_end:15l
          (Bytes.make 16 (Char.chr (Char.code 'a' + i))))
  in
  let child_proof =
    match Xmss.aggregate child_signers with
    | Some p -> p
    | None -> Alcotest.failf "child aggregate failed on valid signatures"
  in
  let child_pairs = List.map (fun (pk, _sig, msg) -> (pk, msg)) child_signers in
  let fresh_signers =
    [signer ~i:5 ~slot:9l ~slot_start:0l ~slot_end:15l (Bytes.make 24 'z')]
  in
  let merged_proof =
    match Xmss.aggregate ~children:[child_proof] fresh_signers with
    | Some p -> p
    | None -> Alcotest.failf "recursive aggregate with a child failed"
  in
  let all_pairs =
    child_pairs @ List.map (fun (pk, _sig, msg) -> (pk, msg)) fresh_signers
  in
  (* Passed reversed, so the check cannot depend on the caller's order. *)
  Alcotest.(check bool)
    "merged proof verifies over the union of child and fresh signers"
    true
    (Xmss.verify_aggregate (List.rev all_pairs) merged_proof) ;
  (* The child signers alone are not the full set the merged proof commits to. *)
  Alcotest.(check bool)
    "merged proof does not verify over the child signers only"
    false
    (Xmss.verify_aggregate child_pairs merged_proof)

let tests =
  [
    ( "xmss_aggregate",
      [
        ( "malformed_signature_is_rejected",
          `Quick,
          test_malformed_signature_is_rejected );
        ("aggregate_empty_is_rejected", `Quick, test_aggregate_empty_is_rejected);
        ("aggregate_shared_message", `Slow, test_aggregate_shared_message);
        ("aggregate_distinct_messages", `Slow, test_aggregate_distinct_messages);
        ( "verify_rejects_duplicate_pairs",
          `Slow,
          test_verify_rejects_duplicate_pairs );
        ("aggregate_with_children", `Slow, test_aggregate_with_children);
      ] );
  ]
