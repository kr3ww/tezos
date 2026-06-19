(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type repo = Octez_riscv_nds_disk.Repo.t

let create_repo path = Octez_riscv_nds_disk.Repo.create path

module Backend = struct
  module Proof = Octez_riscv_nds_disk.Proof

  type prove_session = Octez_riscv_nds_disk.Prove.Registry.t

  let open_prove_session nds =
    match Octez_riscv_nds_disk.unwrap_normal nds with
    | None ->
        invalid_arg
          "On_disk_backend.open_prove_session: NDS handle is not [Normal]-mode \
           — only kernel-driven host-function execution should be proved"
    | Some normal_registry ->
        let prove_registry =
          Octez_riscv_nds_disk.Prove.start_proof normal_registry
        in
        let prove_nds =
          Octez_riscv_nds_common.Nds.wrap
            Octez_riscv_nds_disk.Prove_tag
            (module Octez_riscv_nds_disk.Prove)
            prove_registry
        in
        (prove_registry, prove_nds)

  let produce_proof prove_registry =
    Octez_riscv_nds_disk.Prove.produce_proof prove_registry

  let open_verify_session nds_proof =
    let verify_registry = Octez_riscv_nds_disk.Verify.start_verify nds_proof in
    Octez_riscv_nds_common.Nds.wrap
      Octez_riscv_nds_disk.Verify_tag
      (module Octez_riscv_nds_disk.Verify)
      verify_registry

  (** On-disk: persist the registry to the rocksdb repo and use the
      commit id as the marker.  [commit] returns the same bytes as
      [hash], so the marker is simultaneously the content hash the
      functor's cross-checks expect and the checkout key a restart
      needs.  Falls back to the content hash for non-[Normal] handles
      (transient [Prove]/[Verify] states the encoder may see during
      proof production), which are never persisted through the normal
      block-evaluation encode path. *)
  let persist_registry nds =
    match Octez_riscv_nds_disk.unwrap_normal nds with
    | Some registry -> Octez_riscv_nds_disk.Normal.Registry.commit registry
    | None -> Octez_riscv_nds_common.Nds.registry_hash nds
end

let make_empty_nds repo () =
  Octez_riscv_nds_common.Nds.wrap
    Octez_riscv_nds_disk.Normal_tag
    (module Octez_riscv_nds_disk.Normal)
    (Octez_riscv_nds_disk.Normal.Registry.create repo)

let checkout_nds repo commit_id =
  Octez_riscv_nds_common.Nds.wrap
    Octez_riscv_nds_disk.Normal_tag
    (module Octez_riscv_nds_disk.Normal)
    (Octez_riscv_nds_disk.Normal.Registry.checkout repo commit_id)
