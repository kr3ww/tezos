(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Conformance test: CLSTModel (extracted Rocq) vs proto_alpha rate formulas.

    Component:  Protocol (CLST) / formal spec
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/clst/test/\
test_clst_conformance.exe
    Subject:
      Compares the rate-arithmetic functions from the extracted formal model
      (CLSTModel.mint_tokens, CLSTModel.token_to_tez) against the equivalent
      protocol-level computations (Staking_pseudotoken_repr.mul_ratio,
      Tez_repr.mul_ratio).

      TC1–TC4: pure rate-formula conformance (no block baking).
      TC5: deposit rate formula + new S=0,L>0 boot case (fixed 2026-04-15).
      TC6: redeem rate formula + last-redeemer exact-clearance property.
      TC7: reward increases exchange rate — subsequent deposit yields fewer tokens.

    Rocq sources: mint_tokens, token_to_tez, slash_bucket (CLSTSpec.v) *)

open Protocol
open Alpha_context

(* =========================================================================
   Helpers
   ========================================================================= *)

(** Unwrap a protocol [tzresult] in a test context.
    The protocol's error monad is a different type from the shell [tztrace],
    so we just pattern-match. *)
let ok_proto label = function
  | Ok v -> v
  | Error _ -> Alcotest.failf "%s: unexpected protocol error" label

(** Convert tez to mutez int (for easy arithmetic). *)
let to_mutez (t : Tez.t) = Int64.to_int (Tez.to_mutez t)

(** Build a [Tez.t] from an int number of mutez. *)
let tez_of_mutez n =
  match Tez.of_mutez (Int64.of_int n) with
  | Some t -> t
  | None   -> Alcotest.failf "tez_of_mutez: invalid value %d" n

(** Build a [Staking_pseudotoken_repr.t] from an int. *)
let pt_of_int n = Staking_pseudotoken_repr.of_z_exn (Z.of_int n)

(** Convert a [Staking_pseudotoken_repr.t] to int. *)
let pt_to_int pt = Int64.to_int (Staking_pseudotoken_repr.to_int64 pt)

(* =========================================================================
   TC1 — mint_tokens: boot case (L = 0, S = 0)
   ========================================================================= *)

(** When the pool is empty (L=0, S=0), the first depositor receives exactly
    [delta] pseudotokens (1:1 bootstrap rate).

    CLSTModel.mint_tokens 0 0 delta = delta  (L=0 branch)

    Protocol: compute_pseudotoken_credit_for_tez_amount uses init_of_tez
    when frozen_deposits_pseudotokens = 0, yielding pseudotokens equal to the
    tez amount (mutez-for-mutez). *)
let tc1_boot_rate () =
  let delta = 1000 in   (* 1000 mutez *)
  (* Model prediction *)
  let model_result = CLSTModel.mint_tokens 0 0 delta in
  (* Protocol: with S=0, credit = delta (1:1 bootstrap) *)
  (* Staking_pseudotoken.init_of_tez tez = pseudotoken with same integer value *)
  let t = Tez_repr.of_mutez_exn (Int64.of_int delta) in
  let proto_result = pt_to_int (Staking_pseudotoken_repr.init_of_tez t) in
  Alcotest.(check int) "boot: model = protocol" model_result proto_result

(* =========================================================================
   TC2 — mint_tokens: elevated rate (L > 0, S > 0)
   ========================================================================= *)

(** After rewards, L > S.  A depositor of [delta] tez receives
    [delta * S / L] pseudotokens (floor division).

    CLSTModel.mint_tokens L S delta = delta * S / L

    Protocol: Staking_pseudotoken.mul_ratio ~rounding:`Down S ~num:delta ~den:L
            = S * delta / L  (same formula, commutative multiply). *)
let tc2_elevated_rate () =
  let l = 1200 and s = 1000 and delta = 600 in
  (* Model: 600 * 1000 / 1200 = 500 *)
  let model_result = CLSTModel.mint_tokens l s delta in
  (* Protocol *)
  let proto_result =
    ok_proto "tc2_mint"
      (Staking_pseudotoken_repr.mul_ratio
         ~rounding:`Down
         (pt_of_int s)
         ~num:(Int64.of_int delta)
         ~den:(Int64.of_int l))
    |> pt_to_int
  in
  Alcotest.(check int) "elevated rate mint: model = protocol" model_result proto_result;
  Alcotest.(check int) "elevated rate mint: expected 500" 500 model_result

