(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Authenticator-contract PoC — non-default-key takeover
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/operations/main.exe \
                  -- --file test_authenticator_subkey_takeover.ml
    Subject:      Confirm or infirm the hypothesis: "the PoC dispatches
                  on signature shape per-op, so an attacker who briefly
                  adds a key, signs a legacy envelope, then removes the
                  key could roll the account's auth back to single-key."

                  Concretely, the canonical authenticator contract maps
                  [Signature_alone] (the legacy envelope) to a lookup
                  on the reserved name ["default"] and [For_auth(n, _)]
                  to a lookup on [n]. The admin entrypoints
                  ([%set_keys], [%add_key], [%remove_key]) gate on
                  [SENDER = owner], where the owner is the source [tz1]
                  of the original account and [SENDER] is the immediate
                  caller of the entrypoint, i.e. the source of the
                  manager op. So whoever can sign a manager op from
                  the source can also pass the SENDER check inside
                  admin entrypoints — every named key in the
                  authenticator's storage is owner-equivalent for
                  admin operations, regardless of its name.

                  Threat model. Bob generates his own keypair locally
                  and keeps [bob_sk] private. Bob sends only [bob_pk]
                  to Alice for some legitimate purpose (co-signing,
                  delegated action). Alice calls [%add_key] on her
                  authenticator KT1 to register [("evil", bob_pk)] —
                  Alice never sees [bob_sk]. From this point on Bob
                  can sign manager operations from Alice's source via
                  [For_auth ("evil", _)] using [bob_sk]; that's the
                  arrangement Alice intended.

                  Attack. Bob signs a manager op from Alice's source
                  under [For_auth ("evil", _)] whose content calls
                  [%set_keys] with [[("default", bob_pk)]]. The hook
                  validates the For_auth signature against Alice's
                  pre-batch storage (where "evil" -> bob_pk is
                  registered); the call applies; Alice's authenticator
                  is now [[("default", bob_pk)]] — Alice's original pk
                  is gone, and the previously-registered "evil" entry
                  is gone with it (set_keys replaces the whole list).
                  From the next block on, Bob signs manager ops from
                  Alice's source via [Signature_alone] using [bob_sk];
                  the hook dispatches the legacy envelope to "default",
                  which is Bob's pk now; CHECK_SIGNATURE passes.

                  If this scenario succeeds, every non-default named
                  key in an authenticator is fully owner-equivalent
                  under the current PoC: the holder can permanently
                  take over the account, even after Alice "removes"
                  the key, because the authenticator's whole key list
                  has already been replaced. The test is named to
                  reflect the confirmed attack so any future defensive
                  change (e.g. a reserved [default] slot, an admin /
                  spend permission tier on entries, or coupling
                  [Signature_alone] to [Storage.Contract.Manager]
                  rather than the mutable [default] entry) flips the
                  outcome and the test fails loudly.

                  Settles plan §11.1 non-default-key takeover
                  observation in
                  session-notes/authenticator-contract-test-plan.md.
*)

open Protocol
open Alpha_context

let for_auth_signature ~name raw_sig =
  For_auth (Authenticator.encode_sig_multiple_pks ~key_name:name raw_sig)

