(** test_clst_model — QCheck property-based tests for the rate-aware CLST model.

    Tests cover the 4-layer CLST formal spec (CLSTModel):

    1. Invariant preservation — supply conservation and non-negativity survive
       every transition (T1 Deposit, T2 Reward, T3 Redeem, T4 Finalize,
       FA2.1 Transfer, T5 Slash).

    2. Failure guards — transitions fail exactly when their preconditions are
       violated (negative amount, insufficient balance, penalty > staking).

    3. Transition semantics — post-condition spot-checks for the rate-aware
       transitions (supply grows by mint_tokens on deposit, decreases by u on
       redeem, staking grows on reward, shrinks on slash).

    4. Exchange-rate monotonicity — reward never decreases the exchange rate
       (L/S); slash never changes the token supply.

    Run with: [dune exec test/test_clst_model.exe] *)

open CLSTModel

(* =========================================================================
   Helpers
   ========================================================================= *)

(** Compute ledger sum directly in OCaml (independently of the model). *)
let ledger_sum_ocaml (l : (int * int) list) : int =
  List.fold_right (fun (_, v) acc -> v + acc) l 0

(** Supply conservation: ledger_sum = cs_supply. *)
let conservation (s : clst_state) : bool =
  ledger_sum s.cs_ledger = s.cs_supply

(** Non-negativity: every balance >= 0. *)
let nonneg (s : clst_state) : bool =
  List.for_all (fun (_, v) -> v >= 0) s.cs_ledger

(** Full well-formedness invariant (supply conservation + non-negativity). *)
let inv (s : clst_state) : bool = conservation s && nonneg s

(** The empty CLST state. *)
let empty : clst_state = empty_clst

(* =========================================================================
   Generators
   ========================================================================= *)

let gen_addr  = QCheck.Gen.int_range 1 8
let gen_small = QCheck.Gen.int_range 0 200
let gen_pos   = QCheck.Gen.int_range 1 200

(** Generate a well-formed state by performing random deposits.
    cs_staking accumulates the deposited tez; the initial rate is 1:1. *)
let gen_state : clst_state QCheck.Gen.t =
  let open QCheck.Gen in
  let* n     = int_range 1 4 in
  let* addrs = list_repeat n gen_addr in
  let* amts  = list_repeat n gen_pos  in
  let st0    = ref empty in
  List.iter2
    (fun addr amt ->
       match do_deposit !st0 addr amt with
       | Some s' -> st0 := s'
       | None    -> ())
    addrs amts;
  return !st0

(** Generate a state that has at least one frozen entry (needed for finalize
    and slash tests). *)
let gen_state_with_frozen : clst_state QCheck.Gen.t =
  let open QCheck.Gen in
  let* s     = gen_state in
  let* addr  = gen_addr  in
  let* amt   = int_range 1 (max 1 (ledger_get s.cs_ledger addr)) in
  let* cycle = int_range 0 9 in
  match do_redeem s addr amt cycle with
  | Some s' -> return s'
  | None    -> return s

let print_state s =
  Printf.sprintf "{supply=%d;staking=%d;bal=[%s];fin=%d}"
    s.cs_supply s.cs_staking
    (String.concat ","
       (List.map (fun (a, v) -> Printf.sprintf "%d:%d" a v) s.cs_ledger))
    s.cs_finalizable

let arb_state         = QCheck.make ~print:print_state gen_state
let arb_frozen_state  = QCheck.make ~print:print_state gen_state_with_frozen
let arb_addr          = QCheck.make ~print:string_of_int gen_addr
let arb_small         = QCheck.make ~print:string_of_int gen_small
let arb_pos           = QCheck.make ~print:string_of_int gen_pos

(* =========================================================================
   Invariant preservation tests
   ========================================================================= *)

let t_deposit_inv =
  QCheck.Test.make
    ~name:"deposit_preserves_invariants" ~count:1000
    QCheck.(triple arb_state arb_addr arb_small)
    (fun (s, addr, amt) ->
       match do_deposit s addr amt with
       | None    -> true
       | Some s' -> inv s')

