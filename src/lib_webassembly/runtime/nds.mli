(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Extensible type for the new durable storage (NDS).

    This type is threaded opaquely through the WASM interpreter's eval engine.
    Concrete backends extend it with their own variant (e.g.
    [type Nds.t += Nds_in_memory of Registry.t]) and provide conversion
    functions to inject/extract values. *)
type t = ..

type t += Empty
