[@@@warning "-32-34"]

let register_response =
  {|{
  "id": "J_5i7qOBDYD199mPVecwb-ProtSJpC1q8OY",
  "rawId": "J_5i7qOBDYD199mPVecwb-ProtSJpC1q8OY",
  "response": {
    "attestationObject": "o2NmbXRkbm9uZWdhdHRTdG10oGhhdXRoRGF0YViedKbqkhPJnC90siSSsyDPQCYqlMGpUKA5fyklC2CEHvBdAAAAALraVWanqkAfvZZFYZpVEg0AGif-Yu6jgQ2A9ffZj1XnMG_j66LUiaQtavDmpQECAyYgASFYIKDc5uUTxlo73LprkTcwkCgGdZsdtu_WkQ92tF0BmBROIlggVlSedlIrFI9e8_i8Pu1k9BvlakgablPbzuE9tW9UagY",
    "clientDataJSON": "eyJ0eXBlIjoid2ViYXV0aG4uY3JlYXRlIiwiY2hhbGxlbmdlIjoiVWMtMmtJVGswWVl3MWNsRDBBX2E1dEVOb0xqQkxqdWhXX2FkSndQYnFrMWhHMl9xVzN1UW1MZDhXQjFnVnp5dlA0UFRJRkVYYk9KU0xNSTNXSXlLRFEiLCJvcmlnaW4iOiJodHRwczovL3dlYmF1dGhuLmlvIiwiY3Jvc3NPcmlnaW4iOmZhbHNlfQ",
    "transports": [
      "internal",
      "hybrid"
    ],
    "publicKeyAlgorithm": -7
  },
  "type": "public-key",
  "clientExtensionResults": {
    "credProps": {
      "rk": true
    }
  },
  "authenticatorAttachment": "platform"
}|}

let authentication_response =
  {|{
  "id": "J_5i7qOBDYD199mPVecwb-ProtSJpC1q8OY",
  "rawId": "J_5i7qOBDYD199mPVecwb-ProtSJpC1q8OY",
  "response": {
    "authenticatorData": "dKbqkhPJnC90siSSsyDPQCYqlMGpUKA5fyklC2CEHvAdAAAAAA",
    "clientDataJSON": "eyJ0eXBlIjoid2ViYXV0aG4uZ2V0IiwiY2hhbGxlbmdlIjoiUzZIVHZCbFRMRDFvUy1UaWpMNnlwbkRfVXlybzFhTldtc0hDUjFxUEdkMHlDME1SaG9NZW53cW9WY2NweUtaZmgtcWNkUE9rTEJVZUNhYmx4QldBOWciLCJvcmlnaW4iOiJodHRwczovL3dlYmF1dGhuLmlvIiwiY3Jvc3NPcmlnaW4iOmZhbHNlfQ",
    "signature": "MEYCIQC_kMT7C9kWWyq64hVsp0qm3HlsPBkL-rWZEUUjz_hm_wIhAIcAOWCugfJXE29LrxQUBxYnWGL1KBgg6BIMJlasBmFm",
    "userHandle": "d2ViYXV0aG5pby10ZXN0"
  },
  "type": "public-key",
  "clientExtensionResults": {},
  "authenticatorAttachment": "platform"
}|}

let reg_response =
  {|{
    "attestationObject": "o2NmbXRkbm9uZWdhdHRTdG10oGhhdXRoRGF0YViedKbqkhPJnC90siSSsyDPQCYqlMGpUKA5fyklC2CEHvBdAAAAALraVWanqkAfvZZFYZpVEg0AGif-Yu6jgQ2A9ffZj1XnMG_j66LUiaQtavDmpQECAyYgASFYIKDc5uUTxlo73LprkTcwkCgGdZsdtu_WkQ92tF0BmBROIlggVlSedlIrFI9e8_i8Pu1k9BvlakgablPbzuE9tW9UagY",
    "clientDataJSON": "eyJ0eXBlIjoid2ViYXV0aG4uY3JlYXRlIiwiY2hhbGxlbmdlIjoiVWMtMmtJVGswWVl3MWNsRDBBX2E1dEVOb0xqQkxqdWhXX2FkSndQYnFrMWhHMl9xVzN1UW1MZDhXQjFnVnp5dlA0UFRJRkVYYk9KU0xNSTNXSXlLRFEiLCJvcmlnaW4iOiJodHRwczovL3dlYmF1dGhuLmlvIiwiY3Jvc3NPcmlnaW4iOmZhbHNlfQ"
  }|}

