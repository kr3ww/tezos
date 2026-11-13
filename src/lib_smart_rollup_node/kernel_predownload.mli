(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** Download of the pre-images of the kernel an Etherlink rollup plans to
    upgrade to, ahead of the activation of the upgrade. *)

(** State of the pre-download: the kernel being downloaded, if any. *)
type t

(** [init ()] is a state with no download running. *)
val init : unit -> t

(** [on_head t node_ctxt ctxt] reads the kernel upgrade pending in the PVM
    state of [ctxt] and starts its download in the background when it differs
    from the one in [t], stopping the previous download. It stops the running
    download when no upgrade is pending. A failed download is retried after
    [loop_retry_delay] seconds, a delay that doubles at each failure up to
    five minutes.

    It does nothing unless the rollup is an Etherlink rollup with a WASM PVM
    and a pre-images endpoint is configured. It never fails. *)
val on_head : t -> _ Node_context.t -> _ Context.t -> unit Lwt.t

(** [stop t] cancels the running download, if any. *)
val stop : t -> unit
