(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 TriliTech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** [get_args ~protocol ~config_dir] searches for a configuration file in the
    given [~config_dir] directory, and tries to obtain the list of arguments
    under the mapping associated to [~protocol] in the file. *)
val get_args :
  protocol:string -> config_dir:string -> string list option tzresult Lwt.t
