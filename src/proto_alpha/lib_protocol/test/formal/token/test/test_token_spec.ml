(** test_token_spec — QCheck property-based tests for the Token formal model.

    Exercises the extracted OCaml model (TokenTypes) against its key invariants:
    1. Conservation: ledger_sum(balances) = total_supply after every operation.
    2. Non-negativity: every balance is >= 0.
    3. Failure guards: operations fail exactly when expected.

    The extracted model uses [Val v] for success and [Err e] for failure
    (see token_model_shims.ml for the [tres_result] type).
*)

open TokenTypes
open Token_model_shims

(* =========================================================================
   Helpers
   ========================================================================= *)

let ledger_sum_ocaml (l : ledger) : int =
  List.fold_right (fun (_, v) acc -> v + acc) l 0

let conservation_holds (st : token_state) : bool =
  ledger_sum_ocaml st.balances = st.total_supply

let nonneg_holds (st : token_state) : bool =
  List.for_all (fun (_, v) -> v >= 0) st.balances

let inv (st : token_state) : bool = conservation_holds st && nonneg_holds st

(* =========================================================================
   Generators and arbitraries
   ========================================================================= *)

let gen_state : token_state QCheck.Gen.t =
  let open QCheck.Gen in
  let* n = int_range 1 5 in
  let* addrs = list_repeat n (int_bound 9) in
  let* amts  = list_repeat n (int_range 1 100) in
  let st0 = ref empty_state in
  List.iter2
    (fun c a ->
       match do_mint !st0 c a with
       | Val st' -> st0 := st'
       | Err _   -> ())
    addrs amts ;
  return !st0

let print_state st =
  Printf.sprintf "{ts=%d;bal=[%s]}"
    st.total_supply
    (String.concat "," (List.map (fun (a,v) -> Printf.sprintf "%d:%d" a v) st.balances))

let arb_state   = QCheck.make ~print:print_state gen_state
let arb_address = QCheck.make ~print:string_of_int (QCheck.Gen.int_bound 9)
let arb_amount  = QCheck.make ~print:string_of_int (QCheck.Gen.int_bound 200)

(* =========================================================================
   PBT properties
   ========================================================================= *)

(** Mint preserves conservation and non-negativity. *)
let t_mint_conservation =
  QCheck.Test.make
    ~name:"mint_preserves_invariants" ~count:1000
    QCheck.(triple arb_state arb_address arb_amount)
    (fun (st, c, amount) ->
       match do_mint st c amount with
       | Err _   -> true
       | Val st' -> inv st')

(** Burn preserves conservation when it succeeds. *)
let t_burn_conservation =
  QCheck.Test.make
    ~name:"burn_preserves_invariants" ~count:1000
    QCheck.(triple arb_state arb_address arb_amount)
    (fun (st, c, amount) ->
       match do_burn st c amount with
       | Err _   -> true
       | Val st' -> inv st')

(** Move preserves conservation when it succeeds. *)
let t_move_conservation =
  QCheck.Test.make
    ~name:"move_preserves_invariants" ~count:1000
    QCheck.(quad arb_state arb_address arb_address arb_amount)
    (fun (st, src, dst, amount) ->
       match do_move st src dst amount with
       | Err _   -> true
       | Val st' -> inv st')

(** Move preserves total_supply. *)
let t_move_supply =
  QCheck.Test.make
    ~name:"move_preserves_total_supply" ~count:1000
    QCheck.(quad arb_state arb_address arb_address arb_amount)
    (fun (st, src, dst, amount) ->
       match do_move st src dst amount with
       | Err _   -> true
       | Val st' -> st'.total_supply = st.total_supply)

(** Mint increases total_supply by exactly amount (when it succeeds). *)
let t_mint_supply =
  QCheck.Test.make
    ~name:"mint_increases_supply_by_amount" ~count:1000
    QCheck.(triple arb_state arb_address arb_amount)
    (fun (st, c, amount) ->
       match do_mint st c amount with
       | Err _   -> true
       | Val st' -> st'.total_supply = st.total_supply + amount)

(** Burn decreases total_supply by exactly amount (when it succeeds). *)
let t_burn_supply =
  QCheck.Test.make
    ~name:"burn_decreases_supply_by_amount" ~count:1000
    QCheck.(triple arb_state arb_address arb_amount)
    (fun (st, c, amount) ->
       match do_burn st c amount with
       | Err _   -> true
       | Val st' -> st'.total_supply = st.total_supply - amount)

(** Burn fails iff insufficient balance (given amount >= 0). *)
let t_burn_failure =
  QCheck.Test.make
    ~name:"burn_fails_iff_insufficient_balance" ~count:1000
    QCheck.(triple arb_state arb_address arb_amount)
    (fun (st, c, amount) ->
       let bal = ledger_get st.balances c in
       match do_burn st c amount with
       | Err (InsufficientBalance _) -> bal < amount
       | Err NegativeAmount          -> amount < 0
       | Val _                       -> bal >= amount && amount >= 0)

(** Transfer (unified): all four combinations preserve invariants. *)
let t_transfer_conservation =
  QCheck.Test.make
    ~name:"transfer_preserves_invariants" ~count:2000
    QCheck.(quad
      arb_state
      (oneofl [GiverSource; GiverContainer 0; GiverContainer 1])
      (oneofl [ReceiverSink; ReceiverContainer 2; ReceiverContainer 3])
      arb_amount)
    (fun (st, g, r, amount) ->
       match transfer st g r amount with
       | Err _   -> true
       | Val st' -> inv st')

(* =========================================================================
   Ground-term regression tests
   ========================================================================= *)

let check_eq ~name computed expected =
  QCheck.Test.make ~name ~count:1 QCheck.unit (fun () -> computed = expected)

let t_ex_mint =
  check_eq ~name:"example_mint_10"
    (do_mint empty_state 0 10)
    (Val { balances = [(0, 10)]; total_supply = 10 })

let t_ex_burn =
  let st1 = { balances = [(0, 10)]; total_supply = 10 } in
  check_eq ~name:"example_burn_5"
    (do_burn st1 0 5)
    (Val { balances = [(0, 5)]; total_supply = 5 })

let t_ex_move =
  let st = { balances = [(0, 10)]; total_supply = 10 } in
  check_eq ~name:"example_move_3"
    (do_move st 0 1 3)
    (Val { balances = [(1, 3); (0, 7)]; total_supply = 10 })

let t_ex_burn_fail =
  let st = { balances = [(0, 3)]; total_supply = 3 } in
  check_eq ~name:"example_burn_fails"
    (do_burn st 0 5)
    (Err (InsufficientBalance (0, 3, 5)))

let t_ex_move_fail =
  let st = { balances = [(0, 2)]; total_supply = 2 } in
  check_eq ~name:"example_move_fails"
    (do_move st 0 1 5)
    (Err (InsufficientBalance (0, 2, 5)))

(* =========================================================================
   Entry point
   ========================================================================= *)

let () =
  QCheck_base_runner.run_tests_main
    [ t_mint_conservation
    ; t_burn_conservation
    ; t_move_conservation
    ; t_move_supply
    ; t_mint_supply
    ; t_burn_supply
    ; t_burn_failure
    ; t_transfer_conservation
    ; t_ex_mint
    ; t_ex_burn
    ; t_ex_move
    ; t_ex_burn_fail
    ; t_ex_move_fail
    ]