let t_reward_inv =
  QCheck.Test.make
    ~name:"reward_preserves_invariants" ~count:1000
    QCheck.(pair arb_state arb_small)
    (fun (s, r) ->
       match do_reward s r with
       | None    -> true
       | Some s' -> inv s')

let t_redeem_inv =
  QCheck.Test.make
    ~name:"redeem_preserves_invariants" ~count:1000
    QCheck.(quad arb_state arb_addr arb_small arb_small)
    (fun (s, addr, amt, cycle) ->
       match do_redeem s addr amt cycle with
       | None    -> true
       | Some s' -> inv s')

let t_transfer_inv =
  QCheck.Test.make
    ~name:"transfer_preserves_invariants" ~count:1000
    QCheck.(quad arb_state arb_addr arb_addr arb_small)
    (fun (s, from_, to_, amt) ->
       match do_transfer s from_ to_ amt with
       | None    -> true
       | Some s' -> inv s')

let t_finalize_inv =
  QCheck.Test.make
    ~name:"finalize_preserves_invariants" ~count:1000
    QCheck.(pair arb_frozen_state arb_small)
    (fun (s, cycle) ->
       let s' = do_finalize s cycle in
       conservation s' && nonneg s')

let t_slash_inv =
  QCheck.Test.make
    ~name:"slash_preserves_invariants" ~count:1000
    QCheck.(pair arb_frozen_state arb_small)
    (fun (s, penalty) ->
       match do_slash s penalty with
       | None    -> true
       | Some s' -> inv s')

(* =========================================================================
   Failure guard tests
   ========================================================================= *)

let t_deposit_neg_fails =
  QCheck.Test.make
    ~name:"deposit_negative_amount_fails" ~count:500
    QCheck.(pair arb_state arb_pos)
    (fun (s, amt) ->
       do_deposit s 1 (- amt) = None)

let t_redeem_insufficient_fails =
  QCheck.Test.make
    ~name:"redeem_insufficient_balance_fails" ~count:500
    QCheck.(pair arb_state arb_addr)
    (fun (s, addr) ->
       let bal = ledger_get s.cs_ledger addr in
       bal >= 0
       &&
       (match do_redeem s addr (bal + 1) 0 with
        | None   -> true
        | Some _ -> false))

let t_transfer_insufficient_fails =
  QCheck.Test.make
    ~name:"transfer_insufficient_balance_fails" ~count:500
    QCheck.(triple arb_state arb_addr arb_addr)
    (fun (s, from_, to_) ->
       let bal = ledger_get s.cs_ledger from_ in
       match do_transfer s from_ to_ (bal + 1) with
       | None   -> true
       | Some _ -> false)

let t_slash_over_staking_fails =
  QCheck.Test.make
    ~name:"slash_over_staking_fails" ~count:500
    arb_state
    (fun s ->
       let p = s.cs_staking + 1 in
       do_slash s p = None)

(* =========================================================================
   Transition semantics tests
   ========================================================================= *)

