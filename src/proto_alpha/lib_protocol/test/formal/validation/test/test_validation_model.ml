(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** QCheck property-based tests for the Rocq-extracted validation model.

    Architectural split (mirroring the real protocol):
      validate_op ctx cs op — reads ctx, writes cs (conflict_state)
      apply_op    ctx op    — reads/writes ctx (context)

    Tests correspond directly to theorems proved in the Rocq theories:

      PBT1   soundness              [ValidationProofs.soundness]
             co_valid ctx cs ops → safe_to_apply ctx ops

      PBT1b  soundness (non-vacuous) — make_co_valid always succeeds end-to-end

      PBT2   attestation_conflict   [ValidationSemantics.validate_op_attestation_conflict_iff]
             duplicate (slot,round) in a list → validate_all returns VErr

      PBT3   proposals_conflict     [ValidationSemantics.validate_op_proposals_conflict_iff]
             duplicate proposals delegate → validate_all returns VErr

      PBT4   ballot_conflict        [ValidationSemantics.validate_op_ballot_conflict_iff]
             duplicate ballot delegate → validate_all returns VErr

      PBT5   nonce_conflict         [ValidationSemantics.validate_op_nonce_conflict_iff]
             duplicate nonce level → validate_all returns VErr

      PBT6   activation_conflict    [ValidationSemantics.validate_op_activation_conflict_iff]
             duplicate activation account → validate_all returns VErr

      PBT7   evidence_conflict      [ValidationSemantics.validate_op_evidence_conflict_iff]
             duplicate evidence accused → validate_all returns VErr

      PBT8   transaction_conflict   [ValidationSemantics.validate_op_transaction_conflict_iff]
             duplicate manager source → validate_all returns VErr

      PBT9   prefix_soundness       [ValidationProofs.soundness_prefix]
             any prefix of a co-valid list is safe to apply

      PBT10  delegation_fee_deducted  [ValidationSemantics.apply_op_delegation_fee]
             on success, balance[src] decreases by fee (via apply_op)

      PBT11  delegation_counter_incr  [ValidationSemantics.apply_op_delegation_counter]
             on success, counters[src] increases by 1 (via apply_op)

      PBT12  delegation_gas_consumed  [ValidationSemantics.validate_op_delegation_gas]
             on success, block_gas decreases by gas_limit (via validate_op)

      PBT13  transaction_gas_consumed [ValidationSemantics.validate_op_transaction_gas]
             on success, block_gas decreases by gas_limit (via validate_op)

      PBT14  attestation_power        [ValidationSemantics.apply_op_attestation_power]
             on success, attesting_power increases by power (via apply_op)

      PBT15  nonce_tip_credited       [ValidationSemantics.apply_op_nonce_tip]
             on success, balances[revealer] increases by tip (via apply_op)

    Run with: [dune exec test/test_validation_model.exe] *)

open BinInt
open ValidationTypes

(* ── Small address domain ────────────────────────────────────────────── *)

let gen_addr = QCheck.Gen.(0 -- 10)

(* ── Generators ─────────────────────────────────────────────────────── *)

(** Generate a random op_kind with plausible arguments.
    Manager ops use sig_ok=true and ctr=0 but may still fail from
    empty_context due to the allocation requirement. *)
