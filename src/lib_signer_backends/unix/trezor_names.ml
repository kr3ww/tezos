(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Tezos Foundation <contact@tezos.foundation> *)
(*                                                                           *)
(*****************************************************************************)

type t = {c : string; t : string; h : string; d : string}

let pp ppf {c; t; h; d} = Format.fprintf ppf "%s-%s-%s-%s" c t h d

(* Reuse the ledger word lists to keep the scheme consistent. *)
let identify_device device_id =
  let n = Ledger_names.crouching_tiger device_id in
  {
    c = n.Ledger_names.c;
    t = n.Ledger_names.t;
    h = n.Ledger_names.h;
    d = n.Ledger_names.d;
  }
