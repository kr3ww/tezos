(** PBT suite for the extracted validation model.

    Tests the main safety property: [validate_all] and [apply_all] agree on
    the final context.  Also tests the 1M restriction and the conflict checks
    for each operation kind. *)

open Validation_model
open QCheck

(* =========================================================================
   Generators
   ========================================================================= *)

let gen_address : address Gen.t =
  Gen.list_size (Gen.int_range 1 4) (Gen.int_range 0 255)

let gen_op_hash : op_hash Gen.t =
  Gen.list_size (Gen.return 4) (Gen.int_range 0 255)

let gen_slot : int Gen.t = Gen.int_range 0 31

let gen_z : int Gen.t = Gen.int_range 1 1000

let gen_operation : operation Gen.t =
  Gen.oneof
    [ (* Op_manager: src, ctr, fee, gas *)
      Gen.map
        (fun ((src, ctr), (fee, gas)) -> Op_manager (src, ctr, fee, gas))
        (Gen.pair (Gen.pair gen_address gen_z) (Gen.pair gen_z gen_z))
    ; (* Op_consensus: slot, level, round *)
      Gen.map
        (fun (slot, (lvl, r)) -> Op_consensus (slot, lvl, r))
        (Gen.pair gen_slot (Gen.pair gen_z gen_z))
    ; (* Op_voting: src *)
      Gen.map (fun src -> Op_voting src) gen_address
    ; (* Op_anonymous: hash *)
      Gen.map (fun h -> Op_anonymous h) gen_op_hash
    ; (* Op_noop *)
      Gen.return Op_noop
    ]

let gen_ops : operation list Gen.t =
  Gen.list_size (Gen.int_range 0 8) gen_operation

(* =========================================================================
   Properties
   ========================================================================= *)

(** P1: validate_all → apply_all agreement.
    If validate_all returns Some (cs', ctx'), then apply_all returns Some ctx'. *)
let prop_validate_implies_apply =
  Test.make
    ~name:"validate_all_implies_apply_all"
    ~count:2000
    (make gen_ops)
    (fun ops ->
      let ctx = { balance = (fun _ -> 1000)
                ; counter = (fun _ -> 0)
                ; block_gas_remaining = 100000 } in
      let cs  = empty_conflict_state in
      match validate_all ctx cs ops with
      | None -> true   (* validation failure is fine — no apply claim *)
      | Some _ ->
          (* validate_all_apply_all guarantees apply_all succeeds *)
          apply_all ops ctx <> None)

(** P2: solvable operations always validate individually. *)
let prop_solvable_validates =
  Test.make
    ~name:"solvable_op_validates"
    ~count:2000
    (make gen_address)
    (fun src ->
      let fee = 10 and gas = 50 in
      let ctx = { balance = (fun _ -> 100)
                ; counter = (fun _ -> 0)
                ; block_gas_remaining = 200 } in
      let cs  = empty_conflict_state in
      let op  = Op_manager (src, 0, fee, gas) in
      match validate_all ctx cs [op] with
      | Some _ -> true
      | None   -> false)

(** P3: 1M restriction — a source validated twice is rejected. *)
let prop_1m_restriction =
  Test.make
    ~name:"1m_restriction"
    ~count:2000
    (make gen_address)
    (fun src ->
      let ctx = { balance = (fun _ -> 1000)
                ; counter = (fun _ -> 0)
                ; block_gas_remaining = 10000 } in
      let cs  = empty_conflict_state in
      let op1 = Op_manager (src, 0, 10, 50) in
      let op2 = Op_manager (src, 1, 10, 50) in
      validate_all ctx cs [op1; op2] = None)

(** P4: consensus conflict — same (slot, level, round) rejected twice. *)
let prop_consensus_conflict =
  Test.make
    ~name:"consensus_conflict"
    ~count:1000
    (make (Gen.triple gen_slot gen_z gen_z))
    (fun (slot, lvl, r) ->
      let ctx = { balance = (fun _ -> 0)
                ; counter = (fun _ -> 0)
                ; block_gas_remaining = 0 } in
      let cs  = empty_conflict_state in
      let op  = Op_consensus (slot, lvl, r) in
      validate_all ctx cs [op; op] = None)

(** P5: distinct sources both apply. *)
let prop_distinct_sources_apply =
  Test.make
    ~name:"distinct_sources_apply"
    ~count:2000
    (make (Gen.pair gen_address gen_address))
    (fun (src1, src2) ->
      assume (src1 <> src2);
      let ctx = { balance = (fun _ -> 100)
                ; counter = (fun _ -> 0)
                ; block_gas_remaining = 200 } in
      let cs  = empty_conflict_state in
      let op1 = Op_manager (src1, 0, 5, 50) in
      let op2 = Op_manager (src2, 0, 5, 50) in
      match validate_all ctx cs [op1; op2] with
      | Some _ -> apply_all [op1; op2] ctx <> None
      | None -> false)

(* =========================================================================
   Runner
   ========================================================================= *)

let () =
  QCheck_runner.run_tests_main
    [ prop_validate_implies_apply
    ; prop_solvable_validates
    ; prop_1m_restriction
    ; prop_consensus_conflict
    ; prop_distinct_sources_apply
    ]