let attestationObject =
  "o2NmbXRkbm9uZWdhdHRTdG10oGhhdXRoRGF0YViedKbqkhPJnC90siSSsyDPQCYqlMGpUKA5fyklC2CEHvBdAAAAALraVWanqkAfvZZFYZpVEg0AGif-Yu6jgQ2A9ffZj1XnMG_j66LUiaQtavDmpQECAyYgASFYIKDc5uUTxlo73LprkTcwkCgGdZsdtu_WkQ92tF0BmBROIlggVlSedlIrFI9e8_i8Pu1k9BvlakgablPbzuE9tW9UagY"

let clientDataJson =
  "eyJ0eXBlIjoid2ViYXV0aG4uZ2V0IiwiY2hhbGxlbmdlIjoiUzZIVHZCbFRMRDFvUy1UaWpMNnlwbkRfVXlybzFhTldtc0hDUjFxUEdkMHlDME1SaG9NZW53cW9WY2NweUtaZmgtcWNkUE9rTEJVZUNhYmx4QldBOWciLCJvcmlnaW4iOiJodHRwczovL3dlYmF1dGhuLmlvIiwiY3Jvc3NPcmlnaW4iOmZhbHNlfQ"

let authenticatorData = "dKbqkhPJnC90siSSsyDPQCYqlMGpUKA5fyklC2CEHvAdAAAAAA"

(* ASN.1 DER structure for Ecdsa-Sig-Value *)
let ecdsa_sig =
  let open Asn.S in
  sequence2
    (required ~label:"r" unsigned_integer)
    (required ~label:"s" unsigned_integer)

let decode_signature (b64url_sig : string) : (string * string, string) result =
  (* Decode Base64URL string to raw bytes *)
  match
    Base64.decode ~pad:false ~alphabet:Base64.uri_safe_alphabet b64url_sig
  with
  | Error (`Msg msg) -> Error ("Base64 decode failed: " ^ msg)
  | Ok der_string -> (
      (* Decode ASN.1 DER structure *)
      match Asn.decode (Asn.codec Asn.der ecdsa_sig) der_string with
      | Ok ((r, s), _) -> Ok (r, s)
      | Error _ -> failwith "Asn.decode")

let decode_b64 ~loc b64 =
  match Base64.decode ~pad:false ~alphabet:Base64.uri_safe_alphabet b64 with
  | Ok data -> data
  | Error (`Msg msg) ->
      failwith (Format.sprintf "%s@.decode_b64 failed: %s" loc msg)

let nth_bit ~byte ~n = byte land (1 lsl n) <> 0

type auth_data = {
  rp_id_hash : string;
  user_present : bool;
  user_verified : bool;
  sign_count : Int32.t;
  attested_credential_data :
    (string * string * Tezos_crypto.Signature.P256.Public_key.t) option;
      (* extension decoding not implemented yet *)
}

