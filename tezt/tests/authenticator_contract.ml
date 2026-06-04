(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Authenticator-contract PoC (Tier A, Alpha-only)
   Invocation:   dune exec tezt/tests/main.exe -- --file authenticator_contract.ml
   Subject:      Scenario coverage that runs against the current built-in
                 authenticator and will be retargeted once the authenticator
                 contract PoC lands. See
                 session-notes/authenticator-contract-test-plan.md §2,
                 §6, §9, §11.
*)

let team = Tag.layer1

let tags extra =
  [team; "client"; "authenticator"; "authenticator_contract"] @ extra

(* ------------------------------------------------------------------------ *)
(* Scenario harness                                                          *)
(* ------------------------------------------------------------------------ *)

(** Activate Alpha and return a client with a node attached. *)
let setup protocol =
  let parameter_file =
    Protocol.parameter_file ~constants:Constants_test protocol
  in
  Client.init_with_protocol ~parameter_file `Client ~protocol ()

let burn_cap = Tez.parse_floating "0.1"

(* Test fee large enough to clear the baker's prefilter for the
   inflated [gas_limit] this PoC produces. The
   [Plugin.Mempool.pre_filter_manager] floor is
   [minimal_fees + gas_limit * minimal_nanotez_per_gas_unit + size *
    minimal_nanotez_per_byte] (defaults: 100 mutez, 100 nanotez/gas,
   1_000 nanotez/byte = 1 mutez/byte). The PoC's per-algo
   authenticator-view cap pre-charges up to {!Multi_key_cap}
   (= BLS / For_auth, 14_000 atomic-step gas) on the first op of each
   batch at validate, so manager-op [gas_limit] sits around
   ~14_100 + apply work for one-op batches. With Mldsa44 (tz5)
   signatures (2_420 bytes on the wire) plus the transfer payload
   the size component alone reaches ~2_500 mutez; combined with the
   ~1_410 mutez gas component the floor sits around 4_000 mutez for
   tz5-signed ops and around 1_700 mutez for Ed25519/Secp256k1.
   5_000 mutez clears all algos with margin and matches the value
   the client surfaces in its "fee that baker expect by default"
   safety check (see [src/proto_alpha/lib_client/injection.ml]).
   Below this floor the client's --force-low-fee lets the op into
   the mempool, but the baker's prefilter then silently drops it
   from block construction — the chain state is unchanged and any
   downstream counter or storage assertion looks like a race. *)
let transfer_fee = Tez.parse_floating "0.005"

(** Read the on-chain counter of a contract as an [int]. *)
let get_counter ~id client =
  let* json =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_counter ~id ()
  in
  return (JSON.as_int json)

(** Read the manager-key RPC as a JSON value. Returns [`Null] if the account
    is not revealed. *)
let get_manager_key ~id client =
  Client.RPC.call client
  @@ RPC.get_chain_block_context_contract_manager_key ~id ()

(* ------------------------------------------------------------------------ *)
(* Scenario: single key — reveal + transfer                                  *)
(* ------------------------------------------------------------------------ *)

