(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol (tzx account triage)
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                  -- --file test_tzx_triage.ml
    Subject:      SA-v2 tzx accounts: pre-funding a fresh tzx address,
                  the [Init_account] commit flow (validation checks,
                  install at apply, post-install operation through the
                  v2 authenticator), and the cross-arm rejections. *)

open Protocol
open Alpha_context

let tzx_account =
  Implicit_account_repr.hash_tzx
    [Bytes.of_string "test-template"; Bytes.of_string "test-salt"]

(* Pre-funding: a plain transfer to a never-seen tzx address must
   allocate the account (balance + counter, no [Manager] slot) and
   succeed. *)
let test_prefund_tzx_address () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let tzx_contract = Contract.Implicit tzx_account in
  let amount = Tez.of_mutez_exn 5_000_000L in
  let* op = Op.transaction (B blk) bootstrap tzx_contract amount in
  let* blk = Block.bake ~operation:op blk in
  Assert.balance_is ~loc:__LOC__ (B blk) tzx_contract amount

(* A manager operation sourced at a tzx account is rejected at
   validation with [Tzx_account_not_initialized] when no
   [Init_account] is in the batch, even if the account holds a
   balance. *)
let test_tzx_source_rejected () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let tzx_contract = Contract.Implicit tzx_account in
  (* Pre-fund so the rejection cannot be a trivial empty-account one. *)
  let* op =
    Op.transaction (B blk) bootstrap tzx_contract (Tez.of_mutez_exn 5_000_000L)
  in
  let* blk = Block.bake ~operation:op blk in
  let* counter = Context.Contract.counter (B blk) tzx_contract in
  let contents =
    Single
      (Manager_operation
         {
           source = tzx_account;
           fee = Tez.one_mutez;
           counter = Manager_counter.succ counter;
           operation =
             Transaction
               {
                 amount = Tez.one_mutez;
                 parameters = Script.unit_parameter;
                 entrypoint = Entrypoint.default;
                 destination = bootstrap;
               };
           gas_limit = Gas.Arith.integral_of_int_exn 30_000;
           storage_limit = Z.zero;
         })
  in
  let op =
    Op.pack_operation (B blk) (Some (Signature_alone Signature.zero)) contents
  in
  let* i = Incremental.begin_construction blk in
  let*! res = Incremental.add_operation i op in
  Assert.proto_error ~loc:__LOC__ res (function
    | Authenticator_contract.Tzx_account_not_initialized source ->
        Implicit_account_repr.equal source tzx_account
    | _ -> false)

(* --- SA-v2 Init_account flow ------------------------------------- *)

let code_ref = Authenticator_template.key_ring_v2_hash

(* Optimized-form v2 KeyRing storage: { Pair "<name>" 0x<pk-bytes> }. *)
let initial_storage_expr ?(readable = false) keys =
  let open Environment.Micheline in
  let loc = 0 in
  let entries =
    List.map
      (fun (name, (pk : Signature.public_key)) ->
        let pk_value =
          if readable then String (loc, Signature.Public_key.to_b58check pk)
          else
            Bytes
              ( loc,
                Data_encoding.Binary.to_bytes_exn
                  Signature.Public_key.encoding
                  pk )
        in
        Prim
          ( loc,
            Michelson_v1_primitives.D_Pair,
            [String (loc, name); pk_value],
            [] ))
      keys
  in
  strip_locations (Seq (loc, entries))

let tzx_of ~storage_expr ~salt =
  let storage_bytes =
    Data_encoding.Binary.to_bytes_exn Script.expr_encoding storage_expr
  in
  Implicit_account_repr.hash_tzx
    [Script_expr_hash.to_bytes code_ref; storage_bytes; salt]

let init_account_contents ~blk ~source ~storage_expr ~salt =
  let open Lwt_result_wrap_syntax in
  let* counter = Context.Contract.counter (B blk) (Contract.Implicit source) in
  return
    (Single
       (Manager_operation
          {
            source;
            fee = Tez.of_mutez_exn 1_000_000L;
            counter = Manager_counter.succ counter;
            operation =
              Init_account
                {
                  code_ref;
                  initial_storage = Script.lazy_expr storage_expr;
                  salt;
                };
            gas_limit = Gas.Arith.integral_of_int_exn 100_000;
            storage_limit = Z.of_int 1_000;
          }))

let prefund blk bootstrap dest =
  let open Lwt_result_wrap_syntax in
  let* op =
    Op.transaction
      (B blk)
      bootstrap
      (Contract.Implicit dest)
      (Tez.of_mutez_exn 50_000_000L)
  in
  Block.bake ~operation:op blk

