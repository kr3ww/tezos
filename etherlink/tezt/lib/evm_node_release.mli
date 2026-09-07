(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Released versions of [octez-evm-node].

    Etherlink operators upgrade their node on their own schedule, so a
    kernel upgrade voted on today is applied by nodes that were released
    weeks earlier. This module lets a test drive one of those already
    published binaries instead of the one built from the current sources,
    so that we can check that they still follow the kernel we are about
    to ship. *)

type t =
  | Dev  (** The binary built from the current sources. *)
  | Release of string  (** A published release, e.g. ["0.65"]. *)

(** The releases we expect to still be running in the wild, most recent
    first. Update it when a new version is tagged. *)
val supported_releases : string list

(** [Dev] followed by {!supported_releases}. *)
val all : t list

(** Human-readable version, e.g. ["dev"] or ["0.65"]. *)
val to_string : t -> string

(** Tezt tag for a version, e.g. ["dev"] or ["v0_65"]. *)
val to_tag : t -> string

(** [path version] returns the path to the [octez-evm-node] binary for
    [version].

    For {!Dev} this is the binary built from the sources. For a release,
    the static binary published for the corresponding tag is downloaded
    from the GitLab generic package registry and cached, so that it is
    fetched at most once per machine. The cache directory can be set with
    [ETHERLINK_RELEASED_BINARIES_DIR]; pre-populating it is how one runs
    these tests without network access.

    Fails the test if the binary cannot be fetched, or if it does not
    report [version]: a compatibility test that silently runs the wrong
    binary is worse than no test at all. *)
val path : t -> string Lwt.t