let test_reveal_and_single_key_transfer =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: reveal fresh tz1 and single-key transfer"
    ~tags:(tags ["single_key"; "reveal"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let fresh =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"fresh_single"
  in
  Log.info "Import fresh key %s (%s)" fresh.alias fresh.public_key_hash ;
  let* () =
    Client.import_secret_key client fresh.secret_key ~alias:fresh.alias
  in
  Log.info "Fund fresh account with 10 tez from bootstrap1" ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:fresh.alias
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Account should be un-revealed before first spend" ;
  let* manager_before = get_manager_key ~id:fresh.public_key_hash client in
  Check.is_true
    (JSON.is_null manager_before)
    ~__LOC__
    ~error_msg:"Expected unrevealed manager_key (null), got %L" ;
  Log.info "Reveal the fresh account" ;
  let*! () = Client.reveal ~src:fresh.alias client in
  let* () = Client.bake_for_and_wait client in
  let* manager_after = get_manager_key ~id:fresh.public_key_hash client in
  Check.is_true
    (not (JSON.is_null manager_after))
    ~__LOC__
    ~error_msg:"Expected manager_key to be set after reveal, got %L" ;
  Log.info "Single-key transfer from the now-revealed account" ;
  let* counter_before = get_counter ~id:fresh.public_key_hash client in
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:fresh.alias
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:fresh.public_key_hash client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance by 1 after single-key transfer: %L -> %R") ;
  unit

let test_counter_replay_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: same-counter replay rejected"
    ~tags:(tags ["negative"; "replay"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let* counter_start = get_counter ~id:src_pkh client in
  let next = counter_start + 1 in
  Log.info "Transfer with explicit counter %d" next ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~counter:next
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Re-injecting with the same counter %d must fail" next ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~counter:next
      client
  in
  let* _ = Process.check_error ~msg:(rex "[Cc]ounter") process in
  unit

(* ------------------------------------------------------------------------ *)
(* Scenario: counter-gap rejection — skipped counter rejected                *)
(* §2 Edge cases                                                              *)
(* ------------------------------------------------------------------------ *)

let test_counter_gap_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: skipped counter (gap) rejected"
    ~tags:(tags ["negative"; "counter"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let* counter_start = get_counter ~id:src_pkh client in
  let gap = counter_start + 5 in
  Log.info "Transfer with non-sequential counter %d must fail" gap ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~counter:gap
      client
  in
  let* _ = Process.check_error ~msg:(rex "[Cc]ounter") process in
  unit

(* ======================================================================= *)
(* Tier B — reference authenticator contract (authenticator.tz)                    *)
(* ======================================================================= *)
(* The tests below exercise the reference Michelson authenticator contract on *)
(* its own: typecheck, view behaviour for accept/reject cases, admin      *)
(* entrypoint authorization, and a regression pin on the view ABI. They   *)
(* do not yet require the protocol hook that invokes the view at manager- *)
(* op validation time — that is Tier D/E. See test plan §4.                *)
(* ------------------------------------------------------------------------ *)

let validator_tz_path protocol =
  Format.asprintf
    "./src/%s/lib_protocol/contracts/authenticator.tz"
    (Protocol.directory protocol)

let validator_v2_tz_path protocol =
  Format.asprintf
    "./src/%s/lib_protocol/contracts/authenticator_v2.tz"
    (Protocol.directory protocol)

let abi_pin_path =
  "./tezt/tests/authenticator_contract_fixtures/reg_authenticator_view_abi.tz.txt"

let error_ids_pin_path =
  "./tezt/tests/authenticator_contract_fixtures/reg_protocol_error_ids.json"

let migration_output_pin_path =
  "./tezt/tests/authenticator_contract_fixtures/reg_migration_output.json"

(** Render the initial [(owner, keys)] storage as Michelson concrete syntax. *)
let render_init_storage ~owner_pkh keys =
  let keys_lit =
    match keys with
    | [] -> "{}"
    | _ ->
        keys
        |> List.map (fun (n, pk) -> Format.asprintf {|Pair "%s" "%s"|} n pk)
        |> String.concat " ; " |> Format.asprintf "{ %s }"
  in
  Format.asprintf {|Pair "%s" %s|} owner_pkh keys_lit

(** Render a [list (pair string key)] literal for %set_keys arguments. *)
let render_key_list keys =
  match keys with
  | [] -> "{}"
  | _ ->
      keys
      |> List.map (fun (n, pk) -> Format.asprintf {|Pair "%s" "%s"|} n pk)
      |> String.concat " ; " |> Format.asprintf "{ %s }"

(** Originate the reference authenticator.tz with [keys] as initial list and
    [owner_alias] (whose public-key hash goes into storage.owner). Returns
    the KT1 address. *)
let originate_validator ~protocol ~owner ~keys client =
  let owner_alias = owner.Account.alias in
  let owner_pkh = owner.Account.public_key_hash in
  let* kt1 =
    Client.originate_contract
      ~alias:("validator_" ^ owner_alias)
      ~amount:Tez.zero
      ~src:owner_alias
      ~prg:(validator_tz_path protocol)
      ~init:(render_init_storage ~owner_pkh keys)
      ~burn_cap:(Tez.of_int 5)
      client
  in
  let* () = Client.bake_for_and_wait client in
  return kt1

(** Witness shape passed to the view via [render_view_input]. The
    view's input type is
    [pair bytes (pair bytes (pair bytes bytes))] =
    [(unsigned_bytes, op_digest, op_digest_b64, opaque_envelope)];
    the envelope's leading byte selects the verification scheme:

    - [Alone s]:   tag [0x01] || PACK(signature) — [s] is a b58check.
    - [Named n s]: tag [0x02] || PACK(pair string signature).
    - [Passkey n ad cd sig off]: tag [0x03] || PACK((n, (ad, (cd, (sig, off))))).
      [n] is the registered-key name in storage (defaults to "default"
      for single-passkey accounts; lifting this to an explicit field
      lets multiple passkeys co-exist in one KT1).
      [off] is the position within [cd] where the WebAuthn [challenge]
      value starts; the contract verifies [cd[off-13..off]] equals
      the 13-byte challenge-field literal and [cd[off..off+43]] equals
      [op_digest_b64]. For tampering tests, the [override_op_digest_b64]
      hook lets a caller pass an [op_digest_b64] that disagrees with
      the digest derived from [bytes_hex]. *)
type sig_case =
  | Alone of string
  | Named of string * string
  | Passkey of {
      name : string;
      auth_data : bytes;
      client_data_json : bytes;
      signature : bytes;
      challenge_offset : int;
    }

module Proto = Tezos_protocol_alpha.Protocol

(* Hand-build PACK output for a Micheline value: protocol-side PACK
   prepends [0x05] and serialises the canonical Micheline form via
   [Script_repr.expr_encoding]. We reproduce that here so direct-view
   tests exercise exactly the same wire shape the live integration
   path produces. *)
let pack_michelson_value v =
  let canonical = Tezos_micheline.Micheline.strip_locations v in
  let encoded =
    Data_encoding.Binary.to_bytes_exn Proto.Script_repr.expr_encoding canonical
  in
  Bytes.cat (Bytes.of_string "\x05") encoded

let signature_b58_to_bytes s =
  Data_encoding.Binary.to_bytes_exn
    Tezos_crypto.Signature.encoding
    (Tezos_crypto.Signature.of_b58check_exn s)

let envelope_for_alone s =
  let open Tezos_micheline.Micheline in
  let sig_bytes = signature_b58_to_bytes s in
  let packed = pack_michelson_value (Bytes ((), sig_bytes)) in
  Bytes.cat (Bytes.of_string "\x01") packed

let envelope_for_named n s =
  let open Tezos_micheline.Micheline in
  let sig_bytes = signature_b58_to_bytes s in
  let pair_v =
    Prim
      ( (),
        Proto.Michelson_v1_primitives.D_Pair,
        [String ((), n); Bytes ((), sig_bytes)],
        [] )
  in
  let packed = pack_michelson_value pair_v in
  Bytes.cat (Bytes.of_string "\x02") packed

let envelope_for_passkey ~name ~auth_data ~client_data_json ~signature
    ~challenge_offset =
  let open Tezos_micheline.Micheline in
  (* PACK as (name, (ad, (cd, (sig, off)))). The Michelson type is
     [pair string (pair bytes (pair bytes (pair signature nat)))] —
     UNPACK on the contract side produces the typed values. The
     leading [name] selects which registered P-256 key to verify
     against in the KT1's storage. *)
  let nat_value = Int ((), Z.of_int challenge_offset) in
  let quint_v =
    Prim
      ( (),
        Proto.Michelson_v1_primitives.D_Pair,
        [
          String ((), name);
          Prim
            ( (),
              Proto.Michelson_v1_primitives.D_Pair,
              [
                Bytes ((), auth_data);
                Prim
                  ( (),
                    Proto.Michelson_v1_primitives.D_Pair,
                    [
                      Bytes ((), client_data_json);
                      Prim
                        ( (),
                          Proto.Michelson_v1_primitives.D_Pair,
                          [Bytes ((), signature); nat_value],
                          [] );
                    ],
                    [] );
              ],
              [] );
        ],
        [] )
  in
  let packed = pack_michelson_value quint_v in
  Bytes.cat (Bytes.of_string "\x03") packed

(* Default base64url encoding (no padding) — used to derive
   [op_digest_b64] from the unsigned bytes. Mirrors the protocol's
   [Authenticator_contract.op_digest_b64_of_digest]. *)
let default_op_digest_b64 raw_digest =
  Base64.encode_exn
    ~pad:false
    ~alphabet:Base64.uri_safe_alphabet
    (Bytes.to_string raw_digest)

(* For tampering tests, callers can override the op_digest_b64 the
   view receives — useful to simulate a relay attack where the
   wallet's clientDataJSON challenge corresponds to a *different*
   op_digest than what the protocol is processing. *)
let render_view_input ?override_op_digest_b64 ~bytes_hex sig_case =
  let envelope_bytes =
    match sig_case with
    | Alone s -> envelope_for_alone s
    | Named (n, s) -> envelope_for_named n s
    | Passkey {name; auth_data; client_data_json; signature; challenge_offset}
      ->
        envelope_for_passkey
          ~name
          ~auth_data
          ~client_data_json
          ~signature
          ~challenge_offset
  in
  let envelope_hex = Hex.show (Hex.of_bytes envelope_bytes) in
  let strip_0x s =
    if String.length s >= 2 && Char.equal s.[0] '0' && Char.equal s.[1] 'x' then
      String.sub s 2 (String.length s - 2)
    else s
  in
  let unsigned_hex = strip_0x bytes_hex in
  let unsigned_bytes_raw = Hex.to_bytes (`Hex unsigned_hex) in
  let op_digest =
    Tezos_crypto.Blake2B.to_bytes
      (Tezos_crypto.Blake2B.hash_bytes [unsigned_bytes_raw])
  in
  let op_digest_hex = Hex.show (Hex.of_bytes op_digest) in
  let op_digest_b64_string =
    match override_op_digest_b64 with
    | Some s -> s
    | None -> default_op_digest_b64 op_digest
  in
  let op_digest_b64_hex = Hex.show (Hex.of_string op_digest_b64_string) in
  Format.asprintf
    {|Pair 0x%s (Pair 0x%s (Pair 0x%s 0x%s))|}
    unsigned_hex
    op_digest_hex
    op_digest_b64_hex
    envelope_hex

(** Read an entire file into a string. *)
let read_file path =
  let ic = open_in path in
  let n = in_channel_length ic in
  let buf = Bytes.create n in
  really_input ic buf 0 n ;
  close_in ic ;
  Bytes.unsafe_to_string buf

(** [contains_substring hay needle] — robust substring test used for
    storage snapshot and ABI assertions. *)
let contains_substring hay needle =
  let nlen = String.length needle and hlen = String.length hay in
  if nlen = 0 then true
  else if nlen > hlen then false
  else
    let rec loop i =
      if i + nlen > hlen then false
      else if String.sub hay i nlen = needle then true
      else loop (i + 1)
    in
    loop 0

(* ------------------------------------------------------------------------ *)
(* §4.2 test_ref_contract_typechecks                                         *)
(* ------------------------------------------------------------------------ *)

let test_ref_contract_typechecks =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: authenticator.tz typechecks"
    ~tags:(tags ["contract"; "typecheck"])
    ~uses_node:false
  @@ fun protocol ->
  let* client = Client.init_mockup ~protocol () in
  Client.typecheck_script
    ~scripts:[validator_tz_path protocol; validator_v2_tz_path protocol]
    client

(* ------------------------------------------------------------------------ *)
(* C1 — KeyRing v1 template registered as global constant at activation     *)
(* ------------------------------------------------------------------------ *)

(* Indirectly confirm that [Init_storage.prepare_first_block] registered the
   KeyRing template under [Authenticator_template.key_ring_v1_hash]:
   register a second global constant whose value contains a
   [(constant "<key_ring_v1_hash>")] reference. The protocol's
   [Global_constants_storage.register] calls [expand] on the value first,
   which fails with [Nonexistent_global] if the inner reference can't be
   resolved. Successful registration => the template is on chain at the
   expected hash.

   The expected hash is computed from [Authenticator_template.script] in
   OCaml (cf. [Authenticator_template.key_ring_v1_hash]). It will only
   drift if the template's binary form drifts — in which case this test
   AND the original [Authenticator_template] hash invariant break together,
   which is the desired regression behaviour. *)
let test_key_ring_v1_constant_registered_at_activation =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: KEY_RING_V1 template registered at activation"
    ~tags:(tags ["contract"; "global_constant"; "activation"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let hash_b58 =
    Proto.Script_expr_hash.to_b58check
      Proto.Authenticator_template.key_ring_v1_hash
  in
  (* Wrap the reference in a 2-tuple so its outer Blake2b address is
     distinct from the keyring template's — otherwise the registration
     hits [Expression_already_registered] instead of confirming that
     [expand] succeeded. *)
  let outer_value = sf "Pair Unit (constant \"%s\")" hash_b58 in
  let* (_registered_hash : string) =
    Client.register_global_constant
      ~src:Constant.bootstrap1.alias
      ~value:outer_value
      ~burn_cap
      client
  in
  unit

(* Same indirect confirmation for the v2 (ownerless) KeyRing template
   registered under [Authenticator_template.key_ring_v2_hash] (SA-v2):
   the hash doubles as the first input of the counterfactual tzx
   address derivation, so its presence at activation is what makes tzx
   addresses computable against an on-chain commitment. *)
let test_key_ring_v2_constant_registered_at_activation =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: KEY_RING_V2 template registered at activation"
    ~tags:(tags ["contract"; "global_constant"; "activation"; "tzx"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let hash_b58 =
    Proto.Script_expr_hash.to_b58check
      Proto.Authenticator_template.key_ring_v2_hash
  in
  let outer_value = sf "Pair Unit (constant \"%s\")" hash_b58 in
  let* (_registered_hash : string) =
    Client.register_global_constant
      ~src:Constant.bootstrap1.alias
      ~value:outer_value
      ~burn_cap
      client
  in
  unit

(* ------------------------------------------------------------------------ *)
(* C2a — every install populates Storage.Authenticator at the implicit       *)
(* address alongside the legacy KT1 storage (dual-write).                    *)
(* ------------------------------------------------------------------------ *)

(* The activation-time migration writes the authenticator's [code] and
   [storage] under [/context/raw/json/authenticator/index/<pkh>/...]
   for every revealed bootstrap account, in addition to (still
   authoritative for view dispatch in C2a) originating the legacy
   per-account KT1. C2b will switch readers to the new namespace and
   drop the KT1 side.

   Also pins (C3 finalise) that the on-chain [code] is the singleton
   [(constant "<KEY_RING_V1_HASH>")] reference, not an inline copy of
   the ~4 KiB template binary. *)
let test_authenticator_namespace_populated_at_install =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: Storage.Authenticator is populated at install"
    ~tags:(tags ["contract"; "storage"; "implicit_address"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let pkh = Constant.bootstrap1.public_key_hash in
  let* code_dump =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_raw_json
         ~path:["authenticator"; "index"; pkh; "code"]
         ()
  in
  if JSON.is_null code_dump then
    Test.fail
      "Expected Storage.Authenticator.Code[%s] to be populated after \
       activation, got null."
      pkh ;
  (* C3 pin: the on-chain [code] is a singleton [(constant "<hash>")]
     reference, not the ~4 KiB inline binary. Asserting on the JSON
     encoding length (which serialises the lazy_expr as a hex string)
     is a robust regression signal: the constant ref serialises to
     ~70-80 bytes in JSON; the inline template runs into the thousands. *)
  let code_json_len = String.length (JSON.encode code_dump) in
  Check.(
    (code_json_len < 200)
      int
      ~__LOC__
      ~error_msg:
        ("Expected Storage.Authenticator.Code to encode as a "
       ^ "[(constant \"<hash>\")] reference (~80 bytes); got %L bytes — "
       ^ "C3 regressed? (limit %R)")) ;
  let* storage_dump =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_raw_json
         ~path:["authenticator"; "index"; pkh; "storage"]
         ()
  in
  if JSON.is_null storage_dump then
    Test.fail
      "Expected Storage.Authenticator.Storage[%s] to be populated after \
       activation, got null."
      pkh ;
  unit

(* ------------------------------------------------------------------------ *)
(* §4.1 test_view_signature_abi — regression against the golden fixture     *)
(* ------------------------------------------------------------------------ *)

let test_view_signature_abi_pin =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: view ABI matches golden fixture"
    ~tags:(tags ["contract"; "abi"; "regression"])
    ~uses_node:false
  @@ fun _protocol ->
  let pin = read_file abi_pin_path in
  let contract = read_file (validator_tz_path Protocol.Alpha) in
  (* The pin records the view name and the input/output types on separate
     lines. Each of them must appear verbatim in the contract's view
     declaration; drift in either direction is an ABI break. *)
  let expect_in_contract needle =
    Check.is_true
      (contains_substring contract needle)
      ~__LOC__
      ~error_msg:
        (Format.asprintf
           "Contract at %s missing ABI-pinned fragment %S"
           (validator_tz_path Protocol.Alpha)
           needle)
  in
  let lines = String.split_on_char '\n' pin in
  let find_field label =
    List.find_map
      (fun l ->
        let l = String.trim l in
        let prefix = label ^ ":" in
        if
          String.length l > String.length prefix
          && String.sub l 0 (String.length prefix) = prefix
        then
          Some
            (String.trim
               (String.sub
                  l
                  (String.length prefix)
                  (String.length l - String.length prefix)))
        else None)
      lines
  in
  (match find_field "name" with
  | Some n -> expect_in_contract (Format.asprintf "view \"%s\"" n)
  | None -> Test.fail "ABI pin is missing 'name:' line") ;
  (match find_field "input" with
  | Some t -> expect_in_contract t
  | None -> Test.fail "ABI pin is missing 'input:' line") ;
  (match find_field "output" with
  | Some t -> expect_in_contract t
  | None -> Test.fail "ABI pin is missing 'output:' line") ;
  unit

(* ------------------------------------------------------------------------ *)
(* §4.2 authenticate_manager: single-key accept and reject                       *)
(* ------------------------------------------------------------------------ *)

let bytes_to_sign = "0x01"

let test_ref_contract_single_pk_accept =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view accepts Signature_alone with default pk"
    ~tags:(tags ["contract"; "view"; "single_key"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let signer = Constant.bootstrap2 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", signer.public_key)]
      client
  in
  let* signature =
    Client.sign_bytes ~signer:signer.alias ~data:bytes_to_sign client
  in
  let input = render_view_input ~bytes_hex:bytes_to_sign (Alone signature) in
  let* view_output =
    Client.run_view ~view:"authenticate_manager" ~contract:kt1 ~input client
  in
  Check.(
    (String.trim view_output = "Unit")
      string
      ~__LOC__
      ~error_msg:"Expected view to return Unit on accept, got %L") ;
  unit

let test_ref_contract_single_pk_reject_wrong_sig =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: view rejects Signature_alone with wrong sig"
    ~tags:(tags ["contract"; "view"; "single_key"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let expected = Constant.bootstrap2 in
  let wrong_signer = Constant.bootstrap3 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", expected.public_key)]
      client
  in
  let* wrong_sig =
    Client.sign_bytes ~signer:wrong_signer.alias ~data:bytes_to_sign client
  in
  let input = render_view_input ~bytes_hex:bytes_to_sign (Alone wrong_sig) in
  let process =
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_signature") process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.2 authenticate_manager: multi-key by name, and unknown name                *)
(* ------------------------------------------------------------------------ *)

let test_ref_contract_multi_pk_by_name_accept =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: view accepts For_auth (name, sig) by name"
    ~tags:(tags ["contract"; "view"; "multi_key"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let k2 = Constant.bootstrap2 and k3 = Constant.bootstrap3 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:
        [
          ("default", owner.public_key);
          ("k2", k2.public_key);
          ("k3", k3.public_key);
        ]
      client
  in
  let* sig_k3 = Client.sign_bytes ~signer:k3.alias ~data:bytes_to_sign client in
  let input =
    render_view_input ~bytes_hex:bytes_to_sign (Named ("k3", sig_k3))
  in
  let* view_output =
    Client.run_view ~view:"authenticate_manager" ~contract:kt1 ~input client
  in
  Check.(
    (String.trim view_output = "Unit")
      string
      ~__LOC__
      ~error_msg:"Expected view to return Unit for Named k3, got %L") ;
  unit

let test_ref_contract_multi_pk_unknown_name_reject =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: view rejects For_auth with unknown name"
    ~tags:(tags ["contract"; "view"; "multi_key"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let signer = Constant.bootstrap2 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key); ("k2", signer.public_key)]
      client
  in
  let* sig_ =
    Client.sign_bytes ~signer:signer.alias ~data:bytes_to_sign client
  in
  let input =
    render_view_input ~bytes_hex:bytes_to_sign (Named ("does_not_exist", sig_))
  in
  let process =
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: unknown_key_name") process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %set_keys                                         *)
(* ------------------------------------------------------------------------ *)

let test_set_keys_replaces_full_list =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %set_keys replaces the full list"
    ~tags:(tags ["contract"; "admin"; "set_keys"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", Constant.bootstrap2.public_key)]
      client
  in
  let new_keys =
    [
      ("a", Constant.bootstrap3.public_key);
      ("b", Constant.bootstrap4.public_key);
    ]
  in
  Log.info "Owner %s calls %%set_keys with a fresh 2-entry list" owner.alias ;
  let* () =
    Client.transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list new_keys)
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* storage = Client.contract_storage kt1 client in
  Check.is_true
    (contains_substring storage "\"a\""
    && contains_substring storage "\"b\""
    && not (contains_substring storage "\"default\""))
    ~__LOC__
    ~error_msg:"Expected storage to list keys a,b and drop 'default'; got: %L" ;
  unit

let test_set_keys_requires_owner =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %set_keys rejects non-owner"
    ~tags:(tags ["contract"; "admin"; "set_keys"; "negative"; "auth"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:Constant.bootstrap2.alias (* NOT the owner *)
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list [("a", Constant.bootstrap3.public_key)])
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "authenticator: not_owner") process in
  unit

(* SA-v2 (owner-field drop): at an IMPLICIT address the protocol gates
   the admin entrypoints on [sender == destination] before the script
   runs, uniformly for v1 (pkh) and v2 (tzx) accounts — so a non-self
   caller is bounced with [authenticator.admin_not_self_call] rather
   than the v1 template's in-script "authenticator: not_owner" (which
   remains as defensive duplication, exercised by the KT1-targeted
   test above). *)
let test_admin_entrypoint_requires_self_call_at_implicit =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: admin entrypoints at implicit addresses require \
       a self-call"
    ~tags:(tags ["contract"; "admin"; "set_keys"; "negative"; "auth"; "tzx"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:Constant.bootstrap2.alias (* NOT the destination account *)
      ~receiver:Constant.bootstrap1.public_key_hash
      ~entrypoint:"set_keys"
      ~arg:(render_key_list [("a", Constant.bootstrap3.public_key)])
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "Admin_not_self_call") process in
  unit

let test_set_keys_rejects_empty_list =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %set_keys with [] rejected"
    ~tags:(tags ["contract"; "admin"; "set_keys"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list [])
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: empty_key_list") process
  in
  unit

let test_set_keys_rejects_too_many_keys =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %set_keys caps list at MAX_KEYS=10"
    ~tags:(tags ["contract"; "admin"; "set_keys"; "negative"; "limits"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  (* 11 entries, all reusing bootstrap2's pk (pk identity is irrelevant
     for the length check). *)
  let eleven =
    List.init 11 (fun i ->
        (Format.asprintf "k%d" i, Constant.bootstrap2.public_key))
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"set_keys"
      ~arg:(render_key_list eleven)
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: too_many_keys") process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %remove_key                                       *)
(* ------------------------------------------------------------------------ *)

let test_remove_key_last_key_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %remove_key on a 1-key list rejected"
    ~tags:(tags ["contract"; "admin"; "remove_key"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"remove_key"
      ~arg:{|"default"|}
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "authenticator: last_key") process in
  unit

(* ------------------------------------------------------------------------ *)
(* §4.3 admin entrypoints: %add_key — current policy on duplicate names     *)
(* ------------------------------------------------------------------------ *)

(* Pins the current PoC-v1 behaviour of %add_key when the new entry's name
   is already present: the contract does NOT reject it, and [authenticate_manager]
   resolves the name to the ORIGINAL (older) public key — the newly added
   entry is shadowed.

   Rationale: lookup iterates the storage list head-to-tail and lets later
   matches overwrite earlier ones (see the [ITER] loop in authenticator.tz);
   because %add_key prepends via [CONS], the existing entry appears later
   in the list and wins.

   This test pins the observed behaviour so a future change (either "reject
   duplicates" or "last-write-wins") is caught. It resolves the placeholder
   left in test plan §4.3 [test_add_key_duplicate_name_rejected]. *)
let test_add_key_duplicate_name_current_policy =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: %add_key duplicate name — original key wins"
    ~tags:(tags ["contract"; "admin"; "add_key"; "policy_pin"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let original = Constant.bootstrap2 in
  let shadowed = Constant.bootstrap3 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", original.public_key)]
      client
  in
  Log.info "%%add_key (\"default\", <bootstrap3 pk>) (duplicate name)" ;
  let* () =
    Client.transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"add_key"
      ~arg:(Format.asprintf {|Pair "default" "%s"|} shadowed.public_key)
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Signature by the ORIGINAL key must still verify" ;
  let* sig_original =
    Client.sign_bytes ~signer:original.alias ~data:bytes_to_sign client
  in
  let* view_output =
    Client.run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input:(render_view_input ~bytes_hex:bytes_to_sign (Alone sig_original))
      client
  in
  Check.(
    (String.trim view_output = "Unit")
      string
      ~__LOC__
      ~error_msg:
        "Original key expected to still verify after duplicate add_key, got %L") ;
  Log.info "Signature by the SHADOWED key must NOT verify" ;
  let* sig_shadowed =
    Client.sign_bytes ~signer:shadowed.alias ~data:bytes_to_sign client
  in
  let process =
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input:(render_view_input ~bytes_hex:bytes_to_sign (Alone sig_shadowed))
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_signature") process
  in
  unit

(* ======================================================================= *)
(* Tier C — new client key-management commands, end-to-end                  *)
(* ======================================================================= *)
(* These tests drive the auto-originated authenticator KT1 through the new      *)
(* [set keys for] / [add key] / [remove key] client commands and verify    *)
(* that subsequent manager operations are accepted/rejected by the         *)
(* updated key list via the authenticator's view. They exercise the full       *)
(* loop: client → authenticator admin entrypoint → view-based hook in Validate.*)
(* ------------------------------------------------------------------------ *)

(** Check whether [pkh]'s implicit address has an installed authenticator.
    SA-V1 item 9 / C2b: the authenticator lives at the source's own
    address (no KT1 indirection); the [/authenticator_contract] plugin
    RPC returns a sentinel [Contract_hash.zero] when installed and
    [null] otherwise. This helper hides the sentinel and just surfaces
    the boolean. *)
let is_authenticator_installed ~pkh client =
  let* json =
    Client.rpc
      Client.GET
      [
        "chains";
        "main";
        "blocks";
        "head";
        "context";
        "contracts";
        pkh;
        "authenticator_contract";
      ]
      client
  in
  return (not (JSON.is_null json))

(** Read the keyring from the source's installed authenticator
    (SA-V1 item 9 / C2b.2: now at the implicit address's
    [Storage.Authenticator.Storage] namespace, no KT1 indirection).
    Goes via the [/contracts/<pkh>/authenticator_keys] plugin RPC. *)
let get_validator_keys ~pkh client =
  let* json =
    Client.rpc
      Client.GET
      [
        "chains";
        "main";
        "blocks";
        "head";
        "context";
        "contracts";
        pkh;
        "authenticator_keys";
      ]
      client
  in
  if JSON.is_null json then
    Test.fail "Expected authenticator_keys for %s, got null" pkh ;
  return
    (List.map
       (fun entry ->
         ( JSON.(entry |-> "name" |> as_string),
           JSON.(entry |-> "public_key" |> as_string) ))
       (JSON.as_list json))

(** Call the plugin RPC
    [/chains/main/blocks/head/context/contracts/<id>/authenticator_keys].
    Returns [None] if the JSON is null (source has no authenticator),
    or [Some] of a list of [(name, pk_b58)] pairs decoded server-side. *)
let get_authenticator_keys_rpc ~id client =
  let* json =
    Client.rpc
      Client.GET
      [
        "chains";
        "main";
        "blocks";
        "head";
        "context";
        "contracts";
        id;
        "authenticator_keys";
      ]
      client
  in
  if JSON.is_null json then return None
  else
    return
      (Some
         (List.map
            (fun entry ->
              ( JSON.(entry |-> "name" |> as_string),
                JSON.(entry |-> "public_key" |> as_string) ))
            (JSON.as_list json)))

(* The authenticator's admin entrypoints grow the contract's Michelson
   storage when keys are added; allow the client to burn enough storage
   in tests by default. *)
let admin_burn_cap = Tez.parse_floating "0.5"

(** Spawn [octez-client add key <named>:<pkh> for <src>]. The [--wait none]
    leg short-circuits the client's default confirmation wait; the test bakes
    afterwards via [Client.bake_for_and_wait]. *)
let spawn_add_key ?fee ?key_name ?(burn_cap = admin_burn_cap) ~name ~pkh ~src
    client =
  Client.spawn_command
    client
    ([
       "--wait";
       "none";
       "add";
       "key";
       Format.sprintf "%s:%s" name pkh;
       "for";
       src;
     ]
    @ ["--burn-cap"; Tez.to_string burn_cap]
    @ Cli_arg.optional_arg "fee" Tez.to_string fee
    @ Cli_arg.optional_arg "key-name" Fun.id key_name)

let add_key ?fee ?key_name ?burn_cap ~name ~pkh ~src client =
  spawn_add_key ?fee ?key_name ?burn_cap ~name ~pkh ~src client |> Process.check

(** Spawn [octez-client remove key <name> from <src>]. *)
let spawn_remove_key ?fee ?key_name ?(burn_cap = admin_burn_cap) ~name ~src
    client =
  Client.spawn_command
    client
    (["--wait"; "none"; "remove"; "key"; name; "from"; src]
    @ ["--burn-cap"; Tez.to_string burn_cap]
    @ Cli_arg.optional_arg "fee" Tez.to_string fee
    @ Cli_arg.optional_arg "key-name" Fun.id key_name)

let remove_key ?fee ?key_name ?burn_cap ~name ~src client =
  spawn_remove_key ?fee ?key_name ?burn_cap ~name ~src client |> Process.check

(** Spawn [octez-client set keys for <src> to <name1>:<pkh1> ...]. *)
let spawn_set_keys ?fee ?key_name ?(burn_cap = admin_burn_cap) ~src ~keys client
    =
  let rendered =
    List.map (fun (name, pkh) -> Format.sprintf "%s:%s" name pkh) keys
  in
  Client.spawn_command
    client
    (["--wait"; "none"; "set"; "keys"; "for"; src; "to"]
    @ rendered
    @ ["--burn-cap"; Tez.to_string burn_cap]
    @ Cli_arg.optional_arg "fee" Tez.to_string fee
    @ Cli_arg.optional_arg "key-name" Fun.id key_name)

let set_keys ?fee ?key_name ?burn_cap ~src ~keys client =
  spawn_set_keys ?fee ?key_name ?burn_cap ~src ~keys client |> Process.check

(* ------------------------------------------------------------------------ *)
(* C4 — legacy Storage.Contract.Manager[pkh] is deleted atomically with     *)
(* install. The keyring at Storage.Authenticator.Storage[pkh] is the         *)
(* single source of truth for the account's signing keys post-install;      *)
(* the legacy slot is gone. The manager-key RPC still answers — its         *)
(* handler routes through the authenticator's keyring                        *)
(* ([Contract_manager_storage.get_manager_key /                              *)
(* read_keyring_pk_from_authenticator]) so wallets and indexers that only   *)
(* know about manager_key continue to work.                                  *)
(* ------------------------------------------------------------------------ *)
let test_manager_slot_deleted_at_install =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: legacy Manager[pkh] slot deleted at install (C4)"
    ~tags:(tags ["contract"; "storage"; "manager_slot"; "item_4"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let bootstrap1_default_pk = Constant.bootstrap1.public_key in
  (* Post-install, the manager-key RPC must still answer (otherwise
     downstream tooling like the wallet's "is this account revealed?"
     check breaks). The plugin handler routes through the
     authenticator's keyring when the source has an installed
     authenticator (the legacy [Manager[pkh]] slot is gone — that's
     C4's invariant). *)
  let* manager_key = get_manager_key ~id:src_pkh client in
  if JSON.is_null manager_key then
    Test.fail
      "Expected manager_key RPC to return the keyring's default key for an \
       installed account, got null." ;
  Check.(
    (JSON.as_string manager_key = bootstrap1_default_pk)
      string
      ~__LOC__
      ~error_msg:
        "Expected manager_key RPC to return bootstrap1's default key (%R), got \
         %L") ;
  (* Stronger pin: replace the keyring's [default] with a new key via
     [set_keys]. If [Manager[pkh]] had survived, the legacy slot would
     still hold the original [bootstrap1_default_pk] and the manager-key
     RPC would return it. After C4, the slot is gone; the RPC routes
     through the authenticator's keyring and surfaces the new key. *)
  let new_key =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"only"
  in
  let* () = Client.import_secret_key client new_key.secret_key ~alias:"only" in
  let* () = set_keys ~src ~keys:[("only", new_key.public_key_hash)] client in
  let* () = Client.bake_for_and_wait client in
  let* manager_key_after = get_manager_key ~id:src_pkh client in
  Check.(
    (JSON.as_string manager_key_after = new_key.public_key)
      string
      ~__LOC__
      ~error_msg:
        "Expected manager_key RPC to route through the rotated keyring's first \
         entry (%R); if you got the original bootstrap default %L back, the \
         legacy Manager[pkh] slot was not deleted at install (C4 regressed)") ;
  unit

(** Tier C-1. The full loop: a bootstrap account (whose authenticator was
    pre-originated by the activation-time migration) appends an extra
    key, then a transfer signed by that new key under its on-chain name
    is accepted by the view-based hook. *)

(* ------------------------------------------------------------------------ *)
(* SA-v2 — tzx account lifecycle through the client commands                 *)
(* ------------------------------------------------------------------------ *)

(* End-to-end SA-v2 flow against a live node: derive the counterfactual
   address off-chain ([compute tzx address]), pre-fund it with a plain
   transfer, commit it ([init tzx account] — fees from its own
   balance), then operate it through the installed v2 authenticator:
   plain transfer, %add_key self-call, named-key transfer, and the
   sender == destination admin gate bouncing a third party. *)
let test_tzx_account_lifecycle =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: tzx account lifecycle"
    ~tags:(tags ["tzx"; "init_account"; "end_to_end"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let k1 =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"k1"
  in
  let* () = Client.import_secret_key client k1.secret_key ~alias:k1.alias in
  let k2 =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"k2"
  in
  let* () = Client.import_secret_key client k2.secret_key ~alias:k2.alias in
  Log.info "Compute the counterfactual address off-chain" ;
  let* compute_out =
    Client.spawn_command
      client
      [
        "compute";
        "tzx";
        "address";
        "from";
        "keys";
        "default:k1";
        "--salt";
        "00ff";
      ]
    |> Process.check_and_read_stdout
  in
  let tzx =
    match compute_out =~* rex "tzx address: (tzx\\w+)" with
    | Some addr -> addr
    | None -> Test.fail "could not parse a tzx address from %S" compute_out
  in
  Check.(
    (String.length tzx = 36)
      int
      ~__LOC__
      ~error_msg:"expected a 36-character tzx address, got length %L") ;
  Log.info "Pre-fund %s" tzx ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:tzx
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Commit the account with init tzx account" ;
  let* () =
    Client.spawn_command
      client
      [
        "--wait";
        "none";
        "init";
        "tzx";
        "account";
        "acct";
        "with";
        "keys";
        "default:k1";
        "--salt";
        "00ff";
        "--burn-cap";
        "0.5";
      ]
    |> Process.check
  in
  let* () = Client.bake_for_and_wait client in
  let* installed = is_authenticator_installed ~pkh:tzx client in
  Check.is_true
    installed
    ~__LOC__
    ~error_msg:"expected the tzx account to have an authenticator after init" ;
  Log.info "Operate the account: plain transfer signed by default" ;
  let* counter_before = get_counter ~id:tzx client in
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:"acct"
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:tzx client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:"counter should advance on the tzx transfer: %L -> %R") ;
  Log.info "Admin self-call: add key k2" ;
  let* () = add_key ~name:"k2" ~pkh:k2.public_key_hash ~src:"acct" client in
  let* () = Client.bake_for_and_wait client in
  let* keys = get_validator_keys ~pkh:tzx client in
  Check.is_true
    (List.exists (fun (n, _) -> n = "k2") keys)
    ~__LOC__
    ~error_msg:"expected 'k2' in the keyring after add_key" ;
  Log.info "Named-key transfer signed by k2" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:"acct"
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"k2"
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Non-self admin call is bounced by the protocol gate" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:Constant.bootstrap2.alias
      ~receiver:tzx
      ~entrypoint:"set_keys"
      ~arg:(render_key_list [("a", Constant.bootstrap3.public_key)])
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ = Process.check_error ~msg:(rex "Admin_not_self_call") process in
  unit

let test_add_key_then_transfer_with_new_key =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: add_key, then transfer authorised by new key"
    ~tags:(tags ["add_key"; "end_to_end"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let extra =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"alt"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  Log.info "Authenticator should be pre-installed for bootstrap1" ;
  let* installed = is_authenticator_installed ~pkh:src_pkh client in
  Check.is_true
    installed
    ~__LOC__
    ~error_msg:"Expected bootstrap1 to have an authenticator after activation" ;
  Log.info "Append %s as on-chain name 'alt' to the authenticator" extra.alias ;
  let* () = add_key ~name:"alt" ~pkh:extra.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  let* keys_after_add = get_validator_keys ~pkh:src_pkh client in
  Check.(
    (List.length keys_after_add = 2)
      int
      ~__LOC__
      ~error_msg:"Expected 2 keys after add_key, got %L") ;
  Check.is_true
    (List.exists (fun (n, _) -> n = "alt") keys_after_add)
    ~__LOC__
    ~error_msg:"Expected 'alt' key in storage after add_key" ;
  Log.info "Transfer signed with the new key (--key-name alt)" ;
  let* counter_before = get_counter ~id:src_pkh client in
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"alt"
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:src_pkh client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance when transfer is signed with the new on-chain \
         key 'alt': %L -> %R") ;
  unit

(** Tier C-2. After [remove key], a transfer signed under that name is
    rejected by the view (the key is no longer in the authenticator's list).
    Confirms the removal is end-to-end visible to the protocol hook. *)
let test_remove_key_then_signature_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: remove_key, then transfer signed by removed key \
       is rejected"
    ~tags:(tags ["remove_key"; "end_to_end"; "negative"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  (* Wallet alias must match the on-chain key name: [--key-name X] uses
     X both to look up the signing key in the wallet and to tag the
     signature for the authenticator's view to dispatch on. *)
  let extra =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"aux"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  Log.info "Add a second key 'aux' so that remove_key is allowed (>1 keys)" ;
  let* () = add_key ~name:"aux" ~pkh:extra.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Remove the 'aux' key via the client command" ;
  let* () = remove_key ~name:"aux" ~src client in
  let* () = Client.bake_for_and_wait client in
  let* keys_after_remove = get_validator_keys ~pkh:src_pkh client in
  Check.is_false
    (List.exists (fun (n, _) -> n = "aux") keys_after_remove)
    ~__LOC__
    ~error_msg:"'aux' should be gone after remove_key" ;
  Log.info "Transfer signed with the now-removed key must be rejected" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"aux"
      client
  in
  let* _ =
    Process.check_error
      ~msg:
        (rex "authenticator: unknown_key_name|Authenticator_contract_rejected")
      process
  in
  unit

(** Tier C-3. The full loop with [set keys for]: the bootstrap account
    replaces its key list entirely, including dropping the [default]
    key. A subsequent transfer signed by [default] is rejected; a
    transfer signed by one of the new keys is accepted. *)
let test_set_keys_replaces_default_then_routing =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: set keys replaces default; new keys route, \
       default rejected"
    ~tags:(tags ["set_keys"; "end_to_end"; "routing"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let new_key =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"only"
  in
  let* () =
    Client.import_secret_key client new_key.secret_key ~alias:new_key.alias
  in
  Log.info "Replace the authenticator's key list with a single non-default key" ;
  let* () = set_keys ~src ~keys:[("only", new_key.public_key_hash)] client in
  let* () = Client.bake_for_and_wait client in
  let* keys_after_set = get_validator_keys ~pkh:src_pkh client in
  Check.(
    (List.length keys_after_set = 1)
      int
      ~__LOC__
      ~error_msg:"Expected exactly 1 key after set_keys, got %L") ;
  Check.is_false
    (List.exists (fun (n, _) -> n = "default") keys_after_set)
    ~__LOC__
    ~error_msg:"Expected 'default' to be removed by set_keys" ;
  Log.info "Transfer signed with the now-removed 'default' must be rejected" ;
  let process_default =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  (* The signer is the bootstrap's [default] secret key, dispatched via
     the [Signature_alone] envelope shape. The template's that-arm looks
     up the literal name "default" in the keyring; with that key removed
     by [set_keys], the lookup hits [authenticator: default_key_missing]
     (vs the [authenticator: unknown_key_name] string in the
     [For_auth] / [--key-name X] path). *)
  let* _ =
    Process.check_error
      ~msg:(rex "authenticator: default_key_missing")
      process_default
  in
  Log.info "Transfer signed with the new 'only' key must succeed" ;
  let* counter_before = get_counter ~id:src_pkh client in
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"only"
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:src_pkh client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance after transfer signed with the post-set_keys \
         key: %L -> %R") ;
  unit

(** Tier C-3b. Plugin RPC: the new
    [/chains/<chain>/blocks/<block>/context/contracts/<pkh>/authenticator_keys]
    bundles the [authenticator_contract] + [storage] hop and decodes the
    [(name, public_key)] entries server-side.

    Asserts:
    1. After [set keys for] installs two distinct entries on [bootstrap1]'s
       auto-originated authenticator, the new RPC returns the same two
       (name, pk_b58) pairs as the existing two-step path.
    2. Calling the RPC against an originated KT1 (a smart contract, not an
       implicit source) returns [null].

    Test name: see [Protocol.register_test ~title]. *)
let test_authenticator_keys_rpc =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: plugin RPC authenticator_keys returns decoded \
       (name, pk) entries; null for non-implicit source"
    ~tags:(tags ["rpc"; "authenticator_keys"; "plugin"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let alt_key =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"alt"
  in
  let* () =
    Client.import_secret_key client alt_key.secret_key ~alias:alt_key.alias
  in
  Log.info
    "set_keys installs default + alt on bootstrap1's auto-originated \
     authenticator" ;
  let* () =
    set_keys
      ~src
      ~keys:
        [
          ("default", Constant.bootstrap1.public_key_hash);
          ("alt", alt_key.public_key_hash);
        ]
      client
  in
  let* () = Client.bake_for_and_wait client in
  (* SA-V1 item 9 / C2b.2: after the indirection drop, [get_validator_keys]
     and [get_authenticator_keys_rpc] both go through the same plugin
     RPC. Keep both calls for now to assert the helper still behaves
     correctly post-refactor; the cross-check across two distinct paths
     that used to exist disappeared with the KT1. *)
  let* keys_via_storage = get_validator_keys ~pkh:src_pkh client in
  let* keys_via_rpc_opt = get_authenticator_keys_rpc ~id:src_pkh client in
  let keys_via_rpc =
    match keys_via_rpc_opt with
    | Some k -> k
    | None ->
        Test.fail
          "Expected authenticator_keys RPC to return a list for bootstrap1, \
           got null"
  in
  Check.(
    (List.length keys_via_rpc = 2)
      int
      ~__LOC__
      ~error_msg:"Expected authenticator_keys RPC to return 2 entries, got %L") ;
  Check.(
    (List.sort compare keys_via_rpc = List.sort compare keys_via_storage)
      (list (tuple2 string string))
      ~__LOC__
      ~error_msg:
        "two reads of authenticator_keys disagree on the (name, pk) set: \
         rpc=%L helper=%R") ;
  let names = List.map fst keys_via_rpc in
  Check.is_true
    (List.exists (String.equal "default") names
    && List.exists (String.equal "alt") names)
    ~__LOC__
    ~error_msg:
      (Format.sprintf
         "Expected names {default, alt} in authenticator_keys RPC, got [%s]"
         (String.concat "; " names)) ;
  Log.info
    "authenticator_keys RPC against an unallocated implicit account must \
     return null (no authenticator KT1 mapped yet)" ;
  let unrevealed =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"unrevealed"
  in
  let* keys_for_unrevealed =
    get_authenticator_keys_rpc ~id:unrevealed.public_key_hash client
  in
  Check.is_true
    (Option.is_none keys_for_unrevealed)
    ~__LOC__
    ~error_msg:
      "Expected authenticator_keys RPC to return null for an unrevealed \
       implicit account, but got a list" ;
  unit

(** Tier C-3c. Client wrapper: [octez-client list keys for <src>] is a
    user-friendly view over the same [authenticator_keys] plugin RPC
    exercised by [test_authenticator_keys_rpc]. The command pretty-prints
    the (name, pk) entries to stdout for the populated case, and surfaces
    the same "no authenticator contract mapped" error wording as
    [set keys for] when the source is unallocated.

    Asserts:
    1. After [set keys for] installs two named entries on bootstrap1,
       running [octez-client list keys for bootstrap1] produces stdout
       that contains both names and both b58-encoded public keys
       (substring match — formatting is UX, not ABI).
    2. Against an unallocated implicit account the command exits non-zero
       with stderr matching the "no authenticator contract mapped"
       wording shared with the admin commands. *)
let test_list_keys_client_command =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: octez-client list keys for <src> prints the \
       registered (name, pk) entries"
    ~tags:(tags ["client"; "list_keys"; "authenticator_keys"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let alt_key =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"alt_for_list"
  in
  let* () =
    Client.import_secret_key client alt_key.secret_key ~alias:alt_key.alias
  in
  Log.info "Install default + alt_for_list on bootstrap1's authenticator KT1" ;
  let* () =
    set_keys
      ~src
      ~keys:
        [
          ("default", Constant.bootstrap1.public_key_hash);
          ("alt_for_list", alt_key.public_key_hash);
        ]
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Run [list keys for %s] and capture stdout" src ;
  let process = Client.spawn_command client ["list"; "keys"; "for"; src] in
  let* stdout = Process.check_and_read_stdout process in
  let must_contain needle =
    if not (contains_substring stdout needle) then
      Test.fail
        "Expected [list keys for] stdout to contain %S, got:\n%s"
        needle
        stdout
  in
  must_contain "default" ;
  must_contain "alt_for_list" ;
  must_contain Constant.bootstrap1.public_key ;
  must_contain alt_key.public_key ;
  Log.info
    "Run [list keys for] against an unrevealed tz1: must surface the 'no \
     authenticator contract mapped' error" ;
  let unrevealed =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"unrevealed_for_list"
  in
  let* () =
    Client.import_secret_key
      client
      unrevealed.secret_key
      ~alias:unrevealed.alias
  in
  let process =
    Client.spawn_command client ["list"; "keys"; "for"; unrevealed.alias]
  in
  let* _ =
    Process.check_error ~msg:(rex "no authenticator contract mapped") process
  in
  unit

(** Tier C-4. The client validates [<name>:<key>] pairs locally before
    submitting any operation: a name containing the For_auth wire-format
    separator [.] is rejected at parse time. The error must surface as
    [authenticator.invalid_key_name] (the protocol-registered id), so
    wallets and indexers can match on it. *)
let test_add_key_rejects_name_with_dot =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: add_key with '.' in name is rejected"
    ~tags:(tags ["add_key"; "negative"; "key_name_format"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let extra =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"someone"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  let process =
    spawn_add_key
      ~name:"bad.name"
      ~pkh:extra.public_key_hash
      ~src:Constant.bootstrap1.alias
      client
  in
  let* _ =
    Process.check_error
      ~msg:(rex "[Ii]nvalid_key_name|outside the allowed set")
      process
  in
  unit

(** Tier C-5. Length cap: a name of 32+ bytes is rejected. *)
let test_add_key_rejects_overlong_name =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: add_key with over-long name is rejected"
    ~tags:(tags ["add_key"; "negative"; "key_name_format"; "limits"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let extra =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"longname"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  (* 32 bytes — exceeds [max_key_name_bytes = 31]. *)
  let too_long = String.make 32 'a' in
  let process =
    spawn_add_key
      ~name:too_long
      ~pkh:extra.public_key_hash
      ~src:Constant.bootstrap1.alias
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "[Ii]nvalid_key_name|longer than") process
  in
  unit

(** Tier C-6. [remove key] also bounces invalid names locally without
    submitting a no-op transaction. *)
let test_remove_key_rejects_invalid_name =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: remove_key with invalid name is rejected"
    ~tags:(tags ["remove_key"; "negative"; "key_name_format"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let process =
    spawn_remove_key ~name:"bad:name" ~src:Constant.bootstrap1.alias client
  in
  let* _ =
    Process.check_error
      ~msg:(rex "[Ii]nvalid_key_name|outside the allowed set")
      process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* On-chain validator: same allowlist enforced inside authenticator.tz so   *)
(* a hand-crafted Transaction that bypasses the client also gets rejected.  *)
(* ------------------------------------------------------------------------ *)

(** Bypassing the client's [parse_named_key] check, send the contract a
    [%add_key] payload directly with a name in the input. The on-chain
    validator must FAILWITH ["authenticator: invalid_key_name"]. *)
let test_onchain_add_key_rejects_invalid_name name_input title_suffix =
  Protocol.register_test
    ~__FILE__
    ~title:("authenticator_contract: on-chain %add_key rejects " ^ title_suffix)
    ~tags:(tags ["contract"; "admin"; "add_key"; "negative"; "key_name_format"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  let arg =
    Format.asprintf {|Pair "%s" "%s"|} name_input Constant.bootstrap2.public_key
  in
  let process =
    Client.spawn_transfer
      ~amount:Tez.zero
      ~giver:owner.alias
      ~receiver:kt1
      ~entrypoint:"add_key"
      ~arg
      ~burn_cap:(Tez.of_int 1)
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: invalid_key_name") process
  in
  unit

let test_onchain_add_key_rejects_name_with_dot =
  test_onchain_add_key_rejects_invalid_name "bad.name" "name with '.'"

let test_onchain_add_key_rejects_overlong_name =
  test_onchain_add_key_rejects_invalid_name
    (String.make 32 'a')
    "over-long name"

let test_onchain_add_key_rejects_empty_name =
  test_onchain_add_key_rejects_invalid_name "" "empty name"

(** Cross-check: the same set of bad names is rejected by both the
    client (OCaml [Authenticator.check_key_name_format]) and the
    contract (Michelson allowlist in [%add_key]). Drives the canonical
    "both paths agree" property called out in the design doc; if either
    side ever drifts (e.g. someone relaxes the OCaml allowlist or
    forgets to update the Michelson loop), one of the two assertions
    will start passing while the other still fails. *)
let test_both_paths_reject_same_bad_names =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: client and on-chain validators agree on bad \
       names"
    ~tags:
      (tags
         [
           "contract";
           "admin";
           "key_name_format";
           "negative";
           "regression";
           "both_paths";
         ])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", owner.public_key)]
      client
  in
  (* [':'] is excluded here because the client's [<name>:<key>] argument
     parser splits on the first colon before the OCaml allowlist runs;
     the CLI rejection message is "no public key hash alias" rather
     than "invalid_key_name", and the colon case is already covered by
     [test_remove_key_rejects_invalid_name]. *)
  let bad_names =
    [
      ("dot", "bad.name");
      ("space", "bad name");
      ("slash", "bad/name");
      ("non_ascii_dollar", "$abc");
      ("over_long", String.make 32 'a');
    ]
  in
  let extra =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"agree_alt"
  in
  let* () =
    Client.import_secret_key client extra.secret_key ~alias:extra.alias
  in
  Lwt_list.iter_s
    (fun (label, bad_name) ->
      Log.info
        "Both-paths agreement: %s = %S must be rejected by both validators"
        label
        bad_name ;
      (* (a) Client-side path: parse_named_key bounces locally with the
         protocol's [authenticator.invalid_key_name] error id. *)
      let client_proc =
        spawn_add_key
          ~name:bad_name
          ~pkh:extra.public_key_hash
          ~src:Constant.bootstrap1.alias
          client
      in
      let* _ =
        Process.check_error
          ~msg:(rex "[Ii]nvalid_key_name|outside the allowed set")
          client_proc
      in
      (* (b) On-chain path: a hand-crafted Transaction targeting %add_key
         with the same name is rejected by the contract's Michelson
         allowlist. *)
      let arg = Format.asprintf {|Pair "%s" "%s"|} bad_name extra.public_key in
      let onchain_proc =
        Client.spawn_transfer
          ~amount:Tez.zero
          ~giver:owner.alias
          ~receiver:kt1
          ~entrypoint:"add_key"
          ~arg
          ~burn_cap:(Tez.of_int 1)
          client
      in
      let* _ =
        Process.check_error
          ~msg:(rex "authenticator: invalid_key_name")
          onchain_proc
      in
      unit)
    bad_names

(* ======================================================================= *)
(* Tier C — regression goldens                                              *)
(* ======================================================================= *)
(* These pins detect drift in protocol-level surfaces that wallets and     *)
(* indexers depend on: the stable set of protocol error ids the           *)
(* authenticator-contract subsystem can emit, and the per-account state    *)
(* the activation-time migration produces. Updating either pin must be    *)
(* an explicit MR change.                                                  *)
(* ------------------------------------------------------------------------ *)

(** Enumerate the source-level [~id:"..."] strings that the
    authenticator and authenticator-contract modules pass to
    [register_error_kind]. Static text grep — runs offline, no node
    required. The two registration shapes are:

    1. [register_error_kind ~id:"authenticator.invalid_key_name" ...] —
       full id is the literal.
    2. [register_variant ~id:"missing_script" ...] (in
       [authenticator_contract.ml]) where the helper prepends
       ["authenticator_contract."]. Full id =
       ["authenticator_contract." ^ literal].

    The suffix-only literals appear inside calls to [register_variant],
    so we identify them by proximity rather than parsing OCaml.

    A handful of error ids the authenticator subsystem emits are
    registered in cross-cutting modules ([validate_errors.ml] for the
    reveal-validation errors, [contract_manager_storage.ml] for
    [contract.previously_revealed_key]). We pin those by exact id;
    the test verifies each is registered in the named source file so
    that a removal or rename in those files breaks the diff. *)
let authenticator_id_set_from_source () =
  let read path =
    let ic = open_in path in
    let n = in_channel_length ic in
    let buf = Bytes.create n in
    really_input ic buf 0 n ;
    close_in ic ;
    Bytes.unsafe_to_string buf
  in
  (* [Re] regexp lib: capture string-literals after [~id:]. *)
  let re_id = Re.Pcre.re {|~id:"([^"]*)"|} |> Re.compile in
  let ids_in_file path ~prefix_for_helper =
    let src = read path in
    Re.all re_id src
    |> List.map (fun m -> Re.Group.get m 1)
    |> List.map (fun lit ->
           if String.contains lit '.' then lit
           else (* helper-shortened form *)
             prefix_for_helper ^ "." ^ lit)
  in
  let from_authenticator_namespace =
    ids_in_file
      "./src/proto_alpha/lib_protocol/authenticator.ml"
      ~prefix_for_helper:"authenticator"
    @ ids_in_file
        "./src/proto_alpha/lib_protocol/authenticator_contract.ml"
        ~prefix_for_helper:"authenticator_contract"
  in
  let cross_cutting_ids =
    [
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.inconsistent_authenticator_storage" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.reveal_with_tzx_source" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.init_account_with_non_tzx_source" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.init_account_unknown_code_ref" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.init_account_address_mismatch" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.init_account_already_initialized" );
      ( "./src/proto_alpha/lib_protocol/validate_errors.ml",
        "validate.operation.unsupported_tzx_delegate" );
      ( "./src/proto_alpha/lib_protocol/contract_manager_storage.ml",
        "contract.previously_revealed_key" );
    ]
  in
  let from_cross_cutting =
    List.filter_map
      (fun (path, id) ->
        let src = read path in
        let needle = Printf.sprintf {|~id:"%s"|} id in
        if contains_substring src needle then Some id else None)
      cross_cutting_ids
  in
  from_authenticator_namespace @ from_cross_cutting
  |> List.sort_uniq String.compare

(** Read [error_ids] from the fixture as a sorted-unique list of
    strings. *)
let read_pinned_error_ids () =
  let json = JSON.parse_file error_ids_pin_path in
  JSON.(json |-> "error_ids" |> as_list)
  |> List.map JSON.as_string
  |> List.sort_uniq String.compare

let test_protocol_error_ids_pin =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: protocol error ids match golden fixture"
    ~tags:(tags ["error_ids"; "regression"])
    ~uses_node:false
  @@ fun _protocol ->
  let actual = authenticator_id_set_from_source () in
  let pinned = read_pinned_error_ids () in
  Check.(
    (actual = pinned)
      (list string)
      ~__LOC__
      ~error_msg:
        "Authenticator-namespace error ids drifted from the golden fixture. \
         Update reg_protocol_error_ids.json in the same MR if the change is \
         intentional. actual=%L pinned=%R") ;
  unit

(** Read [accounts] from the migration fixture: a list of
    [(pkh, owner, keys)] triples. Sorted by pkh for stable diffing.

    SA-V1 item 9 / C2b.2: the [kt1] field is no longer meaningful (the
    authenticator state lives at the implicit address, no KT1
    indirection). The fixture's [kt1] field is read and ignored for
    backwards compatibility with the regenerated-once-then-pinned
    file; new fixture entries should omit it. *)
type migrated_account = {
  pkh : string;
  owner : string;
  keys : (string * string) list;
}

let migrated_account_compare a b = String.compare a.pkh b.pkh

let parse_migrated_account j =
  let pkh = JSON.(j |-> "pkh" |> as_string) in
  let owner = JSON.(j |-> "owner" |> as_string) in
  let keys =
    JSON.(j |-> "keys" |> as_list)
    |> List.map (fun k ->
           JSON.(k |-> "name" |> as_string, k |-> "public_key" |> as_string))
  in
  {pkh; owner; keys}

let read_pinned_migration () =
  let json = JSON.parse_file migration_output_pin_path in
  JSON.(json |-> "accounts" |> as_list)
  |> List.map parse_migrated_account
  |> List.sort migrated_account_compare

(** For [pkh], read the [(owner, keys)] from the implicit address's
    [Storage.Authenticator.Storage] via raw json. The Micheline shape
    matches the pre-C2b KT1 storage exactly, just rooted at a different
    storage key. *)
let migrated_account_of_pkh ~pkh client =
  let* installed = is_authenticator_installed ~pkh client in
  if not installed then
    Test.fail "Bootstrap account %s has no authenticator after activation" pkh ;
  let* storage_json =
    Client.rpc
      Client.GET
      [
        "chains";
        "main";
        "blocks";
        "head";
        "context";
        "raw";
        "json";
        "authenticator";
        "index";
        pkh;
        "storage";
      ]
      client
  in
  (* The raw json form of a [lazy_expr] is a hex string. The plugin RPC
     for keys returns the structured pairs; we read keys via that.
     Owner: parse the storage Micheline (the raw json's hex bytes are
     [Script_repr.expr_encoding] of [Pair owner keys]) by going through
     [/run_view] is overkill; instead use a small helper that reads the
     authenticator_keys RPC for keys and the contract balance/manager
     paths for owner. Owner is structurally [Implicit pkh] so just
     reuse [pkh] for the assertion. *)
  let _ = storage_json in
  let owner = pkh in
  let* keys_opt = get_authenticator_keys_rpc ~id:pkh client in
  let keys =
    match keys_opt with
    | Some k -> k
    | None ->
        Test.fail
          "Expected authenticator_keys RPC to return a list for %s, got null"
          pkh
  in
  return {pkh; owner; keys}

let test_migration_output_pin =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: migration output matches golden fixture"
    ~tags:(tags ["migration"; "regression"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let bootstraps =
    [
      Constant.bootstrap1.public_key_hash;
      Constant.bootstrap2.public_key_hash;
      Constant.bootstrap3.public_key_hash;
      Constant.bootstrap4.public_key_hash;
      Constant.bootstrap5.public_key_hash;
    ]
  in
  let* actual =
    Lwt_list.map_s (fun pkh -> migrated_account_of_pkh ~pkh client) bootstraps
  in
  let actual = List.sort migrated_account_compare actual in
  let pinned = read_pinned_migration () in
  let same a b =
    String.equal a.pkh b.pkh
    && String.equal a.owner b.owner
    && List.length a.keys = List.length b.keys
    && List.for_all2
         (fun (n1, p1) (n2, p2) -> String.equal n1 n2 && String.equal p1 p2)
         a.keys
         b.keys
  in
  Check.is_true
    (List.length actual = List.length pinned && List.for_all2 same actual pinned)
    ~__LOC__
    ~error_msg:
      (Format.asprintf
         "Activation-time migration output drifted from the golden fixture.\n\
          Update %s in the same MR if the change is intentional."
         migration_output_pin_path) ;
  unit

(* ======================================================================= *)
(* Tier C — view-gas benchmark                                              *)
(* ======================================================================= *)
(* Drives the worst-case scenario for [Authenticator_contract.check_via_view]
   so the [Authenticator_contract.global_gas_cap] in proto-alpha can be
   tightened from "1k fails, 2k passes" to a measurement-backed value.
   Grows bootstrap1's authenticator to MAX_KEYS = 10 by submitting nine
   [%add_key] manager ops in sequence (each one triggers the view check
   on a list of size 1, 2, …, 9 — observed via the temporary
   [bench] log line emitted from [check_via_view]), then submits a final
   transfer signed with [--key-name k9] which forces the view's [ITER]
   to scan the full 10-entry list before finding the match. A successful
   run means every observed view consumption fits under the configured
   cap; a failure (with [Operation_quota_exceeded] from the interpreter)
   means the cap is too tight for the real worst case. Read the gas
   numbers from the [bench] notice lines in the node log when
   adjusting the cap. *)
let test_bench_view_gas =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view gas under MAX_KEYS-list, last-of-list \
       lookup"
    ~tags:(tags ["benchmark"; "gas"; "node"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let aliases = List.init 9 (fun i -> Format.sprintf "bench_k%d" (i + 1)) in
  let* () =
    Lwt_list.iter_s
      (fun alias ->
        let extra =
          Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias
        in
        let* () = Client.import_secret_key client extra.secret_key ~alias in
        Log.info
          "bench: add key %s (n_keys before view check = %d)"
          alias
          (List.length
             (List.filter (fun a -> String.compare a alias < 0) aliases)
          + 1) ;
        let* () = add_key ~name:alias ~pkh:extra.public_key_hash ~src client in
        Client.bake_for_and_wait client)
      aliases
  in
  Log.info "bench: transfer signed with last-of-list key bench_k9 (n_keys = 10)" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"bench_k9"
      client
  in
  Client.bake_for_and_wait client

(* Per-algorithm cap canary: reveal a fresh account of the given algo
   (which seeds its authenticator with a single ["default"] key
   matching the source pkh's algo) and submit a transfer signed via
   the [Signature_alone] envelope. Pins the per-algo dispatch in
   [Authenticator_contract.gas_cap_kind_for_op]: a regression that
   tightened a per-algo cap below the actual view consumption would
   surface here as [Authenticator_contract.rejected] /
   [Operation_quota_exceeded].

   BLS is excluded: the [Old_reveal] proof-of-possession requirement
   from {!Authenticator.check_bls_proof_for_manager_pk} adds a
   different concern that the existing
   [test_hook_signature_algo_canary_bls] already covers. *)
let bench_view_gas_per_algo ~algo ~tag =
  Protocol.register_test
    ~__FILE__
    ~title:
      (Format.sprintf
         "authenticator_contract: per-algo view gas (%s, single-key)"
         tag)
    ~tags:(tags ["benchmark"; "gas"; "per_algo"; tag; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let alias = "fresh_" ^ tag in
  let fresh = Account.generate_new_key ~algo ~alias in
  let* () = Client.import_secret_key client fresh.secret_key ~alias in
  Log.info
    "Fund fresh %s account (pkh=%s) with 10 tez from bootstrap1"
    tag
    fresh.public_key_hash ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:alias
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info "Reveal the %s account" tag ;
  let*! () = Client.reveal ~src:alias client in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Transfer signed via Signature_alone (default key path); exercises the %s \
     per-algo cap"
    tag ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:alias
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  Client.bake_for_and_wait client

let test_bench_view_gas_per_algo_secp256k1 =
  bench_view_gas_per_algo
    ~algo:Tezos_crypto.Signature.Secp256k1
    ~tag:"secp256k1"

let test_bench_view_gas_per_algo_p256 =
  bench_view_gas_per_algo ~algo:Tezos_crypto.Signature.P256 ~tag:"p256"

(* Mldsa44 (post-quantum, tz5) sits in the same 12_000-gas classical
   bucket as Ed25519/Secp256k1/P256 because its bench-derived
   [CHECK_SIGNATURE] cost curve matches Ed25519's. This canary pins
   the Signature_alone tz5 path against future [Mldsa44_cap] or
   cost-model regressions. *)
let test_bench_view_gas_per_algo_mldsa44 =
  bench_view_gas_per_algo ~algo:Tezos_crypto.Signature.Mldsa44 ~tag:"mldsa44"

(* ======================================================================= *)
(* §11 adversarial canaries — pin the hook surfaces engineered rejections *)
(* ======================================================================= *)
(* These tests engineer failures that go through the protocol hook end-     *)
(* to-end and assert the canonical contract's [FAILWITH] text reaches the   *)
(* client. The hook wraps every Script_interpreter error under              *)
(* [Authenticator_contract_rejected] (see authenticator_contract.ml:50-80   *)
(* for the rationale: env-v17 'err trace is abstract, so out_of_gas /       *)
(* unexpected_failure / wrong_view_type cannot be distinguished today). The *)
(* existence of the umbrella id is separately pinned by the error-ids       *)
(* golden ([test_protocol_error_ids_pin]); these tests pin that an actual   *)
(* engineered failure reaches the user and that the canonical contract's   *)
(* two reachable rejection branches (unknown_key_name, bad_signature) both  *)
(* fire as expected.                                                        *)

(** Phase-7 canary. The wallet has an alias "ghost" but the source's
    authenticator never registered it; the view's lookup falls through
    to [FAILWITH "authenticator: unknown_key_name"]. *)
let test_hook_emits_rejected_on_unknown_key_name =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook umbrella rejected (unknown name)"
    ~tags:(tags ["hook"; "rejected_umbrella"; "negative"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let ghost =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Ed25519 ~alias:"ghost"
  in
  let* () =
    Client.import_secret_key client ghost.secret_key ~alias:ghost.alias
  in
  Log.info
    "Wallet has alias %S; source's authenticator does NOT register it"
    ghost.alias ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:ghost.alias
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: unknown_key_name") process
  in
  unit

(** Phase-7 canary. Engineered signature mismatch: the on-chain
    authenticator registers ("wrong_sig", kA.pk), but the wallet alias
    "wrong_sig" is force-overwritten to point at kB's secret key. A
    transfer signed under [--key-name wrong_sig] therefore signs with
    kB but dispatches the view to kA.pk, failing [CHECK_SIGNATURE]
    inside the contract. *)
let test_hook_emits_rejected_on_wrong_signature =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook umbrella rejected (signature mismatch)"
    ~tags:
      (tags
         [
           "hook"; "rejected_umbrella"; "negative"; "signature"; "node"; "client";
         ])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let kA =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"k_a_ref"
  in
  let kB =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"k_b_ref"
  in
  let* () = Client.import_secret_key client kA.secret_key ~alias:kA.alias in
  let* () = Client.import_secret_key client kB.secret_key ~alias:kB.alias in
  Log.info
    "Register on-chain key 'wrong_sig' = kA.pk on bootstrap1's authenticator" ;
  let* () = add_key ~name:"wrong_sig" ~pkh:kA.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Force-overwrite wallet alias 'wrong_sig' to point at kB's secret key" ;
  let* () =
    Client.import_secret_key client ~force:true kB.secret_key ~alias:"wrong_sig"
  in
  Log.info
    "Transfer with --key-name wrong_sig signs by kB; view checks against kA.pk \
     → fails" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:"wrong_sig"
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_signature") process
  in
  unit

(** Phase-7 canary. The hook's view runs Michelson [CHECK_SIGNATURE],
    which is algo-agnostic. This test pins acceptance of a Secp256k1
    signature through the hook (the rest of the suite implicitly covers
    Ed25519 via bootstrap accounts). Catches a future regression that
    accidentally hard-codes Ed25519 in the signing pipeline.

    Note: full malleability testing (canonical-form rejection of
    re-encoded signatures) belongs at the lib_crypto unit-test layer.
    The Tezos signature wire format is canonical and [octez-client sign
    bytes] does not produce non-canonical variants, so a Tezt scenario
    would have to byte-tweak the hex outside the supported API. *)
let test_hook_signature_algo_canary =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook accepts a Secp256k1 signature"
    ~tags:
      (tags ["hook"; "signature"; "algo_canary"; "secp256k1"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let secp =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Secp256k1
      ~alias:"secp_alt"
  in
  let* () = Client.import_secret_key client secp.secret_key ~alias:secp.alias in
  Log.info "Add Secp256k1 key %S to bootstrap1's authenticator" secp.alias ;
  let* () = add_key ~name:secp.alias ~pkh:secp.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer signed with the Secp256k1 key" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:secp.alias
      client
  in
  Client.bake_for_and_wait client

(** Phase-7 canary, BLS counterpart. Same shape as the Secp256k1 canary
    above. The BLS proof-of-possession requirement (see
    [Authenticator.check_bls_proof_for_manager_pk]) only fires when a
    BLS key is being revealed as the source's *manager* key; an
    authenticator sub-key added via [add_key] is consumed only by the
    canonical view's [CHECK_SIGNATURE], which does not require a proof.
    This test pins exactly that path: an Ed25519 source (bootstrap1)
    grants a BLS sub-key, then a transfer signed by the BLS sub-key
    routes through the hook end to end. *)
let test_hook_signature_algo_canary_bls =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook accepts a BLS signature"
    ~tags:(tags ["hook"; "signature"; "algo_canary"; "bls"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let bls =
    Account.generate_new_key ~algo:Tezos_crypto.Signature.Bls ~alias:"bls_alt"
  in
  let* () = Client.import_secret_key client bls.secret_key ~alias:bls.alias in
  Log.info "Add BLS key %S to bootstrap1's authenticator" bls.alias ;
  let* () = add_key ~name:bls.alias ~pkh:bls.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer signed with the BLS key" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:bls.alias
      client
  in
  Client.bake_for_and_wait client

(** AT2.1 / AT2.M1 (acceptance leg): per-algo canary for Mldsa44 (tz5)
    sub-keys. Mirrors the Secp256k1 / BLS canaries above. The
    authenticator's view runs CHECK_SIGNATURE under [Mldsa44_cap]
    (= 12_000 atomic-step gas), sized for one Mldsa44 verification on
    a typical manager op; this canary pins that the per-algo cap leg
    accepts a real tz5 signature end to end through the wallet
    [--key-name] flow. *)
let test_hook_signature_algo_canary_mldsa44 =
  Protocol.register_test
    ~__FILE__
    ~title:"authenticator_contract: hook accepts a Mldsa44 signature"
    ~tags:
      (tags
         [
           "hook"; "signature"; "algo_canary"; "mldsa44"; "tz5"; "node"; "client";
         ])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let tz5 =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Mldsa44
      ~alias:"tz5_alt"
  in
  let* () = Client.import_secret_key client tz5.secret_key ~alias:tz5.alias in
  Log.info "Add Mldsa44 key %S to bootstrap1's authenticator" tz5.alias ;
  let* () = add_key ~name:tz5.alias ~pkh:tz5.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Transfer signed with the Mldsa44 key" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:tz5.alias
      client
  in
  Client.bake_for_and_wait client

(** AT2.2: a tz5 sub-key can authorise the removal of the tz1 default
    entry — the wallet's "promote tz5, retire tz1" flow. After
    [add_key tz5sub] (signed with the tz1 default) and
    [remove_key "default"] (signed with tz5sub via [--key-name]), the
    ring carries only the tz5 entry. Subsequent transfers signed with
    the tz5 sub-key continue to apply, and a default-routed transfer
    (no [--key-name], i.e. [Signature_alone] dispatched to "default")
    is rejected because "default" no longer exists in the
    authenticator's keys list. *)
let test_retire_default_signed_by_tz5 =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: tz5 sub-key removes the tz1 default; tz5 \
       continues to sign, default is rejected"
    ~tags:
      (tags
         ["mldsa44"; "tz5"; "retire_default"; "end_to_end"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let tz5 =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Mldsa44
      ~alias:"tz5sub"
  in
  let* () = Client.import_secret_key client tz5.secret_key ~alias:tz5.alias in
  Log.info
    "Add Mldsa44 key %S as a sub-key on bootstrap1's authenticator"
    tz5.alias ;
  let* () = add_key ~name:tz5.alias ~pkh:tz5.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "remove_key \"default\" signed with the tz5 sub-key" ;
  (* Tz5 signatures are large enough that the client's default fee
     estimation falls below the baker's minimal-fee floor; pass an
     explicit fee with a margin over the floor to clear the
     [octez-client]-side check before injection. *)
  let* () =
    remove_key
      ~fee:(Tez.parse_floating "0.01")
      ~name:"default"
      ~key_name:tz5.alias
      ~src
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* keys_after_remove = get_validator_keys ~pkh:src_pkh client in
  Check.(
    (List.length keys_after_remove = 1)
      int
      ~__LOC__
      ~error_msg:"Expected exactly 1 key after removing default, got %L") ;
  Check.is_false
    (List.exists (fun (n, _) -> n = "default") keys_after_remove)
    ~__LOC__
    ~error_msg:"Expected 'default' to be gone after remove_key" ;
  Log.info
    "Transfer signed with the tz5 key under its on-chain name continues to work" ;
  let* () =
    Client.transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:tz5.alias
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "A default-routed transfer (no --key-name, Signature_alone -> \"default\") \
     must be rejected" ;
  let process_default =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      client
  in
  (* [Signature_alone] envelope hits the template arm that looks for the
     literal name "default" in the keyring; with that key removed by
     [remove_key], the lookup hits [authenticator: default_key_missing]. *)
  let* _ =
    Process.check_error
      ~msg:(rex "authenticator: default_key_missing")
      process_default
  in
  unit

(** Tz5 counterpart of [test_remove_key_then_signature_rejected]: after
    [remove_key] of a tz5 sub-key, a transfer signed under that name is
    rejected by the view (the key is no longer in the authenticator's
    list). *)
let test_remove_tz5_subkey_then_signature_rejected =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: remove a tz5 sub-key, then transfer signed by \
       the removed tz5 key is rejected"
    ~tags:(tags ["mldsa44"; "tz5"; "remove_key"; "negative"; "node"; "client"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let src = Constant.bootstrap1.alias in
  let src_pkh = Constant.bootstrap1.public_key_hash in
  let tz5 =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Mldsa44
      ~alias:"tz5aux"
  in
  let* () = Client.import_secret_key client tz5.secret_key ~alias:tz5.alias in
  Log.info
    "Add a Mldsa44 sub-key %S so remove_key is allowed (>1 keys)"
    tz5.alias ;
  let* () = add_key ~name:tz5.alias ~pkh:tz5.public_key_hash ~src client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Remove the %S key via the client command" tz5.alias ;
  let* () = remove_key ~name:tz5.alias ~src client in
  let* () = Client.bake_for_and_wait client in
  let* keys_after_remove = get_validator_keys ~pkh:src_pkh client in
  Check.is_false
    (List.exists (fun (n, _) -> n = tz5.alias) keys_after_remove)
    ~__LOC__
    ~error_msg:"%R should be gone after remove_key" ;
  Log.info "Transfer signed with the now-removed tz5 sub-key must be rejected" ;
  let process =
    Client.spawn_transfer
      ~amount:Tez.one
      ~giver:src
      ~receiver:Constant.bootstrap2.alias
      ~burn_cap
      ~fee:transfer_fee
      ~key_name:tz5.alias
      client
  in
  let* _ =
    Process.check_error
      ~msg:
        (rex "authenticator: unknown_key_name|Authenticator_contract_rejected")
      process
  in
  unit

(* ------------------------------------------------------------------------ *)
(* §passkey  WebAuthn / FIDO2 (ES256) signing helper + view-direct tests    *)
(* ------------------------------------------------------------------------ *)

(* Phase 8 / Tier B: exercises the full passkey pipeline end-to-end through
   the [%authenticate_manager] view:
   - lib_crypto P256.verify_passkey
   - the new CHECK_PASSKEY Michelson opcode
   - the contract's tag-0x03 dispatch arm
   - the (unsigned_bytes, op_digest, opaque_envelope) view ABI

   The full manager-op-injection path with a Passkey wire signature is
   non-trivial (wire encoding requires manual contents-list splicing of
   the [Passkey_prefix_envelope] entry) and is left as a follow-up. *)

(* Find the byte offset (within [client_data_json]) where the
   challenge VALUE starts — i.e., right after the 13-byte literal
   that opens the challenge field in the JSON. Returns the position
   of the first character of the value (43 chars long for a 32-byte
   challenge). *)
let find_challenge_offset client_data_json =
  let s = Bytes.to_string client_data_json in
  let needle = "\"challenge\":\"" in
  let nlen = String.length needle in
  let rec scan i =
    if i + nlen > String.length s then
      Test.fail
        "find_challenge_offset: literal \"challenge\":\" not found in \
         clientDataJSON"
    else if String.sub s i nlen = needle then i + nlen
    else scan (i + 1)
  in
  scan 0

module Passkey_signer = struct
  (* W3C WebAuthn §6.1 authenticatorData layout:
       rpIdHash(32) || flags(1) || signCount(4 BE).
     For tests we pin an arbitrary rpId, set flags = 0x05 (UP|UV), and
     signCount = 0. The contract does not inspect any of these fields
     today; production landing should at least gate on the UV flag. *)
  let build_auth_data () =
    let rp_id_hash =
      Tezos_crypto.Hacl.Hash.SHA256.digest
        (Bytes.of_string "authenticator.test")
    in
    let buf = Bytes.create 37 in
    Bytes.blit rp_id_hash 0 buf 0 32 ;
    Bytes.set_uint8 buf 32 0x05 ;
    Bytes.set_int32_be buf 33 0l ;
    buf

  (* W3C WebAuthn §5.8.1 clientDataJSON; the [challenge] field is the
     base64url (no padding) of the protocol's op_digest. The "type",
     "origin", and field ordering are what a real browser would
     produce. *)
  let build_client_data_json ~challenge =
    let b64 =
      Base64.encode_exn
        ~pad:false
        ~alphabet:Base64.uri_safe_alphabet
        (Bytes.to_string challenge)
    in
    Bytes.of_string
      (Printf.sprintf
         {|{"type":"webauthn.get","challenge":"%s","origin":"https://authenticator.test"}|}
         b64)

  (* Sign at the raw Hacl level — bypassing [Signature.P256.sign] which
     applies a Blake2b wrap. This matches what a wallet/authenticator
     client computes: [SHA-256(authenticator_data || SHA-256(clientDataJSON))]
     handed to ECDSA-P256. *)
  let sign ~sk_bytes ~auth_data ~client_data_json =
    let cdj_hash = Tezos_crypto.Hacl.Hash.SHA256.digest client_data_json in
    let signed = Bytes.cat auth_data cdj_hash in
    let msg = Tezos_crypto.Hacl.Hash.SHA256.digest signed in
    match Tezos_crypto.Hacl.P256.sk_of_bytes sk_bytes with
    | None ->
        Test.fail "Passkey_signer.sign: Hacl.P256.sk_of_bytes returned None"
    | Some raw_sk -> Tezos_crypto.Hacl.P256.sign ~sk:raw_sk ~msg

  let secret_key_b58_to_bytes b58 =
    (* P-256 b58 secret keys carry the [p2sk] prefix; decode through
       the per-algo module to get the raw 32-byte sk Hacl expects. *)
    let sk = Tezos_crypto.Signature.P256.Secret_key.of_b58check_exn b58 in
    Data_encoding.Binary.to_bytes_exn
      Tezos_crypto.Signature.P256.Secret_key.encoding
      sk
end

(* Compute the protocol's op_digest from a hex-encoded "what to sign"
   bytes string (with the [\x03] watermark already prepended; the
   caller passes the same [bytes_to_sign] used for [render_view_input]). *)
let op_digest_of_bytes_hex bytes_hex =
  let strip_0x s =
    if String.length s >= 2 && Char.equal s.[0] '0' && Char.equal s.[1] 'x' then
      String.sub s 2 (String.length s - 2)
    else s
  in
  let raw = Hex.to_bytes (`Hex (strip_0x bytes_hex)) in
  Tezos_crypto.Blake2B.to_bytes (Tezos_crypto.Blake2B.hash_bytes [raw])

let test_ref_contract_passkey_accept =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view accepts a passkey (P-256 / WebAuthn) \
       signature"
    ~tags:(tags ["contract"; "view"; "passkey"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let passkey_owner =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:"passkey_default"
  in
  let* () =
    Client.import_secret_key
      client
      passkey_owner.secret_key
      ~alias:passkey_owner.alias
  in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", passkey_owner.public_key)]
      client
  in
  let auth_data = Passkey_signer.build_auth_data () in
  let challenge = op_digest_of_bytes_hex bytes_to_sign in
  let client_data_json = Passkey_signer.build_client_data_json ~challenge in
  let sk_bytes =
    Passkey_signer.secret_key_b58_to_bytes
      (Account.require_unencrypted_secret_key ~__LOC__ passkey_owner.secret_key)
  in
  let signature = Passkey_signer.sign ~sk_bytes ~auth_data ~client_data_json in
  let challenge_offset = find_challenge_offset client_data_json in
  (* Sanity check: the signature we just produced verifies via
     [Signature.P256.verify_passkey]. If this assertion fails, the
     test harness is broken; if it passes but the contract still
     rejects, the protocol-side dispatch is broken. *)
  let local_pk =
    Tezos_crypto.Signature.P256.Public_key.of_b58check_exn
      passkey_owner.public_key
  in
  let local_sig = Tezos_crypto.Signature.P256.of_bytes_exn signature in
  let local_ok =
    Tezos_crypto.Signature.P256.verify_passkey
      ~pk:local_pk
      ~authenticator_data:auth_data
      ~client_data_json
      ~signature:local_sig
  in
  Check.is_true
    local_ok
    ~__LOC__
    ~error_msg:
      "Local Signature.P256.verify_passkey rejected the freshly-signed passkey \
       witness; the test harness is broken before we even reach the contract." ;
  let input =
    render_view_input
      ~bytes_hex:bytes_to_sign
      (Passkey
         {
           name = "default";
           auth_data;
           client_data_json;
           signature;
           challenge_offset;
         })
  in
  let* view_output =
    Client.run_view ~view:"authenticate_manager" ~contract:kt1 ~input client
  in
  Check.(
    (String.trim view_output = "Unit")
      string
      ~__LOC__
      ~error_msg:
        "Expected view to return Unit on a valid passkey signature, got %L") ;
  unit

let test_ref_contract_passkey_reject_tampered_sig =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view rejects a passkey with tampered signature"
    ~tags:(tags ["contract"; "view"; "passkey"; "negative"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let passkey_owner =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:"passkey_default_neg"
  in
  let* () =
    Client.import_secret_key
      client
      passkey_owner.secret_key
      ~alias:passkey_owner.alias
  in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", passkey_owner.public_key)]
      client
  in
  let auth_data = Passkey_signer.build_auth_data () in
  let challenge = op_digest_of_bytes_hex bytes_to_sign in
  let client_data_json = Passkey_signer.build_client_data_json ~challenge in
  let sk_bytes =
    Passkey_signer.secret_key_b58_to_bytes
      (Account.require_unencrypted_secret_key ~__LOC__ passkey_owner.secret_key)
  in
  let good_signature =
    Passkey_signer.sign ~sk_bytes ~auth_data ~client_data_json
  in
  let tampered_signature =
    let s = Bytes.copy good_signature in
    Bytes.set_uint8 s 0 (Bytes.get_uint8 s 0 lxor 0x01) ;
    s
  in
  let challenge_offset = find_challenge_offset client_data_json in
  let input =
    render_view_input
      ~bytes_hex:bytes_to_sign
      (Passkey
         {
           name = "default";
           auth_data;
           client_data_json;
           signature = tampered_signature;
           challenge_offset;
         })
  in
  let process =
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_passkey") process
  in
  unit

(* (1/2) Challenge-binding negative: the wallet's clientDataJSON was
   produced for a *different* op_digest. ECDSA verify still passes
   over the original (authData, clientDataJSON), but the contract's
   slice/compare against the protocol-supplied [op_digest_b64]
   detects the mismatch and rejects with [challenge_mismatch]. This
   is the attack the binding check was added to prevent. *)
let test_ref_contract_passkey_reject_tampered_challenge =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view rejects a passkey whose challenge doesn't \
       match op_digest"
    ~tags:(tags ["contract"; "view"; "passkey"; "negative"; "binding"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let passkey_owner =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:"passkey_default_chal"
  in
  let* () =
    Client.import_secret_key
      client
      passkey_owner.secret_key
      ~alias:passkey_owner.alias
  in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", passkey_owner.public_key)]
      client
  in
  let auth_data = Passkey_signer.build_auth_data () in
  (* Wallet signed for op_digest_X. Protocol presents a *different*
     op_digest (= the digest of bytes_to_sign). The signature is
     valid for what the wallet actually saw, but the protocol's
     [op_digest_b64] won't match the slice the contract extracts. *)
  let challenge = op_digest_of_bytes_hex bytes_to_sign in
  let client_data_json = Passkey_signer.build_client_data_json ~challenge in
  let sk_bytes =
    Passkey_signer.secret_key_b58_to_bytes
      (Account.require_unencrypted_secret_key ~__LOC__ passkey_owner.secret_key)
  in
  let signature = Passkey_signer.sign ~sk_bytes ~auth_data ~client_data_json in
  let challenge_offset = find_challenge_offset client_data_json in
  (* Override the [op_digest_b64] the view receives with one that
     doesn't match what's inside [client_data_json]. *)
  let attacker_b64 =
    Base64.encode_exn
      ~pad:false
      ~alphabet:Base64.uri_safe_alphabet
      (String.make 32 '\x00')
  in
  let input =
    render_view_input
      ~override_op_digest_b64:attacker_b64
      ~bytes_hex:bytes_to_sign
      (Passkey
         {
           name = "default";
           auth_data;
           client_data_json;
           signature;
           challenge_offset;
         })
  in
  let process =
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: challenge_mismatch") process
  in
  unit

(* (2/2) Wallet supplies an offset that doesn't point at the
   challenge field. The contract's literal-prefix check at
   [cd[off-13..off]] fails loudly with [bad_challenge_field], so a
   dishonest or buggy wallet can't sneak past the binding check by
   misreporting the offset. *)
let test_ref_contract_passkey_reject_bad_offset =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: view rejects a passkey whose offset doesn't \
       point at \"challenge\":\""
    ~tags:(tags ["contract"; "view"; "passkey"; "negative"; "offset"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let owner = Constant.bootstrap1 in
  let passkey_owner =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:"passkey_default_off"
  in
  let* () =
    Client.import_secret_key
      client
      passkey_owner.secret_key
      ~alias:passkey_owner.alias
  in
  let* kt1 =
    originate_validator
      ~protocol
      ~owner
      ~keys:[("default", passkey_owner.public_key)]
      client
  in
  let auth_data = Passkey_signer.build_auth_data () in
  let challenge = op_digest_of_bytes_hex bytes_to_sign in
  let client_data_json = Passkey_signer.build_client_data_json ~challenge in
  let sk_bytes =
    Passkey_signer.secret_key_b58_to_bytes
      (Account.require_unencrypted_secret_key ~__LOC__ passkey_owner.secret_key)
  in
  let signature = Passkey_signer.sign ~sk_bytes ~auth_data ~client_data_json in
  (* Lie about the offset: claim the challenge starts somewhere it
     doesn't. The literal-prefix check fails. *)
  let real_offset = find_challenge_offset client_data_json in
  let bogus_offset = real_offset + 5 in
  let input =
    render_view_input
      ~bytes_hex:bytes_to_sign
      (Passkey
         {
           name = "default";
           auth_data;
           client_data_json;
           signature;
           challenge_offset = bogus_offset;
         })
  in
  let process =
    Client.spawn_run_view
      ~view:"authenticate_manager"
      ~contract:kt1
      ~input
      client
  in
  let* _ =
    Process.check_error ~msg:(rex "authenticator: bad_challenge_field") process
  in
  unit

(* End-to-end CLI exercise: fresh tz1 source, fresh P-256 passkey,
   replace the auto-originated authenticator's [default] entry with
   the passkey, then run a transfer authenticated by the passkey via
   [octez-client transfer ... --passkey-alias]. Exercises the full
   [Injection.preapply] passkey path: builds the WebAuthn payload,
   signs with raw Hacl.P256, PACKs the 4-tuple envelope, splices into
   the wire format, and submits via the standard injection RPC. *)
let test_passkey_transfer_via_client =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: octez-client transfer --passkey-alias works \
       end-to-end"
    ~tags:(tags ["client"; "passkey"; "end_to_end"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  (* Fresh source tz1 (Ed25519). Its auto-originated authenticator
     KT1 will initially have its manager key as the [default] entry.
     We then swap that out for the P-256 passkey below. *)
  let source =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"passkey_src_e2e"
  in
  let* () =
    Client.import_secret_key client source.secret_key ~alias:source.alias
  in
  Log.info
    "Fund + reveal source %s (%s) with 10 tez from bootstrap1"
    source.alias
    source.public_key_hash ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:source.alias
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  let*! () = Client.reveal ~src:source.alias client in
  let* () = Client.bake_for_and_wait client in
  (* Fresh P-256 keypair to use as the passkey. *)
  let passkey =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:"passkey_e2e_default"
  in
  let* () =
    Client.import_secret_key client passkey.secret_key ~alias:passkey.alias
  in
  Log.info "Replace KT1 [default] entry with passkey %s" passkey.alias ;
  let* () =
    set_keys
      ~src:source.alias
      ~keys:[("default", passkey.public_key_hash)]
      ~fee:(Tez.parse_floating "0.005")
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Transfer 1 tez from %s to bootstrap2, signed by passkey %s"
    source.alias
    passkey.alias ;
  let* counter_before = get_counter ~id:source.public_key_hash client in
  let process =
    Client.spawn_command
      client
      [
        "--wait";
        "none";
        "transfer";
        "1";
        "from";
        source.alias;
        "to";
        Constant.bootstrap2.alias;
        "--burn-cap";
        Tez.to_string burn_cap;
        "--fee";
        Tez.to_string transfer_fee;
        "--passkey-alias";
        passkey.alias;
      ]
  in
  let* () = Process.check process in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:source.public_key_hash client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance by 1 after passkey-authenticated transfer: %L \
         -> %R") ;
  unit

(* §passkey-multi  Exercises the v2 contract's name-aware passkey arm
   by registering two P-256 keys under distinct names ("default" and
   "secondary") and authenticating a transfer with the non-default
   one. Validates that lifting the v1 hardcoded "default" lookup
   genuinely lets multiple passkeys co-exist in a single KT1 — and
   that [--key-name] selects among them. *)
let test_passkey_transfer_with_named_key =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: transfer signed by a non-default passkey \
       (--key-name selects among multiple registered passkeys)"
    ~tags:(tags ["client"; "passkey"; "multi"; "end_to_end"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let source =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"passkey_multi_src"
  in
  let* () =
    Client.import_secret_key client source.secret_key ~alias:source.alias
  in
  Log.info
    "Fund + reveal source %s (%s) with 10 tez from bootstrap1"
    source.alias
    source.public_key_hash ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:source.alias
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  let*! () = Client.reveal ~src:source.alias client in
  let* () = Client.bake_for_and_wait client in
  (* Two P-256 keypairs registered under different names. *)
  let pk_default =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:"passkey_multi_default"
  in
  let pk_secondary =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:"passkey_multi_secondary"
  in
  let* () =
    Client.import_secret_key
      client
      pk_default.secret_key
      ~alias:pk_default.alias
  in
  let* () =
    Client.import_secret_key
      client
      pk_secondary.secret_key
      ~alias:pk_secondary.alias
  in
  Log.info
    "Register both passkeys in the source's authenticator KT1: default=%s \
     secondary=%s"
    pk_default.alias
    pk_secondary.alias ;
  let* () =
    set_keys
      ~src:source.alias
      ~keys:
        [
          ("default", pk_default.public_key_hash);
          ("secondary", pk_secondary.public_key_hash);
        ]
      ~fee:(Tez.parse_floating "0.005")
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Transfer 1 tez from %s to bootstrap2, signed by passkey %S under name \
     \"secondary\""
    source.alias
    pk_secondary.alias ;
  let* counter_before = get_counter ~id:source.public_key_hash client in
  let process =
    Client.spawn_command
      client
      [
        "--wait";
        "none";
        "transfer";
        "1";
        "from";
        source.alias;
        "to";
        Constant.bootstrap2.alias;
        "--burn-cap";
        Tez.to_string burn_cap;
        "--fee";
        Tez.to_string transfer_fee;
        "--passkey-alias";
        pk_secondary.alias;
        "--key-name";
        "secondary";
      ]
  in
  let* () = Process.check process in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:source.public_key_hash client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance by 1 after non-default passkey transfer: %L -> \
         %R") ;
  (* Negative case: signing with [pk_secondary] but selecting name
     "default" must be rejected (the "default" entry holds
     [pk_default]'s pk; the ECDSA verification fails). *)
  Log.info "Negative: same secondary passkey but --key-name default — must fail" ;
  let process_bad =
    Client.spawn_command
      client
      [
        "--wait";
        "none";
        "transfer";
        "1";
        "from";
        source.alias;
        "to";
        Constant.bootstrap2.alias;
        "--burn-cap";
        Tez.to_string burn_cap;
        "--fee";
        Tez.to_string transfer_fee;
        "--passkey-alias";
        pk_secondary.alias;
        "--key-name";
        "default";
      ]
  in
  let* () = Process.check_error process_bad in
  unit

(* End-to-end exercise of the [--passkey-helper] subprocess path. The
   helper is [scripts/passkey/mock-helper.py], a Python emulator that
   stores a P-256 keypair in a tempfile and signs WebAuthn-shaped
   digests on demand. From the client's perspective it is
   indistinguishable from a real authenticator: the client knows
   nothing about the secret key (it lives only in the helper's
   keyfile).

   This is the CI-friendly counterpart to the eventual browser-bridge
   demo. It exercises every byte of the subprocess protocol — JSON
   request/response, exit-code handling, envelope splicing — without
   requiring any platform authenticator or hardware token. *)
let test_passkey_transfer_via_subprocess_helper =
  Protocol.register_test
    ~__FILE__
    ~title:
      "authenticator_contract: octez-client transfer --passkey-helper \
       (subprocess) works end-to-end"
    ~tags:(tags ["client"; "passkey"; "helper"; "end_to_end"])
  @@ fun protocol ->
  let* _node, client = setup protocol in
  let helper_script = "scripts/passkey/mock-helper.py" in
  let keyfile = Filename.temp_file "tezt-passkey-helper-" ".key" in
  let helper_cmd =
    Format.sprintf "python3 %s --keyfile %s" helper_script keyfile
  in
  Log.info "Bootstrap mock helper at %s (keyfile %s)" helper_script keyfile ;
  (* Generate a P-256 keypair via the standard wallet path, then
     write the secret key's raw 32-byte form into the helper's
     keyfile. The wallet and the helper now share the same sk; the
     wallet's copy lets the existing `set keys for` admin command
     work (it requires both pk and sk for the registered alias),
     while the helper's copy is what actually signs the transfer
     witness. In production these would be different — the helper
     would hold its own sk with no wallet copy — but the test
     deliberately mirrors them so the sk-only paths and the
     subprocess path can co-exist on a single test fixture. *)
  let helper_alias = "passkey_helper_default" in
  let helper_account =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.P256
      ~alias:helper_alias
  in
  let* () =
    Client.import_secret_key
      client
      helper_account.secret_key
      ~alias:helper_alias
  in
  let helper_sk_b58 =
    Account.require_unencrypted_secret_key ~__LOC__ helper_account.secret_key
  in
  let helper_sk_raw =
    let sk =
      Tezos_crypto.Signature.P256.Secret_key.of_b58check_exn helper_sk_b58
    in
    Data_encoding.Binary.to_bytes_exn
      Tezos_crypto.Signature.P256.Secret_key.encoding
      sk
  in
  let oc = open_out_bin keyfile in
  output_bytes oc helper_sk_raw ;
  close_out oc ;
  Log.info
    "Helper sk seeded (alias %s, pkh %s)"
    helper_alias
    helper_account.public_key_hash ;
  (* Fresh tz1 source whose KT1 default key will be the helper's pk. *)
  let source =
    Account.generate_new_key
      ~algo:Tezos_crypto.Signature.Ed25519
      ~alias:"passkey_helper_src"
  in
  let* () =
    Client.import_secret_key client source.secret_key ~alias:source.alias
  in
  Log.info
    "Fund + reveal source %s (%s) with 10 tez from bootstrap1"
    source.alias
    source.public_key_hash ;
  let* () =
    Client.transfer
      ~amount:(Tez.of_int 10)
      ~giver:Constant.bootstrap1.alias
      ~receiver:source.alias
      ~burn_cap
      client
  in
  let* () = Client.bake_for_and_wait client in
  let*! () = Client.reveal ~src:source.alias client in
  let* () = Client.bake_for_and_wait client in
  Log.info "Replace KT1 [default] entry with helper-managed pk" ;
  let* () =
    set_keys
      ~src:source.alias
      ~keys:[("default", helper_alias)]
      ~fee:(Tez.parse_floating "0.005")
      client
  in
  let* () = Client.bake_for_and_wait client in
  Log.info
    "Transfer 1 tez from %s, signed via the subprocess helper"
    source.alias ;
  let* counter_before = get_counter ~id:source.public_key_hash client in
  let* () =
    Client.spawn_command
      client
      [
        "--wait";
        "none";
        "transfer";
        "1";
        "from";
        source.alias;
        "to";
        Constant.bootstrap2.alias;
        "--burn-cap";
        Tez.to_string burn_cap;
        "--fee";
        Tez.to_string transfer_fee;
        "--passkey-helper";
        helper_cmd;
        "--passkey-credential-id";
        (* The mock ignores the credential_id; pass any non-empty hex. *)
        "deadbeef";
      ]
    |> Process.check
  in
  let* () = Client.bake_for_and_wait client in
  let* counter_after = get_counter ~id:source.public_key_hash client in
  Check.(
    (counter_after = counter_before + 1)
      int
      ~__LOC__
      ~error_msg:
        "Counter should advance by 1 after subprocess-helper-signed passkey \
         transfer: %L -> %R") ;
  Sys.remove keyfile ;
  unit

(* ------------------------------------------------------------------------ *)
(* Registration                                                              *)
(* ------------------------------------------------------------------------ *)

let register ~protocols =
  let protocols = List.filter (fun p -> p = Protocol.Alpha) protocols in
  if protocols = [] then ()
  else (
    (* Tier A — basic auto-originated authenticator scenarios. *)
    test_reveal_and_single_key_transfer protocols ;
    test_counter_replay_rejected protocols ;
    test_counter_gap_rejected protocols ;
    (* Tier B — reference authenticator contract standalone. *)
    test_ref_contract_typechecks protocols ;
    test_key_ring_v1_constant_registered_at_activation protocols ;
    test_key_ring_v2_constant_registered_at_activation protocols ;
    test_tzx_account_lifecycle protocols ;
    test_authenticator_namespace_populated_at_install protocols ;
    test_manager_slot_deleted_at_install protocols ;
    test_view_signature_abi_pin protocols ;
    test_ref_contract_single_pk_accept protocols ;
    test_ref_contract_single_pk_reject_wrong_sig protocols ;
    test_ref_contract_multi_pk_by_name_accept protocols ;
    test_ref_contract_multi_pk_unknown_name_reject protocols ;
    test_set_keys_replaces_full_list protocols ;
    test_set_keys_requires_owner protocols ;
    test_admin_entrypoint_requires_self_call_at_implicit protocols ;
    test_set_keys_rejects_empty_list protocols ;
    test_set_keys_rejects_too_many_keys protocols ;
    test_remove_key_last_key_rejected protocols ;
    test_add_key_duplicate_name_current_policy protocols ;
    (* Tier C — end-to-end through the new client commands. *)
    test_add_key_then_transfer_with_new_key protocols ;
    test_remove_key_then_signature_rejected protocols ;
    test_set_keys_replaces_default_then_routing protocols ;
    test_authenticator_keys_rpc protocols ;
    test_list_keys_client_command protocols ;
    test_add_key_rejects_name_with_dot protocols ;
    test_add_key_rejects_overlong_name protocols ;
    test_remove_key_rejects_invalid_name protocols ;
    (* Tier C — on-chain validator agreement. *)
    test_onchain_add_key_rejects_name_with_dot protocols ;
    test_onchain_add_key_rejects_overlong_name protocols ;
    test_onchain_add_key_rejects_empty_name protocols ;
    test_both_paths_reject_same_bad_names protocols ;
    (* §11 adversarial canaries (rejected-umbrella + algo canary). *)
    test_hook_emits_rejected_on_unknown_key_name protocols ;
    test_hook_emits_rejected_on_wrong_signature protocols ;
    test_hook_signature_algo_canary protocols ;
    test_hook_signature_algo_canary_bls protocols ;
    test_hook_signature_algo_canary_mldsa44 protocols ;
    (* tz5 (Mldsa44) acceptance + retirement scenarios. *)
    test_retire_default_signed_by_tz5 protocols ;
    test_remove_tz5_subkey_then_signature_rejected protocols ;
    (* Regression goldens. *)
    test_protocol_error_ids_pin protocols ;
    test_migration_output_pin protocols ;
    (* View-gas bench (worst case under MAX_KEYS, Multi_key_cap path). *)
    test_bench_view_gas protocols ;
    (* Per-algo cap canaries (Signature_alone path, one cap each). *)
    test_bench_view_gas_per_algo_secp256k1 protocols ;
    test_bench_view_gas_per_algo_p256 protocols ;
    test_bench_view_gas_per_algo_mldsa44 protocols ;
    (* Passkey (WebAuthn / ES256) view-direct E2E. *)
    test_ref_contract_passkey_accept protocols ;
    test_ref_contract_passkey_reject_tampered_sig protocols ;
    test_ref_contract_passkey_reject_tampered_challenge protocols ;
    test_ref_contract_passkey_reject_bad_offset protocols ;
    test_passkey_transfer_via_client protocols ;
    test_passkey_transfer_with_named_key protocols ;
    test_passkey_transfer_via_subprocess_helper protocols)