let gen_op =
  QCheck.Gen.(
    frequency
      [
        ( 2,
          let* slot  = gen_addr in
          let* round = gen_addr in
          let* power = 1 -- 5 in
          return (OpAttestation (slot, round, power, true)) );
        ( 2,
          let* d     = gen_addr in
          let* power = 1 -- 5 in
          return (OpProposals (d, power, true, true)) );
        ( 2,
          let* d = gen_addr in
          return (OpBallot (d, 1, 0, 0, true, true)) );
        ( 1,
          let* level   = gen_addr in
          let* tip     = 0 -- 50 in
          let* revealer = gen_addr in
          return (OpNonceRevelation (level, tip, revealer, true, true, true)) );
        ( 1,
          let* a   = gen_addr in
          let* amt = 0 -- 100 in
          return (OpActivation (a, amt)) );
        ( 1,
          let* accused = gen_addr in
          let* accuser = gen_addr in
          return (OpDoubleEvidence (accused, accuser, 50, 20, true)) );
        ( 2,
          let* src = gen_addr in
          let* dst = gen_addr in
          let* fee = 0 -- 10 in
          let* gas = 0 -- 50 in
          return (OpTransaction (src, dst, 0, fee, gas, 0, true)) );
        ( 1,
          let* src = gen_addr in
          let* nd  = gen_addr in
          let* fee = 0 -- 10 in
          let* gas = 0 -- 50 in
          return (OpDelegation (src, nd, fee, gas, 0, true)) );
        ( 1,
          let* src = gen_addr in
          let* nc  = 50 -- 60 in
          let* ib  = 0 -- 20 in
          let* fee = 0 -- 10 in
          let* gas = 0 -- 50 in
          return (OpOrigination (src, nc, ib, fee, gas, 0, true)) );
        (1, return OpNoop);
      ])

(** Generate a list of op_kinds (length 0–12). *)
let gen_ops = QCheck.Gen.(list_size (0 -- 12) gen_op)

(** [make_co_valid n]: produce a co-valid list containing [n] distinct
    attestations (slot=i, round=0, power=1, sig_ok=true) plus one of each
    other non-manager kind.  All succeed from [(empty_context, empty_cs)]:
    - Attestation: (slot=i, round=0) not in consensus_seen; power=1 > 0; sig=true
    - Proposals: delegate=100; power=1 > 0; period=true; sig=true
    - Ballot: delegate=200; period=true; sig=true
    - NonceRevelation: level=300; window=true; hash=true; sig=true
    - Activation: account=500; not in activation_seen
    Keys 100, 200, 300, 400, 500 are disjoint from attestation slots 0..n-1
    for n ≤ 99. *)
let make_co_valid n =
  let attestations = List.init n (fun i -> OpAttestation (i, 0, 1, true)) in
  attestations
  @ [
      OpProposals (100, 1, true, true);
      OpBallot (200, 1, 0, 0, true, true);
      OpNonceRevelation (300, 10, 400, true, true, true);
      OpActivation (500, 100);
      OpNoop;
    ]

(** Pre-allocated context: all addresses 0–10 have balance=1000, counter=0,
    and are in [allocated].  Suitable for testing manager op preconditions. *)
let ctx_all_alloc =
  { empty_context with
    allocated = List.init 11 (fun i -> i);
    balances  = List.init 11 (fun i -> (i, 1000));
    counters  = List.init 11 (fun i -> (i, 0));
  }

(** Conflict state with ample gas for manager op tests. *)
let cs_ample_gas = { empty_cs with block_gas = 100000 }

(* ── Helpers ─────────────────────────────────────────────────────────── *)

let is_vok = function VOk _ -> true | VErr _ -> false

let is_some = function Some _ -> true | None -> false

(* ── PBT1: Soundness ─────────────────────────────────────────────────── *)

(** For every co-valid list, apply_all must succeed.  (Vacuously true when
    validate_all fails, which is common for random ops from empty_context.) *)
let pbt1_soundness =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT1 soundness: co_valid → safe_to_apply"
    (QCheck.make gen_ops)
    (fun ops ->
      match validate_all empty_context empty_cs ops with
      | VErr _ -> true (* not co-valid: property vacuously holds *)
      | VOk _  -> is_some (apply_all empty_context ops))

(** Non-vacuous: lists produced by [make_co_valid] always validate and apply. *)
let pbt1b_soundness_nonvacuous =
  QCheck.Test.make
    ~count:500
    ~name:"PBT1b soundness non-vacuous: make_co_valid always succeeds"
    QCheck.(make Gen.(0 -- 8))
    (fun n ->
      let ops = make_co_valid n in
      is_vok (validate_all empty_context empty_cs ops)
      && is_some (apply_all empty_context ops))

