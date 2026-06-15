(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Authenticator-contract PoC — For_auth wire-format encoding
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/pbt/main.exe \
                  -- --file test_authenticator_encoding.ml
    Subject:      Round-trip property on the [For_auth] envelope built by
                  [Authenticator.encode_sig_multiple_pks] and consumed by
                  [Authenticator.decode_sig_multiple_pks]. Pinned by test
                  plan §12 [prop_encoding_roundtrip] in
                  session-notes/authenticator-contract-test-plan.md.
*)

open Protocol
open QCheck2

(* ------------------------------------------------------------------------ *)
(* Generators                                                                *)
(* ------------------------------------------------------------------------ *)

(** A small fixed pool of signatures, one per supported algo. The wire
    format treats the signature opaquely (only [Signature.to_b58check]
    and [of_b58check] matter), so a small pool is sufficient sample
    diversity. Including each algo confirms b58check encoding does not
    contain the [.] separator for any of them. *)
let signature_pool : Signature.t list =
  let payload = Bytes.of_string "round-trip-test-payload" in
  let sign_with algo =
    let _pkh, _pk, sk = Signature.generate_key ~algo () in
    Signature.sign sk payload
  in
  [sign_with Ed25519; sign_with Secp256k1; sign_with P256; sign_with Bls]

let gen_signature : Signature.t Gen.t = Gen.oneofl signature_pool

(** Names without the [.] separator. The encoder/decoder treat the name
    opaquely, so the property holds across any byte set as long as it
    excludes [.]. We sample alphanumerics + underscore — the realistic
    use case under the on-chain allowlist — with lengths up to 64 bytes
    to comfortably cover MAX_KEY_NAME_BYTES = 31 plus a stress margin. *)
let gen_separator_free_name : string Gen.t =
  let open Gen in
  let alphabet =
    map
      char_of_int
      (oneof
         [
           int_range (Char.code 'A') (Char.code 'Z');
           int_range (Char.code 'a') (Char.code 'z');
           int_range (Char.code '0') (Char.code '9');
           return (Char.code '_');
         ])
  in
  string_size ~gen:alphabet (int_range 1 64)

(* ------------------------------------------------------------------------ *)
(* Properties                                                                *)
(* ------------------------------------------------------------------------ *)

(** Round-trip identity: [decode (encode (name, sig)) = Ok (name, sig)]
    whenever [name] does not contain the [.] separator. *)
let prop_encode_decode_roundtrip =
  QCheck_alcotest.to_alcotest
  @@ Test.make
       ~name:"For_auth encode/decode round-trip"
       ~count:500
       Gen.(pair gen_separator_free_name gen_signature)
       (fun (name, si) ->
         let s = Authenticator.encode_sig_multiple_pks ~key_name:name si in
         match Authenticator.decode_sig_multiple_pks s with
         | Ok (name', si') -> String.equal name name' && Signature.equal si si'
         | Error _ -> false)

(** Adversarial branch: when the encoded [name] itself contains the [.]
    separator, the decoder splits into four-or-more fragments and falls
    through to the failure case. Pins that the format is strict (fails
    closed) rather than greedy. *)
let prop_decode_rejects_separator_in_name =
  QCheck_alcotest.to_alcotest
  @@ Test.make
       ~name:"For_auth decoder rejects '.' in name"
       ~count:200
       Gen.(
         triple gen_separator_free_name gen_separator_free_name gen_signature)
       (fun (a, b, si) ->
         let bad_name = Format.sprintf "%s.%s" a b in
         let s = Authenticator.encode_sig_multiple_pks ~key_name:bad_name si in
         match Authenticator.decode_sig_multiple_pks s with
         | Error _ -> true
         | Ok _ -> false)

(* ------------------------------------------------------------------------ *)
(* Runner                                                                    *)
(* ------------------------------------------------------------------------ *)

let tests =
  [
    ( "For_auth wire-format",
      [prop_encode_decode_roundtrip; prop_decode_rejects_separator_in_name] );
  ]

let () =
  Alcotest.run
    ~__FILE__
    (Protocol.name ^ ": authenticator wire-format encoding")
    tests
