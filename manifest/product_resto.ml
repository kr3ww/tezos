(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2021-2023 Nomadic Labs <contact@nomadic-labs.com> *)
(* SPDX-FileCopyrightText: 2022-2024 Trili Tech <contact@trili.tech>         *)
(* SPDX-FileCopyrightText: 2023 Marigold <contact@marigold.dev>              *)
(*                                                                           *)
(*****************************************************************************)

open Manifest
open Externals
open Product_data_encoding

include Product (struct
  let name = "resto"

  let source = ["resto"]
end)

let opam_version = "1.2"

let profile = Some "resto"

let resto =
  public_lib
    "resto"
    ~internal_name:"resto"
    ~path:"resto/src"
    ~synopsis:"A minimal OCaml library for type-safe HTTP/JSON RPCs"
    ~opam_version
    ~js_compatible:true
    ~wrapped:false
    ~bisect_ppx:No
    ~modules:["resto"]
    ~deps:[uri]
    ?profile

let resto_json =
  public_lib
    "resto-json"
    ~internal_name:"resto-json"
    ~path:"resto/src"
    ~synopsis:"Wrapper over json data encoding used in Resto tests"
    ~opam_version
    ~js_compatible:true
    ~wrapped:false
    ~bisect_ppx:No
    ~modules:["resto_json"]
    ~deps:[resto; json_data_encoding; json_data_encoding_bson]
    ?profile

let resto_directory =
  public_lib
    "resto-directory"
    ~internal_name:"resto-directory"
    ~path:"resto/src"
    ~synopsis:"Service resolution in Resto"
    ~opam_version
    ~js_compatible:true
    ~wrapped:false
    ~bisect_ppx:No
    ~modules:["resto_directory"]
    ~deps:[resto; lwt]
    ?profile

let resto_cohttp =
  public_lib
    "resto-cohttp"
    ~internal_name:"resto-cohttp"
    ~path:"resto/src"
    ~synopsis:"Cohttp specific components of Resto"
    ~opam_version
    ~bisect_ppx:No
    ~modules:["media_type"; "cors"]
    ~deps:[resto_directory; cohttp_lwt]
    ?profile

let resto_cohttp_client =
  public_lib
    "resto-cohttp-client"
    ~internal_name:"resto-cohttp-client"
    ~path:"resto/src"
    ~synopsis:"Cohttp client integration with Resto"
    ~opam_version
    ~bisect_ppx:No
    ~modules:["client"]
    ~deps:[uri; resto_cohttp |> open_; lwt]
    ?profile

let resto_acl =
  public_lib
    "resto-acl"
    ~internal_name:"resto-acl"
    ~path:"resto/src"
    ~synopsis:"Access Control Lists for Resto"
    ~opam_version
    ~bisect_ppx:No
    ~modules:["acl"]
    ~deps:[uri; resto |> open_]
    ?profile

let resto_cohttp_server =
  public_lib
    "resto-cohttp-server"
    ~internal_name:"resto-cohttp-server"
    ~path:"resto/src"
    ~synopsis:"Cohttp server integration with Resto"
    ~opam_version
    ~bisect_ppx:No
    ~modules:["server"]
    ~deps:
      [
        resto_directory;
        resto_cohttp |> open_;
        resto_acl |> open_;
        lwt;
        conduit_lwt_unix;
        cohttp_lwt_unix;
      ]
    ?profile

let resto_cohttp_self_serving_client =
  public_lib
    "resto-cohttp-self-serving-client"
    ~internal_name:"resto-cohttp-self-serving-client"
    ~path:"resto/src"
    ~synopsis:
      "A client that performs RPCs on its own without need for a server, \
       useful for testing"
    ~opam_version
    ~bisect_ppx:No
    ~modules:["self_serving_client"]
    ~deps:
      [
        resto;
        resto_directory;
        resto_acl |> open_;
        resto_cohttp |> open_;
        resto_cohttp_client |> open_;
        resto_cohttp_server;
        lwt;
        uri;
        cohttp_lwt;
      ]
    ?profile

