(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Tezlink
   Requirement:  make octez-codec
   Invocation:
       dune exec etherlink/tezt/tests/main.exe -- --file tezlink_generate.ml
       dune exec etherlink/tezt/tests/main.exe -- --file tezlink_generate.ml --reset-regressions
*)

(** Encoding prefix, generated from protocol. *)
let tezlink_encoding_codec_prefix =
  Protocol.encoding_prefix Michelson_contracts.tezlink_protocol

(** Directory containing all the input json files. *)
let general_input_dir = "etherlink/kernel_latest/tezos/src/encoding_test_data"

(** [produce_unit_data ~encoding ~directory file] generates a regression test
      for the input data of an encoding unit test. The input data is described
      by the json [file] to be found in the subdirectory
      [encoding_test_data/<directory>] in the [tezos] lib in the kernel code
      base. That input data is encoded using octez-codec and [encoding].

      Note:
          - the protocol dependent prefix is automatically added to
          [encoding] based on the current Tezlink protocol,
          - the output file is named like the json input, with the extension
          [.out] replacing the [.json] ,
          - the outputs are in the directory [expected] alongside this file. *)
let produce_unit_data ~encoding ~directory file =
  Regression.register
    ~__FILE__
    ~tags:["generate"]
    ~title:(sf "Generate encoding data for %s" file)
    ~uses:[Constant.octez_codec]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
    ~file:(sf "%s_%s" directory (Filename.chop_extension file))
  @@ fun () ->
  let encoding = sf "%s.%s" tezlink_encoding_codec_prefix encoding in
  let json = JSON.parse_file (general_input_dir // directory // file) in
  let* data = Codec.encode ~name:encoding (JSON.unannotate json) in

  return @@ Regression.capture data

let _ =
  List.map
    (produce_unit_data
       ~encoding:"operation.internal_and_metadata"
       ~directory:"receipts")
    ["transfer_applied.json"; "backtrack.json"]

let _ =
  List.map
    (produce_unit_data
       ~encoding:"operation.data_and_metadata"
       ~directory:"receipts")
    [
      "failed_operation_with_metadata.json";
      "simple_origination.json";
      "simple_receipt.json";
    ]

let _ =
  List.map
    (produce_unit_data ~encoding:"operation.contents" ~directory:"operations")
    ["origination.json"]

let _ =
  List.map
    (produce_unit_data ~encoding:"operation" ~directory:"operations")
    [
      "reveal_transfer_batch.json";
      "smart_contract_transfer.json";
      "transfer.json";
      "reveal.json";
    ]