(* ── PBT2: Attestation conflict ──────────────────────────────────────── *)

(** Duplicate (slot, round) → ConsensusConflict.  The first occurrence has
    power=1 and sig_ok=true so it succeeds; the second hits ConsensusConflict. *)
let pbt2_attestation_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT2 attestation conflict: duplicate (slot,round) → VErr"
    QCheck.(
      make
        Gen.(
          let* slot   = gen_addr in
          let* round  = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return
            (prefix
            @ [OpAttestation (slot, round, 1, true)]
            @ middle
            @ [OpAttestation (slot, round, 1, true)]
            @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_context empty_cs ops)))

(* ── PBT3: Proposals conflict ────────────────────────────────────────── *)

(** Duplicate proposals delegate → ProposalsConflict. *)
let pbt3_proposals_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT3 proposals conflict: duplicate delegate → VErr"
    QCheck.(
      make
        Gen.(
          let* d      = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return
            (prefix
            @ [OpProposals (d, 1, true, true)]
            @ middle
            @ [OpProposals (d, 1, true, true)]
            @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_context empty_cs ops)))

(* ── PBT4: Ballot conflict ───────────────────────────────────────────── *)

(** Duplicate ballot delegate → BallotConflict. *)
let pbt4_ballot_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT4 ballot conflict: duplicate delegate → VErr"
    QCheck.(
      make
        Gen.(
          let* d      = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return
            (prefix
            @ [OpBallot (d, 1, 0, 0, true, true)]
            @ middle
            @ [OpBallot (d, 1, 0, 0, true, true)]
            @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_context empty_cs ops)))

(* ── PBT5: Nonce conflict ────────────────────────────────────────────── *)

(** Duplicate nonce level → NonceConflict. *)
let pbt5_nonce_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT5 nonce conflict: duplicate level → VErr"
    QCheck.(
      make
        Gen.(
          let* level  = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return
            (prefix
            @ [OpNonceRevelation (level, 0, 0, true, true, true)]
            @ middle
            @ [OpNonceRevelation (level, 0, 0, true, true, true)]
            @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_context empty_cs ops)))

(* ── PBT6: Activation conflict ──────────────────────────────────────── *)

(** Duplicate activation account → ActivationConflict. *)
let pbt6_activation_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT6 activation conflict: duplicate account → VErr"
    QCheck.(
      make
        Gen.(
          let* a      = gen_addr in
          let* prefix = gen_ops in
          let* middle = gen_ops in
          let* suffix = gen_ops in
          return
            (prefix
            @ [OpActivation (a, 0)]
            @ middle
            @ [OpActivation (a, 0)]
            @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_context empty_cs ops)))

(* ── PBT7: Evidence conflict ─────────────────────────────────────────── *)

(** Duplicate double-evidence accused → EvidenceConflict. *)
let pbt7_evidence_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT7 evidence conflict: duplicate accused → VErr"
    QCheck.(
      make
        Gen.(
          let* accused = gen_addr in
          let* accuser = gen_addr in
          let* prefix  = gen_ops in
          let* middle  = gen_ops in
          let* suffix  = gen_ops in
          return
            (prefix
            @ [OpDoubleEvidence (accused, accuser, 0, 0, true)]
            @ middle
            @ [OpDoubleEvidence (accused, accuser, 0, 0, true)]
            @ suffix)))
    (fun ops -> not (is_vok (validate_all empty_context empty_cs ops)))

(* ── PBT8: Manager conflict ──────────────────────────────────────────── *)

(** Duplicate manager source (transaction from pre-allocated context) →
    ManagerConflict.  Uses [ctx_all_alloc] so the first op succeeds. *)