(** Sign the unsigned contents-list with [attacker_sk] and rewrap as
    [For_auth ("evil", _)] so the protocol hook will dispatch the
    check to the "evil" entry of the source's authenticator. *)
let sign_as_subkey ~ctxt ~branch ~attacker_sk contents =
  let open Lwt_result_wrap_syntax in
  let* tmp = Op.sign ctxt attacker_sk branch contents in
  let raw_sig =
    match Op.get_op_signature tmp with
    | Some (Signature_alone s) -> s
    | _ ->
        Stdlib.failwith
          "Op.sign should produce a Signature_alone for the test to wrap"
  in
  return
    (Op.set_op_signature tmp (Some (for_auth_signature ~name:"evil" raw_sig)))

let test_subkey_takeover_via_set_keys_then_legacy_signing () =
  let open Lwt_result_wrap_syntax in
  let* blk, src_contract = Context.init1 ~consensus_threshold_size:0 () in
  let src_pkh =
    match src_contract with
    | Contract.Implicit pkh -> pkh
    | _ -> Stdlib.failwith "expected implicit bootstrap account"
  in
  (* SA-V1 item 9 / C2b: the authenticator's code+storage live at the
     source's implicit address, no KT1 indirection. Admin entrypoints
     target [src_contract] directly. *)
  let* alpha_ctxt = Context.get_alpha_ctxt (B blk) in
  let*@ installed =
    Internal_for_authenticator_contract.is_installed
      alpha_ctxt
      (Implicit_hash.of_implicit_account src_pkh)
  in
  let () =
    if not installed then
      Stdlib.failwith
        "expected the bootstrap account to have an installed authenticator"
  in
  (* Step 1 — Bob has generated his keypair locally; only [bob_pk] was
     shared with Alice. Alice (the source) calls [%add_key] to
     register [("evil", bob_pk)] in her authenticator. This is the
     legitimate setup that grants Bob the ability to sign manager
     ops from Alice's source under [For_auth ("evil", _)]. *)
  let attacker = Account.new_account ~algo:Signature.Ed25519 () in
  let attacker_pk_b58 = Signature.Public_key.to_b58check attacker.pk in
  let add_param =
    Expr.from_string (Format.asprintf {|Pair "%s" "%s"|} "evil" attacker_pk_b58)
    |> Script.lazy_expr
  in
  let* op_add =
    Op.transaction
      ~entrypoint:(Entrypoint.of_string_strict_exn "add_key")
      ~parameters:add_param
      (B blk)
      src_contract
      src_contract
      Tez.zero
  in
  let* blk = Block.bake ~operation:op_add blk in
  (* Step 2 — Bob, holding [bob_sk], builds a manager op from Alice's
     source whose content calls [%set_keys] with [[("default",
     bob_pk)]]. He signs the op with [bob_sk] and wraps it as
     [For_auth ("evil", _)] so the auth hook dispatches the
     signature check to the "evil" entry of Alice's authenticator,
     which holds [bob_pk]. *)
  let* counter_now = Context.Contract.counter (B blk) src_contract in
  let new_keys_param =
    Expr.from_string
      (Format.asprintf {|{ Pair "%s" "%s" }|} "default" attacker_pk_b58)
    |> Script.lazy_expr
  in
  let* set_keys_contents =
    Op.manager_operation
      ~counter:counter_now
      ~source:src_contract
      (B blk)
      (Transaction
         {
           amount = Tez.zero;
           parameters = new_keys_param;
           destination = src_contract;
           entrypoint = Entrypoint.of_string_strict_exn "set_keys";
         })
  in
  let* set_keys_op =
    sign_as_subkey
      ~ctxt:(B blk)
      ~branch:(Context.branch (B blk))
      ~attacker_sk:attacker.sk
      set_keys_contents
  in
  let* blk_after_rotate = Block.bake ~operation:set_keys_op blk in
  (* Step 3 — verify Alice's authenticator now contains *only* a single
     ("default", bob_pk) entry: "evil" is gone (set_keys replaces the
     whole list), Alice's original pk is gone, and Bob's pk is now the
     "default" key. *)
  let* keyring =
    Authenticator_helpers.read_keyring (B blk_after_rotate) src_contract
  in
  let* alice =
    let* alice = Context.Contract.manager (B blk) src_contract in
    return alice.pk
  in
  let pp_keyring fmt =
    Format.pp_print_list
      ~pp_sep:(fun fmt () -> Format.pp_print_string fmt "; ")
      (fun fmt (name, pk) ->
        Format.fprintf fmt "%s: %a" name Signature.Public_key.pp pk)
      fmt
  in
  let mem_pk pk =
    List.exists (fun (_n, p) -> Signature.Public_key.equal p pk) keyring
  in
  let mem_name name =
    List.exists (fun (n, _p) -> String.equal n name) keyring
  in
  if not (mem_pk attacker.pk) then
    Stdlib.failwith
      (Format.asprintf
         "expected attacker pk %s in rotated keyring:@.%a"
         attacker_pk_b58
         pp_keyring
         keyring) ;
  if mem_pk alice then
    Stdlib.failwith
      (Format.asprintf
         "expected Alice's original pk %s to be gone but it is still in the \
          keyring:@.%a"
         (Signature.Public_key.to_b58check alice)
         pp_keyring
         keyring) ;
  if not (mem_name "default") then
    Stdlib.failwith
      (Format.asprintf
         "expected the rotated keyring to contain a \"default\" entry:@.%a"
         pp_keyring
         keyring) ;
  if mem_name "evil" then
    Stdlib.failwith
      (Format.asprintf
         "expected the \"evil\" entry to be gone after %%set_keys but it is \
          still in the keyring:@.%a"
         pp_keyring
         keyring) ;
  (* Step 4 — Bob now signs a plain manager op from Alice's source via
     [Signature_alone] (the legacy envelope). [Op.sign] builds exactly
     that envelope from the supplied secret key. The auth hook on the
     post-rotation block dispatches the legacy envelope to "default",
     which is Bob's pk; CHECK_SIGNATURE passes; the op applies. If
     the PoC had any defensive coupling between the legacy envelope
     and the original manager pk, this step would fail. *)
  let* counter_now =
    Context.Contract.counter (B blk_after_rotate) src_contract
  in
  let* legacy_contents =
    Op.manager_operation
      ~counter:counter_now
      ~source:src_contract
      (B blk_after_rotate)
      (Transaction
         {
           amount = Tez.one_mutez;
           parameters = Script.unit_parameter;
           destination = src_contract;
           (* self-transfer *)
           entrypoint = Entrypoint.default;
         })
  in
  let* legacy_op =
    Op.sign
      (B blk_after_rotate)
      attacker.sk
      (Context.branch (B blk_after_rotate))
      legacy_contents
  in
  let* (_blk_final : Block.t) =
    Block.bake ~operation:legacy_op blk_after_rotate
  in
  return_unit

let tests =
  [
    Tztest.tztest
      "non-default-key takeover: %set_keys rotates default to attacker, then \
       Signature_alone validates"
      `Quick
      test_subkey_takeover_via_set_keys_then_legacy_signing;
  ]

let () =
  Alcotest_lwt.run
    ~__FILE__
    Protocol.name
    [("authenticator-contract non-default-key takeover", tests)]
  |> Lwt_main.run