module Cbor = struct
  let as_int (cbor : CBOR.Simple.t) =
    match cbor with `Int i -> i | _ -> failwith "Unexpected CBOR"

  let as_map (cbor : CBOR.Simple.t) =
    match cbor with `Map m -> m | _ -> failwith "Unexpected CBOR"

  let as_bytes (cbor : CBOR.Simple.t) =
    match cbor with `Bytes b -> b | _ -> failwith "Unexpected CBOR"
end

let pk_of_cbor (cbor : CBOR.Simple.t) =
  let open Cbor in
  let map = as_map cbor in
  let kty = Stdlib.List.assoc (`Int 1) map |> as_int in
  let alg = Stdlib.List.assoc (`Int 3) map |> as_int in
  assert (kty = 2) ;
  assert (alg = -7) ;
  let x = Stdlib.List.assoc (`Int (-2)) map |> as_bytes in
  let y = Stdlib.List.assoc (`Int (-3)) map |> as_bytes in
  let bytes = String.concat "" ["\004"; x; y] |> Bytes.of_string in
  match
    Tezos_crypto.Signature.P256.Public_key.of_bytes_without_validation bytes
  with
  | Some pk -> pk
  | None -> failwith "signature decoding error"

(* https://www.w3.org/TR/webauthn-2/#attested-credential-data *)
let parse_attested_credential_data bytes =
  let agguid = String.sub bytes 0 16 in
  let credential_id_length = String.get_uint16_be bytes 16 in
  let rest = String.sub bytes 18 (String.length bytes - 18) in
  let credential_id = String.sub rest 0 credential_id_length in
  let _credential_public_key = String.sub rest 0 credential_id_length in
  let _remaining_bytes =
    String.sub
      rest
      credential_id_length
      (String.length rest - credential_id_length)
  in
  let credential_public_key, remaining_bytes =
    let offset = 18 + credential_id_length in
    let bytes = String.sub bytes offset (String.length bytes - offset) in
    let cbor, remaining_bytes = CBOR.Simple.decode_partial bytes in
    (pk_of_cbor cbor, remaining_bytes)
  in
  (Some (agguid, credential_id, credential_public_key), remaining_bytes)

(* https://www.w3.org/TR/webauthn-2/#authenticator-data *)
let parse_authenticator_data bytes =
  let rp_id_hash = String.sub bytes 0 32 in
  let flags = String.get_uint8 bytes 32 in
  let sign_count = String.get_int32_be bytes 33 in
  (* Flags decoding *)
  let user_present = nth_bit ~byte:flags ~n:0 in
  let user_verified = nth_bit ~byte:flags ~n:2 in
  let attested_credential_data_included = nth_bit ~byte:flags ~n:6 in
  (* Optional data parsing *)
  let attested_credential_data, _ =
    let remaining_bytes = String.sub bytes 37 (String.length bytes - 37) in
    if attested_credential_data_included then
      parse_attested_credential_data remaining_bytes
    else (None, remaining_bytes)
  in
  {
    rp_id_hash;
    user_present;
    user_verified;
    sign_count;
    attested_credential_data;
    (* extension decoding not implemented yet *)
  }

(* https://www.w3.org/TR/webauthn-2/#attestation-object *)
let parse_attestation_object bytes =
  let cbor : CBOR.Simple.t = CBOR.Simple.decode bytes in
  let open Cbor in
  let map = as_map cbor in
  let authenticator_data =
    let bytes =
      List.assoc ~equal:( = ) (`Text "authData") map
      |> WithExceptions.Option.get ~loc:__LOC__
      |> as_bytes
    in
    parse_authenticator_data bytes
  in
  (* fmt and attStmt parsing are not yet implemented *)
  authenticator_data

let () =
  let attestationObject =
    match
      Base64.decode
        ~pad:false
        ~alphabet:Base64.uri_safe_alphabet
        attestationObject
    with
    | Ok data -> data
    | Error (`Msg msg) -> failwith ("Failed to decode attestationObject: " ^ msg)
  in
  let auth_data = parse_attestation_object attestationObject in
  let pk =
    match auth_data.attested_credential_data with
    | Some (_, _, pk) -> pk
    | None -> failwith "No attested credential data found."
  in
  let b64_signature =
    "MEYCIQC_kMT7C9kWWyq64hVsp0qm3HlsPBkL-rWZEUUjz_hm_wIhAIcAOWCugfJXE29LrxQUBxYnWGL1KBgg6BIMJlasBmFm"
  in
  let r, s =
    match decode_signature b64_signature with
    | Ok (r, s) -> (r, s)
    | Error err -> failwith err
  in
  let tezos_signature = Tezos_crypto.Signature.P256.of_string_exn (r ^ s) in
  let authenticator_data =
    let b64 = "dKbqkhPJnC90siSSsyDPQCYqlMGpUKA5fyklC2CEHvAdAAAAAA" in
    decode_b64 ~loc:__LOC__ b64
  in
  let client_data_json =
    let b64 =
      "eyJ0eXBlIjoid2ViYXV0aG4uZ2V0IiwiY2hhbGxlbmdlIjoiUzZIVHZCbFRMRDFvUy1UaWpMNnlwbkRfVXlybzFhTldtc0hDUjFxUEdkMHlDME1SaG9NZW53cW9WY2NweUtaZmgtcWNkUE9rTEJVZUNhYmx4QldBOWciLCJvcmlnaW4iOiJodHRwczovL3dlYmF1dGhuLmlvIiwiY3Jvc3NPcmlnaW4iOmZhbHNlfQ"
    in
    decode_b64 ~loc:__LOC__ b64
  in
  let client_data_hash =
    Digestif.SHA256.(to_raw_string (digest_string client_data_json))
  in
  let sig_data = authenticator_data ^ client_data_hash in
  let () =
    let message = Bytes.of_string sig_data in
    let check_sig =
      Tezos_crypto.Signature.P256.check pk tezos_signature message
    in
    (* let check_sig = Hacl_star.Hacl.P256.SHA2_256.verify *)
    if check_sig then Format.printf "signature check success@."
    else Format.printf "signature check failed@."
  in
  ()
