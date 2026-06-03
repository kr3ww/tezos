(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

type error +=
  | (* `Branch *) Unrevealed_manager_key of Contract_repr.t
  | (* `Permanent *)
      Inconsistent_hash of {
      public_key : Signature.Public_key.t;
      expected_hash : Implicit_account_repr.t;
      provided_hash : Implicit_account_repr.t;
    }
  | (* `Branch *) Previously_revealed_key of Contract_repr.t
  | (* `Branch *) Missing_manager_contract of Contract_repr.t

let () =
  register_error_kind
    `Branch
    ~id:"contract.unrevealed_key"
    ~title:"Manager operation precedes key revelation"
    ~description:
      "One tried to apply a manager operation without revealing the manager \
       public key"
    ~pp:(fun ppf s ->
      Format.fprintf
        ppf
        "Unrevealed manager key for contract %a."
        Contract_repr.pp
        s)
    Data_encoding.(obj1 (req "contract" Contract_repr.encoding))
    (function Unrevealed_manager_key s -> Some s | _ -> None)
    (fun s -> Unrevealed_manager_key s) ;
  register_error_kind
    `Permanent
    ~id:"contract.manager.inconsistent_hash"
    ~title:"Inconsistent public key hash"
    ~description:
      "A revealed manager public key is inconsistent with the announced hash"
    ~pp:(fun ppf (k, eh, ph) ->
      Format.fprintf
        ppf
        "The hash of the manager public key %s is not %a as announced but %a"
        (Signature.Public_key.to_b58check k)
        Implicit_account_repr.pp
        ph
        Implicit_account_repr.pp
        eh)
    Data_encoding.(
      obj3
        (req "public_key" Signature.Public_key.encoding)
        (req "expected_hash" Implicit_account_repr.encoding)
        (req "provided_hash" Implicit_account_repr.encoding))
    (function
      | Inconsistent_hash {public_key; expected_hash; provided_hash} ->
          Some (public_key, expected_hash, provided_hash)
      | _ -> None)
    (fun (public_key, expected_hash, provided_hash) ->
      Inconsistent_hash {public_key; expected_hash; provided_hash}) ;
  register_error_kind
    `Branch
    ~id:"contract.previously_revealed_key"
    ~title:"Manager operation already revealed"
    ~description:"One tried to reveal twice a manager public key"
    ~pp:(fun ppf s ->
      Format.fprintf
        ppf
        "Previously revealed manager key for contract %a."
        Contract_repr.pp
        s)
    Data_encoding.(obj1 (req "contract" Contract_repr.encoding))
    (function Previously_revealed_key s -> Some s | _ -> None)
    (fun s -> Previously_revealed_key s) ;
  register_error_kind
    `Branch
    ~id:"contract.missing_manager_contract"
    ~title:"Missing manager contract"
    ~description:"The manager contract is missing from the storage"
    ~pp:(fun ppf s ->
      Format.fprintf
        ppf
        "The contract %a is missing from the storage."
        Contract_repr.pp
        s)
    Data_encoding.(obj1 (req "contract" Contract_repr.encoding))
    (function Missing_manager_contract s -> Some s | _ -> None)
    (fun s -> Missing_manager_contract s)

let init = Storage.Contract.Manager.init

(* SA-V1 item 9 / C4: the legacy [Storage.Contract.Manager[pkh]] slot
   is deleted atomically with [Authenticator_origination.install_at_implicit]
   (see [authenticator.ml apply_reveal] and
   [authenticator_migration.ml install_for_implicit]). The functions
   below transparently route through [Storage.Authenticator] for
   installed accounts:

   - [is_manager_key_revealed]: an installed authenticator implies a
     revealed account (the install only happens after the reveal
     supplied the seed public key). Returns [true] without consulting
     the legacy slot.
   - [reveal_manager_key]: an installed authenticator means the
     account has already been revealed; fail with
     [Previously_revealed_key] rather than re-writing the legacy slot.
   - [get_manager_key]: return the [default] key from the keyring.
     The legacy slot held exactly that key pre-C4 (the install seeds
     the keyring from the legacy [Manager[pkh].pk] value), so the
     returned value is the same for accounts that haven't run an
     admin-entrypoint key rotation yet. After rotation, the
     authoritative answer is what the keyring holds; the legacy slot
     would have been stale even if it were still around. *)

(* Read a key from the [Storage.Authenticator] keyring: the entry
   named ["default"] if present, otherwise the first entry in the
   keyring. After an admin rotation that removed [default], the
   "manager key" for legacy callers (manager-key RPC, etc.) is
   pinned to the first remaining entry so the account still has a
   single-pk answer; the {e real} per-op auth still goes through
   the [%authenticate_manager] view, which enforces the keyring's
   actual content. Both initial-install Readable form
   ([Pair (String owner) (Seq [Prim (Pair, [String name, String
   pk_b58])])]) and post-admin Optimized form
   ([Pair (Bytes owner_bin) (Seq [Prim (Pair, [String name, Bytes
   pk_bin])])]) are accepted. *)
let read_keyring_pk_from_authenticator ctxt pkh =
  let open Lwt_result_syntax in
  let* _ctxt, storage_lazy_opt =
    Storage.Authenticator.Storage.find
      ctxt
      (Implicit_hash.of_implicit_account pkh)
  in
  match storage_lazy_opt with
  | None -> return_none
  | Some storage_lazy -> (
      match Script_repr.force_decode storage_lazy with
      | Error _ -> return_none
      | Ok storage_expr -> (
          let root = Micheline.root storage_expr in
          let parse_pk_node = function
            | Micheline.String (_, pk_b58) ->
                Signature.Public_key.of_b58check_opt pk_b58
            | Micheline.Bytes (_, pk_bytes) ->
                Data_encoding.Binary.of_bytes_opt
                  Signature.Public_key.encoding
                  pk_bytes
            | _ -> None
          in
          let entry_pk = function
            | Micheline.Prim
                ( _,
                  Michelson_v1_primitives.D_Pair,
                  [Micheline.String (_, name); pk_node],
                  _ ) ->
                Option.map (fun pk -> (name, pk)) (parse_pk_node pk_node)
            | _ -> None
          in
          let pick entries =
            let parsed = List.filter_map entry_pk entries in
            match List.assoc_opt ~equal:String.equal "default" parsed with
            | Some pk -> Some pk
            | None -> (
                match parsed with (_name, pk) :: _ -> Some pk | [] -> None)
          in
          match root with
          | Prim (_, D_Pair, [_owner; Seq (_, entries)], _) ->
              return (pick entries)
          | _ -> return_none))

(* Manager.find-first dispatch: the authenticator-check is reached only
   when [Manager[pkh]] is absent — the post-install state, since C4
   atomically deletes the legacy slot. The fresh-reveal path
   ([Manager = Hash _]) still pays the same gas it did pre-C4. *)
let is_manager_key_revealed c manager =
  let open Lwt_result_syntax in
  let contract = Contract_repr.Implicit manager in
  let* key_opt = Storage.Contract.Manager.find c contract in
  match key_opt with
  | Some (Manager_repr.Public_key _) -> return_true
  | Some (Manager_repr.Hash _) -> return_false
  | None ->
      (* Post-install (Manager deleted) or truly unallocated.
         Authenticator check distinguishes. *)
      let address = Implicit_hash.of_implicit_account manager in
      let* _ctxt, installed = Storage.Authenticator.Code.mem c address in
      return installed

let check_public_key public_key expected_hash =
  (* FIXME-PA *)
  let provided_hash =
    Implicit_account_repr.Forbidden.of_pkh
      (Signature.Public_key.hash public_key)
  in
  error_unless
    (Implicit_account_repr.equal provided_hash expected_hash)
    (Inconsistent_hash {public_key; expected_hash; provided_hash})

let reveal_manager_key ?(check_consistency = true) c manager public_key =
  let open Lwt_result_syntax in
  let contract = Contract_repr.Implicit manager in
  let* key_opt = Storage.Contract.Manager.find c contract in
  match key_opt with
  | Some (Manager_repr.Public_key _) ->
      tzfail (Previously_revealed_key contract)
  | Some (Manager_repr.Hash expected_hash) ->
      (* Ensure that the manager is equal to the retrieved hash. *)
      let*? () =
        error_unless
          (Implicit_account_repr.equal manager expected_hash)
          (Inconsistent_hash
             {public_key; expected_hash; provided_hash = manager})
      in
      (* TODO tezos/tezos#3078

         We keep the consistency check and the optional argument to
         preserve the semantics of reveal_manager_key prior to
         tezos/tezos!5182, when called outside the scope of
         [apply_operation].

         Inside appply.ml, it is used with
         ?check_consistency=false. Ultimately this parameter should go
         away, and the split check_publick_key / reveal_manager_key
         pattern has to be exported to usage outside apply.ml *)
      let* () =
        when_ check_consistency (fun () ->
            Lwt.return @@ check_public_key public_key expected_hash)
      in
      let pk = Manager_repr.Public_key public_key in
      Storage.Contract.Manager.update c contract pk
  | None ->
      (* Post-install: an installed authenticator means the account
         has already been revealed (the install only happens after
         the reveal supplied the seed public key). Re-Reveal is
         rejected with [Previously_revealed_key]. *)
      let address = Implicit_hash.of_implicit_account manager in
      let* _ctxt, installed = Storage.Authenticator.Code.mem c address in
      if installed then tzfail (Previously_revealed_key contract)
      else
        (* Truly absent. Force the storage-missing failure the legacy
           [.get] would have raised. *)
        let* _ = Storage.Contract.Manager.get c contract in
        assert false

(* SA-V1 item 9 / C4: same validation as [reveal_manager_key] minus
   the [Storage.Contract.Manager.update]. The apply-reveal path uses
   this to avoid the intermediate [Hash -> Public_key] write that
   [install_at_implicit]'s [remove_existing] would drop in the same
   step anyway. The two error conditions ([Previously_revealed_key]
   for an installed account or a previously-revealed legacy slot,
   [Inconsistent_hash] for a [Hash] entry that doesn't match the
   provided [pk]) are preserved bit-for-bit. *)
let check_reveal_consistency ?(check_consistency = true) c manager public_key =
  let open Lwt_result_syntax in
  let contract = Contract_repr.Implicit manager in
  let* key_opt = Storage.Contract.Manager.find c contract in
  match key_opt with
  | Some (Manager_repr.Public_key _) ->
      tzfail (Previously_revealed_key contract)
  | Some (Manager_repr.Hash expected_hash) ->
      let*? () =
        error_unless
          (Implicit_account_repr.equal manager expected_hash)
          (Inconsistent_hash
             {public_key; expected_hash; provided_hash = manager})
      in
      when_ check_consistency (fun () ->
          Lwt.return @@ check_public_key public_key expected_hash)
  | None ->
      let address = Implicit_hash.of_implicit_account manager in
      let* _ctxt, installed = Storage.Authenticator.Code.mem c address in
      if installed then tzfail (Previously_revealed_key contract)
      else
        let* _ = Storage.Contract.Manager.get c contract in
        assert false

let get_manager_key ?error ctxt pkh =
  let open Lwt_result_syntax in
  let contract = Contract_repr.Implicit pkh in
  let* key_opt = Storage.Contract.Manager.find ctxt contract in
  match key_opt with
  | Some (Manager_repr.Public_key pk) -> return pk
  | Some (Manager_repr.Hash _) -> (
      match error with
      | None -> tzfail (Unrevealed_manager_key contract)
      | Some error -> tzfail error)
  | None -> (
      (* Post-install: return the [default] key from the keyring. *)
      let address = Implicit_hash.of_implicit_account pkh in
      let* _ctxt, installed = Storage.Authenticator.Code.mem ctxt address in
      if installed then
        let* keyring_pk_opt = read_keyring_pk_from_authenticator ctxt pkh in
        match keyring_pk_opt with
        | Some pk -> return pk
        | None -> (
            match error with
            | None -> tzfail (Unrevealed_manager_key contract)
            | Some error -> tzfail error)
      else
        match error with
        | None -> tzfail (Missing_manager_contract contract)
        | Some error -> tzfail error)

let remove_existing = Storage.Contract.Manager.remove_existing