let pbt8_transaction_conflict =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT8 transaction conflict: duplicate source → VErr"
    QCheck.(make gen_addr)
    (fun src ->
      let ops =
        [ OpTransaction (src, 0, 0, 0, 0, 0, true);
          OpTransaction (src, 0, 0, 0, 0, 0, true) ]
      in
      not (is_vok (validate_all ctx_all_alloc cs_ample_gas ops)))

(* ── PBT9: Prefix soundness ─────────────────────────────────────────── *)

let pbt9_prefix_soundness =
  QCheck.Test.make
    ~count:1000
    ~name:"PBT9 prefix soundness: prefix of co_valid → safe_to_apply"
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
      match validate_all empty_context empty_cs (prefix @ suffix) with
      | VErr _ -> true (* not co-valid: vacuously true *)
      | VOk _  -> is_some (apply_all empty_context prefix))

(* ── PBT10: Delegation fee deduction (apply_op) ─────────────────────── *)

(** When apply_op succeeds for a delegation op, balance[src] decreases
    by fee.  Mirrors [ValidationSemantics.apply_op_delegation_fee]. *)
let pbt10_delegation_fee_deducted =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT10 delegation fee deducted on success"
    QCheck.(
      make
        Gen.(
          let* src       = gen_addr in
          let* fee       = 0 -- 100 in
          let* gas_limit = 0 -- 100 in
          let* bal       = fee -- (fee + 200) in   (* bal ≥ fee *)
          let ctx =
            { empty_context with
              balances  = [(src, bal)];
              counters  = [(src, 0)];
              allocated = [src]
            }
          in
          return (src, fee, gas_limit, bal, ctx)))
    (fun (src, fee, gas_limit, bal, ctx) ->
      match apply_op ctx (OpDelegation (src, 0, fee, gas_limit, 0, true)) with
      | None   -> true (* precondition not met — vacuously ok *)
      | Some ctx' -> lookup_z ctx'.balances src = bal - fee)

(* ── PBT11: Delegation counter increment (apply_op) ─────────────────── *)

(** When apply_op succeeds, counters[src] increases by exactly 1.
    Mirrors [ValidationSemantics.apply_op_delegation_counter]. *)
let pbt11_delegation_counter_incremented =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT11 delegation counter incremented on success"
    QCheck.(
      make
        Gen.(
          let* src       = gen_addr in
          let* fee       = 0 -- 100 in
          let* gas_limit = 0 -- 100 in
          let* bal       = fee -- (fee + 200) in
          let* ctr       = 0 -- 5 in
          let ctx =
            { empty_context with
              balances  = [(src, bal)];
              counters  = [(src, ctr)];
              allocated = [src]
            }
          in
          return (src, fee, gas_limit, ctr, ctx)))
    (fun (src, fee, gas_limit, ctr, ctx) ->
      match apply_op ctx (OpDelegation (src, 0, fee, gas_limit, ctr, true)) with
      | None    -> true
      | Some ctx' -> lookup_z ctx'.counters src = ctr + 1)

(* ── PBT12: Delegation gas consumption (validate_op) ────────────────── *)

(** When validate_op succeeds, block_gas decreases by exactly gas_limit.
    Gas is tracked in conflict_state, so we check cs'.block_gas.
    Mirrors [ValidationSemantics.validate_op_delegation_gas]. *)
let pbt12_delegation_gas_consumed =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT12 delegation gas consumed on success"
    QCheck.(
      make
        Gen.(
          let* src       = gen_addr in
          let* fee       = 0 -- 100 in
          let* gas_limit = 0 -- 200 in
          let* bal       = fee -- (fee + 200) in
          let* gas       = gas_limit -- (gas_limit + 1000) in
          let ctx =
            { empty_context with
              balances  = [(src, bal)];
              counters  = [(src, 0)];
              allocated = [src]
            }
          in
          let cs = { empty_cs with block_gas = gas } in
          return (src, fee, gas_limit, gas, ctx, cs)))
    (fun (src, fee, gas_limit, gas, ctx, cs) ->
      match validate_op ctx cs (OpDelegation (src, 0, fee, gas_limit, 0, true)) with
      | VErr _ -> true
      | VOk cs' -> cs'.block_gas = gas - gas_limit)