let test_fixtures =
  private_lib
    "fixtures"
    ~opam:"resto-test-fixtures"
    ~path:"resto/test"
    ~synopsis:"Fixtures for Resto tests"
    ~opam_version
    ~bisect_ppx:No
    ~modules:["directory"; "services"]
    ~deps:[resto_directory; resto_json; lwt]
    ?profile

let test_utils =
  private_lib
    "util"
    ~opam:"resto-test-utils"
    ~path:"resto/test"
    ~synopsis:"Resto test utils"
    ~opam_version
    ~bisect_ppx:No
    ~modules:["util"]
    ~deps:[alcotest; (* alcotest_lwt; *) lwt]
    ?profile

let _resto_tests =
  test
    "resto_test"
    ~opam:"resto-test"
    ~path:"resto/test"
    ~synopsis:"Test for Resto"
    ~deps:
      [
        test_fixtures;
        test_utils;
        json_data_encoding;
        json_data_encoding_bson;
        lwt;
        lwt_unix;
      ]
    ?profile

let _resto_directory_tests =
  test
    "directory_test"
    ~opam:"resto-directory-test"
    ~path:"resto/test"
    ~synopsis:"Test for Resto Directory"
    ~deps:
      [
        test_fixtures;
        test_utils;
        resto_cohttp;
        alcotest;
        (* alcotest_lwt; *)
        fmt;
      ]
    ?profile

let _resto_self_serving_client_test =
  test
    "self_serving_client_test"
    ~opam:"resto-cohttp-self-serving-client-test"
    ~path:"resto/test"
    ~synopsis:"Test for self serving client"
    ~deps:
      [
        resto_directory;
        resto_json;
        resto_cohttp_self_serving_client;
        resto_cohttp;
        resto_cohttp_client;
        resto_cohttp_server;
        json_data_encoding;
        ezjsonm;
        lwt;
        lwt_unix;
      ]
    ?profile

let _chunked_output_integration_test =
  test
    "chunked_output_integration_test"
    ~opam:"resto-chunked-output-integration-test"
    ~path:"resto/test"
    ~synopsis:"Integration test for chunked output"
    ~deps:
      [
        lwt;
        lwt_unix;
        json_data_encoding;
        ezjsonm;
        (* cohttp; *)
        cohttp_lwt;
        cohttp_lwt_unix;
        resto_json;
        resto_acl;
        resto_cohttp_server;
        resto_cohttp_client;
      ]
    ?profile

let _resto_acl_unit_test =
  test
    "acl_unit_test"
    ~opam:"resto-acl-unit-test"
    ~path:"resto/test"
    ~synopsis:"Tests for Resto Acl"
    ~deps:[resto_acl]
    ?profile

let _resto_acl_integration_test =
  test
    "acl_integration_test"
    ~opam:"resto-acl-integration-test"
    ~path:"resto/test"
    ~synopsis:"Integration tests for Resto Acl"
    ~deps:
      [
        lwt;
        lwt_unix;
        json_data_encoding;
        ezjsonm;
        (* cohttp; *)
        cohttp_lwt;
        cohttp_lwt_unix;
        resto_json;
        resto_acl;
        resto_cohttp_server;
        resto_cohttp_client;
      ]
    ?profile
(*
   let resto = external_lib ~js_compatible:true "resto" (V.exactly opam_version)

   let resto_acl = external_lib "resto-acl" (V.exactly opam_version)

   let resto_cohttp = external_lib "resto-cohttp" (V.exactly opam_version)

   let resto_cohttp_client =
     external_lib "resto-cohttp-client" (V.exactly opam_version)

   let resto_cohttp_self_serving_client =
     external_lib "resto-cohttp-self-serving-client" (V.exactly opam_version)

   let resto_cohttp_server =
     external_lib "resto-cohttp-server" (V.exactly opam_version)

   let resto_directory =
     external_lib ~js_compatible:true "resto-directory" (V.exactly opam_version) *)
