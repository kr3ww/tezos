(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs, <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Crypto
    Invocation:   dune exec src/lib_crypto/test/main.exe
    Subject:      [Signature.P256.verify_passkey] — WebAuthn / FIDO2 ES256 verification.

    Pins the contract that:
    - a freshly generated P-256 keypair signing the canonical
      WebAuthn message (authenticator_data || SHA-256(client_data_json))
      verifies successfully via [verify_passkey];
    - flipping a bit in the [client_data_json] makes verification fail.

    These are minimum-viable PoC vectors. Production landing should
    extend with at least the W3C WebAuthn Appendix A reference vectors
    and a FIDO2 conformance subset. *)

(* Hand-built deterministic WebAuthn material:
   - authenticator_data = rpIdHash(32) || flags(1) || signCount(4 BE)
     For tests: rpIdHash = SHA256("authenticator.test"), flags = 0x05
     (UP|UV), signCount = 0.
   - client_data_json = a fixed JSON document with a constant
     "challenge" — the test does not exercise the challenge-binding
     check (which is a separate Michelson concern); only the ECDSA
     verification semantics. *)
let rp_id_hash = Hacl.Hash.SHA256.digest (Bytes.of_string "authenticator.test")

let auth_data =
  let buf = Bytes.create 37 in
  Bytes.blit rp_id_hash 0 buf 0 32 ;
  Bytes.set_uint8 buf 32 0x05 ;
  Bytes.set_int32_be buf 33 0l ;
  buf

let client_data_json =
  Bytes.of_string
    {|{"type":"webauthn.get","challenge":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","origin":"https://authenticator.test"}|}

(* Build the digest [verify_passkey] is expected to verify against. *)
let webauthn_digest () =
  let cdj_hash = Hacl.Hash.SHA256.digest client_data_json in
  let signed = Bytes.cat auth_data cdj_hash in
  Hacl.Hash.SHA256.digest signed

(* Sign at the raw Hacl level — bypassing [Signature.P256.sign] which
   Blake2b-wraps. This mirrors what a real wallet would do client-side:
   it computes the WebAuthn digest itself and asks the curve to sign it.

   The lib_crypto [Secret_key.t] is abstract from outside the module,
   so we round-trip through bytes to reach the raw Hacl GADT. *)
let raw_sign sk msg : Signature.P256.t =
  let sk_bytes =
    Data_encoding.Binary.to_bytes_exn Signature.P256.Secret_key.encoding sk
  in
  match Hacl.P256.sk_of_bytes sk_bytes with
  | None -> Alcotest.fail "Hacl.P256.sk_of_bytes returned None"
  | Some raw_sk ->
      let sig_bytes = Hacl.P256.sign ~sk:raw_sk ~msg in
      Signature.P256.of_bytes_exn sig_bytes

let with_fresh_keypair f =
  let _pkh, pk, sk = Signature.P256.generate_key () in
  f ~pk ~sk

(** verify_passkey accepts a signature produced by the same key over the
    canonical WebAuthn-shaped digest. *)
let test_verify_passkey_accepts_good_signature () =
  with_fresh_keypair @@ fun ~pk ~sk ->
  let digest = webauthn_digest () in
  let signature = raw_sign sk digest in
  let result =
    Signature.P256.verify_passkey
      ~pk
      ~authenticator_data:auth_data
      ~client_data_json
      ~signature
  in
  Alcotest.(check bool) "verify_passkey accepts a valid signature" true result

(** verify_passkey rejects when the client_data_json is altered after
    signing — the SHA-256(client_data_json) component changes, so the
    final digest the curve checks against no longer matches. *)
let test_verify_passkey_rejects_tampered_client_data () =
  with_fresh_keypair @@ fun ~pk ~sk ->
  let digest = webauthn_digest () in
  let signature = raw_sign sk digest in
  let tampered =
    let s = Bytes.of_string (Bytes.to_string client_data_json) in
    let i = Bytes.length s / 2 in
    Bytes.set_uint8 s i (Bytes.get_uint8 s i lxor 0x01) ;
    s
  in
  let result =
    Signature.P256.verify_passkey
      ~pk
      ~authenticator_data:auth_data
      ~client_data_json:tampered
      ~signature
  in
  Alcotest.(check bool)
    "verify_passkey rejects when client_data_json was tampered"
    false
    result

(** verify_passkey rejects when the signature itself is tampered. *)
let test_verify_passkey_rejects_tampered_signature () =
  with_fresh_keypair @@ fun ~pk ~sk ->
  let digest = webauthn_digest () in
  let signature = raw_sign sk digest in
  let tampered =
    let s = Bytes.copy (Signature.P256.to_bytes signature) in
    Bytes.set_uint8 s 0 (Bytes.get_uint8 s 0 lxor 0x01) ;
    Signature.P256.of_bytes_exn s
  in
  let result =
    Signature.P256.verify_passkey
      ~pk
      ~authenticator_data:auth_data
      ~client_data_json
      ~signature:tampered
  in
  Alcotest.(check bool)
    "verify_passkey rejects when signature was tampered"
    false
    result

let tests =
  [
    ( "p256-passkey",
      [
        ( "accepts good signature",
          `Quick,
          test_verify_passkey_accepts_good_signature );
        ( "rejects tampered client_data_json",
          `Quick,
          test_verify_passkey_rejects_tampered_client_data );
        ( "rejects tampered signature",
          `Quick,
          test_verify_passkey_rejects_tampered_signature );
      ] );
  ]
