(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type nds_proof = {start_hash : bytes; stop_hash : bytes; serialised : bytes}

let nds_proof_encoding =
  let open Data_encoding in
  conv
    (fun {start_hash; stop_hash; serialised} ->
      (start_hash, stop_hash, serialised))
    (fun (start_hash, stop_hash, serialised) ->
      {start_hash; stop_hash; serialised})
    (obj3
       (req "start_hash" bytes)
       (req "stop_hash" bytes)
       (req "serialised" bytes))

module State_hash = Tezos_crypto.Hashed.Smart_rollup_state_hash

(** Raised when [nds_hash] passed to [combine_state_hashes] does not have
    exactly 32 bytes, which indicates a bug in the Rust FFI layer. *)
type error += Nds_hash_wrong_length of {actual : int}

let () =
  register_error_kind
    `Permanent
    ~id:"wasm_pvm.nds_hash_wrong_length"
    ~title:"NDS hash has wrong length"
    ~description:
      "The NDS registry hash returned by the Rust FFI does not have exactly 32 \
       bytes."
    ~pp:(fun ppf actual ->
      Format.fprintf
        ppf
        "NDS hash has wrong length: expected 32, got %d."
        actual)
    Data_encoding.(obj1 (req "actual" int31))
    (function Nds_hash_wrong_length {actual} -> Some actual | _ -> None)
    (fun actual -> Nds_hash_wrong_length {actual})

let combine_state_hashes ~irmin_hash ~nds_hash =
  let len = Bytes.length nds_hash in
  if len <> 32 then Error [Nds_hash_wrong_length {actual = len}]
  else
    let irmin_bytes = State_hash.to_bytes irmin_hash in
    Ok
      (Context_hash.hash_bytes [irmin_bytes; nds_hash]
      |> State_hash.context_hash_to_state_hash)
