(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let register_test ?tags ~__FILE__ ~title f =
  Tezt.Test.register ~__FILE__
    ~tags:([ Tag.layer1; "brassaia" ] @ Option.value ~default:[] tags)
    ~title:(Format.sprintf "Brassaia/%s" title)
  @@ f

let register_tests ?tags ?section ~__FILE__ l =
  let add_section title =
    match section with
    | None -> title
    | Some section -> Format.sprintf "%s: %s" section title
  in
  List.iter
    (fun (title, f) ->
      register_test ?tags ~__FILE__ ~title:(add_section title) f)
    l
