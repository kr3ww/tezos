(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** QCheck property-based tests for the Rocq-extracted validation model.

    Tests correspond directly to theorems proved in the Rocq theories:

      PBT1  soundness            [ValidationProofs.soundness]
            co_valid ops → safe_to_apply ops

      PBT2  consensus_conflict   [ValidationSemantics.validate_op_consensus_conflict_iff]
            duplicate consensus key in a list → validate_all returns VErr

      PBT3  voting_conflict      [ValidationSemantics.validate_op_voting_conflict_iff]
            duplicate voting key in a list → validate_all returns VErr

      PBT4  anonymous_conflict   [ValidationSemantics.validate_op_anonymous_conflict_iff]
            duplicate anonymous key in a list → validate_all returns VErr

      PBT5  manager_conflict     [ValidationSemantics.validate_op_manager_conflict_iff]
            duplicate manager source in a list → validate_all returns VErr

      PBT6  prefix_soundness     [ValidationProofs.soundness_prefix]
            any prefix of a co-valid list is safe to apply

    Run with: [dune exec test/test_validation_model.exe] *)

open BinInt
open ValidationTypes

(* ── Generators ─────────────────────────────────────────────────────────── *)

(** Generate a small integer to use as an operation key or address. *)
let gen_addr = QCheck.Gen.(0 -- 10)

(** Generate a single op_kind (all five constructors; each keyed op uses a
    randomly chosen key from a small domain to provoke conflicts). *)
let gen_op =
  QCheck.Gen.(
    frequency
      [
        (2, map (fun a -> OpConsensus a) gen_addr);
        (2, map (fun a -> OpVoting a) gen_addr);
        (2, map (fun a -> OpAnonymous a) gen_addr);
        (6, map (fun a -> OpManager a) gen_addr);
        (1, return OpNoop);
      ])

(** Generate a list of op_kinds (length 0–12). *)
let gen_ops = QCheck.Gen.(list_size (0 -- 12) gen_op)

(** [make_co_valid n]: produce a co-valid list that contains [n] distinct
    manager sources plus one op of each other kind with distinct per-pass keys.
    No key is repeated within its pass, so validate_all always succeeds. *)
let make_co_valid n =
  let mgr = List.init n (fun i -> OpManager i) in
  (* Use high key values (100+, 200+, 300+) to avoid collisions with managers *)
  mgr @ [OpConsensus 100; OpVoting 200; OpAnonymous 300; OpNoop]

(* ── Helpers ─────────────────────────────────────────────────────────── *)

let is_vok = function VOk _ -> true | VErr _ -> false

let is_some = function Some _ -> true | None -> false

(* ── PBT1: Soundness ─────────────────────────────────────────────────── *)

(** For every co-valid list (validate_all succeeds), apply_all must succeed. *)
let pbt1_soundness =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT1 soundness: co_valid → safe_to_apply"
    (QCheck.make gen_ops)
    (fun ops ->
      match validate_all empty_cs ops with
      | VErr _ -> true (* not co-valid: property vacuously holds *)
      | VOk _ ->
          (* co-valid: apply_all must succeed *)
          is_some (apply_all empty_as ops))

(* ── PBT2: Consensus conflict ────────────────────────────────────────── *)

(** A list that contains a consensus key twice must fail validation. *)
let pbt2_consensus_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT2 consensus conflict: duplicate key → VErr"
    QCheck.(
      make
        Gen.(
          let* key = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return (prefix @ [OpConsensus key] @ middle @ [OpConsensus key] @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_cs ops)))

(* ── PBT3: Voting conflict ───────────────────────────────────────────── *)

(** A list that contains a voting key twice must fail validation. *)
let pbt3_voting_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT3 voting conflict: duplicate key → VErr"
    QCheck.(
      make
        Gen.(
          let* key = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return (prefix @ [OpVoting key] @ middle @ [OpVoting key] @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_cs ops)))

(* ── PBT4: Anonymous conflict ────────────────────────────────────────── *)

(** A list that contains an anonymous key twice must fail validation. *)
let pbt4_anonymous_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT4 anonymous conflict: duplicate key → VErr"
    QCheck.(
      make
        Gen.(
          let* key = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return (prefix @ [OpAnonymous key] @ middle @ [OpAnonymous key] @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_cs ops)))

(* ── PBT5: Manager conflict ──────────────────────────────────────────── *)

(** A list that contains a manager source twice must fail validation. *)
let pbt5_manager_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT5 manager conflict: duplicate source → VErr"
    QCheck.(
      make
        Gen.(
          let* src = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return (prefix @ [OpManager src] @ middle @ [OpManager src] @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_cs ops)))

(* ── PBT6: Prefix soundness ─────────────────────────────────────────── *)

(** Any prefix of a co-valid list is safe to apply. *)
let pbt6_prefix_soundness =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT6 prefix soundness: prefix of co_valid → safe_to_apply"
    QCheck.(
      make
        Gen.(
          let n = 1 + Random.int 7 in
          let ops = make_co_valid n in
          let* k = 0 -- List.length ops in
          let prefix = List.filteri (fun i _ -> i < k) ops in
          let suffix = List.filteri (fun i _ -> i >= k) ops in
          return (ops, prefix, suffix)))
    (fun (_ops, prefix, suffix) ->
      match validate_all empty_cs (prefix @ suffix) with
      | VErr _ -> true (* not co-valid: vacuously true *)
      | VOk _ ->
          (* full list is co-valid: prefix must be safe to apply *)
          is_some (apply_all empty_as prefix))

(* ── Runner ─────────────────────────────────────────────────────────── *)

let () =
  let suites =
    List.map
      QCheck_alcotest.to_alcotest
      [
        pbt1_soundness;
        pbt2_consensus_conflict;
        pbt3_voting_conflict;
        pbt4_anonymous_conflict;
        pbt5_manager_conflict;
        pbt6_prefix_soundness;
      ]
  in
  Alcotest.run "ValidationModel" [("properties", suites)]
