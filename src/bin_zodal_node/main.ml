(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** [octez-dal-node] — the post-quantum (ZODA) DAL node.

    This binary took over the [octez-dal-node] name; the legacy KZG node is now
    [octez-kzgdal-node] and is no longer used. At milestone M2
    this binary is a skeleton: it links the publish/inject slice
    ({!Tezos_zodal_node_lib.Slot_production}) and the ZODA cryptographic
    primitives. The full data plane — configuration, store, gossipsub
    dissemination, RPC, attestation/amplification — is built out in M3, reusing
    [octez_gossipsub] and [octez_p2p] beside the KZG node.

    For now it exposes a single offline subcommand,
    [compute-publication-commitment], which ZODA-encodes a slot and prints the
    hexadecimal of the on-chain publication-commitment bundle — the value the
    [octez-client publish dal commitment] command expects. This is enough to
    drive the publish path end-to-end (e.g. from tezt) without the data plane. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox
module Slot_production = Tezos_zodal_node_lib.Slot_production

let compute_publication_commitment_cmd =
  let open Cmdliner in
  let redundancy_factor =
    Arg.(
      value & opt int 2
      & info
          ["redundancy-factor"]
          ~docv:"N"
          ~doc:"Per-dimension inverse rate. The ZODA backend supports only 2.")
  in
  let page_size =
    Arg.(
      value & opt int 15
      & info ["page-size"] ~docv:"BYTES" ~doc:"DAL page size in bytes.")
  in
  let slot_size =
    Arg.(
      value & opt int 1024
      & info ["slot-size"] ~docv:"BYTES" ~doc:"DAL slot size in bytes.")
  in
  let slot_content =
    Arg.(
      value & opt string ""
      & info
          ["slot-content"]
          ~docv:"STRING"
          ~doc:
            "Slot content; right-padded with zero bytes up to [slot-size]. \
             Defaults to a zero slot.")
  in
  let run redundancy_factor page_size slot_size slot_content =
    let parameters = Cryptobox.{redundancy_factor; page_size; slot_size} in
    match
      Slot_production.produce_publication_commitment
        ~parameters
        ~padding:'\000'
        slot_content
    with
    | Ok publication_commitment ->
        let bytes =
          Data_encoding.Binary.to_bytes_exn
            Cryptobox.publication_commitment_encoding
            publication_commitment
        in
        (* No trailing newline: the hex is meant to be captured verbatim and
           passed to [octez-client publish dal commitment]. *)
        print_string (Hex.show (Hex.of_bytes bytes)) ;
        `Ok ()
    | Error (`Fail msg) -> `Error (false, msg)
  in
  let term =
    Cmdliner.Term.(
      ret (const run $ redundancy_factor $ page_size $ slot_size $ slot_content))
  in
  let info =
    Cmd.info
      "compute-publication-commitment"
      ~doc:
        "ZODA-encode a slot and print the hexadecimal of its on-chain \
         publication-commitment bundle (row-root, column-root, proof-vector \
         digest)."
  in
  Cmd.v info term

let () =
  let open Cmdliner in
  let info =
    Cmd.info
      "octez-dal-node"
      ~version:Tezos_version_value.Bin_version.octez_version_string
      ~doc:"Post-quantum (ZODA) DAL node."
  in
  exit (Cmd.eval (Cmd.group info [compute_publication_commitment_cmd]))
