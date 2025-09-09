(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol
    Invocation:   dune exec src/proto_022_PsRiotum/lib_protocol/test/regression/main.exe -- --file test_primitives.ml
    Subject:      Encoding of Michelson primitives
 *)

open Protocol
open Tezt

let test_michelson_primitives_encoding () =
  Regression.register
    ~__FILE__
    ~title:(sf "%s: michelson_primitive_encoding" Protocol.name)
    ~tags:["protocol"; "michelson"; "primitives"; "encoding"; "regression"]
  @@ fun () ->
  let () =
    try
      List.iter
        (fun i ->
          let c = Char.chr i in
          let s = String.make 1 c in
          let prim =
            Data_encoding.Binary.of_string_exn
              Michelson_v1_primitives.prim_encoding
              s
          in
          Regression.capture (Michelson_v1_primitives.string_of_prim prim))
        (0 -- 255)
    with _ -> ()
  in
  unit

let () = test_michelson_primitives_encoding ()
