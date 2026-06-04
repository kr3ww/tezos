(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Build the authenticator's initial storage as Michelson Micheline:

      Pair "<owner_b58>" { Pair "<name1>" "<pk1_b58>" ; ... }

    Owner is encoded as an [address] (b58check string); each key as a
    [key] (b58check string). The view's [CHECK_SIGNATURE] accepts the
    string form. *)
let init_storage_micheline ~owner ~keys =
  let open Micheline in
  let loc = 0 in
  let owner_expr =
    String (loc, Contract_repr.to_b58check (Contract_repr.Implicit owner))
  in
  let key_entries =
    List.map
      (fun (name, pk) ->
        Prim
          ( loc,
            Michelson_v1_primitives.D_Pair,
            [
              String (loc, name);
              String (loc, Signature.Public_key.to_b58check pk);
            ],
            [] ))
      keys
  in
  let keys_seq = Seq (loc, key_entries) in
  strip_locations
    (Prim (loc, Michelson_v1_primitives.D_Pair, [owner_expr; keys_seq], []))

(** Build the on-chain [code] field for an authenticator install: the
    singleton expression [(constant "<KEY_RING_V1_HASH>")] (~50 bytes),
    not an inline copy of [Authenticator_template.script]. Item 5
    finalise (C3 in [session-notes/poc-vs-sa-v1-differences.md]).
    [Global_constants_storage.expand] runs before [parse_toplevel] at
    every script-load site, so this reference inflates to the full
    template at typecheck time. *)
let code_constant_ref () : Script_repr.expr =
  let loc = 0 in
  let hash_b58 =
    Script_expr_hash.to_b58check Authenticator_template.key_ring_v1_hash
  in
  Micheline.strip_locations
    (Micheline.Prim
       ( loc,
         Michelson_v1_primitives.H_constant,
         [Micheline.String (loc, hash_b58)],
         [] ))

(** [install_at_implicit ctxt source ~keys] writes the per-account
    authenticator state to [Storage.Authenticator.{Code, Storage}] keyed
    by [source] (SA-V1 item 9): the on-chain [code] is the
    [(constant "<KEY_RING_V1_HASH>")] reference (item 5 / C3) and the
    [storage] is [(source, keys)] as Micheline. No separate KT1 is
    originated — the pre-C2b dual-write of a [pkh -> KT1] indirection
    via [Storage.Contract.Authenticator_contract] is gone.

    [source] must currently be PKH-backed: the owner field in the
    Michelson storage is typed [address] (tz1/tz2/.../tz5; tzx
    counterfactual addresses are deferred — item 6). *)
let install_at_implicit ctxt source ~keys =
  let open Lwt_result_syntax in
  let storage_expr = init_storage_micheline ~owner:source ~keys in
  let code_lazy = Script_repr.lazy_expr (code_constant_ref ()) in
  let storage_lazy = Script_repr.lazy_expr storage_expr in
  let* ctxt, _code_size =
    Storage.Authenticator.Code.init ctxt source code_lazy
  in
  let* ctxt, _storage_size =
    Storage.Authenticator.Storage.init ctxt source storage_lazy
  in
  (* SA-V1 item 9 / C4: delete the legacy [Manager[pkh]] slot atomically
     with the install. The authenticator's keyring is the single source
     of truth for the account's signing keys post-install;
     [Contract_manager_storage] readers (is_manager_key_revealed /
     get_manager_key / reveal_manager_key) route through the keyring
     for installed accounts. *)
  Contract_manager_storage.remove_existing ctxt (Contract_repr.Implicit source)

(** Like {!code_constant_ref}, for the v2 (ownerless) template:
    [(constant "<KEY_RING_V2_HASH>")] (SA-v2). *)
let code_constant_ref_v2 () : Script_repr.expr =
  let loc = 0 in
  let hash_b58 =
    Script_expr_hash.to_b58check Authenticator_template.key_ring_v2_hash
  in
  Micheline.strip_locations
    (Micheline.Prim
       ( loc,
         Michelson_v1_primitives.H_constant,
         [Micheline.String (loc, hash_b58)],
         [] ))

(** [install_v2_at_implicit ctxt source ~initial_storage] writes the
    SA-v2 per-account authenticator state for a tzx account committed
    by an [Init_account]: the on-chain [code] is the
    [(constant "<KEY_RING_V2_HASH>")] reference and the [storage] is
    the operation's [initial_storage] — verbatim, since the tzx
    address commits to exactly those bytes
    ([tzx = Blake2b-20(code_ref ‖ initial_storage_bytes ‖ salt)],
    checked at validate time). Unlike the v1 install there is no
    legacy [Manager] slot to delete: a tzx account never has one.

    TODO: account for the paid storage space
    ([Storage.Authenticator.{Paid,Used}_storage_space]) and charge the
    storage burn to the source. *)
let install_v2_at_implicit ctxt source ~initial_storage =
  let open Lwt_result_syntax in
  let code_lazy = Script_repr.lazy_expr (code_constant_ref_v2 ()) in
  let* ctxt, code_size =
    Storage.Authenticator.Code.init ctxt source code_lazy
  in
  let* ctxt, storage_size =
    Storage.Authenticator.Storage.init ctxt source initial_storage
  in
  let total_size = Z.of_int (code_size + storage_size) in
  (* Record the paid/used space so the install burn has an auditable
     baseline (and a future admin-mutation growth accounting has
     something to diff against). *)
  let*! ctxt =
    Storage.Authenticator.Paid_storage_space.add ctxt source total_size
  in
  let*! ctxt =
    Storage.Authenticator.Used_storage_space.add ctxt source total_size
  in
  return (ctxt, total_size)

(** [is_installed ctxt source] returns [true] iff [source] has an
    authenticator entry at the implicit-address namespace. *)
let is_installed ctxt source =
  let open Lwt_result_syntax in
  let+ _ctxt, present = Storage.Authenticator.Code.mem ctxt source in
  present