(* Happy path: pre-fund the counterfactual address, commit it with an
   [Init_account] signed by the keyring's "default" key, then operate
   the account through the installed v2 authenticator. *)
let test_init_account_flow () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let account = Account.new_account () in
  let storage_expr = initial_storage_expr [("default", account.pk)] in
  let salt = Bytes.of_string "flow-salt" in
  let tzx = tzx_of ~storage_expr ~salt in
  let* blk = prefund blk bootstrap tzx in
  let* contents = init_account_contents ~blk ~source:tzx ~storage_expr ~salt in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list contents)
  in
  let* blk = Block.bake ~operation:op blk in
  (* The install burned the authenticator's storage from the account's
     own balance, on top of the fee. *)
  let* balance_after =
    Context.Contract.balance (B blk) (Contract.Implicit tzx)
  in
  let*?@ prefund_minus_fee =
    Tez.(of_mutez_exn 50_000_000L -? of_mutez_exn 1_000_000L)
  in
  let* () =
    Assert.lt
      ~loc:__LOC__
      Tez.compare
      "expected the install burn to debit the account beyond the fee"
      Tez.pp
      balance_after
      prefund_minus_fee
  in
  (* The authenticator is installed at the tzx address. *)
  let* alpha_ctxt = Context.get_alpha_ctxt (B blk) in
  let*@ installed =
    Internal_for_authenticator_contract.is_installed alpha_ctxt tzx
  in
  let* () =
    if installed then return_unit
    else failwith "expected the tzx account to be initialized after apply"
  in
  (* The account now operates through the installed v2 authenticator:
     a plain transfer signed by the same key validates via the view
     path. Built by hand: the [Op] helpers resolve signers through the
     pkh-bound account table. *)
  let* counter = Context.Contract.counter (B blk) (Contract.Implicit tzx) in
  let transfer =
    Single
      (Manager_operation
         {
           source = tzx;
           fee = Tez.of_mutez_exn 1_000_000L;
           counter = Manager_counter.succ counter;
           operation =
             Transaction
               {
                 amount = Tez.of_mutez_exn 1_000_000L;
                 parameters = Script.unit_parameter;
                 entrypoint = Entrypoint.default;
                 destination = bootstrap;
               };
           gas_limit = Gas.Arith.integral_of_int_exn 100_000;
           storage_limit = Z.zero;
         })
  in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list transfer)
  in
  let* blk = Block.bake ~operation:op blk in
  (* Admin self-call: %add_key through the protocol's
     sender == destination gate, running the v2 template's code path. *)
  let extra = Account.new_account () in
  let* counter = Context.Contract.counter (B blk) (Contract.Implicit tzx) in
  let parameters =
    let open Environment.Micheline in
    Script.lazy_expr
      (strip_locations
         (Prim
            ( 0,
              Michelson_v1_primitives.D_Pair,
              [
                String (0, "extra");
                String (0, Signature.Public_key.to_b58check extra.pk);
              ],
              [] )))
  in
  let add_key =
    Single
      (Manager_operation
         {
           source = tzx;
           fee = Tez.of_mutez_exn 1_000_000L;
           counter = Manager_counter.succ counter;
           operation =
             Transaction
               {
                 amount = Tez.zero;
                 parameters;
                 entrypoint = Entrypoint.of_string_strict_exn "add_key";
                 destination = Contract.Implicit tzx;
               };
           gas_limit = Gas.Arith.integral_of_int_exn 100_000;
           storage_limit = Z.of_int 1_000;
         })
  in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list add_key)
  in
  let* (_blk : Block.t) = Block.bake ~operation:op blk in
  return_unit

(* The source must equal the address derived from the payload. *)
let test_init_account_address_mismatch () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let account = Account.new_account () in
  let storage_expr = initial_storage_expr [("default", account.pk)] in
  let salt = Bytes.of_string "mismatch-salt" in
  let wrong_tzx = tzx_of ~storage_expr ~salt:(Bytes.of_string "another-salt") in
  let* blk = prefund blk bootstrap wrong_tzx in
  let* contents =
    init_account_contents ~blk ~source:wrong_tzx ~storage_expr ~salt
  in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list contents)
  in
  let* i = Incremental.begin_construction blk in
  let*! res = Incremental.add_operation i op in
  Assert.proto_error ~loc:__LOC__ res (function
    | Validate_errors.Manager.Init_account_address_mismatch _ -> true
    | _ -> false)

(* An [Init_account] against a pkh-backed source is invalid (cross-arm
   rule). *)
