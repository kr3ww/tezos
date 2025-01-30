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

(** [update ~protocol ~baker_args ~config_dir] replaces the entry associated to
    [~protocol] in the configuration file located at [~config_dir] with [~baker_args]. *)
val update :
  protocol:string ->
  baker_args:string list ->
  config_dir:string ->
  unit tzresult Lwt.t
