(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** NDS is activated on chain strictly above the level that Layer 1 records. *)

type status =
  | No_backend
      (** The plugin has no dual-storage backend for this rollup kind. *)
  | Not_enabled
      (** No block on the chain of the node holds the NDS signal: NDS is not
          activated on chain. *)
  | Pending of int32
      (** Layer 1 recorded the signal at this level, and the Irmin-only backend
          is open. *)
  | Active of int32
      (** Layer 1 recorded the signal at this level, and the dual-storage
          backend is open. *)

(** The open backend is wrong for a block. Both carry the activation level. *)
type mismatch =
  | Needs_dual of int32
      (** The block is above the level, but the Irmin-only backend is open. *)
  | Needs_irmin of int32
      (** The block is at or below the level, but the dual backend is open. *)

(** The mismatch for the block at [level], or [None] when the backend fits. *)
val backend_mismatch : status -> level:int32 -> mismatch option

(** The NDS activation level in the Layer 1 context of [block], from the
    signals RPC or else from its raw-context path. Fails with
    [Nds_signals_unreadable] when the endpoint serves neither path. *)
val read_signals :
  #Tezos_rpc.Context.simple ->
  chain:Tezos_shell_services.Block_services.chain ->
  block:Tezos_shell_services.Block_services.block ->
  int32 option tzresult Lwt.t

(** The startup status. Next block: [l2_head_level + 1] or [genesis_level]. *)
val select :
  signal:int32 option ->
  l2_head_level:int32 option ->
  genesis_level:int32 ->
  status

val signal_name : string

(** [Not_enabled] with no signal, [Active] if [dual_open], else [Pending]. *)
val of_row : int32 option -> dual_open:bool -> status

(** [Ok] when the snapshot signal level [stored] is the level that Layer 1
    holds, [layer1], if that level is at or below the snapshot head
    [head_level]. *)
val check_import :
  stored:int32 option ->
  layer1:int32 option ->
  head_level:int32 ->
  unit tzresult

(** The PVM config of [status]: the signal level, if any. *)
val wasm_config : status -> Tezos_scoru_wasm.Wasm_pvm_config.t

(** [true] when the PVM state of [context_hash] holds the NDS marker. *)
val has_nds_marker :
  [< `Read | `Write > `Read] Context.index -> Context.hash -> bool Lwt.t

module Internal_for_tests : sig
  (** The Layer 1 reads of {!read_signals}. A test answers each one. *)
  type reader = {
    signals_rpc :
      Tezos_shell_services.Block_services.block ->
      (string * int32) list tzresult Lwt.t;
    raw :
      Tezos_shell_services.Block_services.block ->
      depth:int ->
      string list ->
      Tezos_shell_services.Block_services.Proof.raw_context tzresult Lwt.t;
  }

  (** {!read_signals} with the reads of [reader]. *)
  val read_with :
    reader ->
    block:Tezos_shell_services.Block_services.block ->
    int32 option tzresult Lwt.t

  (** The encoding of the stored signals, as Layer 1 writes them. *)
  val signals_encoding : (string * int32) list Data_encoding.t

  val of_raw_context :
    Tezos_shell_services.Block_services.Proof.raw_context ->
    int32 option tzresult
end