(* =========================================================================
   TC3 — token_to_tez: tez-out at elevated rate
   ========================================================================= *)

(** Redeeming [u] pseudotokens returns [u * L / S] tez (floor).

    CLSTModel.token_to_tez L S u = u * L / S

    Protocol: Tez_repr.mul_ratio ~rounding:`Down L ~num:u ~den:S
            = L * u / S  (same formula). *)
let tc3_tez_out () =
  let l = 1800 and s = 1500 and u = 500 in
  (* Model: 500 * 1800 / 1500 = 600 *)
  let model_result = CLSTModel.token_to_tez l s u in
  (* Protocol *)
  let proto_result =
    ok_proto "tc3_token_to_tez"
      (Tez.mul_ratio
         ~rounding:`Down
         (tez_of_mutez l)
         ~num:(Int64.of_int u)
         ~den:(Int64.of_int s))
    |> to_mutez
  in
  Alcotest.(check int) "token_to_tez: model = protocol" model_result proto_result;
  Alcotest.(check int) "token_to_tez: expected 600" 600 model_result

(* =========================================================================
   TC4 — slash_bucket: proportional frozen reduction
   ========================================================================= *)

(** Slashing [penalty] from pool [L] scales each frozen bucket by (L-penalty)/L.

    CLSTModel: slash_bucket v L penalty = v * (L - penalty) / L
    Protocol:  Tez_repr.mul_ratio ~rounding:`Down v ~num:(L-penalty) ~den:L *)
let tc4_slash_bucket () =
  let v = 600 and l = 1200 and penalty = 300 in
  (* Model: 600 * (1200-300) / 1200 = 600 * 900 / 1200 = 450 *)
  let model_result = CLSTModel.slash_bucket v l penalty in
  (* Protocol *)
  let proto_result =
    ok_proto "tc4_slash_bucket"
      (Tez.mul_ratio
         ~rounding:`Down
         (tez_of_mutez v)
         ~num:(Int64.of_int (l - penalty))
         ~den:(Int64.of_int l))
    |> to_mutez
  in
  Alcotest.(check int) "slash_bucket: model = protocol" model_result proto_result;
  Alcotest.(check int) "slash_bucket: expected 450" 450 model_result

(* =========================================================================
   TC5 — Rate-aware deposit: new boot case (S=0, L>0) + rate formula
   ========================================================================= *)

(** Two sub-cases:
    5a. Boot case with S=0, L>0 (new case, fixed 2026-04-15):
        exchange_rate_from_storage returns Q.one → mul_ratio gives delta*1/1 = delta.
        CLSTModel.mint_tokens L 0 delta = delta.
    5b. Rate-aware deposit: delta tez → delta*S/L tokens (floor).
        Protocol: Tez.mul_ratio delta ~num:S ~den:L.
        CLSTModel: mint_tokens L S delta = delta*S/L. *)
let tc5_deposit_rate_aware () =
  (* 5a: Boot case S=0, L>0 *)
  let l = 5000 and s = 0 and delta = 1000 in
  let model = CLSTModel.mint_tokens l s delta in
  (* Protocol: Q.one → Tez.mul_ratio delta ~num:1 ~den:1 = delta *)
  let proto =
    ok_proto "tc5a_boot"
      (Tez.mul_ratio ~rounding:`Down (tez_of_mutez delta) ~num:1L ~den:1L)
    |> to_mutez
  in
  Alcotest.(check int) "TC5a boot(L>0,S=0): model = protocol" model proto;
  Alcotest.(check int) "TC5a boot(L>0,S=0): model = delta" delta model;
  (* 5b: Rate-aware: 800 tez at L=2000, S=1500 → 800*1500/2000 = 600 tokens *)
  let l = 2000 and s = 1500 and delta = 800 in
  let model = CLSTModel.mint_tokens l s delta in
  let proto =
    ok_proto "tc5b_rate"
      (Tez.mul_ratio
         ~rounding:`Down
         (tez_of_mutez delta)
         ~num:(Int64.of_int s)
         ~den:(Int64.of_int l))
    |> to_mutez
  in
  Alcotest.(check int) "TC5b deposit rate-aware: model = protocol" model proto;
  Alcotest.(check int) "TC5b deposit rate-aware: expected 600" 600 model

