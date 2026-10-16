(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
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

include Client_keys.Signature_type

let scheme = "unencrypted"

let aggregate_scheme = "aggregate_unencrypted"

let title = "Built-in signer using raw unencrypted keys."

let description =
  "Please DO NOT USE this signer outside of test environments.\n\
   Valid secret key URIs are of the form\n\
  \ - unencrypted:<key>\n\
   where <key> is the secret key in Base58.\n\
   Valid public key URIs are of the form\n\
  \ - unencrypted:<public_key>\n\
   where <public_key> is the public key in Base58."

(* Cache of reconstructed XMSS secret keys, keyed by their Base58 path.

   Reconstructing an XMSS key from its Base58 representation rebuilds the whole
   Merkle tree, whose cost is proportional to the key's slot range. Without a
   cache this would happen on every operation that loads the key (signing, but
   also [neuterize], nonce derivation, and the baker's startup warm-up), which
   can stall the baker or signer for a long time. Since the Base58 path
   immutably determines the key material, caching the reconstructed key lets
   callers reuse it instead of rebuilding it each time.

   Only XMSS keys go through this cache; other schemes decode cheaply and do not
   touch it. The reconstructed key carries a placeholder signing slot: the real,
   mutable slot is read and validated in [sign] alone (the only slot-consuming
   operation), so that non-signing callers do not need it. *)
let xmss_secret_key_cache : secret_key String.Hashtbl.t =
  String.Hashtbl.create 13

let secret_key sk_uri =
  let open Lwt_result_syntax in
  let path = Uri.path (sk_uri : sk_uri :> Uri.t) in
  if Client_keys.is_xmss_sk_uri sk_uri then (
    match String.Hashtbl.find_opt xmss_secret_key_cache path with
    | Some sk -> return sk
    | None ->
        (* The disk cache turns a restart from a rebuild per key into a
           verified read. On a miss, run the Merkle-tree rebuild on a
           preemptive worker thread so the Lwt event loop keeps making
           progress instead of freezing for the whole reconstruction: the Rust
           FFI releases the OCaml runtime lock during the heavy compute (see
           [run_unlocked] in rust_leanvm). The wallet's own key stays
           authoritative: its two halves are what the cached expansion is
           checked against. *)
        let rebuild () =
          Lwt_preemptive.detach
            (fun () ->
              match Signature.Secret_key.of_b58check path with
              | Ok (Xmss (sk, _placeholder_slot) : Signature.Secret_key.t) ->
                  Ok sk
              | Ok _ -> error_with "Not an XMSS secret key: %s" path
              | Error e -> Error e)
            ()
        in
        let*! sk =
          match Signature.Xmss.Secret_key.parts_of_b58check_opt path with
          | Some (compact, expected_public_key) ->
              Xmss_key_cache.load_xmss
                ~compact
                ~expected_public_key
                ~reconstruct:rebuild
          | None -> rebuild ()
        in
        let*? sk = sk in
        (* The slot is a placeholder here exactly as it is on the decode path:
           the real, mutable one is read and validated in [sign] alone. *)
        let sk = (Xmss (sk, 0l) : Signature.Secret_key.t) in
        String.Hashtbl.replace xmss_secret_key_cache path sk ;
        return sk)
  else
    let*? sk = Signature.Secret_key.of_b58check path in
    return sk

let make_sk sk =
  Client_keys.make_sk_uri
    (Uri.make ~scheme ~path:(Signature.Secret_key.to_b58check sk) ())

let make_sapling_key sk =
  let path =
    Tezos_crypto.Base58.simple_encode
      Tezos_sapling.Core.Wallet.Spending_key.b58check_encoding
      sk
  in
  Client_keys.make_sapling_uri (Uri.make ~scheme ~path ())

let public_key pk_uri =
  Lwt.return
    (Signature.Public_key.of_b58check (Uri.path (pk_uri : pk_uri :> Uri.t)))

let make_pk pk =
  Client_keys.make_pk_uri
    (Uri.make ~scheme ~path:(Signature.Public_key.to_b58check pk) ())

let neuterize sk_uri =
  let open Lwt_result_syntax in
  let* sk = secret_key sk_uri in
  let*? v = make_pk (Signature.Secret_key.to_public_key sk) in
  return v

let public_key_hash pk_uri =
  let open Lwt_result_syntax in
  let* pk = public_key pk_uri in
  return (Signature.Public_key.hash pk, Some pk)

let import_secret_key ~io:_ = public_key_hash

let list_known_keys path = Client_keys.list_known_keys path

let sign ?version ?watermark sk_uri buf =
  let open Lwt_result_syntax in
  let* sk = secret_key sk_uri in
  (* [secret_key] returns XMSS keys with a placeholder slot; signing is the only
     slot-consuming operation, so read and validate the real slot here. *)
  let* sk =
    match (sk : secret_key) with
    | Xmss (xmsk, _) ->
        let* slot =
          Client_keys.xmss_signing_slot (sk_uri : sk_uri :> Uri.t) xmsk
        in
        return (Xmss (xmsk, slot) : secret_key)
    | other -> return other
  in
  match version with
  | Some Tezos_crypto.Signature.Version_0 -> (
      match Tezos_crypto.Signature.V0.Of_V_latest.secret_key sk with
      | Some sk ->
          let s = Tezos_crypto.Signature.V0.sign ?watermark sk buf in
          return (Signature.V_latest.Of_V0.signature s)
      | None ->
          Error_monad.failwith
            "Failed to handle secret key in Signature version 0")
  | Some Version_1 -> (
      match Tezos_crypto.Signature.V1.Of_V_latest.secret_key sk with
      | Some sk ->
          let s = Tezos_crypto.Signature.V1.sign ?watermark sk buf in
          return (Signature.V_latest.Of_V1.signature s)
      | None ->
          Error_monad.failwith
            "Failed to handle secret key in Signature version 1")
  | Some Version_2 -> (
      match Tezos_crypto.Signature.V2.Of_V_latest.secret_key sk with
      | Some sk ->
          let s = Tezos_crypto.Signature.V2.sign ?watermark sk buf in
          return (Signature.V_latest.Of_V2.signature s)
      | None ->
          Error_monad.failwith
            "Failed to handle secret key in Signature version 2")
  | Some Version_3 -> (
      match Tezos_crypto.Signature.V3.Of_V_latest.secret_key sk with
      | Some sk ->
          let s = Tezos_crypto.Signature.V3.sign ?watermark sk buf in
          return (Signature.Of_V3.signature s)
      | None ->
          Error_monad.failwith
            "Failed to handle secret key in Signature version 3")
  | Some Version_4 | None -> (
      (* XMSS signing can fail in the prover; keep it inside the error monad
         rather than letting [sign] raise out of the backend. *)
      match Tezos_crypto.Signature.V_latest.sign_result ?watermark sk buf with
      | Ok signature -> return signature
      | Error err -> Error_monad.failwith "Signing failed: %s" err)

let deterministic_nonce sk_uri buf =
  let open Lwt_result_syntax in
  let* sk = secret_key sk_uri in
  return (Signature.deterministic_nonce sk buf)

let deterministic_nonce_hash sk_uri buf =
  let open Lwt_result_syntax in
  let* sk = secret_key sk_uri in
  return (Signature.deterministic_nonce_hash sk buf)

let supports_deterministic_nonces _ = Lwt_result_syntax.return_true

let bls_prove_possession ?override_pk sk_uri =
  let open Lwt_result_syntax in
  let* sk = secret_key sk_uri in
  match sk with
  | Bls sk ->
      return
      @@ Signature.Bls.of_bytes_exn
           (Signature.Bls.pop_prove ?msg:override_pk sk)
  | _ ->
      Error_monad.failwith
        "Proof of possession can only be requested for BLS keys."
