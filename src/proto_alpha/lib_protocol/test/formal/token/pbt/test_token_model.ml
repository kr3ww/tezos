(* =========================================================================
   test_token_model.ml — QCheck property-based tests for the token model
   =========================================================================

   Tests the properties proved in TokenProofs.v against the extracted model:

   1. transfer_supply_delta:
      transfer eq_dec s g r amount = Some s' =>
        s'.ts_supply = s.ts_supply + supply_delta g r amount

   2. transfer_balance_delta:
      transfer eq_dec s g r amount = Some s' =>
        for each container c:
          s'.ts_ledger c = s.ts_ledger c + rcv_delta c - gvr_delta c

   3. transfer_n_supply_delta:
      transfer_n s givers r = Some s' =>
        s'.ts_supply = s.ts_supply + sum_minted givers
          - (if is_to_burner r then sum_amounts givers else 0)

   4. No underflow: successful transfer never produces negative balances.
*)

open Token_model

(* =========================================================================
   Generators
   =========================================================================*)

let all_containers =
  [ CT_Contract; CT_Collected_commitments; CT_Frozen_deposits;
    CT_Unstaked_frozen_deposits; CT_CLST_deposits;
    CT_CLST_redeemed_frozen_deposits; CT_Block_fees; CT_Frozen_bonds ]

let gen_minter =
  QCheck.Gen.oneofl
    [ Invoice; Bootstrap; Initial_commitments; Revelation_rewards;
      Attesting_rewards; Baking_rewards; Baking_bonuses;
      Dal_attesting_rewards; Minted; Liquidity_baking_subsidies;
      Sc_rollup_refutation_rewards ]

let gen_burner =
  QCheck.Gen.oneofl
    [ Storage_fees; Double_signing_punishments; Lost_attesting_rewards;
      Lost_dal_attesting_rewards; Sc_rollup_refutation_punishments; Burned ]

let gen_container = QCheck.Gen.oneofl all_containers

let gen_giver =
  QCheck.Gen.frequency
    [ (1, QCheck.Gen.map (fun m -> From_minter m) gen_minter);
      (3, QCheck.Gen.map (fun c -> From_container c) gen_container) ]

let gen_receiver =
  QCheck.Gen.frequency
    [ (1, QCheck.Gen.map (fun b -> To_burner b) gen_burner);
      (3, QCheck.Gen.map (fun c -> To_container c) gen_container) ]

let gen_amount = QCheck.Gen.int_range 0 1000

(* A state where supply = sum of all container balances *)
let gen_state =
  let open QCheck.Gen in
  let* balances =
    list_size (return (List.length all_containers)) (int_range 0 500) in
  let tbl = List.combine all_containers balances in
  let ledger c = List.assoc c tbl in
  let supply = List.fold_left ( + ) 0 balances in
  return {ts_supply = supply; ts_ledger = ledger}

let gen_giver_amount_list =
  QCheck.Gen.(list_size (int_range 0 5) (pair gen_giver gen_amount))

(* =========================================================================
   Properties
   =========================================================================*)

(* Property 1: transfer_supply_delta *)
let prop_transfer_supply_delta =
  QCheck.Test.make
    ~name:"transfer_supply_delta"
    ~count:2000
    (QCheck.make QCheck.Gen.(
      let* s = gen_state in
      let* g = gen_giver in
      let* r = gen_receiver in
      let* amount = gen_amount in
      return (s, g, r, amount)))
    (fun (s, g, r, amount) ->
      match ct_transfer container_tag_eq_dec s g r amount with
      | None -> true
      | Some s' ->
          s'.ts_supply = s.ts_supply + supply_delta g r amount)

(* Property 2: transfer_balance_delta *)
let prop_transfer_balance_delta =
  QCheck.Test.make
    ~name:"transfer_balance_delta"
    ~count:2000
    (QCheck.make QCheck.Gen.(
      let* s = gen_state in
      let* g = gen_giver in
      let* r = gen_receiver in
      let* amount = gen_amount in
      return (s, g, r, amount)))
    (fun (s, g, r, amount) ->
      match ct_transfer container_tag_eq_dec s g r amount with
      | None -> true
      | Some s' ->
          List.for_all (fun c ->
            let rcv_delta =
              match r with
              | To_container c_dst when container_tag_eq_dec c c_dst -> amount
              | _ -> 0
            in
            let gvr_delta =
              match g with
              | From_container c_src when container_tag_eq_dec c c_src -> amount
              | _ -> 0
            in
            s'.ts_ledger c = s.ts_ledger c + rcv_delta - gvr_delta
          ) all_containers)

(* Property 3: transfer_n_supply_delta *)
let prop_transfer_n_supply_delta =
  QCheck.Test.make
    ~name:"transfer_n_supply_delta"
    ~count:2000
    (QCheck.make QCheck.Gen.(
      let* s = gen_state in
      let* givers = gen_giver_amount_list in
      let* r = gen_receiver in
      return (s, givers, r)))
    (fun (s, givers, r) ->
      match ct_transfer_n s givers r with
      | None -> true
      | Some s' ->
          let expected =
            s.ts_supply
            + sum_minted givers
            - (if is_to_burner r then sum_amounts givers else 0)
          in
          s'.ts_supply = expected)

(* Property 4: successful transfer never produces negative balances *)
let prop_no_negative_balance =
  QCheck.Test.make
    ~name:"no_negative_balance"
    ~count:2000
    (QCheck.make QCheck.Gen.(
      let* s = gen_state in
      let* g = gen_giver in
      let* r = gen_receiver in
      let* amount = gen_amount in
      return (s, g, r, amount)))
    (fun (s, g, r, amount) ->
      match ct_transfer container_tag_eq_dec s g r amount with
      | None -> true
      | Some s' ->
          List.for_all (fun c -> s'.ts_ledger c >= 0) all_containers
          && s'.ts_supply >= 0)

let () =
  QCheck_runner.run_tests_main
    [ prop_transfer_supply_delta;
      prop_transfer_balance_delta;
      prop_transfer_n_supply_delta;
      prop_no_negative_balance ]
