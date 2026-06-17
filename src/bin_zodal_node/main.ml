(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [octez-zodal-node] — the post-quantum (ZODA) DAL node.

    Sibling of [octez-dal-node] (which stays on KZG, untouched). At milestone M2
    this binary is a skeleton: it links the publish/inject slice
    ({!Tezos_zodal_node_lib.Slot_production}) and the ZODA cryptographic
    primitives. The full data plane — configuration, store, gossipsub
    dissemination, RPC, attestation/amplification — is built out in M3, reusing
    [octez_gossipsub] and [octez_p2p] beside the KZG node. The baker reaches the
    node over RPC ([--dal-node-endpoint]); there is no baker fork. *)

let () =
  Format.printf
    "octez-zodal-node (post-quantum DAL) — M2 skeleton.@.@.The publish path is \
     available as a library \
     (Tezos_zodal_node_lib.Slot_production.produce_publication_commitment); \
     the node data plane (config, store, gossip, RPC) lands in M3.@."