(* =========================================================================
   TC6 — Rate-aware redeem: token_to_tez + last-redeemer exact clearance
   ========================================================================= *)

(** Two sub-cases:
    6a. Rate-aware redeem: u tokens → u*L/S tez (floor).
        Protocol: Tez.mul_ratio L ~num:u ~den:S.
        CLSTModel: token_to_tez L S u = u*L/S.
    6b. Last-redeemer property: token_to_tez L S S = L (no rounding dust).
        When all S tokens are burned, S*L/S = L exactly (S divides S*L),
        matching the implementation's "clear exact pool balance" path. *)
let tc6_redeem_rate_aware () =
  (* 6a: 500 tokens at L=3000, S=2000 → 500*3000/2000 = 750 tez *)
  let l = 3000 and s = 2000 and u = 500 in
  let model = CLSTModel.token_to_tez l s u in
  let proto =
    ok_proto "tc6a_rate"
      (Tez.mul_ratio
         ~rounding:`Down
         (tez_of_mutez l)
         ~num:(Int64.of_int u)
         ~den:(Int64.of_int s))
    |> to_mutez
  in
  Alcotest.(check int) "TC6a redeem rate-aware: model = protocol" model proto;
  Alcotest.(check int) "TC6a redeem rate-aware: expected 750" 750 model;
  (* 6b: Last redeemer burns all S=2000 tokens; pool has L=3001 tez (odd).
     token_to_tez 3001 2000 2000 = 2000*3001/2000 = 3001 (exact, no dust). *)
  let l = 3001 and s = 2000 in
  let model = CLSTModel.token_to_tez l s s in
  Alcotest.(check int) "TC6b last-redeemer: token_to_tez L S S = L" l model

(* =========================================================================
   TC7 — Reward increases exchange rate
   ========================================================================= *)

(** A reward of [r] tez increases L without changing S, raising the rate L/S.
    A subsequent deposit of [delta] tez yields fewer tokens than before:
      before: mint_tokens L   S delta = delta * S / L
      after:  mint_tokens L'  S delta = delta * S / L'   (L' = L + r > L)
    Both are compared against Tez.mul_ratio for protocol conformance. *)
let tc7_reward_rate_change () =
  let l = 1000 and s = 1000 and reward = 200 and delta = 500 in
  let l' = l + reward in
  let before = CLSTModel.mint_tokens l  s delta in  (* 500*1000/1000 = 500 *)
  let after  = CLSTModel.mint_tokens l' s delta in  (* 500*1000/1200 = 416 *)
  Alcotest.(check bool) "TC7: reward raises rate (fewer tokens)" true (after < before);
  Alcotest.(check int)  "TC7: before reward" 500 before;
  Alcotest.(check int)  "TC7: after reward"  416 after;
  (* Protocol: same formula via Tez.mul_ratio *)
  let proto =
    ok_proto "tc7_rate"
      (Tez.mul_ratio
         ~rounding:`Down
         (tez_of_mutez delta)
         ~num:(Int64.of_int s)
         ~den:(Int64.of_int l'))
    |> to_mutez
  in
  Alcotest.(check int) "TC7: after-reward rate model = protocol" after proto

(* =========================================================================
   Runner
   ========================================================================= *)

let () =
  Alcotest.run
    "clst_model_conformance"
    [
      ( "rate_formulas",
        [
          Alcotest.test_case "TC1 boot rate (L=0)" `Quick tc1_boot_rate;
          Alcotest.test_case "TC2 mint at elevated rate" `Quick tc2_elevated_rate;
          Alcotest.test_case "TC3 token_to_tez at elevated rate" `Quick tc3_tez_out;
          Alcotest.test_case "TC4 slash_bucket proportional" `Quick tc4_slash_bucket;
          Alcotest.test_case "TC5 deposit rate-aware + S=0 boot case" `Quick tc5_deposit_rate_aware;
          Alcotest.test_case "TC6 redeem rate-aware + last-redeemer" `Quick tc6_redeem_rate_aware;
          Alcotest.test_case "TC7 reward increases rate" `Quick tc7_reward_rate_change;
        ] );
    ]
