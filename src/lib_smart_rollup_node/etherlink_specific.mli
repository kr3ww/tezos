(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(** [current_level ctxt] returns the current Etherlink level for the PVM
    state in the context [ctxt].

    NOTE: This function only works for Etherlink rollups (returns [None]
    otherwise). *)
val current_level : 'a Context.t -> int option Lwt.t

(** Kernel upgrade planned by an Etherlink kernel. *)
type kernel_upgrade = {
  root_hash : Hex.t;  (** Reveal hash of the root page of the new kernel. *)
  activation_timestamp : Time.Protocol.t;
      (** Timestamp from which the kernel activates the upgrade. *)
}

(** [decode_kernel_upgrade bytes] decodes the RLP list
    [[root_hash; activation_timestamp]] the Etherlink kernel stores for a
    planned upgrade, where [root_hash] is the 33 bytes of a reveal hash and
    [activation_timestamp] is a little-endian 64-bit integer. *)
val decode_kernel_upgrade : bytes -> (kernel_upgrade, string) result

(** [pending_kernel_upgrade ctxt] returns the kernel upgrade planned in the
    durable storage of the WASM PVM state of [ctxt], read at
    [/base/kernel_upgrade] then at [/evm/kernel_upgrade]. It returns [None]
    when no upgrade is planned, and emits a warning and returns [None] when the
    stored value is malformed.

    Only the Irmin durable storage is read: the rollup node does not run the
    WASM PVM over the dual Irmin and NDS state yet (L2-1427).

    NOTE: This function only works for Etherlink rollups with a WASM PVM. *)
val pending_kernel_upgrade : 'a Context.t -> kernel_upgrade option Lwt.t
