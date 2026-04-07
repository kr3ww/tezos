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

      Tests TC5–TC7 are TODO stubs: they require the rate-aware deposit,
      redeem, and reward entrypoints to be fully wired in proto_alpha (not
      yet complete as of 2026-04-07).  The stubs describe the expected API
      and will be filled in once the implementation lands.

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
   TC5 — TODO: rate-aware deposit via live CLST contract
   ========================================================================= *)

(** TODO (proto_alpha not yet complete):
    Call the CLST contract's [deposit] entrypoint with [delta] tez when the
    pool already has L tez backing S tokens; verify that the contract storage
    reflects [mint_tokens L S delta] new sTEZ tokens for the depositor and
    that the backing pool grows by exactly [delta].

    This test requires:
      1. A deployed CLST contract address (once available in proto_alpha)
      2. Tezt block-baking infrastructure to call the entrypoint
      3. Storage read to compare against CLSTModel.do_deposit prediction *)
let tc5_deposit_rate_aware () =
  Alcotest.skip ()

(* =========================================================================
   TC6 — TODO: rate-aware redeem via live CLST contract
   ========================================================================= *)

(** TODO (proto_alpha not yet complete):
    Call the CLST contract's [redeem] entrypoint to burn [u] sTEZ; verify
    that [token_to_tez L S u] tez is frozen in the correct cycle bucket and
    that the backing pool shrinks accordingly.

    Requires the same infrastructure as TC5. *)
let tc6_redeem_rate_aware () =
  Alcotest.skip ()

(* =========================================================================
   TC7 — TODO: reward increases rate, verified end-to-end
   ========================================================================= *)

(** TODO (proto_alpha not yet complete):
    After a reward of [r] tez reaches the CLST backing pool, verify that:
      - cs_staking increases by r (L' = L + r)
      - cs_supply is unchanged (S' = S)
      - a subsequent deposit of [delta] tez yields [mint_tokens L' S' delta]
        tokens (i.e., fewer tokens than before the reward, reflecting dilution)

    Requires the reward entrypoint to be wired to the CLST pool in proto_alpha
    (not yet available as of 2026-04-07). *)
let tc7_reward_rate_change () =
  Alcotest.skip ()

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
        ] );
      ( "contract_integration_TODO",
        [
          Alcotest.test_case
            "TC5 TODO deposit rate-aware (proto not complete)"
            `Quick
            tc5_deposit_rate_aware;
          Alcotest.test_case
            "TC6 TODO redeem rate-aware (proto not complete)"
            `Quick
            tc6_redeem_rate_aware;
          Alcotest.test_case
            "TC7 TODO reward rate change (proto not complete)"
            `Quick
            tc7_reward_rate_change;
        ] );
    ]
