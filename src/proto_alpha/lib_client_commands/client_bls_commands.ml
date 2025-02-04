(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

open Tezos_clic

let group = {name = "bls"; title = "BLS utility Commands"}

let commands () =
  let open Lwt_result_syntax in
  [
    command
      ~group
      ~desc:"Aggregate BLS public keys"
      no_options
      (prefixes ["aggregate"; "bls"; "public"; "keys"]
      @@ seq_of_param
      @@ param
           ~name:"bls public key"
           ~desc:"B58 encoded BLS public key"
           (parameter (fun _ s ->
                let open Lwt_result_syntax in
                let*? pk = Signature.Bls.Public_key.of_b58check s in
                return pk)))
      (fun () pkeys (cctxt : #Protocol_client_context.full) ->
        let aggregated_pk = Bls12_381_signature.MinPk.aggregate_pks pkeys in
        match aggregated_pk with
        | Some aggregated_pk ->
            let*! () =
              cctxt#message
                "%s"
                (Signature.Public_key.to_b58check @@ Signature.Bls aggregated_pk)
            in
            return_unit
        | None -> cctxt#error "Failed to aggregate the public keys");
    command
      ~group
      ~desc:"Aggregate BLS signatures"
      no_options
      (prefixes ["aggregate"; "bls"; "signatures"]
      @@ seq_of_param
      @@ param
           ~name:"bls signature"
           ~desc:"B58 encoded BLS signature"
           (parameter (fun _ s ->
                let open Lwt_result_syntax in
                let*? sig_ = Signature.Bls.of_b58check s in
                return sig_)))
      (fun () sigs (cctxt : #Protocol_client_context.full) ->
        let aggregated_signature =
          Bls12_381_signature.MinPk.aggregate_signature_opt sigs
        in
        match aggregated_signature with
        | Some aggregated_signature ->
            let*! () =
              cctxt#message
                "%s"
                (Signature.to_b58check @@ Signature.Bls aggregated_signature)
            in
            return_unit
        | None -> cctxt#error "Failed to aggregate the signatures");
  ]