(* ── PBT13: Transaction gas consumption (validate_op) ───────────────── *)

(** When validate_op succeeds for a transaction, block_gas decreases by
    gas_limit.  Mirrors [ValidationSemantics.validate_op_transaction_gas]. *)
let pbt13_transaction_gas_consumed =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT13 transaction gas consumed on success"
    QCheck.(
      make
        Gen.(
          let* src       = gen_addr in
          let* dst       = gen_addr in
          let* fee       = 0 -- 100 in
          let* gas_limit = 0 -- 200 in
          let* bal       = fee -- (fee + 200) in
          let* gas       = gas_limit -- (gas_limit + 1000) in
          let ctx =
            { empty_context with
              balances  = [(src, bal)];
              counters  = [(src, 0)];
              allocated = [src]
            }
          in
          let cs = { empty_cs with block_gas = gas } in
          return (src, dst, fee, gas_limit, gas, ctx, cs)))
    (fun (src, dst, fee, gas_limit, gas, ctx, cs) ->
      match validate_op ctx cs (OpTransaction (src, dst, 0, fee, gas_limit, 0, true)) with
      | VErr _ -> true
      | VOk cs' -> cs'.block_gas = gas - gas_limit)

(* ── PBT14: Attestation power accumulation (apply_op) ───────────────── *)

(** When apply_op succeeds for an attestation, attesting_power increases
    by power.  Mirrors [ValidationSemantics.apply_op_attestation_power]. *)
let pbt14_attestation_power =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT14 attestation power accumulated on success"
    QCheck.(
      make
        Gen.(
          let* slot  = gen_addr in
          let* round = gen_addr in
          let* power = 1 -- 100 in
          return (slot, round, power)))
    (fun (slot, round, power) ->
      match apply_op empty_context (OpAttestation (slot, round, power, true)) with
      | None    -> true (* can't happen: apply_op attestation is total *)
      | Some ctx' -> ctx'.attesting_power = power)

(* ── PBT15: Nonce tip credited (apply_op) ───────────────────────────── *)

(** When apply_op succeeds for a nonce revelation, balances[revealer]
    increases by tip.  Mirrors [ValidationSemantics.apply_op_nonce_tip]. *)
let pbt15_nonce_tip_credited =
  QCheck.Test.make
    ~count:2000
    ~name:"PBT15 nonce tip credited on success"
    QCheck.(
      make
        Gen.(
          let* level   = gen_addr in
          let* tip     = 0 -- 100 in
          let* revealer = gen_addr in
          return (level, tip, revealer)))
    (fun (level, tip, revealer) ->
      match apply_op empty_context
              (OpNonceRevelation (level, tip, revealer, true, true, true)) with
      | None    -> true (* can't happen: apply_op nonce is total *)
      | Some ctx' -> lookup_z ctx'.balances revealer = tip)

(* ── Runner ─────────────────────────────────────────────────────────── *)

let () =
  let suites =
    List.map
      QCheck_alcotest.to_alcotest
      [
        pbt1_soundness;
        pbt1b_soundness_nonvacuous;
        pbt2_attestation_conflict;
        pbt3_proposals_conflict;
        pbt4_ballot_conflict;
        pbt5_nonce_conflict;
        pbt6_activation_conflict;
        pbt7_evidence_conflict;
        pbt8_transaction_conflict;
        pbt9_prefix_soundness;
        pbt10_delegation_fee_deducted;
        pbt11_delegation_counter_incremented;
        pbt12_delegation_gas_consumed;
        pbt13_transaction_gas_consumed;
        pbt14_attestation_power;
        pbt15_nonce_tip_credited;
      ]
  in
  Alcotest.run "ValidationModel" [("properties", suites)]