let test_init_account_with_pkh_source () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let src =
    match bootstrap with
    | Contract.Implicit src -> src
    | _ -> Stdlib.failwith "expected implicit bootstrap"
  in
  let account = Account.new_account () in
  let storage_expr = initial_storage_expr [("default", account.pk)] in
  let salt = Bytes.of_string "pkh-source-salt" in
  let* contents = init_account_contents ~blk ~source:src ~storage_expr ~salt in
  let* bootstrap_account =
    Account.find
      (Implicit_account_repr.Forbidden.to_pkh
         (Account.pkh_of_contract_exn bootstrap))
  in
  let* op =
    Op.sign
      (B blk)
      bootstrap_account.sk
      (Context.branch (B blk))
      (Contents_list contents)
  in
  let* i = Incremental.begin_construction blk in
  let*! res = Incremental.add_operation i op in
  Assert.proto_error ~loc:__LOC__ res (function
    | Validate_errors.Manager.Init_account_with_non_tzx_source _ -> true
    | _ -> false)

(* Readable-form storage is rejected even when the address was derived
   from those very bytes: SA-v2 pins Optimized form on the wire. *)
let test_init_account_readable_storage_rejected () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let account = Account.new_account () in
  let storage_expr =
    initial_storage_expr ~readable:true [("default", account.pk)]
  in
  let salt = Bytes.of_string "readable-salt" in
  let tzx = tzx_of ~storage_expr ~salt in
  let* blk = prefund blk bootstrap tzx in
  let* contents = init_account_contents ~blk ~source:tzx ~storage_expr ~salt in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list contents)
  in
  let* i = Incremental.begin_construction blk in
  let*! res = Incremental.add_operation i op in
  Assert.proto_error ~loc:__LOC__ res (function
    | Authenticator.Invalid_initial_storage _ -> true
    | _ -> false)

(* The install's storage burn is bounded by the operation's
   storage_limit: a zero limit cannot pay for the authenticator
   bytes. *)
let test_init_account_storage_limit () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let account = Account.new_account () in
  let storage_expr = initial_storage_expr [("default", account.pk)] in
  let salt = Bytes.of_string "limit-salt" in
  let tzx = tzx_of ~storage_expr ~salt in
  let* blk = prefund blk bootstrap tzx in
  let* contents = init_account_contents ~blk ~source:tzx ~storage_expr ~salt in
  let contents =
    match contents with
    | Single (Manager_operation c) ->
        Single (Manager_operation {c with storage_limit = Z.zero})
  in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list contents)
  in
  let* i = Incremental.begin_construction blk in
  let*! res = Incremental.add_operation i op in
  Assert.proto_error ~loc:__LOC__ res (function
    | Fees_storage.Operation_quota_exceeded -> true
    | _ -> false)

(* An account is committed at most once. *)
let test_init_account_already_initialized () =
  let open Lwt_result_wrap_syntax in
  let* blk, bootstrap = Context.init1 ~consensus_threshold_size:0 () in
  let account = Account.new_account () in
  let storage_expr = initial_storage_expr [("default", account.pk)] in
  let salt = Bytes.of_string "twice-salt" in
  let tzx = tzx_of ~storage_expr ~salt in
  let* blk = prefund blk bootstrap tzx in
  let* contents = init_account_contents ~blk ~source:tzx ~storage_expr ~salt in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list contents)
  in
  let* blk = Block.bake ~operation:op blk in
  let* contents = init_account_contents ~blk ~source:tzx ~storage_expr ~salt in
  let* op =
    Op.sign (B blk) account.sk (Context.branch (B blk)) (Contents_list contents)
  in
  let* i = Incremental.begin_construction blk in
  let*! res = Incremental.add_operation i op in
  Assert.proto_error ~loc:__LOC__ res (function
    | Validate_errors.Manager.Init_account_already_initialized _ -> true
    | _ -> false)

let tests =
  [
    Tztest.tztest
      "tzx pre-funding: transfer to a fresh tzx address succeeds"
      `Quick
      test_prefund_tzx_address;
    Tztest.tztest
      "tzx source: uncommitted account rejected with \
       Tzx_account_not_initialized"
      `Quick
      test_tzx_source_rejected;
    Tztest.tztest
      "Init_account: full commit flow + post-install operation"
      `Quick
      test_init_account_flow;
    Tztest.tztest
      "Init_account: address mismatch rejected"
      `Quick
      test_init_account_address_mismatch;
    Tztest.tztest
      "Init_account: pkh source rejected"
      `Quick
      test_init_account_with_pkh_source;
    Tztest.tztest
      "Init_account: Readable-form storage rejected"
      `Quick
      test_init_account_readable_storage_rejected;
    Tztest.tztest
      "Init_account: double init rejected"
      `Quick
      test_init_account_already_initialized;
    Tztest.tztest
      "Init_account: storage burn bounded by storage_limit"
      `Quick
      test_init_account_storage_limit;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("tzx account triage", tests)]
  |> Lwt_main.run
