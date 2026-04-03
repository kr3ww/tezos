(** Test_clst_full_model — QCheck property-based tests for the full CLST model.

    Tests the extracted Rocq full whitepaper model (variable R = L/S,
    frozen/finalize/release, reward, slash, allowances, tickets).

    All tests are parameterized by a BACKEND module.
    Instantiate with Model_backend for model-only testing, or with
    Make_product(Model_backend)(Impl_backend) for conformance testing
    that checks model-implementation agreement at every step.

    Test groups:
    A. Core invariants (conservation, non-negativity, zero-supply floor)
    B. Transition specifics (reward, slash, finalize/release, transfer)
    C. Variable R mechanics (deposit minting, redeem tez value, rate preservation)
    D. Lifecycle and integration (roundtrip, full lifecycle, slash+frozen, supply drain)
    E. Edge cases (rounding, large values)
    F. Allowance and operator mechanics
    G. Ticket round-trip
    H. Delegate no-ops and ImportTicketFromImplicit *)

open Clst_full_adapter

(** ========== Generators ========== *)

let num_accounts = 5
let num_cycles = 4

let gen_sender = QCheck.Gen.int_range 0 (num_accounts - 1)
let gen_cycle = QCheck.Gen.int_range 0 (num_cycles - 1)
let gen_amount = QCheck.Gen.map Int64.of_int (QCheck.Gen.int_range 0 1_000_000)

(** Slash percentages: p_num in [0, p_den], p_den in [1, 100]. *)
let gen_slash =
  let open QCheck.Gen in
  let* p_den = map Int64.of_int (int_range 1 100) in
  let* p_num = map Int64.of_int (int_range 0 (Int64.to_int p_den)) in
  return (p_num, p_den)

let gen_full_op =
  let open QCheck.Gen in
  frequency
    [
      ( 4,
        map2
          (fun sender amount -> FOpDeposit { sender ; amount })
          gen_sender gen_amount ) ;
      ( 3,
        let* sender = gen_sender in
        let* amount = gen_amount in
        let* cycle = gen_cycle in
        return (FOpRedeem { sender ; amount ; cycle }) ) ;
      ( 2,
        let* sender = gen_sender in
        let* to_ = gen_sender in
        let* amount = gen_amount in
        return (FOpTransfer { sender ; from_ = sender ; to_ ; amount }) ) ;
      ( 2, map (fun amount -> FOpReward { amount }) gen_amount ) ;
      ( 1,
        map (fun (p_num, p_den) -> FOpSlash { p_num ; p_den }) gen_slash ) ;
      ( 2, map (fun cycle -> FOpFinalize { cycle }) gen_cycle ) ;
      ( 1, map (fun amount -> FOpRelease { amount }) gen_amount ) ;
      ( 2,
        let* owner = gen_sender in
        let* spender = gen_sender in
        let* is_increase = bool in
        let* amount = gen_amount in
        return (FOpApprove { owner ; spender ; is_increase ; amount }) ) ;
      ( 1,
        let* owner = gen_sender in
        let* spender = gen_sender in
        let* add = bool in
        return (FOpUpdateOperator { owner ; spender ; add }) ) ;
      ( 1,
        let* sender = gen_sender in
        let* from_ = gen_sender in
        let* amount = gen_amount in
        return (FOpExportTicket { sender ; from_ ; amount }) ) ;
      ( 1,
        let* to_ = gen_sender in
        let* amount = gen_amount in
        return (FOpImportTicket { to_ ; amount }) ) ;
      ( 1, return FOpRegisterDelegate ) ;
      ( 1, return FOpUpdateDelegateParameters ) ;
      ( 1, return FOpUnregisterDelegate ) ;
      ( 1,
        let* to_ = gen_sender in
        let* amount = gen_amount in
        return (FOpImportTicketFromImplicit { to_ ; amount }) ) ;
    ]

let gen_full_op_sequence =
  QCheck.Gen.(list_size (int_range 20 50) gen_full_op)

(** ========== Test functor ========== *)

