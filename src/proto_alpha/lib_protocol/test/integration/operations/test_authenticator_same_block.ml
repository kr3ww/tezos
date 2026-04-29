(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Authenticator-contract PoC — intra-batch ordering rule
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                  -- --file test_authenticator_same_block.ml
    Subject:      Pin the snapshot rule for the authenticator-contract
                  hook within a single batch. Tezos's manager-op
                  semantics already require {e at most one operation
                  per source per block} ([validate.ml:3078] runs the
                  counter check against [vi.ctxt], the pre-block
                  snapshot, so two separate same-source ops in one
                  block always fail counter validation). The
                  engineerable scenario is therefore a {e single
                  batch} with two contents:
                  - Content 1: call to the source's authenticator KT1's
                    [%remove_key] dropping a sub-key K.
                  - Content 2: a self-transfer.
                  The batch is signed once with K via the [For_auth]
                  envelope. The hook checks the batch's signature
                  against the pre-batch snapshot — K is registered, the
                  view's [CHECK_SIGNATURE] passes — and apply runs the
                  contents in counter order. K is removed during
                  Content 1's apply, but Content 2 still applies because
                  the auth signature was already validated for the
                  whole batch. Settles test plan §3.5 [same-block /
                  intra-batch ordering] in
                  session-notes/authenticator-contract-test-plan.md.
*)

open Protocol
open Alpha_context

(** Build the [op_signature] envelope for a signature produced by a
    sub-key registered under [name] in the source's authenticator. *)
let for_auth_signature ~name raw_sig =
  For_auth (Authenticator.encode_sig_multiple_pks ~key_name:name raw_sig)

let test_intra_batch_remove_key_does_not_invalidate () =
  let open Lwt_result_wrap_syntax in
  let* blk, src_contract = Context.init1 ~consensus_threshold_size:0 () in
  let src_pkh =
    match src_contract with
    | Contract.Implicit pkh -> pkh
    | _ -> Stdlib.failwith "expected implicit bootstrap account"
  in
  (* Resolve the source's authenticator KT1 (auto-originated by the
     activation walker). *)
  let* alpha_ctxt = Context.get_alpha_ctxt (B blk) in
  let*@ kt1_opt =
    Internal_for_authenticator_contract.find
      alpha_ctxt
      (Implicit_hash.Public_key_hash src_pkh)
  in
  let kt1 =
    match kt1_opt with
    | Some kt1 -> kt1
    | None ->
        Stdlib.failwith
          "expected bootstrap1 to have an auto-originated authenticator KT1"
  in
  let kt1_contract = Contract.Originated kt1 in
  (* Add a fresh sub-key K to bootstrap1's authenticator. *)
  let kK = Account.new_account ~algo:Signature.Ed25519 () in
  let add_param =
    Expr.from_string
      (Format.asprintf
         {|Pair "%s" "%s"|}
         "K"
         (Signature.Public_key.to_b58check kK.pk))
    |> Script.lazy_expr
  in
  let* op_add =
    Op.transaction
      ~entrypoint:(Entrypoint.of_string_strict_exn "add_key")
      ~parameters:add_param
      (B blk)
      src_contract
      kt1_contract
      Tez.zero
  in
  let* blk = Block.bake ~operation:op_add blk in
  (* [Op.transaction ~counter] takes the *current* on-chain counter;
     the helper bumps it via [Manager_counter.succ] internally to
     produce the operation's counter. So [counter_b = counter_start]
     yields op_b with counter [succ counter_start], and
     [counter_a = succ counter_start] yields op_a with counter [succ
     (succ counter_start)] — i.e. the two counters are sequential. *)
  let* counter_start = Context.Contract.counter (B blk) src_contract in
  let counter_b = counter_start in
  let counter_a = Manager_counter.succ counter_start in
  (* Build the two contents. Each [Op.transaction] returns a packed,
     default-signed op; we strip and recombine the contents below.
     The [counter] arguments must be sequential in the final batch. *)
  let remove_param = Expr.from_string {|"K"|} |> Script.lazy_expr in
  let* op_b =
    Op.transaction
      ~counter:counter_b
      ~entrypoint:(Entrypoint.of_string_strict_exn "remove_key")
      ~parameters:remove_param
      (B blk)
      src_contract
      kt1_contract
      Tez.zero
  in
  let* op_a =
    Op.transaction
      ~counter:counter_a
      (B blk)
      src_contract
      src_contract (* self-transfer *)
      Tez.one_mutez
  in
  (* Flatten the two single-content operations into a single
     [packed_contents_list] holding both contents. The default
     signatures from [Op.transaction] are about to be replaced. *)
  let to_contents
      {Alpha_context.protocol_data = Operation_data {contents; _}; _} =
    Operation.to_list (Contents_list contents)
  in
  let contents_pieces = to_contents op_b @ to_contents op_a in
  let*?@ combined_contents = Operation.of_list contents_pieces in
  (* Sign the combined two-content batch with [kK]. Op.sign produces a
     [packed_operation] with a [Signature_alone] envelope; we extract
     its raw signature and rewrap as [For_auth ("K", _)] so the
     protocol hook will dispatch the check to the "K" entry of the
     authenticator's pre-batch storage. *)
  let* signed_with_kK =
    Op.sign (B blk) kK.sk (Context.branch (B blk)) combined_contents
  in
  let raw_sig =
    match Op.get_op_signature signed_with_kK with
    | Some (Signature_alone s) -> s
    | _ ->
        Stdlib.failwith
          "Op.sign should return a Signature_alone for the test to wrap"
  in
  let final_op =
    Op.set_op_signature
      signed_with_kK
      (Some (for_auth_signature ~name:"K" raw_sig))
  in
  (* Bake including the single batch. The hook validates the batch's
     [For_auth ("K", _)] signature against pre-batch storage where K
     is registered; if that snapshot rule held, the batch is
     accepted. Apply runs Content 1 then Content 2: K is removed
     during Content 1, but the batch's signature was already validated
     for the whole batch, so Content 2 still applies. *)
  let* blk_after = Block.bake ~operation:final_op blk in
  (* Soundness: KT1's storage no longer contains the "K" entry
     (Content 1 applied), and bootstrap1's counter advanced by exactly
     two (Content 2 also applied). *)
  let* storage = Context.Contract.storage (B blk_after) kt1 in
  let storage_str =
    Format.asprintf "%a" Michelson_v1_printer.print_expr storage
  in
  let needle = "\"K\"" in
  let storage_mentions_K =
    let nlen = String.length needle and slen = String.length storage_str in
    let rec contains i =
      if i + nlen > slen then false
      else if String.sub storage_str i nlen = needle then true
      else contains (i + 1)
    in
    contains 0
  in
  let* () =
    if storage_mentions_K then
      Stdlib.failwith
        (Format.asprintf
           "Expected \"K\" to be removed from KT1 storage but it is still \
            present:\n\
            %s"
           storage_str)
    else return_unit
  in
  let* counter_after = Context.Contract.counter (B blk_after) src_contract in
  let expected = Manager_counter.succ counter_a in
  Assert.equal
    ~loc:__LOC__
    Manager_counter.( = )
    "Expected counter to advance by exactly two"
    Manager_counter.pp
    counter_after
    expected

let tests =
  [
    Tztest.tztest
      "snapshot rule: intra-batch %remove_key does not invalidate the \
       For_auth-signed batch"
      `Quick
      test_intra_batch_remove_key_does_not_invalidate;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    Protocol.name
    [("authenticator-contract intra-batch ordering", tests)]
  |> Lwt_main.run
