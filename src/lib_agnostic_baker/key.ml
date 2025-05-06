(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Id = struct
  type t = Signature.Public_key_hash.t

  let to_pkh pkh = pkh

  let compare = Signature.Public_key_hash.compare

  let encoding = Signature.Public_key_hash.encoding

  let pp = Signature.Public_key_hash.pp

  module Table = Signature.Public_key_hash.Table
end

(** A consensus key (aka, a validator) is identified by its alias name, its
    public key, its public key hash, and its secret key. *)
type t = {
  alias : string option;
  id : Id.t;
  public_key : Signature.Public_key.t;
  secret_key_uri : Tezos_client_base.Client_keys.sk_uri;
}

let make ~alias ~public_key ~public_key_hash ~secret_key_uri =
  {alias; public_key; id = public_key_hash; secret_key_uri}

let encoding =
  let open Data_encoding in
  conv
    (fun {alias; public_key; id; secret_key_uri} ->
      (alias, public_key, id, Uri.to_string (secret_key_uri :> Uri.t)))
    (fun (alias, public_key, id, secret_key_uri) ->
      {
        alias;
        public_key;
        id;
        secret_key_uri =
          (match
             Tezos_client_base.Client_keys.make_sk_uri
               (Uri.of_string secret_key_uri)
           with
          | Ok sk -> sk
          | Error e -> Format.kasprintf Stdlib.failwith "%a" pp_print_trace e);
      })
    (obj4
       (req "alias" (option string))
       (req "public_key" Signature.Public_key.encoding)
       (req "public_key_hash" Signature.Public_key_hash.encoding)
       (req "secret_key_uri" string))

let consensus_key_without_sk_encoding__cannot_decode =
  let open Data_encoding in
  conv
    (fun {alias; public_key; id; _} -> (alias, public_key, id))
    (fun (_alias, _public_key, _id) -> Stdlib.failwith "Unexpected secret key")
    (obj3
       (req "alias" (option string))
       (req "public_key" Signature.Public_key.encoding)
       (req "public_key_hash" Signature.Public_key_hash.encoding))

let pp fmt {alias; id; _} =
  match alias with
  | None -> Format.fprintf fmt "%a" Signature.Public_key_hash.pp id
  | Some alias ->
      Format.fprintf fmt "%s (%a)" alias Signature.Public_key_hash.pp id