let t_deposit_supply_grows =
  QCheck.Test.make
    ~name:"deposit_supply_increases_by_mint_tokens" ~count:1000
    QCheck.(triple arb_state arb_addr arb_pos)
    (fun (s, addr, amt) ->
       match do_deposit s addr amt with
       | None    -> true
       | Some s' ->
         let expected = s.cs_supply + mint_tokens s.cs_staking s.cs_supply amt in
         s'.cs_supply = expected)

let t_deposit_staking_grows =
  QCheck.Test.make
    ~name:"deposit_staking_increases_by_delta" ~count:1000
    QCheck.(triple arb_state arb_addr arb_pos)
    (fun (s, addr, amt) ->
       match do_deposit s addr amt with
       | None    -> true
       | Some s' -> s'.cs_staking = s.cs_staking + amt)

let t_reward_staking_grows =
  QCheck.Test.make
    ~name:"reward_staking_increases" ~count:500
    QCheck.(pair arb_state arb_pos)
    (fun (s, r) ->
       match do_reward s r with
       | None     -> false  (* reward >= 0 always succeeds *)
       | Some s'  -> s'.cs_staking = s.cs_staking + r
                     && s'.cs_supply = s.cs_supply)

let t_redeem_supply_shrinks =
  QCheck.Test.make
    ~name:"redeem_supply_decreases_by_u" ~count:1000
    QCheck.(quad arb_state arb_addr arb_small arb_small)
    (fun (s, addr, amt, cycle) ->
       match do_redeem s addr amt cycle with
       | None    -> true
       | Some s' -> s'.cs_supply = s.cs_supply - amt)

let t_transfer_supply_unchanged =
  QCheck.Test.make
    ~name:"transfer_supply_unchanged" ~count:1000
    QCheck.(quad arb_state arb_addr arb_addr arb_small)
    (fun (s, from_, to_, amt) ->
       match do_transfer s from_ to_ amt with
       | None    -> true
       | Some s' -> s'.cs_supply = s.cs_supply
                    && s'.cs_staking = s.cs_staking)

let t_transfer_sum_preserved =
  QCheck.Test.make
    ~name:"transfer_ledger_sum_preserved" ~count:1000
    QCheck.(quad arb_state arb_addr arb_addr arb_small)
    (fun (s, from_, to_, amt) ->
       let before = ledger_sum_ocaml s.cs_ledger in
       match do_transfer s from_ to_ amt with
       | None    -> true
       | Some s' -> ledger_sum_ocaml s'.cs_ledger = before)

let t_finalize_moves_frozen =
  QCheck.Test.make
    ~name:"finalize_moves_frozen_to_finalizable" ~count:1000
    QCheck.(pair arb_frozen_state arb_small)
    (fun (s, cycle) ->
       let frozen_before = ledger_get s.cs_frozen cycle in
       let s' = do_finalize s cycle in
       s'.cs_finalizable = s.cs_finalizable + frozen_before
       && ledger_get s'.cs_frozen cycle = 0)

let t_slash_supply_unchanged =
  QCheck.Test.make
    ~name:"slash_supply_unchanged" ~count:500
    QCheck.(pair arb_frozen_state arb_small)
    (fun (s, penalty) ->
       match do_slash s penalty with
       | None    -> true
       | Some s' -> s'.cs_supply = s.cs_supply)

(* =========================================================================
   Exchange-rate monotonicity
   ========================================================================= *)

(** Reward never decreases the rate L/S (checked as cross-multiplication
    to avoid division).  After reward r: L' = L+r, S' = S.
    L'/S' = (L+r)/S >= L/S  iff  (L+r)*S >= L*S  iff  r*S >= 0.  Always true. *)
let t_reward_rate_nondecreasing =
  QCheck.Test.make
    ~name:"reward_rate_nondecreasing" ~count:500
    QCheck.(pair arb_state arb_pos)
    (fun (s, r) ->
       match do_reward s r with
       | None    -> false  (* r > 0 so never fails *)
       | Some s' ->
         (* L'/S' >= L/S  iff  L' * S >= L * S'  (S, S' = s.cs_supply) *)
         s'.cs_staking * s.cs_supply >= s.cs_staking * s'.cs_supply)

(* =========================================================================
   Runner
   ========================================================================= *)

let () =
  let tests =
    [
      t_deposit_inv;
      t_reward_inv;
      t_redeem_inv;
      t_transfer_inv;
      t_finalize_inv;
      t_slash_inv;
      t_deposit_neg_fails;
      t_redeem_insufficient_fails;
      t_transfer_insufficient_fails;
      t_slash_over_staking_fails;
      t_deposit_supply_grows;
      t_deposit_staking_grows;
      t_reward_staking_grows;
      t_redeem_supply_shrinks;
      t_transfer_supply_unchanged;
      t_transfer_sum_preserved;
      t_finalize_moves_frozen;
      t_slash_supply_unchanged;
      t_reward_rate_nondecreasing;
    ]
  in
  let argv = Sys.argv in
  exit (QCheck_base_runner.run_tests_main ~argv tests)
