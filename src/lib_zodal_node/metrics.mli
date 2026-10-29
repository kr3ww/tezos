(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** The ZODA DAL node's Prometheus metrics server (faithful sibling of
    [src/lib_dal_node/metrics.mli]). The metric collectors themselves are
    registered in {!Dal_metrics}. *)

(** Abstract representation of the metrics server. *)
type t

(** [launch point] runs the metrics server on point [point] and returns the
    handle. The server is automatically shutdown at exit. *)
val launch : P2p_point.Id.t -> t Lwt.t
