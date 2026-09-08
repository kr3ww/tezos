(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(** [wrap mock plugin] is [plugin] with every access to the Layer 1 node
    answered from the mock chain [mock]: [Layer1_helpers] (constants, genesis
    information, kind, boot sector, whitelist, cemented commitment),
    [Inbox.process_head] (inbox built from the messages of the mock block) and
    [L1_processing] (no smart rollup operations). The PVM, RPC directory,
    batcher constants and refutation helpers are the plugin's own.

    Only the protocol-agnostic signatures of {!Protocol_plugin_sig} are
    involved, so the same wrapper applies to every protocol plugin; see
    {!Protocol_plugins.wrap_registered}. *)
val wrap :
  Mock_l1.t -> (module Protocol_plugin_sig.S) -> (module Protocol_plugin_sig.S)
