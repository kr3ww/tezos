(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Tezt helpers for the post-quantum (ZODA) DAL.

    This is a {b skeleton}, mirroring (a small part of) {!Dal_common} but for the
    ZODA stack. For now it covers only the publish path exercised by
    [tezt/tests/zodal.ml]:

    - {!compute_publication_commitment} runs the offline
      [octez-zodal-node compute-publication-commitment] tool to mint a ZODA
      publication-commitment bundle (no DAL node required);
    - {!publish_commitment} submits it with [octez-client publish dal commitment].

    The full node wrapper (a ZODA counterpart of {!Dal_node}/{!Dal_RPC}, the
    dissemination data plane, attestation helpers, …) is future work; the goal is
    to port as many of the [tezt/tests/dal.ml] scenarios as possible — see
    [dal-pq-notes/implementation-plan.md]. *)

module Helpers = struct
  (* The ZODA publish-time check is structural and parameter-independent, so the
     defaults below produce a bundle accepted by any rate-1/2 chain. *)
  let default_redundancy_factor = 2

  let default_page_size = 15

  let default_slot_size = 1024

  (** [compute_publication_commitment ()] ZODA-encodes a slot via the
      [octez-zodal-node compute-publication-commitment] tool and returns the
      hexadecimal of its on-chain publication-commitment bundle. *)
  let compute_publication_commitment
      ?(redundancy_factor = default_redundancy_factor)
      ?(page_size = default_page_size) ?(slot_size = default_slot_size)
      ?(slot_content = "") () =
    let open Lwt.Infix in
    Process.spawn
      (Uses.path Constant.octez_zodal_node)
      [
        "compute-publication-commitment";
        "--redundancy-factor";
        string_of_int redundancy_factor;
        "--page-size";
        string_of_int page_size;
        "--slot-size";
        string_of_int slot_size;
        "--slot-content";
        slot_content;
      ]
    |> Process.check_and_read_stdout >|= String.trim

  (** [publish_commitment client ~source ~slot_index ~publication_commitment]
      injects a [Dal_publish_commitment] operation carrying the (hex-encoded)
      [publication_commitment] bundle, via [octez-client publish dal commitment].
      The client simulates the operation before injecting, so this fails if the
      operation would not apply. *)
  let publish_commitment ?hooks ?(wait = "none") client ~source ~slot_index
      ~publication_commitment =
    Client.spawn_command
      ?hooks
      client
      [
        "--wait";
        wait;
        "publish";
        "dal";
        "commitment";
        publication_commitment;
        "from";
        source;
        "for";
        "slot";
        string_of_int slot_index;
      ]
    |> Process.check
end