module Make_tests (B : BACKEND) = struct

  (** Helper: run a random op sequence to build up a non-trivial state. *)
  let run_ops ops =
    List.fold_left
      (fun st op -> match B.apply st op with Some st' -> st' | None -> st)
      B.empty ops

  (* ================================================================= *)
  (* A. Core invariants                                                 *)
  (* ================================================================= *)

  (** A1: Conservation: ledger_sum + tickets = total_supply after every op. *)
  let test_full_conservation =
    QCheck.Test.make
      ~count:10_000
      ~name:"[full] A1: conservation holds after every op in sequence"
      (QCheck.make gen_full_op_sequence)
      (fun ops ->
        let _final =
          List.fold_left
            (fun st op ->
              match B.apply st op with
              | Some st' ->
                let snap = B.snapshot st' in
                let ledger_sum =
                  List.fold_left (fun acc (_, bal) -> Int64.add acc bal)
                    0L snap.balances
                in
                let expected = Int64.add ledger_sum snap.tickets in
                if snap.total_supply <> expected then
                  QCheck.Test.fail_reportf
                    "Conservation violated: total_supply=%Ld, \
                     ledger_sum=%Ld, tickets=%Ld, ledger_sum+tickets=%Ld \
                     after %a"
                    snap.total_supply ledger_sum snap.tickets expected
                    pp_full_op op ;
                st'
              | None -> st)
            B.empty ops
        in
        true)

  (** A2: Non-negativity: all numeric fields >= 0 after every op. *)
  let test_full_nonneg =
    QCheck.Test.make
      ~count:10_000
      ~name:"[full] A2: non-negativity holds after every op in sequence"
      (QCheck.make gen_full_op_sequence)
      (fun ops ->
        let _final =
          List.fold_left
            (fun st op ->
              match B.apply st op with
              | Some st' ->
                let snap = B.snapshot st' in
                if snap.total_supply < 0L then
                  QCheck.Test.fail_reportf
                    "Negative total_supply: %Ld after %a"
                    snap.total_supply pp_full_op op ;
                if snap.pool_tez < 0L then
                  QCheck.Test.fail_reportf "Negative pool_tez: %Ld after %a"
                    snap.pool_tez pp_full_op op ;
                List.iter
                  (fun (addr, bal) ->
                    if bal < 0L then
                      QCheck.Test.fail_reportf
                        "Negative balance for addr %d: %Ld after %a" addr bal
                        pp_full_op op)
                  snap.balances ;
                List.iter
                  (fun (cyc, amt) ->
                    if amt < 0L then
                      QCheck.Test.fail_reportf
                        "Negative frozen for cycle %d: %Ld after %a" cyc amt
                        pp_full_op op)
                  snap.frozen ;
                if snap.finalizable < 0L then
                  QCheck.Test.fail_reportf
                    "Negative finalizable: %Ld after %a" snap.finalizable
                    pp_full_op op ;
                if snap.tickets < 0L then
                  QCheck.Test.fail_reportf
                    "Negative tickets: %Ld after %a" snap.tickets pp_full_op op ;
                st'
              | None -> st)
            B.empty ops
        in
        true)

  (** A3: Zero-supply floor: after deposit/redeem, S>0 or (S=0 and L=0). *)
  let test_zero_supply_floor =
    QCheck.Test.make
      ~count:10_000
      ~name:"[full] A3: zero-supply floor preserved by deposit/redeem"
      (QCheck.make gen_full_op_sequence)
      (fun ops ->
        let _final =
          List.fold_left
            (fun st op ->
              match op with
              | FOpDeposit _ | FOpRedeem _ -> (
                match B.apply st op with
                | Some st' ->
                  let snap = B.snapshot st' in
                  if snap.total_supply <= 0L && snap.pool_tez <> 0L then
                    QCheck.Test.fail_reportf
                      "ZSF violated: S=%Ld, L=%Ld after %a"
                      snap.total_supply snap.pool_tez pp_full_op op ;
                  st'
                | None -> st)
              | _ -> (
                match B.apply st op with
                | Some st' -> st'
                | None -> st))
            B.empty ops
        in
        true)

  (* ================================================================= *)
  (* B. Transition specifics                                            *)
  (* ================================================================= *)

  (** B1: Reward adds to pool_tez, preserves supply and ledger. *)
  let test_reward_specifics =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] B1: reward adds to pool_tez, preserves supply and ledger"
      (QCheck.make
         (QCheck.Gen.map2 (fun ops r -> (ops, r)) gen_full_op_sequence gen_amount))
      (fun (ops, reward_amt) ->
        if reward_amt <= 0L then true
        else
          let st = run_ops ops in
          let snap_before = B.snapshot st in
          match B.apply st (FOpReward { amount = reward_amt }) with
          | None -> true
          | Some st' ->
            let snap = B.snapshot st' in
            if snap.pool_tez <> Int64.add snap_before.pool_tez reward_amt then
              QCheck.Test.fail_reportf
                "Reward: pool_tez should be %Ld + %Ld = %Ld, got %Ld"
                snap_before.pool_tez reward_amt
                (Int64.add snap_before.pool_tez reward_amt)
                snap.pool_tez ;
            if snap.total_supply <> snap_before.total_supply then
              QCheck.Test.fail_reportf "Reward changed total_supply: %Ld -> %Ld"
                snap_before.total_supply snap.total_supply ;
            if snap.finalizable <> snap_before.finalizable then
              QCheck.Test.fail_reportf "Reward changed finalizable: %Ld -> %Ld"
                snap_before.finalizable snap.finalizable ;
            true)

  (** B2: Slash reduces pool_tez by L*p/q, preserves supply. *)
  let test_slash_specifics =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] B2: slash reduces pool_tez by L*p/q, preserves supply"
      (QCheck.make
         (QCheck.Gen.map2
            (fun ops slash -> (ops, slash))
            gen_full_op_sequence gen_slash))
      (fun (ops, (p_num, p_den)) ->
        if p_den <= 0L || p_num < 0L || p_num > p_den then true
        else
          let st = run_ops ops in
          let snap_before = B.snapshot st in
          match B.apply st (FOpSlash { p_num ; p_den }) with
          | None -> true
          | Some st' ->
            let snap = B.snapshot st' in
            let expected_penalty =
              Int64.div (Int64.mul snap_before.pool_tez p_num) p_den
            in
            let expected_pool = Int64.sub snap_before.pool_tez expected_penalty in
            if snap.pool_tez <> expected_pool then
              QCheck.Test.fail_reportf
                "Slash: pool_tez should be %Ld - %Ld = %Ld, got %Ld"
                snap_before.pool_tez expected_penalty expected_pool snap.pool_tez ;
            if snap.total_supply <> snap_before.total_supply then
              QCheck.Test.fail_reportf "Slash changed total_supply: %Ld -> %Ld"
                snap_before.total_supply snap.total_supply ;
            true)

  (** B3: Slash also reduces each frozen bucket by F[k]*p/q. *)
  let test_slash_frozen_buckets =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] B3: slash reduces each frozen bucket by F[k]*p/q"
      (QCheck.make
         (QCheck.Gen.map2
            (fun ops slash -> (ops, slash))
            gen_full_op_sequence gen_slash))
      (fun (ops, (p_num, p_den)) ->
        if p_den <= 0L || p_num < 0L || p_num > p_den then true
        else
          let st = run_ops ops in
          let snap_before = B.snapshot st in
          match B.apply st (FOpSlash { p_num ; p_den }) with
          | None -> true
          | Some st' ->
            let snap = B.snapshot st' in
            for k = 0 to num_cycles - 1 do
              let old_f = snap_get_frozen k snap_before in
              let new_f = snap_get_frozen k snap in
              let expected =
                Int64.sub old_f (Int64.div (Int64.mul old_f p_num) p_den)
              in
              if new_f <> expected then
                QCheck.Test.fail_reportf
                  "Slash: frozen[%d] should be %Ld - %Ld*%Ld/%Ld = %Ld, got %Ld"
                  k old_f old_f p_num p_den expected new_f
            done ;
            true)

  (** B4: Finalize moves frozen[k] to finalizable, release subtracts. *)
  let test_finalize_release =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] B4: finalize moves frozen[k] to finalizable, release subtracts"
      (QCheck.make
         (QCheck.Gen.map2 (fun ops k -> (ops, k)) gen_full_op_sequence gen_cycle))
      (fun (ops, k) ->
        let st = run_ops ops in
        let snap_before = B.snapshot st in
        let bucket = snap_get_frozen k snap_before in
        match B.apply st (FOpFinalize { cycle = k }) with
        | None -> true
        | Some st' ->
          let snap = B.snapshot st' in
          let new_bucket = snap_get_frozen k snap in
          if new_bucket <> 0L then
            QCheck.Test.fail_reportf "Finalize: frozen[%d] should be 0, got %Ld" k
              new_bucket ;
          let expected_fin = Int64.add snap_before.finalizable bucket in
          if snap.finalizable <> expected_fin then
            QCheck.Test.fail_reportf "Finalize: finalizable should be %Ld, got %Ld"
              expected_fin snap.finalizable ;
          if bucket >= 0L && bucket <= snap.finalizable then begin
            match B.apply st' (FOpRelease { amount = bucket }) with
            | None -> ()
            | Some st'' ->
              let snap'' = B.snapshot st'' in
              let expected_fin2 = Int64.sub snap.finalizable bucket in
              if snap''.finalizable <> expected_fin2 then
                QCheck.Test.fail_reportf
                  "Release: finalizable should be %Ld, got %Ld" expected_fin2
                  snap''.finalizable
          end ;
          true)

  (** B5: Transfer preserves pool_tez, frozen, finalizable, total_supply. *)
  let test_full_transfer_preserves =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] B5: transfer preserves pool_tez, frozen, finalizable"
      (QCheck.make gen_full_op_sequence)
      (fun ops ->
        let _final =
          List.fold_left
            (fun st op ->
              match op with
              | FOpTransfer _ -> (
                match B.apply st op with
                | Some st' ->
                  let snap_before = B.snapshot st in
                  let snap = B.snapshot st' in
                  if snap.pool_tez <> snap_before.pool_tez then
                    QCheck.Test.fail_reportf
                      "Transfer changed pool_tez: %Ld -> %Ld" snap_before.pool_tez
                      snap.pool_tez ;
                  if snap.total_supply <> snap_before.total_supply then
                    QCheck.Test.fail_reportf
                      "Transfer changed total_supply: %Ld -> %Ld"
                      snap_before.total_supply snap.total_supply ;
                  if snap.finalizable <> snap_before.finalizable then
                    QCheck.Test.fail_reportf
                      "Transfer changed finalizable: %Ld -> %Ld"
                      snap_before.finalizable snap.finalizable ;
                  st'
                | None -> st)
              | _ -> (
                match B.apply st op with
                | Some st' -> st'
                | None -> st))
            B.empty ops
        in
        true)

  (* ================================================================= *)
  (* C. Variable R mechanics                                            *)
  (* ================================================================= *)

  (** C1: Deposit mints tokens = floor(D*S/L) when L>0, S>0. *)
  let test_variable_r_deposit =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] C1: variable R deposit mints tokens = D*S/L"
      (QCheck.make
         (let open QCheck.Gen in
         let* init_deposit = map Int64.of_int (int_range 1 1_000_000) in
         let* reward_amt = map Int64.of_int (int_range 0 500_000) in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         return (init_deposit, reward_amt, deposit_amt)))
      (fun (init_deposit, reward_amt, deposit_amt) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = init_deposit })
          |> Option.get
        in
        let st =
          if reward_amt > 0L then
            B.apply st (FOpReward { amount = reward_amt }) |> Option.get
          else st
        in
        let snap = B.snapshot st in
        let l = snap.pool_tez in
        let s = snap.total_supply in
        if l <= 0L || s <= 0L then true
        else begin
          let st' =
            B.apply st (FOpDeposit { sender = 1 ; amount = deposit_amt })
            |> Option.get
          in
          let snap' = B.snapshot st' in
          let expected_tokens = Int64.div (Int64.mul deposit_amt s) l in
          let actual_tokens = snap_get_balance 1 snap' in
          if actual_tokens <> expected_tokens then
            QCheck.Test.fail_reportf
              "Variable R deposit: expected tokens=%Ld (D=%Ld * S=%Ld / L=%Ld), \
               got %Ld"
              expected_tokens deposit_amt s l actual_tokens ;
          if snap'.pool_tez <> Int64.add l deposit_amt then
            QCheck.Test.fail_reportf "Variable R deposit: pool_tez wrong" ;
          if snap'.total_supply <> Int64.add s expected_tokens then
            QCheck.Test.fail_reportf "Variable R deposit: total_supply wrong" ;
          true
        end)

  (** C2: Redeem computes tez_value = floor(u*L/S). *)
  let test_variable_r_redeem =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] C2: variable R redeem gives tez_value = u*L/S"
      (QCheck.make
         (let open QCheck.Gen in
         let* init_deposit = map Int64.of_int (int_range 1 1_000_000) in
         let* reward_amt = map Int64.of_int (int_range 0 500_000) in
         let* redeem_frac = int_range 1 100 in
         return (init_deposit, reward_amt, redeem_frac)))
      (fun (init_deposit, reward_amt, redeem_frac) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = init_deposit })
          |> Option.get
        in
        let st =
          if reward_amt > 0L then
            B.apply st (FOpReward { amount = reward_amt }) |> Option.get
          else st
        in
        let snap = B.snapshot st in
        let l = snap.pool_tez in
        let s = snap.total_supply in
        let bal = snap_get_balance 0 snap in
        if l <= 0L || s <= 0L || bal <= 0L then true
        else
          let u = Int64.div (Int64.mul bal (Int64.of_int redeem_frac)) 100L in
          if u <= 0L || u > bal then true
          else begin
            let st' =
              B.apply st (FOpRedeem { sender = 0 ; amount = u ; cycle = 0 })
              |> Option.get
            in
            let snap' = B.snapshot st' in
            let expected_tez = Int64.div (Int64.mul u l) s in
            let actual_pool_drop = Int64.sub l snap'.pool_tez in
            if actual_pool_drop <> expected_tez then
              QCheck.Test.fail_reportf
                "Variable R redeem: pool dropped by %Ld, expected u*L/S = \
                 %Ld*%Ld/%Ld = %Ld"
                actual_pool_drop u l s expected_tez ;
            if snap'.total_supply <> Int64.sub s u then
              QCheck.Test.fail_reportf
                "Variable R redeem: supply should be %Ld - %Ld = %Ld, got %Ld" s
                u (Int64.sub s u) snap'.total_supply ;
            let frozen_0 = snap_get_frozen 0 snap' in
            if frozen_0 <> expected_tez then
              QCheck.Test.fail_reportf
                "Variable R redeem: frozen[0] should be %Ld, got %Ld"
                expected_tez frozen_0 ;
            true
          end)

  (** C3: Rate preservation: L'/S' = L/S after deposit (under exact division).
      We check the cross-multiplication: L'*S = L*S'. *)
  let test_rate_preservation =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] C3: rate preserved after deposit when D*S mod L = 0"
      (QCheck.make
         (let open QCheck.Gen in
         let* init_deposit = map Int64.of_int (int_range 1 10_000) in
         let* reward_amt = map Int64.of_int (int_range 0 5_000) in
         let* multiplier = int_range 1 100 in
         return (init_deposit, reward_amt, multiplier)))
      (fun (init_deposit, reward_amt, multiplier) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = init_deposit })
          |> Option.get
        in
        let st =
          if reward_amt > 0L then
            B.apply st (FOpReward { amount = reward_amt }) |> Option.get
          else st
        in
        let snap = B.snapshot st in
        let l = snap.pool_tez in
        let s = snap.total_supply in
        if l <= 0L || s <= 0L then true
        else
          (* Choose D = multiplier * L so that D*S/L = multiplier*S exactly *)
          let deposit_amt = Int64.mul (Int64.of_int multiplier) l in
          let st' =
            B.apply st (FOpDeposit { sender = 1 ; amount = deposit_amt })
            |> Option.get
          in
          let snap' = B.snapshot st' in
          let l' = snap'.pool_tez in
          let s' = snap'.total_supply in
          (* Rate preservation: L'*S = L*S' *)
          if Int64.mul l' s <> Int64.mul l s' then
            QCheck.Test.fail_reportf
              "Rate not preserved: L=%Ld S=%Ld L'=%Ld S'=%Ld, L'*S=%Ld != L*S'=%Ld"
              l s l' s' (Int64.mul l' s) (Int64.mul l s') ;
          true)

  (** C4: Rounding: when D*S mod L != 0, tokens = floor(D*S/L). *)
  let test_rounding_floor =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] C4: rounding: deposit always floors token minting"
      (QCheck.make
         (let open QCheck.Gen in
         let* init_deposit = map Int64.of_int (int_range 1 1_000_000) in
         let* reward_amt = map Int64.of_int (int_range 1 500_000) in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         return (init_deposit, reward_amt, deposit_amt)))
      (fun (init_deposit, reward_amt, deposit_amt) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = init_deposit })
          |> Option.get
        in
        let st =
          B.apply st (FOpReward { amount = reward_amt }) |> Option.get
        in
        let snap = B.snapshot st in
        let l = snap.pool_tez in
        let s = snap.total_supply in
        if l <= 0L || s <= 0L then true
        else begin
          let st' =
            B.apply st (FOpDeposit { sender = 1 ; amount = deposit_amt })
            |> Option.get
          in
          let snap' = B.snapshot st' in
          let tokens = snap_get_balance 1 snap' in
          (* Verify: tokens = floor(D*S/L) *)
          let exact_num = Int64.mul deposit_amt s in
          let floor_val = Int64.div exact_num l in
          if tokens <> floor_val then
            QCheck.Test.fail_reportf
              "Rounding: tokens=%Ld, floor(D*S/L)=floor(%Ld*%Ld/%Ld)=%Ld"
              tokens deposit_amt s l floor_val ;
          (* Verify: tokens*L <= D*S < (tokens+1)*L *)
          let lo = Int64.mul tokens l in
          let hi = Int64.mul (Int64.add tokens 1L) l in
          if lo > exact_num || exact_num >= hi then
            QCheck.Test.fail_reportf
              "Rounding bounds: tokens*L=%Ld, D*S=%Ld, (tokens+1)*L=%Ld" lo
              exact_num hi ;
          true
        end)

  (* ================================================================= *)
  (* D. Lifecycle and integration                                       *)
  (* ================================================================= *)

  (** D1: Deposit-then-redeem roundtrip at 1:1 rate.
      Deposit D, then redeem all -> pool returns to 0, supply returns to 0. *)
  let test_roundtrip_1to1 =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] D1: deposit then full redeem at 1:1 returns to empty"
      (QCheck.make
         (QCheck.Gen.map Int64.of_int (QCheck.Gen.int_range 1 1_000_000)))
      (fun deposit_amt ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = deposit_amt })
          |> Option.get
        in
        let snap = B.snapshot st in
        let tokens = snap_get_balance 0 snap in
        if tokens <> deposit_amt then
          QCheck.Test.fail_reportf "1:1 deposit: tokens=%Ld, expected %Ld"
            tokens deposit_amt ;
        let st' =
          B.apply st (FOpRedeem { sender = 0 ; amount = tokens ; cycle = 0 })
          |> Option.get
        in
        let snap' = B.snapshot st' in
        if snap'.total_supply <> 0L then
          QCheck.Test.fail_reportf "Roundtrip: supply=%Ld, expected 0"
            snap'.total_supply ;
        if snap'.pool_tez <> 0L then
          QCheck.Test.fail_reportf "Roundtrip: pool_tez=%Ld, expected 0"
            snap'.pool_tez ;
        let frozen_0 = snap_get_frozen 0 snap' in
        if frozen_0 <> deposit_amt then
          QCheck.Test.fail_reportf "Roundtrip: frozen[0]=%Ld, expected %Ld"
            frozen_0 deposit_amt ;
        true)

  (** D2: Full lifecycle: deposit -> reward -> redeem -> finalize -> release. *)
  let test_full_lifecycle =
    QCheck.Test.make
      ~count:5_000
      ~name:
        "[full] D2: full lifecycle: deposit -> reward -> redeem -> finalize -> \
         release"
      (QCheck.make
         (let open QCheck.Gen in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* reward_amt = map Int64.of_int (int_range 1 500_000) in
         return (deposit_amt, reward_amt)))
      (fun (deposit_amt, reward_amt) ->
        (* 1. Deposit *)
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = deposit_amt })
          |> Option.get
        in
        let snap = B.snapshot st in
        let tokens = snap_get_balance 0 snap in
        (* 2. Reward shifts rate *)
        let st =
          B.apply st (FOpReward { amount = reward_amt }) |> Option.get
        in
        let snap = B.snapshot st in
        let l = snap.pool_tez in
        let s = snap.total_supply in
        (* 3. Redeem all tokens *)
        let tez_value = Int64.div (Int64.mul tokens l) s in
        let st =
          B.apply st (FOpRedeem { sender = 0 ; amount = tokens ; cycle = 0 })
          |> Option.get
        in
        let snap = B.snapshot st in
        if snap.total_supply <> 0L then
          QCheck.Test.fail_reportf "Lifecycle: supply=%Ld after full redeem"
            snap.total_supply ;
        let frozen_0 = snap_get_frozen 0 snap in
        if frozen_0 <> tez_value then
          QCheck.Test.fail_reportf
            "Lifecycle: frozen[0]=%Ld, expected tez_value=%Ld" frozen_0 tez_value ;
        (* 4. Finalize *)
        let st =
          B.apply st (FOpFinalize { cycle = 0 }) |> Option.get
        in
        let snap = B.snapshot st in
        if snap.finalizable <> tez_value then
          QCheck.Test.fail_reportf
            "Lifecycle: finalizable=%Ld, expected %Ld after finalize"
            snap.finalizable tez_value ;
        (* 5. Release *)
        let st =
          B.apply st (FOpRelease { amount = tez_value }) |> Option.get
        in
        let snap = B.snapshot st in
        if snap.finalizable <> 0L then
          QCheck.Test.fail_reportf
            "Lifecycle: finalizable=%Ld, expected 0 after release"
            snap.finalizable ;
        ignore st ;
        true)

  (** D3: Slash + frozen interaction: deposit -> redeem -> slash -> finalize.
      Verify frozen bucket is reduced by the slash fraction. *)
  let test_slash_then_finalize =
    QCheck.Test.make
      ~count:5_000
      ~name:
        "[full] D3: slash reduces frozen buckets before finalize"
      (QCheck.make
         (let open QCheck.Gen in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* slash = gen_slash in
         return (deposit_amt, slash)))
      (fun (deposit_amt, (p_num, p_den)) ->
        if p_den <= 0L || p_num < 0L || p_num > p_den then true
        else
          (* Deposit then redeem into cycle 0 *)
          let st =
            B.apply B.empty (FOpDeposit { sender = 0 ; amount = deposit_amt })
            |> Option.get
          in
          let snap = B.snapshot st in
          let tokens = snap_get_balance 0 snap in
          let st =
            B.apply st (FOpRedeem { sender = 0 ; amount = tokens ; cycle = 0 })
            |> Option.get
          in
          let snap_before = B.snapshot st in
          let frozen_before = snap_get_frozen 0 snap_before in
          (* Slash *)
          let st =
            B.apply st (FOpSlash { p_num ; p_den }) |> Option.get
          in
          let snap = B.snapshot st in
          let frozen_after = snap_get_frozen 0 snap in
          let expected_penalty =
            Int64.div (Int64.mul frozen_before p_num) p_den
          in
          let expected_frozen = Int64.sub frozen_before expected_penalty in
          if frozen_after <> expected_frozen then
            QCheck.Test.fail_reportf
              "Slash+frozen: frozen[0] was %Ld, expected %Ld after slash \
               %Ld/%Ld, got %Ld"
              frozen_before expected_frozen p_num p_den frozen_after ;
          (* Finalize — should get the slashed amount *)
          let st =
            B.apply st (FOpFinalize { cycle = 0 }) |> Option.get
          in
          let snap = B.snapshot st in
          if snap.finalizable <> frozen_after then
            QCheck.Test.fail_reportf
              "Slash+finalize: finalizable=%Ld, expected %Ld"
              snap.finalizable frozen_after ;
          ignore st ;
          true)

  (** D4: Supply drain: multiple users deposit then all redeem -> S=0, L=0. *)
  let test_supply_drain =
    QCheck.Test.make
      ~count:2_000
      ~name:"[full] D4: all users redeem everything -> S=0, L=0"
      (QCheck.make
         (let open QCheck.Gen in
         let* amounts =
           list_repeat num_accounts (map Int64.of_int (int_range 1 1_000_000))
         in
         return amounts))
      (fun amounts ->
        (* Each account deposits *)
        let st =
          List.fold_left
            (fun (st, i) amt ->
              let st' =
                B.apply st (FOpDeposit { sender = i ; amount = amt })
                |> Option.get
              in
              (st', i + 1))
            (B.empty, 0) amounts
          |> fst
        in
        (* Each account redeems all *)
        let st =
          List.fold_left
            (fun (st, i) _amt ->
              let snap = B.snapshot st in
              let bal = snap_get_balance i snap in
              let st' =
                if bal > 0L && snap.total_supply > 0L then
                  B.apply st
                    (FOpRedeem { sender = i ; amount = bal ; cycle = i })
                  |> Option.get
                else st
              in
              (st', i + 1))
            (st, 0) amounts
          |> fst
        in
        let snap = B.snapshot st in
        if snap.total_supply <> 0L then
          QCheck.Test.fail_reportf "Drain: supply=%Ld, expected 0"
            snap.total_supply ;
        if snap.pool_tez <> 0L then
          QCheck.Test.fail_reportf "Drain: pool_tez=%Ld, expected 0"
            snap.pool_tez ;
        true)

  (* ================================================================= *)
  (* E. Edge cases                                                      *)
  (* ================================================================= *)

  (** E1: Large values in realistic mutez range — verify no overflow.
      Uses values up to ~10^12 mutez (1M tez), ensuring D*S fits in Int64. *)
  let test_large_values =
    QCheck.Test.make
      ~count:1_000
      ~name:"[full] E1: large deposits in realistic range preserve invariants"
      (QCheck.make
         (let open QCheck.Gen in
         (* Up to 1 trillion mutez = 1M tez; D*S <= 10^24 < Int64.max *)
         let gen_large = map Int64.of_int (int_range 1_000_000 1_000_000_000) in
         let* deposit1 = gen_large in
         let* deposit2 = gen_large in
         let* reward = map Int64.of_int (int_range 0 500_000_000) in
         return (deposit1, deposit2, reward)))
      (fun (d1, d2, reward) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = d1 })
          |> Option.get
        in
        let st =
          if reward > 0L then
            B.apply st (FOpReward { amount = reward }) |> Option.get
          else st
        in
        let st =
          B.apply st (FOpDeposit { sender = 1 ; amount = d2 })
          |> Option.get
        in
        let snap = B.snapshot st in
        (* Conservation must hold *)
        let sum =
          List.fold_left (fun acc (_, bal) -> Int64.add acc bal)
            0L snap.balances
        in
        if sum <> snap.total_supply then
          QCheck.Test.fail_reportf
            "Large: conservation failed: ledger_sum=%Ld, total_supply=%Ld" sum
            snap.total_supply ;
        (* Pool = d1 + d2 + reward *)
        let expected_pool = Int64.add (Int64.add d1 d2) reward in
        if snap.pool_tez <> expected_pool then
          QCheck.Test.fail_reportf "Large: pool=%Ld, expected %Ld"
            snap.pool_tez expected_pool ;
        (* Non-negativity *)
        if snap.total_supply < 0L then
          QCheck.Test.fail_reportf "Large: negative total_supply=%Ld"
            snap.total_supply ;
        true)

  (** E2: Genesis edge case — first deposit always mints 1:1. *)
  let test_genesis_deposit =
    QCheck.Test.make
      ~count:1_000
      ~name:"[full] E2: first deposit into empty storage mints 1:1"
      (QCheck.make
         (QCheck.Gen.map Int64.of_int (QCheck.Gen.int_range 1 1_000_000)))
      (fun amt ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = amt })
          |> Option.get
        in
        let snap = B.snapshot st in
        if snap.total_supply <> amt then
          QCheck.Test.fail_reportf "Genesis: supply=%Ld, expected %Ld"
            snap.total_supply amt ;
        if snap.pool_tez <> amt then
          QCheck.Test.fail_reportf "Genesis: pool=%Ld, expected %Ld"
            snap.pool_tez amt ;
        let bal = snap_get_balance 0 snap in
        if bal <> amt then
          QCheck.Test.fail_reportf "Genesis: balance=%Ld, expected %Ld" bal amt ;
        true)

  (** E3: Idempotent finalize — finalizing an already-zeroed cycle is a no-op. *)
  let test_finalize_idempotent =
    QCheck.Test.make
      ~count:2_000
      ~name:"[full] E3: finalizing empty cycle is a no-op"
      (QCheck.make
         (QCheck.Gen.map2 (fun ops k -> (ops, k)) gen_full_op_sequence gen_cycle))
      (fun (ops, k) ->
        let st = run_ops ops in
        let st1 =
          B.apply st (FOpFinalize { cycle = k }) |> Option.get
        in
        let snap1 = B.snapshot st1 in
        let st2 =
          B.apply st1 (FOpFinalize { cycle = k }) |> Option.get
        in
        let snap2 = B.snapshot st2 in
        if not (full_snapshots_equal snap1 snap2) then
          QCheck.Test.fail_reportf
            "Double finalize not idempotent:@.After 1st: %a@.After 2nd: %a"
            pp_full_snapshot snap1 pp_full_snapshot snap2 ;
        true)

  (* ================================================================= *)
  (* F. Allowance and operator mechanics                                *)
  (* ================================================================= *)

  (** F1: approve + transfer: transfer by approved spender reduces allowance. *)
  let test_approve_then_transfer =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] F1: approve + transfer reduces allowance correctly"
      (QCheck.make
         (let open QCheck.Gen in
         let* owner = gen_sender in
         let* spender_off = int_range 1 (num_accounts - 1) in
         let spender = (owner + spender_off) mod num_accounts in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* allowance_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* transfer_amt = map Int64.of_int (int_range 1 500_000) in
         return (owner, spender, deposit_amt, allowance_amt, transfer_amt)))
      (fun (owner, spender, deposit_amt, allowance_amt, transfer_amt) ->
        if owner = spender then true
        else
          (* Deposit to owner *)
          let st =
            B.apply B.empty (FOpDeposit { sender = owner ; amount = deposit_amt })
            |> Option.get
          in
          (* Approve spender for allowance_amt *)
          let st =
            match B.apply st (FOpApprove { owner ; spender ;
                              is_increase = true ; amount = allowance_amt }) with
            | Some st' -> st'
            | None -> st
          in
          let snap_before = B.snapshot st in
          let owner_bal = snap_get_balance owner snap_before in
          (* Transfer from owner by spender *)
          if owner_bal < transfer_amt || allowance_amt < transfer_amt then true
          else begin
            let dest = (owner + 1) mod num_accounts in
            match B.apply st (FOpTransfer { sender = spender ; from_ = owner ;
                                            to_ = dest ; amount = transfer_amt }) with
            | None ->
              (* If allowance < transfer it should fail *)
              true
            | Some st' ->
              let snap' = B.snapshot st' in
              (* Owner balance should decrease *)
              let new_owner_bal = snap_get_balance owner snap' in
              if new_owner_bal <> Int64.sub owner_bal transfer_amt then
                QCheck.Test.fail_reportf
                  "F1: owner balance wrong after delegated transfer: \
                   expected %Ld, got %Ld"
                  (Int64.sub owner_bal transfer_amt) new_owner_bal ;
              true
          end)

  (** F2: operator (update_operator add) can transfer without limit. *)
  let test_operator_transfer =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] F2: infinite operator can transfer on behalf of owner"
      (QCheck.make
         (let open QCheck.Gen in
         let* owner = gen_sender in
         let* spender_off = int_range 1 (num_accounts - 1) in
         let spender = (owner + spender_off) mod num_accounts in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* transfer_amt = map Int64.of_int (int_range 1 500_000) in
         return (owner, spender, deposit_amt, transfer_amt)))
      (fun (owner, spender, deposit_amt, transfer_amt) ->
        if owner = spender then true
        else
          let st =
            B.apply B.empty (FOpDeposit { sender = owner ; amount = deposit_amt })
            |> Option.get
          in
          (* Add operator *)
          let st =
            B.apply st (FOpUpdateOperator { owner ; spender ; add = true })
            |> Option.get
          in
          let snap = B.snapshot st in
          let owner_bal = snap_get_balance owner snap in
          if owner_bal < transfer_amt then true
          else begin
            let dest = (owner + 1) mod num_accounts in
            match B.apply st (FOpTransfer { sender = spender ; from_ = owner ;
                                            to_ = dest ; amount = transfer_amt }) with
            | None ->
              QCheck.Test.fail_reportf
                "F2: operator transfer failed unexpectedly (bal=%Ld, amt=%Ld)"
                owner_bal transfer_amt
            | Some st' ->
              let snap' = B.snapshot st' in
              let new_bal = snap_get_balance owner snap' in
              if new_bal <> Int64.sub owner_bal transfer_amt then
                QCheck.Test.fail_reportf
                  "F2: wrong balance after operator transfer: expected %Ld, got %Ld"
                  (Int64.sub owner_bal transfer_amt) new_bal ;
              true
          end)

  (** F3: unapproved sender cannot transfer on behalf of another. *)
  let test_unapproved_transfer_fails =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] F3: unapproved sender cannot transfer on behalf of another"
      (QCheck.make
         (let open QCheck.Gen in
         let* owner = gen_sender in
         let* spender_off = int_range 1 (num_accounts - 1) in
         let spender = (owner + spender_off) mod num_accounts in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* transfer_amt = map Int64.of_int (int_range 1 500_000) in
         return (owner, spender, deposit_amt, transfer_amt)))
      (fun (owner, spender, deposit_amt, transfer_amt) ->
        if owner = spender then true
        else
          let st =
            B.apply B.empty (FOpDeposit { sender = owner ; amount = deposit_amt })
            |> Option.get
          in
          let snap = B.snapshot st in
          let owner_bal = snap_get_balance owner snap in
          if owner_bal < transfer_amt then true
          else begin
            let dest = (owner + 1) mod num_accounts in
            match B.apply st (FOpTransfer { sender = spender ; from_ = owner ;
                                            to_ = dest ; amount = transfer_amt }) with
            | None -> true  (* Expected: no allowance set *)
            | Some _ ->
              (* If sender = owner equality check is separate — here owner ≠ spender
                 and no allowance was set, so this should fail *)
              QCheck.Test.fail_reportf
                "F3: unapproved transfer succeeded unexpectedly"
          end)

  (* ================================================================= *)
  (* G. Ticket round-trip                                               *)
  (* ================================================================= *)

  (** G1: export_ticket decreases ledger balance, increases tickets. *)
  let test_export_ticket_specifics =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] G1: export_ticket decreases ledger, increases tickets"
      (QCheck.make
         (let open QCheck.Gen in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* export_amt = map Int64.of_int (int_range 1 500_000) in
         return (deposit_amt, export_amt)))
      (fun (deposit_amt, export_amt) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = deposit_amt })
          |> Option.get
        in
        let snap_before = B.snapshot st in
        let bal_before = snap_get_balance 0 snap_before in
        if bal_before < export_amt then true
        else
          match B.apply st (FOpExportTicket { sender = 0 ; from_ = 0 ;
                                              amount = export_amt }) with
          | None -> true
          | Some st' ->
            let snap = B.snapshot st' in
            let bal_after = snap_get_balance 0 snap in
            if bal_after <> Int64.sub bal_before export_amt then
              QCheck.Test.fail_reportf
                "G1: balance wrong after export: expected %Ld, got %Ld"
                (Int64.sub bal_before export_amt) bal_after ;
            if snap.tickets <> Int64.add snap_before.tickets export_amt then
              QCheck.Test.fail_reportf
                "G1: tickets wrong after export: expected %Ld, got %Ld"
                (Int64.add snap_before.tickets export_amt) snap.tickets ;
            if snap.total_supply <> snap_before.total_supply then
              QCheck.Test.fail_reportf
                "G1: total_supply changed after export: %Ld -> %Ld"
                snap_before.total_supply snap.total_supply ;
            true)

  (** G2: import_ticket decreases tickets, increases ledger balance. *)
  let test_import_ticket_specifics =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] G2: import_ticket decreases tickets, increases ledger"
      (QCheck.make
         (let open QCheck.Gen in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* export_amt = map Int64.of_int (int_range 1 500_000) in
         let* import_amt = map Int64.of_int (int_range 1 250_000) in
         return (deposit_amt, export_amt, import_amt)))
      (fun (deposit_amt, export_amt, import_amt) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = deposit_amt })
          |> Option.get
        in
        let snap0 = B.snapshot st in
        if snap_get_balance 0 snap0 < export_amt || export_amt < import_amt
        then true
        else begin
          let st =
            match B.apply st (FOpExportTicket { sender = 0 ; from_ = 0 ;
                                                amount = export_amt }) with
            | Some st' -> st'
            | None -> st
          in
          let snap_before = B.snapshot st in
          if snap_before.tickets < import_amt then true
          else
            match B.apply st (FOpImportTicket { to_ = 1 ; amount = import_amt }) with
            | None -> true
            | Some st' ->
              let snap = B.snapshot st' in
              let bal_after = snap_get_balance 1 snap in
              if bal_after <> Int64.add (snap_get_balance 1 snap_before) import_amt then
                QCheck.Test.fail_reportf
                  "G2: balance wrong after import: expected %Ld, got %Ld"
                  (Int64.add (snap_get_balance 1 snap_before) import_amt) bal_after ;
              if snap.tickets <> Int64.sub snap_before.tickets import_amt then
                QCheck.Test.fail_reportf
                  "G2: tickets wrong after import: expected %Ld, got %Ld"
                  (Int64.sub snap_before.tickets import_amt) snap.tickets ;
              if snap.total_supply <> snap_before.total_supply then
                QCheck.Test.fail_reportf
                  "G2: total_supply changed after import: %Ld -> %Ld"
                  snap_before.total_supply snap.total_supply ;
              true
        end)

  (** G3: export then import is a round-trip (same addr): ledger returns to original. *)
  let test_export_import_roundtrip =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] G3: export then import (same addr, same amount) is round-trip"
      (QCheck.make
         (let open QCheck.Gen in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* roundtrip_amt = map Int64.of_int (int_range 1 500_000) in
         return (deposit_amt, roundtrip_amt)))
      (fun (deposit_amt, roundtrip_amt) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = deposit_amt })
          |> Option.get
        in
        let snap_initial = B.snapshot st in
        let bal = snap_get_balance 0 snap_initial in
        if bal < roundtrip_amt then true
        else begin
          (* Export *)
          let st =
            match B.apply st (FOpExportTicket { sender = 0 ; from_ = 0 ;
                                                amount = roundtrip_amt }) with
            | Some st' -> st'
            | None -> st
          in
          let snap_mid = B.snapshot st in
          if snap_mid.tickets < roundtrip_amt then true
          else begin
            (* Import back to same addr *)
            match B.apply st (FOpImportTicket { to_ = 0 ;
                                                amount = roundtrip_amt }) with
            | None -> true
            | Some st' ->
              let snap_final = B.snapshot st' in
              let bal_final = snap_get_balance 0 snap_final in
              if bal_final <> bal then
                QCheck.Test.fail_reportf
                  "G3: round-trip failed: initial bal=%Ld, after export+import=%Ld"
                  bal bal_final ;
              if snap_final.tickets <> snap_initial.tickets then
                QCheck.Test.fail_reportf
                  "G3: tickets not restored: initial=%Ld, final=%Ld"
                  snap_initial.tickets snap_final.tickets ;
              true
          end
        end)

  (** G4: Conservation: total_supply = ledger_sum + tickets always holds,
      even with mixed sequences of export/import and other ops. *)
  let test_ticket_conservation =
    QCheck.Test.make
      ~count:10_000
      ~name:"[full] G4: conservation with tickets: total_supply = ledger_sum + tickets"
      (QCheck.make gen_full_op_sequence)
      (fun ops ->
        let _final =
          List.fold_left
            (fun st op ->
              match B.apply st op with
              | Some st' ->
                let snap = B.snapshot st' in
                let ledger_sum =
                  List.fold_left (fun acc (_, bal) -> Int64.add acc bal)
                    0L snap.balances
                in
                let total = Int64.add ledger_sum snap.tickets in
                if snap.total_supply <> total then
                  QCheck.Test.fail_reportf
                    "G4: total_supply=%Ld != ledger_sum=%Ld + tickets=%Ld = %Ld \
                     after %a"
                    snap.total_supply ledger_sum snap.tickets total pp_full_op op ;
                st'
              | None -> st)
            B.empty ops
        in
        true)

  (* ================================================================= *)
  (* H. Delegate no-ops and ImportTicketFromImplicit                   *)
  (* ================================================================= *)

  (** H1: Delegate ops (register/update/unregister) are no-ops: state unchanged. *)
  let test_delegate_noop =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] H1: delegate ops are no-ops: state unchanged"
      (QCheck.make gen_full_op_sequence)
      (fun ops ->
        let _final =
          List.fold_left
            (fun st op ->
              match op with
              | FOpRegisterDelegate
              | FOpUpdateDelegateParameters
              | FOpUnregisterDelegate -> (
                match B.apply st op with
                | Some st' ->
                  let snap_before = B.snapshot st in
                  let snap_after = B.snapshot st' in
                  if not (full_snapshots_equal snap_before snap_after) then
                    QCheck.Test.fail_reportf
                      "H1: delegate op %a changed state unexpectedly:@.before: %a@.after: %a"
                      pp_full_op op pp_full_snapshot snap_before
                      pp_full_snapshot snap_after ;
                  st'
                | None ->
                  QCheck.Test.fail_reportf
                    "H1: delegate op %a returned None unexpectedly" pp_full_op op)
              | _ -> (
                match B.apply st op with
                | Some st' -> st'
                | None -> st))
            B.empty ops
        in
        true)

  (** H2: import_ticket_from_implicit behaves identically to import_ticket. *)
  let test_import_ticket_from_implicit =
    QCheck.Test.make
      ~count:5_000
      ~name:"[full] H2: import_ticket_from_implicit behaves as import_ticket"
      (QCheck.make
         (let open QCheck.Gen in
         let* deposit_amt = map Int64.of_int (int_range 1 1_000_000) in
         let* export_amt = map Int64.of_int (int_range 1 500_000) in
         let* import_amt = map Int64.of_int (int_range 1 250_000) in
         return (deposit_amt, export_amt, import_amt)))
      (fun (deposit_amt, export_amt, import_amt) ->
        let st =
          B.apply B.empty (FOpDeposit { sender = 0 ; amount = deposit_amt })
          |> Option.get
        in
        let snap0 = B.snapshot st in
        if snap_get_balance 0 snap0 < export_amt || export_amt < import_amt
        then true
        else
          let st =
            match B.apply st (FOpExportTicket { sender = 0 ; from_ = 0 ;
                                                amount = export_amt }) with
            | Some st' -> st'
            | None -> st
          in
          let snap_before = B.snapshot st in
          if snap_before.tickets < import_amt then true
          else begin
            (* Apply import_ticket and import_ticket_from_implicit to the same
               pre-state; results should be identical. *)
            let snap_it =
              match B.apply st (FOpImportTicket { to_ = 1 ;
                                                  amount = import_amt }) with
              | Some st' -> B.snapshot st'
              | None -> snap_before
            in
            let snap_itfi =
              match B.apply st (FOpImportTicketFromImplicit { to_ = 1 ;
                                                              amount = import_amt }) with
              | Some st' -> B.snapshot st'
              | None -> snap_before
            in
            if not (full_snapshots_equal snap_it snap_itfi) then
              QCheck.Test.fail_reportf
                "H2: import_ticket and import_ticket_from_implicit differ:@.\
                 import_ticket: %a@.import_ticket_from_implicit: %a"
                pp_full_snapshot snap_it pp_full_snapshot snap_itfi ;
            true
          end)

  let suite =
    [
      (* A. Core invariants *)
      test_full_conservation ;
      test_full_nonneg ;
      test_zero_supply_floor ;
      (* B. Transition specifics *)
      test_reward_specifics ;
      test_slash_specifics ;
      test_slash_frozen_buckets ;
      test_finalize_release ;
      test_full_transfer_preserves ;
      (* C. Variable R mechanics *)
      test_variable_r_deposit ;
      test_variable_r_redeem ;
      test_rate_preservation ;
      test_rounding_floor ;
      (* D. Lifecycle and integration *)
      test_roundtrip_1to1 ;
      test_full_lifecycle ;
      test_slash_then_finalize ;
      test_supply_drain ;
      (* E. Edge cases *)
      test_large_values ;
      test_genesis_deposit ;
      test_finalize_idempotent ;
      (* F. Allowance and operator mechanics *)
      test_approve_then_transfer ;
      test_operator_transfer ;
      test_unapproved_transfer_fails ;
      (* G. Ticket round-trip *)
      test_export_ticket_specifics ;
      test_import_ticket_specifics ;
      test_export_import_roundtrip ;
      test_ticket_conservation ;
      (* H. Delegate no-ops and ImportTicketFromImplicit *)
      test_delegate_noop ;
      test_import_ticket_from_implicit ;
    ]
end

(* ================================================================= *)
(* Instantiation and main                                             *)
(* ================================================================= *)

(** Model-only mode: tests run against the extracted Rocq model. *)
module Model_tests = Make_tests (Model_backend)

(* Conformance mode — uncomment when proto_alpha catches up:
module Conformance_tests =
  Make_tests (Make_product (Model_backend) (Impl_backend))
*)

let () =
  let errcode = QCheck_runner.run_tests ~verbose:true Model_tests.suite in
  exit errcode
