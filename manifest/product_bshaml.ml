(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

include Manifest.Product (struct
  let name = "Bshaml"

  let source = ["bshaml"]
end)

let lib = public_lib "bshaml" ~path:"bshaml/lib" ~deps:[Externals.clap]

let _bin =
  public_exe
    "bshaml"
    ~path:"bshaml/bin"
    ~internal_name:"main"
    ~synopsis:"Launcher and base libraries for OCaml scripts"
    ~release_status:Unreleased
    ~deps:[lib]
