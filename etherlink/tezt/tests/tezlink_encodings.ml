(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024-2025 Functori <contact@functori.com>                   *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Tezlink kernel encodings unit tests data generation
   Requirement:  make -f etherlink.mk build
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file tezlink_encodings.ml
*)

let encoding_data_directory =
  "etherlink/kernel_latest/tezos/src/encoding_test_data"

let generate_test_data ~directory ~json_description ~encoding =
  let json =
    JSON.parse_file
      (sf "%s/%s/%s" encoding_data_directory directory json_description)
  in
  let* data =
    Codec.encode
      ~name:(sf "%s.%s" Tezlink_protocol.tezlink_encoding_codec_prefix encoding)
      (JSON.unannotate json)
  in
  let name =
    json_description |> Filename.chop_extension |> String.uppercase_ascii
  in
  return
  @@ Format.asprintf
       "    pub const %s : &'static str =\n        \"%s\";"
       name
       data

let generate_receipt_encoding_test_data () =
  let title = "generate encodings for unit tests" in
  let generated_file =
    "etherlink/kernel_latest/tezos/src/encoding_receipt_test_data.rs"
  in
  Encoding_regression.register_generating_test
    ~__FILE__
    ~title
    ~tags:["generate"]
    ~uses:[Constant.octez_codec]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
    ~generated_file
  @@ fun () ->
  let capture = Lwt.map Encoding_regression.capture in
  let generate = generate_test_data ~directory:"receipts" in

  Encoding_regression.capture "#[cfg(test)]" ;
  Encoding_regression.capture "pub mod internal_metadata {" ;
  let* () =
    capture
    @@ generate
         ~json_description:"transfert_applied.json"
         ~encoding:"operation.internal_and_metadata"
  in
  Encoding_regression.capture "}" ;
  unit

let () = generate_receipt_encoding_test_data ()
