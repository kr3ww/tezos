(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Trilitech <contact@trili.tech>                         *)
(*                                                                           *)
(*****************************************************************************)

(** {1 Operations_source abstraction} *)
module Operations_source : sig
  type t =
    | Local of {filename : string}
        (** local mempool resource located in [filename] *)
    | Remote of {uri : Uri.t; http_headers : (string * string) list option}
        (** remote resource located a [uri], with additional [http_headers]
              parameters *)

  val encoding : t Data_encoding.t

  val pp : Format.formatter -> t -> unit
end

type state_recorder_config = Filesystem | Memory
