(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2024 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [generate_key ()] generates an ssh key based on the [Env.tezt_cloud]
     variable environment. *)
val generate_key : tezt_cloud:string -> unit Lwt.t

(** [private_key_filename ?prefix ~tezt_cloud ()] is the name of the
    private key used for ssh connections for the current experiment.
    The [prefix] should be the directory containing the [.ssh]
    directory. By default, its values is the value associated with the
    environment variable [$HOME]. [tezt_cloud] determines the name of
    the key. *)
val private_key_filename : ?prefix:string -> tezt_cloud:string -> unit -> string

(** [public_key_filename ?prefix ~tezt_cloud] is the filename of the
    public key used for ssh connections for the current experiment. It
    is associated with [private_key_filename]. *)
val public_key_filename : ?prefix:string -> tezt_cloud:string -> unit -> string
